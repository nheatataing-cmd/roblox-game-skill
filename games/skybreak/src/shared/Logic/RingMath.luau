--!strict
-- Pure ring (safe zone) math. The server and every client compute the ring
-- from the same replicated numbers, so the wall moves smoothly on clients and
-- damage checks on the server agree with what players see.

local RingMath = {}

export type RingState = {
	round: number, -- 0 before the first close, then 1..N
	x0: number,
	z0: number,
	r0: number, -- circle at shrinkStart
	x1: number,
	z1: number,
	r1: number, -- circle at shrinkEnd (the next safe zone)
	shrinkStart: number, -- server time
	shrinkEnd: number,
	dps: number,
}

-- Current circle at server time t. Linear interpolation like most BRs: the
-- wall speed is predictable, which is what players plan rotations around.
function RingMath.circleAt(state: RingState, t: number): (number, number, number)
	if t <= state.shrinkStart then
		return state.x0, state.z0, state.r0
	end
	if t >= state.shrinkEnd or state.shrinkEnd <= state.shrinkStart then
		return state.x1, state.z1, state.r1
	end
	local a = (t - state.shrinkStart) / (state.shrinkEnd - state.shrinkStart)
	return state.x0 + (state.x1 - state.x0) * a,
		state.z0 + (state.z1 - state.z0) * a,
		state.r0 + (state.r1 - state.r0) * a
end

function RingMath.isInside(cx: number, cz: number, r: number, x: number, z: number): boolean
	local dx = x - cx
	local dz = z - cz
	return dx * dx + dz * dz <= r * r
end

-- Distance from the point to the ring edge. Positive = inside, negative = outside.
function RingMath.edgeDistance(cx: number, cz: number, r: number, x: number, z: number): number
	local dx = x - cx
	local dz = z - cz
	return r - math.sqrt(dx * dx + dz * dz)
end

-- Picks the next center so the next circle sits fully inside the current one
-- and its center stays within `limit` of the map center (0, 0).
-- rand() must return a number in [0, 1).
function RingMath.pickNextCenter(
	rand: () -> number,
	cx: number,
	cz: number,
	r: number,
	nextR: number,
	limit: number
): (number, number)
	local maxOffset = math.max(0, r - nextR)
	for _ = 1, 30 do
		local angle = rand() * math.pi * 2
		-- sqrt for an even distribution over the disc
		local dist = math.sqrt(rand()) * maxOffset
		local x = cx + math.cos(angle) * dist
		local z = cz + math.sin(angle) * dist
		if x * x + z * z <= limit * limit then
			return x, z
		end
	end
	-- Fallback: move toward the map center as far as the constraint allows.
	local d = math.sqrt(cx * cx + cz * cz)
	if d < 1e-6 then
		return cx, cz
	end
	local step = math.min(maxOffset, d)
	return cx - cx / d * step, cz - cz / d * step
end

return RingMath
