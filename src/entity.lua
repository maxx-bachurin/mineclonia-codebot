-- SPDX-License-Identifier: GPL-3.0-or-later
return function(registry, runtime, skins, look, world)
	local M = {}
	local S = core.get_translator("codebot")
	local FALL_STEP = 0.2

	local live = {}

	local function is_active(pos)
		if core.compare_block_status then
			return core.compare_block_status(pos, "active") == true
		end
		return core.get_node_or_nil(pos) ~= nil
	end

	local function facing_yaw(facing)
		return core.dir_to_yaw(core.facedir_to_dir(facing))
	end

	local function target_of(rec)
		return {x = rec.pos.x, y = rec.pos.y - 0.5, z = rec.pos.z}
	end

	function M.object(id)
		local obj = live[id]
		if obj then
			if obj:is_valid() then
				local le = obj:get_luaentity()
				if le and le.name == "codebot:agent" and le.agent_id == id then
					return obj
				end
			end
			live[id] = nil
		end
		return nil
	end

	function M.remove(id)
		local obj = M.object(id)
		if obj then obj:remove() end
		live[id] = nil
		if look then look.clear(id) end
	end

	function M.update_skin(id)
		local obj = M.object(id)
		if not obj then return end
		local le = obj:get_luaentity()
		local rec = registry.get(id)
		if le and le.apply_skin and rec then le:apply_skin(rec) end
	end

	function M.check_all()
		local records = registry.list()
		local deployed = {}
		for _, rec in ipairs(records) do
			if rec.deployed then
				deployed[rec.id] = true
				if not M.object(rec.id) then
					if is_active(rec.pos) then
						local obj = core.add_entity(target_of(rec), "codebot:agent", rec.id)
						if obj then live[rec.id] = obj end
					end
				end
			end
		end
		local entities = core.luaentities
		if type(entities) == "table" then
			local stray = {}
			for _, le in pairs(entities) do
				if type(le) == "table" and le.name == "codebot:agent" then
					local id = le.agent_id
					local rec = type(id) == "string" and registry.get(id) or nil
					if not rec or not rec.deployed or not deployed[id] then
						stray[#stray + 1] = le
					end
				end
			end
			for _, le in ipairs(stray) do
				if le.object then le.object:remove() end
				if type(le.agent_id) == "string" then live[le.agent_id] = nil end
			end
		end
	end

	core.register_entity("codebot:agent", {
		_mcl_pistons_unmovable = true,
		_forbid_portal_teleportation = true,
		tnt_knockback = true,
		_hittable_by_projectile = true,
		initial_properties = {
			hp_max = 20,
			physical = false,
			collide_with_objects = false,
			visual = "mesh",
			mesh = "mcl_armor_character.b3d",
			textures = {"codebot_skin_default.png", "blank.png", "blank.png"},
			visual_size = {x = 0.5, y = 0.5},
			collisionbox = {-0.3, 0, -0.3, 0.3, 1.0, 0.3},
			selectionbox = {-0.3, 0, -0.3, 0.3, 1.0, 0.3},
			pointable = true,
			static_save = false,
			stepheight = 0,
			damage_per_second = 0,
		},
		apply_skin = function(self, rec)
			local look_result = skins.look(rec)
			if not look_result or not look_result.texture then return end
			if self._codebot_mesh == look_result.mesh and self._codebot_texture == look_result.texture then
				return
			end
			self._codebot_mesh = look_result.mesh
			self._codebot_texture = look_result.texture
			self.object:set_properties({
				mesh = look_result.mesh,
				textures = {look_result.texture, "blank.png", "blank.png"},
			})
		end,
		on_activate = function(self, staticdata, dtime_s)
			if type(staticdata) == "string" and staticdata ~= "" then
				self.agent_id = staticdata
			end
			if not self.agent_id then
				self.object:remove()
				return
			end
			local existing = M.object(self.agent_id)
			if existing and existing ~= self.object then
				self.object:remove()
				return
			end
			live[self.agent_id] = self.object
			self._mcl_pistons_unmovable = true
			self._forbid_portal_teleportation = true
			self.tnt_knockback = true
			self._hittable_by_projectile = true
			self.object:set_armor_groups({immortal = 1})
			local rec = registry.get(self.agent_id)
			if rec then
				self.description = S("Agent of @1", tostring(rec.owner))
				self.object:set_yaw(facing_yaw(rec.facing))
				self._move_target = target_of(rec)
				self._last_dist = 0
				self._codebot_last_pos = {x = rec.pos.x, y = rec.pos.y, z = rec.pos.z}
				self:apply_skin(rec)
				if look then look.update_animation(self.object, self, self.agent_id) end
			end
		end,
		get_staticdata = function(self)
			return self.agent_id or ""
		end,
		on_step = function(self, dtime)
			local id = self.agent_id
			if not id then
				self.object:remove()
				return
			end
			local rec = registry.get(id)
			if not rec or not rec.deployed then
				live[id] = nil
				self.object:remove()
				return
			end
			live[id] = self.object
			if rec.gravity == true and world then
				local dt = tonumber(dtime) or 0
				if dt < 0 then dt = 0 end
				local fall = self._codebot_fall or 0
				local state, moved = world.gravity_update(id, fall + dt >= FALL_STEP)
				if state == "falling" then
					fall = fall + dt
					if moved then
						fall = fall - FALL_STEP
						while fall >= FALL_STEP do
							local _, moved_again = world.gravity_update(id, true)
							if not moved_again then fall = 0; break end
							fall = fall - FALL_STEP
						end
					end
					self._codebot_fall = fall
				else
					self._codebot_fall = 0
					if state == "supported" then runtime.tick(id, dtime) end
				end
			else
				self._codebot_fall = 0
				runtime.tick(id, dtime)
			end
			rec = registry.get(id)
			if not rec or not rec.deployed then
				live[id] = nil
				self.object:remove()
				return
			end
			if codebot.combat then codebot.combat.tick(id, dtime) end
			self:apply_skin(rec)
			local last_pos = self._codebot_last_pos
			if last_pos and (last_pos.x ~= rec.pos.x or last_pos.y ~= rec.pos.y or last_pos.z ~= rec.pos.z) then
				self._codebot_last_pos = {x = rec.pos.x, y = rec.pos.y, z = rec.pos.z}
				if look then look.walk(id) end
			end
			if rec.pos then
				local want_dir = core.facedir_to_dir(rec.facing)
				local cur_dir = core.yaw_to_dir(self.object:get_yaw())
				if vector.distance(cur_dir, want_dir) > 0.001 then
					self.object:set_yaw(facing_yaw(rec.facing))
				end
				local target = target_of(rec)
				local last = self._move_target
				local cur = self.object:get_pos()
				local dist = cur and vector.distance(cur, target) or 0
				if not last or last.x ~= target.x or last.y ~= target.y or last.z ~= target.z then
					if dist > 2 then
						self.object:set_pos(target)
						self.object:set_velocity(vector.zero())
						self.object:set_acceleration(vector.zero())
						dist = 0
					elseif dist > 0.001 then
						self.object:move_to(target)
					end
					self._move_target = target
					self._last_dist = dist
				else
					local vel = self.object:get_velocity()
					local acc = self.object:get_acceleration()
					local moved_away = self._last_dist and dist > self._last_dist + 0.01
					local accel_nonzero = acc and (acc.x ~= 0 or acc.y ~= 0 or acc.z ~= 0)
					if moved_away or accel_nonzero or dist > 1.1 then
						self.object:set_pos(target)
						self.object:set_velocity(vector.zero())
						self.object:set_acceleration(vector.zero())
						self._last_dist = 0
					else
						self._last_dist = dist
					end
				end
			end
			if look then look.update_animation(self.object, self, id) end
		end,
		deal_damage = function(self, amount, reason)
			if self.agent_id and codebot.combat then
				local source = nil
				if type(reason) == "table" then
					source = reason.source or reason.direct
				end
				if codebot.combat.allowed_attacker(self.agent_id, source) then
					codebot.combat.damage(self.agent_id, amount, reason)
				end
			end
			return true
		end,
		on_punch = function(self, puncher, time_from_last_punch, tool_capabilities, dir, damage)
			if self.agent_id and codebot.combat then
				codebot.combat.punch(self.agent_id, puncher, time_from_last_punch, tool_capabilities)
			end
			return true
		end,
		on_rightclick = function(self, clicker)
			if not self.agent_id or not clicker then return false end
			local t = type(clicker)
			if t ~= "userdata" and t ~= "table" then return false end
			if not clicker:is_player() then return false end
			local name = clicker:get_player_name()
			if type(name) ~= "string" or name == "" then return false end
			if codebot.editor then
				local opened, why = codebot.editor.open(name, self.agent_id)
				if not opened and why then core.chat_send_player(name, tostring(why)) end
			end
			return true
		end,
		on_blast = function(self, damage)
			return false
		end,
	})

	local timer = 0
	core.register_globalstep(function(dtime)
		timer = timer + (tonumber(dtime) or 0)
		if timer >= 1 then
			timer = timer - 1
			if timer > 1 then timer = 0 end
			M.check_all()
		end
	end)

	return M
end
