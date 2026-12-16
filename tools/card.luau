--!nocheck
-- Prints a map's balance card.  luau tools/card.luau -a <MapName or path>
local Balance = require("../src/shared/Core/Balance")
local loadMap = require("./loadmap")

local map = loadMap((...))
print(Balance.format(Balance.card(map)))
