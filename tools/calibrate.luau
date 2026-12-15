--!nocheck
-- Checks the bots against human games: plays a map with bots and prints the share of wins
-- per power next to the human targets.
--   luau tools/calibrate.luau -a <map> [games=1000] [timing=blitz|classic] [diplomacy=on|off]
-- blitz timing is 10 one-move years (as in our game); classic is 10 years of spring and
-- autumn moves, like the board game. The classic board isn't shipped: convert a .map file
-- you have into a map module and pass its path.
--
-- Human targets, share of all wins per power on the classic board (Burton, "The
-- Statistician", Diplomacy Pouch 2006, judge games; webDiplomacy ranked games):
--   no press  : AUS 11  ENG 12  FRA 22  GER 17  ITA 9  RUS 12  TUR 17  (gap from average ~56%)
--   full press: AUS 13  ENG 14  FRA 17  GER 14  ITA 10  RUS 18  TUR 14  (gap ~29%)
-- Our bots don't talk, so the no-press row is the fair comparison.
local Bot = require("../src/shared/Core/Bot")
local loadMap = require("./loadmap")

local name, games, timing, dip = ...
local map, initial = loadMap(name)
local config: { [string]: any } = { maxRounds = 10, movesPerYear = 1 }
if timing == "classic" then
	config.maxRounds, config.movesPerYear = 20, 2
end
if dip == "off" then
	config.diplomacy = table.clone(Bot.defaultDiplomacy)
	config.diplomacy.enabled = false
end
local r = Bot.batch(map, initial, tonumber(games) or 1000, 1, config)
print(Bot.formatBatch(r))
