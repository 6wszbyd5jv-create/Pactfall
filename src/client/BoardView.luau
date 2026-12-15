--!strict
-- Draws the board in 3D on the client: province shapes (from map geometry, or round tiles
-- when a map has none), borders, labels, stronghold markers, units and order arrows.

local BoardView = {}
BoardView.__index = BoardView

local LAND_Y, SEA_Y = 1.0, 0.0
local THICK = 1.0

local SEA_COLOR = Color3.fromRGB(46, 84, 128)
local LAND_COLOR = Color3.fromRGB(196, 182, 148)
local BORDER_COLOR = Color3.fromRGB(40, 34, 28)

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
local function triangle(parent: Instance, a: Vector3, b: Vector3, c: Vector3, color: Color3, province: string): { BasePart }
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
	w1.Size = Vector3.new(THICK, height, math.abs(ab:Dot(back)))
	w1.CFrame = CFrame.fromMatrix((a + b) / 2, right, up, back)
	local w2 = wedge(parent, color, province)
	w2.Size = Vector3.new(THICK, height, math.abs(ac:Dot(back)))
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
		local color = if p.kind == "sea" then SEA_COLOR else LAND_COLOR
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
					bar(borders, Vector3.new(ring[i], y + THICK / 2, ring[i + 1]), Vector3.new(ring[i + 2], y + THICK / 2, ring[i + 3]), 0.35, BORDER_COLOR)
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

	-- Labels and stronghold markers.
	for id, p in map.provinces do
		local anchor = Instance.new("Part")
		anchor.Name = id .. "_Label"
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.Transparency = 1
		anchor.Size = Vector3.new(1, 1, 1)
		anchor.Position = self.centers[id] + Vector3.new(0, 0.5, 2.6)
		anchor.Parent = borders
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.fromOffset(60, 18)
		gui.MaxDistance = 260
		gui.LightInfluence = 0
		gui.Parent = anchor
		local text = Instance.new("TextLabel")
		text.Size = UDim2.fromScale(1, 1)
		text.BackgroundTransparency = 1
		text.Font = Enum.Font.GothamBold
		text.TextScaled = true
		text.Text = id
		text.TextColor3 = if p.kind == "sea" then Color3.fromRGB(200, 220, 255) else Color3.fromRGB(40, 30, 20)
		text.Parent = gui
		if p.stronghold then
			local star = Instance.new("Part")
			star.Name = id .. "_Stronghold"
			star.Shape = Enum.PartType.Cylinder
			star.Anchored = true
			star.CanCollide = false
			star.CanQuery = false
			star.Size = Vector3.new(0.3, 2.2, 2.2)
			star.CFrame = CFrame.new(self.centers[id] + Vector3.new(2.6, 0.2, -1.6)) * CFrame.Angles(0, 0, math.rad(90))
			star.Color = Color3.fromRGB(250, 250, 250)
			star.Material = Enum.Material.Neon
			star.Parent = borders
			self.markers[id] = star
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
		local marker = self.markers[id]
		if marker then
			marker.Color = if owners[id] and factionColors[owners[id]] then factionColors[owners[id]] else Color3.fromRGB(250, 250, 250)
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
		local piece = Instance.new("Model")
		piece.Name = at
		local base = Instance.new("Part")
		base.Anchored = true
		base.CanCollide = false
		base.CanQuery = false
		base.Color = color
		base.Material = Enum.Material.SmoothPlastic
		if u.kind == "army" then
			base.Shape = Enum.PartType.Cylinder
			base.Size = Vector3.new(1.4, 3.6, 3.6)
			base.CFrame = CFrame.new(c + Vector3.new(0, 0.7, 0)) * CFrame.Angles(0, 0, math.rad(90))
			local head = Instance.new("Part")
			head.Shape = Enum.PartType.Ball
			head.Anchored = true
			head.CanCollide = false
			head.CanQuery = false
			head.Color = color
			head.Size = Vector3.new(2, 2, 2)
			head.Position = c + Vector3.new(0, 2.2, 0)
			head.Parent = piece
		else
			base.Size = Vector3.new(2.2, 1.2, 4.6)
			base.CFrame = CFrame.new(c + Vector3.new(0, 0.6, 0))
			local sail = Instance.new("WedgePart")
			sail.Anchored = true
			sail.CanCollide = false
			sail.CanQuery = false
			sail.Color = Color3.fromRGB(240, 240, 240)
			sail.Size = Vector3.new(0.3, 2.6, 2.4)
			sail.CFrame = CFrame.new(c + Vector3.new(0, 2.5, 0))
			sail.Parent = piece
		end
		base.Parent = piece
		if u.ghost then
			for _, part in piece:GetChildren() do
				if part:IsA("BasePart") then
					part.Transparency = 0.55
				end
			end
		end
		piece.Parent = self.unitFolder
		self.pieces[at] = piece
	end
end

local TweenService = game:GetService("TweenService")

-- Playback: slide the unit drawn at `from` (as of the last setUnits) to `to`.
function BoardView.animateMove(self: View, from: string, to: string, seconds: number)
	local piece = self.pieces[from]
	local a, b = self.centers[from], self.centers[to]
	if piece == nil or a == nil or b == nil then
		return
	end
	local delta = b - a
	local info = TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
	for _, part in piece:GetChildren() do
		if part:IsA("BasePart") then
			TweenService:Create(part, info, { CFrame = part.CFrame + delta }):Play()
		end
	end
end

-- Playback: fade out and remove the unit drawn at `at` (dislodged or disbanded).
function BoardView.removeUnit(self: View, at: string, seconds: number)
	local piece = self.pieces[at]
	if piece == nil then
		return
	end
	self.pieces[at] = nil
	local info = TweenInfo.new(seconds)
	for _, part in piece:GetChildren() do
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
