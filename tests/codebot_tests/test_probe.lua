-- Runs in a third server process, together with tests/codebot_probe, a mod that tries to see the special rights of codebot (spec 7.6).
return function(T)
local eq, ok = T.eq, T.ok
T.test("probe: the server in the network", function()
	local port = tonumber(core.settings:get("codebot_local_port")); local S = codebot.settings; eq(S.local_share, "network"); local own = codebot.link.addresses(); eq(type(own), "table"); local seen = {}
	for _, ip in ipairs(own) do ok(codebot.httpd.near(ip, "network") and not ip:find("^127%."), ip); ok(not seen[ip], "twice"); seen[ip] = true end
	local function fetch(ip, mode, more) S.local_share = mode; local req = {url = ("http://%s:%d%s"):format(ip, port, more and "/api" or "/"), timeout = 5}; for k, v in pairs(more or {}) do req[k] = v end; local res; T.http.fetch(req, function(r) res = r end); for _ = 1, 80 do if res then break end; T.wait(0.1) end; S.local_share = "network"; return res and res.code, res and res.data end
	eq(fetch("127.0.0.1", "network"), 200); if #own == 0 then print("no network here, only 127.0.0.1 was tested") end
	for _, ip in ipairs(own) do
		eq(fetch(ip, "network"), 200, ip); local code, data = fetch(ip, "network", {method = "POST", data = '{"do":"hello"}', extra_headers = {"Content-Type: application/json", "Origin: http://" .. ip .. ":" .. port}}); eq(code, 200); eq(core.parse_json(data).pair, true)
		eq(fetch(ip, "network", {method = "POST", data = '{"do":"hello"}', extra_headers = {"Content-Type: application/json", "Origin: http://evil.example"}}), 403); if not codebot.httpd.near(ip, "tailscale") then ok(fetch(ip, "tailscale") ~= 200, "the home network is not Tailscale") end
	end
end)
T.test("probe: other mods cannot get at the special rights", function()
	local f = assert(io.open(core.get_modpath("codebot") .. "/src/socket.lua")); local n = 0; for line in f:lines() do n = n + 1; eq(line:match("[%w_%)%]\"']:[%a_][%w_]*%s*[%(\"'{]"), nil, "methods of strings are shared with all mods, line " .. n) end; f:close()
	local P = assert(codebot_probe, "the probe is loaded"); local port = tonumber(core.settings:get("codebot_local_port"))
	local function fetch(req) local res; req.timeout = 10; T.http.fetch(req, function(r) res = r end); for _ = 1, 100 do if res then return res end; T.wait(0.1) end; error("no answer", 2) end
	for _ = 1, 3 do
		local r = fetch({url = ("http://127.0.0.1:%d/blockly/blockly.min.js"):format(port)}); eq({r.code, #r.data > 700000}, {200, true}, "the server works")
		r = fetch({url = ("http://127.0.0.1:%d/api"):format(port), method = "POST", data = '{"t":"0","do":"hello"}', extra_headers = {"Content-Type: application/json", "Origin: http://127.0.0.1:" .. port}}); eq(r.code, 200)
	end
	local called = P.call_grabbed()
	P.stop()
	ok(called > 0 or P.hidden_socket, "the probe observed socket.lua callbacks")
	ok(P.calls > 1000, "the probe has looked"); local found = {}; for what in pairs(P.leaks) do found[#found + 1] = what end; table.sort(found); eq(table.concat(found, "; "), "", "leaks")
end)
end
