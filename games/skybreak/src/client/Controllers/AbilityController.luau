--!strict
-- Q: tactical, Z: ultimate. The server owns cooldowns and charge (player
-- attributes TacticalReadyAt and UltCharge); this only sends the request with
-- where you are aiming and plays the movement half of dash abilities.

local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Legends = require(Shared.Defs.Legends)
local State = require(script.Parent.State)
local Movement = require(script.Parent.MovementController)
local Sounds = require(script.Parent.Sounds)

local Abilities = {}

local useRemote: RemoteEvent
local lastRequest = 0

function Abilities.tacticalRemaining(): number
	return math.max(0, State.myNum("TacticalReadyAt") - State.now())
end

function Abilities.ultCharge(): number
	return math.clamp(State.myNum("UltCharge"), 0, 1)
end

local function aim(range: number): (Vector3, Vector3, Vector3?)
	local head = State.head()
	local cam = workspace.CurrentCamera.CFrame
	local origin = if head then head.Position else cam.Position
	local hit = workspace:Raycast(cam.Position, cam.LookVector * range, State.rayParams())
	return origin, cam.LookVector, if hit then hit.Position else nil
end

local function use(slot: string)
	if not State.canAct() or State.moveMode == "skydive" or State.moveMode == "zipline" then
		return
	end
	if os.clock() - lastRequest < 0.25 then
		return
	end
	local legend = Legends.get(State.legend())
	if not legend then
		return
	end
	if slot == "tactical" then
		local remaining = Abilities.tacticalRemaining()
		if remaining > 0 then
			State.Notified:Fire(string.format("%s ready in %ds", legend.tactical.name, math.ceil(remaining)), "warn")
			return
		end
	else
		if Abilities.ultCharge() < 0.999 then
			State.Notified:Fire(string.format("%s at %d%%", legend.ultimate.name, math.floor(Abilities.ultCharge() * 100)), "warn")
			return
		end
	end
	lastRequest = os.clock()
	local def = if slot == "tactical" then legend.tactical else legend.ultimate
	local origin, dir, point = aim(math.max(60, def.maxRange + 20))
	useRemote:FireServer(slot, origin, dir, point)
end

function Abilities.init()
	useRemote = Net.event("UseAbility")

	Net.event("AbilityEvent").OnClientEvent:Connect(function(abilityId: any, data: any)
		if abilityId == "arc_dash" then
			Movement.dash()
		elseif abilityId == "jet_burst" then
			Movement.jetBurst()
		elseif abilityId == "deadeye" then
			local duration = if type(data) == "table" and type(data.duration) == "number" then data.duration else 12
			State.deadeyeUntil = State.now() + duration
		end
		Sounds.play("click", 0.8)
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or State.uiOpen() then
			return
		end
		if input.KeyCode == Enum.KeyCode.Q then
			use("tactical")
		elseif input.KeyCode == Enum.KeyCode.Z then
			use("ultimate")
		end
	end)
end

return Abilities
