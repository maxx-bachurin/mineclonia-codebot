-- Codes of programs and the data for the web editor (spec 7.5). The tab itself is tested in test_editor.lua, the page in tests/web/.
return function(T)
local B, P, L = codebot.blocks, codebot.program, codebot.labels
local test, eq, ok, no = T.test, T.eq, T.ok, T.no
local ROOT = core.get_modpath("codebot")
local function read(path) local f = io.open(path, "rb"); if not f then return nil end; local s = f:read("*a"); f:close(); return s end
local function prog(...) return {version = 1, body = {...}} end
local function say(text) local n = B.new("say"); n.args.text = B.new("text"); n.args.text.fields.value = text; return n end
local function url64(s) return (core.encode_base64(s):gsub("+", "-"):gsub("/", "_"):gsub("=", "")) end

-- definitions.js ----------------------------------------------------------------------

-- Common items, offered by name. Others can be typed.
local ITEMS = {"mcl_core:stone", "mcl_core:cobble", "mcl_core:dirt", "mcl_core:dirt_with_grass", "mcl_core:sand", "mcl_core:gravel", "mcl_core:clay",
	"mcl_core:sandstone", "mcl_core:granite", "mcl_core:diorite", "mcl_core:andesite", "mcl_core:obsidian", "mcl_core:ice", "mcl_core:snow",
	"mcl_core:stone_with_coal", "mcl_core:stone_with_iron", "mcl_core:stone_with_gold", "mcl_core:stone_with_redstone", "mcl_core:stone_with_lapis",
	"mcl_core:stone_with_diamond", "mcl_core:stone_with_emerald",
	"mcl_deepslate:deepslate", "mcl_deepslate:deepslate_cobbled", "mcl_nether:netherrack",
	"mcl_trees:tree_oak", "mcl_trees:tree_spruce", "mcl_trees:tree_birch", "mcl_trees:wood_oak", "mcl_trees:wood_spruce", "mcl_trees:wood_birch",
	"mcl_trees:leaves_oak", "mcl_trees:leaves_spruce", "mcl_trees:leaves_birch", "mcl_trees:sapling_oak", "mcl_trees:sapling_spruce", "mcl_trees:sapling_birch",
	"mcl_core:water_source", "mcl_core:lava_source", "mcl_core:glass", "mcl_core:ladder", "mcl_core:cactus", "mcl_core:reeds",
	"mcl_torches:torch", "mcl_chests:chest", "mcl_furnaces:furnace", "mcl_crafting_table:crafting_table",
	"mcl_farming:wheat", "mcl_farming:wheat_seeds", "mcl_farming:wheat_item", "mcl_farming:carrot", "mcl_farming:carrot_item", "mcl_farming:potato",
	"mcl_farming:potato_item", "mcl_farming:beetroot", "mcl_farming:beetroot_item", "mcl_farming:beetroot_seeds", "mcl_farming:bread",
	"mcl_core:apple", "mcl_core:coal_lump", "mcl_core:charcoal_lump", "mcl_core:iron_ingot", "mcl_core:gold_ingot", "mcl_core:diamond", "mcl_core:emerald",
	"mcl_core:lapis", "mcl_redstone:redstone", "mcl_core:stick"}

-- JSON with sorted keys, so that the file changes only when its content does.
local EMPTY_LIST = {}
local function jstr(s)
	return '"' .. s:gsub('[%z\1-\31\\"]', function(c)
		if c == "\\" or c == '"' then return "\\" .. c end
		if c == "\n" then return "\\n" elseif c == "\r" then return "\\r" elseif c == "\t" then return "\\t" end
		return string.format("\\u%04x", c:byte())
	end) .. '"'
end
local function json(v)
	if type(v) == "number" then return ("%.17g"):format(v) end -- not write_json: its output depends on the version of the engine
	if type(v) == "string" then return jstr(v) end
	if type(v) ~= "table" then return tostring(v) end
	local out = {}
	if v == EMPTY_LIST or #v > 0 then for i, x in ipairs(v) do out[i] = json(x) end; return "[" .. table.concat(out, ",") .. "]" end
	for k in pairs(v) do out[#out + 1] = k end; table.sort(out)
	for i, k in ipairs(out) do out[i] = jstr(k) .. ":" .. json(v[k]) end
	return "{" .. table.concat(out, ",") .. "}"
end
local function list(t) if #t == 0 then return EMPTY_LIST end; return t end
local function words_for(lang)
	local w = {blocks = {}, values = {}, categories = {}, hints = {start = L.hint("start", lang)}}
	for _, typ in ipairs(B.list) do
		w.blocks[typ] = L.template(typ, lang); w.hints[typ] = L.hint(typ, lang)
		for _, f in ipairs(B.defs[typ].fields) do if f.kind == "enum" then
			local v = {}; for _, value in ipairs(f.values) do v[value] = L.value(f.name, value, lang, typ) end; w.values[typ .. "." .. f.name] = v
		end end
	end
	for _, c in ipairs(B.CATEGORIES) do w.categories[c] = L.category(c, lang) end
	w["else"] = core.get_translated_string(lang, core.get_translator("codebot")("else"))
	return w
end
local function valid_tag(tag)
	if type(tag) ~= "string" or tag == "" or #tag > 32 then return false end
	local base = tag:match("^[A-Za-z]+")
	if not base or #base < 2 or #base > 3 then return false end
	local rest = tag:sub(#base + 1)
	while rest ~= "" do
		local sub = rest:match("^[-_]([A-Za-z0-9]+)")
		if not sub or #sub < 1 or #sub > 8 then return false end
		rest = rest:sub(#sub + 2)
	end
	return true
end
local function placeholder_list(text)
	local out = {}
	for token in tostring(text or ""):gmatch("{[%w_]+}") do out[#out + 1] = token end
	table.sort(out)
	return table.concat(out, " ")
end
local function locale_packs()
	local packs, norm_seen = {}, {}
	local dir = ROOT .. "/locale/web"
	local entries = core.get_dir_list(dir, false) or {}
	table.sort(entries)
	for _, file in ipairs(entries) do
		if file:match("%.json$") then
			if not file:match("^([A-Za-z][A-Za-z0-9_%-]*)%.json$") then
				error("invalid locale pack filename locale/web/" .. file .. ": invalid language tag", 0)
			end
			local tag = file:match("^([A-Za-z][A-Za-z0-9_%-]*)%.json$")
			if not valid_tag(tag) then error("invalid locale pack locale/web/" .. file .. ": invalid language tag " .. tag, 0) end
			local norm = tag:lower():gsub("_", "-")
			if norm_seen[norm] then error("locale pack tag collision: " .. norm_seen[norm] .. " and " .. tag .. " (locale/web/" .. file .. ")", 0) end
			norm_seen[norm] = tag
			local raw = read(dir .. "/" .. file)
			local good, data = pcall(core.parse_json, raw or "")
			if not good or type(data) ~= "table" then error("invalid locale pack locale/web/" .. file .. ": not a valid JSON object", 0) end
			for k in pairs(data) do if k ~= "name" and k ~= "text" and k ~= "items" and k ~= "blockly" then error("invalid locale pack locale/web/" .. file .. ": unknown key " .. tostring(k), 0) end end
			if type(data.name) ~= "string" or data.name == "" then error("invalid locale pack locale/web/" .. file .. ": name must be a non-empty string", 0) end
			for _, k in ipairs({"text", "items", "blockly"}) do
				if data[k] ~= nil then
					if type(data[k]) ~= "table" then error("invalid locale pack locale/web/" .. file .. ": " .. k .. " must be a string map", 0) end
					for key, value in pairs(data[k]) do
						if type(key) ~= "string" or key == "" or type(value) ~= "string" then error("invalid locale pack locale/web/" .. file .. ": " .. k .. " must map names to strings", 0) end
					end
				end
			end
			packs[#packs + 1] = {tag = tag, data = data, file = file}
		end
	end
	table.sort(packs, function(x, y) return x.tag < y.tag end)
	local en = nil
	for _, p in ipairs(packs) do if p.tag == "en" then en = p end end
	if not en then error("missing required English locale pack locale/web/en.json", 0) end
	local plural_keys = {
		history_blocks_zero = true, history_blocks_one = true, history_blocks_two = true,
		history_blocks_few = true, history_blocks_many = true, history_blocks_other = true,
	}
	for _, pack in ipairs(packs) do
		for key, value in pairs((pack.data.text or {})) do
			if plural_keys[key] and placeholder_list(value) ~= "{n}" then
				error("locale pack locale/web/" .. pack.file .. ": text." .. key .. " needs exactly one {n} placeholder (got " .. placeholder_list(value) .. ")", 0)
			end
		end
	end
	local unknown_text = {}
	for _, pack in ipairs(packs) do
		if pack.tag ~= "en" then
			for key in pairs(pack.data.text or {}) do
				if not plural_keys[key] and (type(en.data.text) ~= "table" or en.data.text[key] == nil) then
					unknown_text[#unknown_text + 1] = {file = pack.file, key = key}
				end
			end
		end
	end
	table.sort(unknown_text, function(a, b)
		if a.file ~= b.file then return a.file < b.file end
		return a.key < b.key
	end)
	if core.settings:get_bool("codebot_test_web_export") then
		for _, item in ipairs(unknown_text) do
			print("NOTE locale pack locale/web/" .. item.file .. ": unknown text key text." .. item.key .. " (kept)")
		end
	end
	for _, pack in ipairs(packs) do
		if pack.tag ~= "en" then
			for key, value in pairs((pack.data.text or {})) do
				local base = en.data.text and en.data.text[key]
				if type(base) == "string" and placeholder_list(base) ~= placeholder_list(value) then
					error("locale pack locale/web/" .. pack.file .. ": text." .. key .. " changes placeholders (expected " .. placeholder_list(base) .. ", got " .. placeholder_list(value) .. ")", 0)
				end
			end
		end
	end
	for _, pack in ipairs(packs) do
		local base_words = words_for("en")
		local words = words_for(pack.tag)
		for _, typ in ipairs(B.list) do
			local want, got = placeholder_list(base_words.blocks[typ]), placeholder_list(words.blocks[typ])
			if want ~= got then
				error("locale pack locale/web/" .. pack.file .. ": block " .. typ .. " changes placeholders (expected " .. want .. ", got " .. got .. ")", 0)
			end
		end
	end
	return packs
end
local function plain(lang, text)
	return core.strip_colors(core.get_translated_string(lang, text)):match("^[^\n]*")
end
local function definitions(packs)
	local blocks, colors, items = {}, {}, {}
	for _, typ in ipairs(B.list) do
		local d, fields, args = B.defs[typ], {}, {}
		for i, f in ipairs(d.fields) do fields[i] = {name = f.name, kind = f.kind, default = f.default, values = f.values} end
		for i, a in ipairs(d.args) do args[i] = {name = a.name, type = a.type, default = a.default()} end
		blocks[#blocks + 1] = json({type = typ, kind = d.kind, category = d.category, output = d.output, fields = list(fields), args = list(args),
			body = d.body, else_body = d.else_body})
	end
	for _, c in ipairs(B.CATEGORIES) do colors[c] = L.color(c) end
	for i, name in ipairs(ITEMS) do
		local def = core.registered_items[name]; ok(def, "unknown item " .. name)
		items[i] = json({name, plain("en", def.description)})
	end
	return "// Generated from the Lua modules by tests/codebot_tests/test_web.lua. Do not edit.\n"
		.. "// SPDX-License-Identifier: GPL-3.0-or-later\n// Names of items: Mineclonia and its translators.\nwindow.CODEBOT_DEFINITIONS = {\n"
		.. "\"limits\":" .. json(B.LIMITS) .. ",\n\"categories\":" .. json(B.CATEGORIES) .. ",\n\"colors\":" .. json(colors) .. ",\n"
		.. "\"blocks\":[\n" .. table.concat(blocks, ",\n") .. "\n],\n\"words\":{\n\"en\":" .. json(words_for("en")) .. "\n},\n"
		.. "\"items\":[\n" .. table.concat(items, ",\n") .. "\n]};\n"
end
local function locales(packs)
	local files, index = {}, {}
	for _, pack in ipairs(packs) do
		local tag, data = pack.tag, pack.data
		local entry = {tag = tag, name = data.name, script = "locales/" .. tag .. ".js"}
		if tag == "ru" then entry.vendor = "blockly/msg/ru.js" end
		index[#index + 1] = entry
		local localized_items = {}
		for _, name in ipairs(ITEMS) do
			local def = core.registered_items[name]
			if def then
				local text = plain(tag, def.description)
				if type(text) == "string" and text ~= "" then localized_items[name] = text end
			end
		end
		for id, name in pairs(data.items or {}) do localized_items[id] = name end
		local out = "(function(){\n"
			.. "window.CODEBOT_TEXT=window.CODEBOT_TEXT||{};window.CODEBOT_TEXT[" .. jstr(tag) .. "]=" .. json(data.text or {}) .. ";\n"
			.. "window.CODEBOT_LOCALE_ITEMS=window.CODEBOT_LOCALE_ITEMS||{};window.CODEBOT_LOCALE_ITEMS[" .. jstr(tag) .. "]=" .. json(localized_items) .. ";\n"
			.. "window.CODEBOT_LOCALE_BLOCKLY=window.CODEBOT_LOCALE_BLOCKLY||{};window.CODEBOT_LOCALE_BLOCKLY[" .. jstr(tag) .. "]=Object.assign({},window.CODEBOT_LOCALE_BLOCKLY[" .. jstr(tag) .. "]||{}," .. json(data.blockly or {}) .. ");\n"
			.. "window.CODEBOT_DEFINITIONS=window.CODEBOT_DEFINITIONS||{};window.CODEBOT_DEFINITIONS.words=window.CODEBOT_DEFINITIONS.words||{};window.CODEBOT_DEFINITIONS.words[" .. jstr(tag) .. "]=" .. json(words_for(tag)) .. ";\n"
			.. "})();\n"
		files["locales/" .. tag .. ".js"] = out
	end
	local entries = {}
	for i, e in ipairs(index) do entries[i] = json(e) end
	files["locales/index.js"] = "// Generated from locale/web/*.json by tests/codebot_tests/test_web.lua. Do not edit.\n"
		.. "// SPDX-License-Identifier: GPL-3.0-or-later\nwindow.CODEBOT_LOCALE_INDEX = [\n" .. table.concat(entries, ",\n") .. "\n];\n"
	return files
end

test("web: definitions are up to date", function()
	local packs = locale_packs()
	local want = definitions(packs)
	ok(core.safe_file_write(core.get_worldpath() .. "/definitions.js", want), "cannot write generated definitions.js")
	local data = core.parse_json((want:gsub("^.-window.CODEBOT_DEFINITIONS = ", ""):gsub(";\n$", ""))); eq(#data.blocks, #B.list, "readable")
	local files = locales(packs)
	for rel, body in pairs(files) do
		local flat = rel == "locales/index.js" and "locale_index.js" or ("locale_" .. rel:match("([^/]+)%.js$") .. ".js")
		ok(core.safe_file_write(core.get_worldpath() .. "/" .. flat, body), "cannot write generated " .. rel)
	end
	if not core.settings:get_bool("codebot_test_web_export") then
		ok(read(ROOT .. "/web/definitions.js") == want, 'web/definitions.js is outdated, run: WEB_DEFS=web/definitions.js tests/run.sh "web: definitions"')
		for rel, body in pairs(files) do
			ok(read(ROOT .. "/web/" .. rel) == body, "web/" .. rel .. ' is outdated, run: WEB_DEFS=web/definitions.js tests/run.sh "web: definitions"')
		end
	end
end)

test("lua: the texts are Lua", function()
	-- The texts that the page has to show (spec 7.11), written by tests/web/make_lua.py. Only read by the compiler, never run.
	local list = core.parse_json(read(core.get_modpath("codebot_tests") .. "/../web/lua.json")); ok(#list >= 12); local long = 0
	for _, v in ipairs(list) do ok(P.validate(v.program), v.name .. ": not a program"); local f, err = loadstring(v.text, v.name); ok(f, v.name .. ": " .. tostring(err)); long = long + #v.text; no(v.text:find("\t") or v.text:find("\n\n") or v.text:find("^\n") or v.text:find("\n$"), v.name .. ": tabs or empty lines") end; ok(long > 5000)
end)

test("web: hints for children", function()
	local types = {"start"}; for _, typ in ipairs(B.list) do types[#types + 1] = typ end; local seen = {}
	for _, typ in ipairs(types) do
		local en, ru = L.hint(typ, "en"), L.hint(typ, "ru"); ok(type(en) == "string" and type(ru) == "string", "no hint for " .. typ)
		for lang, s in pairs({en = en, ru = ru}) do
			local n = utf8 and utf8.len(s) or select(2, s:gsub("[^\128-\191]", "")); ok(n >= 15 and n <= 140, typ .. " " .. lang .. ": " .. n .. " characters"); ok(s:match("[.?!]$"), typ .. " " .. lang .. " is a sentence"); no(s:find("[\27\n@{}]"), typ .. " " .. lang .. ": " .. s)
		end
		ok(ru:find("[\208\209]"), typ .. " is translated"); no(seen[en], typ .. " has its own hint"); seen[en] = true
	end
	for _, junk in ipairs({"evil", "", 1, {}, true}) do eq(L.hint(junk, "en"), nil) end; eq(L.hint(nil, "en"), nil); eq(L.hint("move", "xx"), L.hint("move", "en"), "unknown language")
end)

-- Codes -------------------------------------------------------------------------------

test("web: codes of programs made elsewhere", function()
	local vectors = core.parse_json(read(core.get_modpath("codebot_tests") .. "/../web/vectors.json")); ok(#vectors >= 5)
	for _, v in ipairs(vectors) do
		local want = assert(P.from_json(core.write_json(v.program)))
		eq(codebot.share.decode(v.code), want, v.name); eq(codebot.share.decode(v.json), want, v.name .. " as JSON")
		local code = codebot.share.encode(want); ok(code:match("^codebot1%.[%w_-]+$"), v.name .. ": " .. tostring(code):sub(1, 40))
		eq(codebot.share.decode(code), want, v.name .. " there and back")
	end
end)

test("web: codes are read with patience", function()
	local p = prog(say("привет + мир/?")); local code = codebot.share.encode(p)
	for _, s in ipairs({" " .. code .. "\n", code:sub(1, 20) .. "\r\n" .. code:sub(21, 30) .. " " .. code:sub(31), "\t" .. P.to_json(p) .. "  "}) do eq(codebot.share.decode(s), p) end
	eq(codebot.share.decode(codebot.share.encode(P.new())), P.new(), "empty program")
	local big = prog(); for i = 1, 245 do local t = {}; for j = 1, 6 do t[j] = core.sha1(i .. ":" .. j) end; big.body[i] = say(table.concat(t)) end
	code = codebot.share.encode(big); eq(code:sub(1, 1), "{", "too long for a compressed code"); eq(codebot.share.decode(code), big)
	eq(codebot.share.decode('{"version":1,"body":null}'), P.new()); eq(codebot.share.decode('{"version":1}'), P.new())
end)

test("web: bad codes", function()
	local deep = "codebot1." .. url64(core.compress(("["):rep(100000), "deflate"))
	local bomb = "codebot1." .. url64(core.compress((" "):rep(10000000), "deflate", 9)); ok(#bomb < 16384, "small outside")
	local code = codebot.share.encode(prog(say("abc")))
	local old_log, logged = core.log, 0; core.log = function(...) logged = logged + 1; return old_log(...) end; local real_parse = core.parse_json
	core.parse_json = function(text, null, return_error) if not return_error then logged = logged + 1 end; return real_parse(text, null, return_error) end -- otherwise the engine writes the text into the log
	local no_program = "codebot1." .. url64(core.compress('{"version":2,"body":[]}', "deflate"))
	local cases = {"", "   ", "codebot1.", "codebot1.!!!!", "codebot1.AAAA", "codebot2." .. code:sub(10), code:sub(1, -8), code:sub(10), "hello", "{", "[]", "null", "{}", "1",
		'{"version":1,"body":[{"type":"evil"}]}', no_program, deep, bomb, "codebot1." .. ("A"):rep(16400), (" "):rep(262145), '{"version":1,"body":[' .. ("["):rep(200000),
		("codebot1."):rep(9), "\0\255" .. code, code .. "\0"}
	for i, s in ipairs(cases) do
		local good, r, why = pcall(codebot.share.decode, s); ok(good, "raised for case " .. i .. ": " .. tostring(r)); eq(r, nil, "case " .. i); ok(type(why) == "string" and #why > 0, "no message for case " .. i)
	end
	core.log, core.parse_json = old_log, real_parse; eq(logged, 0, "lines in the log")
	collectgarbage(); local t = core.get_us_time(); codebot.share.decode(bomb); t = (core.get_us_time() - t) / 1000; ok(t < 60, "a bomb costs " .. t .. " ms")
	for _, junk in ipairs({1, true, {}, function() end}) do eq((codebot.share.decode(junk)), nil) end; eq((codebot.share.decode(nil)), nil)
end)

test("web: links", function()
	local p = prog(say("hi")); local url = codebot.share.link("https://example.org/edit/", codebot.share.encode(p), "ru", "Бот №1 & co#?")
	eq(url, "https://example.org/edit/#p=" .. codebot.share.encode(p) .. "&l=ru&n=%D0%91%D0%BE%D1%82%20%E2%84%961%20%26%20co%23%3F")
	local many = {}; for i = 1, 300 do many[i] = say(core.sha1("text" .. i)) end
	eq(codebot.share.link("https://example.org/", codebot.share.encode(prog(unpack(many))), "en", "x"), nil, "too long")
	for _, good in ipairs({"http://localhost:8000/", "https://example.org/a/index.html?x=1"}) do eq(codebot.settings.check_url(good), good) end
	for _, bad in ipairs({"", "example.org", "javascript:alert(1)", "file:///etc/passwd", "https://a b/", "https://a/#p=1", "https://a/\n", "https://" .. ("a"):rep(500)}) do eq(codebot.settings.check_url(bad), "", bad) end
	eq(codebot.settings.check_url(nil), ""); eq(codebot.settings.editor_url, "", "nothing by default")
end)
end
