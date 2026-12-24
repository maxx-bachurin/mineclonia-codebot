-- SPDX-License-Identifier: GPL-3.0-or-later
return function(B)
local M = {}

local LIMITS = B.LIMITS
local is_finite = B.is_finite

local function valid_utf8(s)
	local i = 1
	local len = #s
	while i <= len do
		local b = s:byte(i)
		if b < 0x20 then return false end
		if b < 0x80 then
			i = i + 1
		elseif b >= 0xC2 and b <= 0xDF then
			if i + 1 > len then return false end
			local b2 = s:byte(i + 1)
			if b2 < 0x80 or b2 > 0xBF then return false end
			i = i + 2
		elseif b >= 0xE0 and b <= 0xEF then
			if i + 2 > len then return false end
			local b2, b3 = s:byte(i + 1, i + 2)
			if b3 < 0x80 or b3 > 0xBF then return false end
			if b == 0xE0 then
				if b2 < 0xA0 or b2 > 0xBF then return false end
			elseif b == 0xED then
				if b2 < 0x80 or b2 > 0x9F then return false end
			else
				if b2 < 0x80 or b2 > 0xBF then return false end
			end
			i = i + 3
		elseif b >= 0xF0 and b <= 0xF4 then
			if i + 3 > len then return false end
			local b2, b3, b4 = s:byte(i + 1, i + 3)
			if b3 < 0x80 or b3 > 0xBF then return false end
			if b4 < 0x80 or b4 > 0xBF then return false end
			if b == 0xF0 then
				if b2 < 0x90 or b2 > 0xBF then return false end
			elseif b == 0xF4 then
				if b2 < 0x80 or b2 > 0x8F then return false end
			else
				if b2 < 0x80 or b2 > 0xBF then return false end
			end
			i = i + 4
		else
			return false
		end
	end
	return true
end

M.valid_utf8 = valid_utf8

local function valid_text(s, max_len)
	if type(s) ~= "string" then return false end
	if #s > max_len then return false end
	return valid_utf8(s)
end

local function deep_copy(v, memo)
	local t = type(v)
	if t ~= "table" then return v end
	if memo[v] ~= nil then return memo[v] end
	local out = {}
	memo[v] = out
	for k, val in next, v do
		out[deep_copy(k, memo)] = deep_copy(val, memo)
	end
	return out
end

function M.copy(node)
	return deep_copy(node, {})
end

function M.new()
	return {version = 1, body = {}}
end

local function find_field(def, name)
	for i = 1, #def.fields do
		if def.fields[i].name == name then return def.fields[i] end
	end
	return nil
end

local function find_arg(def, name)
	for i = 1, #def.args do
		if def.args[i].name == name then return def.args[i] end
	end
	return nil
end

local function check_field_value(fd, v)
	local kind = fd.kind
	if kind == "number" then
		if type(v) ~= "number" or not is_finite(v) or math.abs(v) > LIMITS.max_number then
			return false, "bad number"
		end
		return true
	elseif kind == "enum" then
		if type(v) ~= "string" then return false, "bad enum value" end
		local found = false
		for i = 1, #fd.values do
			if fd.values[i] == v then found = true; break end
		end
		if not found then return false, "bad enum value" end
		return true
	elseif kind == "text" or kind == "item" then
		if not valid_text(v, LIMITS.max_text) then return false, "bad " .. kind end
		return true
	elseif kind == "name" then
		if not valid_text(v, LIMITS.max_name) or #v == 0 then
			return false, "bad name"
		end
		return true
	end
	return false, "unknown field kind"
end

local function validate_root(root)
	local seen = {}
	local node_count = 0

	local function fail(msg, path)
		error({__codebot_validate = true, msg = msg, path = path or ""}, 0)
	end

	local check_list, check_node

	check_node = function(node, path, depth, expect_kind)
		if type(node) ~= "table" then fail("node must be a table", path) end
		if seen[node] then fail("shared or cyclic table", path) end
		seen[node] = true
		if depth > LIMITS.max_depth then fail("max depth exceeded", path) end
		node_count = node_count + 1
		if node_count > LIMITS.max_nodes then fail("max nodes exceeded", path) end
		local typ = rawget(node, "type")
		if type(typ) ~= "string" then fail("missing or bad type", path) end
		local def = B.defs[typ]
		if not def then fail("unknown block type", path) end
		if def.kind ~= expect_kind then fail("wrong block kind", path) end

		local has_fields = #def.fields > 0
		local has_args = #def.args > 0
		local allowed = {type = true}
		if has_fields then allowed.fields = true end
		if has_args then allowed.args = true end
		if def.body then allowed.body = true end
		if def.else_body then allowed.else_body = true end
		for k in next, node do
			if type(k) ~= "string" or not allowed[k] then
				fail("unknown key in node", path)
			end
		end

		if has_fields then
			local fields = rawget(node, "fields")
			if type(fields) ~= "table" then fail("missing fields", path) end
			if seen[fields] then fail("shared or cyclic table", path) end
			seen[fields] = true
			for k in next, fields do
				if type(k) ~= "string" or not find_field(def, k) then
					fail("unknown field", path)
				end
			end
			for i = 1, #def.fields do
				local fd = def.fields[i]
				local v = rawget(fields, fd.name)
				if v == nil then fail("missing field " .. fd.name, path) end
				local ok, msg = check_field_value(fd, v)
				if not ok then fail(msg, path) end
			end
		end

		if has_args then
			local args = rawget(node, "args")
			if type(args) ~= "table" then fail("missing args", path) end
			if seen[args] then fail("shared or cyclic table", path) end
			seen[args] = true
			for k in next, args do
				if type(k) ~= "string" or not find_arg(def, k) then
					fail("unknown arg", path)
				end
			end
			for i = 1, #def.args do
				local ad = def.args[i]
				local child = rawget(args, ad.name)
				if child == nil then fail("missing arg " .. ad.name, path) end
				local cpath = path .. ".args." .. ad.name
				local cdef = check_node(child, cpath, depth + 1, "reporter")
				if not B.compatible(cdef.output, ad.type) then
					fail("incompatible arg type", cpath)
				end
			end
		end

		if def.body then
			local body = rawget(node, "body")
			if body == nil then fail("missing body", path) end
			check_list(body, path .. ".body", depth + 1, "stmt")
		end
		if def.else_body then
			local else_body = rawget(node, "else_body")
			if else_body == nil then fail("missing else_body", path) end
			check_list(else_body, path .. ".else_body", depth + 1, "stmt")
		end
		return def
	end

	check_list = function(list, path, depth, expect_kind)
		if type(list) ~= "table" then fail("expected a list", path) end
		if seen[list] then fail("shared or cyclic table", path) end
		seen[list] = true
		local count = 0
		local max = 0
		for k in next, list do
			if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then
				fail("bad list key", path)
			end
			if k > max then max = k end
			count = count + 1
		end
		if count ~= max then fail("list has holes", path) end
		if max > LIMITS.max_nodes then fail("max nodes exceeded", path) end
		for i = 1, max do
			check_node(list[i], path .. "." .. i, depth, expect_kind)
		end
	end

	local ok, err = pcall(function()
		local p = root
		if type(p) ~= "table" then fail("program must be a table", "") end
		if seen[p] then fail("cyclic program", "") end
		seen[p] = true
		for k in next, p do
			if k ~= "version" and k ~= "body" then fail("unknown program key", "") end
		end
		if rawget(p, "version") ~= 1 then fail("bad version", "version") end
		local body = rawget(p, "body")
		if body == nil then fail("missing body", "body") end
		check_list(body, "body", 1, "stmt")
		return true
	end)

	if ok then return true, nil, nil end
	if type(err) == "table" and err.__codebot_validate then
		return false, err.msg, err.path
	end
	return false, tostring(err), ""
end

function M.validate(p)
	local ok, msg, path = validate_root(p)
	if ok then return true end
	return false, msg, path
end

local function restore_bodies(root)
	if type(root) ~= "table" then return end
	if rawget(root, "body") == nil then root.body = {} end
	local seen = {}
	local function walk(t)
		if type(t) ~= "table" or seen[t] then return end
		seen[t] = true
		local typ = rawget(t, "type")
		local def = type(typ) == "string" and B.defs[typ] or nil
		if def then
			if def.body and rawget(t, "body") == nil then t.body = {} end
			if def.else_body and rawget(t, "else_body") == nil then t.else_body = {} end
		end
		for k, v in next, t do
			if type(v) == "table" then walk(v) end
		end
	end
	walk(root)
end

function M.from_table(t)
	if type(t) ~= "table" then return nil, "program must be a table" end
	restore_bodies(t)
	local good, msg = M.validate(t)
	if not good then return nil, msg end
	return t
end

function M.to_json(p)
	local c = M.json
	if type(c) ~= "table" or type(c.encode) ~= "function" then return nil end
	local ok, res = pcall(c.encode, p)
	if not ok then return nil end
	return res
end

function M.from_json(s)
	local c = M.json
	if type(c) ~= "table" or type(c.decode) ~= "function" then
		return nil, "json codec is not configured"
	end
	if type(s) ~= "string" then return nil, "expected a JSON string" end
	local ok, parsed, derr = pcall(c.decode, s)
	if not ok then return nil, tostring(parsed) end
	if parsed == nil then return nil, tostring(derr or "invalid JSON") end
	if type(parsed) ~= "table" then return nil, "program must be a JSON object" end
	return M.from_table(parsed)
end

return M
end
