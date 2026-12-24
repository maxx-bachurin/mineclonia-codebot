-- The QR code (spec 7.8). The reader below is written from the standard, so that the encoder is not checked with its own ideas.
return function(T)
local test, eq, ok = T.test, T.eq, T.ok
local DATA, EC = {19, 34, 55, 80, 108}, {7, 10, 15, 20, 26}
local function xor(a, b) local r, p = 0, 1; while a > 0 or b > 0 do if a % 2 ~= b % 2 then r = r + p end; a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2 end; return r end
local EXP, LOG = {}, {}; do local x = 1; for i = 0, 254 do EXP[i], LOG[x] = x, i; x = x * 2; if x > 255 then x = xor(x, 0x11D) end end end
-- The format bits of level L as the standard prints them, mask 0 to 7, the first bit first.
local FORMAT = {"111011111000100", "111001011110011", "111110110101010", "111100010011101", "110011000101111", "110001100011000", "110110001000001", "110100101110110"}
local function mul(a, b) if a == 0 or b == 0 then return 0 end; return EXP[(LOG[a] + LOG[b]) % 255] end
local MASK = {[0] = function(x, y) return (x + y) % 2 end, function(_, y) return y % 2 end, function(x) return x % 3 end, function(x, y) return (x + y) % 3 end, function(x, y) return (math.floor(x / 3) + math.floor(y / 2)) % 2 end,
	function(x, y) return x * y % 2 + x * y % 3 end, function(x, y) return (x * y % 2 + x * y % 3) % 2 end, function(x, y) return ((x + y) % 2 + x * y % 3) % 2 end}

-- Whether the last n of the code words fit to the others.
function T.check_words(words, n) for i = 0, n - 1 do local s = 0; for _, w in ipairs(words) do s = xor(mul(s, EXP[i]), w) end; if s ~= 0 then return false end end; return true end

-- Returns the text and the version, or raises an error that says what is wrong.
local function read(rows)
	local n = #rows; local v = (n - 17) / 4; ok(v % 1 == 0 and v >= 1 and v <= 5, "size " .. n); for y = 1, n do eq(#rows[y], n, "a square"); for x = 1, n do eq(type(rows[y][x]), "boolean") end end
	local function at(x, y) return rows[y + 1][x + 1] end; local fixed = {}; local function is(x, y, want, what) fixed[y * n + x] = true; if want ~= nil and at(x, y) ~= want then error(("%s at %d,%d"):format(what, x, y), 0) end end
	for _, c in ipairs({{3, 3}, {n - 4, 3}, {3, n - 4}}) do for dy = -4, 4 do for dx = -4, 4 do local x, y, d = c[1] + dx, c[2] + dy, math.max(math.abs(dx), math.abs(dy)); if x >= 0 and y >= 0 and x < n and y < n then is(x, y, d ~= 2 and d ~= 4, "finder") end end end end
	for i = 8, n - 9 do is(i, 6, i % 2 == 0, "timing"); is(6, i, i % 2 == 0, "timing") end
	if v >= 2 then for dy = -2, 2 do for dx = -2, 2 do is(n - 7 + dx, n - 7 + dy, math.max(math.abs(dx), math.abs(dy)) ~= 1, "alignment") end end end
	is(8, n - 8, true, "the dark module"); local a, b = {}, {}
	for i = 0, 5 do a[i] = {8, i} end; a[6], a[7], a[8] = {8, 7}, {8, 8}, {7, 8}; for i = 9, 14 do a[i] = {14 - i, 8} end; for i = 0, 7 do b[i] = {n - 1 - i, 8} end; for i = 8, 14 do b[i] = {8, n - 15 + i} end
	local function format(list) local f = 0; for i = 14, 0, -1 do is(list[i][1], list[i][2]); f = f * 2 + (at(list[i][1], list[i][2]) and 1 or 0) end; return f end
	local f = format(a); eq(format(b), f, "both copies of the format"); local known = false; for _, s in ipairs(FORMAT) do known = known or tonumber(s, 2) == f end; ok(known, "the table of the standard"); f = xor(f, 0x5412); local r = f; for i = 14, 10, -1 do if math.floor(r / 2 ^ i) % 2 == 1 then r = xor(r, 0x537 * 2 ^ (i - 10)) end end; eq(r, 0, "the check bits of the format")
	local level, mask = math.floor(f / 2 ^ 13), math.floor(f / 2 ^ 10) % 8; eq(xor(f, 0x5412), tonumber(FORMAT[mask + 1], 2), "the mask that the table names"); eq(level, 1, "level L")
	local bits, right = {}, n - 1
	while right >= 1 do if right == 6 then right = 5 end; local up = math.floor((right + 1) / 2) % 2 == 0; for i = 0, n - 1 do local y = up and n - 1 - i or i; for j = 0, 1 do local x = right - j; if not fixed[y * n + x] then bits[#bits + 1] = at(x, y) ~= (MASK[mask](x, y) == 0) and 1 or 0 end end end; right = right - 2 end
	local words = {}; for i = 1, DATA[v] + EC[v] do local w = 0; for j = 1, 8 do w = w * 2 + bits[(i - 1) * 8 + j] end; words[i] = w end; eq(#bits - #words * 8, v == 1 and 0 or 7, "remaining bits")
	ok(T.check_words(words, EC[v]), "error correction")
	local pos = 0; local function take(k) local r2 = 0; for _ = 1, k do pos = pos + 1; r2 = r2 * 2 + bits[pos] end; return r2 end
	eq(take(4), 4, "byte mode"); local len, out = take(8), {}; for i = 1, len do out[i] = string.char(take(8)) end; local free = DATA[v] * 8 - pos; eq(take(math.min(4, free)), 0, "the end"); while pos % 8 ~= 0 do eq(take(1), 0) end
	local pad = 0; while pos < DATA[v] * 8 do pad = pad + 1; eq(take(8), pad % 2 == 1 and 236 or 17, "padding") end; return table.concat(out), v, mask
end
T.read_qr = read

test("qr: the reader itself", function()
	-- The well known example "HELLO WORLD", version 1-M: 16 data words and 10 for correction.
	local w = {32, 91, 11, 120, 209, 114, 220, 77, 67, 64, 236, 17, 236, 17, 236, 17, 196, 35, 39, 119, 235, 215, 231, 226, 93, 23}; eq(T.check_words(w, 10), true); for i = 1, #w do w[i] = xor(w[i], 1); eq(T.check_words(w, 10), false, "word " .. i); w[i] = xor(w[i], 1) end
	-- The generator of degree 7 is a code word itself: x^7 and the exponents 87, 229, 146, 149, 238, 102, 21.
	local g = {1}; for i, e in ipairs({87, 229, 146, 149, 238, 102, 21}) do g[i + 1] = EXP[e] end; eq(T.check_words(g, 7), true)
end)

test("qr: codes can be read", function()
	local qr = codebot.qr; local link = "http://192.168.101.105:18322/#c=482913&l=ru"; local text, v = read(qr.encode(link)); eq({text, v}, {link, 3}); eq(read(qr.encode("http://10.0.0.2:1024/#c=000000&l=en")), "http://10.0.0.2:1024/#c=000000&l=en")
	for len, want in pairs({[1] = 1, [17] = 1, [18] = 2, [32] = 2, [33] = 3, [53] = 3, [54] = 4, [78] = 4, [79] = 5, [106] = 5}) do local s = ("Codebot 12"):rep(11):sub(1, len); text, v = read(qr.encode(s)); eq({text, v}, {s, want}, "length " .. len) end
	local all = {}; for i = 0, 255 do all[#all + 1] = string.char(i) end; all = table.concat(all); for i = 1, 256, 64 do local s = all:sub(i, i + 63); eq(read(qr.encode(s)), s) end
	local r, masks = PcgRandom(5), {}; for _ = 1, 150 do local s = {}; for i = 1, r:next(1, 106) do s[i] = string.char(r:next(0, 255)) end; s = table.concat(s); local back, _, mask = read(qr.encode(s)); eq(back, s); masks[mask] = true end; local n = 0; for _ in pairs(masks) do n = n + 1 end; ok(n >= 5, "the mask is chosen: " .. n)
	for _, x in ipairs({"", ("x"):rep(107), 5, {}, true}) do eq(qr.encode(x), nil) end; eq(qr.encode(nil), nil)
end)
end
