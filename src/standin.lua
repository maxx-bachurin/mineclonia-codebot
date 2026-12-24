-- SPDX-License-Identifier: GPL-3.0-or-later
return function()
	local M = {}

	function M.make(rec, stack)
		local dir = core.facedir_to_dir(rec.facing)
		local yaw = core.dir_to_yaw(dir)
		local feet = vector.new(rec.pos.x, rec.pos.y - 0.5, rec.pos.z)
		local wield = ItemStack(stack or ItemStack(""))
		local meta_values = {}

		local player = {
			is_fake_player = true,
			is_player = function() return true end,
			get_player_name = function() return rec.owner end,
			get_pos = function()
				return vector.new(feet.x, feet.y, feet.z)
			end,
			get_look_dir = function()
				return vector.new(dir.x, dir.y, dir.z)
			end,
			get_look_horizontal = function() return yaw end,
			get_look_vertical = function() return 0 end,
			get_player_control = function() return {sneak = true} end,
			get_wielded_item = function() return ItemStack(wield) end,
			get_meta = function()
				return {
					get_string = function(_, key) return meta_values[key] or "" end,
					set_string = function(_, key, value) meta_values[key] = value end,
					get_int = function(_, key) return tonumber(meta_values[key]) or 0 end,
					set_int = function(_, key, value) meta_values[key] = tostring(value) end,
					get_float = function(_, key) return tonumber(meta_values[key]) or 0 end,
					set_float = function(_, key, value) meta_values[key] = tostring(value) end,
					get_bool = function(_, key) return meta_values[key] == "true" end,
					set_bool = function(_, key, value) meta_values[key] = value and "true" or "false" end,
				}
			end,
			get_luaentity = function() return nil end,
			get_properties = function()
				return {
					eye_height = 1.6,
					collisionbox = {-0.3, 0, -0.3, 0.3, 1.8, 0.3},
				}
			end,
		}
		return player
	end

	return M
end
