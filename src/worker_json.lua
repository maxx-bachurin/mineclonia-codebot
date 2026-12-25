-- SPDX-License-Identifier: GPL-3.0-or-later
-- Bounded strict JSON decoder shared by the editor and the in-process worker.
local M = {}

local MAX_TEXT = 262144
local MAX_DEPTH = 64

local function utf8_char(cp)
	if cp <= 0x7f then return string.char(cp) end
	if cp <= 0x7ff then
		return string.char(0xc0 + math.floor(cp / 64), 0x80 + cp % 64)
	end
	if cp <= 0xffff then
		return string.char(0xe0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
	end
	return string.char(0xf0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64,
		0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

function M.decode(text, null_sentinel, max_text)
	local limit = type(max_text) == "number" and max_text or MAX_TEXT
	if type(text) ~= "string" or #text > limit then return nil, "invalid JSON text" end
	-- Game callers use nil for JSON null, including empty program bodies.
	-- The worker supplies an explicit sentinel to distinguish null from absent.
	local pos, len = 1, #text
	local function fail(why) error({json = why}, 0) end
	local function skip()
		while pos <= len do
			local b = text:byte(pos)
			if b == 32 or b == 9 or b == 10 or b == 13 then pos = pos + 1 else break end
		end
	end
	local parse_value
	local function parse_string()
		pos = pos + 1
		local out = {}
		while pos <= len do
			local b = text:byte(pos)
			if b == 34 then pos = pos + 1; return table.concat(out) end
			if b == 92 then
				pos = pos + 1
				local e = text:byte(pos)
				if not e then fail("unterminated escape") end
				local simple = ({[34] = '"', [92] = "\\", [47] = "/", [98] = "\b", [102] = "\f",
					[110] = "\n", [114] = "\r", [116] = "\t"})[e]
				if simple then out[#out + 1] = simple; pos = pos + 1
				elseif e == 117 then
					local hex = text:sub(pos + 1, pos + 4)
					if #hex ~= 4 or not hex:match("^%x%x%x%x$") then fail("invalid unicode escape") end
					local cp = tonumber(hex, 16); pos = pos + 5
					if cp >= 0xd800 and cp <= 0xdbff then
						if text:sub(pos, pos + 1) ~= "\\u" then fail("lone surrogate") end
						local low_hex = text:sub(pos + 2, pos + 5)
						if #low_hex ~= 4 or not low_hex:match("^%x%x%x%x$") then fail("invalid unicode escape") end
						local low = tonumber(low_hex, 16)
						if low < 0xdc00 or low > 0xdfff then fail("invalid surrogate pair") end
						cp = 0x10000 + (cp - 0xd800) * 1024 + (low - 0xdc00)
						pos = pos + 6
					elseif cp >= 0xdc00 and cp <= 0xdfff then
						fail("lone surrogate")
					end
					out[#out + 1] = utf8_char(cp)
				else fail("invalid escape") end
			elseif b < 32 then
				fail("control character in string")
			else
				out[#out + 1] = string.char(b); pos = pos + 1
			end
		end
		fail("unterminated string")
	end
	local function parse_number()
		local start = pos
		if text:byte(pos) == 45 then pos = pos + 1 end
		local b = text:byte(pos)
		if b == 48 then
			pos = pos + 1
			if text:byte(pos) and text:byte(pos) >= 48 and text:byte(pos) <= 57 then fail("leading zero") end
		elseif b and b >= 49 and b <= 57 then
			while text:byte(pos) and text:byte(pos) >= 48 and text:byte(pos) <= 57 do pos = pos + 1 end
		else fail("invalid number") end
		if text:byte(pos) == 46 then
			pos = pos + 1
			local d = text:byte(pos)
			if not d or d < 48 or d > 57 then fail("invalid fraction") end
			while text:byte(pos) and text:byte(pos) >= 48 and text:byte(pos) <= 57 do pos = pos + 1 end
		end
		b = text:byte(pos)
		if b == 101 or b == 69 then
			pos = pos + 1
			b = text:byte(pos)
			if b == 43 or b == 45 then pos = pos + 1 end
			b = text:byte(pos)
			if not b or b < 48 or b > 57 then fail("invalid exponent") end
			while text:byte(pos) and text:byte(pos) >= 48 and text:byte(pos) <= 57 do pos = pos + 1 end
		end
		local n = tonumber(text:sub(start, pos - 1))
		if not n or n ~= n or n == math.huge or n == -math.huge then fail("number out of range") end
		return n
	end
	local function parse_array(depth)
		pos = pos + 1
		local out = {}
		skip()
		if text:byte(pos) == 93 then pos = pos + 1; return out end
		while true do
			skip()
			local value = parse_value(depth + 1)
			if value ~= nil then out[#out + 1] = value end
			skip()
			local b = text:byte(pos)
			if b == 44 then pos = pos + 1
			elseif b == 93 then pos = pos + 1; return out
			else fail("invalid array") end
		end
	end
	local function parse_object(depth)
		pos = pos + 1
		local out = {}
		skip()
		if text:byte(pos) == 125 then pos = pos + 1; return out end
		while true do
			skip()
			if text:byte(pos) ~= 34 then fail("invalid object key") end
			local key = parse_string()
			skip()
			if text:byte(pos) ~= 58 then fail("expected colon") end
			pos = pos + 1
			skip()
			local value = parse_value(depth + 1)
			if value ~= nil then out[key] = value end
			skip()
			local b = text:byte(pos)
			if b == 44 then pos = pos + 1
			elseif b == 125 then pos = pos + 1; return out
			else fail("invalid object") end
		end
	end
	parse_value = function(depth)
		if depth > MAX_DEPTH then fail("too deep") end
		skip()
		local b = text:byte(pos)
		if b == 34 then return parse_string() end
		if b == 123 then return parse_object(depth) end
		if b == 91 then return parse_array(depth) end
		if b == 45 or (b and b >= 48 and b <= 57) then return parse_number() end
		if text:sub(pos, pos + 3) == "true" then pos = pos + 4; return true end
		if text:sub(pos, pos + 4) == "false" then pos = pos + 5; return false end
		if text:sub(pos, pos + 3) == "null" then pos = pos + 4; return null_sentinel end
		fail("invalid value")
	end
	local ok, value = pcall(function()
		local v = parse_value(0)
		skip()
		if pos <= len then fail("trailing data") end
		return v
	end)
	if not ok then
		local why = type(value) == "table" and value.json or "invalid JSON"
		return nil, tostring(why)
	end
	return value
end

return M
