--!strict
-- Match loop: seats players and runs the game.
--   blitz (default): timed rounds, each a year; hidden builds, disbands and a hidden
--     peace/war switch inside the round; random retreats on timeout (see Core/Blitz).
--   classic: Spring/Autumn order phases, retreats and a separate muster phase.
-- Set the Workspace attribute "Mode" to "classic" for the old loop.
-- Orders stay on the server until the round ends, then all are revealed and resolved at once.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Core = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Core")
local Map = require(Core:WaitForChild("Map"))
local Adjudicator = require(Core:WaitForChild("Adjudicator"))
local Phases = require(Core:WaitForChild("Phases"))
local Blitz = require(Core:WaitForChild("Blitz"))
local Pacts = require(Core:WaitForChild("Pacts"))
local Registry = require(ReplicatedStorage.Shared:WaitForChild("Maps"):WaitForChild("Registry"))
local Negotiation = require(script.Parent:WaitForChild("Negotiation"))

local function log(...)
	print("[Pactfall]", ...)
end

local mode = workspace:GetAttribute("Mode") or "blitz"
workspace:SetAttribute("Mode", mode)

local CONFIG = {
	-- blitz timings come from Blitz.defaults (5 min rounds, 20 s retreats, 10 rounds)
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
local SetPeace = Instance.new("RemoteEvent") -- blitz: hidden peace/war switch
SetPeace.Name = "SetPeace"
SetPeace.Parent = remotes
local StateChanged = Instance.new("RemoteEvent")
StateChanged.Name = "StateChanged"
StateChanged.Parent = remotes
local PactEvent = Instance.new("RemoteEvent") -- client -> server: offer / respond / cancel
PactEvent.Name = "Pact"
PactEvent.Parent = remotes
local PactsChanged = Instance.new("RemoteEvent") -- server -> each player: their pacts only
PactsChanged.Name = "PactsChanged"
PactsChanged.Parent = remotes
local GetState = Instance.new("RemoteFunction")
GetState.Name = "GetState"
GetState.Parent = remotes
remotes.Parent = ReplicatedStorage

-- Match state -----------------------------------------------------------------------
local init = Map.initialState(map)
local match = {
	year = 1,
	season = "Spring" :: string, -- Spring/Autumn, or Round/Final round in blitz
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
	-- blitz
	game = nil :: any, -- Blitz.Game
	clock = nil :: any, -- Blitz.Clock for the current round or retreat window
	readyNeeds = nil :: { [string]: boolean }?, -- retreat window: only these factions need to be ready
	builds = {} :: { [string]: any }, -- faction -> hidden builds
	disbands = {} :: { [string]: any }, -- faction -> units picked to disband
	lastReport = nil :: any, -- Blitz.RoundReport of the last round (builds, explain, retreats)
}

local pactBook = Pacts.new()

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

-- Seated, connected, surviving factions: the ones whose ready counts.
local function activeFactions(): { string }
	local alive = if match.game then Blitz.survivors(match.game) else nil
	local out = {}
	for f, uid in match.seats do
		local needed = match.readyNeeds == nil or match.readyNeeds[f]
		if needed and Players:GetPlayerByUserId(uid) and (alive == nil or table.find(alive, f)) then
			table.insert(out, f)
		end
	end
	return out
end

local function publicState()
	local g = match.game
	return {
		mode = mode,
		round = if g then g.round else nil,
		maxRounds = if g then g.config.maxRounds else nil,
		finalRound = if g then Blitz.isFinalRound(g) else nil,
		allowance = if g and match.phase == "orders" then Blitz.allowance(g) else nil,
		lastReport = match.lastReport,
		endReason = if g then g.endReason else nil,
		winners = if g then g.winners else nil,
		buildAnywhere = if g then g.config.buildAnywhere else nil,
		-- retreats: dislodged province -> owning faction (the units are off the board)
		dislodgedBy = (function()
			local out = {}
			for at, d in match.dislodged do
				out[at] = d.unit.faction
			end
			return out
		end)(),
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
	if s.you and match.game then
		s.yourBuilds = match.builds[s.you]
		s.yourDisbands = match.disbands[s.you]
		s.yourPeace = match.game.peace[s.you] == true
		s.yourPacts = Pacts.visibleTo(pactBook, s.you)
		s.buildSites = Blitz.buildSites(match.game, s.you)
	end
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
		-- blitz payload: { orders = {...}?, builds = {...}?, disbands = {...}? }; a plain list is orders
		local orderList = payload
		if mode == "blitz" and (payload.orders ~= nil or payload.builds ~= nil or payload.disbands ~= nil) then
			orderList = payload.orders
			if typeof(payload.builds) == "table" then
				local builds = {}
				for _, b in payload.builds do
					if typeof(b) == "table" and typeof(b.at) == "string" then
						table.insert(builds, { at = b.at, kind = if b.kind == "fleet" then "fleet" else "army" })
					end
				end
				match.builds[f] = Blitz.validBuilds(match.game, f, builds)
			end
			if typeof(payload.disbands) == "table" then
				local picks = {}
				for _, at in payload.disbands do
					if typeof(at) == "string" then
						table.insert(picks, at)
					end
				end
				match.disbands[f] = picks
			end
		end
		if match.clock and match.clock.ready[f] then
			Blitz.ordersChanged(match.clock, f, workspace:GetServerTimeNow(), activeFactions())
			match.deadline = match.clock.endsAt
			broadcast()
		end
		if typeof(orderList) ~= "table" then
			return true
		end
		local clean = {}
		for _, o in orderList do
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
		if match.clock then
			Blitz.setReady(match.clock, f, isReady == true, workspace:GetServerTimeNow(), activeFactions())
			match.ready = match.clock.ready
			match.deadline = match.clock.endsAt
		end
		log(f, "ready =", match.ready[f])
		broadcast()
	end
end)

SetPeace.OnServerEvent:Connect(function(player: Player, peace: any)
	local f = factionOf(player)
	if f and match.game and not match.game.over then
		Blitz.setPeace(match.game, f, peace == true)
		-- private: nobody else learns the switch, so no broadcast
	end
end)

-- Pacts ------------------------------------------------------------------------------
-- Private between the two powers: each player only ever receives their own pacts.
local function sendPacts(f: string)
	local uid = match.seats[f]
	local player = uid and Players:GetPlayerByUserId(uid)
	if player then
		PactsChanged:FireClient(player, Pacts.visibleTo(pactBook, f))
	end
end

local function sendAllPacts()
	for f in match.seats do
		sendPacts(f)
	end
end

PactEvent.OnServerEvent:Connect(function(player: Player, action: any, a: any, b: any)
	local f = factionOf(player)
	local g = match.game
	if f == nil or g == nil or g.over or match.phase ~= "orders" then
		return
	end
	local ok, err = false, nil :: string?
	if action == "offer" and type(a) == "string" and type(b) == "string" and map.factions[a] then
		local p
		p, err = Pacts.offer(pactBook, f, a, b, g.round)
		ok = p ~= nil
		if ok then
			sendPacts(a)
		end
	elseif action == "respond" and type(a) == "number" then
		local p = Pacts.find(pactBook, a)
		ok, err = Pacts.respond(pactBook, a, f, b == true, g.round)
		if ok and p then
			sendPacts(p.from)
		end
	elseif action == "cancel" and type(a) == "number" then
		local p = Pacts.find(pactBook, a)
		ok, err = Pacts.cancel(pactBook, a, f)
		if ok and p then
			sendPacts(if p.from == f then p.to else p.from)
		end
	end
	if not ok and err then
		log("pact refused for", f, err)
	end
	sendPacts(f)
end)

-- Seating ---------------------------------------------------------------------------
local function seat(player: Player)
	local existing = factionOf(player)
	if existing then -- rejoining: restore their seat and channels
		local def = map.factions[existing]
		if def then
			player:SetAttribute("FactionColor", Color3.fromRGB(def.color.r, def.color.g, def.color.b))
		end
		player:SetAttribute("Faction", existing)
		task.spawn(Negotiation.onSeated, player, existing, match.seats)
		return
	end
	for _, f in map.def.factions do
		if match.seats[f.id] == nil then
			match.seats[f.id] = player.UserId
			player:SetAttribute("FactionColor", Color3.fromRGB(f.color.r, f.color.g, f.color.b))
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

-- Blitz loop ---------------------------------------------------------------------------
local function blitzWindow(seconds: number, countdown: number)
	match.clock = Blitz.newClock(workspace:GetServerTimeNow(), seconds, countdown)
	match.ready = match.clock.ready
	match.deadline = match.clock.endsAt
	broadcast()
	while not Blitz.clockDone(match.clock, workspace:GetServerTimeNow()) do
		match.deadline = match.clock.endsAt
		task.wait(0.25)
	end
	match.clock = nil
end

local function runBlitz()
	local g = Blitz.newGame(map, { units = match.units, owners = match.owners })
	match.game = g
	while not g.over do
		match.phase = "orders"
		match.season = if Blitz.isFinalRound(g) then "Final round" else "Round"
		match.year = g.round
		match.pending, match.builds, match.disbands = {}, {}, {}
		log("round", g.round, "of", g.config.maxRounds)
		blitzWindow(g.config.roundSeconds, g.config.readyCountdown)

		local subs = {}
		for _, fac in map.def.factions do
			subs[fac.id] = { orders = match.pending[fac.id], builds = match.builds[fac.id], disbands = match.disbands[fac.id] }
		end
		local startUnits, startOwners = table.clone(g.units), table.clone(g.owners)
		local report = Blitz.resolveRound(g, subs)
		local allOrders = {}
		for _, sub in subs do
			for _, o in sub.orders or {} do
				table.insert(allOrders, o)
			end
		end
		local betrayals = Pacts.checkBetrayals(pactBook, startUnits :: any, startOwners, allOrders)
		report.betrayals = betrayals
		for _, b in betrayals do
			log("  betrayal", b.by, "broke a", b.kind, "with", b.against, "at", b.at)
		end
		for _, b in report.builds do
			log("  build", b.faction, b.kind, b.at, if b.auto then "(auto)" else "")
		end
		for _, d in report.disbands do
			log("  disband", d.faction, d.at, if d.auto then "(auto)" else "")
		end
		match.lastResolution = report.resolution
		match.lastReport = report
		match.units = g.units

		if g.stage == "retreats" then
			match.phase = "retreats"
			match.dislodged = report.resolution.dislodged
			match.retreatOptions = Blitz.retreatsNeeded(g)
			match.pending = {}
			local needs: { [string]: boolean } = {}
			for _, d in match.dislodged do
				needs[d.unit.faction] = true
			end
			match.readyNeeds = needs
			blitzWindow(g.config.retreatSeconds, 0)
			match.readyNeeds = nil
		end
		local choices = {}
		for _, r in match.pending do
			if match.phase == "retreats" then
				for at, to in r do
					choices[at] = to
				end
			end
		end
		Pacts.endRound(pactBook, g.round)
		Blitz.finishRound(g, choices)
		match.units, match.owners = g.units, g.owners
		sendAllPacts()
		match.dislodged, match.retreatOptions = {}, {}
	end
	match.winner = table.concat(g.winners or {}, ",")
	log("game over:", g.endReason, "winners", match.winner)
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

	if mode == "blitz" then
		runBlitz()
	else
		while not match.winner do
			match.season = "Spring"
			runOrders()
			match.season = "Autumn"
			runOrders()
			runMuster()
			match.year += 1
		end
	end
	match.phase = "over"
	log("winner:", match.winner)
	broadcast()
end)
