-- A small Roblox mock for running the real server scripts headless (see bundle.py).
-- Virtual clock: task.wait yields until the scheduler advances time.

-- Scheduler ----------------------------------------------------------------------------------
local Sim = {}
Sim.now = 0
Sim.errors = {}
Sim.logs = {}
Sim.quiet = true
local pendingThreads = {}

local function resume(co, ...)
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		local msg = tostring(err) .. "\n" .. debug.traceback(co)
		table.insert(Sim.errors, msg)
		print("SCRIPT ERROR: " .. msg)
	end
end

local function schedule(t, co, ...)
	table.insert(pendingThreads, { t = t, co = co, args = table.pack(...) })
end

local task = {}
function task.spawn(f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	resume(co, ...)
	return co
end
function task.defer(f, ...)
	local co = coroutine.create(f)
	schedule(Sim.now, co, ...)
	return co
end
function task.delay(s, f, ...)
	local co = coroutine.create(f)
	schedule(Sim.now + (s or 0), co, ...)
	return co
end
function task.wait(s)
	local co = coroutine.running()
	assert(co, "task.wait outside a coroutine")
	schedule(Sim.now + math.max(s or 0.03, 0.01), co)
	coroutine.yield()
	return s
end

function Sim.advance(seconds)
	local target = Sim.now + seconds
	while true do
		table.sort(pendingThreads, function(a, b)
			return a.t < b.t
		end)
		local nxt = pendingThreads[1]
		if nxt == nil or nxt.t > target then
			break
		end
		table.remove(pendingThreads, 1)
		Sim.now = math.max(Sim.now, nxt.t)
		resume(nxt.co, table.unpack(nxt.args, 1, nxt.args.n))
	end
	Sim.now = target
end

-- Signals and instances ------------------------------------------------------------------------
local function signal()
	local s = { handlers = {} }
	function s:Connect(fn)
		table.insert(self.handlers, fn)
		return { Disconnect = function() end }
	end
	function s:Fire(...)
		for _, h in self.handlers do
			task.spawn(h, ...)
		end
	end
	function s:Wait()
		local co = coroutine.running()
		table.insert(self.handlers, function(...)
			resume(co, ...)
		end)
		return coroutine.yield()
	end
	return s
end

local InstanceMeta = {}
local function newInstance(className, name)
	local raw = { ClassName = className, Name = name or className, _children = {}, _attrs = {}, _parent = nil }
	return setmetatable(raw, InstanceMeta)
end
local EVENTS = { ChildAdded = true, AttributeChanged = true, Triggered = true, MouseClick = true, Changed = true, CharacterAdded = true, Died = true }
InstanceMeta.__index = function(self, k)
	if k == "Parent" then
		return rawget(self, "_parent")
	end
	if EVENTS[k] then
		local sig = signal()
		rawset(self, k, sig)
		return sig
	end
	if k == "Position" then
		local cf = rawget(self, "CFrame")
		return cf and cf.Position
	end
	local m = InstanceMeta[k]
	if m then
		return m
	end
	-- child by name, like inst.Child
	for _, c in rawget(self, "_children") do
		if c.Name == k then
			return c
		end
	end
	return nil
end
InstanceMeta.__newindex = function(self, k, v)
	if k == "Parent" then
		local old = rawget(self, "_parent")
		if old then
			local list = rawget(old, "_children")
			local i = table.find(list, self)
			if i then
				table.remove(list, i)
			end
		end
		rawset(self, "_parent", v)
		if v then
			table.insert(rawget(v, "_children"), self)
		end
	else
		rawset(self, k, v)
	end
end
function InstanceMeta.GetPropertyChangedSignal(self, _prop)
	return signal()
end
function InstanceMeta.GetChildren(self)
	return table.clone(rawget(self, "_children"))
end
function InstanceMeta.FindFirstChild(self, name)
	for _, c in rawget(self, "_children") do
		if c.Name == name then
			return c
		end
	end
	return nil
end
function InstanceMeta.WaitForChild(self, name)
	local c = InstanceMeta.FindFirstChild(self, name)
	assert(c, "WaitForChild: no " .. name .. " in " .. self.Name)
	return c
end
local BASE_PARTS = { Part = true, WedgePart = true, MeshPart = true, TrussPart = true, SpawnLocation = true }
function InstanceMeta.IsA(self, class)
	if class == "BasePart" then
		return BASE_PARTS[self.ClassName] == true
	elseif class == "GuiObject" then
		return self.ClassName == "Frame" or self.ClassName == "TextLabel" or self.ClassName == "TextButton"
	end
	return self.ClassName == class
end
function InstanceMeta.FindFirstChildOfClass(self, class)
	for _, c in rawget(self, "_children") do
		if c.ClassName == class then
			return c
		end
	end
	return nil
end
function InstanceMeta.GetDescendants(self)
	local out = {}
	local function walk(i)
		for _, c in rawget(i, "_children") do
			table.insert(out, c)
			walk(c)
		end
	end
	walk(self)
	return out
end
function InstanceMeta.ClearAllChildren(self)
	for _, c in table.clone(rawget(self, "_children")) do
		c.Parent = nil
	end
end
-- AudioDeviceInput
function InstanceMeta.SetUserIdAccessList(self, list)
	rawset(self, "_access", table.clone(list))
end
-- Model (a character): move it by its root part
function InstanceMeta.PivotTo(self, cf)
	local rp = InstanceMeta.FindFirstChild(self, "HumanoidRootPart")
	if rp then
		rp.CFrame = cf
	end
end
function InstanceMeta.SetAttribute(self, k, v)
	local attrs = rawget(self, "_attrs")
	if attrs[k] == v then
		return
	end
	attrs[k] = v
	local sigs = rawget(self, "_attrSignals")
	if sigs and sigs[k] then
		sigs[k]:Fire()
	end
end
function InstanceMeta.GetAttribute(self, k)
	return rawget(self, "_attrs")[k]
end
function InstanceMeta.GetAttributeChangedSignal(self, k)
	local sigs = rawget(self, "_attrSignals")
	if sigs == nil then
		sigs = {}
		rawset(self, "_attrSignals", sigs)
	end
	sigs[k] = sigs[k] or signal()
	return sigs[k]
end
function InstanceMeta.Destroy(self)
	self.Parent = nil
end
-- RemoteEvent
function InstanceMeta.FireAllClients(self, ...)
	rawset(self, "_lastFired", table.pack(...))
	rawset(self, "_fireCount", (rawget(self, "_fireCount") or 0) + 1)
end
function InstanceMeta.FireClient(self, player, ...)
	rawset(self, "_lastFired", table.pack(...))
	local log = rawget(self, "_clientLog")
	if log == nil then
		log = {}
		rawset(self, "_clientLog", log)
	end
	table.insert(log, { player = player, args = table.pack(...) })
end
-- TextChannel
function InstanceMeta.AddUserAsync(self, userId)
	local src = newInstance("TextSource")
	src.UserId = userId
	src.Parent = self
	return src
end
-- TeleportOptions
function InstanceMeta.SetTeleportData(self, data)
	rawset(self, "_teleportData", data)
end

local Instance = {}
function Instance.new(className)
	local inst = newInstance(className)
	if className == "RemoteEvent" then
		inst.OnServerEvent = signal()
	end
	return inst
end

-- TweenService: tweens finish at once
local TweenService = newInstance("TweenService", "TweenService")
function TweenService.Create(_self, inst, _info, goal)
	local done = signal()
	return {
		Play = function()
			for k, v in goal do
				inst[k] = v
			end
			done:Fire()
		end,
		Completed = done,
	}
end

local ColorMeta = {}
ColorMeta.__index = ColorMeta
function ColorMeta.Lerp(a, b, t)
	return setmetatable({ R = a.R + (b.R - a.R) * t, G = a.G + (b.G - a.G) * t, B = a.B + (b.B - a.B) * t }, ColorMeta)
end
local Color3 = {
	fromRGB = function(r, g, b)
		return setmetatable({ R = r / 255, G = g / 255, B = b / 255 }, ColorMeta)
	end,
	new = function(r, g, b)
		return setmetatable({ R = r or 0, G = g or 0, B = b or 0 }, ColorMeta)
	end,
}
-- Any Enum.Kind.Item reads as the string "Kind.Item".
local Enum = setmetatable({ SortDirection = { Ascending = "Ascending", Descending = "Descending" } }, {
	__index = function(t, kind)
		local items = setmetatable({}, {
			__index = function(_, item)
				return kind .. "." .. item
			end,
		})
		rawset(t, kind, items)
		return items
	end,
})

-- Vector3 and a position-only CFrame (rotation is ignored: the server only places and measures).
local V3 = {}
V3.__index = function(v, k)
	if k == "Magnitude" then
		return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
	elseif k == "Unit" then
		local m = math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
		return Vector3.new(v.X / m, v.Y / m, v.Z / m)
	end
	return V3[k]
end
V3.__add = function(a, b)
	return Vector3.new(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
end
V3.__sub = function(a, b)
	return Vector3.new(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end
V3.__mul = function(a, b)
	if type(a) == "number" then
		a, b = b, a
	end
	return Vector3.new(a.X * b, a.Y * b, a.Z * b)
end
V3.__div = function(a, b)
	return Vector3.new(a.X / b, a.Y / b, a.Z / b)
end
V3.__unm = function(a)
	return Vector3.new(-a.X, -a.Y, -a.Z)
end
function V3.Dot(a, b)
	return a.X * b.X + a.Y * b.Y + a.Z * b.Z
end
function V3.Cross(a, b)
	return Vector3.new(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X)
end
Vector3 = {
	new = function(x, y, z)
		return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, V3)
	end,
}
Vector3.zero = Vector3.new(0, 0, 0)

local CF = {}
CF.__index = CF
local function cf(pos)
	-- positions only: rotations are ignored, so every CFrame faces -Z
	return setmetatable({
		Position = pos,
		X = pos.X,
		Y = pos.Y,
		Z = pos.Z,
		LookVector = Vector3.new(0, 0, -1),
		RightVector = Vector3.new(1, 0, 0),
		UpVector = Vector3.new(0, 1, 0),
	}, CF)
end
CF.__mul = function(a, b)
	if getmetatable(b) == V3 then
		return a.Position + b
	end
	return cf(a.Position + b.Position)
end
CF.__add = function(a, v)
	return cf(a.Position + v)
end
CF.__sub = function(a, v)
	return cf(a.Position - v)
end
function CF.PointToObjectSpace(a, v)
	return v - a.Position
end
function CF.PointToWorldSpace(a, v)
	return a.Position + v
end
CFrame = {
	new = function(x, y, z)
		if type(x) == "table" then
			return cf(x)
		end
		return cf(Vector3.new(x or 0, y or 0, z or 0))
	end,
	lookAt = function(at, _target)
		return cf(at)
	end,
	Angles = function()
		return cf(Vector3.zero)
	end,
	fromMatrix = function(pos)
		return cf(pos)
	end,
}
UDim = { new = function(s, o) return { Scale = s, Offset = o } end }
Vector2 = {
	new = function(x, y)
		return { X = x or 0, Y = y or 0 }
	end,
}
UDim2 = {
	new = function(xs, xo, ys, yo) return { xs, xo, ys, yo } end,
	fromScale = function(x, y) return { x, 0, y, 0 } end,
	fromOffset = function(x, y) return { 0, x, 0, y } end,
}
TweenInfo = { new = function(...) return { ... } end }

-- Services ---------------------------------------------------------------------------------
local workspace = newInstance("Workspace", "Workspace")
function workspace.GetServerTimeNow(_self)
	return Sim.now
end

local Players = newInstance("Players", "Players")
Players.PlayerAdded = signal()
Players.PlayerRemoving = signal()
local playerList = {}
function Players.GetPlayers(_self)
	return table.clone(playerList)
end
function Players.GetPlayerByUserId(_self, uid)
	for _, p in playerList do
		if p.UserId == uid then
			return p
		end
	end
	return nil
end
function Players.GetNameFromUserIdAsync(_self, uid)
	return "Player" .. uid
end

local function fakeMemory()
	local maps = {}
	local svc = newInstance("MemoryStoreService")
	function svc.GetSortedMap(_self, name)
		if maps[name] then
			return maps[name]
		end
		local data = {}
		local m = {}
		function m:SetAsync(k, v, _ttl, sortKey)
			data[k] = { value = v, sortKey = sortKey }
			return true
		end
		function m:GetAsync(k)
			return data[k] and data[k].value
		end
		function m:RemoveAsync(k)
			data[k] = nil
		end
		function m:UpdateAsync(k, fn)
			local new = fn(data[k] and data[k].value)
			if new == nil then
				return nil
			end
			data[k] = { value = new }
			return new
		end
		function m:GetRangeAsync(_dir, count)
			local keys = {}
			for k in data do
				table.insert(keys, k)
			end
			table.sort(keys, function(a, b)
				return (data[a].sortKey or 0) < (data[b].sortKey or 0)
			end)
			local out = {}
			for i = 1, math.min(count, #keys) do
				table.insert(out, { key = keys[i], value = data[keys[i]].value })
			end
			return out
		end
		maps[name] = m
		return m
	end
	return svc
end

local function fakeData()
	local stores = {}
	local svc = newInstance("DataStoreService")
	local function store(name)
		if stores[name] then
			return stores[name]
		end
		local data = {}
		local s = { data = data }
		function s:GetAsync(k)
			return data[k]
		end
		function s:SetAsync(k, v)
			data[k] = v
		end
		function s:UpdateAsync(k, fn)
			data[k] = fn(data[k])
			return data[k]
		end
		function s:IncrementAsync(k, d)
			data[k] = (data[k] or 0) + d
			return data[k]
		end
		function s:GetSortedAsync(asc, n)
			local rows = {}
			for k, v in data do
				table.insert(rows, { key = k, value = v })
			end
			table.sort(rows, function(a, b)
				if asc then
					return a.value < b.value
				end
				return a.value > b.value
			end)
			local page = {}
			for i = 1, math.min(n, #rows) do
				page[i] = rows[i]
			end
			return { GetCurrentPage = function()
				return page
			end }
		end
		stores[name] = s
		return s
	end
	function svc.GetDataStore(_self, name)
		return store(name)
	end
	function svc.GetOrderedDataStore(_self, name)
		return store(name)
	end
	svc._stores = stores
	return svc
end

local TextChatService = newInstance("TextChatService", "TextChatService")
function TextChatService.CanUserChatAsync(_self, uid)
	return Sim.noChat == nil or not Sim.noChat[uid]
end

local teleports = {}
local TeleportService = newInstance("TeleportService", "TeleportService")
local reserved = 0
function TeleportService.ReserveServer(_self, _placeId)
	reserved += 1
	return "access" .. reserved, "ps" .. reserved
end
function TeleportService.TeleportAsync(_self, placeId, players, options)
	table.insert(teleports, { placeId = placeId, players = players, code = options.ReservedServerAccessCode, data = rawget(options, "_teleportData") })
end

local guid = 0
local HttpService = newInstance("HttpService", "HttpService")
function HttpService.GenerateGUID(_self)
	guid += 1
	return "guid-" .. guid
end
function HttpService.JSONEncode(_self, t)
	local parts = {}
	for k, v in t do
		table.insert(parts, tostring(k) .. "=" .. tostring(v))
	end
	table.sort(parts)
	return "{" .. table.concat(parts, ",") .. "}"
end

local RunService = newInstance("RunService", "RunService")
function RunService.IsStudio(_self)
	return Sim.studio == true
end

local ReplicatedStorage = newInstance("ReplicatedStorage", "ReplicatedStorage")
local ServerScriptService = newInstance("ServerScriptService", "ServerScriptService")

local services = {
	Players = Players,
	ReplicatedStorage = ReplicatedStorage,
	ServerScriptService = ServerScriptService,
	ServerStorage = newInstance("ServerStorage", "ServerStorage"),
	RunService = RunService,
	HttpService = HttpService,
	TextChatService = TextChatService,
	DataStoreService = fakeData(),
	MemoryStoreService = fakeMemory(),
	TeleportService = TeleportService,
	TweenService = TweenService,
	-- records funnel steps and custom events so scenarios can check them
	AnalyticsService = (function()
		Sim.analytics = {}
		local a = {}
		function a.LogOnboardingFunnelStepEvent(_self, player, step, name)
			table.insert(Sim.analytics, { kind = "onboarding", userId = player.UserId, step = step, name = name })
		end
		function a.LogFunnelStepEvent(_self, player, funnel, session, step, name)
			table.insert(Sim.analytics, { kind = "funnel", userId = player.UserId, funnel = funnel, session = session, step = step, name = name })
		end
		function a.LogCustomEvent(_self, player, name, value)
			table.insert(Sim.analytics, { kind = "event", userId = player.UserId, name = name, value = value })
		end
		return a
	end)(),
}
local game = newInstance("DataModel", "game")
game.PlaceId = 1234
game.JobId = "job-sim"
game.PrivateServerId = ""
game.PrivateServerOwnerId = 0
function game.GetService(_self, name)
	return assert(services[name], "no service " .. tostring(name))
end

-- Module tree from the bundled files ---------------------------------------------------------
local fileOf = {} -- instance -> bundled file
local function folderPath(root, parts)
	local cur = root
	for _, p in parts do
		local nxt = cur:FindFirstChild(p)
		if nxt == nil then
			nxt = newInstance("Folder", p)
			nxt.Parent = cur
		end
		cur = nxt
	end
	return cur
end
for rel in __files do
	local root, rest
	if string.sub(rel, 1, 11) == "src/shared/" then
		root, rest = folderPath(ReplicatedStorage, { "Shared" }), string.sub(rel, 12)
	else
		root, rest = folderPath(ServerScriptService, { "Server" }), string.sub(rel, 12)
	end
	local parts = string.split(rest, "/")
	local file = table.remove(parts)
	local parent = folderPath(root, parts)
	local name = string.gsub(file, "%.luau$", "")
	local class = "ModuleScript"
	if string.match(name, "%.server$") then
		name = string.gsub(name, "%.server$", "")
		class = "Script"
	end
	local inst = newInstance(class, name)
	inst.Parent = parent
	fileOf[inst] = rel
end

local cache = {}
local function mockPrint(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[i] = tostring((select(i, ...)))
	end
	local line = string.format("[t=%6.1f] ", Sim.now) .. table.concat(parts, " ")
	table.insert(Sim.logs, line)
	if not Sim.quiet then
		print(line)
	end
end
local function mockWarn(...)
	mockPrint("WARN", ...)
end
local function mockRequire(inst)
	if cache[inst] then
		return cache[inst]
	end
	local rel = assert(fileOf[inst], "require of unknown instance " .. tostring(inst and inst.Name))
	local result = __files[rel](inst, game, workspace, task, Instance, Enum, Color3, mockWarn, mockRequire, mockPrint)
	cache[inst] = result
	return result
end

function Sim.runScript(name)
	local server = ServerScriptService:FindFirstChild("Server")
	local inst = assert(server:FindFirstChild(name), "no script " .. name)
	task.spawn(function()
		__files[fileOf[inst]](inst, game, workspace, task, Instance, Enum, Color3, mockWarn, mockRequire, mockPrint)
	end)
end

function Sim.module(path)
	local cur = ReplicatedStorage:WaitForChild("Shared")
	for _, p in string.split(path, "/") do
		cur = cur:WaitForChild(p)
	end
	return mockRequire(cur)
end

local nextUser = 100
function Sim.join(name, joinData)
	nextUser += 1
	local p = newInstance("Player", name)
	p.UserId = nextUser
	function p.GetJoinData(_self)
		return joinData or {}
	end
	-- LoadCharacter: a character at the lobby spawn with a Humanoid (for the lobby script)
	function p.LoadCharacter(self)
		local char = Sim.spawnCharacter(self, 0, 3, 26)
		local hum = newInstance("Humanoid", "Humanoid")
		hum.Parent = char
		self.CharacterAdded:Fire(char)
	end
	table.insert(playerList, p)
	Players.PlayerAdded:Fire(p)
	return p
end
function Sim.rejoin(p)
	table.insert(playerList, p)
	Players.PlayerAdded:Fire(p)
end
function Sim.leave(p)
	Players.PlayerRemoving:Fire(p)
	local i = table.find(playerList, p)
	if i then
		table.remove(playerList, i)
	end
end
function Sim.remote(name)
	return ReplicatedStorage:WaitForChild("Remotes"):WaitForChild(name)
end
function Sim.state()
	local r = Sim.remote("StateChanged")
	local last = rawget(r, "_lastFired")
	return last and last[1]
end
-- Give a player a character standing at (x, y, z).
function Sim.spawnCharacter(p, x, y, z)
	local char = newInstance("Model", p.Name)
	local root = newInstance("Part", "HumanoidRootPart")
	root.CFrame = CFrame.new(x, y, z)
	root.Parent = char
	char.Parent = workspace
	p.Character = char
	return char
end
-- Move a player's character (as if they walked there).
function Sim.walk(p, x, y, z)
	p.Character.HumanoidRootPart.CFrame = CFrame.new(x, y, z)
end
-- Walk a character to (x, z) on the floor.
function Sim.moveTo(p, x, z)
	Sim.walk(p, x, 3, z)
end
-- The last state the server sent one player through StateChanged.
function Sim.clientState(p)
	local msgs = Sim.clientMessages(Sim.remote("StateChanged"), p)
	local last = msgs[#msgs]
	return last and last[1]
end
-- What the server told one player through a RemoteEvent, oldest first.
function Sim.clientMessages(remote, p)
	local out = {}
	for _, e in rawget(remote, "_clientLog") or {} do
		if e.player == p then
			table.insert(out, e.args)
		end
	end
	return out
end
Sim.workspace = workspace
Sim.game = game
Sim.services = services
Sim.teleports = teleports
