--!strict
-- Tells everyone, in the hall and at the board, when a power's player leaves or comes back.
--
-- A player who drops is never replaced by a visible robot. Their power "has withdrawn from
-- negotiations": no avatar in the war room, no pacts, but its units still move (a caretaker
-- bot, see Launch/BotSeats). A caretaker starts no wars and fights back only against powers
-- that attacked it, so the one rule players need is in the notice itself, and a player it
-- is fighting gets told why and how to end it.
--
-- Works from the seatInfo in every state update: it compares each update with the last
-- one. Notices queue in a slim card under the top bar and also go into the chat log.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Registry = require(Shared:WaitForChild("Maps"):WaitForChild("Registry"))
local Ui = require(script.Parent:WaitForChild("Ui"))

local remotes = ReplicatedStorage:WaitForChild("Remotes")
local StateChanged = remotes:WaitForChild("StateChanged") :: RemoteEvent
local GetState = remotes:WaitForChild("GetState") :: RemoteFunction

local player = Players.LocalPlayer
local C = Ui.colors

local FORGIVE = 2 -- keep in step with Bot.forgiveAfter

local first: any = GetState:InvokeServer()
local names: { [string]: string } = {}
local colors: { [string]: Color3 } = {}
local order: { string } = {}
local entry = first and first.mapName and Registry.get(first.mapName)
if entry then
	for _, f in entry.def.factions do
		names[f.id] = f.name
		colors[f.id] = Color3.fromRGB(f.color.r, f.color.g, f.color.b)
		table.insert(order, f.id)
	end
end

local function nameOf(f: string): string
	return names[f] or f
end

local function me(): string?
	local f = player:GetAttribute("Faction")
	return if typeof(f) == "string" and f ~= "spectator" then f else nil
end

-- The card ------------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "PactfallEnvoys"
gui.ResetOnSpawn = false
gui.DisplayOrder = 5
gui.IgnoreGuiInset = false
gui.Parent = player:WaitForChild("PlayerGui")

local card = Instance.new("Frame")
card.AnchorPoint = Vector2.new(1, 0)
card.Position = UDim2.new(1, -14, 0, 130) -- right edge, under the pacts button (this gui sits below the top bar)
card.Size = UDim2.fromOffset(0, 0)
card.AutomaticSize = Enum.AutomaticSize.XY
card.BackgroundColor3 = C.bg
card.BackgroundTransparency = 0.06
card.Visible = false
card.Parent = gui
Ui.corner(card, 14)
local stroke = Ui.stroke(card, C.brass, 0.5)
Ui.padding(card, 20, 10)
Ui.list(card, 2)

-- one line each, sized to the text (the card grows to fit)
local title = Ui.text(card, "", { Font = Ui.fonts.button, TextSize = 20, LayoutOrder = 1 })
local sub = Ui.text(card, "", { TextSize = 15, TextColor3 = C.muted, LayoutOrder = 2 })
for _, l in { title, sub } do
	l.Size = UDim2.fromOffset(0, 0)
	l.AutomaticSize = Enum.AutomaticSize.XY
	l.TextWrapped = false
end

local queue: { { title: string, sub: string, color: Color3? } } = {}
local showing = false

local function chatLine(text: string)
	pcall(function()
		local channels = TextChatService:FindFirstChild("TextChannels")
		local sys = channels and (channels:FindFirstChild("RBXSystem") or channels:FindFirstChild("RBXGeneral"))
		if sys then
			(sys :: TextChannel):DisplaySystemMessage("<i>" .. text .. "</i>")
		end
	end)
end

local function showNext()
	if showing then
		return
	end
	local n = table.remove(queue, 1)
	if n == nil then
		return
	end
	showing = true
	title.Text, sub.Text = n.title, n.sub
	sub.Visible = n.sub ~= ""
	stroke.Color = n.color or C.brass
	card.BackgroundTransparency = 1
	title.TextTransparency, sub.TextTransparency = 1, 1
	card.Visible = true
	local inInfo = TweenInfo.new(0.3)
	TweenService:Create(card, inInfo, { BackgroundTransparency = 0.06 }):Play()
	TweenService:Create(title, inInfo, { TextTransparency = 0 }):Play()
	TweenService:Create(sub, inInfo, { TextTransparency = 0 }):Play()
	task.delay(6, function()
		local out = TweenInfo.new(0.5)
		TweenService:Create(card, out, { BackgroundTransparency = 1 }):Play()
		TweenService:Create(title, out, { TextTransparency = 1 }):Play()
		TweenService:Create(sub, out, { TextTransparency = 1 }):Play()
		task.wait(0.55)
		card.Visible = false
		showing = false
		showNext()
	end)
end

local function notify(f: string?, t: string, s: string)
	table.insert(queue, { title = t, sub = s, color = if f then colors[f] else nil })
	chatLine(if s ~= "" then t .. ". " .. s else t .. ".")
	showNext()
end

local function listNames(ids: { string }): string
	local out = {}
	for _, f in ids do
		table.insert(out, nameOf(f))
	end
	if #out <= 1 then
		return out[1] or ""
	end
	return table.concat(out, ", ", 1, #out - 1) .. " and " .. out[#out]
end

-- Watching the seats ------------------------------------------------------------------------
local last: { [string]: any }? = nil
local lastPhase: string? = nil
local announcedSilent = false

local function has(list: { string }?, f: string?): boolean
	return f ~= nil and list ~= nil and table.find(list, f) ~= nil
end

local function onState(s: any)
	local seats = s.seatInfo
	if typeof(seats) ~= "table" then
		return
	end
	local you = me()
	-- A new game: say once which powers have no envoy at all (full bots, never played).
	if s.phase == "lobby" or s.phase == "over" then
		announcedSilent = false
	elseif s.phase == "orders" and lastPhase ~= "orders" and not announcedSilent and s.year == 1 then
		announcedSilent = true
		local silent = {}
		for _, f in order do
			local seat = seats[f]
			if seat and seat.bot and not seat.withdrawn then
				table.insert(silent, f)
			end
		end
		if #silent > 0 then
			notify(
				if #silent == 1 then silent[1] else nil,
				"No envoy from " .. listNames(silent),
				if #silent == 1 then "It plays in silence and makes no pacts." else "They play in silence and make no pacts."
			)
		end
	end
	lastPhase = s.phase
	-- seats change wholesale between games (reshuffle, lobby): only report changes mid-game
	local midGame = s.phase ~= "lobby" and s.phase ~= "over" and s.phase ~= nil
	if last and midGame then
		for _, f in order do
			local was, now = (last :: any)[f], seats[f]
			if was and now and f ~= you then
				if now.withdrawn and not was.withdrawn then
					notify(f, nameOf(f) .. " has withdrawn from negotiations", "Its units still move. It starts no wars and only fights back.")
				elseif was.withdrawn and not now.withdrawn and now.userId then
					if now.userId == was.userId then
						notify(f, nameOf(f) .. " returns to the table", "You can talk and make pacts with " .. nameOf(f) .. " again.")
					else
						notify(f, "A new envoy takes " .. nameOf(f) .. "'s seat", "You can talk and make pacts with " .. nameOf(f) .. " again.")
					end
				elseif was.bot and not was.withdrawn and now.userId and not now.away then
					notify(f, "An envoy arrives for " .. nameOf(f), "You can talk and make pacts with " .. nameOf(f) .. " now.")
				end
				-- a withdrawn power fighting us back, or making peace again
				if you and now.withdrawn then
					local before, after = has(was.fighting, you), has(now.fighting, you)
					if after and not before then
						notify(f, nameOf(f) .. " is fighting back", string.format("You attacked it. Leave it alone for %d rounds and it will stop.", FORGIVE))
					elseif before and not after and was.withdrawn then
						notify(f, nameOf(f) .. " stops fighting you", "Your border with " .. nameOf(f) .. " is quiet again.")
					end
				end
			end
		end
	end
	last = seats
end

if first then
	last = first.seatInfo
	lastPhase = first.phase
	announcedSilent = first.phase ~= "lobby" and first.phase ~= "over"
end
StateChanged.OnClientEvent:Connect(onState)
