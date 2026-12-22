--!strict
-- Knockdowns, bleedout, revives and deaths.
--
-- Lethal damage on a standing combatant knocks them down if a squadmate is
-- still standing. Downed players crawl, bleed out over time and can be
-- revived by a teammate holding the interact key. A squad with nobody standing
-- is wiped (handled by Squads.evaluate).

local RunService = game:GetService("RunService")

local Combatants = require(script.Parent.Combatants)
local Ragdoll = require(script.Parent.Ragdoll)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local RateLimiter = require(Shared.Util.RateLimiter)
local Weapons = require(Shared.Defs.Weapons)

type Combatant = Combatants.Combatant

type ReviveSession = {
	reviver: Combatant,
	target: Combatant,
	startedAt: number,
	duration: number,
}

local Knockdown = {}
local S: any

local sessions: { [Combatant]: ReviveSession } = {} -- keyed by reviver
local reviveRemote: RemoteEvent
local killFeed: RemoteEvent
local limiter = RateLimiter.new(6, 8)

local function now(): number
	return workspace:GetServerTimeNow()
end

local function feed(kind: string, killer: Combatant?, victim: Combatant, info: { [string]: any }?)
	local weaponName: string? = nil
	if info and type(info.weapon) == "string" then
		local def = Weapons.get(info.weapon)
		weaponName = if def then def.name else nil
	end
	killFeed:FireAllClients({
		kind = kind,
		killer = if killer then killer.name else nil,
		killerSquad = if killer then killer.squadId else 0,
		victim = victim.name,
		victimSquad = victim.squadId,
		weapon = weaponName,
		source = if info then info.source else nil,
	})
end

local function sendReviveState(c: Combatant, data: { [string]: any }?)
	if c.player and c.player.Parent then
		reviveRemote:FireClient(c.player, data)
	end
end

local function endSessionFor(target: Combatant)
	for reviver, session in sessions do
		if session.target == target then
			sessions[reviver] = nil
			sendReviveState(reviver, nil)
			sendReviveState(target, nil)
		end
	end
end

local function cancelSession(reviver: Combatant)
	local session = sessions[reviver]
	if session then
		sessions[reviver] = nil
		sendReviveState(reviver, nil)
		sendReviveState(session.target, nil)
	end
end

-- Returns true if the victim was knocked (false = they died outright).
function Knockdown.knock(victim: Combatant, attacker: Combatant?, info: { [string]: any }): boolean
	local squad = S.Squads.of(victim)
	local othersStanding = false
	if squad then
		for _, m in S.Squads.standing(squad) do
			if m ~= victim then
				othersStanding = true
				break
			end
		end
	end
	if not othersStanding then
		Knockdown.kill(victim, attacker, info)
		return false
	end

	victim.state = "Downed"
	victim.downedAt = now()
	cancelSession(victim)
	local humanoid = victim.humanoid
	if humanoid then
		humanoid.Health = Config.DOWNED_HEALTH
		humanoid.WalkSpeed = Config.DOWNED_SPEED
		humanoid.JumpHeight = 0
	end
	S.Inventory.cancelUse(victim)
	S.Inventory.cancelReload(victim)
	if attacker and attacker ~= victim then
		attacker.stats.knocks += 1
	end
	Combatants.sync(victim)
	feed("knock", attacker, victim, info)
	if victim.isBot then
		S.Bots.onDowned(victim)
	end
	S.Squads.evaluate(squad)
	return true
end

-- How hard each kind of hit throws the body, compared to a bullet.
local BLOW_STRENGTH = { explosion = 1.8, melee = 1.3, ability = 1.2 }

-- The shove a killing hit gives the body, or nil when it came from nowhere
-- in particular (the ring, bleeding out, a fall).
local function blowOf(victim: Combatant, attacker: Combatant?, info: { [string]: any }?): Ragdoll.Blow?
	local source = if info then info.source else nil
	if not info or source == "ring" or source == "bleedout" or source == "unknown" then
		return nil
	end
	local to = info.position or Combatants.position(victim)
	local from = info.fromPosition or (if attacker and attacker ~= victim then Combatants.position(attacker) else nil)
	if typeof(to) ~= "Vector3" or typeof(from) ~= "Vector3" then
		return nil
	end
	local flat = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	if flat.Magnitude < 0.1 then
		return nil
	end
	return { dir = flat.Unit, strength = BLOW_STRENGTH[source :: string] or 1 }
end

-- Finishes a combatant off. Creates their death box and banner.
function Knockdown.kill(victim: Combatant, attacker: Combatant?, info: { [string]: any }?)
	if victim.state == "Dead" then
		return
	end
	local position = Combatants.position(victim)
	local blow = blowOf(victim, attacker, info)
	local wasDowned = victim.state == "Downed"
	victim.state = "Dead"
	cancelSession(victim)
	endSessionFor(victim)

	-- kill credit: the attacker, or whoever hurt them last (ring kills etc.)
	local killer = attacker
	if (not killer or killer == victim) and victim.lastDamager and os.clock() - victim.lastDamagedAt < 20 then
		killer = victim.lastDamager
	end
	if killer and killer ~= victim and Combatants.isEnemy(killer, victim) then
		killer.stats.kills += 1
		Combatants.sync(killer)
	else
		killer = nil
	end

	-- death box with everything they carried + their banner
	local squad = S.Squads.of(victim)
	local banners: { Combatant } = {}
	if victim.player and squad and not squad.eliminated then
		victim.bannerExpiresAt = now() + Config.BANNER_SECONDS
		table.insert(banners, victim)
	end
	-- banners this player was carrying go into their box too
	for _, carried in victim.carriedBanners do
		if carried.state == "Dead" and carried.inMatch then
			carried.bannerHolder = nil
			carried.bannerExpiresAt = now() + Config.BANNER_SECONDS
			Combatants.sync(carried)
			table.insert(banners, carried)
		end
	end
	victim.carriedBanners = {}

	local entries = S.Inventory.toEntries(victim)
	if position then
		-- the body falls away from the shooter, so the box goes on the
		-- shooter's side instead of under it
		local at = position
		if blow then
			local beside = position - blow.dir * 2.5
			if S.World.hasLineOfSight(position, beside) then
				at = beside
			end
		end
		local box = S.Loot.createDeathBox(victim, at, entries, banners)
		if box then
			S.Respawn.onBoxCreated(box)
		end
	end
	S.Inventory.clear(victim)

	feed("kill", killer, victim, info)
	Combatants.sync(victim)

	-- ragdoll and clean up the body
	local humanoid = victim.humanoid
	local character = victim.character
	if character then
		Ragdoll.fall(character, blow, wasDowned)
	end
	if humanoid and humanoid.Health > 0 then
		humanoid.Health = 0
	end
	if character then
		task.delay(Config.CORPSE_SECONDS, function()
			if character.Parent then
				character:Destroy()
			end
		end)
	end
	if victim.isBot then
		S.Bots.onDeath(victim)
	end
	S.Match.onCombatantDied(victim, killer)
	S.Squads.evaluate(squad)
end

-- The Humanoid died without going through Damage (void, reset button...).
function Knockdown.onHumanoidDied(c: Combatant)
	if not c.inMatch or c.state == "Dead" or c.isDummy then
		return
	end
	Knockdown.kill(c, c.lastDamager, { source = "unknown" })
end

--------------------------------------------------------------------------------
-- Revives
--------------------------------------------------------------------------------
function Knockdown.reviveTime(reviver: Combatant): number
	return if reviver.legendId == "patch" then Config.REVIVE_TIME * 0.5 else Config.REVIVE_TIME
end

function Knockdown.startRevive(reviver: Combatant, target: Combatant): boolean
	if not Combatants.isStanding(reviver) or target.state ~= "Downed" then
		return false
	end
	if reviver.squadId ~= target.squadId or reviver == target then
		return false
	end
	local a, b = Combatants.position(reviver), Combatants.position(target)
	if not a or not b or (a - b).Magnitude > Config.REVIVE_DISTANCE then
		return false
	end
	for _, s in sessions do
		if s.target == target then
			return false
		end
	end
	cancelSession(reviver)
	S.Inventory.cancelUse(reviver)
	local session: ReviveSession = {
		reviver = reviver,
		target = target,
		startedAt = now(),
		duration = Knockdown.reviveTime(reviver),
	}
	sessions[reviver] = session
	sendReviveState(reviver, { role = "reviver", other = target.name, endsAt = session.startedAt + session.duration, duration = session.duration })
	sendReviveState(target, { role = "target", other = reviver.name, endsAt = session.startedAt + session.duration, duration = session.duration })
	return true
end

function Knockdown.cancelRevive(reviver: Combatant)
	cancelSession(reviver)
end

function Knockdown.isBeingRevived(target: Combatant): boolean
	for _, s in sessions do
		if s.target == target then
			return true
		end
	end
	return false
end

local function completeRevive(session: ReviveSession)
	local target = session.target
	local reviver = session.reviver
	sessions[reviver] = nil
	sendReviveState(reviver, nil)
	sendReviveState(target, nil)
	if target.state ~= "Downed" then
		return
	end
	target.state = "Alive"
	target.shield = 0
	local humanoid = target.humanoid
	if humanoid then
		humanoid.Health = Config.REVIVE_HEALTH
		humanoid.WalkSpeed = Config.WALK_SPEED
		humanoid.JumpHeight = 7.2
	end
	reviver.stats.revives += 1
	Combatants.sync(target)
	S.Weapons.refreshHeld(target)
	if target.isBot then
		S.Bots.onRevived(target)
	end
	if target.player then
		S.Match.notify(target.player, `Revived by {reviver.name}`, "good")
	end
end

local function step(dt: number)
	local t = now()
	-- bleedout
	for _, c in Combatants.inMatch() do
		if c.state == "Downed" and not Knockdown.isBeingRevived(c) then
			local humanoid = c.humanoid
			if humanoid then
				local drain = Config.DOWNED_HEALTH / Config.BLEEDOUT_SECONDS * dt
				local health = humanoid.Health - drain
				if health <= 0 then
					Knockdown.kill(c, c.lastDamager, { source = "bleedout" })
				else
					humanoid.Health = health
				end
			end
		end
	end
	-- revive sessions
	for reviver, session in sessions do
		local target = session.target
		local a, b = Combatants.position(reviver), Combatants.position(target)
		local broken = not Combatants.isStanding(reviver)
			or target.state ~= "Downed"
			or not a
			or not b
			or (a - b).Magnitude > Config.REVIVE_DISTANCE + 4
		if broken then
			cancelSession(reviver)
		elseif t >= session.startedAt + session.duration then
			completeRevive(session)
		end
	end
end

function Knockdown.reset()
	for reviver in sessions do
		cancelSession(reviver)
	end
	table.clear(sessions)
end

function Knockdown.init(services)
	S = services
	reviveRemote = Net.event("ReviveState")
	killFeed = Net.event("KillFeed")

	Net.event("Revive").OnServerEvent:Connect(function(player, action, targetCharacter)
		if not limiter:Check(player) then
			return
		end
		local reviver = Combatants.getByPlayer(player)
		if not reviver then
			return
		end
		if action == "start" then
			if typeof(targetCharacter) ~= "Instance" then
				return
			end
			local target = Combatants.fromInstance(targetCharacter :: Instance)
			if target then
				Knockdown.startRevive(reviver, target)
			end
		elseif action == "stop" then
			Knockdown.cancelRevive(reviver)
		end
	end)

	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator >= 0.1 then
			step(accumulator)
			accumulator = 0
		end
	end)
end

return Knockdown
