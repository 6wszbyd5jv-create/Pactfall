--!strict
-- Screen layout for the board: top bar (round, phase, clock), faction strip, side panel with
-- a pinned footer, toast line, attack-or-support sheet, playback caption and game-over card.

local TweenService = game:GetService("TweenService")
local Ui = require(script.Parent:WaitForChild("Ui"))
local Sounds = require(script.Parent:WaitForChild("Sounds"))

local C = Ui.colors

export type Hud = {
	gui: ScreenGui,
	roundText: TextLabel,
	phaseText: TextLabel,
	clockText: TextLabel,
	finalBadge: TextLabel,
	strip: Frame,
	panel: Frame,
	footer: Frame,
	toastFrame: Frame,
	toastText: TextLabel,
	sheet: Frame,
	caption: Frame,
	captionStep: TextLabel,
	captionText: TextLabel,
	chip: TextLabel,
	speedButton: TextButton,
	skipButton: TextButton,
	mineButton: TextButton,
	overlay: Frame,
	overlayTitle: TextLabel,
	overlayBody: TextLabel,
	overlayReplay: TextButton, -- "Watch the war again": BoardController wires it
	helpButton: TextButton,
	help: Frame,
	splashTitle: TextLabel,
	splashSub: TextLabel,
}

local Hud = {}

function Hud.new(parent: Instance): Hud
	local gui = Instance.new("ScreenGui")
	gui.Name = "PactfallHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	-- Top bar: ROUND 3 / 10 · Orders & talks · 4:12
	local top = Instance.new("Frame")
	-- Everything sits at the edges so the middle of the board stays clear: the top bar,
	-- the power list and the to-do pills run down the left edge under the profile chip.
	top.AnchorPoint = Vector2.new(0, 0)
	top.Position = UDim2.new(0, 14, 0, 118) -- below Roblox's own top bar and the profile row
	top.Size = UDim2.fromOffset(400, 46)
	top.BackgroundColor3 = C.bg
	top.BackgroundTransparency = 0.08
	Ui.corner(top, 26)
	Ui.stroke(top, C.brass, 0.55, 1.5)
	Ui.sheen(top, 0.25)
	Ui.padding(top, 22, 0)
	top.Parent = gui

	local roundText = Ui.text(top, "", {
		Size = UDim2.new(0.33, 0, 1, 0),
		AutomaticSize = Enum.AutomaticSize.None,
		Font = Ui.fonts.title,
		TextSize = 18,
		TextColor3 = C.brass,
		TextWrapped = false,
	})
	local phaseText = Ui.text(top, "", {
		Size = UDim2.new(0.4, 0, 1, 0),
		Position = UDim2.new(0.33, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.None,
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = Ui.fonts.medium,
		TextSize = 16,
		TextColor3 = C.muted,
		TextWrapped = false,
	})
	local clockText = Ui.text(top, "", {
		Size = UDim2.new(0.27, 0, 1, 0),
		Position = UDim2.new(0.73, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.None,
		TextXAlignment = Enum.TextXAlignment.Right,
		Font = Ui.fonts.mono,
		TextSize = 26,
		TextWrapped = false,
	})
	local finalBadge = Ui.text(gui, "FINAL ROUND", {
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.new(0, 470, 0, 129),
		Size = UDim2.fromOffset(150, 24),
		AutomaticSize = Enum.AutomaticSize.None,
		TextXAlignment = Enum.TextXAlignment.Center,
		BackgroundTransparency = 0,
		BackgroundColor3 = C.brass,
		TextColor3 = C.bg,
		Font = Ui.fonts.title,
		TextSize = 13,
		Visible = false,
	})
	Ui.corner(finalBadge, 12)

	-- Faction strip: one chip per power with its stronghold count
	local strip = Instance.new("Frame")
	strip.AnchorPoint = Vector2.new(0, 0)
	strip.Position = UDim2.new(0, 14, 0, 174)
	strip.Size = UDim2.fromOffset(240, 0)
	strip.AutomaticSize = Enum.AutomaticSize.Y
	strip.BackgroundTransparency = 1
	local stripLayout = Ui.list(strip, 5)
	stripLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	strip.Parent = gui

	-- No side panel: the board is the order list. Screen corners each have one job:
	--   bottom right: the action dock (READY, peace switch, replay)
	--   bottom centre: the action slot (selected unit, retreats, disbands, attack-or-support)
	--   top centre, under the strip: to-do pills and the playback caption
	--   bottom left: the build dock
	local footer = Instance.new("Frame")
	footer.Name = "ActionDock"
	footer.AnchorPoint = Vector2.new(1, 1)
	footer.Position = UDim2.new(1, -14, 1, -14)
	footer.Size = UDim2.fromOffset(240, 0)
	footer.AutomaticSize = Enum.AutomaticSize.Y
	footer.BackgroundColor3 = C.bg
	footer.BackgroundTransparency = 0.12
	Ui.corner(footer, 18)
	Ui.stroke(footer)
	Ui.padding(footer, 10)
	local dockList = Ui.list(footer, 8)
	dockList.VerticalAlignment = Enum.VerticalAlignment.Bottom
	footer.Parent = gui

	local panel = Instance.new("Frame")
	panel.Name = "ActionSlot"
	panel.AnchorPoint = Vector2.new(0.5, 1)
	panel.Position = UDim2.new(0.5, 0, 1, -70)
	panel.Size = UDim2.fromOffset(420, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.BackgroundTransparency = 1
	local slotList = Ui.list(panel, 8)
	slotList.VerticalAlignment = Enum.VerticalAlignment.Bottom
	panel.Parent = gui

	-- Toast line
	local toastFrame = Instance.new("Frame")
	toastFrame.AnchorPoint = Vector2.new(0.5, 1)
	toastFrame.Position = UDim2.new(0.5, 0, 1, -18)
	toastFrame.Size = UDim2.fromOffset(0, 40)
	toastFrame.AutomaticSize = Enum.AutomaticSize.X
	toastFrame.BackgroundColor3 = C.bg
	toastFrame.BackgroundTransparency = 0.08
	toastFrame.Visible = false
	Ui.corner(toastFrame, 20)
	Ui.stroke(toastFrame, C.brass, 0.6)
	Ui.padding(toastFrame, 18, 0)
	toastFrame.Parent = gui
	local toastText = Ui.text(toastFrame, "", {
		Size = UDim2.new(0, 0, 1, 0),
		AutomaticSize = Enum.AutomaticSize.X,
		TextWrapped = false,
		Font = Ui.fonts.medium,
		TextSize = 16,
	})

	-- Attack-or-support sheet
	local sheet = Ui.card(gui, {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -70),
		Size = UDim2.fromOffset(380, 0),
		BackgroundColor3 = C.bg,
		Visible = false,
	})
	Ui.padding(sheet, 14)
	Ui.list(sheet, 8)

	-- Playback caption
	local caption = Ui.card(gui, {
		-- bottom centre during replays (the action slot is hidden then)
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -16),
		Size = UDim2.new(0, 620, 0, 0),
		BackgroundColor3 = C.bg,
		Visible = false,
	})
	Ui.padding(caption, 16, 12)
	Ui.list(caption, 8)
	local captionStep = Ui.heading(caption, "", 1)
	local captionText = Ui.text(caption, "", {
		LayoutOrder = 2,
		Font = Ui.fonts.medium,
		TextSize = 20,
	})
	local row = Instance.new("Frame")
	row.LayoutOrder = 3
	row.Size = UDim2.new(1, 0, 0, 30)
	row.BackgroundTransparency = 1
	Ui.list(row, 8, true)
	row.Parent = caption
	local chip = Ui.text(row, "", {
		Size = UDim2.fromOffset(84, 28),
		AutomaticSize = Enum.AutomaticSize.None,
		TextXAlignment = Enum.TextXAlignment.Center,
		BackgroundTransparency = 0,
		BackgroundColor3 = C.brass,
		TextColor3 = C.bg,
		Font = Ui.fonts.title,
		TextSize = 15,
		LayoutOrder = 1,
	})
	Ui.corner(chip, 14)
	local function small(text: string, order: number): TextButton
		return Ui.button(row, text, "ghost", function() end, {
			Size = UDim2.fromOffset(120, 28),
			TextSize = 13,
			LayoutOrder = order,
		})
	end
	local mineButton = small("Only my battles", 2)
	local speedButton = small("2x speed", 3)
	local skipButton = small("Skip ▸▸", 4)

	-- Game-over card
	local overlay = Ui.card(gui, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.fromOffset(460, 0),
		BackgroundColor3 = C.bg,
		Visible = false,
	})
	Ui.stroke(overlay, C.brass, 0.3, 2)
	Ui.padding(overlay, 24)
	Ui.list(overlay, 10).HorizontalAlignment = Enum.HorizontalAlignment.Center
	local overlayTitle = Ui.text(overlay, "", {
		Font = Ui.fonts.title,
		TextSize = 30,
		TextColor3 = C.brass,
		TextXAlignment = Enum.TextXAlignment.Center,
		LayoutOrder = 1,
	})
	local overlayBody = Ui.text(overlay, "", {
		TextSize = 17,
		TextXAlignment = Enum.TextXAlignment.Center,
		LayoutOrder = 2,
	})
	local overlayReplay = Ui.button(overlay, "▶ Watch the war again", "primary", function() end, {
		Size = UDim2.fromOffset(240, 38),
		LayoutOrder = 3,
		Visible = false,
	})
	Ui.button(overlay, "Close", "ghost", function()
		overlay.Visible = false
	end, { Size = UDim2.fromOffset(140, 34), LayoutOrder = 4 })

	-- "?" help button beside the top bar, and the help card it toggles
	local helpButton = Ui.button(gui, "?", "ghost", function() end, {
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.new(0, 420, 0, 119),
		Size = UDim2.fromOffset(44, 44),
		Font = Ui.fonts.title,
		TextSize = 20,
	})
	Ui.corner(helpButton, 22)
	local help = Ui.card(gui, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.fromOffset(440, 0),
		BackgroundColor3 = C.bg,
		Visible = false,
	})
	Ui.padding(help, 18)
	Ui.list(help, 6)
	Ui.heading(help, "How to play", 0)
	for i, line in {
		"👆  <b>Drag</b> a unit to a glowing space to move.",
		"🤝  Drag onto a space you're attacking to <b>help</b>.",
		"🛡️  Drag onto your own unit to help it <b>hold</b>.",
		"⛵  Drag an army across your fleets to <b>ferry</b>.",
		"🏗️  Extra forts = <b>new units</b>. Place them from the bottom left.",
		"✅  Tap <b>READY</b> (bottom right) when done.",
		"🖱️  Pan: right-drag (or drag the map, or WASD). Zoom: wheel.",
	} do
		Ui.text(help, line, { TextSize = 15, LayoutOrder = i })
	end
	helpButton.Activated:Connect(function()
		help.Visible = not help.Visible
	end)

	-- Big centred splash ("ROUND 4", "ORDERS REVEALED")
	local splashTitle = Ui.text(gui, "", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.4, 0),
		Size = UDim2.fromOffset(700, 80),
		AutomaticSize = Enum.AutomaticSize.None,
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = Ui.fonts.title,
		TextSize = 64,
		TextColor3 = C.brass,
		TextStrokeColor3 = C.bg,
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	})
	local splashSub = Ui.text(gui, "", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.4, 56),
		Size = UDim2.fromOffset(700, 30),
		AutomaticSize = Enum.AutomaticSize.None,
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = Ui.fonts.medium,
		TextSize = 22,
		TextColor3 = C.text,
		TextTransparency = 1,
	})

	gui.Parent = parent
	return {
		helpButton = helpButton,
		help = help,
		splashTitle = splashTitle,
		splashSub = splashSub,
		gui = gui,
		roundText = roundText,
		phaseText = phaseText,
		clockText = clockText,
		finalBadge = finalBadge,
		strip = strip,
		panel = panel,
		footer = footer,
		toastFrame = toastFrame,
		toastText = toastText,
		sheet = sheet,
		caption = caption,
		captionStep = captionStep,
		captionText = captionText,
		chip = chip,
		speedButton = speedButton,
		skipButton = skipButton,
		mineButton = mineButton,
		overlay = overlay,
		overlayTitle = overlayTitle,
		overlayBody = overlayBody,
		overlayReplay = overlayReplay,
	}
end

function Hud.clear(container: Instance)
	for _, c in container:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
end

local toastSerial = 0
-- Show a short message above the bottom edge; it fades after a few seconds.
function Hud.toast(self: Hud, text: string?)
	if text == nil or text == "" then
		return
	end
	if self.toastText.Text == text and self.toastFrame.Visible then
		return
	end
	toastSerial += 1
	local serial = toastSerial
	self.toastText.Text = text
	self.toastFrame.Visible = true
	self.toastFrame.BackgroundTransparency = 0.08
	self.toastText.TextTransparency = 0
	task.delay(4, function()
		if serial == toastSerial then
			local info = TweenInfo.new(0.4)
			TweenService:Create(self.toastFrame, info, { BackgroundTransparency = 1 }):Play()
			local t = TweenService:Create(self.toastText, info, { TextTransparency = 1 })
			t:Play()
			t.Completed:Connect(function()
				if serial == toastSerial then
					self.toastFrame.Visible = false
				end
			end)
		end
	end)
end

-- Big centred title that swells in, holds and fades.
function Hud.splash(self: Hud, title: string, sub: string?)
	Sounds.play("swoosh")
	local t, st = self.splashTitle, self.splashSub
	t.Text, st.Text = title, sub or ""
	t.TextSize = 40
	local inInfo = TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	TweenService:Create(t, inInfo, { TextSize = 64, TextTransparency = 0, TextStrokeTransparency = 0.3 }):Play()
	TweenService:Create(st, inInfo, { TextTransparency = 0 }):Play()
	task.delay(1.6, function()
		if t.Text == title then
			local out = TweenInfo.new(0.5)
			TweenService:Create(t, out, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
			TweenService:Create(st, out, { TextTransparency = 1 }):Play()
		end
	end)
end

-- Top bar: round, phase and clock (red in the last 30 seconds).
function Hud.setTop(self: Hud, round: string, phase: string, secondsLeft: number?, final: boolean)
	self.roundText.Text = round
	self.phaseText.Text = phase
	if secondsLeft then
		local s = math.max(0, math.floor(secondsLeft))
		self.clockText.Text = string.format("%d:%02d", s // 60, s % 60)
		self.clockText.TextColor3 = if s <= 30 then C.bad:Lerp(Color3.new(1, 1, 1), 0.25) else C.text
	else
		self.clockText.Text = ""
	end
	self.finalBadge.Visible = final
end

-- Faction chips: { name, color, count, you, out, winner }
export type FactionRow = { id: string?, name: string, color: Color3, count: number, you: boolean, out: boolean, winner: boolean, flag: string?, trim: Color3?, tag: string? }

-- A round flag like the ones on the map's forts: field in the power's colour, a bold band in
-- its trim, clipped to the circle.
function Hud.flagDisc(parent: Instance, size: number, color: Color3, trim: Color3, pattern: string?): CanvasGroup
	local disc = Instance.new("CanvasGroup")
	disc.Size = UDim2.fromOffset(size, size)
	disc.BackgroundColor3 = color
	disc.BorderSizePixel = 0
	Ui.corner(disc, size / 2)
	disc.Parent = parent
	local function band(w: number, h: number, rot: number?, x: number?, y: number?)
		local f = Instance.new("Frame")
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = UDim2.fromScale(x or 0.5, y or 0.5)
		f.Size = UDim2.fromScale(w, h)
		f.Rotation = rot or 0
		f.BackgroundColor3 = trim
		f.BorderSizePixel = 0
		f.Parent = disc
	end
	if pattern == "cross" then
		band(1.2, 0.21)
		band(0.21, 1.2)
	elseif pattern == "pale" then
		band(0.35, 1.2)
	elseif pattern == "bend" then
		band(1.6, 0.21, -35)
	elseif pattern == "stripes" then
		band(1.2, 0.15, 0, 0.5, 0.25)
		band(1.2, 0.15, 0, 0.5, 0.75)
	else
		band(1.2, 0.31)
	end
	return disc
end

-- Scoreboard: a flag disc and a fort count per power, leader on top. onClick(id), if given,
-- runs when a power's row is clicked (the promise tally).
function Hud.setFactions(self: Hud, rows: { FactionRow }, onClick: ((string) -> ())?)
	Hud.clear(self.strip)
	local sorted = table.clone(rows)
	table.sort(sorted, function(a: FactionRow, b: FactionRow): boolean
		if a.count ~= b.count then
			return a.count > b.count
		end
		return a.name < b.name
	end)
	for i, r in sorted do
		local row: GuiObject
		if onClick and r.id and not r.you then
			local b = Instance.new("TextButton")
			b.Text = ""
			b.AutoButtonColor = false
			local id = r.id :: string
			b.Activated:Connect(function()
				onClick(id)
			end)
			row = b
		else
			row = Instance.new("Frame")
		end
		row.BackgroundTransparency = 1
		row.Size = UDim2.fromOffset(0, 34)
		row.AutomaticSize = Enum.AutomaticSize.X
		row.LayoutOrder = i
		Ui.list(row, 8, true).VerticalAlignment = Enum.VerticalAlignment.Center
		row.Parent = self.strip
		local disc = Hud.flagDisc(row, 32, r.color, r.trim or Color3.new(1, 1, 1), r.flag)
		disc.LayoutOrder = 1
		local stroke = Instance.new("UIStroke")
		stroke.Thickness = if r.you then 3 else 1.5
		stroke.Color = if r.you then C.brass else Color3.fromRGB(30, 24, 18)
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Parent = disc
		if r.out then
			disc.GroupTransparency = 0.6
		end
		local count = Ui.text(row, (if r.winner then "♛ " else "") .. tostring(r.count) .. (r.tag or ""), {
			Font = Ui.fonts.title,
			TextSize = 22,
			TextStrokeTransparency = 0.4,
			TextWrapped = false,
			LayoutOrder = 2,
			TextTransparency = if r.out then 0.5 else 0,
		})
		count.Name = r.name
	end
end

return Hud
