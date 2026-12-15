--!strict
-- Weapon definitions. All names are original to Skybreak.
-- Spreads are cone half-angles in degrees. Ranges are in studs.

local Rarity = require(script.Parent.Rarity)

export type WeaponClass = "SMG" | "AR" | "LMG" | "Shotgun" | "Marksman" | "Sniper" | "Pistol"

export type WeaponDef = {
	id: string,
	name: string,
	class: WeaponClass,
	ammo: string, -- item id of the ammo it uses
	damage: number, -- per bullet (per pellet for shotguns)
	headMult: number,
	limbMult: number,
	rpm: number,
	auto: boolean,
	pellets: number,
	mag: number,
	reload: number, -- seconds
	hipSpread: number,
	adsSpread: number,
	moveSpread: number, -- extra spread while moving fast
	bloom: number, -- spread added per shot
	maxBloom: number,
	recoilUp: number, -- degrees per shot
	recoilSide: number,
	range: number,
	falloffStart: number,
	falloffEnd: number,
	minFalloff: number, -- damage multiplier at falloffEnd and beyond
	adsFov: number,
	adsTime: number,
	scope: boolean,
	equipTime: number,
	spawnWeight: number,
	-- viewmodel look
	length: number,
	bodyColor: Color3,
	accentColor: Color3,
}

local Weapons = {}

local list: { WeaponDef } = {
	{
		id = "wasp",
		name = "Wasp SMG",
		class = "SMG",
		ammo = "ammo_light",
		damage = 12,
		headMult = 1.5,
		limbMult = 0.9,
		rpm = 900,
		auto = true,
		pellets = 1,
		mag = 22,
		reload = 1.7,
		hipSpread = 2.6,
		adsSpread = 1.1,
		moveSpread = 0.8,
		bloom = 0.12,
		maxBloom = 1.6,
		recoilUp = 0.32,
		recoilSide = 0.28,
		range = 220,
		falloffStart = 45,
		falloffEnd = 120,
		minFalloff = 0.7,
		adsFov = 62,
		adsTime = 0.16,
		scope = false,
		equipTime = 0.3,
		spawnWeight = 14,
		length = 1.6,
		bodyColor = Color3.fromRGB(46, 50, 58),
		accentColor = Color3.fromRGB(255, 196, 40),
	},
	{
		id = "ranger",
		name = "Ranger AR",
		class = "AR",
		ammo = "ammo_heavy",
		damage = 17,
		headMult = 1.75,
		limbMult = 0.9,
		rpm = 600,
		auto = true,
		pellets = 1,
		mag = 24,
		reload = 2.1,
		hipSpread = 3.2,
		adsSpread = 0.55,
		moveSpread = 1.0,
		bloom = 0.1,
		maxBloom = 1.4,
		recoilUp = 0.42,
		recoilSide = 0.22,
		range = 500,
		falloffStart = 100,
		falloffEnd = 280,
		minFalloff = 0.75,
		adsFov = 55,
		adsTime = 0.22,
		scope = false,
		equipTime = 0.4,
		spawnWeight = 14,
		length = 2.3,
		bodyColor = Color3.fromRGB(70, 74, 66),
		accentColor = Color3.fromRGB(200, 90, 40),
	},
	{
		id = "comet",
		name = "Comet LMG",
		class = "LMG",
		ammo = "ammo_energy",
		damage = 15,
		headMult = 1.5,
		limbMult = 0.9,
		rpm = 660,
		auto = true,
		pellets = 1,
		mag = 40,
		reload = 3.0,
		hipSpread = 4.0,
		adsSpread = 0.9,
		moveSpread = 1.3,
		bloom = 0.08,
		maxBloom = 1.8,
		recoilUp = 0.36,
		recoilSide = 0.3,
		range = 450,
		falloffStart = 90,
		falloffEnd = 240,
		minFalloff = 0.75,
		adsFov = 55,
		adsTime = 0.3,
		scope = false,
		equipTime = 0.55,
		spawnWeight = 10,
		length = 2.6,
		bodyColor = Color3.fromRGB(38, 44, 60),
		accentColor = Color3.fromRGB(60, 230, 160),
	},
	{
		id = "mauler",
		name = "Mauler Shotgun",
		class = "Shotgun",
		ammo = "ammo_shells",
		damage = 10,
		headMult = 1.25,
		limbMult = 0.9,
		rpm = 72,
		auto = false,
		pellets = 9,
		mag = 5,
		reload = 2.9,
		hipSpread = 5.5,
		adsSpread = 4.4,
		moveSpread = 0.5,
		bloom = 0,
		maxBloom = 0,
		recoilUp = 3.2,
		recoilSide = 0.8,
		range = 100,
		falloffStart = 14,
		falloffEnd = 50,
		minFalloff = 0.35,
		adsFov = 65,
		adsTime = 0.2,
		scope = false,
		equipTime = 0.45,
		spawnWeight = 11,
		length = 2.1,
		bodyColor = Color3.fromRGB(84, 60, 44),
		accentColor = Color3.fromRGB(230, 60, 60),
	},
	{
		id = "pike",
		name = "Pike DMR",
		class = "Marksman",
		ammo = "ammo_sniper",
		damage = 38,
		headMult = 2.0,
		limbMult = 0.9,
		rpm = 150,
		auto = false,
		pellets = 1,
		mag = 10,
		reload = 2.5,
		hipSpread = 3.8,
		adsSpread = 0.12,
		moveSpread = 1.5,
		bloom = 0,
		maxBloom = 0,
		recoilUp = 1.6,
		recoilSide = 0.4,
		range = 900,
		falloffStart = 900,
		falloffEnd = 901,
		minFalloff = 1,
		adsFov = 40,
		adsTime = 0.3,
		scope = false,
		equipTime = 0.5,
		spawnWeight = 8,
		length = 2.8,
		bodyColor = Color3.fromRGB(60, 62, 70),
		accentColor = Color3.fromRGB(64, 156, 255),
	},
	{
		id = "talon",
		name = "Talon Sniper",
		class = "Sniper",
		ammo = "ammo_sniper",
		damage = 90,
		headMult = 2.1,
		limbMult = 0.85,
		rpm = 48,
		auto = false,
		pellets = 1,
		mag = 5,
		reload = 3.3,
		hipSpread = 6.5,
		adsSpread = 0,
		moveSpread = 2.5,
		bloom = 0,
		maxBloom = 0,
		recoilUp = 4.5,
		recoilSide = 0.6,
		range = 1400,
		falloffStart = 1400,
		falloffEnd = 1401,
		minFalloff = 1,
		adsFov = 20,
		adsTime = 0.38,
		scope = true,
		equipTime = 0.65,
		spawnWeight = 4,
		length = 3.4,
		bodyColor = Color3.fromRGB(40, 46, 40),
		accentColor = Color3.fromRGB(178, 84, 255),
	},
	{
		id = "viper",
		name = "Viper Pistol",
		class = "Pistol",
		ammo = "ammo_light",
		damage = 16,
		headMult = 1.5,
		limbMult = 0.9,
		rpm = 360,
		auto = false,
		pellets = 1,
		mag = 14,
		reload = 1.4,
		hipSpread = 2.0,
		adsSpread = 0.7,
		moveSpread = 0.5,
		bloom = 0.2,
		maxBloom = 1.2,
		recoilUp = 0.8,
		recoilSide = 0.3,
		range = 260,
		falloffStart = 45,
		falloffEnd = 130,
		minFalloff = 0.7,
		adsFov = 65,
		adsTime = 0.14,
		scope = false,
		equipTime = 0.2,
		spawnWeight = 12,
		length = 1.1,
		bodyColor = Color3.fromRGB(52, 52, 56),
		accentColor = Color3.fromRGB(215, 215, 215),
	},
	{
		id = "hammer",
		name = "Hammer Revolver",
		class = "Pistol",
		ammo = "ammo_heavy",
		damage = 40,
		headMult = 2.0,
		limbMult = 0.9,
		rpm = 156,
		auto = false,
		pellets = 1,
		mag = 6,
		reload = 2.3,
		hipSpread = 2.4,
		adsSpread = 0.3,
		moveSpread = 0.8,
		bloom = 0.4,
		maxBloom = 1.2,
		recoilUp = 2.4,
		recoilSide = 0.5,
		range = 420,
		falloffStart = 90,
		falloffEnd = 260,
		minFalloff = 0.8,
		adsFov = 58,
		adsTime = 0.18,
		scope = false,
		equipTime = 0.3,
		spawnWeight = 7,
		length = 1.4,
		bodyColor = Color3.fromRGB(90, 90, 96),
		accentColor = Color3.fromRGB(200, 90, 40),
	},
}

local byId: { [string]: WeaponDef } = {}
for _, def in list do
	assert(byId[def.id] == nil, `duplicate weapon id {def.id}`)
	byId[def.id] = def
end

Weapons.list = list
Weapons.byId = byId

function Weapons.get(id: string): WeaponDef?
	return byId[id]
end

function Weapons.exists(id: any): boolean
	return type(id) == "string" and byId[id] ~= nil
end

-- Magazine size after rarity bonus.
function Weapons.magSize(def: WeaponDef, rarity: number): number
	local bonus = Rarity.weaponMagBonus[rarity] or 0
	return math.max(1, math.floor(def.mag * (1 + bonus) + 0.5))
end

function Weapons.reloadTime(def: WeaponDef, rarity: number): number
	return def.reload * (Rarity.weaponReloadMult[rarity] or 1)
end

function Weapons.recoilMult(rarity: number): number
	return Rarity.weaponRecoilMult[rarity] or 1
end

-- Seconds between shots.
function Weapons.fireInterval(def: WeaponDef): number
	return 60 / def.rpm
end

return Weapons
