-- War room with bot players: the real WarRoom server script on the Roblox mock, virtual clock.
-- Bots walk in and out of rooms, pull the lever, click the roll-call board and knock, and we
-- check what each of them could hear or read. Run:
--   python3 tests/sim/bundle.py /tmp/pactfall_warroom_sim.luau tests/sim/warroom_scenario.luau
--   luau /tmp/pactfall_warroom_sim.luau [-a verbose]
local args = { ... }
Sim.quiet = not table.find(args, "verbose")

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed += 1
	else
		failed += 1
		print("FAIL  " .. msg)
	end
end

local workspace = Sim.workspace
workspace:SetAttribute("WarRoom", true)
workspace:SetAttribute("ServerRole", "match") -- the mock is a live public server, which is a lobby
workspace:SetAttribute("Map", "Fivefold")
Sim.runScript("WarRoom")
Sim.advance(1)

local ReplicatedStorage = Sim.services.ReplicatedStorage
local TextChatService = Sim.services.TextChatService
local Layout = Sim.module("WarRoom/Layout")
local remotes = ReplicatedStorage:WaitForChild("WarRoomRemotes")
local RoomNotice = remotes:WaitForChild("RoomNotice")
local RoomAction = remotes:WaitForChild("RoomAction")
local channels = TextChatService:WaitForChild("PactfallChannels")
local room
for _, d in workspace:GetDescendants() do
	if d.Name == "R1" and d.Parent and d.Parent.Name == "Rooms" then
		room = d
	end
end
check(room ~= nil, "room R1 was built")
local R1 = Layout.roomById.R1

-- bots -------------------------------------------------------------------------------------
local function bot(name, faction)
	local p = Sim.join(name)
	if faction then
		p:SetAttribute("Faction", faction)
	end
	local mic = Instance.new("AudioDeviceInput")
	mic.Parent = p
	Sim.spawnCharacter(p, Layout.SPAWN.x, Layout.FLOOR_Y + 3, Layout.SPAWN.z)
	return p
end
local A = bot("Ada", "NOR")
local B = bot("Ben", "AUR")
local C = bot("Cal", "VOL")
local S = bot("Sam", nil) -- spectator, no seat
Sim.advance(1)

local function walkInto(p)
	Sim.walk(p, R1.inside.x, Layout.FLOOR_Y + 3, R1.inside.z)
	Sim.advance(0.5)
end
local function walkToHall(p)
	Sim.walk(p, Layout.ORIGIN.x, Layout.FLOOR_Y + 3, Layout.ORIGIN.z + 10)
	Sim.advance(0.5)
end
local function inR1(p)
	return p:GetAttribute("Room") == "R1"
end
local function lastNotice(p)
	local m = Sim.clientMessages(RoomNotice, p)
	local last = m[#m]
	return last and last[1], last and last[2] or ""
end
local function members(channelName)
	local out = {}
	for _, s in channels:FindFirstChild(channelName):GetChildren() do
		out[s.UserId] = true
	end
	return out
end
-- would a message from `from` reach `to` on the channel `from` is in?
local function canRead(from, to)
	local space = from:GetAttribute("Room")
	local c = channels:FindFirstChild(if space then "Room_" .. space else "Hall")
	local src = { UserId = from.UserId }
	return c.ShouldDeliverCallback({ TextSource = src }, { UserId = to.UserId })
end
local function hears(listener, speaker)
	-- in the Audio API, the speaker's mic lets through only the listed user ids
	local mic = speaker:FindFirstChildOfClass("AudioDeviceInput")
	return table.find(rawget(mic, "_access") or {}, listener.UserId) ~= nil
end
local function door()
	return room:FindFirstChild("Door")
end
local function plaqueFor(p)
	for i = 1, 6 do
		local pl = room.RollCall:FindFirstChild("Plaque" .. i)
		if pl:GetAttribute("UserId") == p.UserId then
			return pl
		end
	end
	return nil
end

-- 1. going into a room ----------------------------------------------------------------------
walkInto(A)
check(inR1(A), "Ada is in room R1 after walking in")
check(room:GetAttribute("Moderator") == A.UserId, "first in (Ada) is the moderator")
walkInto(B)
check(inR1(B), "Ben is in room R1")
check(room:GetAttribute("Moderator") == A.UserId, "Ada stays moderator when Ben comes in")
check(plaqueFor(A) ~= nil and plaqueFor(B) ~= nil, "roll call shows both names")

-- 2. closing the door ----------------------------------------------------------------------
room.Lever.LeverPrompt.Triggered:Fire(A)
Sim.advance(0.5)
check(room:GetAttribute("DoorOpen") == false, "Ada's lever pull closes the door")
check(door().CanCollide == true, "closed door is solid")
local kind, text = lastNotice(B)
check(kind == "door" and text:find("closed"), "Ben is told the door closed")
walkInto(C)
check(not inR1(C), "Cal can't walk through the shut door")
kind, text = lastNotice(C)
check(kind == "refused" and text:find("shut"), "Cal is told the door is shut")
room.Lever.LeverPrompt.Triggered:Fire(C)
Sim.advance(0.5)
check(room:GetAttribute("DoorOpen") == false, "the lever does nothing from outside")

-- 3. sealed chat and voice -----------------------------------------------------------------
local r1 = members("Room_R1")
local hall = members("Hall")
check(r1[A.UserId] and r1[B.UserId] and not r1[C.UserId], "room channel holds only Ada and Ben")
check(not hall[A.UserId] and not hall[B.UserId] and hall[C.UserId], "hall channel holds Cal, not the room")
check(canRead(A, B), "Ben can read Ada's room chat")
check(not canRead(A, C), "Cal can't read Ada's room chat")
check(not canRead(A, S), "a spectator can't read Ada's room chat")
check(not canRead(C, A), "Ada can't read Cal's hall chat")
check(hears(B, A) and hears(A, B), "Ada and Ben hear each other")
check(not hears(C, A) and not hears(C, B), "Cal can't hear the room")
check(not hears(A, C), "the room can't hear Cal")
check(hears(S, C), "Cal and the spectator hear each other in the hall")

-- 4. booting from the wall -----------------------------------------------------------------
plaqueFor(A).ClickDetector.MouseClick:Fire(B)
Sim.advance(0.5)
check(inR1(A), "Ben (not moderator) can't remove Ada")
kind, text = lastNotice(B)
check(kind == "refused" and text:find("moderator"), "Ben is told only the moderator can remove")
plaqueFor(B).ClickDetector.MouseClick:Fire(A)
Sim.advance(0.5)
check(not inR1(B), "Ada clicking Ben's plaque removes him")
kind, text = lastNotice(B)
check(kind == "kicked", "Ben is told he was removed")
check(not members("Room_R1")[B.UserId] and members("Hall")[B.UserId], "Ben's chat moved to the hall")
check(not hears(B, A), "Ben can't hear the room after removal")
check(plaqueFor(B) == nil, "Ben's name is off the roll call")
room.Lever.LeverPrompt.Triggered:Fire(A) -- open up again
Sim.advance(0.5)
check(room:GetAttribute("DoorOpen") == true, "Ada opens the door again")
walkInto(B)
check(not inR1(B), "Ben can't walk back in straight away")
kind, text = lastNotice(B)
check(kind == "refused" and text:find("removed"), "Ben is told why")
walkToHall(B)
Sim.advance(31)
walkInto(B)
check(inR1(B), "Ben can come back in after 30 s")

-- 5. knocking and letting in ---------------------------------------------------------------
room.Lever.LeverPrompt.Triggered:Fire(A)
Sim.advance(0.5)
walkToHall(C)
room.KnockButton.KnockPrompt.Triggered:Fire(C)
Sim.advance(0.5)
kind, text = lastNotice(A)
check(kind == "knock" and text:find("knocking"), "Ada hears Cal knock")
RoomAction.OnServerEvent:Fire(A, "admit", C.UserId)
Sim.advance(0.5)
check(inR1(C), "Ada lets Cal in")
check(canRead(C, A) and hears(A, C), "Cal now shares the room's chat and voice")

-- 6. spectators stay out ------------------------------------------------------------------
room.Lever.LeverPrompt.Triggered:Fire(A)
Sim.advance(0.5)
walkInto(S)
check(not inR1(S), "a spectator can't enter a room")

-- 7. moderator handover and reset ---------------------------------------------------------
walkToHall(A)
check(not inR1(A), "Ada left")
check(room:GetAttribute("Moderator") == B.UserId, "moderator passes to Ben, in longest")
walkToHall(B)
walkToHall(C)
check(room:GetAttribute("Moderator") == nil or room:GetAttribute("Moderator") == 0, "empty room has no moderator")
check(room:GetAttribute("DoorOpen") == true, "empty room's door opens again")
walkInto(C)
check(room:GetAttribute("Moderator") == C.UserId, "next one in (Cal) is the new moderator")

-- 8. gunboat: no talking during a game ----------------------------------------------------
walkInto(A)
workspace:SetAttribute("Press", false)
workspace:SetAttribute("Phase", "orders")
Sim.advance(0.5)
check(not canRead(C, A), "gunboat: room chat is off during orders")
check(not hears(A, C), "gunboat: room voice is off during orders")
workspace:SetAttribute("Phase", "over")
Sim.advance(0.5)
check(canRead(C, A) and hears(A, C), "gunboat: talking returns after the game")

-- 9. leaving the game ---------------------------------------------------------------------
Sim.leave(C)
Sim.advance(0.5)
check(room:GetAttribute("Moderator") == A.UserId, "moderator passes on when one leaves the game")

check(#Sim.errors == 0, "no server errors: " .. table.concat(Sim.errors, " | "))
print(string.format("war room: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("war room scenario failed")
end
