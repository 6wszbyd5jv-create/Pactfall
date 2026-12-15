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
	part(parent, nil, Vector3.new(0.3 * s, 0.9 * s, 0.36 * s), at(-0.2, 0.45, 0), DARK)
	part(parent, nil, Vector3.new(0.3 * s, 0.9 * s, 0.36 * s), at(0.2, 0.45, 0), DARK)
	part(parent, nil, Vector3.new(0.84 * s, 1.0 * s, 0.46 * s), at(0, 1.4, 0), color)
	part(parent, nil, Vector3.new(0.86 * s, 0.12 * s, 0.48 * s), at(0, 1.0, 0), trim)
	part(parent, nil, Vector3.new(0.22 * s, 0.85 * s, 0.26 * s), at(-0.54, 1.45, 0), color)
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

local function flag(parent: Instance, color: Color3, trim: Color3, height: number, cf: CFrame)
	cylinder(parent, height, 0.16, cf * CFrame.new(0, height / 2, 0), WOOD, Enum.Material.Wood)
	ball(parent, 0.3, cf * CFrame.new(0, height + 0.1, 0), Color3.fromRGB(226, 184, 92), Enum.Material.Metal)
	part(parent, nil, Vector3.new(1.7, 1.05, 0.08), cf * CFrame.new(0.9, height - 0.6, 0), color)
	part(parent, nil, Vector3.new(1.7, 0.22, 0.09), cf * CFrame.new(0.9, height - 0.6, 0), trim)
end

-- An army: a squad of three soldiers and a flag on a round base. Returns the model.
function Figures.army(faction: string, color: Color3, at: Vector3, yaw: number?): Model
	local ch = Characters.get(faction)
	local trim = rgb(ch.trim)
	local m = Instance.new("Model")
	local cf = CFrame.new(at) * CFrame.Angles(0, yaw or math.pi, 0)
	local base = cylinder(m, 0.5, 6.4, cf * CFrame.new(0, 0.25, 0), color:Lerp(Color3.new(0, 0, 0), 0.45))
	cylinder(m, 0.3, 5.8, cf * CFrame.new(0, 0.62, 0), color:Lerp(Color3.new(1, 1, 1), 0.15))
	local top = cf * CFrame.new(0, 0.77, 0)
	soldier(m, ch, color, 1.25, top * CFrame.new(0, 0, -1.2))
	soldier(m, ch, color, 1.1, top * CFrame.new(-1.75, 0, 0.8))
	soldier(m, ch, color, 1.1, top * CFrame.new(1.75, 0, 0.8))
	flag(m, color, trim, 6.2, top * CFrame.new(-0.3, 0, 2.1))
	m.PrimaryPart = base
	return m
end

-- A fleet: a hull with a captain, masts and sails in the power's colours. Returns the model.
function Figures.fleet(faction: string, color: Color3, at: Vector3, yaw: number?): Model
	local ch = Characters.get(faction)
	local trim = rgb(ch.trim)
	local m = Instance.new("Model")
	local cf = CFrame.new(at) * CFrame.Angles(0, yaw or math.pi, 0)
	local hull = part(m, nil, Vector3.new(2.8, 1.1, 5.6), cf * CFrame.new(0, 0.75, 0.3), WOOD, Enum.Material.Wood)
	part(m, nil, Vector3.new(2.6, 0.12, 5.4), cf * CFrame.new(0, 1.32, 0.3), Color3.fromRGB(196, 150, 96), Enum.Material.WoodPlanks)
	part(m, nil, Vector3.new(0.3, 0.55, 5.7), cf * CFrame.new(1.35, 1.3, 0.3), color)
	part(m, nil, Vector3.new(0.3, 0.55, 5.7), cf * CFrame.new(-1.35, 1.3, 0.3), color)
	part(m, nil, Vector3.new(2.95, 0.3, 0.3), cf * CFrame.new(0, 1.3, 3.05), color)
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
			part(m, nil, Vector3.new(3.2, height * 0.6, 0.12), sail, color:Lerp(Color3.new(1, 1, 1), 0.2))
			part(m, nil, Vector3.new(3.22, height * 0.13, 0.13), sail, trim)
		end
		part(m, nil, Vector3.new(1.0, 0.6, 0.06), cf * CFrame.new(0.5, 1.15 + height, z), trim)
	end
	if ch.sail == "twin" then
		mast(-1.1, 4.0)
		mast(1.0, 3.2)
	else
		mast(0, 4.6)
	end
	m.PrimaryPart = hull
	return m
end

return Figures
