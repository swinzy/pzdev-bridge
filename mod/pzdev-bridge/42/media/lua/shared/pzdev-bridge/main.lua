-- The part that talks to pz-dev. PROTOCOL.md describes files, states and commands.
local json = require "pzdev-bridge/json"
local test = require "pzdev-bridge/test"
local join = require "pzdev-bridge/join"

local PROTOCOL = 1
local FAILURE_PAUSE = 1000 -- the game sometimes gives the reason only in a second event
local CLIENT_STATES = { terms = true, menu = true, connecting = true, creating = true, in_game = true, failed = true }

local session, folder, state, reason, stateTime
local last = 0 -- number of the last command that was started
local current -- the command that is not finished yet
local failure -- { time, reason } of a connection that just failed

local function readAll(name)
	local storage = getModStorage()
	if not storage:exists(name) then return nil end
	local reader = storage:reader(name)
	if not reader then return nil end
	local lines, line = {}, reader:readLine()
	while line do
		lines[#lines + 1] = line
		line = reader:readLine()
	end
	reader:close()
	return table.concat(lines, "\n")
end

local function write(name, text)
	local writer = getModStorage():writer(name)
	writer:write(text .. "\n")
	writer:close()
end

-- Session

local function readSession()
	local text = readAll("session.lua")
	if not text then return nil end
	local ok, value = test.execute(text, "session.lua")
	if not ok or type(value) ~= "table" then return nil, "invalid" end
	if value.protocol ~= PROTOCOL then return nil, "protocol" end
	local id = value.session
	if type(id) ~= "string" or not id:match("^[0-9a-f]+$") or #id < 16 or #id > 64
		or type(value.instance) ~= "string" or type(value.folder) ~= "string" or type(value.expires) ~= "number"
		or (value.role == "client" and (type(value.server) ~= "string" or not value.server:match("^.+:[0-9]+$"))) then
		return nil, "invalid"
	end
	return value
end

-- Returns why the bridge may not work here, or nil.
local function findProblem(value)
	if value.role ~= (isServer() and "server" or "client") then return "role" end
	if value.folder ~= getMyDocumentFolder() then return "folder" end
	if getTimestampMs() >= value.expires then return "expired" end
	if isServer() and getServerOptions():getBoolean("Public") ~= false then return "public" end
	if isClient() and getServerIP() .. ":" .. getServerPort() ~= value.server then return "address" end
end

-- State and results

local function setState(name, why)
	state, reason, stateTime = name, why, getTimestampMs()
	write(folder .. "state.json", '{"session": ' .. json.quote(session.session) .. ', "state": ' .. json.quote(name)
		.. ', "reason": ' .. json.encode(why) .. ', "time": ' .. json.encode(stateTime) .. "}\nend")
end

local function turnOff(why)
	print("[pzdev-bridge] off: " .. why)
	setState("off", why)
	current = nil
end

local function remember(command, isDone)
	write(folder .. "last.txt", command.number .. " " .. command.kind .. " " .. command.started .. " "
		.. (command.timeout or 0) .. " " .. (isDone and "done" or "started"))
end

local function finish(status, value, message, trace)
	local command = current
	current = nil
	local ok, text = pcall(json.encode, value)
	if not ok then
		status, text, message, trace = "error", "null", tostring(text), nil
	end
	write(folder .. string.format("out/%06d.json", command.number), '{"number": ' .. command.number
		.. ', "status": ' .. json.quote(status) .. ', "value": ' .. text
		.. ', "message": ' .. json.encode(message and tostring(message)) .. ', "trace": ' .. json.encode(trace and tostring(trace))
		.. ', "ms": ' .. (getTimestampMs() - command.started) .. "}\nend")
	remember(command, true)
end

local function finishWithError(problem, trace)
	if type(problem) == "table" and problem.failed then
		finish("failed", nil, problem.failed, trace)
	else
		finish("error", nil, tostring(problem), trace)
	end
end

local function setFailed(why, status)
	failure = nil
	write(folder .. "failed.txt", why)
	setState("failed", why)
	if current and current.kind == "join" then finish(status or "failed", nil, why) end
end

-- Commands

-- One of the functions of a step. Returns true and its value, or false after the step has ended.
local function call(name)
	local command = current
	if not command.definition[name] then return true end
	local ok, value, trace = test.call(command.definition[name], command.context)
	if ok then return true, value end
	finishWithError(value, trace)
	return false
end

local function continueStep()
	local command = current
	if command.definition.wait then
		local ok, value = call("wait")
		if not ok then return end
		if not value then
			if getTimestampMs() - command.started >= command.timeout * 1000 then
				finish("timeout", nil, "wait was not true within " .. command.timeout .. " s")
			end
			return
		end
	end
	local ok, value = call("check")
	if not ok then return end
	if not command.definition.check then value = command.value end
	finish("passed", value)
end

local commands = {}

function commands.join(command)
	setState("connecting")
	join.connect(session.server, command)
	-- They are not needed any more.
	command.username, command.password, command.server_password = nil, nil, nil
end

function commands.plan(command)
	local loaded, problem, trace = test.load(command.source, command.file)
	if not loaded then return finish("error", nil, problem, trace) end
	finish("passed", test.plan(loaded))
end

function commands.step(command)
	local loaded, problem, trace = test.load(command.source, command.file)
	if not loaded then return finish("error", nil, problem, trace) end
	command.definition = loaded.steps[command.step]
	if not command.definition then return finish("error", nil, "there is no step " .. tostring(command.step)) end
	if command.definition.action then return finish("error", nil, "pz-dev does this step") end
	command.context = test.newContext(command.results or {})
	local ok, value = call("run")
	if not ok then return end
	command.value = value
	continueStep()
end

function commands.run(command)
	local ok, value, trace = test.execute(command.source, "run")
	if ok then finish("passed", value) else finishWithError(value, trace) end
end

function commands.screenshot(command)
	if type(command.name) ~= "string" or not command.name:match("^[0-9a-z_-]+$") then
		return finish("error", nil, "the name is not valid")
	end
	takeScreenshot(command.name .. ".png")
	finish("passed")
end

function commands.quit()
	finish("passed")
	setState("quitting")
	getCore():quitToDesktop()
end

local function isAllowed(kind)
	if kind == "join" then return state == "menu" end
	if kind == "screenshot" or kind == "quit" then return CLIENT_STATES[state] end
	return state == "in_game" or state == "ready"
end

local function startNext()
	local number = last + 1
	local name = folder .. string.format("in/%06d.lua", number)
	local text = readAll(name)
	if not text then return end
	last = number
	local ok, command = test.execute(text, "command")
	if not ok or type(command) ~= "table" then command = { kind = "invalid" } end
	if not commands[command.kind] then command.kind = "invalid" end
	command.number, command.started = number, getTimestampMs()
	current = command
	remember(command)
	getModStorage():delete(name)
	local problem = findProblem(session)
	if problem then
		finish("error", nil, "off: " .. problem)
		return turnOff(problem)
	end
	if command.kind == "invalid" then return finish("error", nil, "the command is not valid") end
	if not isAllowed(command.kind) then return finish("error", nil, "not allowed in " .. state) end
	local done, message, trace = pcall(commands[command.kind], command)
	if not done and current then finishWithError(message, trace) end
end

-- Called whenever the game gives time

local function isJoining()
	return state == "connecting" or state == "creating" or state == "loading"
end

local function continueJoin()
	if failure then
		if getTimestampMs() - failure.time >= FAILURE_PAUSE then setFailed(failure.reason or "connection failed") end
		return
	end
	if current and state ~= "loading" and getTimestampMs() - current.started >= current.timeout * 1000 then
		pcall(forceDisconnect)
		return setFailed("timeout", "timeout")
	end
	local ok, name = pcall(join.continue)
	if not ok then return setFailed("the bridge cannot use a screen: " .. tostring(name)) end
	if name and name ~= state then setState(name) end
end

local function tick()
	if state == "off" or state == "quitting" then return end
	if getTimestampMs() - (stateTime or 0) >= 1000 and state then setState(state, reason) end
	if isJoining() then return continueJoin() end
	if current then
		if current.definition then continueStep() end
	else
		startNext()
	end
end

local function onConnectFailed(message, detail)
	if not isJoining() then return end
	if message and detail and detail ~= "" then message = message .. " " .. detail end
	failure = failure or { time = getTimestampMs() }
	failure.reason = failure.reason or message
	-- No ticks come while loading.
	if state == "loading" then setFailed(failure.reason or "connection failed") end
end

local function onConnectionStateChanged(name, message)
	if name == "Failed" then
		onConnectFailed(message and message ~= "" and getText("UI_servers_" .. message) or nil)
	elseif name == "Disconnected" then
		onConnectFailed(nil)
	end
end

-- The game creates the screen in the same event, but after this file's handler. So it is used on the next picture.
local isInTerms = false

local function onEnterState(entered)
	isInTerms = instanceof(entered, "TermsOfServiceState")
end

local function onRenderTick()
	if not isInTerms then return end
	if state ~= "terms" then
		local screen = ISTermsOfServiceUI.instance
		if not (screen and screen:isReallyVisible()) then return end
		if session.accept_terms == true then
			isInTerms = false
			return screen:onButtonAccept()
		end
		setState("terms")
	end
	tick()
end

local function onGameStart()
	if not isJoining() then return end
	local problem = findProblem(session)
	if problem then
		if current then finish("error", nil, "off: " .. problem) end
		return turnOff(problem)
	end
	setState("in_game")
	if current then finish("passed") end
end

-- Windows that open by themselves would cover the game and take clicks. The client saves this in its own options.
local function hideTutorials()
	getCore():setOptionShowSurvivalGuide(false)
	getCore():setShowFirstTimeSearchTutorial(false)
end

local function registerClient()
	hideTutorials()
	Events.OnGameStateEnter.Add(onEnterState)
	Events.OnRenderTick.Add(onRenderTick)
	Events.OnFETick.Add(function()
		isInTerms = false
		if not state or state == "terms" then setState("menu") end
		tick()
	end)
	Events.OnPreMapLoad.Add(function() if isJoining() then setState("loading") end end)
	Events.OnGameStart.Add(onGameStart)
	Events.OnTickEvenPaused.Add(function() if state ~= "loading" then tick() end end)
	Events.OnConnectFailed.Add(onConnectFailed)
	Events.OnConnectionStateChanged.Add(onConnectionStateChanged)
	Events.OnDisconnect.Add(function() if state == "in_game" then setFailed("disconnected") end end)
end

local function registerServer()
	Events.OnTickEvenPaused.Add(function()
		if not state then setState("ready") end
		tick()
	end)
end

-- Joining loads all Lua again: go on where the last command was.
local function restore()
	local number, kind, started, timeout, status = (readAll(folder .. "last.txt") or ""):match("^(%d+) (%S+) (%S+) (%S+) (%S+)")
	if number then
		last = tonumber(number)
		if status ~= "done" then
			current = { number = last, kind = kind, started = tonumber(started), timeout = tonumber(timeout) }
		end
	end
	local failed = readAll(folder .. "failed.txt")
	if failed then
		setState("failed", failed)
	elseif current and kind == "join" and isClient() then
		setState("connecting")
		return
	end
	if current then finish("error", nil, "interrupted") end
end

local function start()
	local value, problem = readSession()
	if not value and not problem then return end
	problem = problem or findProblem(value)
	if problem then
		print("[pzdev-bridge] off: " .. problem)
		return
	end
	session, folder = value, value.session .. "/"
	print("[pzdev-bridge] on: " .. value.session)
	restore()
	if isServer() then registerServer() else registerClient() end
end

start()
