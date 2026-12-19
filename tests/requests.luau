--!nocheck
-- Unit requests, promises and bot favors. Run with: luau tests/requests.luau (from the repo root)
local Map = require("../src/shared/Core/Map")
local Requests = require("../src/shared/Core/Requests")
local Favors = require("../src/shared/Core/Favors")

local map = Map.build(Map.Emberreach)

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

local function board()
	return Map.initialState(map).units
end

-- Velmoor (VEL) armies in FRG and HMR, Sunmark (SUN) armies in SUP and AMB; all four touch STN.

test("send, answer, judge: a kept promise", function()
	local s, units = Requests.new(), board()
	local r = assert(Requests.send(s, map, units, "VEL", "SUP", { type = "support", to = "STN", faction = "VEL" }, 1, 0))
	eq(r.to, "SUN")
	eq(r.status, "pending")
	assert(Requests.respond(s, "SUN", r.id, true))
	local j = Requests.judge(s, 1, units, { SUP = { unit = "SUP", type = "support", to = "STN", faction = "VEL" } })
	eq(#j, 1)
	eq(j[1].outcome, "kept")
	local p = Requests.pair(s, "VEL", "SUN")
	eq(p.theyKept, 1)
	eq(p.owed, -1, "Velmoor owes Sunmark one")
	eq(Requests.owes(s, "VEL", "SUN"), 1)
end)

test("a Yes that isn't kept is broken; a No counts for nothing", function()
	local s, units = Requests.new(), board()
	local a = assert(Requests.send(s, map, units, "VEL", "SUP", { type = "hold" }, 1, 0))
	local b = assert(Requests.send(s, map, units, "VEL", "AMB", { type = "hold" }, 1, 5))
	Requests.respond(s, "SUN", a.id, true)
	Requests.respond(s, "SUN", b.id, false)
	local j = Requests.judge(s, 1, units, { SUP = { unit = "SUP", type = "move", to = "STN" }, AMB = { unit = "AMB", type = "move", to = "STN" } })
	eq(#j, 1)
	eq(j[1].outcome, "broken")
	local p = Requests.pair(s, "VEL", "SUN")
	eq(p.theyBroke, 1)
	eq(p.theyKept, 0)
	eq(s.list[b.id].status, "denied")
end)

test("unanswered requests lapse; withdrawn ones are gone", function()
	local s, units = Requests.new(), board()
	local a = assert(Requests.send(s, map, units, "VEL", "SUP", { type = "hold" }, 1, 0))
	local b = assert(Requests.send(s, map, units, "VEL", "AMB", { type = "hold" }, 1, 5))
	Requests.respond(s, "SUN", b.id, true)
	assert(Requests.withdraw(s, "VEL", b.id))
	eq((Requests.withdraw(s, "SUN", a.id)), nil, "only the asker withdraws")
	local j = Requests.judge(s, 1, units, {})
	eq(#j, 0)
	eq(s.list[a.id].status, "expired")
	eq(s.list[b.id].status, "withdrawn")
end)

test("hold is kept by anything that stays; held by default", function()
	local units = board()
	local hold = { unit = "SUP", type = "hold" }
	assert(Requests.keeps(hold, nil, units))
	assert(Requests.keeps(hold, { unit = "SUP", type = "support", target = "AMB" }, units))
	assert(not Requests.keeps(hold, { unit = "SUP", type = "move", to = "STN" }, units))
end)

test("support a side: backing that power's unit into the place counts", function()
	local units = board()
	local asked = { unit = "SUP", type = "support", to = "STN", faction = "VEL" }
	assert(Requests.keeps(asked, { unit = "SUP", type = "support", target = "FRG", to = "STN" }, units))
	assert(not Requests.keeps(asked, { unit = "SUP", type = "support", target = "AMB", to = "STN" }, units))
	assert(not Requests.keeps(asked, { unit = "SUP", type = "support", to = "STN", faction = "SUN" }, units))
	local unitAsk = { unit = "SUP", type = "support", target = "FRG", to = "STN" }
	assert(Requests.keeps(unitAsk, { unit = "SUP", type = "support", to = "STN", faction = "VEL" }, units))
end)

test("can't ask your own unit, an unreachable move or a ferry", function()
	local s, units = Requests.new(), board()
	eq((Requests.send(s, map, units, "VEL", "FRG", { type = "hold" }, 1, 0)), nil)
	eq((Requests.send(s, map, units, "VEL", "SUP", { type = "move", to = "VHA" }, 1, 0)), nil)
	eq((Requests.send(s, map, units, "VEL", "KES", { type = "ferry", target = "SAL", to = "WOL" }, 1, 0)), nil)
end)

test("a new request for the same unit replaces the old; spam is capped", function()
	local s, units = Requests.new(), board()
	local a = assert(Requests.send(s, map, units, "VEL", "SUP", { type = "hold" }, 1, 0))
	local b = assert(Requests.send(s, map, units, "VEL", "SUP", { type = "move", to = "STN" }, 1, 2))
	eq(s.list[a.id].status, "withdrawn")
	eq(b.status, "pending")
	eq((Requests.send(s, map, units, "VEL", "AMB", { type = "hold" }, 1, 2.5)), nil, "too fast")
	assert(Requests.send(s, map, units, "VEL", "AMB", { type = "hold" }, 1, 4))
	assert(Requests.send(s, map, units, "VEL", "GRH", { type = "hold" }, 1, 6))
	assert(Requests.send(s, map, units, "VEL", "TAB", { type = "hold" }, 1, 8))
	eq((Requests.send(s, map, units, "VEL", "REM", { type = "hold" }, 1, 10)), nil, "four waiting")
end)

test("conflicting promises are reported to the owner", function()
	local s, units = Requests.new(), board()
	local a = assert(Requests.send(s, map, units, "VEL", "SUP", { type = "move", to = "STN" }, 1, 0))
	local b = assert(Requests.send(s, map, units, "KES", "SUP", { type = "hold" }, 1, 0))
	Requests.respond(s, "SUN", a.id, true)
	Requests.respond(s, "SUN", b.id, true)
	eq(#Requests.conflicts(s, b.id), 1)
end)

test("a player who wasn't playing: promises void, not broken", function()
	local s, units = Requests.new(), board()
	local a = assert(Requests.send(s, map, units, "VEL", "SUP", { type = "hold" }, 1, 0))
	Requests.respond(s, "SUN", a.id, true)
	local j = Requests.judge(s, 1, units, { SUP = { unit = "SUP", type = "move", to = "STN" } }, function(f)
		return f == "SUN"
	end)
	eq(j[1].outcome, "void")
	eq(Requests.pair(s, "VEL", "SUN").theyBroke, 0)
end)

test("totals add up every power's promises", function()
	local s, units = Requests.new(), board()
	local a = assert(Requests.send(s, map, units, "VEL", "SUP", { type = "hold" }, 1, 0))
	local b = assert(Requests.send(s, map, units, "KES", "AMB", { type = "hold" }, 1, 0))
	Requests.respond(s, "SUN", a.id, true)
	Requests.respond(s, "SUN", b.id, true)
	Requests.judge(s, 1, units, { AMB = { unit = "AMB", type = "move", to = "STN" } })
	local t = Requests.totals(s)
	eq(t.SUN.kept, 1)
	eq(t.SUN.broken, 1)
end)

test("new round: old requests cleared, tally kept", function()
	local s, units = Requests.new(), board()
	local a = assert(Requests.send(s, map, units, "VEL", "SUP", { type = "hold" }, 1, 0))
	Requests.respond(s, "SUN", a.id, true)
	Requests.judge(s, 1, units, {})
	Requests.newRound(s, 3)
	eq(next(s.list), nil)
	eq(Requests.pair(s, "VEL", "SUN").theyKept, 1)
end)

-- Bots -------------------------------------------------------------------------------------

local function game()
	local init = Map.initialState(map)
	return { map = map, units = init.units, owners = init.owners }
end
local function rel()
	return { allies = {}, enemies = {}, leader = nil }
end
local never = function()
	return 0.99
end
local always = function()
	return 0
end

test("bot: free asks get a Yes", function()
	local g = game()
	local plan = { SUP = { unit = "SUP", type = "hold" } }
	local a = Favors.answer(Favors.new(), Requests.new(), g, rel(), "SUN", "VEL", { unit = "SUP", type = "hold" }, plan, never)
	assert(a.yes and a.honest)
	eq(a.price, "free")
end)

test("bot: never attacks its ally or itself, never helps the leader", function()
	local g, r = game(), rel()
	r.allies.SUN = { KES = true }
	g.units.STN = { faction = "KES", kind = "army" }
	local a = Favors.answer(Favors.new(), Requests.new(), g, r, "SUN", "VEL", { unit = "SUP", type = "support", to = "STN", faction = "VEL" }, {}, always)
	eq(a.yes, false)
	eq(a.price, "outrageous")
	r.leader = "VEL"
	g.units.STN = nil
	local b = Favors.answer(Favors.new(), Requests.new(), g, r, "SUN", "VEL", { unit = "SUP", type = "hold" }, {}, always)
	eq(b.price, "outrageous")
end)

test("bot: won't leave a stronghold open to the asker", function()
	local g = game()
	-- VEL's army in HMR touches STN; SUN's army in SUP leaving its home stronghold for DUN?
	-- SUP is next to STN, and VEL's FRG/HMR are next to STN, not SUP: put a VEL army in STN.
	g.units.STN = { faction = "VEL", kind = "army" }
	local a = Favors.answer(Favors.new(), Requests.new(), g, rel(), "SUN", "VEL", { unit = "SUP", type = "move", to = "DUN" }, {}, always)
	eq(a.price, "outrageous")
end)

test("bot: costly asks need trust or favors", function()
	local g = game()
	local plan = { SUP = { unit = "SUP", type = "move", to = "STN" } } -- STN isn't a stronghold here
	local ask = { unit = "SUP", type = "support", target = "AMB" }
	local s, reqs = Favors.new(), Requests.new()
	local price, cost = Favors.price(g, rel(), "SUN", "VEL", ask, plan)
	eq(price, "costly")
	local r = rel()
	r.enemies.SUN = { VEL = true }
	s.trust.SUN = { VEL = 0 }
	local a = Favors.answer(s, reqs, g, r, "SUN", "VEL", ask, plan, never)
	eq(a.yes, false, "an enemy with no trust gets a No")
	local lie = Favors.answer(s, reqs, g, r, "SUN", "VEL", ask, plan, always)
	assert(lie.yes and not lie.honest, "or a false Yes")
	-- favors owed pay for it
	local u = board()
	for k = 1, 3 do
		local q = assert(Requests.send(reqs, map, u, "SUN", "FRG", { type = "hold" }, k, k * 10))
		Requests.respond(reqs, "VEL", q.id, true)
		Requests.judge(reqs, k, u, {})
	end
	local paid = Favors.answer(s, reqs, g, r, "SUN", "VEL", ask, plan, never)
	assert(paid.yes and paid.honest, "Sunmark owes Velmoor 3 favors (cost " .. cost .. ")")
end)

test("bot: trust moves with promises kept and broken, then drifts back", function()
	local s = Favors.new()
	local isBot = function(f)
		return f == "SUN"
	end
	Favors.afterJudge(s, { { from = "SUN", to = "VEL", outcome = "kept" } }, isBot)
	assert(math.abs(Favors.trust(s, "SUN", "VEL") - 0.6) < 1e-9)
	Favors.afterJudge(s, { { from = "SUN", to = "VEL", outcome = "broken" } }, isBot)
	assert(math.abs(Favors.trust(s, "SUN", "VEL") - 0.3) < 1e-9)
	Favors.newRound(s)
	assert(math.abs(Favors.trust(s, "SUN", "VEL") - 0.33) < 1e-9)
	-- a bot's own broken promise doesn't change its trust in anyone
	Favors.afterJudge(s, { { from = "VEL", to = "SUN", outcome = "broken" } }, isBot)
	eq(s.trust.VEL, nil)
end)

test("pins: a promised order replaces the plan; others stop walking into it", function()
	local orders = {
		{ unit = "SUP", type = "move", to = "STN" },
		{ unit = "AMB", type = "move", to = "SUP" },
	}
	local out = Favors.applyPins(orders, { SUP = { unit = "SUP", type = "hold" } })
	local by = {}
	for _, o in out do
		by[o.unit] = o
	end
	eq(by.SUP.type, "hold")
	eq(by.AMB.type, "hold", "AMB would bounce off the pinned unit")
end)

test("bot asks a person to support its attack, and not a player who keeps saying No", function()
	local g = game()
	g.units.STN = { faction = "KES", kind = "army" }
	local plan = { SUP = { unit = "SUP", type = "move", to = "STN" } }
	local s = Favors.new()
	local asks = Favors.asks(s, g, rel(), "SUN", plan, { "VEL" }, always)
	eq(#asks, 1)
	eq(asks[1].to, "VEL")
	eq(asks[1].order.type, "support")
	eq(asks[1].order.faction, "SUN")
	eq(asks[1].order.to, "STN")
	Favors.noteAnswer(s, "SUN", "VEL", false)
	Favors.noteAnswer(s, "SUN", "VEL", false)
	eq(#Favors.asks(s, g, rel(), "SUN", plan, { "VEL" }, always), 0)
end)

test("describe: plain words", function()
	local u = board()
	eq(Requests.describe(map, u, { unit = "SUP", type = "support", to = "STN", faction = "VEL" }), "army in " .. map.provinces.SUP.name .. " supports " .. map.factions.VEL.name .. "'s attack on " .. map.provinces.STN.name)
end)

-- Asking by drag (OrderBuilder) --------------------------------------------------------------
local OrderBuilder = require("../src/shared/Core/OrderBuilder")

test("drag: their unit onto itself asks it to hold; onto your attack asks for support", function()
	local b = OrderBuilder.new(map, board(), "VEL")
	assert(b:requestDrop("SUP", "SUP"))
	eq(b.request.type, "hold")
	b:drop("FRG", "STN") -- may ask attack-or-support; pick attack
	if b.choices then
		b:choose(1)
	end
	eq(b.orders.FRG.to, "STN")
	assert(b:requestDrop("SUP", "STN"))
	eq(b.request.type, "support")
	eq(b.request.faction, "VEL")
	eq(b.request.to, "STN")
end)

test("drag: onto their own unit asks it to support that unit; too far is refused", function()
	local b = OrderBuilder.new(map, board(), "VEL")
	assert(b:requestDrop("SUP", "AMB"))
	eq(b.request.target, "AMB")
	eq(b:requestDrop("SUP", "VHA"), false)
	eq(b:requestDrop("FRG", "STN"), false, "your own unit isn't a request")
	eq(b:requestTargets("FRG").STN, nil)
	assert(b:requestTargets("SUP").STN)
end)

test("drag: a contested space offers choices, your side first, as requests", function()
	local b = OrderBuilder.new(map, board(), "VEL")
	eq(b:requestDrop("SUP", "STN"), false)
	assert(b.choices)
	eq(b.choices[1].orders[1].type, "move")
	eq(b.choices[2].faction, "VEL", "your side first")
	assert(b:choose(2))
	eq(b.request.faction, "VEL")
	eq(next(b.orders), nil, "a request never becomes one of your orders")
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("tests failed")
end
