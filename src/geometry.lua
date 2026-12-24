-- SPDX-License-Identifier: GPL-3.0-or-later
return function()
	local M = {}

	local FACING_DIRS = {
		{x = 0, y = 0, z = 1},
		{x = 1, y = 0, z = 0},
		{x = 0, y = 0, z = -1},
		{x = -1, y = 0, z = 0},
	}

	M.FACING_DIRS = FACING_DIRS

	function M.vec(pos)
		return vector.new(pos.x, pos.y, pos.z)
	end

	function M.add_pos(p, d)
		return vector.new(p.x + d.x, p.y + d.y, p.z + d.z)
	end

	function M.norm_facing(f)
		f = math.floor(tonumber(f) or 0) % 4
		if f < 0 then f = f + 4 end
		return f
	end

	function M.dir_vector(facing, dir)
		if dir == "up" then return {x = 0, y = 1, z = 0} end
		if dir == "down" then return {x = 0, y = -1, z = 0} end
		facing = M.norm_facing(facing)
		local idx
		if dir == "forward" then
			idx = facing
		elseif dir == "back" then
			idx = (facing + 2) % 4
		elseif dir == "left" then
			idx = (facing + 3) % 4
		elseif dir == "right" then
			idx = (facing + 1) % 4
		else
			return nil
		end
		return FACING_DIRS[idx + 1]
	end

	function M.unfinished_chunk(pos)
		local lg = mcl_levelgen
		if type(lg) == "table" and type(lg.is_protected_chunk) == "function" then
			return lg.is_protected_chunk(pos) == true
		end
		return false
	end

	return M
end
