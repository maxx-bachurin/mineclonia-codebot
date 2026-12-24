-- SPDX-License-Identifier: GPL-3.0-or-later
-- Worker-side state: heartbeat inference, snapshot view, local reads,
-- helper conversations and forwarding live game actions (spec 7.13).
return {
	new = function(opts)
		opts = type(opts) == "table" and opts or {}
		local M = {}
		local json = opts.json
		local parse_json = opts.parse_json
		local httpd = opts.httpd
		local mcp = opts.mcp
		local short = opts.short
		local share = opts.share
		local worker_rules = opts.worker_rules
		local worker_view = opts.worker_view
		local files = type(opts.files) == "table" and opts.files or {}
		local helper_service = opts.helper_service
		local forward = opts.forward
		local sha1 = opts.sha1
		local clock = type(opts.now) == "function" and opts.now or function() return 0 end
		local wall = type(opts.wall) == "function" and opts.wall or function() return 0 end
		local note_used = opts.note_used

		local session = nil
		local open = false
		local port = nil
		local share_mode = "off"
		local snapshot = nil
		local last_progress = nil
		local tick_at = nil
		local rates = {}
		local helper = nil
		local selection = {}
		local known_helpers = {}
		local last_helpers = {}
		local used_day = {}
		local news_counter = 0
		local news_limit = nil
		local news_explicit = false
		local MAX_SAFE = 9007199254740991

		local function now_us()
			return clock()
		end

		local function now_wall()
			return wall()
		end

		local function next_news()
			if news_explicit then
				if news_counter >= news_limit then return nil end
				news_counter = news_counter + 1
				return news_counter
			end
			local wall_sec = math.floor(now_wall())
			if wall_sec > news_counter then news_counter = wall_sec end
			news_counter = news_counter + 1
			return news_counter
		end

		local function mark_used(digest)
			if type(note_used) ~= "function" or type(digest) ~= "string" then return end
			local day = math.floor(now_wall() / 86400)
			if used_day[digest] == day then return end
			local ok, sent = pcall(note_used, digest)
			if ok and sent ~= false then used_day[digest] = day end
		end

		local function entry_live(entry)
			if type(entry) ~= "table" then return false end
			if entry.expires == nil then return true end
			return now_wall() < entry.expires
		end

		local function sharing_on()
			return share_mode == "network" or share_mode == "tailscale"
		end

		local function world_now()
			if not open then return nil end
			return worker_rules.world_status(open, last_progress, now_us())
		end

		local function take_rate(bucket, max, now)
			local rl = rates[bucket]
			if not rl or now < rl.start or now - rl.start >= 1000000 then
				rl = {start = now, count = 0}
				rates[bucket] = rl
			end
			if rl.count >= max then return false end
			rl.count = rl.count + 1
			return true
		end

		local deferred_jobs = {}       -- [bot_id] = active waiting/sending job
		local deferred_results = {}    -- [link_digest] = latest result per live link
		local deferred_count = 0
		local deferred_serial = 0

		local function clear_deferred()
			deferred_jobs = {}
			deferred_results = {}
			deferred_count = 0
			deferred_serial = 0
		end

		local function link_accessible(digest, bot)
			if not open or snapshot == nil or snapshot.unavailable then return false end
			local link = snapshot.links and snapshot.links[digest]
			if type(link) ~= "table" or link.bot ~= bot then return false end
			if not entry_live(link) then return false end
			local rec = snapshot.bots and snapshot.bots[bot]
			return rec ~= nil
		end

		local function deferred_terminal(status)
			return status == "done" or status == "failed" or status == "unknown" or status == "canceled"
		end

		local function detach_deferred(job)
			if deferred_jobs[job.bot] == job then
				deferred_jobs[job.bot] = nil
				deferred_count = deferred_count - 1
				if deferred_count < 0 then deferred_count = 0 end
			end
			job.command = nil
			job.scope = nil
		end

		local function set_deferred_status(job, status)
			job.status = status
			local rec = deferred_results[job.digest]
			if rec and rec.id == job.id and rec.session == job.session then
				rec.status = status
			elseif rec == nil and link_accessible(job.digest, job.bot) then
				deferred_results[job.digest] = {
					id = job.id, mode = job.mode, status = status,
					bot = job.bot, session = job.session,
				}
			end
		end

		local function drop_waiting_deferred()
			local drop = {}
			for _, job in pairs(deferred_jobs) do
				if job.status == "waiting" then drop[#drop + 1] = job end
			end
			for i = 1, #drop do
				local job = drop[i]
				detach_deferred(job)
				job.status = "dropped"
				local rec = deferred_results[job.digest]
				if rec and rec.id == job.id then deferred_results[job.digest] = nil end
			end
		end

		local function prune_deferred()
			if not open or snapshot == nil or snapshot.unavailable then
				drop_waiting_deferred()
				deferred_results = {}
				return
			end
			local drop = {}
			for _, job in pairs(deferred_jobs) do
				if job.session ~= session then
					drop[#drop + 1] = job
				elseif job.status == "waiting" and not link_accessible(job.digest, job.bot) then
					drop[#drop + 1] = job
				end
			end
			for i = 1, #drop do
				local job = drop[i]
				detach_deferred(job)
				job.status = "dropped"
				local rec = deferred_results[job.digest]
				if rec and rec.id == job.id then deferred_results[job.digest] = nil end
			end
			for digest, rec in pairs(deferred_results) do
				if rec.session ~= session or not link_accessible(digest, rec.bot) then
					deferred_results[digest] = nil
				end
			end
		end

		local function deferred_record(digest, bot)
			prune_deferred()
			local rec = deferred_results[digest]
			if rec and rec.session == session and rec.bot == bot
					and link_accessible(digest, bot) then
				return {id = rec.id, mode = rec.mode, status = rec.status}
			end
			return nil
		end

		local function add_deferred(extra, digest, bot)
			local rec = deferred_record(digest, bot)
			if rec then extra.deferred = rec end
			return extra
		end

		local function active_deferred(id)
			for _, job in pairs(deferred_jobs) do
				if job.id == id then return job end
			end
			return nil
		end

		local function helper_scope(scope)
			if not open or not snapshot then return nil end
			local info = snapshot.helpers[scope]
			if info == nil or not entry_live(info) then return nil end
			return info
		end

		local function provider_bots(scope)
			local info = helper_scope(scope)
			if not info or not snapshot then return {} end
			local out = {}
			for _, id in ipairs(info.bots) do
				local bot = snapshot.bots[id]
				if bot then
					local name = (info.names and info.names[id]) or bot.name
					out[#out + 1] = {id = id, name = name}
				end
			end
			return out
		end

		local function provider_bot(scope, id)
			local info = helper_scope(scope)
			if not info or not snapshot then return nil end
			local allowed = false
			for _, bid in ipairs(info.bots) do
				if bid == id then allowed = true; break end
			end
			if not allowed then return nil end
			local bot = snapshot.bots[id]
			if not bot then return nil end
			return {
				id = id,
				name = (info.names and info.names[id]) or bot.name,
				program = bot.program,
				state = bot.state,
				error = bot.error,
			}
		end

		local provider = {
			bots = provider_bots,
			bot = provider_bot,
			language = function(scope)
				local info = helper_scope(scope)
				return info and info.language or "en"
			end,
			last_bot = function(scope)
				if selection[scope] ~= nil then return selection[scope] end
				local info = helper_scope(scope)
				return info and info.last or nil
			end,
			blocks = function(lang)
				local all = snapshot and snapshot.blocks
				if not all then return {} end
				return all[lang] or all.en or {}
			end,
			world = function()
				return world_now()
			end,
			available = function(scope)
				return helper_scope(scope) ~= nil
			end,
		}

		if helper_service and type(helper_service.new) == "function" then
			helper = helper_service.new({
				json = json,
				parse_json = parse_json,
				mcp = mcp,
				short = short,
				share = share,
				program = opts.program,
				provider = provider,
				authenticate = function(token)
					if not open or not snapshot or snapshot.unavailable then return nil end
					if type(sha1) ~= "function" then return nil end
					local digest = sha1(token)
					if helper_scope(digest) ~= nil then
						mark_used(digest)
						return digest
					end
					local away_entry = snapshot.away_helpers and snapshot.away_helpers[digest] or nil
					if away_entry and away_entry.expires ~= nil and now_wall() < away_entry.expires then
						mark_used(digest)
						return digest
					end
					return nil
				end,
				unavailable = function()
					return (not open) or snapshot == nil or snapshot.unavailable == true
				end,
				sha1 = sha1,
				now = function() return now_us() / 1000000 end,
				log = opts.log,
				worker_mode = true,
				next_news = next_news,
			})
		end

		local function reset_session()
			session = nil
			open = false
			snapshot = nil
			last_progress = nil
			tick_at = nil
			rates = {}
			selection = {}
			known_helpers = {}
			last_helpers = {}
			used_day = {}
			clear_deferred()
			if helper then helper.reset() end
		end

		function M.init(frame)
			if type(frame) ~= "table" then return nil, "frame" end
			local s = frame.session
			if type(s) ~= "string" or s == "" then return nil, "session" end
			local p = frame.port
			if type(p) ~= "number" or p % 1 ~= 0 or p < 1 or p > 65535 then return nil, "port" end
			local sh = frame.share
			if sh == nil then sh = "off" end
			if sh ~= "off" and sh ~= "tailscale" and sh ~= "network" then return nil, "share" end
			local news_from, news_to = frame.news_from, frame.news_to
			if news_from ~= nil or news_to ~= nil then
				if type(news_from) ~= "number" or type(news_to) ~= "number"
						or news_from ~= math.floor(news_from) or news_to ~= math.floor(news_to)
						or news_from < 0 or news_to < news_from or news_to > MAX_SAFE then
					return nil, "news"
				end
			end
			reset_session()
			if news_from ~= nil then
				news_counter = news_from - 1
				news_limit = news_to
				news_explicit = true
			else
				news_limit = nil
				news_explicit = false
			end
			session = s
			port = p
			share_mode = sh
			open = true
			last_progress = now_us()
			return true
		end

		function M.tick(frame)
			if not open then return nil, "world" end
			if type(frame) ~= "table" or frame.session ~= session then return nil, "session" end
			local ts = frame.tick_at
			if type(ts) ~= "number" or ts ~= ts or ts == math.huge or ts == -math.huge then return nil, "tick_at" end
			last_progress = now_us()
			tick_at = ts
			return true
		end

		function M.snapshot(snap)
			if not open then return nil, "world" end
			local ok, err = worker_view.validate(snap)
			if not ok then return nil, err or "invalid snapshot" end
			if snap.session ~= session then return nil, "session" end
			if snapshot ~= nil and snap.seq <= snapshot.seq then return nil, "revision" end
			-- Rebuild short programs here so empty arrays keep their list marker
			-- after the snapshot crossed JSON.
			for _, bot in pairs(snap.bots) do
				bot.program = short.to(short.from(bot.program))
			end
			if snap.unavailable == true then
				snapshot = snap
				tick_at = snap.tick_at
				drop_waiting_deferred()
				deferred_results = {}
				return true
			end
			local new_helpers = snap.helpers
			local new_away_helpers = snap.away_helpers or {}
			local new_known = {}
			for digest, info in pairs(new_helpers) do
				new_known[digest] = true
				local old_info = last_helpers[digest]
				local chosen = selection[digest]
				if chosen ~= nil then
					local still_allowed = false
					for _, id in ipairs(info.bots) do
						if id == chosen then still_allowed = true; break end
					end
					local previous_game_last = old_info and old_info.last or nil
					local new_game_last = info.last or nil
					if not still_allowed or (old_info ~= nil and new_game_last ~= previous_game_last) then
						selection[digest] = nil
					end
				end
			end
			for digest in pairs(new_away_helpers) do new_known[digest] = true end
			for digest in pairs(known_helpers) do
				if not new_known[digest] then
					selection[digest] = nil
					last_helpers[digest] = nil
					if helper then helper.drop_scope(digest) end
				end
			end
			for digest, info in pairs(new_helpers) do last_helpers[digest] = info end
			known_helpers = new_known
			snapshot = snap
			tick_at = snap.tick_at
			prune_deferred()
			return true
		end

		function M.close(frame)
			if type(frame) == "string" then frame = {session = frame} end
			if not open then return false end
			if type(frame) ~= "table" or frame.session ~= session then return false end
			reset_session()
			return true
		end

		function M.invalidate(frame)
			if not open then return false end
			if type(frame) == "table" and type(frame.session) == "string" and frame.session ~= session then
				return false
			end
			local seq = snapshot and snapshot.seq or 0
			snapshot = {
				version = 1, session = session, seq = seq, tick_at = tick_at or 0,
				bots = {}, links = {}, helpers = {}, blocks = {}, unavailable = true,
			}
			drop_waiting_deferred()
			deferred_results = {}
			return true
		end

		function M.world()
			return world_now()
		end

		function M.next_deferred()
			if not open or snapshot == nil or snapshot.unavailable then return nil end
			-- world_now measures heartbeat arrival on the worker's own clock;
			-- the game checks tick_at against the clock that produced it.
			if world_now() ~= "active" then return nil end
			if type(tick_at) ~= "number" then return nil end
			prune_deferred()
			local chosen = nil
			for _, job in pairs(deferred_jobs) do
				if job.status == "waiting" and job.session == session
						and type(job.command) == "string"
						and link_accessible(job.digest, job.bot) then
					if not chosen or (job.serial or 0) < (chosen.serial or 0) then chosen = job end
				end
			end
			if not chosen then return nil end
			local command = chosen.command
			set_deferred_status(chosen, "sending")
			chosen.command = nil
			return {id = chosen.id, session = session, tick_at = tick_at, request = command}
		end

		function M.deferred_result(id, response_text)
			if type(id) ~= "string" then return false end
			local job = active_deferred(id)
			if not job or job.status ~= "sending" then return false end
			local status = "unknown"
			if type(parse_json) == "function" and type(response_text) == "string" then
				local ok, parsed = pcall(parse_json, response_text, nil, true)
				if ok and type(parsed) == "table" then
					if parsed.ok == true then status = "done"
					elseif parsed.ok == false then status = "failed" end
				end
			end
			local draft_scope = job.scope
			local bot = job.bot
			set_deferred_status(job, status)
			detach_deferred(job)
			if status == "done" and draft_scope ~= nil and helper then
				helper.draft(draft_scope, bot, nil)
			end
			return true
		end

		function M.deferred_unknown(id)
			if type(id) ~= "string" then return false end
			local job = active_deferred(id)
			if not job or job.status ~= "sending" then return false end
			set_deferred_status(job, "unknown")
			detach_deferred(job)
			return true
		end

		local function json_response(t)
			t.world = world_now() or "paused"
			if sharing_on() then t.pair = true end
			return json.encode(t)
		end

		local function count_list(list)
			if type(list) ~= "table" then return 0 end
			local n = 0
			for i = 1, #list do
				local node = list[i]
				if type(node) == "table" then
					n = n + 1
					n = n + count_list(node.body)
					n = n + count_list(node.else_body)
				end
			end
			return n
		end

		local function count_program(program)
			return count_list(program)
		end

		local function messages_for(lang)
			local all = snapshot and snapshot.messages
			if type(all) ~= "table" then return {} end
			if type(all[lang]) == "table" then return all[lang] end
			local base = type(lang) == "string" and lang:match("^[^-_]+") or nil
			if base and type(all[base]) == "table" then return all[base] end
			if type(all.en) == "table" then return all.en end
			return {}
		end

		local function message_text(key, lang, fallback)
			local text = messages_for(lang)[key]
			if type(text) == "string" and text ~= "" then return text end
			return fallback
		end

		local function error_text(lang, err)
			local msg = type(err) == "string" and err ~= "" and err or "unknown error"
			local template = message_text("program_error", lang, "Program error: @1")
			return (template:gsub("@1", function() return msg end))
		end

		local function base_error(lang, bot)
			if bot and bot.state == "error" then return error_text(lang, bot.error) end
			return ""
		end

		local function link_error(link, lang, bot)
			if link and type(link.message) == "string" and link.message ~= "" then return link.message end
			return base_error(lang, bot)
		end

		local function paused_message(lang)
			return message_text("paused", lang, "The world is paused. Resume the game and try again.")
		end

		local function busy_message(lang)
			return message_text("busy", lang, "Wait a second before loading another code.")
		end

		local function invalid_message(lang)
			return message_text("invalid", lang, "Invalid value.")
		end

		local function helper_available(scope)
			return scope ~= nil and helper_scope(scope) ~= nil
		end

		local function paused_response(lang, link, bot)
			local t = {ok = false, error = "paused", message = paused_message(lang or "en")}
			if link and bot then
				t.name = link.name or bot.name
				t.state = bot.state
				t.blocks = count_program(bot.program)
				if link.helper and helper_available(link.helper) then t.helper = true end
				t.can_defer = true
			end
			return json_response(t)
		end

		local function busy_response(lang, link, bot)
			local t = {ok = false, error = "busy", message = busy_message(lang or "en")}
			if link and bot then
				t.name = link.name or bot.name
				t.state = bot.state
				t.blocks = count_program(bot.program)
				if link.helper and helper_available(link.helper) then t.helper = true end
				t.can_defer = true
			end
			return json_response(t)
		end

		local function decorate_forward(result, link)
			local ok, parsed = pcall(parse_json, type(result) == "string" and result or "", nil, true)
			if not ok or type(parsed) ~= "table" then
				return json_response({ok = false, message = "internal error"})
			end
			if link and type(link.name) == "string" and link.name ~= "" then parsed.name = link.name end
			parsed.can_defer = true
			return json_response(parsed)
		end

		local function forward_raw(raw_text)
			if type(forward) ~= "function" then return nil end
			return forward({session = session, tick_at = tick_at, text = raw_text})
		end

		local function forward_text(raw_text, link)
			return decorate_forward(forward_raw(raw_text), link)
		end

		local function consume_unknown()
			if not take_rate("__unknown__", 20, now_us()) then
				return busy_response("en", nil, nil)
			end
			return nil
		end

		function M.api(text)
			if type(text) ~= "string" or #text > 262144 then
				local busy = consume_unknown(); if busy then return busy end
				return json_response({ok = false, error = "key"})
			end
			local ok_parse, parsed = pcall(parse_json, text, nil, true)
			if not ok_parse or type(parsed) ~= "table" then
				local busy = consume_unknown(); if busy then return busy end
				return json_response({ok = false, error = "key"})
			end
			local action = parsed["do"]

			-- Worker mode is selected with sharing off; pairing and away entries remain
			-- handled for the shared public API contract.
			if action == "pair" then
				local busy = consume_unknown(); if busy then return busy end
				if not sharing_on() then return json_response({ok = false, error = "key"}) end
				if world_now() ~= "active" then return paused_response("en", nil, nil) end
				return forward_text(text)
			end

			local raw_key = parsed.t
			local digest = nil
			if type(raw_key) == "string" and raw_key ~= "" and type(sha1) == "function" then
				digest = sha1(raw_key)
			end
			if open and snapshot == nil then return json_response({ok = false, error = "away"}) end
			if open and snapshot and snapshot.unavailable then
				return json_response({ok = false, error = "away"})
			end
			local link = digest and open and snapshot and snapshot.links[digest] or nil
			if not link then
				if digest and open and snapshot and snapshot.away then
					local away_entry = snapshot.away[digest]
					if away_entry then
						if away_entry.expires ~= nil and now_wall() >= away_entry.expires then
							return json_response({ok = false, error = "key"})
						end
						return json_response({ok = false, error = "away"})
					end
				end
				local busy = consume_unknown(); if busy then return busy end
				return json_response({ok = false, error = "key"})
			end
			if not snapshot then return json_response({ok = false, error = "key"}) end
			if not entry_live(link) then return json_response({ok = false, error = "key"}) end
			local bot = snapshot.bots[link.bot]
			if not bot then return json_response({ok = false, error = "key"}) end
			mark_used(digest)
			local lang = link.language or "en"
			local now = now_us()
			prune_deferred()
			if not take_rate("link:" .. digest, 5, now) then return busy_response(lang, link, bot) end
			local scope = link.helper and helper_available(link.helper) and link.helper or nil
			if scope ~= nil then selection[scope] = link.bot end

			local function respond(ok, message, extra)
				local t = {
					ok = ok == true,
					message = type(message) == "string" and message or "",
					name = link.name or bot.name,
					state = bot.state,
					blocks = count_program(bot.program),
					can_defer = true,
				}
				if scope then t.helper = true end
				if extra then
					for k, v in pairs(extra) do t[k] = v end
				end
				return json_response(t)
			end

			if action == "hello" then
				local extra = {}
				if scope and helper then
					local news = helper.news(scope, link.bot, parsed.seen)
					if news then extra.news = news end
				end
				add_deferred(extra, digest, link.bot)
				return respond(true, link_error(link, lang, bot), extra)
			elseif action == "get" then
				local extra = {code = share.encode(short.from(bot.program))}
				if scope and helper then
					local news = helper.news(scope, link.bot, parsed.seen)
					if news then extra.news = news end
				end
				add_deferred(extra, digest, link.bot)
				return respond(true, link_error(link, lang, bot), extra)
			elseif action == "draft" then
				if scope and helper then
					helper.draft(scope, link.bot, parsed.code)
					local job = deferred_jobs[link.bot]
					if job and job.scope == scope
							and (job.status == "waiting" or job.status == "sending") then
						job.scope = nil
					end
				end
				return respond(true, "")
			elseif action == "task_done" or action == "example_opened" or action == "example_refused" then
				local accepted, why = true, nil
				if scope and helper then
					if action == "task_done" then accepted, why = helper.task_done(scope, link.bot, parsed.n)
					elseif action == "example_opened" then accepted, why = helper.example_opened(scope, link.bot, parsed.n)
					else accepted, why = helper.example_refused(scope, link.bot, parsed.n) end
				end
				if accepted == false then
					return respond(false, why or "The news limit for this session is reached.")
				end
				return respond(true, "")
			elseif action == "defer" then
				local extra = {}
				local function reply(ok, message, error_code)
					add_deferred(extra, digest, link.bot)
					if error_code ~= nil then extra.error = error_code end
					return respond(ok, message, extra)
				end
				if world_now() ~= "paused" then
					return reply(false, invalid_message(lang), "already_active")
				end
				local mode = parsed.mode
				if mode ~= "load" and mode ~= "run" then
					return reply(false, invalid_message(lang))
				end
				local code = parsed.code
				if type(code) ~= "string" then
					return reply(false, invalid_message(lang))
				end
				local program = share.decode(code)
				if not program then
					return reply(false, invalid_message(lang))
				end
				prune_deferred()
				if deferred_jobs[link.bot] ~= nil then
					return reply(false, invalid_message(lang), "already_waiting")
				end
				if deferred_count >= 16 then
					return reply(false, invalid_message(lang))
				end
				if not link_accessible(digest, link.bot) then
					return reply(false, invalid_message(lang))
				end
				local command = json.encode({["do"] = mode, t = raw_key, code = code})
				if type(command) ~= "string" or #command > 262144 then
					return reply(false, invalid_message(lang))
				end
				deferred_serial = deferred_serial + 1
				local id = nil
				if type(sha1) == "function" then
					id = sha1(tostring(session) .. ":" .. tostring(deferred_serial) .. ":"
						.. tostring(now) .. ":" .. digest .. ":" .. tostring(link.bot))
					if type(id) == "string" and #id > 24 then id = id:sub(1, 24) end
				end
				if type(id) ~= "string" or id == "" then
					id = "job-" .. tostring(deferred_serial) .. "-" .. tostring(math.floor(now))
				end
				local job = {
					id = id, session = session, bot = link.bot, digest = digest,
					mode = mode, status = "waiting", command = command, serial = deferred_serial,
					scope = scope,
				}
				deferred_jobs[job.bot] = job
				deferred_count = deferred_count + 1
				deferred_results[digest] = {
					id = id, mode = mode, status = "waiting", bot = link.bot, session = session,
				}
				return reply(true, "")
			elseif action == "cancel" then
				local extra = {}
				local function reply(ok, message, error_code)
					add_deferred(extra, digest, link.bot)
					if error_code ~= nil then extra.error = error_code end
					return respond(ok, message, extra)
				end
				local id = parsed.id
				if type(id) ~= "string" or id == "" then
					return reply(false, invalid_message(lang))
				end
				prune_deferred()
				local job = deferred_jobs[link.bot]
				if job and job.id == id and job.digest == digest and job.session == session then
					if job.status == "waiting" then
						set_deferred_status(job, "canceled")
						detach_deferred(job)
						return reply(true, "")
					end
					return reply(false, invalid_message(lang), "too_late")
				end
				local rec = deferred_results[digest]
				if rec and rec.id == id and rec.session == session and rec.bot == link.bot
						and deferred_terminal(rec.status) then
					return reply(false, invalid_message(lang), "too_late")
				end
				return reply(false, invalid_message(lang))
			elseif action == "load" or action == "run" or action == "stop" then
				if world_now() ~= "active" then return paused_response(lang, link, bot) end
				local previous = deferred_results[digest]
				local terminal_id = nil
				if previous and previous.session == session and previous.bot == link.bot
						and deferred_terminal(previous.status) then
					terminal_id = previous.id
				end
				local result = forward_raw(text)
				local okf, reply = pcall(parse_json, type(result) == "string" and result or "", nil, true)
				if okf and type(reply) == "table" and reply.ok == true then
					if (action == "load" or (action == "run" and parsed.code ~= nil)) and scope and helper then
						helper.draft(scope, link.bot, nil)
					end
					if terminal_id ~= nil then
						local current = deferred_results[digest]
						if current and current.id == terminal_id and current.session == session
								and current.bot == link.bot and deferred_terminal(current.status) then
							deferred_results[digest] = nil
						end
					end
				end
				return decorate_forward(result, link)
			end
			return respond(false, invalid_message(lang))
		end

		function M.answer_http(data)
			if type(data) ~= "string" then data = tostring(data or "") end
			local server = {
				port = port or 18322,
				files = files,
				share = share_mode,
				api = function(text) return M.api(text) end,
				mcp = function(req)
					if not helper then return 404, "", {} end
					return helper.request(req)
				end,
			}
			return httpd.answer(data, server)
		end

		return M
	end,
}
