--!strict
-- Minimap (top right) and the full map (M). Both draw the same canvas: a
-- square where (0,0) is the map's north-west corner and (1,1) the south-east,
-- so every marker uses scale coordinates and the two views only differ in
-- how big the canvas is and where it sits. Click the full map to ping.

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapLayout = require(Shared.Map.MapLayout)

local Controllers = script.Parent.Parent.Controllers
local State = require(Controllers.State)
local CameraController = require(Controllers.CameraController)
local Interact = require(Controllers.InteractController)
local Theme = require(script.Parent.Theme)

local MapUI = {}
local C = Theme.colors

local HALF = MapLayout.HALF_SIZE
local SIZE = HALF * 2
local MINI_PX = 210
local MINI_VIEW = 260 -- studs from the player to the minimap edge

local function toScale(x: number, z: number): (number, number)
	return (x + HALF) / SIZE, (z + HALF) / SIZE
end

type Canvas = {
	frame: Frame,
	ring: Frame,
	nextRing: Frame,
	shipLine: Frame,
	ship: TextLabel,
	me: TextLabel,
	mates: { [Model]: Frame },
	pings: { [number]: TextLabel },
	small: boolean,
}

local function marker(parent: Instance, text: string, size: number, color: Color3, z: number?): TextLabel
	return Theme.text(parent, text, size, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(size + 6, size + 6),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = color,
		TextStrokeTransparency = 0.3,
		ZIndex = z or 5,
	})
end

local function buildCanvas(parent: Instance, small: boolean): Canvas
	local frame = Theme.make("Frame", {
		Name = "Canvas",
		BackgroundColor3 = Color3.fromRGB(176, 150, 112),
		BorderSizePixel = 0,
		Parent = parent,
	})
	-- terrain hints: mesas and POIs
	for _, mesa in MapLayout.MESAS do
		local sx, sz = toScale(mesa.x, mesa.z)
		local block = Theme.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(sx, sz),
			Size = UDim2.fromScale(mesa.sizeX / SIZE, mesa.sizeZ / SIZE),
			BackgroundColor3 = Color3.fromRGB(150, 118, 84),
			BorderSizePixel = 0,
			ZIndex = 1,
			Parent = frame,
		})
		Theme.corner(block, 4)
	end
	for _, poi in MapLayout.POIS do
		local sx, sz = toScale(poi.x, poi.z)
		local area = Theme.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(sx, sz),
			Size = UDim2.fromScale(poi.radius * 2 / SIZE, poi.radius * 2 / SIZE),
			BackgroundColor3 = Color3.fromRGB(110, 96, 82),
			BackgroundTransparency = 0.45,
			BorderSizePixel = 0,
			ZIndex = 2,
			Parent = frame,
		})
		Theme.round(area)
		Theme.text(frame, poi.name, if small then 9 else 13, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(sx, sz),
			Size = UDim2.fromOffset(140, 16),
			TextXAlignment = Enum.TextXAlignment.Center,
			TextStrokeTransparency = 0.3,
			ZIndex = 6,
		})
	end
	if not small then
		for _, b in MapLayout.BEACONS do
			local sx, sz = toScale(b.x, b.z)
			marker(frame, "✚", 12, C.teammate, 4).Position = UDim2.fromScale(sx, sz)
		end
		for _, t in MapLayout.JUMP_TOWERS do
			local sx, sz = toScale(t.x, t.z)
			marker(frame, "⇧", 13, C.warn, 4).Position = UDim2.fromScale(sx, sz)
		end
	end

	local ring = Theme.circle(frame, C.ring, if small then 2 else 3)
	ring.ZIndex = 7
	local nextRing = Theme.circle(frame, C.ringNext, if small then 1 else 2)
	nextRing.ZIndex = 7
	local shipLine = Theme.line(frame, Color3.fromRGB(255, 255, 255), 2)
	shipLine.BackgroundTransparency = 0.4
	shipLine.ZIndex = 4
	local ship = marker(frame, "✈", if small then 14 else 20, Color3.new(1, 1, 1), 8)
	local me = marker(frame, "▲", if small then 14 else 18, C.warn, 9)
	return {
		frame = frame,
		ring = ring,
		nextRing = nextRing,
		shipLine = shipLine,
		ship = ship,
		me = me,
		mates = {},
		pings = {},
		small = small,
	}
end

local function headingDegrees(): number
	local look = workspace.CurrentCamera.CFrame.LookVector
	return math.deg(math.atan2(look.X, -look.Z))
end

local function updateCanvas(canvas: Canvas, pixelSize: number)
	-- ring
	local ring = State.ring()
	local cx, cz, r = State.ringCircle()
	if ring and cx and cz and r then
		local sx, sz = toScale(cx, cz)
		canvas.ring.Visible = true
		canvas.ring.Position = UDim2.fromScale(sx, sz)
		canvas.ring.Size = UDim2.fromScale(r * 2 / SIZE, r * 2 / SIZE)
		local nx, nz = toScale(ring.x1, ring.z1)
		canvas.nextRing.Visible = ring.r1 < r - 1
		canvas.nextRing.Position = UDim2.fromScale(nx, nz)
		canvas.nextRing.Size = UDim2.fromScale(ring.r1 * 2 / SIZE, ring.r1 * 2 / SIZE)
	else
		canvas.ring.Visible = false
		canvas.nextRing.Visible = false
	end

	-- drop ship path
	local shipPos = State.shipPosition()
	local showShip = shipPos ~= nil and State.now() < State.num("ShipT0") + State.num("ShipDuration")
	canvas.shipLine.Visible = showShip
	canvas.ship.Visible = showShip
	if showShip and shipPos then
		local ax, az = toScale(State.num("ShipAX"), State.num("ShipAZ"))
		local bx, bz = toScale(State.num("ShipBX"), State.num("ShipBZ"))
		Theme.placeLine(canvas.shipLine, Vector2.new(ax, az) * pixelSize, Vector2.new(bx, bz) * pixelSize)
		local sx, sz = toScale(shipPos.X, shipPos.Z)
		canvas.ship.Position = UDim2.fromScale(sx, sz)
		local dir = State.shipDirection()
		canvas.ship.Rotation = math.deg(math.atan2(dir.X, -dir.Z)) - 90
	end

	-- me
	local root = State.root()
	local focus: Vector3? = if root then root.Position elseif State.aboard() then shipPos else nil
	canvas.me.Visible = focus ~= nil and not State.aboard()
	if focus then
		local sx, sz = toScale(focus.X, focus.Z)
		canvas.me.Position = UDim2.fromScale(sx, sz)
		canvas.me.Rotation = headingDegrees()
	end

	-- teammates
	local seen: { [Model]: boolean } = {}
	for _, model in State.teammates() do
		local mroot = State.rootOf(model)
		if mroot then
			seen[model] = true
			local dot = canvas.mates[model]
			if not dot then
				local created = Theme.make("Frame", {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Size = UDim2.fromOffset(if canvas.small then 8 else 11, if canvas.small then 8 else 11),
					BackgroundColor3 = C.teammate,
					BorderSizePixel = 0,
					ZIndex = 8,
					Parent = canvas.frame,
				})
				Theme.round(created)
				Theme.stroke(created, Color3.new(0, 0, 0), 1, 0.2)
				canvas.mates[model] = created
				dot = created
			end
			local sx, sz = toScale(mroot.Position.X, mroot.Position.Z)
			dot.Position = UDim2.fromScale(sx, sz)
			dot.BackgroundColor3 = if model:GetAttribute("Downed") == true then C.bad else C.teammate
		end
	end
	for model, dot in canvas.mates do
		if not seen[model] then
			dot:Destroy()
			canvas.mates[model] = nil
		end
	end

	-- pings
	local alive: { [number]: boolean } = {}
	for _, ping in State.pings do
		alive[ping.id] = true
		local label = canvas.pings[ping.id]
		if not label then
			local style = Interact.PING_STYLE[ping.kind] or Interact.PING_STYLE.location
			local created = marker(canvas.frame, style.icon, if canvas.small then 12 else 16, style.color, 8)
			canvas.pings[ping.id] = created
			label = created
		end
		local sx, sz = toScale(ping.pos.X, ping.pos.Z)
		label.Position = UDim2.fromScale(sx, sz)
	end
	for id, label in canvas.pings do
		if not alive[id] then
			label:Destroy()
			canvas.pings[id] = nil
		end
	end
end

--------------------------------------------------------------------------------
local mini: Frame
local miniCanvas: Canvas
local big: Frame
local bigSquare: Frame
local bigCanvas: Canvas
local bigOpen = false

local function setBig(open: boolean)
	bigOpen = open
	big.Visible = open
	State.setUi("map", open)
end

function MapUI.toggle()
	setBig(not bigOpen)
end

local function groundAt(x: number, z: number): number
	local hit = workspace:Raycast(Vector3.new(x, 2500, z), Vector3.new(0, -3000, 0), State.rayParams())
	return if hit then hit.Position.Y else 0
end

function MapUI.init(gui: ScreenGui)
	mini = Theme.make("Frame", {
		Name = "Minimap",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 24),
		Size = UDim2.fromOffset(MINI_PX, MINI_PX),
		BackgroundColor3 = Color3.fromRGB(20, 22, 26),
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Parent = gui,
	})
	Theme.corner(mini, 8)
	Theme.stroke(mini, C.line, 2, 0.2)
	miniCanvas = buildCanvas(mini, true)
	local miniPx = SIZE * (MINI_PX / 2) / MINI_VIEW
	miniCanvas.frame.Size = UDim2.fromOffset(miniPx, miniPx)
	Theme.text(mini, "N", 13, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 2),
		Size = UDim2.fromOffset(20, 16),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = C.accent,
		TextStrokeTransparency = 0.3,
		ZIndex = 10,
	})

	big = Theme.make("Frame", {
		Name = "BigMap",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.35,
		Visible = false,
		ZIndex = 20,
		Parent = gui,
	})
	bigSquare = Theme.make("TextButton", {
		Name = "Square",
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.fromScale(0.85, 0.85),
		BackgroundTransparency = 1,
		Parent = big,
	})
	Theme.make("UIAspectRatioConstraint", { AspectRatio = 1, Parent = bigSquare })
	bigCanvas = buildCanvas(bigSquare, false)
	bigCanvas.frame.Size = UDim2.fromScale(1, 1)
	Theme.stroke(bigCanvas.frame, C.line, 2, 0)
	Theme.text(big, "MAP  ·  click to ping a spot  ·  M or Esc to close", 15, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 14),
		Size = UDim2.fromOffset(600, 20),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeTransparency = 0.4,
	})

	bigSquare.MouseButton1Click:Connect(function()
		-- the GUI ignores the top bar inset, so mouse and frame share one origin
		local p = UserInputService:GetMouseLocation() - bigCanvas.frame.AbsolutePosition
		local size = bigCanvas.frame.AbsoluteSize
		if size.X <= 0 then
			return
		end
		local x = p.X / size.X * SIZE - HALF
		local z = p.Y / size.Y * SIZE - HALF
		Interact.ping("location", Vector3.new(x, groundAt(x, z) + 1, z))
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == Enum.KeyCode.M then
			if bigOpen or not State.uiOpen() then
				MapUI.toggle()
			end
		elseif input.KeyCode == Enum.KeyCode.Escape and bigOpen then
			setBig(false)
		end
	end)

	RunService.RenderStepped:Connect(function()
		local mode = CameraController.mode()
		mini.Visible = mode ~= "idle" and not bigOpen and not State.uiOpen("legendSelect")
		if mini.Visible then
			local root = State.root()
			local focus: Vector3? = if root then root.Position else nil
			if mode == "ship" then
				focus = State.shipPosition()
			elseif mode == "spectate" then
				local target = CameraController.spectateTarget()
				local troot = if target then State.rootOf(target) else nil
				focus = if troot then troot.Position else focus
			end
			if focus then
				local sx, sz = toScale(focus.X, focus.Z)
				miniCanvas.frame.Position = UDim2.fromOffset(MINI_PX / 2 - sx * miniPx, MINI_PX / 2 - sz * miniPx)
			end
			updateCanvas(miniCanvas, miniPx)
		end
		if bigOpen then
			updateCanvas(bigCanvas, bigCanvas.frame.AbsoluteSize.X)
		end
	end)
end

return MapUI
