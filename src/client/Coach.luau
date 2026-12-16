--!strict
-- Friendly guidance on top of the HUD: a bouncing reminder bubble ("2 units have no orders")
-- and a step-by-step tutorial card for a player's first round.

local TweenService = game:GetService("TweenService")
local Ui = require(script.Parent:WaitForChild("Ui"))
local Sounds = require(script.Parent:WaitForChild("Sounds"))

export type Step = { icon: string, title: string, body: string, onShow: (() -> ())? }

export type Coach = {
	bubble: Frame,
	icon: TextLabel,
	text: TextLabel,
	key: string?,
	card: Frame,
	cardIcon: TextLabel,
	cardTitle: TextLabel,
	cardBody: TextLabel,
	dots: Frame,
	nextButton: TextButton,
	skipButton: TextButton,
	steps: { Step },
	index: number,
	onDone: (() -> ())?,
	touring: boolean,
}

local Coach = {}

local SUNNY = Color3.fromRGB(255, 214, 92)
local INK = Color3.fromRGB(52, 36, 14)

function Coach.new(gui: ScreenGui): Coach
	-- Reminder bubble: bottom centre, above the thumbs on a phone
	local bubble = Instance.new("Frame")
	bubble.Name = "CoachBubble"
	bubble.AnchorPoint = Vector2.new(0.5, 1)
	bubble.Position = UDim2.new(0.5, -160, 1, -24)
	bubble.Size = UDim2.new(0.6, 0, 0, 0)
	bubble.AutomaticSize = Enum.AutomaticSize.Y
	local cap = Instance.new("UISizeConstraint")
	cap.MaxSize = Vector2.new(580, math.huge)
	cap.Parent = bubble
	bubble.BackgroundColor3 = SUNNY
	bubble.Visible = false
	Ui.corner(bubble, 27)
	Ui.stroke(bubble, Color3.new(1, 1, 1), 0, 3)
	Ui.padding(bubble, 20, 12)
	local row = Ui.list(bubble, 10, true)
	row.VerticalAlignment = Enum.VerticalAlignment.Center
	bubble.Parent = gui
	local icon = Ui.text(bubble, "", { TextSize = 30, Size = UDim2.fromOffset(36, 36), AutomaticSize = Enum.AutomaticSize.None, LayoutOrder = 1 })
	local text = Ui.text(bubble, "", {
		TextSize = 17,
		Font = Ui.fonts.bold,
		TextColor3 = INK,
		Size = UDim2.new(1, -46, 0, 0),
		LayoutOrder = 2,
	})

	-- Tutorial card: centred, big and friendly
	local card = Instance.new("Frame")
	card.Name = "CoachCard"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.new(0.5, -160, 0.55, 0)
	card.Size = UDim2.fromOffset(460, 0)
	card.AutomaticSize = Enum.AutomaticSize.Y
	card.BackgroundColor3 = Color3.fromRGB(255, 250, 238)
	card.Visible = false
	Ui.corner(card, 22)
	Ui.stroke(card, SUNNY, 0, 4)
	Ui.padding(card, 24, 20)
	local list = Ui.list(card, 10)
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	card.Parent = gui
	local cardIcon = Ui.text(card, "", { TextSize = 54, TextXAlignment = Enum.TextXAlignment.Center, LayoutOrder = 1 })
	local cardTitle = Ui.text(card, "", {
		TextSize = 26,
		Font = Ui.fonts.title,
		TextColor3 = INK,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 2,
	})
	local cardBody = Ui.text(card, "", {
		TextSize = 17,
		TextColor3 = Color3.fromRGB(90, 72, 50),
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 3,
	})
	local dots = Instance.new("Frame")
	dots.BackgroundTransparency = 1
	dots.Size = UDim2.new(1, 0, 0, 12)
	dots.LayoutOrder = 4
	local dl = Ui.list(dots, 8, true)
	dl.HorizontalAlignment = Enum.HorizontalAlignment.Center
	dots.Parent = card
	local buttons = Instance.new("Frame")
	buttons.BackgroundTransparency = 1
	buttons.Size = UDim2.new(1, 0, 0, 50)
	buttons.LayoutOrder = 5
	local bl = Ui.list(buttons, 10, true)
	bl.HorizontalAlignment = Enum.HorizontalAlignment.Center
	buttons.Parent = card

	local self: Coach = nil :: any
	local skipButton = Ui.button(buttons, "Skip", "ghost", function()
		Coach.finish(self)
	end, { Size = UDim2.fromOffset(120, 48), TextSize = 16, LayoutOrder = 1 })
	skipButton.TextColor3 = Color3.fromRGB(120, 100, 80)
	local nextButton = Ui.button(buttons, "Next  ▶", "primary", function()
		Coach.go(self, self.index + 1)
	end, { Size = UDim2.fromOffset(200, 48), TextSize = 18, LayoutOrder = 2 })
	nextButton.BackgroundColor3 = SUNNY
	nextButton.TextColor3 = INK

	self = {
		bubble = bubble,
		icon = icon,
		text = text,
		key = nil,
		card = card,
		cardIcon = cardIcon,
		cardTitle = cardTitle,
		cardBody = cardBody,
		dots = dots,
		nextButton = nextButton,
		skipButton = skipButton,
		steps = {},
		index = 0,
		onDone = nil,
		touring = false,
	} :: any
	return self
end

-- Show a reminder. Same key = same reminder, so it doesn't bounce again on every refresh.
function Coach.nudge(self: Coach, key: string?, icon: string?, text: string?)
	if key == nil or self.touring then
		self.key = nil
		self.bubble.Visible = false
		return
	end
	self.icon.Text = icon or ""
	self.text.Text = text or ""
	if self.key == key and self.bubble.Visible then
		return
	end
	self.key = key
	self.bubble.Visible = true
	Sounds.play("pop")
	-- pop in, then a little wiggle to catch the eye
	local base = UDim2.new(0.5, -160, 1, -24)
	self.bubble.Position = base + UDim2.fromOffset(0, 40)
	TweenService:Create(self.bubble, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Position = base }):Play()
	task.delay(0.4, function()
		for _, dx in { -6, 6, -4, 4, 0 } do
			if self.key ~= key then
				return
			end
			self.bubble.Position = base + UDim2.fromOffset(dx, 0)
			task.wait(0.05)
		end
	end)
end

-- Start a guided tour. onDone runs when it is finished or skipped.
function Coach.tour(self: Coach, steps: { Step }, onDone: (() -> ())?)
	self.steps = steps
	self.onDone = onDone
	self.touring = true
	self.bubble.Visible = false
	self.card.Visible = true
	Coach.go(self, 1)
end

function Coach.go(self: Coach, index: number)
	if index > #self.steps then
		Coach.finish(self)
		return
	end
	self.index = index
	local step = self.steps[index]
	self.cardIcon.Text = step.icon
	self.cardTitle.Text = step.title
	self.cardBody.Text = step.body
	self.nextButton.Text = if index == #self.steps then "Let's go!" else "Next  ▶"
	self.skipButton.Visible = index < #self.steps
	for _, d in self.dots:GetChildren() do
		if d:IsA("Frame") then
			d:Destroy()
		end
	end
	for i = 1, #self.steps do
		local d = Instance.new("Frame")
		d.Size = UDim2.fromOffset(if i == index then 26 else 10, 10)
		d.BackgroundColor3 = if i == index then SUNNY else Color3.fromRGB(220, 208, 186)
		d.LayoutOrder = i
		Ui.corner(d, 5)
		d.Parent = self.dots
	end
	-- bounce the card in
	local scale = self.card:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	scale.Parent = self.card
	scale.Scale = 0.85
	TweenService:Create(scale, TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	if step.onShow then
		step.onShow()
	end
end

function Coach.finish(self: Coach)
	self.card.Visible = false
	self.touring = false
	local done = self.onDone
	self.onDone = nil
	if done then
		done()
	end
end

return Coach
