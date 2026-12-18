--!strict
-- The museum displays along the lobby's walls: one per power. A life-size soldier in the power's
-- uniform and hat stands on a marble plinth in front of its hanging banner, behind a velvet
-- rope, with a brass plaque telling its story, its motto and what it starts the game with.
--
-- Exhibits.nation(parent, faction, homeNames, cf): `faction` is a map faction ({id, name, color,
-- start}); `cf` is the floor point in front of the wall, facing into the hall (LookVector).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Characters = require(Shared:WaitForChild("Characters"))
local Figures = require(Shared:WaitForChild("Figures"))
local Lore = require(Shared:WaitForChild("Lore"))

local Exhibits = {}

local SKIN = Color3.fromRGB(232, 192, 156)
local DARK = Color3.fromRGB(38, 32, 28)
local LEATHER = Color3.fromRGB(92, 58, 34)
local STEEL = Color3.fromRGB(176, 182, 190)
local WOOD = Color3.fromRGB(104, 70, 42)
local MARBLE = Color3.fromRGB(226, 220, 208)
local MARBLE_DARK = Color3.fromRGB(150, 142, 130)
local GOLD = Color3.fromRGB(201, 158, 72)
local VELVET = Color3.fromRGB(128, 26, 34)
local BRASS_TEXT = Color3.fromRGB(52, 36, 16)

local function rgb(c: { r: number, g: number, b: number }): Color3
	return Color3.fromRGB(c.r, c.g, c.b)
end

local function part(parent: Instance, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	if shape then
		p.Shape = shape
	end
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CastShadow = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local UPRIGHT = CFrame.Angles(0, 0, math.rad(90))

-- A flat triangle (two wedges), `thick` deep, from three points in one plane.
local function triangle(parent: Instance, a: Vector3, b: Vector3, c: Vector3, color: Color3, thick: number)
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local right = ac:Cross(ab).Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	local function wedge(mid: Vector3, edge: Vector3, sign: number)
		local w = Instance.new("WedgePart")
		w.Anchored, w.CanCollide = true, false
		w.Color = color
		w.Material = Enum.Material.Fabric
		w.Size = Vector3.new(thick, height, math.abs(edge:Dot(back)))
		w.CFrame = CFrame.fromMatrix(mid, right * sign, up, back * sign)
		w.Parent = parent
	end
	wedge((a + b) / 2, ab, 1)
	wedge((a + c) / 2, ac, -1)
end

-- A life-size soldier standing at attention on `cf` (feet), facing cf.LookVector.
function Exhibits.soldier(parent: Instance, faction: string, color: Color3, cf: CFrame): Model
	local ch = Characters.get(faction)
	local trim = rgb(ch.trim)
	local m = Instance.new("Model")
	m.Name = "Soldier"
	m.Parent = parent
	local tunic = color:Lerp(Color3.fromRGB(78, 72, 62), 0.28)
	local trousers = color:Lerp(DARK, 0.62)
	local function at(x: number, y: number, z: number): CFrame
		return cf * CFrame.new(x, y, z)
	end
	-- boots and puttees
	for _, side in { -1, 1 } do
		part(m, Vector3.new(0.7, 0.5, 1.15), at(side * 0.42, 0.25, -0.12), DARK, Enum.Material.Leather)
		part(m, Vector3.new(0.68, 1.0, 0.74), at(side * 0.42, 0.95, 0), DARK:Lerp(tunic, 0.4), Enum.Material.Fabric)
		part(m, Vector3.new(0.66, 1.65, 0.74), at(side * 0.42, 2.28, 0), trousers, Enum.Material.Fabric)
		-- stripe down the trouser leg
		part(m, Vector3.new(0.08, 1.6, 0.76), at(side * 0.74, 2.28, 0), trim)
	end
	-- tunic, skirt, belt, cross strap, buttons, collar, epaulettes
	part(m, Vector3.new(1.9, 2.15, 1.0), at(0, 4.15, 0), tunic, Enum.Material.Fabric)
	part(m, Vector3.new(2.0, 0.75, 1.06), at(0, 3.12, 0), tunic, Enum.Material.Fabric)
	part(m, Vector3.new(2.04, 0.28, 1.1), at(0, 3.42, 0), LEATHER, Enum.Material.Leather)
	part(m, Vector3.new(0.34, 0.24, 0.12), at(0, 3.42, -0.56), GOLD, Enum.Material.SmoothPlastic)
	part(m, Vector3.new(0.24, 2.6, 0.08), at(0.1, 4.25, -0.52) * CFrame.Angles(0, 0, math.rad(-38)), LEATHER, Enum.Material.Leather)
	for i = 0, 3 do
		part(m, Vector3.new(0.14, 0.14, 0.14), at(-0.28, 3.8 + i * 0.42, -0.52), GOLD, Enum.Material.SmoothPlastic, Enum.PartType.Ball)
	end
	part(m, Vector3.new(1.0, 0.34, 0.8), at(0, 5.32, 0), trim)
	for _, side in { -1, 1 } do
		part(m, Vector3.new(0.62, 0.16, 0.86), at(side * 0.98, 5.22, 0), trim)
		for k = -1, 1 do
			part(m, Vector3.new(0.06, 0.3, 0.06), at(side * 1.26, 5.06, k * 0.3), GOLD, Enum.Material.SmoothPlastic)
		end
	end
	-- arms hanging at attention (the right hand holds the weapon), cuffs in the trim colour
	for _, side in { -1, 1 } do
		part(m, Vector3.new(0.56, 2.15, 0.62), at(side * 1.24, 4.15, 0), tunic, Enum.Material.Fabric)
		part(m, Vector3.new(0.6, 0.26, 0.66), at(side * 1.24, 3.18, 0), trim)
		part(m, Vector3.new(0.5, 0.5, 0.5), at(side * 1.24, 2.82, -0.02), SKIN, nil, Enum.PartType.Ball)
	end
	-- neck, head, face
	part(m, Vector3.new(0.5, 0.56, 0.56), at(0, 5.6, 0) * UPRIGHT, SKIN, nil, Enum.PartType.Cylinder)
	part(m, Vector3.new(1.16, 1.3, 1.16), at(0, 6.32, 0), SKIN, nil, Enum.PartType.Ball)
	for _, side in { -1, 1 } do
		part(m, Vector3.new(0.13, 0.13, 0.13), at(side * 0.22, 6.42, -0.55), DARK, nil, Enum.PartType.Ball)
		part(m, Vector3.new(0.3, 0.07, 0.07), at(side * 0.22, 6.6, -0.54), DARK)
	end
	part(m, Vector3.new(0.6, 0.12, 0.1), at(0, 6.1, -0.56), DARK:Lerp(LEATHER, 0.3))
	part(m, Vector3.new(0.18, 0.28, 0.2), at(0, 6.3, -0.6), SKIN)
	Figures.hat(m, ch.hat, color, trim, 1.2, at(0, 6.86, 0))
	-- the weapon, held upright at the right side
	if ch.weapon == "spear" then
		part(m, Vector3.new(0.18, 8.6, 0.18), at(1.3, 4.6, -0.3), WOOD, Enum.Material.Wood)
		part(m, Vector3.new(0.4, 1.0, 0.1), at(1.3, 9.3, -0.3), STEEL, Enum.Material.SmoothPlastic)
		part(m, Vector3.new(0.6, 0.12, 0.12), at(1.3, 8.8, -0.3), GOLD, Enum.Material.SmoothPlastic)
	elseif ch.weapon == "sabre" then
		part(m, Vector3.new(0.12, 3.1, 0.22), at(1.1, 5.0, -0.72) * CFrame.Angles(math.rad(-8), 0, 0), STEEL, Enum.Material.SmoothPlastic)
		part(m, Vector3.new(0.5, 0.12, 0.16), at(1.12, 3.4, -0.5), GOLD, Enum.Material.SmoothPlastic)
		-- scabbard on the left hip
		part(m, Vector3.new(0.18, 2.6, 0.3), at(-1.05, 2.4, -0.2) * CFrame.Angles(math.rad(14), 0, 0), DARK, Enum.Material.Leather)
	else
		part(m, Vector3.new(0.28, 1.4, 0.5), at(1.52, 3.1, -0.1), WOOD, Enum.Material.Wood)
		part(m, Vector3.new(0.18, 3.6, 0.2), at(1.52, 5.5, -0.1), DARK, Enum.Material.SmoothPlastic)
		part(m, Vector3.new(0.06, 1.1, 0.12), at(1.52, 7.85, -0.1), STEEL, Enum.Material.SmoothPlastic)
	end
	return m
end

local function surface(p: BasePart, face: Enum.NormalId, ppu: number): SurfaceGui
	local g = Instance.new("SurfaceGui")
	g.Face = face
	g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	g.PixelsPerStud = ppu
	g.LightInfluence = 0.4
	g.Parent = p
	return g
end

local function text(parent: Instance, s: string, font: Enum.Font, y: number, h: number, color: Color3, scaled: boolean?, size: number?): TextLabel
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Position = UDim2.fromScale(0.06, y)
	t.Size = UDim2.fromScale(0.88, h)
	t.Text = s
	t.Font = font
	t.TextColor3 = color
	t.TextWrapped = true
	if scaled == false then
		t.TextSize = size or 24
	else
		t.TextScaled = true
	end
	t.Parent = parent
	return t
end

local function startsWith(faction: any): string
	local fleets, armies = 0, 0
	for _, u in faction.start or {} do
		if u.kind == "fleet" then
			fleets += 1
		else
			armies += 1
		end
	end
	local bits = {}
	if fleets > 0 then
		table.insert(bits, fleets .. (if fleets == 1 then " fleet" else " fleets"))
	end
	if armies > 0 then
		table.insert(bits, armies .. (if armies == 1 then " army" else " armies"))
	end
	return table.concat(bits, ", ")
end

-- The whole display for one power.
function Exhibits.nation(parent: Instance, faction: any, homeNames: { string }, cf: CFrame): Model
	local id = faction.id
	local color = rgb(faction.color)
	local ch = Characters.get(id)
	local trim = rgb(ch.trim)
	local lore = Lore.get(id)
	local m = Instance.new("Model")
	m.Name = "Exhibit" .. id
	m.Parent = parent
	local function at(x: number, y: number, z: number): CFrame
		return cf * CFrame.new(x, y, z)
	end

	-- hanging banner on the wall behind (local +Z is toward the wall)
	part(m, Vector3.new(8.4, 0.5, 0.5), at(0, 25.2, 7.2), GOLD, Enum.Material.SmoothPlastic)
	part(m, Vector3.new(7, 15, 0.2), at(0, 17.5, 7.4), color, Enum.Material.Fabric)
	-- the power's flag pattern on the banner (the same designs as the board's forts)
	local function band(size: Vector3, x: number, y: number, rot: number?)
		part(m, Vector3.new(size.X, size.Y, 0.22), at(x, y, 7.36) * CFrame.Angles(0, 0, rot or 0), trim, Enum.Material.Fabric)
	end
	local style = (ch :: any).flag
	if style == "cross" then
		band(Vector3.new(7, 1.6, 0), 0, 20)
		band(Vector3.new(1.6, 15, 0), 0, 17.5)
	elseif style == "pale" then
		band(Vector3.new(7 / 3, 15, 0), 0, 17.5)
	elseif style == "bend" then
		band(Vector3.new(1.6, math.sqrt(7 * 7 + 15 * 15) - 2.4, 0), 0, 17.5, math.atan2(7, 15))
	elseif style == "stripes" then
		band(Vector3.new(7, 2.5, 0), 0, 22.5)
		band(Vector3.new(7, 2.5, 0), 0, 12.5)
	else -- fess
		band(Vector3.new(7, 5, 0), 0, 17.5)
	end
	-- pointed lower end
	triangle(m, at(-3.5, 10, 7.4).Position, at(3.5, 10, 7.4).Position, at(0, 7.4, 7.4).Position, color, 0.2)

	-- plinth and soldier
	part(m, Vector3.new(5.4, 0.4, 5.4), at(0, 0.2, 0), MARBLE_DARK, Enum.Material.Marble).CanCollide = true
	part(m, Vector3.new(4.8, 1.4, 4.8), at(0, 1.1, 0), MARBLE, Enum.Material.Marble).CanCollide = true
	part(m, Vector3.new(5.0, 0.25, 5.0), at(0, 1.85, 0), GOLD, Enum.Material.SmoothPlastic)
	Exhibits.soldier(m, id, color, at(0, 1.98, 0))

	-- velvet rope between two brass posts
	for _, side in { -1, 1 } do
		part(m, Vector3.new(0.36, 3.0, 0.36), at(side * 3.6, 1.5, -3.6) * UPRIGHT, GOLD, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder).CanCollide = true
		part(m, Vector3.new(1.2, 0.2, 1.2), at(side * 3.6, 0.1, -3.6), GOLD, Enum.Material.SmoothPlastic)
		part(m, Vector3.new(0.6, 0.6, 0.6), at(side * 3.6, 3.15, -3.6), GOLD, Enum.Material.SmoothPlastic, Enum.PartType.Ball)
		part(m, Vector3.new(3.75, 0.24, 0.24), at(side * 1.8, 2.55, -3.6) * CFrame.Angles(0, 0, side * math.rad(-9)), VELVET, Enum.Material.Fabric, Enum.PartType.Cylinder)
	end

	-- brass plaque on a lectern in front of the rope, tilted toward the reader
	part(m, Vector3.new(0.5, 2.2, 0.5), at(0, 1.1, -5.4), GOLD, Enum.Material.SmoothPlastic)
	local plaque = part(m, Vector3.new(5.4, 3.4, 0.25), at(0, 2.8, -5.5) * CFrame.Angles(math.rad(50), 0, 0), Color3.fromRGB(214, 176, 98), Enum.Material.SmoothPlastic)
	plaque.Name = "Plaque"
	plaque.CanCollide = true
	local g = surface(plaque, Enum.NormalId.Front, 60)
	local title = if lore then lore.title else faction.name
	text(g, string.upper(title), Enum.Font.Garamond, 0.04, 0.14, BRASS_TEXT)
	text(g, "“" .. ch.motto .. "”", Enum.Font.Garamond, 0.18, 0.08, Color3.fromRGB(110, 40, 30))
	if lore then
		text(g, lore.lore, Enum.Font.Merriweather, 0.29, 0.34, BRASS_TEXT)
		text(g, lore.tip, Enum.Font.GothamBold, 0.65, 0.13, Color3.fromRGB(70, 46, 18))
	end
	text(g, "Starts with " .. startsWith(faction) .. "  ·  Homes: " .. table.concat(homeNames, ", "), Enum.Font.GothamMedium, 0.82, 0.12, BRASS_TEXT)
	-- the power's colour along the plaque's top edge
	part(m, Vector3.new(5.4, 0.3, 0.3), plaque.CFrame * CFrame.new(0, 1.75, 0), color)

	-- a sconce on each side of the banner
	for _, side in { -1, 1 } do
		part(m, Vector3.new(0.4, 1.2, 0.6), at(side * 6.2, 13, 7.5), GOLD, Enum.Material.SmoothPlastic)
		local flame = part(m, Vector3.new(0.4, 0.6, 0.4), at(side * 6.2, 13.9, 7.2), Color3.fromRGB(255, 214, 150), Enum.Material.Neon, Enum.PartType.Ball)
		local light = Instance.new("PointLight")
		light.Range = 12
		light.Brightness = 0.5
		light.Color = Color3.fromRGB(255, 200, 140)
		light.Parent = flame
	end
	-- a soft light from the hall side, so the soldier's face is lit from the front
	local lamp = part(m, Vector3.new(0.5, 0.5, 0.5), at(0, 11, -7), GOLD)
	lamp.Transparency = 1
	lamp.CastShadow = false
	local spot = Instance.new("SpotLight")
	spot.Face = Enum.NormalId.Back
	spot.Angle = 50
	spot.Range = 16
	spot.Brightness = 1.2
	spot.Color = Color3.fromRGB(255, 236, 210)
	spot.Shadows = false
	spot.Parent = lamp
	lamp.CFrame = CFrame.lookAt(at(0, 11, -7).Position, at(0, 7.5, 0).Position) * CFrame.Angles(0, math.pi, 0)
	return m
end

return Exhibits
