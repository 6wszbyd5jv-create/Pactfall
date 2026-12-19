--!strict
-- The war room: builds the hall and meeting rooms, decides from each player's position which
-- room they're in, and enforces doors, moderators, kicks and knocks (rules in WarRoom/Rooms).
-- It also routes chat so that what's said in a room stays in it:
--   text  - one TextChannel per room plus "Hall"; a player is only ever a member of the one for
--           the space they stand in, and a ShouldDeliverCallback double-checks on delivery.
--   voice - with the Audio API on, each voice player's AudioDeviceInput only lets the players
--           in the same space hear it (AccessType Allow + SetUserIdAccessList).
-- Only runs when the Workspace attribute WarRoom is true (set in default.project.json).
--
-- Replicated state (read by client/WarRoomController):
--   Player attributes:  Room (room id, absent in the hall), AtTable (bool)
--   Room model attributes: DoorOpen, Moderator (userId, 0 for none), Occupants and Knockers
--     (comma-separated userIds), Factions (comma-separated faction ids, entry order)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")
local TweenService = game:GetService("TweenService")

if workspace:GetAttribute("WarRoom") ~= true then
	return
end
-- Lobby servers have no game, so no war room (Lobby.server builds the lobby hall instead).
local Role = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Launch"):WaitForChild("Role"))
if Role.isLobby() then
	return
end

local WarRoomShared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WarRoom")
local Layout = require(WarRoomShared:WaitForChild("Layout"))
local Rooms = require(WarRoomShared:WaitForChild("Rooms"))
local Registry = require(ReplicatedStorage.Shared:WaitForChild("Maps"):WaitForChild("Registry"))
local Builder = require(script.Parent:WaitForChild("WarRoomBuilder"))

local function log(...)
	print("[Pactfall war room]", ...)
end

local root = Builder.build()
local roomModels = root:WaitForChild("Rooms")

local ids = {}
for _, r in Layout.rooms do
	table.insert(ids, r.id)
end
local state = Rooms.new(ids)

local function now(): number
	return workspace:GetServerTimeNow()
end

-- Remotes ---------------------------------------------------------------------------------
local remotes = Instance.new("Folder")
remotes.Name = "WarRoomRemotes"
local RoomAction = Instance.new("RemoteEvent") -- client -> server: ("kick" | "admit", userId)
RoomAction.Name = "RoomAction"
RoomAction.Parent = remotes
local RoomNotice = Instance.new("RemoteEvent") -- server -> client: (kind, text, data?)
RoomNotice.Name = "RoomNotice"
RoomNotice.Parent = remotes
remotes.Parent = ReplicatedStorage

local function notify(player: Player?, kind: string, text: string, data: any?)
	if player then
		RoomNotice:FireClient(player, kind, text, data)
	end
end

-- Faction look-ups (GameService sets the Faction attribute when it seats a player)
local factionInfo: { [string]: any } = {}
local mapDef: any = nil
local onMapLoaded: () -> () = function() end
task.spawn(function()
	local mapName = workspace:GetAttribute("Map")
	while mapName == nil do
		workspace:GetAttributeChangedSignal("Map"):Wait()
		mapName = workspace:GetAttribute("Map")
	end
	mapDef = Registry.get(mapName :: string).def
	for _, f in mapDef.factions do
		factionInfo[f.id] = f
	end
	onMapLoaded()
end)

local function factionOf(p: Player): string?
	local f = p:GetAttribute("Faction")
	if typeof(f) == "string" and f ~= "spectator" then
		return f
	end
	return nil
end

-- A power's name, or the player's display name, with no markup (for signs).
local function plainName(uid: number): string
	local p = Players:GetPlayerByUserId(uid)
	if p == nil then
		return "Someone"
	end
	local f = factionOf(p)
	local info = f and factionInfo[f]
	return if info then info.name else p.DisplayName
end

local function displayName(uid: number): string
	local p = Players:GetPlayerByUserId(uid)
	if p == nil then
		return "Someone"
	end
	local f = factionOf(p)
	local info = f and factionInfo[f]
	return if info then info.name else p.DisplayName
end

-- Text channels -----------------------------------------------------------------------------
local channelFolder = TextChatService:FindFirstChild("PactfallChannels")
if channelFolder == nil then
	channelFolder = Instance.new("Folder")
	channelFolder.Name = "PactfallChannels"
	channelFolder.Parent = TextChatService
end

local channels: { [string]: TextChannel } = {}
-- Gunboat games (Workspace attribute Press = false) have no talking while a game runs.
local function talkAllowed(): boolean
	if workspace:GetAttribute("Press") ~= false then
		return true
	end
	local phase = workspace:GetAttribute("Phase")
	return phase == nil or phase == "lobby" or phase == "over"
end

local function makeChannel(space: string): TextChannel
	local c = Instance.new("TextChannel")
	c.Name = if space == Rooms.HALL then "Hall" else "Room_" .. space
	c:SetAttribute("Space", space)
	-- Second safeguard: deliver only if sender and recipient both stand in this space now.
	c.ShouldDeliverCallback = function(message: TextChatMessage, recipient: TextSource): boolean
		local sender = message.TextSource
		if sender == nil then
			return true -- system messages
		end
		if not talkAllowed() then
			return false
		end
		return Rooms.spaceOf(state, sender.UserId) == space and Rooms.spaceOf(state, recipient.UserId) == space
	end
	c.Parent = channelFolder
	channels[space] = c
	return c
end
makeChannel(Rooms.HALL)
for _, id in ids do
	makeChannel(id)
end

local textSpace: { [number]: string } = {} -- the channel each player has been put in

local function sourceIn(c: TextChannel, uid: number): TextSource?
	for _, s in c:GetChildren() do
		if s:IsA("TextSource") and s.UserId == uid then
			return s
		end
	end
	return nil
end

local function moveText(player: Player, space: string)
	local uid = player.UserId
	if textSpace[uid] == space then
		return
	end
	textSpace[uid] = space
	for other, c in channels do
		if other ~= space then
			local s = sourceIn(c, uid)
			if s then
				s:Destroy()
			end
		end
	end
	task.spawn(function()
		local c = channels[space]
		if sourceIn(c, uid) == nil then
			-- AddUserAsync gives nothing back for players who can't chat; that's fine, they
			-- can still ask with unit requests on the board.
			local ok, err = pcall(function()
				c:AddUserAsync(uid)
			end)
			if not ok then
				warn("[Pactfall war room] could not add", player.Name, "to", c.Name, err)
			end
		end
		-- they may have moved on while we waited
		if textSpace[uid] ~= space then
			local s = sourceIn(c, uid)
			if s then
				s:Destroy()
			end
		end
	end)
end

-- Voice -------------------------------------------------------------------------------------
local function voiceInput(player: Player): AudioDeviceInput?
	return player:FindFirstChildOfClass("AudioDeviceInput")
end

local function updateVoice()
	local bySpace: { [string]: { number } } = {}
	for _, p in Players:GetPlayers() do
		local space = Rooms.spaceOf(state, p.UserId)
		bySpace[space] = bySpace[space] or {}
		table.insert(bySpace[space], p.UserId)
	end
	for _, p in Players:GetPlayers() do
		local input = voiceInput(p)
		if input then
			local list = if talkAllowed() then bySpace[Rooms.spaceOf(state, p.UserId)] or {} else {}
			local ok, err = pcall(function()
				input.AccessType = Enum.AccessModifierType.Allow
				input:SetUserIdAccessList(list)
			end)
			if not ok then
				warn("[Pactfall war room] voice routing failed for", p.Name, err)
			end
		end
	end
end

-- Room visuals and replicated attributes ---------------------------------------------------------
local function setDoorVisual(model: Model, open: boolean)
	local door = model:FindFirstChild("Door") :: BasePart
	local x = door:GetAttribute(if open then "OpenX" else "ClosedX") :: number
	local z = door:GetAttribute(if open then "OpenZ" else "ClosedZ") :: number
	local goal = CFrame.new(x, door.Position.Y, z)
	door.CanCollide = not open
	TweenService:Create(door, TweenInfo.new(0.6, Enum.EasingStyle.Quad), { CFrame = goal }):Play()
	local lamp = model:FindFirstChild("SessionLamp") :: BasePart
	lamp.Color = if open then Color3.fromRGB(60, 20, 20) else Color3.fromRGB(230, 40, 40)
	lamp.Material = if open then Enum.Material.SmoothPlastic else Enum.Material.Neon
	local lever = model:FindFirstChild("Lever") :: BasePart
	local base = lever.Position
	lever.CFrame = CFrame.new(base) * CFrame.Angles(0, 0, math.rad(if open then 25 else -25))
	local prompt = lever:FindFirstChild("LeverPrompt") :: ProximityPrompt
	prompt.ActionText = if open then "Close door" else "Open door"
end

local function joinIds(list: { number }): string
	local parts = {}
	for _, uid in list do
		table.insert(parts, tostring(uid))
	end
	return table.concat(parts, ",")
end

local function renderFlags(model: Model, factions: { string })
	local sign = model:FindFirstChild("FlagSign") :: BasePart
	local frame = (sign:FindFirstChildOfClass("SurfaceGui") :: SurfaceGui):FindFirstChild("Flags") :: Frame
	for _, c in frame:GetChildren() do
		if c:IsA("Frame") then
			c:Destroy()
		end
	end
	for i, f in factions do
		local info = factionInfo[f]
		local color = if info then Color3.fromRGB(info.color.r, info.color.g, info.color.b) else Color3.fromRGB(120, 120, 120)
		-- a simple flag: field in the power's colour with a light band and its short name
		local flag = Instance.new("Frame")
		flag.LayoutOrder = i
		flag.Size = UDim2.new(0, 220, 1, 0)
		flag.BackgroundColor3 = color
		flag.BorderSizePixel = 0
		local band = Instance.new("Frame")
		band.Size = UDim2.new(0.28, 0, 1, 0)
		band.BackgroundColor3 = color:Lerp(Color3.new(1, 1, 1), 0.55)
		band.BorderSizePixel = 0
		band.Parent = flag
		local label = Instance.new("TextLabel")
		label.Position = UDim2.fromScale(0.3, 0.1)
		label.Size = UDim2.fromScale(0.68, 0.8)
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.BuilderSansExtraBold
		label.TextScaled = true
		label.TextColor3 = Color3.new(1, 1, 1)
		label.TextStrokeTransparency = 0.4
		label.Text = if info then info.name else f -- names, never codes
		label.Parent = flag
		flag.Parent = frame
	end
end

-- The map panel ---------------------------------------------------------------------------------
-- One framed map per power on each room's wall, a locator map of the board with that power's
-- homes picked out. Clicking it invites that power's player; if they're inside, the
-- moderator's click shows them out (they may walk back in while the door is open).
local function playerFor(f: string): Player?
	for _, p in Players:GetPlayers() do
		if factionOf(p) == f then
			return p
		end
	end
	return nil
end

local function colorOf(info: any): Color3
	return Color3.fromRGB(info.color.r, info.color.g, info.color.b)
end

local function drawLocator(gui: SurfaceGui, info: any)
	gui:ClearAllChildren()
	local minX: number, maxX: number, minY: number, maxY: number = math.huge, -math.huge, math.huge, -math.huge
	for _, prov in mapDef.provinces do
		if prov.pos then
			local px: number, py: number = prov.pos.x, prov.pos.y
			minX, maxX = math.min(minX, px), math.max(maxX, px)
			minY, maxY = math.min(minY, py), math.max(maxY, py)
		end
	end
	local spanX: number = math.max(1, maxX - minX)
	local spanY: number = math.max(1, maxY - minY)
	local field = Instance.new("Frame")
	field.Name = "Field"
	field.Position = UDim2.fromScale(0.06, 0.2)
	field.Size = UDim2.fromScale(0.88, 0.58)
	field.BackgroundColor3 = Color3.fromRGB(150, 178, 186) -- sea
	field.BorderSizePixel = 0
	field.Parent = gui
	local color = colorOf(info)
	for _, prov in mapDef.provinces do
		if prov.pos and prov.kind ~= "sea" then
			local mine = prov.home == info.id
			local size = if mine then 0.13 else 0.08
			local dot = Instance.new("Frame")
			dot.AnchorPoint = Vector2.new(0.5, 0.5)
			dot.Position = UDim2.fromScale(0.05 + 0.9 * ((prov.pos.x :: number) - minX) / spanX,
				0.07 + 0.86 * ((prov.pos.y :: number) - minY) / spanY)
			dot.Size = UDim2.fromScale(size, size)
			dot.SizeConstraint = Enum.SizeConstraint.RelativeYY
			dot.BackgroundColor3 = if mine then color else Color3.fromRGB(196, 176, 132)
			dot.BorderSizePixel = 0
			dot.ZIndex = if mine then 3 else 2
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0.5, 0)
			corner.Parent = dot
			dot.Parent = field
		end
	end
	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.Size = UDim2.fromScale(1, 0.18)
	title.BackgroundColor3 = color
	title.BorderSizePixel = 0
	title.Font = Enum.Font.Garamond
	title.TextScaled = true
	title.TextColor3 = Color3.new(1, 1, 1)
	title.TextStrokeTransparency = 0.5
	title.Text = info.name
	title.Parent = gui
	local status = Instance.new("TextLabel")
	status.Name = "Status"
	status.Position = UDim2.fromScale(0, 0.8)
	status.Size = UDim2.fromScale(1, 0.18)
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.SpecialElite
	status.TextScaled = true
	status.TextColor3 = Color3.fromRGB(52, 34, 22)
	status.Text = ""
	status.Parent = gui
end

local function mapsOf(id: string): { BasePart }
	local out = {}
	local model = roomModels:FindFirstChild(id)
	local panel = model and model:FindFirstChild("MapPanel")
	if panel then
		for i = 1, Builder.MAP_SLOTS do
			local m = panel:FindFirstChild("Map" .. i)
			if m then
				table.insert(out, m :: BasePart)
			end
		end
	end
	return out
end

local function refreshMaps(id: string)
	local r = state.rooms[id]
	for _, m in mapsOf(id) do
		local f = m:GetAttribute("Faction")
		local gui = m:FindFirstChild("Face")
		local status = gui and gui:FindFirstChild("Status") :: TextLabel?
		if typeof(f) == "string" and f ~= "" and status then
			local p = playerFor(f)
			status.Text = if p == nil then "No envoy"
				elseif state.where[p.UserId] == id then (if r.moderator == p.UserId then "Here (moderator)" else "In this room")
				else "Invite"
		end
	end
end

onMapLoaded = function()
	for _, id in ids do
		for i, m in mapsOf(id) do
			local info = mapDef.factions[i]
			local frame = (m.Parent :: Instance):FindFirstChild("Frame" .. i) :: BasePart?
			local click = m:FindFirstChildOfClass("ClickDetector")
			local gui = m:FindFirstChild("Face") :: SurfaceGui?
			m:SetAttribute("Faction", if info then info.id else "")
			m.Transparency = if info then 0 else 1
			if frame then
				frame.Transparency = m.Transparency
			end
			if click then
				click.MaxActivationDistance = if info then 24 else 0
			end
			if gui then
				if info then
					drawLocator(gui, info)
				else
					gui:ClearAllChildren()
				end
			end
		end
		refreshMaps(id)
	end
end
if mapDef then -- the map was already known when the script started
	onMapLoaded()
end

local function refreshRoom(id: string)
	local r = state.rooms[id]
	local model = roomModels:FindFirstChild(id) :: Model
	if model == nil then
		return
	end
	local wasOpen = model:GetAttribute("DoorOpen")
	if wasOpen ~= r.doorOpen then
		model:SetAttribute("DoorOpen", r.doorOpen)
		setDoorVisual(model, r.doorOpen)
	end
	model:SetAttribute("Moderator", r.moderator or 0)
	model:SetAttribute("Occupants", joinIds(r.occupants))
	model:SetAttribute("Knockers", joinIds(Rooms.knockers(state, id, now())))
	local factions = {}
	for _, uid in r.occupants do
		local p = Players:GetPlayerByUserId(uid)
		local f = p and factionOf(p)
		if f and not table.find(factions, f) then
			table.insert(factions, f)
		end
	end
	local key = table.concat(factions, ",")
	if model:GetAttribute("Factions") ~= key then
		model:SetAttribute("Factions", key)
		renderFlags(model, factions)
	end
	refreshMaps(id)
end

local function rootPart(p: Player): BasePart?
	local c = p.Character
	return c and c:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function placeAt(p: Player, x: number, z: number, faceX: number, faceZ: number)
	local c = p.Character
	if c then
		local at = Vector3.new(x, Layout.FLOOR_Y + 3, z)
		c:PivotTo(CFrame.lookAt(at, at + Vector3.new(faceX, 0, faceZ)))
	end
end

local function putOutside(p: Player, roomId: string)
	local r = Layout.roomById[roomId]
	placeAt(p, r.outside.x, r.outside.z, r.out.x, r.out.z)
end

local function putInside(p: Player, roomId: string)
	local r = Layout.roomById[roomId]
	placeAt(p, r.inside.x, r.inside.z, -r.out.x, -r.out.z)
end

-- Membership loop -----------------------------------------------------------------------------
local refusedNoticeAt: { [number]: number } = {}

local function afterSpaceChange(p: Player)
	local space = Rooms.spaceOf(state, p.UserId)
	p:SetAttribute("Room", if space == Rooms.HALL then nil else space)
	moveText(p, space)
end

local function observe(p: Player)
	local rp = rootPart(p)
	local roomId: string? = nil
	if rp then
		local pos = rp.Position
		local r = Layout.roomAt(pos.X, pos.Y, pos.Z)
		roomId = if r then r.id else nil
		local atTable = Layout.atTable(pos.X, pos.Y, pos.Z)
		if p:GetAttribute("AtTable") ~= atTable then
			p:SetAttribute("AtTable", atTable)
		end
	end
	local before = Rooms.spaceOf(state, p.UserId)
	local o = Rooms.observe(state, p.UserId, roomId, now(), factionOf(p) ~= nil)
	if o.refused then
		putOutside(p, o.refused)
		local last = refusedNoticeAt[p.UserId]
		if last == nil or now() - last > 2 then
			refusedNoticeAt[p.UserId] = now()
			local why = if o.reason == "blocked"
				then string.format("You were removed from this room. You can go back in %d s, or knock.",
					math.ceil(Rooms.blockedFor(state, p.UserId, o.refused, now())))
				elseif o.reason == "spectator" then "Only seated players can use the meeting rooms."
				else "That door is shut. Knock to ask the moderator to let you in."
			notify(p, "refused", why)
		end
	end
	for _, id in o.changed do
		refreshRoom(id)
	end
	if Rooms.spaceOf(state, p.UserId) ~= before or textSpace[p.UserId] == nil then
		afterSpaceChange(p)
		return true
	end
	return false
end

task.spawn(function()
	local lastKnockRefresh = 0
	while true do
		local changed = false
		for _, p in Players:GetPlayers() do
			if observe(p) then
				changed = true
			end
		end
		if changed then
			updateVoice()
		end
		-- knocks lapse after a while; keep the moderator's list current
		if now() - lastKnockRefresh > 1 then
			lastKnockRefresh = now()
			for _, id in ids do
				local model = roomModels:FindFirstChild(id)
				local list = joinIds(Rooms.knockers(state, id, now()))
				if model and model:GetAttribute("Knockers") ~= list then
					model:SetAttribute("Knockers", list)
				end
			end
		end
		task.wait(0.15)
	end
end)

for _, id in ids do
	refreshRoom(id)
end

-- Moves someone the moderator admitted inside, past a shut door.
local function letIn(modId: number, roomId: string, targetPlayer: Player): boolean
	local ok = Rooms.admit(state, modId, roomId, targetPlayer.UserId, now())
	if ok then
		log(modId, "admitted", targetPlayer.UserId, "to", roomId)
		putInside(targetPlayer, roomId)
		notify(targetPlayer, "info", displayName(modId) .. " let you in.")
		observe(targetPlayer)
		refreshRoom(roomId)
		updateVoice()
	end
	return ok
end

-- Prompts --------------------------------------------------------------------------------------
for _, id in ids do
	local model = roomModels:FindFirstChild(id) :: Model
	local lever = (model:FindFirstChild("Lever") :: BasePart):FindFirstChild("LeverPrompt") :: ProximityPrompt
	lever.Triggered:Connect(function(p: Player)
		observe(p) -- make sure we know they're inside
		local r = state.rooms[id]
		local ok, why = Rooms.setDoor(state, p.UserId, id, not r.doorOpen, now())
		if ok then
			log(p.Name, if r.doorOpen then "opened" else "closed", id)
			refreshRoom(id)
			for _, uid in r.occupants do
				if uid ~= p.UserId then
					notify(Players:GetPlayerByUserId(uid), "door", displayName(p.UserId) .. (if r.doorOpen then " opened the door." else " closed the door."))
				end
			end
		elseif why == "not inside" then
			notify(p, "refused", "Only people inside the room can work the lever.")
		end
	end)
	local knock = (model:FindFirstChild("KnockButton") :: BasePart):FindFirstChild("KnockPrompt") :: ProximityPrompt
	knock.Triggered:Connect(function(p: Player)
		if factionOf(p) == nil then
			notify(p, "refused", "Only seated players can use the meeting rooms.")
			return
		end
		local r = state.rooms[id]
		-- invited and the door is shut: the knock lets them straight in
		if r.moderator and Rooms.invited(state, p.UserId, id, now()) and letIn(r.moderator, id, p) then
			return
		end
		local ok, inside = Rooms.knock(state, p.UserId, id, now())
		if ok then
			for _, uid in inside do
				notify(Players:GetPlayerByUserId(uid), "knock", displayName(p.UserId) .. " is knocking.", { userId = p.UserId })
			end
			notify(p, "info", "You knocked. The moderator can let you in.")
			refreshRoom(id)
		elseif #state.rooms[id].occupants == 0 then
			notify(p, "info", "Nobody is inside.")
		end
	end)
end

-- Moderator actions ---------------------------------------------------------------------------
-- The moderator removes someone: from the room card or by clicking their map on the wall.
local function kick(p: Player, roomId: string, target: number)
	local ok, why = Rooms.kick(state, p.UserId, roomId, target, now())
	if ok then
		log(p.Name, "kicked", target, "from", roomId)
		local targetPlayer = Players:GetPlayerByUserId(target)
		if targetPlayer then
			putOutside(targetPlayer, roomId)
			afterSpaceChange(targetPlayer)
			local block = state.config.blockSeconds
			notify(targetPlayer, "kicked", string.format("%s showed you out of %s.%s",
				plainName(p.UserId), Layout.roomById[roomId].name,
				if block > 0 then string.format(" You can't go back in for %d s.", block)
					else " You can walk back in while the door is open."))
		end
		refreshRoom(roomId)
		updateVoice()
	elseif why == "too fast" then
		notify(p, "info", "One removal per second.")
	elseif why == "not moderator" then
		notify(p, "refused", "Only the room's moderator can remove people.")
	end
end

-- Someone inside clicks a power's map: invite that power's player, or (moderator only) show
-- them out if they're already inside.
local function clickMap(p: Player, roomId: string, f: string)
	observe(p)
	if state.where[p.UserId] ~= roomId then
		notify(p, "refused", "Step inside the room to use its maps.")
		return
	end
	local target = playerFor(f)
	local info = factionInfo[f]
	local name = if info then info.name else f
	if target == nil then
		notify(p, "info", name .. " has no envoy in the war room.")
		return
	end
	if target == p then
		return
	end
	if state.where[target.UserId] == roomId then
		kick(p, roomId, target.UserId)
		return
	end
	local ok, why = Rooms.invite(state, p.UserId, roomId, target.UserId, now())
	if ok then
		log(p.Name, "invited", target.Name, "to", roomId)
		notify(target, "invite", string.format("%s wants to speak with you in %s.", plainName(p.UserId), Layout.roomById[roomId].name),
			{ roomId = roomId, userId = p.UserId })
		notify(p, "info", "You invited " .. name .. ".")
	elseif why == "too fast" then
		notify(p, "info", "You just invited " .. name .. ".")
	end
end

for _, id in ids do
	for _, m in mapsOf(id) do
		local click = m:FindFirstChildOfClass("ClickDetector")
		if click then
			click.MouseClick:Connect(function(p: Player)
				local f = m:GetAttribute("Faction")
				if typeof(f) == "string" and f ~= "" then
					clickMap(p, id, f)
				end
			end)
		end
	end
end

local lastAction: { [number]: number } = {}
RoomAction.OnServerEvent:Connect(function(p: Player, action: any, target: any)
	local t = now()
	if lastAction[p.UserId] and t - lastAction[p.UserId] < 0.25 then
		return
	end
	lastAction[p.UserId] = t
	if action == "accept" then
		-- clicking an invite: move them into the room that invited them
		if typeof(target) ~= "string" or state.rooms[target] == nil or factionOf(p) == nil then
			return
		end
		local ok, why = Rooms.acceptInvite(state, p.UserId, target, t)
		if ok then
			log(p.Name, "accepted an invite to", target)
			putInside(p, target)
			observe(p)
			refreshRoom(target)
			updateVoice()
		elseif why == "empty" then
			notify(p, "info", "Everyone has left " .. Layout.roomById[target].name .. ".")
		elseif why == "not invited" then
			notify(p, "info", "That invite has run out.")
		end
		return
	end
	if typeof(target) ~= "number" or (action ~= "kick" and action ~= "admit") then
		return
	end
	local roomId = state.where[p.UserId]
	if roomId == nil then
		return
	end
	local targetPlayer = Players:GetPlayerByUserId(target)
	if action == "kick" then
		kick(p, roomId, target)
	elseif targetPlayer then
		letIn(p.UserId, roomId, targetPlayer)
	end
end)

-- Joining and leaving ---------------------------------------------------------------------------
local function setup(p: Player)
	p.ChildAdded:Connect(function(child)
		if child:IsA("AudioDeviceInput") then
			updateVoice()
		end
	end)
	-- a newly seated player may now enter rooms; re-check
	p:GetAttributeChangedSignal("Faction"):Connect(function()
		observe(p)
		for _, id in ids do
			refreshMaps(id)
		end
	end)
end
Players.PlayerAdded:Connect(setup)
for _, p in Players:GetPlayers() do
	setup(p)
end

workspace:GetAttributeChangedSignal("Press"):Connect(updateVoice)
workspace:GetAttributeChangedSignal("Phase"):Connect(updateVoice)

Players.PlayerRemoving:Connect(function(p: Player)
	for _, id in Rooms.remove(state, p.UserId) do
		refreshRoom(id)
	end
	textSpace[p.UserId] = nil
	updateVoice()
	task.defer(function() -- once they're off the player list
		for _, id in ids do
			refreshMaps(id)
		end
	end)
end)

log("ready:", #ids, "rooms")
