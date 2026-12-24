"use strict";
/* SPDX-License-Identifier: GPL-3.0-or-later */
window.CODEBOT_EN_BLOCKLY_MSG = window.Blockly && Blockly.Msg ? Object.assign({}, Blockly.Msg) : {};
window.CODEBOT_ACTIVE_BLOCKLY_MSG = window.CODEBOT_EN_BLOCKLY_MSG;
window.CODEBOT_TEXT = window.CODEBOT_TEXT || {};
window.CODEBOT_LOCALE_ITEMS = window.CODEBOT_LOCALE_ITEMS || {};
window.CODEBOT_LOCALE_BLOCKLY = window.CODEBOT_LOCALE_BLOCKLY || {};
(function () {
  const EN = window.CODEBOT_EN_BLOCKLY_MSG || {};
  const MANUAL_KEY = "codebot_language";
  const loaded = new Map();
  let index = Array.isArray(window.CODEBOT_LOCALE_INDEX) ? window.CODEBOT_LOCALE_INDEX.slice() : [];

  function isMap(value) {
    return value !== null && typeof value === "object" && !Array.isArray(value);
  }
  function norm(value) {
    return String(value || "").trim().toLowerCase().replace(/_/g, "-");
  }
  function validTag(value) {
    return typeof value === "string" && value.length > 0 && value.length <= 32
      && /^[A-Za-z]{2,3}(?:[-_][A-Za-z0-9]{1,8})*$/.test(value);
  }
  index = index.filter(function (entry) {
    return isMap(entry) && validTag(entry.tag) && typeof entry.name === "string"
      && entry.name !== "" && typeof entry.script === "string" && entry.script !== "";
  });
  index.sort(function (a, b) { return String(a.tag).localeCompare(String(b.tag)); });

  function findTag(tag) {
    if (!validTag(tag)) return null;
    const wanted = norm(tag);
    for (const entry of index) if (norm(entry.tag) === wanted) return entry.tag;
    const base = wanted.split("-")[0];
    for (const entry of index) if (norm(entry.tag) === base) return entry.tag;
    return null;
  }
  function resolve(candidates) {
    for (const candidate of candidates) {
      if (typeof candidate !== "string" || !validTag(candidate)) continue;
      const found = findTag(candidate);
      if (found) return found;
    }
    return findTag("en") || "en";
  }
  function readManual() {
    try { return localStorage.getItem(MANUAL_KEY) || ""; } catch (e) { return ""; }
  }
  function remember(tag) {
    if (!validTag(tag)) return;
    try { localStorage.setItem(MANUAL_KEY, tag); } catch (e) { /* storage may be blocked */ }
  }

  function loadScript(src) {
    return new Promise(function (resolvePromise, rejectPromise) {
      const script = document.createElement("script");
      let done = false;
      function cleanup() {
        window.removeEventListener("error", onWindowError, true);
        script.onload = null;
        script.onerror = null;
      }
      function fail() {
        if (done) return;
        done = true;
        cleanup();
        if (script.parentNode) script.parentNode.removeChild(script);
        rejectPromise(new Error("locale script failed"));
      }
      function onWindowError(ev) {
        if (done || !ev) return;
        let own = ev.target === script;
        if (!own && typeof ev.filename === "string" && ev.filename !== "") {
          try {
            own = new URL(ev.filename, document.baseURI).href === script.src;
          } catch (e) {
            own = ev.filename === script.src;
          }
        }
        if (!own) return;
        if (typeof ev.preventDefault === "function") ev.preventDefault();
        fail();
      }
      script.onload = function () {
        if (done) return;
        done = true;
        cleanup();
        resolvePromise();
      };
      script.onerror = function () { fail(); };
      window.addEventListener("error", onWindowError, true);
      script.src = src;
      document.head.appendChild(script);
    });
  }

  function setBlocklyMsg(target) {
    if (!window.Blockly || !isMap(window.Blockly.Msg)) return;
    for (const key of Object.keys(window.Blockly.Msg)) delete window.Blockly.Msg[key];
    Object.assign(window.Blockly.Msg, target || EN);
  }
  async function loadVendor(src) {
    try {
      await loadScript(src);
      const after = window.Blockly && isMap(window.Blockly.Msg) ? Object.assign({}, window.Blockly.Msg) : {};
      const map = {};
      for (const key of Object.keys(EN)) {
        if (Object.prototype.hasOwnProperty.call(after, key) && after[key] !== EN[key]) {
          map[key] = after[key];
        }
      }
      return map;
    } finally {
      setBlocklyMsg(window.CODEBOT_ACTIVE_BLOCKLY_MSG || EN);
    }
  }

  function clearTag(tag) {
    if (isMap(window.CODEBOT_TEXT)) delete window.CODEBOT_TEXT[tag];
    if (isMap(window.CODEBOT_LOCALE_ITEMS)) delete window.CODEBOT_LOCALE_ITEMS[tag];
    if (isMap(window.CODEBOT_LOCALE_BLOCKLY)) delete window.CODEBOT_LOCALE_BLOCKLY[tag];
    if (tag !== "en" && isMap(window.CODEBOT_DEFINITIONS) && isMap(window.CODEBOT_DEFINITIONS.words)) {
      delete window.CODEBOT_DEFINITIONS.words[tag];
    }
  }
  function validPack(tag) {
    if (!isMap(window.CODEBOT_TEXT) || !isMap(window.CODEBOT_TEXT[tag])) return false;
    if (!isMap(window.CODEBOT_LOCALE_ITEMS) || !isMap(window.CODEBOT_LOCALE_ITEMS[tag])) return false;
    if (!isMap(window.CODEBOT_LOCALE_BLOCKLY) || !isMap(window.CODEBOT_LOCALE_BLOCKLY[tag])) return false;
    const definitions = window.CODEBOT_DEFINITIONS;
    if (!isMap(definitions) || !isMap(definitions.words) || !isMap(definitions.words[tag])) return false;
    const words = definitions.words[tag];
    return isMap(words.blocks) && isMap(words.values) && isMap(words.categories) && isMap(words.hints);
  }

  async function loadTag(tag) {
    const entry = index.find(function (item) { return item.tag === tag; });
    if (!entry) throw new Error("unknown locale");
    if (loaded.has(tag)) return loaded.get(tag);
    const promise = (async function () {
      clearTag(tag);
      await loadScript(entry.script);
      if (!validPack(tag)) throw new Error("locale data");
      if (typeof entry.vendor === "string" && entry.vendor !== "") {
        const vendor = await loadVendor(entry.vendor);
        const own = isMap(window.CODEBOT_LOCALE_BLOCKLY[tag]) ? window.CODEBOT_LOCALE_BLOCKLY[tag] : {};
        window.CODEBOT_LOCALE_BLOCKLY[tag] = Object.assign({}, vendor, own);
      }
      if (!validPack(tag)) throw new Error("locale data");
      return tag;
    })();
    loaded.set(tag, promise);
    try {
      await promise;
    } catch (e) {
      loaded.delete(tag);
      clearTag(tag);
      throw e;
    }
    return promise;
  }

  function populate(select, active) {
    if (!select) return;
    select.textContent = "";
    for (const entry of index) {
      const option = document.createElement("option");
      option.value = entry.tag;
      option.textContent = entry.name;
      select.appendChild(option);
    }
    select.value = active;
  }

  async function init(options) {
    const opts = options || {};
    const candidates = [];
    if (typeof opts.linkLang === "string" && opts.linkLang !== "") candidates.push(opts.linkLang);
    const manual = readManual();
    if (manual) candidates.push(manual);
    if (Array.isArray(navigator.languages)) candidates.push.apply(candidates, navigator.languages);
    if (typeof navigator.language === "string") candidates.push(navigator.language);
    candidates.push("en");
    let chosen = resolve(candidates);
    const base = findTag("en");
    if (base) {
      try { await loadTag(base); } catch (e) { /* base files stay usable */ }
    }
    if (chosen !== (base || "en")) {
      try { await loadTag(chosen); } catch (e) { chosen = base || "en"; }
    }
    if (!isMap(window.CODEBOT_TEXT.en)) window.CODEBOT_TEXT.en = {};
    if (!isMap(window.CODEBOT_LOCALE_ITEMS.en)) window.CODEBOT_LOCALE_ITEMS.en = {};
    if (!isMap(window.CODEBOT_LOCALE_BLOCKLY.en)) window.CODEBOT_LOCALE_BLOCKLY.en = {};
    populate(document.getElementById("language"), chosen);
    return { tag: chosen };
  }

  window.CodebotI18n = {
    init,
    load: loadTag,
    supported: function (tag) { return findTag(tag); },
    remember,
    populate
  };
})();
