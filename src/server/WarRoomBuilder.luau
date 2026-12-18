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
--   Workspace.WarRoom.MapTable.Top (attribute MiniatureTop) the client puts the miniature here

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
	l.Font = if isClock then Enum.Font.RobotoMono else Enum.Font.BuilderSansExtraBold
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

local OX, OZ = Layout.ORIGIN.x, Layout.ORIGIN.z

local function buildHall(root: Instance)
	local hall = Instance.new("Folder")
	hall.Name = "Hall"
	hall.Parent = root
	local hx, hz, h, w = Layout.HALL_HALF.x, Layout.HALL_HALF.z, Layout.HALL_HEIGHT, Layout.WALL
	local top = FLOOR + h
	local half = Layout.DOOR_WIDTH / 2
	local dh = Layout.DOOR_HEIGHT

	-- floor: dark stone, with a carpet under the table
	box(hall, "Floor", OX - hx - w, FLOOR - 1, OZ - hz - w, OX + hx + w, FLOOR, OZ + hz + w, Color3.fromRGB(40, 42, 48), Enum.Material.Slate)
	box(hall, "TableCarpet", OX - Layout.TABLE_HALF.x - 8, FLOOR, OZ - Layout.TABLE_HALF.z - 8, OX + Layout.TABLE_HALF.x + 8, FLOOR + 0.05,
		OZ + Layout.TABLE_HALF.z + 8, CARPET, Enum.Material.Fabric)

	-- each wall in three pieces around its doorway (all four rooms sit mid-wall)
	-- along: the axis the wall runs along; at: its position on the other axis
	local function wall(name: string, alongX: boolean, at: number)
		local len = if alongX then hx + w else hz + w
		local c = if alongX then OX else OZ
		local function seg(a0: number, a1: number, y0: number, y1: number, suffix: string, color: Color3?, thick: number?)
			local t = (thick or w) / 2
			if alongX then
				box(hall, name .. suffix, c + a0, y0, at - t, c + a1, y1, at + t, color or WALL_COLOR, Enum.Material.Concrete)
			else
				box(hall, name .. suffix, at - t, y0, c + a0, at + t, y1, c + a1, color or WALL_COLOR, Enum.Material.Concrete)
			end
		end
		seg(-len, -half, FLOOR, top, "A")
		seg(half, len, FLOOR, top, "B")
		seg(-half, half, FLOOR + dh, top, "Lintel")
		-- a dark skirting band, broken at the doorway
		seg(-len, -half, FLOOR, FLOOR + 1.2, "SkirtA", TRIM_COLOR, w + 0.4)
		seg(half, len, FLOOR, FLOOR + 1.2, "SkirtB", TRIM_COLOR, w + 0.4)
	end
	wall("NorthWall", true, OZ - hz - w / 2)
	wall("SouthWall", true, OZ + hz + w / 2)
	wall("WestWall", false, OX - hx - w / 2)
	wall("EastWall", false, OX + hx + w / 2)

	box(hall, "Ceiling", OX - hx - w, top, OZ - hz - w, OX + hx + w, top + 1.5, OZ + hz + w, Color3.fromRGB(26, 27, 31), Enum.Material.Concrete)

	-- a big ring light hung over the table, a nod to the films' war room
	local ringY = FLOOR + 13
	local radius = Layout.TABLE_HALF.x + 2
	local segments = 24
	local lamps = Instance.new("Folder")
	lamps.Name = "RingLight"
	lamps.Parent = hall
	for i = 0, segments - 1 do
		local a0 = i / segments * math.pi * 2
		local a1 = (i + 1) / segments * math.pi * 2
		local p0 = Vector3.new(OX + math.cos(a0) * radius, ringY, OZ + math.sin(a0) * radius)
		local p1 = Vector3.new(OX + math.cos(a1) * radius, ringY, OZ + math.sin(a1) * radius)
		local len = (p1 - p0).Magnitude
		local seg = part(lamps, "Ring", Vector3.new(0.8, 0.6, len + 0.3), CFrame.lookAt((p0 + p1) / 2, p1), Color3.fromRGB(255, 236, 190), Enum.Material.Neon)
		seg.CanCollide = false
		seg.CastShadow = false
		if i % 4 == 0 then
			local light = Instance.new("SpotLight")
			light.Face = Enum.NormalId.Bottom
			light.Angle = 110
			light.Range = 24
			light.Brightness = 2
			light.Color = Color3.fromRGB(255, 232, 190)
			light.Parent = seg
		end
	end
	-- the ring hangs from four thin cables
	for i = 0, 3 do
		local a = i / 4 * math.pi * 2 + math.pi / 4
		local x, z = OX + math.cos(a) * radius, OZ + math.sin(a) * radius
		local cable = box(lamps, "Cable", x - 0.1, ringY, z - 0.1, x + 0.1, top, z + 0.1, TRIM_COLOR, Enum.Material.Metal)
		cable.CanCollide = false
	end
	-- wall sconces either side of each door
	for _, r in Layout.rooms do
		for _, side in { -1, 1 } do
			local tx, tz = -r.out.z, r.out.x -- along the wall
			local px = r.door.x + r.out.x * (w / 2 + 0.6) + tx * side * 14
			local pz = r.door.z + r.out.z * (w / 2 + 0.6) + tz * side * 14
			local s = part(hall, "Sconce", Vector3.new(1.2, 2, 1.2), CFrame.new(px, FLOOR + 11, pz), Color3.fromRGB(255, 214, 150), Enum.Material.Neon)
			s.CanCollide = false
			local light = Instance.new("PointLight")
			light.Range = 20
			light.Brightness = 1.2
			light.Color = Color3.fromRGB(255, 220, 170)
			light.Parent = s
		end
	end
end

-- A conference table. The client sets a live miniature of the board on its top ("Top"), and
-- prompts round it zoom into the full board.
local function buildTable(root: Instance)
	local t = Instance.new("Folder")
	t.Name = "MapTable"
	t.Parent = root
	local hx, hz = Layout.TABLE_HALF.x, Layout.TABLE_HALF.z
	local topY = Layout.TABLE_TOP_Y
	local top = box(t, "Top", OX - hx, topY - 0.6, OZ - hz, OX + hx, topY, OZ + hz, WOOD, Enum.Material.Wood)
	top:SetAttribute("MiniatureTop", true)
	-- a dark inlay where the miniature sits
	local inlay = Layout.MINIATURE_SCALE * 160
	box(t, "Inlay", OX - inlay, topY, OZ - inlay, OX + inlay, topY + 0.05, OZ + inlay, Color3.fromRGB(24, 38, 56), Enum.Material.SmoothPlastic)
	-- brass edging
	box(t, "EdgeN", OX - hx - 0.3, topY - 0.6, OZ - hz - 0.3, OX + hx + 0.3, topY + 0.1, OZ - hz, Color3.fromRGB(176, 140, 70), Enum.Material.Metal)
	box(t, "EdgeS", OX - hx - 0.3, topY - 0.6, OZ + hz, OX + hx + 0.3, topY + 0.1, OZ + hz + 0.3, Color3.fromRGB(176, 140, 70), Enum.Material.Metal)
	box(t, "EdgeW", OX - hx - 0.3, topY - 0.6, OZ - hz, OX - hx, topY + 0.1, OZ + hz, Color3.fromRGB(176, 140, 70), Enum.Material.Metal)
	box(t, "EdgeE", OX + hx, topY - 0.6, OZ - hz, OX + hx + 0.3, topY + 0.1, OZ + hz, Color3.fromRGB(176, 140, 70), Enum.Material.Metal)
	-- a solid base set in from the edge, so legs can tuck under
	box(t, "Base", OX - hx + 4, FLOOR, OZ - hz + 4, OX + hx - 4, topY - 0.6, OZ + hz - 4, Color3.fromRGB(60, 40, 26), Enum.Material.Wood)
	-- chairs round the table, facing it
	local chairs = Instance.new("Folder")
	chairs.Name = "Chairs"
	chairs.Parent = t
	for _, c in Layout.tableConsoles() do
		local dx = if math.abs(c.x - OX) >= hx - 0.01 then math.sign(c.x - OX) else 0
		local dz = if dx == 0 then math.sign(c.z - OZ) else 0
		local at = Vector3.new(c.x + dx * 3, FLOOR, c.z + dz * 3)
		local look = CFrame.lookAt(at, at - Vector3.new(dx, 0, dz))
		local seat = part(chairs, "Chair", Vector3.new(2.6, 0.5, 2.6), look * CFrame.new(0, 2, 0), Color3.fromRGB(40, 30, 26), Enum.Material.Leather)
		local back = part(chairs, "ChairBack", Vector3.new(2.6, 3, 0.4), look * CFrame.new(0, 3.7, 1.2), Color3.fromRGB(40, 30, 26), Enum.Material.Leather)
		local leg = part(chairs, "ChairLeg", Vector3.new(0.4, 2, 0.4), look * CFrame.new(0, 1, 0), TRIM_COLOR, Enum.Material.Metal)
		-- decorative: walk through them
		seat.CanCollide, back.CanCollide, leg.CanCollide = false, false, false
		-- the prompt that zooms into the board
		local a = Instance.new("Attachment")
		a.Name = "Console"
		a.Position = top.CFrame:PointToObjectSpace(Vector3.new(c.x + dx * 1, topY + 1, c.z + dz * 1))
		a.Parent = top
		local p = Instance.new("ProximityPrompt")
		p.Name = "OrdersPrompt"
		p.ActionText = "Use the map"
		p.ObjectText = "Conference table"
		p.KeyboardKeyCode = Enum.KeyCode.E
		p.HoldDuration = 0
		p.MaxActivationDistance = 8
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
	title.Font = Enum.Font.BuilderSansExtraBold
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
