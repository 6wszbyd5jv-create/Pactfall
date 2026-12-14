--!strict
-- Match loop: seats players, runs Spring/Autumn order phases, retreats and muster.
-- Orders stay on the server until the timer ends (or every seated player is ready),
-- then all are revealed and resolved at once.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Core = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Core")
local Map = require(Core:WaitForChild("Map"))
local Adjudicator = require(Core:WaitForChild("Adjudicator"))
local Phases = require(Core:WaitForChild("Phases"))
local Registry = require(ReplicatedStorage.Shared:WaitForChild("Maps"):WaitForChild("Registry"))
local Negotiation = require(script.Parent:WaitForChild("Negotiation"))

local function log(...)
	print("[Pactfall]", ...)
end

local CONFIG = {
	orderSeconds = 180,
	retreatSeconds = 45,
	musterSeconds = 45,
	-- empty seats hold their units ("civil disorder"); solo play is allowed in Studio for testing
	minPlayers = if RunService:IsStudio() then 1 else 2,
	lobbySeconds = if RunService:IsStudio() then 3 else 20,
}

local mapName = workspace:GetAttribute("Map") or Registry.default
workspace:SetAttribute("Map", mapName)
local map = Map.build(Registry.get(mapName).def)
log("map", mapName, "loaded")

-- Remotes -------------------------------------------------------------------------
local remotes = Instance.new("Folder")
remotes.Name = "Remotes"
local SubmitOrders = Instance.new("RemoteFunction")
SubmitOrders.Name = "SubmitOrders"
SubmitOrders.Parent = remotes
local SetReady = Instance.new("RemoteEvent")
SetReady.Name = "SetReady"
SetReady.Parent = remotes
local StateChanged = Instance.new("RemoteEvent")
StateChanged.Name = "StateChanged"
StateChanged.Parent = remotes
local GetState = Instance.new("RemoteFunction")
GetState.Name = "GetState"
GetState.Parent = remotes
remotes.Parent = ReplicatedStorage

-- Match state -----------------------------------------------------------------------
local init = Map.initialState(map)
local match = {
	year = 1,
	season = "Spring" :: "Spring" | "Autumn",
	phase = "lobby" :: "lobby" | "orders" | "retreats" | "muster" | "over",
	deadline = 0,
	units = init.units,
	owners = init.owners,
	seats = {} :: { [string]: number }, -- faction -> userId
	ready = {} :: { [string]: boolean },
	pending = {} :: { [string]: any }, -- faction -> submitted orders for the current phase
	lastResolution = nil :: any,
	retreatOptions = {} :: { [string]: { string } },
	dislodged = {} :: any,
	winner = nil :: string?,
}

local function factionOf(player: Player): string?
	if player == nil then
		return nil
	end
	for f, uid in match.seats do
		if uid == player.UserId then
			return f
		end
	end
	return nil
end

local function publicState()
	return {
		year = match.year,
		season = match.season,
		phase = match.phase,
		deadline = match.deadline,
		units = match.units,
		owners = match.owners,
		seats = match.seats,
		ready = match.ready,
		lastResolution = match.lastResolution,
		retreatOptions = match.retreatOptions,
		muster = if match.phase == "muster" then Phases.musterCounts(match.units, match.owners) else nil,
		winner = match.winner,
	}
end

local function broadcast()
	StateChanged:FireAllClients(publicState())
end

GetState.OnServerInvoke = function(player: Player)
	local s = publicState() :: any
	s.you = factionOf(player)
	s.mapName = mapName
	s.yourOrders = if s.you then match.pending[s.you] else nil
	return s
end

-- Orders are sanity-checked here; full legality is decided by the adjudicator.
SubmitOrders.OnServerInvoke = function(player: Player, payload: any)
	local f = factionOf(player)
	if not f or typeof(payload) ~= "table" then
		log("orders refused from", player.Name, "(not seated)")
		return false, "not seated"
	end
	if match.phase == "orders" then
		local clean = {}
		for _, o in payload do
			if typeof(o) == "table" and typeof(o.unit) == "string" and match.units[o.unit]
				and match.units[o.unit].faction == f then
				table.insert(clean, {
					unit = o.unit,
					type = if table.find({ "hold", "move", "support", "ferry" }, o.type) then o.type else "hold",
					to = if typeof(o.to) == "string" then o.to else nil,
					target = if typeof(o.target) == "string" then o.target else nil,
					viaFerry = o.viaFerry == true,
				})
			end
		end
		match.pending[f] = clean
		log(f, "submitted", #clean, "orders")
	elseif match.phase == "retreats" then
		local clean = {}
		for at, to in payload do
			if typeof(at) == "string" and typeof(to) == "string" and match.dislodged[at]
				and match.dislodged[at].unit.faction == f then
				clean[at] = to
			end
		end
		match.pending[f] = clean
	elseif match.phase == "muster" then
		local clean = {}
		for _, o in payload do
			if typeof(o) == "table" and (o.type == "build" or o.type == "disband") and typeof(o.at) == "string" then
				table.insert(clean, { type = o.type, at = o.at, kind = if o.kind == "fleet" then "fleet" else "army" })
			end
		end
		match.pending[f] = clean
	else
		log("orders refused from", f, "during", match.phase)
		return false, "no orders this phase"
	end
	return true
end

SetReady.OnServerEvent:Connect(function(player: Player, isReady: any)
	local f = factionOf(player)
	if f and match.phase ~= "lobby" then
		match.ready[f] = isReady == true
		log(f, "ready =", match.ready[f])
		broadcast()
	end
end)

-- Seating ---------------------------------------------------------------------------
local function seat(player: Player)
	local existing = factionOf(player)
	if existing then -- rejoining: restore their seat and channels
		player:SetAttribute("Faction", existing)
		task.spawn(Negotiation.onSeated, player, existing, match.seats)
		return
	end
	for _, f in map.def.factions do
		if match.seats[f.id] == nil then
			match.seats[f.id] = player.UserId
			player:SetAttribute("Faction", f.id)
			log("seated", player.Name, "as", f.id)
			task.spawn(Negotiation.onSeated, player, f.id, match.seats)
			broadcast()
			return
		end
	end
	player:SetAttribute("Faction", "spectator")
	log(player.Name, "is spectating (all seats taken)")
end

Players.PlayerAdded:Connect(seat)
for _, p in Players:GetPlayers() do
	seat(p)
end
-- A player who leaves keeps their seat (rejoin resumes it); their units hold meanwhile.

-- Phase loop --------------------------------------------------------------------------
local function waitPhase(seconds: number, needs: { [string]: boolean }?)
	log("phase", match.phase, match.season, match.year, "for", seconds, "s")
	match.deadline = workspace:GetServerTimeNow() + seconds
	match.ready = {}
	broadcast()
	while workspace:GetServerTimeNow() < match.deadline do
		local allReady = true
		local anyone = false
		for f, uid in match.seats do
			if (needs == nil or needs[f]) and Players:GetPlayerByUserId(uid) then
				anyone = true
				if not match.ready[f] then
					allReady = false
				end
			end
		end
		if anyone and allReady then
			break
		end
		task.wait(0.5)
	end
end

local function runOrders()
	match.phase = "orders"
	match.pending = {}
	waitPhase(CONFIG.orderSeconds)
	local all = {}
	for _, list in match.pending do
		for _, o in list do
			table.insert(all, o)
		end
	end
	local res = Adjudicator.resolve(map, match.units, all)
	for at, r in res.results do
		if r.order.type ~= "hold" or not r.success then
			log("  ", at, r.order.type, r.order.target or "", r.order.to or "", if r.success then "ok" else "FAILED " .. tostring(r.reason))
		end
	end
	match.lastResolution = res
	match.units = Adjudicator.applyMoves(match.units, res)
	match.dislodged = res.dislodged
	match.retreatOptions = Phases.retreatOptions(map, match.units, res.dislodged, res.standoffs)
	broadcast()

	if next(res.dislodged) then
		match.phase = "retreats"
		match.pending = {}
		local needs = {}
		for _, d in res.dislodged do
			needs[d.unit.faction] = true
		end
		waitPhase(CONFIG.retreatSeconds, needs)
		local retreats = {}
		for _, r in match.pending do
			for at, to in r do
				retreats[at] = to
			end
		end
		match.units = Phases.resolveRetreats(match.units, match.dislodged, match.retreatOptions, retreats)
	end
	match.dislodged = {}
	match.retreatOptions = {}
end

local function runMuster()
	match.owners = Phases.updateOwners(map, match.units, match.owners)
	match.winner = Phases.winner(map, match.owners)
	if match.winner then
		return
	end
	local counts = Phases.musterCounts(match.units, match.owners)
	local needs = {}
	for f, n in counts do
		if n ~= 0 then
			needs[f] = true
		end
	end
	if not next(needs) then
		return
	end
	match.phase = "muster"
	match.pending = {}
	waitPhase(CONFIG.musterSeconds, needs)
	for f in needs do
		match.units = Phases.resolveMuster(map, match.units, match.owners, f, match.pending[f] or {})
	end
end

task.spawn(function()
	-- lobby: wait for enough players, then a short countdown
	while true do
		local seated = 0
		for _ in match.seats do
			seated += 1
		end
		if seated >= CONFIG.minPlayers then
			break
		end
		task.wait(1)
	end
	log("enough players; starting in", CONFIG.lobbySeconds, "s")
	match.deadline = workspace:GetServerTimeNow() + CONFIG.lobbySeconds
	broadcast()
	task.wait(CONFIG.lobbySeconds)

	while not match.winner do
		match.season = "Spring"
		runOrders()
		match.season = "Autumn"
		runOrders()
		runMuster()
		match.year += 1
	end
	match.phase = "over"
	log("winner:", match.winner)
	broadcast()
end)
