--!strict
-- Server-owned inventories. Clients only ever receive snapshots; every change
-- (pickup, drop, reload, heal) happens here after validation.

local Combatants = require(script.Parent.Combatants)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Validate = require(Shared.Util.Validate)
local RateLimiter = require(Shared.Util.RateLimiter)
local Items = require(Shared.Defs.Items)
local Weapons = require(Shared.Defs.Weapons)
local Rarity = require(Shared.Defs.Rarity)
local InventoryMath = require(Shared.Logic.InventoryMath)
local LootTables = require(Shared.Logic.LootTables)

type Combatant = Combatants.Combatant
type LootEntry = Items.LootEntry

export type WeaponSlot = { id: string, rarity: number, mag: number }

export type Inv = {
	owner: Combatant,
	weapons: { [number]: WeaponSlot },
	equipped: number,
	backpack: number,
	items: { [string]: number },
	infiniteAmmo: boolean,
	reloading: { slot: number, endsAt: number, token: number }?,
	using: { itemId: string, endsAt: number, token: number }?,
	lastShot: { [number]: number },
	token: number,
}

local Inventory = {}
local S: any

local inventories: { [Combatant]: Inv } = {}
local updateRemote: RemoteEvent
local useRemote: RemoteEvent
local limiter = RateLimiter.new(12, 20)

local function now(): number
	return workspace:GetServerTimeNow()
end

function Inventory.get(c: Combatant): Inv
	local inv = inventories[c]
	if inv then
		return inv
	end
	local created: Inv = {
		owner = c,
		weapons = {},
		equipped = 0,
		backpack = 0,
		items = {},
		infiniteAmmo = false,
		reloading = nil,
		using = nil,
		lastShot = {},
		token = 0,
	}
	inventories[c] = created
	return created
end

function Inventory.find(c: Combatant): Inv?
	return inventories[c]
end

function Inventory.remove(c: Combatant)
	inventories[c] = nil
end

function Inventory.capacity(inv: Inv): number
	return Config.BASE_INVENTORY_SLOTS + (Config.BACKPACK_BONUS_SLOTS[inv.backpack] or 0)
end

function Inventory.used(inv: Inv): number
	return InventoryMath.slotsUsed(inv.items, Items.stackOf)
end

type WeaponSnapshot = { id: string, rarity: number, mag: number, magSize: number }

local function weaponSnapshot(slot: WeaponSlot?): WeaponSnapshot?
	if not slot then
		return nil
	end
	local def = Weapons.get(slot.id)
	return {
		id = slot.id,
		rarity = slot.rarity,
		mag = slot.mag,
		magSize = if def then Weapons.magSize(def, slot.rarity) else slot.mag,
	}
end

function Inventory.snapshot(inv: Inv)
	return {
		weapon1 = weaponSnapshot(inv.weapons[1]),
		weapon2 = weaponSnapshot(inv.weapons[2]),
		equipped = inv.equipped,
		armor = inv.owner.armorRarity,
		backpack = inv.backpack,
		items = table.clone(inv.items),
		capacity = Inventory.capacity(inv),
		used = Inventory.used(inv),
		reloading = if inv.reloading then { slot = inv.reloading.slot, endsAt = inv.reloading.endsAt } else nil,
		using = if inv.using then { itemId = inv.using.itemId, endsAt = inv.using.endsAt } else nil,
		infinite = inv.infiniteAmmo,
	}
end

-- Sends the latest snapshot to the owning player.
function Inventory.push(c: Combatant)
	local player = c.player
	if not player or not player.Parent then
		return
	end
	local inv = inventories[c]
	if not inv then
		return
	end
	updateRemote:FireClient(player, Inventory.snapshot(inv))
end

--------------------------------------------------------------------------------
-- Basic mutations
--------------------------------------------------------------------------------
function Inventory.clear(c: Combatant)
	local inv = Inventory.get(c)
	inv.token += 1
	table.clear(inv.weapons)
	table.clear(inv.items)
	table.clear(inv.lastShot)
	inv.equipped = 0
	inv.backpack = 0
	inv.reloading = nil
	inv.using = nil
	inv.infiniteAmmo = false
	c.armorRarity = 0
	c.shield = 0
	Combatants.sync(c)
	S.Weapons.refreshHeld(c)
	Inventory.push(c)
end

function Inventory.equippedWeapon(inv: Inv): (WeaponSlot?, Weapons.WeaponDef?)
	local slot = inv.weapons[inv.equipped]
	if not slot then
		return nil, nil
	end
	return slot, Weapons.get(slot.id)
end

function Inventory.ammoCount(inv: Inv, ammoId: string): number
	if inv.infiniteAmmo then
		return 999
	end
	return inv.items[ammoId] or 0
end

function Inventory.cancelReload(c: Combatant)
	local inv = inventories[c]
	if inv and inv.reloading then
		inv.reloading = nil
		Inventory.push(c)
	end
end

function Inventory.cancelUse(c: Combatant)
	local inv = inventories[c]
	if inv and inv.using then
		inv.using = nil
		if c.player then
			useRemote:FireClient(c.player, nil)
		end
		Inventory.push(c)
	end
end

function Inventory.equip(c: Combatant, slot: number)
	local inv = Inventory.get(c)
	if slot ~= 0 and not inv.weapons[slot] then
		return
	end
	if inv.equipped == slot then
		return
	end
	inv.reloading = nil
	inv.equipped = slot
	S.Weapons.refreshHeld(c)
	Inventory.push(c)
end

-- Sets armor and its current shield (nil shield = fully charged).
function Inventory.setArmor(c: Combatant, rarity: number, shield: number?)
	c.armorRarity = Rarity.clamp(rarity)
	local maxShield = Combatants.maxShield(c)
	c.shield = math.clamp(if shield == nil then maxShield else shield, 0, maxShield)
	Combatants.sync(c)
	Inventory.push(c)
end

function Inventory.addWeapon(c: Combatant, weaponId: string, rarity: number, mag: number?): boolean
	local def = Weapons.get(weaponId)
	if not def then
		return false
	end
	local inv = Inventory.get(c)
	local slot = if not inv.weapons[1] then 1 elseif not inv.weapons[2] then 2 else (if inv.equipped ~= 0 then inv.equipped else 1)
	inv.weapons[slot] = {
		id = weaponId,
		rarity = rarity,
		mag = mag or Weapons.magSize(def, rarity),
	}
	if inv.equipped == 0 or inv.equipped == slot then
		inv.equipped = slot
		inv.reloading = nil
	end
	S.Weapons.refreshHeld(c)
	Inventory.push(c)
	return true
end

-- Adds stackable items, returns how many fit.
function Inventory.addItems(c: Combatant, itemId: string, count: number): number
	local inv = Inventory.get(c)
	local added = InventoryMath.add(inv.items, itemId, count, Inventory.capacity(inv), Items.stackOf)
	if added > 0 then
		Inventory.push(c)
	end
	return added
end

function Inventory.removeItems(c: Combatant, itemId: string, count: number): number
	local inv = Inventory.get(c)
	local removed = InventoryMath.remove(inv.items, itemId, count)
	if removed > 0 then
		Inventory.push(c)
	end
	return removed
end

--------------------------------------------------------------------------------
-- Picking up loot entries (world items, death boxes, care packages)
--------------------------------------------------------------------------------
-- Gives a loot entry to a combatant. Returns:
--   taken: how much of the entry was taken (count for stackables, 1 otherwise)
--   displaced: entries pushed out of the inventory that must be dropped
function Inventory.giveEntry(c: Combatant, entry: LootEntry): (number, { LootEntry })
	local inv = Inventory.get(c)
	local displaced: { LootEntry } = {}
	if entry.kind == "item" then
		if not Items.exists(entry.id) then
			return 0, displaced
		end
		return Inventory.addItems(c, entry.id, entry.count), displaced
	elseif entry.kind == "weapon" then
		local def = Weapons.get(entry.id)
		if not def then
			return 0, displaced
		end
		local slot: number
		if not inv.weapons[1] then
			slot = 1
		elseif not inv.weapons[2] then
			slot = 2
		else
			slot = if inv.equipped ~= 0 then inv.equipped else 1
			local old = inv.weapons[slot]
			local swapped: LootEntry = {
				kind = "weapon",
				id = old.id,
				rarity = old.rarity,
				count = 1,
				mag = old.mag,
			}
			table.insert(displaced, swapped)
		end
		inv.weapons[slot] = {
			id = entry.id,
			rarity = entry.rarity,
			mag = entry.mag or Weapons.magSize(def, entry.rarity),
		}
		inv.equipped = slot
		inv.reloading = nil
		S.Weapons.refreshHeld(c)
		Inventory.push(c)
		return 1, displaced
	elseif entry.kind == "armor" then
		if c.armorRarity > 0 then
			table.insert(displaced, LootTables.armorEntry(c.armorRarity, c.shield))
		end
		Inventory.setArmor(c, entry.rarity, entry.shield)
		return 1, displaced
	elseif entry.kind == "backpack" then
		if inv.backpack > 0 then
			table.insert(displaced, LootTables.backpackEntry(inv.backpack))
		end
		inv.backpack = Rarity.clamp(entry.rarity)
		-- a smaller backpack may overflow
		for itemId, count in InventoryMath.overflow(inv.items, Inventory.capacity(inv), Items.stackOf) do
			InventoryMath.remove(inv.items, itemId, count)
			table.insert(displaced, LootTables.itemEntry(itemId, count))
		end
		Inventory.push(c)
		return 1, displaced
	end
	return 0, displaced
end

-- Would picking this up do anything? (used to skip useless pickups)
function Inventory.wants(c: Combatant, entry: LootEntry): boolean
	local inv = Inventory.get(c)
	if entry.kind == "item" then
		return InventoryMath.spaceFor(inv.items, entry.id, Inventory.capacity(inv), Items.stackOf) > 0
	end
	return true
end

-- Everything a combatant carries, as loot entries (for death boxes).
function Inventory.toEntries(c: Combatant): { LootEntry }
	local inv = inventories[c]
	local list: { LootEntry } = {}
	if not inv then
		return list
	end
	for slot = 1, 2 do
		local w = inv.weapons[slot]
		if w then
			local entry: LootEntry = { kind = "weapon", id = w.id, rarity = w.rarity, count = 1, mag = w.mag }
			table.insert(list, entry)
		end
	end
	if c.armorRarity > 0 then
		-- Armor in a death box is fully recharged, so swapping into it is a
		-- fast way to get shields back mid-fight.
		table.insert(list, LootTables.armorEntry(c.armorRarity))
	end
	if inv.backpack > 0 then
		table.insert(list, LootTables.backpackEntry(inv.backpack))
	end
	local ids = {}
	for id in inv.items do
		table.insert(ids, id)
	end
	table.sort(ids, function(a, b)
		local da, db = Items.get(a), Items.get(b)
		return (if da then da.sortOrder else 99) < (if db then db.sortOrder else 99)
	end)
	for _, id in ids do
		if not inv.infiniteAmmo or Items.get(id) and (Items.get(id) :: Items.ItemDef).kind ~= "ammo" then
			table.insert(list, LootTables.itemEntry(id, inv.items[id]))
		end
	end
	return list
end

-- Starter kits
function Inventory.giveKit(c: Combatant, kit: "respawn" | "practice")
	Inventory.clear(c)
	local inv = Inventory.get(c)
	if kit == "practice" then
		inv.infiniteAmmo = true
		Inventory.addWeapon(c, "ranger", 2)
		Inventory.addWeapon(c, "mauler", 2)
		inv.equipped = 1
		inv.items.syringe = 4
		inv.items.shield_cell = 4
		inv.items.frag = 2
		Inventory.setArmor(c, 3, nil)
	else
		Inventory.addWeapon(c, "viper", 1)
		inv.items.ammo_light = 42
		inv.items.syringe = 2
	end
	S.Weapons.refreshHeld(c)
	Inventory.push(c)
end

--------------------------------------------------------------------------------
-- Consumables
--------------------------------------------------------------------------------
local function canUse(c: Combatant, def: Items.ItemDef): (boolean, string?)
	local humanoid = c.humanoid
	if not humanoid then
		return false, nil
	end
	if def.id == "ult_accel" then
		if c.ultCharge >= 1 then
			return false, "Ultimate already charged"
		end
		return true, nil
	end
	local needsHealth = (def.health or 0) > 0 and humanoid.Health < Config.MAX_HEALTH - 0.5
	local maxShield = Combatants.maxShield(c)
	local needsShield = (def.shield or 0) > 0 and maxShield > 0 and c.shield < maxShield - 0.5
	if needsHealth or needsShield then
		return true, nil
	end
	if (def.shield or 0) > 0 and maxShield <= 0 then
		return false, "No body shield equipped"
	end
	return false, if (def.health or 0) > 0 and (def.shield or 0) > 0 then "Already full" elseif (def.health or 0) > 0 then "Health is full" else "Shields are full"
end

function Inventory.useItem(c: Combatant, itemId: string)
	local def = Items.get(itemId)
	if not def or (def.kind ~= "heal" and def.kind ~= "utility") or not def.useTime then
		return
	end
	if not Combatants.isStanding(c) then
		return
	end
	local inv = Inventory.get(c)
	if (inv.items[itemId] or 0) <= 0 then
		return
	end
	if inv.using and inv.using.itemId == itemId then
		return
	end
	local ok, reason = canUse(c, def)
	if not ok then
		if reason and c.player then
			S.Match.notify(c.player, reason, "warn")
		end
		return
	end
	inv.reloading = nil
	inv.token += 1
	local token = inv.token
	local duration = def.useTime :: number
	if c.legendId == "patch" then
		duration *= 0.75
	end
	local endsAt = now() + duration
	inv.using = { itemId = itemId, endsAt = endsAt, token = token }
	if c.player then
		useRemote:FireClient(c.player, { itemId = itemId, endsAt = endsAt, duration = duration })
	end
	Inventory.push(c)
	task.delay(duration, function()
		local using = inv.using
		if not using or using.token ~= token or inventories[c] ~= inv then
			return
		end
		inv.using = nil
		if c.player then
			useRemote:FireClient(c.player, nil)
		end
		if not Combatants.isStanding(c) or (inv.items[itemId] or 0) <= 0 then
			Inventory.push(c)
			return
		end
		InventoryMath.remove(inv.items, itemId, 1)
		local humanoid = c.humanoid
		if def.id == "ult_accel" then
			c.ultCharge = math.min(1, c.ultCharge + Config.ULT_ACCELERANT)
		end
		if humanoid and def.health then
			humanoid.Health = math.min(Config.MAX_HEALTH, humanoid.Health + def.health)
		end
		if def.shield then
			c.shield = math.min(Combatants.maxShield(c), c.shield + def.shield)
		end
		Combatants.sync(c)
		Inventory.push(c)
	end)
end

--------------------------------------------------------------------------------
-- Remotes
--------------------------------------------------------------------------------
local function combatantFor(player: Player): Combatant?
	local c = Combatants.getByPlayer(player)
	if not c or not c.character then
		return nil
	end
	return c
end

function Inventory.init(services)
	S = services
	updateRemote = Net.event("InventoryUpdate")
	useRemote = Net.event("UseState")

	Net.event("EquipSlot").OnServerEvent:Connect(function(player, slot)
		if not limiter:Check(player) or not Validate.integer(slot, 0, 2) then
			return
		end
		local c = combatantFor(player)
		if not c or not Combatants.isStanding(c) then
			return
		end
		Inventory.cancelUse(c)
		Inventory.equip(c, slot)
	end)

	Net.event("UseItem").OnServerEvent:Connect(function(player, itemId)
		if not limiter:Check(player) or not Validate.string(itemId, 32) then
			return
		end
		local c = combatantFor(player)
		if c then
			Inventory.useItem(c, itemId)
		end
	end)

	Net.event("CancelUse").OnServerEvent:Connect(function(player)
		if not limiter:Check(player) then
			return
		end
		local c = combatantFor(player)
		if c then
			Inventory.cancelUse(c)
		end
	end)

	Net.event("DropItem").OnServerEvent:Connect(function(player, kind, key, count)
		if not limiter:Check(player) then
			return
		end
		local c = combatantFor(player)
		if not c or not Combatants.isStanding(c) then
			return
		end
		local inv = Inventory.get(c)
		if kind == "weapon" and Validate.integer(key, 1, 2) then
			local w = inv.weapons[key]
			if not w then
				return
			end
			inv.weapons[key] = nil
			if inv.equipped == key then
				inv.equipped = if inv.weapons[3 - key] then 3 - key else 0
				inv.reloading = nil
			end
			S.Weapons.refreshHeld(c)
			Inventory.push(c)
			S.Loot.dropNear(c, { { kind = "weapon", id = w.id, rarity = w.rarity, count = 1, mag = w.mag } })
		elseif kind == "item" and Validate.string(key, 32) and Items.exists(key) then
			local have = inv.items[key] or 0
			local amount = if Validate.integer(count, 1, 999) then math.min(count, have) else have
			if amount <= 0 then
				return
			end
			if inv.using and inv.using.itemId == key and amount >= have then
				Inventory.cancelUse(c)
			end
			InventoryMath.remove(inv.items, key, amount)
			Inventory.push(c)
			if not inv.infiniteAmmo then
				S.Loot.dropNear(c, { LootTables.itemEntry(key, amount) })
			end
		end
	end)

	local snapshotLimiter = RateLimiter.new(2, 4)
	Net.func("GetSnapshot").OnServerInvoke = function(player: Player): any
		if not snapshotLimiter:Check(player) then
			return nil
		end
		local c = Combatants.getByPlayer(player)
		if not c then
			return nil
		end
		local inv = inventories[c]
		return if inv then Inventory.snapshot(inv) else nil
	end
end

return Inventory
