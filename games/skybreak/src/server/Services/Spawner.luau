--!strict
-- Spawns player characters by hand (Players.CharacterAutoLoads is off) and
-- routes character deaths to the lobby or the match.

local Combatants = require(script.Parent.Combatants)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Net = require(Shared.Net)
local RateLimiter = require(Shared.Util.RateLimiter)

type Combatant = Combatants.Combatant

local Spawner = {}
local S: any

local MOVE_STATES = {
	stand = true,
	crouch = true,
	slide = true,
	zipline = true,
	skydive = true,
}
local moveLimiter = RateLimiter.new(10, 15)

function Spawner.init(services)
	S = services
	-- Cosmetic only: lets every client pose this character (crouch, skydive...).
	Net.event("MoveState").OnServerEvent:Connect(function(player, state)
		if not moveLimiter:Check(player) or type(state) ~= "string" or not MOVE_STATES[state] then
			return
		end
		local character = player.Character
		if character then
			character:SetAttribute("Move", state)
		end
	end)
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
	character:SetAttribute("Move", "stand")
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
