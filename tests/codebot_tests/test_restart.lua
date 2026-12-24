-- Runs in a second server process on the same world, after "restart: prepare".
return function(T)
local eq, ok = T.eq, T.ok
T.test("restart: everything is back", function()
	local want = core.parse_json(codebot.registry.storage:get_string("restart_test"))
	ok(want, "prepared data")
	local a = codebot.registry.get(want.id); ok(a, "agent")
	eq({a.owner, a.facing, a.deployed, a.friends}, {want.owner, 2, true, {"bob"}})
	eq({a.pos.x, a.pos.y, a.pos.z}, {7, 8, 7})
	eq(#a.program.body[1].body, 2); ok(codebot.program.validate(a.program))
	eq(core.parse_json(core.write_json(a.vm)), want.vm, "VM state")
	eq(codebot.runtime.status(a.id), "paused")
	local inv = codebot.registry.inventory(a.id)
	local s = inv:get_stack("main", 4); eq({s:get_name(), s:get_wear()}, {"mcl_tools:pick_iron", 1234})
	eq(inv:get_stack("main", 27):to_string(), "mcl_farming:wheat_seeds 7")
	codebot.entity.check_all(); ok(codebot.entity.object(a.id), "entity")
	codebot.settings.run_offline = true
	codebot.runtime.tick(a.id, 5); eq(codebot.runtime.status(a.id), "running", tostring(a.vm.error))
	codebot.settings.run_offline = false
	ok(codebot.link, "codebot.link"); eq(codebot.link.key(want.owner, a.id), nil, "no direct connection without permission")
	local b = codebot.registry.create("newcomer", vector.new(1, 1, 1), 0); ok(b.id ~= a.id, "ids are not reused")
end)
end
