--!strict
-- One-tap pact cards (see shared/WarRoom/Pacts). A "Pacts" button opens a card where you pick a
-- power, a template and, if needed, a province or a third power; nothing is typed, so it works
-- for players who can't chat. Incoming offers pop up with Accept and Decline wherever you are.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- Lobby servers have no game: the lobby hall and the Play card (LaunchController) run there.
if workspace:GetAttribute("ServerRole") == "lobby" then
	return
end

local Ui = require(script.Parent:WaitForChild("Ui"))
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Pacts = require(Shared:WaitForChild("WarRoom"):WaitForChild("Pacts"))
local Map = require(Shared:WaitForChild("Core"):WaitForChild("Map"))
local Registry = require(Shared:WaitForChild("Maps"):WaitForChild("Registry"))

local player = Players.LocalPlayer
local remotes = ReplicatedStorage:WaitForChild("PactRemotes")
local ProposePact = remotes:WaitForChild("ProposePact") :: RemoteEvent
local RespondPact = remotes:WaitForChild("RespondPact") :: RemoteEvent
local PactsChanged = remotes:WaitForChild("PactsChanged") :: RemoteEvent
local GetPacts = remotes:WaitForChild("GetPacts") :: RemoteFunction
local gameRemotes = ReplicatedStorage:WaitForChild("Remotes")
local GetState = gameRemotes:WaitForChild("GetState") :: RemoteFunction
local StateChanged = gameRemotes:WaitForChild("StateChanged") :: RemoteEvent

local mapName = workspace:GetAttribute("Map")
while mapName == nil do
	workspace:GetAttributeChangedSignal("Map"):Wait()
	mapName = workspace:GetAttribute("Map")
end
local map = Map.build(Registry.get(mapName :: string).def)
local units: { [string]: any } = {}
task.spawn(function()
	local s = GetState:InvokeServer()
	units = s and s.units or {}
end)
StateChanged.OnClientEvent:Connect(function(s: any)
	units = s.units or units
end)

local function me(): string?
	local f = player:GetAttribute("Faction")
	return if typeof(f) == "string" and f ~= "spectator" then f else nil
end

local function colorOf(f: string): Color3
	local info = map.factions[f]
	return if info then Color3.fromRGB(info.color.r, info.color.g, info.color.b) else Ui.colors.muted
end
local function provinceName(id: string): string
	local p = map.provinces[id]
	return if p then p.name else id
end
local function factionName(id: string): string
	local f = map.factions[id]
	return if f then f.name else id
end

local function seatedOthers(): { string }
	local out = {}
	local mine = me()
	for _, p in Players:GetPlayers() do
		local f = p:GetAttribute("Faction")
		if typeof(f) == "string" and f ~= "spectator" and f ~= mine and not table.find(out, f) then
			table.insert(out, f)
		end
	end
	table.sort(out)
	return out
end

-- Provinces worth talking about with a power: where either of you has a unit, and next door.
local function nearbyProvinces(a: string, b: string): { string }
	local set: { [string]: boolean } = {}
	for at, u in units do
		if u.faction == a or u.faction == b then
			set[at] = true
			for n in map.armyAdj[at] or {} do
				set[n] = true
			end
			for n in map.fleetAdj[at] or {} do
				set[n] = true
			end
		end
	end
	local out = {}
	for id in set do
		table.insert(out, id)
	end
	if #out == 0 then
		for id in map.provinces do
			table.insert(out, id)
		end
	end
	table.sort(out, function(x, y)
		return provinceName(x) < provinceName(y)
	end)
	return out
end

-- Screen ------------------------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "PactfallPacts"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 6
gui.Parent = player:WaitForChild("PlayerGui")

-- Top right: the bottom corners belong to the build dock and the READY dock.
local openButton = Ui.button(gui, "🤝 Pacts", "calm", function() end, {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 66), -- clear of Roblox's top bar
	Size = UDim2.fromOffset(120, 44),
	TextSize = 17,
})

local panel = Ui.card(gui, {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 118),
	Size = UDim2.fromOffset(330, 0),
	Visible = false,
})
Ui.padding(panel, 12, 10)
Ui.list(panel, 6)

local offers = Instance.new("Frame") -- incoming offers, shown even when the panel is shut
offers.BackgroundTransparency = 1
offers.AnchorPoint = Vector2.new(1, 0)
offers.Position = UDim2.new(1, -14, 0, 118)
offers.Size = UDim2.fromOffset(330, 0)
offers.AutomaticSize = Enum.AutomaticSize.Y
offers.Parent = gui
local offersLayout = Ui.list(offers, 6)
offersLayout.VerticalAlignment = Enum.VerticalAlignment.Top

-- State --------------------------------------------------------------------------------------------
local cards: { any } = {}
local pickTo: string? = nil
local pickTemplate: string? = nil
local status: string? = nil

local function describe(p: any): string
	return Pacts.describe(p, provinceName, factionName)
end

local render: () -> ()

local function send(arg: string?)
	if pickTo and pickTemplate then
		ProposePact:FireServer(pickTo, pickTemplate, arg)
		status = "Sent to " .. factionName(pickTo) .. "."
		pickTemplate = nil
		render()
	end
end

local function row(parent: Instance, order: number, height: number?): Frame
	local f = Instance.new("Frame")
	f.BackgroundTransparency = 1
	f.Size = UDim2.new(1, 0, 0, height or 30)
	f.LayoutOrder = order
	f.Parent = parent
	return f
end

local function renderOffers()
	for _, c in offers:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	if panel.Visible then
		return
	end
	local mine = me()
	local shown = 0
	for _, p in cards do
		if p.to == mine and p.status == "pending" and shown < 3 then
			shown += 1
			local card = Ui.card(offers, { LayoutOrder = -p.id, BackgroundColor3 = Color3.fromRGB(40, 44, 58) })
			Ui.padding(card, 12, 10)
			Ui.list(card, 6)
			Ui.text(card, string.format("<b>%s</b> offers: %s", factionName(p.from), describe(p)), { LayoutOrder = 1 })
			local r = row(card, 2, 32)
			Ui.list(r, 8, true)
			Ui.button(r, "Accept", "good", function()
				RespondPact:FireServer(p.id, true)
			end, { Size = UDim2.fromOffset(110, 30), LayoutOrder = 1 })
			Ui.button(r, "Decline", "bad", function()
				RespondPact:FireServer(p.id, false)
			end, { Size = UDim2.fromOffset(110, 30), LayoutOrder = 2 })
		end
	end
end

render = function()
	for _, c in panel:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local mine = me()
	local pending = 0
	for _, p in cards do
		if p.to == mine and p.status == "pending" then
			pending += 1
		end
	end
	openButton.Text = if pending > 0 then string.format("🤝 Pacts (%d)", pending) else "🤝 Pacts"
	renderOffers()
	if not panel.Visible then
		return
	end
	if mine == nil then
		Ui.text(panel, "Take a seat to make pacts.", { LayoutOrder = 1 })
		return
	end

	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end

	Ui.heading(panel, "Propose a pact", nextOrder())
	local others = seatedOthers()
	if #others == 0 then
		Ui.text(panel, "No other powers are seated yet.", { TextSize = 14, TextColor3 = Ui.colors.muted, LayoutOrder = nextOrder() })
	end
	local powers = row(panel, nextOrder(), 0)
	powers.AutomaticSize = Enum.AutomaticSize.Y
	local grid = Instance.new("UIGridLayout")
	grid.CellSize = UDim2.fromOffset(98, 30)
	grid.CellPadding = UDim2.fromOffset(6, 6)
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.Parent = powers
	for i, f in others do
		local b = Ui.button(powers, factionName(f), if pickTo == f then "primary" else "ghost", function()
			pickTo = if pickTo == f then nil else f
			pickTemplate = nil
			status = nil
			render()
		end, { LayoutOrder = i, TextSize = 13 })
		local bar = Instance.new("Frame")
		bar.Size = UDim2.new(0, 4, 1, -8)
		bar.Position = UDim2.fromOffset(4, 4)
		bar.BackgroundColor3 = colorOf(f)
		bar.BorderSizePixel = 0
		bar.Parent = b
	end

	if pickTo then
		local to = pickTo :: string
		for _, t in Pacts.templates do
			local label = if t.needs == "province" then string.format(t.text, "...")
				elseif t.needs == "faction" then string.format(t.text, "...")
				else t.text
			Ui.button(panel, label, if pickTemplate == t.id then "primary" else "neutral", function()
				if t.needs == nil then
					pickTemplate = t.id
					send(nil)
				else
					pickTemplate = if pickTemplate == t.id then nil else t.id
					render()
				end
			end, { LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 32), TextSize = 14 })
		end
		local t = pickTemplate and Pacts.byId[pickTemplate]
		if t and t.needs == "province" then
			Ui.text(panel, "Pick the province:", { TextSize = 13, TextColor3 = Ui.colors.muted, LayoutOrder = nextOrder() })
			local list = Instance.new("ScrollingFrame")
			list.LayoutOrder = nextOrder()
			list.Size = UDim2.new(1, 0, 0, 180)
			list.BackgroundTransparency = 1
			list.ScrollBarThickness = 6
			list.AutomaticCanvasSize = Enum.AutomaticSize.Y
			list.CanvasSize = UDim2.new()
			list.Parent = panel
			local g = Instance.new("UIGridLayout")
			g.CellSize = UDim2.fromOffset(146, 28)
			g.CellPadding = UDim2.fromOffset(6, 6)
			g.SortOrder = Enum.SortOrder.LayoutOrder
			g.Parent = list
			for i, id in nearbyProvinces(mine, to) do
				Ui.button(list, provinceName(id), "ghost", function()
					send(id)
				end, { LayoutOrder = i, TextSize = 13 })
			end
		elseif t and t.needs == "faction" then
			Ui.text(panel, "Against which power?", { TextSize = 13, TextColor3 = Ui.colors.muted, LayoutOrder = nextOrder() })
			local r = row(panel, nextOrder(), 0)
			r.AutomaticSize = Enum.AutomaticSize.Y
			local g = Instance.new("UIGridLayout")
			g.CellSize = UDim2.fromOffset(98, 30)
			g.CellPadding = UDim2.fromOffset(6, 6)
			g.SortOrder = Enum.SortOrder.LayoutOrder
			g.Parent = r
			local i = 0
			for _, f in map.def.factions do
				if f.id ~= mine and f.id ~= to then
					i += 1
					Ui.button(r, f.name, "ghost", function()
						send(f.id)
					end, { LayoutOrder = i, TextSize = 13 })
				end
			end
		end
	end
	if status then
		Ui.text(panel, status, { TextSize = 13, TextColor3 = Ui.colors.brass, LayoutOrder = nextOrder() })
	end

	Ui.heading(panel, "Your cards", nextOrder())
	if #cards == 0 then
		Ui.text(panel, "None yet. Pacts don't bind anyone: a promise can still be broken.",
			{ TextSize = 13, TextColor3 = Ui.colors.muted, LayoutOrder = nextOrder() })
	end
	local round = workspace:GetAttribute("Round")
	for i, p in cards do
		if i > 12 then
			break
		end
		local incoming = p.to == mine
		local other = if incoming then p.from else p.to
		local when = if p.round == round then "" else string.format(" <font color=\"#9aa0ae\">(round %d)</font>", p.round)
		local statusText = ({
			pending = if incoming then "waiting for you" else "waiting",
			accepted = "<font color=\"#40a060\">accepted</font>",
			declined = "<font color=\"#b8423c\">declined</font>",
			expired = "<font color=\"#9aa0ae\">lapsed</font>",
		})[p.status] or p.status
		local card = Ui.card(panel, { LayoutOrder = nextOrder(), BackgroundColor3 = Ui.colors.cardHi })
		Ui.padding(card, 10, 8)
		Ui.list(card, 4)
		Ui.text(card, string.format("%s <b>%s</b>: %s%s", if incoming then "From" else "To", factionName(other), describe(p), when),
			{ TextSize = 14, LayoutOrder = 1 })
		Ui.text(card, statusText, { TextSize = 13, LayoutOrder = 2 })
		if incoming and p.status == "pending" then
			local r = row(card, 3, 30)
			Ui.list(r, 8, true)
			Ui.button(r, "Accept", "good", function()
				RespondPact:FireServer(p.id, true)
			end, { Size = UDim2.fromOffset(100, 28), LayoutOrder = 1, TextSize = 13 })
			Ui.button(r, "Decline", "bad", function()
				RespondPact:FireServer(p.id, false)
			end, { Size = UDim2.fromOffset(100, 28), LayoutOrder = 2, TextSize = 13 })
		end
	end
end

openButton.Activated:Connect(function()
	panel.Visible = not panel.Visible
	status = nil
	render()
end)

local REFUSALS = {
	["too fast"] = "Wait a moment before the next offer.",
	["already sent"] = "You already offered that.",
	["too many waiting"] = "Too many offers are waiting for answers.",
	["pick a province"] = "Pick a province.",
	["pick a power"] = "Pick a power.",
	["bad power"] = "That power isn't in the game.",
}

PactsChanged.OnClientEvent:Connect(function(list: any, event: any)
	cards = list or {}
	if typeof(event) == "table" and event.kind == "refused" then
		status = REFUSALS[event.reason] or "Couldn't send that."
	end
	render()
end)

task.spawn(function()
	cards = GetPacts:InvokeServer() or {}
	render()
end)
Players.PlayerAdded:Connect(render)
Players.PlayerRemoving:Connect(function()
	task.defer(render)
end)
player:GetAttributeChangedSignal("Faction"):Connect(render)
