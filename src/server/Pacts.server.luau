--!strict
-- One-tap pact cards between powers (rules in WarRoom/Pacts). Works with or without the war
-- room and needs no chat: the client only ever sends a template id and a province or power id,
-- never free text, so players who can't chat with each other can still make deals.
--
-- Remotes in ReplicatedStorage.PactRemotes:
--   ProposePact (RemoteEvent)    client -> server: (toFaction, templateId, arg?)
--   RespondPact (RemoteEvent)    client -> server: (pactId, accept)
--   PactsChanged (RemoteEvent)   server -> client: (list of the player's cards, event?)
--   GetPacts (RemoteFunction)    the player's cards now

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Pacts = require(Shared:WaitForChild("WarRoom"):WaitForChild("Pacts"))
local Map = require(Shared:WaitForChild("Core"):WaitForChild("Map"))
local Registry = require(Shared:WaitForChild("Maps"):WaitForChild("Registry"))

local remotes = Instance.new("Folder")
remotes.Name = "PactRemotes"
local ProposePact = Instance.new("RemoteEvent")
ProposePact.Name = "ProposePact"
ProposePact.Parent = remotes
local RespondPact = Instance.new("RemoteEvent")
RespondPact.Name = "RespondPact"
RespondPact.Parent = remotes
local PactsChanged = Instance.new("RemoteEvent")
PactsChanged.Name = "PactsChanged"
PactsChanged.Parent = remotes
local GetPacts = Instance.new("RemoteFunction")
GetPacts.Name = "GetPacts"
GetPacts.Parent = remotes
remotes.Parent = ReplicatedStorage

local state = Pacts.new()
local map: any = nil
task.spawn(function()
	local name = workspace:GetAttribute("Map")
	while name == nil do
		workspace:GetAttributeChangedSignal("Map"):Wait()
		name = workspace:GetAttribute("Map")
	end
	map = Map.build(Registry.get(name :: string).def)
end)

local function factionOf(p: Player): string?
	local f = p:GetAttribute("Faction")
	if typeof(f) == "string" and f ~= "spectator" then
		return f
	end
	return nil
end

local function playerOf(faction: string): Player?
	for _, p in Players:GetPlayers() do
		if factionOf(p) == faction then
			return p
		end
	end
	return nil
end

local function seated(): { [string]: boolean }
	local out = {}
	for _, p in Players:GetPlayers() do
		local f = factionOf(p)
		if f then
			out[f] = true
		end
	end
	return out
end

local function round(): number
	local r = workspace:GetAttribute("Round")
	return if typeof(r) == "number" then r else 0
end

local function push(faction: string, event: any?)
	local p = playerOf(faction)
	if p then
		PactsChanged:FireClient(p, Pacts.visibleTo(state, faction), event)
	end
end

GetPacts.OnServerInvoke = function(p: Player)
	local f = factionOf(p)
	return if f then Pacts.visibleTo(state, f) else {}
end

ProposePact.OnServerEvent:Connect(function(p: Player, to: any, template: any, arg: any)
	local from = factionOf(p)
	if from == nil or map == nil or typeof(to) ~= "string" or typeof(template) ~= "string" then
		return
	end
	if arg ~= nil and typeof(arg) ~= "string" then
		return
	end
	local pact, why = Pacts.propose(state, map, seated(), from, to, template, arg, round(), workspace:GetServerTimeNow())
	if pact then
		print("[Pactfall pacts]", from, "->", to, template, arg or "")
		push(from, { kind = "sent", id = pact.id })
		push(to, { kind = "received", id = pact.id })
	else
		PactsChanged:FireClient(p, Pacts.visibleTo(state, from), { kind = "refused", reason = why })
	end
end)

RespondPact.OnServerEvent:Connect(function(p: Player, id: any, accept: any)
	local f = factionOf(p)
	if f == nil or typeof(id) ~= "number" then
		return
	end
	local pact = Pacts.respond(state, f, id, accept == true)
	if pact then
		print("[Pactfall pacts]", f, pact.status, "#" .. pact.id)
		push(pact.from, { kind = "answered", id = pact.id })
		push(pact.to, { kind = "answered", id = pact.id })
	end
end)

workspace:GetAttributeChangedSignal("Round"):Connect(function()
	Pacts.newRound(state, round())
	for f in seated() do
		push(f)
	end
end)

-- GameService checks this round's accepted cards for betrayals after each round, so the
-- replay can call them out (see Core/Pacts.checkBetrayals).
local accepted = Instance.new("BindableFunction")
accepted.Name = "PactfallAcceptedPacts"
accepted.OnInvoke = function()
	local now = round()
	local out: { any } = {}
	for _, p in state.pacts do
		if p.status == "accepted" and p.round == now then
			table.insert(out, { id = p.id, from = p.from, to = p.to, template = p.template, arg = p.arg })
		end
	end
	table.sort(out, function(a: any, b: any): boolean
		return a.id < b.id
	end)
	return out
end
accepted.Parent = game:GetService("ServerStorage")
