return function(T)
local B, P = codebot.blocks, codebot.program
local test, eq, ok, no = T.test, T.eq, T.ok, T.no

local function prog(...) return {version = 1, body = {...}} end
local function unchanged(p, fn, what)
	local before = P.copy(p)
	local r = fn()
	no(r, what)
	eq(p, before, (what or "") .. " left program unchanged")
end

local STMT = {"move", "turn", "face", "come", "dig", "place", "collect", "drop", "select",
	"say", "approach", "attack", "till", "put", "take", "wait", "repeat", "forever", "while", "if", "if_else", "stop", "set_var", "change_var"}
local REP = {"num", "text", "item", "bool", "detect", "block_is", "inspect", "count", "coord",
	"last_ok", "near", "health", "arith", "compare", "logic", "not", "random", "get_var"}

test("blocks: all declared", function()
	eq(#B.list, #STMT + #REP)
	for _, t in ipairs(STMT) do ok(B.defs[t], t); eq(B.defs[t].kind, "stmt", t) end
	for _, t in ipairs(REP) do ok(B.defs[t], t); eq(B.defs[t].kind, "reporter", t) end
	eq(B.CATEGORIES, {"motion", "actions", "control", "sensors", "operators", "variables"})
end)

test("blocks: defaults", function()
	eq(B.new("move"), {type = "move", fields = {dir = "forward"},
		args = {n = {type = "num", fields = {value = 1}}}})
	eq(B.new("come"), {type = "come"})
	eq(B.new("if_else"), {type = "if_else",
		args = {cond = {type = "bool", fields = {value = "true"}}}, body = {}, else_body = {}})
	eq(B.new("attack"), {type = "attack", fields = {target = "mobs"}})
	eq(B.new("near"), {type = "near", fields = {target = "mobs"},
		args = {dist = {type = "num", fields = {value = 5}}}})
	eq({B.defs.approach.category, B.defs.attack.category, B.defs.near.output, B.defs.health.output},
		{"motion", "actions", "bool", "num"})
	eq(B.new("nope"), nil)
	eq(B.new("__index"), nil)
	local a, b = B.new("move"), B.new("move")
	a.args.n.fields.value = 9
	eq(b.args.n.fields.value, 1, "no sharing")
end)

test("blocks: every default validates", function()
	for _, t in ipairs(STMT) do ok(P.validate(prog(B.new(t))), t) end
	for _, t in ipairs(REP) do
		local s = B.new("say"); s.args.text = B.new(t)
		ok(P.validate(prog(s)), t)
	end
end)

test("validate: rejects garbage", function()
	for _, v in ipairs({1, "x", true, {}, {version = 2, body = {}}, {version = 1},
		{version = 1, body = 5}, {version = 1, body = {}, extra = 1}}) do
		no(P.validate(v), dump(v))
	end
	no(P.validate(nil))
	no(P.validate(prog(5)))
	no(P.validate(prog({})))
	no(P.validate(prog({type = {}})))
	no(P.validate(prog(B.new("num"))), "reporter as statement")
	no(P.validate({version = 1, body = {[1] = B.new("come"), [3] = B.new("come")}}), "hole")
	no(P.validate({version = 1, body = {x = B.new("come")}}), "string key")
end)

test("validate: rejects bad nodes", function()
	local function bad(t, fn, what) local s = B.new(t); fn(s); no(P.validate(prog(s)), what) end
	bad("move", function(s) s.fields.dir = "sideways" end, "enum")
	bad("move", function(s) s.fields.dir = nil end, "missing field")
	bad("move", function(s) s.fields.more = 1 end, "extra field")
	bad("move", function(s) s.args.n = nil end, "missing arg")
	bad("move", function(s) s.args.m = B.new("num") end, "extra arg")
	bad("move", function(s) s.args.n = B.new("text") end, "slot type")
	bad("move", function(s) s.args.n = B.new("come") end, "stmt in slot")
	bad("move", function(s) s.args.n.fields.value = "1" end, "string number")
	bad("move", function(s) s.args.n.fields.value = 0 / 0 end, "nan")
	bad("move", function(s) s.args.n.fields.value = 1 / 0 end, "inf")
	bad("move", function(s) s.args.n.fields.value = 2e9 end, "too large")
	bad("move", function(s) s.body = {} end, "extra body")
	bad("move", function(s) s.junk = 1 end, "extra key")
	bad("repeat", function(s) s.body = nil end, "missing body")
	bad("set_var", function(s) s.fields.name = "" end, "empty name")
	bad("set_var", function(s) s.fields.name = ("a"):rep(33) end, "long name")
	bad("say", function(s) s.args.text.fields.value = ("a"):rep(257) end, "long text")
	bad("say", function(s) s.args.text.fields.value = "a\27b" end, "control byte")
end)

test("validate: reports path", function()
	local s = B.new("if"); s.body[1] = B.new("move"); s.body[1].fields.dir = "x"
	local good, msg, path = P.validate(prog(B.new("come"), s))
	eq(good, false); eq(type(msg), "string"); eq(path, "body.2.body.1")
end)

test("validate: cycles and limits", function()
	local s = B.new("forever"); s.body[1] = s
	no(P.validate(prog(s)), "cycle")
	local function nest(n)
		local root = B.new("forever"); local cur = root
		for _ = 2, n do cur.body[1] = B.new("forever"); cur = cur.body[1] end
		return prog(root)
	end
	ok(P.validate(nest(16)), "depth 16"); no(P.validate(nest(17)), "depth 17")
	local p = P.new()
	for i = 1, 500 do p.body[i] = B.new("come") end
	ok(P.validate(p), "500 nodes")
	p.body[501] = B.new("come"); no(P.validate(p), "501 nodes")
end)

test("program: json", function()
	local p = prog(B.new("if_else"), B.new("say"))
	p.body[2].args.text.fields.value = "Привет \"мир\""
	eq(P.from_json(P.to_json(p)), p)
	eq(P.from_json(P.to_json(P.new())), P.new())
	for _, s in ipairs({"", "null", "[]", "{", "5", '{"body":[]}', "return {}"}) do
		local r, msg = P.from_json(s)
		eq(r, nil, s); eq(type(msg), "string")
	end
	eq(P.from_json(nil), nil)
	eq(P.from_json('{"version":1}'), P.new(), "missing list means empty")
	eq(P.from_json('{"version":1,"body":[{"type":"forever","body":null},{"type":"forever","body":null}]}'),
		prog(B.new("forever"), B.new("forever")), "each null body becomes its own empty list")
end)
end
