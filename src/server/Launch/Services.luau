--!strict
-- Builds the live-server services shared by the lobby and the game server: matchmaking
-- (MemoryStore + teleports) and leaderboards (DataStores). In Studio both are nil, since
-- teleports don't work there and test games shouldn't touch real profiles. Analytics is
-- always there; in Studio it sends nothing (Roblox ignores Studio events anyway).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local Matchmaking = require(script.Parent:WaitForChild("Matchmaking"))
local Leaderboards = require(script.Parent:WaitForChild("Leaderboards"))
local Analytics = require(script.Parent:WaitForChild("Analytics"))

local Services = {}

local built: { leaderboards: any, matchmaking: any, analytics: any }? = nil

function Services.get(): { leaderboards: any, matchmaking: any, analytics: any }
	if built then
		return built
	end
	if RunService:IsStudio() then
		built = { leaderboards = nil, matchmaking = nil, analytics = Analytics.new(nil) }
		return built :: any
	end
	local TeleportService = game:GetService("TeleportService")
	local okA, analyticsService = pcall(function()
		return game:GetService("AnalyticsService")
	end)
	built = {
		analytics = Analytics.new(if okA then analyticsService else nil, warn),
		leaderboards = Leaderboards.new({
			data = game:GetService("DataStoreService"),
			now = function(): number
				return os.time()
			end,
			nameOf = function(userId: number): string
				return Players:GetNameFromUserIdAsync(userId)
			end,
			warn = warn,
		}),
		matchmaking = Matchmaking.new({
			memory = game:GetService("MemoryStoreService"),
			reserve = function(): string
				return (TeleportService:ReserveServer(game.PlaceId))
			end,
			teleport = function(userIds: { number }, accessCode: string, data: any)
				local list = {}
				for _, uid in userIds do
					local p = Players:GetPlayerByUserId(uid)
					if p then
						table.insert(list, p)
					end
				end
				if #list == 0 then
					return
				end
				local options: any = Instance.new("TeleportOptions")
				options.ReservedServerAccessCode = accessCode
				options:SetTeleportData(data)
				TeleportService:TeleportAsync(game.PlaceId, list, options)
			end,
			now = function(): number
				return workspace:GetServerTimeNow() -- the same clock on every server
			end,
			jobId = game.JobId,
			newId = function(): string
				return HttpService:GenerateGUID(false)
			end,
			ascending = Enum.SortDirection.Ascending,
			warn = warn,
		}),
	}
	return built :: any
end

-- Sends players to a lobby (a public server of this place).
function Services.toLobby(players: { Player })
	if #players == 0 or RunService:IsStudio() then
		return
	end
	pcall(function()
		game:GetService("TeleportService"):TeleportAsync(game.PlaceId, players)
	end)
end

return Services
