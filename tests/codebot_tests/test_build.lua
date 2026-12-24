-- Special placement, tilling and containers (spec 6.6).
return function(T)
local B, P = codebot.blocks, codebot.program
local test, eq, ok, no = T.test, T.eq, T.ok, T.no
local STONE, DIRT, GRASS = "mcl_core:stone", "mcl_core:dirt", "mcl_core:dirt_with_grass"
local HOME = vector.new(7, 8, 7)

local function remove_objects()
	for _, o in ipairs(core.get_objects_inside_radius(HOME, 20)) do if not o:is_player() then o:remove() end end
end
local function clean()
	for _, a in ipairs(codebot.registry.list()) do
		codebot.runtime.stop(a.id)
		if a.deployed then codebot.item.pack(a.id) end
	end
	for x = 1, 14 do for y = 1, 14 do for z = 1, 14 do
		local p = vector.new(x, y, z)
		if core.get_node(p).name ~= "air" then core.remove_node(p) end
	end end end
	remove_objects()
end
local serial = 0
local function agent(creative)
	clean()
	serial = serial + 1
	local a = assert(codebot.registry.create("builder" .. serial, HOME, 0))
	a.creative = creative or false
	return a, codebot.world.host(a.id), codebot.registry.inventory(a.id)
end
local function put(dx, dy, dz, name, param2)
	local p = vector.offset(HOME, dx, dy, dz); core.set_node(p, {name = name, param2 = param2}); return p
end
local function floor(name) for x = -2, 2 do for z = -2, 3 do put(x, -1, z, name) end end end
local function at(dx, dy, dz) return core.get_node(vector.offset(HOME, dx, dy, dz)).name end
local function total(inv, name, list)
	local n = 0
	for _, s in ipairs(inv:get_list(list or "main")) do if s:get_name() == name then n = n + s:get_count() end end
	return n
end
local function objects(kind) -- chests have an entity for their lid
	local n = 0
	for _, o in ipairs(core.get_objects_inside_radius(HOME, 20)) do
		local e = o:get_luaentity()
		if e and e.name ~= "codebot:agent" and (not kind or e.name == kind) and o:is_valid() then n = n + 1 end
	end
	return n
end
local function protecting(where, fn)
	local old = core.is_protected
	core.is_protected = function(p, name) return where(p, name) end
	local good, err = pcall(fn)
	core.is_protected = old
	if not good then error(err, 0) end
end
local function ahead(p) return vector.equals(vector.round(p), vector.offset(HOME, 0, 0, 1)) end

test("build: torches", function()
	local a, h, inv = agent()
	inv:set_stack("main", 1, "mcl_torches:torch 5")
	eq(h.action("place", {dir = "forward"}), false, "no support"); eq(at(0, 0, 1), "air")
	put(0, 0, 2, STONE)
	local r, delay = h.action("place", {dir = "forward"}); ok(r, "on the wall"); ok(delay >= 0.25)
	eq(at(0, 0, 1), "mcl_torches:torch_wall"); eq(core.get_node(vector.offset(HOME, 0, 0, 1)).param2, 4)
	eq(total(inv, "mcl_torches:torch"), 4)
	core.remove_node(vector.offset(HOME, 0, 0, 1)); put(0, -1, 1, STONE)
	ok(h.action("place", {dir = "forward"})); eq(at(0, 0, 1), "mcl_torches:torch", "the floor comes first")
	core.remove_node(vector.offset(HOME, 0, 0, 1))
	protecting(function(p, name) eq(name, a.owner); return ahead(p) end, function()
		eq(h.action("place", {dir = "forward"}), false, "protected")
	end)
	eq(total(inv, "mcl_torches:torch"), 3); eq(at(0, 0, 1), "air")
end)

test("build: plants need their ground", function()
	local _, h, inv = agent()
	local function try(item, ground, expect)
		remove_objects(); put(0, 0, 1, "air"); put(0, -1, 1, ground); inv:set_stack("main", 1, item .. " 2")
		local what = item .. " on " .. ground
		eq(h.action("place", {dir = "forward"}), expect ~= nil, what)
		eq(at(0, 0, 1), expect or "air", what); eq(inv:get_stack("main", 1):get_count(), expect and 1 or 2, what)
		eq(objects(), 0, what)
	end
	try("mcl_farming:wheat_seeds", "mcl_farming:soil", "mcl_farming:wheat_1"); try("mcl_farming:wheat_seeds", STONE)
	try("mcl_farming:carrot_item", "mcl_farming:soil", "mcl_farming:carrot_1"); try("mcl_farming:carrot_item", STONE)
	try("mcl_trees:sapling_oak", DIRT, "mcl_trees:sapling_oak"); try("mcl_trees:sapling_oak", STONE)
	try("mcl_flowers:poppy", GRASS, "mcl_flowers:poppy"); try("mcl_flowers:poppy", STONE)
end)

test("build: doors and beds are placed whole", function()
	local _, h, inv = agent()
	floor(STONE)
	local function count(name) return total(inv, name) end
	inv:set_stack("main", 1, "mcl_doors:door_oak 3")
	ok(h.action("place", {dir = "forward"})); eq(count("mcl_doors:door_oak"), 2)
	ok(at(0, 0, 1):find("^mcl_doors:door_oak_b_"), at(0, 0, 1)); ok(at(0, 1, 1):find("^mcl_doors:door_oak_t_"), at(0, 1, 1))
	put(0, 1, 1, "air"); put(0, 0, 1, "air"); put(0, 1, 1, STONE)
	eq(h.action("place", {dir = "forward"}), false, "no room above"); eq({at(0, 0, 1), at(0, 1, 1)}, {"air", STONE})
	put(0, 1, 1, "air")
	protecting(function(p) return vector.round(p).y > HOME.y end, function()
		eq(h.action("place", {dir = "forward"}), false, "upper half protected")
	end)
	eq({at(0, 0, 1), at(0, 1, 1)}, {"air", "air"}); eq(count("mcl_doors:door_oak"), 2)

	inv:set_stack("main", 1, "mcl_beds:bed_red_bottom")
	eq(h.action("place", {dir = "back"}), false, "the head would be inside the agent")
	eq({at(0, 0, -1), at(0, 0, 0)}, {"air", "air"}); eq(count("mcl_beds:bed_red_bottom"), 1)
	protecting(function(p) return vector.round(p).z > HOME.z + 1 end, function()
		eq(h.action("place", {dir = "forward"}), false, "head protected")
	end)
	eq({at(0, 0, 1), at(0, 0, 2)}, {"air", "air"})
	ok(h.action("place", {dir = "forward"})); eq({at(0, 0, 1), at(0, 0, 2)}, {"mcl_beds:bed_red_bottom", "mcl_beds:bed_red_top"})
	eq(count("mcl_beds:bed_red_bottom"), 0); eq(objects(), 0)
	h.action("turn", {side = "right"}); inv:set_stack("main", 1, "mcl_beds:bed_red_bottom")
	ok(h.action("place", {dir = "forward"})); eq({at(1, 0, 0), at(2, 0, 0)}, {"mcl_beds:bed_red_bottom", "mcl_beds:bed_red_top"}, "east")
end)

test("build: items that are not blocks are refused", function()
	local _, h, inv = agent(true)
	floor(STONE)
	for _, item in ipairs({"mcl_buckets:bucket_water", "mcl_buckets:bucket_lava", "mcl_potions:water_splash", "mcl_boats:boat_oak",
		"mobs_mc:cow", "mcl_bone_meal:bone_meal", "mcl_minecarts:minecart", "mcl_fire:fire_charge", "mcl_core:water_source",
		"mcl_core:lava_source", "mcl_end:crystal", "mcl_core:apple", "mcl_tools:sword_iron", "codebot:agent"}) do
		if core.registered_items[item] then
			inv:set_stack("main", 1, item); local name = inv:get_stack("main", 1):get_name()
			eq(h.action("place", {dir = "forward"}), false, item); eq(at(0, 0, 1), "air", item)
			eq(inv:get_stack("main", 1):get_name(), name, item); eq(objects(), 0, item)
		end
	end
end)

-- Every item in the game either ends up in the world and costs exactly one, or nothing at all happens.
test("build: every item, all or nothing", function()
	local _, h, inv = agent(true)
	local function shot()
		local s = {}
		for x = -2, 2 do for y = -2, 3 do for z = -1, 4 do
			local n = core.get_node(vector.offset(HOME, x, y, z)); s[#s + 1] = n.name .. "/" .. n.param2
		end end end
		return s
	end
	local function same(a, b) for i = 1, #a do if a[i] ~= b[i] then return a[i] .. " became " .. b[i] end end end
	local names, failures, old_log, worked = {}, {}, core.log, 0
	for n, d in pairs(core.registered_items) do if n ~= "" and n ~= "ignore" and n ~= "unknown" and d.type ~= "tool" then names[#names + 1] = n end end
	table.sort(names)
	core.log = function(level, msg)
		msg = tostring(msg or level)
		if msg:find("callback failed", 1, true) then failures[#failures + 1] = msg end
	end
	local good, err = pcall(function()
		for _, ground in ipairs({GRASS, "mcl_farming:soil_wet"}) do
			floor(ground); local empty = shot()
			for _, n in ipairs(names) do
				inv:set_list("main", {}); inv:set_stack("main", 1, n .. " 2"); local had = inv:get_stack("main", 1):get_count()
				if h.action("place", {dir = "forward"}) then
					worked = worked + 1
					if core.get_item_group(n, "falling_node") == 0 then no(at(0, 0, 1) == "air", n .. " placed") end
					eq(total(inv, inv:get_stack("main", 1):get_name()), had - 1, n .. " costs one")
				else
					eq(same(empty, shot()), nil, n .. " refused"); eq(inv:get_stack("main", 1):get_count(), had, n .. " kept")
					eq(objects(), 0, n .. " refused, objects")
				end
				if same(empty, shot()) then
					for y = 3, 0, -1 do for x = -2, 2 do for z = -1, 4 do
						if at(x, y, z) ~= "air" then core.set_node(vector.offset(HOME, x, y, z), {name = "air"}) end
					end end end
					floor(ground)
				end
				remove_objects()
			end
		end
	end)
	core.log = old_log
	ok(good, tostring(err)); ok(worked > 2500, "worked: " .. worked)
	eq(#failures, 0, "callback failures, first: " .. tostring(failures[1]))
end)

-- Doors, beds and the like: digging gives back at most what was placed and leaves no halves behind.
test("build: special items can be dug again", function()
	local _, h, inv = agent()
	local names, bad, dug = {}, {}, 0
	for n, d in pairs(core.registered_items) do
		if n ~= "" and d.type ~= "tool" and (d.type == "craft" or not d.walkable or rawget(d, "on_place")) then names[#names + 1] = n end
	end
	table.sort(names)
	local function lying(name)
		local n = 0
		for _, o in ipairs(core.get_objects_inside_radius(HOME, 20)) do
			local e = o:get_luaentity()
			if e and e.name == "__builtin:item" and o:is_valid() then local s = ItemStack(e.itemstring); if s:get_name() == name then n = n + s:get_count() end end
		end
		return n
	end
	for _, ground in ipairs({GRASS, "mcl_farming:soil_wet"}) do
		floor(ground)
		for _, n in ipairs(names) do
			inv:set_list("main", {}); inv:set_stack("main", 1, n .. " 2"); local name, had = inv:get_stack("main", 1):get_name(), inv:get_stack("main", 1):get_count()
			inv:set_stack("main", 27, "mcl_tools:pick_diamond"); inv:set_stack("main", 26, "mcl_tools:axe_diamond")
			if h.action("place", {dir = "forward"}) then
				local node = at(0, 0, 1)
				if h.action("dig", {dir = "forward"}) then
					dug = dug + 1
					local now = total(inv, name) + lying(name)
					local crop = node ~= name and core.get_item_group(node, "plant") > 0 -- these drop a random number of seeds, for players too
					if now > had and not crop then bad[#bad + 1] = n .. " became " .. now end
					for x = -1, 1 do for y = 0, 2 do for z = 0, 2 do
						local whole = node:find("door_") or node:find("bed_") or core.get_item_group(node, "double_plant") > 0
						if whole and at(x, y, z) ~= "air" then bad[#bad + 1] = node .. " left " .. at(x, y, z) end
					end end end
				end
				for x = -2, 2 do for y = 0, 3 do for z = -1, 3 do if at(x, y, z) ~= "air" then put(x, y, z, "air") end end end end
				floor(ground)
			end
			remove_objects()
		end
	end
	ok(dug > 200, "dug " .. dug); eq(#bad, 0, table.concat(bad, "; "):sub(1, 1500))
end)

test("build: a refused item does not touch the neighbours", function()
	local _, h, inv = agent()
	local p = put(1, 0, 1, "mcl_furnaces:furnace"); put(0, -1, 1, STONE); put(0, 0, 2, STONE)
	core.get_node_timer(p):start(1); inv:set_stack("main", 1, "mcl_farming:wheat_seeds")
	local old, touched = core.swap_node, {}
	core.swap_node = function(q, n) touched[#touched + 1] = core.pos_to_string(q) return old(q, n) end
	local good, r = pcall(h.action, "place", {dir = "forward"})
	core.swap_node = old; ok(good, tostring(r)); eq(r, false)
	for _, q in ipairs(touched) do eq(q, core.pos_to_string(vector.offset(HOME, 0, 0, 1)), "only the target may be restored") end
end)

test("build: the owner is not punished or disturbed", function()
	local a, h, inv = agent()
	floor("mcl_farming:soil")
	local reports, forms = 0, 0
	local old_report, old_form = core.record_protection_violation, core.show_formspec
	local function report() reports = reports + 1 end
	local function form() forms = forms + 1 end
	core.record_protection_violation, core.show_formspec = report, form
	local good, err = pcall(function()
		protecting(function(p) return not ahead(p) end, function()
			for _, item in ipairs({"mcl_farming:wheat_seeds", "mcl_beds:bed_red_bottom", "mcl_chests:violet_shulker_box", "mcl_candles:candle_1", "mcl_doors:door_oak"}) do
				inv:set_stack("main", 1, item); local n = inv:get_stack("main", 1):get_count()
				if not h.action("place", {dir = "forward"}) then eq(inv:get_stack("main", 1):get_count(), n, item); eq(at(0, 0, 1), "air", item) end
				put(0, 0, 1, "air")
			end
		end)
		eq(reports, 0, "violations reported for the owner")
		floor(STONE); inv:set_stack("main", 1, "mcl_signs:wall_sign_oak"); ok(h.action("place", {dir = "forward"}), "a sign"); eq(forms, 0, "no window for the owner")
		ok(rawequal(core.record_protection_violation, report) and rawequal(core.show_formspec, form), "restored")
		-- Also restored after an error in the handler.
		local def = core.registered_items["mcl_torches:torch"]; local old = def.on_place
		rawset(def, "on_place", function() error("boom") end); put(0, 0, 1, "air"); inv:set_stack("main", 1, "mcl_torches:torch")
		local g, r = pcall(h.action, "place", {dir = "forward"}); rawset(def, "on_place", old); ok(g, tostring(r)); eq(r, false)
		ok(rawequal(core.record_protection_violation, report) and rawequal(core.show_formspec, form), "restored after an error")
	end)
	core.record_protection_violation, core.show_formspec = old_report, old_form
	ok(good, tostring(err))
end)

test("build: till", function()
	local a, h, inv = agent()
	local function try(ground, expect, what)
		put(0, -1, 0, ground)
		eq(h.action("till", {dir = "down"}), expect ~= nil, what or ground); eq(at(0, -1, 0), expect or ground, what or ground)
	end
	try(DIRT, nil, "no hoe")
	inv:set_stack("main", 5, "mcl_farming:hoe_iron")
	try(DIRT, "mcl_farming:soil"); local wear = inv:get_stack("main", 5):get_wear(); ok(wear > 0, "wears")
	try(GRASS, "mcl_farming:soil"); try("mcl_core:coarse_dirt", DIRT)
	wear = inv:get_stack("main", 5):get_wear()
	try(STONE); try("air")
	protecting(function() return true end, function() try(DIRT, nil, "protected") end)
	eq(inv:get_stack("main", 5):get_wear(), wear, "no wear without work")
	a.creative = true; inv:set_list("main", {}); try(DIRT, "mcl_farming:soil", "creative")
	put(0, 0, 1, DIRT); put(0, 1, 1, STONE); eq(h.action("till", {dir = "forward"}), false, "covered")
end)

test("build: put and take", function()
	local a, h, inv = agent()
	local p = put(0, 0, 1, "mcl_chests:chest_small"); local chest = core.get_meta(p):get_inventory()
	inv:set_stack("main", 1, DIRT .. " 10")
	local r, delay = h.action("put", {dir = "forward", n = 4}); ok(r); ok(delay >= 0.25)
	eq({total(inv, DIRT), total(chest, DIRT)}, {6, 4})
	for _, n in ipairs({0, -3, 0 / 0}) do eq(h.action("put", {dir = "forward", n = n}), false); eq(h.action("take", {dir = "forward", n = n}), false) end
	ok(h.action("put", {dir = "forward", n = 1e9})); eq({total(inv, DIRT), total(chest, DIRT)}, {0, 10})
	eq(h.action("put", {dir = "forward", n = 1}), false, "empty slot")
	ok(h.action("take", {dir = "forward", n = 3})); eq({total(inv, DIRT), total(chest, DIRT)}, {3, 7})

	local sword = ItemStack("mcl_tools:sword_iron"); sword:set_wear(1234); sword:get_meta():set_string("name", "Excalibur")
	inv:set_stack("main", 1, sword); ok(h.action("put", {dir = "forward", n = 1}))
	for i = 1, 27 do inv:set_stack("main", i, "mcl_core:cobble 64") end
	eq(h.action("take", {dir = "forward", n = 64}), false, "agent is full"); eq(total(chest, DIRT), 7)
	inv:set_stack("main", 9, ""); ok(h.action("take", {dir = "forward", n = 64}), "one slot free")
	eq(total(inv, DIRT) + total(chest, DIRT) + total(inv, "mcl_tools:sword_iron") + total(chest, "mcl_tools:sword_iron"), 8, "nothing lost")
	inv:set_list("main", {}); ok(h.action("take", {dir = "forward", n = 64}))
	local all = {}; for _, inv2 in ipairs({inv, chest}) do for _, s in ipairs(inv2:get_list("main")) do if s:get_name() == "mcl_tools:sword_iron" then all[#all + 1] = s end end end
	if #all == 1 then eq({all[1]:get_wear(), all[1]:get_meta():get_string("name")}, {1234, "Excalibur"}) end

	chest:set_list("main", {}); for i = 1, 26 do chest:set_stack("main", i, "mcl_core:cobble 64") end
	chest:set_stack("main", 27, DIRT .. " 60"); inv:set_list("main", {}); inv:set_stack("main", 1, DIRT .. " 10")
	ok(h.action("put", {dir = "forward", n = 10}), "what fits"); eq({total(inv, DIRT), total(chest, DIRT)}, {6, 64})
	eq(h.action("put", {dir = "forward", n = 10}), false, "chest is full"); eq(total(inv, DIRT), 6)
	protecting(function(q, name) eq(name, a.owner); return ahead(q) end, function()
		eq(h.action("take", {dir = "forward", n = 1}), false, "protected"); chest:set_list("main", {})
		eq(h.action("put", {dir = "forward", n = 1}), false, "protected")
	end)
	for _, node in ipairs({"air", STONE, "mcl_chests:ender_chest_small", "mcl_jukebox:jukebox", "mcl_brewing:stand_000", "mcl_books:bookshelf"}) do
		put(0, 0, 1, node); eq(h.action("put", {dir = "forward", n = 1}), false, node); eq(h.action("take", {dir = "forward", n = 1}), false, node)
	end
	eq(total(inv, DIRT), 6)
end)

test("build: kinds of containers", function()
	local _, h, inv = agent()
	for _, node in ipairs({"mcl_barrels:barrel_closed", "mcl_hoppers:hopper", "mcl_dispensers:dispenser", "mcl_chests:violet_shulker_box_small", "mcl_chests:trapped_chest_small"}) do
		ok(core.registered_nodes[node], node); local p = put(0, 0, 1, node); inv:set_list("main", {}); inv:set_stack("main", 1, DIRT .. " 5")
		if node:find("shulker") then core.get_meta(p):get_inventory():set_size("main", 27) end -- done by after_place_node in the game
		ok(h.action("put", {dir = "forward", n = 5}), node); eq(total(inv, DIRT), 0, node)
		ok(h.action("take", {dir = "forward", n = 5}), node); eq(total(inv, DIRT), 5, node)
	end
	put(0, 0, 1, "mcl_chests:violet_shulker_box_small"); inv:set_list("main", {}); inv:set_stack("main", 1, "mcl_chests:violet_shulker_box")
	eq(h.action("put", {dir = "forward", n = 1}), false, "no box inside a box"); no(inv:is_empty("main"))

	put(0, 0, 1, "mcl_chests:chest_small", 0); put(1, 0, 1, "mcl_chests:chest_small", 0) -- they join by themselves
	local left = core.get_meta(vector.offset(HOME, 0, 0, 1)):get_inventory(); local right = core.get_meta(vector.offset(HOME, 1, 0, 1)):get_inventory()
	eq({at(0, 0, 1), at(1, 0, 1), left:get_size("main"), right:get_size("main")}, {"mcl_chests:chest_left", "mcl_chests:chest_right", 27, 27})
	for i = 1, 26 do left:set_stack("main", i, "mcl_core:cobble 64") end
	left:set_stack("main", 27, DIRT .. " 62"); inv:set_stack("main", 1, DIRT .. " 5")
	ok(h.action("put", {dir = "forward", n = 5})); eq({total(left, DIRT), total(right, DIRT), total(inv, DIRT)}, {64, 3, 0}, "both halves")
	left:set_list("main", {}); ok(h.action("take", {dir = "forward", n = 2})); eq({total(right, DIRT), total(inv, DIRT)}, {1, 2})
	h.action("move", {dir = "right"}); left:set_stack("main", 1, STONE .. " 1")
	ok(h.action("take", {dir = "forward", n = 64}), "from the right half"); eq({total(inv, STONE), total(inv, DIRT)}, {1, 3})
end)

test("build: furnace", function()
	local _, h, inv = agent()
	local p = put(0, 0, 1, "mcl_furnaces:furnace"); local f = core.get_meta(p):get_inventory()
	local function feed(item, dir) inv:set_list("main", {}); inv:set_stack("main", 1, item); return h.action("put", {dir = dir or "forward", n = 1}) end
	core.get_node_timer(p):stop()
	ok(feed("mcl_core:coal_lump")); eq(f:get_stack("fuel", 1):get_name(), "mcl_core:coal_lump"); ok(core.get_node_timer(p):is_started(), "furnace starts")
	ok(feed("mcl_raw_ores:raw_iron")); eq(f:get_stack("src", 1):get_name(), "mcl_raw_ores:raw_iron")
	eq(feed(DIRT), false, "dirt neither burns nor cooks"); eq(total(inv, DIRT), 1)
	eq(h.action("take", {dir = "forward", n = 5}), false, "only the output")
	f:set_stack("dst", 1, "mcl_core:iron_ingot 3"); ok(h.action("take", {dir = "forward", n = 2}))
	eq({total(inv, "mcl_core:iron_ingot"), f:get_stack("dst", 1):get_count(), f:get_stack("src", 1):get_count(), f:get_stack("fuel", 1):get_count()}, {2, 1, 1, 1})
	f:set_list("src", {}); f:set_list("fuel", {})
	ok(feed("mcl_trees:tree_oak")); eq({total(f, "mcl_trees:tree_oak", "fuel"), total(f, "mcl_trees:tree_oak", "src")}, {1, 0}, "from the side")
	f:set_list("fuel", {}); h.action("move", {dir = "up"}); h.action("move", {dir = "forward"})
	ok(feed("mcl_trees:tree_oak", "down")); eq({total(f, "mcl_trees:tree_oak", "fuel"), total(f, "mcl_trees:tree_oak", "src")}, {0, 1}, "from above")
end)

test("build: container rules of the node are respected", function()
	local a, h, inv = agent()
	local p = put(0, 0, 1, "mcl_chests:chest_small"); local chest = core.get_meta(p):get_inventory()
	local def = core.registered_nodes["mcl_chests:chest_small"]
	local old_put, old_take, old_update = def.allow_metadata_inventory_put, def.allow_metadata_inventory_take, mcl_redstone.update_comparators
	local updates, who, mode = 0, nil, "limit"
	local function rule(_, _, _, _, player)
		who = player:get_player_name()
		if mode == "error" then error("boom") end
		return mode == "limit" and 2 or 0
	end
	rawset(def, "allow_metadata_inventory_put", rule); rawset(def, "allow_metadata_inventory_take", rule)
	mcl_redstone.update_comparators = function(q) updates = updates + 1; ok(q:add(vector.new(0, 0, 0))) return old_update(q) end
	local good, err = pcall(function()
		chest:set_stack("main", 1, DIRT .. " 30"); for i = 2, 27 do chest:set_stack("main", i, "mcl_core:cobble 64") end
		inv:set_stack("main", 1, DIRT .. " 10")
		ok(h.action("put", {dir = "forward", n = 10})); eq({total(chest, DIRT), total(inv, DIRT)}, {32, 8}, "two at a time")
		eq(who, a.owner); ok(updates > 0, "comparators")
		for _, m in ipairs({"never", "error"}) do
			mode = m; eq(h.action("put", {dir = "forward", n = 1}), false, m); eq(h.action("take", {dir = "forward", n = 1}), false, m)
		end
		eq({total(chest, DIRT), total(inv, DIRT)}, {32, 8})
	end)
	rawset(def, "allow_metadata_inventory_put", old_put); rawset(def, "allow_metadata_inventory_take", old_take); mcl_redstone.update_comparators = old_update
	ok(good, tostring(err))
end)

test("build: a farm runs by itself", function()
	local a, h, inv = agent()
	eq({B.defs.put.category, B.defs.take.category, B.defs.till.category}, {"actions", "actions", "actions"})
	eq({B.new("till").fields.dir, B.new("put").fields.dir, B.new("take").args.n.fields.value}, {"down", "forward", 1})
	local function N(t, fields, args, body)
		local n = B.new(t)
		for k, v in pairs(fields or {}) do n.fields[k] = v end
		for k, v in pairs(args or {}) do if type(v) == "number" then local l = B.new("num"); l.fields.value = v; n.args[k] = l else n.args[k] = v end end
		if body then n.body = body end
		return n
	end
	floor(STONE); put(1, -2, 0, STONE); put(1, -1, 0, "mcl_core:water_source") -- farmland without water turns back into dirt at random
	put(0, -1, 0, DIRT); local soil = vector.offset(HOME, 0, -1, 0)
	local chest = core.get_meta(put(0, 1, 1, "mcl_chests:chest_small")):get_inventory()
	inv:set_stack("main", 1, "mcl_farming:hoe_wood"); inv:set_stack("main", 2, "mcl_farming:wheat_seeds")
	local ripe = N("block_is", {dir = "down"}); ripe.args.item.fields.value = "mcl_farming:wheat"
	local unripe = B.new("not"); unripe.args.a = ripe
	local store = {}
	for slot = 2, 4 do store[#store + 1] = N("select", nil, {slot = slot}); store[#store + 1] = N("put", nil, {n = 64}) end
	a.program.body = {N("till"), N("move", {dir = "up"}), N("select", nil, {slot = 2}), N("place", {dir = "down"}),
		N("while", nil, {cond = unripe}, {N("wait", nil, {sec = 0.2})}), N("dig", {dir = "down"}), unpack(store)}
	ok(P.from_json(P.to_json(a.program)), "valid program")
	codebot.settings.run_offline = true
	codebot.entity.check_all(); ok(codebot.runtime.start(a.id))
	local good, err = pcall(function()
		T.wait(3); eq({(core.get_node(soil).name:gsub("_wet$", "")), (at(0, 0, 0):gsub("%d$", "N"))}, {"mcl_farming:soil", "mcl_farming:wheat_N"}, "sown, perhaps grown a little")
		eq(codebot.runtime.status(a.id), "running", tostring(a.vm and a.vm.error)); eq(total(inv, "mcl_farming:wheat_seeds"), 0)
		core.set_node(HOME, {name = "mcl_farming:wheat"}); T.wait(4)
		eq(codebot.runtime.status(a.id), "done", tostring(a.vm and a.vm.error)); eq(at(0, 0, 0), "air", "harvested by hand")
		eq(total(chest, "mcl_farming:wheat_item"), 1); eq(total(inv, "mcl_farming:wheat_item") + total(inv, "mcl_farming:wheat_seeds"), 0)
		ok(total(chest, "mcl_farming:wheat_seeds") >= 0); ok(inv:get_stack("main", 1):get_wear() > 0, "hoe is worn"); eq(objects("__builtin:item"), 0, "nothing on the ground")
	end)
	codebot.settings.run_offline = false; ok(good, tostring(err))
end)
end
