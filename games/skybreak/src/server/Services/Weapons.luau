--!strict
-- Server side of combat: validates client shots and applies their damage,
-- runs reloads, melee and grenades, fires for bots, and builds the weapon
-- model each character holds.
--
-- Clients raycast their own shots (so hits feel instant) and report what they
-- hit. The server checks every claim it can: fire rate, ammo, where the shot
-- came from, range, that the hit point is near the part it claims to hit, and
-- that no wall sits in between.

local Combatants = require(script.Parent.Combatants)
local World = require(script.Parent.World)
local Fx = require(script.Parent.Fx)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Net = require(Shared.Net)
local Validate = require(Shared.Util.Validate)
local RateLimiter = require(Shared.Util.RateLimiter)
local WeaponDefs = require(Shared.Defs.Weapons)
local Rarity = require(Shared.Defs.Rarity)
local DamageMath = require(Shared.Logic.DamageMath)
local InventoryMath = require(Shared.Logic.InventoryMath)

type Combatant = Combatants.Combatant
type WeaponDef = WeaponDefs.WeaponDef

local Weapons = {}
local S: any

local fireLimiter = RateLimiter.new(30, 45) -- packets per second, not bullets
local miscLimiter = RateLimiter.new(6, 10)

local budgets: { [Combatant]: { credit: number, at: number, weapon: string } } = {}
local meleeReady: { [Combatant]: number } = {}
local grenadeReady: { [Combatant]: number } = {}

local MAX_ORIGIN_ERROR = 10 -- studs between reported muzzle and server head
local HIT_TOLERANCE = 10 -- extra studs a hit point may sit from its part (lag)
local MELEE = { range = 7, damage = 30, cooldown = 0.9 }
local GRENADE = { damage = 90, radius = 16, fuse = 2.2, speed = 95, cooldown = 1.0 }

local function now(): number
	return workspace:GetServerTimeNow()
end

-- Fire rate check that tolerates network jitter: shots earn credit over time
-- and each shot spends one.
local function consumeShot(c: Combatant, def: WeaponDef): boolean
	local t = os.clock()
	local interval = WeaponDefs.fireInterval(def)
	local b = budgets[c]
	if not b or b.weapon ~= def.id then
		b = { credit = 1.5, at = t, weapon = def.id }
		budgets[c] = b
	end
	b.credit = math.min(2.5, b.credit + (t - b.at) / interval)
	b.at = t
	if b.credit < 0.85 then
		return false
	end
	b.credit -= 1
	return true
end

--------------------------------------------------------------------------------
-- Held weapon models
--------------------------------------------------------------------------------
local function gunPart(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function weld(a: BasePart, b: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = a
	w.Part1 = b
	w.Parent = b
end

-- A Tool so the stock character animations raise the arm and hold it.
local function buildTool(def: WeaponDef, rarity: number): Tool
	local tool = Instance.new("Tool")
	tool.Name = def.name
	tool.CanBeDropped = false
	tool.RequiresHandle = true
	tool.ManualActivationOnly = true
	tool:SetAttribute("WeaponId", def.id)
	tool:SetAttribute("Rarity", rarity)
	local len = def.length
	local dark = Color3.fromRGB(28, 30, 34)
	local handle = gunPart(tool, "Handle", Vector3.new(0.32, 0.45, len), CFrame.new(), def.bodyColor, Enum.Material.Metal)
	local barrelLen = len * 0.45
	local barrel = gunPart(tool, "Barrel", Vector3.new(0.18, 0.18, barrelLen), CFrame.new(0, 0.08, -len / 2 - barrelLen / 2), dark, Enum.Material.Metal)
	weld(handle, barrel)
	local stripe = gunPart(tool, "Accent", Vector3.new(0.34, 0.1, len * 0.6), CFrame.new(0, 0.2, -len * 0.05), def.accentColor, Enum.Material.Neon)
	weld(handle, stripe)
	local mag = gunPart(tool, "Mag", Vector3.new(0.22, 0.5, 0.32), CFrame.new(0, -0.42, -len * 0.12), dark, Enum.Material.Metal)
	weld(handle, mag)
	local stock = gunPart(tool, "Stock", Vector3.new(0.26, 0.4, len * 0.3), CFrame.new(0, -0.05, len / 2 + len * 0.15), dark, Enum.Material.Metal)
	weld(handle, stock)
	if rarity > 0 then
		local gem = gunPart(tool, "RarityGem", Vector3.new(0.34, 0.14, 0.14), CFrame.new(0, 0.2, len * 0.35), Rarity.color(rarity), Enum.Material.Neon)
		weld(handle, gem)
	end
	if def.scope then
		local scope = gunPart(tool, "Scope", Vector3.new(0.22, 0.22, len * 0.45), CFrame.new(0, 0.36, -len * 0.05), dark, Enum.Material.Metal)
		weld(handle, scope)
	end
	local muzzle = Instance.new("Attachment")
	muzzle.Name = "Muzzle"
	muzzle.Position = Vector3.new(0, 0.08, -len / 2 - barrelLen)
	muzzle.Parent = handle
	-- grip near the back so the barrel points forward from the hand
	tool.Grip = CFrame.new(0, -0.05, len * 0.25)
	return tool
end

-- A static copy of a weapon for display (lobby racks).
function Weapons.displayModel(weaponId: string, rarity: number): Model?
	local def = WeaponDefs.get(weaponId)
	if not def then
		return nil
	end
	local tool = buildTool(def, rarity)
	local model = Instance.new("Model")
	model.Name = def.name
	for _, child in tool:GetChildren() do
		if child:IsA("BasePart") then
			child.Anchored = true
			child.Parent = model
		end
	end
	tool:Destroy()
	model.PrimaryPart = model:FindFirstChild("Handle") :: BasePart?
	return model
end

-- Puts the equipped weapon in the character's hand (or nothing when downed).
function Weapons.refreshHeld(c: Combatant)
	local character = c.character
	if not character then
		return
	end
	for _, child in character:GetChildren() do
		if child:IsA("Tool") then
			child:Destroy()
		end
	end
	if c.state ~= "Alive" then
		return
	end
	local humanoid = c.humanoid
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	local inv = S.Inventory.find(c)
	if not inv then
		return
	end
	local slot, def = S.Inventory.equippedWeapon(inv)
	if not slot or not def then
		return
	end
	buildTool(def, slot.rarity).Parent = character
end

-- Muzzle position of the held weapon, else the head.
function Weapons.muzzle(c: Combatant): Vector3?
	local character = c.character
	if character then
		local tool = character:FindFirstChildOfClass("Tool")
		local handle = tool and tool:FindFirstChild("Handle")
		local att = handle and handle:FindFirstChild("Muzzle")
		if att and att:IsA("Attachment") then
			return att.WorldPosition
		end
	end
	return Combatants.headPosition(c)
end

--------------------------------------------------------------------------------
-- Reloading
--------------------------------------------------------------------------------
function Weapons.reload(c: Combatant): boolean
	local inv = S.Inventory.get(c)
	local slot, def = S.Inventory.equippedWeapon(inv)
	if not slot or not def or inv.reloading or inv.using then
		return false
	end
	local size = WeaponDefs.magSize(def, slot.rarity)
	if slot.mag >= size then
		return false
	end
	if S.Inventory.ammoCount(inv, def.ammo) <= 0 then
		if c.player then
			S.Match.notify(c.player, "No ammo for this weapon", "warn")
		end
		return false
	end
	inv.token += 1
	local token = inv.token
	local duration = WeaponDefs.reloadTime(def, slot.rarity)
	if slot.mag == 0 then
		duration *= 1.15 -- empty reloads take longer
	end
	local slotIndex = inv.equipped
	inv.reloading = { slot = slotIndex, endsAt = now() + duration, token = token }
	S.Inventory.push(c)
	Fx.emit("reload", { char = c.character }, Combatants.position(c), 150, c.player)
	task.delay(duration, function()
		local r = inv.reloading
		if not r or r.token ~= token then
			return
		end
		inv.reloading = nil
		local w = inv.weapons[slotIndex]
		if w == slot then
			local need = size - w.mag
			local take = if inv.infiniteAmmo then need else math.min(need, inv.items[def.ammo] or 0)
			if not inv.infiniteAmmo then
				InventoryMath.remove(inv.items, def.ammo, take)
			end
			w.mag += take
		end
		S.Inventory.push(c)
	end)
	return true
end

--------------------------------------------------------------------------------
-- Player shots
--------------------------------------------------------------------------------
local function plausibleHit(part: BasePart, point: Vector3): boolean
	return (part.Position - point).Magnitude <= part.Size.Magnitude * 0.5 + HIT_TOLERANCE
end

local function clearShot(shooter: Combatant, victim: Combatant, origin: Vector3, point: Vector3): boolean
	local exclude: { Instance } = {}
	if shooter.character then
		table.insert(exclude, shooter.character)
	end
	if victim.character then
		table.insert(exclude, victim.character)
	end
	if not World.hasLineOfSight(origin, point, exclude) then
		return false
	end
	return not S.Abilities.domeBlocks(origin, point)
end

type Pending = { damage: number, head: boolean, pos: Vector3 }

local function onFire(player: Player, origin: any, pellets: any)
	if not fireLimiter:Check(player) then
		return
	end
	local c = Combatants.getByPlayer(player)
	if not c or not Combatants.isStanding(c) then
		return
	end
	if not Validate.vector3(origin, 100000) or type(pellets) ~= "table" then
		return
	end
	local inv = S.Inventory.get(c)
	local slot, def = S.Inventory.equippedWeapon(inv)
	if not slot or not def then
		return
	end
	if inv.reloading or inv.using or slot.mag <= 0 then
		-- client and server disagree; resend the truth
		S.Inventory.push(c)
		return
	end
	local count = #pellets
	if count == 0 or count > def.pellets then
		return
	end
	if not consumeShot(c, def) then
		return
	end
	local head = Combatants.headPosition(c)
	if not head or (head - origin).Magnitude > MAX_ORIGIN_ERROR then
		return
	end
	slot.mag -= 1

	local endpoints: { Vector3 } = {}
	local pending: { [Combatant]: Pending } = {}
	for _, pellet in pellets do
		if type(pellet) ~= "table" then
			continue
		end
		local d = pellet.d
		if not Validate.direction(d) then
			continue
		end
		local dir = (d :: Vector3).Unit
		local p = pellet.p
		local h = pellet.h
		local hitPos: Vector3? = nil
		if Validate.vector3(p, 100000) and ((p :: Vector3) - origin).Magnitude <= def.range + 10 then
			hitPos = p
		end
		table.insert(endpoints, hitPos or (origin + dir * def.range))
		if not hitPos or typeof(h) ~= "Instance" then
			continue
		end
		local part = h :: Instance
		if not part:IsA("BasePart") or not part:IsDescendantOf(workspace) then
			continue
		end
		local hp = hitPos :: Vector3
		local toHit = hp - origin
		local dist = toHit.Magnitude
		-- the hit point has to sit on the line the client says it fired along
		if dist > 0.5 and toHit.Unit:Dot(dir) < 0.995 then
			continue
		end
		local victim = Combatants.fromInstance(part)
		if victim then
			if victim ~= c and plausibleHit(part :: BasePart, hp) and clearShot(c, victim, origin, hp) then
				local zone = DamageMath.zoneFromPartName(part.Name)
				local dmg = DamageMath.bulletDamage(def, dist, zone)
				local acc = pending[victim]
				if acc then
					acc.damage += dmg
					acc.head = acc.head or zone == "head"
				else
					pending[victim] = { damage = dmg, head = zone == "head", pos = hp }
				end
			end
		elseif World.hasLineOfSight(origin, hp, { part }) then
			S.Abilities.damageDeployable(part, DamageMath.bulletDamage(def, dist, "body"), c, hp)
		end
	end

	Fx.shot(player, c.character, def.id, origin, endpoints)
	for victim, acc in pending do
		S.Damage.apply(c, victim, acc.damage, {
			source = "bullet",
			weapon = def.id,
			zone = if acc.head then "head" else "body",
			position = acc.pos,
			fromPosition = origin,
		})
	end
	if slot.mag == 0 then
		S.Inventory.push(c)
	end
end

--------------------------------------------------------------------------------
-- Bot shots (server simulated, chance based)
--------------------------------------------------------------------------------
local function aimPart(target: Combatant): BasePart?
	local character = target.character
	if not character then
		return nil
	end
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso") or character:FindFirstChild("HumanoidRootPart")
	if torso and torso:IsA("BasePart") then
		return torso
	end
	return nil
end

local function randomOffset(scale: number): Vector3
	return Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 2 * scale
end

-- Returns true if a shot was fired.
function Weapons.botFire(c: Combatant, target: Combatant, accuracy: number): boolean
	if not Combatants.isStanding(c) then
		return false
	end
	local inv = S.Inventory.get(c)
	local slot, def = S.Inventory.equippedWeapon(inv)
	if not slot or not def or inv.reloading or inv.using then
		return false
	end
	if slot.mag <= 0 then
		if S.Inventory.ammoCount(inv, def.ammo) <= 0 then
			-- bots never run dry; keeps fights going
			S.Inventory.addItems(c, def.ammo, 60)
		end
		Weapons.reload(c)
		return false
	end
	local origin = Combatants.headPosition(c)
	local part = aimPart(target)
	if not origin or not part then
		return false
	end
	local targetPos = part.Position
	local dist = (targetPos - origin).Magnitude
	if dist > def.range then
		return false
	end
	if not consumeShot(c, def) then
		return false
	end
	slot.mag -= 1

	local visible = clearShot(c, target, origin, targetPos)
	local chance = accuracy * math.clamp(1.15 - dist / (def.falloffEnd * 1.6), 0.12, 1)
	local troot = target.root
	if troot and troot.AssemblyLinearVelocity.Magnitude > 18 then
		chance *= 0.75
	end
	if target.state == "Downed" then
		chance = math.min(1, chance * 1.3)
	end
	if def.pellets > 1 then
		-- shotgun pellets: tight at close range, useless far away
		chance = math.clamp(1.25 - dist / 25, 0.05, 0.95) * (0.6 + accuracy)
	end

	local endpoints: { Vector3 } = {}
	local total = 0
	local head = false
	for _ = 1, def.pellets do
		if visible and math.random() < chance then
			local zone: DamageMath.HitZone = if math.random() < 0.12 then "head" else "body"
			total += DamageMath.bulletDamage(def, dist, zone)
			head = head or zone == "head"
			table.insert(endpoints, targetPos + randomOffset(0.6))
		else
			table.insert(endpoints, targetPos + randomOffset(2 + dist * 0.04))
		end
	end
	local from = Weapons.muzzle(c) or origin
	Fx.shot(nil, c.character, def.id, from, endpoints)
	if total > 0 then
		S.Damage.apply(c, target, total, {
			source = "bullet",
			weapon = def.id,
			zone = if head then "head" else "body",
			position = targetPos,
			fromPosition = origin,
		})
	end
	return true
end

--------------------------------------------------------------------------------
-- Melee and grenades
--------------------------------------------------------------------------------
function Weapons.melee(c: Combatant)
	if not Combatants.isStanding(c) then
		return
	end
	local t = os.clock()
	if (meleeReady[c] or 0) > t then
		return
	end
	meleeReady[c] = t + MELEE.cooldown
	local root = c.root
	if not root then
		return
	end
	local best: Combatant? = nil
	local bestDist = MELEE.range
	for _, other in Combatants.all() do
		if other ~= c and other.state ~= "Dead" and S.Damage.canHurt(c, other) then
			local pos = Combatants.position(other)
			if pos then
				local offset = pos - root.Position
				local dist = offset.Magnitude
				if dist < bestDist and (dist < 2.5 or root.CFrame.LookVector:Dot(offset.Unit) > 0.35) then
					best = other
					bestDist = dist
				end
			end
		end
	end
	Fx.emit("melee", { char = c.character }, root.Position, 200)
	if best then
		S.Damage.apply(c, best, MELEE.damage, {
			source = "melee",
			position = Combatants.position(best),
			fromPosition = root.Position,
		})
	end
end

function Weapons.throwGrenade(c: Combatant, direction: Vector3)
	if not Combatants.isStanding(c) then
		return
	end
	local t = os.clock()
	if (grenadeReady[c] or 0) > t then
		return
	end
	local inv = S.Inventory.get(c)
	if (inv.items.frag or 0) <= 0 or inv.using then
		return
	end
	local head = Combatants.headPosition(c)
	if not head then
		return
	end
	grenadeReady[c] = t + GRENADE.cooldown
	if not inv.infiniteAmmo then
		S.Inventory.removeItems(c, "frag", 1)
	end
	local dir = direction.Unit
	local ball = Instance.new("Part")
	ball.Name = "Grenade"
	ball.Shape = Enum.PartType.Ball
	ball.Size = Vector3.new(0.8, 0.8, 0.8)
	ball.Color = Color3.fromRGB(70, 90, 60)
	ball.Material = Enum.Material.Metal
	ball.CanQuery = false
	ball.CanTouch = false
	ball.CustomPhysicalProperties = PhysicalProperties.new(2, 0.7, 0.25, 1, 1)
	ball.CFrame = CFrame.new(head + dir * 2.5)
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 80, 60)
	light.Range = 6
	light.Brightness = 3
	light.Parent = ball
	ball.Parent = World.projectiles
	ball:SetNetworkOwner(nil)
	local carry = if c.root then c.root.AssemblyLinearVelocity * 0.4 else Vector3.zero
	ball.AssemblyLinearVelocity = dir * GRENADE.speed + Vector3.new(0, 16, 0) + carry
	task.delay(GRENADE.fuse, function()
		local pos = ball.Position
		ball:Destroy()
		Fx.emit("explosion", { pos = pos, radius = GRENADE.radius }, pos, 900)
		S.Damage.explode(c, pos, GRENADE.radius, GRENADE.damage, "explosion")
	end)
end

--------------------------------------------------------------------------------
function Weapons.forget(c: Combatant)
	budgets[c] = nil
	meleeReady[c] = nil
	grenadeReady[c] = nil
end

function Weapons.init(services)
	S = services
	Net.event("Fire").OnServerEvent:Connect(onFire)

	Net.event("Reload").OnServerEvent:Connect(function(player)
		if not miscLimiter:Check(player) then
			return
		end
		local c = Combatants.getByPlayer(player)
		if c and Combatants.isStanding(c) then
			Weapons.reload(c)
		end
	end)

	Net.event("Melee").OnServerEvent:Connect(function(player)
		if not miscLimiter:Check(player) then
			return
		end
		local c = Combatants.getByPlayer(player)
		if c then
			Weapons.melee(c)
		end
	end)

	Net.event("ThrowGrenade").OnServerEvent:Connect(function(player, direction)
		if not miscLimiter:Check(player) or not Validate.direction(direction) then
			return
		end
		local c = Combatants.getByPlayer(player)
		if c then
			Weapons.throwGrenade(c, direction)
		end
	end)
end

return Weapons
