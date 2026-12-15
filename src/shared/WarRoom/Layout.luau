--!strict
-- Where everything in the war room is, in studs. Pure data and geometry tests, so the server
-- builder, the server's room checks and the tests all agree. No requires and no Roblox types
-- (functions take plain x, y, z numbers), so it also runs in the luau CLI.
--
-- The board is drawn by the client at the world origin (BoardView), about 300 studs across with
-- its top near y = 1.5. The hall is built around it: the board lies on a big map table, the hall
-- floor is a table-height below, and four sealed meeting rooms open off the middle of each wall.
--
--            north (-z)
--          +---[R1]---+
--          |  +----+  |
--   west [R4] | map| [R2] east (+x)
--          |  +----+  |
--          +---[R3]---+
--            south (+z)

local Layout = {}

Layout.FLOOR_Y = -3.5 -- top of the hall floor
Layout.TABLE_TOP_Y = -0.5 -- the board's sea tiles sit on this
Layout.TABLE_HALF = { x = 156, z = 153 } -- the table's top, a little larger than the board
Layout.TABLE_REACH = 9 -- how far from the table edge a player counts as "at the table"
Layout.HALL_HALF = { x = 196, z = 193 } -- inside faces of the hall walls
Layout.HALL_HEIGHT = 34
Layout.WALL = 2 -- wall thickness

Layout.ROOM_DEPTH = 28 -- from the hall wall outwards
Layout.ROOM_WIDTH = 28 -- along the hall wall
Layout.ROOM_HEIGHT = 12
Layout.DOOR_WIDTH = 7
Layout.DOOR_HEIGHT = 10

Layout.SPAWN = { x = -172, z = 168 } -- a corner of the hall, off the table

export type Room = {
	id: string, -- "R1".."R4"
	name: string, -- shown on signs and in the UI
	side: "north" | "east" | "south" | "west",
	-- the room's inside, as an axis-aligned box on the floor
	minX: number,
	maxX: number,
	minZ: number,
	maxZ: number,
	-- door: centre of the doorway in the hall wall, and the unit vector pointing out of the room
	door: { x: number, z: number },
	out: { x: number, z: number },
	-- where a player is put when sent out, or let in
	outside: { x: number, z: number },
	inside: { x: number, z: number },
	-- the lever, inside on the wall beside the door; the knock button, outside beside the door
	lever: { x: number, z: number },
	knock: { x: number, z: number },
}

local function room(id: string, name: string, side: "north" | "east" | "south" | "west"): Room
	local hx, hz, d, w = Layout.HALL_HALF.x, Layout.HALL_HALF.z, Layout.ROOM_DEPTH, Layout.ROOM_WIDTH
	local wall = Layout.WALL
	-- n: unit vector from the hall into the room; t: along the wall
	local nx, nz, tx, tz, edge
	if side == "north" then
		nx, nz, tx, tz, edge = 0, -1, 1, 0, hz
	elseif side == "south" then
		nx, nz, tx, tz, edge = 0, 1, -1, 0, hz
	elseif side == "east" then
		nx, nz, tx, tz, edge = 1, 0, 0, 1, hx
	else
		nx, nz, tx, tz, edge = -1, 0, 0, -1, hx
	end
	-- doorway centre is in the middle of the hall wall
	local doorX, doorZ = nx * (edge + wall / 2), nz * (edge + wall / 2)
	-- room inside runs from the outer face of the hall wall, d studs further out
	local nearX, nearZ = nx * (edge + wall), nz * (edge + wall)
	local farX, farZ = nx * (edge + wall + d), nz * (edge + wall + d)
	local minX = math.min(nearX, farX) + (if nx == 0 then -w / 2 else 0)
	local maxX = math.max(nearX, farX) + (if nx == 0 then w / 2 else 0)
	local minZ = math.min(nearZ, farZ) + (if nz == 0 then -w / 2 else 0)
	local maxZ = math.max(nearZ, farZ) + (if nz == 0 then w / 2 else 0)
	local beside = Layout.DOOR_WIDTH / 2 + 2.5
	return {
		id = id,
		name = name,
		side = side,
		minX = minX,
		maxX = maxX,
		minZ = minZ,
		maxZ = maxZ,
		door = { x = doorX, z = doorZ },
		-- "out" points from the room back into the hall
		out = { x = -nx, z = -nz },
		outside = { x = doorX - nx * 7, z = doorZ - nz * 7 },
		inside = { x = doorX + nx * 7, z = doorZ + nz * 7 },
		lever = { x = nearX + nx * 0.6 + tx * beside, z = nearZ + nz * 0.6 + tz * beside },
		knock = { x = doorX - nx * (wall / 2 + 0.6) - tx * beside, z = doorZ - nz * (wall / 2 + 0.6) - tz * beside },
	}
end

Layout.rooms = {
	room("R1", "Room 1", "north"),
	room("R2", "Room 2", "east"),
	room("R3", "Room 3", "south"),
	room("R4", "Room 4", "west"),
} :: { Room }

Layout.roomById = {} :: { [string]: Room }
for _, r in Layout.rooms do
	Layout.roomById[r.id] = r
end

-- The room a point is inside, if any. y is ignored apart from a generous height band, so a
-- jumping player stays in their room.
function Layout.roomAt(x: number, y: number, z: number): Room?
	if y < Layout.FLOOR_Y - 4 or y > Layout.FLOOR_Y + Layout.ROOM_HEIGHT + 4 then
		return nil
	end
	for _, r in Layout.rooms do
		if x >= r.minX and x <= r.maxX and z >= r.minZ and z <= r.maxZ then
			return r
		end
	end
	return nil
end

-- True when a point is close enough to the table to work its order screen.
function Layout.atTable(x: number, y: number, z: number): boolean
	if y > Layout.FLOOR_Y + 12 then
		return false
	end
	local reach = Layout.TABLE_REACH
	local hx, hz = Layout.TABLE_HALF.x, Layout.TABLE_HALF.z
	return math.abs(x) <= hx + reach and math.abs(z) <= hz + reach
end

-- Points along the table rim, facing outwards, for the "open orders" prompts.
function Layout.tableConsoles(spacing: number): { { x: number, z: number } }
	local out = {}
	local hx, hz = Layout.TABLE_HALF.x, Layout.TABLE_HALF.z
	local nx = math.max(1, math.floor(2 * hx / spacing))
	local nz = math.max(1, math.floor(2 * hz / spacing))
	for i = 0, nx do
		local x = -hx + 2 * hx * i / nx
		table.insert(out, { x = x, z = -hz })
		table.insert(out, { x = x, z = hz })
	end
	for i = 1, nz - 1 do
		local z = -hz + 2 * hz * i / nz
		table.insert(out, { x = -hx, z = z })
		table.insert(out, { x = hx, z = z })
	end
	return out
end

-- Seconds to walk from a room's door to the nearest table edge at the default walk speed.
function Layout.walkSecondsToTable(r: Room, walkSpeed: number?): number
	local dx = math.max(0, math.abs(r.door.x) - Layout.TABLE_HALF.x)
	local dz = math.max(0, math.abs(r.door.z) - Layout.TABLE_HALF.z)
	return math.sqrt(dx * dx + dz * dz) / (walkSpeed or 16)
end

return Layout
