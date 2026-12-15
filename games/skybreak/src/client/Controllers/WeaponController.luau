--!strict
-- Shooting, aiming, reloading, weapon swaps, healing items, melee and
-- grenades.
--
-- The client raycasts its own shots so hits feel instant, then reports each
-- pellet (direction, part hit, hit point) to the server. The server re-checks
-- fire rate, ammo, origin, range and line of sight before applying damage
-- (see server/Services/Weapons.luau), so lying here gets you nothing.

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local WeaponDefs = require(Shared.Defs.Weapons)
local State = require(script.Parent.State)
local CameraController = require(script.Parent.CameraController)
local Effects = require(script.Parent.EffectsController)
local Sounds = require(script.Parent.Sounds)

type WeaponDef = WeaponDefs.WeaponDef
type WeaponSnap = State.WeaponSnap

local Weapon = {}

local fireRemote: RemoteEvent
local reloadRemote: RemoteEvent
local equipRemote: RemoteEvent
local useItemRemote: RemoteEvent
local cancelUseRemote: RemoteEvent
local meleeRemote: RemoteEvent
local grenadeRemote: RemoteEvent

local triggerHeld = false
local wantShot = 0 -- os.clock() of a buffered semi-auto click
local adsHeld = false
local nextShotAt = 0
local bloom = 0
local lastShotTime = 0
local lastReloadRequest = 0
local lastEmptyClick = 0
local meleeReadyAt = 0
local lastEquipped = -1

--------------------------------------------------------------------------------
-- Queries
--------------------------------------------------------------------------------
function Weapon.equipped(): (WeaponSnap?, WeaponDef?)
	local inv = State.inventory
	if not inv then
		return nil, nil
	end
	local slot = if inv.equipped == 1 then inv.weapon1 elseif inv.equipped == 2 then inv.weapon2 else nil
	if not slot then
		return nil, nil
	end
	return slot, WeaponDefs.get(slot.id)
end

function Weapon.reserve(def: WeaponDef): number
	local inv = State.inventory
	if not inv then
		return 0
	end
	if inv.infinite then
		return math.huge
	end
	return inv.items[def.ammo] or 0
end

function Weapon.muzzlePosition(): Vector3?
	local character = State.character()
	local tool = if character then character:FindFirstChildOfClass("Tool") else nil
	local handle = if tool then tool:FindFirstChild("Handle") else nil
	local att = if handle then handle:FindFirstChild("Muzzle") else nil
	if att and att:IsA("Attachment") then
		return att.WorldPosition
	end
	return nil
end

local function blockedByMovement(): boolean
	local mode = State.moveMode
	return mode == "skydive" or mode == "zipline" or mode == "mantle"
end

local function canShoot(): boolean
	if not State.canAct() or State.uiOpen() or blockedByMovement() then
		return false
	end
	local inv = State.inventory
	return inv ~= nil and inv.reloading == nil
end

--------------------------------------------------------------------------------
-- Spread
--------------------------------------------------------------------------------
local function spreadDir(dir: Vector3, degrees: number): Vector3
	if degrees <= 0 then
		return dir
	end
	local r = math.rad(degrees) * math.sqrt(math.random())
	local theta = math.random() * 2 * math.pi
	local cf = CFrame.lookAt(Vector3.zero, dir) * CFrame.Angles(0, 0, theta) * CFrame.Angles(r, 0, 0)
	return cf.LookVector
end

-- Shotguns: a fixed ring pattern with a little jitter, so spread is fair.
local function patternDir(dir: Vector3, degrees: number, index: number, count: number): Vector3
	if index == 1 then
		return spreadDir(dir, degrees * 0.15)
	end
	local ringIndex = index - 1
	local ringCount = count - 1
	local theta = (ringIndex / ringCount) * 2 * math.pi + (math.random() - 0.5) * 0.3
	local r = math.rad(degrees) * (0.75 + math.random() * 0.25)
	local cf = CFrame.lookAt(Vector3.zero, dir) * CFrame.Angles(0, 0, theta) * CFrame.Angles(r, 0, 0)
	return cf.LookVector
end

local function currentSpread(def: WeaponDef): number
	local root = State.root()
	local hum = State.humanoid()
	if not root or not hum then
		return def.hipSpread
	end
	local ads = State.adsAlpha
	local base = def.hipSpread + (def.adsSpread - def.hipSpread) * ads
	local v = root.AssemblyLinearVelocity
	local speed = Vector3.new(v.X, 0, v.Z).Magnitude
	local move = def.moveSpread * math.clamp(speed / 24, 0, 1) * (1 - 0.6 * ads)
	local air = if hum.FloorMaterial == Enum.Material.Air then 2 else 0
	local crouch = if State.moveMode == "crouch" then 0.8 else 1
	return (base + move + air + bloom) * crouch
end

--------------------------------------------------------------------------------
-- Firing
--------------------------------------------------------------------------------
function Weapon.reload()
	local slot, def = Weapon.equipped()
	local inv = State.inventory
	if not slot or not def or not inv or inv.reloading or slot.mag >= slot.magSize then
		return
	end
	if Weapon.reserve(def) <= 0 then
		State.Notified:Fire("No ammo for this weapon", "warn")
		return
	end
	if os.clock() - lastReloadRequest < 0.4 then
		return
	end
	lastReloadRequest = os.clock()
	reloadRemote:FireServer()
end

local function fire(slot: WeaponSnap, def: WeaponDef)
	local head = State.head()
	if not head then
		return
	end
	local origin = head.Position
	local cam = workspace.CurrentCamera.CFrame
	local params = State.rayParams()
	local reach = def.range + 60
	local camHit = workspace:Raycast(cam.Position, cam.LookVector * reach, params)
	local aimPoint = if camHit then camHit.Position else cam.Position + cam.LookVector * reach
	local baseDir = aimPoint - origin
	-- aim point behind us or too close (wall between camera and head): shoot straight
	if baseDir.Magnitude < 2 or baseDir.Unit:Dot(cam.LookVector) < 0.3 then
		baseDir = cam.LookVector
	end
	baseDir = baseDir.Unit

	local spread = currentSpread(def)
	local pellets: { { [string]: any } } = {}
	local ends: { Vector3 } = {}
	for i = 1, def.pellets do
		local dir = if def.pellets > 1 then patternDir(baseDir, spread, i, def.pellets) else spreadDir(baseDir, spread)
		local hit = workspace:Raycast(origin, dir * def.range, params)
		local entry: { [string]: any } = { d = dir }
		if hit then
			entry.h = hit.Instance
			entry.p = hit.Position
			table.insert(ends, hit.Position)
			Effects.impact(hit.Position, hit.Normal, hit.Instance)
		else
			table.insert(ends, origin + dir * def.range)
		end
		table.insert(pellets, entry)
	end
	fireRemote:FireServer(origin, pellets)

	slot.mag -= 1
	lastShotTime = os.clock()
	bloom = math.min(def.maxBloom, bloom + def.bloom)
	local recoil = WeaponDefs.recoilMult(slot.rarity)
		* (1 - 0.35 * State.adsAlpha)
		* (if State.moveMode == "crouch" then 0.8 else 1)
	CameraController.kick(def.recoilUp * recoil, (math.random() * 2 - 1) * def.recoilSide * recoil)
	Effects.localShot(Weapon.muzzlePosition() or origin, ends, def)
	local heavy = def.class == "Sniper" or def.class == "Marksman" or def.class == "Shotgun"
	Sounds.play(if heavy then "shotHeavy" else "shot", 0.92 + math.random() * 0.16)
end

local function tryFire()
	local slot, def = Weapon.equipped()
	if not slot or not def then
		return
	end
	if State.usingItem then
		cancelUseRemote:FireServer()
		return
	end
	if slot.mag <= 0 then
		triggerHeld = false
		wantShot = 0
		if os.clock() - lastEmptyClick > 0.3 then
			lastEmptyClick = os.clock()
			Sounds.play("empty")
			Weapon.reload()
		end
		return
	end
	local now = os.clock()
	if now < nextShotAt then
		return
	end
	local interval = WeaponDefs.fireInterval(def)
	fire(slot, def)
	nextShotAt = (if now - nextShotAt > interval then now else nextShotAt) + interval
	wantShot = 0
	if slot.mag <= 0 and Weapon.reserve(def) > 0 then
		task.delay(0.15, Weapon.reload)
	end
end

--------------------------------------------------------------------------------
-- Items, melee, grenades
--------------------------------------------------------------------------------
local function have(id: string): boolean
	local inv = State.inventory
	return inv ~= nil and (inv.items[id] or 0) > 0
end

local function useItem(id: string)
	if not have(id) then
		State.Notified:Fire("You don't have that", "warn")
		return
	end
	useItemRemote:FireServer(id)
end

-- 4: cell if shields are down, else syringe. 5: battery, else medkit.
local function smartHeal(big: boolean)
	local hum = State.humanoid()
	local healthMissing = hum ~= nil and hum.Health < hum.MaxHealth
	local shieldMissing = State.myNum("Shield") < State.myNum("MaxShield")
	local shieldItem = if big then "shield_battery" else "shield_cell"
	local healthItem = if big then "medkit" else "syringe"
	-- priority order, so some branches repeat on purpose
	-- selene: allow(if_same_then_else)
	if shieldMissing and have(shieldItem) then
		useItem(shieldItem)
	elseif healthMissing and have(healthItem) then
		useItem(healthItem)
	elseif have(shieldItem) then
		useItem(shieldItem)
	else
		useItem(healthItem)
	end
end

local function melee()
	if not State.canAct() or blockedByMovement() or os.clock() < meleeReadyAt then
		return
	end
	meleeReadyAt = os.clock() + 0.9
	meleeRemote:FireServer()
	Effects.meleeSwing(State.character())
	Sounds.play("melee")
end

local function throwGrenade()
	if not State.canAct() or blockedByMovement() then
		return
	end
	if not have("frag") then
		State.Notified:Fire("No grenades", "warn")
		return
	end
	local look = workspace.CurrentCamera.CFrame.LookVector
	grenadeRemote:FireServer((look + Vector3.new(0, 0.18, 0)).Unit)
end

local function equip(slotIndex: number)
	local inv = State.inventory
	if not inv or not State.canAct() then
		return
	end
	if slotIndex ~= 0 then
		local slot = if slotIndex == 1 then inv.weapon1 else inv.weapon2
		if not slot then
			return
		end
	end
	if inv.equipped == slotIndex then
		return
	end
	equipRemote:FireServer(slotIndex)
end

--------------------------------------------------------------------------------
-- Per frame
--------------------------------------------------------------------------------
local function update(dt: number)
	local slot, def = Weapon.equipped()
	local inv = State.inventory

	-- weapon swapped: short equip delay
	local equippedIndex = if inv then inv.equipped else 0
	if equippedIndex ~= lastEquipped then
		lastEquipped = equippedIndex
		if def then
			nextShotAt = math.max(nextShotAt, os.clock() + def.equipTime)
		end
		bloom = 0
	end

	local canAds = def ~= nil and State.canAct() and not blockedByMovement() and not State.uiOpen()
	State.ads = adsHeld and canAds
	local adsTime = if def then def.adsTime else 0.2
	local target = if State.ads then 1 else 0
	local step = dt / math.max(0.05, adsTime)
	State.adsAlpha = if State.adsAlpha < target
		then math.min(target, State.adsAlpha + step)
		else math.max(target, State.adsAlpha - step * 1.5)
	if def then
		State.adsFov = def.adsFov
		State.scoped = def.scope and State.adsAlpha > 0.85
	else
		State.scoped = false
	end

	if def then
		if os.clock() - lastShotTime > 0.12 then
			bloom = math.max(0, bloom - dt * (def.maxBloom * 2.5 + 0.5))
		end
		State.spread = currentSpread(def)
	end

	local shooting = slot ~= nil and def ~= nil and canShoot()
	State.firing = shooting and (triggerHeld or wantShot > 0)
	if not shooting or not def then
		return
	end
	if def.auto then
		if triggerHeld then
			tryFire()
		end
	elseif wantShot > 0 then
		if os.clock() - wantShot > 0.2 then
			wantShot = 0 -- click came too early; drop it
		else
			tryFire()
		end
	end
end

local function onInputBegan(input: InputObject, processed: boolean)
	if processed or State.uiOpen() then
		return
	end
	local t = input.UserInputType
	local key = input.KeyCode
	if t == Enum.UserInputType.MouseButton1 then
		triggerHeld = true
		wantShot = os.clock()
	elseif t == Enum.UserInputType.MouseButton2 then
		adsHeld = true
	elseif key == Enum.KeyCode.R then
		Weapon.reload()
	elseif key == Enum.KeyCode.One then
		equip(1)
	elseif key == Enum.KeyCode.Two then
		equip(2)
	elseif key == Enum.KeyCode.Three then
		equip(0)
	elseif key == Enum.KeyCode.Four then
		smartHeal(false)
	elseif key == Enum.KeyCode.Five then
		smartHeal(true)
	elseif key == Enum.KeyCode.Six then
		useItem("phoenix_kit")
	elseif key == Enum.KeyCode.Seven then
		useItem("ult_accel")
	elseif key == Enum.KeyCode.F then
		melee()
	elseif key == Enum.KeyCode.G then
		throwGrenade()
	elseif key == Enum.KeyCode.X then
		if State.usingItem then
			cancelUseRemote:FireServer()
		end
	end
end

local function onInputEnded(input: InputObject)
	local t = input.UserInputType
	if t == Enum.UserInputType.MouseButton1 then
		triggerHeld = false
	elseif t == Enum.UserInputType.MouseButton2 then
		adsHeld = false
	end
end

local function onWheel(input: InputObject, processed: boolean)
	if processed or State.uiOpen() or input.UserInputType ~= Enum.UserInputType.MouseWheel then
		return
	end
	local inv = State.inventory
	if not inv then
		return
	end
	local other = if inv.equipped == 1 then 2 else 1
	equip(other)
end

function Weapon.init()
	fireRemote = Net.event("Fire")
	reloadRemote = Net.event("Reload")
	equipRemote = Net.event("EquipSlot")
	useItemRemote = Net.event("UseItem")
	cancelUseRemote = Net.event("CancelUse")
	meleeRemote = Net.event("Melee")
	grenadeRemote = Net.event("ThrowGrenade")

	UserInputService.InputBegan:Connect(onInputBegan)
	UserInputService.InputEnded:Connect(onInputEnded)
	UserInputService.InputChanged:Connect(onWheel)

	State.UiChanged:Connect(function()
		triggerHeld = false
		adsHeld = false
	end)

	-- reload sound once the server confirms the reload started
	local wasReloading = false
	State.InventoryChanged:Connect(function(inv: any)
		local reloading = type(inv) == "table" and inv.reloading ~= nil
		if reloading and not wasReloading then
			Sounds.play("reload")
		end
		wasReloading = reloading
	end)

	RunService:BindToRenderStep("SkybreakWeapon", Enum.RenderPriority.Camera.Value + 2, update)
end

return Weapon
