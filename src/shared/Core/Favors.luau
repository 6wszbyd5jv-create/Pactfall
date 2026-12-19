--!strict
-- How bots deal in unit requests (see Core/Requests). Each bot keeps, for every player:
--   trust  0..1, starting at 0.5: up a little for each promise kept to it, down three times as
--          much for each one broken, drifting back toward the middle a little every round.
--   favors who owes whom, read straight from the promise tally (Requests.owes), so helping a
--          bot this round pays for what you ask of it next round.
--
-- Answering: a bot prices what it's asked to do against the order it would have given anyway.
--   free        it would do it anyway, or the unit had nothing better to do -> Yes
--   costly      it pulls the unit off its own plan -> Yes if trust and favors cover the cost
--   outrageous  it attacks the bot or its ally, leaves one of its strongholds open to the asker,
--               or helps the runaway leader -> always No, whatever it owes
-- A bot that dislikes the asker (its enemy, or low trust) sometimes says Yes and does
-- something else. An honest Yes is kept: the order is pinned before the bot's other orders.
--
-- Asking: at the start of a round a bot may ask a player to support one of its attacks. If the
-- player says Yes, the bot makes that attack (it is pinned too). Bots ask players who keep
-- saying No less often, and never ask players they distrust or are fighting.
-- Pure logic (no Roblox APIs).

local Requests: any
if script then
	Requests = require((script :: any).Parent.Requests)
else
	Requests = require("./Requests")
end

local Favors = {}

Favors.config = {
	start = 0.5,
	gain = 0.1, -- trust per promise kept to the bot
	loss = 0.3, -- trust per promise broken
	drift = 0.03, -- per round, back toward start
	budgetBase = 1,
	budgetTrust = 3, -- trust 1 covers a cost of 1 + 3
	budgetFavor = 1.5, -- each favor the bot owes covers this much more
	lieEnemy = 0.35, -- chance to say a false Yes to an enemy it would refuse
	lieDistrust = 0.2, -- ... to a player it distrusts
	distrust = 0.35,
	askChance = 0.5, -- chance a bot asks for help in a round when it has a use for it
	askMinTrust = 0.25,
	askAfterNos = 2, -- stop asking a player after this many No answers in a row
}

export type State = {
	trust: { [string]: { [string]: number } },
	nos: { [string]: { [string]: number } }, -- nos[bot][player]: No answers in a row
}

function Favors.new(): State
	return { trust = {}, nos = {} }
end

function Favors.trust(s: State, bot: string, player: string): number
	local row = s.trust[bot]
	return (row and row[player]) or Favors.config.start
end

local function setTrust(s: State, bot: string, player: string, v: number)
	s.trust[bot] = s.trust[bot] or {}
	s.trust[bot][player] = math.clamp(v, 0, 1)
end

type Order = { unit: string, type: string, to: string?, target: string?, faction: string?, viaFerry: boolean? }
type Game = { map: any, units: { [string]: { faction: string, kind: string } }, owners: { [string]: string } }
type Relations = { allies: { [string]: { [string]: boolean } }, enemies: { [string]: { [string]: boolean } }, leader: string? }

local function adjacent(map: any, kind: string, a: string, b: string): boolean
	local adj = if kind == "army" then map.armyAdj[a] else map.fleetAdj[a]
	return adj ~= nil and adj[b] == true
end

-- The side a support order backs (a faction), if any.
local function sideOf(o: Order, units: { [string]: any }): string?
	if o.type ~= "support" then
		return nil
	end
	if o.target == nil then
		return o.faction
	end
	local t = units[o.target]
	return t and t.faction
end

-- "free" | "costly" | "outrageous", and a cost. plan: the bot's own orders by unit.
function Favors.price(game: Game, rel: Relations?, bot: string, from: string, o: Order, plan: { [string]: Order }): (string, number)
	local map, units, owners = game.map, game.units, game.owners
	local allies = (rel and rel.allies[bot]) or {}
	local function friendly(f: string?): boolean
		return f ~= nil and (f == bot or allies[f] == true)
	end
	local into: string? = nil
	if o.type == "move" then
		into = o.to
	elseif o.type == "support" and o.to then
		into = o.to
	end
	if into then
		local occ = units[into]
		local side = if o.type == "move" then bot else sideOf(o, units)
		-- attacking itself or its ally (or backing someone else into them)
		if occ and friendly(occ.faction) and side ~= occ.faction then
			return "outrageous", math.huge
		end
		-- backing someone onto one of its own empty strongholds
		if o.type == "support" and occ == nil and owners[into] == bot and side ~= bot then
			return "outrageous", math.huge
		end
	end
	-- helping the leader
	local leader = rel and rel.leader
	if leader and leader ~= bot and (from == leader or sideOf(o, units) == leader) then
		return "outrageous", math.huge
	end
	-- leaving one of its strongholds open to the asker (or anyone it's fighting)
	local u = units[o.unit]
	local p = map.provinces[o.unit]
	if u and o.type == "move" and p and p.stronghold and owners[o.unit] == bot then
		local enemies = (rel and rel.enemies[bot]) or {}
		for at, v in units do
			if (v.faction == from or enemies[v.faction]) and at ~= o.unit and adjacent(map, v.kind, at, o.unit) then
				return "outrageous", math.huge
			end
		end
	end
	local planned = plan[o.unit]
	if Requests.keeps(o, planned, units) then
		return "free", 0
	end
	local cost = 1
	if planned and planned.type == "move" then
		local tp = planned.to and map.provinces[planned.to]
		cost = if tp and tp.stronghold and owners[planned.to :: string] ~= bot then 3 else 2
	elseif planned and planned.type == "support" then
		cost = 2
	end
	if rel and rel.enemies[bot] and rel.enemies[bot][from] then
		cost += 2
	end
	return "costly", cost
end

export type Answer = { yes: boolean, honest: boolean, price: string }

-- A bot's answer to `from` asking for order `o`. reqs: the request state (for favors owed).
function Favors.answer(s: State, reqs: any, game: Game, rel: Relations?, bot: string, from: string, o: Order, plan: { [string]: Order }, rng: () -> number): Answer
	local C = Favors.config
	local price, cost = Favors.price(game, rel, bot, from, o, plan)
	if price == "outrageous" then
		return { yes = false, honest = true, price = price }
	end
	local trust = Favors.trust(s, bot, from)
	local owed = math.max(0, Requests.owes(reqs, bot, from))
	local budget = C.budgetBase + trust * C.budgetTrust + owed * C.budgetFavor
	if cost <= budget then
		return { yes = true, honest = true, price = price }
	end
	local enemy = rel ~= nil and rel.enemies[bot] ~= nil and rel.enemies[bot][from] == true
	local lie = if enemy then C.lieEnemy elseif trust < C.distrust then C.lieDistrust else 0
	if lie > 0 and rng() < lie then
		return { yes = true, honest = false, price = price }
	end
	return { yes = false, honest = true, price = price }
end

-- The bot's orders with its pinned orders (promises it keeps, attacks it asked help for) put
-- in. Another of its units that would now walk into a pinned unit that stays, or into a pinned
-- move's destination, holds instead.
function Favors.applyPins(orders: { Order }, pins: { [string]: Order }): { Order }
	if next(pins) == nil then
		return orders
	end
	local claimed: { [string]: boolean } = {}
	for unit, o in pins do
		if o.type == "move" and o.to then
			claimed[o.to] = true
		else
			claimed[unit] = true
		end
	end
	local out: { Order } = {}
	local seen: { [string]: boolean } = {}
	for _, o in orders do
		local pin = pins[o.unit]
		if pin then
			table.insert(out, pin)
		elseif o.type == "move" and o.to and claimed[o.to] then
			table.insert(out, { unit = o.unit, type = "hold" })
		else
			table.insert(out, o)
		end
		seen[o.unit] = true
	end
	for unit, o in pins do
		if not seen[unit] then
			table.insert(out, o)
		end
	end
	return out
end

-- After a round is judged: a bot's trust in a player moves with the promises the player made
-- to it. isBot(f) says which powers are bots.
function Favors.afterJudge(s: State, judged: { any }, isBot: (string) -> boolean)
	local C = Favors.config
	for _, j in judged do
		if isBot(j.from) and not isBot(j.to) then
			if j.outcome == "kept" then
				setTrust(s, j.from, j.to, Favors.trust(s, j.from, j.to) + C.gain)
			elseif j.outcome == "broken" then
				setTrust(s, j.from, j.to, Favors.trust(s, j.from, j.to) - C.loss)
			end
		end
	end
end

-- Between rounds trust drifts back toward the middle.
function Favors.newRound(s: State)
	local C = Favors.config
	for bot, row in s.trust do
		for player, v in row do
			if v > C.start then
				row[player] = math.max(C.start, v - C.drift)
			elseif v < C.start then
				row[player] = math.min(C.start, v + C.drift)
			end
		end
	end
end

-- A player answered a bot's request.
function Favors.noteAnswer(s: State, bot: string, player: string, yes: boolean)
	s.nos[bot] = s.nos[bot] or {}
	s.nos[bot][player] = if yes then 0 else (s.nos[bot][player] or 0) + 1
end

export type Ask = { to: string, unit: string, order: Order, move: Order }

-- What a bot would like to ask people for this round: at most one request per person, each a
-- support for one of the bot's planned attacks from a unit of theirs next to the target.
-- people: the powers played by people who can answer.
function Favors.asks(s: State, game: Game, rel: Relations?, bot: string, plan: { [string]: Order }, people: { string }, rng: () -> number): { Ask }
	local C = Favors.config
	local map, units, owners = game.map, game.units, game.owners
	local out: { Ask } = {}
	if rng() >= C.askChance then
		return out
	end
	local enemies = (rel and rel.enemies[bot]) or {}
	local leader = rel and rel.leader
	local asked: { [string]: boolean } = {}
	local willing: { [string]: boolean } = {}
	for _, f in people do
		local nos = (s.nos[bot] and s.nos[bot][f]) or 0
		if f ~= bot and not enemies[f] and f ~= leader and Favors.trust(s, bot, f) >= C.askMinTrust and nos < C.askAfterNos then
			willing[f] = true
		end
	end
	-- the bot's attacks, best first: into an occupied province, then onto a stronghold
	local moves: { Order } = {}
	for _, o in plan do
		if o.type == "move" and o.to then
			local occ = units[o.to]
			local tp = map.provinces[o.to]
			if (occ and occ.faction ~= bot) or (tp and tp.stronghold and owners[o.to] ~= bot) then
				table.insert(moves, o)
			end
		end
	end
	table.sort(moves, function(a: Order, b: Order): boolean
		local oa, ob = units[a.to :: string] ~= nil, units[b.to :: string] ~= nil
		if oa ~= ob then
			return oa
		end
		return a.unit < b.unit
	end)
	for _, mv in moves do
		local x = mv.to :: string
		local occ = units[x]
		local helpers: { string } = {}
		for at, v in units do
			if willing[v.faction] and not asked[v.faction] and (occ == nil or occ.faction ~= v.faction)
				and adjacent(map, v.kind, at, x) then
				table.insert(helpers, at)
			end
		end
		table.sort(helpers)
		if #helpers > 0 then
			local at = helpers[math.floor(rng() * #helpers) + 1]
			local f = units[at].faction
			asked[f] = true
			table.insert(out, { to = f, unit = at, order = { unit = at, type = "support", to = x, faction = bot }, move = mv })
		end
	end
	return out
end

return Favors
