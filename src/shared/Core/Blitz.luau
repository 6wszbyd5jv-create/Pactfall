--!strict
-- Blitz rules: a fixed number of timed rounds, each one a full year.
--
-- A round is one block of talks and orders. During it each player may also:
--   * place hidden builds (one per surplus stronghold) on empty owned strongholds,
--   * pick units to disband (one per missing stronghold),
--   * flip a hidden peace/war switch.
-- When the round ends (timer, or everyone ready plus a short countdown):
--   1. disbands and builds land first; missed builds are placed automatically in free
--      home strongholds and missed disbands remove the units farthest from home,
--   2. orders resolve; a new unit holds that round but can be supported (and attacked),
--   3. dislodged units retreat; a unit with no choice made retreats at random,
--   4. strongholds change hands (every round counts),
--   5. the game ends if a majority of survivors is on peace, one player is left, or the
--      last round is over. Whoever holds the most strongholds wins; ties share the win.
--
-- Pure rules: no timers, no Roblox APIs. The caller drives the clock and passes `now`.

local Adjudicator: any
local Phases: any
if script then
	Adjudicator = require((script :: any).Parent.Adjudicator)
	Phases = require((script :: any).Parent.Phases)
else
	Adjudicator = require("./Adjudicator")
	Phases = require("./Phases")
end

export type UnitKind = "army" | "fleet"
export type Unit = { faction: string, kind: UnitKind }
export type Units = { [string]: Unit }

type MapLike = {
	def: { factions: { { id: string } } },
	provinces: { [string]: { kind: string, stronghold: boolean, home: string? } },
	armyAdj: { [string]: { [string]: boolean } },
	fleetAdj: { [string]: { [string]: boolean } },
}

export type Config = {
	maxRounds: number, -- the game ends after this round
	roundSeconds: number, -- talks + orders
	readyCountdown: number, -- seconds between "everyone is ready" and the round ending
	retreatSeconds: number, -- time to pick a retreat before the server picks at random
	buildAnywhere: boolean, -- builds on any owned stronghold, not just home ones
	movesPerYear: number, -- 1 in blitz; 2 replays the board game's spring and autumn moves
	-- (strongholds change hands after the second, builds come before the next first), for
	-- bot tests against human games on classic timing
}

export type Build = { at: string, kind: UnitKind }

export type Submission = {
	orders: { any }?, -- Adjudicator orders for this faction's units
	builds: { Build }?,
	disbands: { string }?, -- provinces of units to disband
}

export type BuildEvent = { faction: string, at: string, kind: UnitKind, auto: boolean }
export type DisbandEvent = { faction: string, at: string, auto: boolean }
export type RetreatEvent = { faction: string, from: string, to: string?, random: boolean }

export type RoundReport = {
	round: number,
	builds: { BuildEvent }, -- shown first in playback
	disbands: { DisbandEvent },
	lostBuilds: { [string]: number }, -- faction -> builds that found no free home
	resolution: any, -- Adjudicator.Resolution, with .explain for narration
	retreatOptions: { [string]: { string } },
	retreats: { RetreatEvent }?, -- filled in by finishRound
	captured: { [string]: { from: string?, to: string } }?, -- strongholds that changed hands
	betrayals: { { by: string, against: string, kind: string, at: string, pact: number } }?, -- broken pacts (server fills in)
}

export type Game = {
	map: MapLike,
	config: Config,
	round: number, -- current round, 1-based
	units: Units,
	owners: { [string]: string },
	peace: { [string]: boolean }, -- hidden switch; missing = war
	stage: "orders" | "retreats" | "over",
	pending: RoundReport?, -- the resolved round waiting on retreats
	over: boolean,
	endReason: ("peace" | "rounds" | "last standing")?,
	winners: { string }?,
	history: { RoundReport },
}

local Blitz = {}

Blitz.defaults = {
	maxRounds = 10,
	roundSeconds = 300,
	readyCountdown = 5,
	retreatSeconds = 20,
	buildAnywhere = true, -- Noah (2026-12-17): build on any owned fort
	movesPerYear = 1,
} :: Config

function Blitz.newGame(map: MapLike, initial: { units: Units, owners: { [string]: string } }, config: { [string]: any }?): Game
	local cfg = table.clone(Blitz.defaults) :: any
	for k, v in config or {} do
		cfg[k] = v
	end
	return {
		map = map,
		config = cfg,
		round = 1,
		units = table.clone(initial.units),
		owners = table.clone(initial.owners),
		peace = {},
		stage = "orders",
		pending = nil,
		over = false,
		endReason = nil,
		winners = nil,
		history = {},
	}
end

-- Counting ------------------------------------------------------------------------------

function Blitz.strongholdCounts(game: Game): { [string]: number }
	local counts: { [string]: number } = {}
	for _, f in game.map.def.factions do
		counts[f.id] = 0
	end
	for _, f in game.owners do
		counts[f] = (counts[f] or 0) + 1
	end
	return counts
end

-- Factions still in the game: they hold a stronghold or have a unit.
function Blitz.survivors(game: Game): { string }
	local alive: { [string]: boolean } = {}
	for _, f in game.owners do
		alive[f] = true
	end
	for _, u in game.units do
		alive[u.faction] = true
	end
	local out: { string } = {}
	for _, f in game.map.def.factions do
		if alive[f.id] then
			table.insert(out, f.id)
		end
	end
	return out
end

-- Builds (+) or disbands (-) each faction owes this round.
function Blitz.allowance(game: Game): { [string]: number }
	local every = game.config.movesPerYear or 1
	if every > 1 and (game.round - 1) % every ~= 0 then
		return {} -- mid-year: no builds or disbands
	end
	return Phases.musterCounts(game.units, game.owners)
end

function Blitz.isFinalRound(game: Game): boolean
	return game.round >= game.config.maxRounds
end

-- Builds ----------------------------------------------------------------------------------

local function canHold(map: MapLike, kind: UnitKind, at: string): boolean
	local p = map.provinces[at]
	if p == nil then
		return false
	end
	if kind == "army" then
		return p.kind ~= "sea"
	end
	return p.kind == "coast"
end

-- Strongholds where `faction` may place a build this round: owned, empty at the start of
-- the round, and a home stronghold unless build-anywhere is on.
function Blitz.buildSites(game: Game, faction: string): { string }
	local sites: { string } = {}
	for at, owner in game.owners do
		local p = game.map.provinces[at]
		if owner == faction and game.units[at] == nil and (game.config.buildAnywhere or p.home == faction) then
			table.insert(sites, at)
		end
	end
	table.sort(sites)
	return sites
end

-- The builds that will actually land, in the order given, capped at the allowance.
function Blitz.validBuilds(game: Game, faction: string, builds: { Build }?): { Build }
	local n = Blitz.allowance(game)[faction] or 0
	local ok: { Build } = {}
	if n <= 0 or builds == nil then
		return ok
	end
	local sites = Blitz.buildSites(game, faction)
	local used: { [string]: boolean } = {}
	for _, b in builds do
		if #ok >= n then
			break
		end
		if typeof(b) == "table" and table.find(sites, b.at) and not used[b.at] and canHold(game.map, b.kind, b.at) then
			used[b.at] = true
			table.insert(ok, { at = b.at, kind = b.kind })
		end
	end
	return ok
end

-- Disbands ----------------------------------------------------------------------------------

-- Steps (army or fleet moves) from `from` to the faction's nearest home stronghold,
-- falling back to any stronghold it owns.
local function distanceHome(game: Game, faction: string, from: string): number
	local function search(isGoal: (string) -> boolean): number
		local seen = { [from] = 0 }
		local queue = { from }
		local head = 1
		while head <= #queue do
			local cur = queue[head]
			head += 1
			if isGoal(cur) then
				return seen[cur]
			end
			for _, adj in { game.map.armyAdj[cur], game.map.fleetAdj[cur] } do
				for nxt in adj do
					if seen[nxt] == nil then
						seen[nxt] = seen[cur] + 1
						table.insert(queue, nxt)
					end
				end
			end
		end
		return math.huge
	end
	local d = search(function(at)
		return game.map.provinces[at].home == faction
	end)
	if d == math.huge then
		d = search(function(at)
			return game.owners[at] == faction
		end)
	end
	return d
end

-- Units the faction will lose: its picks first, then the units farthest from home.
function Blitz.disbandsFor(game: Game, faction: string, picks: { string }?): { DisbandEvent }
	local n = -(Blitz.allowance(game)[faction] or 0)
	local out: { DisbandEvent } = {}
	if n <= 0 then
		return out
	end
	local chosen: { [string]: boolean } = {}
	for _, at in picks or {} do
		if #out >= n then
			break
		end
		local u = game.units[at]
		if typeof(at) == "string" and u and u.faction == faction and not chosen[at] then
			chosen[at] = true
			table.insert(out, { faction = faction, at = at, auto = false })
		end
	end
	if #out < n then
		local mine: { string } = {}
		for at, u in game.units do
			if u.faction == faction and not chosen[at] then
				table.insert(mine, at)
			end
		end
		local dist: { [string]: number } = {}
		for _, at in mine do
			dist[at] = distanceHome(game, faction, at)
		end
		table.sort(mine, function(a, b)
			if dist[a] ~= dist[b] then
				return dist[a] > dist[b]
			end
			return a < b
		end)
		for k = 1, n - #out do
			table.insert(out, { faction = faction, at = mine[k], auto = true })
		end
	end
	return out
end

-- Round resolution ----------------------------------------------------------------------

-- Resolves the round: builds and disbands land, then every order. Leaves the game waiting
-- on retreats (stage "retreats") if anything was dislodged; call finishRound either way.
function Blitz.resolveRound(game: Game, submissions: { [string]: Submission }): RoundReport
	assert(game.stage == "orders", "resolveRound called during " .. game.stage)
	local startUnits = game.units
	local allowance = Blitz.allowance(game)
	local board: Units = table.clone(startUnits)
	local report: RoundReport = {
		round = game.round,
		builds = {},
		disbands = {},
		lostBuilds = {},
		resolution = nil,
		retreatOptions = {},
	}

	local factionIds: { string } = {}
	for _, f in game.map.def.factions do
		table.insert(factionIds, f.id)
	end

	-- 1. Disbands, then builds (the player's own first, then automatic ones).
	local removed: { [string]: boolean } = {}
	for _, f in factionIds do
		if (allowance[f] or 0) < 0 then
			local sub = submissions[f]
			for _, d in Blitz.disbandsFor(game, f, sub and sub.disbands) do
				board[d.at] = nil
				removed[d.at] = true
				table.insert(report.disbands, d)
			end
		end
	end
	for _, f in factionIds do
		local n = allowance[f] or 0
		if n > 0 then
			local sub = submissions[f]
			local placed = Blitz.validBuilds(game, f, sub and sub.builds)
			for _, b in placed do
				board[b.at] = { faction = f, kind = b.kind }
				table.insert(report.builds, { faction = f, at = b.at, kind = b.kind, auto = false })
			end
			local missing = n - #placed
			if missing > 0 then
				local free: { string } = {}
				for at, owner in game.owners do
					local p = game.map.provinces[at]
					if owner == f and (game.config.buildAnywhere or p.home == f) and board[at] == nil and startUnits[at] == nil then
						table.insert(free, at)
					end
				end
				table.sort(free)
				for k = 1, math.min(missing, #free) do
					-- an army, unless it could never walk anywhere from there (an island fort)
					local kind = if next(game.map.armyAdj[free[k]] or {}) == nil and game.map.provinces[free[k]].kind == "coast" then "fleet" else "army"
					board[free[k]] = { faction = f, kind = kind }
					local ev: BuildEvent = { faction = f, at = free[k], kind = kind, auto = true }
					table.insert(report.builds, ev)
				end
				if missing > #free then
					report.lostBuilds[f] = missing - #free
				end
			end
		end
	end

	-- 2. Orders. Only units that started the round (and weren't disbanded) take orders,
	-- so a new build always holds; anyone's support for its hold still counts.
	local orders = {}
	for _, f in factionIds do
		local sub = submissions[f]
		for _, o in (sub and sub.orders) or {} do
			local u = startUnits[o.unit]
			if typeof(o) == "table" and u and u.faction == f and not removed[o.unit] then
				table.insert(orders, o)
			end
		end
	end
	local res = Adjudicator.resolve(game.map, board, orders, { ownFerriesOnly = true })
	report.resolution = res
	game.units = Adjudicator.applyMoves(board, res)
	report.retreatOptions = Phases.retreatOptions(game.map, game.units, res.dislodged, res.standoffs)
	game.pending = report
	game.stage = if next(res.dislodged) then "retreats" else "orders"
	return report
end

-- Dislodged units still waiting on a retreat choice: province -> legal destinations.
function Blitz.retreatsNeeded(game: Game): { [string]: { string } }
	local pending = game.pending
	return if pending and game.stage == "retreats" then pending.retreatOptions else {}
end

local function defaultRng(n: number): number
	return math.random(n)
end

local function finishGame(game: Game, reason: "peace" | "rounds" | "last standing")
	local counts = Blitz.strongholdCounts(game)
	local best = -1
	local winners: { string } = {}
	for _, f in Blitz.survivors(game) do
		local c = counts[f] or 0
		if c > best then
			best, winners = c, { f }
		elseif c == best then
			table.insert(winners, f)
		end
	end
	game.over = true
	game.stage = "over"
	game.endReason = reason
	game.winners = winners
end

-- True when more than half of the surviving players are set to peace.
function Blitz.peaceMajority(game: Game): boolean
	local alive = Blitz.survivors(game)
	local onPeace = 0
	for _, f in alive do
		if game.peace[f] then
			onPeace += 1
		end
	end
	return onPeace * 2 > #alive
end

function Blitz.setPeace(game: Game, faction: string, peace: boolean)
	game.peace[faction] = peace or nil
end

-- Applies retreats (choices: dislodged province -> destination; a missing or illegal
-- choice retreats at random, and a unit with nowhere to go disbands), then updates
-- stronghold owners and checks whether the game is over. `rng(n)` returns 1..n.
function Blitz.finishRound(game: Game, choices: { [string]: string }?, rng: ((number) -> number)?): RoundReport
	local report = game.pending
	assert(report ~= nil and game.stage ~= "over", "no round to finish")
	local pick = rng or defaultRng
	local res = report.resolution
	local options = report.retreatOptions
	local retreats: { [string]: string } = {}
	local events: { RetreatEvent } = {}

	local dislodgedAt: { string } = {}
	for at in res.dislodged do
		table.insert(dislodgedAt, at)
	end
	table.sort(dislodgedAt)
	for _, at in dislodgedAt do
		local opts = options[at] or {}
		local choice = choices and choices[at]
		local random = false
		if choice == nil or not table.find(opts, choice) then
			choice = if #opts > 0 then opts[pick(#opts)] else nil
			random = choice ~= nil
		end
		if choice then
			retreats[at] = choice
		end
		table.insert(events, { faction = res.dislodged[at].unit.faction, from = at, to = choice, random = random })
	end
	local nextUnits, disbanded = Phases.resolveRetreats(game.units, res.dislodged, options, retreats)
	for _, e in events do
		if table.find(disbanded, e.from) then
			e.to = nil -- no legal retreat, or two units tried the same province
		end
	end
	game.units = nextUnits
	report.retreats = events

	-- Every round counts as a year: strongholds change hands now.
	local before = game.owners
	local every = game.config.movesPerYear or 1
	if game.round % every == 0 then
		game.owners = Phases.updateOwners(game.map, game.units, game.owners)
	end
	local captured: { [string]: { from: string?, to: string } } = {}
	for at, f in game.owners do
		if before[at] ~= f then
			captured[at] = { from = before[at], to = f }
		end
	end
	report.captured = captured

	table.insert(game.history, report)
	game.pending = nil
	game.stage = "orders"

	-- Drop the switches of eliminated players; they no longer count.
	local alive = Blitz.survivors(game)
	for f in game.peace do
		if not table.find(alive, f) then
			game.peace[f] = nil
		end
	end

	if #alive <= 1 then
		finishGame(game, "last standing")
	elseif Blitz.peaceMajority(game) then
		finishGame(game, "peace")
	elseif game.round >= game.config.maxRounds then
		finishGame(game, "rounds")
	else
		game.round += 1
	end
	return report
end

-- Round clock -------------------------------------------------------------------------------
-- The round ends at its deadline, or `readyCountdown` seconds after every active player is
-- ready. Changing orders clears that player's ready, which cancels the countdown.

export type Clock = {
	deadline: number,
	countdown: number,
	ready: { [string]: boolean },
	endsAt: number, -- deadline, or earlier once everyone is ready
}

function Blitz.newClock(now: number, seconds: number, countdown: number): Clock
	return { deadline = now + seconds, countdown = countdown, ready = {}, endsAt = now + seconds }
end

-- active: factions whose ready counts (surviving, seated, connected players).
function Blitz.setReady(clock: Clock, faction: string, isReady: boolean, now: number, active: { string })
	clock.ready[faction] = isReady or nil
	local all = #active > 0
	for _, f in active do
		if not clock.ready[f] then
			all = false
		end
	end
	if all then
		clock.endsAt = math.min(clock.endsAt, now + clock.countdown, clock.deadline)
	else
		clock.endsAt = clock.deadline
	end
end

function Blitz.ordersChanged(clock: Clock, faction: string, now: number, active: { string })
	if clock.ready[faction] then
		Blitz.setReady(clock, faction, false, now, active)
	end
end

function Blitz.clockDone(clock: Clock, now: number): boolean
	return now >= clock.endsAt
end

return Blitz
