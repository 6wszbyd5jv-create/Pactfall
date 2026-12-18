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
	neutralFirst: number, -- value taken off rivals' strongholds while neutral ones remain
}

local Bot = {}

Bot.defaultPersonality = { greed = 1, caution = 1, noise = 2.5, bluff = 0.35, neutralFirst = 0 } :: Personality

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

-- Enemy units that could move into `at` this round (allies don't count).
local function threat(map: MapLike, units: Units, faction: string, at: string, friends: { [string]: boolean }?): number
	local n = 0
	for from in map.armyAdj[at] or {} do
		local u = units[from]
		if u and u.faction ~= faction and u.kind == "army" and not (friends and friends[u.faction]) then
			n += 1
		end
	end
	for from in map.fleetAdj[at] or {} do
		local u = units[from]
		if u and u.faction ~= faction and u.kind == "fleet" and not (friends and friends[u.faction]) then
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

-- Bot diplomacy ---------------------------------------------------------------------------
-- Bots can't talk, but they can keep pacts: two bots in a pact don't attack each other,
-- leave each other the neutral strongholds the other is closer to, see each other's
-- orders and support each other's attacks. Pacts form between neighbours at the start,
-- break when one side runs out of room, when one partner gets too big, or on a rare
-- stab, and powers near a runaway leader team up against it. Without pacts the powers
-- with the fewest neighbours win far too often (see tools/calibrate.luau).

export type Diplomacy = {
	enabled: boolean,
	pactChance: number, -- chance that a power without a partner takes one at the start
	reach: number, -- homes at most this many moves apart count as neighbours
	stab: number, -- chance per round that a pact simply breaks
	stallStab: number, -- chance per round to break a pact when nothing else is in reach
	leaderRatio: number, -- a power this many times the survivors' average is a leader
	leaderStab: number, -- chance per round that the leader's partner leaves it
	antiLeader: number, -- chance per round that two of the leader's neighbours team up
	leaderBonus: number, -- extra value on the leader's strongholds
	yield: number, -- value kept on a neutral stronghold a partner is closer to
	repact: number, -- chance per round that a power without a partner takes a new one
	secondPact: number, -- chance that a power takes a second partner at the start
	helpPartner: number, -- chance that a free unit supports a partner's attack next to it
	focus: boolean, -- fight one chosen enemy at a time instead of everyone at once
	peaceValue: number, -- share of a stronghold's value kept when its owner isn't an enemy
	declare: number, -- chance per round to pick a new enemy when nothing is in reach
	truce: number, -- chance per round that a war with no fighting in it ends
}

Bot.defaultDiplomacy = {
	enabled = true,
	pactChance = 0.85,
	reach = 3,
	stab = 0.03,
	stallStab = 0.3,
	leaderRatio = 1.5,
	leaderStab = 0.4,
	antiLeader = 0.4,
	leaderBonus = 2,
	yield = 0.3,
	repact = 0.15,
	secondPact = 0,
	helpPartner = 0.8,
	focus = true,
	peaceValue = 0.35,
	declare = 0.5,
	truce = 0.1,
} :: Diplomacy

export type Relations = {
	allies: { [string]: { [string]: boolean } },
	enemies: { [string]: { [string]: boolean } }, -- with focus: who each power is fighting
	leader: string?,
	config: Diplomacy,
	-- Caretakers play a power whose player has left ("withdrawn from negotiations"). They
	-- take no pacts and start no wars: they grab free strongholds, guard and win back their
	-- own homes, and fight only powers that attacked them in the last few rounds.
	caretakers: { [string]: boolean }?,
	-- quiet[f][g]: rounds since g last moved on (or supported an attack on) f's units or
	-- strongholds; nil = never. Tracked for every pair, so a caretaker knows who attacked the
	-- player it stands in for.
	quiet: { [string]: { [string]: number } }?,
}

-- A caretaker holds a grudge until the attacker has left it alone this many rounds.
Bot.forgiveAfter = 2

-- Caretakers play carefully: they keep what the absent player built for when they return.
Bot.caretakerPersonality = { greed = 1, caution = 1.6, noise = 1, bluff = 0.15, neutralFirst = 0 } :: Personality

-- Powers that attacked `faction` in the last Bot.forgiveAfter rounds (this round counts).
function Bot.grudges(rel: Relations, faction: string): { [string]: boolean }
	local out = {}
	for g, n in (rel.quiet and rel.quiet[faction]) or {} do
		if n < Bot.forgiveAfter then
			out[g] = true
		end
	end
	return out
end

-- Who acted against whom in a round: hostile[victim][attacker] = true. A move into a
-- power's unit or stronghold counts, and so does supporting someone else's move into one.
local function hostileActs(lastOrders: { [string]: { any } }, before: any): { [string]: { [string]: boolean } }
	local out: { [string]: { [string]: boolean } } = {}
	for g, list in lastOrders do
		for _, o in list do
			local into: string? = nil
			if o.type == "move" then
				into = o.to
			elseif o.type == "support" and o.to ~= nil and o.to ~= o.target then
				into = o.to
			end
			if into then
				local occ = before.units[into]
				local victim = (occ and occ.faction) or before.owners[into]
				local backsVictim = o.type == "support" and o.faction ~= nil and o.faction == victim
				if victim and victim ~= g and not backsVictim then
					out[victim] = out[victim] or {}
					out[victim][g] = true
				end
			end
		end
	end
	return out
end

local homeGapCache: { [any]: { [string]: { [string]: number } } } = setmetatable({}, { __mode = "k" }) :: any

-- Fewest moves between two powers' home strongholds, by any unit kind.
local function homeGaps(map: MapLike): { [string]: { [string]: number } }
	local g = homeGapCache[map]
	if g then
		return g
	end
	local dist = distances(map)
	local homes: { [string]: { string } } = {}
	for id, p in map.provinces do
		if p.home then
			homes[p.home] = homes[p.home] or {}
			table.insert(homes[p.home], id)
		end
	end
	g = {}
	for _, fa in map.def.factions do
		g[fa.id] = {}
		for _, fb in map.def.factions do
			local best = FAR
			for _, x in homes[fa.id] or {} do
				for _, y in homes[fb.id] or {} do
					local a = dist.army[x] and dist.army[x][y]
					local f = dist.fleet[x] and dist.fleet[x][y]
					best = math.min(best, a or FAR, f or FAR)
				end
			end
			g[fa.id][fb.id] = best
		end
	end
	homeGapCache[map] = g
	return g
end

local function partnerCount(rel: Relations, f: string): number
	local n = 0
	for _ in rel.allies[f] or {} do
		n += 1
	end
	return n
end

local function makePact(rel: Relations, a: string, b: string)
	rel.allies[a][b] = true
	rel.allies[b][a] = true
end

local function breakPact(rel: Relations, a: string, b: string)
	rel.allies[a][b] = nil
	rel.allies[b][a] = nil
end

-- Pairs unpartnered neighbours at random, each taking at most `cap` partners.
local function pairUp(rel: Relations, map: MapLike, pool: { string }, chance: number, rng: Rng, cap: number)
	local gaps = homeGaps(map)
	local order = table.clone(pool)
	for k = #order, 2, -1 do
		local j = rng(k)
		order[k], order[j] = order[j], order[k]
	end
	for _, a in order do
		if partnerCount(rel, a) < cap and rng() < chance then
			local choices, weights, total = {}, {}, 0
			for _, b in order do
				if b ~= a and not rel.allies[a][b] and partnerCount(rel, b) < cap and gaps[a][b] <= rel.config.reach then
					local w = 1 / (gaps[a][b] * gaps[a][b])
					table.insert(choices, b)
					table.insert(weights, w)
					total += w
				end
			end
			if #choices > 0 then
				local x = rng() * total
				for i, b in choices do
					x -= weights[i]
					if x <= 0 or i == #choices then
						makePact(rel, a, b)
						break
					end
				end
			end
		end
	end
end

function Bot.newRelations(map: MapLike, rng: Rng, config: Diplomacy?): Relations
	local rel: Relations = { allies = {}, enemies = {}, leader = nil, config = config or Bot.defaultDiplomacy }
	local pool = {}
	for _, f in map.def.factions do
		rel.allies[f.id] = {}
		rel.enemies[f.id] = {}
		table.insert(pool, f.id)
	end
	if rel.config.enabled then
		pairUp(rel, map, pool, rel.config.pactChance, rng, 1)
		if rel.config.secondPact > 0 then
			pairUp(rel, map, pool, rel.config.secondPact, rng, 2)
		end
	end
	return rel
end

-- Whether `faction` has a stronghold worth taking within two moves of any of its units:
-- an unowned one, or (with focus) an enemy's, or (without) anyone's but a partner's.
local function hasRoom(game: any, rel: Relations, faction: string): boolean
	local dist = distances(game.map)
	local friends, enemies = rel.allies[faction], rel.enemies[faction]
	for at, u in game.units do
		if u.faction == faction then
			local d = (if u.kind == "army" then dist.army[at] else dist.fleet[at]) or {}
			for id, p in game.map.provinces do
				local owner = game.owners[id]
				if p.stronghold and owner ~= faction and d[id] and d[id] <= 2 then
					if owner == nil or enemies[owner] or owner == rel.leader or (not rel.config.focus and not friends[owner]) then
						return true
					end
				end
			end
		end
	end
	return false
end

-- Between rounds: pacts break, leaders get ganged up on, loners find new partners.
function Bot.updateRelations(rel: Relations, game: any, rng: Rng, lastOrders: { [string]: { any } }?, before: any?)
	local C = rel.config
	if lastOrders and before then
		local quiet = rel.quiet or {}
		rel.quiet = quiet
		for _, row in quiet do
			for g, n in row do
				row[g] = n + 1
			end
		end
		for victim, by in hostileActs(lastOrders, before) do
			quiet[victim] = quiet[victim] or {}
			for g in by do
				quiet[victim][g] = 0
			end
		end
	end
	if not C.enabled then
		return
	end
	local caretakers = rel.caretakers or {}
	local alive = Blitz.survivors(game)
	local isAlive = {}
	for _, f in alive do
		isAlive[f] = true
	end
	for f, set in rel.allies do
		for g in set do
			if not isAlive[g] or not isAlive[f] then
				breakPact(rel, f, g)
			end
		end
	end
	local counts = Blitz.strongholdCounts(game)
	local total, best, second, leader = 0, -1, -1, nil
	for _, f in alive do
		local c = counts[f] or 0
		total += c
		if c > best then
			best, second, leader = c, best, f
		elseif c > second then
			second = c
		end
	end
	local avg = total / math.max(#alive, 1)
	-- a leader is well above the average and clear of the runner-up
	rel.leader = if leader and best >= avg * C.leaderRatio and best >= second + 2 and #alive > 2 then leader else nil
	for _, f in alive do
		for g in table.clone(rel.allies[f]) do
			if rel.allies[f][g] then
				local p = C.stab
				if g == rel.leader then
					p = math.max(p, C.leaderStab)
				end
				if not hasRoom(game, rel, f) then
					p = math.max(p, C.stallStab)
				end
				if rng() < p then
					breakPact(rel, f, g)
				end
			end
		end
	end
	if C.focus then
		local gaps = homeGaps(game.map)
		-- Anyone who moved on our units or strongholds is an enemy now (and a partner who
		-- did it has broken the pact).
		local fighting: { [string]: { [string]: boolean } } = {}
		if lastOrders and before then
			for g, list in lastOrders do
				for _, o in list do
					if o.type == "move" then
						local occ = before.units[o.to]
						local victim = (occ and occ.faction) or before.owners[o.to]
						if victim and victim ~= g and isAlive[victim] and isAlive[g] then
							rel.enemies[victim][g] = true
							rel.enemies[g][victim] = true
							fighting[victim] = fighting[victim] or {}
							fighting[victim][g] = true
							fighting[g] = fighting[g] or {}
							fighting[g][victim] = true
							if rel.allies[victim][g] then
								breakPact(rel, victim, g)
							end
						end
					end
				end
			end
		end
		for _, f in alive do
			for g in table.clone(rel.enemies[f]) do
				if not isAlive[g] then
					rel.enemies[f][g] = nil
				elseif not (fighting[f] and fighting[f][g]) and rng() < C.truce then
					rel.enemies[f][g] = nil
					rel.enemies[g][f] = nil
				end
			end
			-- Out of room: pick a neighbour to fight, favouring weak ones (caretakers never do).
			if not caretakers[f] and not hasRoom(game, rel, f) and rng() < C.declare then
				local choices, weights, sum = {}, {}, 0
				for _, g in alive do
					if g ~= f and not rel.allies[f][g] and not rel.enemies[f][g] and gaps[f][g] <= C.reach then
						local w = 1 / ((counts[g] or 0) + 1) / gaps[f][g]
						table.insert(choices, g)
						table.insert(weights, w)
						sum += w
					end
				end
				local x = rng() * sum
				for i, g in choices do
					x -= weights[i]
					if x <= 0 or i == #choices then
						rel.enemies[f][g] = true
						break
					end
				end
			end
		end
	end
	if rel.leader then
		local gaps = homeGaps(game.map)
		local near = {}
		for _, f in alive do
			if f ~= rel.leader and not caretakers[f] and gaps[f][rel.leader] <= C.reach + 1 then
				table.insert(near, f)
			end
		end
		pairUp(rel, game.map, near, C.antiLeader, rng, 2)
	end
	local loners = {}
	for _, f in alive do
		if f ~= rel.leader and not caretakers[f] then
			table.insert(loners, f)
		end
	end
	pairUp(rel, game.map, loners, C.repact, rng, 1)
	-- Caretakers: no pacts, and their enemies are exactly their grudges.
	for f in caretakers do
		for g in table.clone(rel.allies[f] or {}) do
			breakPact(rel, f, g)
		end
		if isAlive[f] then
			local enemies = {}
			for g in Bot.grudges(rel, f) do
				if isAlive[g] then
					enemies[g] = true
				end
			end
			rel.enemies[f] = enemies
		end
	end
end

-- One faction's submission for the current round of a blitz game. With `relations`, the
-- bot keeps its pacts; `partnerOrders` are orders its partners already chose this round.
function Bot.submission(
	game: any,
	faction: string,
	rng: Rng,
	personality: Personality?,
	relations: Relations?,
	partnerOrders: { any }?
): { orders: { any }, builds: { any }, disbands: { string }? }
	local caretaker = relations ~= nil and relations.caretakers ~= nil and relations.caretakers[faction] == true
	local P = personality or (if caretaker then Bot.caretakerPersonality else Bot.defaultPersonality)
	local map: MapLike = game.map
	local units: Units = game.units
	local owners: { [string]: string } = game.owners
	local dist = distances(map)
	local friends: { [string]: boolean } = (relations and relations.allies[faction]) or {}
	local leader = relations and relations.leader
	local D = relations and relations.config

	local mine: { string } = {}
	local theirs: { string } = {}
	for _, at in sortedKeys(units) do
		local f = units[at].faction
		if f == faction then
			table.insert(mine, at)
		elseif friends[f] then
			table.insert(theirs, at)
		end
	end
	-- Visit units in a random order, so no part of the board gets attention first.
	for k = #mine, 2, -1 do
		local j = rng(k)
		mine[k], mine[j] = mine[j], mine[k]
	end
	local function friendly(f: string?): boolean
		return f == faction or (f ~= nil and friends[f] == true)
	end
	local function unitDist(at: string, to: string): number
		local u = units[at]
		local d = if u.kind == "army" then dist.army[at] else dist.fleet[at]
		return (d and d[to]) or FAR
	end

	-- Where partners are already going this round, and which of their attacks we can help.
	local partnerBound: { [string]: boolean } = {}
	local partnerAttacks: { any } = {}
	for _, o in partnerOrders or {} do
		if o.type == "move" then
			partnerBound[o.to] = true
			local occ = units[o.to]
			if occ and not friendly(occ.faction) then
				table.insert(partnerAttacks, o)
			end
		end
	end

	-- What we want: strongholds that aren't ours or a partner's and that no one friendly stands on.
	local targets: { string } = {}
	for _, id in sortedKeys(map.provinces) do
		local p = map.provinces[id]
		if p.stronghold and not friendly(owners[id]) then
			local u = units[id]
			if not (u and friendly(u.faction)) then
				table.insert(targets, id)
			end
		end
	end
	-- While unowned strongholds remain, they come before other powers' strongholds.
	local neutralsLeft = false
	for id, p in map.provinces do
		if p.stronghold and owners[id] == nil then
			neutralsLeft = true
			break
		end
	end
	local yieldTo: { [string]: boolean } = {}
	if D and #theirs > 0 then
		for _, t in targets do
			if owners[t] == nil then
				local ours, partner = FAR, FAR
				for _, at in mine do
					ours = math.min(ours, unitDist(at, t))
				end
				for _, at in theirs do
					partner = math.min(partner, unitDist(at, t))
				end
				if partner < ours then
					yieldTo[t] = true
				end
			end
		end
	end
	local enemies: { [string]: boolean } = (relations and relations.enemies[faction]) or {}
	local function targetValue(at: string): number
		local p = map.provinces[at]
		local owner = owners[at]
		if not p.stronghold or friendly(owner) then
			return 0
		end
		if caretaker then
			-- free strongholds, its own lost homes, and strongholds of powers it is fighting
			if owner == nil then
				return 10 * P.greed
			elseif p.home == faction then
				return 12 * P.greed
			elseif enemies[owner] then
				return 9 * P.greed
			end
			return 0
		end
		local v = if owner == nil then 10 elseif neutralsLeft then 9 - P.neutralFirst else 9
		if p.home and p.home ~= faction and owner == p.home then
			v += 1 -- taking an enemy home also stops its builds there
		end
		if owner ~= nil and owner == leader and D then
			v += D.leaderBonus
		end
		if yieldTo[at] and D then
			v *= D.yield
		end
		if D and D.focus and owner ~= nil and owner ~= leader and not (relations :: Relations).enemies[faction][owner] then
			v *= D.peaceValue
		end
		return v * P.greed
	end
	local function nearestTarget(kind: string, from: string, except: string?): number
		local d = (if kind == "army" then dist.army[from] else dist.fleet[from]) or {}
		local best = FAR
		for _, t in targets do
			if t ~= except and not yieldTo[t] and targetValue(t) >= 5 then
				local v = d[t]
				if v and v < best then
					best = v
				end
			end
		end
		return best
	end

	-- Score every option for every unit.
	type Option = { unit: string, to: string, score: number, ferry: { string }? }
	local options: { Option } = {}
	-- A caretaker never moves on a power it isn't fighting: not into its units, not onto its
	-- strongholds (its own lost homes excepted).
	local function offLimits(to: string): boolean
		if not caretaker then
			return false
		end
		local occ = units[to]
		if occ and occ.faction ~= faction and not enemies[occ.faction] then
			return true
		end
		local owner = owners[to]
		return owner ~= nil and owner ~= faction and not enemies[owner] and map.provinces[to].home ~= faction
	end
	for _, at in mine do
		local u = units[at]
		local here = map.provinces[at]
		-- holding
		local holdScore = -1.5 * nearestTarget(u.kind, at)
		if here.stronghold and owners[at] ~= faction then
			holdScore += targetValue(at) -- standing on it captures it at the end of the round
		elseif here.stronghold and owners[at] == faction then
			local t = threat(map, units, faction, at, friends)
			if t > 0 then
				holdScore += (4 + 2 * t) * P.caution
			end
		end
		table.insert(options, { unit = at, to = at, score = holdScore + rng() * P.noise })
		for to in adjOf(map, u.kind, at) do
			local occupant = units[to]
			if not (occupant and friendly(occupant.faction)) and not partnerBound[to] and not offLimits(to) then
				local s = targetValue(to) - 1.5 * nearestTarget(u.kind, to, to)
				if occupant then
					s -= 7 -- needs support, or for the defender to move away
				end
				-- leaving a threatened home empty is risky
				if here.stronghold and owners[at] == faction and here.home == faction then
					s -= 2 * threat(map, units, faction, at, friends) * P.caution
				end
				table.insert(options, { unit = at, to = to, score = s + rng() * P.noise })
			end
		end
		-- ferries: an army on a coast crossing a chain of our own fleets (up to three) to a
		-- coast it can't walk to
		if u.kind == "army" and here.kind == "coast" then
			local seen: { [string]: { string } } = {}
			local frontier: { string } = {}
			for sea in map.fleetAdj[at] or {} do
				local f = units[sea]
				if map.provinces[sea].kind == "sea" and f and f.faction == faction and f.kind == "fleet" then
					seen[sea] = { sea }
					table.insert(frontier, sea)
				end
			end
			local head = 1
			while frontier[head] do
				local sea = frontier[head]
				head += 1
				local chain = seen[sea]
				for nxt in map.fleetAdj[sea] do
					local f = units[nxt]
					if #chain < 3 and seen[nxt] == nil and map.provinces[nxt].kind == "sea" and f and f.faction == faction and f.kind == "fleet" then
						local c = table.clone(chain)
						table.insert(c, nxt)
						seen[nxt] = c
						table.insert(frontier, nxt)
					end
				end
			end
			local bestChain: { [string]: { string } } = {}
			for _, chain in seen do
				for to in map.fleetAdj[chain[#chain]] do
					if to ~= at and map.provinces[to].kind == "coast" and not map.armyAdj[at][to] then
						if bestChain[to] == nil or #chain < #bestChain[to] then
							bestChain[to] = chain
						end
					end
				end
			end
			for _, to in sortedKeys(bestChain) do
				local occupant = units[to]
				if not (occupant and friendly(occupant.faction)) and not partnerBound[to] and not offLimits(to) then
					local chain = bestChain[to]
					local s = targetValue(to) - 1.5 * nearestTarget("army", to, to) - #chain
					if occupant then
						s -= 7
					end
					table.insert(options, { unit = at, to = to, score = s + rng() * P.noise, ferry = chain })
				end
			end
		end
	end

	-- 1. Supported attacks on occupied strongholds we can gang up on (partners' units
	-- already attacking count as one of the attackers).
	local orders: { [string]: any } = {}
	local claimed: { [string]: boolean } = {}
	local attacks: { { to: string, value: number, from: { string } } } = {}
	for _, t in targets do
		local occ = units[t]
		if occ and not friendly(occ.faction) and not partnerBound[t] and not offLimits(t) then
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

	-- 1b. Help partners' attacks on enemy units next to us, unless the unit can grab a
	-- stronghold itself.
	for _, po in partnerAttacks do
		for _, at in mine do
			if orders[at] == nil and adjOf(map, units[at].kind, at)[po.to] then
				local grab = false
				for to in adjOf(map, units[at].kind, at) do
					local occ = units[to]
					if targetValue(to) > 5 and occ == nil and not partnerBound[to] then
						grab = true
					end
				end
				if not grab and rng() < (D and D.helpPartner or 0) then
					orders[at] = { unit = at, type = "support", target = po.unit, to = po.to }
					break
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
		if orders[o.unit] == nil and not claimed[o.to] then
			local chainFree = true
			for _, sea in o.ferry or {} do
				if orders[sea] ~= nil then
					chainFree = false
				end
			end
			if chainFree then
				local occupant = units[o.to]
				local hostile = occupant ~= nil and occupant.faction ~= faction and o.to ~= o.unit
				if hostile and rng() > P.bluff then
					continue
				end
				if o.to == o.unit then
					orders[o.unit] = { unit = o.unit, type = "hold" }
				elseif o.ferry then
					orders[o.unit] = { unit = o.unit, type = "move", to = o.to, viaFerry = true }
					for _, sea in o.ferry do
						orders[sea] = { unit = sea, type = "ferry", target = o.unit, to = o.to }
						claimed[sea] = true -- the fleet stays put
					end
				else
					orders[o.unit] = { unit = o.unit, type = "move", to = o.to }
				end
				claimed[o.to] = true
			end
		end
	end

	-- 3. Holding units with nothing to do support a neighbour: a partner's or our own risky
	-- attack first, otherwise a threatened unit's hold.
	for _, at in mine do
		local o = orders[at]
		if o and o.type == "hold" then
			local here = map.provinces[at]
			local guarding = here.stronghold and owners[at] == faction and threat(map, units, faction, at, friends) > 0
			if not guarding then
				local adj = adjOf(map, units[at].kind, at)
				local best, bestScore = nil :: any, 0
				for _, po in partnerAttacks do
					if adj[po.to] then
						local s = 3.5 + rng()
						if s > bestScore then
							best, bestScore = { unit = at, type = "support", target = po.unit, to = po.to }, s
						end
					end
				end
				for _, other in mine do
					local oo = orders[other]
					if other ~= at and oo then
						if oo.type == "move" and adj[oo.to] and units[oo.to] ~= nil then
							local s = 3 + rng()
							if s > bestScore then
								best, bestScore = { unit = at, type = "support", target = other, to = oo.to }, s
							end
						elseif oo.type == "hold" and adj[other] then
							local t = threat(map, units, faction, other, friends)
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
		-- never build where one of our own units is moving in this round (the new unit
		-- would block it): such sites go last, and using one turns that move into a hold
		local movingIn: { [string]: string } = {}
		for _, o in list do
			if o.type == "move" then
				movingIn[o.to] = o.unit
			end
		end
		local free, blocked = {}, {}
		for _, at in sites do
			table.insert(if movingIn[at] then blocked else free, at)
		end
		sites = free
		for _, at in blocked do
			table.insert(sites, at)
		end
		for _, at in sites do
			if #builds < n and movingIn[at] then
				for i, o in list do
					if o.unit == movingIn[at] then
						list[i] = { unit = o.unit, type = "hold" }
					end
				end
			end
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
	selfBounces: number?,
	waste: { [string]: { orders: number, bounces: number, selfBlocks: number, idle: number } }?,
	entered: { [string]: number }, -- times a unit started in, moved, retreated, was built in or was ferried through each province
}

-- True when an enemy unit stands in a province next to `at` (by army or fleet move).
function Bot.enemyNear(map: any, units: { [string]: any }, at: string, faction: string): boolean
	for _, adj in { map.armyAdj[at] or {}, map.fleetAdj[at] or {} } do
		for to in adj do
			local u = units[to]
			if u and u.faction ~= faction then
				return true
			end
		end
	end
	return false
end

-- Plays one full blitz game with a bot in every seat. Returns the final standings.
function Bot.playGame(map: any, initial: any, seed: number, config: { [string]: any }?, personalities: { [string]: Personality }?): GameResult
	local rng = Bot.rng(seed)
	local rules = table.clone(config or {})
	local diplomacy: Diplomacy = rules.diplomacy or Bot.defaultDiplomacy
	rules.diplomacy = nil
	local game = Blitz.newGame(map, initial, rules)
	local rel = Bot.newRelations(map, rng, diplomacy)
	local eliminated: { [string]: number } = {}
	local entered: { [string]: number } = {}
	local selfBounces = 0
	-- per-power order audit: unit orders, failed moves, moves blocked by one's own unit, and
	-- idle holds (a unit that holds with no enemy unit next to it)
	local waste: { [string]: { orders: number, bounces: number, selfBlocks: number, idle: number } } = {}
	for _, f in map.def.factions do
		waste[f.id] = { orders = 0, bounces = 0, selfBlocks = 0, idle = 0 }
	end
	for at in initial.units do
		entered[at] = 1 -- starting positions count as used
	end
	while not game.over do
		local subs = {}
		-- Bots choose one after another in a random order; each sees its partners' orders.
		local order = Blitz.survivors(game)
		for k = #order, 2, -1 do
			local j = rng(k)
			order[k], order[j] = order[j], order[k]
		end
		for _, f in order do
			local seen = {}
			for g in rel.allies[f] do
				for _, o in (subs[g] and subs[g].orders) or {} do
					table.insert(seen, o)
				end
			end
			subs[f] = Bot.submission(game, f, rng, personalities and personalities[f], rel, seen)
		end
		local before = { units = game.units, owners = game.owners }
		local report = Blitz.resolveRound(game, subs)
		-- self-bounces: a move that failed against the mover's own unit (one that stayed, or a
		-- fresh build) is a wasted order no player would choose
		local built: { [string]: string } = {}
		for _, b in report.builds do
			built[b.at] = b.faction
		end
		for f, sub in subs do
			local w = waste[f]
			local ordered: { [string]: boolean } = {}
			for _, o in sub.orders or {} do
				ordered[o.unit] = true
				if w then
					w.orders += 1
				end
				if o.type == "move" and report.resolution.moved[o.unit] == nil then
					local there = before.units[o.to]
					local stays = there and there.faction == f and report.resolution.moved[o.to] == nil
					if w then
						w.bounces += 1
					end
					if stays or built[o.to] == f then
						selfBounces += 1
						if w then
							w.selfBlocks += 1
						end
					end
				end
				if o.type == "hold" and w and not Bot.enemyNear(map, before.units, o.unit, f) then
					w.idle += 1
				end
			end
			-- units given no order hold too
			for at, u in before.units do
				if u.faction == f and not ordered[at] and w then
					w.orders += 1
					if not Bot.enemyNear(map, before.units, at, f) then
						w.idle += 1
					end
				end
			end
		end
		Blitz.finishRound(game, nil, rng)
		for _, b in report.builds do
			entered[b.at] = (entered[b.at] or 0) + 1
		end
		for from, to in report.resolution.moved do
			entered[to] = (entered[to] or 0) + 1
		end
		for _, sub in subs do
			for _, o in sub.orders or {} do
				if o.type == "ferry" and report.resolution.moved[o.target] == o.to then
					entered[o.unit] = (entered[o.unit] or 0) + 1
				end
			end
		end
		for _, e in report.retreats or {} do
			if e.to then
				entered[e.to] = (entered[e.to] or 0) + 1
			end
		end
		local orders = {}
		for f, sub in subs do
			orders[f] = sub.orders
		end
		Bot.updateRelations(rel, game, rng, orders, before)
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
		entered = entered,
		selfBounces = selfBounces,
		waste = waste,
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
	usage: { [string]: number }, -- share of games in which a unit entered or crossed each province
	entries: { [string]: number }, -- average entries per game
	names: { [string]: string }, -- power and province ids -> names, for printing
	powerNames: { [string]: string },
	selfBounces: number?, -- per game
	waste: { [string]: { orders: number, bounces: number, selfBlocks: number, idle: number } }?, -- totals per power
}

function Bot.batch(map: any, initial: any, games: number, seed: number, config: { [string]: any }?): BatchReport
	local powers = {}
	local wins, sole, alive, sc = {}, {}, {}, {}
	for _, f in map.def.factions do
		table.insert(powers, f.id)
		wins[f.id], sole[f.id], alive[f.id], sc[f.id] = 0, 0, 0, 0
	end
	local rounds = 0
	local selfBounces = 0
	local waste: { [string]: { orders: number, bounces: number, selfBlocks: number, idle: number } } = {}
	for _, f in map.def.factions do
		waste[f.id] = { orders = 0, bounces = 0, selfBlocks = 0, idle = 0 }
	end
	local usage, entries = {}, {}
	local placeNames, powerNames = {}, {}
	for id, p in map.provinces do
		usage[id], entries[id] = 0, 0
		placeNames[id] = (p :: any).name or id
	end
	for _, f in map.def.factions do
		powerNames[f.id] = (f :: any).name or f.id
	end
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
		for id, n in r.entered do
			usage[id] += 1
			entries[id] += n
		end
		selfBounces += r.selfBounces or 0
		for f, w in r.waste or {} do
			local t = waste[f]
			t.orders += w.orders
			t.bounces += w.bounces
			t.selfBlocks += w.selfBlocks
			t.idle += w.idle
		end
	end
	for id in usage do
		usage[id] /= games
		entries[id] /= games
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
		usage = usage,
		entries = entries,
		names = placeNames,
		powerNames = powerNames,
		selfBounces = selfBounces / games,
		waste = waste,
	}
end

function Bot.formatBatch(r: BatchReport): string
	local lines = { string.format("%d bot games, %.1f rounds on average", r.games, r.avgRounds) }
	table.insert(lines, "power         win%   sole%  survive%  avg strongholds")
	local avg = 1 / #r.powers
	local worst = 0
	for _, f in r.powers do
		worst = math.max(worst, math.abs(r.wins[f] / avg - 1))
		table.insert(
			lines,
			string.format("%-12s %5.1f   %5.1f   %6.1f    %5.2f", (r.powerNames and r.powerNames[f]) or f, r.wins[f] * 100, r.soleWins[f] * 100, r.survival[f] * 100, r.avgStrongholds[f])
		)
	end
	table.insert(lines, string.format("Largest gap from the average win rate (%.1f%%): %d%% (target 50%% or less)", avg * 100, math.floor(worst * 100 + 0.5)))
	table.insert(lines, Bot.formatUsage(r))
	return table.concat(lines, "\n")
end

-- Every province should see play: a unit moving in, retreating, being built or being ferried
-- through it. Lists the least used ones and flags any below `Bot.usageTarget` of games.
Bot.usageTarget = 0.15 -- outer oceans and homeland back-country see little traffic by design

function Bot.unusedRegions(r: BatchReport): { string }
	local out = {}
	for id, u in r.usage do
		if u < Bot.usageTarget then
			table.insert(out, id)
		end
	end
	table.sort(out)
	return out
end

function Bot.formatUsage(r: BatchReport, count: number?): string
	local ids = {}
	for id in r.usage do
		table.insert(ids, id)
	end
	table.sort(ids, function(a: string, b: string): boolean
		if r.usage[a] ~= r.usage[b] then
			return r.usage[a] < r.usage[b]
		end
		return a < b
	end)
	local parts = {}
	for k = 1, math.min(count or 8, #ids) do
		local id = ids[k]
		table.insert(parts, string.format("%s %d%% (%.1f/game)", r.names[id] or id, math.floor(r.usage[id] * 100 + 0.5), r.entries[id]))
	end
	local unused = Bot.unusedRegions(r)
	for k, id in unused do
		unused[k] = r.names[id] or id
	end
	local verdict = if #unused == 0
		then string.format("every region used in at least %d%% of games", math.floor(Bot.usageTarget * 100))
		else string.format("RARELY USED (under %d%% of games): %s", math.floor(Bot.usageTarget * 100), table.concat(unused, ", "))
	return "Least used regions: " .. table.concat(parts, ", ") .. "\n" .. verdict
end

return Bot
