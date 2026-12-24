"use strict";
/* SPDX-License-Identifier: GPL-3.0-or-later */
/* Automatic workspace history storage (SPEC 7.15). No Blockly or game data. */
(function () {
  const DEFAULT_PREFIX = "codebot_history:";
  const DEFAULT_LEGACY_KEY = "codebot_former";
  const DEFAULT_LIMIT = 20;
  const REASONS = new Set(["load", "paste", "link", "fetch", "example", "clear", "restore", "named", "legacy"]);

  function isObj(v) {
    return v !== null && typeof v === "object" && !Array.isArray(v);
  }

  function hasOwn(obj, key) {
    return Object.prototype.hasOwnProperty.call(obj, key);
  }

  function clone(v) {
    return JSON.parse(JSON.stringify(v));
  }

  function create(options) {
    const opts = options || {};
    const prefix = typeof opts.prefix === "string" ? opts.prefix : DEFAULT_PREFIX;
    const legacyKey = typeof opts.legacyKey === "string" ? opts.legacyKey : DEFAULT_LEGACY_KEY;
    const limit = Number.isInteger(opts.limit) && opts.limit > 0 ? opts.limit : DEFAULT_LIMIT;
    const validateState = opts.validateState;
    const countBlocks = opts.countBlocks;
    const stateKey = opts.stateKey;
    if (typeof validateState !== "function" || typeof countBlocks !== "function" || typeof stateKey !== "function") {
      throw new Error("history: missing state callbacks");
    }

    let memory = [];
    let idSeq = 0;
    let importedLegacy = null;

    function retireLegacyIfMatches(raw) {
      try {
        if (window.sessionStorage.getItem(legacyKey) === raw) window.sessionStorage.removeItem(legacyKey);
      } catch (e) { /* ignore */ }
    }

    function retireLegacyForRecord(record) {
      if (!record || !importedLegacy || record.contentKey !== importedLegacy.contentKey) return;
      retireLegacyIfMatches(importedLegacy.raw);
    }

    function compare(a, b) {
      if (a.timestamp !== b.timestamp) return b.timestamp - a.timestamp;
      if (a.id < b.id) return 1;
      if (a.id > b.id) return -1;
      return 0;
    }

    function validateRecord(raw, storageKey) {
      try {
        if (!isObj(raw) || raw.format !== 1) return null;
        if (typeof raw.id !== "string" || !raw.id || raw.id.length > 160) return null;
        if (storageKey !== undefined && storageKey !== prefix + raw.id) return null;
        if (typeof raw.timestamp !== "number" || !Number.isFinite(raw.timestamp) || raw.timestamp < 0) return null;
        const time = new Date(raw.timestamp).getTime();
        if (!Number.isFinite(time)) return null;
        if (typeof raw.reason !== "string" || !REASONS.has(raw.reason)) return null;
        if (hasOwn(raw, "name")) {
          if (typeof raw.name !== "string" || !raw.name || raw.name.trim() !== raw.name || Array.from(raw.name).length > 64) return null;
        }
        if (!hasOwn(raw, "state")) return null;
        const before = countBlocks(raw.state);
        if (!Number.isFinite(before) || before < 1) return null;
        const state = validateState(raw.state);
        if (!state) return null;
        const after = countBlocks(state);
        if (!Number.isFinite(after) || after !== before) return null;
        const contentKey = stateKey(state);
        if (typeof contentKey !== "string" || !contentKey) return null;
        return {
          id: raw.id,
          timestamp: raw.timestamp,
          reason: raw.reason,
          name: hasOwn(raw, "name") ? raw.name : null,
          state,
          contentKey,
          count: Math.max(0, after - 1)
        };
      } catch (e) {
        return null;
      }
    }

    function scanDurable() {
      const result = { entries: [], corrupt: 0, storageError: false };
      try {
        const storage = window.localStorage;
        storage.getItem(prefix + "__probe__");
        const keys = [];
        for (let i = 0; i < storage.length; i++) {
          const key = storage.key(i);
          if (typeof key === "string" && key.indexOf(prefix) === 0) keys.push(key);
        }
        for (const key of keys) {
          let raw;
          try { raw = storage.getItem(key); } catch (e) { result.storageError = true; continue; }
          if (raw === null) continue;
          let parsed;
          try { parsed = JSON.parse(raw); } catch (e) { result.corrupt++; continue; }
          const record = validateRecord(parsed, key);
          if (!record) { result.corrupt++; continue; }
          result.entries.push(record);
        }
      } catch (e) {
        result.storageError = true;
      }
      return result;
    }

    function readDurableKey(id) {
      const result = { record: null, storageError: false };
      try {
        const raw = window.localStorage.getItem(prefix + id);
        if (raw === null) return result;
        let parsed;
        try { parsed = JSON.parse(raw); } catch (e) { return result; }
        result.record = validateRecord(parsed, prefix + id);
      } catch (e) {
        result.storageError = true;
      }
      return result;
    }

    function combinedSorted(durableEntries) {
      const byId = new Map();
      for (const row of durableEntries) byId.set(row.id, Object.assign({}, row));
      for (const row of memory) if (!byId.has(row.id)) byId.set(row.id, Object.assign({}, row));
      return Array.from(byId.values()).sort(compare);
    }

    function uniqueId(timestamp) {
      let id;
      do {
        idSeq++;
        id = timestamp.toString(36) + "-" + idSeq.toString(36) + "-" + Math.random().toString(36).slice(2, 8);
      } while (memory.some((row) => row.id === id));
      return id;
    }

    function pruneEntries(entries) {
      const sorted = entries.slice().sort(compare);
      for (let i = limit; i < sorted.length; i++) {
        try { window.localStorage.removeItem(prefix + sorted[i].id); } catch (e) { /* ignore */ }
      }
    }

    function record(input) {
      const data = isObj(input) ? input : {};
      if (typeof data.reason !== "string" || !REASONS.has(data.reason)) return { stored: false, error: "invalid" };
      const state = validateState(data.state);
      if (!state) return { stored: false, error: "invalid" };
      const contentKey = stateKey(state);
      if (typeof contentKey !== "string" || !contentKey) return { stored: false, error: "invalid" };
      const durable = scanDurable();
      if (data.reason === "legacy") {
        const imported = durable.entries.find((row) => row.contentKey === contentKey);
        if (imported) return { stored: false, duplicate: true, durableDuplicate: true };
      }
      const priorDurable = durable.entries.filter((row) => row.contentKey === contentKey);
      const timestamp = Date.now();
      const id = uniqueId(timestamp);
      const raw = { format: 1, id, timestamp, reason: data.reason };
      if (typeof data.name === "string" && data.name) raw.name = data.name;
      raw.state = clone(state);
      const rec = validateRecord(raw, undefined);
      if (!rec) return { stored: false, error: "invalid" };
      try {
        window.localStorage.setItem(prefix + id, JSON.stringify(raw));
      } catch (e) {
        const memRec = Object.assign({}, rec, { supersededKeys: priorDurable.map((row) => prefix + row.id) });
        memory = memory.filter((row) => row.contentKey !== contentKey);
        memory.push(memRec);
        memory = memory.slice().sort(compare).slice(0, limit);
        return { stored: false, duplicate: false, record: memRec };
      }
      for (const row of priorDurable) {
        try { window.localStorage.removeItem(prefix + row.id); } catch (e) { /* ignore */ }
      }
      memory = memory.filter((row) => row.contentKey !== contentKey);
      const kept = durable.entries.filter((row) => row.contentKey !== contentKey);
      pruneEntries(kept.concat([rec]));
      return { stored: true, duplicate: false, record: rec };
    }

    function list() {
      const durable = scanDurable();
      const sorted = combinedSorted(durable.entries);
      const seenContent = new Set();
      const entries = [];
      for (const row of sorted) {
        if (seenContent.has(row.contentKey)) continue;
        seenContent.add(row.contentKey);
        entries.push(row);
        if (entries.length >= limit) break;
      }
      return {
        entries,
        corrupt: durable.corrupt,
        storageError: durable.storageError,
        memoryFallback: memory.length > 0
      };
    }

    function get(id) {
      if (typeof id !== "string" || !id) return { record: null, storageError: false };
      const durableRead = readDurableKey(id);
      let record = durableRead.record;
      if (!record) record = memory.find((row) => row.id === id) || null;
      return { record, storageError: durableRead.storageError };
    }

    function remove(id) {
      if (typeof id !== "string" || !id) return { removed: false, error: false, storageError: false };
      const durableRead = readDurableKey(id);
      let removed = false, error = false;
      if (durableRead.record) {
        try {
          window.localStorage.removeItem(prefix + id);
          removed = true;
        } catch (e) {
          error = true;
        }
        retireLegacyForRecord(durableRead.record);
      }
      const index = memory.findIndex((row) => row.id === id);
      if (index >= 0) {
        const memRec = memory[index];
        for (const oldId of memRec.supersededKeys || []) {
          try { window.localStorage.removeItem(oldId); } catch (e) { /* ignore */ }
        }
        memory.splice(index, 1);
        removed = true;
        retireLegacyForRecord(memRec);
      }
      return { removed, error, storageError: durableRead.storageError };
    }

    function migrateLegacy() {
      let raw = null;
      try { raw = window.sessionStorage.getItem(legacyKey); } catch (e) { raw = null; }
      if (!raw) return { imported: false, invalid: false };
      let parsed;
      try { parsed = JSON.parse(raw); } catch (e) { return { imported: false, invalid: true }; }
      let before;
      try { before = countBlocks(parsed); } catch (e) { before = 0; }
      if (!Number.isFinite(before) || before < 1) return { imported: false, invalid: true };
      const state = validateState(parsed);
      if (!state) return { imported: false, invalid: true };
      try { if (countBlocks(state) !== before) return { imported: false, invalid: true }; } catch (e) { return { imported: false, invalid: true }; }
      const contentKey = stateKey(state);
      importedLegacy = { raw, contentKey };
      const result = record({ state, reason: "legacy" });
      if (result.stored || result.durableDuplicate) retireLegacyIfMatches(raw);
      return { imported: !result.duplicate && result.stored, retired: !!(result.stored || result.durableDuplicate), result };
    }

    return {
      prefix,
      limit,
      record,
      list,
      get,
      remove,
      migrateLegacy
    };
  }

  window.CodebotHistory = { create };
})();
