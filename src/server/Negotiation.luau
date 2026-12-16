--!strict
-- Negotiation channels on TextChatService (Roblox filters every message for us).
--   Council            : everyone seated (public table talk)
--   Parley_<A>_<B>     : private channel for each pair of factions
-- Clients pick which channel to type into (see client/NegotiationController).
-- Requires TextChatService as the chat version (the default for new places).

local TextChatService = game:GetService("TextChatService")

local Negotiation = {}

local folder = Instance.new("Folder")
folder.Name = "PactfallChannels"
folder.Parent = TextChatService

local function channel(name: string): TextChannel
	local existing = folder:FindFirstChild(name)
	if existing then
		return existing :: TextChannel
	end
	local c = Instance.new("TextChannel")
	c.Name = name
	c.Parent = folder
	return c
end

local function pairName(a: string, b: string): string
	if a > b then
		a, b = b, a
	end
	return "Parley_" .. a .. "_" .. b
end

local function addUser(c: TextChannel, userId: number)
	-- In the war room (Workspace attribute WarRoom) talk is by place instead: the hall and
	-- each meeting room have their own channel, run by WarRoom.server, so Council and
	-- parley channels stay empty.
	if workspace:GetAttribute("WarRoom") == true then
		return
	end

	for _, src in c:GetChildren() do
		if src:IsA("TextSource") and src.UserId == userId then
			return
		end
	end
	local ok, err = pcall(function()
		c:AddUserAsync(userId)
	end)
	if not ok then
		warn("Pactfall: could not add", userId, "to", c.Name, err)
	end
end

-- Called whenever a player takes a seat: join Council and every parley with seated rivals.
function Negotiation.onSeated(player: Player, faction: string, seats: { [string]: number })
	addUser(channel("Council"), player.UserId)
	for other, uid in seats do
		if other ~= faction then
			local c = channel(pairName(faction, other))
			addUser(c, player.UserId)
			addUser(c, uid)
		end
	end
end

return Negotiation
