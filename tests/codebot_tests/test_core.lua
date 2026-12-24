-- Findings of the independent review of milestone 1.
return function(T)
local B, P, C, V = codebot.blocks, codebot.program, codebot.compiler, codebot.vm
local test, eq, ok, no = T.test, T.eq, T.ok, T.no

local function lit(v) return {type = type(v) == "number" and "num" or "text", fields = {value = v}} end
local function N(t, fields, args, body)
	local n = B.new(t)
	for k, v in pairs(fields or {}) do n.fields[k] = v end
	for k, v in pairs(args or {}) do n.args[k] = type(v) == "table" and v or lit(v) end
	if body then n.body = body end
	return n
end
local function prog(...) return {version = 1, body = {...}} end
local function var(name) return N("get_var", {name = name}) end
local function set(name, v) return N("set_var", {name = name}, {value = v}) end
local function value_of(expr, host)
	local st = V.new(); V.step(C.compile(prog(set("r", expr))), st, host or {})
	eq(st.status, "done", tostring(st.error)); return st.vars.r
end
local function or_tree(depth)
	if depth == 0 then return B.new("detect") end
	return N("logic", {op = "or"}, {a = or_tree(depth - 1), b = or_tree(depth - 1)})
end

test("core: expressions count towards the step budget", function()
	local calls = 0
	local host = {sense = function() calls = calls + 1 return false end}
	local code = C.compile(prog(N("forever", nil, nil, {N("if", nil, {cond = or_tree(7)})})))
	local st = V.new()
	local t = core.get_us_time()
	V.step(code, st, host)
	t = core.get_us_time() - t
	eq(st.status, "running")
	ok(calls >= 128 and calls <= 800, ("%d sensor calls in one step, %d us"):format(calls, t))
	calls = 0
	for _ = 1, 10 do V.step(code, st, host) end
	ok(calls >= 1280, "still makes progress")
end)

test("core: state of another compiler version is refused", function()
	eq(type(C.VERSION), "number")
	local code = C.compile(prog(N("forever", nil, nil, {N("stop")})))
	for _, change in ipairs({function(st) st.build = C.VERSION + 1 end, function(st) st.build = nil end}) do
		local st = V.new(); eq(st.build, C.VERSION); change(st); V.step(code, st, {})
		eq(st.status, "error"); ok(#st.error > 0)
	end
end)

test("core: internal errors are not shown to players", function()
	local st = V.new()
	local _, raw = V.step(C.compile(prog(N("dig"))), st, {action = function() local t; return t.x end})
	eq({st.status, st.error, st.path}, {"error", "internal error", "body.1"})
	ok(type(raw) == "string" and raw:find("test_core.lua", 1, true), "raw error for the log")
	st = V.new()
	_, raw = V.step(C.compile(prog(set("x", N("arith", {op = "/"})))), st, {})
	ok(st.error ~= "internal error" and not st.error:find(".lua", 1, true), st.error); eq(raw, nil)
end)

test("core: say cuts between characters", function()
	local function said(s)
		local got
		V.step(C.compile(prog(N("say", nil, {text = N("inspect")}))), V.new(),
			{sense = function() return s end, action = function(_, a) got = a.text return true, 0 end})
		return got
	end
	eq(said("a" .. ("я"):rep(200)), "a" .. ("я"):rep(127))
	eq(said(("я"):rep(200)), ("я"):rep(128)); eq(said(("x"):rep(300)), ("x"):rep(256))
	eq(said(("😀"):rep(70) .. "x"), ("😀"):rep(64)); eq(said("xy" .. ("😀"):rep(70)), "xy" .. ("😀"):rep(63))
end)

test("core: hostile nodes are rejected before copying", function()
	local function deep(wrap)
		local t = {}
		for _ = 1, 200000 do t = wrap(t) end
		return t
	end
	local s = deep(function(t) return {type = "forever", body = {t}} end)
	local r = deep(function(t) return {type = "not", args = {a = t}} end)
	no(P.validate(prog(s))); local q = prog(N("move")); q.body[1].args.n = r; no(P.validate(q)); no(C.compile(prog(s)))
end)

test("core: host delay is clamped", function()
	for _, c in ipairs({{-5, 0}, {1e300, 3600}, {1 / 0, 0}, {0 / 0, 0}, {"x", 0}, {1.5, 1.5}}) do
		for _, result in ipairs({"ready", "not ready"}) do
			local st = V.new()
			V.step(C.compile(prog(N("dig"), N("dig"))), st, {action = function()
				if result == "ready" then return true, c[1] end
				return nil, c[1]
			end})
			eq(st.delay, c[2], result .. " " .. tostring(c[1]))
		end
	end
end)

test("core: compiled code is independent of the program", function()
	local p = prog(N("move"), N("repeat", nil, {n = 2}, {N("if", nil, {cond = B.new("detect")}, {N("dig")})}),
		N("while"), N("if_else"), N("forever"))
	local a, b = C.compile(p), C.compile(P.from_json(P.to_json(p)))
	eq(a, b, "same program, other tables")
	p.body[1].fields.dir = "up"; p.body[1].args.n.fields.value = 9
	eq(a, b, "editing does not reach compiled code")
end)

test("core: compile reports invalid programs", function()
	local bad = prog(N("dig"), N("dig")); bad.body[2].fields.dir = "x"
	local code, msg, path = C.compile(bad)
	eq(code, nil); eq(type(msg), "string"); eq(path, "body.2")
	eq((C.compile(nil)), nil)
end)

test("core: numeric strings are plain decimals", function()
	for _, s in ipairs({"0x10", " 5", "5 ", "0x1p4", "1e", ".", "-", "", "--1", "1,5", "1.2.3", "５"}) do
		eq(B.parse_number(s), nil, "'" .. s .. "'")
	end
	for s, v in pairs({["12"] = 12, ["-1.5"] = -1.5, ["+3"] = 3, [".5"] = 0.5, ["5."] = 5, ["1e-05"] = 1e-5, ["2E3"] = 2000}) do
		eq(B.parse_number(s), v, s)
	end
	local function same(a, b) return value_of(N("compare", {op = "="}, {a = a, b = b})) end
	eq({same("0x10", 16), same("1.0", 1), same(" 1", 1)}, {false, true, false})
end)

test("core: equality of booleans and numbers", function()
	local yes = {type = "bool", fields = {value = "true"}}
	local function cmp(op, a, b) return value_of(N("compare", {op = op}, {a = a, b = b})) end
	eq({cmp("=", yes, 1), cmp("=", yes, "true"), cmp("~=", 1, 2), cmp("~=", 2, 2), cmp("=", yes, 2)},
		{true, true, true, false, false})
end)

test("core: retry evaluates arguments again", function()
	for _, c in ipairs({{"drop", "n", "n"}, {"select", "slot", "slot"}, {"say", "text", "text"}}) do
		local seen, ready = {}, false
		local host = {action = function(_, a) seen[#seen + 1] = tonumber(a[c[3]])
			if ready then return true, 0 end
			return nil, 2
		end}
		local code, st = C.compile(prog(set("v", 3), N(c[1], nil, {[c[2]] = var("v")}))), V.new()
		V.step(code, st, host); eq(st.delay, 2, c[1])
		st.vars.v = 7; ready = true; V.step(code, st, host)
		eq(seen, {3, 7}, c[1])
	end
end)
end
