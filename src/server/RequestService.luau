--!strict
-- Unit requests in a live game (rules in Core/Requests, bot dealing in Core/Favors).
-- GameService creates one and calls startRound / pins / finishRound around each round.
--
-- Remotes in ReplicatedStorage.Remotes:
--   SendRequest     (RemoteFunction) (unit, order) -> ok, why?   ask another power's unit
--   AnswerRequest   (RemoteFunction) (id, yes) -> ok, why?       the unit's owner answers
--   WithdrawRequest (RemoteFunction) (id) -> ok, why?            the asker takes it back
--   GetRequests     (RemoteFunction) () -> view                   this player's view now
--   RequestsChanged (RemoteEvent)    server -> client: (view, event?)
-- A view holds only what that player may see: the requests they sent or received this round
-- (never whether the other side means to keep a Yes) and their tally with every power.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Core = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Core")
local Requests = require(Core:WaitForChild("Requests"))
local Favors = require(Core:WaitForChild("Favors"))
local Bot = require(Core:WaitForChild("Bot"))

export type Hooks = {
	map: any,
	game: () -> any, -- the Blitz game, or nil
	isOrders: () -> boolean, -- orders are open
	factionOf: (Player) -> string?,
	playerOf: (string) -> Player?, -- the person playing a power, if present
	isBot: (string) -> boolean, -- a full bot plays this power (it answers requests)
	withdrawn: (string) -> boolean, -- the power's player left: nobody answers
	relations: () -> any, -- the bots' Bot.Relations
	log: (...any) -> (),
}

local RequestService = {}
RequestService.__index = RequestService

local function remote(folder: Instance, class: string, name: string): any
	local r = folder:FindFirstChild(name) or Instance.new(class)
	r.Name = name
	r.Parent = folder
	return r
end

function RequestService.new(hooks: Hooks)
	local self = setmetatable({}, RequestService) :: any
	self.hooks = hooks
	self.state = Requests.new()
	self.favors = Favors.new()
	self.round = 0
	self.plans = {} -- bot -> its own planned orders by unit, this round
	self.pins = {} -- bot -> unit -> order it will give no matter what
	self.rng = Bot.rng(math.random(1, 2 ^ 30))
	self.events = {} :: { [string]: { any } } -- faction -> results of the last round to show

	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	local SendRequest = remote(remotes, "RemoteFunction", "SendRequest")
	local AnswerRequest = remote(remotes, "RemoteFunction", "AnswerRequest")
	local WithdrawRequest = remote(remotes, "RemoteFunction", "WithdrawRequest")
	local GetRequests = remote(remotes, "RemoteFunction", "GetRequests")
	self.changed = remote(remotes, "RemoteEvent", "RequestsChanged")

	SendRequest.OnServerInvoke = function(player: Player, unit: any, order: any)
		local f = hooks.factionOf(player)
		if f == nil then
			return false, "not seated"
		end
		if typeof(unit) ~= "string" then
			return false, "pick a unit"
		end
		return self:send(f, unit, order)
	end
	AnswerRequest.OnServerInvoke = function(player: Player, id: any, yes: any)
		local f = hooks.factionOf(player)
		if f == nil or typeof(id) ~= "number" then
			return false, "not yours"
		end
		return self:answer(f, id, yes == true)
	end
	WithdrawRequest.OnServerInvoke = function(player: Player, id: any)
		local f = hooks.factionOf(player)
		if f == nil or typeof(id) ~= "number" then
			return false, "not yours"
		end
		local r, why = Requests.withdraw(self.state, f, id)
		if r == nil then
			return false, why
		end
		self:push(r.from)
		self:push(r.to, { kind = "withdrawn", id = r.id })
		return true, nil
	end
	GetRequests.OnServerInvoke = function(player: Player)
		local f = hooks.factionOf(player)
		return if f then self:view(f) else nil
	end
	return self
end

-- A new game.
function RequestService.reset(self: any)
	self.state = Requests.new()
	self.favors = Favors.new()
	self.round, self.plans, self.pins, self.events = 0, {}, {}, {}
	for _, p in Players:GetPlayers() do
		local f = self.hooks.factionOf(p)
		if f then
			self:push(f)
		end
	end
end

function RequestService.view(self: any, f: string): any
	local list = {}
	for _, r in Requests.visibleTo(self.state, f, self.round) do
		table.insert(list, {
			id = r.id,
			from = r.from,
			to = r.to,
			unit = r.unit,
			order = r.order,
			status = r.status,
			outcome = r.outcome,
			conflicts = if r.to == f and r.status == "pending" then #Requests.conflicts(self.state, r.id) else nil,
		})
	end
	local tally = {}
	for _, fa in self.hooks.map.def.factions do
		if fa.id ~= f then
			local p = Requests.pair(self.state, f, fa.id)
			if p.theyKept + p.theyBroke + p.youKept + p.youBroke > 0 then
				tally[fa.id] = p
			end
		end
	end
	return { round = self.round, you = f, requests = list, tally = tally, results = self.events[f] }
end

function RequestService.push(self: any, f: string, event: any?)
	local p = self.hooks.playerOf(f)
	if p then
		self.changed:FireClient(p, self:view(f), event)
	end
end

function RequestService.pushAll(self: any)
	for _, fa in self.hooks.map.def.factions do
		self:push(fa.id)
	end
end

-- The bot's own orders for this round, planned once (the plan it prices requests against).
function RequestService.planFor(self: any, bot: string): { [string]: any }
	local plan = self.plans[bot]
	if plan then
		return plan
	end
	plan = {}
	local g = self.hooks.game()
	if g then
		local ok, sub = pcall(Bot.submission, g, bot, Bot.rng(self.rng(2 ^ 30)), nil, self.hooks.relations(), nil)
		if ok and sub then
			for _, o in sub.orders do
				plan[o.unit] = o
			end
		end
	end
	self.plans[bot] = plan
	return plan
end

function RequestService.send(self: any, from: string, unit: string, order: any): (boolean, string?)
	local hooks = self.hooks
	local g = hooks.game()
	if g == nil or not hooks.isOrders() then
		return false, "requests open during the round"
	end
	local u = g.units[unit]
	if u and hooks.withdrawn(u.faction) then
		return false, hooks.map.factions[u.faction].name .. " has withdrawn from negotiations."
	end
	local r, why = Requests.send(self.state, hooks.map, g.units, from, unit, order, self.round, workspace:GetServerTimeNow())
	if r == nil then
		return false, why
	end
	hooks.log("request", r.id, from, "->", r.to, unit, r.order.type, r.order.to or "")
	self:push(from)
	self:push(r.to, { kind = "request", id = r.id })
	if hooks.isBot(r.to) then
		local id = r.id
		task.delay(1.2 + self.rng() * 1.8, function()
			self:botAnswer(id)
		end)
	end
	return true
end

function RequestService.botAnswer(self: any, id: number)
	local r = self.state.list[id]
	local g = self.hooks.game()
	if r == nil or r.status ~= "pending" or g == nil or not self.hooks.isOrders() then
		return
	end
	local bot = r.to
	local a = Favors.answer(self.favors, self.state, g, self.hooks.relations(), bot, r.from, r.order, self:planFor(bot), self.rng)
	Requests.respond(self.state, bot, id, a.yes)
	if a.yes and a.honest then
		self.pins[bot] = self.pins[bot] or {}
		self.pins[bot][r.unit] = r.order
	end
	self.hooks.log("bot", bot, if a.yes then "says yes" else "says no", "to", r.from, "(" .. a.price .. (if a.yes and not a.honest then ", lying" else "") .. ")")
	self:push(r.from, { kind = "answer", id = id })
	self:push(bot)
end

function RequestService.answer(self: any, f: string, id: number, yes: boolean): (boolean, string?)
	if not self.hooks.isOrders() then
		return false, "requests open during the round"
	end
	local r, why = Requests.respond(self.state, f, id, yes)
	if r == nil then
		return false, why
	end
	if r.bot then
		Favors.noteAnswer(self.favors, r.from, f, yes)
		if yes and r.bot.move then
			self.pins[r.from] = self.pins[r.from] or {}
			self.pins[r.from][r.bot.move.unit] = r.bot.move -- it makes the attack it asked help for
		end
	end
	self:push(f)
	self:push(r.from, { kind = "answer", id = id })
	return true
end

-- A round opens. people: powers whose players are here to answer. askAfter: seconds until bots
-- may ask (after the replay has played), so their cards don't cover the replay.
function RequestService.startRound(self: any, round: number, people: { string }, bots: { string }, askAfter: number)
	self.round = round
	self.plans, self.pins = {}, {}
	Requests.newRound(self.state, round)
	Favors.newRound(self.favors)
	self:pushAll()
	if #people == 0 then
		return
	end
	task.delay(askAfter + 4 + self.rng() * 6, function()
		local g = self.hooks.game()
		if g == nil or self.round ~= round or not self.hooks.isOrders() then
			return
		end
		local askedAlready: { [string]: boolean } = {} -- at most one bot request per person per round
		for _, bot in bots do
			local here = {}
			for _, f in people do
				if not askedAlready[f] then
					table.insert(here, f)
				end
			end
			for _, ask in Favors.asks(self.favors, g, self.hooks.relations(), bot, self:planFor(bot), here, self.rng) do
				self.state.lastSent[bot] = nil
				local r = Requests.send(self.state, self.hooks.map, g.units, bot, ask.unit, ask.order, round, workspace:GetServerTimeNow())
				if r then
					r.bot = { move = ask.move }
					askedAlready[ask.to] = true
					self.hooks.log("bot", bot, "asks", ask.to, "for", ask.unit, "->", ask.order.to)
					self:push(bot)
					self:push(ask.to, { kind = "request", id = r.id })
				end
			end
		end
	end)
end

-- Orders the bots must give this round (promises kept, attacks they asked help for).
function RequestService.pinsFor(self: any): { [string]: { [string]: any } }
	return self.pins
end

-- The round's orders are in. subs: faction -> submission; startUnits: the board as the round
-- began; void(f): the power's player wasn't really playing. Returns the broken promises for
-- the replay.
function RequestService.finishRound(self: any, subs: { [string]: any }, startUnits: any, void: (string) -> boolean): { any }
	local orders: { [string]: any } = {}
	local gone: { [string]: boolean } = {}
	for _, sub in subs do
		for _, o in sub.orders or {} do
			orders[o.unit] = o
		end
		for _, at in sub.disbands or {} do
			gone[at] = true
		end
	end
	local judged = Requests.judge(self.state, self.round, startUnits, orders, void, gone)
	Favors.afterJudge(self.favors, judged, self.hooks.isBot)
	local broken = {}
	self.events = {}
	for _, j in judged do
		if j.outcome ~= "void" then
			for _, f in { j.from, j.to } do
				self.events[f] = self.events[f] or {}
				table.insert(self.events[f], { from = j.from, to = j.to, unit = j.unit, order = j.order, outcome = j.outcome })
			end
		end
		if j.outcome == "broken" then
			table.insert(broken, {
				by = j.to,
				against = j.from,
				at = j.unit,
				unit = j.unit,
				order = j.order,
				what = Requests.describe(self.hooks.map, startUnits, j.order),
			})
		end
		self.hooks.log("promise", j.to, "to", j.from, j.unit, j.outcome)
	end
	self:pushAll()
	return broken
end

-- Every power's promises kept and broken this game.
function RequestService.totals(self: any): { [string]: any }
	return Requests.totals(self.state)
end

return RequestService
