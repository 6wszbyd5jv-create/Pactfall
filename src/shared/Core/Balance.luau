--!strict
-- The balance card: structural measurements of a map, per power, compared with design
-- targets. A port of the classic-map analysis in the build plan, so any draft map can be
-- checked against the same numbers before bots or people play it.
--
-- Distances count moves by one of a power's starting units (armies on army edges, fleets on
-- fleet edges, ferries ignored). "Year 1" means two moves, as in the classic analysis.
-- Pure: no requires, no Roblox APIs. Pass a map built by Map.build.

type MapLike = {
	def: {
		name: string?,
		victory: number?,
		factions: { { id: string, name: string?, start: { { at: string, kind: string } } } },
	},
	provinces: { [string]: { kind: string, stronghold: boolean, home: string?, name: string? } },
	armyAdj: { [string]: { [string]: boolean } },
	fleetAdj: { [string]: { [string]: boolean } },
}

export type PowerCard = {
	id: string,
	homes: { string },
	units: string, -- e.g. "AAF"
	strongNeighbours: { string }, -- powers whose homes are within 2 moves of ours
	touching: { string }, -- powers with a home stronghold bordering one of ours
	exposureSpring: number, -- enemy starting units that can enter a home in 1 move
	exposureYear: number, -- ... in 2 moves
	front: number, -- provinces bordering our homes
	frontLand: number,
	frontSea: number,
	reach: { string }, -- neutrals one of our units reaches in 2 moves
	backyards: { string }, -- neutrals we reach in 2 moves, strictly first
	triangles: number,
	distanceToWin: number, -- sum of moves to the nearest `target` strongholds
	distanceOver: number, -- fraction over the closest power (0.25 = +25%)
}

export type Card = {
	name: string,
	provinces: number,
	land: number,
	sea: number,
	strongholds: number,
	neutrals: number,
	neutralShare: number,
	spacesPerUnit: number,
	target: number,
	hinge: string?, -- the power with the most homes, if there is exactly one
	powers: { PowerCard },
	order: { string },
	neutralReach: { { id: string, reach: { [string]: number }, nearest: { string } } },
	triangles: { { string } },
	chokepoints: { { id: string, score: number } },
	armyCuts: { string }, -- provinces whose loss splits the army graph
	checks: { { name: string, ok: boolean, detail: string } },
	powerNames: { [string]: string }, -- id -> name, for printing
	placeNames: { [string]: string },
}

local Balance = {}

local INF = 99

local function bfs(adj: { [string]: { [string]: boolean } }, from: string): { [string]: number }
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

local function anyAdj(map: MapLike): { [string]: { [string]: boolean } }
	local adj: { [string]: { [string]: boolean } } = {}
	for id in map.provinces do
		adj[id] = {}
	end
	for a, list in map.armyAdj do
		for b in list do
			adj[a][b] = true
		end
	end
	for a, list in map.fleetAdj do
		for b in list do
			adj[a][b] = true
		end
	end
	return adj
end

local function sortedKeys<T>(t: { [string]: T }): { string }
	local out = {}
	for k in t do
		table.insert(out, k)
	end
	table.sort(out)
	return out
end

-- Brandes betweenness on an unweighted, undirected graph, normalised like networkx.
local function betweenness(adj: { [string]: { [string]: boolean } }): { [string]: number }
	local nodes = sortedKeys(adj)
	local cb: { [string]: number } = {}
	for _, v in nodes do
		cb[v] = 0
	end
	for _, s in nodes do
		local stack = {}
		local pred: { [string]: { string } } = {}
		local sigma: { [string]: number } = { [s] = 1 }
		local dist: { [string]: number } = { [s] = 0 }
		local queue = { s }
		local head = 1
		while queue[head] do
			local v = queue[head]
			head += 1
			table.insert(stack, v)
			for w in adj[v] do
				if dist[w] == nil then
					dist[w] = dist[v] + 1
					table.insert(queue, w)
				end
				if dist[w] == dist[v] + 1 then
					sigma[w] = (sigma[w] or 0) + sigma[v]
					pred[w] = pred[w] or {}
					table.insert(pred[w], v)
				end
			end
		end
		local delta: { [string]: number } = {}
		for i = #stack, 1, -1 do
			local w = stack[i]
			for _, v in pred[w] or {} do
				delta[v] = (delta[v] or 0) + sigma[v] / sigma[w] * (1 + (delta[w] or 0))
			end
			if w ~= s then
				cb[w] += delta[w] or 0
			end
		end
	end
	local n = #nodes
	local scale = if n > 2 then 1 / ((n - 1) * (n - 2)) else 1
	for v in cb do
		cb[v] *= scale -- undirected: each pair counted twice, halved and normalised
	end
	return cb
end

-- Articulation points of the army graph (provinces armies can stand in).
local function articulation(map: MapLike): { string }
	local nodes = {}
	for id, p in map.provinces do
		if p.kind ~= "sea" then
			table.insert(nodes, id)
		end
	end
	table.sort(nodes)
	local disc: { [string]: number } = {}
	local low: { [string]: number } = {}
	local cuts: { [string]: boolean } = {}
	local time = 0
	local function dfs(u: string, parent: string?)
		time += 1
		disc[u], low[u] = time, time
		local children = 0
		for _, v in sortedKeys(map.armyAdj[u]) do
			if disc[v] == nil then
				children += 1
				dfs(v, u)
				low[u] = math.min(low[u], low[v])
				if parent ~= nil and low[v] >= disc[u] then
					cuts[u] = true
				end
			elseif v ~= parent then
				low[u] = math.min(low[u], disc[v])
			end
		end
		if parent == nil and children > 1 then
			cuts[u] = true
		end
	end
	for _, id in nodes do
		if disc[id] == nil then
			dfs(id, nil)
		end
	end
	return sortedKeys(cuts)
end

function Balance.card(map: MapLike, options: { target: number? }?): Card
	local factions = map.def.factions
	local order: { string } = {}
	local homes: { [string]: { string } } = {}
	local strongholds, neutrals, land, sea = 0, {} :: { string }, 0, 0
	for _, f in factions do
		table.insert(order, f.id)
		homes[f.id] = {}
	end
	for _, id in sortedKeys(map.provinces) do
		local p = map.provinces[id]
		if p.kind == "sea" then
			sea += 1
		else
			land += 1
		end
		if p.stronghold then
			strongholds += 1
			if p.home and homes[p.home] then
				table.insert(homes[p.home], id)
			else
				table.insert(neutrals, id)
			end
		end
	end
	local target = (options and options.target) or map.def.victory or (strongholds // 2 + 1)
	local adj = anyAdj(map)

	-- any-graph distances from every home, and each power's best unit distance to everything
	local anyDist: { [string]: { [string]: number } } = {}
	for _, f in order do
		for _, h in homes[f] do
			anyDist[h] = bfs(adj, h)
		end
	end
	local unitDist: { [string]: { [string]: number } } = {} -- "faction" -> province -> moves
	local perUnit: { [string]: { { kind: string, dist: { [string]: number } } } } = {}
	for _, f in factions do
		local best: { [string]: number } = {}
		perUnit[f.id] = {}
		for _, s in f.start do
			local d = bfs(if s.kind == "army" then map.armyAdj else map.fleetAdj, s.at)
			table.insert(perUnit[f.id], { kind = s.kind, dist = d })
			for id, v in d do
				if v < (best[id] or INF) then
					best[id] = v
				end
			end
		end
		unitDist[f.id] = best
	end

	local function homeGap(a: string, b: string): number
		local m = INF
		for _, x in homes[a] do
			for _, y in homes[b] do
				m = math.min(m, anyDist[x][y] or INF)
			end
		end
		return m
	end

	-- neutrals: who reaches each in 2 moves, and who gets there strictly first
	local neutralReach: { { id: string, reach: { [string]: number }, nearest: { string } } } = {}
	local contest: { [string]: { [string]: boolean } } = {}
	for _, f in order do
		contest[f] = {}
	end
	for _, n in neutrals do
		local reach: { [string]: number } = {}
		local best, nearest = INF, {} :: { string }
		for _, f in order do
			local d = unitDist[f][n] or INF
			if d <= 2 then
				reach[f] = d
			end
			if d < best then
				best, nearest = d, { f }
			elseif d == best then
				table.insert(nearest, f)
			end
		end
		for a in reach do
			for b in reach do
				if a ~= b then
					contest[a][b] = true
				end
			end
		end
		local first: { string } = if best <= 2 then nearest else {}
		table.insert(neutralReach, { id = n, reach = reach, nearest = first })
	end

	-- triangles: three powers that each contest a neutral with both of the others
	local triangles: { { string } } = {}
	local triCount: { [string]: number } = {}
	for i = 1, #order do
		for j = i + 1, #order do
			for k = j + 1, #order do
				local a, b, c = order[i], order[j], order[k]
				if contest[a][b] and contest[b][c] and contest[a][c] then
					table.insert(triangles, { a, b, c })
					for _, f in { a, b, c } do
						triCount[f] = (triCount[f] or 0) + 1
					end
				end
			end
		end
	end

	local powers: { PowerCard } = {}
	local minDist = INF * 100
	local maxHomes, hinge, hingeTie = 0, nil :: string?, false
	for _, f in factions do
		local id = f.id
		local units = {}
		for _, s in f.start do
			table.insert(units, if s.kind == "army" then "A" else "F")
		end
		table.sort(units)
		local strong, touching = {}, {}
		for _, other in order do
			if other ~= id then
				local gap = homeGap(id, other)
				if gap <= 2 then
					table.insert(strong, other)
				end
				if gap <= 1 then
					table.insert(touching, other)
				end
			end
		end
		local spring, year = 0, 0
		for _, other in order do
			if other ~= id then
				for _, u in perUnit[other] do
					local m = INF
					for _, h in homes[id] do
						m = math.min(m, u.dist[h] or INF)
					end
					if m <= 1 then
						spring += 1
					end
					if m <= 2 then
						year += 1
					end
				end
			end
		end
		local front: { [string]: boolean } = {}
		for _, h in homes[id] do
			for to in adj[h] do
				front[to] = true
			end
		end
		for _, h in homes[id] do
			front[h] = nil
		end
		local nFront, nLand, nSea = 0, 0, 0
		for to in front do
			nFront += 1
			if map.provinces[to].kind == "sea" then
				nSea += 1
			else
				nLand += 1
			end
		end
		local reach, backyards = {}, {}
		for _, nr in neutralReach do
			if nr.reach[id] then
				table.insert(reach, nr.id)
			end
			if #nr.nearest == 1 and nr.nearest[1] == id then
				table.insert(backyards, nr.id)
			end
		end
		local ds = {}
		for pid, p in map.provinces do
			if p.stronghold then
				table.insert(ds, if p.home == id then 0 else (unitDist[id][pid] or INF))
			end
		end
		table.sort(ds)
		local total = 0
		for k = 1, math.min(target, #ds) do
			total += ds[k]
		end
		minDist = math.min(minDist, total)
		if #homes[id] > maxHomes then
			maxHomes, hinge, hingeTie = #homes[id], id, false
		elseif #homes[id] == maxHomes then
			hingeTie = true
		end
		table.insert(powers, {
			id = id,
			homes = homes[id],
			units = table.concat(units),
			strongNeighbours = strong,
			touching = touching,
			exposureSpring = spring,
			exposureYear = year,
			front = nFront,
			frontLand = nLand,
			frontSea = nSea,
			reach = reach,
			backyards = backyards,
			triangles = triCount[id] or 0,
			distanceToWin = total,
			distanceOver = 0,
		})
	end
	for _, p in powers do
		p.distanceOver = if minDist > 0 then p.distanceToWin / minDist - 1 else 0
	end
	if hingeTie then
		hinge = nil
	end

	local bc = betweenness(adj)
	local chokepoints: { { id: string, score: number } } = {}
	for id, v in bc do
		table.insert(chokepoints, { id = id, score = v })
	end
	table.sort(chokepoints, function(a: { id: string, score: number }, b: { id: string, score: number }): boolean
		if a.score ~= b.score then
			return a.score > b.score
		end
		return a.id < b.id
	end)
	while #chokepoints > 10 do
		table.remove(chokepoints)
	end

	local card: Card = {
		name = map.def.name or "?",
		provinces = land + sea,
		land = land,
		sea = sea,
		strongholds = strongholds,
		neutrals = #neutrals,
		neutralShare = #neutrals / math.max(1, strongholds),
		spacesPerUnit = (land + sea) / math.max(1, strongholds),
		target = target,
		hinge = hinge,
		powers = powers,
		order = order,
		neutralReach = neutralReach,
		triangles = triangles,
		chokepoints = chokepoints,
		armyCuts = articulation(map),
		checks = {},
		powerNames = {},
		placeNames = {},
	}
	for _, f in factions do
		card.powerNames[f.id] = f.name or f.id
	end
	for id, p in map.provinces do
		card.placeNames[id] = (p :: any).name or id
	end
	card.checks = Balance.checks(card)
	return card
end

-- Design targets for a blitz map (build plan, "Design targets for our 5-power map").
function Balance.checks(card: Card): { { name: string, ok: boolean, detail: string } }
	local out = {}
	local function check(name: string, ok: boolean, detail: string)
		table.insert(out, { name = name, ok = ok, detail = detail })
	end
	local function names(list: { string }, from: { [string]: string }): { string }
		local out = {}
		for _, id in list do
			table.insert(out, from[id] or id)
		end
		return out
	end
	for _, p in card.powers do
		local isHinge = p.id == card.hinge
		local P = card.powerNames[p.id] or p.id
		local tri = if isHinge then 2 else 1
		check(P .. " triangles", p.triangles == tri, string.format("%d (want %d)", p.triangles, tri))
		local sn = #p.strongNeighbours
		check(
			P .. " strong neighbours",
			if isHinge then sn <= 4 else sn >= 2 and sn <= 3,
			string.format("%d (want %s)", sn, if isHinge then "4 or fewer" else "2 to 3")
		)
		check(P .. " homes touch nobody", #p.touching == 0, if #p.touching == 0 then "ok" else table.concat(names(p.touching, card.powerNames), ", "))
		if not isHinge then
			check(
				P .. " exposure",
				p.exposureYear >= 2 and p.exposureYear <= 4,
				string.format("%d enemy units reach a home in 2 moves (want 2 to 4)", p.exposureYear)
			)
		end
		check(P .. " home front", p.front >= 6 and p.front <= 10, string.format("%d (want 6 to 10)", p.front))
		if not isHinge then
			check(P .. " backyard", #p.backyards >= 1, string.format("%d (want 1 or more)", #p.backyards))
		end
		check(
			P .. " distance to win",
			p.distanceOver <= 0.4 + 1e-9,
			string.format("+%d%% over the closest (want 40%% or less)", math.floor(p.distanceOver * 100 + 0.5))
		)
	end
	check(
		"neutral share",
		card.neutralShare >= 0.35 - 1e-9 and card.neutralShare <= 0.40 + 1e-9,
		string.format("%d%% (want 35 to 40%%)", math.floor(card.neutralShare * 100 + 0.5))
	)
	check(
		"spaces per unit",
		card.spacesPerUnit >= 2.0 - 1e-9 and card.spacesPerUnit <= 2.2 + 1e-9,
		string.format("%.2f (want 2.0 to 2.2)", card.spacesPerUnit)
	)
	return out
end

function Balance.format(card: Card): string
	local lines = {}
	local function add(s: string)
		table.insert(lines, s)
	end
	local function pw(id: string): string
		return card.powerNames[id] or id
	end
	local function pl(id: string): string
		return card.placeNames[id] or id
	end
	local function each(list: { string }, f: (string) -> string): { string }
		local out = {}
		for _, id in list do
			table.insert(out, f(id))
		end
		return out
	end
	add(string.format("Balance card: %s", card.name))
	add(
		string.format(
			"%d provinces (%d land, %d sea), %d strongholds (%d neutral, %d%%), %.2f spaces per unit, distance measured to %d strongholds%s",
			card.provinces,
			card.land,
			card.sea,
			card.strongholds,
			card.neutrals,
			math.floor(card.neutralShare * 100 + 0.5),
			card.spacesPerUnit,
			card.target,
			if card.hinge then ", hinge " .. pw(card.hinge) else ""
		)
	)
	add("")
	for _, p in card.powers do
		add(
			string.format(
				"%s: %d homes, %s, strong neighbours %s, hit by %d / %d enemy units (1 / 2 moves), front %d (%d land, %d sea), reaches %d neutrals, backyards %s, %d triangles, distance to win %d (+%d%%)",
				pw(p.id),
				#p.homes,
				(function(): string
					local _, a = string.gsub(p.units, "A", "")
					local _, f = string.gsub(p.units, "F", "")
					return string.format("%d %s, %d %s", a, if a == 1 then "army" else "armies", f, if f == 1 then "fleet" else "fleets")
				end)(),
				if #p.strongNeighbours > 0 then table.concat(each(p.strongNeighbours, pw), ", ") else "none",
				p.exposureSpring,
				p.exposureYear,
				p.front,
				p.frontLand,
				p.frontSea,
				#p.reach,
				if #p.backyards > 0 then table.concat(each(p.backyards, pl), ", ") else "none",
				p.triangles,
				p.distanceToWin,
				math.floor(p.distanceOver * 100 + 0.5)
			)
		)
	end
	add("")
	add("Neutrals (moves for each power that reaches it in 2):")
	for _, nr in card.neutralReach do
		local parts = {}
		for _, f in card.order do
			if nr.reach[f] then
				table.insert(parts, pw(f) .. " " .. nr.reach[f])
			end
		end
		add(string.format("  %-12s %-40s first: %s", pl(nr.id), table.concat(parts, ", "), if #nr.nearest > 0 then table.concat(each(nr.nearest, pw), ", ") else "-"))
	end
	local tris = {}
	for _, t in card.triangles do
		table.insert(tris, table.concat(each(t, pw), "-"))
	end
	add("Triangles: " .. (if #tris > 0 then table.concat(tris, "  ") else "none"))
	local cps = {}
	for _, c in card.chokepoints do
		table.insert(cps, string.format("%s %.3f", pl(c.id), c.score))
	end
	add("Chokepoints (betweenness): " .. table.concat(cps, ", "))
	add("Army cut points: " .. (if #card.armyCuts > 0 then table.concat(each(card.armyCuts, pl), ", ") else "none"))
	add("")
	local failed = 0
	for _, c in card.checks do
		if not c.ok then
			failed += 1
		end
	end
	add(string.format("Design targets: %d of %d met", #card.checks - failed, #card.checks))
	for _, c in card.checks do
		if not c.ok then
			add("  MISS  " .. c.name .. ": " .. c.detail)
		end
	end
	return table.concat(lines, "\n")
end

return Balance
