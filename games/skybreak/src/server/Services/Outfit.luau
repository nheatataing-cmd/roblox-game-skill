--!strict
-- Field gear instead of avatars. Everyone, humans and bots alike, wears their
-- legend's kit: a human body in fabric and leather, a masked and helmeted
-- head, plates, pouches and a pack. Armbands show the squad.
--
-- The bodies are Roblox's own free "Man" and "Woman" packages. The gear uses no
-- uploaded meshes: it is built from parts, sized from the body part it sits
-- on, welded on, and invisible to physics and bullets, so hits still land on
-- the body underneath.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Legends = require(Shared.Defs.Legends)

local Outfit = {}

type Helmet = "combat" | "heavy" | "runner" | "hood" | "flight"
type Pack = "cells" | "antenna" | "medic" | "bulwark" | "wings" | "none"

type Body = "man" | "woman"

-- How a legend is built (HumanoidDescription scales) and what they wear.
type Kit = {
	body: Body,
	height: number,
	width: number,
	depth: number,
	head: number,
	slender: number, -- BodyTypeScale: 0 blocky, 1 tall and human
	narrow: number, -- ProportionScale
	jacket: Color3,
	pants: Color3,
	plate: Color3,
	strap: Color3,
	helmet: Helmet,
	pack: Pack,
	heavy: boolean?, -- shoulder plates and a thicker chest plate
}

local rgb = Color3.fromRGB
local BOOTS = rgb(38, 34, 30)
local GLOVES = rgb(34, 33, 32)
local MASK = rgb(42, 40, 38)
local METAL = rgb(74, 76, 78)

-- Roblox's own body packages: rounded limbs instead of blocks.
local BODIES: { [Body]: { head: number, torso: number, leftArm: number, rightArm: number, leftLeg: number, rightLeg: number } } = {
	man = {
		head = 86498048,
		torso = 86500008,
		leftArm = 86500054,
		rightArm = 86500036,
		leftLeg = 86500064,
		rightLeg = 86500078,
	},
	woman = {
		head = 86498113,
		torso = 86499666,
		leftArm = 86499716,
		rightArm = 86499698,
		leftLeg = 86499753,
		rightLeg = 86499793,
	},
}

local KITS: { [string]: Kit } = {
	volt = {
		body = "man",
		height = 1.02, width = 0.86, depth = 0.88, head = 0.92, slender = 0.5, narrow = 0.3,
		jacket = rgb(66, 72, 80), pants = rgb(48, 52, 58), plate = rgb(38, 42, 48), strap = rgb(30, 32, 36),
		helmet = "runner", pack = "cells",
	},
	hex = {
		body = "woman",
		height = 1, width = 0.82, depth = 0.86, head = 0.92, slender = 0.6, narrow = 0.5,
		jacket = rgb(70, 62, 78), pants = rgb(50, 46, 56), plate = rgb(44, 40, 50), strap = rgb(32, 29, 36),
		helmet = "hood", pack = "antenna",
	},
	patch = {
		body = "man",
		height = 1, width = 0.88, depth = 0.9, head = 0.93, slender = 0.5, narrow = 0.3,
		jacket = rgb(98, 106, 92), pants = rgb(70, 72, 64), plate = rgb(62, 66, 56), strap = rgb(44, 46, 40),
		helmet = "combat", pack = "medic",
	},
	bastion = {
		body = "man",
		height = 1.06, width = 1, depth = 1, head = 0.95, slender = 0.3, narrow = 0,
		jacket = rgb(88, 76, 62), pants = rgb(66, 58, 48), plate = rgb(78, 78, 76), strap = rgb(40, 36, 32),
		helmet = "heavy", pack = "bulwark", heavy = true,
	},
	kestrel = {
		body = "woman",
		height = 1.03, width = 0.84, depth = 0.86, head = 0.92, slender = 0.6, narrow = 0.4,
		jacket = rgb(122, 104, 76), pants = rgb(80, 72, 60), plate = rgb(70, 60, 46), strap = rgb(50, 42, 34),
		helmet = "flight", pack = "wings",
	},
	-- firing range dummies
	training = {
		body = "man",
		height = 1, width = 0.95, depth = 0.95, head = 0.95, slender = 0.3, narrow = 0,
		jacket = rgb(196, 118, 56), pants = rgb(60, 62, 68), plate = rgb(52, 54, 58), strap = rgb(36, 37, 40),
		helmet = "combat", pack = "none",
	},
}

export type Look = {
	legend: string, -- legend id, or "training"
	squadColor: Color3?, -- armbands
	seed: number?, -- small shade differences between people in the same kit
}

local function kitOf(look: Look): Kit
	return KITS[look.legend] or KITS[Legends.DEFAULT]
end

local function shade(color: Color3, amount: number): Color3
	return Color3.new(
		math.clamp(color.R * amount, 0, 1),
		math.clamp(color.G * amount, 0, 1),
		math.clamp(color.B * amount, 0, 1)
	)
end

local function shadeOf(look: Look): number
	return if look.seed then 0.88 + Random.new(look.seed):NextNumber() * 0.24 else 1
end

-- Each squad gets its own muted color, spread around the color wheel.
function Outfit.squadColor(squadId: number): Color3
	return Color3.fromHSV((squadId * 0.618034) % 1, 0.62, 0.72)
end

-- What a combatant should be wearing right now.
function Outfit.lookOf(c: { id: string, legendId: string, squadId: number, inMatch: boolean }): Look
	return {
		legend = if Legends.exists(c.legendId) then c.legendId else Legends.DEFAULT,
		squadColor = if c.inMatch and c.squadId > 0 then Outfit.squadColor(c.squadId) else nil,
		seed = tonumber(string.match(c.id, "%d+")) or 1,
	}
end

-- The body to load. `plain` leaves out the body package, for when Roblox
-- can't deliver it: same colors and build, but the default blocky limbs.
function Outfit.description(look: Look, plain: boolean?): HumanoidDescription
	local kit = kitOf(look)
	local d = Instance.new("HumanoidDescription")
	if not plain then
		local body = BODIES[kit.body]
		d.Head = body.head
		d.Torso = body.torso
		d.LeftArm = body.leftArm
		d.RightArm = body.rightArm
		d.LeftLeg = body.leftLeg
		d.RightLeg = body.rightLeg
	end
	d.HeightScale = kit.height
	d.WidthScale = kit.width
	d.DepthScale = kit.depth
	d.HeadScale = kit.head
	d.BodyTypeScale = kit.slender
	d.ProportionScale = kit.narrow
	d.HeadColor = MASK
	d.TorsoColor = kit.jacket
	d.LeftArmColor = kit.jacket
	d.RightArmColor = kit.jacket
	d.LeftLegColor = kit.pants
	d.RightLegColor = kit.pants
	return d
end

--------------------------------------------------------------------------------
-- Clothes: color and material on the body itself
--------------------------------------------------------------------------------
local CLOTH = Enum.Material.Fabric
local LEATHER = Enum.Material.Leather

-- body part -> which piece of clothing covers it (R15 names, then R6)
local WORN: { [string]: "jacket" | "pants" | "gloves" | "boots" } = {
	UpperTorso = "jacket",
	LowerTorso = "pants",
	LeftUpperArm = "jacket",
	RightUpperArm = "jacket",
	LeftLowerArm = "jacket",
	RightLowerArm = "jacket",
	LeftHand = "gloves",
	RightHand = "gloves",
	LeftUpperLeg = "pants",
	RightUpperLeg = "pants",
	LeftLowerLeg = "pants",
	RightLowerLeg = "pants",
	LeftFoot = "boots",
	RightFoot = "boots",
	Torso = "jacket",
	["Left Arm"] = "jacket",
	["Right Arm"] = "jacket",
	["Left Leg"] = "pants",
	["Right Leg"] = "pants",
}

local function clothe(model: Model, kit: Kit, amount: number)
	for _, d in model:GetChildren() do
		if d:IsA("BodyColors") or d:IsA("Clothing") or d:IsA("ShirtGraphic") or d:IsA("Accessory") then
			-- BodyColors would paint over the clothes again
			d:Destroy()
		elseif d:IsA("BasePart") then
			local piece = WORN[d.Name]
			if piece == "jacket" then
				d.Color = shade(kit.jacket, amount)
				d.Material = CLOTH
			elseif piece == "pants" then
				d.Color = shade(kit.pants, amount)
				d.Material = CLOTH
			elseif piece == "gloves" then
				d.Color = GLOVES
				d.Material = LEATHER
			elseif piece == "boots" then
				d.Color = BOOTS
				d.Material = LEATHER
			end
		end
	end
	local head = model:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		head.Color = MASK
		head.Material = CLOTH
		for _, d in head:GetChildren() do
			if d:IsA("Decal") or d:IsA("SurfaceAppearance") then
				d:Destroy() -- the smile
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Gear: parts welded to the body
--------------------------------------------------------------------------------
type Shape = "block" | "ball" | "tube"
type Rig = { gear: Model, model: Model, kit: Kit, amount: number, accent: Color3 }

local function limbOf(model: Model, r15: string, r6: string?): BasePart?
	local p = model:FindFirstChild(r15) or (if r6 then model:FindFirstChild(r6) else nil)
	return if p and p:IsA("BasePart") then p else nil
end

-- One piece of gear. `offset` is in the limb's frame: X right, Y up, -Z is
-- the front. A tube stands along Y (size = diameter, height, diameter).
local function add(rig: Rig, limb: BasePart, shape: Shape, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material, shadow: boolean?): Part
	local p = Instance.new("Part")
	p.Name = "Gear"
	if shape == "tube" then
		p.Shape = Enum.PartType.Cylinder
		p.Size = Vector3.new(size.Y, size.X, size.Z)
		p.CFrame = limb.CFrame * offset * CFrame.Angles(0, 0, math.rad(90))
	else
		p.Size = size
		p.CFrame = limb.CFrame * offset
	end
	if shape == "ball" then
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = p
	end
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Massless = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = shadow == true
	local w = Instance.new("WeldConstraint")
	w.Part0 = limb
	w.Part1 = p
	w.Parent = p
	p.Parent = rig.gear
	return p
end

local function vest(rig: Rig)
	local torso = limbOf(rig.model, "UpperTorso", "Torso")
	if not torso then
		return
	end
	local w, h, d = torso.Size.X, torso.Size.Y, torso.Size.Z
	local kit = rig.kit
	local plate = shade(kit.plate, rig.amount)
	local thick = if kit.heavy then 0.32 else 0.2
	local front = -(d / 2 + thick / 2 - 0.02)
	-- chest and back plates, a band around the ribs, shoulder straps
	add(rig, torso, "block", Vector3.new(w * 0.78, h * 0.74, thick), CFrame.new(0, h * 0.06, front), plate, CLOTH, true)
	add(rig, torso, "block", Vector3.new(w * 0.78, h * 0.74, thick), CFrame.new(0, h * 0.06, -front), plate, CLOTH, true)
	add(rig, torso, "block", Vector3.new(w * 1.05, h * 0.3, d * 1.06), CFrame.new(0, -h * 0.16, 0), shade(kit.strap, rig.amount), CLOTH)
	for _, side in { -1, 1 } do
		add(rig, torso, "block", Vector3.new(w * 0.14, 0.08, d + thick * 1.6), CFrame.new(side * w * 0.27, h * 0.5 + 0.02, 0), kit.strap, CLOTH)
	end
	-- magazine pouches, and a strip in the legend's color
	for _, x in { -0.25, 0, 0.25 } do
		add(rig, torso, "block", Vector3.new(w * 0.2, h * 0.3, 0.2), CFrame.new(w * x, -h * 0.2, front - thick / 2 - 0.08), kit.strap, CLOTH)
	end
	add(rig, torso, "block", Vector3.new(w * 0.24, h * 0.07, 0.05), CFrame.new(-w * 0.2, h * 0.3, front - thick / 2 - 0.02), rig.accent, CLOTH)
	-- a radio on the left shoulder
	add(rig, torso, "block", Vector3.new(0.2, 0.34, 0.16), CFrame.new(-w * 0.4, h * 0.36, front), rgb(30, 31, 33), Enum.Material.SmoothPlastic)
	add(rig, torso, "tube", Vector3.new(0.04, 0.5, 0.04), CFrame.new(-w * 0.44, h * 0.36 + 0.4, front), rgb(24, 24, 25), Enum.Material.SmoothPlastic)
end

local function belt(rig: Rig)
	local hips = limbOf(rig.model, "LowerTorso")
	if hips then
		local w, h, d = hips.Size.X, hips.Size.Y, hips.Size.Z
		add(rig, hips, "block", Vector3.new(w * 1.05, math.min(h, 0.26), d * 1.08), CFrame.new(0, h * 0.1, 0), rgb(46, 38, 30), LEATHER)
		add(rig, hips, "block", Vector3.new(w * 0.22, 0.34, 0.24), CFrame.new(-w * 0.36, 0, d * 0.5 + 0.08), rig.kit.strap, CLOTH)
	end
	local thigh = limbOf(rig.model, "RightUpperLeg")
	if thigh then
		local w, h = thigh.Size.X, thigh.Size.Y
		add(rig, thigh, "block", Vector3.new(0.18, h * 0.5, 0.36), CFrame.new(w / 2 + 0.06, h * 0.06, 0) * CFrame.Angles(math.rad(-8), 0, 0), rgb(32, 31, 30), LEATHER)
	end
	for _, name in { "LeftLowerLeg", "RightLowerLeg" } do
		local shin = limbOf(rig.model, name)
		if shin then
			local w, h, d = shin.Size.X, shin.Size.Y, shin.Size.Z
			add(rig, shin, "block", Vector3.new(w * 0.78, h * 0.32, 0.16), CFrame.new(0, h * 0.4, -(d / 2 + 0.04)), rgb(44, 43, 41), Enum.Material.SmoothPlastic)
		end
	end
end

local function arms(rig: Rig, squadColor: Color3?)
	for _, side in { "Left", "Right" } do
		local upper = limbOf(rig.model, `{side}UpperArm`, `{side} Arm`)
		if not upper then
			continue
		end
		local w, h, d = upper.Size.X, upper.Size.Y, upper.Size.Z
		if squadColor then
			add(rig, upper, "block", Vector3.new(w * 1.06, h * 0.2, d * 1.06), CFrame.new(0, -h * 0.08, 0), squadColor, CLOTH)
		end
		if rig.kit.heavy then
			-- shoulder plates, tipped outward
			local out = if side == "Left" then -1 else 1
			add(
				rig,
				upper,
				"ball",
				Vector3.new(w * 1.5, h * 0.72, d * 1.45),
				CFrame.new(out * w * 0.12, h * 0.34, 0) * CFrame.Angles(0, 0, math.rad(-14 * out)),
				shade(rig.kit.plate, rig.amount),
				Enum.Material.Metal,
				true
			)
		end
	end
end

-- Heads are a mesh about 1.2 studs across; old ones are a (2, 1, 1) part.
local function headSize(head: BasePart): Vector3
	return if head:IsA("MeshPart") then head.Size else Vector3.new(1.2, 1.2, 1.2) * head.Size.Y
end

local function helmet(rig: Rig)
	local head = limbOf(rig.model, "Head")
	if not head then
		return
	end
	local s = headSize(head)
	local kind = rig.kit.helmet
	local shell = shade(rig.kit.plate, rig.amount * 1.08)
	local black = rgb(26, 27, 29)
	local function at(x: number, y: number, z: number): CFrame
		return CFrame.new(x * s.X, y * s.Y, z * s.Z)
	end
	local function size(x: number, y: number, z: number): Vector3
		return Vector3.new(x * s.X, y * s.Y, z * s.Z)
	end
	local function earCups(diameter: number)
		for _, side in { -1, 1 } do
			add(rig, head, "tube", Vector3.new(diameter, 0.2, diameter), at(side * 0.58, -0.04, 0.02) * CFrame.Angles(0, 0, math.rad(90)), black, Enum.Material.SmoothPlastic)
		end
	end
	-- goggles: a rubber frame with a tinted lens
	local function goggles(y: number, height: number)
		add(rig, head, "block", size(0.94, height + 0.1, 0.16), at(0, y, -0.54), black, Enum.Material.SmoothPlastic)
		local lens = add(rig, head, "block", size(0.8, height, 0.08), at(0, y, -0.62), rig.accent, Enum.Material.Glass)
		lens.Transparency = 0.15
		lens.Reflectance = 0.15
	end

	if kind == "combat" then
		add(rig, head, "ball", size(1.24, 0.98, 1.3), at(0, 0.26, 0.04), shell, Enum.Material.SmoothPlastic, true)
		add(rig, head, "block", size(0.2, 0.16, 0.14), at(0, 0.36, -0.62), black, Enum.Material.Metal)
		goggles(0.04, 0.26)
		earCups(0.46)
	elseif kind == "heavy" then
		add(rig, head, "ball", size(1.34, 1.2, 1.4), at(0, 0.16, 0.03), shell, Enum.Material.Metal, true)
		-- a face plate with a narrow slit of a visor
		add(rig, head, "block", size(0.86, 0.56, 0.2), at(0, -0.24, -0.56) * CFrame.Angles(math.rad(-8), 0, 0), shell, Enum.Material.Metal, true)
		local slit = add(rig, head, "block", size(0.84, 0.12, 0.14), at(0, 0.1, -0.68), rig.accent, Enum.Material.Glass)
		slit.Reflectance = 0.2
		add(rig, head, "block", size(1.02, 0.3, 0.3), at(0, -0.36, 0.5), rig.kit.strap, CLOTH)
	elseif kind == "runner" then
		add(rig, head, "ball", size(1.16, 0.84, 1.24), at(0, 0.3, 0.05), shell, Enum.Material.SmoothPlastic, true)
		goggles(0.06, 0.3)
		earCups(0.4)
		-- half mask over the mouth
		add(rig, head, "block", size(0.6, 0.3, 0.16), at(0, -0.26, -0.52), black, Enum.Material.SmoothPlastic)
	elseif kind == "hood" then
		-- a cowl set back from the face, bunched at the neck
		add(rig, head, "ball", size(1.36, 1.3, 1.24), at(0, 0.1, 0.16), shade(rig.kit.jacket, rig.amount * 0.82), CLOTH, true)
		add(rig, head, "ball", size(1.5, 0.44, 1.5), at(0, -0.48, 0.06), shade(rig.kit.jacket, rig.amount * 0.82), CLOTH)
		add(rig, head, "block", size(0.86, 0.3, 0.12), at(0, 0.06, -0.5), black, Enum.Material.SmoothPlastic)
		for _, side in { -1, 1 } do
			-- two round lenses
			local lens = add(rig, head, "tube", Vector3.new(0.26, 0.12, 0.26), at(side * 0.2, 0.06, -0.58) * CFrame.Angles(math.rad(90), 0, 0), rig.accent, Enum.Material.Glass)
			lens.Reflectance = 0.2
			-- filters on the mask
			add(rig, head, "tube", Vector3.new(0.24, 0.16, 0.24), at(side * 0.28, -0.26, -0.52) * CFrame.Angles(0, 0, math.rad(90)), METAL, Enum.Material.Metal)
		end
		add(rig, head, "block", size(0.44, 0.3, 0.22), at(0, -0.24, -0.54), black, Enum.Material.SmoothPlastic)
	else
		-- a leather flying cap, goggles pushed up, a scarf
		add(rig, head, "ball", size(1.16, 1.12, 1.18), at(0, 0.12, 0.06), rgb(84, 60, 40), LEATHER, true)
		goggles(0.32, 0.22)
		earCups(0.52)
		add(rig, head, "ball", size(1.32, 0.42, 1.32), at(0, -0.5, 0), shade(rig.accent, 0.62), CLOTH)
		add(rig, head, "block", size(0.26, 0.5, 0.1), at(0.3, -0.72, 0.52) * CFrame.Angles(math.rad(14), 0, math.rad(-10)), shade(rig.accent, 0.62), CLOTH)
	end
end

local function pack(rig: Rig)
	local torso = limbOf(rig.model, "UpperTorso", "Torso")
	local kind = rig.kit.pack
	if not torso or kind == "none" then
		return
	end
	local w, h, d = torso.Size.X, torso.Size.Y, torso.Size.Z
	local z = d / 2 + (if rig.kit.heavy then 0.3 else 0.18)
	local cloth = shade(rig.kit.strap, rig.amount * 1.25)
	local function body(width: number, height: number, depth: number, color: Color3, material: Enum.Material): number
		add(rig, torso, "block", Vector3.new(w * width, h * height, depth), CFrame.new(0, 0, z + depth / 2), color, material, true)
		return z + depth
	end
	if kind == "cells" then
		-- two power cells for the arc gear
		local back = body(0.62, 0.72, 0.24, cloth, CLOTH)
		for _, side in { -1, 1 } do
			local x = side * w * 0.17
			add(rig, torso, "tube", Vector3.new(0.3, h * 0.66, 0.3), CFrame.new(x, 0, back + 0.1), METAL, Enum.Material.Metal, true)
			add(rig, torso, "tube", Vector3.new(0.31, 0.08, 0.31), CFrame.new(x, h * 0.2, back + 0.1), rig.accent, Enum.Material.Neon)
		end
	elseif kind == "antenna" then
		body(0.6, 0.66, 0.26, cloth, CLOTH)
		add(rig, torso, "tube", Vector3.new(0.05, 1.7, 0.05), CFrame.new(w * 0.24, h * 0.5 + 0.55, z + 0.12) * CFrame.Angles(0, 0, math.rad(-6)), rgb(28, 28, 30), Enum.Material.Metal)
		add(rig, torso, "tube", Vector3.new(0.05, 1.1, 0.05), CFrame.new(w * 0.14, h * 0.5 + 0.3, z + 0.12), rgb(28, 28, 30), Enum.Material.Metal)
		add(rig, torso, "tube", Vector3.new(0.5, 0.06, 0.5), CFrame.new(-w * 0.16, h * 0.34, z + 0.3) * CFrame.Angles(math.rad(70), 0, 0), METAL, Enum.Material.Metal)
	elseif kind == "medic" then
		local back = body(0.82, 0.9, 0.5, cloth, CLOTH)
		add(rig, torso, "tube", Vector3.new(0.36, w * 0.8, 0.36), CFrame.new(0, h * 0.5 + 0.1, z + 0.25) * CFrame.Angles(0, 0, math.rad(90)), rgb(150, 146, 128), CLOTH, true)
		-- a green plus, the pharmacy kind
		add(rig, torso, "block", Vector3.new(0.52, 0.16, 0.04), CFrame.new(0, 0.05, back + 0.01), rig.accent, CLOTH)
		add(rig, torso, "block", Vector3.new(0.16, 0.52, 0.04), CFrame.new(0, 0.05, back + 0.015), rig.accent, CLOTH)
	elseif kind == "bulwark" then
		-- folded cover plates
		body(0.86, 0.86, 0.34, METAL, Enum.Material.DiamondPlate)
		for _, side in { -1, 1 } do
			add(rig, torso, "tube", Vector3.new(0.2, h * 0.9, 0.2), CFrame.new(side * w * 0.34, 0.06, z + 0.4), rgb(50, 48, 46), Enum.Material.Metal)
		end
		add(rig, torso, "block", Vector3.new(w * 0.5, 0.1, 0.06), CFrame.new(0, h * 0.24, z + 0.36), rig.accent, Enum.Material.SmoothPlastic)
	else
		-- a folded glider and its little turbine
		local back = body(0.44, 0.62, 0.28, cloth, CLOTH)
		add(rig, torso, "tube", Vector3.new(0.42, h * 0.5, 0.42), CFrame.new(0, -h * 0.04, back + 0.1), METAL, Enum.Material.Metal, true)
		for _, side in { -1, 1 } do
			add(
				rig,
				torso,
				"block",
				Vector3.new(0.1, h * 1.15, 0.42),
				CFrame.new(side * w * 0.34, h * 0.04, back) * CFrame.Angles(0, 0, math.rad(-16 * side)),
				shade(rig.accent, 0.78),
				CLOTH,
				true
			)
		end
	end
end

-- Dresses a character model. Call once the body has its final size.
function Outfit.dress(model: Model, look: Look)
	local old = model:FindFirstChild("Gear")
	if old then
		old:Destroy()
	end
	local kit = kitOf(look)
	local amount = shadeOf(look)
	local legend = Legends.get(look.legend)
	local accent = if legend then legend.color else rgb(150, 156, 160)
	-- full-strength legend colors belong in the HUD; on cloth they are faded
	local h, s, v = accent:ToHSV()
	clothe(model, kit, amount)

	local gear = Instance.new("Model")
	gear.Name = "Gear"
	local rig: Rig = { gear = gear, model = model, kit = kit, amount = amount, accent = Color3.fromHSV(h, s * 0.75, v * 0.85) }
	vest(rig)
	belt(rig)
	arms(rig, look.squadColor)
	helmet(rig)
	pack(rig)
	gear.Parent = model
end

-- Changes a living character into another legend. Yields.
function Outfit.change(model: Model, look: Look)
	local old = model:FindFirstChild("Gear")
	if old then
		old:Destroy() -- it hangs on limbs that are about to be replaced
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		for _, plain in { false, true } do
			local ok = pcall(function()
				humanoid:ApplyDescriptionAsync(Outfit.description(look, plain))
			end)
			if ok then
				break
			end
		end
	end
	if model.Parent then
		Outfit.dress(model, look)
	end
end

return Outfit
