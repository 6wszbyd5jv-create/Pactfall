--!strict
-- Every playable map in this folder. Choose one with the "Map" attribute on Workspace.
-- Without it, blitz plays the Fivefold (5 players) and classic plays Europe1900. A map module returns a map definition; a sibling module named
-- <Name>Geometry, if present, gives its province shapes. Maps without one (for example those
-- made by tools/import_map.py) are drawn as round tiles joined by lines.
local Core = script.Parent.Parent:WaitForChild("Core")

local Registry = {}

Registry.maps = {} :: { [string]: { def: any, geometry: any? } }
Registry.default = "Europe1900"
Registry.defaults = { blitz = "Fivefold", classic = "Europe1900" } :: { [string]: string }

function Registry.defaultFor(mode: string?): string
	local name = Registry.defaults[mode or "blitz"]
	if name and Registry.maps[name] then
		return name
	end
	return Registry.default
end

for _, child in script.Parent:GetChildren() do
	if child:IsA("ModuleScript") and child ~= script and not string.match(child.Name, "Geometry$") then
		local ok, def = pcall(require, child)
		if ok and type(def) == "table" and def.provinces then
			local geoModule = script.Parent:FindFirstChild(child.Name .. "Geometry")
			Registry.maps[child.Name] = {
				def = def,
				geometry = if geoModule then require(geoModule :: ModuleScript) :: any else nil,
			}
		elseif not ok then
			warn("[Pactfall] map module", child.Name, "failed to load:", def)
		end
	end
end
Registry.maps.Emberreach = { def = (require(Core:WaitForChild("Map")) :: any).Emberreach, geometry = nil }

function Registry.get(name: string?)
	local entry = Registry.maps[name or Registry.default]
	if entry == nil then
		warn("[Pactfall] unknown map", name, "- using", Registry.default)
		entry = Registry.maps[Registry.default]
	end
	return entry
end

return Registry
