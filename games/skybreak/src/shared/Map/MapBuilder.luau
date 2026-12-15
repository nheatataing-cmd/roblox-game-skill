--!strict
-- Builds the arena and the lobby out of plain parts.
--
-- This module only uses the basic Instance API (Instance.new, properties,
-- attributes, tags, CFrame math). That lets the exact same code run:
--   * inside Roblox at server start (if the place has no pre-built map), and
--   * at build time under Lune (tools/bake-map.luau), which bakes the map into
--     the .rbxl so it is visible and editable in Studio.
-- Do not add game:GetService / PivotTo / task.* calls here.

local Config = require(script.Parent.Parent.Config)
local MapLayout = require(script.Parent.MapLayout)

local MapBuilder = {}

local HALF = MapLayout.HALF_SIZE

--------------------------------------------------------------------------------
-- Palette
--------------------------------------------------------------------------------
local C = {
	grass = Color3.fromRGB(104, 124, 66),
	grass2 = Color3.fromRGB(122, 132, 74),
	dry = Color3.fromRGB(150, 140, 92),
	sand = Color3.fromRGB(196, 170, 120),
	dirt = Color3.fromRGB(122, 96, 70),
	rock = Color3.fromRGB(116, 108, 100),
	rockDark = Color3.fromRGB(86, 82, 80),
	cliff = Color3.fromRGB(140, 116, 92),
	concrete = Color3.fromRGB(176, 172, 164),
	concreteDark = Color3.fromRGB(120, 118, 114),
	metal = Color3.fromRGB(92, 96, 104),
	metalDark = Color3.fromRGB(58, 60, 66),
	wood = Color3.fromRGB(112, 82, 56),
	leaf = Color3.fromRGB(74, 110, 52),
	leaf2 = Color3.fromRGB(96, 126, 60),
	white = Color3.fromRGB(226, 228, 230),
	orange = Color3.fromRGB(255, 140, 40),
	cyan = Color3.fromRGB(40, 200, 255),
	red = Color3.fromRGB(200, 60, 50),
	yellow = Color3.fromRGB(240, 190, 50),
	water = Color3.fromRGB(46, 110, 150),
}

local WALL_COLORS = {
	Color3.fromRGB(186, 168, 136),
	Color3.fromRGB(160, 120, 96),
	Color3.fromRGB(140, 150, 156),
	Color3.fromRGB(196, 186, 160),
	Color3.fromRGB(128, 104, 86),
	Color3.fromRGB(170, 150, 120),
}

local CONTAINER_COLORS = {
	Color3.fromRGB(176, 64, 48),
	Color3.fromRGB(44, 96, 150),
	Color3.fromRGB(60, 124, 70),
	Color3.fromRGB(196, 140, 40),
	Color3.fromRGB(110, 110, 116),
}

--------------------------------------------------------------------------------
-- Build context
--------------------------------------------------------------------------------
type Ctx = {
	rand: () -> number,
	lootHolder: BasePart,
	lootCount: number,
	binCount: number,
	partCount: number,
	interactables: Folder,
}

local function rr(ctx: Ctx, a: number, b: number): number
	return a + (b - a) * ctx.rand()
end

local function pick<T>(ctx: Ctx, list: { T }): T
	return list[math.floor(ctx.rand() * #list) + 1]
end

local function folder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

type PartOpts = {
	name: string?,
	size: Vector3,
	cframe: CFrame,
	color: Color3?,
	material: Enum.Material?,
	shape: Enum.PartType?,
	transparency: number?,
	collide: boolean?,
	query: boolean?,
	shadow: boolean?,
}

local function part(ctx: Ctx?, parent: Instance, o: PartOpts): Part
	local p = Instance.new("Part")
	p.Name = o.name or "Part"
	p.Anchored = true
	if o.shape then
		p.Shape = o.shape
	end
	p.Size = o.size
	p.CFrame = o.cframe
	p.Color = o.color or C.concrete
	p.Material = o.material or Enum.Material.Concrete
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if o.transparency then
		p.Transparency = o.transparency
	end
	if o.collide == false then
		p.CanCollide = false
	end
	if o.query == false then
		p.CanQuery = false
		p.CanTouch = false
	end
	if o.shadow == false then
		p.CastShadow = false
	end
	p.Parent = parent
	if ctx then
		ctx.partCount += 1
	end
	return p
end

local function block(ctx: Ctx, parent: Instance, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, name: string?): Part
	return part(ctx, parent, { size = size, cframe = cf, color = color, material = material, name = name })
end

-- A tilted slab that rises `rise` studs over `run` studs of horizontal
-- distance, starting at `low` and heading along the XZ direction `dir`.
local function ramp(ctx: Ctx, parent: Instance, low: Vector3, dir: Vector3, run: number, rise: number, width: number, color: Color3, material: Enum.Material): Part
	local flat = Vector3.new(dir.X, 0, dir.Z).Unit
	local length = math.sqrt(run * run + rise * rise)
	local angle = math.atan2(rise, run)
	local yaw = math.atan2(flat.X, flat.Z)
	local thickness = 1.6
	local mid = low + flat * (run / 2) + Vector3.new(0, rise / 2, 0)
	-- Shift down so the top surface meets the ground and the landing.
	local cf = CFrame.new(mid) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(-angle, 0, 0) * CFrame.new(0, -thickness / 2, 0)
	return part(ctx, parent, {
		name = "Ramp",
		size = Vector3.new(width, thickness, length + 0.6),
		cframe = cf,
		color = color,
		material = material,
	})
end

local function addLoot(ctx: Ctx, position: Vector3, tier: number)
	local att = Instance.new("Attachment")
	ctx.lootCount += 1
	att.Name = "Loot" .. ctx.lootCount
	att.CFrame = CFrame.new(position)
	att:SetAttribute("Tier", tier)
	att.Parent = ctx.lootHolder
end

local function supplyBin(ctx: Ctx, position: Vector3, yaw: number, tier: number)
	local model = Instance.new("Model")
	model.Name = "SupplyBin"
	local base = CFrame.new(position + Vector3.new(0, 0.9, 0)) * CFrame.Angles(0, yaw, 0)
	local body = block(ctx, model, Vector3.new(3.8, 1.8, 2.3), base, C.metalDark, Enum.Material.DiamondPlate, "Body")
	block(ctx, model, Vector3.new(3.9, 0.35, 2.4), base * CFrame.new(0, 1.05, 0), C.metal, Enum.Material.Metal, "Lid")
	part(ctx, model, {
		name = "Stripe",
		size = Vector3.new(3.85, 0.25, 2.35),
		cframe = base * CFrame.new(0, 0.3, 0),
		color = C.cyan,
		material = Enum.Material.Neon,
		collide = false,
	})
	model.PrimaryPart = body
	model:SetAttribute("Tier", tier)
	model:AddTag("SupplyBin")
	model.Parent = ctx.interactables
	ctx.binCount += 1
end

--------------------------------------------------------------------------------
-- Walls and buildings
--------------------------------------------------------------------------------
type Opening = { width: number, height: number, bottom: number }

-- A wall in the building's local space. `center` is the wall's center,
-- `alongX` says whether its length runs along local X (else local Z).
local function wall(ctx: Ctx, parent: Instance, origin: CFrame, center: Vector3, length: number, height: number, alongX: boolean, opening: Opening?, color: Color3, material: Enum.Material)
	local t = 1
	local function seg(offsetAlong: number, offsetY: number, len: number, h: number)
		if len <= 0.05 or h <= 0.05 then
			return
		end
		local localPos = center + (if alongX then Vector3.new(offsetAlong, offsetY, 0) else Vector3.new(0, offsetY, offsetAlong))
		local size = if alongX then Vector3.new(len, h, t) else Vector3.new(t, h, len)
		block(ctx, parent, size, origin * CFrame.new(localPos), color, material, "Wall")
	end
	if not opening then
		seg(0, 0, length, height)
		return
	end
	local side = (length - opening.width) / 2
	seg(-(opening.width / 2 + side / 2), 0, side, height)
	seg(opening.width / 2 + side / 2, 0, side, height)
	-- below the opening (window sill)
	if opening.bottom > 0 then
		seg(0, -height / 2 + opening.bottom / 2, opening.width, opening.bottom)
	end
	-- above the opening
	local topH = height - opening.bottom - opening.height
	seg(0, height / 2 - topH / 2, opening.width, topH)
end

type BuildingOpts = {
	floors: number?,
	storyH: number?,
	doors: { string }?, -- "N" (-Z) | "S" (+Z) | "E" (+X) | "W" (-X)
	doorWidth: number?,
	windows: boolean?,
	color: Color3?,
	material: Enum.Material?,
	roofColor: Color3?,
	tier: number,
	loot: number?, -- loot points per floor
	bin: boolean?,
	trim: Color3?,
}

local DOOR: Opening = { width = 6, height = 8, bottom = 0 }
local WINDOW: Opening = { width = 5, height = 3.5, bottom = 3.5 }

-- Builds a box building with split-level upper floors (the upper slab covers
-- the back of the room; a ramp climbs to it from the front).
local function building(ctx: Ctx, parent: Instance, name: string, origin: CFrame, w: number, d: number, o: BuildingOpts)
	local model = Instance.new("Model")
	model.Name = name
	local floors = o.floors or 1
	local H = o.storyH or 11
	local color = o.color or pick(ctx, WALL_COLORS)
	local material = o.material or Enum.Material.Concrete
	local doors: { [string]: boolean } = {}
	for _, side in o.doors or { "S" } do
		doors[side] = true
	end
	local doorOpening: Opening = { width = o.doorWidth or DOOR.width, height = math.min(H - 2, 8.5), bottom = 0 }

	-- ground slab
	block(ctx, model, Vector3.new(w, 1, d), origin * CFrame.new(0, 0, 0), C.concreteDark, Enum.Material.Concrete, "Floor")

	for f = 0, floors - 1 do
		local y = f * H + H / 2 + 0.5
		local isGround = f == 0
		local function opening(side: string): Opening?
			if isGround then
				return if doors[side] then doorOpening else (if o.windows then WINDOW else nil)
			end
			return if o.windows ~= false then WINDOW else nil
		end
		wall(ctx, model, origin, Vector3.new(0, y, -d / 2), w, H, true, opening("N"), color, material)
		wall(ctx, model, origin, Vector3.new(0, y, d / 2), w, H, true, opening("S"), color, material)
		wall(ctx, model, origin, Vector3.new(w / 2, y, 0), d - 2, H, false, opening("E"), color, material)
		wall(ctx, model, origin, Vector3.new(-w / 2, y, 0), d - 2, H, false, opening("W"), color, material)
	end

	-- upper floors: split level + ramp
	local backDepth = d * 0.55
	for f = 1, floors - 1 do
		local slabY = f * H + 0.5
		local slabZ = d / 2 - backDepth / 2
		block(ctx, model, Vector3.new(w - 2, 1, backDepth), origin * CFrame.new(0, slabY, slabZ), C.concreteDark, Enum.Material.Concrete, "Upper")
		local edgeZ = d / 2 - backDepth
		local run = math.max(6, math.min(edgeZ + d / 2 - 1.5, H * 1.8))
		local startZ = edgeZ - run
		local rampX = if f % 2 == 1 then -w / 2 + 3.6 else w / 2 - 3.6
		local low = (origin * CFrame.new(rampX, (f - 1) * H + 0.5, startZ)).Position
		local dir = origin:VectorToWorldSpace(Vector3.new(0, 0, 1))
		ramp(ctx, model, low, dir, run, H, 5, C.concrete, Enum.Material.Concrete)
		-- loot on the upper level
		for i = 1, (o.loot or 2) do
			local lx = (i / ((o.loot or 2) + 1) - 0.5) * (w - 6)
			addLoot(ctx, (origin * CFrame.new(lx, slabY + 1.5, slabZ + rr(ctx, -2, 2))).Position, o.tier)
		end
	end

	-- roof
	local roofY = floors * H + 0.5
	block(ctx, model, Vector3.new(w + 1.5, 1, d + 1.5), origin * CFrame.new(0, roofY, 0), o.roofColor or C.concreteDark, Enum.Material.Concrete, "Roof")
	if o.trim then
		part(ctx, model, {
			name = "Trim",
			size = Vector3.new(w + 1.7, 0.4, d + 1.7),
			cframe = origin * CFrame.new(0, roofY - 0.6, 0),
			color = o.trim,
			material = Enum.Material.Neon,
			collide = false,
		})
	end

	-- ground floor loot
	local groundLoot = o.loot or 2
	for i = 1, groundLoot do
		local lx = (i / (groundLoot + 1) - 0.5) * (w - 6)
		local lz = if floors > 1 then -d / 4 else rr(ctx, -d / 4, d / 4)
		addLoot(ctx, (origin * CFrame.new(lx, 2, lz)).Position, o.tier)
	end
	if o.bin then
		supplyBin(ctx, (origin * CFrame.new(w / 2 - 3.5, 0.5, d / 2 - 2.5)).Position, 0, o.tier)
	end
	model.Parent = parent
	return model
end

-- Shipping container, open at one end. Returns the model.
local function container(ctx: Ctx, parent: Instance, cf: CFrame, color: Color3, tier: number, withLoot: boolean)
	local model = Instance.new("Model")
	model.Name = "Container"
	local W, Hh, L = 8, 8.5, 20
	block(ctx, model, Vector3.new(W, 0.6, L), cf * CFrame.new(0, 0.3, 0), color, Enum.Material.CorrodedMetal, "Floor")
	block(ctx, model, Vector3.new(W, 0.6, L), cf * CFrame.new(0, Hh - 0.3, 0), color, Enum.Material.CorrodedMetal, "Roof")
	block(ctx, model, Vector3.new(0.6, Hh, L), cf * CFrame.new(-W / 2 + 0.3, Hh / 2, 0), color, Enum.Material.CorrodedMetal, "Side")
	block(ctx, model, Vector3.new(0.6, Hh, L), cf * CFrame.new(W / 2 - 0.3, Hh / 2, 0), color, Enum.Material.CorrodedMetal, "Side")
	block(ctx, model, Vector3.new(W, Hh, 0.6), cf * CFrame.new(0, Hh / 2, L / 2 - 0.3), color, Enum.Material.CorrodedMetal, "Back")
	if withLoot then
		addLoot(ctx, (cf * CFrame.new(0, 2, 2)).Position, tier)
	end
	model.Parent = parent
	return model
end

local function tree(ctx: Ctx, parent: Instance, x: number, z: number, y: number)
	local h = rr(ctx, 12, 20)
	part(ctx, parent, {
		name = "Trunk",
		shape = Enum.PartType.Cylinder,
		size = Vector3.new(h, 1.8, 1.8),
		cframe = CFrame.new(x, y + h / 2, z) * CFrame.Angles(0, 0, math.rad(90)),
		color = C.wood,
		material = Enum.Material.Wood,
	})
	local r = rr(ctx, 10, 16)
	part(ctx, parent, {
		name = "Canopy",
		shape = Enum.PartType.Ball,
		size = Vector3.new(r, r, r),
		cframe = CFrame.new(x, y + h + r * 0.25, z),
		color = if ctx.rand() < 0.5 then C.leaf else C.leaf2,
		material = Enum.Material.LeafyGrass,
	})
end

local function rock(ctx: Ctx, parent: Instance, x: number, z: number, y: number, scale: number)
	local s = Vector3.new(rr(ctx, 4, 10), rr(ctx, 3, 8), rr(ctx, 4, 10)) * scale
	part(ctx, parent, {
		name = "Rock",
		size = s,
		cframe = CFrame.new(x, y + s.Y * 0.3, z) * CFrame.Angles(rr(ctx, -0.4, 0.4), rr(ctx, 0, math.pi * 2), rr(ctx, -0.4, 0.4)),
		color = if ctx.rand() < 0.5 then C.rock else C.rockDark,
		material = if ctx.rand() < 0.5 then Enum.Material.Rock else Enum.Material.Slate,
	})
end

local function sandbags(ctx: Ctx, parent: Instance, cf: CFrame, length: number)
	block(ctx, parent, Vector3.new(length, 3.2, 2.2), cf * CFrame.new(0, 1.6, 0), C.dry, Enum.Material.Fabric, "Sandbags")
end

-- A thin rope between two points (also used for zipline cables).
local function rope(ctx: Ctx, parent: Instance, a: Vector3, b: Vector3, thickness: number, color: Color3): Part
	local mid = (a + b) / 2
	local length = (b - a).Magnitude
	return part(ctx, parent, {
		name = "Cable",
		size = Vector3.new(thickness, thickness, length),
		cframe = CFrame.lookAt(mid, b),
		color = color,
		material = Enum.Material.Metal,
		collide = false,
	})
end

local function zipline(ctx: Ctx, a: Vector3, b: Vector3)
	local model = Instance.new("Model")
	model.Name = "Zipline"
	local cable = rope(ctx, model, a, b, 0.35, C.metalDark)
	-- anchor blocks at both ends
	for _, p in { a, b } do
		part(ctx, model, {
			name = "Anchor",
			size = Vector3.new(1.4, 1.4, 1.4),
			cframe = CFrame.new(p),
			color = C.yellow,
			material = Enum.Material.Metal,
			collide = false,
		})
	end
	model.PrimaryPart = cable
	model:SetAttribute("A", a)
	model:SetAttribute("B", b)
	model:AddTag("Zipline")
	model.Parent = ctx.interactables
end

--------------------------------------------------------------------------------
-- Terrain
--------------------------------------------------------------------------------
local function buildTerrain(ctx: Ctx, parent: Instance)
	local terrain = folder(parent, "Ground")
	-- 3x3 ground tiles with varied materials
	local tileMats = {
		{ C.grass, Enum.Material.Grass },
		{ C.grass2, Enum.Material.Grass },
		{ C.dry, Enum.Material.Ground },
		{ C.sand, Enum.Material.Sand },
	}
	local tile = HALF * 2 / 3
	for ix = -1, 1 do
		for iz = -1, 1 do
			local look = tileMats[((ix + 1) * 3 + (iz + 1)) % #tileMats + 1]
			if ix == 0 and iz == 0 then
				look = tileMats[3]
			end
			block(ctx, terrain, Vector3.new(tile, 20, tile), CFrame.new(ix * tile, -10, iz * tile), look[1], look[2], "Tile")
		end
	end
	-- Border cliffs, just outside the play space
	local cliffH = 140
	local thick = 80
	local len = HALF * 2 + thick * 2
	block(ctx, terrain, Vector3.new(len, cliffH, thick), CFrame.new(0, cliffH / 2 - 10, -HALF - thick / 2), C.cliff, Enum.Material.Sandstone, "Cliff")
	block(ctx, terrain, Vector3.new(len, cliffH, thick), CFrame.new(0, cliffH / 2 - 10, HALF + thick / 2), C.cliff, Enum.Material.Sandstone, "Cliff")
	block(ctx, terrain, Vector3.new(thick, cliffH, len), CFrame.new(-HALF - thick / 2, cliffH / 2 - 10, 0), C.cliff, Enum.Material.Sandstone, "Cliff")
	block(ctx, terrain, Vector3.new(thick, cliffH, len), CFrame.new(HALF + thick / 2, cliffH / 2 - 10, 0), C.cliff, Enum.Material.Sandstone, "Cliff")

	-- Mesas with ramps
	for _, mesa in MapLayout.MESAS do
		block(ctx, terrain, Vector3.new(mesa.sizeX, mesa.height + 10, mesa.sizeZ), CFrame.new(mesa.x, (mesa.height - 10) / 2, mesa.z), C.cliff, Enum.Material.Sandstone, "Mesa")
		block(ctx, terrain, Vector3.new(mesa.sizeX - 2, 1, mesa.sizeZ - 2), CFrame.new(mesa.x, mesa.height, mesa.z), C.dry, Enum.Material.Ground, "MesaTop")
		local run = mesa.height * 2.2
		for _, side in mesa.ramps do
			local low: Vector3
			local dir: Vector3
			if side == "N" then
				low = Vector3.new(mesa.x, 0, mesa.z - mesa.sizeZ / 2 - run)
				dir = Vector3.new(0, 0, 1)
			elseif side == "S" then
				low = Vector3.new(mesa.x, 0, mesa.z + mesa.sizeZ / 2 + run)
				dir = Vector3.new(0, 0, -1)
			elseif side == "E" then
				low = Vector3.new(mesa.x + mesa.sizeX / 2 + run, 0, mesa.z)
				dir = Vector3.new(-1, 0, 0)
			else
				low = Vector3.new(mesa.x - mesa.sizeX / 2 - run, 0, mesa.z)
				dir = Vector3.new(1, 0, 0)
			end
			ramp(ctx, terrain, low, dir, run, mesa.height + 0.5, 22, C.dirt, Enum.Material.Ground)
		end
	end

	-- Rolling hills: big spheres sunk into the ground, kept away from POIs.
	local hills = folder(parent, "Hills")
	local placed = 0
	local attempts = 0
	while placed < 26 and attempts < 400 do
		attempts += 1
		local x = rr(ctx, -HALF + 80, HALF - 80)
		local z = rr(ctx, -HALF + 80, HALF - 80)
		local poi, dist = MapLayout.nearestPOI(x, z)
		local blocked = dist < poi.radius + 90
		for _, mesa in MapLayout.MESAS do
			if math.abs(x - mesa.x) < mesa.sizeX / 2 + 90 and math.abs(z - mesa.z) < mesa.sizeZ / 2 + 90 then
				blocked = true
			end
		end
		if not blocked then
			local d = rr(ctx, 90, 170)
			local height = rr(ctx, 10, 26)
			part(ctx, hills, {
				name = "Hill",
				shape = Enum.PartType.Ball,
				size = Vector3.new(d, d, d),
				cframe = CFrame.new(x, height - d / 2, z),
				color = if ctx.rand() < 0.5 then C.grass else C.grass2,
				material = Enum.Material.Grass,
			})
			placed += 1
		end
	end
end

local function buildProps(ctx: Ctx, parent: Instance)
	local props = folder(parent, "Props")
	local trees = 0
	local rocks = 0
	local attempts = 0
	while (trees < 130 or rocks < 110) and attempts < 2000 do
		attempts += 1
		local x = rr(ctx, -HALF + 30, HALF - 30)
		local z = rr(ctx, -HALF + 30, HALF - 30)
		local poi, dist = MapLayout.nearestPOI(x, z)
		local onMesa = false
		for _, mesa in MapLayout.MESAS do
			if math.abs(x - mesa.x) < mesa.sizeX / 2 + 70 and math.abs(z - mesa.z) < mesa.sizeZ / 2 + 70 then
				onMesa = true
			end
		end
		if dist > poi.radius + 25 and not onMesa then
			if trees < 130 and ctx.rand() < 0.55 then
				tree(ctx, props, x, z, 0)
				trees += 1
			elseif rocks < 110 then
				rock(ctx, props, x, z, 0, rr(ctx, 0.8, 2.2))
				rocks += 1
			end
		end
	end
end

local function buildOutskirtLoot(ctx: Ctx)
	-- Scattered loot and bins between POIs, near rocks and trees.
	local placed = 0
	local bins = 0
	local attempts = 0
	while (placed < 70 or bins < 14) and attempts < 1500 do
		attempts += 1
		local x = rr(ctx, -HALF + 60, HALF - 60)
		local z = rr(ctx, -HALF + 60, HALF - 60)
		local poi, dist = MapLayout.nearestPOI(x, z)
		local onMesa = false
		for _, mesa in MapLayout.MESAS do
			if math.abs(x - mesa.x) < mesa.sizeX / 2 + 70 and math.abs(z - mesa.z) < mesa.sizeZ / 2 + 70 then
				onMesa = true
			end
		end
		if dist > poi.radius + 40 and not onMesa then
			if bins < 14 and ctx.rand() < 0.2 then
				supplyBin(ctx, Vector3.new(x, 0, z), rr(ctx, 0, math.pi * 2), 1)
				bins += 1
			elseif placed < 70 then
				addLoot(ctx, Vector3.new(x, 1.5, z), 1)
				placed += 1
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Points of interest
--------------------------------------------------------------------------------
local builders: { [string]: (Ctx, Folder, MapLayout.POI) -> () } = {}

local function at(poi: MapLayout.POI, dx: number, dz: number, yaw: number?): CFrame
	return CFrame.new(poi.x + dx, poi.elevation + 0.5, poi.z + dz) * CFrame.Angles(0, yaw or 0, 0)
end

builders.spire = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	-- Central hall
	building(ctx, f, "Hall", at(poi, 0, 30), 40, 30, {
		floors = 2,
		storyH = 12,
		doors = { "N", "S", "E", "W" },
		windows = true,
		color = C.white,
		trim = C.orange,
		tier = 3,
		loot = 3,
		bin = true,
	})
	-- The spire itself: a tall pylon with a loot platform on top, reached by ziplines.
	local base = Vector3.new(poi.x, poi.elevation, poi.z - 40)
	local top = 70
	for _, offset in { Vector3.new(-6, 0, -6), Vector3.new(6, 0, -6), Vector3.new(-6, 0, 6), Vector3.new(6, 0, 6) } do
		block(ctx, f, Vector3.new(2.5, top, 2.5), CFrame.new(base + offset + Vector3.new(0, top / 2, 0)), C.metal, Enum.Material.Metal, "Pylon")
	end
	block(ctx, f, Vector3.new(26, 1.2, 26), CFrame.new(base + Vector3.new(0, top, 0)), C.metalDark, Enum.Material.DiamondPlate, "SpireDeck")
	part(ctx, f, {
		name = "SpireBeacon",
		size = Vector3.new(4, 26, 4),
		cframe = CFrame.new(base + Vector3.new(0, top + 14, 0)),
		color = C.orange,
		material = Enum.Material.Neon,
	})
	-- railings
	for _, side in { -1, 1 } do
		block(ctx, f, Vector3.new(26, 3, 0.6), CFrame.new(base + Vector3.new(0, top + 2, side * 13)), C.metal, Enum.Material.Metal, "Rail")
		block(ctx, f, Vector3.new(0.6, 3, 10), CFrame.new(base + Vector3.new(side * 13, top + 2, -8)), C.metal, Enum.Material.Metal, "Rail")
	end
	addLoot(ctx, base + Vector3.new(-6, top + 1.8, 4), 3)
	addLoot(ctx, base + Vector3.new(6, top + 1.8, -4), 3)
	supplyBin(ctx, base + Vector3.new(0, top + 0.6, 8), 0, 3)
	-- vertical ziplines on two sides
	zipline(ctx, base + Vector3.new(14, 2.5, 6), base + Vector3.new(14, top + 4, 6))
	zipline(ctx, base + Vector3.new(-14, 2.5, 6), base + Vector3.new(-14, top + 4, 6))

	-- Corner bunkers on the mesa
	for i, offset in { { -90, -90 }, { 90, -90 }, { -90, 90 }, { 90, 90 } } do
		building(ctx, f, "Bunker" .. i, at(poi, offset[1], offset[2], (i - 1) * math.pi / 2), 16, 14, {
			floors = 1,
			storyH = 9,
			doors = { "S", "N" },
			windows = true,
			color = C.concrete,
			tier = 3,
			loot = 2,
			bin = i % 2 == 0,
		})
	end
	for i = 1, 6 do
		local a = i / 6 * math.pi * 2
		sandbags(ctx, f, at(poi, math.cos(a) * 60, math.sin(a) * 60, a), 10)
	end
end

builders.industrial = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	for i, o in { { -70, -40 }, { 10, -60 }, { 60, 30 } } do
		building(ctx, f, "Warehouse" .. i, at(poi, o[1], o[2], if i == 2 then math.pi / 2 else 0), 46, 30, {
			floors = 2,
			storyH = 10,
			doors = { "N", "S" },
			doorWidth = 10,
			windows = false,
			color = pick(ctx, { C.metal, Color3.fromRGB(120, 90, 70), C.concreteDark }),
			material = Enum.Material.CorrodedMetal,
			roofColor = C.metalDark,
			tier = 2,
			loot = 3,
			bin = true,
		})
	end
	-- container yard
	for row = 0, 1 do
		for col = 0, 4 do
			local cf = at(poi, -80 + col * 13, 60 + row * 26)
			container(ctx, f, cf, pick(ctx, CONTAINER_COLORS), 2, ctx.rand() < 0.5)
			if ctx.rand() < 0.4 then
				container(ctx, f, cf * CFrame.new(0, 8.5, 0), pick(ctx, CONTAINER_COLORS), 2, false)
			end
		end
	end
	-- smoke stack
	part(ctx, f, {
		name = "Stack",
		shape = Enum.PartType.Cylinder,
		size = Vector3.new(70, 9, 9),
		cframe = at(poi, -20, 10) * CFrame.new(0, 35, 0) * CFrame.Angles(0, 0, math.rad(90)),
		color = C.concreteDark,
		material = Enum.Material.Concrete,
	})
	for i = 1, 6 do
		addLoot(ctx, (at(poi, rr(ctx, -100, 100), rr(ctx, -100, 100))).Position + Vector3.new(0, 1.5, 0), 2)
	end
end

builders.relay = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	local base = Vector3.new(poi.x, 0, poi.z)
	local top = 62
	for _, o in { Vector3.new(-8, 0, -8), Vector3.new(8, 0, -8), Vector3.new(-8, 0, 8), Vector3.new(8, 0, 8) } do
		block(ctx, f, Vector3.new(1.6, top + 30, 1.6), CFrame.new(base + o + Vector3.new(0, (top + 30) / 2, 0)), C.red, Enum.Material.Metal, "Mast")
	end
	for h = 12, top - 6, 16 do
		block(ctx, f, Vector3.new(17, 0.8, 0.8), CFrame.new(base + Vector3.new(0, h, -8)), C.metal, Enum.Material.Metal, "Brace")
		block(ctx, f, Vector3.new(17, 0.8, 0.8), CFrame.new(base + Vector3.new(0, h, 8)), C.metal, Enum.Material.Metal, "Brace")
	end
	block(ctx, f, Vector3.new(22, 1.2, 22), CFrame.new(base + Vector3.new(0, top, 0)), C.metalDark, Enum.Material.DiamondPlate, "Deck")
	addLoot(ctx, base + Vector3.new(-5, top + 1.8, -5), 3)
	addLoot(ctx, base + Vector3.new(5, top + 1.8, 5), 3)
	supplyBin(ctx, base + Vector3.new(0, top + 0.6, -6), 0, 2)
	zipline(ctx, base + Vector3.new(12, 2.5, 0), base + Vector3.new(12, top + 4, 0))
	-- dish
	part(ctx, f, {
		name = "Dish",
		shape = Enum.PartType.Cylinder,
		size = Vector3.new(1.2, 26, 26),
		cframe = CFrame.new(base + Vector3.new(50, 18, -40)) * CFrame.Angles(0, math.rad(30), math.rad(35)),
		color = C.white,
		material = Enum.Material.SmoothPlastic,
	})
	block(ctx, f, Vector3.new(3, 14, 3), CFrame.new(base + Vector3.new(50, 7, -40)), C.metal, Enum.Material.Metal, "DishPost")
	for i, o in { { -50, 30 }, { -40, -45 }, { 45, 45 }, { 60, -5 } } do
		building(ctx, f, "Hut" .. i, at(poi, o[1], o[2], (i % 2) * math.pi / 2), 16, 12, {
			floors = 1,
			storyH = 9,
			doors = { "S", "N" },
			windows = true,
			tier = 2,
			loot = 2,
			bin = i == 3,
		})
	end
end

builders.town = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	local idx = 0
	for row = -1, 1, 2 do
		for col = -2, 1 do
			idx += 1
			local w = rr(ctx, 18, 24)
			local d = rr(ctx, 16, 20)
			building(ctx, f, "House" .. idx, at(poi, col * 40 + 20, row * 34, if row < 0 then 0 else math.pi), w, d, {
				floors = if ctx.rand() < 0.6 then 2 else 1,
				storyH = 10,
				doors = { "S" },
				windows = true,
				tier = poi.tier + (if idx % 3 == 0 then 1 else 0),
				loot = 2,
				bin = idx % 3 == 1,
			})
		end
	end
	-- water tower
	local wt = Vector3.new(poi.x - 110, 0, poi.z + 20)
	for _, o in { Vector3.new(-5, 0, -5), Vector3.new(5, 0, -5), Vector3.new(-5, 0, 5), Vector3.new(5, 0, 5) } do
		block(ctx, f, Vector3.new(1.2, 30, 1.2), CFrame.new(wt + o + Vector3.new(0, 15, 0)), C.wood, Enum.Material.Wood, "Leg")
	end
	part(ctx, f, {
		name = "Tank",
		shape = Enum.PartType.Cylinder,
		size = Vector3.new(14, 18, 18),
		cframe = CFrame.new(wt + Vector3.new(0, 37, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		color = Color3.fromRGB(150, 110, 80),
		material = Enum.Material.WoodPlanks,
	})
	-- fences
	for i = -3, 3 do
		block(ctx, f, Vector3.new(12, 3, 0.6), CFrame.new(poi.x + i * 14, 1.5, poi.z + 70), C.wood, Enum.Material.WoodPlanks, "Fence")
	end
	for i = 1, 5 do
		addLoot(ctx, Vector3.new(poi.x + rr(ctx, -120, 120), 1.5, poi.z + rr(ctx, -12, 12)), poi.tier)
	end
end

builders.labs = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	-- crater rim with four gaps
	local rimR = 112
	local segments = 28
	for i = 0, segments - 1 do
		if i % 7 ~= 0 then
			local a = i / segments * math.pi * 2
			local cf = CFrame.new(poi.x + math.cos(a) * rimR, 9, poi.z + math.sin(a) * rimR) * CFrame.Angles(0, -a, 0)
			block(ctx, f, Vector3.new(14, 18 + rr(ctx, -4, 6), 26), cf, C.rock, Enum.Material.Rock, "Rim")
		end
	end
	-- reactor dome
	part(ctx, f, {
		name = "Reactor",
		shape = Enum.PartType.Ball,
		size = Vector3.new(36, 36, 36),
		cframe = CFrame.new(poi.x, 2, poi.z),
		color = C.cyan,
		material = Enum.Material.Glass,
		transparency = 0.35,
	})
	block(ctx, f, Vector3.new(44, 1, 44), CFrame.new(poi.x, 0.5, poi.z), C.white, Enum.Material.SmoothPlastic, "ReactorPad")
	for i, o in { { -55, -40 }, { 55, -35 }, { 0, 62 } } do
		building(ctx, f, "Lab" .. i, at(poi, o[1], o[2], if i == 3 then math.pi else 0), 34, 24, {
			floors = 2,
			storyH = 11,
			doors = { "N", "S", "E" },
			windows = true,
			color = C.white,
			material = Enum.Material.SmoothPlastic,
			trim = C.cyan,
			tier = 3,
			loot = 3,
			bin = true,
		})
	end
	for i = 1, 4 do
		local a = i / 4 * math.pi * 2 + 0.4
		addLoot(ctx, Vector3.new(poi.x + math.cos(a) * 30, 1.8, poi.z + math.sin(a) * 30), 3)
	end
end

builders.pumps = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	local tanks = { { -50, -30 }, { -50, 30 }, { 50, -30 }, { 50, 30 } }
	for _, o in tanks do
		part(ctx, f, {
			name = "Tank",
			shape = Enum.PartType.Cylinder,
			size = Vector3.new(26, 24, 24),
			cframe = at(poi, o[1], o[2]) * CFrame.new(0, 13, 0) * CFrame.Angles(0, 0, math.rad(90)),
			color = Color3.fromRGB(170, 160, 140),
			material = Enum.Material.Metal,
		})
	end
	-- pipes between tanks
	part(ctx, f, {
		name = "Pipe",
		shape = Enum.PartType.Cylinder,
		size = Vector3.new(76, 3, 3),
		cframe = at(poi, 0, -30) * CFrame.new(0, 6, 0),
		color = C.metal,
		material = Enum.Material.Metal,
	})
	part(ctx, f, {
		name = "Pipe",
		shape = Enum.PartType.Cylinder,
		size = Vector3.new(76, 3, 3),
		cframe = at(poi, 0, 30) * CFrame.new(0, 16, 0),
		color = C.metal,
		material = Enum.Material.Metal,
	})
	building(ctx, f, "Control", at(poi, 0, 0), 30, 22, {
		floors = 2,
		storyH = 11,
		doors = { "N", "S", "E", "W" },
		windows = true,
		trim = C.yellow,
		tier = 2,
		loot = 3,
		bin = true,
	})
	for i, o in { { -85, 0 }, { 85, 0 }, { 0, -80 } } do
		building(ctx, f, "Shed" .. i, at(poi, o[1], o[2], math.pi / 2 * i), 14, 12, {
			floors = 1,
			storyH = 9,
			doors = { "S" },
			windows = true,
			tier = 2,
			loot = 2,
		})
	end
	for _, o in tanks do
		addLoot(ctx, (at(poi, o[1] * 1.3, o[2] * 1.5)).Position + Vector3.new(0, 1.5, 0), 2)
	end
end

builders.docks = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	-- concrete pad
	block(ctx, f, Vector3.new(240, 1, 150), CFrame.new(poi.x, 0.3, poi.z + 20), C.concreteDark, Enum.Material.Concrete, "Pad")
	-- container stacks
	for row = 0, 2 do
		for col = 0, 5 do
			if (row + col) % 3 ~= 0 then
				local cf = at(poi, -90 + col * 12, -20 + row * 28)
				container(ctx, f, cf, pick(ctx, CONTAINER_COLORS), 2, ctx.rand() < 0.45)
				if ctx.rand() < 0.5 then
					container(ctx, f, cf * CFrame.new(0, 8.5, 0), pick(ctx, CONTAINER_COLORS), 2, false)
				end
			end
		end
	end
	-- crane
	local craneBase = Vector3.new(poi.x + 60, 0, poi.z + 10)
	local craneH = 58
	for _, o in { Vector3.new(-14, 0, -6), Vector3.new(14, 0, -6), Vector3.new(-14, 0, 6), Vector3.new(14, 0, 6) } do
		block(ctx, f, Vector3.new(2, craneH, 2), CFrame.new(craneBase + o + Vector3.new(0, craneH / 2, 0)), C.yellow, Enum.Material.Metal, "CraneLeg")
	end
	block(ctx, f, Vector3.new(32, 3, 16), CFrame.new(craneBase + Vector3.new(0, craneH + 1.5, 0)), C.yellow, Enum.Material.Metal, "CraneDeck")
	block(ctx, f, Vector3.new(70, 3, 4), CFrame.new(craneBase + Vector3.new(-20, craneH + 4.5, 0)), C.yellow, Enum.Material.Metal, "Boom")
	addLoot(ctx, craneBase + Vector3.new(-6, craneH + 4.5, 3), 3)
	addLoot(ctx, craneBase + Vector3.new(6, craneH + 4.5, -3), 3)
	supplyBin(ctx, craneBase + Vector3.new(10, craneH + 3, 3), 0, 3)
	zipline(ctx, craneBase + Vector3.new(0, 2.5, 12), craneBase + Vector3.new(0, craneH + 6, 9))
	building(ctx, f, "DockOffice", at(poi, 70, -50), 26, 18, {
		floors = 2,
		storyH = 10,
		doors = { "W", "S" },
		windows = true,
		tier = 2,
		loot = 2,
		bin = true,
	})
	-- water beyond the docks (visual)
	part(ctx, f, {
		name = "Water",
		size = Vector3.new(HALF * 2, 1, 60),
		cframe = CFrame.new(0, 0.6, HALF - 30),
		color = C.water,
		material = Enum.Material.Glass,
		transparency = 0.25,
		collide = false,
	})
end

builders.quarry = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	-- cliffs forming a U open to the east
	for i = 0, 8 do
		local a = math.rad(70 + i * 27.5)
		local cf = CFrame.new(poi.x + math.cos(a) * 105, 14, poi.z + math.sin(a) * 105) * CFrame.Angles(0, -a, 0)
		block(ctx, f, Vector3.new(30, 28 + rr(ctx, 0, 14), 40), cf, C.cliff, Enum.Material.Sandstone, "QuarryCliff")
	end
	block(ctx, f, Vector3.new(170, 1, 150), CFrame.new(poi.x, 0.3, poi.z), C.sand, Enum.Material.Sand, "QuarryFloor")
	-- conveyor ramp to the top of the west cliff
	ramp(ctx, f, Vector3.new(poi.x + 10, 0.5, poi.z - 30), Vector3.new(-1, 0, 0), 60, 30, 6, C.metal, Enum.Material.DiamondPlate)
	for i = 1, 7 do
		rock(ctx, f, poi.x + rr(ctx, -60, 60), poi.z + rr(ctx, -60, 60), 0, rr(ctx, 1.2, 2.5))
	end
	for i, o in { { -30, 40 }, { 20, -50 }, { 40, 30 } } do
		building(ctx, f, "Shed" .. i, at(poi, o[1], o[2], i * 0.9), 16, 12, {
			floors = 1,
			storyH = 9,
			doors = { "S", "E" },
			windows = true,
			color = Color3.fromRGB(150, 120, 90),
			material = Enum.Material.WoodPlanks,
			tier = 1,
			loot = 2,
			bin = i == 2,
		})
	end
	for i = 1, 6 do
		addLoot(ctx, Vector3.new(poi.x + rr(ctx, -50, 50), 1.8, poi.z + rr(ctx, -50, 50)), 1)
	end
end

builders.outpost = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	for i, o in { { -30, -30 }, { 35, -20 }, { 0, 40 } } do
		building(ctx, f, "Bunker" .. i, at(poi, o[1], o[2], i * math.pi / 2), 18, 14, {
			floors = 1,
			storyH = 9,
			doors = { "S", "N" },
			windows = true,
			color = Color3.fromRGB(110, 120, 100),
			tier = 2,
			loot = 2,
			bin = i ~= 2,
		})
	end
	-- watchtower
	local wt = Vector3.new(poi.x + 50, poi.elevation, poi.z + 45)
	for _, o in { Vector3.new(-5, 0, -5), Vector3.new(5, 0, -5), Vector3.new(-5, 0, 5), Vector3.new(5, 0, 5) } do
		block(ctx, f, Vector3.new(1.2, 22, 1.2), CFrame.new(wt + o + Vector3.new(0, 11, 0)), C.wood, Enum.Material.Wood, "Leg")
	end
	block(ctx, f, Vector3.new(13, 1, 13), CFrame.new(wt + Vector3.new(0, 22, 0)), C.wood, Enum.Material.WoodPlanks, "TowerDeck")
	ramp(ctx, f, wt + Vector3.new(-6.5 - 34, 0.5, -10), Vector3.new(1, 0, 0), 34, 21.5, 4, C.wood, Enum.Material.WoodPlanks)
	addLoot(ctx, wt + Vector3.new(0, 23.5, 0), 3)
	for i = 1, 8 do
		local a = i / 8 * math.pi * 2
		sandbags(ctx, f, at(poi, math.cos(a) * 62, math.sin(a) * 62, a + math.pi / 2), 12)
	end
	for i = 1, 4 do
		addLoot(ctx, Vector3.new(poi.x + rr(ctx, -55, 55), poi.elevation + 1.8, poi.z + rr(ctx, -55, 55)), 2)
	end
end

--------------------------------------------------------------------------------
-- Interactables shared by the whole map
--------------------------------------------------------------------------------
local function beacon(ctx: Ctx, x: number, z: number)
	local model = Instance.new("Model")
	model.Name = "RespawnBeacon"
	local base = part(ctx, model, {
		name = "Base",
		shape = Enum.PartType.Cylinder,
		size = Vector3.new(1, 9, 9),
		cframe = CFrame.new(x, 0.5, z) * CFrame.Angles(0, 0, math.rad(90)),
		color = C.metalDark,
		material = Enum.Material.DiamondPlate,
	})
	block(ctx, model, Vector3.new(1.6, 8, 1.6), CFrame.new(x, 5, z), C.metal, Enum.Material.Metal, "Pillar")
	part(ctx, model, {
		name = "Light",
		size = Vector3.new(2.2, 2.2, 2.2),
		cframe = CFrame.new(x, 9.5, z),
		color = C.cyan,
		material = Enum.Material.Neon,
	})
	part(ctx, model, {
		name = "Ring",
		shape = Enum.PartType.Cylinder,
		size = Vector3.new(0.3, 12, 12),
		cframe = CFrame.new(x, 0.9, z) * CFrame.Angles(0, 0, math.rad(90)),
		color = C.cyan,
		material = Enum.Material.Neon,
		collide = false,
	})
	model.PrimaryPart = base
	model:AddTag("RespawnBeacon")
	model.Parent = ctx.interactables
end

local function jumpTower(ctx: Ctx, x: number, z: number)
	local model = Instance.new("Model")
	model.Name = "JumpTower"
	local pad = block(ctx, model, Vector3.new(9, 1, 9), CFrame.new(x, 0.5, z), C.metalDark, Enum.Material.DiamondPlate, "Pad")
	part(ctx, model, {
		name = "Pole",
		shape = Enum.PartType.Cylinder,
		size = Vector3.new(60, 0.8, 0.8),
		cframe = CFrame.new(x, 30, z) * CFrame.Angles(0, 0, math.rad(90)),
		color = C.metal,
		material = Enum.Material.Metal,
		collide = false,
	})
	part(ctx, model, {
		name = "Balloon",
		shape = Enum.PartType.Ball,
		size = Vector3.new(14, 16, 14),
		cframe = CFrame.new(x, 66, z),
		color = C.orange,
		material = Enum.Material.SmoothPlastic,
	})
	part(ctx, model, {
		name = "Glow",
		size = Vector3.new(9.2, 0.3, 9.2),
		cframe = CFrame.new(x, 1.05, z),
		color = C.orange,
		material = Enum.Material.Neon,
		collide = false,
	})
	model.PrimaryPart = pad
	model:AddTag("JumpTower")
	model.Parent = ctx.interactables
end

local function buildBarriers(ctx: Ctx, parent: Instance)
	local barriers = folder(parent, "Barriers")
	local height = 1400
	local len = HALF * 2 + 20
	for _, spec in {
		{ Vector3.new(len, height, 4), Vector3.new(0, height / 2, -HALF - 2) },
		{ Vector3.new(len, height, 4), Vector3.new(0, height / 2, HALF + 2) },
		{ Vector3.new(4, height, len), Vector3.new(-HALF - 2, height / 2, 0) },
		{ Vector3.new(4, height, len), Vector3.new(HALF + 2, height / 2, 0) },
	} do
		part(ctx, barriers, {
			name = "Barrier",
			size = spec[1],
			cframe = CFrame.new(spec[2]),
			transparency = 1,
			query = false,
			shadow = false,
		})
	end
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------
local function newCtx(seed: number, interactables: Folder, lootHolder: BasePart): Ctx
	return {
		rand = MapLayout.rng(seed),
		lootHolder = lootHolder,
		lootCount = 0,
		binCount = 0,
		partCount = 0,
		interactables = interactables,
	}
end

-- Builds workspace.Map. Returns the folder and some stats.
function MapBuilder.buildMap(parent: Instance): (Folder, { [string]: number })
	local map = Instance.new("Folder")
	map.Name = "Map"

	local interactables = folder(map, "Interactables")
	local lootHolder = part(nil, map, {
		name = "LootPoints",
		size = Vector3.new(1, 1, 1),
		cframe = CFrame.new(0, 0, 0),
		transparency = 1,
		collide = false,
		query = false,
		shadow = false,
	})
	local ctx = newCtx(MapLayout.SEED, interactables, lootHolder)

	buildTerrain(ctx, map)
	local structures = folder(map, "Structures")
	for _, poi in MapLayout.POIS do
		local builder = builders[poi.style]
		assert(builder, `no builder for style {poi.style}`)
		local f = folder(structures, poi.id)
		builder(ctx, f, poi)
	end
	buildProps(ctx, map)
	buildOutskirtLoot(ctx)
	for _, b in MapLayout.BEACONS do
		beacon(ctx, b.x, b.z)
	end
	for _, t in MapLayout.JUMP_TOWERS do
		jumpTower(ctx, t.x, t.z)
	end
	buildBarriers(ctx, map)

	map:SetAttribute("Built", true)
	map.Parent = parent
	return map, {
		parts = ctx.partCount,
		loot = ctx.lootCount,
		bins = ctx.binCount,
	}
end

-- Builds workspace.Lobby: spawn, firing range, legend kiosk and the hangar
-- where squads wait while the drop ship flies.
function MapBuilder.buildLobby(parent: Instance): Folder
	local lobby = Instance.new("Folder")
	lobby.Name = "Lobby"
	local o = Config.LOBBY_ORIGIN
	local ctx = newCtx(7, lobby, part(nil, lobby, {
		name = "Unused",
		size = Vector3.new(1, 1, 1),
		cframe = CFrame.new(o),
		transparency = 1,
		collide = false,
		query = false,
	}))

	-- floor and rails
	block(ctx, lobby, Vector3.new(240, 4, 180), CFrame.new(o + Vector3.new(0, -2, 0)), C.metalDark, Enum.Material.DiamondPlate, "Floor")
	part(ctx, lobby, {
		name = "Edge",
		size = Vector3.new(242, 0.6, 182),
		cframe = CFrame.new(o + Vector3.new(0, -3.8, 0)),
		color = C.cyan,
		material = Enum.Material.Neon,
		collide = false,
	})
	for _, spec in {
		{ Vector3.new(240, 5, 1), Vector3.new(0, 2.5, -90) },
		{ Vector3.new(240, 5, 1), Vector3.new(0, 2.5, 90) },
		{ Vector3.new(1, 5, 180), Vector3.new(-120, 2.5, 0) },
		{ Vector3.new(1, 5, 180), Vector3.new(120, 2.5, 0) },
	} do
		block(ctx, lobby, spec[1], CFrame.new(o + spec[2]), C.metal, Enum.Material.Metal, "Rail")
		part(ctx, lobby, {
			name = "Barrier",
			size = Vector3.new(spec[1].X, 60, spec[1].Z),
			cframe = CFrame.new(o + spec[2] + Vector3.new(0, 30, 0)),
			transparency = 1,
			query = false,
		})
	end

	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "LobbySpawn"
	spawn.Anchored = true
	spawn.Size = Vector3.new(14, 1, 14)
	spawn.CFrame = CFrame.new(o + Vector3.new(0, 0.5, 55))
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Color = C.cyan
	spawn.Material = Enum.Material.Neon
	spawn.TopSurface = Enum.SurfaceType.Smooth
	spawn.BottomSurface = Enum.SurfaceType.Smooth
	spawn.Parent = lobby

	-- Firing range: shooting line at z = -5, targets further toward -Z
	local range = folder(lobby, "FiringRange")
	part(ctx, range, {
		name = "ShootingLine",
		size = Vector3.new(200, 0.2, 0.6),
		cframe = CFrame.new(o + Vector3.new(0, 0.1, -6)),
		color = C.yellow,
		material = Enum.Material.Neon,
		collide = false,
	})
	for i, dist in { 20, 35, 55, 80 } do
		for j, x in { -60, 0, 60 } do
			local spot = part(ctx, range, {
				name = "DummySpot",
				size = Vector3.new(4, 0.4, 4),
				cframe = CFrame.new(o + Vector3.new(x + (i - 2) * 6, 0.2, -6 - dist)),
				color = C.concreteDark,
				material = Enum.Material.Concrete,
			})
			spot:SetAttribute("Distance", dist)
			spot:SetAttribute("Index", (i - 1) * 3 + j)
			spot:AddTag("DummySpot")
		end
	end
	-- cover blocks on the range
	for _, x in { -90, -30, 30, 90 } do
		block(ctx, range, Vector3.new(8, 5, 2), CFrame.new(o + Vector3.new(x, 2.5, -40)), C.concrete, Enum.Material.Concrete, "Cover")
	end

	-- Weapon racks behind the shooting line (the server fills them).
	local racks = folder(lobby, "WeaponRacks")
	for i = 1, 8 do
		local x = -70 + (i - 1) * 20
		local stand = block(ctx, racks, Vector3.new(5, 3, 2.5), CFrame.new(o + Vector3.new(x, 1.5, 4)), C.metal, Enum.Material.Metal, "Rack")
		stand:SetAttribute("RackIndex", i)
		stand:AddTag("WeaponRack")
	end

	-- Legend kiosk
	local kiosk = block(ctx, lobby, Vector3.new(6, 7, 3), CFrame.new(o + Vector3.new(80, 3.5, 45)), C.metalDark, Enum.Material.Metal, "LegendKiosk")
	kiosk:AddTag("LegendKiosk")
	part(ctx, lobby, {
		name = "KioskScreen",
		size = Vector3.new(5, 4, 0.3),
		cframe = CFrame.new(o + Vector3.new(80, 4.5, 43.4)),
		color = C.orange,
		material = Enum.Material.Neon,
		collide = false,
	})

	-- Info board with controls
	local board = block(ctx, lobby, Vector3.new(60, 24, 1), CFrame.new(o + Vector3.new(0, 14, 88)), C.metalDark, Enum.Material.Metal, "InfoBoard")
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Info"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 20
	gui.Parent = board
	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.TextColor3 = Color3.fromRGB(235, 235, 235)
	label.FontFace = Font.fromEnum(Enum.Font.GothamBold)
	label.TextScaled = true
	label.TextWrapped = true
	label.Text = table.concat({
		"SKYBREAK",
		"",
		"WASD move  •  SHIFT sprint  •  C crouch / slide",
		"LMB fire  •  RMB aim  •  R reload  •  1 / 2 weapons",
		"Q tactical  •  Z ultimate  •  E interact / revive",
		"G grenade  •  F melee  •  MMB or T ping",
		"3 health  •  4 shields  •  5 phoenix  •  X ult accelerant",
		"TAB inventory  •  M map",
		"",
		"Squad up, drop in, be the last squad standing.",
	}, "\n")
	label.Parent = gui

	-- Hangar: hidden room where squads wait while the ship flies.
	local hangar = folder(lobby, "Hangar")
	local h = o + Vector3.new(0, -140, 0)
	block(ctx, hangar, Vector3.new(90, 2, 90), CFrame.new(h + Vector3.new(0, -1, 0)), C.metalDark, Enum.Material.Metal, "HangarFloor")
	block(ctx, hangar, Vector3.new(90, 2, 90), CFrame.new(h + Vector3.new(0, 14, 0)), C.metalDark, Enum.Material.Metal, "HangarRoof")
	for _, spec in {
		{ Vector3.new(90, 16, 2), Vector3.new(0, 7, -45) },
		{ Vector3.new(90, 16, 2), Vector3.new(0, 7, 45) },
		{ Vector3.new(2, 16, 90), Vector3.new(-45, 7, 0) },
		{ Vector3.new(2, 16, 90), Vector3.new(45, 7, 0) },
	} do
		block(ctx, hangar, spec[1], CFrame.new(h + spec[2]), C.metalDark, Enum.Material.Metal, "HangarWall")
	end

	lobby:SetAttribute("Built", true)
	lobby.Parent = parent
	return lobby
end

return MapBuilder
