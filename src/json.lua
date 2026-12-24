-- SPDX-License-Identifier: GPL-3.0-or-later
-- Strict JSON encoder for the MCP protocol (spec 7.9). Pure Lua.
local M = {}

local LIST_MT = {__codebot_json_list = true}
local NULL = setmetatable({}, {__tostring = function() return "null" end})
M.null = NULL

function M.list(t)
	if type(t) ~= "table" then error("json.list wants a table", 2) end
	return setmetatable(t, LIST_MT)
end

local function is_finite(n)
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function encode_number(n)
	if not is_finite(n) then error("cannot encode a non-finite number", 0) end
	if n == 0 then return "0" end
	if n == math.floor(n) and math.abs(n) <= 9007199254740992 then
		return string.format("%.0f", n)
	end
	return string.format("%.17g", n)
end

local ESC = {
	['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f',
	['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
}

local function encode_string(s)
	local out = s:gsub('[%z\1-\31\127"\\]', function(c)
		local e = ESC[c]
		if e then return e end
		return string.format("\\u%04x", c:byte())
	end)
	return '"' .. out .. '"'
end

local function encode_value(v, stack)
	if v == NULL then return "null" end
	local t = type(v)
	if t == "boolean" then return v and "true" or "false" end
	if t == "number" then return encode_number(v) end
	if t == "string" then return encode_string(v) end
	if t ~= "table" then error("cannot encode " .. t, 0) end
	if stack[v] then error("cannot encode a cyclic table", 0) end
	stack[v] = true

	local mt = getmetatable(v)
	local marked = type(mt) == "table" and mt.__codebot_json_list == true
	local count, max, strings, has_bad = 0, 0, 0, false
	for k in next, v do
		if type(k) == "number" then
			if k >= 1 and k == math.floor(k) then
				count = count + 1
				if k > max then max = k end
			else
				has_bad = true
			end
		elseif type(k) == "string" then
			strings = strings + 1
		else
			has_bad = true
		end
	end
	if has_bad then error("cannot encode mixed or invalid keys", 0) end
	local as_list = marked or max > 0
	if as_list then
		if strings > 0 then error("cannot encode mixed keys", 0) end
		if count ~= max then error("cannot encode a list with holes", 0) end
		local parts = {}
		for i = 1, max do parts[i] = encode_value(v[i], stack) end
		stack[v] = nil
		return "[" .. table.concat(parts, ",") .. "]"
	end
	local keys = {}
	for k in next, v do keys[#keys + 1] = k end
	table.sort(keys)
	local parts = {}
	for i = 1, #keys do
		local k = keys[i]
		parts[i] = encode_string(k) .. ":" .. encode_value(v[k], stack)
	end
	stack[v] = nil
	return "{" .. table.concat(parts, ",") .. "}"
end

function M.encode(value)
	return encode_value(value, {})
end

return M
