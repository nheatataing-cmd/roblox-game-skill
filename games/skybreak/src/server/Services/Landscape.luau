--!strict
-- Turns the map's "TerrainProxy" parts into real Roblox Terrain at server
-- start, and sets up the terrain palette, animated grass, water and clouds.
--
-- Terrain can't be baked into the place by the build tools, so the map holds
-- plain stand-in parts instead (which also keeps the world visible in Studio
-- edit mode). Each proxy names its terrain material and fill order.

local Landscape = {}

-- Warm, slightly desaturated desert colors.
local PALETTE: { [Enum.Material]: Color3 } = {
	[Enum.Material.Sand] = Color3.fromRGB(198, 170, 128),
	[Enum.Material.Sandstone] = Color3.fromRGB(182, 128, 90),
	[Enum.Material.Rock] = Color3.fromRGB(128, 116, 104),
	[Enum.Material.Slate] = Color3.fromRGB(96, 92, 90),
	[Enum.Material.Basalt] = Color3.fromRGB(78, 74, 72),
	[Enum.Material.Limestone] = Color3.fromRGB(206, 192, 170),
	[Enum.Material.Ground] = Color3.fromRGB(138, 110, 82),
	[Enum.Material.Grass] = Color3.fromRGB(122, 126, 76),
	[Enum.Material.Mud] = Color3.fromRGB(96, 80, 64),
}

local function materialNamed(name: any): Enum.Material?
	if type(name) ~= "string" then
		return nil
	end
	for _, item in Enum.Material:GetEnumItems() do
		if item.Name == name then
			return item
		end
	end
	return nil
end

local function fill(terrain: Terrain, p: BasePart, material: Enum.Material)
	if p:IsA("WedgePart") then
		terrain:FillWedge(p.CFrame, p.Size, material)
	elseif p:IsA("Part") and p.Shape == Enum.PartType.Ball then
		terrain:FillBall(p.Position, p.Size.X / 2, material)
	elseif p:IsA("Part") and p.Shape == Enum.PartType.Cylinder then
		-- part cylinders run along X, terrain cylinders along the CFrame's Y
		terrain:FillCylinder(p.CFrame * CFrame.Angles(0, 0, math.rad(90)), p.Size.X, p.Size.Y / 2, material)
	else
		terrain:FillBlock(p.CFrame, p.Size, material)
	end
end

-- Converts every proxy under `map`, in fill order. Returns how many.
function Landscape.apply(map: Instance): number
	local terrain = workspace.Terrain
	for material, color in PALETTE do
		terrain:SetMaterialColor(material, color)
	end
	terrain.Decoration = true
	terrain.WaterColor = Color3.fromRGB(46, 84, 88)
	terrain.WaterTransparency = 0.35
	terrain.WaterReflectance = 0.7
	terrain.WaterWaveSize = 0.12
	terrain.WaterWaveSpeed = 8

	local clouds = terrain:FindFirstChildOfClass("Clouds")
	if not clouds then
		local created = Instance.new("Clouds")
		created.Parent = terrain
		clouds = created
	end
	local c = clouds :: Clouds
	c.Cover = 0.42
	c.Density = 0.55
	c.Color = Color3.fromRGB(242, 236, 226)

	type Item = { part: BasePart, order: number, index: number }
	local items: { Item } = {}
	for i, d in map:GetDescendants() do
		if d:IsA("BasePart") and d:HasTag("TerrainProxy") then
			local order = d:GetAttribute("TerrainOrder")
			table.insert(items, { part = d, order = if type(order) == "number" then order else 0, index = i })
		end
	end
	-- stable: same order on every server
	table.sort(items, function(a: Item, b: Item): boolean
		if a.order ~= b.order then
			return a.order < b.order
		end
		return a.index < b.index
	end)
	local converted = 0
	for _, item in items do
		local material = materialNamed(item.part:GetAttribute("Terrain"))
		if material then
			fill(terrain, item.part, material)
			converted += 1
		end
		item.part:Destroy()
	end
	return converted
end

return Landscape
