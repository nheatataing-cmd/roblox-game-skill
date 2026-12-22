--!strict
-- AI squads that fill the match so it works with a handful of players.
-- They drop from the ship, gear up, roam between landmarks as a squad, fight
-- what they can see, revive teammates and stay ahead of the ring.
-- Deliberately beatable: limited accuracy, a reaction delay and no wallhacks.

local PathfindingService = game:GetService("PathfindingService")
local RunService = game:GetService("RunService")

local Combatants = require(script.Parent.Combatants)
local Squads = require(script.Parent.Squads)
local World = require(script.Parent.World)
local Outfit = require(script.Parent.Outfit)
local Rig = require(script.Parent.Rig)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Legends = require(Shared.Defs.Legends)
local WeaponDefs = require(Shared.Defs.Weapons)
local LootTables = require(Shared.Logic.LootTables)
local RingMath = require(Shared.Logic.RingMath)
local MapLayout = require(Shared.Map.MapLayout)

type Combatant = Combatants.Combatant
type Squad = Squads.Squad

type BotState = "Aboard" | "Drop" | "Roam" | "Downed" | "Dead"

type DropInfo = {
	leader: Combatant?,
	offset: Vector3,
	target: Vector3?,
	ground: number,
	groundAt: number,
}

type Brain = {
	state: BotState,
	animator: Rig.AnimDriver?,
	align: AlignOrientation?,
	-- combat
	target: Combatant?,
	targetVisible: boolean,
	firstSeenAt: number,
	lastSeenAt: number,
	lastSeenPos: Vector3?,
	shooting: boolean,
	nextShot: number,
	burst: number,
	strafeDir: number,
	strafeUntil: number,
	abilityAt: number,
	-- movement
	path: { PathWaypoint }?,
	pathIndex: number,
	pathGoal: Vector3?,
	pathAt: number,
	computing: boolean,
	lastPos: Vector3,
	stuckSince: number,
	unstickUntil: number,
	unstickDir: Vector3,
	-- roaming
	poi: MapLayout.POI?,
	arrived: boolean,
	lingerUntil: number,
	wanderGoal: Vector3?,
	wanderAt: number,
	healCheckAt: number,
	-- dropping
	drop: DropInfo?,
	armed: boolean,
	armAt: number,
	nextThink: number,
}

local Bots = {}
local S: any

local bots: { Combatant } = {}

local NAMES = {
	"Rook", "Vesper", "Kilo", "Juno", "Mako", "Onyx", "Sable", "Quill", "Rune", "Brix",
	"Cobalt", "Dune", "Ember", "Fennec", "Grit", "Haze", "Ivo", "Jinx", "Lark", "Moss",
	"Nyx", "Orrin", "Pax", "Rex", "Sol", "Tamsin", "Umber", "Vale", "Wren", "Yara",
	"Zed", "Bramble", "Cinder", "Drift", "Echo", "Flint", "Gale", "Hollis", "Indy", "Koda",
}

local function rand01(): number
	return math.random()
end

local function newBrain(): Brain
	return {
		state = "Aboard",
		animator = nil,
		align = nil,
		target = nil,
		targetVisible = false,
		firstSeenAt = 0,
		lastSeenAt = 0,
		lastSeenPos = nil,
		shooting = false,
		nextShot = 0,
		burst = 0,
		strafeDir = 1,
		strafeUntil = 0,
		abilityAt = 0,
		path = nil,
		pathIndex = 1,
		pathGoal = nil,
		pathAt = 0,
		computing = false,
		lastPos = Vector3.zero,
		stuckSince = 0,
		unstickUntil = 0,
		unstickDir = Vector3.zero,
		poi = nil,
		arrived = false,
		lingerUntil = 0,
		wanderGoal = nil,
		wanderAt = 0,
		healCheckAt = 0,
		drop = nil,
		armed = false,
		armAt = math.huge,
		nextThink = 0,
	}
end

local function brainOf(c: Combatant): Brain?
	return c.brain :: Brain?
end

local function flatUnit(v: Vector3): Vector3?
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude < 0.05 then
		return nil
	end
	return f.Unit
end

--------------------------------------------------------------------------------
-- Squad setup
--------------------------------------------------------------------------------
local function addBot(squad: Squad): Combatant
	local name = Config.BOT_NAME_PREFIX .. NAMES[math.random(1, #NAMES)] .. tostring(math.random(10, 99))
	local c = Combatants.newBot(name)
	Combatants.resetForMatch(c)
	c.inMatch = true
	c.brain = newBrain()
	Squads.addMember(squad, c)
	table.insert(bots, c)
	return c
end

-- Tops up human squads (optional) and adds all-bot squads up to the target.
function Bots.fillSquads(humanSquads: { Squad })
	if not Config.BOTS_ENABLED then
		return
	end
	local budget = Config.MAX_BOTS
	if Config.BOT_FILL_HUMAN_SQUADS then
		for _, squad in humanSquads do
			while #squad.members < Config.SQUAD_SIZE and budget > 0 do
				addBot(squad)
				budget -= 1
			end
		end
	end
	local extra = math.max(0, Config.BOT_TARGET_SQUADS - #humanSquads)
	for _ = 1, extra do
		if budget < Config.SQUAD_SIZE then
			break
		end
		local squad = Squads.create(true)
		for _ = 1, Config.SQUAD_SIZE do
			addBot(squad)
			budget -= 1
		end
	end
end

function Bots.all(): { Combatant }
	return bots
end

--------------------------------------------------------------------------------
-- Bodies
--------------------------------------------------------------------------------
local function setAim(brain: Brain, humanoid: Humanoid?, dir: Vector3?)
	local align = brain.align
	if not align then
		return
	end
	if dir then
		local f = flatUnit(dir)
		if f then
			align.CFrame = CFrame.lookAt(Vector3.zero, f)
			align.Enabled = true
			if humanoid then
				humanoid.AutoRotate = false
			end
			return
		end
	end
	align.Enabled = false
	if humanoid then
		humanoid.AutoRotate = true
	end
end

local function spawnBody(c: Combatant, brain: Brain, position: Vector3)
	local model = Rig.build({ name = c.name, look = Outfit.lookOf(c) })
	model:PivotTo(CFrame.new(position))
	local root = model:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		root.Anchored = true
		local att = Instance.new("Attachment")
		att.Name = "BotAim"
		att.Parent = root
		local align = Instance.new("AlignOrientation")
		align.Mode = Enum.OrientationAlignmentMode.OneAttachment
		align.Attachment0 = att
		align.Responsiveness = 30
		align.MaxTorque = 1e7
		align.Enabled = false
		align.Parent = root
		brain.align = align
	end
	model.Parent = World.botsFolder
	Combatants.attachCharacter(c, model, function(dead)
		S.Knockdown.onHumanoidDied(dead)
	end)
	brain.animator = Rig.animate(model)
end

local function giveLoadout(c: Combatant)
	local loadout = LootTables.rollBotLoadout(rand01)
	S.Inventory.giveEntry(c, LootTables.weaponEntry(loadout.weaponId, loadout.rarity))
	local def = WeaponDefs.get(loadout.weaponId)
	if def then
		S.Inventory.addItems(c, def.ammo, 80)
	end
	S.Inventory.setArmor(c, loadout.armor, nil)
	S.Inventory.addItems(c, "syringe", 2)
	S.Inventory.addItems(c, "shield_cell", 2)
	if math.random() < 0.3 then
		S.Inventory.addItems(c, "frag", 1)
	end
end

--------------------------------------------------------------------------------
-- Dropping from the ship
--------------------------------------------------------------------------------
function Bots.dropMember(c: Combatant, position: Vector3, leader: Combatant?, offset: Vector3, target: Vector3?)
	local brain = brainOf(c)
	if not brain or c.state == "Dead" then
		return
	end
	spawnBody(c, brain, position + offset)
	if c.character then
		c.character:SetAttribute("Move", "skydive")
	end
	brain.state = "Drop"
	brain.drop = {
		leader = leader,
		offset = offset,
		target = target,
		ground = -math.huge,
		groundAt = 0,
	}
	Combatants.sync(c)
end

local function land(c: Combatant, brain: Brain, position: Vector3, facing: Vector3)
	local root = c.root
	local character = c.character
	brain.drop = nil
	brain.state = "Roam"
	if not root or not character then
		return
	end
	character:PivotTo(CFrame.lookAt(position, position + facing))
	character:SetAttribute("Move", "stand")
	root.Anchored = false
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	local t = os.clock()
	brain.armAt = t + 4 + math.random() * 4
	brain.lastPos = position
	brain.stuckSince = t
	brain.nextThink = t + 0.2
end

local function stepDrop(c: Combatant, brain: Brain, dt: number)
	local root = c.root
	local drop = brain.drop
	if not root or not drop then
		return
	end
	local pos = root.Position
	local t = os.clock()
	if t >= drop.groundAt then
		drop.groundAt = t + 0.25
		local g = World.groundAt(pos.X, pos.Z, pos.Y - 3)
		drop.ground = if g then g.Y else -50
	end
	local sky = Config.SKYDIVE
	local goal: Vector3? = drop.target
	local fall = sky.DIVE_FALL
	local maxSpeed = sky.GLIDE_SPEED
	local leader = drop.leader
	if leader and leader.root and leader.root.Parent and leader.state ~= "Dead" then
		local lroot = leader.root :: BasePart
		local look = flatUnit(lroot.CFrame.LookVector) or Vector3.new(0, 0, -1)
		local yaw = CFrame.lookAt(lroot.Position, lroot.Position + look)
		goal = (yaw * CFrame.new(drop.offset)).Position
		fall = math.clamp(-lroot.AssemblyLinearVelocity.Y, sky.GLIDE_FALL * 0.8, sky.DIVE_FALL)
		maxSpeed = 130
	end
	local velocity = Vector3.zero
	if goal then
		local to = Vector3.new(goal.X - pos.X, 0, goal.Z - pos.Z)
		local d = to.Magnitude
		if d > 1 then
			velocity = to.Unit * math.min(maxSpeed, d / math.max(dt, 1 / 120))
			if not leader then
				fall = if d > 140 then sky.GLIDE_FALL else sky.DIVE_FALL
			end
		end
	end
	local newPos = pos + velocity * dt - Vector3.new(0, fall * dt, 0)
	local facing = flatUnit(velocity) or flatUnit(root.CFrame.LookVector) or Vector3.new(0, 0, -1)
	if newPos.Y - drop.ground <= 3.5 then
		land(c, brain, Vector3.new(newPos.X, drop.ground + 3.2, newPos.Z), facing)
		return
	end
	root.CFrame = CFrame.lookAt(newPos, newPos + facing)
end

-- Jump tower / launch pad for bots: just a big upward shove.
function Bots.launch(c: Combatant, velocity: number)
	local root = c.root
	if not root or root.Anchored then
		return
	end
	local forward = flatUnit(root.CFrame.LookVector) or Vector3.zero
	root.AssemblyLinearVelocity = Vector3.new(0, velocity, 0) + forward * 25
end

--------------------------------------------------------------------------------
-- Movement
--------------------------------------------------------------------------------
local function requestPath(brain: Brain, from: Vector3, goal: Vector3)
	brain.computing = true
	brain.pathAt = os.clock()
	task.spawn(function()
		local path = PathfindingService:CreatePath({
			AgentRadius = 2,
			AgentHeight = 5.5,
			AgentCanJump = true,
			AgentCanClimb = false,
			WaypointSpacing = 10,
		})
		local ok = pcall(function()
			path:ComputeAsync(from, goal)
		end)
		brain.computing = false
		brain.pathGoal = goal
		if ok and path.Status == Enum.PathStatus.Success then
			brain.path = path:GetWaypoints()
			brain.pathIndex = 2
		else
			brain.path = nil
		end
	end)
end

local function moveTo(c: Combatant, brain: Brain, goal: Vector3, t: number)
	local humanoid = c.humanoid
	local root = c.root
	if not humanoid or not root then
		return
	end
	local pos = root.Position
	local dist = (Vector3.new(goal.X, pos.Y, goal.Z) - pos).Magnitude

	-- unstick: jump and sidestep when we stop making progress
	if t < brain.unstickUntil then
		humanoid:MoveTo(pos + brain.unstickDir * 8)
		return
	end
	if (pos - brain.lastPos).Magnitude > 1.5 then
		brain.lastPos = pos
		brain.stuckSince = t
	elseif dist > 4 and t - brain.stuckSince > 1.5 then
		humanoid.Jump = true
		local a = math.random() * math.pi * 2
		brain.unstickDir = Vector3.new(math.cos(a), 0, math.sin(a))
		brain.unstickUntil = t + 0.8
		brain.stuckSince = t
		brain.path = nil
		return
	end

	if dist < 3 then
		humanoid:MoveTo(pos)
		return
	end
	if dist > 45 then
		local stale = brain.pathGoal == nil or ((brain.pathGoal :: Vector3) - goal).Magnitude > 20
		if stale and not brain.computing and t - brain.pathAt > 3 then
			brain.path = nil
			requestPath(brain, pos, goal)
		end
		local path = brain.path
		if path and not stale then
			local wp = path[brain.pathIndex]
			while wp and (Vector3.new(wp.Position.X, pos.Y, wp.Position.Z) - pos).Magnitude < 4 do
				brain.pathIndex += 1
				wp = path[brain.pathIndex]
			end
			if wp then
				if wp.Action == Enum.PathWaypointAction.Jump then
					humanoid.Jump = true
				end
				humanoid:MoveTo(wp.Position)
				return
			end
			brain.path = nil
		end
	end
	humanoid:MoveTo(goal)
end

--------------------------------------------------------------------------------
-- Perception and combat
--------------------------------------------------------------------------------
local function canSee(c: Combatant, other: Combatant, origin: Vector3): boolean
	local pos = Combatants.headPosition(other)
	if not pos then
		return false
	end
	local exclude: { Instance } = {}
	if c.character then
		table.insert(exclude, c.character)
	end
	if other.character then
		table.insert(exclude, other.character)
	end
	return World.hasLineOfSight(origin, pos, exclude) and not S.Abilities.domeBlocks(origin, pos)
end

local function shareTarget(c: Combatant, target: Combatant, t: number)
	for _, mate in Squads.teammates(c) do
		local mb = brainOf(mate)
		if mate.isBot and mb and mb.state == "Roam" and not mb.target then
			mb.target = target
			mb.targetVisible = false
			mb.firstSeenAt = t
			mb.lastSeenAt = t
			mb.lastSeenPos = Combatants.position(target)
		end
	end
end

local function updateTarget(c: Combatant, brain: Brain, t: number, pos: Vector3)
	local root = c.root :: BasePart
	local origin = Combatants.headPosition(c) or pos
	local current = brain.target
	if current and (current.state == "Dead" or not current.inMatch or not current.root or not (current.root :: BasePart).Parent) then
		brain.target = nil
		current = nil
	end
	if current then
		local cpos = (current.root :: BasePart).Position
		if (cpos - pos).Magnitude <= Config.BOT_SIGHT_RANGE * 1.25 and canSee(c, current, origin) then
			if not brain.targetVisible then
				-- reacquired: a shorter reaction than a fresh target
				brain.firstSeenAt = math.max(brain.firstSeenAt, t - Config.BOT_REACTION * 0.5)
			end
			brain.targetVisible = true
			brain.lastSeenAt = t
			brain.lastSeenPos = cpos
		else
			brain.targetVisible = false
			if t - brain.lastSeenAt > 6 then
				brain.target = nil
			end
		end
		-- prefer a standing enemy over finishing a downed one
		if brain.target and not (current.state == "Downed" and t - brain.lastSeenAt < 0.5) then
			return
		end
	end

	local look = root.CFrame.LookVector
	local best: Combatant? = nil
	local bestScore = math.huge
	for _, other in Combatants.inMatch() do
		local oroot = other.root
		if other.state ~= "Dead" and oroot and oroot.Parent and Combatants.isEnemy(c, other) and not S.DropShip.isAboard(other) then
			local offset = oroot.Position - pos
			local d = offset.Magnitude
			if d <= Config.BOT_SIGHT_RANGE and (d < 30 or offset.Unit:Dot(look) > 0.15) then
				local score = d + (if other.state == "Downed" then 90 else 0)
				if score < bestScore and canSee(c, other, origin) then
					best = other
					bestScore = score
				end
			end
		end
	end
	if best and best ~= brain.target then
		brain.target = best
		brain.targetVisible = true
		brain.firstSeenAt = t
		brain.lastSeenAt = t
		brain.lastSeenPos = Combatants.position(best)
		brain.burst = 0
		shareTarget(c, best, t)
	end
end

local function preferredRange(def: WeaponDefs.WeaponDef?): number
	if not def then
		return 20
	end
	local ranges: { [string]: number } = {
		Shotgun = 9,
		SMG = 18,
		Pistol = 22,
		AR = 35,
		LMG = 40,
		Marksman = 65,
		Sniper = 90,
	}
	return ranges[def.class] or 30
end

local function tryAbility(c: Combatant, brain: Brain, target: Combatant, t: number)
	if t < brain.abilityAt then
		return
	end
	brain.abilityAt = t + 4
	local origin = Combatants.headPosition(c)
	local tpos = Combatants.position(target)
	if not origin or not tpos then
		return
	end
	local aim = { origin = origin, dir = (tpos - origin).Unit, point = tpos }
	if c.legendId == "hex" or c.legendId == "patch" or c.legendId == "bastion" then
		if math.random() < 0.35 then
			S.Abilities.use(c, "tactical", aim)
		end
	end
	if c.ultCharge >= 1 and (c.legendId == "volt" or c.legendId == "bastion" or c.legendId == "patch") then
		if math.random() < 0.3 then
			S.Abilities.use(c, "ultimate", aim)
		end
	end
end

local function fight(c: Combatant, brain: Brain, target: Combatant, t: number, pos: Vector3)
	local humanoid = c.humanoid :: Humanoid
	local troot = target.root
	if not troot then
		return
	end
	local tpos = if brain.targetVisible then troot.Position else (brain.lastSeenPos or troot.Position)
	local inv = S.Inventory.get(c)
	local _, def = S.Inventory.equippedWeapon(inv)
	local want = preferredRange(def)
	local offset = Vector3.new(tpos.X - pos.X, 0, tpos.Z - pos.Z)
	local d = offset.Magnitude
	local toward = flatUnit(offset) or Vector3.new(0, 0, -1)
	humanoid.WalkSpeed = 14 * c.speedMult
	setAim(brain, humanoid, toward)

	if not brain.targetVisible then
		brain.shooting = false
		moveTo(c, brain, tpos, t)
		return
	end
	if t >= brain.strafeUntil then
		brain.strafeDir = if math.random() < 0.5 then -1 else 1
		brain.strafeUntil = t + 0.6 + math.random() * 1.2
		if math.random() < 0.15 then
			humanoid.Jump = true
		end
	end
	local right = Vector3.new(-toward.Z, 0, toward.X)
	local move = right * brain.strafeDir * 6
	if d > want + 12 then
		move += toward * 10
	elseif d < want - 6 then
		move -= toward * 8
	end
	humanoid:MoveTo(pos + move)
	brain.shooting = (t - brain.firstSeenAt) >= Config.BOT_REACTION
	tryAbility(c, brain, target, t)
end

-- Runs every frame for fighting bots so fire rate matches the weapon.
local function shoot(c: Combatant, brain: Brain, t: number)
	local target = brain.target
	if not target or not brain.targetVisible or target.state == "Dead" then
		brain.shooting = false
		return
	end
	if t < brain.nextShot then
		return
	end
	local inv = S.Inventory.get(c)
	local _, def = S.Inventory.equippedWeapon(inv)
	if not def then
		return
	end
	local accuracy = Config.BOT_ACCURACY
	local root = c.root
	if root and root.AssemblyLinearVelocity.Magnitude < 3 then
		accuracy *= 1.15
	end
	local fired = S.Weapons.botFire(c, target, accuracy)
	local interval = WeaponDefs.fireInterval(def)
	if not fired then
		brain.nextShot = t + 0.25
		return
	end
	if def.auto then
		brain.burst += 1
		if brain.burst >= 5 + math.random(0, 4) then
			brain.burst = 0
			brain.nextShot = t + 0.35 + math.random() * 0.35
		else
			brain.nextShot = t + interval * 1.03
		end
	else
		brain.nextShot = t + math.max(interval, 0.28) + math.random() * 0.25
	end
end

--------------------------------------------------------------------------------
-- Support behaviour
--------------------------------------------------------------------------------
local function downedMate(c: Combatant, pos: Vector3): Combatant?
	local best: Combatant? = nil
	local bestD = 120
	for _, mate in Squads.teammates(c) do
		if mate.state == "Downed" then
			local mpos = Combatants.position(mate)
			if mpos and (mpos - pos).Magnitude < bestD then
				best = mate
				bestD = (mpos - pos).Magnitude
			end
		end
	end
	return best
end

local function revive(c: Combatant, brain: Brain, mate: Combatant, t: number, pos: Vector3)
	local humanoid = c.humanoid :: Humanoid
	local mpos = Combatants.position(mate)
	if not mpos then
		return
	end
	setAim(brain, humanoid, nil)
	brain.shooting = false
	if (mpos - pos).Magnitude > Config.REVIVE_DISTANCE - 2 then
		humanoid.WalkSpeed = 20 * c.speedMult
		moveTo(c, brain, mpos, t)
	else
		humanoid:MoveTo(pos)
		if not S.Knockdown.isBeingRevived(mate) then
			S.Knockdown.startRevive(c, mate)
		end
	end
end

local function tryHeal(c: Combatant, brain: Brain, t: number): boolean
	if t < brain.healCheckAt then
		return false
	end
	brain.healCheckAt = t + 1
	local humanoid = c.humanoid
	if not humanoid then
		return false
	end
	local inv = S.Inventory.get(c)
	local maxShield = Combatants.maxShield(c)
	local item: string? = nil
	if maxShield > 0 and c.shield < maxShield * 0.6 then
		if (inv.items.shield_battery or 0) > 0 and c.shield < maxShield * 0.3 then
			item = "shield_battery"
		elseif (inv.items.shield_cell or 0) > 0 then
			item = "shield_cell"
		end
	end
	if not item and humanoid.Health < 75 then
		if (inv.items.medkit or 0) > 0 and humanoid.Health < 40 then
			item = "medkit"
		elseif (inv.items.syringe or 0) > 0 then
			item = "syringe"
		end
	end
	if not item then
		return false
	end
	S.Inventory.useItem(c, item)
	return inv.using ~= nil
end

--------------------------------------------------------------------------------
-- Roaming
--------------------------------------------------------------------------------
local function ringGoal(pos: Vector3): Vector3?
	if not S.Ring.isActive() then
		return nil
	end
	local cx, cz, r = S.Ring.circle()
	local tx, tz, tr = S.Ring.target()
	local insideNow = RingMath.isInside(cx, cz, math.max(r - 15, 1), pos.X, pos.Z)
	local insideNext = RingMath.isInside(tx, tz, math.max(tr - 12, 4), pos.X, pos.Z)
	if insideNow and insideNext then
		return nil
	end
	local away = Vector3.new(pos.X - tx, 0, pos.Z - tz)
	if away.Magnitude < 1 then
		return Vector3.new(tx, pos.Y, tz)
	end
	local inside = Vector3.new(tx, pos.Y, tz) + away.Unit * (tr * 0.45)
	return inside
end

local function pickPOI(brain: Brain, pos: Vector3): MapLayout.POI
	local candidates: { MapLayout.POI } = {}
	local tx, tz, tr = 0, 0, math.huge
	if S.Ring.isActive() then
		tx, tz, tr = S.Ring.target()
	end
	for _, poi in MapLayout.POIS do
		if poi ~= brain.poi and RingMath.isInside(tx, tz, tr, poi.x, poi.z) then
			table.insert(candidates, poi)
		end
	end
	if #candidates == 0 then
		local nearest = MapLayout.nearestPOI(tx, tz)
		return nearest
	end
	table.sort(candidates, function(a, b)
		local da = (Vector3.new(a.x, pos.Y, a.z) - pos).Magnitude
		local db = (Vector3.new(b.x, pos.Y, b.z) - pos).Magnitude
		return da < db
	end)
	return candidates[math.random(1, math.min(3, #candidates))]
end

local function squadLeader(c: Combatant): Combatant?
	local squad = Squads.of(c)
	if not squad then
		return nil
	end
	for _, m in squad.members do
		if m.inMatch and Combatants.isStanding(m) and not S.DropShip.isAboard(m) then
			return m
		end
	end
	return nil
end

local function roam(c: Combatant, brain: Brain, t: number, pos: Vector3)
	local humanoid = c.humanoid :: Humanoid
	setAim(brain, humanoid, nil)
	brain.shooting = false
	humanoid.WalkSpeed = 18 * c.speedMult

	local leader = squadLeader(c)
	if leader and leader ~= c then
		local lpos = Combatants.position(leader)
		if lpos then
			local index = 1
			local squad = Squads.of(c)
			if squad then
				index = table.find(squad.members, c) or 1
			end
			local a = index * 2.1
			local spot = lpos + Vector3.new(math.cos(a) * 7, 0, math.sin(a) * 7)
			if (lpos - pos).Magnitude > 16 then
				moveTo(c, brain, spot, t)
			else
				humanoid:MoveTo(pos)
				S.Loot.openBinNear(pos, 7)
			end
			return
		end
	end

	local escape = ringGoal(pos)
	if escape then
		humanoid.WalkSpeed = 21 * c.speedMult
		moveTo(c, brain, escape, t)
		return
	end

	if not brain.poi or (brain.arrived and t > brain.lingerUntil) then
		brain.poi = pickPOI(brain, pos)
		brain.arrived = false
		brain.wanderGoal = nil
	end
	local poi = brain.poi :: MapLayout.POI
	local center = Vector3.new(poi.x, pos.Y, poi.z)
	if not brain.arrived and (center - pos).Magnitude > poi.radius * 0.6 then
		moveTo(c, brain, center, t)
		return
	end
	if not brain.arrived then
		brain.arrived = true
		brain.lingerUntil = t + 15 + math.random() * 20
	end
	local wander = brain.wanderGoal
	if not wander or t > brain.wanderAt or (Vector3.new(wander.X, pos.Y, wander.Z) - pos).Magnitude < 4 then
		local a = math.random() * math.pi * 2
		local r = math.random() * poi.radius * 0.6
		wander = Vector3.new(poi.x + math.cos(a) * r, pos.Y, poi.z + math.sin(a) * r)
		brain.wanderGoal = wander
		brain.wanderAt = t + 6
	end
	humanoid.WalkSpeed = 13 * c.speedMult
	moveTo(c, brain, wander :: Vector3, t)
	S.Loot.openBinNear(pos, 7)
end

--------------------------------------------------------------------------------
-- Thinking
--------------------------------------------------------------------------------
local function thinkDowned(c: Combatant, _brain: Brain, pos: Vector3)
	local humanoid = c.humanoid
	if not humanoid then
		return
	end
	humanoid.WalkSpeed = Config.DOWNED_SPEED
	local threat: Vector3? = nil
	local threatD = 60
	for _, other in Combatants.inMatch() do
		if other.state == "Alive" and Combatants.isEnemy(c, other) then
			local opos = Combatants.position(other)
			if opos and (opos - pos).Magnitude < threatD then
				threat = opos
				threatD = (opos - pos).Magnitude
			end
		end
	end
	if threat then
		local away = flatUnit(pos - threat) or Vector3.new(1, 0, 0)
		humanoid:MoveTo(pos + away * 8)
		return
	end
	local leader = squadLeader(c)
	local lpos = if leader then Combatants.position(leader) else nil
	if lpos and (lpos - pos).Magnitude > 6 then
		humanoid:MoveTo(lpos)
	else
		humanoid:MoveTo(pos)
	end
end

local function think(c: Combatant, brain: Brain, t: number)
	local root = c.root
	local humanoid = c.humanoid
	local character = c.character
	if not root or not humanoid or not character or not character.Parent or root.Position.Y < -150 then
		-- body fell out of the world
		if c.state ~= "Dead" then
			S.Knockdown.kill(c, c.lastDamager, { source = "fall" })
		end
		return
	end
	local pos = root.Position
	if brain.state == "Downed" then
		thinkDowned(c, brain, pos)
		return
	end

	if not brain.armed and t >= brain.armAt then
		brain.armed = true
		giveLoadout(c)
	end
	local inv = S.Inventory.find(c)
	if inv and inv.using then
		humanoid:MoveTo(pos)
		return
	end

	updateTarget(c, brain, t, pos)
	local target = brain.target
	if target and brain.armed then
		fight(c, brain, target, t, pos)
		return
	end
	local mate = downedMate(c, pos)
	if mate then
		revive(c, brain, mate, t, pos)
		return
	end
	if brain.armed and not target and t - brain.lastSeenAt > 4 and tryHeal(c, brain, t) then
		humanoid:MoveTo(pos)
		return
	end
	roam(c, brain, t, pos)
end

--------------------------------------------------------------------------------
-- Events from other services
--------------------------------------------------------------------------------
function Bots.onDamaged(bot: Combatant, attacker: Combatant)
	local brain = brainOf(bot)
	if not brain or brain.state ~= "Roam" or not Combatants.isEnemy(bot, attacker) then
		return
	end
	local t = os.clock()
	local current = brain.target
	if not current or not brain.targetVisible or current.state == "Downed" then
		brain.target = attacker
		brain.targetVisible = false
		brain.lastSeenAt = t
		brain.lastSeenPos = Combatants.position(attacker)
		brain.firstSeenAt = t - Config.BOT_REACTION * 0.4
		-- turn toward the shooter so the next think can see them
		local root = bot.root
		local apos = Combatants.position(attacker)
		if root and apos then
			setAim(brain, bot.humanoid, apos - root.Position)
		end
	end
	if not brain.armed then
		brain.armAt = math.min(brain.armAt, t + 0.8)
	end
	shareTarget(bot, attacker, t)
end

function Bots.onDowned(bot: Combatant)
	local brain = brainOf(bot)
	if not brain then
		return
	end
	brain.state = "Downed"
	brain.shooting = false
	brain.target = nil
	brain.path = nil
	setAim(brain, bot.humanoid, nil)
end

function Bots.onRevived(bot: Combatant)
	local brain = brainOf(bot)
	if not brain then
		return
	end
	brain.state = "Roam"
	brain.nextThink = 0
end

function Bots.onDeath(bot: Combatant)
	local brain = brainOf(bot)
	if not brain then
		return
	end
	brain.state = "Dead"
	brain.shooting = false
	brain.target = nil
	Rig.stop(brain.animator)
	brain.animator = nil
end

function Bots.clear()
	for _, c in bots do
		local brain = brainOf(c)
		if brain then
			Rig.stop(brain.animator)
		end
		local character = c.character
		Combatants.remove(c)
		if character then
			character:Destroy()
		end
		S.Inventory.remove(c)
		S.Weapons.forget(c)
		S.Abilities.forget(c)
		S.DropShip.forget(c)
	end
	table.clear(bots)
end

function Bots.init(services)
	S = services
end

function Bots.start()
	local ids = {}
	for _, def in Legends.list do
		table.insert(ids, def.id)
	end
	task.spawn(Rig.preload, ids)
	RunService.Heartbeat:Connect(function(dt)
		local t = os.clock()
		for _, c in bots do
			local brain = brainOf(c)
			if not brain then
				continue
			end
			if brain.state == "Drop" then
				local ok, err = pcall(stepDrop, c, brain, dt)
				if not ok then
					warn("[Bots] drop error:", err)
					brain.state = "Roam"
				end
			elseif brain.state == "Roam" or brain.state == "Downed" then
				if t >= brain.nextThink then
					brain.nextThink = t + (if brain.state == "Downed" then 0.4 else 0.2) + math.random() * 0.05
					local ok, err = pcall(think, c, brain, t)
					if not ok then
						warn("[Bots] think error:", err)
					end
				end
				if brain.state == "Roam" and brain.shooting then
					local ok, err = pcall(shoot, c, brain, t)
					if not ok then
						warn("[Bots] shoot error:", err)
						brain.shooting = false
					end
				end
			end
		end
	end)
end

return Bots
