-- SPDX-License-Identifier: GPL-3.0-or-later
return function(P, language)
	local M = {}
	local resolve_language = type(language) == "table" and type(language.resolve) == "function" and language.resolve or nil

	local PREFIX = "codebot1."
	local MAX_TEXT = 262144
	local MAX_CODE = 16384
	local MAX_JSON = 262144

	local function trim(s)
		return (s:gsub("^%s+", ""):gsub("%s+$", ""))
	end

	local function adler32(s)
		local a, b = 1, 0
		for i = 1, #s do
			a = (a + s:byte(i)) % 65521
			b = (b + a) % 65521
		end
		return b * 65536 + a
	end

	local function valid_zlib(compressed, data)
		if #compressed < 6 then return false end
		local cmf, flg = compressed:byte(1, 2)
		if cmf % 16 ~= 8 or math.floor(cmf / 16) > 7 then return false end
		if (cmf * 256 + flg) % 31 ~= 0 then return false end
		if math.floor(flg / 32) % 2 == 1 then return false end
		local n = #compressed
		local stored = compressed:byte(n - 3) * 16777216
			+ compressed:byte(n - 2) * 65536
			+ compressed:byte(n - 1) * 256
			+ compressed:byte(n)
		return stored == adler32(data)
	end

	local function url64_encode(data)
		return (core.encode_base64(data):gsub("+", "-"):gsub("/", "_"):gsub("=", ""))
	end

	local function url64_decode(s)
		if s == "" or #s > MAX_CODE or not s:match("^[%w_-]+$") or #s % 4 == 1 then
			return nil
		end
		local std = s:gsub("-", "+"):gsub("_", "/")
		std = std .. string.rep("=", (4 - #std % 4) % 4)
		local ok, data = pcall(core.decode_base64, std)
		if not ok or type(data) ~= "string" then return nil end
		return data
	end

	local function percent_encode(s)
		local out = {}
		for i = 1, #s do
			local b = s:byte(i)
			if (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
					or b == 45 or b == 95 or b == 46 or b == 126 then
				out[#out + 1] = string.char(b)
			else
				out[#out + 1] = string.format("%%%02X", b)
			end
		end
		return table.concat(out)
	end

	function M.encode(program)
		local json = P.to_json(program)
		if type(json) ~= "string" then return nil end
		local ok, compressed = pcall(core.compress, json, "deflate")
		if not ok or type(compressed) ~= "string" then return nil end
		local code = PREFIX .. url64_encode(compressed)
		if #code > MAX_CODE then return json end
		return code
	end

	function M.decode(text)
		if type(text) ~= "string" then return nil, "The code is not valid." end
		if #text > MAX_TEXT then return nil, "The code is too long." end
		local trimmed = trim(text)
		if trimmed == "" then return nil, "The code is empty." end
		local json
		if trimmed:sub(1, #PREFIX) == PREFIX then
			local body = trimmed:sub(#PREFIX + 1):gsub("%s+", "")
			if body == "" then return nil, "The code is empty." end
			if #PREFIX + #body > MAX_CODE then return nil, "The code is too long." end
			local compressed = url64_decode(body)
			if not compressed then return nil, "The code is not valid." end
			local ok, data = pcall(core.decompress, compressed, "deflate")
			if not ok or type(data) ~= "string" then return nil, "The code is not valid." end
			if #data > MAX_JSON then return nil, "The code is too long." end
			if not valid_zlib(compressed, data) then return nil, "The code is not valid." end
			json = data
		else
			if trimmed:sub(1, 7) == "codebot" then
				return nil, "The code is not valid."
			end
			json = trimmed
		end
		local ok, parsed = pcall(P.from_json, json)
		if not ok or not parsed then return nil, "The program is not valid." end
		return parsed
	end


	function M.safe_lang(lang)
		if type(lang) ~= "string" or lang == "" or #lang > 32 then return "en" end
		local base = lang:match("^[A-Za-z]+")
		if not base or #base < 2 or #base > 3 then return "en" end
		local rest = lang:sub(#base + 1)
		while rest ~= "" do
			local sub = rest:match("^[-_]([A-Za-z0-9]+)")
			if not sub or #sub < 1 or #sub > 8 then return "en" end
			rest = rest:sub(#sub + 2)
		end
		return lang
	end

	function M.resolve_lang(lang)
		if resolve_language then return resolve_language(lang) end
		return "en"
	end

	function M.link(base, code, lang, name, key)
		if code ~= nil and (type(code) ~= "string" or code == "") then return nil end
		if key ~= nil and (type(key) ~= "string" or key == "") then return nil end
		local prefix = tostring(base or "") .. "#"
		local tail = "l=" .. M.safe_lang(lang or "en")
			.. "&n=" .. percent_encode(tostring(name or ""))
		if key then tail = tail .. "&t=" .. key end
		local function make(include_code)
			local url = prefix .. (include_code and ("p=" .. code .. "&") or "") .. tail
			if #url > 2000 then return nil end
			return url
		end
		if code ~= nil then
			local url = make(true)
			if url then return url end
			if key then return make(false) end
			return nil
		end
		return make(false)
	end

	return M
end
