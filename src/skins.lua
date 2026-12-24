-- SPDX-License-Identifier: GPL-3.0-or-later
return function(registry)
	local M = {}
	local S = core.get_translator("codebot")
	local modpath = core.get_modpath("codebot")

	local DEFAULT_MESH = "mcl_armor_character.b3d"
	local FEMALE_MESH = "mcl_armor_character_female.b3d"
	local defs = {}

	local function valid_name(name)
		return type(name) == "string" and name ~= "" and #name <= 32
			and name:match("^[%w_]+$") ~= nil
	end

	local function valid_mesh(mesh)
		if mesh == DEFAULT_MESH or mesh == FEMALE_MESH then return mesh end
		return DEFAULT_MESH
	end

	local function readable_name(name)
		local text = tostring(name):gsub("_", " ")
		return text:sub(1, 1):upper() .. text:sub(2)
	end

	local function add_definition(name, def)
		defs[name] = def
	end

	function M.register_skin(name, def)
		if not valid_name(name) then return false, S("Invalid skin name.") end
		if name == "player" then return false, S("That skin name is reserved.") end
		if defs[name] then return false, S("That skin is already registered.") end
		if type(def) ~= "table" then return false, S("Invalid skin definition.") end
		if type(def.description) ~= "string" or def.description == "" then
			return false, S("Invalid skin description.")
		end
		if type(def.texture) ~= "string" or def.texture == "" then
			return false, S("Invalid skin texture.")
		end
		add_definition(name, {description = def.description, texture = def.texture})
		return true
	end

	local function owner_skin(rec)
		if type(mcl_player) ~= "table" or type(mcl_player.players) ~= "table" then
			return nil
		end
		local player = core.get_player_by_name(rec.owner)
		if not player then return nil end
		local state = mcl_player.players[player]
		if type(state) ~= "table" or type(state.textures) ~= "table" then
			return nil
		end
		local texture = state.textures[1]
		if type(texture) ~= "string" or texture == "" then return nil end
		return valid_mesh(state.model), texture
	end

	local function default_look()
		local def = defs["default"]
		return {
			mesh = DEFAULT_MESH,
			texture = def and def.texture or "codebot_skin_default.png",
		}
	end

	function M.list()
		local names = {}
		for name in pairs(defs) do
			if name ~= "default" and name ~= "player" then
				names[#names + 1] = name
			end
		end
		table.sort(names)
		local out = {"default", "player"}
		for i = 1, #names do out[#out + 1] = names[i] end
		return out
	end

	function M.get(name)
		if type(name) ~= "string" then return nil end
		return defs[name]
	end

	function M.look(rec)
		if type(rec) ~= "table" then return default_look() end
		if rec.skin == "player" then
			local live_mesh, live_texture = owner_skin(rec)
			if live_texture then
				if rec.skin_mesh ~= live_mesh or rec.skin_texture ~= live_texture then
					rec.skin_mesh = live_mesh
					rec.skin_texture = live_texture
					registry.touch(rec.id)
				end
				return {mesh = live_mesh, texture = live_texture}
			end
			if type(rec.skin_texture) == "string" and rec.skin_texture ~= "" then
				return {mesh = valid_mesh(rec.skin_mesh), texture = rec.skin_texture}
			end
			return default_look()
		end
		local def = defs[rec.skin]
		if not def or type(def.texture) ~= "string" or def.texture == "" then
			return default_look()
		end
		return {mesh = DEFAULT_MESH, texture = def.texture}
	end

	function M.set(id, name)
		local rec = registry.get(id)
		if not rec then return false end
		if not defs[name] then return false end
		rec.skin = name
		if name == "player" then
			local mesh, texture = owner_skin(rec)
			if texture then
				rec.skin_mesh = mesh
				rec.skin_texture = texture
			end
		end
		registry.touch(id)
		if codebot.entity and codebot.entity.update_skin then
			codebot.entity.update_skin(id)
		end
		return true
	end

	-- Register bundled skins from the mod's textures directory.
	local files = core.get_dir_list(modpath .. "/textures", false)
	if type(files) == "table" then
		table.sort(files)
		for _, file in ipairs(files) do
			local name = file:match("^codebot_skin_([%w_]+)%.png$")
			if name and name ~= "player" and not defs[name] then
				add_definition(name, {
					description = S(readable_name(name)),
					texture = file,
				})
			end
		end
	end
	if not defs["default"] then
		add_definition("default", {
			description = S("Default"),
			texture = "codebot_skin_default.png",
		})
	end
	add_definition("player", {
		description = S("Same as my player"),
	})

	return M
end
