--!strict
-- Shared look for Pactfall's screen UI: a dark war-table palette with brass accents,
-- rounded cards, soft outlines and buttons that respond to hover and press.

local TweenService = game:GetService("TweenService")

local Ui = {}

Ui.colors = {
	-- bright, toy-box colours on a deep indigo base
	bg = Color3.fromRGB(32, 36, 78),
	card = Color3.fromRGB(46, 52, 104),
	cardHi = Color3.fromRGB(60, 68, 128),
	line = Color3.fromRGB(255, 255, 255),
	text = Color3.fromRGB(250, 248, 240),
	muted = Color3.fromRGB(178, 184, 220),
	brass = Color3.fromRGB(255, 202, 72),
	good = Color3.fromRGB(70, 196, 110),
	bad = Color3.fromRGB(236, 84, 72),
	calm = Color3.fromRGB(72, 160, 236),
	neutral = Color3.fromRGB(78, 88, 148),
}

Ui.fonts = {
	-- Builder Sans: Roblox's own UI face, clear at small sizes and on phones
	title = Enum.Font.BuilderSansExtraBold,
	bold = Enum.Font.BuilderSansBold,
	medium = Enum.Font.BuilderSansMedium,
	body = Enum.Font.BuilderSansMedium,
	mono = Enum.Font.RobotoMono,
	button = Enum.Font.BuilderSansBold,
}

local Sounds = require(script.Parent:WaitForChild("Sounds"))

function Ui.corner(inst: GuiObject, radius: number?)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 10)
	c.Parent = inst
end

function Ui.stroke(inst: GuiObject, color: Color3?, transparency: number?, thickness: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Color = color or Ui.colors.line
	s.Transparency = transparency or 0.88
	s.Thickness = thickness or 1
	s.Parent = inst
	return s
end

function Ui.padding(inst: GuiObject, px: number, py: number?)
	local p = Instance.new("UIPadding")
	p.PaddingLeft, p.PaddingRight = UDim.new(0, px), UDim.new(0, px)
	p.PaddingTop, p.PaddingBottom = UDim.new(0, py or px), UDim.new(0, py or px)
	p.Parent = inst
end

function Ui.list(inst: GuiObject, gap: number?, horizontal: boolean?): UIListLayout
	local l = Instance.new("UIListLayout")
	l.Padding = UDim.new(0, gap or 6)
	l.SortOrder = Enum.SortOrder.LayoutOrder
	if horizontal then
		l.FillDirection = Enum.FillDirection.Horizontal
		l.VerticalAlignment = Enum.VerticalAlignment.Center
	end
	l.Parent = inst
	return l
end

-- Soft top-to-bottom sheen on a surface.
function Ui.sheen(inst: GuiObject, strength: number?)
	local g = Instance.new("UIGradient")
	local s = strength or 0.12
	g.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1 - s, 1 - s, 1 - s))
	g.Rotation = 90
	g.Parent = inst
end

-- Toy-like shading: bright top, darker lip along the bottom, like a raised plastic button.
function Ui.raised(inst: GuiObject)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)),
		ColorSequenceKeypoint.new(0.55, Color3.new(0.92, 0.92, 0.92)),
		ColorSequenceKeypoint.new(0.8, Color3.new(0.84, 0.84, 0.84)),
		ColorSequenceKeypoint.new(0.81, Color3.new(0.68, 0.68, 0.68)),
		ColorSequenceKeypoint.new(1, Color3.new(0.62, 0.62, 0.62)),
	})
	g.Rotation = 90
	g.Parent = inst
end

-- A rounded panel.
function Ui.card(parent: Instance, props: { [string]: any }?): Frame
	local f = Instance.new("Frame")
	f.BackgroundColor3 = Ui.colors.card
	f.BackgroundTransparency = 0.06
	f.BorderSizePixel = 0
	f.Size = UDim2.new(1, 0, 0, 0)
	f.AutomaticSize = Enum.AutomaticSize.Y
	for k, v in props or {} do
		(f :: any)[k] = v
	end
	Ui.corner(f, 16)
	Ui.stroke(f, Color3.fromRGB(12, 14, 36), 0.15, 2.5)
	Ui.sheen(f, 0.12)
	f.Parent = parent
	return f
end

function Ui.text(parent: Instance, text: string, props: { [string]: any }?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = UDim2.new(1, 0, 0, 0)
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.TextWrapped = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Font = Ui.fonts.body
	l.TextSize = 15
	l.TextColor3 = Ui.colors.text
	l.RichText = true
	l.Text = text
	for k, v in props or {} do
		(l :: any)[k] = v
	end
	l.Parent = parent
	return l
end

-- Small capitals heading inside a card.
function Ui.heading(parent: Instance, text: string, order: number?): TextLabel
	return Ui.text(parent, string.upper(text), {
		Font = Ui.fonts.button,
		TextSize = 15,
		TextColor3 = Ui.colors.brass,
		LayoutOrder = order or 0,
	})
end

-- A button with hover and press feedback. style: "primary" | "good" | "bad" | "calm" | "ghost" | "neutral"
-- style may also be a Color3 (e.g. a power's colour).
function Ui.button(parent: Instance, text: string, style: (string | Color3)?, onClick: () -> (), props: { [string]: any }?): TextButton
	local base = if typeof(style) == "Color3" then style else ({
		primary = Ui.colors.brass,
		good = Ui.colors.good,
		bad = Ui.colors.bad,
		calm = Ui.colors.calm,
		ghost = Ui.colors.cardHi,
		neutral = Ui.colors.neutral,
	})[(style :: string?) or "neutral"] or Ui.colors.neutral
	local b = Instance.new("TextButton")
	b.AutoButtonColor = false
	b.BackgroundColor3 = base
	b.BorderSizePixel = 0
	b.Size = UDim2.new(1, 0, 0, 40)
	b.Font = Ui.fonts.button
	b.TextSize = 17
	b.TextWrapped = true
	b.TextColor3 = if style == "primary" then Color3.fromRGB(60, 36, 8) else Ui.colors.text
	b.TextStrokeColor3 = Color3.new(0, 0, 0)
	b.TextStrokeTransparency = if style == "primary" or style == "ghost" then 1 else 0.7
	b.Text = text
	for k, v in props or {} do
		(b :: any)[k] = v
	end
	Ui.corner(b, 12)
	Ui.raised(b)
	Ui.stroke(b, base:Lerp(Color3.new(0, 0, 0), 0.6), 0, 2.5)
	local scale = Instance.new("UIScale")
	scale.Parent = b
	local quick = TweenInfo.new(0.1)
	local bounce = TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	b.MouseEnter:Connect(function()
		TweenService:Create(b, quick, { BackgroundColor3 = base:Lerp(Color3.new(1, 1, 1), 0.12) }):Play()
		TweenService:Create(scale, quick, { Scale = 1.03 }):Play()
	end)
	b.MouseLeave:Connect(function()
		TweenService:Create(b, quick, { BackgroundColor3 = base }):Play()
		TweenService:Create(scale, quick, { Scale = 1 }):Play()
	end)
	b.MouseButton1Down:Connect(function()
		TweenService:Create(scale, quick, { Scale = 0.93 }):Play()
	end)
	b.Activated:Connect(function()
		Sounds.play("click")
		scale.Scale = 0.93
		TweenService:Create(scale, bounce, { Scale = 1 }):Play()
		onClick()
	end)
	b.Parent = parent
	return b
end

-- A rounded pill with a coloured dot, for faction chips.
function Ui.chip(parent: Instance, text: string, dot: Color3, props: { [string]: any }?): Frame
	local f = Instance.new("Frame")
	f.BackgroundColor3 = Ui.colors.card
	f.BackgroundTransparency = 0.1
	f.Size = UDim2.new(0, 0, 0, 28)
	f.AutomaticSize = Enum.AutomaticSize.X
	for k, v in props or {} do
		(f :: any)[k] = v
	end
	Ui.corner(f, 14)
	Ui.stroke(f, Color3.fromRGB(12, 14, 36), 0.2, 2)
	Ui.padding(f, 10, 0)
	Ui.list(f, 6, true)
	local d = Instance.new("Frame")
	d.Size = UDim2.fromOffset(10, 10)
	d.BackgroundColor3 = dot
	d.LayoutOrder = 1
	Ui.corner(d, 5)
	d.Parent = f
	local l = Instance.new("TextLabel")
	l.Name = "Label"
	l.BackgroundTransparency = 1
	l.Size = UDim2.new(0, 0, 1, 0)
	l.AutomaticSize = Enum.AutomaticSize.X
	l.Font = Ui.fonts.button
	l.TextSize = 15
	l.TextColor3 = Ui.colors.text
	l.RichText = true
	l.Text = text
	l.LayoutOrder = 2
	l.Parent = f
	f.Parent = parent
	return f
end

-- Fade a GuiObject (and its text) in or out.
function Ui.fade(inst: GuiObject, visible: boolean, seconds: number?)
	local info = TweenInfo.new(seconds or 0.2)
	if visible then
		inst.Visible = true
	end
	local goal: { [string]: any } = { BackgroundTransparency = if visible then 0.06 else 1 }
	if inst:IsA("TextLabel") or inst:IsA("TextButton") then
		goal.TextTransparency = if visible then 0 else 1
	end
	local t = TweenService:Create(inst, info, goal)
	t:Play()
	if not visible then
		t.Completed:Connect(function()
			inst.Visible = false
		end)
	end
end

return Ui
