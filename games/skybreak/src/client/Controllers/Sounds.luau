--!strict
-- Placeholder audio. These are sounds that ship inside the Roblox client
-- (rbxasset://), so they need no uploads. Swap the ids for real assets: every
-- sound in the game goes through this table.

local SoundService = game:GetService("SoundService")

local Sounds = {}

local IDS: { [string]: { id: string, volume: number, pitch: number } } = {
	shot = { id = "rbxasset://sounds/paintball.wav", volume = 0.45, pitch = 0.75 },
	shotHeavy = { id = "rbxasset://sounds/Rocket shot.wav", volume = 0.35, pitch = 1.6 },
	hit = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.35, pitch = 1.8 },
	headshot = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.5, pitch = 2.4 },
	kill = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.6, pitch = 1.2 },
	explosion = { id = "rbxasset://sounds/collide.wav", volume = 0.8, pitch = 0.8 },
	melee = { id = "rbxasset://sounds/swordslash.wav", volume = 0.5, pitch = 1.1 },
	reload = { id = "rbxasset://sounds/unsheath.wav", volume = 0.35, pitch = 1.4 },
	ping = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.4, pitch = 1 },
	click = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.2, pitch = 2 },
	empty = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.15, pitch = 3 },
}

local cache: { [string]: Sound } = {}

local function template(name: string): Sound?
	local def = IDS[name]
	if not def then
		return nil
	end
	local s = cache[name]
	if not s then
		local created = Instance.new("Sound")
		created.SoundId = def.id
		created.Volume = def.volume
		created.PlaybackSpeed = def.pitch
		created.Name = name
		created.Parent = SoundService
		cache[name] = created
		s = created
	end
	return s
end

-- Plays a 2D sound (UI, your own gun).
function Sounds.play(name: string, pitchMult: number?)
	local s = template(name)
	if not s then
		return
	end
	local def = IDS[name]
	s.PlaybackSpeed = def.pitch * (pitchMult or 1)
	SoundService:PlayLocalSound(s)
end

-- Plays a sound at a position in the world.
function Sounds.at(name: string, position: Vector3, pitchMult: number?)
	local def = IDS[name]
	if not def then
		return
	end
	local holder = Instance.new("Attachment")
	holder.Parent = workspace.Terrain
	holder.WorldPosition = position
	local s = Instance.new("Sound")
	s.SoundId = def.id
	s.Volume = def.volume
	s.PlaybackSpeed = def.pitch * (pitchMult or 1)
	s.RollOffMaxDistance = 600
	s.Parent = holder
	s:Play()
	task.delay(3, function()
		holder:Destroy()
	end)
end

return Sounds
