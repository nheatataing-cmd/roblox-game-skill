--!strict
-- The lobby between matches: spawning, practice loadouts, the firing range
-- dummies, weapon racks and the legend kiosk.

local RunService = game:GetService("RunService")

local Combatants = require(script.Parent.Combatants)
local World = require(script.Parent.World)
local Outfit = require(script.Parent.Outfit)
local Rig = require(script.Parent.Rig)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local RateLimiter = require(Shared.Util.RateLimiter)
local Legends = require(Shared.Defs.Legends)
local WeaponDefs = require(Shared.Defs.Weapons)
local LootTables = require(Shared.Logic.LootTables)

type Combatant = Combatants.Combatant

type Dummy = {
	c: Combatant,
	spot: BasePart,
	home: Vector3,
	armor: number,
	strafe: boolean,
	phase: number,
	respawning: boolean,
}

local Lobby = {}
local S: any

local dummies: { Dummy } = {}
local legendLimiter = RateLimiter.new(3, 5)
local rackLimiter = RateLimiter.new(4, 6)
local tickAcc = 0

--------------------------------------------------------------------------------
-- Players
--------------------------------------------------------------------------------
function Lobby.sendToLobby(player: Player)
	if not player.Parent then
		return
	end
	local c = Combatants.forPlayer(player)
	c.inMatch = false
	c.squadId = 0
	Combatants.resetForMatch(c)
	local data = S.PlayerData.get(player)
	local favorite = if data then data.favoriteLegend else ""
	c.legendId = if Legends.exists(favorite) then favorite else Legends.DEFAULT
	c.ultCharge = 1
	local spawn = World.lobbySpawnCFrame() * CFrame.new(math.random(-14, 14), 0, math.random(-8, 8))
	local character = S.Spawner.spawnPlayer(c, spawn)
	if not character or c.inMatch then
		return
	end
	S.Inventory.giveKit(c, "practice")
	Combatants.sync(c)
	S.Match.send(player, "EnteredLobby", {})
end

function Lobby.onLobbyDeath(c: Combatant)
	local player = c.player
	if not player then
		return
	end
	task.delay(2, function()
		if player.Parent and not c.inMatch then
			Lobby.sendToLobby(player)
		end
	end)
end

--------------------------------------------------------------------------------
-- Firing range dummies
--------------------------------------------------------------------------------
local function buildDummy(d: Dummy)
	local index = d.spot:GetAttribute("Index")
	local model = Rig.build({
		name = "Training Dummy",
		look = { legend = "training", seed = if type(index) == "number" then index else 1 },
	})
	model:PivotTo(CFrame.lookAt(d.home, d.home + Vector3.new(0, 0, 1)))
	model.Parent = World.botsFolder
	Combatants.attachCharacter(d.c, model, function()
		-- dummies reset instead of dying; if one breaks anyway, rebuild it
		if not d.respawning then
			d.respawning = true
			task.delay(2, function()
				model:Destroy()
				buildDummy(d)
				d.respawning = false
			end)
		end
	end)
	local humanoid = d.c.humanoid
	if humanoid then
		humanoid.WalkSpeed = 9
	end
	local root = d.c.root
	if root then
		pcall(function()
			root:SetNetworkOwner(nil)
		end)
	end
	d.c.state = "Alive"
	d.c.armorRarity = d.armor
	d.c.shield = Combatants.maxShield(d.c)
	Combatants.sync(d.c)
	Rig.animate(model)
end

local function spawnDummies()
	for _, inst in World.tagged("DummySpot") do
		if not inst:IsA("BasePart") then
			continue
		end
		local spot = inst :: BasePart
		local index = spot:GetAttribute("Index")
		local distance = spot:GetAttribute("Distance")
		local i = if type(index) == "number" then index else 1
		local dist = if type(distance) == "number" then distance else 20
		local d: Dummy = {
			c = Combatants.newDummy(),
			spot = spot,
			home = spot.Position + Vector3.new(0, spot.Size.Y / 2 + 3.1, 0),
			-- shields get stronger further down the range: white, blue, purple, gold
			armor = math.clamp(((i - 1) % 3) + 1 + (if dist >= 55 then 1 else 0), 1, 4),
			strafe = i % 3 == 2,
			phase = math.random() * 6,
			respawning = false,
		}
		table.insert(dummies, d)
		buildDummy(d)
	end
end

function Lobby.onDummyDamaged(_dummy: Combatant)
	-- Damage already records the hit time; regen happens in the tick below.
end

local function tickDummies()
	local t = os.clock()
	for _, d in dummies do
		local humanoid = d.c.humanoid
		if not humanoid or not humanoid.Parent then
			continue
		end
		if t - d.c.lastDamagedAt > 3 then
			local maxShield = Combatants.maxShield(d.c)
			if humanoid.Health < humanoid.MaxHealth or d.c.shield < maxShield then
				humanoid.Health = humanoid.MaxHealth
				d.c.shield = maxShield
				Combatants.sync(d.c)
			end
		end
		if d.strafe then
			local x = math.sin(t * 0.8 + d.phase) * 9
			humanoid:MoveTo(d.home + Vector3.new(x, 0, 0))
		end
	end
end

--------------------------------------------------------------------------------
-- Weapon racks and the legend kiosk
--------------------------------------------------------------------------------
local function label(parent: Instance, text: string, size: number, y: number, color: Color3, bold: boolean)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = UDim2.new(1, 0, 0, size + 4)
	l.Position = UDim2.fromOffset(0, y)
	l.Text = text
	l.TextColor3 = color
	l.TextStrokeTransparency = 0.5
	l.TextSize = size
	l.FontFace = Font.fromEnum(if bold then Enum.Font.GothamBold else Enum.Font.Gotham)
	l.Parent = parent
end

local function setupRacks()
	for _, inst in World.tagged("WeaponRack") do
		if not inst:IsA("BasePart") then
			continue
		end
		local rack = inst :: BasePart
		local index = rack:GetAttribute("RackIndex")
		local def = if type(index) == "number" then WeaponDefs.list[index] else nil
		if not def or rack:FindFirstChild("Take") then
			continue
		end
		local display = S.Weapons.displayModel(def.id, 3)
		if display and display.PrimaryPart then
			display:PivotTo(CFrame.new(rack.Position + Vector3.new(0, rack.Size.Y / 2 + 0.6, 0)) * CFrame.Angles(0, math.rad(90), 0))
			display.Parent = rack
		end
		local gui = Instance.new("BillboardGui")
		gui.Name = "RackLabel"
		gui.Size = UDim2.fromOffset(170, 46)
		gui.StudsOffset = Vector3.new(0, 3.4, 0)
		gui.MaxDistance = 70
		label(gui, def.name, 18, 0, Color3.new(1, 1, 1), true)
		label(gui, `{def.class}  •  {def.damage}{if def.pellets > 1 then "x" .. def.pellets else ""} dmg  •  {def.rpm} rpm`, 13, 24, Color3.fromRGB(200, 205, 215), false)
		gui.Parent = rack

		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "Take"
		prompt.ActionText = "Take"
		prompt.ObjectText = def.name
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
		prompt.HoldDuration = 0
		prompt.MaxActivationDistance = 8
		prompt.RequiresLineOfSight = false
		prompt.Parent = rack
		prompt.Triggered:Connect(function(player)
			if not rackLimiter:Check(player) then
				return
			end
			local c = Combatants.getByPlayer(player)
			if not c or c.inMatch or not Combatants.isStanding(c) then
				return
			end
			S.Inventory.giveEntry(c, LootTables.weaponEntry(def.id, 3))
			S.Match.notify(player, `Equipped {def.name}`, "info")
		end)
	end
end

local function setupKiosk()
	for _, inst in World.tagged("LegendKiosk") do
		if not inst:IsA("BasePart") or inst:FindFirstChild("ChooseLegend") then
			continue
		end
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "ChooseLegend"
		prompt.ActionText = "Choose Legend"
		prompt.ObjectText = "Legend Kiosk"
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
		prompt.HoldDuration = 0
		prompt.MaxActivationDistance = 10
		prompt.RequiresLineOfSight = false
		prompt.Parent = inst
		prompt.Triggered:Connect(function(player)
			local c = Combatants.getByPlayer(player)
			if c and not c.inMatch then
				S.Match.send(player, "OpenLegendKiosk", {})
			end
		end)
	end
end

function Lobby.init(services)
	S = services
	Net.event("PracticeLegend").OnServerEvent:Connect(function(player, legendId)
		if not legendLimiter:Check(player) or not Legends.exists(legendId) then
			return
		end
		local c = Combatants.getByPlayer(player)
		if not c or c.inMatch then
			return
		end
		c.legendId = legendId
		c.tacticalReadyAt = 0
		c.ultCharge = 1
		Combatants.sync(c)
		local character = c.character
		if character and Config.LEGEND_OUTFITS then
			task.spawn(Outfit.change, character, Outfit.lookOf(c))
		end
		S.PlayerData.setFavoriteLegend(player, legendId)
		local def = Legends.get(legendId)
		if def then
			S.Match.notify(player, `Now playing {def.name}`, "good")
		end
	end)
end

function Lobby.start()
	setupRacks()
	setupKiosk()
	spawnDummies()
	RunService.Heartbeat:Connect(function(dt)
		tickAcc += dt
		if tickAcc >= 0.25 then
			tickAcc = 0
			tickDummies()
		end
	end)
end

return Lobby
