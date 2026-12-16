--!strict
-- Player profiles and global leaderboards on DataStoreService.
--
-- Profile (DataStore "PactfallProfiles_v1", key "u<userId>"):
--   { games, wins, rating = { press, gunboat }, best }
-- Boards (OrderedDataStores, integer scores):
--   Wins_v1                   all-time wins (a shared win counts as one)
--   Rating_press_v1           rating in talk games
--   Rating_gunboat_v1         rating in no-talk games
--   WeeklyWins_v1_<2026-W51>  wins this week (resets every Monday, UTC)
-- Only ranked games (Rating.ranked) touch wins and ratings; every game counts in `games`,
-- which the client uses to show first-game tips.
--
-- Services are passed in, so tests/launch.luau runs this against an in-memory fake.

local Rating: any
if script then
	Rating = require((game :: any):GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Launch"):WaitForChild("Rating"))
else
	Rating = require("../../shared/Launch/Rating")
end

export type Deps = {
	data: any, -- DataStoreService (GetDataStore, GetOrderedDataStore)
	now: () -> number,
	nameOf: ((userId: number) -> string)?,
	warn: ((...any) -> ())?,
}

export type Profile = {
	games: number,
	wins: number,
	rating: { [string]: number },
	best: number, -- best rating ever, either queue
}

local Leaderboards = {}
Leaderboards.__index = Leaderboards

Leaderboards.boards = { "Wins", "WeeklyWins", "Rating_press", "Rating_gunboat" }
local CACHE_SECONDS = 60

export type Service = typeof(setmetatable(
	{} :: {
		deps: Deps,
		profiles: any,
		cache: { [number]: Profile },
		tops: { [string]: { at: number, rows: { any } } },
		names: { [number]: string },
	},
	Leaderboards
))

function Leaderboards.new(deps: Deps): any
	return setmetatable({
		deps = deps,
		profiles = deps.data:GetDataStore("PactfallProfiles_v1"),
		cache = {},
		tops = {},
		names = {},
	}, Leaderboards)
end

local function try(self: Service, what: string, fn: () -> ...any): (boolean, any)
	local ok, res = pcall(fn)
	if not ok and self.deps.warn then
		self.deps.warn("[Pactfall] leaderboards", what, "failed:", res)
	end
	return ok, res
end

local function blank(): Profile
	local s = Rating.config.start
	return { games = 0, wins = 0, rating = { press = s, gunboat = s }, best = s }
end

local function storeName(self: Service, board: string): string
	if board == "WeeklyWins" then
		return "WeeklyWins_v1_" .. Rating.weekKey(self.deps.now())
	end
	return board .. "_v1"
end

local function ordered(self: Service, board: string): any
	return self.deps.data:GetOrderedDataStore(storeName(self, board))
end

-- Loads (and caches) a profile. A store failure gives a blank profile that isn't saved
-- over the real one: `load` marks it so `record` skips the write.
function Leaderboards.load(self: Service, userId: number): Profile
	local cached = self.cache[userId]
	if cached then
		return cached
	end
	local ok, saved = try(self, "load", function()
		return self.profiles:GetAsync("u" .. userId)
	end)
	local p = blank()
	if ok and typeof(saved) == "table" then
		p.games = tonumber(saved.games) or 0
		p.wins = tonumber(saved.wins) or 0
		p.best = tonumber(saved.best) or p.best
		for q, v in (saved.rating or {}) :: any do
			p.rating[q] = tonumber(v) or p.rating[q]
		end
	end
	if ok then
		self.cache[userId] = p
	end
	return p
end

function Leaderboards.forget(self: Service, userId: number)
	self.cache[userId] = nil
end

export type Outcome = {
	userId: number,
	queue: string, -- "press" | "gunboat"
	won: boolean,
	ratingChange: number, -- 0 for unranked games
	ranked: boolean,
}

-- Saves one player's game. Returns the updated profile.
function Leaderboards.record(self: Service, o: Outcome): Profile
	local key = "u" .. o.userId
	local q = if o.queue == "gunboat" then "gunboat" else "press"
	local final: Profile? = nil
	try(self, "save", function()
		self.profiles:UpdateAsync(key, function(saved: any)
			local p = blank()
			if typeof(saved) == "table" then
				p.games = tonumber(saved.games) or 0
				p.wins = tonumber(saved.wins) or 0
				p.best = tonumber(saved.best) or p.best
				for k, v in (saved.rating or {}) :: any do
					p.rating[k] = tonumber(v) or p.rating[k]
				end
			end
			p.games += 1
			if o.ranked then
				if o.won then
					p.wins += 1
				end
				p.rating[q] = math.floor(p.rating[q] + o.ratingChange + 0.5)
				p.best = math.max(p.best, p.rating[q])
			end
			final = p
			return p
		end)
	end)
	local p = final or self:load(o.userId)
	self.cache[o.userId] = p
	if o.ranked then
		try(self, "board Wins", function()
			ordered(self, "Wins"):SetAsync(key, p.wins)
		end)
		try(self, "board Rating", function()
			ordered(self, "Rating_" .. q):SetAsync(key, p.rating[q])
		end)
		if o.won then
			try(self, "board WeeklyWins", function()
				ordered(self, "WeeklyWins"):IncrementAsync(key, 1)
			end)
		end
	end
	return p
end

-- Top `count` rows of a board: { rank, userId, name, score }. Cached for a minute.
function Leaderboards.top(self: Service, board: string, count: number?): { any }
	if not table.find(Leaderboards.boards, board) then
		return {}
	end
	local n = math.clamp(count or 50, 1, 100)
	local cacheKey = storeName(self, board) .. ":" .. n
	local c = self.tops[cacheKey]
	local now = self.deps.now()
	if c and now - c.at < CACHE_SECONDS then
		return c.rows
	end
	local ok, page = try(self, "read " .. board, function()
		return ordered(self, board):GetSortedAsync(false, n):GetCurrentPage()
	end)
	local rows = {}
	if ok and page then
		for i, e in page do
			local uid = tonumber(string.sub(e.key, 2)) or 0
			local name = self.names[uid]
			if name == nil and self.deps.nameOf then
				local okName, got = try(self, "name", function()
					return (self.deps.nameOf :: any)(uid)
				end)
				name = if okName then got else nil
				self.names[uid] = name
			end
			table.insert(rows, { rank = i, userId = uid, name = name or ("Player " .. uid), score = e.value })
		end
		self.tops[cacheKey] = { at = now, rows = rows }
	elseif c then
		return c.rows
	end
	return rows
end

return Leaderboards
