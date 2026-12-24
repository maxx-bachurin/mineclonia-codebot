-- SPDX-License-Identifier: GPL-3.0-or-later
-- Installed Luanti translation tags, scanned once at startup.
return function(modpath)
	local M = {}
	local exact = {}
	local dir = modpath .. "/locale"
	local files = core.get_dir_list(dir, false) or {}
	table.sort(files)
	for _, file in ipairs(files) do
		local tag = file:match("^codebot%.([^/]+)%.tr$")
			or file:match("^codebot_place%.([^/]+)%.tr$")
		if tag and tag:match("^[A-Za-z][A-Za-z0-9_%-]*$") then
			exact[tag:lower():gsub("_", "-")] = tag
		end
	end
	function M.resolve(lang)
		if type(lang) ~= "string" or lang == "" then return "en" end
		local norm = lang:gsub("_", "-"):lower()
		if exact[norm] then return exact[norm] end
		local base = norm:match("^[^-]+")
		if base and exact[base] then return exact[base] end
		return "en"
	end
	return M
end
