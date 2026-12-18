-- Headless server scenarios on the virtual clock. Run:
--   python3 tests/sim/bundle.py && luau /tmp/pactfall_sim.luau -a <scenario>
-- scenarios: public (default), gunboat, queue, reserved. Add "verbose" to see server logs.
local args = { ... }
local scenario = args[1] or "public"
Sim.quiet = not table.find(args, "verbose")

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed += 1
	else
		failed += 1
		print("FAIL  " .. msg)
	end
end

local Map = Sim.module("Core/Map")
local Blitz = Sim.module("Core/Blitz")
local Bot = Sim.module("Core/Bot")
local Registry = Sim.module("Maps/Registry")
local map = Map.build(Registry.get("Fivefold").def)
local rng = Bot.rng(42)

-- A client that plays like a bot through the real remotes, once per round (re-sending
-- orders clears ready, as in the real client).
local sentRound = {}
local function play(p, ready)
	local s = Sim.remote("GetState").OnServerInvoke(p)
	if s.phase ~= "orders" or s.you == nil then
		return false
	end
	local key = s.gameNumber * 100 + s.round
	if sentRound[p] == key then
		return false
	end
	sentRound[p] = key
	local g = Blitz.newGame(map, { units = s.units, owners = s.owners })
	g.round = s.round
	local sub = Bot.submission(g, s.you, rng)
	local ok = Sim.remote("SubmitOrders").OnServerInvoke(p, sub)
	if ready then
		Sim.remote("SetReady").OnServerEvent:Fire(p, true)
	end
	return ok
end

local function seatInfo()
	return Sim.state().seatInfo
end
local function countSeats()
	local humans, bots = 0, 0
	for _, s in seatInfo() do
		if s.bot then
			bots += 1
		else
			humans += 1
		end
	end
	return humans, bots
end

-- Advances until the round number changes (or the game ends), playing for `players`.
local function nextRound(players, limit)
	local start = Sim.state().round
	local waited = 0
	while waited < (limit or 400) do
		for _, p in players do
			play(p, true)
		end
		Sim.advance(1)
		waited += 1
		local s = Sim.state()
		if s.round ~= start or s.phase == "over" then
			return waited
		end
	end
	return waited
end

if scenario == "public" then
	Sim.runScript("GameService")
	local ana = Sim.join("Ana")
	local ben = Sim.join("Ben")
	Sim.advance(1)
	check(Sim.state().phase == "lobby", "lobby first")
	check(ana:GetAttribute("Faction") ~= "spectator" and ana:GetAttribute("Faction") ~= nil, "Ana seated in the lobby")
	check(ana:GetAttribute("CanChat") == true, "chat ability checked")
	check(ana:GetAttribute("GamesPlayed") == 0, "first game flagged for tips")
	Sim.advance(21)
	local s = Sim.state()
	check(s.phase == "orders" and s.round == 1, "game starts after the 20 s lobby")
	local h, b = countSeats()
	check(h == 2 and b == 3, "2 people and 3 bots, got " .. h .. "/" .. b)
	check(s.press == true, "public servers default to press")

	-- round 1: Ana plays and is ready, Ben idles: the round runs its full time
	local took = nextRound({ ana })
	check(took > 250, "an idle (not yet autopilot) player holds the round open, took " .. took)
	local benFaction = ben:GetAttribute("Faction")
	-- round 2: Ben idles again -> autopilot after this round
	nextRound({ ana })
	check(seatInfo()[benFaction].autopilot == true, "Ben goes on autopilot after two silent rounds")
	-- round 3: with Ben on autopilot, Ana's ready ends the round in seconds
	-- (time the orders phase only: a retreat phase afterwards has its own timer)
	local orderStart = Sim.state().round
	took = 0
	while took < 400 do
		play(ana, true)
		Sim.advance(1)
		took += 1
		local st = Sim.state()
		if st.round ~= orderStart or st.phase ~= "orders" then
			break
		end
	end
	check(took < 30, "autopilot players don't hold up the round, took " .. took)
	nextRound({ ana })

	-- Cat joins mid-game and takes over the strongest living bot
	local before = seatInfo()
	local cat = Sim.join("Cat")
	Sim.advance(1)
	local catFaction = cat:GetAttribute("Faction")
	check(catFaction ~= nil and catFaction ~= "spectator", "Cat takes a seat mid-game")
	check(before[catFaction] and before[catFaction].bot, "Cat's seat was a bot's")
	h, b = countSeats()
	check(h == 3 and b == 2, "3 people and 2 bots after Cat joins")

	-- Ben gives an order: back in control
	play(ben, false)
	check(seatInfo()[benFaction].autopilot == false, "an order takes Ben off autopilot")

	-- Ana leaves; a bot covers; she rejoins and gets her seat back
	local anaFaction = ana:GetAttribute("Faction")
	nextRound({ ana, ben, cat })
	Sim.leave(ana)
	Sim.advance(1)
	check(seatInfo()[anaFaction].away == true, "Ana's seat is held while she's away")
	check(seatInfo()[anaFaction].withdrawn == true, "Ana's power has withdrawn from negotiations")
	check(string.find(Sim.workspace:GetAttribute("Withdrawn") or "", anaFaction, 1, true) ~= nil, "the hall knows Ana's power has no envoy")
	Sim.advance(60) -- back within the 2-minute grace
	Sim.rejoin(ana)
	Sim.advance(1)
	check(ana:GetAttribute("Faction") == anaFaction, "Ana gets her own seat back")
	check(seatInfo()[anaFaction].away == false, "and is present again")
	check(seatInfo()[anaFaction].withdrawn == false, "and back at the table")
	check(Sim.workspace:GetAttribute("Withdrawn") == "", "nobody is withdrawn")

	-- play out the game
	for _ = 1, 12 do
		if Sim.state().phase == "over" then
			break
		end
		nextRound({ ana, ben, cat })
	end
	s = Sim.state()
	check(s.phase == "over", "game ends, phase " .. tostring(s.phase))
	check(s.results ~= nil and s.results.ranked == true, "3 people: ranked")
	local places = s.results and s.results.places or {}
	local firsts = 0
	for _, pl in places do
		if pl == 1 then
			firsts += 1
		end
	end
	check(firsts >= 1, "someone placed first")
	Sim.advance(1)
	check(ana:GetAttribute("GamesPlayed") == 1, "Ana's profile counts the game")
	check(typeof(ana:GetAttribute("Rating")) == "number", "rating attribute set")
	local board = Sim.remote("GetLeaderboard").OnServerInvoke(ana, "Rating_press", 10)
	check(#board == 3, "3 people on the rating board, got " .. #board)
	local profile = Sim.remote("GetProfile").OnServerInvoke(cat)
	check(profile and profile.games == 1, "Cat's profile")

	-- next game: everyone stays, fresh powers, bots again
	Sim.advance(31)
	s = Sim.state()
	check(s.phase == "lobby", "back to the lobby after results, got " .. tostring(s.phase))
	h, b = countSeats()
	check(h == 3, "all three still seated for the next game")
	Sim.advance(21)
	check(Sim.state().phase == "orders" and Sim.state().round == 1, "second game starts")
	check(Sim.state().gameNumber == 2, "game number 2")
elseif scenario == "gunboat" then
	Sim.workspace:SetAttribute("Queue", "gunboat")
	Sim.runScript("GameService")
	local ana = Sim.join("Ana")
	Sim.advance(22)
	check(Sim.workspace:GetAttribute("Press") == false, "gunboat sets Press=false")
	check(Sim.state().press == false, "state says no press")
	local channels = Sim.services.TextChatService:FindFirstChild("PactfallChannels")
	check(channels == nil or #channels:GetChildren() == 0, "no talk channels in gunboat")
	-- a solo player finishes a whole game against bots, unranked
	for _ = 1, 12 do
		if Sim.state().phase == "over" then
			break
		end
		nextRound({ ana })
	end
	check(Sim.state().phase == "over", "solo gunboat game ends")
	check(Sim.state().results.ranked == false, "solo vs bots is unranked")
	Sim.advance(1)
	check(ana:GetAttribute("GamesPlayed") == 1, "still counts as a game played")
	local board = Sim.remote("GetLeaderboard").OnServerInvoke(ana, "Wins", 10)
	check(#board == 0, "no wins board entry from bot games")
elseif scenario == "queue" then
	Sim.runScript("GameService")
	local ana = Sim.join("Ana")
	local ben = Sim.join("Ben")
	Sim.noChat = { [ben.UserId] = true }
	Sim.advance(1)
	local r = Sim.remote("JoinQueue").OnServerInvoke(ana, "press")
	check(r.ok and r.queue == "press", "Ana queues for press")
	Sim.services.TextChatService.CanUserChatAsync = function()
		return false
	end
	ben:SetAttribute("CanChat", false)
	local r2 = Sim.remote("JoinQueue").OnServerInvoke(ben, nil)
	check(r2.ok and r2.queue == "gunboat", "a player without chat defaults to gunboat")
	check(Sim.remote("GetState").OnServerInvoke(ana).inQueue == true, "state shows in queue")
	Sim.advance(19)
	check(#Sim.teleports == 2, "both teleported to matches once bots fill, got " .. #Sim.teleports)
	local t1 = Sim.teleports[1]
	check(t1 and t1.code ~= nil and t1.data.bots == 4, "each match: 1 person + 4 bots")
	check(Sim.teleports[2] and Sim.teleports[1].code ~= Sim.teleports[2].code, "separate servers per queue")
	-- a seated player in a running game can't queue
	local cat = Sim.join("Cat")
	Sim.advance(25)
	local r3 = Sim.remote("JoinQueue").OnServerInvoke(cat, "press")
	check(Sim.state().phase == "orders", "game running")
	check(r3.ok == false, "can't queue mid-game while seated")
elseif scenario == "reserved" then
	Sim.game.PrivateServerId = "ps-1"
	Sim.game.PrivateServerOwnerId = 0
	Sim.runScript("GameService")
	local data = { TeleportData = { queue = "gunboat", expected = { 101, 102 }, bots = 3 } }
	local ana = Sim.join("Ana", data)
	Sim.advance(10)
	check(Sim.state().phase == "lobby", "waits for the second matched player")
	check(Sim.workspace:GetAttribute("Queue") == "gunboat", "queue from teleport data")
	local ben = Sim.join("Ben", data)
	Sim.advance(4)
	check(Sim.state().phase == "lobby", "short countdown after everyone arrives")
	Sim.advance(3)
	check(Sim.state().phase == "orders", "starts 5 s after the last arrival")
	local h, b = countSeats()
	check(h == 2 and b == 3, "2 people, 3 bots")
	local _ = ana, ben
end

if #Sim.errors > 0 then
	failed += #Sim.errors
	print(#Sim.errors .. " script error(s)")
end
if failed > 0 or table.find(args, "verbose") then
	for i = math.max(1, #Sim.logs - 40), #Sim.logs do
		print(Sim.logs[i])
	end
end
print(string.format("%s: %d passed, %d failed", scenario, passed, failed))
if failed > 0 then
	error("simulation failed")
end
