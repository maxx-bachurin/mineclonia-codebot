local filter = core.settings:get("codebot_test_filter") or ""
local passed, failed = 0, 0
local T = {http = core.request_http_api()}

local function show(v)
	return type(v) == "table" and dump(v, "") or tostring(v) .. " (" .. type(v) .. ")"
end

function T.same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in pairs(a) do if not T.same(v, b[k]) then return false end end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true
end

function T.eq(got, want, what)
	if not T.same(got, want) then
		error((what or "value") .. ": got " .. show(got) .. ", want " .. show(want), 2)
	end
end

function T.ok(v, what) if not v then error((what or "expected true") .. ": got " .. show(v), 2) end end
function T.no(v, what) if v then error((what or "expected false") .. ": got " .. show(v), 2) end end

-- Tests run one after another in coroutines, after the area around (0,10,0) is active.
local queue = {}
function T.test(name, fn)
	if filter ~= "" and not name:find(filter, 1, true) then return end
	queue[#queue + 1] = {name = name, fn = fn}
end

function T.wait(seconds) coroutine.yield(seconds) end

-- A slow test makes the next step report a huge dtime, so count at most 0.1 s per step and at least 3 steps.
local waiting
local function after_steps(seconds, fn) waiting = {left = seconds, steps = 0, fn = fn} end
core.register_globalstep(function(dtime)
	local w = waiting
	if not w then return end
	w.left = w.left - math.min(dtime, 0.1); w.steps = w.steps + 1
	if w.left <= 0 and w.steps >= 3 then waiting = nil; w.fn() end
end)

local function finish()
	print(("SUMMARY passed=%d failed=%d"):format(passed, failed))
	core.request_shutdown("tests done")
end

local function run_next()
	local t = table.remove(queue, 1)
	if not t then return finish() end
	local co = coroutine.create(function()
		return xpcall(t.fn, function(e) return tostring(e) .. "\n" .. debug.traceback("", 2) end)
	end)
	local function resume()
		local alive, ok, err = coroutine.resume(co)
		if coroutine.status(co) ~= "dead" then return after_steps(ok, resume) end
		if alive and ok then
			passed = passed + 1
		else
			failed = failed + 1
			print("FAIL " .. t.name .. ": " .. tostring(alive and err or ok):gsub("\n", "\n    "))
		end
		run_next()
	end
	resume()
end

local base = vector.new(0, 10, 0)
local function when_active(fn, tries)
	if core.compare_block_status(base, "active") then return fn() end
	if tries == 0 then print("FAIL setup: test area never became active") failed = 1 return finish() end
	core.after(0.2, when_active, fn, tries - 1)
end

core.register_on_mods_loaded(function()
	core.after(0, function()
		local dir = core.get_modpath("codebot_tests")
		-- test_world.lua stays last: its final test prepares the agent for the second server start.
		local files = {"test_program.lua", "test_vm.lua", "test_qr.lua", "test_mcp.lua", "test_robust.lua", "test_core.lua", "test_combat.lua", "test_build.lua", "test_editor.lua", "test_web.lua", "test_locales.lua", "test_direct.lua", "test_look.lua", "test_world.lua"}
		local boot = core.settings:get("codebot_test_boot"); if boot == "2" then files = {"test_restart.lua"} elseif boot == "3" then files = {"test_probe.lua"} end
		for _, file in ipairs(files) do
			local ok, err = pcall(function() dofile(dir .. "/" .. file)(T) end)
			if not ok then
				failed = failed + 1
				print("FAIL load " .. file .. ": " .. tostring(err))
			end
		end
		core.emerge_area(vector.new(-32, -16, -32), vector.new(47, 47, 47), function(_, _, left)
			if left > 0 then return end
			core.forceload_block(base, true)
			when_active(run_next, 50)
		end)
	end)
end)
