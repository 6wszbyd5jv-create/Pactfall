--!nocheck
-- Launch features: seats and bots, matchmaking, ratings and leaderboards.
-- Run with: luau tests/launch.luau   (from the repo root)
local Map = require("../src/shared/Core/Map")
local Blitz = require("../src/shared/Core/Blitz")
local Bot = require("../src/shared/Core/Bot")
local Seats = require("../src/shared/Launch/Seats")
local BotSeats = require("../src/shared/Launch/BotSeats")
local Matchmaker = require("../src/shared/Launch/Matchmaker")
local Rating = require("../src/shared/Launch/Rating")
local Booths = require("../src/shared/Launch/Booths")
local Matchmaking = require("../src/server/Launch/Matchmaking")
local Leaderboards = require("../src/server/Launch/Leaderboards")
local Analytics = require("../src/server/Launch/Analytics")

local passed, failed = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL  " .. name .. "\n      " .. tostring(err))
	end
end
local function eq(a, b, msg)
	if a ~= b then
		error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2)
	end
end
local function ok(v, msg)
	if not v then
		error(msg or "expected true", 2)
	end
end

local FIVE = { "NOR", "AUR", "MER", "ZAH", "VOL" }
local function seq(...)
	local list = { ... }
	local i = 0
	return function(n)
		i += 1
		return ((list[i] or 1) - 1) % n + 1
	end
end

-- Seats -------------------------------------------------------------------------------------

test("lobby: people get random free seats, the rest are bots", function()
	local t = Seats.new(FIVE, seq(3, 1))
	local a = Seats.join(t, 101, false)
	local b = Seats.join(t, 102, false)
	eq(a, "MER")
	eq(b, "NOR")
	eq(Seats.humanCount(t), 2)
	ok(Seats.botPlays(t, "AUR", false, 1), "empty seat is a bot")
	ok(not Seats.botPlays(t, "MER", false, 1), "a person who gave no orders holds")
	ok(Seats.isHuman(t, "MER") and not Seats.isHuman(t, "AUR"))
end)

test("lobby: leaving frees the seat at once", function()
	local t = Seats.new(FIVE, seq(1))
	Seats.join(t, 101, false)
	eq(Seats.leave(t, 101, false, 0), "NOR")
	eq(Seats.factionOf(t, 101), nil)
	eq(Seats.humanCount(t), 0)
end)

test("mid-game joiner takes the strongest living bot", function()
	local t = Seats.new(FIVE, seq(1))
	Seats.join(t, 101, false) -- NOR
	local alive = { "NOR", "AUR", "MER", "ZAH" } -- VOL is out
	local counts = { NOR = 5, AUR = 3, MER = 7, ZAH = 7, VOL = 0 }
	local f, how = Seats.join(t, 202, true, 4, alive, counts)
	eq(f, "MER", "tie on 7 goes to map order")
	eq(how, "takeover")
	ok(Seats.botPlays(t, "MER", false, 4), "bot covers the rest of the round they joined in")
	ok(not Seats.botPlays(t, "MER", false, 5), "from the next round their units hold if they do nothing")
	ok(not Seats.botPlays(t, "MER", true, 4), "their own orders win")
end)

test("no living bot seat: spectate", function()
	local t = Seats.new({ "A", "B" }, seq(1))
	Seats.join(t, 1, false)
	local f, how = Seats.join(t, 2, true, 3, { "A" }, { A = 5 })
	eq(f, nil)
	eq(how, "spectate")
end)

test("leaver is covered by a bot, can rejoin within grace, seat opens after", function()
	local t = Seats.new(FIVE, seq(2), { grace = 60 })
	Seats.join(t, 101, false) -- AUR
	eq(Seats.leave(t, 101, true, 1000), "AUR")
	ok(Seats.botPlays(t, "AUR", true, 3), "bot covers an away seat")
	eq(Seats.humans(t).AUR, nil)
	ok(Seats.isHuman(t, "AUR"), "still owned: no bot pacts")
	eq(#Seats.expire(t, 1030), 0)
	local f, how = Seats.join(t, 101, true, 3, FIVE, {})
	eq(f, "AUR")
	eq(how, "rejoin")
	Seats.leave(t, 101, true, 2000)
	eq(Seats.expire(t, 2060)[1], "AUR")
	eq(Seats.factionOf(t, 101), nil)
	local g = Seats.join(t, 303, true, 5, FIVE, { AUR = 9 })
	eq(g, "AUR", "open seat goes to a newcomer")
end)

test("autopilot after two silent rounds, off on the next order", function()
	local t = Seats.new(FIVE, seq(1))
	Seats.join(t, 101, false) -- NOR
	eq(#Seats.recordRound(t, {}, 1), 0)
	ok(not Seats.botPlays(t, "NOR", false, 2))
	eq(Seats.recordRound(t, {}, 2)[1], "NOR")
	ok(Seats.botPlays(t, "NOR", false, 3))
	ok(Seats.public(t).NOR.autopilot)
	Seats.active(t, "NOR")
	ok(not Seats.botPlays(t, "NOR", false, 3))
	Seats.recordRound(t, { NOR = true }, 3)
	eq(t.seats.NOR.missed, 0)
end)

test("joining mid-round doesn't count as a silent round", function()
	local t = Seats.new(FIVE, seq(1))
	Seats.join(t, 101, true, 4, FIVE, {})
	Seats.recordRound(t, {}, 4)
	eq(t.seats.NOR.missed, 0)
end)

test("reshuffle keeps people present and drops the away and the bots", function()
	local t = Seats.new(FIVE, seq(1, 1, 1))
	Seats.join(t, 1, false)
	Seats.join(t, 2, false)
	Seats.leave(t, 2, true, 0)
	Seats.reshuffle(t)
	eq(Seats.humanCount(t), 1)
	ok(Seats.factionOf(t, 1) ~= nil)
	eq(Seats.factionOf(t, 2), nil)
end)

-- Bots in a live game -----------------------------------------------------------------------

local fivefold = Map.build(require("../src/shared/Maps/Fivefold"))

local function liveGame(humanSet, seed, humanPlay)
	local init = Map.initialState(fivefold)
	local g = Blitz.newGame(fivefold, init)
	local ctrl = BotSeats.new(fivefold, seed)
	local function isHuman(f)
		return humanSet[f] == true
	end
	local bots = {}
	for _, f in fivefold.def.factions do
		if not humanSet[f.id] then
			table.insert(bots, f.id)
		end
	end
	local pactsWithHumans = 0
	while not g.over do
		local subs = BotSeats.submissions(ctrl, g, bots, isHuman)
		for f in humanSet do
			subs[f] = humanPlay and humanPlay(g, f) or nil
		end
		for f, set in ctrl.relations.allies do
			for o in set do
				if isHuman(f) or isHuman(o) then
					pactsWithHumans += 1
				end
			end
		end
		Blitz.resolveRound(g, subs)
		local choices = BotSeats.retreats(ctrl, g, bots)
		local humans = {}
		for f in humanSet do
			table.insert(humans, f)
		end
		BotSeats.followPeace(g, bots, humans)
		Blitz.finishRound(g, choices)
		local orders = {}
		for f, s in subs do
			orders[f] = s.orders
		end
		BotSeats.afterRound(ctrl, g, orders, isHuman)
	end
	return g, pactsWithHumans
end

test("bots play a full game around two idle people and never pact with them", function()
	local g, pacts = liveGame({ NOR = true, ZAH = true }, 7)
	ok(g.over)
	eq(pacts, 0)
	local counts = Blitz.strongholdCounts(g)
	ok((counts.NOR or 0) <= 4, "an idle power shouldn't grow")
end)

test("bot retreats prefer their own or free strongholds", function()
	local g = Blitz.newGame(fivefold, Map.initialState(fivefold))
	local ctrl = BotSeats.new(fivefold, 1)
	-- fake a pending round with one dislodged unit and two options
	local own, plain
	for id, p in fivefold.provinces do
		if p.stronghold and g.owners[id] == "NOR" and own == nil then
			own = id
		elseif not p.stronghold and p.kind ~= "sea" and plain == nil then
			plain = id
		end
	end
	g.pending = {
		resolution = { dislodged = { X = { unit = { faction = "NOR", kind = "army" } } } },
		retreatOptions = { X = { plain, own } },
	}
	for _ = 1, 5 do
		eq(BotSeats.retreats(ctrl, g, { "NOR" }).X, own)
	end
	eq(BotSeats.retreats(ctrl, g, { "AUR" }).X, nil, "only picks for bot seats")
end)

test("bots follow the people's peace majority", function()
	local g = Blitz.newGame(fivefold, Map.initialState(fivefold))
	local bots = { "AUR", "MER", "VOL" }
	Blitz.setPeace(g, "NOR", true)
	BotSeats.followPeace(g, bots, { "NOR", "ZAH" })
	ok(not g.peace.AUR, "1 of 2 people is not a majority")
	Blitz.setPeace(g, "ZAH", true)
	BotSeats.followPeace(g, bots, { "NOR", "ZAH" })
	ok(g.peace.AUR and g.peace.MER and g.peace.VOL)
	ok(Blitz.peaceMajority(g))
	BotSeats.followPeace(g, bots, {})
	ok(not g.peace.AUR, "no people: bots play on")
end)

test("a bot-only live game matches Bot.playGame's spread of winners", function()
	local wins = {}
	for s = 1, 40 do
		local g = liveGame({}, s * 31)
		for _, w in g.winners do
			wins[w] = (wins[w] or 0) + 1 / #g.winners
		end
	end
	local n = 0
	for _ in wins do
		n += 1
	end
	ok(n >= 4, "at least 4 of 5 powers win some games, got " .. n)
end)

-- Withdrawn powers and caretakers ------------------------------------------------------------

test("a leaver's power withdraws; the caretaker stays until someone sits down", function()
	local t = Seats.new(FIVE, seq(1, 1, 1))
	Seats.join(t, 10, false)
	local f = Seats.factionOf(t, 10)
	ok(not Seats.caretaker(t, "AUR") or f == "AUR", "a never-played seat gets a full bot")
	ok(Seats.caretaker(t, f), "a person's own seat is cared for when the bot plays it")
	eq(Seats.public(t)[f].withdrawn, false)
	Seats.leave(t, 10, true, 0)
	eq(Seats.public(t)[f].withdrawn, true)
	ok(Seats.caretaker(t, f))
	Seats.expire(t, 1000)
	eq(t.seats[f].userId, nil)
	eq(Seats.public(t)[f].withdrawn, true, "still withdrawn after the seat opens")
	ok(Seats.caretaker(t, f), "still a caretaker, not a fresh full bot")
	local g, how = Seats.join(t, 11, true, 4, { f }, {})
	eq(g, f)
	eq(how, "takeover")
	eq(Seats.public(t)[f].withdrawn, false, "a new envoy sits down")
	Seats.leave(t, 11, true, 0)
	Seats.join(t, 11, true, 5)
	eq(Seats.public(t)[f].withdrawn, false, "back at the table")
	Seats.leave(t, 11, true, 0)
	Seats.reshuffle(t)
	eq(t.seats[f].withdrawn, false, "a new game starts clean")
end)

test("a caretaker holds a grudge until the attacker leaves it alone for two rounds", function()
	local g = Blitz.newGame(fivefold, Map.initialState(fivefold))
	local rel = Bot.newRelations(fivefold, Bot.rng(3))
	rel.caretakers = { MER = true }
	local merUnit
	for at, u in g.units do
		if u.faction == "MER" then
			merUnit = at
			break
		end
	end
	local before = { units = g.units, owners = g.owners }
	local hit = { ZAH = { { unit = "x", type = "move", to = merUnit } }, AUR = { { unit = "y", type = "support", target = "z", to = merUnit, faction = "MER" } } }
	Bot.updateRelations(rel, g, Bot.rng(1), hit, before)
	ok(rel.enemies.MER.ZAH, "attacked this round")
	ok(not rel.enemies.MER.AUR, "supporting Meridia's own defence isn't an attack")
	ok(next(rel.allies.MER) == nil, "caretakers take no pacts")
	Bot.updateRelations(rel, g, Bot.rng(2), {}, before)
	ok(rel.enemies.MER.ZAH, "one quiet round: still fighting")
	Bot.updateRelations(rel, g, Bot.rng(3), {}, before)
	ok(not rel.enemies.MER.ZAH, "two quiet rounds: forgiven")
	local sup = { VOL = { { unit = "y", type = "support", target = "z", to = merUnit } } }
	Bot.updateRelations(rel, g, Bot.rng(4), sup, before)
	ok(rel.enemies.MER.VOL, "supporting an attack on it counts")
end)

test("caretakers start no wars: they only move on powers that attacked them", function()
	local unprovoked, orders, attacks = 0, 0, 0
	for s = 1, 25 do
		local g = Blitz.newGame(fivefold, Map.initialState(fivefold))
		local ctrl = BotSeats.new(fivefold, s * 17)
		local all = {}
		for _, f in fivefold.def.factions do
			table.insert(all, f.id)
		end
		local function never()
			return false
		end
		local function caretaker(f)
			return f == "MER" and g.round >= 3
		end
		while not g.over do
			local subs = BotSeats.submissions(ctrl, g, all, never, caretaker)
			if caretaker("MER") then
				ok(next(ctrl.relations.allies.MER) == nil, "no pacts")
				local grudge = Bot.grudges(ctrl.relations, "MER")
				for _, o in subs.MER and subs.MER.orders or {} do
					orders += 1
					local into = if o.type == "move" then o.to elseif o.type == "support" and o.to ~= o.target then o.to else nil
					if into then
						local occ = g.units[into]
						local victim = (occ and occ.faction) or g.owners[into]
						if victim and victim ~= "MER" then
							attacks += 1
							if not grudge[victim] and fivefold.provinces[into].home ~= "MER" then
								unprovoked += 1
							end
						end
					end
				end
			end
			local before = { units = g.units, owners = g.owners }
			Blitz.resolveRound(g, subs)
			Blitz.finishRound(g, BotSeats.retreats(ctrl, g, all))
			local o = {}
			for f, sub in subs do
				o[f] = sub.orders
			end
			BotSeats.afterRound(ctrl, g, o, never, caretaker)
		end
	end
	ok(orders > 100, "caretaker gave orders")
	ok(attacks > 0, "caretaker does fight back sometimes")
	eq(unprovoked, 0, "unprovoked attacks")
end)

-- Matchmaker --------------------------------------------------------------------------------

local function tk(id, users, queue, at, rating)
	return { id = id, userIds = users, queue = queue or "press", createdAt = at or 0, rating = rating }
end

test("a full match goes at once; parties stay together", function()
	local m = Matchmaker.form({
		tk("a", { 1, 2 }, "press", 0),
		tk("b", { 3, 4, 5 }, "press", 1),
		tk("c", { 6 }, "press", 2),
	}, 3)
	eq(#m, 1)
	eq(#m[1].userIds, 5)
	eq(m[1].bots, 0)
	eq(table.concat(m[1].tickets, ","), "a,b")
end)

test("a partial match waits, then bots fill", function()
	local list = { tk("a", { 1 }, "press", 0), tk("b", { 2 }, "press", 5) }
	eq(#Matchmaker.form(list, 10), 0)
	local m = Matchmaker.form(list, 15)
	eq(#m, 1)
	eq(#m[1].userIds, 2)
	eq(m[1].bots, 3)
end)

test("queues don't mix", function()
	local m = Matchmaker.form({ tk("a", { 1 }, "press", 0), tk("b", { 2 }, "gunboat", 0) }, 20)
	eq(#m, 2)
	ok(m[1].queue ~= m[2].queue)
end)

test("a party larger than the map is rejected", function()
	local m, rej = Matchmaker.form({ tk("a", { 1, 2, 3, 4, 5, 6 }) }, 100)
	eq(#m, 0)
	eq(rej[1], "a")
end)

test("rating window widens with wait", function()
	local list = { tk("a", { 1 }, "press", 0, 1000), tk("b", { 2, 3, 4, 5 }, "press", 0, 1500) }
	eq(#Matchmaker.form(list, 1, { fillAfter = 100 }), 0, "too far apart at first")
	local m = Matchmaker.form(list, 16, { fillAfter = 100 })
	eq(#m, 1, "close enough after waiting")
end)

test("players without chat default to gunboat", function()
	eq(Matchmaker.queueFor(nil, false), "gunboat")
	eq(Matchmaker.queueFor(nil, true), "press")
	eq(Matchmaker.queueFor("press", false), "press")
end)

-- Fake MemoryStore and cross-server matchmaking ---------------------------------------------

local function fakeMemory()
	local maps = {}
	local svc = {}
	function svc:GetSortedMap(name)
		if maps[name] then
			return maps[name]
		end
		local data = {}
		local m = {}
		function m:SetAsync(k, v, _ttl, sortKey)
			data[k] = { value = v, sortKey = sortKey }
			return true
		end
		function m:GetAsync(k)
			return data[k] and data[k].value
		end
		function m:RemoveAsync(k)
			data[k] = nil
		end
		function m:UpdateAsync(k, fn, _ttl)
			local new = fn(data[k] and data[k].value)
			if new == nil then
				return nil
			end
			data[k] = { value = new }
			return new
		end
		function m:GetRangeAsync(_dir, count)
			local keys = {}
			for k in data do
				table.insert(keys, k)
			end
			table.sort(keys, function(a, b)
				return (data[a].sortKey or 0) < (data[b].sortKey or 0)
			end)
			local out = {}
			for i = 1, math.min(count, #keys) do
				table.insert(out, { key = keys[i], value = data[keys[i]].value })
			end
			return out
		end
		maps[name] = m
		return m
	end
	return svc
end

local function server(memory, job, clock, sent, reserved)
	local n = 0
	return Matchmaking.new({
		memory = memory,
		reserve = function()
			reserved.count += 1
			return "code" .. reserved.count
		end,
		teleport = function(userIds, code, data)
			table.insert(sent, { job = job, users = userIds, code = code, data = data })
		end,
		now = function()
			return clock.t
		end,
		jobId = job,
		newId = function()
			n += 1
			return job .. "-" .. n
		end,
		ascending = "Ascending",
	})
end

test("two servers share one queue; one leads; both teleport their own players", function()
	local mem, clock, sent, reserved = fakeMemory(), { t = 100 }, {}, { count = 0 }
	local s1 = server(mem, "job1", clock, sent, reserved)
	local s2 = server(mem, "job2", clock, sent, reserved)
	s1:enqueue({ 1, 2 }, "press")
	clock.t = 101
	s2:enqueue({ 3 }, "press")
	s1:step()
	s2:step()
	eq(#sent, 0, "partial match waits")
	clock.t = 116
	s2:step() -- job1's lock ran out at 111, so job2 leads and forms the match
	s1:step()
	eq(reserved.count, 1)
	eq(#sent, 2)
	eq(sent[1].code, sent[2].code, "same server for both parties")
	eq(sent[1].data.bots, 2)
	eq(#sent[1].data.expected, 3)
	eq(s1:ticketOf(1), nil, "ticket cleared after teleport")
end)

test("lock passes on when the leader goes quiet", function()
	local mem, clock, sent, reserved = fakeMemory(), { t = 0 }, {}, { count = 0 }
	local s1 = server(mem, "job1", clock, sent, reserved)
	local s2 = server(mem, "job2", clock, sent, reserved)
	ok(s1:lead())
	ok(not s2:lead())
	clock.t = 11
	ok(s2:lead())
end)

test("cancel removes a ticket from the shared queue", function()
	local mem, clock, sent, reserved = fakeMemory(), { t = 0 }, {}, { count = 0 }
	local s1 = server(mem, "job1", clock, sent, reserved)
	local id = s1:enqueue({ 1 }, "gunboat")
	eq(s1:ticketOf(1), id)
	s1:cancel(id)
	clock.t = 60
	s1:step()
	eq(#sent, 0)
	eq(reserved.count, 0)
end)

test("a failing store doesn't throw", function()
	local broken = {}
	function broken:GetSortedMap()
		return setmetatable({}, { __index = function()
			return function()
				error("MemoryStore down")
			end
		end })
	end
	local s = Matchmaking.new({
		memory = broken,
		reserve = function() return "x" end,
		teleport = function() end,
		now = function() return 0 end,
		jobId = "j",
		newId = function() return "t" end,
		ascending = "Ascending",
	})
	eq(s:enqueue({ 1 }, "press"), nil)
	s:step()
end)

-- Rating --------------------------------------------------------------------------------------

test("placings: winner, then survivors by strongholds, then later eliminations", function()
	local places = Rating.placements(FIVE, {
		winners = { "MER" },
		strongholds = { NOR = 4, AUR = 6, MER = 9, ZAH = 0, VOL = 0 },
		survivors = { "NOR", "AUR", "MER" },
		eliminatedRound = { ZAH = 7, VOL = 3 },
	})
	eq(places.MER, 1)
	eq(places.AUR, 2)
	eq(places.NOR, 3)
	eq(places.ZAH, 4)
	eq(places.VOL, 5)
end)

test("shared win shares first place", function()
	local places = Rating.placements({ "A", "B", "C" }, {
		winners = { "A", "B" },
		strongholds = { A = 5, B = 5, C = 2 },
		survivors = { "A", "B", "C" },
		eliminatedRound = {},
	})
	eq(places.A, 1)
	eq(places.B, 1)
	eq(places.C, 3)
end)

test("rating: beating everyone gains, last loses, bots stay fixed", function()
	local places = { NOR = 1, AUR = 2, MER = 3, ZAH = 4, VOL = 5 }
	local ch = Rating.changes(FIVE, places, { NOR = 1000, VOL = 1000 })
	ok(ch.NOR > 15 and ch.NOR <= 40, "winner gains " .. ch.NOR)
	ok(ch.VOL < -15, "last loses " .. ch.VOL)
	eq(ch.AUR, nil, "bots aren't rated")
	local eq2 = Rating.changes(FIVE, { NOR = 1, AUR = 1, MER = 1, ZAH = 1, VOL = 1 }, { NOR = 1000 })
	ok(math.abs(eq2.NOR) < 1e-9, "all tied at equal rating: no change")
end)

test("ranked needs two people", function()
	ok(not Rating.ranked(1))
	ok(Rating.ranked(2))
end)

test("ISO week keys", function()
	eq(Rating.weekKey(os.time({ year = 2026, month = 12, day = 16, hour = 12 })), "2026-W51")
	eq(Rating.weekKey(os.time({ year = 2027, month = 1, day = 1, hour = 12 })), "2026-W53")
	eq(Rating.weekKey(os.time({ year = 2025, month = 12, day = 29, hour = 12 })), "2026-W01")
end)

-- Leaderboards with a fake DataStore ----------------------------------------------------------

local function fakeData()
	local stores = {}
	local svc = {}
	local function store(name)
		if stores[name] then
			return stores[name]
		end
		local data = {}
		local s = { data = data }
		function s:GetAsync(k)
			return data[k]
		end
		function s:SetAsync(k, v)
			data[k] = v
		end
		function s:UpdateAsync(k, fn)
			data[k] = fn(data[k])
			return data[k]
		end
		function s:IncrementAsync(k, d)
			data[k] = (data[k] or 0) + d
			return data[k]
		end
		function s:GetSortedAsync(asc, n)
			local rows = {}
			for k, v in data do
				table.insert(rows, { key = k, value = v })
			end
			table.sort(rows, function(a, b)
				if asc then
					return a.value < b.value
				end
				return a.value > b.value
			end)
			local page = {}
			for i = 1, math.min(n, #rows) do
				page[i] = rows[i]
			end
			return { GetCurrentPage = function()
				return page
			end }
		end
		stores[name] = s
		return s
	end
	function svc:GetDataStore(name)
		return store(name)
	end
	function svc:GetOrderedDataStore(name)
		return store(name)
	end
	return svc, stores
end

test("leaderboards: ranked wins and ratings reach the boards", function()
	local data, stores = fakeData()
	local now = os.time({ year = 2026, month = 12, day = 16, hour = 12 })
	local lb = Leaderboards.new({ data = data, now = function() return now end, nameOf = function(id) return "P" .. id end })
	eq(lb:load(7).games, 0)
	lb:record({ userId = 7, queue = "press", won = true, ratingChange = 24.4, ranked = true })
	lb:record({ userId = 8, queue = "press", won = false, ratingChange = -10, ranked = true })
	local p = lb:record({ userId = 7, queue = "gunboat", won = false, ratingChange = 0, ranked = false })
	eq(p.games, 2)
	eq(p.wins, 1)
	eq(p.rating.press, 1024)
	eq(p.rating.gunboat, 1000)
	eq(stores["WeeklyWins_v1_2026-W51"].data.u7, 1)
	local top = lb:top("Rating_press", 10)
	eq(top[1].userId, 7)
	eq(top[1].name, "P7")
	eq(top[2].score, 990)
	eq(#lb:top("Nope"), 0)
end)

test("leaderboards: unranked games count games only", function()
	local data, stores = fakeData()
	local lb = Leaderboards.new({ data = data, now = function() return 0 end })
	lb:record({ userId = 1, queue = "press", won = true, ratingChange = 30, ranked = false })
	local p = lb:load(1)
	eq(p.games, 1)
	eq(p.wins, 0)
	eq(p.rating.press, 1000)
	eq(stores.Wins_v1, nil)
end)


-- Lobby booths -----------------------------------------------------------------------------

test("booth: first one in starts the countdown; friends who join go together", function()
	local b = Booths.new("Talk", "press", 5, 10)
	eq(#Booths.update(b, { 1 }, 0), 0)
	eq(Booths.status(b, 0).secondsLeft, 10)
	eq(#Booths.update(b, { 1, 2 }, 4), 0)
	local ev = Booths.update(b, { 2, 1 }, 10)
	eq(#ev, 1)
	eq(ev[1].kind, "send")
	eq(ev[1].queue, "press")
	eq(table.concat(ev[1].userIds, ","), "1,2", "arrival order kept")
	ok(Booths.status(b, 10).searching)
end)

test("booth: a full booth goes at once", function()
	local b = Booths.new("Silent", "gunboat", 3, 10)
	local ev = Booths.update(b, { 1, 2, 3 }, 0)
	eq(#ev, 1)
	eq(#ev[1].userIds, 3)
end)

test("booth: emptying before the countdown resets it", function()
	local b = Booths.new("Talk", "press", 5, 10)
	Booths.update(b, { 1 }, 0)
	Booths.update(b, {}, 5)
	eq(Booths.status(b, 5).secondsLeft, nil)
	eq(#Booths.update(b, { 1 }, 6), 0)
	eq(Booths.status(b, 6).secondsLeft, 10, "fresh countdown")
end)

test("booth: walking out of a search re-forms it without you", function()
	local b = Booths.new("Talk", "press", 5, 0)
	local ev = Booths.update(b, { 1, 2 }, 0)
	Booths.ticketed(b, ev[1].userIds, "t1")
	eq(#Booths.update(b, { 1, 2 }, 1), 0, "same group: nothing to do")
	ev = Booths.update(b, { 1 }, 2)
	eq(#ev, 2)
	eq(ev[1].kind, "cancel")
	eq(ev[1].ticket, "t1")
	eq(ev[2].kind, "send")
	eq(table.concat(ev[2].userIds, ","), "1")
	Booths.ticketed(b, { 1 }, "t2")
	ev = Booths.update(b, {}, 3)
	eq(#ev, 1)
	eq(ev[1].kind, "cancel")
	eq(ev[1].ticket, "t2")
	ok(not Booths.status(b, 3).searching)
end)

test("booth: a match found resets the booth; a refused ticket retries", function()
	local b = Booths.new("Talk", "press", 5, 0)
	local ev = Booths.update(b, { 1 }, 0)
	Booths.ticketed(b, ev[1].userIds, "t1")
	Booths.matched(b, "t1")
	ok(not Booths.status(b, 0).searching)
	ev = Booths.update(b, { 1 }, 1)
	eq(#ev, 1, "still standing there: searches again")
	Booths.ticketed(b, ev[1].userIds, nil)
	ok(not Booths.status(b, 1).searching, "refused: not searching")
end)

test("analytics: each step goes out once per player and session, failures never throw", function()
	local calls = {}
	local sink = {
		LogOnboardingFunnelStepEvent = function(_, p, step, name)
			table.insert(calls, { "onboarding", p.UserId, step, name })
		end,
		LogFunnelStepEvent = function(_, p, funnel, session, step, name)
			table.insert(calls, { funnel, p.UserId, session, step, name })
		end,
		LogCustomEvent = function(_, p, name, value)
			table.insert(calls, { "event", p.UserId, name, value })
		end,
	}
	local a = Analytics.new(sink)
	local p = { UserId = 7 }
	eq(a:onboarding(p, "Arrived"), true)
	eq(a:onboarding(p, "Arrived"), false)
	eq(calls[1][3], 1)
	a:onboarding(p, "First order")
	eq(calls[2][3], 3) -- step numbers follow the list; Roblox fills in skipped steps
	a:funnel(p, "Match", "job#1", "Seated")
	a:funnel(p, "Match", "job#1", "Seated")
	a:funnel(p, "Match", "job#2", "Seated") -- next game: a new session
	eq(#calls, 4)
	eq(calls[4][3], "job#2")
	a:event(p, "GameFinished", 2)
	eq(calls[5][4], 2)
	-- leaving forgets sessions, never the one-time onboarding steps
	a:forget(7)
	eq(a:onboarding(p, "Arrived"), false)
	eq(a:funnel(p, "Match", "job#1", "Seated"), true)
	-- unknown steps are programming errors
	ok(not pcall(function()
		a:funnel(p, "Match", "x", "Nope")
	end), "unknown step")
	-- a failing service (rate limit, outage) only warns
	local warned = 0
	local bad = Analytics.new({
		LogOnboardingFunnelStepEvent = function()
			error("rate limited")
		end,
	} :: any, function()
		warned += 1
	end)
	bad:onboarding(p, "Arrived")
	eq(warned, 1)
	-- Studio: nothing is sent, but the log still fills for tests
	local studio = Analytics.new(nil)
	studio:onboarding(p, "Arrived")
	eq(#studio.sent, 1)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("launch tests failed")
end
