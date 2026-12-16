--!strict
-- Draws the board in 3D on the client: province shapes (from map geometry, or round tiles
-- when a map has none), borders, labels, stronghold markers, units and order arrows.

local BoardView = {}
BoardView.__index = BoardView

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Figures = require(Shared:WaitForChild("Figures"))
local Characters = require(Shared:WaitForChild("Characters"))

local LAND_Y, SEA_Y = 1.0, 0.0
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

local ROCK = Color3.fromRGB(128, 118, 106)
local ROCK_DARK = Color3.fromRGB(98, 90, 82)
local SNOW = Color3.fromRGB(246, 246, 250)

-- A small mountain knot of radius r on a province corner (y is the ground level).
function BoardView.peak(parent: Instance, at: Vector3, r: number, islet: boolean)
	local m = Instance.new("Model")
	m.Name = "Peak"
	local function cone(base: Vector3, radius: number, height: number, color: Color3)
		-- a square pyramid turned 45 degrees reads as a rocky peak
		local apex = base + Vector3.new(0, height, 0)
		local pts = {}
		for i = 0, 3 do
			local a = math.rad(45 + i * 90)
			table.insert(pts, base + Vector3.new(math.cos(a) * radius, 0, math.sin(a) * radius))
		end
		for i = 1, 4 do
			for _, w in triangle(m, pts[i], pts[i % 4 + 1], apex, if i % 2 == 0 then color else color:Lerp(Color3.new(0, 0, 0), 0.12), "", 0.15) do
				w:SetAttribute("Province", nil)
				w.CanQuery = false
			end
		end
		return apex
	end
	local top = at.Y + THICK / 2
	-- fill the hole in the provinces with a rock (or sand-ringed islet) disc
	local disc = Instance.new("Part")
	disc.Shape = Enum.PartType.Cylinder
	disc.Anchored, disc.CanCollide, disc.CanQuery, disc.CastShadow = true, false, false, false
	disc.Material = Enum.Material.SmoothPlastic
	disc.Color = if islet then Color3.fromRGB(222, 200, 150) else ROCK_DARK
	disc.Size = Vector3.new(THICK + 0.1, r * 2 + 0.6, r * 2 + 0.6)
	disc.CFrame = CFrame.new(at.X, at.Y + 0.05, at.Z) * CFrame.Angles(0, 0, math.rad(90))
	disc.Parent = m
	local base = Vector3.new(at.X, top, at.Z)
	local h = r * 1.5
	cone(base + Vector3.new(r * 0.35, 0, r * 0.25), r * 0.75, h * 0.7, ROCK)
	cone(base + Vector3.new(-r * 0.4, 0, r * 0.2), r * 0.65, h * 0.55, ROCK)
	local apex = cone(base + Vector3.new(0, 0, -r * 0.15), r * 0.9, h, ROCK)
	-- snow cap
	cone(apex - Vector3.new(0, h * 0.3, 0), r * 0.9 * 0.3, h * 0.3, SNOW)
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
	},
	BoardView
))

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

	-- Corner peaks: where two provinces that aren't neighbours meet at a point, a little
	-- mountain (or a rocky islet at sea) sits on the corner so nobody reads them as touching.
	if geometry and geometry._features then
		for _, f in geometry._features do
			BoardView.peak(borders, Vector3.new(f.x, if f.kind == "islet" then SEA_Y else LAND_Y, f.z), f.r, f.kind == "islet")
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

	-- Fort style: a home stronghold is built in its power's style; a neutral one borrows the
	-- style of the nearest home stronghold, so each region looks of a piece.
	local function fortStyle(id: string): string
		local p = map.provinces[id]
		local home = p.home
		if home == nil then
			local best = math.huge
			for other, q in map.provinces do
				if q.home and self.centers[other] and self.centers[id] then
					local d = (self.centers[other] - self.centers[id]).Magnitude
					if d < best then
						best, home = d, q.home
					end
				end
			end
		end
		return Characters.get(home or id).fort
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
		anchor.Position = self.centers[id] + Vector3.new(0, 0.6, 5.8)
		anchor.Parent = borders
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.new(14, 0, 2.2, 0)
		gui.MaxDistance = 400
		gui.LightInfluence = 0
		gui.Parent = anchor
		local text = Instance.new("TextLabel")
		text.Size = UDim2.fromScale(1, 1)
		text.BackgroundTransparency = 1
		text.Font = if p.kind == "sea" then Enum.Font.GothamMedium else Enum.Font.GothamBold
		text.TextScaled = true
		text.Text = if p.kind == "sea" then string.upper(p.name or id) else (p.name or id)
		text.TextColor3 = if p.kind == "sea" then Color3.fromRGB(240, 248, 255) else Color3.fromRGB(44, 34, 24)
		text.TextStrokeColor3 = if p.kind == "sea" then Color3.fromRGB(24, 70, 120) else Color3.fromRGB(240, 230, 205)
		text.TextStrokeTransparency = 0.4
		text.TextTransparency = if p.kind == "sea" then 0.15 else 0
		text.Parent = gui
		if p.stronghold then
			-- A little fort in the style of the lands it stands in, flying its owner's flag.
			local style = fortStyle(id)
			local fort, cloth = Figures.fort(style, self.centers[id] + Vector3.new(-7.4, 0, -5.2))
			fort:ScaleTo(1.5)
			fort.Name = id .. "_Stronghold"
			fort.Parent = borders
			self.markers[id] = cloth
		end
	end
	print("[Pactfall] board built:", built, "province parts")
	return self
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
		if cloth then
			cloth.Color = if owners[id] and factionColors[owners[id]] then factionColors[owners[id]] else Color3.fromRGB(236, 232, 222)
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
function BoardView.setUnits(self: View, units: { [string]: { faction: string, kind: string, ghost: boolean? } }, factionColors: { [string]: Color3 })
	self.unitFolder:ClearAllChildren()
	self.pieces = {}
	for at, u in units do
		local c = self.centers[at]
		if c == nil then
			continue
		end
		local color = factionColors[u.faction] or Color3.new(1, 1, 1)
		local piece = if u.kind == "fleet" then Figures.fleet(u.faction, color, c, math.rad(235)) else Figures.army(u.faction, color, c)
		piece.Name = at
		if u.kind == "fleet" then
			piece:ScaleTo(1.5)
		end
		if u.ghost then
			-- a fresh build: see-through until it lands, with a NEW tag
			for _, q in piece:GetDescendants() do
				if q:IsA("BasePart") and q.Name ~= "Root" then
					q.Transparency = 0.45
				end
			end
			local tag = Instance.new("BillboardGui")
			tag.Name = "NewTag"
			tag.Size = UDim2.new(4.4, 0, 1.8, 0)
			tag.StudsOffsetWorldSpace = Vector3.new(0, 8.5, 0)
			tag.LightInfluence = 0
			tag.AlwaysOnTop = true
			tag.Parent = piece.PrimaryPart or piece
			local pill = Instance.new("TextLabel")
			pill.Size = UDim2.fromScale(1, 1)
			pill.BackgroundColor3 = Color3.fromRGB(255, 206, 64)
			pill.TextColor3 = Color3.fromRGB(60, 36, 10)
			pill.Font = Enum.Font.FredokaOne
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
			-- bob the tag so it catches the eye
			task.spawn(function()
				local t0 = os.clock()
				while tag.Parent do
					tag.StudsOffsetWorldSpace = Vector3.new(0, 8.5 + math.sin((os.clock() - t0) * 4) * 0.5, 0)
					task.wait()
				end
			end)
		end
		piece.Parent = self.unitFolder
		self.pieces[at] = piece
	end
end

local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")

-- Playback: slide the unit drawn at `from` (as of the last setUnits) to `to`.
function BoardView.animateMove(self: View, from: string, to: string, seconds: number)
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
	local _, rest, _ = start:ToEulerAnglesYXZ()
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
		local pos = start.Position + delta * walk + Vector3.new(0, bob, 0)
		local cf = CFrame.new(pos) * CFrame.Angles(0, yaw, 0)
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
function BoardView.attention(self: View, ids: { string })
	table.sort(ids)
	local key = table.concat(ids, ",")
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
	local rings: { BasePart } = {}
	for _, id in ids do
		local c = self.centers[id]
		if c then
			local r = Instance.new("Part")
			r.Shape = Enum.PartType.Cylinder
			r.Anchored, r.CanCollide, r.CanQuery, r.CastShadow = true, false, false, false
			r.Material = Enum.Material.Neon
			r.Color = Color3.fromRGB(255, 214, 92)
			r.Size = Vector3.new(0.15, 7.5, 7.5)
			r.CFrame = CFrame.new(c + Vector3.new(0, 0.12, 0)) * CFrame.Angles(0, 0, math.rad(90))
			r.Parent = folder
			table.insert(rings, r)
		end
	end
	-- a big bouncing arrow over the first one, so the eye goes straight there
	local first = self.centers[ids[1]]
	local arrow: BillboardGui? = nil
	if first then
		local anchor = Instance.new("Part")
		anchor.Anchored, anchor.CanCollide, anchor.CanQuery, anchor.Transparency = true, false, false, 1
		anchor.Size = Vector3.new(1, 1, 1)
		anchor.Position = first + Vector3.new(0, 11, 0)
		anchor.Parent = folder
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.new(5, 0, 5, 0)
		gui.LightInfluence = 0
		gui.AlwaysOnTop = true
		gui.Parent = anchor
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.Text = "▼"
		label.TextScaled = true
		label.Font = Enum.Font.FredokaOne
		label.TextColor3 = Color3.fromRGB(255, 214, 92)
		label.TextStrokeColor3 = Color3.fromRGB(60, 36, 8)
		label.TextStrokeTransparency = 0
		label.Parent = gui
		arrow = gui
	end
	task.spawn(function()
		local t0 = os.clock()
		while folder.Parent do
			local a = arrow
			if a then
				a.StudsOffsetWorldSpace = Vector3.new(0, math.abs(math.sin((os.clock() - t0) * 4)) * 2, 0)
			end
			local t = ((os.clock() - t0) * 0.9) % 1
			for _, r in rings do
				local d = 6.5 + t * 4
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

local ORDER_COLORS = {
	move = Color3.fromRGB(255, 255, 255),
	support = Color3.fromRGB(255, 210, 60),
	ferry = Color3.fromRGB(90, 200, 255),
	hold = Color3.fromRGB(255, 255, 255),
}

local LIFT = Vector3.new(0, 3.5, 0)

-- Centre of a province on the board (for the camera).
function BoardView.centerOf(self: View, id: string): Vector3?
	return self.centers[id]
end

local function neon(parts: { BasePart }, transparency: number?)
	for _, p in parts do
		p.Material = Enum.Material.Neon
		p.CanQuery = false
		p.CastShadow = false
		p.Transparency = transparency or 0
	end
end

-- A flat arrowhead whose tip sits at `tip`, pointing along `dir`.
local function arrowhead(parent: Instance, tip: Vector3, dir: Vector3, size: number, color: Color3)
	local flat = Vector3.new(dir.X, 0, dir.Z)
	if flat.Magnitude < 1e-3 then
		return
	end
	flat = flat.Unit
	local side = Vector3.new(-flat.Z, 0, flat.X)
	local base = tip - flat * size * 1.6
	neon(triangle(parent, tip, base + side * size, base - side * size, color, ""))
end

-- A dashed line (promises: supports and ferries).
local function dashed(parent: Instance, a: Vector3, b: Vector3, width: number, color: Color3)
	local len = (b - a).Magnitude
	if len < 0.1 then
		return
	end
	local dir = (b - a).Unit
	local dash, gap = 1.6, 1.0
	local t = 0
	while t < len do
		local e = math.min(t + dash, len)
		bar(parent, a + dir * t, a + dir * e, width, color, Enum.Material.Neon)
		t = e + gap
	end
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

-- Draws orders as arrows. A move is a solid arrow (thicker for each support it has); a support
-- is a dashed gold line into the middle of the arrow it backs, or to a shield ring for a hold;
-- a ferry is a dashed blue line with a ring on the fleet; a hold is a ring.
-- An order may carry `color` (e.g. the owner's colour during the reveal).
function BoardView.setOrders(self: View, orders: { any })
	self.arrowFolder:ClearAllChildren()
	local supportsFor: { [string]: number } = {}
	for _, o in orders do
		if o.type == "support" and o.to then
			local key = o.target .. ">" .. o.to
			supportsFor[key] = (supportsFor[key] or 0) + 1
		end
	end
	for _, o in orders do
		local from = self.centers[o.unit]
		if from == nil then
			continue
		end
		local color = o.color or ORDER_COLORS[o.type] or Color3.new(1, 1, 1)
		if o.type == "move" and self.centers[o.to] then
			local to = self.centers[o.to]
			local dir = (to - from).Unit
			local width = 0.6 + 0.3 * (supportsFor[o.unit .. ">" .. o.to] or 0)
			local tip = to + LIFT - dir * 1.2
			local size = 1.2 + width * 0.6
			if o.viaFerry then
				dashed(self.arrowFolder, from + LIFT, tip - dir * size * 1.4, width, color)
			else
				bar(self.arrowFolder, from + LIFT, tip - dir * size * 1.4, width, color, Enum.Material.Neon)
			end
			arrowhead(self.arrowFolder, tip, dir, size, color)
		elseif o.type == "support" and self.centers[o.target] then
			local target = self.centers[o.target]
			if o.to and self.centers[o.to] then
				local mid = (target + self.centers[o.to]) / 2
				dashed(self.arrowFolder, from + LIFT, mid + LIFT, 0.35, color)
				ring(self.arrowFolder, mid + LIFT, 0.8, color, 0.2)
			else
				dashed(self.arrowFolder, from + LIFT, target + LIFT, 0.35, color)
				ring(self.arrowFolder, target + Vector3.new(0, 0.4, 0), 3.4, color)
			end
		elseif o.type == "ferry" and self.centers[o.target] then
			dashed(self.arrowFolder, from + LIFT, self.centers[o.target] + LIFT, 0.35, color)
			ring(self.arrowFolder, from + Vector3.new(0, 0.4, 0), 3, color)
		elseif o.type == "hold" then
			ring(self.arrowFolder, from + Vector3.new(0, 0.3, 0), 3, color, 0.4)
		end
	end
end

return BoardView
