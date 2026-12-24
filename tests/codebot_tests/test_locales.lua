-- Synthetic third-language checks (spec 7.14). Registered only in a disposable copy with a fixture pack.
return function(T)
	local test, eq, ok, no = T.test, T.eq, T.ok, T.no
	if not core.settings:get_bool("codebot_test_synthetic_locale") then return end
	local B, P, L = codebot.blocks, codebot.program, codebot.labels
	local function prog(...) return {version = 1, body = {...}} end

	test("locale: game text domains, block labels and fallback", function()
		local S, SP = core.get_translator("codebot"), core.get_translator("codebot_place")
		eq(core.get_translated_string("de", S("Actions")), "Aktionen", "codebot domain")
		eq(core.get_translated_string("de", SP("forward")), "vorn", "codebot_place domain")
		eq(core.get_translated_string("en", S("Actions")), "Actions", "English unchanged")
		eq(core.get_translated_string("ru", S("Actions")), "Действия", "Russian unchanged")

		eq(L.category("actions", "de"), "Aktionen", "category")
		eq(L.template("move", "de"), "gehe {dir} {n}", "template")
		eq(L.value("dir", "forward", "de", "move"), "nach vorn", "ordinary enum")
		eq(L.value("dir", "forward", "de", "detect"), "vorn", "place enum")
		eq(L.hint("move", "de"), "Der Testbot geht so viele Schritte. Ein Schritt ist ein Block der Welt. Wenn etwas im Weg ist, bleibt er stehen.", "hint")
		eq(L.hint("dig", "de"), L.hint("dig", "en"), "missing hint falls back to English")

		-- Installed spelling first, then base language, then English.
		eq(L.category("actions", "de-DE"), "Aktionen", "de-DE resolves to installed de for labels")
		eq(L.template("move", "de-DE"), "gehe {dir} {n}", "de-DE template")
		eq(L.value("dir", "forward", "de-DE", "detect"), "vorn", "de-DE place enum")
		eq(L.hint("move", "de-DE"), L.hint("move", "de"), "de-DE hint")
		local old = core.get_player_information
		core.get_player_information = function(name) return {lang_code = "de-DE"} end
		eq(codebot.helper.player_language("ann"), "de", "player language resolves to the installed spelling")
		core.get_player_information = old
	end)

	test("locale: share and pairing links preserve only valid safe tags", function()
		local code = codebot.share.encode(prog(B.new("come")))
		local link = codebot.share.link("https://example.org/edit/", code, "de-DE", "Bot")
		ok(link and link:find("&l=de%-DE", 1) ~= nil, "valid regional tag is preserved: " .. tostring(link))
		local plain = codebot.share.link("https://example.org/edit/", code, "pt_BR", "Bot")
		ok(plain and plain:find("&l=pt_BR", 1) ~= nil, "valid underscore tag is preserved: " .. tostring(plain))
		for _, bad in ipairs({"de/../x", "de-DE<script>", "../de", "123", string.rep("a", 40), "d", "de-", "de--DE"}) do
			local url = codebot.share.link("https://example.org/edit/", code, bad, "Bot")
			ok(url and url:find("&l=en", 1, true) ~= nil and not url:find("script", 1, true) and not url:find("..", 1, true), "invalid tag " .. bad .. " falls back to en: " .. tostring(url))
		end
	end)
	test("locale: worker view builds and validates bounded message maps and accepts old views", function()
		local WV = dofile(core.get_modpath("codebot") .. "/src/worker_view.lua")(codebot.short)
		local base = {session = "locale-session", seq = 1, tick_at = 1, bots = {}, links = {}, helpers = {}, blocks = {}}
		local messages = {de = {
			paused = "Die Testwelt ist pausiert.",
			busy = "Bitte kurz warten.",
			invalid = "Ungültiger Testwert.",
			program_error = "Testfehler: @1",
		}}
		local input = {}
		for k, v in pairs(base) do input[k] = v end
		input.messages = messages
		local snap, err = WV.build(input)
		ok(snap, "worker_view.build accepts messages: " .. tostring(err))
		ok(WV.validate(snap), "worker_view.validate accepts built snapshot")
		eq(snap.messages and snap.messages.de and snap.messages.de.paused, "Die Testwelt ist pausiert.", "message survives build")
		eq(snap.messages and snap.messages.de and snap.messages.de.program_error, "Testfehler: @1", "placeholder text survives")
		local old, olderr = WV.build(base)
		ok(old, "old view without messages still builds: " .. tostring(olderr))
		ok(WV.validate(old), "old view without messages still validates")
		eq(old.messages, nil, "old view has no message map")
		local function fullMessages()
			return {de = {
				paused = "Die Testwelt ist pausiert.",
				busy = "Bitte kurz warten.",
				invalid = "Ungültiger Testwert.",
				program_error = "Testfehler: @1",
			}}
		end
		local mutations = {
			unknown_key = function(m) m.de.extra = "nope" end,
			non_string = function(m) m.de.paused = 5 end,
			too_long = function(m) m.de.paused = string.rep("x", 5000) end,
			too_long_error = function(m) m.de.program_error = "Fehler: @1 " .. string.rep("x", 5000) end,
			bad_language = function(m) m["de-DE<script>"] = m.de; m.de = nil end,
			malformed_language = function(m) m["de--DE"] = m.de; m.de = nil end,
			other_placeholder = function(m) m.de.program_error = "Fehler: @2" end,
			repeated_placeholder = function(m) m.de.program_error = "Fehler: @1 und @1" end,
			missing_placeholder = function(m) m.de.program_error = "Fehler ohne Platzhalter" end,
			number_ten_placeholder = function(m) m.de.program_error = "Fehler: @10" end,
			paused_placeholder = function(m) m.de.paused = "Die Welt ist pausiert: @1" end,
			busy_placeholder = function(m) m.de.busy = "Bitte warten: @1" end,
			invalid_placeholder = function(m) m.de.invalid = "Ungültig: @1" end,
		}
		for what, mutate in pairs(mutations) do
			local msgs = fullMessages(); mutate(msgs)
			local bad = {}
			for k, v in pairs(base) do bad[k] = v end
			bad.messages = msgs
			local result, why = WV.build(bad)
			ok(not result, what .. " messages must be rejected, got " .. tostring(result) .. " (" .. tostring(why) .. ")")
			ok(type(why) == "string" and #why > 0, what .. " gives a diagnostic")
			local snap2 = {}
			for k, v in pairs(snap) do snap2[k] = v end
			snap2.messages = msgs
			local vok, vwhy = WV.validate(snap2)
			ok(not vok, what .. " messages must also fail validate, got " .. tostring(vok))
			ok(type(vwhy) == "string" and #vwhy > 0, what .. " validate gives a diagnostic")
		end
	end)

	test("locale: pt_BR resolves from pt_BR, pt-BR and pt-br for labels, helper and both domains", function()
		local S, SP = core.get_translator("codebot"), core.get_translator("codebot_place")
		eq(core.get_translated_string("pt_BR", S("Actions")), "Ações", "codebot pt_BR domain")
		eq(core.get_translated_string("pt_BR", SP("forward")), "frente", "codebot_place pt_BR domain")
		for _, tag in ipairs({"pt_BR", "pt-BR", "pt-br"}) do
			eq(L.category("actions", tag), "Ações", "category " .. tag)
			eq(L.template("move", tag), "mover {dir} {n}", "template " .. tag)
			eq(L.value("dir", "forward", tag, "move"), "para frente", "enum " .. tag)
			eq(L.value("dir", "forward", tag, "detect"), "frente", "place enum " .. tag)
			eq(L.hint("move", tag), "O bot de teste anda tantos passos. Um passo é um bloco do mundo. Se algo estiver no caminho, ele para.", "hint " .. tag)
			eq(L.hint("dig", tag), L.hint("dig", "en"), "missing pt_BR hint fallback " .. tag)
		end
		local old = core.get_player_information
		for _, code in ipairs({"pt_BR", "pt-BR", "pt-br"}) do
			core.get_player_information = function() return {lang_code = code} end
			eq(codebot.helper.player_language("ann"), "pt_BR", "player language " .. code)
		end
		core.get_player_information = old
	end)

	test("locale: a missing regional variant falls back to English", function()
		for _, tag in ipairs({"pt-PT", "pt-pt", "pt_PT", "pt"}) do
			eq(L.category("actions", tag), L.category("actions", "en"), "missing region category " .. tag)
			eq(L.template("move", tag), L.template("move", "en"), "missing region template " .. tag)
			eq(L.value("dir", "forward", tag, "move"), L.value("dir", "forward", "en", "move"), "missing region enum " .. tag)
			eq(L.value("dir", "forward", tag, "detect"), L.value("dir", "forward", "en", "detect"), "missing region place enum " .. tag)
			eq(L.hint("move", tag), L.hint("move", "en"), "missing region hint " .. tag)
		end
		local old = core.get_player_information
		for _, code in ipairs({"pt-PT", "pt-pt", "pt_PT", "pt"}) do
			core.get_player_information = function() return {lang_code = code} end
			eq(codebot.helper.player_language("ann"), "en", "missing region player language " .. code)
		end
		core.get_player_information = old
		eq(codebot.share.resolve_lang("pt-PT"), "en", "missing region share resolve")
	end)

end
