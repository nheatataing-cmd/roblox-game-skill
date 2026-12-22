--!nocheck
-- Raycasts and overlap queries for the headless simulator.
--
-- Parts that exist when the world is indexed (the baked map and lobby) sit in a
-- 2D grid. Parts that show up later live in a dynamic list that is kept up to
-- date as instances enter and leave the workspace. Character limbs "follow"
-- their root part: they are only re-positioned when a ray actually gets near.
-- Shapes are boxes, wedges and balls; cylinders and meshes use their box.

local roblox = require("@lune/roblox")
local Proxy = require("./Proxy")

local Vector3, Enum = roblox.Vector3, roblox.Enum

local World = {}

local CELL = 32
local cells = {} -- key -> { entry }
local staticOf = {} -- real part -> entry
local dynamicOf = {} -- real part -> entry
local stamp = 0

World.stats = { rays = 0, partTests = 0 }

local function cellKey(cx, cz)
	return (cx + 4096) * 8192 + (cz + 4096)
end

local function shapeOf(real)
	if real:IsA("WedgePart") then
		return "wedge"
	end
	if real:IsA("Part") and real.Shape == Enum.PartType.Ball then
		return "ball"
	end
	return "box"
end

local function boxPlanes(hx, hy, hz)
	return {
		{ 1, 0, 0, hx },
		{ -1, 0, 0, hx },
		{ 0, 1, 0, hy },
		{ 0, -1, 0, hy },
		{ 0, 0, 1, hz },
		{ 0, 0, -1, hz },
	}
end

-- The sloped face is the wedge's front (-Z) face: solid where hz*y - hy*z <= 0.
local function wedgePlanes(hx, hy, hz)
	local len = math.sqrt(hz * hz + hy * hy)
	return {
		{ 1, 0, 0, hx },
		{ -1, 0, 0, hx },
		{ 0, -1, 0, hy },
		{ 0, 0, 1, hz },
		{ 0, hz / len, -hy / len, 0 },
	}
end

local function setBounds(e, cf)
	local r = cf.Rotation
	local rx, ry, rz = r.RightVector, r.UpVector, r.LookVector
	local hx, hy, hz = e.hx, e.hy, e.hz
	local ex = math.abs(rx.X) * hx + math.abs(ry.X) * hy + math.abs(rz.X) * hz
	local ey = math.abs(rx.Y) * hx + math.abs(ry.Y) * hy + math.abs(rz.Y) * hz
	local ez = math.abs(rx.Z) * hx + math.abs(ry.Z) * hy + math.abs(rz.Z) * hz
	local p = cf.Position
	e.minX, e.minY, e.minZ = p.X - ex, p.Y - ey, p.Z - ez
	e.maxX, e.maxY, e.maxZ = p.X + ex, p.Y + ey, p.Z + ez
end

local function ancestorsOf(real)
	local list = {}
	local a = real.Parent
	while a do
		table.insert(list, a)
		a = a.Parent
	end
	return list
end

local function clientLocal(real, ancestors)
	local ctx = Proxy.createdIn[real]
	if ctx and ctx.kind == "client" then
		return true
	end
	for _, a in ancestors do
		ctx = Proxy.createdIn[a]
		if ctx and ctx.kind == "client" then
			return true
		end
	end
	return false
end

local function fill(e)
	local real = e.real
	local cf = real.CFrame
	local size = real.Size
	e.cf = cf
	e.inv = cf:Inverse()
	e.hx, e.hy, e.hz = size.X / 2, size.Y / 2, size.Z / 2
	setBounds(e, cf)
	e.canQuery = real.CanQuery
	e.canCollide = real.CanCollide
	e.group = real.CollisionGroup
	e.shape = shapeOf(real)
	if e.shape == "wedge" then
		e.planes = wedgePlanes(e.hx, e.hy, e.hz)
	elseif e.shape == "box" then
		e.planes = boxPlanes(e.hx, e.hy, e.hz)
	end
end

local function newEntry(real)
	local e = { real = real, stamp = 0 }
	fill(e)
	e.ancestors = ancestorsOf(real)
	e.clientLocal = clientLocal(real, e.ancestors)
	return e
end

local FOLLOW_PAD = 5

local function insertStatic(e)
	local minX, maxX, minZ, maxZ = e.minX, e.maxX, e.minZ, e.maxZ
	if e.follow then
		local f = e.follow
		minX, maxX, minZ, maxZ = f.minX - FOLLOW_PAD, f.maxX + FOLLOW_PAD, f.minZ - FOLLOW_PAD, f.maxZ + FOLLOW_PAD
	end
	local x0, x1 = math.floor(minX / CELL), math.floor(maxX / CELL)
	local z0, z1 = math.floor(minZ / CELL), math.floor(maxZ / CELL)
	local r = e.cellRange
	if r and r[1] == x0 and r[2] == x1 and r[3] == z0 and r[4] == z1 then
		return
	end
	if r then
		for cx = r[1], r[2] do
			for cz = r[3], r[4] do
				local list = cells[cellKey(cx, cz)]
				if list then
					local i = table.find(list, e)
					if i then
						table.remove(list, i)
					end
				end
			end
		end
	end
	e.cellRange = { x0, x1, z0, z1 }
	for cx = x0, x1 do
		for cz = z0, z1 do
			local key = cellKey(cx, cz)
			local list = cells[key]
			if not list then
				list = {}
				cells[key] = list
			end
			table.insert(list, e)
		end
	end
end

local function removeStatic(e)
	local r = e.cellRange
	if not r then
		return
	end
	for cx = r[1], r[2] do
		for cz = r[3], r[4] do
			local list = cells[cellKey(cx, cz)]
			if list then
				local i = table.find(list, e)
				if i then
					table.remove(list, i)
				end
			end
		end
	end
	e.cellRange = nil
end

--------------------------------------------------------------------------------
-- Membership
--------------------------------------------------------------------------------
-- Puts every part under `root` in the static grid.
function World.indexStatic(root)
	local n = 0
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") and not staticOf[d] then
			local e = newEntry(d)
			staticOf[d] = e
			insertStatic(e)
			n += 1
		end
	end
	return n
end

-- Moves already-tracked parts under `root` into the static grid (for maps the
-- server builds at runtime).
function World.promote(root)
	local n = 0
	for _, d in root:GetDescendants() do
		local e = dynamicOf[d]
		if e and d.Anchored then
			dynamicOf[d] = nil
			staticOf[d] = e
			e.follow = nil
			n += 1
		end
	end
	return n
end

local function addPart(real)
	if staticOf[real] or dynamicOf[real] then
		return
	end
	local e = newEntry(real)
	dynamicOf[real] = e
	if e.canQuery then
		insertStatic(e)
	end
end

local function removePart(real)
	local e = staticOf[real]
	if e then
		removeStatic(e)
		staticOf[real] = nil
		e.dead = true
	end
	e = dynamicOf[real]
	if e then
		dynamicOf[real] = nil
		removeStatic(e)
		e.dead = true
	end
end

-- `real` (and everything under it) just entered the workspace.
function World.addTree(real)
	if real:IsA("BasePart") then
		addPart(real)
	end
	for _, d in real:GetDescendants() do
		if d:IsA("BasePart") then
			addPart(d)
		end
	end
end

function World.removeTree(real)
	if real:IsA("BasePart") then
		removePart(real)
	end
	for _, d in real:GetDescendants() do
		if d:IsA("BasePart") then
			removePart(d)
		end
	end
end

-- `real` moved to another parent inside the workspace.
function World.moveTree(real)
	local function refresh(p)
		local e = staticOf[p] or dynamicOf[p]
		if e then
			e.ancestors = ancestorsOf(p)
			e.clientLocal = clientLocal(p, e.ancestors)
		end
	end
	if real:IsA("BasePart") then
		refresh(real)
	end
	for _, d in real:GetDescendants() do
		if d:IsA("BasePart") then
			refresh(d)
		end
	end
end

World.groupsCollide = function() -- set by the engine
	return true
end

function World.onGroupChanged(real)
	local e = staticOf[real] or dynamicOf[real]
	if e then
		e.group = real.CollisionGroup
	end
end

-- A part's CFrame, size or collision settings changed. Parts with CanQuery
-- off are invisible to every query, so they stay out of the grid.
function World.onChanged(real, key)
	local d = dynamicOf[real]
	if d and not d.canQuery and key ~= "CanQuery" then
		return
	end
	if d and key == "CanQuery" then
		d.canQuery = real.CanQuery
		if not d.canQuery then
			removeStatic(d)
			return
		end
	end
	local e = staticOf[real]
	if e then
		removeStatic(e)
		fill(e)
		insertStatic(e)
		return
	end
	e = dynamicOf[real]
	if e then
		if e.follow then
			-- limbs and held tools are placed by the engine from their root
			return
		end
		fill(e)
		insertStatic(e)
		local followers = e.followers
		if followers then
			for _, f in followers do
				if not f.dead and f.follow == e then
					insertStatic(f)
				end
			end
		end
	end
end

-- Only the CFrame changed: cheaper than a full refresh.
function World.moved(real)
	local e = dynamicOf[real]
	if e then
		if e.follow or not e.canQuery then
			return
		end
		local cf = real.CFrame
		e.cf = cf
		e.inv = cf:Inverse()
		setBounds(e, cf)
		insertStatic(e)
		local followers = e.followers
		if followers then
			for _, f in followers do
				if not f.dead and f.follow == e then
					insertStatic(f)
				end
			end
		end
		return
	end
	World.onChanged(real, "CFrame")
end

-- Marks `real` as riding along with `root` at a fixed offset (character limbs,
-- held tools). Its entry is only recomputed when a query gets close.
function World.follow(real, root, offset)
	local e = dynamicOf[real]
	local r = dynamicOf[root]
	if e and r then
		e.follow = r
		e.offset = offset
		r.followers = r.followers or {}
		if not table.find(r.followers, e) then
			table.insert(r.followers, e)
		end
		insertStatic(e)
	end
end

-- Character limbs are written by the engine every frame; their entries keep
-- following the root, so skip the normal "moved on its own" handling.
function World.isFollower(real)
	local e = dynamicOf[real]
	return e ~= nil and e.follow ~= nil
end

function World.isStatic(real)
	return staticOf[real] ~= nil
end

--------------------------------------------------------------------------------
-- Ray tests in a part's local space. Return t in [0, 1] and the local normal.
--------------------------------------------------------------------------------
local function clip(planes, ox, oy, oz, dx, dy, dz)
	local tEnter, tExit = 0, 1
	local nx, ny, nz = nil, nil, nil
	for _, p in planes do
		local px, py, pz, c = p[1], p[2], p[3], p[4]
		local denom = px * dx + py * dy + pz * dz
		local dist = c - (px * ox + py * oy + pz * oz)
		if math.abs(denom) < 1e-12 then
			if dist < 0 then
				return nil
			end
		else
			local t = dist / denom
			if denom < 0 then
				if t > tEnter then
					tEnter = t
					nx, ny, nz = px, py, pz
				end
			elseif t < tExit then
				tExit = t
			end
		end
		if tEnter > tExit then
			return nil
		end
	end
	if nx == nil then
		return nil -- starts inside the part: Roblox doesn't report it
	end
	return tEnter, nx, ny, nz
end

local function placeFollower(e)
	local cf = e.follow.cf * e.offset
	e.cf = cf
	e.inv = cf:Inverse()
	setBounds(e, cf)
end

local function testEntry(e, origin, dir)
	World.stats.partTests += 1
	local lo = e.inv * origin
	local ld = e.inv:VectorToWorldSpace(dir)
	local ox, oy, oz = lo.X, lo.Y, lo.Z
	local dx, dy, dz = ld.X, ld.Y, ld.Z
	if e.shape == "ball" then
		local r = math.min(e.hx, e.hy, e.hz)
		local a = dx * dx + dy * dy + dz * dz
		local b = 2 * (ox * dx + oy * dy + oz * dz)
		local c = ox * ox + oy * oy + oz * oz - r * r
		if c <= 0 then
			return nil
		end
		local disc = b * b - 4 * a * c
		if disc < 0 then
			return nil
		end
		local t = (-b - math.sqrt(disc)) / (2 * a)
		if t < 0 or t > 1 then
			return nil
		end
		return t, (lo + ld * t).Unit
	end
	local t, nx, ny, nz = clip(e.planes, ox, oy, oz, dx, dy, dz)
	if not t then
		return nil
	end
	return t, Vector3.new(nx, ny, nz)
end

local function slab(o, d, lo, hi, tmin, tmax)
	if math.abs(d) < 1e-12 then
		if o < lo or o > hi then
			return nil
		end
		return tmin, tmax
	end
	local t1 = (lo - o) / d
	local t2 = (hi - o) / d
	if t1 > t2 then
		t1, t2 = t2, t1
	end
	if t1 > tmin then
		tmin = t1
	end
	if t2 < tmax then
		tmax = t2
	end
	if tmin > tmax then
		return nil
	end
	return tmin, tmax
end

local function boxHit(minX, minY, minZ, maxX, maxY, maxZ, ox, oy, oz, dx, dy, dz, best)
	local tmin, tmax = slab(ox, dx, minX, maxX, 0, best)
	if not tmin then
		return false
	end
	tmin, tmax = slab(oy, dy, minY, maxY, tmin, tmax)
	if not tmin then
		return false
	end
	return slab(oz, dz, minZ, maxZ, tmin, tmax) ~= nil
end

--------------------------------------------------------------------------------
-- Filters. params: { set = {real = true}?, include = bool, respectCanCollide = bool, context = ctx }
--------------------------------------------------------------------------------
local function passes(e, params)
	if not e.canQuery then
		return false
	end
	if params.respectCanCollide and not e.canCollide then
		return false
	end
	-- a ray belongs to a collision group too, and misses what it can't touch
	if (e.group ~= "Default" or params.group) and not World.groupsCollide(params.group or "Default", e.group) then
		return false
	end
	if params.context and params.context.kind == "server" and e.clientLocal then
		return false
	end
	local set = params.set
	if set then
		local inSet = set[e.real] == true
		if not inSet then
			for _, a in e.ancestors do
				if set[a] then
					inSet = true
					break
				end
			end
		end
		if params.include then
			return inSet
		end
		return not inSet
	end
	return true
end

--------------------------------------------------------------------------------
-- Raycast
--------------------------------------------------------------------------------
function World.raycast(origin, direction, params)
	World.stats.rays += 1
	local len = direction.Magnitude
	if len < 1e-9 then
		return nil
	end
	stamp += 1
	local bestT, bestEntry, bestNormal = 1, nil, nil
	local ox, oy, oz = origin.X, origin.Y, origin.Z
	local dx, dy, dz = direction.X, direction.Y, direction.Z

	local function consider(e)
		if e.stamp == stamp or e.dead then
			return
		end
		e.stamp = stamp
		if not passes(e, params) then
			return
		end
		local f = e.follow
		if f then
			if f.dead then
				return
			end
			if not boxHit(f.minX - FOLLOW_PAD, f.minY - FOLLOW_PAD, f.minZ - FOLLOW_PAD, f.maxX + FOLLOW_PAD, f.maxY + FOLLOW_PAD, f.maxZ + FOLLOW_PAD, ox, oy, oz, dx, dy, dz, bestT) then
				return
			end
			placeFollower(e)
		end
		if not boxHit(e.minX, e.minY, e.minZ, e.maxX, e.maxY, e.maxZ, ox, oy, oz, dx, dy, dz, bestT) then
			return
		end
		local t, n = testEntry(e, origin, direction)
		if t and t < bestT then
			bestT, bestEntry, bestNormal = t, e, n
		end
	end

	-- grid cells the ray crosses (2D DDA in XZ)
	local cx = math.floor(ox / CELL)
	local cz = math.floor(oz / CELL)
	local endX = math.floor((ox + dx) / CELL)
	local endZ = math.floor((oz + dz) / CELL)
	local stepX = if dx > 0 then 1 elseif dx < 0 then -1 else 0
	local stepZ = if dz > 0 then 1 elseif dz < 0 then -1 else 0
	local tMaxX = if stepX ~= 0 then ((cx + (if stepX > 0 then 1 else 0)) * CELL - ox) / dx else math.huge
	local tMaxZ = if stepZ ~= 0 then ((cz + (if stepZ > 0 then 1 else 0)) * CELL - oz) / dz else math.huge
	local tDeltaX = if stepX ~= 0 then CELL / math.abs(dx) else math.huge
	local tDeltaZ = if stepZ ~= 0 then CELL / math.abs(dz) else math.huge
	local tCell = 0
	for _ = 1, 8000 do
		if tCell > bestT then
			break
		end
		local cellList = cells[cellKey(cx, cz)]
		if cellList then
			for _, e in cellList do
				consider(e)
			end
		end
		if cx == endX and cz == endZ then
			break
		end
		if tMaxX < tMaxZ then
			tCell = tMaxX
			tMaxX += tDeltaX
			cx += stepX
		else
			tCell = tMaxZ
			tMaxZ += tDeltaZ
			cz += stepZ
		end
		if tCell > 1 then
			break
		end
	end

	if not bestEntry then
		return nil
	end
	return {
		Instance = Proxy.wrap(bestEntry.real),
		Position = origin + direction * bestT,
		Normal = bestEntry.cf:VectorToWorldSpace(bestNormal),
		Distance = len * bestT,
		Material = bestEntry.real.Material,
	}
end

-- Parts whose bounding boxes touch the given world box.
function World.partsInBox(minX, minY, minZ, maxX, maxY, maxZ, params)
	stamp += 1
	local out = {}
	local function consider(e)
		if e.stamp == stamp or e.dead then
			return
		end
		e.stamp = stamp
		if e.follow then
			if e.follow.dead then
				return
			end
			placeFollower(e)
		end
		if e.maxX < minX or e.minX > maxX or e.maxY < minY or e.minY > maxY or e.maxZ < minZ or e.minZ > maxZ then
			return
		end
		if params and not passes(e, params) then
			return
		end
		table.insert(out, e.real)
	end
	for cx = math.floor(minX / CELL), math.floor(maxX / CELL) do
		for cz = math.floor(minZ / CELL), math.floor(maxZ / CELL) do
			local cellList = cells[cellKey(cx, cz)]
			if cellList then
				for _, e in cellList do
					consider(e)
				end
			end
		end
	end
	return out
end

return World
