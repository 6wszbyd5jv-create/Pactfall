--!strict
-- Placings, rating changes and leaderboard rules for finished games.
--
-- Placing: the winners share 1st; then survivors by strongholds; then eliminated powers,
-- the later they fell the better. Ties share a place.
-- Rating: Elo, played as one match between every pair of powers (the better place wins
-- the pair), with K split across the pairs so a game moves a rating about as much as
-- one head-to-head game would. Bots play at a fixed rating and are never updated.
-- A game is "ranked" (counts for wins and rating) only with at least `minHumans` people
-- seated at the end, so wins can't be farmed against bots alone.

local Rating = {}

Rating.config = {
	start = 1000,
	k = 40,
	botRating = 1000,
	minHumans = 2,
}

export type Result = {
	winners: { string },
	strongholds: { [string]: number },
	survivors: { string },
	eliminatedRound: { [string]: number },
}

-- faction -> place (1 = best). `powers` lists every power in the game.
function Rating.placements(powers: { string }, r: Result): { [string]: number }
	local function key(f: string): { number }
		local won = if table.find(r.winners, f) then 1 else 0
		local alive = if table.find(r.survivors, f) then 1 else 0
		return { won, alive, r.strongholds[f] or 0, r.eliminatedRound[f] or 0 }
	end
	local keys = {}
	for _, f in powers do
		keys[f] = key(f)
	end
	local function better(a: { number }, b: { number }): number
		for i = 1, #a do
			if a[i] ~= b[i] then
				return if a[i] > b[i] then 1 else -1
			end
		end
		return 0
	end
	local places = {}
	for _, f in powers do
		local place = 1
		for _, g in powers do
			if g ~= f and better(keys[g], keys[f]) > 0 then
				place += 1
			end
		end
		places[f] = place
	end
	return places
end

local function expected(a: number, b: number): number
	return 1 / (1 + 10 ^ ((b - a) / 400))
end

-- New ratings for the people in the game. `ratings` maps faction -> current rating for
-- seats held by people; any power missing from it is a bot at Rating.config.botRating.
-- Returns faction -> change (people only).
function Rating.changes(powers: { string }, places: { [string]: number }, ratings: { [string]: number }): { [string]: number }
	local C = Rating.config
	local n = #powers
	local out = {}
	if n < 2 then
		return out
	end
	for f, mine in ratings do
		local delta = 0
		for _, g in powers do
			if g ~= f then
				local theirs = ratings[g] or C.botRating
				local score = if places[f] < places[g] then 1 elseif places[f] == places[g] then 0.5 else 0
				delta += score - expected(mine, theirs)
			end
		end
		out[f] = delta * C.k / (n - 1)
	end
	return out
end

function Rating.ranked(humans: number): boolean
	return humans >= Rating.config.minHumans
end

-- Week id for weekly boards, e.g. "2026-W51" (ISO weeks start on Monday, UTC).
function Rating.weekKey(unixTime: number): string
	local day = math.floor(unixTime / 86400) -- days since Thursday 1970-01-01
	local weekday = (day + 3) % 7 -- 0 = Monday
	local thursday = day - weekday + 3 -- the Thursday of this ISO week decides its year
	local d = os.date("!*t", thursday * 86400) :: any
	local week = math.floor((d.yday - 1) / 7) + 1
	return string.format("%d-W%02d", d.year, week)
end

return Rating
