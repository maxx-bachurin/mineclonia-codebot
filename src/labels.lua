-- SPDX-License-Identifier: GPL-3.0-or-later
return function()
	local M = {}
	local S = core.get_translator("codebot")
	local S_PLACE = core.get_translator("codebot_place")
	local PLACE_TYPES = {detect = true, block_is = true, inspect = true, take = true}
	local ENUM_VALUES = {
		dir = {forward = true, back = true, left = true, right = true, up = true, down = true},
		side = {left = true, right = true},
		compass = {north = true, east = true, south = true, west = true},
		target = {mobs = true, players = true, owner = true},
		axis = {x = true, y = true, z = true},
		value = {["true"] = true, ["false"] = true},
	}
	local OP_VALUES = {
		arith = {["+"] = true, ["-"] = true, ["*"] = true, ["/"] = true, ["%"] = true},
		compare = {["="] = true, ["~="] = true, ["<"] = true, [">"] = true, ["<="] = true, [">="] = true},
		logic = {["and"] = true, ["or"] = true},
	}

	local function allowed_enum(field, value, typ)
		if type(value) ~= "string" then return false end
		if field == "op" then
			local set = typ and OP_VALUES[typ]
			return (set and set[value]) == true
		end
		if field == "value" then
			if typ ~= "bool" then return false end
		end
		local set = ENUM_VALUES[field]
		return (set and set[value]) == true
	end

	local TEMPLATES = {
		move = "move {dir} {n}",
		turn = "turn {side}",
		face = "face {compass}",
		come = "come to me",
		approach = "go to {target}",
		attack = "attack {target}",
		dig = "dig {dir}",
		place = "place {dir}",
		till = "till {dir}",
		collect = "collect items",
		put = "put into container {dir} {n}",
		take = "take from container {dir} {n}",
		drop = "drop {dir} {n}",
		select = "select slot {slot}",
		say = "say {text}",
		wait = "wait {sec} s",
		["repeat"] = "repeat {n} times",
		forever = "repeat forever",
		["while"] = "while {cond}",
		["if"] = "if {cond}",
		if_else = "if {cond}",
		stop = "stop program",
		set_var = "set {name} to {value}",
		change_var = "change {name} by {by}",
		num = "{value}",
		text = "{value}",
		item = "{value}",
		bool = "{value}",
		detect = "something {dir}",
		block_is = "block {dir} is {item}",
		inspect = "block {dir}",
		count = "items in slot {slot}",
		coord = "my {axis}",
		last_ok = "last action worked",
		near = "{target} within {dist}",
		health = "my health",
		arith = "{a} {op} {b}",
		compare = "{a} {op} {b}",
		logic = "{a} {op} {b}",
		["not"] = "not {a}",
		random = "random {a} to {b}",
		get_var = "{name}",
	}

	local HINTS = {
		start = "Your program begins here. Hang blocks under it. The bot does them one after the other, from top to bottom.",
		move = "The bot goes this many steps. One step is one block of the world. If something is in the way, it stops.",
		turn = "The bot turns left or right on the spot. After four turns it looks the same way again.",
		face = "The bot turns north, east, south or west. It does not matter where it looked before.",
		come = "The bot jumps to you at once, even from far away. Handy if it got lost.",
		approach = "The bot takes one step towards a mob, a player or you. Put this block into a loop, and the bot keeps following.",
		dig = "The bot digs out the block on this side and keeps what comes out of it. In survival it needs a pickaxe for stone.",
		place = "The bot takes a block from the selected slot and puts it on this side. If the slot is empty, nothing happens.",
		collect = "The bot picks up things that lie on the ground near it.",
		drop = "The bot throws things out of the selected slot. The number says how many.",
		select = "The bot has 27 slots for things. Choose the one it uses when it places, drops or puts things away.",
		attack = "The bot hits the nearest target once, if it stands close. Repeat the block to go on fighting.",
		till = "The bot turns dirt into a field for seeds. In survival it needs a hoe.",
		put = "The bot puts things from the selected slot into a chest or furnace on this side.",
		take = "The bot takes things out of a chest or furnace on this side.",
		say = "The bot writes this in the chat for players near it. It helps you to find out what the bot is doing.",
		wait = "The bot does nothing for this many seconds. Then it goes on.",
		["repeat"] = "The bot does the blocks inside again and again, this many times. You need not put the same block ten times.",
		forever = "The bot repeats the blocks inside and does not stop by itself. To end it, press Stop.",
		["while"] = "The bot asks a question. While the answer is yes, it repeats the blocks inside and asks again.",
		["if"] = "The bot asks a question. If the answer is yes, it does the blocks inside. If not, it skips them.",
		if_else = "The bot chooses between two ways. If the answer is yes, it does the upper blocks, otherwise the lower ones.",
		stop = "The program ends here at once, even in the middle of a loop.",
		set_var = "A variable is a box with a name. This block puts something into the box. What was in it before is gone.",
		change_var = "Adds this number to the one in the box. With 1 the bot can count: 1, 2, 3.",
		get_var = "Gives you what is in the box with this name.",
		num = "A number. Put it where a block asks how many.",
		text = "Words. The bot can say them.",
		item = "The name of a block or a thing from the game. Compare it with what the bot sees.",
		bool = "Yes or no. Put it where a block asks a question.",
		detect = "Is something in the way on this side? Yes, if there is a solid block, a player or another bot.",
		block_is = "Is this very block on this side? For example: is there dirt below the bot?",
		inspect = "Tells you which block is on this side. Compare it with another one, or let the bot say it.",
		count = "How many things are in this slot? 0 means that the slot is empty.",
		coord = "Where is the bot in the world? y is the height, x and z show the place on the map.",
		last_ok = "Did the last action work? Walking against a wall, for example, does not work.",
		near = "Is a mob, a player or you closer than this? The number is the distance in blocks, 16 at most.",
		health = "How much health does the bot have? 20 is the most. At 0 it falls to the ground as an item.",
		arith = "Calculates with two numbers. * multiplies, / divides, and % gives what is left over after dividing.",
		compare = "Compares two things. ~= means \"not the same\", <= means \"not more\", >= means \"not less\".",
		logic = "Joins two questions. With \"and\" both answers must be yes. With \"or\" one yes is enough.",
		["not"] = "Turns the answer around: yes becomes no, and no becomes yes.",
		random = "The bot picks a whole number between these two, a new one each time. Like rolling a dice.",
	}

	local CATEGORIES = {
		motion = "Motion",
		actions = "Actions",
		control = "Control",
		sensors = "Sensors",
		operators = "Operators",
		variables = "Variables",
	}

	local COLORS = {
		motion = "#4C97FF",
		actions = "#C8693B",
		control = "#E0A100",
		sensors = "#3A9DBF",
		operators = "#4CA64C",
		variables = "#D9662B",
	}

	local Lang = codebot and codebot.language
	local function resolve_lang(lang)
		return Lang and Lang.resolve(lang) or "en"
	end

	local function translated(text, lang)
		return core.get_translated_string(resolve_lang(lang or "en"), S(text))
	end

	function M.hint(typ, lang)
		if type(typ) ~= "string" then return nil end
		local text = HINTS[typ]
		if not text then return nil end
		return translated(text, lang)
	end

	function M.template(typ, lang)
		local tmpl = TEMPLATES[typ]
		if not tmpl then return "" end
		return translated(tmpl, lang)
	end

	function M.category(name, lang)
		local text = CATEGORIES[name]
		if not text then return "" end
		return translated(text, lang)
	end

	function M.value(field, value, lang, typ)
		local text = tostring(value)
		if not allowed_enum(field, value, typ) then return text end
		if field == "dir" and typ and PLACE_TYPES[typ] then
			return core.get_translated_string(resolve_lang(lang or "en"), S_PLACE(text))
		end
		return translated(text, lang)
	end

	function M.color(name)
		return COLORS[name] or "#888888"
	end

	return M
end
