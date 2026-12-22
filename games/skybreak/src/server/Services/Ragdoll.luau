--!strict
-- Deaths with weight. Roblox normally breaks every joint when a character
-- dies and the body pops apart into blocks. Here the animated joints are
-- swapped for physical ones with human limits (elbows and knees only bend one
-- way), and the body is shoved along the line of the killing hit.
--
-- The server simulates the body so everybody sees the same fall.
--
-- New Roblox rigs already carry ball sockets with limits tuned by Roblox;
-- those are used as they come. Classic rigs get theirs from JOINTS.
--
-- Tuning: JOINTS below. Angles are in degrees, measured from the rest pose
-- (standing, arms down), in the character's own axes: X points right.
--   cone   how far the bone may tilt sideways or turn away from rest
--   twist  bending forward and back { min, max }
--   hinge  the same, for joints that do nothing else
-- Positive bends swing a hanging limb forward and up (raising an arm, lifting
-- a thigh, bending an elbow). Negative swings it back (bending a knee), and
-- for the spine and neck negative is leaning forward.

local PhysicsService = game:GetService("PhysicsService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Joints = require(Shared.Util.Joints)
local Pose = require(Shared.Util.Pose)

local Ragdoll = {}

-- Living characters, dead bodies, and parts that must not touch anything.
Ragdoll.CHARACTERS = "Characters"
Ragdoll.CORPSE = "Corpse"
Ragdoll.GHOST = "Ghost"

-- What killed them: the direction the hit traveled (flat, unit length) and
-- how hard it hit (1 = a normal bullet).
export type Blow = { dir: Vector3, strength: number }

type Rule = { cone: number?, twist: { number }?, hinge: { number }?, friction: number }

local SHOULDER: Rule = { cone = 85, twist = { -60, 170 }, friction = 15 }
local ELBOW: Rule = { hinge = { 0, 140 }, friction = 8 }
local WRIST: Rule = { cone = 35, twist = { -45, 45 }, friction = 4 }
local HIP: Rule = { cone = 40, twist = { -20, 110 }, friction = 30 }
local KNEE: Rule = { hinge = { -135, 0 }, friction = 15 }
local ANKLE: Rule = { cone = 15, twist = { -45, 20 }, friction = 5 }

local JOINTS: { [string]: Rule } = {
	Waist = { cone = 20, twist = { -50, 20 }, friction = 60 },
	Neck = { cone = 40, twist = { -45, 40 }, friction = 15 },
	LeftShoulder = SHOULDER,
	RightShoulder = SHOULDER,
	LeftElbow = ELBOW,
	RightElbow = ELBOW,
	LeftWrist = WRIST,
	RightWrist = WRIST,
	LeftHip = HIP,
	RightHip = HIP,
	LeftKnee = KNEE,
	RightKnee = KNEE,
	LeftAnkle = ANKLE,
	RightAnkle = ANKLE,
	-- blocky R6 bodies have fewer joints
	["Left Shoulder"] = SHOULDER,
	["Right Shoulder"] = SHOULDER,
	["Left Hip"] = HIP,
	["Right Hip"] = HIP,
}

-- Grippy and dead: bodies drop, they don't slide or bounce.
local SURFACE = PhysicalProperties.new(0.7, 0.9, 0)

function Ragdoll.init()
	for _, name in { Ragdoll.CHARACTERS, Ragdoll.CORPSE, Ragdoll.GHOST } do
		if not PhysicsService:IsCollisionGroupRegistered(name) then
			PhysicsService:RegisterCollisionGroup(name)
		end
	end
	-- bodies lie on the world but don't trip players or tangle with each other
	PhysicsService:CollisionGroupSetCollidable(Ragdoll.CORPSE, Ragdoll.CORPSE, false)
	PhysicsService:CollisionGroupSetCollidable(Ragdoll.CORPSE, Ragdoll.CHARACTERS, false)
	for _, name in { "Default", Ragdoll.CHARACTERS, Ragdoll.CORPSE, Ragdoll.GHOST } do
		PhysicsService:CollisionGroupSetCollidable(Ragdoll.GHOST, name, false)
	end
end

-- Puts a living character's parts (and any it gains later, like accessories)
-- in the group dead bodies ignore. Returns the connection to clean up.
function Ragdoll.trackLiving(character: Model): RBXScriptConnection
	local function join(inst: Instance)
		if inst:IsA("BasePart") and inst.CollisionGroup == "Default" then
			inst.CollisionGroup = Ragdoll.CHARACTERS
		end
	end
	for _, d in character:GetDescendants() do
		join(d)
	end
	return character.DescendantAdded:Connect(join)
end

type Sockets = { [BasePart]: { [BasePart]: BallSocketConstraint } }

-- The limited ball sockets a new-style rig comes with, by the parts they join.
local function rigSockets(character: Model): Sockets
	local found: Sockets = {}
	local function note(a: BasePart, b: BasePart, socket: BallSocketConstraint)
		local row = found[a] or {}
		row[b] = socket
		found[a] = row
	end
	for _, d in character:GetDescendants() do
		if d:IsA("BallSocketConstraint") and d.LimitsEnabled then
			local a0, a1 = d.Attachment0, d.Attachment1
			local p0 = if a0 then a0.Parent else nil
			local p1 = if a1 then a1.Parent else nil
			if p0 and p1 and p0:IsA("BasePart") and p1:IsA("BasePart") then
				note(p0, p1, d)
				note(p1, p0, d)
			end
		end
	end
	return found
end

-- Lets go of an animated joint and leaves a physical one in its place.
local function release(joint: Joints.Joint, rule: Rule, sockets: Sockets): (BasePart?, BasePart?)
	local p0, p1, c0, c1 = Joints.frames(joint)
	if not p0 or not p1 then
		return nil, nil
	end
	local ready = if sockets[p0] then sockets[p0][p1] else nil
	if ready then
		ready.Enabled = true
		ready.MaxFrictionTorque = math.max(ready.MaxFrictionTorque, rule.friction)
		joint.Enabled = false
		return p0, p1
	end

	-- Both attachments line up with the body's axes when it stands at rest,
	-- whatever way the rig's own joint frames happen to be turned.
	local a0 = Instance.new("Attachment")
	a0.Name = "RagdollA0"
	a0.CFrame = CFrame.new(c0.Position) * c0.Rotation * c1.Rotation:Inverse()
	a0.Parent = p0
	local a1 = Instance.new("Attachment")
	a1.Name = "RagdollA1"
	a1.CFrame = CFrame.new(c1.Position)
	a1.Parent = p1

	local hinge = rule.hinge
	if hinge then
		local h = Instance.new("HingeConstraint")
		h.LimitsEnabled = true
		h.LowerAngle = hinge[1]
		h.UpperAngle = hinge[2]
		-- a motor that wants to stand still is friction
		h.ActuatorType = Enum.ActuatorType.Motor
		h.AngularVelocity = 0
		h.MotorMaxTorque = rule.friction
		h.Attachment0 = a0
		h.Attachment1 = a1
		h.Parent = p1
	else
		local b = Instance.new("BallSocketConstraint")
		b.LimitsEnabled = true
		b.UpperAngle = rule.cone or 45
		b.TwistLimitsEnabled = true
		local twist = rule.twist or { -45, 45 }
		b.TwistLowerAngle = twist[1]
		b.TwistUpperAngle = twist[2]
		b.MaxFrictionTorque = rule.friction
		b.Attachment0 = a0
		b.Attachment1 = a1
		b.Parent = p1
	end
	joint.Enabled = false
	return p0, p1
end

-- The Humanoid keeps switching collisions off on arms and legs, so each limb
-- gets its own invisible collider, a bit smaller than the limb.
local function addCollider(part: BasePart)
	local c = Instance.new("Part")
	c.Name = "RagdollCollider"
	c.Size = Vector3.new(math.max(part.Size.X * 0.85, 0.2), math.max(part.Size.Y * 0.9, 0.2), math.max(part.Size.Z * 0.85, 0.2))
	c.CFrame = part.CFrame
	c.Transparency = 1
	c.Massless = true
	c.CanCollide = true
	c.CanQuery = false
	c.CanTouch = false
	c.CastShadow = false
	c.CustomPhysicalProperties = SURFACE
	c.CollisionGroup = Ragdoll.CORPSE
	local w = Instance.new("WeldConstraint")
	w.Part0 = part
	w.Part1 = c
	w.Parent = c
	c.Parent = part
end

-- Constraints that push parts around, as opposed to the ones that are joints.
local MOVERS = { "AlignOrientation", "AlignPosition", "AngularVelocity", "LinearVelocity", "LineForce", "Torque", "VectorForce" }

local function isMover(inst: Instance): boolean
	for _, class in MOVERS do
		if inst:IsA(class) then
			return true
		end
	end
	return false
end

-- Turns a character into a falling body. Safe to call twice.
-- `downed`: they were lying down (nil = read it from their attributes).
function Ragdoll.fall(character: Model, blow: Blow?, downed: boolean?)
	if character:GetAttribute("Ragdoll") == true or not character.Parent then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return
	end
	character:SetAttribute("Ragdoll", true)

	-- nothing may hold the body up any more: ziplines and skydives anchor it,
	-- bots aim by turning their root with a constraint
	local parts: { BasePart } = {}
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = false
			d.CanCollide = false
			d.CollisionGroup = Ragdoll.GHOST
			table.insert(parts, d)
		elseif d:IsA("BodyMover") then
			d:Destroy()
		elseif isMover(d) then
			(d :: Constraint).Enabled = false
		end
	end

	local lying = if downed ~= nil then downed else character:GetAttribute("Downed") == true
	local offset = Pose.offset(lying, character:GetAttribute("Move"))
	if offset ~= CFrame.identity then
		character:PivotTo(root.CFrame * offset * root.CFrame:Inverse() * character:GetPivot())
	end

	-- the root keeps riding on the hips, weightless
	root.Massless = true
	local limbs: { [BasePart]: boolean } = {}
	local sockets = rigSockets(character)
	for _, d in character:GetDescendants() do
		local joint = Joints.as(d)
		local rule = if joint then JOINTS[joint.Name] else nil
		if joint and rule then
			local p0, p1 = release(joint, rule, sockets)
			if p0 and p1 then
				limbs[p0] = true
				limbs[p1] = true
			end
		end
	end
	for part in limbs do
		addCollider(part)
	end

	local function own()
		for _, part in parts do
			pcall(function()
				(part :: any):SetNetworkOwner(nil)
			end)
		end
	end
	own()

	-- One physics step later the limbs are bodies of their own; push them.
	-- Higher parts get more, so the body topples instead of sliding away.
	task.delay(0, function()
		if not character.Parent then
			return
		end
		own()
		if not blow or blow.dir.Magnitude < 0.05 then
			return
		end
		local dir = blow.dir.Unit
		for part in limbs do
			local height = math.clamp((part.Position.Y - root.Position.Y) / 2, -1, 1)
			local speed = (10 + 5 * height) * blow.strength
			part:ApplyImpulse((dir * speed + Vector3.new(0, 3 * blow.strength, 0)) * part.Mass)
		end
	end)
end

return Ragdoll
