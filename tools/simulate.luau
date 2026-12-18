--!nocheck
-- Plays bot-only blitz games and prints per-power win and survival rates.
--   luau tools/simulate.luau -a <MapName or path> [games=1000] [seed=1] [rounds=10] [homeonly]
-- Builds follow the game's default rule (any owned stronghold); "homeonly" restricts them
-- to home strongholds, as in classic.
local Bot = require("../src/shared/Core/Bot")
local loadMap = require("./loadmap")

local name, games, seed, rounds, rule = ...
local map, initial = loadMap(name)
local t0 = os.clock()
local config = { maxRounds = tonumber(rounds) or 10 }
if rule == "homeonly" then
	config.buildAnywhere = false
end
local report = Bot.batch(map, initial, tonumber(games) or 1000, tonumber(seed) or 1, config)
print(Bot.formatBatch(report))
if report.selfBounces then
	print(string.format("self-bounces (a move blocked by the mover's own unit): %.2f per game", report.selfBounces))
end
if report.waste then
	print("wasted orders per power (share of all unit orders):")
	print("power         orders/game  failed moves  blocked by own unit  idle holds")
	for _, f in report.powers do
		local w = report.waste[f]
		local n = math.max(w.orders, 1)
		print(string.format("%-12s  %8.1f     %6.1f%%        %6.2f%%          %6.1f%%", report.powerNames[f] or f, w.orders / report.games, 100 * w.bounces / n, 100 * w.selfBlocks / n, 100 * w.idle / n))
	end
end
print(string.format("(%.1f s)", os.clock() - t0))
