--!strict
-- Small UI sounds. These use sounds that ship with every Roblox client (rbxasset://), so they
-- work without uploads; swap the ids below for uploaded sounds to change the feel.

local SoundService = game:GetService("SoundService")

local IDS: { [string]: { id: string, volume: number, speed: number } } = {
	click = { id = "rbxasset://sounds/button.wav", volume = 0.35, speed = 1.1 },
	pick = { id = "rbxasset://sounds/snap.wav", volume = 0.5, speed = 1.2 },
	drop = { id = "rbxasset://sounds/snap.wav", volume = 0.6, speed = 0.85 },
	ready = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.5, speed = 1.0 },
	bell = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.7, speed = 0.6 },
	swoosh = { id = "rbxasset://sounds/swoosh.wav", volume = 0.45, speed = 1.0 },
	pop = { id = "rbxasset://sounds/snap.wav", volume = 0.6, speed = 1.5 },
}

local cache: { [string]: Sound } = {}

local function play(name: string)
	local def = IDS[name]
	if def == nil then
		return
	end
	local s = cache[name]
	if s == nil then
		s = Instance.new("Sound")
		s.Name = "Pactfall_" .. name
		s.SoundId = def.id
		s.Volume = def.volume
		s.PlaybackSpeed = def.speed
		s.Parent = SoundService
		cache[name] = s
	end
	SoundService:PlayLocalSound(s)
end

return { play = play }
