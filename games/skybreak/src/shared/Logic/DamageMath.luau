--!strict
-- Pure damage math. No Roblox services: unit-tested outside the engine.

local Weapons = require(script.Parent.Parent.Defs.Weapons)

local DamageMath = {}

export type HitZone = "head" | "body" | "limb"

local LIMB_PARTS: { [string]: boolean } = {
	-- R15
	LeftUpperArm = true,
	LeftLowerArm = true,
	LeftHand = true,
	RightUpperArm = true,
	RightLowerArm = true,
	RightHand = true,
	LeftUpperLeg = true,
	LeftLowerLeg = true,
	LeftFoot = true,
	RightUpperLeg = true,
	RightLowerLeg = true,
	RightFoot = true,
	-- R6
	["Left Arm"] = true,
	["Right Arm"] = true,
	["Left Leg"] = true,
	["Right Leg"] = true,
}

function DamageMath.zoneFromPartName(partName: string): HitZone
	if partName == "Head" then
		return "head"
	end
	if LIMB_PARTS[partName] then
		return "limb"
	end
	return "body"
end

-- Damage multiplier from distance falloff.
function DamageMath.falloff(def: Weapons.WeaponDef, distance: number): number
	if distance <= def.falloffStart then
		return 1
	end
	if distance >= def.falloffEnd then
		return def.minFalloff
	end
	local alpha = (distance - def.falloffStart) / (def.falloffEnd - def.falloffStart)
	return 1 + (def.minFalloff - 1) * alpha
end

-- Damage of a single bullet / pellet.
function DamageMath.bulletDamage(def: Weapons.WeaponDef, distance: number, zone: HitZone): number
	if distance > def.range then
		return 0
	end
	local mult = 1
	if zone == "head" then
		mult = def.headMult
	elseif zone == "limb" then
		mult = def.limbMult
	end
	return def.damage * mult * DamageMath.falloff(def, distance)
end

export type PoolResult = {
	shield: number,
	health: number,
	shieldDamage: number,
	healthDamage: number,
	brokeShield: boolean,
	lethal: boolean,
}

-- Applies damage to a shield + health pool.
-- reduction: fraction of incoming damage ignored (0.15 = 15% less damage).
function DamageMath.applyToPool(
	amount: number,
	shield: number,
	health: number,
	bypassShield: boolean?,
	reduction: number?
): PoolResult
	local incoming = math.max(0, amount) * (1 - math.clamp(reduction or 0, 0, 0.9))
	local shieldDamage = 0
	if not bypassShield and shield > 0 then
		shieldDamage = math.min(shield, incoming)
	end
	local newShield = shield - shieldDamage
	local remaining = incoming - shieldDamage
	local healthDamage = math.min(health, remaining)
	local newHealth = health - healthDamage
	return {
		shield = newShield,
		health = newHealth,
		shieldDamage = shieldDamage,
		healthDamage = healthDamage,
		brokeShield = shield > 0 and newShield <= 0 and shieldDamage > 0,
		lethal = newHealth <= 0.001,
	}
end

-- Explosion damage with linear falloff from the center.
function DamageMath.explosion(maxDamage: number, radius: number, distance: number, minFraction: number?): number
	if distance >= radius then
		return 0
	end
	local floor = minFraction or 0.25
	local alpha = distance / radius
	return maxDamage * (1 - (1 - floor) * alpha)
end

return DamageMath
