--!strict
-- Static map data shared by the server (map building, loot tiers, bots) and
-- the client (minimap labels). Positions are XZ studs; ground is at Y = 0.

export type POI = {
	id: string,
	name: string,
	x: number,
	z: number,
	radius: number,
	tier: number, -- loot tier 1..3
	style: string, -- which generator builds it
	elevation: number, -- ground height at the POI center
}

export type Mesa = {
	x: number,
	z: number,
	sizeX: number,
	sizeZ: number,
	height: number,
	ramps: { string }, -- "N" | "S" | "E" | "W"
}

local MapLayout = {}

MapLayout.HALF_SIZE = 900
MapLayout.SEED = 20261215

MapLayout.POIS = {
	{ id = "spire", name = "THE SPIRE", x = 0, z = 0, radius = 130, tier = 3, style = "spire", elevation = 24 },
	{ id = "forge", name = "FORGE YARD", x = -560, z = -520, radius = 150, tier = 2, style = "industrial", elevation = 0 },
	{ id = "relay", name = "RELAY STATION", x = 540, z = -560, radius = 120, tier = 2, style = "relay", elevation = 0 },
	{ id = "dustbowl", name = "DUSTBOWL", x = -600, z = 360, radius = 160, tier = 1, style = "town", elevation = 0 },
	{ id = "crater", name = "CRATER LABS", x = 560, z = 430, radius = 130, tier = 3, style = "labs", elevation = 0 },
	{ id = "pumpworks", name = "PUMPWORKS", x = -40, z = -640, radius = 125, tier = 2, style = "pumps", elevation = 0 },
	{ id = "docks", name = "SKYHOOK DOCKS", x = 60, z = 680, radius = 140, tier = 2, style = "docks", elevation = 0 },
	{ id = "quarry", name = "OLD QUARRY", x = -700, z = -40, radius = 130, tier = 1, style = "quarry", elevation = 0 },
	{ id = "outpost", name = "HILLTOP OUTPOST", x = 680, z = -20, radius = 110, tier = 2, style = "outpost", elevation = 36 },
} :: { POI }

MapLayout.MESAS = {
	{ x = 0, z = 0, sizeX = 250, sizeZ = 250, height = 24, ramps = { "N", "S", "E", "W" } },
	{ x = 680, z = -20, sizeX = 170, sizeZ = 170, height = 36, ramps = { "W", "N" } },
} :: { Mesa }

-- Respawn beacons sit between POIs so squads must take a risk to use them.
MapLayout.BEACONS = {
	{ x = -300, z = -300 },
	{ x = 300, z = -320 },
	{ x = -330, z = 250 },
	{ x = 320, z = 260 },
	{ x = -760, z = -330 },
	{ x = 780, z = 260 },
	{ x = -250, z = 640 },
	{ x = 330, z = -780 },
	{ x = -420, z = -760 },
}

-- Jump towers launch players back into a skydive.
MapLayout.JUMP_TOWERS = {
	{ x = -250, z = -80 },
	{ x = 260, z = 120 },
	{ x = -120, z = 420 },
	{ x = 200, z = -380 },
}

-- Roads between places. An end is a POI id (the road stops at its edge) or a
-- point (the foot of a mesa ramp).
export type RoadEnd = string | { x: number, z: number }
export type Road = { a: RoadEnd, b: RoadEnd }

MapLayout.ROAD_WIDTH = 18

MapLayout.ROADS = {
	{ a = { x = 0, z = 178 }, b = "docks" },
	{ a = { x = 0, z = -178 }, b = "pumpworks" },
	{ a = { x = -178, z = 0 }, b = "quarry" },
	{ a = { x = 178, z = 0 }, b = { x = 516, z = -20 } },
	{ a = "dustbowl", b = "docks" },
	{ a = "forge", b = "pumpworks" },
	{ a = "pumpworks", b = "relay" },
	{ a = "relay", b = { x = 680, z = -184 } },
	{ a = "crater", b = "docks" },
	{ a = "quarry", b = "dustbowl" },
	{ a = "quarry", b = "forge" },
	{ a = "crater", b = { x = 516, z = -20 } },
} :: { Road }

-- Small roadside places between the POIs (tier 1 loot).
export type Site = { id: string, name: string, road: number, t: number, kind: string }

MapLayout.SITES = {
	{ id = "crossing", name = "DUSTY CROSSING", road = 5, t = 0.55, kind = "crossing" },
	{ id = "motel", name = "MILE 12 MOTEL", road = 9, t = 0.5, kind = "motel" },
	{ id = "farm", name = "HOLLOW FARM", road = 10, t = 0.5, kind = "farm" },
	{ id = "checkpoint", name = "EAST CHECKPOINT", road = 4, t = 0.5, kind = "checkpoint" },
	{ id = "mission", name = "OLD MISSION", road = 2, t = 0.45, kind = "ruins" },
	{ id = "camp", name = "PIPELINE CAMP", road = 7, t = 0.5, kind = "camp" },
	{ id = "scrap", name = "SCRAP FIELD", road = 11, t = 0.5, kind = "scrapyard" },
} :: { Site }

function MapLayout.getPOI(id: string): POI?
	for _, poi in MapLayout.POIS do
		if poi.id == id then
			return poi
		end
	end
	return nil
end

-- Nearest POI to an XZ position, with the distance to its center.
function MapLayout.nearestPOI(x: number, z: number): (POI, number)
	local best = MapLayout.POIS[1]
	local bestDist = math.huge
	for _, poi in MapLayout.POIS do
		local dx = poi.x - x
		local dz = poi.z - z
		local d = math.sqrt(dx * dx + dz * dz)
		if d < bestDist then
			best = poi
			bestDist = d
		end
	end
	return best, bestDist
end

-- Loot tier at a position: POI tier inside POIs, tier 1 elsewhere.
function MapLayout.tierAt(x: number, z: number): number
	local poi, dist = MapLayout.nearestPOI(x, z)
	if dist <= poi.radius then
		return poi.tier
	end
	return 1
end

local function endPoint(e: RoadEnd, toward: RoadEnd): (number, number)
	if type(e) == "table" then
		return e.x, e.z
	end
	local poi = MapLayout.getPOI(e)
	assert(poi, `road end {e} is not a POI`)
	local tx: number, tz: number
	if type(toward) == "table" then
		tx, tz = toward.x, toward.z
	else
		local other = MapLayout.getPOI(toward)
		assert(other, `road end {toward} is not a POI`)
		tx, tz = other.x, other.z
	end
	local dx, dz = tx - poi.x, tz - poi.z
	local len = math.sqrt(dx * dx + dz * dz)
	local r = poi.radius * 0.95
	return poi.x + dx / len * r, poi.z + dz / len * r
end

-- Where road i starts and ends: ax, az, bx, bz.
function MapLayout.roadEnds(i: number): (number, number, number, number)
	local road = MapLayout.ROADS[i]
	local ax, az = endPoint(road.a, road.b)
	local bx, bz = endPoint(road.b, road.a)
	return ax, az, bx, bz
end

-- A site's position and the direction of its road (unit XZ).
function MapLayout.sitePosition(site: Site): (number, number, number, number)
	local ax, az, bx, bz = MapLayout.roadEnds(site.road)
	local dx, dz = bx - ax, bz - az
	local len = math.sqrt(dx * dx + dz * dz)
	return ax + dx * site.t, az + dz * site.t, dx / len, dz / len
end

-- Small deterministic PRNG (Park-Miller). Gives the same map in Studio, in
-- the build tooling and on every server, unlike math.random.
function MapLayout.rng(seed: number): () -> number
	local state = seed % 2147483647
	if state <= 0 then
		state += 2147483646
	end
	return function(): number
		state = (state * 16807) % 2147483647
		return (state - 1) / 2147483646
	end
end

return MapLayout
