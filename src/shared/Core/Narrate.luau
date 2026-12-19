--!strict
-- Turns a blitz round report into playback scenes: one captioned beat per event, ordered so
-- causes come before effects. Pure logic (no Roblox APIs); the client animates the scenes.
--
-- Order: builds, disbands, cut supports, battles (a fight that depends on whether a unit
-- left another province comes after that province's fight), broken ferries, the quiet
-- moves, retreats, then strongholds that changed hands.

export type Scene = {
	kind: string, -- build | disband | cut | battle | ferry | moves | retreat | promise | capture
	focus: { string }, -- provinces the camera should frame
	text: string,
	chip: string?, -- strength chip such as "2 vs 1"
	outcome: string?, -- battles: moved | dislodged | bounced | held
	onlyFor: { string }?, -- shown only to these powers (a broken promise is private)
}

type MapLike = {
	provinces: { [string]: { name: string } },
	factions: { [string]: { name: string } },
}

local Narrate = {}

local function pname(map: MapLike, at: string): string
	local p = map.provinces[at]
	return if p then p.name else at
end

local function fname(map: MapLike, f: string): string
	local x = map.factions[f]
	return if x then x.name else f
end

local function list(words: { string }): string
	if #words == 0 then
		return ""
	elseif #words == 1 then
		return words[1]
	end
	return table.concat(words, ", ", 1, #words - 1) .. " and " .. words[#words]
end

local function supportPhrase(map: MapLike, supports: { string }): string
	if #supports == 0 then
		return ""
	end
	local names: { string } = {}
	for _, s in supports do
		table.insert(names, pname(map, s))
	end
	return ", supported from " .. list(names)
end

local function unitPhrase(map: MapLike, side: any): string
	return "the " .. fname(map, side.faction) .. " " .. tostring(side.kind or "unit") .. " from " .. pname(map, side.unit)
end

local function capitalize(s: string): string
	return string.upper(string.sub(s, 1, 1)) .. string.sub(s, 2)
end

local function battleScene(map: MapLike, b: any): Scene
	local at = pname(map, b.province)
	local focus: { string } = { b.province }
	for _, a in b.attackers do
		table.insert(focus, a.unit)
	end
	local top = b.attackers[1]
	local def = b.defender
	local text: string
	local chip: string?
	if b.outcome == "dislodged" then
		local w = b.attackers[1]
		for _, a in b.attackers do
			if a.unit == b.winner then
				w = a
			end
		end
		text = capitalize(unitPhrase(map, w)) .. " takes " .. at .. " from " .. fname(map, def.faction)
			.. supportPhrase(map, w.supports) .. "."
		chip = w.strength .. " vs " .. def.strength
	elseif b.outcome == "moved" then
		local w = b.attackers[1]
		for _, a in b.attackers do
			if a.unit == b.winner then
				w = a
			end
		end
		local beaten: { string } = {}
		for _, a in b.attackers do
			if a.unit ~= w.unit then
				table.insert(beaten, fname(map, a.faction))
			end
		end
		text = capitalize(unitPhrase(map, w)) .. " moves into " .. at .. supportPhrase(map, w.supports)
			.. (if #beaten > 0 then ", beating " .. list(beaten) else "") .. "."
		local second = b.attackers[2]
		chip = if second then w.strength .. " vs " .. second.strength else nil
	elseif b.outcome == "held" and def then
		local names: { string } = {}
		for _, a in b.attackers do
			table.insert(names, fname(map, a.faction))
		end
		text = fname(map, def.faction) .. " holds " .. at .. " against " .. list(names) .. supportPhrase(map, def.supports) .. "."
		chip = def.strength .. " vs " .. (if top then top.strength else 0)
	else
		local names: { string } = {}
		for _, a in b.attackers do
			table.insert(names, fname(map, a.faction))
		end
		if #b.attackers == 1 then
			text = capitalize(unitPhrase(map, top)) .. " fails to reach " .. at .. "."
		else
			text = list(names) .. " both march on " .. at .. " and bounce. It stays empty."
			if #b.attackers > 2 then
				text = list(names) .. " all march on " .. at .. " and bounce. It stays empty."
			end
		end
		local second = b.attackers[2]
		chip = if top and second then top.strength .. " vs " .. second.strength else nil
	end
	return { kind = "battle", focus = focus, text = text, chip = chip, outcome = b.outcome }
end

local CATEGORY = { held = 1, moved = 1, bounced = 2, dislodged = 3 }

-- How long the client's replay takes, scene by scene, at normal speed (BoardController uses
-- the same numbers). The server holds the next round's clock this long so nobody loses
-- order time to watching the replay.
Narrate.PACE = {
	intro = 1.7, -- "ORDERS REVEALED" over the whole board
	arrive = 0.5, -- camera travel before each scene
	battle = 2.7,
	moves = 1.8,
	other = 1.4,
	walk = 2.0, -- a contested walk; quiet moves walk 1.45
}

function Narrate.playbackSeconds(map: MapLike, report: any): number
	local P = Narrate.PACE
	local total = P.intro
	for _, sc in Narrate.scenes(map, report) do
		total += P.arrive + ((P :: any)[sc.kind] or P.other)
	end
	return math.min(total, 75)
end

-- viewer: the power watching. Private scenes (broken promises) are left out for everyone
-- else; with no viewer they are all kept (the server times the replay by the longest one).
function Narrate.scenes(map: MapLike, report: any, viewer: string?): { Scene }
	local scenes: { Scene } = {}
	local res = report.resolution
	local explain = res and res.explain

	-- Builds and disbands, grouped by faction.
	local buildsBy: { [string]: { any } } = {}
	for _, b in report.builds or {} do
		buildsBy[b.faction] = buildsBy[b.faction] or {}
		table.insert(buildsBy[b.faction], b)
	end
	local factions: { string } = {}
	for f in buildsBy do
		table.insert(factions, f)
	end
	table.sort(factions)
	for _, f in factions do
		local parts: { string } = {}
		local focus: { string } = {}
		for _, b in buildsBy[f] do
			table.insert(parts, "a" .. (if b.kind == "army" then "n army" else " fleet") .. " in " .. pname(map, b.at)
				.. (if b.auto then " (placed automatically)" else ""))
			table.insert(focus, b.at)
		end
		table.insert(scenes, { kind = "build", focus = focus, text = fname(map, f) .. " builds " .. list(parts) .. "." })
	end
	for _, d in report.disbands or {} do
		table.insert(scenes, {
			kind = "disband",
			focus = { d.at },
			text = fname(map, d.faction) .. " disbands its unit in " .. pname(map, d.at) .. (if d.auto then " (too few forts)." else "."),
		})
	end
	if explain == nil then
		return scenes
	end

	-- Cut supports.
	local supporters: { string } = {}
	for at in explain.supports do
		table.insert(supporters, at)
	end
	table.sort(supporters)
	for _, at in supporters do
		local s = explain.supports[at]
		if (s.status == "cut" or s.status == "dislodged") and s.cutBy then
			local cutterFaction: string? = nil
			local fight = explain.battles[at]
			for _, a in (if fight then fight.attackers else {}) do
				if a.unit == s.cutBy then
					cutterFaction = a.faction
				end
			end
			local what = if s.to
				then "the move from " .. pname(map, s.target) .. " into " .. pname(map, s.to)
				else pname(map, s.target) .. " holding"
			local by = (if cutterFaction then fname(map, cutterFaction) .. "'s attack from " else "an attack from ") .. pname(map, s.cutBy)
			table.insert(scenes, {
				kind = "cut",
				focus = { at, s.cutBy },
				text = fname(map, s.faction) .. " tries to support " .. what .. " from " .. pname(map, at)
					.. ", but " .. by .. (if s.status == "cut" then " cuts the support." else " dislodges the supporter."),
			})
		end
	end

	-- Battles in dependency order: if the defender in P tried to move to Q and Q is also a
	-- battle, Q's result decides P's, so Q is shown first.
	local battleIds: { string } = {}
	for at in explain.battles do
		table.insert(battleIds, at)
	end
	table.sort(battleIds, function(a: string, b: string)
		local ca, cb = CATEGORY[explain.battles[a].outcome] or 9, CATEGORY[explain.battles[b].outcome] or 9
		if ca ~= cb then
			return ca < cb
		end
		return a < b
	end)
	local done: { [string]: boolean } = {}
	local visiting: { [string]: boolean } = {}
	local function visit(at: string)
		if done[at] or visiting[at] then
			return -- a loop of moves is shown in the order reached
		end
		visiting[at] = true
		local r = res.results[at]
		if r and r.order.type == "move" and explain.battles[r.order.to] then
			visit(r.order.to)
		end
		visiting[at] = nil
		done[at] = true
		table.insert(scenes, battleScene(map, explain.battles[at]))
	end
	for _, at in battleIds do
		visit(at)
	end

	-- Broken ferries.
	local armies: { string } = {}
	for at, f in explain.ferries do
		if not f.held then
			table.insert(armies, at)
		end
	end
	table.sort(armies)
	for _, at in armies do
		local f = explain.ferries[at]
		table.insert(scenes, {
			kind = "ferry",
			focus = { at, f.to },
			text = "The ferry carrying the army from " .. pname(map, at) .. " to " .. pname(map, f.to) .. " is broken.",
		})
	end

	-- Quiet moves, one territory at a time, so the camera can follow each unit in.
	local quiet: { string } = {}
	for from in explain.uncontested do
		table.insert(quiet, from)
	end
	table.sort(quiet, function(a: string, b: string)
		return pname(map, explain.uncontested[a]) < pname(map, explain.uncontested[b])
	end)
	for _, from in quiet do
		local to = explain.uncontested[from]
		table.insert(scenes, {
			kind = "moves",
			focus = { to, from },
			text = "A unit from " .. pname(map, from) .. " moves into " .. pname(map, to) .. " unopposed.",
		})
	end

	for _, r in report.retreats or {} do
		table.insert(scenes, {
			kind = "retreat",
			focus = if r.to then { r.from, r.to } else { r.from },
			text = if r.to
				then fname(map, r.faction) .. " retreats from " .. pname(map, r.from) .. " to " .. pname(map, r.to)
					.. (if r.random then " (picked at random)." else ".")
				else fname(map, r.faction) .. "'s unit in " .. pname(map, r.from) .. " has nowhere to go and is disbanded.",
		})
	end

	-- broken promises: only the two powers involved see them
	for _, b in report.broken or {} do
		if viewer == nil or viewer == b.by or viewer == b.against then
			table.insert(scenes, {
				kind = "promise",
				focus = { b.at },
				text = "Broken promise! " .. fname(map, b.by) .. " said yes to " .. fname(map, b.against)
					.. (if b.what then " (" .. b.what .. ")" else "") .. ", then did something else.",
				chip = "💔",
				onlyFor = { b.by, b.against },
			})
		end
	end

	local captured: { string } = {}
	for at in report.captured or {} do
		table.insert(captured, at)
	end
	table.sort(captured)
	for _, at in captured do
		local c = report.captured[at]
		table.insert(scenes, {
			kind = "capture",
			focus = { at },
			text = fname(map, c.to) .. " takes the fort at " .. pname(map, at)
				.. (if c.from then " from " .. fname(map, c.from) .. "." else "."),
		})
	end
	return scenes
end

return Narrate
