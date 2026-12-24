-- A small formspec reader for the tests: element names, absolute positions and sizes.
local M = {}

local function split(s, sep)
	local out, cur, i = {}, {}, 1
	while i <= #s do
		local c = s:sub(i, i)
		if c == "\\" then cur[#cur + 1] = s:sub(i, i + 1); i = i + 2
		elseif c == sep then out[#out + 1] = table.concat(cur); cur = {}; i = i + 1
		else cur[#cur + 1] = c; i = i + 1 end
	end
	out[#out + 1] = table.concat(cur)
	return out
end
local function unescape(s) return (s:gsub("\\(.)", "%1")) end
function M.plain(s) return core.strip_colors(core.get_translated_string("en", s or "")) end
-- Widths in the default font at the default size, in units of the form, rounded to 0.01.
local WIDTH = {}
for w, list in pairs({[0.07] = "'ijl", [0.08] = " !,./:;I[\\]ft|", [0.10] = "()-`r{}", [0.12] = "\"*", [0.15] = "^Jcksvxyz", [0.18] = "+<=>FTZ~",
		[0.20] = "&ABEKPSVXY", [0.22] = "CDHNRUw", [0.23] = "GOQ", [0.25] = "Mm", [0.28] = "%W", [0.30] = "@"}) do
	for c in list:gmatch(".") do WIDTH[c] = w end
end
local function width(s) local n = 0; for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + (WIDTH[c] or (#c > 1 and 0.16) or 0.17) end; return n end
local function pair(s) local a, b = tostring(s):match("^%s*(-?[%d.]+),(-?[%d.]+)%s*$"); return tonumber(a), tonumber(b) end

-- Position of name, label and value in the argument list, by element type.
local SIZED = {
	button = {name = 3, label = 4}, button_exit = {name = 3, label = 4}, button_url = {name = 3, label = 4, url = 5}, image_button = {name = 4, label = 5},
	item_image_button = {name = 4, label = 5}, field = {name = 3, label = 4, value = 5}, textarea = {name = 3, label = 4, value = 5},
	dropdown = {name = 3, items = 4, selected = 5}, box = {}, image = {}, scrollbar = {name = 4, value = 5}, hypertext = {name = 3, value = 4},
	background9 = {}, item_image = {}, model = {name = 3},
}
M.INTERACTIVE = {button = true, button_exit = true, button_url = true, image_button = true, item_image_button = true, field = true, textarea = true, dropdown = true,
	checkbox = true, list = true, scrollbar = true}
local KNOWN = {formspec_version = 1, size = 1, no_prepend = 1, bgcolor = 1, style = 1, style_type = 1, tooltip = 1, label = 1, vertlabel = 1, list = 1,
	listring = 1, listcolors = 1, container = 1, container_end = 1, scroll_container = 1, scroll_container_end = 1, scrollbaroptions = 1, background = 1,
	field_close_on_enter = 1, set_focus = 1, checkbox = 1, position = 1, anchor = 1, padding = 1, allow_close = 1}

-- Returns {size = {w, h}, elements = {{type, args, name, label, value, x, y, w, h, clip}}}; raises an error for malformed input.
function M.read(fs)
	local parts = split(fs, "]")
	assert(parts[#parts]:match("^%s*$"), "text after the last element: " .. parts[#parts]:sub(1, 60)); parts[#parts] = nil
	local out, stack = {elements = {}}, {{x = 0, y = 0}}
	for _, p in ipairs(parts) do
		local typ, rest = p:match("^%s*([%w_]+)%[(.*)$")
		assert(typ, "malformed element: " .. p:sub(1, 80)); assert(SIZED[typ] or KNOWN[typ], "unknown element " .. typ)
		local raw = split(rest, ";"); local e = {type = typ, raw = raw, args = {}}
		for i, a in ipairs(raw) do e.args[i] = unescape(a) end
		local top = stack[#stack]
		if typ == "scrollbaroptions" then top.max = tonumber(rest:match("max=(%d+)")) or 1000 end
		if typ == "field_close_on_enter" then out.stays = out.stays or {}; out.stays[raw[1]] = raw[2] == "false" end
		if typ == "set_focus" then out.focus = raw[1] end
		if typ == "size" then local w, h = rest:match("([%d.]+),([%d.]+)"); out.size = {tonumber(w), tonumber(h)}
		elseif typ == "container" then local x, y = pair(raw[1]); stack[#stack + 1] = {x = top.x + x, y = top.y + y, clip = top.clip}
		elseif typ == "scroll_container" then
			local x, y = pair(raw[1]); local w, h = pair(raw[2])
			stack[#stack + 1] = {x = top.x + x, y = top.y + y, clip = {x = top.x + x, y = top.y + y, w = w, h = h, bar = raw[3], factor = tonumber(raw[5]) or 0.1}}
		elseif typ == "container_end" or typ == "scroll_container_end" then assert(#stack > 1, typ .. " without a start"); stack[#stack] = nil
		else
			local d = SIZED[typ]
			if d or typ == "label" or typ == "checkbox" or typ == "list" then
				local at = typ == "list" and 3 or 1
				local x, y = pair(raw[at]); assert(x, typ .. " without a position: " .. p:sub(1, 80))
				e.x, e.y, e.clip = top.x + x, top.y + y, top.clip
				local w, h = pair(raw[at + 1] or ""); if typ == "list" then w, h = w * 1.25 - 0.25, h * 1.25 - 0.25 end
				if typ ~= "label" and typ ~= "checkbox" then assert(w, typ .. " without a size"); e.w, e.h = w, h end
			end
			if d then
				for k, i in pairs(d) do e[k] = e.args[i] end
				if typ == "scrollbar" then e.max = top.max or 1000 end
				if d.items then e.items = split(raw[d.items], ","); for i, v in ipairs(e.items) do e.items[i] = unescape(v) end end
			elseif typ == "label" then e.label = e.args[2]
			elseif typ == "checkbox" then e.name, e.label, e.value = e.args[2], e.args[3], e.args[4] end
		end
		out.elements[#out.elements + 1] = e
	end
	assert(#stack == 1, "container not closed"); assert(out.size, "no size")
	return out
end

-- Problems of layout: outside the window or the clip (horizontally), and overlapping interactive elements.
-- may_overlap(a, b) allows pairs, for example arguments on their row.
function M.problems(form, may_overlap)
	local bad, list = {}, {}
	for _, e in ipairs(form.elements) do
		if e.w then
			local right, left = e.x + e.w, e.x
			local box = e.clip or {x = 0, y = 0, w = form.size[1], h = form.size[2]}
			if left < box.x - 0.01 or right > box.x + box.w + 0.01 then bad[#bad + 1] = ("%s %s outside horizontally"):format(e.type, e.name or "") end
			if not e.clip and (e.y < -0.01 or e.y + e.h > box.h + 0.01) then bad[#bad + 1] = ("%s %s outside vertically"):format(e.type, e.name or "") end
			if M.INTERACTIVE[e.type] then list[#list + 1] = e end
		end
	end
	for i, a in ipairs(list) do for j = i + 1, #list do
		local b = list[j]
		local same = (a.clip and a.clip.bar) == (b.clip and b.clip.bar)
		if same and a.x + a.w > b.x + 0.01 and b.x + b.w > a.x + 0.01 and a.y + a.h > b.y + 0.01 and b.y + b.h > a.y + 0.01
				and not (may_overlap and may_overlap(a, b)) then
			bad[#bad + 1] = ("%s %s overlaps %s %s"):format(a.type, a.name or "", b.type, b.name or "")
		end
	end end
	return bad
end

-- Texts that do not fit.
function M.text_problems(form, k)
	k = k or 1
	local bad, labels, buttons = {}, {}, {}
	for _, e in ipairs(form.elements) do
		local text = e.label and M.plain(e.label) or ""
		if e.type == "label" and text ~= "" then labels[#labels + 1] = {x = e.x, y = e.y, r = e.x + width(text) * k, text = text, bar = e.clip and e.clip.bar}
		elseif (e.type == "button" or e.type == "button_exit" or e.type == "button_url") then
			buttons[#buttons + 1] = e
			if width(text) * k > e.w + 0.01 then bad[#bad + 1] = ("%q is cut off in its button"):format(text) end
		end
	end
	for i, a in ipairs(labels) do
		if a.r > form.size[1] then bad[#bad + 1] = ("%q leaves the window"):format(a.text) end
		for j = i + 1, #labels do
			local b = labels[j]
			if a.bar == b.bar and math.abs(a.y - b.y) < 0.25 and a.r > b.x + 0.01 and b.r > a.x + 0.01 then bad[#bad + 1] = ("%q overlaps %q"):format(a.text, b.text) end
		end
		for _, b in ipairs(buttons) do
			if a.bar == (b.clip and b.clip.bar) and a.y > b.y and a.y < b.y + b.h and a.r > b.x + 0.01 and a.x < b.x + b.w - 0.01 then
				if a.x < b.x - 0.01 or a.r > b.x + b.w + 0.01 then bad[#bad + 1] = ("%q runs over the edge of a button"):format(a.text) end
			end
		end
	end
	return bad
end

return M
