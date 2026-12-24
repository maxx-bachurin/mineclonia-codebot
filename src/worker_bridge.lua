-- SPDX-License-Identifier: GPL-3.0-or-later
-- Game-side worker bridge: framed channel I/O, snapshot publishing, immediate
-- access-change updates and revocation when a snapshot cannot be sent (spec 7.13).
local M = {}

function M.new(opts)
	opts = type(opts) == "table" and opts or {}
	local server = opts.server
	local registry = opts.registry
	local runtime = opts.runtime
	local link = opts.link
	local helper = opts.helper
	local labels = opts.labels
	local blocks = opts.blocks
	local short = opts.short
	local json = opts.json
	local helper_service = opts.helper_service
	local worker_view = opts.worker_view
	local worker_protocol = opts.worker_protocol
	local worker_rules = opts.worker_rules
	local session = opts.session
	local port = opts.port or 18322
	-- Workers are selected only with sharing off; pairing and away entries stay part of
	-- the shared API/view contract so the same paths keep working if sharing is enabled later.
	local share = opts.share or "off"
	local safe_lang = type(opts.safe_lang) == "function" and opts.safe_lang or function() return "en" end
	local resolve_lang = type(opts.resolve_lang) == "function" and opts.resolve_lang or function() return "en" end
	local frame_max = opts.frame_max or 1048576
	local now = opts.now or function() return 0 end
	if type(session) ~= "string" or session == "" then error("worker_bridge.new needs a session", 2) end
	if type(server) ~= "table" then error("worker_bridge.new needs a server", 2) end

	local self = {}
	local seq = 0
	local last_fp = nil
	local last_sent = false
	local access_dirty = true
	local started = false
	local failed = false
	local last_tick = 0
	local recv_buf = ""
	local bot_cache = {}
	local catalogues = {}
	local publish
	local last_meta_encoded = nil
	local remote_unavailable = true
	local last_access = nil

	local function access_signature(meta)
		local sig = {links = {}, helpers = {}, away = {}, away_helpers = {}}
		for _, item in ipairs(meta.links or {}) do
			if type(item.digest) == "string" then
				sig.links[item.digest] = {bot = item.bot, helper = item.helper, expires = item.expires}
			end
		end
		for _, item in ipairs(meta.helpers or {}) do
			if type(item.digest) == "string" then
				local bots = {}
				for _, id in ipairs(item.bots or {}) do bots[tostring(id)] = true end
				sig.helpers[item.digest] = {bots = bots, expires = item.expires}
			end
		end
		for _, item in ipairs(meta.away or {}) do
			if type(item.digest) == "string" then sig.away[item.digest] = {expires = item.expires} end
		end
		for _, item in ipairs(meta.away_helpers or {}) do
			if type(item.digest) == "string" then sig.away_helpers[item.digest] = {expires = item.expires} end
		end
		return sig
	end

	local function expiry_shortened(old, new)
		local old_none = old == nil or old == false
		local new_none = new == nil or new == false
		if new_none then return false end
		if old_none then return true end
		if type(old) ~= "number" or type(new) ~= "number" then return new ~= old end
		return new < old
	end

	local function access_narrowed(old, new)
		for digest, item in pairs(old.links) do
			local next_item = new.links[digest]
			if not next_item then return true end
			if next_item.bot ~= item.bot then return true end
			if item.helper ~= nil and next_item.helper ~= item.helper then return true end
			if expiry_shortened(item.expires, next_item.expires) then return true end
		end
		for digest, item in pairs(old.helpers) do
			local next_item = new.helpers[digest]
			if not next_item then return true end
			for id in pairs(item.bots) do
				if not next_item.bots[id] then return true end
			end
			if expiry_shortened(item.expires, next_item.expires) then return true end
		end
		for digest, item in pairs(old.away) do
			local next_item = new.away[digest]
			if not next_item then return true end
			if expiry_shortened(item.expires, next_item.expires) then return true end
		end
		for digest, item in pairs(old.away_helpers) do
			local next_item = new.away_helpers[digest]
			if not next_item then return true end
			if expiry_shortened(item.expires, next_item.expires) then return true end
		end
		return false
	end

	local function fail_worker(reason)
		if failed then return end
		failed = true
		last_sent = false
		recv_buf = ""
		access_dirty = true
		remote_unavailable = true
		last_access = nil
		pcall(link.set_enabled, false)
		if type(server.stop) == "function" then pcall(server.stop) end
		local text = tostring(reason or "worker stopped")
		if #text > 300 then text = text:sub(1, 300) end
		pcall(core.log, "error", "codebot: automatic worker stopped: " .. text:gsub("%c", " "))
	end

	local function encode_frame(frame)
		local body = json.encode(frame)
		if type(body) ~= "string" then return nil end
		local n = #body
		if n + 4 > frame_max then return nil end
		return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256,
			math.floor(n / 256) % 256, n % 256) .. body
	end

	local function deliver(frame)
		local bytes = encode_frame(frame)
		if not bytes or type(server.send) ~= "function" then return false end
		local ok, result = pcall(server.send, bytes)
		return ok and result == true
	end

	local function deliver_urgent(frame)
		local bytes = encode_frame(frame)
		if not bytes or type(server.send_now) ~= "function" then return false end
		local ok, result = pcall(server.send_now, bytes)
		return ok and result == true
	end

	local game = worker_protocol.new({
		session = session,
		now = now,
		link_request = function(text)
			local result = link.request(text)
			if started then pcall(publish, false) end
			return result
		end,
		send = function(frame) return deliver(frame) end,
		worker_rules = worker_rules,
	})

	local function catalogue(lang)
		if catalogues[lang] == nil then
			catalogues[lang] = helper_service.block_catalogue(blocks, labels, lang)
		end
		return catalogues[lang]
	end

	local function bot_entry(rec)
		local cache = bot_cache[rec.id]
		local revision = registry.revision(rec.id)
		if not cache or cache.program ~= rec.program or cache.revision ~= revision then
			cache = {program = rec.program, revision = revision, short = short.to(rec.program)}
			bot_cache[rec.id] = cache
		end
		local state = runtime.status(rec.id)
		local entry = {
			id = rec.id,
			name = helper.public_bot_name(rec),
			program = cache.short,
			state = state,
		}
		if state == "error" and rec.vm and type(rec.vm.error) == "string" and rec.vm.error ~= "" then
			entry.error = rec.vm.error
		end
		return entry
	end

	local S_TEXT = core.get_translator("codebot")
	local message_cache = {}
	local MESSAGE_MAX = 300
	local ENGLISH_MESSAGES = {
		paused = "The world is paused. Resume the game and try again.",
		busy = "Wait a second before loading another code.",
		invalid = "Invalid value.",
		program_error = "Program error: @1",
	}
	local function valid_message(key, text)
		if type(text) ~= "string" or text == "" or #text > MESSAGE_MAX then return false end
		if key == "program_error" then
			local count, only = 0, nil
			for token in text:gmatch("@%d+") do count = count + 1; only = token end
			return count == 1 and only == "@1"
		end
		return text:find("@%d") == nil
	end
	local function translated(tag, text, ...)
		local ok, value = pcall(function(...)
			local markup
			if select("#", ...) > 0 then markup = S_TEXT(text, ...) else markup = S_TEXT(text) end
			return core.get_translated_string(tag, markup)
		end, ...)
		if ok then return value end
		return nil
	end
	local function messages_for(lang)
		local key = safe_lang(type(lang) == "string" and lang ~= "" and lang or "en")
		if message_cache[key] then return message_cache[key] end
		local tag = resolve_lang(key)
		local out = {
			paused = translated(tag, "The world is paused. Resume the game and try again."),
			busy = translated(tag, "Wait a second before loading another code."),
			invalid = translated(tag, "Invalid value."),
			program_error = translated(tag, "Program error: @1", "@1"),
		}
		for kind, fallback in pairs(ENGLISH_MESSAGES) do
			if not valid_message(kind, out[kind]) then out[kind] = fallback end
		end
		message_cache[key] = out
		return out
	end

	local function build_snapshot(try_seq, at, minimal)
		if minimal then
			return worker_view.build({
				session = session, seq = try_seq, tick_at = at,
				bots = {}, links = {}, helpers = {}, blocks = {}, unavailable = true,
			})
		end
		local helper_scopes = helper.pause_scopes() or {}
		local known_helper = {}
		for _, scope in ipairs(helper_scopes) do
			if type(scope.digest) == "string" then known_helper[scope.digest] = true end
		end
		local seen_bots, bot_list = {}, {}
		local function add_bot(id)
			if seen_bots[id] then return end
			seen_bots[id] = true
			local rec = registry.get(id)
			if rec and rec.deployed then bot_list[#bot_list + 1] = bot_entry(rec) end
		end
		for _, scope in ipairs(helper_scopes) do
			for _, id in ipairs(scope.bots or {}) do add_bot(id) end
		end
		local link_list = {}
		local away_out = {}
		for _, k in ipairs(link.pause_keys() or {}) do
			if k.away then
				local entry = {}
				if k.expires ~= nil then entry.expires = k.expires end
				away_out[k.digest] = entry
			else
				local rec = registry.get(k.bot)
				if rec and rec.deployed then
					add_bot(k.bot)
					local hdigest = helper.pause_digest_for(k.player)
					if not (hdigest and known_helper[hdigest]) then hdigest = nil end
					local name = helper.public_name(k.player, k.bot) or helper.public_bot_name(rec, k.player)
					local entry = {
						digest = k.digest, bot = k.bot, name = name,
						language = helper.player_language(k.player),
					}
					if hdigest then entry.helper = hdigest end
					local program_message = link.program_message(k.player, k.bot)
					if type(program_message) == "string" and program_message ~= "" then
						entry.message = program_message
					end
					if k.expires ~= nil then entry.expires = k.expires end
					link_list[#link_list + 1] = entry
				end
			end
		end
		local blocks_out, any_helper = {}, false
		for _, scope in ipairs(helper_scopes) do
			local lang = scope.language or "en"
			blocks_out[lang] = catalogue(lang)
			any_helper = true
		end
		if any_helper and blocks_out.en == nil then blocks_out.en = catalogue("en") end
		local messages_out = {en = messages_for("en")}
		for _, entry in ipairs(link_list) do
			local key = safe_lang(entry.language or "en")
			messages_out[key] = messages_for(key)
		end
		for _, scope in ipairs(helper_scopes) do
			local key = safe_lang(scope.language or "en")
			messages_out[key] = messages_for(key)
		end
		local away_helpers = {}
		for _, item in ipairs(helper.pause_away_scopes() or {}) do
			if type(item.digest) == "string" and type(item.expires) == "number" then
				away_helpers[item.digest] = {expires = item.expires}
			end
		end
		return worker_view.build({
			session = session, seq = try_seq, tick_at = at,
			bots = bot_list, links = link_list, helpers = helper_scopes, blocks = blocks_out,
			messages = messages_out, away = away_out, away_helpers = away_helpers,
		})
	end

	local function fingerprint(snapshot)
		return json.encode({
			bots = snapshot.bots, links = snapshot.links,
			helpers = snapshot.helpers, blocks = snapshot.blocks, messages = snapshot.messages,
			away = snapshot.away, away_helpers = snapshot.away_helpers,
			unavailable = snapshot.unavailable,
		})
	end

	local function snapshot_metadata()
		local scopes = helper.pause_scopes() or {}
		table.sort(scopes, function(a, b) return tostring(a.digest) < tostring(b.digest) end)
		local known_helper = {}
		for _, scope in ipairs(scopes) do
			if type(scope.digest) == "string" then known_helper[scope.digest] = true end
		end
		local seen_bots, bots_meta = {}, {}
		local function add_bot_meta(id)
			if seen_bots[id] then return end
			seen_bots[id] = true
			local rec = registry.get(id)
			if not rec or not rec.deployed then return end
			local state = runtime.status(id)
			local err = ""
			if state == "error" and rec.vm and type(rec.vm.error) == "string" then err = rec.vm.error end
			bots_meta[#bots_meta + 1] = {
				id = id, name = helper.public_bot_name(rec), revision = registry.revision(id),
				program = tostring(rec.program), state = state, error = err,
			}
		end
		for _, scope in ipairs(scopes) do
			for _, id in ipairs(scope.bots or {}) do add_bot_meta(id) end
		end
		local keys = link.pause_keys() or {}
		table.sort(keys, function(a, b) return tostring(a.digest) < tostring(b.digest) end)
		local links_meta, away_meta = {}, {}
		for _, k in ipairs(keys) do
			if k.away then
				away_meta[#away_meta + 1] = {digest = k.digest, expires = k.expires}
			else
				local rec = registry.get(k.bot)
				if rec and rec.deployed then
					add_bot_meta(k.bot)
					local hdigest = helper.pause_digest_for(k.player)
					if not (hdigest and known_helper[hdigest]) then hdigest = nil end
					local name = helper.public_name(k.player, k.bot) or helper.public_bot_name(rec, k.player)
					links_meta[#links_meta + 1] = {
						digest = k.digest, bot = k.bot, name = name,
						language = helper.player_language(k.player), helper = hdigest, expires = k.expires,
						message = link.program_message(k.player, k.bot),
					}
				end
			end
		end
		table.sort(bots_meta, function(a, b) return tostring(a.id) < tostring(b.id) end)
		local helpers_meta = {}
		for _, scope in ipairs(scopes) do
			helpers_meta[#helpers_meta + 1] = {
				digest = scope.digest, bots = scope.bots, names = scope.names,
				language = scope.language, last = scope.last, expires = scope.expires,
			}
		end
		local away_helpers = {}
		for _, item in ipairs(helper.pause_away_scopes() or {}) do
			if type(item.digest) == "string" then
				away_helpers[#away_helpers + 1] = {digest = item.digest, expires = item.expires}
			end
		end
		table.sort(away_helpers, function(a, b) return tostring(a.digest) < tostring(b.digest) end)
		return {bots = bots_meta, links = links_meta, away = away_meta, helpers = helpers_meta,
			away_helpers = away_helpers}
	end

	publish = function(force)
		if failed then return false end
		local at = now()
		local meta = snapshot_metadata()
		local meta_encoded = json.encode(meta)
		if not force and not access_dirty and last_sent and meta_encoded == last_meta_encoded then
			return true
		end
		local next_access = access_signature(meta)
		if last_access ~= nil and not remote_unavailable and access_narrowed(last_access, next_access) then
			-- Revoke a narrowed or replaced view with a tiny frame before a large replacement.
			local inv_seq = seq + 1
			local minimal = build_snapshot(inv_seq, at, true)
			if not minimal or not deliver_urgent({type = "snapshot", snapshot = minimal}) then
				fail_worker("cannot deliver an access revocation")
				return false
			end
			seq = inv_seq
			last_fp = fingerprint(minimal)
			last_sent = false
			remote_unavailable = true
			last_access = nil
		end
		local try_seq = seq + 1
		local snap = build_snapshot(try_seq, at, false)
		local fp = snap and fingerprint(snap) or nil
		if snap and not force and not access_dirty and last_sent and fp == last_fp then
			last_meta_encoded = meta_encoded
			return true
		end
		local full_bytes = snap and encode_frame({type = "snapshot", snapshot = snap}) or nil
		if full_bytes then
			if type(server.send) ~= "function" then
				fail_worker("cannot send an access update")
				return false
			end
			local ok_send, sent = pcall(server.send, full_bytes)
			if not ok_send or sent ~= true then
				fail_worker("cannot send an access update")
				return false
			end
			seq = try_seq
			last_fp = fp
			last_meta_encoded = meta_encoded
			last_sent = true
			access_dirty = false
			remote_unavailable = false
			last_access = next_access
			return true
		end
		last_sent = false
		if not remote_unavailable then
			local min_seq = seq + 1
			local minimal = build_snapshot(min_seq, at, true)
			local mfp = minimal and fingerprint(minimal) or nil
			if not minimal or mfp == last_fp then
				fail_worker("cannot send an access update")
				return false
			end
			if not deliver({type = "snapshot", snapshot = minimal}) then
				fail_worker("cannot send an access update")
				return false
			end
			seq = min_seq
			last_fp = mfp
			remote_unavailable = true
			last_access = nil
		end
		access_dirty = true
		return false
	end

	local function process_frames()
		while #recv_buf >= 4 do
			local b1, b2, b3, b4 = recv_buf:byte(1, 4)
			local len = b1 * 16777216 + b2 * 65536 + b3 * 256 + b4
			if len > frame_max - 4 then
				fail_worker("worker sent an oversized frame")
				return
			end
			if #recv_buf < 4 + len then break end
			local body = recv_buf:sub(5, 4 + len)
			recv_buf = recv_buf:sub(5 + len)
			local ok, parsed = pcall(core.parse_json, body, nil, true)
			if ok and type(parsed) == "table" then
				if parsed.type == "command" then
					game.receive(parsed)
				elseif parsed.type == "used" and type(parsed.digest) == "string" then
					helper.mark_used_digest(parsed.digest)
					link.mark_used_digest(parsed.digest)
				elseif parsed.type == "error" and (parsed.session == session or parsed.session == nil)
						and type(parsed.message) == "string" and parsed.message ~= "" then
					fail_worker(parsed.message)
					return
				end
			end
		end
	end

	function self:step()
		if failed then
			if type(server.reap) == "function" then pcall(server.reap) end
			return
		end
		if type(server.step) == "function" then
			local data = server.step()
			if type(data) == "string" and data ~= "" then
				if #recv_buf + #data > 2 * frame_max then
					fail_worker("worker frame buffer overflow")
					return
				end
				recv_buf = recv_buf .. data
				process_frames()
				if failed then return end
			end
		end
		if type(server.is_broken) == "function" then
			local ok_broken, is_broken = pcall(server.is_broken)
			if ok_broken and is_broken == true then
				fail_worker("worker channel failed")
				return
			end
		end
		local at = now()
		if not started then
			started = true
			last_tick = at
			local news_from, news_to = nil, nil
			if type(helper.reserve_news_range) == "function" then
				news_from, news_to = helper.reserve_news_range()
			end
			game.start(port, share, news_from, news_to)
			game.tick()
			publish(true)
			return
		end
		if at - last_tick >= 500000 then
			last_tick = at
			game.tick()
			publish(false)
		end
	end

	function self:access_changed()
		if failed then return end
		access_dirty = true
		if started then publish(false) end
	end

	function self:failed()
		return failed
	end

	function self:shutdown()
		if failed or not started then return end
		game.close()
		if type(server.step) == "function" then pcall(server.step) end
	end

	return self
end

return M
