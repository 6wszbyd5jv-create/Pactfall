--!strict
-- Between-games screens on top of the launch server: a Play card (find a talking game or a
-- no-talk game, with a searching state), a profile chip, and a leaderboard window.
-- Every launch remote is optional: in a place without them this script only shows what it can.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Ui = require(script.Parent:WaitForChild("Ui"))
local Sounds = require(script.Parent:WaitForChild("Sounds"))
local C = Ui.colors

local player = Players.LocalPlayer

-- The lobby hall has its own lighting; make sure no board glow from a game is left behind.
if workspace:GetAttribute("ServerRole") == "lobby" then
	local Lighting = game:GetService("Lighting")
	for _, name in { "PactfallBloom", "PactfallGrade" } do
		local effect = Lighting:FindFirstChild(name)
		if effect then
			effect:Destroy()
		end
	end
end
local remotes = ReplicatedStorage:WaitForChild("Remotes")
local StateChanged = remotes:WaitForChild("StateChanged") :: RemoteEvent
local GetState = remotes:WaitForChild("GetState") :: RemoteFunction
local JoinQueue = remotes:WaitForChild("JoinQueue", 5) :: RemoteFunction?
local LeaveQueue = remotes:WaitForChild("LeaveQueue", 1) :: RemoteFunction?
local GetLeaderboard = remotes:WaitForChild("GetLeaderboard", 1) :: RemoteFunction?
local GetProfile = remotes:WaitForChild("GetProfile", 1) :: RemoteFunction?
local ReturnToLobby = remotes:FindFirstChild("ReturnToLobby") :: RemoteEvent?

if JoinQueue == nil and GetLeaderboard == nil then
	return -- no launch server in this place
end

local gui = Instance.new("ScreenGui")
gui.Name = "PactfallLaunch"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 5
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = player:WaitForChild("PlayerGui")

local state: any = GetState:InvokeServer()
local searching = state.inQueue == true
local searchEta: number? = nil

-- Top-left: profile chip and leaderboard button -------------------------------------------
local corner = Instance.new("Frame")
corner.BackgroundTransparency = 1
corner.Position = UDim2.fromOffset(16, 66) -- clear of Roblox's top bar (58 px)
corner.Size = UDim2.fromOffset(0, 44)
corner.AutomaticSize = Enum.AutomaticSize.X
Ui.list(corner, 8, true)
corner.Parent = gui

local boardButton = Ui.button(corner, "🏆 Leaderboard", "primary", function() end, {
	Size = UDim2.fromOffset(150, 44),
	TextSize = 16,
	LayoutOrder = 1,
	Visible = GetLeaderboard ~= nil,
})
local profileChip = Ui.chip(corner, "", C.brass, { LayoutOrder = 2, Size = UDim2.new(0, 0, 0, 36), Visible = false })

local function refreshProfile()
	if GetProfile == nil then
		return
	end
	local ok, prof = pcall(function()
		return (GetProfile :: RemoteFunction):InvokeServer()
	end)
	if ok and type(prof) == "table" then
		local rating = prof.rating and (if state.press == false then prof.rating.gunboat else prof.rating.press)
		local label = profileChip:FindFirstChild("Label") :: TextLabel?
		if label then
			label.Text = string.format("⭐ <b>%d</b>   🏅 %d win%s", math.floor(rating or 1000), prof.wins or 0, if prof.wins == 1 then "" else "s")
		end
		profileChip.Visible = true
	end
end
task.spawn(refreshProfile)

-- Leaderboard window -------------------------------------------------------------------------
local BOARDS = {
	{ id = "Wins", label = "Wins" },
	{ id = "WeeklyWins", label = "This week" },
	{ id = "Rating_press", label = "Rating" },
	{ id = "Rating_gunboat", label = "No-talk" },
}
local window = Ui.card(gui, {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(440, 0),
	BackgroundColor3 = C.bg,
	Visible = false,
	ZIndex = 30,
})
Ui.padding(window, 18, 16)
Ui.list(window, 10)
local titleRow = Instance.new("Frame")
titleRow.BackgroundTransparency = 1
titleRow.Size = UDim2.new(1, 0, 0, 36)
titleRow.LayoutOrder = 1
titleRow.Parent = window
Ui.text(titleRow, "🏆 Leaderboard", { Font = Ui.fonts.button, TextSize = 26, TextColor3 = C.brass, Size = UDim2.new(1, -50, 1, 0), AutomaticSize = Enum.AutomaticSize.None })
Ui.button(titleRow, "✕", "ghost", function()
	window.Visible = false
end, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(40, 36) })
local tabs = Instance.new("Frame")
tabs.BackgroundTransparency = 1
tabs.Size = UDim2.new(1, 0, 0, 36)
tabs.LayoutOrder = 2
Ui.list(tabs, 6, true)
tabs.Parent = window
local rowsFrame = Instance.new("Frame")
rowsFrame.BackgroundTransparency = 1
rowsFrame.Size = UDim2.new(1, 0, 0, 0)
rowsFrame.AutomaticSize = Enum.AutomaticSize.Y
rowsFrame.LayoutOrder = 3
Ui.list(rowsFrame, 4)
rowsFrame.Parent = window

local current = "Wins"
local showBoard: (id: string) -> ()
local function renderTabs()
	for _, ch in tabs:GetChildren() do
		if ch:IsA("GuiObject") then
			ch:Destroy()
		end
	end
	for i, b in BOARDS do
		Ui.button(tabs, b.label, if b.id == current then "primary" else "ghost", function()
			showBoard(b.id)
		end, { Size = UDim2.new(0.25, -5, 1, 0), TextSize = 14, LayoutOrder = i })
	end
end

local MEDALS = { "🥇", "🥈", "🥉" }
showBoard = function(id: string)
	current = id
	renderTabs()
	for _, ch in rowsFrame:GetChildren() do
		if ch:IsA("GuiObject") then
			ch:Destroy()
		end
	end
	local loading = Ui.text(rowsFrame, "Loading...", { TextColor3 = C.muted, TextXAlignment = Enum.TextXAlignment.Center })
	task.spawn(function()
		local ok, rows = pcall(function()
			return (GetLeaderboard :: RemoteFunction):InvokeServer(id, 10)
		end)
		if current ~= id then
			return
		end
		loading:Destroy()
		if not ok or type(rows) ~= "table" or #rows == 0 then
			Ui.text(rowsFrame, "No scores yet. Leaderboards fill up on live servers.", { TextColor3 = C.muted, TextXAlignment = Enum.TextXAlignment.Center })
			return
		end
		for i, r in rows do
			local row = Instance.new("Frame")
			row.Size = UDim2.new(1, 0, 0, 40)
			row.BackgroundColor3 = if r.userId == player.UserId then C.cardHi else C.card
			row.LayoutOrder = i
			Ui.corner(row, 10)
			Ui.padding(row, 10, 0)
			Ui.list(row, 10, true)
			row.Parent = rowsFrame
			Ui.text(row, MEDALS[r.rank] or ("#" .. tostring(r.rank)), { Font = Ui.fonts.button, TextSize = 18, Size = UDim2.fromOffset(40, 30), AutomaticSize = Enum.AutomaticSize.None, TextXAlignment = Enum.TextXAlignment.Center, LayoutOrder = 1 })
			local pic = Instance.new("ImageLabel")
			pic.Size = UDim2.fromOffset(30, 30)
			pic.BackgroundColor3 = C.neutral
			pic.LayoutOrder = 2
			Ui.corner(pic, 15)
			pic.Parent = row
			task.spawn(function()
				local okPic, img = pcall(function()
					return Players:GetUserThumbnailAsync(r.userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size48x48)
				end)
				if okPic then
					pic.Image = img
				end
			end)
			Ui.text(row, tostring(r.name), { Font = Ui.fonts.button, TextSize = 16, Size = UDim2.new(1, -170, 0, 30), AutomaticSize = Enum.AutomaticSize.None, TextTruncate = Enum.TextTruncate.AtEnd, LayoutOrder = 3 })
			Ui.text(row, tostring(math.floor(tonumber(r.score) or 0)), { Font = Ui.fonts.button, TextSize = 18, TextColor3 = C.brass, Size = UDim2.fromOffset(60, 30), AutomaticSize = Enum.AutomaticSize.None, TextXAlignment = Enum.TextXAlignment.Right, LayoutOrder = 4 })
		end
	end)
end

boardButton.Activated:Connect(function()
	window.Visible = not window.Visible
	if window.Visible then
		showBoard(current)
		local sc = window:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
		sc.Parent = window
		sc.Scale = 0.85
		TweenService:Create(sc, TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	end
end)

-- Play card: shown between games -------------------------------------------------------------
local play = Ui.card(gui, {
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -90),
	Size = UDim2.fromOffset(380, 0),
	BackgroundColor3 = C.bg,
	Visible = false,
})
Ui.padding(play, 16, 14)
Ui.list(play, 8).HorizontalAlignment = Enum.HorizontalAlignment.Center
local playTitle = Ui.text(play, "", { Font = Ui.fonts.button, TextSize = 22, TextColor3 = C.brass, TextXAlignment = Enum.TextXAlignment.Center, LayoutOrder = 1 })
local playStatus = Ui.text(play, "", { TextSize = 14, TextColor3 = C.muted, TextXAlignment = Enum.TextXAlignment.Center, LayoutOrder = 2 })
local buttons = Instance.new("Frame")
buttons.BackgroundTransparency = 1
buttons.Size = UDim2.new(1, 0, 0, 48)
buttons.LayoutOrder = 3
Ui.list(buttons, 8, true).HorizontalAlignment = Enum.HorizontalAlignment.Center
buttons.Parent = play

local render: () -> ()

local function join(queue: string)
	if JoinQueue == nil then
		return
	end
	playStatus.Text = "Searching..."
	local ok, res = pcall(function()
		return (JoinQueue :: RemoteFunction):InvokeServer(queue)
	end)
	if ok and type(res) == "table" and res.ok then
		searching, searchEta = true, res.eta
		Sounds.play("ready")
	else
		searching = false
		local why = if ok and type(res) == "table" and res.error then tostring(res.error) else "Matchmaking works on live servers."
		playStatus.Text = why
		return
	end
	render()
end

local playButtons: { TextButton } = {}
render = function()
	for _, b in playButtons do
		b:Destroy()
	end
	playButtons = {}
	local between = state.phase == "lobby" or state.phase == "over"
	-- not over the final replay or the war's timelapse (BoardController sets Watching)
	play.Visible = between and JoinQueue ~= nil and player:GetAttribute("Watching") ~= true
	if not play.Visible then
		return
	end
	local inLobby = state.role == "lobby"
	if state.matchFound then
		playTitle.Text = "✅ Game found!"
		playStatus.Text = "Heading to your table..."
	elseif searching then
		playTitle.Text = "🔎 Finding players..."
		playStatus.Text = if state.booth then "You're searching with everyone in your booth. Bots fill empty seats."
			elseif searchEta then string.format("About %ds. Bots fill empty seats.", math.ceil(searchEta))
			else "Bots fill any empty seats."
		table.insert(playButtons, Ui.button(buttons, if state.booth then "Leave booth" else "Cancel", "neutral", function()
			if LeaveQueue then
				pcall(function()
					(LeaveQueue :: RemoteFunction):InvokeServer()
				end)
			end
			searching = false
			render()
		end, { Size = UDim2.new(0.6, 0, 1, 0) }))
	else
		local left = (state.deadline or 0) - workspace:GetServerTimeNow()
		if inLobby then
			playTitle.Text = "Pick a game"
			playStatus.Text = "Walk into a booth with friends, or play now:"
		else
			playTitle.Text = if state.phase == "over" then "Play again?" else "Next game"
			playStatus.Text = if left > 0 then string.format("Here in %ds, or find a new table:", math.ceil(left)) else "Find a new table:"
		end
		local canChat = player:GetAttribute("CanChat") ~= false
		local lobbyButton = not inLobby and state.phase == "over" and ReturnToLobby ~= nil
		local width = if lobbyButton then 0.34 else 0.5
		if canChat then
			table.insert(playButtons, Ui.button(buttons, if inLobby then "💬 Talk" else "💬 Talking game", "primary", function()
				join("press")
			end, { Size = UDim2.new(width, -4, 1, 0), TextSize = 16 }))
		end
		table.insert(playButtons, Ui.button(buttons, if inLobby then "🤐 Silent" else "🤐 No-talk game", "calm", function()
			join("gunboat")
		end, { Size = UDim2.new(if canChat then width else 0.6, -4, 1, 0), TextSize = 16 }))
		if lobbyButton then
			table.insert(playButtons, Ui.button(buttons, "🏠 Lobby", "neutral", function()
				(ReturnToLobby :: RemoteEvent):FireServer()
				playStatus.Text = "Heading to the lobby..."
			end, { Size = UDim2.new(0.3, -4, 1, 0), TextSize = 16 }))
		end
	end
end

player:GetAttributeChangedSignal("Watching"):Connect(function()
	render()
end)

StateChanged.OnClientEvent:Connect(function(s: any)
	local was = state.phase
	state = s
	if s.inQueue ~= nil then
		searching = s.inQueue
	end
	if was ~= s.phase and s.phase == "over" then
		task.delay(2, refreshProfile) -- ratings update after a game
	end
	render()
end)
render()

task.spawn(function()
	while true do
		task.wait(1)
		if play.Visible and not searching then
			render()
		end
	end
end)
