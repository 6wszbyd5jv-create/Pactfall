--!strict
-- Builds the war room out of parts at server start, from WarRoom/Layout: a wood-panelled
-- council chamber of the Great War era (oak panelling, brass, oxblood carpet, a brass
-- chandelier, framed campaign maps), the conference table, and four sealed meeting rooms with
-- doors, levers, knockers, flag signs, clocks and a roll-call board. Everything is plain parts so it can later be swapped for a
-- hand-built model that keeps the same names and attributes.
--
-- Names and attributes other scripts rely on:
--   Workspace.WarRoom.Rooms.<R1..R4>           Model, attributes set by WarRoom.server
--     .Door                                    Part that slides open
--     .Lever (ProximityPrompt "LeverPrompt")   inside the room
--     .KnockButton (ProximityPrompt "KnockPrompt") outside the room
--     .FlagSign.SurfaceGui.Flags               Frame the server fills with flags
--     .SessionLamp                             lit while the door is shut
--     .MapPanel.Map<1..MAP_SLOTS> (ClickDetector, SurfaceGui "Face", attribute Faction)
--                                              one map per power: click to invite or show out
--   any TextLabel with attribute Clock = true  the client writes the round timer into it
--   any ProximityPrompt with attribute MapTable = true opens the order screen (client)
--   Workspace.WarRoom.MapTable.Top (attribute MiniatureTop) the client puts the miniature here

local Layout = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("WarRoom"):WaitForChild("Layout"))

local Builder = {}
Builder.MAP_SLOTS = 8 -- the most powers a map can have

local FLOOR = Layout.FLOOR_Y

-- Great War council chamber palette
local WALL_COLOR = Color3.fromRGB(104, 70, 42) -- oak panelling
local TRIM_COLOR = Color3.fromRGB(52, 34, 22) -- dark walnut
local WOOD = Color3.fromRGB(92, 52, 32) -- mahogany furniture
local CARPET = Color3.fromRGB(110, 32, 30) -- oxblood
local ROOM_WALL = Color3.fromRGB(96, 64, 40)
local BRASS = Color3.fromRGB(181, 146, 76)
local PLASTER = Color3.fromRGB(214, 200, 168) -- the upper wall above the panelling
local PARCHMENT = Color3.fromRGB(222, 205, 160)
local LAMP_GLOW = Color3.fromRGB(255, 196, 120)
local TITLE_FONT = Enum.Font.Garamond
local CLOCK_FONT = Enum.Font.SpecialElite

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
	l.Font = if isClock then CLOCK_FONT else TITLE_FONT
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

	-- floor: polished planks, with a carpet under the table
	box(hall, "Floor", OX - hx - w, FLOOR - 1, OZ - hz - w, OX + hx + w, FLOOR, OZ + hz + w, Color3.fromRGB(122, 84, 52), Enum.Material.WoodPlanks)
	box(hall, "TableCarpet", OX - Layout.TABLE_HALF.x - 8, FLOOR, OZ - Layout.TABLE_HALF.z - 8, OX + Layout.TABLE_HALF.x + 8, FLOOR + 0.05,
		OZ + Layout.TABLE_HALF.z + 8, CARPET, Enum.Material.Fabric)

	-- each wall in three pieces around its doorway (all four rooms sit mid-wall)
	-- along: the axis the wall runs along; at: its position on the other axis
	local function wall(name: string, alongX: boolean, at: number)
		local len = if alongX then hx + w else hz + w
		local c = if alongX then OX else OZ
		local function seg(a0: number, a1: number, y0: number, y1: number, suffix: string, color: Color3?, thick: number?, material: Enum.Material?)
			local t = (thick or w) / 2
			if alongX then
				box(hall, name .. suffix, c + a0, y0, at - t, c + a1, y1, at + t, color or WALL_COLOR, material or Enum.Material.WoodPlanks)
			else
				box(hall, name .. suffix, at - t, y0, c + a0, at + t, y1, c + a1, color or WALL_COLOR, material or Enum.Material.WoodPlanks)
			end
		end
		-- oak panelling to the chair rail, plaster above
		local rail = FLOOR + 7
		seg(-len, -half, FLOOR, rail, "A")
		seg(half, len, FLOOR, rail, "B")
		seg(-len, -half, rail, top, "UpperA", PLASTER, nil, Enum.Material.Plaster)
		seg(half, len, rail, top, "UpperB", PLASTER, nil, Enum.Material.Plaster)
		seg(-half, half, FLOOR + dh, top, "Lintel", PLASTER, nil, Enum.Material.Plaster)
		seg(-len, -half, rail, rail + 0.6, "RailA", TRIM_COLOR, w + 0.4, Enum.Material.Wood)
		seg(half, len, rail, rail + 0.6, "RailB", TRIM_COLOR, w + 0.4, Enum.Material.Wood)
		-- a carved frame round the doorway
		seg(-half - 0.8, -half, FLOOR, FLOOR + dh + 0.8, "JambA", TRIM_COLOR, w + 0.6, Enum.Material.Wood)
		seg(half, half + 0.8, FLOOR, FLOOR + dh + 0.8, "JambB", TRIM_COLOR, w + 0.6, Enum.Material.Wood)
		seg(-half - 0.8, half + 0.8, FLOOR + dh, FLOOR + dh + 0.8, "JambTop", TRIM_COLOR, w + 0.6, Enum.Material.Wood)
		-- a dark skirting band, broken at the doorway
		seg(-len, -half, FLOOR, FLOOR + 1.2, "SkirtA", TRIM_COLOR, w + 0.4)
		seg(half, len, FLOOR, FLOOR + 1.2, "SkirtB", TRIM_COLOR, w + 0.4)
	end
	wall("NorthWall", true, OZ - hz - w / 2)
	wall("SouthWall", true, OZ + hz + w / 2)
	wall("WestWall", false, OX - hx - w / 2)
	wall("EastWall", false, OX + hx + w / 2)

	box(hall, "Ceiling", OX - hx - w, top, OZ - hz - w, OX + hx + w, top + 1.5, OZ + hz + w, Color3.fromRGB(70, 46, 28), Enum.Material.Wood)
	-- coffered ceiling: dark beams across the room
	for i = -3, 3 do
		local x = OX + i * (hx / 3.5)
		box(hall, "Beam", x - 0.7, top - 1.2, OZ - hz, x + 0.7, top, OZ + hz, TRIM_COLOR, Enum.Material.Wood)
	end
	box(hall, "BeamLong", OX - hx, top - 1.2, OZ - 0.7, OX + hx, top, OZ + 0.7, TRIM_COLOR, Enum.Material.Wood)

	-- a brass chandelier over the table: a ring of shaded lamps on a chain
	local lamps = Instance.new("Folder")
	lamps.Name = "Chandelier"
	lamps.Parent = hall
	local ringY = FLOOR + 12
	local radius = 6
	box(lamps, "Chain", OX - 0.15, ringY, OZ - 0.15, OX + 0.15, top - 1.2, OZ + 0.15, BRASS, Enum.Material.Metal).CanCollide = false
	local hub = part(lamps, "Hub", Vector3.new(1.6, 1.6, 1.6), CFrame.new(OX, ringY, OZ), BRASS, Enum.Material.Metal)
	hub.Shape = Enum.PartType.Ball
	hub.CanCollide = false
	local arms = 8
	for i = 0, arms - 1 do
		local a = i / arms * math.pi * 2
		local tip = Vector3.new(OX + math.cos(a) * radius, ringY, OZ + math.sin(a) * radius)
		local arm = part(lamps, "Arm", Vector3.new(0.25, 0.25, radius), CFrame.lookAt((Vector3.new(OX, ringY, OZ) + tip) / 2, tip), BRASS, Enum.Material.Metal)
		arm.CanCollide = false
		local shade = part(lamps, "Shade", Vector3.new(1.4, 1, 1.4), CFrame.new(tip + Vector3.new(0, 0.6, 0)), Color3.fromRGB(236, 214, 170), Enum.Material.Fabric)
		shade.CanCollide = false
		local bulb = part(lamps, "Bulb", Vector3.new(0.6, 0.6, 0.6), CFrame.new(tip), LAMP_GLOW, Enum.Material.Neon)
		bulb.Shape = Enum.PartType.Ball
		bulb.CanCollide = false
		bulb.CastShadow = false
		if i % 2 == 0 then
			local light = Instance.new("PointLight")
			light.Range = 26
			light.Brightness = 1.4
			light.Color = LAMP_GLOW
			light.Parent = bulb
		end
	end
	-- framed campaign maps on the plaster, either side of each doorway
	for _, r in Layout.rooms do
		for _, side in { -1, 1 } do
			local tx, tz = -r.out.z, r.out.x -- along the wall
			local d = w / 2 + 0.25
			local px = r.door.x + r.out.x * d + tx * side * 24
			local pz = r.door.z + r.out.z * d + tz * side * 24
			local size = if tx ~= 0 then Vector3.new(10, 7, 0.3) else Vector3.new(0.3, 7, 10)
			part(hall, "MapFrame", size, CFrame.new(px, FLOOR + 11.5, pz), TRIM_COLOR, Enum.Material.Wood)
			local inner = if tx ~= 0 then Vector3.new(9, 6, 0.35) else Vector3.new(0.35, 6, 9)
			part(hall, "MapPaper", inner, CFrame.new(px + r.out.x * 0.05, FLOOR + 11.5, pz + r.out.z * 0.05), PARCHMENT, Enum.Material.Fabric)
		end
	end
	-- wall sconces either side of each door
	for _, r in Layout.rooms do
		for _, side in { -1, 1 } do
			local tx, tz = -r.out.z, r.out.x -- along the wall
			local px = r.door.x + r.out.x * (w / 2 + 0.6) + tx * side * 14
			local pz = r.door.z + r.out.z * (w / 2 + 0.6) + tz * side * 14
			local bracket = part(hall, "SconceBracket", Vector3.new(0.6, 1.6, 0.6), CFrame.new(px, FLOOR + 10.2, pz), BRASS, Enum.Material.Metal)
			bracket.CanCollide = false
			local s = part(hall, "Sconce", Vector3.new(0.8, 1.2, 0.8), CFrame.new(px, FLOOR + 11.4, pz), LAMP_GLOW, Enum.Material.Neon)
			s.CanCollide = false
			s.CastShadow = false
			local light = Instance.new("PointLight")
			light.Range = 18
			light.Brightness = 1
			light.Color = LAMP_GLOW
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
	box(m, "Roof", r.minX - w, top, r.minZ - w, r.maxX + w, top + 1, r.maxZ + w, Color3.fromRGB(70, 46, 28), Enum.Material.Wood)
	-- back wall (far from the hall) and two side walls
	if ox ~= 0 then
		local backX = if ox > 0 then r.minX - w else r.maxX + w
		box(m, "BackWall", backX, FLOOR, r.minZ - w, if ox > 0 then r.minX else r.maxX, top, r.maxZ + w, ROOM_WALL, Enum.Material.WoodPlanks)
		box(m, "SideWallA", r.minX, FLOOR, r.minZ - w, r.maxX, top, r.minZ, ROOM_WALL, Enum.Material.WoodPlanks)
		box(m, "SideWallB", r.minX, FLOOR, r.maxZ, r.maxX, top, r.maxZ + w, ROOM_WALL, Enum.Material.WoodPlanks)
	else
		local backZ = if oz > 0 then r.minZ - w else r.maxZ + w
		box(m, "BackWall", r.minX - w, FLOOR, backZ, r.maxX + w, top, if oz > 0 then r.minZ else r.maxZ, ROOM_WALL, Enum.Material.WoodPlanks)
		box(m, "SideWallA", r.minX - w, FLOOR, r.minZ, r.minX, top, r.maxZ, ROOM_WALL, Enum.Material.WoodPlanks)
		box(m, "SideWallB", r.maxX, FLOOR, r.minZ, r.maxX + w, top, r.maxZ, ROOM_WALL, Enum.Material.WoodPlanks)
	end
	-- the door, in the doorway of the hall wall; slides along the wall to open
	local dw, dh = Layout.DOOR_WIDTH, Layout.DOOR_HEIGHT
	local doorSize = if tx ~= 0 then Vector3.new(dw, dh, w * 0.6) else Vector3.new(w * 0.6, dh, dw)
	local door = part(m, "Door", doorSize, CFrame.new(r.door.x, FLOOR + dh / 2, r.door.z), Color3.fromRGB(78, 46, 26), Enum.Material.Wood)
	-- brass handles on both faces (welded so they slide with the door)
	for _, s in { -1, 1 } do
		local hx, hz = r.door.x + (if tx ~= 0 then 0 else s * (w * 0.3 + 0.15)), r.door.z + (if tx ~= 0 then s * (w * 0.3 + 0.15) else 0)
		local handle = part(m, "DoorHandle", Vector3.new(0.35, 0.35, 0.35), CFrame.new(hx + tx * (dw / 2 - 0.8), FLOOR + 4.5, hz + tz * (dw / 2 - 0.8)), BRASS, Enum.Material.Metal)
		handle.Anchored = false
		handle.CanCollide = false
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = door
		weld.Part1 = handle
		weld.Parent = handle
	end
	door:SetAttribute("ClosedX", r.door.x)
	door:SetAttribute("ClosedZ", r.door.z)
	door:SetAttribute("OpenX", r.door.x + tx * (dw + 0.2))
	door:SetAttribute("OpenZ", r.door.z + tz * (dw + 0.2))
	door.CFrame = CFrame.new(r.door.x + tx * (dw + 0.2), FLOOR + dh / 2, r.door.z + tz * (dw + 0.2))
	door.CanCollide = false

	-- the sign over the door on the hall side: room name, then the flags of everyone inside
	local signFaceX, signFaceZ = r.door.x + ox * (w / 2 + 0.3), r.door.z + oz * (w / 2 + 0.3)
	local signSize = if tx ~= 0 then Vector3.new(18, 4.4, 0.4) else Vector3.new(0.4, 4.4, 18)
	local flagSign = part(m, "FlagSign", signSize, CFrame.new(signFaceX, FLOOR + dh + 3, signFaceZ), TRIM_COLOR, Enum.Material.Wood)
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
	title.Font = TITLE_FONT
	title.TextScaled = true
	title.TextColor3 = BRASS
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
		CFrame.new(lampPos), Color3.fromRGB(60, 20, 20), Enum.Material.Glass)
	sign(lamp, faceToward(ox, oz), "IN SESSION", Color3.fromRGB(255, 226, 200))

	-- clock over the sign, facing the hall
	local clockSize = if tx ~= 0 then Vector3.new(8, 3, 0.4) else Vector3.new(0.4, 3, 8)
	local hallClock = part(m, "HallClock", clockSize, CFrame.new(signFaceX, FLOOR + dh + 8, signFaceZ), Color3.fromRGB(30, 22, 16), Enum.Material.Wood)
	sign(hallClock, faceToward(ox, oz), "--:--", PARCHMENT, true)

	-- the lever, inside beside the door
	local leverBase = part(m, "LeverBase", Vector3.new(1.4, 2.4, 1.4), CFrame.new(r.lever.x, FLOOR + 4, r.lever.z), BRASS, Enum.Material.Metal)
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
	local knock = part(m, "KnockButton", Vector3.new(1.2, 1.2, 1.2), CFrame.new(r.knock.x, FLOOR + 4.5, r.knock.z), BRASS, Enum.Material.Metal)
	knock.Shape = Enum.PartType.Ball -- a brass knocker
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
	local leg = part(m, "TableLeg", Vector3.new(1.2, 3, 1.2), CFrame.new(cx, FLOOR + 1.5, cz), TRIM_COLOR, Enum.Material.Wood)
	leg.CanCollide = false
	-- a green-shaded lamp hanging over the table
	box(m, "LampCord", cx - 0.08, top - 3, cz - 0.08, cx + 0.08, top, cz + 0.08, TRIM_COLOR, Enum.Material.Metal).CanCollide = false
	local shade = part(m, "LampShade", Vector3.new(2.6, 1, 2.6), CFrame.new(cx, top - 3.4, cz), Color3.fromRGB(34, 92, 58), Enum.Material.Glass)
	shade.CanCollide = false
	local bulb = part(m, "Bulb", Vector3.new(0.7, 0.7, 0.7), CFrame.new(cx, top - 4.1, cz), LAMP_GLOW, Enum.Material.Neon)
	bulb.Shape = Enum.PartType.Ball
	bulb.CanCollide = false
	bulb.CastShadow = false
	local light = Instance.new("PointLight")
	light.Range = 22
	light.Brightness = 1.5
	light.Color = LAMP_GLOW
	light.Parent = bulb
	-- four chairs round the table
	for i = 0, 3 do
		local a = i / 4 * math.pi * 2 + math.pi / 4
		local at = Vector3.new(cx + math.cos(a) * 6, FLOOR, cz + math.sin(a) * 6)
		local look = CFrame.lookAt(at, Vector3.new(cx, FLOOR, cz))
		local seat = part(m, "Chair", Vector3.new(2.4, 0.5, 2.4), look * CFrame.new(0, 2, 0), Color3.fromRGB(46, 30, 22), Enum.Material.Leather)
		local back = part(m, "ChairBack", Vector3.new(2.4, 2.8, 0.4), look * CFrame.new(0, 3.6, 1.1), Color3.fromRGB(46, 30, 22), Enum.Material.Leather)
		seat.CanCollide, back.CanCollide = false, false
	end

	-- the map panel on a side wall: one framed map per power (the server fills in which, and
	-- draws a little locator map on each). Clicking a power's map invites its player here from
	-- anywhere; if they're already inside, the moderator's click shows them out.
	local board = Instance.new("Model")
	board.Name = "MapPanel"
	board.Parent = m
	local alongX = ox ~= 0 -- east/west rooms: side walls run along x
	local wallAt = if alongX then r.minZ else r.minX
	local mid = if alongX then cx else cz
	local function boardCF(along: number, y: number, out: number): CFrame
		if alongX then
			return CFrame.new(along, y, wallAt + out)
		end
		return CFrame.new(wallAt + out, y, along)
	end
	local function flat(w: number, h: number, d: number): Vector3
		return if alongX then Vector3.new(w, h, d) else Vector3.new(d, h, w)
	end
	local face = if alongX then Enum.NormalId.Back else Enum.NormalId.Right
	local back = part(board, "Backing", flat(13.6, 7.6, 0.2), boardCF(mid, FLOOR + 6.3, 0.1), TRIM_COLOR, Enum.Material.Wood)
	back.CanCollide = false
	local header = part(board, "Header", flat(12.8, 1.1, 0.25), boardCF(mid, FLOOR + 9.45, 0.2), TRIM_COLOR, Enum.Material.Wood)
	header.CanCollide = false
	sign(header, face, "SUMMON AN ENVOY", BRASS)
	local hint = part(board, "Hint", flat(12.8, 0.6, 0.25), boardCF(mid, FLOOR + 2.85, 0.2), TRIM_COLOR, Enum.Material.Wood)
	hint.CanCollide = false
	sign(hint, face, "Click a map to invite that power here. Moderator: click someone inside to show them out.", PARCHMENT)
	for i = 1, Builder.MAP_SLOTS do
		local col, row = (i - 1) % 4, (i - 1) // 4
		local along = mid + (col - 1.5) * 3.1
		local y = FLOOR + 7.6 - row * 2.75
		local frame = part(board, "Frame" .. i, flat(2.9, 2.5, 0.25), boardCF(along, y, 0.25), BRASS, Enum.Material.Metal)
		frame.CanCollide = false
		local map = part(board, "Map" .. i, flat(2.6, 2.2, 0.3), boardCF(along, y, 0.3), PARCHMENT, Enum.Material.SmoothPlastic)
		map.CanCollide = false
		map:SetAttribute("Slot", i)
		map:SetAttribute("Faction", "")
		local mapGui = Instance.new("SurfaceGui")
		mapGui.Name = "Face"
		mapGui.Face = face
		mapGui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		mapGui.PixelsPerStud = 60
		mapGui.LightInfluence = 0
		mapGui.Parent = map
		local click = Instance.new("ClickDetector")
		click.MaxActivationDistance = 24
		click.Parent = map
	end
	local backX = cx - ox * (Layout.ROOM_DEPTH / 2 - 0.4)
	local backZ = cz - oz * (Layout.ROOM_DEPTH / 2 - 0.4)
	local roomClock = part(m, "RoomClock", clockSize, CFrame.new(backX, FLOOR + 7, backZ), Color3.fromRGB(30, 22, 16), Enum.Material.Wood)
	roomClock.CanCollide = false
	sign(roomClock, faceToward(ox, oz), "--:--", PARCHMENT, true)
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
