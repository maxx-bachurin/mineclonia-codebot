-- SPDX-License-Identifier: GPL-3.0-or-later
-- Bind the versioned native worker interface on the supported desktop clients.
local declarations = [[
uint32_t worker_abi(void);
void *worker_lua_newstate(void);
void worker_lua_openlibs(void *L);
int32_t worker_lua_loadfile(void *L, const char *utf8_path);
int32_t worker_lua_checkstack(void *L, int32_t extra);
void worker_lua_pushlstring(void *L, const char *data, uint64_t len);
int32_t worker_lua_pcall(void *L, int32_t nargs, int32_t nresults, int32_t errfunc);
const char *worker_lua_tolstring(void *L, int32_t idx, uint64_t *out_len);
int32_t worker_lua_store_function(void *L);
void worker_lua_close(void *L);
int32_t worker_channel_create(uint32_t capacity, uint32_t *out_id);
int32_t worker_channel_write(uint32_t id, const char *src, uint64_t len, uint64_t *out_written);
int32_t worker_channel_read(uint32_t id, uint8_t *dst, uint64_t cap, uint64_t *out_read);
void worker_channel_close_write(uint32_t id);
void worker_channel_destroy(uint32_t id);
int32_t worker_wait(uint32_t data_id, uint32_t ctrl_id, uint32_t timeout_ms);
int32_t worker_thread_start(void *L, uint64_t *out_id);
int32_t worker_thread_join(uint64_t id, uint32_t timeout_ms);
uint64_t worker_monotonic_us(void);
int32_t worker_sha1(const char *data, uint64_t len, uint8_t *out20);
int32_t worker_base64_encode(const char *src, uint64_t len, char *dst, uint64_t cap, uint64_t *out_len);
int32_t worker_base64_decode(const char *src, uint64_t len, char *dst, uint64_t cap, uint64_t *out_len);
uint64_t worker_compress_bound(uint64_t len);
int32_t worker_compress(const char *src, uint64_t src_len, char *dst, uint64_t dst_cap, uint64_t *out_len);
int32_t worker_uncompress(const char *src, uint64_t src_len, char *dst, uint64_t dst_cap, uint64_t *out_len);
]]

return function(ffi, pcall, gsub, tostring)
	local platform
	if ffi.os == "Windows" and ffi.arch == "x64" then
		platform = "win"
	elseif (ffi.os == "OSX" or ffi.os == "Darwin" or ffi.os == "macOS")
			and (ffi.arch == "arm64" or ffi.arch == "aarch64") then
		platform = "mac"
	else
		return nil
	end

	local prefix = "codebot_worker_" .. platform .. "_v1_"
	local names = {}
	local cdef = gsub(declarations, "worker_([%w_]+)%(", function(name)
		names[#names + 1] = name
		return prefix .. name .. "("
	end)
	local ok, err = pcall(ffi.cdef, cdef)
	if not ok then return nil, "worker ABI declarations failed: " .. tostring(err) end

	local native = {}
	for i = 1, #names do
		local name = names[i]
		local found, symbol = pcall(function() return ffi.C[prefix .. name] end)
		if not found or symbol == nil then return nil, "worker engine symbol unavailable: " .. name end
		native[name] = symbol
	end
	local called, version = pcall(native.abi)
	if not called or version ~= 0x00010000 then return nil, "unsupported desktop worker ABI" end
	return native
end
