--!strict
-- Roads, power lines and the roadside places between POIs, plus building
-- types beyond the basic box: gas station, motel, barn and silo, checkpoint,
-- ruins, prefab camp, scrapyard, billboards, water towers, fuel tanks.

local MapLayout = require(script.Parent.MapLayout)
local Kit = require(script.Parent.Kit)
local Nature = require(script.Parent.Nature)

type Ctx = Kit.Ctx

local Structures = {}

local C = Kit.C
local rr, pick, tint = Kit.rr, Kit.pick, Kit.tint
local part, block, deco, cylinder = Kit.part, Kit.block, Kit.deco, Kit.cylinder
local M = Enum.Material

local ROAD_W = MapLayout.ROAD_WIDTH

--------------------------------------------------------------------------------
-- Text on a board
--------------------------------------------------------------------------------
local function label(board: BasePart, text: string, face: Enum.NormalId, color: Color3?)
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 20
	gui.LightInfluence = 1
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Text = text
	t.TextScaled = true
	t.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Heavy)
	t.TextColor3 = color or Color3.fromRGB(240, 232, 214)
	t.Parent = gui
	gui.Parent = board
end

-- Road sign: post and a green board with white text, readable both ways.
local function roadSign(ctx: Ctx, f: Instance, pos: Vector3, toward: Vector3, text: string)
	cylinder(ctx, f, 9, 0.35, CFrame.new(pos + Vector3.new(0, 4.5, 0)), C.metal, M.Metal, false, "SignPost")
	local board = part(ctx, f, {
		name = "RoadSign",
		size = Vector3.new(8, 2.4, 0.25),
		cframe = CFrame.lookAt(pos + Vector3.new(0, 8.2, 0), pos + Vector3.new(0, 8.2, 0) + toward),
		color = Color3.fromRGB(40, 92, 64),
		material = M.Metal,
		collide = false,
		query = false,
	})
	label(board, text, Enum.NormalId.Front)
	label(board, text, Enum.NormalId.Back)
end

--------------------------------------------------------------------------------
-- Roads
--------------------------------------------------------------------------------
-- Claims the road corridors before hills and plants are placed.
function Structures.reserveRoads(ctx: Ctx)
	for i = 1, #MapLayout.ROADS do
		local ax, az, bx, bz = MapLayout.roadEnds(i)
		Kit.reserveSegment(ctx, ax, az, bx, bz, ROAD_W / 2 + 6)
	end
	for _, site in MapLayout.SITES do
		local x, z = MapLayout.sitePosition(site)
		Kit.reserve(ctx, x, z, 72)
	end
end

local function endName(e: MapLayout.RoadEnd): string?
	if type(e) == "string" then
		local poi = MapLayout.getPOI(e)
		return if poi then poi.name else nil
	end
	-- mesa ramps: the spire (map center) or the hilltop outpost
	local poi = MapLayout.nearestPOI(e.x, e.z)
	return poi.name
end

local function powerLine(ctx: Ctx, f: Instance, a: Vector3, b: Vector3)
	local dir = (b - a).Unit
	local right = Vector3.new(-dir.Z, 0, dir.X)
	local len = (b - a).Magnitude
	local count = math.floor(len / 55)
	local tops: { { Vector3 } } = {}
	for i = 0, count do
		local p = a + dir * (i * len / math.max(count, 1)) + right * (ROAD_W / 2 + 7)
		if Kit.isFree(ctx, p.X, p.Z, 0) or i == 0 or i == count then
			local h = 22
			cylinder(ctx, f, h, 0.9, CFrame.new(p + Vector3.new(0, h / 2, 0)), Color3.fromRGB(92, 74, 58), M.Wood, true, "Pole")
			local arm = CFrame.lookAt(p + Vector3.new(0, h - 1.2, 0), p + Vector3.new(0, h - 1.2, 0) + right)
			deco(ctx, f, Vector3.new(0.5, 0.5, 7), arm, Color3.fromRGB(92, 74, 58), M.Wood, "CrossArm")
			table.insert(tops, {
				p + Vector3.new(0, h - 0.7, 0) + right * -3,
				p + Vector3.new(0, h - 0.7, 0),
				p + Vector3.new(0, h - 0.7, 0) + right * 3,
			})
		end
	end
	for i = 1, #tops - 1 do
		for k = 1, 3 do
			Kit.rod(ctx, f, tops[i][k], tops[i + 1][k], 0.12, Color3.fromRGB(30, 30, 32), M.Metal, false, "Wire")
		end
	end
end

function Structures.buildRoads(ctx: Ctx, map: Instance)
	local f = Kit.folder(map, "Roads")
	for i, road in MapLayout.ROADS do
		local ax, az, bx, bz = MapLayout.roadEnds(i)
		local a = Vector3.new(ax, 0, az)
		local b = Vector3.new(bx, 0, bz)
		local len = (b - a).Magnitude
		local cf = CFrame.lookAt((a + b) / 2, b)
		-- gravel shoulders as terrain, under the asphalt
		Kit.terrain(ctx, f, "block", cf * CFrame.new(0, -1.9, 0), Vector3.new(ROAD_W + 10, 4, len + 6), M.Ground, 35, C.dirt)
		part(ctx, f, {
			name = "Road",
			size = Vector3.new(ROAD_W, 0.3, len),
			cframe = cf * CFrame.new(0, 0.12, 0),
			color = tint(ctx, C.asphalt, 0.05),
			material = M.Asphalt,
		})
		for _, x in { -0.35, 0.35 } do
			deco(ctx, f, Vector3.new(0.3, 0.05, len - 2), cf * CFrame.new(x, 0.29, 0), C.lineYellow, M.SmoothPlastic, "Line")
		end
		for _, x in { -ROAD_W / 2 + 0.8, ROAD_W / 2 - 0.8 } do
			deco(ctx, f, Vector3.new(0.35, 0.05, len - 2), cf * CFrame.new(x, 0.29, 0), C.lineWhite, M.SmoothPlastic, "Line")
		end
		-- repaired patches
		for _ = 1, math.max(1, math.floor(len / 110)) do
			deco(ctx, f, Vector3.new(rr(ctx, 3, 8), 0.06, rr(ctx, 4, 12)), cf * CFrame.new(rr(ctx, -ROAD_W / 2 + 2, ROAD_W / 2 - 2), 0.29, rr(ctx, -len / 2 + 6, len / 2 - 6)), Color3.fromRGB(46, 46, 48), M.Asphalt, "Patch")
		end
		-- signs at both ends naming the other end
		local nameA, nameB = endName(road.a), endName(road.b)
		local dir = (b - a).Unit
		local side = Vector3.new(-dir.Z, 0, dir.X) * (ROAD_W / 2 + 3)
		if nameB then
			roadSign(ctx, f, a + dir * 14 + side, -dir, nameB)
		end
		if nameA then
			roadSign(ctx, f, b - dir * 14 - side, dir, nameA)
		end
		if i % 2 == 1 then
			powerLine(ctx, f, a + dir * 20, b - dir * 20)
		end
	end
end

--------------------------------------------------------------------------------
-- Building types
--------------------------------------------------------------------------------
-- Gas station: canopy over two pump islands, a shop behind, a price sign.
-- Local frame: the road side is -Z.
local function gasStation(ctx: Ctx, f: Instance, cf: CFrame)
	local model = Instance.new("Model")
	model.Name = "GasStation"
	for _, x in { -8, 8 } do
		for _, z in { -5, 5 } do
			cylinder(ctx, model, 9, 0.9, cf * CFrame.new(x, 4.5, z), C.white, M.Metal, true, "Pillar")
		end
	end
	block(ctx, model, Vector3.new(20, 1.2, 14), cf * CFrame.new(0, 9.6, 0), C.white, M.Metal, "Canopy")
	deco(ctx, model, Vector3.new(20.4, 1.3, 14.4), cf * CFrame.new(0, 9.2, 0), C.red, M.SmoothPlastic, "Fascia")
	for _, x in { -4, 4 } do
		block(ctx, model, Vector3.new(2.2, 0.5, 8), cf * CFrame.new(x, 0.25, 0), C.concrete, M.Concrete, "Island")
		for _, z in { -2.2, 2.2 } do
			block(ctx, model, Vector3.new(1.4, 4.2, 1.1), cf * CFrame.new(x, 2.6, z), tint(ctx, Color3.fromRGB(196, 198, 196), 0.04), M.Metal, "Pump")
			deco(ctx, model, Vector3.new(1.2, 0.9, 0.1), cf * CFrame.new(x, 3.6, z - 0.6), Color3.fromRGB(30, 36, 40), M.Glass, "Screen")
		end
	end
	Kit.building(ctx, model, "Shop", cf * CFrame.new(0, 0, 19), 22, 14, {
		style = "concrete",
		doors = { "N" },
		windows = true,
		tier = 1,
		loot = 2,
		bin = true,
		sign = "FUEL  ·  FOOD",
	})
	-- price sign by the road
	local signPos = (cf * CFrame.new(13, 0, -9)).Position
	cylinder(ctx, model, 15, 1, CFrame.new(signPos + Vector3.new(0, 7.5, 0)), C.metalDark, M.Metal, true, "Pylon")
	local board = part(ctx, model, {
		name = "Prices",
		size = Vector3.new(6, 4, 0.6),
		cframe = cf * CFrame.new(13, 15, -9),
		color = Color3.fromRGB(196, 54, 44),
		material = M.SmoothPlastic,
	})
	label(board, "FUEL\n4.19", Enum.NormalId.Front)
	label(board, "FUEL\n4.19", Enum.NormalId.Back)
	for i = 1, 3 do
		Kit.barrel(ctx, model, cf * CFrame.new(-12 + i * 2.6, 0, 14))
	end
	Kit.tires(ctx, model, cf * CFrame.new(12, 0, 13), 3)
	model.Parent = f
end

-- Motel: a row of small rooms, each with its own door, under a walkway roof.
local function motel(ctx: Ctx, f: Instance, cf: CFrame, rooms: number)
	local model = Instance.new("Model")
	model.Name = "Motel"
	local roomW, depth, H = 9, 11, 9
	local width = roomW * rooms
	local color = tint(ctx, Color3.fromRGB(206, 176, 136), 0.04)
	local mat = M.Plaster
	block(ctx, model, Vector3.new(width, 1, depth), cf, C.concreteDark, M.Concrete, "Floor")
	Kit.wall(ctx, model, cf, Vector3.new(0, H / 2 + 0.5, depth / 2), width, H, true, nil, color, mat)
	Kit.wall(ctx, model, cf, Vector3.new(-width / 2, H / 2 + 0.5, 0), depth, H, false, nil, color, mat)
	Kit.wall(ctx, model, cf, Vector3.new(width / 2, H / 2 + 0.5, 0), depth, H, false, nil, color, mat)
	for i = 0, rooms - 1 do
		local x = -width / 2 + roomW * (i + 0.5)
		Kit.wall(ctx, model, cf, Vector3.new(x, H / 2 + 0.5, -depth / 2), roomW, H, true, { width = 4, height = 7.5, bottom = 0 }, color, mat)
		if i > 0 then
			Kit.wall(ctx, model, cf, Vector3.new(x - roomW / 2, H / 2 + 0.5, 0), depth - 1, H, false, nil, color, mat)
		end
		deco(ctx, model, Vector3.new(0.9, 0.9, 0.1), cf * CFrame.new(x + 3, 6.5, -depth / 2 - 0.55), Color3.fromRGB(220, 200, 150), M.Metal, "Number")
		if i % 2 == 0 then
			Kit.addLoot(ctx, (cf * CFrame.new(x, 2, 1.5)).Position, 1)
		end
		Kit.crate(ctx, model, cf * CFrame.new(x + 2.5, 0.5, depth / 2 - 2.5), 2.6)
	end
	block(ctx, model, Vector3.new(width + 1, 1, depth + 1), cf * CFrame.new(0, H + 1, 0), C.concreteDark, M.Concrete, "Roof")
	-- walkway roof on posts
	block(ctx, model, Vector3.new(width, 0.6, 6), cf * CFrame.new(0, H - 0.5, -depth / 2 - 3) * CFrame.Angles(math.rad(-6), 0, 0), Color3.fromRGB(150, 120, 96), M.WoodPlanks, "Walkway")
	for i = 0, rooms do
		cylinder(ctx, model, H - 1, 0.5, cf * CFrame.new(-width / 2 + roomW * i, (H - 1) / 2 + 0.5, -depth / 2 - 5.6), C.woodLight, M.Wood, true, "Post")
	end
	-- the sign
	local signCf = cf * CFrame.new(width / 2 + 8, 0, -depth / 2 - 12)
	cylinder(ctx, model, 18, 1.2, signCf * CFrame.new(0, 9, 0), C.metalDark, M.Metal, true, "Pylon")
	local board = block(ctx, model, Vector3.new(9, 4.5, 0.8), signCf * CFrame.new(0, 19, 0), Color3.fromRGB(40, 64, 70), M.Metal, "MotelSign")
	label(board, "MOTEL", Enum.NormalId.Front, Color3.fromRGB(255, 120, 90))
	label(board, "MOTEL", Enum.NormalId.Back, Color3.fromRGB(255, 120, 90))
	Kit.supplyBin(ctx, (cf * CFrame.new(width / 2 + 3, 0.5, -depth / 2 - 4)).Position, 0, 1)
	model.Parent = f
end

local function silo(ctx: Ctx, f: Instance, pos: Vector3)
	local h = rr(ctx, 26, 34)
	cylinder(ctx, f, h, 10, CFrame.new(pos + Vector3.new(0, h / 2, 0)), tint(ctx, Color3.fromRGB(170, 172, 170), 0.05), M.CorrodedMetal, true, "Silo")
	part(ctx, f, { name = "Dome", shape = Enum.PartType.Ball, size = Vector3.new(10, 10, 10), cframe = CFrame.new(pos + Vector3.new(0, h, 0)), color = C.metal, material = M.Metal })
	for _, y in { h * 0.25, h * 0.5, h * 0.75 } do
		cylinder(ctx, f, 0.4, 10.3, CFrame.new(pos + Vector3.new(0, y, 0)), C.metalDark, M.Metal, false, "Band")
	end
	Kit.rod(ctx, f, pos + Vector3.new(5.2, 0, 0), pos + Vector3.new(5.2, h, 0), 0.25, C.metalDark, M.Metal, false, "Ladder")
	Kit.reserve(ctx, pos.X, pos.Z, 8)
end

local function hay(ctx: Ctx, f: Instance, cf: CFrame)
	block(ctx, f, Vector3.new(5, 3.5, 3.5), cf * CFrame.new(0, 1.75, 0), tint(ctx, Color3.fromRGB(208, 178, 96), 0.08), M.Fabric, "Hay")
end

local function fence(ctx: Ctx, f: Instance, a: Vector3, b: Vector3)
	local len = (b - a).Magnitude
	local n = math.max(1, math.floor(len / 7))
	for i = 0, n do
		local p = a:Lerp(b, i / n)
		block(ctx, f, Vector3.new(0.5, 3.6, 0.5), CFrame.new(p + Vector3.new(0, 1.8, 0)), C.woodGrey, M.Wood, "FencePost")
	end
	for _, y in { 1.4, 2.9 } do
		local rail = Kit.rod(ctx, f, a + Vector3.new(0, y, 0), b + Vector3.new(0, y, 0), 0.3, C.woodGrey, M.Wood, true, "Rail")
		rail.Size = Vector3.new(0.2, 0.45, len)
	end
end

-- A ruined building: walls broken off at uneven heights, rubble inside.
local function ruin(ctx: Ctx, f: Instance, cf: CFrame, w: number, d: number, material: Enum.Material, color: Color3)
	local model = Instance.new("Model")
	model.Name = "Ruin"
	block(ctx, model, Vector3.new(w, 0.8, d), cf * CFrame.new(0, -0.1, 0), C.concreteDark, M.Concrete, "Floor")
	local sides = {
		{ center = Vector3.new(0, 0, -d / 2), len = w, alongX = true },
		{ center = Vector3.new(0, 0, d / 2), len = w, alongX = true },
		{ center = Vector3.new(w / 2, 0, 0), len = d, alongX = false },
		{ center = Vector3.new(-w / 2, 0, 0), len = d, alongX = false },
	}
	for _, s in sides do
		local pieces = math.max(3, math.floor(s.len / 5))
		local pieceLen = s.len / pieces
		for i = 0, pieces - 1 do
			if ctx.rand() < 0.22 then
				continue -- collapsed section
			end
			local h = rr(ctx, 2, 10)
			local along = -s.len / 2 + pieceLen * (i + 0.5)
			local pos = s.center + (if s.alongX then Vector3.new(along, h / 2 + 0.3, 0) else Vector3.new(0, h / 2 + 0.3, along))
			local size = if s.alongX then Vector3.new(pieceLen + 0.05, h, 1.2) else Vector3.new(1.2, h, pieceLen + 0.05)
			block(ctx, model, size, cf * CFrame.new(pos), tint(ctx, color, 0.05), material, "BrokenWall")
		end
	end
	-- rubble
	for _ = 1, math.floor(rr(ctx, 5, 9.99)) do
		local s = Vector3.new(rr(ctx, 1.5, 4), rr(ctx, 0.8, 2), rr(ctx, 1.5, 4))
		block(ctx, model, s, cf * CFrame.new(rr(ctx, -w / 2 + 2, w / 2 - 2), s.Y / 2, rr(ctx, -d / 2 + 2, d / 2 - 2)) * CFrame.Angles(rr(ctx, -0.4, 0.4), rr(ctx, 0, 3), rr(ctx, -0.4, 0.4)), tint(ctx, color, 0.1), material, "Rubble")
	end
	-- a fallen roof beam
	Kit.rod(ctx, model, (cf * CFrame.new(-w / 2 + 1, 0.5, rr(ctx, -d / 3, d / 3))).Position, (cf * CFrame.new(w / 2 - 2, rr(ctx, 4, 7), rr(ctx, -d / 3, d / 3))).Position, 1, C.wood, M.Wood, true, "Beam")
	Kit.addLoot(ctx, (cf * CFrame.new(0, 1.5, 0)).Position, 1)
	local p = cf.Position
	Kit.reserve(ctx, p.X, p.Z, math.sqrt(w * w + d * d) / 2 + 3)
	model.Parent = f
end

local function billboard(ctx: Ctx, f: Instance, cf: CFrame, text: string)
	for _, x in { -6, 6 } do
		cylinder(ctx, f, 16, 1, cf * CFrame.new(x, 8, 0), C.metalDark, M.Metal, true, "BillboardPost")
	end
	local board = block(ctx, f, Vector3.new(22, 9, 0.6), cf * CFrame.new(0, 20, 0), Color3.fromRGB(220, 206, 172), M.SmoothPlastic, "Billboard")
	label(board, text, Enum.NormalId.Front, Color3.fromRGB(150, 56, 40))
	label(board, text, Enum.NormalId.Back, Color3.fromRGB(150, 56, 40))
	deco(ctx, f, Vector3.new(22, 0.3, 2), cf * CFrame.new(0, 15.3, -1.2), C.metalDark, M.DiamondPlate, "Catwalk")
end

function Structures.waterTower(ctx: Ctx, f: Instance, pos: Vector3)
	local h = 30
	local spread = 6
	local legs: { { foot: Vector3, top: Vector3 } } = {}
	for _, o in { Vector3.new(-1, 0, -1), Vector3.new(1, 0, -1), Vector3.new(1, 0, 1), Vector3.new(-1, 0, 1) } do
		local foot = pos + o * spread
		local top = pos + o * (spread - 1.5) + Vector3.new(0, h, 0)
		Kit.rod(ctx, f, foot, top, 1.1, C.metalDark, M.Metal, true, "Leg")
		table.insert(legs, { foot = foot, top = top })
	end
	for i = 1, 4 do
		local a, b = legs[i], legs[i % 4 + 1]
		Kit.rod(ctx, f, a.foot:Lerp(a.top, 0.15), b.foot:Lerp(b.top, 0.55), 0.35, C.metal, M.Metal, false, "Brace")
		Kit.rod(ctx, f, b.foot:Lerp(b.top, 0.15), a.foot:Lerp(a.top, 0.55), 0.35, C.metal, M.Metal, false, "Brace")
	end
	cylinder(ctx, f, 12, 15, CFrame.new(pos + Vector3.new(0, h + 6, 0)), tint(ctx, Color3.fromRGB(176, 170, 156), 0.05), M.CorrodedMetal, true, "Tank")
	part(ctx, f, { name = "TankRoof", shape = Enum.PartType.Ball, size = Vector3.new(15.5, 6, 15.5), cframe = CFrame.new(pos + Vector3.new(0, h + 12, 0)), color = C.metal, material = M.Metal })
	Kit.rod(ctx, f, pos + Vector3.new(spread + 0.6, 0, 0), pos + Vector3.new(spread - 0.8, h, 0), 0.25, C.metalDark, M.Metal, false, "Ladder")
	Kit.reserve(ctx, pos.X, pos.Z, spread + 4)
end

function Structures.fuelTank(ctx: Ctx, f: Instance, cf: CFrame)
	Kit.cylinder(ctx, f, 18, 7, cf * CFrame.new(0, 4.6, 0) * CFrame.Angles(math.rad(90), 0, 0), tint(ctx, Color3.fromRGB(196, 196, 190), 0.05), M.Metal, true, "FuelTank")
	for _, z in { -6, 6 } do
		block(ctx, f, Vector3.new(6, 2, 1.2), cf * CFrame.new(0, 1, z), C.concreteDark, M.Concrete, "Cradle")
	end
end

local function scrapPile(ctx: Ctx, f: Instance, pos: Vector3)
	for _ = 1, math.floor(rr(ctx, 6, 10.99)) do
		local s = Vector3.new(rr(ctx, 2, 6), rr(ctx, 0.6, 2.4), rr(ctx, 2, 7))
		block(ctx, f, s, CFrame.new(pos + Vector3.new(rr(ctx, -4, 4), rr(ctx, 0.3, 3), rr(ctx, -4, 4))) * CFrame.Angles(rr(ctx, -0.6, 0.6), rr(ctx, 0, 3.1), rr(ctx, -0.6, 0.6)), tint(ctx, pick(ctx, { C.rust, C.metal, C.metalDark }), 0.1), M.CorrodedMetal, "Scrap")
	end
	Kit.reserve(ctx, pos.X, pos.Z, 7)
end

local function floodlight(ctx: Ctx, f: Instance, pos: Vector3, toward: Vector3)
	cylinder(ctx, f, 16, 0.7, CFrame.new(pos + Vector3.new(0, 8, 0)), C.metalDark, M.Metal, true, "LightPole")
	local head = CFrame.lookAt(pos + Vector3.new(0, 16, 0), pos + Vector3.new(0, 14, 0) + toward)
	deco(ctx, f, Vector3.new(3, 2, 1.2), head, C.metal, M.Metal, "Floodlight")
	deco(ctx, f, Vector3.new(2.6, 1.6, 0.2), head * CFrame.new(0, 0, -0.65), Color3.fromRGB(255, 244, 214), M.SmoothPlastic, "Lens")
end

--------------------------------------------------------------------------------
-- Sites
--------------------------------------------------------------------------------
type SiteBuilder = (Ctx, Instance, CFrame) -> ()

-- In every builder the site's frame has the road running along local Z
-- through the origin; +X and -X are the two sides of the road.
local SIDE = ROAD_W / 2 + 10

-- Facing the road from the right (+X) or left (-X) side.
local function onSide(frame: CFrame, side: number, along: number, back: number): CFrame
	return frame * CFrame.new(side * (SIDE + back), 0, along) * CFrame.Angles(0, if side > 0 then math.rad(90) else math.rad(-90), 0)
end

local siteBuilders: { [string]: SiteBuilder } = {}

siteBuilders.crossing = function(ctx, f, frame)
	gasStation(ctx, f, onSide(frame, 1, 0, 10))
	Kit.building(ctx, f, "Diner", onSide(frame, -1, -6, 9), 24, 16, { style = "plaster", roof = "flat", doors = { "N" }, windows = true, awning = Color3.fromRGB(176, 60, 52), sign = "DINER", tier = 1, loot = 2 })
	Kit.building(ctx, f, "House1", onSide(frame, -1, 34, 12), 18, 14, { style = "plaster", doors = { "N" }, windows = true, porch = true, chimney = true, floors = 2, storyH = 10, tier = 1, loot = 2 })
	Kit.building(ctx, f, "House2", onSide(frame, 1, -40, 12), 16, 14, { style = "plaster", doors = { "N" }, windows = true, porch = true, tier = 1, loot = 2, bin = true })
	billboard(ctx, f, onSide(frame, -1, -48, 8), "SKYBREAK COLA\nICE COLD 1 MI")
	Kit.wreck(ctx, f, onSide(frame, 1, 24, -2) * CFrame.Angles(0, 0.4, 0))
	for _, z in { -30, 0, 30 } do
		Kit.lamp(ctx, f, (frame * CFrame.new(-SIDE + 4, 0, z)).Position, frame:VectorToWorldSpace(Vector3.new(1, 0, 0)))
	end
end

siteBuilders.motel = function(ctx, f, frame)
	motel(ctx, f, onSide(frame, 1, 0, 14), 6)
	Kit.building(ctx, f, "Office", onSide(frame, 1, -42, 8), 14, 12, { style = "plaster", roof = "flat", doors = { "N" }, windows = true, sign = "OFFICE", tier = 1, loot = 2 })
	Kit.building(ctx, f, "Cabin", onSide(frame, -1, 14, 10), 16, 12, { style = "wood", doors = { "N" }, windows = true, porch = true, tier = 1, loot = 2 })
	Structures.waterTower(ctx, f, (onSide(frame, -1, -30, 22)).Position)
	for i = 1, 3 do
		Kit.wreck(ctx, f, onSide(frame, 1, -20 + i * 13, -6) * CFrame.Angles(0, rr(ctx, -0.3, 0.3), 0))
	end
end

siteBuilders.farm = function(ctx, f, frame)
	Kit.building(ctx, f, "Barn", onSide(frame, 1, 0, 18), 26, 32, {
		style = "wood",
		color = tint(ctx, Color3.fromRGB(128, 56, 44), 0.04),
		storyH = 14,
		doors = { "N", "S" },
		doorWidth = 10,
		windows = false,
		tier = 1,
		loot = 3,
		bin = true,
	})
	silo(ctx, f, (onSide(frame, 1, -26, 14)).Position)
	silo(ctx, f, (onSide(frame, 1, -26, 28)).Position)
	Kit.building(ctx, f, "Farmhouse", onSide(frame, -1, 4, 12), 20, 16, { style = "plaster", floors = 2, storyH = 10, doors = { "N" }, windows = true, porch = true, chimney = true, tier = 1, loot = 2 })
	for i = 1, 5 do
		hay(ctx, f, onSide(frame, 1, 24 + (i % 3) * 6, 6 + math.floor(i / 3) * 5) * CFrame.Angles(0, rr(ctx, -0.3, 0.3), 0))
	end
	-- a fenced paddock behind the farmhouse
	local a = (frame * CFrame.new(-SIDE - 34, 0, -30)).Position
	local b = (frame * CFrame.new(-SIDE - 34, 0, 36)).Position
	local c = (frame * CFrame.new(-SIDE - 64, 0, 36)).Position
	local d = (frame * CFrame.new(-SIDE - 64, 0, -30)).Position
	fence(ctx, f, a, b)
	fence(ctx, f, b, c)
	fence(ctx, f, c, d)
	Kit.wreck(ctx, f, onSide(frame, -1, -26, 6) * CFrame.Angles(0, 1.2, 0))
	for _, z in { -14, 40 } do
		Nature.shadeTree(ctx, f, (frame * CFrame.new(-SIDE - 6, 0, z)).Position)
	end
end

siteBuilders.checkpoint = function(ctx, f, frame)
	for _, side in { -1, 1 } do
		Kit.building(ctx, f, "Booth", onSide(frame, side, side * 6, 2), 9, 8, { style = "bunker", storyH = 8, doors = { "S" }, windows = true, tier = 1, loot = 1, props = false })
		-- barrier arm across this lane
		local post = (frame * CFrame.new(side * (ROAD_W / 2 + 1), 0, side * 12)).Position
		block(ctx, f, Vector3.new(1, 3.6, 1), CFrame.new(post + Vector3.new(0, 1.8, 0)), C.metalDark, M.Metal, "ArmPost")
		for i = 0, 3 do
			local x = side * (ROAD_W / 2 - 1.2 - i * 2)
			deco(ctx, f, Vector3.new(2, 0.4, 0.4), frame * CFrame.new(x, 3.4, side * 12), if i % 2 == 0 then C.red else C.white, M.SmoothPlastic, "Arm")
		end
		-- jersey barriers in a chicane
		for i = 0, 2 do
			Kit.jersey(ctx, f, frame * CFrame.new(side * (ROAD_W / 2 - 5 - i * 1.5), 0, side * (22 + i * 9)) * CFrame.Angles(0, side * 0.25, 0))
		end
		-- sandbag nest
		local nest = onSide(frame, side, -side * 26, 6)
		for k = 0, 2 do
			Kit.sandbags(ctx, f, nest * CFrame.Angles(0, k * math.pi / 2, 0) * CFrame.new(0, 0, -4), 8)
		end
		Kit.addLoot(ctx, (nest * CFrame.new(0, 1.5, 0)).Position, 1)
		floodlight(ctx, f, (frame * CFrame.new(side * (SIDE + 2), 0, -side * 10)).Position, frame:VectorToWorldSpace(Vector3.new(-side, 0, 0)))
	end
	local yard = onSide(frame, 1, 36, 14)
	Kit.container(ctx, f, yard, pick(ctx, Kit.CONTAINER_COLORS), 1, true)
	Kit.container(ctx, f, yard * CFrame.new(10, 0, 0), pick(ctx, Kit.CONTAINER_COLORS), 1, true)
end

siteBuilders.ruins = function(ctx, f, frame)
	-- the old mission church: long nave, stubby bell tower, arched entrance
	local church = onSide(frame, 1, 0, 22)
	local adobe = Color3.fromRGB(196, 160, 118)
	ruin(ctx, f, church, 18, 36, M.Plaster, adobe)
	local tower = church * CFrame.new(-6, 0, -20)
	for k = 0, 2 do
		block(ctx, f, Vector3.new(6 - k * 0.6, 6, 6 - k * 0.6), tower * CFrame.new(0, 3 + k * 6, 0), tint(ctx, adobe, 0.04), M.Plaster, "Tower")
	end
	for _, x in { -3, 3 } do
		block(ctx, f, Vector3.new(1.6, 9, 1.6), church * CFrame.new(x, 4.5, -18.5), adobe, M.Plaster, "ArchPost")
	end
	block(ctx, f, Vector3.new(8, 1.6, 1.6), church * CFrame.new(0, 9.6, -18.5), adobe, M.Plaster, "ArchTop")
	ruin(ctx, f, onSide(frame, -1, -18, 10), 14, 12, M.Plaster, Color3.fromRGB(188, 150, 112))
	ruin(ctx, f, onSide(frame, -1, 22, 10), 12, 12, M.Brick, Color3.fromRGB(150, 92, 70))
	Kit.supplyBin(ctx, (church * CFrame.new(4, 0.3, 8)).Position, 0, 1)
	Nature.deadTree(ctx, f, (onSide(frame, -1, 0, 30)).Position)
end

siteBuilders.camp = function(ctx, f, frame)
	for i, z in { -28, 0, 28 } do
		Kit.building(ctx, f, "Cabin" .. i, onSide(frame, 1, z, 8), 16, 10, { style = "metal", storyH = 9, doors = { "N" }, windows = true, tier = 1, loot = 2, bin = i == 2 })
	end
	for i = 0, 1 do
		Structures.fuelTank(ctx, f, onSide(frame, -1, -20 + i * 14, 10))
	end
	-- spare pipeline sections stacked two and one, lying along the road
	local stack = onSide(frame, -1, 26, 10)
	for _, o in { Vector3.new(0, 2, -2.1), Vector3.new(0, 2, 2.1), Vector3.new(0, 5.6, 0) } do
		Kit.cylinder(ctx, f, 30, 4, stack * CFrame.new(o) * CFrame.Angles(0, 0, math.rad(-90)), C.metal, M.Metal, true, "Pipe")
	end
	Kit.container(ctx, f, onSide(frame, -1, 48, 8), pick(ctx, Kit.CONTAINER_COLORS), 1, true)
	floodlight(ctx, f, (frame * CFrame.new(-SIDE, 0, 0)).Position, frame:VectorToWorldSpace(Vector3.new(1, 0, 0)))
end

siteBuilders.scrapyard = function(ctx, f, frame)
	-- fenced yard on the right
	local yard = frame * CFrame.new(SIDE + 30, 0, 0)
	local corners = {
		(yard * CFrame.new(-22, 0, -32)).Position,
		(yard * CFrame.new(22, 0, -32)).Position,
		(yard * CFrame.new(22, 0, 32)).Position,
		(yard * CFrame.new(-22, 0, 32)).Position,
	}
	for i = 1, 4 do
		if i ~= 4 then
			fence(ctx, f, corners[i], corners[i % 4 + 1])
		end
	end
	for i = 1, 4 do
		local p = (yard * CFrame.new(rr(ctx, -14, 14), 0, -24 + i * 11)).Position
		scrapPile(ctx, f, p)
	end
	for i = 1, 5 do
		Kit.wreck(ctx, f, yard * CFrame.new(rr(ctx, -16, 16), 0, rr(ctx, -26, 26)) * CFrame.Angles(0, rr(ctx, 0, 6.28), 0))
		if i % 2 == 0 then
			Kit.tires(ctx, f, yard * CFrame.new(rr(ctx, -18, 18), 0, rr(ctx, -28, 28)), math.floor(rr(ctx, 2, 4.99)))
		end
	end
	Kit.building(ctx, f, "Garage", onSide(frame, -1, 0, 10), 22, 16, { style = "brick", doors = { "N" }, doorWidth = 10, windows = true, sign = "AUTO PARTS", tier = 1, loot = 2, bin = true })
	Kit.addLoot(ctx, (yard * CFrame.new(0, 1.5, 0)).Position, 1)
end

function Structures.buildSites(ctx: Ctx, map: Instance)
	local root = Kit.folder(map, "Sites")
	for _, site in MapLayout.SITES do
		local x, z, dx, dz = MapLayout.sitePosition(site)
		local f = Kit.folder(root, site.id)
		-- at ground level: props sit on the ground, building floors half a stud up
		local frame = CFrame.lookAt(Vector3.new(x, 0, z), Vector3.new(x + dx, 0, z + dz))
		local builder = siteBuilders[site.kind]
		assert(builder, `no builder for site kind {site.kind}`)
		builder(ctx, f, frame)
	end
end

return Structures
