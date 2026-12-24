-- SPDX-License-Identifier: GPL-3.0-or-later
-- Non-blocking local HTTP socket server. Only this module receives the FFI object from init.lua.
local MAX_CONNECTIONS = 16
local MAX_PER_PEER = 6
local IDLE_SECONDS = 10
local TOTAL_SECONDS = 60
local STEP_SECONDS = 0.002
local RECV_CHUNK = 65536
local SEND_CHUNK = 65536
local MAX_ACCEPTS_PER_STEP = 64
local DECLARED = {}

return function(ffi, port, sys, share)
	local remove_hook = sys.remove_hook
	remove_hook()
	local pcall = sys.pcall
	local type = sys.type
	local tostring = sys.tostring
	local tonumber = sys.tonumber
	local clock = sys.clock
	local wall = sys.time
	local last_logs = {}
	local pending_logs = {}

	local function log_problem(kind, err)
		local now = wall()
		local last = last_logs[kind]
		if last ~= nil and now - last < 60 then return end
		last_logs[kind] = now
		pending_logs[#pending_logs + 1] = "codebot: " .. kind .. " failed: " .. tostring(err)
	end

	local function drain_logs()
		local out = {}
		local count = #pending_logs
		for i = 1, count do
			out[i] = pending_logs[i]
			pending_logs[i] = nil
		end
		return out
	end

	local function declare(plat, defs)
		local done = DECLARED[plat]
		if not done then done = {}; DECLARED[plat] = done end
		for i = 1, #defs do
			local d = defs[i]
			if not done[d] then
				local ok, err = pcall(function() ffi.cdef(d) end)
				if not ok then
					return nil, "FFI declaration failed: " .. tostring(err)
				end
				done[d] = true
			end
		end
		return true
	end

	local function run()
		if ffi == nil then return nil, "LuaJIT FFI is not available" end
		local osname = ffi.os
		local plat
		if osname == "Linux" then
			plat = "linux"
		elseif osname == "OSX" or osname == "Darwin" or osname == "macOS" then
			plat = "mac"
		elseif osname == "Windows" then
			plat = "windows"
		else
			return nil, "unsupported system: " .. tostring(osname)
		end
		if type(port) ~= "number" or port % 1 ~= 0 or port < 1 or port > 65535 then
			return nil, "bad port"
		end

		local AF_INET, SOCK_STREAM, SOCK_DGRAM = 2, 1, 2
		local SOL_SOCKET, SO_REUSEADDR, SO_EXCLUSIVEADDRUSE, SO_NOSIGPIPE
		local MSG_DONTWAIT, MSG_NOSIGNAL
		local READ_EVENT, WRITE_EVENT
		local EAGAIN, EINTR
		local lib
		local wsa_started = false
		local decls

		if plat == "windows" then
			local ok = pcall(function() lib = ffi.load("ws2_32") end)
			if not ok or lib == nil then return nil, "cannot load ws2_32" end
			decls = {
				"struct codebot_pollfd { uintptr_t fd; short events; short revents; };",
				"struct codebot_wsadata { uint64_t align; uint8_t bytes[1016]; };",
				"struct codebot_sockaddr_in { uint16_t sin_family; uint8_t sin_port[2]; uint8_t sin_addr[4]; uint8_t sin_zero[8]; };",
				"uintptr_t __stdcall codebot_socket(int, int, int) __asm__(\"socket\");",
				"int __stdcall codebot_bind(uintptr_t, const struct codebot_sockaddr_in *, int) __asm__(\"bind\");",
				"int __stdcall codebot_listen(uintptr_t, int) __asm__(\"listen\");",
				"uintptr_t __stdcall codebot_accept(uintptr_t, struct codebot_sockaddr_in *, int *) __asm__(\"accept\");",
				"int __stdcall codebot_connect(uintptr_t, const struct codebot_sockaddr_in *, int) __asm__(\"connect\");",
				"int __stdcall codebot_getsockname(uintptr_t, struct codebot_sockaddr_in *, int *) __asm__(\"getsockname\");",
				"int __stdcall codebot_recv(uintptr_t, void *, int, int) __asm__(\"recv\");",
				"int __stdcall codebot_send(uintptr_t, const void *, int, int) __asm__(\"send\");",
				"int __stdcall codebot_closesocket(uintptr_t) __asm__(\"closesocket\");",
				"int __stdcall codebot_setsockopt(uintptr_t, int, int, const void *, int) __asm__(\"setsockopt\");",
				"int __stdcall codebot_ioctlsocket(uintptr_t, long, unsigned long *) __asm__(\"ioctlsocket\");",
				"int __stdcall codebot_wsapoll(struct codebot_pollfd *, unsigned long, int) __asm__(\"WSAPoll\");",
				"int __stdcall codebot_wsastartup(uint16_t, struct codebot_wsadata *) __asm__(\"WSAStartup\");",
				"int __stdcall codebot_wsagetlasterror(void) __asm__(\"WSAGetLastError\");",
				"int __stdcall codebot_wsacleanup(void) __asm__(\"WSACleanup\");",
			}
			SOL_SOCKET, SO_EXCLUSIVEADDRUSE = 0xffff, -5
			MSG_DONTWAIT, MSG_NOSIGNAL = 0, 0
			READ_EVENT, WRITE_EVENT = 0x0100, 0x0010
			EAGAIN, EINTR = 10035, 10004
		elseif plat == "linux" then
			lib = ffi.C
			decls = {
				"struct codebot_pollfd { int fd; short events; short revents; };",
				"struct codebot_sockaddr_in { uint16_t sin_family; uint8_t sin_port[2]; uint8_t sin_addr[4]; uint8_t sin_zero[8]; };",
				"int codebot_socket(int, int, int) __asm__(\"socket\");",
				"int codebot_bind(int, const struct codebot_sockaddr_in *, unsigned int) __asm__(\"bind\");",
				"int codebot_listen(int, int) __asm__(\"listen\");",
				"int codebot_accept(int, struct codebot_sockaddr_in *, unsigned int *) __asm__(\"accept\");",
				"int codebot_connect(int, const struct codebot_sockaddr_in *, unsigned int) __asm__(\"connect\");",
				"int codebot_getsockname(int, struct codebot_sockaddr_in *, unsigned int *) __asm__(\"getsockname\");",
				"long codebot_recv(int, void *, unsigned long, int) __asm__(\"recv\");",
				"long codebot_send(int, const void *, unsigned long, int) __asm__(\"send\");",
				"int codebot_setsockopt(int, int, int, const void *, unsigned int) __asm__(\"setsockopt\");",
				"int codebot_poll(struct codebot_pollfd *, unsigned long, int) __asm__(\"poll\");",
				"int codebot_close(int) __asm__(\"close\");",
			}
			SOL_SOCKET, SO_REUSEADDR = 1, 2
			MSG_DONTWAIT, MSG_NOSIGNAL = 0x40, 0x4000
			READ_EVENT, WRITE_EVENT = 0x001, 0x004
			EAGAIN, EINTR = 11, 4
		else
			lib = ffi.C
			decls = {
				"struct codebot_pollfd { int fd; short events; short revents; };",
				"struct codebot_sockaddr_in { uint8_t sin_len; uint8_t sin_family; uint8_t sin_port[2]; uint8_t sin_addr[4]; uint8_t sin_zero[8]; };",
				"int codebot_socket(int, int, int) __asm__(\"socket\");",
				"int codebot_bind(int, const struct codebot_sockaddr_in *, unsigned int) __asm__(\"bind\");",
				"int codebot_listen(int, int) __asm__(\"listen\");",
				"int codebot_accept(int, struct codebot_sockaddr_in *, unsigned int *) __asm__(\"accept\");",
				"int codebot_connect(int, const struct codebot_sockaddr_in *, unsigned int) __asm__(\"connect\");",
				"int codebot_getsockname(int, struct codebot_sockaddr_in *, unsigned int *) __asm__(\"getsockname\");",
				"long codebot_recv(int, void *, unsigned long, int) __asm__(\"recv\");",
				"long codebot_send(int, const void *, unsigned long, int) __asm__(\"send\");",
				"int codebot_setsockopt(int, int, int, const void *, unsigned int) __asm__(\"setsockopt\");",
				"int codebot_poll(struct codebot_pollfd *, unsigned int, int) __asm__(\"poll\");",
				"int codebot_close(int) __asm__(\"close\");",
			}
			SOL_SOCKET, SO_REUSEADDR, SO_NOSIGPIPE = 0xffff, 4, 0x1022
			MSG_DONTWAIT, MSG_NOSIGNAL = 0x80, 0
			READ_EVENT, WRITE_EVENT = 0x001, 0x004
			EAGAIN, EINTR = 35, 4
		end
		local ok_decl, decl_err = declare(plat, decls)
		if not ok_decl then return nil, decl_err end

		local RECV_FLAGS = MSG_DONTWAIT
		local SEND_FLAGS = MSG_DONTWAIT + MSG_NOSIGNAL
		local INVALID_SOCKET = plat == "windows" and ffi.cast("uintptr_t", -1) or -1
		local pfd = ffi.new("struct codebot_pollfd")
		local read_buf = ffi.new("uint8_t[" .. tostring(RECV_CHUNK) .. "]")
		local int_one = ffi.new("int[1]", 1)
		local peer_addr = ffi.new("struct codebot_sockaddr_in")
		local peer_len = ffi.new(plat == "windows" and "int[1]" or "unsigned int[1]")
		local own_addr = ffi.new("struct codebot_sockaddr_in")
		local own_len = ffi.new(plat == "windows" and "int[1]" or "unsigned int[1]")

		local function close_fd(fd)
			if fd == nil then return end
			if plat == "windows" then lib.codebot_closesocket(fd) else lib.codebot_close(fd) end
		end

		local function valid_fd(fd)
			if plat == "windows" then return fd ~= INVALID_SOCKET end
			return fd ~= nil and fd >= 0
		end

		local function last_error()
			if plat == "windows" then return tonumber(lib.codebot_wsagetlasterror()) end
			return tonumber(ffi.errno())
		end

		local function soft_error(err)
			return err == EAGAIN or err == EINTR
		end

		local function poll_ready(fd, events)
			pfd.fd = fd
			pfd.events = events
			pfd.revents = 0
			local rc
			if plat == "windows" then
				rc = tonumber(lib.codebot_wsapoll(pfd, 1, 0))
			else
				rc = tonumber(lib.codebot_poll(pfd, 1, 0))
			end
			return rc and rc > 0 and pfd.revents ~= 0
		end

		local function make_addr(addr_port, b0, b1, b2, b3)
			local a = ffi.new("struct codebot_sockaddr_in")
			if plat == "mac" then a.sin_len = 16 end
			a.sin_family = AF_INET
			a.sin_port[0] = (addr_port - (addr_port % 256)) / 256
			a.sin_port[1] = addr_port % 256
			a.sin_addr[0], a.sin_addr[1], a.sin_addr[2], a.sin_addr[3] = b0, b1, b2, b3
			return a
		end

		local function ip_string(a)
			local b0 = tonumber(a.sin_addr[0])
			local b1 = tonumber(a.sin_addr[1])
			local b2 = tonumber(a.sin_addr[2])
			local b3 = tonumber(a.sin_addr[3])
			return b0 .. "." .. b1 .. "." .. b2 .. "." .. b3
		end

		local function set_nonblocking(fd)
			if plat ~= "windows" then return true end
			local mode = ffi.new("unsigned long[1]", 1)
			return tonumber(lib.codebot_ioctlsocket(fd, -2147195266, mode)) == 0
		end

		if plat == "windows" then
			local wsa = ffi.new("struct codebot_wsadata")
			if tonumber(lib.codebot_wsastartup(0x0202, wsa)) ~= 0 then return nil, "WSAStartup failed" end
			wsa_started = true
		end

		local listen_fd = lib.codebot_socket(AF_INET, SOCK_STREAM, 0)
		if plat ~= "windows" then listen_fd = tonumber(listen_fd) end
		if not valid_fd(listen_fd) then
			local err = last_error()
			if wsa_started then lib.codebot_wsacleanup() end
			return nil, "cannot create socket (" .. tostring(err) .. ")"
		end
		local bind_host = share and "0.0.0.0" or "127.0.0.1"
		local function fail_start(what)
			local err = last_error()
			close_fd(listen_fd)
			if wsa_started then lib.codebot_wsacleanup() end
			return nil, what .. " on " .. bind_host .. ":" .. tostring(port) .. " (" .. tostring(err) .. ")"
		end
		if plat == "windows" then
			if tonumber(lib.codebot_setsockopt(listen_fd, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, int_one, ffi.sizeof("int"))) ~= 0 then
				return fail_start("setsockopt failed")
			end
			if not set_nonblocking(listen_fd) then return fail_start("ioctlsocket failed") end
		else
			if tonumber(lib.codebot_setsockopt(listen_fd, SOL_SOCKET, SO_REUSEADDR, int_one, ffi.sizeof("int"))) ~= 0 then
				return fail_start("setsockopt failed")
			end
		end
		local bind0, bind3 = 127, 1
		if share then bind0, bind3 = 0, 0 end
		local addr = make_addr(port, bind0, 0, 0, bind3)
		if tonumber(lib.codebot_bind(listen_fd, addr, 16)) ~= 0 then return fail_start("cannot listen") end
		if tonumber(lib.codebot_listen(listen_fd, 128)) ~= 0 then return fail_start("cannot listen") end

		local conns = {}
		local by_id = {}
		local next_id = 0
		local closed = false
		local anchor = nil

		local function close_conn(i)
			local c = conns[i]
			if c then
				by_id[c.id] = nil
				close_fd(c.fd)
			end
			local last = #conns
			if i ~= last then conns[i] = conns[last] end
			conns[last] = nil
		end

		local function drop_conn(c)
			local i = 1
			while i <= #conns do
				if conns[i] == c then close_conn(i); return end
				i = i + 1
			end
		end

		local function do_step(requests)
			if closed then return end
			local deadline = clock() + STEP_SECONDS
			while true do
				local awake = false
				local accepts = 0
				while accepts < MAX_ACCEPTS_PER_STEP do
					if clock() >= deadline then break end
					if not poll_ready(listen_fd, READ_EVENT) then break end
					peer_len[0] = 16
					local cfd = lib.codebot_accept(listen_fd, peer_addr, peer_len)
					if plat ~= "windows" then cfd = tonumber(cfd) end
					if not valid_fd(cfd) then break end
					local peer_first = tonumber(peer_addr.sin_addr[0])
					local peer = ip_string(peer_addr)
					own_len[0] = 16
					local own = nil
					if tonumber(lib.codebot_getsockname(cfd, own_addr, own_len)) == 0 then
						own = ip_string(own_addr)
					end
					accepts = accepts + 1
					awake = true
					if own == nil then
						close_fd(cfd)
					elseif #conns >= MAX_CONNECTIONS then
						close_fd(cfd)
					else
						local full = false
						if peer_first ~= 127 then
							local count = 0
							local j = 1
							while j <= #conns do
								if conns[j].peer == peer then count = count + 1 end
								j = j + 1
							end
							if count >= MAX_PER_PEER then full = true end
						end
						if full then
							close_fd(cfd)
						else
							local ok_add = true
							if plat == "mac" then
								lib.codebot_setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, int_one, ffi.sizeof("int"))
							elseif plat == "windows" then
								ok_add = set_nonblocking(cfd)
							end
							if ok_add then
								local t = wall()
								next_id = next_id + 1
								local c = {id = next_id, fd = cfd, buf = "", out = nil, pos = 1, born = t, last = t, got = true, eof = false, waiting = false, peer = peer, own = own}
								conns[#conns + 1] = c
								by_id[next_id] = c
							else
								close_fd(cfd)
							end
						end
					end
				end
				if clock() >= deadline then break end

				local i = 1
				while i <= #conns do
					if clock() >= deadline then break end
					local c = conns[i]
					local removed = false
					while true do
						if clock() >= deadline then break end
						local now = wall()
						if now - c.born >= TOTAL_SECONDS or now - c.last >= IDLE_SECONDS then
							close_conn(i); removed = true; awake = true; break
						end
						if c.out == nil then
							if c.waiting or c.eof then break end
							if not poll_ready(c.fd, READ_EVENT) then break end
							local n = tonumber(lib.codebot_recv(c.fd, read_buf, RECV_CHUNK, RECV_FLAGS))
							if n and n > 0 then
								awake = true; c.last = wall(); c.got = true
								c.buf = c.buf .. ffi.string(read_buf, n)
							elseif n == 0 then
								if c.got then
									c.eof = true
									break
								end
								close_conn(i); removed = true; awake = true; break
							else
								local err = last_error()
								if soft_error(err) then break end
								close_conn(i); removed = true; break
							end
						else
							if c.pos > #c.out then close_conn(i); removed = true; awake = true; break end
							if not poll_ready(c.fd, WRITE_EVENT) then break end
							local remaining = #c.out - c.pos + 1
							local chunk = remaining > SEND_CHUNK and SEND_CHUNK or remaining
							local ptr = ffi.cast("const char *", c.out) + (c.pos - 1)
							local n = tonumber(lib.codebot_send(c.fd, ptr, chunk, SEND_FLAGS))
							if n and n > 0 then
								awake = true; c.last = wall()
								c.pos = c.pos + n
								if c.pos > #c.out then
									close_conn(i); removed = true; awake = true; break
								end
							elseif n == 0 then
								close_conn(i); removed = true; awake = true; break
							else
								local err = last_error()
								if soft_error(err) then break end
								close_conn(i); removed = true; break
							end
						end
					end
					if not removed then i = i + 1 end
				end
				if clock() >= deadline then break end
				if not awake then break end
			end
			for i = 1, #conns do
				local c = conns[i]
				if c.got and c.out == nil then
					c.got = false
					c.waiting = true
					requests[#requests + 1] = {id = c.id, bytes = c.buf, peer = c.peer, own = c.own}
				end
			end
		end

		local function step(...)
			remove_hook()
			local ok, requests, logs = pcall(function()
				local reqs = {}
				if not closed then do_step(reqs) end
				return reqs, drain_logs()
			end)
			if ok then return requests, logs end
			local ok2, reqs2, logs2 = pcall(function()
				log_problem("step", requests)
				local i = #conns
				while i >= 1 do close_conn(i); i = i - 1 end
				return {}, drain_logs()
			end)
			if ok2 then return reqs2, logs2 end
			return {}, {}
		end

		local function reply(id, text)
			remove_hook()
			local id_type = type(id)
			if id_type ~= "number" then return end
			local text_type = type(text)
			if text_type ~= "nil" and text_type ~= "boolean" and text_type ~= "string" then return end
			local ok, err = pcall(function()
				if id ~= id or id % 1 ~= 0 then return end
				if text_type == "boolean" and text ~= false then return end
				local c = by_id[id]
				if not c then return end
				if text_type == "string" then
					c.out = text
					c.pos = 1
					c.buf = ""
					c.got = false
					c.waiting = false
					c.last = wall()
				elseif text_type == "boolean" then
					drop_conn(c)
				else
					if c.eof then
						drop_conn(c)
					else
						c.got = false
						c.waiting = false
					end
				end
			end)
			if not ok then
				pcall(function() log_problem("reply", err) end)
			end
		end

		local function release()
			local i = #conns
			while i >= 1 do close_conn(i); i = i - 1 end
			conns = {}
			by_id = {}
			if listen_fd ~= nil then
				close_fd(listen_fd)
				listen_fd = nil
			end
			if plat == "windows" and wsa_started then
				lib.codebot_wsacleanup()
				wsa_started = false
			end
		end

		local function close(...)
			remove_hook()
			local ok, err = pcall(function()
				if closed then return end
				closed = true
				release()
				if anchor ~= nil then
					pcall(ffi.gc, anchor, nil)
					anchor = nil
				end
			end)
			if not ok then
				pcall(function() log_problem("close", err) end)
			end
		end

		local function addresses(...)
			remove_hook()
			local ok, home, tail = pcall(function()
				local function probe(b0, b1, b2, b3)
					local fd = lib.codebot_socket(AF_INET, SOCK_DGRAM, 0)
					if plat ~= "windows" then fd = tonumber(fd) end
					if not valid_fd(fd) then return nil end
					local result = nil
					pcall(function()
						local target = make_addr(9, b0, b1, b2, b3)
						if tonumber(lib.codebot_connect(fd, target, 16)) ~= 0 then return end
						local own = ffi.new("struct codebot_sockaddr_in")
						local olen = ffi.new(plat == "windows" and "int[1]" or "unsigned int[1]")
						olen[0] = 16
						if tonumber(lib.codebot_getsockname(fd, own, olen)) ~= 0 then return end
						local a0 = tonumber(own.sin_addr[0])
						local a1 = tonumber(own.sin_addr[1])
						if a0 == 0 and a1 == 0 then return end
						if a0 == 127 then return end
						result = ip_string(own)
					end)
					close_fd(fd)
					return result
				end
				local a = probe(192, 0, 2, 1)
				local b = probe(100, 100, 100, 100)
				return a, b
			end)
			if not ok then
				pcall(function() log_problem("addresses", home) end)
				return nil, nil
			end
			if type(home) ~= "string" then home = nil end
			if type(tail) ~= "string" then tail = nil end
			return home, tail
		end

		-- Closing the game Lua state without on_shutdown still releases the listener and connections.
		anchor = ffi.gc(ffi.new("uint8_t[1]"), function()
			if closed then return end
			closed = true
			pcall(remove_hook)
			pcall(release)
		end)
		return {step = step, reply = reply, close = close, addresses = addresses}
	end

	local ok, obj, reason = pcall(run)
	if not ok then return nil, tostring(obj) end
	return obj, reason
end
