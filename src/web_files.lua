-- SPDX-License-Identifier: GPL-3.0-or-later
-- Reads the static files of the page and drives the socket server each step (no special rights).
local M = {}

local function mime_for(path)
	local ext = path:match("%.([%w]+)$")
	ext = ext and ext:lower() or ""
	if ext == "html" then return "text/html; charset=utf-8" end
	if ext == "js" then return "text/javascript; charset=utf-8" end
	if ext == "css" then return "text/css; charset=utf-8" end
	if ext == "json" then return "application/json" end
	if ext == "svg" then return "image/svg+xml" end
	if ext == "png" then return "image/png" end
	if ext == "gif" then return "image/gif" end
	if ext == "mp3" then return "audio/mpeg" end
	if ext == "cur" then return "image/x-icon" end
	return "application/octet-stream"
end

local function collect_files(web_root, files)
	local function add_dir(dir_path, url_prefix)
		local ok_files, names = pcall(core.get_dir_list, dir_path, false)
		if ok_files and type(names) == "table" then
			table.sort(names)
			for _, name in ipairs(names) do
				local f = io.open(dir_path .. "/" .. name, "rb")
				if f then
					local data = f:read("*a")
					f:close()
					if type(data) == "string" then
						local url = url_prefix .. name
						if url == "/index.html" then url = "/" end
						files[url] = {mime_for(name), data}
					end
				end
			end
		end
		local ok_dirs, dirs = pcall(core.get_dir_list, dir_path, true)
		if ok_dirs and type(dirs) == "table" then
			table.sort(dirs)
			for _, name in ipairs(dirs) do
				add_dir(dir_path .. "/" .. name, url_prefix .. name .. "/")
			end
		end
	end
	add_dir(web_root, "/")
end

function M.collect(web_root)
	local files = {}
	collect_files(web_root, files)
	return files
end

local function be32(n)
	return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256,
		math.floor(n / 256) % 256, n % 256)
end

function M.blob(files)
	local names = {}
	for url in pairs(files) do names[#names + 1] = url end
	table.sort(names)
	local parts = {}
	for i = 1, #names do
		local url = names[i]
		local entry = files[url]
		local kind = entry and entry[1]
		local data = entry and entry[2]
		if type(url) ~= "string" or type(kind) ~= "string" or type(data) ~= "string" then return nil end
		parts[#parts + 1] = be32(#url) .. url .. be32(#kind) .. kind .. be32(#data) .. data
	end
	return table.concat(parts)
end

function M.prepare_files(files, port, httpd, api, settings, link, mcp)
	if type(files) ~= "table" then files = {} end
	if settings == nil then settings = {local_share = "off"} end
	local accepts = type(link) == "table" and type(link.accepts) == "function" and link.accepts or nil
	local server = {port = port, files = files, api = api, mcp = mcp, share = settings.local_share}
	local last_log = {}

	local function log(kind, text)
		local now = core.get_us_time()
		local last = last_log[kind]
		if last ~= nil and now - last < 60000000 then return end
		last_log[kind] = now
		core.log("error", text)
	end

	local function log_socket(logs)
		if type(logs) ~= "table" then return end
		for i = 1, #logs do
			local text = logs[i]
			if type(text) == "string" then
				local kind = text:match("^codebot: (%w+) failed:") or "socket"
				log(kind, text)
			end
		end
	end

	local function answer(data)
		local ok, result = pcall(httpd.answer, data, server)
		if not ok or (result ~= nil and type(result) ~= "string") then
			log("answer", "codebot: web server failed: " .. tostring(result))
			return false
		end
		return result
	end

	return function(socket)
		local deadline = core.get_us_time() + 2000
		repeat
			local requests, logs = socket.step()
			log_socket(logs)
			if type(requests) ~= "table" or #requests == 0 then return end
			for i = 1, #requests do
				local req = requests[i]
				if type(req) == "table" then
					local id, bytes, peer, own = req.id, req.bytes, req.peer, req.own
					local mode = settings.local_share
					local allowed = accepts ~= nil and accepts(peer, own) == true
					if not allowed then
						socket.reply(id, false)
					else
						server.share = mode
						socket.reply(id, answer(bytes))
					end
				end
			end
			if core.get_us_time() >= deadline then return end
		until false
	end
end

function M.prepare(web_root, port, httpd, api, settings, link, mcp)
	return M.prepare_files(M.collect(web_root), port, httpd, api, settings, link, mcp)
end

return M
