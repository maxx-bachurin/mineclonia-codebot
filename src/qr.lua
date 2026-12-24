-- SPDX-License-Identifier: GPL-3.0-or-later
-- QR code encoder, byte mode, error correction level L, versions 1 to 5 (spec 7.8).
-- Written from ISO/IEC 18004. Pure Lua, no game globals.
local M = {}

local DATA = {19, 34, 55, 80, 108}
local EC = {7, 10, 15, 20, 26}
local MAX_BYTES = 106

local function bxor(a, b)
	local r, p = 0, 1
	while a > 0 or b > 0 do
		if a % 2 ~= b % 2 then r = r + p end
		a = math.floor(a / 2)
		b = math.floor(b / 2)
		p = p * 2
	end
	return r
end

local EXP, LOG = {}, {}
do
	local x = 1
	for i = 0, 254 do
		EXP[i] = x
		LOG[x] = i
		x = x * 2
		if x >= 256 then
			x = x - 256
			x = bxor(x, 0x1D)
		end
	end
end

local function gf_mul(a, b)
	if a == 0 or b == 0 then return 0 end
	return EXP[(LOG[a] + LOG[b]) % 255]
end

local function rs_generator(degree)
	-- Ascending powers: c[1] is the constant, c[degree + 1] is x^degree.
	local c = {1}
	local root = 1
	for _ = 0, degree - 1 do
		local nc = {}
		for d = 1, #c + 1 do nc[d] = 0 end
		for d = 0, #c - 1 do
			local v = c[d + 1]
			nc[d + 2] = bxor(nc[d + 2], v)
			nc[d + 1] = bxor(nc[d + 1], gf_mul(v, root))
		end
		c = nc
		root = gf_mul(root, 2)
	end
	return c
end

local GEN = {}
for version = 1, 5 do
	local degree = EC[version]
	local c = rs_generator(degree)
	local g = {}
	for j = 1, degree do g[j] = c[degree - j + 1] end
	GEN[version] = g
end

local function codewords(text, version)
	local data_count = DATA[version]
	local bits = {}
	local function put(value, count)
		for shift = count - 1, 0, -1 do
			bits[#bits + 1] = math.floor(value / 2 ^ shift) % 2
		end
	end
	put(4, 4) -- byte mode
	put(#text, 8)
	for i = 1, #text do put(text:byte(i), 8) end
	local capacity = data_count * 8
	local term = capacity - #bits
	if term > 4 then term = 4 end
	for _ = 1, term do bits[#bits + 1] = 0 end
	while #bits % 8 ~= 0 do bits[#bits + 1] = 0 end
	local data = {}
	local at = 1
	while at <= #bits do
		local b = 0
		for j = 0, 7 do b = b * 2 + bits[at + j] end
		data[#data + 1] = b
		at = at + 8
	end
	local pad = 0
	while #data < data_count do
		pad = pad + 1
		data[#data + 1] = (pad % 2 == 1) and 236 or 17
	end
	local degree = EC[version]
	local gen = GEN[version]
	local reg = {}
	for j = 1, degree do reg[j] = 0 end
	for i = 1, #data do
		local factor = bxor(data[i], reg[1])
		for j = 1, degree - 1 do reg[j] = reg[j + 1] end
		reg[degree] = 0
		if factor ~= 0 then
			for j = 1, degree do
				reg[j] = bxor(reg[j], gf_mul(factor, gen[j]))
			end
		end
	end
	for i = 1, degree do data[#data + 1] = reg[i] end
	return data
end

local function build_matrix(version)
	local n = 17 + 4 * version
	local base, fixed = {}, {}
	for y = 1, n do
		local b, f = {}, {}
		base[y], fixed[y] = b, f
		for x = 1, n do b[x], f[x] = false, false end
	end
	local function mark(x0, y0, dark)
		local x, y = x0 + 1, y0 + 1
		base[y][x] = dark and true or false
		fixed[y][x] = true
	end
	for _, c in ipairs({{3, 3}, {n - 4, 3}, {3, n - 4}}) do
		for dy = -4, 4 do
			for dx = -4, 4 do
				local x, y = c[1] + dx, c[2] + dy
				if x >= 0 and y >= 0 and x < n and y < n then
					local d = math.max(math.abs(dx), math.abs(dy))
					mark(x, y, d ~= 2 and d ~= 4)
				end
			end
		end
	end
	for i = 8, n - 9 do
		mark(i, 6, i % 2 == 0)
		mark(6, i, i % 2 == 0)
	end
	if version >= 2 then
		local cx, cy = n - 7, n - 7
		for dy = -2, 2 do
			for dx = -2, 2 do
				local d = math.max(math.abs(dx), math.abs(dy))
				mark(cx + dx, cy + dy, d ~= 1)
			end
		end
	end
	mark(8, n - 8, true)
	local function reserve(x0, y0)
		fixed[y0 + 1][x0 + 1] = true
	end
	for i = 0, 5 do reserve(8, i) end
	reserve(8, 7)
	reserve(8, 8)
	reserve(7, 8)
	for i = 9, 14 do reserve(14 - i, 8) end
	for i = 0, 7 do reserve(n - 1 - i, 8) end
	for i = 8, 14 do reserve(8, n - 15 + i) end
	return base, fixed, n
end

local function place_data(base, fixed, n, words)
	local bits = {}
	for i = 1, #words do
		local w = words[i]
		for shift = 7, 0, -1 do
			bits[#bits + 1] = math.floor(w / 2 ^ shift) % 2
		end
	end
	local at = 1
	local right = n - 1
	while right >= 1 do
		if right == 6 then right = 5 end
		local up = math.floor((right + 1) / 2) % 2 == 0
		for i = 0, n - 1 do
			local y0 = up and (n - 1 - i) or i
			for j = 0, 1 do
				local x0 = right - j
				if not fixed[y0 + 1][x0 + 1] then
					base[y0 + 1][x0 + 1] = (bits[at] or 0) == 1
					at = at + 1
				end
			end
		end
		right = right - 2
	end
end

local MASKS = {
	function(x, y) return (x + y) % 2 == 0 end,
	function(x, y) return y % 2 == 0 end,
	function(x, y) return x % 3 == 0 end,
	function(x, y) return (x + y) % 3 == 0 end,
	function(x, y) return (math.floor(y / 2) + math.floor(x / 3)) % 2 == 0 end,
	function(x, y) return ((x * y) % 2 + (x * y) % 3) == 0 end,
	function(x, y) return (((x * y) % 2 + (x * y) % 3) % 2) == 0 end,
	function(x, y) return (((x + y) % 2 + (x * y) % 3) % 2) == 0 end,
}

local function format_bits(mask)
	local data = 8 + mask -- level L is 01, then the 3 mask bits
	local rem = data * 1024
	for i = 14, 10, -1 do
		if math.floor(rem / 2 ^ i) % 2 == 1 then
			rem = bxor(rem, 0x537 * 2 ^ (i - 10))
		end
	end
	return bxor(data * 1024 + rem, 0x5412)
end

local function apply_format(m, n, bits)
	local function bit(i) return math.floor(bits / 2 ^ i) % 2 == 1 end
	local function put(x0, y0, value) m[y0 + 1][x0 + 1] = value end
	for i = 0, 5 do put(8, i, bit(i)) end
	put(8, 7, bit(6))
	put(8, 8, bit(7))
	put(7, 8, bit(8))
	for i = 9, 14 do put(14 - i, 8, bit(i)) end
	for i = 0, 7 do put(n - 1 - i, 8, bit(i)) end
	for i = 8, 14 do put(8, n - 15 + i, bit(i)) end
end

local PAT1 = {false, false, false, false, true, false, true, true, true, false, true}
local PAT2 = {true, false, true, true, true, false, true, false, false, false, false}

local function penalty(m, n)
	local score = 0
	for y = 1, n do
		local row = m[y]
		local last, run = row[1], 1
		for x = 2, n do
			local v = row[x]
			if v == last then run = run + 1 else
				if run >= 5 then score = score + 3 + run - 5 end
				last, run = v, 1
			end
		end
		if run >= 5 then score = score + 3 + run - 5 end
	end
	for x = 1, n do
		local last, run = m[1][x], 1
		for y = 2, n do
			local v = m[y][x]
			if v == last then run = run + 1 else
				if run >= 5 then score = score + 3 + run - 5 end
				last, run = v, 1
			end
		end
		if run >= 5 then score = score + 3 + run - 5 end
	end
	for y = 1, n - 1 do
		local r1, r2 = m[y], m[y + 1]
		for x = 1, n - 1 do
			local v = r1[x]
			if v == r1[x + 1] and v == r2[x] and v == r2[x + 1] then
				score = score + 3
			end
		end
	end
	for y = 1, n do
		local row = m[y]
		for x = 1, n - 10 do
			local m1, m2 = true, true
			for k = 0, 10 do
				local v = row[x + k]
				if v ~= PAT1[k + 1] then m1 = false end
				if v ~= PAT2[k + 1] then m2 = false end
				if not m1 and not m2 then break end
			end
			if m1 then score = score + 40 end
			if m2 then score = score + 40 end
		end
	end
	for x = 1, n do
		for y = 1, n - 10 do
			local m1, m2 = true, true
			for k = 0, 10 do
				local v = m[y + k][x]
				if v ~= PAT1[k + 1] then m1 = false end
				if v ~= PAT2[k + 1] then m2 = false end
				if not m1 and not m2 then break end
			end
			if m1 then score = score + 40 end
			if m2 then score = score + 40 end
		end
	end
	local dark = 0
	for y = 1, n do
		local row = m[y]
		for x = 1, n do
			if row[x] then dark = dark + 1 end
		end
	end
	local total = n * n
	score = score + math.floor(math.abs(dark * 20 - total * 10) / total) * 10
	return score
end

function M.encode(text)
	if type(text) ~= "string" then return nil end
	local len = #text
	if len < 1 or len > MAX_BYTES then return nil end
	local version = 1
	while version <= 5 do
		local capacity = math.floor((DATA[version] * 8 - 12) / 8)
		if len <= capacity then break end
		version = version + 1
	end
	if version > 5 then return nil end
	local words = codewords(text, version)
	local base, fixed, n = build_matrix(version)
	place_data(base, fixed, n, words)
	local best, best_score = nil, nil
	for mask = 0, 7 do
		local m = {}
		local maskfn = MASKS[mask + 1]
		for y = 1, n do
			local row, src, frow = {}, base[y], fixed[y]
			m[y] = row
			for x = 1, n do
				local v = src[x]
				if not frow[x] and maskfn(x - 1, y - 1) then v = not v end
				row[x] = v
			end
		end
		apply_format(m, n, format_bits(mask))
		local score = penalty(m, n)
		if best_score == nil or score < best_score then
			best_score = score
			best = m
		end
	end
	return best
end

return M
