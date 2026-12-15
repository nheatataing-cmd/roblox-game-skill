--!strict
-- Movement: sprint, crouch, slide, mantle, ziplines, skydiving (including
-- following the jumpmaster in a squad formation), jump-tower launches,
-- Kestrel's glide and the dash abilities.
--
-- Roblox gives each player network ownership of their own character, so all
-- of this is plain local physics that replicates on its own. The server only
-- hears which pose to show others (MoveState).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(script.Parent.State)
local CameraController = require(script.Parent.CameraController)

local Movement = {}

local player = Players.LocalPlayer
local moveStateRemote: RemoteEvent
local shipJumpRemote: RemoteEvent
local leaveFormationRemote: RemoteEvent

local controls: any = nil

local sprintHeld = false
local crouchHeld = false
local crouchToggled = false
local jumpHeld = false
local promptsShown = 0
local baseJumpHeight = 7.2
local sentPose = "stand"

type Slide = { active: boolean, dir: Vector3, speed: number, started: number }
type Mantle = { active: boolean, target: Vector3, started: number }
type Zip = { active: boolean, a: Vector3, b: Vector3, s: number, sign: number, length: number }
type Sky = {
	active: boolean,
	started: number,
	launch: boolean,
	leader: Model?,
	offset: Vector3,
	following: boolean,
	stuckFor: number,
}

local slide: Slide = { active = false, dir = Vector3.zero, speed = 0, started = 0 }
local lastSlideEnd = 0
local mantle: Mantle = { active = false, target = Vector3.zero, started = 0 }
local zip: Zip = { active = false, a = Vector3.zero, b = Vector3.zero, s = 0, sign = 1, length = 1 }
local sky: Sky = {
	active = false,
	started = 0,
	launch = false,
	leader = nil,
	offset = Vector3.zero,
	following = false,
	stuckFor = 0,
}
local dashUntil = 0
local dashVelocity = Vector3.zero

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
local function moveVector(): Vector3
	if controls then
		local ok, v = pcall(function()
			return controls:GetMoveVector()
		end)
		if ok and typeof(v) == "Vector3" then
			return v
		end
	end
	local x, z = 0, 0
	if UserInputService:IsKeyDown(Enum.KeyCode.W) then
		z -= 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.S) then
		z += 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) then
		x -= 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.D) then
		x += 1
	end
	return Vector3.new(x, 0, z)
end

local function wishDirection(): Vector3
	local mv = moveVector()
	local dir = CameraController.flatLook() * -mv.Z + CameraController.flatRight() * mv.X
	return if dir.Magnitude > 1e-3 then dir.Unit else Vector3.zero
end

local function setMode(mode: string)
	State.moveMode = mode
	local pose = if mode == "mantle" then "stand" else mode
	local character = State.character()
	if character then
		character:SetAttribute("Move", pose)
	end
	if pose ~= sentPose then
		sentPose = pose
		moveStateRemote:FireServer(pose)
	end
end

local function grounded(hum: Humanoid): boolean
	return hum.FloorMaterial ~= Enum.Material.Air
end

local function wantsCrouch(): boolean
	return crouchHeld or crouchToggled
end

--------------------------------------------------------------------------------
-- Slide
--------------------------------------------------------------------------------
local function tryStartSlide(hum: Humanoid, root: BasePart): boolean
	if State.moveMode ~= "stand" or not State.sprinting or not grounded(hum) then
		return false
	end
	if os.clock() - lastSlideEnd < Config.SLIDE_COOLDOWN then
		return false
	end
	local v = root.AssemblyLinearVelocity
	local flat = Vector3.new(v.X, 0, v.Z)
	if flat.Magnitude < Config.SLIDE_MIN_SPEED then
		return false
	end
	slide.active = true
	slide.dir = flat.Unit
	slide.speed = flat.Magnitude + Config.SLIDE_BOOST
	slide.started = os.clock()
	State.sprinting = false
	setMode("slide")
	return true
end

local function endSlide()
	if not slide.active then
		return
	end
	slide.active = false
	lastSlideEnd = os.clock()
	setMode(if wantsCrouch() then "crouch" else "stand")
end

local function updateSlide(hum: Humanoid, root: BasePart)
	local t = os.clock() - slide.started
	local frac = math.clamp(t / Config.SLIDE_DURATION, 0, 1)
	-- slopes: keep speed going downhill
	local floorDown = workspace:Raycast(root.Position, Vector3.new(0, -6, 0), State.rayParams())
	local downhill = 0
	if floorDown then
		-- on a downhill slope the floor normal leans the way we are sliding
		downhill = math.clamp(floorDown.Normal:Dot(slide.dir), 0, 1)
	end
	local speed = slide.speed + (Config.CROUCH_SPEED - slide.speed) * frac * (1 - downhill)
	hum.WalkSpeed = speed
	hum:Move(slide.dir, false)
	local slowedDown = frac >= 1 and downhill < 0.15
	local leftGround = t > 0.2 and not grounded(hum)
	if slowedDown or leftGround or t > 3 then
		endSlide()
	end
end

--------------------------------------------------------------------------------
-- Mantle
--------------------------------------------------------------------------------
local function findLedge(root: BasePart, hum: Humanoid): Vector3?
	local look = CameraController.flatLook()
	local params = State.rayParams()
	local feetY = root.Position.Y - root.Size.Y / 2 - hum.HipHeight
	local wall = workspace:Raycast(root.Position + Vector3.new(0, 0.5, 0), look * 2.8, params)
		or workspace:Raycast(root.Position - Vector3.new(0, 1.2, 0), look * 2.8, params)
	if not wall or math.abs(wall.Normal.Y) > 0.4 then
		return nil
	end
	local probe = Vector3.new(wall.Position.X, feetY + Config.MANTLE_MAX_HEIGHT + 0.6, wall.Position.Z) + look * 1.3
	local down = workspace:Raycast(probe, Vector3.new(0, -(Config.MANTLE_MAX_HEIGHT + 0.6), 0), params)
	if not down or down.Normal.Y < 0.7 then
		return nil
	end
	local height = down.Position.Y - feetY
	if height < 1.2 or height > Config.MANTLE_MAX_HEIGHT then
		return nil
	end
	if workspace:Raycast(down.Position + Vector3.new(0, 0.3, 0), Vector3.new(0, 4.5, 0), params) then
		return nil -- no room to stand up there
	end
	return down.Position
end

local function updateMantle(hum: Humanoid, root: BasePart)
	local standY = mantle.target.Y + hum.HipHeight + root.Size.Y / 2 + 0.25
	local look = CameraController.flatLook()
	if root.Position.Y < standY - 0.1 and os.clock() - mantle.started < 0.7 then
		local up = math.clamp((standY - root.Position.Y) * 9, 14, 42)
		root.AssemblyLinearVelocity = Vector3.new(look.X * 2, up, look.Z * 2)
	else
		root.AssemblyLinearVelocity = Vector3.new(look.X * 14, 4, look.Z * 14)
		mantle.active = false
		setMode("stand")
	end
end

--------------------------------------------------------------------------------
-- Ziplines
--------------------------------------------------------------------------------
local function closestOnSegment(a: Vector3, b: Vector3, p: Vector3): (number, Vector3)
	local ab = b - a
	local lengthSq = ab:Dot(ab)
	if lengthSq < 1e-6 then
		return 0, a
	end
	local t = math.clamp((p - a):Dot(ab) / lengthSq, 0, 1)
	return t, a + ab * t
end

-- The zipline within grabbing reach, and how far along it we are.
function Movement.nearZipline(): (Model?, number)
	local root = State.root()
	if not root then
		return nil, 0
	end
	local hands = root.Position + Vector3.new(0, 3, 0)
	local best: Model? = nil
	local bestT = 0
	local bestDist = 7
	for _, inst in CollectionService:GetTagged("Zipline") do
		if inst:IsA("Model") then
			local a = inst:GetAttribute("A")
			local b = inst:GetAttribute("B")
			if typeof(a) == "Vector3" and typeof(b) == "Vector3" then
				local t, p = closestOnSegment(a, b, hands)
				local d = (p - hands).Magnitude
				if d < bestDist then
					best = inst
					bestT = t
					bestDist = d
				end
			end
		end
	end
	return best, bestT
end

local function startZip(model: Model, t: number)
	local hum = State.humanoid()
	if not hum then
		return
	end
	local a = model:GetAttribute("A") :: Vector3
	local b = model:GetAttribute("B") :: Vector3
	local along = b - a
	local sign = if CameraController.flatLook():Dot(along) >= 0 then 1 else -1
	if along.Magnitude > 0 and math.abs(along.Unit.Y) > 0.8 then
		sign = if b.Y > a.Y then 1 else -1 -- vertical lines always carry you up
	end
	zip.active = true
	zip.a = a
	zip.b = b
	zip.s = math.clamp(t, 0.01, 0.99)
	zip.sign = sign
	zip.length = math.max(1, along.Magnitude)
	slide.active = false
	mantle.active = false
	hum.PlatformStand = true
	setMode("zipline")
end

local function stopZip(exitVelocity: Vector3)
	if not zip.active then
		return
	end
	zip.active = false
	local hum = State.humanoid()
	local root = State.root()
	if hum then
		hum.PlatformStand = false
		hum:ChangeState(Enum.HumanoidStateType.Freefall)
	end
	if root then
		root.AssemblyLinearVelocity = exitVelocity
	end
	setMode("stand")
end

local function updateZip(root: BasePart, dt: number)
	local speed = Config.ZIPLINE_SPEED
	local dir = (zip.b - zip.a).Unit * zip.sign
	zip.s += zip.sign * speed * dt / zip.length
	if zip.s <= 0 or zip.s >= 1 then
		stopZip(dir * speed * 0.6 + Vector3.new(0, 16, 0))
		return
	end
	local pos = zip.a:Lerp(zip.b, zip.s) - Vector3.new(0, 3.3, 0)
	local flat = Vector3.new(dir.X, 0, dir.Z)
	local face = if flat.Magnitude > 0.1 then flat.Unit else CameraController.flatLook()
	root.CFrame = CFrame.lookAt(pos, pos + face)
	root.AssemblyLinearVelocity = dir * speed
end

--------------------------------------------------------------------------------
-- Skydiving
--------------------------------------------------------------------------------
local function endSkydive()
	if not sky.active then
		return
	end
	sky.active = false
	sky.following = false
	local hum = State.humanoid()
	local root = State.root()
	if hum then
		hum.PlatformStand = false
		hum:ChangeState(Enum.HumanoidStateType.Freefall)
	end
	if root then
		local v = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = Vector3.new(v.X * 0.3, math.max(v.Y, -20), v.Z * 0.3)
	end
	setMode("stand")
end

function Movement.beginSkydive(data: any)
	local hum = State.humanoid()
	local root = State.root()
	if not hum or not root or type(data) ~= "table" then
		return
	end
	if zip.active then
		stopZip(Vector3.zero)
	end
	slide.active = false
	mantle.active = false
	sky.active = true
	sky.started = os.clock()
	sky.launch = data.mode == "launch"
	sky.stuckFor = 0
	local leader = data.leader
	if typeof(leader) == "Instance" and leader:IsA("Model") and leader ~= State.character() then
		sky.leader = leader
		sky.following = true
	else
		sky.leader = nil
		sky.following = false
	end
	sky.offset = if typeof(data.offset) == "Vector3" then data.offset else Vector3.zero
	hum.PlatformStand = true
	if sky.launch then
		local v = data.velocity
		local launchVelocity = if typeof(v) == "Vector3"
			then v
			elseif type(v) == "number" then Vector3.new(0, v, 0)
			else Vector3.new(0, Config.JUMP_TOWER_VELOCITY, 0)
		root.AssemblyLinearVelocity = launchVelocity
	else
		CameraController.faceDirection(State.shipDirection())
	end
	setMode("skydive")
end

function Movement.breakFormation()
	if sky.active and sky.following then
		sky.following = false
		State.Notified:Fire("You broke formation", "info")
	end
end

function Movement.isFollowing(): boolean
	return sky.active and sky.following
end

local function updateSky(_hum: Humanoid, root: BasePart, dt: number)
	local cfg = Config.SKYDIVE
	local elapsed = os.clock() - sky.started
	local down = workspace:Raycast(root.Position, Vector3.new(0, -(cfg.LAND_DISTANCE + 8), 0), State.rayParams())
	if (down and down.Distance < 5.5) or elapsed > cfg.MAX_SECONDS then
		endSkydive()
		return
	end
	-- Stuck on the side of a cliff: drop out of the dive and fall normally.
	if root.AssemblyLinearVelocity.Magnitude < 3 and elapsed > 1 then
		sky.stuckFor += dt
		if sky.stuckFor > 0.4 then
			endSkydive()
			return
		end
	else
		sky.stuckFor = 0
	end

	-- Follow the jumpmaster until they land (or we get close to the ground).
	if sky.following then
		local leader = sky.leader
		local lroot = if leader and leader.Parent then State.rootOf(leader) else nil
		if not leader or not lroot or (elapsed > 1 and leader:GetAttribute("Move") ~= "skydive") or down then
			sky.following = false
		else
			local target = (lroot.CFrame * CFrame.new(sky.offset)).Position
			local look = lroot.CFrame.LookVector
			local flat = Vector3.new(look.X, 0, look.Z)
			if flat.Magnitude < 1e-3 then
				flat = Vector3.new(0, 0, -1)
			end
			root.CFrame = CFrame.lookAt(target, target + flat)
			root.AssemblyLinearVelocity = lroot.AssemblyLinearVelocity
			State.skydiveSpeed = lroot.AssemblyLinearVelocity.Magnitude
			return
		end
	end

	local mv = moveVector()
	local forward = -mv.Z
	local strafe = mv.X
	local look = CameraController.flatLook()
	local right = CameraController.flatRight()
	local v = root.AssemblyLinearVelocity

	-- Rising from a jump tower or launch pad: steer, let gravity do the rest.
	if sky.launch and v.Y > 0 then
		local horizontal = look * forward * cfg.GLIDE_SPEED * 0.6 + right * strafe * cfg.STRAFE_SPEED
		local flat = Vector3.new(v.X, 0, v.Z):Lerp(horizontal, math.min(1, dt * 1.5))
		root.AssemblyLinearVelocity = Vector3.new(flat.X, v.Y, flat.Z)
		State.skydiveSpeed = v.Magnitude
		return
	end

	-- Look down to dive (fast fall), look ahead to glide (distance).
	local dive = math.clamp((-CameraController.pitch() - math.rad(25)) / math.rad(40), 0, 1)
	local fall = cfg.FALL_SPEED
	local horizontal = Vector3.zero
	if forward > 0.1 then
		fall = cfg.GLIDE_FALL + (cfg.DIVE_FALL - cfg.GLIDE_FALL) * dive
		horizontal = look * forward * (cfg.GLIDE_SPEED + (cfg.DIVE_SPEED - cfg.GLIDE_SPEED) * dive)
	elseif forward < -0.1 then
		horizontal = look * forward * cfg.STRAFE_SPEED
	end
	horizontal += right * strafe * cfg.STRAFE_SPEED
	local target = Vector3.new(horizontal.X, -fall, horizontal.Z)
	local newV = v:Lerp(target, math.min(1, dt * 2.2))
	if down then
		-- flare before touching down
		local maxFall = math.max(18, down.Distance * 2.5)
		newV = Vector3.new(newV.X, math.max(newV.Y, -maxFall), newV.Z)
	end
	root.AssemblyLinearVelocity = newV
	State.skydiveSpeed = newV.Magnitude
end

--------------------------------------------------------------------------------
-- Abilities that move you
--------------------------------------------------------------------------------
function Movement.dash()
	local root = State.root()
	if not root then
		return
	end
	local dir = wishDirection()
	if dir.Magnitude < 0.1 then
		dir = CameraController.flatLook()
	end
	dashVelocity = dir * 85
	dashUntil = os.clock() + 0.2
	if slide.active then
		endSlide()
	end
end

function Movement.jetBurst()
	local hum = State.humanoid()
	local root = State.root()
	if not hum or not root then
		return
	end
	hum:ChangeState(Enum.HumanoidStateType.Jumping)
	local look = CameraController.flatLook()
	local v = root.AssemblyLinearVelocity
	local burst = Vector3.new(v.X + look.X * 12, 92, v.Z + look.Z * 12)
	root.AssemblyLinearVelocity = burst
	task.defer(function()
		if root.Parent then
			root.AssemblyLinearVelocity = burst
		end
	end)
	State.glideEnergy = 1
end

--------------------------------------------------------------------------------
-- Per frame
--------------------------------------------------------------------------------
local function updateSpeed(hum: Humanoid)
	local mult = State.myNum("SpeedMult")
	if mult <= 0 then
		mult = 1
	end
	if State.isDowned() then
		State.sprinting = false
		hum.WalkSpeed = Config.DOWNED_SPEED * mult
		hum.JumpHeight = 0
		return
	end
	hum.JumpHeight = if State.moveMode == "stand" or State.moveMode == "crouch" then baseJumpHeight else 0
	local mv = moveVector()
	local canSprint = sprintHeld
		and -mv.Z > 0.3
		and not State.ads
		and State.usingItem == nil
		and State.moveMode == "stand"
		and not State.firing
	State.sprinting = canSprint and hum.MoveDirection.Magnitude > 0.1
	local speed = Config.WALK_SPEED
	if State.moveMode == "crouch" then
		speed = Config.CROUCH_SPEED
	elseif State.sprinting then
		speed = Config.SPRINT_SPEED * (if State.legend() == "volt" then 1.08 else 1)
	end
	if State.ads then
		speed *= Config.ADS_SPEED_MULT
	end
	if State.usingItem then
		speed *= Config.HEALING_SPEED_MULT
	end
	hum.WalkSpeed = speed * mult
end

local function update(dt: number)
	local hum = State.humanoid()
	local root = State.root()
	if not hum or not root or hum.Health <= 0 then
		return
	end
	if root.Anchored or State.aboard() then
		return
	end

	if State.isDowned() then
		if slide.active then
			slide.active = false
		end
		if zip.active then
			stopZip(Vector3.zero)
		end
		mantle.active = false
		if sky.active then
			endSkydive()
		end
		if State.moveMode ~= "stand" then
			setMode("stand")
		end
		updateSpeed(hum)
		return
	end

	if sky.active then
		updateSky(hum, root, dt)
		return
	end
	if zip.active then
		updateZip(root, dt)
		return
	end
	if mantle.active then
		updateMantle(hum, root)
		return
	end

	if os.clock() < dashUntil then
		local v = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = Vector3.new(dashVelocity.X, math.max(v.Y, 2), dashVelocity.Z)
	end

	if slide.active then
		updateSlide(hum, root)
		return
	end

	-- crouch / stand
	if State.moveMode == "stand" and wantsCrouch() and grounded(hum) then
		setMode("crouch")
	elseif State.moveMode == "crouch" and not wantsCrouch() then
		setMode("stand")
	end

	-- mantle when jumping into a ledge
	if jumpHeld and not grounded(hum) and -moveVector().Z > 0.2 then
		local ledge = findLedge(root, hum)
		if ledge then
			mantle.active = true
			mantle.target = ledge
			mantle.started = os.clock()
			setMode("mantle")
			return
		end
	end

	-- Kestrel: hold jump while falling to glide
	if State.legend() == "kestrel" then
		local v = root.AssemblyLinearVelocity
		if not grounded(hum) and jumpHeld and v.Y < -6 and State.glideEnergy > 0 then
			root.AssemblyLinearVelocity = Vector3.new(v.X, math.max(v.Y, -9), v.Z)
			State.glideEnergy = math.max(0, State.glideEnergy - dt / 3)
		elseif grounded(hum) then
			State.glideEnergy = math.min(1, State.glideEnergy + dt / 2)
		end
	end

	updateSpeed(hum)
end

--------------------------------------------------------------------------------
-- Input
--------------------------------------------------------------------------------
local function onInputBegan(input: InputObject, processed: boolean)
	local key = input.KeyCode
	if key == Enum.KeyCode.Space then
		jumpHeld = true
	end
	if processed or State.uiOpen() then
		return
	end

	if State.aboard() then
		if key == Enum.KeyCode.Space then
			shipJumpRemote:FireServer()
		elseif key == Enum.KeyCode.X then
			leaveFormationRemote:FireServer()
		end
		return
	end

	local hum = State.humanoid()
	local root = State.root()
	if not hum or not root or hum.Health <= 0 then
		return
	end

	if key == Enum.KeyCode.LeftShift then
		sprintHeld = true
		crouchToggled = false
	elseif key == Enum.KeyCode.C or key == Enum.KeyCode.LeftControl then
		if key == Enum.KeyCode.LeftControl then
			crouchHeld = true
		else
			crouchToggled = not crouchToggled
		end
		if State.isDowned() or sky.active or zip.active then
			return
		end
		if not tryStartSlide(hum, root) and slide.active then
			endSlide()
		end
	elseif key == Enum.KeyCode.Space then
		if zip.active then
			stopZip(root.AssemblyLinearVelocity * 0.5 + Vector3.new(0, 30, 0))
		elseif slide.active then
			endSlide()
		elseif State.moveMode == "crouch" then
			crouchToggled = false
			setMode("stand")
		elseif not sky.active and not State.isDowned() then
			local line, t = Movement.nearZipline()
			if line and not grounded(hum) then
				startZip(line, t)
			end
		end
	elseif key == Enum.KeyCode.E then
		if promptsShown == 0 and not sky.active and not zip.active and not State.isDowned() then
			local line, t = Movement.nearZipline()
			if line then
				startZip(line, t)
			end
		end
	elseif key == Enum.KeyCode.X then
		if sky.active and sky.following then
			Movement.breakFormation()
		end
	end
end

local function onInputEnded(input: InputObject)
	local key = input.KeyCode
	if key == Enum.KeyCode.Space then
		jumpHeld = false
	elseif key == Enum.KeyCode.LeftShift then
		sprintHeld = false
	elseif key == Enum.KeyCode.LeftControl then
		crouchHeld = false
	end
end

local function resetForCharacter(character: Model)
	slide.active = false
	mantle.active = false
	zip.active = false
	sky.active = false
	sky.following = false
	crouchToggled = false
	State.moveMode = "stand"
	State.sprinting = false
	State.glideEnergy = 1
	sentPose = "stand"
	local hum = character:WaitForChild("Humanoid", 10)
	if hum and hum:IsA("Humanoid") then
		baseJumpHeight = if hum.JumpHeight > 0 then hum.JumpHeight else 7.2
		hum.PlatformStand = false
	end
end

function Movement.init()
	moveStateRemote = Net.event("MoveState")
	shipJumpRemote = Net.event("ShipJump")
	leaveFormationRemote = Net.event("LeaveFormation")

	task.spawn(function()
		local scripts = player:WaitForChild("PlayerScripts", 10)
		local module = if scripts then scripts:WaitForChild("PlayerModule", 10) else nil
		if module and module:IsA("ModuleScript") then
			local ok, playerModule = pcall(require, module)
			if ok and type(playerModule) == "table" then
				local okControls, c = pcall(function()
					return (playerModule :: any):GetControls()
				end)
				if okControls then
					controls = c
				end
			end
		end
	end)

	ProximityPromptService.PromptShown:Connect(function()
		promptsShown += 1
	end)
	ProximityPromptService.PromptHidden:Connect(function()
		promptsShown = math.max(0, promptsShown - 1)
	end)

	Net.event("Skydive").OnClientEvent:Connect(function(data: any)
		-- the body may still be arriving when this lands
		task.defer(Movement.beginSkydive, data)
	end)

	UserInputService.InputBegan:Connect(onInputBegan)
	UserInputService.InputEnded:Connect(onInputEnded)

	if player.Character then
		task.spawn(resetForCharacter, player.Character)
	end
	player.CharacterAdded:Connect(resetForCharacter)

	-- After the control script (Input priority) so the slide can override
	-- its move direction, before the camera.
	RunService:BindToRenderStep("SkybreakMovement", Enum.RenderPriority.Input.Value + 1, update)
end

return Movement
