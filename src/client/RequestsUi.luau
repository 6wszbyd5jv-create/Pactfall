--!strict
-- Unit requests on the client (rules in Core/Requests, server in server/RequestService).
--   * Requests you receive are small chips at the top right: a flag and "Meridia asks". They
--     make no sound and never move the camera by themselves. Click one to look: the camera
--     goes to the unit, the board shows what they want as a grey arrow with a ?, and the chip
--     opens with Yes and No. Click it again to close it.
--   * Requests you sent show on the board: grey with a ? while waiting, solid with a handshake
--     once they say yes; a No makes the arrow disappear.
--   * Saying Yes fills in that order for your unit. If you then give the unit another order,
--     the promised one stays on the board as a grey ghost with a !, and READY reminds you that
--     you're breaking a promise.
--   * Click a power's flag on the scoreboard to see your promise tally with it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Requests = require(Shared:WaitForChild("Core"):WaitForChild("Requests"))
local Ui = require(script.Parent:WaitForChild("Ui"))
local C = Ui.colors

export type Options = {
	gui: ScreenGui,
	map: any,
	colors: { [string]: Color3 },
	flag: (parent: Instance, size: number, faction: string) -> GuiObject, -- a power's flag disc
	units: () -> { [string]: any },
	you: () -> string?,
	focus: (ids: { string }) -> (), -- move the camera to frame these provinces
	onYes: (order: any) -> (), -- fill in a promised order for your unit
	changed: () -> (), -- redraw the board
	toast: (string) -> (),
}

local RequestsUi = {}
RequestsUi.__index = RequestsUi

local function fname(map: any, f: string): string
	local x = map.factions[f]
	return if x then x.name else f
end

function RequestsUi.new(o: Options)
	local self = setmetatable({}, RequestsUi) :: any
	self.o = o
	self.view = nil :: any
	self.preview = nil :: number? -- id of the request you are looking at
	self.tallyFor = nil :: string?

	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	self.SendRequest = remotes:WaitForChild("SendRequest", 10) :: RemoteFunction?
	self.AnswerRequest = remotes:WaitForChild("AnswerRequest", 10) :: RemoteFunction?
	self.WithdrawRequest = remotes:WaitForChild("WithdrawRequest", 10) :: RemoteFunction?
	local GetRequests = remotes:WaitForChild("GetRequests", 10) :: RemoteFunction?
	local changed = remotes:WaitForChild("RequestsChanged", 10) :: RemoteEvent?

	-- top right, under Roblox's own buttons: the bottom corners belong to the docks
	local stack = Instance.new("Frame")
	stack.Name = "Requests"
	stack.AnchorPoint = Vector2.new(1, 0)
	stack.Position = UDim2.new(1, -14, 0, 66)
	stack.Size = UDim2.fromOffset(230, 0)
	stack.AutomaticSize = Enum.AutomaticSize.Y
	stack.BackgroundTransparency = 1
	local layout = Ui.list(stack, 6)
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	stack.Parent = o.gui
	self.stack = stack

	local tally = Ui.card(o.gui, {
		Name = "PromiseTally",
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.new(0, 260, 0, 174),
		Size = UDim2.fromOffset(250, 0),
		BackgroundColor3 = C.bg,
		Visible = false,
		ZIndex = 8,
	})
	Ui.padding(tally, 14, 12)
	Ui.list(tally, 4)
	self.tally = tally

	if changed then
		changed.OnClientEvent:Connect(function(view: any, event: any)
			self:apply(view, event)
		end)
	end
	if GetRequests then
		task.spawn(function()
			local ok, v = pcall(function()
				return (GetRequests :: RemoteFunction):InvokeServer()
			end)
			if ok and v then
				self:apply(v, nil)
			end
		end)
	end
	return self
end

function RequestsUi.find(self: any, id: number?): any
	if id == nil or self.view == nil then
		return nil
	end
	for _, r in self.view.requests do
		if r.id == id then
			return r
		end
	end
	return nil
end

function RequestsUi.apply(self: any, view: any, event: any)
	local old = self.view
	self.view = view
	local you = view and view.you
	if event and event.kind == "answer" then
		local r = self:find(event.id)
		if r and r.from == you then
			if r.status == "accepted" then
				self.o.toast(fname(self.o.map, r.to) .. " said yes.")
			elseif r.status == "denied" then
				self.o.toast(fname(self.o.map, r.to) .. " said no.")
			end
		end
	elseif event and event.kind == "withdrawn" then
		local r = self:find(event.id)
		if r then
			self.o.toast(fname(self.o.map, r.from) .. " no longer needs this.")
		end
	end
	local p = self:find(self.preview)
	if p == nil or p.status ~= "pending" then
		self.preview = nil
	end
	if old == nil or old.round ~= (view and view.round) then
		self.preview = nil
	end
	self:render()
	if self.tallyFor then
		self:showTally(self.tallyFor)
	end
	self.o.changed()
end

-- Chips for the requests waiting for your answer.
function RequestsUi.render(self: any)
	local o = self.o
	for _, c in self.stack:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local view = self.view
	if view == nil then
		return
	end
	local waiting = {}
	for _, r in view.requests do
		if r.to == view.you and r.status == "pending" then
			table.insert(waiting, r)
		end
	end
	for i, r in waiting do
		if i > 3 then
			Ui.text(self.stack, string.format("+%d more", #waiting - 3), {
				TextColor3 = C.muted,
				TextSize = 14,
				TextXAlignment = Enum.TextXAlignment.Right,
				LayoutOrder = 99,
			})
			break
		end
		local open = self.preview == r.id
		local chip = Instance.new("TextButton")
		chip.Name = "Request" .. r.id
		chip.AutoButtonColor = true
		chip.Text = ""
		chip.BackgroundColor3 = if open then C.cardHi else C.bg
		chip.BackgroundTransparency = 0.08
		chip.Size = UDim2.fromOffset(if open then 230 else 170, 0)
		chip.AutomaticSize = Enum.AutomaticSize.Y
		chip.LayoutOrder = i
		Ui.corner(chip, 20)
		Ui.stroke(chip, o.colors[r.from] or C.brass, 0.2, 2)
		Ui.padding(chip, 8, 6)
		Ui.list(chip, 6)
		chip.Parent = self.stack

		local row = Instance.new("Frame")
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 0, 28)
		row.LayoutOrder = 1
		Ui.list(row, 8, true).VerticalAlignment = Enum.VerticalAlignment.Center
		row.Parent = chip
		local disc = o.flag(row, 26, r.from)
		disc.LayoutOrder = 1
		Ui.text(row, fname(o.map, r.from) .. " asks", {
			Font = Ui.fonts.bold,
			TextSize = 16,
			TextWrapped = false,
			LayoutOrder = 2,
		})
		for _, d in row:GetDescendants() do
			if d:IsA("GuiObject") then
				d.Active = false -- clicks go to the chip
			end
		end

		if open then
			if (r.conflicts or 0) > 0 then
				Ui.text(chip, "⚠ You already promised this unit something else.", {
					TextSize = 13,
					TextColor3 = C.brass,
					LayoutOrder = 2,
				})
			end
			local buttons = Instance.new("Frame")
			buttons.BackgroundTransparency = 1
			buttons.Size = UDim2.new(1, 0, 0, 38)
			buttons.LayoutOrder = 3
			Ui.list(buttons, 8, true)
			buttons.Parent = chip
			Ui.button(buttons, "Yes", "good", function()
				self:answer(r, true)
			end, { Size = UDim2.new(0.5, -4, 1, 0), TextSize = 17 })
			Ui.button(buttons, "No", "bad", function()
				self:answer(r, false)
			end, { Size = UDim2.new(0.5, -4, 1, 0), TextSize = 17 })
		end

		chip.Activated:Connect(function()
			if self.preview == r.id then
				self.preview = nil
			else
				self.preview = r.id
				local ids = { r.unit }
				if r.order.to then
					table.insert(ids, r.order.to)
				end
				if r.order.target then
					table.insert(ids, r.order.target)
				end
				o.focus(ids)
			end
			self:render()
			o.changed()
		end)
		if not open and (self.seen == nil or not self.seen[r.id]) then
			-- slide in from the right, once
			local sc = Instance.new("UIScale")
			sc.Scale = 0.6
			sc.Parent = chip
			TweenService:Create(sc, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		end
		self.seen = self.seen or {}
		self.seen[r.id] = true
	end
end

function RequestsUi.answer(self: any, r: any, yes: boolean)
	if self.AnswerRequest == nil then
		return
	end
	self.preview = nil
	if yes then
		self.o.onYes(r.order) -- your unit gets the order (you can still change it)
	end
	task.spawn(function()
		local ok, why = (self.AnswerRequest :: RemoteFunction):InvokeServer(r.id, yes)
		if not ok and why then
			self.o.toast(tostring(why))
		end
	end)
	r.status = if yes then "accepted" else "denied"
	self:render()
	self.o.changed()
end

-- Ask another power's unit for an order.
function RequestsUi.send(self: any, order: any)
	if self.SendRequest == nil or order == nil then
		return
	end
	task.spawn(function()
		local ok, why = (self.SendRequest :: RemoteFunction):InvokeServer(order.unit, order)
		if not ok then
			self.o.toast(tostring(why or "Couldn't send that request."))
		else
			local u = self.o.units()[order.unit]
			if u then
				self.o.toast("Asked " .. fname(self.o.map, u.faction) .. ".")
			end
		end
	end)
end

function RequestsUi.withdraw(self: any, id: number)
	if self.WithdrawRequest == nil then
		return
	end
	task.spawn(function()
		(self.WithdrawRequest :: RemoteFunction):InvokeServer(id)
	end)
end

-- Your open request (waiting or accepted) for a unit, if any.
function RequestsUi.outgoingFor(self: any, unit: string): any
	local view = self.view
	if view == nil then
		return nil
	end
	for _, r in view.requests do
		if r.from == view.you and r.unit == unit and (r.status == "pending" or r.status == "accepted") then
			return r
		end
	end
	return nil
end

-- Promises you made this round that your current order for the unit doesn't keep.
function RequestsUi.breaking(self: any, orders: { [string]: any }): { any }
	local out = {}
	local view = self.view
	if view == nil then
		return out
	end
	local units = self.o.units()
	for _, r in view.requests do
		if r.to == view.you and r.status == "accepted" and units[r.unit] and units[r.unit].faction == view.you then
			if not Requests.keeps(r.order, orders[r.unit], units) then
				table.insert(out, r)
			end
		end
	end
	return out
end

-- Extra arrows for the board: your requests, the one you're looking at, and broken promises.
function RequestsUi.arrows(self: any, orders: { [string]: any }): { any }
	local out = {}
	local view = self.view
	if view == nil then
		return out
	end
	local mine = self.o.colors[view.you]
	local function add(o: any, style: string, color: Color3?)
		local copy = table.clone(o)
		copy.style = style
		copy.color = color
		table.insert(out, copy)
	end
	for _, r in view.requests do
		if r.from == view.you then
			if r.status == "pending" then
				add(r.order, "ask")
			elseif r.status == "accepted" then
				add(r.order, "promised", mine)
			end
		elseif r.id == self.preview then
			add(r.order, "ask")
		end
	end
	for _, r in self:breaking(orders) do
		add(r.order, "ghost")
	end
	return out
end

-- The tally with one power, next to the scoreboard. Click the same flag again to close it.
function RequestsUi.toggleTally(self: any, f: string)
	if self.tallyFor == f then
		self.tallyFor = nil
		self.tally.Visible = false
		return
	end
	self:showTally(f)
end

function RequestsUi.showTally(self: any, f: string)
	local o = self.o
	local view = self.view
	if view == nil or f == view.you then
		self.tally.Visible = false
		self.tallyFor = nil
		return
	end
	self.tallyFor = f
	for _, c in self.tally:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local p = view.tally and view.tally[f] or { theyKept = 0, theyBroke = 0, youKept = 0, youBroke = 0, owed = 0 }
	local name = fname(o.map, f)
	Ui.text(self.tally, name .. " and you", { Font = Ui.fonts.title, TextSize = 18, TextColor3 = o.colors[f] or C.text, LayoutOrder = 1 })
	Ui.text(self.tally, string.format("Your asks they said yes to:  <b>%d kept</b> · <b>%d broken</b>", p.theyKept, p.theyBroke), {
		RichText = true,
		TextSize = 14,
		LayoutOrder = 2,
	})
	Ui.text(self.tally, string.format("Their asks you said yes to:  <b>%d kept</b> · <b>%d broken</b>", p.youKept, p.youBroke), {
		RichText = true,
		TextSize = 14,
		LayoutOrder = 3,
	})
	local owed = if p.owed > 0 then string.format("%s owes you %d favor%s.", name, p.owed, if p.owed == 1 then "" else "s")
		elseif p.owed < 0 then string.format("You owe %s %d favor%s.", name, -p.owed, if p.owed == -1 then "" else "s")
		else "Nobody owes anybody."
	Ui.text(self.tally, owed, { TextSize = 14, TextColor3 = C.brass, LayoutOrder = 4 })
	Ui.text(self.tally, "Drag their units to ask for help.", { TextSize = 12, TextColor3 = C.muted, LayoutOrder = 5 })
	self.tally.Visible = true
end

return RequestsUi
