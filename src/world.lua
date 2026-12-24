-- SPDX-License-Identifier: GPL-3.0-or-later
return function(registry, geom, look)
	local M = {}
	local vec = geom.vec
	local add_pos = geom.add_pos
	local norm_facing = geom.norm_facing
	local dir_vector = geom.dir_vector
	local unfinished_chunk = geom.unfinished_chunk

	local logged_impossible = {}

	local function agent_at(pos, ignore_id)
		return registry.agent_at(pos, ignore_id)
	end

	local function player_positions()
		local positions = {}
		local players = core.get_connected_players()
		if type(players) == "table" then
			for _, pl in ipairs(players) do
				if pl and pl.get_pos then
					local p = pl:get_pos()
					if type(p) == "table" then positions[#positions + 1] = p end
				end
			end
		end
		return positions
	end

	local function player_at_positions(pos, positions)
		local xmin, ymin, zmin = pos.x - 0.5, pos.y - 0.5, pos.z - 0.5
		local xmax, ymax, zmax = pos.x + 0.5, pos.y + 0.5, pos.z + 0.5
		for _, p in ipairs(positions or {}) do
			if p.x - 0.3 < xmax and p.x + 0.3 > xmin
					and p.z - 0.3 < zmax and p.z + 0.3 > zmin
					and p.y < ymax and p.y + 1.8 > ymin then
				return true
			end
		end
		return false
	end

	local function player_at(pos)
		return player_at_positions(pos, player_positions())
	end

	M.player_positions = player_positions
	M.player_at_positions = player_at_positions
	M.player_at = player_at

	local function blocked_for_move(pos, ignore_id)
		if agent_at(pos, ignore_id) then return true end
		if player_at(pos) then return true end
		return false
	end

	local function commit_position(rec, id, pos)
		rec.pos.x = pos.x
		rec.pos.y = pos.y
		rec.pos.z = pos.z
		registry.reindex(id)
		registry.touch(id)
	end

	local function destination_state(id, target)
		local node = core.get_node_or_nil(target)
		if not node then return "unknown", nil end
		local def = core.registered_nodes[node.name]
		if not def then return "blocked", node end
		if def.walkable then return "blocked", node end
		if core.get_item_group(node.name, "lava") > 0 then return "blocked", node end
		if blocked_for_move(target, id) then return "blocked", node end
		return "free", node
	end

	function M.gravity_update(id, move)
		local rec = registry.get(id)
		if not rec or not rec.deployed then return "supported", false end
		local target = {x = rec.pos.x, y = rec.pos.y - 1, z = rec.pos.z}
		local state, node = destination_state(id, target)
		if not node or node.name == "ignore" or node.name == "unknown"
				or not core.registered_nodes[node.name] or state == "unknown" then
			return "unknown", false
		end
		if state ~= "free" then return "supported", false end
		if move then commit_position(rec, id, target) end
		return "falling", move == true
	end

	local function resolve_item(name)
		if type(name) ~= "string" then return "" end
		for _ = 1, 16 do
			local target = core.registered_aliases[name]
			if not target or target == "" then break end
			name = target
		end
		return name
	end

	local function find_tool(inv, node_name)
		for i = 1, 27 do
			local st = inv:get_stack("main", i)
			if not st:is_empty() then
				local d = st:get_definition()
				if d and (d.type == "tool" or d.tool_capabilities) then
					if mcl_autogroup.can_harvest(node_name, st:get_name(), nil) then
						return st, i
					end
				end
			end
		end
		return nil, nil
	end

	local function log_callback_error(node_name, what, err)
		core.log("warning", "codebot: " .. what .. " callback failed for "
			.. tostring(node_name) .. ": " .. tostring(err))
	end

	local function call_callback(node_name, what, fn, ...)
		local ok, err = pcall(fn, ...)
		if not ok then log_callback_error(node_name, what, err) end
		return ok
	end

	local function log_impossible(node_name, verb, err)
		if logged_impossible[node_name] then return end
		logged_impossible[node_name] = true
		core.log("info", "codebot: cannot " .. verb .. " " .. tostring(node_name)
			.. " without a player: " .. tostring(err))
	end

	local function do_dig(rec, id, args)
		local dv = dir_vector(rec.facing, args.dir)
		if not dv then return false, 0.1 end
		local target = add_pos(rec.pos, dv)
		if unfinished_chunk(target) then return nil, 1 end
		local node = core.get_node_or_nil(target)
		if not node then return nil, 1 end
		local name = node.name
		if name == "air" or name == "ignore" then return false, 0.1 end
		local def = core.registered_nodes[name]
		if not def then return false, 0.1 end
		if def.diggable == false then return false, 0.1 end
		if core.get_item_group(name, "liquid") > 0 then return false, 0.1 end
		if def.liquidtype and def.liquidtype ~= "none" then return false, 0.1 end
		local hardness = def._mcl_hardness
		if hardness == -1 then return false, 0.1 end
		if rawget(def, "on_dig") ~= nil then return false, 0.1 end
		if def.can_dig then
			local ok, allowed = pcall(def.can_dig, vec(target), nil)
			if not ok then
				log_callback_error(name, "can_dig", allowed)
				return false, 0.1
			end
			if not allowed then return false, 0.1 end
		end
		if core.is_protected(target, rec.owner) then return false, 0.1 end

		local inv = registry.inventory(id)
		if not inv then return false, 0.1 end

		local tool, tool_slot
		local tool_name = ""
		local delay
		if rec.creative then
			delay = 0.25
		else
			tool, tool_slot = find_tool(inv, name)
			if tool then
				tool_name = tool:get_name()
				local caps = tool:get_tool_capabilities()
				local dp = core.get_dig_params(def.groups, caps, tool:get_wear())
				delay = math.max(0.25, (dp and tonumber(dp.time)) or 1)
			else
				if core.get_item_group(name, "handy") <= 0
						and core.get_item_group(name, "dig_immediate") <= 0 then
					return false, 0.1
				end
				local h = tonumber(hardness) or 0
				delay = math.max(0.25, 1.5 * h)
			end
		end

		local drops = core.get_node_drops(node, tool_name)
		if def.preserve_metadata then
			local oldmeta = core.get_meta(target):to_table().fields
			local pos_copy = vec(target)
			local node_copy = {name = node.name, param1 = node.param1, param2 = node.param2}
			local drop_stacks = {}
			for k, v in pairs(drops) do
				drop_stacks[k] = ItemStack(v)
			end
			local ok, err = pcall(def.preserve_metadata, pos_copy, node_copy, oldmeta, drop_stacks)
			if ok then
				drops = drop_stacks
			else
				log_callback_error(name, "preserve_metadata", err)
			end
		end

		local placing = codebot.placing
		local oldnode = {name = node.name, param1 = node.param1 or 0, param2 = node.param2 or 0}
		local node_snap = placing.capture_node(target)
		local callback_meta = core.get_meta(vec(target)):to_table()
		local before_objs = placing.capture_objects(target, 1.5)
		local function undo_dig()
			placing.remove_new_objects(target, before_objs, 1.5)
			placing.restore_node(node_snap)
		end

		core.remove_node(vec(target))
		local handler_sound = false
		if def.after_dig_node then
			local ok, err, played = look.track_sound(function()
				return def.after_dig_node(vec(target),
					{name = oldnode.name, param1 = oldnode.param1, param2 = oldnode.param2},
					callback_meta, nil)
			end)
			handler_sound = played and true or false
			if not ok then
				undo_dig()
				log_impossible(name, "dig", err)
				return false, 0.1
			end
		end

		local inv_before = inv:get_list("main")
		local spawned = {}
		local failed = false
		for _, drop in ipairs(drops) do
			local st = ItemStack(drop)
			if not st:is_empty() then
				local left = inv:add_item("main", st)
				if left and not left:is_empty() then
					local obj = core.add_item(target, left)
					if not obj then
						failed = true
						break
					end
					spawned[#spawned + 1] = obj
				end
			end
		end
		if failed then
			for _, obj in ipairs(spawned) do obj:remove() end
			inv:set_list("main", inv_before)
			undo_dig()
			return false, 0.1
		end

		if tool and not rec.creative then
			local updated = ItemStack(tool)
			mcl_util.use_item_durability(updated, 1)
			inv:set_stack("main", tool_slot, updated)
		end

		local callbacks = core.registered_on_dignodes
		if type(callbacks) == "table" then
			local _, _, played = look.track_sound(function()
				for i = 1, #callbacks do
					local cb = callbacks[i]
					if cb then
						call_callback(name, "on_dignode", cb, vec(target),
							{name = oldnode.name, param1 = oldnode.param1, param2 = oldnode.param2}, nil)
					end
				end
			end)
			handler_sound = handler_sound or (played and true or false)
		end

		if not handler_sound then look.node_sound(name, "dug", target) end
		look.mine(id)
		registry.touch(id)
		return true, delay
	end

	local function do_drop(rec, id, args)
		local dv = dir_vector(rec.facing, args.dir)
		if not dv then return false, 0.1 end
		local target = add_pos(rec.pos, dv)
		local n = math.floor(tonumber(args.n) or 1)
		if n < 1 then return false, 0.1 end
		local node = core.get_node_or_nil(target)
		if not node then return false, 0.1 end
		local def = core.registered_nodes[node.name]
		if not def or def.walkable then return false, 0.1 end
		local inv = registry.inventory(id)
		if not inv then return false, 0.1 end
		local slot = rec.selected
		if type(slot) ~= "number" or slot < 1 or slot > 27 or slot ~= math.floor(slot) then
			return false, 0.1
		end
		local stack = inv:get_stack("main", slot)
		if stack:is_empty() then return false, 0.1 end
		local take = math.min(n, stack:get_count())
		local dropped = stack:take_item(take)
		if dropped:is_empty() then return false, 0.1 end
		local obj = core.add_item(target, ItemStack(dropped))
		if not obj then return false, 0.1 end
		inv:set_stack("main", slot, stack)
		registry.touch(id)
		return true, 0.25
	end

	local function do_collect(rec, id)
		local inv = registry.inventory(id)
		if not inv then return false, 0.1 end
		local took = false
		local objs = core.get_objects_inside_radius(vec(rec.pos), 2)
		if type(objs) == "table" then
			for _, o in ipairs(objs) do
				local le = o:get_luaentity()
				if le and le.name == "__builtin:item" and not le._removed
						and type(le.itemstring) == "string" and le.itemstring ~= "" then
					local op = o:get_pos()
					if op and vector.distance(op, rec.pos) <= 2 then
						local stack = ItemStack(le.itemstring)
						if not stack:is_empty() then
							local orig = stack:get_count()
							local leftover = inv:add_item("main", stack)
							local left_count = leftover and leftover:get_count() or 0
							if left_count < orig then
								took = true
								if left_count == 0 then
									le.itemstring = ""
									le._removed = true
									o:remove()
								else
									le.itemstring = leftover:to_string()
									if le.set_item then le:set_item(le.itemstring) end
								end
							end
						end
					end
				end
			end
		end
		if took then
			registry.touch(id)
			return true, 0.25
		end
		return false, 0.1
	end

	local function do_come(rec, id)
		local player = core.get_player_by_name(rec.owner)
		if not player or not player.get_pos then return false, 0.1 end
		local pp = player:get_pos()
		if type(pp) ~= "table" then return false, 0.1 end
		local center = {
			x = math.floor(pp.x + 0.5),
			y = math.floor(pp.y + 0.5),
			z = math.floor(pp.z + 0.5),
		}
		local candidates = {
			{1, 0, 0}, {-1, 0, 0}, {0, 0, 1}, {0, 0, -1}, {0, 1, 0}, {0, -1, 0},
		}
		for dy = -1, 1 do
			for dx = -1, 1 do
				for dz = -1, 1 do
					local cardinal = (dx ~= 0 and dy == 0 and dz == 0)
						or (dy ~= 0 and dx == 0 and dz == 0)
						or (dz ~= 0 and dx == 0 and dy == 0)
					if not cardinal and (dx ~= 0 or dy ~= 0 or dz ~= 0) then
						candidates[#candidates + 1] = {dx, dy, dz}
					end
				end
			end
		end
		for i = 1, #candidates do
			local d = candidates[i]
			local cand = {x = center.x + d[1], y = center.y + d[2], z = center.z + d[3]}
			local node = core.get_node_or_nil(cand)
			if node and node.name == "air"
					and not agent_at(cand, id)
					and not player_at(cand) then
				commit_position(rec, id, cand)
				return true, 0.3
			end
		end
		return false, 0.1
	end

	local function action_for(id, name, args)
		local rec = registry.get(id)
		if not rec or not rec.deployed then return false, 0.1 end
		registry.refresh_creative(id)
		args = args or {}
		if name == "move" then
			local dv = dir_vector(rec.facing, args.dir)
			if not dv then return false, 0.1 end
			local target = add_pos(rec.pos, dv)
			local state = destination_state(id, target)
			if state == "unknown" then return nil, 1 end
			if state ~= "free" then return false, 0.1 end
			commit_position(rec, id, target)
			return true, 0.3
		elseif name == "turn" then
			if args.side == "left" then
				rec.facing = (norm_facing(rec.facing) + 3) % 4
			elseif args.side == "right" then
				rec.facing = (norm_facing(rec.facing) + 1) % 4
			else
				return false, 0.1
			end
			registry.touch(id)
			return true, 0.2
		elseif name == "face" then
			local map = {north = 0, east = 1, south = 2, west = 3}
			local f = map[args.compass]
			if f == nil then return false, 0.1 end
			rec.facing = f
			registry.touch(id)
			return true, 0.2
		elseif name == "come" then
			return do_come(rec, id)
		elseif name == "dig" then
			return do_dig(rec, id, args)
		elseif name == "place" then
			return codebot.placing.place(rec, id, args)
		elseif name == "till" then
			return codebot.placing.till(rec, id, args)
		elseif name == "put" then
			return codebot.containers.put(rec, id, args)
		elseif name == "take" then
			return codebot.containers.take(rec, id, args)
		elseif name == "collect" then
			return do_collect(rec, id)
		elseif name == "drop" then
			return do_drop(rec, id, args)
		elseif name == "select" then
			local slot = tonumber(args.slot)
			if not slot or slot ~= math.floor(slot) or slot < 1 or slot > 27 then
				return false, 0.1
			end
			rec.selected = slot
			registry.touch(id)
			return true, 0
		elseif name == "say" then
			local text = type(args.text) == "string" and args.text or tostring(args.text or "")
			if #text > 256 then text = text:sub(1, 256) end
			local msg = "[codebot " .. tostring(rec.owner or "") .. "] " .. text
			local players = core.get_connected_players()
			if type(players) == "table" then
				for _, pl in ipairs(players) do
					if pl and pl.get_pos then
						local p = pl:get_pos()
						if p and vector.distance(p, rec.pos) <= 32 then
							core.chat_send_player(pl:get_player_name(), msg)
						end
					end
				end
			end
			return true, 1
		elseif name == "attack" then
			return codebot.combat.attack(id, args.target)
		elseif name == "approach" then
			return codebot.combat.approach(id, args.target)
		end
		return false, 0.1
	end

	local function sense_for(id, name, args)
		local rec = registry.get(id)
		args = args or {}
		if not rec or not rec.deployed then
			if name == "inspect" then return "air" end
			if name == "coord" then return 0 end
			if name == "health" then return 0 end
			return false
		end
		if name == "coord" then
			local axis = args.axis
			if axis == "x" or axis == "y" or axis == "z" then
				return rec.pos[axis] or 0
			end
			return 0
		elseif name == "count" then
			local slot = math.floor(tonumber(args.slot) or 0)
			if slot < 1 or slot > 27 then return 0 end
			local inv = registry.inventory(id)
			if not inv then return 0 end
			return inv:get_stack("main", slot):get_count()
		elseif name == "health" then
			return rec.health or 20
		elseif name == "near" then
			return false
		end
		local dv = dir_vector(rec.facing, args.dir)
		if not dv then
			if name == "inspect" then return "air" end
			return false
		end
		local target = add_pos(rec.pos, dv)
		if name == "inspect" then
			return core.get_node(target).name
		elseif name == "block_is" then
			local node = core.get_node(target)
			local wanted = resolve_item(args.item)
			return resolve_item(node.name) == wanted and wanted ~= ""
		elseif name == "detect" then
			local node = core.get_node_or_nil(target)
			if node then
				local def = core.registered_nodes[node.name]
				if def and def.walkable then return true end
			end
			if agent_at(target, id) or player_at(target) then return true end
			return false
		end
		return false
	end

	function M.host(id)
		local host = {}
		local target_cache = {}
		function host.action(name, args)
			return action_for(id, name, args)
		end
		function host.sense(name, args)
			if name == "near" then
				args = args or {}
				return codebot.combat.near(id, args.target, args.dist, target_cache)
			end
			return sense_for(id, name, args)
		end
		function host.random(a, b)
			local lo = math.floor(tonumber(a) or 1)
			local hi = math.floor(tonumber(b) or lo)
			if lo > hi then lo, hi = hi, lo end
			return math.random(lo, hi)
		end
		return host
	end

	return M
end
