-- SPDX-License-Identifier: GPL-3.0-or-later
-- Entry point executed in the worker's isolated LuaJIT state (spec 7.13).
local root, port_text, share, in_fd_text, out_fd_text, ctrl_fd_text, web_blob = ...
if type(root) ~= "string" or root == "" or #root > 4096 then error("worker: bad root", 0) end
local port = tonumber(port_text)
local in_fd, out_fd, ctrl_fd = tonumber(in_fd_text), tonumber(out_fd_text), tonumber(ctrl_fd_text)
if type(port) ~= "number" or port % 1 ~= 0 or port < 1 or port > 65535 then error("worker: bad port", 0) end
if type(share) ~= "string" then error("worker: bad share", 0) end
if type(in_fd) ~= "number" or type(out_fd) ~= "number" or type(ctrl_fd) ~= "number" then error("worker: bad pipes", 0) end
if type(web_blob) ~= "string" or #web_blob > 16777216 then error("worker: bad web files", 0) end

local ffi = require("ffi")
local bind_native = dofile(root .. "/src/worker_native.lua")
local native, native_error = bind_native(ffi, pcall, string.gsub, tostring)
if native_error then error("worker: " .. native_error, 0) end
local C = ffi.C
if not native then
	local ok_decl, decl_err = pcall(ffi.cdef, [[
		struct codebot_worker_pollfd2 { int fd; short events; short revents; };
		struct codebot_worker_timespec2 { long tv_sec; long tv_nsec; };
		long codebot_worker2_read(int fd, void *buf, unsigned long count) __asm__("read");
		long codebot_worker2_write(int fd, const void *buf, unsigned long count) __asm__("write");
		int codebot_worker2_poll(struct codebot_worker_pollfd2 *fds, unsigned long nfds, int timeout) __asm__("poll");
		int codebot_worker2_clock_gettime(int clk, struct codebot_worker_timespec2 *tp) __asm__("clock_gettime");
		unsigned char *codebot_worker2_SHA1(const unsigned char *d, unsigned long n, unsigned char *md) __asm__("SHA1");
		unsigned long codebot_worker2_compressBound(unsigned long n) __asm__("compressBound");
		int codebot_worker2_compress2(unsigned char *dest, unsigned long *destLen, const unsigned char *source, unsigned long sourceLen, int level) __asm__("compress2");
		int codebot_worker2_uncompress(unsigned char *dest, unsigned long *destLen, const unsigned char *source, unsigned long sourceLen) __asm__("uncompress");
		int codebot_worker2_EVP_EncodeBlock(unsigned char *t, const unsigned char *f, int n) __asm__("EVP_EncodeBlock");
		int codebot_worker2_EVP_DecodeBlock(unsigned char *t, const unsigned char *f, int n) __asm__("EVP_DecodeBlock");
	]])
	if not ok_decl then error("worker: ABI declarations failed: " .. tostring(decl_err), 0) end
	local symbol_checks = {
		{"read", function() return C.codebot_worker2_read end},
		{"write", function() return C.codebot_worker2_write end},
		{"poll", function() return C.codebot_worker2_poll end},
		{"clock_gettime", function() return C.codebot_worker2_clock_gettime end},
		{"SHA1", function() return C.codebot_worker2_SHA1 end},
		{"compressBound", function() return C.codebot_worker2_compressBound end},
		{"compress2", function() return C.codebot_worker2_compress2 end},
		{"uncompress", function() return C.codebot_worker2_uncompress end},
		{"EVP_EncodeBlock", function() return C.codebot_worker2_EVP_EncodeBlock end},
		{"EVP_DecodeBlock", function() return C.codebot_worker2_EVP_DecodeBlock end},
	}
	for i = 1, #symbol_checks do
		local entry = symbol_checks[i]
		local ok, symbol = pcall(entry[2])
		if not ok or symbol == nil then error("worker: missing symbol " .. entry[1], 0) end
	end
end

local MAX_JSON = 262144
local MAX_FRAME = 1048576
local MAX_OUT = 4194304
local MAX_ADAPTER = 1048576
local os_time, os_clock = os.time, os.clock
local traceback = debug.traceback
local stderr = io and io.stderr or nil

local function copy_buf(s)
	local n = #s
	local buf = ffi.new("unsigned char[?]", n > 0 and n or 1)
	if n > 0 then ffi.copy(buf, s, n) end
	return buf, n
end
local function sha1(s)
	if type(s) ~= "string" or #s > MAX_ADAPTER then error("sha1 expects a bounded string", 2) end
	local md = ffi.new("unsigned char[20]")
	if native then
		if native.sha1(s, #s, md) ~= 0 then error("sha1 failed", 2) end
	else
		local buf, n = copy_buf(s)
		if C.codebot_worker2_SHA1(buf, n, md) == nil then error("sha1 failed", 2) end
	end
	local raw = ffi.string(md, 20)
	return (raw:gsub(".", function(c) return string.format("%02x", string.byte(c)) end))
end
local function encode_base64(s)
	if type(s) ~= "string" or #s > MAX_ADAPTER then error("base64 encode expects a bounded string", 2) end
	local n = #s
	if n == 0 then return "" end
	local cap = 4 * math.floor((n + 2) / 3) + 1
	local out = ffi.new("unsigned char[?]", cap)
	if native then
		local out_len = ffi.new("uint64_t[1]")
		if native.base64_encode(s, n, ffi.cast("char *", out), cap, out_len) ~= 0 then
			error("base64 encode failed", 2)
		end
		return ffi.string(out, tonumber(out_len[0]))
	end
	local buf = copy_buf(s)
	local written = C.codebot_worker2_EVP_EncodeBlock(out, buf, n)
	if written < 0 then error("base64 encode failed", 2) end
	return ffi.string(out, written)
end
local function decode_base64(s)
	if type(s) ~= "string" or #s > MAX_ADAPTER or #s % 4 ~= 0 then error("invalid base64", 2) end
	local n = #s
	if n == 0 then return "" end
	local pad = 0
	while pad < 2 and s:sub(n - pad, n - pad) == "=" do pad = pad + 1 end
	local body = s:sub(1, n - pad)
	if body == "" and pad > 0 then error("invalid base64", 2) end
	if not body:match("^[A-Za-z0-9+/]*$") then error("invalid base64", 2) end
	local out = ffi.new("unsigned char[?]", math.floor(n / 4) * 3)
	if native then
		local out_len = ffi.new("uint64_t[1]")
		if native.base64_decode(s, n, ffi.cast("char *", out),
				math.floor(n / 4) * 3, out_len) ~= 0 then
			error("invalid base64", 2)
		end
		return ffi.string(out, tonumber(out_len[0]))
	end
	local buf = copy_buf(s)
	local size = C.codebot_worker2_EVP_DecodeBlock(out, buf, n)
	if size < 0 or size < pad then error("invalid base64", 2) end
	return ffi.string(out, size - pad)
end
local function compress_fixed(s)
	if type(s) ~= "string" or #s > MAX_ADAPTER then error("compress expects a bounded string", 2) end
	local n = #s
	local cap
	if native then
		cap = tonumber(native.compress_bound(n))
	else
		cap = tonumber(C.codebot_worker2_compressBound(n))
	end
	if not cap or cap < 1 or cap > 2 * MAX_ADAPTER then error("compression failed", 2) end
	local out = ffi.new("unsigned char[?]", cap)
	if native then
		local out_len = ffi.new("uint64_t[1]")
		local rc = native.compress(s, n, ffi.cast("char *", out), cap, out_len)
		if rc ~= 0 then error("compression failed: " .. tostring(rc), 2) end
		return ffi.string(out, tonumber(out_len[0]))
	end
	local buf = copy_buf(s)
	local outlen = ffi.new("unsigned long[1]", cap)
	local rc = C.codebot_worker2_compress2(out, outlen, buf, n, 6)
	if rc ~= 0 then error("compression failed: " .. tostring(rc), 2) end
	return ffi.string(out, tonumber(outlen[0]))
end
local function decompress_fixed(s)
	if type(s) ~= "string" or #s > MAX_ADAPTER then error("decompress expects a bounded string", 2) end
	local n = #s
	local cap = MAX_JSON + 1
	local out = ffi.new("unsigned char[?]", cap)
	if native then
		local out_len = ffi.new("uint64_t[1]")
		local rc = native.uncompress(s, n, ffi.cast("char *", out), cap, out_len)
		if rc == 1 then error("decompressed data is too long", 2) end
		if rc ~= 0 then error("decompression failed: " .. tostring(rc), 2) end
		local size = tonumber(out_len[0])
		if size > MAX_JSON then error("decompressed data is too long", 2) end
		return ffi.string(out, size)
	end
	local buf = copy_buf(s)
	local outlen = ffi.new("unsigned long[1]", cap)
	local rc = C.codebot_worker2_uncompress(out, outlen, buf, n)
	if rc ~= 0 then error("decompression failed: " .. tostring(rc), 2) end
	local size = tonumber(outlen[0])
	if size > MAX_JSON then error("decompressed data is too long", 2) end
	return ffi.string(out, size)
end
local ts_buf = not native and ffi.new("struct codebot_worker_timespec2[1]") or nil
local function clock_us()
	if native then return tonumber(native.monotonic_us()) end
	if C.codebot_worker2_clock_gettime(1, ts_buf) ~= 0 then return os_clock() * 1000000 end
	return tonumber(ts_buf[0].tv_sec) * 1000000 + math.floor(tonumber(ts_buf[0].tv_nsec) / 1000)
end
local clock_seconds = function() return clock_us() / 1000000 end
local wall_seconds = function() return os_time() end
local adapters = {
	encode_base64 = encode_base64, decode_base64 = decode_base64,
	compress = compress_fixed, decompress = decompress_fixed, sha1 = sha1,
}

local function safe_env(extra)
	local env = {
		assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
		select = select, tonumber = tonumber, tostring = tostring, type = type,
		pcall = pcall, xpcall = xpcall, rawget = rawget, rawset = rawset,
		rawequal = rawequal, setmetatable = setmetatable, getmetatable = getmetatable,
		unpack = unpack, math = math, string = string, table = table,
	}
	if extra then for k, v in pairs(extra) do env[k] = v end end
	return env
end
local function load_fixed(name, env)
	local chunk = assert(loadfile(root .. "/src/" .. name))
	if env then setfenv(chunk, env) end
	local ok, value = pcall(chunk)
	if not ok then error(name .. ": " .. tostring(value), 0) end
	return value
end
local decoder = load_fixed("worker_json.lua", safe_env())
local NULL_SENTINEL = {}
local function parse_json_limit(text, limit, null_sentinel)
	if type(text) ~= "string" or #text > limit then return nil, "invalid JSON text" end
	local value, err = decoder.decode(text, null_sentinel or NULL_SENTINEL, limit)
	if err then return nil, err end
	return value, nil
end
local function parse_json(text, null_sentinel)
	return parse_json_limit(text, MAX_JSON, null_sentinel)
end
local function parse_frame_json(text)
	return parse_json_limit(text, MAX_FRAME - 4, NULL_SENTINEL)
end
local json = load_fixed("json.lua", safe_env())
local blocks = load_fixed("blocks.lua", safe_env())
local program = load_fixed("program.lua", safe_env())(blocks)
program.json = { encode = function(v) return json.encode(v) end, decode = parse_json }
local short = load_fixed("short.lua", safe_env())(blocks, program)
local share_mod = load_fixed("share.lua", safe_env({core = adapters}))(program)
local httpd = load_fixed("httpd.lua", safe_env())
local mcp = load_fixed("mcp.lua", safe_env())(json, parse_json, decode_base64)
local rules = load_fixed("worker_rules.lua", safe_env())
local view = load_fixed("worker_view.lua", safe_env())(short)
local helper_service = load_fixed("helper_service.lua", safe_env())
local worker_state = load_fixed("worker_state.lua", safe_env())

local files = {}
local pos, blob_len, file_count = 1, #web_blob, 0
local function next_field(max_len, what)
	if pos + 3 > blob_len then error("worker: bad web " .. what, 0) end
	local a, b, c, d = web_blob:byte(pos, pos + 3)
	local len = a * 16777216 + b * 65536 + c * 256 + d
	pos = pos + 4
	if len > max_len or pos + len - 1 > blob_len then error("worker: bad web " .. what, 0) end
	local value = web_blob:sub(pos, pos + len - 1)
	pos = pos + len
	return value
end
while pos <= blob_len do
	local path = next_field(4096, "path")
	if path == "" then error("worker: bad web path", 0) end
	local kind = next_field(256, "type")
	if kind == "" then kind = "application/octet-stream" end
	local data = next_field(MAX_ADAPTER * 2, "data")
	file_count = file_count + 1
	if file_count > 4096 then error("worker: too many web files", 0) end
	files[path] = {kind = kind, data = data}
end
if pos ~= blob_len + 1 then error("worker: bad web files", 0) end

local out_buf, out_pos, out_closed = "", 1, false
local EAGAIN, EINTR = 11, 4
local function flush_out()
	if out_closed then return false end
	if native then
		local written = ffi.new("uint64_t[1]")
		while out_pos <= #out_buf do
			local remaining = #out_buf - out_pos + 1
			local ptr = ffi.cast("const char *", out_buf) + (out_pos - 1)
			local rc = native.channel_write(out_fd, ptr, remaining, written)
			if rc ~= 0 then out_closed = true; return false end
			local n = tonumber(written[0])
			if n and n > 0 then
				out_pos = out_pos + n
			else
				if out_pos > 1 then out_buf = out_buf:sub(out_pos); out_pos = 1 end
				return true
			end
		end
		out_buf, out_pos = "", 1
		return true
	end
	while out_pos <= #out_buf do
		local remaining = #out_buf - out_pos + 1
		local ptr = ffi.cast("const char *", out_buf) + (out_pos - 1)
		local n = tonumber(C.codebot_worker2_write(out_fd, ptr, remaining))
		if n and n > 0 then out_pos = out_pos + n
		elseif n == 0 then out_closed = true; return false
		else
			local err = ffi.errno()
			if err == EAGAIN or err == EINTR then
				if out_pos > 1 then out_buf = out_buf:sub(out_pos); out_pos = 1 end
				return true
			end
			out_closed = true; return false
		end
	end
	out_buf, out_pos = "", 1
	return true
end
local function queue_frame(frame)
	if out_closed then return false end
	local ok, body = pcall(json.encode, frame)
	if not ok or type(body) ~= "string" or #body + 4 > MAX_FRAME then return false end
	local n = #body
	local bytes = string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256,
		math.floor(n / 256) % 256, n % 256) .. body
	if (#out_buf - out_pos + 1) + #bytes > MAX_OUT then return false end
	out_buf = out_buf .. bytes
	return flush_out()
end

local socket_chunk = assert(loadfile(root .. "/src/socket.lua"))
setfenv(socket_chunk, safe_env())
local socket_factory = socket_chunk()
local std_sys = {
	pcall = pcall, type = type, tostring = tostring, tonumber = tonumber,
	clock = clock_seconds, time = wall_seconds, remove_hook = function() end,
}
local sock

local pending, pending_count, next_cmd, stop = {}, 0, 0, false
local current_session = nil
local paused_reply = '{"ok":false,"error":"paused","message":"The game does not answer."}'
local busy_reply = '{"ok":false,"error":"busy","message":"Too many pending actions."}'
local internal_error = '{"ok":false,"message":"internal error"}'
local internal_http = "HTTP/1.1 500 Internal Server Error\r\nContent-Type: application/json\r\nContent-Length: 38\r\nConnection: close\r\n\r\n{\"ok\":false,\"message\":\"internal error\"}"

local function reply(entry, response)
	if entry.replied then return end
	if response == nil then
		sock.reply(entry.conn_id, nil)
		return
	end
	entry.replied = true
	if response == false then sock.reply(entry.conn_id, false); return end
	if type(response) ~= "string" then response = internal_http end
	sock.reply(entry.conn_id, response)
end
local function resume_entry(entry, value)
	local ok, result = coroutine.resume(entry.co, value)
	if not ok then
		if stderr then pcall(function() stderr:write("codebot worker: " .. tostring(result) .. "\n") end) end
		reply(entry, internal_http)
		return
	end
	if coroutine.status(entry.co) == "dead" then reply(entry, result); return end
	if type(result) ~= "table" or type(result.session) ~= "string" or type(result.text) ~= "string"
			or type(result.tick_at) ~= "number" then
		reply(entry, internal_http)
		return
	end
	if pending_count >= 16 then
		local ok2, second = coroutine.resume(entry.co, busy_reply)
		if ok2 and coroutine.status(entry.co) == "dead" then reply(entry, second)
		else reply(entry, internal_http) end
		return
	end
	next_cmd = next_cmd + 1
	local id = next_cmd
	entry.id = id
	entry.deadline = clock_us() + 2000000
	pending[id] = entry
	pending_count = pending_count + 1
	local frame = {type = "command", id = id, session = result.session, tick_at = result.tick_at, text = result.text}
	if not queue_frame(frame) then
		pending[id] = nil; pending_count = pending_count - 1
		local ok2, second = coroutine.resume(entry.co, paused_reply)
		if ok2 and coroutine.status(entry.co) == "dead" then reply(entry, second)
		else reply(entry, internal_http) end
	end
end
local worker = worker_state.new({
	json = json, parse_json = parse_json, httpd = httpd, mcp = mcp, short = short,
	share = share_mod, program = program, worker_rules = rules, worker_view = view,
	helper_service = helper_service, files = files,
	forward = function(request) return coroutine.yield(request) end,
	sha1 = sha1, now = clock_us, wall = wall_seconds,
	note_used = function(digest)
		if type(digest) ~= "string" then return false end
		return queue_frame({type = "used", digest = digest})
	end,
})
local function finish_deferred(entry, response_text)
	local deferred_id = entry.deferred_id
	if deferred_id == nil then return end
	entry.deferred_id = nil
	if type(response_text) == "string" then
		worker.deferred_result(deferred_id, response_text)
	else
		worker.deferred_unknown(deferred_id)
	end
end
local function settle_pending(id, normal_reply, deferred_reply)
	local entry = pending[id]
	if not entry then return false end
	pending[id] = nil
	pending_count = pending_count - 1
	if entry.is_deferred then
		finish_deferred(entry, deferred_reply)
	else
		resume_entry(entry, normal_reply)
	end
	return true
end
local function start_request(conn_id, raw)
	local co = coroutine.create(worker.answer_http)
	resume_entry({co = co, conn_id = conn_id}, raw)
end
local function service_socket()
	for _ = 1, 8 do
		local requests = sock.step()
		if type(requests) ~= "table" or #requests == 0 then break end
		for i = 1, #requests do
			local req = requests[i]
			if type(req) == "table" and type(req.id) == "number" and type(req.bytes) == "string" then
				start_request(req.id, req.bytes)
			elseif type(req) == "table" and type(req.id) == "number" then
				sock.reply(req.id, false)
			end
		end
	end
end

local function fail_all_pending(text)
	local ids = {}
	for id in pairs(pending) do ids[#ids + 1] = id end
	for i = 1, #ids do settle_pending(ids[i], text, nil) end
end
local in_buf, in_closed = "", false
local read_buf = ffi.new("uint8_t[65536]")
local function read_pipe()
	if in_closed then return end
	if native then
		local got = ffi.new("uint64_t[1]")
		while #in_buf < MAX_FRAME do
			local rc = native.channel_read(in_fd, read_buf, 65536, got)
			if rc == 1 then
				local n = tonumber(got[0])
				if not n or n <= 0 then break end
				in_buf = in_buf .. ffi.string(read_buf, n)
				if #in_buf > MAX_FRAME + 65536 then error("worker input overflow", 0) end
			elseif rc == 2 then
				in_closed = true; break
			elseif rc == 0 then
				break
			else
				in_closed = true; break
			end
		end
		return
	end
	while #in_buf < MAX_FRAME do
		local n = tonumber(C.codebot_worker2_read(in_fd, read_buf, 65536))
		if n and n > 0 then
			in_buf = in_buf .. ffi.string(read_buf, n)
			if #in_buf > MAX_FRAME + 65536 then error("worker input overflow", 0) end
		elseif n == 0 then
			in_closed = true; break
		else
			local err = ffi.errno()
			if err == EAGAIN or err == EINTR then break end
			in_closed = true; break
		end
	end
end
local function deliver_result(frame)
	if type(frame.session) == "string" and frame.session ~= current_session then return end
	local text = type(frame.text) == "string" and frame.text or nil
	settle_pending(frame.id, text or internal_error, text)
end
local function handle_frame(frame)
	if frame.type == "init" then
		fail_all_pending(paused_reply)
		local ok, accepted = pcall(worker.init, frame)
		if ok and accepted == true then current_session = frame.session end
	elseif frame.type == "snapshot" then
		local ok, accepted, why = pcall(worker.snapshot, frame.snapshot)
		if not ok then
			local snap = frame.snapshot
			if type(snap) ~= "table" or type(snap.session) ~= "string" or snap.session == current_session then
				pcall(worker.invalidate, snap)
			end
		elseif accepted ~= true and why ~= "revision" and why ~= "session" and why ~= "world" then
			pcall(worker.invalidate, frame.snapshot)
		end
	elseif frame.type == "tick" then
		pcall(worker.tick, frame)
	elseif frame.type == "result" then
		deliver_result(frame)
	elseif frame.type == "close" then
		local ok, closed = pcall(worker.close, frame)
		if ok and closed == true then
			fail_all_pending(paused_reply)
			current_session = nil
			stop = true
		end
	end
end
local function process_frames()
	while #in_buf >= 4 do
		local b1, b2, b3, b4 = in_buf:byte(1, 4)
		local n = b1 * 16777216 + b2 * 65536 + b3 * 256 + b4
		if n > MAX_FRAME - 4 then error("worker input frame too large", 0) end
		if #in_buf < 4 + n then break end
		local body = in_buf:sub(5, 4 + n)
		in_buf = in_buf:sub(5 + n)
		local ok, frame = pcall(parse_frame_json, body)
		if ok and type(frame) == "table" then handle_frame(frame) end
	end
end
local ctrl_buf, ctrl_closed = "", false
local function read_ctrl_pipe()
	if ctrl_closed then return end
	if native then
		local got = ffi.new("uint64_t[1]")
		while #ctrl_buf < MAX_FRAME do
			local rc = native.channel_read(ctrl_fd, read_buf, 65536, got)
			if rc == 1 then
				local n = tonumber(got[0])
				if not n or n <= 0 then break end
				ctrl_buf = ctrl_buf .. ffi.string(read_buf, n)
				if #ctrl_buf > MAX_FRAME + 65536 then error("worker control overflow", 0) end
			elseif rc == 2 then
				ctrl_closed = true; break
			elseif rc == 0 then
				break
			else
				ctrl_closed = true; break
			end
		end
		return
	end
	while #ctrl_buf < MAX_FRAME do
		local n = tonumber(C.codebot_worker2_read(ctrl_fd, read_buf, 65536))
		if n and n > 0 then
			ctrl_buf = ctrl_buf .. ffi.string(read_buf, n)
			if #ctrl_buf > MAX_FRAME + 65536 then error("worker control overflow", 0) end
		elseif n == 0 then
			ctrl_closed = true; break
		else
			local err = ffi.errno()
			if err == EAGAIN or err == EINTR then break end
			ctrl_closed = true; break
		end
	end
end
local function process_ctrl_frames()
	while #ctrl_buf >= 4 do
		local b1, b2, b3, b4 = ctrl_buf:byte(1, 4)
		local n = b1 * 16777216 + b2 * 65536 + b3 * 256 + b4
		if n > MAX_FRAME - 4 then error("worker control frame too large", 0) end
		if #ctrl_buf < 4 + n then break end
		local body = ctrl_buf:sub(5, 4 + n)
		ctrl_buf = ctrl_buf:sub(5 + n)
		local ok, frame = pcall(parse_frame_json, body)
		if ok and type(frame) == "table" and frame.type == "snapshot" then handle_frame(frame) end
	end
end
local function dispatch_deferred()
	if pending_count >= 16 then return end
	for _ = 1, 4 do
		if pending_count >= 16 then break end
		local job = worker.next_deferred()
		if not job then break end
		next_cmd = next_cmd + 1
		local id = next_cmd
		local entry = {is_deferred = true, deferred_id = job.id, deadline = clock_us() + 2000000}
		pending[id] = entry
		pending_count = pending_count + 1
		local frame = {type = "command", id = id, session = job.session, tick_at = job.tick_at, text = job.request}
		if not queue_frame(frame) then settle_pending(id, nil, nil) end
	end
end
local function expire_pending()
	local now, expired = clock_us(), {}
	for id, entry in pairs(pending) do
		if now >= entry.deadline then expired[#expired + 1] = id end
	end
	for i = 1, #expired do settle_pending(expired[i], paused_reply, nil) end
end
local poll_buf = not native and ffi.new("struct codebot_worker_pollfd2[2]") or nil
local function run_loop()
	while not stop do
		read_ctrl_pipe()
		read_pipe()
		if in_closed then break end
		process_frames()
		if stop then break end
		process_ctrl_frames()
		if stop then break end
		expire_pending()
		dispatch_deferred()
		service_socket()
		expire_pending()
		flush_out()
		if stop then break end
		if native then
			native.wait(in_fd, ctrl_fd, pending_count > 0 and 5 or 10)
		else
			poll_buf[0].fd = in_fd; poll_buf[0].events = 1; poll_buf[0].revents = 0
			poll_buf[1].fd = ctrl_fd; poll_buf[1].events = 1; poll_buf[1].revents = 0
			C.codebot_worker2_poll(poll_buf, 2, pending_count > 0 and 5 or 10)
		end
	end
end
local anchor = nil
local function entry(_)
	local ok, err = xpcall(run_loop, traceback)
	pcall(sock.close)
	if anchor ~= nil then
		pcall(ffi.gc, anchor, nil)
		anchor = nil
	end
	if not ok then
		pcall(function()
			queue_frame({type = "error", session = current_session, message = tostring(err)})
			flush_out()
		end)
	end
	return nil
end
local started_sock, sock_reason = socket_factory(ffi, port, std_sys, share ~= "off")
if not started_sock then error("worker listener: " .. tostring(sock_reason), 0) end
sock = started_sock
anchor = ffi.gc(ffi.new("uint8_t[1]"), function() pcall(sock.close) end)
io = nil; os = nil; debug = nil; package = nil; require = nil
loadfile = nil; dofile = nil; load = nil; loadstring = nil
getfenv = nil; setfenv = nil; module = nil; newproxy = nil; collectgarbage = nil
if _G ~= nil then _G.ffi = nil end
if native then
	return entry
end
local callback = ffi.cast("void *(*)(void *)", entry)
_G.__codebot_worker_callback = callback
local words = ffi.new("uintptr_t[1]")
words[0] = ffi.cast("uintptr_t", callback)
local bytes = ffi.cast("uint8_t *", words)
local lo, hi = 0, 0
for i = 0, 3 do lo = lo + bytes[i] * (2 ^ (8 * i)) end
for i = 4, 7 do hi = hi + bytes[i] * (2 ^ (8 * (i - 4))) end
return tostring(lo), tostring(hi)
