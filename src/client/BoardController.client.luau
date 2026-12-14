--!strict
-- The player's view: a 3D board, a top-down camera and click-to-order.
--   Left click: select your unit / pick a province.   H hold, M move, S support, F ferry, Esc cancel.
--   WASD or arrow keys pan, mouse wheel zooms, right-drag pans.
-- Orders are sent to the server after every change; press Ready to end the turn early.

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
local Registry = require(Shared:WaitForChild("Maps"):WaitForChild("Registry"))
local BoardView = require(script.Parent:WaitForChild("BoardView"))

local remotes = ReplicatedStorage:WaitForChild("Remotes")
local SubmitOrders = remotes:WaitForChild("SubmitOrders") :: RemoteFunction
local SetReady = remotes:WaitForChild("SetReady") :: RemoteEvent
local StateChanged = remotes:WaitForChild("StateChanged") :: RemoteEvent
local GetState = remotes:WaitForChild("GetState") :: RemoteFunction

local player = Players.LocalPlayer
local state: any = GetState:InvokeServer()
log("joined; faction =", state.you, "phase =", state.phase, "map =", state.mapName)

local entry = Registry.get(state.mapName)
local map = Map.build(entry.def)
local factionColors: { [string]: Color3 } = {}
for _, f in map.def.factions do
	factionColors[f.id] = Color3.fromRGB(f.color.r, f.color.g, f.color.b)
end

local view = BoardView.new(map, entry.geometry, factionColors)
view.root.Parent = workspace
local builder = OrderBuilder.new(map, state.units, state.you)

-- Camera ---------------------------------------------------------------------------------
local camera = workspace.CurrentCamera
local focus = Vector3.new(0, 0, 0)
local zoom = 170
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
	focus += move * speed
	updateCamera()
end)

-- HUD -------------------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "PactfallHud"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local top = Instance.new("TextLabel")
top.Size = UDim2.new(1, 0, 0, 34)
top.BackgroundColor3 = Color3.fromRGB(20, 22, 28)
top.BackgroundTransparency = 0.2
top.TextColor3 = Color3.new(1, 1, 1)
top.Font = Enum.Font.GothamBold
top.TextSize = 20
top.Parent = gui

local hint = Instance.new("TextLabel")
hint.Size = UDim2.new(1, 0, 0, 28)
hint.Position = UDim2.fromOffset(0, 34)
hint.BackgroundTransparency = 0.4
hint.BackgroundColor3 = Color3.fromRGB(20, 22, 28)
hint.TextColor3 = Color3.fromRGB(255, 235, 150)
hint.Font = Enum.Font.Gotham
hint.TextSize = 18
hint.Parent = gui

local panel = Instance.new("ScrollingFrame")
panel.Size = UDim2.new(0, 280, 1, -80)
panel.Position = UDim2.new(1, -290, 0, 70)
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
local function button(text: string, fn: () -> (), color: Color3?)
	order += 1
	local b = Instance.new("TextButton")
	b.LayoutOrder = order
	b.Size = UDim2.new(1, 0, 0, 32)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 16
	b.Text = text
	b.BackgroundColor3 = color or Color3.fromRGB(70, 80, 100)
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Parent = panel
	b.Activated:Connect(fn)
end

local sendOrders: () -> ()
local refresh: () -> ()

refresh = function()
	for _, c in panel:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	order = 0
	local you = state.you
	local fname = if you and map.factions[you] then map.factions[you].name else "Spectator"
	label("You are: " .. fname, if you then factionColors[you] else nil)
	if state.phase == "orders" and you then
		if builder.selected then
			label("Selected: " .. builder.selected .. " (" .. builder.mode .. ")")
			button("Hold (H)", function()
				builder:holdSelected()
				sendOrders()
			end)
			button("Move (M)", function()
				builder:setMode("move")
				refresh()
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
		label("Your orders (units without one hold):", Color3.fromRGB(180, 200, 255))
		for _, o in builder:list() do
			label("  " .. OrderBuilder.describe(o))
		end
		local ready = state.ready and state.ready[you]
		button(if ready then "Ready! (click to undo)" else "Ready - end my turn", function()
			SetReady:FireServer(not ready)
		end, if ready then Color3.fromRGB(60, 150, 80) else Color3.fromRGB(150, 110, 40))
	elseif state.phase == "lobby" then
		label("Waiting for players to join...")
	end
	if state.lastResolution then
		label("Last turn:", Color3.fromRGB(180, 200, 255))
		local lines = {}
		for _, r in state.lastResolution.results do
			if r.order.type ~= "hold" or not r.success then
				table.insert(lines, "  " .. OrderBuilder.describe(r.order) .. (if r.success then "" else "  [" .. tostring(r.reason) .. "]"))
			end
		end
		table.sort(lines)
		for _, l in lines do
			label(l)
		end
	end
	hint.Text = builder.message
	view:highlight(if state.phase == "orders" then builder:candidates() else {}, builder.selected)
	view:setOrders(builder:list())
end

sendOrders = function()
	refresh()
	local ok, err = SubmitOrders:InvokeServer(builder:list())
	if not ok then
		log("server refused orders:", err)
		hint.Text = "Server refused orders: " .. tostring(err)
	end
end

local function renderTop()
	local left = math.max(0, math.floor((state.deadline or 0) - workspace:GetServerTimeNow()))
	if state.winner then
		top.Text = map.factions[state.winner].name .. " wins!"
	elseif state.phase == "lobby" then
		top.Text = "Lobby - starting soon"
	else
		top.Text = string.format("%s %d  |  %s  |  %d s left", state.season, 1900 + state.year, state.phase, left)
	end
end

-- Input -----------------------------------------------------------------------------------
local function provinceUnderMouse(): string?
	local pos = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(pos.X, pos.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { view.root:FindFirstChild("Provinces") :: Instance }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 2000, params)
	if hit then
		return hit.Instance:GetAttribute("Province") :: string?
	end
	return nil
end

local dragging = false
UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		local id = provinceUnderMouse()
		log("click", id, "phase", state.phase, "selected", builder.selected, "mode", builder.mode)
		if id == nil then
			return
		end
		if state.phase ~= "orders" then
			hint.Text = id .. ": " .. map.provinces[id].name .. " (orders open during the order phase)"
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
	elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
		dragging = true
	elseif input.KeyCode == Enum.KeyCode.Escape then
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
		dragging = false
	end
end)
UserInputService.InputChanged:Connect(function(input, processed)
	if input.UserInputType == Enum.UserInputType.MouseWheel and not processed then
		zoom = math.clamp(zoom - input.Position.Z * zoom * 0.12, 25, 400)
	elseif input.UserInputType == Enum.UserInputType.MouseMovement and dragging then
		focus -= Vector3.new(input.Delta.X, 0, input.Delta.Y) * zoom * 0.003
	end
end)

-- State updates -----------------------------------------------------------------------------
local lastPhaseKey = ""
local function applyState(s: any)
	local you = state.you
	state = s
	if state.you == nil then
		state.you = you
	end
	local faction = player:GetAttribute("Faction")
	if state.you == nil and typeof(faction) == "string" and faction ~= "spectator" then
		state.you = faction
	end
	local key = tostring(s.phase) .. tostring(s.season) .. tostring(s.year)
	if key ~= lastPhaseKey then
		lastPhaseKey = key
		builder:reset(s.units, state.you)
		log("phase", s.phase, s.season, s.year, "you =", state.you)
	else
		builder.units = s.units
	end
	view:setOwners(s.owners, factionColors)
	view:setUnits(s.units, factionColors)
	refresh()
	renderTop()
end

StateChanged.OnClientEvent:Connect(applyState)
applyState(state)

task.spawn(function()
	while true do
		renderTop()
		task.wait(0.5)
	end
end)
