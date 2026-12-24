-- SPDX-License-Identifier: GPL-3.0-or-later
return function(skins, share, settings)
	local M = {}
	local S = core.get_translator("codebot")
	local esc = core.formspec_escape

	local FRIEND_STEP = 0.48
	local FRIEND_H = 0.4
	local FRIEND_BASE = 0.05
	local FRIEND_CLIP_H = 6.85
	local FRIEND_FACTOR = 0.1
	local SKIN_STEP = 0.46
	local SKIN_H = 0.4
	local SKIN_BASE = 0.05
	local SKIN_CLIP_H = 5.6
	local SKIN_FACTOR = 0.1

	local function fmt(n)
		return string.format("%.3f", n)
	end

	local WIDTH = {}
	for w, list in pairs({
		[0.07] = "'ijl",
		[0.08] = " !,./:;I[\\]ft|",
		[0.10] = "()-`r{}",
		[0.12] = "\"*",
		[0.15] = "^Jcksvxyz",
		[0.18] = "+<=>FTZ~",
		[0.20] = "&ABEKPSVXY",
		[0.22] = "CDHNRUw",
		[0.23] = "GOQ",
		[0.25] = "Mm",
		[0.28] = "%W",
		[0.30] = "@",
	}) do
		for c in list:gmatch(".") do WIDTH[c] = w end
	end
	local WIDE_CYRILLIC = {}
	for c in ("жмфшщыюЖМФШЩЫЮ"):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		WIDE_CYRILLIC[c] = true
	end

	local function char_iter(s)
		return s:gmatch("[%z\1-\127\194-\244][\128-\191]*")
	end

	local function char_width(ch)
		local w = WIDTH[ch]
		if w then return w end
		if #ch > 1 then
			if WIDE_CYRILLIC[ch] then return 0.25 end
			return 0.17
		end
		return 0.17
	end

	local function width(text, k)
		local total = 0
		for ch in char_iter(tostring(text or "")) do
			total = total + char_width(ch)
		end
		return total * (k or 1)
	end

	local function fit_text(s, max_width, k)
		s = tostring(s or "")
		if width(s, k) <= max_width + 1e-9 then return s end
		local ellipsis = "…"
		local target = max_width - width(ellipsis, k)
		if target < 0 then target = 0 end
		local out, total = {}, 0
		for ch in char_iter(s) do
			local w = char_width(ch) * k
			if total + w > target + 1e-9 then break end
			out[#out + 1] = ch
			total = total + w
		end
		if #out == 0 then return ellipsis end
		return table.concat(out) .. ellipsis
	end

	local function button_text(s, w, k)
		return fit_text(s, math.max(0.02, w - 0.12), k)
	end

	function M.build(ctx)
		local rec = ctx.rec
		local sess = ctx.sess
		local raw_lang = ctx.lang or "en"
		local lang = share.resolve_lang(raw_lang)
		local k = ctx.k or 1
		local parts = {}
		local targets = {}
		local running = ctx.running
		local status = ctx.status or "idle"

		local function T(s, ...)
			local n = select("#", ...)
			local markup
			if n == 0 then
				markup = S(s)
			else
				markup = S(s, ...)
			end
			return core.get_translated_string(lang, markup)
		end

		local function R(s)
			return core.get_translated_string(lang, tostring(s or ""))
		end

		local function state_text(state)
			if state == "running" then return T("Running") end
			if state == "paused" then return T("Paused") end
			if state == "done" then return T("Done") end
			if state == "error" then return T("Error") end
			return T("Idle")
		end

		local function add(s)
			parts[#parts + 1] = s
		end

		local function add_label(x, y, text)
			add("label[" .. fmt(x) .. "," .. fmt(y) .. ";" .. esc(tostring(text or "")) .. "]")
		end

		local function add_box(x, y, w, h, color)
			add("box[" .. fmt(x) .. "," .. fmt(y) .. ";" .. fmt(w) .. "," .. fmt(h) .. ";" .. color .. "]")
		end

		local function add_image(x, y, w, h, tex, middle)
			local s = "image[" .. fmt(x) .. "," .. fmt(y) .. ";" .. fmt(w) .. "," .. fmt(h) .. ";" .. esc(tostring(tex or ""))
			if middle then s = s .. ";" .. middle end
			add(s .. "]")
		end

		local function add_style(name, bg, textcolor)
			add("style[" .. name .. ";border=false;bgimg=codebot_block.png;"
				.. "bgimg_pressed=codebot_block_pressed.png;bgimg_middle=3,3;"
				.. "bgcolor=" .. bg .. ";textcolor=" .. (textcolor or "#FFFFFF") .. "]")
		end

		local function add_button_target(target, x, y, w, h, label, bg, textcolor, elem_type, url)
			local name = ctx.name_for(target)
			targets[name] = target
			add_style(name, bg or "#3B4354", textcolor or "#FFFFFF")
			local text = button_text(tostring(label or ""), w, k)
			local item = (elem_type or "button") .. "[" .. fmt(x) .. "," .. fmt(y) .. ";" .. fmt(w) .. "," .. fmt(h)
				.. ";" .. name .. ";" .. esc(text)
			if elem_type == "button_url" then item = item .. ";" .. esc(tostring(url or "")) end
			add(item .. "]")
			return name
		end

		local function add_button(x, y, w, h, action, label, extra, bg, textcolor)
			local target = {action = action}
			for key, v in pairs(extra or {}) do target[key] = v end
			return add_button_target(target, x, y, w, h, label, bg, textcolor)
		end

		local function add_field(x, y, w, h, action, label, current, extra)
			local target = {action = action, current = current}
			for key, v in pairs(extra or {}) do target[key] = v end
			local name = ctx.name_for(target)
			targets[name] = target
			add("field[" .. fmt(x) .. "," .. fmt(y) .. ";" .. fmt(w) .. "," .. fmt(h)
				.. ";" .. name .. ";" .. esc(label or "") .. ";" .. esc(current or "") .. "]")
			add("field_close_on_enter[" .. name .. ";false]")
			return name
		end

		add("formspec_version[6]")
		add("size[20,13]")
		add("no_prepend[]")
		add("style_type[label;textcolor=#E8ECF2]")
		add("style_type[field;textcolor=#FFFFFF]")
		add("background9[0,0;20,13;codebot_bg.png;false;6,6]")

		-- Header and tabs.
		add_label(0.4, 0.32, fit_text(T("Agent: @1", tostring(rec.name)), 4.7, k))
		add_label(5.3, 0.32, fit_text(T("State: @1", state_text(status)), 9.8, k))
		if running then
			add_button(15.4, 0.2, 2.0, 0.55, "stop", T("Stop"), nil, "#C83737")
		else
			add_button(15.4, 0.2, 2.0, 0.55, "run", T("Run"), nil, "#3E8E41")
		end
		add_button_target({action = "close"}, 17.5, 0.2, 2.1, 0.55, T("Close"), "#3B4354", "#FFFFFF", "button_exit")
		local message = R(sess.message):gsub("[\r\n]", " ")
		add_label(0.4, 0.92, fit_text(message, 19.2, k))
		local tabs = {
			{name = "web", label = T("Blocks")},
			{name = "inventory", label = T("Inventory")},
			{name = "settings", label = T("Settings")},
		}
		local tab_x = {0.4, 3.65, 6.9}
		for i, tab in ipairs(tabs) do
			local active = sess.tab == tab.name
			add_button(tab_x[i], 1.45, 3.1, 0.48, "tab", tab.label,
				{type = tab.name}, active and "#4C97FF" or "#394151")
			if active then
				add_image(tab_x[i] - 0.03, 1.42, 3.16, 0.54, "codebot_frame_white.png", "3,3")
			end
		end

		if sess.tab == "web" then
			add("background9[0.3,2.15;19.4,10.55;codebot_panel.png;false;4,4]")
			local qr_item = ctx.qr_item
			local qr_open = ctx.qr_open == true and type(qr_item) == "table"
			if qr_open then
				local size = 8
				local pic_y = 2.3
				local px = (20 - size) / 2
				if qr_item.texture then add_image(px, pic_y, size, size, qr_item.texture) end
				local name = qr_item.tailscale and T("Tailscale") or T("Home network")
				local shown = fit_text(name, size, k)
				local nx = px + (size - width(shown, k)) / 2
				if nx < 0.4 then nx = 0.4 end
				add_label(nx, pic_y + size + 0.35, shown)
				if type(ctx.qr_next) == "table" then
					local other = ctx.qr_next.tailscale and T("Tailscale") or T("Home network")
					add_button(14.4, 2.5, 4.5, 0.7, "next_qr", other, nil, "#4A5365")
				end
			else
				-- Step 1: open the page and copy the present program.
				add_label(0.7, 2.4, fit_text(T("1. Open the block editor"), 18.2, k))
				local code = share.encode(rec.program)
				local url = settings.editor_url or ""
				local key = ctx.direct_key
				local base = ctx.direct_base or ""
				if base == "" then base = url end
				local link = nil
				local hint_y = 3.78
				if base ~= "" then
					link = share.link(base, code, raw_lang, rec.name, key)
					add_button_target({action = "open_web"}, 0.7, 2.8, 6.0, 0.72,
						T("Open page"), "#4C97FF", "#FFFFFF", "button_url", link or base)
					if not link then
						add_label(0.7, 3.65, fit_text(T("The program is too long for a link; copy the code below."), 18.2, k))
						hint_y = 4.03
					end
				else
					add_label(0.7, 3.0, fit_text(T("Open mods/codebot/web/index.html in a browser."), 18.2, k))
					hint_y = 3.64
				end
				add_label(0.7, hint_y, fit_text(T("In chat, /codebot helper connects an AI over MCP."), 18.2, k))
				if link then
					add_label(0.7, 4.42, fit_text(T("The page opens with the present program. Its code, for copying by hand:"), 18.2, k))
				else
					add_label(0.7, 4.42, fit_text(T("To change the present program, copy this code and press \"Load from the game\" on the page:"), 18.2, k))
				end
				add_field(0.7, 4.82, 18.2, 1.05, "web_code", "", code or "", {})
				add_box(0.7, 6.3, 18.2, 0.04, "#4C97FF")
				-- Step 2: build the program on the page.
				if key then
					add_label(0.7, 6.85, fit_text(T("2. Build the program there and press \"Send and run\"."), 18.2, k))
				else
					add_label(0.7, 6.85, fit_text(T("2. Build the program there and press \"Copy for the game\"."), 18.2, k))
				end
				add_box(0.7, 7.55, 18.2, 0.04, "#C8693B")
				-- Step 3: paste the new code and load it; with a key this is the way out when the page cannot send.
				local step3
				if key then
					step3 = T("If the page cannot send: paste the code here and press \"Load\".")
				else
					step3 = T("3. Paste the code here and press \"Load\".")
				end
				add_label(0.7, 8.1, fit_text(step3, 18.2, k))
				if running then
					add_label(0.7, 8.75, fit_text(T("Read-only while running"), 18.2, k))
				else
					add_label(0.7, 8.6, fit_text(T("Paste with Ctrl+V, or Cmd+V on a Mac."), 18.2, k))
					add_field(0.7, 9.15, 13.4, 1.05, "web_paste", "", sess.web_paste or "", {})
					add_button(14.4, 9.15, 4.5, 1.05, "web_load", T("Load"), nil, "#3E8E41")
					if ctx.can_former then
						add_button(0.7, 10.3, 18.2, 0.68, "former", T("Former program"), nil, "#4A5365")
					end
				end
			end
			local share_mode = ctx.share_mode == true
			if share_mode then
				local addrs = ctx.share_addresses or {}
				local share_code = ctx.share_code
				if #addrs > 0 and type(share_code) == "string" then
					local shown = {}
					local port = tostring(settings.local_port or 18322)
					for i, ip in ipairs(addrs) do shown[i] = ip .. ":" .. port end
					add_label(0.7, 11.15, fit_text(T("On a tablet or phone: open @1",
						table.concat(shown, ", ")), 18.2, k))
					add_label(0.7, 11.72, fit_text(T("and enter @1",
						share_code:sub(1, 3) .. " " .. share_code:sub(4)), 8.5, k))
				else
					add_label(0.7, 11.15, fit_text(T("No network found."), 18.2, k))
				end
				local has_qr = type(ctx.share_links) == "table" and #ctx.share_links > 0
				if has_qr then
					if qr_open then
						add_button(9.5, 11.72, 4.4, 0.55, "hide_qr", T("Back"), nil, "#4A5365")
					else
						add_button(9.5, 11.72, 4.4, 0.55, "show_qr", T("QR code"), nil, "#4C97FF")
					end
				end
				if (ctx.share_devices or 0) > 0 then
					add_button(14.4, 11.72, 4.5, 0.55, "forget_devices", T("Forget devices"), nil, "#4A5365")
				end
			end
			if ctx.direct_hint then
				local hy = share_mode and 12.45 or 11.85
				add_label(0.7, hy, fit_text(T("The page can send programs straight to the game: see \"Direct connection\" in the README."), 18.2, k))
			end
		elseif sess.tab == "inventory" then
			add("background9[4.0,2.15;12.0,10.55;codebot_panel.png;false;4,4]")
			local owner = rec.owner == ctx.player_name
			if owner then
				add_button(4.5, 2.35, 2.6, 0.44, "pickup", T("Pick up"), nil, "#4A5365")
				add_label(4.5, 3.05, T("Agent"))
				local list_x, list_y = 4.5, 3.25
				add("list[detached:codebot:agent_" .. tostring(rec.id) .. ";main;"
					.. fmt(list_x) .. "," .. fmt(list_y) .. ";9,3;0]")
				local slot = tonumber(rec.selected) or 1
				slot = math.max(1, math.min(27, math.floor(slot)))
				local col = (slot - 1) % 9
				local row = math.floor((slot - 1) / 9)
				add_image(list_x + col * 1.25, list_y + row * 1.25, 1.05, 1.05,
					"codebot_frame_white.png", "3,3")
				add_label(4.5, 7.1, T("Your inventory"))
				add("list[current_player;main;4.5,7.3;9,4;0]")
				add("listring[detached:codebot:agent_" .. tostring(rec.id) .. ";main]")
				add("listring[current_player;main]")
			else
				add_label(4.5, 2.5, fit_text(T("Only the owner can see the agent's inventory."), 11.2, k))
			end
		elseif sess.tab == "settings" then
			add("background9[1.2,2.15;17.6,10.55;codebot_panel.png;false;4,4]")
			local pos = rec.pos or {}
			add_label(1.6, 2.35, fit_text(T("Owner: @1", tostring(rec.owner)), 8.3, k))
			add_label(1.6, 2.8, fit_text(T("Health: @1", tostring(rec.health or 0)), 8.3, k))
			add_label(1.6, 3.25, fit_text(T("Position: @1, @2, @3",
				tostring(math.floor(tonumber(pos.x) or 0)),
				tostring(math.floor(tonumber(pos.y) or 0)),
				tostring(math.floor(tonumber(pos.z) or 0))), 8.3, k))
			if rec.owner == ctx.player_name then
				local on = rec.gravity == true
				local compact = k > 1.05
				local state_text
				if compact then
					local compact_source = on and "Gravity is on" or "Gravity is off"
					local translated = T(compact_source)
					if translated == compact_source then translated = T(on and "Gravity: on" or "Gravity: off") end
					state_text = translated
				else
					state_text = T(on and "Gravity: on" or "Gravity: off")
				end
				local action_text = compact and T(on and "Off" or "On")
					or T(on and "Turn gravity off" or "Turn gravity on")
				add_label(1.6, 3.72, fit_text(state_text, compact and 5.9 or 4.0, k))
				add_button(compact and 7.7 or 5.8, compact and 3.42 or 3.52, compact and 2.2 or 4.1, compact and 0.6 or 0.42,
					"gravity", action_text, {type = on and "off" or "on"}, "#4A5365")
			end
			add_label(1.6, 4.45, T("Name"))
			add_field(2.6, 4.24, 4.1, 0.42, "input", "", rec.name or "", {type = "name"})
			add_button(6.8, 4.24, 3.1, 0.42, "rename", T("Rename"), nil, "#4A5365")
			add_label(1.6, 5.25, T("Friend"))
			add_field(2.6, 5.04, 4.1, 0.42, "input", "", sess.friend_input or "", {type = "friend"})
			add_button(6.8, 5.04, 3.1, 0.42, "add_friend", T("Add friend"), nil, "#4A5365")
			local friends = rec.friends or {}
			if #friends > 0 then
				add("scroll_container[1.55,5.65;8.0," .. fmt(FRIEND_CLIP_H) .. ";friends_scroll;vertical;" .. fmt(FRIEND_FACTOR) .. "]")
				local last_row = math.floor((#friends - 1) / 2)
				for i, friend_name in ipairs(friends) do
					local col = (i - 1) % 2
					local row = math.floor((i - 1) / 2)
					local bx = col * 4.0 + 0.05
					local by = row * FRIEND_STEP + FRIEND_BASE
					add_button_target({action = "remove_friend", type = friend_name},
						bx, by, 3.9, FRIEND_H, T("Remove @1", tostring(friend_name)), "#5A3C45", "#FFFFFF")
				end
				add("scroll_container_end[]")
				local content_end = last_row * FRIEND_STEP + FRIEND_BASE + FRIEND_H
				local max_scroll = math.max(0, math.ceil((content_end - FRIEND_CLIP_H) / FRIEND_FACTOR - 1e-9))
				sess.scroll_max.friends_scroll = max_scroll
				local scroll = tonumber(sess.scroll_pos.friends_scroll) or 0
				if scroll ~= scroll then scroll = 0 end
				scroll = math.floor(scroll)
				if scroll < 0 then scroll = 0 elseif scroll > max_scroll then scroll = max_scroll end
				sess.scroll_pos.friends_scroll = scroll
				local thumbsize = math.max(1, math.floor(max_scroll * FRIEND_CLIP_H / math.max(1, content_end)))
				if thumbsize > max_scroll and max_scroll > 0 then thumbsize = max_scroll end
				local largestep = math.max(1, math.floor(max_scroll / 4))
				add("scrollbaroptions[min=0;max=" .. tostring(max_scroll) .. ";smallstep=1;largestep="
					.. tostring(largestep) .. ";thumbsize=" .. tostring(thumbsize) .. ";arrows=default]")
				add("scrollbar[9.65,5.65;0.25," .. fmt(FRIEND_CLIP_H) .. ";vertical;friends_scroll;" .. tostring(scroll) .. "]")
			else
				sess.scroll_max.friends_scroll = 0
				sess.scroll_pos.friends_scroll = 0
			end
			add_label(10.4, 2.35, T("Skin"))
			local skin_look = skins.look(rec)
			local preview = "model[10.4,2.65;3.6,4.2;codebot_skin;" .. esc(skin_look.mesh)
				.. ";" .. esc(skin_look.texture) .. ",blank.png,blank.png;-10,200;false;false;0,79;30]"
			add(preview)
			local skin_names = skins.list()
			if #skin_names > 0 then
				add("scroll_container[10.4,6.9;7.9," .. fmt(SKIN_CLIP_H) .. ";skins_scroll;vertical;" .. fmt(SKIN_FACTOR) .. "]")
				local last_row = math.floor((#skin_names - 1) / 2)
				for i, skin_name in ipairs(skin_names) do
					local col = (i - 1) % 2
					local row = math.floor((i - 1) / 2)
					local sx = col * 4.0
					local sy = row * SKIN_STEP + SKIN_BASE
					local def = skins.get(skin_name)
					local label = def and R(def.description) or skin_name
					local bg = (rec.skin == skin_name) and "#4C97FF" or "#4A5365"
					add_button(sx, sy, 3.9, SKIN_H, "skin", label, {type = skin_name}, bg, "#FFFFFF")
				end
				add("scroll_container_end[]")
				local content_end = last_row * SKIN_STEP + SKIN_BASE + SKIN_H
				local max_scroll = math.max(0, math.ceil((content_end - SKIN_CLIP_H) / SKIN_FACTOR - 1e-9))
				sess.scroll_max.skins_scroll = max_scroll
				local scroll = tonumber(sess.scroll_pos.skins_scroll) or 0
				if scroll ~= scroll then scroll = 0 end
				scroll = math.floor(scroll)
				if scroll < 0 then scroll = 0 elseif scroll > max_scroll then scroll = max_scroll end
				sess.scroll_pos.skins_scroll = scroll
				local thumbsize = math.max(1, math.floor(max_scroll * SKIN_CLIP_H / math.max(1, content_end)))
				if thumbsize > max_scroll and max_scroll > 0 then thumbsize = max_scroll end
				local largestep = math.max(1, math.floor(max_scroll / 4))
				add("scrollbaroptions[min=0;max=" .. tostring(max_scroll) .. ";smallstep=1;largestep="
					.. tostring(largestep) .. ";thumbsize=" .. tostring(thumbsize) .. ";arrows=default]")
				add("scrollbar[18.4,6.9;0.25," .. fmt(SKIN_CLIP_H) .. ";vertical;skins_scroll;" .. tostring(scroll) .. "]")
			else
				sess.scroll_max.skins_scroll = 0
				sess.scroll_pos.skins_scroll = 0
			end
		end

		if ctx.focus then
			for name, target in pairs(targets) do
				local match = true
				for key, val in pairs(ctx.focus) do
					if target[key] ~= val then match = false; break end
				end
				if match then
					add("set_focus[" .. name .. "]")
					break
				end
			end
		end
		return table.concat(parts, "\n"), targets
	end

	return M
end
