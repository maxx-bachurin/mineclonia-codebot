-- SPDX-License-Identifier: GPL-3.0-or-later
-- Trusted adapter loaded only by init.lua: starts the in-game worker state and thread.
-- It receives FFI from the insecure environment and exposes only framed pipe methods.
local function create_desktop(ffi, C, root, port, share, web_blob,
		remove_hook, pcall, type, tostring, tonumber, sub)
	local in_ch, out_ch, ctrl_ch, L = nil, nil, nil, nil
	local function destroy_channels()
		if in_ch ~= nil then pcall(C.channel_destroy, in_ch); in_ch = nil end
		if out_ch ~= nil then pcall(C.channel_destroy, out_ch); out_ch = nil end
		if ctrl_ch ~= nil then pcall(C.channel_destroy, ctrl_ch); ctrl_ch = nil end
	end
	local function fail_before_thread(reason)
		if L ~= nil then pcall(C.lua_close, L); L = nil end
		destroy_channels()
		return nil, reason
	end
	local function make_channel(what)
		local box = ffi.new("uint32_t[1]")
		local rc = C.channel_create(65536, box)
		if rc ~= 0 then return nil, "cannot create worker " .. what .. " channel" end
		return tonumber(box[0])
	end
	local id, why = make_channel("input")
	if id == nil then return fail_before_thread(why) end
	in_ch = id
	id, why = make_channel("output")
	if id == nil then return fail_before_thread(why) end
	out_ch = id
	id, why = make_channel("control")
	if id == nil then return fail_before_thread(why) end
	ctrl_ch = id
	L = C.lua_newstate()
	if L == nil then return fail_before_thread("cannot create worker Lua state") end
	local function stack_string_at(idx)
		local len = ffi.new("uint64_t[1]")
		local ptr = C.lua_tolstring(L, idx, len)
		if ptr == nil then return nil end
		return ffi.string(ptr, tonumber(len[0]))
	end
	local function stack_string()
		local text = stack_string_at(-1)
		if text == nil then return "(no message)" end
		return text
	end
	local ok_open, open_err = pcall(C.lua_openlibs, L)
	if not ok_open then return fail_before_thread("cannot open worker Lua libraries: " .. tostring(open_err)) end
	local loader = C.lua_loadfile(L, root .. "/src/worker_main.lua")
	if loader ~= 0 then return fail_before_thread("cannot load worker_main.lua: " .. stack_string()) end
	if C.lua_checkstack(L, 16) == 0 then
		return fail_before_thread("worker Lua stack is full")
	end
	local function push(value)
		local text = tostring(value)
		C.lua_pushlstring(L, text, #text)
	end
	push(root); push(port); push(share); push(in_ch); push(out_ch); push(ctrl_ch); push(web_blob)
	local rc = C.lua_pcall(L, 7, 1, 0)
	if rc ~= 0 then return fail_before_thread("worker setup failed: " .. stack_string()) end
	if C.lua_store_function(L) ~= 0 then
		return fail_before_thread("worker returned no callable entry")
	end
	local tid_box = ffi.new("uint64_t[1]")
	local ok_start, started = pcall(C.thread_start, L, tid_box)
	if not ok_start or started ~= 0 then
		return fail_before_thread("cannot start worker thread: " .. tostring(ok_start and started or started))
	end
	local thread_id = tonumber(tid_box[0])
	if thread_id == nil or thread_id <= 0 then return fail_before_thread("cannot start worker thread") end

	local state = "running"
	local anchor = nil
	local close_attempted = false
	local writers_closed = false
	local broken = false
	local out_buf, out_pos = "", 1
	local read_buf = ffi.new("uint8_t[65536]")
	local function flush()
		if broken then return false end
		local written = ffi.new("uint64_t[1]")
		while out_pos <= #out_buf do
			local remaining = #out_buf - out_pos + 1
			local ptr = ffi.cast("const char *", out_buf) + (out_pos - 1)
			local wr = C.channel_write(in_ch, ptr, remaining, written)
			if wr ~= 0 then broken = true; return false end
			local n = tonumber(written[0])
			if n and n > 0 then
				out_pos = out_pos + n
			else
				if out_pos > 1 then out_buf = sub(out_buf, out_pos); out_pos = 1 end
				return true
			end
		end
		out_buf, out_pos = "", 1
		return true
	end
	local function send(bytes)
		remove_hook()
		if state ~= "running" or broken or type(bytes) ~= "string" then return false end
		if #bytes > 1048576 then return false end
		if (#out_buf - out_pos + 1) + #bytes > 4194304 then return false end
		out_buf = out_buf .. bytes
		return flush()
	end
	local function send_now(bytes)
		remove_hook()
		if state ~= "running" or broken or type(bytes) ~= "string" or #bytes > 65536 then return false end
		local written = ffi.new("uint64_t[1]")
		local offset = 0
		while offset < #bytes do
			local ptr = ffi.cast("const char *", bytes) + offset
			local wr = C.channel_write(ctrl_ch, ptr, #bytes - offset, written)
			if wr ~= 0 then broken = true; return false end
			local n = tonumber(written[0])
			if not n or n <= 0 then return false end
			offset = offset + n
		end
		return true
	end
	local function is_broken()
		remove_hook()
		return broken
	end
	local function step()
		remove_hook()
		if state == "closed" or state == "stopping" then return nil end
		flush()
		if broken then return nil end
		local all = ""
		local got = ffi.new("uint64_t[1]")
		while #all < 2097152 do
			local rd = C.channel_read(out_ch, read_buf, 65536, got)
			if rd == 1 then
				local n = tonumber(got[0])
				if not n or n <= 0 then break end
				all = all .. ffi.string(read_buf, n)
			elseif rd == 2 or rd == 0 then
				break
			else
				broken = true; return nil
			end
		end
		if all == "" then return nil end
		return all
	end
	local function cleanup_after_join()
		state = "closed"
		broken = true
		if L ~= nil then pcall(C.lua_close, L); L = nil end
		destroy_channels()
		return true
	end
	local function finish_join()
		if anchor ~= nil then
			pcall(ffi.gc, anchor, nil)
			anchor = nil
		end
		return cleanup_after_join()
	end
	local function stop_writers()
		if writers_closed then return end
		writers_closed = true
		if in_ch ~= nil then pcall(C.channel_close_write, in_ch) end
		if ctrl_ch ~= nil then pcall(C.channel_close_write, ctrl_ch) end
	end
	local function timed_join()
		if state == "closed" then return true end
		if close_attempted then return false end
		close_attempted = true
		state = "stopping"
		stop_writers()
		local joined = C.thread_join(thread_id, 2000)
		if joined ~= 0 then return false end
		return cleanup_after_join()
	end
	local function stop()
		remove_hook()
		if state == "closed" then return true end
		if state == "running" then
			state = "stopping"
			stop_writers()
		end
		return false
	end
	local function reap()
		remove_hook()
		if state == "closed" then return true end
		if state ~= "stopping" or close_attempted then return false end
		local joined = C.thread_join(thread_id, 0)
		if joined ~= 0 then return false end
		return finish_join()
	end
	local function close()
		remove_hook()
		if state == "closed" then return true end
		if state == "running" then stop() end
		local ok = timed_join()
		if ok and anchor ~= nil then
			pcall(ffi.gc, anchor, nil)
			anchor = nil
		end
		return ok
	end
	local function addresses() remove_hook(); return nil, nil end
	anchor = ffi.gc(ffi.new("uint8_t[1]"), function()
		if state == "closed" then return end
		pcall(remove_hook)
		pcall(timed_join)
	end)
	return {send = send, send_now = send_now, step = step, is_broken = is_broken,
		close = close, stop = stop, reap = reap, addresses = addresses}
end

return function(ffi, sys, root, port, share, web_blob, bind_native)
	local remove_hook = sys.remove_hook
	remove_hook()
	local pcall, type, tostring, tonumber = sys.pcall, sys.type, sys.tostring, sys.tonumber
	local sub = sys.sub
	if ffi == nil then return nil, "LuaJIT FFI is not available" end
	if type(root) ~= "string" or root == "" or #root > 4096 then return nil, "bad worker root" end
	if type(port) ~= "number" or port % 1 ~= 0 or port < 1 or port > 65535 then return nil, "bad worker port" end
	if type(share) ~= "string" then share = "off" end
	if type(web_blob) ~= "string" or #web_blob > 16777216 then return nil, "bad worker web files" end

	local native, native_error = bind_native(ffi, pcall, sys.gsub, tostring)
	if native_error then return nil, native_error end
	if native then
		return create_desktop(ffi, native, root, port, share, web_blob,
			remove_hook, pcall, type, tostring, tonumber, sub)
	end
	if ffi.os ~= "Linux" or ffi.arch ~= "x64" then
		return nil, "worker needs Linux x86-64 or a supported patched desktop client"
	end
	local ok_decl, decl_err = pcall(ffi.cdef, [[
		struct codebot_worker_pollfd { int fd; short events; short revents; };
		struct codebot_worker_timespec { long tv_sec; long tv_nsec; };
		typedef unsigned long codebot_worker_pthread_t;
		void *codebot_worker_luaL_newstate(void) __asm__("luaL_newstate");
		void codebot_worker_luaL_openlibs(void *L) __asm__("luaL_openlibs");
		int codebot_worker_luaL_loadfile(void *L, const char *name) __asm__("luaL_loadfile");
		int codebot_worker_lua_checkstack(void *L, int extra) __asm__("lua_checkstack");
		const char *codebot_worker_lua_pushlstring(void *L, const char *s, unsigned long n) __asm__("lua_pushlstring");
		int codebot_worker_lua_pcall(void *L, int nargs, int nresults, int errfunc) __asm__("lua_pcall");
		const char *codebot_worker_lua_tolstring(void *L, int idx, unsigned long *len) __asm__("lua_tolstring");
		void codebot_worker_lua_close(void *L) __asm__("lua_close");
		const char *codebot_worker_gnu_get_libc_version(void) __asm__("gnu_get_libc_version");
		int codebot_worker_pipe2(int fds[2], int flags) __asm__("pipe2");
		int codebot_worker_pthread_create(codebot_worker_pthread_t *thread, const void *attr, void *(*fn)(void *), void *arg) __asm__("pthread_create");
		int codebot_worker_pthread_tryjoin_np(codebot_worker_pthread_t thread, void **ret) __asm__("pthread_tryjoin_np");
		int codebot_worker_pthread_timedjoin_np(codebot_worker_pthread_t thread, void **ret, const struct codebot_worker_timespec *abs) __asm__("pthread_timedjoin_np");
		long codebot_worker_read(int fd, void *buf, unsigned long count) __asm__("read");
		long codebot_worker_write(int fd, const void *buf, unsigned long count) __asm__("write");
		int codebot_worker_close(int fd) __asm__("close");
		int codebot_worker_clock_gettime(int clk, struct codebot_worker_timespec *tp) __asm__("clock_gettime");
		int codebot_worker_poll(struct codebot_worker_pollfd *fds, unsigned long nfds, int timeout) __asm__("poll");
		unsigned char *codebot_worker_SHA1(const unsigned char *d, unsigned long n, unsigned char *md) __asm__("SHA1");
		unsigned long codebot_worker_compressBound(unsigned long n) __asm__("compressBound");
		int codebot_worker_compress2(unsigned char *dest, unsigned long *destLen, const unsigned char *source, unsigned long sourceLen, int level) __asm__("compress2");
		int codebot_worker_uncompress(unsigned char *dest, unsigned long *destLen, const unsigned char *source, unsigned long sourceLen) __asm__("uncompress");
		int codebot_worker_EVP_EncodeBlock(unsigned char *t, const unsigned char *f, int n) __asm__("EVP_EncodeBlock");
		int codebot_worker_EVP_DecodeBlock(unsigned char *t, const unsigned char *f, int n) __asm__("EVP_DecodeBlock");
	]])
	if not ok_decl then return nil, "worker ABI declarations failed: " .. tostring(decl_err) end
	local C = ffi.C
	-- Probe every required symbol without calling it before creating any resource.
	local checks = {
		{"luaL_newstate", function() return C.codebot_worker_luaL_newstate end},
		{"luaL_openlibs", function() return C.codebot_worker_luaL_openlibs end},
		{"luaL_loadfile", function() return C.codebot_worker_luaL_loadfile end},
		{"lua_checkstack", function() return C.codebot_worker_lua_checkstack end},
		{"lua_pushlstring", function() return C.codebot_worker_lua_pushlstring end},
		{"lua_pcall", function() return C.codebot_worker_lua_pcall end},
		{"lua_tolstring", function() return C.codebot_worker_lua_tolstring end},
		{"lua_close", function() return C.codebot_worker_lua_close end},
		{"gnu_get_libc_version", function() return C.codebot_worker_gnu_get_libc_version end},
		{"pipe2", function() return C.codebot_worker_pipe2 end},
		{"pthread_create", function() return C.codebot_worker_pthread_create end},
		{"pthread_tryjoin_np", function() return C.codebot_worker_pthread_tryjoin_np end},
		{"pthread_timedjoin_np", function() return C.codebot_worker_pthread_timedjoin_np end},
		{"read", function() return C.codebot_worker_read end},
		{"write", function() return C.codebot_worker_write end},
		{"close", function() return C.codebot_worker_close end},
		{"clock_gettime", function() return C.codebot_worker_clock_gettime end},
		{"poll", function() return C.codebot_worker_poll end},
		{"SHA1", function() return C.codebot_worker_SHA1 end},
		{"compressBound", function() return C.codebot_worker_compressBound end},
		{"compress2", function() return C.codebot_worker_compress2 end},
		{"uncompress", function() return C.codebot_worker_uncompress end},
		{"EVP_EncodeBlock", function() return C.codebot_worker_EVP_EncodeBlock end},
		{"EVP_DecodeBlock", function() return C.codebot_worker_EVP_DecodeBlock end},
	}
	local i = 1
	while i <= #checks do
		local entry = checks[i]
		local ok, symbol = pcall(entry[2])
		if not ok or symbol == nil then return nil, "worker symbol unavailable: " .. entry[1] end
		i = i + 1
	end

	local in_pipe, out_pipe, ctrl_pipe = ffi.new("int[2]"), ffi.new("int[2]"), ffi.new("int[2]")
	local function close_fd(fd) if fd ~= nil then pcall(C.codebot_worker_close, fd) end end
	if C.codebot_worker_pipe2(in_pipe, 0x80800) ~= 0 then return nil, "cannot create worker input pipe" end
	if C.codebot_worker_pipe2(out_pipe, 0x80800) ~= 0 then
		close_fd(in_pipe[0]); close_fd(in_pipe[1])
		return nil, "cannot create worker output pipe"
	end
	if C.codebot_worker_pipe2(ctrl_pipe, 0x80800) ~= 0 then
		close_fd(in_pipe[0]); close_fd(in_pipe[1]); close_fd(out_pipe[0]); close_fd(out_pipe[1])
		return nil, "cannot create worker control pipe"
	end
	local in_read, in_write = tonumber(in_pipe[0]), tonumber(in_pipe[1])
	local out_read, out_write = tonumber(out_pipe[0]), tonumber(out_pipe[1])
	local ctrl_read, ctrl_write = tonumber(ctrl_pipe[0]), tonumber(ctrl_pipe[1])
	local L = C.codebot_worker_luaL_newstate()
	if L == nil then
		close_fd(in_read); close_fd(in_write); close_fd(out_read); close_fd(out_write)
		close_fd(ctrl_read); close_fd(ctrl_write)
		return nil, "cannot create worker Lua state"
	end
	local function fail_before_thread(reason)
		if L ~= nil then pcall(C.codebot_worker_lua_close, L); L = nil end
		close_fd(in_read); close_fd(in_write); close_fd(out_read); close_fd(out_write)
		close_fd(ctrl_read); close_fd(ctrl_write)
		in_read, in_write, out_read, out_write, ctrl_read, ctrl_write = nil, nil, nil, nil, nil, nil
		return nil, reason
	end
	local function stack_string_at(idx)
		local len = ffi.new("unsigned long[1]")
		local ptr = C.codebot_worker_lua_tolstring(L, idx, len)
		if ptr == nil then return nil end
		return ffi.string(ptr, tonumber(len[0]))
	end
	local function stack_string()
		local text = stack_string_at(-1)
		if text == nil then return "(no message)" end
		return text
	end
	local ok_open, open_err = pcall(C.codebot_worker_luaL_openlibs, L)
	if not ok_open then return fail_before_thread("cannot open worker Lua libraries: " .. tostring(open_err)) end
	local loader = C.codebot_worker_luaL_loadfile(L, root .. "/src/worker_main.lua")
	if loader ~= 0 then return fail_before_thread("cannot load worker_main.lua: " .. stack_string()) end
	if C.codebot_worker_lua_checkstack(L, 16) == 0 then return fail_before_thread("worker Lua stack is full") end
	local function push(value)
		local text = tostring(value)
		C.codebot_worker_lua_pushlstring(L, text, #text)
	end
	push(root); push(port); push(share); push(in_read); push(out_write); push(ctrl_read); push(web_blob)
	local rc = C.codebot_worker_lua_pcall(L, 7, 2, 0)
	if rc ~= 0 then return fail_before_thread("worker setup failed: " .. stack_string()) end
	local lo_text, hi_text = stack_string_at(-2), stack_string_at(-1)
	local lo, hi = tonumber(lo_text or ""), tonumber(hi_text or "")
	if lo == nil or hi == nil or lo % 1 ~= 0 or hi % 1 ~= 0
			or lo < 0 or hi < 0 or lo > 4294967295 or hi > 4294967295
			or (lo == 0 and hi == 0) then
		return fail_before_thread("worker returned no callable entry")
	end
	local words = ffi.new("uint32_t[2]")
	words[0] = lo; words[1] = hi
	local fn = ffi.cast("void *(*)(void *)", ffi.cast("uintptr_t", ffi.cast("uint64_t *", words)[0]))
	local thread = ffi.new("codebot_worker_pthread_t[1]")
	local started = C.codebot_worker_pthread_create(thread, nil, fn, nil)
	if started ~= 0 then return fail_before_thread("cannot start worker thread: " .. tostring(started)) end

	-- The thread shares this process's descriptor table: its pipe ends stay open until join.
	local state = "running"
	local anchor = nil
	local close_attempted = false
	local broken = false
	local out_buf, out_pos = "", 1
	local read_buf = ffi.new("uint8_t[65536]")
	local EAGAIN, EINTR = 11, 4
	local function flush()
		if broken then return false end
		while out_pos <= #out_buf do
			local remaining = #out_buf - out_pos + 1
			local ptr = ffi.cast("const char *", out_buf) + (out_pos - 1)
			local n = tonumber(C.codebot_worker_write(in_write, ptr, remaining))
			if n and n > 0 then
				out_pos = out_pos + n
			elseif n == 0 then
				broken = true; return false
			else
				local err = ffi.errno()
				if err == EAGAIN or err == EINTR then
					if out_pos > 1 then out_buf = sub(out_buf, out_pos); out_pos = 1 end
					return true
				end
				broken = true; return false
			end
		end
		out_buf, out_pos = "", 1
		return true
	end
	local function send(bytes)
		remove_hook()
		if state ~= "running" or broken or type(bytes) ~= "string" then return false end
		if #bytes > 1048576 then return false end
		if (#out_buf - out_pos + 1) + #bytes > 4194304 then return false end
		out_buf = out_buf .. bytes
		return flush()
	end
	local function send_now(bytes)
		remove_hook()
		if state ~= "running" or broken or type(bytes) ~= "string" or #bytes > 65536 then return false end
		local written = 0
		while written < #bytes do
			local ptr = ffi.cast("const char *", bytes) + written
			local n = tonumber(C.codebot_worker_write(ctrl_write, ptr, #bytes - written))
			if n and n > 0 then
				written = written + n
			elseif n == 0 then
				broken = true; return false
			else
				local err = ffi.errno()
				if err == EINTR then
					-- retry the same bytes
				elseif err == EAGAIN then
					return false
				else
					broken = true; return false
				end
			end
		end
		return true
	end
	local function is_broken()
		remove_hook()
		return broken
	end
	local function step()
		remove_hook()
		if state == "closed" then return nil end
		if state == "stopping" then return nil end
		flush()
		if broken then return nil end
		local all = ""
		while #all < 2097152 do
			local n = tonumber(C.codebot_worker_read(out_read, read_buf, 65536))
			if n and n > 0 then
				all = all .. ffi.string(read_buf, n)
			elseif n == 0 then
				break
			else
				local err = ffi.errno()
				if err == EAGAIN or err == EINTR then break end
				broken = true; return nil
			end
		end
		if all == "" then return nil end
		return all
	end
	local function cleanup_after_join()
		state = "closed"
		broken = true
		if L ~= nil then pcall(C.codebot_worker_lua_close, L); L = nil end
		close_fd(in_read); close_fd(in_write); close_fd(out_read); close_fd(out_write)
		close_fd(ctrl_read); close_fd(ctrl_write)
		in_read, in_write, out_read, out_write, ctrl_read, ctrl_write = nil, nil, nil, nil, nil, nil
		return true
	end
	local function finish_join()
		if anchor ~= nil then
			pcall(ffi.gc, anchor, nil)
			anchor = nil
		end
		return cleanup_after_join()
	end
	local function stop_writers()
		if in_write ~= nil then close_fd(in_write); in_write = nil end
		if ctrl_write ~= nil then close_fd(ctrl_write); ctrl_write = nil end
	end
	local function timed_join()
		if state == "closed" then return true end
		if close_attempted then return false end
		close_attempted = true
		state = "stopping"
		stop_writers()
		local ts = ffi.new("struct codebot_worker_timespec[1]")
		if C.codebot_worker_clock_gettime(0, ts) ~= 0 then return false end
		ts[0].tv_sec = ts[0].tv_sec + 2
		local joined = C.codebot_worker_pthread_timedjoin_np(thread[0], nil, ts)
		if joined ~= 0 then return false end
		return cleanup_after_join()
	end
	local function stop()
		remove_hook()
		if state == "closed" then return true end
		if state == "running" then
			state = "stopping"
			stop_writers()
		end
		return false
	end
	local function reap()
		remove_hook()
		if state == "closed" then return true end
		if state ~= "stopping" or close_attempted then return false end
		local joined = C.codebot_worker_pthread_tryjoin_np(thread[0], nil)
		if joined ~= 0 then return false end
		return finish_join()
	end
	local function close()
		remove_hook()
		if state == "closed" then return true end
		if state == "running" then stop() end
		local ok = timed_join()
		if ok and anchor ~= nil then
			pcall(ffi.gc, anchor, nil)
			anchor = nil
		end
		return ok
	end
	local function addresses() remove_hook(); return nil, nil end
	-- If the game Lua state closes without on_shutdown, close the writers and wait a
	-- bounded time for the worker at teardown. Free the state and descriptors only
	-- after the thread has finished; a timeout leaves the live worker untouched.
	anchor = ffi.gc(ffi.new("uint8_t[1]"), function()
		if state == "closed" then return end
		pcall(remove_hook)
		pcall(timed_join)
	end)
	return {send = send, send_now = send_now, step = step, is_broken = is_broken,
		close = close, stop = stop, reap = reap, addresses = addresses}
end
