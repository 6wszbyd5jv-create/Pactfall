--!strict
-- What this server is for:
--   "lobby"  the hall where people pick Talk or Silent and get matched (live public servers)
--   "match"  a game (servers reserved by matchmaking, private servers friends own, and
--            Studio by default)
-- The Workspace attribute ServerRole ("lobby" or "match") overrides it, so the lobby can be
-- tried in Studio. Every script that cares asks here, so they all agree from the first frame.

local Role = {}

function Role.get(): string
	local forced = workspace:GetAttribute("ServerRole")
	if forced == "lobby" or forced == "match" then
		return forced
	end
	local private = game.PrivateServerId ~= "" -- reserved by matchmaking, or a friend's server
	local studio = game:GetService("RunService"):IsStudio()
	if private or studio then
		return "match"
	end
	return "lobby"
end

function Role.isLobby(): boolean
	return Role.get() == "lobby"
end

return Role
