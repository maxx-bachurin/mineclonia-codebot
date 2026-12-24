-- SPDX-License-Identifier: GPL-3.0-or-later
-- Pure pause and command freshness rules for the in-game worker (spec 7.13).
local M = {}

M.PAUSE_AFTER_US = 2000000
M.COMMAND_MAX_AGE_US = 2000000

function M.world_status(is_open, last_progress_us, now_us)
	if not is_open then return nil end
	if type(last_progress_us) ~= "number" or type(now_us) ~= "number"
			or last_progress_us ~= last_progress_us or now_us ~= now_us then
		return "paused"
	end
	if now_us - last_progress_us > M.PAUSE_AFTER_US then return "paused" end
	return "active"
end

function M.command_fresh(frame, session, now_us)
	if type(frame) ~= "table" then return false, "frame" end
	if type(session) ~= "string" or session == "" then return false, "session" end
	if type(frame.session) ~= "string" or frame.session ~= session then return false, "session" end
	local tick_at = frame.tick_at
	if type(tick_at) ~= "number" or tick_at ~= tick_at
			or tick_at == math.huge or tick_at == -math.huge then
		return false, "time"
	end
	if type(now_us) ~= "number" or now_us ~= now_us
			or now_us == math.huge or now_us == -math.huge then
		return false, "clock"
	end
	local age = now_us - tick_at
	if age < 0 then return false, "future" end
	if age > M.COMMAND_MAX_AGE_US then return false, "stale" end
	return true
end

return M
