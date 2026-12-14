--!strict
-- Turns board clicks into orders. Pure logic (no Roblox APIs), shared by the client UI and tests.
--
--   Click one of your units        -> select it (mode starts as "move")
--   Click a province (mode move)   -> move there; click the unit itself -> hold
--   Mode support: click the unit to support, then its destination (click it again = support hold)
--   Mode ferry:   click the army to carry, then where it is going
--   cancel() clears the selection; setMode() switches mode for the selected unit.

export type Mode = "move" | "support" | "ferry"
export type Order = { unit: string, type: string, to: string?, target: string?, viaFerry: boolean? }

type MapLike = {
	provinces: { [string]: { kind: string } },
	armyAdj: { [string]: { [string]: boolean } },
	fleetAdj: { [string]: { [string]: boolean } },
}

type Units = { [string]: { faction: string, kind: string } }

local OrderBuilder = {}
OrderBuilder.__index = OrderBuilder

export type Builder = typeof(setmetatable(
	{} :: {
		map: MapLike,
		units: Units,
		faction: string?,
		orders: { [string]: Order },
		selected: string?,
		mode: Mode,
		target: string?,
		message: string,
	},
	OrderBuilder
))

function OrderBuilder.new(map: MapLike, units: Units, faction: string?): Builder
	local self = setmetatable({
		map = map,
		units = units,
		faction = faction,
		orders = {},
		selected = nil :: string?,
		mode = "move" :: Mode,
		target = nil :: string?,
		message = "",
	}, OrderBuilder)
	self.message = self:hint()
	return self
end

local function adjacent(map: MapLike, kind: string, a: string, b: string): boolean
	local adj = if kind == "army" then map.armyAdj[a] else map.fleetAdj[a]
	return adj ~= nil and adj[b] == true
end

-- New turn: new board, orders cleared.
function OrderBuilder.reset(self: Builder, units: Units, faction: string?)
	self.units = units
	self.faction = faction
	self.orders = {}
	self:cancel()
end

function OrderBuilder.cancel(self: Builder)
	self.selected, self.target, self.mode = nil, nil, "move"
	self.message = self:hint()
end

function OrderBuilder.hint(self: Builder): string
	if self.faction == nil then
		return "You are spectating."
	end
	if self.selected == nil then
		return "Click one of your units."
	end
	if self.mode == "move" then
		return "Click where " .. self.selected .. " should move (click it again to hold)."
	end
	if self.target == nil then
		return if self.mode == "support" then "Click the unit to support." else "Click the army to ferry."
	end
	return "Click where " .. self.target .. " is going" .. (if self.mode == "support" then " (click it again to support it holding)." else ".")
end

function OrderBuilder.setMode(self: Builder, mode: Mode)
	if self.selected == nil then
		self.message = "Select a unit first."
		return
	end
	if mode == "ferry" and not (self.units[self.selected].kind == "fleet" and self.map.provinces[self.selected].kind == "sea") then
		self.message = "Only a fleet at sea can ferry."
		return
	end
	self.mode, self.target = mode, nil
	self.message = self:hint()
end

function OrderBuilder.holdSelected(self: Builder)
	if self.selected then
		self.orders[self.selected] = { unit = self.selected, type = "hold" }
		self:cancel()
	end
end

-- Provinces worth highlighting for the current step.
function OrderBuilder.candidates(self: Builder): { [string]: boolean }
	local out: { [string]: boolean } = {}
	local sel = self.selected
	if sel == nil then
		for at, u in self.units do
			if u.faction == self.faction then
				out[at] = true
			end
		end
		return out
	end
	local me = self.units[sel]
	if self.mode == "move" then
		for to in (if me.kind == "army" then self.map.armyAdj[sel] else self.map.fleetAdj[sel]) do
			out[to] = true
		end
		if me.kind == "army" and self.map.provinces[sel].kind == "coast" then
			for id, p in self.map.provinces do
				if p.kind == "coast" and id ~= sel then
					out[id] = true -- reachable by ferry
				end
			end
		end
	elseif self.target == nil then
		for at, u in self.units do
			if at ~= sel and (self.mode == "support" or u.kind == "army") then
				out[at] = true
			end
		end
	else
		for id in self.map.provinces do
			if self.mode == "ferry" or adjacent(self.map, me.kind, sel, id) or id == self.target then
				out[id] = true
			end
		end
	end
	return out
end

-- Returns true when the click changed something.
function OrderBuilder.click(self: Builder, id: string): boolean
	if self.map.provinces[id] == nil then
		return false
	end
	local u = self.units[id]
	if self.faction == nil then
		self.message = "You are spectating."
		return false
	end
	local sel = self.selected
	if sel == nil then
		if u and u.faction == self.faction then
			self.selected, self.mode, self.target = id, "move", nil
			self.message = self:hint()
			return true
		end
		self.message = if u then "That unit belongs to " .. u.faction .. "." else "No unit there. " .. self:hint()
		return false
	end
	local me = self.units[sel]
	if self.mode == "move" then
		if id == sel then
			self:holdSelected()
			return true
		end
		local adj = adjacent(self.map, me.kind, sel, id)
		local byFerry = me.kind == "army" and self.map.provinces[sel].kind == "coast" and self.map.provinces[id].kind == "coast"
		if not adj and not byFerry then
			-- clicking another of your own units switches selection
			if u and u.faction == self.faction then
				self.selected, self.target = id, nil
				self.message = self:hint()
				return true
			end
			self.message = sel .. " can't reach " .. id .. "."
			return false
		end
		self.orders[sel] = { unit = sel, type = "move", to = id, viaFerry = (not adj) or nil }
		self:cancel()
		return true
	end
	if self.target == nil then
		if u == nil or id == sel then
			self.message = "Pick a unit. " .. self:hint()
			return false
		end
		if self.mode == "ferry" and u.kind ~= "army" then
			self.message = "Only armies can be ferried."
			return false
		end
		self.target = id
		self.message = self:hint()
		return true
	end
	local target = self.target :: string
	if self.mode == "support" then
		local dest = if id == target then nil else id
		local reach = dest or target
		if not adjacent(self.map, me.kind, sel, reach) then
			self.message = sel .. " can't reach " .. reach .. " to support there."
			return false
		end
		self.orders[sel] = { unit = sel, type = "support", target = target, to = dest }
	else
		self.orders[sel] = { unit = sel, type = "ferry", target = target, to = id }
	end
	self:cancel()
	return true
end

function OrderBuilder.list(self: Builder): { Order }
	local out: { Order } = {}
	for _, o in self.orders do
		table.insert(out, o)
	end
	table.sort(out, function(a: Order, b: Order)
		return a.unit < b.unit
	end)
	return out
end

function OrderBuilder.describe(o: Order): string
	if o.type == "hold" then
		return o.unit .. " holds"
	elseif o.type == "move" then
		return o.unit .. " -> " .. tostring(o.to) .. (if o.viaFerry then " (by ferry)" else "")
	elseif o.type == "support" then
		return o.unit .. " supports " .. tostring(o.target) .. (if o.to then " -> " .. o.to else " holding")
	elseif o.type == "ferry" then
		return o.unit .. " ferries " .. tostring(o.target) .. " -> " .. tostring(o.to)
	end
	return o.unit .. " ?"
end

return OrderBuilder
