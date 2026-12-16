--!strict
-- Runs the bots that stand in for missing players in a live game.
--
-- Bots use the pact-capable bots from Core/Bot: they keep pacts with each other, pick one
-- enemy at a time and gang up on a runaway leader. They never make pacts with people,
-- because a person can't see or agree to a bot's pact; to a bot, every person is a power
-- it may fight. Bots follow people on the peace switch: once most surviving people are on
-- peace, every bot switches to peace too, so bots can't keep a game going that the people
-- want to end, nor end one the people want to keep playing.

local Bot: any, Blitz: any
if script then
	local Core = (script :: any).Parent.Parent:WaitForChild("Core")
	Bot = require(Core:WaitForChild("Bot"))
	Blitz = require(Core:WaitForChild("Blitz"))
else
	Bot = require("../Core/Bot")
	Blitz = require("../Core/Blitz")
end

export type Controller = {
	rng: (n: number?) -> number,
	relations: any, -- Bot.Relations
	before: any?, -- board at the start of the round, for updateRelations
}

local BotSeats = {}

function BotSeats.new(map: any, seed: number, diplomacy: any?): Controller
	local rng = Bot.rng(seed)
	return { rng = rng, relations = Bot.newRelations(map, rng, diplomacy), before = nil }
end

-- Removes every pact that involves a person's seat.
local function dropHumanPacts(rel: any, isHuman: (string) -> boolean)
	for f, set in rel.allies do
		for g in table.clone(set) do
			if isHuman(f) or isHuman(g) then
				set[g] = nil
				if rel.allies[g] then
					rel.allies[g][f] = nil
				end
			end
		end
	end
end

-- Submissions for the bot-played factions this round. Bots choose one after another in a
-- random order and each sees the orders its partners already chose, as in Bot.playGame.
function BotSeats.submissions(ctrl: Controller, game: any, factions: { string }, isHuman: (string) -> boolean): { [string]: any }
	dropHumanPacts(ctrl.relations, isHuman)
	ctrl.before = { units = game.units, owners = game.owners }
	local alive = Blitz.survivors(game)
	local order = {}
	for _, f in factions do
		if table.find(alive, f) then
			table.insert(order, f)
		end
	end
	for k = #order, 2, -1 do
		local j = ctrl.rng(k)
		order[k], order[j] = order[j], order[k]
	end
	local subs = {}
	for _, f in order do
		local seen = {}
		for g in ctrl.relations.allies[f] or {} do
			for _, o in (subs[g] and subs[g].orders) or {} do
				table.insert(seen, o)
			end
		end
		subs[f] = Bot.submission(game, f, ctrl.rng, nil, ctrl.relations, seen)
	end
	return subs
end

-- Retreat picks for the bot-played factions' dislodged units: the option closest to one of
-- their own strongholds, so a bot falls back home instead of wandering off at random.
function BotSeats.retreats(ctrl: Controller, game: any, factions: { string }): { [string]: string }
	local out = {}
	local pending = game.pending
	if pending == nil then
		return out
	end
	local mine = {}
	for _, f in factions do
		mine[f] = true
	end
	for at, d in pending.resolution.dislodged do
		local f = d.unit.faction
		local opts = pending.retreatOptions[at] or {}
		if mine[f] and #opts > 0 then
			local best, bestScore = nil, -math.huge
			for _, to in opts do
				local score = ctrl.rng() * 0.5
				local p = game.map.provinces[to]
				if game.owners[to] == f then
					score += 3
				elseif p and p.stronghold and game.owners[to] == nil then
					score += 2
				elseif p and p.home == f then
					score += 2
				end
				if score > bestScore then
					best, bestScore = to, score
				end
			end
			out[at] = best
		end
	end
	return out
end

-- Bots set their peace switch to match most of the surviving people. With nobody left,
-- bots stay at war (the game plays out).
function BotSeats.followPeace(game: any, botFactions: { string }, humanFactions: { string })
	local alive = Blitz.survivors(game)
	local people, onPeace = 0, 0
	for _, f in humanFactions do
		if table.find(alive, f) then
			people += 1
			if game.peace[f] then
				onPeace += 1
			end
		end
	end
	local peace = people > 0 and onPeace * 2 > people
	for _, f in botFactions do
		Blitz.setPeace(game, f, peace)
	end
end

-- After the round is finished: pacts break or form and enemies are picked, from what
-- every power (people included) did.
function BotSeats.afterRound(ctrl: Controller, game: any, orders: { [string]: { any } }, isHuman: (string) -> boolean)
	if game.over then
		return
	end
	Bot.updateRelations(ctrl.relations, game, ctrl.rng, orders, ctrl.before)
	dropHumanPacts(ctrl.relations, isHuman)
end

return BotSeats
