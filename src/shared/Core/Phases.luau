--!strict
-- Retreat and muster (build/disband) rules. No requires; callers pass a built map.

export type UnitKind = "army" | "fleet"
export type Unit = { faction: string, kind: UnitKind }
export type Units = { [string]: Unit }

type MapLike = {
	def: { victory: number },
	provinces: { [string]: { kind: string, stronghold: boolean, home: string? } },
	armyAdj: { [string]: { [string]: boolean } },
	fleetAdj: { [string]: { [string]: boolean } },
}

type Dislodged = { [string]: { unit: Unit, by: string, byFerry: boolean } }

local Phases = {}

local function adjOf(map: MapLike, kind: UnitKind, at: string)
	return if kind == "army" then map.armyAdj[at] else map.fleetAdj[at]
end

-- Where may each dislodged unit retreat? Not into: an occupied province, the province
-- the attacker came from (unless the attacker came by ferry), or a standoff province.
function Phases.retreatOptions(map: MapLike, after: Units, dislodged: Dislodged, standoffs: { [string]: boolean }): { [string]: { string } }
	local options: { [string]: { string } } = {}
	for at, d in dislodged do
		local list: { string } = {}
		for to in adjOf(map, d.unit.kind, at) do
			local blocked = after[to] ~= nil or standoffs[to] or (to == d.by and not d.byFerry)
			if not blocked then
				table.insert(list, to)
			end
		end
		table.sort(list)
		options[at] = list
	end
	return options
end

-- retreats: dislodged province -> destination (nil/missing = disband).
-- Two units retreating to the same place are both disbanded.
function Phases.resolveRetreats(after: Units, dislodged: Dislodged, options: { [string]: { string } }, retreats: { [string]: string })
	local wanted: { [string]: { string } } = {}
	for at in dislodged do
		local to = retreats[at]
		if to and table.find(options[at] or {}, to) then
			wanted[to] = wanted[to] or {}
			table.insert(wanted[to], at)
		end
	end
	local nextUnits: Units = table.clone(after)
	local disbanded: { string } = {}
	for at in dislodged do
		local to = retreats[at]
		if to and wanted[to] and #wanted[to] == 1 then
			nextUnits[to] = dislodged[at].unit
		else
			table.insert(disbanded, at)
		end
	end
	table.sort(disbanded)
	return nextUnits, disbanded
end

-- After the autumn turn: strongholds change hands to whoever occupies them.
function Phases.updateOwners(map: MapLike, units: Units, owners: { [string]: string }): { [string]: string }
	local nextOwners = table.clone(owners)
	for at, u in units do
		if map.provinces[at].stronghold then
			nextOwners[at] = u.faction
		end
	end
	return nextOwners
end

-- How many units each faction may build (+) or must disband (-).
function Phases.musterCounts(units: Units, owners: { [string]: string }): { [string]: number }
	local delta: { [string]: number } = {}
	for _, f in owners do
		delta[f] = (delta[f] or 0) + 1
	end
	for _, u in units do
		delta[u.faction] = (delta[u.faction] or 0) - 1
	end
	return delta
end

export type Muster = { type: "build", at: string, kind: UnitKind } | { type: "disband", at: string }

-- Apply builds/disbands. Builds only in owned, empty home strongholds; fleets only on coasts.
-- A faction that under-disbands loses its units farthest (in steps) from any owned stronghold.
function Phases.resolveMuster(map: MapLike, units: Units, owners: { [string]: string }, faction: string, orders: { Muster }): (Units, { string })
	local counts = Phases.musterCounts(units, owners)
	local n = counts[faction] or 0
	local nextUnits = table.clone(units)
	local log: { string } = {}
	if n > 0 then
		for _, o in orders do
			if n == 0 then
				break
			end
			if o.type == "build" then
				local p = map.provinces[o.at]
				local ok = p ~= nil and p.home == faction and owners[o.at] == faction and nextUnits[o.at] == nil
					and (o.kind == "army" and p.kind ~= "sea" or o.kind == "fleet" and p.kind == "coast")
				if ok then
					nextUnits[o.at] = { faction = faction, kind = o.kind }
					table.insert(log, "build " .. o.kind .. " " .. o.at)
					n -= 1
				end
			end
		end
	elseif n < 0 then
		for _, o in orders do
			if n == 0 then
				break
			end
			if o.type == "disband" and nextUnits[o.at] and nextUnits[o.at].faction == faction then
				nextUnits[o.at] = nil
				table.insert(log, "disband " .. o.at)
				n += 1
			end
		end
		if n < 0 then
			-- civil disorder: distance (army+fleet steps) to nearest owned stronghold
			local function distance(from: string): number
				local seen = { [from] = 0 }
				local queue = { from }
				local head = 1
				while head <= #queue do
					local cur = queue[head]
					head += 1
					if owners[cur] == faction then
						return seen[cur]
					end
					for nxt in map.armyAdj[cur] do
						if seen[nxt] == nil then
							seen[nxt] = seen[cur] + 1
							table.insert(queue, nxt)
						end
					end
					for nxt in map.fleetAdj[cur] do
						if seen[nxt] == nil then
							seen[nxt] = seen[cur] + 1
							table.insert(queue, nxt)
						end
					end
				end
				return math.huge
			end
			local mine: { string } = {}
			for at, u in nextUnits do
				if u.faction == faction then
					table.insert(mine, at)
				end
			end
			table.sort(mine, function(a, b)
				local da, db = distance(a), distance(b)
				if da ~= db then
					return da > db
				end
				return a < b
			end)
			for k = 1, -n do
				nextUnits[mine[k]] = nil
				table.insert(log, "disband " .. mine[k] .. " (civil disorder)")
			end
		end
	end
	return nextUnits, log
end

function Phases.winner(map: MapLike, owners: { [string]: string }): string?
	local counts: { [string]: number } = {}
	for _, f in owners do
		counts[f] = (counts[f] or 0) + 1
		if counts[f] >= map.def.victory then
			return f
		end
	end
	return nil
end

return Phases
