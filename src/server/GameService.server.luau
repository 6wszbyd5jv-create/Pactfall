--!strict
-- Match loop: seats players, fills empty seats with bots and runs game after game.
--   blitz (default): timed rounds, each a year; hidden builds, disbands and a hidden
--     peace/war switch inside the round; random retreats on timeout (see Core/Blitz).
--   classic: Spring/Autumn order phases, retreats and a separate muster phase.
-- Set the Workspace attribute "Mode" to "classic" for the old loop (no bots there).
-- Orders stay on the server until the round ends, then all are revealed and resolved at once.
--
-- Launch (blitz):
--   * Nobody waits for missing players: after a short lobby, bots take every empty seat
--     (Launch/Seats, Launch/BotSeats). A friend who joins mid-game takes over a bot; a
--     player who leaves is covered by a bot and gets their seat back if they return.
--     A player who gives no orders two rounds running goes on autopilot until they order.
--   * Queue: "press" (talking allowed) or "gunboat" (no talking). Public servers play the
--     Workspace attribute "Queue" (default press); servers reserved by matchmaking play the
--     queue in their teleport data and wait for the players it names.
--   * Matchmaking across servers (Launch/Matchmaking) and leaderboards
--     (Launch/Leaderboards) run on live servers only, not in Studio.
--   * After a game the results show for a while, then a new game starts with everyone
--     still here.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Core = Shared:WaitForChild("Core")
local Launch = Shared:WaitForChild("Launch")
local Map = require(Core:WaitForChild("Map"))
local Adjudicator = require(Core:WaitForChild("Adjudicator"))
local Phases = require(Core:WaitForChild("Phases"))
local Blitz = require(Core:WaitForChild("Blitz"))
local Narrate = require(Core:WaitForChild("Narrate"))
local Recap = require(Core:WaitForChild("Recap"))
local Seats = require(Launch:WaitForChild("Seats"))
local BotSeats = require(Launch:WaitForChild("BotSeats"))
local Rating = require(Launch:WaitForChild("Rating"))
local Matchmaker = require(Launch:WaitForChild("Matchmaker"))
local Registry = require(Shared:WaitForChild("Maps"):WaitForChild("Registry"))
local Negotiation = require(script.Parent:WaitForChild("Negotiation"))
local RequestService = require(script.Parent:WaitForChild("RequestService"))
local LaunchServer = script.Parent:WaitForChild("Launch")
local Services = require(LaunchServer:WaitForChild("Services"))
local Role = require(Launch:WaitForChild("Role"))

local function log(...)
	print("[Pactfall]", ...)
end

-- The lobby (Lobby.server) runs instead of a game on lobby servers.
if Role.isLobby() then
	return
end
workspace:SetAttribute("ServerRole", "match")

local isStudio = RunService:IsStudio()
local mode = workspace:GetAttribute("Mode") or "blitz"
workspace:SetAttribute("Mode", mode)

-- A server reserved by matchmaking (not a public server and not a VIP server).
local isReserved = game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0

local CONFIG = {
	-- blitz timings come from Blitz.defaults (5 min rounds, 20 s retreats, 10 rounds)
	orderSeconds = 180,
	retreatSeconds = 45,
	musterSeconds = 45,
	-- public servers: the lobby counts down once someone is here, then bots fill the rest
	lobbySeconds = if isStudio then 3 else 20,
	-- reserved servers: how long to wait for the players matchmaking sent
	arrivalSeconds = 30,
	resultsSeconds = if isStudio then 10 else 30,
	matchmakingTick = 3,
}

local mapName = workspace:GetAttribute("Map") or Registry.defaultFor(mode)
workspace:SetAttribute("Map", mapName)
local map = Map.build(Registry.get(mapName).def)
log("map", mapName, "loaded", if isReserved then "(matchmade server)" else "")

local factionIds = {}
for _, f in map.def.factions do
	table.insert(factionIds, f.id)
end

-- Queue and teleport data ---------------------------------------------------------------
local queue: string = (workspace:GetAttribute("Queue") :: string?) or "press"
local expected: { number }? = nil -- reserved servers: the people matchmaking sent

-- The war room is for talking games. Silent (gunboat) games skip it: no hall, no walking,
-- everything happens on the map (Noah, 2026-12-18).
local warRoomPlace = workspace:GetAttribute("WarRoom") == true
local function applyQueue()
	if warRoomPlace then
		local on = queue ~= "gunboat"
		if workspace:GetAttribute("WarRoom") ~= on then
			workspace:SetAttribute("WarRoom", on)
			Players.CharacterAutoLoads = on
			for _, p in Players:GetPlayers() do
				if on and p.Character == nil then
					task.spawn(function()
						pcall(function()
							p:LoadCharacter()
						end)
					end)
				elseif not on and p.Character then
					p.Character:Destroy()
				end
			end
		end
	end
	workspace:SetAttribute("Queue", queue)
	workspace:SetAttribute("Press", queue ~= "gunboat") -- the war room and HUD read this
	Negotiation.setPress(queue ~= "gunboat")
end

local function readTeleportData(player: Player)
	if not isReserved or expected ~= nil then
		return
	end
	local ok, join = pcall(function()
		return player:GetJoinData()
	end)
	local data: any = if ok and typeof(join) == "table" then (join :: any).TeleportData else nil
	if typeof(data) == "table" then
		if data.queue == "gunboat" or data.queue == "press" then
			queue = data.queue
		end
		if typeof(data.expected) == "table" then
			local list = {}
			for _, uid in data.expected do
				if typeof(uid) == "number" then
					table.insert(list, uid)
				end
			end
			expected = list
		end
		applyQueue()
	end
end


-- Remotes -------------------------------------------------------------------------
local remotes = Instance.new("Folder")
remotes.Name = "Remotes"
local function remote(className: string, name: string): any
	local r = Instance.new(className)
	r.Name = name
	r.Parent = remotes
	return r
end
local SubmitOrders = remote("RemoteFunction", "SubmitOrders")
local SetReady = remote("RemoteEvent", "SetReady")
local SetPeace = remote("RemoteEvent", "SetPeace") -- blitz: hidden peace/war switch
local StateChanged = remote("RemoteEvent", "StateChanged")
local GetState = remote("RemoteFunction", "GetState")
local JoinQueue = remote("RemoteFunction", "JoinQueue") -- (queue?) -> { ok, queue?, eta?, error? }
local LeaveQueue = remote("RemoteFunction", "LeaveQueue") -- () -> true
local GetLeaderboard = remote("RemoteFunction", "GetLeaderboard") -- (board, count?) -> rows
local GetProfile = remote("RemoteFunction", "GetProfile") -- () -> { games, wins, rating }
local ReturnToLobby = remote("RemoteEvent", "ReturnToLobby") -- () sends the player to a lobby
remotes.Parent = ReplicatedStorage

-- Services (live servers only) ------------------------------------------------------------
local services = Services.get()
local leaderboards: any = services.leaderboards
local matchmaking: any = services.matchmaking
local analytics: any = services.analytics

-- Match state -----------------------------------------------------------------------
local table_ = Seats.new(factionIds)

local match = {
	number = 0, -- games played on this server
	year = 1,
	season = "Spring" :: string, -- Spring/Autumn, or Round/Final round in blitz
	phase = "lobby" :: "lobby" | "orders" | "retreats" | "muster" | "over",
	deadline = 0,
	replayUntil = 0,
	replayGrace = 0, -- seconds of replay still owed to the next window
	units = {} :: any,
	owners = {} :: any,
	seats = {} :: { [string]: number }, -- faction -> userId of people present
	ready = {} :: { [string]: boolean },
	pending = {} :: { [string]: any }, -- faction -> submitted orders for the current phase
	submitted = {} :: { [string]: boolean }, -- people who sent anything this round
	lastResolution = nil :: any,
	retreatOptions = {} :: { [string]: { string } },
	dislodged = {} :: any,
	winner = nil :: string?,
	-- blitz
	game = nil :: any, -- Blitz.Game
	bots = nil :: any, -- BotSeats.Controller
	clock = nil :: any, -- Blitz.Clock for the current round or retreat window
	readyNeeds = nil :: { [string]: boolean }?, -- retreat window: only these factions need to be ready
	builds = {} :: { [string]: any }, -- faction -> hidden builds
	disbands = {} :: { [string]: any }, -- faction -> units picked to disband
	lastReport = nil :: any, -- Blitz.RoundReport of the last round (builds, explain, retreats)
	eliminatedRound = {} :: { [string]: number },
	results = nil :: any, -- after a game: places, rating changes, ranked, recap
	recap = nil :: any, -- Core/Recap: a frame per round for the end-of-game timelapse
	players = {} :: { [number]: boolean }, -- people seated in this game at any point (analytics)
}

-- Analytics: one Match funnel session per game on this server.
local function matchSession(): string
	return (if game.JobId ~= "" then game.JobId else "studio") .. "#" .. match.number
end

local function resetMatch()
	local init = Map.initialState(map)
	match.year, match.season, match.phase = 1, "Spring", "lobby"
	match.deadline = 0
	match.units, match.owners = init.units, init.owners
	match.ready, match.pending, match.submitted = {}, {}, {}
	match.lastResolution, match.lastReport = nil, nil
	match.retreatOptions, match.dislodged = {}, {}
	match.winner = nil
	match.game, match.clock, match.readyNeeds = nil, nil, nil
	match.bots = BotSeats.new(map, math.random(1, 2 ^ 30))
	match.builds, match.disbands = {}, {}
	match.eliminatedRound = {}
	match.results = nil
	match.recap = nil
	match.players = {}
end
resetMatch()

local function inGame(): boolean
	return match.phase ~= "lobby" and match.phase ~= "over"
end

local function syncSeats()
	match.seats = Seats.humans(table_)
end

local function factionOf(player: Player): string?
	if player == nil then
		return nil
	end
	local f = Seats.factionOf(table_, player.UserId)
	if f and not table_.seats[f].away then
		return f
	end
	return nil
end

-- Seated, present, surviving people: the ones whose ready counts. Players on autopilot
-- don't hold up the round; they count again as soon as they give an order.
local function activeFactions(): { string }
	local alive = if match.game then Blitz.survivors(match.game) else nil
	local out = {}
	for f, uid in Seats.humans(table_) do
		local needed = match.readyNeeds == nil or match.readyNeeds[f]
		if needed and not table_.seats[f].autopilot and Players:GetPlayerByUserId(uid)
			and (alive == nil or table.find(alive, f)) then
			table.insert(out, f)
		end
	end
	return out
end

local function publicState()
	syncSeats()
	local g = match.game
	return {
		mode = mode,
		queue = queue,
		press = queue ~= "gunboat",
		gameNumber = match.number,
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
		replayUntil = match.replayUntil, -- the clock holds still until the replay has played
		units = match.units,
		owners = match.owners,
		seats = match.seats,
		-- faction -> { userId?, bot, away, autopilot, withdrawn, fighting? }: who is a bot, who
		-- left ("withdrawn from negotiations"), who is on autopilot, and which powers each
		-- withdrawn power's caretaker is fighting back against
		seatInfo = (function()
			local info = Seats.public(table_)
			for f, s in info do
				if s.withdrawn and match.bots and g then
					s.fighting = BotSeats.grudges(match.bots, g, f)
				end
			end
			return info
		end)(),
		ready = match.ready,
		lastResolution = match.lastResolution,
		retreatOptions = match.retreatOptions,
		muster = if match.phase == "muster" then Phases.musterCounts(match.units, match.owners) else nil,
		winner = match.winner,
		results = match.results,
	}
end

local function broadcast()
	-- the round, phase and deadline also go on Workspace for the war room (wall clocks, pacts);
	-- Withdrawn lists the powers whose player left (no envoy in the hall), comma-separated
	local withdrawn = {}
	for _, f in factionIds do
		local s = table_.seats[f]
		if s.away or s.withdrawn then
			table.insert(withdrawn, f)
		end
	end
	workspace:SetAttribute("Withdrawn", table.concat(withdrawn, ","))
	workspace:SetAttribute("Round", if match.game then match.game.round else match.year)
	workspace:SetAttribute("Phase", match.phase)
	workspace:SetAttribute("Deadline", match.deadline)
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
		s.buildSites = Blitz.buildSites(match.game, s.you)
	end
	s.inQueue = matchmaking ~= nil and matchmaking:ticketOf(player.UserId) ~= nil
	return s
end

local function markSubmitted(f: string)
	match.submitted[f] = true
	local wasAuto = table_.seats[f] and table_.seats[f].autopilot
	Seats.active(table_, f)
	if wasAuto then
		log(f, "is back in control")
		broadcast()
	end
end

-- Orders are sanity-checked here; full legality is decided by the adjudicator.
SubmitOrders.OnServerInvoke = function(player: Player, payload: any)
	local f = factionOf(player)
	if not f or typeof(payload) ~= "table" then
		log("orders refused from", player.Name, "(not seated)")
		return false, "not seated"
	end
	if match.phase == "orders" then
		markSubmitted(f)
		analytics:onboarding(player, "First order")
		analytics:funnel(player, "Match", matchSession(), "First order")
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
					faction = if typeof(o.faction) == "string" then o.faction else nil,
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
	if f and inGame() then
		match.ready[f] = isReady == true
		if isReady == true then
			markSubmitted(f) -- "ready with no orders" is a choice to hold, not idling
		end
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

-- Unit requests ---------------------------------------------------------------------------
-- Ordering another power's unit asks its owner (see RequestService and Core/Requests).
local requests = RequestService.new({
	map = map,
	game = function(): any
		return match.game
	end,
	isOrders = function(): boolean
		return match.game ~= nil and match.phase == "orders"
	end,
	factionOf = factionOf,
	playerOf = function(f: string): Player?
		local s = table_.seats[f]
		if s and s.userId and not s.away then
			return Players:GetPlayerByUserId(s.userId)
		end
		return nil
	end,
	isBot = function(f: string): boolean
		return not Seats.caretaker(table_, f)
	end,
	withdrawn = function(f: string): boolean
		local s = table_.seats[f]
		return s ~= nil and (s.away or s.withdrawn) == true
	end,
	relations = function(): any
		return match.bots and match.bots.relations
	end,
	log = log,
})

-- Profiles and leaderboards ------------------------------------------------------------------
local function loadProfile(player: Player)
	if leaderboards == nil then
		return
	end
	local p = leaderboards:load(player.UserId)
	player:SetAttribute("GamesPlayed", p.games) -- 0 = first game: the client shows tips
	player:SetAttribute("Wins", p.wins)
	player:SetAttribute("Rating", p.rating[queue] or Rating.config.start)
end

GetLeaderboard.OnServerInvoke = function(_player: Player, board: any, count: any)
	if leaderboards == nil or typeof(board) ~= "string" then
		return {}
	end
	return leaderboards:top(board, if typeof(count) == "number" then count else nil)
end

GetProfile.OnServerInvoke = function(player: Player): any
	if leaderboards == nil then
		return nil
	end
	local p = leaderboards:load(player.UserId)
	return { games = p.games, wins = p.wins, rating = p.rating, best = p.best }
end

-- Chat ability, for the queue default and the HUD ------------------------------------------
local function checkChat(player: Player)
	local ok, can = pcall(function()
		return game:GetService("TextChatService"):CanUserChatAsync(player.UserId)
	end)
	player:SetAttribute("CanChat", if ok then can == true else true)
end

-- Seating ---------------------------------------------------------------------------
local function dressSeat(player: Player, f: string?)
	if f == nil then
		player:SetAttribute("Faction", "spectator")
		player:SetAttribute("FactionColor", nil)
		return
	end
	local def = map.factions[f]
	if def then
		player:SetAttribute("FactionColor", Color3.fromRGB(def.color.r, def.color.g, def.color.b))
	end
	player:SetAttribute("Faction", f)
	syncSeats()
	task.spawn(Negotiation.onSeated, player, f, match.seats)
end

local function seat(player: Player)
	if mode == "classic" and inGame() and Seats.factionOf(table_, player.UserId) == nil then
		dressSeat(player, nil)
		log(player.Name, "is spectating (classic game in progress)")
		return
	end
	local g = match.game
	local f, how = Seats.join(
		table_,
		player.UserId,
		inGame(),
		if g then g.round else nil,
		if g then Blitz.survivors(g) else nil,
		if g then Blitz.strongholdCounts(g) else nil
	)
	dressSeat(player, f)
	if f then
		log("seated", player.Name, "as", f, "(" .. how .. ")")
		analytics:onboarding(player, "Took a seat")
		analytics:funnel(player, "Match", matchSession(), "Seated")
		match.players[player.UserId] = true
	else
		log(player.Name, "is spectating (no seat free)")
	end
	broadcast()
end

Players.PlayerAdded:Connect(function(player: Player)
	analytics:onboarding(player, "Arrived")
	readTeleportData(player)
	task.spawn(checkChat, player)
	task.spawn(loadProfile, player)
	seat(player)
end)
for _, p in Players:GetPlayers() do
	readTeleportData(p)
	task.spawn(checkChat, p)
	task.spawn(loadProfile, p)
	seat(p)
end
applyQueue()

Players.PlayerRemoving:Connect(function(player: Player)
	if matchmaking then
		local t = matchmaking:ticketOf(player.UserId)
		if t then
			matchmaking:cancel(t)
		end
	end
	local wasPlaying = inGame() and Seats.factionOf(table_, player.UserId) ~= nil
	local f = Seats.leave(table_, player.UserId, inGame(), workspace:GetServerTimeNow())
	if wasPlaying then
		analytics:event(player, "LeftMidGame", if match.game then match.game.round else match.year)
	end
	analytics:forget(player.UserId)
	if f then
		log(player.Name, "left", f, if inGame() then "(withdrawn from negotiations: a caretaker bot keeps the seat until they return)" else "")
		if match.clock then
			match.clock.ready[f] = nil
		end
		broadcast()
	end
	if leaderboards then
		leaderboards:forget(player.UserId)
	end
end)

-- Queues (live servers) -----------------------------------------------------------------------
JoinQueue.OnServerInvoke = function(player: Player, requested: any): any
	if matchmaking == nil then
		return { ok = false, error = "Matchmaking runs on live servers only." }
	end
	local f = factionOf(player)
	if f and inGame() then
		return { ok = false, error = "Finish or leave your current game first." }
	end
	local existing = matchmaking:ticketOf(player.UserId)
	if existing then
		matchmaking:cancel(existing)
	end
	local q = Matchmaker.queueFor(if typeof(requested) == "string" then requested else nil, player:GetAttribute("CanChat") ~= false)
	local rating = nil
	if leaderboards then
		rating = leaderboards:load(player.UserId).rating[q]
	end
	local id = matchmaking:enqueue({ player.UserId }, q, rating, player:GetAttribute("CanChat") ~= false)
	if id == nil then
		return { ok = false, error = "Couldn't join the queue. Try again in a moment." }
	end
	log(player.Name, "queued for", q)
	return { ok = true, queue = q, eta = Matchmaker.defaults.fillAfter }
end

ReturnToLobby.OnServerEvent:Connect(function(player: Player)
	Services.toLobby({ player })
end)

LeaveQueue.OnServerInvoke = function(player: Player)
	if matchmaking then
		local t = matchmaking:ticketOf(player.UserId)
		if t then
			matchmaking:cancel(t)
		end
	end
	return true
end

if matchmaking then
	task.spawn(function()
		while true do
			task.wait(CONFIG.matchmakingTick)
			matchmaking:step()
		end
	end)
end

-- Phase loop (classic) -------------------------------------------------------------------------
local function waitPhase(seconds: number, needs: { [string]: boolean }?)
	log("phase", match.phase, match.season, match.year, "for", seconds, "s")
	match.deadline = workspace:GetServerTimeNow() + seconds
	match.ready = {}
	broadcast()
	while workspace:GetServerTimeNow() < match.deadline do
		local allReady = true
		local anyone = false
		for f, uid in Seats.humans(table_) do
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
local function isHumanSeat(f: string): boolean
	return Seats.isHuman(table_, f)
end

-- A bot standing in for someone who played this power this game keeps their position
-- (Launch/BotSeats caretaker); only never-played seats get full bots.
local function isCaretakerSeat(f: string): boolean
	return Seats.caretaker(table_, f)
end

-- Runs a round or retreat window. Ends at the deadline, after the ready countdown, or at
-- once when nobody who could act is here (bots never make anyone wait).
local function blitzWindow(seconds: number, countdown: number)
	-- the clock starts once the last round's replay has played (only when someone watches)
	local grace = if Seats.humanCount(table_) > 0 then match.replayGrace else 0
	match.replayGrace = 0
	match.replayUntil = workspace:GetServerTimeNow() + grace
	match.clock = Blitz.newClock(workspace:GetServerTimeNow(), seconds + grace, countdown)
	match.ready = match.clock.ready
	match.deadline = match.clock.endsAt
	broadcast()
	while not Blitz.clockDone(match.clock, workspace:GetServerTimeNow()) do
		local now = workspace:GetServerTimeNow()
		local opened = Seats.expire(table_, now)
		if #opened > 0 then
			log("seat open for newcomers:", table.concat(opened, ", "))
			for _, p in Players:GetPlayers() do
				if p:GetAttribute("Faction") == "spectator" then
					seat(p) -- a waiting spectator takes it
				end
			end
			broadcast()
		end
		local active = activeFactions()
		if Seats.humanCount(table_) == 0 then
			break -- only bots left: nobody to wait for
		end
		-- someone leaving can make everyone left ready: recheck
		if #active > 0 then
			Blitz.setReady(match.clock, active[1], match.clock.ready[active[1]] == true, now, active)
		end
		if match.deadline ~= match.clock.endsAt then
			match.deadline = match.clock.endsAt
			workspace:SetAttribute("Deadline", match.deadline)
			broadcast()
		end
		task.wait(0.25)
	end
	match.clock = nil
end

local function trackEliminations(g: any)
	local alive = Blitz.survivors(g)
	for _, f in factionIds do
		if match.eliminatedRound[f] == nil and not table.find(alive, f) then
			match.eliminatedRound[f] = g.round
		end
	end
end

local function runBlitz()
	local g = Blitz.newGame(map, { units = match.units, owners = match.owners })
	match.game = g
	match.recap = Recap.new(map :: any, g.owners, g.units)
	while not g.over do
		match.phase = "orders"
		match.season = if Blitz.isFinalRound(g) then "Final round" else "Round"
		match.year = g.round
		match.pending, match.builds, match.disbands, match.submitted = {}, {}, {}, {}
		log("round", g.round, "of", g.config.maxRounds)
		do
			local people, bots = {}, {}
			for f in Seats.humans(table_) do
				if table.find(Blitz.survivors(g), f) then
					table.insert(people, f)
				end
			end
			for _, f in factionIds do
				if not Seats.caretaker(table_, f) and table.find(Blitz.survivors(g), f) then
					table.insert(bots, f)
				end
			end
			local grace = if Seats.humanCount(table_) > 0 then match.replayGrace else 0
			requests:startRound(g.round, people, bots, grace)
		end
		blitzWindow(g.config.roundSeconds, g.config.readyCountdown)

		-- bots play empty, away and autopilot seats (and a joiner's first part-round)
		local botFactions = {}
		for _, f in factionIds do
			if Seats.botPlays(table_, f, match.submitted[f] == true, g.round) then
				table.insert(botFactions, f)
			end
		end
		local botSubs = BotSeats.submissions(match.bots, g, botFactions, isHumanSeat, isCaretakerSeat, requests:pinsFor())
		local subs = {}
		for _, f in factionIds do
			subs[f] = botSubs[f]
				or { orders = match.pending[f], builds = match.builds[f], disbands = match.disbands[f] }
		end
		local startUnits = table.clone(g.units)
		local report = Blitz.resolveRound(g, subs)
		-- promises: a power whose player wasn't really playing (a bot stood in) keeps none
		local botPlayed = {}
		for _, f in botFactions do
			botPlayed[f] = true
		end
		report.broken = requests:finishRound(subs, startUnits, function(f: string): boolean
			return botPlayed[f] == true and Seats.caretaker(table_, f)
		end)
		for _, b in report.builds do
			log("  build", b.faction, b.kind, b.at, if b.auto then "(auto)" else "")
		end
		for _, d in report.disbands do
			log("  disband", d.faction, d.at, if d.auto then "(auto)" else "")
		end
		match.lastResolution = report.resolution
		match.lastReport = report
		match.replayGrace = Narrate.playbackSeconds(map :: any, report)
		match.units = g.units

		local choices = BotSeats.retreats(match.bots, g, botFactions)
		if g.stage == "retreats" then
			match.phase = "retreats"
			match.dislodged = report.resolution.dislodged
			match.retreatOptions = Blitz.retreatsNeeded(g)
			match.pending = {}
			local needs: { [string]: boolean } = {}
			for at, d in match.dislodged do
				if choices[at] == nil then
					needs[d.unit.faction] = true
				end
			end
			match.readyNeeds = needs
			if next(needs) then
				blitzWindow(g.config.retreatSeconds, 0)
			else
				broadcast()
			end
			match.readyNeeds = nil
			for _, r in match.pending do
				for at, to in r do
					if choices[at] == nil then
						choices[at] = to
					end
				end
			end
		end
		local people = {}
		for f in Seats.humans(table_) do
			table.insert(people, f)
		end
		BotSeats.followPeace(g, botFactions, people)
		local round = g.round
		local finished = Blitz.finishRound(g, choices)
		Recap.addRound(match.recap, map :: any, round, finished, g.owners, g.units)
		for f, uid in Seats.humans(table_) do
			local p = Players:GetPlayerByUserId(uid)
			if p and match.submitted[f] then
				if round == 1 then
					analytics:onboarding(p, "Finished round 1")
					analytics:funnel(p, "Match", matchSession(), "Round 1 done")
				end
				if round >= math.ceil(g.config.maxRounds / 2) then
					analytics:funnel(p, "Match", matchSession(), "Halfway")
				end
			end
		end
		local switched = Seats.recordRound(table_, match.submitted, g.round - (if g.over then 0 else 1))
		for _, f in switched do
			log(f, "is on autopilot")
		end
		local orders = {}
		for f, s in subs do
			orders[f] = s.orders
		end
		BotSeats.afterRound(match.bots, g, orders, isHumanSeat, isCaretakerSeat)
		trackEliminations(g)
		match.units, match.owners = g.units, g.owners
		match.dislodged, match.retreatOptions = {}, {}
	end
	match.winner = table.concat(g.winners or {}, ",")
	log("game over:", g.endReason, "winners", match.winner)
end

-- Results: placings for everyone; ratings, wins and boards for people in ranked games.
local function recordResults()
	local g = match.game
	if g == nil then
		return
	end
	local result = {
		winners = g.winners or {},
		strongholds = Blitz.strongholdCounts(g),
		survivors = Blitz.survivors(g),
		eliminatedRound = match.eliminatedRound,
	}
	local places = Rating.placements(factionIds, result)
	local owners: { [string]: number } = {}
	for _, f in factionIds do
		local uid = table_.seats[f].userId
		if uid then
			owners[f] = uid
		end
	end
	local humans = 0
	for _ in owners do
		humans += 1
	end
	local ranked = Rating.ranked(humans)
	local ratings = {}
	for f, uid in owners do
		ratings[f] = if leaderboards then leaderboards:load(uid).rating[queue] else Rating.config.start
	end
	local changes = if ranked then Rating.changes(factionIds, places, ratings) else {}
	local highlights = Recap.finish(match.recap, map :: any, result.winners)
	for _, line in highlights do
		log("  recap:", line)
	end
	match.results = { places = places, changes = changes, ranked = ranked, queue = queue, recap = Recap.public(match.recap), promises = requests:totals() }
	for f, uid in owners do
		local p = Players:GetPlayerByUserId(uid)
		if p then
			analytics:onboarding(p, "Finished a game")
			analytics:funnel(p, "Match", matchSession(), "Game finished")
			analytics:event(p, "GameFinished", places[f] or 0)
		end
	end
	log("results:", HttpService:JSONEncode(places), if ranked then "(ranked)" else "(unranked)")
	if leaderboards then
		for f, uid in owners do
			task.spawn(function()
				local p = leaderboards:record({
					userId = uid,
					queue = queue,
					won = table.find(result.winners, f) ~= nil,
					ratingChange = changes[f] or 0,
					ranked = ranked,
				})
				local player = Players:GetPlayerByUserId(uid)
				if player then
					player:SetAttribute("GamesPlayed", p.games)
					player:SetAttribute("Wins", p.wins)
					player:SetAttribute("Rating", p.rating[queue])
				end
			end)
		end
	end
end

-- Lobby --------------------------------------------------------------------------------------
local function anyoneHere(): boolean
	return Seats.humanCount(table_) > 0
end

local function waitForLobby()
	match.phase = "lobby"
	match.deadline = 0
	broadcast()
	if isReserved then
		-- wait for the people matchmaking sent, then a short countdown
		local giveUp = workspace:GetServerTimeNow() + CONFIG.arrivalSeconds
		while workspace:GetServerTimeNow() < giveUp do
			local list = expected
			if list then
				local missing = false
				for _, uid in list do
					if Seats.factionOf(table_, uid) == nil then
						missing = true
					end
				end
				if not missing then
					break
				end
			end
			task.wait(0.5)
		end
	end
	while not anyoneHere() do
		task.wait(0.5)
	end
	local seconds = if isReserved then math.min(5, CONFIG.lobbySeconds) else CONFIG.lobbySeconds
	log("starting in", seconds, "s; bots take empty seats")
	match.deadline = workspace:GetServerTimeNow() + seconds
	broadcast()
	while workspace:GetServerTimeNow() < match.deadline do
		if Seats.humanCount(table_) >= #factionIds then
			break -- every seat taken: no need to wait
		end
		if not anyoneHere() then
			match.deadline = 0
			broadcast()
			while not anyoneHere() do
				task.wait(0.5)
			end
			match.deadline = workspace:GetServerTimeNow() + seconds
			broadcast()
		end
		task.wait(0.25)
	end
end

task.spawn(function()
	while true do
		match.number += 1
		waitForLobby()
		local bots = {}
		for _, f in factionIds do
			if table_.seats[f].userId == nil then
				table.insert(bots, f)
			end
		end
		log("game", match.number, "starts;", #bots, "bots:", table.concat(bots, ", "))
		for _, uid in Seats.humans(table_) do
			local p = Players:GetPlayerByUserId(uid)
			local played = p and p:GetAttribute("GamesPlayed")
			if p and type(played) == "number" and played >= 1 then
				analytics:onboarding(p, "Started a second game")
			end
		end

		if mode == "blitz" then
			runBlitz()
			match.phase = "over"
			recordResults()
		else
			while not match.winner do
				match.season = "Spring"
				runOrders()
				match.season = "Autumn"
				runOrders()
				runMuster()
				match.year += 1
			end
			match.phase = "over"
		end
		log("winner:", match.winner)
		-- people watch the final round's replay and the war's timelapse before the results
		local hold = CONFIG.resultsSeconds
		if anyoneHere() then
			hold += match.replayGrace
			if match.results and match.results.recap then
				hold += Recap.playbackSeconds(match.results.recap)
			end
		end
		match.replayGrace = 0
		match.deadline = workspace:GetServerTimeNow() + hold
		broadcast()
		task.wait(hold)
		-- whoever is still here for the next game on this server stayed for another
		local session = matchSession()
		for uid in match.players do
			local p = Players:GetPlayerByUserId(uid)
			if p and Seats.factionOf(table_, uid) then
				analytics:funnel(p, "Match", session, "Stayed for another")
			end
		end

		-- next game: everyone still here plays again with a fresh power
		Seats.reshuffle(table_)
		resetMatch()
		requests:reset()
		for _, p in Players:GetPlayers() do
			dressSeat(p, factionOf(p))
		end
		broadcast()
	end
end)
