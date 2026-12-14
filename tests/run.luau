--!nocheck
-- Run with: luau tests/run.luau   (from the repo root)
local Map = require("../src/shared/Core/Map")
local Adj = require("../src/shared/Core/Adjudicator")
local Phases = require("../src/shared/Core/Phases")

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

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("tests failed")
end
