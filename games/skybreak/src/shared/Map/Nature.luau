--!strict
-- The natural world: terrain (as stand-ins the server turns into Roblox
-- Terrain), rocks and plants.
--
-- The look follows desert mesa country: sheer sandstone cliffs under a harder
-- dark caprock, horizontal strata, softer slopes at the base covered in talus
-- and angular boulders (dry climates break rock into sharp blocks, not round
-- ones), scrub and the odd hardy tree, and a coast on the south side.

local MapLayout = require(script.Parent.MapLayout)
local Kit = require(script.Parent.Kit)

type Ctx = Kit.Ctx

local Nature = {}

local C = Kit.C
local rr, pick, tint = Kit.rr, Kit.pick, Kit.tint
local part, wedge, deco, cylinder = Kit.part, Kit.wedge, Kit.deco, Kit.cylinder
local HALF = MapLayout.HALF_SIZE
local M = Enum.Material

-- Only terrain materials work here (Sand, Ground, Grass, Rock, Sandstone,
-- Slate, Basalt, Limestone, Mud, Water, Air, ...): Pebble and the other
-- part-only materials make Terrain:Fill* throw.
-- terrain fill order (later fills overwrite earlier ones)
local ORDER_GROUND = 0
local ORDER_LANDFORM = 10
local ORDER_HILL = 20
local ORDER_PATCH = 30
local ORDER_CARVE = 40
local ORDER_WATER = 45 -- water before the beach, or the water fill drowns it
local ORDER_SHORE = 50

Nature.SEA_EDGE = HALF - 60 -- the coast runs along +Z from here

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
local function onMesa(x: number, z: number, margin: number): boolean
	for _, m in MapLayout.MESAS do
		if math.abs(x - m.x) < m.sizeX / 2 + margin and math.abs(z - m.z) < m.sizeZ / 2 + margin then
			return true
		end
	end
	return false
end

local function nearPOI(x: number, z: number, margin: number): boolean
	local poi, dist = MapLayout.nearestPOI(x, z)
	return dist < poi.radius + margin
end

-- A random spot in open country, or nil after too many tries.
local function openSpot(ctx: Ctx, r: number, poiMargin: number, mesaMargin: number): (number?, number?)
	for _ = 1, 40 do
		local x = rr(ctx, -HALF + 40, HALF - 40)
		local z = rr(ctx, -HALF + 40, Nature.SEA_EDGE - 30)
		if not nearPOI(x, z, poiMargin) and not onMesa(x, z, mesaMargin) and Kit.isFree(ctx, x, z, r) then
			return x, z
		end
	end
	return nil, nil
end

-- Rotation that points a wedge's tall (+Z) end along `toward` (XZ).
local function facing(toward: Vector3): CFrame
	return CFrame.Angles(0, math.atan2(toward.X, toward.Z), 0)
end

--------------------------------------------------------------------------------
-- Ground, patches and water
--------------------------------------------------------------------------------
local function ground(ctx: Ctx, f: Folder)
	local size = HALF * 2 + 400
	Kit.terrain(ctx, f, "block", CFrame.new(0, -8, 0), Vector3.new(size, 16, size), M.Sand, ORDER_GROUND, C.sand)

	-- flat material patches (discs whose top sits at ground level)
	local function patch(x: number, z: number, r: number, material: Enum.Material, color: Color3)
		Kit.terrain(ctx, f, "cylinder", CFrame.new(x, -1.95, z), Vector3.new(4, r * 2, r * 2), material, ORDER_PATCH, color)
	end
	-- trampled dirt and gravel inside every POI
	for _, poi in MapLayout.POIS do
		if poi.elevation == 0 then
			for _ = 1, 7 do
				local a = rr(ctx, 0, math.pi * 2)
				local d = rr(ctx, 0, poi.radius * 0.7)
				patch(poi.x + math.cos(a) * d, poi.z + math.sin(a) * d, rr(ctx, 22, 48), pick(ctx, { M.Ground, M.Ground, M.Mud }), C.dirt)
			end
		end
	end
	-- dry grass meadows (terrain grass grows animated blades)
	for _ = 1, 46 do
		local x, z = openSpot(ctx, 10, 30, 40)
		if x and z then
			patch(x, z, rr(ctx, 24, 62), M.Grass, C.grass)
		end
	end
	-- bare dirt and scree
	for _ = 1, 34 do
		local x, z = openSpot(ctx, 8, 10, 30)
		if x and z then
			patch(x, z, rr(ctx, 14, 40), pick(ctx, { M.Ground, M.Rock, M.Rock }), C.dirt)
		end
	end

	-- the sea along +Z: carve a basin, slope a beach into it, fill with water
	local seaLength = size + 200
	local seaDepth = 14
	local seaWidth = 520
	local seaCenter = Nature.SEA_EDGE + seaWidth / 2
	Kit.terrain(ctx, f, "block", CFrame.new(0, -seaDepth / 2, seaCenter), Vector3.new(seaLength, seaDepth, seaWidth), M.Air, ORDER_CARVE, C.water)
	Kit.terrain(ctx, f, "block", CFrame.new(0, -seaDepth - 2, seaCenter), Vector3.new(seaLength, 4, seaWidth), M.Sand, ORDER_CARVE + 1, C.sand)
	local beachRun = 36
	Kit.terrain(ctx, f, "wedge", CFrame.new(0, -seaDepth / 2, Nature.SEA_EDGE + beachRun / 2) * facing(Vector3.new(0, 0, -1)), Vector3.new(seaLength, seaDepth, beachRun), M.Sand, ORDER_SHORE, C.sand)
	Kit.terrain(ctx, f, "block", CFrame.new(0, -seaDepth / 2 - 1, seaCenter), Vector3.new(seaLength, seaDepth - 2, seaWidth), M.Water, ORDER_WATER, C.water)
end

--------------------------------------------------------------------------------
-- Rocks
--------------------------------------------------------------------------------
type RockLook = { material: Enum.Material, color: Color3 }

local LOOKS: { RockLook } = {
	{ material = M.Sandstone, color = C.sandstone },
	{ material = M.Sandstone, color = C.sandstoneLight },
	{ material = M.Slate, color = C.rockDark },
	{ material = M.Rock, color = C.rock },
	{ material = M.Limestone, color = C.limestone },
	{ material = M.Basalt, color = C.basalt },
}

local function rockLook(ctx: Ctx): RockLook
	-- mostly sandstone, like the cliffs they fell from
	local r = ctx.rand()
	if r < 0.45 then
		return LOOKS[if ctx.rand() < 0.6 then 1 else 2]
	elseif r < 0.7 then
		return LOOKS[4]
	elseif r < 0.85 then
		return LOOKS[3]
	elseif r < 0.95 then
		return LOOKS[5]
	end
	return LOOKS[6]
end

-- One angular chunk, partly buried, tilted.
local function chunk(ctx: Ctx, parent: Instance, pos: Vector3, size: Vector3, look: RockLook, solid: boolean)
	local cf = CFrame.new(pos + Vector3.new(0, size.Y * rr(ctx, 0.12, 0.32), 0))
		* CFrame.Angles(rr(ctx, -0.35, 0.35), rr(ctx, 0, math.pi * 2), rr(ctx, -0.35, 0.35))
	local o: Kit.PartOpts = {
		name = "Rock",
		size = size,
		cframe = cf,
		color = tint(ctx, look.color, 0.1),
		material = look.material,
		collide = solid,
		query = solid,
	}
	if ctx.rand() < 0.35 then
		wedge(ctx, parent, o)
	else
		part(ctx, parent, o)
	end
end

-- A boulder and its broken-off pieces.
function Nature.boulder(ctx: Ctx, parent: Instance, pos: Vector3, scale: number, look: RockLook?)
	local l = look or rockLook(ctx)
	local n = math.floor(rr(ctx, 2, 5.99))
	for i = 1, n do
		local s = Vector3.new(rr(ctx, 3, 8), rr(ctx, 2.5, 6), rr(ctx, 3, 8)) * scale * (if i == 1 then 1.3 else rr(ctx, 0.45, 0.85))
		local offset = Vector3.zero
		if i > 1 then
			local a = rr(ctx, 0, math.pi * 2)
			offset = Vector3.new(math.cos(a), 0, math.sin(a)) * scale * rr(ctx, 3, 6)
		end
		chunk(ctx, parent, pos + offset, s, l, true)
	end
	Kit.reserve(ctx, pos.X, pos.Z, scale * 7)
end

-- Stacked strata slabs, each a little smaller than the one below.
function Nature.outcrop(ctx: Ctx, parent: Instance, pos: Vector3, scale: number)
	local n = math.floor(rr(ctx, 3, 5.99))
	local w = rr(ctx, 12, 22) * scale
	local d = rr(ctx, 9, 16) * scale
	local yaw = rr(ctx, 0, math.pi * 2)
	local y = -0.6
	for i = 1, n do
		local h = rr(ctx, 1.8, 3.6) * scale
		local shrink = 1 - (i - 1) * rr(ctx, 0.07, 0.17)
		local look = if i % 2 == 0 then LOOKS[5] else LOOKS[1]
		part(ctx, parent, {
			name = "Strata",
			size = Vector3.new(w * shrink, h, d * shrink * rr(ctx, 0.85, 1.1)),
			cframe = CFrame.new(pos + Vector3.new(0, y + h / 2, 0)) * CFrame.Angles(0, yaw + rr(ctx, -0.12, 0.12), 0) * CFrame.new(rr(ctx, -1, 1) * scale, 0, rr(ctx, -1, 1) * scale),
			color = tint(ctx, look.color, 0.08),
			material = look.material,
		})
		y += h
	end
	-- fallen blocks at the foot
	for _ = 1, 3 do
		local a = rr(ctx, 0, math.pi * 2)
		chunk(ctx, parent, pos + Vector3.new(math.cos(a), 0, math.sin(a)) * (w * 0.6 + rr(ctx, 1, 4)), Vector3.new(rr(ctx, 2, 4), rr(ctx, 1.5, 3), rr(ctx, 2, 4)) * scale, LOOKS[1], true)
	end
	Kit.reserve(ctx, pos.X, pos.Z, math.max(w, d) * 0.7 + 4)
end

-- A hoodoo: a thin eroded pillar under a wide hard cap.
function Nature.hoodoo(ctx: Ctx, parent: Instance, pos: Vector3)
	local y = 0
	local width = rr(ctx, 6, 9)
	local n = math.floor(rr(ctx, 3, 4.99))
	for i = 1, n do
		local h = rr(ctx, 4, 7)
		local wi = width * (1 - (i - 1) * 0.12) * rr(ctx, 0.85, 1.05)
		local look = if i % 2 == 0 then LOOKS[2] else LOOKS[1]
		part(ctx, parent, {
			name = "Hoodoo",
			size = Vector3.new(wi, h, wi * rr(ctx, 0.8, 1)),
			cframe = CFrame.new(pos + Vector3.new(rr(ctx, -0.6, 0.6), y + h / 2, rr(ctx, -0.6, 0.6))) * CFrame.Angles(0, rr(ctx, 0, math.pi), 0),
			color = tint(ctx, look.color, 0.06),
			material = look.material,
		})
		y += h
	end
	part(ctx, parent, {
		name = "Caprock",
		size = Vector3.new(width * 1.5, 2.4, width * 1.35),
		cframe = CFrame.new(pos + Vector3.new(0, y + 1.1, 0)) * CFrame.Angles(rr(ctx, -0.08, 0.08), rr(ctx, 0, math.pi), rr(ctx, -0.08, 0.08)),
		color = tint(ctx, C.rockDark, 0.06),
		material = M.Slate,
	})
	Kit.reserve(ctx, pos.X, pos.Z, width + 4)
end

-- Small loose stones: no collision, no shadows, purely for texture.
local function pebbles(ctx: Ctx, parent: Instance, pos: Vector3, spread: number, count: number)
	local look = rockLook(ctx)
	for _ = 1, count do
		local a = rr(ctx, 0, math.pi * 2)
		local d = rr(ctx, 0, spread)
		local s = rr(ctx, 0.6, 1.8)
		local p = part(ctx, parent, {
			name = "Pebble",
			size = Vector3.new(s, s * rr(ctx, 0.5, 0.8), s * rr(ctx, 0.7, 1.1)),
			cframe = CFrame.new(pos + Vector3.new(math.cos(a) * d, s * 0.15, math.sin(a) * d)) * CFrame.Angles(rr(ctx, -0.4, 0.4), rr(ctx, 0, 6.28), rr(ctx, -0.4, 0.4)),
			color = tint(ctx, look.color, 0.12),
			material = look.material,
			collide = false,
			query = false,
			shadow = false,
		})
		p.Name = "Pebble"
	end
end

--------------------------------------------------------------------------------
-- Plants
--------------------------------------------------------------------------------
-- Low desert scrub: soft, no collision, bullets pass through.
function Nature.scrub(ctx: Ctx, parent: Instance, pos: Vector3)
	local n = math.floor(rr(ctx, 3, 5.99))
	for i = 1, n do
		local s = rr(ctx, 2.2, 4.6) * (if i == 1 then 1.2 else 1)
		local offset = if i == 1 then Vector3.zero else Vector3.new(rr(ctx, -2.2, 2.2), 0, rr(ctx, -2.2, 2.2))
		deco(ctx, parent, Vector3.new(s, s * rr(ctx, 0.6, 0.85), s), CFrame.new(pos + offset + Vector3.new(0, s * 0.25, 0)), tint(ctx, if ctx.rand() < 0.5 then C.scrub else C.scrubDark, 0.1), M.LeafyGrass, "Scrub", Enum.PartType.Ball)
	end
end

-- A dead tree: bleached trunk and a few bare branches.
function Nature.deadTree(ctx: Ctx, parent: Instance, pos: Vector3)
	local h = rr(ctx, 8, 14)
	local lean = CFrame.Angles(rr(ctx, -0.1, 0.1), rr(ctx, 0, 6.28), rr(ctx, -0.1, 0.1))
	local base = CFrame.new(pos) * lean
	local color = tint(ctx, Color3.fromRGB(150, 138, 122), 0.08)
	cylinder(ctx, parent, h, rr(ctx, 0.9, 1.4), base * CFrame.new(0, h / 2, 0), color, M.Wood, true, "Trunk")
	for _ = 1, math.floor(rr(ctx, 3, 4.99)) do
		local from = (base * CFrame.new(0, h * rr(ctx, 0.55, 0.95), 0)).Position
		local a = rr(ctx, 0, math.pi * 2)
		local len = rr(ctx, 3.5, 7)
		local to = from + Vector3.new(math.cos(a) * len * 0.8, len * rr(ctx, 0.4, 0.8), math.sin(a) * len * 0.8)
		Kit.rod(ctx, parent, from, to, rr(ctx, 0.3, 0.55), color, M.Wood, false, "Branch")
	end
	Kit.reserve(ctx, pos.X, pos.Z, 4)
end

-- Spiky desert tree: forked trunk, tufts at the tips.
function Nature.spikyTree(ctx: Ctx, parent: Instance, pos: Vector3)
	local h = rr(ctx, 7, 12)
	local trunkColor = tint(ctx, Color3.fromRGB(112, 96, 78), 0.08)
	local tuft = tint(ctx, Color3.fromRGB(84, 102, 66), 0.1)
	cylinder(ctx, parent, h, rr(ctx, 1.2, 1.7), CFrame.new(pos + Vector3.new(0, h / 2, 0)), trunkColor, M.Wood, true, "Trunk")
	for _ = 1, math.floor(rr(ctx, 2, 4.99)) do
		local from = pos + Vector3.new(0, h * rr(ctx, 0.6, 0.95), 0)
		local a = rr(ctx, 0, math.pi * 2)
		local len = rr(ctx, 3, 6)
		local to = from + Vector3.new(math.cos(a) * len * 0.7, len * rr(ctx, 0.5, 0.9), math.sin(a) * len * 0.7)
		Kit.rod(ctx, parent, from, to, rr(ctx, 0.6, 0.9), trunkColor, M.Wood, false, "Arm")
		for k = 0, 1 do
			deco(ctx, parent, Vector3.new(2.6, 2.6, 2.6) * rr(ctx, 0.8, 1.2), CFrame.new(to + Vector3.new(0, k * 0.9, 0)), tuft, M.LeafyGrass, "Tuft", Enum.PartType.Ball)
		end
	end
	Kit.reserve(ctx, pos.X, pos.Z, 5)
end

-- A green shade tree, for the coast and the farm.
function Nature.shadeTree(ctx: Ctx, parent: Instance, pos: Vector3)
	local h = rr(ctx, 10, 16)
	cylinder(ctx, parent, h, rr(ctx, 1.4, 2), CFrame.new(pos + Vector3.new(0, h / 2, 0)), tint(ctx, C.wood, 0.08), M.Wood, true, "Trunk")
	for _ = 1, math.floor(rr(ctx, 3, 4.99)) do
		local r = rr(ctx, 6, 10)
		deco(ctx, parent, Vector3.new(r, r * 0.8, r), CFrame.new(pos + Vector3.new(rr(ctx, -3, 3), h + rr(ctx, -1, 3), rr(ctx, -3, 3))), tint(ctx, if ctx.rand() < 0.5 then C.leaf else C.leaf2, 0.08), M.LeafyGrass, "Canopy", Enum.PartType.Ball)
	end
	Kit.reserve(ctx, pos.X, pos.Z, 6)
end

--------------------------------------------------------------------------------
-- Landforms
--------------------------------------------------------------------------------
type Side = { name: string, edge: Vector3, out: Vector3, along: Vector3, len: number }
type BorderSide = { out: Vector3, along: Vector3 }

-- A wedge-shaped slope against a face: tall end at `wallPoint`, running out
-- along `outward` for `run` studs.
local function apron(ctx: Ctx, f: Folder, wallPoint: Vector3, outward: Vector3, along: number, rise: number, run: number, material: Enum.Material)
	local center = wallPoint + outward * (run / 2) + Vector3.new(0, rise / 2, 0)
	Kit.terrain(ctx, f, "wedge", CFrame.new(center) * facing(-outward), Vector3.new(along, rise, run), material, ORDER_LANDFORM + 4, C.dirt)
end

local function mesa(ctx: Ctx, f: Folder, props: Folder, m: MapLayout.Mesa)
	local h = m.height
	-- sandstone core
	Kit.terrain(ctx, f, "block", CFrame.new(m.x, (h - 10) / 2, m.z), Vector3.new(m.sizeX, h + 10, m.sizeZ), M.Sandstone, ORDER_LANDFORM, C.sandstone)
	-- harder strata stick out of the cliff a little
	for i, frac in { 0.3, 0.62 } do
		local thick = rr(ctx, 2, 3.5)
		Kit.terrain(ctx, f, "block", CFrame.new(m.x, h * frac, m.z), Vector3.new(m.sizeX + 2.5, thick, m.sizeZ + 2.5), if i == 1 then M.Limestone else M.Rock, ORDER_LANDFORM + 1, C.limestone)
	end
	-- dark caprock, slightly overhanging, then a dirt top to walk on
	Kit.terrain(ctx, f, "block", CFrame.new(m.x, h - 2, m.z), Vector3.new(m.sizeX + 3, 4, m.sizeZ + 3), M.Slate, ORDER_LANDFORM + 2, C.rockDark)
	Kit.terrain(ctx, f, "block", CFrame.new(m.x, h - 1, m.z), Vector3.new(m.sizeX - 8, 2, m.sizeZ - 8), M.Ground, ORDER_LANDFORM + 3, C.dirt)

	-- an array, not a dictionary: the order must be the same everywhere, or the
	-- random numbers drift and Lune and Roblox would build different maps
	local sides: { Side } = {
		{ name = "N", edge = Vector3.new(m.x, 0, m.z - m.sizeZ / 2), out = Vector3.new(0, 0, -1), along = Vector3.new(1, 0, 0), len = m.sizeX },
		{ name = "S", edge = Vector3.new(m.x, 0, m.z + m.sizeZ / 2), out = Vector3.new(0, 0, 1), along = Vector3.new(1, 0, 0), len = m.sizeX },
		{ name = "E", edge = Vector3.new(m.x + m.sizeX / 2, 0, m.z), out = Vector3.new(1, 0, 0), along = Vector3.new(0, 0, 1), len = m.sizeZ },
		{ name = "W", edge = Vector3.new(m.x - m.sizeX / 2, 0, m.z), out = Vector3.new(-1, 0, 0), along = Vector3.new(0, 0, 1), len = m.sizeZ },
	}
	local run = h * 2.2
	for _, side in sides do
		local hasRamp = table.find(m.ramps, side.name) ~= nil
		-- ramp: a terrain wedge climbing to the top
		if hasRamp then
			local center = side.edge + side.out * (run / 2) + Vector3.new(0, (h + 0.5) / 2, 0)
			Kit.terrain(ctx, f, "wedge", CFrame.new(center) * facing(-side.out), Vector3.new(22, h + 0.5, run), M.Ground, ORDER_LANDFORM + 5, C.dirt)
		end
		-- talus aprons along the rest of the face
		local segs = math.floor(side.len / 34)
		for i = 0, segs - 1 do
			local t = (i + 0.5) / segs - 0.5
			local offset = t * side.len
			if hasRamp and math.abs(offset) < 26 then
				continue
			end
			local point = side.edge + side.along * offset + side.out * 0.5
			local rise = rr(ctx, h * 0.25, h * 0.45)
			apron(ctx, f, point, side.out, side.len / segs + 2, rise, rise * rr(ctx, 1.6, 2.4), pick(ctx, { M.Ground, M.Rock, M.Ground }))
			-- blocks that fell off the cliff
			for _ = 1, 2 do
				local d = rr(ctx, 4, rise * 2.4 + 8)
				local pos = point + side.along * rr(ctx, -12, 12) + side.out * d
				local y = math.max(0, rise * (1 - d / (rise * 2.2)))
				chunk(ctx, props, pos + Vector3.new(0, y, 0), Vector3.new(rr(ctx, 2.5, 6), rr(ctx, 2, 4.5), rr(ctx, 2.5, 6)), LOOKS[if ctx.rand() < 0.7 then 1 else 3], true)
			end
		end
	end
end

-- Cliffs ringing the map (outside the play space) with talus slopes inside.
local function borderCliffs(ctx: Ctx, f: Folder, props: Folder)
	local sides: { BorderSide } = {
		{ out = Vector3.new(0, 0, -1), along = Vector3.new(1, 0, 0) },
		{ out = Vector3.new(1, 0, 0), along = Vector3.new(0, 0, 1) },
		{ out = Vector3.new(-1, 0, 0), along = Vector3.new(0, 0, 1) },
	}
	for _, side in sides do
		local pos = -HALF - 100
		while pos < HALF + 100 do
			local len = rr(ctx, 70, 100)
			local mid = pos + len / 2
			pos += len - 4
			-- the coast side has no cliffs
			if side.along.Z ~= 0 and mid > Nature.SEA_EDGE - 20 then
				continue
			end
			local height = rr(ctx, 85, 150)
			local setback = rr(ctx, 0, 28)
			local depth = 90
			local face = side.out * (HALF + setback)
			local center = face + side.out * (depth / 2) + side.along * mid
			local yaw = CFrame.Angles(0, rr(ctx, -0.05, 0.05), 0)
			local alongSize = if side.along.X ~= 0 then Vector3.new(len + 10, height, depth) else Vector3.new(depth, height, len + 10)
			Kit.terrain(ctx, f, "block", CFrame.new(center + Vector3.new(0, height / 2 - 6, 0)) * yaw, alongSize, M.Sandstone, ORDER_LANDFORM, C.cliff)
			-- strata bands on the inner face
			for _ = 1, math.floor(rr(ctx, 2, 3.99)) do
				local y = rr(ctx, 15, height - 15)
				local band = if side.along.X ~= 0 then Vector3.new(len + 12, rr(ctx, 2.5, 5), 8) else Vector3.new(8, rr(ctx, 2.5, 5), len + 12)
				-- mostly inside the cliff, sticking out about a stud and a half
				Kit.terrain(ctx, f, "block", CFrame.new(face + side.along * mid + side.out * 2.5 + Vector3.new(0, y, 0)) * yaw, band, pick(ctx, { M.Limestone, M.Rock, M.Sandstone }), ORDER_LANDFORM + 1, C.limestone)
			end
			-- caprock
			local cap = if side.along.X ~= 0 then Vector3.new(len + 14, 6, depth + 6) else Vector3.new(depth + 6, 6, len + 14)
			Kit.terrain(ctx, f, "block", CFrame.new(center + Vector3.new(0, height - 6, 0)) * yaw, cap, pick(ctx, { M.Slate, M.Basalt }), ORDER_LANDFORM + 2, C.rockDark)
			-- talus slope into the play space
			local rise = rr(ctx, 12, 26)
			local run = rise * rr(ctx, 1.4, 2.2)
			apron(ctx, f, face + side.along * mid, -side.out, len + 6, rise, run, pick(ctx, { M.Ground, M.Rock }))
			for _ = 1, 2 do
				local d = rr(ctx, 6, run + 10)
				local p = face + side.along * (mid + rr(ctx, -len / 3, len / 3)) - side.out * d
				local y = math.max(0, rise * (1 - d / run))
				chunk(ctx, props, p + Vector3.new(0, y, 0), Vector3.new(rr(ctx, 3, 7), rr(ctx, 2.5, 5), rr(ctx, 3, 7)), LOOKS[if ctx.rand() < 0.6 then 1 else 4], true)
			end
		end
	end
end

local function hills(ctx: Ctx, f: Folder)
	local placed = 0
	for _ = 1, 600 do
		if placed >= 24 then
			break
		end
		local d = rr(ctx, 90, 170)
		local x, z = openSpot(ctx, d * 0.45, 90, 90)
		if x and z then
			local height = rr(ctx, 10, 26)
			Kit.terrain(ctx, f, "ball", CFrame.new(x, height - d / 2, z), Vector3.new(d, d, d), if ctx.rand() < 0.65 then M.Grass else M.Ground, ORDER_HILL, C.grass)
			Kit.reserve(ctx, x, z, d * 0.4)
			placed += 1
		end
	end
end

--------------------------------------------------------------------------------
-- Public
--------------------------------------------------------------------------------
-- Terrain and landforms. Call before structures so they can sit on top.
function Nature.buildLand(ctx: Ctx, map: Instance)
	local land = Kit.folder(map, "Land")
	local props = Kit.folder(map, "Rocks")
	ground(ctx, land)
	borderCliffs(ctx, land, props)
	for _, m in MapLayout.MESAS do
		mesa(ctx, land, props, m)
	end
	hills(ctx, land)
end

-- Rocks and plants in the open country. Call after roads and structures,
-- which reserve their space first.
function Nature.decorate(ctx: Ctx, map: Instance)
	local rocks = map:FindFirstChild("Rocks") or Kit.folder(map, "Rocks")
	local plants = Kit.folder(map, "Plants")
	local function scatter(count: number, radius: number, poiMargin: number, place: (Vector3) -> ())
		for _ = 1, count do
			local x, z = openSpot(ctx, radius, poiMargin, 30)
			if x and z then
				place(Vector3.new(x, 0, z))
			end
		end
	end
	scatter(22, 14, 40, function(p)
		Nature.outcrop(ctx, rocks, p, rr(ctx, 0.9, 1.6))
	end)
	scatter(10, 9, 50, function(p)
		Nature.hoodoo(ctx, rocks, p)
	end)
	scatter(115, 8, 25, function(p)
		Nature.boulder(ctx, rocks, p, rr(ctx, 0.6, 1.8))
	end)
	scatter(34, 6, 5, function(p)
		pebbles(ctx, rocks, p, rr(ctx, 4, 9), math.floor(rr(ctx, 4, 6.99)))
	end)
	scatter(165, 3, 15, function(p)
		Nature.scrub(ctx, plants, p)
	end)
	scatter(48, 5, 30, function(p)
		Nature.spikyTree(ctx, plants, p)
	end)
	scatter(34, 4, 30, function(p)
		Nature.deadTree(ctx, plants, p)
	end)
	-- greener along the coast
	for _ = 1, 60 do
		local x = rr(ctx, -HALF + 60, HALF - 60)
		local z = rr(ctx, Nature.SEA_EDGE - 170, Nature.SEA_EDGE - 30)
		if not nearPOI(x, z, 20) and Kit.isFree(ctx, x, z, 6) then
			if ctx.rand() < 0.5 then
				Nature.shadeTree(ctx, plants, Vector3.new(x, 0, z))
			else
				Nature.scrub(ctx, plants, Vector3.new(x, 0, z))
			end
		end
	end
end

return Nature
