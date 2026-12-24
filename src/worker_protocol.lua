-- SPDX-License-Identifier: GPL-3.0-or-later
-- Game-side worker protocol glue: framed init/tick/snapshot/close sends and
-- command validation at call time (spec 7.13).
-- This module receives only plain values and callbacks; no insecure environment.
local M = {}

local REJECT_PAUSED = '{"ok":false,"error":"paused","message":"The world is paused. Resume the game and try again."}'
local INTERNAL_ERROR = '{"ok":false,"message":"internal error"}'

function M.new(opts)
	opts = type(opts) == "table" and opts or {}
	local session = opts.session
	if type(session) ~= "string" or session == "" then
		error("worker_protocol.new needs a session", 2)
	end
	local now = type(opts.now) == "function" and opts.now or function() return 0 end
	local link_request = opts.link_request
	local send = opts.send
	local rules = opts.worker_rules
	if type(rules) ~= "table" then
		error("worker_protocol.new needs worker_rules", 2)
	end

	local self = {}
	local tick_no = 0

	local function emit(frame)
		if type(send) == "function" then pcall(send, frame) end
	end

	function self.start(port, share, news_from, news_to)
		tick_no = 0
		local frame = {type = "init", protocol = 1, session = session, port = port, share = share or "off"}
		if type(news_from) == "number" and type(news_to) == "number" then
			frame.news_from = news_from
			frame.news_to = news_to
		end
		emit(frame)
		return true
	end

	function self.tick()
		tick_no = tick_no + 1
		local frame = {type = "tick", session = session, tick = tick_no, tick_at = now()}
		emit(frame)
		return frame
	end

	function self.receive(frame)
		if type(frame) ~= "table" then return INTERNAL_ERROR end
		if frame.type ~= nil and frame.type ~= "command" then return INTERNAL_ERROR end
		local result
		local fresh = rules.command_fresh(frame, session, now())
		if not fresh then
			result = REJECT_PAUSED
		elseif type(link_request) ~= "function" then
			result = INTERNAL_ERROR
		else
			local ok, text = pcall(link_request, frame.text)
			if ok and type(text) == "string" then result = text
			else result = INTERNAL_ERROR end
		end
		emit({type = "result", id = frame.id, session = session, text = result})
		return result
	end

	function self.close()
		emit({type = "close", session = session})
		return true
	end

	return self
end

return M
