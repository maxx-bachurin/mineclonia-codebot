-- SPDX-License-Identifier: GPL-3.0-or-later
return function(registry, world, standin, geom)
	local M = {}
	local vec = geom.vec
	local add_pos = geom.add_pos
	local dir_vector = geom.dir_vector
	local unfinished_chunk = geom.unfinished_chunk

	local logged_ask = {}

	local function log_ask_error(node_name, which, err)
		local key = tostring(node_name) .. ":" .. which
		if logged_ask[key] then return end
		logged_ask[key] = true
		local action = which == "put" and "put into " or "take from "
		core.log("info", "codebot: cannot " .. action .. tostring(node_name)
			.. " without a player: " .. tostring(err))
	end

	local function ask(def, node_name, which, pos, listname, index, stack, player)
		local fn = def and def["allow_metadata_inventory_" .. which]
		if type(fn) ~= "function" then return stack:get_count() end
		local copy = ItemStack(stack)
		local ok, res = pcall(fn, vec(pos), listname, index, copy, player)
		if not ok then
			log_ask_error(node_name, which, res)
			return 0
		end
		res = tonumber(res)
		if not res or res ~= res or res < 0 then return 0 end
		res = math.floor(res)
		if res > stack:get_count() then res = stack:get_count() end
		return res
	end

	local function is_cookable(stack)
		local out = core.get_craft_result({
			method = "cooking",
			width = 1,
			items = {ItemStack(stack)},
		})
		return out and out.time and out.time > 0 and out.item and not out.item:is_empty()
	end

	local function is_fuel(stack)
		local test = ItemStack(stack)
		test:set_count(1)
		local out = core.get_craft_result({
			method = "fuel",
			width = 1,
			items = {test},
		})
		return out and out.time and out.time > 0
	end

	local function resolve_container(node, target)
		local group = core.get_item_group(node.name, "container")
		if group == 2 or group == 3 then
			return {
				kind = "single",
				entries = {{
					pos = vec(target),
					def = core.registered_nodes[node.name],
					name = node.name,
					list = "main",
				}},
			}
		elseif group == 4 then
			return {
				kind = "furnace",
				entries = {{
					pos = vec(target),
					def = core.registered_nodes[node.name],
					name = node.name,
					list = nil,
				}},
			}
		elseif group == 5 or group == 6 then
			local side = group == 5 and "left" or "right"
			local other = mcl_util.get_double_container_neighbor_pos(
				vec(target), node.param2 or 0, side)
			if not other then return nil end
			local other_node = core.get_node(other)
			local other_group = core.get_item_group(other_node.name, "container")
			if other_group ~= (group == 5 and 6 or 5) then return nil end
			local left, right
			if group == 5 then
				left = vec(target)
				right = vec(other)
			else
				right = vec(target)
				left = vec(other)
			end
			local left_node = core.get_node(left)
			local right_node = core.get_node(right)
			return {
				kind = "double",
				entries = {
					{
						pos = left,
						def = core.registered_nodes[left_node.name],
						name = left_node.name,
						list = "main",
					},
					{
						pos = right,
						def = core.registered_nodes[right_node.name],
						name = right_node.name,
						list = "main",
					},
				},
			}
		end
		return nil
	end

	local function update_comparators(entries)
		if not mcl_redstone or not mcl_redstone.update_comparators then return end
		for _, entry in ipairs(entries) do
			mcl_redstone.update_comparators(vec(entry.pos))
		end
	end

	local function start_furnace_timer(target)
		local timer = core.get_node_timer(vec(target))
		if not timer:is_started() then timer:start(1) end
	end

	local function put_items(rec, inv, slot, stack, n, entries, player)
		local source_count = stack:get_count()
		local remaining = n
		local total = 0
		for _, entry in ipairs(entries) do
			local inv_c = core.get_meta(vec(entry.pos)):get_inventory()
			if inv_c then
				local size = inv_c:get_size(entry.list)
				for index = 1, size do
					if remaining <= 0 or source_count <= 0 then break end
					local dest = inv_c:get_stack(entry.list, index)
					local space = 0
					if dest:is_empty() then
						space = stack:get_stack_max()
					else
						local test = ItemStack(dest)
						local probe = ItemStack(stack)
						probe:set_count(1)
						local left = test:add_item(ItemStack(probe))
						if not left or left:is_empty() then
							space = dest:get_free_space()
						end
					end
					if space > 0 then
						local candidate = math.min(remaining, source_count, space)
						if candidate > 0 then
							local part = ItemStack(stack)
							part:set_count(candidate)
							local allowed = ask(entry.def, entry.name, "put",
								entry.pos, entry.list, index, part, player)
							if allowed > 0 then
								local move = ItemStack(stack)
								move:set_count(allowed)
								local d = ItemStack(dest)
								local left = d:add_item(ItemStack(move))
								local moved = allowed - (left and left:get_count() or 0)
								if moved > 0 then
									inv_c:set_stack(entry.list, index, d)
									source_count = source_count - moved
									remaining = remaining - moved
									total = total + moved
								end
							end
						end
					end
				end
			end
		end
		if total > 0 then
			stack:set_count(source_count)
			inv:set_stack("main", slot, stack)
		end
		return total
	end

	local function take_items(rec, inv, n, entries, player)
		local remaining = n
		local total = 0
		for _, entry in ipairs(entries) do
			local inv_c = core.get_meta(vec(entry.pos)):get_inventory()
			if inv_c then
				local size = inv_c:get_size(entry.list)
				for index = 1, size do
					if remaining <= 0 then break end
					local stack = inv_c:get_stack(entry.list, index)
					if not stack:is_empty() then
						local candidate = math.min(remaining, stack:get_count())
						local part = ItemStack(stack)
						part:set_count(candidate)
						local allowed = ask(entry.def, entry.name, "take",
							entry.pos, entry.list, index, part, player)
						if allowed > 0 then
							local move = ItemStack(stack)
							move:set_count(allowed)
							local left = inv:add_item("main", ItemStack(move))
							local moved = allowed - (left and left:get_count() or 0)
							if moved > 0 then
								stack:set_count(stack:get_count() - moved)
								inv_c:set_stack(entry.list, index, stack)
								remaining = remaining - moved
								total = total + moved
							end
						end
					end
				end
			end
		end
		return total
	end

	local function common_start(rec, id, args)
		local dv = dir_vector(rec.facing, args.dir)
		if not dv then return nil end
		local target = add_pos(rec.pos, dv)
		if unfinished_chunk(target) then return false end
		local node = core.get_node_or_nil(target)
		if not node then return false end
		if core.is_protected(target, rec.owner) then return nil end
		local def = core.registered_nodes[node.name]
		if not def then return nil end
		local info = resolve_container(node, target)
		if not info then return nil end
		for _, entry in ipairs(info.entries) do
			if core.is_protected(entry.pos, rec.owner) then return nil end
		end
		local n = tonumber(args.n)
		if not n or n ~= n or n == math.huge or n == -math.huge then return nil end
		n = math.floor(n)
		if n < 1 then return nil end
		local inv = registry.inventory(id)
		if not inv then return nil end
		return target, node, def, info, n, inv
	end

	function M.put(rec, id, args)
		local target, node, def, info, n, inv = common_start(rec, id, args or {})
		if target == nil then return false, 0.1 end
		if target == false then return nil, 1 end
		local slot = rec.selected
		if type(slot) ~= "number" or slot < 1 or slot > 27 or slot ~= math.floor(slot) then
			return false, 0.1
		end
		local stack = inv:get_stack("main", slot)
		if stack:is_empty() then return false, 0.1 end
		local entries
		if info.kind == "furnace" then
			local order = args.dir == "down" and {"src", "fuel"} or {"fuel", "src"}
			local chosen
			for _, listname in ipairs(order) do
				if listname == "src" and is_cookable(stack) then
					chosen = "src"
					break
				elseif listname == "fuel" and is_fuel(stack) then
					chosen = "fuel"
					break
				end
			end
			if not chosen then return false, 0.1 end
			entries = {{
				pos = info.entries[1].pos,
				def = info.entries[1].def,
				name = info.entries[1].name,
				list = chosen,
			}}
		else
			entries = info.entries
		end
		local player = standin.make(rec, stack)
		local moved = put_items(rec, inv, slot, stack, n, entries, player)
		if moved <= 0 then return false, 0.1 end
		if info.kind == "furnace" then start_furnace_timer(target) end
		update_comparators(info.entries)
		registry.touch(id)
		return true, 0.25
	end

	function M.take(rec, id, args)
		local target, node, def, info, n, inv = common_start(rec, id, args or {})
		if target == nil then return false, 0.1 end
		if target == false then return nil, 1 end
		local entries
		if info.kind == "furnace" then
			entries = {{
				pos = info.entries[1].pos,
				def = info.entries[1].def,
				name = info.entries[1].name,
				list = "dst",
			}}
		else
			entries = info.entries
		end
		local player = standin.make(rec, ItemStack(""))
		local moved = take_items(rec, inv, n, entries, player)
		if moved <= 0 then return false, 0.1 end
		if info.kind == "furnace" then start_furnace_timer(target) end
		update_comparators(info.entries)
		registry.touch(id)
		return true, 0.25
	end

	return M
end
