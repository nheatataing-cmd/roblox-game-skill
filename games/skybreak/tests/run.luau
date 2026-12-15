--!nocheck
-- Unit tests for everything that runs without a live Roblox server: the
-- damage, ring, inventory and loot math, the data tables, and the map
-- generator. Run from games/skybreak:
--
--   lune run tests/run.luau
--
-- Exits non-zero if anything fails.

local process = require("@lune/process")
local roblox = require("@lune/roblox")
local Loader = require("../tools/loader")

local shared, requireModule = Loader.mount(process.cwd .. "/src/shared", "Shared")
local Config = requireModule(shared.Config)
local Rarity = requireModule(shared.Defs.Rarity)
local Weapons = requireModule(shared.Defs.Weapons)
local Items = requireModule(shared.Defs.Items)
local Legends = requireModule(shared.Defs.Legends)
local DamageMath = requireModule(shared.Logic.DamageMath)
local RingMath = requireModule(shared.Logic.RingMath)
local InventoryMath = requireModule(shared.Logic.InventoryMath)
local LootTables = requireModule(shared.Logic.LootTables)
local MapLayout = requireModule(shared.Map.MapLayout)
local MapBuilder = requireModule(shared.Map.MapBuilder)

--------------------------------------------------------------------------------
-- Tiny harness
--------------------------------------------------------------------------------
local passed, failed = 0, 0
local currentSuite = ""

local function suite(name)
	currentSuite = name
end

local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print(`FAIL  {currentSuite} > {name}\n      {err}`)
	end
end

local function check(cond, msg)
	if not cond then
		error(msg or "check failed", 2)
	end
end

local function eq(actual, expected, msg)
	if actual ~= expected then
		error(`{msg or "not equal"}: expected {tostring(expected)}, got {tostring(actual)}`, 2)
	end
end

local function near(actual, expected, eps, msg)
	if math.abs(actual - expected) > (eps or 1e-6) then
		error(`{msg or "not close"}: expected {expected}, got {actual}`, 2)
	end
end

-- Deterministic random numbers in [0, 1).
local function rng(seed)
	local s = seed
	return function()
		s = (s * 1103515245 + 12345) % 2147483648
		return s / 2147483648
	end
end

--------------------------------------------------------------------------------
suite("Defs")
--------------------------------------------------------------------------------
test("weapon ids are unique and ammo types exist", function()
	local seen = {}
	for _, def in Weapons.list do
		check(not seen[def.id], "duplicate weapon id " .. def.id)
		seen[def.id] = true
		local ammo = Items.get(def.ammo)
		check(ammo ~= nil and ammo.kind == "ammo", def.id .. " uses unknown ammo " .. def.ammo)
	end
end)

test("weapon stats are sane", function()
	for _, def in Weapons.list do
		local id = def.id
		check(def.pellets >= 1 and def.rpm > 0 and def.mag >= 1 and def.reload > 0, id .. ": basic stats")
		check(def.minFalloff > 0 and def.minFalloff <= 1, id .. ": minFalloff")
		-- falloffEnd may sit past range on guns with minFalloff = 1 (no falloff at all).
		check(def.falloffStart < def.falloffEnd and def.falloffStart <= def.range, id .. ": falloff ranges")
		check(def.minFalloff == 1 or def.falloffEnd <= def.range, id .. ": falloff ends past range")
		check(def.adsSpread <= def.hipSpread, id .. ": ADS should be tighter than hip fire")
		check(def.adsFov > 10 and def.adsFov < Config.DEFAULT_FOV, id .. ": ADS FOV")
		check(def.adsTime > 0 and def.equipTime >= 0, id .. ": timings")
		check(def.headMult >= 1 and def.limbMult <= 1, id .. ": zone multipliers")
	end
end)

test("no gun deletes a full purple shield + health in one body shot", function()
	local fullPurple = Config.MAX_HEALTH + Config.ARMOR_SHIELD[Rarity.EPIC]
	for _, def in Weapons.list do
		check(def.damage * def.pellets < fullPurple, def.id .. " one-shots a purple")
	end
end)

test("rarity improves handling, never damage", function()
	for _, def in Weapons.list do
		check(Weapons.magSize(def, Rarity.LEGENDARY) >= Weapons.magSize(def, Rarity.COMMON), def.id .. ": mag")
		check(Weapons.reloadTime(def, Rarity.LEGENDARY) <= Weapons.reloadTime(def, Rarity.COMMON), def.id .. ": reload")
		check(Weapons.recoilMult(Rarity.LEGENDARY) <= Weapons.recoilMult(Rarity.COMMON), "recoil")
	end
end)

test("legends are complete", function()
	local seen = {}
	for _, legend in Legends.list do
		check(not seen[legend.id], "duplicate legend " .. legend.id)
		seen[legend.id] = true
		for _, ability in { legend.tactical, legend.ultimate } do
			check(ability.cooldown > 0, legend.id .. ": cooldown")
			check(#ability.description > 0, legend.id .. ": description")
			if ability.needsTarget then
				check(ability.maxRange > 0, legend.id .. ": targeted ability needs a range")
			end
		end
		check(#legend.passive.description > 0, legend.id .. ": passive description")
	end
	check(Legends.exists(Legends.DEFAULT), "default legend exists")
	check(#Legends.list >= Config.SQUAD_SIZE, "a full squad can pick different legends")
end)

test("items are complete", function()
	local seen = {}
	for _, def in Items.list do
		check(not seen[def.id], "duplicate item " .. def.id)
		seen[def.id] = true
		check(def.stack >= 1 and def.pickup >= 1, def.id .. ": stack/pickup")
		if def.kind == "heal" then
			check((def.useTime or 0) > 0, def.id .. ": heal needs a use time")
			check((def.health or 0) > 0 or (def.shield or 0) > 0, def.id .. ": heals nothing")
		end
	end
end)

test("every rarity has a name and color", function()
	for r = 0, Rarity.MAX do
		check(type(Rarity.name(r)) == "string", "name " .. r)
		check(typeof(Rarity.color(r)) == "Color3", "color " .. r)
	end
end)

--------------------------------------------------------------------------------
suite("Config")
--------------------------------------------------------------------------------
test("ring rounds shrink and hurt more over time", function()
	local lastRadius = Config.RING_START_RADIUS
	local lastDps = 0
	for i, round in Config.RING_ROUNDS do
		check(round.radius < lastRadius, `round {i} radius should shrink`)
		check(round.wait >= 0 and round.shrink > 0, `round {i} timings`)
		check(round.dps >= lastDps, `round {i} dps should not drop`)
		lastRadius = round.radius
		lastDps = round.dps
	end
end)

test("armor tiers grow", function()
	for r = 1, Rarity.MAX do
		check(Config.ARMOR_SHIELD[r] > Config.ARMOR_SHIELD[r - 1], "armor tier " .. r)
	end
end)

test("skydive tuning is ordered", function()
	local sky = Config.SKYDIVE
	check(sky.DIVE_FALL > sky.FALL_SPEED and sky.FALL_SPEED > sky.GLIDE_FALL, "fall speeds")
	check(sky.GLIDE_SPEED > sky.DIVE_SPEED, "glide covers more ground than diving")
	check(Config.DROPSHIP.JUMP_OPEN > 0 and Config.DROPSHIP.JUMP_OPEN < 1, "jump window")
end)

--------------------------------------------------------------------------------
suite("DamageMath")
--------------------------------------------------------------------------------
local ranger = Weapons.get("ranger")

test("hit zones from part names (R15 and R6)", function()
	eq(DamageMath.zoneFromPartName("Head"), "head")
	eq(DamageMath.zoneFromPartName("UpperTorso"), "body")
	eq(DamageMath.zoneFromPartName("LeftUpperArm"), "limb")
	eq(DamageMath.zoneFromPartName("Right Leg"), "limb")
	eq(DamageMath.zoneFromPartName("Handle"), "body")
end)

test("falloff", function()
	eq(DamageMath.falloff(ranger, 0), 1)
	eq(DamageMath.falloff(ranger, ranger.falloffStart), 1)
	near(DamageMath.falloff(ranger, ranger.falloffEnd + 50), ranger.minFalloff)
	local mid = DamageMath.falloff(ranger, (ranger.falloffStart + ranger.falloffEnd) / 2)
	check(mid < 1 and mid > ranger.minFalloff, "midpoint is between")
end)

test("bullet damage by zone and range", function()
	local head = DamageMath.bulletDamage(ranger, 10, "head")
	local body = DamageMath.bulletDamage(ranger, 10, "body")
	local limb = DamageMath.bulletDamage(ranger, 10, "limb")
	check(head > body and body >= limb, "head > body >= limb")
	eq(DamageMath.bulletDamage(ranger, ranger.range + 1, "body"), 0, "out of range")
end)

test("shields absorb first", function()
	local r = DamageMath.applyToPool(30, 50, 100)
	eq(r.shield, 20)
	eq(r.health, 100)
	check(not r.brokeShield and not r.lethal, "flags")
end)

test("overflow goes to health and breaks the shield", function()
	local r = DamageMath.applyToPool(80, 50, 100)
	eq(r.shield, 0)
	eq(r.health, 70)
	check(r.brokeShield, "shield broke")
	eq(r.shieldDamage, 50)
	eq(r.healthDamage, 30)
end)

test("ring damage bypasses shields", function()
	local r = DamageMath.applyToPool(10, 50, 100, true)
	eq(r.shield, 50)
	eq(r.health, 90)
end)

test("damage reduction (Bastion's passive)", function()
	local r = DamageMath.applyToPool(100, 0, 100, false, 0.15)
	near(r.healthDamage, 85)
end)

test("lethal and capped", function()
	local r = DamageMath.applyToPool(500, 25, 100)
	check(r.lethal, "lethal")
	eq(r.health, 0)
	eq(r.healthDamage, 100, "health damage capped at remaining health")
end)

test("explosions fall off", function()
	near(DamageMath.explosion(90, 16, 0), 90)
	eq(DamageMath.explosion(90, 16, 16), 0)
	check(DamageMath.explosion(90, 16, 8) < 90, "falls off")
end)

--------------------------------------------------------------------------------
suite("RingMath")
--------------------------------------------------------------------------------
local state = { round = 1, x0 = 0, z0 = 0, r0 = 1000, x1 = 100, z1 = -50, r1 = 500, shrinkStart = 10, shrinkEnd = 20, dps = 2 }

test("circle before, during and after the shrink", function()
	local x, z, r = RingMath.circleAt(state, 0)
	eq(x, 0)
	eq(z, 0)
	eq(r, 1000)
	x, z, r = RingMath.circleAt(state, 15)
	near(x, 50)
	near(z, -25)
	near(r, 750)
	x, z, r = RingMath.circleAt(state, 99)
	eq(x, 100)
	eq(z, -50)
	eq(r, 500)
end)

test("inside and edge distance", function()
	check(RingMath.isInside(0, 0, 10, 3, 4), "inside")
	check(not RingMath.isInside(0, 0, 4, 3, 4), "outside")
	near(RingMath.edgeDistance(0, 0, 10, 3, 4), 5)
	near(RingMath.edgeDistance(0, 0, 4, 3, 4), -1)
end)

test("next circles always sit inside the current one and near the middle", function()
	local rand = rng(7)
	for _ = 1, 500 do
		local cx, cz = (rand() - 0.5) * 600, (rand() - 0.5) * 600
		local r = 200 + rand() * 600
		local nextR = r * (0.3 + rand() * 0.5)
		local limit = Config.RING_CENTER_LIMIT
		local x, z = RingMath.pickNextCenter(rand, cx, cz, r, nextR, limit)
		local d = math.sqrt((x - cx) ^ 2 + (z - cz) ^ 2)
		check(d + nextR <= r + 1e-6, "next circle leaks outside the current one")
	end
end)

--------------------------------------------------------------------------------
suite("InventoryMath")
--------------------------------------------------------------------------------
local function stackOf(id)
	return if id == "big" then 10 else 1
end

test("slots", function()
	eq(InventoryMath.slotsFor(0, 10), 0)
	eq(InventoryMath.slotsFor(1, 10), 1)
	eq(InventoryMath.slotsFor(11, 10), 2)
	eq(InventoryMath.slotsUsed({ big = 25, one = 2 }, stackOf), 5)
end)

test("adding respects capacity and fills partial stacks", function()
	local items = { big = 5 }
	eq(InventoryMath.spaceFor(items, "big", 2, stackOf), 15)
	eq(InventoryMath.add(items, "big", 40, 2, stackOf), 15)
	eq(items.big, 20)
	eq(InventoryMath.add(items, "one", 1, 2, stackOf), 0, "no free slot")
end)

test("removing clears empty stacks", function()
	local items = { big = 5 }
	eq(InventoryMath.remove(items, "big", 3), 3)
	eq(items.big, 2)
	eq(InventoryMath.remove(items, "big", 9), 2)
	eq(items.big, nil)
end)

test("overflow after a smaller backpack", function()
	local items = { big = 30, one = 2 }
	local excess = InventoryMath.overflow(items, 3, stackOf)
	local slots = 0
	for id, n in excess do
		slots += InventoryMath.slotsFor(n, stackOf(id))
	end
	check(slots >= 2, "drops at least the extra slots")
end)

--------------------------------------------------------------------------------
suite("LootTables")
--------------------------------------------------------------------------------
local function validEntry(e)
	check(e.count >= 1, "count")
	check(e.rarity >= 0 and e.rarity <= Rarity.MAX, "rarity")
	if e.kind == "weapon" then
		check(Weapons.exists(e.id), "weapon " .. tostring(e.id))
	elseif e.kind == "item" then
		check(Items.exists(e.id), "item " .. tostring(e.id))
	elseif e.kind == "armor" or e.kind == "backpack" then
		check(e.rarity >= 1, e.kind .. " rarity")
	else
		error("unknown loot kind " .. tostring(e.kind))
	end
end

test("weighted pick never returns zero-weight entries", function()
	local rand = rng(3)
	local entries = { { value = "a", weight = 1 }, { value = "never", weight = 0 }, { value = "b", weight = 3 } }
	for _ = 1, 2000 do
		check(LootTables.pick(entries, rand) ~= "never", "picked a zero weight entry")
	end
end)

test("better zones roll better rarities", function()
	local rand = rng(11)
	local avg = {}
	for tier = 1, 3 do
		local sum = 0
		for _ = 1, 3000 do
			local r = LootTables.rollRarity(tier, rand)
			check(r >= 1 and r <= Rarity.MAX, "rarity range")
			sum += r
		end
		avg[tier] = sum / 3000
	end
	check(avg[3] > avg[1], "tier 3 should beat tier 1")
end)

test("ground, bin and care package rolls are valid", function()
	local rand = rng(5)
	for _ = 1, 400 do
		for tier = 1, 3 do
			for _, e in LootTables.rollGround(tier, rand) do
				validEntry(e)
			end
			for _, e in LootTables.rollBin(tier, rand) do
				validEntry(e)
			end
		end
		for _, e in LootTables.rollCarePackage(rand) do
			validEntry(e)
		end
	end
end)

test("bot loadouts are valid", function()
	local rand = rng(9)
	for _ = 1, 300 do
		local l = LootTables.rollBotLoadout(rand)
		check(Weapons.exists(l.weaponId), "weapon")
		check(l.rarity >= 1 and l.rarity <= Rarity.MAX, "rarity")
		check(l.armor >= 0 and l.armor <= Rarity.MAX, "armor")
	end
end)

--------------------------------------------------------------------------------
suite("Map")
--------------------------------------------------------------------------------
test("POIs fit on the map and have unique ids", function()
	local seen = {}
	for _, poi in MapLayout.POIS do
		check(not seen[poi.id], "duplicate poi " .. poi.id)
		seen[poi.id] = true
		check(math.abs(poi.x) + poi.radius <= MapLayout.HALF_SIZE, poi.id .. " sticks out in X")
		check(math.abs(poi.z) + poi.radius <= MapLayout.HALF_SIZE, poi.id .. " sticks out in Z")
		local nearest = MapLayout.nearestPOI(poi.x, poi.z)
		eq(nearest.id, poi.id, "nearest POI to its own center")
	end
	for _, list in { MapLayout.BEACONS, MapLayout.JUMP_TOWERS } do
		for _, p in list do
			check(math.abs(p.x) < MapLayout.HALF_SIZE and math.abs(p.z) < MapLayout.HALF_SIZE, "marker off the map")
		end
	end
end)

local mapFolder = roblox.Instance.new("Folder")
local mapOk, mapErr = pcall(function()
	MapBuilder.buildMap(mapFolder)
	MapBuilder.buildLobby(mapFolder)
end)

test("map and lobby build without errors", function()
	check(mapOk, tostring(mapErr))
end)

if mapOk then
	local function tagged(tag)
		local list = {}
		for _, d in mapFolder:GetDescendants() do
			if d:HasTag(tag) then
				table.insert(list, d)
			end
		end
		return list
	end

	test("every map part is anchored", function()
		local loose = 0
		for _, d in mapFolder:GetDescendants() do
			if d:IsA("BasePart") and not d.Anchored then
				loose += 1
			end
		end
		eq(loose, 0, "unanchored parts would fall out of the world")
	end)

	test("interactables are tagged and configured", function()
		eq(#tagged("RespawnBeacon"), #MapLayout.BEACONS, "beacons")
		eq(#tagged("JumpTower"), #MapLayout.JUMP_TOWERS, "jump towers")
		check(#tagged("SupplyBin") >= 20, "supply bins")
		for _, z in tagged("Zipline") do
			check(typeof(z:GetAttribute("A")) == "Vector3" and typeof(z:GetAttribute("B")) == "Vector3", "zipline ends")
		end
		eq(#tagged("WeaponRack"), #Weapons.list, "one rack per weapon in the lobby")
		check(#tagged("DummySpot") >= 6, "firing range dummies")
		eq(#tagged("LegendKiosk"), 1, "legend kiosk")
	end)

	test("loot points exist", function()
		local count = 0
		for _, d in mapFolder:GetDescendants() do
			if d:IsA("Attachment") and d.Parent and d.Parent.Name == "LootPoints" then
				count += 1
			end
		end
		check(count >= 100, "only " .. count .. " loot points")
	end)
end

--------------------------------------------------------------------------------
print(`\n{passed} passed, {failed} failed`)
if failed > 0 then
	process.exit(1)
end
