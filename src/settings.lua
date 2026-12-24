-- SPDX-License-Identifier: GPL-3.0-or-later
return function()
	local M = {}

	local max_raw = tonumber(core.settings:get("codebot_max_agents"))
	if not max_raw or max_raw ~= max_raw then max_raw = 4 end
	max_raw = math.floor(max_raw)
	if max_raw < 0 then max_raw = 4 end
	M.max_agents = max_raw

	local stored_raw = tonumber(core.settings:get("codebot_max_stored"))
	if not stored_raw or stored_raw ~= stored_raw then stored_raw = 16 end
	stored_raw = math.floor(stored_raw)
	if stored_raw < 0 then stored_raw = 16 end
	M.max_stored = stored_raw

	local port_raw = tonumber(core.settings:get("codebot_local_port"))
	if not port_raw or port_raw ~= port_raw then port_raw = 18322 end
	port_raw = math.floor(port_raw)
	if port_raw ~= 0 and (port_raw < 1024 or port_raw > 65535) then port_raw = 18322 end
	M.local_port = port_raw

	local share_raw = core.settings:get("codebot_local_share")
	if share_raw == "network" or share_raw == "tailscale" or share_raw == "off" then
		M.local_share = share_raw
	else
		M.local_share = "off"
		if share_raw ~= nil and share_raw ~= "" then
			core.log("warning", "codebot: ignored invalid codebot_local_share setting")
		end
	end

	local function bool_setting(name, default)
		local v = core.settings:get_bool(name)
		if v == nil then return default end
		return v
	end

	M.run_offline = bool_setting("codebot_run_offline", false)
	M.attack_players = bool_setting("codebot_attack_players", true)
	M.offline_guard = bool_setting("codebot_offline_guard", false)

	function M.check_url(s)
		if type(s) ~= "string" or #s == 0 or #s > 500 then return "" end
		if not (s:sub(1, 7) == "http://" or s:sub(1, 8) == "https://") then return "" end
		for i = 1, #s do
			local b = s:byte(i)
			if b <= 0x20 or b == 0x7F or b == 35 then return "" end
		end
		return s
	end

	local raw_url = core.settings:get("codebot_editor_url")
	M.editor_url = M.check_url(raw_url)
	if raw_url and raw_url ~= "" and M.editor_url == "" then
		core.log("warning", "codebot: ignored invalid codebot_editor_url setting")
	end

	return M
end
