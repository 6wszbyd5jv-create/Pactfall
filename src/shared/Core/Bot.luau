--!strict
-- Simple no-chat bots for blitz games, and a headless game runner for balance tests.
--
-- A bot is greedy: it grabs strongholds it doesn't own, gangs up with its own units for
-- supported attacks on occupied ones, defends threatened home strongholds, and builds the
-- kind of unit that reaches its next target fastest. It never talks, never sets peace and
-- treats everyone else as an enemy, so a large batch of bot games measures the map's
-- structure (exposure, reach, chokepoints), not diplomacy.

local Blitz: any
if script then
	Blitz = require((script :: any).Parent.Blitz)
else
	Blitz = require("./Blitz")
end

type Adj = { [string]: { [string]: boolean } }
type MapLike = {
	def: { factions: { { id: string } } },
	provinces: { [string]: { kind: string, stronghold: boolean, home: string? } },
	armyAdj: Adj,
	fleetAdj: Adj,
}
type Units = { [string]: { faction: string, kind: string } }
export type Rng = (n: number?) -> number

export type Personality = {
	greed: number, -- weight on taking strongholds
	caution: number, -- weight on defending threatened homes
	noise: number, -- random spread added to every score
	bluff: number, -- chance to try an unsupported attack on an occupied stronghold
}

local Bot = {}

Bot.defaultPersonality = { greed = 1, caution = 1, noise = 2.5, bluff = 0.35 } :: Personality

-- Small deterministic RNG (xorshift32). rng() -> [0, 1), rng(n) -> 1..n.
function Bot.rng(seed: number): Rng
	local s = bit32.bor(math.floor(seed) % 4294967296, 1)
	local function nextFloat(): number
		s = bit32.bxor(s, bit32.lshift(s, 13))
		s = bit32.bxor(s, bit32.rshift(s, 17))
		s = bit32.bxor(s, bit32.lshift(s, 5))
		return s / 4294967296
	end
	return function(n: number?): number
		local f = nextFloat()
		if n then
			return math.floor(f * n) + 1
		end
		return f
	end
end

-- All-pairs move counts per unit kind, cached per map.
local cache: { [any]: { army: { [string]: { [string]: number } }, fleet: { [string]: { [string]: number } } } } =
	setmetatable({}, { __mode = "k" }) :: any

local function bfs(adj: Adj, from: string): { [string]: number }
	local dist = { [from] = 0 }
	local queue = { from }
	local head = 1
	while queue[head] do
		local at = queue[head]
		head += 1
		for to in adj[at] or {} do
			if dist[to] == nil then
				dist[to] = dist[at] + 1
				table.insert(queue, to)
			end
		end
	end
	return dist
end

local function distances(map: MapLike)
	local d = cache[map]
	if d == nil then
		d = { army = {}, fleet = {} }
		for id, p in map.provinces do
			if p.kind ~= "sea" then
				d.army[id] = bfs(map.armyAdj, id)
			end
			if p.kind ~= "land" then
				d.fleet[id] = bfs(map.fleetAdj, id)
			end
		end
		cache[map] = d
	end
	return d
end

local FAR = 30

local function adjOf(map: MapLike, kind: string, at: string): { [string]: boolean }
	return (if kind == "army" then map.armyAdj[at] else map.fleetAdj[at]) or {}
end

-- Enemy units that could move into `at` this round.
local function threat(map: MapLike, units: Units, faction: string, at: string): number
	local n = 0
	for from in map.armyAdj[at] or {} do
		local u = units[from]
		if u and u.faction ~= faction and u.kind == "army" then
			n += 1
		end
	end
	for from in map.fleetAdj[at] or {} do
		local u = units[from]
		if u and u.faction ~= faction and u.kind == "fleet" then
			n += 1
		end
	end
	return n
end

local function sortedKeys<T>(t: { [string]: T }): { string }
	local out = {}
	for k in t do
		table.insert(out, k)
	end
	table.sort(out)
	return out
end

-- One faction's submission for the current round of a blitz game.
function Bot.submission(game: any, faction: string, rng: Rng, personality: Personality?): { orders: { any }, builds: { any }, disbands: { string }? }
	local P = personality or Bot.defaultPersonality
	local map: MapLike = game.map
	local units: Units = game.units
	local owners: { [string]: string } = game.owners
	local dist = distances(map)

	local mine: { string } = {}
	for _, at in sortedKeys(units) do
		if units[at].faction == faction then
			table.insert(mine, at)
		end
	end
	-- Visit units in a random order, so no part of the board gets attention first.
	for k = #mine, 2, -1 do
		local j = rng(k)
		mine[k], mine[j] = mine[j], mine[k]
	end

	-- What we want: strongholds we don't own and aren't standing on.
	local targets: { string } = {}
	for _, id in sortedKeys(map.provinces) do
		local p = map.provinces[id]
		if p.stronghold and owners[id] ~= faction then
			local u = units[id]
			if not (u and u.faction == faction) then
				table.insert(targets, id)
			end
		end
	end
	local function targetValue(at: string): number
		local p = map.provinces[at]
		if not p.stronghold or owners[at] == faction then
			return 0
		end
		local v = if owners[at] == nil then 10 else 9
		if p.home and p.home ~= faction and owners[at] == p.home then
			v += 1 -- taking an enemy home also stops its builds there
		end
		return v * P.greed
	end
	local function nearestTarget(kind: string, from: string, except: string?): number
		local d = (if kind == "army" then dist.army[from] else dist.fleet[from]) or {}
		local best = FAR
		for _, t in targets do
			if t ~= except then
				local v = d[t]
				if v and v < best then
					best = v
				end
			end
		end
		return best
	end

	-- Score every option for every unit.
	type Option = { unit: string, to: string, score: number, ferry: string? }
	local options: { Option } = {}
	for _, at in mine do
		local u = units[at]
		local here = map.provinces[at]
		-- holding
		local holdScore = -1.5 * nearestTarget(u.kind, at)
		if here.stronghold and owners[at] ~= faction then
			holdScore += targetValue(at) -- standing on it captures it at the end of the round
		elseif here.stronghold and owners[at] == faction then
			local t = threat(map, units, faction, at)
			if t > 0 then
				holdScore += (4 + 2 * t) * P.caution
			end
		end
		table.insert(options, { unit = at, to = at, score = holdScore + rng() * P.noise })
		for to in adjOf(map, u.kind, at) do
			local occupant = units[to]
			if not (occupant and occupant.faction == faction) then
				local s = targetValue(to) - 1.5 * nearestTarget(u.kind, to, to)
				if occupant then
					s -= 7 -- needs support, or for the defender to move away
				end
				-- leaving a threatened home empty is risky
				if here.stronghold and owners[at] == faction and here.home == faction then
					s -= 2 * threat(map, units, faction, at) * P.caution
				end
				table.insert(options, { unit = at, to = to, score = s + rng() * P.noise })
			end
		end
		-- ferries: an army on a coast crossing one of our own fleets to a coast it can't walk to
		if u.kind == "army" and here.kind == "coast" then
			for sea in map.fleetAdj[at] or {} do
				local f = units[sea]
				if map.provinces[sea].kind == "sea" and f and f.faction == faction and f.kind == "fleet" then
					for to in map.fleetAdj[sea] do
						local occupant = units[to]
						if to ~= at and map.provinces[to].kind == "coast" and not map.armyAdj[at][to] and not (occupant and occupant.faction == faction) then
							local s = targetValue(to) - 1.5 * nearestTarget("army", to, to) - 1
							if occupant then
								s -= 7
							end
							table.insert(options, { unit = at, to = to, score = s + rng() * P.noise, ferry = sea })
						end
					end
				end
			end
		end
	end

	-- 1. Supported attacks on occupied strongholds we can gang up on.
	local orders: { [string]: any } = {}
	local claimed: { [string]: boolean } = {}
	local attacks: { { to: string, value: number, from: { string } } } = {}
	for _, t in targets do
		local occ = units[t]
		if occ and occ.faction ~= faction then
			local from = {}
			for _, at in mine do
				if adjOf(map, units[at].kind, at)[t] then
					table.insert(from, at)
				end
			end
			if #from >= 2 then
				local support = threat(map, units, occ.faction, t) -- rough: enemies around it
				table.insert(attacks, { to = t, value = targetValue(t) + #from - support + rng() * P.noise, from = from })
			end
		end
	end
	table.sort(attacks, function(a: { value: number }, b: { value: number }): boolean
		return a.value > b.value
	end)
	for _, a in attacks do
		local free = {}
		for _, at in a.from do
			if orders[at] == nil then
				table.insert(free, at)
			end
		end
		if #free >= 2 and not claimed[a.to] then
			local lead = free[rng(#free)]
			orders[lead] = { unit = lead, type = "move", to = a.to }
			claimed[a.to] = true
			for _, at in free do
				if at ~= lead then
					orders[at] = { unit = at, type = "support", target = lead, to = a.to }
				end
			end
		end
	end

	-- 2. Greedy moves and holds for everyone else.
	table.sort(options, function(a: Option, b: Option): boolean
		if a.score ~= b.score then
			return a.score > b.score
		end
		if a.unit ~= b.unit then
			return a.unit < b.unit
		end
		return a.to < b.to
	end)
	for _, o in options do
		if orders[o.unit] == nil and not claimed[o.to] and (o.ferry == nil or orders[o.ferry] == nil) then
			local occupant = units[o.to]
			local hostile = occupant ~= nil and occupant.faction ~= faction and o.to ~= o.unit
			if hostile and rng() > P.bluff then
				continue
			end
			if o.to == o.unit then
				orders[o.unit] = { unit = o.unit, type = "hold" }
			elseif o.ferry then
				orders[o.unit] = { unit = o.unit, type = "move", to = o.to, viaFerry = true }
				orders[o.ferry] = { unit = o.ferry, type = "ferry", target = o.unit, to = o.to }
				claimed[o.ferry] = true -- the fleet stays put
			else
				orders[o.unit] = { unit = o.unit, type = "move", to = o.to }
			end
			claimed[o.to] = true
		end
	end

	-- 3. Holding units with nothing to do support a neighbour: a risky attack first,
	-- otherwise a threatened unit's hold.
	for _, at in mine do
		local o = orders[at]
		if o and o.type == "hold" then
			local here = map.provinces[at]
			local guarding = here.stronghold and owners[at] == faction and threat(map, units, faction, at) > 0
			if not guarding then
				local adj = adjOf(map, units[at].kind, at)
				local best, bestScore = nil :: any, 0
				for _, other in mine do
					local oo = orders[other]
					if other ~= at and oo then
						if oo.type == "move" and adj[oo.to] and units[oo.to] ~= nil then
							local s = 3 + rng()
							if s > bestScore then
								best, bestScore = { unit = at, type = "support", target = other, to = oo.to }, s
							end
						elseif oo.type == "hold" and adj[other] then
							local t = threat(map, units, faction, other)
							if t > 0 and map.provinces[other].stronghold then
								local s = t + rng()
								if s > bestScore then
									best, bestScore = { unit = at, type = "support", target = other }, s
								end
							end
						end
					end
				end
				if best then
					orders[at] = best
				end
			end
		end
	end

	local list = {}
	for _, at in mine do
		if orders[at] then
			table.insert(list, orders[at])
		end
	end

	-- Builds: on each free site, the kind that gets closer to an unowned stronghold.
	local builds = {}
	local n = (Blitz.allowance(game)[faction] or 0)
	if n > 0 then
		local sites = Blitz.buildSites(game, faction)
		for k = #sites, 2, -1 do -- shuffle so builds don't always land in the same place
			local j = rng(k)
			sites[k], sites[j] = sites[j], sites[k]
		end
		for _, at in sites do
			if #builds >= n then
				break
			end
			local kind = "army"
			if map.provinces[at].kind == "coast" then
				local a = nearestTarget("army", at)
				local f = nearestTarget("fleet", at)
				if f < a or (f == a and rng() < 0.5) then
					kind = "fleet"
				end
			end
			table.insert(builds, { at = at, kind = kind })
		end
	end
	-- Disbands: the units farthest from home, ties broken at random.
	local disbands: { string }? = nil
	if n < 0 then
		local ranked: { { at: string, score: number } } = {}
		for _, at in mine do
			local u = units[at]
			local d = (if u.kind == "army" then dist.army[at] else dist.fleet[at]) or {}
			local best = FAR
			for id, p in map.provinces do
				if p.home == faction and d[id] and d[id] < best then
					best = d[id]
				end
			end
			table.insert(ranked, { at = at, score = best + rng() * 0.5 })
		end
		table.sort(ranked, function(a: { at: string, score: number }, b: { at: string, score: number }): boolean
			return a.score > b.score
		end)
		disbands = {}
		for k = 1, math.min(-n, #ranked) do
			table.insert(disbands :: { string }, ranked[k].at)
		end
	end
	return { orders = list, builds = builds, disbands = disbands }
end

export type GameResult = {
	rounds: number,
	endReason: string,
	winners: { string },
	strongholds: { [string]: number },
	survivors: { string },
	eliminatedRound: { [string]: number },
}

-- Plays one full blitz game with a bot in every seat. Returns the final standings.
function Bot.playGame(map: any, initial: any, seed: number, config: { [string]: any }?, personalities: { [string]: Personality }?): GameResult
	local rng = Bot.rng(seed)
	local game = Blitz.newGame(map, initial, config)
	local eliminated: { [string]: number } = {}
	while not game.over do
		local subs = {}
		for _, f in Blitz.survivors(game) do
			subs[f] = Bot.submission(game, f, rng, personalities and personalities[f])
		end
		Blitz.resolveRound(game, subs)
		Blitz.finishRound(game, nil, rng)
		local alive = Blitz.survivors(game)
		for _, f in map.def.factions do
			if eliminated[f.id] == nil and not table.find(alive, f.id) then
				eliminated[f.id] = game.history[#game.history].round
			end
		end
	end
	return {
		rounds = #game.history,
		endReason = game.endReason,
		winners = game.winners,
		strongholds = Blitz.strongholdCounts(game),
		survivors = Blitz.survivors(game),
		eliminatedRound = eliminated,
	}
end

export type BatchReport = {
	games: number,
	powers: { string },
	wins: { [string]: number }, -- shared wins split evenly
	soleWins: { [string]: number },
	survival: { [string]: number },
	avgStrongholds: { [string]: number },
	avgRounds: number,
}

function Bot.batch(map: any, initial: any, games: number, seed: number, config: { [string]: any }?): BatchReport
	local powers = {}
	local wins, sole, alive, sc = {}, {}, {}, {}
	for _, f in map.def.factions do
		table.insert(powers, f.id)
		wins[f.id], sole[f.id], alive[f.id], sc[f.id] = 0, 0, 0, 0
	end
	local rounds = 0
	for g = 1, games do
		local r = Bot.playGame(map, initial, seed + g * 7919, config)
		rounds += r.rounds
		for _, w in r.winners do
			wins[w] += 1 / #r.winners
		end
		if #r.winners == 1 then
			sole[r.winners[1]] += 1
		end
		for _, f in r.survivors do
			alive[f] += 1
		end
		for f, c in r.strongholds do
			sc[f] += c
		end
	end
	for _, f in powers do
		wins[f] /= games
		sole[f] /= games
		alive[f] /= games
		sc[f] /= games
	end
	return {
		games = games,
		powers = powers,
		wins = wins,
		soleWins = sole,
		survival = alive,
		avgStrongholds = sc,
		avgRounds = rounds / games,
	}
end

function Bot.formatBatch(r: BatchReport): string
	local lines = { string.format("%d bot games, %.1f rounds on average", r.games, r.avgRounds) }
	table.insert(lines, "power   win%   sole%  survive%  avg strongholds")
	local avg = 1 / #r.powers
	local worst = 0
	for _, f in r.powers do
		worst = math.max(worst, math.abs(r.wins[f] / avg - 1))
		table.insert(
			lines,
			string.format("%-6s %5.1f   %5.1f   %6.1f    %5.2f", f, r.wins[f] * 100, r.soleWins[f] * 100, r.survival[f] * 100, r.avgStrongholds[f])
		)
	end
	table.insert(lines, string.format("Largest gap from the average win rate (%.1f%%): %d%% (target 50%% or less)", avg * 100, math.floor(worst * 100 + 0.5)))
	return table.concat(lines, "\n")
end

return Bot
