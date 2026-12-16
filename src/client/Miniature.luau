--!strict
-- The live miniature of the board on the war room's conference table. Drawn on its own from the
-- map's geometry (not a copy of the full board), so it never depends on the board's animations
-- or timing: province shapes tinted by owner, stronghold studs, and a small piece per unit.

local Miniature = {}
Miniature.__index = Miniature

local SEA = Color3.fromRGB(46, 84, 128)
local LAND = Color3.fromRGB(196, 182, 148)
local THICK = 0.12

local function wedge(parent: Instance, color: Color3): WedgePart
	local w = Instance.new("WedgePart")
	w.Anchored = true
	w.CanCollide = false
	w.CanQuery = false
	w.CanTouch = false
	w.CastShadow = false
	w.Material = Enum.Material.SmoothPlastic
	w.TopSurface = Enum.SurfaceType.Smooth
	w.BottomSurface = Enum.SurfaceType.Smooth
	w.Color = color
	w.Parent = parent
	return w
end

-- Two wedges filling the triangle a, b, c (all at the same height).
local function triangle(parent: Instance, a: Vector3, b: Vector3, c: Vector3, color: Color3, out: { BasePart })
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local cross = ac:Cross(ab)
	if cross.Magnitude < 1e-6 or bc.Magnitude < 1e-4 then
		return
	end
	local right = cross.Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	if height < 0.002 then
		return
	end
	local w1 = wedge(parent, color)
	w1.Size = Vector3.new(THICK, height, math.abs(ab:Dot(back)))
	w1.CFrame = CFrame.fromMatrix((a + b) / 2, right, up, back)
	local w2 = wedge(parent, color)
	w2.Size = Vector3.new(THICK, height, math.abs(ac:Dot(back)))
	w2.CFrame = CFrame.fromMatrix((a + c) / 2, -right, up, -back)
	table.insert(out, w1)
	table.insert(out, w2)
end

export type Mini = typeof(setmetatable(
	{} :: {
		root: Model,
		map: any,
		parts: { [string]: { BasePart } },
		centers: { [string]: Vector3 },
		units: Folder,
		colors: { [string]: Color3 },
		scale: number,
	},
	Miniature
))

-- center: where the middle of the board goes (top surface of the table); scale: studs per board stud.
function Miniature.new(map: any, geometry: any?, factionColors: { [string]: Color3 }, center: Vector3, scale: number, parent: Instance): Mini
	local root = Instance.new("Model")
	root.Name = "PactfallMiniature"
	local shapes = Instance.new("Folder")
	shapes.Name = "Provinces"
	shapes.Parent = root
	local units = Instance.new("Folder")
	units.Name = "Units"
	units.Parent = root
	local self = setmetatable({
		root = root,
		map = map,
		parts = {},
		centers = {},
		units = units,
		colors = factionColors,
		scale = scale,
	}, Miniature)

	-- without geometry, spread province positions to about 240 board studs like BoardView does
	local spread = 1
	if geometry == nil then
		local maxAbs = 1
		for _, p in map.provinces do
			maxAbs = math.max(maxAbs, math.abs(p.pos.x), math.abs(p.pos.y))
		end
		spread = 120 / maxAbs
	end

	for id, p in map.provinces do
		local sea = p.kind == "sea"
		local y = center.Y + (if sea then THICK / 2 else THICK * 1.5)
		local color = if sea then SEA else LAND
		local list: { BasePart } = {}
		local g = geometry and geometry[id]
		if g then
			local t = g.tris
			for i = 1, #t, 6 do
				local function at(k: number): Vector3
					return Vector3.new(center.X + t[i + k] * scale, y, center.Z + t[i + k + 1] * scale)
				end
				triangle(shapes, at(0), at(2), at(4), color, list)
			end
			self.centers[id] = Vector3.new(center.X + p.pos.x * scale, y + THICK / 2, center.Z + p.pos.y * scale)
		else
			local c = Vector3.new(center.X + p.pos.x * spread * scale, y, center.Z + p.pos.y * spread * scale)
			local disc = Instance.new("Part")
			disc.Shape = Enum.PartType.Cylinder
			disc.Anchored = true
			disc.CanCollide = false
			disc.CanQuery = false
			disc.CastShadow = false
			disc.Size = Vector3.new(THICK, 14 * scale, 14 * scale)
			disc.CFrame = CFrame.new(c) * CFrame.Angles(0, 0, math.rad(90))
			disc.Color = color
			disc.Material = Enum.Material.SmoothPlastic
			disc.Parent = shapes
			table.insert(list, disc)
			self.centers[id] = c + Vector3.new(0, THICK / 2, 0)
		end
		self.parts[id] = list
		-- strongholds: a gold stud, easy to spot at this size
		if p.stronghold then
			local stud = Instance.new("Part")
			stud.Name = "Stronghold"
			stud.Shape = Enum.PartType.Cylinder
			stud.Anchored = true
			stud.CanCollide = false
			stud.CanQuery = false
			stud.CastShadow = false
			stud.Material = Enum.Material.Neon
			stud.Color = Color3.fromRGB(240, 200, 90)
			stud.Size = Vector3.new(0.08, 0.45, 0.45)
			stud.CFrame = CFrame.new(self.centers[id] + Vector3.new(0.45, 0.02, -0.3)) * CFrame.Angles(0, 0, math.rad(90))
			stud.Parent = root
		end
	end
	root.Parent = parent
	return self
end

-- Tint land by owner: a blend of the land colour and the owner's colour, so borders still read.
function Miniature.setOwners(self: Mini, owners: { [string]: string }?)
	for id, list in self.parts do
		local p = self.map.provinces[id]
		if p and p.kind ~= "sea" then
			local owner = owners and owners[id]
			local color = if owner and self.colors[owner] then LAND:Lerp(self.colors[owner], 0.65) else LAND
			for _, part in list do
				part.Color = color
			end
		end
	end
end

-- One small piece per unit: a block for an army, a flat hull for a fleet.
function Miniature.setUnits(self: Mini, units: { [string]: any }?)
	self.units:ClearAllChildren()
	for at, u in units or {} do
		local c = self.centers[at]
		if c then
			local piece = Instance.new("Part")
			piece.Anchored = true
			piece.CanCollide = false
			piece.CanQuery = false
			piece.CastShadow = false
			piece.Material = Enum.Material.SmoothPlastic
			piece.Color = self.colors[u.faction] or Color3.new(1, 1, 1)
			if u.kind == "fleet" then
				piece.Size = Vector3.new(1.0, 0.35, 0.5)
			else
				piece.Size = Vector3.new(0.55, 0.55, 0.55)
			end
			piece.CFrame = CFrame.new(c + Vector3.new(0, piece.Size.Y / 2, 0))
			local edge = Instance.new("SelectionBox") -- dark outline so pieces stand out on owned land
			edge.Adornee = piece
			edge.LineThickness = 0.02
			edge.Color3 = Color3.fromRGB(20, 20, 24)
			edge.Parent = piece
			piece.Parent = self.units
		end
	end
end

function Miniature.destroy(self: Mini)
	self.root:Destroy()
end

return Miniature
