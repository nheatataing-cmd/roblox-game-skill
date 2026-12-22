--!strict
-- Registry of everything that can fight: players, bots and firing-range dummies.
-- A Combatant is pure server state. The bits clients need are mirrored onto
-- attributes (character model for everyone, Player object for HUD details).

local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Ragdoll = require(script.Parent.Ragdoll)

export type State = "Alive" | "Downed" | "Dead"

export type Stats = {
	kills: number,
	knocks: number,
	damage: number,
	revives: number,
	respawns: number,
}

export type Combatant = {
	id: string,
	name: string,
	isBot: boolean,
	isDummy: boolean,
	player: Player?,
	squadId: number, -- 0 = not in a squad (lobby / dummy)
	legendId: string,
	inMatch: boolean,
	state: State,
	character: Model?,
	humanoid: Humanoid?,
	root: BasePart?,
	shield: number,
	armorRarity: number,
	stats: Stats,
	lastDamager: Combatant?,
	lastDamagedAt: number,
	downedAt: number,
	tacticalReadyAt: number,
	ultCharge: number,
	speedMult: number,
	speedMultUntil: number,
	-- respawn banners
	bannerExpiresAt: number?,
	bannerHolder: Combatant?,
	carriedBanners: { Combatant },
	-- bot brain (owned by the Bots service)
	brain: any,
	characterConnections: { RBXScriptConnection },
}

local Combatants = {}

local byId: { [string]: Combatant } = {}
local byPlayer: { [Player]: Combatant } = {}
local byCharacter: { [Model]: Combatant } = {}
local nextBotId = 0
local nextDummyId = 0

local function newStats(): Stats
	return { kills = 0, knocks = 0, damage = 0, revives = 0, respawns = 0 }
end

local function newCombatant(id: string, name: string): Combatant
	return {
		id = id,
		name = name,
		isBot = false,
		isDummy = false,
		player = nil,
		squadId = 0,
		legendId = "",
		inMatch = false,
		state = "Alive",
		character = nil,
		humanoid = nil,
		root = nil,
		shield = 0,
		armorRarity = 0,
		stats = newStats(),
		lastDamager = nil,
		lastDamagedAt = 0,
		downedAt = 0,
		tacticalReadyAt = 0,
		ultCharge = 0,
		speedMult = 1,
		speedMultUntil = 0,
		bannerExpiresAt = nil,
		bannerHolder = nil,
		carriedBanners = {},
		brain = nil,
		characterConnections = {},
	}
end

function Combatants.forPlayer(player: Player): Combatant
	local existing = byPlayer[player]
	if existing then
		return existing
	end
	local c = newCombatant("p" .. player.UserId, player.DisplayName)
	c.player = player
	byPlayer[player] = c
	byId[c.id] = c
	return c
end

function Combatants.newBot(name: string): Combatant
	nextBotId += 1
	local c = newCombatant("b" .. nextBotId, name)
	c.isBot = true
	byId[c.id] = c
	return c
end

function Combatants.newDummy(): Combatant
	nextDummyId += 1
	local c = newCombatant("d" .. nextDummyId, "Training Dummy")
	c.isDummy = true
	byId[c.id] = c
	return c
end

function Combatants.remove(c: Combatant)
	Combatants.detachCharacter(c)
	byId[c.id] = nil
	if c.player then
		byPlayer[c.player] = nil
	end
end

function Combatants.get(id: string): Combatant?
	return byId[id]
end

function Combatants.getByPlayer(player: Player): Combatant?
	return byPlayer[player]
end

-- Finds the combatant that owns any descendant part of a character.
function Combatants.fromInstance(instance: Instance?): Combatant?
	local current = instance
	while current and current ~= workspace do
		if current:IsA("Model") then
			local c = byCharacter[current]
			if c then
				return c
			end
		end
		current = current.Parent
	end
	return nil
end

function Combatants.all(): { Combatant }
	local list = {}
	for _, c in byId do
		table.insert(list, c)
	end
	return list
end

-- Everyone taking part in the current match.
function Combatants.inMatch(): { Combatant }
	local list = {}
	for _, c in byId do
		if c.inMatch then
			table.insert(list, c)
		end
	end
	return list
end

function Combatants.isStanding(c: Combatant): boolean
	local humanoid = c.humanoid
	local character = c.character
	return c.state == "Alive"
		and humanoid ~= nil
		and humanoid.Health > 0
		and character ~= nil
		and character.Parent ~= nil
end

function Combatants.isEnemy(a: Combatant, b: Combatant): boolean
	if a == b then
		return false
	end
	if a.squadId == 0 or b.squadId == 0 then
		return true
	end
	return a.squadId ~= b.squadId
end

function Combatants.maxShield(c: Combatant): number
	return Config.ARMOR_SHIELD[c.armorRarity] or 0
end

function Combatants.position(c: Combatant): Vector3?
	local root = c.root
	if root and root.Parent then
		return root.Position
	end
	return nil
end

function Combatants.headPosition(c: Combatant): Vector3?
	local character = c.character
	if not character then
		return nil
	end
	local head = character:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return head.Position
	end
	return Combatants.position(c)
end

--------------------------------------------------------------------------------
-- Character binding
--------------------------------------------------------------------------------
function Combatants.detachCharacter(c: Combatant)
	for _, conn in c.characterConnections do
		conn:Disconnect()
	end
	table.clear(c.characterConnections)
	if c.character then
		byCharacter[c.character] = nil
	end
	c.character = nil
	c.humanoid = nil
	c.root = nil
end

-- Binds a character model to a combatant. onDied is called once if the
-- Humanoid dies for any reason (damage, void, reset).
function Combatants.attachCharacter(c: Combatant, character: Model, onDied: ((Combatant) -> ())?)
	Combatants.detachCharacter(c)
	local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 10)
	local root = character:FindFirstChild("HumanoidRootPart") or character:WaitForChild("HumanoidRootPart", 10)
	if not humanoid or not humanoid:IsA("Humanoid") or not root or not root:IsA("BasePart") then
		warn(`[Combatants] {c.name}: character is missing Humanoid or HumanoidRootPart`)
		return
	end
	c.character = character
	c.humanoid = humanoid
	c.root = root
	byCharacter[character] = c

	humanoid.MaxHealth = Config.MAX_HEALTH
	-- dead bodies fall over instead of popping apart (see Ragdoll)
	humanoid.BreakJointsOnDeath = false
	humanoid.RequiresNeck = true
	table.insert(c.characterConnections, Ragdoll.trackLiving(character))
	table.insert(c.characterConnections, humanoid.Died:Connect(function()
		-- a kill already started the fall with a push; this catches the rest
		Ragdoll.fall(character)
	end))

	character:SetAttribute("CombatantId", c.id)
	if onDied then
		table.insert(c.characterConnections, humanoid.Died:Connect(function()
			onDied(c)
		end))
	end
	Combatants.sync(c)
end

--------------------------------------------------------------------------------
-- Replication
--------------------------------------------------------------------------------
-- Mirrors state to attributes. Cheap enough to call after any change.
function Combatants.sync(c: Combatant)
	local maxShield = Combatants.maxShield(c)
	local shield = math.floor(math.clamp(c.shield, 0, maxShield) + 0.5)
	local character = c.character
	if character then
		character:SetAttribute("SquadId", c.squadId)
		character:SetAttribute("Legend", c.legendId)
		character:SetAttribute("State", c.state)
		character:SetAttribute("Downed", c.state == "Downed")
		character:SetAttribute("Shield", shield)
		character:SetAttribute("MaxShield", maxShield)
		character:SetAttribute("IsBot", c.isBot)
		character:SetAttribute("DisplayName", c.name)
	end
	local player = c.player
	if player and player.Parent then
		player:SetAttribute("InMatch", c.inMatch)
		player:SetAttribute("SquadId", c.squadId)
		player:SetAttribute("Legend", c.legendId)
		player:SetAttribute("State", if c.inMatch then c.state else "Lobby")
		player:SetAttribute("Shield", shield)
		player:SetAttribute("MaxShield", maxShield)
		player:SetAttribute("ArmorRarity", c.armorRarity)
		player:SetAttribute("Kills", c.stats.kills)
		player:SetAttribute("Damage", math.floor(c.stats.damage))
		player:SetAttribute("TacticalReadyAt", c.tacticalReadyAt)
		player:SetAttribute("UltCharge", math.floor(c.ultCharge * 100) / 100)
		player:SetAttribute("SpeedMult", c.speedMult)
		player:SetAttribute("BannerCount", #c.carriedBanners)
		player:SetAttribute("BannerExpiresAt", c.bannerExpiresAt or 0)
	end
end

-- Resets per-match state (called when entering a match or the lobby).
function Combatants.resetForMatch(c: Combatant)
	c.state = "Alive"
	c.shield = 0
	c.armorRarity = 0
	c.stats = newStats()
	c.lastDamager = nil
	c.lastDamagedAt = 0
	c.downedAt = 0
	c.tacticalReadyAt = 0
	c.ultCharge = 0
	c.speedMult = 1
	c.speedMultUntil = 0
	c.bannerExpiresAt = nil
	c.bannerHolder = nil
	c.carriedBanners = {}
end

Players.PlayerRemoving:Connect(function(player)
	-- Services that care (Match, Squads) listen to PlayerRemoving themselves and
	-- run before this deferred cleanup.
	task.defer(function()
		local c = byPlayer[player]
		if c then
			Combatants.remove(c)
		end
	end)
end)

return Combatants
