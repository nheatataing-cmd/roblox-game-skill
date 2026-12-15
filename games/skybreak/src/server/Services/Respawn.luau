--!strict
-- Banners and respawn beacons.
--
-- When a player dies their banner goes into their death box. A teammate can
-- grab it within BANNER_SECONDS and carry it to a respawn beacon; holding the
-- beacon prompt brings every carried teammate back in a fresh skydive.
-- Each beacon works once per match.

local RunService = game:GetService("RunService")

local Combatants = require(script.Parent.Combatants)
local World = require(script.Parent.World)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Validate = require(Shared.Util.Validate)
local RateLimiter = require(Shared.Util.RateLimiter)

type Combatant = Combatants.Combatant

local Respawn = {}
local S: any

local RETRIEVE_TIME = 3
local BEACON_COLOR = Color3.fromRGB(0, 220, 255)
local USED_COLOR = Color3.fromRGB(70, 70, 76)

local boxes: { any } = {} -- death boxes that still hold banners
local beacons: { [Model]: ProximityPrompt } = {}
local usedBeacons: { [Model]: boolean } = {}
local retrieving: { [Combatant]: number } = {} -- token per retriever
local nextToken = 0
local skydiveRemote: RemoteEvent
local limiter = RateLimiter.new(2, 3)
local expireAcc = 0

local function now(): number
	return workspace:GetServerTimeNow()
end

local function bannerValid(owner: Combatant): boolean
	if owner.state ~= "Dead" or not owner.inMatch or not owner.player or not owner.player.Parent then
		return false
	end
	local squad = S.Squads.of(owner)
	return squad ~= nil and not squad.eliminated
end

function Respawn.onBoxCreated(box: any)
	if #box.banners > 0 then
		table.insert(boxes, box)
	end
end

-- Drops banners whose 90 second window ran out.
local function expireBanners()
	local t = now()
	for i = #boxes, 1, -1 do
		local box = boxes[i]
		if not box.model.Parent then
			table.remove(boxes, i)
			continue
		end
		local kept = {}
		for _, owner in box.banners do
			if bannerValid(owner) and owner.bannerExpiresAt and t <= owner.bannerExpiresAt then
				table.insert(kept, owner)
			else
				owner.bannerExpiresAt = nil
				Combatants.sync(owner)
				if owner.player and owner.player.Parent and owner.inMatch then
					S.Match.notify(owner.player, "Your banner expired", "warn")
				end
			end
		end
		if #kept ~= #box.banners then
			box.banners = kept
			S.Loot.refreshBoxVisual(box)
		end
		if #box.banners == 0 then
			table.remove(boxes, i)
		end
	end
end

--------------------------------------------------------------------------------
-- Banner retrieval
--------------------------------------------------------------------------------
local function finishRetrieve(c: Combatant, box: any)
	local taken = S.Loot.takeBanners(box)
	local names = {}
	for _, owner in taken do
		if bannerValid(owner) then
			owner.bannerHolder = c
			owner.bannerExpiresAt = nil
			table.insert(c.carriedBanners, owner)
			table.insert(names, owner.name)
			Combatants.sync(owner)
			if owner.player then
				S.Match.notify(owner.player, `{c.name} has your banner`, "good")
			end
		end
	end
	Combatants.sync(c)
	if #names > 0 then
		S.Match.broadcastSquad(c.squadId, "BannerTaken", { by = c.name, names = names })
		if c.player then
			S.Match.notify(c.player, "Banner collected. Find a respawn beacon!", "good")
		end
	end
end

function Respawn.startRetrieve(c: Combatant, boxId: string)
	if not c.inMatch or not Combatants.isStanding(c) then
		return
	end
	local box = S.Loot.getBox(boxId)
	if not box or box.squadId ~= c.squadId or #box.banners == 0 then
		return
	end
	if not S.Loot.boxCanReach(c, box) then
		return
	end
	nextToken += 1
	local token = nextToken
	retrieving[c] = token
	if c.player then
		S.Match.send(c.player, "BannerProgress", { endsAt = now() + RETRIEVE_TIME, duration = RETRIEVE_TIME })
	end
	task.delay(RETRIEVE_TIME, function()
		if retrieving[c] ~= token then
			return
		end
		retrieving[c] = nil
		if not Combatants.isStanding(c) or not S.Loot.getBox(boxId) or not S.Loot.boxCanReach(c, box) then
			if c.player then
				S.Match.send(c.player, "BannerProgress", nil)
				S.Match.notify(c.player, "Banner retrieval interrupted", "warn")
			end
			return
		end
		if c.player then
			S.Match.send(c.player, "BannerProgress", nil)
		end
		finishRetrieve(c, box)
		if c.player and S.Loot.getBox(boxId) then
			S.Loot.sendBox(c.player, box)
		end
	end)
end

--------------------------------------------------------------------------------
-- Respawning
--------------------------------------------------------------------------------
local function respawnPlayer(owner: Combatant, beaconPosition: Vector3)
	owner.bannerHolder = nil
	owner.bannerExpiresAt = nil
	Combatants.sync(owner)
	if owner.player then
		S.Match.send(owner.player, "RespawnIncoming", { at = now() + Config.RESPAWN_DELAY })
	end
	task.delay(Config.RESPAWN_DELAY, function()
		if not bannerValid(owner) then
			return
		end
		owner.shield = 0
		owner.armorRarity = 0
		owner.downedAt = 0
		owner.lastDamager = nil
		local offset = Vector3.new(math.random(-8, 8), Config.RESPAWN_DROP_HEIGHT, math.random(-8, 8))
		local character = S.Spawner.spawnPlayer(owner, CFrame.new(beaconPosition + offset))
		-- only flip to Alive once the body exists, so nothing sees a living
		-- combatant without a character in between
		if not character or not bannerValid(owner) then
			return
		end
		owner.state = "Alive"
		S.Inventory.giveKit(owner, "respawn")
		Combatants.sync(owner)
		if owner.player then
			if owner.character then
				owner.character:SetAttribute("Move", "skydive")
			end
			skydiveRemote:FireClient(owner.player, { mode = "drop" })
		end
		S.Match.broadcastSquad(owner.squadId, "Respawned", { name = owner.name })
	end)
end

local function useBeacon(model: Model, c: Combatant)
	if usedBeacons[model] or not c.inMatch or not Combatants.isStanding(c) then
		return
	end
	local base = model.PrimaryPart
	if not base or not c.root or (c.root.Position - base.Position).Magnitude > 14 then
		return
	end
	local respawned = 0
	for _, owner in c.carriedBanners do
		if bannerValid(owner) and owner.bannerHolder == c then
			respawned += 1
			respawnPlayer(owner, base.Position)
		end
	end
	c.carriedBanners = {}
	Combatants.sync(c)
	if respawned == 0 then
		if c.player then
			S.Match.notify(c.player, "Carry a teammate's banner here to respawn them", "warn")
		end
		return
	end
	c.stats.respawns += respawned
	usedBeacons[model] = true
	local prompt = beacons[model]
	if prompt then
		prompt.Enabled = false
	end
	for _, name in { "Light", "Ring" } do
		local p = model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			p.Color = USED_COLOR
		end
	end
	model:SetAttribute("Used", true)
end

local function setupBeacons()
	for _, inst in World.tagged("RespawnBeacon") do
		if not inst:IsA("Model") then
			continue
		end
		local model = inst :: Model
		local base = model.PrimaryPart
		if not base or beacons[model] then
			continue
		end
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "Respawn"
		prompt.ActionText = "Respawn Squad"
		prompt.ObjectText = "Respawn Beacon"
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
		prompt.HoldDuration = 5
		prompt.MaxActivationDistance = 11
		prompt.RequiresLineOfSight = false
		prompt.Parent = base
		prompt.Triggered:Connect(function(player)
			local c = Combatants.getByPlayer(player)
			if c then
				useBeacon(model, c)
			end
		end)
		beacons[model] = prompt
	end
end

function Respawn.reset()
	table.clear(boxes)
	table.clear(retrieving)
	table.clear(usedBeacons)
	for model, prompt in beacons do
		prompt.Enabled = true
		model:SetAttribute("Used", false)
		for _, name in { "Light", "Ring" } do
			local p = model:FindFirstChild(name)
			if p and p:IsA("BasePart") then
				p.Color = BEACON_COLOR
			end
		end
	end
end

function Respawn.init(services)
	S = services
	skydiveRemote = Net.event("Skydive")
	Net.event("RetrieveBanner").OnServerEvent:Connect(function(player, boxId)
		if not limiter:Check(player) or not Validate.string(boxId, 16) then
			return
		end
		local c = Combatants.getByPlayer(player)
		if c then
			Respawn.startRetrieve(c, boxId)
		end
	end)
end

function Respawn.start()
	setupBeacons()
	RunService.Heartbeat:Connect(function(dt)
		expireAcc += dt
		if expireAcc >= 1 then
			expireAcc = 0
			expireBanners()
		end
	end)
end

return Respawn
