--!strict
-- Visual effects: bullet tracers, muzzle flashes, impacts, explosions,
-- ability visuals, damage numbers and reveal highlights. Everything here is
-- local and cosmetic; parts live in workspace.ClientFx and never collide or
-- block raycasts.

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local WeaponDefs = require(Shared.Defs.Weapons)
local Rarity = require(Shared.Defs.Rarity)
local State = require(script.Parent.State)
local CameraController = require(script.Parent.CameraController)
local BodyMotion = require(script.Parent.BodyMotion)
local Sounds = require(script.Parent.Sounds)

local Effects = {}

local TRACER_SPEED = 1100
local TRACER_LENGTH = 7

type Tracer = { part: Part, from: Vector3, dir: Vector3, length: number, traveled: number }
local tracers: { Tracer } = {}
local pool: { Part } = {}

local function basePart(size: Vector3, color: Color3, material: Enum.Material?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = material or Enum.Material.Neon
	p.Color = color
	p.Size = size
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	return p
end

local function asModel(value: any): Model?
	if typeof(value) == "Instance" and (value :: Instance):IsA("Model") then
		return value :: Model
	end
	return nil
end

local function fadeOut(p: BasePart, seconds: number, endSize: Vector3?)
	local goal: { [string]: any } = { Transparency = 1 }
	if endSize then
		goal.Size = endSize
	end
	TweenService:Create(p, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal):Play()
	Debris:AddItem(p, seconds + 0.05)
end

--------------------------------------------------------------------------------
-- Tracers
--------------------------------------------------------------------------------
local function takeTracerPart(color: Color3): Part
	local p: Part = table.remove(pool) or basePart(Vector3.new(0.09, 0.09, TRACER_LENGTH), color)
	p.Color = color
	p.Transparency = 0.1
	p.Parent = State.fxFolder
	return p
end

function Effects.tracer(from: Vector3, to: Vector3, color: Color3?)
	local d = to - from
	local length = d.Magnitude
	if length < 1 then
		return
	end
	if #tracers > 120 then
		return
	end
	table.insert(tracers, {
		part = takeTracerPart(color or Color3.fromRGB(255, 214, 130)),
		from = from,
		dir = d.Unit,
		length = length,
		traveled = 0,
	})
end

local function updateTracers(dt: number)
	for i = #tracers, 1, -1 do
		local t = tracers[i]
		t.traveled += TRACER_SPEED * dt
		local head = math.min(t.traveled, t.length)
		local tail = math.max(0, head - TRACER_LENGTH)
		if tail >= t.length - 0.05 then
			t.part.Parent = nil
			if #pool < 80 then
				table.insert(pool, t.part)
			else
				t.part:Destroy()
			end
			table.remove(tracers, i)
		else
			local segment = math.max(0.1, head - tail)
			local a = t.from + t.dir * tail
			local b = t.from + t.dir * head
			t.part.Size = Vector3.new(0.09, 0.09, segment)
			t.part.CFrame = CFrame.lookAt((a + b) / 2, b + t.dir * 0.01)
		end
	end
end

function Effects.muzzleFlash(position: Vector3, color: Color3?)
	local p = basePart(Vector3.new(0.6, 0.6, 0.6), color or Color3.fromRGB(255, 200, 110))
	p.Shape = Enum.PartType.Ball
	p.CFrame = CFrame.new(position)
	p.Transparency = 0.15
	local light = Instance.new("PointLight")
	light.Color = p.Color
	light.Range = 10
	light.Brightness = 3
	light.Parent = p
	p.Parent = State.fxFolder
	fadeOut(p, 0.06, Vector3.new(0.2, 0.2, 0.2))
end

function Effects.impact(position: Vector3, normal: Vector3?, hitInstance: Instance?)
	local isBody = hitInstance ~= nil and State.characterOf(hitInstance) ~= nil
	local color = if isBody then Color3.fromRGB(255, 70, 50) else Color3.fromRGB(255, 230, 170)
	local p = basePart(Vector3.new(0.35, 0.35, 0.35), color)
	p.Shape = Enum.PartType.Ball
	p.CFrame = CFrame.new(position + (normal or Vector3.zero) * 0.1)
	p.Parent = State.fxFolder
	fadeOut(p, 0.14, Vector3.new(0.9, 0.9, 0.9))
end

local function weaponColor(weaponId: any): Color3
	if type(weaponId) == "string" then
		local def = WeaponDefs.get(weaponId)
		if def then
			return def.accentColor:Lerp(Color3.new(1, 1, 1), 0.4)
		end
	end
	return Color3.fromRGB(255, 214, 130)
end

function Effects.localShot(from: Vector3, ends: { Vector3 }, def: WeaponDefs.WeaponDef)
	local color = def.accentColor:Lerp(Color3.new(1, 1, 1), 0.4)
	for _, e in ends do
		Effects.tracer(from, e, color)
	end
	Effects.muzzleFlash(from)
end

local function muzzleOf(value: any): Vector3?
	local character = asModel(value)
	if not character then
		return nil
	end
	local tool = character:FindFirstChildOfClass("Tool")
	local handle = if tool then tool:FindFirstChild("Handle") else nil
	local att = if handle then handle:FindFirstChild("Muzzle") else nil
	if att and att:IsA("Attachment") then
		return att.WorldPosition
	end
	return nil
end

--------------------------------------------------------------------------------
-- Explosions and abilities
--------------------------------------------------------------------------------
function Effects.explosion(position: Vector3, radius: number)
	local ball = basePart(Vector3.new(2, 2, 2), Color3.fromRGB(255, 140, 50))
	ball.Shape = Enum.PartType.Ball
	ball.CFrame = CFrame.new(position)
	ball.Transparency = 0.1
	local light = Instance.new("PointLight")
	light.Color = ball.Color
	light.Range = radius * 2.5
	light.Brightness = 4
	light.Parent = ball
	ball.Parent = State.fxFolder
	fadeOut(ball, 0.35, Vector3.new(radius * 2, radius * 2, radius * 2))
	local smoke = basePart(Vector3.new(4, 4, 4), Color3.fromRGB(70, 66, 62), Enum.Material.SmoothPlastic)
	smoke.Shape = Enum.PartType.Ball
	smoke.CFrame = CFrame.new(position)
	smoke.Transparency = 0.3
	smoke.Parent = State.fxFolder
	fadeOut(smoke, 1.1, Vector3.new(radius * 1.6, radius * 1.6, radius * 1.6))
	Sounds.at("explosion", position)
	local root = State.root()
	if root then
		local dist = (root.Position - position).Magnitude
		local reach = radius * 4
		if dist < reach then
			CameraController.shake(0.05 * (1 - dist / reach))
		end
	end
end

function Effects.zap(from: Vector3, to: Vector3)
	local points = { from }
	local segments = 4
	for i = 1, segments - 1 do
		local p = from:Lerp(to, i / segments)
		table.insert(points, p + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 1.6)
	end
	table.insert(points, to)
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local d = b - a
		local p = basePart(Vector3.new(0.15, 0.15, d.Magnitude), Color3.fromRGB(120, 210, 255))
		p.CFrame = CFrame.lookAt((a + b) / 2, b)
		p.Parent = State.fxFolder
		fadeOut(p, 0.15)
	end
end

local function ring(position: Vector3, size: number, color: Color3, seconds: number)
	local disc = basePart(Vector3.new(0.4, 2, 2), color)
	disc.Shape = Enum.PartType.Cylinder
	disc.CFrame = CFrame.new(position) * CFrame.Angles(0, 0, math.rad(90))
	disc.Transparency = 0.35
	disc.Parent = State.fxFolder
	fadeOut(disc, seconds, Vector3.new(0.2, size, size))
end

local function burst(position: Vector3, color: Color3, size: number, seconds: number)
	local ball = basePart(Vector3.new(1, 1, 1), color)
	ball.Shape = Enum.PartType.Ball
	ball.CFrame = CFrame.new(position)
	ball.Transparency = 0.2
	ball.Parent = State.fxFolder
	fadeOut(ball, seconds, Vector3.new(size, size, size))
end

local function rootOf(value: any): BasePart?
	local character = asModel(value)
	return if character then State.rootOf(character) else nil
end

local function onAbility(data: { [string]: any })
	local kind = data.kind
	if kind == "arc_dash" then
		local r = rootOf(data.char)
		if r then
			burst(r.Position, Color3.fromRGB(110, 200, 255), 7, 0.3)
			for i = 1, 4 do
				task.delay(i * 0.04, function()
					if r.Parent then
						burst(r.Position, Color3.fromRGB(150, 225, 255), 3, 0.25)
					end
				end)
			end
		end
	elseif kind == "jet_burst" then
		local r = rootOf(data.char)
		if r then
			ring(r.Position - Vector3.new(0, 2.8, 0), 14, Color3.fromRGB(255, 170, 80), 0.45)
			burst(r.Position - Vector3.new(0, 3, 0), Color3.fromRGB(255, 200, 120), 5, 0.3)
		end
	elseif kind == "sonar" then
		local origin = data.origin
		local dir = data.dir
		local range = if type(data.range) == "number" then data.range else 90
		if typeof(origin) == "Vector3" and typeof(dir) == "Vector3" then
			local flat = Vector3.new(dir.X, 0, dir.Z)
			if flat.Magnitude < 1e-3 then
				flat = Vector3.new(0, 0, -1)
			end
			local base = CFrame.lookAt(origin, origin + flat.Unit)
			for i = -3, 3 do
				local d = (base * CFrame.Angles(0, math.rad(i * 9), 0)).LookVector
				local p = basePart(Vector3.new(0.12, 0.12, range), Color3.fromRGB(255, 150, 60))
				p.CFrame = CFrame.lookAt(origin + d * range / 2, origin + d * range)
				p.Transparency = 0.4
				p.Parent = State.fxFolder
				fadeOut(p, 0.6)
			end
			ring(origin - Vector3.new(0, 2, 0), range * 0.4, Color3.fromRGB(255, 150, 60), 0.6)
		end
	elseif kind == "barricade" then
		if typeof(data.pos) == "Vector3" then
			ring(data.pos, 16, Color3.fromRGB(200, 190, 170), 0.5)
		end
	elseif kind == "supply_marker" then
		local pos = data.pos
		if typeof(pos) == "Vector3" then
			local beam = basePart(Vector3.new(500, 1.2, 1.2), Color3.fromRGB(120, 230, 160))
			beam.Shape = Enum.PartType.Cylinder
			beam.CFrame = CFrame.new(pos + Vector3.new(0, 250, 0)) * CFrame.Angles(0, 0, math.rad(90))
			beam.Transparency = 0.45
			beam.Parent = State.fxFolder
			local landsAt = if type(data.landsAt) == "number" then data.landsAt else State.now() + 6
			task.delay(math.max(0.5, landsAt - State.now()) + 2, function()
				beam:Destroy()
			end)
		end
	elseif kind == "supply_land" then
		if typeof(data.pos) == "Vector3" then
			ring(data.pos, 22, Color3.fromRGB(220, 210, 190), 0.7)
			CameraController.shake(0.01)
		end
	end
end

function Effects.meleeSwing(character: Model?)
	if not character then
		return
	end
	local r = State.rootOf(character)
	if not r then
		return
	end
	local cf = r.CFrame * CFrame.new(0, 0.5, -2.5)
	local p = basePart(Vector3.new(4, 0.15, 0.6), Color3.fromRGB(255, 255, 255))
	p.CFrame = cf * CFrame.Angles(0, 0, math.rad(20))
	p.Transparency = 0.4
	p.Parent = State.fxFolder
	fadeOut(p, 0.15, Vector3.new(5, 0.05, 0.2))
end

local function shards(position: Vector3)
	for _ = 1, 8 do
		local p = basePart(Vector3.new(0.6, 0.6, 0.6), Color3.fromRGB(160, 170, 185), Enum.Material.Metal)
		p.CFrame = CFrame.new(position) * CFrame.Angles(math.random() * 6, math.random() * 6, 0)
		p.Parent = State.fxFolder
		local goal = position + Vector3.new(math.random() - 0.5, math.random() * 0.6, math.random() - 0.5) * 10
		TweenService:Create(p, TweenInfo.new(0.5), { CFrame = CFrame.new(goal), Transparency = 1 }):Play()
		Debris:AddItem(p, 0.6)
	end
end

--------------------------------------------------------------------------------
-- Damage numbers
--------------------------------------------------------------------------------
local function damageNumber(data: { [string]: any })
	local pos = data.pos
	local damage = data.damage
	if typeof(pos) ~= "Vector3" or type(damage) ~= "number" then
		return
	end
	local anchor = basePart(Vector3.new(0.1, 0.1, 0.1), Color3.new(1, 1, 1))
	anchor.Transparency = 1
	anchor.CFrame = CFrame.new(pos + Vector3.new((math.random() - 0.5) * 1.5, 1.5, (math.random() - 0.5) * 1.5))
	anchor.Parent = State.fxFolder
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(90, 40)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Adornee = anchor
	gui.Parent = anchor
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Text = tostring(damage)
	label.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Heavy)
	label.TextScaled = true
	label.TextStrokeTransparency = 0.3
	local color = Color3.new(1, 1, 1)
	if data.deployable then
		color = Color3.fromRGB(170, 175, 185)
	elseif data.shield then
		color = Rarity.color(if type(data.armor) == "number" then data.armor else 1)
	end
	if data.head then
		label.TextStrokeColor3 = Color3.fromRGB(255, 200, 40)
		label.TextStrokeTransparency = 0
		gui.Size = UDim2.fromOffset(110, 48)
	end
	label.TextColor3 = color
	label.Parent = gui
	TweenService:Create(gui, TweenInfo.new(0.8), { StudsOffset = Vector3.new(0, 2.5, 0) }):Play()
	TweenService:Create(label, TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}):Play()
	Debris:AddItem(anchor, 0.85)
end

--------------------------------------------------------------------------------
-- Reveals (sonar, deadeye, hunter's mark)
--------------------------------------------------------------------------------
type Reveal = { highlight: Highlight, untilTime: number }
local reveals: { [Model]: Reveal } = {}

local REVEAL_COLORS: { [string]: Color3 } = {
	sonar = Color3.fromRGB(255, 150, 60),
	deadeye = Color3.fromRGB(255, 210, 60),
	mark = Color3.fromRGB(255, 70, 60),
}

local function reveal(model: Model, duration: number, kind: string)
	local existing = reveals[model]
	local untilTime = os.clock() + duration
	if existing and existing.highlight.Parent then
		existing.untilTime = math.max(existing.untilTime, untilTime)
		return
	end
	local h = Instance.new("Highlight")
	h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	h.FillColor = REVEAL_COLORS[kind] or Color3.fromRGB(255, 70, 60)
	h.OutlineColor = h.FillColor
	h.FillTransparency = 0.65
	h.OutlineTransparency = 0
	h.Adornee = model
	h.Parent = State.fxFolder
	reveals[model] = { highlight = h, untilTime = untilTime }
end

local function updateReveals()
	local t = os.clock()
	for model, r in reveals do
		if t > r.untilTime or not model.Parent then
			r.highlight:Destroy()
			reveals[model] = nil
		end
	end
end

--------------------------------------------------------------------------------
function Effects.init()
	Net.unreliable("FX").OnClientEvent:Connect(function(kind: any, data: any)
		if type(kind) ~= "string" or type(data) ~= "table" then
			return
		end
		if kind == "shot" then
			local origin = data.origin
			local ends = data.ends
			if typeof(origin) ~= "Vector3" or type(ends) ~= "table" then
				return
			end
			local from = muzzleOf(data.char) or origin
			local color = weaponColor(data.weapon)
			for _, e in ends do
				if typeof(e) == "Vector3" then
					Effects.tracer(from, e, color)
				end
			end
			Effects.muzzleFlash(from)
			Sounds.at("shot", from, 0.9 + math.random() * 0.2)
		elseif kind == "explosion" then
			if typeof(data.pos) == "Vector3" then
				Effects.explosion(data.pos, if type(data.radius) == "number" then data.radius else 16)
			end
		elseif kind == "zap" then
			if typeof(data.from) == "Vector3" and typeof(data.to) == "Vector3" then
				Effects.zap(data.from, data.to)
			end
		elseif kind == "ability" then
			onAbility(data)
		elseif kind == "melee" then
			local c = asModel(data.char)
			if c and c ~= State.character() then
				Effects.meleeSwing(c)
			end
		elseif kind == "deployBreak" then
			if typeof(data.pos) == "Vector3" then
				shards(data.pos)
			end
		elseif kind == "hurt" then
			-- someone took a hit: their body flinches away from it
			local c = asModel(data.char)
			if c and typeof(data.dir) == "Vector3" and type(data.amount) == "number" then
				BodyMotion.impulse(c, data.dir, data.amount, data.head == true)
			end
		elseif kind == "reload" then
			-- lets you hear an enemy reloading nearby
			local c = asModel(data.char)
			local root = if c and c ~= State.character() then c:FindFirstChild("HumanoidRootPart") else nil
			if root and root:IsA("BasePart") then
				Sounds.at("reload", root.Position)
			end
		end
	end)

	Net.event("Reveal").OnClientEvent:Connect(function(data: any)
		if type(data) ~= "table" or type(data.targets) ~= "table" then
			return
		end
		local duration = if type(data.duration) == "number" then data.duration else 3
		local kind = if type(data.kind) == "string" then data.kind else "mark"
		for _, target in data.targets do
			local model = asModel(target)
			if model then
				reveal(model, duration, kind)
			end
		end
	end)

	State.Hit:Connect(damageNumber)

	RunService.RenderStepped:Connect(function(dt)
		updateTracers(dt)
		updateReveals()
	end)
end

return Effects
