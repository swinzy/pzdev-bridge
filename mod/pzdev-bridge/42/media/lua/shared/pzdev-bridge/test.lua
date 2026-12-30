-- Test files: loading, checking, and running one step.
local STEP_ENTRIES = {
	on = "string", name = "string", timeout = "number", exceptions = "string", action = "string", keys = "string",
	run = "function", wait = "function", check = "function",
}

local function sameValue(a, b)
	if a == b then return true end
	if type(a) ~= "table" or type(b) ~= "table" then return false end
	for key, value in pairs(a) do
		if not sameValue(value, b[key]) then return false end
	end
	for key in pairs(b) do
		if a[key] == nil then return false end
	end
	return true
end

local function show(value, depth)
	if type(value) == "string" then return '"' .. value .. '"' end
	if type(value) ~= "table" then return tostring(value) end
	if (depth or 0) >= 3 then return "{...}" end
	local parts = {}
	for key, entry in pairs(value) do
		parts[#parts + 1] = tostring(key) .. " = " .. show(entry, (depth or 0) + 1)
	end
	return "{" .. table.concat(parts, ", ") .. "}"
end

-- The game gives a function no name when it is written as { name = function() end }, and an error that passes a function
-- without a name loses its message: this one comes instead.
local LOST_MESSAGE = "Method name is null"
local failure -- the last check that was not met, in case its message gets lost

local function fail(message, text)
	failure = { failed = text and (tostring(text) .. ": " .. message) or message }
	error(failure)
end

local checks = {}

function checks.ok(value, text)
	if not value then fail("got " .. show(value), text) end
end

function checks.equal(actual, expected, text)
	if not sameValue(actual, expected) then fail("expected " .. show(expected) .. ", got " .. show(actual), text) end
end

function checks.near(actual, expected, distance, text)
	if type(actual) ~= "number" or not (math.abs(actual - expected) <= distance) then
		fail("expected " .. show(expected) .. " within " .. show(distance) .. ", got " .. show(actual), text)
	end
end

function checks.fail(text)
	fail(tostring(text or "failed"))
end

local function newContext(results)
	return { data = {}, results = results, ok = checks.ok, equal = checks.equal, near = checks.near, fail = checks.fail }
end

-- Like pcall. The second value is a table with the entry "failed" if a check was not met.
local function call(body, ...)
	failure = nil
	local ok, value, trace = pcall(body, ...)
	if ok or type(value) ~= "string" then return ok, value, trace end
	if not value:find(LOST_MESSAGE, 1, true) then
		-- The game adds the name of the Java exception, such as " java.lang.RuntimeException".
		value = value:gsub(" [%w_.$]+%.[%w_$]*Exception$", ""):gsub(" [%w_.$]+%.[%w_$]*Error$", "")
		return false, value, trace
	end
	return false, failure or "an error in a function without a name, so the game lost its message; the trace has the line", trace
end

-- Gives the functions of the steps a name: run = function( becomes ["run"] = function(
local function nameFunctions(source)
	for _, name in ipairs({ "run", "wait", "check" }) do
		source = source:gsub("([{,;%s])" .. name .. "(%s*=%s*function%s*%()", '%1["' .. name .. '"]%2')
	end
	return source
end

local function checkStep(step, number, clients, names)
	local where = "step " .. number
	if type(step) ~= "table" then return where .. " is not a table" end
	for key, value in pairs(step) do
		if not STEP_ENTRIES[key] then return where .. " has an unknown entry " .. tostring(key) end
		if type(value) ~= STEP_ENTRIES[key] then return where .. ": " .. key .. " has to be a " .. STEP_ENTRIES[key] end
	end
	if not step.name or step.name == "" then return where .. " has no name" end
	where = where .. " (" .. step.name .. ")"
	if names[step.name] then return where .. ": the name is used twice" end
	names[step.name] = true
	local client = step.on and tonumber(step.on:match("^client([1-9][0-9]*)$"))
	if step.on ~= "server" and not (client and client <= clients) then
		return where .. ": on has to be server or client1 to client" .. clients
	end
	if step.timeout and not (step.timeout > 0) then return where .. ": timeout has to be more than 0" end
	if step.exceptions and step.exceptions ~= "warn" and step.exceptions ~= "fail" then
		return where .. ": exceptions has to be warn or fail"
	end
	local hasFunction = step.run or step.wait or step.check
	if step.action then
		if step.action ~= "start" and step.action ~= "stop" and step.action ~= "keys" then
			return where .. ": action has to be start, stop or keys"
		end
		if not client then return where .. ": only a client can have an action" end
		if hasFunction then return where .. ": a step with an action cannot have run, wait or check" end
		if step.action == "keys" then
			if not step.keys or not step.keys:find("%S") then return where .. ": keys has to say which keys" end
			if step.timeout then return where .. ": a step with keys cannot have a timeout" end
		end
	elseif not hasFunction then
		return where .. " has none of run, wait, check and action"
	end
	if step.keys and step.action ~= "keys" then return where .. ": keys needs action = \"keys\"" end
end

local function check(test)
	if type(test) ~= "table" then return "the file does not return a table" end
	local clients, mods = test.clients or 1, test.mods or {}
	if type(clients) ~= "number" or clients < 0 or clients ~= math.floor(clients) then return "clients has to be a whole number" end
	if type(mods) ~= "table" then return "mods has to be a list" end
	for _, mod in pairs(mods) do
		if type(mod) ~= "string" then return "mods can only have strings" end
	end
	if type(test.steps) ~= "table" or #test.steps == 0 then return "there are no steps" end
	local names = {}
	for number, step in ipairs(test.steps) do
		local problem = checkStep(step, number, clients, names)
		if problem then return problem end
	end
end

-- Runs Lua text. Returns true and its first value, or false, a message and a stack trace.
local function execute(source, name)
	local chunk, problem = loadstring(source, name)
	if not chunk then return false, tostring(problem) end
	return call(chunk)
end

local function load(source, file)
	-- Outside of a table the new form is not valid Lua; then the file stays as it is.
	local named = nameFunctions(source)
	local ok, test, trace = execute(loadstring(named, file) and named or source, file)
	if not ok then return nil, tostring(test), trace end
	local problem = check(test)
	if problem then return nil, file .. ": " .. problem end
	return test
end

local function plan(test)
	local steps = {}
	for i, step in ipairs(test.steps) do
		steps[i] = {
			on = step.on, name = step.name, timeout = step.timeout, exceptions = step.exceptions, action = step.action,
			keys = step.keys,
		}
	end
	return { clients = test.clients or 1, mods = test.mods or {}, steps = steps }
end

return { newContext = newContext, call = call, execute = execute, load = load, plan = plan }
