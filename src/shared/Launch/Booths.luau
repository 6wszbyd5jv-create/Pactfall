--!strict
-- Queue booths in the lobby: walk into the Talk booth or the Silent booth to find a game.
--
-- Everyone standing in a booth together queues together, so friends who walk in at the
-- same time always land in the same game. The first person in starts a short countdown;
-- the booth sends its group when the countdown ends or the booth is full. A sent group
-- becomes one matchmaking ticket ("searching"). Anyone who walks out of a searching booth
-- leaves the search; the rest keep searching as a new ticket. The server replaces the
-- ticket; this module only decides who is in which group.
--
-- Pure: tested by tests/launch.luau.

export type Booth = {
	id: string,
	queue: string, -- "press" (talk) | "gunboat" (silent)
	capacity: number,
	countdown: number,
	members: { number }, -- userIds standing in the booth, in arrival order
	startsAt: number?, -- when the countdown ends (nil = empty or searching)
	searching: { number }?, -- the group sent to matchmaking
	ticket: string?, -- its ticket id
}

-- kind "send": queue `userIds` together in `queue`; kind "cancel": drop `ticket`.
export type Event = { kind: string, booth: string, queue: string?, userIds: { number }?, ticket: string? }

local Booths = {}

function Booths.new(id: string, queue: string, capacity: number?, countdown: number?): Booth
	return {
		id = id,
		queue = queue,
		capacity = capacity or 5,
		countdown = countdown or 10,
		members = {},
		startsAt = nil,
		searching = nil,
		ticket = nil,
	}
end

local function sameSet(a: { number }, b: { number }): boolean
	if #a ~= #b then
		return false
	end
	for _, x in a do
		if not table.find(b, x) then
			return false
		end
	end
	return true
end

-- Updates a booth from who is standing in it now. Returns what the server should do.
function Booths.update(b: Booth, inside: { number }, now: number): { Event }
	local events: { Event } = {}
	-- keep arrival order: old members still inside, then newcomers
	local members = {}
	for _, uid in b.members do
		if table.find(inside, uid) then
			table.insert(members, uid)
		end
	end
	for _, uid in inside do
		if not table.find(members, uid) then
			table.insert(members, uid)
		end
	end
	b.members = members

	if b.searching then
		-- someone walked out (or in): the search changes to the people inside now
		if not sameSet(b.searching, members) then
			if b.ticket then
				table.insert(events, { kind = "cancel", booth = b.id, ticket = b.ticket })
			end
			b.searching, b.ticket = nil, nil
			if #members > 0 then
				-- go straight back to searching with the new group: they already waited
				b.searching = table.clone(members)
				table.insert(events, { kind = "send", booth = b.id, queue = b.queue, userIds = table.clone(members) })
			end
		end
		return events
	end

	if #members == 0 then
		b.startsAt = nil
		return events
	end
	if b.startsAt == nil then
		b.startsAt = now + b.countdown
	end
	if #members >= b.capacity or now >= (b.startsAt :: number) then
		b.startsAt = nil
		b.searching = table.clone(members)
		table.insert(events, { kind = "send", booth = b.id, queue = b.queue, userIds = table.clone(members) })
	end
	return events
end

-- The server queued a group; remember its ticket (nil = the queue refused it).
function Booths.ticketed(b: Booth, userIds: { number }, ticket: string?)
	if b.searching and sameSet(b.searching, userIds) then
		b.ticket = ticket
		if ticket == nil then
			b.searching = nil -- try again on the next countdown
		end
	end
end

-- The group's match was found (they are being teleported): the booth starts over.
function Booths.matched(b: Booth, ticket: string)
	if b.ticket == ticket then
		b.searching, b.ticket, b.startsAt = nil, nil, nil
	end
end

-- For the booth's sign: "3/5", a countdown or "Finding players".
function Booths.status(b: Booth, now: number): { count: number, capacity: number, secondsLeft: number?, searching: boolean }
	return {
		count = #b.members,
		capacity = b.capacity,
		secondsLeft = if b.startsAt then math.max(0, math.ceil(b.startsAt - now)) else nil,
		searching = b.searching ~= nil,
	}
end

return Booths
