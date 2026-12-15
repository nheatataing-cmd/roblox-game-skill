--!strict
-- Legend abilities: tactical cooldowns, ultimate charge and every deployable
-- (walls, drones, pylons, domes, pads).
--
-- Movement abilities (dash, jet burst) are validated here and then performed
-- by the owning client, because clients own their character's physics.

local RunService = game:GetService("RunService")

local Combatants = require(script.Parent.Combatants)
local World = require(script.Parent.World)
local Fx = require(script.Parent.Fx)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Net = require(Shared.Net)
local Validate = require(Shared.Util.Validate)
local RateLimiter = require(Shared.Util.RateLimiter)
local Legends = require(Shared.Defs.Legends)

type Combatant = Combatants.Combatant

export type Deployable = {
	id: string,
	kind: string,
	model: Model,
	owner: Combatant,
	squadId: number,
	health: number,
	maxHealth: number,
	expiresAt: number,
	radius: number,
	position: Vector3,
	nextTick: number,
}

type Aim = { origin: Vector3, dir: Vector3, point: Vector3? }

local Abilities = {}
local S: any

local deployables: { [string]: Deployable } = {}
local deadeye: { [Combatant]: number } = {}
local lastMark: { [Combatant]: { [Combatant]: number } } = {}
local padCooldown: { [Model]: number } = {}
local nextId = 0
local abilityRemote: RemoteEvent
local revealRemote: RemoteEvent
local hitRemote: RemoteEvent
local limiter = RateLimiter.new(4, 6)

-- Abilities recharge faster in the lobby so people can try them.
local LOBBY_RATE = 6

local function now(): number
	return workspace:GetServerTimeNow()
end

local function rate(c: Combatant): number
	return if c.inMatch then 1 else LOBBY_RATE
end

local function tell(c: Combatant, abilityId: string, data: { [string]: any }?)
	if c.player and c.player.Parent then
		abilityRemote:FireClient(c.player, abilityId, data or {})
	end
end

local function flat(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude < 1e-3 then
		return Vector3.new(0, 0, -1)
	end
	return f.Unit
end

-- Who a combatant's abilities can affect: enemies in a match, dummies in the lobby.
local function isFoe(c: Combatant, other: Combatant): boolean
	if other.state == "Dead" or other == c then
		return false
	end
	if c.inMatch then
		return other.inMatch and Combatants.isEnemy(c, other)
	end
	return other.isDummy
end

local function isAlly(c: Combatant, other: Combatant): boolean
	if other.state == "Dead" then
		return false
	end
	if other == c then
		return true
	end
	return c.inMatch and other.inMatch and c.squadId ~= 0 and c.squadId == other.squadId
end

local function squadPlayers(c: Combatant): { Player }
	if c.inMatch and c.squadId ~= 0 then
		return S.Squads.playersOf(c.squadId)
	end
	return if c.player then { c.player } else {}
end

function Abilities.reveal(players: { Player }, targets: { Model }, duration: number, kind: string)
	if #targets == 0 then
		return
	end
	for _, player in players do
		revealRemote:FireClient(player, { targets = targets, duration = duration, kind = kind })
	end
end

-- Ground point along the aim, clamped to maxRange from the user.
local function aimedGround(c: Combatant, aim: Aim, maxRange: number): Vector3?
	local root = c.root
	if not root then
		return nil
	end
	local target = aim.point
	if not target then
		local params = World.losParams(if c.character then { c.character } else nil)
		local hit = workspace:Raycast(aim.origin, aim.dir * maxRange, params)
		target = if hit then hit.Position else aim.origin + aim.dir * maxRange
	end
	local t = target :: Vector3
	local offset = Vector3.new(t.X - root.Position.X, 0, t.Z - root.Position.Z)
	if offset.Magnitude > maxRange then
		offset = offset.Unit * maxRange
	end
	local x, z = root.Position.X + offset.X, root.Position.Z + offset.Z
	return World.groundAt(x, z, math.max(t.Y, root.Position.Y) + 6)
end

--------------------------------------------------------------------------------
-- Deployables
--------------------------------------------------------------------------------
local function dpart(model: Model, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	if shape then
		p.Shape = shape
	end
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = model
	return p
end

local function register(kind: string, owner: Combatant, model: Model, position: Vector3, health: number, duration: number, radius: number): Deployable
	nextId += 1
	local id = "D" .. nextId
	model:SetAttribute("DeployableId", id)
	model:SetAttribute("Kind", kind)
	model:SetAttribute("SquadId", owner.squadId)
	model:SetAttribute("Health", health)
	model:SetAttribute("MaxHealth", health)
	model:SetAttribute("ExpiresAt", now() + duration)
	model:SetAttribute("Radius", radius)
	model.Parent = World.deployables
	local d: Deployable = {
		id = id,
		kind = kind,
		model = model,
		owner = owner,
		squadId = owner.squadId,
		health = health,
		maxHealth = health,
		expiresAt = now() + duration,
		radius = radius,
		position = position,
		nextTick = 0,
	}
	deployables[id] = d
	return d
end

local function destroyDeployable(d: Deployable, broken: boolean)
	deployables[d.id] = nil
	padCooldown[d.model] = nil
	if broken then
		Fx.emit("deployBreak", { pos = d.position, kind = d.kind }, d.position, 500)
	end
	d.model:Destroy()
end

local function findDeployable(inst: Instance): Deployable?
	local current: Instance? = inst
	while current and current ~= workspace do
		local id = current:GetAttribute("DeployableId")
		if type(id) == "string" then
			return deployables[id]
		end
		current = current.Parent
	end
	return nil
end

-- Bullets that hit a deployable. Allies can't damage their own team's gear.
function Abilities.damageDeployable(part: Instance, amount: number, attacker: Combatant, position: Vector3?)
	local d = findDeployable(part)
	if not d or d.health == math.huge then
		return
	end
	if attacker.inMatch and attacker.squadId ~= 0 and attacker.squadId == d.squadId then
		return
	end
	if attacker == d.owner then
		return
	end
	d.health -= amount
	d.model:SetAttribute("Health", math.max(0, d.health))
	if attacker.player then
		hitRemote:FireClient(attacker.player, {
			pos = position or d.position,
			damage = math.floor(amount + 0.5),
			shield = false,
			armor = 0,
			head = false,
			deployable = true,
			kill = d.health <= 0,
		})
	end
	if d.health <= 0 then
		destroyDeployable(d, true)
	end
end

-- True if a dome wall sits between a and b (one end inside, one outside).
function Abilities.domeBlocks(a: Vector3, b: Vector3): boolean
	for _, d in deployables do
		if d.kind == "dome" then
			local insideA = (a - d.position).Magnitude < d.radius
			local insideB = (b - d.position).Magnitude < d.radius
			if insideA ~= insideB then
				return true
			end
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- Tacticals
--------------------------------------------------------------------------------
local tacticals: { [string]: (Combatant, Aim) -> boolean } = {}
local ultimates: { [string]: (Combatant, Aim) -> boolean } = {}

tacticals.arc_dash = function(c: Combatant, _aim: Aim): boolean
	tell(c, "arc_dash")
	Fx.emit("ability", { kind = "arc_dash", char = c.character }, Combatants.position(c), 300)
	return true
end

tacticals.jet_burst = function(c: Combatant, _aim: Aim): boolean
	tell(c, "jet_burst")
	Fx.emit("ability", { kind = "jet_burst", char = c.character }, Combatants.position(c), 400)
	return true
end

tacticals.sonar_pulse = function(c: Combatant, aim: Aim): boolean
	local origin = Combatants.headPosition(c)
	if not origin then
		return false
	end
	local dir = flat(aim.dir)
	local range = 90
	local cosLimit = math.cos(math.rad(55))
	local found: { Model } = {}
	for _, other in Combatants.all() do
		local character = other.character
		if character and isFoe(c, other) then
			local pos = Combatants.position(other)
			if pos then
				local offset = pos - origin
				local f = Vector3.new(offset.X, 0, offset.Z)
				if offset.Magnitude <= range and (f.Magnitude < 3 or f.Unit:Dot(dir) >= cosLimit) then
					table.insert(found, character)
					if other.player then
						S.Match.notify(other.player, "You were scanned!", "warn")
					end
				end
			end
		end
	end
	Abilities.reveal(squadPlayers(c), found, 4, "sonar")
	Fx.emit("ability", { kind = "sonar", origin = origin, dir = dir, range = range }, origin, 500)
	if c.player then
		S.Match.notify(c.player, if #found > 0 then `Sonar: {#found} target{if #found == 1 then "" else "s"} found` else "Sonar: nothing", "info")
	end
	return true
end

tacticals.heal_drone = function(c: Combatant, _aim: Aim): boolean
	local root = c.root
	if not root then
		return false
	end
	local pos = root.Position + flat(root.CFrame.LookVector) * 3 + Vector3.new(0, 3.5, 0)
	local model = Instance.new("Model")
	model.Name = "HealDrone"
	local body = dpart(model, "Body", Vector3.new(1.6, 1.6, 1.6), CFrame.new(pos), Color3.fromRGB(230, 235, 240), Enum.Material.SmoothPlastic, Enum.PartType.Ball)
	body.CanCollide = false
	local ring = dpart(model, "Ring", Vector3.new(0.3, 3, 3), CFrame.new(pos) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(70, 220, 120), Enum.Material.Neon, Enum.PartType.Cylinder)
	ring.CanCollide = false
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(70, 220, 120)
	light.Range = 12
	light.Parent = body
	model.PrimaryPart = body
	register("heal_drone", c, model, pos, 120, 15, 12)
	return true
end

tacticals.barricade = function(c: Combatant, _aim: Aim): boolean
	local root = c.root
	if not root then
		return false
	end
	local forward = flat(root.CFrame.LookVector)
	local spot = root.Position + forward * 5
	local ground = World.groundAt(spot.X, spot.Z, root.Position.Y + 3)
	if not ground then
		return false
	end
	local cf = CFrame.lookAt(ground, ground + forward)
	local model = Instance.new("Model")
	model.Name = "Barricade"
	local wall = dpart(model, "Wall", Vector3.new(10, 6.5, 0.8), cf * CFrame.new(0, 3.25, 0), Color3.fromRGB(80, 84, 92), Enum.Material.DiamondPlate)
	dpart(model, "Stripe", Vector3.new(10.05, 0.4, 0.85), cf * CFrame.new(0, 5.6, 0), Color3.fromRGB(255, 140, 40), Enum.Material.Neon).CanCollide = false
	dpart(model, "Foot", Vector3.new(10, 0.5, 2), cf * CFrame.new(0, 0.25, 0), Color3.fromRGB(50, 52, 58), Enum.Material.Metal)
	model.PrimaryPart = wall
	register("barricade", c, model, ground + Vector3.new(0, 3, 0), 250, 25, 0)
	Fx.emit("ability", { kind = "barricade", pos = ground }, ground, 400)
	return true
end

--------------------------------------------------------------------------------
-- Ultimates
--------------------------------------------------------------------------------
ultimates.storm_pylon = function(c: Combatant, aim: Aim): boolean
	local ground = aimedGround(c, aim, 30)
	if not ground then
		return false
	end
	local model = Instance.new("Model")
	model.Name = "StormPylon"
	local base = dpart(model, "Base", Vector3.new(3, 1, 3), CFrame.new(ground + Vector3.new(0, 0.5, 0)), Color3.fromRGB(50, 54, 62), Enum.Material.Metal)
	dpart(model, "Pole", Vector3.new(8, 0.9, 0.9), CFrame.new(ground + Vector3.new(0, 4.5, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(70, 74, 84), Enum.Material.Metal, Enum.PartType.Cylinder)
	local core = dpart(model, "Core", Vector3.new(2, 2, 2), CFrame.new(ground + Vector3.new(0, 9, 0)), Color3.fromRGB(40, 200, 255), Enum.Material.Neon, Enum.PartType.Ball)
	core.CanCollide = false
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(40, 200, 255)
	light.Range = 24
	light.Brightness = 2
	light.Parent = core
	model.PrimaryPart = base
	register("pylon", c, model, ground + Vector3.new(0, 9, 0), 300, 10, 24)
	return true
end

ultimates.deadeye = function(c: Combatant, _aim: Aim): boolean
	local until_ = now() + 12
	deadeye[c] = until_
	c.speedMult = 1.15
	c.speedMultUntil = until_
	Combatants.sync(c)
	tell(c, "deadeye", { duration = 12 })
	return true
end

ultimates.supply_drop = function(c: Combatant, aim: Aim): boolean
	local ground = aimedGround(c, aim, 60)
	if not ground then
		return false
	end
	local landsAt = now() + 6
	Fx.emit("ability", { kind = "supply_marker", pos = ground, landsAt = landsAt }, ground, 2000)
	task.delay(6, function()
		S.Loot.dropCarePackage(ground)
		Fx.emit("ability", { kind = "supply_land", pos = ground }, ground, 2000)
	end)
	return true
end

ultimates.aegis_dome = function(c: Combatant, _aim: Aim): boolean
	local root = c.root
	if not root then
		return false
	end
	local ground = World.groundAt(root.Position.X, root.Position.Z, root.Position.Y + 3) or (root.Position - Vector3.new(0, 3, 0))
	local radius = 16
	local model = Instance.new("Model")
	model.Name = "AegisDome"
	local shell = dpart(model, "Shell", Vector3.new(radius * 2, radius * 2, radius * 2), CFrame.new(ground), Color3.fromRGB(120, 190, 255), Enum.Material.ForceField, Enum.PartType.Ball)
	shell.CanCollide = false
	shell.CanQuery = false
	shell.CanTouch = false
	shell.CastShadow = false
	shell.Transparency = 0.2
	local base = dpart(model, "Base", Vector3.new(0.4, radius * 2, radius * 2), CFrame.new(ground + Vector3.new(0, 0.2, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(255, 140, 40), Enum.Material.Neon, Enum.PartType.Cylinder)
	base.CanCollide = false
	base.CanQuery = false
	base.Transparency = 0.6
	model.PrimaryPart = shell
	register("dome", c, model, ground, math.huge, 14, radius)
	return true
end

ultimates.launch_pad = function(c: Combatant, _aim: Aim): boolean
	local root = c.root
	if not root then
		return false
	end
	local forward = flat(root.CFrame.LookVector)
	local spot = root.Position + forward * 5
	local ground = World.groundAt(spot.X, spot.Z, root.Position.Y + 3)
	if not ground then
		return false
	end
	local model = Instance.new("Model")
	model.Name = "LaunchPad"
	local pad = dpart(model, "Pad", Vector3.new(6, 0.6, 6), CFrame.new(ground + Vector3.new(0, 0.3, 0)), Color3.fromRGB(60, 60, 66), Enum.Material.DiamondPlate)
	local glow = dpart(model, "Glow", Vector3.new(5, 0.2, 5), CFrame.new(ground + Vector3.new(0, 0.7, 0)), Color3.fromRGB(255, 214, 60), Enum.Material.Neon)
	glow.CanCollide = false
	local trigger = dpart(model, "Trigger", Vector3.new(6, 4, 6), CFrame.new(ground + Vector3.new(0, 2.5, 0)), Color3.new(1, 1, 1), Enum.Material.SmoothPlastic)
	trigger.Transparency = 1
	trigger.CanCollide = false
	trigger.CanQuery = false
	trigger.CanTouch = true
	model.PrimaryPart = pad
	local d = register("launch_pad", c, model, ground, 200, 30, 0)
	trigger.Touched:Connect(function(hit)
		local other = Combatants.fromInstance(hit)
		if not other or not Combatants.isStanding(other) or not deployables[d.id] then
			return
		end
		local key = other.character :: Model
		local t = os.clock()
		if (padCooldown[key] or 0) > t then
			return
		end
		padCooldown[key] = t + 2
		S.DropShip.redeploy(other, "pad")
	end)
	return true
end

--------------------------------------------------------------------------------
-- Activation
--------------------------------------------------------------------------------
function Abilities.use(c: Combatant, slot: string, aim: Aim): boolean
	if not Combatants.isStanding(c) or S.DropShip.isAboard(c) then
		return false
	end
	local legend = Legends.get(c.legendId)
	if not legend then
		return false
	end
	if slot == "tactical" then
		if now() < c.tacticalReadyAt then
			return false
		end
		local fn = tacticals[legend.tactical.id]
		if not fn or not fn(c, aim) then
			return false
		end
		c.tacticalReadyAt = now() + legend.tactical.cooldown / rate(c)
		Combatants.sync(c)
		return true
	elseif slot == "ultimate" then
		if c.ultCharge < 0.999 then
			return false
		end
		local fn = ultimates[legend.ultimate.id]
		if not fn or not fn(c, aim) then
			return false
		end
		c.ultCharge = 0
		Combatants.sync(c)
		if c.player then
			S.Match.notify(c.player, legend.ultimate.name .. "!", "good")
		end
		return true
	end
	return false
end

-- Hex's passive: enemies you hurt stay highlighted for a moment.
function Abilities.onDamageDealt(attacker: Combatant, victim: Combatant)
	if attacker.legendId ~= "hex" or not attacker.player or not victim.character then
		return
	end
	local marks = lastMark[attacker]
	if not marks then
		marks = {}
		lastMark[attacker] = marks
	end
	local t = os.clock()
	if (marks[victim] or 0) > t then
		return
	end
	marks[victim] = t + 0.5
	Abilities.reveal({ attacker.player }, { victim.character }, 3, "mark")
end

--------------------------------------------------------------------------------
-- Ticking
--------------------------------------------------------------------------------
local function tickDeployable(d: Deployable, t: number)
	if d.kind == "heal_drone" then
		if t < d.nextTick then
			return
		end
		d.nextTick = t + 0.5
		for _, other in Combatants.all() do
			if isAlly(d.owner, other) and other.state == "Alive" then
				local pos = Combatants.position(other)
				if pos and (pos - d.position).Magnitude <= d.radius then
					local healed = S.Damage.heal(other, 2.5)
					if healed > 0 then
						Combatants.sync(other)
					end
				end
			end
		end
	elseif d.kind == "pylon" then
		if t < d.nextTick then
			return
		end
		d.nextTick = t + 0.5
		for _, other in Combatants.all() do
			if isFoe(d.owner, other) then
				local pos = Combatants.position(other)
				if pos and (pos - d.position).Magnitude <= d.radius then
					local exclude: { Instance } = { d.model }
					if other.character then
						table.insert(exclude, other.character)
					end
					if World.hasLineOfSight(d.position, pos, exclude) then
						S.Damage.apply(d.owner, other, 4, {
							source = "ability",
							position = pos,
							fromPosition = d.position,
						})
						other.speedMult = 0.7
						other.speedMultUntil = now() + 1
						Combatants.sync(other)
						Fx.emit("zap", { from = d.position, to = pos }, d.position, 500)
					end
				end
			end
		end
	end
end

local function tickDeadeye(t: number)
	for c, untilTime in deadeye do
		if t >= untilTime or not Combatants.isStanding(c) or not c.player then
			deadeye[c] = nil
			continue
		end
		local origin = Combatants.position(c)
		if not origin then
			continue
		end
		local found: { Model } = {}
		for _, other in Combatants.all() do
			if other.character and isFoe(c, other) then
				local pos = Combatants.position(other)
				if pos and (pos - origin).Magnitude <= 140 then
					table.insert(found, other.character)
				end
			end
		end
		Abilities.reveal({ c.player }, found, 1.2, "deadeye")
	end
end

local function tickCharge(dt: number)
	local t = now()
	for _, c in Combatants.all() do
		if c.isDummy then
			continue
		end
		local changed = false
		if c.state == "Alive" and c.ultCharge < 1 and c.character and not S.DropShip.isAboard(c) then
			local legend = Legends.get(c.legendId)
			if legend then
				c.ultCharge = math.min(1, c.ultCharge + dt / legend.ultimate.cooldown * rate(c))
				changed = true
			end
		end
		if c.speedMultUntil > 0 and t >= c.speedMultUntil then
			c.speedMult = 1
			c.speedMultUntil = 0
			changed = true
		end
		if changed then
			Combatants.sync(c)
		end
	end
end

function Abilities.reset()
	for _, d in deployables do
		d.model:Destroy()
	end
	table.clear(deployables)
	table.clear(deadeye)
	table.clear(lastMark)
	table.clear(padCooldown)
end

function Abilities.forget(c: Combatant)
	deadeye[c] = nil
	lastMark[c] = nil
end

function Abilities.init(services)
	S = services
	abilityRemote = Net.event("AbilityEvent")
	revealRemote = Net.event("Reveal")
	hitRemote = Net.event("HitConfirm")

	Net.event("UseAbility").OnServerEvent:Connect(function(player, slot, origin, dir, point)
		if not limiter:Check(player) then
			return
		end
		if slot ~= "tactical" and slot ~= "ultimate" then
			return
		end
		if not Validate.vector3(origin, 100000) or not Validate.direction(dir) then
			return
		end
		if point ~= nil and not Validate.vector3(point, 100000) then
			return
		end
		local c = Combatants.getByPlayer(player)
		if not c then
			return
		end
		local head = Combatants.headPosition(c)
		if not head or (head - origin).Magnitude > 12 then
			return
		end
		Abilities.use(c, slot, { origin = origin, dir = (dir :: Vector3).Unit, point = point })
	end)
end

function Abilities.start()
	local chargeAcc = 0
	local deployAcc = 0
	RunService.Heartbeat:Connect(function(dt)
		chargeAcc += dt
		deployAcc += dt
		if deployAcc >= 0.1 then
			deployAcc = 0
			local t = now()
			for _, d in deployables do
				if t >= d.expiresAt then
					destroyDeployable(d, false)
				else
					tickDeployable(d, t)
				end
			end
		end
		if chargeAcc >= 0.5 then
			tickCharge(chargeAcc)
			tickDeadeye(now())
			chargeAcc = 0
		end
	end)
end

return Abilities
