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

local Kit = require(script.Parent.Kit)
local Nature = require(script.Parent.Nature)
local Structures = require(script.Parent.Structures)

type Ctx = Kit.Ctx

local HALF = MapLayout.HALF_SIZE
local C = Kit.C
local CONTAINER_COLORS = Kit.CONTAINER_COLORS
local rr, pick, tint = Kit.rr, Kit.pick, Kit.tint
local folder = Kit.folder
local part, block, deco, cylinder = Kit.part, Kit.block, Kit.deco, Kit.cylinder
local ramp, addLoot, supplyBin = Kit.ramp, Kit.addLoot, Kit.supplyBin
local building, container, zipline, sandbags = Kit.building, Kit.container, Kit.zipline, Kit.sandbags

local function rock(ctx: Ctx, parent: Instance, x: number, z: number, y: number, scale: number)
	Nature.boulder(ctx, parent, Vector3.new(x, y, z), scale * 0.8)
end

local function buildOutskirtLoot(ctx: Ctx)
	-- Scattered loot and bins between POIs, near rocks and trees.
	local placed = 0
	local bins = 0
	local attempts = 0
	while (placed < 70 or bins < 14) and attempts < 2000 do
		attempts += 1
		local x = rr(ctx, -HALF + 60, HALF - 60)
		local z = rr(ctx, -HALF + 60, Nature.SEA_EDGE - 40)
		local poi, dist = MapLayout.nearestPOI(x, z)
		local onMesa = false
		for _, mesa in MapLayout.MESAS do
			if math.abs(x - mesa.x) < mesa.sizeX / 2 + 70 and math.abs(z - mesa.z) < mesa.sizeZ / 2 + 70 then
				onMesa = true
			end
		end
		if dist > poi.radius + 40 and not onMesa and Kit.isFree(ctx, x, z, 3) then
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

-- Same spot at ground level, for props that sit on the ground.
local function onGround(poi: MapLayout.POI, dx: number, dz: number, yaw: number?): CFrame
	return CFrame.new(poi.x + dx, poi.elevation, poi.z + dz) * CFrame.Angles(0, yaw or 0, 0)
end

builders.spire = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	-- Central hall
	building(ctx, f, "Hall", at(poi, 0, 30), 40, 30, {
		floors = 2,
		storyH = 12,
		doors = { "N", "S", "E", "W" },
		windows = true,
		style = "concrete",
		color = C.white,
		trim = C.orange,
		tier = 3,
		loot = 3,
		bin = true,
	})
	-- annexes on either side of the pylon
	for i, x in { -58, 58 } do
		building(ctx, f, "Annex" .. i, at(poi, x, -56, if x < 0 then math.pi / 2 else -math.pi / 2), 22, 16, {
			floors = 2,
			storyH = 10,
			doors = { "S", "N" },
			windows = true,
			style = "concrete",
			tier = 3,
			loot = 2,
		})
	end
	-- The spire itself: a tall pylon with a loot platform on top, reached by ziplines.
	local base = Vector3.new(poi.x, poi.elevation, poi.z - 40)
	local top = 70
	for _, offset in { Vector3.new(-6, 0, -6), Vector3.new(6, 0, -6), Vector3.new(-6, 0, 6), Vector3.new(6, 0, 6) } do
		block(ctx, f, Vector3.new(2.5, top, 2.5), CFrame.new(base + offset + Vector3.new(0, top / 2, 0)), C.metal, Enum.Material.Metal, "Pylon")
	end
	-- cross bracing between the legs
	for h = 10, top - 10, 12 do
		for _, pair in { { Vector3.new(-6, 0, -6), Vector3.new(6, 0, -6) }, { Vector3.new(-6, 0, 6), Vector3.new(6, 0, 6) }, { Vector3.new(-6, 0, -6), Vector3.new(-6, 0, 6) }, { Vector3.new(6, 0, -6), Vector3.new(6, 0, 6) } } do
			Kit.rod(ctx, f, base + pair[1] + Vector3.new(0, h, 0), base + pair[2] + Vector3.new(0, h + 10, 0), 0.5, C.metalDark, Enum.Material.Metal, false, "Brace")
		end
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
			style = "bunker",
			tier = 3,
			loot = 2,
			bin = i % 2 == 0,
		})
	end
	for i = 1, 6 do
		local a = i / 6 * math.pi * 2
		sandbags(ctx, f, onGround(poi, math.cos(a) * 60, math.sin(a) * 60, a), 10)
	end
	for _, o in { { -30, 70 }, { 30, 70 }, { 0, -100 } } do
		Kit.jersey(ctx, f, onGround(poi, o[1], o[2], rr(ctx, -0.4, 0.4)))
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
			style = "metal",
			roofColor = C.metalDark,
			tier = 2,
			loot = 3,
			bin = true,
		})
	end
	building(ctx, f, "Office", at(poi, 100, -64, -math.pi / 2), 24, 16, {
		floors = 2,
		storyH = 10,
		doors = { "S" },
		windows = true,
		style = "brick",
		sign = "FORGE WORKS",
		tier = 2,
		loot = 2,
	})
	-- container yard
	for row = 0, 1 do
		for col = 0, 4 do
			local cf = onGround(poi, -80 + col * 13, 60 + row * 26)
			container(ctx, f, cf, pick(ctx, CONTAINER_COLORS), 2, ctx.rand() < 0.5)
			if ctx.rand() < 0.4 then
				container(ctx, f, cf * CFrame.new(0, 8.5, 0), pick(ctx, CONTAINER_COLORS), 2, false)
			end
		end
	end
	-- smoke stack with a ladder and bands
	cylinder(ctx, f, 70, 9, onGround(poi, -20, 10) * CFrame.new(0, 35, 0), C.concreteDark, Enum.Material.Concrete, true, "Stack")
	for _, y in { 20, 40, 60 } do
		cylinder(ctx, f, 1, 9.6, onGround(poi, -20, 10) * CFrame.new(0, y, 0), C.rust, Enum.Material.CorrodedMetal, false, "StackBand")
	end
	Structures.fuelTank(ctx, f, onGround(poi, 110, 6, 0.1))
	Structures.fuelTank(ctx, f, onGround(poi, 110, 26, -0.05))
	Structures.waterTower(ctx, f, (onGround(poi, -112, -92)).Position)
	for _ = 1, 8 do
		Kit.barrel(ctx, f, onGround(poi, rr(ctx, -100, 100), rr(ctx, -20, 20)))
	end
	for _ = 1, 3 do
		Kit.pallet(ctx, f, onGround(poi, rr(ctx, -40, 40), rr(ctx, 10, 40), rr(ctx, 0, 3)))
	end
	for _ = 1, 6 do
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
		Kit.rod(ctx, f, base + Vector3.new(-8, h, -8), base + Vector3.new(8, h + 14, -8), 0.45, C.metalDark, Enum.Material.Metal, false, "Diagonal")
		Kit.rod(ctx, f, base + Vector3.new(8, h, 8), base + Vector3.new(-8, h + 14, 8), 0.45, C.metalDark, Enum.Material.Metal, false, "Diagonal")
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
		material = Enum.Material.Metal,
	})
	block(ctx, f, Vector3.new(3, 14, 3), CFrame.new(base + Vector3.new(50, 7, -40)), C.metal, Enum.Material.Metal, "DishPost")
	for i, o in { { -50, 30 }, { -40, -45 }, { 45, 45 }, { 60, -5 } } do
		building(ctx, f, "Hut" .. i, at(poi, o[1], o[2], (i % 2) * math.pi / 2), 16, 12, {
			floors = 1,
			storyH = 9,
			doors = { "S", "N" },
			windows = true,
			style = if i % 2 == 0 then "metal" else "concrete",
			tier = 2,
			loot = 2,
			bin = i == 3,
		})
	end
	building(ctx, f, "Control", at(poi, -82, -4, math.pi / 2), 26, 18, {
		floors = 2,
		storyH = 10,
		doors = { "S" },
		windows = true,
		style = "concrete",
		sign = "RELAY CONTROL",
		tier = 2,
		loot = 2,
	})
	Structures.fuelTank(ctx, f, onGround(poi, 20, 70, math.pi / 2))
	for _ = 1, 4 do
		Kit.barrel(ctx, f, onGround(poi, rr(ctx, 30, 40), rr(ctx, 56, 64)))
	end
end

builders.town = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	-- main street through the middle, buildings facing it
	block(ctx, f, Vector3.new(300, 0.3, 16), onGround(poi, 0, 0) * CFrame.new(0, 0.12, 0), tint(ctx, C.asphalt, 0.05), Enum.Material.Asphalt, "MainStreet")
	for _, z in { -9.5, 9.5 } do
		block(ctx, f, Vector3.new(300, 0.5, 3), onGround(poi, 0, z) * CFrame.new(0, 0.25, 0), C.concrete, Enum.Material.Pavement, "Sidewalk")
	end
	local signs = { "HARDWARE", "CANTINA", "POST OFFICE", "BARBER", "GENERAL STORE", "PHARMACY", "PAWN", "FEED & SEED" }
	local idx = 0
	for row = -1, 1, 2 do
		for col = -2, 1 do
			idx += 1
			local w = rr(ctx, 18, 24)
			local d = rr(ctx, 16, 20)
			local store = idx % 2 == 0
			building(ctx, f, (if store then "Store" else "House") .. idx, at(poi, col * 40 + 20, row * 34, if row < 0 then 0 else math.pi), w, d, {
				floors = if ctx.rand() < 0.6 then 2 else 1,
				storyH = 10,
				doors = { "S" },
				windows = true,
				style = if store then pick(ctx, { "brick", "plaster" }) else "plaster",
				roof = if store then "flat" else "gable",
				porch = not store,
				chimney = not store and ctx.rand() < 0.5,
				awning = if store then pick(ctx, { Color3.fromRGB(176, 60, 52), Color3.fromRGB(52, 96, 120), Color3.fromRGB(70, 110, 70) }) else nil,
				sign = if store then signs[idx] else nil,
				tier = poi.tier + (if idx % 3 == 0 then 1 else 0),
				loot = 2,
				bin = idx % 3 == 1,
			})
		end
	end
	building(ctx, f, "Apartments", at(poi, 125, -62, 0), 30, 18, {
		floors = 3,
		storyH = 10,
		doors = { "S" },
		windows = true,
		style = "concrete",
		tier = poi.tier + 1,
		loot = 2,
		bin = true,
	})
	Structures.waterTower(ctx, f, Vector3.new(poi.x - 118, 0, poi.z + 64))
	for i = -3, 3 do
		Kit.lamp(ctx, f, Vector3.new(poi.x + i * 40 + 10, 0, poi.z + 12), Vector3.new(0, 0, -1))
	end
	for _ = 1, 4 do
		Kit.wreck(ctx, f, onGround(poi, rr(ctx, -130, 130), rr(ctx, -5, 5), rr(ctx, -0.3, 0.3) + (if ctx.rand() < 0.5 then 0 else math.pi)) * CFrame.Angles(0, math.pi / 2, 0))
	end
	-- back yard fences
	for i = -3, 3 do
		block(ctx, f, Vector3.new(12, 3, 0.6), CFrame.new(poi.x + i * 14, 1.5, poi.z + 70), C.woodGrey, Enum.Material.WoodPlanks, "Fence")
	end
	for _ = 1, 5 do
		addLoot(ctx, Vector3.new(poi.x + rr(ctx, -120, 120), 1.5, poi.z + rr(ctx, -12, 12)), poi.tier)
	end
end

builders.labs = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	-- crater rim: terrain, broken by four gaps
	local rimR = 112
	local segments = 28
	for i = 0, segments - 1 do
		if i % 7 ~= 0 then
			local a = i / segments * math.pi * 2
			local h = 18 + rr(ctx, -4, 8)
			local cf = CFrame.new(poi.x + math.cos(a) * rimR, h / 2 - 2, poi.z + math.sin(a) * rimR) * CFrame.Angles(0, -a, 0)
			Kit.terrain(ctx, f, "block", cf, Vector3.new(16, h, 28), Enum.Material.Rock, 12, C.rock)
			-- an outer slope so the rim reads as a crater, not a wall
			Kit.terrain(ctx, f, "wedge", cf * CFrame.new(10, -h / 2 + h * 0.35, 0) * CFrame.Angles(0, math.rad(-90), 0), Vector3.new(28, h * 0.7, 14), Enum.Material.Ground, 13, C.dirt)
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
	block(ctx, f, Vector3.new(44, 1, 44), CFrame.new(poi.x, 0.5, poi.z), C.white, Enum.Material.Concrete, "ReactorPad")
	for i, o in { { -55, -40 }, { 55, -35 }, { 0, 62 } } do
		building(ctx, f, "Lab" .. i, at(poi, o[1], o[2], if i == 3 then math.pi else 0), 34, 24, {
			floors = 2,
			storyH = 11,
			doors = { "N", "S", "E" },
			windows = true,
			style = "lab",
			trim = C.cyan,
			tier = 3,
			loot = 3,
			bin = true,
		})
	end
	-- cooling tower and solar arrays
	cylinder(ctx, f, 34, 22, onGround(poi, -62, 62) * CFrame.new(0, 17, 0), Color3.fromRGB(190, 188, 182), Enum.Material.Concrete, true, "CoolingTower")
	for row = 0, 2 do
		for col = 0, 3 do
			local cf = onGround(poi, 40 + col * 7, 44 + row * 8) * CFrame.new(0, 2.6, 0) * CFrame.Angles(math.rad(-28), 0, 0)
			deco(ctx, f, Vector3.new(6, 0.2, 4), cf, Color3.fromRGB(34, 44, 62), Enum.Material.Glass, "SolarPanel")
			block(ctx, f, Vector3.new(0.4, 2.6, 0.4), onGround(poi, 40 + col * 7, 44 + row * 8) * CFrame.new(0, 1.3, 0), C.metal, Enum.Material.Metal, "PanelPost")
		end
	end
	for i = 1, 4 do
		local a = i / 4 * math.pi * 2 + 0.4
		addLoot(ctx, Vector3.new(poi.x + math.cos(a) * 30, 1.8, poi.z + math.sin(a) * 30), 3)
	end
end

builders.pumps = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	local tanks = { { -50, -30 }, { -50, 30 }, { 50, -30 }, { 50, 30 } }
	for _, o in tanks do
		local cf = onGround(poi, o[1], o[2])
		cylinder(ctx, f, 24, 26, cf * CFrame.new(0, 12, 0), tint(ctx, Color3.fromRGB(176, 166, 146), 0.05), Enum.Material.CorrodedMetal, true, "Tank")
		part(ctx, f, { name = "TankRoof", shape = Enum.PartType.Ball, size = Vector3.new(26, 5, 26), cframe = cf * CFrame.new(0, 24, 0), color = C.metal, material = Enum.Material.Metal })
		-- a spiral of ladder rungs is overkill: one straight ladder
		Kit.rod(ctx, f, (cf * CFrame.new(13.2, 0, 0)).Position, (cf * CFrame.new(13.2, 24, 0)).Position, 0.3, C.metalDark, Enum.Material.Metal, false, "Ladder")
	end
	-- pipes between tanks, on supports
	for _, spec in { { z = -30, y = 6 }, { z = 30, y = 16 } } do
		cylinder(ctx, f, 76, 3, onGround(poi, 0, spec.z) * CFrame.new(0, spec.y, 0) * CFrame.Angles(0, 0, math.rad(90)), C.metal, Enum.Material.Metal, true, "Pipe")
		for _, x in { -24, 0, 24 } do
			block(ctx, f, Vector3.new(1, spec.y - 1.5, 1), onGround(poi, x, spec.z) * CFrame.new(0, (spec.y - 1.5) / 2, 0), C.metalDark, Enum.Material.Metal, "PipeSupport")
		end
	end
	building(ctx, f, "Control", at(poi, 0, 0), 30, 22, {
		floors = 2,
		storyH = 11,
		doors = { "N", "S", "E", "W" },
		windows = true,
		style = "brick",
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
			style = "metal",
			tier = 2,
			loot = 2,
		})
	end
	building(ctx, f, "PumpHouse", at(poi, 0, 78, math.pi), 20, 14, {
		floors = 1,
		storyH = 10,
		doors = { "S", "E" },
		windows = true,
		style = "brick",
		sign = "PUMP 3",
		tier = 2,
		loot = 2,
	})
	for _, o in tanks do
		addLoot(ctx, (at(poi, o[1] * 1.3, o[2] * 1.5)).Position + Vector3.new(0, 1.5, 0), 2)
	end
end

local function lighthouse(ctx: Ctx, f: Instance, pos: Vector3)
	local h = 44
	for i = 0, 3 do
		local y = i * h / 4
		cylinder(ctx, f, h / 4, 10 - i * 0.6, CFrame.new(pos + Vector3.new(0, y + h / 8, 0)), if i % 2 == 0 then C.white else C.red, Enum.Material.Plaster, true, "Tower")
	end
	cylinder(ctx, f, 1, 13, CFrame.new(pos + Vector3.new(0, h + 0.5, 0)), C.metalDark, Enum.Material.Metal, true, "Gallery")
	cylinder(ctx, f, 5, 7, CFrame.new(pos + Vector3.new(0, h + 3.5, 0)), C.glass, Enum.Material.Glass, true, "Lantern")
	part(ctx, f, { name = "Light", shape = Enum.PartType.Ball, size = Vector3.new(3, 3, 3), cframe = CFrame.new(pos + Vector3.new(0, h + 3.5, 0)), color = Color3.fromRGB(255, 236, 180), material = Enum.Material.Neon, collide = false })
	part(ctx, f, { name = "Cap", shape = Enum.PartType.Ball, size = Vector3.new(8, 4, 8), cframe = CFrame.new(pos + Vector3.new(0, h + 6.5, 0)), color = C.red, material = Enum.Material.Metal })
	Kit.reserve(ctx, pos.X, pos.Z, 9)
end

builders.docks = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	-- concrete quay
	block(ctx, f, Vector3.new(240, 1, 150), CFrame.new(poi.x, 0.3, poi.z + 20), C.concreteDark, Enum.Material.Concrete, "Pad")
	-- bollards along the waterline
	for x = -110, 110, 22 do
		cylinder(ctx, f, 2, 1.4, CFrame.new(poi.x + x, 1.8, poi.z + 92), C.metalDark, Enum.Material.Metal, true, "Bollard")
	end
	-- container stacks
	for row = 0, 2 do
		for col = 0, 5 do
			if (row + col) % 3 ~= 0 then
				local cf = onGround(poi, -90 + col * 12, -20 + row * 28) * CFrame.new(0, 0.8, 0)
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
	for h = 12, craneH - 8, 14 do
		Kit.rod(ctx, f, craneBase + Vector3.new(-14, h, -6), craneBase + Vector3.new(14, h + 10, -6), 0.6, C.yellow, Enum.Material.Metal, false, "CraneBrace")
		Kit.rod(ctx, f, craneBase + Vector3.new(14, h, 6), craneBase + Vector3.new(-14, h + 10, 6), 0.6, C.yellow, Enum.Material.Metal, false, "CraneBrace")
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
		style = "concrete",
		sign = "HARBOR MASTER",
		tier = 2,
		loot = 2,
		bin = true,
	})
	building(ctx, f, "Warehouse", at(poi, -60, -88), 40, 24, {
		floors = 1,
		storyH = 12,
		doors = { "S", "N" },
		doorWidth = 10,
		windows = false,
		style = "metal",
		tier = 2,
		loot = 3,
	})
	building(ctx, f, "Dorms", at(poi, 118, -96, -math.pi / 2), 28, 16, {
		floors = 3,
		storyH = 10,
		doors = { "S" },
		windows = true,
		style = "concrete",
		tier = 2,
		loot = 2,
	})
	lighthouse(ctx, f, Vector3.new(poi.x + 150, 0, poi.z + 130))
end

builders.quarry = function(ctx: Ctx, f: Folder, poi: MapLayout.POI)
	-- terraced quarry walls forming a U open to the east
	for i = 0, 8 do
		local a = math.rad(70 + i * 27.5)
		local h = 28 + rr(ctx, 0, 14)
		local cf = CFrame.new(poi.x + math.cos(a) * 105, h / 2 - 2, poi.z + math.sin(a) * 105) * CFrame.Angles(0, -a, 0)
		Kit.terrain(ctx, f, "block", cf, Vector3.new(30, h, 40), Enum.Material.Sandstone, 12, C.sandstone)
		-- cut benches: lower and lighter steps on the inner face
		Kit.terrain(ctx, f, "block", cf * CFrame.new(-17, -h / 2 + h * 0.3, 0), Vector3.new(8, h * 0.6, 40), Enum.Material.Limestone, 13, C.limestone)
	end
	block(ctx, f, Vector3.new(170, 1, 150), CFrame.new(poi.x, 0.3, poi.z), C.sand, Enum.Material.Sand, "QuarryFloor")
	-- conveyor ramp to the top of the west cliff
	ramp(ctx, f, Vector3.new(poi.x + 10, 0.5, poi.z - 30), Vector3.new(-1, 0, 0), 60, 30, 6, C.metal, Enum.Material.DiamondPlate)
	for _ = 1, 9 do
		rock(ctx, f, poi.x + rr(ctx, -60, 60), poi.z + rr(ctx, -60, 60), 0, rr(ctx, 1.2, 2.5))
	end
	for i, o in { { -30, 40 }, { 20, -50 }, { 40, 30 } } do
		building(ctx, f, "Shed" .. i, at(poi, o[1], o[2], i * 0.9), 16, 12, {
			floors = 1,
			storyH = 9,
			doors = { "S", "E" },
			windows = true,
			style = "wood",
			tier = 1,
			loot = 2,
			bin = i == 2,
		})
	end
	building(ctx, f, "Crusher", at(poi, 52, -6, math.pi / 2), 18, 16, {
		floors = 2,
		storyH = 10,
		doors = { "S" },
		windows = false,
		style = "metal",
		tier = 1,
		loot = 2,
	})
	for _ = 1, 6 do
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
			style = "bunker",
			tier = 2,
			loot = 2,
			bin = i ~= 2,
		})
	end
	building(ctx, f, "Barracks", at(poi, -40, 30, math.pi / 2), 26, 12, {
		floors = 1,
		storyH = 9,
		doors = { "S", "N" },
		windows = true,
		style = "bunker",
		tier = 2,
		loot = 2,
	})
	-- watchtower
	local wt = Vector3.new(poi.x + 50, poi.elevation, poi.z + 45)
	for _, o in { Vector3.new(-5, 0, -5), Vector3.new(5, 0, -5), Vector3.new(-5, 0, 5), Vector3.new(5, 0, 5) } do
		block(ctx, f, Vector3.new(1.2, 22, 1.2), CFrame.new(wt + o + Vector3.new(0, 11, 0)), C.wood, Enum.Material.Wood, "Leg")
	end
	block(ctx, f, Vector3.new(13, 1, 13), CFrame.new(wt + Vector3.new(0, 22, 0)), C.wood, Enum.Material.WoodPlanks, "TowerDeck")
	for _, side in { -1, 1 } do
		deco(ctx, f, Vector3.new(13, 3, 0.4), CFrame.new(wt + Vector3.new(0, 24, side * 6.3)), C.woodGrey, Enum.Material.WoodPlanks, "TowerRail")
	end
	part(ctx, f, { name = "TowerRoof", size = Vector3.new(14, 0.6, 14), cframe = CFrame.new(wt + Vector3.new(0, 30, 0)), color = C.roofSlate, material = Enum.Material.CorrodedMetal })
	for _, o in { Vector3.new(-6, 0, -6), Vector3.new(6, 0, -6), Vector3.new(-6, 0, 6), Vector3.new(6, 0, 6) } do
		block(ctx, f, Vector3.new(0.6, 7.5, 0.6), CFrame.new(wt + o + Vector3.new(0, 26.2, 0)), C.wood, Enum.Material.Wood, "RoofPost")
	end
	ramp(ctx, f, wt + Vector3.new(-6.5 - 34, 0.5, -10), Vector3.new(1, 0, 0), 34, 21.5, 4, C.wood, Enum.Material.WoodPlanks)
	addLoot(ctx, wt + Vector3.new(0, 23.5, 0), 3)
	for i = 1, 8 do
		local a = i / 8 * math.pi * 2
		sandbags(ctx, f, onGround(poi, math.cos(a) * 62, math.sin(a) * 62, a + math.pi / 2), 12)
	end
	for i = 1, 3 do
		Kit.wreck(ctx, f, onGround(poi, 20 + i * 9, -52, 0.2))
	end
	for _ = 1, 4 do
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
	return Kit.newCtx(MapLayout.rng(seed), interactables, lootHolder)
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

	-- claim space first, so hills, rocks and plants stay out of the way
	for _, b in MapLayout.BEACONS do
		Kit.reserve(ctx, b.x, b.z, 16)
	end
	for _, t in MapLayout.JUMP_TOWERS do
		Kit.reserve(ctx, t.x, t.z, 14)
	end
	Structures.reserveRoads(ctx)

	Nature.buildLand(ctx, map)
	Structures.buildRoads(ctx, map)
	local structures = folder(map, "Structures")
	for _, poi in MapLayout.POIS do
		local builder = builders[poi.style]
		assert(builder, `no builder for style {poi.style}`)
		local f = folder(structures, poi.id)
		builder(ctx, f, poi)
	end
	Structures.buildSites(ctx, map)
	Nature.decorate(ctx, map)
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
