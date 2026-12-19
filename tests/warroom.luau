--!nocheck
-- War room rules: room membership, doors, moderator, kicks, knocks and layout.
-- Run with: luau tests/warroom.luau   (from the repo root)
local Rooms = require("../src/shared/WarRoom/Rooms")
local Layout = require("../src/shared/WarRoom/Layout")
local Map = require("../src/shared/Core/Map")

local passed, failed = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL  " .. name .. "\n      " .. tostring(err))
	end
end
local function eq(a, b, msg)
	if a ~= b then
		error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2)
	end
end

local A, B, C, D = 1, 2, 3, 4
local function fresh()
	return Rooms.new({ "R1", "R2" })
end

-- Membership and moderator -------------------------------------------------------------
test("first in is moderator", function()
	local s = fresh()
	local o = Rooms.observe(s, A, "R1", 0, true)
	eq(o.changed[1], "R1")
	eq(s.rooms.R1.moderator, A)
	Rooms.observe(s, B, "R1", 1, true)
	eq(s.rooms.R1.moderator, A)
	eq(#s.rooms.R1.occupants, 2)
	eq(Rooms.spaceOf(s, B), "R1")
	eq(Rooms.spaceOf(s, C), Rooms.HALL)
end)

test("moderator passes to whoever has been inside longest", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 1, true)
	Rooms.observe(s, C, "R1", 2, true)
	Rooms.observe(s, A, nil, 3, true)
	eq(s.rooms.R1.moderator, B)
end)

test("role resets and door opens when the room empties", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	assert(Rooms.setDoor(s, A, "R1", false, 1))
	Rooms.observe(s, A, nil, 2, true)
	eq(s.rooms.R1.moderator, nil)
	eq(s.rooms.R1.doorOpen, true)
	Rooms.observe(s, B, "R1", 3, true)
	eq(s.rooms.R1.moderator, B)
end)

test("spectators can't enter", function()
	local s = fresh()
	local o = Rooms.observe(s, A, "R1", 0, false)
	eq(o.refused, "R1")
	eq(o.reason, "spectator")
	eq(#s.rooms.R1.occupants, 0)
end)

test("walking from one room straight into another", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	local o = Rooms.observe(s, A, "R2", 1, true)
	eq(#o.changed, 2)
	eq(s.rooms.R1.moderator, nil)
	eq(s.rooms.R2.moderator, A)
end)

test("re-observing the same room changes nothing", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	local o = Rooms.observe(s, A, "R1", 1, true)
	eq(#o.changed, 0)
end)

-- Door ----------------------------------------------------------------------------------
test("closed door refuses newcomers", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	assert(Rooms.setDoor(s, A, "R1", false, 1))
	local o = Rooms.observe(s, B, "R1", 2, true)
	eq(o.refused, "R1")
	eq(o.reason, "closed")
	eq(Rooms.spaceOf(s, B), Rooms.HALL)
end)

test("only someone inside can pull the lever", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	local ok = Rooms.setDoor(s, B, "R1", false, 1)
	eq(ok, false)
	eq(s.rooms.R1.doorOpen, true)
end)

test("lever is rate-limited", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	assert(Rooms.setDoor(s, A, "R1", false, 1))
	local ok, why = Rooms.setDoor(s, A, "R1", true, 1.1)
	eq(ok, false)
	eq(why, "too fast")
	assert(Rooms.setDoor(s, A, "R1", true, 2))
end)

test("people inside stay when the door closes", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 0.5, true)
	assert(Rooms.setDoor(s, B, "R1", false, 1))
	eq(#Rooms.observe(s, A, "R1", 2, true).changed, 0)
	eq(#s.rooms.R1.occupants, 2)
end)

-- Kicks ---------------------------------------------------------------------------------
test("by default a kicked player can walk back in if the door is open", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 1, true)
	assert(Rooms.kick(s, A, "R1", B, 2))
	eq(Rooms.spaceOf(s, B), Rooms.HALL)
	eq(Rooms.observe(s, B, "R1", 3, true).refused, nil)
	eq(Rooms.spaceOf(s, B), "R1")
end)

test("a kicked player can't walk back through a shut door", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 1, true)
	assert(Rooms.setDoor(s, A, "R1", false, 1.5))
	assert(Rooms.kick(s, A, "R1", B, 2))
	eq(Rooms.observe(s, B, "R1", 3, true).reason, "closed")
end)

test("invites: from inside only, rate-limited, and they let the moderator admit", function()
	local s = fresh()
	eq(select(2, Rooms.invite(s, A, "R1", C, 0)), "not inside")
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 0, true)
	eq(select(2, Rooms.invite(s, A, "R1", B, 1)), "already inside")
	assert(Rooms.invite(s, B, "R1", C, 1)) -- anyone inside may invite
	eq(select(2, Rooms.invite(s, B, "R1", C, 2)), "too fast")
	assert(Rooms.invited(s, C, "R1", 50))
	eq(Rooms.invited(s, C, "R1", 200), false)
	assert(Rooms.setDoor(s, A, "R1", false, 3))
	assert(Rooms.admit(s, A, "R1", C, 10)) -- no knock needed
	eq(Rooms.observe(s, C, "R1", 11, true).refused, nil)
	eq(Rooms.invited(s, C, "R1", 12), false)
end)

test("accepting an invite gives a pass past a shut door, once, while someone is inside", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	assert(Rooms.setDoor(s, A, "R1", false, 1))
	eq(select(2, Rooms.acceptInvite(s, C, "R1", 2)), "not invited")
	assert(Rooms.invite(s, A, "R1", C, 2))
	assert(Rooms.acceptInvite(s, C, "R1", 3))
	eq(Rooms.observe(s, C, "R1", 4, true).refused, nil)
	eq(Rooms.spaceOf(s, C), "R1")
	eq(select(2, Rooms.acceptInvite(s, C, "R1", 5)), "not invited")
	-- the room empties before D answers
	assert(Rooms.invite(s, A, "R1", D, 6))
	Rooms.observe(s, A, nil, 7, true)
	Rooms.observe(s, C, nil, 7, true)
	eq(select(2, Rooms.acceptInvite(s, D, "R1", 8)), "empty")
end)

test("with blockSeconds set, a kicked player is blocked even with the door open", function()
	local s = Rooms.new({ "R1", "R2" }, { blockSeconds = 30 })
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 1, true)
	assert(Rooms.kick(s, A, "R1", B, 2))
	eq(Rooms.spaceOf(s, B), Rooms.HALL)
	eq(s.rooms.R1.doorOpen, true)
	local o = Rooms.observe(s, B, "R1", 10, true)
	eq(o.reason, "blocked")
	eq(math.floor(Rooms.blockedFor(s, B, "R1", 10)), 22)
	o = Rooms.observe(s, B, "R1", 32.5, true)
	eq(o.refused, nil)
	eq(Rooms.spaceOf(s, B), "R1")
end)

test("the block is per room", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 1, true)
	assert(Rooms.kick(s, A, "R1", B, 2))
	Rooms.observe(s, B, "R2", 3, true)
	eq(Rooms.spaceOf(s, B), "R2")
end)

test("only the moderator kicks, and not themselves", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 1, true)
	eq((Rooms.kick(s, B, "R1", A, 2)), false)
	eq((Rooms.kick(s, A, "R1", A, 2)), false)
	eq((Rooms.kick(s, A, "R1", C, 2)), false) -- C isn't inside
end)

test("kicks are limited to one per second", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 0, true)
	Rooms.observe(s, C, "R1", 0, true)
	assert(Rooms.kick(s, A, "R1", B, 5))
	local ok, why = Rooms.kick(s, A, "R1", C, 5.5)
	eq(ok, false)
	eq(why, "too fast")
	assert(Rooms.kick(s, A, "R1", C, 6.1))
end)

test("a moderator outside the room can't kick", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 1, true)
	Rooms.observe(s, A, nil, 2, true) -- B is moderator now
	eq((Rooms.kick(s, A, "R1", B, 3)), false)
	assert(Rooms.kick(s, B, "R1", B + 100, 3) == false)
end)

-- Knocks and admits ------------------------------------------------------------------------
test("knock pings everyone inside, rate-limited", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 0, true)
	local ok, who = Rooms.knock(s, C, "R1", 1)
	assert(ok)
	eq(#who, 2)
	eq((Rooms.knock(s, C, "R1", 2)), false)
	eq(Rooms.knockers(s, "R1", 2)[1], C)
end)

test("knocking on an empty room does nothing", function()
	local s = fresh()
	eq((Rooms.knock(s, C, "R1", 1)), false)
end)

test("moderator admits a knocker past a closed door", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	assert(Rooms.setDoor(s, A, "R1", false, 1))
	assert(Rooms.knock(s, C, "R1", 2))
	assert(Rooms.admit(s, A, "R1", C, 3))
	local o = Rooms.observe(s, C, "R1", 4, true)
	eq(o.refused, nil)
	eq(Rooms.spaceOf(s, C), "R1")
	-- the pass is used up: if C leaves, the closed door keeps them out again
	Rooms.observe(s, C, nil, 5, true)
	eq(Rooms.observe(s, C, "R1", 6, true).reason, "closed")
end)

test("moderator can let a kicked player back in early", function()
	local s = Rooms.new({ "R1", "R2" }, { blockSeconds = 30 })
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 0, true)
	assert(Rooms.kick(s, A, "R1", B, 1))
	assert(Rooms.admit(s, A, "R1", B, 2))
	eq(Rooms.observe(s, B, "R1", 3, true).refused, nil)
end)

test("can't admit someone who didn't knock", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	eq((Rooms.admit(s, A, "R1", D, 1)), false)
end)

test("old knocks lapse", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	assert(Rooms.knock(s, C, "R1", 1))
	eq(#Rooms.knockers(s, "R1", 40), 0)
	eq((Rooms.admit(s, A, "R1", C, 40)), false)
end)

test("leaving the game leaves the room and passes the role", function()
	local s = fresh()
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 1, true)
	local changed = Rooms.remove(s, A)
	eq(changed[1], "R1")
	eq(s.rooms.R1.moderator, B)
end)

test("rejoining doesn't clear a kick block", function()
	local s = Rooms.new({ "R1", "R2" }, { blockSeconds = 30 })
	Rooms.observe(s, A, "R1", 0, true)
	Rooms.observe(s, B, "R1", 0, true)
	assert(Rooms.kick(s, A, "R1", B, 1))
	Rooms.remove(s, B)
	eq(Rooms.observe(s, B, "R1", 5, true).reason, "blocked")
end)

local OX, OZ = Layout.ORIGIN.x, Layout.ORIGIN.z

-- Layout --------------------------------------------------------------------------------
test("each room's inside point is in that room and its outside point is in the hall", function()
	for _, r in Layout.rooms do
		local inside = Layout.roomAt(r.inside.x, Layout.FLOOR_Y + 3, r.inside.z)
		assert(inside and inside.id == r.id, r.id .. " inside")
		eq(Layout.roomAt(r.outside.x, Layout.FLOOR_Y + 3, r.outside.z), nil, r.id .. " outside")
		eq(Layout.roomAt(r.door.x, Layout.FLOOR_Y + 3, r.door.z), nil, r.id .. " doorway is not inside")
		assert(math.abs(r.outside.x - OX) < Layout.HALL_HALF.x and math.abs(r.outside.z - OZ) < Layout.HALL_HALF.z, r.id .. " outside is in the hall")
		local lever = Layout.roomAt(r.lever.x, Layout.FLOOR_Y + 3, r.lever.z)
		assert(lever and lever.id == r.id, r.id .. " lever inside")
		eq(Layout.roomAt(r.knock.x, Layout.FLOOR_Y + 3, r.knock.z), nil, r.id .. " knock outside")
	end
end)

test("rooms don't overlap the hall or each other", function()
	for _, r in Layout.rooms do
		local inHallX = r.maxX <= OX + Layout.HALL_HALF.x + Layout.WALL and r.minX >= OX - Layout.HALL_HALF.x - Layout.WALL
		local inHallZ = r.maxZ <= OZ + Layout.HALL_HALF.z + Layout.WALL and r.minZ >= OZ - Layout.HALL_HALF.z - Layout.WALL
		assert(not (inHallX and inHallZ), r.id .. " is outside the hall")
		for _, q in Layout.rooms do
			if q ~= r then
				local overlap = r.minX < q.maxX and q.minX < r.maxX and r.minZ < q.maxZ and q.minZ < r.maxZ
				assert(not overlap, r.id .. " overlaps " .. q.id)
			end
		end
	end
end)

test("every room is within 5 seconds' walk of the table", function()
	for _, r in Layout.rooms do
		assert(Layout.walkSecondsToTable(r) <= 5, r.id .. " " .. Layout.walkSecondsToTable(r))
	end
end)

test("the hall is far enough from the board that the board camera never sees it", function()
	-- BoardView draws the board within about 150 studs of the origin; the camera zooms out to 400
	local reach = math.max(Layout.HALL_HALF.x, Layout.HALL_HALF.z) + Layout.ROOM_DEPTH + 2 * Layout.WALL
	assert(math.sqrt(OX * OX + OZ * OZ) - reach > 900, "hall too close to the board")
end)

test("the miniature fits on the table", function()
	local board = 300 * Layout.MINIATURE_SCALE
	assert(board <= 2 * Layout.TABLE_HALF.z, "miniature " .. board .. " studs")
	assert(Layout.TABLE_HALF.x <= 20, "a conference table, not a map-sized one")
end)

test("at-table zone", function()
	assert(Layout.atTable(OX + Layout.TABLE_HALF.x + 4, Layout.FLOOR_Y + 3, OZ))
	assert(not Layout.atTable(OX + Layout.TABLE_HALF.x + 20, Layout.FLOOR_Y + 3, OZ))
	assert(not Layout.atTable(0, Layout.FLOOR_Y + 3, 0))
	eq(Layout.roomAt(OX, Layout.FLOOR_Y + 3, OZ), nil)
	for _, c in Layout.tableConsoles() do
		assert(Layout.atTable(c.x, Layout.FLOOR_Y + 3, c.z))
	end
end)

test("spawn is in the hall, off the table, outside every room", function()
	local x, z = Layout.SPAWN.x, Layout.SPAWN.z
	assert(math.abs(x - OX) < Layout.HALL_HALF.x and math.abs(z - OZ) < Layout.HALL_HALF.z)
	assert(not Layout.atTable(x, Layout.FLOOR_Y + 3, z))
	eq(Layout.roomAt(x, Layout.FLOOR_Y + 3, z), nil)
end)


print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("war room tests failed")
end
