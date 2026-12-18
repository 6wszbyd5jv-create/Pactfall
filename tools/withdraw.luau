--!nocheck
-- What happens to a power whose player leaves mid-game, and to everyone next to it.
--   luau tools/withdraw.luau -a <MapName> [games=300] [dropRound=3] [seed=1]
-- For each power in turn, bot games run as usual until dropRound; from then on that power is
-- played three ways:
--   full       a full bot keeps playing to win (the old behaviour)
--   caretaker  the caretaker (Launch/BotSeats): no pacts, no new wars, fights back only
--   hold       nobody plays it: every unit holds (the board game's "civil disorder")
-- and the tool prints, for the dropped power: strongholds when it dropped and at the end,
-- survival, wins; "unprovoked" = its moves or supports against a power that hadn't attacked
-- it in the last Bot.forgiveAfter rounds (per game); "top taker" = strongholds the single
-- power that took the most of its strongholds got from it (per game; high = kingmaker).
local Blitz = require("../src/shared/Core/Blitz")
local Bot = require("../src/shared/Core/Bot")
local BotSeats = require("../src/shared/Launch/BotSeats")
local loadMap = require("./loadmap")

local name, games, dropRound, seed = ...
local map, initial = loadMap(name)
games = tonumber(games) or 300
dropRound = tonumber(dropRound) or 3
seed = tonumber(seed) or 1

local function never()
	return false
end

-- hostile[victim][attacker] for one round's orders, as Bot counts them
local function hostile(orders, before)
	local out = {}
	for g, list in orders do
		for _, o in list or {} do
			local into = if o.type == "move" then o.to elseif o.type == "support" and o.to and o.to ~= o.target then o.to else nil
			if into then
				local occ = before.units[into]
				local victim = (occ and occ.faction) or before.owners[into]
				local backs = o.type == "support" and o.faction ~= nil and o.faction == victim
				if victim and victim ~= g and not backs then
					out[victim] = out[victim] or {}
					out[victim][g] = true
				end
			end
		end
	end
	return out
end

local function play(power, mode, s)
	local g = Blitz.newGame(map, initial)
	local ctrl = BotSeats.new(map, s)
	local all = {}
	for _, f in map.def.factions do
		table.insert(all, f.id)
	end
	local lastHit = {} -- lastHit[g] = round g last attacked `power`
	local atDrop, unprovoked = nil, 0
	local ownersAtDrop
	while not g.over do
		local dropped = g.round >= dropRound
		if dropped and atDrop == nil then
			atDrop = Blitz.strongholdCounts(g)[power] or 0
			ownersAtDrop = table.clone(g.owners)
		end
		local caretaker = function(f)
			return mode == "caretaker" and dropped and f == power
		end
		local bots = {}
		for _, f in all do
			if not (mode == "hold" and dropped and f == power) then
				table.insert(bots, f)
			end
		end
		local subs = BotSeats.submissions(ctrl, g, bots, never, caretaker)
		local before = { units = g.units, owners = g.owners }
		Blitz.resolveRound(g, subs)
		Blitz.finishRound(g, BotSeats.retreats(ctrl, g, bots))
		local orders = {}
		for f, sub in subs do
			orders[f] = sub.orders
		end
		local h = hostile(orders, before)
		if dropped then
			for victim, by in h do
				if by[power] and not (lastHit[victim] and g.round - 1 - lastHit[victim] <= Bot.forgiveAfter) then
					-- attacking a power that hasn't hit us lately (its own lost homes excepted)
					local ownHomeOnly = true
					for _, o in orders[power] or {} do
						local into = if o.type == "move" then o.to elseif o.type == "support" then o.to else nil
						if into then
							local occ = before.units[into]
							local v = (occ and occ.faction) or before.owners[into]
							if v == victim and map.provinces[into].home ~= power then
								ownHomeOnly = false
							end
						end
					end
					if not ownHomeOnly then
						unprovoked += 1
					end
				end
			end
		end
		for attacker in h[power] or {} do
			lastHit[attacker] = g.round - 1
		end
		BotSeats.afterRound(ctrl, g, orders, never, caretaker)
	end
	local counts = Blitz.strongholdCounts(g)
	local gained = {}
	for id, f in ownersAtDrop or {} do
		if f == power and g.owners[id] ~= power then
			local now = g.owners[id]
			if now then
				gained[now] = (gained[now] or 0) + 1
			end
		end
	end
	local most = 0
	for _, n in gained do
		most = math.max(most, n)
	end
	local won = 0
	for _, w in g.winners or {} do
		if w == power then
			won = 1 / #g.winners
		end
	end
	return {
		atDrop = atDrop or 0,
		final = counts[power] or 0,
		alive = table.find(Blitz.survivors(g), power) ~= nil,
		won = won,
		unprovoked = unprovoked,
		most = most,
	}
end

print(string.format("%d games per power and mode, the player leaves at the start of round %d", games, dropRound))
print("power        mode        at drop  at end  survive  win%  unprovoked/game  top taker")
local t0 = os.clock()
for _, fa in map.def.factions do
	for _, mode in { "full", "caretaker", "hold" } do
		local sum = { atDrop = 0, final = 0, alive = 0, won = 0, unprovoked = 0, most = 0 }
		for k = 1, games do
			local r = play(fa.id, mode, seed * 7919 + k * 104729)
			sum.atDrop += r.atDrop
			sum.final += r.final
			sum.alive += if r.alive then 1 else 0
			sum.won += r.won
			sum.unprovoked += r.unprovoked
			sum.most += r.most
		end
		print(string.format(
			"%-12s %-10s  %6.2f  %6.2f  %6.0f%%  %4.1f  %10.2f      %6.2f",
			fa.name,
			mode,
			sum.atDrop / games,
			sum.final / games,
			100 * sum.alive / games,
			100 * sum.won / games,
			sum.unprovoked / games,
			sum.most / games
		))
	end
end
print(string.format("(%.1f s)", os.clock() - t0))
