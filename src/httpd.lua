-- SPDX-License-Identifier: GPL-3.0-or-later
-- A very small HTTP/1.1 responder for the local web page (spec 7.6). Pure Lua.
local M = {}

local MAX_HEAD = 8192
local MAX_BODY = 262144
local CSP = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
	.. "img-src 'self' data:; media-src 'self'; connect-src 'self'; font-src 'self'; "
	.. "frame-ancestors 'none'; base-uri 'none'; form-action 'none'"

local REASONS = {
	[200] = "OK", [202] = "Accepted", [400] = "Bad Request", [401] = "Unauthorized",
	[403] = "Forbidden", [404] = "Not Found", [405] = "Method Not Allowed",
	[413] = "Payload Too Large", [415] = "Unsupported Media Type",
	[429] = "Too Many Requests", [431] = "Request Header Fields Too Large",
	[500] = "Internal Server Error", [503] = "Service Unavailable",
}

local function valid_header_name(name)
	return type(name) == "string" and #name > 0 and name:match("^[%w!#$%%&'*+%.%^_`|~%-]+$") ~= nil
end

local function valid_header_value(value)
	if type(value) ~= "string" then return false end
	for i = 1, #value do
		local b = value:byte(i)
		if b < 0x20 or b == 0x7F then return false end
	end
	return true
end

local function respond(code, body, kind, extra)
	body = body or ""
	kind = kind or "text/plain; charset=utf-8"
	local head = {
		"HTTP/1.1 " .. tostring(code) .. " " .. (REASONS[code] or "Error"),
		"Content-Type: " .. kind,
		"Content-Length: " .. tostring(#body),
		"Connection: close",
		"X-Content-Type-Options: nosniff",
		"Referrer-Policy: no-referrer",
		"Cache-Control: no-store",
		"Content-Security-Policy: " .. CSP,
	}
	if extra ~= nil then
		if type(extra) ~= "table" then return nil end
		for name, value in pairs(extra) do
			if not valid_header_name(name) or not valid_header_value(value) then return nil end
			head[#head + 1] = name .. ": " .. value
		end
	end
	return table.concat(head, "\r\n") .. "\r\n\r\n" .. body
end

local function error_response(code)
	return respond(code, REASONS[code] or "Error")
end

local function has_control(s, allow_tab)
	for i = 1, #s do
		local b = s:byte(i)
		if (b < 0x20 or b == 0x7F) and not (allow_tab and b == 9) then return true end
	end
	return false
end

local function parse_content_length(raw)
	if type(raw) ~= "string" or not raw:match("^%d+$") then return nil, 400 end
	local digits = raw:gsub("^0+", "")
	if digits == "" then digits = "0" end
	if #digits > 6 then return nil, 413 end
	local n = tonumber(digits)
	if not n then return nil, 400 end
	if n > MAX_BODY then return nil, 413 end
	return n
end

local function parse_ipv4(ip)
	if type(ip) ~= "string" then return nil end
	local a, b, c, d = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	if not a then return nil end
	local function oct(s)
		if #s > 1 and s:sub(1, 1) == "0" then return nil end
		local n = tonumber(s)
		if not n or n < 0 or n > 255 then return nil end
		return n
	end
	a, b, c, d = oct(a), oct(b), oct(c), oct(d)
	if not a or not b or not c or not d then return nil end
	return a, b, c, d
end

local function near(ip, mode)
	if mode ~= "off" and mode ~= "tailscale" and mode ~= "network" then return false end
	local a, b = parse_ipv4(ip)
	if not a then return false end
	if a == 127 then return true end
	if mode == "off" then return false end
	if a == 100 and b >= 64 and b <= 127 then return true end
	if mode == "tailscale" then return false end
	if a == 10 then return true end
	if a == 172 and b >= 16 and b <= 31 then return true end
	if a == 192 and b == 168 then return true end
	if a == 169 and b == 254 then return true end
	return false
end

M.near = near

local function handle(data, server)
	-- Find the end of the head. A huge incomplete head is already too large.
	local sep = data:find("\r\n\r\n", 1, true)
	if not sep then
		if #data > MAX_HEAD then return error_response(431) end
		return nil
	end
	local head = data:sub(1, sep - 1)
	if #head > MAX_HEAD then return error_response(431) end

	local lines = {}
	local at = 1
	while true do
		local e = head:find("\r\n", at, true)
		if e then
			lines[#lines + 1] = head:sub(at, e - 1)
			at = e + 2
		else
			lines[#lines + 1] = head:sub(at)
			break
		end
	end
	local request_line = lines[1]
	if type(request_line) ~= "string" or request_line == "" or has_control(request_line) then
		return error_response(400)
	end
	local method, target, version = request_line:match("^(%u+) (%S+) (HTTP/1%.1)$")
	if not method or not target or not version then return error_response(400) end
	if target:sub(1, 1) ~= "/" then return error_response(400) end
	local raw_path = target:match("^([^?]*)") or target

	local headers = {}
	for i = 2, #lines do
		local line = lines[i]
		if line == "" or has_control(line, true) then return error_response(400) end
		local name, value = line:match("^([^:]+):(.*)$")
		if not name or name == "" or not name:match("^[%w!#$%%&'*+%.%^_`|~%-]+$") then
			return error_response(400)
		end
		local lower = name:lower()
		if headers[lower] ~= nil then return error_response(400) end
		value = value:gsub("^[ \t]+", ""):gsub("[ \t]+$", "")
		headers[lower] = value
	end

	if headers["transfer-encoding"] ~= nil then return error_response(400) end
	local cl = nil
	if headers["content-length"] ~= nil then
		local why
		cl, why = parse_content_length(headers["content-length"])
		if not cl then return error_response(why) end
	end

	if method ~= "GET" and method ~= "POST" and not (method == "DELETE" and raw_path == "/mcp") then
		return error_response(405)
	end

	local port = tostring(server.port or "")
	local host = headers["host"]
	if type(host) ~= "string" then return error_response(403) end
	local host_lower = host:lower()
	local allowed_host = host_lower == "127.0.0.1:" .. port or host_lower == "localhost:" .. port
	if not allowed_host and (server.share == "tailscale" or server.share == "network") then
		local ip, hport = host_lower:match("^([^:]+):(%d+)$")
		if ip and hport == port and near(ip, server.share) then allowed_host = true end
	end
	if not allowed_host then return error_response(403) end

	if raw_path == "/mcp" then
		if method ~= "POST" then
			local r = respond(405, REASONS[405], "text/plain; charset=utf-8", {["Allow"] = "POST"})
			return r or error_response(500)
		end
		local ctype = headers["content-type"]
		if type(ctype) ~= "string" then return error_response(415) end
		local media = (ctype:match("^([^;]*)") or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
		if media ~= "application/json" then return error_response(415) end
		local origin = headers["origin"]
		if origin ~= nil and (type(origin) ~= "string" or origin:lower() ~= "http://" .. host_lower) then
			return error_response(403)
		end
		if cl == nil then return error_response(400) end
		local body = data:sub(sep + 4)
		if #body < cl then return nil end
		local payload = body:sub(1, cl)
		local mcp = type(server.mcp) == "function" and server.mcp or nil
		if not mcp then return error_response(404) end
		local ok, status, rbody, rheaders = pcall(mcp, {method = method, path = "/mcp", headers = headers, body = payload})
		if not ok then return error_response(500) end
		if type(status) ~= "number" or status < 100 or status > 599 then return error_response(500) end
		if rbody == nil then rbody = "" end
		if type(rbody) ~= "string" then return error_response(500) end
		local r = respond(status, rbody, "application/json", rheaders)
		return r or error_response(500)
	end

	if method == "GET" then
		local path = target:match("^([^?]*)") or target
		local file = type(server.files) == "table" and server.files[path] or nil
		if type(file) == "table" then
			local kind = file.kind or file[1]
			local data = file.data or file[2]
			if type(kind) == "string" and type(data) == "string" then
				return respond(200, data, kind)
			end
		end
		return error_response(404)
	end

	local path = target:match("^([^?]*)") or target
	if path ~= "/api" then return error_response(404) end

	local origin = headers["origin"]
	if type(origin) ~= "string" or origin:lower() ~= "http://" .. host_lower then
		return error_response(403)
	end

	local ctype = headers["content-type"]
	if type(ctype) ~= "string" then return error_response(415) end
	local media = (ctype:match("^([^;]*)") or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
	if media ~= "application/json" then return error_response(415) end

	if cl == nil then return error_response(400) end
	local body = data:sub(sep + 4)
	if #body < cl then return nil end
	local payload = body:sub(1, cl)

	local api = type(server.api) == "function" and server.api or nil
	if not api then return error_response(500) end
	local ok, result = pcall(api, payload)
	if not ok then return error_response(500) end
	if type(result) ~= "string" then result = tostring(result or "") end
	return respond(200, result, "application/json")
end

function M.answer(data, server, log)
	local ok, result = pcall(function()
		if type(data) ~= "string" then data = tostring(data or "") end
		if type(server) ~= "table" then server = {} end
		return handle(data, server)
	end)
	if not ok then
		if type(log) == "function" then pcall(log, result) end
		return error_response(500)
	end
	return result
end

return M
