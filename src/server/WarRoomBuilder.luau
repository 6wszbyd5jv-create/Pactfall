--!strict
-- Builds the war room out of parts at server start, from WarRoom/Layout: the hall, the big map
-- table the client draws the board on, four sealed meeting rooms with doors, levers, knock
-- buttons, flag signs and clocks. Everything is plain parts so it can later be swapped for a
-- hand-built model that keeps the same names and attributes.
--
-- Names and attributes other scripts rely on:
--   Workspace.WarRoom.Rooms.<R1..R4>           Model, attributes set by WarRoom.server
--     .Door                                    Part that slides open
--     .Lever (ProximityPrompt "LeverPrompt")   inside the room
--     .KnockButton (ProximityPrompt "KnockPrompt") outside the room
--     .FlagSign.SurfaceGui.Flags               Frame the server fills with flags
--     .SessionLamp                             lit while the door is shut
--   any TextLabel with attribute Clock = true  the client writes the round timer into it
--   any ProximityPrompt with attribute MapTable = true opens the order screen (client)
--   any BasePart with attribute HideOnBoard = true is hidden while the board camera is in use

local Layout = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("WarRoom"):WaitForChild("Layout"))

local Builder = {}

local FLOOR = Layout.FLOOR_Y

local WALL_COLOR = Color3.fromRGB(58, 60, 66)
local TRIM_COLOR = Color3.fromRGB(34, 35, 40)
local WOOD = Color3.fromRGB(86, 58, 38)
local CARPET = Color3.fromRGB(92, 28, 32)
local ROOM_WALL = Color3.fromRGB(70, 64, 58)

local function part(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- A box between two corners (x0..x1, y0..y1, z0..z1).
local function box(parent: Instance, name: string, x0: number, y0: number, z0: number, x1: number, y1: number, z1: number, color: Color3, material: Enum.Material?): Part
	local size = Vector3.new(math.abs(x1 - x0), math.abs(y1 - y0), math.abs(z1 - z0))
	return part(parent, name, size, CFrame.new((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2), color, material)
end

local function hideOnBoard(p: BasePart)
	p:SetAttribute("HideOnBoard", true)
	p.CastShadow = false
end

-- A SurfaceGui with a single centred label, for clocks and signs.
local function sign(p: BasePart, face: Enum.NormalId, text: string, color: Color3, isClock: boolean?): TextLabel
	local g = Instance.new("SurfaceGui")
	g.Face = face
	g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	g.PixelsPerStud = 40
	g.LightInfluence = 0
	g.Parent = p
	local l = Instance.new("TextLabel")
	l.Size = UDim2.fromScale(1, 1)
	l.BackgroundTransparency = 1
	l.Font = if isClock then Enum.Font.RobotoMono else Enum.Font.GothamBlack
	l.TextScaled = true
	l.TextColor3 = color
	l.Text = text
	if isClock then
		l:SetAttribute("Clock", true)
	end
	l.Parent = g
	return l
end

-- Face of a part that points along (dx, dz), for parts built axis-aligned.
local function faceToward(dx: number, dz: number): Enum.NormalId
	if dx > 0.5 then
		return Enum.NormalId.Right
	elseif dx < -0.5 then
		return Enum.NormalId.Left
	elseif dz > 0.5 then
		return Enum.NormalId.Back
	end
	return Enum.NormalId.Front
end

local function buildHall(root: Instance)
	local hall = Instance.new("Folder")
	hall.Name = "Hall"
	hall.Parent = root
	local hx, hz, h, w = Layout.HALL_HALF.x, Layout.HALL_HALF.z, Layout.HALL_HEIGHT, Layout.WALL
	local top = FLOOR + h
	local half = Layout.DOOR_WIDTH / 2
	local dh = Layout.DOOR_HEIGHT

	-- floor: dark stone in the hall, a lighter ring around the table
	box(hall, "Floor", -hx - w, FLOOR - 1, -hz - w, hx + w, FLOOR, hz + w, Color3.fromRGB(40, 42, 48), Enum.Material.Slate)
	box(hall, "TableRing", -Layout.TABLE_HALF.x - 14, FLOOR, -Layout.TABLE_HALF.z - 14, Layout.TABLE_HALF.x + 14, FLOOR + 0.05,
		Layout.TABLE_HALF.z + 14, Color3.fromRGB(70, 66, 58), Enum.Material.Marble)

	-- each wall in three pieces around its doorway (all four rooms sit mid-wall)
	local function wall(name: string, alongX: boolean, at: number)
		local len = if alongX then hx + w else hz + w
		local function seg(a0: number, a1: number, y0: number, y1: number, suffix: string)
			if alongX then
				box(hall, name .. suffix, a0, y0, at - w / 2, a1, y1, at + w / 2, WALL_COLOR, Enum.Material.Concrete)
			else
				box(hall, name .. suffix, at - w / 2, y0, a0, at + w / 2, y1, a1, WALL_COLOR, Enum.Material.Concrete)
			end
		end
		seg(-len, -half, FLOOR, top, "A")
		seg(half, len, FLOOR, top, "B")
		seg(-half, half, FLOOR + dh, top, "Lintel")
		-- a dark skirting band, broken at the doorway
		for _, span in { { -len, -half }, { half, len } } do
			if alongX then
				box(hall, name .. "Skirt", span[1], FLOOR, at - w / 2 - 0.2, span[2], FLOOR + 1.2, at + w / 2 + 0.2, TRIM_COLOR)
			else
				box(hall, name .. "Skirt", at - w / 2 - 0.2, FLOOR, span[1], at + w / 2 + 0.2, FLOOR + 1.2, span[2], TRIM_COLOR)
			end
		end
	end
	wall("NorthWall", true, -hz - w / 2)
	wall("SouthWall", true, hz + w / 2)
	wall("WestWall", false, -hx - w / 2)
	wall("EastWall", false, hx + w / 2)

	-- ceiling, hidden while the board camera looks down through it
	local ceiling = box(hall, "Ceiling", -hx - w, top, -hz - w, hx + w, top + 1.5, hz + w, Color3.fromRGB(26, 27, 31), Enum.Material.Concrete)
	hideOnBoard(ceiling)

	-- the big lamp frame over the table edge, a nod to the films' ring light
	local lampY = FLOOR + 24
	local lx, lz = Layout.TABLE_HALF.x - 6, Layout.TABLE_HALF.z - 6
	local lamps = Instance.new("Folder")
	lamps.Name = "LampFrame"
	lamps.Parent = hall
	local function lampBar(x0: number, z0: number, x1: number, z1: number)
		local b = box(lamps, "Lamp", x0 - 1, lampY, z0 - 1, x1 + 1, lampY + 1, z1 + 1, Color3.fromRGB(255, 236, 190), Enum.Material.Neon)
		b.CanCollide = false
		hideOnBoard(b)
		local len = math.max(math.abs(x1 - x0), math.abs(z1 - z0))
		for i = 0, math.floor(len / 60) do
			local t = if len > 0 then i * 60 / len else 0
			local a = Instance.new("Attachment")
			a.Position = b.CFrame:PointToObjectSpace(Vector3.new(x0 + (x1 - x0) * t, lampY - 0.5, z0 + (z1 - z0) * t))
			a.Parent = b
			local light = Instance.new("SpotLight")
			light.Face = Enum.NormalId.Bottom
			light.Angle = 120
			light.Range = 40
			light.Brightness = 2.5
			light.Color = Color3.fromRGB(255, 232, 190)
			light.Parent = a
		end
	end
	lampBar(-lx, -lz, lx, -lz)
	lampBar(-lx, lz, lx, lz)
	lampBar(-lx, -lz, -lx, lz)
	lampBar(lx, -lz, lx, lz)
	-- wall sconces so the walkway isn't dark
	for _, r in Layout.rooms do
		for _, side in { -1, 1 } do
			local tx, tz = -r.out.z, r.out.x -- along the wall
			local px = r.door.x + r.out.x * (w / 2 + 0.6) + tx * side * 40
			local pz = r.door.z + r.out.z * (w / 2 + 0.6) + tz * side * 40
			local s = part(hall, "Sconce", Vector3.new(1.5, 2.5, 1.5), CFrame.new(px, FLOOR + 14, pz), Color3.fromRGB(255, 214, 150), Enum.Material.Neon)
			s.CanCollide = false
			local light = Instance.new("PointLight")
			light.Range = 36
			light.Brightness = 1.4
			light.Color = Color3.fromRGB(255, 220, 170)
			light.Parent = s
		end
	end
end

local function buildTable(root: Instance)
	local t = Instance.new("Folder")
	t.Name = "MapTable"
	t.Parent = root
	local hx, hz = Layout.TABLE_HALF.x, Layout.TABLE_HALF.z
	local topY = Layout.TABLE_TOP_Y
	-- the plinth, set in a little at the bottom so it reads as a table
	box(t, "Top", -hx, topY - 1, -hz, hx, topY, hz, Color3.fromRGB(30, 46, 66), Enum.Material.SmoothPlastic)
	box(t, "Body", -hx + 2, FLOOR, -hz + 2, hx - 2, topY - 1, hz - 2, WOOD, Enum.Material.Wood)
	-- a raised wooden rim with a brass edge
	local rim, rimTop = 3, topY + 1.1
	box(t, "RimN", -hx - rim, topY - 1, -hz - rim, hx + rim, rimTop, -hz, WOOD, Enum.Material.Wood)
	box(t, "RimS", -hx - rim, topY - 1, hz, hx + rim, rimTop, hz + rim, WOOD, Enum.Material.Wood)
	box(t, "RimW", -hx - rim, topY - 1, -hz, -hx, rimTop, hz, WOOD, Enum.Material.Wood)
	box(t, "RimE", hx, topY - 1, -hz, hx + rim, rimTop, hz, WOOD, Enum.Material.Wood)
	for _, name in { "RimN", "RimS", "RimW", "RimE" } do
		local r = t:FindFirstChild(name) :: BasePart
		local edge = r:Clone()
		edge.Name = name .. "Brass"
		edge.Size = Vector3.new(r.Size.X, 0.2, r.Size.Z)
		edge.CFrame = r.CFrame + Vector3.new(0, r.Size.Y / 2 + 0.1, 0)
		edge.Color = Color3.fromRGB(176, 140, 70)
		edge.Material = Enum.Material.Metal
		edge.Parent = t
	end
	-- an invisible fence so nobody climbs onto the board
	local fence = box(t, "Fence", -hx - rim, rimTop, -hz - rim, hx + rim, rimTop + 10, hz + rim, Color3.new(), Enum.Material.SmoothPlastic)
	fence.Transparency = 1
	fence.CanQuery = false
	fence.CanTouch = false
	fence.CastShadow = false

	-- "Open orders" prompts all round the rim
	for i, c in Layout.tableConsoles(36) do
		local a = Instance.new("Attachment")
		a.Name = "Console" .. i
		local dx = if math.abs(c.x) >= hx then math.sign(c.x) else 0
		local dz = if math.abs(c.z) >= hz then math.sign(c.z) else 0
		local holder = t:FindFirstChild("RimN") :: BasePart
		a.Position = holder.CFrame:PointToObjectSpace(Vector3.new(c.x + dx * (rim + 0.5), rimTop, c.z + dz * (rim + 0.5)))
		a.Parent = holder
		local p = Instance.new("ProximityPrompt")
		p.Name = "OrdersPrompt"
		p.ActionText = "Open orders"
		p.ObjectText = "Map table"
		p.KeyboardKeyCode = Enum.KeyCode.E
		p.HoldDuration = 0
		p.MaxActivationDistance = 12
		p.RequiresLineOfSight = false
		p:SetAttribute("MapTable", true)
		p.Parent = a
	end
end

local function buildRoom(parent: Instance, r: Layout.Room): Model
	local m = Instance.new("Model")
	m.Name = r.id
	m:SetAttribute("RoomName", r.name)
	m.Parent = parent
	local w = Layout.WALL
	local top = FLOOR + Layout.ROOM_HEIGHT
	local ox, oz = r.out.x, r.out.z -- into the hall
	local tx, tz = -oz, ox -- along the hall wall

	-- floor carpet, three walls and a roof (the fourth wall is the hall wall with the doorway)
	box(m, "Carpet", r.minX, FLOOR - 0.95, r.minZ, r.maxX, FLOOR + 0.05, r.maxZ, CARPET, Enum.Material.Fabric)
	box(m, "Roof", r.minX - w, top, r.minZ - w, r.maxX + w, top + 1, r.maxZ + w, ROOM_WALL, Enum.Material.Concrete)
	-- back wall (far from the hall) and two side walls
	if ox ~= 0 then
		local backX = if ox > 0 then r.minX - w else r.maxX + w
		box(m, "BackWall", backX, FLOOR, r.minZ - w, if ox > 0 then r.minX else r.maxX, top, r.maxZ + w, ROOM_WALL, Enum.Material.Concrete)
		box(m, "SideWallA", r.minX, FLOOR, r.minZ - w, r.maxX, top, r.minZ, ROOM_WALL, Enum.Material.Concrete)
		box(m, "SideWallB", r.minX, FLOOR, r.maxZ, r.maxX, top, r.maxZ + w, ROOM_WALL, Enum.Material.Concrete)
	else
		local backZ = if oz > 0 then r.minZ - w else r.maxZ + w
		box(m, "BackWall", r.minX - w, FLOOR, backZ, r.maxX + w, top, if oz > 0 then r.minZ else r.maxZ, ROOM_WALL, Enum.Material.Concrete)
		box(m, "SideWallA", r.minX - w, FLOOR, r.minZ, r.minX, top, r.maxZ, ROOM_WALL, Enum.Material.Concrete)
		box(m, "SideWallB", r.maxX, FLOOR, r.minZ, r.maxX + w, top, r.maxZ, ROOM_WALL, Enum.Material.Concrete)
	end
	-- the door, in the doorway of the hall wall; slides along the wall to open
	local dw, dh = Layout.DOOR_WIDTH, Layout.DOOR_HEIGHT
	local doorSize = if tx ~= 0 then Vector3.new(dw, dh, w * 0.6) else Vector3.new(w * 0.6, dh, dw)
	local door = part(m, "Door", doorSize, CFrame.new(r.door.x, FLOOR + dh / 2, r.door.z), Color3.fromRGB(110, 76, 46), Enum.Material.Wood)
	door:SetAttribute("ClosedX", r.door.x)
	door:SetAttribute("ClosedZ", r.door.z)
	door:SetAttribute("OpenX", r.door.x + tx * (dw + 0.2))
	door:SetAttribute("OpenZ", r.door.z + tz * (dw + 0.2))
	door.CFrame = CFrame.new(r.door.x + tx * (dw + 0.2), FLOOR + dh / 2, r.door.z + tz * (dw + 0.2))
	door.CanCollide = false

	-- the sign over the door on the hall side: room name, then the flags of everyone inside
	local signFaceX, signFaceZ = r.door.x + ox * (w / 2 + 0.3), r.door.z + oz * (w / 2 + 0.3)
	local signSize = if tx ~= 0 then Vector3.new(18, 4.4, 0.4) else Vector3.new(0.4, 4.4, 18)
	local flagSign = part(m, "FlagSign", signSize, CFrame.new(signFaceX, FLOOR + dh + 3, signFaceZ), Color3.fromRGB(22, 22, 26))
	local g = Instance.new("SurfaceGui")
	g.Face = faceToward(ox, oz)
	g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	g.PixelsPerStud = 40
	g.LightInfluence = 0
	g.Parent = flagSign
	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.Size = UDim2.fromScale(1, 0.3)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBlack
	title.TextScaled = true
	title.TextColor3 = Color3.fromRGB(226, 184, 92)
	title.Text = string.upper(r.name)
	title.Parent = g
	local flags = Instance.new("Frame")
	flags.Name = "Flags"
	flags.Position = UDim2.fromScale(0, 0.34)
	flags.Size = UDim2.fromScale(1, 0.62)
	flags.BackgroundTransparency = 1
	flags.Parent = g
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Padding = UDim.new(0, 12)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = flags

	-- "in session" lamp beside the sign
	local lampPos = Vector3.new(signFaceX + tx * 11, FLOOR + dh + 3, signFaceZ + tz * 11)
	local lamp = part(m, "SessionLamp", if tx ~= 0 then Vector3.new(3.2, 2.2, 0.5) else Vector3.new(0.5, 2.2, 3.2),
		CFrame.new(lampPos), Color3.fromRGB(60, 20, 20), Enum.Material.SmoothPlastic)
	sign(lamp, faceToward(ox, oz), "IN SESSION", Color3.fromRGB(255, 220, 220))

	-- clock over the sign, facing the hall
	local clockSize = if tx ~= 0 then Vector3.new(8, 3, 0.4) else Vector3.new(0.4, 3, 8)
	local hallClock = part(m, "HallClock", clockSize, CFrame.new(signFaceX, FLOOR + dh + 8, signFaceZ), Color3.fromRGB(12, 12, 14))
	sign(hallClock, faceToward(ox, oz), "--:--", Color3.fromRGB(255, 120, 90), true)

	-- the lever, inside beside the door
	local leverBase = part(m, "LeverBase", Vector3.new(1.4, 2.4, 1.4), CFrame.new(r.lever.x, FLOOR + 4, r.lever.z), TRIM_COLOR, Enum.Material.Metal)
	leverBase.CanCollide = false
	local lever = part(m, "Lever", Vector3.new(0.4, 2.6, 0.4), CFrame.new(r.lever.x, FLOOR + 5.4, r.lever.z) * CFrame.Angles(0, 0, math.rad(25)),
		Color3.fromRGB(190, 40, 40), Enum.Material.Metal)
	lever.CanCollide = false
	local lp = Instance.new("ProximityPrompt")
	lp.Name = "LeverPrompt"
	lp.ActionText = "Close door"
	lp.ObjectText = "Door lever"
	lp.HoldDuration = 0
	lp.MaxActivationDistance = 9
	lp.RequiresLineOfSight = false
	lp.Parent = lever

	-- the knock button, outside beside the door
	local knock = part(m, "KnockButton", Vector3.new(1.2, 1.2, 1.2), CFrame.new(r.knock.x, FLOOR + 4.5, r.knock.z), Color3.fromRGB(226, 184, 92), Enum.Material.Metal)
	knock.CanCollide = false
	local kp = Instance.new("ProximityPrompt")
	kp.Name = "KnockPrompt"
	kp.ActionText = "Knock"
	kp.ObjectText = r.name
	kp.HoldDuration = 0
	kp.MaxActivationDistance = 9
	kp.RequiresLineOfSight = false
	kp.Parent = knock

	-- inside: a round table, a lamp and a clock on the back wall
	local cx, cz = (r.minX + r.maxX) / 2, (r.minZ + r.maxZ) / 2
	local tableTop = part(m, "MeetingTable", Vector3.new(1, 9, 9), CFrame.new(cx, FLOOR + 3, cz) * CFrame.Angles(0, 0, math.rad(90)), WOOD, Enum.Material.Wood)
	tableTop.Shape = Enum.PartType.Cylinder
	local leg = part(m, "TableLeg", Vector3.new(1.2, 3, 1.2), CFrame.new(cx, FLOOR + 1.5, cz), TRIM_COLOR, Enum.Material.Metal)
	leg.CanCollide = false
	local bulb = part(m, "Bulb", Vector3.new(1.4, 1.4, 1.4), CFrame.new(cx, top - 1.5, cz), Color3.fromRGB(255, 226, 170), Enum.Material.Neon)
	bulb.Shape = Enum.PartType.Ball
	bulb.CanCollide = false
	local light = Instance.new("PointLight")
	light.Range = 26
	light.Brightness = 1.6
	light.Color = Color3.fromRGB(255, 220, 170)
	light.Parent = bulb
	local backX = cx - ox * (Layout.ROOM_DEPTH / 2 - 0.4)
	local backZ = cz - oz * (Layout.ROOM_DEPTH / 2 - 0.4)
	local roomClock = part(m, "RoomClock", clockSize, CFrame.new(backX, FLOOR + 7, backZ), Color3.fromRGB(12, 12, 14))
	roomClock.CanCollide = false
	sign(roomClock, faceToward(ox, oz), "--:--", Color3.fromRGB(255, 120, 90), true)
	return m
end

function Builder.build(): Folder
	local old = workspace:FindFirstChild("WarRoom")
	if old then
		old:Destroy()
	end
	local root = Instance.new("Folder")
	root.Name = "WarRoom"
	buildHall(root)
	buildTable(root)
	local rooms = Instance.new("Folder")
	rooms.Name = "Rooms"
	rooms.Parent = root
	for _, r in Layout.rooms do
		buildRoom(rooms, r)
	end
	root.Parent = workspace
	return root
end

return Builder
