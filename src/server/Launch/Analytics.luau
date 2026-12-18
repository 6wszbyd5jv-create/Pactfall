--!strict
-- Funnel tracking with Roblox's AnalyticsService (Creator Hub > Analytics > Funnels).
-- Three funnels show where people drop off:
--
--   Onboarding (once per player, ever): Arrived, Took a seat, First order, Finished round 1,
--     Finished a game, Started a second game
--   Match (one session per game): Seated, First order, Round 1 done, Halfway, Game finished,
--     Stayed for another
--   Lobby (one session per lobby visit): Entered lobby, Stepped in a booth, Match found
--
-- plus two custom events: GameFinished (value = place) and LeftMidGame (value = round).
--
-- Roblox only records events from live servers, never Studio; here a nil sink means "don't
-- send" while still remembering what would have gone out (`sent`), which the tests read.
-- Each step goes out once per player and session: repeats would only eat the rate limit.

local Analytics = {}

Analytics.ONBOARDING = { "Arrived", "Took a seat", "First order", "Finished round 1", "Finished a game", "Started a second game" }
Analytics.FUNNELS = {
	Match = { "Seated", "First order", "Round 1 done", "Halfway", "Game finished", "Stayed for another" },
	Lobby = { "Entered lobby", "Stepped in a booth", "Match found" },
}

export type Sink = {
	LogOnboardingFunnelStepEvent: (any, any, number, string) -> (),
	LogFunnelStepEvent: (any, any, string, string, number, string) -> (),
	LogCustomEvent: (any, any, string, number) -> (),
}

export type Sent = { kind: string, userId: number, funnel: string?, session: string?, step: number?, name: string, value: number? }

export type Tracker = {
	sink: Sink?,
	warn: ((...any) -> ())?,
	seen: { [string]: boolean },
	sent: { Sent },
	onboarding: (self: Tracker, player: any, name: string) -> boolean,
	funnel: (self: Tracker, player: any, funnel: string, session: string, name: string) -> boolean,
	event: (self: Tracker, player: any, name: string, value: number?) -> (),
	forget: (self: Tracker, userId: number) -> (),
}

local function stepOf(list: { string }, name: string): number?
	return table.find(list, name)
end

local function call(self: Tracker, fn: () -> ())
	if self.sink == nil then
		return
	end
	local ok, err = pcall(fn)
	if not ok and self.warn then
		self.warn("[Pactfall analytics]", err)
	end
end

local function onboarding(self: Tracker, player: any, name: string): boolean
	local step = stepOf(Analytics.ONBOARDING, name)
	assert(step, "unknown onboarding step " .. name)
	local key = player.UserId .. "|onboarding|" .. step
	if self.seen[key] then
		return false
	end
	self.seen[key] = true
	table.insert(self.sent, { kind = "onboarding", userId = player.UserId, step = step, name = name })
	call(self, function()
		local sink = self.sink :: any
		sink:LogOnboardingFunnelStepEvent(player, step, name)
	end)
	return true
end

local function funnel(self: Tracker, player: any, funnelName: string, session: string, name: string): boolean
	local list = Analytics.FUNNELS[funnelName]
	assert(list, "unknown funnel " .. funnelName)
	local step = stepOf(list, name)
	assert(step, "unknown step " .. name .. " in " .. funnelName)
	local key = player.UserId .. "|" .. funnelName .. "|" .. session .. "|" .. step
	if self.seen[key] then
		return false
	end
	self.seen[key] = true
	table.insert(self.sent, { kind = "funnel", userId = player.UserId, funnel = funnelName, session = session, step = step, name = name })
	call(self, function()
		local sink = self.sink :: any
		sink:LogFunnelStepEvent(player, funnelName, session, step, name)
	end)
	return true
end

local function event(self: Tracker, player: any, name: string, value: number?)
	table.insert(self.sent, { kind = "event", userId = player.UserId, name = name, value = value or 1 })
	call(self, function()
		local sink = self.sink :: any
		sink:LogCustomEvent(player, name, value or 1)
	end)
end

-- Drop what we remember about someone who left (their next visit may be a new session).
local function forget(self: Tracker, userId: number)
	local prefix = userId .. "|"
	for key in self.seen do
		if string.sub(key, 1, #prefix) == prefix and not string.find(key, "|onboarding|", 1, true) then
			self.seen[key] = nil
		end
	end
	-- the log is only for tests; keep it from growing forever on a long-lived server
	if #self.sent > 500 then
		self.sent = {}
	end
end

function Analytics.new(sink: Sink?, warnFn: ((...any) -> ())?): Tracker
	return {
		sink = sink,
		warn = warnFn,
		seen = {},
		sent = {},
		onboarding = onboarding,
		funnel = funnel,
		event = event,
		forget = forget,
	}
end

return Analytics
