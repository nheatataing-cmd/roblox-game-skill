--!strict
-- Squad formation, membership and elimination tracking.

local Combatants = require(script.Parent.Combatants)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)

type Combatant = Combatants.Combatant

export type Squad = {
	id: number,
	members: { Combatant },
	eliminated: boolean,
	placement: number,
	isBot: boolean,
}

local Squads = {}
local S: any

local squads: { [number]: Squad } = {}
local order: { Squad } = {}
local startedWith = 0

function Squads.init(services)
	S = services
end

function Squads.reset()
	table.clear(squads)
	table.clear(order)
	startedWith = 0
end

-- How many human squads to make from `count` players: aim for full squads but
-- always at least two squads when there are two or more humans, so friends
-- testing together still fight each other.
function Squads.humanSquadCount(count: number): number
	if count <= 0 then
		return 0
	end
	return math.max(math.ceil(count / Config.SQUAD_SIZE), math.min(count, 2))
end

function Squads.create(isBot: boolean): Squad
	local squad: Squad = {
		id = #order + 1,
		members = {},
		eliminated = false,
		placement = 0,
		isBot = isBot,
	}
	squads[squad.id] = squad
	table.insert(order, squad)
	startedWith = #order
	return squad
end

function Squads.addMember(squad: Squad, c: Combatant)
	table.insert(squad.members, c)
	c.squadId = squad.id
	Combatants.sync(c)
end

-- Splits players round-robin into squads. Returns the new squads.
function Squads.formHumanSquads(players: { Player }): { Squad }
	local count = Squads.humanSquadCount(#players)
	local created: { Squad } = {}
	for _ = 1, count do
		table.insert(created, Squads.create(false))
	end
	-- shuffle so squads differ between matches
	local shuffled = table.clone(players)
	for i = #shuffled, 2, -1 do
		local j = math.random(1, i)
		shuffled[i], shuffled[j] = shuffled[j], shuffled[i]
	end
	for i, player in shuffled do
		local squad = created[(i - 1) % count + 1]
		Squads.addMember(squad, Combatants.forPlayer(player))
	end
	return created
end

function Squads.get(id: number): Squad?
	return squads[id]
end

function Squads.all(): { Squad }
	return order
end

function Squads.of(c: Combatant): Squad?
	return squads[c.squadId]
end

function Squads.startedWith(): number
	return startedWith
end

function Squads.aliveSquads(): { Squad }
	local list = {}
	for _, squad in order do
		if not squad.eliminated then
			table.insert(list, squad)
		end
	end
	return list
end

function Squads.aliveCount(): number
	return #Squads.aliveSquads()
end

function Squads.alivePlayers(): number
	local n = 0
	for _, squad in order do
		if not squad.eliminated then
			for _, m in squad.members do
				if m.inMatch and m.state ~= "Dead" then
					n += 1
				end
			end
		end
	end
	return n
end

function Squads.hasHumansAlive(): boolean
	for _, squad in order do
		if not squad.eliminated and not squad.isBot then
			return true
		end
	end
	return false
end

-- Members still in the match who are standing (not downed or dead).
function Squads.standing(squad: Squad): { Combatant }
	local list = {}
	for _, m in squad.members do
		if m.inMatch and Combatants.isStanding(m) then
			table.insert(list, m)
		end
	end
	return list
end

function Squads.teammates(c: Combatant): { Combatant }
	local squad = squads[c.squadId]
	if not squad then
		return {}
	end
	local list = {}
	for _, m in squad.members do
		if m ~= c and m.inMatch then
			table.insert(list, m)
		end
	end
	return list
end

-- Players (not bots) in a squad, for sending squad-only events.
function Squads.playersOf(squadId: number): { Player }
	local squad = squads[squadId]
	local list = {}
	if not squad then
		return list
	end
	for _, m in squad.members do
		if m.player and m.player.Parent and m.inMatch then
			table.insert(list, m.player)
		end
	end
	return list
end

-- Called after any knock, death or disconnect. A squad with nobody standing
-- is eliminated: its downed members bleed out on the spot.
function Squads.evaluate(squad: Squad?)
	if not squad or squad.eliminated then
		return
	end
	if #Squads.standing(squad) > 0 then
		return
	end
	squad.placement = Squads.aliveCount()
	squad.eliminated = true
	for _, m in squad.members do
		if m.inMatch and m.state == "Downed" then
			S.Knockdown.kill(m, m.lastDamager, { source = "bleedout" })
		end
		-- banners of an eliminated squad can never be used
		m.bannerExpiresAt = nil
		Combatants.sync(m)
	end
	S.Match.onSquadEliminated(squad)
end

-- Removes a member that left the game mid-match.
function Squads.removeMember(c: Combatant)
	local squad = squads[c.squadId]
	if not squad then
		return
	end
	local index = table.find(squad.members, c)
	if index then
		table.remove(squad.members, index)
	end
	Squads.evaluate(squad)
end

return Squads
