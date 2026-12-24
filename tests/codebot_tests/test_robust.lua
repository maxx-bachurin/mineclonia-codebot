return function(T)
local B, P, C, V = codebot.blocks, codebot.program, codebot.compiler, codebot.vm
local test, eq, ok, no = T.test, T.eq, T.ok, T.no

local function hex(s) return (s:gsub("[^%w ]", function(c) return ("\\x%02x"):format(c:byte()) end)) end
local function num(v) return {type = "num", fields = {value = v}} end

test("robust: deepest programs survive json", function()
	local p = P.new(); local at = p.body
	for _ = 1, 16 do at[1] = B.new("forever"); at = at[1].body end; ok(P.validate(p))
	eq(P.from_json(P.to_json(p) or ""), p, "nested bodies")
	p = P.new(); p.body[1] = B.new("wait")
	local n = B.new("arith"); p.body[1].args.sec = n; for _ = 2, 14 do n.args.a = B.new("arith"); n = n.args.a end; ok(P.validate(p))
	eq(P.from_json(P.to_json(p) or ""), p, "nested expressions")
end)

test("robust: variable names survive json", function()
	for _, name in ipairs({"1", "-1", "1.5", "null", "type", "имя", "a b", "a.b", "__index"}) do
		local s = B.new("set_var"); s.fields.name = name; s.args.value = num(7)
		local w = B.new("wait")
		local r = B.new("set_var"); r.fields.name = "r"
		r.args.value = {type = "get_var", fields = {name = name}}
		local p = {version = 1, body = {s, w, r}}
		ok(P.validate(p), name)
		eq(P.from_json(P.to_json(p) or ""), p, name)
		local code, st = C.compile(p), V.new()
		V.step(code, st, {})
		st = core.parse_json(core.write_json(st))
		V.step(code, st, {})
		eq(st.vars.r, 7, "variable " .. name)
	end
end)

test("robust: every accepted text can be saved", function()
	for _, v in ipairs({"\255\254", "a\195", "\237\160\128", "\127", "\\\"/", "\226\128\168", "ok"}) do
		local s = B.new("say"); s.args.text.fields.value = v
		local p = {version = 1, body = {s}}
		if P.validate(p) then
			local json = P.to_json(p)
			eq(type(json), "string", hex(v))
			eq(P.from_json(json), p, hex(v))
		end
	end
	for _, v in ipairs({"\255\254", "a\195", "\237\160\128"}) do
		local s = B.new("say"); s.args.text.fields.value = v
		no(P.validate({version = 1, body = {s}}), "invalid UTF-8 " .. hex(v))
	end
end)

test("robust: count floors its slot", function()
	local s = B.new("set_var"); s.args.value = {type = "count", args = {slot = num(2.9)}}
	local got
	V.step(C.compile({version = 1, body = {s}}), V.new(), {sense = function(_, a) got = a.slot return 0 end})
	eq(got, 2)
end)

-- Fuzzing. The seed is fixed so that failures reproduce.
local function rng(seed) local r = PcgRandom(seed) return function(a, b) return r:next(a, b) end end

-- A random valid program.
local function random_program(r, size)
	local left = size
	local function reporter(slot, depth)
		for _ = 1, 20 do
			local t = B.list[r(1, #B.list)]; local d = B.defs[t]
			if d.kind == "reporter" and B.compatible(d.output, slot) and (depth < 14 or #d.args == 0) then return d end
		end
	end
	local function fill(node, depth)
		local d = B.defs[node.type]; left = left - 1
		for _, f in ipairs(d.fields) do if f.kind == "enum" then node.fields[f.name] = f.values[r(1, #f.values)] end end
		for _, a in ipairs(d.args) do local x = left > 0 and r(1, 3) > 1 and reporter(a.type, depth + 1); if x then node.args[a.name] = fill(B.new(x.type), depth + 1) else left = left - 1 end end
		for _, l in ipairs({"body", "else_body"}) do if node[l] and depth < 12 then for _ = 1, r(0, 3) do
			local t = B.list[r(1, #B.list)]; if left > 0 and B.defs[t].kind == "stmt" then node[l][#node[l] + 1] = fill(B.new(t), depth + 1) end
		end end end
		return node
	end
	local p = P.new(); while left > 0 do local t = B.list[r(1, #B.list)]; if B.defs[t].kind == "stmt" then p.body[#p.body + 1] = fill(B.new(t), 1) end end
	return p
end

test("robust: random programs survive json and codes", function()
	for seed = 1, 60 do
		local p = random_program(rng(seed), 80); local good, why, where = P.validate(p); ok(good, ("seed %d: %s @%s"):format(seed, tostring(why), tostring(where)))
		eq(P.from_json(P.to_json(p) or ""), p, "json, seed " .. seed); eq(codebot.share.decode(codebot.share.encode(p)), p, "code, seed " .. seed)
	end
end)

test("robust: fuzz running", function()
	for seed = 1, 60 do
		local p = random_program(rng(seed), 60)
		local code = C.compile(p)
		local function go(json)
			local log, st, h = {}, V.new(), rng(seed)
			local host = {
				action = function(name) log[#log + 1] = name
					local x = h(0, 5)
					if x == 0 then return nil, 1 end
					return x > 1, 0.1
				end,
				sense = function(name) return ({detect = true, block_is = false, inspect = "air", count = 3, coord = -2,
					near = true, health = 20})[name] end,
				random = function(a) return a end,
			}
			for _ = 1, 60 do
				V.step(code, st, host)
				if json then st = core.parse_json(core.write_json(st)) end
			end
			return log, st
		end
		local la, a = go(false)
		local lb, b = go(true)
		eq(lb, la, "log, seed " .. seed)
		eq({b.status, b.path, b.error, b.vars or {}}, {a.status, a.path, a.error, a.vars}, "state, seed " .. seed)
	end
end)
end
