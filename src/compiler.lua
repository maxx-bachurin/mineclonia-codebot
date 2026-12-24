-- SPDX-License-Identifier: GPL-3.0-or-later
return function(P)
	local M = {}

	M.VERSION = 1

	local function copy(v)
		if v == nil then return nil end
		return P.copy(v)
	end

	local function compile_program(p)
		local code = {}

		local function emit(instr)
			code[#code + 1] = instr
			return #code
		end

		local compile_list

		local function compile_stmt(node, path)
			local typ = node.type
			if typ == "move" then
				local init_idx = emit({
					op = "move_init",
					path = path,
					fields = copy(node.fields),
					args = copy(node.args),
				})
				emit({op = "move_step", path = path, fields = copy(node.fields)})
				code[init_idx].skip = #code + 1
			elseif typ == "repeat" then
				local enter_idx = emit({
					op = "repeat_enter",
					path = path,
					args = copy(node.args),
				})
				compile_list(node.body, path .. ".body")
				local end_idx = emit({
					op = "repeat_end",
					path = path,
					target = enter_idx + 1,
				})
				code[enter_idx].exit = end_idx + 1
			elseif typ == "forever" then
				local start_idx = #code + 1
				compile_list(node.body, path .. ".body")
				emit({op = "forever_end", path = path, target = start_idx})
			elseif typ == "while" then
				local check_idx = emit({
					op = "while_check",
					path = path,
					args = copy(node.args),
				})
				compile_list(node.body, path .. ".body")
				emit({op = "jump", path = path, target = check_idx})
				code[check_idx].exit = #code + 1
			elseif typ == "if" then
				local branch_idx = emit({
					op = "branch",
					path = path,
					args = copy(node.args),
				})
				compile_list(node.body, path .. ".body")
				code[branch_idx].false_target = #code + 1
			elseif typ == "if_else" then
				local branch_idx = emit({
					op = "branch",
					path = path,
					args = copy(node.args),
				})
				compile_list(node.body, path .. ".body")
				local skip_idx = emit({op = "jump", path = path})
				code[branch_idx].false_target = #code + 1
				compile_list(node.else_body, path .. ".else_body")
				code[skip_idx].target = #code + 1
			elseif typ == "stop" then
				emit({op = "stop", path = path})
			else
				emit({
					op = typ,
					path = path,
					fields = copy(node.fields),
					args = copy(node.args),
				})
			end
		end

		compile_list = function(list, prefix)
			for i = 1, #list do
				compile_stmt(list[i], prefix .. "." .. tostring(i))
			end
		end

		compile_list(p.body, "body")
		return code
	end

	function M.compile(p)
		local ok, msg, path = P.validate(p)
		if not ok then return nil, msg, path end
		return compile_program(p)
	end

	return M
end
