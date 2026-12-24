-- SPDX-License-Identifier: GPL-3.0-or-later
return function(P, registry, runtime, entity, world)
	local M = {}
	local S = core.get_translator("codebot")

	local function norm_facing(f)
		f = math.floor(tonumber(f) or 0) % 4
		if f < 0 then f = f + 4 end
		return f
	end

	local function get_agent_id(stack)
		local id = stack:get_meta():get_string("codebot_id")
		if id == "" then return nil end
		return id
	end

	function M.pack(id)
		local rec = registry.get(id)
		if not rec then return nil end
		runtime.stop(id)
		rec.deployed = false
		registry.reindex(id)
		if entity and entity.remove then entity.remove(id) end
		registry.save(id)
		registry.access_changed()
		local stack = ItemStack("codebot:agent")
		stack:get_meta():set_string("codebot_id", id)
		return stack
	end

	function M.place(stack, player_name, pos, facing)
		if not stack or stack:is_empty() or stack:get_name() ~= "codebot:agent" then
			return stack, nil, S("Not an agent item.")
		end
		if type(player_name) ~= "string" or player_name == "" then
			return stack, nil, S("You cannot place this agent.")
		end
		if type(pos) ~= "table" or type(pos.x) ~= "number"
				or type(pos.y) ~= "number" or type(pos.z) ~= "number" then
			return stack, nil, S("Invalid position.")
		end
		local target = vector.new(pos.x, pos.y, pos.z)
		if core.is_protected(target, player_name) then
			return stack, nil, S("This position is protected.")
		end
		local node = core.get_node_or_nil(target)
		if not node then return stack, nil, S("That position is not loaded.") end
		local def = core.registered_nodes[node.name]
		if not def or not def.buildable_to then
			return stack, nil, S("There is no room for the agent here.")
		end
		if registry.agent_at(target) then
			return stack, nil, S("Another agent is already here.")
		end
		if world.player_at(target) then
			return stack, nil, S("A player is in the way.")
		end

		local id = get_agent_id(stack)
		if id then
			local rec = registry.get(id)
			if not rec then
				if registry.is_stored(id) then
					return stack, nil, S("This agent record is unreadable.")
				end
				id = nil
			end
		end
		if id then
			local rec = registry.get(id)
			if rec.owner ~= player_name then
				return stack, nil, S("This agent belongs to someone else.")
			end
			if rec.deployed then
				if not core.is_creative_enabled(player_name) then
					return stack, nil, S("This agent is already deployed.")
				end
				if not registry.can_deploy(player_name) then
					return stack, nil, S("Too many deployed agents.")
				end
				local newrec, msg = registry.create(player_name, target, facing)
				if not newrec then return stack, nil, msg or S("Cannot place agent.") end
				newrec.program = P.copy(rec.program)
				newrec.skin = rec.skin
				newrec.skin_texture = rec.skin_texture
				newrec.skin_mesh = rec.skin_mesh
				newrec.health = 20
				registry.save(newrec.id)
				stack:take_item(1)
				return stack, newrec
			end
			if not registry.can_deploy(player_name) then
				return stack, nil, S("Too many deployed agents.")
			end
			rec.deployed = true
			rec.pos = {x = target.x, y = target.y, z = target.z}
			rec.facing = norm_facing(facing)
			rec.health = 20
			registry.reindex(id)
			registry.save(id)
			registry.access_changed()
			stack:take_item(1)
			return stack, rec
		end
		local rec, msg = registry.create(player_name, target, facing)
		if not rec then return stack, nil, msg or S("Cannot place agent.") end
		stack:take_item(1)
		return stack, rec
	end

	local function copy_pointed(pointed_thing)
		local pt = {type = pointed_thing.type, ref = pointed_thing.ref}
		if type(pointed_thing.under) == "table" then
			pt.under = vector.new(pointed_thing.under.x, pointed_thing.under.y, pointed_thing.under.z)
		end
		if type(pointed_thing.above) == "table" then
			pt.above = vector.new(pointed_thing.above.x, pointed_thing.above.y, pointed_thing.above.z)
		end
		return pt
	end

	local function on_place(itemstack, placer, pointed_thing)
		if not pointed_thing or pointed_thing.type ~= "node" then
			return itemstack
		end
		local placer_name
		if placer and placer.is_player and placer:is_player() then
			placer_name = placer:get_player_name()
		end
		if type(placer_name) ~= "string" or placer_name == "" then
			return itemstack
		end
		local under = pointed_thing.under
		if under then
			local node = core.get_node(under)
			local def = core.registered_nodes[node.name]
			if def and def.on_rightclick then
				local sneak = false
				if placer.get_player_control then
					local ctrl = placer:get_player_control()
					if ctrl then sneak = ctrl.sneak and true or false end
				end
				if not sneak then
					local ok, res = pcall(def.on_rightclick, under, node, placer,
						itemstack, copy_pointed(pointed_thing))
					if not ok then
						core.log("warning", "codebot: on_rightclick callback failed for "
							.. tostring(node.name) .. ": " .. tostring(res))
						return itemstack
					end
					return res or itemstack
				end
			end
		end
		local above = pointed_thing.above or pointed_thing.under
		if not above then return itemstack end
		local facing = 0
		if placer.get_pos then
			local pp = placer:get_pos()
			if type(pp) == "table" then
				local dir = {x = above.x - pp.x, y = 0, z = above.z - pp.z}
				facing = core.dir_to_facedir(dir)
			end
		end
		local rest, _, msg = M.place(itemstack, placer_name, above, facing)
		if msg then
			core.chat_send_player(placer_name, msg)
		end
		return rest
	end

	core.register_craftitem("codebot:agent", {
		description = S("Agent"),
		inventory_image = "codebot_agent.png",
		wield_image = "codebot_agent.png",
		stack_max = 1,
		groups = {fire_immune = 1},
		on_place = on_place,
		_on_entity_step = function(self, dtime, itemstring)
			if type(itemstring) == "string" and itemstring ~= "" then
				local stack = ItemStack(itemstring)
				if stack:get_name() == "codebot:agent"
						and stack:get_meta():get_string("codebot_id") ~= "" then
					self.age = math.min(self.age, 100)
				end
			end
			return itemstring
		end,
	})

	core.register_craft({
		output = "codebot:agent",
		recipe = {
			{"mcl_core:iron_ingot", "mcl_core:glass", "mcl_core:iron_ingot"},
			{"mcl_core:iron_ingot", "mcl_redstone:redstone", "mcl_core:iron_ingot"},
			{"mcl_core:iron_ingot", "mcl_chests:chest", "mcl_core:iron_ingot"},
		},
	})

	return M
end
