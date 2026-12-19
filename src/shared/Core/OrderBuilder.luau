--!strict
-- Turns board clicks into orders. Pure logic (no Roblox APIs), shared by the client UI and tests.
--
--   Click one of your units        -> select it (mode starts as "move")
--   Click a province (mode move)   -> move there; click the unit itself -> hold
--   Mode support: click the unit to support, then its destination (click it again = support hold)
--   Mode ferry:   click the army to carry, then where it is going
--   cancel() clears the selection; setMode() switches mode for the selected unit.
--
-- Drag-to-order (drop): drag one of your units and drop it on a province.
--   back onto itself                      -> hold
--   onto your unit that is leaving        -> move in behind it
--   onto your unit that stays             -> support it holding
--   where your other unit is moving       -> support that move (the arrows merge)
--   a far coast across your own fleets    -> ferry: every fleet in the chain gets a ferry order
--   where another player could also enter -> a choice: attack, or support one of them / the defender
--   anywhere else in reach                -> move or attack
-- Builds and disbands (blitz) are kept here too, so the client sends one payload.

export type Mode = "move" | "support" | "ferry"
export type Order = { unit: string, type: string, to: string?, target: string?, viaFerry: boolean?, faction: string? }

type MapLike = {
	provinces: { [string]: { kind: string, name: string? } },
	factions: { [string]: { name: string } }?,
	armyAdj: { [string]: { [string]: boolean } },
	fleetAdj: { [string]: { [string]: boolean } },
}

type Units = { [string]: { faction: string, kind: string } }

-- Players see province and faction names, never the short ids.
local function pn(map: MapLike, id: string?): string
	if id == nil then
		return "?"
	end
	local p = map.provinces[id]
	return if p and p.name then p.name else id
end

local function fn(map: MapLike, f: string): string
	local x = map.factions and map.factions[f]
	return if x then x.name else f
end

local OrderBuilder = {}
OrderBuilder.__index = OrderBuilder

function OrderBuilder.factionName(map: MapLike, f: string): string
	return fn(map, f)
end

export type Choice = { label: string, orders: { Order }, faction: string?, request: boolean? } -- faction: whose side the choice takes; request: asks another power's unit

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
		choices: { Choice }?, -- pending "attack or support?" choice after a drop
		builds: { [string]: string }, -- province -> "army" | "fleet"
		disbands: { [string]: boolean },
		request: Order?, -- the order asked of another power's unit by the last requestDrop/choose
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
		choices = nil :: { Choice }?,
		builds = {} :: { [string]: string },
		disbands = {} :: { [string]: boolean },
		request = nil :: Order?,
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
	self.builds = {}
	self.disbands = {}
	self:cancel()
end

function OrderBuilder.cancel(self: Builder)
	self.selected, self.target, self.mode = nil, nil, "move"
	self.choices = nil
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
		return "Click where " .. pn(self.map, self.selected) .. " should move (click it again to hold)."
	end
	if self.target == nil then
		return if self.mode == "support" then "Click the unit to support." else "Click the army to ferry."
	end
	return "Click where " .. pn(self.map, self.target) .. " is going" .. (if self.mode == "support" then " (click it again to support it holding)." else ".")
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

-- Only a fleet at sea can carry an army.
function OrderBuilder.canFerry(self: Builder, at: string?): boolean
	local u = at and self.units[at]
	return u ~= nil and u.kind == "fleet" and self.map.provinces[at :: string].kind == "sea"
end

-- Mark (or unmark) one of your own units to be disbanded this round. Its order is dropped.
function OrderBuilder.disbandSelected(self: Builder)
	local at = self.selected
	if at == nil then
		return
	end
	if self.disbands[at] then
		self.disbands[at] = nil
		self.message = pn(self.map, at) .. " will not be disbanded."
	else
		self.disbands[at] = true
		self.orders[at] = nil
		self.message = pn(self.map, at) .. " will be disbanded."
	end
	self.selected, self.mode, self.target = nil, "move", nil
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
		self.message = if u then "That unit belongs to " .. fn(self.map, u.faction) .. "." else "No unit there. " .. self:hint()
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
			self.message = pn(self.map, sel) .. " can't reach " .. pn(self.map, id) .. "."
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
			self.message = pn(self.map, sel) .. " can't reach " .. pn(self.map, reach) .. " to support there."
			return false
		end
		self.orders[sel] = { unit = sel, type = "support", target = target, to = dest }
	else
		self.orders[sel] = { unit = sel, type = "ferry", target = target, to = id }
	end
	self:cancel()
	return true
end

-- Drag-to-order ------------------------------------------------------------------------

-- Shortest chain of this faction's fleets at sea carrying an army from `from` to `to`.
function OrderBuilder.ferryChain(self: Builder, from: string, to: string): { string }?
	local faction = self.faction
	local function ownFleetAt(sea: string): boolean
		local u = self.units[sea]
		return u ~= nil and u.faction == faction and u.kind == "fleet" and self.map.provinces[sea].kind == "sea"
	end
	local prev: { [string]: string } = {}
	local queue: { string } = {}
	for sea in self.map.fleetAdj[from] do
		if ownFleetAt(sea) then
			prev[sea] = from
			table.insert(queue, sea)
		end
	end
	table.sort(queue)
	local head = 1
	while head <= #queue do
		local sea = queue[head]
		head += 1
		if self.map.fleetAdj[sea][to] then
			local chain: { string } = {}
			local cur = sea
			while cur ~= from do
				table.insert(chain, 1, cur)
				cur = prev[cur]
			end
			return chain
		end
		local nexts: { string } = {}
		for nxt in self.map.fleetAdj[sea] do
			if prev[nxt] == nil and ownFleetAt(nxt) then
				table.insert(nexts, nxt)
			end
		end
		table.sort(nexts)
		for _, nxt in nexts do
			prev[nxt] = sea
			table.insert(queue, nxt)
		end
	end
	return nil
end

-- Every province a drag of `from` can be dropped on (itself, neighbours, and coasts
-- reachable along a chain of this faction's fleets), for highlighting while dragging.
function OrderBuilder.dropTargets(self: Builder, from: string): { [string]: boolean }
	local out: { [string]: boolean } = {}
	local me = self.units[from]
	if me == nil or me.faction ~= self.faction then
		return out
	end
	out[from] = true
	for to in (if me.kind == "army" then self.map.armyAdj[from] else self.map.fleetAdj[from]) do
		out[to] = true
	end
	if me.kind == "army" and self.map.provinces[from].kind == "coast" then
		local seen: { [string]: boolean } = {}
		local queue: { string } = {}
		local function push(sea: string)
			local u = self.units[sea]
			if not seen[sea] and u and u.faction == self.faction and u.kind == "fleet" and self.map.provinces[sea].kind == "sea" then
				seen[sea] = true
				table.insert(queue, sea)
			end
		end
		for sea in self.map.fleetAdj[from] do
			push(sea)
		end
		local head = 1
		while head <= #queue do
			local sea = queue[head]
			head += 1
			for nxt in self.map.fleetAdj[sea] do
				if self.map.provinces[nxt].kind == "coast" then
					out[nxt] = true
				else
					push(nxt)
				end
			end
		end
	end
	return out
end

-- Which of this faction's units is ordered to move into `to` (other than `except`)?
local function ownMoverInto(self: Builder, to: string, except: string): string?
	for at, o in self.orders do
		if at ~= except and o.type == "move" and o.to == to then
			return at
		end
	end
	return nil
end

local function apply(self: Builder, list: { Order })
	local replaced: { string } = {}
	for _, o in list do
		local old = self.orders[o.unit]
		if o.type == "ferry" and old and old.type ~= "ferry" and old.type ~= "hold" then
			table.insert(replaced, o.unit)
		end
		self.orders[o.unit] = o
	end
	self.selected, self.target, self.mode, self.choices = nil, nil, "move", nil
	local names = {}
	for _, u in replaced do
		table.insert(names, pn(self.map, u))
	end
	self.message = if #replaced > 0
		then table.concat(names, ", ") .. " dropped its old order to ferry."
		else OrderBuilder.describe(list[1], self.map) .. "."
end

-- Drop unit `from` on province `to`. Returns true when an order was set; when the drop
-- could mean two things, sets self.choices and returns false until choose() is called.
function OrderBuilder.drop(self: Builder, from: string, to: string): boolean
	local me = self.units[from]
	self.choices = nil
	if me == nil or self.faction == nil or me.faction ~= self.faction or self.map.provinces[to] == nil then
		self.message = "Drag one of your own units."
		return false
	end
	if to == from then
		apply(self, { { unit = from, type = "hold" } })
		return true
	end
	local adj = adjacent(self.map, me.kind, from, to)
	local there = self.units[to]
	if there and there.faction == self.faction then
		local theirs = self.orders[to]
		if theirs and theirs.type == "move" then
			if not adj then
				self.message = pn(self.map, from) .. " can't reach " .. pn(self.map, to) .. "."
				return false
			end
			apply(self, { { unit = from, type = "move", to = to } })
			return true
		end
		if not adj then
			self.message = pn(self.map, from) .. " can't reach " .. pn(self.map, to) .. " to support it."
			return false
		end
		apply(self, { { unit = from, type = "support", target = to } })
		return true
	end
	local mover = ownMoverInto(self, to, from)
	if mover and adj then
		apply(self, { { unit = from, type = "support", target = mover, to = to } })
		return true
	end
	if not adj then
		local p, q = self.map.provinces[from], self.map.provinces[to]
		if me.kind == "army" and p.kind == "coast" and q.kind == "coast" then
			local chain = self:ferryChain(from, to)
			if chain then
				local list: { Order } = { { unit = from, type = "move", to = to, viaFerry = true } }
				for _, sea in chain do
					table.insert(list, { unit = sea, type = "ferry", target = from, to = to })
				end
				apply(self, list)
				return true
			end
			self.message = "No chain of your fleets reaches " .. pn(self.map, to) .. "."
			return false
		end
		self.message = pn(self.map, from) .. " can't reach " .. pn(self.map, to) .. "."
		return false
	end
	-- Could another player's unit also enter? Then ask once per nation, not per unit:
	-- attack, support the defender, or support that nation's attack (whichever of its units
	-- actually moves in).
	local nations: { string } = {}
	for at, u in self.units do
		if at ~= to and at ~= from and u.faction ~= self.faction and (there == nil or u.faction ~= there.faction)
			and adjacent(self.map, u.kind, at, to) and not table.find(nations, u.faction) then
			table.insert(nations, u.faction)
		end
	end
	table.sort(nations)
	local attack: Order = { unit = from, type = "move", to = to }
	if #nations == 0 then
		apply(self, { attack })
		return true
	end
	local choices: { Choice } = {
		{ label = if there then "Attack" else "Move here", orders = { attack }, faction = self.faction },
	}
	if there then
		table.insert(choices, {
			label = "Support " .. fn(self.map, there.faction) .. "'s defense",
			orders = { { unit = from, type = "support", target = to } },
			faction = there.faction,
		})
	end
	for _, f in nations do
		table.insert(choices, {
			label = "Support a " .. fn(self.map, f) .. " attack",
			orders = { { unit = from, type = "support", to = to, faction = f } },
			faction = f,
		})
	end
	self.choices = choices
	self.selected = from
	self.message = "Attack or support?"
	return false
end

function OrderBuilder.choose(self: Builder, index: number): boolean
	local c = self.choices and self.choices[index]
	if c == nil then
		return false
	end
	if c.request then
		self.request = c.orders[1]
		self.selected, self.target, self.mode, self.choices = nil, nil, "move", nil
		self.message = OrderBuilder.describe(c.orders[1], self.map) .. "?"
		return true
	end
	apply(self, c.orders)
	return true
end

-- Requests: dragging another power's unit asks its owner for that order (Core/Requests).
-- Same drop rules as your own units, seen from your side: drop it where one of your units is
-- moving and it backs your attack; on one of your units that stays and it backs your defence.
-- No ferries. The order ends up in self.request (or self.choices, each with request = true).

function OrderBuilder.requestTargets(self: Builder, from: string): { [string]: boolean }
	local out: { [string]: boolean } = {}
	local me = self.units[from]
	if me == nil or self.faction == nil or me.faction == self.faction then
		return out
	end
	out[from] = true
	for to in (if me.kind == "army" then self.map.armyAdj[from] else self.map.fleetAdj[from]) do
		out[to] = true
	end
	return out
end

function OrderBuilder.requestDrop(self: Builder, from: string, to: string): boolean
	local u = self.units[from]
	self.choices, self.request = nil, nil
	if u == nil or self.faction == nil or u.faction == self.faction or self.map.provinces[to] == nil then
		self.message = "Drag another power's unit to ask for its help."
		return false
	end
	local owner = u.faction
	if to == from then
		self.request = { unit = from, type = "hold" }
		return true
	end
	if not adjacent(self.map, u.kind, from, to) then
		self.message = pn(self.map, from) .. " can't reach " .. pn(self.map, to) .. "."
		return false
	end
	local there = self.units[to]
	local mine = self.orders[to]
	if there and there.faction == owner then
		self.request = { unit = from, type = "support", target = to }
		return true
	end
	if there and there.faction == self.faction and not (mine and mine.type == "move") then
		self.request = { unit = from, type = "support", target = to }
		return true
	end
	if ownMoverInto(self, to, from) then
		self.request = { unit = from, type = "support", to = to, faction = self.faction }
		return true
	end
	local nations: { string } = {}
	for at, v in self.units do
		if at ~= to and at ~= from and v.faction ~= owner and (there == nil or v.faction ~= there.faction)
			and adjacent(self.map, v.kind, at, to) and not table.find(nations, v.faction) then
			table.insert(nations, v.faction)
		end
	end
	table.sort(nations, function(a: string, b: string): boolean
		if (a == self.faction) ~= (b == self.faction) then
			return a == self.faction -- your own side first
		end
		return a < b
	end)
	local move: Order = { unit = from, type = "move", to = to }
	if #nations == 0 then
		self.request = move
		return true
	end
	local choices: { Choice } = {
		{ label = if there then "Ask them to attack" else "Ask them to move here", orders = { move }, faction = owner, request = true },
	}
	if there then
		table.insert(choices, {
			label = if there.faction == self.faction then "Ask them to support your defense" else "Ask them to support " .. fn(self.map, there.faction) .. "'s defense",
			orders = { { unit = from, type = "support", target = to } },
			faction = there.faction,
			request = true,
		})
	end
	for _, f in nations do
		table.insert(choices, {
			label = if f == self.faction then "Ask them to support your attack" else "Ask them to support a " .. fn(self.map, f) .. " attack",
			orders = { { unit = from, type = "support", to = to, faction = f } },
			faction = f,
			request = true,
		})
	end
	self.choices = choices
	self.selected = from
	self.message = "What should they do?"
	return false
end

function OrderBuilder.clearOrder(self: Builder, unit: string)
	self.orders[unit] = nil
	self.message = pn(self.map, unit) .. " will hold."
end

-- Builds and disbands --------------------------------------------------------------------

-- Place (or remove, if one is already there) a build. sites: legal build provinces;
-- allowance: how many builds this faction has.
function OrderBuilder.toggleBuild(self: Builder, at: string, kind: string, sites: { string }, allowance: number): boolean
	if self.builds[at] then
		self.builds[at] = nil
		self.message = "Build removed from " .. pn(self.map, at) .. "."
		return true
	end
	if not table.find(sites, at) then
		self.message = pn(self.map, at) .. " can't take a build (it must be an empty home fort you own)."
		return false
	end
	if kind == "fleet" and self.map.provinces[at].kind ~= "coast" then
		self.message = "Fleets can only be built on a coast."
		return false
	end
	local n = 0
	for _ in self.builds do
		n += 1
	end
	if n >= allowance then
		self.message = "No builds left."
		return false
	end
	self.builds[at] = kind
	self.message = "Building a " .. kind .. " in " .. pn(self.map, at) .. ". It holds this round."
	return true
end

function OrderBuilder.toggleDisband(self: Builder, at: string, needed: number): boolean
	if self.disbands[at] then
		self.disbands[at] = nil
		self.message = pn(self.map, at) .. " will not be disbanded."
		return true
	end
	local u = self.units[at]
	if u == nil or u.faction ~= self.faction then
		self.message = "Pick one of your own units to disband."
		return false
	end
	local n = 0
	for _ in self.disbands do
		n += 1
	end
	if n >= needed then
		self.message = "You've picked enough units to disband."
		return false
	end
	self.disbands[at] = true
	self.message = pn(self.map, at) .. " will be disbanded."
	return true
end

-- Everything to send to the server.
function OrderBuilder.payload(self: Builder)
	local builds: { { at: string, kind: string } } = {}
	for at, kind in self.builds do
		table.insert(builds, { at = at, kind = kind })
	end
	table.sort(builds, function(a: { at: string, kind: string }, b: { at: string, kind: string })
		return a.at < b.at
	end)
	local disbands = {}
	for at in self.disbands do
		table.insert(disbands, at)
	end
	table.sort(disbands)
	return { orders = self:list(), builds = builds, disbands = disbands }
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

function OrderBuilder.describe(o: Order, map: MapLike?): string
	local function n(id: string?): string
		return if map then pn(map, id) else tostring(id)
	end
	if o.type == "hold" then
		return n(o.unit) .. " holds"
	elseif o.type == "move" then
		return n(o.unit) .. " -> " .. n(o.to) .. (if o.viaFerry then " (by ferry)" else "")
	elseif o.type == "support" and o.target == nil and o.faction then
		return n(o.unit) .. " supports a " .. (if map then fn(map, o.faction) else o.faction) .. " attack on " .. n(o.to)
	elseif o.type == "support" then
		return n(o.unit) .. " supports " .. n(o.target) .. (if o.to then " -> " .. n(o.to) else " holding")
	elseif o.type == "ferry" then
		return n(o.unit) .. " ferries " .. n(o.target) .. " -> " .. n(o.to)
	end
	return n(o.unit) .. " ?"
end

return OrderBuilder
