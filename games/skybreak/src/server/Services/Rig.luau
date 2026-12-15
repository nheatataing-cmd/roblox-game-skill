--!strict
-- Builds NPC character models (bots and firing-range dummies) and drives
-- their basic animations from the server.
--
-- The rig comes from Players:CreateHumanoidModelFromDescription, the same R15
-- body players use. If that ever fails, a plain R6 rig is assembled from parts
-- so bots still work.

local Players = game:GetService("Players")

local Rig = {}

-- Roblox's stock R15 animations (the ones the default Animate script uses).
local ANIMS = {
	idle = "rbxassetid://507766666",
	walk = "rbxassetid://507777826",
	run = "rbxassetid://507767714",
	fall = "rbxassetid://507767968",
	hold = "rbxassetid://507768375",
}

local SKIN = {
	Color3.fromRGB(255, 214, 170),
	Color3.fromRGB(234, 184, 146),
	Color3.fromRGB(198, 145, 101),
	Color3.fromRGB(141, 85, 36),
	Color3.fromRGB(96, 60, 38),
}

export type Options = {
	name: string,
	outfit: Color3?, -- torso and arm color
	pants: Color3?,
	seed: number?,
}

local function part(model: Model, name: string, size: Vector3, color: Color3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = model
	return p
end

local function motor(name: string, p0: BasePart, p1: BasePart, c0: CFrame, c1: CFrame)
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = p0
	m.Part1 = p1
	m.C0 = c0
	m.C1 = c1
	m.Parent = p0
end

-- Classic R6 rig from parts. Only used when the R15 path fails.
local function blockRig(skin: Color3, outfit: Color3, pants: Color3): Model
	local model = Instance.new("Model")
	local root = part(model, "HumanoidRootPart", Vector3.new(2, 2, 1), outfit)
	root.Transparency = 1
	local torso = part(model, "Torso", Vector3.new(2, 2, 1), outfit)
	local head = part(model, "Head", Vector3.new(2, 1, 1), skin)
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Head
	mesh.Scale = Vector3.new(1.25, 1.25, 1.25)
	mesh.Parent = head
	local la = part(model, "Left Arm", Vector3.new(1, 2, 1), outfit)
	local ra = part(model, "Right Arm", Vector3.new(1, 2, 1), outfit)
	local ll = part(model, "Left Leg", Vector3.new(1, 2, 1), pants)
	local rl = part(model, "Right Leg", Vector3.new(1, 2, 1), pants)
	local rootC = CFrame.Angles(-math.pi / 2, 0, math.pi)
	motor("RootJoint", root, torso, rootC, rootC)
	motor("Neck", torso, head, CFrame.new(0, 1, 0) * rootC, CFrame.new(0, -0.5, 0) * rootC)
	motor("Right Shoulder", torso, ra, CFrame.new(1, 0.5, 0) * CFrame.Angles(0, math.pi / 2, 0), CFrame.new(-0.5, 0.5, 0) * CFrame.Angles(0, math.pi / 2, 0))
	motor("Left Shoulder", torso, la, CFrame.new(-1, 0.5, 0) * CFrame.Angles(0, -math.pi / 2, 0), CFrame.new(0.5, 0.5, 0) * CFrame.Angles(0, -math.pi / 2, 0))
	motor("Right Hip", torso, rl, CFrame.new(1, -1, 0) * CFrame.Angles(0, math.pi / 2, 0), CFrame.new(0.5, 1, 0) * CFrame.Angles(0, math.pi / 2, 0))
	motor("Left Hip", torso, ll, CFrame.new(-1, -1, 0) * CFrame.Angles(0, -math.pi / 2, 0), CFrame.new(-0.5, 1, 0) * CFrame.Angles(0, -math.pi / 2, 0))
	local grip = Instance.new("Attachment")
	grip.Name = "RightGripAttachment"
	grip.CFrame = CFrame.new(0, -1, 0) * CFrame.Angles(math.rad(-90), 0, 0)
	grip.Parent = ra
	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R6
	humanoid.Parent = model
	model.PrimaryPart = root
	return model
end

local function r15Rig(skin: Color3, outfit: Color3, pants: Color3): Model?
	local ok, result = pcall(function()
		local desc = Instance.new("HumanoidDescription")
		desc.HeadColor = skin
		desc.LeftArmColor = skin
		desc.RightArmColor = skin
		desc.TorsoColor = outfit
		desc.LeftLegColor = pants
		desc.RightLegColor = pants
		local okAsync, model = pcall(function()
			return Players:CreateHumanoidModelFromDescriptionAsync(desc, Enum.HumanoidRigType.R15)
		end)
		if okAsync then
			return model
		end
		return (Players :: any):CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R15)
	end)
	if ok and typeof(result) == "Instance" and result:IsA("Model") then
		return result
	end
	warn("[Rig] R15 rig failed, using R6 fallback:", result)
	return nil
end

function Rig.build(options: Options): Model
	local rand = Random.new(options.seed or math.random(1, 1e6))
	local skin = SKIN[rand:NextInteger(1, #SKIN)]
	local outfit = options.outfit or Color3.fromHSV(rand:NextNumber(), 0.35, 0.55)
	local pants = options.pants or Color3.fromRGB(45, 48, 56)

	local model = r15Rig(skin, outfit, pants) or blockRig(skin, outfit, pants)
	model.Name = options.name
	-- NPCs run no scripts; the server animates them.
	for _, d in model:GetDescendants() do
		if d:IsA("BaseScript") then
			d:Destroy()
		end
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.DisplayName = options.name
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.BreakJointsOnDeath = true
	if not humanoid:FindFirstChildOfClass("Animator") then
		Instance.new("Animator").Parent = humanoid
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.CanTouch = d.Name == "HumanoidRootPart"
		end
	end
	return model
end

--------------------------------------------------------------------------------
-- Animation driver
--------------------------------------------------------------------------------
export type AnimDriver = {
	tracks: { [string]: AnimationTrack },
	current: string?,
	connections: { RBXScriptConnection },
}

local function load(animator: AnimDriver, humanoid: Humanoid, name: string, id: string, priority: Enum.AnimationPriority, looped: boolean)
	local engine = humanoid:FindFirstChildOfClass("Animator")
	if not engine then
		return
	end
	local anim = Instance.new("Animation")
	anim.AnimationId = id
	local ok, track = pcall(function()
		return engine:LoadAnimation(anim)
	end)
	if ok and track then
		track.Priority = priority
		track.Looped = looped
		animator.tracks[name] = track
	end
end

local function play(animator: AnimDriver, name: string, speed: number?)
	local track = animator.tracks[name]
	if animator.current ~= name then
		if animator.current then
			local old = animator.tracks[animator.current]
			if old then
				old:Stop(0.2)
			end
		end
		animator.current = name
		if track then
			track:Play(0.2)
		end
	end
	if track and speed then
		track:AdjustSpeed(speed)
	end
end

-- Starts walk/idle/fall animations and the "holding a weapon" arm pose.
function Rig.animate(model: Model): AnimDriver?
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.RigType ~= Enum.HumanoidRigType.R15 then
		return nil
	end
	local animator: AnimDriver = { tracks = {}, current = nil, connections = {} }
	load(animator, humanoid, "idle", ANIMS.idle, Enum.AnimationPriority.Idle, true)
	load(animator, humanoid, "walk", ANIMS.walk, Enum.AnimationPriority.Movement, true)
	load(animator, humanoid, "run", ANIMS.run, Enum.AnimationPriority.Movement, true)
	load(animator, humanoid, "fall", ANIMS.fall, Enum.AnimationPriority.Movement, true)
	load(animator, humanoid, "hold", ANIMS.hold, Enum.AnimationPriority.Action, true)

	play(animator, "idle")
	table.insert(animator.connections, humanoid.Running:Connect(function(speed)
		if speed > 18 then
			play(animator, "run", speed / 24)
		elseif speed > 0.75 then
			play(animator, "walk", speed / 14)
		else
			play(animator, "idle")
		end
	end))
	table.insert(animator.connections, humanoid.StateChanged:Connect(function(_, new)
		if new == Enum.HumanoidStateType.Freefall then
			play(animator, "fall")
		elseif new == Enum.HumanoidStateType.Landed then
			play(animator, "idle")
		end
	end))
	-- weapon pose whenever a Tool is held
	local function refreshHold()
		local hold = animator.tracks.hold
		if not hold then
			return
		end
		local holding = model:FindFirstChildOfClass("Tool") ~= nil and humanoid.Health > 0
		if holding and not hold.IsPlaying then
			hold:Play(0.15)
		elseif not holding and hold.IsPlaying then
			hold:Stop(0.15)
		end
	end
	table.insert(animator.connections, model.ChildAdded:Connect(refreshHold))
	table.insert(animator.connections, model.ChildRemoved:Connect(refreshHold))
	table.insert(animator.connections, humanoid.Died:Connect(function()
		for _, track in animator.tracks do
			track:Stop(0)
		end
	end))
	refreshHold()
	return animator
end

function Rig.stop(animator: AnimDriver?)
	if not animator then
		return
	end
	for _, conn in animator.connections do
		conn:Disconnect()
	end
	table.clear(animator.connections)
end

return Rig
