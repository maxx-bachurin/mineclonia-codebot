-- SPDX-License-Identifier: GPL-3.0-or-later
-- Test-only helper loaded before Codebot. In headless worlds it can present
-- single-player to the automatic worker test and let a test stop Codebot's
-- own globalsteps while the engine, test runner and HTTP API keep running.
local M = {
	enabled = core.settings:get_bool("codebot_test_singleplayer", false),
	paused = false,
	registered = 0,
}
_G.aaa_codebot_singleplayer = M
if M.enabled then
	core.is_singleplayer = function() return true end
end
local register_step = core.register_globalstep
core.register_globalstep = function(fn)
	if core.get_current_modname() == "codebot" then
		M.registered = M.registered + 1
		return register_step(function(dtime)
			if M.paused then return end
			return fn(dtime)
		end)
	end
	return register_step(fn)
end
function M.pause() M.paused = true end
function M.resume() M.paused = false end
