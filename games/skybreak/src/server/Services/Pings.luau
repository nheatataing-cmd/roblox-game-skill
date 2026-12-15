--!strict
-- Squad pings: "go here", "enemy spotted", "loot here". The server only
-- validates and relays to the pinging player's squad.

local Combatants = require(script.Parent.Combatants)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Net = require(Shared.Net)
local Validate = require(Shared.Util.Validate)
local RateLimiter = require(Shared.Util.RateLimiter)

local Pings = {}
local S: any

local KINDS = {
	location = true,
	enemy = true,
	loot = true,
	danger = true,
	going = true,
}

local limiter = RateLimiter.new(2, 4)
local pingRemote: RemoteEvent

local function labelFor(kind: string, target: Instance?, c: Combatants.Combatant): (string?, Instance?)
	if not target then
		return nil, nil
	end
	if kind == "loot" then
		local current: Instance? = target
		while current and current ~= workspace do
			local name = current:GetAttribute("LootName")
			if type(name) == "string" then
				return name, current
			end
			local owner = current:GetAttribute("Owner")
			if type(owner) == "string" then
				return `{owner}'s box`, current
			end
			current = current.Parent
		end
	elseif kind == "enemy" then
		local other = Combatants.fromInstance(target)
		if other and Combatants.isEnemy(c, other) then
			return "Enemy", other.character
		end
	end
	return nil, nil
end

function Pings.init(services)
	S = services
	pingRemote = Net.event("PingEvent")
	Net.event("Ping").OnServerEvent:Connect(function(player, kind, position, target)
		if not limiter:Check(player) then
			return
		end
		if type(kind) ~= "string" or not KINDS[kind] or not Validate.vector3(position, 100000) then
			return
		end
		local c = Combatants.getByPlayer(player)
		if not c or c.state == "Dead" then
			return
		end
		local targetInstance: Instance? = nil
		if typeof(target) == "Instance" then
			local inst = target :: Instance
			if inst:IsDescendantOf(workspace) then
				targetInstance = inst
			end
		end
		local label, anchor = labelFor(kind, targetInstance, c)
		if kind == "enemy" and not anchor then
			kind = "danger" -- pinged at nothing in particular
		end
		local data = {
			from = c.name,
			kind = kind,
			pos = position,
			label = label,
			anchor = anchor,
		}
		local recipients = if c.inMatch and c.squadId ~= 0 then S.Squads.playersOf(c.squadId) else { player }
		for _, p in recipients do
			pingRemote:FireClient(p, data)
		end
	end)
end

return Pings
