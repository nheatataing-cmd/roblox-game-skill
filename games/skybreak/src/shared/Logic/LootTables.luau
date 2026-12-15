--!strict
-- Pure loot rolling. rand() must return a number in [0, 1).

local Defs = script.Parent.Parent.Defs
local Items = require(Defs.Items)
local Weapons = require(Defs.Weapons)

type LootEntry = Items.LootEntry

local LootTables = {}

export type Weighted = { { value: any, weight: number } }

local function w(value: any, weight: number)
	return { value = value, weight = weight }
end

-- Rarity odds per zone tier (1 = outskirts, 2 = towns, 3 = hot zones).
LootTables.RARITY_BY_TIER = {
	[1] = { w(1, 58), w(2, 31), w(3, 9), w(4, 2) },
	[2] = { w(1, 42), w(2, 36), w(3, 17), w(4, 5) },
	[3] = { w(1, 26), w(2, 38), w(3, 26), w(4, 10) },
	[4] = { w(2, 30), w(3, 45), w(4, 25) },
} :: { [number]: Weighted }

LootTables.CATEGORY = {
	w("weapon", 24),
	w("ammo", 24),
	w("heal", 26),
	w("armor", 9),
	w("backpack", 6),
	w("frag", 7),
	w("ult_accel", 4),
} :: Weighted

LootTables.HEALS = {
	w("syringe", 30),
	w("shield_cell", 32),
	w("medkit", 12),
	w("shield_battery", 12),
	w("phoenix_kit", 4),
} :: Weighted

LootTables.AMMO = {
	w("ammo_light", 28),
	w("ammo_heavy", 28),
	w("ammo_energy", 18),
	w("ammo_shells", 16),
	w("ammo_sniper", 10),
} :: Weighted

local weaponTable: Weighted = {}
for _, def in Weapons.list do
	table.insert(weaponTable, w(def.id, def.spawnWeight))
end
LootTables.WEAPONS = weaponTable

function LootTables.pick(entries: Weighted, rand: () -> number): any
	local total = 0
	for _, entry in entries do
		total += entry.weight
	end
	local roll = rand() * total
	local acc = 0
	for _, entry in entries do
		acc += entry.weight
		if roll < acc then
			return entry.value
		end
	end
	return entries[#entries].value
end

function LootTables.rollRarity(tier: number, rand: () -> number): number
	local tableForTier = LootTables.RARITY_BY_TIER[math.clamp(tier, 1, 4)]
	return LootTables.pick(tableForTier, rand)
end

function LootTables.itemEntry(itemId: string, count: number?): LootEntry
	local def = Items.get(itemId)
	return {
		kind = "item",
		id = itemId,
		rarity = 0,
		count = count or (if def then def.pickup else 1),
	}
end

function LootTables.weaponEntry(weaponId: string, rarity: number): LootEntry
	local def = Weapons.get(weaponId)
	assert(def, `unknown weapon {weaponId}`)
	return {
		kind = "weapon",
		id = weaponId,
		rarity = rarity,
		count = 1,
		mag = Weapons.magSize(def, rarity),
	}
end

function LootTables.armorEntry(rarity: number, shield: number?): LootEntry
	return { kind = "armor", id = "armor", rarity = rarity, count = 1, shield = shield }
end

function LootTables.backpackEntry(rarity: number): LootEntry
	return { kind = "backpack", id = "backpack", rarity = rarity, count = 1 }
end

-- A weapon roll also drops a pack of matching ammo (like the genre expects).
function LootTables.rollWeapon(tier: number, rand: () -> number): { LootEntry }
	local weaponId = LootTables.pick(LootTables.WEAPONS, rand)
	local rarity = LootTables.rollRarity(tier, rand)
	local def = Weapons.get(weaponId)
	assert(def, "weapon table out of sync")
	return {
		LootTables.weaponEntry(weaponId, rarity),
		LootTables.itemEntry(def.ammo),
	}
end

function LootTables.rollCategory(category: string, tier: number, rand: () -> number): { LootEntry }
	if category == "weapon" then
		return LootTables.rollWeapon(tier, rand)
	elseif category == "ammo" then
		return { LootTables.itemEntry(LootTables.pick(LootTables.AMMO, rand)) }
	elseif category == "heal" then
		return { LootTables.itemEntry(LootTables.pick(LootTables.HEALS, rand)) }
	elseif category == "armor" then
		-- Ground armor spawns fully charged (shield = nil means "full").
		return { LootTables.armorEntry(LootTables.rollRarity(tier, rand)) }
	elseif category == "backpack" then
		return { LootTables.backpackEntry(LootTables.rollRarity(tier, rand)) }
	elseif category == "frag" then
		return { LootTables.itemEntry("frag") }
	elseif category == "ult_accel" then
		return { LootTables.itemEntry("ult_accel") }
	end
	return {}
end

-- One floor spawn point.
function LootTables.rollGround(tier: number, rand: () -> number): { LootEntry }
	return LootTables.rollCategory(LootTables.pick(LootTables.CATEGORY, rand), tier, rand)
end

-- Supply bins hold 3 rolls at one tier better than the area.
function LootTables.rollBin(tier: number, rand: () -> number): { LootEntry }
	local out: { LootEntry } = {}
	for _ = 1, 3 do
		for _, entry in LootTables.rollGround(math.min(tier + 1, 3), rand) do
			table.insert(out, entry)
		end
	end
	return out
end

function LootTables.rollCarePackage(rand: () -> number): { LootEntry }
	local out: { LootEntry } = {}
	local weaponId = LootTables.pick(LootTables.WEAPONS, rand)
	local rarity = if rand() < 0.5 then 4 else 3
	local def = Weapons.get(weaponId)
	assert(def, "weapon table out of sync")
	table.insert(out, LootTables.weaponEntry(weaponId, rarity))
	table.insert(out, LootTables.itemEntry(def.ammo))
	table.insert(out, LootTables.itemEntry(def.ammo))
	table.insert(out, LootTables.armorEntry(if rand() < 0.35 then 4 else 3))
	table.insert(out, LootTables.backpackEntry(3))
	table.insert(out, LootTables.itemEntry("shield_battery", 2))
	table.insert(out, LootTables.itemEntry("medkit", 1))
	return out
end

export type BotLoadout = { weaponId: string, rarity: number, armor: number }

function LootTables.rollBotLoadout(rand: () -> number): BotLoadout
	local weaponId = LootTables.pick(LootTables.WEAPONS, rand)
	-- Bots never get the sniper: hitscan bots with snipers feel unfair.
	if weaponId == "talon" then
		weaponId = "ranger"
	end
	return {
		weaponId = weaponId,
		rarity = LootTables.rollRarity(1, rand),
		armor = if rand() < 0.6 then 1 else 2,
	}
end

return LootTables
