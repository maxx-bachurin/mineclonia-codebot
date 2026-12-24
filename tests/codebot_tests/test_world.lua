return function(T)
local B, P = codebot.blocks, codebot.program
local test, eq, ok, no = T.test, T.eq, T.ok, T.no
local STONE, DIRT, DIAMOND_ORE = "mcl_core:stone", "mcl_core:dirt", "mcl_core:stone_with_diamond"
local HOME = vector.new(7, 8, 7)

-- The whole test volume lies in one active mapblock: x, y, z in 1..14.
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
local function agent(creative)
	clean()
	serial = serial + 1
	local a = assert(codebot.registry.create("owner" .. serial, HOME, 0))
	a.creative = creative or false
	return a, codebot.world.host(a.id), codebot.registry.inventory(a.id)
end
local function put(dx, dy, dz, name, param2)
	local p = vector.offset(HOME, dx, dy, dz); core.set_node(p, {name = name, param2 = param2}); return p
end
local function at(dx, dy, dz) return core.get_node(vector.offset(HOME, dx, dy, dz)).name end
local function pos(a) local p = codebot.registry.get(a.id).pos; return {p.x, p.y, p.z} end
local function total(inv, name)
	local n = 0
	for _, s in ipairs(inv:get_list("main")) do if s:get_name() == name then n = n + s:get_count() end end
	return n
end
local function dropped(name)
	local n = 0
	for _, o in ipairs(core.get_objects_inside_radius(HOME, 20)) do
		local e = o:get_luaentity()
		if e and e.name == "__builtin:item" and e.itemstring ~= "" then
			local s = ItemStack(e.itemstring)
			if s:get_name() == name then n = n + s:get_count() end
		end
	end
	return n
end
-- Temporarily replaces core functions while fn runs.
local function with(over, fn)
	local old = {}
	for k, v in pairs(over) do old[k] = core[k]; core[k] = v end
	local good, err = pcall(fn)
	for k in pairs(over) do core[k] = old[k] end
	if not good then error(err, 0) end
end
local function owner_at(a, p)
	local fake = {is_player = function() return true end, get_pos = function() return vector.new(p) end,
		get_player_name = function() return a.owner end}
	return {get_player_by_name = function(n) if n == a.owner then return fake end end,
		is_creative_enabled = function() return false end}
end

test("world: setup is not protected", function()
	no(core.is_protected(HOME, "anyone"), "test area")
end)

test("world: move follows facing", function()
	local a, h = agent()
	ok(h.action("move", {dir = "forward"})); eq(pos(a), {7, 8, 8})
	ok(h.action("turn", {side = "right"})); eq(a.facing, 1)
	ok(h.action("move", {dir = "forward"})); eq(pos(a), {8, 8, 8})
	ok(h.action("move", {dir = "left"})); eq(pos(a), {8, 8, 9})
	ok(h.action("move", {dir = "right"})); ok(h.action("move", {dir = "back"})); eq(pos(a), {7, 8, 8})
	ok(h.action("move", {dir = "up"})); eq(pos(a), {7, 9, 8})
	ok(h.action("move", {dir = "down"})); eq(pos(a), {7, 8, 8})
	ok(h.action("face", {compass = "north"})); ok(h.action("turn", {side = "left"})); eq(a.facing, 3)
	for i, c in ipairs({"north", "east", "south", "west"}) do
		ok(h.action("face", {compass = c})); eq(a.facing, i - 1)
	end
	eq({h.sense("coord", {axis = "x"}), h.sense("coord", {axis = "y"}), h.sense("coord", {axis = "z"})}, {7, 8, 8})
end)

test("world: move is blocked", function()
	local a, h = agent()
	for _, n in ipairs({STONE, "mcl_core:lava_source", "mcl_stairs:slab_stone"}) do
		put(0, 0, 1, n)
		local r, delay = h.action("move", {dir = "forward"})
		eq(r, false, n); ok(delay >= 0.1, "delay"); eq(pos(a), {7, 8, 7}, n)
	end
	put(0, 0, 1, "mcl_core:water_source"); ok(h.action("move", {dir = "forward"}), "water")
	ok(h.action("move", {dir = "back"}))
	core.remove_node(vector.offset(HOME, 0, 0, 1))
	ok(codebot.registry.create("other", vector.offset(HOME, 0, 0, 1), 0))
	eq(h.action("move", {dir = "forward"}), false, "another agent")
	eq(h.sense("detect", {dir = "forward"}), true)
end)

test("world: unloaded ground is not ready", function()
	clean()
	local a = assert(codebot.registry.create("far", vector.new(3000, 3000, 3000), 0))
	local r, delay = codebot.world.host(a.id).action("move", {dir = "up"})
	eq(r, nil); eq(delay, 1)
end)

test("world: sensors", function()
	local _, h, inv = agent()
	eq(h.sense("detect", {dir = "forward"}), false); eq(h.sense("inspect", {dir = "forward"}), "air")
	put(0, 0, 1, STONE); put(0, 1, 0, "mcl_core:water_source")
	eq(h.sense("detect", {dir = "forward"}), true); eq(h.sense("detect", {dir = "up"}), false)
	eq(h.sense("inspect", {dir = "forward"}), STONE)
	eq(h.sense("block_is", {dir = "forward", item = STONE}), true)
	eq(h.sense("block_is", {dir = "forward", item = DIRT}), false)
	eq(h.sense("block_is", {dir = "forward", item = "no such thing"}), false)
	put(0, 0, 1, "mcl_fences:oak_fence")
	eq(h.sense("block_is", {dir = "forward", item = "mcl_fences:fence"}), true, "alias")
	inv:set_stack("main", 3, DIRT .. " 5")
	eq({h.sense("count", {slot = 3}), h.sense("count", {slot = 1}), h.sense("count", {slot = 0}),
		h.sense("count", {slot = 28}), h.sense("count", {slot = -1e9})}, {5, 0, 0, 0, 0})
	eq(h.sense("health", {}), 20)
end)

test("world: survival digging needs tools", function()
	local _, h, inv = agent()
	put(0, 0, 1, DIRT)
	local r, delay = h.action("dig", {dir = "forward"})
	ok(r, "dirt by hand"); ok(math.abs(delay - 0.75) < 0.01, "hand time " .. delay)
	eq(at(0, 0, 1), "air"); eq(total(inv, DIRT), 1)
	put(0, 0, 1, STONE)
	eq(h.action("dig", {dir = "forward"}), false, "stone by hand"); eq(at(0, 0, 1), STONE)
	inv:set_stack("main", 27, "mcl_tools:pick_wood")
	ok(h.action("dig", {dir = "forward"})); eq(total(inv, "mcl_core:cobble"), 1)
	ok(inv:get_stack("main", 27):get_wear() > 0, "wear")
	put(0, 0, 1, DIAMOND_ORE)
	eq(h.action("dig", {dir = "forward"}), false, "ore with wood"); eq(at(0, 0, 1), DIAMOND_ORE)
	inv:set_stack("main", 5, "mcl_tools:pick_iron")
	r, delay = h.action("dig", {dir = "forward"})
	ok(r); ok(delay >= 0.25 and delay < 3, "tool time " .. delay)
	eq(total(inv, "mcl_core:diamond"), 1); eq(dropped("mcl_core:diamond"), 0)
end)

test("world: tools break", function()
	local _, h, inv = agent()
	local s = ItemStack("mcl_tools:pick_wood"); s:set_wear(65535); inv:set_stack("main", 1, s)
	put(0, 0, 1, STONE); ok(h.action("dig", {dir = "forward"}))
	eq(total(inv, "mcl_tools:pick_wood"), 0); eq(total(inv, "mcl_core:cobble"), 1)
end)

test("world: creative digging", function()
	local a, h, inv = agent(true)
	inv:set_stack("main", 1, "mcl_tools:pick_wood")
	put(0, 0, 1, DIAMOND_ORE); ok(h.action("dig", {dir = "forward"}))
	eq(total(inv, "mcl_core:diamond"), 1); eq(inv:get_stack("main", 1):get_wear(), 0)
	put(0, 0, 1, "mcl_core:bedrock")
	eq(h.action("dig", {dir = "forward"}), false, "bedrock"); eq(at(0, 0, 1), "mcl_core:bedrock")
	for _, n in ipairs({"air", "mcl_core:water_source", "mcl_ocean:kelp_dirt"}) do
		put(0, 0, 1, n); eq(h.action("dig", {dir = "forward"}), false, n); eq(at(0, 0, 1), n)
	end
	with(owner_at(a, HOME), function()
		put(0, 0, 1, STONE); inv:set_list("main", {})
		eq(h.action("dig", {dir = "forward"}), false, "owner switched to survival"); eq(a.creative, false)
	end)
end)

test("world: protection uses the owner", function()
	local a, h, inv = agent(true)
	inv:set_stack("main", 1, STONE .. " 2"); put(0, 0, 1, STONE)
	local asked = {}
	with({is_protected = function(_, name) asked[name] = true return true end}, function()
		eq(h.action("dig", {dir = "forward"}), false); eq(h.action("place", {dir = "up"}), false)
	end)
	eq(asked, {[a.owner] = true}); eq(at(0, 0, 1), STONE); eq(at(0, 1, 0), "air"); eq(total(inv, STONE), 2)
	with({is_protected = function(_, name) return name ~= a.owner end}, function()
		ok(h.action("dig", {dir = "forward"}), "own area"); ok(h.action("place", {dir = "up"}), "own area")
	end)
end)

test("world: waits for unfinished chunks", function()
	local _, h, inv = agent(true)
	inv:set_stack("main", 1, STONE); put(0, 0, 1, STONE)
	local old = mcl_levelgen.is_protected_chunk
	mcl_levelgen.is_protected_chunk = function() return true end
	local good, err = pcall(function()
		for _, c in ipairs({{"dig", "forward"}, {"place", "up"}}) do
			local r, delay = h.action(c[1], {dir = c[2]}); eq(r, nil, c[1]); eq(delay, 1)
		end
	end)
	mcl_levelgen.is_protected_chunk = old
	ok(good, tostring(err)); eq(at(0, 0, 1), STONE); eq(total(inv, STONE), 1)
end)

test("world: full inventory spills", function()
	local _, h, inv = agent()
	for i = 1, 27 do inv:set_stack("main", i, "mcl_core:cobble 64") end
	put(0, 0, 1, DIRT); ok(h.action("dig", {dir = "forward"})); eq(dropped(DIRT), 1)
end)

test("world: containers keep their contents", function()
	local _, h, inv = agent(true)
	local p = put(0, 0, 1, "mcl_chests:chest_small")
	core.get_meta(p):get_inventory():set_stack("main", 1, DIRT .. " 7")
	ok(h.action("dig", {dir = "forward"}))
	eq(total(inv, DIRT) + dropped(DIRT), 7, "chest contents")
	p = put(0, 0, 1, "mcl_chests:violet_shulker_box_small")
	core.get_meta(p):get_inventory():set_stack("main", 1, DIRT .. " 9")
	ok(h.action("dig", {dir = "forward"}))
	eq(total(inv, "mcl_chests:violet_shulker_box") + dropped("mcl_chests:violet_shulker_box"), 1, "one shulker box")
end)

test("world: place", function()
	local a, h, inv = agent()
	eq(h.action("place", {dir = "forward"}), false, "empty slot")
	for i, n in ipairs({STONE, "mcl_core:glass", "mcl_trees:tree_oak", "mcl_stairs:stair_stone", "mcl_stairs:slab_stone",
		"mcl_furnaces:furnace", "mcl_chests:chest"}) do
		inv:set_stack("main", i, n .. " 2"); ok(h.action("select", {slot = i}))
		core.remove_node(vector.offset(HOME, 0, 0, 1))
		ok(h.action("place", {dir = "forward"}), n); no(at(0, 0, 1) == "air", n)
		eq(inv:get_stack("main", i):get_count(), 1, n .. " consumed")
	end
	a.selected = 1
	eq(h.action("place", {dir = "forward"}), false, "occupied"); eq(total(inv, STONE), 1)
	put(0, 0, 1, "mcl_core:water_source"); ok(h.action("place", {dir = "forward"}), "into water")
end)

test("world: place refuses what needs a player", function()
	local _, h, inv = agent(true)
	for _, n in ipairs({"mcl_doors:door_oak", "mcl_beds:bed_red_bottom", "mcl_trees:sapling_oak", "mcl_torches:torch",
		"mcl_flowers:poppy", "mcl_core:diamond", "mcl_tools:pick_iron", "codebot:agent"}) do
		inv:set_stack("main", 1, n)
		eq(h.action("place", {dir = "forward"}), false, n)
		eq(at(0, 0, 1), "air", n); eq(total(inv, n), 1, n)
	end
end)

test("world: failing callbacks of other mods are contained", function()
	local _, h, inv = agent(true)
	local boom = function() error("boom") end
	table.insert(core.registered_on_dignodes, boom); table.insert(core.registered_on_placenodes, boom)
	inv:set_stack("main", 1, STONE); put(0, 0, 1, DIRT)
	local good, err = pcall(function()
		ok(h.action("dig", {dir = "forward"})); ok(h.action("place", {dir = "forward"}))
	end)
	table.remove(core.registered_on_dignodes); table.remove(core.registered_on_placenodes)
	ok(good, tostring(err)); eq(total(inv, STONE), 0); eq(total(inv, DIRT), 1); eq(at(0, 0, 1), STONE)
end)

test("world: drop and collect conserve items", function()
	local _, h, inv = agent()
	eq(h.action("drop", {dir = "forward", n = 1}), false, "empty slot")
	inv:set_stack("main", 1, DIRT .. " 10")
	ok(h.action("drop", {dir = "forward", n = 4})); eq({total(inv, DIRT), dropped(DIRT)}, {6, 4})
	ok(h.action("drop", {dir = "forward", n = 1e9})); eq({total(inv, DIRT), dropped(DIRT)}, {0, 10})
	for i = 1, 27 do inv:set_stack("main", i, "mcl_core:cobble 64") end
	inv:set_stack("main", 9, DIRT .. " 61")
	ok(h.action("collect", {})); eq({total(inv, DIRT), dropped(DIRT)}, {64, 7})
	eq(h.action("collect", {}), false, "nothing fits"); eq(dropped(DIRT), 7)
	put(0, 0, 1, STONE); inv:set_stack("main", 1, DIRT)
	eq(h.action("drop", {dir = "forward", n = 1}), false, "into stone"); eq(inv:get_stack("main", 1):get_count(), 1)
end)

test("world: select, say, come", function()
	local a, h = agent()
	for _, s in ipairs({0, 28, -5, 1e9}) do eq(h.action("select", {slot = s}), false, "slot " .. s) end
	ok(h.action("select", {slot = 27})); eq(a.selected, 27)
	local _, delay = h.action("say", {text = "hi"}); ok(delay >= 1, "chat spam")
	eq(h.action("come", {}), false, "owner offline")
	with(owner_at(a, vector.new(3, 8, 3)), function() ok(h.action("come", {})) end)
	ok(vector.distance(a.pos, vector.new(3, 8, 3)) <= 2.5); eq(core.get_node(a.pos).name, "air")
end)

test("registry: survives reload", function()
	local a, h, inv = agent()
	local s = ItemStack("mcl_tools:pick_iron"); s:set_wear(1234); s:get_meta():set_string("description", "Мой")
	inv:set_stack("main", 4, s)
	a.program.body[1] = B.new("forever"); a.friends = {"bob"}
	ok(h.action("move", {dir = "forward"})); ok(h.action("select", {slot = 4}))
	codebot.registry.save(a.id); codebot.registry.reload()
	local b = codebot.registry.get(a.id)
	no(rawequal(a, b), "fresh record")
	eq({b.owner, b.facing, b.selected, b.deployed, b.friends, b.format}, {a.owner, 0, 4, true, {"bob"}, 1})
	eq(pos(b), {7, 8, 8}); eq(b.program, a.program); ok(P.validate(b.program))
	local t = codebot.registry.inventory(a.id):get_stack("main", 4)
	eq({t:get_name(), t:get_wear(), t:get_meta():get_string("description")}, {"mcl_tools:pick_iron", 1234, "Мой"})
	eq(codebot.registry.inventory(a.id):get_size("main"), 27)
end)

test("registry: unreadable records are kept", function()
	local st = codebot.registry.storage
	st:set_string("agent:broken", "{nonsense"); st:set_string("agent:future", '{"format":99,"id":"future"}')
	codebot.registry.reload()
	eq(codebot.registry.get("broken"), nil); eq(codebot.registry.get("future"), nil)
	eq(st:get_string("agent:broken"), "{nonsense"); eq(st:get_string("agent:future"), '{"format":99,"id":"future"}')
	st:set_string("agent:broken", ""); st:set_string("agent:future", "")
end)

test("registry: limit and access", function()
	clean()
	local max = codebot.settings.max_agents
	for i = 1, max do ok(codebot.registry.create("greedy", vector.new(i, 2, 2), 0)) end
	local r, msg = codebot.registry.create("greedy", vector.new(1, 3, 3), 0)
	eq(r, nil); eq(type(msg), "string")
	local a = codebot.registry.create("modest", vector.new(1, 4, 4), 0); ok(a)
	ok(codebot.registry.can_access(a.id, "modest"))
	for _, n in ipairs({"greedy", ""}) do no(codebot.registry.can_access(a.id, n), n) end
	no(codebot.registry.can_access(a.id, nil)); no(codebot.registry.can_access("nope", "modest"))
	with({check_player_privs = function(n, p) return n == "admin" and (p == "protection_bypass" or p.protection_bypass == true) end},
		function() ok(codebot.registry.can_access(a.id, "admin")) end)
end)

test("item: pack and place keep everything", function()
	local a, _, inv = agent()
	inv:set_stack("main", 2, DIRT .. " 3"); a.program.body[1] = B.new("come")
	local stack = codebot.item.pack(a.id)
	eq(stack:get_name(), "codebot:agent"); eq(codebot.registry.get(a.id).deployed, false)
	eq({codebot.registry.create(a.owner, vector.new(1, 1, 1), 0).owner}, {a.owner}, "packed ones do not count")
	local rest, b = codebot.item.place(stack, "stranger", HOME, 0)
	eq(b, nil, "not the owner"); eq(rest:get_count(), 1)
	rest, b = codebot.item.place(stack, a.owner, HOME, 2)
	ok(b); eq({b.id, b.facing, b.deployed}, {a.id, 2, true}); eq(rest:get_count(), 0)
	eq(b.program.body[1].type, "come"); eq(codebot.registry.inventory(b.id):get_stack("main", 2):get_count(), 3)
end)

test("item: copies never duplicate contents", function()
	local a, _, inv = agent()
	inv:set_stack("main", 1, "mcl_core:diamond 9"); a.program.body[1] = B.new("come")
	local stack = codebot.item.pack(a.id); local copy = ItemStack(stack)
	local _, b = codebot.item.place(stack, a.owner, HOME, 0); ok(b)
	local rest, c = codebot.item.place(ItemStack(copy), a.owner, vector.new(3, 3, 3), 0)
	eq(c, nil, "survival"); eq(rest:get_count(), 1)
	with({is_creative_enabled = function() return true end}, function()
		_, c = codebot.item.place(copy, a.owner, vector.new(3, 3, 3), 0)
	end)
	ok(c, "creative"); no(c.id == a.id); eq(c.program, a.program); no(rawequal(c.program, a.program))
	ok(codebot.registry.inventory(c.id):is_empty("main"))
end)

test("item: craft recipe", function()
	local i, g, r, c = "mcl_core:iron_ingot", "mcl_core:glass", "mcl_redstone:redstone", "mcl_chests:chest"
	eq(core.get_craft_result({method = "normal", width = 3, items = {i, g, i, i, r, i, i, c, i}}).item:get_name(), "codebot:agent")
	eq(ItemStack("codebot:agent"):get_stack_max(), 1)
end)

test("entity: appears, returns and goes", function()
	local a = agent()
	codebot.entity.check_all()
	local o = codebot.entity.object(a.id)
	ok(o and o:get_pos(), "spawned"); ok(vector.distance(o:get_pos(), vector.offset(HOME, 0, -0.5, 0)) < 0.1, "position")
	codebot.entity.check_all(); ok(rawequal(codebot.entity.object(a.id), o) or codebot.entity.object(a.id) == o, "only one")
	o:remove(); T.wait(0.2)
	codebot.entity.check_all(); local back = codebot.entity.object(a.id)
	ok(back and back ~= o and back:get_pos(), "back")
	codebot.item.pack(a.id); T.wait(0.2)
	local left = 0
	for _, e in pairs(core.luaentities) do if e.name == "codebot:agent" and e.object:is_valid() then left = left + 1 end end
	eq(left, 0, "entities after packing")
end)

test("runtime: pauses without the owner", function()
	local a = agent()
	codebot.settings.run_offline = false
	a.program.body[1] = B.new("move")
	ok(codebot.runtime.start(a.id)); eq(codebot.runtime.status(a.id), "paused")
	codebot.runtime.tick(a.id, 10); eq(pos(a), {7, 8, 7})
	with(owner_at(a, HOME), function()
		eq(codebot.runtime.status(a.id), "running")
		for _ = 1, 4 do codebot.runtime.tick(a.id, 10) end
	end)
	eq(pos(a), {7, 8, 8}); eq(codebot.runtime.status(a.id), "done")
end)

test("runtime: honours delays and reports errors", function()
	local a = agent()
	codebot.settings.run_offline = true
	local w = B.new("wait"); w.args.sec.fields.value = 2
	a.program.body = {w, B.new("move")}
	eq(codebot.runtime.status(a.id), "idle"); ok(codebot.runtime.start(a.id))
	codebot.runtime.tick(a.id, 0.1)
	for _ = 1, 18 do codebot.runtime.tick(a.id, 0.1) end
	eq(pos(a), {7, 8, 7}, "still waiting")
	for _ = 1, 4 do codebot.runtime.tick(a.id, 0.1) end
	eq(pos(a), {7, 8, 8}, "waited")
	local bad = B.new("wait"); bad.args.sec = B.new("arith"); bad.args.sec.fields.op = "/"
	a.program.body = {bad}; ok(codebot.runtime.start(a.id)); codebot.runtime.tick(a.id, 1)
	eq(codebot.runtime.status(a.id), "error"); eq(a.vm.path, "body.1")
	codebot.runtime.stop(a.id); eq(codebot.runtime.status(a.id), "idle")
	codebot.item.pack(a.id); no(codebot.runtime.start(a.id), "packed")
	codebot.settings.run_offline = false
end)

test("runtime: a running program survives a restart", function()
	local a, _, inv = agent()
	codebot.settings.run_offline = true
	local rep = B.new("repeat"); rep.args.n.fields.value = 4
	rep.body = {B.new("move"), B.new("dig")}; rep.body[2].fields.dir = "down"
	for i = 1, 4 do put(0, -1, i, DIRT) end
	a.program.body = {rep}; ok(codebot.runtime.start(a.id))
	for _ = 1, 40 do
		codebot.runtime.tick(a.id, 5)
		codebot.registry.save(a.id); codebot.registry.reload()
	end
	eq(codebot.runtime.status(a.id), "done"); eq(pos(a), {7, 8, 11})
	eq(total(codebot.registry.inventory(a.id), DIRT), 4)
	codebot.settings.run_offline = false
end)

test("runtime: runs by itself through the entity", function()
	local a = agent()
	codebot.settings.run_offline = true
	local mv = B.new("move"); mv.args.n.fields.value = 3
	a.program.body = {mv}; ok(codebot.runtime.start(a.id)); codebot.entity.check_all()
	T.wait(4)
	eq(codebot.runtime.status(a.id), "done"); eq(pos(a), {7, 8, 10})
	ok(vector.distance(codebot.entity.object(a.id):get_pos(), vector.new(7, 7.5, 10)) < 0.1, "stands on the node's floor")
	codebot.settings.run_offline = false; clean()
end)

-- Review of phase 2a -----------------------------------------------------------------

test("registry: inventory access with a real player object", function()
	local a = agent()
	codebot.entity.check_all()
	-- Real players are userdata, not tables. Borrow an entity's userdata and give it a player's name.
	local obj = codebot.entity.object(a.id)
	eq(type(obj), "userdata")
	local methods = getmetatable(obj).__index
	if type(methods) ~= "table" then methods = getmetatable(obj) end
	local old_name, old_is = methods.get_player_name, methods.is_player
	local name
	methods.get_player_name = function() return name end; methods.is_player = function() return true end
	local good, err = pcall(function()
		local cb = core.detached_inventories["codebot:agent_" .. a.id]
		ok(cb, "detached inventory callbacks")
		for _, c in ipairs({{a.owner, 3}, {"thief", 0}}) do
			name = c[1]
			eq(obj:get_player_name(), name, "stand-in works")
			eq(cb.allow_put(nil, "main", 1, ItemStack(DIRT .. " 3"), obj), c[2], "put by " .. name)
			eq(cb.allow_take(nil, "main", 1, ItemStack(DIRT .. " 3"), obj), c[2], "take by " .. name)
			eq(cb.allow_move(nil, "main", 1, "main", 2, 3, obj), c[2], "move by " .. name)
		end
	end)
	methods.get_player_name = old_name; methods.is_player = old_is
	ok(good, tostring(err))
end)

test("registry: writes only what changed", function()
	local a = agent()
	codebot.settings.run_offline = true
	local real, writes = codebot.registry.storage, 0
	codebot.registry.storage = {
		set_string = function(_, k, v) writes = writes + 1 real:set_string(k, v) end,
		get_string = function(_, k) return real:get_string(k) end,
		get_keys = function() return real:get_keys() end,
	}
	local good, err = pcall(function()
		local counting = B.new("forever"); counting.body = {B.new("change_var")}
		for what, loop in pairs({["an empty loop"] = B.new("forever"), ["a counting loop"] = counting}) do
			a.program.body = {loop}; ok(codebot.runtime.start(a.id)); T.wait(1.2); writes = 0
			for _ = 1, 40 do codebot.runtime.tick(a.id, 0.02); T.wait(0.05) end
			ok(writes <= 1, writes .. " writes in 2 s of " .. what)
		end
		codebot.runtime.stop(a.id); T.wait(1.5); writes = 0; T.wait(2.5)
		eq(writes, 0, "writes while nothing happens")
	end)
	codebot.registry.storage = real; codebot.settings.run_offline = false
	ok(good, tostring(err))
end)

test("registry: positions follow the agents", function()
	local a, h = agent()
	local b = codebot.registry.create("watcher", vector.offset(HOME, 0, 0, 2), 2); local hb = codebot.world.host(b.id)
	eq(hb.sense("detect", {dir = "forward"}), false)
	ok(h.action("move", {dir = "forward"})); eq(hb.sense("detect", {dir = "forward"}), true, "moved in")
	ok(h.action("move", {dir = "up"})); eq(hb.sense("detect", {dir = "forward"}), false, "moved away")
	ok(h.action("move", {dir = "down"})); codebot.registry.save(a.id); codebot.registry.reload()
	eq(hb.sense("detect", {dir = "forward"}), true, "after reload")
	codebot.item.pack(a.id); eq(hb.sense("detect", {dir = "forward"}), false, "packed")
end)

test("item: limit also applies to placing packed agents", function()
	clean()
	local stacks = {}
	for i = 1, codebot.settings.max_agents + 1 do
		local a = assert(codebot.registry.create("hoarder", vector.new(2, 2, 2), 0))
		stacks[i] = codebot.item.pack(a.id)
	end
	for i, s in ipairs(stacks) do
		local rest, a = codebot.item.place(s, "hoarder", vector.new(i + 1, 5, 5), 0)
		if i <= codebot.settings.max_agents then ok(a, "agent " .. i) else eq(a, nil, "over the limit"); eq(rest:get_count(), 1) end
	end
end)

test("item: needs a free node", function()
	local a = agent(); local stack = codebot.item.pack(a.id)
	put(0, 0, 0, STONE)
	local rest, b = codebot.item.place(stack, a.owner, HOME, 0); eq(b, nil); eq(rest:get_count(), 1)
	core.remove_node(HOME); ok(codebot.registry.create("neighbour", HOME, 0))
	rest, b = codebot.item.place(rest, a.owner, HOME, 0); eq(b, nil, "another agent is there"); eq(rest:get_count(), 1)
end)

test("world: bugs are reported, not swallowed", function()
	local a = agent(true)
	codebot.settings.run_offline = true
	a.program.body = {B.new("dig")}; ok(codebot.runtime.start(a.id))
	local logged = {}
	with({get_node_or_nil = function() error("broken engine call") end,
		log = function(level, msg) logged[#logged + 1] = tostring(level) .. " " .. tostring(msg) end},
		function() codebot.runtime.tick(a.id, 1) end)
	codebot.settings.run_offline = false
	eq(codebot.runtime.status(a.id), "error"); eq(a.vm.error, "internal error")
	ok(table.concat(logged, "\n"):find("broken engine call", 1, true), "logged")
end)

test("world: failing callbacks are logged", function()
	local _, h = agent(true)
	put(0, 0, 1, DIRT)
	local logged = {}
	table.insert(core.registered_on_dignodes, function() error("boom from a mod") end)
	local good, err = pcall(with, {log = function(_, msg) logged[#logged + 1] = tostring(msg) end},
		function() ok(h.action("dig", {dir = "forward"})) end)
	table.remove(core.registered_on_dignodes)
	ok(good, tostring(err)); ok(table.concat(logged, "\n"):find("boom from a mod", 1, true), "logged")
end)

test("world: say names the owner", function()
	local a, h = agent()
	local sent = {}
	local function listener(name, d) return {is_player = function() return true end, get_player_name = function() return name end,
		get_pos = function() return vector.offset(HOME, d, 0, 0) end} end
	with({get_connected_players = function() return {listener("near", 5), listener("far", 60)} end,
		chat_send_player = function(n, m) sent[#sent + 1] = {n, m} end},
		function() ok(h.action("say", {text = "Привет"})) end)
	eq(sent, {{"near", "[codebot " .. a.owner .. "] Привет"}})
end)

test("world: unloaded targets are not ready", function()
	clean()
	local a = assert(codebot.registry.create("far2", vector.new(3000, 3000, 3000), 0)); a.creative = true
	codebot.registry.inventory(a.id):set_stack("main", 1, STONE)
	for _, n in ipairs({"dig", "place"}) do
		local r, delay = codebot.world.host(a.id).action(n, {dir = "up"}); eq(r, nil, n); eq(delay, 1)
	end
end)

test("world: creative digging is quick", function()
	local _, h, inv = agent(true)
	inv:set_stack("main", 1, "mcl_tools:pick_wood"); put(0, 0, 1, "mcl_core:obsidian")
	local r, delay = h.action("dig", {dir = "forward"}); ok(r); eq(delay, 0.25)
end)

test("world: players take up two nodes", function()
	local _, h = agent()
	local feet
	local p = {is_player = function() return true end, get_player_name = function() return "x" end,
		get_pos = function() return vector.offset(HOME, 0, feet, 1) end}
	with({get_connected_players = function() return {p} end}, function()
		for y, blocked in pairs({[-0.5] = true, [-1.5] = true, [-2.5] = false, [0.5] = false, [1] = false, [0.2] = true}) do
			feet = y; eq(h.sense("detect", {dir = "forward"}), blocked, "feet at " .. y)
		end
	end)
end)

test("world: sensors stay cheap with many agents", function()
	local _, h = agent()
	for i = 1, 300 do codebot.item.pack(codebot.registry.create("crowd" .. i, vector.new(1, 1, 1), 0).id) end
	local t = math.huge
	for _ = 1, 3 do
		local start = core.get_us_time()
		for _ = 1, 300 do h.sense("detect", {dir = "forward"}) end
		t = math.min(t, (core.get_us_time() - start) / 1000)
	end
	ok(t < 5, ("300 detects took %.1f ms"):format(t))
end)

test("entity: shows facing and teleports", function()
	local a, h = agent()
	codebot.entity.check_all(); T.wait(0.3)
	for f = 0, 3 do
		a.facing = f; T.wait(0.5)
		local d = core.yaw_to_dir(codebot.entity.object(a.id):get_yaw()); local want = core.facedir_to_dir(f)
		ok(vector.distance(d, want) < 0.1, "facing " .. f)
	end
	with(owner_at(a, vector.new(3, 12, 3)), function() ok(h.action("come", {})) end)
	T.wait(0.3)
	ok(vector.distance(codebot.entity.object(a.id):get_pos(), vector.offset(a.pos, 0, -0.5, 0)) < 0.1, "come is instant")
	eq(#codebot.entity.object(a.id):get_properties().textures, 3, "the model has three textures")
end)

-- Independent review of milestone 2a --------------------------------------------------

test("world: digging never destroys contents", function()
	local _, h, inv = agent(true)
	local record
	for n in pairs(core.registered_items) do if n:find("^mcl_jukebox:record_") then record = n end end
	ok(record, "a music disc")
	for _, c in ipairs({{"mcl_jukebox:jukebox", record}, {"mcl_campfires:campfire"}, {"mcl_beehives:beehive"},
		{"mcl_monster_eggs:monster_egg_stone"}, {"mcl_chests:chest_small", DIRT}, {"mcl_furnaces:furnace", DIRT}}) do
		local node, content = c[1], c[2]
		ok(core.registered_nodes[node], node)
		inv:set_list("main", {}); local p = put(0, 0, 1, node)
		local list
		if content then
			local ninv = core.get_meta(p):get_inventory()
			for l in pairs(ninv:get_lists()) do if l == "main" or l == "src" then list = l end end
			ok(list, "inventory of " .. node); ninv:set_stack(list, 1, content)
		end
		local result = h.action("dig", {dir = "forward"})
		if result then
			eq(at(0, 0, 1), "air", node)
			if content then eq(total(inv, content) + dropped(content), 1, "contents of " .. node) end
		else
			eq(at(0, 0, 1), node, "refused digging leaves the node"); ok(inv:is_empty("main"), node .. ": no drops when refused")
			if content then eq(core.get_meta(p):get_inventory():get_stack(list, 1):get_name(), content, node) end
		end
		for _, o in ipairs(core.get_objects_inside_radius(HOME, 20)) do
			local e = o:get_luaentity(); if e and e.name == "__builtin:item" then o:remove() end
		end
	end
end)

test("world: callbacks of other mods get vectors", function()
	local _, h, inv = agent(true)
	inv:set_stack("main", 1, STONE); put(0, 0, 1, DIRT)
	local seen = {}
	local function dug(p) seen.dug = p:add(vector.new(1, 0, 0)) end
	local function placed(p, _, _, _, _, pt) seen.placed = p:add(vector.new(1, 0, 0)); seen.under = pt.under:add(pt.above) end
	table.insert(core.registered_on_dignodes, dug); table.insert(core.registered_on_placenodes, placed)
	local good, err = pcall(function() ok(h.action("dig", {dir = "forward"})); ok(h.action("place", {dir = "forward"})) end)
	table.remove(core.registered_on_dignodes); table.remove(core.registered_on_placenodes)
	ok(good, tostring(err)); ok(seen.dug and seen.placed and seen.under, "all callbacks finished")
end)

test("world: every node can be placed and dug cleanly", function()
	local _, h, inv = agent(true)
	local names, failures, old_log, placed = {}, {}, core.log, 0
	for n in pairs(core.registered_nodes) do names[#names + 1] = n end
	table.sort(names)
	core.log = function(level, msg)
		if tostring(msg or level):find("callback failed", 1, true) then failures[#failures + 1] = tostring(msg or level) end
	end
	local good, err = pcall(function()
		for _, n in ipairs(names) do
			inv:set_list("main", {}); inv:set_stack("main", 1, n)
			if at(0, 0, 1) ~= "air" then core.set_node(vector.offset(HOME, 0, 0, 1), {name = "air"}) end
			if h.action("place", {dir = "forward"}) then
				placed = placed + 1
				if core.get_item_group(n, "falling_node") == 0 then no(at(0, 0, 1) == "air", n .. " placed") end ok(inv:get_stack("main", 1):is_empty(), n .. " taken")
				local before = at(0, 0, 1)
				if not h.action("dig", {dir = "forward"}) then eq(at(0, 0, 1), before, n .. " after refused dig") end
			else
				eq(at(0, 0, 1), "air", n .. " refused"); eq(inv:get_stack("main", 1):get_count(), 1, n .. " kept")
			end
		end
	end)
	core.log = old_log
	ok(good, tostring(err)); ok(placed > 1000, "placed " .. placed)
	eq(#failures, 0, "callback failures, first: " .. tostring(failures[1]))
end)

test("world: nothing is lost if an item cannot be spawned", function()
	local _, h, inv = agent()
	inv:set_stack("main", 1, DIRT .. " 5")
	with({add_item = function() return nil end}, function()
		eq(h.action("drop", {dir = "forward", n = 2}), false); eq(total(inv, DIRT), 5)
		for i = 1, 27 do inv:set_stack("main", i, "mcl_core:cobble 64") end
		put(0, 0, 1, DIRT); eq(h.action("dig", {dir = "forward"}), false); eq(at(0, 0, 1), DIRT)
	end)
end)

test("registry: inventories are private", function()
	clean()
	local old, args = core.create_detached_inventory, nil
	local a
	with({create_detached_inventory = function(...) args = {...} return old(...) end}, function()
		a = codebot.registry.create("private", HOME, 0); codebot.registry.inventory(a.id)
	end)
	eq(args[3], "private", "sent to the owner only")
end)

test("registry: inventory only within reach", function()
	local a = agent()
	ok(codebot.registry.can_use_inventory(a.id, a.owner, vector.offset(HOME, 5, 0, 0)))
	no(codebot.registry.can_use_inventory(a.id, a.owner, vector.offset(HOME, 20, 0, 0)), "far away")
	no(codebot.registry.can_use_inventory(a.id, "thief", HOME), "stranger"); no(codebot.registry.can_use_inventory(a.id, a.owner, nil))
	codebot.item.pack(a.id); no(codebot.registry.can_use_inventory(a.id, a.owner, HOME), "packed")
end)

test("registry: acting agents do not rewrite the program", function()
	local a, h, inv = agent(true)
	for i = 1, 400 do a.program.body[i] = B.new("come") end
	inv:set_stack("main", 1, STONE .. " 9"); codebot.registry.save(a.id); T.wait(1.2)
	local real, bytes = codebot.registry.storage, 0
	codebot.registry.storage = {
		set_string = function(_, k, v) bytes = bytes + #v real:set_string(k, v) end,
		get_string = function(_, k) return real:get_string(k) end, get_keys = function() return real:get_keys() end,
	}
	local good, err = pcall(function()
		for _ = 1, 5 do ok(h.action("place", {dir = "forward"})); ok(h.action("dig", {dir = "forward"})) end
		eq(bytes, 0, "bytes written at once"); T.wait(1.3); ok(bytes > 0 and bytes < 3000, bytes .. " bytes")
	end)
	codebot.registry.storage = real; ok(good, tostring(err))
	codebot.registry.reload(); eq(#codebot.registry.get(a.id).program.body, 400, "program is still there")
end)

test("registry: records per owner are limited and can be deleted", function()
	clean()
	local first, made = nil, 0
	for _ = 1, codebot.settings.max_stored + 5 do
		local a = codebot.registry.create("collector", vector.new(2, 2, 2), 0)
		if a then made = made + 1; first = first or a; codebot.item.pack(a.id) end
	end
	eq(made, codebot.settings.max_stored)
	local stack = ItemStack("codebot:agent"); stack:get_meta():set_string("codebot_id", first.id)
	eq((codebot.registry.delete("nope")), false)
	ok(codebot.registry.delete(first.id)); eq(codebot.registry.get(first.id), nil)
	codebot.registry.reload(); eq(codebot.registry.get(first.id), nil, "gone from storage")
	local _, b = codebot.item.place(stack, "collector", HOME, 0)
	ok(b, "an item of a deleted agent makes a new one"); ok(codebot.registry.inventory(b.id):is_empty("main"))
	no(codebot.registry.delete(b.id), "not while deployed")
end)

test("item: chat command", function()
	clean()
	local cmd = core.registered_chatcommands.codebot
	ok(cmd, "/codebot")
	local a = codebot.registry.create("cmdowner", HOME, 0)
	local function run(name, param, admin)
		local good, msg
		with({check_player_privs = function() return admin or false end}, function() good, msg = cmd.func(name, param) end)
		return good, tostring(msg)
	end
	local _, text = run("cmdowner", "list"); ok(text:find(a.id, 1, true), "own agents")
	_, text = run("nosy", "list cmdowner"); no(text:find(a.id, 1, true), "others are private")
	_, text = run("admin", "list cmdowner", true); ok(text:find(a.id, 1, true), "admins see all")
	no((run("cmdowner", "delete " .. a.id)), "still deployed"); codebot.item.pack(a.id)
	no((run("nosy", "delete " .. a.id)), "not the owner"); ok(codebot.registry.get(a.id))
	for _, junk in ipairs({"", "delete", "delete ../x", "frobnicate", "list a b c"}) do eq(type(select(2, run("nosy", junk))), "string", junk) end
	ok((run("cmdowner", "delete " .. a.id))); eq(codebot.registry.get(a.id), nil)
end)

test("registry: ids are never used twice", function()
	clean()
	local a = codebot.registry.create("first", HOME, 0); local id = a.id
	local stack = codebot.item.pack(id); ok(codebot.registry.delete(id))
	codebot.registry.reload()
	local b = codebot.registry.create("second", vector.offset(HOME, 3, 0, 0), 0)
	no(b.id == id, "id of a deleted agent was given to somebody else")
	local _, c = codebot.item.place(stack, "first", HOME, 0); ok(c, "the old item still makes a new agent")
end)

test("entity: nothing pushes it off its node", function()
	local a = agent()
	codebot.entity.check_all(); T.wait(0.3)
	local o = codebot.entity.object(a.id); local le = o:get_luaentity()
	ok(le._mcl_pistons_unmovable, "pistons"); ok(le._forbid_portal_teleportation, "portals")
	o:move_to(vector.offset(HOME, 1, 2, 0), true); o:set_acceleration(vector.new(0, -9, 0)); o:set_velocity(vector.new(1, 0, 0))
	T.wait(0.6); o = codebot.entity.object(a.id)
	ok(vector.distance(o:get_pos(), vector.offset(HOME, 0, -0.5, 0)) < 0.1, "back in place")
	eq({o:get_velocity(), o:get_acceleration()}, {vector.zero(), vector.zero()})
end)

test("entity: duplicates disappear", function()
	local a = agent()
	codebot.entity.check_all(); core.add_entity(vector.offset(HOME, 0, -0.5, 0), "codebot:agent", a.id)
	T.wait(0.5)
	local n = 0
	for _, e in pairs(core.luaentities) do if e.name == "codebot:agent" and e.agent_id == a.id then n = n + 1 end end
	eq(n, 1); ok(codebot.entity.object(a.id))
end)

test("item: on_place wrapper", function()
	clean()
	local said = {}
	local sneak = false
	local placer = {is_player = function() return true end, get_player_name = function() return "wrapper" end,
		get_pos = function() return vector.offset(HOME, 0, -0.5, -3) end, get_player_control = function() return {sneak = sneak} end}
	local pt = {type = "node", under = vector.offset(HOME, 0, -1, 0), above = HOME}
	local def = core.registered_items["codebot:agent"]
	local function use() return def.on_place(ItemStack("codebot:agent"), placer, pt):get_count() end
	local function mine() for _, a in ipairs(codebot.registry.list()) do if a.owner == "wrapper" and a.deployed then return a end end end
	with({chat_send_player = function(n, m) said[#said + 1] = n .. ":" .. m end}, function()
		core.set_node(pt.under, {name = STONE})
		with({is_protected = function() return true end}, function() eq(use(), 1, "protected"); eq(mine(), nil) end)
		eq(#said, 1, "tells the player why")
		eq(use(), 0); local a = mine(); ok(a); eq(a.facing, 0, "faces away from the placer"); eq(vector.new(a.pos), HOME)
		codebot.item.pack(a.id)
		local clicked = 0
		local nd = core.registered_nodes[STONE]; local old = rawget(nd, "on_rightclick")
		rawset(nd, "on_rightclick", function(_, _, _, s) clicked = clicked + 1 return s end)
		local good, err = pcall(function()
			eq(use(), 1, "opens the node instead"); eq(clicked, 1)
			sneak = true; eq(use(), 0, "sneaking places"); eq(clicked, 1)
		end)
		rawset(nd, "on_rightclick", old); ok(good, tostring(err))
	end)
end)

-- Optional gravity (spec 6.7) -------------------------------------------------------

test("gravity: defaults to hovering", function()
	local a, h = agent()
	eq(a.gravity, false, "new records default to hovering")
	codebot.entity.check_all(); ok(codebot.entity.object(a.id), "entity")
	T.wait(1.2); eq(pos(a), {7, 8, 7}, "an unsupported agent hovers by default")
	ok(h.action("move", {dir = "up"})); eq(pos(a), {7, 9, 7}); T.wait(1.2)
	eq(pos(a), {7, 9, 7}, "still hovering after moving up")
	ok(h.action("move", {dir = "down"})); eq(pos(a), {7, 8, 7})
end)

test("gravity: removing support starts a fall to the floor", function()
	clean()
	local a = assert(codebot.registry.create("falling", HOME, 0)); a.gravity = true
	put(0, -3, 0, STONE); put(0, -1, 0, STONE)
	codebot.entity.check_all(); local o = codebot.entity.object(a.id); ok(o, "entity")
	T.wait(0.3); eq(pos(a), {7, 8, 7}, "supported at the start")
	core.remove_node(vector.offset(HOME, 0, -1, 0))
	T.wait(1.5)
	eq(pos(a), {7, 6, 7}, "landed on the floor")
	ok(vector.distance(o:get_pos(), vector.new(7, 5.5, 7)) < 0.1, "the entity is on the floor")
	ok(codebot.registry.agent_at(vector.new(7, 6, 7)), "the landing cell is indexed")
	no(codebot.registry.agent_at(vector.new(7, 8, 7)), "the old cell is clear")
	eq(at(0, -3, 0), STONE, "the floor is intact")
end)

test("gravity: a multi-step move across a hole falls and resumes the VM", function()
	clean()
	local a = assert(codebot.registry.create("walker", HOME, 0)); a.gravity = true
	for z = 7, 11 do put(0, -3, z - 7, STONE) end
	put(0, -1, 0, STONE); put(0, -1, 1, STONE)
	put(0, 0, 4, STONE) -- at flight height in z=11: walking in the air must fail
	local mv = B.new("move"); mv.args.n.fields.value = 4; a.program.body = {mv}
	local old = codebot.settings.run_offline; codebot.settings.run_offline = true
	local good, err = pcall(function()
		ok(codebot.runtime.start(a.id)); local vm = a.vm; codebot.entity.check_all()
		T.wait(3)
		eq(codebot.runtime.status(a.id), "done", "the program finished after landing")
		ok(a.vm == vm, "the same VM resumed")
		eq(pos(a), {7, 6, 11}, "it fell into the hole, then went on along the floor")
		ok(codebot.registry.agent_at(vector.new(7, 6, 11)), "the final cell is indexed")
		no(codebot.registry.agent_at(vector.new(7, 8, 11)), "it did not cross the air")
	end)
	codebot.settings.run_offline = old; if not good then error(err, 0) end
end)

test("gravity: a move up lifts one cell and gravity pulls it back", function()
	clean()
	local a = assert(codebot.registry.create("lifter", HOME, 0)); a.gravity = true
	put(0, -1, 0, STONE)
	local mv = B.new("move"); mv.fields.dir = "up"; a.program.body = {mv}
	local old = codebot.settings.run_offline; codebot.settings.run_offline = true
	local good, err = pcall(function()
		ok(codebot.runtime.start(a.id)); codebot.entity.check_all()
		local max_y = 8
		for _ = 1, 40 do
			T.wait(0.05); local y = pos(a)[2]; if y > max_y then max_y = y end
			if codebot.runtime.status(a.id) == "done" then break end
		end
		T.wait(1)
		ok(max_y == 9, "the commanded move up lifted the bot one cell")
		eq(codebot.runtime.status(a.id), "done")
		eq(pos(a), {7, 8, 7}, "back on the floor")
	end)
	codebot.settings.run_offline = old; if not good then error(err, 0) end
end)

test("gravity: disabling it in midair halts descent", function()
	clean()
	local a = assert(codebot.registry.create("midair", HOME, 0)); a.gravity = true
	codebot.entity.check_all()
	local fell = false
	for _ = 1, 40 do T.wait(0.05); if pos(a)[2] < 8 then fell = true; break end end
	ok(fell, "the unsupported agent starts to fall")
	a.gravity = false; local p = pos(a); T.wait(0.8)
	eq(pos(a), p, "gravity off stops the fall at the current cell")
	ok(codebot.registry.agent_at(vector.new(p[1], p[2], p[3])), "the stopped cell is indexed")
end)

test("gravity: an unknown cell suspends the fall and the VM", function()
	local cases = {
		{what = "nil node", mock = function() return nil end},
		{what = "name unknown", mock = function() return {name = "unknown"} end},
		{what = "unregistered node", mock = function() return {name = "codebot_test:not_a_node"} end},
	}
	local old = codebot.settings.run_offline; codebot.settings.run_offline = true
	local good, err = pcall(function()
		for _, case in ipairs(cases) do
			clean()
			local a = assert(codebot.registry.create("unknown", HOME, 0)); a.gravity = true
			for z = 7, 11 do put(0, -3, z - 7, STONE) end
			local mv = B.new("move"); mv.args.n.fields.value = 2; a.program.body = {mv}
			ok(codebot.runtime.start(a.id)); codebot.entity.check_all()
			local real = core.get_node_or_nil
			core.get_node_or_nil = function(p)
				if p.x == 7 and p.y == 7 and p.z == 7 then return case.mock() end
				return real(p)
			end
			local first, first_err = pcall(function()
				T.wait(0.8); eq(pos(a), {7, 8, 7}, case.what .. ": the unknown cell suspends falling and the program")
			end)
			core.get_node_or_nil = real
			if not first then error(first_err, 0) end
			T.wait(2.5)
			eq(codebot.runtime.status(a.id), "done", case.what .. ": the VM resumes after landing")
			eq(pos(a), {7, 6, 9}, case.what .. ": it fell, landed, then moved on the floor")
		end
	end)
	codebot.settings.run_offline = old; if not good then error(err, 0) end
end)

test("gravity: solids, lava and another agent stop the fall", function()
	for _, material in ipairs({STONE, "mcl_core:lava_source"}) do
		clean()
		local a = assert(codebot.registry.create("obstacle", HOME, 0)); a.gravity = true
		put(0, -2, 0, material); codebot.entity.check_all(); T.wait(1)
		eq(pos(a), {7, 7, 7}, "rests above " .. material)
		eq(at(0, -2, 0), material, material .. " stays")
	end
	clean()
	local a = assert(codebot.registry.create("upper", HOME, 0)); a.gravity = true
	local b = assert(codebot.registry.create("lower", vector.offset(HOME, 0, -2, 0), 0))
	codebot.entity.check_all(); T.wait(1)
	eq(pos(a), {7, 7, 7}, "rests above the second agent")
	eq(pos(b), {7, 6, 7}, "the second agent stays")
	ok(codebot.registry.agent_at(vector.new(7, 7, 7)), "the cell above the second agent is indexed")
end)

test("gravity: persists through pack, placement, reload and old saves", function()
	local a = agent()
	eq(a.gravity, false, "new records hover by default")
	a.gravity = true; codebot.registry.save(a.id); codebot.registry.reload()
	local b = codebot.registry.get(a.id); ok(b); eq(b.gravity, true, "saved and reloaded")
	local stack = codebot.item.pack(a.id)
	local _, c = codebot.item.place(stack, b.owner, HOME, 0); ok(c, "placed again"); eq(c.gravity, true, "kept through packing and placement")
	codebot.registry.save(c.id); codebot.registry.reload(); eq(codebot.registry.get(c.id).gravity, true, "kept through another reload")
	local st = codebot.registry.storage
	local raw = core.parse_json(st:get_string("agent:" .. c.id)); raw.gravity = nil; st:set_string("agent:" .. c.id, core.write_json(raw))
	codebot.registry.reload(); local d = codebot.registry.get(c.id); ok(d, "an old record without gravity loads"); eq(d.gravity, false, "old saves default to hovering")
	raw = core.parse_json(st:get_string("agent:" .. c.id)); raw.gravity = "on"; st:set_string("agent:" .. c.id, core.write_json(raw))
	codebot.registry.reload(); d = codebot.registry.get(c.id); ok(d, "a malformed gravity value loads"); eq(d.gravity, false, "malformed values default to hovering")
end)

-- Read back by the second server start, see test_restart.lua.
test("restart: prepare", function()
	local a, _, inv = agent()
	for i = 1, 4 do put(0, -1, i, DIRT) end
	local rep = B.new("repeat"); rep.args.n.fields.value = 9; rep.body = {B.new("dig"), B.new("wait")}
	a.program.body = {rep}; a.friends = {"bob"}; a.facing = 2
	local s = ItemStack("mcl_tools:pick_iron"); s:set_wear(1234); inv:set_stack("main", 4, s)
	inv:set_stack("main", 27, "mcl_farming:wheat_seeds 7")
	codebot.settings.run_offline = true; ok(codebot.runtime.start(a.id))
	for _ = 1, 4 do codebot.runtime.tick(a.id, 5) end
	codebot.settings.run_offline = false
	codebot.registry.storage:set_string("restart_test", core.write_json({id = a.id, owner = a.owner, vm = a.vm}))
end)
end
