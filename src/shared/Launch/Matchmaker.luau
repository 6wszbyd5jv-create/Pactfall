--!strict
-- Forms matches from queued tickets. Pure: Launch/Matchmaking (server) stores the tickets
-- in MemoryStore so every server shares one queue, and calls `form` on one server at a time.
--
-- A ticket is a party (one person, or friends queueing together) for one queue:
--   "press"   talks allowed (chat, rooms, pact cards)
--   "gunboat" no talking at all; orders only
-- Parties are never split. The oldest ticket always starts the next match: others join it
-- if they fit and their rating is close enough (the window widens the longer the oldest
-- has waited). A full match goes at once; a partial one goes once the oldest ticket has
-- waited `fillAfter` seconds, and bots take the empty seats. No one waits long.

export type Ticket = {
	id: string,
	userIds: { number },
	queue: string, -- "press" | "gunboat"
	createdAt: number,
	rating: number?,
	canChat: boolean?, -- false if anyone in the party can't use chat
}

export type Match = {
	queue: string,
	tickets: { string },
	userIds: { number },
	bots: number,
}

export type Config = {
	seats: number, -- powers on the map
	fillAfter: number, -- seconds before bots fill a partial match
	ratingWindow: number, -- rating gap allowed at once
	ratingWiden: number, -- extra gap allowed per second the oldest ticket has waited
	minHumans: number, -- people needed before bots fill (1 = a solo player gets a game)
}

local Matchmaker = {}

Matchmaker.queues = { "press", "gunboat" }
Matchmaker.defaults = {
	seats = 5,
	fillAfter = 15,
	ratingWindow = 200,
	ratingWiden = 20,
	minHumans = 1,
} :: Config

-- Which queue a ticket should go in. Anyone who can't chat would sit silent in a press
-- game, so a party with such a player defaults to gunboat unless it asked for press.
function Matchmaker.queueFor(requested: string?, canChat: boolean): string
	if requested == "press" or requested == "gunboat" then
		return requested
	end
	return if canChat then "press" else "gunboat"
end

local function config(c: { [string]: any }?): Config
	local cfg = table.clone(Matchmaker.defaults) :: any
	for k, v in c or {} do
		cfg[k] = v
	end
	return cfg
end

-- Returns the matches to start now, and the ids of tickets that can never fit (a party
-- larger than the map).
function Matchmaker.form(tickets: { Ticket }, now: number, c: { [string]: any }?): ({ Match }, { string })
	local cfg = config(c)
	local matches: { Match } = {}
	local rejected: { string } = {}
	for _, queue in Matchmaker.queues do
		local pool: { Ticket } = {}
		for _, t in tickets do
			if t.queue == queue then
				if #t.userIds > cfg.seats or #t.userIds == 0 then
					table.insert(rejected, t.id)
				else
					table.insert(pool, t)
				end
			end
		end
		table.sort(pool, function(a: Ticket, b: Ticket)
			if a.createdAt ~= b.createdAt then
				return a.createdAt < b.createdAt
			end
			return a.id < b.id
		end)
		local used: { [string]: boolean } = {}
		for i, first in pool do
			if not used[first.id] then
				local waited = now - first.createdAt
				local window = cfg.ratingWindow + cfg.ratingWiden * math.max(waited, 0)
				local base = first.rating or 1000
				local group = { first }
				local size = #first.userIds
				for j = i + 1, #pool do
					local t = pool[j]
					if size >= cfg.seats then
						break
					end
					if not used[t.id] and size + #t.userIds <= cfg.seats
						and math.abs((t.rating or 1000) - base) <= window then
						table.insert(group, t)
						size += #t.userIds
					end
				end
				if size >= cfg.seats or (waited >= cfg.fillAfter and size >= cfg.minHumans) then
					local m: Match = { queue = queue, tickets = {}, userIds = {}, bots = cfg.seats - size }
					for _, t in group do
						used[t.id] = true
						table.insert(m.tickets, t.id)
						for _, uid in t.userIds do
							table.insert(m.userIds, uid)
						end
					end
					table.insert(matches, m)
				end
			end
		end
	end
	return matches, rejected
end

-- Seconds until the oldest ticket in the queue gets a game (0 = now), for "starting in" text.
function Matchmaker.eta(ticket: Ticket, now: number, c: { [string]: any }?): number
	local cfg = config(c)
	return math.max(0, cfg.fillAfter - (now - ticket.createdAt))
end

return Matchmaker
