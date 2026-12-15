--!strict
-- The shrinking ring. The whole schedule is decided when the ring starts;
-- the current round is published as attributes on ReplicatedStorage.MatchState
-- so clients can draw the exact same wall the server damages with.

local RunService = game:GetService("RunService")

local Combatants = require(script.Parent.Combatants)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local RingMath = require(Shared.Logic.RingMath)

type RingState = RingMath.RingState

local Ring = {}
local S: any

local schedule: { RingState } = {}
local current = 0
local active = false
local damageAcc = 0

local function now(): number
	return workspace:GetServerTimeNow()
end

local function publish()
	local state = S.Match.state()
	local round = schedule[current]
	state:SetAttribute("RingActive", active)
	state:SetAttribute("RingRounds", #schedule)
	if not round then
		state:SetAttribute("RingRound", 0)
		return
	end
	state:SetAttribute("RingRound", current)
	state:SetAttribute("RingX0", round.x0)
	state:SetAttribute("RingZ0", round.z0)
	state:SetAttribute("RingR0", round.r0)
	state:SetAttribute("RingX1", round.x1)
	state:SetAttribute("RingZ1", round.z1)
	state:SetAttribute("RingR1", round.r1)
	state:SetAttribute("RingShrinkStart", round.shrinkStart)
	state:SetAttribute("RingShrinkEnd", round.shrinkEnd)
	state:SetAttribute("RingDps", round.dps)
end

-- Builds every round. The first circle covers the whole map.
function Ring.begin(startTime: number, seed: number?)
	local rng = Random.new(seed or math.random(1, 2 ^ 30))
	local function rand(): number
		return rng:NextNumber()
	end
	table.clear(schedule)
	local cx, cz, r = 0, 0, Config.RING_START_RADIUS
	local t = startTime
	for _, round in Config.RING_ROUNDS do
		local nx, nz = RingMath.pickNextCenter(rand, cx, cz, r, round.radius, Config.RING_CENTER_LIMIT)
		local shrinkStart = t + Config.t(round.wait)
		local shrinkEnd = shrinkStart + Config.t(round.shrink)
		table.insert(schedule, {
			round = #schedule + 1,
			x0 = cx,
			z0 = cz,
			r0 = r,
			x1 = nx,
			z1 = nz,
			r1 = round.radius,
			shrinkStart = shrinkStart,
			shrinkEnd = shrinkEnd,
			dps = round.dps,
		})
		cx, cz, r = nx, nz, round.radius
		t = shrinkEnd
	end
	current = 1
	active = true
	damageAcc = 0
	publish()
end

function Ring.stop()
	active = false
	current = 0
	table.clear(schedule)
	publish()
end

function Ring.isActive(): boolean
	return active
end

-- Circle right now: x, z, radius.
function Ring.circle(): (number, number, number)
	local round = schedule[current]
	if not active or not round then
		return 0, 0, math.huge
	end
	return RingMath.circleAt(round, now())
end

-- Where the ring is heading (the next safe zone).
function Ring.target(): (number, number, number)
	local round = schedule[current]
	if not active or not round then
		return 0, 0, math.huge
	end
	return round.x1, round.z1, round.r1
end

function Ring.isInside(position: Vector3): boolean
	local x, z, r = Ring.circle()
	return RingMath.isInside(x, z, r, position.X, position.Z)
end

function Ring.dps(): number
	local round = schedule[current]
	return if round then round.dps else 0
end

-- Dev helper: start closing the current round now.
function Ring.skip()
	local round = schedule[current]
	if not round then
		return
	end
	local t = now()
	if t < round.shrinkStart then
		local shift = round.shrinkStart - t
		for i = current, #schedule do
			schedule[i].shrinkStart -= shift
			schedule[i].shrinkEnd -= shift
		end
		publish()
	end
end

local function step(dt: number)
	if not active then
		return
	end
	local t = now()
	local round = schedule[current]
	if round and t >= round.shrinkEnd and current < #schedule then
		current += 1
		publish()
		S.Match.broadcast("RingRound", { round = current })
	end
	damageAcc += dt
	if damageAcc < 1 then
		return
	end
	damageAcc -= 1
	local dps = Ring.dps()
	for _, c in Combatants.inMatch() do
		if c.state ~= "Dead" and not S.DropShip.isAboard(c) then
			local pos = Combatants.position(c)
			if pos and not Ring.isInside(pos) then
				S.Damage.apply(nil, c, dps, { source = "ring", bypassShield = true })
			end
		end
	end
end

function Ring.init(services)
	S = services
end

function Ring.start()
	RunService.Heartbeat:Connect(step)
end

return Ring
