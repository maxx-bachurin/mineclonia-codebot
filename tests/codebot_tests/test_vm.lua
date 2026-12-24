return function(T)
local B, P, C, V = codebot.blocks, codebot.program, codebot.compiler, codebot.vm
local test, eq, ok = T.test, T.eq, T.ok

local function lit(v)
	if type(v) == "table" then return v end
	if type(v) == "boolean" then return {type = "bool", fields = {value = tostring(v)}} end
	return {type = type(v) == "number" and "num" or "text", fields = {value = v}}
end
-- N("move", {dir="up"}, {n=3}, body, else_body)
local function N(t, fields, args, body, else_body)
	local n = B.new(t)
	for k, v in pairs(fields or {}) do n.fields[k] = v end
	for k, v in pairs(args or {}) do n.args[k] = lit(v) end
	if body then n.body = body end
	if else_body then n.else_body = else_body end
	return n
end
local function var(name) return N("get_var", {name = name}) end
local function set(name, v) return N("set_var", {name = name}, {value = v}) end

local function new_host(over)
	local h = {log = {}}
	function h.action(name, args)
		h.log[#h.log + 1] = name .. ":" .. tostring(args.dir or args.side or args.compass
			or args.slot or args.text or "") .. (args.n and "x" .. args.n or "")
		if over and over.action then return over.action(name, args, #h.log) end
		return true, 0.25
	end
	function h.sense(name, args)
		if over and over.sense then return over.sense(name, args) end
		return 0
	end
	function h.random(a, b)
		h.rand = {a, b}
		return a
	end
	return h
end

local function run(body, over, opts)
	opts = opts or {}
	local p = {version = 1, body = body}
	local valid, msg, path = P.validate(p)
	ok(valid, "test program valid: " .. tostring(msg) .. " @" .. tostring(path))
	local code, st, h = C.compile(p), V.new(), new_host(over)
	local steps = 0
	while st.status == "running" and steps < (opts.max or 2000) do
		local before = #h.log
		V.step(code, st, h)
		steps = steps + 1
		ok(#h.log - before <= 1, "at most one action per step")
		if opts.json then st = core.parse_json(core.write_json(st)) end
	end
	return st, h, steps
end
local function value_of(expr, over)
	local st = run({set("r", expr)}, over)
	eq(st.status, "done", "status, error=" .. tostring(st.error))
	return st.vars.r
end
local function fails(body, path, over)
	local st = run(body, over)
	eq(st.status, "error"); eq(type(st.error), "string"); eq(st.path, path or "body.1")
end

test("vm: initial state", function()
	local st = V.new()
	eq({st.status, st.last_ok, st.delay, st.vars}, {"running", true, 0, {}})
	eq(run({}).status, "done", "empty program")
end)

test("vm: actions", function()
	local st, h = run({N("move", {dir = "up"}), N("turn", {side = "right"}),
		N("face", {compass = "west"}), N("come"), N("dig"), N("place", {dir = "down"}), N("collect"),
		N("drop", {dir = "back"}, {n = 2.9}), N("select", nil, {slot = 3.7}), N("say", nil, {text = 4})})
	eq(st.status, "done")
	eq(h.log, {"move:up", "turn:right", "face:west", "come:", "dig:forward", "place:down",
		"collect:", "drop:backx2", "select:3", "say:4"})
end)

test("vm: delay", function()
	local p = {version = 1, body = {N("dig"), N("wait", nil, {sec = 2}), N("wait", nil, {sec = 9999}),
		N("wait", nil, {sec = -5}), set("x", 1)}}
	local code, st, h = C.compile(p), V.new(), new_host()
	local seen = {}
	for i = 1, 5 do V.step(code, st, h); seen[i] = st.delay end
	eq(seen, {0.25, 2, 3600, 0, 0})
end)

test("vm: move count", function()
	local _, h = run({N("move", nil, {n = 3.8})}); eq(#h.log, 3)
	local st
	st, h = run({N("dig"), N("move", nil, {n = 0})}, {action = function() return false, 0 end})
	eq(#h.log, 1); eq(st.last_ok, true)
	st, h = run({N("move", nil, {n = 5}), N("come")}, {action = function(name, _, i)
		return name == "come" or i < 2, 0 end})
	eq(h.log, {"move:forward", "move:forward", "come:"}); eq(st.status, "done")
	_, h = run({N("repeat", nil, {n = 2}, {N("move", nil, {n = 2}), N("dig")})},
		{action = function() return false, 0 end})
	eq(h.log, {"move:forward", "dig:forward", "move:forward", "dig:forward"}, "early exit keeps outer loop")
end)

test("vm: drop nothing", function()
	local st, h = run({N("drop", nil, {n = 0})}); eq(h.log, {}); eq(st.last_ok, true)
end)

test("vm: not ready retries", function()
	local st, h = run({N("move", nil, {n = 2}), N("dig")}, {action = function(_, _, i)
		if i <= 2 then return nil, 1 end
		return true, 0
	end})
	eq(st.status, "done"); eq(h.log, {"move:forward", "move:forward", "move:forward", "move:forward", "dig:forward"})
end)

test("vm: last_ok", function()
	local st, h = run({N("dig"), N("wait"), N("if_else", nil, {cond = N("last_ok")}, {N("come")}, {N("collect")})},
		{action = function(name) return name ~= "dig", 0 end})
	eq(h.log, {"dig:forward", "collect:"}); eq(st.last_ok, true)
end)

test("vm: loops and branches", function()
	local st = run({N("repeat", nil, {n = 3}, {N("repeat", nil, {n = 4}, {N("change_var", {name = "c"})})})})
	eq(st.vars.c, 12)
	st = run({N("repeat", nil, {n = -2}, {set("x", 1)}), N("repeat", nil, {n = 2})}); eq(st.vars, {})
	st = run({N("while", nil, {cond = N("compare", {op = "<"}, {a = var("i"), b = 5})}, {N("change_var", {name = "i"})})})
	eq(st.vars.i, 5)
	st = run({set("n", 3), N("repeat", nil, {n = var("n")}, {set("n", 100), N("change_var", {name = "c"})})})
	eq(st.vars.c, 3, "count evaluated once")
	st = run({N("if", nil, {cond = false}, {set("a", 1)}), N("if_else", nil, {cond = true}, {set("b", 1)}, {set("c", 1)})})
	eq(st.vars, {b = 1})
	st = run({N("forever", nil, nil, {N("repeat", nil, {n = 3}, {N("stop")})}), set("x", 1)})
	eq(st.status, "done"); eq(st.vars, {})
end)

test("vm: empty forever yields", function()
	for _, body in ipairs({{N("forever")}, {N("while")},
		{N("forever", nil, nil, {N("repeat", nil, {n = 1e9})})}}) do
		local st, _, steps = run(body, nil, {max = 50})
		eq(st.status, "running"); eq(steps, 50)
	end
end)

test("vm: state stays bounded", function()
	local st = run({N("forever", nil, nil, {N("repeat", nil, {n = 2}, {N("move", nil, {n = 2})}), N("dig")})},
		{action = function(_, _, i) return i % 3 ~= 0, 0 end}, {max = 3000})
	ok(#core.write_json(st) < 500, "state size")
end)

test("vm: arithmetic", function()
	local function ar(op, a, b) return value_of(N("arith", {op = op}, {a = a, b = b})) end
	eq({ar("+", 2, 3), ar("-", 2, 3), ar("*", 2, 3), ar("/", 3, 2), ar("%", -1, 3)}, {5, -1, 6, 1.5, 2})
	fails({set("r", N("arith", {op = "/"}))})
	fails({set("r", N("arith", {op = "%"}))})
	fails({N("come"), N("forever", nil, nil, {set("r", N("arith", {op = "*"}, {a = 1e9, b = 2}))})}, "body.2.body.1")
	fails({set("x", 1e9), N("change_var", {name = "x"})}, "body.2")
end)

test("vm: coercion", function()
	eq(value_of(var("unset")), 0)
	local function plus(v) return {set("v", v), set("r", N("arith", nil, {a = var("v"), b = 1}))} end
	eq(run(plus("41")).vars.r, 42); eq(run(plus(true)).vars.r, 2)
	fails(plus("abc"), "body.2"); fails(plus("nan"), "body.2"); fails(plus("inf"), "body.2")
	local function truthy(v)
		return run({set("v", v), N("if_else", nil, {cond = var("v")}, {set("r", "y")}, {set("r", "n")})}).vars.r
	end
	eq({truthy(0), truthy(""), truthy(false), truthy(1), truthy("0"), truthy("a")}, {"n", "n", "n", "y", "y", "y"})
end)

test("vm: compare", function()
	local function cmp(op, a, b) return value_of(N("compare", {op = op}, {a = a, b = b})) end
	eq({cmp("=", 1, "1"), cmp("=", "a", "a"), cmp("~=", "a", "b"), cmp("=", "a", 0)}, {true, true, true, false})
	eq({cmp("<", 1, 2), cmp(">", 1, 2), cmp("<=", 2, 2), cmp(">=", 1, 2)}, {true, false, true, false})
	fails({set("r", N("compare", {op = "<"}, {a = "a", b = 1}))})
end)

test("vm: logic", function()
	local boom = N("compare", {op = "<"}, {a = "a", b = 1})
	eq(value_of(N("logic", {op = "or"}, {a = true, b = boom})), true)
	eq(value_of(N("logic", {op = "and"}, {a = false, b = boom})), false)
	eq(value_of(N("logic", {op = "and"}, {a = true, b = true})), true)
	eq(value_of(N("not", nil, {a = true})), false)
end)

test("vm: random", function()
	local _, h = run({set("r", N("random", nil, {a = 9.7, b = 2.2}))})
	eq(h.rand, {2, 9})
end)

test("vm: sensors", function()
	local got = {}
	local over = {sense = function(name, a)
		got[#got + 1] = name .. ":" .. tostring(a.dir or a.slot or a.axis) .. (a.item and "=" .. a.item or "")
		return ({detect = true, block_is = false, inspect = "mcl_core:dirt", count = 7, coord = -4})[name]
	end}
	eq(value_of(N("detect", {dir = "up"}), over), true)
	eq(value_of(N("block_is", nil, {item = {type = "item", fields = {value = "mcl_core:stone"}}}), over), false)
	eq(value_of(N("inspect"), over), "mcl_core:dirt")
	eq(value_of(N("count", nil, {slot = 2}), over), 7)
	eq(value_of(N("coord", {axis = "y"}), over), -4)
	eq(got, {"detect:up", "block_is:forward=mcl_core:stone", "inspect:forward", "count:2", "coord:y"})
end)

test("vm: combat blocks", function()
	local got = {}
	local st = run({
		N("while", nil, {cond = N("near", {target = "players"}, {dist = 2.5})},
			{N("approach", {target = "players"}), N("attack", {target = "players"})}),
		set("hp", N("health"))},
		{action = function(name, a) got[#got + 1] = name .. ":" .. a.target return true, 1 end,
		sense = function(name, a)
			if name == "health" then return 20 end
			eq({name, a.target, a.dist}, {"near", "players", 2.5})
			return #got < 4
		end})
	eq(st.status, "done"); eq(st.vars.hp, 20)
	eq(got, {"approach:players", "attack:players", "approach:players", "attack:players"})
end)

test("vm: say text", function()
	local _, h = run({N("say", nil, {text = 5}), N("say", nil, {text = 1.5}), N("say", nil, {text = true})})
	eq(h.log, {"say:5", "say:1.5", "say:true"})
end)

test("vm: survives json between steps", function()
	local body = {N("repeat", nil, {n = 3}, {N("move", nil, {n = 2}), N("change_var", {name = "c"}),
		N("if_else", nil, {cond = N("compare", {op = ">"}, {a = var("c"), b = 1})}, {N("dig")}, {N("wait"), N("come")})}),
		set("s", "end")}
	local over = {action = function(_, _, i) return i % 4 ~= 0, 0.1 end}
	local a, ha = run(body, over); local b, hb = run(body, over, {json = true})
	eq(hb.log, ha.log); eq(b.vars, a.vars); eq(b.status, "done"); eq(b.last_ok, a.last_ok)
	local big = run({N("repeat", nil, {n = 1e9}, {N("dig")})}, nil, {json = true, max = 3})
	eq(big.status, "running")
end)

test("vm: finished is a no-op", function()
	local p = {version = 1, body = {N("dig")}}
	local code, h = C.compile(p), new_host()
	local st = V.new(); st.status = "done"; V.step(code, st, h); eq(h.log, {})
	st = V.new(); st.status = "error"; V.step(code, st, h); eq(h.log, {})
end)

test("vm: host errors are contained", function()
	local st = run({N("dig")}, {action = function() error("kaboom") end})
	eq(st.status, "error"); eq(st.path, "body.1")
end)

test("compiler: deterministic with paths", function()
	local p = {version = 1, body = {N("if", nil, nil, {N("dig")})}}
	local a = C.compile(p); eq(a, C.compile(p))
	local found
	for _, i in ipairs(a) do eq(type(i.op), "string"); if i.path == "body.1.body.1" then found = true end end
	ok(found)
end)
end
