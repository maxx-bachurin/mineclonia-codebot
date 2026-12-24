-- SPDX-License-Identifier: GPL-3.0-or-later
return function(B, C)
local M = {}

local LIMITS = B.LIMITS
local is_finite = B.is_finite

local function program_error(msg)
	error({__codebot_program_error = true, msg = msg}, 0)
end

local function maybe_num(v)
	local t = type(v)
	if t == "number" then
		if is_finite(v) and math.abs(v) <= LIMITS.max_number then return v end
		return nil
	elseif t == "string" then
		local n = B.parse_number(v)
		if n ~= nil and math.abs(n) <= LIMITS.max_number then return n end
		return nil
	elseif t == "boolean" then
		return v and 1 or 0
	end
	return nil
end

local function to_num(v)
	local n = maybe_num(v)
	if n == nil then program_error("cannot convert to number") end
	return n
end

local function check_result(n)
	if not is_finite(n) or math.abs(n) > LIMITS.max_number then
		program_error("number out of range")
	end
	return n
end

local function to_bool(v)
	if type(v) == "boolean" then return v end
	if type(v) == "number" then return v ~= 0 end
	if type(v) == "string" then return v ~= "" end
	return true
end

local function to_text(v)
	local t = type(v)
	if t == "string" then
		return v
	elseif t == "boolean" then
		return v and "true" or "false"
	elseif t == "number" then
		if v == 0 then return "0" end
		if v == math.floor(v) then
			return string.format("%.0f", v)
		end
		return tostring(v)
	end
	return tostring(v)
end

local function truncate_text(s, max_bytes)
	if #s <= max_bytes then return s end
	local i = 1
	local len = #s
	while i <= len do
		local b = s:byte(i)
		local clen
		if b < 0x80 then
			clen = 1
		elseif b >= 0xC0 and b < 0xE0 then
			clen = 2
		elseif b >= 0xE0 and b < 0xF0 then
			clen = 3
		elseif b >= 0xF0 and b < 0xF8 then
			clen = 4
		else
			clen = 1
		end
		if i + clen - 1 > max_bytes then
			return s:sub(1, i - 1)
		end
		i = i + clen
	end
	return s:sub(1, max_bytes)
end

local function clamp_delay(delay)
	if not is_finite(delay) then return 0 end
	if delay < 0 then return 0 end
	if delay > 3600 then return 3600 end
	return delay
end

local eval

eval = function(node, state, host, budget)
	budget.n = budget.n + 1
	local typ = node.type
	local fields = node.fields or {}
	local args = node.args or {}
	if typ == "num" or typ == "text" or typ == "item" then
		return fields.value
	elseif typ == "bool" then
		return fields.value == "true"
	elseif typ == "detect" then
		return to_bool(host.sense("detect", {dir = fields.dir}))
	elseif typ == "block_is" then
		local item = to_text(eval(args.item, state, host, budget))
		return to_bool(host.sense("block_is", {dir = fields.dir, item = item}))
	elseif typ == "inspect" then
		return to_text(host.sense("inspect", {dir = fields.dir}))
	elseif typ == "count" then
		local slot = math.floor(to_num(eval(args.slot, state, host, budget)))
		return to_num(host.sense("count", {slot = slot}))
	elseif typ == "coord" then
		return to_num(host.sense("coord", {axis = fields.axis}))
	elseif typ == "last_ok" then
		return state.last_ok and true or false
	elseif typ == "near" then
		local dist = to_num(eval(args.dist, state, host, budget))
		return to_bool(host.sense("near", {target = fields.target, dist = dist}))
	elseif typ == "health" then
		return to_num(host.sense("health", {}))
	elseif typ == "arith" then
		local op = fields.op
		local a = to_num(eval(args.a, state, host, budget))
		local b = to_num(eval(args.b, state, host, budget))
		local r
		if op == "+" then
			r = a + b
		elseif op == "-" then
			r = a - b
		elseif op == "*" then
			r = a * b
		elseif op == "/" then
			if b == 0 then program_error("division by zero") end
			r = a / b
		elseif op == "%" then
			if b == 0 then program_error("modulo by zero") end
			r = a % b
		else
			error("unknown arithmetic operator", 0)
		end
		return check_result(r)
	elseif typ == "compare" then
		local op = fields.op
		local a = eval(args.a, state, host, budget)
		local b = eval(args.b, state, host, budget)
		if op == "=" or op == "~=" then
			local na = maybe_num(a)
			local nb = maybe_num(b)
			local equal
			if na ~= nil and nb ~= nil then
				equal = na == nb
			else
				equal = to_text(a) == to_text(b)
			end
			if op == "=" then return equal end
			return not equal
		end
		local na = to_num(a)
		local nb = to_num(b)
		if op == "<" then
			return na < nb
		elseif op == ">" then
			return na > nb
		elseif op == "<=" then
			return na <= nb
		elseif op == ">=" then
			return na >= nb
		end
		error("unknown comparison operator", 0)
	elseif typ == "logic" then
		local op = fields.op
		if op == "and" then
			if not to_bool(eval(args.a, state, host, budget)) then return false end
			return to_bool(eval(args.b, state, host, budget))
		elseif op == "or" then
			if to_bool(eval(args.a, state, host, budget)) then return true end
			return to_bool(eval(args.b, state, host, budget))
		end
		error("unknown logic operator", 0)
	elseif typ == "not" then
		return not to_bool(eval(args.a, state, host, budget))
	elseif typ == "random" then
		local a = math.floor(to_num(eval(args.a, state, host, budget)))
		local b = math.floor(to_num(eval(args.b, state, host, budget)))
		if a > b then a, b = b, a end
		return to_num(host.random(a, b))
	elseif typ == "get_var" then
		local v = state.vars[fields.name]
		if v == nil then return 0 end
		return v
	end
	error("unknown reporter: " .. tostring(typ), 0)
end

local function simple_action(state, host, name, argstable)
	local ok, delay = host.action(name, argstable)
	if ok == nil then
		state.delay = clamp_delay(delay)
		return "return"
	end
	state.last_ok = ok and true or false
	state.delay = clamp_delay(delay)
	state.pc = state.pc + 1
	return "return"
end

local function execute_instr(instr, state, host, budget)
	local op = instr.op
	local fields = instr.fields or {}
	local args = instr.args or {}

	if op == "move_init" then
		local n = math.floor(to_num(eval(args.n, state, host, budget)))
		if n <= 0 then
			state.last_ok = true
			state.pc = instr.skip
			return "continue"
		end
		state.stack[#state.stack + 1] = {"m", n}
		state.pc = state.pc + 1
		return "continue"
	elseif op == "move_step" then
		local ok, delay = host.action("move", {dir = fields.dir})
		if ok == nil then
			state.delay = clamp_delay(delay)
			return "return"
		end
		local success = ok and true or false
		state.last_ok = success
		state.delay = clamp_delay(delay)
		local stack = state.stack
		local top = stack[#stack]
		if not top or top[1] ~= "m" then
			error("move continuation lost", 0)
		end
		if not success then
			stack[#stack] = nil
			state.pc = state.pc + 1
		else
			local remaining = top[2] - 1
			if remaining <= 0 then
				stack[#stack] = nil
				state.pc = state.pc + 1
			else
				top[2] = remaining
			end
		end
		return "return"
	elseif op == "turn" then
		return simple_action(state, host, "turn", {side = fields.side})
	elseif op == "face" then
		return simple_action(state, host, "face", {compass = fields.compass})
	elseif op == "come" then
		return simple_action(state, host, "come", {})
	elseif op == "dig" then
		return simple_action(state, host, "dig", {dir = fields.dir})
	elseif op == "place" then
		return simple_action(state, host, "place", {dir = fields.dir})
	elseif op == "collect" then
		return simple_action(state, host, "collect", {})
	elseif op == "approach" then
		return simple_action(state, host, "approach", {target = fields.target})
	elseif op == "attack" then
		return simple_action(state, host, "attack", {target = fields.target})
	elseif op == "till" then
		return simple_action(state, host, "till", {dir = fields.dir})
	elseif op == "put" or op == "take" then
		local n = to_num(eval(args.n, state, host, budget))
		return simple_action(state, host, op, {dir = fields.dir, n = n})
	elseif op == "drop" then
		local n = math.floor(to_num(eval(args.n, state, host, budget)))
		if n < 1 then
			state.last_ok = true
			state.pc = state.pc + 1
			return "continue"
		end
		return simple_action(state, host, "drop", {dir = fields.dir, n = n})
	elseif op == "select" then
		local slot = math.floor(to_num(eval(args.slot, state, host, budget)))
		return simple_action(state, host, "select", {slot = slot})
	elseif op == "say" then
		local s = to_text(eval(args.text, state, host, budget))
		s = truncate_text(s, LIMITS.max_text)
		return simple_action(state, host, "say", {text = s})
	elseif op == "wait" then
		local sec = to_num(eval(args.sec, state, host, budget))
		if sec < 0 then sec = 0 elseif sec > 3600 then sec = 3600 end
		state.delay = sec
		state.pc = state.pc + 1
		return "return"
	elseif op == "set_var" then
		local v = eval(args.value, state, host, budget)
		state.vars[fields.name] = v
		state.pc = state.pc + 1
		return "continue"
	elseif op == "change_var" then
		local by = to_num(eval(args.by, state, host, budget))
		local name = fields.name
		local cur = state.vars[name]
		if cur == nil then cur = 0 else cur = to_num(cur) end
		local r = check_result(cur + by)
		state.vars[name] = r
		state.pc = state.pc + 1
		return "continue"
	elseif op == "repeat_enter" then
		local n = math.floor(to_num(eval(args.n, state, host, budget)))
		if n <= 0 then
			state.pc = instr.exit
			return "continue"
		end
		state.stack[#state.stack + 1] = {"r", n}
		state.pc = state.pc + 1
		return "continue"
	elseif op == "repeat_end" then
		local stack = state.stack
		local top = stack[#stack]
		if not top or top[1] ~= "r" then
			error("repeat continuation lost", 0)
		end
		local left = top[2] - 1
		if left > 0 then
			top[2] = left
			state.pc = instr.target
		else
			stack[#stack] = nil
			state.pc = state.pc + 1
		end
		return "continue"
	elseif op == "forever_end" then
		state.pc = instr.target
		return "continue"
	elseif op == "while_check" then
		if to_bool(eval(args.cond, state, host, budget)) then
			state.pc = state.pc + 1
		else
			state.pc = instr.exit
		end
		return "continue"
	elseif op == "branch" then
		if to_bool(eval(args.cond, state, host, budget)) then
			state.pc = state.pc + 1
		else
			state.pc = instr.false_target
		end
		return "continue"
	elseif op == "jump" then
		state.pc = instr.target
		return "continue"
	elseif op == "stop" then
		state.status = "done"
		state.path = ""
		state.delay = 0
		state.stack = {}
		return "return"
	end
	error("unknown instruction: " .. tostring(op), 0)
end

function M.new()
	return {
		status = "running",
		error = "",
		path = "",
		build = C.VERSION,
		vars = {},
		last_ok = true,
		delay = 0,
		pc = 1,
		stack = {},
	}
end

function M.step(code, state, host)
	if type(state) ~= "table" then return state end
	if state.status ~= "running" then return state end
	if state.build ~= C.VERSION then
		state.status = "error"
		state.error = "program belongs to another codebot version; start it again"
		state.delay = 0
		return state
	end
	if type(code) ~= "table" then code = {} end
	if type(state.vars) ~= "table" then state.vars = {} end
	if type(state.stack) ~= "table" then state.stack = {} end
	if type(state.pc) ~= "number" then state.pc = 1 end
	if state.last_ok == nil then state.last_ok = true end
	if type(state.path) ~= "string" then state.path = "" end
	if type(state.error) ~= "string" then state.error = "" end
	state.delay = 0

	local budget = {n = 0}
	while budget.n < 300 do
		local pc = state.pc
		local instr = code[pc]
		if instr == nil then
			state.status = "done"
			state.path = ""
			state.delay = 0
			state.stack = {}
			state.pc = #code + 1
			break
		end
		state.path = instr.path or state.path
		budget.n = budget.n + 1
		local ok, signal = pcall(execute_instr, instr, state, host, budget)
		if not ok then
			state.status = "error"
			state.path = instr.path or ""
			state.delay = 0
			if type(signal) == "table" and signal.__codebot_program_error then
				state.error = tostring(signal.msg)
				return state
			end
			state.error = "internal error"
			return state, tostring(signal)
		end
		if state.status ~= "running" then return state end
		if signal == "return" then return state end
	end
	return state
end

return M
end
