--!strict
-- Toy-soldier figures built from plain parts: hats, little soldiers, army squads and ships.
-- Used by the board (units) and by the server (hats on player avatars). Every model is built
-- facing -Z with its origin at the bottom centre, so callers place it with a single CFrame.

local Characters = require(script.Parent:WaitForChild("Characters"))

local Figures = {}

local SKIN = Color3.fromRGB(240, 200, 160)
local FUR = Color3.fromRGB(226, 220, 206)
local IVORY = Color3.fromRGB(244, 236, 214)
local STEEL = Color3.fromRGB(176, 182, 190)
local WOOD = Color3.fromRGB(110, 74, 44)
local DARK = Color3.fromRGB(40, 34, 30)

local function rgb(c: { r: number, g: number, b: number }): Color3
	return Color3.fromRGB(c.r, c.g, c.b)
end

local function part(parent: Instance, shape: Enum.PartType?, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?): Part
	local q = Instance.new("Part")
	if shape then
		q.Shape = shape
	end
	q.Anchored, q.CanCollide, q.CanQuery, q.CanTouch = true, false, false, false
	q.Massless = true
	q.CastShadow = false
	q.Size = size
	q.CFrame = cf
	q.Color = color
	q.Material = material or Enum.Material.SmoothPlastic
	q.TopSurface, q.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	q.Parent = parent
	return q
end

-- Cylinders in Roblox run along X; this turns one upright.
local UPRIGHT = CFrame.Angles(0, 0, math.rad(90))

local function cylinder(parent: Instance, height: number, diameter: number, cf: CFrame, color: Color3, material: Enum.Material?): Part
	return part(parent, Enum.PartType.Cylinder, Vector3.new(height, diameter, diameter), cf * UPRIGHT, color, material)
end

local function ball(parent: Instance, diameter: number, cf: CFrame, color: Color3, material: Enum.Material?): Part
	return part(parent, Enum.PartType.Ball, Vector3.new(diameter, diameter, diameter), cf, color, material)
end

-- A flat triangle (two wedges), `thick` deep, from three world points.
local function triangle(parent: Instance, a: Vector3, b: Vector3, c: Vector3, color: Color3, thick: number)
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
		return
	end
	local right = cross.Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	local function wedge(size: Vector3, cf: CFrame)
		local w = Instance.new("WedgePart")
		w.Anchored, w.CanCollide, w.CanQuery, w.CanTouch, w.Massless, w.CastShadow = true, false, false, false, true, false
		w.Color = color
		w.Material = Enum.Material.SmoothPlastic
		w.Size = size
		w.CFrame = cf
		w.Parent = parent
	end
	wedge(Vector3.new(thick, height, math.abs(ab:Dot(back))), CFrame.fromMatrix((a + b) / 2, right, up, back))
	wedge(Vector3.new(thick, height, math.abs(ac:Dot(back))), CFrame.fromMatrix((a + c) / 2, -right, up, -back))
end

-- A hat sitting on top of a head `w` wide, its base at `cf` (head top, facing -Z).
function Figures.hat(parent: Instance, style: string, color: Color3, trim: Color3, w: number, cf: CFrame)
	local function at(x: number, y: number, z: number): CFrame
		return cf * CFrame.new(x * w, y * w, z * w)
	end
	local function pt(x: number, y: number, z: number): Vector3
		return at(x, y, z).Position
	end
	local dark = color:Lerp(Color3.new(0, 0, 0), 0.35)
	if style == "bicorne" then
		triangle(parent, pt(-1.0, -0.05, 0), pt(1.0, -0.05, 0), pt(0, 0.8, 0), color, 0.38 * w)
		cylinder(parent, 0.06 * w, 0.32 * w, at(0.38, 0.22, -0.2) * CFrame.Angles(math.rad(90), 0, 0), trim)
	elseif style == "tricorn" then
		cylinder(parent, 0.1 * w, 1.4 * w, at(0, 0.02, 0), dark)
		cylinder(parent, 0.45 * w, 0.85 * w, at(0, 0.27, 0), color)
		for k = 0, 2 do
			local flap = cf * CFrame.Angles(0, math.rad(k * 120), 0) * CFrame.new(0, 0.16 * w, -0.6 * w) * CFrame.Angles(math.rad(-25), 0, 0)
			part(parent, nil, Vector3.new(0.8 * w, 0.3 * w, 0.07 * w), flap, color)
			part(parent, nil, Vector3.new(0.8 * w, 0.05 * w, 0.08 * w), flap * CFrame.new(0, 0.16 * w, 0), trim)
		end
	elseif style == "fez" then
		cylinder(parent, 0.7 * w, 0.72 * w, at(0, 0.3, 0), color)
		cylinder(parent, 0.04 * w, 0.2 * w, at(0, 0.66, 0), trim)
		part(parent, nil, Vector3.new(0.05 * w, 0.55 * w, 0.05 * w), at(0.33, 0.4, 0) * CFrame.Angles(0, 0, math.rad(-12)), trim)
		ball(parent, 0.14 * w, at(0.38, 0.12, 0), trim)
	elseif style == "ushanka" then
		cylinder(parent, 0.45 * w, 1.0 * w, at(0, 0.22, 0), color)
		cylinder(parent, 0.26 * w, 1.12 * w, at(0, 0.03, 0), FUR)
		part(parent, nil, Vector3.new(0.14 * w, 0.6 * w, 0.48 * w), at(0.56, -0.28, 0), FUR)
		part(parent, nil, Vector3.new(0.14 * w, 0.6 * w, 0.48 * w), at(-0.56, -0.28, 0), FUR)
		ball(parent, 0.22 * w, at(0, 0.18, -0.55), trim)
	elseif style == "horned" then
		ball(parent, 1.06 * w, at(0, -0.1, 0), color, Enum.Material.Metal)
		cylinder(parent, 0.14 * w, 1.1 * w, at(0, -0.02, 0), trim)
		for side = -1, 1, 2 do
			part(parent, Enum.PartType.Cylinder, Vector3.new(0.7 * w, 0.2 * w, 0.2 * w), at(side * 0.6, 0.3, 0) * CFrame.Angles(0, 0, side * math.rad(40)), IVORY)
			ball(parent, 0.16 * w, at(side * 0.86, 0.53, 0), IVORY)
		end
	elseif style == "pickelhaube" then
		ball(parent, 1.04 * w, at(0, -0.08, 0), color)
		cylinder(parent, 0.55 * w, 0.12 * w, at(0, 0.6, 0), trim, Enum.Material.Metal)
		ball(parent, 0.2 * w, at(0, 0.38, 0), trim, Enum.Material.Metal)
		part(parent, nil, Vector3.new(0.8 * w, 0.06 * w, 0.35 * w), at(0, -0.05, -0.48), DARK)
	elseif style == "shako" then
		cylinder(parent, 0.9 * w, 0.86 * w, at(0, 0.42, 0), color)
		cylinder(parent, 0.08 * w, 0.88 * w, at(0, 0.85, 0), trim)
		part(parent, nil, Vector3.new(0.7 * w, 0.06 * w, 0.32 * w), at(0, 0.02, -0.5), DARK)
		ball(parent, 0.26 * w, at(0, 1.02, -0.32), trim)
	elseif style == "bearskin" then
		cylinder(parent, 1.1 * w, 0.98 * w, at(0, 0.5, 0), color)
		ball(parent, 0.98 * w, at(0, 1.05, 0), color)
		part(parent, nil, Vector3.new(0.06 * w, 0.06 * w, 0.06 * w), at(0, 0.4, -0.5), trim)
		cylinder(parent, 0.06 * w, 1.0 * w, at(0, 0.08, 0), trim)
	else -- plumed
		cylinder(parent, 0.1 * w, 1.5 * w, at(0, 0.02, 0), dark)
		cylinder(parent, 0.4 * w, 0.82 * w, at(0, 0.24, 0), color)
		part(parent, nil, Vector3.new(0.16 * w, 1.0 * w, 0.12 * w), at(0.32, 0.65, 0.18) * CFrame.Angles(math.rad(25), 0, math.rad(-20)), trim)
	end
end

-- A little soldier `s` tall-units (about 3s studs) standing at `cf`.
local function soldier(parent: Instance, ch: Characters.Character, color: Color3, s: number, cf: CFrame)
	local trim = rgb(ch.trim)
	local function at(x: number, y: number, z: number): CFrame
		return cf * CFrame.new(x * s, y * s, z * s)
	end
	-- Limbs that swing when the figure walks carry a Swing direction and a Hinge (the hip or
	-- shoulder, in the limb's own space); see BoardView.animateMove.
	local function limb(size: Vector3, cf2: CFrame, color2: Color3, swing: number, hinge: number)
		local q = part(parent, nil, size, cf2, color2)
		q:SetAttribute("Swing", swing)
		q:SetAttribute("Hinge", Vector3.new(0, hinge, 0))
	end
	limb(Vector3.new(0.3 * s, 0.9 * s, 0.36 * s), at(-0.2, 0.45, 0), DARK, 1, 0.45 * s)
	limb(Vector3.new(0.3 * s, 0.9 * s, 0.36 * s), at(0.2, 0.45, 0), DARK, -1, 0.45 * s)
	part(parent, nil, Vector3.new(0.84 * s, 1.0 * s, 0.46 * s), at(0, 1.4, 0), color)
	part(parent, nil, Vector3.new(0.86 * s, 0.12 * s, 0.48 * s), at(0, 1.0, 0), trim)
	limb(Vector3.new(0.22 * s, 0.85 * s, 0.26 * s), at(-0.54, 1.45, 0), color, -1, 0.38 * s)
	part(parent, nil, Vector3.new(0.22 * s, 0.85 * s, 0.26 * s), at(0.54, 1.45, 0), color)
	ball(parent, 0.66 * s, at(0, 2.2, 0), SKIN)
	ball(parent, 0.09 * s, at(-0.12, 2.25, -0.3), DARK)
	ball(parent, 0.09 * s, at(0.12, 2.25, -0.3), DARK)
	Figures.hat(parent, ch.hat, color, trim, 0.66 * s, at(0, 2.42, 0))
	if ch.weapon == "spear" then
		part(parent, nil, Vector3.new(0.1 * s, 3.0 * s, 0.1 * s), at(0.62, 1.6, -0.1), WOOD)
		part(parent, nil, Vector3.new(0.18 * s, 0.4 * s, 0.06 * s), at(0.62, 3.2, -0.1), STEEL, Enum.Material.Metal)
	elseif ch.weapon == "sabre" then
		part(parent, nil, Vector3.new(0.08 * s, 1.3 * s, 0.14 * s), at(0.66, 2.1, -0.25) * CFrame.Angles(math.rad(-20), 0, 0), STEEL, Enum.Material.Metal)
		part(parent, nil, Vector3.new(0.3 * s, 0.08 * s, 0.1 * s), at(0.66, 1.45, -0.05), trim)
	else
		part(parent, nil, Vector3.new(0.12 * s, 2.3 * s, 0.12 * s), at(0.62, 1.75, -0.1) * CFrame.Angles(math.rad(8), 0, 0), WOOD)
		part(parent, nil, Vector3.new(0.06 * s, 0.4 * s, 0.06 * s), at(0.62, 3.05, -0.05), STEEL, Enum.Material.Metal)
	end
end

local function flag(parent: Instance, color: Color3, trim: Color3, height: number, cf: CFrame, k: number?)
	local s = k or 1
	cylinder(parent, height, 0.16 * s, cf * CFrame.new(0, height / 2, 0), WOOD, Enum.Material.Wood)
	ball(parent, 0.3 * s, cf * CFrame.new(0, height + 0.1 * s, 0), Color3.fromRGB(226, 184, 92), Enum.Material.Metal)
	part(parent, nil, Vector3.new(1.7 * s, 1.05 * s, 0.08 * s), cf * CFrame.new(0.9 * s, height - 0.6 * s, 0), color)
	part(parent, nil, Vector3.new(1.7 * s, 0.22 * s, 0.09 * s), cf * CFrame.new(0.9 * s, height - 0.6 * s, 0), trim)
end

-- An invisible root at the model's origin, so PivotTo and turning work on a plain frame.
local function root(m: Model, cf: CFrame): Part
	local r = part(m, nil, Vector3.new(0.2, 0.2, 0.2), cf, DARK)
	r.Name = "Root"
	r.Transparency = 1
	m.PrimaryPart = r
	return r
end

-- An army: one chunky toy soldier in the power's colour (big head, big hat, short legs, so
-- the silhouette and colour read from across the board), on a thick base with a white rim
-- like a board-game pawn, and a banner on his back. Built to walk (see Swing/Hinge above).
function Figures.army(faction: string, color: Color3, at: Vector3, yaw: number?): Model
	local ch = Characters.get(faction)
	local trim = rgb(ch.trim)
	local m = Instance.new("Model")
	local cf = CFrame.new(at) * CFrame.Angles(0, yaw or math.pi, 0)
	root(m, cf)
	cylinder(m, 0.9, 7.2, cf * CFrame.new(0, 0.45, 0), Color3.new(1, 1, 1))
	cylinder(m, 0.95, 6.4, cf * CFrame.new(0, 0.5, 0), color)
	local s = 3.0
	local top = cf * CFrame.new(0, 0.95, 0)
	local function at2(x: number, y: number, z: number): CFrame
		return top * CFrame.new(x * s, y * s, z * s)
	end
	local function limb(size: Vector3, c: CFrame, col: Color3, swing: number, hinge: number)
		local q = part(m, nil, size, c, col)
		q:SetAttribute("Swing", swing)
		q:SetAttribute("Hinge", Vector3.new(0, hinge, 0))
	end
	local dark = color:Lerp(Color3.new(0, 0, 0), 0.55)
	limb(Vector3.new(0.38 * s, 0.6 * s, 0.42 * s), at2(-0.24, 0.3, 0), dark, 1, 0.3 * s)
	limb(Vector3.new(0.38 * s, 0.6 * s, 0.42 * s), at2(0.24, 0.3, 0), dark, -1, 0.3 * s)
	part(m, nil, Vector3.new(1.05 * s, 0.95 * s, 0.6 * s), at2(0, 1.05, 0), color)
	part(m, nil, Vector3.new(1.07 * s, 0.16 * s, 0.62 * s), at2(0, 0.7, 0), trim)
	part(m, nil, Vector3.new(0.18 * s, 0.95 * s, 0.63 * s), at2(0, 1.05, 0), trim) -- cross strap
	limb(Vector3.new(0.28 * s, 0.85 * s, 0.32 * s), at2(-0.68, 1.1, 0), color, -1, 0.35 * s)
	part(m, nil, Vector3.new(0.28 * s, 0.85 * s, 0.32 * s), at2(0.68, 1.1, -0.1), color)
	ball(m, 1.0 * s, at2(0, 1.95, 0), SKIN)
	ball(m, 0.13 * s, at2(-0.17, 2.0, -0.45), DARK)
	ball(m, 0.13 * s, at2(0.17, 2.0, -0.45), DARK)
	Figures.hat(m, ch.hat, color, trim, 1.05 * s, at2(0, 2.3, 0))
	-- weapon in the right hand, chunky so it reads
	if ch.weapon == "spear" then
		part(m, nil, Vector3.new(0.14 * s, 2.6 * s, 0.14 * s), at2(0.78, 1.5, -0.15), WOOD)
		part(m, nil, Vector3.new(0.3 * s, 0.5 * s, 0.1 * s), at2(0.78, 2.9, -0.15), STEEL, Enum.Material.Metal)
	elseif ch.weapon == "sabre" then
		part(m, nil, Vector3.new(0.12 * s, 1.2 * s, 0.22 * s), at2(0.8, 1.6, -0.35) * CFrame.Angles(math.rad(-25), 0, 0), STEEL, Enum.Material.Metal)
	else
		part(m, nil, Vector3.new(0.16 * s, 2.0 * s, 0.16 * s), at2(0.8, 1.55, -0.15) * CFrame.Angles(math.rad(8), 0, 0), WOOD)
	end
	-- banner on his back
	flag(m, color, trim, 11.5, top * CFrame.new(-1.1, 0, 1.2), 2.2)
	return m
end

-- A fleet: a hull with a captain, masts and sails in the power's colours. Returns the model.
function Figures.fleet(faction: string, color: Color3, at: Vector3, yaw: number?): Model
	local ch = Characters.get(faction)
	local trim = rgb(ch.trim)
	local m = Instance.new("Model")
	local cf = CFrame.new(at) * CFrame.Angles(0, yaw or math.pi, 0)
	root(m, cf)
	part(m, nil, Vector3.new(2.8, 1.1, 5.6), cf * CFrame.new(0, 0.75, 0.3), color:Lerp(Color3.new(0, 0, 0), 0.15))
	part(m, nil, Vector3.new(2.6, 0.12, 5.4), cf * CFrame.new(0, 1.32, 0.3), Color3.fromRGB(196, 150, 96), Enum.Material.WoodPlanks)
	part(m, nil, Vector3.new(0.3, 0.55, 5.7), cf * CFrame.new(1.35, 1.3, 0.3), trim)
	part(m, nil, Vector3.new(0.3, 0.55, 5.7), cf * CFrame.new(-1.35, 1.3, 0.3), trim)
	part(m, nil, Vector3.new(2.95, 0.3, 0.3), cf * CFrame.new(0, 1.3, 3.05), trim)
	part(m, nil, Vector3.new(2.0, 0.9, 2.0), cf * CFrame.new(0, 0.75, -2.45) * CFrame.Angles(0, math.rad(45), 0), WOOD, Enum.Material.Wood)
	part(m, nil, Vector3.new(2.4, 0.5, 1.4), cf * CFrame.new(0, 1.55, 2.4), WOOD:Lerp(Color3.new(0, 0, 0), 0.2), Enum.Material.Wood)
	soldier(m, ch, color, 0.75, cf * CFrame.new(0, 1.8, 2.3))
	local function mast(z: number, height: number)
		cylinder(m, height, 0.22, cf * CFrame.new(0, 1.3 + height / 2, z), WOOD, Enum.Material.Wood)
		if ch.sail == "lateen" then
			triangle(m, (cf * CFrame.new(0, 1.8, z - 1.6)).Position, (cf * CFrame.new(0, 1.3 + height, z + 0.6)).Position,
				(cf * CFrame.new(0, 1.8, z + 1.4)).Position, IVORY, 0.12)
			part(m, nil, Vector3.new(0.13, 0.25, 2.6), cf * CFrame.new(0, 2.0, z - 0.1), color)
		else
			-- billowing back so the sail reads from the camera above
			local sail = cf * CFrame.new(0, 1.6 + height * 0.5, z + 0.3) * CFrame.Angles(math.rad(-35), 0, 0)
			part(m, nil, Vector3.new(3.4, height * 0.62, 0.12), sail, IVORY)
			part(m, nil, Vector3.new(3.42, height * 0.2, 0.13), sail, color)
		end
		part(m, nil, Vector3.new(1.0, 0.6, 0.06), cf * CFrame.new(0.5, 1.15 + height, z), trim)
	end
	if ch.sail == "twin" then
		mast(-1.1, 4.0)
		mast(1.0, 3.2)
	else
		mast(0, 4.6)
	end
	return m
end

-- Strongholds -------------------------------------------------------------------------------

local STONE = Color3.fromRGB(176, 168, 152)
local STONE_DARK = Color3.fromRGB(120, 112, 100)
local SAND = Color3.fromRGB(222, 190, 136)
local BRICK = Color3.fromRGB(170, 70, 56)
local WHITEWASH = Color3.fromRGB(238, 232, 220)
local TERRACOTTA = Color3.fromRGB(196, 98, 58)
local THATCH = Color3.fromRGB(150, 110, 60)
local GOLD = Color3.fromRGB(232, 186, 70)
local NEUTRAL_FLAG = Color3.fromRGB(236, 232, 222)

-- A four-sided roof: apex above the centre of a w x d base at `cf`.
local function pyramid(parent: Instance, cf: CFrame, w: number, d: number, h: number, color: Color3)
	local x, z = w / 2, d / 2
	local apex = (cf * CFrame.new(0, h, 0)).Position
	local corners = {
		(cf * CFrame.new(-x, 0, -z)).Position,
		(cf * CFrame.new(x, 0, -z)).Position,
		(cf * CFrame.new(x, 0, z)).Position,
		(cf * CFrame.new(-x, 0, z)).Position,
	}
	for i = 1, 4 do
		triangle(parent, corners[i], corners[i % 4 + 1], apex, color, 0.12)
	end
end

local function battlements(parent: Instance, cf: CFrame, w: number, d: number, color: Color3)
	local n = math.max(2, math.floor(w / 0.8))
	for i = 0, n - 1 do
		local x = -w / 2 + (i + 0.5) * w / n
		if i % 2 == 0 then
			part(parent, nil, Vector3.new(w / n, 0.4, 0.35), cf * CFrame.new(x, 0.2, -d / 2 + 0.17), color)
			part(parent, nil, Vector3.new(w / n, 0.4, 0.35), cf * CFrame.new(x, 0.2, d / 2 - 0.17), color)
		end
	end
	local m = math.max(2, math.floor(d / 0.8))
	for i = 0, m - 1 do
		local z = -d / 2 + (i + 0.5) * d / m
		if i % 2 == 0 then
			part(parent, nil, Vector3.new(0.35, 0.4, d / m), cf * CFrame.new(-w / 2 + 0.17, 0.2, z), color)
			part(parent, nil, Vector3.new(0.35, 0.4, d / m), cf * CFrame.new(w / 2 - 0.17, 0.2, z), color)
		end
	end
end

local function onion(parent: Instance, cf: CFrame, size: number, color: Color3)
	ball(parent, size, cf * CFrame.new(0, size * 0.45, 0), color)
	cylinder(parent, size * 0.5, size * 0.12, cf * CFrame.new(0, size * 1.05, 0), GOLD, Enum.Material.Metal)
end

-- A flag on a pole standing at `cf`. Returns the cloth, which takes the owner's colour.
local function fortFlag(parent: Instance, cf: CFrame, height: number): BasePart
	cylinder(parent, height, 0.14, cf * CFrame.new(0, height / 2, 0), WOOD, Enum.Material.Wood)
	ball(parent, 0.28, cf * CFrame.new(0, height + 0.08, 0), GOLD, Enum.Material.Metal)
	return part(parent, nil, Vector3.new(1.7, 1.05, 0.1), cf * CFrame.new(0.88, height - 0.58, 0), NEUTRAL_FLAG)
end

-- A small fort in the style of the lands it stands in. Returns the model and its flag cloth.
function Figures.fort(style: string, at: Vector3, yaw: number?): (Model, BasePart)
	local m = Instance.new("Model")
	local cf = CFrame.new(at) * CFrame.Angles(0, yaw or math.pi, 0)
	local cloth: BasePart
	if style == "palisade" then
		-- a ring of sharpened stakes around a longhouse and a watchtower
		for i = 0, 17 do
			local a = i / 18 * math.pi * 2
			if i ~= 0 then
				local pos = cf * CFrame.new(math.sin(a) * 2.7, 0, -math.cos(a) * 2.7)
				cylinder(m, 1.7, 0.5, pos * CFrame.new(0, 0.85, 0), WOOD, Enum.Material.Wood)
				ball(m, 0.42, pos * CFrame.new(0, 1.75, 0), WOOD:Lerp(Color3.new(0, 0, 0), 0.2), Enum.Material.Wood)
			end
		end
		part(m, nil, Vector3.new(2.6, 1.1, 1.6), cf * CFrame.new(-0.4, 0.55, 0.7), WOOD, Enum.Material.Wood)
		pyramid(m, cf * CFrame.new(-0.4, 1.1, 0.7), 2.9, 1.9, 1.0, THATCH)
		for _, c in { { -0.5, -0.5 }, { 0.5, -0.5 }, { -0.5, 0.5 }, { 0.5, 0.5 } } do
			cylinder(m, 3.2, 0.22, cf * CFrame.new(1.2 + c[1], 1.6, -1.0 + c[2]), WOOD, Enum.Material.Wood)
		end
		part(m, nil, Vector3.new(1.5, 0.2, 1.5), cf * CFrame.new(1.2, 3.2, -1.0), WOOD:Lerp(Color3.new(1, 1, 1), 0.1), Enum.Material.WoodPlanks)
		pyramid(m, cf * CFrame.new(1.2, 3.3, -1.0), 1.7, 1.7, 0.9, THATCH)
		cloth = fortFlag(m, cf * CFrame.new(1.2, 4.1, -1.0), 2.2)
	elseif style == "walled" then
		-- a walled hill town: terracotta roofs and a tall bell tower
		part(m, nil, Vector3.new(5.6, 0.4, 5.6), cf * CFrame.new(0, 0.2, 0), STONE_DARK)
		for _, w in { { 0, -2.6, 5.6, 0.4 }, { 0, 2.6, 5.6, 0.4 }, { -2.6, 0, 0.4, 5.6 }, { 2.6, 0, 0.4, 5.6 } } do
			part(m, nil, Vector3.new(w[3], 1.3, w[4]), cf * CFrame.new(w[1], 0.85, w[2]), SAND)
		end
		for _, h in { { -1.3, 1.1, 1.4, 1.0 }, { 0.9, 1.3, 1.6, 1.2 }, { -1.2, -1.0, 1.2, 1.3 } } do
			part(m, nil, Vector3.new(h[3], h[4], 1.2), cf * CFrame.new(h[1], 0.4 + h[4] / 2, h[2]), WHITEWASH)
			pyramid(m, cf * CFrame.new(h[1], 0.4 + h[4], h[2]), h[3] + 0.2, 1.4, 0.5, TERRACOTTA)
		end
		part(m, nil, Vector3.new(1.2, 4.4, 1.2), cf * CFrame.new(1.2, 2.6, -1.1), SAND)
		part(m, nil, Vector3.new(1.3, 0.5, 1.3), cf * CFrame.new(1.2, 4.2, -1.1), DARK)
		pyramid(m, cf * CFrame.new(1.2, 4.8, -1.1), 1.4, 1.4, 1.0, TERRACOTTA)
		cloth = fortFlag(m, cf * CFrame.new(1.2, 5.7, -1.1), 1.9)
	elseif style == "kasbah" then
		-- sandstone walls with tapering corner towers, a dome and a minaret
		part(m, nil, Vector3.new(4.6, 1.9, 4.6), cf * CFrame.new(0, 0.95, 0), SAND)
		part(m, nil, Vector3.new(1.0, 1.2, 0.2), cf * CFrame.new(0, 0.6, -2.32), DARK)
		for _, c in { { -2.3, -2.3 }, { 2.3, -2.3 }, { -2.3, 2.3 }, { 2.3, 2.3 } } do
			part(m, nil, Vector3.new(1.2, 2.6, 1.2), cf * CFrame.new(c[1], 1.3, c[2]), SAND:Lerp(Color3.new(0, 0, 0), 0.08))
			battlements(m, cf * CFrame.new(c[1], 2.6, c[2]), 1.2, 1.2, SAND)
		end
		cylinder(m, 0.8, 2.2, cf * CFrame.new(-0.4, 2.3, 0.4), WHITEWASH)
		ball(m, 2.2, cf * CFrame.new(-0.4, 2.7, 0.4), WHITEWASH)
		cylinder(m, 4.6, 0.75, cf * CFrame.new(1.3, 4.2, -1.3), SAND)
		cylinder(m, 0.3, 1.0, cf * CFrame.new(1.3, 5.6, -1.3), SAND:Lerp(Color3.new(0, 0, 0), 0.15))
		ball(m, 0.8, cf * CFrame.new(1.3, 6.5, -1.3), WHITEWASH)
		cloth = fortFlag(m, cf * CFrame.new(1.3, 6.8, -1.3), 1.6)
	elseif style == "onion" then
		-- red brick walls with round towers under onion domes, and a gold-domed church
		for _, w in { { 0, -2.4, 4.8, 0.45 }, { 0, 2.4, 4.8, 0.45 }, { -2.4, 0, 0.45, 4.8 }, { 2.4, 0, 0.45, 4.8 } } do
			part(m, nil, Vector3.new(w[3], 1.5, w[4]), cf * CFrame.new(w[1], 0.75, w[2]), BRICK)
		end
		local towerColors = { Color3.fromRGB(70, 140, 90), Color3.fromRGB(60, 110, 180), BRICK, Color3.fromRGB(70, 140, 90) }
		for i, c in { { -2.4, -2.4 }, { 2.4, -2.4 }, { -2.4, 2.4 }, { 2.4, 2.4 } } do
			cylinder(m, 2.4, 1.1, cf * CFrame.new(c[1], 1.2, c[2]), BRICK)
			onion(m, cf * CFrame.new(c[1], 2.4, c[2]), 1.0, towerColors[i])
		end
		part(m, nil, Vector3.new(1.8, 3.2, 1.8), cf * CFrame.new(0, 1.6, 0), WHITEWASH)
		cylinder(m, 0.9, 1.3, cf * CFrame.new(0, 3.6, 0), WHITEWASH)
		onion(m, cf * CFrame.new(0, 4.0, 0), 1.6, GOLD)
		cloth = fortFlag(m, cf * CFrame.new(0.95, 3.2, 0.95), 2.6)
	else -- keep: a stone keep inside a curtain wall with round corner turrets
		for _, w in { { 0, -2.4, 4.8, 0.5 }, { 0, 2.4, 4.8, 0.5 }, { -2.4, 0, 0.5, 4.8 }, { 2.4, 0, 0.5, 4.8 } } do
			part(m, nil, Vector3.new(w[3], 1.4, w[4]), cf * CFrame.new(w[1], 0.7, w[2]), STONE)
		end
		battlements(m, cf * CFrame.new(0, 1.4, 0), 5.3, 5.3, STONE)
		part(m, nil, Vector3.new(1.1, 1.1, 0.3), cf * CFrame.new(0, 0.55, -2.55), DARK)
		for _, c in { { -2.4, -2.4 }, { 2.4, -2.4 }, { -2.4, 2.4 }, { 2.4, 2.4 } } do
			cylinder(m, 2.1, 1.3, cf * CFrame.new(c[1], 1.05, c[2]), STONE_DARK)
			pyramid(m, cf * CFrame.new(c[1], 2.1, c[2]), 1.4, 1.4, 1.1, Color3.fromRGB(70, 84, 120))
		end
		part(m, nil, Vector3.new(2.4, 3.8, 2.4), cf * CFrame.new(0, 1.9, 0.2), STONE)
		battlements(m, cf * CFrame.new(0, 3.8, 0.2), 2.4, 2.4, STONE)
		part(m, nil, Vector3.new(0.5, 0.8, 0.1), cf * CFrame.new(0, 2.6, -1.01), DARK)
		cloth = fortFlag(m, cf * CFrame.new(0, 3.8, 0.2), 2.4)
	end
	return m, cloth
end

-- Board tokens -----------------------------------------------------------------------------
-- Chunky game-piece chips seen from straight above: a dark edge, a disc in the power's
-- colour, a white ring and a raised white icon (crossed swords for an army, a ship for a
-- fleet). Flat and bold, so colour and kind read at any zoom. Origin at the bottom centre.
local CHIP_R = 4.6
local WHITE = Color3.fromRGB(255, 255, 255)

local function bar(m: Model, len: number, wide: number, tall: number, cf: CFrame, color: Color3): Part
	return part(m, nil, Vector3.new(wide, tall, len), cf, color)
end

function Figures.token(kind: string, color: Color3, at: Vector3, ghost: boolean?): Model
	local m = Instance.new("Model")
	m.Name = "Token"
	local base = CFrame.new(at)
	root(m, base)
	local edge = color:Lerp(Color3.new(0, 0, 0), 0.45)
	cylinder(m, 1.1, CHIP_R * 2, base * CFrame.new(0, 0.55, 0), edge)
	cylinder(m, 0.4, CHIP_R * 2 - 0.5, base * CFrame.new(0, 1.2, 0), color)
	-- white ring (a white disc with a coloured disc on top)
	cylinder(m, 0.06, CHIP_R * 2 - 1.3, base * CFrame.new(0, 1.43, 0), if ghost then Color3.fromRGB(255, 206, 64) else WHITE)
	cylinder(m, 0.08, CHIP_R * 2 - 2.2, base * CFrame.new(0, 1.46, 0), color)
	local top = base * CFrame.new(0, 1.56, 0)
	local ic = if ghost then Color3.fromRGB(255, 230, 150) else WHITE
	if kind == "fleet" then
		-- hull (a trapezoid: a bar with two wedge ends), mast, sail, pennant
		bar(m, 2.6, 0.9, 0.22, top * CFrame.new(0, 0, 1.2) * CFrame.Angles(0, math.rad(90), 0), ic)
		triangle(m, (top * CFrame.new(-1.3, 0, 0.75)).Position, (top * CFrame.new(-2.1, 0, 0.75)).Position, (top * CFrame.new(-1.3, 0, 1.65)).Position, ic, 0.22)
		triangle(m, (top * CFrame.new(1.3, 0, 0.75)).Position, (top * CFrame.new(2.1, 0, 0.75)).Position, (top * CFrame.new(1.3, 0, 1.65)).Position, ic, 0.22)
		bar(m, 3.0, 0.28, 0.22, top * CFrame.new(0, 0, -0.85), ic)
		triangle(m, (top * CFrame.new(0.3, 0, -2.2)).Position, (top * CFrame.new(0.3, 0, 0.35)).Position, (top * CFrame.new(1.8, 0, 0.35)).Position, ic, 0.22)
		triangle(m, (top * CFrame.new(-0.3, 0, -1.6)).Position, (top * CFrame.new(-0.3, 0, 0.35)).Position, (top * CFrame.new(-1.3, 0, 0.35)).Position, ic, 0.22)
	else
		-- two crossed swords: blade, crossguard, pommel
		for _, a in { 1, -1 } do
			local sw = top * CFrame.Angles(0, math.rad(45) * a, 0)
			bar(m, 3.6, 0.42, 0.22, sw * CFrame.new(0, 0, -0.45), ic)
			bar(m, 0.34, 1.5, 0.24, sw * CFrame.new(0, 0, 1.35), ic)
			bar(m, 0.8, 0.3, 0.22, sw * CFrame.new(0, 0, 1.9), ic)
			cylinder(m, 0.24, 0.55, sw * CFrame.new(0, 0, 2.35), ic)
		end
	end
	if ghost then
		for _, q in m:GetDescendants() do
			if q:IsA("BasePart") and q.Name ~= "Root" then
				q.Transparency = 0.35
			end
		end
	end
	return m
end

-- A fort printed on the board: a flat disc ringed in the owner's colour, with a dark castle
-- silhouette (three towers and a gate). Forts never move, so they're part of the map.
-- Returns the model and the ring part to recolour when the fort changes hands.
-- A supply centre printed on the map: a bronze frame round a cream field. Neutral, the field
-- shows a small ink castle; owned, the owner's flag fills the frame (Figures.setMapFortOwner).
-- Returns the model and its frame ring.
function Figures.mapFort(at: Vector3, r: number): (Model, Part)
	local m = Instance.new("Model")
	m.Name = "MapFort"
	local base = CFrame.new(at)
	local ring = cylinder(m, 0.14, r * 2, base * CFrame.new(0, 0.07, 0), Color3.fromRGB(120, 92, 52), Enum.Material.Metal)
	ring.Name = "Ring"
	cylinder(m, 0.16, r * 2 - 0.5, base * CFrame.new(0, 0.08, 0), Color3.fromRGB(226, 184, 92), Enum.Material.Metal)
	cylinder(m, 0.18, r * 2 - 0.9, base * CFrame.new(0, 0.09, 0), Color3.fromRGB(250, 244, 228))
	local castle = Instance.new("Model")
	castle.Name = "Castle"
	castle.Parent = m
	local ink = Color3.fromRGB(54, 42, 32)
	local top = base * CFrame.new(0, 0.2, 0)
	local k = r / 4.6
	bar(castle, 1.3 * k, 3.6 * k, 0.1, top * CFrame.new(0, 0, 0.55 * k), ink)
	for _, x in { -1.55, 0, 1.55 } do
		local h = if x == 0 then 2.9 else 2.2
		local w = if x == 0 then 1.25 else 1.0
		local z = 1.2 - h / 2
		bar(castle, h * k, w * k, 0.1, top * CFrame.new(x * k, 0, z * k), ink)
		for _, cx in { -w / 3, w / 3 } do
			bar(castle, 0.4 * k, w / 4 * k, 0.1, top * CFrame.new((x + cx) * k, 0, (1.2 - h - 0.2) * k), ink)
		end
	end
	bar(castle, 0.8 * k, 0.6 * k, 0.12, top * CFrame.new(0, 0.01, 0.8 * k), Color3.fromRGB(250, 244, 228))
	m:SetAttribute("R", r)
	return m, ring
end

-- Puts `faction`'s flag in a map fort's frame (nil: back to the neutral castle).
function Figures.setMapFortOwner(m: Model, faction: string?, color: Color3?)
	local old = m:FindFirstChild("Flag")
	if old then
		old:Destroy()
	end
	local castle = m:FindFirstChild("Castle")
	if castle then
		for _, d in castle:GetChildren() do
			if d:IsA("BasePart") then
				d.Transparency = if faction then 1 else 0
			end
		end
	end
	if faction == nil or color == nil then
		return
	end
	local ch = Characters.get(faction)
	local trim = rgb(ch.trim)
	local r = (m:GetAttribute("R") :: number?) or 3.6
	local ri = r - 0.45
	local ring = m:FindFirstChild("Ring") :: BasePart
	local at = ring.Position - Vector3.new(0, 0.07, 0)
	local top = CFrame.new(at) * CFrame.new(0, 0.22, 0)
	local f = Instance.new("Model")
	f.Name = "Flag"
	f.Parent = m
	-- Round like a Diplomacy supply-centre token: the field fills the whole circle and the
	-- pattern is a bold band through the centre, clipped to the circle (each band is built
	-- from thin slices, each as long as the circle is wide at that slice).
	cylinder(f, 0.1, ri * 2, top, color)
	local function band(offset: number, thick: number, angle: number)
		local slices = 6
		local frame = top * CFrame.new(0, 0.07, 0) * CFrame.Angles(0, angle, 0)
		for i = 0, slices - 1 do
			local z0 = offset - thick / 2 + thick * i / slices
			local z1 = z0 + thick / slices
			local far = math.max(math.abs(z0), math.abs(z1))
			if far < ri then
				local len = 2 * math.sqrt(ri * ri - far * far)
				part(f, nil, Vector3.new(len, 0.1, thick / slices + 0.02), frame * CFrame.new(0, 0, (z0 + z1) / 2), trim)
			end
		end
	end
	local t = ri * 0.42
	if ch.flag == "cross" then
		band(0, t, 0)
		band(0, t, math.rad(90))
	elseif ch.flag == "pale" then
		band(0, ri * 0.7, math.rad(90))
	elseif ch.flag == "bend" then
		band(0, t, math.rad(-35))
	elseif ch.flag == "stripes" then
		band(-ri * 0.5, ri * 0.3, 0)
		band(ri * 0.5, ri * 0.3, 0)
	else -- fess: one band across the middle
		band(0, ri * 0.62, 0)
	end
end

return Figures
