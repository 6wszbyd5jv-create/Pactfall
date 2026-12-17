--!nocheck
-- Plays bot-only blitz games and prints per-power win and survival rates.
--   luau tools/simulate.luau -a <MapName or path> [games=1000] [seed=1] [rounds=10] [anywhere]
-- "anywhere" lets powers build on any stronghold they own, not just home ones.
local Bot = require("../src/shared/Core/Bot")
local loadMap = require("./loadmap")

local name, games, seed, rounds, anywhere = ...
local map, initial = loadMap(name)
local t0 = os.clock()
local report = Bot.batch(map, initial, tonumber(games) or 1000, tonumber(seed) or 1, { maxRounds = tonumber(rounds) or 10, buildAnywhere = anywhere == "anywhere" })
print(Bot.formatBatch(report))
if report.selfBounces then
	print(string.format("self-bounces (a move blocked by the mover's own unit): %.2f per game", report.selfBounces))
end
print(string.format("(%.1f s)", os.clock() - t0))
