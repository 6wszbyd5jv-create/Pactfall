--!strict
-- The player's side of the war room (only when the Workspace attribute WarRoom is true):
--   * the conference table: a live miniature of the board sits on it; a prompt zooms the camera
--     onto the miniature and sets BoardOpen, which BoardController watches to show the full
--     board; walking is paused until "Leave table" (or Q), which zooms back out
--   * the room card: who's in your room, who moderates it, kick and admit buttons
--   * notices from the server (refused at a door, kicked, knocks), wall clocks and the bell
--   * chat target: the chat bar always types into the channel for the space you stand in
-- The server decides everything that matters (see server/WarRoom.server); this only shows it.

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TextChatService = game:GetService("TextChatService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

-- Lobby servers have no game: the lobby hall and the Play card (LaunchController) run there.
if workspace:GetAttribute("ServerRole") == "lobby" then
	return
end

if workspace:GetAttribute("WarRoom") ~= true then
	return
end

local Ui = require(script.Parent:WaitForChild("Ui"))
local Registry = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Maps"):WaitForChild("Registry"))
local Layout = require(ReplicatedStorage.Shared:WaitForChild("WarRoom"):WaitForChild("Layout"))

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local root = workspace:WaitForChild("WarRoom")
local roomModels = root:WaitForChild("Rooms")
local remotes = ReplicatedStorage:WaitForChild("WarRoomRemotes")
local RoomAction = remotes:WaitForChild("RoomAction") :: RemoteEvent
local RoomNotice = remotes:WaitForChild("RoomNotice") :: RemoteEvent

-- Names -------------------------------------------------------------------------------------
local factions: { [string]: any } = {}
local function loadFactions()
	local name = workspace:GetAttribute("Map")
	if typeof(name) == "string" then
		for _, f in Registry.get(name).def.factions do
			factions[f.id] = f
		end
	end
end
loadFactions()
workspace:GetAttributeChangedSignal("Map"):Connect(loadFactions)

local function factionOf(p: Player?): string?
	local f = p and p:GetAttribute("Faction")
	return if typeof(f) == "string" and f ~= "spectator" then f else nil
end

local function colorOf(f: string?): Color3
	local info = f and factions[f]
	return if info then Color3.fromRGB(info.color.r, info.color.g, info.color.b) else Ui.colors.muted
end

local function nameOf(uid: number): (string, string?)
	local p = Players:GetPlayerByUserId(uid)
	if p == nil then
		return "Someone", nil
	end
	local f = factionOf(p)
	local info = f and factions[f]
	return if info then string.format("%s <font color=\"#9aa0ae\">(%s)</font>", info.name, p.DisplayName) else p.DisplayName, f
end

-- Screen ----------------------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "PactfallWarRoom"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 5
gui.Parent = player:WaitForChild("PlayerGui")
-- silent games switch the war room off (GameService): everything happens on the map
workspace:GetAttributeChangedSignal("WarRoom"):Connect(function()
	gui.Enabled = workspace:GetAttribute("WarRoom") == true
	if not gui.Enabled then
		player:SetAttribute("CameraHeld", nil)
	end
end)

local column = Instance.new("Frame")
column.Name = "Column"
column.BackgroundTransparency = 1
column.Position = UDim2.fromOffset(12, 118) -- under Roblox's top bar and the profile row
column.Size = UDim2.new(0, 300, 1, -200)
column.Parent = gui
Ui.list(column, 8)

local notices = Instance.new("Frame")
notices.Name = "Notices"
notices.BackgroundTransparency = 1
notices.Size = UDim2.new(1, 0, 0, 0)
notices.AutomaticSize = Enum.AutomaticSize.Y
notices.LayoutOrder = 1
notices.Parent = column
Ui.list(notices, 6)

local roomCard = Ui.card(column, { LayoutOrder = 2 })
Ui.padding(roomCard, 12, 10)
Ui.list(roomCard, 6)

-- Notices ----------------------------------------------------------------------------------------
local function toast(text: string, tone: string?, seconds: number?): Frame
	local card = Ui.card(notices, {
		BackgroundColor3 = if tone == "bad" then Color3.fromRGB(70, 30, 30) elseif tone == "brass" then Color3.fromRGB(64, 52, 28) else Ui.colors.card,
	})
	Ui.padding(card, 12, 8)
	Ui.list(card, 6)
	Ui.text(card, text, { TextSize = 15, LayoutOrder = 1 })
	task.delay(seconds or 5, function()
		card:Destroy()
	end)
	return card
end

local bell = Instance.new("Sound")
bell.Name = "PactfallBell"
bell.SoundId = "rbxasset://sounds/electronicpingshort.wav"
bell.Volume = 0.8
bell.Parent = SoundService

local knockSound = Instance.new("Sound")
knockSound.Name = "PactfallKnock"
knockSound.SoundId = "rbxasset://sounds/electronicpingshort.wav"
knockSound.PlaybackSpeed = 0.6
knockSound.Volume = 0.7
knockSound.Parent = SoundService

RoomNotice.OnClientEvent:Connect(function(kind: string, text: string, data: any)
	if kind == "knock" then
		knockSound:Play()
		toast(text, "brass", 6)
	elseif kind == "invite" then
		knockSound:Play()
		local card = toast(text, "brass", 20)
		local roomId = typeof(data) == "table" and data.roomId
		if typeof(roomId) == "string" then
			Ui.button(card, "Go there", "primary", function()
				RoomAction:FireServer("accept", roomId)
				card:Destroy()
			end, { LayoutOrder = 2 })
		end
	elseif kind == "kicked" or kind == "refused" then
		toast(text, "bad", 6)
	else
		toast(text, nil, 4)
	end
end)

-- The map table ------------------------------------------------------------------------------------
local controls: any = nil
local function getControls(): any
	if controls == nil then
		local ok, pm = pcall(function()
			return require(player:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule") :: ModuleScript) :: any
		end)
		if ok and pm then
			controls = pm:GetControls()
		end
	end
	return controls
end

local leaveButton = Ui.button(gui, "Leave table  (Q)", "primary", function() end, {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -148, 0, 68), -- top right, beside the pacts button
	Size = UDim2.fromOffset(180, 40),
	Visible = false,
})

-- The miniature: a small live copy of the board on the conference table (client/Miniature),
-- drawn from the map's geometry and updated from every state broadcast.
local Map = require(ReplicatedStorage.Shared:WaitForChild("Core"):WaitForChild("Map"))
local Miniature = require(script.Parent:WaitForChild("Miniature"))
local mapTable = root:WaitForChild("MapTable")
local gameRemotes = ReplicatedStorage:WaitForChild("Remotes")
local stateChanged = gameRemotes:WaitForChild("StateChanged") :: RemoteEvent
local getState = gameRemotes:WaitForChild("GetState") :: RemoteFunction
local mini: any = nil
local lastState: any = nil

local function showState(s: any)
	lastState = s
	if mini and s then
		mini:setOwners(s.owners)
		mini:setUnits(s.units)
	end
end

task.spawn(function()
	local name = workspace:GetAttribute("Map")
	while typeof(name) ~= "string" do
		workspace:GetAttributeChangedSignal("Map"):Wait()
		name = workspace:GetAttribute("Map")
	end
	local entry = Registry.get(name :: string)
	local built = Map.build(entry.def)
	local colors: { [string]: Color3 } = {}
	for _, f in entry.def.factions do
		colors[f.id] = Color3.fromRGB(f.color.r, f.color.g, f.color.b)
	end
	local ok, err = pcall(function()
		mini = Miniature.new(built, entry.geometry, colors,
			Vector3.new(Layout.ORIGIN.x, Layout.TABLE_TOP_Y + 0.05, Layout.ORIGIN.z), Layout.MINIATURE_SCALE, mapTable)
	end)
	if not ok then
		warn("[Pactfall war room] miniature failed:", err)
		return
	end
	print("[Pactfall war room] miniature on the table:", #mini.root:GetDescendants(), "parts")
	showState(lastState or getState:InvokeServer())
end)
stateChanged.OnClientEvent:Connect(showState)

-- Zooming in and out. While the camera is ours (CameraHeld), BoardController leaves it alone;
-- once BoardOpen is set it frames the whole board, which matches the miniature we zoomed onto.
local zooming = false
local function miniatureView(): CFrame
	local c = Vector3.new(Layout.ORIGIN.x, Layout.TABLE_TOP_Y, Layout.ORIGIN.z)
	local h = 300 * Layout.MINIATURE_SCALE * 0.75
	return CFrame.lookAt(c + Vector3.new(0, h, h * 0.45), c)
end

local function tweenCamera(to: CFrame, seconds: number)
	local t = TweenService:Create(camera, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), { CFrame = to })
	t:Play()
	t.Completed:Wait()
end

local function setBoard(open: boolean)
	if zooming or (player:GetAttribute("BoardOpen") == true) == open then
		return
	end
	zooming = true
	local c = getControls()
	-- prompts would float over the board view
	pcall(function()
		ProximityPromptService.Enabled = not open
	end)
	player:SetAttribute("CameraHeld", true)
	camera.CameraType = Enum.CameraType.Scriptable
	if open then
		if c then
			c:Disable()
		end
		tweenCamera(miniatureView(), 0.7)
		player:SetAttribute("BoardOpen", true)
		player:SetAttribute("CameraHeld", false)
		leaveButton.Visible = true
	else
		leaveButton.Visible = false
		player:SetAttribute("BoardOpen", false)
		camera.CFrame = miniatureView()
		local character = player.Character
		local rp = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if rp then
			local behind = rp.CFrame * CFrame.new(0, 5, 13)
			tweenCamera(CFrame.lookAt(behind.Position, rp.Position + Vector3.new(0, 2, 0)), 0.6)
		end
		camera.CameraType = Enum.CameraType.Custom
		player:SetAttribute("CameraHeld", false)
		if c then
			c:Enable()
		end
	end
	zooming = false
end
leaveButton.Activated:Connect(function()
	setBoard(false)
end)

ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt, who: Player)
	if who == player and prompt:GetAttribute("MapTable") == true then
		task.spawn(setBoard, true)
	end
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if not processed and input.KeyCode == Enum.KeyCode.Q and player:GetAttribute("BoardOpen") == true then
		task.spawn(setBoard, false)
	end
end)

-- If the server moves us away from the table (a kick, a respawn), close the board.
player:GetAttributeChangedSignal("AtTable"):Connect(function()
	if player:GetAttribute("AtTable") ~= true and player:GetAttribute("BoardOpen") == true then
		task.spawn(setBoard, false)
	end
end)
player.CharacterAdded:Connect(function()
	controls = nil
	if player:GetAttribute("BoardOpen") == true then
		task.spawn(setBoard, false)
	end
end)

-- Clocks and the bell ----------------------------------------------------------------------------------
local clocks: { TextLabel } = {}
for _, d in root:GetDescendants() do
	if d:IsA("TextLabel") and d:GetAttribute("Clock") == true then
		table.insert(clocks, d)
	end
end
local lastLeft = math.huge
task.spawn(function()
	while true do
		local phase = workspace:GetAttribute("Phase")
		local deadline = workspace:GetAttribute("Deadline")
		local left = if typeof(deadline) == "number" then math.max(0, deadline - workspace:GetServerTimeNow()) else 0
		local text = "--:--"
		if phase == "orders" or phase == "retreats" or phase == "lobby" then
			local s = math.floor(left)
			text = string.format("%d:%02d", s // 60, s % 60)
			if phase == "retreats" then
				text = "R " .. text
			end
		elseif phase == "over" then
			text = "END"
		end
		local urgent = phase == "orders" and left <= 20 and left > 0
		for _, c in clocks do
			c.Text = text
			c.TextColor3 = if urgent and (math.floor(left * 2) % 2 == 0) then Color3.fromRGB(255, 60, 40) else Color3.fromRGB(255, 120, 90)
		end
		-- bell in every room with 20 seconds left
		if phase == "orders" and lastLeft > 20 and left <= 20 and left > 0 then
			bell:Play()
			toast("20 seconds left in the round.", "brass", 4)
		end
		lastLeft = if phase == "orders" then left else math.huge
		task.wait(0.25)
	end
end)

-- Chat goes to the channel for the space you stand in ---------------------------------------------------
local channels = TextChatService:WaitForChild("PactfallChannels")
local function retarget()
	for _, c in channels:GetChildren() do
		if c:IsA("TextChannel") then
			for _, s in c:GetChildren() do
				if s:IsA("TextSource") and s.UserId == player.UserId then
					TextChatService.ChatInputBarConfiguration.TargetTextChannel = c
					return
				end
			end
		end
	end
end
channels.DescendantAdded:Connect(function()
	task.defer(retarget)
end)
channels.DescendantRemoving:Connect(function()
	task.defer(retarget)
end)
retarget()

-- The room card -----------------------------------------------------------------------------------------
local function splitIds(s: any): { number }
	local out = {}
	if typeof(s) == "string" then
		for part in string.gmatch(s, "[^,]+") do
			local n = tonumber(part)
			if n then
				table.insert(out, n)
			end
		end
	end
	return out
end

local function renderRoom()
	for _, c in roomCard:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	roomCard.Visible = player:GetAttribute("BoardOpen") ~= true
	local roomId = player:GetAttribute("Room")
	local model = if typeof(roomId) == "string" then roomModels:FindFirstChild(roomId) else nil
	if model == nil then
		Ui.heading(roomCard, "The hall", 1)
		Ui.text(roomCard, "Everyone in the hall can hear and read you. Step into a meeting room to talk in private.",
			{ TextSize = 14, TextColor3 = Ui.colors.muted, LayoutOrder = 2 })
		if player:GetAttribute("AtTable") == true and player:GetAttribute("BoardOpen") ~= true then
			Ui.text(roomCard, "<b>At the conference table.</b> Press the prompt to use the map and give orders.", { TextSize = 14, LayoutOrder = 3 })
		end
		return
	end
	local m = model :: Instance
	local open = m:GetAttribute("DoorOpen") ~= false
	local mod = m:GetAttribute("Moderator")
	local iAmMod = mod == player.UserId
	Ui.heading(roomCard, string.format("%s  ·  sealed", tostring(m:GetAttribute("RoomName") or roomId)), 1)
	Ui.text(roomCard, "Only people in this room can hear you or read what you type here.",
		{ TextSize = 14, TextColor3 = Ui.colors.muted, LayoutOrder = 2 })
	Ui.text(roomCard, if open then "Door <b>open</b>. Pull the lever by the door to shut it."
		else "Door <b>shut</b>. Nobody can walk in.", { TextSize = 14, LayoutOrder = 3 })
	Ui.text(roomCard, "Want someone here? Click their map on the wall to invite them.",
		{ TextSize = 14, TextColor3 = Ui.colors.muted, LayoutOrder = 4 })

	local order = 10
	for _, uid in splitIds(m:GetAttribute("Occupants")) do
		order += 1
		local row = Instance.new("Frame")
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 0, 30)
		row.LayoutOrder = order
		row.Parent = roomCard
		local name, f = nameOf(uid)
		Ui.chip(row, name .. (if uid == mod then "  <font color=\"#e2b85c\">moderator</font>" else ""), colorOf(f))
		if iAmMod and uid ~= player.UserId then
			Ui.button(row, "Show out", "bad", function()
				RoomAction:FireServer("kick", uid)
			end, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(60, 28), TextSize = 13 })
		end
	end
	local knockers = splitIds(m:GetAttribute("Knockers"))
	if #knockers > 0 then
		order += 1
		Ui.heading(roomCard, "At the door", order)
		for _, uid in knockers do
			order += 1
			local row = Instance.new("Frame")
			row.BackgroundTransparency = 1
			row.Size = UDim2.new(1, 0, 0, 30)
			row.LayoutOrder = order
			row.Parent = roomCard
			local name, f = nameOf(uid)
			Ui.chip(row, name, colorOf(f))
			if iAmMod then
				Ui.button(row, "Let in", "good", function()
					RoomAction:FireServer("admit", uid)
				end, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(70, 28), TextSize = 13 })
			end
		end
	end
	if iAmMod then
		order += 1
		Ui.text(roomCard, "You're the moderator: click a power's map on the wall (or Show out here) to send someone out. Shut the door to keep them out.",
			{ TextSize = 13, TextColor3 = Ui.colors.muted, LayoutOrder = order })
	end
end

local watched: RBXScriptConnection? = nil
local function watchRoom()
	if watched then
		watched:Disconnect()
		watched = nil
	end
	local roomId = player:GetAttribute("Room")
	local model = if typeof(roomId) == "string" then roomModels:FindFirstChild(roomId) else nil
	if model then
		watched = model.AttributeChanged:Connect(function()
			renderRoom()
		end)
	end
	renderRoom()
end
player:GetAttributeChangedSignal("Room"):Connect(watchRoom)
player:GetAttributeChangedSignal("AtTable"):Connect(renderRoom)
player:GetAttributeChangedSignal("BoardOpen"):Connect(renderRoom)
watchRoom()
