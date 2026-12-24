-- SPDX-License-Identifier: GPL-3.0-or-later
-- Authorized, wire-safe snapshot for the in-game worker (spec 7.13).
-- Pure Lua; short-form validation comes from the injected short module.
return function(short)
	local M = {}

	M.VERSION = 1
	local STATES = {idle = true, running = true, paused = true, done = true, error = true}
	local TOP_KEYS = {
		version = true, session = true, seq = true, tick_at = true,
		bots = true, links = true, helpers = true, blocks = true,
		away = true, away_helpers = true, unavailable = true, messages = true,
	}
	local BOT_KEYS = {id = true, name = true, program = true, state = true, error = true}
	local LINK_KEYS = {bot = true, name = true, helper = true, language = true, message = true, expires = true}
	local HELPER_KEYS = {bots = true, names = true, last = true, language = true, expires = true}
	local BLOCK_KEYS = {type = true, hint = true, inputs = true, inside = true, gives = true}

	local function finite(n)
		return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
	end

	local function digest(s)
		return type(s) == "string" and #s == 40 and s:match("^[0-9a-f]+$") ~= nil
	end

	local function nonempty(s)
		return type(s) == "string" and s ~= ""
	end

	local function copy_array_strings(value)
		if type(value) ~= "table" then return nil end
		local out, n = {}, #value
		for k in pairs(value) do
			if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then return nil end
		end
		for i = 1, n do
			if type(value[i]) ~= "string" then return nil end
			out[i] = value[i]
		end
		return out
	end

	local function copy_inputs(value)
		if type(value) ~= "table" then return nil end
		local out = {}
		for k, v in pairs(value) do
			if type(k) ~= "string" or type(v) ~= "string" then return nil end
			out[k] = v
		end
		return out
	end

	local function copy_block(entry)
		if type(entry) ~= "table" then return nil, "block entry" end
		if not nonempty(entry.type) or type(entry.hint) ~= "string" then return nil, "block entry" end
		local out = {type = entry.type, hint = entry.hint}
		if entry.inputs ~= nil then
			local inputs = copy_inputs(entry.inputs)
			if not inputs then return nil, "block inputs" end
			out.inputs = inputs
		end
		if entry.inside ~= nil then
			local inside = copy_array_strings(entry.inside)
			if not inside then return nil, "block inside" end
			out.inside = inside
		end
		if entry.gives ~= nil then
			if type(entry.gives) ~= "string" then return nil, "block gives" end
			out.gives = entry.gives
		end
		return out
	end

	local function copy_blocks(blocks)
		if type(blocks) ~= "table" then return nil, "blocks" end
		local out = {}
		for lang, list in pairs(blocks) do
			if not nonempty(lang) or #lang > 32 or type(list) ~= "table" then return nil, "block catalogue" end
			local n = #list
			for k in pairs(list) do
				if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then return nil, "block catalogue list" end
			end
			local entries = {}
			for i = 1, n do
				local entry, err = copy_block(list[i])
				if not entry then return nil, err end
				entries[i] = entry
			end
			out[lang] = entries
		end
		return out
	end

	local MESSAGE_KEYS = {paused = true, busy = true, invalid = true, program_error = true}
	local MESSAGE_FIELDS = {"paused", "busy", "invalid", "program_error"}
	local MESSAGE_MAX = 300
	local function safe_language_tag(tag)
		if type(tag) ~= "string" or tag == "" or #tag > 32 then return false end
		local base = tag:match("^[A-Za-z]+")
		if not base or #base < 2 or #base > 3 then return false end
		local rest = tag:sub(#base + 1)
		while rest ~= "" do
			local sub = rest:match("^[-_]([A-Za-z0-9]+)")
			if not sub or #sub < 1 or #sub > 8 then return false end
			rest = rest:sub(#sub + 2)
		end
		return true
	end
	local function copy_messages(value)
		if type(value) ~= "table" then return nil, "messages" end
		local out = {}
		for lang, map in pairs(value) do
			if not safe_language_tag(lang) or type(map) ~= "table" then return nil, "message language" end
			for k in pairs(map) do if not MESSAGE_KEYS[k] then return nil, "message kind" end end
			local copy = {}
			for _, key in ipairs(MESSAGE_FIELDS) do
				local text = map[key]
				if type(text) ~= "string" or #text == 0 or #text > MESSAGE_MAX then return nil, "message text" end
				if key == "program_error" then
					local count, only = 0, nil
					for token in text:gmatch("@%d+") do count = count + 1; only = token end
					if count ~= 1 or only ~= "@1" then return nil, "program error placeholder" end
				elseif text:find("@%d") then
					return nil, "message placeholder"
				end
				copy[key] = text
			end
			out[lang] = copy
		end
		return out
	end

	local function canonical_program(program)
		if type(program) ~= "table" then return nil end
		local parsed = short.from(program)
		if not parsed then return nil end
		local canonical = short.to(parsed)
		if type(canonical) ~= "table" then return nil end
		return canonical
	end

	function M.build(input)
		if type(input) ~= "table" then return nil, "input must be a table" end
		if not nonempty(input.session) then return nil, "session" end
		if type(input.seq) ~= "number" or input.seq < 0 or input.seq % 1 ~= 0 then return nil, "seq" end
		if not finite(input.tick_at) or input.tick_at < 0 then return nil, "tick_at" end
		if type(input.bots) ~= "table" then return nil, "bots" end
		if type(input.links) ~= "table" then return nil, "links" end
		if type(input.helpers) ~= "table" then return nil, "helpers" end

		local bots = {}
		local count_bots = #input.bots
		for k in pairs(input.bots) do
			if type(k) ~= "number" or k < 1 or k > count_bots or k % 1 ~= 0 then return nil, "bots list" end
		end
		for i = 1, count_bots do
			local rec = input.bots[i]
			if type(rec) ~= "table" then return nil, "bot" end
			local id = rec.id
			if not nonempty(id) then return nil, "bot id" end
			if bots[id] then return nil, "duplicate bot" end
			local name = rec.name
			if type(name) ~= "string" or name == "" then return nil, "bot name" end
			local program = canonical_program(rec.program)
			if not program then return nil, "bot program" end
			if not STATES[rec.state] then return nil, "bot state" end
			local bot = {id = id, name = name, program = program, state = rec.state}
			if rec.error ~= nil then
				if type(rec.error) ~= "string" then return nil, "bot error" end
				if rec.error ~= "" then bot.error = rec.error end
			end
			bots[id] = bot
		end

		local helpers = {}
		local count_helpers = #input.helpers
		for k in pairs(input.helpers) do
			if type(k) ~= "number" or k < 1 or k > count_helpers or k % 1 ~= 0 then return nil, "helpers list" end
		end
		for i = 1, count_helpers do
			local rec = input.helpers[i]
			if type(rec) ~= "table" then return nil, "helper" end
			local dg = rec.digest
			if not digest(dg) then return nil, "helper digest" end
			if helpers[dg] then return nil, "duplicate helper digest" end
			if type(rec.bots) ~= "table" then return nil, "helper bots" end
			local ids = copy_array_strings(rec.bots)
			if not ids then return nil, "helper bots" end
			local seen = {}
			for _, id in ipairs(ids) do
				if not bots[id] then return nil, "helper bot" end
				if seen[id] then return nil, "duplicate helper bot" end
				seen[id] = true
			end
			local out = {bots = ids}
			if rec.names ~= nil then
				if type(rec.names) ~= "table" then return nil, "helper names" end
				local names = {}
				local any = false
				for id, display in pairs(rec.names) do
					if type(id) ~= "string" or type(display) ~= "string" then return nil, "helper names" end
					if seen[id] then names[id] = display; any = true end
				end
				if any then out.names = names end
			end
			if rec.last ~= nil then
				if type(rec.last) ~= "string" or not seen[rec.last] then return nil, "helper last" end
				out.last = rec.last
			end
			if rec.language ~= nil then
				if not nonempty(rec.language) then return nil, "helper language" end
				out.language = rec.language
			else
				out.language = "en"
			end
			if rec.expires ~= nil then
				if not finite(rec.expires) then return nil, "helper expires" end
				out.expires = rec.expires
			end
			helpers[dg] = out
		end

		local links = {}
		local count_links = #input.links
		for k in pairs(input.links) do
			if type(k) ~= "number" or k < 1 or k > count_links or k % 1 ~= 0 then return nil, "links list" end
		end
		for i = 1, count_links do
			local rec = input.links[i]
			if type(rec) ~= "table" then return nil, "link" end
			local dg = rec.digest
			if not digest(dg) then return nil, "link digest" end
			if links[dg] then return nil, "duplicate link digest" end
			if type(rec.bot) ~= "string" or not bots[rec.bot] then return nil, "link bot" end
			local helper = nil
			if rec.helper ~= nil then
				if not digest(rec.helper) or not helpers[rec.helper] then return nil, "link helper" end
				helper = rec.helper
			end
			local name = rec.name
			if name == nil then name = bots[rec.bot].name end
			if type(name) ~= "string" or name == "" then return nil, "link name" end
			local language = rec.language
			if language == nil then
				if helper then language = helpers[helper].language else language = "en" end
			end
			if not nonempty(language) then return nil, "link language" end
			local out = {bot = rec.bot, name = name, language = language}
			if helper then out.helper = helper end
			if rec.message ~= nil then
				if type(rec.message) ~= "string" then return nil, "link message" end
				if rec.message ~= "" then out.message = rec.message end
			end
			if rec.expires ~= nil then
				if not finite(rec.expires) then return nil, "link expires" end
				out.expires = rec.expires
			end
			links[dg] = out
		end

		local away = {}
		if input.away ~= nil then
			if type(input.away) ~= "table" then return nil, "away" end
			for dg, rec in pairs(input.away) do
				if not digest(dg) then return nil, "away digest" end
				if links[dg] then return nil, "away link collision" end
				if type(rec) ~= "table" then return nil, "away entry" end
				for k in pairs(rec) do
					if k ~= "expires" then return nil, "unknown away field" end
				end
				if rec.expires == nil or not finite(rec.expires) then return nil, "away expires" end
				away[dg] = {expires = rec.expires}
			end
		end
		local away_helpers = {}
		if input.away_helpers ~= nil then
			if type(input.away_helpers) ~= "table" then return nil, "away_helpers" end
			for dg, rec in pairs(input.away_helpers) do
				if not digest(dg) then return nil, "away helper digest" end
				if helpers[dg] then return nil, "away helper collision" end
				if type(rec) ~= "table" then return nil, "away helper entry" end
				for k in pairs(rec) do
					if k ~= "expires" then return nil, "unknown away helper field" end
				end
				if rec.expires == nil or not finite(rec.expires) then return nil, "away helper expires" end
				away_helpers[dg] = {expires = rec.expires}
			end
		end
		local unavailable = nil
		if input.unavailable ~= nil then
			if input.unavailable ~= true then return nil, "unavailable" end
			if next(bots) or next(links) or next(helpers) or next(away) or next(away_helpers) then
				return nil, "unavailable with access"
			end
			unavailable = true
		end

		local blocks, berr = copy_blocks(input.blocks)
		if not blocks then return nil, berr end
		local messages = nil
		if input.messages ~= nil then
			local merr
			messages, merr = copy_messages(input.messages)
			if not messages then return nil, merr end
		end

		local out = {
			version = M.VERSION,
			session = input.session,
			seq = input.seq,
			tick_at = input.tick_at,
			bots = bots,
			links = links,
			helpers = helpers,
			blocks = blocks,
		}
		if messages then out.messages = messages end
		if next(away) then out.away = away end
		if next(away_helpers) then out.away_helpers = away_helpers end
		if unavailable then out.unavailable = true end
		return out
	end

	local function only_keys(t, allowed)
		for k in pairs(t) do
			if not allowed[k] then return false end
		end
		return true
	end

	local function validate_blocks(blocks)
		if type(blocks) ~= "table" then return nil, "blocks" end
		for lang, list in pairs(blocks) do
			if not nonempty(lang) or #lang > 32 or type(list) ~= "table" then return nil, "block catalogue" end
			local n = #list
			for k in pairs(list) do
				if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then return nil, "block catalogue list" end
			end
			for i = 1, n do
				local entry = list[i]
				if type(entry) ~= "table" or not only_keys(entry, BLOCK_KEYS) then return nil, "block entry" end
				if not nonempty(entry.type) or type(entry.hint) ~= "string" then return nil, "block entry" end
				if entry.inputs ~= nil and not copy_inputs(entry.inputs) then return nil, "block inputs" end
				if entry.inside ~= nil and not copy_array_strings(entry.inside) then return nil, "block inside" end
				if entry.gives ~= nil and type(entry.gives) ~= "string" then return nil, "block gives" end
			end
		end
		return true
	end

	function M.validate(snapshot)
		if type(snapshot) ~= "table" then return nil, "snapshot" end
		if not only_keys(snapshot, TOP_KEYS) then return nil, "unknown snapshot field" end
		if snapshot.version ~= M.VERSION then return nil, "version" end
		if not nonempty(snapshot.session) then return nil, "session" end
		if type(snapshot.seq) ~= "number" or snapshot.seq < 0 or snapshot.seq % 1 ~= 0 then return nil, "seq" end
		if not finite(snapshot.tick_at) or snapshot.tick_at < 0 then return nil, "tick_at" end
		if type(snapshot.bots) ~= "table" or type(snapshot.links) ~= "table"
				or type(snapshot.helpers) ~= "table" or type(snapshot.blocks) ~= "table" then
			return nil, "sections"
		end

		local bots = snapshot.bots
		for id, rec in pairs(bots) do
			if not nonempty(id) or type(rec) ~= "table" then return nil, "bot" end
			if not only_keys(rec, BOT_KEYS) then return nil, "unknown bot field" end
			if rec.id ~= id or not nonempty(rec.name) then return nil, "bot" end
			if not canonical_program(rec.program) then return nil, "bot program" end
			if not STATES[rec.state] then return nil, "bot state" end
			if rec.error ~= nil and type(rec.error) ~= "string" then return nil, "bot error" end
		end

		local helpers = snapshot.helpers
		for dg, rec in pairs(helpers) do
			if not digest(dg) or type(rec) ~= "table" then return nil, "helper" end
			if not only_keys(rec, HELPER_KEYS) then return nil, "unknown helper field" end
			local ids = copy_array_strings(rec.bots)
			if not ids then return nil, "helper bots" end
			local seen = {}
			for _, id in ipairs(ids) do
				if not bots[id] or seen[id] then return nil, "helper bot" end
				seen[id] = true
			end
			if rec.names ~= nil then
				if type(rec.names) ~= "table" then return nil, "helper names" end
				for id, display in pairs(rec.names) do
					if type(id) ~= "string" or not seen[id] or type(display) ~= "string" then return nil, "helper names" end
				end
			end
			if rec.last ~= nil and (type(rec.last) ~= "string" or not seen[rec.last]) then return nil, "helper last" end
			if rec.language ~= nil and not nonempty(rec.language) then return nil, "helper language" end
			if rec.expires ~= nil and not finite(rec.expires) then return nil, "helper expires" end
		end

		local links = snapshot.links
		for dg, rec in pairs(links) do
			if not digest(dg) or type(rec) ~= "table" then return nil, "link" end
			if not only_keys(rec, LINK_KEYS) then return nil, "unknown link field" end
			if type(rec.bot) ~= "string" or not bots[rec.bot] then return nil, "link bot" end
			if rec.name ~= nil and not nonempty(rec.name) then return nil, "link name" end
			if rec.helper ~= nil and (not digest(rec.helper) or not helpers[rec.helper]) then return nil, "link helper" end
			if rec.language ~= nil and not nonempty(rec.language) then return nil, "link language" end
			if rec.message ~= nil and type(rec.message) ~= "string" then return nil, "link message" end
			if rec.expires ~= nil and not finite(rec.expires) then return nil, "link expires" end
		end

		local away = snapshot.away
		if away ~= nil then
			if type(away) ~= "table" then return nil, "away" end
			for dg, rec in pairs(away) do
				if not digest(dg) then return nil, "away digest" end
				if links[dg] then return nil, "away link collision" end
				if type(rec) ~= "table" or not only_keys(rec, {expires = true}) then return nil, "away entry" end
				if not finite(rec.expires) then return nil, "away expires" end
			end
		end
		local away_helpers = snapshot.away_helpers
		if away_helpers ~= nil then
			if type(away_helpers) ~= "table" then return nil, "away_helpers" end
			for dg, rec in pairs(away_helpers) do
				if not digest(dg) then return nil, "away helper digest" end
				if helpers[dg] then return nil, "away helper collision" end
				if type(rec) ~= "table" or not only_keys(rec, {expires = true}) then return nil, "away helper entry" end
				if not finite(rec.expires) then return nil, "away helper expires" end
			end
		end
		if snapshot.unavailable ~= nil then
			if snapshot.unavailable ~= true then return nil, "unavailable" end
			if next(bots) or next(links) or next(helpers) or (away and next(away)) or (away_helpers and next(away_helpers)) then
				return nil, "unavailable with access"
			end
		end

		local ok, err = validate_blocks(snapshot.blocks)
		if not ok then return nil, err end
		if snapshot.messages ~= nil then
			local msgs, merr = copy_messages(snapshot.messages)
			if not msgs then return nil, merr end
		end
		return true
	end

	return M
end
