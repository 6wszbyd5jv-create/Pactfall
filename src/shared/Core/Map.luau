--!strict
-- The Emberreach: an original 4-faction map ringed around the Glass Sea.
-- Pure data + a builder. No requires, so it runs in Roblox and in the luau CLI.

export type Kind = "land" | "coast" | "sea"
export type UnitKind = "army" | "fleet"

export type Province = {
	id: string,
	name: string,
	kind: Kind,
	stronghold: boolean,
	home: string?, -- faction id whose home stronghold this is
	pos: { x: number, y: number }, -- 0..100 layout coords for the 2D/3D board
	labelAt: { x: number, y: number }?, -- where the board prints the name, when not the default spot below pos
	fortAt: { x: number, y: number }?, -- where the board prints a stronghold's fort, when not the default spot
}

export type Faction = {
	id: string,
	name: string,
	color: { r: number, g: number, b: number },
	start: { { at: string, kind: UnitKind } },
}

export type MapDef = {
	name: string,
	victory: number, -- strongholds needed to win
	factions: { Faction },
	provinces: { Province },
	-- edges: "both" = armies and fleets, "army" = land only, "fleet" = sea only
	edges: { { string } },
}

export type BuiltMap = {
	def: MapDef,
	provinces: { [string]: Province },
	factions: { [string]: Faction },
	armyAdj: { [string]: { [string]: boolean } },
	fleetAdj: { [string]: { [string]: boolean } },
}

local Map = {}

local function P(id: string, name: string, kind: Kind, x: number, y: number, stronghold: boolean?, home: string?): Province
	return { id = id, name = name, kind = kind, stronghold = stronghold == true, home = home, pos = { x = x, y = y } }
end

Map.Emberreach = {
	name = "The Emberreach",
	victory = 9, -- of 17 strongholds
	factions = {
		{ id = "VEL", name = "Vellmark", color = { r = 70, g = 120, b = 220 }, start = {
			{ at = "VHA", kind = "fleet" }, { at = "FRG", kind = "army" }, { at = "HMR", kind = "army" },
		} },
		{ id = "SUN", name = "Sunhold", color = { r = 230, g = 180, b = 40 }, start = {
			{ at = "DUN", kind = "fleet" }, { at = "SUP", kind = "army" }, { at = "AMB", kind = "army" },
		} },
		{ id = "TAR", name = "Tarrow", color = { r = 60, g = 170, b = 90 }, start = {
			{ at = "REM", kind = "fleet" }, { at = "TAB", kind = "army" }, { at = "GRH", kind = "army" },
		} },
		{ id = "KES", name = "Kesh", color = { r = 200, g = 60, b = 60 }, start = {
			{ at = "KES", kind = "fleet" }, { at = "SAL", kind = "army" }, { at = "IRW", kind = "army" },
		} },
	},
	provinces = {
		-- Coastal ring, clockwise from the north-west
		P("WOL", "Wolfrun", "coast", 22, 20, true),
		P("VHA", "Vell Harbor", "coast", 38, 12, true, "VEL"),
		P("FRG", "Frostgate", "coast", 62, 12, true, "VEL"),
		P("BRP", "Brightpass", "coast", 78, 20, true),
		P("SUP", "Sunport", "coast", 88, 38, true, "SUN"),
		P("DUN", "Dunereach", "coast", 88, 62, true, "SUN"),
		P("MIR", "Mirelands", "coast", 78, 80, true),
		P("TAB", "Tarrow Bay", "coast", 62, 88, true, "TAR"),
		P("REM", "Reedmouth", "coast", 38, 88, true, "TAR"),
		P("ASH", "Ashfield", "coast", 22, 80, true),
		P("SAL", "Saltmere", "coast", 12, 62, true, "KES"),
		P("KES", "Keshgard", "coast", 12, 38, true, "KES"),
		-- Inland ring
		P("HMR", "Highmoor", "land", 50, 3, true, "VEL"),
		P("STN", "Stonereach", "land", 92, 8, false),
		P("AMB", "Ambervale", "land", 98, 50, true, "SUN"),
		P("MOR", "Moorfen", "land", 92, 92, false),
		P("GRH", "Greenhollow", "land", 50, 97, true, "TAR"),
		P("BAR", "Barrows", "land", 8, 92, false),
		P("IRW", "Ironwood", "land", 2, 50, true, "KES"),
		P("PIN", "Pinewatch", "land", 8, 8, false),
		-- The Glass Sea
		P("NGS", "North Glass", "sea", 50, 26, false),
		P("EGS", "East Glass", "sea", 74, 50, false),
		P("SGS", "South Glass", "sea", 50, 74, false),
		P("WGS", "West Glass", "sea", 26, 50, false),
		P("HDP", "Heart Deep", "sea", 50, 50, false),
		P("HOL", "Hollow Isle", "coast", 50, 42, true),
	},
	edges = {
		-- coastal ring (adjacent coasts share a shoreline)
		{ "WOL", "VHA", "both" }, { "VHA", "FRG", "both" }, { "FRG", "BRP", "both" }, { "BRP", "SUP", "both" },
		{ "SUP", "DUN", "both" }, { "DUN", "MIR", "both" }, { "MIR", "TAB", "both" }, { "TAB", "REM", "both" },
		{ "REM", "ASH", "both" }, { "ASH", "SAL", "both" }, { "SAL", "KES", "both" }, { "KES", "WOL", "both" },
		-- inland ring
		{ "HMR", "STN", "army" }, { "STN", "AMB", "army" }, { "AMB", "MOR", "army" }, { "MOR", "GRH", "army" },
		{ "GRH", "BAR", "army" }, { "BAR", "IRW", "army" }, { "IRW", "PIN", "army" }, { "PIN", "HMR", "army" },
		-- coast <-> inland
		{ "WOL", "PIN", "army" }, { "VHA", "PIN", "army" }, { "VHA", "HMR", "army" }, { "FRG", "HMR", "army" },
		{ "FRG", "STN", "army" }, { "BRP", "STN", "army" }, { "SUP", "STN", "army" }, { "SUP", "AMB", "army" },
		{ "DUN", "AMB", "army" }, { "DUN", "MOR", "army" }, { "MIR", "MOR", "army" }, { "TAB", "MOR", "army" },
		{ "TAB", "GRH", "army" }, { "REM", "GRH", "army" }, { "REM", "BAR", "army" }, { "ASH", "BAR", "army" },
		{ "SAL", "BAR", "army" }, { "SAL", "IRW", "army" }, { "KES", "IRW", "army" }, { "KES", "PIN", "army" },
		-- coast <-> sea
		{ "WOL", "NGS", "fleet" }, { "VHA", "NGS", "fleet" }, { "FRG", "NGS", "fleet" }, { "BRP", "NGS", "fleet" },
		{ "BRP", "EGS", "fleet" }, { "SUP", "EGS", "fleet" }, { "DUN", "EGS", "fleet" }, { "MIR", "EGS", "fleet" },
		{ "MIR", "SGS", "fleet" }, { "TAB", "SGS", "fleet" }, { "REM", "SGS", "fleet" }, { "ASH", "SGS", "fleet" },
		{ "ASH", "WGS", "fleet" }, { "SAL", "WGS", "fleet" }, { "KES", "WGS", "fleet" }, { "WOL", "WGS", "fleet" },
		{ "HOL", "HDP", "fleet" },
		-- sea <-> sea
		{ "NGS", "EGS", "fleet" }, { "EGS", "SGS", "fleet" }, { "SGS", "WGS", "fleet" }, { "WGS", "NGS", "fleet" },
		{ "HDP", "NGS", "fleet" }, { "HDP", "EGS", "fleet" }, { "HDP", "SGS", "fleet" }, { "HDP", "WGS", "fleet" },
	},
} :: MapDef

function Map.build(def: MapDef): BuiltMap
	local built: BuiltMap = { def = def, provinces = {}, factions = {}, armyAdj = {}, fleetAdj = {} }
	for _, p in def.provinces do
		assert(built.provinces[p.id] == nil, "duplicate province " .. p.id)
		built.provinces[p.id] = p
		built.armyAdj[p.id] = {}
		built.fleetAdj[p.id] = {}
	end
	for _, f in def.factions do
		built.factions[f.id] = f
	end
	for _, e in def.edges do
		local a, b, k = e[1], e[2], e[3]
		assert(built.provinces[a] and built.provinces[b], "edge to unknown province " .. a .. "-" .. b)
		if k == "both" or k == "army" then
			built.armyAdj[a][b] = true
			built.armyAdj[b][a] = true
		end
		if k == "both" or k == "fleet" then
			built.fleetAdj[a][b] = true
			built.fleetAdj[b][a] = true
		end
	end
	return built
end

function Map.canOccupy(map: BuiltMap, kind: UnitKind, at: string): boolean
	local p = map.provinces[at]
	if not p then
		return false
	end
	if kind == "army" then
		return p.kind ~= "sea"
	end
	return p.kind ~= "land"
end

function Map.adjacent(map: BuiltMap, kind: UnitKind, a: string, b: string): boolean
	local adj = if kind == "army" then map.armyAdj[a] else map.fleetAdj[a]
	return adj ~= nil and adj[b] == true
end

-- Starting position: units keyed by province, owners keyed by stronghold.
function Map.initialState(map: BuiltMap)
	local units: { [string]: { faction: string, kind: UnitKind } } = {}
	local owners: { [string]: string } = {}
	for _, f in map.def.factions do
		for _, s in f.start do
			units[s.at] = { faction = f.id, kind = s.kind }
		end
	end
	for id, p in map.provinces do
		if p.stronghold and p.home then
			owners[id] = p.home
		end
	end
	return { units = units, owners = owners }
end

return Map
