--!strict
-- Builds the lobby hall: a warm wooden map room with two queue booths and a leaderboard wall.
--
--   TALK booth (left)    walk in to find a game where players talk (voice and chat)
--   SILENT booth (right) walk in to find a game with no talking, only orders
--   Leaderboard wall     top players this week and of all time
--
-- Everything is plain parts, so it loads instantly and needs no assets. Returns the model,
-- the booth zones (centre and size, for Lobby.server's who-is-inside check) and the text
-- labels the lobby updates.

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

local WOOD = Color3.fromRGB(122, 84, 52)
local WOOD_DARK = Color3.fromRGB(78, 52, 33)
local WOOD_LIGHT = Color3.fromRGB(164, 120, 78)
local BRASS = Color3.fromRGB(214, 172, 92)
local PAPER = Color3.fromRGB(240, 226, 196)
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

local function lamp(parent: Instance, at: Vector3)
	local shade = part(parent, {
		Name = "Lamp",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(2.4, 2.4, 2.4),
		Position = at,
		Color = Color3.fromRGB(255, 214, 150),
		Material = Enum.Material.Neon,
		CanCollide = false,
	})
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 196, 130)
	light.Range = 34
	light.Brightness = 1.6
	light.Shadows = true
	light.Parent = shade
	part(parent, {
		Name = "Chain",
		Size = Vector3.new(0.2, 6, 0.2),
		Position = at + Vector3.new(0, 4.2, 0),
		Color = BRASS,
		Material = Enum.Material.Metal,
		CanCollide = false,
	})
end

-- A booth: an open-fronted wooden alcove with a glowing floor pad and a big sign.
local function booth(model: Model, id: string, queue: string, x: number, z: number, color: Color3, title: string, blurb: string): BoothParts
	local folder = Instance.new("Model")
	folder.Name = id
	folder.Parent = model
	local w, d, h = 16, 14, 13
	local pad = part(folder, {
		Name = "Pad",
		Size = Vector3.new(w - 2, 0.3, d - 2),
		Position = Vector3.new(x, 0.15, z),
		Color = color,
		Material = Enum.Material.Neon,
		Transparency = 0.35,
		CanCollide = false,
	})
	part(folder, { Name = "Floor", Size = Vector3.new(w, 0.2, d), Position = Vector3.new(x, 0.05, z), Color = WOOD_DARK, Material = Enum.Material.WoodPlanks })
	-- back and side walls
	part(folder, { Name = "Back", Size = Vector3.new(w, h, 1), Position = Vector3.new(x, h / 2, z - d / 2), Color = WOOD, Material = Enum.Material.Wood })
	part(folder, { Name = "Left", Size = Vector3.new(1, h, d), Position = Vector3.new(x - w / 2, h / 2, z), Color = WOOD, Material = Enum.Material.Wood })
	part(folder, { Name = "Right", Size = Vector3.new(1, h, d), Position = Vector3.new(x + w / 2, h / 2, z), Color = WOOD, Material = Enum.Material.Wood })
	part(folder, { Name = "Roof", Size = Vector3.new(w + 2, 1, d + 2), Position = Vector3.new(x, h + 0.5, z), Color = WOOD_DARK, Material = Enum.Material.Wood })
	-- trim posts at the open front
	for _, side in { -1, 1 } do
		part(folder, { Name = "Post", Size = Vector3.new(1.4, h, 1.4), Position = Vector3.new(x + side * w / 2, h / 2, z + d / 2), Color = WOOD_LIGHT, Material = Enum.Material.Wood })
	end
	-- sign over the opening, facing the hall
	local sign = part(folder, {
		Name = "Sign",
		Size = Vector3.new(w + 1, 4.6, 0.6),
		Position = Vector3.new(x, h + 3.4, z + d / 2),
		Color = WOOD_DARK,
		Material = Enum.Material.Wood,
	})
	local g = surface(sign, Enum.NormalId.Back, 30)
	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundColor3 = color
	frame.BackgroundTransparency = 0.1
	frame.Parent = g
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 18)
	corner.Parent = frame
	label(frame, title, { Size = UDim2.fromScale(1, 0.62), Position = UDim2.fromScale(0, 0.04) })
	label(frame, blurb, { Font = Enum.Font.GothamBold, Size = UDim2.fromScale(0.92, 0.3), Position = UDim2.fromScale(0.04, 0.64) })
	-- status board on the back wall, inside the booth
	local board = part(folder, {
		Name = "Status",
		Size = Vector3.new(w - 4, 5, 0.3),
		Position = Vector3.new(x, 6.5, z - d / 2 + 0.7),
		Color = Color3.fromRGB(30, 26, 22),
		Material = Enum.Material.SmoothPlastic,
	})
	local sg = surface(board, Enum.NormalId.Back, 30)
	local countLabel = label(sg, "0 / 5", { Size = UDim2.fromScale(1, 0.55), TextColor3 = color })
	local statusLabel = label(sg, "Walk in to play", { Font = Enum.Font.GothamBold, Size = UDim2.fromScale(0.94, 0.38), Position = UDim2.fromScale(0.03, 0.58) })
	-- the same status above the sign, so people in the hall see it too
	local over = part(folder, {
		Name = "Over",
		Size = Vector3.new(w - 4, 2.2, 0.3),
		Position = Vector3.new(x, h + 6.9, z + d / 2),
		Transparency = 1,
		CanCollide = false,
	})
	local og = surface(over, Enum.NormalId.Back, 30)
	local overLabel = label(og, "Walk in to play", { Font = Enum.Font.GothamBold, TextColor3 = PAPER })
	statusLabel:GetPropertyChangedSignal("Text"):Connect(function()
		overLabel.Text = countLabel.Text .. "  ·  " .. statusLabel.Text
	end)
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

function LobbyBuilder.build(): Built
	local old = workspace:FindFirstChild("PactfallLobby")
	if old then
		old:Destroy()
	end
	local model = Instance.new("Model")
	model.Name = "PactfallLobby"

	local W, D, H = 96, 76, 26
	-- floor, walls, ceiling beams
	part(model, { Name = "Floor", Size = Vector3.new(W, 1, D), Position = Vector3.new(0, -0.45, 0), Color = WOOD, Material = Enum.Material.WoodPlanks })
	part(model, { Name = "Rug", Size = Vector3.new(30, 0.12, 22), Position = Vector3.new(0, 0.06, 8), Color = Color3.fromRGB(120, 36, 40), Material = Enum.Material.Fabric, CanCollide = false })
	part(model, { Name = "RugBorder", Size = Vector3.new(32, 0.1, 24), Position = Vector3.new(0, 0.04, 8), Color = BRASS, Material = Enum.Material.Fabric, CanCollide = false })
	for _, wall in {
		{ Vector3.new(W, H, 2), Vector3.new(0, H / 2, -D / 2) },
		{ Vector3.new(W, H, 2), Vector3.new(0, H / 2, D / 2) },
		{ Vector3.new(2, H, D), Vector3.new(-W / 2, H / 2, 0) },
		{ Vector3.new(2, H, D), Vector3.new(W / 2, H / 2, 0) },
	} do
		part(model, { Name = "Wall", Size = wall[1], Position = wall[2], Color = WOOD_DARK, Material = Enum.Material.Wood })
	end
	-- wainscot band
	for _, band in {
		{ Vector3.new(W - 2, 1, 0.4), Vector3.new(0, 4, -D / 2 + 1.2) },
		{ Vector3.new(W - 2, 1, 0.4), Vector3.new(0, 4, D / 2 - 1.2) },
		{ Vector3.new(0.4, 1, D - 2), Vector3.new(-W / 2 + 1.2, 4, 0) },
		{ Vector3.new(0.4, 1, D - 2), Vector3.new(W / 2 - 1.2, 4, 0) },
	} do
		part(model, { Name = "Trim", Size = band[1], Position = band[2], Color = BRASS, Material = Enum.Material.Metal })
	end
	part(model, { Name = "Ceiling", Size = Vector3.new(W, 1, D), Position = Vector3.new(0, H + 0.5, 0), Color = WOOD_DARK, Material = Enum.Material.Wood })
	for i = -2, 2 do
		part(model, { Name = "Beam", Size = Vector3.new(2, 2, D - 2), Position = Vector3.new(i * 18, H - 1, 0), Color = WOOD_LIGHT, Material = Enum.Material.Wood })
	end
	for _, at in { Vector3.new(-18, H - 7, 10), Vector3.new(18, H - 7, 10), Vector3.new(-18, H - 7, -14), Vector3.new(18, H - 7, -14), Vector3.new(0, H - 7, -2) } do
		lamp(model, at)
	end

	-- a big old map table in the middle (decor, sets the mood)
	part(model, { Name = "TableTop", Size = Vector3.new(14, 1, 9), Position = Vector3.new(0, 3.6, 8), Color = WOOD_LIGHT, Material = Enum.Material.Wood })
	part(model, { Name = "TableMap", Size = Vector3.new(12.4, 0.1, 7.4), Position = Vector3.new(0, 4.15, 8), Color = Color3.fromRGB(214, 196, 150), Material = Enum.Material.Fabric })
	for _, c in { Vector3.new(-6, 1.6, 4.5), Vector3.new(6, 1.6, 4.5), Vector3.new(-6, 1.6, 11.5), Vector3.new(6, 1.6, 11.5) } do
		part(model, { Name = "TableLeg", Size = Vector3.new(1, 3.2, 1), Position = c, Color = WOOD_DARK, Material = Enum.Material.Wood })
	end

	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "LobbySpawn"
	spawn.Anchored = true
	spawn.Size = Vector3.new(10, 0.4, 6)
	spawn.Position = Vector3.new(0, 0.2, 26)
	spawn.Color = WOOD_LIGHT
	spawn.Material = Enum.Material.WoodPlanks
	spawn.Duration = 0
	spawn.Parent = model

	local booths = {
		booth(model, "Talk", "press", -26, -26, TALK, "TALK", "Make deals out loud: voice and chat"),
		booth(model, "Silent", "gunboat", 26, -26, SILENT, "SILENT", "No talking. Just your orders."),
	}

	-- leaderboard on the back wall between the booths
	local board = part(model, {
		Name = "Leaderboard",
		Size = Vector3.new(22, 16, 0.6),
		Position = Vector3.new(0, 11, -D / 2 + 1.4),
		Color = Color3.fromRGB(34, 28, 22),
		Material = Enum.Material.SmoothPlastic,
	})
	part(model, { Name = "BoardFrame", Size = Vector3.new(23.4, 17.4, 0.4), Position = Vector3.new(0, 11, -D / 2 + 1.1), Color = BRASS, Material = Enum.Material.Metal })
	local lg = surface(board, Enum.NormalId.Back, 24)
	local list = Instance.new("Frame")
	list.BackgroundTransparency = 1
	list.Size = UDim2.fromScale(1, 1)
	list.Parent = lg
	local boardTitle = label(list, "🏅 TOP COMMANDERS", { Size = UDim2.fromScale(1, 0.13), TextColor3 = BRASS })
	local rows = {}
	for i = 1, 10 do
		table.insert(rows, label(list, "", {
			Font = Enum.Font.GothamBold,
			TextXAlignment = Enum.TextXAlignment.Left,
			Size = UDim2.fromScale(0.86, 0.075),
			Position = UDim2.fromScale(0.07, 0.15 + (i - 1) * 0.083),
		}))
	end

	-- welcome sign above the spawn, facing into the hall
	local welcome = part(model, {
		Name = "Welcome",
		Size = Vector3.new(30, 5, 0.6),
		Position = Vector3.new(0, 15, D / 2 - 1.4),
		Color = WOOD_DARK,
		Material = Enum.Material.Wood,
	})
	local wg = surface(welcome, Enum.NormalId.Front, 24)
	label(wg, "PACTFALL  ·  walk into a booth to play", { TextColor3 = BRASS })

	model.Parent = workspace
	return { model = model, spawn = spawn, booths = booths, boardRows = rows, boardTitle = boardTitle }
end

-- Whether a point is inside a booth zone.
function LobbyBuilder.inside(b: BoothParts, p: Vector3): boolean
	local d = p - b.center
	return math.abs(d.X) <= b.size.X / 2 and math.abs(d.Y) <= b.size.Y / 2 and math.abs(d.Z) <= b.size.Z / 2
end

return LobbyBuilder
