-- The direct connection between the page and the game (spec 7.6): web server and sockets. Keys and messages are tested in test_editor.lua.
return function(T)
local test, eq, ok, no = T.test, T.eq, T.ok, T.no
local PORT = tonumber(core.settings:get("codebot_local_port"))
local H = codebot.httpd

local got
local server = {port = 18322, files = {["/"] = {"text/html; charset=utf-8", "<p>page</p>"}, ["/app.js"] = {"text/javascript; charset=utf-8", "let a = 1;"}},
	api = function(text) got = text; if text == "boom" then error("secret") end; return '{"ok":true}' end}
local function request(line, headers, body)
	local out = {line .. " HTTP/1.1"}
	for _, h in ipairs(headers or {}) do out[#out + 1] = h end
	return table.concat(out, "\r\n") .. "\r\n\r\n" .. (body or "")
end
local HOST, ORIGIN, JSON = "Host: 127.0.0.1:18322", "Origin: http://127.0.0.1:18322", "Content-Type: application/json"
local function post(body, ...) return request("POST /api", {"Content-Length: " .. #body, ...}, body) end
local function read(response)
	ok(type(response) == "string", "a response"); local head, body = response:match("^(.-)\r\n\r\n(.*)$"); ok(head, "head and body")
	local code, h = tonumber(head:match("^HTTP/1%.1 (%d%d%d) ")), {}
	for k, v in head:gmatch("\r\n([^:\r\n]+): ([^\r\n]*)") do no(h[k:lower()], "twice " .. k); h[k:lower()] = v end
	eq(tonumber(h["content-length"]), #body, "Content-Length"); eq(h.connection, "close"); eq(h["x-content-type-options"], "nosniff"); eq(h["cache-control"], "no-store"); eq(h["referrer-policy"], "no-referrer")
	ok(h["content-security-policy"]:find("frame-ancestors 'none'", 1, true)); no(head:lower():find("access-control", 1, true), "no CORS"); return code, body, h
end
local function status(data) return (read(H.answer(data, server))) end

test("direct: pages", function()
	local code, body, h = read(H.answer(request("GET /", {HOST}), server)); eq({code, body, h["content-type"]}, {200, "<p>page</p>", "text/html; charset=utf-8"})
	code, body = read(H.answer(request("GET /app.js?x=1", {"host: localhost:18322", "X-Other: a: b"}), server)); eq({code, body}, {200, "let a = 1;"})
	for _, path in ipairs({"/../init.lua", "/%2e%2e/init.lua", "/app.js/", "//", "/__index", "/nope", "/api"}) do ok(({[404] = true, [405] = true, [400] = true})[status(request("GET " .. path, {HOST}))], path) end
	for _, m in ipairs({"PUT", "DELETE", "OPTIONS", "HEAD", "get"}) do local c = status(request(m .. " /", {HOST})); ok(c == 405 or c == 400, m) end
end)

test("direct: messages", function()
	local text = '{"t":"я"}'; local full = post(text, HOST, ORIGIN, JSON)
	for i = 0, #full - 1 do eq(H.answer(full:sub(1, i), server), nil, "only " .. i .. " bytes") end
	local code, body, h = read(H.answer(full, server)); eq({code, body, got}, {200, '{"ok":true}', text}); ok(h["content-type"]:find("^application/json"))
	eq(status(post(text, HOST, ORIGIN, "content-type: application/json; charset=utf-8")), 200); eq(status(post(text, "HOST: localhost:18322", "ORIGIN: http://localhost:18322", JSON)), 200)
	eq(status(post("", HOST, ORIGIN, JSON)), 200); eq(got, "")
	local c, b = read(H.answer(post("boom", HOST, ORIGIN, JSON), server)); eq(c, 500); no(b:find("secret", 1, true), "the error stays here")
end)

test("direct: other pages are kept out", function()
	got = nil
	for _, host in ipairs({"Host: evil.example", "Host: evil.example:18322", "Host: 127.0.0.1", "Host: 127.0.0.1:80", "Host: 127.0.0.1:18322.evil.example", "X-No-Host: 1", "Host: "}) do
		local c = status(request("GET /", {host})); ok(c == 403 or c == 400, host); c = status(post("{}", host, ORIGIN, JSON)); ok(c == 403 or c == 400, host)
	end
	for _, origin in ipairs({"Origin: http://evil.example", "Origin: null", "Origin: https://127.0.0.1:18322", "Origin: http://127.0.0.1:18322.evil.example", "Origin: http://localhost:18322", "X-None: 1"}) do eq(status(post("{}", HOST, origin, JSON)), 403, origin) end
	for _, kind in ipairs({"Content-Type: text/plain", "Content-Type: application/x-www-form-urlencoded", "Content-Type: application/jsonp", "X-None: 1"}) do eq(status(post("{}", HOST, ORIGIN, kind)), 415, kind) end
	eq(status(request("GET /", {HOST, "Host: evil.example"})), 400, "two hosts"); eq(got, nil, "the game heard nothing")
end)

test("direct: limits and garbage", function()
	got = nil
	eq(status("GET / HTTP/1.1\r\nX: " .. ("a"):rep(9000)), 431); eq(status(("a"):rep(9000)), 431)
	eq(status(request("POST /api", {HOST, ORIGIN, JSON, "Content-Length: 262145"})), 413, "at once")
	for _, n in ipairs({"x", "-1", "1.5", "0x10", "1e3", "", "99999999999999999999999"}) do local c = status(request("POST /api", {HOST, ORIGIN, JSON, "Content-Length: " .. n})); ok(c == 400 or c == 413, "length " .. n) end
	eq(status(request("POST /api", {HOST, ORIGIN, JSON})), 400, "no length"); eq(status(request("POST /api", {HOST, ORIGIN, JSON, "Content-Length: 2", "Content-Length: 3"}, "{}")), 400)
	eq(status(request("POST /api", {HOST, ORIGIN, JSON, "Transfer-Encoding: chunked"})), 400)
	for _, s in ipairs({"\r\n\r\n", "x\r\n\r\n", "GET\r\n\r\n", "GET / HTTP/1.1\r\nbad line\r\n\r\n", "\0\1\2\r\n\r\n", "GET  HTTP/1.1\r\n\r\n", "GET / SPDY\r\nHost: 127.0.0.1:18322\r\n\r\n", "\22\3\1\2\r\n\r\n"}) do eq(status(s), 400, (s:gsub("%c", "."))) end
	local r = PcgRandom(7); local good = post("{}", HOST, ORIGIN, JSON)
	for i = 1, 3000 do local at = r:next(1, #good); local s = good:sub(1, at - 1) .. string.char(r:next(0, 255)) .. good:sub(at + r:next(0, 2)); local fine, res = pcall(H.answer, s, server); ok(fine, i .. ": " .. tostring(res)); if res then read(res) end end
	got = nil; local whole = post(("x"):rep(262144), HOST, ORIGIN, JSON); eq(status(whole), 200); eq(#got, 262144)
end)

test("share: who may come", function()
	local near = H.near; local home = {"10.0.0.1", "10.255.255.255", "172.16.0.1", "172.31.255.255", "192.168.0.1", "192.168.255.254", "169.254.10.1"}; local tail = {"100.64.0.1", "100.100.100.100", "100.127.255.254"}; local this = {"127.0.0.1", "127.1.2.3"}
	local far = {"8.8.8.8", "11.0.0.1", "9.255.255.255", "172.15.255.255", "172.32.0.1", "192.167.1.1", "192.169.1.1", "169.253.1.1", "100.63.255.255", "100.128.0.1", "0.0.0.0", "255.255.255.255", "128.0.0.1", "126.0.0.1", "", "127.0.0", "127.0.0.1.1", "10.0.0.256", "10.0.0.-1", "1e1.0.0.1", "010.0.0.1", "10.0.0.1 ", " 10.0.0.1", "10.0.0.1:80", "::1", "localhost", "10.0.0.x", "10..0.1"}
	for _, ip in ipairs(this) do for _, m in ipairs({"off", "tailscale", "network"}) do eq(near(ip, m), true, ip .. " " .. m) end end
	for _, ip in ipairs(tail) do eq({near(ip, "off"), near(ip, "tailscale"), near(ip, "network")}, {false, true, true}, ip) end; for _, ip in ipairs(home) do eq({near(ip, "off"), near(ip, "tailscale"), near(ip, "network")}, {false, false, true}, ip) end
	for _, ip in ipairs(far) do for _, m in ipairs({"off", "tailscale", "network"}) do eq(near(ip, m), false, ip .. " " .. m) end end; for _, m in ipairs({"on", "", true, {}}) do eq(near("10.0.0.1", m), false, "mode") end; eq(near("10.0.0.1"), false); for _, x in ipairs({1, {}, true}) do eq(near(x, "network"), false) end; eq(near(nil, "network"), false)
end)

test("share: addresses in the head", function()
	local function at(mode, host, origin) server.share = mode; local c = status(post("{}", "Host: " .. host, "Origin: " .. (origin or "http://" .. host), JSON)); server.share = nil; return c end
	for _, m in ipairs({"network", "tailscale"}) do eq(at(m, "127.0.0.1:18322"), 200); eq(at(m, "localhost:18322"), 200); eq(at(m, "100.101.1.2:18322"), 200) end; eq(at("network", "192.168.1.5:18322"), 200); eq(at("tailscale", "192.168.1.5:18322"), 403); eq(at("off", "192.168.1.5:18322"), 403); eq(at(nil, "192.168.1.5:18322"), 403)
	for _, h in ipairs({"evil.example:18322", "192.168.1.5", "192.168.1.5:80", "192.168.1.5.evil.example:18322", "8.8.8.8:18322", "192.168.1.5:18322:18322", "192.168.1:18322", "0xc0.168.1.5:18322", "my-mac:18322"}) do eq(at("network", h), 403, h) end
	for _, o in ipairs({"http://192.168.1.6:18322", "https://192.168.1.5:18322", "http://192.168.1.5", "null", "http://evil.example"}) do eq(at("network", "192.168.1.5:18322", o), 403, o) end
end)

test("share: the setting", function()
	local s = codebot.settings; eq(s.local_share, "off", "off by default"); local old, logged, value = core.settings, 0; local log = core.log; local path = core.get_modpath("codebot") .. "/src/settings.lua"
	local fake = setmetatable({get = function(_, n) if n == "codebot_local_share" then return value end; return old:get(n) end, get_bool = function(_, n, d) return old:get_bool(n, d) end}, {__index = function(_, k) return function(_, ...) return old[k](old, ...) end end})
	local good, err = pcall(function() for _, c in ipairs({{"network", "network", 0}, {"tailscale", "tailscale", 0}, {"off", "off", 0}, {"", "off", 0}, {"yes", "off", 1}, {"true", "off", 1}}) do value, logged = c[1], 0; core.settings = fake; core.log = function(l) if l == "warning" then logged = logged + 1 end end; local r = dofile(path)(); core.settings, core.log = old, log; eq({r.local_share, logged}, {c[2], c[3]}, c[1]) end end)
	core.settings, core.log = old, log; ok(good, err)
end)

-- Real connections, to the server that init.lua has started.
local function fetch(path, more)
	local req = {url = ("http://127.0.0.1:%d%s"):format(PORT, path), timeout = 10}; for k, v in pairs(more or {}) do req[k] = v end
	local res; T.http.fetch(req, function(r) res = r end); for _ = 1, 200 do if res then return res end; T.wait(0.1) end; error("no answer for " .. path, 2)
end

test("direct: the game serves the page", function()
	ok(T.http, "the test mod may use http"); local r = fetch("/"); eq(r.code, 200); ok(r.data:find("<title>Codebot</title>", 1, true))
	local web = core.get_modpath("codebot") .. "/web/"
	for _, f in ipairs({"app.js", "style.css", "definitions.js", "blockly/blockly.min.js", "blockly/msg/ru.js", "blockly/media/sprites.svg", "blockly/media/delete.mp3", "blockly/media/quote0.png"}) do
		local h = assert(io.open(web .. f, "rb")); local want = h:read("*a"); h:close(); r = fetch("/" .. f); eq(r.code, 200, f); ok(r.data == want, f .. ": " .. #r.data .. " of " .. #want .. " bytes")
	end
	for _, f in ipairs({"/init.lua", "/web/index.html", "/blockly/", "/blockly/ORIGIN.md/..", "/mod.conf"}) do ok(fetch(f).code ~= 200, f) end
	r = fetch("/", {extra_headers = {"Host: evil.example"}}); eq(r.code, 403)
end)

test("direct: large files need few steps", function()
	local steps, on = 0, true; core.register_globalstep(function() if on then steps = steps + 1 end end)
	local best = math.huge; for _ = 1, 4 do local from = steps; local r; T.http.fetch({url = ("http://127.0.0.1:%d/blockly/blockly.min.js"):format(PORT), timeout = 10}, function(x) r = {x, steps - from} end); while not r do T.wait(0.1) end; eq(r[1].code, 200); best = math.min(best, r[2]) end
	on = false; ok(best <= 8, "steps for 800 KB: " .. best)
end)

test("direct: the game takes messages", function()
	local function say(body, origin) return fetch("/api", {method = "POST", data = body, extra_headers = {"Content-Type: application/json", "Origin: " .. (origin or ("http://127.0.0.1:" .. PORT))}}) end
	local r = say('{"t":"00","do":"hello"}'); eq(r.code, 200); local a = core.parse_json(r.data); eq({a.ok, a.error}, {false, "key"})
	eq(say("{}", "http://evil.example").code, 403); r = say(("x"):rep(262144)); eq(r.code, 200, "a large body"); eq(core.parse_json(r.data).ok, false); eq(say(("x"):rep(300000)).code ~= 200, true)
	local left, good = 12, 0
	for _ = 1, 12 do T.http.fetch({url = ("http://127.0.0.1:%d/blockly/blockly.min.js"):format(PORT), timeout = 10}, function(x) left = left - 1; if x.code == 200 and #x.data > 700000 then good = good + 1 end end) end
	for _ = 1, 100 do if left == 0 then break end; T.wait(0.1) end; eq(good, 12, "several at the same time")
end)

test("direct: nothing dangerous is within reach of other mods", function()
	local seen = {}
	local function walk(t, path)
		if seen[t] then return end; seen[t] = true
		for k, v in pairs(t) do
			local at = path .. "." .. tostring(k); no(type(v) == "cdata", at)
			if type(v) == "table" then no(rawget(v, "cdef") or rawget(v, "request_insecure_environment") or rawget(v, "execute") or rawget(v, "loadlib"), at); walk(v, at) end
		end
	end
	walk(codebot, "codebot"); eq(rawget(_G, "ffi"), nil)
end)
end
