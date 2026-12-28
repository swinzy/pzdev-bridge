-- A bug of the game (42.23.0): a fire between a player and a sneaking player breaks the drawing of the world.
-- The exceptions come from the game's drawing code, so Lua does not see them, and the two steps have exceptions = "fail".
-- As long as the game has the bug, "nothing between them" passes and "fire between them" fails with hundreds of them.
local X, Y = 10690.5, 9366.5 -- open ground near Muldraugh
local DISTANCE = 8

local function moveTo(x, y)
	local player = getPlayer()
	player:setX(x) player:setY(y) player:setZ(0)
	player:setLastX(x) player:setLastY(y) player:setLastZ(0)
end

local function findOther()
	local players = getOnlinePlayers()
	for i = 0, players:size() - 1 do
		if players:get(i) ~= getPlayer() then return players:get(i) end
	end
end

-- Looks away from the other player until they have faded, then at them for three seconds.
local function look(t)
	local me, other = getPlayer(), findOther()
	if not other or not other:isSneaking() then return false end
	local now = getTimestampMs()
	t.data.start = t.data.start or now
	local isTowards = now - t.data.start > 4000
	me:faceLocation(isTowards and other:getX() or 2 * me:getX() - other:getX(), other:getY())
	if not isTowards then t.data.alpha = other:getAlpha(0) end
	return now - t.data.start > 7000
end

local function report(t)
	local me, other = getPlayer(), findOther()
	t.near(me:getX(), X, 1, "client1 did not stay in its place")
	t.near(other:getX(), X + DISTANCE, 1, "client2 did not stay in its place")
	return { alphaWhenAway = t.data.alpha, alphaNow = other:getAlpha(0) }
end

return {
	clients = 2,
	steps = {
		{ on = "client1", name = "client1 in place", run = function() moveTo(X, Y) end,
			wait = function() return getPlayer():getCurrentSquare() end },
		{ on = "client2", name = "client2 in place", run = function() moveTo(X + DISTANCE, Y) end,
			wait = function() return getPlayer():getCurrentSquare() end },
		{ on = "server", name = "server sees both there", timeout = 20,
			wait = function()
				local players = getOnlinePlayers()
				for i = 0, players:size() - 1 do
					if math.abs(players:get(i):getX() - X) > DISTANCE + 1 then return false end
				end
				return players:size() == 2 and getCell():getGridSquare(X + DISTANCE / 2, Y, 0)
			end },
		{ on = "client2", name = "client2 sneaks", run = function() getPlayer():setSneaking(true) end,
			wait = function() return getPlayer():isSneaking() end },
		{ on = "client1", name = "nothing between them", timeout = 40, exceptions = "fail", wait = look, check = report },
		{ on = "server", name = "light a fire",
			run = function()
				IsoFireManager.StartFire(getCell(), getCell():getGridSquare(X + DISTANCE / 2, Y, 0), true, 100, 2500)
			end },
		{ on = "client1", name = "client1 sees the fire", timeout = 10,
			wait = function()
				local objects = getCell():getGridSquare(X + DISTANCE / 2, Y, 0):getObjects()
				for i = 0, objects:size() - 1 do
					if instanceof(objects:get(i), "IsoFire") then return true end
				end
			end },
		{ on = "client1", name = "fire between them", timeout = 40, exceptions = "fail", wait = look, check = report },
	},
}
