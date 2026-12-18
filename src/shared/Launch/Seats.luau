--!strict
-- Who plays each power: a person, or a bot standing in.
--
-- No one waits for missing players. When the lobby ends, every empty seat gets a bot. A
-- friend who joins mid-game takes over a bot (the strongest one still alive). A player
-- who leaves is covered by a bot at once and gets their seat back if they return within
-- the grace period; after that the seat is open to newcomers. A player who stops giving
-- orders is put on autopilot (the bot plays for them) until they give an order again.
--
-- Pure data and rules, no Roblox calls: tested by tests/launch.luau.

export type Seat = {
	faction: string,
	userId: number?, -- the person who owns the seat; nil = a bot's seat
	away: boolean, -- the owner left; a bot covers until they return or the grace runs out
	awayUntil: number?, -- when an away seat opens to others
	missed: number, -- rounds in a row the owner gave no orders
	autopilot: boolean, -- the bot is playing for an owner who stopped giving orders
	joinedRound: number?, -- round the owner took the seat (a mid-round takeover)
	-- the power's player left during this game: it has "withdrawn from negotiations" and a
	-- caretaker bot plays it, even after the seat opens to newcomers, until someone sits down
	withdrawn: boolean,
}

export type Table = {
	order: { string }, -- factions in map order
	seats: { [string]: Seat },
	rng: (number) -> number, -- 1..n
	config: Config,
}

export type Config = {
	grace: number, -- seconds an away seat stays reserved for its owner
	autopilotAfter: number, -- rounds without orders before the bot takes over
}

local Seats = {}

Seats.defaults = { grace = 120, autopilotAfter = 2 } :: Config

local function defaultRng(n: number): number
	return math.random(n)
end

local function emptySeat(f: string): Seat
	return { faction = f, userId = nil, away = false, awayUntil = nil, missed = 0, autopilot = false, joinedRound = nil, withdrawn = false }
end

function Seats.new(factions: { string }, rng: ((number) -> number)?, config: { [string]: any }?): Table
	local cfg = table.clone(Seats.defaults) :: any
	for k, v in config or {} do
		cfg[k] = v
	end
	local t: Table = { order = table.clone(factions), seats = {}, rng = rng or defaultRng, config = cfg }
	for _, f in factions do
		t.seats[f] = emptySeat(f)
	end
	return t
end

function Seats.factionOf(t: Table, userId: number): string?
	for _, f in t.order do
		if t.seats[f].userId == userId then
			return f
		end
	end
	return nil
end

local function take(seat: Seat, userId: number, round: number?)
	seat.userId = userId
	seat.away = false
	seat.awayUntil = nil
	seat.missed = 0
	seat.autopilot = false
	seat.joinedRound = round
	seat.withdrawn = false
end

export type SeatResult = "rejoin" | "open" | "takeover" | "spectate"

-- Seats a person. Before the game (`game` nil) they get a random free seat. During a game
-- they get their own seat back, or else take over the bot seat with the most strongholds
-- among powers still alive (`alive`, `counts`), so a newcomer never inherits a lost cause
-- when a better one is free.
function Seats.join(
	t: Table,
	userId: number,
	inGame: boolean,
	round: number?,
	alive: { string }?,
	counts: { [string]: number }?
): (string?, SeatResult)
	local mine = Seats.factionOf(t, userId)
	if mine then
		local seat = t.seats[mine]
		seat.away = false
		seat.awayUntil = nil
		seat.missed = 0
		seat.autopilot = false
		seat.withdrawn = false
		return mine, "rejoin"
	end
	local free = {}
	for _, f in t.order do
		local s = t.seats[f]
		if s.userId == nil and (not inGame or alive == nil or table.find(alive, f)) then
			table.insert(free, f)
		end
	end
	if #free == 0 then
		return nil, "spectate"
	end
	local pick: string
	if inGame then
		table.sort(free, function(a, b)
			local ca, cb = (counts and counts[a]) or 0, (counts and counts[b]) or 0
			if ca ~= cb then
				return ca > cb
			end
			return (table.find(t.order, a) or 0) < (table.find(t.order, b) or 0)
		end)
		pick = free[1]
	else
		pick = free[t.rng(#free)]
	end
	take(t.seats[pick], userId, if inGame then round else nil)
	return pick, if inGame then "takeover" else "open"
end

-- The owner left. Before the game the seat simply frees up; during it a bot covers and the
-- seat is held for them until `now + grace`.
function Seats.leave(t: Table, userId: number, inGame: boolean, now: number): string?
	local f = Seats.factionOf(t, userId)
	if f == nil then
		return nil
	end
	local seat = t.seats[f]
	if inGame then
		seat.away = true
		seat.awayUntil = now + t.config.grace
		seat.withdrawn = true
	else
		t.seats[f] = emptySeat(f)
	end
	return f
end

-- Opens away seats whose grace has run out. Returns the factions that opened.
function Seats.expire(t: Table, now: number): { string }
	local opened = {}
	for _, f in t.order do
		local seat = t.seats[f]
		if seat.away and seat.awayUntil and now >= seat.awayUntil then
			seat.userId = nil
			seat.away = false
			seat.awayUntil = nil
			seat.autopilot = false
			table.insert(opened, f)
		end
	end
	return opened
end

-- People in seats and present: faction -> userId.
function Seats.humans(t: Table): { [string]: number }
	local out = {}
	for _, f in t.order do
		local s = t.seats[f]
		if s.userId and not s.away then
			out[f] = s.userId
		end
	end
	return out
end

function Seats.humanCount(t: Table): number
	local n = 0
	for _ in Seats.humans(t) do
		n += 1
	end
	return n
end

-- Owned by a person (present or away); bots don't form pacts with these.
function Seats.isHuman(t: Table, faction: string): boolean
	return t.seats[faction] ~= nil and t.seats[faction].userId ~= nil
end

-- Whether a bot playing this seat should be a caretaker (keeps the position, starts no
-- wars) rather than a full bot: a person owns the seat (away, idle or just arrived), or
-- its player withdrew earlier this game. Only seats nobody played get full bots.
function Seats.caretaker(t: Table, faction: string): boolean
	local s = t.seats[faction]
	return s ~= nil and (s.userId ~= nil or s.withdrawn)
end

-- Whether the bot plays this seat this round. A present owner who gave no orders gets the
-- bot only on autopilot, or in the round they took the seat over (so a mid-round joiner
-- isn't punished for arriving late); otherwise their units hold, as in the board game.
function Seats.botPlays(t: Table, faction: string, submitted: boolean, round: number?): boolean
	local s = t.seats[faction]
	if s == nil then
		return false
	end
	if s.userId == nil or s.away then
		return true
	end
	if submitted then
		return false
	end
	return s.autopilot or (round ~= nil and s.joinedRound == round)
end

-- After a round: count rounds without orders and switch autopilot on when there are too many.
-- `submitted` holds the factions that sent anything this round. Returns the factions that
-- went onto autopilot just now.
function Seats.recordRound(t: Table, submitted: { [string]: boolean }, round: number?): { string }
	local switched = {}
	for _, f in t.order do
		local s = t.seats[f]
		if s.userId and not s.away then
			if submitted[f] then
				s.missed = 0
				s.autopilot = false
			elseif round == nil or s.joinedRound ~= round then
				s.missed += 1
				if not s.autopilot and s.missed >= t.config.autopilotAfter then
					s.autopilot = true
					table.insert(switched, f)
				end
			end
		end
	end
	return switched
end

-- The owner gave an order: they have control again.
function Seats.active(t: Table, faction: string)
	local s = t.seats[faction]
	if s then
		s.missed = 0
		s.autopilot = false
	end
end

-- Between games: everyone present stays and gets a fresh random power; bots and away
-- seats are cleared.
function Seats.reshuffle(t: Table)
	local people = {}
	for _, f in t.order do
		local s = t.seats[f]
		if s.userId and not s.away then
			table.insert(people, s.userId)
		end
		t.seats[f] = emptySeat(f)
	end
	for _, uid in people do
		Seats.join(t, uid, false)
	end
end

-- For the client: faction -> { userId?, bot, away, autopilot, withdrawn }. `withdrawn`:
-- the player left and a caretaker plays (no envoy in the war room); `bot` without
-- `withdrawn`: nobody played this power this game. Clients show autopilot only on the
-- owner's own screen, so nobody else learns that a player has gone idle.
function Seats.public(t: Table): { [string]: any }
	local out = {}
	for _, f in t.order do
		local s = t.seats[f]
		out[f] = {
			userId = s.userId,
			bot = s.userId == nil,
			away = s.away,
			autopilot = s.autopilot,
			withdrawn = s.away or s.withdrawn,
		}
	end
	return out
end

return Seats
