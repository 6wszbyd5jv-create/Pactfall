--!strict
-- The player's view: a 3D board, a top-down camera, orders, builds, the HUD and playback.
--   Drag one of your units onto a province to order it (see OrderBuilder.drop), or click a
--   unit (its arrow follows the cursor) and then a province. Right-click cancels, clicking
--   the unit again holds. H hold, F ferry, Esc cancel. WASD or drag pans, the wheel zooms.
-- Orders are sent to the server after every change; press Ready to end the round early.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local function log(...)
	print("[Pactfall client]", ...)
end

-- Lobby servers have no game: the lobby hall and the Play card (LaunchController) run there.
if workspace:GetAttribute("ServerRole") == "lobby" then
	return
end

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Map = require(Core:WaitForChild("Map"))
local OrderBuilder = require(Core:WaitForChild("OrderBuilder"))
local Recap = require(Core:WaitForChild("Recap"))
local Narrate = require(Core:WaitForChild("Narrate"))
local Registry = require(Shared:WaitForChild("Maps"):WaitForChild("Registry"))
local BoardView = require(script.Parent:WaitForChild("BoardView"))

local remotes = ReplicatedStorage:WaitForChild("Remotes")
local SubmitOrders = remotes:WaitForChild("SubmitOrders") :: RemoteFunction
local SetReady = remotes:WaitForChild("SetReady") :: RemoteEvent
local StateChanged = remotes:WaitForChild("StateChanged") :: RemoteEvent
local GetState = remotes:WaitForChild("GetState") :: RemoteFunction
local SetPeace = remotes:WaitForChild("SetPeace", 5) :: RemoteEvent?

local player = Players.LocalPlayer
local state: any = GetState:InvokeServer()
log("joined; faction =", state.you, "phase =", state.phase, "map =", state.mapName, "mode =", state.mode)

local entry = Registry.get(state.mapName)
local map = Map.build(entry.def)
local factionColors: { [string]: Color3 } = {}
for _, f in map.def.factions do
	factionColors[f.id] = Color3.fromRGB(f.color.r, f.color.g, f.color.b)
end

local view = BoardView.new(map, entry.geometry, factionColors)
view.root.Parent = workspace
local builder = OrderBuilder.new(map, state.units, state.you)

local blitz = state.mode == "blitz"
local peaceOn = state.yourPeace == true
local buildKind: string? = nil -- "army" / "fleet" while placing builds
local buildDragMoved = false
local startBuildDrag: (kind: string, pos: Vector2) -> ()
local renderBuildDock: () -> ()
local confirmReady: (text: string) -> ()
local updateCoach: () -> ()
local disbandMode = false
local retreatPicks: { [string]: string } = {}

-- Camera ---------------------------------------------------------------------------------
local camera = workspace.CurrentCamera
local focus = Vector3.new(0, 0, 0)
local zoom = 170
local cameraTarget: Vector3? = nil -- playback pans here
local zoomTarget: number? = nil -- playback zooms here
local savedZoom: number? = nil -- the player's zoom before playback, restored after
local revealing = false -- playback is drawing the board
-- Owners as drawn on the board. During a replay a territory keeps its old colour and flag
-- until the units marching in have arrived.
local shownOwners: { [string]: string }? = nil
local function showOwners(owners: { [string]: string }?)
	shownOwners = table.clone(owners or {})
	view:setOwners(shownOwners :: { [string]: string }, factionColors)
end

-- In the war room the board is only "open" while the player is at the map table
-- (WarRoomController sets the BoardOpen attribute) or while playback runs.
local function boardActive(): boolean
	if workspace:GetAttribute("WarRoom") ~= true then
		return true
	end
	return player:GetAttribute("BoardOpen") == true or revealing
end
local function updateCamera()
	camera.CameraType = Enum.CameraType.Scriptable
	-- Straight top-down, north up, like a map on a table. (Figures and forts lean back toward
	-- the camera so they still read from above; see BoardView.)
	local eye = focus + Vector3.new(0, zoom * 1.1, 0)
	camera.CFrame = CFrame.lookAt(eye, focus, Vector3.new(0, 0, -1))
end
RunService.RenderStepped:Connect(function(dt)
	if not boardActive() then
		-- CameraHeld: the war room is tweening the camera itself; leave it alone
		if camera.CameraType == Enum.CameraType.Scriptable and player:GetAttribute("CameraHeld") ~= true then
			camera.CameraType = Enum.CameraType.Custom
		end
		return
	end
	local speed = zoom * 0.9 * dt
	local move = Vector3.zero
	if not UserInputService:GetFocusedTextBox() then
		if UserInputService:IsKeyDown(Enum.KeyCode.W) or UserInputService:IsKeyDown(Enum.KeyCode.Up) then
			move += Vector3.new(0, 0, -1)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) or UserInputService:IsKeyDown(Enum.KeyCode.Down) then
			move += Vector3.new(0, 0, 1)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then
			move += Vector3.new(-1, 0, 0)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then
			move += Vector3.new(1, 0, 0)
		end
	end
	if move.Magnitude > 0 then
		cameraTarget = nil
	end
	focus += move * speed
	if cameraTarget then
		focus = focus:Lerp(cameraTarget, math.min(1, dt * 3))
	end
	local zt = zoomTarget
	if zt then
		zoom += (zt - zoom) * math.min(1, dt * 2.5)
		if math.abs(zt - zoom) < 0.5 then
			zoom = zt
			if not revealing then
				zoomTarget = nil
			end
		end
	end
	updateCamera()
	-- units grow as the camera pulls back (not during playback, which zooms in close)
	if not revealing then
		view:setPieceScale(math.clamp(zoom / 100, 1, 1.6))
	end
end)

-- HUD -------------------------------------------------------------------------------------
local Ui = require(script.Parent:WaitForChild("Ui"))
local Hud = require(script.Parent:WaitForChild("Hud"))
local C = Ui.colors
local hud = Hud.new(player:WaitForChild("PlayerGui"))
local Coach = require(script.Parent:WaitForChild("Coach"))
local Sounds = require(script.Parent:WaitForChild("Sounds"))
local Figures = require(Shared:WaitForChild("Figures"))
local Characters = require(Shared:WaitForChild("Characters"))
local coach = Coach.new(hud.gui)
local caption = hud.caption
local captionText = hud.captionText
local chipLabel = hud.chip
local skipButton = hud.skipButton
local speedButton = hud.speedButton

local sendOrders: () -> ()
local refresh: () -> ()
local playReport: (any, boolean?) -> ()
local reportStart: { [number]: any } = {} -- round -> units at the start of that round
local lastToast = ""
local lastHighlights: { [string]: boolean } = {}
local hoverId: string? = nil

-- A little post-processing so the neon arrows glow and the board colours pop.
do
	local Lighting = game:GetService("Lighting")
	if not Lighting:FindFirstChild("PactfallBloom") then
		local bloom = Instance.new("BloomEffect")
		bloom.Name = "PactfallBloom"
		bloom.Intensity, bloom.Size, bloom.Threshold = 0.6, 18, 1.6
		bloom.Parent = Lighting
		local grade = Instance.new("ColorCorrectionEffect")
		grade.Name = "PactfallGrade"
		grade.Saturation, grade.Contrast, grade.Brightness = 0.12, 0.08, 0.02
		grade.Parent = Lighting
	end
end

local function toast(text: string?)
	if text and text ~= lastToast then
		lastToast = text
		Hud.toast(hud, text)
	end
end

local function pname(id: string): string
	local p = map.provinces[id]
	return if p then p.name else id
end

local function fname(f: string): string
	return if map.factions[f] then map.factions[f].name else f
end

local function hex(c: Color3): string
	return string.format("#%02X%02X%02X", math.floor(c.R * 255), math.floor(c.G * 255), math.floor(c.B * 255))
end

local function myAllowance(): number
	return if state.allowance and state.you then (state.allowance[state.you] or 0) else 0
end

local function buildSites(): { string }
	local out: { string } = {}
	local you = state.you
	for at, owner in state.owners or {} do
		local p = map.provinces[at]
		if owner == you and state.units[at] == nil and (state.buildAnywhere or p.home == you) then
			table.insert(out, at)
		end
	end
	table.sort(out)
	return out
end

local function myRetreats(): { [string]: { string } }
	local out: { [string]: { string } } = {}
	for at, f in state.dislodgedBy or {} do
		if f == state.you then
			out[at] = (state.retreatOptions or {})[at] or {}
		end
	end
	return out
end

local function countOf(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local function boardUnits()
	local shown = table.clone(state.units or {})
	for at, kind in builder.builds do
		shown[at] = { faction = state.you, kind = kind, ghost = true }
	end
	return shown
end

-- Plain-words order line, with province names.
local function describe(o: any): string
	if o.type == "hold" then
		return pname(o.unit) .. " holds"
	elseif o.type == "move" then
		return pname(o.unit) .. "  →  " .. pname(o.to) .. (if o.viaFerry then "  (ferry)" else "")
	elseif o.type == "support" and o.target == nil and o.faction then
		return pname(o.unit) .. " supports a " .. OrderBuilder.factionName(map, o.faction) .. " attack on " .. pname(o.to)
	elseif o.type == "support" then
		return pname(o.unit) .. " supports " .. pname(o.target) .. (if o.to then " → " .. pname(o.to) else " holding")
	elseif o.type == "ferry" then
		return pname(o.unit) .. " ferries " .. pname(o.target) .. " → " .. pname(o.to)
	end
	return o.unit
end

-- Where a drag of this unit can land: your own unit's moves, or for another power's unit the
-- places you can ask it to go or support (a request, see RequestsUi).
local function targetsFor(from: string): { [string]: boolean }
	local u = state.units[from]
	if u and state.you and u.faction ~= state.you then
		return builder:requestTargets(from)
	end
	return builder:dropTargets(from)
end

-- Pan (and zoom in a little) to frame these provinces.
local function focusOn(ids: { string })
	local sum, n = Vector3.zero, 0
	for _, id in ids do
		local c = view:centerOf(id)
		if c then
			sum += c
			n += 1
		end
	end
	if n > 0 then
		cameraTarget = sum / n
		zoomTarget = math.min(zoom, 110)
	end
end

local RequestsUi = require(script.Parent:WaitForChild("RequestsUi"))
local requestsUi = RequestsUi.new({
	gui = hud.gui,
	map = map,
	colors = factionColors,
	flag = function(parent: Instance, size: number, f: string): GuiObject
		local ch = Characters.get(f)
		return Hud.flagDisc(parent, size, factionColors[f] or C.muted, Color3.fromRGB(ch.trim.r, ch.trim.g, ch.trim.b), ch.flag)
	end,
	units = function(): any
		return state.units or {}
	end,
	you = function(): string?
		return state.you
	end,
	focus = function(ids: { string })
		focusOn(ids)
	end,
	onYes = function(order: any)
		if state.phase == "orders" and state.units[order.unit] and state.units[order.unit].faction == state.you then
			builder.orders[order.unit] = table.clone(order)
			builder.disbands[order.unit] = nil
			sendOrders()
		end
	end,
	changed = function()
		if refresh then
			refresh()
		end
	end,
	toast = function(text: string)
		toast(text)
	end,
})

local cardOrder = 0
local function card(title: string?): Frame
	cardOrder += 1
	local f = Ui.card(hud.panel, { LayoutOrder = cardOrder })
	Ui.padding(f, 12)
	Ui.list(f, 6)
	if title then
		Ui.heading(f, title, 0)
	end
	return f
end

local function renderSheet()
	local sheet = hud.sheet
	Hud.clear(sheet)
	local choices = builder.choices
	sheet.Visible = choices ~= nil
	-- the sheet takes the action slot's place at the bottom centre
	hud.panel.Visible = choices == nil and boardActive() and not revealing
	if choices == nil then
		return
	end
	local asking = choices[1] and (choices[1].request or (choices[1] :: any).withdraw)
	local u = builder.selected and state.units[builder.selected]
	Ui.text(sheet, if asking and u then "Ask " .. fname(u.faction) else "Attack or support?", { Font = Ui.fonts.title, TextSize = 20, LayoutOrder = 0 })
	Ui.text(sheet, if asking then "They'll see your request and answer yes or no." else "Others could also move here.", { TextColor3 = C.muted, TextSize = 14, LayoutOrder = 1 })
	for i, c in choices do
		local tint = if c.faction then factionColors[c.faction] else nil
		Ui.button(sheet, c.label, tint or (if i == 1 then "bad" else "primary"), function()
			local withdraw = (c :: any).withdraw
			if withdraw then
				builder:cancel()
				requestsUi:withdraw(withdraw)
				refresh()
				return
			end
			builder:choose(i)
			if c.request then
				requestsUi:send(builder.request)
				builder.request = nil
				refresh()
				return
			end
			sendOrders()
		end, { LayoutOrder = 1 + i, Size = UDim2.new(1, 0, 0, 44), TextSize = 16 })
	end
	Ui.button(sheet, "Cancel", "ghost", function()
		builder:cancel()
		refresh()
	end, { LayoutOrder = 99 })
end

local function renderFactions()
	local counts: { [string]: number } = {}
	local alive: { [string]: boolean } = {}
	for at, f in state.owners or {} do
		counts[f] = (counts[f] or 0) + 1
		alive[f] = true
	end
	for _, u in state.units or {} do
		alive[u.faction] = true
	end
	local winners: { [string]: boolean } = {}
	for _, f in state.winners or {} do
		winners[f] = true
	end
	local rows = {}
	for _, f in map.def.factions do
		local seat = state.seatInfo and state.seatInfo[f.id]
		-- 🏳 withdrawn from negotiations (its player left); 🔇 no envoy this game (never
		-- played). Autopilot shows only on your own chip, so nobody learns you went idle.
		local tag = if seat == nil then ""
			elseif seat.withdrawn then " 🏳"
			elseif seat.bot then " 🔇"
			elseif seat.autopilot and f.id == state.you then " 🤖"
			else ""
		local ch = Characters.get(f.id)
		table.insert(rows, {
			id = f.id,
			name = f.name,
			tag = tag,
			flag = ch.flag,
			trim = Color3.fromRGB(ch.trim.r, ch.trim.g, ch.trim.b),
			color = factionColors[f.id],
			count = counts[f.id] or 0,
			you = f.id == state.you,
			out = not alive[f.id],
			winner = winners[f.id] == true,
		})
	end
	Hud.setFactions(hud, rows, function(id: string)
		requestsUi:toggleTally(id)
	end)
end

-- READY check: before ending your turn, say what's still undone.
local function readyWarning(): string?
	local you = state.you
	if you == nil then
		return nil
	end
	local idle = 0
	for at, u in state.units or {} do
		if u.faction == you and builder.orders[at] == nil and not builder.disbands[at] then
			idle += 1
		end
	end
	local buildsLeft = 0
	if blitz then
		buildsLeft = math.max(0, math.min(myAllowance(), #buildSites()) - countOf(builder.builds))
	end
	local parts: { string } = {}
	if idle > 0 then
		table.insert(parts, string.format("🪖 <b>%d unit%s</b> without orders (will hold)", idle, if idle == 1 then "" else "s"))
	end
	if buildsLeft > 0 then
		table.insert(parts, string.format("🏗️ <b>%d new unit%s</b> not placed (auto-placed)", buildsLeft, if buildsLeft == 1 then "" else "s"))
	end
	for _, r in requestsUi:breaking(builder.orders) do
		table.insert(parts, string.format("❗ You promised %s something else for %s", fname(r.from), pname(r.unit)))
	end
	return if #parts > 0 then table.concat(parts, "\n") else nil
end

local confirmFrame = Ui.card(hud.gui, {
	Name = "ReadyCheck",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, 0),
	Size = UDim2.fromOffset(400, 0),
	BackgroundColor3 = C.bg,
	Visible = false,
	ZIndex = 20,
})
Ui.padding(confirmFrame, 22, 18)
Ui.list(confirmFrame, 12).HorizontalAlignment = Enum.HorizontalAlignment.Center
Ui.text(confirmFrame, "✋ Not done yet!", { Font = Ui.fonts.button, TextSize = 28, TextColor3 = C.brass, TextXAlignment = Enum.TextXAlignment.Center, LayoutOrder = 1 })
local confirmText = Ui.text(confirmFrame, "", { TextSize = 16, TextXAlignment = Enum.TextXAlignment.Center, LayoutOrder = 2 })
local confirmRow = Instance.new("Frame")
confirmRow.BackgroundTransparency = 1
confirmRow.Size = UDim2.new(1, 0, 0, 46)
confirmRow.LayoutOrder = 3
Ui.list(confirmRow, 10, true).HorizontalAlignment = Enum.HorizontalAlignment.Center
confirmRow.Parent = confirmFrame
Ui.button(confirmRow, "Go back", "primary", function()
	confirmFrame.Visible = false
	updateCoach()
end, { Size = UDim2.new(0.5, -5, 1, 0) })
Ui.button(confirmRow, "Ready anyway", "neutral", function()
	confirmFrame.Visible = false
	Sounds.play("ready")
	SetReady:FireServer(true)
end, { Size = UDim2.new(0.5, -5, 1, 0) })

confirmReady = function(text: string)
	confirmText.Text = text
	confirmFrame.Visible = true
	local sc = confirmFrame:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	sc.Parent = confirmFrame
	sc.Scale = 0.8
	TweenService:Create(sc, TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end

local function renderFooter()
	local footer = hud.footer
	Hud.clear(footer)
	local you = state.you
	if you and (state.phase == "orders" or state.phase == "retreats") then
		local ready = state.ready and state.ready[you]
		local waiting = 0
		for f, isReady in state.ready or {} do
			if isReady then
				waiting += 1
			end
		end
		Ui.button(footer, if ready then "✓  READY!" else "READY", if ready then "good" else "primary", function()
			if not ready and state.phase == "orders" then
				local warn = readyWarning()
				if warn then
					confirmReady(warn)
					return
				end
			end
			if not ready then
				Sounds.play("ready")
			end
			SetReady:FireServer(not ready)
		end, { Size = UDim2.new(1, 0, 0, 60), TextSize = 24, LayoutOrder = 10 })
		local todo = 0
		if not ready and state.phase == "orders" then
			for at, u in state.units or {} do
				if u.faction == you and builder.orders[at] == nil and not builder.disbands[at] then
					todo += 1
				end
			end
			if blitz then
				todo += math.max(0, math.min(myAllowance(), #buildSites()) - countOf(builder.builds))
			end
		end
		local readyButton = footer:FindFirstChildWhichIsA("TextButton")
		if readyButton and todo > 0 then
			-- a red count badge, like an app icon
			local badge = Ui.text(readyButton, tostring(todo), {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(1, -8, 0, 6),
				Size = UDim2.fromOffset(28, 28),
				AutomaticSize = Enum.AutomaticSize.None,
				BackgroundTransparency = 0,
				BackgroundColor3 = C.bad,
				Font = Ui.fonts.button,
				TextSize = 17,
				TextXAlignment = Enum.TextXAlignment.Center,
				ZIndex = 3,
			})
			Ui.corner(badge, 14)
			Ui.stroke(badge, Color3.new(1, 1, 1), 0, 2)
		end
		if ready then
			Ui.text(footer, "Change an order to un-ready.", {
				TextSize = 12,
				TextColor3 = C.muted,
				TextXAlignment = Enum.TextXAlignment.Center,
				LayoutOrder = 11,
			})
		end
	end
	if state.lastReport and not revealing then
		Ui.button(footer, "▶  Replay round " .. tostring(state.lastReport.round), "ghost", function()
			playReport(state.lastReport, true)
		end, { Size = UDim2.new(1, 0, 0, 34), TextSize = 14, LayoutOrder = 1 })
	end
	if blitz and you and SetPeace and state.phase ~= "over" and state.phase ~= "lobby" then
		-- two-segment secret switch
		local row = Instance.new("Frame")
		row.LayoutOrder = 5
		row.Size = UDim2.new(1, 0, 0, 40)
		row.BackgroundColor3 = C.card
		Ui.corner(row, 20)
		Ui.stroke(row)
		Ui.padding(row, 4)
		local list = Ui.list(row, 4, true)
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		row.Parent = footer
		local function side(text: string, on: boolean, style: string, value: boolean)
			local b = Ui.button(row, text, if on then style else "ghost", function()
				if peaceOn ~= value then
					peaceOn = value
					;(SetPeace :: RemoteEvent):FireServer(peaceOn)
					toast(if peaceOn then "You're on peace. Nobody else can see this." else "You're on war.")
					refresh()
				end
			end, { Size = UDim2.new(0.5, -2, 1, 0), TextSize = 14 })
			Ui.corner(b, 16)
			if not on then
				b.TextColor3 = C.muted
			end
		end
		side("⚔  WAR", not peaceOn, "bad", false)
		side("☮  PEACE", peaceOn, "calm", true)
		Ui.text(footer, "Secret vote. Most on peace = game ends.", {
			TextSize = 12,
			TextColor3 = C.muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			LayoutOrder = 6,
		})
	end
	-- the dock's backing only shows when it holds something
	local any = false
	for _, c in footer:GetChildren() do
		if c:IsA("GuiObject") then
			any = true
		end
	end
	footer.Visible = any and boardActive()
end

-- Reminders and the first-round tour -------------------------------------------------------

updateCoach = function()
	local you = state.you
	if revealing or not boardActive() or you == nil or map.factions[you] == nil or coach.touring then
		Coach.list(coach, {})
		if not coach.touring then
			view:attention({})
		end
		return
	end
	local function s(n: number): string
		return if n == 1 then "" else "s"
	end
	local items: { Coach.Item } = {}
	local point: { string } = {}
	local pointIcon = "!"
	local left = (state.deadline or 0) - workspace:GetServerTimeNow()
	local ready = state.ready and state.ready[you]
	if state.phase == "retreats" then
		local need: { string } = {}
		for at in myRetreats() do
			if retreatPicks[at] == nil then
				table.insert(need, at)
			end
		end
		if #need > 0 then
			table.insert(items, { key = "retreat", icon = "🏃", text = string.format("Pick %d retreat%s", #need, s(#need)) })
			point = need
			pointIcon = "↩"
		end
	elseif state.phase == "orders" then
		local seat = state.seatInfo and state.seatInfo[you]
		if seat and seat.autopilot then
			table.insert(items, { key = "autopilot", icon = "🤖", text = "Autopilot on: move to take over" })
		end
		if not ready and left > 0 and left <= 30 then
			if coach.key ~= "time" then
				Sounds.play("bell")
				coach.key = "time"
			end
			table.insert(items, { key = "time", icon = "⏰", text = string.format("%ds left!", math.ceil(left)) })
		end
		if blitz then
			local n = myAllowance()
			local sites = buildSites()
			local more = math.min(n, #sites) - countOf(builder.builds)
			if n > 0 and more > 0 then
				-- (the count lives on the build dock's tab)
				-- a pin over every free site where a new unit can go
				for _, at in sites do
					if builder.builds[at] == nil then
						table.insert(point, at)
					end
				end
				pointIcon = "+"
			elseif n < 0 and countOf(builder.disbands) < -n then
				local k = -n - countOf(builder.disbands)
				table.insert(items, { key = "disband", icon = "📦", text = string.format("Disband %d unit%s", k, s(k)) })
			end
		end
		local idle: { string } = {}
		for at, u in state.units or {} do
			if u.faction == you and builder.orders[at] == nil and not builder.disbands[at] then
				table.insert(idle, at)
			end
		end
		if not ready and #idle > 0 then
			-- (the count lives on the dock's "awaiting orders" tab)
			if #point == 0 then
				point = idle
			end
		end
		local pendingBuilds = blitz and myAllowance() > 0 and math.min(myAllowance(), #buildSites()) - countOf(builder.builds) > 0
		if (#items == 0 or (#items == 1 and items[1].key == "time")) and (ready or (#idle == 0 and not pendingBuilds)) then
			if ready then
				table.insert(items, { key = "waiting", icon = "⏳", text = "Waiting for others..." })
			else
				table.insert(items, { key = "ready", icon = "✅", text = "All set! Tap READY" })
			end
		end
		if left > 30 and coach.key == "time" then
			coach.key = nil
		end
	end
	Coach.list(coach, items)
	view:attention(point, pointIcon)
end

local function startTour()
	local you = state.you
	if you == nil or map.factions[you] == nil then
		return
	end
	local ch = Characters.get(you)
	local mine: { string } = {}
	local homes: { string } = {}
	for at, u in state.units or {} do
		if u.faction == you then
			table.insert(mine, at)
		end
	end
	for id, p in map.provinces do
		if p.home == you then
			table.insert(homes, id)
		end
	end
	local power = "<font color=\"" .. hex(factionColors[you] or C.text) .. "\">" .. fname(you) .. "</font>"
	Coach.nudge(coach, nil)
	Coach.tour(coach, {
		{ icon = "👋", title = "Welcome, commander of " .. power .. "!", body = "<i>\"" .. ch.motto .. "\"</i>\nHold the most forts when the last round ends, and you win.", onShow = function()
			view:attention(homes, "★")
		end },
		{ icon = "🪖", title = "These are your units", body = "Your soldiers are armies and your ships are fleets. Each one can move one space a round.", onShow = function()
			view:attention(mine)
		end },
		{ icon = "👆", title = "Drag to give orders", body = "Drag a unit onto a glowing space to move there. Drop it back on itself to hold still.", onShow = function()
			view:attention({})
		end },
		{ icon = "🤝", title = "Two beats one", body = "Drag a second unit onto the space your first one is attacking, and it helps. The side with more help wins." },
		{ icon = "🏰", title = "Forts make units", body = "Hold more forts than you have units, and you build a new one on an empty fort you own. Lose forts and you'll have to send units home." },
		{ icon = "🙏", title = "Ask for help", body = "Drag another power's unit to ask them for that move. A grey arrow means they haven't answered, a solid one means they said yes. They might not keep their word!" },
		{ icon = "💬", title = "Talk, then press READY", body = "Everyone moves at the same time. Make deals, then press READY at the bottom right. When everyone is ready, the round ends early." },
		{ icon = "🎬", title = "Watch it play out", body = "Then every move plays back one at a time, so you can see who went where." },
	}, function()
		updateCoach()
	end)
end
Ui.button(hud.help, "▶  Quick tour (optional)", "primary", function()
	hud.help.Visible = false
	startTour()
end, { Size = UDim2.new(1, 0, 0, 40), TextSize = 15, LayoutOrder = 99 })

-- Lobby: how to win, in the middle of the screen while the game gets ready
local lobbyCard = Ui.card(hud.gui, {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.38, 0),
	Size = UDim2.fromOffset(440, 0),
	BackgroundColor3 = C.bg,
	Visible = false,
})
Ui.padding(lobbyCard, 18)
Ui.list(lobbyCard, 8)
Ui.heading(lobbyCard, "How to win", 0)
for i, line in {
	"🏰  Hold the <b>most forts</b> when the last round ends.",
	"👆  <b>Drag</b> units to move. Everyone moves at once.",
	"🤝  Make deals. <b>Two units beat one</b>.",
} do
	Ui.text(lobbyCard, line, { TextSize = 16, LayoutOrder = i })
end
Ui.button(lobbyCard, "▶  Quick tour (optional)", "ghost", function()
	startTour()
end, { Size = UDim2.new(1, 0, 0, 40), TextSize = 15, LayoutOrder = 10 })

refresh = function()
	Hud.clear(hud.panel)
	cardOrder = 0
	local you = state.you

	-- The lobby card sits in the middle of the screen while the game gets ready
	lobbyCard.Visible = state.phase == "lobby" and boardActive()

	if state.phase == "orders" and you then
		local n = myAllowance()
		if blitz and n > 0 then
			-- builds live in the build dock (bottom left)
		elseif blitz and n < 0 then
			local c = card("Disbands")
			Ui.text(c, string.format("Too few forts: pick <b>%d</b> to disband (%d picked). Unpicked ones go farthest-first.", -n, countOf(builder.disbands)), { LayoutOrder = 1 })
			for at in builder.disbands do
				Ui.text(c, "✕ " .. pname(at), { TextColor3 = C.bad, LayoutOrder = 3 })
			end
			Ui.button(c, if disbandMode then "✓ Picking units" else "Pick units to disband", if disbandMode then "good" else "neutral", function()
				disbandMode = not disbandMode
				buildKind = nil
				refresh()
			end, { LayoutOrder = 2 })
		end

		if builder.selected and not builder.choices then
			local c = card(pname(builder.selected :: string))
			Ui.text(c, builder.mode == "move" and "Drag or click where it should go." or builder.message, { TextColor3 = C.muted, LayoutOrder = 1 })
			local current = builder.orders[builder.selected :: string]
			if current then
				Ui.text(c, "Now: " .. describe(current), { TextSize = 14, LayoutOrder = 1 })
			end
			local row = Instance.new("Frame")
			row.LayoutOrder = 2
			row.Size = UDim2.new(1, 0, 0, 34)
			row.BackgroundTransparency = 1
			Ui.list(row, 4, true)
			row.Parent = c
			local sel = builder.selected :: string
			local acts: { { text: string, style: string, fn: () -> () } } = {
				{ text = "Hold", style = "neutral", fn = function()
					builder:holdSelected()
					sendOrders()
				end },
				{ text = "Support", style = "neutral", fn = function()
					builder:setMode("support")
					refresh()
				end },
			}
			if builder:canFerry(sel) then
				table.insert(acts, { text = "Ferry", style = "neutral", fn = function()
					builder:setMode("ferry")
					refresh()
				end })
			end
			table.insert(acts, { text = if builder.disbands[sel] then "Keep" else "Disband", style = "bad", fn = function()
				builder:disbandSelected()
				sendOrders()
			end })
			table.insert(acts, { text = "Cancel", style = "neutral", fn = function()
				builder:cancel()
				refresh()
			end })
			for _, a in acts do
				Ui.button(row, a.text, a.style, a.fn, { Size = UDim2.new(1 / #acts, -3, 1, 0), TextSize = 13 })
			end
		end

	elseif state.phase == "retreats" and you then
		local mine = myRetreats()
		local c = card("Retreats")
		if next(mine) then
			Ui.text(c, "Pick where each dislodged unit goes. If you don't, one is picked at random.", { LayoutOrder = 0 })
			for at, opts in mine do
				Ui.text(c, "<b>" .. pname(at) .. "</b>", { LayoutOrder = 1 })
				if #opts == 0 then
					Ui.text(c, "Nowhere to go: it will be disbanded.", { TextColor3 = C.bad, LayoutOrder = 1 })
				end
				for _, to in opts do
					local picked = retreatPicks[at] == to
					Ui.button(c, (if picked then "✓  " else "→  ") .. pname(to), if picked then "good" else "neutral", function()
						retreatPicks[at] = to
						sendOrders()
					end, { LayoutOrder = 1 })
				end
			end
		else
			Ui.text(c, "Other players are choosing retreats.", { TextColor3 = C.muted })
		end
	end

	renderFooter()
	renderFactions()

	-- Highlights and the toast line
	local highlights: { [string]: boolean } = {}
	if state.phase == "orders" then
		if buildKind then
			for _, at in buildSites() do
				highlights[at] = true
			end
			toast("Tap a glowing fort to build a " .. buildKind .. ". Click it again to remove.")
		elseif disbandMode then
			for at, u in state.units do
				if u.faction == you then
					highlights[at] = true
				end
			end
			toast("Click your units to disband them.")
		else
			highlights = builder:candidates()
			toast(builder.message)
		end
	elseif state.phase == "retreats" then
		for _, opts in myRetreats() do
			for _, to in opts do
				highlights[to] = true
			end
		end
	end
	renderSheet()
	if revealing then
		return -- playback owns the board until it ends
	end
	lastHighlights = highlights
	view:highlight(highlights, builder.selected or hoverId)
	local shown = builder:list()
	for _, o in requestsUi:arrows(builder.orders) do
		table.insert(shown, o)
	end
	view:setOrders(shown, if state.you then factionColors[state.you] else nil)
	view:setDisbands(builder.disbands)
	view:setUnits(boardUnits(), factionColors)
	updateCoach()
	renderBuildDock()
end

sendOrders = function()
	refresh()
	local payload: any
	if state.phase == "retreats" then
		payload = retreatPicks
	elseif blitz then
		payload = builder:payload()
	else
		payload = builder:list()
	end
	local ok, err = SubmitOrders:InvokeServer(payload)
	if not ok then
		log("server refused orders:", err)
		toast("Server refused orders: " .. tostring(err))
	end
end

local PHASE_NAMES = {
	orders = "Orders & talks",
	retreats = "Retreats",
	lobby = "Lobby",
	muster = "Builds",
	over = "Game over",
}

local lastPlayed = -1 -- round of the last replay played
local shownGameOver = false
local recapPlayed = -1 -- game number whose timelapse has played
local playRecap: (recap: any, done: (() -> ())?) -> ()
local recapFinish: (() -> ())? = nil -- set while the timelapse runs; Skip calls it

local function showGameOverCard()
	local names = {}
	for _, f in state.winners or {} do
		table.insert(names, "<font color=\"" .. hex(factionColors[f] or C.text) .. "\">" .. fname(f) .. "</font>")
	end
	if #names == 0 and state.winner and map.factions[state.winner] then
		table.insert(names, fname(state.winner))
	end
	local why = if state.endReason == "peace" then "Peace was agreed."
		elseif state.endReason == "last standing" then "Only one power is left."
		else "The final round is over."
	hud.overlayTitle.Text = if #names > 1 then "A shared victory" else "Victory"
	local body = why .. "\n" .. table.concat(names, " & ") .. (if #names > 1 then " share the win" else " wins") .. " with the most forts."
	local res = state.results
	if res and res.places then
		-- standings, with rating changes in ranked games
		local order: { string } = {}
		for f in res.places do
			table.insert(order, f)
		end
		table.sort(order, function(a: string, b: string): boolean
			return (res.places[a] or 99) < (res.places[b] or 99)
		end)
		local lines: { string } = {}
		for _, f in order do
			local ch = res.changes and res.changes[f]
			local delta = if res.ranked and ch then (if ch >= 0 then "  <font color=\"#46C46E\">+" .. ch .. "</font>" else "  <font color=\"#EC5448\">" .. ch .. "</font>") else ""
			local me = if f == state.you then "  <b>(you)</b>" else ""
			table.insert(lines, string.format("%d. <font color=\"%s\">%s</font>%s%s", res.places[f], hex(factionColors[f] or C.text), fname(f), delta, me))
		end
		body ..= "\n\n" .. table.concat(lines, "\n")
		if not res.ranked then
			body ..= "\n<font size=\"13\" color=\"#B2B8DC\">Unranked: ranked games need 2+ people.</font>"
		end
	end
	-- promises: who kept the most, who broke the most
	local promises = res and res.promises
	if promises then
		local best, bestN, worst, worstN = nil, 0, nil, 0
		for f, t in promises do
			if t.kept > bestN or (t.kept == bestN and best and t.broken < promises[best].broken) then
				best, bestN = f, t.kept
			end
			if t.broken > worstN then
				worst, worstN = f, t.broken
			end
		end
		if best and bestN > 0 then
			local t = promises[best]
			body ..= string.format("\n\n🤝 Most promises kept: <font color=\"%s\">%s</font> (%d of %d)", hex(factionColors[best] or C.text), fname(best), t.kept, t.kept + t.broken)
		end
		if worst and worstN > 0 then
			body ..= string.format("\n💔 Most promises broken: <font color=\"%s\">%s</font> (%d)", hex(factionColors[worst] or C.text), fname(worst), worstN)
		end
	end
	local recap = res and res.recap
	if recap and recap.highlights and #recap.highlights > 0 then
		body ..= "\n\n<b>The story of the war</b>\n<font size=\"15\">" .. table.concat(recap.highlights, "\n") .. "</font>"
	end
	hud.overlayBody.Text = body
	hud.overlayReplay.Visible = recap ~= nil and recap.frames ~= nil and #recap.frames > 1
	hud.overlay.Visible = true
end

hud.overlayReplay.Activated:Connect(function()
	local recap = state.results and state.results.recap
	if recap and state.phase == "over" then
		hud.overlay.Visible = false
		playRecap(recap, showGameOverCard)
	end
end)

local function renderTop()
	local left = (state.deadline or 0) - workspace:GetServerTimeNow()
	if state.phase ~= "over" and shownGameOver then
		-- a new game started on this server
		shownGameOver = false
		hud.overlay.Visible = false
		if recapFinish then
			recapFinish()
		end
	end
	if state.phase == "over" then
		Hud.setTop(hud, "GAME OVER", "", nil, false)
		-- first the final round's replay, then the war's timelapse, then the results card
		local rep = state.lastReport
		local replayDone = rep == nil or rep.resolution == nil or rep.round == lastPlayed
		if not shownGameOver and not revealing and replayDone then
			shownGameOver = true
			local recap = state.results and state.results.recap
			if recap and recap.frames and #recap.frames > 1 and recapPlayed ~= state.gameNumber then
				recapPlayed = state.gameNumber
				playRecap(recap, showGameOverCard)
			else
				showGameOverCard()
			end
		end
	elseif state.phase == "lobby" then
		Hud.setTop(hud, "PACTFALL", "Waiting for players", math.max(0, left), false)
	elseif blitz and state.round then
		-- during the replay the clock shows the full round, standing still
		local now = workspace:GetServerTimeNow()
		local replaying = type(state.replayUntil) == "number" and now < state.replayUntil
		if replaying and left then
			left = (state.deadline or 0) - state.replayUntil
		end
		Hud.setTop(hud, string.format("ROUND %d / %d", state.round, state.maxRounds), if replaying then "Replay" else (PHASE_NAMES[state.phase] or state.phase), left, state.finalRound == true)
	else
		Hud.setTop(hud, string.format("%s %d", string.upper(state.season), 1900 + state.year), PHASE_NAMES[state.phase] or state.phase, left, false)
	end
end

-- Playback ------------------------------------------------------------------------------------
local playing = 0 -- playback id; a new playback or Skip stops the old one
local speed = 1
skipButton.Activated:Connect(function()
	if recapFinish then
		recapFinish()
		return
	end
	playing += 1
	revealing = false
	showOwners(state.owners)
	caption.Visible = false
	cameraTarget = nil
	refresh()
end)
speedButton.Activated:Connect(function()
	speed = if speed == 1 then 2 else 1
	speedButton.Text = if speed == 1 then "2x speed" else "1x speed"
end)
local mineOnly = false
hud.mineButton.Activated:Connect(function()
	mineOnly = not mineOnly
	hud.mineButton.Text = if mineOnly then "All battles" else "Only my battles"
end)

-- Every order of the round, coloured by its owner, for the reveal.
local function revealOrders(report: any, startUnits: any, skip: { [string]: boolean }): { any }
	local out = {}
	for at, r in report.resolution.results do
		local u = startUnits[at]
		if r.order.type ~= "hold" and not skip[at] then
			local o = table.clone(r.order)
			o.color = if u then factionColors[u.faction] else nil
			table.insert(out, o)
		end
	end
	return out
end

local function endReveal()
	revealing = false
	showOwners(state.owners)
	caption.Visible = false
	cameraTarget = nil
	zoomTarget = savedZoom
	savedZoom = nil
	refresh()
	if state.phase == "orders" and blitz and state.round then
		Hud.splash(hud, if state.finalRound then "FINAL ROUND" else "ROUND " .. state.round, "Talk, then give your orders")
	end
end

playReport = function(report: any, force: boolean?)
	if report == nil or report.resolution == nil or (not force and report.round == lastPlayed) then
		return
	end
	lastPlayed = report.round
	local scenes = Narrate.scenes(map, report, state.you or "")
	local startUnits = reportStart[report.round]
	playing += 1
	local id = playing
	local res = report.resolution
	task.spawn(function()
		revealing = startUnits ~= nil
		caption.Visible = true
		if savedZoom == nil then
			savedZoom = zoom
		end
		view:setPieceScale(1)
		local done: { [string]: boolean } = {} -- units whose arrows are finished
		local board = if startUnits then table.clone(startUnits) else nil
		local function redraw()
			if board then
				view:setUnits(board, factionColors)
				view:setOrders(revealOrders(report, board, done))
			end
		end
		-- 1. the reveal: everyone's arrows on the board as it stood
		if board then
			view:highlight({}, nil)
			redraw()
			Hud.splash(hud, "ORDERS REVEALED", "Round " .. report.round)
			hud.captionStep.Text = string.format("ROUND %d  ·  ORDERS REVEALED", report.round)
			captionText.Text = "Every player's orders, as they were given."
			chipLabel.Visible = false
			task.wait(Narrate.PACE.intro / speed)
		end
		for i, sc in scenes do
			if playing ~= id then
				return
			end
			local mine = false
			for _, at in sc.focus do
				local u = board and board[at]
				if (u and u.faction == state.you) or (state.owners and state.owners[at] == state.you) then
					mine = true
				end
			end
			local quick = mineOnly and not mine -- still animate, but without stopping
			local pace = if quick then speed * 8 else speed
			if not quick then
				hud.captionStep.Text = string.format("ROUND %d  ·  %d OF %d", report.round, i, #scenes)
				captionText.Text = sc.text
				chipLabel.Text = sc.chip or ""
				chipLabel.Visible = sc.chip ~= nil
			end
			local sum, n = Vector3.zero, 0
			local set: { [string]: boolean } = {}
			for _, at in sc.focus do
				local c = view:centerOf(at)
				if c then
					sum += c
					n += 1
				end
				set[at] = true
			end
			if n > 0 and not quick then
				cameraTarget = sum / n
				-- move in close enough to watch the soldiers walk; wider for scenes spread out
				local spread = 0
				for _, at in sc.focus do
					local c = view:centerOf(at)
					if c then
						spread = math.max(spread, (c - sum / n).Magnitude)
					end
				end
				zoomTarget = math.clamp(55 + spread * 1.2, 55, 130)
			end
			if not quick then
				view:highlight(set, sc.focus[1])
			end
			local speed = pace
			if board then
				-- let the camera arrive before anything moves, so the action happens on screen
				local waited = 0
				repeat
					local dt = task.wait()
					waited += dt
					local ct, zt = cameraTarget, zoomTarget
					local there = (ct == nil or (focus - ct).Magnitude < 4) and (zt == nil or math.abs(zoom - zt) < 10)
				until (there and waited > 0.3 / speed) or waited > 1.4 / speed or quick
				if sc.kind == "build" then
					for _, b in report.builds do
						if table.find(sc.focus, b.at) then
							board[b.at] = { faction = b.faction, kind = b.kind }
						end
					end
					redraw()
					for _, at in sc.focus do
						if board[at] then
							task.delay(0.45 / speed, Sounds.play, "pop")
							view:popIn(at, 0.9 / speed)
						end
					end
				elseif sc.kind == "disband" then
					view:removeUnit(sc.focus[1], 0.5 / speed)
					board[sc.focus[1]] = nil
				elseif sc.kind == "battle" or sc.kind == "moves" then
					-- Everyone ordered into this territory walks at once: winners arrive,
					-- the others get to the border, stagger and walk back.
					local province = sc.focus[1]
					local walkT = (if sc.kind == "moves" then 1.45 else Narrate.PACE.walk) / speed
					local anyBounce = false
					for _, at in sc.focus do
						local r = res.results[at]
						if at ~= province and r and r.order.type == "move" and r.order.to == province and not done[at] then
							local won = res.moved[at] == province
							view:animateMove(at, province, walkT, not won)
							anyBounce = anyBounce or not won
							done[at] = true
						end
					end
					if anyBounce then
						task.delay(walkT * 0.45, Sounds.play, "drop")
					end
					-- the territory changes colour and flag once the winner has walked in
					task.delay(walkT, function()
						local now = state.owners and state.owners[province]
						if playing == id and shownOwners and now and shownOwners[province] ~= now then
							shownOwners[province] = now
							view:setOwners(shownOwners, factionColors)
						end
					end)
					if sc.kind == "battle" and res.dislodged[province] then
						-- the defender is pushed out as the winner arrives
						task.delay(walkT * 0.6, function()
							view:removeUnit(province, 0.6 / speed)
						end)
					end
					view:setOrders(revealOrders(report, board, done))
				end
				task.wait((if sc.kind == "battle" then Narrate.PACE.battle elseif sc.kind == "moves" then Narrate.PACE.moves else Narrate.PACE.other) / speed)
			else
				task.wait(2.5 / speed)
			end
		end
		if playing == id then
			endReveal()
		end
	end)
end

-- Input -----------------------------------------------------------------------------------
local function provinceUnderMouse(pos: Vector2?): string?
	local at = pos or UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(at.X, at.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { view.root:FindFirstChild("Provinces") :: Instance }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 2000, params)
	if hit then
		return hit.Instance:GetAttribute("Province") :: string?
	end
	return nil
end

local function clickProvince(id: string)
	if state.phase == "retreats" then
		for at, opts in myRetreats() do
			if table.find(opts, id) then
				retreatPicks[at] = id
				sendOrders()
				return
			end
		end
		toast(pname(id))
		return
	end
	if state.phase ~= "orders" then
		toast(pname(id) .. " (orders open during the round)")
		return
	end
	-- Build mode only handles build sites and placed builds; anything else (such as one of
	-- your units) leaves build mode and is treated as a normal order click.
	if (buildKind and table.find(buildSites(), id)) or builder.builds[id] then
		if builder:toggleBuild(id, buildKind or builder.builds[id], buildSites(), myAllowance()) then
			Sounds.play(if builder.builds[id] then "drop" else "click")
			if countOf(builder.builds) >= myAllowance() then
				buildKind = nil -- all builds placed: back to orders
			end
			sendOrders()
		else
			refresh()
			toast(builder.message)
		end
		return
	end
	-- In build mode, a spot that can't take a new unit says why (your own unit still
	-- leaves build mode and is picked as usual).
	local here = state.units[id]
	if buildKind and not (here and here.faction == state.you) then
		local p = map.provinces[id]
		local why: string
		if not p.stronghold then
			why = "New units go on forts. Pick a glowing fort."
		elseif state.owners[id] ~= state.you then
			why = "You don't own " .. pname(id) .. ". Pick a glowing fort."
		elseif here then
			why = pname(id) .. " is occupied. Pick an empty fort."
		elseif not state.buildAnywhere and p.home ~= state.you then
			why = "New units go on your home forts only. Pick a glowing one."
		else
			why = "You can't build in " .. pname(id) .. "."
		end
		toast(why)
		Sounds.play("click")
		return
	end
	buildKind = nil
	if disbandMode then
		local u = state.units[id]
		if u and u.faction == state.you then
			if builder:toggleDisband(id, -myAllowance()) then
				if countOf(builder.disbands) >= -myAllowance() then
					disbandMode = false
				end
				sendOrders()
			else
				refresh()
				toast(builder.message)
			end
			return
		end
		disbandMode = false
	end
	if builder.choices then
		builder:cancel()
	end
	-- aiming: a glowing target takes the order just like a drag would (attack, help, or the
	-- attack-or-support question), clicking the unit again holds it
	local sel = builder.selected
	if sel and builder.mode == "move" and id ~= sel and builder:dropTargets(sel)[id] then
		view:aim(nil, nil)
		if builder:drop(sel, id) then
			Sounds.play("drop")
			builder:cancel()
			sendOrders()
		else
			refresh()
		end
		return
	end
	if builder:click(id) then
		if builder.selected == nil then
			sendOrders()
		else
			refresh()
		end
	else
		refresh()
	end
end

-- Where a drag would land. On touch the point is lifted above the finger so the finger
-- doesn't hide the province, and any drop snaps to the nearest legal target on screen.
local TOUCH_LIFT = 70
local SNAP_PIXELS = 70
local function landing(from: string, pos: Vector2?, touch: boolean): string?
	local point = pos or UserInputService:GetMouseLocation()
	if touch then
		point -= Vector2.new(0, TOUCH_LIFT)
	end
	local targets = targetsFor(from)
	local over = provinceUnderMouse(point)
	if over and targets[over] then
		return over
	end
	local best, bestDist = nil, SNAP_PIXELS
	for id in targets do
		local c = view:centerOf(id)
		if c and id ~= from then
			local v, onScreen = camera:WorldToViewportPoint(c)
			if onScreen then
				local d = (Vector2.new(v.X, v.Y) - point).Magnitude
				if d < bestDist then
					best, bestDist = id, d
				end
			end
		end
	end
	return best
end

-- Drag-to-build: drag an Army or Fleet token from the panel onto a glowing fort.
local buildDrag: string? = nil
local buildDragStart: Vector2? = nil
local buildGhost = Ui.text(hud.gui, "", {
	Size = UDim2.fromOffset(120, 44),
	AutomaticSize = Enum.AutomaticSize.None,
	AnchorPoint = Vector2.new(0.5, 1.2),
	BackgroundTransparency = 0,
	BackgroundColor3 = C.brass,
	TextColor3 = Color3.fromRGB(60, 36, 8),
	Font = Ui.fonts.button,
	TextSize = 20,
	TextXAlignment = Enum.TextXAlignment.Center,
	Visible = false,
	ZIndex = 50,
})
Ui.corner(buildGhost, 14)
Ui.stroke(buildGhost, Color3.new(1, 1, 1), 0, 3)

startBuildDrag = function(kind: string, pos: Vector2)
	buildDrag, buildDragStart, buildDragMoved = kind, pos, false
	buildGhost.Text = if kind == "army" then "🪖 Army" else "⛵ Fleet"
	local sites: { [string]: boolean } = {}
	for _, at in buildSites() do
		sites[at] = true
	end
	view:highlight(sites, nil)
	Sounds.play("pick")
end

RunService.RenderStepped:Connect(function()
	if buildDrag == nil then
		return
	end
	local m = UserInputService:GetMouseLocation()
	if buildDragStart and (m - (buildDragStart :: Vector2)).Magnitude > 10 then
		buildDragMoved = true
		buildGhost.Visible = true
	end
	buildGhost.Position = UDim2.fromOffset(m.X, m.Y)
end)

UserInputService.InputEnded:Connect(function(input: InputObject)
	if buildDrag == nil then
		return
	end
	if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
		return
	end
	local kind = buildDrag :: string
	buildDrag = nil
	buildGhost.Visible = false
	if not buildDragMoved then
		return -- a tap: the button's own click handles it
	end
	local pos = if input.UserInputType == Enum.UserInputType.Touch then Vector2.new(input.Position.X, input.Position.Y) else nil
	local at = provinceUnderMouse(pos)
	if at and table.find(buildSites(), at) then
		builder.builds[at] = nil -- dropping on a placed build swaps its kind
		if builder:toggleBuild(at, kind, buildSites(), myAllowance()) then
			Sounds.play("drop")
			buildKind = nil
			sendOrders()
		else
			toast(builder.message)
			refresh()
		end
	else
		toast(if state.buildAnywhere then "Drop it on one of your empty, glowing forts." else "New units go on your empty home forts. Drop it on a glowing one.")
		refresh()
	end
	task.defer(function()
		buildDragMoved = false
	end)
end)

-- Build dock: a big corner panel with the build count and a 3D army and fleet to pick or drag.
local dock = Ui.card(hud.gui, {
	Name = "BuildDock",
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 16, 1, -16),
	Size = UDim2.fromOffset(300, 0),
	BackgroundColor3 = C.bg,
	Visible = false,
})
Ui.padding(dock, 14, 12)
Ui.list(dock, 8)
-- To-do tabs, stacked at the top of the dock: what's left before READY.
local function dockTab(order: number): TextButton
	return Ui.button(dock, "", "neutral", function() end, {
		Size = UDim2.new(1, 0, 0, 40),
		TextSize = 17,
		LayoutOrder = order,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
end
local buildTab = dockTab(-2)
local idleTab = dockTab(-1)
local buildParts: { GuiObject } = {}
local dockTitle = Ui.text(dock, "", { Font = Ui.fonts.button, TextSize = 22, TextColor3 = C.brass, LayoutOrder = 1 })
local dockCount = Ui.text(dock, "", {
	Font = Ui.fonts.button,
	TextSize = 54,
	TextXAlignment = Enum.TextXAlignment.Center,
	TextStrokeTransparency = 0.5,
	LayoutOrder = 2,
})
local countScale = Instance.new("UIScale")
countScale.Parent = dockCount
local tokenRow = Instance.new("Frame")
tokenRow.BackgroundTransparency = 1
tokenRow.Size = UDim2.new(1, 0, 0, 132)
tokenRow.LayoutOrder = 3
Ui.list(tokenRow, 10, true).HorizontalAlignment = Enum.HorizontalAlignment.Center
tokenRow.Parent = dock
local dockHint = Ui.text(dock, "", { TextSize = 13, TextColor3 = C.muted, TextXAlignment = Enum.TextXAlignment.Center, LayoutOrder = 4 })
buildParts = { dockTitle, dockCount, tokenRow, dockHint }
local buildOpen = true -- the build section can be folded away with its tab
buildTab.Activated:Connect(function()
	buildOpen = not buildOpen
	renderBuildDock()
end)
idleTab.Activated:Connect(function()
	-- jump to the next unit still waiting for orders
	for at, u in state.units or {} do
		if u.faction == state.you and builder.orders[at] == nil and not builder.disbands[at] then
			buildKind = nil
			builder:cancel()
			clickProvince(at)
			cameraTarget = view:centerOf(at)
			return
		end
	end
end)

type Token = { button: TextButton, viewport: ViewportFrame, kind: string, faction: string? }
local tokens: { Token } = {}
for i, kind in { "army", "fleet" } do
	local b = Ui.button(tokenRow, "", "ghost", function()
		if buildDragMoved then
			return
		end
		buildKind = if buildKind == kind then nil else kind
		disbandMode = false
		refresh()
	end, { Size = UDim2.fromOffset(128, 128), LayoutOrder = i })
	local vp = Instance.new("ViewportFrame")
	vp.BackgroundTransparency = 1
	vp.Size = UDim2.new(1, 0, 1, -26)
	vp.Ambient = Color3.fromRGB(200, 200, 200)
	vp.LightColor = Color3.new(1, 1, 1)
	vp.LightDirection = Vector3.new(-1, -2, -1)
	vp.Parent = b
	local label = Ui.text(b, if kind == "army" then "ARMY" else "FLEET", {
		Font = Ui.fonts.button,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -4),
		Size = UDim2.new(1, 0, 0, 22),
		AutomaticSize = Enum.AutomaticSize.None,
	})
	label.ZIndex = 2
	b.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			startBuildDrag(kind, Vector2.new(input.Position.X, input.Position.Y))
		end
	end)
	table.insert(tokens, { button = b, viewport = vp, kind = kind, faction = nil })
end

-- slowly turn the little models so they feel alive
RunService.RenderStepped:Connect(function()
	if not dock.Visible then
		return
	end
	local t = os.clock()
	for _, tk in tokens do
		local cam = tk.viewport.CurrentCamera
		if cam then
			local a = t * 0.6
			cam.CFrame = CFrame.lookAt(Vector3.new(math.sin(a) * 15, 9, math.cos(a) * 15), Vector3.new(0, 2.6, 0))
		end
	end
end)

local lastCount = -1
renderBuildDock = function()
	local you = state.you
	local n = myAllowance()
	local idle = 0
	for at, u in state.units or {} do
		if u.faction == you and builder.orders[at] == nil and not builder.disbands[at] then
			idle += 1
		end
	end
	local building = blitz and n > 0
	local show = you ~= nil and state.phase == "orders" and (building or idle > 0) and boardActive() and not revealing
	dock.Visible = show
	if not show then
		lastCount = -1
		return
	end
	local sites = buildSites()
	local placed = countOf(builder.builds)
	local left = if building then math.max(0, math.min(n, #sites) - placed) else 0 -- sites still include placed builds
	buildTab.Visible = building
	buildTab.Text = if left > 0 then string.format("  🔨  %d unit%s to build  %s", left, if left == 1 then "" else "s", if buildOpen then "▾" else "▸")
		else "  ✓  New units placed  " .. (if buildOpen then "▾" else "▸")
	buildTab.BackgroundColor3 = if left > 0 then C.brass else C.good
	idleTab.Visible = idle > 0
	idleTab.Text = string.format("  🪖  %d unit%s awaiting orders", idle, if idle == 1 then "" else "s")
	for _, g in buildParts do
		g.Visible = building and buildOpen
	end
	if not building then
		lastCount = -1
		return
	end
	dockTitle.Text = if left > 0 then "NEW UNITS" else "ALL PLACED ✓"
	dockCount.Text = tostring(left)
	dockCount.TextColor3 = if left > 0 then C.text else C.good
	if lastCount >= 0 and left ~= lastCount then
		countScale.Scale = 1.5
		TweenService:Create(countScale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	end
	lastCount = left
	for _, tk in tokens do
		if tk.faction ~= you then
			-- build the 3D token in this player's colours
			tk.viewport:ClearAllChildren()
			local color = factionColors[you :: string] or Color3.new(1, 1, 1)
			local model = if tk.kind == "fleet" then Figures.fleet(you :: string, color, Vector3.zero, math.rad(200)) else Figures.army(you :: string, color, Vector3.zero)
			model.Parent = tk.viewport
			local cam = Instance.new("Camera")
			cam.FieldOfView = 40
			cam.Parent = tk.viewport
			tk.viewport.CurrentCamera = cam
			tk.faction = you
		end
		local on = buildKind == tk.kind
		tk.button.BackgroundColor3 = if on then C.good else C.cardHi
		local fleetOk = tk.kind ~= "fleet"
		if not fleetOk then
			for _, at in sites do
				if map.provinces[at].kind == "coast" then
					fleetOk = true
				end
			end
		end
		tk.button.Visible = left > 0 and fleetOk
	end
	dockHint.Text = if left == 0 then "Tap a new unit to take it back"
		elseif buildKind then "Tap a glowing fort"
		else "Drag one onto a glowing fort"
end

local panning = false -- middle-drag, or left-drag that started off your units
local pressAt: string? = nil -- province pressed (not one of your units): a tap clicks it on release
local pressPos: Vector2? = nil
local rightPos: Vector2? = nil -- right button down: a drag pans, a click lets go of the arrow
local lastPan: Vector2? = nil
local dragFrom: string? = nil
local dragStart: Vector2? = nil
local DRAG_PIXELS = 10

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or not boardActive() then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		local pos = Vector2.new(input.Position.X, input.Position.Y)
		local id = provinceUnderMouse(if input.UserInputType == Enum.UserInputType.Touch then pos else nil)
		dragFrom, dragStart = nil, nil
		local isBuildClick = buildKind ~= nil and id ~= nil and (builder.builds[id] ~= nil or table.find(buildSites(), id) ~= nil)
		local aiming = builder.selected ~= nil and builder.mode == "move"
		if id and state.phase == "orders" and not isBuildClick and not disbandMode and not aiming then
			buildKind = nil -- dragging a unit leaves build mode
			local u = state.units[id]
			local foreign = u ~= nil and blitz and state.you ~= nil and u.faction ~= state.you
			if u and (u.faction == state.you or foreign) then
				dragFrom = id
				dragStart = UserInputService:GetMouseLocation()
				if input.UserInputType == Enum.UserInputType.Touch then
					dragStart = pos
				end
				-- show where it can go while dragging
				view:highlight(targetsFor(id), id)
				Sounds.play("pick")
			end
		end
		if dragFrom == nil then
			-- a tap clicks the province on release; a drag pans the map
			pressAt, pressPos = id, pos
		end
	elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
		-- right-drag pans the map; a right-click (no drag) lets go of the aimed arrow
		rightPos = Vector2.new(input.Position.X, input.Position.Y)
		lastPan = rightPos
	elseif input.UserInputType == Enum.UserInputType.MouseButton3 then
		panning = true
		lastPan = Vector2.new(input.Position.X, input.Position.Y)
	elseif input.KeyCode == Enum.KeyCode.Escape then
		buildKind, disbandMode = nil, false
		builder:cancel()
		refresh()
	elseif builder.selected and state.phase == "orders" then
		if input.KeyCode == Enum.KeyCode.H then
			builder:holdSelected()
			sendOrders()
		elseif input.KeyCode == Enum.KeyCode.M then
			builder:setMode("move")
			refresh()
		elseif input.KeyCode == Enum.KeyCode.F then
			builder:setMode("ferry")
			refresh()
		end
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton3 then
		panning = false
	elseif input.UserInputType == Enum.UserInputType.MouseButton2 and rightPos then
		local wasPan = panning
		panning, rightPos = false, nil
		if not wasPan and builder.selected and builder.choices == nil then
			builder:cancel()
			view:aim(nil, nil)
			refresh()
		end
	elseif (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) and pressPos then
		local wasPan = panning
		local id = pressAt
		panning, pressAt, pressPos = false, nil, nil
		if not wasPan and id then
			clickProvince(id)
		end
	elseif (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) and dragFrom then
		local from = dragFrom :: string
		local pos = if input.UserInputType == Enum.UserInputType.Touch
			then Vector2.new(input.Position.X, input.Position.Y)
			else UserInputService:GetMouseLocation()
		local moved = dragStart ~= nil and (pos - (dragStart :: Vector2)).Magnitude > DRAG_PIXELS
		dragFrom, dragStart = nil, nil
		local touch = input.UserInputType == Enum.UserInputType.Touch
		local to = landing(from, if touch then pos else nil, touch)
		local fu = state.units[from]
		if fu and fu.faction ~= state.you then
			-- another power's unit: a request to its owner
			if moved and to then
				if builder:requestDrop(from, to) then
					Sounds.play("drop")
					requestsUi:send(builder.request)
					builder.request = nil
				end
				refresh()
			else
				local mine = requestsUi:outgoingFor(from)
				if mine then
					builder:cancel()
					builder.selected = from
					builder.choices = { { label = "Take back my request", orders = {}, withdraw = mine.id } :: any }
					refresh()
				else
					toast("Drag " .. fname(fu.faction) .. "'s unit to ask them for a move.")
					refresh()
				end
			end
		elseif moved and to then
			if builder:drop(from, to) then
				Sounds.play("drop")
				sendOrders()
			else
				refresh()
			end
		else
			clickProvince(from) -- a tap: select, then tap the target
		end
	end
end)

UserInputService.InputChanged:Connect(function(input, processed)
	if not boardActive() then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseWheel and not processed then
		zoom = math.clamp(zoom - input.Position.Z * zoom * 0.12, 25, 400)
		zoomTarget = nil
		savedZoom = nil
	elseif (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) and (pressPos or rightPos) and not panning then
		local pos = Vector2.new(input.Position.X, input.Position.Y)
		if (pos - ((pressPos or rightPos) :: Vector2)).Magnitude > DRAG_PIXELS then
			panning = true
			lastPan = pos
		end
	elseif (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) and panning then
		-- move by the change in cursor position (the map stays under the cursor)
		local pos = Vector2.new(input.Position.X, input.Position.Y)
		local d = pos - (lastPan or pos)
		lastPan = pos
		cameraTarget = nil
		local px = zoom * 1.54 / math.max(camera.ViewportSize.Y, 1) -- studs per pixel
		focus -= Vector3.new(d.X, 0, d.Y) * px
	end
	-- idle hover: brighten the province under the mouse
	if not dragFrom and not revealing and input.UserInputType == Enum.UserInputType.MouseMovement then
		local over = provinceUnderMouse(nil)
		if over ~= hoverId then
			hoverId = over
			view:highlight(lastHighlights, builder.selected or hoverId)
		end
	end
	-- while dragging: light up legal targets, the one under the cursor brightest, with a live arrow
	if dragFrom and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
		local from = dragFrom :: string
		local pos = if input.UserInputType == Enum.UserInputType.Touch then Vector2.new(input.Position.X, input.Position.Y) else nil
		local over = landing(from, pos, pos ~= nil)
		local targets = targetsFor(from)
		-- the live arrow itself is drawn by the aim step
		view:highlight(targets, if over and targets[over] then over else from)
	end
end)


-- The aimed arrow: while a unit is picked (or dragged) its arrow's tip follows the cursor,
-- snapping onto a glowing target.
RunService.RenderStepped:Connect(function()
	if not boardActive() then
		view:aim(nil, nil)
		return
	end
	local sel = builder.selected
	local from = dragFrom or (if sel and builder.mode == "move" and state.phase == "orders" then sel else nil)
	local pending = builder.choices and builder.choices[1] and builder.choices[1].orders[1]
	if sel and pending and pending.to and not revealing then
		-- the attack-or-support menu is open: keep the arrow on the target it was dropped on
		local su = state.units[sel]
		view:aim(sel, view:centerOf(pending.to), if su and su.faction ~= state.you then Color3.fromRGB(196, 198, 210) elseif state.you then factionColors[state.you] else nil, true)
	elseif from and not revealing then
		local m = UserInputService:GetMouseLocation()
		local over = landing(from, nil, false)
		local point: Vector3?
		if over and over ~= from then
			point = view:centerOf(over)
		else
			local ray = camera:ViewportPointToRay(m.X, m.Y)
			if math.abs(ray.Direction.Y) > 1e-3 then
				local t = (1.5 - ray.Origin.Y) / ray.Direction.Y
				point = ray.Origin + ray.Direction * t
			end
		end
		local fu = state.units[from]
		local asking = fu ~= nil and fu.faction ~= state.you
		view:aim(from, point, if asking then Color3.fromRGB(196, 198, 210) elseif state.you then factionColors[state.you] else nil, over ~= nil and over ~= from)
	else
		view:aim(nil, nil)
	end
end)

-- State updates -----------------------------------------------------------------------------
local lastPhaseKey = ""
local function applyState(s: any)
	local you = state.you
	if s.lastReport and s.lastReport.round ~= lastPlayed and reportStart[s.lastReport.round] == nil then
		reportStart[s.lastReport.round] = state.units -- the board before this round resolved
	end
	state = s
	if state.you == nil then
		state.you = you
	end
	local faction = player:GetAttribute("Faction")
	if state.you == nil and typeof(faction) == "string" and faction ~= "spectator" then
		state.you = faction
	end
	blitz = state.mode == "blitz"
	local key = tostring(s.phase) .. tostring(s.season) .. tostring(s.year)
	if key ~= lastPhaseKey then
		lastPhaseKey = key
		builder:reset(s.units, state.you)
		buildKind, disbandMode = nil, false
		retreatPicks = {}
		if s.phase == "orders" and blitz and s.round then
			local sub = "Talk, then move"
			if s.round == 1 and state.you and map.factions[state.you] then
				sub = "You are " .. fname(state.you) .. ". Most forts wins!"
			end
			Hud.splash(hud, if s.finalRound then "FINAL ROUND" else "ROUND " .. s.round, sub)
		elseif s.phase == "retreats" and next(myRetreats()) then
			Hud.splash(hud, "RETREAT!", "Pick where your units flee")
		end
		log("phase", s.phase, s.season, s.year, "you =", state.you)
	else
		builder.units = s.units
	end
	local rep = s.lastReport
	local replayComing = rep ~= nil and rep.resolution ~= nil and rep.round ~= lastPlayed and reportStart[rep.round] ~= nil
	if shownOwners == nil or not (replayComing or revealing) then
		showOwners(s.owners)
	end
	refresh()
	renderTop()
	if s.lastReport then
		playReport(s.lastReport)
	end
end

StateChanged.OnClientEvent:Connect(applyState)
applyState(state)

-- Side panel and sheet only while the board is open (always, outside the war room).
local function applyBoardOpen()
	local open = boardActive()
	hud.panel.Visible = open and not hud.sheet.Visible
	hud.footer.Visible = open and hud.footer.Visible
	if not open then
		hud.sheet.Visible = false
		lobbyCard.Visible = false
	else
		refresh()
	end
end
-- Frame the whole board (used when the board opens, so the cut matches the table miniature).
local function frameBoard()
	local minX: number, maxX: number, minZ: number, maxZ: number = math.huge, -math.huge, math.huge, -math.huge
	-- frame the land (wide open seas around the edge would make it look small)
	for id, p in map.provinces do
		local c = if p.kind ~= "sea" then view:centerOf(id) else nil
		if c then
			minX, maxX = math.min(minX, c.X), math.max(maxX, c.X)
			minZ, maxZ = math.min(minZ, c.Z), math.max(maxZ, c.Z)
		end
	end
	if minX == math.huge then
		return
	end
	focus = Vector3.new((minX + maxX) / 2, 0, (minZ + maxZ) / 2)
	cameraTarget = nil
	local view2 = camera.ViewportSize
	local aspect = if view2.Y > 0 then view2.X / view2.Y else 16 / 9
	local spanZ, spanX = maxZ - minZ + 50, maxX - minX + 50
	-- straight down with a 70 degree view: the visible depth is about 1.54 x zoom
	zoom = math.clamp(math.max(spanZ / 1.5, spanX / (1.5 * aspect)), 25, 400)
end

-- The end-of-game timelapse: the whole board, round by round, forts changing colour as
-- the war went, with the round's headline (Core/Recap) as the caption.
playRecap = function(recap: any, done: (() -> ())?)
	local frames = recap.frames or {}
	if #frames == 0 then
		if done then
			done()
		end
		return
	end
	if recapFinish then
		recapFinish()
	end
	playing += 1
	local id = playing
	local keepFocus, keepZoom = focus, zoom
	local finished = false
	local function finish()
		if finished then
			return
		end
		finished = true
		recapFinish = nil
		if playing == id then
			playing += 1
		end
		revealing = false
		caption.Visible = false
		cameraTarget, zoomTarget = nil, nil
		focus, zoom = keepFocus, keepZoom
		showOwners(state.owners)
		refresh()
		if done and state.phase == "over" then
			done()
		end
	end
	recapFinish = finish
	revealing = true
	hud.sheet.Visible = false
	cameraTarget, zoomTarget = nil, nil
	frameBoard()
	view:highlight({}, nil)
	view:setOrders({})
	view:setPieceScale(math.clamp(zoom / 100, 1, 1.6))
	caption.Visible = true
	chipLabel.Visible = false
	Hud.splash(hud, "THE WAR", "Every round, from the start")
	task.spawn(function()
		task.wait(Recap.PACE.intro)
		local last = #frames - 1
		for _, fr in frames do
			if playing ~= id then
				return
			end
			showOwners(fr.owners)
			view:setUnits(fr.units, factionColors)
			-- the leader's fort count in the chip
			local best, bestN, tied = nil :: string?, -1, false
			for f, n in fr.counts or {} do
				if n > bestN then
					best, bestN, tied = f, n, false
				elseif n == bestN then
					tied = true
				end
			end
			hud.captionStep.Text = if fr.round == 0 then "THE WAR  ·  THE START" else string.format("THE WAR  ·  ROUND %d OF %d", fr.round, last)
			captionText.Text = fr.note or (if fr.round == 0 then "Every power on its home forts." else "")
			if best and not tied then
				chipLabel.Text = string.format("%s leads: %d forts", fname(best), bestN)
				chipLabel.Visible = true
			else
				chipLabel.Visible = false
			end
			if fr.round > 0 then
				Sounds.play("drop")
			end
			task.wait(Recap.PACE.frame * (if fr.note then Recap.PACE.noted else 1))
		end
		task.wait(Recap.PACE.outro)
		if playing == id then
			finish()
		end
	end)
end

local wasOpen = boardActive()
player:GetAttributeChangedSignal("BoardOpen"):Connect(function()
	local open = boardActive()
	if open and not wasOpen then
		frameBoard()
	end
	wasOpen = open
end)
player:GetAttributeChangedSignal("BoardOpen"):Connect(applyBoardOpen)
workspace:GetAttributeChangedSignal("WarRoom"):Connect(applyBoardOpen)
applyBoardOpen()

task.spawn(function()
	while true do
		renderTop()
		-- hides the play-again card over the final replay and the timelapse
		player:SetAttribute("Watching", state.phase == "over" and (not shownGameOver or recapFinish ~= nil))
		applyBoardOpen()
		updateCoach()
		renderBuildDock()
		task.wait(0.5)
	end
end)
