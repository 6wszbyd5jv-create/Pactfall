--!strict
-- Gives every seated player's avatar their power's hat, in their power's colour, so you can tell
-- at a glance who is who in the war room. Spectators keep their own look. The avatar's own hats
-- come off while the power hat is on, so the two don't clip.
-- Reads the Faction and FactionColor attributes that GameService sets when it seats a player.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Characters = require(Shared:WaitForChild("Characters"))
local Figures = require(Shared:WaitForChild("Figures"))

local HAT_NAME = "PactfallHat"

local function dress(player: Player)
	local character = player.Character
	if character == nil then
		return
	end
	local old = character:FindFirstChild(HAT_NAME)
	if old then
		old:Destroy()
	end
	local faction = player:GetAttribute("Faction")
	local color = player:GetAttribute("FactionColor")
	if type(faction) ~= "string" or faction == "spectator" or typeof(color) ~= "Color3" then
		return
	end
	local head = character:WaitForChild("Head", 10)
	if head == nil or not head:IsA("BasePart") then
		return
	end
	for _, item in character:GetChildren() do
		if item:IsA("Accessory") and item.AccessoryType == Enum.AccessoryType.Hat then
			item:Destroy()
		end
	end
	local ch = Characters.get(faction)
	local hat = Instance.new("Model")
	hat.Name = HAT_NAME
	local w = math.min(head.Size.X, head.Size.Y) * 1.05
	local top = head.CFrame * CFrame.new(0, head.Size.Y * 0.42, 0)
	Figures.hat(hat, ch.hat, color, Color3.fromRGB(ch.trim.r, ch.trim.g, ch.trim.b), w, top)
	for _, q in hat:GetDescendants() do
		if q:IsA("BasePart") then
			q.Anchored = false
			q.CanCollide = false
			q.Massless = true
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = head
			weld.Part1 = q
			weld.Parent = q
		end
	end
	hat.Parent = character
end

local function watch(player: Player)
	player.CharacterAdded:Connect(function(character: Model)
		-- wait for the avatar's appearance to load, or its accessories arrive after the hat
		if not player:HasAppearanceLoaded() then
			player.CharacterAppearanceLoaded:Wait()
		end
		if player.Character == character then
			dress(player)
		end
	end)
	player:GetAttributeChangedSignal("Faction"):Connect(function()
		dress(player)
	end)
	if player.Character then
		task.spawn(dress, player)
	end
end

Players.PlayerAdded:Connect(watch)
for _, p in Players:GetPlayers() do
	watch(p)
end
