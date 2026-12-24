-- SPDX-License-Identifier: GPL-3.0-or-later
-- The helper: keys, tools, what waits for the page, and the window for parents (spec 7.9).
-- Conversations, tools and the MCP protocol are shared with the in-game worker.
return function(registry, runtime, link, labels, blocks, program, short, share, settings, json, mcp, helper_service)
	local M = {}
	local S = core.get_translator("codebot")
	local B = blocks
	local P = program
	local HELPERS_KEY = "helpers"
	local DEVICE_DAYS = 60

	local helpers = {}         -- helpers[sha1(key)] = {player, day}
	local player_hash = {}     -- player_hash[player] = sha1(key)
	local pending_display = {} -- pending_display[player] = key shown once in the window
	local on_access_change = nil
	-- Several messages in one second can put the counter ahead of the clock.
	local NEWS_KEY = "helper_news_counter"
	local news_counter = 0

	local function now()
		return core.get_us_time() / 1000000
	end

	local function today()
		return math.floor(os.time() / 86400)
	end

	local function next_news()
		news_counter = math.max(news_counter + 1, os.time())
		registry.storage:set_string(NEWS_KEY, tostring(news_counter))
		return news_counter
	end

	function M.reserve_news_range()
		local saved = tonumber(registry.storage:get_string(NEWS_KEY)) or 0
		if saved ~= saved or saved < 0 or saved ~= math.floor(saved) then saved = 0 end
		local base = math.max(news_counter, saved, os.time())
		local from = base + 1
		local to = from + 100000000 - 1
		if to > 9007199254740991 or to ~= math.floor(to) then return nil end
		news_counter = to
		registry.storage:set_string(NEWS_KEY, tostring(to))
		return from, to
	end

	local function access_changed()
		if type(on_access_change) == "function" then pcall(on_access_change) end
	end

	function M.set_on_access_change(fn)
		on_access_change = type(fn) == "function" and fn or nil
	end

	local function player_lang(name)
		local info = core.get_player_information(name)
		if type(info) == "table" and type(info.lang_code) == "string" and info.lang_code ~= "" then
			return share.resolve_lang(info.lang_code)
		end
		return "en"
	end

	local function T(lang, text, ...)
		local n = select("#", ...)
		local markup
		if n > 0 then markup = S(text, ...) else markup = S(text) end
		return core.get_translated_string(lang or "en", markup)
	end

	local function random_key()
		local ok, raw = pcall(function()
			return SecureRandom(16):next_bytes(16)
		end)
		if not ok or type(raw) ~= "string" or #raw < 16 then return nil end
		local parts = {}
		for i = 1, 16 do parts[i] = string.format("%02x", raw:byte(i)) end
		return table.concat(parts)
	end

	local function save_helpers()
		local out = {}
		local any = false
		for hash, rec in pairs(helpers) do
			out[hash] = {player = rec.player, day = rec.day}
			any = true
		end
		if any then
			registry.storage:set_string(HELPERS_KEY, core.write_json(out))
		else
			registry.storage:set_string(HELPERS_KEY, "")
		end
	end

	local function rebuild_player_hash()
		player_hash = {}
		for hash, rec in pairs(helpers) do player_hash[rec.player] = hash end
	end

	local function prune_helpers()
		local d = today()
		local changed = false
		for hash, rec in pairs(helpers) do
			if d - rec.day >= DEVICE_DAYS then
				helpers[hash] = nil
				changed = true
			end
		end
		if changed then
			rebuild_player_hash()
			save_helpers()
		end
	end

	local function load_helpers()
		news_counter = tonumber(registry.storage:get_string(NEWS_KEY)) or 0
		helpers = {}
		player_hash = {}
		local raw = registry.storage:get_string(HELPERS_KEY)
		if type(raw) ~= "string" or raw == "" then return end
		local ok, parsed = pcall(core.parse_json, raw, nil, true)
		local good = ok and type(parsed) == "table"
		if good then
			for hash, rec in pairs(parsed) do
				if type(hash) ~= "string" or #hash ~= 40 or not hash:match("^%x+$")
						or type(rec) ~= "table" or type(rec.player) ~= "string"
						or type(rec.day) ~= "number" then
					good = false
					break
				end
			end
		end
		if not good then
			helpers = {}
			core.log("warning", "codebot: ignored unreadable helpers")
			return
		end
		for hash, rec in pairs(parsed) do
			helpers[hash] = {player = rec.player, day = math.floor(rec.day)}
		end
		prune_helpers()
		rebuild_player_hash()
	end

	local function safe_log(text)
		local msg = tostring(text or ""):gsub("\27%[[%d;]*m", ""):gsub("%c", " ")
		if #msg > 400 then msg = msg:sub(1, 400) end
		core.log("error", "codebot: helper " .. msg)
	end

	local function id_less(a, b)
		local na = tostring(a.id):match("^a(%d+)$")
		local nb = tostring(b.id):match("^a(%d+)$")
		if na and nb then return tonumber(na) < tonumber(nb) end
		return tostring(a.id) < tostring(b.id)
	end

	local function named_bots(player)
		local recs = {}
		for _, rec in ipairs(registry.list()) do
			if rec.deployed and registry.can_access(rec.id, player) then recs[#recs + 1] = rec end
		end
		table.sort(recs, id_less)
		local lower_player = tostring(player or ""):lower()
		local used = {}
		local out = {}
		for _, rec in ipairs(recs) do
			local raw = tostring(rec.name or "")
			local base = raw
			local lower = raw:lower()
			if lower == tostring(rec.owner or ""):lower() or lower == lower_player then base = "Bot" end
			local candidate = base
			local n = 1
			while used[candidate:lower()] do
				n = n + 1
				candidate = base .. " " .. tostring(n)
			end
			used[candidate:lower()] = true
			out[#out + 1] = {rec = rec, name = candidate}
		end
		return out
	end

	local catalogues = {}
	local function catalogue(lang)
		lang = type(lang) == "string" and lang or "en"
		if catalogues[lang] == nil then
			catalogues[lang] = helper_service.block_catalogue(B, labels, lang)
		end
		return catalogues[lang]
	end

	local function find_named(player, id)
		for _, entry in ipairs(named_bots(player)) do
			if entry.rec.id == id then return entry end
		end
		return nil
	end

	local provider = {
		bots = function(player)
			local out = {}
			for _, entry in ipairs(named_bots(player)) do
				out[#out + 1] = {id = entry.rec.id, name = entry.name}
			end
			return out
		end,
		bot = function(player, id)
			local entry = find_named(player, id)
			if not entry then return nil end
			local rec = entry.rec
			local err = (runtime.status(id) == "error" and rec.vm) and rec.vm.error or nil
			return {
				id = id,
				name = entry.name,
				program = short.to(rec.program),
				state = runtime.status(id),
				error = err,
			}
		end,
		language = player_lang,
		last_bot = function(player) return link.last_used(player) end,
		blocks = catalogue,
		available = function(player)
			return core.get_player_by_name(player) ~= nil and link.is_near(player)
		end,
	}

	local service = helper_service.new({
		json = json,
		parse_json = core.parse_json,
		mcp = mcp,
		short = short,
		share = share,
		program = program,
		provider = provider,
		authenticate = function(token)
			prune_helpers()
			local rec = helpers[core.sha1(token)]
			if rec then return rec.player end
			return nil
		end,
		sha1 = core.sha1,
		now = now,
		log = safe_log,
		next_news = next_news,
		on_request = function(player)
			local hash = player_hash[player]
			local rec = hash and helpers[hash]
			if rec then
				local d = today()
				if rec.day ~= d then
					rec.day = d
					save_helpers()
				end
			end
		end,
	})

	function M.reload()
		helpers = {}
		player_hash = {}
		pending_display = {}
		service.reset()
		load_helpers()
	end

	function M.exists(player)
		if type(player) ~= "string" or player == "" then return false end
		prune_helpers()
		return player_hash[player] ~= nil
	end

	function M.new_key(player)
		if type(player) ~= "string" or player == "" then return nil end
		if not link.is_near(player) then return nil end
		prune_helpers()
		local key, hash = nil, nil
		for _ = 1, 8 do
			local k = random_key()
			if k then
				local h = core.sha1(k)
				if not helpers[h] then key, hash = k, h; break end
			end
		end
		if not key then return nil end
		local old = player_hash[player]
		if old then helpers[old] = nil end
		helpers[hash] = {player = player, day = today()}
		rebuild_player_hash()
		service.drop_scope(player)
		pending_display[player] = key
		save_helpers()
		access_changed()
		return key
	end

	function M.remove(player)
		if type(player) ~= "string" then return end
		local hash = player_hash[player]
		if hash then
			helpers[hash] = nil
			player_hash[player] = nil
			save_helpers()
		end
		service.drop_scope(player)
		pending_display[player] = nil
		access_changed()
	end

	function M.mark_used_digest(digest)
		if type(digest) ~= "string" then return false end
		prune_helpers()
		local rec = helpers[digest]
		if not rec then return false end
		local d = today()
		if rec.day ~= d then
			rec.day = d
			save_helpers()
			access_changed()
		end
		return true
	end

	function M.pause_digest_for(player)
		if type(player) ~= "string" or player == "" then return nil end
		prune_helpers()
		if core.get_player_by_name(player) == nil then return nil end
		return player_hash[player]
	end

	function M.player_language(player)
		return player_lang(player)
	end

	local function public_name_of(rec, player)
		local raw = tostring(rec.name or "")
		local lower = raw:lower()
		if lower == tostring(rec.owner or ""):lower()
				or (player ~= nil and lower == tostring(player):lower()) then
			return "Bot"
		end
		return raw
	end

	function M.public_bot_name(rec, player)
		return public_name_of(rec, player)
	end

	function M.public_name(player, id)
		local entry = find_named(player, id)
		if entry then return entry.name end
		local rec = registry.get(id)
		if rec then return public_name_of(rec, player) end
		return nil
	end

	function M.pause_away_scopes()
		prune_helpers()
		local out = {}
		for hash, rec in pairs(helpers) do
			if core.get_player_by_name(rec.player) == nil then
				out[#out + 1] = {
					digest = hash,
					expires = (rec.day + DEVICE_DAYS) * 86400,
				}
			end
		end
		return out
	end

	function M.pause_scopes()
		prune_helpers()
		local out = {}
		for hash, rec in pairs(helpers) do
			local player = rec.player
			if core.get_player_by_name(player) ~= nil then
				local entries = named_bots(player)
				local ids, names, allowed = {}, {}, {}
				for _, entry in ipairs(entries) do
					local id = entry.rec.id
					ids[#ids + 1] = id
					names[id] = entry.name
					allowed[id] = true
				end
				local last = link.last_used(player)
				if last and not allowed[last] then last = nil end
				local scope = {
					digest = hash,
					bots = ids,
					names = names,
					language = player_lang(player),
					expires = (rec.day + DEVICE_DAYS) * 86400,
				}
				if last then scope.last = last end
				out[#out + 1] = scope
			end
		end
		return out
	end

	function M.news(player, id, seen)
		if not M.exists(player) then return nil end
		return service.news(player, id, seen)
	end

	function M.draft(player, id, code)
		if not M.exists(player) then return end
		service.draft(player, id, code)
	end

	function M.task_done(player, id, n)
		if not M.exists(player) then return end
		service.task_done(player, id, n)
	end

	function M.example_opened(player, id, n)
		if not M.exists(player) then return end
		service.example_opened(player, id, n)
	end

	function M.example_refused(player, id, n)
		if not M.exists(player) then return end
		service.example_refused(player, id, n)
	end

	function M.request(req)
		return service.request(req)
	end

	-- Window for parents ---------------------------------------------------------------------

	local function fmt(n)
		return string.format("%.3f", n)
	end

	local function esc(s)
		return core.formspec_escape(tostring(s or ""))
	end

	function M.window(player)
		local lang = player_lang(player)
		local has = M.exists(player)
		local base = link.base(player)
		local address = base and (base .. "mcp") or nil
		local pending = pending_display[player]
		if pending and not address then pending_display[player] = nil; pending = nil end
		local body = {}
		local function add(s) body[#body + 1] = s end
		local function tint(text) return core.colorize("#A8C8E8", text) end
		local y = 0.6
		local function label(text)
			add("label[0.6," .. fmt(y) .. ";" .. esc(text) .. "]")
			y = y + 0.4
		end
		local function gap(n) y = y + n end
		label(tint(T(lang, "Helper for parents"))); gap(0.05)
		label(T(lang, "A helper is an AI that can look at the bot's program, give hints and tasks, and offer examples."))
		label(T(lang, "It cannot run or change programs. It never sees player names or positions."))
		label(T(lang, "Everything the helper sees is sent to the company that runs the AI."))
		if address then
			gap(0.05)
			label(T(lang, "Press New key. It replaces the previous one."))
			label(T(lang, "In your AI app's Codebot connection, enter the address and the Bearer token."))
			label(T(lang, "Open the block editor and ask the AI, for example, 'Why does the bot not dig?'"))
			gap(0.05)
			label("Authorization: Bearer <token>")
			label(T(lang, "Ask your agent to add Codebot MCP. Enter the token locally, outside the chat."))
		end
		gap(0.1)
		label(tint(T(lang, has and "Helper: on" or "Helper: off")))
		gap(0.4)
		if pending and address then
			add("field[0.6," .. fmt(y) .. ";18.8,0.6;address;" .. esc(T(lang, "Address")) .. ";" .. esc(address) .. "]")
			y = y + 0.6
			local token_y = y + 0.55
			add("field[0.6," .. fmt(token_y) .. ";18.8,0.6;token;" .. esc(T(lang, "Bearer token")) .. ";" .. esc(pending) .. "]")
			y = token_y + 0.6 + 0.28
			label(T(lang, "Copy the token now: it is shown only once."))
		else
			label(T(lang, "Address") .. ": " .. (address or T(lang, "unavailable")))
			if not address then label(T(lang, "No server address is available on this network. Open /codebot helper on the computer that runs the game.")) end
		end
		gap(0.1)
		if address then add("button[0.6," .. fmt(y) .. ";4.2,0.65;new_key;" .. esc(T(lang, "New key")) .. "]") end
		if has then add("button[5.0," .. fmt(y) .. ";4.2,0.65;remove_key;" .. esc(T(lang, "Remove")) .. "]") end
		if address or has then y = y + 0.65 end
		if address then
			gap(0.45)
			label(tint(T(lang, "Connect an AI client. Choose one:")))
			label(T(lang, "In Bash or zsh, replace <address> with the address above. After the second line, paste the token and press Enter."))
			label("URL='<address>'")
			label("read -rs CODEBOT_TOKEN; export CODEBOT_TOKEN")
			label(tint("OpenCode"))
			label('opencode mcp add codebot --global --url "$URL" --header "Authorization=Bearer $CODEBOT_TOKEN"')
			label(tint("Claude Code"))
			label('claude mcp add --transport http codebot "$URL" --header "Authorization: Bearer $CODEBOT_TOKEN"')
			label(tint("Codex CLI"))
			label('codex mcp add codebot --url "$URL" --bearer-token-env-var CODEBOT_TOKEN')
			label(T(lang, "Codex needs the token in its environment on each launch."))
			label(T(lang, "ChatGPT desktop shares these settings on the same Codex host."))
			label(T(lang, "ChatGPT web cannot use this local address directly."))
			label(T(lang, "The CLI stores the connection settings; no manual editing of configuration files is needed."))
		end
		local height = math.max(13, y + 0.1)
		local parts = {"formspec_version[6]", "size[20," .. fmt(height) .. "]", "no_prepend[]", "style_type[label;textcolor=#E8ECF2]", "background9[0,0;20," .. fmt(height) .. ";codebot_bg.png;false;6,6]"}
		for _, s in ipairs(body) do parts[#parts + 1] = s end
		return table.concat(parts, "\n")
	end

	function M.command(player)
		if type(player) ~= "string" or player == "" then return false end
		local lang = player_lang(player)
		if not link.is_enabled() then
			return false, T(lang, "The direct connection is off. Turn it on with codebot_local_port in minetest.conf and secure.trusted_mods = codebot.")
		end
		if not core.get_player_by_name(player) or not link.is_near(player) then
			return false, T(lang, "You are too far away.")
		end
		pending_display[player] = nil
		core.show_formspec(player, "codebot:helper", M.window(player))
		return true
	end

	function M.handle(player, fields)
		local name = player:get_player_name()
		if type(name) ~= "string" or name == "" then return false end
		if type(fields) ~= "table" then return false end
		if fields.quit then
			pending_display[name] = nil
			core.close_formspec(name, "codebot:helper")
			return true
		elseif fields.new_key then
			if link.is_near(name) and link.base(name) then
				local key = M.new_key(name)
				if key then pending_display[name] = key end
			end
			core.show_formspec(name, "codebot:helper", M.window(name))
			return true
		elseif fields.remove_key then
			M.remove(name)
			core.show_formspec(name, "codebot:helper", M.window(name))
			return true
		end
		return false
	end

	core.register_on_player_receive_fields(function(player, formname, fields)
		if formname == "codebot:helper" then return M.handle(player, fields) end
		return false
	end)

	core.register_on_leaveplayer(function(player)
		local t = type(player)
		if player == nil or (t ~= "userdata" and t ~= "table") then return end
		local name = player:get_player_name()
		if type(name) == "string" and name ~= "" then pending_display[name] = nil end
		access_changed()
	end)

	load_helpers()

	return M
end
