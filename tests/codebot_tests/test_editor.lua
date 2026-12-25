-- The editor (spec 7).
return function(T)
local B, P = codebot.blocks, codebot.program
local test, eq, ok, no = T.test, T.eq, T.ok, T.no
local F = dofile(core.get_modpath("codebot_tests") .. "/formspec.lua")
local HOME = vector.new(7, 8, 7)
local FORM = "codebot:editor"

local function N(t, fields, args, body, else_body)
	local n = B.new(t)
	for k, v in pairs(fields or {}) do n.fields[k] = v end
	for k, v in pairs(args or {}) do
		if type(v) ~= "table" then local l = B.new(type(v) == "number" and "num" or "text"); l.fields.value = v; v = l end
		n.args[k] = v
	end
	if body then n.body = body end
	if else_body then n.else_body = else_body end
	return n
end
local function prog(...) return {version = 1, body = {...}} end

-- Labels -------------------------------------------------------------------

test("editor: labels cover every block", function()
	for _, t in ipairs(B.list) do
		local d = B.defs[t]
		if d.category ~= "literal" then
			local s = codebot.labels.template(t, "en"); ok(type(s) == "string" and #s > 0, t)
			for _, f in ipairs(d.fields or {}) do ok(s:find("{" .. f.name .. "}", 1, true), t .. " shows " .. f.name) end
			for _, a in ipairs(d.args or {}) do ok(s:find("{" .. a.name .. "}", 1, true), t .. " shows " .. a.name) end
		end
		for _, f in ipairs(d.fields or {}) do
			if f.kind == "enum" then for _, v in ipairs(f.values) do ok(#codebot.labels.value(f.name, v) > 0, v) end end
		end
	end
	for _, c in ipairs(B.CATEGORIES) do ok(#codebot.labels.category(c) > 0, c); ok(codebot.labels.color(c):match("^#%x%x%x%x%x%x$"), c) end
end)

test("editor: Russian pause and worker messages are translated", function()
	local S = core.get_translator("codebot")
	local function tr(source, ...)
		local markup = select("#", ...) > 0 and S(source, ...) or S(source)
		return core.get_translated_string("ru", markup)
	end
	for _, source in ipairs({
		"The world is paused. Resume the game and try again.",
		"Wait a second before loading another code.",
		"Invalid value.",
		"Stopped.",
		"Loaded blocks: @1",
	}) do
		local value = source:find("@1", 1, true) and tr(source, "@1") or tr(source)
		ok(value:find("[\208-\209]"), "Russian translation missing for: " .. source .. " -> " .. tostring(value))
		if source:find("@1", 1, true) then ok(value:find("@1", 1, true), "placeholder kept: " .. value) end
	end
	local err = tr("Program error: @1", "@1")
	ok(err:find("[\208-\209]") and err:find("@1", 1, true), "Russian program error template: " .. tostring(err))
end)

-- A player with a window --------------------------------------------------------------

-- Real players are userdata. Nobody can log in here, so borrow the object of an entity and answer for it.
local serial, shown, stand_for = 0, {}, {}
local function userdata_for(p)
	local ref = core.add_entity(vector.offset(HOME, 0, 5, 0), "__builtin:item", "mcl_core:stone"); ref:remove()
	local methods = getmetatable(ref)
	stand_for[ref] = p; return ref, methods
end
-- Replaces the methods while fn runs. Not longer, because it makes every object slower.
local function answering(methods, fn)
	local old = {}
	for _, m in ipairs({"is_player", "get_player_name", "get_pos", "get_inventory", "get_hp", "get_player_control", "get_look_horizontal", "get_properties"}) do
		local real = methods[m]; old[m] = real
		methods[m] = function(self, ...) local q = stand_for[self]; if q then return q[m](q, ...) end; return real(self, ...) end
	end
	local good, err = xpcall(fn, function(e) return tostring(e) .. debug.traceback("", 2) end)
	for m, real in pairs(old) do methods[m] = real end
	return good, err
end
local function player(name, where)
	serial = serial + 1
	local inv = core.create_detached_inventory("codebot_tests_player" .. serial, {}); inv:set_size("main", 4)
	local p = {where = where or vector.offset(HOME, 2, 0, 0), inv = inv}
	function p:is_player() return true end
	function p:get_player_name() return name end
	function p:get_pos() return p.where end
	function p:get_inventory() return inv end
	function p:get_hp() return 20 end
	function p:get_player_control() return {} end
	function p:get_look_horizontal() return 0 end
	function p:get_properties() return {eye_height = 1.6, collisionbox = {-0.3, 0, -0.3, 0.3, 1.8, 0.3}} end
	p.ref, p.methods = userdata_for(p); eq(type(p.ref), "userdata")
	return p
end
-- At most 20 events per second are handled, so the tests take a break in time.
local events = 0
local function pace(limit) if events >= limit then T.wait(1.1); events = 0 end; events = events + 1 end

-- Runs fn with these players online; formspecs sent to them land in shown[name].
-- Only the code of codebot sees these players: the game's own code would call methods that they lack.
local function online(players, fn)
	local function ours()
		local source = debug.getinfo(3, "S").source
		if type(source) ~= "string" then return false end
		return source:gsub("\\", "/"):find("mods/codebot/", 1, true) ~= nil
	end
	local real_by_name, real_connected = core.get_player_by_name, core.get_connected_players
	if events > 0 then pace(0) end
	local by, over, refs = {}, {}, {}
	for i, p in ipairs(players) do by[p:get_player_name()] = p; refs[i] = p.ref end
	local privs = {}
	over.get_player_by_name = function(n) if ours() then return by[n] and by[n].ref end; local found = real_by_name(n); return found end
	over.get_connected_players = function() if ours() then return refs end; local all = real_connected(); return all end
	over.is_creative_enabled = function() return false end
	over.check_player_privs = function(n, q)
		if type(n) ~= "string" then n = n:get_player_name() end
		return q == "interact" or (by[n] and by[n].admin) or false, privs
	end
	over.show_formspec = function(n, form, fs) shown[n] = {form = form, fs = fs, count = (shown[n] and shown[n].count or 0) + 1} end
	over.close_formspec = function(n, form) shown[n] = nil end
	over.chat_send_player = function(n, m) if by[n] then by[n].chat = (by[n].chat or "") .. m end end
	local old = {}
	for k, v in pairs(over) do old[k] = core[k]; core[k] = v end
	local good, err = answering(players[1].methods, fn)
	for k in pairs(over) do core[k] = old[k] end
	for n in pairs(by) do codebot.editor.close(n) end
	if not good then error(err, 0) end
end
local function agent(owner, ...)
	for _, a in ipairs(codebot.registry.list()) do
		codebot.runtime.stop(a.id); if a.deployed then codebot.item.pack(a.id) end; codebot.registry.delete(a.id)
	end
	for x = 4, 10 do for y = 6, 11 do for z = 4, 10 do core.remove_node(vector.new(x, y, z)) end end end
	local a = assert(codebot.registry.create(owner, HOME, 0)); a.program = prog(...); codebot.registry.touch(a.id, true)
	return a
end

-- The window of one player, used like a person would use it.
local function window(p)
	local name, w = p:get_player_name(), {}
	function w.session() return codebot.editor.session(name) end
	function w.form() return F.read(codebot.editor.formspec(name)) end
	function w.find(action, match)
		local found
		for n, t in pairs(w.session().targets) do
			local same = t.action == action
			for k, v in pairs(match or {}) do if t[k] ~= v then same = false end end
			if same and (not found or n < found) then found = n end
		end
		if not found then return nil end
		for _, e in ipairs(w.form().elements) do if e.name == found then return found, e end end
		error("target " .. found .. " is not in the form", 2)
	end
	-- Everything the client would send along with a button: the content of all text fields.
	function w.typed()
		local f = {}
		for _, e in ipairs(w.form().elements) do if e.type == "field" or e.type == "textarea" then f[e.name] = e.value end end
		for k, v in pairs(w.pending or {}) do f[k] = v end
		w.pending = nil
		return f
	end
	function w.send(fields) return codebot.editor.handle(p.ref, FORM, fields) end
	function w.click(action, match)
		pace(14) -- before looking for the element, because the form can change while waiting
		local n = w.find(action, match); if not n then error(("no element for %s %s"):format(action, dump(match or {})), 2) end
		local f = w.typed(); f[n] = "x"; w.send(f)
	end
	-- The Close button is a button_exit: the client sends all fields and quit.
	function w.close()
		local n, e = w.find("close"); eq(e and e.type, "button_exit"); local f = w.typed(); f[n] = "x"; f.quit = "true"; w.send(f)
	end
	-- Types into a field without pressing anything yet.
	function w.type(match, value, action)
		local n, e = w.find(action, match); if not n then error("no input for " .. dump(match), 2) end
		ok(e.type == "field" or e.type == "textarea", "a text input"); w.pending = w.pending or {}; w.pending[n] = value
	end
	return w
end
local function types(list) local out = {}; for i, n in ipairs(list) do out[i] = n.type end; return table.concat(out, " ") end

test("editor: who may open it", function()
	local a = agent("ann"); local ann, bob, admin = player("ann"), player("bob"), player("admin"); admin.admin = true
	online({ann, bob, admin}, function()
		ok(codebot.editor.open("ann", a.id)); eq(shown.ann.form, FORM); ok(codebot.editor.session("ann"))
		local r, why = codebot.editor.open("bob", a.id); eq(r, false); ok(#why > 0); eq(codebot.editor.session("bob"), nil)
		ok(codebot.editor.open("admin", a.id))
		eq((codebot.editor.open("ann", "nope")), false); eq((codebot.editor.open("nobody", a.id)), false)
		codebot.editor.close("ann"); ann.where = vector.offset(HOME, 20, 0, 0); eq((codebot.editor.open("ann", a.id)), false, "too far away")
		codebot.entity.check_all(); local o = codebot.entity.object(a.id); ann.where = HOME
		o:get_luaentity():on_rightclick(ann.ref); ok(codebot.editor.session("ann"), "right click"); eq(codebot.editor.session("ann").tab, "web", "blocks first")
		o:get_luaentity():on_rightclick(bob.ref); eq(codebot.editor.session("bob"), nil); ok((bob.chat or ""):find("ann", 1, true), "tells the owner")
	end)
end)

test("editor: the form is only resent when something changed", function()
	local a = agent("ann", N("wait", nil, {sec = 60})); local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id); local w = window(ann); T.wait(0.5); local c = shown.ann.count
		T.wait(2.5); eq(shown.ann.count, c, "idle"); w.click("run"); codebot.runtime.tick(a.id, 0.1); T.wait(1.5); c = shown.ann.count
		T.wait(2.5); eq(shown.ann.count, c, "waiting on one block")
	end)
end)

test("editor: run, stop and errors", function()
	local a = agent("ann", N("wait", nil, {sec = 60})); local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id); local w = window(ann)
		no(w.find("stop")); w.click("run"); eq(codebot.runtime.status(a.id), "running"); ok(w.find("stop"), "Stop instead of Run"); w.click("stop"); eq(codebot.runtime.status(a.id), "idle")
		a.program = prog(N("set_var", nil, {value = N("arith", {op = "/"}, {a = 1, b = 0})})); codebot.registry.touch(a.id, true)
		codebot.editor.open("ann", a.id); w.click("run"); codebot.runtime.tick(a.id, 1); T.wait(1.5); eq(codebot.runtime.status(a.id), "error")
		local function check(what) local m = w.session().message; ok(#m > 0, what); no(F.plain(m):find("body.", 1, true), "no internal path") end
		check("while it is open"); codebot.editor.close("ann"); codebot.editor.open("ann", a.id); check("when opening")
	end)
end)

test("editor: too many events are dropped", function()
	local a = agent("ann"); local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id, "settings"); local w = window(ann); local n = 0
		local function friend() n = n + 1; codebot.editor.handle(ann.ref, FORM, {[w.find("input", {type = "friend"})] = "friend" .. n, [w.find("add_friend")] = "x"}) end
		for _ = 1, 30 do friend() end; ok(#a.friends > 0 and #a.friends <= 20, #a.friends .. " of 30 events in one step"); a.friends = {}
		T.wait(1.2); local start, sent = core.get_us_time(), 0
		for _ = 1, 3 do for _ = 1, 10 do friend(); sent = sent + 1 end; T.wait(0.1) end; local took = (core.get_us_time() - start) / 1e6 -- a slow machine may need more than a second
		ok(#a.friends <= 20 * math.ceil(took) and (took >= 1 or #a.friends < sent), ("%d of %d events in %.1f s"):format(#a.friends, sent, took)); a.friends = {}
		T.wait(1.2); friend(); eq(#a.friends, 1, "works again later"); events = 14
	end)
end)

test("editor: Enter keeps the focus, closing keeps typed text", function()
	local a = agent("ann", N("wait", nil, {sec = 60})); local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id, "settings"); local w = window(ann); w.type({type = "name"}, "Digger", "input")
		local f = w.typed(); f.key_enter = "true"; f.key_enter_field = w.find("input", {type = "name"}); w.send(f)
		eq(a.name, "Digger"); local t = w.session().targets[w.form().focus or ""]; eq({t and t.action, t and t.type}, {"input", "name"})
		w.type({type = "name"}, "Miner", "input"); w.close(); eq({a.name, codebot.editor.session("ann")}, {"Miner"}, "the Close button")
		codebot.editor.open("ann", a.id); w.send({quit = "true"}); eq(codebot.editor.session("ann"), nil, "Escape")
	end)
end)

test("editor: settings are not disturbed by others", function()
	local a = agent("ann", N("move")); local ann, admin = player("ann"), player("admin"); admin.admin = true
	online({ann, admin}, function()
		codebot.editor.open("ann", a.id, "settings"); local w = window(ann); T.wait(1.5); local c = shown.ann.count
		w.type({type = "friend"}, "bob", "input"); local f = w.typed(); f[w.find("add_friend")] = "x"
		a.program = prog(N("dig")); codebot.registry.touch(a.id, true); T.wait(1.6); eq(shown.ann.count, c, "typed text stays"); w.send(f); eq(a.friends, {"bob"}, "the button still works")
		-- An old agent name must not undo a rename by someone else.
		f = w.typed(); f[w.find("tab", {type = "settings"})] = "x"
		codebot.editor.open("admin", a.id, "settings"); local v = window(admin); v.type({type = "name"}, "New", "input"); v.click("rename"); eq(a.name, "New"); w.send(f); w.send(f); eq(a.name, "New", "not renamed back")
	end)
end)

test("editor: names with an at sign", function()
	local a = agent("ann", N("set_var", {name = "a@1"})); local ann = player("ann")
	online({ann}, function() for _, x in ipairs({"bot@1", "@2"}) do a.name = x; a.friends = {x}; for _, t in ipairs({"web", "settings"}) do codebot.editor.open("ann", a.id, t); window(ann).form() end end end)
end)

test("editor: scrollbars", function()
	local a = agent("ann"); for i = 1, 32 do a.friends[i] = "friend" .. i end; local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id, "settings"); local w = window(ann)
		local function bars() local out = {}; for _, e in ipairs(w.form().elements) do if e.type == "scrollbar" then out[#out + 1] = e end end; return out end
		local list = bars(); ok(#list >= 1)
		for i, e in ipairs(list) do
			ok(e.max < 1000, "the range fits the content: " .. e.max); local count, at = shown.ann.count, math.min(3, e.max)
			codebot.editor.handle(ann.ref, FORM, {[e.name] = "CHG:" .. at}); eq(shown.ann.count, count, "no new form while dragging"); w.click("tab", {type = "settings"}); eq(tonumber(bars()[i].value), at, "kept")
			for _, v in ipairs({"CHG:nan", "CHG:-5", "CHG:99999999", "CHG:", "VAL:x", "CHG:1e9"}) do
				T.wait(0.1); codebot.editor.handle(ann.ref, FORM, {[e.name] = v}); w.click("tab", {type = "settings"}); local now = tonumber(bars()[i].value); ok(now and now >= 0 and now <= e.max, v)
			end
		end
	end)
end)

test("editor: the form is tidy", function()
	local a = agent("ann", N("say", nil, {text = "]button[0,0;9,9;evil;" .. ("long;"):rep(40)})); a.name = "]button[0,0;9,9;evil;W" .. ("W"):rep(9); a.friends = {"a;b]", ("W"):rep(20)}; local ann = player("ann")
	local old_info, old_player, k = core.get_player_window_information, core.get_player_information, 1
	online({ann}, function()
		local w = window(ann)
		local function check(what)
			local form = w.form(); local targets = w.session().targets; local bad = F.problems(form); eq(#bad, 0, what .. ": " .. table.concat(bad, "; "):sub(1, 900))
			bad = F.text_problems(form, k); eq(#bad, 0, what .. ": " .. table.concat(bad, "; "):sub(1, 900)); ok(#codebot.editor.formspec("ann") < 65536, what .. " is too large")
			for _, e in ipairs(form.elements) do
				if e.type == "field" then ok(form.stays and form.stays[e.name], what .. ": Enter closes the window") end
				no(e.name == "evil", "injected element"); if e.name and F.INTERACTIVE[e.type] and e.type ~= "scrollbar" then ok(targets[e.name], "unknown element " .. e.name) end
			end
		end
		local good, err = pcall(function()
			for _, size in ipairs({{1024, 600, 1, 1.28}, {2560, 1440, 1, 0.62}, {1920, 1080, 2, 1.43}}) do for _, lang in ipairs({"en", "ru"}) do for _, url in ipairs({"", "https://example.org/"}) do
				core.get_player_window_information = function() return {size = {x = size[1], y = size[2]}, real_gui_scaling = size[3], max_formspec_size = {x = 20, y = 13}} end
				core.get_player_information = function() return {lang_code = lang} end; k = size[4]; codebot.settings.editor_url = url; codebot.editor.open("ann", a.id)
				for _, t in ipairs({"inventory", "settings", "web"}) do w.click("tab", {type = t}); check(table.concat({t, lang, size[1], url}, " ")) end
				w.click("run"); check("running " .. lang); codebot.runtime.stop(a.id)
			end end end
		end)
		core.get_player_window_information, core.get_player_information, codebot.settings.editor_url = old_info, old_player, ""; ok(good, tostring(err))
	end)
end)

test("editor: hostile input", function()
	local a = agent("ann", N("move")); local ann, bob = player("ann"), player("bob")
	online({ann, bob}, function()
		local h = codebot.editor.handle
		eq(h(ann.ref, "other:form", {quit = "true"}) and true or false, false, "not our form")
		h(ann.ref, FORM, {run = "x"}); h(bob.ref, FORM, {web_load = "x"}); eq(codebot.runtime.status(a.id), "idle")
		codebot.editor.open("ann", a.id); local w = window(ann); local names = {}
		for n in pairs(w.session().targets) do names[#names + 1] = n; no(n:find("body", 1, true), "no paths in names: " .. n) end
		for _, v in ipairs({"", "x", ("9"):rep(1e5), "\0\1\27", "\255\254", "-1", "nan", "CHG:99999", "CHG:-1", "body.1.body.1"}) do
			local all = {}; for _, n in ipairs(names) do all[n] = v end
			for _, n in ipairs({"__index", "body.1", "undo", v}) do all[n] = v end
			all.run = nil; h(ann.ref, FORM, all); ok(P.validate(a.program)); F.read(codebot.editor.formspec("ann") or "size[1,1]")
			codebot.runtime.stop(a.id); if not a.deployed then _, a = codebot.item.place((function() local s = ItemStack("codebot:agent"); s:get_meta():set_string("codebot_id", a.id); return s end)(), "ann", HOME, 0) end
			codebot.editor.open("ann", a.id)
		end
		-- Rights are checked at every event.
		T.wait(1.1); events = 0
		w.click("tab", {type = "settings"}); local n = w.find("rename"); local field = w.find("input", {type = "name"}); local name = a.name
		a.owner = "carl"; w.send({[n] = "x", [field] = "evil"}); eq(a.name, name, "no longer the owner"); eq(codebot.editor.session("ann"), nil); a.owner = "ann"
		codebot.editor.open("ann", a.id, "settings"); n, field = w.find("rename"), w.find("input", {type = "name"}); ann.where = vector.offset(HOME, 30, 0, 0); w.send({[n] = "x", [field] = "evil"}); eq(a.name, name, "too far")
		eq(codebot.editor.session("ann"), nil, "closed")
	end)
end)

test("editor: closes when the agent goes", function()
	local a = agent("ann"); local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id); codebot.item.pack(a.id); T.wait(1.5); eq(codebot.editor.session("ann"), nil); eq(shown.ann, nil)
		a = agent("ann"); codebot.editor.open("ann", a.id); ann.where = vector.offset(HOME, 30, 0, 0); T.wait(1.5); eq(codebot.editor.session("ann"), nil, "walked away")
		ann.where = HOME; codebot.editor.open("ann", a.id); codebot.editor.handle(ann.ref, FORM, {quit = "true"}); eq(codebot.editor.session("ann"), nil, "closed by the player")
	end)
end)

test("editor: inventory and settings", function()
	local a = agent("ann"); local ann, admin = player("ann"), player("admin"); admin.admin = true
	online({ann, admin}, function()
		codebot.editor.open("ann", a.id, "inventory"); local w = window(ann)
		local function lists(win) local out = {}; for _, e in ipairs(win.form().elements) do if e.type == "list" then out[#out + 1] = e.args[1] .. ";" .. e.args[2] end end return out end
		eq(lists(w)[1], "detached:codebot:agent_" .. a.id .. ";main"); ok(#lists(w) >= 2, "and the player's")
		codebot.editor.open("admin", a.id, "inventory"); for _, l in ipairs(lists(window(admin))) do no(l:find("codebot:agent_", 1, true), "only the owner gets the slots") end
		w.click("tab", {type = "settings"}); w.type({type = "name"}, "Digger; [1]", "input"); w.click("rename"); eq(a.name, "Digger; [1]")
		w.type({type = "name"}, ("x"):rep(99), "input"); w.click("rename"); ok(#a.name <= 32); ok(#w.session().message > 0, "an invalid name gives a message")
		w.type({type = "friend"}, "bob", "input"); w.click("add_friend"); w.type({type = "friend"}, "bob", "input"); w.click("add_friend"); eq(a.friends, {"bob"}, "once")
		for _, junk in ipairs({"", "a b", ("x"):rep(50), "ann", "\0"}) do w.type({type = "friend"}, junk, "input"); w.click("add_friend"); eq(a.friends, {"bob"}, junk) end
		w.click("remove_friend", {type = "bob"}); eq(a.friends, {})
		w.click("tab", {type = "inventory"}); ann.inv:set_list("main", {"mcl_core:dirt 64", "mcl_core:dirt 64", "mcl_core:dirt 64", "mcl_core:dirt 64"})
		w.click("pickup"); ok(a.deployed, "no room"); ann.inv:set_stack("main", 2, ""); w.click("pickup"); eq(a.deployed, false)
		eq(ann.inv:get_stack("main", 2):get_meta():get_string("codebot_id"), a.id)
	end)
end)

test("editor: inventory is ready when the inventory tab is sent", function()
	local a = agent("ann"); a.inventory = {[1] = "mcl_core:dirt 4"}; local ann, admin, bob = player("ann"), player("admin"), player("bob"); admin.admin = true
	local function name_of(id) return "codebot:agent_" .. id end
	local function detached(id) return core.get_inventory({type = "detached", name = name_of(id)}) end
	local function lists(w)
		local names, rings = {}, {}
		for _, e in ipairs(w.form().elements) do
			if e.type == "list" then names[#names + 1] = e.args[1] .. ";" .. e.args[2] end
			if e.type == "listring" then rings[#rings + 1] = e.args[1] .. ";" .. e.args[2] end
		end
		return names, rings
	end
	local function check_owner(w, id, what)
		local names, rings = lists(w); local agent = "detached:" .. name_of(id) .. ";main"
		eq(names, {agent, "current_player;main"}, what .. ": list names")
		eq(rings, {agent, "current_player;main"}, what .. ": listrings")
	end
	online({ann, admin}, function()
		no(detached(a.id), "no inventory before the owner opens it")
		ok(codebot.editor.open("admin", a.id, "inventory"))
		local names, rings = lists(window(admin)); eq({#names, #rings}, {0, 0}, "a non-owner gets no lists or listrings")
		local t = {}; for _, e in ipairs(window(admin).form().elements) do if e.label then t[#t + 1] = F.plain(e.label) end end
		t = table.concat(t, " "):lower(); ok(t:find("owner", 1, true) or t:find("владельц", 1, true), "a non-owner gets the note")
		no(detached(a.id), "a non-owner does not create the detached inventory")
	end)
	online({ann}, function()
		no(detached(a.id), "still no inventory before the owner")
		ok(codebot.editor.open("ann", a.id, "inventory"))
		local inv = detached(a.id); ok(inv, "inventory exists when the inventory form is sent")
		eq(inv:get_location(), {type = "detached", name = name_of(a.id)}, "actual detached inventory")
		eq(inv:get_size("main"), 27, "27 slots")
		local s = inv:get_stack("main", 1); eq({s:get_name(), s:get_count()}, {"mcl_core:dirt", 4}, "saved contents")
		local w = window(ann); check_owner(w, a.id, "direct")
		local cb = core.detached_inventories[name_of(a.id)]; ok(cb, "detached inventory callbacks")
		eq(cb.allow_take(nil, "main", 1, ItemStack("mcl_core:dirt 1"), ann.ref), 1, "the owner may take")
		eq(cb.allow_put(nil, "main", 1, ItemStack("mcl_core:dirt 1"), ann.ref), 1, "the owner may put")
		eq(cb.allow_take(nil, "main", 1, ItemStack("mcl_core:dirt 1"), bob.ref), 0, "another player may not take")
		eq(cb.allow_put(nil, "main", 1, ItemStack("mcl_core:dirt 1"), bob.ref), 0, "another player may not put")
		ann.where = vector.offset(HOME, 20, 0, 0)
		eq(cb.allow_take(nil, "main", 1, ItemStack("mcl_core:dirt 1"), ann.ref), 0, "the owner too far away may not take")
		eq(cb.allow_put(nil, "main", 1, ItemStack("mcl_core:dirt 1"), ann.ref), 0, "the owner too far away may not put")
		eq(codebot.editor.open("ann", a.id, "inventory"), false, "too far away")
		ann.where = HOME
		inv:set_stack("main", 1, "mcl_core:stone 2"); w.click("tab", {type = "settings"}); w.click("tab", {type = "inventory"})
		inv = detached(a.id); ok(inv, "inventory remains after switching tabs")
		s = inv:get_stack("main", 1); eq({s:get_name(), s:get_count()}, {"mcl_core:stone", 2}, "contents stay after switching tabs")
		check_owner(w, a.id, "after tabs")
	end)
	a = agent("ann"); ann.where = HOME
	online({ann}, function()
		no(detached(a.id), "no inventory before the inventory tab")
		ok(codebot.editor.open("ann", a.id)); local w = window(ann)
		no(detached(a.id), "the Blocks tab alone does not create the inventory")
		w.click("tab", {type = "inventory"})
		local inv = detached(a.id); ok(inv, "inventory exists when the inventory tab is switched to")
		eq(inv:get_size("main"), 27, "27 slots via the tab entry")
		check_owner(w, a.id, "tab entry")
	end)
end)

test("editor: gravity setting", function()
	local a = agent("ann", N("wait", nil, {sec = 60})); local ann, admin = player("ann"), player("admin"); admin.admin = true
	local b = assert(codebot.registry.create("ann", vector.offset(HOME, 1, 0, 0), 0)); b.program = prog(N("wait", nil, {sec = 60}))
	local old, old_win = core.get_player_information, core.get_player_window_information
	local G = {
		en = {off = "gravity: off", on = "gravity: on", on_btn = "turn gravity on", off_btn = "turn gravity off", word = "gravity"},
		ru = {off = "Гравитация: выключена", on = "Гравитация: включена", on_btn = "Включить гравитацию", off_btn = "Выключить гравитацию", word = "Гравитация"},
	}
	local C = {
		en = {off = "Gravity: off", on = "Gravity: on", on_btn = "On", off_btn = "Off"},
		ru = {off = "Гравитация: выкл.", on = "Гравитация: вкл.", on_btn = "Вкл.", off_btn = "Выкл."},
	}
	local function labels(w)
		local parts = {}
		for _, e in ipairs(w.form().elements) do if e.label then parts[#parts + 1] = F.plain(e.label) end end
		return table.concat(parts, "\n"):lower()
	end
	local function has(w, s) return labels(w):find(s:lower(), 1, true) ~= nil end
	local function exact(w, s)
		for _, e in ipairs(w.form().elements) do if e.label and F.plain(e.label) == s then return true end end
		return false
	end
	local good, err = pcall(function()
		online({ann, admin}, function()
			for _, lang in ipairs({"en", "ru"}) do
				core.get_player_information = function() return {lang_code = lang} end
				local L = G[lang]
				a.gravity = false; b.gravity = false
				if not a.vm then ok(codebot.runtime.start(a.id)) end
				local vm = a.vm
				codebot.editor.open("ann", a.id, "settings"); local w = window(ann)
				ok(has(w, L.off), lang .. ": shows the gravity off label"); no(has(w, L.on), lang .. ": not on while off")
				ok(w.find("gravity", {type = "on"}), lang .. ": offers the explicit on action"); no(w.find("gravity", {type = "off"}), lang .. ": no off action")
				ok(has(w, L.on_btn), lang .. ": names the on action")
				local original_name = a.name
				w.type({type = "name"}, ("x"):rep(99), "input")
				w.click("gravity", {type = "on"})
				eq(a.name, original_name, lang .. ": an invalid name is not applied")
				ok(#w.session().message > 0, lang .. ": the name error stays visible after the gravity action")
				eq(a.gravity, true, lang .. ": gravity turned on with the rejected name"); eq(b.gravity, false, lang .. ": the other agent stays off")
				eq({codebot.runtime.status(a.id), a.vm == vm}, {"running", true}, lang .. ": the program keeps running in the same VM")
				ok(has(w, L.on), lang .. ": shows gravity on"); no(has(w, L.off), lang .. ": off label gone")
				ok(w.find("gravity", {type = "off"}), lang .. ": offers the explicit off action"); no(w.find("gravity", {type = "on"}), lang .. ": no on action")
				ok(has(w, L.off_btn), lang .. ": names the off action")
				w.click("gravity", {type = "off"})
				eq(a.gravity, false, lang .. ": gravity turned off"); eq({codebot.runtime.status(a.id), a.vm == vm}, {"running", true}, lang .. ": still running")
				core.get_player_window_information = function() return {size = {x = 1280, y = 720}, real_gui_scaling = 2, max_formspec_size = {x = 20, y = 13}} end
				codebot.editor.open("ann", a.id, "settings"); w = window(ann)
				local S = C[lang]
				ok(exact(w, S.off), lang .. " at scale 2: full compact off state is visible")
				local n, e = w.find("gravity", {type = "on"}); ok(n, lang .. " at scale 2: the on action is offered")
				eq(F.plain(e.label), S.on_btn, lang .. " at scale 2: the on action text fits")
				eq(table.concat(F.problems(w.form()), "; "), "", lang .. " at scale 2: layout")
				eq(table.concat(F.text_problems(w.form(), 2), "; "), "", lang .. " at scale 2: text fits")
				w.click("gravity", {type = "on"}); eq(a.gravity, true, lang .. " at scale 2: gravity turned on")
				ok(exact(w, S.on), lang .. " at scale 2: full compact on state is visible")
				n, e = w.find("gravity", {type = "off"}); ok(n, lang .. " at scale 2: the off action is offered")
				eq(F.plain(e.label), S.off_btn, lang .. " at scale 2: the off action text fits")
				eq(table.concat(F.text_problems(w.form(), 2), "; "), "", lang .. " at scale 2: on text fits")
				w.click("gravity", {type = "off"}); eq(a.gravity, false, lang .. " at scale 2: gravity turned off")
				core.get_player_window_information = old_win
				codebot.editor.open("ann", b.id, "settings"); local wb = window(ann)
				ok(has(wb, L.off), lang .. ": the second agent shows its own off state")
				wb.click("gravity", {type = "on"}); eq({b.gravity, a.gravity}, {true, false}, lang .. ": the second agent changes independently")
				codebot.editor.open("admin", a.id, "settings"); local wa = window(admin)
				no(wa.find("gravity", {type = "on"}), lang .. ": a non-owner gets no on action")
				no(wa.find("gravity", {type = "off"}), lang .. ": a non-owner gets no off action")
				no(has(wa, L.word), lang .. ": a non-owner sees no gravity control")
				eq(a.gravity, false, lang .. ": a non-owner changes nothing")
			end
		end)
	end)
	core.get_player_information, core.get_player_window_information = old, old_win; if a.vm then codebot.runtime.stop(a.id) end; if b.vm then codebot.runtime.stop(b.id) end; ok(good, err)
end)

test("editor: typing is not disturbed by a running program", function()
	local a = agent("ann", N("forever", nil, nil, {N("wait", nil, {sec = 0.2}), N("turn")})); a.selected = 1; local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id); local w = window(ann); w.click("run"); w.click("tab", {type = "settings"}); T.wait(1.5); local c = shown.ann.count
		T.wait(3); eq(shown.ann.count, c, "settings"); w.click("tab", {type = "inventory"}); T.wait(1.5); c = shown.ann.count; T.wait(3); eq(shown.ann.count, c, "inventory")
		w.click("tab", {type = "web"}); T.wait(1.5); c = shown.ann.count; T.wait(3); eq(shown.ann.count, c, "blocks"); codebot.runtime.stop(a.id)
		w.click("tab", {type = "inventory"})
		local function marks(slot)
			local list, n = nil, 0
			for _, e in ipairs(w.form().elements) do if e.type == "list" and e.args[1]:find("codebot:agent_", 1, true) then list = e end end
			for _, e in ipairs(w.form().elements) do
				if (e.type == "box" or e.type == "image") and e.w < 2 and math.abs(e.x - list.x - (slot - 1) * 1.25) < 0.2 and math.abs(e.y - list.y) < 0.2 then n = n + 1 end
			end
			return n
		end
		eq({marks(1) > 0, marks(5) > 0}, {true, false}, "selected slot"); a.selected = 5; w.click("tab", {type = "inventory"}); eq({marks(1) > 0, marks(5) > 0}, {false, true}, "selected slot")
	end)
end)

test("editor: settings and pick up while running", function()
	local a = agent("ann", N("wait", nil, {sec = 60})); local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id); local w = window(ann); w.click("run"); w.click("tab", {type = "settings"})
		w.type({type = "friend"}, "bob", "input"); w.click("add_friend"); eq(a.friends, {"bob"}, "a guard must not need a stop to learn a friend")
		w.type({type = "name"}, "Guard", "input"); w.click("rename"); eq(a.name, "Guard"); w.click("remove_friend", {type = "bob"}); eq(a.friends, {})
		w.type({type = "name"}, "Guard 2", "input"); w.close(); eq(a.name, "Guard 2", "typed, then closed")
		codebot.editor.open("ann", a.id); w = window(ann)
		eq(codebot.runtime.status(a.id), "running"); w.click("tab", {type = "inventory"}); w.click("pickup"); eq(a.deployed, false)
	end)
end)

test("editor: choosing a skin", function()
	local a = agent("ann", N("wait", nil, {sec = 60})); local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id); local w = window(ann); w.click("run"); w.click("tab", {type = "settings"}); local names = codebot.skins.list()
		for _, n in ipairs({names[1], names[2], names[4], names[#names]}) do ok(w.find("skin", {type = n}), n) end
		local function preview() for _, e in ipairs(w.form().elements) do if e.type == "model" then return e.args[5] end end end
		w.click("skin", {type = names[4]}); eq(a.skin, names[4], "also while running"); ok((preview() or ""):find(codebot.skins.get(names[4]).texture, 1, true), "preview: " .. tostring(preview()))
		eq(codebot.runtime.status(a.id), "running"); ok(preview():find(",blank.png,blank.png", 1, true), "all parts of the model need a texture")
		-- Other mods may add many skins.
		local old_list, old_get = codebot.skins.list, codebot.skins.get; local many = old_list(); for i = 1, 60 do many[#many + 1] = "many" .. i end
		codebot.skins.list = function() return table.copy(many) end
		codebot.skins.get = function(n) return old_get(n) or type(n) == "string" and n:find("^many") and {description = "Skin with a rather long name " .. n, texture = "blank.png"} or nil end
		local good, err = pcall(function() w.click("tab", {type = "settings"}); ok(w.find("skin", {type = "many60"}), "reachable"); eq(F.problems(w.form()), {}) end)
		codebot.skins.list, codebot.skins.get = old_list, old_get; ok(good, tostring(err))
	end)
end)

test("editor: closing always works", function()
	local a = agent("ann"); local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id); for _ = 1, 100 do codebot.editor.handle(ann.ref, FORM, {x = "y"}) end
		codebot.editor.handle(ann.ref, FORM, {quit = "true"}); eq(codebot.editor.session("ann"), nil)
	end)
end)

-- The tab for the web editor (spec 7.5) --------------------------------------------------

local function code_of(...) return codebot.share.encode(prog(...)) end
test("editor: blocks tab, link and code", function()
	local a = agent("ann", N("dig")); local ann = player("ann"); a.name = "Бот 1"
	online({ann}, function()
		ok(codebot.editor.open("ann", a.id)); local w = window(ann); eq(w.session().tab, "web"); no(w.find("open_web"), "no address"); no(w.find("former"), "nothing loaded yet")
		local tabs = {}; for _, t in pairs(w.session().targets) do if t.action == "tab" then tabs[#tabs + 1] = t.type end end; table.sort(tabs); eq(tabs, {"inventory", "settings", "web"}); codebot.editor.open("ann", a.id, "program"); eq(w.session().tab, "web")
		local shows_path = false; for _, e in ipairs(w.form().elements) do if e.label and F.plain(e.label):find("web/index.html", 1, true) then shows_path = true end end; ok(shows_path, "says where the page is")
		local _, e = w.find("web_code"); eq(e.value, codebot.share.encode(a.program))
		codebot.settings.editor_url = "https://example.org/edit/"
		local good, err = pcall(function()
			w.click("tab", {type = "web"}); _, e = w.find("open_web"); eq({e.type, e.url}, {"button_url", codebot.share.link("https://example.org/edit/", codebot.share.encode(a.program), "en", "Бот 1")})
			w.click("open_web"); ok(codebot.editor.session("ann"), "stays open")
			local many = {}; for i = 1, 300 do many[i] = N("say", nil, {text = core.sha1("t" .. i)}) end; a.program = prog(unpack(many)); codebot.registry.touch(a.id, true)
			w.click("tab", {type = "web"}); _, e = w.find("open_web"); eq(e.url, "https://example.org/edit/", "too long for a link"); ok(#codebot.editor.formspec("ann") < 65536)
		end)
		codebot.settings.editor_url = ""; ok(good, err)
	end)
end)

test("editor: blocks tab, loading", function()
	local a = agent("ann", N("dig")); local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id); local w = window(ann)
		local function paste(s) T.wait(1.1); w.type({}, s, "web_paste") end -- at most one load per second
		paste(code_of(N("move"), N("repeat", nil, nil, {N("say")}))); w.click("web_load"); eq(types(a.program.body), "move repeat"); eq(types(a.program.body[2].body), "say"); ok(w.session().message:find("3"), w.session().message)
		eq(w.session().tab, "web"); local _, e = w.find("web_paste"); eq(e.value, "", "empty again"); _, e = w.find("web_code"); eq(e.value, codebot.share.encode(a.program), "the new code")
		for _, junk in ipairs({"", "nonsense", "codebot1.AAAA", '{"version":1,"body":[{"type":"evil"}]}', ("x"):rep(300000)}) do
			w.session().message = ""; paste(junk); w.click("web_load"); eq(types(a.program.body), "move repeat", "unchanged"); ok(#w.session().message > 0, "a message")
		end
		_, e = w.find("web_paste"); eq(e.value, "", "long text is not sent back"); ok(#codebot.editor.formspec("ann") < 65536)
		paste(code_of(N("stop"))); w.click("web_load"); paste(""); w.click("web_load"); w.type({}, code_of(N("collect")), "web_paste"); w.click("web_load"); eq(types(a.program.body), "stop", "two loads within a second")
		_, e = w.find("web_paste"); eq(e.value, code_of(N("collect")), "the text stays"); T.wait(1.1); w.click("web_load"); eq(types(a.program.body), "collect")
		paste(code_of(N("move"), N("repeat", nil, nil, {N("say")}))); w.click("web_load"); T.wait(1.1)
		-- Only the button and Enter load. What is in the field stays there.
		local code = code_of(N("come")); w.type({}, code, "web_code"); w.click("tab", {type = "web"}); eq(types(a.program.body), "move repeat", "the code is only shown")
		paste(code); w.click("tab", {type = "web"}); eq(types(a.program.body), "move repeat"); _, e = w.find("web_paste"); eq(e.value, code, "still there")
		pace(14); local f = w.typed(); f.key_enter_field = w.find("web_paste"); f.key_enter = "true"; w.send(f); eq(types(a.program.body), "come", "Enter")
		w.click("former"); eq(types(a.program.body), "move repeat", "the former program"); w.click("former"); eq(types(a.program.body), "come", "and back"); w.close()
		codebot.editor.open("ann", a.id); w = window(ann); local n = w.find("former"); w.send({[n] = "x"}); w.send({[n] = "x"}); eq(types(a.program.body), "move repeat", "also after closing the window, and a double click counts once")
		-- A running program may not be replaced, and the window says so.
		w.click("tab", {type = "web"}); local paste_name, load_name = w.find("web_paste"), w.find("web_load"); w.click("tab", {type = "web"}); T.wait(1.1); pace(14); w.send({[paste_name] = code, [load_name] = "x"}); eq(types(a.program.body), "come")
		a.program = prog(N("wait", nil, {sec = 30})); codebot.registry.touch(a.id, true); w.click("tab", {type = "web"}); local former = w.find("former"); w.click("run"); eq(codebot.runtime.status(a.id), "running"); no(w.find("web_load"), "no button while running"); no(w.find("former")); w.send({[former] = "x"}); eq(types(a.program.body), "wait", "former, while running"); no(w.find("web_paste"))
		local says = false; for _, el in ipairs(w.form().elements) do if el.label and F.plain(el.label):find("Read-only", 1, true) then says = true end end; ok(says, "says why"); T.wait(1.1); pace(14)
		w.send({[paste_name] = code, [load_name] = "x"}); eq(types(a.program.body), "wait", "while running"); codebot.runtime.stop(a.id)
		ann.where = vector.offset(HOME, 30, 0, 0); T.wait(1.1); pace(14); w.send({[paste_name] = code, [load_name] = "x"}); eq(types(a.program.body), "wait", "too far away"); ann.where = HOME
	end)
	codebot.registry.save_dirty(); codebot.registry.reload(); eq(types(codebot.registry.get(a.id).program.body), "wait", "saved")
	-- Somebody else changed the program, and this window does not know yet.
	a = agent("ann", N("dig")); local admin = player("admin"); admin.admin = true
	online({ann, admin}, function()
		codebot.editor.open("ann", a.id); local w = window(ann); T.wait(1.1); w.type({}, code_of(N("come")), "web_paste"); a.program = prog(N("turn")); codebot.registry.touch(a.id, true)
		w.click("web_load"); eq(types(a.program.body), "turn", "refused once"); ok(#w.session().message > 0); local _, e = w.find("web_paste"); eq(e.value, code_of(N("come")), "the text stays"); T.wait(1.1); w.click("web_load"); eq(types(a.program.body), "come")
		T.wait(1.6); a.program = prog(N("dig")); codebot.registry.touch(a.id, true); w.session().message = ""; w.click("former"); eq(types(a.program.body), "dig", "former, refused once"); ok(#w.session().message > 0); T.wait(1.1); w.click("former"); eq(types(a.program.body), "turn")
	end)
end)

test("editor: blocks tab, a new program has no old error", function()
	local bad = N("set_var", nil, {value = N("arith", {op = "/"}, {a = 1, b = 0})}); local a = agent("ann", bad); local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id); local w = window(ann); local function fail() w.click("run"); codebot.runtime.tick(a.id, 1); eq(codebot.runtime.status(a.id), "error") end
		fail(); T.wait(1.1); w.type({}, code_of(N("say")), "web_paste"); w.click("web_load"); eq({types(a.program.body), codebot.runtime.status(a.id)}, {"say", "idle"}, "after Load"); ok(w.session().message:find("1"))
		codebot.editor.open("ann", a.id); eq(w.session().message, "", "opened again"); w.click("former"); fail(); T.wait(1.6); w.click("former"); eq({types(a.program.body), codebot.runtime.status(a.id)}, {"say", "idle"}, "after Former")
	end)
end)

test("editor: blocks tab, long programs are cheap", function()
	local many = {}; for i = 1, 250 do many[i] = N("say", nil, {text = core.sha1("t" .. i):rep(6)}) end
	local a = agent("ann", unpack(many)); local ann = player("ann"); local real, count = codebot.share.encode, 0
	online({ann}, function()
		codebot.settings.editor_url = "https://example.org/"; codebot.share.encode = function(...) count = count + 1; return real(...) end
		local good, err = pcall(function() codebot.editor.open("ann", a.id); eq(count, 1, "encoded once for one form") end); codebot.settings.editor_url = ""; codebot.share.encode = real; ok(good, err)
		local w, t = window(ann), math.huge; for _ = 1, 6 do pace(14); local n = w.find("tab", {type = "web"}); local s = core.get_us_time(); w.send({[n] = "x"}); t = math.min(t, core.get_us_time() - s) end
		ok(t < 20000, ("one click takes %.1f ms"):format(t / 1000))
	end)
end)

test("editor: the former program goes with its agent", function()
	local a = agent("ann", N("dig")); local ann = player("ann"); local id, old = a.id, setmetatable({a.program}, {__mode = "v"})
	online({ann}, function()
		codebot.editor.open("ann", id); local w = window(ann); T.wait(1.1); w.type({}, code_of(N("come")), "web_paste"); w.click("web_load"); eq(types(a.program.body), "come"); w.close()
	end)
	codebot.item.pack(id); T.wait(1.5); collectgarbage(); collectgarbage(); ok(old[1], "kept while the agent is packed")
	a = nil; codebot.registry.delete(id); T.wait(1.5); collectgarbage(); collectgarbage(); eq(old[1], nil, "deleted")
end)

test("editor: blocks tab, the form is only resent when needed", function()
	local a = agent("ann", N("forever", nil, nil, {N("wait", nil, {sec = 0.1}), N("turn")})); local ann = player("ann")
	online({ann}, function()
		codebot.editor.open("ann", a.id); local w = window(ann); w.click("run"); T.wait(1.5); local c = shown.ann.count; T.wait(2.5); eq(shown.ann.count, c, "while the program runs")
		codebot.runtime.stop(a.id); T.wait(1.5); ok(shown.ann.count > c, "the state changed"); no(w.find("web_load") == nil)
		c = shown.ann.count; a.program = prog(N("come")); codebot.registry.touch(a.id, true); T.wait(1.6); ok(shown.ann.count > c, "somebody else changed the program")
		local _, e = w.find("web_code"); eq(e.value, codebot.share.encode(a.program))
	end)
end)

-- The direct connection: keys and messages (spec 7.6) ------------------------------------
-- Runs fn with these players online and at the address that they have.
local function connected(players, fn)
	local old, single = core.get_player_ip, core.is_singleplayer; local ips = {}; for _, p in ipairs(players) do ips[p:get_player_name()] = p.ip or "127.0.0.1" end
	core.get_player_ip = function(n) return ips[n] end; core.is_singleplayer = function() return false end
	local good, err = pcall(online, players, fn); core.get_player_ip, core.is_singleplayer = old, single; if not good then error(err, 0) end
end
local asked = 0
local function ask(key, what, code)
	asked = asked + 1; if asked > 4 then T.wait(1.2); asked = 1 end
	local text = codebot.link.request(core.write_json({t = key, ["do"] = what, code = code})); eq(type(text), "string"); return assert(core.parse_json(text))
end

test("direct: keys", function()
	local a = agent("ann"); local ann, bob, admin, far = player("ann"), player("bob"), player("admin"), player("far"); admin.admin, far.admin = true, true; far.ip = "192.0.2.7"; admin.ip = "::ffff:127.0.0.1"
	local key, b
	connected({ann, bob, admin, far}, function()
		key = codebot.link.key("ann", a.id); ok(key and key:match("^%x+$") and #key == 32, tostring(key)); eq(codebot.link.key("ann", a.id), key, "the same again")
		local other = codebot.link.key("admin", a.id); ok(other and other ~= key, "another player"); eq(codebot.link.key("far", a.id), nil, "another computer"); eq(codebot.link.key("bob", a.id), nil, "no right"); eq(codebot.link.key("ann", "nope"), nil)
		b = codebot.registry.create("ann", vector.offset(HOME, 1, 0, 1), 0); local kb = codebot.link.key("ann", b.id); ok(kb and kb ~= key, "another agent")
		eq(ask(key, "hello").ok, true); codebot.item.pack(b.id); codebot.registry.delete(b.id); local r = ask(kb, "hello"); eq({r.ok, r.error, r.name, r.state}, {false, "key"}, "deleted agent")
		a.owner = "carl"; r = ask(key, "hello"); eq({r.ok, r.error, r.name, r.state}, {false, "key"}, "right lost"); a.owner = "ann"
	end)
	local r = ask(key, "hello"); eq({r.ok, r.error}, {false, "key"}, "player gone")
	connected({ann}, function()
		eq(ask(key, "hello").ok, true); for _, f in ipairs(core.registered_on_leaveplayers) do local info = core.callback_origins[f]; if info and info.mod == "codebot" then f(ann.ref, false) end end
		r = ask(key, "hello"); eq({r.ok, r.error}, {false, "key"}, "the key ended when the player left"); local new = codebot.link.key("ann", a.id); ok(new and new ~= key, "a new one")
	end)
end)

test("direct: messages to an agent", function()
	local a = agent("ann", N("dig")); a.name = "Бот 1"; local ann = player("ann"); local R, types_now = codebot.runtime, function() return types(a.program.body) end
	connected({ann}, function()
		local key = codebot.link.key("ann", a.id); local r = ask(key, "hello"); eq({r.ok, r.name, r.state, r.blocks, r.code}, {true, "Бот 1", "idle", 1}); eq(ann.chat, nil, "hello is quiet")
		r = ask(key, "get"); eq(r.code, codebot.share.encode(a.program)); eq(ann.chat, nil)
		ann.where = vector.offset(HOME, 100, 0, 0); r = ask(key, "load", code_of(N("move"), N("repeat", nil, nil, {N("say")}))); eq({r.ok, r.blocks, r.state}, {true, 3, "idle"}); ok(r.message:find("3"), r.message); eq(types_now(), "move repeat")
		ok(#(ann.chat or "") > 0, "a chat message"); ann.where = HOME
		r = ask(key, "run", code_of(N("wait", nil, {sec = 60}))); eq({r.ok, r.state}, {true, "running"}); eq(R.status(a.id), "running")
		for _, junk in ipairs({"nonsense", "codebot1.AAAA", ""}) do r = ask(key, "run", junk); eq({r.ok, r.state, r.error}, {false, "running"}, "a bad code stops nothing"); ok(#r.message > 0); eq(types_now(), "wait") end
		eq(ask(key, "load").ok, false, "no code"); eq(R.status(a.id), "running")
		r = ask(key, "load", code_of(N("come"))); eq({r.ok, r.state, types_now()}, {true, "idle", "come"}, "load stops the program"); r = ask(key, "run"); eq({r.ok, r.state, types_now()}, {true, "running", "come"}, "the present program")
		r = ask(key, "stop"); eq({r.ok, r.state}, {true, "idle"}); eq(R.status(a.id), "idle")
		r = ask(key, "run", code_of(N("set_var", nil, {value = N("arith", {op = "/"}, {a = 1, b = 0})}))); eq(r.ok, true); R.tick(a.id, 1); r = ask(key, "hello"); eq({r.ok, r.state}, {true, "error"}); ok(#r.message > 0); no(r.message:find("body.", 1, true) or r.message:find("\27", 1, true), r.message)
		codebot.item.pack(a.id); r = ask(key, "run", code_of(N("stop"))); eq({r.ok, r.error}, {false, "key"}, "packed"); no(types_now() == "stop")
	end)
end)

test("direct: messages and the window", function()
	local a = agent("ann", N("dig")); local ann, admin = player("ann"), player("admin"); admin.admin = true; local S = codebot.settings
	connected({ann, admin}, function()
		codebot.editor.open("ann", a.id); local w = window(ann); local key = codebot.link.key("ann", a.id); local _, e = w.find("open_web"); eq(e and e.type, "button_url")
		eq(e.url, codebot.share.link(("http://127.0.0.1:%s/"):format(core.settings:get("codebot_local_port")), codebot.share.encode(a.program), "en", a.name, key)); ok(e.url:find("&t=" .. key, 1, true)); S.editor_url = "https://example.org/"; w.click("tab", {type = "web"}); _, e = w.find("open_web"); S.editor_url = ""; ok(e.url:find("^http://127%.0%.0%.1:"), "this computer first")
		for _, el in ipairs(w.form().elements) do if el.type == "label" or el.type == "field" then no((tostring(el.label or "") .. tostring(el.value or "")):find(key, 1, true), "the key is not shown") end end
		codebot.editor.open("admin", a.id); local v = window(admin); ann.chat = nil
		ask(key, "load", code_of(N("come"))); T.wait(1.5); _, e = w.find("web_code"); eq(e.value, codebot.share.encode(a.program), "the window shows the new code"); ok(w.session().message:find("1"), "message: " .. w.session().message); eq(ann.chat, nil, "no chat with an open window")
		ok(#v.session().message > 0, "changed elsewhere"); w.click("former"); eq(types(a.program.body), "dig", "the former program")
		ask(key, "run", code_of(N("wait", nil, {sec = 60}))); T.wait(1.5); ok(w.find("stop"), "shows that it runs"); codebot.runtime.stop(a.id)
		local many = {}; for i = 1, 300 do many[i] = N("say", nil, {text = core.sha1("t" .. i)}) end; a.program = prog(unpack(many)); codebot.registry.touch(a.id, true); codebot.editor.open("ann", a.id)
		_, e = w.find("open_web"); no(e.url:find("p=", 1, true), "too long for the link"); ok(e.url:find("t=" .. key, 1, true)); w.form()
	end)
	ann.ip = "192.0.2.7"; connected({ann}, function() codebot.editor.open("ann", a.id); no(window(ann).find("open_web"), "a player elsewhere has no use for it") end)
end)

test("direct: the window is tidy", function()
	local a = agent("ann", N("dig")); local ann = player("ann"); local old, missing = core.get_player_information, codebot.link.permission_missing
	connected({ann}, function()
		local good, err = pcall(function()
			for _, lang in ipairs({"en", "ru"}) do
				core.get_player_information = function() return {lang_code = lang} end
				codebot.editor.open("ann", a.id); local w = window(ann); ok(w.find("web_load"), "a way out, also with a key")
				T.wait(1.1); w.type({}, code_of(N("come")), "web_paste"); w.click("web_load"); ok(w.find("former")); eq(table.concat(F.problems(w.form()), "; "), "", lang); eq(table.concat(F.text_problems(w.form(), 1), "; "), "", lang)
				w.click("run"); eq(table.concat(F.problems(w.form()), "; "), "", lang .. " running"); codebot.runtime.stop(a.id)
				ann.ip = "127.0.0.1"; local key = codebot.link.key; codebot.link.key = function() return nil end; codebot.link.permission_missing = function() return true end
				codebot.editor.open("ann", a.id); codebot.link.key = key; codebot.link.permission_missing = missing
				local hint = false; for _, e in ipairs(w.form().elements) do if e.label and F.plain(e.label):find("README", 1, true) then hint = true end end; ok(hint, "says how to switch it on"); eq(table.concat(F.problems(w.form()), "; "), "", lang .. " hint")
			end
		end)
		core.get_player_information, codebot.link.permission_missing = old, missing; ok(good, err)
	end)
end)

test("direct: hostile messages", function()
	local a = agent("ann", N("dig")); local ann = player("ann")
	connected({ann}, function()
		local key = codebot.link.key("ann", a.id); T.wait(1.2); asked = 0
		for i, s in ipairs({"", "null", "[]", "1", '"x"', "{", "{}", ("["):rep(1e5), ("x"):rep(3e5), '{"t":{}}', '{"t":"' .. key .. '"}', '{"t":"' .. key .. '","do":{}}', '{"t":"' .. key .. '","do":"delete"}', '{"t":"' .. key .. '","do":"load","code":[1]}', '{"t":"__index","do":"hello"}'}) do
			local fine, text = pcall(codebot.link.request, s); ok(fine, i .. ": " .. tostring(text)); local r = core.parse_json(text); eq(r.ok, false, "number " .. i); if i % 4 == 0 then T.wait(1.2) end
		end
		eq(types(a.program.body), "dig"); for _, x in ipairs({5, {}, true}) do ok(pcall(codebot.link.request, x)) end; ok(pcall(codebot.link.request))
		T.wait(1.2); local good, busy = 0, 0; for _ = 1, 30 do local r = core.parse_json(codebot.link.request(core.write_json({t = key, ["do"] = "hello"}))); if r.ok then good = good + 1 elseif r.error == "busy" then busy = busy + 1 end end; eq({good, busy}, {5, 25})
		T.wait(1.2); busy = 0; for i = 1, 60 do if core.parse_json(codebot.link.request('{"t":"' .. ("%032x"):format(i) .. '","do":"hello"}')).error == "busy" then busy = busy + 1 end end; eq(busy, 40, "guessing keys"); asked = 5
		eq(ask(key, "hello").ok, true, "guesses do not lock out the right key")
	end)
end)

-- Other devices (spec 7.7) ------------------------------------------------------------------
-- Runs fn with sharing on, at these own addresses.
local function shared(mode, addresses, players, fn)
	local S, L = codebot.settings, codebot.link; local old, real = S.local_share, L.addresses; S.local_share = mode; L.addresses = function() return addresses end
	local good, err = pcall(connected, players, fn); L.forget("ann"); L.forget("bob"); S.local_share, L.addresses = old, real; if not good then error(err, 0) end
end
local function pair(code) local r = assert(core.parse_json(codebot.link.request(core.write_json({["do"] = "pair", code = code})))); return r end

test("share: codes and devices", function()
	local a = agent("ann", N("dig")); a.name = "Бот 1"; local ann, bob = player("ann"), player("bob"); local L = codebot.link
	connected({ann}, function() eq(L.code("ann", a.id), nil, "sharing is off"); local r = pair("123456"); eq({r.ok, r.error, r.pair, r.t}, {false, "key"}); eq(ask("00", "hello").pair, nil) end)
	shared("network", {"192.168.1.5"}, {ann, bob}, function()
		local code = L.code("ann", a.id); ok(code and code:match("^%d%d%d%d%d%d$"), tostring(code)); eq(L.code("ann", a.id), code, "the same again"); eq(L.code("bob", a.id), nil, "no right"); eq(L.code("ann", "nope"), nil); eq(L.devices("ann"), 0); eq(ask("00", "hello").pair, true, "the page may ask for a code")
		local wrong = code == "000000" and "000001" or "000000"; local r = pair(wrong); eq({r.ok, r.error, r.t}, {false, "code"}); ok(#r.message > 0)
		r = pair(" " .. code:sub(1, 3) .. " " .. code:sub(4) .. "\n"); eq({r.ok, r.name, r.state, r.blocks}, {true, "Бот 1", "idle", 1}); local t = r.t; ok(t and t:match("^%x+$") and #t == 32); ok(t ~= L.key("ann", a.id), "a key of its own"); eq(L.devices("ann"), 1)
		eq(pair(code).ok, false, "only once"); ok(L.code("ann", a.id) ~= code, "a new code"); local h = ask(t, "hello"); eq({h.ok, h.pair}, {true, true}); r = ask(t, "run", code_of(N("come"))); eq({r.ok, types(a.program.body)}, {true, "come"}); codebot.runtime.stop(a.id)
		no(core.write_json(codebot.registry.storage:to_table()):find(t, 1, true), "the key itself is not stored"); L.reload(); eq(ask(t, "hello").ok, true, "after a restart")
		for _, f in ipairs(core.registered_on_leaveplayers) do local info = core.callback_origins[f]; if info and info.mod == "codebot" then f(ann.ref, false) end end; eq(ask(t, "hello").ok, true, "the device stays when the player leaves and comes back")
		local pos = a.pos; codebot.item.pack(a.id); r = ask(t, "run"); eq({r.ok, r.error, r.pair, r.name, r.state}, {false, "away", true}, "packed"); a.deployed = true; a.owner = "carl"; r = ask(t, "hello"); eq({r.ok, r.error, r.name}, {false, "key"}, "right lost"); a.owner = "ann"; a.deployed = false
		local link = L.key("ann", a.id); ok(pos); L.forget("ann"); eq(L.devices("ann"), 0); r = ask(t, "hello"); eq({r.ok, r.error, r.pair}, {false, "key", true}, "forgotten"); if link then eq(ask(link, "hello").error, "key", "links too") end; L.reload(); eq(ask(t, "hello").error, "key", "for good")
	end)
	local t; a = agent("ann", N("dig")); shared("network", {"192.168.1.5"}, {ann}, function() t = pair(L.code("ann", a.id)).t; ok(t); local S = codebot.settings; local real = core.get_player_by_name; core.get_player_by_name = function(n) if n ~= "ann" then return real(n) end end; local r = ask(t, "hello"); core.get_player_by_name = real; eq({r.ok, r.error, r.name}, {false, "away"}, "player offline"); eq(S.local_share, "network") end)
end)

test("share: guessing codes", function()
	local a = agent("ann", N("dig")); local ann = player("ann"); local L = codebot.link; local time, now = core.get_us_time, 0; local real_os = os.time; core.get_us_time = function() return time() + now * 1e6 end; os.time = function(x) if x then return real_os(x) end; return real_os() + now end
	local good, err = pcall(shared, "network", {"192.168.1.5"}, {ann}, function()
		now = now + 100; local code = L.code("ann", a.id); local bad = function(i) local s = ("%06d"):format(i); return s == code and "999999" or s end
		for i = 1, 5 do eq(pair(bad(i)).error, "code", "number " .. i) end; local r = pair(code); eq({r.ok, r.error}, {false, "busy"}, "a pause, also for the right one"); now = now + 61; eq(pair(code).ok, false, "the code was dropped"); local new = L.code("ann", a.id); ok(new ~= code); now = now + 61; eq(pair(new).ok, true, "afterwards it works again")
		code = L.code("ann", a.id); now = now + 599; eq(L.code("ann", a.id), code); now = now + 2; eq(pair(code).ok, false, "too old"); ok(L.code("ann", a.id) ~= code)
		now = now + 100; for _, x in ipairs({"", "12345", "1234567", "abcdef", {}, 1, true, ("1"):rep(1e5)}) do local fine, text = pcall(L.request, core.write_json({["do"] = "pair", code = x})); ok(fine); eq(core.parse_json(text).ok, false); now = now + 61 end; eq(core.parse_json(L.request('{"do":"pair"}')).ok, false)
		local today = {}; for i = 1, 12 do now = now + 2; local k = pair(L.code("ann", a.id)).t; today[i] = k; eq(ask(k, "hello").ok, true, "the newest device of a day works, number " .. i) end; L.forget("ann")
		local first; for i = 1, 9 do now = now + 86400; local k = pair(L.code("ann", a.id)).t; ok(k, "device " .. i); first = first or k end; eq(L.devices("ann"), 8, "at most 8"); now = now + 2; eq(ask(first, "hello").error, "key", "the oldest is gone"); now = now + 61 * 86400; L.reload(); eq(L.devices("ann"), 0, "not used for long")
	end)
	core.get_us_time, os.time = time, real_os; ok(good, err)
end)

test("share: addresses and players elsewhere", function()
	local a = agent("ann", N("dig")); local ann = player("ann"); local L = codebot.link; local port = core.settings:get("codebot_local_port"); local two = {"192.168.1.5", "100.101.1.2"}
	local function base(mode, own, ip) ann.ip = ip; local b, k; shared(mode, own, {ann}, function() b, k = L.base("ann"), L.key("ann", a.id) ~= nil end); return {b or "none", k} end
	eq(base("network", two, "127.0.0.1"), {"http://127.0.0.1:" .. port .. "/", true}); eq(base("network", two, "192.168.1.77"), {"http://192.168.1.5:" .. port .. "/", true}); eq(base("network", two, "100.99.1.1"), {"http://100.101.1.2:" .. port .. "/", true}); eq(base("network", two, "::ffff:192.168.1.77"), {"http://192.168.1.5:" .. port .. "/", true})
	eq(base("tailscale", {"100.101.1.2"}, "100.99.1.1"), {"http://100.101.1.2:" .. port .. "/", true}); eq(base("tailscale", {"100.101.1.2"}, "192.168.1.77"), {"none", false}); eq(base("network", two, "8.8.8.8"), {"none", false}); eq(base("off", two, "192.168.1.77"), {"none", false})
	ann.ip = "192.168.1.77"; shared("network", two, {ann}, function() codebot.editor.open("ann", a.id); local _, e = window(ann).find("open_web"); ok(e and e.url:find("http://192.168.1.5:" .. port .. "/#", 1, true), e and e.url) end)
end)

test("share: which addresses count", function()
	local set = {local_share = "network", local_port = 18322}; local two; local L = dofile(core.get_modpath("codebot") .. "/src/link.lua")(codebot.registry, codebot.runtime, codebot.share, function() end, codebot.httpd, set, P.json.decode)
	local function case(mode, home, tail) set.local_share = mode; two = {home, tail}; L.set_addresses(function() return two[1], two[2] end); return table.concat(L.addresses(), " ") end
	local H, TS, HOTEL = "192.168.1.5", "100.101.1.2", "100.64.7.7"; eq(case("network", H, TS), H .. " " .. TS); eq(case("network", H, H), H); eq(case("network", nil, nil), ""); eq(case("network", "8.8.8.8", TS), TS); eq(case("tailscale", H, TS), TS); eq(case("tailscale", H, H), ""); eq(case("tailscale", HOTEL, HOTEL), "", "a hotel, no Tailscale"); eq(case("tailscale", HOTEL, TS), TS); eq(case("off", H, TS), "")
	local function yes(peer, own) return L.accepts(peer, own) end
	case("tailscale", HOTEL, TS); eq({yes("100.99.1.1", TS), yes("100.64.7.9", HOTEL), yes("127.0.0.1", "127.0.0.1"), yes("192.168.1.9", TS), yes("8.8.8.8", TS), yes("100.99.1.1", nil), yes(nil, TS)}, {true, false, true, false, false, false, false}, "tailscale")
	case("tailscale", HOTEL, HOTEL); eq({yes("100.64.7.9", HOTEL), yes("127.0.0.1", "127.0.0.1")}, {false, true}, "no Tailscale"); case("network", H, TS); eq({yes("192.168.1.9", H), yes("100.99.1.1", TS), yes("8.8.8.8", H), yes("127.0.0.1", "127.0.0.1")}, {true, true, false, true}, "network"); case("off", H, TS); eq({yes("192.168.1.9", H), yes("127.0.0.1", "127.0.0.1")}, {false, true}, "off")
end)

test("share: the window", function()
	local a = agent("ann", N("dig")); local ann = player("ann"); local L, old = codebot.link, core.get_player_information
	local function text(w) local t = {}; for _, e in ipairs(w.form().elements) do for _, k in ipairs({"label", "value", "text"}) do if type(e[k]) == "string" then t[#t + 1] = F.plain(e[k]) end end end; return table.concat(t, " ") end
	local good, err = pcall(function() for _, lang in ipairs({"en", "ru"}) do
		core.get_player_information = function() return {lang_code = lang} end; connected({ann}, function() codebot.editor.open("ann", a.id); no(text(window(ann)):find("%d%d%d %d%d%d"), "sharing is off"); no(window(ann).find("forget_devices")) end)
		for _, own in ipairs({{}, {"192.168.101.105"}, {"192.168.101.105", "100.101.102.103"}}) do shared("network", own, {ann}, function()
			codebot.editor.open("ann", a.id); local w = window(ann); local code = L.code("ann", a.id); local shown_code = code:sub(1, 3) .. " " .. code:sub(4); local t = text(w); eq(t:find(shown_code, 1, true) ~= nil, #own > 0, "the code"); for _, ip in ipairs(own) do ok(t:find(ip .. ":" .. core.settings:get("codebot_local_port"), 1, true), ip) end
			no(w.find("forget_devices"), "no devices"); local function tidy(what) eq(table.concat(F.problems(w.form()), "; "), "", lang .. " " .. what); eq(table.concat(F.text_problems(w.form(), 1), "; "), "", lang .. " " .. what) end; tidy("codes " .. #own)
			if #own > 0 then local count = shown.ann.count; T.wait(2.3); eq(shown.ann.count, count, "not sent again for nothing"); eq(pair(code).ok, true); T.wait(1.5); no(text(w):find(shown_code, 1, true), "the used code goes away"); ok(w.find("forget_devices"), "devices"); tidy("devices"); T.wait(1.1); w.type({}, code_of(N("come")), "web_paste"); w.click("web_load"); tidy("former"); w.click("run"); tidy("running"); codebot.runtime.stop(a.id); T.wait(1.2); w.click("forget_devices"); eq(L.devices("ann"), 0); no(w.find("forget_devices")) end
		end) end
	end end); core.get_player_information = old; ok(good, err)
end)

-- The QR code in the window (spec 7.8).
-- Reads the pictures of a form: the text of each code and its place.
local function pictures(form)
	local out = {}
	for _, e in ipairs(form.elements) do local data = e.type == "image" and e.args[3] and e.args[3]:match("^%[png:([%w+/=]+)$"); if data then
		local p, raw, at = assert(core.decode_base64(data)), "", 9; local function num(i) local a, b, c, d = p:byte(i, i + 3); return ((a * 256 + b) * 256 + c) * 256 + d end
		local w, h = num(17), num(21); eq({p:byte(25, 26)}, {8, 0}, "shades of grey, 8 bits"); while at < #p do local n = num(at); if p:sub(at + 4, at + 7) == "IDAT" then raw = raw .. p:sub(at + 8, at + 7 + n) end; at = at + 12 + n end
		raw = core.decompress(raw, "deflate"); eq({w, #raw}, {h, (w + 1) * h}); eq(w % 8, 0); local n, rows = w / 8, {}; for y = 0, h - 1 do eq(raw:byte(y * (w + 1) + 1), 0, "no filter") end
		for y = 0, n - 1 do rows[y + 1] = {}; for x = 0, n - 1 do local c = raw:byte(y * 8 * (w + 1) + 2 + x * 8); ok(c == 0 or c == 255, "black or white"); eq({raw:byte((y * 8 + 7) * (w + 1) + 2 + x * 8 + 7)}, {c}, "8 pixels"); rows[y + 1][x + 1] = c == 0 end end
		local inner = {}; for y = 1, n do for x = 1, n do if y <= 4 or x <= 4 or y > n - 4 or x > n - 4 then ok(not rows[y][x], "a white border") else inner[y - 4] = inner[y - 4] or {}; inner[y - 4][x - 4] = rows[y][x] end end end
		eq(e.w, e.h, "a square"); ok(e.w >= 8, "big enough"); out[#out + 1] = {text = T.read_qr(inner), e = e}
	end end
	return out
end
test("editor: the Blocks tab mentions the helper", function()
	local a = agent("ann", N("dig")); local ann = player("ann")
	local old_info, old_url, old_share, old_ip, old_win = core.get_player_information, codebot.settings.editor_url, codebot.settings.local_share, ann.ip, core.get_player_window_information
	local hints = {en = {"/codebot helper", "chat", "ai", "mcp", "connect"}, ru = {"/codebot helper", "чате", "ИИ", "MCP", "подключить"}}
	local function text(w)
		local parts = {}
		for _, e in ipairs(w.form().elements) do
			if e.label then parts[#parts + 1] = F.plain(e.label) end
			if e.type == "field" or e.type == "textarea" then parts[#parts + 1] = tostring(e.value or "") end
		end
		return table.concat(parts, "\n")
	end
	local function check(w, lang, what, key, k)
		local value = text(w); local low = value:lower()
		for _, p in ipairs(hints[lang]) do ok(low:find(p:lower(), 1, true), what .. ": hint is missing " .. p) end
		if key then no(value:find(key, 1, true), what .. ": hint shows the key") end
		eq(table.concat(F.problems(w.form()), "; "), "", what .. ": layout")
		eq(table.concat(F.text_problems(w.form(), k or 1), "; "), "", what .. ": text fit")
	end
	local function scale_two()
		core.get_player_window_information = function() return {size = {x = 1280, y = 720}, real_gui_scaling = 2, max_formspec_size = {x = 20, y = 13}} end
	end
	local good, err = pcall(function()
		codebot.settings.editor_url = ""; codebot.settings.local_share = "off"; ann.ip = "192.168.1.77"
		for _, lang in ipairs({"en", "ru"}) do
			core.get_player_information = function() return {lang_code = lang} end
			-- Direct connection, with shared addresses in the same layout.
			shared("network", {"192.168.1.5"}, {ann}, function()
				codebot.editor.open("ann", a.id); local w = window(ann); local key = codebot.link.key("ann", a.id)
				ok(key and #key == 32, lang .. ": direct key exists")
				ok(w.find("web_load") and w.find("open_web") and w.find("show_qr"), lang .. ": direct and shared steps remain")
				check(w, lang, lang .. " direct shared", key)
				scale_two(); codebot.editor.open("ann", a.id); check(window(ann), lang, lang .. " direct shared scale 2", key, 2)
				codebot.editor.open("ann", a.id); w = window(ann); w.click("show_qr")
				eq(table.concat(F.problems(w.form()), "; "), "", lang .. " QR layout")
				eq(table.concat(F.text_problems(w.form(), 1), "; "), "", lang .. " QR text fit")
				no(text(w):lower():find("/codebot helper", 1, true), lang .. ": the QR view stays focused on pairing")
				core.get_player_window_information = old_win
			end)
			-- Manual mode: no direct connection or page address.
			codebot.settings.local_share = "off"
			online({ann}, function()
				codebot.editor.open("ann", a.id); local w = window(ann)
				ok(w.find("web_load"), lang .. ": manual steps remain"); no(w.find("open_web"), lang .. ": manual mode has no direct button")
				check(w, lang, lang .. " manual", nil)
				scale_two(); codebot.editor.open("ann", a.id); check(window(ann), lang, lang .. " manual scale 2", nil, 2)
				core.get_player_window_information = old_win
			end)
		end
	end)
	core.get_player_information, codebot.settings.editor_url, codebot.settings.local_share, ann.ip, core.get_player_window_information = old_info, old_url, old_share, old_ip, old_win
	ok(good, err)
end)

test("share: the QR code in the window", function()
	local a = agent("ann", N("dig")); local ann = player("ann"); local L, old = codebot.link, core.get_player_information; local port = core.settings:get("codebot_local_port")
	local good, err = pcall(function() for _, lang in ipairs({"en", "ru"}) do
		core.get_player_information = function() return {lang_code = lang} end; connected({ann}, function() codebot.editor.open("ann", a.id); ok(not window(ann).find("show_qr"), "sharing is off"); eq(L.links("ann", a.id, lang), {}) end)
		for _, own in ipairs({{}, {"192.168.101.105"}, {"192.168.101.105", "100.101.102.103"}}) do shared("network", own, {ann}, function()
			codebot.editor.open("ann", a.id); local w = window(ann); if #own == 0 then ok(not w.find("show_qr"), "no network"); eq(L.links("ann", a.id, lang), {}); return end
			local code = L.code("ann", a.id); local want = {}; for i, ip in ipairs(own) do want[i] = {address = ip .. ":" .. port, url = ("http://%s:%s/#c=%s&l=%s"):format(ip, port, code, lang)} end; eq(L.links("ann", a.id, lang), want); eq(#pictures(w.form()), 0)
			local function tidy(what) eq(table.concat(F.problems(w.form()), "; "), "", lang .. " " .. what); eq(table.concat(F.text_problems(w.form(), 1), "; "), "", lang .. " " .. what) end; tidy("button")
			w.click("show_qr"); tidy("picture"); local function only(i) local p = pictures(w.form()); eq(#p, 1, "one at a time"); eq(p[1].text, want[i].url); local names = {}; for _, e in ipairs(w.form().elements) do if e.type == "label" then names[#names + 1] = e.label end end; names = table.concat(names, " "); ok(names:find(core.get_translated_string(lang, core.translate("codebot", i == 1 and "Home network" or "Tailscale")), 1, true), "the name of the network") end
			only(1); eq(w.find("next_qr") ~= nil, #own == 2); if #own == 2 then w.click("next_qr"); tidy("the other picture"); only(2); w.click("next_qr"); only(1); w.click("next_qr"); w.click("hide_qr"); w.click("show_qr"); only(1) end ok(not w.find("web_load"), "instead of the steps")
			local t = {}; for _, e in ipairs(w.form().elements) do if e.label then t[#t + 1] = F.plain(e.label) end end; t = table.concat(t, " "); ok(t:find(code:sub(1, 3) .. " " .. code:sub(4), 1, true), "the code in digits"); for _, ip in ipairs(own) do ok(t:find(ip, 1, true), ip) end
			local count = shown.ann.count; T.wait(2.3); eq(shown.ann.count, count, "not sent again for nothing"); w.click("hide_qr"); ok(w.find("web_load")); w.click("show_qr"); w.click("tab", {type = "inventory"}); w.click("tab", {type = "web"}); ok(w.find("web_load"), "another tab closes it")
			w.click("show_qr"); eq(pair(code).ok, true); T.wait(1.6); ok(w.find("web_load") and w.find("forget_devices"), "closed when a device has connected"); eq(#pictures(w.form()), 0)
		end) end
	end end); core.get_player_information = old; ok(good, err)
	shared("network", {"192.168.1.5"}, {ann}, function()
		for _ = 1, 8 do ok(pair(L.code("ann", a.id)).ok); T.wait(0.1) end; local b = codebot.registry.create("ann", vector.offset(HOME, 1, 0, 1), 0); codebot.editor.open("ann", a.id); local w = window(ann); w.click("show_qr"); local n = L.pairings("ann", a.id)
		eq(pair(L.code("ann", b.id)).ok, true); T.wait(1.6); ok(w.find("hide_qr"), "a device of another bot does not close it"); eq(L.pairings("ann", a.id), n); eq(pair(L.code("ann", a.id)).ok, true); T.wait(1.6); ok(w.find("web_load"), "the ninth device does"); eq({L.devices("ann"), L.pairings("ann", a.id)}, {8, n + 1})
	end)
	eq(L.links("ann", a.id, "de"), {}); shared("network", {"192.168.1.5"}, {ann}, function()
		ok(L.links("ann", a.id, "de")[1].url:find("&l=de", 1, true), "valid language tags are preserved without a local pack")
		ok(L.links("ann", a.id, "de-DE")[1].url:find("&l=de%-DE", 1), "regional tags survive in pairing links")
		ok(L.links("ann", a.id, "../de")[1].url:find("&l=en", 1, true), "invalid tags fall back to en")
		eq(L.links("bob", a.id, "en"), {}, "no right")
	end)
end)

-- The helper (spec 7.9): keys, tools, what waits for the page. The protocol is tested in test_mcp.lua.
local function mcp(key, method, params) local s, text, headers = codebot.helper.request({headers = {authorization = key and "Bearer " .. key}, body = codebot.json.encode({jsonrpc = "2.0", id = 1, method = method, params = params})}); return s, text ~= "" and assert(core.parse_json(text)) or nil, headers, text end
local used = 0
-- Calls a tool; returns the text and whether it is an error.
local function tool(key, name, args) used = used + 1; if used > 8 then T.wait(1.4); used = 1 end; local s, d = mcp(key, "tools/call", {name = name, arguments = args}); eq(s, 200); ok(d.result, d.error and d.error.message); return d.result.content[1].text, d.result.isError end
local function looked(key, args) local text, bad = tool(key, "look", args); eq(bad, false, text); return assert(core.parse_json(text)), text end
local function helped(players, fn) local good, err = pcall(connected, players, fn); for _, p in ipairs(players) do codebot.helper.remove(p:get_player_name()) end; if not good then error(err, 0) end end

test("helper: news survive a clock behind the saved counter", function()
	local a, ann = agent("ann"), player("ann")
	helped({ann}, function()
		local H, storage = codebot.helper, codebot.registry.storage
		local key = H.new_key("ann")
		-- A tab saw several messages just before the world restarted.
		local seen = os.time() + 60
		storage:set_string("helper_news_counter", tostring(seen))
		H.reload()
		local _, bad = tool(key, "hint", {text = "after restart"})
		eq(bad, false)
		local news = H.news("ann", a.id, seen)
		ok(news and news.n > seen, "the first message reaches the open tab")
		eq(news.hint, "after restart")
		eq(tonumber(storage:get_string("helper_news_counter")), news.n)
	end)
end)

test("helper: sending a program retires its previous draft", function()
	local a, ann = agent("ann", N("dig")), player("ann")
	helped({ann}, function()
		local page, key = codebot.link.key("ann", a.id), codebot.helper.new_key("ann")
		for _, action in ipairs({"load", "run"}) do
			eq(ask(page, "draft", code_of(N("come"))).ok, true)
			eq(ask(page, action, "junk").ok, false)
			eq(codebot.short.from(looked(key).draft), prog(N("come")), "failed send keeps draft")
			eq(ask(page, action, code_of(N("turn"))).ok, true)
			eq(types(a.program.body), "turn")
			eq(looked(key).draft, nil, action .. " clears draft")
		end
	end)
end)

test("helper: keys", function()
	local a = agent("ann", N("dig")); local ann, far = player("ann"), player("far"); far.ip = "192.0.2.7"; local H = codebot.helper
	helped({ann, far}, function()
		eq(H.exists("ann"), false); local s, d, h = mcp(nil, "tools/list"); eq(s, 401); eq(h["WWW-Authenticate"], "Bearer"); ok(d.error.message:find("/codebot helper", 1, true)); eq(mcp("0123", "tools/list"), 401); eq(H.new_key("far"), nil, "another computer"); eq(H.new_key("nobody"), nil)
		local key = H.new_key("ann"); ok(key and key:match("^%x+$") and #key == 32); eq(H.exists("ann"), true); s, d = mcp(key, "tools/list"); eq(s, 200); local names = {}; for i, t in ipairs(d.result.tools) do names[i] = t.name; ok(#t.description > 20 and #t.description < 400, t.name); eq(t.inputSchema.type, "object") end; table.sort(names); eq(names, {"blocks", "example", "hint", "look", "task"})
		no(core.write_json(codebot.registry.storage:to_table()):find(key, 1, true), "the key itself is not stored"); H.reload(); eq(mcp(key, "ping"), 200, "after a restart"); eq(codebot.link.request(core.write_json({t = key, ["do"] = "hello"})):find('"ok":true', 1, true), nil, "not a key of the page"); eq(mcp(codebot.link.key("ann", a.id), "ping"), 401, "and the other way round")
		local new = H.new_key("ann"); ok(new ~= key); eq({(mcp(key, "ping")), (mcp(new, "ping"))}, {401, 200}, "the former key has ended"); T.wait(1.4); local n = {}; for _ = 1, 14 do local c = mcp(new, "ping"); n[c] = (n[c] or 0) + 1 end; eq({n[200], n[429]}, {10, 4}); H.remove("ann"); eq({H.exists("ann"), (mcp(new, "ping"))}, {false, 401}); H.reload(); eq(mcp(new, "ping"), 401)
		local real, now = os.time, 0; os.time = function(x) return x and real(x) or real() + now end; local good, err = pcall(function() key = H.new_key("ann"); now = 61 * 86400; H.reload(); eq(H.exists("ann"), false, "not used for long") end); os.time = real; ok(good, err)
	end)
	local key; helped({ann}, function() key = H.new_key("ann"); used = 0; local by = core.get_player_by_name; core.get_player_by_name = function(n) if n ~= "ann" then return by(n) end end; local s, d = mcp(key, "tools/list"); local text, bad = tool(key, "look"); core.get_player_by_name = by; eq({s, #d.result.tools, bad}, {200, 5, true}, "player offline"); ok(text:find("world", 1, true), text) end)
end)

test("helper: looking", function()
	local a = agent("ann", N("repeat", nil, {n = 3}, {N("dig"), N("move")})); a.name = "Бот 1"; local ann, bob = player("ann"), player("bob"); local H = codebot.helper
	helped({ann, bob}, function()
		used = 5; T.wait(1.4); used = 0; local key = H.new_key("ann"); local d, text = looked(key); eq({d.bot, d.bots, d.state, d.error, d.draft, d.task, d.hint, d.example}, {"Бот 1", {"Бот 1"}, "idle"}); eq(codebot.short.from(d.program), a.program); no(text:find("ann", 1, true) or text:find('"pos', 1, true) or text:find(a.id, 1, true), "nothing about the player: " .. text)
		a.program = prog(N("set_var", nil, {value = N("arith", {op = "/"}, {a = 1, b = 0})})); codebot.registry.touch(a.id, true); codebot.runtime.start(a.id); codebot.runtime.tick(a.id, 1); d = looked(key); eq(d.state, "error"); ok(#d.error > 0 and not d.error:find("\27", 1, true), d.error)
		local b = codebot.registry.create("ann", vector.offset(HOME, 1, 0, 1), 0); b.name = "Robbie"; b.program = prog(N("come")); local t, bad = tool(key, "look"); eq(bad, true); ok(t:find("Robbie", 1, true) and t:find("Бот 1", 1, true), "which one: " .. t); t, bad = tool(key, "blocks"); eq(bad, false, "the same for all bots"); d = looked(key, {bot = "Robbie"}); eq({d.bot, d.program[1].type}, {"Robbie", "come"}); eq(looked(key, {bot = "robbie"}).bot, "Robbie"); eq(looked(key, {bot = b.id}).bot, "Robbie")
		codebot.editor.open("ann", b.id); eq(looked(key).bot, "Robbie", "the one in the window"); ask(codebot.link.key("ann", a.id), "hello"); eq(looked(key).bot, "Бот 1", "the one on the page"); t, bad = tool(key, "look", {bot = "Max"}); eq(bad, true); ok(t:find("Robbie", 1, true)); local c = codebot.registry.create("bob", vector.offset(HOME, 2, 0, 1), 0); c.name = "Bobs"; t, bad = tool(key, "look", {bot = "Bobs"}); eq(bad, true); no(t:find("bob", 1, true)); eq(#looked(key).bots, 2)
		codebot.item.pack(b.id); eq(looked(key, {}).bots, {"Бот 1"}); t, bad = tool(key, "blocks"); eq(bad, false); local list = core.parse_json(t); local by = {}; for _, x in ipairs(list) do by[x.type] = x end; for _, typ in ipairs(codebot.blocks.list) do if codebot.blocks.defs[typ].category ~= "literal" then ok(by[typ] and #by[typ].hint > 10, typ) end end
		ok(by.move.inputs.dir:find("forward", 1, true) and by.move.inputs.n:find("number", 1, true)); eq(by.if_else.inside, {"body", "else_body"}); ok(by.near.gives); eq(by.move.gives, nil); ok(#t < 12000, "not too long for small models: " .. #t)
	end)
end)

test("helper: names of players stay in the game", function()
	local a = agent("ann", N("dig")); local ann, bob = player("ann"), player("bob"); local H = codebot.helper; local function new(owner, i, name) local r = codebot.registry.create(owner, vector.offset(HOME, i, 0, 1), 0); r.name = name or r.name; return r end
	helped({ann, bob}, function() used = 0; T.wait(1.4); local key = H.new_key("ann"); local d, text = looked(key); eq({d.bot, d.bots}, {"Bot", {"Bot"}}); no(text:lower():find("ann", 1, true), text)
		a.name = "ANN"; eq(looked(key).bot, "Bot"); local b, c = new("ann", 1), new("bob", 2); c.friends = {"ann"}; local e = new("ann", 3, "Robbie"); local f = new("ann", 4, "Robbie"); local R, can = codebot.registry, codebot.registry.can_access; d = looked(key, {bot = "Robbie"}); table.sort(d.bots); eq(d.bots, {"Bot", "Bot 2", "Robbie", "Robbie 2"}, "a friend is spared by the bot, but may not use it"); R.can_access = function(id, n) return id == c.id or can(id, n) end; local good, err = pcall(function() -- as with the privilege protection_bypass
		local t, bad = tool(key, "look"); eq(bad, true); no(t:lower():find("ann", 1, true) or t:lower():find("bob", 1, true), t); d, text = looked(key, {bot = "Bot 2"}); local names = table.copy(d.bots); table.sort(names); eq(names, {"Bot", "Bot 2", "Bot 3", "Robbie", "Robbie 2"}); no(text:lower():find("ann", 1, true) or text:lower():find("bob", 1, true), text)
		b.program, c.program, e.program, f.program = prog(N("come")), prog(N("turn")), prog(N("stop")), prog(N("move")); local seen = {}; for _, name in ipairs(names) do seen[#seen + 1] = looked(key, {bot = name}).program[1].type end; table.sort(seen); eq(seen, {"come", "dig", "move", "stop", "turn"}, "each name leads to one bot"); t, bad = tool(key, "look", {bot = "ann"}); eq(bad, true, "not a way to find out names"); t, bad = tool(key, "look", {bot = "bob"}); eq(bad, true) end); R.can_access = can; ok(good, err)
	end)
end)

test("helper: hints, tasks and examples", function()
	local a = agent("ann", N("dig")); local ann = player("ann"); local H, L = codebot.helper, codebot.link
	local function say(k, what, more) asked = asked + 1; if asked > 4 then T.wait(1.4); asked = 1 end; more = more or {}; more.t, more["do"] = k, what; return assert(core.parse_json(L.request(core.write_json(more)))) end
	helped({ann}, function()
		used = 0; T.wait(1.4); local page = L.key("ann", a.id); local r = say(page, "hello"); eq({r.helper, r.news}, {}); eq(say(page, "draft", {code = code_of(N("come"))}).ok, true); local key = H.new_key("ann"); eq(looked(key).draft, nil, "a draft from before is not kept"); r = say(page, "hello"); eq({r.helper, r.news}, {true})
		local t, bad = tool(key, "hint", {text = "Try\7 the block «dig»\nfirst."}); eq(bad, false, t); r = say(page, "hello"); eq(r.news.hint, "Try the block «dig»\nfirst."); local n = r.news.n; eq(say(page, "hello", {seen = n}).news, nil); eq(say(page, "stop").helper, true); eq(looked(key).hint, "Try the block «dig»\nfirst.")
		tool(key, "task", {title = "Туннель", text = "Построй туннель."}); r = say(page, "get", {seen = n}); ok(r.news.n > n); eq(r.news.task, {title = "Туннель", text = "Построй туннель.", done = false}); eq(looked(key).task.done, false); say(page, "task_done", {n = n}); eq(looked(key).task.done, false, "an old number"); say(page, "task_done", {n = r.news.n}); eq(looked(key).task.done, true)
		t, bad = tool(key, "example", {title = "Tunnel", note = "Look at the loop", program = {{type = "repeat", n = 5, body = {{type = "dig"}, {type = "move"}}}}}); eq(bad, false, t); ok(t:find("child", 1, true), t); r = say(page, "hello", {seen = r.news.n}); eq({r.news.example.title, r.news.example.note}, {"Tunnel", "Look at the loop"}); tool(key, "task", {title = "Two", text = "x"}); local n2 = say(page, "hello").news.n; tool(key, "hint", {text = "Try\7 the block «dig»\nfirst.\r"}); say(page, "task_done", {n = n2}); eq(looked(key).task.done, true, "a hint came while the child pressed"); eq(types(codebot.share.decode(r.news.example.code).body), "repeat"); eq(types(a.program.body), "dig", "the child's program stays"); eq(codebot.runtime.status(a.id), "idle")
		eq(looked(key).example, {title = "Tunnel", state = "waiting"}); eq(say(page, "hello").news.example.state, "waiting"); say(page, "example_opened", {n = r.news.n}); eq(looked(key).example.state, "opened"); tool(key, "example", {title = "B", program = '[{"type":"come"}]'}); r = say(page, "hello"); eq(types(codebot.share.decode(r.news.example.code).body), "come"); eq(r.news.hint, "Try the block «dig»\nfirst.", "all that is there"); say(page, "example_refused", {n = r.news.n}); eq(looked(key).example.state, "refused"); eq(say(page, "hello").news.example.state, "refused", "a page opened again does not offer it once more")
		say(page, "draft", {code = code_of(N("dig"), N("turn"))}); eq(codebot.short.from(looked(key).draft), prog(N("dig"), N("turn"))); eq(types(a.program.body), "dig"); say(page, "draft", {code = code_of(N("dig"))}); eq(looked(key).draft, nil, "the same as in the bot"); say(page, "draft", {code = "junk"}); eq(looked(key).draft, nil)
		for i, c in ipairs({{"hint", {}}, {"hint", {text = ""}}, {"hint", {text = "  "}}, {"hint", {text = 5}}, {"hint", {text = ("я"):rep(301)}}, {"hint", {text = "a\255b"}}, {"task", {title = "x"}}, {"task", {title = ("x"):rep(61), text = "y"}}, {"task", {title = "x", text = ("y"):rep(601)}}, {"example", {title = "x"}}, {"example", {title = "x", program = {{type = "fly"}}}}, {"example", {title = "x", program = "{"}}, {"example", {title = "x", program = {}}}, {"example", {title = "x", note = ("y"):rep(301), program = {{type = "come"}}}}}) do t, bad = tool(key, c[1], c[2]); eq(bad, true, "number " .. i); ok(#t > 10, t) end
		t = tool(key, "example", {title = "x", program = {{type = "repeat", body = {{type = "move", dir = "north"}}}}}); ok(t:find("1.body.1.dir", 1, true) and t:find("forward", 1, true), t); for _, p in ipairs({{type = "dig"}, "5", '{"type":"dig"}', 7}) do t, bad = tool(key, "example", {title = "x", program = p}); eq(bad, true); ok(t:find('[{"type"', 1, true) and not t:find("at :", 1, true), t) end; eq(tool(key, "hint", {text = ("я"):rep(300)}) ~= nil, true); r = say(page, "hello"); eq(r.news.hint, ("я"):rep(300)); eq(r.news.example.title, "B", "a refused call changes nothing"); local last = r.news.n
		H.remove("ann"); r = say(page, "hello"); eq({r.helper, r.news}, {}); key = H.new_key("ann"); local d = looked(key); eq({d.hint, d.task, d.example, d.draft}, {}, "all gone with the key"); tool(key, "hint", {text = "x"}); local n3 = say(page, "hello").news.n; ok(n3 > last, "an open page hears of it"); H.reload(); tool(key, "hint", {text = "y"}); r = say(page, "hello", {seen = n3}); eq(r.news and r.news.hint, "y", "also after a restart")
	end)
end)

test("helper: the window for parents", function()
	local ann, far = player("ann"), player("far"); far.ip = "192.0.2.7"; local old_ip = ann.ip; agent("ann"); local H, old = codebot.helper, core.get_player_information; local cmd = core.registered_chatcommands.codebot.func; local port = core.settings:get("codebot_local_port")
	local local_url, shared_url = ("http://127.0.0.1:%s/mcp"):format(port), ("http://192.168.1.5:%s/mcp"):format(port)
	local cli_lines = {
		"URL='<address>'",
		"read -rs CODEBOT_TOKEN; export CODEBOT_TOKEN",
		'opencode mcp add codebot --global --url "$URL" --header "Authorization=Bearer $CODEBOT_TOKEN"',
		'claude mcp add --transport http codebot "$URL" --header "Authorization: Bearer $CODEBOT_TOKEN"',
		'codex mcp add codebot --url "$URL" --bearer-token-env-var CODEBOT_TOKEN',
	}
	local X = {
		en = {
			on = "Helper: on", off = "Helper: off", title = "Helper for parents", cli_head = "Connect an AI client",
			role = {"helper is an ai", "look at the bot's program", "hints", "tasks", "examples"},
			limits = {"cannot run or change", "player names or positions"},
			privacy = {"everything the helper sees", "company that runs the ai"},
			connect = {"New key", "replaces the previous", "Codebot connection", "address", "token", "block editor", "ask"},
			conn_mark = "replaces the previous",
			hint = {"agent", "Codebot MCP", "locally", "chat"},
			cli = {"Bash or zsh", "Choose one", "OpenCode", "Claude Code", "Codex CLI", "each launch", "environment", "ChatGPT desktop", "ChatGPT web", "configuration files"},
			host_hint = {"/codebot helper", "computer", "game"},
			unavailable = {"unavailable"}, address_label = "address", token_label = "bearer", token_word = {"token"}, once = "only once",
		},
		ru = {
			on = "Помощник: включён", off = "Помощник: выключен", title = "Помощник для родителей", cli_head = "Подключите ИИ-клиент",
			role = {"это ИИ", "видит программу бота", "подсказки", "задания", "примеры"},
			limits = {"не запускает", "не видит имён"},
			privacy = {"Всё, что видит помощник", "компании"},
			connect = {"Новый ключ", "заменит предыдущий", "подключения к Codebot", "адрес", "токен", "редактор блоков", "спросите"},
			conn_mark = "заменит предыдущий",
			hint = {"агента", "Codebot MCP", "локально", "чата"},
			cli = {"Bash или zsh", "Выберите один", "OpenCode", "Claude Code", "Codex CLI", "ChatGPT desktop", "ChatGPT web", "каждом запуске", "окружения", "файлы конфигурации"},
			host_hint = {"/codebot helper", "компьютер", "игр"},
			unavailable = {"недоступ"}, address_label = "Адрес", token_label = "bearer", token_word = {"токен", "token"}, once = "один раз",
		},
	}
	local function labels(form)
		local out = {}
		for _, e in ipairs(form.elements) do if e.type == "label" then out[#out + 1] = {text = F.plain(e.label or ""), y = e.y, x = e.x, element = e} end end
		return out
	end
	local function label_text(form)
		local parts = {}; for _, l in ipairs(labels(form)) do parts[#parts + 1] = l.text end; return table.concat(parts, "\n")
	end
	local function texts(form)
		local parts = {label_text(form)}
		for _, e in ipairs(form.elements) do
			if e.type == "field" or e.type == "textarea" or e.type == "dropdown" then
				if e.label then parts[#parts + 1] = F.plain(e.label) end
				parts[#parts + 1] = tostring(e.value or "")
			end
		end
		return table.concat(parts, "\n")
	end
	local function count(text, needle)
		local n, at = 0, 1
		while true do local a, b = text:find(needle, at, true); if not a then return n end; n = n + 1; at = b + 1 end
	end
	local function find_label(form, needle)
		local low = needle:lower()
		for _, l in ipairs(labels(form)) do if l.text:lower():find(low, 1, true) then return l end end
	end
	local function colored_label(form, needle)
		local low = needle:lower()
		for _, e in ipairs(form.elements) do if e.type == "label" then
			local raw, plain = e.label or "", F.plain(e.label or "")
			if plain:lower():find(low, 1, true) and raw ~= plain then return true end
		end end
		return false
	end
	local function named(form, name) for _, e in ipairs(form.elements) do if e.name == name then return e end end end
	local function inputs(form)
		local map, n = {}, 0
		for _, e in ipairs(form.elements) do
			if e.type == "field" or e.type == "textarea" or e.type == "dropdown" or e.type == "checkbox" then map[e.name] = e; n = n + 1 end
		end
		return map, n
	end
	local function includes(where, text, list)
		local low = text:lower()
		for _, p in ipairs(list) do if not low:find(p:lower(), 1, true) then error(where .. ": text is missing " .. p, 2) end end
	end
	local function tidy_form(form, what)
		local a = table.concat(F.problems(form), "; "); eq(a, "", what .. " layout")
		local b = table.concat(F.text_problems(form, 1), "; "); eq(b, "", what .. " text")
	end
	local function current_form(what)
		ok(shown.ann and shown.ann.form == "codebot:helper", (what or "window") .. ": the helper window is shown")
		return F.read(shown.ann.fs)
	end
	local function press_on(ref, name)
		for _, f in ipairs(core.registered_on_player_receive_fields) do local info = core.callback_origins[f]; if info and info.mod == "codebot" then f(ref, "codebot:helper", {[name] = "x"}) end end
	end
	local function press(name) press_on(ann.ref, name) end
	local function check_buttons(form, allow_new, has_key, what)
		local found = {}
		for _, e in ipairs(form.elements) do
			if F.INTERACTIVE[e.type] and e.type ~= "field" and e.type ~= "textarea" and e.type ~= "scrollbar" then
				ok(e.type == "button" and (e.name == "new_key" or e.name == "remove_key"), what .. ": only New key and Remove are controls")
				found[e.name] = e
			end
		end
		if allow_new then ok(found.new_key, what .. ": New key is offered") else ok(not found.new_key, what .. ": New key needs an address") end
		if has_key then ok(found.remove_key, what .. ": Remove is offered while on") else ok(not found.remove_key, what .. ": no Remove while off") end
		return found
	end
	local function check_common(form, W, what)
		local text = label_text(form)
		includes(what .. " purpose", text, W.role); includes(what .. " limits", text, W.limits); includes(what .. " privacy", text, W.privacy)
		includes(what .. " connection", text, W.connect); includes(what .. " header hint", text, W.hint); includes(what .. " CLI help", text, W.cli)
		ok(text:find("Authorization: Bearer <token>", 1, true), what .. ": the literal header pattern is missing")
		for _, line in ipairs(cli_lines) do ok(text:find(line, 1, true), what .. ": CLI example is missing: " .. line) end
		ok(colored_label(form, W.title), what .. ": the title is highlighted")
		ok(colored_label(form, W.cli_head), what .. ": the CLI heading is highlighted")
		for _, name in ipairs({"OpenCode", "Claude Code", "Codex CLI"}) do ok(colored_label(form, name), what .. ": " .. name .. " is highlighted") end
	end
	local function check_unavailable(form, W, what, has_key)
		tidy_form(form, what); check_buttons(form, false, has_key, what)
		local _, n = inputs(form); eq(n, 0, what .. ": no fields without an address")
		local text = label_text(form)
		includes(what .. " purpose", text, W.role); includes(what .. " limits", text, W.limits); includes(what .. " privacy", text, W.privacy)
		includes(what .. " unavailable", text, W.unavailable); includes(what .. " host hint", text, W.host_hint)
		local status = find_label(form, has_key and W.on or W.off)
		ok(status, what .. ": the status is shown"); ok(colored_label(form, has_key and W.on or W.off), what .. ": the status is highlighted")
		ok(colored_label(form, W.title), what .. ": the title is highlighted")
		ok(not text:lower():find(W.cli_head:lower(), 1, true), what .. ": the CLI heading is omitted")
		for _, line in ipairs(cli_lines) do ok(not text:find(line, 1, true), what .. ": a CLI example is shown without an address: " .. line) end
		for _, name in ipairs({"OpenCode", "Claude Code", "Codex CLI"}) do ok(not text:lower():find(name:lower(), 1, true), what .. ": a client heading is shown without an address: " .. name) end
	end
	local function check_order(form, W, what)
		local conn, status, cli = find_label(form, W.conn_mark), find_label(form, W.on) or find_label(form, W.off), find_label(form, "opencode mcp add")
		local button = named(form, "new_key") or named(form, "remove_key")
		ok(conn and status and cli and button, what .. ": connection explanation, status, action and CLI are present")
		ok(conn.y < status.y - 0.05, what .. ": connection explanation comes before the status")
		ok(status.y < button.y - 0.05, what .. ": status comes before the actions")
		ok(cli.y > button.y + button.h - 0.05, what .. ": CLI examples are below the controls")
	end
	local function check_plain_state(form, W, status_text, expected_url, what, allow_new, has_key)
		tidy_form(form, what); check_buttons(form, allow_new, has_key, what)
		local _, n = inputs(form); eq(n, 0, what .. ": no fields when no token is shown")
		local addr, st = find_label(form, expected_url), find_label(form, status_text)
		ok(addr, what .. ": the address is shown as a label"); ok(st, what .. ": status " .. status_text)
		eq(count(texts(form), expected_url), 1, what .. ": the address appears once")
		ok(addr.y - st.y >= 0.7 and addr.y - st.y <= 1.5, what .. ": the address is 0.7 to 1.5 below the status")
		ok(colored_label(form, status_text), what .. ": the status is highlighted")
		check_common(form, W, what); check_order(form, W, what)
	end
	local function check_token_form(form, W, key, what, expected_url)
		tidy_form(form, what); check_buttons(form, true, true, what)
		local fmap, n = inputs(form); eq(n, 2, what .. ": exactly two fields are shown")
		ok(fmap.address and fmap.token, what .. ": the fields are address and token")
		ok(not fmap.header and not fmap.opencode and not fmap.claude, what .. ": no other fields are shown")
		eq(fmap.address.value, expected_url, what .. ": the address field holds the URL")
		ok(type(key) == "string" and #key == 32 and key:match("^%x+$"), what .. ": the token is 32 hex digits alone")
		ok(fmap.token.value == key, what .. ": the token field holds the key")
		ok(F.plain(fmap.address.label or ""):lower():find(W.address_label:lower(), 1, true), what .. ": the address field is labelled")
		local tl = F.plain(fmap.token.label or ""):lower(); ok(tl:find(W.token_label, 1, true), what .. ": the token field says Bearer")
		local word = false; for _, w in ipairs(W.token_word) do if tl:find(w, 1, true) then word = true end end; ok(word, what .. ": the token field says token")
		ok(fmap.token.y - (fmap.address.y + fmap.address.h) >= 0.5, what .. ": at least 0.5 between the address field and the token field")
		eq(count(texts(form), key), 1, what .. ": the token occurs exactly once")
		eq(count(texts(form), expected_url), 1, what .. ": the address occurs once")
		ok(count(label_text(form), key) == 0, what .. ": the token is only in its field")
		local warning, status = find_label(form, W.once), find_label(form, W.on)
		ok(warning and math.abs(warning.y - fmap.token.y) <= 1.5, what .. ": the one-time warning is next to the token")
		ok(status and fmap.address.y - status.y >= 0.7 and fmap.address.y - status.y <= 1.5, what .. ": the address field is 0.7 to 1.5 below the status")
		ok(colored_label(form, W.on), what .. ": the status is highlighted")
		check_common(form, W, what); check_order(form, W, what)
	end

	local good, err = pcall(helped, {ann, far}, function() for _, lang in ipairs({"en", "ru"}) do
		core.get_player_information = function() return {lang_code = lang} end
		local W = X[lang]; H.remove("ann"); H.remove("far"); ann.ip = "127.0.0.1"
		ok(cmd("ann", "helper"), lang .. ": the command opens the window")
		check_plain_state(current_form("off"), W, W.off, local_url, lang .. " off", true, false)
		local far_form = F.read(H.window("far"))
		local far_text = label_text(far_form):lower()
		ok(not far_text:find("127.0.0.1", 1, true) and not far_text:find("localhost", 1, true), lang .. ": no localhost fallback without a route")
		check_unavailable(far_form, W, lang .. " unavailable", false)
		press("new_key"); ok(H.exists("ann"), lang .. ": New key turns the helper on")
		local form = current_form("new key"); local token = named(form, "token"); ok(token, lang .. ": a token field is shown")
		local key1 = token.value; check_token_form(form, W, key1, lang .. " new key", local_url)
		eq(mcp(key1, "ping"), 200, lang .. ": the raw token works")
		ok(cmd("ann", "helper"), lang .. ": reopening the window")
		local reopened = current_form("reopened")
		check_plain_state(reopened, W, W.on, local_url, lang .. " reopened", true, true)
		ok(count(texts(reopened), key1) == 0, lang .. ": reopening hides the token")
		eq(mcp(key1, "ping"), 200, lang .. ": reopening does not revoke the key")
		press("new_key"); form = current_form("replacement"); token = named(form, "token"); ok(token, lang .. ": a replacement shows the token")
		local key2 = token.value; ok(type(key2) == "string" and key2 ~= key1, lang .. ": New key replaces the previous key")
		check_token_form(form, W, key2, lang .. " replacement", local_url)
		eq(mcp(key1, "ping"), 401, lang .. ": the former key stops"); eq(mcp(key2, "ping"), 200, lang .. ": the new key works")
		ok(count(label_text(form), key1) == 0, lang .. ": the old token is not shown again")
		press("quit"); ok(shown.ann == nil, lang .. ": Close closes the window"); ok(H.exists("ann"), lang .. ": closing does not revoke the key")
		ok(cmd("ann", "helper"), lang .. ": reopening after Close")
		reopened = current_form("after close"); check_plain_state(reopened, W, W.on, local_url, lang .. " after close", true, true)
		ok(count(texts(reopened), key2) == 0, lang .. ": closing hides the token"); eq(mcp(key2, "ping"), 200, lang .. ": closing keeps the key")
		press("new_key"); form = current_form("before leave"); token = named(form, "token"); ok(token, lang .. ": a token before leaving")
		local key3 = token.value; check_token_form(form, W, key3, lang .. " before leave", local_url)
		for _, fn in ipairs(core.registered_on_leaveplayers) do local info = core.callback_origins[fn]; if info and info.mod == "codebot" then fn(ann.ref, false) end end
		local after_leave = F.read(H.window("ann"))
		check_plain_state(after_leave, W, W.on, local_url, lang .. " after leave", true, true)
		ok(count(texts(after_leave), key3) == 0, lang .. ": leaving hides the token"); ok(H.exists("ann"), lang .. ": leaving does not revoke the key")
		eq(mcp(key3, "ping"), 200, lang .. ": leaving keeps the key")
		ok(cmd("ann", "helper"), lang .. ": returning after leave")
		check_plain_state(current_form("after leave open"), W, W.on, local_url, lang .. " after leave open", true, true)
		press("new_key"); form = current_form("before remove"); token = named(form, "token"); ok(token, lang .. ": a token before Remove")
		local key4 = token.value; check_token_form(form, W, key4, lang .. " before remove", local_url)
		press("remove_key"); ok(not H.exists("ann"), lang .. ": Remove revokes the helper")
		local off_form = current_form("removed")
		check_plain_state(off_form, W, W.off, local_url, lang .. " removed", true, false)
		ok(count(texts(off_form), key4) == 0, lang .. ": Remove hides the token"); eq(mcp(key4, "ping"), 401, lang .. ": Remove revokes the key")
	end
	core.get_player_information = function() return {lang_code = "en"} end
	local far_ok, away = cmd("far", "helper"); eq(far_ok, false, "distant player: no window")
	ok(type(away) == "string" and #away > 0, "the distant player gets an explanation"); eq(H.exists("far"), false, "no helper key for a distant player")
	codebot.link.set_enabled(false); local ann_ok, off = cmd("ann", "helper"); codebot.link.set_enabled(true)
	eq(ann_ok, false, "the disabled connection opens no window"); ok(off and off ~= away, "the disabled connection has its own explanation")
	ok(off:find("codebot_local_port", 1, true), "the disabled connection says how to enable it")
	end)
	core.get_player_information = old; ann.ip = old_ip; ok(good, err)
	H.remove("ann"); ann.ip = "192.168.1.77"
	local shared_good, shared_err = pcall(function() for _, lang in ipairs({"en", "ru"}) do
		local W = X[lang]; core.get_player_information = function() return {lang_code = lang} end
		shared("network", {"192.168.1.5"}, {ann}, function()
			H.remove("ann"); ok(cmd("ann", "helper"), lang .. ": the shared command opens the window")
			local form = current_form("shared off")
			check_plain_state(form, W, W.off, shared_url, lang .. " shared off", true, false)
			ok(not texts(form):find("127.0.0.1", 1, true) and not texts(form):find("localhost", 1, true), lang .. ": shared address has no localhost")
			press("new_key"); form = current_form("shared new key")
			local tf = named(form, "token"); ok(tf, lang .. ": a shared token field is shown")
			local key = tf.value; check_token_form(form, W, key, lang .. " shared new key", shared_url)
			eq(mcp(key, "ping"), 200, lang .. ": the shared token works")
			ok(not label_text(form):find(shared_url, 1, true), lang .. ": the shared address is not interpolated into the examples")
			for _, fn in ipairs(core.registered_on_leaveplayers) do local info = core.callback_origins[fn]; if info and info.mod == "codebot" then fn(ann.ref, false) end end
			local after = F.read(H.window("ann"))
			check_plain_state(after, W, W.on, shared_url, lang .. " shared after leave", true, true)
			ok(count(texts(after), key) == 0, lang .. ": shared leaving hides the token"); eq(mcp(key, "ping"), 200, lang .. ": shared leaving keeps the key")
			H.remove("ann")
		end)
		shared("network", {}, {ann}, function()
			H.remove("ann"); ok(cmd("ann", "helper"), lang .. ": without a route the command still opens the window")
			local off_form = current_form("no route off")
			check_unavailable(off_form, W, lang .. " no route off", false)
			ok(not texts(off_form):find("127.0.0.1", 1, true) and not texts(off_form):find("localhost", 1, true), lang .. ": no route shows no localhost")
			press_on(ann.ref, "new_key"); ok(not H.exists("ann"), lang .. ": a hidden New key creates no key without a route")
			local held = assert(H.new_key("ann")); ok(cmd("ann", "helper"), lang .. ": without a route the on window opens")
			local on_form = current_form("no route on")
			check_unavailable(on_form, W, lang .. " no route on", true)
			ok(not texts(on_form):find(held, 1, true), lang .. ": without a route no token is shown")
			eq(mcp(held, "ping"), 200, lang .. ": the existing key works without a route")
			press_on(ann.ref, "new_key"); eq(mcp(held, "ping"), 200, lang .. ": a hidden New key leaves the existing key intact")
			ok(H.exists("ann"), lang .. ": the helper stays on")
			press_on(ann.ref, "remove_key"); ok(not H.exists("ann"), lang .. ": Remove still works without a route")
			eq(mcp(held, "ping"), 401, lang .. ": Remove revokes the existing key without a route")
			check_unavailable(current_form("no route removed"), W, lang .. " no route removed", false)
			H.remove("ann")
		end)
	end end)
	core.get_player_information = old; ann.ip = old_ip; ok(shared_good, shared_err)
end)


-- Synthetic third language (only in an isolated copy with locale/web/de.json and the two .tr files).
if core.settings:get_bool("codebot_test_synthetic_locale") then
	test("locale: editor form, errors and de-DE player language", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		local old_info, old_url, old_win = core.get_player_information, codebot.settings.editor_url, core.get_player_window_information
		core.get_player_information = function() return {lang_code = "de-DE"} end
		local good, err = pcall(function()
			online({ann}, function()
				codebot.editor.open("ann", a.id); local w = window(ann)
				local parts = {}
				for _, e in ipairs(w.form().elements) do if e.label then parts[#parts + 1] = F.plain(e.label) end end
				local labels = table.concat(parts, "\n")
				ok(labels:find("Blöcke", 1, true), "German Blocks tab: " .. labels:sub(1, 500))
				ok(labels:find("Einstellungen", 1, true), "German settings tab")
				w.click("tab", {type = "settings"})
				parts = {}
				for _, e in ipairs(w.form().elements) do if e.label then parts[#parts + 1] = F.plain(e.label) end end
				labels = table.concat(parts, "\n")
				ok(labels:find("Schwerkraft", 1, true), "German settings labels: " .. labels:sub(1, 500))
				w.click("tab", {type = "web"})
				codebot.settings.editor_url = "https://example.org/"
				codebot.editor.open("ann", a.id); w = window(ann)
				local _, e = w.find("open_web")
				ok(e and e.url:find("&l=de%-DE", 1), "the form preserves de-DE in the share link: " .. tostring(e and e.url))
				codebot.settings.editor_url = old_url
				codebot.editor.open("ann", a.id); w = window(ann)
				w.type({}, "nonsense", "web_paste"); w.click("web_load"); T.wait(0.1)
				local error_text = false
				for _, el in ipairs(w.form().elements) do if el.label and F.plain(el.label):find("Programm", 1, true) then error_text = true end end
				ok(error_text, "German error message in the form")
				eq(table.concat(F.problems(w.form()), "; "), "", "German form layout")
				eq(table.concat(F.text_problems(w.form(), 1), "; "), "", "German form text fit")
				-- Compact gravity may use translator-provided compact strings or fall back to the normal label.
				core.get_player_window_information = function() return {size = {x = 1280, y = 720}, real_gui_scaling = 2, max_formspec_size = {x = 20, y = 13}} end
				w.click("tab", {type = "settings"})
				eq(table.concat(F.problems(w.form()), "; "), "", "German compact gravity layout")
				eq(table.concat(F.text_problems(w.form(), 2), "; "), "", "German compact gravity text fit")
			end)
		end)
		core.get_player_information, codebot.settings.editor_url = old_info, old_url
		core.get_player_window_information = old_win
		if not good then error(err, 0) end
	end)

	test("locale: MCP blocks resolve pt-BR to pt_BR translations", function()
		local a, ann = agent("ann", N("dig")), player("ann")
		local old = core.get_player_information
		helped({ann}, function()
			core.get_player_information = function() return {lang_code = "pt-BR"} end
			local key = assert(codebot.helper.new_key("ann"))
			local text, bad = tool(key, "blocks"); ok(not bad, tostring(text))
			local by = {}
			for _, e in ipairs(core.parse_json(text)) do by[e.type] = e end
			eq(by.move.hint, "O bot de teste anda tantos passos. Um passo é um bloco do mundo. Se algo estiver no caminho, ele para.", "Portuguese move hint")
			eq(by.dig.hint, codebot.labels.hint("dig", "en"), "missing pt_BR hint falls back to English")
		end)
		core.get_player_information = old
	end)

	test("locale: MCP block hints use the player's German translations", function()
		local a, ann = agent("ann", N("dig")), player("ann")
		local old = core.get_player_information
		helped({ann}, function()
			core.get_player_information = function() return {lang_code = "de-DE"} end
			local key = assert(codebot.helper.new_key("ann"))
			local text, bad = tool(key, "blocks"); ok(not bad, tostring(text))
			local list = core.parse_json(text); local by = {}
			for _, e in ipairs(list) do by[e.type] = e end
			eq(by.move.hint, "Der Testbot geht so viele Schritte. Ein Schritt ist ein Block der Welt. Wenn etwas im Weg ist, bleibt er stehen.", "German move hint")
			eq(by.dig.hint, codebot.labels.hint("dig", "en"), "untranslated block hint falls back to English")
			local list_code, list_data = mcp(key, "tools/list"); eq(list_code, 200)
			local names = {} for _, t in ipairs(list_data.result.tools) do names[#names + 1] = t.name end
			table.sort(names); eq(names, {"blocks", "example", "hint", "look", "task"}, "MCP tool identifiers stay stable")
		end)
		core.get_player_information = old
	end)
end

-- Automatic in-process worker: behaviour through the real listener and a test mod that can freeze Codebot's steps.
local function worker_ctl()
	local ctl = rawget(_G, "aaa_codebot_singleplayer")
	return type(ctl) == "table" and ctl or nil
end
local WORKER_PORT = tonumber(core.settings:get("codebot_local_port"))
local function worker_async(method, path, body, headers, timeout)
	local req = {url = ("http://127.0.0.1:%d%s"):format(WORKER_PORT, path), method = method, timeout = timeout or 3}
	if body then req.data = body end
	if headers then req.extra_headers = headers end
	local box = {done = false}
	T.http.fetch(req, function(r) box.response = r; box.done = true; box.finished = core.get_us_time() end)
	return box
end
local function worker_http(method, path, body, headers, timeout)
	local box = worker_async(method, path, body, headers, timeout)
	local deadline = core.get_us_time() + ((timeout or 3) + 2) * 1000000
	while not box.done and core.get_us_time() < deadline do T.wait(0.05) end
	return box.response
end
local function worker_json(res)
	if not res or type(res.data) ~= "string" or res.data == "" then return nil end
	local ok, parsed = pcall(core.parse_json, res.data)
	return ok and parsed or nil
end
local WORKER_API_HEADERS = {"Content-Type: application/json", "Origin: http://127.0.0.1:" .. tostring(WORKER_PORT)}
local function worker_api(payload, timeout)
	local res = worker_http("POST", "/api", codebot.json.encode(payload), WORKER_API_HEADERS, timeout)
	return worker_json(res), res and res.code
end
local function worker_mcp(token, method, params, id, timeout)
	local payload = {jsonrpc = "2.0", id = id or 1, method = method}
	if params ~= nil then payload.params = params end
	local headers = {"Content-Type: application/json"}
	if token then headers[#headers + 1] = "Authorization: Bearer " .. token end
	local res = worker_http("POST", "/mcp", codebot.json.encode(payload), headers, timeout)
	return res and res.code or nil, worker_json(res)
end
local function worker_tool(token, name, args, id, timeout)
	local code, data = worker_mcp(token, "tools/call", {name = name, arguments = args or {}}, id or 10, timeout)
	ok(code == 200 and data and data.result, "MCP tool " .. name .. " HTTP " .. tostring(code))
	return data.result.content[1].text, data.result.isError == true
end
local function wait_worker(what, seconds, fn)
	local deadline = core.get_us_time() + seconds * 1000000
	while core.get_us_time() < deadline do
		local value = fn()
		if value then return value end
		T.wait(0.05)
	end
	error("never happened: " .. what, 2)
end
local function with_worker(players, fn)
	local ctl = assert(worker_ctl(), "the single-player test mod must load before Codebot")
	ok(ctl.registered > 0, "the test mod wraps Codebot's globalsteps")
	local old_info, old_lookup = core.get_player_information, core.get_player_by_name
	local good, err = xpcall(function()
		online(players, function()
			local fine, why = xpcall(function() fn(ctl) end, debug.traceback)
			ctl.resume()
			if not fine then error(why, 0) end
		end)
	end, debug.traceback)
	ctl.resume()
	core.get_player_information, core.get_player_by_name = old_info, old_lookup
	for _, p in ipairs(players) do
		local n = p:get_player_name()
		codebot.helper.remove(n)
		codebot.link.forget(n)
	end
	if not good then error(err, 0) end
end

local function worker_wait_deferred(key, id, want, seconds)
	local deadline = core.get_us_time() + (seconds or 4) * 1000000
	local last = nil
	while core.get_us_time() < deadline do
		local r = worker_api({t = key, ["do"] = "hello"}, 2)
		if r and r.deferred then
			last = r.deferred
			if r.ok and r.deferred.id == id and r.deferred.status == want then return r end
		end
		T.wait(0.2)
	end
	error("deferred job did not reach " .. tostring(want) .. ": " .. codebot.json.encode(last or {}), 2)
end

local function worker_state_harness(session, skew, forward)
	local mod = core.get_modpath("codebot")
	local worker_state = dofile(mod .. "/src/worker_state.lua")
	local worker_rules = dofile(mod .. "/src/worker_rules.lua")
	local worker_protocol = dofile(mod .. "/src/worker_protocol.lua")
	local offset = skew or 0
	local clock = {worker = 10000000, game = 10000000 + offset, wall = 1000}
	local raw_key = "0123456789abcdef0123456789abcdef"
	local h = {
		state = nil, clock = clock, rules = worker_rules, protocol = worker_protocol,
		raw_key = raw_key, digest = core.sha1(raw_key), session = session, bot = "a1", offset = offset,
	}
	h.state = worker_state.new({
		json = codebot.json, parse_json = core.parse_json, httpd = codebot.httpd,
		short = codebot.short, share = codebot.share, worker_rules = worker_rules,
		worker_view = {validate = function() return true end},
		now = function() return clock.worker end,
		wall = function() return clock.wall end,
		sha1 = core.sha1,
		forward = forward,
	})
	assert(h.state.init({session = session, port = 18322, share = "off"}))
	assert(h.state.snapshot({
		version = 1, session = session, seq = 1, tick_at = clock.game,
		bots = {[h.bot] = {id = h.bot, name = "Bot", program = {}, state = "idle"}},
		links = {[h.digest] = {bot = h.bot, name = "Bot", language = "en"}},
		helpers = {}, blocks = {},
	}))
	function h.api(payload)
		return core.parse_json(h.state.api(codebot.json.encode(payload)))
	end
	function h.tick()
		clock.game = clock.worker + offset
		return h.state.tick({session = session, tick_at = clock.game})
	end
	return h
end


if core.settings:get_bool("codebot_test_synthetic_locale") then
	test("locale: paused worker uses translated messages and old views fall back to English", function()
		local h = worker_state_harness("locale-worker", 0, nil)
		h.state.snapshot({
			version = 1, session = h.session, seq = 2, tick_at = h.clock.game,
			bots = {[h.bot] = {id = h.bot, name = "Bot", program = {}, state = "idle"}},
			links = {[h.digest] = {bot = h.bot, name = "Bot", language = "de"}},
			helpers = {}, blocks = {},
			messages = {de = {
				paused = "Die Testwelt ist pausiert. Setze fort.",
				busy = "Bitte eine Testsekunde warten.",
				invalid = "Ungültiger Testwert.",
				program_error = "Testprogrammfehler: @1",
			}},
		})
		h.clock.worker = h.clock.worker + 2000001
		local paused = h.api({t = h.raw_key, ["do"] = "load", code = code_of(N("come"))})
		eq(paused and paused.error, "paused", "paused action")
		eq(paused and paused.message, "Die Testwelt ist pausiert. Setze fort.", "worker paused message in German")
		h.clock.worker = h.clock.worker + 50000
		eq(h.tick(), true, "fresh heartbeat accepted")
		for _, oldLang in ipairs({"de", "ru"}) do
			local old = worker_state_harness("locale-worker-old-" .. oldLang, 0, nil)
			-- An older view has no messages table at all.
			old.state.snapshot({
				version = 1, session = old.session, seq = 2, tick_at = old.clock.game,
				bots = {[old.bot] = {id = old.bot, name = "Bot", program = {}, state = "idle"}},
				links = {[old.digest] = {bot = old.bot, name = "Bot", language = oldLang}},
				helpers = {}, blocks = {},
			})
			old.clock.worker = old.clock.worker + 2000001
			local legacy = old.api({t = old.raw_key, ["do"] = "load", code = code_of(N("come"))})
			eq(legacy and legacy.error, "paused", "old view still works " .. oldLang)
			eq(legacy and legacy.message, "The world is paused. Resume the game and try again.", "old view falls back to English without messages even for " .. oldLang)
		end
	end)
end

local worker_test_mode = core.settings:get("codebot_test_worker_mode") or "active"
if core.is_singleplayer() and codebot.settings.local_share == "off" and worker_test_mode ~= "fallback" then
	test("worker: automatic worker serves frozen game steps", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		with_worker({ann}, function(ctl)
			local link_key = assert(codebot.link.key("ann", a.id))
			local helper_key = assert(codebot.helper.new_key("ann"))
			T.wait(1.2)
			ctl.pause()
			T.wait(2.4)
			local page = worker_http("GET", "/", nil, nil, 2)
			ok(page and page.code == 200, "the worker serves the page while Codebot's game steps are frozen")
			ok(page.data and page.data:find("<title>Codebot</title>", 1, true), "the page belongs to Codebot")
			local wf = dofile(core.get_modpath("codebot") .. "/src/web_files.lua")
			local blob = assert(wf.blob(wf.collect(core.get_modpath("codebot") .. "/web")))
			local pos, html_kind = 1, nil
			local function field(max, what)
				local a, b, c, d = blob:byte(pos, pos + 3)
				local n = a * 16777216 + b * 65536 + c * 256 + d
				pos = pos + 4
				ok(n <= max, "web bundle field " .. what .. " is bounded")
				local v = blob:sub(pos, pos + n - 1); pos = pos + n
				return v
			end
			while pos <= #blob do
				local path = field(4096, "path")
				local kind = field(256, "type")
				field(4000000, "data")
				if path == "/" then html_kind = kind end
			end
			ok(type(html_kind) == "string" and html_kind:lower():find("^text/html", 1) ~= nil,
				"the bundle keeps the real text/html Content-Type for /: " .. tostring(html_kind))
			local hello = worker_api({t = link_key, ["do"] = "hello"}, 2)
			ok(hello and hello.ok, "the worker answers hello while paused")
			eq(hello.world, "paused")
			eq(hello.name, "Bot", "the public bot name in a worker answer")
			local run = worker_api({t = link_key, ["do"] = "run"}, 2)
			ok(run and not run.ok, "a paused action is refused")
			eq(run.error, "paused"); eq(run.world, "paused")
			local draft = worker_api({t = link_key, ["do"] = "draft", code = code_of(N("come"))}, 2)
			ok(draft and draft.ok, "draft edits work while paused")
			local code, _ = worker_mcp(helper_key, "ping", nil, 1, 2); eq(code, 200)
			local null_headers = {"Content-Type: application/json", "Authorization: Bearer " .. helper_key}
			local null_id = worker_http("POST", "/mcp", '{"jsonrpc":"2.0","id":null,"method":"ping"}', null_headers, 2)
			eq(null_id and null_id.code, 400, "MCP id:null is an invalid request")
			local null_body = worker_json(null_id)
			eq(null_body and null_body.error and null_body.error.code, -32600)
			local notice = worker_http("POST", "/mcp", '{"jsonrpc":"2.0","method":"ping"}', null_headers, 2)
			eq(notice and notice.code, 202, "MCP without an id is a notification")
			local bad = worker_api({t = string.rep("0", 32), ["do"] = "hello"}, 2)
			ok(bad and not bad.ok); eq(bad.error, "key")
			eq(worker_mcp(string.rep("0", 32), "ping", nil, 2, 2), 401)
			eq(worker_mcp(link_key, "ping", nil, 3, 2), 401, "a page key is not a helper key")
			local cross = worker_api({t = helper_key, ["do"] = "hello"}, 2)
			ok(cross and not cross.ok); eq(cross.error, "key", "a helper key is not a page key")
			ctl.resume()
			T.wait(0.8)
			wait_worker("an active hello after resume", 2, function()
				local r = worker_api({t = link_key, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
			eq(codebot.runtime.status(a.id), "idle", "a paused run never reaches the game")
			eq(types(a.program.body), "dig")
			eq(worker_http("GET", "/", nil, nil, 2).code, 200)
		end)
	end)

	test("worker: all five tools, drafts, language and resume keep state", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		with_worker({ann}, function(ctl)
			local old_info = core.get_player_information
			core.get_player_information = function(n)
				if n == "ann" then return {lang_code = "ru"} end
				return old_info(n)
			end
			local good, err = xpcall(function()
				local link_key = assert(codebot.link.key("ann", a.id))
				local helper_key = assert(codebot.helper.new_key("ann"))
				T.wait(1.2)
				ctl.pause()
				T.wait(2.4)
				local code, listed = worker_mcp(helper_key, "tools/list", {}, 2, 2)
				eq(code, 200)
				local names = {}
				for _, t in ipairs(listed.result.tools) do names[#names + 1] = t.name end
				table.sort(names)
				eq(names, {"blocks", "example", "hint", "look", "task"})
				local blocks, bad = worker_tool(helper_key, "blocks", {}, 3, 2)
				ok(not bad); ok(blocks:find("[\208-\209]"), "the Russian block catalogue is in the worker")
				local hint, bad2 = worker_tool(helper_key, "hint", {text = "Подсказка"}, 4, 2); ok(not bad2)
				local task, bad3 = worker_tool(helper_key, "task", {title = "Задание", text = "Сделай."}, 5, 2); ok(not bad3)
				local example, bad4 = worker_tool(helper_key, "example", {title = "Пример", program = {{type = "dig"}, {type = "move"}}}, 6, 2); ok(not bad4)
				T.wait(1.1)
				local look = worker_tool(helper_key, "look", {}, 7, 2)
				local looked = core.parse_json(look)
				eq(looked.world, "paused"); ok(looked.snapshot); eq(looked.state, "idle"); eq(looked.bot, "Bot")
				local draft = worker_api({t = link_key, ["do"] = "draft", code = code_of(N("come"))}, 2)
				ok(draft and draft.ok)
				look = worker_tool(helper_key, "look", {}, 8, 2); looked = core.parse_json(look)
				ok(looked.draft and looked.draft[1].type == "come", "the worker sees the draft")
				local page = worker_api({t = link_key, ["do"] = "hello", seen = 0}, 2)
				ok(page and page.ok); eq(page.world, "paused")
				ok(page.news and page.news.hint == "Подсказка" and page.news.task and page.news.example)
				local n = page.news.n
				local ack = worker_api({t = link_key, ["do"] = "task_done", n = n}, 2); ok(ack and ack.ok)
				local ex = worker_api({t = link_key, ["do"] = "example_opened", n = n}, 2); ok(ex and ex.ok)
				look = worker_tool(helper_key, "look", {}, 9, 2); looked = core.parse_json(look)
				eq(looked.task.done, true); eq(looked.example.state, "opened")
				local got = worker_api({t = link_key, ["do"] = "get", seen = n}, 2)
				ok(got and got.ok and got.code)
				ok(got.news and got.news.n > n, "acknowledgements grow news numbering")
				local last_n = got.news.n
				ctl.resume()
				wait_worker("an active hello after resume", 2, function()
					local r = worker_api({t = link_key, ["do"] = "hello", seen = last_n}, 2)
					return r and r.ok and r.world == "active" and r
				end)
				look = worker_tool(helper_key, "look", {}, 10, 2); looked = core.parse_json(look)
				eq(looked.world, "active"); eq(looked.hint, "Подсказка"); eq(looked.task.title, "Задание")
				local again = worker_api({t = link_key, ["do"] = "hello", seen = last_n}, 2)
				ok(again and again.ok and not again.news, "resume does not duplicate news after the last acknowledged number")
				local loaded = worker_api({t = link_key, ["do"] = "load", code = code_of(N("move"))}, 4)
				ok(loaded and loaded.ok, "the game accepts actions after resume")
				wait_worker("the game loaded the program", 2, function() return types(a.program.body) == "move" end)
				looked = core.parse_json(worker_tool(helper_key, "look", {}, 11, 2))
				eq(looked.program[1].type, "move", "look sees the new program without waiting")
			end, debug.traceback)
			core.get_player_information = old_info
			if not good then error(err, 0) end
		end)
	end)

	test("worker: expired helper key is rejected while paused", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		with_worker({ann}, function(ctl)
			local real_os = os.time
			local shifted = function(x) if x ~= nil then return real_os(x) end return real_os() - 61 * 86400 end
			os.time = shifted
			local ok_setup, key_or_err = pcall(function()
				local link_key = assert(codebot.link.key("ann", a.id))
				local helper_key = assert(codebot.helper.new_key("ann"))
				T.wait(1.2)
				return {link_key = link_key, helper_key = helper_key}
			end)
			os.time = real_os
			if not ok_setup then error(key_or_err, 0) end
			ctl.pause(); T.wait(2.4)
			local code, data = worker_mcp(key_or_err.helper_key, "ping", nil, 1, 2)
			eq(code, 401, "an expired helper key is unauthorized while paused")
			ok(data and data.error, "an MCP error is returned")
			local page = worker_api({t = key_or_err.link_key, ["do"] = "hello"}, 2)
			ok(page and page.ok, "the non-expiring page key still reaches the worker")
		end)
	end)

	test("worker: offline helper and revocation are enforced", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		with_worker({ann}, function(ctl)
			local link_key = assert(codebot.link.key("ann", a.id))
			local helper_key = assert(codebot.helper.new_key("ann"))
			T.wait(1.2)
			-- Hide the player from game code so the next authoritative snapshot marks the helper away.
			local lookup = core.get_player_by_name
			core.get_player_by_name = function(n)
				if n == "ann" then
					local info = debug.getinfo(2, "S")
					if info and type(info.source) == "string"
							and info.source:gsub("\\", "/"):find("mods/codebot/", 1, true) then return nil end
				end
				return lookup(n)
			end
			T.wait(1.2)
			ctl.pause(); T.wait(2.4)
			local code = worker_mcp(helper_key, "ping", nil, 1, 2); eq(code, 200, "offline helper keeps the protocol")
			local text, is_error = worker_tool(helper_key, "look", {}, 2, 2)
			ok(is_error, "offline helper cannot use tools")
			ok(text:lower():find("world", 1, true) and text:lower():find("start", 1, true), "the tool asks to start the world: " .. tostring(text))
			ok(not text:find("ann", 1, true), "the offline tool leaks no player name")
			core.get_player_by_name = lookup
			ctl.resume()
			wait_worker("the helper returns online", 3, function()
				local c, _ = worker_mcp(helper_key, "ping", nil, 3, 2)
				return c == 200 and (function()
					local t, e = worker_tool(helper_key, "look", {}, 4, 2)
					return not e and t
				end)() and true
			end)
			-- Revocation while paused must invalidate the existing view immediately.
			T.wait(0.8)
			ctl.pause(); T.wait(2.4)
			eq(worker_mcp(helper_key, "ping", nil, 5, 2), 200)
			local before = worker_api({t = link_key, ["do"] = "hello"}, 2); ok(before and before.ok)
			codebot.helper.remove("ann")
			codebot.link.forget("ann")
			wait_worker("the revoked helper key is refused", 2, function()
				return worker_mcp(helper_key, "ping", nil, 6, 2) == 401
			end)
			local gone = wait_worker("the revoked page key is forgotten", 2, function()
				local r = worker_api({t = link_key, ["do"] = "hello"}, 2)
				return r and not r.ok and r.error == "key" and r
			end)
			eq(gone.error, "key")
		end)
	end)

	test("worker: a large snapshot cannot delay an access revocation", function()
		local a = agent("ann", N("move"))
		local huge = {}
		for i = 1, 220 do huge[i] = N("say", nil, {text = string.rep("x", 230)}) end
		for _ = 1, 3 do
			local rec = assert(codebot.registry.create("ann", HOME, 0))
			rec.program = {version = 1, body = huge}
			codebot.registry.touch(rec.id, true)
		end
		local ann = player("ann")
		with_worker({ann}, function(ctl)
			local link_key = assert(codebot.link.key("ann", a.id))
			local old_helper = assert(codebot.helper.new_key("ann"))
			wait_worker("the large snapshot is active", 8, function()
				local r = worker_api({t = link_key, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
			wait_worker("the old helper key works before the change", 6, function()
				return worker_mcp(old_helper, "ping", nil, 10, 2) == 200
			end)
			ctl.pause()
			local new_helper = assert(codebot.helper.new_key("ann"))
			T.wait(2.4)
			local old_code = worker_mcp(old_helper, "ping", nil, 1, 2)
			ok(old_code ~= 200, "the replaced helper key is refused during the paused large update: " .. tostring(old_code))
			ctl.resume()
			wait_worker("the new helper key works after resume", 6, function()
				local c = worker_mcp(new_helper, "ping", nil, 2, 2)
				return c == 200
			end)
			eq(worker_mcp(old_helper, "ping", nil, 3, 2), 401, "the replaced key stays invalid after resume")
			wait_worker("the page link still works after resume", 4, function()
				local r = worker_api({t = link_key, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
		end)
	end)

	test("worker: extending helper expiry does not revoke the view", function()
		local a = agent("ann", N("dig"))
		local huge = {}
		for i = 1, 220 do huge[i] = N("say", nil, {text = string.rep("x", 230)}) end
		for _ = 1, 2 do
			local rec = assert(codebot.registry.create("ann", HOME, 0))
			rec.program = {version = 1, body = huge}
			codebot.registry.touch(rec.id, true)
		end
		local ann = player("ann")
		with_worker({ann}, function(ctl)
			local real_os = os.time
			os.time = function(x) if x ~= nil then return real_os(x) end return real_os() - 3 * 86400 end
			local got_keys, keys = pcall(function()
				return {link = assert(codebot.link.key("ann", a.id)), helper = assert(codebot.helper.new_key("ann"))}
			end)
			os.time = real_os
			if not got_keys then error(keys, 0) end
			-- Do not use the helper key here: a successful MCP call records today's use and would hide the extension.
			wait_worker("the large snapshot has the helper scope", 8, function()
				local r = worker_api({t = keys.link, ["do"] = "hello"}, 2)
				return r and r.ok and r.helper == true and r
			end)
			ctl.pause()
			eq(codebot.helper.mark_used_digest(core.sha1(keys.helper)), true)
			T.wait(0.3)
			eq(worker_mcp(keys.helper, "ping", nil, 21, 2), 200,
				"extending a key must not send an urgent revocation while its update waits")
			ctl.resume()
			wait_worker("the extended key still answers after resume", 6, function()
				return worker_mcp(keys.helper, "ping", nil, 22, 2) == 200
			end)
		end)
	end)

	test("worker: adding a bot does not revoke the view", function()
		local a = agent("ann", N("dig"))
		local huge = {}
		for i = 1, 220 do huge[i] = N("say", nil, {text = string.rep("x", 230)}) end
		for _ = 1, 2 do
			local rec = assert(codebot.registry.create("ann", HOME, 0))
			rec.program = {version = 1, body = huge}
			codebot.registry.touch(rec.id, true)
		end
		local ann = player("ann")
		with_worker({ann}, function(ctl)
			local link_key = assert(codebot.link.key("ann", a.id))
			local helper_key = assert(codebot.helper.new_key("ann"))
			wait_worker("the initial helper key works in the large snapshot", 8, function()
				return worker_mcp(helper_key, "ping", nil, 20, 2) == 200
			end)
			ctl.pause()
			local extra = assert(codebot.registry.create("ann", HOME, 0))
			extra.name = "Extra"
			extra.program = {version = 1, body = {N("move")}}
			codebot.registry.touch(extra.id, true)
			codebot.registry.access_changed()
			T.wait(0.3)
			eq(worker_mcp(helper_key, "ping", nil, 21, 2), 200,
				"adding a bot must not send an urgent revocation")
			ctl.resume()
			wait_worker("the game is active after adding a bot", 6, function()
				local r = worker_api({t = link_key, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
			T.wait(1.0)
			local text, bad = worker_tool(helper_key, "look", {bot = "Bot"}, 22, 2)
			eq(bad, false, text)
			local looked = core.parse_json(text)
			local found = false
			for _, name in ipairs(looked.bots or {}) do if name == "Extra" then found = true end end
			ok(found, "the added bot is in the next snapshot: " .. tostring(text))
		end)
	end)

	test("worker: removing a bot from the helper scope revokes the view", function()
		local a = agent("ann", N("dig"))
		local huge = {}
		for i = 1, 220 do huge[i] = N("say", nil, {text = string.rep("x", 230)}) end
		for _ = 1, 2 do
			local rec = assert(codebot.registry.create("ann", HOME, 0))
			rec.program = {version = 1, body = huge}
			codebot.registry.touch(rec.id, true)
		end
		local extra = assert(codebot.registry.create("ann", HOME, 0))
		extra.name = "Extra"
		extra.program = {version = 1, body = {N("move")}}
		codebot.registry.touch(extra.id, true)
		local ann = player("ann")
		with_worker({ann}, function(ctl)
			local helper_key = assert(codebot.helper.new_key("ann"))
			wait_worker("the initial helper key works in the large snapshot", 8, function()
				return worker_mcp(helper_key, "ping", nil, 20, 2) == 200
			end)
			local before_text, before_bad = worker_tool(helper_key, "look", {bot = "Extra"}, 21, 2)
			eq(before_bad, false, before_text)
			ctl.pause()
			codebot.item.pack(extra.id)
			T.wait(0.3)
			local shrink_code = worker_mcp(helper_key, "ping", nil, 22, 2)
			if shrink_code == 503 then
				-- The old view was revoked while the replacement waits in the channel.
			else
				eq(shrink_code, 200, "a revoked view is either unavailable or already replaced")
				local _, extra_bad = worker_tool(helper_key, "look", {bot = "Extra"}, 23, 2)
				ok(extra_bad == true, "look must not reach Extra after the shrink")
			end
			ctl.resume()
			wait_worker("the helper answers again after the shrink update", 6, function()
				return worker_mcp(helper_key, "ping", nil, 24, 2) == 200
			end)
			local after_text, after_bad = worker_tool(helper_key, "look", {bot = "Bot"}, 25, 2)
			eq(after_bad, false, after_text)
			local after = core.parse_json(after_text)
			local still = false
			for _, name in ipairs(after.bots or {}) do if name == "Extra" then still = true end end
			ok(not still, "the removed bot leaves the next snapshot")
		end)
	end)

	test("worker: pending actions expire without blocking or replay", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		with_worker({ann}, function(ctl)
			local link_key = assert(codebot.link.key("ann", a.id))
			local helper_key = assert(codebot.helper.new_key("ann"))
			T.wait(1.2)
			ctl.pause()
			local start = core.get_us_time()
			local function start_api(payload, timeout)
				return worker_async("POST", "/api", codebot.json.encode(payload), WORKER_API_HEADERS, timeout)
			end
			local run_box = start_api({t = link_key, ["do"] = "run", code = code_of(N("move"))}, 4)
			local page_box = worker_async("GET", "/", nil, nil, 2)
			local mcp_box = worker_async("POST", "/mcp", codebot.json.encode({jsonrpc = "2.0", id = 2, method = "ping"}), {"Content-Type: application/json", "Authorization: Bearer " .. helper_key}, 2)
			wait_worker("the concurrent page and MCP requests finish", 1.5, function() return page_box.done and mcp_box.done end)
			ok(page_box.response and page_box.response.code == 200, "a pending action does not block the page")
			ok(mcp_box.response and mcp_box.response.code == 200, "a pending action does not block MCP")
			ok((page_box.finished or 0) - start < 1500000, "the worker answers a concurrent request promptly")
			local burst = {}
			for i = 1, 20 do burst[i] = start_api({t = link_key, ["do"] = "run", code = code_of(N("move"))}, 4) end
			wait_worker("all pending requests and callbacks finish", 6, function()
				if not run_box.done then return false end
				for _, b in ipairs(burst) do if not b.done then return false end end
				return true
			end)
			local parsed = worker_json(run_box.response)
			ok(parsed and not parsed.ok and parsed.error == "paused", "the pending action itself is rejected with error=paused")
			for i, b in ipairs(burst) do
				ok(b.done, "burst callback " .. i .. " was called")
				local r = worker_json(b.response)
				if r then ok(not r.ok, "no overflow action is accepted") end
			end
			ctl.resume()
			T.wait(1.0)
			eq(codebot.runtime.status(a.id), "idle", "expired actions never run after resume")
			eq(types(a.program.body), "dig")
			wait_worker("hello becomes active after resume", 2, function()
				local r = worker_api({t = link_key, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
		end)
	end)
	test("worker: deferred send advertises capability and validates requests", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		with_worker({ann}, function(ctl)
			local key = assert(codebot.link.key("ann", a.id))
			local active = wait_worker("the worker is active", 8, function()
				local r = worker_api({t = key, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
			eq(active.can_defer, true, "active hello advertises deferred sends")
			local got = worker_api({t = key, ["do"] = "get"}, 2)
			ok(got and got.ok, "active get")
			eq(got.can_defer, true, "active get advertises deferred sends")
			eq(got.deferred, nil, "no deferred record before a send")
			local active_defer = worker_api({t = key, ["do"] = "defer", mode = "load", code = code_of(N("move"))}, 2)
			ok(active_defer and not active_defer.ok, "an active world rejects deferred send")
			eq(active_defer.error, "already_active", "an active world reports already_active")
			eq(types(a.program.body), "dig", "the rejected active defer changed nothing")

			ctl.pause(); T.wait(2.4)
			local paused = worker_api({t = key, ["do"] = "hello"}, 2)
			ok(paused and paused.ok, "paused hello")
			eq(paused.world, "paused")
			eq(paused.can_defer, true, "paused hello advertises deferred sends")
			local invalid = {
				{t = key, ["do"] = "defer"},
				{t = key, ["do"] = "defer", mode = "load"},
				{t = key, ["do"] = "defer", mode = "other", code = code_of(N("move"))},
				{t = key, ["do"] = "defer", mode = "load", code = "not a program"},
			}
			for i, payload in ipairs(invalid) do
				local r = worker_api(payload, 2)
				ok(r and not r.ok, "malformed deferred request rejected: " .. i)
			end
			T.wait(1.1)
			local after = worker_api({t = key, ["do"] = "hello"}, 2)
			ok(after and after.ok, "hello after malformed requests")
			eq(after.deferred, nil, "malformed requests create no deferred record")
			eq(types(a.program.body), "dig", "malformed requests change nothing")
		end)
	end)

	test("worker: deferred load and run happen once after resume", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		local b = assert(codebot.registry.create("ann", HOME, 0))
		b.program = prog(N("dig")); codebot.registry.touch(b.id, true)
		local rev_a, rev_b = codebot.registry.revision(a.id), codebot.registry.revision(b.id)
		with_worker({ann}, function(ctl)
			local ka = assert(codebot.link.key("ann", a.id))
			local kb = assert(codebot.link.key("ann", b.id))
			wait_worker("the load target is active", 8, function()
				local r = worker_api({t = ka, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
			wait_worker("the run target is active", 8, function()
				local r = worker_api({t = kb, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
			ctl.pause(); T.wait(2.4)
			local code_load = code_of(N("move"))
			local code_run = code_of(N("wait", nil, {sec = 60}))
			local la = worker_api({t = ka, ["do"] = "defer", mode = "load", code = code_load}, 2)
			ok(la and la.ok and type(la.deferred) == "table", "deferred load accepted")
			eq(la.deferred.mode, "load"); eq(la.deferred.status, "waiting")
			ok(type(la.deferred.id) == "string" and #la.deferred.id > 0, "opaque job id")
			local rb = worker_api({t = kb, ["do"] = "defer", mode = "run", code = code_run}, 2)
			ok(rb and rb.ok and type(rb.deferred) == "table", "deferred run accepted")
			eq(rb.deferred.mode, "run"); eq(rb.deferred.status, "waiting")
			ok(type(rb.deferred.id) == "string" and #rb.deferred.id > 0, "opaque run job id")
			local enc_a, enc_b = codebot.json.encode(la), codebot.json.encode(rb)
			ok(not enc_a:find(ka, 1, true) and not enc_a:find(code_load, 1, true), "the deferred record leaks no key or program")
			ok(not enc_b:find(kb, 1, true) and not enc_b:find(code_run, 1, true), "the run record leaks no key or program")
			eq(types(a.program.body), "dig"); eq(types(b.program.body), "dig")
			eq(codebot.registry.revision(a.id), rev_a); eq(codebot.registry.revision(b.id), rev_b)
			eq(codebot.runtime.status(a.id), "idle"); eq(codebot.runtime.status(b.id), "idle")
			local ha = worker_api({t = ka, ["do"] = "hello"}, 2)
			ok(ha and ha.ok, "hello while waiting")
			eq(ha.deferred and {ha.deferred.id, ha.deferred.mode, ha.deferred.status},
				{la.deferred.id, "load", "waiting"})

			-- No browser request between the defer calls and the first fresh heartbeat. Resume only the game.
			ctl.resume()
			wait_worker("the deferred load reaches the game", 5, function()
				return types(a.program.body) == "move"
			end)
			wait_worker("the deferred run starts the bot", 5, function()
				return types(b.program.body) == "wait" and codebot.runtime.status(b.id) == "running"
			end)
			T.wait(0.3)
			eq(codebot.registry.revision(a.id), rev_a + 1, "load installed exactly once")
			eq(codebot.registry.revision(b.id), rev_b + 1, "run installed exactly once")
			eq(codebot.runtime.status(a.id), "idle", "load mode does not start the bot")
			local da = worker_wait_deferred(ka, la.deferred.id, "done", 4)
			eq(da.world, "active"); eq(da.can_defer, true)
			local db = worker_wait_deferred(kb, rb.deferred.id, "done", 4)
			eq(db.world, "active")
			codebot.runtime.stop(b.id)
		end)
	end)

	test("worker: deferred cancel, stale id and duplicate requests", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		local rev = codebot.registry.revision(a.id)
		with_worker({ann}, function(ctl)
			local key = assert(codebot.link.key("ann", a.id))
			local active = wait_worker("the worker is active", 8, function()
				local r = worker_api({t = key, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
			eq(active.can_defer, true, "deferred capability")
			ctl.pause(); T.wait(2.4)
			local code_a, code_b = code_of(N("move")), code_of(N("come"))
			local first = worker_api({t = key, ["do"] = "defer", mode = "load", code = code_a}, 2)
			ok(first and first.ok and first.deferred and first.deferred.status == "waiting", "first deferred job waits")
			local id1 = first.deferred.id
			local dup = worker_api({t = key, ["do"] = "defer", mode = "run", code = code_b}, 2)
			ok(dup and not dup.ok, "a duplicate send cannot replace the waiting job")
			eq(dup.error, "already_waiting", "a duplicate send reports already_waiting")
			local h = worker_api({t = key, ["do"] = "hello"}, 2)
			ok(h and h.ok, "hello after duplicate")
			eq(h.deferred and {h.deferred.id, h.deferred.mode, h.deferred.status}, {id1, "load", "waiting"})
			T.wait(1.1)
			local wrong = worker_api({t = key, ["do"] = "cancel", id = "not-a-job"}, 2)
			ok(wrong and not wrong.ok, "a cancel for another id is rejected")
			h = worker_api({t = key, ["do"] = "hello"}, 2)
			ok(h and h.ok)
			eq(h.deferred and h.deferred.id, id1); eq(h.deferred and h.deferred.status, "waiting")
			local canceled = worker_api({t = key, ["do"] = "cancel", id = id1}, 2)
			ok(canceled and canceled.ok, "matching cancel is accepted")
			eq(canceled.deferred and {canceled.deferred.id, canceled.deferred.mode, canceled.deferred.status},
				{id1, "load", "canceled"})
			ok(not codebot.json.encode(canceled):find(key, 1, true), "cancel leaks no key")
			h = worker_api({t = key, ["do"] = "hello"}, 2)
			ok(h and h.ok); eq(h.deferred and h.deferred.status, "canceled")
			T.wait(1.1)
			local second = worker_api({t = key, ["do"] = "defer", mode = "run", code = code_b}, 2)
			ok(second and second.ok and second.deferred and second.deferred.status == "waiting", "a new job is accepted after cancellation")
			local id2 = second.deferred.id
			ok(id2 ~= id1, "the next job has a new id")
			eq(second.deferred.mode, "run")
			local stale = worker_api({t = key, ["do"] = "cancel", id = id1}, 2)
			ok(stale and not stale.ok, "a stale cancel is rejected")
			h = worker_api({t = key, ["do"] = "hello"}, 2)
			ok(h and h.ok)
			eq(h.deferred and {h.deferred.id, h.deferred.mode, h.deferred.status}, {id2, "run", "waiting"})
			T.wait(1.1)
			local canceled2 = worker_api({t = key, ["do"] = "cancel", id = id2}, 2)
			ok(canceled2 and canceled2.ok and canceled2.deferred and canceled2.deferred.status == "canceled")
			ctl.resume(); T.wait(1.0)
			eq(types(a.program.body), "dig", "canceled loads never reach the game")
			eq(codebot.registry.revision(a.id), rev, "canceled jobs change no revision")
			eq(codebot.runtime.status(a.id), "idle", "canceled runs never start")
		end)
	end)

	test("worker: deferred install preserves a newer draft", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		with_worker({ann}, function(ctl)
			local link_key = assert(codebot.link.key("ann", a.id))
			local helper_key = assert(codebot.helper.new_key("ann"))
			wait_worker("the worker is active", 8, function()
				local r = worker_api({t = link_key, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
			wait_worker("the helper key is in the snapshot", 6, function()
				return worker_mcp(helper_key, "ping", nil, 1, 2) == 200
			end)
			ctl.pause(); T.wait(2.4)
			local code_install = code_of(N("move"))
			local job = worker_api({t = link_key, ["do"] = "defer", mode = "load", code = code_install}, 2)
			ok(job and job.ok and job.deferred and job.deferred.status == "waiting", "deferred load waiting")
			local draft = worker_api({t = link_key, ["do"] = "draft", code = code_of(N("come"))}, 2)
			ok(draft and draft.ok, "later draft accepted while waiting")
			local text, bad = worker_tool(helper_key, "look", {bot = "Bot"}, 2, 2)
			eq(bad, false, text)
			local before = core.parse_json(text)
			ok(before.draft and before.draft[1].type == "come", "the newer draft is visible before dispatch")
			ctl.resume()
			wait_worker("the deferred load reaches the game", 5, function()
				return types(a.program.body) == "move"
			end)
			worker_wait_deferred(link_key, job.deferred.id, "done", 4)
			local after_text, after_bad = worker_tool(helper_key, "look", {bot = "Bot"}, 3, 2)
			eq(after_bad, false, after_text)
			local after = core.parse_json(after_text)
			eq(after.program[1].type, "move")
			ok(after.draft and after.draft[1].type == "come", "the newer draft survives the deferred install")
		end)
	end)

	test("worker: deferred install clears an unchanged draft", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		with_worker({ann}, function(ctl)
			local link_key = assert(codebot.link.key("ann", a.id))
			local helper_key = assert(codebot.helper.new_key("ann"))
			wait_worker("the worker is active", 8, function()
				local r = worker_api({t = link_key, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
			wait_worker("the helper key is in the snapshot", 6, function()
				return worker_mcp(helper_key, "ping", nil, 1, 2) == 200
			end)
			ctl.pause(); T.wait(2.4)
			local prior = worker_api({t = link_key, ["do"] = "draft", code = code_of(N("come"))}, 2)
			ok(prior and prior.ok, "the earlier draft is accepted")
			local before_text, before_bad = worker_tool(helper_key, "look", {bot = "Bot"}, 2, 2)
			eq(before_bad, false, before_text)
			local before = core.parse_json(before_text)
			ok(before.draft and before.draft[1].type == "come", "the earlier draft is visible before defer")
			local job = worker_api({t = link_key, ["do"] = "defer", mode = "load", code = code_of(N("move"))}, 2)
			ok(job and job.ok and job.deferred and job.deferred.status == "waiting", "deferred load waiting")
			ctl.resume()
			wait_worker("the deferred load reaches the game", 5, function()
				return types(a.program.body) == "move"
			end)
			worker_wait_deferred(link_key, job.deferred.id, "done", 4)
			local after_text, after_bad = worker_tool(helper_key, "look", {bot = "Bot"}, 3, 2)
			eq(after_bad, false, after_text)
			local after = core.parse_json(after_text)
			eq(after.program[1].type, "move")
			eq(after.draft, nil, "successful deferred install clears the unchanged draft")
		end)
	end)

	test("worker: deferred install canceled keeps the prior draft", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		with_worker({ann}, function(ctl)
			local link_key = assert(codebot.link.key("ann", a.id))
			local helper_key = assert(codebot.helper.new_key("ann"))
			wait_worker("the worker is active", 8, function()
				local r = worker_api({t = link_key, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
			wait_worker("the helper key is in the snapshot", 6, function()
				return worker_mcp(helper_key, "ping", nil, 1, 2) == 200
			end)
			ctl.pause(); T.wait(2.4)
			local prior = worker_api({t = link_key, ["do"] = "draft", code = code_of(N("come"))}, 2)
			ok(prior and prior.ok, "the earlier draft is accepted")
			local job = worker_api({t = link_key, ["do"] = "defer", mode = "load", code = code_of(N("move"))}, 2)
			ok(job and job.ok and job.deferred and job.deferred.status == "waiting", "deferred load waiting")
			local canceled = worker_api({t = link_key, ["do"] = "cancel", id = job.deferred.id}, 2)
			ok(canceled and canceled.ok and canceled.deferred and canceled.deferred.status == "canceled", "deferred load canceled")
			local text, bad = worker_tool(helper_key, "look", {bot = "Bot"}, 2, 2)
			eq(bad, false, text)
			local looked = core.parse_json(text)
			ok(looked.draft and looked.draft[1].type == "come", "cancellation keeps the prior draft")
		end)
	end)

	test("worker: deferred waiting work is dropped when access is lost", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		local rev = codebot.registry.revision(a.id)
		with_worker({ann}, function(ctl)
			local key = assert(codebot.link.key("ann", a.id))
			local active = wait_worker("the worker is active", 8, function()
				local r = worker_api({t = key, ["do"] = "hello"}, 2)
				return r and r.ok and r.world == "active" and r
			end)
			eq(active.can_defer, true, "deferred capability")
			ctl.pause(); T.wait(2.4)
			local job = worker_api({t = key, ["do"] = "defer", mode = "run", code = code_of(N("move"))}, 2)
			ok(job and job.ok and job.deferred and job.deferred.status == "waiting", "deferred job waiting")
			codebot.link.forget("ann")
			T.wait(0.5)
			ctl.resume(); T.wait(1.0)
			eq(types(a.program.body), "dig", "revoked deferred work never reaches the game")
			eq(codebot.registry.revision(a.id), rev, "revoked work changes no revision")
			eq(codebot.runtime.status(a.id), "idle", "revoked work never starts")
			local h = worker_api({t = key, ["do"] = "hello"}, 2)
			ok(h and not h.ok and h.error == "key", "the revoked link key is refused")
		end)
	end)

	test("worker: deferred dispatch tolerates a game clock offset", function()
		for _, skew in ipairs({3000000, -3000000}) do
			local what = "clock offset " .. tostring(skew)
			local h = worker_state_harness("clock-skew-" .. tostring(skew), skew, nil)
			h.clock.worker = h.clock.worker + 2000001
			local deferred = h.api({t = h.raw_key, ["do"] = "defer", mode = "load", code = code_of(N("move"))})
			ok(deferred and deferred.ok and deferred.deferred and deferred.deferred.status == "waiting", what .. ": paused defer accepted")
			eq(h.state.next_deferred(), nil, what .. ": no dispatch before a fresh heartbeat")
			h.clock.worker = h.clock.worker + 50000
			ok(h.tick(), what .. ": fresh game tick accepted")
			local job = h.state.next_deferred()
			ok(job and job.id == deferred.deferred.id and job.session == h.session, what .. ": deferred dispatch ignores worker/game clock skew")
			eq(job.tick_at, h.clock.game, what .. ": game tick timestamp is passed unchanged")
			ok(type(job.request) == "string" and job.request ~= "", what .. ": deferred command request is present")
			local executed, results = nil, {}
			local proto = h.protocol.new({
				session = h.session, now = function() return h.clock.game end,
				link_request = function(text)
					executed = text
					return '{"ok":true,"message":"Loaded blocks: 1","name":"Bot","state":"idle","blocks":1}'
				end,
				worker_rules = h.rules,
				send = function(frame) if frame.type == "result" then results[#results + 1] = frame end end,
			})
			local reply = proto.receive({type = "command", id = 1, session = h.session, tick_at = job.tick_at, text = job.request})
			local parsed_reply = core.parse_json(reply)
			ok(parsed_reply and parsed_reply.ok == true and executed == job.request, what .. ": the game executes a fresh tick")
			eq(results[1] and results[1].id, 1, what .. ": the game sends its result")
			executed = nil
			local stale = h.protocol.new({
				session = h.session, now = function() return h.clock.game + h.rules.COMMAND_MAX_AGE_US + 1 end,
				link_request = function() executed = "called"; return '{"ok":true}' end,
				worker_rules = h.rules,
			})
			local refused = stale.receive({type = "command", id = 2, session = h.session, tick_at = job.tick_at, text = job.request})
			local parsed_refused = core.parse_json(refused)
			ok(parsed_refused and parsed_refused.ok == false and parsed_refused.error == "paused" and executed == nil,
				what .. ": the game still rejects a stale command tick")
			ok(h.state.deferred_result(job.id, reply), what .. ": background result accepted")
		end
	end)

	test("worker: deferred refusals and terminal result cleanup", function()
		local late = worker_state_harness("late-cancel", 0, function()
			return '{"ok":true,"message":"ok","name":"Bot","state":"idle","blocks":1}'
		end)
		late.clock.worker = late.clock.worker + 2000001
		local late_job = late.api({t = late.raw_key, ["do"] = "defer", mode = "load", code = code_of(N("move"))})
		ok(late_job and late_job.ok and late_job.deferred and late_job.deferred.status == "waiting", "late cancel: job waits")
		late.clock.worker = late.clock.worker + 50000
		ok(late.tick(), "late cancel: fresh tick")
		local sending = late.state.next_deferred()
		ok(sending and sending.id == late_job.deferred.id, "late cancel: job is dispatched")
		local too_late = late.api({t = late.raw_key, ["do"] = "cancel", id = late_job.deferred.id})
		ok(too_late and not too_late.ok, "late cancel: rejected")
		eq(too_late.error, "too_late", "late cancel: reports too_late")
		local kept = late.api({t = late.raw_key, ["do"] = "hello"})
		eq(kept.deferred and kept.deferred.status, "sending", "late cancel: leaves the sending job")
		local done_reply = '{"ok":true,"message":"Loaded blocks: 1","name":"Bot","state":"idle","blocks":1}'
		ok(late.state.deferred_result(late_job.deferred.id, done_reply), "late cancel: result completes the job")
		local finished = late.api({t = late.raw_key, ["do"] = "hello"})
		eq(finished.deferred and finished.deferred.status, "done", "done result is visible")
		late.clock.worker = late.clock.worker + 1100000
		ok(late.tick(), "done cleanup: fresh tick")
		local loaded = late.api({t = late.raw_key, ["do"] = "load", code = code_of(N("come"))})
		ok(loaded and loaded.ok, "done cleanup: ordinary load succeeds")
		local cleared = late.api({t = late.raw_key, ["do"] = "hello"})
		eq(cleared.deferred, nil, "done cleanup: successful load clears the terminal result")

		for _, action in ipairs({"load", "run", "stop"}) do
			local allow = false
			local h = worker_state_harness("deferred-errors-" .. action, 0, function()
				if allow then return '{"ok":true,"message":"ok","name":"Bot","state":"idle","blocks":1}' end
				return '{"ok":false,"message":"refused","name":"Bot","state":"idle","blocks":1}'
			end)
			local active_defer = h.api({t = h.raw_key, ["do"] = "defer", mode = "load", code = code_of(N("move"))})
			ok(active_defer and not active_defer.ok, action .. ": active defer rejected")
			eq(active_defer.error, "already_active", action .. ": active defer reports already_active")
			local empty = h.api({t = h.raw_key, ["do"] = "hello"})
			eq(empty.deferred, nil, action .. ": active refusal leaves no deferred record")
			h.clock.worker = h.clock.worker + 2000001
			local job = h.api({t = h.raw_key, ["do"] = "defer", mode = "load", code = code_of(N("move"))})
			ok(job and job.ok and job.deferred and job.deferred.status == "waiting", action .. ": deferred job waits")
			local duplicate = h.api({t = h.raw_key, ["do"] = "defer", mode = "run", code = code_of(N("come"))})
			ok(duplicate and not duplicate.ok, action .. ": duplicate deferred send rejected")
			eq(duplicate.error, "already_waiting", action .. ": duplicate reports already_waiting")
			local pending = h.api({t = h.raw_key, ["do"] = "hello"})
			eq({pending.deferred and pending.deferred.id, pending.deferred and pending.deferred.mode, pending.deferred and pending.deferred.status},
				{job.deferred.id, "load", "waiting"}, action .. ": duplicate does not replace the pending program")
			local canceled = h.api({t = h.raw_key, ["do"] = "cancel", id = job.deferred.id})
			ok(canceled and canceled.ok and canceled.deferred and canceled.deferred.status == "canceled", action .. ": job canceled")
			h.clock.worker = h.clock.worker + 1100000
			ok(h.tick(), action .. ": tick before failed ordinary action")
			local payload = {t = h.raw_key, ["do"] = action}
			if action == "load" or action == "run" then payload.code = code_of(N("come")) end
			local refused = h.api(payload)
			ok(refused and not refused.ok, action .. ": ordinary action fails")
			local still = h.api({t = h.raw_key, ["do"] = "hello"})
			eq(still.deferred and still.deferred.status, "canceled", action .. ": failed ordinary action keeps the terminal result")
			h.clock.worker = h.clock.worker + 1100000
			ok(h.tick(), action .. ": tick before successful ordinary action")
			allow = true
			local succeeded = h.api(payload)
			ok(succeeded and succeeded.ok, action .. ": ordinary action succeeds")
			local after = h.api({t = h.raw_key, ["do"] = "hello"})
			eq(after.deferred, nil, action .. ": successful ordinary " .. action .. " clears the terminal result")
		end
	end)

elseif core.is_singleplayer() and codebot.settings.local_share == "off" then
	test("worker: this build falls back to the ordinary server", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		with_worker({ann}, function(ctl)
			local link_key = assert(codebot.link.key("ann", a.id))
			local helper_key = assert(codebot.helper.new_key("ann"))
			T.wait(1.0)
			ctl.pause(); T.wait(0.2)
			local page_box = worker_async("GET", "/", nil, nil, 1)
			wait_worker("a frozen ordinary server does not answer", 3, function() return page_box.done end)
			ok(not page_box.response or page_box.response.code ~= 200, "no worker may serve on an unsupported build")
			ctl.resume(); T.wait(0.5)
			local alive = worker_http("GET", "/", nil, nil, 3)
			ok(alive and alive.code == 200, "the ordinary server recovers after the frozen steps")
			local hello = worker_api({t = link_key, ["do"] = "hello"}, 2)
			ok(hello and hello.ok, "the ordinary server answers the page")
			eq(worker_mcp(helper_key, "ping", nil, 1, 2), 200, "the ordinary server answers MCP")
			ok(not hello.can_defer, "the ordinary server does not advertise deferred sends")
			local deferred = worker_api({t = link_key, ["do"] = "defer", mode = "load", code = code_of(N("move"))}, 2)
			ok(deferred and not deferred.ok, "the ordinary server rejects deferred send")
			eq(types(a.program.body), "dig", "the rejected deferred send changed nothing")
			local loaded = worker_api({t = link_key, ["do"] = "load", code = code_of(N("move"))}, 4)
			ok(loaded and loaded.ok, "the ordinary server still changes the program")
			wait_worker("the ordinary server loaded the program", 2, function() return types(a.program.body) == "move" end)
		end)
	end)
elseif core.is_singleplayer() then
	test("worker: sharing mode falls back to the ordinary server", function()
		local a = agent("ann", N("dig")); local ann = player("ann")
		with_worker({ann}, function(ctl)
			local link_key = assert(codebot.link.key("ann", a.id))
			local helper_key = assert(codebot.helper.new_key("ann"))
			T.wait(1.0)
			ctl.pause(); T.wait(0.2)
			local page_box = worker_async("GET", "/", nil, nil, 1)
			wait_worker("a frozen ordinary server does not answer", 3, function() return page_box.done end)
			ok(not page_box.response or page_box.response.code ~= 200, "no worker may serve while sharing is on")
			ctl.resume(); T.wait(0.5)
			local alive = worker_http("GET", "/", nil, nil, 3)
			ok(alive and alive.code == 200, "the ordinary server recovers after the frozen steps")
			local hello = worker_api({t = link_key, ["do"] = "hello"}, 2)
			ok(hello and hello.ok, "the ordinary server answers the page")
			ok(not hello.can_defer, "the ordinary server does not advertise deferred sends")
			local deferred = worker_api({t = link_key, ["do"] = "defer", mode = "load", code = code_of(N("move"))}, 2)
			ok(deferred and not deferred.ok, "the ordinary server rejects deferred send")
			eq(types(a.program.body), "dig", "the rejected deferred send changed nothing")
		end)
	end)
elseif worker_ctl() then
	test("worker-fallback: dedicated server keeps the ordinary server", function()
		local ctl = worker_ctl()
		ok(ctl.registered > 0, "the test mod wraps Codebot's globalsteps")
		local good, err = xpcall(function()
			ctl.pause(); T.wait(0.2)
			local box = worker_async("GET", "/", nil, nil, 1)
			wait_worker("a frozen dedicated server does not answer", 3, function() return box.done end)
			ok(not box.response or box.response.code ~= 200, "no worker on a dedicated server")
			ctl.resume(); T.wait(0.5)
			local alive = worker_http("GET", "/", nil, nil, 3)
			ok(alive and alive.code == 200, "the ordinary dedicated server serves the page")
		end, debug.traceback)
		ctl.resume()
		if not good then error(err, 0) end
	end)
end

-- Together with tests/web/direct.py: a real browser opens the page that the mod serves, and sends a program.
if core.settings:get_bool("codebot_test_browser") then test("browser: from the page to the agent", function()
	local a = agent("ann", N("dig"), N("move")); local ann = player("ann")
	connected({ann}, function()
		local at, S = core.get_worldpath(), codebot.settings; if S.local_share == "network" and codebot.link.addresses()[1] then -- for a moment the neighbours are strangers
			S.local_share = "tailscale"; core.safe_file_write(at .. "/stranger.txt", codebot.link.addresses()[1] and "none" or "go"); for _ = 1, 300 do local f = io.open(at .. "/stranger_done.txt"); if f then f:close(); break end; T.wait(0.1) end; S.local_share = "network"
		end
		codebot.editor.open("ann", a.id); local w = window(ann); local _, e = w.find("open_web"); ok(e, "a button"); local own = codebot.link.addresses()[1]; core.safe_file_write(core.get_worldpath() .. "/direct.txt", codebot.settings.local_share == "off" and e.url or own and ("http://%s:%s/ %s"):format(own, core.settings:get("codebot_local_port"), codebot.link.code("ann", a.id)) or "none")
		local function wait_for(what, fn) for _ = 1, 900 do if fn() then return end; T.wait(0.1) end; error("never happened: " .. what) end
		wait_for("the program of the page runs", function() return types(a.program.body) == "wait say" and codebot.runtime.status(a.id) == "running" end); ok(w.find("stop"), "the window knows")
		wait_for("stopped from the page", function() return codebot.runtime.status(a.id) == "idle" end)
		-- An AI comes over HTTP (direct.py plays it) and the child answers on the page (spec 7.9, 7.10).
		local key = assert(codebot.helper.new_key("ann")); core.safe_file_write(at .. "/helper.txt", key); local good, err = pcall(wait_for, "the helper has finished", function() local f = io.open(at .. "/helper_done.txt"); if f then f:close(); return true end end); codebot.helper.remove("ann"); ok(good, err)
		eq(types(a.program.body), "wait say", "the helper changed nothing in the bot"); eq(codebot.runtime.status(a.id), "idle", "and started nothing"); T.wait(3)
	end)
end) end
end
