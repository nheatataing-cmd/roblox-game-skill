--!strict
-- Revive prompts on downed teammates, respawn beacon prompts (only shown when
-- you carry a banner), and pings: T or middle mouse pings what you look at
-- (enemy, loot or a spot), pinging the same spot twice quickly marks danger.

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Rarity = require(Shared.Defs.Rarity)
local State = require(script.Parent.State)
local Sounds = require(script.Parent.Sounds)
local Theme = require(script.Parent.Parent.UI.Theme)

local Interact = {}

local reviveRemote: RemoteEvent
local pingRemote: RemoteEvent

--------------------------------------------------------------------------------
-- Revives
--------------------------------------------------------------------------------
local revivePrompts: { [Model]: ProximityPrompt } = {}

local function displayName(model: Model): string
	local n = model:GetAttribute("DisplayName")
	return if type(n) == "string" then n else model.Name
end

local function updateRevivePrompts()
	local wanted: { [Model]: boolean } = {}
	if State.canAct() and State.inMatch() then
		for _, model in State.teammates() do
			local hum = model:FindFirstChildOfClass("Humanoid")
			if model:GetAttribute("Downed") == true and hum and hum.Health > 0 then
				wanted[model] = true
			end
		end
	end
	for model, prompt in revivePrompts do
		if not wanted[model] or not prompt.Parent then
			prompt:Destroy()
			revivePrompts[model] = nil
		end
	end
	for model in wanted do
		if not revivePrompts[model] then
			local root = State.rootOf(model)
			if root then
				local prompt = Instance.new("ProximityPrompt")
				prompt.ActionText = "Revive"
				prompt.ObjectText = displayName(model)
				prompt.KeyboardKeyCode = Enum.KeyCode.E
				prompt.HoldDuration = 0
				prompt.MaxActivationDistance = Config.REVIVE_DISTANCE - 0.5
				prompt.RequiresLineOfSight = false
				prompt.Exclusivity = Enum.ProximityPromptExclusivity.OneGlobally
				prompt.Triggered:Connect(function()
					reviveRemote:FireServer("start", model)
				end)
				prompt.TriggerEnded:Connect(function()
					reviveRemote:FireServer("stop")
				end)
				prompt.Parent = root
				revivePrompts[model] = prompt
			end
		end
	end
end

local function updateBeaconPrompts()
	local carrying = State.myNum("BannerCount") > 0
	for _, beacon in CollectionService:GetTagged("RespawnBeacon") do
		local usable = carrying and beacon:GetAttribute("Used") ~= true
		for _, d in beacon:GetDescendants() do
			if d:IsA("ProximityPrompt") then
				d.Enabled = usable
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Pings
--------------------------------------------------------------------------------
local lastPingAt = 0
local lastPingPos: Vector3? = nil

local PING_STYLE: { [string]: { icon: string, color: Color3, label: string } } = {
	location = { icon = "◆", color = Color3.fromRGB(255, 196, 70), label = "Go here" },
	going = { icon = "▲", color = Color3.fromRGB(255, 196, 70), label = "Going here" },
	enemy = { icon = "✖", color = Color3.fromRGB(255, 70, 60), label = "Enemy" },
	danger = { icon = "!", color = Color3.fromRGB(255, 90, 50), label = "Danger" },
	loot = { icon = "▣", color = Color3.fromRGB(120, 200, 255), label = "Loot" },
}
Interact.PING_STYLE = PING_STYLE

local function lootTarget(inst: Instance): Instance?
	local current: Instance? = inst
	while current and current ~= workspace do
		if current:GetAttribute("LootName") ~= nil or current:GetAttribute("BoxId") ~= nil then
			return current
		end
		current = current.Parent
	end
	return nil
end

function Interact.ping(kindOverride: string?, position: Vector3?)
	if State.aboard() then
		return
	end
	if position then
		pingRemote:FireServer(kindOverride or "location", position, nil)
		return
	end
	local cam = workspace.CurrentCamera.CFrame
	local hit = workspace:Raycast(cam.Position, cam.LookVector * 1500, State.rayParams(true))
	if not hit then
		return
	end
	local kind = "location"
	local target: Instance? = nil
	local model = State.characterOf(hit.Instance)
	if model and model ~= State.character() and not State.isTeammate(model) then
		kind = "enemy"
		target = model
	else
		local loot = lootTarget(hit.Instance)
		if loot then
			kind = "loot"
			target = loot
		end
	end
	local now = os.clock()
	local last = lastPingPos
	if kind == "location" and now - lastPingAt < 0.45 and last and (last - hit.Position).Magnitude < 40 then
		kind = "danger"
	end
	lastPingAt = now
	lastPingPos = hit.Position
	pingRemote:FireServer(kindOverride or kind, hit.Position, target)
end

type Marker = { ping: State.Ping, gui: BillboardGui, holder: Attachment?, distance: TextLabel }
local markers: { [number]: Marker } = {}

local function anchorPart(inst: Instance?): BasePart?
	if not inst then
		return nil
	end
	if inst:IsA("BasePart") then
		return inst
	end
	if inst:IsA("Model") then
		local root = inst:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			return root
		end
		if inst.PrimaryPart then
			return inst.PrimaryPart
		end
		return inst:FindFirstChildWhichIsA("BasePart", true)
	end
	return nil
end

local function addMarker(ping: State.Ping)
	local style = PING_STYLE[ping.kind] or PING_STYLE.location
	local color = style.color
	if ping.kind == "loot" and ping.anchor then
		local rarity = ping.anchor:GetAttribute("Rarity")
		if type(rarity) == "number" and rarity > 0 then
			color = Rarity.color(rarity)
		end
	end
	local holder: Attachment? = nil
	local adornee: Instance? = anchorPart(ping.anchor)
	if not adornee then
		local a = Instance.new("Attachment")
		a.Parent = workspace.Terrain
		a.WorldPosition = ping.pos
		holder = a
		adornee = a
	end
	local gui = Theme.make("BillboardGui", {
		Size = UDim2.fromOffset(150, 54),
		StudsOffset = Vector3.new(0, 2, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		Adornee = adornee,
		Parent = State.fxFolder,
	})
	Theme.text(gui, style.icon, 22, {
		Size = UDim2.new(1, 0, 0, 24),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = color,
		TextStrokeTransparency = 0.3,
	})
	Theme.text(gui, ping.label or style.label, 13, {
		Position = UDim2.fromOffset(0, 24),
		Size = UDim2.new(1, 0, 0, 15),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeTransparency = 0.4,
	})
	local distance = Theme.text(gui, "", 12, {
		Position = UDim2.fromOffset(0, 38),
		Size = UDim2.new(1, 0, 0, 14),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = Theme.colors.dim,
		TextStrokeTransparency = 0.5,
		FontFace = Theme.fonts.medium,
	})
	markers[ping.id] = { ping = ping, gui = gui, holder = holder, distance = distance }
	if ping.from ~= State.player.Name then
		State.Notified:Fire(`{ping.from}: {ping.label or style.label}`, "info")
	end
	Sounds.play("ping")
end

local function removeMarker(id: number)
	local m = markers[id]
	if m then
		m.gui:Destroy()
		if m.holder then
			m.holder:Destroy()
		end
		markers[id] = nil
	end
end

local function updatePings()
	local t = os.clock()
	for i = #State.pings, 1, -1 do
		local ping = State.pings[i]
		if t > ping.expires or (ping.anchor ~= nil and not ping.anchor:IsDescendantOf(workspace)) then
			table.remove(State.pings, i)
		end
	end
	local alive: { [number]: boolean } = {}
	for _, ping in State.pings do
		alive[ping.id] = true
	end
	local root = State.root()
	local cam = workspace.CurrentCamera.CFrame.Position
	local from = if root then root.Position else cam
	for id, m in markers do
		if not alive[id] then
			removeMarker(id)
		else
			local anchor = anchorPart(m.ping.anchor)
			local pos = if anchor then anchor.Position else m.ping.pos
			m.distance.Text = string.format("%dm", math.floor((pos - from).Magnitude * 0.28 + 0.5))
		end
	end
end

--------------------------------------------------------------------------------
function Interact.init()
	reviveRemote = Net.event("Revive")
	pingRemote = Net.event("Ping")

	State.PingAdded:Connect(addMarker)
	State.MatchEvent:Connect(function(name: string)
		if name == "EnteredLobby" or name == "MatchStarted" then
			for id in markers do
				removeMarker(id)
			end
		end
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or State.uiOpen() then
			return
		end
		if input.KeyCode == Enum.KeyCode.T or input.UserInputType == Enum.UserInputType.MouseButton3 then
			Interact.ping(nil, nil)
		end
	end)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 0.2 then
			acc = 0
			updateRevivePrompts()
			updateBeaconPrompts()
		end
		updatePings()
	end)
end

return Interact
