--!strict
-- Playable legends. Characters, names and kits are original to Skybreak.

export type AbilitySlot = "Tactical" | "Ultimate"

export type AbilityDef = {
	id: string,
	name: string,
	description: string,
	cooldown: number, -- tactical: cooldown seconds. ultimate: seconds to fully charge.
	needsTarget: boolean, -- uses the aimed world position
	maxRange: number, -- for targeted abilities
}

export type PassiveDef = {
	id: string,
	name: string,
	description: string,
}

export type LegendDef = {
	id: string,
	name: string,
	role: string,
	tagline: string,
	color: Color3,
	passive: PassiveDef,
	tactical: AbilityDef,
	ultimate: AbilityDef,
}

local Legends = {}

local list: { LegendDef } = {
	{
		id = "volt",
		name = "VOLT",
		role = "Skirmisher",
		tagline = "Hit fast, vanish faster.",
		color = Color3.fromRGB(40, 200, 255),
		passive = {
			id = "static_step",
			name = "Static Step",
			description = "Sprint 8% faster.",
		},
		tactical = {
			id = "arc_dash",
			name = "Arc Dash",
			description = "Dash a short distance in the direction you are moving.",
			cooldown = 10,
			needsTarget = false,
			maxRange = 0,
		},
		ultimate = {
			id = "storm_pylon",
			name = "Storm Pylon",
			description = "Plant a pylon that zaps enemies within 24 studs for 10 seconds.",
			cooldown = 150,
			needsTarget = true,
			maxRange = 30,
		},
	},
	{
		id = "hex",
		name = "HEX",
		role = "Recon",
		tagline = "Nobody hides from me.",
		color = Color3.fromRGB(176, 90, 255),
		passive = {
			id = "hunters_mark",
			name = "Hunter's Mark",
			description = "Enemies you damage are revealed to you for 3 seconds.",
		},
		tactical = {
			id = "sonar_pulse",
			name = "Sonar Pulse",
			description = "Reveal enemies in a wide cone in front of you to your whole squad for 4 seconds.",
			cooldown = 22,
			needsTarget = false,
			maxRange = 90,
		},
		ultimate = {
			id = "deadeye",
			name = "Deadeye",
			description = "For 12 seconds, see every enemy within 140 studs through walls and move 15% faster.",
			cooldown = 160,
			needsTarget = false,
			maxRange = 140,
		},
	},
	{
		id = "patch",
		name = "PATCH",
		role = "Support",
		tagline = "Nobody dies on my watch.",
		color = Color3.fromRGB(70, 220, 120),
		passive = {
			id = "field_medic",
			name = "Field Medic",
			description = "Revive teammates twice as fast. Healing items work 25% faster.",
		},
		tactical = {
			id = "heal_drone",
			name = "Heal Drone",
			description = "Deploy a drone that restores 5 health per second to nearby allies for 15 seconds.",
			cooldown = 40,
			needsTarget = false,
			maxRange = 0,
		},
		ultimate = {
			id = "supply_drop",
			name = "Supply Drop",
			description = "Call in a care package with high-tier gear at the aimed location.",
			cooldown = 180,
			needsTarget = true,
			maxRange = 60,
		},
	},
	{
		id = "bastion",
		name = "BASTION",
		role = "Anchor",
		tagline = "Hold the line.",
		color = Color3.fromRGB(255, 140, 40),
		passive = {
			id = "fortified",
			name = "Fortified",
			description = "Take 15% less damage.",
		},
		tactical = {
			id = "barricade",
			name = "Barricade",
			description = "Deploy a 250 HP cover wall that blocks bullets for 25 seconds.",
			cooldown = 20,
			needsTarget = false,
			maxRange = 0,
		},
		ultimate = {
			id = "aegis_dome",
			name = "Aegis Dome",
			description = "Raise a dome for 14 seconds that blocks all incoming fire.",
			cooldown = 170,
			needsTarget = false,
			maxRange = 0,
		},
	},
	{
		id = "kestrel",
		name = "KESTREL",
		role = "Scout",
		tagline = "The sky is my road.",
		color = Color3.fromRGB(255, 214, 60),
		passive = {
			id = "updraft",
			name = "Updraft",
			description = "Hold Jump while falling to glide.",
		},
		tactical = {
			id = "jet_burst",
			name = "Jet Burst",
			description = "Blast yourself up and forward.",
			cooldown = 12,
			needsTarget = false,
			maxRange = 0,
		},
		ultimate = {
			id = "launch_pad",
			name = "Launch Pad",
			description = "Deploy a pad that launches your squad into a redeploy skydive. Lasts 30 seconds.",
			cooldown = 140,
			needsTarget = false,
			maxRange = 0,
		},
	},
}

local byId: { [string]: LegendDef } = {}
for _, def in list do
	assert(byId[def.id] == nil, `duplicate legend id {def.id}`)
	byId[def.id] = def
end

Legends.list = list
Legends.byId = byId
Legends.DEFAULT = "volt"

function Legends.get(id: string): LegendDef?
	return byId[id]
end

function Legends.exists(id: any): boolean
	return type(id) == "string" and byId[id] ~= nil
end

return Legends
