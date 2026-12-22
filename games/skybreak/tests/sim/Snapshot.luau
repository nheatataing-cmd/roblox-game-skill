--!nocheck
-- Dumps what the simulated world looks like right now to a JSON file for the
-- preview renderer (tools/preview): visible parts, characters in the pose
-- their joints hold, signs, terrain fills, the lighting and a camera.

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local roblox = require("@lune/roblox")
local Proxy = require("./Proxy")

local CFrame, Vector3 = roblox.CFrame, roblox.Vector3

local Snapshot = {}

local function round(x, digits)
	local m = 10 ^ digits
	return math.round(x * m) / m
end

local function frame(cf)
	local x, y, z, a, b, c, d, e, f, g, h, i = cf:GetComponents()
	return {
		round(x, 3), round(y, 3), round(z, 3),
		round(a, 5), round(b, 5), round(c, 5),
		round(d, 5), round(e, 5), round(f, 5),
		round(g, 5), round(h, 5), round(i, 5),
	}
end

local function rgb(c)
	return { math.round(c.R * 255), math.round(c.G * 255), math.round(c.B * 255) }
end

local function shapeOf(p)
	if p:IsA("WedgePart") then
		return "wedge"
	elseif p:IsA("CornerWedgePart") then
		return "corner"
	elseif p:IsA("MeshPart") then
		return "limb"
	end
	local mesh = p:FindFirstChildOfClass("SpecialMesh")
	if mesh then
		return if mesh.MeshType.Name == "Sphere" then "ellipsoid" else "limb"
	end
	if p:IsA("Part") then
		if p.Shape.Name == "Ball" then
			return "ball"
		elseif p.Shape.Name == "Cylinder" then
			return "cylinder"
		end
	end
	return "block"
end

local function get(real, key, default)
	local v, ok = Proxy.get(real, key)
	return if ok and v ~= nil then v else default
end

-- Where a character's parts are once its joints are applied. The engine only
-- moves limbs with the root; the pose lives in the joints.
local function posed(model, places)
	local root = model:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end
	local from = {}
	for _, d in model:GetDescendants() do
		if (d:IsA("Motor6D") or d:IsA("AnimationConstraint")) and d.Name ~= "RightGrip" then
			local p0, p1, c0, c1
			if d:IsA("Motor6D") then
				p0, p1, c0, c1 = d.Part0, d.Part1, d.C0, d.C1
			else
				local a0, a1 = d.Attachment0, d.Attachment1
				p0, p1, c0, c1 = a0 and a0.Parent, a1 and a1.Parent, a0 and a0.CFrame, a1 and a1.CFrame
			end
			if p0 and p1 then
				from[p0] = from[p0] or {}
				table.insert(from[p0], { part = p1, c0 = c0, c1 = c1, t = get(d, "Transform", CFrame.identity) })
			end
		end
	end
	places[root] = root.CFrame
	local queue = { root }
	while #queue > 0 do
		local p = table.remove(queue)
		for _, j in from[p] or {} do
			if not places[j.part] then
				places[j.part] = places[p] * j.c0 * j.t * j.c1:Inverse()
				table.insert(queue, j.part)
			end
		end
	end
	-- whatever hangs on a limb keeps its place on it
	local hand = model:FindFirstChild("RightHand")
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and not places[d] then
			local weld = d:FindFirstChildOfClass("WeldConstraint")
			local limb = weld and weld.Part0
			if d:FindFirstAncestorOfClass("Tool") then
				limb = hand
			end
			if limb and places[limb] then
				places[d] = places[limb] * (limb.CFrame:Inverse() * d.CFrame)
			end
		end
	end
end

-- One line of text per face is enough to recognize a sign.
local function signOf(p)
	local gui = p:FindFirstChildOfClass("SurfaceGui")
	if not gui then
		return nil
	end
	local lines, color, back = {}, nil, nil
	for _, d in gui:GetDescendants() do
		if d:IsA("TextLabel") and d.Text ~= "" then
			table.insert(lines, d.Text)
			color = color or rgb(d.TextColor3)
		elseif d:IsA("Frame") and not back and d.BackgroundTransparency < 0.5 then
			back = rgb(d.BackgroundColor3)
		end
	end
	return if #lines > 0 then { face = gui.Face.Name, text = table.concat(lines, "\n"), color = color, back = back } else nil
end

-- options: camera = { cf, fov }, only = instance (skip everything else)
function Snapshot.take(engine, options)
	options = options or {}
	local workspace = engine.workspace
	local out = { parts = {}, terrain = {}, palette = {}, camera = nil, materials = {} }

	local materialIndex = {}
	local function material(name)
		if not materialIndex[name] then
			table.insert(out.materials, name)
			materialIndex[name] = #out.materials - 1
		end
		return materialIndex[name]
	end

	local places = {}
	for model in engine.chars do
		if not Proxy.destroyed[model] then
			engine.syncWorn(model)
			posed(model, places)
		end
	end

	local terrain = workspace:FindFirstChild("SimTerrain")
	for _, d in (options.only or workspace):GetDescendants() do
		if not d:IsA("BasePart") or d:IsA("Terrain") then
			continue
		end
		if terrain and d.Parent == terrain then
			table.insert(out.terrain, { shapeOf(d), { d.Size.X, d.Size.Y, d.Size.Z }, frame(d.CFrame), (string.gsub(d.Name, "^Terrain", "")) })
			continue
		end
		local transparency = d.Transparency
		if transparency >= 0.99 then
			continue
		end
		local size = d.Size
		local cf = places[d] or d.CFrame
		local mesh = d:FindFirstChildOfClass("SpecialMesh")
		if mesh then
			local s = mesh.Scale
			size = Vector3.new(size.X * s.X, size.Y * s.Y, size.Z * s.Z)
		end
		table.insert(out.parts, {
			shapeOf(d),
			{ round(size.X, 3), round(size.Y, 3), round(size.Z, 3) },
			frame(cf),
			rgb(d.Color),
			material(d.Material.Name),
			round(transparency, 2),
			round(d.Reflectance, 2),
			d.Name,
			signOf(d),
		})
	end

	for name, color in engine.terrainColors or {} do
		out.palette[name] = rgb(color)
	end
	local lighting = engine.game:GetService("Lighting")
	out.lighting = {
		clock = lighting.ClockTime,
		latitude = lighting.GeographicLatitude,
		ambient = rgb(lighting.Ambient),
		outdoor = rgb(lighting.OutdoorAmbient),
		brightness = lighting.Brightness,
	}
	local atmosphere = lighting:FindFirstChildOfClass("Atmosphere")
	if atmosphere then
		out.lighting.fog = rgb(atmosphere.Color)
		out.lighting.decay = rgb(atmosphere.Decay)
		out.lighting.density = atmosphere.Density
		out.lighting.haze = atmosphere.Haze
	end
	if options.camera then
		out.camera = { frame(options.camera[1]), options.camera[2] }
	end
	return out
end

function Snapshot.write(path, engine, options)
	local data = Snapshot.take(engine, options)
	fs.writeFile(path, serde.encode("json", data))
	return data
end

return Snapshot
