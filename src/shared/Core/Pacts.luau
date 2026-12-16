--!strict
-- Betrayal check for pact cards. The cards themselves (templates, offers, Accept/Decline) live
-- in shared/WarRoom/Pacts and the war room's pact server; this module only answers one
-- question after a round resolves: which accepted pacts did this round's orders break?
--   peace / ally : moving into (or supporting a move into) the other side's unit or fort
--   keepout X    : the power that accepted moving into X
-- "Their unit or fort" means as of the start of the round. Pure logic (no Roblox APIs).

export type Card = { id: number, from: string, to: string, template: string, arg: string? }

export type Betrayal = { by: string, against: string, kind: string, at: string, pact: number }

local Pacts = {}

type Unit = { faction: string, kind: string }
type Order = { unit: string, type: string, to: string?, target: string? }

-- accepted: the accepted cards in force this round. Each card is broken at most once.
function Pacts.checkBetrayals(accepted: { Card }, units: { [string]: Unit }, owners: { [string]: string }, orders: { Order }): { Betrayal }
	local out: { Betrayal } = {}
	local broken: { [number]: boolean } = {}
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
			into = o.to -- helping someone else's attack counts too
		end
		if me and into then
			local them = victim(into)
			for _, c in accepted do
				if not broken[c.id] then
					local other = if c.from == me then c.to elseif c.to == me then c.from else nil
					local hit = false
					if (c.template == "peace" or c.template == "ally") and other and them == other then
						hit = true
					elseif c.template == "keepout" and c.to == me and c.arg == into and o.type == "move" then
						hit = true
					end
					if hit and other then
						broken[c.id] = true
						local kind = if c.template == "keepout" then "promise to stay out" elseif c.template == "ally" then "alliance" else "peace"
						table.insert(out, { by = me, against = other, kind = kind, at = into, pact = c.id })
					end
				end
			end
		end
	end
	return out
end

return Pacts
