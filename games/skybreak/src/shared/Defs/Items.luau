--!strict
-- Stackable items (ammo, heals, grenades, utility) plus helpers for the two
-- equipment types (armor, backpack).

local Rarity = require(script.Parent.Rarity)

export type ItemKind = "ammo" | "heal" | "grenade" | "utility"

export type ItemDef = {
	id: string,
	name: string,
	short: string, -- HUD label
	kind: ItemKind,
	stack: number, -- max per inventory slot
	pickup: number, -- amount in one world pickup
	color: Color3,
	-- heals
	health: number?,
	shield: number?, -- use math.huge for "fill shield"
	useTime: number?,
	sortOrder: number,
}

-- A loot entry describes one stack of anything that can lie on the ground,
-- sit in a death box or live in an inventory.
export type LootKind = "weapon" | "item" | "armor" | "backpack"
export type LootEntry = {
	kind: LootKind,
	id: string,
	rarity: number,
	count: number,
	shield: number?, -- armor: current shield value carried with it
	mag: number?, -- weapon: rounds currently loaded
}

local Items = {}

local list: { ItemDef } = {
	{
		id = "ammo_light",
		name = "Light Ammo",
		short = "LIGHT",
		kind = "ammo",
		stack = 80,
		pickup = 40,
		color = Color3.fromRGB(230, 170, 90),
		sortOrder = 1,
	},
	{
		id = "ammo_heavy",
		name = "Heavy Ammo",
		short = "HEAVY",
		kind = "ammo",
		stack = 80,
		pickup = 40,
		color = Color3.fromRGB(80, 200, 170),
		sortOrder = 2,
	},
	{
		id = "ammo_energy",
		name = "Energy Ammo",
		short = "ENERGY",
		kind = "ammo",
		stack = 80,
		pickup = 40,
		color = Color3.fromRGB(190, 230, 60),
		sortOrder = 3,
	},
	{
		id = "ammo_shells",
		name = "Shotgun Shells",
		short = "SHELLS",
		kind = "ammo",
		stack = 20,
		pickup = 10,
		color = Color3.fromRGB(220, 60, 50),
		sortOrder = 4,
	},
	{
		id = "ammo_sniper",
		name = "Sniper Ammo",
		short = "SNIPER",
		kind = "ammo",
		stack = 24,
		pickup = 12,
		color = Color3.fromRGB(120, 110, 230),
		sortOrder = 5,
	},
	{
		id = "syringe",
		name = "Syringe",
		short = "SYRINGE",
		kind = "heal",
		stack = 4,
		pickup = 2,
		color = Color3.fromRGB(235, 80, 80),
		health = 25,
		useTime = 4,
		sortOrder = 10,
	},
	{
		id = "medkit",
		name = "Med Kit",
		short = "MED KIT",
		kind = "heal",
		stack = 2,
		pickup = 1,
		color = Color3.fromRGB(255, 120, 120),
		health = 100,
		useTime = 8,
		sortOrder = 11,
	},
	{
		id = "shield_cell",
		name = "Shield Cell",
		short = "CELL",
		kind = "heal",
		stack = 4,
		pickup = 2,
		color = Color3.fromRGB(80, 160, 255),
		shield = 25,
		useTime = 3,
		sortOrder = 12,
	},
	{
		id = "shield_battery",
		name = "Shield Battery",
		short = "BATTERY",
		kind = "heal",
		stack = 2,
		pickup = 1,
		color = Color3.fromRGB(120, 190, 255),
		shield = math.huge,
		useTime = 5,
		sortOrder = 13,
	},
	{
		id = "phoenix_kit",
		name = "Phoenix Kit",
		short = "PHOENIX",
		kind = "heal",
		stack = 1,
		pickup = 1,
		color = Color3.fromRGB(255, 160, 40),
		health = 100,
		shield = math.huge,
		useTime = 10,
		sortOrder = 14,
	},
	{
		id = "frag",
		name = "Frag Grenade",
		short = "FRAG",
		kind = "grenade",
		stack = 2,
		pickup = 1,
		color = Color3.fromRGB(110, 130, 80),
		sortOrder = 20,
	},
	{
		id = "ult_accel",
		name = "Ult Accelerant",
		short = "ULT+",
		kind = "utility",
		stack = 2,
		pickup = 1,
		color = Color3.fromRGB(160, 120, 255),
		useTime = 3,
		sortOrder = 30,
	},
}

local byId: { [string]: ItemDef } = {}
for _, def in list do
	assert(byId[def.id] == nil, `duplicate item id {def.id}`)
	byId[def.id] = def
end

Items.list = list
Items.byId = byId

function Items.get(id: string): ItemDef?
	return byId[id]
end

function Items.exists(id: any): boolean
	return type(id) == "string" and byId[id] ~= nil
end

function Items.stackOf(id: string): number
	local def = byId[id]
	return if def then def.stack else 1
end

-- Human readable label for any loot entry.
function Items.describe(entry: LootEntry): string
	if entry.kind == "item" then
		local def = byId[entry.id]
		local name = if def then def.name else entry.id
		if entry.count > 1 then
			return `{name} x{entry.count}`
		end
		return name
	elseif entry.kind == "armor" then
		return `{Rarity.name(entry.rarity)} Body Shield`
	elseif entry.kind == "backpack" then
		return `{Rarity.name(entry.rarity)} Backpack`
	elseif entry.kind == "weapon" then
		-- Weapons module is not required here to avoid a dependency cycle;
		-- callers that need the weapon name use Weapons.get.
		return entry.id
	end
	return entry.id
end

return Items
