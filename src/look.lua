-- SPDX-License-Identifier: GPL-3.0-or-later
return function(registry)
	local M = {}

	local state = {}
	local ANIMATIONS = {
		stand = {x = 0, y = 79},
		walk = {x = 168, y = 187},
		mine = {x = 189, y = 198},
	}

	local function now()
		return core.get_us_time() / 1000000
	end

	local function get_state(id)
		local st = state[id]
		if not st then
			st = {walk_until = 0, mine_until = 0}
			state[id] = st
		end
		return st
	end

	function M.walk(id)
		if type(id) ~= "string" then return end
		get_state(id).walk_until = now() + 0.3
	end

	function M.mine(id)
		if type(id) ~= "string" then return end
		get_state(id).mine_until = now() + 0.4
	end

	function M.clear(id)
		if type(id) == "string" then state[id] = nil end
	end

	function M.play_sound(spec, pos)
		if type(pos) ~= "table" then return end
		local sound
		if type(spec) == "string" and spec ~= "" then
			sound = spec
		elseif type(spec) == "table" and type(spec.name) == "string" and spec.name ~= "" then
			sound = spec
		else
			return
		end
		core.sound_play(sound, {
			pos = {x = pos.x, y = pos.y, z = pos.z},
			max_hear_distance = 16,
		}, true)
	end

	function M.node_sound(node_name, kind, pos)
		local def = core.registered_nodes[node_name]
		local sounds = def and def.sounds
		if type(sounds) == "table" then
			M.play_sound(sounds[kind], pos)
		end
	end

	function M.track_sound(fn)
		local old = core.sound_play
		local played = false
		core.sound_play = function(...)
			played = true
			return old(...)
		end
		local ok, err = pcall(fn)
		core.sound_play = old
		return ok, err, played
	end

	function M.update_animation(object, entity, id)
		if not object or not object.set_animation then return end
		local st = state[id]
		local t = now()
		local name = "stand"
		if st and st.mine_until > t then
			name = "mine"
		elseif st and st.walk_until > t then
			name = "walk"
		end
		if entity._codebot_anim ~= name then
			entity._codebot_anim = name
			local frames = ANIMATIONS[name]
			object:set_animation({x = frames.x, y = frames.y}, 30, 0.2)
		end
	end

	return M
end
