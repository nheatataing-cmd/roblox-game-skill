--!strict
-- The only place health and shields go down. Everything that hurts
-- (bullets, grenades, abilities, the ring) funnels through Damage.apply.

local Combatants = require(script.Parent.Combatants)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local DamageMath = require(Shared.Logic.DamageMath)
local Fx = require(script.Parent.Fx)

type Combatant = Combatants.Combatant

export type DamageInfo = {
	source: string, -- "bullet" | "explosion" | "ability" | "ring" | "melee" | "bleedout"
	weapon: string?,
	zone: string?, -- "head" | "body" | "limb"
	bypassShield: boolean?,
	position: Vector3?, -- where the hit landed (for hit markers)
	fromPosition: Vector3?, -- where the damage came from (for direction indicators)
}

export type DamageResult = {
	dealt: number,
	shieldDamage: number,
	healthDamage: number,
	brokeShield: boolean,
	knocked: boolean,
	killed: boolean,
}

local Damage = {}
local S: any

local hitRemote: RemoteEvent
local takenRemote: RemoteEvent

function Damage.init(services)
	S = services
	hitRemote = Net.event("HitConfirm")
	takenRemote = Net.event("DamageTaken")
end

local function canHurt(attacker: Combatant?, victim: Combatant): boolean
	if victim.state == "Dead" then
		return false
	end
	if victim.isDummy then
		return attacker ~= nil and attacker.player ~= nil
	end
	-- No fighting in the lobby, ever, and none before or after the match.
	if not victim.inMatch or S.Match.phase() ~= "Playing" then
		return false
	end
	if attacker then
		if not attacker.inMatch then
			return false
		end
		if attacker ~= victim and attacker.squadId ~= 0 and attacker.squadId == victim.squadId then
			return false
		end
	end
	return true
end

function Damage.canHurt(attacker: Combatant?, victim: Combatant): boolean
	return canHurt(attacker, victim)
end

function Damage.apply(attacker: Combatant?, victim: Combatant, amount: number, info: DamageInfo): DamageResult?
	if amount <= 0 or not canHurt(attacker, victim) then
		return nil
	end
	local humanoid = victim.humanoid
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end
	if attacker == victim and info.source ~= "ring" and info.source ~= "bleedout" then
		-- no self damage from your own grenades or abilities
		return nil
	end

	local reduction = 0
	if victim.legendId == "bastion" and victim.state == "Alive" and info.source ~= "ring" then
		reduction = 0.15
	end
	local armorAtHit = victim.armorRarity
	local useShield = victim.state == "Alive" and not info.bypassShield
	local pool = DamageMath.applyToPool(amount, if useShield then victim.shield else 0, humanoid.Health, not useShield, reduction)

	if useShield then
		victim.shield = pool.shield
	end
	local dealt = pool.shieldDamage + pool.healthDamage

	local result: DamageResult = {
		dealt = dealt,
		shieldDamage = pool.shieldDamage,
		healthDamage = pool.healthDamage,
		brokeShield = pool.brokeShield,
		knocked = false,
		killed = false,
	}

	if attacker and attacker ~= victim then
		victim.lastDamager = attacker
		victim.lastDamagedAt = os.clock()
		if not victim.isDummy then
			attacker.stats.damage += dealt
		end
	end

	if victim.isDummy then
		-- Dummies never die; they reset.
		if pool.lethal then
			result.killed = true
			humanoid.Health = Config.MAX_HEALTH
			victim.shield = Combatants.maxShield(victim)
		else
			humanoid.Health = pool.health
		end
		S.Lobby.onDummyDamaged(victim)
	elseif pool.lethal then
		humanoid.Health = math.max(1, pool.health)
		if victim.state == "Alive" then
			result.knocked = S.Knockdown.knock(victim, attacker, info)
			result.killed = not result.knocked
		else
			S.Knockdown.kill(victim, attacker, info)
			result.killed = true
		end
	else
		humanoid.Health = pool.health
	end
	Combatants.sync(victim)

	-- Everyone nearby sees the body react to the hit (ring and bleed ticks
	-- don't come from anywhere, so they don't push anyone around).
	local character = victim.character
	local to = info.position or Combatants.position(victim)
	if character and to and dealt > 0 and info.source ~= "ring" and info.source ~= "bleedout" then
		local from = info.fromPosition or (if attacker and attacker ~= victim then Combatants.position(attacker) else nil)
		local dir = if from and (to - from).Magnitude > 0.05 then (to - from).Unit else Vector3.zero
		Fx.emit("hurt", {
			char = character,
			dir = dir,
			amount = dealt,
			head = info.zone == "head",
		}, to, 350)
	end

	-- Feedback to the shooter
	if attacker and attacker.player and attacker ~= victim and dealt > 0 then
		hitRemote:FireClient(attacker.player, {
			pos = info.position or Combatants.position(victim),
			damage = math.floor(dealt + 0.5),
			shield = pool.shieldDamage > 0,
			armor = armorAtHit,
			head = info.zone == "head",
			broke = pool.brokeShield,
			knock = result.knocked,
			kill = result.killed,
			downed = victim.state == "Downed" and not result.knocked,
		})
	end
	-- Feedback to the victim
	if victim.player and dealt > 0 then
		local from = info.fromPosition or (if attacker then Combatants.position(attacker) else nil)
		takenRemote:FireClient(victim.player, from, math.floor(dealt + 0.5), info.source)
	end

	if attacker and attacker ~= victim and dealt > 0 then
		S.Abilities.onDamageDealt(attacker, victim)
		if victim.isBot then
			S.Bots.onDamaged(victim, attacker)
		end
	end
	return result
end

-- Area damage with line of sight. Returns how many combatants were hit.
function Damage.explode(attacker: Combatant?, center: Vector3, radius: number, maxDamage: number, source: string): number
	local hits = 0
	for _, c in Combatants.all() do
		if c.state ~= "Dead" and (c.inMatch or c.isDummy) then
			local pos = Combatants.position(c)
			if pos then
				local d = (pos - center).Magnitude
				if d < radius then
					local exclude = {}
					if c.character then
						table.insert(exclude, c.character)
					end
					local from = center + Vector3.new(0, 0.5, 0)
					if S.World.hasLineOfSight(from, pos, exclude) and not S.Abilities.domeBlocks(from, pos) then
						local amount = DamageMath.explosion(maxDamage, radius, d)
						local r = Damage.apply(attacker, c, amount, {
							source = source,
							position = pos,
							fromPosition = center,
						})
						if r then
							hits += 1
						end
					end
				end
			end
		end
	end
	return hits
end

-- Heals health (never above max). Returns the amount healed.
function Damage.heal(c: Combatant, amount: number): number
	local humanoid = c.humanoid
	if not humanoid or c.state ~= "Alive" then
		return 0
	end
	local before = humanoid.Health
	humanoid.Health = math.min(Config.MAX_HEALTH, before + amount)
	return humanoid.Health - before
end

return Damage
