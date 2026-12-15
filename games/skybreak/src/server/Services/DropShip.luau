--!strict
-- The drop ship. It flies a straight line across the map; squads jump in
-- formation behind their jumpmaster, and anyone still aboard is thrown out
-- before the ship leaves the map. Also handles jump towers and launch pads
-- (both "redeploy" you into a skydive).
--
-- While aboard, player characters wait anchored in a hangar under the lobby;
-- clients draw the ship and follow it with the camera from replicated numbers.

local RunService = game:GetService("RunService")

local Combatants = require(script.Parent.Combatants)
local Squads = require(script.Parent.Squads)
local World = require(script.Parent.World)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local RateLimiter = require(Shared.Util.RateLimiter)
local MapLayout = require(Shared.Map.MapLayout)

type Combatant = Combatants.Combatant
type Squad = Squads.Squad

type Formation = { leader: Combatant?, members: { Combatant } }
type BotDrop = { squad: Squad, at: number, target: Vector3 }

local DropShip = {}
local S: any

local aboard: { [Combatant]: boolean } = {}
local formations: { [number]: Formation } = {}
local botDrops: { BotDrop } = {}
local active = false
local pathA = Vector3.zero
local pathB = Vector3.zero
local t0 = 0
local flightTime = 1
local openAt = 0
local ejectAt = 0
local skydiveRemote: RemoteEvent
local limiter = RateLimiter.new(3, 5)

-- Where followers sit relative to the jumpmaster (leader's local space).
local OFFSETS = {
	Vector3.new(-7, 1.5, 7),
	Vector3.new(7, 1.5, 7),
	Vector3.new(0, 3, 13),
}

local function now(): number
	return workspace:GetServerTimeNow()
end

function DropShip.positionAt(t: number): Vector3
	local a = math.clamp((t - t0) / flightTime, 0, 1)
	return pathA:Lerp(pathB, a)
end

function DropShip.direction(): Vector3
	local d = pathB - pathA
	return if d.Magnitude > 0 then d.Unit else Vector3.new(0, 0, -1)
end

function DropShip.isAboard(c: Combatant): boolean
	return aboard[c] == true
end

function DropShip.isActive(): boolean
	return active
end

function DropShip.duration(): number
	return flightTime
end

local function insideMap(p: Vector3): boolean
	local m = Config.MAP_HALF_SIZE - 70
	return math.abs(p.X) <= m and math.abs(p.Z) <= m
end

local function syncPlayer(c: Combatant)
	local player = c.player
	if not player or not player.Parent then
		return
	end
	player:SetAttribute("Aboard", aboard[c] == true)
	local f = formations[c.squadId]
	player:SetAttribute("Jumpmaster", f ~= nil and f.leader == c and aboard[c] == true)
	player:SetAttribute("InFormation", f ~= nil and table.find(f.members, c) ~= nil)
end

local function publish()
	local state = S.Match.state()
	state:SetAttribute("ShipActive", active)
	state:SetAttribute("ShipAX", pathA.X)
	state:SetAttribute("ShipAZ", pathA.Z)
	state:SetAttribute("ShipBX", pathB.X)
	state:SetAttribute("ShipBZ", pathB.Z)
	state:SetAttribute("ShipY", pathA.Y)
	state:SetAttribute("ShipT0", t0)
	state:SetAttribute("ShipDuration", flightTime)
	state:SetAttribute("ShipOpenAt", openAt)
	state:SetAttribute("ShipEjectAt", ejectAt)
end

-- Picks a landing spot for an all-bot squad: somewhere inside a random POI.
local function botLandingSpot(): Vector3
	local poi = MapLayout.POIS[math.random(1, #MapLayout.POIS)]
	local a = math.random() * math.pi * 2
	local r = math.random() * poi.radius * 0.55
	return Vector3.new(poi.x + math.cos(a) * r, 0, poi.z + math.sin(a) * r)
end

-- Starts the flight. squads = every squad in the match.
function DropShip.begin(squads: { Squad }, startTime: number)
	table.clear(aboard)
	table.clear(formations)
	table.clear(botDrops)

	local angle = math.random() * math.pi * 2
	local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
	local perp = Vector3.new(-dir.Z, 0, dir.X)
	local offset = perp * ((math.random() * 2 - 1) * 250)
	local half = Config.DROPSHIP.HALF_PATH
	local up = Vector3.new(0, Config.DROPSHIP.HEIGHT, 0)
	pathA = offset - dir * half + up
	pathB = offset + dir * half + up
	flightTime = (pathB - pathA).Magnitude / Config.DROPSHIP.SPEED
	t0 = startTime

	-- the jump window is the part of the path that is over the map
	local first: number? = nil
	local last: number? = nil
	for i = 0, 400 do
		local a = i / 400
		if insideMap(pathA:Lerp(pathB, a)) then
			first = first or a
			last = a
		end
	end
	local firstA = math.max(first or 0.3, Config.DROPSHIP.JUMP_OPEN)
	local lastA = math.max(last or 0.7, firstA + 0.05)
	openAt = t0 + flightTime * firstA
	ejectAt = t0 + flightTime * lastA

	for _, squad in squads do
		local f: Formation = { leader = nil, members = {} }
		for _, m in squad.members do
			if m.inMatch then
				aboard[m] = true
				table.insert(f.members, m)
				if m.player and not f.leader then
					f.leader = m
				end
			end
		end
		formations[squad.id] = f
		if not f.leader then
			-- all-bot squad: jump when the ship passes closest to their spot
			local target = botLandingSpot()
			local ab = pathB - pathA
			local along = (Vector3.new(target.X, pathA.Y, target.Z) - pathA):Dot(ab) / ab:Dot(ab)
			local a = math.clamp(along, firstA, lastA)
			table.insert(botDrops, {
				squad = squad,
				at = math.clamp(t0 + flightTime * a + (math.random() * 2 - 1), openAt, ejectAt),
				target = target,
			})
		end
	end
	active = true
	publish()
	for c in aboard do
		syncPlayer(c)
	end
end

local function eject(c: Combatant, position: Vector3, leader: Combatant?, offset: Vector3, target: Vector3?)
	aboard[c] = nil
	if c.isBot then
		-- building the bot's body yields (CreateHumanoidModelFromDescriptionAsync),
		-- and eject runs inside the Heartbeat step: never yield there, or the next
		-- Heartbeat re-enters step while this one is half done
		task.spawn(S.Bots.dropMember, c, position, leader, offset, target)
		return
	end
	local character = c.character
	local root = c.root
	if not character or not root then
		syncPlayer(c)
		return
	end
	local dir = DropShip.direction()
	local spot = position
	if leader then
		spot = (CFrame.lookAt(position, position + dir) * CFrame.new(offset)).Position
	end
	root.Anchored = false
	character:PivotTo(CFrame.lookAt(spot, spot + dir))
	root.AssemblyLinearVelocity = dir * 20
	syncPlayer(c)
	if c.player then
		character:SetAttribute("Move", "skydive")
		skydiveRemote:FireClient(c.player, {
			mode = "drop",
			leader = if leader then leader.character else nil,
			offset = offset,
		})
	end
end

-- Ejects a whole formation together, the leader first.
local function ejectFormation(f: Formation, position: Vector3)
	local leader = f.leader
	if leader and not aboard[leader] then
		leader = nil
	end
	if not leader then
		for _, m in f.members do
			if aboard[m] and m.player then
				leader = m
				break
			end
		end
	end
	local i = 0
	if leader then
		eject(leader, position, nil, Vector3.zero, nil)
	end
	for _, m in f.members do
		if aboard[m] and m ~= leader then
			i += 1
			eject(m, position, leader, OFFSETS[i] or Vector3.new(i * 4, 2, 10), nil)
		end
	end
	table.clear(f.members)
end

function DropShip.jump(c: Combatant)
	if not active or not aboard[c] then
		return
	end
	local t = now()
	if t < openAt then
		if c.player then
			S.Match.notify(c.player, "Doors aren't open yet", "warn")
		end
		return
	end
	local position = DropShip.positionAt(t) - Vector3.new(0, 14, 0)
	local f = formations[c.squadId]
	if f and f.leader == c then
		ejectFormation(f, position)
		return
	end
	if f then
		local index = table.find(f.members, c)
		if index then
			table.remove(f.members, index)
		end
	end
	eject(c, position, nil, Vector3.zero, nil)
end

function DropShip.leaveFormation(c: Combatant)
	local f = formations[c.squadId]
	if not f or f.leader == c then
		return
	end
	local index = table.find(f.members, c)
	if index then
		table.remove(f.members, index)
		syncPlayer(c)
		if c.player then
			S.Match.notify(c.player, "You left the formation. Jump when ready.", "info")
		end
	end
end

-- Jump towers and launch pads: throw the combatant up into a skydive.
function DropShip.redeploy(c: Combatant, kind: string)
	local velocity = if kind == "tower" then Config.JUMP_TOWER_VELOCITY else Config.LAUNCH_PAD_VELOCITY
	if c.isBot then
		S.Bots.launch(c, velocity)
	elseif c.player then
		if c.character then
			c.character:SetAttribute("Move", "skydive")
		end
		skydiveRemote:FireClient(c.player, { mode = "launch", velocity = velocity })
	end
end

local function step()
	if not active then
		return
	end
	local t = now()
	-- take the due drops out first, then eject them
	local due = {}
	for i = #botDrops, 1, -1 do
		if t >= botDrops[i].at then
			table.insert(due, table.remove(botDrops, i))
		end
	end
	for _, drop in due do
		local position = DropShip.positionAt(t) - Vector3.new(0, 14, 0)
		local leader: Combatant? = nil
		local n = 0
		for _, m in drop.squad.members do
			if aboard[m] then
				if not leader then
					leader = m
					eject(m, position, nil, Vector3.zero, drop.target)
				else
					n += 1
					eject(m, position + Vector3.new(n * 5, 0, n * 3), leader, OFFSETS[n] or Vector3.zero, drop.target)
				end
			end
		end
		local f = formations[drop.squad.id]
		if f then
			table.clear(f.members)
		end
	end
	if t >= ejectAt then
		local position = DropShip.positionAt(t) - Vector3.new(0, 14, 0)
		for _, f in formations do
			ejectFormation(f, position)
		end
		local rest = {}
		for c in aboard do
			table.insert(rest, c)
		end
		for _, c in rest do
			if aboard[c] then
				eject(c, position, nil, Vector3.zero, if c.isBot then position else nil)
			end
		end
	end
	if t >= t0 + flightTime then
		active = false
		publish()
	end
end

function DropShip.reset()
	active = false
	table.clear(aboard)
	table.clear(formations)
	table.clear(botDrops)
	publish()
end

function DropShip.forget(c: Combatant)
	aboard[c] = nil
	for _, f in formations do
		local index = table.find(f.members, c)
		if index then
			table.remove(f.members, index)
		end
		if f.leader == c then
			f.leader = nil
			for _, m in f.members do
				if m.player then
					f.leader = m
					syncPlayer(m)
					break
				end
			end
		end
	end
end

local function setupJumpTowers()
	for _, inst in World.tagged("JumpTower") do
		if not inst:IsA("Model") then
			continue
		end
		local pad = (inst :: Model).PrimaryPart
		if not pad or pad:FindFirstChild("Launch") then
			continue
		end
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "Launch"
		prompt.ActionText = "Launch"
		prompt.ObjectText = "Jump Tower"
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
		prompt.HoldDuration = 0.4
		prompt.MaxActivationDistance = 9
		prompt.RequiresLineOfSight = false
		prompt.Parent = pad
		prompt.Triggered:Connect(function(player)
			local c = Combatants.getByPlayer(player)
			if not c or not c.inMatch or not Combatants.isStanding(c) or not c.root then
				return
			end
			if (c.root.Position - pad.Position).Magnitude > 14 then
				return
			end
			DropShip.redeploy(c, "tower")
		end)
	end
end

function DropShip.init(services)
	S = services
	skydiveRemote = Net.event("Skydive")

	Net.event("ShipJump").OnServerEvent:Connect(function(player)
		if not limiter:Check(player) then
			return
		end
		local c = Combatants.getByPlayer(player)
		if c then
			DropShip.jump(c)
		end
	end)

	Net.event("LeaveFormation").OnServerEvent:Connect(function(player)
		if not limiter:Check(player) then
			return
		end
		local c = Combatants.getByPlayer(player)
		if c and aboard[c] then
			DropShip.leaveFormation(c)
		end
	end)
end

function DropShip.start()
	setupJumpTowers()
	RunService.Heartbeat:Connect(step)
end

return DropShip
