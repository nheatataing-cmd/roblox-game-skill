--!strict
-- Things every client draws for itself from replicated state:
--  * the ring wall (rebuilt from MatchState numbers every frame it moves)
--  * the drop ship flying its path
--  * procedural poses: downed (prone), crouch, slide, skydive
--  * hit reactions layered on top (BodyMotion springs on root, waist, neck)
--  * teammate outlines and nameplates

local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Legends = require(Shared.Defs.Legends)
local BodyMotion = require(script.Parent.BodyMotion)
local State = require(script.Parent.State)
local Theme = require(script.Parent.Parent.UI.Theme)

local WorldVisuals = {}

--------------------------------------------------------------------------------
-- Ring wall
--------------------------------------------------------------------------------
local SEGMENTS = 72
local WALL_HEIGHT = 1600
local wallFolder = Instance.new("Folder")
wallFolder.Name = "RingWall"
local segments: { Part } = {}
local lastCircle = Vector3.new(math.huge, 0, 0)

local tint = Instance.new("ColorCorrectionEffect")
tint.Name = "RingTint"
tint.Enabled = false
tint.TintColor = Color3.fromRGB(255, 190, 170)
tint.Saturation = -0.25
tint.Contrast = 0.1

local function buildWall()
	wallFolder.Parent = State.fxFolder
	for i = 1, SEGMENTS do
		local p = Instance.new("Part")
		p.Name = "Wall"
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Material = Enum.Material.ForceField
		p.Color = Theme.colors.ring
		p.Transparency = 0
		p.Size = Vector3.new(1, WALL_HEIGHT, 1)
		p.Parent = wallFolder
		segments[i] = p
	end
	tint.Parent = Lighting
end

local function updateWall()
	local cx, cz, r = State.ringCircle()
	if not cx or not cz or not r then
		if wallFolder.Parent then
			wallFolder.Parent = nil
		end
		tint.Enabled = false
		return
	end
	if not wallFolder.Parent then
		wallFolder.Parent = State.fxFolder
	end
	local key = Vector3.new(cx, cz, r)
	if (key - lastCircle).Magnitude > 0.05 then
		lastCircle = key
		local radius = math.max(r, 2)
		local width = 2 * math.pi * radius / SEGMENTS * 1.04
		local y = WALL_HEIGHT / 2 - 200
		for i, p in segments do
			local a = (i - 1) / SEGMENTS * 2 * math.pi
			local pos = Vector3.new(cx + math.cos(a) * radius, y, cz + math.sin(a) * radius)
			p.Size = Vector3.new(width, WALL_HEIGHT, 0.6)
			p.CFrame = CFrame.lookAt(pos, Vector3.new(cx, y, cz))
		end
	end
	local root = State.root()
	local outside = false
	if root then
		local dx, dz = root.Position.X - cx, root.Position.Z - cz
		outside = dx * dx + dz * dz > r * r
	end
	tint.Enabled = outside and State.inMatch()
	State.outsideRing = tint.Enabled
end

--------------------------------------------------------------------------------
-- Drop ship
--------------------------------------------------------------------------------
local ship: Model? = nil

local function shipPart(model: Model, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Size = size
	p.Color = color
	p.Material = material or Enum.Material.Metal
	p.CFrame = offset
	p.Parent = model
	return p
end

local function buildShip(): Model
	local model = Instance.new("Model")
	model.Name = "DropShip"
	local hull = Color3.fromRGB(70, 76, 88)
	local dark = Color3.fromRGB(36, 40, 48)
	local glow = Color3.fromRGB(255, 140, 60)
	local body = shipPart(model, Vector3.new(26, 18, 90), CFrame.new(), hull)
	shipPart(model, Vector3.new(20, 12, 20), CFrame.new(0, 2, -52), hull)
	shipPart(model, Vector3.new(14, 6, 10), CFrame.new(0, 4, -64), Color3.fromRGB(120, 200, 255), Enum.Material.Glass)
	shipPart(model, Vector3.new(110, 3, 26), CFrame.new(0, 2, 6), dark)
	shipPart(model, Vector3.new(3, 22, 18), CFrame.new(0, 18, 38), dark)
	shipPart(model, Vector3.new(40, 2, 12), CFrame.new(0, 26, 40), dark)
	for _, x in { -44, -24, 24, 44 } do
		shipPart(model, Vector3.new(8, 8, 18), CFrame.new(x, -2, 14), dark)
		local engine = shipPart(model, Vector3.new(6, 6, 2), CFrame.new(x, -2, 24), glow, Enum.Material.Neon)
		local light = Instance.new("PointLight")
		light.Color = glow
		light.Range = 30
		light.Brightness = 2
		light.Parent = engine
	end
	-- open bay door underneath
	shipPart(model, Vector3.new(14, 1, 30), CFrame.new(0, -9.6, 10), Color3.fromRGB(20, 22, 26))
	model.PrimaryPart = body
	model.Parent = State.fxFolder
	return model
end

local function updateShip()
	local now = State.now()
	local t0 = State.num("ShipT0")
	local duration = State.num("ShipDuration")
	if not State.shipActive() or duration <= 0 or now > t0 + duration + 1 then
		if ship then
			ship:Destroy()
			ship = nil
		end
		return
	end
	local pos = State.shipPosition(now)
	if not pos then
		return
	end
	local model = ship or buildShip()
	ship = model
	local dir = State.shipDirection()
	model:PivotTo(CFrame.lookAt(pos + Vector3.new(0, 14, 0), pos + Vector3.new(0, 14, 0) + dir))
end

--------------------------------------------------------------------------------
-- Poses
--------------------------------------------------------------------------------
-- A joint we write on top of the animation. `written` remembers our last
-- value: if the animation didn't overwrite it since, we start again from
-- `base` instead of stacking offsets frame after frame.
type JointWriter = { joint: Motor6D, base: CFrame, written: CFrame? }
type Pose = { joint: Motor6D, current: CFrame, base: CFrame, written: CFrame?, waist: JointWriter?, neck: JointWriter? }
local poses: { [Model]: Pose } = {}

local function findJoint(model: Model, partName: string, jointName: string): Motor6D?
	local p = model:FindFirstChild(partName)
	local j = if p then p:FindFirstChild(jointName) else nil
	return if j and j:IsA("Motor6D") then j else nil
end

local function writer(joint: Motor6D?): JointWriter?
	if not joint then
		return nil
	end
	return { joint = joint, base = CFrame.identity, written = nil }
end

-- Applies a rotation in the joint's own frame (rotation part of C0).
local function applyJoint(w: JointWriter, offset: CFrame?)
	if not w.joint.Parent then
		return
	end
	local base = w.joint.Transform
	if w.written and base == w.written then
		base = w.base
	end
	w.base = base
	if not offset then
		if w.written then
			w.joint.Transform = base
			w.written = nil
		end
		return
	end
	local r = w.joint.C0.Rotation
	local final = r:Inverse() * offset * r * base
	w.joint.Transform = final
	w.written = final
end

local function rootJoint(model: Model): Motor6D?
	local lower = model:FindFirstChild("LowerTorso")
	local j = if lower then lower:FindFirstChild("Root") else nil
	if j and j:IsA("Motor6D") then
		return j
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	j = if root then root:FindFirstChild("RootJoint") else nil
	if j and j:IsA("Motor6D") then
		return j
	end
	return nil
end

-- Offset to apply in the root part's own space.
local function targetPose(model: Model): CFrame
	local hum = model:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health <= 0 then
		return CFrame.new()
	end
	if model:GetAttribute("Downed") == true then
		return CFrame.new(0, -2.3, 0) * CFrame.Angles(math.rad(-78), 0, 0)
	end
	local move = if model == State.character() then State.moveMode else model:GetAttribute("Move")
	if move == "crouch" then
		return CFrame.new(0, -1.1, 0) * CFrame.Angles(math.rad(-14), 0, 0)
	elseif move == "slide" then
		return CFrame.new(0, -1.6, 0) * CFrame.Angles(math.rad(32), 0, 0)
	elseif move == "skydive" then
		return CFrame.Angles(math.rad(-72), 0, 0)
	end
	return CFrame.new()
end

local function updatePoses(dt: number)
	local seen: { [Model]: boolean } = {}
	local k = math.min(1, dt * 12)
	for _, model in State.characters() do
		seen[model] = true
		local pose = poses[model]
		if not pose then
			local joint = rootJoint(model)
			if not joint then
				continue
			end
			local created: Pose = {
				joint = joint,
				current = CFrame.new(),
				base = CFrame.new(),
				written = nil,
				waist = writer(findJoint(model, "UpperTorso", "Waist")),
				neck = writer(findJoint(model, "Head", "Neck") or findJoint(model, "Torso", "Neck")),
			}
			pose = created
			poses[model] = created
		end
		local p = pose :: Pose
		if not p.joint.Parent then
			poses[model] = nil
			continue
		end
		local target = targetPose(model)
		p.current = p.current:Lerp(target, k)
		if p.current:FuzzyEq(CFrame.identity, 1e-3) then
			p.current = CFrame.identity
		end
		-- hit reactions ride on top of the pose
		local rootHit, waistHit, neckHit = BodyMotion.offsets(model, dt)
		local offset: CFrame? = if p.current == CFrame.identity then nil else p.current
		if rootHit then
			offset = if offset then offset * rootHit else rootHit
		end
		-- If no animation rewrote the joint since our last write, start from
		-- the pose we saw before writing, or the offset would pile up.
		local base = p.joint.Transform
		local written = p.written
		if written and base == written then
			base = p.base
		end
		p.base = base
		if not offset then
			if written then
				p.joint.Transform = base
				p.written = nil
			end
		else
			-- Apply the offset in the root part's space: T = C0^-1 * D * C0 * anim
			local c0 = p.joint.C0
			local final = c0:Inverse() * offset * c0 * base
			p.joint.Transform = final
			p.written = final
		end
		if p.waist then
			applyJoint(p.waist, waistHit)
		end
		if p.neck then
			applyJoint(p.neck, neckHit)
		end
	end
	for model in poses do
		if not seen[model] then
			poses[model] = nil
			BodyMotion.forget(model)
		end
	end
end

--------------------------------------------------------------------------------
-- Teammates: outlines through walls and a nameplate
--------------------------------------------------------------------------------
type Mate = { highlight: Highlight, gui: BillboardGui, name: TextLabel, health: Theme.Bar, shield: Theme.Bar }
local mates: { [Model]: Mate } = {}

local function makeMate(model: Model): Mate?
	local head = model:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") then
		return nil
	end
	local h = Instance.new("Highlight")
	h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	h.FillTransparency = 1
	h.OutlineColor = Theme.colors.teammate
	h.OutlineTransparency = 0.35
	h.Adornee = model
	h.Parent = State.fxFolder

	local gui = Theme.make("BillboardGui", {
		Size = UDim2.fromOffset(140, 40),
		StudsOffset = Vector3.new(0, 2.6, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 600,
		Adornee = head,
		Parent = State.fxFolder,
	})
	local name = Theme.text(gui, "", 14, {
		Size = UDim2.new(1, 0, 0, 18),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = Theme.colors.teammate,
		TextStrokeTransparency = 0.4,
	})
	local shield = Theme.bar(gui, {
		Position = UDim2.fromOffset(20, 21),
		Size = UDim2.new(1, -40, 0, 4),
	}, Color3.new(1, 1, 1))
	local health = Theme.bar(gui, {
		Position = UDim2.fromOffset(20, 27),
		Size = UDim2.new(1, -40, 0, 5),
	}, Theme.colors.health)
	return { highlight = h, gui = gui, name = name, health = health, shield = shield }
end

local function dropMate(model: Model)
	local m = mates[model]
	if m then
		m.highlight:Destroy()
		m.gui:Destroy()
		mates[model] = nil
	end
end

local function updateMates()
	local seen: { [Model]: boolean } = {}
	for _, model in State.teammates() do
		local hum = model:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 then
			seen[model] = true
			local m = mates[model] or makeMate(model)
			if m then
				mates[model] = m
				local downed = model:GetAttribute("Downed") == true
				local display = model:GetAttribute("DisplayName")
				local legend = Legends.get(tostring(model:GetAttribute("Legend") or ""))
				local label = if type(display) == "string" then display else model.Name
				if legend then
					label ..= "  ·  " .. legend.name
				end
				m.name.Text = if downed then label .. "  [DOWNED]" else label
				m.name.TextColor3 = if downed then Theme.colors.bad else Theme.colors.teammate
				m.highlight.OutlineColor = if downed then Theme.colors.bad else Theme.colors.teammate
				local maxShield = model:GetAttribute("MaxShield")
				local shield = model:GetAttribute("Shield")
				if type(maxShield) == "number" and maxShield > 0 and type(shield) == "number" then
					m.shield.frame.Visible = true
					m.shield.set(shield / maxShield)
				else
					m.shield.frame.Visible = false
				end
				m.health.set(hum.Health / math.max(1, hum.MaxHealth), if downed then Theme.colors.bad else Theme.colors.health)
			end
		end
	end
	for model in mates do
		if not seen[model] then
			dropMate(model)
		end
	end
end

--------------------------------------------------------------------------------
function WorldVisuals.init()
	buildWall()
	RunService.RenderStepped:Connect(function()
		updateWall()
		updateShip()
	end)
	-- after animations, before physics: our pose sits on top of the animation
	RunService.Stepped:Connect(function(_, dt)
		updatePoses(dt)
	end)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 0.2 then
			acc = 0
			updateMates()
		end
	end)
end

return WorldVisuals
