-- SPDX-License-Identifier: GPL-3.0-or-later
return function(registry, compiler, vm, world, settings)
	local M = {}

	local save_elapsed = {}
	local compiled = {}

	local function owner_online(owner)
		if type(owner) ~= "string" or owner == "" then return false end
		return core.get_player_by_name(owner) ~= nil
	end

	local function is_paused(rec)
		return not settings.run_offline and not owner_online(rec.owner)
	end

	local function code_for(rec)
		local cache = compiled[rec.id]
		if cache and cache.program == rec.program then
			return cache.code
		end
		local code, msg, path = compiler.compile(rec.program)
		if not code then return nil, msg, path end
		compiled[rec.id] = {program = rec.program, code = code}
		return code
	end

	function M.start(id)
		local rec = registry.get(id)
		if not rec then return false, "no such agent" end
		if not rec.deployed then return false, "agent is packed" end
		local code, msg, path = compiler.compile(rec.program)
		if not code then
			local text = tostring(msg)
			if type(path) == "string" and path ~= "" then
				text = text .. " at " .. path
			end
			return false, text
		end
		compiled[id] = {program = rec.program, code = code}
		rec.vm = vm.new()
		save_elapsed[id] = 0
		registry.save(id)
		return true
	end

	function M.stop(id)
		local rec = registry.get(id)
		if not rec then return false end
		rec.vm = nil
		compiled[id] = nil
		save_elapsed[id] = 0
		registry.touch(id)
		return true
	end

	function M.status(id)
		local rec = registry.get(id)
		if not rec or not rec.vm then return "idle" end
		local status = rec.vm.status
		if status == "running" and is_paused(rec) then return "paused" end
		return status
	end

	function M.tick(id, dtime)
		local rec = registry.get(id)
		if not rec or not rec.deployed or not rec.vm then return end
		if rec.vm.status ~= "running" then return end
		if is_paused(rec) then return end
		dtime = tonumber(dtime) or 0
		if dtime < 0 then dtime = 0 end
		save_elapsed[id] = (save_elapsed[id] or 0) + dtime

		local delay = tonumber(rec.vm.delay) or 0
		if delay > 0 then
			delay = delay - dtime
			if delay > 0 then
				rec.vm.delay = delay
				if save_elapsed[id] >= 5 then
					save_elapsed[id] = 0
					registry.touch(id)
				end
				return
			end
			rec.vm.delay = 0
		end

		local code, msg, path = code_for(rec)
		if not code then
			rec.vm.status = "error"
			rec.vm.error = tostring(msg)
			if type(path) == "string" and path ~= "" then
				rec.vm.path = path
			end
			save_elapsed[id] = 0
			registry.touch(id)
			return
		end

		local vmstate = rec.vm
		local before_status = vmstate.status
		local host = world.host(id)
		local _, raw = vm.step(code, vmstate, host)
		if raw then
			core.log("error", "codebot agent " .. tostring(id) .. ": " .. tostring(raw))
		end
		local cur = registry.get(id)
		if not cur or not cur.deployed or cur.vm ~= vmstate then
			return
		end
		if vmstate.status ~= before_status then
			save_elapsed[id] = 0
			registry.touch(id)
		elseif save_elapsed[id] >= 5 then
			save_elapsed[id] = 0
			registry.touch(id)
		end
	end

	return M
end
