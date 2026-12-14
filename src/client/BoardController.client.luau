--!strict
-- Placeholder 2D board: shows provinces, units and owners; lets the player write orders.
-- Click your unit, pick Hold / Move / Support / Ferry, then click the province(s) involved.
-- Meant to be replaced by a 3D tabletop later; the order flow stays the same.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Core = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Core")
local Map = require(Core:WaitForChild("Map"))
local remotes = ReplicatedStorage:WaitForChild("Remotes")
local SubmitOrders = remotes:WaitForChild("SubmitOrders") :: RemoteFunction
local SetReady = remotes:WaitForChild("SetReady") :: RemoteEvent
local StateChanged = remotes:WaitForChild("StateChanged") :: RemoteEvent
local GetState = remotes:WaitForChild("GetState") :: RemoteFunction

local map = Map.build(Map.Emberreach)
local player = Players.LocalPlayer

local gui = Instance.new("ScreenGui")
gui.Name = "PactfallBoard"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local boardFrame = Instance.new("Frame")
boardFrame.Size = UDim2.fromScale(0.6, 0.85)
boardFrame.Position = UDim2.fromScale(0.02, 0.1)
boardFrame.BackgroundColor3 = Color3.fromRGB(28, 34, 44)
boardFrame.Parent = gui
local aspect = Instance.new("UIAspectRatioConstraint")
aspect.Parent = boardFrame

local status = Instance.new("TextLabel")
status.Size = UDim2.fromScale(0.6, 0.06)
status.Position = UDim2.fromScale(0.02, 0.02)
status.BackgroundTransparency = 1
status.TextColor3 = Color3.new(1, 1, 1)
status.TextScaled = true
status.Parent = gui

local panel = Instance.new("Frame")
panel.Size = UDim2.fromScale(0.3, 0.85)
panel.Position = UDim2.fromScale(0.66, 0.1)
panel.BackgroundColor3 = Color3.fromRGB(40, 40, 48)
panel.Parent = gui
local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 4)
layout.Parent = panel

local state: any = GetState:InvokeServer()
local orders: { [string]: any } = {} -- unit province -> order
local selecting: { unit: string?, mode: string?, target: string? } = {}

local buttons: { [string]: TextButton } = {}
for id, p in map.provinces do
	local b = Instance.new("TextButton")
	b.Name = id
	b.Size = UDim2.fromScale(0.09, 0.07)
	b.AnchorPoint = Vector2.new(0.5, 0.5)
	b.Position = UDim2.fromScale(p.pos.x / 100, p.pos.y / 100)
	b.TextScaled = true
	b.BackgroundColor3 = if p.kind == "sea" then Color3.fromRGB(40, 80, 130) else Color3.fromRGB(110, 100, 80)
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Parent = boardFrame
	buttons[id] = b
end

local function describe(o: any): string
	if o.type == "hold" then
		return o.unit .. " holds"
	elseif o.type == "move" then
		return o.unit .. " -> " .. o.to
	elseif o.type == "support" then
		return o.unit .. " supports " .. o.target .. (if o.to then " -> " .. o.to else " holding")
	elseif o.type == "ferry" then
		return o.unit .. " ferries " .. o.target .. " -> " .. o.to
	end
	return "?"
end

local function renderPanel()
	for _, c in panel:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local function label(text: string)
		local l = Instance.new("TextLabel")
		l.Size = UDim2.new(1, 0, 0, 24)
		l.BackgroundTransparency = 1
		l.TextColor3 = Color3.new(1, 1, 1)
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.Text = text
		l.Parent = panel
	end
	local function button(text: string, fn: () -> ())
		local b = Instance.new("TextButton")
		b.Size = UDim2.new(1, 0, 0, 30)
		b.Text = text
		b.Parent = panel
		b.Activated:Connect(fn)
	end
	label("You are: " .. tostring(state.you or "spectating"))
	if selecting.unit then
		label("Selected: " .. selecting.unit .. (if selecting.mode then " (" .. selecting.mode .. ")" else ""))
		for _, mode in { "hold", "move", "support", "ferry" } do
			button(mode, function()
				if mode == "hold" then
					orders[selecting.unit :: string] = { unit = selecting.unit, type = "hold" }
					selecting = {}
				else
					selecting.mode = mode
				end
				renderPanel()
			end)
		end
	end
	label("Your orders:")
	for _, o in orders do
		label("  " .. describe(o))
	end
	button("Send orders", function()
		local list = {}
		for _, o in orders do
			table.insert(list, o)
		end
		SubmitOrders:InvokeServer(list)
	end)
	button("Ready", function()
		SetReady:FireServer(true)
	end)
	if state.lastResolution then
		label("Last turn:")
		for _, r in state.lastResolution.results do
			label("  " .. describe(r.order) .. (if r.success then "  ok" else "  failed: " .. tostring(r.reason)))
		end
	end
end

local function renderBoard()
	for id, b in buttons do
		local u = state.units[id]
		local owner = state.owners[id]
		local label = id
		if map.provinces[id].stronghold then
			label ..= "*"
		end
		if u then
			label ..= "\n" .. u.faction .. " " .. (if u.kind == "army" then "A" else "F")
		end
		b.Text = label
		local f = if u then map.factions[u.faction] else (if owner then map.factions[owner] else nil)
		b.BorderColor3 = if f then Color3.fromRGB(f.color.r, f.color.g, f.color.b) else Color3.new(0, 0, 0)
		b.BorderSizePixel = if f then 4 else 1
	end
	local left = math.max(0, math.floor((state.deadline or 0) - workspace:GetServerTimeNow()))
	status.Text = string.format("%s, year %d: %s (%ds)", state.season, state.year, state.phase, left)
	if state.winner then
		status.Text = map.factions[state.winner].name .. " wins!"
	end
end

for id, b in buttons do
	b.Activated:Connect(function()
		if state.phase ~= "orders" then
			return
		end
		local u = state.units[id]
		if selecting.unit == nil or selecting.mode == nil then
			if u and u.faction == state.you then
				selecting = { unit = id }
			end
		elseif selecting.mode == "move" then
			orders[selecting.unit :: string] = { unit = selecting.unit, type = "move", to = id }
			selecting = {}
		elseif selecting.target == nil then
			-- support/ferry: first click picks the unit being helped;
			-- the second click picks its destination (click it again to support a hold)
			selecting.target = id
		else
			local to = if id == selecting.target then nil else id
			orders[selecting.unit :: string] = { unit = selecting.unit, type = selecting.mode, target = selecting.target, to = to }
			selecting = {}
		end
		renderPanel()
	end)
end

StateChanged.OnClientEvent:Connect(function(s)
	local you = state.you or player:GetAttribute("Faction")
	state = s
	state.you = if you == "spectator" then nil else you
	if s.phase ~= "orders" then
		orders = {}
	end
	renderBoard()
	renderPanel()
end)

task.spawn(function()
	while true do
		renderBoard()
		task.wait(1)
	end
end)
renderPanel()
