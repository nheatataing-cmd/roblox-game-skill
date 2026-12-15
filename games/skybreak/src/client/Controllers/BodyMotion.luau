--!strict
-- Procedural hit reactions. The server says who got hit, from which way and
-- how hard; here each hit kicks a few joints (hips, waist, neck) on damped
-- springs, layered on top of whatever animation is playing. Cosmetic only:
-- it never moves the character's actual position.

local BodyMotion = {}

type Spring = { x: Vector3, v: Vector3 } -- angular offset (pitch, yaw, roll) and velocity
type Body = { root: Spring, waist: Spring, neck: Spring, last: number }

local bodies: { [Model]: Body } = {}

-- ~16 rad/s natural frequency, a little under critically damped: a sharp
-- flinch with one small overshoot, settled in about a third of a second.
local STIFFNESS = 240
local DAMPING = 21
local LIMIT = math.rad(30)

local function newSpring(): Spring
	return { x = Vector3.zero, v = Vector3.zero }
end

local function clampVec(v: Vector3, limit: number): Vector3
	return Vector3.new(math.clamp(v.X, -limit, limit), math.clamp(v.Y, -limit, limit), math.clamp(v.Z, -limit, limit))
end

-- `dir` is the direction the hit traveled (attacker to victim), in world space.
function BodyMotion.impulse(model: Model, dir: Vector3, amount: number, head: boolean)
	local root = model:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return
	end
	local body = bodies[model]
	if not body then
		body = { root = newSpring(), waist = newSpring(), neck = newSpring(), last = 0 }
		bodies[model] = body
	end
	local b = body :: Body
	-- the push in the character's own frame (it faces -Z)
	local push = if dir.Magnitude > 1e-3 then root.CFrame:VectorToObjectSpace(dir.Unit) else Vector3.new(0, 0, 1)
	-- torque of a push at chest height: r x F with r pointing up gives
	-- (pz, 0, -px): hits from the front tip the body back, from the right tip
	-- it left. A little twist toward the hit side reads as a shoulder hit.
	local axis = Vector3.new(push.Z, push.X * 0.6, -push.X)
	local strength = math.clamp(amount / 30, 0.25, 1.4)
	local kick = axis * strength * 7
	b.waist.v += kick
	b.root.v += kick * 0.4
	b.neck.v += kick * (if head then 2.4 else 0.8)
	b.last = os.clock()
end

local function step(s: Spring, dt: number)
	local a = -s.x * STIFFNESS - s.v * DAMPING
	s.v += a * dt
	s.x = clampVec(s.x + s.v * dt, LIMIT)
end

local function rotation(x: Vector3): CFrame?
	if x.Magnitude < 1e-3 then
		return nil
	end
	return CFrame.Angles(x.X, x.Y, x.Z)
end

-- Advances the springs and returns the rotations for the root, waist and
-- neck joints this frame (nil where the joint is at rest).
function BodyMotion.offsets(model: Model, dt: number): (CFrame?, CFrame?, CFrame?)
	local b = bodies[model]
	if not b then
		return nil, nil, nil
	end
	-- big frame hitches would make the springs explode: step in pieces
	local remaining = math.min(dt, 0.1)
	while remaining > 0 do
		local h = math.min(remaining, 1 / 60)
		step(b.root, h)
		step(b.waist, h)
		step(b.neck, h)
		remaining -= h
	end
	local resting = b.root.x.Magnitude + b.waist.x.Magnitude + b.neck.x.Magnitude < 1e-3
		and b.root.v.Magnitude + b.waist.v.Magnitude + b.neck.v.Magnitude < 1e-2
	if resting and os.clock() - b.last > 0.5 then
		bodies[model] = nil
		return nil, nil, nil
	end
	return rotation(b.root.x), rotation(b.waist.x), rotation(b.neck.x)
end

function BodyMotion.forget(model: Model)
	bodies[model] = nil
end

return BodyMotion
