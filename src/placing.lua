-- SPDX-License-Identifier: GPL-3.0-or-later
return function(registry, world, standin, geom, look)
	local M = {}
	local vec = geom.vec
	local add_pos = geom.add_pos
	local norm_facing = geom.norm_facing
	local dir_vector = geom.dir_vector
	local unfinished_chunk = geom.unfinished_chunk

	local SUPPORT_GROUPS = {"attached_node", "supported_node", "floating_node", "vinelike_node"}
	local SUPPORT_SUFFIXES = {"", "_facedir", "_wallmounted"}
	local logged_place = {}
	local logged_till = {}

	local function needs_support(def)
		if type(def.groups) ~= "table" then return false end
		for _, base in ipairs(SUPPORT_GROUPS) do
			for _, suffix in ipairs(SUPPORT_SUFFIXES) do
				local g = base .. suffix
				local val = def.groups[g]
				if val and val ~= 0 then return true end
			end
		end
		return false
	end

	local function capture_node(pos)
		local p = vec(pos)
		local node = core.get_node(p)
		local meta = core.get_meta(p):to_table()
		local timer = core.get_node_timer(p)
		return {
			pos = p,
			node = {name = node.name, param1 = node.param1 or 0, param2 = node.param2 or 0},
			meta = meta,
			timeout = timer:get_timeout(),
			elapsed = timer:get_elapsed(),
		}
	end

	local function restore_node_capture(entry)
		local p = vec(entry.pos)
		core.swap_node(p, {
			name = entry.node.name,
			param1 = entry.node.param1,
			param2 = entry.node.param2,
		})
		core.get_meta(p):from_table(entry.meta)
		local timer = core.get_node_timer(p)
		if type(entry.timeout) == "number" and entry.timeout > 0 then
			timer:set(entry.timeout, entry.elapsed or 0)
		else
			timer:stop()
		end
	end

	local function capture_objects(center, radius)
		local set = {}
		local objs = core.get_objects_inside_radius(vec(center), radius)
		if type(objs) == "table" then
			for _, o in ipairs(objs) do set[o] = true end
		end
		return set
	end

	local function remove_new_objects(center, before, radius)
		local objs = core.get_objects_inside_radius(vec(center), radius)
		if type(objs) == "table" then
			for _, o in ipairs(objs) do
				if not before[o] and not o:is_player() then
					o:remove()
				end
			end
		end
	end

	local function capture_area(center)
		local out = {}
		for dx = -1, 1 do
			for dy = -1, 1 do
				for dz = -1, 1 do
					out[#out + 1] = capture_node(vector.new(
						center.x + dx, center.y + dy, center.z + dz))
				end
			end
		end
		return out
	end

	local function capture_snapshot(center)
		return {
			center = vec(center),
			nodes = capture_area(center),
			objects = capture_objects(center, 3),
		}
	end

	local function node_is_unchanged(entry)
		local cur = core.get_node(entry.pos)
		return cur.name == entry.node.name
			and (cur.param1 or 0) == entry.node.param1
			and (cur.param2 or 0) == entry.node.param2
	end

	local function restore_snapshot(snap)
		for i = 1, #snap.nodes do
			local entry = snap.nodes[i]
			local is_target = entry.pos.x == snap.center.x
				and entry.pos.y == snap.center.y
				and entry.pos.z == snap.center.z
			if is_target or not node_is_unchanged(entry) then
				restore_node_capture(entry)
			end
		end
		remove_new_objects(snap.center, snap.objects, 3)
	end

	M.capture_node = capture_node
	M.restore_node = restore_node_capture
	M.capture_objects = capture_objects
	M.remove_new_objects = remove_new_objects

	local function log_callback_error(node_name, what, err)
		core.log("warning", "codebot: " .. what .. " callback failed for "
			.. tostring(node_name) .. ": " .. tostring(err))
	end

	local function call_callback(node_name, what, fn, ...)
		local ok, err = pcall(fn, ...)
		if not ok then log_callback_error(node_name, what, err) end
		return ok
	end

	local function log_place_impossible(item_name, err)
		if logged_place[item_name] then return end
		logged_place[item_name] = true
		core.log("info", "codebot: cannot place " .. tostring(item_name)
			.. " without a player: " .. tostring(err))
	end

	local function log_till_impossible(item_name, err)
		if logged_till[item_name] then return end
		logged_till[item_name] = true
		core.log("info", "codebot: cannot till " .. tostring(item_name)
			.. " without a player: " .. tostring(err))
	end

	local function make_pointed(target, under)
		return {
			type = "node",
			under = vec(under),
			above = vec(target),
		}
	end

	local function call_handler(fn, ...)
		local old_record = core.record_protection_violation
		local old_form = core.show_formspec
		local old_sound = core.sound_play
		local old_place_node = core.item_place_node
		local violation = false
		local played = false
		local in_place_node = 0
		core.record_protection_violation = function() violation = true end
		core.show_formspec = function() end
		-- The built-in placement helper plays its own sound for a fake player.
		-- Let the item handler play its own sounds, and skip that duplicate; if
		-- it plays none, place_plain and place_special add the node sound once.
		core.sound_play = function(...)
			if in_place_node > 0 then return end
			played = true
			return old_sound(...)
		end
		if type(old_place_node) == "function" then
			core.item_place_node = function(...)
				in_place_node = in_place_node + 1
				local ok, a, b = pcall(old_place_node, ...)
				in_place_node = in_place_node - 1
				if not ok then error(a, 0) end
				return a, b
			end
		end
		local ok, err = pcall(fn, ...)
		core.record_protection_violation = old_record
		core.show_formspec = old_form
		core.sound_play = old_sound
		core.item_place_node = old_place_node
		return ok, err, violation, played
	end

	local function place_plain(rec, id, target, dv, oldnode, item_name, def, stack, slot, inv)
		local paramtype2 = def.paramtype2
		local param2 = 0
		if paramtype2 == "facedir" or paramtype2 == "4dir"
				or paramtype2 == "colorfacedir" or paramtype2 == "color4dir" then
			param2 = norm_facing(rec.facing)
		end
		local newnode = {name = item_name, param1 = 0, param2 = param2}
		local snap = capture_snapshot(target)
		core.add_node(vec(target), newnode)
		local placed_node = core.get_node(vec(target))
		if not placed_node or placed_node.name == "air" or placed_node.name == "ignore" then
			restore_snapshot(snap)
			return false, 0.1
		end
		local placed_stack = ItemStack(stack)
		placed_stack:set_count(1)
		local under = add_pos(target, {x = -dv.x, y = -dv.y, z = -dv.z})
		local played = false
		if def.after_place_node then
			local ok, err, sound = look.track_sound(function()
				return def.after_place_node(vec(target), nil, placed_stack,
					make_pointed(target, under))
			end)
			played = sound and true or false
			if not ok then
				restore_snapshot(snap)
				log_place_impossible(item_name, err)
				return false, 0.1
			end
		end
		local callbacks = core.registered_on_placenodes
		if type(callbacks) == "table" then
			local _, _, sound = look.track_sound(function()
				for i = 1, #callbacks do
					local cb = callbacks[i]
					if cb then
						call_callback(item_name, "on_placenode", cb, vec(target),
							{name = newnode.name, param1 = newnode.param1, param2 = newnode.param2},
							nil,
							{name = oldnode.name, param1 = oldnode.param1, param2 = oldnode.param2},
							ItemStack(placed_stack),
							make_pointed(target, under))
					end
				end
			end)
			played = played or (sound and true or false)
		end
		if not played then look.node_sound(item_name, "place", target) end
		stack:take_item(1)
		inv:set_stack("main", slot, stack)
		registry.touch(id)
		return true, 0.25
	end

	local function place_special(rec, id, target, dv, oldnode, item_name, def, stack, slot, inv)
		local surfaces = {
			{x = target.x, y = target.y - 1, z = target.z},
			add_pos(target, dv),
		}
		local usable = {}
		for _, s in ipairs(surfaces) do
			local n = core.get_node_or_nil(s)
			if n then
				local d = core.registered_nodes[n.name]
				if d and d.walkable then usable[#usable + 1] = s end
			end
		end
		if #usable == 0 then return false, 0.1 end
		if type(def.on_place) ~= "function" then return false, 0.1 end

		local snap = capture_snapshot(target)
		for _, surface in ipairs(usable) do
			local one = ItemStack(stack)
			one:set_count(1)
			local player = standin.make(rec, one)
			local pointed = make_pointed(target, surface)
			local ok, err, violation, played = call_handler(def.on_place, one, player, pointed)
			if not ok then
				restore_snapshot(snap)
				log_place_impossible(item_name, err)
				return false, 0.1
			end
			if violation then
				restore_snapshot(snap)
				return false, 0.1
			end
			local newnode = core.get_node(vec(target))
			if newnode.name ~= oldnode.name and newnode.name ~= "air" then
				local valid = true
				for i = 1, #snap.nodes do
					local entry = snap.nodes[i]
					if not (entry.pos.x == target.x and entry.pos.y == target.y
							and entry.pos.z == target.z) then
						local cur = core.get_node(entry.pos)
						if cur.name ~= entry.node.name then
							local old_def = core.registered_nodes[entry.node.name]
							if old_def and old_def.buildable_to then
								if core.is_protected(entry.pos, rec.owner)
										or registry.agent_at(entry.pos)
										or world.player_at(entry.pos) then
									valid = false
									break
								end
							end
						end
					end
				end
				if not valid then
					restore_snapshot(snap)
					return false, 0.1
				end
				if not played then look.node_sound(newnode.name, "place", target) end
				stack:take_item(1)
				inv:set_stack("main", slot, stack)
				registry.touch(id)
				return true, 0.25
			end
			restore_snapshot(snap)
		end
		return false, 0.1
	end

	function M.place(rec, id, args)
		local dv = dir_vector(rec.facing, args.dir)
		if not dv then return false, 0.1 end
		local target = add_pos(rec.pos, dv)
		if unfinished_chunk(target) then return nil, 1 end
		local oldnode_raw = core.get_node_or_nil(target)
		if not oldnode_raw then return nil, 1 end
		if core.is_protected(target, rec.owner) then return false, 0.1 end
		local olddef = core.registered_nodes[oldnode_raw.name]
		if not olddef or not olddef.buildable_to then return false, 0.1 end
		if registry.agent_at(target, id) or world.player_at(target) then
			return false, 0.1
		end
		local inv = registry.inventory(id)
		if not inv then return false, 0.1 end
		local slot = rec.selected
		if type(slot) ~= "number" or slot < 1 or slot > 27 or slot ~= math.floor(slot) then
			return false, 0.1
		end
		local stack = inv:get_stack("main", slot)
		if stack:is_empty() then return false, 0.1 end
		local item_name = stack:get_name()
		local def = stack:get_definition()
		if not def then return false, 0.1 end
		local own_place = rawget(def, "on_place")
		local is_stair = core.get_item_group(item_name, "stair") > 0
		local is_slab = core.get_item_group(item_name, "slab") > 0
		local plain = def.type == "node" and def.walkable and not needs_support(def)
			and (own_place == nil or own_place == mcl_util.rotate_axis or is_stair or is_slab)
		local oldnode = {
			name = oldnode_raw.name,
			param1 = oldnode_raw.param1 or 0,
			param2 = oldnode_raw.param2 or 0,
		}
		if plain then
			return place_plain(rec, id, target, dv, oldnode, item_name, def, stack, slot, inv)
		end
		local special = false
		if def.type == "node" then
			local liquid = core.get_item_group(item_name, "liquid") > 0
				or (def.liquidtype and def.liquidtype ~= "none")
			special = not liquid
				and core.get_item_group(item_name, "not_in_creative_inventory") == 0
		elseif def.type == "craft" then
			special = core.get_item_group(item_name, "compostability") > 0
		end
		if not special then return false, 0.1 end
		return place_special(rec, id, target, dv, oldnode, item_name, def, stack, slot, inv)
	end

	function M.till(rec, id, args)
		local dv = dir_vector(rec.facing, args.dir)
		if not dv then return false, 0.1 end
		local target = add_pos(rec.pos, dv)
		if unfinished_chunk(target) then return nil, 1 end
		local node = core.get_node_or_nil(target)
		if not node then return nil, 1 end
		local above = add_pos(target, {x = 0, y = 1, z = 0})
		local above_node = core.get_node_or_nil(above)
		if not above_node then return nil, 1 end
		if above_node.name ~= "air" then return false, 0.1 end
		local def = core.registered_nodes[node.name]
		if not def or type(def._on_hoe_place) ~= "function" then return false, 0.1 end
		if core.is_protected(target, rec.owner) then return false, 0.1 end
		local inv = registry.inventory(id)
		if not inv then return false, 0.1 end
		local hoe_stack, hoe_slot
		if not rec.creative then
			for i = 1, 27 do
				local st = inv:get_stack("main", i)
				if not st:is_empty() and core.get_item_group(st:get_name(), "hoe") > 0 then
					hoe_stack = st
					hoe_slot = i
					break
				end
			end
			if not hoe_stack then return false, 0.1 end
		end
		local snap = capture_snapshot(target)
		local stack_arg = ItemStack(hoe_stack or ItemStack(""))
		local player = standin.make(rec, stack_arg)
		local pointed = {type = "node", under = vec(target), above = vec(above)}
		local ok, err, violation = call_handler(def._on_hoe_place, ItemStack(stack_arg), player, pointed)
		if not ok then
			restore_snapshot(snap)
			log_till_impossible(node.name, err)
			return false, 0.1
		end
		if violation then
			restore_snapshot(snap)
			return false, 0.1
		end
		local newnode = core.get_node(vec(target))
		if newnode.name == node.name then
			restore_snapshot(snap)
			return false, 0.1
		end
		if hoe_stack and not rec.creative then
			local updated = ItemStack(hoe_stack)
			mcl_util.use_item_durability(updated, 1)
			inv:set_stack("main", hoe_slot, updated)
		end
		look.mine(id)
		registry.touch(id)
		return true, 0.25
	end

	return M
end
