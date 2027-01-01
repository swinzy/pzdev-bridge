-- Tests of the bridge with a pretended game. See tests/run.sh.
local SESSION = "0123456789abcdef"
local game, passed = nil, 0

local function newGame(options)
	game = { now = 1000000, isServer = options.isServer, isClient = false, folder = "/data", public = false, address = { "127.0.0.1", "16261" }, log = {}, handlers = {} }
end

local function storage()
	return {
		exists = function(_, name) return readData(name) ~= nil end,
		reader = function(_, name)
			local text = readData(name)
			local lines, i = {}, 0
			for line in text:gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
			return { readLine = function() i = i + 1 return lines[i] end, close = function() end }
		end,
		writer = function(_, name)
			local parts = {}
			return { write = function(_, text) parts[#parts + 1] = text end, close = function() writeData(name, table.concat(parts)) end }
		end,
		delete = function(_, name) return deleteData(name) end,
	}
end

function getModStorage() return storage() end
function getTimestampMs() return game.now end
function getMyDocumentFolder() return game.folder end
function isServer() return game.isServer end
function isClient() return game.isClient end
function getServerIP() return game.address[1] end
function getServerPort() return game.address[2] end
function getServerOptions() return { getBoolean = function() return game.public end } end
function getText(name) return name end
function forceDisconnect() game.isDisconnected = true end
function takeScreenshot(name) game.screenshot = name end
function getCore()
	return {
		quitToDesktop = function() game.hasQuit = true end,
		setOptionShowSurvivalGuide = function(_, value) game.hasGuide = value end,
		setShowFirstTimeSearchTutorial = function(_, value) game.hasSearchTutorial = value end,
	}
end
function instanceof(object, name) return object.class == name end
local realPrint = print
function print(text) game.log[#game.log + 1] = text end

Events = setmetatable({}, { __index = function(_, name)
	return { Add = function(handler)
		game.handlers[name] = game.handlers[name] or {}
		table.insert(game.handlers[name], handler)
	end }
end })
local function fire(name, a, b, c)
	for _, handler in ipairs(game.handlers[name] or {}) do handler(a, b, c) end
end

local loaded
function require(name)
	if loaded[name] == nil then loaded[name] = loadstring(readFile(MOD_LUA .. "/" .. name .. ".lua"), name)() or true end
	return loaded[name]
end
local function loadBridge()
	loaded, game.handlers = {}, {}
	require "pzdev-bridge/main"
end

local function session(changes)
	local values = { protocol = "1", session = '"' .. SESSION .. '"', role = '"server"', instance = '"a"', folder = '"/data"', expires = "9000000" }
	for key, value in pairs(changes or {}) do values[key] = value end
	local parts = {}
	for key, value in pairs(values) do parts[#parts + 1] = key .. " = " .. value end
	writeData("session.lua", "return { " .. table.concat(parts, ", ") .. " }\n")
end
local number
local function clean()
	number = 0
	for i = 1, 40 do
		deleteData(SESSION .. string.format("/in/%06d.lua", i))
		deleteData(SESSION .. string.format("/out/%06d.json", i))
	end
	for _, name in ipairs({ "session.lua", SESSION .. "/state.json", SESSION .. "/last.txt", SESSION .. "/failed.txt" }) do deleteData(name) end
end
local function send(text)
	number = number + 1
	writeData(SESSION .. string.format("/in/%06d.lua", number), "return " .. text .. "\n")
end
local function result() return readData(SESSION .. string.format("/out/%06d.json", number)) end
local function state() return (readData(SESSION .. "/state.json") or ""):match('"state": "(%S+)"') end
local function quoted(text)
	return '"' .. text:gsub('[%c"\\]', function(c) return string.format("\\%03d", string.byte(c)) end) .. '"'
end

local function has(text, part)
	if not text or not text:find(part, 1, true) then error("expected " .. part .. " in " .. tostring(text)) end
end
local function same(actual, expected)
	if actual ~= expected then error("expected " .. tostring(expected) .. ", got " .. tostring(actual)) end
end
local function testCase(name, body)
	clean()
	local ok, problem, trace = pcall(body)
	if not ok then error(name .. ": " .. tostring(problem) .. "\n" .. tostring(trace)) end
	passed = passed + 1
end

local function server(changes)
	newGame({ isServer = true })
	session(changes)
	loadBridge()
	fire("OnTickEvenPaused")
end
local function runLua(text)
	send('{ kind = "run", source = ' .. quoted(text) .. " }")
	fire("OnTickEvenPaused")
	return result()
end

testCase("silent without a session", function()
	newGame({ isServer = true })
	loadBridge()
	same(#game.log, 0)
	same(game.handlers.OnTickEvenPaused, nil)
end)

for change, reason in pairs({ ["protocol=2"] = "protocol", ['folder="/other"'] = "folder", ["expires=5"] = "expired", ['role="client"'] = "invalid",
	['session="../x"'] = "invalid" }) do
	testCase("off: " .. change, function()
		local key, value = change:match("^(%w+)=(.*)$")
		server({ [key] = value })
		same(game.log[1], "[pzdev-bridge] off: " .. reason)
		same(#game.log, 1)
		same(state(), nil)
	end)
end
testCase("off: role", function()
	server({ role = '"client"', server = '"127.0.0.1:16261"' })
	same(game.log[1], "[pzdev-bridge] off: role")
end)
testCase("off: public", function()
	newGame({ isServer = true })
	game.public = true
	session()
	loadBridge()
	same(game.log[1], "[pzdev-bridge] off: public")
end)
testCase("public later", function()
	server()
	same(state(), "ready")
	game.public = true
	has(runLua("done = true"), '"message": "off: public"')
	same(done, nil)
	same(state(), "off")
end)

testCase("run and values", function()
	server()
	has(runLua("return { a = { 1, 2.5, true }, b = 'x\"\\n\\\\' }"), '"status": "passed"')
	has(result(), '"a": [1, 2.5, true]')
	has(result(), '"b": "x\\"\\n\\\\"')
	has(result(), "}\nend\n")
	has(runLua("return {}"), '"value": {}')
	has(runLua("return"), '"value": null')
	has(runLua("return 0/0"), '"message": "value is nan"')
	has(runLua("return { x = { print } }"), "value.x[1] is a function")
	has(runLua("return { 1, nil, 3 }"), "neither a list")
	has(runLua("return { 1, a = 2 }"), "neither a list")
	has(runLua("local t = {} t.t = t return t"), "value.t contains itself")
	has(runLua("return = 1"), '"status": "error"')
	has(runLua("local a = nil return a.b"), '"message": "attempted index: b of non-table: null"')
	has(runLua("error('see file.txt')"), '"message": "see file.txt')
	same(readData(SESSION .. "/in/000001.lua"), nil)
end)

testCase("bad commands", function()
	server()
	send("{ kind = 'nonsense' }") fire("OnTickEvenPaused")
	has(result(), "the command is not valid")
	send("= broken") fire("OnTickEvenPaused")
	has(result(), "the command is not valid")
	send("{ kind = 'quit' }") fire("OnTickEvenPaused")
	has(result(), "not allowed in ready")
end)

local FILE = [[
return { clients = 2, mods = { "./A" }, extra = 1, steps = {
	{ on = "server", name = "one", run = function(t) return { x = t.results.zero } end },
	{ on = "client2", name = "two", timeout = 3, exceptions = "fail",
		run = function(t) t.data.n = 0 return "run" end,
		wait = function(t) t.data.n = t.data.n + 1 return t.data.n >= 3 end },
	{ on = "server", name = "three", check = function(t) t.equal({ 1, { a = 2 } }, { 1, { a = 3 } }, "tables") end },
	{ on = "server", name = "four", wait = function() return false end },
	{ on = "server", name = "five", wait = function() local a = nil return a.b end },
	{ on = "server", name = "six", run = function(t) t.near(1, 1.05, 0.1) t.ok(1) t.equal({ 1 }, { 1 }) return 1 end, check = function() return 2 end },
} }
]]
local function step(index, extra)
	send('{ kind = "step", file = "a.lua", step = ' .. index .. ", timeout = 3, results = { zero = 7 }, source = " .. quoted(FILE) .. " }")
	fire("OnTickEvenPaused")
	return result()
end

testCase("plan", function()
	server()
	send('{ kind = "plan", file = "a.lua", source = ' .. quoted(FILE) .. " }") fire("OnTickEvenPaused")
	has(result(), '"clients": 2')
	has(result(), '"mods": ["./A"]')
	has(result(), '"name": "two"')
	has(result(), '"exceptions": "fail"')
	same(select(2, result():gsub('"exceptions"', "")), 1)
	for bad, message in pairs({ ["return 1"] = "does not return a table", ["return { steps = {} }"] = "no steps",
		["return { steps = { { on = 'server', name = 'a', chek = 1 } } }"] = "unknown entry chek",
		["return { steps = { { on = 'client2', name = 'a', run = function() end } } }"] = "on has to be",
		["return { steps = { { on = 'server', name = 'a' } } }"] = "none of run",
		["return { steps = { { on = 'server', name = 'a', exceptions = 'no', run = function() end } } }"] = "exceptions has to be warn or fail",
		["return { steps = { { on = 'client1', name = 'a', action = 'kill' } } }"] = "action has to be start, stop or keys",
		["return { steps = { { on = 'server', name = 'a', action = 'stop' } } }"] = "only a client can have an action",
		["return { steps = { { on = 'client1', name = 'a', action = 'stop', wait = function() end } } }"] = "cannot have run, wait or check",
		["return { steps = { { on = 'client1', name = 'a', action = 'keys' } } }"] = "keys has to say which keys",
		["return { steps = { { on = 'client1', name = 'a', action = 'keys', keys = ' ' } } }"] = "keys has to say which keys",
		["return { steps = { { on = 'client1', name = 'a', action = 'keys', keys = 'key:e', timeout = 5 } } }"] = "cannot have a timeout",
		["return { steps = { { on = 'client1', name = 'a', action = 'stop', keys = 'key:e' } } }"] = "keys needs action",
		["return { steps = { { on = 'client1', name = 'a', keys = 'key:e', run = function() end } } }"] = "keys needs action" }) do
		send('{ kind = "plan", file = "b.lua", source = ' .. quoted(bad) .. " }") fire("OnTickEvenPaused")
		has(result(), message)
	end
	local good = "return { steps = { { on = 'client1', name = 'a', action = 'stop' }, { on = 'client1', name = 'b', action = 'start', timeout = 9 }, { on = 'client1', name = 'c', action = 'keys', keys = 'down:e wait:0.1 up:e' } } }"
	send('{ kind = "plan", file = "c.lua", source = ' .. quoted(good) .. " }") fire("OnTickEvenPaused")
	has(result(), '"action": "stop"')
	has(result(), '"action": "start"')
	has(result(), '"keys": "down:e wait:0.1 up:e"')
	send('{ kind = "step", file = "c.lua", step = 1, timeout = 3, results = {}, source = ' .. quoted(good) .. " }") fire("OnTickEvenPaused")
	has(result(), "pz-dev does this step")
end)

testCase("steps", function()
	server()
	has(step(1), '"value": {"x": 7}')
	same(step(2), nil)
	fire("OnTickEvenPaused")
	same(result(), nil)
	fire("OnTickEvenPaused")
	has(result(), '"value": "run"')
	has(step(3), '"status": "failed"')
	has(result(), "tables: expected {")
	same(step(4), nil)
	game.now = game.now + 2999 fire("OnTickEvenPaused")
	same(result(), nil)
	game.now = game.now + 1 fire("OnTickEvenPaused")
	has(result(), '"status": "timeout"')
	has(step(5), '"message": "attempted index: b of non-table: null"')
	has(step(6), '"value": 2')
	has(step(9), "there is no step 9")
end)

testCase("functions without a name", function()
	server()
	local function send1(source)
		send('{ kind = "step", file = "c.lua", step = 1, timeout = 3, results = {}, source = ' .. quoted(source) .. " }")
		fire("OnTickEvenPaused")
		return result()
	end
	local helper = "local h = { f = function(t) %s end }\nreturn { steps = { { on = 'server', name = 'a', run = function(t) h.f(t) end } } }"
	has(send1(helper:format("t.equal(1, 2)")), '"status": "failed", "value": null, "message": "expected 2, got 1"')
	has(send1(helper:format("local a = nil return a.b")), "lost its message")
	has(result(), ":1")
	has(send1("run = function() end\nreturn { steps = { { on = 'server', name = 'a', run = function() return 4 end } } }"), '"value": 4')
	has(send1("return { steps = { { on = 'server', name = 'a', -- text\n run = function() error('mine') end } } }"), '"message": "mine')
end)

testCase("interrupted once", function()
	server()
	step(4)
	loadBridge()
	has(result(), '"message": "interrupted"')
	deleteData(SESSION .. "/out/000001.json")
	loadBridge()
	same(result(), nil)
	fire("OnTickEvenPaused")
	has(runLua("return 5"), '"value": 5')
end)

-- Client

local function screen(name)
	return { class = name, isReallyVisible = function(self) return game.screen == name end,
		onOptionMouseDown = function(_, button) game.pressed[#game.pressed + 1] = name .. button.internal game.screen = game.nextScreen[name] end,
		clickNext = function() game.pressed[#game.pressed + 1] = name game.screen = game.nextScreen[name] end,
		listbox = {} }
end
local function client(changes)
	newGame({ isServer = false })
	game.pressed, game.nextScreen = {}, { spawn = "profession", profession = "character" }
	MapSpawnSelect, ServerConnectPopup = { instance = screen("spawn") }, { instance = screen("popup") }
	MainScreen = { instance = { charCreationProfession = screen("profession"), charCreationMain = screen("character"), bottomPanel = {} } }
	ConnectToServer = { instance = { connect = function(_, _, _, user, password, host, _, port) game.connected = user .. password .. host .. port end } }
	local values = { role = '"client"', server = '"127.0.0.1:16261"' }
	for key, value in pairs(changes or {}) do values[key] = value end
	session(values)
	loadBridge()
end
local function menuTick(ms) game.now = game.now + (ms or 200) fire("OnFETick") end
local function startJoin()
	fire("OnFETick")
	send('{ kind = "join", username = "u", password = "secret", timeout = 60 }')
	menuTick()
end

testCase("no tutorials", function()
	client()
	same(game.hasGuide, false)
	same(game.hasSearchTutorial, false)
	clean()
	newGame({ isServer = false })
	loadBridge()
	same(game.hasGuide, nil)
	same(game.hasSearchTutorial, nil)
end)

testCase("terms", function()
	local terms = { class = "TermsOfServiceState" }
	client()
	ISTermsOfServiceUI = { instance = { isReallyVisible = function() return true end, onButtonAccept = function() game.hasAccepted = true end } }
	fire("OnGameStateEnter", terms)
	fire("OnRenderTick")
	same(state(), "terms")
	same(game.hasAccepted, nil)
	fire("OnFETick")
	same(state(), "menu")
	client({ accept_terms = "true" })
	fire("OnGameStateEnter", terms)
	fire("OnRenderTick")
	same(game.hasAccepted, true)
end)

testCase("join across the reload", function()
	client()
	startJoin()
	same(game.connected, "usecret127.0.0.116261")
	same(state(), "connecting")
	game.isClient, game.screen = true, "spawn"
	loadBridge()
	same(result(), nil)
	for _ = 1, 10 do menuTick() end
	same(table.concat(game.pressed, " "), "spawn professionNEXT characterNEXT")
	same(state(), "loading")
	fire("OnTickEvenPaused")
	fire("OnGameStart")
	same(state(), "in_game")
	has(result(), '"status": "passed"')
	same((readData(SESSION .. "/last.txt") .. result() .. table.concat(game.log)):find("secret"), nil)
	has(runLua("return 1"), '"value": 1')
	fire("OnDisconnect")
	same(state(), "failed")
	game.isClient = false
	loadBridge()
	same(state(), "failed")
	send("{ kind = 'quit' }") fire("OnFETick")
	same(game.hasQuit, true)
	same(state(), "quitting")
end)

testCase("existing character", function()
	client()
	startJoin()
	game.isClient = true
	loadBridge()
	menuTick()
	fire("OnPreMapLoad")
	same(state(), "loading")
	fire("OnGameStart")
	has(result(), '"status": "passed"')
end)

testCase("refused", function()
	client()
	startJoin()
	fire("OnConnectFailed", nil)
	menuTick()
	same(result(), nil)
	fire("OnConnectFailed", "Wrong server password given")
	menuTick(1000)
	has(result(), '"status": "failed", "value": null, "message": "Wrong server password given"')
	same(state(), "failed")
	send("{ kind = 'screenshot', name = 'a_1' }") menuTick()
	same(game.screenshot, "a_1.png")
end)

testCase("join time-out", function()
	client()
	startJoin()
	menuTick(60000)
	has(result(), '"status": "timeout"')
	same(state(), "failed")
	same(game.isDisconnected, true)
end)

testCase("wrong address in the game", function()
	client()
	startJoin()
	game.isClient, game.address = true, { "192.0.2.1", "16261" }
	loadBridge()
	has(game.log[#game.log], "off: address")
end)

realPrint(passed .. " tests passed")
