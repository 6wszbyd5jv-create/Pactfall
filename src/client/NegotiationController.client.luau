--!strict
-- Lets the player choose who they are talking to: the whole Council or one rival in private.
-- Uses TextChatService's own chat window; we only switch the target channel.

local Players = game:GetService("Players")
local TextChatService = game:GetService("TextChatService")

-- Lobby servers have no game: the lobby hall and the Play card (LaunchController) run there.
if workspace:GetAttribute("ServerRole") == "lobby" then
	return
end

-- In the war room the chat follows where you stand instead (see WarRoomController).
if workspace:GetAttribute("WarRoom") == true then
	return
end

local player = Players.LocalPlayer
local channels = TextChatService:WaitForChild("PactfallChannels")

local gui = Instance.new("ScreenGui")
gui.Name = "PactfallParley"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local bar = Instance.new("Frame")
bar.Size = UDim2.fromScale(0.35, 0.05)
bar.Position = UDim2.fromScale(0.62, 0.02)
bar.BackgroundTransparency = 1
bar.Parent = gui
local layout = Instance.new("UIListLayout")
layout.FillDirection = Enum.FillDirection.Horizontal
layout.Padding = UDim.new(0, 4)
layout.Parent = bar

local function isMember(c: TextChannel): boolean
	for _, src in c:GetChildren() do
		if src:IsA("TextSource") and src.UserId == player.UserId then
			return true
		end
	end
	return false
end

local function shortName(c: TextChannel): string
	if c.Name == "Council" then
		return "Council"
	end
	local me = player:GetAttribute("Faction")
	local a, b = string.match(c.Name, "^Parley_(%u+)_(%u+)$")
	if a and b then
		return "To " .. (if a == me then b else a)
	end
	return c.Name
end

local function rebuild()
	for _, child in bar:GetChildren() do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end
	for _, c in channels:GetChildren() do
		if c:IsA("TextChannel") and isMember(c) then
			local b = Instance.new("TextButton")
			b.Size = UDim2.new(0, 90, 1, 0)
			b.Text = shortName(c)
			b.Parent = bar
			b.Activated:Connect(function()
				TextChatService.ChatInputBarConfiguration.TargetTextChannel = c
			end)
		end
	end
end

channels.DescendantAdded:Connect(rebuild)
channels.DescendantRemoving:Connect(function()
	task.defer(rebuild)
end)
player:GetAttributeChangedSignal("Faction"):Connect(rebuild)
rebuild()
