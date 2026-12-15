--!strict
-- Spawns player characters by hand (Players.CharacterAutoLoads is off) and
-- routes character deaths to the lobby or the match.

local Combatants = require(script.Parent.Combatants)

type Combatant = Combatants.Combatant

local Spawner = {}
local S: any

function Spawner.init(services)
	S = services
end

local function onDied(c: Combatant)
	if c.inMatch then
		-- outside the fight (legend select, results) a death changes nothing;
		-- the next phase respawns everyone anyway
		if S.Match.phase() == "Playing" then
			S.Knockdown.onHumanoidDied(c)
		end
	elseif not c.isBot and not c.isDummy then
		S.Lobby.onLobbyDeath(c)
	end
end

-- Loads a fresh character for the player and places it. Yields.
function Spawner.spawnPlayer(c: Combatant, cframe: CFrame, anchored: boolean?): Model?
	local player = c.player
	if not player or not player.Parent then
		return nil
	end
	-- Drop the old body first so its Died event can't fire into the new life.
	Combatants.detachCharacter(c)
	local ok, err = pcall(function()
		player:LoadCharacterAsync()
	end)
	if not ok and player.Parent then
		-- older engines: fall back to the classic call
		ok, err = pcall(function()
			(player :: any):LoadCharacter()
		end)
	end
	if not ok then
		warn(`[Spawner] LoadCharacter failed for {player.Name}: {err}`)
		return nil
	end
	local character = player.Character
	if not character or not player.Parent then
		return nil
	end
	character:PivotTo(cframe)
	local root = character:FindFirstChild("HumanoidRootPart")
	if anchored and root and root:IsA("BasePart") then
		root.Anchored = true
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		-- Names are drawn by the client (teammates only), like the genre does it.
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end
	Combatants.attachCharacter(c, character, onDied)
	return character
end

-- Removes a player's character without killing them (used between phases).
function Spawner.despawn(c: Combatant)
	local character = c.character
	Combatants.detachCharacter(c)
	if character then
		character:Destroy()
	end
	if c.player then
		c.player.Character = nil
	end
end

return Spawner
