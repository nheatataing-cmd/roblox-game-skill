--!strict
-- Rarity tiers shared by weapons, armor and backpacks.
-- 0 = none, 1 = Common (white), 2 = Rare (blue), 3 = Epic (purple), 4 = Legendary (gold)

local Rarity = {}

Rarity.NONE = 0
Rarity.COMMON = 1
Rarity.RARE = 2
Rarity.EPIC = 3
Rarity.LEGENDARY = 4
Rarity.MAX = 4

Rarity.names = {
	[0] = "None",
	[1] = "Common",
	[2] = "Rare",
	[3] = "Epic",
	[4] = "Legendary",
} :: { [number]: string }

Rarity.colors = {
	[0] = Color3.fromRGB(120, 120, 120),
	[1] = Color3.fromRGB(215, 215, 215),
	[2] = Color3.fromRGB(64, 156, 255),
	[3] = Color3.fromRGB(178, 84, 255),
	[4] = Color3.fromRGB(255, 196, 40),
} :: { [number]: Color3 }

-- Weapon stat scaling by rarity. Damage never scales: rarity only improves
-- handling (magazine, reload, recoil), so a common gun can still win a fight.
Rarity.weaponMagBonus = { [1] = 0, [2] = 0.15, [3] = 0.3, [4] = 0.45 } :: { [number]: number }
Rarity.weaponReloadMult = { [1] = 1, [2] = 0.92, [3] = 0.85, [4] = 0.78 } :: { [number]: number }
Rarity.weaponRecoilMult = { [1] = 1, [2] = 0.9, [3] = 0.8, [4] = 0.7 } :: { [number]: number }

function Rarity.clamp(value: number): number
	return math.clamp(math.floor(value), 0, Rarity.MAX)
end

function Rarity.name(value: number): string
	return Rarity.names[value] or "Unknown"
end

function Rarity.color(value: number): Color3
	return Rarity.colors[value] or Rarity.colors[0]
end

return Rarity
