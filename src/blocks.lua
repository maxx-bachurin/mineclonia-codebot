-- SPDX-License-Identifier: GPL-3.0-or-later
local M = {}

M.LIMITS = {
	max_nodes = 500,
	max_depth = 16,
	max_text = 256,
	max_name = 32,
	max_number = 1e9,
}

local function is_finite(n)
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

M.is_finite = is_finite

function M.parse_number(s)
	if type(s) ~= "string" or s == "" then return nil end
	local mantissa = s
	local epos = s:find("[eE]")
	if epos then
		mantissa = s:sub(1, epos - 1)
		local exponent = s:sub(epos)
		if not exponent:match("^[eE][+-]?%d+$") then return nil end
		if mantissa:find("[eE]") then return nil end
	end
	if not (mantissa:match("^[+-]?%d+%.?%d*$") or mantissa:match("^[+-]?%.%d+$")) then
		return nil
	end
	local n = tonumber(s)
	if not is_finite(n) then return nil end
	return n
end

M.CATEGORIES = {"motion", "actions", "control", "sensors", "operators", "variables"}

local function lit(t, v)
	return {type = t, fields = {value = v}}
end

local function num_default(v)
	return function() return lit("num", v) end
end

local function text_default(v)
	return function() return lit("text", v) end
end

local function bool_default(v)
	return function() return lit("bool", v and "true" or "false") end
end

local function item_default(v)
	return function() return lit("item", v) end
end

local function field(name, kind, default, values)
	return {name = name, kind = kind, values = values, default = default}
end

local function arg(name, typ, default)
	return {name = name, type = typ, default = default}
end

local DIRS = {"forward", "back", "left", "right", "up", "down"}
local SIDES = {"left", "right"}
local COMPASS = {"north", "east", "south", "west"}
local TARGETS = {"mobs", "players", "owner"}
local AXES = {"x", "y", "z"}
local BOOLS = {"true", "false"}
local ARITH_OPS = {"+", "-", "*", "/", "%"}
local COMPARE_OPS = {"=", "~=", "<", ">", "<=", ">="}
local LOGIC_OPS = {"and", "or"}

local defs = {}
local list = {}

local function def(typ, kind, category, output, fields, args, body, else_body)
	local d = {
		type = typ,
		kind = kind,
		category = category,
		output = output,
		fields = fields or {},
		args = args or {},
		body = body or false,
		else_body = else_body or false,
	}
	defs[typ] = d
	list[#list + 1] = typ
end

def("move", "stmt", "motion", nil,
	{field("dir", "enum", "forward", DIRS)},
	{arg("n", "num", num_default(1))})

def("turn", "stmt", "motion", nil,
	{field("side", "enum", "left", SIDES)}, nil)

def("face", "stmt", "motion", nil,
	{field("compass", "enum", "north", COMPASS)}, nil)

def("come", "stmt", "motion", nil, nil, nil)

def("approach", "stmt", "motion", nil,
	{field("target", "enum", "mobs", TARGETS)}, nil)

def("dig", "stmt", "actions", nil,
	{field("dir", "enum", "forward", DIRS)}, nil)

def("place", "stmt", "actions", nil,
	{field("dir", "enum", "forward", DIRS)}, nil)

def("collect", "stmt", "actions", nil, nil, nil)

def("drop", "stmt", "actions", nil,
	{field("dir", "enum", "forward", DIRS)},
	{arg("n", "num", num_default(1))})

def("select", "stmt", "actions", nil, nil,
	{arg("slot", "num", num_default(1))})

def("attack", "stmt", "actions", nil,
	{field("target", "enum", "mobs", TARGETS)}, nil)

def("till", "stmt", "actions", nil,
	{field("dir", "enum", "down", DIRS)}, nil)

def("put", "stmt", "actions", nil,
	{field("dir", "enum", "forward", DIRS)},
	{arg("n", "num", num_default(1))})

def("take", "stmt", "actions", nil,
	{field("dir", "enum", "forward", DIRS)},
	{arg("n", "num", num_default(1))})

def("say", "stmt", "actions", nil, nil,
	{arg("text", "any", text_default("Hello"))})

def("wait", "stmt", "control", nil, nil,
	{arg("sec", "num", num_default(1))})

def("repeat", "stmt", "control", nil, nil,
	{arg("n", "num", num_default(10))}, true, false)

def("forever", "stmt", "control", nil, nil, nil, true, false)

def("while", "stmt", "control", nil, nil,
	{arg("cond", "bool", bool_default(true))}, true, false)

def("if", "stmt", "control", nil, nil,
	{arg("cond", "bool", bool_default(true))}, true, false)

def("if_else", "stmt", "control", nil, nil,
	{arg("cond", "bool", bool_default(true))}, true, true)

def("stop", "stmt", "control", nil, nil, nil)

def("set_var", "stmt", "variables", nil,
	{field("name", "name", "x")},
	{arg("value", "any", num_default(0))})

def("change_var", "stmt", "variables", nil,
	{field("name", "name", "x")},
	{arg("by", "num", num_default(1))})

def("num", "reporter", "literal", "num",
	{field("value", "number", 0)}, nil)

def("text", "reporter", "literal", "text",
	{field("value", "text", "")}, nil)

def("item", "reporter", "literal", "item",
	{field("value", "item", "")}, nil)

def("bool", "reporter", "literal", "bool",
	{field("value", "enum", "true", BOOLS)}, nil)

def("detect", "reporter", "sensors", "bool",
	{field("dir", "enum", "forward", DIRS)}, nil)

def("block_is", "reporter", "sensors", "bool",
	{field("dir", "enum", "forward", DIRS)},
	{arg("item", "item", item_default("mcl_core:stone"))})

def("inspect", "reporter", "sensors", "item",
	{field("dir", "enum", "forward", DIRS)}, nil)

def("count", "reporter", "sensors", "num", nil,
	{arg("slot", "num", num_default(1))})

def("coord", "reporter", "sensors", "num",
	{field("axis", "enum", "x", AXES)}, nil)

def("last_ok", "reporter", "sensors", "bool", nil, nil)

def("near", "reporter", "sensors", "bool",
	{field("target", "enum", "mobs", TARGETS)},
	{arg("dist", "num", num_default(5))})

def("health", "reporter", "sensors", "num", nil, nil)

def("arith", "reporter", "operators", "num",
	{field("op", "enum", "+", ARITH_OPS)},
	{arg("a", "num", num_default(0)), arg("b", "num", num_default(0))})

def("compare", "reporter", "operators", "bool",
	{field("op", "enum", "=", COMPARE_OPS)},
	{arg("a", "any", num_default(0)), arg("b", "any", num_default(0))})

def("logic", "reporter", "operators", "bool",
	{field("op", "enum", "and", LOGIC_OPS)},
	{arg("a", "bool", bool_default(true)), arg("b", "bool", bool_default(true))})

def("not", "reporter", "operators", "bool", nil,
	{arg("a", "bool", bool_default(true))})

def("random", "reporter", "operators", "num", nil,
	{arg("a", "num", num_default(1)), arg("b", "num", num_default(10))})

def("get_var", "reporter", "variables", "any",
	{field("name", "name", "x")}, nil)

M.defs = defs
M.list = list

function M.new(typ)
	if type(typ) ~= "string" then return nil end
	local d = defs[typ]
	if not d then return nil end
	local node = {type = typ}
	if #d.fields > 0 then
		local fields = {}
		for i = 1, #d.fields do
			local fd = d.fields[i]
			fields[fd.name] = fd.default
		end
		node.fields = fields
	end
	if #d.args > 0 then
		local args = {}
		for i = 1, #d.args do
			local ad = d.args[i]
			args[ad.name] = ad.default()
		end
		node.args = args
	end
	if d.body then node.body = {} end
	if d.else_body then node.else_body = {} end
	return node
end

function M.compatible(output, slot_type)
	if output == nil or slot_type == nil then return false end
	return output == slot_type or output == "any" or slot_type == "any"
end

return M
