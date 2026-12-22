--!strict
-- Sculpted nature: chiselled rock, cliff faces, trees with clumped foliage,
-- cacti and brush. Each generator gets its own random stream and returns
-- finished geometry in studs. Tree parts that need different colors are
-- separate meshes ("umbrella1.wood", "umbrella1.leaf") that share a frame:
-- the ground is at Y = 0 and the trunk stands on the origin.

local Mesh = require(script.Parent.Mesh)

type Builder = Mesh.Builder
type Geometry = Mesh.Geometry
type Rand = () -> number
export type Generator = (rand: Rand) -> Geometry

local Nature: { [string]: Generator } = {}

local UP = Vector3.yAxis

local function rr(rand: Rand, a: number, b: number): number
	return a + (b - a) * rand()
end

local function spin(a: number): Vector3
	return Vector3.new(math.cos(a), 0, math.sin(a))
end

--------------------------------------------------------------------------------
-- Rock
--------------------------------------------------------------------------------
-- A block broken off a sandstone wall: flat faces, snapped corners, beds.
Nature.boulder = function(rand)
	local b = Mesh.new()
	Mesh.rock(b, CFrame.identity, Vector3.new(6, 5, 6), rand, { detail = 7, cuts = 7, sharp = 15, rough = 0.05, layers = 3, ledge = 0.09 })
	return Mesh.finish(b, 24)
end

-- Harder rock: many facets, no beds.
Nature.crag = function(rand)
	local b = Mesh.new()
	Mesh.rock(b, CFrame.identity, Vector3.new(6, 6, 6), rand, { detail = 7, cuts = 13, sharp = 18, rough = 0.045 })
	return Mesh.finish(b, 22)
end

-- A flat bed of rock, worn back between the hard layers.
Nature.slab = function(rand)
	local b = Mesh.new()
	Mesh.rock(b, CFrame.identity, Vector3.new(14, 4, 11), rand, { detail = 9, cuts = 6, sharp = 16, rough = 0.05, layers = 3, ledge = 0.12 })
	return Mesh.finish(b, 26)
end

-- Loose stones that nobody looks at closely.
Nature.stone = function(rand)
	local b = Mesh.new()
	Mesh.rock(b, CFrame.identity, Vector3.new(2, 1.5, 2), rand, { detail = 3, cuts = 6, sharp = 12, rough = 0.06 })
	return Mesh.finish(b, 20)
end

-- Flat vertical faces around a rock column: how far out the rock reaches in
-- direction `a`, for faces with random distances. 1 on average.
local function faces(rand: Rand, count: number): (number) -> number
	local planes = {}
	for i = 1, count do
		table.insert(planes, { a = (i + rr(rand, -0.35, 0.35)) / count * math.pi * 2, h = rr(rand, 0.82, 1.04) })
	end
	return function(a: number): number
		local best = math.huge
		for _, plane in planes do
			local c = math.cos(a - plane.a)
			if c > 0.25 then
				best = math.min(best, plane.h / c)
			end
		end
		return math.min(best, 1.35)
	end
end

type Bed = { y: number, back: number }

-- Horizontal beds: hard ones stand proud with a crisp edge, soft ones are
-- worn back. Returns ring heights with how far each is set in.
local function beds(rand: Rand, height: number, low: number, high: number, depth: number): { Bed }
	local list: { Bed } = {}
	local y = 0
	local hard = true
	while y < height do
		local h = rr(rand, low, high) * (if hard then 1 else 0.5)
		if y + h > height - low * 0.4 then
			h = height - y
			hard = true
		end
		local back = if hard then rr(rand, 0, depth * 0.35) else rr(rand, depth * 0.7, depth)
		local lip = math.min(h * 0.18, 0.9 + height * 0.004)
		table.insert(list, { y = y + lip, back = back })
		table.insert(list, { y = y + h * 0.55, back = back + depth * rr(rand, -0.06, 0.1) })
		table.insert(list, { y = y + h - lip, back = back })
		y += h
		hard = not hard
	end
	list[1].y = 0
	list[#list].y = height
	return list
end

-- A freestanding pillar of layered rock under a wider, hard cap.
Nature.hoodoo = function(rand)
	local b = Mesh.new()
	local height, base = 23, rr(rand, 3.6, 4.4)
	local layers = beds(rand, height * 0.82, 2.6, 5.6, 0.2)
	local around = faces(rand, 6)
	local seed = rand() * 90
	local heights = {}
	for _, bed in layers do
		table.insert(heights, bed.y)
	end
	local lean = spin(rand() * 6.3) * 0.05
	local function sway(y: number): Vector3
		return lean * y
	end
	-- the shaft, thinnest just under the cap
	local shaft = Mesh.new()
	Mesh.column(shaft, CFrame.identity, heights, 16, function(i, a)
		local t = heights[i] / height
		local taper = 1 - 0.55 * t + 0.4 * (1 - t) ^ 5
		local wear = layers[i].back * (1 + 1.6 * math.noise(math.cos(a) * 0.9 + seed, heights[i] * 0.2, math.sin(a) * 0.9))
		return base * taper * (1 - wear) * around(a + t * 0.5) * (1 + 0.16 * math.noise(math.cos(a) * 1.4 + seed, heights[i] * 0.3, math.sin(a) * 1.4))
	end)
	for i, p in shaft.points do
		shaft.points[i] = p + sway(p.Y)
	end
	local offset = #b.points
	for _, p in shaft.points do
		Mesh.point(b, p)
	end
	for _, f in shaft.faces do
		Mesh.triangle(b, f[1] + offset, f[2] + offset, f[3] + offset)
	end
	local cap = Vector3.new(base * rr(rand, 1.35, 1.7), height * 0.26, base * rr(rand, 1.35, 1.7))
	Mesh.rock(b, CFrame.new(sway(height * 0.9) + UP * height * 0.88) * CFrame.Angles(0, rand() * 6.3, 0), cap, rand, { detail = 6, cuts = 6, sharp = 14, rough = 0.05, layers = 2, ledge = 0.1 })
	return Mesh.finish(b, 26)
end

-- A whole butte: sheer flat faces split by cracks, stepped where soft beds
-- wore away. Only the rock tower: the terrain makes the rubble slope below.
Nature.butte = function(rand)
	local b = Mesh.new()
	local height = 100
	local layers = beds(rand, height, 9, 24, 0.09)
	local heights = {}
	for _, bed in layers do
		table.insert(heights, bed.y)
	end
	local lower, upper = faces(rand, 9), faces(rand, 7)
	local step = rr(rand, 0.45, 0.62) -- a wide ledge partway up
	local seed = rand() * 90
	local sides = 44
	-- cracks run the full height, always on the same few directions
	local cracks: { [number]: number } = {}
	for _ = 1, 9 do
		cracks[math.floor(rand() * sides)] = rr(rand, 0.05, 0.13)
	end
	Mesh.column(b, CFrame.identity, heights, sides, function(i, a)
		local y = heights[i]
		local t = y / height
		local above = t > step
		local side = math.floor(a / (math.pi * 2) * sides + 0.5)
		local r = if above then 27 * upper(a) else 34 * lower(a)
		r *= 1 - 0.05 * t
		r *= 1 - layers[i].back
		r *= 1 - (cracks[side] or 0)
		return r * (1 + 0.06 * math.noise(math.cos(a) * 2 + seed, y * 0.03, math.sin(a) * 2) + 0.025 * math.noise(math.cos(a) * 9, y * 0.12 + seed, math.sin(a) * 9))
	end)
	return Mesh.finish(b, 24)
end

-- A stretch of cliff face, 64 wide and 100 high, looking toward -Z. Columns
-- split by cracks, stepped back where soft beds wore away. The rim curves
-- back into the hill so pieces can be overlapped.
Nature.cliff = function(rand)
	local b = Mesh.new()
	local width, height = 64, 100
	local seed = rand() * 90
	type Column = { left: number, right: number, depth: number, tilt: number }
	local columns: { Column } = {}
	local x = -width / 2
	while x < width / 2 - 0.1 do
		local w = rr(rand, 7, 17)
		if x + w > width / 2 - 6 then
			w = width / 2 - x
		end
		table.insert(columns, { left = x, right = x + w, depth = rr(rand, -5, 5), tilt = rr(rand, -0.28, 0.28) })
		x += w
	end
	local layers = beds(rand, height, 9, 24, 3.2)
	local step1, step2 = rr(rand, 0.3, 0.45) * height, rr(rand, 0.62, 0.78) * height
	local back1, back2 = rr(rand, 3, 6), rr(rand, 3, 7)
	-- each column has two edge lines and two in between, so cracks stay sharp
	type Line = { x: number, column: number, crack: boolean }
	local lines: { Line } = {}
	for i, c in columns do
		local w = c.right - c.left
		for k, t in { 0.05, 0.36, 0.68, 0.95 } do
			table.insert(lines, { x = c.left + w * t, column = i, crack = false })
			if k == 4 and i < #columns then
				table.insert(lines, { x = c.right, column = i, crack = true })
			end
		end
	end
	local grid: { { number } } = {}
	local function depthAt(line: Line, y: number, back: number): number
		local c = columns[line.column]
		local bed = math.floor(y / 22)
		-- soft beds are eaten away in some columns and barely marked in others
		local wear = math.clamp(0.75 + 2.2 * math.noise(line.column * 1.7, y * 0.05 + seed, 0.7), 0.1, 1.9)
		local z = c.depth + c.tilt * (line.x - (c.left + c.right) / 2) + back * wear
		z += math.noise(line.column * 3.7 + seed, bed * 1.9, 0.5) * 3
		if y > step1 then
			z += back1
		end
		if y > step2 then
			z += back2
		end
		if line.crack then
			z = math.max(z, columns[line.column + 1].depth) + 3.4
		end
		local edge = math.abs(line.x) / (width / 2)
		z += 16 * math.max(0, edge - 0.72) ^ 1.5 * 3
		return z + math.noise(line.x * 0.35 + seed, y * 0.16, 3.3) * 0.9
	end
	local rows: { { y: number, back: number } } = {}
	for _, bed in layers do
		table.insert(rows, { y = bed.y, back = bed.back })
	end
	for r, row in rows do
		grid[r] = {}
		for k, line in lines do
			local y = row.y
			if r == #rows then
				y -= 3 + 6 * math.abs(math.noise(line.column * 2.3 + seed, 7, 0.2))
			end
			grid[r][k] = Mesh.point(b, Vector3.new(line.x, y, depthAt(line, row.y, row.back)))
		end
	end
	-- the rim: up a little, then back into the hill
	local rim: { number } = {}
	local tail: { number } = {}
	for k, line in lines do
		local top = b.points[grid[#rows][k]]
		rim[k] = Mesh.point(b, top + Vector3.new(0, rr(rand, 0.6, 1.8), rr(rand, 2, 4)))
		tail[k] = Mesh.point(b, Vector3.new(line.x, top.Y - 1.5, 26))
	end
	table.insert(grid, rim)
	table.insert(grid, tail)
	for r = 1, #grid - 1 do
		for k = 1, #lines - 1 do
			Mesh.quad(b, grid[r][k], grid[r + 1][k], grid[r + 1][k + 1], grid[r][k + 1], (r + k) % 2 == 0)
		end
	end
	return Mesh.finish(b, 26)
end

-- Chunks of rock that slid off a cliff, heaped up.
Nature.talus = function(rand)
	local b = Mesh.new()
	for i = 1, 11 do
		local s = rr(rand, 2.2, 6) * (if i <= 3 then 1.4 else 1)
		local p = spin(rand() * 6.3) * rr(rand, 0, 9)
		local size = Vector3.new(s * rr(rand, 0.8, 1.3), s * rr(rand, 0.55, 0.9), s * rr(rand, 0.8, 1.3))
		local y = math.max(0, 3 - p.Magnitude * 0.35)
		Mesh.rock(b, CFrame.new(p.X, y + s * 0.2, p.Z) * CFrame.Angles(rr(rand, -0.5, 0.5), rand() * 6.3, rr(rand, -0.5, 0.5)), size, rand, { detail = 3, cuts = 6, sharp = 14, rough = 0.05 })
	end
	return Mesh.finish(b, 20)
end

--------------------------------------------------------------------------------
-- Trees
--------------------------------------------------------------------------------
type Limb = { tip: Vector3, dir: Vector3, radius: number }

-- A bent, tapering branch. Returns where it ends.
local function limb(b: Builder, rand: Rand, from: Vector3, dir: Vector3, length: number, r0: number, r1: number, lift: number, wiggle: number, sides: number): Limb
	local path, radii = { from }, { r0 }
	local segments = 4
	local d = dir.Unit
	local p = from
	for i = 1, segments do
		d = (d + UP * lift + Mesh.direction(rand) * wiggle).Unit
		p += d * length / segments
		table.insert(path, p)
		table.insert(radii, r0 + (r1 - r0) * i / segments)
	end
	Mesh.tube(b, path, radii, sides)
	return { tip = p, dir = d, radius = r1 }
end

-- A mass of leaves: a lumpy core with a coat of leaves lying on it like
-- shingles, all lit like one soft ball.
local function clump(b: Builder, rand: Rand, center: Vector3, size: Vector3, leaves: number, leaf: number)
	b.puff = center - UP * size.Y * 0.45
	Mesh.blob(b, CFrame.new(center) * CFrame.Angles(0, rand() * 6.3, 0), size * 0.84, 4, 0.2, rand)
	for i = 1, leaves do
		-- spread evenly (a spiral over the ball), denser on top
		local t = (i - 0.5) / leaves
		local y = 1 - 1.62 * t
		local r = math.sqrt(math.max(0, 1 - y * y))
		local a = i * 2.39996 + rr(rand, -0.3, 0.3)
		local d = Vector3.new(math.cos(a) * r, y, math.sin(a) * r)
		local at = center + d * size / 2 * rr(rand, 0.8, 0.97)
		-- lie along the surface, tips lifted and pointing outward and down
		local down = (d * 0.55 + Vector3.new(d.X, -0.5, d.Z) + Mesh.direction(rand) * 0.45)
		local out = (d + Mesh.direction(rand) * 0.3).Unit
		Mesh.leaf(b, at, if down.Magnitude > 1e-3 then down.Unit else out, out, leaf * rr(rand, 0.8, 1.3), leaf * rr(rand, 0.6, 0.85))
	end
	b.puff = nil
end

-- Builds a tree once and hands out its wood or its leaves. Both calls replay
-- the same random stream, so the two meshes always fit together.
local function twoPart(name: string, build: (wood: Builder, leaf: Builder, rand: Rand) -> (), leafCrease: number?)
	Nature[name .. ".wood"] = function(rand)
		local wood = Mesh.new()
		build(wood, Mesh.new(), rand)
		return Mesh.finish(wood, 50)
	end
	Nature[name .. ".leaf"] = function(rand)
		local leaf = Mesh.new()
		build(Mesh.new(), leaf, rand)
		return Mesh.finish(leaf, leafCrease or 60)
	end
end

-- The signature tree: a leaning, forked trunk under flat layered crowns.
twoPart("umbrella", function(wood, leaf, rand)
	local height = rr(rand, 11, 15)
	local lean = spin(rand() * 6.3) * rr(rand, 0.1, 0.35)
	-- roots flaring into the ground
	for i = 1, 4 do
		local a = i / 4 * 6.283 + rr(rand, -0.4, 0.4)
		limb(wood, rand, Vector3.new(0, 1.3, 0), spin(a) - UP * 0.5, 2.6, 0.55, 0.16, -0.12, 0.05, 5)
	end
	local trunk = limb(wood, rand, Vector3.new(0, -0.6, 0), UP + lean, height * 0.55, 1.05, 0.7, 0.1, 0.16, 8)
	local crowns = math.floor(rr(rand, 4, 5.99))
	for i = 1, crowns do
		local a = i / crowns * 6.283 + rr(rand, -0.5, 0.5)
		local reach = rr(rand, 5, 8.5)
		local arm = limb(wood, rand, trunk.tip - trunk.dir * rr(rand, 0, 1.6), spin(a) + UP * rr(rand, 0.35, 1.25), reach, 0.5, 0.2, 0.16, 0.18, 6)
		local size = Vector3.new(rr(rand, 7, 10.5), rr(rand, 3.4, 5), rr(rand, 7, 10.5))
		clump(leaf, rand, arm.tip + UP * size.Y * 0.2, size, 64, 1.7)
	end
	local size = Vector3.new(rr(rand, 8, 10), rr(rand, 4.4, 6), rr(rand, 8, 10))
	clump(leaf, rand, trunk.tip + trunk.dir * 6 + UP * 1.6, size, 70, 1.7)
	limb(wood, rand, trunk.tip, trunk.dir, 6, 0.6, 0.2, 0.1, 0.12, 6)
end)

-- A tall narrow conifer for the high ground: drooping skirts of needles.
twoPart("spire", function(wood, leaf, rand)
	local height = rr(rand, 20, 26)
	limb(wood, rand, Vector3.new(0, -0.6, 0), UP, height * 0.96, 0.95, 0.12, 0.05, 0.03, 7)
	local rows = 8
	for i = 0, rows - 1 do
		local t = i / (rows - 1)
		local y = height * (0.2 + 0.76 * t)
		local reach = (1 - t) ^ 0.8 * height * 0.2 + 0.8
		leaf.puff = Vector3.new(0, y - reach * 0.6, 0)
		local count = math.floor(15 - t * 7)
		for k = 1, count do
			local a = (k + rand() * 0.6) / count * 6.283 + i
			local out = spin(a)
			local r = reach * rr(rand, 0.8, 1.15)
			local base = Vector3.new(0, y + reach * 0.42, 0) + out * 0.2
			local tip = Vector3.new(0, y - r * 0.28, 0) + out * r
			Mesh.blade(leaf, base, tip, r * 0.62, 0.35 * r * 0.4, UP)
		end
	end
	leaf.puff = nil
end)

-- A coastal palm: ringed, curving trunk and a crown of feathered fronds.
twoPart("palm", function(wood, leaf, rand)
	local height = rr(rand, 15, 20)
	local lean = spin(rand() * 6.3) * rr(rand, 2, 5)
	local path, radii = {}, {}
	for i = 0, 9 do
		local t = i / 9
		table.insert(path, Vector3.new(lean.X * t * t, height * t - 0.5, lean.Z * t * t))
		table.insert(radii, (0.85 - 0.42 * t) * (if i % 2 == 0 then 1.1 else 0.94))
	end
	Mesh.tube(wood, path, radii, 8)
	local top = path[#path]
	Mesh.blob(wood, CFrame.new(top), Vector3.new(1.5, 1.3, 1.5), 2, 0.1, rand)
	leaf.puff = top - UP * 3
	local fronds = 13
	for i = 1, fronds do
		local a = i / fronds * 6.283 + rr(rand, -0.15, 0.15)
		local out = spin(a)
		local rise = if i % 2 == 0 then rr(rand, 0.55, 0.9) else rr(rand, 0.05, 0.35)
		local length = rr(rand, 7, 9)
		-- the spine arcs up and then hangs
		local function spine(t: number): Vector3
			return top + out * length * t * (1 - 0.12 * t) + UP * (rise * length * t - length * 0.95 * t * t)
		end
		local side = out:Cross(UP)
		local leaflets = 8
		for k = 1, leaflets do
			local t = k / (leaflets + 0.5)
			local at = spine(t)
			local ahead = (spine(t + 0.08) - at).Unit
			local long = length * 0.34 * math.sin(math.pi * math.min(1, t * 0.85 + 0.16)) + 0.5
			for _, s in { -1, 1 } do
				local tip = at + (side * s * 0.85 + ahead * 0.75 - UP * 0.42).Unit * long
				local a1 = Mesh.point(leaf, at - ahead * 0.42)
				local a2 = Mesh.point(leaf, at + ahead * 0.42)
				local a3 = Mesh.point(leaf, tip)
				if s > 0 then
					Mesh.triangle(leaf, a1, a2, a3)
				else
					Mesh.triangle(leaf, a2, a1, a3)
				end
			end
		end
	end
	leaf.puff = nil
end)

-- A spiky desert tree: thick forking arms, each ending in a burst of blades.
twoPart("yucca", function(wood, leaf, rand)
	local function burst(at: Vector3, dir: Vector3, scale: number)
		leaf.puff = at - dir * scale * 0.4
		for _ = 1, 34 do
			local d = (Mesh.direction(rand) + dir * 0.55).Unit
			Mesh.blade(leaf, at + d * 0.2, at + d * rr(rand, 1.7, 2.5) * scale, 0.34 * scale, 0.05, dir)
		end
		leaf.puff = nil
	end
	local trunk = limb(wood, rand, Vector3.new(0, -0.6, 0), UP + spin(rand() * 6.3) * 0.12, rr(rand, 5.5, 7.5), 0.95, 0.72, 0.05, 0.12, 7)
	local arms = math.floor(rr(rand, 3, 4.99))
	for i = 1, arms do
		local a = i / arms * 6.283 + rr(rand, -0.5, 0.5)
		local arm = limb(wood, rand, trunk.tip - trunk.dir * rr(rand, 0.2, 2.4), spin(a) + UP * 0.35, rr(rand, 3, 4.6), 0.62, 0.5, 0.3, 0.14, 6)
		if rand() < 0.45 then
			local twig = limb(wood, rand, arm.tip - arm.dir * 0.8, spin(a + rr(rand, -1.1, 1.1)) + UP * 0.7, rr(rand, 1.8, 2.8), 0.5, 0.42, 0.25, 0.12, 6)
			burst(twig.tip, twig.dir, 0.9)
		end
		burst(arm.tip, arm.dir, 1)
	end
end)

-- Bare and bleached.
Nature.deadwood = function(rand)
	local b = Mesh.new()
	local trunk = limb(b, rand, Vector3.new(0, -0.6, 0), UP + spin(rand() * 6.3) * 0.25, rr(rand, 5, 7.5), 0.75, 0.5, 0.06, 0.24, 7)
	for i = 1, 4 do
		local a = i / 4 * 6.283 + rr(rand, -0.6, 0.6)
		local arm = limb(b, rand, trunk.tip - trunk.dir * rr(rand, 0, 2.6), spin(a) + UP * rr(rand, 0.5, 1.4), rr(rand, 3.4, 5.4), 0.36, 0.13, 0.12, 0.34, 5)
		for _ = 1, 2 do
			limb(b, rand, arm.tip - arm.dir * rr(rand, 0.3, 2), spin(a + rr(rand, -1.4, 1.4)) + UP * rr(rand, 0.3, 1.2), rr(rand, 1.6, 2.8), 0.15, 0.05, 0.1, 0.35, 4)
		end
	end
	return Mesh.finish(b, 50)
end

-- A tall ribbed cactus with raised arms.
Nature.saguaro = function(rand)
	local b = Mesh.new()
	local height = rr(rand, 11, 16)
	local function column(path: { Vector3 }, radius: number)
		-- round off the top
		local radii = {}
		for i = 1, #path do
			radii[i] = radius
		end
		local last, before = path[#path], path[#path - 1]
		local dir = (last - before).Unit
		table.insert(path, last + dir * radius * 0.55)
		table.insert(radii, radius * 0.78)
		table.insert(path, last + dir * radius * 0.85)
		table.insert(radii, radius * 0.35)
		Mesh.tube(b, path, radii, 20, { ribs = 0.16 })
	end
	column({ Vector3.new(0, -0.6, 0), Vector3.new(0, height * 0.35, 0), Vector3.new(0.1, height * 0.7, 0), Vector3.new(0, height, 0.1) }, rr(rand, 0.95, 1.2))
	local arms = math.floor(rr(rand, 1, 3.99))
	local start = rand() * 6.3
	for i = 1, arms do
		local out = spin(start + i * rr(rand, 1.7, 2.6))
		local y = height * rr(rand, 0.32, 0.55)
		local reach = rr(rand, 2, 2.8)
		local rise = height * rr(rand, 0.22, 0.42)
		column({
			UP * y + out * 0.5,
			UP * (y + 0.1) + out * reach * 0.75,
			UP * (y + 0.7) + out * reach,
			UP * (y + rise * 0.6) + out * reach * 1.02,
			UP * (y + rise) + out * reach,
		}, rr(rand, 0.6, 0.75))
	end
	return Mesh.finish(b, 28)
end

--------------------------------------------------------------------------------
-- Brush
--------------------------------------------------------------------------------
-- A rounded desert bush.
Nature.sage = function(rand)
	local b = Mesh.new()
	for i = 1, 3 do
		local s = if i == 1 then 1 else rr(rand, 0.55, 0.8)
		local at = if i == 1 then Vector3.new(0, 0.9, 0) else spin(rand() * 6.3) * rr(rand, 1.1, 1.7) + UP * 0.6 * s
		clump(b, rand, at, Vector3.new(3.2, 2.3, 3.2) * s, math.floor(52 * s), 0.66)
	end
	return Mesh.finish(b, 60)
end

-- Dry grass.
Nature.tuft = function(rand)
	local b = Mesh.new()
	b.puff = Vector3.new(0, -3, 0)
	for _ = 1, 30 do
		local out = spin(rand() * 6.3)
		local base = out * rr(rand, 0, 0.45)
		local tip = base + out * rr(rand, 0.4, 1.5) + UP * rr(rand, 1.2, 2.5)
		Mesh.blade(b, base, tip, rr(rand, 0.12, 0.2), 0.18, UP:Cross(out))
	end
	return Mesh.finish(b, 60)
end

-- Creepers hanging over a ledge or down a wall. The wall is at +Z.
Nature.vines = function(rand)
	local b = Mesh.new()
	b.puff = Vector3.new(0, -3, 6)
	for i = 1, 7 do
		local x = -3.6 + i * 0.95 + rr(rand, -0.3, 0.3)
		local length = rr(rand, 2.5, 6.5)
		local count = math.floor(length * 5)
		for k = 1, count do
			local y = -k / count * length
			local sway = math.sin(k * 0.7 + i) * 0.25
			local dir = (Vector3.new(rr(rand, -0.9, 0.9), -0.8, -0.35)).Unit
			Mesh.leaf(b, Vector3.new(x + sway, y, rr(rand, -0.3, 0)), dir, -Vector3.zAxis, rr(rand, 0.5, 0.85), rr(rand, 0.34, 0.5))
		end
	end
	return Mesh.finish(b, 60)
end

return Nature
