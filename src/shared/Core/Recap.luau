--!strict
-- The end-of-game recap: one frame per round (who held which fort, where every unit stood)
-- for the timelapse, and a few headline moments ("Round 4: Aurelia takes Castelle, Meridia's
-- home fort"). Pure logic (no Roblox APIs): the server records frames as rounds finish and
-- sends the recap with the results; the client plays it back.

type MapLike = {
	provinces: { [string]: { name: string, stronghold: boolean?, home: string? } },
	factions: { [string]: { name: string } },
}

export type Unit = { faction: string, kind: string }

export type Frame = {
	round: number, -- 0 = the starting position
	owners: { [string]: string }, -- stronghold -> faction
	units: { [string]: Unit },
	counts: { [string]: number }, -- faction -> forts held
	note: string?, -- the round's headline, if it has one
}

export type Moment = { round: number, score: number, text: string, focus: { string } }

export type Recap = {
	frames: { Frame },
	moments: { Moment }, -- every candidate, scored
	highlights: { string }?, -- the best few, in round order (set by finish)
}

local Recap = {}

local function fname(map: MapLike, f: string?): string
	local x = if f then map.factions[f] else nil
	return if x then x.name else tostring(f)
end

local function pname(map: MapLike, at: string): string
	local p = map.provinces[at]
	return if p then p.name else at
end

local function counts(owners: { [string]: string }): { [string]: number }
	local out: { [string]: number } = {}
	for _, f in owners do
		out[f] = (out[f] or 0) + 1
	end
	return out
end

local function copyUnits(units: { [string]: any }): { [string]: Unit }
	local out: { [string]: Unit } = {}
	for at, u in units do
		out[at] = { faction = u.faction, kind = u.kind }
	end
	return out
end

-- The single leader, or nil when tied.
local function leader(c: { [string]: number }): string?
	local best, bestN, tied = nil :: string?, -1, false
	for f, n in c do
		if n > bestN then
			best, bestN, tied = f, n, false
		elseif n == bestN then
			tied = true
		end
	end
	return if tied then nil else best
end

function Recap.new(map: MapLike, owners: { [string]: string }, units: { [string]: any }): Recap
	local _ = map
	return {
		frames = { { round = 0, owners = table.clone(owners), units = copyUnits(units), counts = counts(owners) } },
		moments = {},
	}
end

local function add(rec: Recap, round: number, score: number, text: string, focus: { string }?)
	table.insert(rec.moments, { round = round, score = score, text = text, focus = focus or {} })
end

-- Record a finished round. `report` is the Blitz round report (captured, betrayals);
-- owners and units are the board after the round.
function Recap.addRound(rec: Recap, map: MapLike, round: number, report: any, owners: { [string]: string }, units: { [string]: any })
	local prev = rec.frames[#rec.frames]
	local c = counts(owners)
	local frame: Frame = { round = round, owners = table.clone(owners), units = copyUnits(units), counts = c }
	table.insert(rec.frames, frame)

	-- forts gained per power this round, and home forts taken
	local gained: { [string]: { string } } = {}
	for at, cap in (report and report.captured) or {} do
		gained[cap.to] = gained[cap.to] or {}
		table.insert(gained[cap.to], at)
		local home = map.provinces[at] and map.provinces[at].home
		if cap.from and home and home == cap.from and cap.to ~= home then
			add(rec, round, 40, string.format("%s takes %s, %s's home fort.", fname(map, cap.to), pname(map, at), fname(map, home)), { at })
		end
	end
	for f, list in gained do
		table.sort(list)
		if #list >= 3 then
			add(rec, round, 50 + 10 * #list, string.format("%s seizes %d forts in one round.", fname(map, f), #list), list)
		end
	end

	-- powers knocked out this round: no forts and no units left
	local alive: { [string]: boolean } = {}
	for f in c do
		alive[f] = true
	end
	for _, u in units do
		alive[u.faction] = true
	end
	local wasAlive: { [string]: boolean } = {}
	for f in prev.counts do
		wasAlive[f] = true
	end
	for _, u in prev.units do
		wasAlive[u.faction] = true
	end
	local out: { string } = {}
	for f in wasAlive do
		if not alive[f] then
			table.insert(out, f)
		end
	end
	table.sort(out)
	for _, f in out do
		add(rec, round, 100, string.format("%s is wiped off the map.", fname(map, f)))
	end

	for _, b in (report and report.betrayals) or {} do
		local what = if b.kind == "peace" then "breaks the peace with" elseif b.kind == "alliance" then "turns on its ally" else "breaks its promise to"
		add(rec, round, 80, string.format("%s %s %s.", fname(map, b.by), what, fname(map, b.against)), if b.at then { b.at } else nil)
	end

	-- a new sole leader
	local now, before = leader(c), leader(prev.counts)
	if now and now ~= before and round > 1 then
		add(rec, round, 45, string.format("%s takes the lead with %d forts.", fname(map, now), c[now]))
	end
end

-- Pick the highlights once the game is over. `winners` adds a comeback line when a winner
-- was in last place among the survivors at some point after the opening.
function Recap.finish(rec: Recap, map: MapLike, winners: { string }?, keep: number?): { string }
	for _, w in winners or {} do
		for i = 3, #rec.frames - 1 do
			local fr = rec.frames[i]
			local mine = fr.counts[w] or 0
			local lowest = true
			for f, n in fr.counts do
				if f ~= w and n > 0 and n <= mine then
					lowest = false
				end
			end
			if lowest and mine > 0 then
				add(rec, fr.round, 70, string.format("%s is in last place, but not for long.", fname(map, w)))
				break
			end
		end
	end
	local sorted = table.clone(rec.moments)
	table.sort(sorted, function(a: Moment, b: Moment): boolean
		if a.score ~= b.score then
			return a.score > b.score
		end
		if a.round ~= b.round then
			return a.round < b.round
		end
		return a.text < b.text
	end)
	local picked: { Moment } = {}
	local perRound: { [number]: number } = {}
	for _, m in sorted do
		if #picked >= (keep or 5) then
			break
		end
		if (perRound[m.round] or 0) < 2 then
			perRound[m.round] = (perRound[m.round] or 0) + 1
			table.insert(picked, m)
		end
	end
	-- a short or one-sided game: fill up with the rest
	for _, m in sorted do
		if #picked >= (keep or 5) then
			break
		end
		if not table.find(picked, m) then
			table.insert(picked, m)
		end
	end
	table.sort(picked, function(a: Moment, b: Moment): boolean
		if a.round ~= b.round then
			return a.round < b.round
		end
		return a.score > b.score
	end)
	local lines: { string } = {}
	for _, m in picked do
		table.insert(lines, string.format("Round %d: %s", m.round, m.text))
		-- the best moment of a round is that frame's caption in the timelapse
		for _, fr in rec.frames do
			if fr.round == m.round and fr.note == nil then
				fr.note = m.text
			end
		end
	end
	rec.highlights = lines
	return lines
end

-- What travels to clients: the frames and the highlight lines (not every scored moment).
function Recap.public(rec: Recap): { frames: { Frame }, highlights: { string } }
	return { frames = rec.frames, highlights = rec.highlights or {} }
end

-- Seconds the client's timelapse takes, so the server can hold the results screen for it.
Recap.PACE = { intro = 1.5, frame = 1.6, outro = 1.5, noted = 1.4 }
function Recap.playbackSeconds(rec: { frames: { any } }): number
	local t = Recap.PACE.intro + Recap.PACE.outro
	for _, fr in rec.frames do
		t += Recap.PACE.frame * (if fr.note then Recap.PACE.noted else 1)
	end
	return t
end

return Recap
