-- SPDX-License-Identifier: GPL-3.0-or-later
-- Trusted adapter loaded only by init.lua: starts the ordinary listener after a failed worker.
-- It receives FFI from the insecure environment and exposes one bounded starter method.
return function(ffi, sys, port, share, socket_factory)
	local remove_hook = sys.remove_hook
	remove_hook()
	local pcall, type, tostring = sys.pcall, sys.type, sys.tostring
	local server = nil
	local function start()
		remove_hook()
		if server ~= nil then return server, nil end
		if type(socket_factory) ~= "function" then return nil, "socket adapter is unavailable" end
		local ok, obj, why = pcall(socket_factory, ffi, port, sys, share)
		if not ok then return nil, tostring(obj) end
		if obj == nil then return nil, tostring(why or "the socket server did not start") end
		server = obj
		return server, nil
	end
	return {start = start}
end
