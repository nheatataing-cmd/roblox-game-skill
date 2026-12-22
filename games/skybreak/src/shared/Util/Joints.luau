--!strict
-- Character joints come in two flavours:
--   Motor6D              classic rigs, and R6
--   AnimationConstraint  what new experiences spawn R15 avatars with
--                        (StarterPlayer.AvatarJointUpgrade), wired through
--                        attachments and paired with ball socket limits
-- Animations drive both through Transform. Code that only looks for Motor6D
-- finds nothing on the new rigs, so go through here instead.

local Joints = {}

export type Joint = Motor6D | AnimationConstraint

function Joints.as(inst: Instance?): Joint?
	if not inst then
		return nil
	elseif inst:IsA("Motor6D") then
		return inst
	elseif inst:IsA("AnimationConstraint") then
		return inst
	end
	return nil
end

-- A joint by name, usually inside the part it moves.
function Joints.find(model: Model, partName: string, jointName: string): Joint?
	local part = model:FindFirstChild(partName)
	return Joints.as(if part then part:FindFirstChild(jointName) else nil)
end

local function partOf(attachment: Attachment?): BasePart?
	local parent = if attachment then attachment.Parent else nil
	return if parent and parent:IsA("BasePart") then parent else nil
end

-- The joint's frame inside the part it hangs from (C0 on a Motor6D).
function Joints.c0(joint: Joint): CFrame
	if joint:IsA("AnimationConstraint") then
		local a = joint.Attachment0
		return if a then a.CFrame else CFrame.identity
	end
	return (joint :: Motor6D).C0
end

-- The two parts it connects and the joint's frame in each of them.
function Joints.frames(joint: Joint): (BasePart?, BasePart?, CFrame, CFrame)
	if joint:IsA("AnimationConstraint") then
		local a0, a1 = joint.Attachment0, joint.Attachment1
		return partOf(a0), partOf(a1), if a0 then a0.CFrame else CFrame.identity, if a1 then a1.CFrame else CFrame.identity
	end
	local m = joint :: Motor6D
	return m.Part0, m.Part1, m.C0, m.C1
end

return Joints
