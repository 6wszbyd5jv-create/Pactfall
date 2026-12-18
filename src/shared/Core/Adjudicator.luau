--!strict
-- Simultaneous order adjudicator.
--
-- Orders: hold, move, support (hold or move), ferry (a fleet at sea carrying an army).
-- One unit per province. Every unit has strength 1; each valid, uncut support adds 1.
-- Resolution uses a dependency-guessing algorithm: each order is resolved recursively,
-- and when a cycle of mutually dependent orders is found, both outcomes are tried.
--   * one consistent outcome      -> use it
--   * circular movement (A->B->C->A) with two outcomes -> all moves succeed
--   * ferry paradox (no/two outcomes involving a ferried move) -> ferried moves fail
-- No requires: callers pass a built map (see Map.build).

export type UnitKind = "army" | "fleet"
export type Unit = { faction: string, kind: UnitKind }
export type Units = { [string]: Unit }

export type Order = {
	unit: string, -- province the ordered unit stands in
	type: "hold" | "move" | "support" | "ferry",
	to: string?, -- move: destination; support/ferry: destination of the supported/ferried move (nil = support hold)
	target: string?, -- support/ferry: province of the unit being supported/ferried
	viaFerry: boolean?, -- move: prefer travel by ferry even if adjacent
	-- support with no target: backs whichever unit of this faction moves into `to`
	-- ("support a Zahrani attack"), bound to the actual mover before adjudication
	faction: string?,
}

export type MapLike = {
	provinces: { [string]: { kind: string } },
	armyAdj: { [string]: { [string]: boolean } },
	fleetAdj: { [string]: { [string]: boolean } },
}

export type OrderResult = {
	order: Order, -- normalized order actually adjudicated
	success: boolean,
	reason: string?,
	by: string?, -- supports: province of the unit that cut or dislodged the supporter
}

export type Options = {
	ownFerriesOnly: boolean?, -- blitz: fleets may only ferry armies of their own faction
}

-- One unit's side in a fight: who, its strength, and the supports that counted.
export type Side = {
	unit: string, -- province the unit started in
	faction: string,
	kind: UnitKind,
	strength: number,
	supports: { string }, -- provinces of supporters whose support counted
	ferried: boolean?,
	success: boolean?, -- attackers only: did this move get in?
	headToHead: boolean?, -- attackers only: fought a unit moving the other way
}

-- Every contested province (more than one unit trying to be there).
export type Battle = {
	province: string,
	defender: Side?, -- unit that stays in the province (holding, supporting, ferrying or failed to leave)
	attackers: { Side }, -- every move into the province, strongest first
	outcome: "moved" | "dislodged" | "bounced" | "held",
	winner: string?, -- province the winning attacker came from
}

export type SupportInfo = {
	supporter: string,
	faction: string,
	target: string, -- unit being supported
	to: string?, -- destination of the supported move (nil = support hold)
	status: "counted" | "cut" | "dislodged" | "void" | "unused",
	cutBy: string?, -- province of the attacker that cut (or dislodged) the supporter
}

export type FerryInfo = {
	army: string,
	to: string,
	fleets: { string }, -- every fleet ordered to ferry this move
	held: boolean, -- an unbroken chain of fleets carried the army
}

export type Explain = {
	battles: { [string]: Battle },
	supports: { [string]: SupportInfo }, -- keyed by supporter province
	ferries: { [string]: FerryInfo }, -- keyed by army province
	uncontested: { [string]: string }, -- from -> to for moves nobody else fought over
}

export type Resolution = {
	results: { [string]: OrderResult }, -- keyed by unit province
	moved: { [string]: string }, -- from -> to for every successful move
	dislodged: { [string]: { unit: Unit, by: string, byFerry: boolean } }, -- keyed by province
	standoffs: { [string]: boolean }, -- provinces left empty because of a bounce
	explain: Explain, -- why each result happened, for narrated playback
}

type Internal = {
	order: Order,
	faction: string,
	kind: UnitKind,
	ferried: boolean, -- move travels by ferry
	ferries: { number }, -- indices of ferry orders matching this move
	invalid: string?,
}

local Adjudicator = {}

local function adjacent(map: MapLike, kind: UnitKind, a: string, b: string): boolean
	local adj = if kind == "army" then map.armyAdj[a] else map.fleetAdj[a]
	return adj ~= nil and adj[b] == true
end

local function hold(unit: string): Order
	return { unit = unit, type = "hold" }
end

-- Validates orders against the board. Units without a valid order hold.
-- Returns normalized orders and a map of province -> reason for anything rewritten.
-- Binds each "support a <faction> attack into X" to the unit of that faction actually
-- ordered to move into X (the one with the most other support, then by province), so the
-- rest of adjudication only sees ordinary supports. With no such move it is void.
function Adjudicator.bindFactionSupports(units: Units, orders: { Order }): ({ Order }, { [string]: string })
	local first: { [string]: Order } = {}
	for _, o in orders do
		if typeof(o) == "table" and type(o.unit) == "string" and first[o.unit] == nil then
			first[o.unit] = o
		end
	end
	local backing: { [string]: number } = {}
	for _, o in first do
		if o.type == "support" and o.target then
			local key = o.target .. ">" .. tostring(o.to)
			backing[key] = (backing[key] or 0) + 1
		end
	end
	local out: { Order } = {}
	local notes: { [string]: string } = {}
	for _, o in orders do
		if typeof(o) == "table" and o.type == "support" and o.target == nil and o.faction and o.to then
			local best: string? = nil
			local bestN = -1
			for at, m in first do
				local u = units[at]
				if m.type == "move" and m.to == o.to and u and u.faction == o.faction and at ~= o.unit then
					local n = backing[at .. ">" .. o.to] or 0
					if n > bestN or (n == bestN and best ~= nil and at < best) then
						best, bestN = at, n
					end
				end
			end
			if best then
				local bound: Order = { unit = o.unit, type = "support", target = best, to = o.to }
				table.insert(out, bound)
			else
				table.insert(out, hold(o.unit))
				notes[o.unit] = "no " .. o.faction .. " attack to support"
			end
		else
			table.insert(out, o)
		end
	end
	return out, notes
end

function Adjudicator.normalize(map: MapLike, units: Units, rawOrders: { Order }, options: Options?): ({ [string]: Order }, { [string]: string })
	local byUnit: { [string]: Order } = {}
	local orders, notes = Adjudicator.bindFactionSupports(units, rawOrders)
	for _, o in orders do
		local u = units[o.unit]
		if u == nil then
			continue -- order for an empty province: ignore
		end
		if byUnit[o.unit] ~= nil then
			notes[o.unit] = "duplicate order; first one kept"
			continue
		end
		local ok, why = true, nil :: string?
		if o.type == "move" then
			local to = o.to
			if to == nil or map.provinces[to] == nil or to == o.unit then
				ok, why = false, "bad destination"
			elseif not adjacent(map, u.kind, o.unit, to) then
				-- only armies on a coast may travel by ferry to another coast
				local fromK, toK = map.provinces[o.unit].kind, map.provinces[to].kind
				if not (u.kind == "army" and fromK == "coast" and toK == "coast") then
					ok, why = false, "not adjacent"
				end
			end
		elseif o.type == "support" then
			local target, dest = o.target, (o.to or o.target)
			if target == nil or units[target] == nil or target == o.unit then
				ok, why = false, "no unit to support"
			elseif dest == o.unit then
				ok, why = false, "cannot support a move into own province"
			elseif not adjacent(map, u.kind, o.unit, dest :: string) then
				ok, why = false, "supporter cannot reach " .. tostring(dest)
			end
		elseif o.type == "ferry" then
			local target = o.target
			if u.kind ~= "fleet" or map.provinces[o.unit].kind ~= "sea" then
				ok, why = false, "only fleets at sea can ferry"
			elseif target == nil or units[target] == nil or units[target].kind ~= "army" or o.to == nil then
				ok, why = false, "no army to ferry"
			elseif options and options.ownFerriesOnly and units[target].faction ~= u.faction then
				ok, why = false, "can only ferry your own armies"
			end
		elseif o.type ~= "hold" then
			ok, why = false, "unknown order type"
		end
		if ok then
			byUnit[o.unit] = { unit = o.unit, type = o.type, to = o.to, target = o.target, viaFerry = o.viaFerry }
		else
			byUnit[o.unit] = hold(o.unit)
			notes[o.unit] = why :: string
		end
	end
	for at in units do
		if byUnit[at] == nil then
			byUnit[at] = hold(at)
		end
	end
	return byUnit, notes
end

local UNRESOLVED, GUESSING, RESOLVED = 0, 1, 2

function Adjudicator.resolve(map: MapLike, units: Units, rawOrders: { Order }, options: Options?): Resolution
	local normalized, notes = Adjudicator.normalize(map, units, rawOrders, options)

	-- Deterministic ordering of orders by province id.
	local keys: { string } = {}
	for at in normalized do
		table.insert(keys, at)
	end
	table.sort(keys)

	local list: { Internal } = {}
	local indexOf: { [string]: number } = {}
	for i, at in keys do
		local u = units[at]
		list[i] = { order = normalized[at], faction = u.faction, kind = u.kind, ferried = false, ferries = {}, invalid = notes[at] }
		indexOf[at] = i
	end

	-- Link ferries to moves; decide which moves travel by ferry.
	for _, it in list do
		local o = it.order
		if o.type == "move" and it.kind == "army" then
			for j, f in list do
				local fo = f.order
				if fo.type == "ferry" and fo.target == o.unit and fo.to == o.to then
					table.insert(it.ferries, j)
				end
			end
			local adj = adjacent(map, "army", o.unit, o.to :: string)
			if not adj then
				if #it.ferries == 0 then
					it.order = hold(o.unit)
					it.invalid = "no ferry for this move"
				else
					it.ferried = true
				end
			elseif o.viaFerry and #it.ferries > 0 then
				it.ferried = true
			end
		end
	end

	-- Indexes used by strength calculations.
	local movesInto: { [string]: { number } } = {}
	local supportsFor: { [string]: { number } } = {} -- key: target .. ">" .. (to or "")
	for i, it in list do
		local o = it.order
		if o.type == "move" then
			local to = o.to :: string
			movesInto[to] = movesInto[to] or {}
			table.insert(movesInto[to], i)
		elseif o.type == "support" then
			local key = (o.target :: string) .. ">" .. (o.to or "")
			supportsFor[key] = supportsFor[key] or {}
			table.insert(supportsFor[key], i)
		end
	end

	local state: { number } = table.create(#list, UNRESOLVED)
	local result: { boolean } = table.create(#list, false)
	local deps: { number } = {}

	local resolveOrder: (number) -> boolean

	local function orderAt(at: string): Internal?
		local i = indexOf[at]
		return if i then list[i] else nil
	end

	local function isHeadToHead(i: number): number?
		local it = list[i]
		if it.order.type ~= "move" or it.ferried then
			return nil
		end
		local j = indexOf[it.order.to :: string]
		if j == nil then
			return nil
		end
		local other = list[j]
		if other.order.type == "move" and other.order.to == it.order.unit and not other.ferried then
			return j
		end
		return nil
	end

	local function hasPath(i: number): boolean
		local it = list[i]
		if not it.ferried then
			return true
		end
		-- BFS over seas holding successful matching ferries.
		local from, to = it.order.unit, it.order.to :: string
		local open: { [string]: boolean } = {}
		for _, j in it.ferries do
			if resolveOrder(j) then
				open[list[j].order.unit] = true
			end
		end
		local seen: { [string]: boolean } = {}
		local queue: { string } = {}
		for sea in open do
			if map.fleetAdj[from][sea] then
				seen[sea] = true
				table.insert(queue, sea)
			end
		end
		local head = 1
		while head <= #queue do
			local sea = queue[head]
			head += 1
			if map.fleetAdj[sea][to] then
				return true
			end
			for nxt in map.fleetAdj[sea] do
				if open[nxt] and not seen[nxt] then
					seen[nxt] = true
					table.insert(queue, nxt)
				end
			end
		end
		return false
	end

	-- Count successful supports for the move/hold of unit `target` (to = nil for hold),
	-- ignoring supports from `excludeFaction`.
	local function countedSupports(target: string, to: string?, excludeFaction: string?): { number }
		local counted: { number } = {}
		local key = target .. ">" .. (to or "")
		for _, s in supportsFor[key] or {} do
			if list[s].faction ~= excludeFaction and resolveOrder(s) then
				table.insert(counted, s)
			end
		end
		return counted
	end

	local function supportCount(target: string, to: string?, excludeFaction: string?): number
		return #countedSupports(target, to, excludeFaction)
	end

	local function holdStrength(at: string): number
		local it = orderAt(at)
		if it == nil then
			return 0
		end
		if it.order.type == "move" then
			return if resolveOrder(indexOf[at]) then 0 else 1
		end
		return 1 + supportCount(at, nil, nil)
	end

	local function attackStrength(i: number): number
		local it = list[i]
		if not hasPath(i) then
			return 0
		end
		local to = it.order.to :: string
		local occupant = orderAt(to)
		local h2h = isHeadToHead(i)
		if occupant == nil or (h2h == nil and occupant.order.type == "move" and resolveOrder(indexOf[to])) then
			return 1 + supportCount(it.order.unit, to, nil)
		end
		if occupant.faction == it.faction then
			return 0 -- never dislodge your own unit
		end
		return 1 + supportCount(it.order.unit, to, occupant.faction)
	end

	local function defendStrength(i: number): number
		local it = list[i]
		return 1 + supportCount(it.order.unit, it.order.to, nil)
	end

	local function preventStrength(i: number): number
		local it = list[i]
		if not hasPath(i) then
			return 0
		end
		local h2h = isHeadToHead(i)
		if h2h ~= nil and resolveOrder(h2h) then
			return 0
		end
		return 1 + supportCount(it.order.unit, it.order.to, nil)
	end

	local function dislodgedAt(at: string): boolean
		for _, m in movesInto[at] or {} do
			if resolveOrder(m) then
				return true
			end
		end
		return false
	end

	local function adjudicate(i: number): boolean
		local it = list[i]
		local o = it.order
		if o.type == "hold" then
			return true
		elseif o.type == "move" then
			local to = o.to :: string
			local atk = attackStrength(i)
			if atk == 0 then
				return false
			end
			local h2h = isHeadToHead(i)
			if h2h ~= nil then
				if atk <= defendStrength(h2h) then
					return false
				end
			elseif atk <= holdStrength(to) then
				return false
			end
			for _, other in movesInto[to] do
				if other ~= i and atk <= preventStrength(other) then
					return false
				end
			end
			return true
		elseif o.type == "support" then
			local target = orderAt(o.target :: string)
			if target == nil then
				return false
			end
			if o.to == nil then
				if target.order.type == "move" then
					return false -- supported unit is not holding
				end
			elseif target.order.type ~= "move" or target.order.to ~= o.to then
				return false -- supported unit is not making that move
			end
			local into = o.to or o.target
			for _, m in movesInto[o.unit] or {} do
				local attacker = list[m]
				if attacker.faction ~= it.faction and attacker.order.unit ~= into and hasPath(m) then
					return false -- cut
				end
			end
			return not dislodgedAt(o.unit)
		elseif o.type == "ferry" then
			local target = orderAt(o.target :: string)
			if target == nil or target.order.type ~= "move" or target.order.to ~= o.to then
				return false
			end
			return not dislodgedAt(o.unit)
		end
		return false
	end

	local function backupRule(from: number)
		local cycle: { number } = {}
		for k = from + 1, #deps do
			table.insert(cycle, deps[k])
		end
		for k = #deps, from + 1, -1 do
			deps[k] = nil
		end
		local paradox = false
		for _, i in cycle do
			if list[i].order.type == "ferry" then
				paradox = true
			end
		end
		for _, i in cycle do
			local it = list[i]
			if paradox then
				if it.order.type == "move" and it.ferried then
					state[i], result[i] = RESOLVED, false
				else
					state[i] = UNRESOLVED
				end
			else
				if it.order.type == "move" then
					state[i], result[i] = RESOLVED, true
				else
					state[i] = UNRESOLVED
				end
			end
		end
		if paradox then
			-- If no ferried move sat in the cycle, fail the ferries so resolution can progress.
			local any = false
			for _, i in cycle do
				if state[i] == RESOLVED then
					any = true
				end
			end
			if not any then
				for _, i in cycle do
					if list[i].order.type == "ferry" then
						state[i], result[i] = RESOLVED, false
					end
				end
			end
		end
	end

	resolveOrder = function(i: number): boolean
		if state[i] == RESOLVED then
			return result[i]
		end
		if state[i] == GUESSING then
			if not table.find(deps, i) then
				table.insert(deps, i)
			end
			return result[i]
		end
		local oldCount = #deps
		state[i], result[i] = GUESSING, false
		local r1 = adjudicate(i)
		if #deps == oldCount then
			if state[i] ~= RESOLVED then
				state[i], result[i] = RESOLVED, r1
			end
			return r1
		end
		if deps[oldCount + 1] ~= i then
			-- part of a cycle discovered further up the stack
			table.insert(deps, i)
			result[i] = r1
			return r1
		end
		-- i starts the cycle: try the other guess
		for k = oldCount + 1, #deps do
			state[deps[k]] = UNRESOLVED
		end
		for k = #deps, oldCount + 1, -1 do
			deps[k] = nil
		end
		state[i], result[i] = GUESSING, true
		local r2 = adjudicate(i)
		if r1 == r2 then
			for k = oldCount + 1, #deps do
				state[deps[k]] = UNRESOLVED
			end
			for k = #deps, oldCount + 1, -1 do
				deps[k] = nil
			end
			state[i], result[i] = RESOLVED, r1
			return r1
		end
		-- no single consistent outcome
		if not table.find(deps, i) then
			table.insert(deps, oldCount + 1, i)
		end
		backupRule(oldCount)
		return resolveOrder(i)
	end

	-- Resolve everything.
	for i = 1, #list do
		resolveOrder(i)
	end

	local out: Resolution = {
		results = {},
		moved = {},
		dislodged = {},
		standoffs = {},
		explain = { battles = {}, supports = {}, ferries = {}, uncontested = {} },
	}
	for i, it in list do
		local o = it.order
		local ok = result[i]
		local reason = it.invalid
		if o.type == "hold" then
			ok = not dislodgedAt(o.unit)
		elseif o.type == "move" then
			if ok then
				out.moved[o.unit] = o.to :: string
			elseif reason == nil then
				reason = if hasPath(i) then "bounced" else "ferry route broken"
			end
		elseif not ok and reason == nil then
			reason = if dislodgedAt(o.unit) then "dislodged" else (if o.type == "support" then "cut or void" else "void")
		end
		out.results[o.unit] = { order = o, success = ok, reason = reason }
	end

	for i, it in list do
		local at = it.order.unit
		local stays = it.order.type ~= "move" or not result[i]
		if stays then
			for _, m in movesInto[at] or {} do
				if result[m] then
					out.dislodged[at] = { unit = units[at], by = list[m].order.unit, byFerry = list[m].ferried }
				end
			end
		end
	end
	for at, ms in movesInto do
		local anyOk, anyReal = false, false
		for _, m in ms do
			if result[m] then
				anyOk = true
			end
			if hasPath(m) then
				anyReal = true
			end
		end
		local occupied = units[at] ~= nil and out.moved[at] == nil and out.dislodged[at] == nil
		if anyReal and not anyOk and not occupied then
			out.standoffs[at] = true
		end
	end

	-- Explain: who fought where, with what, and why supports did or didn't count. ----------
	local explain = out.explain
	local function provinces(idx: { number }): { string }
		local names: { string } = {}
		for _, k in idx do
			table.insert(names, list[k].order.unit)
		end
		table.sort(names)
		return names
	end

	-- the unit that cut support order s (an attacker from elsewhere with a real path), if any
	local function cutterOf(s: number): string?
		local it = list[s]
		local into = it.order.to or it.order.target
		local found: string? = nil
		for _, m in movesInto[it.order.unit] or {} do
			local attacker = list[m]
			if attacker.faction ~= it.faction and attacker.order.unit ~= into and hasPath(m) then
				if found == nil or attacker.order.unit < found then
					found = attacker.order.unit
				end
			end
		end
		return found
	end

	local function dislodgerOf(at: string): string?
		for _, m in movesInto[at] or {} do
			if result[m] then
				return list[m].order.unit
			end
		end
		return nil
	end

	local excludedSupport: { [number]: boolean } = {}

	local function attackerSide(i: number): Side
		local it = list[i]
		local from, to = it.order.unit, it.order.to :: string
		local side: Side = {
			unit = from,
			faction = it.faction,
			kind = it.kind,
			strength = 0,
			supports = {},
			ferried = it.ferried,
			success = result[i],
			headToHead = isHeadToHead(i) ~= nil,
		}
		if not hasPath(i) then
			return side
		end
		local occupant = orderAt(to)
		local exclude: string? = nil
		if occupant ~= nil and not (not side.headToHead and occupant.order.type == "move" and result[indexOf[to]]) then
			exclude = occupant.faction
		end
		local counted = countedSupports(from, to, exclude)
		local key = from .. ">" .. to
		for _, s in supportsFor[key] or {} do
			if result[s] and not table.find(counted, s) then
				excludedSupport[s] = true -- a faction's support never helps dislodge its own unit
			end
		end
		side.supports = provinces(counted)
		side.strength = if occupant ~= nil and occupant.faction == it.faction and exclude ~= nil then 0 else 1 + #counted
		return side
	end

	for at, ms in movesInto do
		local occupant = orderAt(at)
		local occIdx = indexOf[at]
		local occupantStays = occupant ~= nil and not (occupant.order.type == "move" and result[occIdx])
		local occupantH2H = occupant ~= nil and occupant.order.type == "move" and isHeadToHead(occIdx) ~= nil
			and list[isHeadToHead(occIdx) :: number].order.to == at
		local winnerIdx: number? = nil
		for _, m in ms do
			if result[m] then
				winnerIdx = m
			end
		end
		if #ms == 1 and not occupantStays and not occupantH2H and winnerIdx ~= nil then
			explain.uncontested[list[ms[1]].order.unit] = at
			continue
		end
		local battle: Battle = { province = at, attackers = {}, outcome = "held" }
		for _, m in ms do
			table.insert(battle.attackers, attackerSide(m))
		end
		table.sort(battle.attackers, function(a: Side, b: Side)
			if a.strength ~= b.strength then
				return a.strength > b.strength
			end
			return a.unit < b.unit
		end)
		if occupant ~= nil and (occupantStays or occupantH2H) then
			local counted: { number }
			if occupant.order.type == "move" then
				counted = if occupantH2H then countedSupports(at, occupant.order.to, nil) else {}
			else
				counted = countedSupports(at, nil, nil)
			end
			battle.defender = {
				unit = at,
				faction = occupant.faction,
				kind = occupant.kind,
				strength = 1 + #counted,
				supports = provinces(counted),
				headToHead = occupantH2H or nil,
			}
		end
		if winnerIdx ~= nil then
			battle.winner = list[winnerIdx].order.unit
			battle.outcome = if occupantStays then "dislodged" else "moved"
		else
			battle.outcome = if occupantStays then "held" else "bounced"
		end
		explain.battles[at] = battle
	end

	for i, it in list do
		local o = it.order
		if o.type == "support" then
			local info: SupportInfo = {
				supporter = o.unit,
				faction = it.faction,
				target = o.target :: string,
				to = o.to,
				status = "void",
			}
			if result[i] then
				info.status = if excludedSupport[i] then "unused" else "counted"
			elseif dislodgedAt(o.unit) then
				info.status, info.cutBy = "dislodged", dislodgerOf(o.unit)
			else
				local cutter = cutterOf(i)
				if cutter then
					info.status, info.cutBy = "cut", cutter
				end
			end
			explain.supports[o.unit] = info
			out.results[o.unit].by = info.cutBy
		elseif o.type == "move" and it.ferried then
			local fleets: { string } = {}
			for _, j in it.ferries do
				table.insert(fleets, list[j].order.unit)
			end
			table.sort(fleets)
			explain.ferries[o.unit] = { army = o.unit, to = o.to :: string, fleets = fleets, held = hasPath(i) }
		end
	end
	return out
end

-- Units on the board after a resolution (dislodged units removed; they go to retreats).
function Adjudicator.applyMoves(units: Units, res: Resolution): Units
	local nextUnits: Units = {}
	for at, u in units do
		if res.dislodged[at] == nil then
			nextUnits[res.moved[at] or at] = u
		end
	end
	return nextUnits
end

return Adjudicator
