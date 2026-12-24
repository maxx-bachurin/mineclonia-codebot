-- SPDX-License-Identifier: GPL-3.0-or-later
-- Short form of programs for small models (spec 7.9). Pure Lua.
return function(B, P)
	local M = {}
	local LIMITS = B.LIMITS
	local LIST_MT = {__codebot_json_list = true}

	local function new_list(t)
		return setmetatable(t or {}, LIST_MT)
	end

	local function fail(msg, path)
		error({__short_error = true, msg = msg, path = path or ""}, 0)
	end

	local function describe(kind)
		if kind == "num" then return "number" end
		if kind == "bool" then return "true or false" end
		if kind == "text" then return "text" end
		if kind == "item" then return "block or item name" end
		if kind == "any" then return "a value" end
		return tostring(kind)
	end

	local function find_field(def, name)
		for i = 1, #def.fields do
			if def.fields[i].name == name then return def.fields[i] end
		end
	end

	local function valid_text(s, max_len)
		return type(s) == "string" and #s <= max_len and P.valid_utf8(s)
	end

	local function check_field(fd, v, path)
		local kind = fd.kind
		if kind == "number" then
			if type(v) ~= "number" or not B.is_finite(v) or math.abs(v) > LIMITS.max_number then
				fail(fd.name .. " must be a number", path)
			end
		elseif kind == "enum" then
			if type(v) ~= "string" then
				fail(fd.name .. " must be one of: " .. table.concat(fd.values, ", "), path)
			end
			local found = false
			for i = 1, #fd.values do if fd.values[i] == v then found = true; break end end
			if not found then
				fail(fd.name .. " must be one of: " .. table.concat(fd.values, ", "), path)
			end
		elseif kind == "text" then
			if not valid_text(v, LIMITS.max_text) then
				fail(fd.name .. " must be valid text", path)
			end
		elseif kind == "item" then
			if not valid_text(v, LIMITS.max_text) then
				fail(fd.name .. " must be a block or item name", path)
			end
		elseif kind == "name" then
			if not valid_text(v, LIMITS.max_name) or #v == 0 then
				fail(fd.name .. " must be a name", path)
			end
		end
		return v
	end

	local function field_names(def)
		local names = {}
		for i = 1, #def.fields do names[#names + 1] = def.fields[i].name end
		for i = 1, #def.args do names[#names + 1] = def.args[i].name end
		return table.concat(names, ", ")
	end

	local function list_count(value, path)
		if type(value) ~= "table" then fail("must be a list", path) end
		local n, count = 0, 0
		for k in next, value do
			if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then
				fail("must be a list", path)
			end
			count = count + 1
			if k > n then n = k end
		end
		if count ~= n then fail("list has holes", path) end
		return n
	end

	local function make_literal(kind, value, path, state)
		state.nodes = state.nodes + 1
		if state.nodes > LIMITS.max_nodes then fail("too many blocks", path) end
		if kind == "num" then
			if type(value) ~= "number" then fail("must be a number", path) end
			if not B.is_finite(value) or math.abs(value) > LIMITS.max_number then
				fail("must be a number no larger than " .. tostring(LIMITS.max_number), path)
			end
			return {type = "num", fields = {value = value}}, "num"
		elseif kind == "bool" then
			if type(value) ~= "boolean" then fail("must be true or false", path) end
			return {type = "bool", fields = {value = value and "true" or "false"}}, "bool"
		elseif kind == "item" then
			if type(value) ~= "string" then fail("must be a block or item name", path) end
			if not valid_text(value, LIMITS.max_text) then fail("item name is too long or not valid UTF-8", path) end
			return {type = "item", fields = {value = value}}, "item"
		elseif kind == "text" then
			if type(value) ~= "string" then fail("must be text", path) end
			if not valid_text(value, LIMITS.max_text) then fail("text is too long or not valid UTF-8", path) end
			return {type = "text", fields = {value = value}}, "text"
		end
		fail("unknown value kind", path)
	end

	local from_block

	local function from_value(value, path, expect, state)
		if type(value) == "table" then
			local node, out = from_block(value, path, "reporter", state)
			if not B.compatible(out, expect) then
				fail("expected " .. describe(expect) .. ", got " .. describe(out), path)
			end
			return node, out
		end
		if expect == "num" then
			if type(value) ~= "number" then fail("must be a number", path) end
			return make_literal("num", value, path, state)
		elseif expect == "bool" then
			if type(value) ~= "boolean" then fail("must be true or false", path) end
			return make_literal("bool", value, path, state)
		elseif expect == "item" then
			if type(value) ~= "string" then fail("must be a block or item name", path) end
			return make_literal("item", value, path, state)
		elseif expect == "text" then
			if type(value) ~= "string" then fail("must be text", path) end
			return make_literal("text", value, path, state)
		end
		if type(value) == "number" then return make_literal("num", value, path, state)
		elseif type(value) == "string" then return make_literal("text", value, path, state)
		elseif type(value) == "boolean" then return make_literal("bool", value, path, state)
		end
		fail("expected a value", path)
	end

	from_block = function(value, path, expect_kind, state)
		if type(value) ~= "table" then fail("a block must be an object", path) end
		local typ = rawget(value, "type")
		if type(typ) ~= "string" or typ == "" then fail("block has no type", path) end
		local def = B.defs[typ]
		if not def then fail("unknown type: " .. typ, path) end
		if expect_kind == "stmt" and def.kind ~= "stmt" then
			fail(typ .. " is not a statement", path)
		elseif expect_kind == "reporter" and def.kind ~= "reporter" then
			fail(typ .. " gives nothing in an input", path)
		end
		if state.stack[value] then fail("cyclic block", path) end
		state.nodes = state.nodes + 1
		if state.nodes > LIMITS.max_nodes then fail("too many blocks", path) end
		state.depth = state.depth + 1
		if state.depth > LIMITS.max_depth then fail("blocks are nested too deeply", path) end
		state.stack[value] = true

		local allowed = {type = true}
		for i = 1, #def.fields do allowed[def.fields[i].name] = true end
		for i = 1, #def.args do allowed[def.args[i].name] = true end
		if def.body then allowed.body = true end
		if def.else_body then allowed.else_body = true end
		for k in next, value do
			if type(k) ~= "string" or not allowed[k] then
				fail("unknown name '" .. tostring(k) .. "' for " .. typ .. "; use: " .. field_names(def), path .. "." .. tostring(k))
			end
		end

		local node = {type = typ}
		if #def.fields > 0 then
			local fields = {}
			for i = 1, #def.fields do
				local fd = def.fields[i]
				local raw = rawget(value, fd.name)
				if raw == nil then raw = fd.default end
				if typ == "bool" and fd.name == "value" and type(raw) == "boolean" then
					raw = raw and "true" or "false"
				end
				fields[fd.name] = check_field(fd, raw, path .. "." .. fd.name)
			end
			node.fields = fields
		end
		if #def.args > 0 then
			local args = {}
			for i = 1, #def.args do
				local ad = def.args[i]
				local apath = path .. "." .. ad.name
				local raw = rawget(value, ad.name)
				if raw == nil then
					args[ad.name] = ad.default()
					state.nodes = state.nodes + 1
					if state.nodes > LIMITS.max_nodes then fail("too many blocks", apath) end
				else
					local child, out = from_value(raw, apath, ad.type, state)
					if not B.compatible(out, ad.type) then
						fail("expected " .. describe(ad.type) .. ", got " .. describe(out), apath)
					end
					args[ad.name] = child
				end
			end
			node.args = args
		end
		local function body_list(raw, bpath)
			if raw == nil then return new_list({}) end
			local n = list_count(raw, bpath)
			local out = new_list({})
			for i = 1, n do
				out[i] = from_block(raw[i], bpath .. "." .. tostring(i), "stmt", state)
			end
			return out
		end
		if def.body then node.body = body_list(rawget(value, "body"), path .. ".body") end
		if def.else_body then node.else_body = body_list(rawget(value, "else_body"), path .. ".else_body") end

		state.stack[value] = nil
		state.depth = state.depth - 1
		return node, def.output
	end

	function M.from(value)
		local ok, res, msg, path = pcall(function()
			if type(value) ~= "table" then fail("program must be a list", "") end
			local body = value
			local prefix = ""
			if rawget(value, "body") ~= nil and rawget(value, "type") == nil then
				for k in next, value do
					if k ~= "body" and k ~= "version" then fail("unknown key '" .. tostring(k) .. "'", tostring(k)) end
				end
				if rawget(value, "version") ~= nil and rawget(value, "version") ~= 1 then fail("bad version", "version") end
				body = rawget(value, "body")
				prefix = "body"
			else
				list_count(value, "")
			end
			local n = list_count(body, prefix)
			local state = {stack = {}, nodes = 0, depth = 0}
			local list = new_list({})
			for i = 1, n do
				local p = prefix == "" and tostring(i) or (prefix .. "." .. tostring(i))
				list[i] = from_block(body[i], p, "stmt", state)
			end
			local program = {version = 1, body = list}
			local good, verr, vpath = P.validate(program)
			if not good then
				fail(verr or "invalid program", vpath or "")
			end
			return program
		end)
		if ok then return res end
		if type(res) == "table" and res.__short_error then
			return nil, res.msg, res.path
		end
		return nil, tostring(res), ""
	end

	local function to_block(node, expected, stack)
		local typ = node.type
		local obj = {type = typ}
		if typ == "num" then return node.fields.value end
		if typ == "text" then return node.fields.value end
		if typ == "bool" then return node.fields.value == "true" end
		if typ == "item" and expected == "item" then return node.fields.value end
		local def = B.defs[typ]
		if not def then return obj end
		for i = 1, #def.fields do
			local fd = def.fields[i]
			obj[fd.name] = node.fields[fd.name]
		end
		for i = 1, #def.args do
			local ad = def.args[i]
			local child = node.args[ad.name]
			if type(child) == "table" then
				obj[ad.name] = to_block(child, ad.type, stack)
			end
		end
		local function to_list(list)
			local out = new_list({})
			for i = 1, #(list or {}) do
				local child = list[i]
				if type(child) == "table" then out[i] = to_block(child, "stmt", stack) end
			end
			return out
		end
		if def.body then obj.body = to_list(node.body) end
		if def.else_body then obj.else_body = to_list(node.else_body) end
		return obj
	end

	function M.to(program)
		local out = new_list({})
		if type(program) ~= "table" or type(program.body) ~= "table" then return out end
		local stack = {}
		for i = 1, #program.body do
			local node = program.body[i]
			if type(node) == "table" then out[i] = to_block(node, "stmt", stack) end
		end
		return out
	end

	return M
end
