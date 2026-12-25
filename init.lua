-- SPDX-License-Identifier: GPL-3.0-or-later
codebot = {}

local modpath = core.get_modpath("codebot")

codebot.language = dofile(modpath .. "/src/language.lua")(modpath)
codebot.blocks = dofile(modpath .. "/src/blocks.lua")
codebot.program = dofile(modpath .. "/src/program.lua")(codebot.blocks)
-- Use the worker's bounded decoder for editor input on the game thread too.
local decode_json = dofile(modpath .. "/src/worker_json.lua").decode
codebot.program.json = {
	encode = function(value)
		return core.write_json(value)
	end,
	decode = decode_json,
}
codebot.compiler = dofile(modpath .. "/src/compiler.lua")(codebot.program)
codebot.vm = dofile(modpath .. "/src/vm.lua")(codebot.blocks, codebot.compiler)
codebot.labels = dofile(modpath .. "/src/labels.lua")()

codebot.json = dofile(modpath .. "/src/json.lua")
codebot.short = dofile(modpath .. "/src/short.lua")(codebot.blocks, codebot.program)
codebot.share = dofile(modpath .. "/src/share.lua")(codebot.program, codebot.language)
codebot.qr = dofile(modpath .. "/src/qr.lua")
codebot.mcp = dofile(modpath .. "/src/mcp.lua")(codebot.json, core.parse_json, core.decode_base64)
codebot.settings = dofile(modpath .. "/src/settings.lua")()
local registry = dofile(modpath .. "/src/registry.lua")(codebot.program, codebot.settings)
codebot.registry = registry
local skins = dofile(modpath .. "/src/skins.lua")(registry)
codebot.skins = skins
codebot.register_skin = skins.register_skin
local look = dofile(modpath .. "/src/look.lua")(registry)
codebot.look = look
local geometry = dofile(modpath .. "/src/geometry.lua")()
codebot.geometry = geometry
local world = dofile(modpath .. "/src/world.lua")(registry, geometry, look)
codebot.world = world
local standin = dofile(modpath .. "/src/standin.lua")()
codebot.placing = dofile(modpath .. "/src/placing.lua")(registry, world, standin, geometry, look)
codebot.containers = dofile(modpath .. "/src/containers.lua")(registry, world, standin, geometry)
codebot.combat = dofile(modpath .. "/src/combat.lua")(registry, codebot.settings, world, look)
local runtime = dofile(modpath .. "/src/runtime.lua")(registry, codebot.compiler, codebot.vm, world, codebot.settings)
codebot.runtime = runtime
local entity = dofile(modpath .. "/src/entity.lua")(registry, runtime, skins, look, world)
codebot.entity = entity
codebot.item = dofile(modpath .. "/src/item.lua")(codebot.program, registry, runtime, entity, world)
codebot.httpd = dofile(modpath .. "/src/httpd.lua")
codebot.helper_service = dofile(modpath .. "/src/helper_service.lua")

local notify_link = nil
local link = dofile(modpath .. "/src/link.lua")(
	registry, runtime, codebot.share,
	function(player_name, id, message)
		if notify_link then return notify_link(player_name, id, message) end
		return false
	end,
	codebot.httpd, codebot.settings, decode_json)
codebot.link = link

local editor_form = dofile(modpath .. "/src/editor_form.lua")(
	skins, codebot.share, codebot.settings)
local editor = dofile(modpath .. "/src/editor.lua")(
	codebot.blocks, codebot.program, registry, runtime, codebot.item, codebot.compiler,
	editor_form, skins, codebot.share, link, codebot.settings, codebot.httpd, codebot.qr)
codebot.editor = editor
notify_link = function(player_name, id, message)
	return editor.notify_link(player_name, id, message)
end
local helper = dofile(modpath .. "/src/helper.lua")(
	registry, runtime, link, codebot.labels, codebot.blocks, codebot.program,
	codebot.short, codebot.share, codebot.settings, codebot.json, codebot.mcp,
	codebot.helper_service)
codebot.helper = helper
link.set_helper({
	has = function(player) return helper.exists(player) end,
	news = function(player, id, seen) return helper.news(player, id, seen) end,
	draft = function(player, id, code) return helper.draft(player, id, code) end,
	task_done = function(player, id, n) return helper.task_done(player, id, n) end,
	example_opened = function(player, id, n) return helper.example_opened(player, id, n) end,
	example_refused = function(player, id, n) return helper.example_refused(player, id, n) end,
})
registry.set_helper_command(function(name) return helper.command(name) end)
core.register_on_player_receive_fields(function(player, formname, fields)
	if formname == "codebot:editor" then
		return editor.handle(player, formname, fields)
	end
end)

-- Direct connection: plain data and adapters without rights are prepared before asking for the insecure environment.
local function new_worker_session()
	local ok, raw = pcall(function() return SecureRandom(16):next_bytes(16) end)
	if ok and type(raw) == "string" and #raw >= 16 then
		local parts = {}
		for i = 1, 16 do parts[i] = string.format("%02x", raw:byte(i)) end
		return table.concat(parts)
	end
	return core.sha1(tostring(core.get_us_time()) .. tostring(math.random(1, 1000000000)))
end

local local_port = codebot.settings.local_port
local local_server, local_driver, permission_missing, local_error
local worker_server, worker_driver, worker_error, worker_fallback, worker_host_obj, ordinary_drive
local share_mode, worker_bridge_mod, worker_rules_mod, worker_view_mod, worker_protocol_mod, web_blob
if local_port ~= 0 then
	share_mode = codebot.settings.local_share
	local share_listen = share_mode ~= "off"
	local web_files = dofile(modpath .. "/src/web_files.lua")
	local ordinary_files = web_files.collect(modpath .. "/web")
	local drive = web_files.prepare_files(ordinary_files, local_port, codebot.httpd,
		function(text) return link.request(text) end, codebot.settings, link,
		function(req) return helper.request(req) end)
	ordinary_drive = drive
	local singleplayer = core.is_singleplayer()
	local want_worker = singleplayer and not share_listen
	if want_worker then
		worker_bridge_mod = dofile(modpath .. "/src/worker_bridge.lua")
		worker_rules_mod = dofile(modpath .. "/src/worker_rules.lua")
		worker_view_mod = dofile(modpath .. "/src/worker_view.lua")(codebot.short)
		worker_protocol_mod = dofile(modpath .. "/src/worker_protocol.lua")
		web_blob = web_files.blob(ordinary_files)
		if web_blob == nil then worker_error = "cannot read the web files" end
	end
	local env = core.request_insecure_environment()
	if env == nil then
		permission_missing = true
	else
		env.debug.sethook()
		-- The request works only directly in the main file scope, so early exits use break, not a function.
		repeat
			local ok_ffi, ffi_obj = env.pcall(env.require, "ffi")
			if not ok_ffi or ffi_obj == nil then
				local_error = "LuaJIT FFI is not available"
				break
			end
			local info = env.debug.getinfo(1, "S")
			local source = info and info.source or ""
			local path = env.string.gsub(source, "^@", "")
			path = env.string.gsub(path, "\\", "/")
			local dir = env.string.match(path, "^(.*)/[^/]*$")
			if not dir then
				local_error = "cannot find the mod directory"
				break
			end
			local function adapter(name)
				local chunk = env.loadfile(dir .. "/src/" .. name)
				if not chunk then return nil, "cannot load src/" .. name end
				local sandbox = {}
				local ok_fenv = env.pcall(env.setfenv, chunk, sandbox)
				if not ok_fenv then return nil, "cannot set the environment of " .. name end
				local ok_chunk, loaded = env.pcall(chunk)
				if not ok_chunk or loaded == nil then return nil, "cannot start " .. name end
				return loaded
			end
			local socket_sys = {
				pcall = env.pcall,
				type = env.type,
				tostring = env.tostring,
				tonumber = env.tonumber,
				byte = env.string.byte,
				clock = env.os.clock,
				time = env.os.time,
				remove_hook = env.debug.sethook,
			}
			local host_sys = {
				pcall = env.pcall,
				type = env.type,
				tostring = env.tostring,
				tonumber = env.tonumber,
				sub = env.string.sub,
				gsub = env.string.gsub,
				remove_hook = env.debug.sethook,
			}
			local socket_factory, socket_load_error = adapter("socket.lua")
			local fallback_obj = nil
			if want_worker and web_blob ~= nil and worker_error == nil then
				if socket_factory == nil then
					worker_error = socket_load_error or "cannot load src/socket.lua"
				else
					local fallback_factory, fallback_error = adapter("worker_fallback.lua")
					if fallback_factory == nil then
						worker_error = fallback_error
					else
						local ok_fb, fb, fb_reason = env.pcall(fallback_factory, ffi_obj, socket_sys,
							local_port, share_listen, socket_factory)
						if ok_fb and fb ~= nil then
							fallback_obj = fb
						else
							worker_error = env.tostring(fb_reason or fb or "cannot prepare the fallback listener")
						end
					end
				end
			end
			if want_worker and web_blob ~= nil and worker_error == nil and fallback_obj ~= nil then
				local host_factory, host_load_error = adapter("worker_host.lua")
				local bind_native, native_load_error = adapter("worker_native.lua")
				if host_factory and bind_native then
					local ok_host, host_obj, host_reason = env.pcall(host_factory, ffi_obj, host_sys,
						dir, local_port, share_mode, web_blob, bind_native)
					if ok_host and host_obj ~= nil then
						worker_host_obj, worker_fallback = host_obj, fallback_obj
					else
						worker_error = ok_host and env.tostring(host_reason or "the worker did not start")
							or ("worker adapter failed: " .. env.tostring(host_obj))
					end
				else
					worker_error = host_load_error or native_load_error
				end
			end
			if worker_host_obj == nil and worker_server == nil then
				if socket_factory then
					local ok_sock, server_obj, reason = env.pcall(socket_factory, ffi_obj, local_port, socket_sys, share_listen)
					if ok_sock and server_obj ~= nil then
						local_server, local_driver = server_obj, drive
					else
						local_error = ok_sock and env.tostring(reason or "the socket server did not start")
							or ("socket adapter failed: " .. env.tostring(server_obj))
					end
				else
					local_error = socket_load_error or "cannot load src/socket.lua"
				end
			end
		until true
	end
end

if worker_host_obj ~= nil and worker_bridge_mod ~= nil then
	local ok_bridge, ready = pcall(worker_bridge_mod.new, {
		server = worker_host_obj,
		port = local_port,
		share = share_mode,
		session = new_worker_session(),
		registry = registry,
		runtime = runtime,
		link = link,
		helper = helper,
		labels = codebot.labels,
		blocks = codebot.blocks,
		safe_lang = codebot.share.safe_lang,
		resolve_lang = codebot.share.resolve_lang,
		short = codebot.short,
		json = codebot.json,
		helper_service = codebot.helper_service,
		worker_view = worker_view_mod,
		worker_protocol = worker_protocol_mod,
		worker_rules = worker_rules_mod,
		frame_max = 1048576,
		now = function() return core.get_us_time() end,
	})
	if ok_bridge then
		worker_server, worker_driver = worker_host_obj, ready
	else
		worker_error = "worker bridge failed: " .. tostring(ready)
		local call_ok, closed_ok = pcall(worker_host_obj.close)
		worker_host_obj = nil
		if call_ok and closed_ok == true and worker_fallback then
			local ok_start, srv, why = pcall(worker_fallback.start)
			if ok_start and srv ~= nil then
				local_server, local_driver = srv, ordinary_drive
			else
				worker_error = worker_error .. "; ordinary fallback failed: " .. tostring(ok_start and why or srv)
			end
		end
		worker_fallback = nil
	end
end
if worker_server and worker_driver then
	local state = "worker"
	local fallback_server = nil
	link.set_enabled(true)
	link.set_addresses(worker_server.addresses)
	local function changed() worker_driver:access_changed() end
	helper.set_on_access_change(changed)
	link.set_on_access_change(changed)
	registry.set_on_access_change(changed)
	core.register_globalstep(function()
		if state == "worker" then
			worker_driver:step()
			if worker_driver:failed() then
				local joined = false
				if type(worker_server.reap) == "function" then joined = worker_server.reap() end
				if joined then
					if worker_fallback then
						local ok_start, srv, why = pcall(worker_fallback.start)
						if ok_start and srv ~= nil then
							fallback_server = srv
							link.set_enabled(true)
							link.set_addresses(srv.addresses)
							state = "ordinary"
							pcall(core.log, "action", "codebot: automatic worker failed, using the ordinary server")
						else
							state = "dead"
							pcall(core.log, "error", "codebot: automatic worker fallback failed: "
								.. tostring(ok_start and why or srv))
						end
					else
						state = "dead"
					end
				end
			end
		elseif state == "ordinary" then
			ordinary_drive(fallback_server)
		end
	end)
	core.register_on_shutdown(function()
		if state == "worker" then
			worker_driver:shutdown()
			worker_server.close()
		elseif state == "ordinary" and fallback_server then
			fallback_server.close()
		end
	end)
	pcall(core.log, "action", "codebot: automatic worker on port " .. tostring(local_port))
elseif local_server then
	link.set_enabled(true)
	link.set_addresses(local_server.addresses)
	core.register_globalstep(function()
		local_driver(local_server)
	end)
	core.register_on_shutdown(function()
		local_server.close()
	end)
	if worker_error then
		pcall(core.log, "action", "codebot: automatic worker unavailable, using the ordinary server: " .. tostring(worker_error))
	else
		pcall(core.log, "action", "codebot: ordinary direct connection on port " .. tostring(local_port))
	end
elseif permission_missing then
	link.set_permission_missing(true)
elseif local_error then
	core.log("warning", "codebot: direct connection not started: " .. tostring(local_error))
end
