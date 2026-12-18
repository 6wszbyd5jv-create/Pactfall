--!strict
-- Builds the lobby: a grand palace entrance hall in the style of an old imperial court.
--
--   Painted map (north wall)   the Fivefold as a big old painting, whole countries only
--   TALK door (north-west)     walk in to find a game where players talk (voice and chat)
--   SILENT door (north-east)   walk in to find a game with no talking, only orders
--   Museum displays (walls)    a life-size soldier of each power with its banner and story
--   Hall of Victors (west)     top players this week
--
-- Everything is plain parts, so it loads instantly and needs no assets. Returns the model,
-- the booth zones (centre and size, for Lobby.server's who-is-inside check) and the text
-- labels the lobby updates.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Painting = require(script.Parent:WaitForChild("Painting"))
local Exhibits = require(script.Parent:WaitForChild("Exhibits"))

local LobbyBuilder = {}

export type BoothParts = {
	id: string,
	queue: string,
	center: Vector3,
	size: Vector3,
	countLabel: TextLabel,
	statusLabel: TextLabel,
	pad: BasePart,
}

export type Built = {
	model: Model,
	spawn: SpawnLocation,
	booths: { BoothParts },
	boardRows: { TextLabel },
	boardTitle: TextLabel,
}

local MARBLE = Color3.fromRGB(230, 222, 206)
local MARBLE_DARK = Color3.fromRGB(58, 56, 62)
local MARBLE_GREY = Color3.fromRGB(150, 142, 130)
local PLASTER = Color3.fromRGB(238, 228, 206)
local DAMASK = Color3.fromRGB(118, 28, 36)
local GOLD = Color3.fromRGB(201, 158, 72)
local WOOD_DARK = Color3.fromRGB(70, 44, 28)
local PAPER = Color3.fromRGB(246, 236, 210)
local INK = Color3.fromRGB(52, 36, 16)
local TALK = Color3.fromRGB(86, 170, 110)
local SILENT = Color3.fromRGB(110, 128, 168)

local function part(parent: Instance, props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Parent = parent
	return p
end

local function surface(p: BasePart, face: Enum.NormalId, pixelsPerStud: number?): SurfaceGui
	local g = Instance.new("SurfaceGui")
	g.Face = face
	g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	g.PixelsPerStud = pixelsPerStud or 40
	g.LightInfluence = 0.3
	g.Parent = p
	return g
end

local function label(parent: Instance, text: string, props: { [string]: any }): TextLabel
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Text = text
	t.Font = Enum.Font.GothamBlack
	t.TextScaled = true
	t.TextColor3 = PAPER
	t.Size = UDim2.fromScale(1, 1)
	for k, v in props do
		(t :: any)[k] = v
	end
	t.Parent = parent
	return t
end

-- A crystal chandelier hanging from the ceiling at `at` (its centre).
local function chandelier(parent: Instance, at: Vector3, ceiling: number)
	local m = Instance.new("Model")
	m.Name = "Chandelier"
	m.Parent = parent
	local function bit(size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, shape: Enum.PartType?): Part
		return part(m, { Shape = shape or Enum.PartType.Block, Size = size, CFrame = cf, Color = color, Material = material, CanCollide = false, CastShadow = false })
	end
	bit(Vector3.new(0.3, ceiling - at.Y, 0.3), CFrame.new(at.X, (ceiling + at.Y) / 2, at.Z), GOLD, Enum.Material.SmoothPlastic)
	bit(Vector3.new(2.6, 2.6, 2.6), CFrame.new(at), GOLD, Enum.Material.SmoothPlastic, Enum.PartType.Ball)
	bit(Vector3.new(1.4, 3, 1.4), CFrame.new(at - Vector3.new(0, 2.4, 0)), Color3.fromRGB(230, 240, 255), Enum.Material.Glass, Enum.PartType.Ball).Transparency = 0.3
	for ring, r in { 4.8, 3.0 } do
		local y = at.Y - (ring - 1) * 1.8
		local n = if ring == 1 then 10 else 7
		for k = 1, n do
			local a = (k / n + ring * 0.05) * math.pi * 2
			local tip = Vector3.new(at.X + math.cos(a) * r, y, at.Z + math.sin(a) * r)
			local mid = (Vector3.new(at.X, y + 0.6, at.Z) + tip) / 2
			bit(Vector3.new(0.22, 0.22, r), CFrame.lookAt(mid, tip), GOLD, Enum.Material.SmoothPlastic)
			bit(Vector3.new(0.5, 0.3, 0.5), CFrame.new(tip), GOLD, Enum.Material.SmoothPlastic)
			bit(Vector3.new(0.3, 0.9, 0.3), CFrame.new(tip + Vector3.new(0, 0.6, 0)), Color3.fromRGB(250, 244, 230), Enum.Material.SmoothPlastic)
			bit(Vector3.new(0.4, 0.55, 0.4), CFrame.new(tip + Vector3.new(0, 1.25, 0)), Color3.fromRGB(255, 214, 150), Enum.Material.Neon, Enum.PartType.Ball)
			bit(Vector3.new(0.35, 0.8, 0.35), CFrame.new(tip - Vector3.new(0, 0.7, 0)), Color3.fromRGB(236, 244, 255), Enum.Material.Glass, Enum.PartType.Ball).Transparency = 0.35
		end
	end
	local glow = bit(Vector3.new(1, 1, 1), CFrame.new(at - Vector3.new(0, 1, 0)), Color3.fromRGB(255, 220, 160), Enum.Material.Neon, Enum.PartType.Ball)
	glow.Transparency = 1
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 212, 150)
	light.Range = 60
	light.Brightness = 1.3
	light.Shadows = true
	light.Parent = glow
end

-- A marble column with a gold base ring and capital, standing on the floor at (x, z).
local function column(parent: Instance, x: number, z: number, height: number)
	part(parent, { Name = "ColumnBase", Size = Vector3.new(5, 1.4, 5), Position = Vector3.new(x, 0.7, z), Color = MARBLE_GREY, Material = Enum.Material.Marble })
	part(parent, { Name = "ColumnRing", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.6, 4.4, 4.4), CFrame = CFrame.new(x, 1.7, z) * CFrame.Angles(0, 0, math.rad(90)), Color = GOLD, Material = Enum.Material.SmoothPlastic })
	part(parent, { Name = "Column", Shape = Enum.PartType.Cylinder, Size = Vector3.new(height - 4.4, 3.6, 3.6), CFrame = CFrame.new(x, 2 + (height - 4.4) / 2, z) * CFrame.Angles(0, 0, math.rad(90)), Color = MARBLE, Material = Enum.Material.Marble })
	part(parent, { Name = "Capital", Size = Vector3.new(4.6, 1.2, 4.6), Position = Vector3.new(x, height - 1.8, z), Color = GOLD, Material = Enum.Material.SmoothPlastic })
	part(parent, { Name = "Abacus", Size = Vector3.new(5.4, 0.8, 5.4), Position = Vector3.new(x, height - 0.8, z), Color = MARBLE, Material = Enum.Material.Marble })
end

-- A booth: a marble doorway room with a glowing floor pad, a door at the back and a big sign.
local function booth(model: Model, id: string, queue: string, x: number, z: number, color: Color3, title: string, blurb: string): BoothParts
	local folder = Instance.new("Model")
	folder.Name = id
	folder.Parent = model
	local w, d, h = 14, 16, 16
	local pad = part(folder, {
		Name = "Pad",
		Size = Vector3.new(w - 3, 0.3, d - 2),
		Position = Vector3.new(x, 0.15, z),
		Color = color,
		Material = Enum.Material.SmoothPlastic,
		Transparency = 0.3,
		CanCollide = false,
	})
	part(folder, { Name = "Floor", Size = Vector3.new(w, 0.2, d), Position = Vector3.new(x, 0.05, z), Color = MARBLE_GREY, Material = Enum.Material.Marble })
	part(folder, { Name = "Back", Size = Vector3.new(w, h, 1), Position = Vector3.new(x, h / 2, z - d / 2), Color = PLASTER, Material = Enum.Material.Marble })
	part(folder, { Name = "Left", Size = Vector3.new(1, h, d), Position = Vector3.new(x - w / 2, h / 2, z), Color = PLASTER, Material = Enum.Material.Marble })
	part(folder, { Name = "Right", Size = Vector3.new(1, h, d), Position = Vector3.new(x + w / 2, h / 2, z), Color = PLASTER, Material = Enum.Material.Marble })
	part(folder, { Name = "Roof", Size = Vector3.new(w + 2, 1, d + 2), Position = Vector3.new(x, h + 0.5, z), Color = MARBLE, Material = Enum.Material.Marble })
	part(folder, { Name = "Cornice", Size = Vector3.new(w + 2.6, 0.6, 0.8), Position = Vector3.new(x, h + 1.2, z + d / 2 + 0.6), Color = GOLD, Material = Enum.Material.SmoothPlastic })
	-- the door the players are about to go through, on the back wall
	part(folder, { Name = "Door", Size = Vector3.new(6, 10, 0.4), Position = Vector3.new(x, 5, z - d / 2 + 0.6), Color = WOOD_DARK, Material = Enum.Material.Wood })
	part(folder, { Name = "DoorFrame", Size = Vector3.new(7.2, 11, 0.3), Position = Vector3.new(x, 5.5, z - d / 2 + 0.52), Color = GOLD, Material = Enum.Material.SmoothPlastic })
	part(folder, { Name = "DoorSplit", Size = Vector3.new(0.15, 10, 0.5), Position = Vector3.new(x, 5, z - d / 2 + 0.65), Color = GOLD, Material = Enum.Material.SmoothPlastic })
	-- pilasters at the open front
	for _, side in { -1, 1 } do
		part(folder, { Name = "Post", Size = Vector3.new(1.8, h, 1.8), Position = Vector3.new(x + side * w / 2, h / 2, z + d / 2), Color = MARBLE, Material = Enum.Material.Marble })
		part(folder, { Name = "PostCap", Size = Vector3.new(2.2, 0.8, 2.2), Position = Vector3.new(x + side * w / 2, h - 0.4, z + d / 2), Color = GOLD, Material = Enum.Material.SmoothPlastic })
	end
	-- sign over the opening, facing the hall
	local sign = part(folder, {
		Name = "Sign",
		Size = Vector3.new(w + 1, 4.6, 0.6),
		Position = Vector3.new(x, h + 3.8, z + d / 2),
		Color = GOLD,
		Material = Enum.Material.SmoothPlastic,
	})
	local g = surface(sign, Enum.NormalId.Back, 30)
	local frame = Instance.new("Frame")
	frame.Size = UDim2.new(1, -16, 1, -16)
	frame.Position = UDim2.fromOffset(8, 8)
	frame.BackgroundColor3 = color:Lerp(Color3.new(0, 0, 0), 0.25)
	frame.Parent = g
	label(frame, title, { Font = Enum.Font.Garamond, Size = UDim2.fromScale(1, 0.62), Position = UDim2.fromScale(0, 0.02) })
	label(frame, blurb, { Font = Enum.Font.GothamBold, Size = UDim2.fromScale(0.92, 0.3), Position = UDim2.fromScale(0.04, 0.64) })
	-- status board beside the door, inside the booth
	local board = part(folder, {
		Name = "Status",
		Size = Vector3.new(w - 2, 3.2, 0.3),
		Position = Vector3.new(x, 13.4, z - d / 2 + 0.7),
		Color = Color3.fromRGB(30, 26, 22),
		Material = Enum.Material.SmoothPlastic,
	})
	local sg = surface(board, Enum.NormalId.Back, 30)
	local countLabel = label(sg, "0 / 5", { Size = UDim2.fromScale(0.3, 0.9), Position = UDim2.fromScale(0.02, 0.05), TextColor3 = color })
	local statusLabel = label(sg, "Walk in to play", { Font = Enum.Font.GothamBold, Size = UDim2.fromScale(0.64, 0.7), Position = UDim2.fromScale(0.34, 0.15) })
	-- the same status above the sign, so people in the hall see it too
	local over = part(folder, {
		Name = "Over",
		Size = Vector3.new(w - 4, 2.2, 0.3),
		Position = Vector3.new(x, h + 7.3, z + d / 2),
		Transparency = 1,
		CanCollide = false,
	})
	local og = surface(over, Enum.NormalId.Back, 30)
	local overLabel = label(og, "Walk in to play", { Font = Enum.Font.GothamBold, TextColor3 = INK })
	statusLabel:GetPropertyChangedSignal("Text"):Connect(function()
		overLabel.Text = countLabel.Text .. "  ·  " .. statusLabel.Text
	end)
	local light = Instance.new("PointLight")
	light.Color = color:Lerp(Color3.new(1, 1, 1), 0.5)
	light.Range = 16
	light.Brightness = 0.8
	light.Parent = pad
	return {
		id = id,
		queue = queue,
		center = Vector3.new(x, 6, z),
		size = Vector3.new(w - 1, 14, d),
		countLabel = countLabel,
		statusLabel = statusLabel,
		pad = pad,
	}
end

-- A part facing `dir` (its Front face points that way) at `pos`.
local function facing(parent: Instance, name: string, size: Vector3, pos: Vector3, dir: Vector3, color: Color3, material: Enum.Material): Part
	return part(parent, { Name = name, Size = size, CFrame = CFrame.lookAt(pos, pos + dir), Color = color, Material = material })
end

function LobbyBuilder.build(): Built
	local old = workspace:FindFirstChild("PactfallLobby")
	if old then
		old:Destroy()
	end
	local model = Instance.new("Model")
	model.Name = "PactfallLobby"

	local W, D, H = 80, 140, 44
	local X, Z = W / 2, D / 2

	-- checkered marble floor
	local floor = Instance.new("Folder")
	floor.Name = "Floor"
	floor.Parent = model
	local tile = 10
	for i = 0, W / tile - 1 do
		for j = 0, D / tile - 1 do
			local dark = (i + j) % 2 == 1
			part(floor, {
				Name = "Tile",
				Size = Vector3.new(tile, 1, tile),
				Position = Vector3.new(-X + (i + 0.5) * tile, -0.5, -Z + (j + 0.5) * tile),
				Color = if dark then MARBLE_DARK else MARBLE,
				Material = Enum.Material.Marble,
			})
		end
	end
	-- red carpet from the doors to the painting, with gold edges
	part(model, { Name = "Carpet", Size = Vector3.new(10, 0.1, D - 26), Position = Vector3.new(0, 0.05, 11), Color = Color3.fromRGB(120, 22, 30), Material = Enum.Material.Fabric, CanCollide = false })
	for _, side in { -1, 1 } do
		part(model, { Name = "CarpetEdge", Size = Vector3.new(0.6, 0.12, D - 26), Position = Vector3.new(side * 5.3, 0.06, 11), Color = GOLD, Material = Enum.Material.Fabric, CanCollide = false })
	end

	-- walls: marble dado, plaster above, gold rail and cornice
	for _, wall in {
		{ Vector3.new(W, H, 2), Vector3.new(0, H / 2, -Z - 1) },
		{ Vector3.new(W, H, 2), Vector3.new(0, H / 2, Z + 1) },
		{ Vector3.new(2, H, D), Vector3.new(-X - 1, H / 2, 0) },
		{ Vector3.new(2, H, D), Vector3.new(X + 1, H / 2, 0) },
	} do
		part(model, { Name = "Wall", Size = wall[1], Position = wall[2], Color = PLASTER, Material = Enum.Material.SmoothPlastic })
	end
	for _, band in {
		{ Vector3.new(W, 1, 0.6), Vector3.new(0, 0, -Z + 0.3), Vector3.new(W, 1, 1.2), Vector3.new(0, 0, -Z + 0.6) },
		{ Vector3.new(W, 1, 0.6), Vector3.new(0, 0, Z - 0.3), Vector3.new(W, 1, 1.2), Vector3.new(0, 0, Z - 0.6) },
		{ Vector3.new(0.6, 1, D), Vector3.new(-X + 0.3, 0, 0), Vector3.new(1.2, 1, D), Vector3.new(-X + 0.6, 0, 0) },
		{ Vector3.new(0.6, 1, D), Vector3.new(X - 0.3, 0, 0), Vector3.new(1.2, 1, D), Vector3.new(X - 0.6, 0, 0) },
	} do
		local thin, at, thick, atThick = band[1], band[2], band[3], band[4]
		part(model, { Name = "Dado", Size = Vector3.new(thin.X, 4.5, thin.Z), Position = at + Vector3.new(0, 2.25, 0), Color = MARBLE_GREY, Material = Enum.Material.Marble })
		part(model, { Name = "Rail", Size = Vector3.new(thick.X, 0.5, thick.Z), Position = at + Vector3.new(0, 4.6, 0), Color = GOLD, Material = Enum.Material.SmoothPlastic })
		local cornice = if thin.X > 1 then Vector3.new(W, 1.6, 1.9) else Vector3.new(1.9, 1.6, D)
		part(model, { Name = "Cornice", Size = cornice, Position = atThick + Vector3.new(0, H - 3, 0), Color = GOLD, Material = Enum.Material.SmoothPlastic })
		part(model, { Name = "Frieze", Size = Vector3.new(thin.X, 2.4, thin.Z), Position = at + Vector3.new(0, H - 5, 0), Color = MARBLE, Material = Enum.Material.Marble })
	end

	-- coffered ceiling
	part(model, { Name = "Ceiling", Size = Vector3.new(W, 1, D), Position = Vector3.new(0, H + 0.5, 0), Color = Color3.fromRGB(70, 84, 120), Material = Enum.Material.SmoothPlastic })
	for x = -X + 10, X - 10, 10 do
		part(model, { Name = "Coffer", Size = Vector3.new(1.4, 1.6, D), Position = Vector3.new(x, H - 0.8, 0), Color = PLASTER, Material = Enum.Material.SmoothPlastic })
	end
	for z = -Z + 10, Z - 10, 10 do
		part(model, { Name = "Coffer", Size = Vector3.new(W, 1.6, 1.4), Position = Vector3.new(0, H - 0.8, z), Color = PLASTER, Material = Enum.Material.SmoothPlastic })
		for x = -X + 10, X - 10, 10 do
			part(model, { Name = "Rosette", Size = Vector3.new(1.8, 0.4, 1.8), Position = Vector3.new(x, H - 1.7, z), Color = GOLD, Material = Enum.Material.SmoothPlastic })
		end
	end
	for _, z in { 36, 5, -28 } do
		chandelier(model, Vector3.new(0, H - 15, z), H)
	end

	-- columns along both walls, between the displays
	for _, z in { 62, 50, 20, -10, -40 } do
		column(model, -X + 5, z, H - 4)
		column(model, X - 5, z, H - 4)
	end

	-- tall windows high up between the columns, glowing with daylight
	for _, side in { -1, 1 } do
		for _, z in { 35, 5, -25 } do
			part(model, { Name = "WindowFrame", Size = Vector3.new(0.2, 12, 10), Position = Vector3.new(side * (X - 0.1), 33, z), Color = GOLD, Material = Enum.Material.SmoothPlastic, CanCollide = false })
			part(model, { Name = "Window", Size = Vector3.new(0.3, 11, 9), Position = Vector3.new(side * (X - 0.35), 33, z), Color = Color3.fromRGB(176, 196, 220), Material = Enum.Material.Glass, Transparency = 0.1, CanCollide = false })
			part(model, { Name = "Mullion", Size = Vector3.new(0.3, 11, 0.3), Position = Vector3.new(side * (X - 0.6), 33, z), Color = GOLD, Material = Enum.Material.SmoothPlastic, CanCollide = false })
			part(model, { Name = "Transom", Size = Vector3.new(0.3, 0.3, 9), Position = Vector3.new(side * (X - 0.6), 36, z), Color = GOLD, Material = Enum.Material.SmoothPlastic, CanCollide = false })
			-- damask panel behind each display
			part(model, { Name = "Damask", Size = Vector3.new(0.3, 20, 18), Position = Vector3.new(side * (X - 0.15), 16, z), Color = DAMASK, Material = Enum.Material.Fabric })
			part(model, { Name = "DamaskFrame", Size = Vector3.new(0.2, 21, 19), Position = Vector3.new(side * (X - 0.1), 16, z), Color = GOLD, Material = Enum.Material.SmoothPlastic })
		end
	end

	-- museum displays: one life-size soldier per power, three on each wall, plus the Hall of Victors
	local Maps = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Maps")
	local map = require(Maps:WaitForChild("Fivefold")) :: any
	local byId: { [string]: any } = {}
	for _, f in map.factions do
		byId[f.id] = f
	end
	local homes: { [string]: { string } } = {}
	for _, p in map.provinces do
		if p.home then
			homes[p.home] = homes[p.home] or {}
			table.insert(homes[p.home], p.name)
		end
	end
	local displays = Instance.new("Folder")
	displays.Name = "Displays"
	displays.Parent = model
	local spots: { { id: string, side: number, z: number } } = {
		{ id = "AUR", side = -1, z = 5 },
		{ id = "NOR", side = -1, z = -25 },
		{ id = "ZAH", side = 1, z = 35 },
		{ id = "MER", side = 1, z = 5 },
		{ id = "VOL", side = 1, z = -25 },
	}
	for _, spot in spots do
		local f = byId[spot.id]
		if f then
			local x = spot.side * (X - 8.5)
			Exhibits.nation(displays, f, homes[f.id] or {}, CFrame.lookAt(Vector3.new(x, 0, spot.z), Vector3.new(0, 0, spot.z)))
		end
	end

	-- the painted map on the north wall
	local paintingWidth = 38
	Painting.build(model, CFrame.lookAt(Vector3.new(0, 22.6, -Z + 0.4), Vector3.new(0, 22.6, 0)), paintingWidth)

	-- grand doors on the south wall (decor: the way in)
	for _, side in { -1, 1 } do
		part(model, { Name = "EntranceDoor", Size = Vector3.new(7, 20, 0.6), Position = Vector3.new(side * 3.55, 10, Z - 0.4), Color = WOOD_DARK, Material = Enum.Material.Wood })
		part(model, { Name = "DoorPanel", Size = Vector3.new(5, 7, 0.2), Position = Vector3.new(side * 3.55, 14.5, Z - 0.75), Color = GOLD, Material = Enum.Material.SmoothPlastic })
		part(model, { Name = "DoorPanel", Size = Vector3.new(5, 7, 0.2), Position = Vector3.new(side * 3.55, 5.5, Z - 0.75), Color = WOOD_DARK:Lerp(GOLD, 0.25), Material = Enum.Material.Wood })
		part(model, { Name = "DoorHandle", Shape = Enum.PartType.Ball, Size = Vector3.new(0.8, 0.8, 0.8), Position = Vector3.new(side * 0.9, 9.5, Z - 1), Color = GOLD, Material = Enum.Material.SmoothPlastic })
		part(model, { Name = "DoorPilaster", Size = Vector3.new(2.4, 24, 1.4), Position = Vector3.new(side * 8.4, 12, Z - 0.7), Color = MARBLE, Material = Enum.Material.Marble })
	end
	part(model, { Name = "DoorLintel", Size = Vector3.new(19.2, 2, 1.6), Position = Vector3.new(0, 24.6, Z - 0.8), Color = GOLD, Material = Enum.Material.SmoothPlastic })

	local welcome = part(model, {
		Name = "Welcome",
		Size = Vector3.new(30, 5.4, 0.4),
		Position = Vector3.new(0, 30, Z - 0.5),
		Color = GOLD,
		Material = Enum.Material.SmoothPlastic,
	})
	local wg = surface(welcome, Enum.NormalId.Front, 24)
	label(wg, "P A C T F A L L", { Font = Enum.Font.Garamond, TextColor3 = INK, Size = UDim2.fromScale(0.94, 0.62), Position = UDim2.fromScale(0.03, 0.04) })
	label(wg, "Make friends. Make deals. Make history.", { Font = Enum.Font.GothamBold, TextColor3 = INK, Size = UDim2.fromScale(0.8, 0.26), Position = UDim2.fromScale(0.1, 0.68) })

	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "LobbySpawn"
	spawn.Anchored = true
	spawn.Size = Vector3.new(10, 0.4, 6)
	spawn.Position = Vector3.new(0, 0.2, Z - 14)
	spawn.Color = Color3.fromRGB(150, 30, 38)
	spawn.Material = Enum.Material.Fabric
	spawn.Duration = 0
	spawn.Parent = model

	-- a small brass sign in front of the spawn, telling new players what to do
	part(model, { Name = "GuidePost", Size = Vector3.new(0.4, 2.8, 0.4), Position = Vector3.new(-9, 1.4, Z - 22), Color = GOLD, Material = Enum.Material.SmoothPlastic })
	local guide = part(model, { Name = "Guide", Size = Vector3.new(5.6, 2.6, 0.2), CFrame = CFrame.new(-9, 3.6, Z - 22) * CFrame.Angles(math.rad(-25), 0, 0), Color = GOLD, Material = Enum.Material.SmoothPlastic })
	local gg = surface(guide, Enum.NormalId.Back, 50)
	label(gg, "To play, walk through a door at the far end:\nTALK to make deals out loud,\nSILENT for orders only.", { Font = Enum.Font.GothamBold, TextColor3 = INK, Size = UDim2.fromScale(0.92, 0.84), Position = UDim2.fromScale(0.04, 0.08) })

	local booths = {
		booth(model, "Talk", "press", -(X - 9), -Z + 9, TALK, "TALK", "Make deals out loud: voice and chat"),
		booth(model, "Silent", "gunboat", X - 9, -Z + 9, SILENT, "SILENT", "No talking. Just your orders."),
	}

	-- the Hall of Victors: a dark marble tablet in the west wall's first bay
	local boardPos = Vector3.new(-X + 0.6, 14, 35)
	local board = facing(model, "Leaderboard", Vector3.new(18, 18, 0.6), boardPos, Vector3.new(1, 0, 0), Color3.fromRGB(28, 40, 36), Enum.Material.Marble)
	facing(model, "BoardFrame", Vector3.new(19.6, 19.6, 0.4), boardPos - Vector3.new(0.25, 0, 0), Vector3.new(1, 0, 0), GOLD, Enum.Material.SmoothPlastic)
	facing(model, "BoardPediment", Vector3.new(21, 2, 1.2), boardPos + Vector3.new(0.3, 10.4, 0), Vector3.new(1, 0, 0), GOLD, Enum.Material.SmoothPlastic)
	local pedestal = facing(model, "BoardTitle", Vector3.new(16, 2.6, 0.3), boardPos + Vector3.new(0.5, 13.2, 0), Vector3.new(1, 0, 0), MARBLE, Enum.Material.Marble)
	label(surface(pedestal, Enum.NormalId.Front, 30), "HALL OF VICTORS", { Font = Enum.Font.Garamond, TextColor3 = INK })
	local lg = surface(board, Enum.NormalId.Front, 24)
	local list = Instance.new("Frame")
	list.BackgroundTransparency = 1
	list.Size = UDim2.fromScale(1, 1)
	list.Parent = lg
	local boardTitle = label(list, "🏅 TOP COMMANDERS", { Size = UDim2.fromScale(0.9, 0.11), Position = UDim2.fromScale(0.05, 0.03), TextColor3 = GOLD, Font = Enum.Font.Garamond })
	local rows = {}
	for i = 1, 10 do
		table.insert(rows, label(list, "", {
			Font = Enum.Font.GothamBold,
			TextXAlignment = Enum.TextXAlignment.Left,
			Size = UDim2.fromScale(0.86, 0.072),
			Position = UDim2.fromScale(0.07, 0.17 + (i - 1) * 0.081),
			TextColor3 = PAPER,
		}))
	end

	-- soft, even indoor light: no post effects, little environment shine on marble and gold
	pcall(function()
		local Lighting = game:GetService("Lighting")
		for _, effect in Lighting:GetChildren() do
			if effect:IsA("PostEffect") then
				effect:Destroy()
			end
		end
		Lighting.Ambient = Color3.fromRGB(86, 78, 70)
		Lighting.OutdoorAmbient = Color3.fromRGB(100, 92, 84)
		Lighting.Brightness = 1
		Lighting.ExposureCompensation = 0
		Lighting.EnvironmentSpecularScale = 0.15
		Lighting.EnvironmentDiffuseScale = 0.4
	end)

	model.Parent = workspace
	return {
		model = model,
		spawn = spawn,
		booths = booths,
		boardRows = rows,
		boardTitle = boardTitle,
	}
end

-- Whether a point is inside a booth zone.
function LobbyBuilder.inside(b: BoothParts, p: Vector3): boolean
	local d = p - b.center
	return math.abs(d.X) <= b.size.X / 2 and math.abs(d.Y) <= b.size.Y / 2 and math.abs(d.Z) <= b.size.Z / 2
end

return LobbyBuilder
