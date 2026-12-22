--!strict
-- A small mesh kit. Generators add tubes, lathed profiles, extruded outlines,
-- soft boxes, rocks and leaves to a builder; `finish` works out the normals.
--
-- Pure math on Vector3 and CFrame: the same code runs in Roblox, in the unit
-- tests and in the preview renderer. Faces are triangles, counterclockwise
-- seen from outside. Units are studs.

local Mesh = {}

export type Builder = {
	points: { Vector3 },
	faces: { { number } },
	-- faces added while this is set are lit as if they sat on a ball around it
	puff: Vector3?,
	puffs: { [number]: Vector3 }, -- face index -> that center
}

export type Geometry = {
	points: { Vector3 }, -- the middle of the bounding box is at the origin
	faces: { { number } }, -- three point indices each
	normals: { Vector3 },
	corners: { { number } }, -- three normal indices per face
	size: Vector3, -- bounding box
	center: Vector3, -- where that box sat in the generator's own frame
}

function Mesh.new(): Builder
	return { points = {}, faces = {}, puff = nil, puffs = {} }
end

local function point(b: Builder, p: Vector3): number
	table.insert(b.points, p)
	return #b.points
end
Mesh.point = point

local function triangle(b: Builder, i: number, j: number, k: number)
	table.insert(b.faces, { i, j, k })
	if b.puff then
		b.puffs[#b.faces] = b.puff
	end
end
Mesh.triangle = triangle

local function quad(b: Builder, i: number, j: number, k: number, l: number, flip: boolean?)
	if flip then
		triangle(b, i, j, l)
		triangle(b, j, k, l)
	else
		triangle(b, i, j, k)
		triangle(b, i, k, l)
	end
end
Mesh.quad = quad

--------------------------------------------------------------------------------
-- Boxes and rocks: a grid over the surface of a cube, then pushed into shape
--------------------------------------------------------------------------------
-- axis of each cube side: u, v and the outward normal (u x v = w)
local SIDES = {
	{ u = Vector3.yAxis, v = Vector3.zAxis, w = Vector3.xAxis },
	{ u = Vector3.zAxis, v = Vector3.yAxis, w = -Vector3.xAxis },
	{ u = Vector3.zAxis, v = Vector3.xAxis, w = Vector3.yAxis },
	{ u = Vector3.xAxis, v = Vector3.zAxis, w = -Vector3.yAxis },
	{ u = Vector3.xAxis, v = Vector3.yAxis, w = Vector3.zAxis },
	{ u = Vector3.yAxis, v = Vector3.xAxis, w = -Vector3.zAxis },
}

-- `lines` are the grid positions along one edge, from -1 to 1. `place` turns a
-- point on the cube into a point of the shape.
local function cube(b: Builder, lines: { number }, place: (Vector3) -> Vector3)
	local shared: { [string]: number } = {}
	local function at(p: Vector3): number
		local key = `{math.round(p.X * 1000)}|{math.round(p.Y * 1000)}|{math.round(p.Z * 1000)}`
		local index = shared[key]
		if not index then
			index = point(b, place(p))
			shared[key] = index
		end
		return index
	end
	for _, s in SIDES do
		for i = 1, #lines - 1 do
			for j = 1, #lines - 1 do
				local a = at(s.w + s.u * lines[i] + s.v * lines[j])
				local c = at(s.w + s.u * lines[i + 1] + s.v * lines[j])
				local d = at(s.w + s.u * lines[i + 1] + s.v * lines[j + 1])
				local e = at(s.w + s.u * lines[i] + s.v * lines[j + 1])
				quad(b, a, c, d, e, (i + j) % 2 == 0)
			end
		end
	end
end

function Mesh.box(b: Builder, cf: CFrame, size: Vector3)
	cube(b, { -1, 1 }, function(p)
		return cf * (p * size / 2)
	end)
end

-- A box with rounded edges. `round` is the radius in studs.
function Mesh.softBox(b: Builder, cf: CFrame, size: Vector3, round: number, fine: boolean?)
	local half = size / 2
	local r = math.min(round, half.X * 0.98, half.Y * 0.98, half.Z * 0.98)
	local inner = half - Vector3.one * r
	-- grid lines sit where the rounding starts; the cube is stretched per axis
	local lines = if fine then { -1, -0.72, -0.36, 0.36, 0.72, 1 } else { -1, -0.5, 0.5, 1 }
	local flat = if fine then 0.36 else 0.5
	local function stretch(t: number, h: number, i: number): number
		local a = math.abs(t)
		local along = if a <= flat then a / flat * i else i + (a - flat) / (1 - flat) * (h - i)
		return math.sign(t) * along
	end
	cube(b, lines, function(p)
		local c = Vector3.new(stretch(p.X, half.X, inner.X), stretch(p.Y, half.Y, inner.Y), stretch(p.Z, half.Z, inner.Z))
		local core = Vector3.new(
			math.clamp(c.X, -inner.X, inner.X),
			math.clamp(c.Y, -inner.Y, inner.Y),
			math.clamp(c.Z, -inner.Z, inner.Z)
		)
		local out = c - core
		return cf * (if out.Magnitude > 1e-6 then core + out.Unit * r else c)
	end)
end

export type RockOptions = {
	detail: number, -- grid cells along an edge
	cuts: number, -- how many corners are broken off
	sharp: number, -- 6 worn round, 16 freshly broken
	rough: number, -- bumpiness, share of the size
	layers: number?, -- horizontal beds
	ledge: number?, -- how far soft beds are worn back
}

local function direction(rand: () -> number): Vector3
	local z = rand() * 2 - 1
	local a = rand() * math.pi * 2
	local r = math.sqrt(math.max(0, 1 - z * z))
	return Vector3.new(r * math.cos(a), z, r * math.sin(a))
end
Mesh.direction = direction

local function fbm(p: Vector3): number
	return math.noise(p.X, p.Y, p.Z) + 0.5 * math.noise(p.X * 2.1 + 5, p.Y * 2.1, p.Z * 2.1) + 0.25 * math.noise(p.X * 4.3, p.Y * 4.3 + 9, p.Z * 4.3)
end

-- An angular block of rock that fills a box of `size`: flat sides, broken-off
-- corners, rough faces and, for sedimentary rock, layers.
function Mesh.rock(b: Builder, cf: CFrame, size: Vector3, rand: () -> number, o: RockOptions)
	local planes: { { n: Vector3, h: number } } = {}
	for _, s in SIDES do
		local n = (s.w + direction(rand) * 0.16).Unit
		table.insert(planes, { n = n, h = 0.92 + rand() * 0.12 })
	end
	for _ = 1, o.cuts do
		local n = direction(rand)
		local reach = math.abs(n.X) + math.abs(n.Y) + math.abs(n.Z)
		table.insert(planes, { n = n, h = reach * (0.6 + rand() * 0.2) })
	end
	local seed = Vector3.new(rand(), rand(), rand()) * 90
	local lines = {}
	for i = 0, o.detail do
		table.insert(lines, i / o.detail * 2 - 1)
	end
	local layers = o.layers or 0
	local ledge = o.ledge or 0
	cube(b, lines, function(p)
		local d = p.Unit
		local sum = 0
		for _, plane in planes do
			local c = d:Dot(plane.n) / plane.h
			if c > 0 then
				sum += c ^ o.sharp
			end
		end
		local q = d * sum ^ (-1 / o.sharp)
		q *= 1 + o.rough * fbm(q * 1.3 + seed) + o.rough * 0.35 * math.noise(q.X * 5 + seed.X, q.Y * 5, q.Z * 5)
		if layers > 0 then
			local bed = (q.Y + 1) / 2 * layers + 0.35 * math.noise(q.X * 0.8 + seed.Y, 0, q.Z * 0.8)
			local index = math.floor(bed)
			local t = bed - index
			local soft = math.abs(math.noise(index * 7.31 + seed.Z, 0.5, 0.5)) * 2
			local back = 1 - ledge * (soft * 0.7 + 0.3) * (1 - math.abs(t * 2 - 1) ^ 4)
			q = Vector3.new(q.X * back, q.Y, q.Z * back)
		end
		return cf * (q * size / 2)
	end)
end

-- A lumpy ball, for foliage cores and stuffed things.
function Mesh.blob(b: Builder, cf: CFrame, size: Vector3, detail: number, lumps: number, rand: () -> number)
	local lines = {}
	for i = 0, detail do
		table.insert(lines, math.sin((i / detail - 0.5) * math.pi / 2) / math.sin(math.pi / 4))
	end
	local seed = Vector3.new(rand(), rand(), rand()) * 90
	cube(b, lines, function(p)
		local d = p.Unit
		return cf * (d * (1 + lumps * fbm(d * 1.7 + seed)) * size / 2)
	end)
end

--------------------------------------------------------------------------------
-- Round things
--------------------------------------------------------------------------------
-- Spins a profile of (radius, height) pairs, listed bottom to top, around Y.
-- `closed` joins the last pair to the first (rings, tires).
function Mesh.lathe(b: Builder, cf: CFrame, profile: { Vector2 }, sides: number, closed: boolean?)
	local rings: { { number } } = {}
	for _, p in profile do
		local ring = {}
		if p.X < 1e-4 and not closed then
			local tip = point(b, cf * Vector3.new(0, p.Y, 0))
			for k = 1, sides do
				ring[k] = tip
			end
		else
			for k = 1, sides do
				local a = (k - 1) / sides * math.pi * 2
				ring[k] = point(b, cf * Vector3.new(math.cos(a) * p.X, p.Y, math.sin(a) * p.X))
			end
		end
		table.insert(rings, ring)
	end
	local count = if closed then #rings else #rings - 1
	for i = 1, count do
		local low, high = rings[i], rings[i % #rings + 1]
		for k = 1, sides do
			local n = k % sides + 1
			if low[k] == low[n] then
				triangle(b, low[k], high[k], high[n])
			elseif high[k] == high[n] then
				triangle(b, low[k], high[k], low[n])
			else
				quad(b, low[k], high[k], high[n], low[n])
			end
		end
	end
end

-- A solid of revolution whose radius also changes with the angle: `radius(i, a)`
-- for ring `i` (heights listed bottom to top). Closed at both ends.
function Mesh.column(b: Builder, cf: CFrame, heights: { number }, sides: number, radius: (number, number) -> number)
	local rings: { { number } } = {}
	for i, y in heights do
		local ring = {}
		for k = 1, sides do
			local a = (k - 1) / sides * math.pi * 2
			local r = radius(i, a)
			ring[k] = point(b, cf * Vector3.new(math.cos(a) * r, y, math.sin(a) * r))
		end
		rings[i] = ring
	end
	for i = 1, #rings - 1 do
		for k = 1, sides do
			local n = k % sides + 1
			quad(b, rings[i][k], rings[i + 1][k], rings[i + 1][n], rings[i][n], (i + k) % 2 == 0)
		end
	end
	local low, high = point(b, cf * Vector3.new(0, heights[1], 0)), point(b, cf * Vector3.new(0, heights[#heights], 0))
	for k = 1, sides do
		local n = k % sides + 1
		triangle(b, low, rings[1][k], rings[1][n])
		triangle(b, high, rings[#rings][n], rings[#rings][k])
	end
end

export type TubeOptions = {
	ribs: number?, -- depth of the grooves between ribs (cactus)
	open: boolean?, -- no end caps
}

-- A tube along `path` with a radius per path point.
function Mesh.tube(b: Builder, path: { Vector3 }, radii: { number }, sides: number, options: TubeOptions?)
	local ribs = if options then options.ribs or 0 else 0
	local rings: { { number } } = {}
	local side = Vector3.xAxis
	for i, p in path do
		local ahead = path[math.min(i + 1, #path)] - path[math.max(i - 1, 1)]
		local t = if ahead.Magnitude > 1e-6 then ahead.Unit else Vector3.yAxis
		-- carry the frame along, so the tube doesn't twist
		side -= t * side:Dot(t)
		if side.Magnitude < 0.05 then
			side = t:Cross(Vector3.zAxis)
			if side.Magnitude < 0.05 then
				side = t:Cross(Vector3.xAxis)
			end
		end
		side = side.Unit
		local other = side:Cross(t)
		local ring = {}
		for k = 1, sides do
			local a = (k - 1) / sides * math.pi * 2
			local r = radii[i] * (if k % 2 == 0 then 1 - ribs else 1)
			ring[k] = point(b, p + (side * math.cos(a) + other * math.sin(a)) * r)
		end
		table.insert(rings, ring)
	end
	for i = 1, #rings - 1 do
		for k = 1, sides do
			local n = k % sides + 1
			quad(b, rings[i][k], rings[i + 1][k], rings[i + 1][n], rings[i][n])
		end
	end
	if not (options and options.open) then
		local first, last = point(b, path[1]), point(b, path[#path])
		for k = 1, sides do
			local n = k % sides + 1
			triangle(b, first, rings[1][k], rings[1][n])
			triangle(b, last, rings[#rings][n], rings[#rings][k])
		end
	end
end

-- A straight rod.
function Mesh.rod(b: Builder, from: Vector3, to: Vector3, radius: number, sides: number, tip: number?)
	Mesh.tube(b, { from, to }, { radius, tip or radius }, sides)
end

--------------------------------------------------------------------------------
-- Outlines with thickness
--------------------------------------------------------------------------------
local function area(outline: { Vector2 }): number
	local sum = 0
	for i, p in outline do
		local q = outline[i % #outline + 1]
		sum += p.X * q.Y - q.X * p.Y
	end
	return sum / 2
end

local function cross2(a: Vector2, b: Vector2, c: Vector2): number
	return (b.X - a.X) * (c.Y - a.Y) - (b.Y - a.Y) * (c.X - a.X)
end

-- Ear clipping. Returns triangles as indices into the outline.
local function triangulate(outline: { Vector2 }): { { number } }
	local left: { number } = {}
	for i in outline do
		table.insert(left, i)
	end
	local result: { { number } } = {}
	local guard = 0
	while #left > 3 and guard < 2000 do
		guard += 1
		local clipped = false
		for i = 1, #left do
			local ia, ib, ic = left[(i - 2) % #left + 1], left[i], left[i % #left + 1]
			local a, c, d = outline[ia], outline[ib], outline[ic]
			if cross2(a, c, d) <= 1e-9 then
				continue
			end
			local empty = true
			for _, other in left do
				if other ~= ia and other ~= ib and other ~= ic then
					local p = outline[other]
					if cross2(a, c, p) >= -1e-9 and cross2(c, d, p) >= -1e-9 and cross2(d, a, p) >= -1e-9 then
						empty = false
						break
					end
				end
			end
			if empty then
				table.insert(result, { ia, ib, ic })
				table.remove(left, i)
				clipped = true
				break
			end
		end
		if not clipped then
			break
		end
	end
	if #left == 3 then
		table.insert(result, { left[1], left[2], left[3] })
	end
	return result
end
Mesh.triangulate = triangulate

-- Pushes a 2D outline out along Z to `depth` (centered), with beveled edges.
-- The outline may be listed either way round. `taper` narrows the depth per
-- outline point (1 = full), which turns a car's side view into a car.
function Mesh.extrude(b: Builder, cf: CFrame, outline: { Vector2 }, depth: number, bevel: number?, taper: ((Vector2) -> number)?)
	local shape = outline
	if area(shape) < 0 then
		shape = {}
		for i = #outline, 1, -1 do
			table.insert(shape, outline[i])
		end
	end
	local n = #shape
	local inset = bevel or 0
	local function half(p: Vector2): number
		return depth / 2 * (if taper then taper(p) else 1)
	end
	-- the flat faces are the outline moved inward by the bevel
	local inner: { Vector2 } = {}
	for i, p in shape do
		local before, after = shape[(i - 2) % n + 1], shape[i % n + 1]
		local e1, e2 = (p - before).Unit, (after - p).Unit
		local n1, n2 = Vector2.new(-e1.Y, e1.X), Vector2.new(-e2.Y, e2.X)
		local sum = n1 + n2
		local move = if sum.Magnitude > 0.2 then sum / math.max(0.35, sum:Dot(n1)) else n1
		inner[i] = p + move * inset
	end
	local rings: { { number } } = {}
	local function ring(points: { Vector2 }, z: (Vector2) -> number)
		local list = {}
		for i, p in points do
			list[i] = point(b, cf * Vector3.new(p.X, p.Y, z(shape[i])))
		end
		table.insert(rings, list)
	end
	if inset > 0 then
		ring(inner, function(p)
			return -half(p)
		end)
	end
	ring(shape, function(p)
		return -half(p) + inset
	end)
	ring(shape, function(p)
		return half(p) - inset
	end)
	if inset > 0 then
		ring(inner, half)
	end
	for r = 1, #rings - 1 do
		for i = 1, n do
			local j = i % n + 1
			quad(b, rings[r][i], rings[r][j], rings[r + 1][j], rings[r + 1][i])
		end
	end
	local back, front = rings[1], rings[#rings]
	for _, t in triangulate(shape) do
		triangle(b, front[t[1]], front[t[2]], front[t[3]])
		triangle(b, back[t[3]], back[t[2]], back[t[1]])
	end
end

-- Side views are drawn looking at the right side: X runs forward, Y up. This
-- frame lays them along the model's -Z, with the thickness along X.
Mesh.SIDE_VIEW = CFrame.fromMatrix(Vector3.zero, -Vector3.zAxis, Vector3.yAxis, Vector3.xAxis)

--------------------------------------------------------------------------------
-- Leaves (seen from both sides: set DoubleSided on the part)
--------------------------------------------------------------------------------
-- A long blade that bends over: three sections, pointed.
function Mesh.blade(b: Builder, base: Vector3, tip: Vector3, width: number, droop: number, out: Vector3)
	local along = tip - base
	local side = along:Cross(out)
	side = if side.Magnitude > 1e-4 then side.Unit else Vector3.xAxis
	local mid = base + along * 0.5 + Vector3.new(0, droop, 0)
	local a, c = point(b, base - side * width / 2), point(b, base + side * width / 2)
	local d, e = point(b, mid - side * width * 0.42), point(b, mid + side * width * 0.42)
	local f = point(b, tip)
	quad(b, a, c, e, d)
	triangle(b, d, e, f)
end

-- A small pointed leaf facing `out`.
function Mesh.leaf(b: Builder, base: Vector3, dir: Vector3, out: Vector3, length: number, width: number)
	local side = dir:Cross(out)
	side = if side.Magnitude > 1e-4 then side.Unit else Vector3.xAxis
	local a = point(b, base)
	local c = point(b, base + dir * length * 0.45 + side * width / 2)
	local d = point(b, base + dir * length)
	local e = point(b, base + dir * length * 0.45 - side * width / 2)
	quad(b, a, c, d, e)
end

--------------------------------------------------------------------------------
-- Finishing
--------------------------------------------------------------------------------
-- Edges sharper than `crease` degrees stay hard, everything else is smooth.
function Mesh.finish(b: Builder, crease: number): Geometry
	local low = Vector3.one * math.huge
	local high = -low
	for _, p in b.points do
		low = low:Min(p)
		high = high:Max(p)
	end
	local center = (low + high) / 2
	local points = table.create(#b.points)
	for i, p in b.points do
		points[i] = p - center
	end

	local raw: { Vector3 } = table.create(#b.faces) -- length = twice the area
	local unit: { Vector3 } = table.create(#b.faces)
	local around: { { number } } = table.create(#points)
	for i in points do
		around[i] = {}
	end
	for i, f in b.faces do
		local n = (points[f[2]] - points[f[1]]):Cross(points[f[3]] - points[f[1]])
		local ball = b.puffs[i]
		if ball and n:Dot(b.points[f[1]] - ball) < 0 then
			-- leaves show their front to whoever stands outside
			b.faces[i] = { f[1], f[3], f[2] }
			f = b.faces[i]
			n = -n
		end
		raw[i] = n
		unit[i] = if n.Magnitude > 1e-12 then n.Unit else Vector3.yAxis
		for _, v in f do
			table.insert(around[v], i)
		end
	end
	local limit = math.cos(math.rad(crease))
	local normals: { Vector3 } = {}
	local corners: { { number } } = table.create(#b.faces)
	local shared: { [string]: number } = {}
	for i, f in b.faces do
		local list = {}
		local ball = b.puffs[i]
		for k, v in f do
			local n: Vector3
			if ball then
				local out = b.points[v] - ball
				n = if out.Magnitude > 1e-6 then out.Unit else Vector3.yAxis
			else
				local sum = Vector3.zero
				for _, other in around[v] do
					if unit[other]:Dot(unit[i]) >= limit then
						sum += raw[other]
					end
				end
				n = if sum.Magnitude > 1e-12 then sum.Unit else unit[i]
			end
			local key = `{v}|{math.round(n.X * 200)}|{math.round(n.Y * 200)}|{math.round(n.Z * 200)}`
			local index = shared[key]
			if not index then
				table.insert(normals, n)
				index = #normals
				shared[key] = index
			end
			list[k] = index
		end
		corners[i] = list
	end
	return { points = points, faces = b.faces, normals = normals, corners = corners, size = high - low, center = center }
end

-- Six times the enclosed volume: positive when every face looks outward.
function Mesh.volume(g: Geometry): number
	local sum = 0
	for _, f in g.faces do
		sum += g.points[f[1]]:Dot(g.points[f[2]]:Cross(g.points[f[3]]))
	end
	return sum
end

return Mesh
