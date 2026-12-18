--!strict
-- A few lines of story for each power, shown on the lobby's museum plaques (and free for any
-- other screen that wants them). Pure data. `title` is the formal name, `lore` the story, `tip`
-- one plain sentence on how the power plays.

export type Entry = { title: string, lore: string, tip: string }

local Lore: { [string]: Entry } = {
	NOR = {
		title = "The Kingdom of Norhaven",
		lore = "A grey island of fjords and herring towns. Its sailors claim every wave from the Wild Sea to the Sound, and its kings are crowned on the deck of a ship.",
		tip = "Starts with three fleets. Rules the western seas, but must land armies to grow.",
	},
	AUR = {
		title = "The Aurelian Crown",
		lore = "A sun-warmed peninsula of vineyards and marble ports. Aurelia's admirals are proud and its cooks prouder. Every war, they say, is won before supper.",
		tip = "Safe at the end of its peninsula. Must choose early whether to sail or march.",
	},
	MER = {
		title = "The Meridian Empire",
		lore = "A long empire strung along two seas, from the Frost Sea to the Ember Sea. Its caravans and canals carry every trade, so every neighbour has a reason to want a piece of it.",
		tip = "The largest power: four homes and four units, and the most borders to guard.",
	},
	ZAH = {
		title = "The Zahrani Sultanate",
		lore = "Desert cities behind a ring of dunes in the far south-east. Zahrani generals never hurry: they wait for others to tire, then take what is left.",
		tip = "The safest corner on the map. Strike late, once your neighbours are busy.",
	},
	VOL = {
		title = "The Volskayan Realm",
		lore = "A land of forests and frozen rivers at the heart of the world, with no coast of its own. Every army that marched on Volskaya has met its winter.",
		tip = "Armies only, in the middle of everything. Every power is a neighbour, for better or worse.",
	},
}

local function get(faction: string): Entry?
	return Lore[faction]
end

return { get = get }
