-- SPDX-License-Identifier: GPL-3.0-or-later
return function(P, settings)
	local M = {}
	local on_access_change = nil
	local function access_changed()
		if type(on_access_change) == "function" then pcall(on_access_change) end
	end

	function M.set_on_access_change(fn)
		on_access_change = type(fn) == "function" and fn or nil
	end

	function M.access_changed()
		access_changed()
	end
	local S = core.get_translator("codebot")

	M.storage = core.get_mod_storage()

	local agents = {}
	local inventories = {}
	local dirty = {}
	local dirty_program = {}
	local pos_index = {}
	local index_key = {}
	local unreadable = {}
	local revisions = {}
	local next_counter = 0

	local function copy_pos(pos)
		if type(pos) ~= "table" then return {x = 0, y = 0, z = 0} end
		return {x = pos.x or 0, y = pos.y or 0, z = pos.z or 0}
	end

	local function normalize_facing(f)
		f = tonumber(f) or 0
		f = math.floor(f) % 4
		if f < 0 then f = f + 4 end
		return f
	end

	local function pos_key(pos)
		return string.format("%d,%d,%d",
			math.floor(pos.x), math.floor(pos.y), math.floor(pos.z))
	end

	local function index_remove(id)
		local key = index_key[id]
		if key then
			local bucket = pos_index[key]
			if bucket then
				bucket[id] = nil
				if next(bucket) == nil then pos_index[key] = nil end
			end
			index_key[id] = nil
		end
	end

	local function index_add(id, rec)
		if not rec or not rec.deployed or type(rec.pos) ~= "table" then return end
		local key = pos_key(rec.pos)
		local bucket = pos_index[key]
		if not bucket then
			bucket = {}
			pos_index[key] = bucket
		end
		bucket[id] = true
		index_key[id] = key
	end

	local function player_name_of(player)
		if type(player) == "string" then return player end
		if player == nil then return nil end
		local t = type(player)
		if t == "number" or t == "boolean" then return nil end
		if not player.get_player_name then return nil end
		local name = player:get_player_name()
		if type(name) == "string" then return name end
		return nil
	end

	local function player_pos_of(player)
		if player == nil then return nil end
		local t = type(player)
		if t == "number" or t == "boolean" then return nil end
		if not player.get_pos then return nil end
		local pos = player:get_pos()
		if type(pos) == "table" then return pos end
		return nil
	end

	function M.can_use_inventory(id, player_name, player_pos)
		if not M.can_access(id, player_name) then return false end
		local rec = agents[id]
		if not rec or not rec.deployed then return false end
		if type(player_pos) ~= "table"
				or type(player_pos.x) ~= "number"
				or type(player_pos.y) ~= "number"
				or type(player_pos.z) ~= "number" then
			return false
		end
		return vector.distance(player_pos, rec.pos) <= 8
	end

	local function make_callbacks(id)
		local function allowed(player)
			return M.can_use_inventory(id, player_name_of(player), player_pos_of(player))
		end
		return {
			allow_move = function(inv, from_list, from_index, to_list, to_index, count, player)
				if not allowed(player) then return 0 end
				return count
			end,
			allow_put = function(inv, listname, index, stack, player)
				if not allowed(player) then return 0 end
				return stack:get_count()
			end,
			allow_take = function(inv, listname, index, stack, player)
				if not allowed(player) then return 0 end
				return stack:get_count()
			end,
			on_move = function()
				M.touch(id)
			end,
			on_put = function()
				M.touch(id)
			end,
			on_take = function()
				M.touch(id)
			end,
		}
	end

	local function ensure_inventory(rec)
		local id = rec.id
		local inv = inventories[id]
		if inv then return inv end
		local name = "codebot:agent_" .. id
		if core.get_inventory({type = "detached", name = name}) then
			core.remove_detached_inventory(name)
		end
		inv = core.create_detached_inventory(name, make_callbacks(id), rec.owner)
		inv:set_size("main", 27)
		local stacks = {}
		local data = type(rec.inventory) == "table" and rec.inventory or {}
		for i = 1, 27 do
			local s = data[i]
			if type(s) == "string" and s ~= "" then
				stacks[i] = ItemStack(s)
			elseif type(s) == "table" then
				stacks[i] = ItemStack(s)
			else
				stacks[i] = ItemStack("")
			end
		end
		inv:set_list("main", stacks)
		inventories[id] = inv
		return inv
	end

	local function new_id()
		while true do
			next_counter = next_counter + 1
			local id = "a" .. next_counter
			if not agents[id] and M.storage:get_string("agent:" .. id) == "" then
				M.storage:set_string("next_id", tostring(next_counter))
				return id
			end
		end
	end

	local function deployed_count(owner)
		local count = 0
		for _, rec in pairs(agents) do
			if rec.deployed and rec.owner == owner then
				count = count + 1
			end
		end
		return count
	end

	local function stored_count(owner)
		local count = 0
		for _, rec in pairs(agents) do
			if rec.owner == owner then
				count = count + 1
			end
		end
		return count
	end

	function M.can_deploy(owner)
		local limit = tonumber(settings.max_agents) or 4
		return deployed_count(owner) < limit
	end

	function M.touch(id, program_changed)
		if type(id) == "string" and agents[id] then
			dirty[id] = true
			if program_changed then
				dirty_program[id] = true
				revisions[id] = (revisions[id] or 0) + 1
			end
		end
	end

	function M.revision(id)
		if type(id) ~= "string" then return 0 end
		return revisions[id] or 0
	end

	function M.reindex(id)
		index_remove(id)
		local rec = agents[id]
		if rec and rec.deployed then index_add(id, rec) end
	end

	function M.agent_at(pos, ignore_id)
		if type(pos) ~= "table" then return false end
		local bucket = pos_index[pos_key(pos)]
		if not bucket then return false end
		for id in pairs(bucket) do
			if id ~= ignore_id then
				local rec = agents[id]
				if rec and rec.deployed then return true end
			end
		end
		return false
	end

	function M.refresh_creative(id)
		local rec = agents[id]
		if not rec then return end
		local owner = rec.owner
		if type(owner) ~= "string" or owner == "" then return end
		local player = core.get_player_by_name(owner)
		if player then
			rec.creative = core.is_creative_enabled(owner) and true or false
		end
	end

	function M.create(owner, pos, facing)
		if type(owner) ~= "string" or owner == "" then
			return nil, S("owner must be a non-empty player name")
		end
		local max_agents = tonumber(settings.max_agents) or 4
		if not M.can_deploy(owner) then
			return nil, S("agent limit reached (@1)", tostring(max_agents))
		end
		local max_stored = tonumber(settings.max_stored) or 16
		if stored_count(owner) >= max_stored then
			return nil, S("agent storage limit reached (@1)", tostring(max_stored))
		end
		local id = new_id()
		local rec = {
			format = 1,
			id = id,
			owner = owner,
			name = owner,
			pos = copy_pos(pos),
			facing = normalize_facing(facing),
			program = P.new(),
			vm = nil,
			selected = 1,
			deployed = true,
			skin = "default",
			friends = {},
			creative = false,
			gravity = false,
			health = 20,
			inventory = {},
		}
		local player = core.get_player_by_name(owner)
		if player then
			rec.creative = core.is_creative_enabled(owner) and true or false
		end
		agents[id] = rec
		revisions[id] = 0
		index_add(id, rec)
		M.save(id)
		return rec
	end

	function M.get(id)
		if type(id) ~= "string" then return nil end
		return agents[id]
	end

	function M.list()
		local out = {}
		for _, rec in pairs(agents) do
			out[#out + 1] = rec
		end
		table.sort(out, function(a, b) return tostring(a.id) < tostring(b.id) end)
		return out
	end

	function M.inventory(id)
		if type(id) ~= "string" then return nil end
		local rec = agents[id]
		if not rec then return nil end
		return ensure_inventory(rec)
	end

	function M.is_stored(id)
		if type(id) ~= "string" or id == "" then return false end
		return M.storage:get_string("agent:" .. id) ~= ""
	end

	local function record_payload(rec)
		local payload = {}
		for k, v in pairs(rec) do
			if k ~= "program" then payload[k] = v end
		end
		return payload
	end

	local function write_record(id)
		local rec = agents[id]
		if not rec then return false end
		local inv = inventories[id]
		if inv then
			local data = {}
			for i = 1, 27 do
				local st = inv:get_stack("main", i)
				if st and not st:is_empty() then
					data[i] = st:to_string()
				else
					data[i] = ""
				end
			end
			rec.inventory = data
		end
		local json, err = core.write_json(record_payload(rec))
		if type(json) ~= "string" then
			core.log("warning", "codebot: cannot save agent " .. tostring(id) .. ": " .. tostring(err))
			return false
		end
		M.storage:set_string("agent:" .. id, json)
		dirty[id] = nil
		return true
	end

	local function write_program(id)
		local rec = agents[id]
		if not rec then return false end
		local json = P.to_json(rec.program)
		if type(json) ~= "string" then
			core.log("warning", "codebot: cannot save program of agent " .. tostring(id))
			return false
		end
		M.storage:set_string("program:" .. id, json)
		dirty_program[id] = nil
		return true
	end

	function M.save(id)
		if type(id) ~= "string" or not agents[id] then return false end
		local ok1 = write_record(id)
		local ok2 = write_program(id)
		return ok1 and ok2
	end

	function M.save_dirty()
		for id in pairs(dirty) do
			if agents[id] then
				write_record(id)
			else
				dirty[id] = nil
			end
		end
		for id in pairs(dirty_program) do
			if agents[id] then
				write_program(id)
			else
				dirty_program[id] = nil
			end
		end
	end

	function M.delete(id)
		if type(id) ~= "string" then return false end
		local rec = agents[id]
		if not rec or rec.deployed then return false end
		index_remove(id)
		if inventories[id] then
			core.remove_detached_inventory("codebot:agent_" .. id)
			inventories[id] = nil
		end
		agents[id] = nil
		dirty[id] = nil
		dirty_program[id] = nil
		unreadable[id] = nil
		revisions[id] = nil
		M.storage:set_string("agent:" .. id, "")
		M.storage:set_string("program:" .. id, "")
		access_changed()
		return true
	end

	local function load_record(id, raw, prog_raw)
		if type(raw) ~= "string" or raw == "" then
			return nil, "empty record"
		end
		local parsed, perr = core.parse_json(raw, nil, true)
		if type(parsed) ~= "table" then
			return nil, "invalid JSON" .. (perr and (": " .. tostring(perr)) or "")
		end
		if parsed.format ~= 1 then
			return nil, "unsupported format " .. tostring(parsed.format)
		end
		if parsed.id ~= id then
			return nil, "id does not match key"
		end
		if type(parsed.owner) ~= "string" or parsed.owner == "" then
			return nil, "missing owner"
		end
		if type(parsed.pos) ~= "table"
				or type(parsed.pos.x) ~= "number"
				or type(parsed.pos.y) ~= "number"
				or type(parsed.pos.z) ~= "number" then
			return nil, "invalid position"
		end
		if type(parsed.facing) ~= "number" or type(parsed.deployed) ~= "boolean" then
			return nil, "invalid facing or deployed flag"
		end
		if type(prog_raw) ~= "string" or prog_raw == "" then
			return nil, "missing program"
		end
		local ptable, pjerr = core.parse_json(prog_raw, nil, true)
		if type(ptable) ~= "table" then
			return nil, "invalid program JSON" .. (pjerr and (": " .. tostring(pjerr)) or "")
		end
		local program, pmsg = P.from_table(ptable)
		if not program then
			return nil, "invalid program: " .. tostring(pmsg)
		end
		parsed.program = program
		parsed.name = type(parsed.name) == "string" and parsed.name or parsed.owner
		parsed.pos = copy_pos(parsed.pos)
		parsed.facing = normalize_facing(parsed.facing)
		parsed.selected = type(parsed.selected) == "number" and math.floor(parsed.selected) or 1
		parsed.skin = type(parsed.skin) == "string" and parsed.skin or "default"
		parsed.skin_texture = type(parsed.skin_texture) == "string" and parsed.skin_texture or nil
		parsed.skin_mesh = type(parsed.skin_mesh) == "string" and parsed.skin_mesh or nil
		parsed.friends = type(parsed.friends) == "table" and parsed.friends or {}
		parsed.gravity = parsed.gravity == true
		parsed.creative = parsed.creative == true
		parsed.health = type(parsed.health) == "number" and parsed.health or 20
		if type(parsed.vm) ~= "table" then parsed.vm = nil end
		if type(parsed.inventory) ~= "table" then parsed.inventory = {} end
		return parsed
	end

	function M.reload()
		for id in pairs(inventories) do
			core.remove_detached_inventory("codebot:agent_" .. id)
		end
		agents = {}
		inventories = {}
		dirty = {}
		dirty_program = {}
		pos_index = {}
		index_key = {}
		unreadable = {}
		revisions = {}
		local stored_next = tonumber(M.storage:get_string("next_id")) or 0
		stored_next = math.floor(stored_next)
		if stored_next < 0 then stored_next = 0 end
		next_counter = stored_next
		local keys = M.storage:get_keys()
		if type(keys) ~= "table" then return end
		for _, key in ipairs(keys) do
			if type(key) == "string" and key:sub(1, 6) == "agent:" then
				local id = key:sub(7)
				local n = id:match("^a(%d+)$")
				if n then
					n = tonumber(n)
					if n and n > next_counter then next_counter = n end
				end
			end
		end
		for _, key in ipairs(keys) do
			if type(key) == "string" and key:sub(1, 6) == "agent:" then
				local id = key:sub(7)
				local raw = M.storage:get_string(key)
				local prog_raw = M.storage:get_string("program:" .. id)
				local rec, why = load_record(id, raw, prog_raw)
				if rec then
					agents[id] = rec
					index_add(id, rec)
				else
					unreadable[id] = true
					core.log("warning", "codebot: cannot load agent record '" .. tostring(id) .. "': " .. tostring(why))
				end
			end
		end
	end

	function M.can_access(id, player_name)
		local rec = agents[id]
		if not rec then return false end
		if type(player_name) ~= "string" or player_name == "" then return false end
		if rec.owner == player_name then return true end
		local allowed = core.check_player_privs(player_name, "protection_bypass")
		return allowed and true or false
	end

	core.register_on_leaveplayer(function(player)
		local name = player:get_player_name()
		for id, rec in pairs(agents) do
			if rec.owner == name then
				rec.creative = core.is_creative_enabled(name) and true or false
				M.touch(id)
			end
		end
	end)

	core.register_on_shutdown(function()
		M.save_dirty()
		for id, rec in pairs(agents) do
			if rec.vm and rec.vm.status == "running" then
				M.save(id)
			end
		end
	end)

	local helper_command = nil

	function M.set_helper_command(fn)
		helper_command = type(fn) == "function" and fn or nil
	end

	local autosave_timer = 0
	core.register_globalstep(function(dtime)
		autosave_timer = autosave_timer + (tonumber(dtime) or 0)
		if autosave_timer >= 1 then
			autosave_timer = autosave_timer - 1
			if autosave_timer > 1 then autosave_timer = 0 end
			M.save_dirty()
		end
	end)

	core.register_chatcommand("codebot", {
		params = "list [player] | delete <id> | helper",
		description = S("List or delete codebot agents, or open the helper window"),
		func = function(name, param)
			param = tostring(param or "")
			local cmd, arg = param:match("^(%S+)%s*(.*)$")
			if cmd == "list" then
				local target = arg
				if target:find("%s") then
					return false, S("Usage: /codebot list [player]")
				end
				if target == "" then target = name end
				if target ~= name and not core.check_player_privs(name, "server") then
					return false, S("You do not have permission to list other players' agents.")
				end
				local lines = {}
				for _, rec in ipairs(M.list()) do
					if rec.owner == target then
						lines[#lines + 1] = rec.id .. " " .. (rec.deployed and S("deployed") or S("packed"))
					end
				end
				if #lines == 0 then return true, S("No agents.") end
				return true, table.concat(lines, "\n")
			elseif cmd == "delete" then
				local id = arg
				if id == "" or id:find("%s") then
					return false, S("Usage: /codebot delete <id>")
				end
				local rec = M.get(id)
				if not rec then return false, S("No such agent.") end
				if rec.owner ~= name and not core.check_player_privs(name, "server") then
					return false, S("You do not have permission to delete that agent.")
				end
				if not M.delete(id) then
					return false, S("Cannot delete a deployed agent.")
				end
				return true, S("Deleted @1", id)
			elseif cmd == "helper" then
				if helper_command then return helper_command(name) end
				return false, S("The helper is not ready.")
			end
			return false, S("Usage: /codebot list [player] | delete <id> | helper")
		end,
	})

	M.reload()

	return M
end
