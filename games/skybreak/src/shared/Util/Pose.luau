--!strict
-- Whole-body poses, as an offset in the HumanoidRootPart's own space.
-- Clients draw them on living characters (WorldVisuals). The server uses the
-- same offsets to start a ragdoll from the pose everyone was looking at, so a
-- downed player doesn't pop back upright before falling.

local Pose = {}

local STAND = CFrame.identity
local PRONE = CFrame.new(0, -2.3, 0) * CFrame.Angles(math.rad(-78), 0, 0)
local CROUCH = CFrame.new(0, -1.1, 0) * CFrame.Angles(math.rad(-14), 0, 0)
local SLIDE = CFrame.new(0, -1.6, 0) * CFrame.Angles(math.rad(32), 0, 0)
local SKYDIVE = CFrame.Angles(math.rad(-72), 0, 0)

-- `move` is the character's "Move" attribute.
function Pose.offset(downed: boolean, move: any): CFrame
	if downed then
		return PRONE
	elseif move == "crouch" then
		return CROUCH
	elseif move == "slide" then
		return SLIDE
	elseif move == "skydive" then
		return SKYDIVE
	end
	return STAND
end

return Pose
