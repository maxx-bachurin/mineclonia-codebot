"use strict";
/* SPDX-License-Identifier: GPL-3.0-or-later */
(function () {
  const D = window.CODEBOT_DEFINITIONS;
  const TEXTS = window.CODEBOT_TEXT;
  const Hints = window.CODEBOT_HINTS;
  const LIMITS = D.limits;
  const DEFS = new Map();
  for (const def of D.blocks) DEFS.set(def.type, def);
  const ITEMS = D.items;
  const CATEGORIES = D.categories;
  const STORAGE_KEY = "codebot:blocks";
  const KEY_STORAGE = "codebot_key";
  const HELPER_CLOSED_KEY = "codebot_helper_closed";
  const OPENED_EXAMPLE_KEY = "codebot_opened_example";
  const PREFIX = "codebot1.";
  const MAX_TEXT_BYTES = 262144;
  const MAX_CODE_CHARS = 16384;
  const OTHER = "\u0000codebot-other";
  const NEW_VAR = "\u0000codebot-new-variable";
  const EN_BLOCKLY_MSG = window.CODEBOT_EN_BLOCKLY_MSG || {};

  const $ = (id) => document.getElementById(id);
  const workspaceEl = $("workspace");
  const topbar = $("topbar");
  const copyBtn = $("copy");
  const loadBtn = $("load");
  const runBtn = $("run");
  const sendBtn = $("send");
  const stopBtn = $("stop");
  const moreBtn = $("more");
  const connectBtn = $("connect");
  const moreMenu = $("more-menu");
  const stateEl = $("state");
  const languageSelect = $("language");
  const languageLabel = $("language-label");
  const languageBox = $("language-box");
  const toolbar = $("toolbar");
  const helpBtn = $("help");
  const messageEl = $("message");
  const worldPausedEl = $("world-paused");
  const deferredStatusEl = $("deferred-status");
  const deferredLabelEl = $("deferred-label");
  const deferredCancelEl = $("deferred-cancel");
  const agentNameEl = $("agent-name");
  const codeBox = $("code-box");
  const codeTitle = $("code-title");
  const codeText = $("code-text");
  const codeOk = $("code-ok");
  const codeClose = $("code-close");
  const pairBox = $("pair");
  const pairTitle = $("pair-title");
  const pairInfo = $("pair-info");
  const pairCode = $("pair-code");
  const pairMessage = $("pair-message");
  const pairOk = $("pair-ok");
  const pairLater = $("pair-later");
  const helperBtn = $("helper-btn");
  const helperCard = $("helper");
  const helperTitle = $("helper-title");
  const helperNote = $("helper-note");
  const helperEmpty = $("helper-empty");
  const helperBody = $("helper-body");
  const helperHint = $("helper-hint");
  const helperTask = $("helper-task");
  const helperTaskLabel = $("helper-task-label");
  const helperTaskTitle = $("helper-task-title");
  const helperTaskText = $("helper-task-text");
  const helperExample = $("helper-example");
  const helperExampleLabel = $("helper-example-label");
  const helperExampleTitle = $("helper-example-title");
  const helperExampleNote = $("helper-example-note");
  const helperDone = $("helper-done");
  const helperLook = $("helper-look");
  const helperNotNow = $("helper-not-now");
  const helperNext = $("helper-next");
  const helperClose = $("helper-close");
  const luaBtn = $("lua-btn");
  const luaTitle = $("lua-title");
  const luaNote = $("lua-note");
  const luaBody = $("lua-body");
  const luaText = $("lua-text");
  const luaEmpty = $("lua-empty");
  const luaClose = $("lua-close");
  const programsBtn = $("programs-btn");
  const mcpBtn = $("mcp-btn");
  const clearBtn = $("clear-btn");
  const mcpDialog = $("mcp-dialog");
  const mcpTitle = $("mcp-title");
  const mcpBody = $("mcp-body");
  const mcpClose = $("mcp-close");
  const programsDialog = $("programs-dialog");
  const programsTitle = $("programs-title");
  const programsName = $("programs-name");
  const programsSave = $("programs-save");
  const programsMessage = $("programs-message");
  const programsList = $("programs-list");
  const programsEmpty = $("programs-empty");
  const programsClose = $("programs-close");
  const programsSavedTab = $("programs-saved-tab");
  const programsHistoryTab = $("programs-history-tab");
  const programsSavedPanel = $("programs-saved-panel");
  const programsHistoryPanel = $("programs-history-panel");
  const historyList = $("history-list");
  const historyEmpty = $("history-empty");
  const historyWarning = $("history-warning");
  const confirmDialog = $("confirm-dialog");
  const confirmText = $("confirm-text");
  const confirmOk = $("confirm-ok");
  const confirmCancel = $("confirm-cancel");

  let currentLang = "en";
  let workspace = null;
  let agentName = "";
  let hasRealDraft = false;
  let programsTab = "saved";
  let codeMode = "load";
  let suppressChange = false;
  let inOrphanUpdate = false;
  let directKey = null;
  let gameState = "idle";
  let worldKnown = false;
  let worldPaused = false;
  let worldEpoch = 0;
  let worldStatusSeq = 0;
  let canDefer = false;
  let deferred = null;
  let deferredCancelPending = false;
  let encodingActive = false;
  let encodingToken = 0;
  let pausedBarHeight = 0;
  let pausedNoticeHeight = 0;
  let pendingRequests = 0;
  let actionPending = 0;
  let requestSeq = 0;
  let latestActionSeq = 0;
  let pollTimer = null;
  let moreOpen = false;
  let currentLayout = "wide";
  let layoutTimer = null;
  let headerArrangement = null;
  let messageTimer = null;
  let pairingPossible = false;
  let pairOpen = false;
  let pairPending = false;
  let pairSeq = 0;
  let resumeAfterPair = false;
  let hasHelper = false;
  let seenNews = 0;
  let closedNews = 0;
  let helperNews = null;
  let helperOrder = ["hint", "task", "example"];
  let appliedHelperOrder = "";
  let helperLookBusy = false;
  let openedExampleKey = null;
  let noAnswerTold = false;
  let luaLineEntries = [];
  let luaBlockInfo = new Map();
  let draftTimer = null;
  let draftSeq = 0;
  let lastCode = null;
  const PROGRAM_PREFIX = "codebot_program:";
  let mcpTrigger = null;
  let programsTrigger = null;
  let confirmTrigger = null;
  let confirmAction = null;
  let connectionWarning = null;

  function t(key, params) {
    const lang = TEXTS[currentLang] ? currentLang : "en";
    let s = TEXTS[lang][key];
    if (s === undefined) s = TEXTS.en[key];
    if (s === undefined) return key;
    if (params) {
      s = s.replace(/\{(\w+)\}/g, (m, k) => params[k] !== undefined ? String(params[k]) : m);
    }
    return s;
  }

  function setText(el, value) {
    if (el.textContent !== value) el.textContent = value;
  }

  function setMessage(text, good) {
    const value = text || "";
    if (messageTimer !== null) {
      clearTimeout(messageTimer);
      messageTimer = null;
    }
    setText(messageEl, value);
    if (value && good === true) {
      messageTimer = setTimeout(function () {
        messageTimer = null;
        if (messageEl.textContent === value) messageEl.textContent = "";
      }, 8000);
    }
  }

  function clone(v) {
    return JSON.parse(JSON.stringify(v));
  }

  function hasOwn(obj, key) {
    return Object.prototype.hasOwnProperty.call(obj, key);
  }

  function isObj(v) {
    return v !== null && typeof v === "object" && !Array.isArray(v);
  }

  const encoder = new TextEncoder();

  function validFieldText(s, maxBytes, allowEmpty) {
    if (typeof s !== "string") return false;
    if (!allowEmpty && s.length === 0) return false;
    for (let i = 0; i < s.length; i++) {
      const c = s.charCodeAt(i);
      let cp = c;
      if (c >= 0xD800 && c <= 0xDBFF) {
        if (i + 1 >= s.length) return false;
        const d = s.charCodeAt(i + 1);
        if (d < 0xDC00 || d > 0xDFFF) return false;
        cp = 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
        i++;
      } else if (c >= 0xDC00 && c <= 0xDFFF) {
        return false;
      }
      if (cp < 0x20) return false;
    }
    return encoder.encode(s).length <= maxBytes;
  }

  function fail(key, params) {
    throw new Error(t(key, params));
  }

  function checkType(type) {
    if (type === "num") return "Number";
    if (type === "bool") return "Boolean";
    if (type === "any") return null;
    return type;
  }

  function validateProgram(input) {
    const seen = new Set();
    let count = 0;

    function enter(obj) {
      if (!isObj(obj) && !Array.isArray(obj)) fail("err_invalid");
      if (seen.has(obj)) fail("err_invalid");
      seen.add(obj);
    }

    function checkNode(node, expectKind, depth) {
      if (!isObj(node)) fail("err_invalid");
      enter(node);
      count++;
      if (count > LIMITS.max_nodes) fail("err_too_many", { n: LIMITS.max_nodes });
      if (depth > LIMITS.max_depth) fail("err_too_deep", { n: LIMITS.max_depth });
      if (!hasOwn(node, "type") || typeof node.type !== "string" || !DEFS.has(node.type)) fail("err_invalid");
      const def = DEFS.get(node.type);
      if (def.kind !== expectKind) fail("err_invalid");
      const allowed = new Set(["type"]);
      if (def.fields.length) allowed.add("fields");
      if (def.args.length) allowed.add("args");
      if (def.body) allowed.add("body");
      if (def.else_body) allowed.add("else_body");
      for (const k of Object.keys(node)) {
        if (!allowed.has(k)) fail("err_invalid");
      }
      const out = { type: def.type };

      if (def.fields.length) {
        if (!hasOwn(node, "fields") || !isObj(node.fields)) fail("err_invalid");
        const fields = node.fields;
        enter(fields);
        const names = new Set(def.fields.map((f) => f.name));
        for (const k of Object.keys(fields)) {
          if (!names.has(k)) fail("err_invalid");
        }
        out.fields = {};
        for (const fd of def.fields) {
          if (!hasOwn(fields, fd.name)) fail("err_invalid");
          const v = fields[fd.name];
          if (fd.kind === "enum") {
            if (typeof v !== "string" || !fd.values.includes(v)) fail("err_invalid");
          } else if (fd.kind === "number") {
            if (typeof v !== "number" || !Number.isFinite(v) || Math.abs(v) > LIMITS.max_number) {
              fail("err_number");
            }
          } else if (fd.kind === "text" || fd.kind === "item") {
            if (!validFieldText(v, LIMITS.max_text, true)) fail("err_bad_text");
          } else if (fd.kind === "name") {
            if (!validFieldText(v, LIMITS.max_name, false)) fail("err_bad_name");
          } else {
            fail("err_invalid");
          }
          out.fields[fd.name] = v;
        }
      }

      if (def.args.length) {
        if (!hasOwn(node, "args") || !isObj(node.args)) fail("err_invalid");
        const args = node.args;
        enter(args);
        const names = new Set(def.args.map((a) => a.name));
        for (const k of Object.keys(args)) {
          if (!names.has(k)) fail("err_invalid");
        }
        out.args = {};
        for (const ad of def.args) {
          if (!hasOwn(args, ad.name)) fail("err_invalid");
          const child = checkNode(args[ad.name], "reporter", depth + 1);
          const cdef = DEFS.get(child.type);
          if (!(cdef.output === ad.type || cdef.output === "any" || ad.type === "any")) {
            fail("err_invalid");
          }
          out.args[ad.name] = child;
        }
      }

      if (def.body) {
        const body = (!hasOwn(node, "body") || node.body === null) ? [] : node.body;
        out.body = checkList(body, depth + 1);
      }
      if (def.else_body) {
        const other = (!hasOwn(node, "else_body") || node.else_body === null) ? [] : node.else_body;
        out.else_body = checkList(other, depth + 1);
      }
      return out;
    }

    function checkList(list, depth) {
      if (!Array.isArray(list)) fail("err_invalid");
      enter(list);
      const out = [];
      for (const item of list) out.push(checkNode(item, "stmt", depth));
      return out;
    }

    if (!isObj(input)) fail("err_invalid");
    enter(input);
    if (!hasOwn(input, "version") || input.version !== 1) fail("err_invalid");
    for (const k of Object.keys(input)) {
      if (k !== "version" && k !== "body") fail("err_invalid");
    }
    const body = (!hasOwn(input, "body") || input.body === null) ? [] : input.body;
    return { version: 1, body: checkList(body, 1) };
  }

  function countStatements(node) {
    let n = 0;
    if (!Array.isArray(node)) return 0;
    for (const stmt of node) {
      n++;
      if (Array.isArray(stmt.body)) n += countStatements(stmt.body);
      if (Array.isArray(stmt.else_body)) n += countStatements(stmt.else_body);
    }
    return n;
  }

  function applyBlocklyLanguage(lang) {
    const maps = window.CODEBOT_LOCALE_BLOCKLY || {};
    const target = Object.assign({}, EN_BLOCKLY_MSG, maps[lang] || {});
    window.CODEBOT_ACTIVE_BLOCKLY_MSG = Object.assign({}, target);
    for (const k of Object.keys(Blockly.Msg)) delete Blockly.Msg[k];
    Object.assign(Blockly.Msg, target);
  }

  function updateStaticTexts() {
    document.documentElement.lang = currentLang;
    copyBtn.textContent = t(currentLayout === "wide" ? "copy" : "copy_short");
    loadBtn.textContent = t("load");
    stopBtn.textContent = t("stop");
    moreBtn.textContent = t("more");
    connectBtn.textContent = t(directKey ? "another_bot" : "connect");
    pairTitle.textContent = t("pair_title");
    pairInfo.textContent = t("pair_info");
    pairOk.textContent = t("pair_ok");
    pairLater.textContent = t("pair_later");
    pairCode.setAttribute("aria-label", t("pair_code"));
    if (directKey) setText(stateEl, stateLabel(gameState));
    languageLabel.textContent = t("language");
    if (languageSelect.value !== currentLang) languageSelect.value = currentLang;
    codeTitle.textContent = t("code_title");
    codeClose.textContent = t("close");
    codeOk.textContent = t("ok");
    setText(agentNameEl, agentName || "");
    helperBtn.textContent = t("helper");
    helperBtn.setAttribute("aria-label", t("helper"));
    helperTitle.textContent = t("from_helper");
    helperNote.textContent = t("helper_note");
    helperEmpty.textContent = t("helper_empty");
    helperTaskLabel.textContent = t("task");
    helperDone.textContent = t("done");
    helperExampleLabel.textContent = t("example");
    helperLook.textContent = t("look_at_it");
    helperNotNow.textContent = t("not_now");
    helperNext.textContent = "\u25BC";
    helperNext.title = t("helper_next");
    helperNext.setAttribute("aria-label", t("helper_next"));
    helperClose.textContent = t("close");
    luaBtn.textContent = t("lua");
    luaBtn.title = t("lua_title");
    luaBtn.setAttribute("aria-label", t("lua"));
    luaTitle.textContent = t("lua_title");
    luaNote.textContent = t("lua_note");
    luaEmpty.textContent = t("lua_empty");
    luaClose.textContent = t("close");
    programsBtn.textContent = t("my_programs");
    programsBtn.setAttribute("aria-label", t("my_programs"));
    mcpBtn.textContent = t("mcp_help");
    mcpBtn.setAttribute("aria-label", t("mcp_help"));
    clearBtn.textContent = t("clear");
    mcpTitle.textContent = t("mcp_title");
    mcpBody.textContent = t("mcp_body");
    mcpClose.textContent = t("close");
    programsTitle.textContent = t("programs_title");
    programsName.placeholder = t("programs_name");
    programsName.setAttribute("aria-label", t("programs_name"));
    programsSave.textContent = t("program_save");
    programsClose.textContent = t("close");
    programsEmpty.textContent = t("programs_empty");
    programsSavedTab.textContent = t("programs_saved_tab");
    programsHistoryTab.textContent = t("programs_history_tab");
    historyEmpty.textContent = t("history_empty");
    historyWarning.textContent = t("history_memory_warning");
    confirmOk.textContent = t("confirm_ok");
    confirmCancel.textContent = t("confirm_cancel");
    if (dialogOpen(programsDialog)) {
      if (programsTab === "history") refreshHistory();
      else refreshPrograms();
    }
    updateHeader();
    updateWorldControls();
    Hints.setLanguage(currentLang);
    syncHelperLayout();
  }

  function layoutFor(width, height) {
    if (width >= 1000 && height >= 500) return "wide";
    if (width >= 600) return "middle";
    return "narrow";
  }

  function setLayoutAttributes(layout) {
    currentLayout = layout;
    document.body.dataset.layout = layout;
    document.body.dataset.short = (layout === "middle" && window.innerHeight < 500) ? "true" : "false";
  }

  function arrangeHeader(small, key) {
    const signature = currentLayout + "|" + (key ? "key" : "none");
    if (headerArrangement === signature) return;
    headerArrangement = signature;
    const headerItems = [];
    const menuItems = [];
    if (small) {
      if (key) {
        headerItems.push(runBtn, stopBtn, helperBtn, helpBtn, moreBtn);
        menuItems.push(sendBtn, copyBtn, loadBtn, connectBtn, luaBtn, languageBox);
      } else {
        headerItems.push(copyBtn, helperBtn, helpBtn, moreBtn);
        menuItems.push(loadBtn, connectBtn, luaBtn, languageBox);
      }
    } else if (key) {
      headerItems.push(runBtn, sendBtn, stopBtn, helperBtn, luaBtn, helpBtn, moreBtn);
      menuItems.push(copyBtn, loadBtn, connectBtn);
    } else {
      headerItems.push(copyBtn, loadBtn, connectBtn, helperBtn, luaBtn, helpBtn, moreBtn);
    }
    menuItems.push(programsBtn, mcpBtn, clearBtn);
    for (const el of headerItems) toolbar.appendChild(el);
    if (small) moreMenu.appendChild(languageBox);
    else topbar.appendChild(languageBox);
    for (const el of menuItems) moreMenu.appendChild(el);
    toolbar.appendChild(moreMenu);
  }

  function updateHeader() {
    const small = currentLayout !== "wide";
    const key = !!directKey;
    arrangeHeader(small, key);
    runBtn.hidden = !key;
    sendBtn.hidden = !key;
    stopBtn.hidden = !key;
    copyBtn.hidden = false;
    loadBtn.hidden = false;
    helperBtn.hidden = !(key && hasHelper);
    luaBtn.hidden = false;
    programsBtn.hidden = false;
    mcpBtn.hidden = false;
    clearBtn.hidden = false;
    helpBtn.hidden = false;
    moreBtn.hidden = false;
    connectBtn.hidden = !pairingPossible;
    moreMenu.hidden = !moreOpen;
    moreBtn.setAttribute("aria-expanded", moreOpen ? "true" : "false");
  }

  function hasOpenWidget() {
    if (codeBox && !codeBox.hidden) return true;
    if (Blockly.WidgetDiv.isVisible()) return true;
    if (Blockly.DropDownDiv.isVisible()) return true;
    if (workspace && workspace.isDragging()) return true;
    return false;
  }

  function scheduleLayoutCheck() {
    if (layoutTimer !== null) return;
    layoutTimer = setTimeout(function () {
      layoutTimer = null;
      if (layoutFor(window.innerWidth, window.innerHeight) !== currentLayout) {
        if (hasOpenWidget()) scheduleLayoutCheck();
        else applyViewportLayout();
      } else {
        document.body.dataset.short = (currentLayout === "middle" && window.innerHeight < 500) ? "true" : "false";
        syncHelperLayout();
      }
    }, 100);
  }

  function applyViewportLayout() {
    const want = layoutFor(window.innerWidth, window.innerHeight);
    if (want === currentLayout) {
      document.body.dataset.short = (currentLayout === "middle" && window.innerHeight < 500) ? "true" : "false";
      syncHelperLayout();
      return;
    }
    if (hasOpenWidget()) {
      scheduleLayoutCheck();
      return;
    }
    const state = workspace ? workspaceSnapshot() : null;
    setLayoutAttributes(want);
    moreOpen = false;
    Hints.stopSpeaking();
    updateStaticTexts();
    if (workspace) {
      injectWorkspace();
      loadState(state);
    }
    updateHintSelection(true);
    syncHelperLayout();
  }

  function onViewportResize() {
    syncWorldPausedLayout();
    if (!workspace) return;
    const want = layoutFor(window.innerWidth, window.innerHeight);
    if (want !== currentLayout && hasOpenWidget()) {
      scheduleLayoutCheck();
      return;
    }
    applyViewportLayout();
  }

  function findSelectedBlock() {
    const b = Blockly.common.getSelected();
    if (!b || b.workspace !== workspace || b.isDisposed()) return null;
    if (typeof b.type !== "string" || !b.type.startsWith("cb_")) return null;
    return b;
  }

  function hintTypeOf(block) {
    if (!block) return "start";
    const type = block.type === "cb_start" ? "start" : block.type.slice(3);
    const words = D.words[currentLang] || D.words.en;
    return words.hints && words.hints[type] !== undefined ? type : "start";
  }

  function updateHintSelection(force) {
    const block = findSelectedBlock();
    Hints.showHint(hintTypeOf(block), block ? block.id : null, force);
    updateLuaCurrent();
  }

  function flyoutIsVisible() {
    if (!workspace) return false;
    const flyout = workspace.getFlyout();
    return !!(flyout && flyout.isVisible());
  }

  function updateHintVisibility() {
    Hints.setFlyoutVisible(flyoutIsVisible());
  }

  function onHintWorkspaceEvent(ev) {
    if (!ev) return;
    if (ev.type === Blockly.Events.BLOCK_CREATE) handleFlyoutTapCreate(ev);
    if (ev.type === Blockly.Events.SELECTED || ev.type === Blockly.Events.CREATE || ev.type === Blockly.Events.DELETE) {
      updateHintSelection(false);
    }
    if (ev.type === Blockly.Events.TOOLBOX_ITEM_SELECT || ev.type === Blockly.Events.BLOCK_DRAG || ev.type === Blockly.Events.FINISHED_LOADING) {
      updateHintVisibility();
    }
  }

  function blockPathRect(block) {
    if (!block) return null;
    const root = block.getSvgRoot();
    if (!root) return null;
    const path = root.querySelector("path") || root;
    const r = path.getBoundingClientRect();
    return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height };
  }

  function rectsOverlap(a, b, margin) {
    const m = margin || 0;
    return a.left < b.right + m && a.right > b.left - m && a.top < b.bottom + m && a.bottom > b.top - m;
  }

  function blockAreaRect() {
    const ws = workspaceEl.getBoundingClientRect();
    const head = topbar.getBoundingClientRect();
    const box = document.querySelector(".blocklyToolbox");
    const bar = box ? box.getBoundingClientRect() : null;
    let left = ws.left + 8;
    let top = Math.max(ws.top, head.bottom) + 8;
    let right = ws.right - 8;
    let bottom = Math.min(ws.bottom, window.innerHeight) - 8;
    if (currentLayout === "narrow") {
      if (bar) bottom = Math.min(bottom, bar.top - 8);
    } else if (bar) {
      left = Math.max(left, bar.right + 8);
    }
    return { left: left, top: top, right: right, bottom: bottom };
  }

  function existingBlockRects(exclude) {
    const out = [];
    if (!workspace) return out;
    for (const b of workspace.getAllBlocks(false)) {
      if (b === exclude || b.isShadow() || b.isInFlyout) continue;
      const r = blockPathRect(b);
      if (r && r.width > 0 && r.height > 0) out.push(r);
    }
    return out;
  }

  function findFreeScreenSpot(width, height, obstacles, card, area) {
    const margin = 8;
    if (!(width > 0 && height > 0)) return null;
    for (let y = area.top; y + height <= area.bottom; y += 8) {
      for (let x = area.left; x + width <= area.right; x += 8) {
        const r = { left: x, top: y, right: x + width, bottom: y + height };
        if (card && rectsOverlap(r, card, margin)) continue;
        let bad = false;
        for (const o of obstacles) {
          if (rectsOverlap(r, o, margin)) { bad = true; break; }
        }
        if (!bad) return { left: x, top: y };
      }
    }
    return null;
  }

  function moveBlockToScreen(block, left, top) {
    const scale = workspace.getScale();
    for (let i = 0; i < 4; i++) {
      const r = blockPathRect(block);
      if (!r) return;
      const dx = (left - r.left) / scale;
      const dy = (top - r.top) / scale;
      if (Math.abs(dx) < 0.05 && Math.abs(dy) < 0.05) break;
      block.moveBy(dx, dy);
    }
  }

  function placeBlockBelowContent(block, width, height, card, area) {
    let maxBottom = -Infinity;
    let minLeft = Infinity;
    for (const b of workspace.getAllBlocks(false)) {
      if (b === block || b.isShadow() || b.isInFlyout) continue;
      const p = b.getRelativeToSurfaceXY();
      const hw = b.getHeightWidth();
      if (p.y + hw.height > maxBottom) maxBottom = p.y + hw.height;
      if (p.x < minLeft) minLeft = p.x;
    }
    if (!isFinite(maxBottom)) maxBottom = 0;
    if (!isFinite(minLeft)) minLeft = 0;
    const pos = block.getRelativeToSurfaceXY();
    block.moveBy(minLeft - pos.x, maxBottom + 40 - pos.y);
    workspace.centerOnBlock(block.id);
    const inside = (r) => r && r.left >= area.left - 0.5 && r.top >= area.top - 0.5 && r.right <= area.right + 0.5 && r.bottom <= area.bottom + 0.5;
    let r = blockPathRect(block);
    if (inside(r) && !(card && rectsOverlap(r, card, 8))) return;
    const target = findFreeScreenSpot(width, height, [], card, area);
    if (!target) return;
    for (let i = 0; i < 4; i++) {
      r = blockPathRect(block);
      if (!r) return;
      const dx = target.left - r.left;
      const dy = target.top - r.top;
      if (Math.abs(dx) < 1 && Math.abs(dy) < 1) break;
      workspace.scroll(workspace.scrollX + dx, workspace.scrollY + dy, false);
    }
  }

  function placeTappedBlock(block, group) {
    if (!workspace || !block || block.isDisposed()) return;
    const r0 = blockPathRect(block);
    if (!r0) return;
    let bw = r0.width, bh = r0.height;
    if (!(bw > 0 && bh > 0)) {
      const hw = block.getHeightWidth();
      const scale = workspace.getScale();
      bw = hw.width * scale;
      bh = hw.height * scale;
    }
    const type = block.type === "cb_start" ? "start" : block.type.slice(3);
    const card = Hints.cardRectFor(type);
    const obstacles = existingBlockRects(block);
    const area = blockAreaRect();
    const spot = findFreeScreenSpot(bw, bh, obstacles, card, area);
    const previousGroup = Blockly.Events.getGroup();
    const previousRecordUndo = Blockly.Events.getRecordUndo();
    if (group) Blockly.Events.setGroup(group);
    Blockly.Events.setRecordUndo(true);
    try {
      if (spot) moveBlockToScreen(block, spot.left, spot.top);
      else placeBlockBelowContent(block, bw, bh, card, area);
    } finally {
      Blockly.Events.setGroup(previousGroup);
      Blockly.Events.setRecordUndo(previousRecordUndo);
    }
    Blockly.common.setSelected(block);
    updateHintSelection(false);
    saveLocal();
    updateHintVisibility();
  }

  function handleFlyoutTapCreate(ev) {
    if (!workspace || !ev || !ev.ids || ev.recordUndo !== true) return;
    if (workspace.isDragging()) return;
    let block = null;
    for (const id of ev.ids) {
      const b = workspace.getBlockById(id);
      if (b && !b.isInFlyout && !b.getParent()) { block = b; break; }
    }
    if (!block || block.isDragging()) return;
    if (!ev.json || (ev.json.x === 0 && ev.json.y === 0)) return;
    placeTappedBlock(block, ev.group);
  }

  // Custom fields that refuse values the game would refuse.
  class CbNumberField extends Blockly.FieldNumber {
    constructor(value, config) {
      super(value === undefined ? 0 : value, undefined, undefined, undefined, undefined, config || {});
    }
    doClassValidation_(newValue) {
      if (typeof newValue === "number") {
        if (!Number.isFinite(newValue) || Math.abs(newValue) > LIMITS.max_number) return null;
        return newValue;
      }
      if (typeof newValue !== "string") return null;
      if (!/^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$/.test(newValue)) return null;
      const n = Number(newValue);
      if (!Number.isFinite(n) || Math.abs(n) > LIMITS.max_number) return null;
      return n;
    }
    static fromJson(options) {
      return new CbNumberField(options.value, options);
    }
  }

  class CbTextField extends Blockly.FieldTextInput {
    constructor(value, config) {
      super(value === undefined ? "" : value, undefined, config || {});
    }
    doClassValidation_(newValue) {
      if (typeof newValue !== "string") return null;
      if (!validFieldText(newValue, LIMITS.max_text, true)) return null;
      return newValue;
    }
    static fromJson(options) {
      return new CbTextField(options.text, options);
    }
  }

  class CbDropdownField extends Blockly.FieldDropdown {
    static fromJson(options) {
      return new this(options);
    }
    getOptions() {
      return super.getOptions(false);
    }
    doValueUpdate_(value) {
      super.doValueUpdate_(value);
      const options = this.getOptions();
      for (const option of options) {
        if (option !== Blockly.FieldDropdown.SEPARATOR && option[1] === this.getValue()) {
          this.selectedOption = option;
          break;
        }
      }
    }
  }

  function itemLabelFor(id) {
    const names = (window.CODEBOT_LOCALE_ITEMS && window.CODEBOT_LOCALE_ITEMS[currentLang]) || {};
    if (typeof names[id] === "string" && names[id] !== "") return names[id];
    const row = ITEMS.find((x) => x[0] === id);
    return row ? (row[1] || row[0]) : id;
  }

  class CbItemField extends CbDropdownField {
    constructor(options) {
      const menu = function () {
        const out = ITEMS.map((row) => [itemLabelFor(row[0]), row[0]]);
        const cur = this ? this.getValue() : "";
        if (typeof cur === "string" && cur !== OTHER && !out.some((o) => o[1] === cur)) {
          out.unshift([cur === "" ? t("empty_item") : cur, cur]);
        }
        out.push([t("other_item"), OTHER]);
        return out;
      };
      const validator = (value) => {
        if (value === OTHER) {
          const entered = window.prompt(t("prompt_item"), "");
          if (entered === null) return null;
          const s = String(entered);
          if (!validFieldText(s, LIMITS.max_text, true)) {
            setMessage(t("err_bad_item"));
            return null;
          }
          return s;
        }
        return value;
      };
      super(menu, validator, options || {});
    }
    doClassValidation_(newValue) {
      if (typeof newValue !== "string") return null;
      if (newValue === OTHER) return newValue;
      if (!validFieldText(newValue, LIMITS.max_text, true)) return null;
      return newValue;
    }
    getText_() {
      const cur = this.getValue();
      if (cur === OTHER) return t("other_item");
      if (cur === "") return t("empty_item");
      if (typeof cur === "string" && cur !== "") return itemLabelFor(cur);
      return "";
    }
  }

  function variableNamesInUse() {
    const names = [];
    const seen = new Set();
    if (workspace) {
      for (const block of workspace.getAllBlocks(false)) {
        if (block.type === "cb_set_var" || block.type === "cb_change_var" || block.type === "cb_get_var") {
          const field = block.getField("name");
          if (field) {
            const value = field.getValue();
            if (typeof value === "string" && !seen.has(value)) {
              seen.add(value);
              names.push(value);
            }
          }
        }
      }
    }
    return names.sort();
  }

  class CbNameField extends CbDropdownField {
    constructor(options) {
      const menu = function () {
        const out = variableNamesInUse().map((name) => [name, name]);
        const cur = this ? this.getValue() : "";
        if (typeof cur === "string" && cur !== NEW_VAR && !out.some((o) => o[1] === cur)) {
          out.unshift([cur === "" ? t("err_bad_name") : cur, cur]);
        }
        out.push([t("new_var"), NEW_VAR]);
        return out;
      };
      const validator = (value) => {
        if (value === NEW_VAR) {
          const entered = window.prompt(t("prompt_var"), "");
          if (entered === null) return null;
          const s = String(entered);
          if (!validFieldText(s, LIMITS.max_name, false)) {
            setMessage(t("err_bad_name"));
            return null;
          }
          return s;
        }
        return value;
      };
      super(menu, validator, options || {});
    }
    doClassValidation_(newValue) {
      if (typeof newValue !== "string") return null;
      if (newValue === NEW_VAR) return newValue;
      if (!validFieldText(newValue, LIMITS.max_name, false)) return null;
      return newValue;
    }
    getText_() {
      const cur = this.getValue();
      return typeof cur === "string" ? cur : "";
    }
  }

  Blockly.fieldRegistry.register("field_codebot_number", CbNumberField);
  Blockly.fieldRegistry.register("field_codebot_text", CbTextField);
  Blockly.fieldRegistry.register("field_codebot_item", CbItemField);
  Blockly.fieldRegistry.register("field_codebot_name", CbNameField);

  function fieldArg(def, fd) {
    const values = D.words[currentLang].values[def.type + "." + fd.name] || {};
    if (fd.kind === "enum") {
      return {
        type: "field_dropdown",
        name: fd.name,
        options: fd.values.map((v) => [values[v] !== undefined ? values[v] : v, v])
      };
    }
    if (fd.kind === "number") return { type: "field_codebot_number", name: fd.name, value: fd.default };
    if (fd.kind === "text") return { type: "field_codebot_text", name: fd.name, text: fd.default };
    if (fd.kind === "item") return { type: "field_codebot_item", name: fd.name };
    if (fd.kind === "name") return { type: "field_codebot_name", name: fd.name };
    return { type: "field_label", text: "" };
  }

  function blockJson(def) {
    const template = D.words[currentLang].blocks[def.type] || def.type;
    const args = [];
    let message = "";
    let last = 0;
    const re = /\{(\w+)\}/g;
    let match;
    while ((match = re.exec(template)) !== null) {
      message += template.slice(last, match.index);
      const name = match[1];
      const fd = def.fields.find((f) => f.name === name);
      const ad = def.args.find((a) => a.name === name);
      if (fd) {
        args.push(fieldArg(def, fd));
      } else if (ad) {
        args.push({ type: "input_value", name: ad.name, check: checkType(ad.type) });
      } else {
        message += "{" + name + "}";
        last = match.index + match[0].length;
        continue;
      }
      message += "%" + args.length;
      last = match.index + match[0].length;
    }
    message += template.slice(last);
    const json = {
      type: "cb_" + def.type,
      message0: message,
      args0: args,
      inputsInline: true,
      style: def.category === "literal" ? "literal" : def.category
    };
    let row = 1;
    if (def.body) {
      json["message" + row] = "%1";
      json["args" + row] = [{ type: "input_statement", name: "body" }];
      row++;
    }
    if (def.else_body) {
      json["message" + row] = D.words[currentLang].else || "else";
      json["args" + row] = [];
      row++;
      json["message" + row] = "%1";
      json["args" + row] = [{ type: "input_statement", name: "else_body" }];
      row++;
    }
    if (def.kind === "stmt") {
      json.previousStatement = null;
      json.nextStatement = null;
    } else {
      json.output = checkType(def.output);
    }
    return json;
  }

  function defineBlocks() {
    for (const def of D.blocks) {
      const type = "cb_" + def.type;
      const hintType = def.type;
      Blockly.Blocks[type] = {
        init: function () {
          this.jsonInit(blockJson(def));
          for (const fd of def.fields) {
            this.setFieldValue(fd.default, fd.name);
          }
          this.setTooltip(function () { return Hints.hintFor(hintType, currentLang); });
        }
      };
    }
    Blockly.Blocks.cb_start = {
      init: function () {
        this.jsonInit({
          type: "cb_start",
          message0: t("when_started"),
          nextStatement: null,
          style: "control"
        });
        this.setDeletable(false);
        this.setMovable(false);
        this.setTooltip(function () { return Hints.hintFor("start", currentLang); });
      }
    };
  }

  function shadowState(node) {
    const def = DEFS.get(node.type);
    const state = { type: "cb_" + node.type };
    if (def.fields.length) {
      state.fields = {};
      for (const fd of def.fields) state.fields[fd.name] = node.fields[fd.name];
    }
    return state;
  }

  function toolboxBlock(def) {
    const item = { kind: "block", type: "cb_" + def.type };
    if (def.args.length) {
      item.inputs = {};
      for (const ad of def.args) {
        item.inputs[ad.name] = { shadow: shadowState(ad.default) };
      }
    }
    return item;
  }

  function buildToolbox() {
    const byCategory = new Map();
    for (const c of CATEGORIES) {
      byCategory.set(c, D.blocks.filter((def) => def.category === c).map(toolboxBlock));
    }
    for (const def of D.blocks) {
      if (byCategory.has(def.category)) continue;
      const target = byCategory.has("operators") ? "operators" : CATEGORIES[CATEGORIES.length - 1];
      byCategory.get(target).push(toolboxBlock(def));
    }
    const randomDef = D.blocks.find((def) => def.type === "random");
    if (randomDef && byCategory.has("variables")) byCategory.get("variables").push(toolboxBlock(randomDef));
    const words = D.words[currentLang];
    return {
      kind: "categoryToolbox",
      contents: CATEGORIES.map((c) => ({
        kind: "category",
        name: words.categories[c] || c,
        categorystyle: c,
        contents: byCategory.get(c)
      }))
    };
  }

  function makeTheme() {
    const blockStyles = {};
    const categoryStyles = {};
    for (const c of CATEGORIES) {
      blockStyles[c] = { colourPrimary: D.colors[c] };
      categoryStyles[c] = { colour: D.colors[c] };
    }
    blockStyles.literal = { colourPrimary: "#8E7CC3" };
    return Blockly.Theme.defineTheme("codebot", {
      base: Blockly.Themes.Classic,
      blockStyles: blockStyles,
      categoryStyles: categoryStyles
    });
  }
  const cbTheme = makeTheme();

  function findStart() {
    if (!workspace) return null;
    return workspace.getTopBlocks(false).find((b) => b.type === "cb_start") || null;
  }

  function reachableFromStart() {
    const reachable = new Set();
    const visit = (block) => {
      if (!block || reachable.has(block)) return;
      reachable.add(block);
      for (const input of block.inputList) {
        if (input.connection) {
          const target = input.connection.targetBlock();
          if (target) visit(target);
        }
      }
      const next = block.getNextBlock ? block.getNextBlock() : null;
      if (next) visit(next);
    };
    const start = findStart();
    if (start) visit(start);
    return reachable;
  }

  function updateOrphans() {
    if (!workspace || inOrphanUpdate) return;
    inOrphanUpdate = true;
    const eventsWereEnabled = Blockly.Events.isEnabled();
    if (eventsWereEnabled) Blockly.Events.disable();
    try {
      const start = findStart();
      const reachable = reachableFromStart();
      for (const block of workspace.getAllBlocks(false)) {
        if (block.isShadow()) continue;
        if (block === start || reachable.has(block)) {
          block.setDisabledReason(false, "ORPHANED_BLOCK");
        } else {
          block.setDisabledReason(true, "ORPHANED_BLOCK");
        }
      }
    } finally {
      if (eventsWereEnabled) Blockly.Events.enable();
      inOrphanUpdate = false;
    }
  }

  function serializeNode(node) {
    const def = DEFS.get(node.type);
    const state = { type: "cb_" + node.type };
    if (def.fields.length) {
      state.fields = {};
      for (const fd of def.fields) state.fields[fd.name] = node.fields[fd.name];
    }
    if (def.args.length) {
      state.inputs = {};
      for (const ad of def.args) {
        state.inputs[ad.name] = {
          block: serializeNode(node.args[ad.name]),
          shadow: shadowState(ad.default)
        };
      }
    }
    if (def.body) {
      const chain = serializeChain(node.body);
      if (chain) {
        if (!state.inputs) state.inputs = {};
        state.inputs.body = { block: chain };
      }
    }
    if (def.else_body) {
      const chain = serializeChain(node.else_body);
      if (chain) {
        if (!state.inputs) state.inputs = {};
        state.inputs.else_body = { block: chain };
      }
    }
    return state;
  }

  function serializeChain(list) {
    if (!list || list.length === 0) return null;
    const states = list.map((node) => serializeNode(node));
    for (let i = states.length - 1; i > 0; i--) {
      states[i - 1].next = { block: states[i] };
    }
    return states[0];
  }

  function workspaceState(program) {
    const start = {
      type: "cb_start",
      x: 20,
      y: 20,
      deletable: false,
      movable: false
    };
    const chain = serializeChain(program.body);
    if (chain) start.next = { block: chain };
    return { blocks: { languageVersion: 0, blocks: [start] } };
  }

  function inputBlock(block, name) {
    const input = block.getInput(name);
    if (!input || !input.connection) return null;
    return input.connection.targetBlock();
  }

  function blockToNode(block) {
    if (!block || block.type.indexOf("cb_") !== 0) fail("err_invalid");
    const def = DEFS.get(block.type.slice(3));
    if (!def) fail("err_invalid");
    const out = { type: def.type };
    if (def.fields.length) {
      out.fields = {};
      for (const fd of def.fields) {
        let value = block.getFieldValue(fd.name);
        if (fd.kind === "number") value = Number(value);
        out.fields[fd.name] = value;
      }
    }
    if (def.args.length) {
      out.args = {};
      for (const ad of def.args) {
        const child = inputBlock(block, ad.name);
        out.args[ad.name] = child ? blockToNode(child) : clone(ad.default);
      }
    }
    if (def.body) out.body = statementChain(inputBlock(block, "body"));
    if (def.else_body) out.else_body = statementChain(inputBlock(block, "else_body"));
    return out;
  }

  function statementChain(first) {
    const out = [];
    const seen = new Set();
    let block = first;
    while (block && !seen.has(block)) {
      seen.add(block);
      out.push(blockToNode(block));
      block = block.getNextBlock ? block.getNextBlock() : null;
    }
    return out;
  }

  function program() {
    const start = findStart();
    if (!start) return { version: 1, body: [] };
    const next = start.getNextBlock ? start.getNextBlock() : null;
    return { version: 1, body: statementChain(next) };
  }

  function workspaceSnapshot() {
    if (!workspace) return workspaceState({ version: 1, body: [] });
    return Blockly.serialization.workspaces.save(workspace);
  }

  function countStateBlocks(state) {
    let count = 0;
    const visit = (block) => {
      if (!isObj(block)) return;
      count++;
      if (isObj(block.next) && isObj(block.next.block)) visit(block.next.block);
      if (isObj(block.inputs)) {
        for (const key of Object.keys(block.inputs)) {
          const conn = block.inputs[key];
          if (isObj(conn) && isObj(conn.block)) visit(conn.block);
        }
      }
    };
    if (state && isObj(state.blocks) && Array.isArray(state.blocks.blocks)) {
      for (const block of state.blocks.blocks) visit(block);
    }
    return count;
  }

  function hasExtraBlocks(state) {
    return countStateBlocks(state) > 1;
  }

  function sanitizeWorkspaceState(state) {
    try {
      if (!isObj(state) || !hasOwn(state, "blocks")) return null;
      const body = state.blocks;
      if (!isObj(body) || !Array.isArray(body.blocks)) return null;
      const seen = new Set();
      let startCount = 0;

      function fitsSlot(block, slotType) {
        if (!slotType) return true;
        if (!block || typeof block.type !== "string" || !block.type.startsWith("cb_")) return false;
        const def = DEFS.get(block.type.slice(3));
        if (!def) return false;
        return def.output === slotType || def.output === "any" || slotType === "any";
      }

      function sanitizeConnection(rawConn, expectKind, allowShadow, slotType) {
        if (!isObj(rawConn) || seen.has(rawConn)) return null;
        seen.add(rawConn);
        const out = {};
        if (hasOwn(rawConn, "block") && isObj(rawConn.block)) {
          const child = sanitizeBlock(rawConn.block, false, expectKind);
          if (child && fitsSlot(child, slotType)) out.block = child;
        }
        if (allowShadow && hasOwn(rawConn, "shadow") && isObj(rawConn.shadow)) {
          const shadow = sanitizeBlock(rawConn.shadow, false, expectKind);
          if (shadow && fitsSlot(shadow, slotType)) out.shadow = shadow;
        }
        if (!hasOwn(out, "block") && !hasOwn(out, "shadow")) return null;
        return out;
      }

      function validFieldValue(fd, value) {
        if (fd.kind === "enum") return typeof value === "string" && fd.values.includes(value);
        if (fd.kind === "number") return typeof value === "number" && Number.isFinite(value) && Math.abs(value) <= LIMITS.max_number;
        if (fd.kind === "text" || fd.kind === "item") return validFieldText(value, LIMITS.max_text, true);
        if (fd.kind === "name") return validFieldText(value, LIMITS.max_name, false);
        return false;
      }

      function sanitizeBlock(raw, top, expectKind) {
        if (!isObj(raw) || seen.has(raw)) return null;
        seen.add(raw);
        if (!hasOwn(raw, "type") || typeof raw.type !== "string") return null;
        const rawType = raw.type;
        let x, y;
        if (typeof raw.x === "number" && Number.isFinite(raw.x)) x = raw.x;
        if (typeof raw.y === "number" && Number.isFinite(raw.y)) y = raw.y;

        if (rawType === "cb_start") {
          if (!top) return null;
          startCount++;
          if (startCount > 1) return null;
          const out = {
            type: "cb_start",
            x: 20,
            y: 20,
            deletable: false,
            movable: false
          };
          if (hasOwn(raw, "next") && isObj(raw.next)) {
            const conn = sanitizeConnection(raw.next, "stmt", false);
            if (conn) out.next = conn;
          }
          return out;
        }

        if (!rawType.startsWith("cb_")) return null;
        const def = DEFS.get(rawType.slice(3));
        if (!def) return null;
        if (expectKind && def.kind !== expectKind) return null;

        const out = { type: rawType };
        if (top) {
          out.x = x === undefined ? 40 : x;
          out.y = y === undefined ? 40 : y;
        }
        if (def.fields.length) {
          const rawFields = (hasOwn(raw, "fields") && isObj(raw.fields) && !seen.has(raw.fields))
            ? raw.fields : null;
          if (rawFields) seen.add(rawFields);
          out.fields = {};
          for (const fd of def.fields) {
            const supplied = rawFields && hasOwn(rawFields, fd.name) ? rawFields[fd.name] : undefined;
            out.fields[fd.name] = validFieldValue(fd, supplied) ? supplied : fd.default;
          }
        }
        const hasInputs = def.args.length > 0 || def.body || def.else_body;
        if (hasInputs) {
          const rawInputs = (hasOwn(raw, "inputs") && isObj(raw.inputs) && !seen.has(raw.inputs))
            ? raw.inputs : null;
          if (rawInputs) seen.add(rawInputs);
          const inputs = {};
          for (const ad of def.args) {
            let conn = null;
            if (rawInputs && hasOwn(rawInputs, ad.name)) {
              conn = sanitizeConnection(rawInputs[ad.name], "reporter", true, ad.type);
            }
            if (!conn) conn = sanitizeConnection({ shadow: shadowState(ad.default) }, "reporter", true, ad.type);
            if (!conn) return null;
            inputs[ad.name] = conn;
          }
          for (const key of ["body", "else_body"]) {
            if ((key === "body" && !def.body) || (key === "else_body" && !def.else_body)) continue;
            if (rawInputs && hasOwn(rawInputs, key)) {
              const conn = sanitizeConnection(rawInputs[key], "stmt", false);
              if (conn) inputs[key] = conn;
            }
          }
          if (Object.keys(inputs).length > 0) out.inputs = inputs;
        }
        if (def.kind === "stmt" && hasOwn(raw, "next") && isObj(raw.next)) {
          const conn = sanitizeConnection(raw.next, "stmt", false);
          if (conn) out.next = conn;
        }
        return out;
      }

      const blocks = [];
      for (const raw of body.blocks) {
        const clean = sanitizeBlock(raw, true, null);
        if (clean) blocks.push(clean);
      }
      if (startCount !== 1) return null;
      return { blocks: { languageVersion: 0, blocks: blocks } };
    } catch (e) {
      return null;
    }
  }

  const historyStore = window.CodebotHistory.create({
    prefix: "codebot_history:",
    legacyKey: "codebot_former",
    limit: 20,
    validateState: sanitizeWorkspaceState,
    countBlocks: countStateBlocks,
    stateKey: function (state) { return JSON.stringify(state); }
  });

  function saveLocal() {
    const state = workspaceSnapshot();
    // A link belongs to one tab. Keep its draft with that tab, even when
    // another bot writes the browser's last workspace in the meantime.
    if (directKey) {
      try {
        sessionStorage.setItem(STORAGE_KEY, JSON.stringify({ key: directKey, state }));
      } catch (e) { /* local storage may still work */ }
    }
    const paired = readLocalKey();
    if (paired && paired !== directKey) return;
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(state));
    } catch (e) {
      // localStorage may be unavailable, e.g. with file:// restrictions.
    }
  }

  function readLocalState() {
    if (directKey) {
      try {
        const saved = JSON.parse(sessionStorage.getItem(STORAGE_KEY));
        if (saved && saved.key === directKey) {
          const state = sanitizeWorkspaceState(saved.state);
          if (state) return state;
        }
      } catch (e) { /* fall back to the browser's last workspace */ }
    }
    try {
      const raw = localStorage.getItem(STORAGE_KEY);
      return raw ? sanitizeWorkspaceState(JSON.parse(raw)) : null;
    } catch (e) {
      return null;
    }
  }

  function onWorkspaceChange(ev) {
    if (suppressChange || inOrphanUpdate) return;
    if (ev && (ev.isUiEvent === true || ev.type === Blockly.Events.UI)) return;
    hasRealDraft = true;
    updateOrphans();
    saveLocal();
    setMessage("");
    updateLuaText();
    scheduleDraft();
  }

  function styleToolbox() {
    const tb = workspace ? workspace.getToolbox() : null;
    if (!tb) return;
    for (const item of tb.getToolboxItems()) {
      if (!item) continue;
      const div = item.getDiv();
      if (!div || !div.classList || !div.classList.contains("blocklyToolboxCategoryContainer")) continue;
      const colour = item.getColour();
      if (typeof colour === "string" && /^#[0-9A-Fa-f]{6}$/.test(colour)) {
        div.style.backgroundColor = colour + "26";
      }
    }
  }

  function injectWorkspace() {
    if (workspace) {
      try { workspace.dispose(); } catch (e) { /* ignore */ }
      workspace = null;
    }
    workspaceEl.innerHTML = "";
    const narrow = currentLayout === "narrow";
    const startScale = currentLayout === "wide" ? 1 : (currentLayout === "middle" ? 0.9 : 0.75);
    workspace = Blockly.inject(workspaceEl, {
      toolbox: buildToolbox(),
      renderer: "zelos",
      theme: cbTheme,
      media: "blockly/media/",
      trashcan: true,
      sounds: false,
      comments: false,
      collapse: false,
      disable: false,
      horizontalLayout: narrow,
      toolboxPosition: narrow ? "end" : "start",
      zoom: { controls: true, wheel: true, startScale: startScale, minScale: 0.3, maxScale: 1.6 },
      grid: { spacing: 24, length: 3, colour: "#cdd6e5", snap: false },
      move: { scrollbars: true, drag: true }
    });
    workspace.addChangeListener(onWorkspaceChange);
    workspace.addChangeListener(onHintWorkspaceEvent);
    styleToolbox();
    if (window.codebot) window.codebot.workspace = workspace;
    updateHintVisibility();
  }

  function loadState(state) {
    const previous = suppressChange;
    const eventsWereEnabled = Blockly.Events.isEnabled();
    suppressChange = true;
    if (eventsWereEnabled) Blockly.Events.disable();
    try {
      Blockly.serialization.workspaces.load(
        state || workspaceState({ version: 1, body: [] }),
        workspace
      );
    } finally {
      if (eventsWereEnabled) Blockly.Events.enable();
      suppressChange = previous;
    }
    updateOrphans();
    try { workspace.clearUndo(); } catch (e) { /* ignore */ }
    updateLuaText();
    updateHintSelection(false);
  }

  function replaceWorkspace(targetState, options) {
    const opts = options || {};
    let target = null;
    try { target = sanitizeWorkspaceState(targetState); } catch (e) { target = null; }
    if (!target) return { ok: false, error: "invalid" };
    let before = null;
    try {
      const rawBefore = workspaceSnapshot();
      const rawCount = countStateBlocks(rawBefore);
      before = sanitizeWorkspaceState(rawBefore);
      if (!before) return { ok: false, error: "snapshot" };
      const cleanCount = countStateBlocks(before);
      if (!Number.isFinite(rawCount) || rawCount !== cleanCount) return { ok: false, error: "snapshot" };
    } catch (e) {
      return { ok: false, error: "snapshot" };
    }
    const beforeKey = JSON.stringify(before);
    const targetKey = JSON.stringify(target);
    const recordOutgoing = beforeKey !== targetKey && (hasRealDraft || hasExtraBlocks(before)) &&
      !(opts.skipUntouchedExample && isUntouchedHelperExample(before));
    if (recordOutgoing) {
      let recorded = null;
      try {
        recorded = historyStore.record({
          state: before,
          reason: opts.reason || "load",
          name: typeof opts.name === "string" ? opts.name : null
        });
      } catch (e) {
        recorded = { error: "invalid" };
      }
      if (recorded && recorded.error) return { ok: false, error: "record" };
    }
    loadState(target);
    saveLocal();
    hasRealDraft = true;
    openedExampleKey = null;
    writeOpenedExample();
    return { ok: true, recorded: recordOutgoing };
  }

  function load(programValue) {
    const normalized = validateProgram(programValue);
    const res = replaceWorkspace(workspaceState(normalized), { reason: "load" });
    if (!res.ok) {
      setMessage(res.error === "invalid" ? t("err_invalid") : t("history_snapshot_failed"));
      return;
    }
    setMessage("");
    scheduleDraft();
  }

  function bytesToBase64Url(bytes) {
    let binary = "";
    const chunk = 0x8000;
    for (let i = 0; i < bytes.length; i += chunk) {
      binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
    }
    return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
  }

  function base64UrlToBytes(text) {
    const std = text.replace(/-/g, "+").replace(/_/g, "/");
    const padded = std + "=".repeat((4 - std.length % 4) % 4);
    const binary = atob(padded);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes;
  }

  async function encode(programValue) {
    const normalized = validateProgram(programValue);
    const json = JSON.stringify(normalized);
    if (typeof CompressionStream !== "undefined") {
      try {
        const bytes = encoder.encode(json);
        const stream = new Blob([bytes]).stream().pipeThrough(new CompressionStream("deflate"));
        const compressed = new Uint8Array(await new Response(stream).arrayBuffer());
        const code = PREFIX + bytesToBase64Url(compressed);
        if (code.length <= MAX_CODE_CHARS) return code;
      } catch (e) {
        // Fall back to plain JSON below.
      }
    }
    return json;
  }

  async function decode(text) {
    if (typeof text !== "string") throw new Error(t("cannot_read_code"));
    if (encoder.encode(text).length > MAX_TEXT_BYTES) throw new Error(t("cannot_read_code"));
    const trimmed = text.trim();
    if (!trimmed) throw new Error(t("cannot_read_code"));
    let json;
    if (trimmed.startsWith(PREFIX)) {
      const body = trimmed.slice(PREFIX.length).replace(/\s+/g, "");
      if (!body || PREFIX.length + body.length > MAX_CODE_CHARS || !/^[A-Za-z0-9_-]+$/.test(body) || body.length % 4 === 1) {
        throw new Error(t("cannot_read_code"));
      }
      if (typeof DecompressionStream === "undefined") throw new Error(t("cannot_read_code"));
      try {
        const bytes = base64UrlToBytes(body);
        const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("deflate"));
        const unpacked = new Uint8Array(await new Response(stream).arrayBuffer());
        if (unpacked.length > MAX_TEXT_BYTES) throw new Error(t("cannot_read_code"));
        json = new TextDecoder("utf-8", { fatal: true }).decode(unpacked);
      } catch (e) {
        throw new Error(t("cannot_read_code"));
      }
    } else {
      if (trimmed.startsWith("codebot")) throw new Error(t("cannot_read_code"));
      json = trimmed;
    }
    let parsed;
    try {
      parsed = JSON.parse(json);
    } catch (e) {
      throw new Error(t("cannot_read_code"));
    }
    return validateProgram(parsed);
  }

  function writeOpenedExample() {
    try {
      if (openedExampleKey !== null) sessionStorage.setItem(OPENED_EXAMPLE_KEY, openedExampleKey);
      else sessionStorage.removeItem(OPENED_EXAMPLE_KEY);
    } catch (e) { /* ignore */ }
  }

  function readOpenedExample() {
    try { return sessionStorage.getItem(OPENED_EXAMPLE_KEY) || null; } catch (e) { return null; }
  }

  function programKey(value) {
    try { return JSON.stringify(validateProgram(value)); } catch (e) { return null; }
  }

  function openCodeBox(value, mode) {
    codeMode = mode;
    codeTitle.textContent = t("code_title");
    codeOk.hidden = mode === "copy";
    codeOk.textContent = t("ok");
    codeText.value = value;
    codeBox.hidden = false;
    document.body.classList.add("code-box-open");
    if (mode === "copy") {
      codeText.focus();
      codeText.select();
      codeText.setSelectionRange(0, value.length);
    } else {
      codeText.focus();
    }
  }

  function closeCodeBox() {
    codeBox.hidden = true;
    document.body.classList.remove("code-box-open");
    codeText.value = "";
  }

  copyBtn.addEventListener("click", async function () {
    try {
      const prog = validateProgram(program());
      const code = await encode(prog);
      let copied = false;
      if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
        try {
          await navigator.clipboard.writeText(code);
          copied = true;
        } catch (e) {
          copied = false;
        }
      }
      if (copied) {
        setMessage(t("copied"), true);
      } else {
        openCodeBox(code, "copy");
      }
    } catch (e) {
      setMessage(e && e.message ? e.message : t("err_invalid"));
    }
  });

  loadBtn.addEventListener("click", function () {
    openCodeBox("", "load");
  });

  codeClose.addEventListener("click", closeCodeBox);

  codeOk.addEventListener("click", async function () {
    if (codeMode !== "load") return;
    try {
      const decoded = await decode(codeText.value);
      const res = replaceWorkspace(workspaceState(decoded), { reason: "paste" });
      if (!res.ok) {
        setMessage(t("history_snapshot_failed"));
        return;
      }
      scheduleDraft();
      setMessage(t("loaded_game", { n: countStatements(decoded.body) }), true);
      closeCodeBox();
    } catch (e) {
      setMessage(e && e.message ? e.message : t("cannot_read_code"));
    }
  });

  function hasOnlyStartBlock() {
    const start = findStart();
    if (!start || !workspace) return false;
    const blocks = workspace.getAllBlocks(false).filter((b) => !b.isShadow());
    return blocks.length === 1 && blocks[0] === start;
  }

  function isUntouchedHelperExample(snapshot) {
    if (openedExampleKey === null || !snapshot || !isObj(snapshot.blocks)
        || !Array.isArray(snapshot.blocks.blocks) || snapshot.blocks.blocks.length !== 1) {
      return false;
    }
    let currentKey = null;
    try { currentKey = programKey(program()); } catch (e) { currentKey = null; }
    return currentKey !== null && currentKey === openedExampleKey;
  }

  function clearEditor() {
    if (!workspace) return;
    if (hasOnlyStartBlock()) {
      closeMoreMenu();
      moreBtn.focus();
      setMessage(t("clear_empty"), true);
      return;
    }
    closeMoreMenu();
    openConfirm(t("clear_confirm"), function () {
      if (hasOnlyStartBlock()) return;
      const res = replaceWorkspace(workspaceState({ version: 1, body: [] }), { reason: "clear" });
      if (!res.ok) {
        setMessage(t("clear_failed"));
        return;
      }
      setMessage("");
      scheduleDraft();
      workspace.scroll(0, 0);
    }, moreBtn);
  }

  clearBtn.addEventListener("click", clearEditor);

  function recreateWorkspace(state) {
    injectWorkspace();
    loadState(state);
  }

  let languageRequest = 0;

  async function switchLanguage(lang, manual) {
    const supported = window.CodebotI18n && window.CodebotI18n.supported ? window.CodebotI18n.supported(lang) : null;
    if (!supported) return;
    const token = ++languageRequest;
    try {
      await window.CodebotI18n.load(supported);
    } catch (e) {
      if (token === languageRequest) {
        languageSelect.value = currentLang;
        setMessage(t("language_failed"));
      }
      return;
    }
    if (token !== languageRequest) return;
    if (manual !== false && window.CodebotI18n && window.CodebotI18n.remember) window.CodebotI18n.remember(supported);
    if (supported === currentLang) {
      updateStaticTexts();
      updateHintSelection(true);
      return;
    }
    const state = workspaceSnapshot();
    const undo = workspace && typeof workspace.getUndoStack === "function" ? workspace.getUndoStack().slice() : [];
    const redo = workspace && typeof workspace.getRedoStack === "function" ? workspace.getRedoStack().slice() : [];
    Hints.stopSpeaking();
    currentLang = supported;
    applyBlocklyLanguage(currentLang);
    updateStaticTexts();
    recreateWorkspace(state);
    if (workspace) {
      try {
        const wsId = workspace.id;
        const newUndo = workspace.getUndoStack(), newRedo = workspace.getRedoStack();
        for (const ev of undo) ev.workspaceId = wsId;
        for (const ev of redo) ev.workspaceId = wsId;
        if (newUndo && typeof newUndo.push === "function") { newUndo.length = 0; newUndo.push.apply(newUndo, undo); }
        if (newRedo && typeof newRedo.push === "function") { newRedo.length = 0; newRedo.push.apply(newRedo, redo); }
      } catch (e) { /* keep editing usable */ }
    }
    updateHintSelection(true);
  }

  languageSelect.addEventListener("change", function () {
    switchLanguage(languageSelect.value, true);
  });

  runBtn.addEventListener("click", function () {
    if (!directKey || actionPending > 0 || encodingActive) return;
    sendCurrentProgram("run");
  });
  sendBtn.addEventListener("click", function () {
    if (!directKey || actionPending > 0 || encodingActive) return;
    sendCurrentProgram("load");
  });
  stopBtn.addEventListener("click", function () {
    if (!directKey || actionPending > 0 || encodingActive) return;
    stopProgram();
  });
  deferredCancelEl.addEventListener("click", async function () {
    if (!directKey || !deferred || deferred.status !== "waiting" || deferredCancelPending) return;
    const id = deferred.id;
    deferredCancelPending = true;
    updateWorldControls();
    try {
      const res = await directRequest("cancel", { id: id });
      handleDirectResponse(res);
    } finally {
      deferredCancelPending = false;
      updateWorldControls();
    }
  });
  connectBtn.addEventListener("click", function () {
    if (pairingPossible) openPair();
  });
  pairCode.addEventListener("input", function () {
    if (pairPending) return;
    const digits = pairCode.value.replace(/\D/g, "");
    if (digits.length >= 6) submitPair();
  });
  pairOk.addEventListener("click", function () {
    if (pairPending) return;
    submitPair();
  });
  pairLater.addEventListener("click", function () {
    closePair();
    updateDirectUI();
    updateStaticTexts();
    if (resumeAfterPair) {
      resumeAfterPair = false;
      if (directKey) startDirect(false, false);
    }
  });

  moreBtn.addEventListener("click", function (ev) {
    ev.stopPropagation();
    if (moreBtn.hidden) return;
    moreOpen = !moreOpen;
    updateHeader();
  });
  document.addEventListener("click", function (ev) {
    if (!moreOpen) return;
    if (moreMenu.contains(ev.target) || moreBtn.contains(ev.target)) return;
    moreOpen = false;
    updateHeader();
  });
  document.addEventListener("keydown", function (ev) {
    if (ev.key !== "Escape") return;
    if (dialogOpen(confirmDialog)) { ev.preventDefault(); closeConfirm(false); return; }
    if (dialogOpen(programsDialog)) { ev.preventDefault(); closePrograms(); return; }
    if (dialogOpen(mcpDialog)) { ev.preventDefault(); closeMCP(); return; }
    if (moreOpen) {
      moreOpen = false;
      updateHeader();
    }
  });
  document.addEventListener("visibilitychange", function () {
    if (!directKey) return;
    if (document.visibilityState === "visible") {
      if (pollTimer !== null) { clearTimeout(pollTimer); pollTimer = null; }
      if (pendingRequests === 0) pollHello();
      else schedulePoll();
    } else {
      stopPolling();
    }
  });


  function closedStorageKey(key) {
    return HELPER_CLOSED_KEY + ":" + String(key || "");
  }

  function readClosedNews(key) {
    if (!key) return 0;
    try {
      const value = Number(sessionStorage.getItem(closedStorageKey(key)));
      return Number.isFinite(value) && value > 0 ? Math.floor(value) : 0;
    } catch (e) { return 0; }
  }

  function writeClosedNews() {
    if (!directKey) return;
    try { sessionStorage.setItem(closedStorageKey(directKey), String(closedNews)); } catch (e) { /* ignore */ }
  }

  function rememberHelperClosed() {
    if (seenNews > closedNews) closedNews = seenNews;
    writeClosedNews();
  }

  function normalizeNews(raw) {
    if (!isObj(raw)) return null;
    const n = raw.n;
    if (typeof n !== "number" || !Number.isFinite(n) || n !== Math.floor(n)) return null;
    const out = { n: n };
    if (typeof raw.hint === "string") out.hint = raw.hint;
    if (isObj(raw.task)) {
      out.task = {
        title: typeof raw.task.title === "string" ? raw.task.title : "",
        text: typeof raw.task.text === "string" ? raw.task.text : "",
        done: raw.task.done === true
      };
    }
    if (isObj(raw.example)) {
      out.example = {
        title: typeof raw.example.title === "string" ? raw.example.title : "",
        note: typeof raw.example.note === "string" ? raw.example.note : "",
        code: typeof raw.example.code === "string" ? raw.example.code : "",
        state: typeof raw.example.state === "string" ? raw.example.state : ""
      };
    }
    return out;
  }

  function changedHelperParts(prev, next) {
    const changed = [];
    if (next.hint !== undefined && (!prev || prev.hint !== next.hint)) changed.push("hint");
    if (next.task && (!prev || !prev.task || prev.task.title !== next.task.title || prev.task.text !== next.task.text)) changed.push("task");
    if (next.example && (!prev || !prev.example || prev.example.title !== next.example.title || prev.example.note !== next.example.note || prev.example.code !== next.example.code)) changed.push("example");
    return changed;
  }

  function helperSpeechTextFor(news) {
    if (!news) return "";
    const parts = [];
    if (typeof news.hint === "string") parts.push(news.hint);
    if (news.task) { parts.push(news.task.title); parts.push(news.task.text); }
    if (news.example && news.example.state !== "refused") { parts.push(news.example.title); parts.push(news.example.note); }
    return parts.filter(function (part) { return typeof part === "string" && part !== ""; }).join("\n");
  }

  function applyHelperOrder() {
    const key = helperOrder.join("|");
    if (key === appliedHelperOrder) return;
    appliedHelperOrder = key;
    const parts = { hint: helperHint, task: helperTask, example: helperExample };
    for (const name of helperOrder) helperBody.appendChild(parts[name]);
    helperBody.appendChild(helperEmpty);
  }

  function syncHelperScrollMargins() {
    if (!hasHelper || !Hints.isHelperVisible()) return;
    const pairs = [[helperDone, helperTaskTitle], [helperLook, helperExampleTitle], [helperNotNow, helperExampleTitle]];
    for (const pair of pairs) {
      const btn = pair[0], title = pair[1];
      if (btn.hidden || !btn.getClientRects().length) { btn.style.scrollMarginTop = ""; continue; }
      const margin = Math.max(0, Math.ceil(btn.getBoundingClientRect().top - title.getBoundingClientRect().top));
      btn.style.scrollMarginTop = margin + "px";
    }
  }

  function updateHelperNext() {
    if (!hasHelper || !Hints.isHelperVisible()) { helperNext.hidden = true; return; }
    const more = helperBody.scrollTop + helperBody.clientHeight < helperBody.scrollHeight - 2;
    helperNext.hidden = !more;
  }

  function syncHelperLayout() {
    if (!hasHelper || !Hints.isHelperVisible()) { helperNext.hidden = true; return; }
    applyHelperOrder();
    syncHelperScrollMargins();
    updateHelperNext();
  }

  function helperNextClick() {
    if (!hasHelper || !Hints.isHelperVisible()) return;
    const bodyRect = helperBody.getBoundingClientRect();
    const parts = { hint: helperHint, task: helperTask, example: helperExample };
    let targetPart = null;
    for (const name of helperOrder) {
      const el = parts[name];
      if (!el || el.hidden) continue;
      const r = el.getBoundingClientRect();
      if (r.top > bodyRect.top + 4) { targetPart = el; break; }
    }
    const max = Math.max(0, helperBody.scrollHeight - helperBody.clientHeight);
    let wanted;
    if (targetPart) {
      wanted = helperBody.scrollTop + (targetPart.getBoundingClientRect().top - bodyRect.top);
    } else {
      wanted = max;
    }
    wanted = Math.max(0, Math.min(max, wanted));
    const step = Math.max(1, helperBody.clientHeight - 22);
    const target = Math.min(wanted, helperBody.scrollTop + step);
    helperBody.scrollTop = target;
    updateHelperNext();
  }

  function renderHelper() {
    const news = hasHelper ? helperNews : null;
    const hint = news && news.hint !== undefined ? news.hint : null;
    const task = news && news.task ? news.task : null;
    const example = news && news.example ? news.example : null;
    const shownExample = example && example.state !== "refused" ? example : null;

    helperHint.hidden = hint === null;
    helperHint.textContent = hint === null ? "" : hint;

    helperTask.hidden = !task;
    if (task) {
      helperTaskTitle.textContent = task.title;
      helperTaskText.textContent = task.text;
      const done = task.done === true;
      helperTask.dataset.done = done ? "1" : "0";
      helperDone.hidden = done;
    } else {
      helperTaskTitle.textContent = "";
      helperTaskText.textContent = "";
      helperTask.dataset.done = "0";
      helperDone.hidden = true;
    }

    helperExample.hidden = !shownExample;
    if (shownExample) {
      helperExampleTitle.textContent = shownExample.title;
      helperExampleNote.textContent = shownExample.note;
      helperLook.hidden = false;
      helperNotNow.hidden = shownExample.state !== "waiting";
    } else {
      helperExampleTitle.textContent = "";
      helperExampleNote.textContent = "";
      helperLook.hidden = true;
      helperNotNow.hidden = true;
    }

    const any = hint !== null || !!task || !!example;
    helperEmpty.hidden = !hasHelper || any;
    helperClose.hidden = !hasHelper;
    Hints.setHelperSpeech(hasHelper ? helperSpeechTextFor(news) : "");
    applyHelperOrder();
    syncHelperLayout();
  }

  function processNews(raw) {
    const news = normalizeNews(raw);
    if (!news) return;
    if (news.n <= seenNews) return;
    const prev = helperNews;
    const changed = changedHelperParts(prev, news);
    const newly = changed.length > 0;
    seenNews = news.n;
    helperNews = news;
    if (newly) {
      const rest = ["hint", "task", "example"].filter(function (name) { return changed.indexOf(name) < 0; });
      helperOrder = changed.concat(rest);
    }
    renderHelper();
    if (newly) {
      helperBody.scrollTop = 0;
      updateHelperNext();
    }
    if (newly && news.n > closedNews) {
      Hints.openHelper();
    } else if (!Hints.isHelperOpen() && news.n > closedNews) {
      closedNews = news.n;
      writeClosedNews();
    }
    announceSeen();
  }

  function announceSeen() {
    if (!directKey || document.visibilityState !== "visible") return;
    directRequest("hello", helperSeenExtra(), true).then(function (res) {
      if (res && res.key === directKey) handleDirectResponse(res, { onceNoAnswer: true });
    });
  }

  function applyHelperData(data) {
    const present = data.helper === true;
    if (present !== hasHelper) {
      hasHelper = present;
      if (!hasHelper) {
        cancelDraft();
        helperNews = null;
        helperOrder = ["hint", "task", "example"];
        appliedHelperOrder = "";
        Hints.forgetHelper();
        renderHelper();
        updateHeader();
      } else {
        renderHelper();
        updateHeader();
      }
      if (present && pollTimer !== null) { stopPolling(); schedulePoll(); }
    }
    if (hasHelper && data.news !== undefined) processNews(data.news);
  }

  function helperSeenExtra() {
    return seenNews > 0 ? { seen: seenNews } : null;
  }

  function cancelDraft() {
    if (draftTimer !== null) { clearTimeout(draftTimer); draftTimer = null; }
    draftSeq++;
  }

  function scheduleDraft() {
    cancelDraft();
    if (!directKey || !hasHelper) return;
    const seq = draftSeq;
    draftTimer = setTimeout(function () {
      draftTimer = null;
      sendDraft(seq);
    }, 1500);
  }

  async function sendDraft(seq) {
    if (seq !== draftSeq || !directKey || !hasHelper) return;
    let validated, code;
    try {
      validated = validateProgram(program());
      code = await encode(validated);
    } catch (e) {
      return;
    }
    if (seq !== draftSeq || !directKey || !hasHelper) return;
    if (code === lastCode) return;
    lastCode = code;
    const res = await directRequest("draft", { code: code }, true);
    handleDirectResponse(res, { quiet: true });
  }

  async function helperDoneClick() {
    if (!hasHelper || !helperNews || !helperNews.task || helperNews.task.done) return;
    const n = helperNews.n;
    const res = await directRequest("task_done", { n: n });
    handleDirectResponse(res);
    if (hasHelper && helperNews && helperNews.task && res && res.key === directKey && !res.noAnswer && res.data && res.data.ok === true) {
      helperNews.task.done = true;
      renderHelper();
    }
  }

  async function helperLookClick() {
    if (helperLookBusy) return;
    if (!hasHelper || !helperNews || !helperNews.example || helperNews.example.state === "refused") return;
    helperLookBusy = true;
    try {
      const example = helperNews.example;
      const n = helperNews.n;
      let decoded;
      try {
        decoded = await decode(example.code);
      } catch (e) {
        setMessage(e && e.message ? e.message : t("cannot_read_code"));
        return;
      }
      if (!hasHelper || !helperNews) return;
      const res = replaceWorkspace(workspaceState(decoded), { reason: "example", skipUntouchedExample: true });
      if (!res.ok) {
        setMessage(t("history_snapshot_failed"));
        return;
      }
      openedExampleKey = programKey(decoded);
      writeOpenedExample();
      scheduleDraft();
      if (helperNews && helperNews.example && helperNews.example.code === example.code) {
        helperNews.example.state = "opened";
        renderHelper();
      }
      directRequest("example_opened", { n: n }).then(handleDirectResponse);
    } finally {
      helperLookBusy = false;
    }
  }

  function helperNotNowClick() {
    if (!hasHelper || !helperNews || !helperNews.example) return;
    const n = helperNews.n;
    helperNews.example.state = "refused";
    renderHelper();
    directRequest("example_refused", { n: n }).then(handleDirectResponse);
  }

  helperBtn.addEventListener("click", function () {
    if (!directKey || !hasHelper) return;
    if (Hints.isHelperOpen()) Hints.closeHelper();
    else Hints.openHelper();
  });
  helperClose.addEventListener("click", function () {
    if (Hints.isHelperOpen()) Hints.closeHelper();
  });
  helperDone.addEventListener("click", helperDoneClick);
  helperLook.addEventListener("click", helperLookClick);
  helperNotNow.addEventListener("click", helperNotNowClick);
  helperNext.addEventListener("click", helperNextClick);
  helperBody.addEventListener("scroll", updateHelperNext);

  function recordLuaExpr(map, block, path, stmtPath) {
    if (!block) return;
    map.set(block.id, { path: path, stmtPath: stmtPath, isStmt: false });
    const def = DEFS.get(String(block.type || "").slice(3));
    if (!def || !def.args) return;
    for (const ad of def.args) {
      const child = inputBlock(block, ad.name);
      if (child) recordLuaExpr(map, child, path + ".args." + ad.name, stmtPath);
    }
  }

  function recordLuaChain(map, block, base) {
    let i = 0;
    while (block) {
      const path = base ? base + "." + i : String(i);
      map.set(block.id, { path: path, stmtPath: path, isStmt: true });
      const def = DEFS.get(String(block.type || "").slice(3));
      if (def) {
        for (const ad of def.args) {
          const child = inputBlock(block, ad.name);
          if (child) recordLuaExpr(map, child, path + ".args." + ad.name, path);
        }
        if (def.body) recordLuaChain(map, inputBlock(block, "body"), path + ".body");
        if (def.else_body) recordLuaChain(map, inputBlock(block, "else_body"), path + ".else_body");
      }
      block = block.getNextBlock ? block.getNextBlock() : null;
      i++;
    }
  }

  function collectLuaBlockInfo() {
    const map = new Map();
    if (!workspace) return map;
    const start = findStart();
    if (start) recordLuaChain(map, start.getNextBlock ? start.getNextBlock() : null, "");
    return map;
  }

  function ensureLuaLineVisible(line) {
    if (!Hints.isLuaVisible()) return;
    const body = luaBody.getBoundingClientRect();
    const r = line.getBoundingClientRect();
    let delta = 0;
    if (r.top < body.top) delta = r.top - body.top;
    else if (r.bottom > body.bottom) {
      delta = r.height <= body.height ? r.bottom - body.bottom : r.top - body.top;
    }
    if (delta) luaBody.scrollTop += delta;
  }

  function updateLuaCurrent() {
    const lines = Array.from(luaText.children);
    if (lines.length !== luaLineEntries.length) return;
    const selected = findSelectedBlock();
    const info = selected ? luaBlockInfo.get(selected.id) : null;
    let first = null;
    for (let i = 0; i < lines.length; i++) {
      const entry = luaLineEntries[i];
      let mark = false;
      if (info) {
        if (info.isStmt) mark = entry.path === info.path || entry.path.indexOf(info.path + ".") === 0;
        else mark = entry.exprOwner === true && entry.path === info.stmtPath;
      }
      if (mark) {
        lines[i].classList.add("current");
        lines[i].setAttribute("aria-current", "true");
        if (!first) first = lines[i];
      } else {
        lines[i].classList.remove("current");
        lines[i].removeAttribute("aria-current");
      }
    }
    if (first) ensureLuaLineVisible(first);
  }

  function updateLuaText() {
    if (!window.CodebotLua) return;
    let entries = [];
    try { entries = window.CodebotLua.lines(program()); } catch (e) { entries = []; }
    luaLineEntries = entries;
    luaBlockInfo = collectLuaBlockInfo();
    const fragment = document.createDocumentFragment();
    for (const entry of entries) {
      const line = document.createElement("div");
      line.className = "lua-line";
      const first = entry.text.search(/\S/);
      const spaces = first < 0 ? 0 : first;
      line.style.paddingLeft = (spaces + 4) + "ch";
      line.style.textIndent = "-" + (spaces + 4) + "ch";
      line.textContent = entry.text;
      fragment.appendChild(line);
    }
    luaText.textContent = "";
    luaText.appendChild(fragment);
    luaEmpty.hidden = entries.length !== 0;
    luaText.hidden = entries.length === 0;
    updateLuaCurrent();
  }

  luaBtn.addEventListener("click", function () {
    if (Hints.isLuaVisible()) {
      Hints.closeLua();
    } else {
      Hints.openLua();
      updateLuaText();
    }
  });
  luaClose.addEventListener("click", function () {
    if (Hints.isLuaOpen()) Hints.closeLua();
  });

  function stateLabel(state) {
    const key = "state_" + String(state || "idle");
    const text = t(key);
    return text === key ? String(state || "idle") : text;
  }

  function updateActionLabels() {
    const deferLabels = worldPaused && canDefer;
    setText(runBtn, deferLabels ? t("run_deferred") : t(currentLayout === "wide" ? "run" : "run_short"));
    setText(sendBtn, deferLabels ? t("send_deferred") : t("send"));
  }

  function normalizeDeferred(value) {
    if (!isObj(value)) return null;
    if (typeof value.id !== "string" || value.id === "") return null;
    if (value.mode !== "load" && value.mode !== "run") return null;
    if (!["waiting", "sending", "done", "failed", "unknown", "canceled"].includes(value.status)) return null;
    return { id: value.id, mode: value.mode, status: value.status };
  }

  function sameDeferred(a, b) {
    if (a === null || b === null) return a === b;
    return a.id === b.id && a.mode === b.mode && a.status === b.status;
  }

  function updateDeferredUI() {
    const hasRecord = deferred !== null;
    const hidden = !hasRecord;
    let sizeDirty = false;
    if (deferredStatusEl.hidden !== hidden) {
      deferredStatusEl.hidden = hidden;
      sizeDirty = true;
    }
    const labelText = hasRecord
      ? t("deferred_line", {
        mode: t(deferred.mode === "load" ? "deferred_mode_load" : "deferred_mode_run"),
        status: t("deferred_" + deferred.status)
      })
      : "";
    if (deferredLabelEl.textContent !== labelText) {
      deferredLabelEl.textContent = labelText;
      if (!hidden) sizeDirty = true;
    }
    const cancelHidden = !hasRecord || deferred.status !== "waiting";
    if (deferredCancelEl.hidden !== cancelHidden) {
      deferredCancelEl.hidden = cancelHidden;
      sizeDirty = true;
    }
    const cancelDisabled = hasRecord ? deferredCancelPending : false;
    if (deferredCancelEl.disabled !== cancelDisabled) deferredCancelEl.disabled = cancelDisabled;
    const cancelText = t("deferred_cancel");
    if (deferredCancelEl.textContent !== cancelText) {
      deferredCancelEl.textContent = cancelText;
      if (!cancelHidden) sizeDirty = true;
    }
    return sizeDirty;
  }

  function updateWorldControls() {
    let dirty = false;
    const hidden = !worldPaused;
    if (worldPausedEl.hidden !== hidden) {
      worldPausedEl.hidden = hidden;
      dirty = true;
    }
    const pauseText = t(worldPaused && canDefer ? "world_paused_capable" : "world_paused");
    if (worldPausedEl.textContent !== pauseText) {
      worldPausedEl.textContent = pauseText;
      if (!hidden) dirty = true;
    }
    updateActionLabels();
    if (updateDeferredUI()) dirty = true;
    updateDirectButtons();
    if (dirty) syncWorldPausedLayout();
  }

  function readSessionKey() {
    try { return sessionStorage.getItem(KEY_STORAGE) || null; } catch (e) { return null; }
  }

  function readLocalKey() {
    try { return localStorage.getItem(KEY_STORAGE) || null; } catch (e) { return null; }
  }

  function storeSessionKey(key) {
    try { sessionStorage.setItem(KEY_STORAGE, key); } catch (e) { /* ignore */ }
  }

  function storeLocalKey(key) {
    try { localStorage.setItem(KEY_STORAGE, key); } catch (e) { /* ignore */ }
  }

  function stopPolling() {
    if (pollTimer !== null) { clearTimeout(pollTimer); pollTimer = null; }
  }

  function pollDelay() {
    if (worldPaused) return 1000;
    if (worldKnown) return 2000;
    if (gameState === "running") return 2000;
    if (hasHelper) return 3000;
    return 20000;
  }

  function applyPausedBarHeight(height, noticeHeight) {
    const changed = height !== pausedBarHeight;
    const notice = Math.max(0, noticeHeight || 0);
    if (notice !== pausedNoticeHeight) {
      pausedNoticeHeight = notice;
      if (notice > 0) document.body.style.setProperty("--pause-notice-h", notice + "px");
      else document.body.style.removeProperty("--pause-notice-h");
    }
    if (changed) {
      pausedBarHeight = height;
      if (height > 0) document.body.style.setProperty("--pause-h", height + "px");
      else document.body.style.removeProperty("--pause-h");
      if (workspace && Blockly && typeof Blockly.svgResize === "function") Blockly.svgResize(workspace);
    }
  }

  function syncWorldPausedLayout() {
    const flag = worldPaused ? "true" : "false";
    if (document.body.dataset.worldPaused !== flag) document.body.dataset.worldPaused = flag;
    const noticeHeight = worldPaused && !worldPausedEl.hidden ? Math.ceil(worldPausedEl.getBoundingClientRect().height) : 0;
    const deferredHeight = deferredStatusEl.hidden ? 0 : Math.ceil(deferredStatusEl.getBoundingClientRect().height);
    applyPausedBarHeight(noticeHeight + deferredHeight, noticeHeight);
  }

  function finishEncoding(token) {
    if (token !== encodingToken || !encodingActive) return;
    encodingActive = false;
    updateDirectButtons();
  }

  function cancelEncoding() {
    if (!encodingActive) return;
    encodingToken++;
    encodingActive = false;
    updateDirectButtons();
  }

  function setWorldState(world) {
    const known = world === "active" || world === "paused";
    const paused = world === "paused";
    const changed = worldKnown !== known || paused !== worldPaused;
    if (paused !== worldPaused || (!worldKnown && paused)) cancelEncoding();
    if (paused !== worldPaused) worldEpoch++;
    worldKnown = known;
    worldPaused = paused;
    updateWorldControls();
    if (changed && directKey) {
      if (pollTimer !== null) stopPolling();
      schedulePoll();
    }
  }

  function schedulePoll() {
    if (pollTimer !== null) return;
    if (!directKey) return;
    if (document.visibilityState !== "visible") return;
    pollTimer = setTimeout(function () {
      pollTimer = null;
      pollHello();
    }, pollDelay());
  }

  function setGameState(state) {
    const previous = gameState;
    if (typeof state === "string" && state) gameState = state;
    if (directKey) {
      setText(stateEl, stateLabel(gameState));
      stateEl.hidden = false;
    } else {
      setText(stateEl, "");
      stateEl.hidden = true;
    }
    if (directKey) {
      if (gameState !== previous && pollTimer !== null) { stopPolling(); schedulePoll(); }
      else if (pollTimer === null) schedulePoll();
    }
  }

  function updateDirectButtons() {
    const actionBusy = actionPending > 0 || encodingActive;
    const deferredBusy = deferred !== null && (deferred.status === "waiting" || deferred.status === "sending");
    const deferredSending = deferred !== null && deferred.status === "sending";
    const actionsOff = actionBusy || deferredBusy || (worldPaused && !canDefer);
    const stopOff = actionBusy || deferredSending || worldPaused;
    if (runBtn.disabled !== actionsOff) runBtn.disabled = actionsOff;
    if (sendBtn.disabled !== actionsOff) sendBtn.disabled = actionsOff;
    if (stopBtn.disabled !== stopOff) stopBtn.disabled = stopOff;
  }

  function updateDirectUI() {
    if (directKey) {
      stateEl.hidden = false;
      setText(stateEl, stateLabel(gameState));
      runBtn.classList.add("primary");
      copyBtn.classList.remove("primary");
    } else {
      stateEl.hidden = true;
      setText(stateEl, "");
      runBtn.classList.remove("primary");
      copyBtn.classList.add("primary");
      stopPolling();
    }
    updateWorldControls();
    updateHeader();
  }

  function resetHelperState() {
    cancelDraft();
    hasHelper = false;
    helperNews = null;
    seenNews = 0;
    closedNews = 0;
    lastCode = null;
    helperOrder = ["hint", "task", "example"];
    appliedHelperOrder = "";
    helperLookBusy = false;
    noAnswerTold = false;
    Hints.forgetHelper();
    renderHelper();
    updateHeader();
  }

  function forgetKey() {
    const expiredKey = directKey;
    directKey = null;
    resumeAfterPair = false;
    try { sessionStorage.removeItem(KEY_STORAGE); } catch (e) { /* ignore */ }
    try { sessionStorage.removeItem(STORAGE_KEY); } catch (e) { /* ignore */ }
    if (readLocalKey() === expiredKey) {
      try { localStorage.removeItem(KEY_STORAGE); } catch (e) { /* ignore */ }
    }
    stopPolling();
    resetHelperState();
    worldKnown = false;
    worldPaused = false;
    worldEpoch = 0;
    worldStatusSeq = 0;
    canDefer = false;
    deferred = null;
    deferredCancelPending = false;
    moreOpen = false;
    updateDirectUI();
    updateStaticTexts();
  }

  function setPairMessage(text) {
    pairMessage.textContent = text || "";
  }

  function setPairingPossible(value) {
    const possible = value === true;
    if (pairingPossible === possible) return;
    pairingPossible = possible;
    updateHeader();
  }

  function openPair(force) {
    if (!pairingPossible && force !== true) return;
    pairOpen = true;
    pairPending = false;
    pairSeq++;
    pairCode.value = "";
    setPairMessage("");
    pairBox.hidden = false;
    pairCode.focus();
  }

  function closePair() {
    pairOpen = false;
    pairPending = false;
    pairSeq++;
    pairBox.hidden = true;
    pairCode.value = "";
    setPairMessage("");
  }

  function dialogOpen(dialog) {
    return !!(dialog && dialog.open);
  }

  function showDialog(dialog) {
    if (!dialog || dialog.open) return;
    if (typeof dialog.showModal === "function") dialog.showModal();
    else dialog.setAttribute("open", "");
  }

  function hideDialog(dialog) {
    if (dialog && dialog.open && typeof dialog.close === "function") dialog.close();
    else if (dialog) dialog.removeAttribute("open");
  }

  function elementShown(el) {
    return !!el && el.getClientRects().length > 0;
  }

  function closeMoreMenu() {
    if (!moreOpen) return;
    moreOpen = false;
    updateHeader();
  }

  function restoreDialogFocus(trigger) {
    if (elementShown(trigger) && typeof trigger.focus === "function") trigger.focus();
    else if (elementShown(moreBtn) && typeof moreBtn.focus === "function") moreBtn.focus();
    else if (trigger && typeof trigger.focus === "function") trigger.focus();
  }

  function openMCP(trigger) {
    if (dialogOpen(programsDialog)) {
      hideDialog(programsDialog);
      programsTrigger = null;
    }
    if (dialogOpen(confirmDialog)) {
      hideDialog(confirmDialog);
      confirmAction = null;
      confirmTrigger = null;
    }
    closeMoreMenu();
    mcpTrigger = trigger || null;
    showDialog(mcpDialog);
    mcpClose.focus();
  }

  function closeMCP() {
    if (!dialogOpen(mcpDialog)) return;
    hideDialog(mcpDialog);
    const trigger = mcpTrigger;
    mcpTrigger = null;
    restoreDialogFocus(trigger);
  }

  function openConfirm(message, action, trigger) {
    confirmText.textContent = message;
    confirmAction = typeof action === "function" ? action : null;
    confirmTrigger = trigger || null;
    showDialog(confirmDialog);
    confirmCancel.focus();
  }

  function closeConfirm(run) {
    if (!dialogOpen(confirmDialog)) return;
    const action = confirmAction, trigger = confirmTrigger;
    hideDialog(confirmDialog);
    confirmAction = null;
    confirmTrigger = null;
    if (run && action) action();
    if (elementShown(trigger) && typeof trigger.focus === "function") trigger.focus();
    else if (dialogOpen(programsDialog) && elementShown(programsSave)) programsSave.focus();
  }

  function savedProgramKey(name) {
    return PROGRAM_PREFIX + name;
  }

  function readSavedProgram(name) {
    const raw = localStorage.getItem(savedProgramKey(name));
    if (raw === null) return null;
    try {
      const parsed = JSON.parse(raw);
      if (!isObj(parsed) || parsed.format !== 1 || !isObj(parsed.state)) return null;
      const before = countStateBlocks(parsed.state);
      const state = sanitizeWorkspaceState(parsed.state);
      if (!state) return null;
      if (countStateBlocks(state) !== before) return null;
      return {state: state};
    } catch (e) {
      return null;
    }
  }

  function refreshPrograms() {
    programsList.textContent = "";
    const names = [];
    let error = "";
    try {
      const keys = [];
      for (let i = 0; i < localStorage.length; i++) {
        const key = localStorage.key(i);
        if (key && key.indexOf(PROGRAM_PREFIX) === 0) keys.push(key);
      }
      for (const key of keys) {
        const name = key.slice(PROGRAM_PREFIX.length);
        if (readSavedProgram(name)) names.push(name);
        else error = t("program_corrupt");
      }
    } catch (e) {
      error = t("programs_load_error");
    }
    names.sort(function (a, b) { return a.localeCompare(b); });
    for (const name of names) {
      const row = document.createElement("div");
      row.className = "program-row";
      row.dataset.name = name;
      const label = document.createElement("span");
      label.className = "program-name";
      label.textContent = name;
      const load = document.createElement("button");
      load.type = "button";
      load.dataset.action = "load";
      load.textContent = t("program_load");
      load.addEventListener("click", function () { loadProgram(name); });
      const del = document.createElement("button");
      del.type = "button";
      del.dataset.action = "delete";
      del.textContent = t("program_delete");
      del.addEventListener("click", function () { requestDeleteProgram(name, del); });
      row.appendChild(label); row.appendChild(load); row.appendChild(del);
      programsList.appendChild(row);
    }
    programsEmpty.textContent = t("programs_empty");
    programsEmpty.hidden = names.length !== 0;
    if (error) programsMessage.textContent = error;
  }

  function historyDate(timestamp, lang) {
    const date = new Date(timestamp);
    const language = String(lang || "en");
    const locale = language.replace(/_/g, "-");
    try {
      if (language === "en") {
        const day = new Intl.DateTimeFormat("en-US", {month: "short", day: "numeric", year: "numeric"}).format(date);
        const time = new Intl.DateTimeFormat("en-US", {hour: "2-digit", minute: "2-digit"}).format(date);
        return day + ", " + time;
      }
      const day = new Intl.DateTimeFormat(locale, {day: "2-digit", month: "2-digit", year: "numeric"}).format(date);
      const time = new Intl.DateTimeFormat(locale, {hour: "2-digit", minute: "2-digit"}).format(date);
      return day + ", " + time;
    } catch (e) {
      return date.toLocaleString();
    }
  }

  function historyBlockCount(count) {
    let category = count === 1 ? "one" : "many";
    try {
      const locale = String(currentLang || "en").replace(/_/g, "-");
      const cat = new Intl.PluralRules(locale).select(count);
      if (typeof cat === "string" && cat !== "") category = cat;
    } catch (e) { /* use fallback category */ }
    const pack = TEXTS[currentLang] || {};
    const en = TEXTS.en || {};
    const categories = [category];
    if (category !== "other") categories.push("other");
    if (category !== "many") categories.push("many");
    let template;
    for (const item of categories) {
      if (pack["history_blocks_" + item] !== undefined) { template = pack["history_blocks_" + item]; break; }
    }
    if (template === undefined) {
      for (const item of categories) {
        if (en["history_blocks_" + item] !== undefined) { template = en["history_blocks_" + item]; break; }
      }
    }
    if (template === undefined) template = "{n}";
    return String(template).replace("{n}", String(count));
  }

  function historyReasonText(record) {
    const key = "history_reason_" + record.reason;
    let reason = t(key);
    if (reason === key) reason = t("history_reason_load");
    return record.name ? reason + " — " + record.name : reason;
  }

  function historyIdentity(record) {
    const parts = [historyReasonText(record), historyDate(record.timestamp, currentLang), historyBlockCount(record.count)].filter(Boolean);
    return parts.join(" · ");
  }

  function refreshHistory() {
    programsMessage.textContent = "";
    historyList.textContent = "";
    const info = historyStore.list();
    const warn = info.storageError || info.memoryFallback;
    historyWarning.hidden = !warn;
    historyWarning.textContent = warn ? t("history_memory_warning") : "";
    for (const record of info.entries) {
      const row = document.createElement("div");
      row.className = "program-row history-row";
      const infoEl = document.createElement("div");
      infoEl.className = "history-info";
      const reasonEl = document.createElement("div");
      reasonEl.className = "history-reason";
      reasonEl.textContent = historyReasonText(record);
      const metaEl = document.createElement("div");
      metaEl.className = "history-meta";
      const timeEl = document.createElement("time");
      timeEl.className = "history-time";
      try { timeEl.dateTime = new Date(record.timestamp).toISOString(); } catch (e) { /* ignore */ }
      timeEl.textContent = historyDate(record.timestamp, currentLang);
      const countEl = document.createElement("span");
      countEl.className = "history-count";
      countEl.textContent = historyBlockCount(record.count);
      metaEl.appendChild(timeEl);
      metaEl.appendChild(countEl);
      infoEl.appendChild(reasonEl);
      infoEl.appendChild(metaEl);
      const actions = document.createElement("div");
      actions.className = "history-actions";
      const restoreBtn = document.createElement("button");
      restoreBtn.type = "button";
      restoreBtn.dataset.action = "restore";
      restoreBtn.textContent = t("history_restore");
      restoreBtn.addEventListener("click", function () { restoreHistory(record.id); });
      const deleteBtn = document.createElement("button");
      deleteBtn.type = "button";
      deleteBtn.dataset.action = "delete";
      deleteBtn.textContent = t("history_delete");
      deleteBtn.addEventListener("click", function () { requestDeleteHistory(record.id, deleteBtn); });
      actions.appendChild(restoreBtn);
      actions.appendChild(deleteBtn);
      row.appendChild(infoEl);
      row.appendChild(actions);
      historyList.appendChild(row);
    }
    historyEmpty.textContent = t("history_empty");
    historyEmpty.hidden = info.entries.length !== 0;
    if (info.corrupt > 0) programsMessage.textContent = t("history_corrupt");
  }

  function selectProgramsTab(which, focus) {
    programsTab = which === "history" ? "history" : "saved";
    const historyActive = programsTab === "history";
    programsSavedTab.setAttribute("aria-selected", historyActive ? "false" : "true");
    programsHistoryTab.setAttribute("aria-selected", historyActive ? "true" : "false");
    programsSavedPanel.hidden = historyActive;
    programsHistoryPanel.hidden = !historyActive;
    programsMessage.textContent = "";
    if (historyActive) refreshHistory();
    else refreshPrograms();
    if (focus) (historyActive ? programsHistoryTab : programsSavedTab).focus();
  }

  function restoreHistory(id) {
    const resolved = historyStore.get(id);
    if (!resolved.record) {
      refreshHistory();
      programsMessage.textContent = t("history_missing");
      return;
    }
    const target = sanitizeWorkspaceState(resolved.record.state);
    if (!target) {
      refreshHistory();
      programsMessage.textContent = t("history_missing");
      return;
    }
    const result = replaceWorkspace(target, { reason: "restore" });
    if (!result.ok) {
      refreshHistory();
      programsMessage.textContent = t("history_snapshot_failed");
      return;
    }
    scheduleDraft();
    setMessage(t("history_restored"), true);
    closePrograms();
  }

  function requestDeleteHistory(id, button) {
    const live = historyStore.get(id);
    if (!live.record) {
      refreshHistory();
      programsMessage.textContent = t("history_missing");
      return;
    }
    openConfirm(t("history_confirm_delete", {version: historyIdentity(live.record)}), function () {
      const again = historyStore.get(id);
      if (!again.record) {
        refreshHistory();
        programsMessage.textContent = t("history_missing");
        return;
      }
      const removed = historyStore.remove(id);
      if (!removed.removed || removed.error) {
        refreshHistory();
        programsMessage.textContent = t(removed.error ? "history_delete_error" : "history_missing");
        return;
      }
      refreshHistory();
    }, button);
  }

  function openPrograms(trigger) {
    if (dialogOpen(mcpDialog)) { hideDialog(mcpDialog); mcpTrigger = null; }
    if (dialogOpen(confirmDialog)) { hideDialog(confirmDialog); confirmAction = null; confirmTrigger = null; }
    closeMoreMenu();
    programsTrigger = trigger || null;
    programsMessage.textContent = "";
    programsName.value = "";
    showDialog(programsDialog);
    selectProgramsTab("saved", false);
    programsName.focus();
  }

  function closePrograms() {
    if (!dialogOpen(programsDialog)) return;
    if (dialogOpen(confirmDialog)) { hideDialog(confirmDialog); confirmAction = null; confirmTrigger = null; }
    hideDialog(programsDialog);
    const trigger = programsTrigger;
    programsTrigger = null;
    restoreDialogFocus(trigger);
  }

  function saveProgram(name) {
    try {
      localStorage.setItem(savedProgramKey(name), JSON.stringify({format: 1, name: name, state: workspaceSnapshot()}));
      hasRealDraft = true;
      programsMessage.textContent = "";
      programsName.value = "";
      refreshPrograms();
      programsName.focus();
    } catch (e) {
      programsMessage.textContent = t("programs_save_error");
    }
  }

  function requestSaveProgram(button) {
    const name = programsName.value.trim();
    if (!name) {
      programsMessage.textContent = t("program_empty_name");
      return;
    }
    if (Array.from(name).length > 64) {
      programsMessage.textContent = t("program_long_name");
      return;
    }
    let existing = false;
    try {
      existing = localStorage.getItem(savedProgramKey(name)) !== null;
    } catch (e) {
      programsMessage.textContent = t("programs_save_error");
      return;
    }
    if (existing) {
      openConfirm(t("program_confirm_overwrite", {name: name}), function () { saveProgram(name); }, button);
    } else {
      saveProgram(name);
    }
  }

  function requestDeleteProgram(name, button) {
    openConfirm(t("program_confirm_delete", {name: name}), function () {
      try {
        localStorage.removeItem(savedProgramKey(name));
        programsMessage.textContent = "";
        refreshPrograms();
      } catch (e) {
        programsMessage.textContent = t("programs_save_error");
      }
    }, button);
  }

  function loadProgram(name) {
    let saved = null;
    try {
      saved = readSavedProgram(name);
    } catch (e) {
      programsMessage.textContent = t("programs_load_error");
      return;
    }
    if (!saved) {
      programsMessage.textContent = t("program_corrupt");
      refreshPrograms();
      return;
    }
    const res = replaceWorkspace(saved.state, { reason: "named", name: name });
    if (!res.ok) {
      programsMessage.textContent = t("history_snapshot_failed");
      return;
    }
    scheduleDraft();
    setMessage(t("program_loaded", {name: name}), true);
    closePrograms();
  }

  programsBtn.addEventListener("click", function (ev) {
    ev.stopPropagation();
    openPrograms(programsBtn);
  });
  mcpBtn.addEventListener("click", function (ev) {
    ev.stopPropagation();
    openMCP(mcpBtn);
  });
  mcpClose.addEventListener("click", closeMCP);
  programsClose.addEventListener("click", closePrograms);
  programsSavedTab.addEventListener("click", function () { selectProgramsTab("saved", false); });
  programsHistoryTab.addEventListener("click", function () { selectProgramsTab("history", false); });
  function onProgramsTabKey(ev) {
    if (ev.key !== "ArrowLeft" && ev.key !== "ArrowRight" && ev.key !== "Home" && ev.key !== "End") return;
    ev.preventDefault();
    selectProgramsTab(ev.key === "ArrowLeft" || ev.key === "Home" ? "saved" : "history", true);
  }
  programsSavedTab.addEventListener("keydown", onProgramsTabKey);
  programsHistoryTab.addEventListener("keydown", onProgramsTabKey);
  window.addEventListener("storage", function (ev) {
    if (!dialogOpen(programsDialog) || programsTab !== "history") return;
    if (ev && ev.key !== null && (typeof ev.key !== "string" || ev.key.indexOf(historyStore.prefix) !== 0)) return;
    refreshHistory();
  });
  programsSave.addEventListener("click", function () { requestSaveProgram(programsSave); });
  programsName.addEventListener("keydown", function (ev) {
    if (ev.key === "Enter") {
      ev.preventDefault();
      requestSaveProgram(programsSave);
    }
  });
  confirmCancel.addEventListener("click", function () { closeConfirm(false); });
  confirmOk.addEventListener("click", function () { closeConfirm(true); });

  workspaceEl.addEventListener("touchmove", function (ev) {
    if (!ev.cancelable) return;
    const target = ev.target;
    if (!target || typeof target.closest !== "function") return;
    if (target.closest(".blocklyToolbox")) return;
    if (target.closest("svg, .blocklyMainBackground, .blocklyFlyoutBackground, .blocklyBlockCanvas, .blocklyDraggable")) ev.preventDefault();
  }, {passive: false});

  async function directRequest(what, extra, background) {
    if (!directKey) return null;
    const key = directKey;
    const seq = ++requestSeq;
    const isBackground = background === true;
    if (!isBackground) {
      latestActionSeq = seq;
      actionPending++;
    }
    pendingRequests++;
    updateDirectButtons();
    let timer = null;
    let timedOut = false;
    const controller = new AbortController();
    try {
      const payload = Object.assign({ t: key, do: what }, extra || {});
      const timeout = new Promise(function (_, reject) {
        timer = setTimeout(function () {
          timedOut = true;
          controller.abort();
          reject(new Error("timeout"));
        }, 15000);
      });
      const request = (async function () {
        const res = await fetch("api", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(payload),
          signal: controller.signal
        });
        if (!res || !res.ok) throw new Error("http");
        const data = await res.json();
        if (!data || typeof data !== "object") throw new Error("json");
        return data;
      })();
      const data = await Promise.race([request, timeout]);
      return { key: key, what: what, seq: seq, background: isBackground, data: data };
    } catch (e) {
      return { key: key, what: what, seq: seq, background: isBackground, noAnswer: true, timeout: timedOut };
    } finally {
      if (timer !== null) clearTimeout(timer);
      pendingRequests = Math.max(0, pendingRequests - 1);
      if (!isBackground) actionPending = Math.max(0, actionPending - 1);
      updateDirectButtons();
    }
  }

  async function loadFetchedCode(code, expectedKey) {
    try {
      const decoded = await decode(code);
      if (expectedKey !== undefined && directKey !== expectedKey) return;
      const res = replaceWorkspace(workspaceState(decoded), { reason: "fetch" });
      if (!res.ok) setMessage(t("history_snapshot_failed"));
    } catch (e) {
      setMessage(e && e.message ? e.message : t("cannot_read_code"));
    }
  }

  function handleDirectResponse(res, options) {
    const quiet = !!(options && options.quiet === true);
    if (!res) return;
    if (res.key !== directKey) return;
    if (res.background && res.seq < latestActionSeq) return;
    if (res.noAnswer) {
      if (!quiet) {
        const once = !!(options && options.onceNoAnswer === true);
        const warning = t(res.timeout ? "timeout_warning" : "connection_warning");
        if (!once || !noAnswerTold) {
          if (once) noAnswerTold = true;
          connectionWarning = warning;
          setMessage(warning);
        }
      }
      return;
    }
    noAnswerTold = false;
    if (res.background && connectionWarning) {
      const previous = connectionWarning;
      connectionWarning = null;
      if (messageEl.textContent === previous) setMessage("");
    }
    const data = res.data;
    const hasWorld = data.world === "active" || data.world === "paused";
    const staleWorld = res.seq < worldStatusSeq;
    if (!staleWorld && hasWorld) {
      worldStatusSeq = res.seq;
      setWorldState(data.world);
    } else if (!staleWorld && data.ok === true) {
      // A successful answer from the ordinary built-in server has no world field.
      worldStatusSeq = res.seq;
      setWorldState(null);
    }
    if (staleWorld && res.background) {
      if (data.ok === true && typeof data.code === "string") loadFetchedCode(data.code, res.key);
      return;
    }
    if (!staleWorld) {
      if (hasWorld) {
        canDefer = data.can_defer === true;
      } else if (data.ok === true) {
        canDefer = false;
      }
      if (hasOwn(data, "deferred")) {
        const nextDeferred = normalizeDeferred(data.deferred);
        if (!sameDeferred(nextDeferred, deferred)) {
          deferred = nextDeferred;
          deferredCancelPending = false;
        }
      } else if ((res.what === "hello" || res.what === "get") && data.ok !== false) {
        deferred = null;
        deferredCancelPending = false;
      }
      updateWorldControls();
    }
    setPairingPossible(data.pair === true);
    if (data.ok === false && data.error === "key") {
      const message = t("wrong_key");
      const mayPair = data.pair === true;
      forgetKey();
      if (mayPair) openPair();
      if (!quiet) setMessage(message);
      return;
    }
    if (data.ok === false && data.error === "away") {
      if (!quiet) setMessage(t("away"));
      return;
    }
    applyHelperData(data);
    if (typeof data.name === "string") { agentName = data.name; setText(agentNameEl, agentName); }
    if (typeof data.state === "string") setGameState(data.state);
    if (data.ok === false && (data.error === "already_waiting" || data.error === "already_active" || data.error === "too_late")) {
      if (!quiet) setMessage(t("err_" + data.error));
      return;
    }
    if (data.ok === false && data.error === "busy") {
      const busyMessage = (typeof data.message === "string") ? data.message : "";
      if (!quiet) {
        if (res.background) {
          if (busyMessage !== "") setMessage(busyMessage);
        } else {
          setMessage(busyMessage || t("no_answer"));
        }
      }
      return;
    }
    if (data.ok === false && data.error === "paused") {
      if (!quiet) setMessage(t("timeout_warning"));
      return;
    }
    const replyMessage = (typeof data.message === "string") ? data.message : "";
    const worked = data.ok === true && data.state !== "error";
    if (!quiet) {
      if (res.background) {
        if (replyMessage !== "") setMessage(replyMessage, worked);
      } else if (data.ok === true) {
        setMessage(replyMessage, worked);
      } else {
        setMessage(replyMessage || t("no_answer"));
      }
    }
    if (data.ok === true && typeof data.code === "string") loadFetchedCode(data.code, res.key);
  }

  function pairFailureMessage(data) {
    if (data.error === "key") return t("wrong_key");
    if (data.error === "code") return t("pair_wrong");
    if (data.error === "busy") return t("pair_busy");
    if (data.error === "away") return t("away");
    if (data.error === "paused") return t("world_paused");
    return (typeof data.message === "string" && data.message) ? data.message : t("no_answer");
  }

  function finishPairSuccess(data) {
    const hadKey = directKey !== null;
    setPairingPossible(data.pair === true);
    pairOpen = false;
    pairPending = false;
    pairBox.hidden = true;
    pairCode.value = "";
    setPairMessage("");
    resumeAfterPair = false;
    pairSeq++;
    stopPolling();
    const previousKey = directKey;
    if (previousKey !== data.t) {
      resetHelperState();
      canDefer = false;
      deferred = null;
      deferredCancelPending = false;
    }
    directKey = data.t;
    closedNews = readClosedNews(directKey);
    storeSessionKey(directKey);
    storeLocalKey(directKey);
    if (typeof data.name === "string") { agentName = data.name; setText(agentNameEl, agentName); }
    if (typeof data.state === "string") setGameState(data.state);
    updateDirectUI();
    updateStaticTexts();
    if (hadKey && typeof data.name === "string" && data.name !== "") {
      setMessage(t("connected_to", { name: data.name }));
    }
    directRequest("get", helperSeenExtra(), true).then(handleDirectResponse);
    schedulePoll();
  }

  function openHashPair(code) {
    resumeAfterPair = true;
    setPairingPossible(true);
    openPair(true);
    pairCode.value = code;
  }

  async function startAutoPair(code, hadKey) {
    const seq = ++pairSeq;
    resumeAfterPair = hadKey === true;
    pairingPossible = true;
    updateHeader();
    const res = await pairRequest(code);
    if (seq !== pairSeq) return;
    if (res.noAnswer) {
      openPair(true);
      setPairMessage(t("no_answer"));
      return;
    }
    const data = res.data;
    if (data.ok === true && typeof data.t === "string" && data.t !== "") {
      finishPairSuccess(data);
      return;
    }
    setPairingPossible(data.pair === true);
    openPair(true);
    setPairMessage(pairFailureMessage(data));
  }

  async function pairRequest(code) {
    let timer = null;
    const controller = new AbortController();
    try {
      const timeout = new Promise(function (_, reject) {
        timer = setTimeout(function () {
          controller.abort();
          reject(new Error("timeout"));
        }, 15000);
      });
      const res = await Promise.race([fetch("api", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ do: "pair", code: code }),
        signal: controller.signal
      }), timeout]);
      if (!res || !res.ok) throw new Error("http");
      const data = await res.json();
      if (!data || typeof data !== "object") throw new Error("json");
      return { data: data };
    } catch (e) {
      return { noAnswer: true };
    } finally {
      if (timer !== null) clearTimeout(timer);
    }
  }

  async function submitPair() {
    if (pairPending || !pairOpen) return;
    const digits = pairCode.value.replace(/\D/g, "");
    if (digits.length < 6) return;
    const code = digits.slice(0, 6);
    const seq = ++pairSeq;
    pairPending = true;
    const res = await pairRequest(code);
    if (seq !== pairSeq || !pairOpen) return;
    pairPending = false;
    if (res.noAnswer) {
      setPairMessage(t("no_answer"));
      pairCode.value = "";
      pairCode.focus();
      return;
    }
    const data = res.data;
    setPairingPossible(data.pair === true);
    if (data.ok === true && typeof data.t === "string" && data.t !== "") {
      finishPairSuccess(data);
      return;
    }
    setPairMessage(pairFailureMessage(data));
    pairCode.value = "";
    pairCode.focus();
  }

  function probePairing() {
    if (location.protocol !== "http:") return;
    let timer = null;
    const controller = new AbortController();
    const timeout = new Promise(function (_, reject) {
      timer = setTimeout(function () {
        controller.abort();
        reject(new Error("timeout"));
      }, 15000);
    });
    Promise.race([fetch("api", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ do: "hello" }),
      signal: controller.signal
    }), timeout]).then(function (res) {
      if (!res || !res.ok) throw new Error("http");
      return res.json();
    }).then(function (data) {
      if (!data || typeof data !== "object") return;
      setPairingPossible(data.pair === true);
      if (data.pair === true && !directKey) openPair();
    }).catch(function () {
      // no pairing available
    }).finally(function () {
      if (timer !== null) clearTimeout(timer);
    });
  }

  function pollHello() {
    if (!directKey) return;
    if (document.visibilityState !== "visible") return;
    if (pendingRequests > 0) { schedulePoll(); return; }
    directRequest("hello", helperSeenExtra(), true).then(function (res) {
      if (res && res.key === directKey) handleDirectResponse(res, { onceNoAnswer: true });
      if (directKey) schedulePoll();
    });
  }

  async function sendCurrentProgram(what) {
    if (!directKey || actionPending > 0 || encodingActive) return;
    if (worldPaused) {
      if (!canDefer) return;
      if (deferred && (deferred.status === "waiting" || deferred.status === "sending")) return;
    }
    const startKey = directKey;
    const startEpoch = worldEpoch;
    const startPaused = worldPaused;
    const startCanDefer = canDefer;
    const token = ++encodingToken;
    encodingActive = true;
    updateDirectButtons();
    let validated;
    try {
      validated = validateProgram(program());
    } catch (e) {
      finishEncoding(token);
      setMessage(e && e.message ? e.message : t("err_invalid"));
      return;
    }
    let code;
    try {
      code = await encode(validated);
    } catch (e) {
      finishEncoding(token);
      setMessage(e && e.message ? e.message : t("err_invalid"));
      return;
    }
    if (token !== encodingToken) return;
    if (!directKey || directKey !== startKey) { finishEncoding(token); return; }
    if (worldPaused !== startPaused || worldEpoch !== startEpoch) { finishEncoding(token); return; }
    if (startPaused) {
      if (!canDefer || canDefer !== startCanDefer) { finishEncoding(token); return; }
      if (deferred && (deferred.status === "waiting" || deferred.status === "sending")) { finishEncoding(token); return; }
      const pending = directRequest("defer", { mode: what, code: code });
      finishEncoding(token);
      const res = await pending;
      handleDirectResponse(res);
    } else {
      cancelDraft();
      lastCode = code;
      const pending = directRequest(what, { code: code });
      finishEncoding(token);
      const res = await pending;
      handleDirectResponse(res);
    }
  }

  async function stopProgram() {
    if (!directKey || worldPaused) return;
    const res = await directRequest("stop");
    handleDirectResponse(res);
  }

  function startDirect(fromHash, linkHasNoProgram) {
    if (!directKey) return;
    pollHello();
    if (fromHash && linkHasNoProgram) {
      directRequest("get", helperSeenExtra(), true).then(handleDirectResponse);
    }
  }

  function parseHash() {
    let params;
    try {
      params = new URLSearchParams(location.hash.startsWith("#") ? location.hash.slice(1) : "");
    } catch (e) {
      return { code: null, lang: null, name: null, key: null, c: null };
    }
    return { code: params.get("p"), lang: params.get("l"), name: params.get("n"),
      key: params.get("t"), c: params.get("c") };
  }

  function clearHash() {
    try {
      history.replaceState(null, "", location.pathname + location.search);
    } catch (e) {
      try { location.hash = ""; } catch (e2) { /* ignore */ }
    }
  }

  async function init() {
    Hints.setOnHelperClosed(rememberHelperClosed);
    Hints.setOnHelperVisible(syncHelperLayout);
    const hash = parseHash();
    const localeInfo = await window.CodebotI18n.init({ linkLang: hash.lang });
    currentLang = localeInfo.tag;
    if (typeof hash.name === "string") agentName = hash.name;
    const keyFromHash = (typeof hash.key === "string" && hash.key !== "") ? hash.key : null;
    const codeFromHash = (typeof hash.c === "string" && location.protocol === "http:"
      && keyFromHash === null && /^\d{6}$/.test(hash.c)) ? hash.c : null;
    const sessionKey = readSessionKey();
    const localKey = readLocalKey();
    if (keyFromHash !== null) {
      directKey = keyFromHash;
      storeSessionKey(directKey);
    } else if (sessionKey) {
      directKey = sessionKey;
    } else if (localKey) {
      directKey = localKey;
      storeSessionKey(directKey);
    } else {
      directKey = null;
    }
    closedNews = readClosedNews(directKey);
    setLayoutAttributes(layoutFor(window.innerWidth, window.innerHeight));
    defineBlocks();
    applyBlocklyLanguage(currentLang);
    updateStaticTexts();
    updateDirectUI();
    Hints.init(currentLang);
    injectWorkspace();
    const savedState = readLocalState();
    try {
      loadState(savedState || null);
      hasRealDraft = !!savedState;
    } catch (e) {
      try {
        injectWorkspace();
        loadState(null);
      } catch (e2) { /* ignore */ }
      hasRealDraft = false;
    }
    historyStore.migrateLegacy();
    openedExampleKey = readOpenedExample();
    if (hash.code !== null) {
      try {
        const decoded = await decode(hash.code);
        const res = replaceWorkspace(workspaceState(decoded), { reason: "link" });
        if (!res.ok) setMessage(t("history_snapshot_failed"));
        else setMessage(t("loaded_link"), true);
      } catch (e) {
        setMessage(t("cannot_read_code"));
      }
      clearHash();
    } else if (keyFromHash !== null || hash.c !== null) {
      clearHash();
    }
    updateStaticTexts();
    updateDirectUI();
    if (codeFromHash !== null) {
      if (directKey !== null) openHashPair(codeFromHash);
      else startAutoPair(codeFromHash, false);
    } else if (directKey) startDirect(keyFromHash !== null, hash.code === null);
    else probePairing();
  }

  window.addEventListener("resize", onViewportResize);

  window.codebot = {
    ready: null,
    load: load,
    program: program,
    encode: encode,
    decode: decode,
    workspace: null
  };
  window.codebot.ready = init().then(function () {
    return true;
  }, function (e) {
    setMessage(e && e.message ? e.message : t("cannot_read_code"));
    return true;
  });
})();
