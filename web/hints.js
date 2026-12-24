"use strict";
/* SPDX-License-Identifier: GPL-3.0-or-later */
(function () {
  const D = window.CODEBOT_DEFINITIONS;
  const TEXTS = window.CODEBOT_TEXT;
  const STORAGE_KEY = "codebot_hint";
  const LUA_STORAGE_KEY = "codebot_lua";
  const card = document.getElementById("hint");
  const textEl = document.getElementById("hint-text");
  const sayBtn = document.getElementById("hint-say");
  const closeBtn = document.getElementById("hint-close");
  const helpBtn = document.getElementById("help");
  const helperCard = document.getElementById("helper");
  const helperBtn = document.getElementById("helper-btn");
  const helperSayBtn = document.getElementById("helper-say");
  const luaCard = document.getElementById("lua");
  const luaBtn = document.getElementById("lua-btn");

  let language = "en";
  let open = false;
  let helperOpen = false;
  let luaOpen = false;
  let flyoutVisible = false;
  let mode = "hint";
  let currentType = "start";
  let currentBlockId = null;
  let currentText = "";
  let helperSpeechText = "";
  let speechTalking = false;
  let speechUtterance = null;
  let speechOwner = null;
  let onHelperClosed = null;
  let onHelperVisible = null;
  let helperWasVisible = false;
  let initialized = false;

  function langCode(lang) {
    return TEXTS[lang] ? lang : "en";
  }

  function t(key) {
    const lang = langCode(language);
    let s = TEXTS[lang][key];
    if (s === undefined) s = TEXTS.en[key];
    return s === undefined ? key : s;
  }

  function hintFor(type, lang) {
    const l = langCode(lang || language);
    const words = D.words[l] || D.words.en;
    const hints = words.hints || {};
    if (hints[type] !== undefined) return hints[type];
    return hints.start || "";
  }

  function updateVisibility() {
    const helperVisible = helperOpen && !flyoutVisible;
    const luaVisible = !helperOpen && luaOpen && !flyoutVisible;
    const hintVisible = !helperOpen && !luaOpen && open && !flyoutVisible;
    card.hidden = !hintVisible;
    if (helperCard) helperCard.hidden = !helperVisible;
    if (luaCard) luaCard.hidden = !luaVisible;
    helpBtn.setAttribute("aria-expanded", hintVisible ? "true" : "false");
    if (helperBtn) helperBtn.setAttribute("aria-expanded", helperVisible ? "true" : "false");
    if (luaBtn) luaBtn.setAttribute("aria-pressed", luaVisible ? "true" : "false");
    if (helperVisible !== helperWasVisible) {
      helperWasVisible = helperVisible;
      if (helperVisible && typeof onHelperVisible === "function") onHelperVisible();
    }
  }

  function renderText() {
    textEl.textContent = currentText;
  }

  function hasSpeech() {
    return typeof window.speechSynthesis !== "undefined" && typeof window.SpeechSynthesisUtterance !== "undefined";
  }

  function langBase(lang) {
    return String(lang || "").toLowerCase().replace(/_/g, "-").split("-")[0];
  }

  function voiceMatchesLanguage(voice, lang) {
    return langBase(voice && voice.lang) === langBase(lang);
  }

  function pickVoice() {
    if (!hasSpeech()) return null;
    let voices = [];
    try { voices = window.speechSynthesis.getVoices() || []; } catch (e) { voices = []; }
    const matching = voices.filter(function (v) { return voiceMatchesLanguage(v, language); });
    if (!matching.length) return null;
    for (const v of matching) if (v.localService === true) return v;
    for (const v of matching) if (v.localService !== false) return v;
    return matching[0];
  }

  function stopSpeaking() {
    if (!speechTalking && !speechUtterance) { speechOwner = null; return; }
    speechTalking = false;
    speechUtterance = null;
    speechOwner = null;
    try {
      if (window.speechSynthesis && typeof window.speechSynthesis.cancel === "function") window.speechSynthesis.cancel();
    } catch (e) { /* ignore */ }
  }

  function updateVoiceButtons() {
    if (!hasSpeech()) {
      if (sayBtn) sayBtn.hidden = true;
      if (helperSayBtn) helperSayBtn.hidden = true;
      if (speechTalking) stopSpeaking();
      return null;
    }
    const voice = pickVoice();
    if (!voice) {
      if (sayBtn) sayBtn.hidden = true;
      if (helperSayBtn) helperSayBtn.hidden = true;
      if (speechTalking) stopSpeaking();
      return null;
    }
    const remote = voice.localService === false;
    const label = t("read_aloud");
    const title = remote ? t("read_remote") : label;
    if (sayBtn) {
      sayBtn.hidden = false;
      sayBtn.textContent = label;
      sayBtn.title = title;
      sayBtn.setAttribute("aria-label", title);
    }
    if (helperSayBtn) {
      const show = helperSpeechText !== "";
      helperSayBtn.hidden = !show;
      if (show) {
        helperSayBtn.textContent = label;
        helperSayBtn.title = title;
        helperSayBtn.setAttribute("aria-label", title);
      }
    }
    return voice;
  }

  function updateLabels() {
    helpBtn.textContent = "?";
    helpBtn.title = t("hint");
    helpBtn.setAttribute("aria-label", t("hint"));
    closeBtn.textContent = t("close");
    updateVoiceButtons();
  }

  function speakText(text, owner) {
    if (!hasSpeech() || !text) return;
    const voice = pickVoice();
    if (!voice) return;
    if (speechTalking) stopSpeaking();
    const utterance = new window.SpeechSynthesisUtterance(text);
    utterance.lang = String(language).replace(/_/g, "-");
    utterance.voice = voice;
    if (typeof utterance.addEventListener === "function") {
      utterance.addEventListener("end", function () {
        if (speechUtterance === utterance) { speechTalking = false; speechUtterance = null; speechOwner = null; }
      });
      utterance.addEventListener("error", function () {
        if (speechUtterance === utterance) { speechTalking = false; speechUtterance = null; speechOwner = null; }
      });
    }
    speechUtterance = utterance;
    speechTalking = true;
    speechOwner = owner;
    try {
      window.speechSynthesis.speak(utterance);
    } catch (e) {
      speechTalking = false;
      speechUtterance = null;
      speechOwner = null;
    }
  }

  function onVoicesChanged() {
    updateVoiceButtons();
  }

  function setupVoices() {
    if (typeof window.speechSynthesis === "undefined") return;
    const synth = window.speechSynthesis;
    if (typeof synth.addEventListener === "function") synth.addEventListener("voiceschanged", onVoicesChanged);
    else synth.onvoiceschanged = onVoicesChanged;
  }

  function init(lang) {
    if (initialized) return;
    language = langCode(lang || language);
    let pref = null;
    try { pref = localStorage.getItem(STORAGE_KEY); } catch (e) { pref = null; }
    if (pref === "open" || pref === "closed") open = pref === "open";
    else open = window.innerHeight >= 500;
    let luaPref = null;
    try { luaPref = localStorage.getItem(LUA_STORAGE_KEY); } catch (e) { luaPref = null; }
    luaOpen = luaPref === "open";
    helperOpen = false;
    mode = "hint";
    currentType = "start";
    currentBlockId = null;
    currentText = hintFor("start", language);
    setupVoices();
    updateLabels();
    renderText();
    updateVisibility();
    initialized = true;
  }

  function saveLua() {
    try { localStorage.setItem(LUA_STORAGE_KEY, luaOpen ? "open" : "closed"); } catch (e) { /* ignore */ }
  }

  function setOpen(value) {
    const next = !!value;
    if (next && helperOpen) closeHelper(true);
    if (next && luaOpen) { luaOpen = false; saveLua(); }
    open = next;
    try { localStorage.setItem(STORAGE_KEY, open ? "open" : "closed"); } catch (e) { /* ignore */ }
    if (!open) {
      if (speechTalking && speechOwner === "hint") stopSpeaking();
    } else if (mode === "hint") {
      currentText = hintFor(currentType, language);
    }
    renderText();
    updateVoiceButtons();
    updateVisibility();
  }

  function openHelper() {
    if (helperOpen) return;
    helperOpen = true;
    if (speechTalking && speechOwner === "hint") stopSpeaking();
    updateVisibility();
  }

  function closeHelper(fromUser) {
    if (!helperOpen) return;
    helperOpen = false;
    if (speechTalking && speechOwner === "helper") stopSpeaking();
    if (fromUser !== false && typeof onHelperClosed === "function") onHelperClosed();
    updateVisibility();
  }

  function forgetHelper() {
    helperOpen = false;
    helperSpeechText = "";
    if (speechTalking && speechOwner === "helper") stopSpeaking();
    updateVoiceButtons();
    updateVisibility();
  }

  function setHelperSpeech(text) {
    const value = String(text || "");
    if (value === helperSpeechText) {
      updateVoiceButtons();
      return;
    }
    helperSpeechText = value;
    if (speechTalking && speechOwner === "helper") stopSpeaking();
    updateVoiceButtons();
  }

  function openLua() {
    if (luaOpen && !helperOpen) return;
    if (helperOpen) closeHelper(true);
    luaOpen = true;
    saveLua();
    if (speechTalking) stopSpeaking();
    updateVisibility();
  }

  function closeLua() {
    if (!luaOpen) return;
    luaOpen = false;
    saveLua();
    updateVisibility();
  }

  function setLanguage(lang) {
    const next = langCode(lang);
    const changed = next !== language;
    language = next;
    if (changed && speechTalking) stopSpeaking();
    if (mode === "hint") currentText = hintFor(currentType, language);
    renderText();
    updateLabels();
    updateVisibility();
  }

  function showHint(type, blockId, force) {
    const nextType = type || "start";
    const nextId = blockId === undefined ? null : blockId;
    if (!force && mode === "hint" && currentType === nextType && currentBlockId === nextId) return;
    const changed = mode !== "hint" || currentType !== nextType || currentBlockId !== nextId;
    mode = "hint";
    currentType = nextType;
    currentBlockId = nextId;
    if (changed && speechTalking && speechOwner === "hint") stopSpeaking();
    currentText = hintFor(currentType, language);
    renderText();
    updateVoiceButtons();
    updateVisibility();
  }

  function showText(text, key) {
    const value = String(text || "");
    const nextId = key === undefined ? null : key;
    const changed = mode !== "text" || currentText !== value || currentBlockId !== nextId;
    mode = "text";
    currentType = null;
    currentBlockId = nextId;
    currentText = value;
    if (changed && speechTalking && speechOwner === "hint") stopSpeaking();
    renderText();
    updateVoiceButtons();
    updateVisibility();
  }

  function setFlyoutVisible(visible) {
    const value = !!visible;
    if (flyoutVisible === value) return;
    flyoutVisible = value;
    updateVisibility();
  }

  function rectOf(el) {
    const wasHidden = el.hidden;
    const oldVisibility = el.style.visibility;
    el.hidden = false;
    el.style.visibility = "hidden";
    const r = el.getBoundingClientRect();
    el.hidden = wasHidden;
    el.style.visibility = oldVisibility;
    return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height };
  }

  function cardRectFor(type) {
    if (helperOpen && helperCard) return rectOf(helperCard);
    if (luaOpen && luaCard) return rectOf(luaCard);
    if (!open) return null;
    const oldText = textEl.textContent;
    const wasHidden = card.hidden;
    const oldVisibility = card.style.visibility;
    textEl.textContent = hintFor(type || currentType, language);
    card.hidden = false;
    card.style.visibility = "hidden";
    const r = card.getBoundingClientRect();
    card.hidden = wasHidden;
    card.style.visibility = oldVisibility;
    textEl.textContent = oldText;
    return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height };
  }

  helpBtn.addEventListener("click", function () {
    if (helperOpen || luaOpen) { setOpen(true); return; }
    setOpen(!open);
  });
  closeBtn.addEventListener("click", function () { setOpen(false); });
  sayBtn.addEventListener("click", function () {
    if (speechTalking && speechOwner === "hint") stopSpeaking();
    else speakText(currentText, "hint");
  });
  if (helperSayBtn) helperSayBtn.addEventListener("click", function () {
    if (speechTalking && speechOwner === "helper") stopSpeaking();
    else speakText(helperSpeechText, "helper");
  });

  window.CODEBOT_HINTS = {
    init: init,
    setLanguage: setLanguage,
    showHint: showHint,
    showText: showText,
    setFlyoutVisible: setFlyoutVisible,
    cardRectFor: cardRectFor,
    isOpen: function () { return open; },
    open: function () { setOpen(true); },
    close: function () { setOpen(false); },
    stopSpeaking: stopSpeaking,
    hintFor: hintFor,
    openHelper: openHelper,
    closeHelper: closeHelper,
    forgetHelper: forgetHelper,
    setHelperSpeech: setHelperSpeech,
    isHelperOpen: function () { return helperOpen; },
    isHelperVisible: function () { return helperOpen && !flyoutVisible; },
    openLua: openLua,
    closeLua: closeLua,
    isLuaOpen: function () { return luaOpen; },
    isLuaVisible: function () { return luaOpen && !helperOpen && !flyoutVisible; },
    setOnHelperClosed: function (fn) { onHelperClosed = fn; },
    setOnHelperVisible: function (fn) { onHelperVisible = fn; }
  };
})();
