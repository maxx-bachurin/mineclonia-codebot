-- Health and combat (spec 6.2, 6.5).
return function(T)
local B = codebot.blocks
local test, eq, ok, no = T.test, T.eq, T.ok, T.no
local HOME = vector.new(7, 8, 7)
local STONE = "mcl_core:stone"

local function clean()
	for _, a in ipairs(codebot.registry.list()) do
		codebot.runtime.stop(a.id)
		if a.deployed then codebot.item.pack(a.id) end
	end
	for x = 1, 14 do for y = 1, 14 do for z = 1, 14 do
		local p = vector.new(x, y, z)
		if core.get_node(p).name ~= "air" then core.remove_node(p) end
	end end end
	for _, o in ipairs(core.get_objects_inside_radius(HOME, 20)) do if not o:is_player() then o:remove() end end
end

local serial = 0
local function agent()
	clean()
	serial = serial + 1
	local a = assert(codebot.registry.create("fighter" .. serial, HOME, 0))
	a.creative = false
	codebot.entity.check_all()
	assert(codebot.entity.object(a.id), "entity")
	return a, codebot.world.host(a.id), codebot.registry.inventory(a.id)
end
local function mob(dx, dy, dz, name)
	local o = core.add_entity(vector.offset(HOME, dx, dy - 0.5, dz), name or "mobs_mc:cow")
	return o:get_luaentity(), o
end
local function dropped(name)
	local n = 0
	for _, o in ipairs(core.get_objects_inside_radius(HOME, 20)) do
		local e = o:get_luaentity()
		if e and e.name == "__builtin:item" and e.itemstring ~= "" and ItemStack(e.itemstring):get_name() == name then n = n + 1 end
	end
	return n
end

local function player(name, dx, dy, dz, hp)
	local p = {hp = hp or 20}
	function p:is_player() return true end
	function p:is_valid() return true end
	function p:get_player_name() return name end
	function p:get_pos() return vector.offset(HOME, dx, dy - 0.9, dz) end
	function p:get_hp() return p.hp end
	function p:get_luaentity() end
	function p:get_properties() return {collisionbox = {-0.3, 0, -0.3, 0.3, 1.8, 0.3}, eye_height = 1.6} end
	return p
end
-- Runs fn with fake online players. Returns the recorded hits: {name, damage, reason}.
local function battle(players, opts, fn)
	opts = opts or {}
	local by_name, hits = {}, {}
	for _, p in ipairs(players) do by_name[p:get_player_name()] = p end
	local over = {
		get_connected_players = function() return players end,
		get_player_by_name = function(n) return by_name[n] end,
		is_creative_enabled = function(n) return n == opts.creative end,
		check_player_privs = function(n, q)
			local interact = q == "interact" or type(q) == "table" and q.interact
			return (interact and n ~= opts.no_interact) and true or false
		end,
	}
	local old, deal = {}, mcl_util.deal_damage
	for k, v in pairs(over) do old[k] = core[k]; core[k] = v end
	mcl_util.deal_damage = function(target, damage, reason)
		hits[#hits + 1] = {target:is_player() and target:get_player_name() or "mob", damage, reason}
		if target:is_player() then target.hp = target.hp - damage end
		return damage
	end
	local good, err = pcall(fn)
	mcl_util.deal_damage = deal
	for k in pairs(over) do core[k] = old[k] end
	if not good then error(err, 0) end
	return hits
end
local function attack(a, players, opts)
	local result
	local hits = battle(players, opts, function()
		result = codebot.world.host(a.id).action("attack", {target = "players"})
	end)
	return result, hits
end

test("combat: hits the nearest mob", function()
	local _, h, inv = agent()
	local r, delay = h.action("attack", {target = "mobs"}); eq(r, false, "nobody"); ok(delay >= 0.25, "delay without a target")
	local near, far = mob(0, 0, 1), mob(0, 0, -2)
	r, delay = h.action("attack", {target = "mobs"})
	ok(r); ok(delay >= 1, "attack rate"); eq({near.health, far.health}, {9, 10}, "bare hands")
	inv:set_stack("main", 3, "mcl_core:dirt"); inv:set_stack("main", 8, "mcl_tools:pick_iron"); inv:set_stack("main", 9, "mcl_tools:sword_iron")
	ok(h.action("attack", {target = "mobs"})); eq(near.health, 3, "best weapon")
	ok(inv:get_stack("main", 9):get_wear() > 0); eq(inv:get_stack("main", 8):get_wear(), 0)
	ok(h.action("attack", {target = "mobs"})); ok(near.dead or near.health <= 0)
	ok(h.action("attack", {target = "mobs"})); ok(far.health < 10, "skips the dead")
end)

test("combat: reach and sight", function()
	local _, h = agent()
	local m, o = mob(0, 0, 5)
	eq(h.action("attack", {target = "mobs"}), false, "out of reach"); eq(m.health, 10); o:remove()
	m, o = mob(0, -2.8, 0) -- feet 3.3 away, centre 2.6
	ok(h.action("attack", {target = "mobs"}), "reach goes to the centre, not to the feet"); o:remove()
	m = mob(0, 0, 2)
	core.set_node(vector.offset(HOME, 0, 0, 1), {name = STONE})
	eq(h.action("attack", {target = "mobs"}), false, "wall"); eq(m.health, 10)
	core.set_node(vector.offset(HOME, 0, 0, 1), {name = "mcl_flowers:poppy"})
	ok(h.action("attack", {target = "mobs"}), "flowers do not block")
end)

test("combat: spares own pets", function()
	local a, h = agent()
	local m = mob(0, 0, 1); m.tamed = true
	for _, c in ipairs({{a.owner, false}, {"friend", false}, {"stranger", true}}) do
		m.owner = c[1]; a.friends = {"friend"}; m.health = 10
		eq(h.action("attack", {target = "mobs"}), c[2], c[1])
		eq(m.health < 10, c[2])
	end
end)

test("combat: attacks players for the owner", function()
	local a = agent()
	local own, victim = player(a.owner, 0, 0, 1), player("victim", 0, 0, 2)
	local r, hits = attack(a, {own, victim})
	ok(r); eq(#hits, 1); eq({hits[1][1], hits[1][2]}, {"victim", 1})
	eq(hits[1][3].type, "mob"); eq(hits[1][3].source, codebot.entity.object(a.id), "thorns hit the agent, not the owner")
	ok(mcl_util.get_object_name(hits[1][3].source):find(a.owner, 1, true), "death messages name the owner")
	eq(hits[1][3].direct, codebot.entity.object(a.id))
	for _, target in ipairs({"owner", "players"}) do
		hits = battle({own}, nil, function() r = codebot.world.host(a.id).action("attack", {target = target}) end)
		eq({r, #hits}, {false, 0}, "never the owner")
	end
end)

test("combat: player rules", function()
	local a = agent()
	local own, victim = player(a.owner, 0, 0, 3), player("victim", 0, 0, 1)
	local function refused(what, players, opts)
		local r, hits = attack(a, players or {own, victim}, opts); eq({r, #hits}, {false, 0}, what)
	end
	local pvp = core.settings:get("enable_pvp")
	core.settings:set_bool("enable_pvp", false); refused("pvp off"); core.settings:set_bool("enable_pvp", true)
	codebot.settings.attack_players = false; refused("server setting"); codebot.settings.attack_players = true
	a.friends = {"victim"}; refused("friend"); a.friends = {}
	refused("creative", nil, {creative = "victim"}); refused("spectator", nil, {no_interact = "victim"})
	refused("dead", {own, player("victim", 0, 0, 1, 0)})
	local veto = true
	codebot.combat.register_veto(function(x, p) if veto == "error" then error("boom") end
		return veto and x.id == a.id and p:get_player_name() == "victim" end)
	refused("veto"); veto = "error"; refused("failing veto"); veto = false
	ok((attack(a, {own, victim})), "allowed again")
	if pvp then core.settings:set("enable_pvp", pvp) else core.settings:remove("enable_pvp") end
end)

test("combat: guarding while the owner is away", function()
	local a = agent()
	local victim = player("victim", 0, 0, 1)
	eq((attack(a, {victim})), false, "default")
	codebot.settings.offline_guard = true
	local r, hits = attack(a, {victim})
	ok(r); eq(hits[1][3].type, "mob"); eq(hits[1][3].source, codebot.entity.object(a.id))
	a.friends = {"victim"}; eq((attack(a, {victim})), false, "friends are safe")
	codebot.settings.offline_guard = false
end)

test("combat: near", function()
	local a, h = agent()
	mob(0, 0, 4)
	eq(h.sense("near", {target = "mobs", dist = 5}), true); eq(h.sense("near", {target = "mobs", dist = 2}), false)
	eq(h.sense("near", {target = "mobs", dist = -1}), false); eq(h.sense("near", {target = "players", dist = 16}), false)
	battle({player(a.owner, 0, 0, 6), player("far", 0, 0, 30)}, nil, function()
		h = codebot.world.host(a.id)
		eq(h.sense("near", {target = "owner", dist = 7}), true); eq(h.sense("near", {target = "owner", dist = 5}), false)
		eq(h.sense("near", {target = "players", dist = 1e9}), false, "capped at 16; the owner is no target")
	end)
end)

test("combat: approach walks around walls", function()
	local a, h = agent()
	eq(h.action("approach", {target = "mobs"}), false, "nobody")
	mob(0, 0, 5)
	for x = -2, 2 do for y = -2, 1 do core.set_node(vector.offset(HOME, x, y, 2), {name = STONE}) end end
	local steps, last = 0, vector.new(a.pos)
	while steps < 30 and vector.distance(a.pos, vector.offset(HOME, 0, 0, 5)) > 1.8 do
		ok(h.action("approach", {target = "mobs"}), "step " .. steps)
		eq(vector.distance(a.pos, last), 1, "one node at a time"); eq(core.get_node(a.pos).name, "air")
		last = vector.new(a.pos); steps = steps + 1
	end
	ok(steps >= 4 and steps <= 12, "steps " .. steps)
	local before = vector.new(a.pos)
	ok(h.action("approach", {target = "mobs"}), "already there"); eq(a.pos, before)
end)

test("combat: approach gives up when walled in", function()
	local a, h = agent()
	mob(0, 0, 5)
	for _, d in ipairs({{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) do
		core.set_node(vector.offset(HOME, d[1], d[2], d[3]), {name = STONE})
	end
	local r, delay = h.action("approach", {target = "mobs"})
	eq(r, false); ok(delay >= 1, "a useless search is not repeated at once"); eq(vector.new(a.pos), HOME)
end)

test("combat: damage and regeneration", function()
	local a, h = agent()
	codebot.combat.damage(a.id, 5, {type = "generic"}); eq({a.health, h.sense("health", {})}, {15, 15})
	codebot.combat.tick(a.id, 9); eq(a.health, 15, "not yet")
	for _ = 1, 13 do codebot.combat.tick(a.id, 0.5) end; ok(a.health >= 16 and a.health <= 17, "healing: " .. a.health)
	for _ = 1, 100 do codebot.combat.tick(a.id, 1) end; eq(a.health, 20, "full")
	mcl_util.deal_damage(codebot.entity.object(a.id), 4, {type = "explosion"}); eq(a.health, 16, "explosions")
	codebot.registry.save(a.id); codebot.registry.reload(); eq(codebot.registry.get(a.id).health, 16, "saved")
end)

test("combat: who may hit the agent", function()
	local a = agent()
	local caps = {full_punch_interval = 1, damage_groups = {fleshy = 4}}
	local pvp = core.settings:get("enable_pvp")
	core.settings:set_bool("enable_pvp", false)
	codebot.combat.punch(a.id, player("stranger", 0, 0, 1), 1, caps); eq(a.health, 20, "pvp off")
	codebot.combat.punch(a.id, player(a.owner, 0, 0, 1), 1, caps); eq(a.health, 16, "owner")
	core.settings:set_bool("enable_pvp", true)
	codebot.combat.punch(a.id, player("stranger", 0, 0, 1), 0.5, caps); eq(a.health, 14, "half charged")
	codebot.combat.punch(a.id, player("stranger", 0, 0, 1), 99, caps); eq(a.health, 10, "full charge")
	codebot.combat.punch(a.id, player("stranger", 0, 0, 1), 1, nil)
	codebot.combat.punch(a.id, player("stranger", 0, 0, 1), -1, {damage_groups = {fleshy = -50}})
	ok(a.health <= 10, "no healing by punching")
	if pvp then core.settings:set("enable_pvp", pvp) else core.settings:remove("enable_pvp") end
end)

test("combat: defeat drops the agent once", function()
	local a, _, inv = agent()
	inv:set_stack("main", 1, "mcl_core:diamond 3"); a.program.body[1] = B.new("forever")
	codebot.settings.run_offline = true; ok(codebot.runtime.start(a.id))
	codebot.combat.damage(a.id, 1000, {type = "generic"}); codebot.combat.damage(a.id, 1000, {type = "generic"})
	codebot.settings.run_offline = false
	local b = codebot.registry.get(a.id)
	eq({b.deployed, codebot.runtime.status(a.id)}, {false, "idle"})
	eq({dropped("codebot:agent"), dropped("mcl_core:diamond")}, {1, 0})
	local stack
	for _, o in ipairs(core.get_objects_inside_radius(HOME, 20)) do
		local e = o:get_luaentity(); if e and e.name == "__builtin:item" then stack = ItemStack(e.itemstring) end
	end
	local _, none = codebot.item.place(ItemStack(stack), "winner", HOME, 0); eq(none, nil)
	local _, c = codebot.item.place(stack, a.owner, HOME, 0)
	eq({c.id, c.health, #c.program.body}, {a.id, 20, 1})
	eq(codebot.registry.inventory(a.id):get_stack("main", 1):get_count(), 3)
	T.wait(0.3)
end)

test("combat: sensing scans once per step", function()
	local a = agent()
	mob(0, 0, 4)
	local loop, cond = B.new("forever"), B.new("if")
	cond.args.cond = B.new("near"); cond.args.cond.fields.target = "mobs"; loop.body = {cond}; a.program.body = {loop}
	codebot.settings.run_offline = true
	ok(codebot.runtime.start(a.id))
	local scans, old = 0, {}
	for _, f in ipairs({"get_objects_inside_radius", "objects_inside_radius", "get_objects_in_area", "objects_in_area"}) do
		old[f] = core[f]; core[f] = function(...) scans = scans + 1 return old[f](...) end
	end
	local good, err = pcall(codebot.runtime.tick, a.id, 0.1)
	for f, fn in pairs(old) do core[f] = fn end
	codebot.settings.run_offline = false
	ok(good, tostring(err)); eq(a.vm.status, "running"); eq(scans, 1, "scans in one step")
end)

test("combat: kills of players are logged", function()
	local a = agent()
	local lines, old = {}, core.log
	core.log = function(level, msg) lines[#lines + 1] = tostring(msg or level) end
	codebot.settings.offline_guard = true
	local good, err = pcall(function()
		attack(a, {player("tough", 0, 0, 1, 20)}); attack(a, {player("weak", 0, 0, 1, 1)})
	end)
	core.log = old; codebot.settings.offline_guard = false
	ok(good, tostring(err))
	local found = 0
	for _, l in ipairs(lines) do
		if l:find(a.id, 1, true) and l:find(a.owner, 1, true) and l:find("weak", 1, true) then found = found + 1 end
		no(l:find("tough", 1, true), "only kills")
	end
	eq(found, 1)
end)

test("combat: an agent that cannot be dropped survives", function()
	local a = agent()
	local old = core.add_item
	core.add_item = function() end
	local good, err = pcall(codebot.combat.damage, a.id, 1000, {type = "generic"})
	core.add_item = old
	ok(good, tostring(err)); eq({codebot.registry.get(a.id).deployed, a.health}, {true, 1})
end)

test("combat: defeat while its own program runs", function()
	local a = agent()
	local m = mob(0, 0, 1)
	local loop, hit = B.new("forever"), B.new("attack"); hit.fields.target = "mobs"; loop.body = {hit}; a.program.body = {loop}
	m.receive_damage = function() codebot.combat.damage(a.id, 1000, {type = "mob"}) return true end
	codebot.settings.run_offline = true
	ok(codebot.runtime.start(a.id)); T.wait(0.5)
	codebot.settings.run_offline = false
	eq({a.deployed, codebot.runtime.status(a.id), dropped("codebot:agent")}, {false, "idle", 1})
	eq(codebot.entity.object(a.id), nil)
end)

test("combat: real punches, explosions and arrows", function()
	local a = agent()
	local pvp = core.settings:get("enable_pvp")
	local _, shooter = mob(0, 0, 5)
	local o = codebot.entity.object(a.id)
	o:punch(shooter, 1, {full_punch_interval = 1, damage_groups = {fleshy = 3}}, vector.new(0, 0, -1)); eq(a.health, 17, "punch")
	mcl_explosions.explode(vector.offset(HOME, 0, 0, 2), 2, {}, nil); ok(a.health < 17, "explosion"); ok(a.deployed)
	T.wait(0.5); ok(vector.distance(o:get_pos(), vector.offset(HOME, 0, -0.5, 0)) < 0.1, "not knocked away")
	a.health = 20; _, shooter = mob(0, 0, 5)
	mcl_bows.shoot_arrow("mcl_bows:arrow", vector.offset(HOME, 0, 0, 3), vector.new(0, 0, -1), math.pi, shooter, 1, 4, false, nil, false)
	T.wait(1); ok(a.health < 20, "arrow")
	-- What another player shoots or blows up follows the same rule as a punch.
	a.health = 20; core.settings:set_bool("enable_pvp", false)
	for what, reason in pairs({arrow = {type = "arrow"}, explosion = {type = "explosion"}}) do
		reason.source = player("stranger", 0, 0, 3)
		o:get_luaentity():deal_damage(5, reason); eq(a.health, 20, "stranger's " .. what .. " without pvp")
		o:get_luaentity():deal_damage(5, {type = reason.type, direct = reason.source}); eq(a.health, 20, "only direct given")
		reason.source = player(a.owner, 0, 0, 3)
		o:get_luaentity():deal_damage(5, reason); eq(a.health, 15, "owner's " .. what); a.health = 20
		core.settings:set_bool("enable_pvp", true); reason.source = player("stranger", 0, 0, 3)
		o:get_luaentity():deal_damage(5, reason); eq(a.health, 15, "stranger's " .. what .. " with pvp"); a.health = 20
		core.settings:set_bool("enable_pvp", false)
	end
	if pvp then core.settings:set("enable_pvp", pvp) else core.settings:remove("enable_pvp") end
	for _, junk in ipairs({0 / 0, "x", -5, false}) do o:get_luaentity():deal_damage(junk, {type = "generic"}); eq(a.health, 20, tostring(junk)) end
end)

test("combat: respects protection", function()
	local a, h = agent()
	local own, victim = player(a.owner, 0, 0, 3), player("victim", 0, 0, 1)
	local old, asked = core.is_protected, {}
	core.is_protected = function(p, name) asked[#asked + 1] = {vector.round(p), name}; return p.z > HOME.z end
	local good, err = pcall(function()
		local r, hits = attack(a, {own, victim}); eq({r, #hits}, {false, 0}, "player in somebody else's area")
		eq(asked[1], {vector.offset(HOME, 0, 0, 1), a.owner}, "asks for the target's place and the owner")
		eq((attack(a, {own, player("raider", 0, 0, -1)})), true, "unprotected place")
		local m, o = mob(0, 0, 1); m.tamed = true; m.owner = "stranger"
		eq(h.action("attack", {target = "mobs"}), false, "somebody else's pet"); eq(m.health, 10); o:remove()
		m = mob(0, 0, 1); ok(h.action("attack", {target = "mobs"}), "wild mobs")
	end)
	core.is_protected = old; ok(good, tostring(err))
end)

test("combat: the defeated agent is not destroyed", function()
	local a = agent()
	ok(core.get_item_group("codebot:agent", "fire_immune") > 0, "fireproof")
	for x = -1, 1 do for z = -1, 1 do core.set_node(vector.offset(HOME, x, -2, z), {name = STONE}) end end
	core.set_node(vector.offset(HOME, 0, -1, 0), {name = "mcl_fire:eternal_fire"})
	codebot.combat.damage(a.id, 1000, {type = "generic"})
	local function item()
		for _, o in ipairs(core.get_objects_inside_radius(HOME, 20)) do
			local e = o:get_luaentity(); if e and e.name == "__builtin:item" and e.itemstring:find("codebot:agent") then return e end
		end
	end
	T.wait(3); local e = item(); ok(e, "survives fire")
	ok(e.age > 1, "Mineclonia only lets players collect items older than 1 s, age is " .. e.age)
	e.age = 250; T.wait(0.3); e.age = e.age + 60; T.wait(0.3); ok(item(), "never despawns")
	local blank = core.add_item(HOME, ItemStack("codebot:agent")):get_luaentity()
	blank.age = 1e6; T.wait(0.6); no(blank.object:is_valid(), "agents without a program are ordinary items")
end)

test("combat: a path search reads the players once", function()
	local a, h = agent()
	local crowd = {}
	for i = 1, 20 do crowd[i] = player("crowd" .. i, -10, 0, i) end
	local _, o = mob(0, 0, 5)
	for x = -1, 1 do for y = -1, 1 do for z = 4, 6 do
		if x ~= 0 or y ~= 0 or z ~= 5 then core.set_node(vector.offset(HOME, x, y, z), {name = STONE}) end
	end end end
	local calls, r, delay = 0, nil, nil
	battle(crowd, nil, function()
		local f = core.get_connected_players
		core.get_connected_players = function() calls = calls + 1 return f() end
		r, delay = h.action("approach", {target = "mobs"})
	end)
	ok(o:is_valid()); eq(r, false); ok(delay >= 1); ok(calls <= 2, calls .. " reads of the player list")
end)
end
