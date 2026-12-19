-- Headless server scenarios on the virtual clock. Run:
--   python3 tests/sim/bundle.py && luau /tmp/pactfall_sim.luau -a <scenario>
-- scenarios: public (default), gunboat, queue, reserved. Add "verbose" to see server logs.
local args = { ... }
local scenario = args[1] or "public"
Sim.quiet = not table.find(args, "verbose")
-- the mock is a live public server, which is a lobby; game scenarios play a match there
if scenario ~= "lobby" and scenario ~= "reserved" then
	Sim.workspace:SetAttribute("ServerRole", "match")
end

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
	-- the recap: a frame for the start and each round, a few headline lines
	local recap = s.results and s.results.recap
	check(recap ~= nil and #recap.frames == s.round + 1, "recap has a frame per round plus the start")
	check(recap ~= nil and #recap.highlights >= 1 and #recap.highlights <= 5, "recap has 1-5 highlights")
	for _, line in (recap and recap.highlights) or {} do
		check(not string.find(line, "%u%u%u"), "no three-letter ids in the recap: " .. line)
	end
	-- the results stay up for the final replay and the timelapse
	check(s.deadline - Sim.now > 30, "results held past the plain 30 s")
	-- funnel steps from Ana's game
	local function logged(uid, kind, name)
		for _, e in Sim.analytics do
			if e.userId == uid and e.kind == kind and e.name == name then
				return true
			end
		end
		return false
	end
	for _, step in { "Arrived", "Took a seat", "First order", "Finished round 1", "Finished a game" } do
		check(logged(ana.UserId, "onboarding", step), "onboarding step " .. step)
	end
	for _, step in { "Seated", "First order", "Round 1 done", "Halfway", "Game finished" } do
		check(logged(ana.UserId, "funnel", step), "match funnel step " .. step)
	end
	check(logged(ana.UserId, "event", "GameFinished"), "GameFinished event")
	check(logged(ana.UserId, "event", "LeftMidGame"), "Ana's mid-game leave was logged")
	Sim.advance(1)
	check(ana:GetAttribute("GamesPlayed") == 1, "Ana's profile counts the game")
	check(typeof(ana:GetAttribute("Rating")) == "number", "rating attribute set")
	local board = Sim.remote("GetLeaderboard").OnServerInvoke(ana, "Rating_press", 10)
	check(#board == 3, "3 people on the rating board, got " .. #board)
	local profile = Sim.remote("GetProfile").OnServerInvoke(cat)
	check(profile and profile.games == 1, "Cat's profile")

	-- next game: everyone stays, fresh powers, bots again
	Sim.advance(math.max(0, Sim.state().deadline - Sim.now) + 1)
	s = Sim.state()
	check(logged(ana.UserId, "funnel", "Stayed for another"), "match funnel: stayed for another")
	check(s.phase == "lobby", "back to the lobby after results, got " .. tostring(s.phase))
	h, b = countSeats()
	check(h == 3, "all three still seated for the next game")
	Sim.advance(21)
	check(Sim.state().phase == "orders" and Sim.state().round == 1, "second game starts")
	check(Sim.state().gameNumber == 2, "game number 2")
elseif scenario == "requests" then
	-- unit requests: a person asks bots for things, bots answer; bots ask the person
	Sim.runScript("GameService")
	local ana = Sim.join("Ana")
	Sim.advance(25)
	local s = Sim.state()
	check(s.phase == "orders", "game running")
	local me = ana:GetAttribute("Faction")
	local GetRequests = Sim.remote("GetRequests")
	local SendRequest = Sim.remote("SendRequest")
	local AnswerRequest = Sim.remote("AnswerRequest")
	-- ask up to three bot units to hold
	local sent = 0
	for at, u in s.units do
		if u.faction ~= me and sent < 3 then
			local ok = SendRequest.OnServerInvoke(ana, at, { type = "hold" })
			check(ok == true, "request sent for " .. at)
			sent += 1
			Sim.advance(2)
		end
	end
	local own
	for at, u in s.units do
		if u.faction == me then
			own = at
		end
	end
	check(SendRequest.OnServerInvoke(ana, own, { type = "hold" }) == false, "can't ask your own unit")
	Sim.advance(5)
	local v = GetRequests.OnServerInvoke(ana)
	local answered = 0
	for _, r in v.requests do
		if r.from == me and r.status ~= "pending" then
			answered += 1
		end
	end
	check(answered == sent, "every bot answered, got " .. answered .. " of " .. sent)
	-- bots may ask Ana for help within the round; say yes to anything
	local asked = 0
	for _ = 1, 30 do
		Sim.advance(1)
		for _, r in GetRequests.OnServerInvoke(ana).requests do
			if r.to == me and r.status == "pending" then
				asked += 1
				check(AnswerRequest.OnServerInvoke(ana, r.id, true) == true, "answered a bot")
			end
		end
	end
	check(asked <= 1, "at most one bot request per round, got " .. asked)
	nextRound({ ana })
	local after = GetRequests.OnServerInvoke(ana)
	local judged = 0
	for _, r in after.results or {} do
		check(r.outcome == "kept" or r.outcome == "broken", "promise judged")
		judged += 1
	end
	print("  bots asked " .. asked .. ", promises judged " .. judged)
	for _ = 1, 3 do
		nextRound({ ana })
	end
	check(Sim.state().phase ~= nil, "game keeps running")

elseif scenario == "gunboat" then
	Sim.workspace:SetAttribute("Queue", "gunboat")
	Sim.workspace:SetAttribute("WarRoom", true) -- the place has a war room...
	Sim.runScript("GameService")
	local ana = Sim.join("Ana")
	Sim.advance(22)
	check(Sim.workspace:GetAttribute("Press") == false, "gunboat sets Press=false")
	check(Sim.workspace:GetAttribute("WarRoom") == false, "...but silent games play on the map, not in the war room")
	check(Sim.services.Players.CharacterAutoLoads == false, "no walking avatars in silent games")
	check(Sim.state().press == false, "state says no press")
	local channels = Sim.services.TextChatService:FindFirstChild("PactfallChannels")
	check(channels == nil or #channels:GetChildren() == 0, "no talk channels in gunboat")
	-- requests work in silent games too: ask a bot unit to hold
	for at, u in Sim.state().units do
		if u.faction ~= ana:GetAttribute("Faction") then
			check(Sim.remote("SendRequest").OnServerInvoke(ana, at, { type = "hold" }) == true, "requests work in silent games")
			break
		end
	end
	-- a solo player finishes a whole game against bots, unranked
	for _ = 1, 12 do
		if Sim.state().phase == "over" then
			break
		end
		nextRound({ ana })
	end
	check(Sim.state().phase == "over", "solo gunboat game ends")
	check(Sim.state().results.ranked == false, "solo vs bots is unranked")
	check(Sim.state().results.promises ~= nil, "results carry the promise totals")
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
elseif scenario == "lobby" then
	Sim.runScript("GameService")
	Sim.runScript("Lobby")
	Sim.advance(0.1)
	check(Sim.workspace:GetAttribute("ServerRole") == "lobby", "live public server is a lobby")
	check(Sim.workspace:FindFirstChild("PactfallLobby") ~= nil, "lobby hall built")
	local hall = Sim.workspace.PactfallLobby
	local displays = hall:FindFirstChild("Displays")
	check(displays ~= nil and #displays:GetChildren() == 5, "a museum display for each of the five powers")
	local plaqueText = {}
	for _, d in displays and displays:GetDescendants() or {} do
		if d.ClassName == "TextLabel" then
			table.insert(plaqueText, d.Text)
		end
	end
	local joined = table.concat(plaqueText, " | ")
	check(string.find(joined, "Norhaven", 1, true) ~= nil and string.find(joined, "Starts with 3 fleets", 1, true) ~= nil, "plaques tell each power's story and start")
	local painting = hall:FindFirstChild("Painting")
	local names, provinceNames = 0, 0
	for _, d in painting and painting:GetDescendants() or {} do
		if d.ClassName == "TextLabel" then
			if d.Text == "V O L S K A Y A" or d.Text == "M E R I D I A" then
				names += 1
			elseif d.Text == "Mardale" or d.Text == "Eskdale" then
				provinceNames += 1
			end
		end
	end
	check(names == 2 and provinceNames == 0, "painted map names whole countries, not provinces")
	check(Sim.workspace:GetAttribute("Phase") == "lobby", "phase lobby")
	local names = { "Ana", "Ben", "Cat", "Dee", "Eve", "Fay" }
	local P = {}
	for _, n in names do
		P[n] = Sim.join(n)
	end
	Sim.advance(1)
	check(P.Ana.Character ~= nil, "avatars spawn in the lobby")
	local s0 = Sim.remote("GetState").OnServerInvoke(P.Ana)
	check(s0.role == "lobby" and s0.phase == "lobby" and s0.inQueue == false, "lobby state")
	local talk = Sim.workspace.PactfallLobby.Talk
	-- friends walk into the Talk booth, two others into Silent
	Sim.moveTo(P.Ana, -31, -61) -- the TALK door, north-west
	Sim.moveTo(P.Ben, -29, -59)
	Sim.moveTo(P.Eve, 31, -61) -- the SILENT door, north-east
	Sim.moveTo(P.Fay, 32, -62)
	Sim.advance(4)
	check(talk.Status.SurfaceGui:GetChildren()[1].Text == "2 / 5", "sign shows the count")
	check(string.find(talk.Status.SurfaceGui:GetChildren()[2].Text, "Starting in") ~= nil, "sign shows the countdown")
	Sim.moveTo(P.Cat, -33, -60) -- a third friend hops in during the countdown
	Sim.advance(8)
	local sa = Sim.clientState(P.Ana)
	check(sa and sa.inQueue == true and sa.booth == "Talk" and sa.queue == "press", "booth group searching for a talk game")
	local se = Sim.clientState(P.Eve)
	check(se and se.inQueue == true and se.queue == "gunboat", "silent booth searching")
	-- Fay walks out of the silent booth: the search goes on without her
	Sim.moveTo(P.Fay, 0, 20)
	Sim.advance(1)
	local sf = Sim.clientState(P.Fay)
	check(sf and sf.inQueue == false, "walking out stops your search")
	-- Dee queues alone from the Play card
	local r = Sim.remote("JoinQueue").OnServerInvoke(P.Dee, "gunboat")
	check(r.ok and r.queue == "gunboat", "Play card queues on your own")
	Sim.advance(30)
	local byUser = {}
	for _, t in Sim.teleports do
		for _, pl in t.players do
			byUser[pl.Name] = t
		end
	end
	check(byUser.Ana and byUser.Ben and byUser.Cat, "the booth's friends are sent")
	check(byUser.Ana and byUser.Ana == byUser.Ben and byUser.Ben == byUser.Cat, "friends go to the same game together")
	check(byUser.Ana and byUser.Ana.data.queue == "press" and byUser.Ana.data.bots == 2, "talk game with 2 bots")
	check(byUser.Eve and byUser.Dee and byUser.Eve.code == byUser.Dee.code, "silent players matched across booth and Play card")
	check(byUser.Eve and byUser.Eve.data.queue == "gunboat" and byUser.Eve.data.bots == 3, "silent game with 3 bots")
	check(byUser.Fay == nil, "the one who walked out stays in the lobby")
	local function lobbySteps(pl)
		local got = {}
		for _, e in Sim.analytics do
			if e.userId == pl.UserId and e.funnel == "Lobby" then
				got[e.name] = true
			end
		end
		return got
	end
	local anaSteps, faySteps, deeSteps = lobbySteps(P.Ana), lobbySteps(P.Fay), lobbySteps(P.Dee)
	check(anaSteps["Entered lobby"] and anaSteps["Stepped in a booth"] and anaSteps["Match found"], "lobby funnel: Ana went all the way")
	check(faySteps["Stepped in a booth"] and not faySteps["Match found"], "lobby funnel: Fay stepped in, then out")
	check(deeSteps["Match found"] and not deeSteps["Stepped in a booth"], "lobby funnel: Dee queued from the Play card")
	check(byUser.Ana and byUser.Ana.code ~= byUser.Eve.code, "talk and silent games are separate")
	local sa2 = Sim.clientState(P.Ana)
	check(sa2 and sa2.matchFound == true, "client told the game was found")
	Sim.advance(1)
	check(string.find(talk.Status.SurfaceGui:GetChildren()[1].Text, "0 / 5") ~= nil, "booth empties for the next group")
	local board = Sim.workspace.PactfallLobby.Leaderboard.SurfaceGui
	check(board ~= nil, "leaderboard wall")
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
