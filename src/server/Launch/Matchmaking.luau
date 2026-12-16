--!strict
-- Cross-server matchmaking on MemoryStoreService.
--
-- Every server can take tickets (Matchmaking:enqueue). One server at a time holds a short
-- lock and forms matches with Shared/Launch/Matchmaker; for each match it reserves a fresh
-- server and writes an assignment per ticket. Each server polls the assignments for its
-- own tickets and teleports those players with the match's teleport data. The reserved
-- server reads that data (see GameService) to set the queue (press or gunboat) and how
-- many people to wait for before bots fill the rest.
--
-- Roblox services are passed in, so tests/launch.luau runs this against an in-memory fake.

local Matchmaker: any
if script then
	Matchmaker = require((game :: any):GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Launch"):WaitForChild("Matchmaker"))
else
	Matchmaker = require("../../shared/Launch/Matchmaker")
end

export type Deps = {
	memory: any, -- MemoryStoreService (GetSortedMap)
	reserve: () -> string, -- reserves a server, returns its access code
	teleport: (userIds: { number }, accessCode: string, data: any) -> (),
	now: () -> number,
	jobId: string,
	newId: () -> string,
	ascending: any, -- Enum.SortDirection.Ascending
	config: { [string]: any }?, -- Matchmaker config
	warn: ((...any) -> ())?,
}

local TICKET_TTL = 600
local ASSIGN_TTL = 120
local LOCK_SECONDS = 10

local Matchmaking = {}
Matchmaking.__index = Matchmaking

export type Service = typeof(setmetatable(
	{} :: {
		deps: Deps,
		tickets: any,
		assignments: any,
		lock: any,
		mine: { [string]: { userIds: { number }, queue: string } }, -- tickets taken on this server
	},
	Matchmaking
))

function Matchmaking.new(deps: Deps): any
	local self = setmetatable({
		deps = deps,
		tickets = deps.memory:GetSortedMap("PactfallTickets_v1"),
		assignments = deps.memory:GetSortedMap("PactfallAssignments_v1"),
		lock = deps.memory:GetSortedMap("PactfallMatchmakerLock_v1"),
		mine = {},
	}, Matchmaking)
	return self
end

local function try(self: Service, what: string, fn: () -> ...any): (boolean, any)
	local ok, res = pcall(fn)
	if not ok and self.deps.warn then
		self.deps.warn("[Pactfall] matchmaking", what, "failed:", res)
	end
	return ok, res
end

-- Queues a party. Returns the ticket id, or nil if the store refused it.
function Matchmaking.enqueue(self: Service, userIds: { number }, queue: string, rating: number?, canChat: boolean?): string?
	local id = self.deps.newId()
	local now = self.deps.now()
	local ticket = { id = id, userIds = userIds, queue = queue, createdAt = now, rating = rating, canChat = canChat }
	local ok = try(self, "enqueue", function()
		self.tickets:SetAsync(id, ticket, TICKET_TTL, now)
	end)
	if not ok then
		return nil
	end
	self.mine[id] = { userIds = userIds, queue = queue }
	return id
end

function Matchmaking.cancel(self: Service, ticketId: string)
	self.mine[ticketId] = nil
	try(self, "cancel", function()
		self.tickets:RemoveAsync(ticketId)
	end)
end

-- The ticket on this server that holds `userId`, if any.
function Matchmaking.ticketOf(self: Service, userId: number): string?
	for id, t in self.mine do
		if table.find(t.userIds, userId) then
			return id
		end
	end
	return nil
end

-- Takes or renews the matchmaker lock. Only the holder forms matches.
function Matchmaking.lead(self: Service): boolean
	local now = self.deps.now()
	local job = self.deps.jobId
	local ok, res = try(self, "lock", function()
		return self.lock:UpdateAsync("lock", function(old: any): any
			if old == nil or old.job == job or old.expires < now then
				return { job = job, expires = now + LOCK_SECONDS }
			end
			return nil
		end, LOCK_SECONDS * 2)
	end)
	return ok and res ~= nil and res.job == job
end

-- On the lock holder: reads the shared queue and starts every match that is ready.
-- Returns the matches started.
function Matchmaking.form(self: Service): { any }
	if not self:lead() then
		return {}
	end
	local ok, entries = try(self, "read queue", function()
		return self.tickets:GetRangeAsync(self.deps.ascending, 100)
	end)
	if not ok or entries == nil then
		return {}
	end
	local tickets = {}
	for _, e in entries do
		if typeof(e.value) == "table" then
			table.insert(tickets, e.value)
		end
	end
	local matches, rejected = Matchmaker.form(tickets, self.deps.now(), self.deps.config)
	local started = {}
	for _, m in matches do
		local okReserve, code = try(self, "reserve", self.deps.reserve)
		if okReserve and code then
			local matchId = self.deps.newId()
			local data = { matchId = matchId, queue = m.queue, expected = m.userIds, bots = m.bots }
			for _, tid in m.tickets do
				try(self, "assign", function()
					self.assignments:SetAsync(tid, { accessCode = code, data = data }, ASSIGN_TTL)
				end)
				try(self, "dequeue", function()
					self.tickets:RemoveAsync(tid)
				end)
			end
			table.insert(started, m)
		end
	end
	for _, tid in rejected do
		try(self, "reject", function()
			self.assignments:SetAsync(tid, { error = "party too large" }, ASSIGN_TTL)
			self.tickets:RemoveAsync(tid)
		end)
	end
	return started
end

-- On every server: teleports the players of this server's tickets that have a match.
-- Returns { [ticketId] = assignment } for the tickets that were handled.
function Matchmaking.poll(self: Service): { [string]: any }
	local done = {}
	for id, t in self.mine do
		local ok, a = try(self, "poll", function()
			return self.assignments:GetAsync(id)
		end)
		if ok and a then
			self.mine[id] = nil
			done[id] = a
			try(self, "clear assignment", function()
				self.assignments:RemoveAsync(id)
			end)
			if a.accessCode then
				try(self, "teleport", function()
					self.deps.teleport(t.userIds, a.accessCode, a.data)
				end)
			end
		end
	end
	return done
end

-- One tick: form matches (servers with tickets compete for the lock) and deliver assignments.
function Matchmaking.step(self: Service)
	if next(self.mine) then
		self:form()
	end
	self:poll()
end

return Matchmaking
