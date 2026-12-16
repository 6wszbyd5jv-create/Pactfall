--!strict
-- Pact cards: deals one power offers another. They don't stop anyone from moving; they are
-- promises, and the game notices when one is broken so the replay can call it out.
--   truce    : neither side attacks the other this round and the next
--   alliance : neither side attacks the other until one of them ends it
-- "Attack" means moving into, or supporting a move into, a province that held the other
-- side's unit at the start of the round, or a fort the other side owned.
-- Pure logic (no Roblox APIs).

export type Pact = {
	id: number,
	from: string,
	to: string,
	kind: string, -- "truce" | "alliance"
	status: string, -- "offered" | "active" | "declined" | "ended" | "broken"
	round: number, -- round it was offered in
	untilRound: number?, -- truce: last round it covers
	brokenBy: string?,
}

export type Book = { pacts: { Pact }, nextId: number }

export type Betrayal = { by: string, against: string, kind: string, at: string, pact: number }

local Pacts = {}

local KINDS = { truce = true, alliance = true }

function Pacts.new(): Book
	return { pacts = {}, nextId = 1 }
end

local function between(p: Pact, a: string, b: string): boolean
	return (p.from == a and p.to == b) or (p.from == b and p.to == a)
end

local function live(p: Pact): boolean
	return p.status == "offered" or p.status == "active"
end

function Pacts.find(book: Book, id: number): Pact?
	for _, p in book.pacts do
		if p.id == id then
			return p
		end
	end
	return nil
end

-- Offer a pact. Only one live pact of each kind between two powers at a time.
function Pacts.offer(book: Book, from: string, to: string, kind: string, round: number): (Pact?, string?)
	if from == to then
		return nil, "You can't make a pact with yourself."
	end
	if not KINDS[kind] then
		return nil, "Unknown pact."
	end
	for _, p in book.pacts do
		if live(p) and p.kind == kind and between(p, from, to) then
			return nil, if p.status == "offered" then "That offer is already on the table." else "You already have that pact."
		end
	end
	local p: Pact = { id = book.nextId, from = from, to = to, kind = kind, status = "offered", round = round }
	book.nextId += 1
	table.insert(book.pacts, p)
	return p, nil
end

-- The other side accepts or declines an offer.
function Pacts.respond(book: Book, id: number, by: string, accept: boolean, round: number): (boolean, string?)
	local p = Pacts.find(book, id)
	if p == nil or p.status ~= "offered" then
		return false, "That offer is gone."
	end
	if p.to ~= by then
		return false, "Only " .. p.to .. " can answer that."
	end
	if accept then
		p.status = "active"
		if p.kind == "truce" then
			p.untilRound = round + 1
		end
	else
		p.status = "declined"
	end
	return true, nil
end

-- Either side withdraws an offer or openly ends an active pact (that's not a betrayal).
function Pacts.cancel(book: Book, id: number, by: string): (boolean, string?)
	local p = Pacts.find(book, id)
	if p == nil or not live(p) or (p.from ~= by and p.to ~= by) then
		return false, "Nothing to cancel."
	end
	p.status = "ended"
	return true, nil
end

-- Pacts a power can see: its own, live or recently settled.
function Pacts.visibleTo(book: Book, f: string): { Pact }
	local out: { Pact } = {}
	for _, p in book.pacts do
		if p.from == f or p.to == f then
			table.insert(out, p)
		end
	end
	return out
end

function Pacts.allied(book: Book, a: string, b: string): boolean
	for _, p in book.pacts do
		if p.status == "active" and between(p, a, b) then
			return true
		end
	end
	return false
end

type Unit = { faction: string, kind: string }
type Order = { unit: string, type: string, to: string?, target: string? }

-- After a round resolves: which active pacts did this round's orders break? Marks them broken.
-- units: the board at the start of the round; owners: fort owners at the start of the round.
function Pacts.checkBetrayals(book: Book, units: { [string]: Unit }, owners: { [string]: string }, orders: { Order }): { Betrayal }
	local out: { Betrayal } = {}
	local function victim(at: string?): string?
		if at == nil then
			return nil
		end
		local u = units[at]
		if u then
			return u.faction
		end
		return owners[at]
	end
	for _, o in orders do
		local me = units[o.unit] and units[o.unit].faction
		local into: string? = nil
		if o.type == "move" then
			into = o.to
		elseif o.type == "support" and o.to then
			into = o.to -- supporting someone else's attack also counts
		end
		local them = victim(into)
		if me and them and them ~= me then
			for _, p in book.pacts do
				if p.status == "active" and between(p, me, them) then
					p.status = "broken"
					p.brokenBy = me
					table.insert(out, { by = me, against = them, kind = p.kind, at = into :: string, pact = p.id })
				end
			end
		end
	end
	return out
end

-- End of a round: truces that have run their course end; unanswered offers lapse.
function Pacts.endRound(book: Book, round: number)
	for _, p in book.pacts do
		if p.status == "active" and p.kind == "truce" and p.untilRound and round >= p.untilRound then
			p.status = "ended"
		elseif p.status == "offered" and round >= p.round then
			p.status = "ended"
		end
	end
end

return Pacts
