--!strict
-- Over-the-shoulder third person camera, plus the drop ship, skydive and
-- spectator views. Owns the mouse: locked to the center while playing, free
-- while a menu is open. Also turns the character to face where the camera
-- looks, like most shooters.

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local State = require(script.Parent.State)

local CameraController = {}

local camera = workspace.CurrentCamera
local yaw = 0
local pitch = -0.12
local pendingPitch = 0
local pendingYaw = 0
local recoverable = 0
local lastKick = 0
local shakeAmount = 0
-- getting hit snaps the view away from the hit and springs it back
local punch = Vector3.zero -- pitch, yaw, roll (radians)
local punchVelocity = Vector3.zero
local PUNCH_STIFFNESS = 180
local PUNCH_DAMPING = 16
local PUNCH_LIMIT = math.rad(8)
local distance = 10
local fov = Config.DEFAULT_FOV
local lastFocus: Vector3? = nil
local mode = "idle"

local SENSITIVITY = math.rad(0.3) -- radians per pixel at the default FOV
local PITCH_LIMIT = math.rad(80)

local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude
params.IgnoreWater = true

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

function CameraController.yaw(): number
	return yaw
end

function CameraController.pitch(): number
	return pitch
end

function CameraController.mode(): string
	return mode
end

-- Flat forward/right vectors of the camera's yaw.
function CameraController.flatLook(): Vector3
	return Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
end

function CameraController.flatRight(): Vector3
	return Vector3.new(math.cos(yaw), 0, -math.sin(yaw))
end

-- Recoil: degrees up and sideways, applied over a few frames. Part of the
-- vertical kick recovers on its own once you stop shooting.
function CameraController.kick(upDegrees: number, sideDegrees: number)
	pendingPitch += math.rad(upDegrees)
	pendingYaw += math.rad(sideDegrees)
	recoverable += math.rad(upDegrees) * 0.5
	lastKick = os.clock()
end

function CameraController.shake(amount: number)
	shakeAmount = math.max(shakeAmount, amount)
end

-- A hit from `fromPosition` (or nowhere in particular): hits from the front
-- tip the view up, from the side turn and roll it away from the shooter.
function CameraController.punch(fromPosition: Vector3?, amount: number)
	local strength = math.clamp(amount / 40, 0.15, 1)
	local travel = Vector3.new(0, 0, 1)
	if fromPosition and lastFocus then
		local d = camera.CFrame:VectorToObjectSpace(lastFocus - fromPosition)
		local flat = Vector3.new(d.X, 0, d.Z)
		if flat.Magnitude > 0.05 then
			travel = flat.Unit
		end
	end
	local side = (math.random() - 0.5) * 0.25
	punchVelocity += Vector3.new(travel.Z * 1.1 + 0.25, -travel.X * 0.8 + side, -travel.X * 1.2 + side) * strength
end

local function stepPunch(dt: number)
	local remaining = math.min(dt, 0.1)
	while remaining > 0 do
		local h = math.min(remaining, 1 / 120)
		punchVelocity += (-punch * PUNCH_STIFFNESS - punchVelocity * PUNCH_DAMPING) * h
		punch += punchVelocity * h
		remaining -= h
	end
	punch = Vector3.new(
		math.clamp(punch.X, -PUNCH_LIMIT, PUNCH_LIMIT),
		math.clamp(punch.Y, -PUNCH_LIMIT, PUNCH_LIMIT),
		math.clamp(punch.Z, -PUNCH_LIMIT, PUNCH_LIMIT)
	)
	if punch.Magnitude < 1e-4 and punchVelocity.Magnitude < 1e-3 then
		punch = Vector3.zero
		punchVelocity = Vector3.zero
	end
end

-- Walls and scopes push the camera right up to the player's back. Fade the
-- body out before a backpack fills the screen. Only this client sees it.
local FADE_START = 3.6
local FADE_END = 2.4
local faded = 0

local function fadeBody(character: Model?, cameraDistance: number)
	local amount = math.clamp((FADE_START - cameraDistance) / (FADE_START - FADE_END), 0, 1)
	if character and (amount > 0 or faded > 0) then
		for _, d in character:GetDescendants() do
			if d:IsA("BasePart") then
				d.LocalTransparencyModifier = amount
			end
		end
	end
	faded = amount
end

function CameraController.faceDirection(dir: Vector3)
	local flat = Vector3.new(dir.X, 0, dir.Z)
	if flat.Magnitude > 1e-3 then
		yaw = math.atan2(-flat.X, -flat.Z)
	end
end

--------------------------------------------------------------------------------
-- Spectating
--------------------------------------------------------------------------------
local function livingTeammates(): { Model }
	local list = {}
	for _, m in State.teammates() do
		local hum = m:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 then
			table.insert(list, m)
		end
	end
	return list
end

local function spectateTarget(): Model?
	local current = State.spectating
	if current and current.Parent then
		local hum = current:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 then
			return current
		end
	end
	local list = livingTeammates()
	if #list > 0 then
		State.spectating = list[1]
		return list[1]
	end
	State.spectating = nil
	local killer = State.killer
	if killer and killer.Parent then
		return killer
	end
	return nil
end

function CameraController.cycleSpectate()
	local list = livingTeammates()
	if #list == 0 then
		return
	end
	local index = table.find(list, State.spectating :: any) or 0
	State.spectating = list[index % #list + 1]
end

function CameraController.spectateTarget(): Model?
	if mode ~= "spectate" then
		return nil
	end
	return spectateTarget()
end

--------------------------------------------------------------------------------
-- Update
--------------------------------------------------------------------------------
local function computeMode(): string
	if State.aboard() then
		return "ship"
	end
	local root = State.root()
	local hum = State.humanoid()
	if State.inMatch() and (State.myState() == "Dead" or not root or not hum or hum.Health <= 0) then
		return "spectate"
	end
	if root and hum and hum.Health > 0 then
		return "play"
	end
	return "idle"
end

local function update(dt: number)
	camera.CameraType = Enum.CameraType.Scriptable
	mode = computeMode()

	local free = State.uiOpen()
	UserInputService.MouseBehavior = if free then Enum.MouseBehavior.Default else Enum.MouseBehavior.LockCenter
	UserInputService.MouseIconEnabled = free

	if not free then
		local delta = UserInputService:GetMouseDelta()
		local sens = SENSITIVITY * (fov / Config.DEFAULT_FOV)
		yaw -= delta.X * sens
		pitch -= delta.Y * sens
	end

	-- recoil
	local k = math.min(1, dt * 28)
	pitch += pendingPitch * k
	yaw += pendingYaw * k
	pendingPitch *= 1 - k
	pendingYaw *= 1 - k
	if os.clock() - lastKick > 0.14 and recoverable > 0 then
		local step = math.min(recoverable, recoverable * dt * 6 + dt * 0.01)
		pitch -= step
		recoverable -= step
	end
	pitch = math.clamp(pitch, -PITCH_LIMIT, PITCH_LIMIT)

	local rot = CFrame.fromEulerAnglesYXZ(pitch, yaw, 0)
	local targetFov = Config.DEFAULT_FOV
	local focus: Vector3? = nil
	local wantDistance = 10
	local shoulder = Vector3.zero
	local ignore: { Instance } = { State.fxFolder }
	local character = State.character()
	if character then
		table.insert(ignore, character)
	end

	if mode == "ship" then
		focus = State.shipPosition() or lastFocus
		wantDistance = 75
		targetFov = 70
	elseif mode == "spectate" then
		local target = spectateTarget()
		local r = if target then State.rootOf(target) else nil
		if target and r then
			focus = r.Position + Vector3.new(0, 2, 0)
			table.insert(ignore, target)
		else
			focus = lastFocus
		end
		wantDistance = 14
		shoulder = Vector3.new(1.5, 0.5, 0)
	elseif mode == "play" then
		local root = State.root() :: BasePart
		local moveMode = State.moveMode
		local height = 1.9
		if State.isDowned() then
			height = 0.1
		elseif moveMode == "crouch" then
			height = 0.9
		elseif moveMode == "slide" then
			height = 0.5
		end
		focus = root.Position + Vector3.new(0, height, 0)
		local ads = State.adsAlpha
		if moveMode == "skydive" then
			wantDistance = 16
			shoulder = Vector3.new(0, 2.5, 0)
			targetFov = Config.DEFAULT_FOV + 10
		else
			wantDistance = lerp(9.5, if State.scoped then 2 else 4.6, ads)
			shoulder = Vector3.new(lerp(2.3, 1.5, ads), lerp(0.4, 0.3, ads), 0)
			local hipFov = Config.DEFAULT_FOV
				+ (if State.sprinting then 5 else 0)
				+ (if moveMode == "slide" then 8 else 0)
			targetFov = lerp(hipFov, State.adsFov, ads)
		end
	end

	if focus then
		lastFocus = focus
		distance = lerp(distance, wantDistance, math.min(1, dt * 10))
		local desired = (CFrame.new(focus) * rot * CFrame.new(shoulder.X, shoulder.Y, distance)).Position
		local offset = desired - focus
		params.FilterDescendantsInstances = ignore
		local pos = desired
		if offset.Magnitude > 0.05 then
			local hit = workspace:Spherecast(focus, 0.45, offset, params)
			if hit then
				pos = focus + offset.Unit * math.max(0.3, hit.Distance - 0.1)
			end
		end
		local cf = CFrame.new(pos) * rot
		stepPunch(dt)
		if punch ~= Vector3.zero then
			cf *= CFrame.Angles(punch.X, punch.Y, punch.Z)
		end
		if shakeAmount > 0.0005 then
			cf *= CFrame.Angles((math.random() - 0.5) * shakeAmount, (math.random() - 0.5) * shakeAmount, 0)
			shakeAmount = math.max(0, shakeAmount - dt * 0.6)
		end
		camera.CFrame = cf
		fadeBody(character, if mode == "play" then (pos - focus).Magnitude else math.huge)
	end

	fov = lerp(fov, targetFov, math.min(1, dt * 12))
	camera.FieldOfView = fov

	-- Face the camera direction (not while riding a zipline: that sets its own).
	local hum = State.humanoid()
	local root = State.root()
	if mode == "play" and hum and root and not root.Anchored and State.moveMode ~= "zipline" then
		hum.AutoRotate = false
		local look = Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
		root.CFrame = CFrame.lookAt(root.Position, root.Position + look)
	end
end

function CameraController.init()
	RunService:BindToRenderStep("SkybreakCamera", Enum.RenderPriority.Camera.Value + 1, update)

	State.DamageTaken:Connect(function(from: any, amount: any, source: any)
		-- ring and bleed-out ticks don't come from anywhere
		if source == "ring" or source == "bleedout" or type(amount) ~= "number" then
			return
		end
		CameraController.punch(if typeof(from) == "Vector3" then from else nil, amount)
	end)

	State.player.CharacterAdded:Connect(function(character)
		-- face the way the spawn points us once the server has placed us
		task.delay(0.2, function()
			local root = character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") and State.player.Character == character then
				CameraController.faceDirection(root.CFrame.LookVector)
				pitch = -0.1
			end
		end)
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or State.uiOpen() then
			return
		end
		if mode == "spectate" and input.UserInputType == Enum.UserInputType.MouseButton1 then
			CameraController.cycleSpectate()
		end
	end)
end

return CameraController
