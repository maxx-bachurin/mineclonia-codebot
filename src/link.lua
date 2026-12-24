-- SPDX-License-Identifier: GPL-3.0-or-later
-- Keys, messages from the page, and the one shared place that replaces a program (spec 7.6, 7.7).
return function(registry, runtime, share, notify, httpd, settings)
	local M = {}
	local S = core.get_translator("codebot")
	local MAX_TEXT = 262144
	local MAX_PER_KEY = 5
	local MAX_UNKNOWN = 20
	local CODE_SECONDS = 600
	local MAX_DEVICES = 8
	local DEVICE_DAYS = 60
	local DEVICES_KEY = "devices"
	local REQUEST_FALLBACK = '{"ok":false,"message":"internal error"}'

	local enabled = false
	local permission_missing = false
	local keys = {}        -- keys[player][agent_id] = key (session links)
	local key_info = {}    -- key_info[key] = {player, id}
	local rate_limits = {} -- fixed windows: key or "__unknown__" -> {start, count}
	local former_programs = {}

	local codes = {}       -- codes[player][agent_id] = six digit code
	local code_info = {}   -- code_info[code] = {player, id, created}
	local wrong_times = {}
	local pairing_paused_until = 0

	local devices = {}     -- devices[sha1(key)] = {player, id, day}
	local pairing_counts = {} -- pairing_counts[player][agent_id] = devices paired since start
	local helper_hooks = nil
	local on_access_change = nil
	local last_used = {}
	local addresses_fn = nil
	local addresses_cache = { at = nil, home = nil, tail = nil }

	local function now()
		return core.get_us_time() / 1000000
	end

	local function today()
		return math.floor(os.time() / 86400)
	end

	local function access_changed()
		if type(on_access_change) == "function" then pcall(on_access_change) end
	end

	function M.set_on_access_change(fn)
		on_access_change = type(fn) == "function" and fn or nil
	end

	local function sharing_on()
		local mode = settings.local_share
		return mode == "network" or mode == "tailscale"
	end

	local function player_lang(name)
		local info = core.get_player_information(name)
		if type(info) == "table" and type(info.lang_code) == "string"
				and info.lang_code ~= "" then
			return share.resolve_lang(info.lang_code)
		end
		return "en"
	end

	local function L(lang, key, ...)
		local n = select("#", ...)
		local markup
		if n > 0 then markup = S(key, ...) else markup = S(key) end
		return core.get_translated_string(lang or "en", markup)
	end

	local function on_this_computer(player_name)
		if type(player_name) ~= "string" or player_name == "" then return false end
		local player = core.get_player_by_name(player_name)
		if not player then return false end
		if core.is_singleplayer() then return true end
		local ip = core.get_player_ip(player_name)
		if type(ip) ~= "string" then return false end
		ip = ip:lower()
		return ip == "127.0.0.1" or ip == "::1" or ip == "::ffff:127.0.0.1"
	end

	local function player_ip_v4(player_name)
		local ip = core.get_player_ip(player_name)
		if type(ip) ~= "string" then return nil end
		ip = ip:lower()
		if ip:sub(1, 7) == "::ffff:" then ip = ip:sub(8) end
		return ip
	end

	local function address_allowed(player_name)
		if on_this_computer(player_name) then return true end
		if type(player_name) ~= "string" or player_name == "" then return false end
		if not core.get_player_by_name(player_name) then return false end
		local ip = player_ip_v4(player_name)
		return ip ~= nil and httpd.near(ip, settings.local_share)
	end

	local function random_key()
		local ok, raw = pcall(function()
			return SecureRandom(16):next_bytes(16)
		end)
		if not ok or type(raw) ~= "string" or #raw < 16 then return nil end
		local parts = {}
		for i = 1, 16 do
			parts[i] = string.format("%02x", raw:byte(i))
		end
		return table.concat(parts)
	end

	local function random_code()
		local ok, raw = pcall(function()
			return SecureRandom(4):next_bytes(4)
		end)
		if not ok or type(raw) ~= "string" or #raw < 4 then return nil end
		local n = ((raw:byte(1) * 256 + raw:byte(2)) * 256 + raw:byte(3)) * 256 + raw:byte(4)
		return string.format("%06d", n % 1000000)
	end

	local function drop_code(code)
		local info = code_info[code]
		code_info[code] = nil
		if info then
			local p = codes[info.player]
			if p and p[info.id] == code then p[info.id] = nil end
		end
	end

	local function drop_codes_player(player_name)
		local p = codes[player_name]
		if not p then return end
		for id, code in pairs(p) do
			code_info[code] = nil
			p[id] = nil
		end
		codes[player_name] = nil
	end

	local function drop_all_codes()
		codes = {}
		code_info = {}
	end

	local function drop_key(key)
		local info = key_info[key]
		key_info[key] = nil
		rate_limits[key] = nil
		if info then
			local pkeys = keys[info.player]
			if pkeys and pkeys[info.id] == key then pkeys[info.id] = nil end
		end
	end

	local function drop_link_keys(player_name)
		local pkeys = keys[player_name]
		if not pkeys then return end
		local list = {}
		for id, key in pairs(pkeys) do list[#list + 1] = key end
		for _, key in ipairs(list) do drop_key(key) end
		keys[player_name] = nil
	end

	local function drop_player(player_name)
		drop_link_keys(player_name)
		drop_codes_player(player_name)
	end

	local function save_devices()
		local out = {}
		local any = false
		for hash, d in pairs(devices) do
			out[hash] = { player = d.player, id = d.id, day = d.day }
			any = true
		end
		if any then
			registry.storage:set_string(DEVICES_KEY, core.write_json(out))
		else
			registry.storage:set_string(DEVICES_KEY, "")
		end
	end

	local function prune_devices()
		local d = today()
		local changed = false
		for hash, dev in pairs(devices) do
			if d - dev.day >= DEVICE_DAYS then
				devices[hash] = nil
				changed = true
			end
		end
		if changed then
			save_devices()
			access_changed()
		end
	end

	local function load_devices()
		devices = {}
		local raw = registry.storage:get_string(DEVICES_KEY)
		if type(raw) ~= "string" or raw == "" then return end
		local parsed = core.parse_json(raw, nil, true)
		local good = type(parsed) == "table"
		if good then
			for hash, dev in pairs(parsed) do
				if type(hash) ~= "string" or #hash ~= 40 or not hash:match("^%x+$")
						or type(dev) ~= "table" or type(dev.player) ~= "string"
						or type(dev.id) ~= "string" or type(dev.day) ~= "number" then
					good = false
					break
				end
			end
		end
		if not good then
			devices = {}
			core.log("warning", "codebot: ignored unreadable devices")
			return
		end
		for hash, dev in pairs(parsed) do
			devices[hash] = { player = dev.player, id = dev.id, day = math.floor(dev.day) }
		end
		prune_devices()
	end

	local function count_list(list)
		local n = 0
		if type(list) ~= "table" then return 0 end
		for _, node in ipairs(list) do
			if type(node) == "table" then
				n = n + 1
				n = n + count_list(node.body)
				n = n + count_list(node.else_body)
			end
		end
		return n
	end

	local function count_program(program)
		if type(program) ~= "table" then return 0 end
		return count_list(program.body)
	end

	function M.load_program(rec, program)
		former_programs[rec.id] = rec.program
		rec.program = program
		runtime.stop(rec.id)
		registry.touch(rec.id, true)
		return count_program(program)
	end

	function M.exchange_former(rec)
		local former = former_programs[rec.id]
		if not former then return nil end
		local old = rec.program
		rec.program = former
		former_programs[rec.id] = old
		runtime.stop(rec.id)
		registry.touch(rec.id, true)
		return count_program(rec.program)
	end

	local function log_error(message)
		core.log("error", "codebot: link " .. tostring(message))
	end

	local function helper_on(player_name)
		return helper_hooks ~= nil
			and type(helper_hooks.has) == "function"
			and helper_hooks.has(player_name) == true
	end

	local function json_response(t, player_name)
		if sharing_on() then t.pair = true end
		if player_name ~= nil and helper_on(player_name) then t.helper = true end
		return core.write_json(t)
	end

	local function busy_response(lang, rec, player_name)
		local t = {ok = false, error = "busy", message = L(lang, "Wait a second before loading another code.")}
		if rec then
			t.name = rec.name
			t.state = runtime.status(rec.id)
			t.blocks = count_program(rec.program)
		end
		return json_response(t, player_name)
	end

	local function key_response(player_name)
		return json_response({ok = false, error = "key"}, player_name)
	end

	local function away_response(player_name)
		return json_response({ok = false, error = "away"}, player_name)
	end

	local function take_rate(bucket, limit)
		local t = now()
		local entry = rate_limits[bucket]
		if not entry or t < entry.start or t - entry.start >= 1 then
			entry = {start = t, count = 0}
			rate_limits[bucket] = entry
		end
		if entry.count >= limit then return false end
		entry.count = entry.count + 1
		return true
	end

	local function unknown_response()
		if not take_rate("__unknown__", MAX_UNKNOWN) then
			return json_response({ok = false, error = "busy", message = L("en", "Wait a second before loading another code.")})
		end
		return key_response()
	end

	local function wrong_code_response()
		local t = now()
		local keep = {}
		for _, ts in ipairs(wrong_times) do
			if t - ts < 60 then keep[#keep + 1] = ts end
		end
		wrong_times = keep
		wrong_times[#wrong_times + 1] = t
		if #wrong_times >= 5 then
			wrong_times = {}
			pairing_paused_until = t + 60
			drop_all_codes()
		end
		return json_response({ok = false, error = "code", message = L("en", "Wrong code.")})
	end

	local function pair_busy_response()
		return json_response({ok = false, error = "busy", message = L("en", "Too many wrong codes. Try again in a minute.")})
	end

	local function count_devices_for(player_name)
		local n = 0
		for _, dev in pairs(devices) do
			if dev.player == player_name then n = n + 1 end
		end
		return n
	end

	local function handle_pair(parsed)
		local t = now()
		if t < pairing_paused_until then return pair_busy_response() end
		prune_devices()
		local keep = {}
		for _, ts in ipairs(wrong_times) do
			if t - ts < 60 then keep[#keep + 1] = ts end
		end
		wrong_times = keep
		local raw = parsed.code
		if type(raw) ~= "string" then return wrong_code_response() end
		local code = raw:gsub("%s", "")
		if #code ~= 6 or not code:match("^%d+$") then return wrong_code_response() end
		local info = code_info[code]
		if not info then return wrong_code_response() end
		if t - info.created >= CODE_SECONDS then
			drop_code(code)
			return wrong_code_response()
		end
		local pname, id = info.player, info.id
		drop_code(code)
		local player = core.get_player_by_name(pname)
		if not player then return away_response() end
		local rec = registry.get(id)
		if not rec then return key_response() end
		if not rec.deployed then return away_response() end
		if not registry.can_access(id, pname) then return key_response() end
		local key, hash = nil, nil
		for _ = 1, 16 do
			local k = random_key()
			if k and not key_info[k] then
				local h = core.sha1(k)
				if not devices[h] then key, hash = k, h; break end
			end
		end
		if not key then return busy_response("en", rec) end
		devices[hash] = {player = pname, id = id, day = today()}
		local list = {}
		for h, dev in pairs(devices) do
			if dev.player == pname and h ~= hash then list[#list + 1] = {h = h, day = dev.day} end
		end
		local need = #list + 1 - MAX_DEVICES
		if need > 0 then
			table.sort(list, function(a, b)
				if a.day ~= b.day then return a.day < b.day end
				return a.h < b.h
			end)
			for i = 1, need do devices[list[i].h] = nil end
		end
		save_devices()
		local counts = pairing_counts[pname]
		if not counts then counts = {}; pairing_counts[pname] = counts end
		counts[id] = (counts[id] or 0) + 1
		access_changed()
		return json_response({
			ok = true, t = key, name = rec.name, state = runtime.status(id),
			blocks = count_program(rec.program),
		})
	end

	local function error_message(lang, vm)
		local msg = vm and vm.error or ""
		if type(msg) ~= "string" or msg == "" then msg = "unknown error" end
		return L(lang, "Program error: @1", S(tostring(msg)))
	end

	function M.set_helper(hooks)
		helper_hooks = type(hooks) == "table" and hooks or nil
	end

	local function news_for(player_name, id, seen)
		if not helper_on(player_name) then return nil end
		local news = helper_hooks.news
		if type(news) ~= "function" then return nil end
		local ok, value = pcall(news, player_name, id, seen)
		if ok and type(value) == "table" then return value end
		return nil
	end

	function M.program_message(player_name, id)
		local rec = registry.get(id)
		if not rec or not rec.vm or runtime.status(id) ~= "error" then return nil end
		return error_message(player_lang(player_name), rec.vm)
	end

	function M.use(player_name, id)
		if type(player_name) == "string" and type(id) == "string" then
			last_used[player_name] = id
		end
	end

	function M.last_used(player_name)
		if type(player_name) ~= "string" then return nil end
		return last_used[player_name]
	end

	function M.is_near(player_name)
		return enabled and address_allowed(player_name)
	end

	function M.is_enabled()
		return enabled
	end

	function M.set_enabled(value)
		enabled = value == true
	end

	function M.set_permission_missing(value)
		permission_missing = value == true
	end

	function M.permission_missing()
		return permission_missing
	end

	function M.on_this_computer(player_name)
		return on_this_computer(player_name)
	end

	function M.has_former(id)
		return former_programs[id] ~= nil
	end

	function M.cleanup()
		for id in pairs(former_programs) do
			if not registry.get(id) then former_programs[id] = nil end
		end
		local dead = {}
		for key, info in pairs(key_info) do
			if not registry.get(info.id) then dead[#dead + 1] = key end
		end
		for _, key in ipairs(dead) do drop_key(key) end
		if #dead > 0 then access_changed() end
	end

	local function raw_addresses()
		if not addresses_fn then return nil, nil end
		local t = now()
		if addresses_cache.at == nil or t - addresses_cache.at >= 10 then
			local ok, home, tail = pcall(addresses_fn)
			addresses_cache.at = t
			if ok then
				if type(home) ~= "string" then home = nil end
				if type(tail) ~= "string" then tail = nil end
				addresses_cache.home, addresses_cache.tail = home, tail
			else
				addresses_cache.home, addresses_cache.tail = nil, nil
			end
		end
		return addresses_cache.home, addresses_cache.tail
	end

	local function own_tailscale(home, tail)
		if type(tail) ~= "string" or tail == home then return nil end
		if not httpd.near(tail, "tailscale") or httpd.near(tail, "off") then return nil end
		return tail
	end

	function M.set_addresses(fn)
		if type(fn) == "function" then addresses_fn = fn else addresses_fn = nil end
		addresses_cache.at = nil
		addresses_cache.home = nil
		addresses_cache.tail = nil
	end

	function M.addresses()
		local mode = settings.local_share
		if mode ~= "network" and mode ~= "tailscale" then return {} end
		local home, tail = raw_addresses()
		local tail_own = own_tailscale(home, tail)
		local out, seen = {}, {}
		local function add(ip)
			if type(ip) ~= "string" or ip:sub(1, 4) == "127." then return end
			if not httpd.near(ip, mode) or seen[ip] then return end
			seen[ip] = true
			out[#out + 1] = ip
		end
		if mode == "network" then add(home) end
		add(tail_own)
		return out
	end

	function M.accepts(peer, own)
		local mode = settings.local_share
		if mode ~= "tailscale" then return httpd.near(peer, mode) end
		if httpd.near(peer, "off") then return true end
		if type(own) ~= "string" or not httpd.near(peer, "tailscale") then return false end
		local home, tail = raw_addresses()
		local tail_own = own_tailscale(home, tail)
		return tail_own ~= nil and own == tail_own
	end

	function M.base(player_name)
		if not enabled then return nil end
		if type(player_name) ~= "string" or player_name == "" then return nil end
		local port = tostring(settings.local_port or 18322)
		if on_this_computer(player_name) then
			return "http://127.0.0.1:" .. port .. "/"
		end
		if not core.get_player_by_name(player_name) then return nil end
		local ip = player_ip_v4(player_name)
		if not ip or not sharing_on() or not httpd.near(ip, settings.local_share) then return nil end
		local own = M.addresses()
		if #own == 0 then return nil end
		local player_tail = httpd.near(ip, "tailscale")
		for _, own_ip in ipairs(own) do
			if httpd.near(own_ip, "tailscale") == player_tail then
				return "http://" .. own_ip .. ":" .. port .. "/"
			end
		end
		return nil
	end

	function M.key(player_name, id)
		if not enabled then return nil end
		if type(player_name) ~= "string" or player_name == "" then return nil end
		if type(id) ~= "string" or id == "" then return nil end
		local rec = registry.get(id)
		if not rec then return nil end
		if not registry.can_access(id, player_name) then return nil end
		if not address_allowed(player_name) then return nil end
		local pkeys = keys[player_name]
		if not pkeys then pkeys = {}; keys[player_name] = pkeys end
		local existing = pkeys[id]
		if existing then return existing end
		for _ = 1, 8 do
			local key = random_key()
			if key and not key_info[key] then
				pkeys[id] = key
				key_info[key] = {player = player_name, id = id}
				access_changed()
				return key
			end
		end
		return nil
	end

	function M.code(player_name, id)
		if not sharing_on() then return nil end
		if M.key(player_name, id) == nil then return nil end
		local t = now()
		local p = codes[player_name]
		local existing = p and p[id]
		if existing then
			local info = code_info[existing]
			if info and info.player == player_name and info.id == id
					and t - info.created < CODE_SECONDS then
				return existing
			end
			drop_code(existing)
		end
		if not p then p = {}; codes[player_name] = p end
		for _ = 1, 32 do
			local code = random_code()
			if code and not code_info[code] then
				code_info[code] = {player = player_name, id = id, created = t}
				p[id] = code
				return code
			end
		end
		return nil
	end

	function M.links(player_name, id, lang)
		if not sharing_on() then return {} end
		local addresses = M.addresses()
		if #addresses == 0 then return {} end
		local code = M.code(player_name, id)
		if not code then return {} end
		local l = share.safe_lang(lang)
		local port = tostring(settings.local_port or 18322)
		local out = {}
		for _, ip in ipairs(addresses) do
			local address = ip .. ":" .. port
			out[#out + 1] = {address = address, url = "http://" .. address .. "/#c=" .. code .. "&l=" .. l}
		end
		return out
	end

	function M.pairings(player_name, id)
		if type(player_name) ~= "string" or type(id) ~= "string" then return 0 end
		local counts = pairing_counts[player_name]
		return counts and counts[id] or 0
	end

	function M.devices(player_name)
		prune_devices()
		if type(player_name) ~= "string" then return 0 end
		return count_devices_for(player_name)
	end

	function M.forget(player_name)
		if type(player_name) ~= "string" then return end
		drop_link_keys(player_name)
		drop_codes_player(player_name)
		local changed = false
		for hash, dev in pairs(devices) do
			if dev.player == player_name then
				devices[hash] = nil
				changed = true
			end
		end
		if changed then save_devices() end
		access_changed()
	end

	function M.pause_keys()
		local out = {}
		for key, info in pairs(key_info) do
			local rec = registry.get(info.id)
			if rec and rec.deployed and registry.can_access(info.id, info.player)
					and core.get_player_by_name(info.player) and address_allowed(info.player) then
				out[#out + 1] = {digest = core.sha1(key), player = info.player, bot = info.id}
			end
		end
		prune_devices()
		if sharing_on() then
			for hash, dev in pairs(devices) do
				local rec = registry.get(dev.id)
				if rec and registry.can_access(dev.id, dev.player) then
					local expires = (dev.day + DEVICE_DAYS) * 86400
					if not rec.deployed or core.get_player_by_name(dev.player) == nil then
						out[#out + 1] = {digest = hash, away = true, expires = expires}
					elseif address_allowed(dev.player) then
						out[#out + 1] = {
							digest = hash, player = dev.player, bot = dev.id, expires = expires,
						}
					end
				end
			end
		end
		return out
	end

	function M.mark_used_digest(digest)
		if type(digest) ~= "string" then return false end
		prune_devices()
		local dev = devices[digest]
		if not dev then return false end
		local d = today()
		if dev.day ~= d then
			dev.day = d
			save_devices()
			access_changed()
		end
		return true
	end

	function M.reload()
		codes = {}
		code_info = {}
		wrong_times = {}
		pairing_paused_until = 0
		rate_limits = {}
		load_devices()
	end

	local function load_from_page(rec, pname, program)
		local count = M.load_program(rec, program)
		-- Sending cancels the page's pending draft. Retire the previous one
		-- only after decoding and loading the replacement succeeded.
		if helper_hooks and type(helper_hooks.draft) == "function" then
			pcall(helper_hooks.draft, pname, rec.id, nil)
		end
		return count
	end

	local function handle_action(rec, pname, id, lang, parsed)
		local action = parsed["do"]
		local state = runtime.status(id)
		local base_error = ""
		if state == "error" and rec.vm then base_error = error_message(lang, rec.vm) end

		local function respond(ok, message, extra)
			local t = {
				ok = ok == true,
				message = type(message) == "string" and message or "",
				name = rec.name,
				state = runtime.status(id),
				blocks = count_program(rec.program),
			}
			if extra then
				for k, v in pairs(extra) do t[k] = v end
			end
			return json_response(t, pname)
		end
		local function seen(message)
			if notify then pcall(notify, pname, id, message or "") end
		end

		if action == "hello" then
			local news = news_for(pname, id, parsed.seen)
			return respond(true, base_error, news and {news = news} or nil)
		elseif action == "get" then
			local code = share.encode(rec.program)
			local extra = {code = code}
			local news = news_for(pname, id, parsed.seen)
			if news then extra.news = news end
			return respond(true, base_error, extra)
		elseif action == "draft" then
			if helper_hooks and type(helper_hooks.draft) == "function" then
				pcall(helper_hooks.draft, pname, id, parsed.code)
			end
			return respond(true, "")
		elseif action == "task_done" or action == "example_opened" or action == "example_refused" then
			if helper_hooks and type(helper_hooks[action]) == "function" then
				pcall(helper_hooks[action], pname, id, parsed.n)
			end
			return respond(true, "")
		elseif action == "stop" then
			runtime.stop(id)
			local message = L(lang, "Stopped.")
			seen(message)
			return respond(true, message)
		elseif action == "load" then
			local code = parsed.code
			if type(code) ~= "string" then
				local message = L(lang, "Cannot read this code.")
				seen(message)
				return respond(false, message)
			end
			local program, why = share.decode(code)
			if not program then
				local message = L(lang, why or "Cannot read this code.")
				seen(message)
				return respond(false, message)
			end
			local count = load_from_page(rec, pname, program)
			local message = L(lang, "Loaded blocks: @1", count)
			seen(message)
			return respond(true, message)
		elseif action == "run" then
			if parsed.code ~= nil then
				local code = parsed.code
				if type(code) ~= "string" then
					local message = L(lang, "Cannot read this code.")
					seen(message)
					return respond(false, message)
				end
				local program, why = share.decode(code)
				if not program then
					local message = L(lang, why or "Cannot read this code.")
					seen(message)
					return respond(false, message)
				end
				local count = load_from_page(rec, pname, program)
				local message = L(lang, "Loaded blocks: @1", count)
				local started, err = runtime.start(id)
				if not started then
					message = L(lang, "Cannot start: @1", S(tostring(err or "unknown error")))
					seen(message)
					return respond(false, message)
				end
				seen(message)
				return respond(true, message)
			else
				local started, err = runtime.start(id)
				if not started then
					local message = L(lang, "Cannot start: @1", S(tostring(err or "unknown error")))
					seen(message)
					return respond(false, message)
				end
				seen("")
				return respond(true, "")
			end
		else
			local message = L(lang, "Invalid value.")
			seen(message)
			return respond(false, message)
		end
	end

	local function handle_request(text)
		if type(text) ~= "string" or #text > MAX_TEXT then return unknown_response() end
		local ok_parse, parsed = pcall(core.parse_json, text, nil, true)
		if not ok_parse or type(parsed) ~= "table" then return unknown_response() end
		local action = parsed["do"]
		if action == "pair" then
			if not take_rate("__unknown__", MAX_UNKNOWN) then return pair_busy_response() end
			if not sharing_on() then return key_response() end
			return handle_pair(parsed)
		end
		local key = parsed.t
		if type(key) ~= "string" or key == "" then return unknown_response() end
		local info = key_info[key]
		if info then
			local pname, id = info.player, info.id
			local lang = player_lang(pname)
			local rec = registry.get(id)
			if not rec then
				drop_key(key)
				return key_response(pname)
			end
			if not address_allowed(pname) or not rec.deployed or not registry.can_access(id, pname) then
				return key_response(pname)
			end
			if not take_rate(key, MAX_PER_KEY) then
				return busy_response(lang, rec, pname)
			end
			M.use(pname, id)
			return handle_action(rec, pname, id, lang, parsed)
		end
		local hash = core.sha1(key)
		local dev = devices[hash]
		if not dev then return unknown_response() end
		if not sharing_on() then return unknown_response() end
		local tday = today()
		if tday - dev.day >= DEVICE_DAYS then
			devices[hash] = nil
			save_devices()
			return key_response()
		end
		local pname, id = dev.player, dev.id
		local rec = registry.get(id)
		if not rec then return key_response(pname) end
		local player = core.get_player_by_name(pname)
		if not player then return away_response(pname) end
		if not rec.deployed then return away_response(pname) end
		if not registry.can_access(id, pname) or not address_allowed(pname) then return key_response(pname) end
		local lang = player_lang(pname)
		if not take_rate("device:" .. hash, MAX_PER_KEY) then
			return busy_response(lang, rec, pname)
		end
		if dev.day ~= tday then
			dev.day = tday
			save_devices()
		end
		M.use(pname, id)
		return handle_action(rec, pname, id, lang, parsed)
	end

	function M.request(text)
		local ok, result = pcall(handle_request, text)
		if not ok or type(result) ~= "string" then
			log_error("request failed: " .. tostring(result))
			if sharing_on() then
				return '{"ok":false,"message":"internal error","pair":true}'
			end
			return REQUEST_FALLBACK
		end
		return result
	end

	core.register_on_leaveplayer(function(player)
		local t = type(player)
		if player == nil or (t ~= "userdata" and t ~= "table") then return end
		local name = player:get_player_name()
		if type(name) == "string" and name ~= "" then
			drop_player(name)
			access_changed()
		end
	end)

	load_devices()

	return M
end
