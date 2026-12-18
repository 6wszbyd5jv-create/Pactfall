--!strict
-- The lobby: where people land, pick Talk or Silent, and get sent to a game.
--
-- Runs only on lobby servers (Launch/Role: live public servers, or Workspace attribute
-- ServerRole = "lobby" to try it in Studio). Players walk around a wooden hall with avatars
-- on. Walking into the TALK or SILENT booth queues everyone standing in it together
-- (Launch/Booths), so friends who walk in together play together. The Play card on screen
-- (client/LaunchController) queues a player on their own. Matchmaking (Launch/Matchmaking)
-- fills games across every lobby server, adds bots after a short wait and teleports each
-- group to its own game server.
--
-- Remotes (same names as on game servers, so the client needs no special case):
--   GetState / StateChanged   { role = "lobby", phase = "lobby", inQueue, queue, matchFound }
--   JoinQueue(queue?)         queue on your own -> { ok, queue?, eta?, error? }
--   LeaveQueue()              stop searching (steps you out of a booth if you're in one)
--   GetLeaderboard, GetProfile

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Launch = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Launch")
local Role = require(Launch:WaitForChild("Role"))
if not Role.isLobby() then
	return
end

local Booths = require(Launch:WaitForChild("Booths"))
local Matchmaker = require(Launch:WaitForChild("Matchmaker"))
local Rating = require(Launch:WaitForChild("Rating"))
local LaunchServer = script.Parent:WaitForChild("Launch")
local Services = require(LaunchServer:WaitForChild("Services"))
local LobbyBuilder = require(LaunchServer:WaitForChild("LobbyBuilder"))

local function log(...)
	print("[Pactfall lobby]", ...)
end

workspace:SetAttribute("ServerRole", "lobby")
workspace:SetAttribute("WarRoom", false) -- no war room or board here; client scripts check this
workspace:SetAttribute("Phase", "lobby")

local services = Services.get()
local matchmaking: any = services.matchmaking
local leaderboards: any = services.leaderboards
local analytics: any = services.analytics
-- Analytics: one Lobby funnel session per visit (Entered lobby, Stepped in a booth, Match found)
local visits: { [number]: string } = {}
local function lobbyStep(userId: number, step: string)
	local p = Players:GetPlayerByUserId(userId)
	if p and visits[userId] then
		analytics:funnel(p, "Lobby", visits[userId], step)
	end
end

local CONFIG = {
	tick = 0.25,
	matchmakingTick = 2,
	boardRefresh = 60,
	respawnSeconds = 2,
}

-- The hall --------------------------------------------------------------------------------
local oldSpawn = workspace:FindFirstChild("SpawnLocation")
if oldSpawn then
	oldSpawn:Destroy() -- the game place's spawn; the lobby has its own
end
local built = LobbyBuilder.build()
local booths: { [string]: any } = {}
local boothParts: { [string]: any } = {}
for _, bp in built.booths do
	booths[bp.id] = Booths.new(bp.id, bp.queue, Matchmaker.defaults.seats, 10)
	boothParts[bp.id] = bp
end
log("lobby built;", if matchmaking then "matchmaking on" else "matchmaking off (Studio)")

-- Remotes ---------------------------------------------------------------------------------
local remotes = Instance.new("Folder")
remotes.Name = "Remotes"
local function remote(className: string, name: string): any
	local r = Instance.new(className)
	r.Name = name
	r.Parent = remotes
	return r
end
local StateChanged = remote("RemoteEvent", "StateChanged")
local GetState = remote("RemoteFunction", "GetState")
local JoinQueue = remote("RemoteFunction", "JoinQueue")
local LeaveQueue = remote("RemoteFunction", "LeaveQueue")
local GetLeaderboard = remote("RemoteFunction", "GetLeaderboard")
local GetProfile = remote("RemoteFunction", "GetProfile")
remotes.Parent = ReplicatedStorage

-- Who is searching: ticket -> { userIds, booth?, queue }
local tickets: { [string]: { userIds: { number }, booth: string?, queue: string } } = {}
local teleporting: { [number]: boolean } = {}

local function ticketOf(userId: number): (string?, any)
	for id, t in tickets do
		if table.find(t.userIds, userId) then
			return id, t
		end
	end
	return nil, nil
end

local function stateFor(player: Player): any
	local id, t = ticketOf(player.UserId)
	return {
		role = "lobby",
		phase = "lobby",
		deadline = 0,
		inQueue = id ~= nil,
		queue = if t then t.queue else nil,
		booth = if t then t.booth else nil,
		matchFound = teleporting[player.UserId] == true,
	}
end

local function tell(userIds: { number })
	for _, uid in userIds do
		local p = Players:GetPlayerByUserId(uid)
		if p then
			StateChanged:FireClient(p, stateFor(p))
		end
	end
end

GetState.OnServerInvoke = function(player: Player)
	return stateFor(player)
end

local function enqueue(userIds: { number }, queue: string, booth: string?): string?
	if matchmaking == nil then
		return nil
	end
	-- the party's rating: its average, so friends of mixed skill still match sensibly
	local sum, n, canChat = 0, 0, true
	for _, uid in userIds do
		if leaderboards then
			sum += leaderboards:load(uid).rating[queue] or Rating.config.start
			n += 1
		end
		local p = Players:GetPlayerByUserId(uid)
		if p and p:GetAttribute("CanChat") == false then
			canChat = false
		end
	end
	local rating = if n > 0 then sum / n else nil
	local id = matchmaking:enqueue(userIds, queue, rating, canChat)
	if id then
		tickets[id] = { userIds = table.clone(userIds), booth = booth, queue = queue }
		log("queued", #userIds, "for", queue, if booth then "from the " .. booth .. " booth" else "")
	end
	tell(userIds)
	return id
end

local function cancel(id: string)
	local t = tickets[id]
	tickets[id] = nil
	if matchmaking then
		matchmaking:cancel(id)
	end
	if t then
		tell(t.userIds)
	end
end

JoinQueue.OnServerInvoke = function(player: Player, requested: any): any
	if matchmaking == nil then
		return { ok = false, error = "Matchmaking works on live servers. In Studio, play a game directly." }
	end
	local existing = ticketOf(player.UserId)
	if existing then
		local t = tickets[existing]
		if t.booth then
			return { ok = false, error = "You're already searching with your booth." }
		end
		cancel(existing)
	end
	local q = Matchmaker.queueFor(if typeof(requested) == "string" then requested else nil, player:GetAttribute("CanChat") ~= false)
	local id = enqueue({ player.UserId }, q, nil)
	if id == nil then
		return { ok = false, error = "Couldn't join the queue. Try again in a moment." }
	end
	return { ok = true, queue = q, eta = Matchmaker.defaults.fillAfter }
end

-- Steps a player out of the booth they stand in, back to the middle of the hall.
local function stepOut(player: Player)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		root.CFrame = CFrame.new(built.spawn.Position + Vector3.new(math.random(-4, 4), 3, math.random(-2, 2)))
	end
end

LeaveQueue.OnServerInvoke = function(player: Player): any
	local id, t = ticketOf(player.UserId)
	if id and t and t.booth then
		stepOut(player) -- the booth sees them leave and re-forms the search without them
	elseif id then
		cancel(id)
	end
	return true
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

-- Players and avatars -----------------------------------------------------------------------
local function checkChat(player: Player)
	local ok, can = pcall(function()
		return game:GetService("TextChatService"):CanUserChatAsync(player.UserId)
	end)
	player:SetAttribute("CanChat", if ok then can == true else true)
end

local function spawnAvatar(player: Player)
	local ok, err = pcall(function()
		(player :: any):LoadCharacter()
	end)
	if not ok then
		warn("[Pactfall lobby] couldn't spawn", player.Name, err)
	end
end

local function onPlayer(player: Player)
	visits[player.UserId] = (if game.JobId ~= "" then game.JobId else "studio") .. "#" .. player.UserId .. "#" .. math.floor(os.clock() * 1000)
	analytics:onboarding(player, "Arrived")
	lobbyStep(player.UserId, "Entered lobby")
	task.spawn(checkChat, player)
	if leaderboards then
		task.spawn(function()
			local p = leaderboards:load(player.UserId)
			player:SetAttribute("GamesPlayed", p.games)
			player:SetAttribute("Wins", p.wins)
		end)
	end
	player.CharacterAdded:Connect(function(character: Model)
		local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
		if humanoid then
			humanoid.Died:Connect(function()
				task.wait(CONFIG.respawnSeconds)
				if player.Parent then
					spawnAvatar(player)
				end
			end)
		end
	end)
	spawnAvatar(player)
end
Players.PlayerAdded:Connect(onPlayer)
for _, p in Players:GetPlayers() do
	task.spawn(onPlayer, p)
end

Players.PlayerRemoving:Connect(function(player: Player)
	teleporting[player.UserId] = nil
	visits[player.UserId] = nil
	analytics:forget(player.UserId)
	local id, t = ticketOf(player.UserId)
	if id and t and not t.booth then
		cancel(id) -- booth tickets re-form on the next tick, when the booth sees them gone
	end
end)

-- Booth loop ----------------------------------------------------------------------------------
local function insideBooth(bp: any): { number }
	local out = {}
	for _, p in Players:GetPlayers() do
		if not teleporting[p.UserId] then
			local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if root and LobbyBuilder.inside(bp, root.Position) then
				table.insert(out, p.UserId)
			end
		end
	end
	return out
end

local function showBooth(b: any, bp: any, now: number)
	local st = Booths.status(b, now)
	bp.countLabel.Text = string.format("%d / %d", st.count, st.capacity)
	if st.searching then
		bp.statusLabel.Text = if matchmaking then "Finding players... bots fill empty seats" else "Matchmaking works on live servers"
	elseif st.secondsLeft then
		bp.statusLabel.Text = string.format("Starting in %d. Friends, hop in!", st.secondsLeft)
	else
		bp.statusLabel.Text = "Walk in to play"
	end
end

local function boothTick()
	local now = workspace:GetServerTimeNow()
	for id, b in booths do
		local bp = boothParts[id]
		local inside = insideBooth(bp)
		for _, uid in inside do
			lobbyStep(uid, "Stepped in a booth")
		end
		for _, ev in Booths.update(b, inside, now) do
			local e: any = ev
			if e.kind == "cancel" then
				cancel(e.ticket)
			elseif e.kind == "send" then
				-- a player already searching on their own joins the booth's group instead
				for _, uid in e.userIds do
					local solo, t = ticketOf(uid)
					if solo and t and not t.booth then
						cancel(solo)
					end
				end
				local ticket = enqueue(e.userIds, e.queue, id)
				Booths.ticketed(b, e.userIds, ticket)
			end
		end
		showBooth(b, bp, now)
	end
end

local function matchmakingTick()
	if matchmaking == nil then
		return
	end
	if next(matchmaking.mine) then
		matchmaking:form() -- servers with players searching take turns forming matches
	end
	for id, a in matchmaking:poll() do
		local t = tickets[id]
		tickets[id] = nil
		if t then
			if a.accessCode then
				log("match found for", #t.userIds, "players")
				for _, uid in t.userIds do
					teleporting[uid] = true
					lobbyStep(uid, "Match found")
				end
				if t.booth then
					Booths.matched(booths[t.booth], id)
				end
				-- if a teleport fails, let them try again after a while
				task.delay(30, function()
					for _, uid in t.userIds do
						teleporting[uid] = nil
					end
					tell(t.userIds)
				end)
			end
			tell(t.userIds)
		end
	end
end

-- Leaderboard wall ---------------------------------------------------------------------------
local function refreshBoard()
	if leaderboards == nil then
		built.boardTitle.Text = "🏅 TOP COMMANDERS"
		built.boardRows[1].Text = "Leaderboards appear on live servers."
		return
	end
	local rows = leaderboards:top("WeeklyWins", 10)
	built.boardTitle.Text = "🏅 TOP COMMANDERS THIS WEEK"
	for i, label in built.boardRows do
		local r = rows[i]
		label.Text = if r then string.format("%d.  %s  —  %d win%s", r.rank, r.name, r.score, if r.score == 1 then "" else "s") else ""
	end
	if #rows == 0 then
		built.boardRows[1].Text = "No wins yet this week. Be the first!"
	end
end

task.spawn(function()
	local lastMatch, lastBoard = -math.huge, -math.huge
	while true do
		local ok, err = pcall(boothTick)
		if not ok then
			warn("[Pactfall lobby] booth tick failed:", err)
		end
		local now = workspace:GetServerTimeNow()
		if now - lastMatch >= CONFIG.matchmakingTick then
			lastMatch = now
			local ok2, err2 = pcall(matchmakingTick)
			if not ok2 then
				warn("[Pactfall lobby] matchmaking tick failed:", err2)
			end
		end
		if now - lastBoard >= CONFIG.boardRefresh then
			lastBoard = now
			task.spawn(refreshBoard)
		end
		task.wait(CONFIG.tick)
	end
end)
