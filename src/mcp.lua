-- SPDX-License-Identifier: GPL-3.0-or-later
-- Minimal MCP over HTTP protocol, JSON-RPC 2.0 (spec 7.9). Pure Lua; parsing and base64 are injected.
return function(json, parse_json, decode_base64)
	local M = {}
	local NEW = "2026-07-28"
	local OLD = {"2025-11-25", "2025-06-18", "2025-03-26"}
	local SUPPORTED = {NEW, "2025-11-25", "2025-06-18", "2025-03-26"}
	local KNOWN = {[NEW] = true, ["2025-11-25"] = true, ["2025-06-18"] = true, ["2025-03-26"] = true}
	local V = "io.modelcontextprotocol/protocolVersion"
	local C = "io.modelcontextprotocol/clientCapabilities"
	local TTL = 60000
	local NULL = {}
	local HEADERS = {}

	local function encode(t)
		return json.encode(t)
	end

	local function result_body(id, result, headers)
		local body = encode({jsonrpc = "2.0", id = id, result = result})
		return 200, body, headers or HEADERS
	end

	local function error_status(code)
		if code == -32020 or code == -32022 or code == -32700 or code == -32600 or code == -32602 then return 400 end
		if code == -32601 then return 404 end
		return 400
	end

	local function error_body(id, code, message, data, status)
		local err = {code = code, message = message}
		if data ~= nil then err.data = data end
		local t = {jsonrpc = "2.0", id = id}
		if id == nil then t.id = json.null end
		t.error = err
		return status or error_status(code), encode(t), HEADERS
	end

	local function clean(v)
		if v == NULL then return nil end
		if type(v) ~= "table" then return v end
		local out = {}
		for k, val in pairs(v) do
			local c = clean(val)
			if c ~= nil then out[k] = c end
		end
		return out
	end

	local function decode_name(value)
		if type(value) ~= "string" then return nil end
		local b64 = value:match("^=%?base64%?(.-)%?=$")
		if b64 then
			if not b64:match("^[%w%+/=]*$") then return nil end
			local ok, decoded = pcall(decode_base64, b64)
			if not ok or type(decoded) ~= "string" then return nil end
			return decoded
		end
		return value
	end

	local function header_version_ok(headers, method, params, new_era)
		if new_era then
			local meta = type(params) == "table" and params._meta or nil
			if type(meta) ~= "table" then return nil, -32020 end
			local requested = meta[V]
			local header = headers["mcp-protocol-version"]
			if type(header) ~= "string" or type(requested) ~= "string" or header ~= requested then
				return nil, -32020
			end
			if not KNOWN[requested] then
				return false, -32022, {supported = SUPPORTED, requested = requested}
			end
			if meta[C] == nil then return nil, -32602 end
			if headers["mcp-method"] ~= method then return nil, -32020 end
			if method == "tools/call" then
				local expected = type(params) == "table" and params.name or nil
				local got = headers["mcp-name"]
				if type(got) ~= "string" or type(expected) ~= "string" then return nil, -32020 end
				local decoded = decode_name(got)
				if decoded ~= expected then return nil, -32020 end
			end
			return true
		end
		local header = headers["mcp-protocol-version"]
		if header ~= nil and (type(header) ~= "string" or not KNOWN[header]) then
			return nil, -32600
		end
		return true
	end

	local function call_tool(server, id, params, new_era)
		local name = params.name
		local tools = type(server.tools) == "table" and server.tools or {}
		local found = false
		for i = 1, #tools do
			if type(tools[i]) == "table" and tools[i].name == name then found = true; break end
		end
		if type(name) ~= "string" or not found then
			return error_body(id, -32602, "Unknown tool", nil, 200)
		end
		local args = params.arguments
		if args == nil then args = {} end
		local function tool_result(text, is_error)
			local r = {
				content = {{type = "text", text = text}},
				isError = is_error == true,
			}
			if new_era then r.resultType = "complete" end
			return result_body(id, r)
		end
		if type(args) ~= "table" or #args > 0 then
			return tool_result("The tool arguments must be an object.", true)
		end
		local ok, text, is_error = pcall(server.call or function() return "", true end, name, args)
		if not ok then
			return tool_result("The tool failed. Please try again.", true)
		end
		if type(text) ~= "string" then text = tostring(text or "") end
		return tool_result(text, is_error == true)
	end

	function M.answer(request, server)
		request = type(request) == "table" and request or {}
		server = type(server) == "table" and server or {}
		local headers = type(request.headers) == "table" and request.headers or {}
		local body = request.body
		if type(body) ~= "string" then
			return error_body(nil, -32700, "Parse error", nil, 400)
		end
		local okp, parsed, perr = pcall(parse_json, body, NULL, true)
		if not okp or type(perr) == "string" then
			return error_body(nil, -32700, "Parse error", nil, 400)
		end
		if body:match("^%s*%[") then
			return error_body(nil, -32600, "Invalid Request", nil, 400)
		end
		if type(parsed) ~= "table" then
			return error_body(nil, -32600, "Invalid Request", nil, 400)
		end
		if rawget(parsed, "id") == NULL then
			return error_body(nil, -32600, "Invalid Request", nil, 400)
		end
		parsed = clean(parsed)
		if type(parsed) ~= "table" then
			return error_body(nil, -32600, "Invalid Request", nil, 400)
		end
		if rawget(parsed, "jsonrpc") ~= "2.0" then
			return error_body(nil, -32600, "Invalid Request", nil, 400)
		end
		local method = parsed.method
		if type(method) ~= "string" or method == "" then
			return error_body(nil, -32600, "Invalid Request", nil, 400)
		end
		local id = parsed.id
		local has_id = rawget(parsed, "id") ~= nil
		if has_id then
			if type(id) == "number" then
				if id ~= id or id == math.huge or id == -math.huge or id ~= math.floor(id) then
					return error_body(nil, -32600, "Invalid Request", nil, 400)
				end
			elseif type(id) ~= "string" then
				return error_body(nil, -32600, "Invalid Request", nil, 400)
			end
		else
			return 202, "", HEADERS
		end
		local params = parsed.params
		if params == nil then params = {}
		elseif type(params) ~= "table" then
			return error_body(id, -32602, "Invalid params", nil, 400)
		end
		local meta = params._meta
		local new_era = method == "server/discover" or (type(meta) == "table" and meta[V] ~= nil)
		local hok, hcode, hdata = header_version_ok(headers, method, params, new_era)
		if hok ~= true then
			if hcode == -32022 then
				return error_body(id, -32022, "Unsupported protocol version", hdata, 400)
			end
			return error_body(id, hcode, hcode == -32602 and "Missing client capabilities" or "Bad MCP headers", nil, 400)
		end
		if new_era then
			if method == "server/discover" then
				return result_body(id, {
					supportedVersions = SUPPORTED,
					capabilities = {tools = {}},
					instructions = tostring(server.instructions or ""),
					_meta = {["io.modelcontextprotocol/serverInfo"] = {name = tostring(server.name or ""), version = tostring(server.version or "")}},
					resultType = "complete",
					ttlMs = TTL,
					cacheScope = "private",
				})
			elseif method == "tools/list" then
				return result_body(id, {tools = server.tools or {}, resultType = "complete", ttlMs = TTL, cacheScope = "private"})
			elseif method == "tools/call" then
				return call_tool(server, id, params, true)
			end
			return error_body(id, -32601, "Method not found", nil, 404)
		end
		if method == "initialize" then
			local asked = params.protocolVersion
			local chosen = (type(asked) == "string" and KNOWN[asked]) and asked or "2025-11-25"
			return result_body(id, {
				protocolVersion = chosen,
				capabilities = {tools = {}},
				serverInfo = {name = tostring(server.name or ""), version = tostring(server.version or "")},
				instructions = tostring(server.instructions or ""),
			})
		elseif method == "ping" then
			return result_body(id, {})
		elseif method == "tools/list" then
			return result_body(id, {tools = server.tools or {}})
		elseif method == "tools/call" then
			return call_tool(server, id, params, false)
		end
		return error_body(id, -32601, "Method not found", nil, 200)
	end

	return M
end
