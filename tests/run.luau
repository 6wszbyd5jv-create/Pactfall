--!nocheck
-- Run with: luau tests/run.luau   (from the repo root)
local Map = require("../src/shared/Core/Map")
local Adj = require("../src/shared/Core/Adjudicator")
local Phases = require("../src/shared/Core/Phases")
local OrderBuilder = require("../src/shared/Core/OrderBuilder")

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

-- units: { VHA = "VEL F", ... }
local function board(spec)
	local units = {}
	for at, s in spec do
		local f, k = string.match(s, "(%u+) (%u)")
		units[at] = { faction = f, kind = if k == "A" then "army" else "fleet" }
	end
	return units
end

-- order DSL: "VHA H", "VHA - NGS", "VHA S FRG", "VHA S FRG - HMR", "NGS F WOL - FRG", "WOL - FRG ferry"
local function orders(list)
	local out = {}
	for _, s in list do
		local w = string.split(s, " ")
		local o = { unit = w[1] }
		if w[2] == "H" then
			o.type = "hold"
		elseif w[2] == "-" then
			o.type, o.to = "move", w[3]
			o.viaFerry = w[4] == "ferry"
		elseif w[2] == "S" then
			o.type, o.target, o.to = "support", w[3], w[5]
		elseif w[2] == "F" then
			o.type, o.target, o.to = "ferry", w[3], w[5]
		end
		table.insert(out, o)
	end
	return out
end

local function run(spec, list)
	local units = board(spec)
	return Adj.resolve(map, units, orders(list)), units
end

local function ok(res, at)
	return res.results[at].success
end

-- Map sanity -----------------------------------------------------------------
test("map: armies never touch sea, fleets never touch inland", function()
	for id, p in map.provinces do
		for to in map.armyAdj[id] do
			assert(p.kind ~= "sea" and map.provinces[to].kind ~= "sea", "army edge to sea " .. id .. "-" .. to)
		end
		for to in map.fleetAdj[id] do
			assert(p.kind ~= "land" and map.provinces[to].kind ~= "land", "fleet edge to land " .. id .. "-" .. to)
		end
	end
end)

test("map: every province is reachable and strongholds total 17", function()
	local n = 0
	for id, p in map.provinces do
		if p.stronghold then
			n += 1
		end
		assert(next(map.armyAdj[id]) or next(map.fleetAdj[id]), id .. " isolated")
	end
	eq(n, 17)
end)

-- Basic movement --------------------------------------------------------------
test("move into empty province succeeds", function()
	local r = run({ HMR = "VEL A" }, { "HMR - STN" })
	assert(ok(r, "HMR"))
	eq(r.moved.HMR, "STN")
end)

test("unordered unit holds; illegal move becomes hold", function()
	local r = run({ HMR = "VEL A", AMB = "SUN A" }, { "HMR - AMB" })
	eq(r.results.HMR.order.type, "hold")
	eq(r.results.HMR.reason, "not adjacent")
	eq(r.results.AMB.order.type, "hold")
end)

test("army cannot enter sea; fleet cannot enter land", function()
	local r = run({ VHA = "VEL F", FRG = "VEL A" }, { "VHA - HMR", "FRG - NGS" })
	eq(r.results.VHA.order.type, "hold")
	eq(r.results.FRG.order.type, "hold")
end)

test("equal strength moves bounce and leave a standoff", function()
	local r = run({ HMR = "VEL A", AMB = "SUN A" }, { "HMR - STN", "AMB - STN" })
	assert(not ok(r, "HMR") and not ok(r, "AMB"))
	assert(r.standoffs.STN)
end)

test("attack on a holding unit fails without support", function()
	local r = run({ HMR = "VEL A", STN = "SUN A" }, { "HMR - STN" })
	assert(not ok(r, "HMR"))
	eq(r.dislodged.STN, nil)
end)

test("supported attack dislodges a holder", function()
	local r = run({ HMR = "VEL A", FRG = "VEL A", STN = "SUN A" }, { "HMR - STN", "FRG S HMR - STN" })
	assert(ok(r, "HMR"))
	eq(r.dislodged.STN.by, "HMR")
end)

test("supported hold beats single support attack", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A", AMB = "SUN A" },
		{ "HMR - STN", "FRG S HMR - STN", "AMB S STN" }
	)
	assert(not ok(r, "HMR"))
	eq(r.dislodged.STN, nil)
end)

test("two equal supported attacks bounce; holder survives", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A", SUP = "TAR A", AMB = "TAR A", BRP = "KES A" },
		{ "HMR - STN", "FRG S HMR - STN", "SUP - STN", "AMB S SUP - STN" }
	)
	assert(not ok(r, "HMR") and not ok(r, "SUP"))
	eq(r.dislodged.STN, nil)
end)

test("move into a province being vacated succeeds", function()
	local r = run({ HMR = "VEL A", STN = "SUN A" }, { "HMR - STN", "STN - AMB" })
	assert(ok(r, "HMR") and ok(r, "STN"))
end)

test("move into a province whose unit fails to leave bounces", function()
	local r = run({ HMR = "VEL A", STN = "SUN A", AMB = "TAR A" }, { "HMR - STN", "STN - AMB" })
	assert(not ok(r, "HMR") and not ok(r, "STN"))
end)

-- Support rules -----------------------------------------------------------------
test("support is cut by an attack from elsewhere", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A", BRP = "SUN A" },
		{ "HMR - STN", "FRG S HMR - STN", "BRP - FRG" }
	)
	assert(not ok(r, "FRG"), "support should be cut")
	assert(not ok(r, "HMR"))
end)

test("support is not cut by the unit it is attacking", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A" },
		{ "HMR - STN", "FRG S HMR - STN", "STN - FRG" }
	)
	assert(ok(r, "FRG"))
	assert(ok(r, "HMR"))
	eq(r.dislodged.STN.by, "HMR")
end)

test("supporter dislodged by the unit it attacks loses its support", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A", BRP = "SUN A", SUP = "SUN A" },
		{ "HMR - STN", "FRG S HMR - STN", "STN - FRG", "BRP S STN - FRG" }
	)
	assert(not ok(r, "FRG"))
	assert(ok(r, "STN"))
	eq(r.dislodged.FRG.by, "STN")
end)

test("own unit cannot cut own support", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A", VHA = "VEL A" },
		{ "HMR - STN", "FRG S HMR - STN", "VHA - FRG" }
	)
	assert(ok(r, "FRG"))
	assert(ok(r, "HMR"))
end)

test("support that doesn't match the actual order is void", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A" },
		{ "HMR - PIN", "FRG S HMR - STN" }
	)
	assert(not ok(r, "FRG"))
	eq(r.results.FRG.reason, "cut or void")
end)

test("cannot dislodge your own unit, even with support", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "VEL A" },
		{ "HMR - STN", "FRG S HMR - STN" }
	)
	assert(not ok(r, "HMR"))
	eq(r.dislodged.STN, nil)
end)

test("a faction's support does not help dislodge its own unit", function()
	local r = run(
		{ HMR = "VEL A", FRG = "SUN A", STN = "SUN A" },
		{ "HMR - STN", "FRG S HMR - STN" }
	)
	assert(not ok(r, "HMR"))
end)

-- Head-to-head and rotation --------------------------------------------------------
test("head-to-head swap without ferries bounces", function()
	local r = run({ HMR = "VEL A", STN = "SUN A" }, { "HMR - STN", "STN - HMR" })
	assert(not ok(r, "HMR") and not ok(r, "STN"))
end)

test("supported head-to-head wins and dislodges", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A" },
		{ "HMR - STN", "FRG S HMR - STN", "STN - HMR" }
	)
	assert(ok(r, "HMR") and not ok(r, "STN"))
	eq(r.dislodged.STN.by, "HMR")
end)

test("loser of a head-to-head does not block a third unit", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A", PIN = "KES A" },
		{ "HMR - STN", "FRG S HMR - STN", "STN - HMR", "PIN - HMR" }
	)
	assert(ok(r, "HMR"))
	assert(ok(r, "PIN"), "PIN should enter the vacated HMR")
	eq(r.dislodged.STN.by, "HMR")
end)

test("three-unit rotation succeeds", function()
	local r = run(
		{ HMR = "VEL A", STN = "SUN A", FRG = "TAR A" },
		{ "HMR - STN", "STN - FRG", "FRG - HMR" }
	)
	assert(ok(r, "HMR") and ok(r, "STN") and ok(r, "FRG"))
end)

test("rotation broken by an equal outside attack fails entirely", function()
	local r = run(
		{ HMR = "VEL A", STN = "SUN A", FRG = "TAR A", PIN = "KES A" },
		{ "HMR - STN", "STN - FRG", "FRG - HMR", "PIN - HMR" }
	)
	assert(not ok(r, "HMR") and not ok(r, "STN") and not ok(r, "FRG") and not ok(r, "PIN"))
end)

-- Ferries -------------------------------------------------------------------------
test("army ferried across the Heart Deep to Hollow Isle", function()
	local r = run(
		{ VHA = "VEL A", NGS = "VEL F", HDP = "VEL F" },
		{ "VHA - HOL", "NGS F VHA - HOL", "HDP F VHA - HOL" }
	)
	assert(ok(r, "VHA"))
	eq(r.moved.VHA, "HOL")
end)

test("move to a non-adjacent coast without ferries is illegal", function()
	local r = run({ VHA = "VEL A" }, { "VHA - HOL" })
	eq(r.results.VHA.order.type, "hold")
end)

test("ferry chain with a gap fails", function()
	local r = run({ VHA = "VEL A", NGS = "VEL F" }, { "VHA - HOL", "NGS F VHA - HOL" })
	assert(not ok(r, "VHA"))
	eq(r.results.VHA.reason, "ferry route broken")
end)

test("dislodging the ferry fleet strands the army", function()
	local r = run(
		{ WOL = "KES A", NGS = "KES F", HDP = "VEL F", EGS = "VEL F" },
		{ "WOL - FRG", "NGS F WOL - FRG", "HDP - NGS", "EGS S HDP - NGS" }
	)
	assert(ok(r, "HDP"))
	assert(not ok(r, "WOL"))
	assert(r.dislodged.NGS)
	eq(r.standoffs.FRG, nil, "a stranded ferry move causes no standoff")
end)

test("ferried army may swap places with an adjacent unit", function()
	local r = run(
		{ WOL = "KES A", VHA = "VEL A", NGS = "KES F" },
		{ "WOL - VHA ferry", "NGS F WOL - VHA", "VHA - WOL" }
	)
	assert(ok(r, "WOL") and ok(r, "VHA"))
end)

test("ferried attack with a broken route does not cut support", function()
	local r = run(
		{ WOL = "KES A", NGS = "KES F", FRG = "VEL A", HMR = "VEL A", STN = "SUN A", BRP = "SUN F", EGS = "SUN F" },
		{ "WOL - FRG", "NGS F WOL - FRG", "BRP - NGS", "EGS S BRP - NGS", "HMR - STN", "FRG S HMR - STN" }
	)
	assert(r.dislodged.NGS, "ferry fleet dislodged")
	assert(ok(r, "FRG"), "support not cut")
	eq(r.dislodged.STN.by, "HMR")
end)

test("ferry paradox: ferried move fails, fleet attack stands", function()
	local r = run(
		{ WOL = "KES A", NGS = "KES F", FRG = "VEL F", HDP = "VEL F" },
		{ "WOL - FRG", "NGS F WOL - FRG", "HDP - NGS", "FRG S HDP - NGS" }
	)
	assert(not ok(r, "WOL"))
	assert(ok(r, "FRG"), "FRG support stands")
	assert(ok(r, "HDP"))
	assert(r.dislodged.NGS)
end)

-- Retreats and muster ----------------------------------------------------------------
test("retreat options exclude attacker origin, occupied and standoff provinces", function()
	local spec = { HMR = "VEL A", FRG = "VEL A", STN = "SUN A", MOR = "TAR A", DUN = "KES A" }
	local res, units = run(spec, { "HMR - STN", "FRG S HMR - STN", "MOR - AMB", "DUN - AMB" })
	local after = Adj.applyMoves(units, res)
	local opts = Phases.retreatOptions(map, after, res.dislodged, res.standoffs)
	-- STN touches HMR (attacker origin), FRG (occupied), AMB (standoff), BRP, SUP
	eq(table.concat(opts.STN, ","), "BRP,SUP")
end)

test("two units retreating to the same province both disband", function()
	local after = {}
	local dislodged = {
		STN = { unit = { faction = "SUN", kind = "army" }, by = "HMR", byFerry = false },
		DUN = { unit = { faction = "TAR", kind = "army" }, by = "MIR", byFerry = false },
	}
	local opts = { STN = { "AMB", "SUP" }, DUN = { "AMB", "SUP" } }
	local nextUnits, disbanded = Phases.resolveRetreats(after, dislodged, opts, { STN = "AMB", DUN = "AMB" })
	eq(nextUnits.AMB, nil)
	eq(#disbanded, 2)
end)

test("muster: capture a stronghold and build at home", function()
	local s = Map.initialState(map)
	s.units.WOL = s.units.VHA
	s.units.VHA = nil
	local owners = Phases.updateOwners(map, s.units, s.owners)
	eq(owners.WOL, "VEL")
	eq(Phases.musterCounts(s.units, owners).VEL, 1)
	local units, log = Phases.resolveMuster(map, s.units, owners, "VEL", { { type = "build", at = "VHA", kind = "fleet" } })
	eq(units.VHA.kind, "fleet")
	eq(#log, 1)
end)

test("muster: fleets cannot be built inland; civil disorder disbands farthest unit", function()
	local units = board({ HMR = "VEL A", HOL = "VEL A", VHA = "VEL F" })
	local owners = { HMR = "VEL", VHA = "VEL" }
	local nextUnits, log = Phases.resolveMuster(map, units, owners, "VEL", {})
	eq(nextUnits.HOL, nil, "HOL is farthest from home")
	eq(#log, 1)
	local _, log2 = Phases.resolveMuster(map, {}, { HMR = "VEL" }, "VEL", { { type = "build", at = "HMR", kind = "fleet" } })
	eq(#log2, 0)
end)

test("winner at 9 strongholds", function()
	local owners = {}
	for i, id in { "WOL", "VHA", "FRG", "BRP", "SUP", "DUN", "MIR", "TAB" } do
		owners[id] = "VEL"
	end
	eq(Phases.winner(map, owners), nil)
	owners.REM = "VEL"
	eq(Phases.winner(map, owners), "VEL")
end)


-- Order entry (client click flow) ---------------------------------------------------
test("builder: select unit then click neighbour = move", function()
	local b = OrderBuilder.new(map, board({ HMR = "VEL A" }), "VEL")
	assert(b:click("HMR"))
	assert(b:click("STN"))
	eq(b.orders.HMR.type, "move")
	eq(b.orders.HMR.to, "STN")
	eq(b.selected, nil)
end)

test("builder: clicking the selected unit again = hold", function()
	local b = OrderBuilder.new(map, board({ HMR = "VEL A" }), "VEL")
	b:click("HMR")
	b:click("HMR")
	eq(b.orders.HMR.type, "hold")
end)

test("builder: cannot select another faction's unit", function()
	local b = OrderBuilder.new(map, board({ AMB = "SUN A" }), "VEL")
	assert(not b:click("AMB"))
	eq(b.selected, nil)
end)

test("builder: support move and support hold", function()
	local b = OrderBuilder.new(map, board({ HMR = "VEL A", FRG = "VEL A", STN = "SUN A" }), "VEL")
	b:click("FRG")
	b:setMode("support")
	b:click("HMR")
	b:click("STN")
	eq(b.orders.FRG.type, "support")
	eq(b.orders.FRG.target, "HMR")
	eq(b.orders.FRG.to, "STN")
	b:click("FRG")
	b:setMode("support")
	b:click("HMR")
	b:click("HMR")
	eq(b.orders.FRG.to, nil)
end)

test("builder: support out of reach is refused", function()
	local b = OrderBuilder.new(map, board({ HMR = "VEL A", VHA = "VEL F", STN = "SUN A" }), "VEL")
	b:click("VHA")
	b:setMode("support")
	b:click("HMR")
	assert(not b:click("STN"))
	eq(b.orders.VHA, nil)
end)

test("builder: ferry flow and ferried move", function()
	local b = OrderBuilder.new(map, board({ VHA = "VEL A", NGS = "VEL F", HDP = "VEL F" }), "VEL")
	b:click("NGS")
	b:setMode("ferry")
	b:click("VHA")
	b:click("HOL")
	eq(b.orders.NGS.type, "ferry")
	b:click("VHA")
	b:click("HOL")
	eq(b.orders.VHA.to, "HOL")
	eq(b.orders.VHA.viaFerry, true)
	local r = Adj.resolve(map, b.units, b:list())
	eq(r.results.VHA.success, false) -- HDP has no ferry order yet
end)

test("builder: fleet on coast cannot ferry; unreachable move refused", function()
	local b = OrderBuilder.new(map, board({ VHA = "VEL F", HMR = "VEL A" }), "VEL")
	b:click("VHA")
	b:setMode("ferry")
	eq(b.mode, "move")
	assert(not b:click("SUP"))
	b:click("HMR") -- switches selection to own unit
	eq(b.selected, "HMR")
end)

test("builder: spectator cannot order", function()
	local b = OrderBuilder.new(map, board({ HMR = "VEL A" }), nil)
	assert(not b:click("HMR"))
end)

-- Europe 1900 map -------------------------------------------------------------------
local europe = Map.build(require("../src/shared/Maps/Europe1900"))
local europeGeo = require("../src/shared/Maps/Europe1900Geometry")

test("europe: start units stand on legal home provinces", function()
	local s = Map.initialState(europe)
	local n = 0
	for at, u in s.units do
		n += 1
		local p = europe.provinces[at]
		assert(Map.canOccupy(europe, u.kind, at), at .. " cannot hold a " .. u.kind)
		eq(p.home, u.faction, at)
	end
	eq(n, 22)
end)

test("europe: every home is a stronghold, every province has neighbours and geometry", function()
	for id, p in europe.provinces do
		if p.home then
			assert(p.stronghold, id)
		end
		assert(next(europe.armyAdj[id]) or next(europe.fleetAdj[id]), id .. " isolated")
		assert(europeGeo[id] and #europeGeo[id].tris >= 6, id .. " has no shape")
		if p.kind == "coast" then
			assert(next(europe.fleetAdj[id]), id .. " coast without sea access")
		end
	end
end)

test("europe: a first-turn game resolves", function()
	local s = Map.initialState(europe)
	local r = Adj.resolve(europe, s.units, orders({ "PAR - PIC", "BER - SIL", "WAR - SIL", "MOS - SMO", "CON - AEG" }))
	assert(not ok(r, "BER") and not ok(r, "WAR"), "bounce in Silesia")
	assert(ok(r, "PAR") and ok(r, "MOS") and ok(r, "CON"))
end)

-- Explain output (narrated playback) ----------------------------------------------------
test("explain: supported attack lists the supports that counted", function()
	local r = run({ HMR = "VEL A", FRG = "VEL A", STN = "SUN A" }, { "HMR - STN", "FRG S HMR - STN" })
	local b = r.explain.battles.STN
	eq(b.outcome, "dislodged")
	eq(b.winner, "HMR")
	eq(b.attackers[1].strength, 2)
	eq(table.concat(b.attackers[1].supports, ","), "FRG")
	eq(b.defender.unit, "STN")
	eq(b.defender.strength, 1)
	eq(r.explain.supports.FRG.status, "counted")
end)

test("explain: a cut support names the unit that cut it", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A", BRP = "SUN A" },
		{ "HMR - STN", "FRG S HMR - STN", "BRP - FRG" }
	)
	eq(r.explain.supports.FRG.status, "cut")
	eq(r.explain.supports.FRG.cutBy, "BRP")
	eq(r.results.FRG.by, "BRP")
	eq(r.explain.battles.STN.outcome, "held")
	eq(#r.explain.battles.STN.attackers[1].supports, 0)
	eq(r.explain.battles.FRG.outcome, "held")
end)

test("explain: dislodged and void supports are told apart", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A", BRP = "SUN A", SUP = "SUN A" },
		{ "HMR - STN", "FRG S HMR - STN", "STN - FRG", "BRP S STN - FRG" }
	)
	eq(r.explain.supports.FRG.status, "dislodged")
	eq(r.explain.supports.FRG.cutBy, "STN")
	local v = run({ HMR = "VEL A", FRG = "VEL A", STN = "SUN A" }, { "HMR - PIN", "FRG S HMR - STN" })
	eq(v.explain.supports.FRG.status, "void")
	eq(v.explain.supports.FRG.cutBy, nil)
end)

test("explain: bounce, uncontested moves and support from the defender's side", function()
	local r = run({ HMR = "VEL A", AMB = "SUN A", VHA = "VEL F" }, { "HMR - STN", "AMB - STN", "VHA - NGS" })
	eq(r.explain.battles.STN.outcome, "bounced")
	eq(#r.explain.battles.STN.attackers, 2)
	eq(r.explain.uncontested.VHA, "NGS")
	eq(r.explain.battles.NGS, nil)
	local u = run({ HMR = "VEL A", FRG = "SUN A", STN = "SUN A" }, { "HMR - STN", "FRG S HMR - STN" })
	eq(u.explain.supports.FRG.status, "unused")
	eq(u.explain.battles.STN.attackers[1].strength, 1)
end)

test("explain: ferry routes report whether they held", function()
	local r = run(
		{ VHA = "VEL A", NGS = "VEL F", HDP = "VEL F" },
		{ "VHA - HOL", "NGS F VHA - HOL", "HDP F VHA - HOL" }
	)
	eq(r.explain.ferries.VHA.held, true)
	eq(table.concat(r.explain.ferries.VHA.fleets, ","), "HDP,NGS")
	local b = run({ VHA = "VEL A", NGS = "VEL F" }, { "VHA - HOL", "NGS F VHA - HOL" })
	eq(b.explain.ferries.VHA.held, false)
end)

-- Blitz rules -------------------------------------------------------------------------
local Blitz = require("../src/shared/Core/Blitz")

-- owners: { VHA = "VEL", ... }; units in the board() spec format
local function blitzGame(unitSpec, owners, config)
	return Blitz.newGame(map, { units = board(unitSpec), owners = owners }, config)
end

local function sub(orderList, builds, disbands)
	return { orders = orders(orderList or {}), builds = builds, disbands = disbands }
end

-- VEL owns 4 (3 homes + WOL) with 3 units, so it has 1 build; HMR is its free home.
-- SUN can hit HMR from STN with support from PIN.
local function buildScene()
	return blitzGame(
		{ FRG = "VEL A", VHA = "VEL F", WOL = "VEL A", STN = "SUN A", PIN = "SUN A", DUN = "SUN F" },
		{ VHA = "VEL", FRG = "VEL", HMR = "VEL", WOL = "VEL", SUP = "SUN", DUN = "SUN", AMB = "SUN" }
	)
end

test("blitz: a fresh build holds and can't be ordered", function()
	local g = buildScene()
	eq(Blitz.allowance(g).VEL, 1)
	local rep = Blitz.resolveRound(g, { VEL = sub({ "HMR - STN" }, { { at = "HMR", kind = "army" } }) })
	eq(#rep.builds, 1)
	eq(rep.builds[1].auto, false)
	eq(rep.resolution.results.HMR.order.type, "hold")
	eq(g.units.HMR.faction, "VEL")
end)

test("blitz: a supported attack dislodges a fresh build", function()
	local g = buildScene()
	local rep = Blitz.resolveRound(g, {
		VEL = sub({}, { { at = "HMR", kind = "army" } }),
		SUN = sub({ "STN - HMR", "PIN S STN - HMR" }),
	})
	eq(rep.resolution.dislodged.HMR.by, "STN")
	eq(g.stage, "retreats")
	eq(g.units.HMR.faction, "SUN")
end)

test("blitz: other units can support a fresh build in the same round", function()
	local g = buildScene()
	local rep = Blitz.resolveRound(g, {
		VEL = sub({ "FRG S HMR" }, { { at = "HMR", kind = "army" } }),
		SUN = sub({ "STN - HMR", "PIN S STN - HMR" }),
	})
	eq(rep.resolution.dislodged.HMR, nil)
	local b = rep.resolution.explain.battles.HMR
	eq(b.outcome, "held")
	eq(b.defender.strength, 2)
	eq(table.concat(b.defender.supports, ","), "FRG")
	eq(g.units.HMR.faction, "VEL")
end)

test("blitz: missed builds land as armies in free homes; a home your unit leaves isn't free", function()
	-- VEL: 5 strongholds, 2 units (one standing on home FRG) -> 3 builds, but only VHA and HMR are free
	local g = blitzGame({ FRG = "VEL A", WOL = "VEL A" }, { VHA = "VEL", FRG = "VEL", HMR = "VEL", WOL = "VEL", BRP = "VEL" }, { buildAnywhere = false })
	local rep = Blitz.resolveRound(g, { VEL = sub({ "FRG - STN" }) })
	eq(#rep.builds, 2)
	assert(rep.builds[1].auto and rep.builds[2].auto)
	eq(g.units.HMR.kind, "army")
	eq(g.units.VHA.kind, "army")
	eq(rep.lostBuilds.VEL, 1)
	eq(g.units.STN.faction, "VEL", "the leaving unit still moves")
end)

test("blitz: build rules (owned, empty, home, coast for fleets, capped) and build-anywhere", function()
	eq(Blitz.newGame(map, { units = {}, owners = {} }).config.buildAnywhere, true, "build-anywhere is the default")
	local g = blitzGame({ FRG = "VEL A" }, { VHA = "VEL", FRG = "VEL", HMR = "VEL", WOL = "VEL" }, { buildAnywhere = false })
	eq(Blitz.allowance(g).VEL, 3)
	eq(table.concat(Blitz.buildSites(g, "VEL"), ","), "HMR,VHA")
	local ok1 = Blitz.validBuilds(g, "VEL", {
		{ at = "HMR", kind = "fleet" }, -- inland fleet
		{ at = "WOL", kind = "army" }, -- not a home
		{ at = "FRG", kind = "army" }, -- occupied
		{ at = "SUP", kind = "army" }, -- not owned
		{ at = "VHA", kind = "fleet" },
		{ at = "VHA", kind = "army" }, -- duplicate site
	})
	eq(#ok1, 1)
	eq(ok1[1].at, "VHA")
	local any = blitzGame({ FRG = "VEL A" }, { VHA = "VEL", FRG = "VEL", HMR = "VEL", WOL = "VEL" }, { buildAnywhere = true })
	eq(table.concat(Blitz.buildSites(any, "VEL"), ","), "HMR,VHA,WOL")
	local capped = Blitz.validBuilds(any, "VEL", {
		{ at = "WOL", kind = "fleet" }, { at = "VHA", kind = "army" }, { at = "HMR", kind = "army" }, { at = "VHA", kind = "fleet" },
	})
	eq(#capped, 3)
end)

test("blitz: disbands use the player's picks, then the units farthest from home", function()
	-- VEL: 1 stronghold, 4 units -> 3 disbands; picks HMR, then the farthest two go
	local g = blitzGame({ HMR = "VEL A", FRG = "VEL A", MIR = "VEL A", ASH = "VEL A" }, { VHA = "VEL" })
	eq(Blitz.allowance(g).VEL, -3)
	local rep = Blitz.resolveRound(g, { VEL = sub({ "MIR - MOR", "HMR - STN" }, nil, { "HMR" }) })
	eq(#rep.disbands, 3)
	eq(rep.disbands[1].at, "HMR")
	eq(rep.disbands[1].auto, false)
	local gone = {}
	for _, d in rep.disbands do
		gone[d.at] = true
	end
	assert(gone.MIR and gone.ASH, "the two units farthest from home go")
	eq(g.units.STN, nil, "a disbanded unit's order is dropped")
	eq(g.units.MOR, nil)
	eq(g.units.FRG.faction, "VEL")
end)

test("blitz: a player can disband any of their units in any round", function()
	local g = buildScene()
	local rep = Blitz.resolveRound(g, {
		VEL = sub({ "WOL - STN" }, nil, { "WOL", "STN" }), -- STN is SUN's: ignored
	})
	eq(#rep.disbands, 1)
	eq(rep.disbands[1].at, "WOL")
	eq(rep.disbands[1].auto, false)
	eq(g.units.WOL, nil)
	eq(g.units.STN.faction, "SUN", "the disbanded unit's move is dropped")
	eq(#rep.builds, 1, "the owed build is still placed")
end)

test("blitz: ferries only through your own fleets, along a full chain", function()
	local g = blitzGame(
		{ VHA = "VEL A", NGS = "VEL F", HDP = "VEL F", WOL = "KES A" },
		{ VHA = "VEL", FRG = "VEL", HMR = "VEL", KES = "KES" }
	)
	local rep = Blitz.resolveRound(g, {
		VEL = sub({ "VHA - HOL", "NGS F VHA - HOL", "HDP F VHA - HOL" }),
		KES = sub({ "WOL - FRG" }),
	})
	eq(rep.resolution.moved.VHA, "HOL")
	-- a VEL fleet cannot carry a KES army
	local g2 = blitzGame({ WOL = "KES A", NGS = "VEL F" }, { KES = "KES", VHA = "VEL" })
	local rep2 = Blitz.resolveRound(g2, {
		KES = sub({ "WOL - FRG" }),
		VEL = sub({ "NGS F WOL - FRG" }),
	})
	eq(rep2.resolution.results.NGS.order.type, "hold")
	eq(rep2.resolution.results.WOL.order.type, "hold")
	eq(g2.units.WOL.faction, "KES")
end)

test("blitz: retreats use the player's choice, else a random legal one, else disband", function()
	local g = blitzGame(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A", DUN = "SUN F", MIR = "SUN A", MOR = "VEL A", TAB = "VEL A" },
		{ SUP = "SUN", AMB = "SUN", DUN = "SUN", VHA = "VEL", FRG = "VEL", HMR = "VEL", WOL = "VEL" }
	)
	local rep = Blitz.resolveRound(g, {
		VEL = sub({ "HMR - STN", "FRG S HMR - STN", "MOR - MIR", "TAB S MOR - MIR" }),
	})
	eq(g.stage, "retreats")
	local need = Blitz.retreatsNeeded(g)
	eq(table.concat(need.STN, ","), "AMB,BRP,SUP")
	-- no choice for STN -> rng picks option 2 (BRP); MIR's only exits are blocked or taken
	local fin = Blitz.finishRound(g, { STN = "HMR" }, function(n)
		return math.min(2, n)
	end)
	local byFrom = {}
	for _, e in fin.retreats do
		byFrom[e.from] = e
	end
	eq(byFrom.STN.to, "BRP")
	eq(byFrom.STN.random, true)
	eq(byFrom.MIR.to, nil, "MIR has nowhere to go and disbands")
	eq(g.units.MIR.faction, "VEL")
	eq(g.units.BRP.faction, "SUN")
	eq(g.stage, "orders")
	eq(g.round, 2)
	local g3 = blitzGame({ HMR = "VEL A", FRG = "VEL A", STN = "SUN A" }, { VHA = "VEL", FRG = "VEL", HMR = "VEL", SUP = "SUN" })
	Blitz.resolveRound(g3, { VEL = sub({ "HMR - STN", "FRG S HMR - STN" }) })
	local fin3 = Blitz.finishRound(g3, { STN = "SUP" })
	eq(fin3.retreats[1].to, "SUP")
	eq(fin3.retreats[1].random, false)
end)

test("blitz: strongholds change hands every round", function()
	local g = blitzGame({ VHA = "VEL F", HMR = "VEL A" }, { VHA = "VEL", HMR = "VEL" })
	Blitz.resolveRound(g, { VEL = sub({ "HMR - PIN", "VHA - WOL" }) })
	local rep = Blitz.finishRound(g)
	eq(g.owners.WOL, "VEL")
	eq(rep.captured.WOL.to, "VEL")
	eq(rep.captured.WOL.from, nil)
	eq(Blitz.strongholdCounts(g).VEL, 3)
end)

local function quietGame(config)
	-- all four Emberreach powers alive; VEL leads with an extra stronghold
	local s = Map.initialState(map)
	s.owners.WOL = "VEL"
	s.units.WOL = { faction = "VEL", kind = "army" }
	return Blitz.newGame(map, s, config)
end

test("blitz: the game ends when a majority of survivors is on peace; most strongholds wins", function()
	local g = quietGame()
	Blitz.setPeace(g, "SUN", true)
	Blitz.setPeace(g, "TAR", true)
	Blitz.resolveRound(g, {})
	Blitz.finishRound(g)
	eq(g.over, false, "2 of 4 is not a majority")
	Blitz.setPeace(g, "KES", true)
	Blitz.resolveRound(g, {})
	Blitz.finishRound(g)
	eq(g.over, true)
	eq(g.endReason, "peace")
	eq(table.concat(g.winners, ","), "VEL")
	eq(g.round, 2)
end)

test("blitz: eliminated players' switches don't count", function()
	-- KES has nothing left; SUN on peace is 1 of 3 survivors
	local g = blitzGame(
		{ VHA = "VEL F", SUP = "SUN A", TAB = "TAR A" },
		{ VHA = "VEL", SUP = "SUN", TAB = "TAR" }
	)
	Blitz.setPeace(g, "KES", true)
	Blitz.setPeace(g, "SUN", true)
	eq(Blitz.peaceMajority(g), false)
	Blitz.setPeace(g, "TAR", true)
	eq(Blitz.peaceMajority(g), true)
end)

test("blitz: after the last round the most strongholds wins, and ties share", function()
	local g = Blitz.newGame(map, Map.initialState(map), { maxRounds = 2 })
	eq(Blitz.isFinalRound(g), false)
	Blitz.resolveRound(g, {})
	Blitz.finishRound(g)
	eq(Blitz.isFinalRound(g), true)
	Blitz.resolveRound(g, {})
	Blitz.finishRound(g)
	eq(g.over, true)
	eq(g.endReason, "rounds")
	eq(table.concat(g.winners, ","), "VEL,SUN,TAR,KES")
	eq(#g.history, 2)
end)

test("blitz: last player standing wins", function()
	local g = blitzGame({ HMR = "VEL A", FRG = "VEL A", STN = "SUN A" }, { HMR = "VEL", FRG = "VEL", SUP = "SUN" })
	Blitz.resolveRound(g, { VEL = sub({ "HMR - STN", "FRG S HMR - STN" }) })
	Blitz.finishRound(g, {}, function()
		return 1
	end)
	eq(g.units.AMB.faction, "SUN", "SUN's army retreated, so SUN survives")
	eq(g.over, false)
	-- SUN with no strongholds must disband its last unit, leaving VEL alone
	local g2 = blitzGame({ HMR = "VEL A", FRG = "VEL A", STN = "SUN A" }, { HMR = "VEL", FRG = "VEL" })
	local rep2 = Blitz.resolveRound(g2, {})
	eq(rep2.disbands[1].at, "STN")
	Blitz.finishRound(g2)
	eq(g2.over, true)
	eq(g2.endReason, "last standing")
	eq(table.concat(g2.winners, ","), "VEL")
end)

test("blitz clock: everyone ready starts a countdown; changing orders cancels it", function()
	local c = Blitz.newClock(100, 300, 5)
	local active = { "VEL", "SUN" }
	Blitz.setReady(c, "VEL", true, 110, active)
	eq(c.endsAt, 400)
	Blitz.setReady(c, "SUN", true, 120, active)
	eq(c.endsAt, 125)
	eq(Blitz.clockDone(c, 124), false)
	Blitz.ordersChanged(c, "VEL", 122, active)
	eq(c.endsAt, 400)
	eq(c.ready.VEL, nil)
	eq(Blitz.clockDone(c, 400), true)
	local late = Blitz.newClock(0, 10, 5)
	Blitz.setReady(late, "VEL", true, 8, { "VEL" })
	eq(late.endsAt, 10, "countdown never runs past the deadline")
end)

test("blitz: a 10-round Europe game with random moves runs to the end", function()
	math.randomseed(7)
	local g = Blitz.newGame(europe, Map.initialState(europe))
	while not g.over do
		local subs = {}
		for at, u in g.units do
			local adj = if u.kind == "army" then europe.armyAdj[at] else europe.fleetAdj[at]
			local opts = {}
			for to in adj do
				table.insert(opts, to)
			end
			table.sort(opts)
			subs[u.faction] = subs[u.faction] or { orders = {}, builds = {} }
			table.insert(subs[u.faction].orders, { unit = at, type = "move", to = opts[math.random(#opts)] })
		end
		Blitz.resolveRound(g, subs)
		Blitz.finishRound(g)
		for at in g.units do
			assert(europe.provinces[at], at)
		end
	end
	eq(g.endReason, "rounds")
	eq(#g.history, 10)
	assert(#g.winners >= 1)
end)

-- Drag-to-order --------------------------------------------------------------------------
local function orderOf(b, at)
	local o = b.orders[at]
	if o == nil then
		return nil
	end
	return o.type .. " " .. tostring(o.target or "") .. ">" .. tostring(o.to or "")
end

test("drag: drop on itself holds, on an empty neighbour moves", function()
	local b = OrderBuilder.new(map, board({ HMR = "VEL A", FRG = "VEL A" }), "VEL")
	assert(b:drop("HMR", "HMR"))
	eq(orderOf(b, "HMR"), "hold >")
	assert(b:drop("HMR", "STN"))
	eq(orderOf(b, "HMR"), "move >STN")
end)

test("drag: dropping where your unit attacks supports it; on your holding unit supports the hold", function()
	local b = OrderBuilder.new(map, board({ HMR = "VEL A", FRG = "VEL A", VHA = "VEL F" }), "VEL")
	b:drop("HMR", "STN")
	assert(b:drop("FRG", "STN"))
	eq(orderOf(b, "FRG"), "support HMR>STN")
	assert(b:drop("VHA", "FRG"))
	eq(orderOf(b, "VHA"), "support FRG>")
end)

test("drag: dropping on your unit that is leaving follows it in", function()
	local b = OrderBuilder.new(map, board({ HMR = "VEL A", VHA = "VEL A" }), "VEL")
	b:drop("HMR", "STN")
	assert(b:drop("VHA", "HMR"))
	eq(orderOf(b, "VHA"), "move >HMR")
end)

test("drag: attack or support? one choice per nation, not per unit", function()
	-- SUN holds Stonereach; two TAR armies and another SUN army could also move in
	local b = OrderBuilder.new(map, board({ HMR = "VEL A", STN = "SUN A", BRP = "TAR A", SUP = "TAR A", AMB = "SUN A" }), "VEL")
	eq(b:drop("HMR", "STN"), false)
	eq(#b.choices, 3)
	local sun = (map.factions :: any).SUN.name
	local tar = (map.factions :: any).TAR.name
	eq(b.choices[1].label, "Attack")
	eq(b.choices[2].label, "Support " .. sun .. "'s defense")
	eq(b.choices[2].faction, "SUN")
	eq(b.choices[3].label, "Support a " .. tar .. " attack")
	eq(b.choices[3].faction, "TAR")
	assert(b:choose(3))
	eq(orderOf(b, "HMR"), "support >STN")
	eq(b.orders.HMR.faction, "TAR")
	eq(b.choices, nil)
	-- an enemy unit alone in the target, with nobody else around, is just attacked
	local c = OrderBuilder.new(map, board({ HMR = "VEL A", PIN = "SUN A" }), "VEL")
	assert(c:drop("HMR", "PIN"))
	eq(orderOf(c, "HMR"), "move >PIN")
end)

test("support a nation's attack backs whichever of its units moves in", function()
	local units = board({ HMR = "VEL A", STN = "SUN A", BRP = "TAR A", SUP = "TAR A" })
	local list = orders({ "BRP - STN", "SUP H" })
	table.insert(list, { unit = "HMR", type = "support", to = "STN", faction = "TAR" })
	local res = Adj.resolve(map, units, list)
	eq(res.dislodged.STN.by, "BRP")
	eq(res.results.HMR.order.target, "BRP")
	-- the same order with SUP moving instead backs SUP
	local res2 = Adj.resolve(map, board({ HMR = "VEL A", STN = "SUN A", BRP = "TAR A", SUP = "TAR A" }),
		(function()
			local l = orders({ "SUP - STN", "BRP H" })
			table.insert(l, { unit = "HMR", type = "support", to = "STN", faction = "TAR" })
			return l
		end)())
	eq(res2.dislodged.STN.by, "SUP")
	-- with no TAR move into Stonereach the support is void and the unit holds
	local l3 = orders({ "BRP H" })
	table.insert(l3, { unit = "HMR", type = "support", to = "STN", faction = "TAR" })
	local res3 = Adj.resolve(map, board({ HMR = "VEL A", STN = "SUN A", BRP = "TAR A" }), l3)
	eq(res3.results.HMR.order.type, "hold")
	eq(res3.dislodged.STN, nil)
end)

test("drag: a ferry across a chain of your own fleets", function()
	local b = OrderBuilder.new(map, board({ VHA = "VEL A", NGS = "VEL F", HDP = "VEL F" }), "VEL")
	b:drop("HDP", "SGS")
	assert(b:drop("VHA", "HOL"))
	eq(orderOf(b, "VHA"), "move >HOL")
	assert(b.orders.VHA.viaFerry)
	eq(orderOf(b, "NGS"), "ferry VHA>HOL")
	eq(orderOf(b, "HDP"), "ferry VHA>HOL")
	assert(string.find(b.message, (map.provinces.HDP :: any).name .. " dropped its old order", 1, true), b.message)
	local r = Adj.resolve(map, b.units, b:list(), { ownFerriesOnly = true })
	eq(r.moved.VHA, "HOL")
	local c = OrderBuilder.new(map, board({ VHA = "VEL A", NGS = "KES F", HDP = "VEL F" }), "VEL")
	eq(c:drop("VHA", "HOL"), false)
	eq(c.message, "No chain of your fleets reaches " .. (map.provinces.HOL :: any).name .. ".")
end)

test("builder: builds, disbands and the payload", function()
	local b = OrderBuilder.new(map, board({ FRG = "VEL A", HOL = "VEL A" }), "VEL")
	local sites = { "HMR", "VHA" }
	eq(b:toggleBuild("HMR", "fleet", sites, 2), false, "no fleets inland")
	assert(b:toggleBuild("HMR", "army", sites, 2))
	eq(b:toggleBuild("WOL", "army", sites, 2), false, "not a site")
	assert(b:toggleBuild("VHA", "fleet", sites, 2))
	assert(b:toggleBuild("HMR", "army", sites, 2), "second tap removes it")
	assert(b:toggleDisband("HOL", 1))
	eq(b:toggleDisband("FRG", 1), false, "only one needed")
	b:drop("FRG", "STN")
	local p = b:payload()
	eq(#p.builds, 1)
	eq(p.builds[1].at, "VHA")
	eq(p.builds[1].kind, "fleet")
	eq(table.concat(p.disbands, ","), "HOL")
	eq(#p.orders, 1)
end)

test("drag: drop targets include neighbours and coasts across your own fleets", function()
	local b = OrderBuilder.new(map, board({ VHA = "VEL A", NGS = "VEL F", HDP = "VEL F", EGS = "KES F" }), "VEL")
	local t = b:dropTargets("VHA")
	assert(t.VHA and t.WOL and t.FRG and t.PIN and t.HMR, "itself and neighbours")
	assert(t.HOL and t.BRP, "coasts along the chain")
	eq(t.SUP, nil, "not through another player's fleet")
	eq(t.NGS, nil, "armies can't stop at sea")
	eq(next(b:dropTargets("EGS")), nil, "not your unit")
end)

-- Narrated playback ------------------------------------------------------------------------
local Narrate = require("../src/shared/Core/Narrate")

test("narrate: builds first, then the battle with its supports and strength chip", function()
	local g = buildScene()
	local rep = Blitz.resolveRound(g, {
		VEL = sub({ "FRG S HMR" }, { { at = "HMR", kind = "army" } }),
		SUN = sub({ "STN - HMR", "PIN S STN - HMR" }),
	})
	local scenes = Narrate.scenes(map, rep)
	eq(scenes[1].kind, "build")
	eq(scenes[1].text, "Vellmark builds an army in Highmoor.")
	local battle
	for _, sc in scenes do
		if sc.kind == "battle" then
			battle = sc
		end
	end
	eq(battle.text, "Vellmark holds Highmoor against Sunhold, supported from Frostgate.")
	eq(battle.chip, "2 vs 2")
end)

test("narrate: the replay estimate counts every scene, so the clock can wait for it", function()
	local g = buildScene()
	local rep = Blitz.resolveRound(g, {
		VEL = sub({ "FRG S HMR" }, { { at = "HMR", kind = "army" } }),
		SUN = sub({ "STN - HMR", "PIN S STN - HMR" }),
	})
	local scenes = Narrate.scenes(map, rep)
	local secs = Narrate.playbackSeconds(map, rep)
	assert(secs >= Narrate.PACE.intro + #scenes * (Narrate.PACE.arrive + Narrate.PACE.other) - 1e-6, "too short: " .. secs)
	assert(secs <= 75, "capped")
end)

test("narrate: cut supports come before battles and name who cut them", function()
	local r = run(
		{ HMR = "VEL A", FRG = "VEL A", STN = "SUN A", BRP = "SUN A" },
		{ "HMR - STN", "FRG S HMR - STN", "BRP - FRG" }
	)
	local scenes = Narrate.scenes(map, { builds = {}, disbands = {}, resolution = r })
	eq(scenes[1].kind, "cut")
	eq(scenes[1].text, "Vellmark tries to support the move from Highmoor into Stonereach from Frostgate, but Sunhold's attack from Brightpass cuts the support.")
end)

test("narrate: a dislodge, and dependent fights in order", function()
	local r = run({ HMR = "VEL A", FRG = "VEL A", STN = "SUN A" }, { "HMR - STN", "FRG S HMR - STN" })
	local scenes = Narrate.scenes(map, { resolution = r })
	eq(scenes[1].text, "The Vellmark army from Highmoor takes Stonereach from Sunhold, supported from Frostgate.")
	eq(scenes[1].chip, "2 vs 1")
	-- HMR's defender tried to move to STN, so the STN fight is shown first
	local d = run({ VHA = "VEL A", HMR = "SUN A", STN = "TAR A" }, { "VHA - HMR", "HMR - STN" })
	local sc = Narrate.scenes(map, { resolution = d })
	eq(sc[1].focus[1], "STN")
	eq(sc[2].focus[1], "HMR")
end)


-- Balance card, bots and the Fivefold blitz map ---------------------------------------------
local Balance = require("../src/shared/Core/Balance")
local Bot = require("../src/shared/Core/Bot")
local fivefoldDef = require("../src/shared/Maps/Fivefold")
local fivefold = Map.build(fivefoldDef)
local fivefoldGeo = require("../src/shared/Maps/FivefoldGeometry")

test("balance: the Emberreach card counts its board", function()
	local card = Balance.card(map)
	eq(card.provinces, 26)
	eq(card.strongholds, 17)
	eq(card.neutrals, 5)
	eq(card.hinge, nil) -- every faction has 3 homes
	for _, p in card.powers do
		eq(#p.homes, 3, p.id)
		eq(#p.touching, 0, p.id)
	end
end)

test("balance: every Fivefold neutral stronghold is a race between two or more powers", function()
	-- Openings should force a talk or a guess: two or more powers reach each neutral fort in
	-- the same number of moves. Only the backyards (out of the way, so taking one costs
	-- tempo away from the front) may belong to one power.
	local backyards = { SOL = true, KRK = true }
	local card = Balance.card(fivefold)
	for _, nr in card.neutralReach do
		if not backyards[nr.id] then
			assert(#nr.nearest >= 2, fivefold.provinces[nr.id].name .. " goes to one power first")
		end
	end
end)

test("balance: every Fivefold power keeps its own character", function()
	local card = Balance.card(fivefold)
	eq(card.hinge, "MER")
	assert(#card.triangles >= 2, "triangles " .. #card.triangles)
	local homes = {}
	for id, p in fivefold.provinces do
		if p.home then
			homes[p.home] = homes[p.home] or {}
			table.insert(homes[p.home], id)
		end
	end
	-- Norhaven is an island: no army walks from its homes to the mainland.
	local seen, stack = { [homes.NOR[1]] = true }, { homes.NOR[1] }
	while #stack > 0 do
		local at = table.remove(stack)
		for to in fivefold.armyAdj[at] do
			if not seen[to] then
				seen[to] = true
				table.insert(stack, to)
			end
		end
	end
	for id in seen do
		assert(fivefold.provinces[id].home == "NOR" or id == "KRK" or id == "FEL", id .. " joins the island to the mainland")
	end
	-- Volskaya is landlocked: no home touches the sea.
	for _, id in homes.VOL do
		eq(fivefold.provinces[id].kind, "land", id)
	end
	-- Meridia spans the east: its homes face two different seas.
	local seas = {}
	for _, id in homes.MER do
		for to in fivefold.fleetAdj[id] do
			if fivefold.provinces[to].kind == "sea" then
				seas[to] = true
			end
		end
	end
	local n = 0
	for _ in seas do
		n += 1
	end
	assert(n >= 2, "Meridia faces " .. n .. " seas")
	-- Zahrani is the safe corner: at most one enemy unit reaches a home in 2 moves.
	for _, row in card.powers do
		if row.id == "ZAH" then
			assert(row.exposureYear <= 1, "Zahrani exposure " .. row.exposureYear)
		end
	end
end)

test("fivefold: 5 powers, the hinge with 4 homes and 4 units, units on legal homes", function()
	eq(#fivefoldDef.factions, 5)
	local s = Map.initialState(fivefold)
	local per = {}
	for at, u in s.units do
		per[u.faction] = (per[u.faction] or 0) + 1
		assert(Map.canOccupy(fivefold, u.kind, at), at .. " cannot hold a " .. u.kind)
		eq(fivefold.provinces[at].home, u.faction, at)
	end
	eq(per.MER, 4)
	for _, f in { "NOR", "AUR", "ZAH", "VOL" } do
		eq(per[f], 3, f)
	end
	local seas = 0
	for id, p in fivefold.provinces do
		if p.kind == "sea" then
			seas += 1
		end
		assert(next(fivefold.armyAdj[id]) or next(fivefold.fleetAdj[id]), id .. " isolated")
		assert(fivefoldGeo[id] and #fivefoldGeo[id].tris >= 6, id .. " has no shape")
	end
	assert(seas >= 10 and seas <= 13, "seas " .. seas)
end)

test("fivefold: no corner touches; provinces that meet share a real border", function()
	-- Hash every outline vertex to a 1-stud grid. Two provinces with vertices in the same
	-- cell are touching there, so they must be neighbours (an army or fleet edge).
	local grid: { [string]: { [string]: boolean } } = {}
	for id in fivefold.provinces do
		for _, ring in fivefoldGeo[id].rings do
			for i = 1, #ring, 2 do
				local key = ring[i] .. "," .. ring[i + 1]
				grid[key] = grid[key] or {}
				grid[key][id] = true
			end
		end
	end
	local bad = {}
	for key, ids in grid do
		for a in ids do
			for b in ids do
				if a < b and not (fivefold.armyAdj[a][b] or fivefold.fleetAdj[a][b]) then
					bad[a .. "-" .. b] = true
				end
			end
		end
	end
	local list = {}
	for k in bad do
		table.insert(list, k)
	end
	table.sort(list)
	eq(#list, 0, "corner touches: " .. table.concat(list, ", "))
	assert(#fivefoldGeo._mountains <= 2, "massifs " .. #fivefoldGeo._mountains)
end)

test("fivefold: armies never touch sea, fleets never touch inland", function()
	for id, p in fivefold.provinces do
		for to in fivefold.armyAdj[id] do
			assert(p.kind ~= "sea" and fivefold.provinces[to].kind ~= "sea", id .. "-" .. to)
		end
		for to in fivefold.fleetAdj[id] do
			assert(p.kind ~= "land" and fivefold.provinces[to].kind ~= "land", id .. "-" .. to)
		end
	end
end)

test("bot: a full 5-bot blitz game on the Fivefold ends with winners", function()
	local r = Bot.playGame(fivefold, Map.initialState(fivefold), 42)
	eq(r.rounds, 10)
	assert(#r.winners >= 1)
	local total = 0
	for _, c in r.strongholds do
		total += c
	end
	assert(total <= 27)
end)

test("bot: the same seed replays the same game", function()
	local a = Bot.playGame(fivefold, Map.initialState(fivefold), 7)
	local b = Bot.playGame(fivefold, Map.initialState(fivefold), 7)
	for f, c in a.strongholds do
		eq(b.strongholds[f], c, f)
	end
end)

test("bot: orders only use the bot's own units and ferries use its own fleets", function()
	local Blitz = require("../src/shared/Core/Blitz")
	local game = Blitz.newGame(fivefold, Map.initialState(fivefold))
	local rng = Bot.rng(3)
	for _ = 1, 4 do
		local subs = {}
		for _, f in Blitz.survivors(game) do
			subs[f] = Bot.submission(game, f, rng)
			for _, o in subs[f].orders do
				eq(game.units[o.unit].faction, f, o.unit)
				if o.type == "ferry" then
					eq(game.units[o.unit].kind, "fleet", o.unit)
				end
			end
		end
		Blitz.resolveRound(game, subs)
		Blitz.finishRound(game, nil, rng)
	end
end)

test("bot: partners never move on each other's units or strongholds", function()
	local Blitz = require("../src/shared/Core/Blitz")
	local game = Blitz.newGame(fivefold, Map.initialState(fivefold))
	local rng = Bot.rng(5)
	local rel = Bot.newRelations(fivefold, rng)
	for f, set in rel.allies do
		for g in set do
			rel.allies[f][g], rel.allies[g][f] = nil, nil
		end
	end
	rel.allies.NOR.AUR, rel.allies.AUR.NOR = true, true
	for _ = 1, 6 do
		local subs = {}
		for _, f in Blitz.survivors(game) do
			subs[f] = Bot.submission(game, f, rng, nil, rel, {})
		end
		for _, pair in { { "NOR", "AUR" }, { "AUR", "NOR" } } do
			for _, o in (subs[pair[1]] and subs[pair[1]].orders) or {} do
				if o.type == "move" then
					local occ = game.units[o.to]
					assert(not (occ and occ.faction == pair[2]), pair[1] .. " moved on a partner unit at " .. o.to)
					assert(game.owners[o.to] ~= pair[2], pair[1] .. " moved on a partner stronghold " .. o.to)
				end
			end
		end
		Blitz.resolveRound(game, subs)
		Blitz.finishRound(game, nil, rng)
	end
end)

test("bot: attacking a power makes it an enemy and breaks a pact", function()
	local Blitz = require("../src/shared/Core/Blitz")
	local game = Blitz.newGame(fivefold, Map.initialState(fivefold))
	local rng = Bot.rng(9)
	local rel = Bot.newRelations(fivefold, rng)
	rel.allies.VOL.MER, rel.allies.MER.VOL = true, true
	local before = { units = game.units, owners = game.owners }
	Blitz.resolveRound(game, { VOL = { orders = { { unit = "VOL", type = "move", to = "EGT" } } } })
	Blitz.finishRound(game, nil, rng)
	Bot.updateRelations(rel, game, rng, { VOL = { { unit = "VOL", type = "move", to = "EGT" } } }, before)
	eq(rel.allies.VOL.MER, nil)
	eq(rel.enemies.MER.VOL, true)
end)

test("blitz: two moves per year changes owners and builds only once a year", function()
	local Blitz = require("../src/shared/Core/Blitz")
	local game = Blitz.newGame(fivefold, Map.initialState(fivefold), { movesPerYear = 2 })
	local start = table.clone(game.owners)
	local rng = Bot.rng(4)
	local subs = {}
	for _, f in Blitz.survivors(game) do
		subs[f] = Bot.submission(game, f, rng)
	end
	Blitz.resolveRound(game, subs)
	Blitz.finishRound(game, nil, rng)
	for at, f in start do
		eq(game.owners[at], f, at)
	end
	local n = 0
	for at in game.owners do
		n += 1
	end
	local m = 0
	for at in start do
		m += 1
	end
	eq(n, m)
	eq(next(Blitz.allowance(game)), nil)
end)

test("bot: batches run with diplomacy switched off", function()
	local off = table.clone(Bot.defaultDiplomacy)
	off.enabled = false
	local r = Bot.batch(fivefold, Map.initialState(fivefold), 20, 3, { diplomacy = off })
	eq(r.games, 20)
end)

test("bot: 300 Fivefold games keep every power between 5% and 40% wins", function()
	local r = Bot.batch(fivefold, Map.initialState(fivefold), 300, 11)
	for _, f in r.powers do
		assert(r.wins[f] >= 0.05 and r.wins[f] <= 0.40, f .. " won " .. r.wins[f])
	end
end)

test("bot: every Fivefold region sees units in at least 15% of games", function()
	local r = Bot.batch(fivefold, Map.initialState(fivefold), 300, 11)
	local unused = Bot.unusedRegions(r)
	eq(#unused, 0, "rarely used: " .. table.concat(unused, ", "))
	for id in fivefold.provinces do
		assert(r.usage[id] ~= nil, id)
	end
end)

local Pacts = require("../src/shared/Core/Pacts")

test("pacts: attacking a peace partner's unit or fort is a betrayal", function()
	local cards = { { id = 1, from = "VEL", to = "SUN", template = "peace" } }
	local units = { HMR = { faction = "VEL", kind = "army" }, STN = { faction = "SUN", kind = "army" } }
	eq(#Pacts.checkBetrayals(cards, units, {}, { { unit = "HMR", type = "move", to = "PIN" } }), 0)
	local b = Pacts.checkBetrayals(cards, units, { MOR = "SUN" }, { { unit = "HMR", type = "move", to = "MOR" } })
	eq(#b, 1)
	eq(b[1].by, "VEL")
	eq(b[1].against, "SUN")
	eq(b[1].kind, "peace")
end)

test("pacts: supporting an attack on your ally counts; stay-out binds the one who accepted", function()
	local units = { HMR = { faction = "VEL", kind = "army" }, STN = { faction = "SUN", kind = "army" }, BRP = { faction = "TAR", kind = "army" } }
	local ally = { { id = 2, from = "SUN", to = "VEL", template = "ally", arg = "KES" } }
	eq(#Pacts.checkBetrayals(ally, units, {}, { { unit = "HMR", type = "support", target = "BRP", to = "STN" } }), 1)
	local keep = { { id = 3, from = "SUN", to = "VEL", template = "keepout", arg = "PIN" } }
	eq(#Pacts.checkBetrayals(keep, units, {}, { { unit = "HMR", type = "move", to = "PIN" } }), 1)
	eq(#Pacts.checkBetrayals(keep, units, {}, { { unit = "STN", type = "move", to = "PIN" } }), 0)
	-- one card breaks once, however many orders hit it
	local cards = { { id = 4, from = "VEL", to = "SUN", template = "peace" } }
	eq(#Pacts.checkBetrayals(cards, units, {}, { { unit = "HMR", type = "move", to = "STN" }, { unit = "HMR", type = "support", target = "BRP", to = "STN" } }), 1)
end)

test("narrate: a broken pact gets its own scene", function()
	local d = run({ VHA = "VEL A" }, { "VHA - HMR" })
	local sc = Narrate.scenes(map, { resolution = d, betrayals = { { by = "VEL", against = "SUN", kind = "peace", at = "HMR", pact = 1 } } })
	local found = false
	for _, x in sc do
		if x.kind == "betrayal" then
			found = true
			assert(string.find(x.text, "broke the peace"), x.text)
		end
	end
	assert(found)
end)

local Recap = require("../src/shared/Core/Recap")

test("recap: frames per round, headline moments, comeback and timelapse caption", function()
	local init = Map.initialState(map)
	local rec = Recap.new(map, init.owners, init.units)
	eq(#rec.frames, 1)
	eq(rec.frames[1].counts.VEL, 3)
	-- round 1: quiet
	Recap.addRound(rec, map, 1, { captured = {} }, init.owners, init.units)
	-- round 2: Velmar takes Tarrow's three homes (home-fort lines + a big round + new leader)
	local o2 = table.clone(init.owners)
	o2.GRH, o2.TAB, o2.REM = "VEL", "VEL", "VEL"
	local u2 = table.clone(init.units)
	u2.GRH, u2.TAB, u2.REM = { faction = "VEL", kind = "army" }, { faction = "VEL", kind = "army" }, { faction = "VEL", kind = "fleet" }
	Recap.addRound(rec, map, 2, { captured = { GRH = { from = "TAR", to = "VEL" }, TAB = { from = "TAR", to = "VEL" }, REM = { from = "TAR", to = "VEL" } },
		betrayals = { { by = "VEL", against = "TAR", kind = "alliance", at = "GRH" } } }, o2, u2)
	eq(#rec.frames, 3)
	eq(rec.frames[3].counts.VEL, 6)
	eq(rec.frames[3].counts.TAR, nil)
	local lines = Recap.finish(rec, map, { "VEL" })
	assert(#lines >= 3 and #lines <= 5, #lines)
	local all = table.concat(lines, "\n")
	assert(string.find(all, "wiped off the map"), all) -- Tarrow has no forts or units left
	assert(string.find(all, "seizes 3 forts"), all)
	assert(string.find(all, "turns on its ally"), all)
	assert(not string.find(all, "%u%u%u"), "no three-letter ids: " .. all)
	-- the round's strongest moment leads its lines
	assert(string.find(lines[1], "wiped off the map"), lines[1])
	assert(rec.frames[3].note ~= nil)
	local pub = Recap.public(rec)
	eq(#pub.frames, 3)
	eq(pub.highlights, rec.highlights)
	assert(Recap.playbackSeconds(pub) > 5)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("tests failed")
end
