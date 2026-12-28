-- Goes from the main menu into the game, screen by screen.
local join = {}

local SCREEN_PAUSE = 150 -- milliseconds before a new screen is used

local function isShown(screen)
	return screen and screen:isReallyVisible()
end

function join.connect(server, command)
	local host, port = server:match("^(.*):([0-9]+)$")
	local popup, main = ServerConnectPopup.instance, MainScreen.instance
	local previous = isShown(popup) and popup or main.bottomPanel
	ConnectToServer.instance:connect(previous, "", command.username, command.password, host, "", port,
		command.server_password or "", false, true, 1)
end

-- Each returns true when it shows; then its action leads to the next one.
local function currentScreen()
	local main = MainScreen.instance
	if not main or main.inGame then return nil end
	if isShown(MapSpawnSelect.instance) then return "spawn", MapSpawnSelect.instance end
	if isShown(main.charCreationProfession) then return "profession", main.charCreationProfession end
	if isShown(main.charCreationMain) then return "character", main.charCreationMain end
end

local shown, since

-- Call it on every menu tick. Returns "creating" while a screen shows, "loading" after the last one.
function join.continue()
	local name, screen = currentScreen()
	if not name then return nil end
	local now = getTimestampMs()
	if name ~= shown then
		shown, since = name, now
	elseif since and now - since >= SCREEN_PAUSE then
		since = nil -- use each screen once
		if name == "spawn" then
			screen.listbox.selected = 1
			screen:clickNext()
		else
			screen:onOptionMouseDown({ internal = "NEXT" }, 0, 0)
			if name == "character" then return "loading" end
		end
	end
	return "creating"
end

return join
