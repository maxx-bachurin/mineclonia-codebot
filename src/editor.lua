-- SPDX-License-Identifier: GPL-3.0-or-later
return function(B, P, registry, runtime, item, compiler, form, skins, share, link, settings, httpd, qr)
	local M = {}
	local S = core.get_translator("codebot")

	local FORM = "codebot:editor"
	local sessions = {}
	local rate_limits = {}
	local web_load_times = {}
	local gen_counter = 0

	local targets = {}

	local function target_identity(tgt)
		local action = tgt.action
		if action == "input" then
			return "input|" .. tostring(tgt.type) .. "|shown=" .. tostring(tgt.current or "")
		end
		local key = action
		if tgt.type ~= nil then key = key .. "|" .. tostring(tgt.type) end
		return key
	end

	function targets.name_for(sess, tgt)
		local action = tgt.action
		local prefix = "s" .. tostring(sess.uid) .. "_"
		if action == "run" or action == "stop" or action == "close" then
			return prefix .. action
		elseif action == "tab" then
			return prefix .. "tab_" .. tostring(tgt.type)
		elseif action == "former" then
			tgt._pver = sess.pver
			return prefix .. "former_" .. tostring(sess.pver)
		end
		local key = target_identity(tgt)
		local id = sess.free_ids[key]
		if not id then
			sess.next_free_id = sess.next_free_id + 1
			id = sess.next_free_id
			sess.free_ids[key] = id
		end
		return prefix .. "f" .. tostring(id)
	end

	function targets.valid(sess, tgt)
		if tgt.action == "former" then return tgt._pver == sess.pver end
		return true
	end

	function targets.stored(rec, sess, tgt)
		if tgt.action == "input" then
			if tgt.type == "name" then return tostring(rec.name or "") end
			if tgt.type == "friend" then return tostring(sess.friend_input or "") end
		end
		return nil
	end

	function targets.focus_fields(tgt)
		local out = {action = tgt.action}
		if tgt.type ~= nil then out.type = tgt.type end
		return out
	end

	function targets.remember(sess, built_targets)
		for name, tgt in pairs(built_targets) do
			if sess.archive[name] == nil then
				sess.archive_order[#sess.archive_order + 1] = name
			end
			sess.archive[name] = tgt
		end
		while #sess.archive_order > 2048 do
			sess.archive[sess.archive_order[1]] = nil
			table.remove(sess.archive_order, 1)
		end
	end

	local function next_gen()
		gen_counter = gen_counter + 1
		return gen_counter
	end

	local function now()
		return core.get_us_time() / 1000000
	end

	local function player_like(player)
		local t = type(player)
		return player ~= nil and (t == "userdata" or t == "table")
	end

	local function player_lang(name)
		local info = core.get_player_information(name)
		if type(info) == "table" and type(info.lang_code) == "string"
				and info.lang_code ~= "" then
			return info.lang_code
		end
		return "en"
	end

	local function window_k(name)
		local info = core.get_player_window_information(name)
		if type(info) ~= "table" or type(info.size) ~= "table" then return 1 end
		local W = tonumber(info.size.x)
		local H = tonumber(info.size.y)
		local g = tonumber(info.real_gui_scaling) or 1
		if not W or not H or W <= 0 or H <= 0 or g <= 0 then return 1 end
		local u = math.min(math.max(0.06 * g * math.min(W, H), 53.3 * g), 0.045 * W, 0.9 * H / 13)
		if u <= 0 then return 1 end
		local k = 16 * g / (0.3 * u)
		if k < 0.6 then k = 0.6 elseif k > 2 then k = 2 end
		k = math.ceil(k * 100 - 1e-9) / 100
		if k < 0.6 then k = 0.6 elseif k > 2 then k = 2 end
		return k
	end

	local function distance(a, b)
		if type(a) ~= "table" or type(b) ~= "table" then return math.huge end
		local dx = (tonumber(a.x) or 0) - (tonumber(b.x) or 0)
		local dy = (tonumber(a.y) or 0) - (tonumber(b.y) or 0)
		local dz = (tonumber(a.z) or 0) - (tonumber(b.z) or 0)
		return math.sqrt(dx * dx + dy * dy + dz * dz)
	end

	local function within_reach(player, rec)
		local pos = player:get_pos()
		if type(pos) ~= "table" then return false end
		return distance(pos, rec.pos) <= 8
	end

	local function utf8_chars(s)
		local n = 0
		for i = 1, #s do
			local b = s:byte(i)
			if b < 0x80 or b >= 0xC0 then n = n + 1 end
		end
		return n
	end

	local function valid_agent_name(name)
		if type(name) ~= "string" or name == "" then return false end
		if #name > B.LIMITS.max_text or utf8_chars(name) > B.LIMITS.max_name then return false end
		return P.valid_utf8(name)
	end

	local function valid_friend_name(name)
		if type(name) ~= "string" or name == "" then return false end
		if #name > B.LIMITS.max_name or utf8_chars(name) > B.LIMITS.max_name then return false end
		for i = 1, #name do
			local b = name:byte(i)
			if b <= 0x20 or b == 0x7F then return false end
		end
		return P.valid_utf8(name)
	end

	local function runtime_signature(id)
		local rec = registry.get(id)
		if not rec then return "" end
		local status = runtime.status(id)
		local vm = rec.vm
		return tostring(status) .. "|" .. tostring(vm and vm.error or "")
	end

	local function error_message(vm)
		local msg = vm and vm.error or ""
		if type(msg) ~= "string" or msg == "" then msg = "unknown error" end
		return S("Program error: @1", S(msg))
	end

	local qr_textures = {}
	local qr_texture_order = {}
	local QR_CACHE_MAX = 32
	local QR_WHITE = "\255\255\255\255"
	local QR_BLACK = "\0\0\0\255"

	local function qr_texture(url)
		local cached = qr_textures[url]
		if cached then return cached end
		local rows = qr.encode(url)
		if not rows then return nil end
		local n = #rows
		local modules = n + 8
		local pixels = modules * 8
		local lines = {}
		local function add_module_row(modrow)
			local chunks = {}
			for mx = 0, modules - 1 do
				local dark = false
				if modrow and mx >= 4 and mx < 4 + n then dark = modrow[mx - 4 + 1] end
				chunks[#chunks + 1] = string.rep(dark and QR_BLACK or QR_WHITE, 8)
			end
			local line = table.concat(chunks)
			for _ = 1, 8 do lines[#lines + 1] = line end
		end
		for my = 0, modules - 1 do
			local modrow = nil
			if my >= 4 and my < 4 + n then modrow = rows[my - 4 + 1] end
			add_module_row(modrow)
		end
		local png = core.encode_png(pixels, pixels, table.concat(lines), 9)
		if type(png) ~= "string" then return nil end
		local texture = "[png:" .. core.encode_base64(png)
		if #qr_texture_order >= QR_CACHE_MAX then
			local old = table.remove(qr_texture_order, 1)
			qr_textures[old] = nil
		end
		qr_textures[url] = texture
		qr_texture_order[#qr_texture_order + 1] = url
		return texture
	end

	local function share_state(player_name, id, lang)
		local mode = settings.local_share
		if mode == "off" then return false, nil, {}, 0, "off", {} end
		local code = link.code(player_name, id)
		local addresses = link.addresses()
		local devices = link.devices(player_name)
		local sig = mode .. "|" .. tostring(code) .. "|" .. tostring(devices)
		for _, ip in ipairs(addresses) do sig = sig .. "|" .. ip end
		return true, code, addresses, devices, sig, link.links(player_name, id, lang or "en")
	end

	local function refresh_external(sess, rec)
		local rev = registry.revision(rec.id)
		if sess.rev == rev then return false end
		sess.rev = rev
		sess.pver = sess.pver + 1
		sess.message = S("The program was changed elsewhere.")
		return true
	end

	local function send_now(sess, rec)
		local status = runtime.status(rec.id)
		local running = status == "running" or status == "paused"
		local direct_key = link.key(sess.player_name, rec.id)
		local direct_base = link.base(sess.player_name) or ""
		local direct_hint = (not direct_key) and link.permission_missing()
			and link.on_this_computer(sess.player_name) or false
		local share_mode, share_code, share_addresses, share_devices, share_sig, share_links =
			share_state(sess.player_name, rec.id, sess.lang or "en")
		local qr_open = sess.qr_open == true and share_mode == true and #share_links > 0
		if sess.qr_open and not qr_open then sess.qr_open = false end
		local qr_item, qr_next = nil, nil
		if qr_open then
			local function is_tailscale(item)
				local ip = item.address:match("^([^:]+):") or item.address
				return httpd ~= nil and httpd.near(ip, "tailscale") == true
			end
			local chosen = 1
			if sess.qr_address then
				for i, item in ipairs(share_links) do
					if item.address == sess.qr_address then chosen = i; break end
				end
			end
			local item = share_links[chosen]
			sess.qr_address = item.address
			qr_item = {address = item.address, url = item.url,
				texture = qr_texture(item.url), tailscale = is_tailscale(item)}
			if #share_links == 2 then
				local other = share_links[chosen == 1 and 2 or 1]
				qr_next = {tailscale = is_tailscale(other)}
			end
		end
		if sess.tab == "inventory" and rec.owner == sess.player_name then registry.inventory(rec.id) end
		local fs, built_targets = form.build({
			rec = rec,
			sess = sess,
			player_name = sess.player_name,
			status = status,
			running = running,
			can_former = link.has_former(rec.id) and not running,
			direct_key = direct_key,
			direct_base = direct_base,
			direct_hint = direct_hint,
			share_mode = share_mode,
			share_code = share_code,
			share_addresses = share_addresses,
			share_devices = share_devices,
			share_links = share_links,
			qr_open = qr_open,
			qr_item = qr_item,
			qr_next = qr_next,
			lang = sess.lang or "en",
			k = window_k(sess.player_name),
			focus = sess.focus,
			name_for = function(tgt) return targets.name_for(sess, tgt) end,
		})
		sess.form = fs
		sess.targets = built_targets
		targets.remember(sess, built_targets)
		sess.last_send = now()
		sess.pending_send = false
		sess.last_status = status
		sess.last_runtime_sig = runtime_signature(rec.id)
		sess.share_sig = share_sig
		sess.share_devices = share_devices
		core.show_formspec(sess.player_name, FORM, fs)
	end

	local function apply_settings_input(sess, rec, tgt, raw)
		if #raw > B.LIMITS.max_text then
			sess.message = S("Value is too long.")
			if tgt.type == "friend" then sess.friend_input = nil end
			return false
		end
		if tgt.type == "name" then
			if not valid_agent_name(raw) then
				sess.message = S("Invalid name.")
				return false
			end
			rec.name = raw
			registry.touch(rec.id)
			sess.message = ""
			return true
		elseif tgt.type == "friend" then
			sess.friend_input = raw
			return true
		end
		return false
	end

	local function perform_action(sess, rec, player, tgt, input_failed)
		local action = tgt.action
		if action == "run" then
			if input_failed then return false end
			local code, msg = compiler.compile(rec.program)
			if not code then
				sess.message = S("Cannot run the program: @1", S(tostring(msg or "unknown error")))
				return true
			end
			local started, err = runtime.start(rec.id)
			if not started then
				sess.message = S("Cannot start: @1", S(tostring(err or "unknown error")))
				return true
			end
			sess.message = ""
			return true
		elseif action == "stop" then
			runtime.stop(rec.id)
			sess.message = ""
			return true
		elseif action == "close" then
			M.close(sess.player_name)
			return true
		elseif action == "skin" then
			if skins.set(rec.id, tgt.type) then
				sess.message = ""
				return true
			end
			sess.message = S("Unknown skin.")
			return true
		elseif action == "gravity" then
			if rec.owner ~= sess.player_name then return false end
			if tgt.type == "on" then rec.gravity = true
			elseif tgt.type == "off" then rec.gravity = false
			else return false end
			registry.touch(rec.id)
			if not input_failed then sess.message = "" end
			return true
		elseif action == "open_web" or action == "web_code" then
			return false
		elseif action == "show_qr" then
			if input_failed then return false end
			if #link.links(sess.player_name, rec.id, sess.lang or "en") == 0 then return false end
			sess.qr_open = true
			sess.qr_address = nil
			sess.message = ""
			return true
		elseif action == "hide_qr" then
			if input_failed then return false end
			sess.qr_open = false
			sess.qr_address = nil
			sess.message = ""
			return true
		elseif action == "next_qr" then
			if input_failed then return false end
			local links = link.links(sess.player_name, rec.id, sess.lang or "en")
			if #links ~= 2 then return false end
			local at = 1
			if sess.qr_address then
				for i, item in ipairs(links) do
					if item.address == sess.qr_address then at = i; break end
				end
			end
			local other = links[at == 1 and 2 or 1]
			sess.qr_address = other.address
			sess.message = ""
			return true
		elseif action == "forget_devices" then
			if input_failed then return false end
			link.forget(sess.player_name)
			sess.pver = sess.pver + 1
			sess.message = ""
			return true
		elseif action == "web_load" then
			if input_failed then return false end
			local pname = sess.player_name
			local tnow = now()
			local last = web_load_times[pname]
			if last and tnow - last < 1 then
				sess.message = S("Wait a second before loading another code.")
				sess.web_load_pending = nil
				return true
			end
			web_load_times[pname] = tnow
			if registry.revision(rec.id) ~= sess.rev then
				if refresh_external(sess, rec) then return "abort" end
			end
			local raw = sess.web_load_pending
			if raw == nil then raw = sess.web_paste or "" end
			sess.web_load_pending = nil
			local parsed, why = share.decode(raw)
			if not parsed then
				sess.message = S(why or "Cannot read this code.")
				return true
			end
			local count = link.load_program(rec, parsed)
			sess.pver = sess.pver + 1
			sess.rev = registry.revision(rec.id)
			sess.web_paste = ""
			sess.message = S("Loaded blocks: @1", count)
			return true
		elseif action == "former" then
			if input_failed then return false end
			if not link.has_former(rec.id) then return false end
			if registry.revision(rec.id) ~= sess.rev then
				if refresh_external(sess, rec) then return "abort" end
			end
			local count = link.exchange_former(rec)
			if not count then return false end
			sess.pver = sess.pver + 1
			sess.rev = registry.revision(rec.id)
			sess.message = S("Loaded blocks: @1", count)
			return true
		elseif action == "tab" then
			if tgt.type == "web" or tgt.type == "inventory" or tgt.type == "settings" then
				local refreshed = false
				if tgt.type == "web" and registry.revision(rec.id) ~= sess.rev then
					refreshed = refresh_external(sess, rec)
				end
				if sess.tab ~= tgt.type then sess.qr_open = false end
				sess.tab = tgt.type
				if not input_failed and not refreshed then sess.message = "" end
				return true
			end
		elseif action == "pickup" then
			if rec.owner ~= sess.player_name then
				sess.message = S("Only the owner can pick up the agent.")
				return true
			end
			local inv = player:get_inventory()
			local fits = false
			if inv then
				local size = inv:get_size("main")
				for i = 1, size do
					if inv:get_stack("main", i):is_empty() then fits = true; break end
				end
			end
			if not fits then
				sess.message = S("No room in your inventory.")
				return true
			end
			local stack = item.pack(rec.id)
			if not stack then
				sess.message = S("Cannot pick up the agent.")
				return true
			end
			inv:add_item("main", stack)
			M.close(sess.player_name)
			return true
		elseif action == "rename" then
			if input_failed then return false end
			sess.message = ""
			return true
		elseif action == "add_friend" then
			local fname = sess.friend_input or ""
			if not valid_friend_name(fname) or fname == rec.owner then
				sess.message = S("Invalid friend name.")
				return true
			end
			if type(rec.friends) ~= "table" then rec.friends = {} end
			for _, existing in ipairs(rec.friends) do
				if existing == fname then
					sess.message = S("Already a friend.")
					return true
				end
			end
			if #rec.friends >= 32 then
				sess.message = S("Friend list is full.")
				return true
			end
			rec.friends[#rec.friends + 1] = fname
			sess.friend_input = ""
			registry.touch(rec.id)
			sess.message = ""
			return true
		elseif action == "remove_friend" then
			if type(rec.friends) == "table" then
				for i, existing in ipairs(rec.friends) do
					if existing == tgt.type then
						table.remove(rec.friends, i)
						registry.touch(rec.id)
						sess.message = ""
						return true
					end
				end
			end
			return false
		end
		return false
	end

	local RUNNING_ACTIONS = {
		stop = true,
		close = true,
		tab = true,
		rename = true,
		add_friend = true,
		remove_friend = true,
		pickup = true,
		skin = true,
		gravity = true,
		open_web = true,
		web_code = true,
		show_qr = true,
		hide_qr = true,
		next_qr = true,
		forget_devices = true,
	}

	function M.open(player_name, id, tab)
		if type(player_name) ~= "string" or player_name == "" then
			return false, S("Invalid player.")
		end
		local player = core.get_player_by_name(player_name)
		if not player then return false, S("Player is not online.") end
		local rec = registry.get(id)
		if not rec then return false, S("Agent not found.") end
		if not rec.deployed then return false, S("This agent is packed.") end
		if not registry.can_access(id, player_name) then
			return false, S("This agent belongs to @1.", tostring(rec.owner))
		end
		if not within_reach(player, rec) then
			return false, S("You are too far away.")
		end
		if tab ~= "web" and tab ~= "inventory" and tab ~= "settings" then
			tab = "web"
		end
		local uid = next_gen()
		local sess = {
			player_name = player_name,
			id = id,
			tab = tab,
			message = "",
			targets = {},
			form = "",
			rev = registry.revision(id),
			uid = uid,
			pver = 1,
			free_ids = {},
			next_free_id = 0,
			archive = {},
			archive_order = {},
			friend_input = "",
			web_paste = "",
			scroll_pos = {friends_scroll = 0, skins_scroll = 0},
			scroll_max = {friends_scroll = 0, skins_scroll = 0},
			last_send = 0,
			last_runtime_sig = nil,
			last_status = nil,
			pending_send = false,
			qr_open = false,
			qr_address = nil,
			pairings = link.pairings(player_name, id),
			share_devices = 0,
			lang = player_lang(player_name),
			focus = nil,
		}
		local status = runtime.status(id)
		if status == "error" and rec.vm then
			sess.message = error_message(rec.vm)
		end
		sessions[player_name] = sess
		link.use(player_name, id)
		send_now(sess, rec)
		return true
	end

	function M.close(player_name)
		if type(player_name) ~= "string" then return false end
		if sessions[player_name] then
			sessions[player_name] = nil
			core.close_formspec(player_name, FORM)
			return true
		end
		return false
	end

	function M.session(player_name)
		if type(player_name) ~= "string" then return nil end
		return sessions[player_name]
	end

	function M.formspec(player_name)
		local sess = M.session(player_name)
		if not sess then return nil end
		return sess.form
	end

	function M.handle(player, formname, fields)
		if formname ~= FORM then return false end
		if type(fields) ~= "table" then return false end
		if not player_like(player) then return false end
		local pname = player:get_player_name()
		if type(pname) ~= "string" or pname == "" then return false end
		local sess = sessions[pname]
		if not sess then return false end
		local rec = registry.get(sess.id)
		if not rec or not rec.deployed or not registry.can_access(sess.id, pname)
				or not within_reach(player, rec) then
			M.close(pname)
			return false
		end
		local status = runtime.status(rec.id)
		local running = status == "running" or status == "paused"

		local function collect_events()
			local inputs, actions = {}, {}
			for name, tgt in pairs(sess.archive) do
				if fields[name] ~= nil and targets.valid(sess, tgt) then
					local ev = {name = name, target = tgt}
					if tgt.action == "input" or tgt.action == "web_paste" then
						inputs[#inputs + 1] = ev
					else
						actions[#actions + 1] = ev
					end
				end
			end
			table.sort(inputs, function(a, b) return a.name < b.name end)
			table.sort(actions, function(a, b) return a.name < b.name end)
			return inputs, actions
		end

		local function process_inputs(inputs)
			local changed, input_failed = false, false
			for _, ev in ipairs(inputs) do
				local tgt = ev.target
				if tgt.action == "web_paste" then
					local raw = fields[ev.name]
					if type(raw) == "string" then
						if #raw <= 16384 then
							sess.web_paste = raw
							sess.web_load_pending = nil
						else
							sess.web_paste = ""
							sess.web_load_pending = raw
						end
					else
						input_failed = true
						sess.message = S("Invalid value.")
					end
				elseif tgt.action == "input" then
					local shown = tostring(tgt.current or "")
					local stored = targets.stored(rec, sess, tgt)
					if stored ~= nil and stored == shown then
						local raw = fields[ev.name]
						if type(raw) ~= "string" then
							input_failed = true
							sess.message = S("Invalid value.")
						elseif raw ~= shown then
							local ok_change = apply_settings_input(sess, rec, tgt, raw)
							if ok_change then changed = true else input_failed = true end
						end
					end
				end
			end
			return changed, input_failed
		end

		if fields.quit then
			local inputs = collect_events()
			process_inputs(inputs)
			M.close(pname)
			return true
		end

		for _, scroll_name in ipairs({"friends_scroll", "skins_scroll"}) do
			local raw = fields[scroll_name]
			if type(raw) == "string" and raw:sub(1, 4) == "CHG:" then
				local n = tonumber(raw:sub(5))
				if n and n == n and n ~= math.huge and n ~= -math.huge then
					n = math.floor(n)
					local max = tonumber(sess.scroll_max[scroll_name]) or 0
					if n < 0 then n = 0 elseif n > max then n = max end
					sess.scroll_pos[scroll_name] = n
				end
				return true
			end
		end

		local tnow = now()
		local rl = rate_limits[pname]
		if not rl or tnow - rl.start >= 1 then
			rl = {start = tnow, count = 0}
			rate_limits[pname] = rl
		end
		if rl.count >= 20 then return false end
		rl.count = rl.count + 1

		local input_events, action_events = collect_events()

		local enter_paste = false
		if fields.key_enter or fields.key_enter_field then
			local key = fields.key_enter_field
			if type(key) == "string" then
				local tgt = sess.archive[key]
				if tgt then
					sess.focus = targets.focus_fields(tgt)
					if tgt.action == "web_paste" and targets.valid(sess, tgt) then
						enter_paste = true
					end
				end
			end
		else
			sess.focus = nil
		end

		local changed, input_failed = process_inputs(input_events)

		local has_load = false
		for _, ev in ipairs(action_events) do
			if ev.target.action == "web_load" then has_load = true; break end
		end
		for _, ev in ipairs(action_events) do
			local tgt = ev.target
			local allowed = not running or RUNNING_ACTIONS[tgt.action]
			if allowed and targets.valid(sess, tgt) then
				local result = perform_action(sess, rec, player, tgt, input_failed)
				if result == "abort" then
					changed = true
					break
				elseif result then
					changed = true
				end
				if not sessions[pname] then break end
			end
		end
		if sessions[pname] and enter_paste and not has_load and not running then
			local result = perform_action(sess, rec, player, {action = "web_load"}, input_failed)
			if result == "abort" or result then changed = true end
		end
		if sessions[pname] then sess.web_load_pending = nil end

		if sessions[pname] and (changed or input_failed) then
			send_now(sess, rec)
		end
		return true
	end

	function M.notify_link(player_name, id, message)
		local sess = sessions[player_name]
		local rec = registry.get(id)
		if sess and rec and sess.id == id then
			local rev = registry.revision(id)
			if sess.rev ~= rev then
				sess.rev = rev
				sess.pver = sess.pver + 1
				sess.web_paste = ""
			end
			sess.message = message or ""
			send_now(sess, rec)
			return true
		end
		if type(message) == "string" and message ~= "" then
			core.chat_send_player(player_name, message)
		end
		return false
	end

	function M._handle_global()
		link.cleanup()
		local tnow = now()
		for name, sess in pairs(sessions) do
			local player = core.get_player_by_name(name)
			local rec = registry.get(sess.id)
			if not player or not rec or not rec.deployed
					or not registry.can_access(sess.id, name) or not within_reach(player, rec) then
				M.close(name)
			else
				if registry.revision(rec.id) ~= sess.rev and sess.tab == "web" then
					refresh_external(sess, rec)
					sess.pending_send = true
				end
				local status = runtime.status(sess.id)
				local sig = runtime_signature(sess.id)
				if sig ~= sess.last_runtime_sig then
					local old_status = sess.last_status
					if status == "error" and rec.vm then
						sess.message = error_message(rec.vm)
					end
					if status ~= old_status then
						sess.pending_send = true
					end
					sess.last_runtime_sig = sig
					sess.last_status = status
				end
				if sess.tab == "web" then
					local _, _, _, share_devices, share_sig, share_links =
						share_state(name, sess.id, sess.lang or "en")
					if share_sig ~= sess.share_sig then
						sess.share_sig = share_sig
						sess.share_devices = share_devices
						sess.pending_send = true
					end
					local paired = link.pairings(name, sess.id)
					if paired ~= (sess.pairings or 0) then
						sess.pairings = paired
						sess.qr_open = false
						sess.pending_send = true
					end
					if sess.qr_open and #share_links == 0 then
						sess.qr_open = false
						sess.pending_send = true
					end
				end
				if sess.pending_send and tnow - (sess.last_send or 0) >= 1 then
					send_now(sess, rec)
				end
			end
		end
	end

	core.register_globalstep(function()
		M._handle_global()
	end)

	core.register_on_leaveplayer(function(player)
		if not player_like(player) then return end
		local name = player:get_player_name()
		if type(name) ~= "string" then return end
		M.close(name)
		rate_limits[name] = nil
		web_load_times[name] = nil
	end)

	return M
end
