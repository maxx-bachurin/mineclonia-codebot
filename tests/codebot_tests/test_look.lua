-- Skins, sounds, animation and the Russian translation (spec 6.3, 7.4).
return function(T)
local B, P = codebot.blocks, codebot.program
local test, eq, ok, no = T.test, T.eq, T.ok, T.no
local PATH = core.get_modpath("codebot")
local HOME = vector.new(7, 8, 7)

local function read(file) local f = io.open(PATH .. "/" .. file, "rb"); if not f then return nil end; local s = f:read("*a"); f:close(); return s end
local function png_size(s)
	if not s or s:sub(1, 8) ~= "\137PNG\r\n\26\n" then return nil end
	local function int(i) local a, b, c, d = s:byte(i, i + 3); return ((a * 256 + b) * 256 + c) * 256 + d end
	return int(17), int(21)
end
-- Pixels of an 8 bit RGBA picture without row filters, as tools/make_textures.py writes them.
local function pixels(s)
	local at, data = 9, {}; eq({s:byte(25, 26)}, {8, 6}, "8 bit RGBA")
	while at < #s do
		local a, b, c, d = s:byte(at, at + 3); local n = ((a * 256 + b) * 256 + c) * 256 + d
		if s:sub(at + 4, at + 7) == "IDAT" then data[#data + 1] = s:sub(at + 8, at + 7 + n) end
		at = at + n + 12
	end
	local raw, w = core.decompress(table.concat(data), "deflate"), (png_size(s))
	return function(x, y) local row = y * (w * 4 + 1); eq(raw:byte(row + 1), 0, "row filter"); return raw:byte(row + 2 + x * 4, row + 5 + x * 4) end
end
local serial = 0
local function agent()
	for _, a in ipairs(codebot.registry.list()) do codebot.runtime.stop(a.id); if a.deployed then codebot.item.pack(a.id) end; codebot.registry.delete(a.id) end
	for x = 4, 10 do for y = 6, 11 do for z = 4, 10 do core.remove_node(vector.new(x, y, z)) end end end
	serial = serial + 1
	local a = assert(codebot.registry.create("looker" .. serial, HOME, 0)); codebot.entity.check_all()
	return a, codebot.world.host(a.id), codebot.registry.inventory(a.id), assert(codebot.entity.object(a.id))
end
local function texture(o) return o:get_properties().textures[1] end

test("look: bundled skins", function()
	local names, seen, own = codebot.skins.list(), {}, 0
	eq({names[1], names[2]}, {"default", "player"})
	for i, n in ipairs(names) do
		local d = codebot.skins.get(n); ok(type(d) == "table" and type(d.description) == "string" and #d.description > 0, n)
		if i > 3 then ok(names[i - 1] < n, "sorted") end
		local file = "codebot_skin_" .. n .. ".png"; local data = read("textures/" .. file)
		if data then
			own = own + 1; eq({png_size(data)}, {64, 32}, file); eq(d.texture, file); no(seen[data], n .. " is a copy of another skin"); seen[data] = true
		end
	end
	ok(own >= 7, own .. " own skins"); eq({png_size(read("textures/codebot_agent.png"))}, {16, 16}, "icon")
	ok(core.registered_items["codebot:agent"].inventory_image:find("codebot_agent.png", 1, true))
	eq(codebot.skins.get("no_such_skin"), nil)
end)

test("look: every skin has a face", function()
	for _, n in ipairs(codebot.skins.list()) do
		local data = read("textures/codebot_skin_" .. n .. ".png")
		if data then
			local at, colours, count, covered = pixels(data), {}, 0, 0
			for x = 8, 15 do for y = 8, 15 do
				local r, g, b, a = at(x, y); eq(a, 255, n .. ": head"); local c = r .. "," .. g .. "," .. b; if not colours[c] then colours[c] = true; count = count + 1 end
				local _, _, _, hat = at(x + 32, y); if y >= 10 and hat > 0 then covered = covered + 1 end
			end end
			ok(count >= 3, n .. ": eyes"); eq(covered, 0, n .. ": the hat layer covers the face")
		end
	end
end)

test("look: registering skins", function()
	ok(codebot.register_skin("test_extra", {description = "Extra", texture = "blank.png"})); eq(codebot.skins.get("test_extra").texture, "blank.png")
	for _, bad in ipairs({{"test_extra", {description = "Again", texture = "blank.png"}}, {"player", {description = "P", texture = "a.png"}}, {"a b", {description = "x", texture = "a.png"}},
			{("x"):rep(33), {description = "x", texture = "a.png"}}, {"", {description = "x", texture = "a.png"}}, {"t1", {texture = ""}}, {"t2", "a.png"}, {5, {texture = "a.png"}}}) do
		local good, r, why = pcall(codebot.register_skin, bad[1], bad[2]); ok(good, "must not raise"); no(r, dump(bad[1])); ok(type(why) == "string")
	end
end)

test("look: choosing a skin", function()
	local a, _, _, o = agent(); local name = codebot.skins.list()[4]
	eq(texture(o), codebot.skins.get("default").texture); eq(codebot.skins.set(a.id, name), true); T.wait(0.3); eq(texture(o), codebot.skins.get(name).texture, "in the world")
	eq(codebot.skins.set(a.id, "nope"), false); eq(codebot.skins.set("nope", name), false); eq(a.skin, name)
	codebot.registry.save_dirty(); codebot.registry.reload(); a = codebot.registry.get(a.id); eq(a.skin, name, "saved")
	a.skin = "from_another_mod"; eq(codebot.skins.look(a).texture, codebot.skins.get("default").texture); eq(a.skin, "from_another_mod", "the name stays")
end)

test("look: same as my player", function()
	local a = agent(); local old_by_name, old_players = core.get_player_by_name, mcl_player.players
	local who = {}; mcl_player.players = setmetatable({}, {__index = old_players})
	mcl_player.players[who] = {model = "mcl_armor_character_female.b3d", textures = {"a.png^b.png", "armor.png", "blank.png"}}
	core.get_player_by_name = function(n) if n == a.owner and debug.getinfo(2, "S").source:find("mods/codebot/", 1, true) then return who end; local r = old_by_name(n); return r end
	local good, err = pcall(function()
		eq(codebot.skins.set(a.id, "player"), true); eq(codebot.skins.look(a), {mesh = "mcl_armor_character_female.b3d", texture = "a.png^b.png"})
		mcl_player.players[who].model = "evil.b3d"; mcl_player.players[who].textures[1] = "c.png"; codebot.skins.set(a.id, "player")
		eq(codebot.skins.look(a), {mesh = "mcl_armor_character.b3d", texture = "c.png"})
	end)
	core.get_player_by_name, mcl_player.players = old_by_name, old_players; ok(good, tostring(err))
	codebot.registry.save_dirty(); codebot.registry.reload(); a = codebot.registry.get(a.id); eq(codebot.skins.look(a).texture, "c.png", "offline and after a restart")
	a.skin_texture, a.skin_mesh = nil, nil; eq(codebot.skins.look(a), {mesh = "mcl_armor_character.b3d", texture = codebot.skins.get("default").texture})
end)

test("look: sounds", function()
	local a, h, inv = agent(); local played, old = {}, core.sound_play
	core.sound_play = function(spec, params, ephemeral)
		if type(params) == "table" and params.pos then played[#played + 1] = {name = type(spec) == "table" and spec.name or spec, params = params, ephemeral = ephemeral} end
		return old(spec, params, ephemeral)
	end
	local function take() local p = played; played = {}; return p end
	local good, err = pcall(function()
		inv:set_stack("main", 1, "mcl_core:dirt 2"); inv:set_stack("main", 2, "mcl_torches:torch 2"); local s = core.registered_nodes["mcl_core:dirt"].sounds
		take(); ok(h.action("place", {dir = "forward"})); local p = take(); eq(#p, 1, "placing"); eq(p[1].name, s.place.name); eq(p[1].params.max_hear_distance, 16); eq(p[1].ephemeral, true)
		no(h.action("place", {dir = "forward"})); eq(#take(), 0, "failed: silent")
		ok(h.action("dig", {dir = "forward"})); p = take(); ok(#p >= 1, "digging"); local found = 0; for _, x in ipairs(p) do if x.name == s.dug.name then found = found + 1 end end; eq(found, 1, "dug once")
		no(h.action("dig", {dir = "forward"})); eq(#take(), 0, "nothing there")
		core.set_node(vector.offset(HOME, 0, -1, 1), {name = "mcl_core:stone"}); a.selected = 2; take(); ok(h.action("place", {dir = "forward"})); eq(#take(), 1, "a torch makes one sound, not two")
		take(); codebot.combat.damage(a.id, 3, {type = "generic"}); p = take(); eq({#p, p[1] and p[1].name}, {1, "default_dig_metal"}, "hit")
		codebot.combat.damage(a.id, 100, {type = "generic"}); p = take(); eq(p[#p] and p[#p].name, "default_dug_metal", "defeat")
	end)
	core.sound_play = old; ok(good, tostring(err))
end)

test("look: animation", function()
	local a, _, inv, o = agent(); local function frames() local r = o:get_animation(); return r.x end
	T.wait(0.3); eq(frames(), 0, "stand"); core.set_node(vector.offset(HOME, 0, 0, 3), {name = "mcl_core:dirt"}); inv:set_stack("main", 1, "mcl_tools:shovel_iron")
	local m = B.new("move"); m.args.n.fields.value = 2; local d, w = B.new("dig"), B.new("wait"); w.args.sec.fields.value = 2; a.program = {version = 1, body = {m, d, w}}
	codebot.settings.run_offline = true; local seen, last, order = {}, nil, {}; ok(codebot.runtime.start(a.id))
	for _ = 1, 25 do T.wait(0.1); local f = frames(); if f ~= last then order[#order + 1] = f; last = f end end
	codebot.settings.run_offline = false; codebot.runtime.stop(a.id)
	eq(order[#order], 0, "stands in the end: " .. dump(order, "")); local s = table.concat(order, " "); ok(s:find("168"), "walks: " .. s); ok(s:find("189"), "digs: " .. s)
	local calls, methods = 0, getmetatable(o); local old = methods.set_animation; methods.set_animation = function(...) calls = calls + 1; return old(...) end
	T.wait(1); methods.set_animation = old; eq(calls, 0, "not set again while standing")
end)

-- Russian -----------------------------------------------------------------------------

local function translations(file)
	local out = {}
	for line in (read(file) or ""):gmatch("[^\r\n]+") do
		if line:sub(1, 1) ~= "#" then
			local k, v = line:match("^(.-[^@])=(.*)$"); if k then out[k:gsub("@([=#\n])", "%1")] = v:gsub("@([=#\n])", "%1") end
		end
	end
	return out
end
local function marks(s) local out = {}; for m in s:gmatch("@%d") do out[#out + 1] = m end; for m in s:gmatch("{%w+}") do out[#out + 1] = m end; table.sort(out); return table.concat(out, " ") end

test("look: everything is translated into Russian", function()
	local ru, missing, texts = translations("locale/codebot.ru.tr"), {}, {}
	for _, f in ipairs(core.get_dir_list(PATH .. "/src", false)) do
		for s in read("src/" .. f):gmatch('%f[%w][ST]%("(.-[^\\])"') do texts[s:gsub('\\"', '"')] = f end
	end
	for _, s in ipairs({"division by zero", "modulo by zero", "number out of range", "cannot convert to number", "unknown error", "internal error"}) do texts[s] = "vm.lua" end
	local n = 0
	for s, f in pairs(texts) do
		n = n + 1
		if not ru[s] or not ru[s]:find("[\208\209]") then missing[#missing + 1] = f .. ": " .. s elseif marks(s) ~= marks(ru[s]) then missing[#missing + 1] = "placeholders: " .. s end
	end
	ok(n > 70, "found only " .. n .. " texts"); local L = codebot.labels
	local function shown(s, what) if s:find("%a%a") and not s:gsub("{%w+}", ""):find("[\208\209]") and s:gsub("{%w+}", ""):find("%a") then missing[#missing + 1] = what .. ": " .. s end end
	for _, t in ipairs(B.list) do
		shown(L.template(t, "ru"), "template"); eq(marks(L.template(t, "ru")), marks(L.template(t, "en")), t)
		for _, f in ipairs(B.defs[t].fields or {}) do if f.kind == "enum" then for _, v in ipairs(f.values) do shown(L.value(f.name, v, "ru", t), "value") end end end
	end
	for _, c in ipairs(B.CATEGORIES) do shown(L.category(c, "ru"), "category") end
	for _, s in ipairs(codebot.skins.list()) do if s ~= "test_extra" then shown(core.get_translated_string("ru", codebot.skins.get(s).description), "skin") end end
	table.sort(missing); eq(#missing, 0, table.concat(missing, "; "):sub(1, 1500))
end)

test("look: killer's name is translated", function()
	local a, _, _, o = agent(); local text = o:get_luaentity().description
	eq({core.get_translated_string("en", text), core.get_translated_string("ru", text)}, {"Agent of " .. a.owner, "Бот игрока " .. a.owner})
end)

test("look: Russian sentences", function()
	local L = codebot.labels
	local function text(t, fields, lang) return (L.template(t, lang or "ru"):gsub("{(%w+)}", function(name) return fields[name] and L.value(name, fields[name], lang or "ru", t) or nil end)) end
	eq({text("move", {dir = "down"}), text("detect", {dir = "down"}), text("take", {dir = "down"}), text("put", {dir = "down"}), text("turn", {side = "left"}), text("repeat", {})},
		{"идти вниз {n}", "есть блок снизу", "взять снизу {n}", "положить вниз {n}", "повернуть влево", "повторить {n} раз"})
	eq(text("detect", {dir = "forward"}, "en"), "something forward"); eq(text("move", {dir = "forward"}, "de"), "move forward {n}", "other languages fall back to English")
	for _, v in ipairs({"a@1", "@n", "\27(T@codebot)Stop\27E"}) do eq(L.value("name", v, "ru", "set_var"), v, "words of players are not translated") end
end)
end
