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
local function updateCamera()
	camera.CameraType = Enum.CameraType.Scriptable
	local eye = focus + Vector3.new(0, zoom, zoom * 0.45)
	camera.CFrame = CFrame.lookAt(eye, focus)
end
RunService.RenderStepped:Connect(function(dt)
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
local gui = Instance.new("ScreenGui")
gui.Name = "PactfallHud"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local DARK = Color3.fromRGB(20, 22, 28)

local top = Instance.new("TextLabel")
top.Size = UDim2.new(1, 0, 0, 34)
top.BackgroundColor3 = DARK
top.BackgroundTransparency = 0.2
top.TextColor3 = Color3.new(1, 1, 1)
top.Font = Enum.Font.GothamBold
top.TextSize = 20
top.Parent = gui

local hint = Instance.new("TextLabel")
hint.Size = UDim2.new(1, 0, 0, 28)
hint.Position = UDim2.fromOffset(0, 34)
hint.BackgroundTransparency = 0.4
hint.BackgroundColor3 = DARK
hint.TextColor3 = Color3.fromRGB(255, 235, 150)
hint.Font = Enum.Font.Gotham
hint.TextSize = 18
hint.Parent = gui

local panel = Instance.new("ScrollingFrame")
panel.Size = UDim2.new(0, 290, 1, -80)
panel.Position = UDim2.new(1, -300, 0, 70)
panel.BackgroundColor3 = Color3.fromRGB(28, 30, 38)
panel.BackgroundTransparency = 0.15
panel.AutomaticCanvasSize = Enum.AutomaticSize.Y
panel.CanvasSize = UDim2.new()
panel.ScrollBarThickness = 6
panel.Parent = gui
local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 4)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = panel
local pad = Instance.new("UIPadding")
pad.PaddingLeft, pad.PaddingRight, pad.PaddingTop = UDim.new(0, 8), UDim.new(0, 8), UDim.new(0, 8)
pad.Parent = panel

-- "Attack or support?" sheet
local sheet = Instance.new("Frame")
sheet.Size = UDim2.new(0, 360, 0, 0)
sheet.AutomaticSize = Enum.AutomaticSize.Y
sheet.AnchorPoint = Vector2.new(0.5, 1)
sheet.Position = UDim2.new(0.5, -150, 1, -20)
sheet.BackgroundColor3 = Color3.fromRGB(34, 36, 46)
sheet.Visible = false
sheet.Parent = gui
local sheetLayout = Instance.new("UIListLayout")
sheetLayout.Padding = UDim.new(0, 6)
sheetLayout.SortOrder = Enum.SortOrder.LayoutOrder
sheetLayout.Parent = sheet
local sheetPad = Instance.new("UIPadding")
sheetPad.PaddingLeft, sheetPad.PaddingRight = UDim.new(0, 10), UDim.new(0, 10)
sheetPad.PaddingTop, sheetPad.PaddingBottom = UDim.new(0, 10), UDim.new(0, 10)
sheetPad.Parent = sheet

-- Playback caption
local caption = Instance.new("Frame")
caption.Size = UDim2.new(0.6, 0, 0, 0)
caption.AutomaticSize = Enum.AutomaticSize.Y
caption.AnchorPoint = Vector2.new(0.5, 0)
caption.Position = UDim2.new(0.5, -150, 0, 74)
caption.BackgroundColor3 = DARK
caption.BackgroundTransparency = 0.1
caption.Visible = false
caption.Parent = gui
local captionLayout = Instance.new("UIListLayout")
captionLayout.Padding = UDim.new(0, 6)
captionLayout.SortOrder = Enum.SortOrder.LayoutOrder
captionLayout.Parent = caption
local captionPad = Instance.new("UIPadding")
captionPad.PaddingLeft, captionPad.PaddingRight = UDim.new(0, 12), UDim.new(0, 12)
captionPad.PaddingTop, captionPad.PaddingBottom = UDim.new(0, 10), UDim.new(0, 10)
captionPad.Parent = caption
local captionText = Instance.new("TextLabel")
captionText.LayoutOrder = 1
captionText.Size = UDim2.new(1, 0, 0, 0)
captionText.AutomaticSize = Enum.AutomaticSize.Y
captionText.BackgroundTransparency = 1
captionText.TextWrapped = true
captionText.Font = Enum.Font.GothamMedium
captionText.TextSize = 20
captionText.TextColor3 = Color3.new(1, 1, 1)
captionText.Parent = caption
local captionRow = Instance.new("Frame")
captionRow.LayoutOrder = 2
captionRow.Size = UDim2.new(1, 0, 0, 30)
captionRow.BackgroundTransparency = 1
captionRow.Parent = caption
local function smallButton(parent: Instance, text: string, x: number): TextButton
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(0, 110, 1, 0)
	b.Position = UDim2.new(0, x, 0, 0)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 15
	b.Text = text
	b.BackgroundColor3 = Color3.fromRGB(70, 80, 100)
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Parent = parent
	return b
end
local chipLabel = Instance.new("TextLabel")
chipLabel.Size = UDim2.new(0, 90, 1, 0)
chipLabel.BackgroundColor3 = Color3.fromRGB(200, 160, 40)
chipLabel.Font = Enum.Font.GothamBold
chipLabel.TextSize = 16
chipLabel.TextColor3 = DARK
chipLabel.Parent = captionRow
local speedButton = smallButton(captionRow, "2x speed", 100)
local skipButton = smallButton(captionRow, "Skip", 220)

local order = 0
local function label(text: string, color: Color3?)
	order += 1
	local l = Instance.new("TextLabel")
	l.LayoutOrder = order
	l.Size = UDim2.new(1, 0, 0, 0)
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.BackgroundTransparency = 1
	l.TextWrapped = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Font = Enum.Font.Gotham
	l.TextSize = 16
	l.TextColor3 = color or Color3.new(1, 1, 1)
	l.Text = text
	l.Parent = panel
end
local function button(text: string, fn: () -> (), color: Color3?, parent: Instance?)
	order += 1
	local b = Instance.new("TextButton")
	b.LayoutOrder = order
	b.Size = UDim2.new(1, 0, 0, 34)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 16
	b.TextWrapped = true
	b.Text = text
	b.BackgroundColor3 = color or Color3.fromRGB(70, 80, 100)
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Parent = parent or panel
	b.Activated:Connect(fn)
end

local HEADING = Color3.fromRGB(180, 200, 255)
local GREEN = Color3.fromRGB(60, 150, 80)
local AMBER = Color3.fromRGB(150, 110, 40)

local function pname(id: string): string
	local p = map.provinces[id]
	return if p then p.name .. " (" .. id .. ")" else id
end

local function fname(f: string): string
	return if map.factions[f] then map.factions[f].name else f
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

local sendOrders: () -> ()
local refresh: () -> ()
local playReport: (any, boolean?) -> ()
local revealing = false -- playback is drawing the board
local reportStart: { [number]: any } = {} -- round -> units at the start of that round

local function boardUnits()
	local shown = table.clone(state.units or {})
	for at, kind in builder.builds do
		shown[at] = { faction = state.you, kind = kind, ghost = true }
	end
	return shown
end

local function renderSheet()
	for _, c in sheet:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local choices = builder.choices
	sheet.Visible = choices ~= nil
	if choices == nil then
		return
	end
	local title = Instance.new("TextLabel")
	title.LayoutOrder = 0
	title.Size = UDim2.new(1, 0, 0, 26)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 18
	title.TextColor3 = Color3.new(1, 1, 1)
	title.Text = "Attack or support?"
	title.Parent = sheet
	for i, c in choices do
		button(c.label, function()
			builder:choose(i)
			sendOrders()
		end, if i == 1 then Color3.fromRGB(150, 60, 60) else AMBER, sheet)
	end
	button("Cancel", function()
		builder:cancel()
		refresh()
	end, nil, sheet)
end

refresh = function()
	for _, c in panel:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	order = 0
	local you = state.you
	label("You are: " .. (if you then fname(you) else "Spectator"), if you then factionColors[you] else nil)

	if blitz and state.owners then
		local counts: { [string]: number } = {}
		for _, f in state.owners do
			counts[f] = (counts[f] or 0) + 1
		end
		local parts = {}
		for _, f in map.def.factions do
			table.insert(parts, f.name .. " " .. (counts[f.id] or 0))
		end
		label("Strongholds: " .. table.concat(parts, " · "), HEADING)
	end

	if state.phase == "orders" and you then
		local n = myAllowance()
		if blitz and n > 0 then
			local sites = buildSites()
			label(string.format("Builds: %d of %d placed. They land first and hold this round.", countOf(builder.builds), n), HEADING)
			button(if buildKind == "army" then "Placing armies (click to stop)" else "Place army", function()
				buildKind = if buildKind == "army" then nil else "army"
				disbandMode = false
				refresh()
			end, if buildKind == "army" then GREEN else nil)
			button(if buildKind == "fleet" then "Placing fleets (click to stop)" else "Place fleet", function()
				buildKind = if buildKind == "fleet" then nil else "fleet"
				disbandMode = false
				refresh()
			end, if buildKind == "fleet" then GREEN else nil)
			if #sites == 0 then
				label("No free home stronghold to build in.")
			end
		elseif blitz and n < 0 then
			label(string.format("Disband %d unit(s): %d picked. Unpicked ones go automatically.", -n, countOf(builder.disbands)), HEADING)
			button(if disbandMode then "Picking (click to stop)" else "Pick units to disband", function()
				disbandMode = not disbandMode
				buildKind = nil
				refresh()
			end, if disbandMode then GREEN else nil)
		end
		if builder.selected and not builder.choices then
			label("Selected: " .. builder.selected .. " (" .. builder.mode .. ")")
			button("Hold (H)", function()
				builder:holdSelected()
				sendOrders()
			end)
			button("Support (S)", function()
				builder:setMode("support")
				refresh()
			end)
			button("Ferry (F)", function()
				builder:setMode("ferry")
				refresh()
			end)
			button("Cancel (Esc)", function()
				builder:cancel()
				refresh()
			end)
		end
		label("Your orders (units without one hold):", HEADING)
		for _, o in builder:list() do
			button(OrderBuilder.describe(o) .. "   ✕", function()
				builder:clearOrder(o.unit)
				sendOrders()
			end, Color3.fromRGB(45, 50, 64))
		end
		for at, kind in builder.builds do
			label("  build " .. kind .. " in " .. at)
		end
		for at in builder.disbands do
			label("  disband " .. at)
		end
	elseif state.phase == "retreats" and you then
		local mine = myRetreats()
		if next(mine) then
			label("Retreat your dislodged units. If you don't pick, one is picked at random.", HEADING)
			for at, opts in mine do
				label(pname(at) .. ":")
				if #opts == 0 then
					label("  nowhere to go: it will be disbanded")
				end
				for _, to in opts do
					local picked = retreatPicks[at] == to
					button((if picked then "✓ " else "") .. "to " .. pname(to), function()
						retreatPicks[at] = to
						sendOrders()
					end, if picked then GREEN else nil)
				end
			end
		else
			label("Other players are retreating.")
		end
	elseif state.phase == "lobby" then
		label("Waiting for players to join...")
	elseif state.phase == "over" then
		label("Game over.", HEADING)
	end

	if you and (state.phase == "orders" or state.phase == "retreats") then
		local ready = state.ready and state.ready[you]
		button(if ready then "Ready! (click to undo)" else "Ready - end my round", function()
			SetReady:FireServer(not ready)
		end, if ready then GREEN else AMBER)
	end
	if blitz and you and SetPeace and state.phase ~= "over" and state.phase ~= "lobby" then
		label("Your secret switch. When most survivors are on peace, the game ends and the leader wins.", Color3.fromRGB(170, 170, 170))
		button(if peaceOn then "☮ Peace (click for war)" else "⚔ War (click for peace)", function()
			peaceOn = not peaceOn
			;(SetPeace :: RemoteEvent):FireServer(peaceOn)
			refresh()
		end, if peaceOn then Color3.fromRGB(60, 120, 160) else Color3.fromRGB(120, 50, 50))
	end

	if state.lastReport then
		button("Replay last round", function()
			playReport(state.lastReport, true)
		end)
	end

	-- Highlights and hint
	local highlights: { [string]: boolean } = {}
	if state.phase == "orders" then
		if buildKind then
			for _, at in buildSites() do
				highlights[at] = true
			end
			hint.Text = "Click a highlighted stronghold to place a " .. buildKind .. " (click it again to remove)."
		elseif disbandMode then
			for at, u in state.units do
				if u.faction == you then
					highlights[at] = true
				end
			end
			hint.Text = "Click your units to disband."
		else
			highlights = builder:candidates()
			hint.Text = builder.message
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
	view:highlight(highlights, builder.selected)
	view:setOrders(builder:list())
	view:setUnits(boardUnits(), factionColors)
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
		hint.Text = "Server refused orders: " .. tostring(err)
	end
end

local function renderTop()
	local left = math.max(0, math.floor((state.deadline or 0) - workspace:GetServerTimeNow()))
	local clock = string.format("%d:%02d", left // 60, left % 60)
	if state.phase == "over" then
		local names = {}
		for _, f in state.winners or {} do
			table.insert(names, fname(f))
		end
		if #names == 0 and state.winner and map.factions[state.winner] then
			table.insert(names, fname(state.winner))
		end
		local why = if state.endReason == "peace" then "Peace agreed" elseif state.endReason == "last standing" then "Last one standing" else "Final round over"
		top.Text = string.format("%s: %s %s", why, table.concat(names, " & "), if #names > 1 then "share the win!" else "wins!")
	elseif state.phase == "lobby" then
		top.Text = "Lobby - starting soon"
	elseif blitz and state.round then
		top.Text = string.format("%sRound %d of %d  |  %s  |  %s left",
			if state.finalRound then "FINAL ROUND  |  " else "", state.round, state.maxRounds, state.phase, clock)
	else
		top.Text = string.format("%s %d  |  %s  |  %s left", state.season, 1900 + state.year, state.phase, clock)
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
			captionText.Text = string.format("Round %d · orders revealed", report.round)
			chipLabel.Visible = false
			task.wait(2 / speed)
		end
		for i, sc in scenes do
			if playing ~= id then
				return
			end
			captionText.Text = string.format("Round %d · %d/%d\n%s", report.round, i, #scenes, sc.text)
			chipLabel.Text = sc.chip or ""
			chipLabel.Visible = sc.chip ~= nil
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
			if n > 0 then
				cameraTarget = sum / n
			end
			view:highlight(set, sc.focus[1])
			if board then
				task.wait(0.9 / speed)
				if sc.kind == "build" then
					for _, b in report.builds do
						board[b.at] = { faction = b.faction, kind = b.kind }
					end
					redraw()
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
		hint.Text = pname(id)
		return
	end
	if state.phase ~= "orders" then
		hint.Text = pname(id) .. " (orders open during the round)"
		return
	end
	if buildKind then
		if builder:toggleBuild(id, buildKind, buildSites(), myAllowance()) then
			sendOrders()
		else
			refresh()
			hint.Text = builder.message
		end
		return
	end
	if disbandMode then
		if builder:toggleDisband(id, -myAllowance()) then
			sendOrders()
		else
			refresh()
			hint.Text = builder.message
		end
		return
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

local panning = false
local dragFrom: string? = nil
local dragStart: Vector2? = nil
local DRAG_PIXELS = 10

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		local pos = Vector2.new(input.Position.X, input.Position.Y)
		local id = provinceUnderMouse(if input.UserInputType == Enum.UserInputType.Touch then pos else nil)
		dragFrom, dragStart = nil, nil
		if id and state.phase == "orders" and not buildKind and not disbandMode then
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
		local to = provinceUnderMouse(if input.UserInputType == Enum.UserInputType.Touch then pos else nil)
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
	if input.UserInputType == Enum.UserInputType.MouseWheel and not processed then
		zoom = math.clamp(zoom - input.Position.Z * zoom * 0.12, 25, 400)
	elseif input.UserInputType == Enum.UserInputType.MouseMovement and panning then
		cameraTarget = nil
		focus -= Vector3.new(input.Delta.X, 0, input.Delta.Y) * zoom * 0.003
	end
	-- while dragging: light up legal targets, the one under the cursor brightest, with a live arrow
	if dragFrom and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
		local from = dragFrom :: string
		local pos = if input.UserInputType == Enum.UserInputType.Touch then Vector2.new(input.Position.X, input.Position.Y) else nil
		local over = provinceUnderMouse(pos)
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

task.spawn(function()
	while true do
		renderTop()
		task.wait(0.5)
	end
end)
