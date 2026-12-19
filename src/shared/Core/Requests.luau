--!strict
-- Unit requests. Any player may "order" another power's unit: that sends the unit's owner a
-- request ("Meridia asks: your army in Kesra supports Meridia's attack on Harim"). The owner
-- answers Yes or No and then gives their real orders as usual, so a Yes may be a lie.
--
-- The game only remembers promises: an accepted request is judged after the round against the
-- order the unit really had. Kept or broken goes on a private tally between the two powers.
-- Denied, unanswered and withdrawn requests count for nothing. Pure logic (no Roblox APIs).
--
-- A request carries one order for one unit: hold, move, or support (a unit holding or moving,
-- or a side: { type = "support", to = X, faction = F }). Ferries are left out: in blitz a fleet
-- only ferries its own power's armies.

local Requests = {}

export type Order = { unit: string, type: string, to: string?, target: string?, faction: string?, viaFerry: boolean? }

export type Status = "pending" | "accepted" | "denied" | "withdrawn" | "expired"

export type Request = {
	id: number,
	from: string, -- the power asking
	to: string, -- the unit's owner
	unit: string, -- province of the unit
	order: Order,
	round: number,
	status: Status,
	at: number, -- time sent
	outcome: ("kept" | "broken" | "void")?, -- accepted requests, once the round is judged
	bot: { move: Order? }?, -- a bot's own request: the attack it will make if you help
}

-- tally[a][b]: promises a made to b (a said Yes to b's requests) that were kept or broken
export type Record = { kept: number, broken: number }

export type State = {
	nextId: number,
	list: { [number]: Request },
	lastSent: { [string]: number },
	tally: { [string]: { [string]: Record } },
	config: { cooldown: number, maxPending: number, keepRounds: number },
}

function Requests.new(): State
	return {
		nextId = 1,
		list = {},
		lastSent = {},
		tally = {},
		config = { cooldown = 1.5, maxPending = 4, keepRounds = 1 },
	}
end

type MapLike = {
	provinces: { [string]: { kind: string, name: string? } },
	factions: { [string]: { name: string } }?,
	armyAdj: { [string]: { [string]: boolean } },
	fleetAdj: { [string]: { [string]: boolean } },
}
type Units = { [string]: { faction: string, kind: string } }

local function adjacent(map: MapLike, kind: string, a: string, b: string): boolean
	local adj = if kind == "army" then map.armyAdj[a] else map.fleetAdj[a]
	return adj ~= nil and adj[b] == true
end

local function pn(map: MapLike, id: string?): string
	local p = id and map.provinces[id]
	return if p and p.name then p.name else tostring(id)
end

local function fn(map: MapLike, f: string?): string
	local x = f and map.factions and map.factions[f]
	return if x then x.name else tostring(f)
end

-- A clean copy of an order for `unit`, or nil and why when it can't be asked for.
function Requests.clean(map: MapLike, units: Units, unit: string, o: any): (Order?, string?)
	local u = units[unit]
	if u == nil then
		return nil, "no unit there"
	end
	if typeof(o) ~= "table" then
		return nil, "no order"
	end
	local to = if typeof(o.to) == "string" and map.provinces[o.to] then o.to else nil
	local target = if typeof(o.target) == "string" and map.provinces[o.target] then o.target else nil
	local faction = if typeof(o.faction) == "string" and map.factions and map.factions[o.faction] then o.faction else nil
	if o.type == "hold" then
		return { unit = unit, type = "hold" }, nil
	elseif o.type == "move" then
		if to == nil or to == unit or not adjacent(map, u.kind, unit, to) then
			return nil, pn(map, unit) .. " can't reach " .. pn(map, to) .. "."
		end
		return { unit = unit, type = "move", to = to }, nil
	elseif o.type == "support" then
		if target == nil and faction and to then
			if not adjacent(map, u.kind, unit, to) then
				return nil, pn(map, unit) .. " can't reach " .. pn(map, to) .. "."
			end
			return { unit = unit, type = "support", to = to, faction = faction }, nil
		end
		if target == nil or target == unit or units[target] == nil then
			return nil, "pick a unit to support"
		end
		local reach = to or target
		if not adjacent(map, u.kind, unit, reach) then
			return nil, pn(map, unit) .. " can't reach " .. pn(map, reach) .. "."
		end
		return { unit = unit, type = "support", target = target, to = to }, nil
	end
	return nil, "only moves, holds and supports can be asked for"
end

-- Plain words for a request's order, from the owner's point of view.
function Requests.describe(map: MapLike, units: Units, o: Order): string
	local u = units[o.unit]
	local what = (if u and u.kind == "fleet" then "fleet in " else "army in ") .. pn(map, o.unit)
	if o.type == "hold" then
		return what .. " holds"
	elseif o.type == "move" then
		local occ = o.to and units[o.to]
		return what .. (if occ then " attacks " else " moves to ") .. pn(map, o.to)
	elseif o.type == "support" and o.target == nil then
		return what .. " supports " .. fn(map, o.faction) .. "'s attack on " .. pn(map, o.to)
	elseif o.type == "support" then
		local t = o.target and units[o.target]
		local who = if t then fn(map, t.faction) else "the unit"
		if o.to then
			return what .. " supports " .. who .. " from " .. pn(map, o.target) .. " into " .. pn(map, o.to)
		end
		return what .. " supports " .. who .. " holding " .. pn(map, o.target)
	end
	return what
end

local function count(state: State, pred: (Request) -> boolean): number
	local n = 0
	for _, r in state.list do
		if pred(r) then
			n += 1
		end
	end
	return n
end

-- Send a request. A new request for the same unit from the same power replaces the old one.
function Requests.send(state: State, map: MapLike, units: Units, from: string, unit: string, order: any, round: number, now: number): (Request?, string?)
	local u = units[unit]
	if u == nil then
		return nil, "no unit there"
	end
	if u.faction == from then
		return nil, "that's your own unit"
	end
	local o, why = Requests.clean(map, units, unit, order)
	if o == nil then
		return nil, why
	end
	local last = state.lastSent[from]
	if last and now - last < state.config.cooldown then
		return nil, "too fast"
	end
	local replaced: Request? = nil
	for _, r in state.list do
		if r.from == from and r.unit == unit and r.round == round and (r.status == "pending" or r.status == "accepted") then
			replaced = r :: any
		end
	end
	if replaced == nil and count(state, function(r: Request): boolean
		return r.from == from and r.round == round and r.status == "pending"
	end) >= state.config.maxPending then
		return nil, "too many waiting for an answer"
	end
	if replaced then
		replaced.status = "withdrawn"
	end
	state.lastSent[from] = now
	local r: Request = {
		id = state.nextId,
		from = from,
		to = u.faction,
		unit = unit,
		order = o :: Order,
		round = round,
		status = "pending" :: Status,
		at = now,
	}
	state.list[r.id] = r
	state.nextId += 1
	return r, nil
end

-- Only the unit's owner answers, and only while the request is waiting.
function Requests.respond(state: State, faction: string, id: number, yes: boolean): (Request?, string?)
	local r = state.list[id]
	if r == nil or r.to ~= faction then
		return nil, "not yours"
	end
	if r.status ~= "pending" then
		return nil, "already answered"
	end
	r.status = if yes then "accepted" else "denied"
	return r, nil
end

-- The asker can take a request back, answered or not, until the round ends.
function Requests.withdraw(state: State, faction: string, id: number): (Request?, string?)
	local r = state.list[id]
	if r == nil or r.from ~= faction then
		return nil, "not yours"
	end
	if r.status ~= "pending" and r.status ~= "accepted" then
		return nil, "already closed"
	end
	r.status = "withdrawn"
	return r, nil
end

-- Other promises the owner already made for the same unit this round, asking something else.
function Requests.conflicts(state: State, id: number): { Request }
	local r = state.list[id]
	local out = {}
	if r == nil then
		return out
	end
	for _, other in state.list do
		if other.id ~= id and other.unit == r.unit and other.round == r.round and other.status == "accepted"
			and not Requests.same(other.order, r.order) then
			table.insert(out, other)
		end
	end
	return out
end

function Requests.same(a: Order, b: Order): boolean
	return a.type == b.type and a.to == b.to and a.target == b.target and a.faction == b.faction
end

-- Did `actual` (the unit's real order, nil = held) keep the promise `asked`? Judged on
-- orders, not results: a support that was given counts even if the attack bounced.
function Requests.keeps(asked: Order, actual: Order?, units: Units): boolean
	local a: Order = actual or ({ unit = asked.unit, type = "hold" } :: Order)
	if asked.type == "hold" then
		return a.type ~= "move" -- any order that leaves the unit where it is
	elseif asked.type == "move" then
		return a.type == "move" and a.to == asked.to
	elseif asked.type == "support" then
		if a.type ~= "support" or a.to ~= asked.to then
			return false
		end
		-- the side being backed: a faction, or the faction of the unit supported
		local function side(o: Order): string?
			if o.target == nil then
				return o.faction
			end
			local t = units[o.target]
			return t and t.faction
		end
		if asked.target == nil then
			return side(a) == asked.faction
		end
		if a.target == asked.target then
			return true
		end
		-- asked to back one unit's move; backing that power's side into the same place also counts
		return asked.to ~= nil and a.target == nil and side(a) == side(asked)
	end
	return false
end

local function record(state: State, a: string, b: string): Record
	state.tally[a] = state.tally[a] or {}
	local t = state.tally[a][b]
	if t == nil then
		t = { kept = 0, broken = 0 }
		state.tally[a][b] = t
	end
	return t
end

export type Judged = { id: number, from: string, to: string, unit: string, order: Order, outcome: "kept" | "broken" | "void", actual: Order? }

-- After the round's orders are in: judge every accepted request of `round` and update the
-- tally. orders: unit province -> its real order (missing = held). void(f) is true for a power
-- whose player wasn't really playing this round (left, or a caretaker stood in): its promises,
-- either way, count for nothing. gone: units disbanded this round (void as well).
function Requests.judge(state: State, round: number, units: Units, orders: { [string]: Order }, void: ((string) -> boolean)?, gone: { [string]: boolean }?): { Judged }
	local out: { Judged } = {}
	local ids = {}
	for id, r in state.list do
		if r.round == round then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	for _, id in ids do
		local r = state.list[id]
		if r.status == "pending" then
			r.status = "expired"
		elseif r.status == "accepted" then
			local outcome: "kept" | "broken" | "void"
			local actual = orders[r.unit]
			if (void and (void(r.to) or void(r.from))) or (gone and gone[r.unit]) or units[r.unit] == nil or units[r.unit].faction ~= r.to then
				outcome = "void"
			elseif Requests.keeps(r.order, actual, units) then
				outcome = "kept"
			else
				outcome = "broken"
			end
			r.outcome = outcome
			if outcome ~= "void" then
				local t = record(state, r.to, r.from)
				if outcome == "kept" then
					t.kept += 1
				else
					t.broken += 1
				end
			end
			table.insert(out, { id = r.id, from = r.from, to = r.to, unit = r.unit, order = r.order, outcome = outcome, actual = actual })
		end
	end
	return out
end

-- A new round: old requests are dropped (the tally keeps their results).
function Requests.newRound(state: State, round: number)
	for id, r in state.list do
		if r.round < round - state.config.keepRounds or (r.round < round and r.status == "pending") then
			if r.status == "pending" then
				r.status = "expired"
			end
			if r.round < round - state.config.keepRounds then
				state.list[id] = nil
			end
		end
	end
	state.lastSent = {}
end

-- What `me` and `them` have promised each other. owed > 0: they owe you favors.
export type Pair = { theyKept: number, theyBroke: number, youKept: number, youBroke: number, owed: number }

function Requests.pair(state: State, me: string, them: string): Pair
	local theirs = (state.tally[them] and state.tally[them][me]) or { kept = 0, broken = 0 }
	local mine = (state.tally[me] and state.tally[me][them]) or { kept = 0, broken = 0 }
	return {
		theyKept = theirs.kept,
		theyBroke = theirs.broken,
		youKept = mine.kept,
		youBroke = mine.broken,
		owed = mine.kept - theirs.kept,
	}
end

-- Favors `debtor` owes `creditor`: kept favors one way minus kept favors the other way.
function Requests.owes(state: State, debtor: string, creditor: string): number
	return Requests.pair(state, creditor, debtor).owed
end

-- Every power's promises kept and broken, for the end of the game.
function Requests.totals(state: State): { [string]: Record }
	local out: { [string]: Record } = {}
	for a, row in state.tally do
		local t = { kept = 0, broken = 0 }
		for _, r in row do
			t.kept += r.kept
			t.broken += r.broken
		end
		out[a] = t
	end
	return out
end

-- The requests a power can see this round: the ones it sent or received.
function Requests.visibleTo(state: State, faction: string, round: number?): { Request }
	local out = {}
	for _, r in state.list do
		if (r.from == faction or r.to == faction) and (round == nil or r.round == round) then
			table.insert(out, r)
		end
	end
	table.sort(out, function(a: Request, b: Request): boolean
		return a.id < b.id
	end)
	return out
end

return Requests
