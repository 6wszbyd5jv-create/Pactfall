--!strict
-- Runs the bots that stand in for missing players in a live game.
--
-- Bots use the pact-capable bots from Core/Bot: they keep pacts with each other, pick one
-- enemy at a time and gang up on a runaway leader. They never make pacts with people,
-- because a person can't see or agree to a bot's pact; to a bot, every person is a power
-- it may fight. Bots follow people on the peace switch: once most surviving people are on
-- peace, every bot switches to peace too, so bots can't keep a game going that the people
-- want to end, nor end one the people want to keep playing.
--
-- Two kinds of bot seat:
--   * A power nobody ever played this game (an empty seat at the start) gets a full bot. It
--     plays to win, in silence ("sends no envoy").
--   * A power whose player left, went idle or just took the seat over gets a caretaker
--     ("Meridia has withdrawn from negotiations"). A caretaker keeps the position for the
--     player: no pacts, no new wars, it grabs free strongholds, guards and wins back its
--     homes, and fights back only against powers that attacked it, until they have left it
--     alone for Bot.forgiveAfter rounds. People can read it from its moves alone.

local Bot: any, Blitz: any, Favors: any
if script then
	local Core = (script :: any).Parent.Parent:WaitForChild("Core")
	Bot = require(Core:WaitForChild("Bot"))
	Blitz = require(Core:WaitForChild("Blitz"))
	Favors = require(Core:WaitForChild("Favors"))
else
	Bot = require("../Core/Bot")
	Blitz = require("../Core/Blitz")
	Favors = require("../Core/Favors")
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

-- Removes every pact that involves a person's seat (or a caretaker's).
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

-- Marks which powers get a caretaker (see the top of this file) and keeps their pacts and
-- enemies in line with it.
local function setCaretakers(ctrl: Controller, game: any, isHuman: (string) -> boolean, isCaretaker: ((string) -> boolean)?)
	local rel = ctrl.relations
	local set = {}
	for _, fa in game.map.def.factions do
		if isCaretaker and isCaretaker(fa.id) then
			set[fa.id] = true
		end
	end
	rel.caretakers = set
	dropHumanPacts(rel, function(f: string): boolean
		return isHuman(f) or set[f] == true
	end)
	local alive = Blitz.survivors(game)
	for f in set do
		local enemies = {}
		for g in Bot.grudges(rel, f) do
			if table.find(alive, g) then
				enemies[g] = true
			end
		end
		rel.enemies[f] = enemies
	end
end

-- Powers a caretaker is fighting back against, in map order.
function BotSeats.grudges(ctrl: Controller, game: any, faction: string): { string }
	local g = Bot.grudges(ctrl.relations, faction)
	local alive = Blitz.survivors(game)
	local out = {}
	for _, fa in game.map.def.factions do
		if g[fa.id] and table.find(alive, fa.id) then
			table.insert(out, fa.id)
		end
	end
	return out
end

-- Submissions for the bot-played factions this round. Bots choose one after another in a
-- random order and each sees the orders its partners already chose, as in Bot.playGame.
-- `isCaretaker` says which powers get a caretaker instead of a full bot. `pins`: orders a bot
-- gives no matter what (promises it made to people, attacks it asked them to support; see
-- Core/Favors), by faction and unit.
function BotSeats.submissions(
	ctrl: Controller,
	game: any,
	factions: { string },
	isHuman: (string) -> boolean,
	isCaretaker: ((string) -> boolean)?,
	pins: { [string]: { [string]: any } }?
): { [string]: any }
	setCaretakers(ctrl, game, isHuman, isCaretaker)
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
		local mine = pins and pins[f]
		if mine and not (isCaretaker and isCaretaker(f)) then
			subs[f].orders = Favors.applyPins(subs[f].orders, mine)
		end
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
function BotSeats.afterRound(
	ctrl: Controller,
	game: any,
	orders: { [string]: { any } },
	isHuman: (string) -> boolean,
	isCaretaker: ((string) -> boolean)?
)
	if game.over then
		return
	end
	setCaretakers(ctrl, game, isHuman, isCaretaker)
	Bot.updateRelations(ctrl.relations, game, ctrl.rng, orders, ctrl.before)
	setCaretakers(ctrl, game, isHuman, isCaretaker)
end

return BotSeats
