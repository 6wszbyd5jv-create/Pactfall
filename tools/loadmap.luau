--!nocheck
-- Shared by the command-line tools: load a map by name (a module in src/shared/Maps, or
-- Emberreach) or by a path relative to the repo root (without .luau).
local Map = require("../src/shared/Core/Map")

return function(name: string?)
	name = name or "Europe1900"
	local def
	if name == "Emberreach" then
		def = Map.Emberreach
	elseif string.find(name, "/") then
		def = require("../" .. string.gsub(name, "%.luau$", ""))
	else
		def = require("../src/shared/Maps/" .. name)
	end
	local built = Map.build(def)
	return built, Map.initialState(built)
end
