--!strict
-- Each power's character: the hat its players and soldiers wear, how its units look, and a motto.
-- Pure data (no Roblox APIs). Colours are the map's faction colours; `trim` is a second colour for
-- hat details, flags and sails. Powers not listed fall back to a hat picked from their id.

export type Character = {
	hat: string, -- bicorne | tricorn | fez | ushanka | horned | pickelhaube | shako | bearskin | plumed
	weapon: string, -- musket | spear | sabre
	sail: string, -- square | lateen | twin
	fort: string, -- palisade | keep | walled | kasbah | onion: how strongholds look in its lands
	trim: { r: number, g: number, b: number },
	motto: string,
}

local GOLD = { r = 238, g = 196, b = 84 }
local WHITE = { r = 245, g = 242, b = 232 }
local BLACK = { r = 34, g = 30, b = 28 }

local Characters: { [string]: Character } = {
	-- The Fivefold
	NOR = { hat = "horned", weapon = "spear", sail = "square", fort = "palisade", trim = WHITE, motto = "The sea remembers." },
	AUR = { hat = "bicorne", weapon = "musket", sail = "square", fort = "keep", trim = GOLD, motto = "Glory before supper." },
	MER = { hat = "tricorn", weapon = "sabre", sail = "twin", fort = "walled", trim = WHITE, motto = "Every road runs through us." },
	ZAH = { hat = "fez", weapon = "sabre", sail = "lateen", fort = "kasbah", trim = BLACK, motto = "Patience wins the desert." },
	VOL = { hat = "ushanka", weapon = "musket", sail = "square", fort = "onion", trim = WHITE, motto = "Winter is on our side." },
	-- Europe 1900
	BRI = { hat = "bearskin", weapon = "musket", sail = "square", fort = "keep", trim = GOLD, motto = "Steady on." },
	FRA = { hat = "bicorne", weapon = "musket", sail = "square", fort = "keep", trim = WHITE, motto = "En avant!" },
	GER = { hat = "pickelhaube", weapon = "musket", sail = "square", fort = "keep", trim = GOLD, motto = "Order in all things." },
	AUS = { hat = "shako", weapon = "sabre", sail = "square", fort = "walled", trim = GOLD, motto = "Many crowns, one throne." },
	ITA = { hat = "plumed", weapon = "musket", sail = "lateen", fort = "walled", trim = WHITE, motto = "Andiamo!" },
	RUS = { hat = "ushanka", weapon = "musket", sail = "square", fort = "onion", trim = WHITE, motto = "The steppe is endless." },
	OTT = { hat = "fez", weapon = "sabre", sail = "lateen", fort = "kasbah", trim = GOLD, motto = "Between two seas." },
}

local HATS = { "bicorne", "tricorn", "fez", "ushanka", "horned", "pickelhaube", "shako", "bearskin", "plumed" }

local function get(faction: string): Character
	local c = Characters[faction]
	if c then
		return c
	end
	local h = 0
	for i = 1, #faction do
		h = (h * 31 + string.byte(faction, i)) % 9973
	end
	return { hat = HATS[h % #HATS + 1], weapon = "musket", sail = "square", fort = "keep", trim = GOLD, motto = "" }
end

return { get = get, hats = HATS }
