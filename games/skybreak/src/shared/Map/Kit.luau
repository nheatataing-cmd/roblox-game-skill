--!strict
-- Building blocks for the map generators: parts, terrain stand-ins, walls,
-- detailed buildings, loot points and small props.
--
-- Plain Instance API only (Instance.new, properties, attributes, tags, CFrame
-- math), so the same code runs in Roblox and under Lune (map baking, tests).
-- No game:GetService / PivotTo / task.* here.

local Kit = {}

--------------------------------------------------------------------------------
-- Palette (desert: warm sandstone, dusty concrete, rusted metal)
--------------------------------------------------------------------------------
local C = {
	grass = Color3.fromRGB(118, 124, 74),
	grass2 = Color3.fromRGB(132, 128, 80),
	dry = Color3.fromRGB(158, 142, 98),
	sand = Color3.fromRGB(196, 168, 124),
	dirt = Color3.fromRGB(132, 106, 80),
	rock = Color3.fromRGB(128, 116, 104),
	rockDark = Color3.fromRGB(92, 86, 82),
	cliff = Color3.fromRGB(176, 124, 88),
	sandstone = Color3.fromRGB(184, 132, 92),
	sandstoneLight = Color3.fromRGB(206, 166, 120),
	limestone = Color3.fromRGB(206, 192, 168),
	basalt = Color3.fromRGB(78, 74, 72),
	concrete = Color3.fromRGB(176, 172, 164),
	concreteDark = Color3.fromRGB(120, 118, 114),
	asphalt = Color3.fromRGB(62, 62, 64),
	metal = Color3.fromRGB(92, 96, 104),
	metalDark = Color3.fromRGB(58, 60, 66),
	rust = Color3.fromRGB(128, 78, 52),
	wood = Color3.fromRGB(112, 82, 56),
	woodLight = Color3.fromRGB(150, 116, 82),
	woodGrey = Color3.fromRGB(126, 116, 104),
	roofClay = Color3.fromRGB(150, 78, 56),
	roofSlate = Color3.fromRGB(74, 72, 74),
	leaf = Color3.fromRGB(86, 104, 58),
	leaf2 = Color3.fromRGB(108, 116, 66),
	scrub = Color3.fromRGB(116, 118, 78),
	scrubDark = Color3.fromRGB(92, 98, 66),
	white = Color3.fromRGB(226, 228, 230),
	glass = Color3.fromRGB(64, 84, 96),
	orange = Color3.fromRGB(255, 140, 40),
	cyan = Color3.fromRGB(40, 200, 255),
	red = Color3.fromRGB(200, 60, 50),
	yellow = Color3.fromRGB(240, 190, 50),
	lineYellow = Color3.fromRGB(214, 170, 60),
	lineWhite = Color3.fromRGB(214, 214, 206),
	water = Color3.fromRGB(46, 110, 150),
	rubber = Color3.fromRGB(34, 34, 36),
}
Kit.C = C

Kit.WALL_COLORS = {
	Color3.fromRGB(186, 168, 136),
	Color3.fromRGB(160, 120, 96),
	Color3.fromRGB(140, 150, 156),
	Color3.fromRGB(196, 186, 160),
	Color3.fromRGB(128, 104, 86),
	Color3.fromRGB(170, 150, 120),
}

Kit.CONTAINER_COLORS = {
	Color3.fromRGB(150, 62, 48),
	Color3.fromRGB(48, 88, 128),
	Color3.fromRGB(62, 108, 70),
	Color3.fromRGB(176, 128, 46),
	Color3.fromRGB(104, 104, 110),
	Color3.fromRGB(130, 84, 60),
}

--------------------------------------------------------------------------------
-- Build context
--------------------------------------------------------------------------------
export type Circle = { x: number, z: number, r: number }
export type Segment = { ax: number, az: number, bx: number, bz: number, r: number }

export type Ctx = {
	rand: () -> number,
	lootHolder: BasePart,
	lootCount: number,
	binCount: number,
	partCount: number,
	interactables: Folder,
	circles: { Circle }, -- footprints of things already placed
	segments: { Segment }, -- roads
}

function Kit.newCtx(rand: () -> number, interactables: Folder, lootHolder: BasePart): Ctx
	return {
		rand = rand,
		lootHolder = lootHolder,
		lootCount = 0,
		binCount = 0,
		partCount = 0,
		interactables = interactables,
		circles = {},
		segments = {},
	}
end

function Kit.rr(ctx: Ctx, a: number, b: number): number
	return a + (b - a) * ctx.rand()
end
local rr = Kit.rr

function Kit.pick<T>(ctx: Ctx, list: { T }): T
	return list[math.floor(ctx.rand() * #list) + 1]
end
local pick = Kit.pick

-- A color nudged a few percent lighter or darker, so repeated pieces don't
-- look copy-pasted.
function Kit.tint(ctx: Ctx, c: Color3, amount: number?): Color3
	local a = amount or 0.06
	local f = 1 + (ctx.rand() * 2 - 1) * a
	return Color3.new(math.clamp(c.R * f, 0, 1), math.clamp(c.G * f, 0, 1), math.clamp(c.B * f, 0, 1))
end
local tint = Kit.tint

function Kit.reserve(ctx: Ctx, x: number, z: number, r: number)
	table.insert(ctx.circles, { x = x, z = z, r = r })
end

function Kit.reserveSegment(ctx: Ctx, ax: number, az: number, bx: number, bz: number, r: number)
	table.insert(ctx.segments, { ax = ax, az = az, bx = bx, bz = bz, r = r })
end

local function segmentDistance(s: Segment, x: number, z: number): number
	local dx, dz = s.bx - s.ax, s.bz - s.az
	local len2 = dx * dx + dz * dz
	local t = if len2 > 0 then math.clamp(((x - s.ax) * dx + (z - s.az) * dz) / len2, 0, 1) else 0
	local px, pz = s.ax + dx * t, s.az + dz * t
	return math.sqrt((x - px) ^ 2 + (z - pz) ^ 2)
end

-- Is a circle of radius r at (x, z) clear of everything reserved so far?
function Kit.isFree(ctx: Ctx, x: number, z: number, r: number): boolean
	for _, c in ctx.circles do
		if (x - c.x) ^ 2 + (z - c.z) ^ 2 < (r + c.r) ^ 2 then
			return false
		end
	end
	for _, s in ctx.segments do
		if segmentDistance(s, x, z) < r + s.r then
			return false
		end
	end
	return true
end

function Kit.folder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end
local folder = Kit.folder

--------------------------------------------------------------------------------
-- Parts
--------------------------------------------------------------------------------
export type PartOpts = {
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
	reflectance: number?,
}

local function setup(p: BasePart, o: PartOpts)
	p.Name = o.name or "Part"
	p.Anchored = true
	p.Size = o.size
	p.CFrame = o.cframe
	p.Color = o.color or C.concrete
	p.Material = o.material or Enum.Material.Concrete
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if o.transparency then
		p.Transparency = o.transparency
	end
	if o.reflectance then
		p.Reflectance = o.reflectance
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
end

function Kit.part(ctx: Ctx?, parent: Instance, o: PartOpts): Part
	local p = Instance.new("Part")
	if o.shape then
		p.Shape = o.shape
	end
	setup(p, o)
	p.Parent = parent
	if ctx then
		ctx.partCount += 1
	end
	return p
end
local part = Kit.part

function Kit.wedge(ctx: Ctx?, parent: Instance, o: PartOpts): WedgePart
	local p = Instance.new("WedgePart")
	setup(p, o)
	p.Parent = parent
	if ctx then
		ctx.partCount += 1
	end
	return p
end
local wedge = Kit.wedge

function Kit.block(ctx: Ctx, parent: Instance, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, name: string?): Part
	return part(ctx, parent, { size = size, cframe = cf, color = color, material = material, name = name })
end
local block = Kit.block

-- Decoration: no collisions, invisible to raycasts (bullets, ground checks).
function Kit.deco(ctx: Ctx, parent: Instance, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, name: string?, shape: Enum.PartType?): Part
	return part(ctx, parent, {
		size = size,
		cframe = cf,
		color = color,
		material = material,
		name = name or "Detail",
		shape = shape,
		collide = false,
		query = false,
	})
end
local deco = Kit.deco

-- A cylinder whose axis runs along cf's up vector.
function Kit.cylinder(ctx: Ctx, parent: Instance, length: number, diameter: number, cf: CFrame, color: Color3, material: Enum.Material, solid: boolean?, name: string?): Part
	return part(ctx, parent, {
		name = name or "Cylinder",
		shape = Enum.PartType.Cylinder,
		size = Vector3.new(length, diameter, diameter),
		cframe = cf * CFrame.Angles(0, 0, math.rad(90)),
		color = color,
		material = material,
		collide = solid ~= false,
		query = solid ~= false,
	})
end
local cylinder = Kit.cylinder

-- A thin rod between two points.
function Kit.rod(ctx: Ctx, parent: Instance, a: Vector3, b: Vector3, thickness: number, color: Color3, material: Enum.Material, solid: boolean?, name: string?): Part
	local length = (b - a).Magnitude
	return part(ctx, parent, {
		name = name or "Rod",
		size = Vector3.new(thickness, thickness, length),
		cframe = CFrame.lookAt((a + b) / 2, b),
		color = color,
		material = material,
		collide = solid == true,
		query = solid == true,
	})
end
local rod = Kit.rod

-- A tilted slab that rises `rise` studs over `run` studs of horizontal
-- distance, starting at `low` and heading along the XZ direction `dir`.
function Kit.ramp(ctx: Ctx, parent: Instance, low: Vector3, dir: Vector3, run: number, rise: number, width: number, color: Color3, material: Enum.Material): Part
	local flat = Vector3.new(dir.X, 0, dir.Z).Unit
	local length = math.sqrt(run * run + rise * rise)
	local angle = math.atan2(rise, run)
	local yaw = math.atan2(flat.X, flat.Z)
	local thickness = 1.6
	local mid = low + flat * (run / 2) + Vector3.new(0, rise / 2, 0)
	-- shifted down so the top surface meets the ground and the landing
	local cf = CFrame.new(mid) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(-angle, 0, 0) * CFrame.new(0, -thickness / 2, 0)
	return part(ctx, parent, {
		name = "Ramp",
		size = Vector3.new(width, thickness, length + 0.6),
		cframe = cf,
		color = color,
		material = material,
	})
end
local ramp = Kit.ramp

--------------------------------------------------------------------------------
-- Terrain stand-ins
--
-- Natural ground is Roblox Terrain, which can't be baked by the build tools.
-- The map holds plain parts tagged "TerrainProxy" instead (so it looks right
-- in Studio edit mode), and the server turns them into terrain at start.
-- Lower order fills first; later fills overwrite earlier ones.
--------------------------------------------------------------------------------
export type TerrainShape = "block" | "ball" | "wedge" | "cylinder"

function Kit.terrain(ctx: Ctx, parent: Instance, shape: TerrainShape, cf: CFrame, size: Vector3, material: Enum.Material, order: number, color: Color3): BasePart
	local o: PartOpts = { name = "Terrain", size = size, cframe = cf, color = color, material = material, shadow = false }
	if material == Enum.Material.Air then
		o.material = Enum.Material.SmoothPlastic
		o.transparency = 1
		o.collide = false
		o.query = false
	elseif material == Enum.Material.Water then
		o.material = Enum.Material.Glass
		o.transparency = 0.3
		o.collide = false
	end
	local p: BasePart
	if shape == "wedge" then
		p = wedge(ctx, parent, o)
	elseif shape == "ball" then
		o.shape = Enum.PartType.Ball
		p = part(ctx, parent, o)
	elseif shape == "cylinder" then
		-- size = (height, diameter, diameter), axis along cf's up vector
		o.shape = Enum.PartType.Cylinder
		o.cframe = cf * CFrame.Angles(0, 0, math.rad(90))
		p = part(ctx, parent, o)
	else
		p = part(ctx, parent, o)
	end
	p:SetAttribute("Terrain", material.Name)
	p:SetAttribute("TerrainOrder", order)
	p:AddTag("TerrainProxy")
	return p
end

--------------------------------------------------------------------------------
-- Loot
--------------------------------------------------------------------------------
function Kit.addLoot(ctx: Ctx, position: Vector3, tier: number)
	local att = Instance.new("Attachment")
	ctx.lootCount += 1
	att.Name = "Loot" .. ctx.lootCount
	att.CFrame = CFrame.new(position)
	att:SetAttribute("Tier", tier)
	att.Parent = ctx.lootHolder
end
local addLoot = Kit.addLoot

function Kit.supplyBin(ctx: Ctx, position: Vector3, yaw: number, tier: number)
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
local supplyBin = Kit.supplyBin

--------------------------------------------------------------------------------
-- Small props
--------------------------------------------------------------------------------
function Kit.crate(ctx: Ctx, parent: Instance, cf: CFrame, s: number?)
	local size = s or 3.2
	block(ctx, parent, Vector3.new(size, size, size), cf * CFrame.new(0, size / 2, 0), tint(ctx, C.woodLight, 0.1), Enum.Material.WoodPlanks, "Crate")
	-- dark slats on two faces
	deco(ctx, parent, Vector3.new(size + 0.08, 0.35, size + 0.08), cf * CFrame.new(0, size * 0.5, 0), C.wood, Enum.Material.Wood, "Slat")
end

function Kit.barrel(ctx: Ctx, parent: Instance, cf: CFrame, color: Color3?)
	local c = color or pick(ctx, { C.rust, C.red, Color3.fromRGB(52, 86, 120), C.metal })
	cylinder(ctx, parent, 3.6, 2.4, cf * CFrame.new(0, 1.8, 0), tint(ctx, c, 0.08), Enum.Material.CorrodedMetal, true, "Barrel")
	for _, y in { 0.9, 2.7 } do
		cylinder(ctx, parent, 0.18, 2.5, cf * CFrame.new(0, y, 0), C.metalDark, Enum.Material.Metal, false, "Hoop")
	end
end

function Kit.tires(ctx: Ctx, parent: Instance, cf: CFrame, count: number)
	for i = 0, count - 1 do
		cylinder(ctx, parent, 0.9, 3.2, cf * CFrame.new(rr(ctx, -0.15, 0.15), 0.45 + i * 0.9, rr(ctx, -0.15, 0.15)), C.rubber, Enum.Material.Rubber, i == 0, "Tire")
	end
end

function Kit.pallet(ctx: Ctx, parent: Instance, cf: CFrame)
	block(ctx, parent, Vector3.new(4, 0.5, 4), cf * CFrame.new(0, 0.25, 0), tint(ctx, C.woodGrey, 0.1), Enum.Material.WoodPlanks, "Pallet")
end

-- Concrete road barrier: wide base, narrow top.
function Kit.jersey(ctx: Ctx, parent: Instance, cf: CFrame)
	local color = tint(ctx, C.concrete, 0.05)
	block(ctx, parent, Vector3.new(6, 1.2, 2), cf * CFrame.new(0, 0.6, 0), color, Enum.Material.Concrete, "Barrier")
	block(ctx, parent, Vector3.new(6, 1.6, 1), cf * CFrame.new(0, 2, 0), color, Enum.Material.Concrete, "Barrier")
end

function Kit.sandbags(ctx: Ctx, parent: Instance, cf: CFrame, length: number)
	local rows = 3
	for r = 0, rows - 1 do
		local inset = r * 0.25
		block(ctx, parent, Vector3.new(length - inset * 2, 1.05, 2.2 - inset), cf * CFrame.new(0, 0.55 + r * 1.02, 0), tint(ctx, C.dry, 0.06), Enum.Material.Fabric, "Sandbags")
	end
end

-- A wrecked car: rusty body, cabin with dark glass, flat tires.
function Kit.wreck(ctx: Ctx, parent: Instance, cf: CFrame)
	local body = tint(ctx, pick(ctx, { C.rust, Color3.fromRGB(110, 120, 126), Color3.fromRGB(150, 140, 116), Color3.fromRGB(96, 70, 58) }), 0.08)
	block(ctx, parent, Vector3.new(6, 2.2, 13), cf * CFrame.new(0, 1.7, 0), body, Enum.Material.CorrodedMetal, "Car")
	block(ctx, parent, Vector3.new(5.6, 2.1, 6.4), cf * CFrame.new(0, 3.85, 0.6), body, Enum.Material.CorrodedMetal, "Cabin")
	deco(ctx, parent, Vector3.new(5.7, 1.5, 6), cf * CFrame.new(0, 3.9, 0.6), C.glass, Enum.Material.Glass, "Windows")
	for _, x in { -2.8, 2.8 } do
		for _, z in { -4, 4 } do
			cylinder(ctx, parent, 1.2, 2.6, cf * CFrame.new(x, 1.1, z) * CFrame.Angles(0, 0, math.rad(90)), C.rubber, Enum.Material.Rubber, false, "Wheel")
		end
	end
end

function Kit.lamp(ctx: Ctx, parent: Instance, base: Vector3, facing: Vector3)
	local h = 15
	cylinder(ctx, parent, h, 0.6, CFrame.new(base + Vector3.new(0, h / 2, 0)), C.metalDark, Enum.Material.Metal, true, "LampPost")
	local arm = CFrame.lookAt(base + Vector3.new(0, h, 0), base + Vector3.new(0, h, 0) + facing)
	deco(ctx, parent, Vector3.new(0.4, 0.4, 3.4), arm * CFrame.new(0, 0, -1.6), C.metalDark, Enum.Material.Metal, "LampArm")
	deco(ctx, parent, Vector3.new(1.1, 0.5, 1.8), arm * CFrame.new(0, -0.25, -3.2), Color3.fromRGB(255, 236, 200), Enum.Material.SmoothPlastic, "LampHead")
end

--------------------------------------------------------------------------------
-- Walls and buildings
--------------------------------------------------------------------------------
export type Opening = { width: number, height: number, bottom: number }

-- A wall in the building's local space. `center` is the wall's center,
-- `alongX` says whether its length runs along local X (else local Z).
function Kit.wall(ctx: Ctx, parent: Instance, origin: CFrame, center: Vector3, length: number, height: number, alongX: boolean, opening: Opening?, color: Color3, material: Enum.Material, thickness: number?)
	local t = thickness or 1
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
local wall = Kit.wall

export type Style = {
	wall: Enum.Material,
	colors: { Color3 },
	trim: Color3,
	trimMaterial: Enum.Material,
	plinth: Color3?,
	floor: Enum.Material,
	floorColor: Color3,
	roof: "flat" | "gable",
	roofMaterial: Enum.Material,
	roofColor: Color3,
	parapet: boolean,
	shutters: boolean,
	columns: boolean,
	clutter: boolean,
	thickness: number,
}

local STYLES: { [string]: Style } = {
	plaster = {
		wall = Enum.Material.Plaster,
		colors = {
			Color3.fromRGB(214, 198, 170),
			Color3.fromRGB(198, 160, 124),
			Color3.fromRGB(222, 212, 192),
			Color3.fromRGB(184, 134, 104),
			Color3.fromRGB(206, 182, 140),
		},
		trim = Color3.fromRGB(232, 226, 212),
		trimMaterial = Enum.Material.Plaster,
		plinth = Color3.fromRGB(120, 108, 96),
		floor = Enum.Material.WoodPlanks,
		floorColor = Color3.fromRGB(122, 92, 66),
		roof = "gable",
		roofMaterial = Enum.Material.ClayRoofTiles,
		roofColor = C.roofClay,
		parapet = false,
		shutters = true,
		columns = false,
		clutter = false,
		thickness = 1,
	},
	concrete = {
		wall = Enum.Material.Concrete,
		colors = {
			Color3.fromRGB(176, 170, 158),
			Color3.fromRGB(150, 146, 138),
			Color3.fromRGB(190, 180, 160),
			Color3.fromRGB(132, 136, 136),
		},
		trim = Color3.fromRGB(110, 108, 104),
		trimMaterial = Enum.Material.Concrete,
		plinth = Color3.fromRGB(96, 94, 90),
		floor = Enum.Material.Concrete,
		floorColor = C.concreteDark,
		roof = "flat",
		roofMaterial = Enum.Material.Concrete,
		roofColor = C.concreteDark,
		parapet = true,
		shutters = false,
		columns = false,
		clutter = true,
		thickness = 1,
	},
	brick = {
		wall = Enum.Material.Brick,
		colors = {
			Color3.fromRGB(150, 84, 64),
			Color3.fromRGB(128, 76, 60),
			Color3.fromRGB(166, 110, 84),
		},
		trim = Color3.fromRGB(196, 188, 172),
		trimMaterial = Enum.Material.Concrete,
		plinth = Color3.fromRGB(96, 90, 84),
		floor = Enum.Material.Concrete,
		floorColor = C.concreteDark,
		roof = "flat",
		roofMaterial = Enum.Material.Concrete,
		roofColor = C.concreteDark,
		parapet = true,
		shutters = false,
		columns = false,
		clutter = true,
		thickness = 1,
	},
	metal = {
		wall = Enum.Material.CorrodedMetal,
		colors = {
			Color3.fromRGB(120, 92, 74),
			Color3.fromRGB(96, 104, 110),
			Color3.fromRGB(110, 118, 98),
			Color3.fromRGB(140, 120, 96),
		},
		trim = C.metalDark,
		trimMaterial = Enum.Material.Metal,
		plinth = Color3.fromRGB(110, 106, 100),
		floor = Enum.Material.Concrete,
		floorColor = C.concreteDark,
		roof = "flat",
		roofMaterial = Enum.Material.CorrodedMetal,
		roofColor = C.metalDark,
		parapet = false,
		shutters = false,
		columns = true,
		clutter = true,
		thickness = 0.8,
	},
	wood = {
		wall = Enum.Material.WoodPlanks,
		colors = {
			Color3.fromRGB(140, 118, 92),
			Color3.fromRGB(122, 104, 86),
			Color3.fromRGB(150, 122, 88),
		},
		trim = Color3.fromRGB(96, 72, 52),
		trimMaterial = Enum.Material.Wood,
		plinth = Color3.fromRGB(104, 98, 90),
		floor = Enum.Material.WoodPlanks,
		floorColor = Color3.fromRGB(110, 84, 60),
		roof = "gable",
		roofMaterial = Enum.Material.CorrodedMetal,
		roofColor = Color3.fromRGB(110, 96, 86),
		parapet = false,
		shutters = false,
		columns = false,
		clutter = false,
		thickness = 0.8,
	},
	lab = {
		wall = Enum.Material.Plaster,
		colors = { Color3.fromRGB(224, 226, 226), Color3.fromRGB(206, 210, 212) },
		trim = Color3.fromRGB(70, 76, 84),
		trimMaterial = Enum.Material.Metal,
		plinth = Color3.fromRGB(90, 94, 100),
		floor = Enum.Material.CeramicTiles,
		floorColor = Color3.fromRGB(196, 198, 200),
		roof = "flat",
		roofMaterial = Enum.Material.Concrete,
		roofColor = Color3.fromRGB(150, 152, 156),
		parapet = true,
		shutters = false,
		columns = false,
		clutter = true,
		thickness = 1,
	},
	bunker = {
		wall = Enum.Material.Concrete,
		colors = { Color3.fromRGB(118, 124, 108), Color3.fromRGB(130, 128, 116), Color3.fromRGB(104, 110, 100) },
		trim = Color3.fromRGB(84, 88, 80),
		trimMaterial = Enum.Material.Concrete,
		plinth = nil,
		floor = Enum.Material.Concrete,
		floorColor = C.concreteDark,
		roof = "flat",
		roofMaterial = Enum.Material.Concrete,
		roofColor = Color3.fromRGB(96, 100, 92),
		parapet = false,
		shutters = false,
		columns = false,
		clutter = false,
		thickness = 1.6,
	},
}
Kit.STYLES = STYLES

local function styleFor(name: string?, material: Enum.Material?): Style
	if name and STYLES[name] then
		return STYLES[name]
	end
	if material == Enum.Material.CorrodedMetal or material == Enum.Material.Metal then
		return STYLES.metal
	elseif material == Enum.Material.WoodPlanks or material == Enum.Material.Wood then
		return STYLES.wood
	elseif material == Enum.Material.SmoothPlastic then
		return STYLES.lab
	elseif material == Enum.Material.Brick then
		return STYLES.brick
	end
	return STYLES.concrete
end

export type BuildingOpts = {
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
	trim: Color3?, -- neon accent band under the roof
	style: string?, -- plaster | concrete | brick | metal | wood | lab | bunker
	roof: string?, -- "flat" | "gable" (default from the style)
	porch: boolean?,
	awning: Color3?,
	sign: string?,
	chimney: boolean?,
	props: boolean?, -- crates and clutter inside (default true)
}

local DOOR: Opening = { width = 6, height = 8, bottom = 0 }
local WINDOW: Opening = { width = 5, height = 3.5, bottom = 3.5 }
Kit.DOOR = DOOR
Kit.WINDOW = WINDOW

type WallSpec = { side: string, center: Vector3, length: number, alongX: boolean, normal: Vector3 }

-- Frame around an opening: sill, lintel, jambs; shutters on request.
local function frameOpening(ctx: Ctx, model: Model, origin: CFrame, w: WallSpec, opening: Opening, floorY: number, style: Style, isDoor: boolean)
	local trim = style.trim
	local mat = style.trimMaterial
	local n = w.normal
	local function at(along: number, y: number, out: number): CFrame
		local p = Vector3.new(w.center.X, floorY + y, w.center.Z) + n * out + (if w.alongX then Vector3.new(along, 0, 0) else Vector3.new(0, 0, along))
		return origin * CFrame.new(p) * (if w.alongX then CFrame.identity else CFrame.Angles(0, math.rad(90), 0))
	end
	local half = opening.width / 2
	local top = opening.bottom + opening.height
	-- lintel
	deco(ctx, model, Vector3.new(opening.width + 1, 0.55, 0.5), at(0, top + 0.27, 0.6), trim, mat, "Lintel")
	-- jambs
	for _, s in { -1, 1 } do
		deco(ctx, model, Vector3.new(0.35, opening.height, 0.3), at(s * (half + 0.17), opening.bottom + opening.height / 2, 0.55), trim, mat, "Jamb")
	end
	if isDoor then
		-- a step in front of the door
		block(ctx, model, Vector3.new(opening.width + 1.5, 0.4, 2.2), at(0, -0.3, 1.6), style.plinth or C.concreteDark, Enum.Material.Concrete, "Step")
	else
		-- sill that sticks out
		deco(ctx, model, Vector3.new(opening.width + 0.9, 0.3, 0.8), at(0, opening.bottom - 0.15, 0.7), trim, mat, "Sill")
		if style.shutters then
			for _, s in { -1, 1 } do
				deco(ctx, model, Vector3.new(1.7, opening.height, 0.2), at(s * (half + 1.3), opening.bottom + opening.height / 2, 0.6), Color3.fromRGB(78, 96, 84), Enum.Material.WoodPlanks, "Shutter")
			end
		end
	end
end

-- Air conditioner, vent pipes and a roof hatch.
local function roofClutter(ctx: Ctx, model: Model, origin: CFrame, w: number, d: number, roofTop: number)
	local n = math.floor(rr(ctx, 1, 3.99))
	for _ = 1, n do
		local x = rr(ctx, -w / 2 + 3, w / 2 - 3)
		local z = rr(ctx, -d / 2 + 3, d / 2 - 3)
		local cf = origin * CFrame.new(x, roofTop + 1, z) * CFrame.Angles(0, pick(ctx, { 0, math.pi / 2 }), 0)
		block(ctx, model, Vector3.new(3.6, 2, 2.6), cf, tint(ctx, Color3.fromRGB(176, 178, 176), 0.05), Enum.Material.Metal, "AC")
		cylinder(ctx, model, 0.2, 1.9, cf * CFrame.new(0, 1.05, 0), C.metalDark, Enum.Material.Metal, false, "Fan")
	end
	for _ = 1, 2 do
		local x = rr(ctx, -w / 2 + 2, w / 2 - 2)
		local z = rr(ctx, -d / 2 + 2, d / 2 - 2)
		cylinder(ctx, model, 2.4, 0.7, origin * CFrame.new(x, roofTop + 1.2, z), C.metal, Enum.Material.Metal, false, "Vent")
	end
	block(ctx, model, Vector3.new(3, 1.2, 3), origin * CFrame.new(rr(ctx, -w / 4, w / 4), roofTop + 0.6, rr(ctx, -d / 4, d / 4)), C.concreteDark, Enum.Material.Concrete, "Hatch")
end

-- Two sloped roof planes and the gable ends, ridge along local X.
local function gableRoof(ctx: Ctx, model: Model, origin: CFrame, w: number, d: number, top: number, style: Style, color: Color3, wallColor: Color3)
	local overhang = 1.4
	local pitch = math.rad(27)
	local halfD = d / 2 + overhang
	local rise = (d / 2) * math.tan(pitch)
	local slope = halfD / math.cos(pitch)
	for _, s in { -1, 1 } do
		-- each plane is centered halfway between the eave and the ridge
		local cf = origin
			* CFrame.new(0, top + rise / 2, s * d / 4)
			* CFrame.Angles(s * pitch, 0, 0)
		block(ctx, model, Vector3.new(w + overhang * 2, 0.6, slope), cf * CFrame.new(0, 0.3, s * overhang / 2), color, style.roofMaterial, "Roof")
	end
	-- ridge cap
	deco(ctx, model, Vector3.new(w + overhang * 2 + 0.2, 0.5, 0.9), origin * CFrame.new(0, top + rise + 0.45, 0), tint(ctx, color, 0.1), style.roofMaterial, "Ridge")
	-- gable triangles at both ends (two wedges each)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			-- a wedge is tallest at its +Z end: point that end at the ridge
			local cf = origin * CFrame.new(sx * (w / 2 - 0.5), top + rise / 2, sz * d / 4) * CFrame.Angles(0, if sz > 0 then math.pi else 0, 0)
			wedge(ctx, model, {
				name = "Gable",
				size = Vector3.new(1, rise, d / 2),
				cframe = cf,
				color = wallColor,
				material = style.wall,
			})
		end
	end
	-- a solid ceiling so the attic can't be entered
	block(ctx, model, Vector3.new(w, 0.6, d), origin * CFrame.new(0, top + 0.3, 0), style.floorColor, style.floor, "Ceiling")
end

-- Box building with split-level upper floors (the upper slab covers the back
-- of the room; a ramp climbs to it from the front), plus the details that
-- keep it from reading as a box: plinth, corner trims, framed openings,
-- floor bands, a roof with parapet or gable, drainpipe and roof clutter.
function Kit.building(ctx: Ctx, parent: Instance, name: string, origin: CFrame, w: number, d: number, o: BuildingOpts): Model
	local model = Instance.new("Model")
	model.Name = name
	local style = styleFor(o.style, o.material)
	local floors = o.floors or 1
	local H = o.storyH or 11
	local color = o.color or tint(ctx, pick(ctx, style.colors), 0.04)
	local material = o.material or style.wall
	local roofKind = o.roof or style.roof
	local t = style.thickness
	local doors: { [string]: boolean } = {}
	for _, side in o.doors or { "S" } do
		doors[side] = true
	end
	local doorOpening: Opening = { width = o.doorWidth or DOOR.width, height = math.min(H - 2, 8.5), bottom = 0 }

	-- ground slab
	block(ctx, model, Vector3.new(w, 1, d), origin * CFrame.new(0, 0, 0), style.floorColor, style.floor, "Floor")

	local walls: { WallSpec } = {
		{ side = "N", center = Vector3.new(0, 0, -d / 2), length = w, alongX = true, normal = Vector3.new(0, 0, -1) },
		{ side = "S", center = Vector3.new(0, 0, d / 2), length = w, alongX = true, normal = Vector3.new(0, 0, 1) },
		{ side = "E", center = Vector3.new(w / 2, 0, 0), length = d - 2, alongX = false, normal = Vector3.new(1, 0, 0) },
		{ side = "W", center = Vector3.new(-w / 2, 0, 0), length = d - 2, alongX = false, normal = Vector3.new(-1, 0, 0) },
	}

	for f = 0, floors - 1 do
		local y = f * H + H / 2 + 0.5
		local floorY = f * H + 0.5
		local isGround = f == 0
		for _, spec in walls do
			local opening: Opening? = nil
			local isDoor = false
			if isGround and doors[spec.side] then
				opening = doorOpening
				isDoor = true
			elseif o.windows ~= false and (not isGround or o.windows) then
				opening = WINDOW
			end
			wall(ctx, model, origin, spec.center + Vector3.new(0, y, 0), spec.length, H, spec.alongX, opening, color, material, t)
			if opening then
				frameOpening(ctx, model, origin, spec, opening, floorY, style, isDoor)
			end
		end
		-- band where the floors meet, seen from outside
		if f > 0 then
			for _, spec in walls do
				local len = spec.length + (if spec.alongX then 1.2 else 0)
				local size = if spec.alongX then Vector3.new(len, 0.7, 0.4) else Vector3.new(0.4, 0.7, len)
				deco(ctx, model, size, origin * CFrame.new(spec.center + Vector3.new(0, floorY, 0) + spec.normal * (t / 2 + 0.15)), style.trim, style.trimMaterial, "Band")
			end
		end
	end

	-- plinth along the bottom (split around ground floor doors)
	if style.plinth then
		for _, spec in walls do
			local h = 1.3
			local out = t / 2 + 0.15
			local function seg(from: number, to: number)
				local len = to - from
				if len <= 0.1 then
					return
				end
				local mid = (from + to) / 2
				local pos = spec.center + Vector3.new(0, 0.5 + h / 2, 0) + spec.normal * out + (if spec.alongX then Vector3.new(mid, 0, 0) else Vector3.new(0, 0, mid))
				local size = if spec.alongX then Vector3.new(len, h, 0.35) else Vector3.new(0.35, h, len)
				deco(ctx, model, size, origin * CFrame.new(pos), style.plinth :: Color3, Enum.Material.Concrete, "Plinth")
			end
			local half = spec.length / 2
			if doors[spec.side] then
				seg(-half, -doorOpening.width / 2 - 0.4)
				seg(doorOpening.width / 2 + 0.4, half)
			else
				seg(-half, half)
			end
		end
	end

	-- corner trims (or steel columns on metal sheds)
	local totalH = floors * H
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local cf = origin * CFrame.new(sx * (w / 2 + 0.1), 0.5 + totalH / 2, sz * (d / 2 + 0.1))
			if style.columns then
				block(ctx, model, Vector3.new(1.2, totalH, 1.2), cf, C.metalDark, Enum.Material.Metal, "Column")
			else
				deco(ctx, model, Vector3.new(1.3, totalH, 1.3), cf, style.trim, style.trimMaterial, "Corner")
			end
		end
	end
	if style.columns then
		-- girts across the long walls
		for _, sz in { -1, 1 } do
			for _, yy in { H * 0.45, totalH - 0.6 } do
				deco(ctx, model, Vector3.new(w, 0.5, 0.4), origin * CFrame.new(0, 0.5 + yy, sz * (d / 2 + t / 2 + 0.2)), C.metalDark, Enum.Material.Metal, "Girt")
			end
		end
	end

	-- upper floors: split level + ramp
	local backDepth = d * 0.55
	for f = 1, floors - 1 do
		local slabY = f * H + 0.5
		local slabZ = d / 2 - backDepth / 2
		block(ctx, model, Vector3.new(w - 2, 1, backDepth), origin * CFrame.new(0, slabY, slabZ), style.floorColor, style.floor, "Upper")
		-- railing along the open edge
		deco(ctx, model, Vector3.new(w - 9, 0.25, 0.25), origin * CFrame.new(0, slabY + 3.2, slabZ - backDepth / 2 + 0.2), C.metalDark, Enum.Material.Metal, "Rail")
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
	local roofColor = o.roofColor or style.roofColor
	if roofKind == "gable" then
		gableRoof(ctx, model, origin, w, d, roofY, style, roofColor, color)
		if o.chimney then
			block(ctx, model, Vector3.new(2.4, 7, 2.4), origin * CFrame.new(w / 2 - 4, roofY + 3.5, -d / 4), Color3.fromRGB(120, 82, 66), Enum.Material.Brick, "Chimney")
		end
	else
		block(ctx, model, Vector3.new(w + 1, 1, d + 1), origin * CFrame.new(0, roofY, 0), roofColor, style.roofMaterial, "Roof")
		if style.parapet then
			local ph = 1.8
			for _, spec in walls do
				local len = spec.length + (if spec.alongX then 1 else 0)
				local size = if spec.alongX then Vector3.new(len, ph, 0.7) else Vector3.new(0.7, ph, len)
				block(ctx, model, size, origin * CFrame.new(spec.center + Vector3.new(0, roofY + 0.5 + ph / 2, 0) + spec.normal * 0.15), color, material, "Parapet")
				local cap = if spec.alongX then Vector3.new(len + 0.3, 0.3, 1.1) else Vector3.new(1.1, 0.3, len + 0.3)
				deco(ctx, model, cap, origin * CFrame.new(spec.center + Vector3.new(0, roofY + 0.5 + ph + 0.15, 0) + spec.normal * 0.15), style.trim, style.trimMaterial, "Coping")
			end
		else
			-- simple eave trim
			deco(ctx, model, Vector3.new(w + 1.6, 0.5, d + 1.6), origin * CFrame.new(0, roofY + 0.35, 0), style.trim, style.trimMaterial, "Eave")
		end
		if style.clutter then
			roofClutter(ctx, model, origin, w, d, roofY + 0.5)
		end
	end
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

	-- drainpipe down one corner
	cylinder(ctx, model, totalH, 0.45, origin * CFrame.new(w / 2 + 0.6, 0.5 + totalH / 2, d / 2 - 1.2), C.metal, Enum.Material.Metal, false, "Drainpipe")

	-- porch: posts and a lean-to roof over the front door
	if o.porch then
		local pd = 6
		local ph = math.min(H - 1, 9)
		for _, sx in { -1, 1 } do
			cylinder(ctx, model, ph, 0.6, origin * CFrame.new(sx * (w / 2 - 1.5), 0.5 + ph / 2, d / 2 + pd - 0.4), C.woodLight, Enum.Material.Wood, true, "Post")
		end
		block(ctx, model, Vector3.new(w, 0.5, pd), origin * CFrame.new(0, 0.25, d / 2 + pd / 2), tint(ctx, C.woodLight, 0.08), Enum.Material.WoodPlanks, "Deck")
		deco(ctx, model, Vector3.new(w + 1, 0.4, pd + 1), origin * CFrame.new(0, 0.5 + ph + 0.2, d / 2 + pd / 2) * CFrame.Angles(math.rad(-8), 0, 0), o.roofColor or C.roofSlate, Enum.Material.CorrodedMetal, "PorchRoof")
	end

	-- awning over the front door
	if o.awning then
		deco(ctx, model, Vector3.new(math.min(w - 2, 14), 0.3, 4), origin * CFrame.new(0, 0.5 + math.min(H - 1.5, 9.5), d / 2 + 2) * CFrame.Angles(math.rad(-18), 0, 0), o.awning, Enum.Material.Fabric, "Awning")
	end

	-- sign board on the front wall
	if o.sign then
		local board = block(ctx, model, Vector3.new(math.min(w - 4, 16), 2.6, 0.4), origin * CFrame.new(0, 0.5 + math.min(H, 10.5) + 1.4, d / 2 + t / 2 + 0.25), Color3.fromRGB(42, 44, 48), Enum.Material.Metal, "Sign")
		local gui = Instance.new("SurfaceGui")
		gui.Face = Enum.NormalId.Back
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 24
		gui.LightInfluence = 1
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.Text = o.sign
		label.TextScaled = true
		label.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Heavy)
		label.TextColor3 = Color3.fromRGB(236, 216, 170)
		label.Parent = gui
		gui.Parent = board
	end

	-- some cover inside the ground floor
	if o.props ~= false and w >= 14 and d >= 12 then
		local count = math.floor(rr(ctx, 1, 3.99))
		for i = 1, count do
			local sx = if i % 2 == 0 then 1 else -1
			local cf = origin * CFrame.new(sx * (w / 2 - 3), 0.5, -d / 2 + 3 + (i - 1) * 3.6) * CFrame.Angles(0, rr(ctx, -0.3, 0.3), 0)
			Kit.crate(ctx, model, cf, rr(ctx, 2.6, 3.4))
		end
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
	local p = origin.Position
	Kit.reserve(ctx, p.X, p.Z, math.sqrt(w * w + d * d) / 2 + 4)
	model.Parent = parent
	return model
end

-- Shipping container, open at one end, with its steel frame and door bars.
function Kit.container(ctx: Ctx, parent: Instance, cf: CFrame, color: Color3, tier: number, withLoot: boolean): Model
	local model = Instance.new("Model")
	model.Name = "Container"
	local W, Hh, L = 8, 8.5, 20
	local c = tint(ctx, color, 0.06)
	block(ctx, model, Vector3.new(W, 0.6, L), cf * CFrame.new(0, 0.3, 0), c, Enum.Material.CorrodedMetal, "Floor")
	block(ctx, model, Vector3.new(W, 0.6, L), cf * CFrame.new(0, Hh - 0.3, 0), c, Enum.Material.CorrodedMetal, "Roof")
	block(ctx, model, Vector3.new(0.6, Hh, L), cf * CFrame.new(-W / 2 + 0.3, Hh / 2, 0), c, Enum.Material.CorrodedMetal, "Side")
	block(ctx, model, Vector3.new(0.6, Hh, L), cf * CFrame.new(W / 2 - 0.3, Hh / 2, 0), c, Enum.Material.CorrodedMetal, "Side")
	block(ctx, model, Vector3.new(W, Hh, 0.6), cf * CFrame.new(0, Hh / 2, L / 2 - 0.3), c, Enum.Material.CorrodedMetal, "Back")
	local frame = Color3.new(c.R * 0.7, c.G * 0.7, c.B * 0.7)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			deco(ctx, model, Vector3.new(0.8, Hh, 0.8), cf * CFrame.new(sx * (W / 2 - 0.1), Hh / 2, sz * (L / 2 - 0.1)), frame, Enum.Material.Metal, "Post")
		end
		deco(ctx, model, Vector3.new(0.7, 0.7, L), cf * CFrame.new(sx * (W / 2 - 0.05), Hh - 0.2, 0), frame, Enum.Material.Metal, "Rail")
	end
	-- the open end: door leaves swung flat against the sides
	for _, sx in { -1, 1 } do
		deco(ctx, model, Vector3.new(0.3, Hh - 0.8, W / 2), cf * CFrame.new(sx * (W / 2 + 0.2), Hh / 2, -L / 2 - W / 4), c, Enum.Material.CorrodedMetal, "DoorLeaf")
	end
	if withLoot then
		addLoot(ctx, (cf * CFrame.new(0, 2, 2)).Position, tier)
	end
	model.Parent = parent
	return model
end

-- A thin rope between two points (also used for zipline cables).
function Kit.rope(ctx: Ctx, parent: Instance, a: Vector3, b: Vector3, thickness: number, color: Color3): Part
	return rod(ctx, parent, a, b, thickness, color, Enum.Material.Metal, false, "Cable")
end

function Kit.zipline(ctx: Ctx, a: Vector3, b: Vector3)
	local model = Instance.new("Model")
	model.Name = "Zipline"
	local cable = Kit.rope(ctx, model, a, b, 0.35, C.metalDark)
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

Kit.folderOf = folder

return Kit
