--!strict
-- The player's view: a 3D board, a top-down camera, orders, builds, the HUD and playback.
--   Drag one of your units onto a province to order it (see OrderBuilder.drop), or click a
--   unit and then a province. H hold, M move, S support, F ferry, Esc cancel.
--   WASD or arrow keys pan, mouse wheel zooms, right-drag pans.
-- Orders are sent to the server after every change; press Ready to end the round early.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local function log(...)
	print("[Pactfall client]", ...)
end

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Map = require(Core:WaitForChild("Map"))
local OrderBuilder = require(Core:WaitForChild("OrderBuilder"))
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
local disbandMode = false
local retreatPicks: { [string]: string } = {}

-- Camera ---------------------------------------------------------------------------------
local camera = workspace.CurrentCamera
local focus = Vector3.new(0, 0, 0)
local zoom = 170
local cameraTarget: Vector3? = nil -- playback pans here
local revealing = false -- playback is drawing the board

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
	local eye = focus + Vector3.new(0, zoom, zoom * 0.45)
	camera.CFrame = CFrame.lookAt(eye, focus)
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
		if UserInputService:IsKeyDown(Enum.KeyCode.S) and not UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.Down) then
			-- plain S is "support" when a unit is selected
			if builder.selected == nil or UserInputService:IsKeyDown(Enum.KeyCode.Down) then
				move += Vector3.new(0, 0, 1)
			end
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
		focus = focus:Lerp(cameraTarget, math.min(1, dt * 4))
	end
	updateCamera()
end)

-- HUD -------------------------------------------------------------------------------------
local Ui = require(script.Parent:WaitForChild("Ui"))
local Hud = require(script.Parent:WaitForChild("Hud"))
local C = Ui.colors
local hud = Hud.new(player:WaitForChild("PlayerGui"))
local Coach = require(script.Parent:WaitForChild("Coach"))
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
	elseif o.type == "support" then
		return pname(o.unit) .. " supports " .. pname(o.target) .. (if o.to then " → " .. pname(o.to) else " holding")
	elseif o.type == "ferry" then
		return pname(o.unit) .. " ferries " .. pname(o.target) .. " → " .. pname(o.to)
	end
	return o.unit
end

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
	if choices == nil then
		return
	end
	Ui.text(sheet, "Attack or support?", { Font = Ui.fonts.title, TextSize = 20, LayoutOrder = 0 })
	Ui.text(sheet, "Someone else could also move here.", { TextColor3 = C.muted, TextSize = 14, LayoutOrder = 1 })
	for i, c in choices do
		Ui.button(sheet, c.label, if i == 1 then "bad" else "primary", function()
			builder:choose(i)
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
		table.insert(rows, {
			name = f.name,
			color = factionColors[f.id],
			count = counts[f.id] or 0,
			you = f.id == state.you,
			out = not alive[f.id],
			winner = winners[f.id] == true,
		})
	end
	Hud.setFactions(hud, rows)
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
		Ui.button(footer, if ready then "✓  READY  ·  tap to undo" else "READY  ·  END MY ROUND", if ready then "good" else "primary", function()
			SetReady:FireServer(not ready)
		end, { Size = UDim2.new(1, 0, 0, 48), TextSize = 17, LayoutOrder = 1 })
		Ui.text(footer, if ready then "The round ends 5 s after everyone is ready. Changing an order un-readies you." else "Everyone ready ends the round early.", {
			TextSize = 12,
			TextColor3 = C.muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			LayoutOrder = 2,
		})
	end
	if blitz and you and SetPeace and state.phase ~= "over" and state.phase ~= "lobby" then
		-- two-segment secret switch
		local row = Instance.new("Frame")
		row.LayoutOrder = 3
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
		Ui.text(footer, "Secret. When most survivors choose peace, the game ends and the leader wins.", {
			TextSize = 12,
			TextColor3 = C.muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			LayoutOrder = 4,
		})
	end
end

-- Reminders and the first-round tour -------------------------------------------------------
local function plural(n: number, one: string, many: string): string
	return if n == 1 then one else many
end

local function updateCoach()
	local you = state.you
	if revealing or not boardActive() or you == nil or map.factions[you] == nil or coach.touring then
		Coach.nudge(coach, nil)
		if not coach.touring then
			view:attention({})
		end
		return
	end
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
			Coach.nudge(coach, "retreat" .. #need, "🏃", string.format("%d of your units %s knocked out! Tap a glowing space to retreat.", #need, plural(#need, "was", "were")))
			view:attention(need)
			return
		end
	elseif state.phase == "orders" then
		if blitz then
			local n = myAllowance()
			local placed = countOf(builder.builds)
			local sites = buildSites()
			if n > 0 and placed < n and #sites > 0 then
				local more = math.min(n - placed, #sites)
				Coach.nudge(coach, "build" .. placed, "🏗️", string.format("You can build %d new unit%s! Pick Army or Fleet in the panel, then tap a glowing fort.", more, plural(more, "", "s")))
				view:attention(sites)
				return
			end
			if n < 0 and countOf(builder.disbands) < -n then
				Coach.nudge(coach, "disband", "📦", string.format("Too few forts for your army: pick %d unit%s to send home.", -n, plural(-n, "", "s")))
				view:attention({})
				return
			end
		end
		local idle: { string } = {}
		for at, u in state.units or {} do
			if u.faction == you and builder.orders[at] == nil then
				table.insert(idle, at)
			end
		end
		if not ready then
			if left > 0 and left <= 30 then
				Coach.nudge(coach, "time", "⏰", "30 seconds left! Press READY when you're done.")
				view:attention(idle)
				return
			end
			-- Early rounds teach as you play: each tip shows up at the moment it's useful.
			local early = (state.round or 1) <= 2
			local ordered = countOf(builder.orders)
			local supported = false
			for _, o in builder.orders do
				if o.type == "support" then
					supported = true
				end
			end
			if early and #idle > 0 and ordered == 0 then
				Coach.nudge(coach, "learn-drag", "👆", "Drag one of your units onto a glowing space to move it there.")
				view:attention(idle)
				return
			end
			if early and #idle > 0 and not supported and ordered >= 1 then
				Coach.nudge(coach, "learn-support" .. #idle, "🤝", "Tip: drag another unit onto the same target to help it. Two beats one!")
				view:attention(idle)
				return
			end
			if #idle > 0 then
				Coach.nudge(coach, "idle" .. #idle, "👉", string.format("%d of your units %s no orders. Drag one to a glowing space, or onto itself to hold.", #idle, plural(#idle, "has", "have")))
				view:attention(idle)
				return
			end
			Coach.nudge(coach, "ready", "✅", if (state.round or 1) <= 2
				then "All orders in! Everyone moves at once. Make deals, then press READY."
				else "All orders in! Press READY when you're done talking.")
			view:attention({})
			return
		end
		Coach.nudge(coach, "waiting", "⏳", if (state.round or 1) <= 1
			then "You're ready! When everyone is, the moves play out one by one."
			else "You're ready. Waiting for the others...")
		view:attention({})
		return
	end
	Coach.nudge(coach, nil)
	view:attention({})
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
			view:attention(homes)
		end },
		{ icon = "🪖", title = "These are your units", body = "Your little squads are armies and your ships are fleets. Each one can move one space a round.", onShow = function()
			view:attention(mine)
		end },
		{ icon = "👆", title = "Drag to give orders", body = "Drag a unit onto a glowing space to move there. Drop it back on itself to hold still.", onShow = function()
			view:attention({})
		end },
		{ icon = "🤝", title = "Two beats one", body = "Drag a second unit onto the space your first one is attacking, and it helps. The side with more help wins." },
		{ icon = "🏰", title = "Forts make units", body = "After each round you build a new unit at a home fort for every extra fort you hold. Lose forts and you'll have to send units home." },
		{ icon = "💬", title = "Talk, then press READY", body = "Everyone moves at the same time. Make deals, then press READY. When everyone is ready, the round ends early." },
		{ icon = "🎬", title = "Watch it play out", body = "Then every move plays back one at a time, so you can see who went where." },
	}, function()
		updateCoach()
	end)
end
Ui.button(hud.help, "▶  Quick tour (optional)", "primary", function()
	hud.help.Visible = false
	startTour()
end, { Size = UDim2.new(1, 0, 0, 40), TextSize = 15, LayoutOrder = 99 })

refresh = function()
	Hud.clear(hud.panel)
	cardOrder = 0
	local you = state.you

	-- Who you are
	do
		local c = card(nil)
		local color = if you then factionColors[you] else C.muted
		local units, strongholds = 0, 0
		for _, u in state.units or {} do
			if u.faction == you then
				units += 1
			end
		end
		for _, f in state.owners or {} do
			if f == you then
				strongholds += 1
			end
		end
		Ui.text(c, "YOU COMMAND", { Font = Ui.fonts.bold, TextSize = 12, TextColor3 = C.muted, LayoutOrder = 1 })
		Ui.text(c, if you then fname(you) else "Spectating", {
			Font = Ui.fonts.title,
			TextSize = 24,
			TextColor3 = color,
			LayoutOrder = 2,
		})
		if you then
			Ui.text(c, string.format("%d strongholds · %d units", strongholds, units), { TextColor3 = C.muted, LayoutOrder = 3 })
		end
	end

	if state.phase == "orders" and you then
		local n = myAllowance()
		if blitz and n > 0 then
			local c = card("Builds")
			local placed = countOf(builder.builds)
			Ui.text(c, string.format("<b>%d of %d</b> placed. New units appear first and hold this round, and your other units can support them.", placed, n), { LayoutOrder = 1 })
			local row = Instance.new("Frame")
			row.LayoutOrder = 2
			row.Size = UDim2.new(1, 0, 0, 36)
			row.BackgroundTransparency = 1
			Ui.list(row, 6, true)
			row.Parent = c
			for _, kind in { "army", "fleet" } do
				local on = buildKind == kind
				Ui.button(row, (if on then "✓ " else "+ ") .. (if kind == "army" then "Army" else "Fleet"), if on then "good" else "neutral", function()
					buildKind = if on then nil else kind
					disbandMode = false
					refresh()
				end, { Size = UDim2.new(0.5, -3, 1, 0) })
			end
			for at, kind in builder.builds do
				Ui.button(c, "＋ " .. kind .. " in " .. pname(at) .. "   ✕", "ghost", function()
					builder.builds[at] = nil
					sendOrders()
				end, { LayoutOrder = 3, TextXAlignment = Enum.TextXAlignment.Left })
			end
			if #buildSites() == 0 then
				Ui.text(c, "No free home stronghold to build in.", { TextColor3 = C.muted, LayoutOrder = 4 })
			end
		elseif blitz and n < 0 then
			local c = card("Disbands")
			Ui.text(c, string.format("Too few strongholds: disband <b>%d</b>. %d picked. Any you don't pick are chosen for you, farthest from home first.", -n, countOf(builder.disbands)), { LayoutOrder = 1 })
			Ui.button(c, if disbandMode then "✓ Picking units" else "Pick units to disband", if disbandMode then "good" else "neutral", function()
				disbandMode = not disbandMode
				buildKind = nil
				refresh()
			end, { LayoutOrder = 2 })
		end

		if builder.selected and not builder.choices then
			local c = card(pname(builder.selected :: string))
			Ui.text(c, builder.mode == "move" and "Drag or click where it should go." or builder.message, { TextColor3 = C.muted, LayoutOrder = 1 })
			local row = Instance.new("Frame")
			row.LayoutOrder = 2
			row.Size = UDim2.new(1, 0, 0, 34)
			row.BackgroundTransparency = 1
			Ui.list(row, 4, true)
			row.Parent = c
			local function act(text: string, fn: () -> ())
				Ui.button(row, text, "neutral", fn, { Size = UDim2.new(0.25, -3, 1, 0), TextSize = 13 })
			end
			act("Hold", function()
				builder:holdSelected()
				sendOrders()
			end)
			act("Support", function()
				builder:setMode("support")
				refresh()
			end)
			act("Ferry", function()
				builder:setMode("ferry")
				refresh()
			end)
			act("Cancel", function()
				builder:cancel()
				refresh()
			end)
		end

		local c = card("Your orders")
		local list = builder:list()
		if #list == 0 then
			Ui.text(c, "Drag a unit to give it an order. Units without one hold.", { TextColor3 = C.muted, LayoutOrder = 1 })
		end
		for i, o in list do
			Ui.button(c, describe(o) .. "", "ghost", function()
				builder:clearOrder(o.unit)
				sendOrders()
			end, {
				LayoutOrder = i,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextSize = 14,
				Size = UDim2.new(1, 0, 0, 32),
			})
		end
		if #list > 0 then
			Ui.text(c, "Tap an order to cancel it.", { TextColor3 = C.muted, TextSize = 12, LayoutOrder = 999 })
		end
		for at in builder.disbands do
			Ui.text(c, "✕ disband " .. pname(at), { TextColor3 = C.bad, LayoutOrder = 1000 })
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
	elseif state.phase == "lobby" then
		local c = card("Lobby")
		Ui.text(c, "Waiting for players to join…", { TextColor3 = C.muted })
	end

	if state.lastReport then
		local c = card("Last round")
		Ui.button(c, "▶  Replay round " .. tostring(state.lastReport.round), "neutral", function()
			playReport(state.lastReport, true)
		end, { LayoutOrder = 1 })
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
			toast("Click a glowing stronghold to build a " .. buildKind .. ". Click it again to remove.")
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
	view:setOrders(builder:list())
	view:setUnits(boardUnits(), factionColors)
	updateCoach()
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

local shownGameOver = false
local function renderTop()
	local left = (state.deadline or 0) - workspace:GetServerTimeNow()
	if state.phase == "over" then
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
		Hud.setTop(hud, "GAME OVER", "", nil, false)
		if not shownGameOver then
			shownGameOver = true
			hud.overlayTitle.Text = if #names > 1 then "A shared victory" else "Victory"
			hud.overlayBody.Text = why .. "\n" .. table.concat(names, " & ") .. (if #names > 1 then " share the win" else " wins") .. " with the most strongholds."
			hud.overlay.Visible = true
		end
	elseif state.phase == "lobby" then
		Hud.setTop(hud, "PACTFALL", "Waiting for players", math.max(0, left), false)
	elseif blitz and state.round then
		Hud.setTop(hud, string.format("ROUND %d / %d", state.round, state.maxRounds), PHASE_NAMES[state.phase] or state.phase, left, state.finalRound == true)
	else
		Hud.setTop(hud, string.format("%s %d", string.upper(state.season), 1900 + state.year), PHASE_NAMES[state.phase] or state.phase, left, false)
	end
end

-- Playback ------------------------------------------------------------------------------------
local playing = 0 -- playback id; a new playback or Skip stops the old one
local speed = 1
skipButton.Activated:Connect(function()
	playing += 1
	revealing = false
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

local lastPlayed = -1

-- Every order of the round, coloured by its owner, for the reveal.
local function revealOrders(report: any, startUnits: any, skip: { [string]: boolean }): { any }
	local out = {}
	for at, r in report.resolution.results do
		local u = startUnits[at]
		if r.order.type ~= "hold" and not skip[at] then
			local o = table.clone(r.order)
			o.color = if u and r.order.type == "move" then factionColors[u.faction] else nil
			table.insert(out, o)
		end
	end
	return out
end

local function endReveal()
	revealing = false
	caption.Visible = false
	cameraTarget = nil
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
	local scenes = Narrate.scenes(map, report)
	local startUnits = reportStart[report.round]
	playing += 1
	local id = playing
	local res = report.resolution
	task.spawn(function()
		revealing = startUnits ~= nil
		caption.Visible = true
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
			task.wait(2 / speed)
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
			end
			if not quick then
				view:highlight(set, sc.focus[1])
			end
			local speed = pace
			if board then
				task.wait(0.9 / speed)
				if sc.kind == "build" then
					for _, b in report.builds do
						if table.find(sc.focus, b.at) then
							board[b.at] = { faction = b.faction, kind = b.kind }
						end
					end
					redraw()
					for _, at in sc.focus do
						if board[at] then
							view:popIn(at, 0.9 / speed)
						end
					end
				elseif sc.kind == "disband" then
					view:removeUnit(sc.focus[1], 0.5 / speed)
					board[sc.focus[1]] = nil
				elseif sc.kind == "battle" or sc.kind == "moves" then
					local province = sc.focus[1]
					if sc.kind == "battle" and res.dislodged[province] then
						view:removeUnit(province, 0.5 / speed)
					end
					for _, at in sc.focus do
						local to = res.moved[at]
						if to and (sc.kind == "moves" or to == province) and not done[at] then
							view:animateMove(at, to, 0.8 / speed)
						end
						done[at] = true
					end
					view:setOrders(revealOrders(report, board, done))
				end
				task.wait(1.6 / speed)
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
	if buildKind and (builder.builds[id] or table.find(buildSites(), id)) then
		if builder:toggleBuild(id, buildKind, buildSites(), myAllowance()) then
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
	local targets = builder:dropTargets(from)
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

local panning = false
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
		if id and state.phase == "orders" and not isBuildClick and not disbandMode then
			buildKind = nil -- dragging a unit leaves build mode
			local u = state.units[id]
			if u and u.faction == state.you then
				dragFrom = id
				dragStart = UserInputService:GetMouseLocation()
				if input.UserInputType == Enum.UserInputType.Touch then
					dragStart = pos
				end
				-- show where it can go while dragging
				view:highlight(builder:dropTargets(id), id)
			end
		end
		if dragFrom == nil and id then
			clickProvince(id)
		end
	elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
		panning = true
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
		elseif input.KeyCode == Enum.KeyCode.S then
			builder:setMode("support")
			refresh()
		elseif input.KeyCode == Enum.KeyCode.F then
			builder:setMode("ferry")
			refresh()
		end
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton2 then
		panning = false
	elseif (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) and dragFrom then
		local from = dragFrom :: string
		local pos = if input.UserInputType == Enum.UserInputType.Touch
			then Vector2.new(input.Position.X, input.Position.Y)
			else UserInputService:GetMouseLocation()
		local moved = dragStart ~= nil and (pos - (dragStart :: Vector2)).Magnitude > DRAG_PIXELS
		dragFrom, dragStart = nil, nil
		local touch = input.UserInputType == Enum.UserInputType.Touch
		local to = landing(from, if touch then pos else nil, touch)
		if moved and to then
			if builder:drop(from, to) then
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
	elseif input.UserInputType == Enum.UserInputType.MouseMovement and panning then
		cameraTarget = nil
		focus -= Vector3.new(input.Delta.X, 0, input.Delta.Y) * zoom * 0.003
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
		local targets = builder:dropTargets(from)
		local preview = builder:list()
		if over and targets[over] and over ~= from then
			table.insert(preview, { unit = from, type = "move", to = over })
		end
		view:highlight(targets, if over and targets[over] then over else from)
		view:setOrders(preview)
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
			local sub = "Talk, then give your orders"
			if s.round == 1 and state.you and map.factions[state.you] then
				sub = "You are " .. fname(state.you) .. ". Hold the most forts after " .. tostring(s.maxRounds or 10) .. " rounds to win!"
			end
			Hud.splash(hud, if s.finalRound then "FINAL ROUND" else "ROUND " .. s.round, sub)
		elseif s.phase == "retreats" and next(myRetreats()) then
			Hud.splash(hud, "RETREAT", "Pick where your dislodged units go")
		end
		log("phase", s.phase, s.season, s.year, "you =", state.you)
	else
		builder.units = s.units
	end
	view:setOwners(s.owners, factionColors)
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
	local side = hud.panel.Parent :: GuiObject
	side.Visible = open
	if not open then
		hud.sheet.Visible = false
	end
end
-- Frame the whole board (used when the board opens, so the cut matches the table miniature).
local function frameBoard()
	local minX: number, maxX: number, minZ: number, maxZ: number = math.huge, -math.huge, math.huge, -math.huge
	for id in map.provinces do
		local c = view:centerOf(id)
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
	local spanZ, spanX = maxZ - minZ + 30, maxX - minX + 30
	-- visible depth at this tilt is about 1.3 x zoom
	zoom = math.clamp(math.max(spanZ / 1.3, spanX / (1.3 * aspect)), 25, 400)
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
		applyBoardOpen()
		updateCoach()
		task.wait(0.5)
	end
end)
