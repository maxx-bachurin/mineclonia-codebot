-- SPDX-License-Identifier: GPL-3.0-or-later
return function(registry, settings, world, look)
	local M = {}

	local vetoes = {}
	local regen = {}

	local function agent_center(rec)
		return vector.new(rec.pos.x, rec.pos.y, rec.pos.z)
	end

	local function target_center(obj)
		local pos = obj:get_pos()
		if not pos then return nil end
		if obj:is_player() then
			return vector.new(pos.x, pos.y + 0.9, pos.z)
		end
		local height = 1
		if obj.get_properties then
			local props = obj:get_properties()
			if props and type(props.collisionbox) == "table" then
				local cb = props.collisionbox
				local h = (tonumber(cb[5]) or 0) - (tonumber(cb[2]) or 0)
				if h > 0 then height = h end
			end
		end
		return vector.new(pos.x, pos.y + height / 2, pos.z)
	end

	local function is_friend(rec, name)
		if type(name) ~= "string" then return false end
		for _, friend in ipairs(rec.friends or {}) do
			if friend == name then return true end
		end
		return false
	end

	local function is_valid_player(player)
		if not player or not player.is_player or not player:is_player() then
			return false
		end
		if player.is_valid and not player:is_valid() then
			return false
		end
		local hp = player.get_hp and player:get_hp() or 0
		return (tonumber(hp) or 0) > 0
	end

	function M.register_veto(fn)
		vetoes[#vetoes + 1] = fn
	end

	local function collect_targets(id, kind, radius, cache)
		if cache and cache[kind] then return cache[kind] end
		local result = {}
		local rec = registry.get(id)
		if rec and rec.deployed then
			local center = agent_center(rec)
			if kind == "mobs" then
				local friends = {}
				for _, friend in ipairs(rec.friends or {}) do friends[friend] = true end
				local found = {}
				local objs = core.get_objects_inside_radius(center, radius + 2)
				if type(objs) == "table" then
					for _, obj in ipairs(objs) do
						local le = obj:get_luaentity()
						if le and le.is_mob and not le.dead
								and (tonumber(le.health) or 0) > 0 then
							local spared = false
							if le.tamed then
								local owner = le.owner
								if owner and (owner == rec.owner or friends[owner]) then
									spared = true
								end
							end
							if not spared then
								local tc = target_center(obj)
								if tc then
									local d = vector.distance(center, tc)
									if d <= radius then
										found[#found + 1] = {obj = obj, dist = d}
									end
								end
							end
						end
					end
				end
				table.sort(found, function(a, b) return a.dist < b.dist end)
				for i = 1, #found do result[i] = found[i].obj end
			elseif kind == "players" or kind == "owner" then
				local players = core.get_connected_players()
				local found = {}
				if type(players) == "table" then
					for _, player in ipairs(players) do
						if is_valid_player(player) then
							local pname = player:get_player_name()
							local ok_target = false
							if kind == "owner" then
								ok_target = (pname == rec.owner)
							elseif pname ~= rec.owner
									and not is_friend(rec, pname)
									and not core.is_creative_enabled(pname)
									and core.check_player_privs(pname, "interact") then
								ok_target = true
							end
							if ok_target then
								local tc = target_center(player)
								if tc then
									local d = vector.distance(center, tc)
									if d <= radius then
										found[#found + 1] = {obj = player, dist = d}
									end
								end
							end
						end
					end
				end
				table.sort(found, function(a, b) return a.dist < b.dist end)
				for i = 1, #found do result[i] = found[i].obj end
			end
		end
		if cache then cache[kind] = result end
		return result
	end

	function M.targets(id, kind, cache)
		return collect_targets(id, kind, 16, cache)
	end

	function M.target_distance(id, target)
		local rec = registry.get(id)
		if not rec or not target then return math.huge end
		local tc = target_center(target)
		if not tc then return math.huge end
		return vector.distance(agent_center(rec), tc)
	end

	function M.near(id, kind, dist, cache)
		local rec = registry.get(id)
		if not rec or not rec.deployed then return false end
		if kind ~= "mobs" and kind ~= "players" and kind ~= "owner" then
			return false
		end
		local limit = tonumber(dist) or 0
		if limit < 0 then return false end
		if limit > 16 then limit = 16 end
		local list = M.targets(id, kind, cache)
		if #list == 0 then return false end
		return M.target_distance(id, list[1]) <= limit
	end

	function M.can_attack_player(id, player)
		local rec = registry.get(id)
		if not rec or not rec.deployed or not player then return false end
		if not is_valid_player(player) then return false end
		local pname = player:get_player_name()
		if type(pname) ~= "string" or pname == "" then return false end
		if pname == rec.owner then return false end
		if is_friend(rec, pname) then return false end
		if core.is_creative_enabled(pname) then return false end
		if not core.check_player_privs(pname, "interact") then return false end
		if not core.settings:get_bool("enable_pvp") then return false end
		if not settings.attack_players then return false end
		local owner = core.get_player_by_name(rec.owner)
		if not owner and not settings.offline_guard then return false end
		for _, veto in ipairs(vetoes) do
			local ok, forbids = pcall(veto, rec, player)
			if not ok then
				core.log("warning", "codebot: veto from another mod failed: " .. tostring(forbids))
				return false
			end
			if forbids then return false end
		end
		return true
	end

	local function node_at_point(p)
		return {
			x = math.floor(p.x + 0.5),
			y = math.floor(p.y + 0.5),
			z = math.floor(p.z + 0.5),
		}
	end

	function M.line_of_sight(rec, from, to)
		local diff = vector.subtract(to, from)
		local dist = vector.length(diff)
		if dist <= 0 then return true end
		local steps = math.max(1, math.ceil(dist / 0.25))
		local own = node_at_point(agent_center(rec))
		local own_key = tostring(own.x) .. "," .. tostring(own.y) .. "," .. tostring(own.z)
		local last_key = nil
		for i = 1, steps - 1 do
			local t = i / steps
			local p = vector.new(
				from.x + diff.x * t,
				from.y + diff.y * t,
				from.z + diff.z * t
			)
			local np = node_at_point(p)
			local key = tostring(np.x) .. "," .. tostring(np.y) .. "," .. tostring(np.z)
			if key ~= own_key and key ~= last_key then
				last_key = key
				local node = core.get_node(np)
				local def = core.registered_nodes[node.name]
				if def and def.walkable then return false end
			end
		end
		return true
	end

	local function best_weapon(id)
		local inv = registry.inventory(id)
		if not inv then return nil, nil, 1 end
		local best_damage = 0
		local best_stack, best_slot
		for i = 1, 27 do
			local st = inv:get_stack("main", i)
			if not st:is_empty() then
				local def = st:get_definition()
				if def and def.type == "tool" then
					local caps = st:get_tool_capabilities()
					local dg = caps and caps.damage_groups
					local d = dg and tonumber(dg.fleshy) or 0
					if d > best_damage then
						best_damage = d
						best_stack = st
						best_slot = i
					end
				end
			end
		end
		if best_damage > 0 then
			return best_stack, best_slot, best_damage
		end
		return nil, nil, 1
	end

	function M.attack(id, kind)
		local rec = registry.get(id)
		if not rec or not rec.deployed then return false, 0.25 end
		if kind ~= "mobs" and kind ~= "players" then return false, 0.25 end
		local list = collect_targets(id, kind, 3, nil)
		local center = agent_center(rec)
		for _, target in ipairs(list) do
			local tc = target_center(target)
			if tc then
				local dist = vector.distance(center, tc)
				if dist <= 3 and M.line_of_sight(rec, center, tc)
						and (kind ~= "players" or M.can_attack_player(id, target)) then
					local protected = false
					local np = node_at_point(tc)
					local node_pos = vector.new(np.x, np.y, np.z)
					if kind == "players" then
						protected = core.is_protected(node_pos, rec.owner) and true or false
					elseif kind == "mobs" then
						local le = target:get_luaentity()
						if le and le.tamed then
							protected = core.is_protected(node_pos, rec.owner) and true or false
						end
					end
					if not protected then
						local weapon, slot, damage = best_weapon(id)
						local agent_obj = codebot.entity.object(id)
						local reason = {type = "mob", source = agent_obj, direct = agent_obj}
						local is_player = target:is_player() and true or false
						local victim_name = is_player and target:get_player_name() or nil
						local hp_before = is_player and target:get_hp() or nil
						local dealt = mcl_util.deal_damage(target, damage, reason)
						if is_player and hp_before and hp_before > 0 and target:get_hp() <= 0 then
							local pos = vector.new(rec.pos.x, rec.pos.y, rec.pos.z)
							core.log("action", "codebot agent " .. tostring(rec.id)
								.. " (owner " .. tostring(rec.owner) .. ") killed player "
								.. tostring(victim_name) .. " at " .. core.pos_to_string(pos))
						end
						if look then look.mine(id) end
						local cur = registry.get(id)
						if cur and cur.deployed and weapon and not cur.creative
								and dealt and dealt > 0 then
							local inv = registry.inventory(id)
							if inv then
								local updated = ItemStack(weapon)
								mcl_util.use_item_durability(updated, 1)
								inv:set_stack("main", slot, updated)
								registry.touch(id)
							end
						end
						return true, 1
					end
				end
			end
		end
		return false, 0.25
	end

	local function node_free_for_agent(pos, id, player_positions)
		local node = core.get_node_or_nil(pos)
		if not node then return false end
		local def = core.registered_nodes[node.name]
		if not def then return false end
		if def.walkable then return false end
		if core.get_item_group(node.name, "lava") > 0 then return false end
		if registry.agent_at(pos, id) then return false end
		if world.player_at_positions(pos, player_positions) then return false end
		return true
	end

	local function find_step(rec, id, target)
		local player_positions = world.player_positions()
		local start = node_at_point(rec.pos)
		local start_key = start.x .. "," .. start.y .. "," .. start.z
		local nodes = {[start_key] = start}
		local g = {[start_key] = 0}
		local parent = {}
		local open = {start_key}
		local in_open = {[start_key] = true}
		local closed = {}
		local visited = 0
		local dirs = {
			{1, 0, 0}, {-1, 0, 0}, {0, 0, 1},
			{0, 0, -1}, {0, 1, 0}, {0, -1, 0},
		}
		while #open > 0 and visited < 400 do
			local best_i = 1
			local best_key = open[1]
			local best_f = g[best_key] + vector.distance(nodes[best_key], target)
			for i = 2, #open do
				local k = open[i]
				local f = g[k] + vector.distance(nodes[k], target)
				if f < best_f then
					best_f = f
					best_key = k
					best_i = i
				end
			end
			table.remove(open, best_i)
			in_open[best_key] = nil
			if not closed[best_key] then
				closed[best_key] = true
				visited = visited + 1
				local cur = nodes[best_key]
				if vector.distance(cur, target) <= 1.8 then
					local k = best_key
					while parent[k] and parent[k] ~= start_key do
						k = parent[k]
					end
					if parent[k] == start_key then
						return nodes[k]
					end
					return nil
				end
				for _, d in ipairs(dirs) do
					local np = {x = cur.x + d[1], y = cur.y + d[2], z = cur.z + d[3]}
					local nk = np.x .. "," .. np.y .. "," .. np.z
					if not closed[nk] then
						local ng = g[best_key] + 1
						if (g[nk] == nil or ng < g[nk])
								and node_free_for_agent(np, id, player_positions) then
							g[nk] = ng
							parent[nk] = best_key
							nodes[nk] = np
							if not in_open[nk] then
								in_open[nk] = true
								open[#open + 1] = nk
							end
						end
					end
				end
			end
		end
		return nil
	end

	function M.approach(id, kind)
		local rec = registry.get(id)
		if not rec or not rec.deployed then return false, 0.1 end
		if kind ~= "mobs" and kind ~= "players" and kind ~= "owner" then
			return false, 1
		end
		local list = M.targets(id, kind)
		if #list == 0 then return false, 1 end
		local target = target_center(list[1])
		if not target then return false, 1 end
		if vector.distance(agent_center(rec), target) <= 1.8 then
			return true, 0.3
		end
		local step = find_step(rec, id, target)
		if not step then return false, 1 end
		rec.pos.x = step.x
		rec.pos.y = step.y
		rec.pos.z = step.z
		registry.reindex(id)
		registry.touch(id)
		return true, 0.3
	end

	function M.allowed_attacker(id, attacker)
		local rec = registry.get(id)
		if not rec then return false end
		if attacker == nil then return true end
		local name
		if type(attacker) == "string" then
			name = attacker
		elseif attacker.is_player and attacker:is_player() then
			name = attacker:get_player_name()
		end
		if not name then return true end
		if name == rec.owner then return true end
		return core.settings:get_bool("enable_pvp") and true or false
	end

	function M.damage(id, amount, reason)
		local rec = registry.get(id)
		if not rec or not rec.deployed then return false end
		amount = tonumber(amount)
		if type(amount) ~= "number" or amount ~= amount
				or amount == math.huge or amount == -math.huge
				or amount <= 0 then
			return false
		end
		regen[id] = {since = 0, acc = 0}
		local hp = tonumber(rec.health) or 20
		local new_hp = hp - amount
		local pos = vector.new(rec.pos.x, rec.pos.y, rec.pos.z)
		if new_hp <= 0 then
			local stack = ItemStack("codebot:agent")
			stack:get_meta():set_string("codebot_id", id)
			local obj = core.add_item(pos, stack)
			if not obj then
				rec.health = 1
				registry.touch(id)
				return true
			end
			if look then look.play_sound("default_dug_metal", pos) end
			rec.health = 0
			codebot.item.pack(id)
			return true
		end
		rec.health = new_hp
		if look then look.play_sound("default_dig_metal", pos) end
		registry.touch(id)
		return true
	end

	function M.punch(id, puncher, time_from_last_punch, tool_capabilities)
		local rec = registry.get(id)
		if not rec or not rec.deployed or not puncher then return false end
		if not M.allowed_attacker(id, puncher) then return false end
		if type(tool_capabilities) ~= "table" then return false end
		local interval = tonumber(tool_capabilities.full_punch_interval) or 1
		if interval <= 0 then interval = 1 end
		local time = tonumber(time_from_last_punch) or 0
		local share = time / interval
		if share < 0 then share = 0 elseif share > 1 then share = 1 end
		local dg = tool_capabilities.damage_groups
		local fleshy = type(dg) == "table" and tonumber(dg.fleshy) or 0
		if not fleshy or fleshy <= 0 or share <= 0 then return false end
		return M.damage(id, fleshy * share, {type = "player"})
	end

	function M.tick(id, dtime)
		local rec = registry.get(id)
		if not rec or not rec.deployed then return end
		local hp = tonumber(rec.health) or 20
		if hp <= 0 or hp >= 20 then return end
		dtime = tonumber(dtime) or 0
		if dtime <= 0 then return end
		local st = regen[id]
		if not st then
			st = {since = 0, acc = 0}
			regen[id] = st
		end
		local remaining = dtime
		if st.since < 10 then
			local need = 10 - st.since
			if remaining <= need then
				st.since = st.since + remaining
				return
			end
			st.since = 10
			remaining = remaining - need
		end
		st.acc = st.acc + remaining
		local changed = false
		while st.acc >= 5 and rec.health < 20 do
			rec.health = rec.health + 1
			st.acc = st.acc - 5
			changed = true
		end
		if rec.health >= 20 then st.acc = 0 end
		if changed then registry.touch(id) end
	end

	return M
end
