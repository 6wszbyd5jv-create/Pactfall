--!strict
-- One-tap pact cards. A player picks a rival, a template and, for some templates, a province or
-- a third power; the rival gets Accept or Decline. Nothing is typed, so pacts work for players
-- who can't chat (age checks, chat off, filtered pairs) and for bots later. Pacts don't bind
-- orders: betrayal stays possible. Pure logic, tested in the luau CLI; the server keeps the
-- state and the client only shows it.

local Pacts = {}

export type Template = {
	id: string,
	text: string, -- %s is replaced by the province or power name
	needs: "province" | "faction" | nil,
}

Pacts.templates = {
	{ id = "peace", text = "Peace on our border" },
	{ id = "support", text = "Support me into %s", needs = "province" },
	{ id = "attack", text = "Let's both attack %s", needs = "province" },
	{ id = "bounce", text = "Bounce in %s", needs = "province" },
	{ id = "keepout", text = "Stay out of %s", needs = "province" },
	{ id = "ally", text = "Ally against %s", needs = "faction" },
} :: { Template }

Pacts.byId = {} :: { [string]: Template }
for _, t in Pacts.templates do
	Pacts.byId[t.id] = t
end

export type Pact = {
	id: number,
	from: string, -- faction ids
	to: string,
	template: string,
	arg: string?, -- province or faction id
	round: number,
	status: "pending" | "accepted" | "declined" | "expired",
	at: number,
}

export type State = {
	nextId: number,
	pacts: { [number]: Pact },
	lastSent: { [string]: number }, -- faction -> time
	config: { cooldown: number, maxPending: number },
}

function Pacts.new(): State
	return { nextId = 1, pacts = {}, lastSent = {}, config = { cooldown = 1.5, maxPending = 4 } }
end

-- The card's text, with names filled in by the caller's lookups.
function Pacts.describe(p: { template: string, arg: string? }, provinceName: (string) -> string, factionName: (string) -> string): string
	local t = Pacts.byId[p.template]
	if t == nil then
		return "?"
	end
	if t.needs == "province" then
		return string.format(t.text, provinceName(p.arg or "?"))
	elseif t.needs == "faction" then
		return string.format(t.text, factionName(p.arg or "?"))
	end
	return t.text
end

-- Check and record a proposal. map is a Core/Map BuiltMap; seated is the set of factions in play.
function Pacts.propose(state: State, map: any, seated: { [string]: boolean }, from: string, to: string, template: string, arg: string?, round: number, now: number): (Pact?, string?)
	local t = Pacts.byId[template]
	if t == nil then
		return nil, "unknown template"
	end
	if from == to or not seated[from] or not seated[to] then
		return nil, "bad power"
	end
	if t.needs == "province" then
		if typeof(arg) ~= "string" or map.provinces[arg] == nil then
			return nil, "pick a province"
		end
	elseif t.needs == "faction" then
		if typeof(arg) ~= "string" or map.factions[arg] == nil or arg == from or arg == to then
			return nil, "pick a power"
		end
	else
		arg = nil
	end
	local last = state.lastSent[from]
	if last and now - last < state.config.cooldown then
		return nil, "too fast"
	end
	local pending = 0
	for _, p in state.pacts do
		if p.from == from and p.status == "pending" then
			pending += 1
			if p.to == to and p.template == template and p.arg == arg then
				return nil, "already sent"
			end
		end
	end
	if pending >= state.config.maxPending then
		return nil, "too many waiting"
	end
	state.lastSent[from] = now
	local p: Pact = {
		id = state.nextId,
		from = from,
		to = to,
		template = template,
		arg = arg,
		round = round,
		status = "pending",
		at = now,
	}
	state.pacts[p.id] = p
	state.nextId += 1
	return p, nil
end

-- Only the receiving power answers, and only while the card is pending.
function Pacts.respond(state: State, faction: string, id: number, accept: boolean): (Pact?, string?)
	local p = state.pacts[id]
	if p == nil or p.to ~= faction then
		return nil, "not yours"
	end
	if p.status ~= "pending" then
		return nil, "already answered"
	end
	p.status = if accept then "accepted" else "declined"
	return p, nil
end

-- A new round: unanswered cards lapse, and answered ones older than keepRounds are dropped.
function Pacts.newRound(state: State, round: number, keepRounds: number?)
	for id, p in state.pacts do
		if p.status == "pending" and p.round < round then
			p.status = "expired"
		end
		if p.round < round - (keepRounds or 2) then
			state.pacts[id] = nil
		end
	end
end

-- The cards a power can see: the ones it sent or received.
function Pacts.visibleTo(state: State, faction: string): { Pact }
	local out = {}
	for _, p in state.pacts do
		if p.from == faction or p.to == faction then
			table.insert(out, p)
		end
	end
	table.sort(out, function(a: Pact, b: Pact): boolean
		return a.id > b.id
	end)
	return out
end

return Pacts
