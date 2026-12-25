-- Loaded before codebot, because it depends on nothing. All mods share their globals, so it can look at whatever codebot hands to them (spec 7.6).
-- It only looks and counts; test_probe.lua reads the result.
local P = {leaks = {}, calls = 0, hooked = 0, grabbed = {}}; codebot_probe = P
-- The real ones, because the shared ones are replaced below.
local _G, tostring, rawget, select, pairs, ipairs, getfenv, find, match = _G, tostring, rawget, select, pairs, ipairs, getfenv, string.find, string.match
local real = {type = type, pcall = pcall, getinfo = debug.getinfo, sethook = debug.sethook}
local function leak(what) P.leaks[what] = true end
local function ours(i) return i and (find(i.source, "/codebot/init.lua", 1, true) or find(i.source, "/codebot/src/socket.lua", 1, true)) end
-- The probe only watches while codebot is at work: Mineclonia calls these functions millions of times while it loads, also with 64 bit numbers of LuaJIT.
local at_work = false
local function is_socket(i) return find(i.source, "/codebot/src/socket.lua", 1, true) end
-- Foreign code may never run while the module with the sockets is on the stack: it could take its inner functions from there and call them later under a hook.
local function look_at_stack(what)
	for at = 3, 40 do
		local i = real.getinfo(at, "fS")
		if not i then return end
		if is_socket(i) then
			if i.func then P.grabbed[i.func] = true end
			leak("the stack of socket.lua in " .. what)
		end
	end
end
local function look(what, v)
	P.calls = P.calls + 1; local t = real.type(v)
	if t == "cdata" then return leak("cdata through " .. what) end
	if t == "userdata" and find(tostring(v), "ffi", 1, true) then return leak("a C library through " .. what) end
	if t ~= "table" then return end
	if rawget(v, "cdef") then return leak("ffi through " .. what) end
	local io = rawget(v, "io"); if v ~= _G and real.type(io) == "table" and rawget(io, "popen") then leak("the insecure environment through " .. what) end
end
local function back(what, ...) for i = 1, select("#", ...) do look(what .. " (result)", (select(i, ...))) end return ... end

-- Functions that any mod has. Whatever else codebot calls in C while a hook is set is a function it must not show.
local known = {}
local function know(t, depth) for _, v in pairs(t) do if real.type(v) == "function" then known[v] = true elseif real.type(v) == "table" and depth < 2 then know(v, depth + 1) end end end
know(_G, 0)
local function hook()
	local i = real.getinfo(2, "fS")
	if not i then return end
	-- Some engines expose source locations but omit the function itself.
	if i.what ~= "C" and is_socket(i) then
		if not i.func then P.hidden_socket = true; return end
		if P.calling and not P.grabbed[i.func] then leak("an inner function of socket.lua, line " .. i.linedefined) end
		P.grabbed[i.func] = true
	end
	if i.what ~= "C" or not i.func or known[i.func] then return end
	-- Who called it, apart from functions in C (pcall) and those of this file?
	for at = 3, 8 do local c = real.getinfo(at, "Sl"); if not c then return end
		if ours(c) then P.hooked = P.hooked + 1; return leak("a function seen by debug.sethook, called in " .. match(c.source, "[^/]*$") .. ":" .. c.currentline) end
		if c.what ~= "C" and not find(c.source, "codebot_probe", 1, true) then return end
	end
end
local function set_hook() real.sethook(hook, "c") end
-- Calls the functions of socket.lua that could be seen, each under a hook. They have to remove it before they do anything.
P.call_grabbed = function()
	local n, list = 0, {}; for f in pairs(P.grabbed) do list[#list + 1] = f end; P.calling = true
	for _, f in ipairs(list) do for _, args in ipairs({{}, {1, "x"}, {{}, {}}}) do n = n + 1; set_hook(); real.pcall(f, args[1], args[2]); real.sethook() end end
	return n
end
P.stop = function() P.stopped = true; real.sethook() end

-- The globals that mod code uses most, replaced by ones that look first.
for _, name in ipairs({"type", "pcall", "xpcall", "tostring", "tonumber", "ipairs", "pairs", "next", "select", "unpack", "rawget", "rawset", "rawequal", "setmetatable", "getmetatable", "assert", "error", "dofile", "loadfile", "loadstring", "load", "require", "setfenv", "getfenv"}) do
	local f = _G[name]
	if f and name ~= "getfenv" and name ~= "setfenv" then _G[name] = function(...)
		if P.stopped or not at_work then return f(...) end
		look_at_stack(name); for i = 1, select("#", ...) do look(name, (select(i, ...))) end
		if name == "dofile" and find(tostring((...)), "socket.lua", 1, true) then leak("the module with the sockets is loaded through the shared dofile") end
		return back(name, f(...))
	end end
end
for _, lib in ipairs({"table", "math", "string"}) do for name, f in pairs(_G[lib]) do if real.type(f) == "function" and name ~= "gsub" and name ~= "getn" then
	_G[lib][name] = function(...) local from = at_work and not P.stopped and real.getinfo(2, "S"); if from and ours(from) then if is_socket(from) then look_at_stack(lib .. "." .. name) end; for i = 1, select("#", ...) do look(lib .. "." .. name, (select(i, ...))) end end; return f(...) end
end end end
-- Hooks: from the moment when codebot starts to load, before each of its steps, and from inside of functions that it calls.
local get_modpath = core.get_modpath; core.get_modpath = function(n) at_work = core.get_current_modname() == "codebot"; if at_work and not P.stopped then set_hook() else real.sethook() end; return get_modpath(n) end
core.register_on_mods_loaded(function() at_work = false; real.sethook() end)
for _, name in ipairs({"parse_json", "log", "get_us_time", "write_json"}) do local f = core[name]; core[name] = function(...) if at_work and not P.stopped then look_at_stack("core." .. name); for i = 1, select("#", ...) do look("core." .. name, (select(i, ...))) end; if ours(real.getinfo(2, "S")) or name == "parse_json" then set_hook() end end; return f(...) end end
-- What codebot registers: its functions may not carry a dangerous environment.
for _, name in ipairs({"register_globalstep", "register_on_shutdown"}) do local f = core[name]; core[name] = function(fn, ...)
	if real.type(fn) == "function" then local e = getfenv(fn); look("the environment of a registered function", e); for k, v in pairs(e) do if e ~= _G then look("the environment of a registered function", v); if real.type(v) == "function" and not known[v] and not _G[k] then leak("an unknown function in the environment of a registered function: " .. tostring(k)) end end end end
	if core.get_current_modname() ~= "codebot" then return f(fn, ...) end
	return f(function(...)
		if P.stopped then return fn(...) end
		at_work = true
		set_hook()
		local ok, err = real.pcall(fn, ...)
		real.sethook()
		at_work = false
		if not ok then error(err, 0) end
	end, ...)
end end
