--!strict
-- Draws the board in 3D on the client: province shapes (from map geometry, or round tiles
-- when a map has none), borders, labels, stronghold markers, units and order arrows.

local BoardView = {}
BoardView.__index = BoardView

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Figures = require(Shared:WaitForChild("Figures"))

local LAND_Y, SEA_Y = 1.0, 0.0
-- The camera looks straight down, so figures and forts lean back toward it (top toward the
-- top of the screen) like standees; a fleet leans less.
local function leaned(pos: Vector3, lean: number, yaw: number): CFrame
	return CFrame.new(pos) * CFrame.Angles(-lean, 0, 0) * CFrame.Angles(0, yaw, 0)
end
local THICK = 1.0

local SEA_COLOR = Color3.fromRGB(56, 132, 196)
local LAND_COLOR = Color3.fromRGB(236, 220, 172)
local BORDER_COLOR = Color3.fromRGB(46, 36, 26)
local SEA_BORDER_COLOR = Color3.fromRGB(130, 186, 232)

-- A gentle per-province shade so neighbouring provinces read apart.
local function shade(base: Color3, id: string, amount: number): Color3
	local h = 0
	for i = 1, #id do
		h = (h * 31 + string.byte(id, i)) % 1000
	end
	local t = (h / 1000 - 0.5) * amount
	return if t > 0 then base:Lerp(Color3.new(1, 1, 1), t) else base:Lerp(Color3.new(0, 0, 0), -t)
end

local function wedge(parent: Instance, color: Color3, province: string): WedgePart
	local w = Instance.new("WedgePart")
	w.Anchored = true
	w.CanCollide = false
	w.CastShadow = false
	w.TopSurface = Enum.SurfaceType.Smooth
	w.BottomSurface = Enum.SurfaceType.Smooth
	w.Material = Enum.Material.SmoothPlastic
	w.Color = color
	w:SetAttribute("Province", province)
	w.Parent = parent
	return w
end

-- Classic two-wedge triangle fill.
local function triangle(parent: Instance, a: Vector3, b: Vector3, c: Vector3, color: Color3, province: string, thick: number?): { BasePart }
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local cross = ac:Cross(ab)
	if cross.Magnitude < 1e-4 or bc.Magnitude < 1e-4 then
		return {}
	end
	local right = cross.Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	if height < 0.02 then
		return {}
	end
	local w1 = wedge(parent, color, province)
	w1.Size = Vector3.new(thick or THICK, height, math.abs(ab:Dot(back)))
	w1.CFrame = CFrame.fromMatrix((a + b) / 2, right, up, back)
	local w2 = wedge(parent, color, province)
	w2.Size = Vector3.new(thick or THICK, height, math.abs(ac:Dot(back)))
	w2.CFrame = CFrame.fromMatrix((a + c) / 2, -right, up, -back)
	return { w1, w2 }
end

local function bar(parent: Instance, a: Vector3, b: Vector3, width: number, color: Color3, material: Enum.Material?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CastShadow = false
	p.Material = material or Enum.Material.SmoothPlastic
	p.Color = color
	local len = (b - a).Magnitude
	p.Size = Vector3.new(width, width * 0.5, len + width * 0.5)
	p.CFrame = CFrame.lookAt((a + b) / 2, b)
	p.Parent = parent
	return p
end

local ROCK = Color3.fromRGB(150, 136, 118)
local ROCK_DARK = Color3.fromRGB(116, 106, 96)
local SNOW = Color3.fromRGB(246, 246, 250)
local MASSIF = Color3.fromRGB(132, 132, 136) -- impassable ground: plain grey, one mountain on top

-- A small mountain range of radius r on a province corner (y is the ground level): a cluster
-- of eight-sided peaks with lit and shaded faces, snow caps and a scree base.
-- A "ridge" peak is one of many packed over a massif: no scree disc, since rock is already there.
function BoardView.peak(parent: Instance, at: Vector3, r: number, islet: boolean, ridge: boolean?)
	local m = Instance.new("Model")
	m.Name = "Peak"
	local SIDES = 8
	local function cone(base: Vector3, radius: number, height: number, color: Color3, twist: number)
		local apex = base + Vector3.new(0, height, 0)
		local pts = {}
		for i = 0, SIDES - 1 do
			local a = twist + i / SIDES * math.pi * 2
			-- a little irregular, like real rock
			local k = 1 + 0.12 * math.sin(i * 2.7 + twist * 5)
			table.insert(pts, base + Vector3.new(math.cos(a) * radius * k, 0, math.sin(a) * radius * k))
		end
		for i = 1, SIDES do
			-- faces toward the camera side (+Z) and the sun are lighter
			local mid = (pts[i] + pts[i % SIDES + 1]) / 2 - base
			local light = 0.5 + 0.5 * (mid.Unit:Dot(Vector3.new(0.5, 0, 0.85)))
			local c = color:Lerp(Color3.new(0, 0, 0), 0.28 * (1 - light))
			for _, w in triangle(m, pts[i], pts[i % SIDES + 1], apex, c, "", 0.15) do
				w:SetAttribute("Province", nil)
				w.CanQuery = false
			end
		end
		return apex
	end
	local top = at.Y + THICK / 2
	-- fill the hole in the provinces: scree (or a sandy islet at sea)
	local disc = Instance.new("Part")
	disc.Shape = Enum.PartType.Cylinder
	disc.Anchored, disc.CanCollide, disc.CanQuery, disc.CastShadow = true, false, false, false
	disc.Material = Enum.Material.SmoothPlastic
	disc.Color = if islet then Color3.fromRGB(222, 200, 150) else Color3.fromRGB(150, 140, 120)
	disc.Size = Vector3.new(THICK + 0.1, r * 2 + 0.8, r * 2 + 0.8)
	disc.CFrame = CFrame.new(at.X, at.Y + 0.05, at.Z) * CFrame.Angles(0, 0, math.rad(90))
	disc.Parent = if ridge then nil else m
	local base = Vector3.new(at.X, top, at.Z)
	local h = r * 1.9
	local seed = at.X * 0.37 + at.Z * 0.11
	-- two foothills, then the main peak with a snow cap
	cone(base + Vector3.new(r * 0.45, 0, r * 0.3), r * 0.62, h * 0.55, ROCK, seed)
	cone(base + Vector3.new(-r * 0.5, 0, r * 0.15), r * 0.58, h * 0.65, ROCK_DARK, seed + 1)
	local apex = cone(base + Vector3.new(r * 0.05, 0, -r * 0.2), r * 0.85, h, ROCK, seed + 2)
	cone(apex - Vector3.new(0, h * 0.32, 0), r * 0.85 * 0.34, h * 0.32 + 0.05, SNOW, seed + 2)
	m.Parent = parent
end

export type View = typeof(setmetatable(
	{} :: {
		map: any,
		root: Model,
		parts: { [string]: { BasePart } },
		baseColor: { [string]: Color3 },
		unitFolder: Folder,
		pieces: { [string]: Model },
		arrowFolder: Folder,
		centers: { [string]: Vector3 },
		markers: { [string]: BasePart },
		plinths: { [string]: BasePart },
		forts: { [string]: Model },
		pieceScale: number,
		far: boolean,
		disbanding: { [string]: boolean },
	},
	BoardView
))

-- A big red cross over a unit marked to be disbanded.
function BoardView.crossOut(piece: Model)
	local root = piece.PrimaryPart
	if root == nil then
		return
	end
	for _, a in { 45, -45 } do
		local q = Instance.new("Part")
		q.Name = "Disband"
		q.Anchored, q.CanCollide, q.CanQuery, q.CastShadow = true, false, false, false
		q.Material = Enum.Material.SmoothPlastic
		q.Color = Color3.fromRGB(220, 50, 50)
		q.Size = Vector3.new(1.3, 0.3, 10)
		q.CFrame = root.CFrame * CFrame.new(0, 2.1, 0) * CFrame.Angles(0, math.rad(a), 0)
		q.Parent = piece
	end
end

-- Units marked to be disbanded this round get a red cross.
function BoardView.setDisbands(self: View, set: { [string]: boolean })
	self.disbanding = table.clone(set)
	for at, piece in self.pieces do
		local has = piece:FindFirstChild("Disband") ~= nil
		if set[at] and not has then
			BoardView.crossOut(piece)
		elseif not set[at] and has then
			for _, q in piece:GetChildren() do
				if q.Name == "Disband" then
					q:Destroy()
				end
			end
		end
	end
end

function BoardView.new(map: any, geometry: any?, factionColors: { [string]: Color3 }): View
	local root = Instance.new("Model")
	root.Name = "PactfallBoard"
	local self = setmetatable({
		map = map,
		root = root,
		parts = {},
		baseColor = {},
		unitFolder = Instance.new("Folder"),
		pieces = {} :: { [string]: Model },
		arrowFolder = Instance.new("Folder"),
		centers = {},
		markers = {},
		plinths = {} :: { [string]: BasePart },
		forts = {} :: { [string]: Model },
		pieceScale = 1,
		far = false,
		disbanding = {} :: { [string]: boolean },
	}, BoardView)
	self.unitFolder.Name = "Units"
	self.unitFolder.Parent = root
	self.arrowFolder.Name = "Orders"
	self.arrowFolder.Parent = root

	local shapes = Instance.new("Folder")
	shapes.Name = "Provinces"
	shapes.Parent = root
	local borders = Instance.new("Folder")
	borders.Name = "Borders"
	borders.Parent = root

	-- With no geometry, spread positions to a sensible board size.
	local scale = 1
	if geometry == nil then
		local maxAbs = 1
		for _, p in map.provinces do
			maxAbs = math.max(maxAbs, math.abs(p.pos.x), math.abs(p.pos.y))
		end
		scale = 120 / maxAbs
	end

	local built = 0
	for id, p in map.provinces do
		local y = if p.kind == "sea" then SEA_Y else LAND_Y
		local color = shade(if p.kind == "sea" then SEA_COLOR else LAND_COLOR, id, if p.kind == "sea" then 0.12 else 0.22)
		local folder = Instance.new("Model")
		folder.Name = id
		folder.Parent = shapes
		local list: { BasePart } = {}
		local g = geometry and geometry[id]
		if g then
			local t = g.tris
			for i = 1, #t, 6 do
				for _, w in triangle(folder, Vector3.new(t[i], y, t[i + 1]), Vector3.new(t[i + 2], y, t[i + 3]), Vector3.new(t[i + 4], y, t[i + 5]), color, id) do
					table.insert(list, w)
				end
			end
			for _, ring in g.rings do
				for i = 1, #ring - 3, 2 do
					-- land borders are thick dark lines so neighbours read apart from any angle
					local edge = bar(borders, Vector3.new(ring[i], y + THICK / 2 + 0.05, ring[i + 1]), Vector3.new(ring[i + 2], y + THICK / 2 + 0.05, ring[i + 3]),
						if p.kind == "sea" then 0.25 else 0.85, if p.kind == "sea" then SEA_BORDER_COLOR else BORDER_COLOR)
					if p.kind == "sea" then
						edge.Transparency = 0.5
					end
				end
			end
			self.centers[id] = Vector3.new(p.pos.x, y + THICK / 2, p.pos.y)
		else
			local c = Vector3.new(p.pos.x * scale, y, p.pos.y * scale)
			local disc = Instance.new("Part")
			disc.Shape = Enum.PartType.Cylinder
			disc.Anchored = true
			disc.Size = Vector3.new(THICK, 14, 14)
			disc.CFrame = CFrame.new(c) * CFrame.Angles(0, 0, math.rad(90))
			disc.Color = color
			disc.Material = Enum.Material.SmoothPlastic
			disc:SetAttribute("Province", id)
			disc.Parent = folder
			table.insert(list, disc)
			self.centers[id] = c + Vector3.new(0, THICK / 2, 0)
		end
		self.parts[id] = list
		self.baseColor[id] = color
		built += #list
	end

	-- Surf along every coast, so land and sea meet with a soft white edge
	if geometry and geometry._coasts then
		local surf = Color3.fromRGB(226, 244, 252)
		for _, line in geometry._coasts do
			for i = 1, #line - 3, 2 do
				local e = bar(borders, Vector3.new(line[i], SEA_Y + THICK / 2 + 0.03, line[i + 1]), Vector3.new(line[i + 2], SEA_Y + THICK / 2 + 0.03, line[i + 3]), 2.6, surf)
				e.Transparency = 0.35
			end
		end
	end

	-- Impassable massifs: rocky ground no province covers, ringed like a border.
	if geometry and geometry._mountains then
		local massif = Instance.new("Model")
		massif.Name = "Mountains"
		massif.Parent = borders
		for _, m in geometry._mountains do
			local t = m.tris
			for i = 1, #t, 6 do
				for _, w in triangle(massif, Vector3.new(t[i], LAND_Y, t[i + 1]), Vector3.new(t[i + 2], LAND_Y, t[i + 3]), Vector3.new(t[i + 4], LAND_Y, t[i + 5]), MASSIF, "") do
					w.CanQuery = false
					w.Material = Enum.Material.SmoothPlastic
					w:SetAttribute("Province", nil)
				end
			end
			for _, ring in m.rings or {} do
				for i = 1, #ring - 3, 2 do
					bar(borders, Vector3.new(ring[i], LAND_Y + THICK / 2 + 0.05, ring[i + 1]), Vector3.new(ring[i + 2], LAND_Y + THICK / 2 + 0.05, ring[i + 3]), 0.85, BORDER_COLOR)
				end
			end
		end
	end

	-- Corner peaks: where two provinces that aren't neighbours meet at a point, a little
	-- mountain (or a rocky islet at sea) sits on the corner so nobody reads them as touching.
	if geometry and geometry._features then
		for _, f in geometry._features do
			BoardView.peak(borders, Vector3.new(f.x, if f.kind == "islet" then SEA_Y else LAND_Y, f.z), f.r, f.kind == "islet", f.kind == "ridge")
		end
	end

	if geometry == nil then
		local done: { [string]: boolean } = {}
		for a, adj in map.armyAdj do
			for b in adj do
				local key = if a < b then a .. b else b .. a
				if not done[key] then
					done[key] = true
					bar(borders, self.centers[a], self.centers[b], 0.4, Color3.fromRGB(120, 100, 70))
				end
			end
		end
		for a, adj in map.fleetAdj do
			for b in adj do
				local key = if a < b then a .. b else b .. a
				if not done[key] then
					done[key] = true
					bar(borders, self.centers[a], self.centers[b], 0.4, Color3.fromRGB(90, 130, 190))
				end
			end
		end
	end

	-- Labels (sized in studs, so they scale with zoom) and stronghold forts.
	for id, p in map.provinces do
		local anchor = Instance.new("Part")
		anchor.Name = id .. "_Label"
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.Transparency = 1
		anchor.Size = Vector3.new(1, 1, 1)
		-- generated maps say where the name fits when the default spot would spill over a border
		anchor.Position = if p.labelAt and geometry
			then Vector3.new(p.labelAt.x, self.centers[id].Y + 0.6, p.labelAt.y)
			else self.centers[id] + Vector3.new(0, 0.6, 5.8)
		anchor.Parent = borders
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.new(14, 0, 2.2, 0)
		gui.MaxDistance = 400
		gui.LightInfluence = 0
		gui.Parent = anchor
		local text = Instance.new("TextLabel")
		text.Size = UDim2.fromScale(1, 1)
		text.BackgroundTransparency = 1
		text.Font = if p.kind == "sea" then Enum.Font.BuilderSansBold else Enum.Font.BuilderSansExtraBold
		text.TextScaled = true
		text.Text = if p.kind == "sea" then string.upper(p.name or id) else (p.name or id)
		text.TextColor3 = if p.kind == "sea" then Color3.fromRGB(240, 248, 255) else Color3.fromRGB(44, 34, 24)
		text.TextStrokeColor3 = if p.kind == "sea" then Color3.fromRGB(24, 70, 120) else Color3.fromRGB(240, 230, 205)
		text.TextStrokeTransparency = 0.4
		text.TextTransparency = if p.kind == "sea" then 0.15 else 0
		text.Parent = gui
		if p.stronghold then
			-- printed on the map: a disc ringed in the owner's colour with a castle on it
			local fortPos = if p.fortAt and geometry
				then Vector3.new(p.fortAt.x, self.centers[id].Y, p.fortAt.y)
				else self.centers[id] + Vector3.new(-7.4, 0, -5.2)
			local fort, ringPart = Figures.mapFort(fortPos, 3.6)
			fort.Name = id .. "_Stronghold"
			fort.Parent = borders
			self.plinths[id] = ringPart
			self.forts[id] = fort
		end
	end
	BoardView.buildRoom(self)
	print("[Pactfall] board built:", built, "province parts")
	return self
end

-- The board sits on a big war table in a dark-panelled room, so it never floats in the sky.
-- Client-only scenery; nothing in it casts shadows (the sun still lights the board).
function BoardView.buildRoom(self: View)
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
	for _, list in self.parts do
		for _, q in list do
			local p = q.Position
			minX, maxX = math.min(minX, p.X), math.max(maxX, p.X)
			minZ, maxZ = math.min(minZ, p.Z), math.max(maxZ, p.Z)
		end
	end
	if minX == math.huge then
		return
	end
	local cx, cz = (minX + maxX) / 2, (minZ + maxZ) / 2
	local w, d = maxX - minX + 36, maxZ - minZ + 36
	local room = Instance.new("Model")
	room.Name = "MapRoom"
	local function block(size: Vector3, pos: Vector3, color: Color3, material: Enum.Material?): Part
		local q = Instance.new("Part")
		q.Anchored, q.CanCollide, q.CanQuery, q.CastShadow = true, false, false, false
		q.Size = size
		q.Position = pos
		q.Color = color
		q.Material = material or Enum.Material.SmoothPlastic
		q.TopSurface, q.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		q.Parent = room
		return q
	end
	local WOOD_TOP = Color3.fromRGB(120, 78, 46)
	local WOOD_DARK = Color3.fromRGB(70, 44, 28)
	local BRASS = Color3.fromRGB(214, 170, 82)
	local topY = SEA_Y - THICK / 2 -- table surface, just under the seas
	block(Vector3.new(w, 4, d), Vector3.new(cx, topY - 2, cz), WOOD_TOP, Enum.Material.Wood)
	-- raised rim with a brass strip
	for _, e in { { 0, -1, w + 6, 6 }, { 0, 1, w + 6, 6 }, { -1, 0, 6, d + 6 }, { 1, 0, 6, d + 6 } } do
		local pos = Vector3.new(cx + e[1] * (w / 2 + 3), topY + 0.5, cz + e[2] * (d / 2 + 3))
		block(Vector3.new(e[3], 6, e[4]), pos - Vector3.new(0, 2.5, 0), WOOD_DARK, Enum.Material.Wood)
		block(Vector3.new(e[3] + 0.2, 0.6, e[4] + 0.2), pos + Vector3.new(0, 0.3, 0), BRASS, Enum.Material.Metal)
	end
	-- legs and floor
	local floorY = topY - 70
	for _, c in { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
		block(Vector3.new(14, 66, 14), Vector3.new(cx + c[1] * (w / 2 - 10), topY - 37, cz + c[2] * (d / 2 - 10)), WOOD_DARK, Enum.Material.Wood)
	end
	local R = 760
	block(Vector3.new(R * 2, 2, R * 2), Vector3.new(cx, floorY - 1, cz), Color3.fromRGB(110, 28, 34), Enum.Material.Fabric)
	-- panelled walls and a dark ceiling, so the horizon is a room, not the sky
	local H = 520
	for _, e in { { 0, -1, R * 2, 4 }, { 0, 1, R * 2, 4 }, { -1, 0, 4, R * 2 }, { 1, 0, 4, R * 2 } } do
		local pos = Vector3.new(cx + e[1] * R, floorY + H / 2, cz + e[2] * R)
		block(Vector3.new(e[3], H, e[4]), pos, Color3.fromRGB(58, 40, 30), Enum.Material.WoodPlanks)
		-- a brass picture rail and a dado rail
		block(Vector3.new(e[3] + 1, 4, e[4] + 1), Vector3.new(pos.X, floorY + 60, pos.Z), BRASS, Enum.Material.Metal)
		block(Vector3.new(e[3] + 1, 3, e[4] + 1), Vector3.new(pos.X, floorY + 220, pos.Z), BRASS, Enum.Material.Metal)
	end
	block(Vector3.new(R * 2, 4, R * 2), Vector3.new(cx, floorY + H, cz), Color3.fromRGB(34, 28, 26), Enum.Material.WoodPlanks)
	room.Parent = self.root
end

-- Units grow a little as the camera pulls back, so they stay readable over the whole board.
function BoardView.setPieceScale(self: View, k: number)
	if math.abs(k - self.pieceScale) < 0.04 then
		return
	end
	self.pieceScale = k
	for _, piece in self.pieces do
		local base = piece:GetAttribute("BaseScale")
		piece:ScaleTo((if type(base) == "number" then base else 1) * k)
	end
end

function BoardView.setOwners(self: View, owners: { [string]: string }, factionColors: { [string]: Color3 })
	for id, p in self.map.provinces do
		if p.kind ~= "sea" then
			local owner = owners[id]
			local color = LAND_COLOR
			if owner and factionColors[owner] then
				color = LAND_COLOR:Lerp(factionColors[owner], 0.55)
			end
			self.baseColor[id] = color
		end
		local cloth = self.markers[id]
		local ownerColor = if owners[id] then factionColors[owners[id]] else nil
		if cloth then
			cloth.Color = ownerColor or Color3.fromRGB(236, 232, 222)
		end
		local fort = self.forts[id]
		if fort and fort:GetAttribute("Owner") ~= (owners[id] or "") then
			-- the owner's flag fills the frame; neutral forts show a little castle
			fort:SetAttribute("Owner", owners[id] or "")
			Figures.setMapFortOwner(fort, owners[id], ownerColor)
		end
	end
end

-- Highlight a set of provinces (and a selected one) on top of their base colours.
function BoardView.highlight(self: View, set: { [string]: boolean }, selected: string?)
	for id, list in self.parts do
		local color = self.baseColor[id]
		if id == selected then
			color = color:Lerp(Color3.fromRGB(255, 240, 120), 0.7)
		elseif set[id] then
			color = color:Lerp(Color3.new(1, 1, 1), 0.35)
		end
		for _, part in list do
			part.Color = color
		end
	end
end

-- Units with ghost = true (hidden builds not yet placed) are drawn see-through.
-- far = true shows tokens and hides the figures; false the other way round.
function BoardView.setFar(self: View, far: boolean)
	-- tokens are the style at every zoom now; kept so callers needn't change
	self.far = far
end

function BoardView.setUnits(self: View, units: { [string]: { faction: string, kind: string, ghost: boolean? } }, factionColors: { [string]: Color3 })
	self.unitFolder:ClearAllChildren()
	self.pieces = {}
	for at, u in units do
		local c = self.centers[at]
		if c == nil then
			continue
		end
		local color = factionColors[u.faction] or Color3.new(1, 1, 1)
		local piece = Figures.token(u.kind, color, c, u.ghost)
		piece.Name = at
		piece:SetAttribute("BaseScale", 1)
		piece:ScaleTo(self.pieceScale)
		piece:SetAttribute("Yaw", 0)
		piece:SetAttribute("Lean", 0)
		piece:SetAttribute("NoTurn", true)
		if u.ghost then
			local tag = Instance.new("BillboardGui")
			tag.Name = "NewTag"
			tag.Size = UDim2.new(4.4, 0, 1.8, 0)
			tag.StudsOffsetWorldSpace = Vector3.new(0, 3, -5.6)
			tag.LightInfluence = 0
			tag.AlwaysOnTop = true
			tag.Parent = piece.PrimaryPart or piece
			local pill = Instance.new("TextLabel")
			pill.Size = UDim2.fromScale(1, 1)
			pill.BackgroundColor3 = Color3.fromRGB(255, 206, 64)
			pill.TextColor3 = Color3.fromRGB(60, 36, 10)
			pill.Font = Enum.Font.BuilderSansExtraBold
			pill.TextScaled = true
			pill.Text = "NEW"
			pill.Parent = tag
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0.5, 0)
			corner.Parent = pill
			local stroke = Instance.new("UIStroke")
			stroke.Thickness = 2
			stroke.Color = Color3.fromRGB(255, 255, 255)
			stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			stroke.Parent = pill
		end
		if self.disbanding[at] then
			BoardView.crossOut(piece)
		end
		piece.Parent = self.unitFolder
		self.pieces[at] = piece
	end
end

local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")

-- Playback: slide the unit drawn at `from` (as of the last setUnits) to `to`.
-- With `bounce`, the unit only gets partway, staggers and walks back home (a failed move).
function BoardView.animateMove(self: View, from: string, to: string, seconds: number, bounce: boolean?)
	local piece = self.pieces[from]
	local a, b = self.centers[from], self.centers[to]
	if piece == nil or a == nil or b == nil then
		return
	end
	-- Walk: the piece turns to face where it's going, strides there (legs and arm swinging,
	-- a little bob each step), then turns back to face the camera.
	local start = piece:GetPivot()
	local delta = b - a
	local flat = Vector3.new(delta.X, 0, delta.Z)
	local face = if flat.Magnitude > 0.01 then math.atan2(-flat.X, -flat.Z) else 0
	local rest = piece:GetAttribute("Yaw") :: number? or 0
	if piece:GetAttribute("NoTurn") then
		face = rest
	end
	local lean = piece:GetAttribute("Lean") :: number? or 0
	local limbs: { { part: BasePart, rel: CFrame, hinge: Vector3, swing: number } } = {}
	for _, q in piece:GetDescendants() do
		if q:IsA("BasePart") then
			local swing = q:GetAttribute("Swing")
			local hinge = q:GetAttribute("Hinge")
			if type(swing) == "number" and typeof(hinge) == "Vector3" then
				table.insert(limbs, { part = q, rel = start:ToObjectSpace(q.CFrame), hinge = hinge, swing = swing })
			end
		end
	end
	local function turn(from: number, to: number, t: number): number
		local d = (to - from + math.pi) % (2 * math.pi) - math.pi
		return from + d * t
	end
	local steps = math.max(3, math.floor(flat.Magnitude / 4))
	local t0 = os.clock()
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		if piece.Parent == nil then
			conn:Disconnect()
			return
		end
		local t = math.clamp((os.clock() - t0) / seconds, 0, 1)
		-- 0-15% turn toward the target, 15-85% walk, 85-100% turn back
		local walk = math.clamp((t - 0.15) / 0.7, 0, 1)
		local yaw: number
		if t < 0.15 then
			yaw = turn(rest, face, t / 0.15)
		elseif t > 0.85 then
			yaw = turn(face, rest, (t - 0.85) / 0.15)
		else
			yaw = face
		end
		local phase = walk * steps * math.pi
		local striding = walk > 0 and walk < 1
		local bob = if striding then math.abs(math.sin(phase)) * 0.45 else 0
		local along = walk
		local shake = Vector3.zero
		if bounce then
			-- out to the border, a jolt, and back
			along = if walk < 0.5 then walk / 0.5 * 0.42 else (1 - walk) / 0.5 * 0.42
			if walk > 0.42 and walk < 0.58 then
				local k = math.sin((walk - 0.42) / 0.16 * math.pi)
				shake = Vector3.new(math.sin(os.clock() * 60), 0.6, math.cos(os.clock() * 55)) * 0.5 * k
			end
			if walk >= 0.5 and t <= 0.85 then
				yaw = face -- backs off still facing the fight
			end
		end
		local pos = start.Position + delta * along + Vector3.new(0, bob, 0) + shake
		local cf = leaned(pos, lean, yaw)
		piece:PivotTo(cf)
		local angle = if striding then math.sin(phase) * math.rad(35) else 0
		for _, l in limbs do
			local base = cf * l.rel
			l.part.CFrame = base * CFrame.new(l.hinge) * CFrame.Angles(angle * l.swing, 0, 0) * CFrame.new(-l.hinge)
		end
		if t >= 1 then
			conn:Disconnect()
		end
	end)
end

-- Pulsing gold rings that point at provinces needing the player's attention (idle units,
-- free build sites). Pass an empty list to clear them.
local attentionFolder: Folder? = nil
local attentionKey = ""
-- icon: what the pins say ("+" a build site, "!" a unit without orders, "↩" a retreat).
function BoardView.attention(self: View, ids: { string }, icon: string?)
	table.sort(ids)
	local key = table.concat(ids, ",") .. "|" .. tostring(icon)
	if key == attentionKey then
		return
	end
	attentionKey = key
	if attentionFolder then
		attentionFolder:Destroy()
		attentionFolder = nil
	end
	if #ids == 0 then
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = "Attention"
	folder.Parent = self.root
	attentionFolder = folder
	local GOLD = Color3.fromRGB(255, 204, 64)
	local rings: { BasePart } = {}
	local pins: { { gui: BillboardGui, scale: UIScale, phase: number } } = {}
	for i, id in ids do
		local c = self.centers[id]
		if c == nil then
			continue
		end
		-- a soft gold ring that ripples outward on the board
		local r = Instance.new("Part")
		r.Shape = Enum.PartType.Cylinder
		r.Anchored, r.CanCollide, r.CanQuery, r.CastShadow = true, false, false, false
		r.Material = Enum.Material.Neon
		r.Color = GOLD
		r.Size = Vector3.new(0.15, 7.5, 7.5)
		r.CFrame = CFrame.new(c + Vector3.new(0, 0.12, 0)) * CFrame.Angles(0, 0, math.rad(90))
		r.Parent = folder
		table.insert(rings, r)
		-- a map pin: a gold disc with an icon and a pointer, bobbing over the spot
		local anchor = Instance.new("Part")
		anchor.Anchored, anchor.CanCollide, anchor.CanQuery, anchor.Transparency = true, false, false, 1
		anchor.Size = Vector3.new(1, 1, 1)
		anchor.Position = c + Vector3.new(0, 6, 0)
		anchor.Parent = folder
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.fromOffset(46, 60)
		gui.LightInfluence = 0
		gui.AlwaysOnTop = true
		gui.Parent = anchor
		local holder = Instance.new("Frame")
		holder.BackgroundTransparency = 1
		holder.Size = UDim2.fromScale(1, 1)
		holder.Parent = gui
		local sc = Instance.new("UIScale")
		sc.Parent = holder
		local tip = Instance.new("Frame") -- the pointer: a turned square peeking out below
		tip.AnchorPoint = Vector2.new(0.5, 0.5)
		tip.Position = UDim2.new(0.5, 0, 0, 40)
		tip.Size = UDim2.fromOffset(20, 20)
		tip.Rotation = 45
		tip.BackgroundColor3 = GOLD
		tip.Parent = holder
		local tipStroke = Instance.new("UIStroke")
		tipStroke.Color = Color3.new(1, 1, 1)
		tipStroke.Thickness = 3
		tipStroke.Parent = tip
		local disc = Instance.new("TextLabel")
		disc.AnchorPoint = Vector2.new(0.5, 0)
		disc.Position = UDim2.new(0.5, 0, 0, 2)
		disc.Size = UDim2.fromOffset(40, 40)
		disc.BackgroundColor3 = GOLD
		disc.Text = icon or "!"
		disc.Font = Enum.Font.BuilderSansExtraBold
		disc.TextSize = 28
		disc.TextColor3 = Color3.fromRGB(70, 42, 8)
		disc.ZIndex = 2
		disc.Parent = holder
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.5, 0)
		corner.Parent = disc
		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.new(1, 1, 1)
		stroke.Thickness = 3
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Parent = disc
		local grad = Instance.new("UIGradient") -- a little shine on top
		grad.Color = ColorSequence.new(Color3.fromRGB(255, 240, 180), GOLD)
		grad.Rotation = 90
		grad.Parent = disc
		table.insert(pins, { gui = gui, scale = sc, phase = i * 0.37 })
	end
	task.spawn(function()
		local t0 = os.clock()
		while folder.Parent do
			local now = os.clock() - t0
			for _, p in pins do
				-- hop up, squash a little on landing
				local u = (now * 1.6 + p.phase) % 1
				local hop = math.sin(u * math.pi)
				p.gui.StudsOffsetWorldSpace = Vector3.new(0, hop * 1.8, 0)
				p.scale.Scale = if u < 0.12 then 1 - 0.12 * (1 - u / 0.12) else 1
			end
			local t = (now * 0.9) % 1
			for _, r in rings do
				local d = 6.5 + t * 5
				r.Size = Vector3.new(0.15, d, d)
				r.Transparency = 0.15 + t * 0.85
			end
			task.wait()
		end
	end)
end

-- Playback: a new unit drops onto the board with a bounce and a burst of gold.
function BoardView.popIn(self: View, at: string, seconds: number)
	local piece = self.pieces[at]
	local c = self.centers[at]
	if piece == nil or c == nil then
		return
	end
	local rest = piece:GetPivot()
	local t0 = os.clock()
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		if piece.Parent == nil then
			conn:Disconnect()
			return
		end
		local t = math.clamp((os.clock() - t0) / seconds, 0, 1)
		-- fall from 14 studs, then two shrinking bounces
		local h: number
		if t < 0.5 then
			local u = t / 0.5
			h = 14 * (1 - u * u)
		else
			local u = (t - 0.5) / 0.5
			h = math.abs(math.sin(u * math.pi * 2)) * 2.2 * (1 - u)
		end
		piece:PivotTo(rest + Vector3.new(0, h, 0))
		if t >= 1 then
			conn:Disconnect()
		end
	end)
	task.delay(seconds * 0.5, function()
		local burst = Instance.new("Part")
		burst.Shape = Enum.PartType.Cylinder
		burst.Anchored, burst.CanCollide, burst.CanQuery = true, false, false
		burst.Material = Enum.Material.Neon
		burst.Color = Color3.fromRGB(255, 206, 64)
		burst.Transparency = 0.2
		burst.Size = Vector3.new(0.2, 4, 4)
		burst.CFrame = CFrame.new(c + Vector3.new(0, 0.3, 0)) * CFrame.Angles(0, 0, math.rad(90))
		burst.Parent = self.unitFolder
		local info = TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		TweenService:Create(burst, info, { Size = Vector3.new(0.2, 16, 16), Transparency = 1 }):Play()
		task.delay(0.7, function()
			burst:Destroy()
		end)
	end)
end

-- Playback: fade out and remove the unit drawn at `at` (dislodged or disbanded).
function BoardView.removeUnit(self: View, at: string, seconds: number)
	local piece = self.pieces[at]
	if piece == nil then
		return
	end
	self.pieces[at] = nil
	local info = TweenInfo.new(seconds)
	for _, part in piece:GetDescendants() do
		if part:IsA("BasePart") then
			TweenService:Create(part, info, { Transparency = 1 }):Play()
		end
	end
	task.delay(seconds, function()
		piece:Destroy()
	end)
end

local LIFT = Vector3.new(0, 4.5, 0)

-- Centre of a province on the board (for the camera).
function BoardView.centerOf(self: View, id: string): Vector3?
	return self.centers[id]
end

-- Arrows ----------------------------------------------------------------------------------
-- Orders are drawn as thick arcs that rise off the board in a low parabola, in the owner's
-- colour with a dark outline and a soft shadow on the map, and little light pulses flowing
-- toward the target. Supports arc into the arrow they back, which gets thicker from there on.

local SEGMENTS = 16
local MERGE_T = 0.55 -- where support arcs join the arrow they back
local BASE_Y = LIFT.Y

local function arcHeight(a: Vector3, b: Vector3): number
	return math.clamp((b - a).Magnitude * 0.2, 2.5, 9)
end

local function arcPoint(a: Vector3, b: Vector3, h: number, t: number): Vector3
	return a:Lerp(b, t) + Vector3.new(0, 4 * h * t * (1 - t), 0)
end

local function brighten(c: Color3): Color3
	return c:Lerp(Color3.new(1, 1, 1), 0.25)
end

local function segPart(parent: Instance, color: Color3, material: Enum.Material): Part
	local q = Instance.new("Part")
	q.Anchored, q.CanCollide, q.CanQuery, q.CanTouch, q.CastShadow = true, false, false, false, false
	q.Material = material
	q.Color = color
	q.TopSurface, q.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	q.Parent = parent
	return q
end

local function place(q: BasePart, a: Vector3, b: Vector3, width: number, height: number)
	local len = (b - a).Magnitude
	if len < 1e-3 then
		q.Transparency = 1
		return
	end
	q.Size = Vector3.new(width, height, len + width * 0.35)
	q.CFrame = CFrame.lookAt((a + b) / 2, b)
end

export type Arc = { a: Vector3, b: Vector3, h: number }

-- One arrow, drawn into `parent`: outline, core and shadow segments, and (if `head`) a flat
-- arrowhead at the end. width(t) gives the core width along the arc. Returns the arc.
local function drawArc(parent: Instance, a: Vector3, b: Vector3, color: Color3, width: (number) -> number, head: boolean, dashed: boolean?, alpha: number?): Arc
	local fade = alpha or 0
	local h = arcHeight(a, b)
	local dir = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
	local flatDir = if dir.Magnitude > 1e-3 then dir.Unit else Vector3.new(0, 0, -1)
	local headLen = if head then 1.6 + width(1) * 1.1 else 0
	-- stop the shaft where the head begins
	local endT = if head then math.max(0.5, 1 - headLen / math.max(dir.Magnitude, 1)) else 1
	local core = brighten(color)
	local edge = color:Lerp(Color3.new(0, 0, 0), 0.55)
	for i = 0, SEGMENTS - 1 do
		local t0, t1 = i / SEGMENTS * endT, (i + 1) / SEGMENTS * endT
		if dashed and i % 2 == 1 then
			continue
		end
		local p0, p1 = arcPoint(a, b, h, t0), arcPoint(a, b, h, t1)
		local w = width((t0 + t1) / 2)
		local e = segPart(parent, edge, Enum.Material.SmoothPlastic)
		place(e, p0 - Vector3.new(0, 0.12, 0), p1 - Vector3.new(0, 0.12, 0), w + 0.55, 0.3)
		local c = segPart(parent, core, Enum.Material.Neon)
		place(c, p0, p1, w, 0.36)
		if fade > 0 then
			e.Transparency, c.Transparency = math.max(e.Transparency, fade), math.max(c.Transparency, fade)
		end
		-- shadow straight below on the board
		local s0 = Vector3.new(p0.X, 1.62, p0.Z) + Vector3.new(0.6, 0, 0.6)
		local s1 = Vector3.new(p1.X, 1.62, p1.Z) + Vector3.new(0.6, 0, 0.6)
		local sh = segPart(parent, Color3.new(0, 0, 0), Enum.Material.SmoothPlastic)
		place(sh, s0, s1, w * 0.9, 0.05)
		sh.Transparency = 0.72 + 0.28 * fade
	end
	if head then
		local tip = arcPoint(a, b, h, 1)
		local back = arcPoint(a, b, h, endT)
		local side = Vector3.new(-flatDir.Z, 0, flatDir.X)
		local hw = width(1) * 0.5 + 1.3
		local y = Vector3.new(0, 0.18, 0)
		for _, w in triangle(parent, tip + y, back + side * (hw + 0.4) + y - flatDir * 0.3, back - side * (hw + 0.4) + y - flatDir * 0.3, edge, "", 0.3) do
			w.CanQuery = false
			w.Transparency = fade
		end
		for _, w in triangle(parent, tip - flatDir * 0.35 + y * 2, back + side * hw + y * 2, back - side * hw + y * 2, core, "", 0.32) do
			w.Material = Enum.Material.Neon
			w.CanQuery = false
			w.Transparency = fade
		end
	end
	return { a = a, b = b, h = h }
end

local function ring(parent: Instance, at: Vector3, radius: number, color: Color3, transparency: number?)
	local r = Instance.new("Part")
	r.Shape = Enum.PartType.Cylinder
	r.Anchored, r.CanCollide, r.CanQuery, r.CastShadow = true, false, false, false
	r.Material = Enum.Material.Neon
	r.Color = color
	r.Transparency = transparency or 0.45
	r.Size = Vector3.new(0.25, radius * 2, radius * 2)
	r.CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90))
	r.Parent = parent
end

-- Light pulses that flow along every arrow toward its target.
local pulses: { { arc: Arc, part: BasePart, phase: number, speed: number, endT: number } } = {}
local pulseConn: RBXScriptConnection? = nil
local function addPulses(parent: Instance, arc: Arc, width: number)
	local dist = (arc.b - arc.a).Magnitude
	local n = math.clamp(math.floor(dist / 12), 1, 3)
	for k = 1, n do
		local q = segPart(parent, Color3.new(1, 1, 1), Enum.Material.Neon)
		q.Size = Vector3.new(width * 0.7, 0.4, 1.4)
		q.Transparency = 0.15
		table.insert(pulses, { arc = arc, part = q, phase = (k - 1) / n, speed = 14 / math.max(dist, 8), endT = 0.86 })
	end
	if pulseConn == nil then
		pulseConn = RunService.RenderStepped:Connect(function()
			local now = os.clock()
			for i = #pulses, 1, -1 do
				local p = pulses[i]
				if p.part.Parent == nil then
					table.remove(pulses, i)
					continue
				end
				local t = ((now * p.speed + p.phase) % 1) * p.endT
				local a = arcPoint(p.arc.a, p.arc.b, p.arc.h, t)
				local b = arcPoint(p.arc.a, p.arc.b, p.arc.h, math.min(1, t + 0.02))
				p.part.CFrame = CFrame.lookAt(a + Vector3.new(0, 0.12, 0), b + Vector3.new(0, 0.12, 0))
				-- fade in and out at the ends
				p.part.Transparency = 0.15 + 0.85 * math.max(0, math.abs(t / p.endT - 0.5) * 2 - 0.6) / 0.4
			end
		end)
	end
end

-- Draws orders. A move is a solid arc (thicker past the point where its supports join); a
-- support arcs into the middle of the arrow it backs, or to a shield ring for a hold; a
-- ferry is a dashed arc with a ring on the fleet; a hold is a ring. An order may carry
-- `color` (the owner's colour); otherwise `default` is used (your own colour).
-- Unit requests (Core/Requests) carry a `style`:
--   "ask"      grey, dashed, see-through, with a ? over the unit: waiting for an answer (or a
--              request you're looking at before you answer it)
--   "promised" solid in `color`, with a handshake over the unit: they said yes
--   "ghost"    grey and see-through with a ! over the unit: a promise of yours that your real
--              order for that unit breaks
local GREY = Color3.fromRGB(196, 198, 210)
type Style = { alpha: number, dashed: boolean, badge: string, badgeColor: Color3 }
local STYLE: { [string]: Style } = {
	ask = { alpha = 0.35, dashed = true, badge = "?", badgeColor = Color3.fromRGB(90, 92, 110) },
	promised = { alpha = 0, dashed = false, badge = "🤝", badgeColor = Color3.fromRGB(60, 120, 70) },
	ghost = { alpha = 0.55, dashed = true, badge = "!", badgeColor = Color3.fromRGB(226, 120, 30) },
}

local function badge(parent: Instance, at: Vector3, text: string, color: Color3)
	local anchor = Instance.new("Part")
	anchor.Anchored, anchor.CanCollide, anchor.CanQuery, anchor.CanTouch = true, false, false, false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.CFrame = CFrame.new(at + Vector3.new(0, 4.5, 0))
	anchor.Parent = parent
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(30, 30)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Parent = anchor
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundColor3 = color
	t.TextColor3 = Color3.new(1, 1, 1)
	t.Font = Enum.Font.BuilderSansBold
	t.TextScaled = true
	t.Text = text
	t.Parent = gui
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(1, 0)
	c.Parent = t
	local st = Instance.new("UIStroke")
	st.Color = Color3.new(1, 1, 1)
	st.Thickness = 2
	st.Parent = t
end

function BoardView.setOrders(self: View, orders: { any }, default: Color3?)
	self.arrowFolder:ClearAllChildren()
	local fallback = default or Color3.new(1, 1, 1)
	local supportsFor: { [string]: { any } } = {}
	local moves: { [string]: Arc } = {}
	for _, o in orders do
		if o.type == "support" and o.to and o.target then
			local key = o.target .. ">" .. o.to
			supportsFor[key] = supportsFor[key] or {}
			table.insert(supportsFor[key], o)
		end
	end
	local function lifted(id: string): Vector3
		return self.centers[id] + Vector3.new(0, BASE_Y, 0)
	end
	-- moves first, so supports can find the arc they join
	for _, o in orders do
		if o.type == "move" and self.centers[o.unit] and self.centers[o.to] then
			local st: Style? = if o.style then STYLE[o.style] else nil
			local color = if st and o.style ~= "promised" then GREY else (o.color or fallback)
			local k = #(supportsFor[o.unit .. ">" .. o.to] or {})
			local w0, w1 = 1.3, 1.3 + 0.75 * k
			local arc = drawArc(self.arrowFolder, lifted(o.unit), lifted(o.to), color, function(t: number): number
				return if t >= MERGE_T then w1 else w0
			end, true, o.viaFerry or (if st then st.dashed else nil), if st then st.alpha else nil)
			if moves[o.unit .. ">" .. o.to] == nil or st == nil then
				moves[o.unit .. ">" .. o.to] = arc
			end
			if st == nil then
				addPulses(self.arrowFolder, arc, w1)
			end
		end
	end
	for _, o in orders do
		if self.centers[o.unit] == nil then
			continue
		end
		local st: Style? = if o.style then STYLE[o.style] else nil
		local color = if st and o.style ~= "promised" then GREY else (o.color or fallback)
		local dashed = if st then st.dashed else nil
		local alpha = if st then st.alpha else nil
		if st then
			badge(self.arrowFolder, self.centers[o.unit], st.badge, st.badgeColor)
		end
		if o.type == "support" and o.target == nil and o.to and self.centers[o.to] then
			-- "support a <nation> attack": a slim arrow into the territory with a ring there
			drawArc(self.arrowFolder, lifted(o.unit), lifted(o.to), color, function(t: number): number
				return 0.75 + 0.2 * t
			end, true, dashed, alpha)
			ring(self.arrowFolder, self.centers[o.to] + Vector3.new(0, 0.5, 0), 5.2, brighten(color), 0.25)
		elseif o.type == "support" and o.target and self.centers[o.target] then
			if o.to and self.centers[o.to] then
				local arc = moves[o.target .. ">" .. o.to]
				if arc == nil then
					-- the move it backs isn't shown (someone else's secret order): a faint ghost
					arc = drawArc(self.arrowFolder, lifted(o.target), lifted(o.to), Color3.fromRGB(200, 200, 210), function()
						return 0.6
					end, true, true)
				end
				local join = arcPoint(arc.a, arc.b, arc.h, MERGE_T)
				drawArc(self.arrowFolder, lifted(o.unit), join, color, function(t: number): number
					return 0.75 + 0.4 * t
				end, false, dashed, alpha)
			else
				drawArc(self.arrowFolder, lifted(o.unit), lifted(o.target), color, function()
					return 0.8
				end, false, dashed, alpha)
				ring(self.arrowFolder, self.centers[o.target] + Vector3.new(0, 0.5, 0), 4.2, brighten(color), 0.25)
			end
		elseif o.type == "ferry" and self.centers[o.target] then
			drawArc(self.arrowFolder, lifted(o.unit), lifted(o.target), color, function()
				return 0.7
			end, false, true)
			ring(self.arrowFolder, self.centers[o.unit] + Vector3.new(0, 0.5, 0), 3.8, brighten(color), 0.25)
		elseif o.type == "hold" then
			ring(self.arrowFolder, self.centers[o.unit] + Vector3.new(0, 0.4, 0), 3.8, brighten(color), if alpha then 0.35 + 0.5 * alpha else 0.35)
		end
	end
end

-- The live aiming arrow while you pick a target: from the unit to `point` (the cursor, or a
-- target's centre when it snaps). Pass nil to clear it.
local aimFolder: Folder? = nil
local aimKey = ""
function BoardView.aim(self: View, from: string?, point: Vector3?, color: Color3?, snapped: boolean?)
	local key = if from and point then string.format("%s|%d|%d|%s", from, math.floor(point.X * 3), math.floor(point.Z * 3), tostring(snapped)) else ""
	if key == aimKey then
		return
	end
	aimKey = key
	if aimFolder then
		aimFolder:Destroy()
		aimFolder = nil
	end
	if from == nil or point == nil or self.centers[from] == nil then
		return
	end
	local f = Instance.new("Folder")
	f.Name = "Aim"
	f.Parent = self.root
	aimFolder = f
	local a = self.centers[from] + Vector3.new(0, BASE_Y, 0)
	local b = Vector3.new(point.X, BASE_Y + 1.5 + (if snapped then 0 else 0.5), point.Z)
	if (b - a).Magnitude < 2 then
		return
	end
	drawArc(f, a, b, color or Color3.new(1, 1, 1), function()
		return if snapped then 1.5 else 1.1
	end, true, not snapped)
end

return BoardView
