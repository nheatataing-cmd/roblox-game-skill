--!strict
-- In-game HUD: crosshair, hitmarkers, health and shields, abilities, weapons
-- and ammo, quick items, squad panel, compass, ring timer, kill feed,
-- notifications, progress bars, damage direction and the downed, ship,
-- skydive and spectator states.

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Legends = require(Shared.Defs.Legends)
local Items = require(Shared.Defs.Items)
local Rarity = require(Shared.Defs.Rarity)
local WeaponDefs = require(Shared.Defs.Weapons)

local Controllers = script.Parent.Parent.Controllers
local State = require(Controllers.State)
local CameraController = require(Controllers.CameraController)
local Movement = require(Controllers.MovementController)
local Weapon = require(Controllers.WeaponController)
local Abilities = require(Controllers.AbilityController)
local Interact = require(Controllers.InteractController)
local Sounds = require(Controllers.Sounds)
local Theme = require(script.Parent.Theme)

local HUD = {}
local C = Theme.colors

local screen: Frame
local scales: { UIScale } = {}

local function panel(name: string, anchor: Vector2, position: UDim2, size: UDim2): Frame
	local f = Theme.make("Frame", {
		Name = name,
		AnchorPoint = anchor,
		Position = position,
		Size = size,
		BackgroundTransparency = 1,
		Parent = screen,
	})
	table.insert(scales, Theme.make("UIScale", { Parent = f }))
	return f
end

--------------------------------------------------------------------------------
-- Crosshair, hitmarker, scope
--------------------------------------------------------------------------------
local cross: Frame
local crossLines: { Frame } = {}
local crossDot: Frame
local hitmarker: Frame
local hitLines: { Frame } = {}
local scope: Frame

local function buildCrosshair()
	cross = Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(0, 0),
		BackgroundTransparency = 1,
		Parent = screen,
	})
	for i = 1, 4 do
		local line = Theme.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderSizePixel = 0,
			Size = if i <= 2 then UDim2.fromOffset(2, 8) else UDim2.fromOffset(8, 2),
			Parent = cross,
		})
		Theme.stroke(line, Color3.new(0, 0, 0), 1, 0.6)
		crossLines[i] = line
	end
	crossDot = Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(3, 3),
		Parent = cross,
	})

	hitmarker = Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(0, 0),
		BackgroundTransparency = 1,
		Parent = screen,
	})
	for i, offset in { Vector2.new(-1, -1), Vector2.new(1, -1), Vector2.new(-1, 1), Vector2.new(1, 1) } do
		local line = Theme.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(offset.X * 9, offset.Y * 9),
			Size = UDim2.fromOffset(10, 2),
			Rotation = if offset.X * offset.Y > 0 then 45 else -45,
			BackgroundColor3 = Color3.new(1, 1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Parent = hitmarker,
		})
		hitLines[i] = line
	end

	-- Sniper scope: a circular window punched out with a huge black stroke.
	scope = Theme.make("Frame", {
		Name = "Scope",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.82, 0.82),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = screen,
	})
	Theme.make("UIAspectRatioConstraint", { AspectRatio = 1, Parent = scope })
	Theme.round(scope)
	Theme.make("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1400, Parent = scope })
	for _, size in { UDim2.new(0, 1, 1, 0), UDim2.new(1, 0, 0, 1) } do
		Theme.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = size,
			BackgroundColor3 = Color3.new(0, 0, 0),
			BorderSizePixel = 0,
			Parent = scope,
		})
	end
end

local hitAt = 0
local hitColor = Color3.new(1, 1, 1)

local function onHit(data: { [string]: any })
	hitAt = os.clock()
	if data.kill or data.knock then
		hitColor = C.bad
		Sounds.play("kill")
	elseif data.head then
		hitColor = Color3.fromRGB(255, 210, 60)
		Sounds.play("headshot")
	elseif data.shield then
		hitColor = Rarity.color(if type(data.armor) == "number" then data.armor else 1)
		Sounds.play("hit")
	else
		hitColor = Color3.new(1, 1, 1)
		Sounds.play("hit")
	end
end

local function updateCrosshair()
	local camera = workspace.CurrentCamera
	local mode = CameraController.mode()
	local _, def = Weapon.equipped()
	local show = mode == "play" and not State.uiOpen() and not State.scoped and State.moveMode ~= "skydive"
	cross.Visible = show
	if show then
		local spread = if def then State.spread else 0
		local half = math.rad(camera.FieldOfView / 2)
		local gap = math.tan(math.rad(spread)) / math.tan(half) * (camera.ViewportSize.Y / 2) + 4
		gap = math.clamp(gap, 4, 160)
		local alpha = if State.sprinting then 0.75 else 0
		crossLines[1].Position = UDim2.fromOffset(0, -gap - 4)
		crossLines[2].Position = UDim2.fromOffset(0, gap + 4)
		crossLines[3].Position = UDim2.fromOffset(-gap - 4, 0)
		crossLines[4].Position = UDim2.fromOffset(gap + 4, 0)
		for _, line in crossLines do
			line.Visible = def ~= nil
			line.BackgroundTransparency = alpha
		end
		crossDot.BackgroundTransparency = alpha
	end
	scope.Visible = State.scoped and mode == "play"

	local age = os.clock() - hitAt
	local visible = age < 0.25
	hitmarker.Visible = visible
	if visible then
		local t = age / 0.25
		for _, line in hitLines do
			line.BackgroundColor3 = hitColor
			line.BackgroundTransparency = t
		end
		local pop = 1 + (1 - t) * 0.3
		hitmarker.Size = UDim2.fromOffset(pop, pop)
	end
end

--------------------------------------------------------------------------------
-- Health, shields, abilities
--------------------------------------------------------------------------------
local vitals: Frame
local legendLabel: TextLabel
local shieldBar: Theme.Bar
local shieldSeps: { Frame } = {}
local healthBar: Theme.Bar
local armorLabel: TextLabel
local abilityPanel: Frame
type AbilityBox = { frame: Frame, fill: Frame, title: TextLabel, status: TextLabel }
local tacticalBox: AbilityBox
local ultBox: AbilityBox

local function abilityBox(parent: Instance, key: string, x: number): AbilityBox
	local frame = Theme.frame(parent, {
		Position = UDim2.fromOffset(x, 0),
		Size = UDim2.fromOffset(150, 58),
		BackgroundTransparency = 0.25,
		ClipsDescendants = true,
	})
	Theme.corner(frame, 6)
	local fill = Theme.make("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0),
		BackgroundColor3 = C.accent,
		BackgroundTransparency = 0.6,
		BorderSizePixel = 0,
		Parent = frame,
	})
	Theme.text(frame, key, 13, {
		Position = UDim2.fromOffset(8, 4),
		Size = UDim2.fromOffset(20, 16),
		TextColor3 = C.dim,
	})
	local title = Theme.text(frame, "", 14, {
		Position = UDim2.fromOffset(28, 4),
		Size = UDim2.new(1, -34, 0, 16),
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	local status = Theme.text(frame, "", 18, {
		Position = UDim2.fromOffset(8, 26),
		Size = UDim2.new(1, -16, 0, 24),
		FontFace = Theme.fonts.heavy,
	})
	return { frame = frame, fill = fill, title = title, status = status }
end

local function buildVitals()
	vitals = panel("Vitals", Vector2.new(0, 1), UDim2.new(0, 24, 1, -24), UDim2.fromOffset(320, 74))
	legendLabel = Theme.text(vitals, "", 16, { Size = UDim2.new(1, 0, 0, 20), FontFace = Theme.fonts.heavy })
	armorLabel = Theme.text(vitals, "", 12, {
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(1, 0, 0, 20),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = C.dim,
	})
	shieldBar = Theme.bar(vitals, { Position = UDim2.fromOffset(0, 26), Size = UDim2.new(1, 0, 0, 12) }, C.health)
	for i = 1, 4 do
		shieldSeps[i] = Theme.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Size = UDim2.new(0, 2, 1, 0),
			BackgroundColor3 = Color3.new(0, 0, 0),
			BorderSizePixel = 0,
			ZIndex = 3,
			Parent = shieldBar.frame,
		})
	end
	healthBar = Theme.bar(vitals, { Position = UDim2.fromOffset(0, 42), Size = UDim2.new(1, 0, 0, 16) }, C.health)

	abilityPanel = panel("Abilities", Vector2.new(0.5, 1), UDim2.new(0.5, 0, 1, -24), UDim2.fromOffset(310, 58))
	tacticalBox = abilityBox(abilityPanel, "Q", 0)
	ultBox = abilityBox(abilityPanel, "Z", 160)
end

local function updateVitals()
	local hum = State.humanoid()
	local show = hum ~= nil and not State.aboard() and CameraController.mode() == "play"
	vitals.Visible = show
	abilityPanel.Visible = show
	if not show or not hum then
		return
	end
	local legend = Legends.get(State.legend())
	legendLabel.Text = if legend then legend.name else ""
	legendLabel.TextColor3 = if legend then legend.color else C.text

	local maxShield = State.myNum("MaxShield")
	local shield = State.myNum("Shield")
	local armor = State.myNum("ArmorRarity")
	shieldBar.frame.Visible = maxShield > 0
	armorLabel.Text = if armor > 0 then Rarity.name(armor) .. " armor" else "No armor"
	armorLabel.TextColor3 = if armor > 0 then Rarity.color(armor) else C.dim
	if maxShield > 0 then
		shieldBar.set(shield / maxShield, Rarity.color(math.max(1, armor)))
		local segments = math.max(1, math.floor(maxShield / 25 + 0.5))
		for i, sep in shieldSeps do
			sep.Visible = i < segments
			sep.Position = UDim2.fromScale(i / segments, 0)
		end
	end
	local downed = State.isDowned()
	local frac = hum.Health / math.max(1, hum.MaxHealth)
	healthBar.set(frac, if downed or frac < 0.3 then C.healthLow else C.health)

	if legend then
		tacticalBox.title.Text = legend.tactical.name
		local remaining = Abilities.tacticalRemaining()
		tacticalBox.status.Text = if remaining > 0 then string.format("%ds", math.ceil(remaining)) else "READY"
		tacticalBox.status.TextColor3 = if remaining > 0 then C.dim else C.good
		local cd = math.max(1, legend.tactical.cooldown)
		tacticalBox.fill.Size = UDim2.fromScale(1, if remaining > 0 then 1 - remaining / cd else 1)
		tacticalBox.fill.BackgroundTransparency = if remaining > 0 then 0.75 else 0.55

		ultBox.title.Text = legend.ultimate.name
		local charge = Abilities.ultCharge()
		ultBox.status.Text = if charge >= 0.999 then "READY" else string.format("%d%%", math.floor(charge * 100))
		ultBox.status.TextColor3 = if charge >= 0.999 then C.warn else C.dim
		ultBox.fill.Size = UDim2.fromScale(1, charge)
		ultBox.fill.BackgroundColor3 = if charge >= 0.999 then C.warn else C.accent
	end
end

--------------------------------------------------------------------------------
-- Weapons, ammo, items
--------------------------------------------------------------------------------
local weaponsPanel: Frame
type SlotView = { frame: Frame, stripe: Frame, name: TextLabel, ammo: TextLabel }
local slotViews: { SlotView } = {}
local bigAmmo: TextLabel
local reserveLabel: TextLabel
type ItemView = { frame: Frame, label: TextLabel }
local itemViews: { ItemView } = {}

local function buildWeapons()
	weaponsPanel = panel("Weapons", Vector2.new(1, 1), UDim2.new(1, -24, 1, -24), UDim2.fromOffset(360, 150))
	for i = 1, 2 do
		local frame = Theme.frame(weaponsPanel, {
			Position = UDim2.fromOffset(0, (i - 1) * 34),
			Size = UDim2.new(1, -110, 0, 30),
		})
		Theme.corner(frame, 4)
		local stripe = Theme.make("Frame", {
			Size = UDim2.new(0, 4, 1, 0),
			BackgroundColor3 = C.dim,
			BorderSizePixel = 0,
			Parent = frame,
		})
		Theme.text(frame, tostring(i), 12, {
			Position = UDim2.fromOffset(10, 0),
			Size = UDim2.new(0, 14, 1, 0),
			TextColor3 = C.dim,
		})
		local name = Theme.text(frame, "Empty", 14, {
			Position = UDim2.fromOffset(26, 0),
			Size = UDim2.new(1, -90, 1, 0),
			TextTruncate = Enum.TextTruncate.AtEnd,
		})
		local ammo = Theme.text(frame, "", 13, {
			Position = UDim2.new(1, -70, 0, 0),
			Size = UDim2.new(0, 62, 1, 0),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = C.dim,
		})
		slotViews[i] = { frame = frame, stripe = stripe, name = name, ammo = ammo }
	end
	bigAmmo = Theme.text(weaponsPanel, "", 40, {
		Position = UDim2.new(1, -104, 0, 0),
		Size = UDim2.fromOffset(104, 44),
		TextXAlignment = Enum.TextXAlignment.Right,
		FontFace = Theme.fonts.heavy,
	})
	reserveLabel = Theme.text(weaponsPanel, "", 15, {
		Position = UDim2.new(1, -104, 0, 44),
		Size = UDim2.fromOffset(104, 18),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = C.dim,
	})
	local keys = { "4", "5", "6", "G" }
	for i, key in keys do
		local frame = Theme.frame(weaponsPanel, {
			Position = UDim2.new((i - 1) * 0.25, 0, 0, 76),
			Size = UDim2.new(0.25, -6, 0, 50),
		})
		Theme.corner(frame, 4)
		Theme.text(frame, key, 12, {
			Position = UDim2.fromOffset(6, 2),
			Size = UDim2.fromOffset(20, 14),
			TextColor3 = C.dim,
		})
		local label = Theme.text(frame, "", 11, {
			Position = UDim2.fromOffset(6, 16),
			Size = UDim2.new(1, -10, 0, 32),
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			FontFace = Theme.fonts.medium,
		})
		itemViews[i] = { frame = frame, label = label }
	end
end

local function count(id: string): number
	local inv = State.inventory
	return if inv then inv.items[id] or 0 else 0
end

local function shortName(id: string): string
	local def = Items.get(id)
	return if def then def.short else id
end

local function updateWeapons()
	local inv = State.inventory
	local show = inv ~= nil and State.humanoid() ~= nil and not State.aboard() and CameraController.mode() == "play"
	weaponsPanel.Visible = show
	if not show or not inv then
		return
	end
	for i, view in slotViews do
		local slot = if i == 1 then inv.weapon1 else inv.weapon2
		local active = inv.equipped == i
		view.frame.BackgroundTransparency = if active then 0.05 else 0.4
		if slot then
			local wdef = WeaponDefs.get(slot.id)
			view.name.Text = if wdef then wdef.name else slot.id
			view.stripe.BackgroundColor3 = Rarity.color(slot.rarity)
			view.ammo.Text = string.format("%d/%d", slot.mag, slot.magSize)
			view.name.TextColor3 = if active then C.text else C.dim
		else
			view.name.Text = "Empty"
			view.stripe.BackgroundColor3 = C.line
			view.ammo.Text = ""
			view.name.TextColor3 = C.dim
		end
	end
	local slot, def = Weapon.equipped()
	if slot and def then
		bigAmmo.Text = tostring(slot.mag)
		bigAmmo.TextColor3 = if slot.mag <= math.ceil(slot.magSize * 0.25) then C.warn else C.text
		local reserve = Weapon.reserve(def)
		reserveLabel.Text = (if reserve == math.huge then "∞" else tostring(reserve)) .. "  " .. shortName(def.ammo)
	else
		bigAmmo.Text = ""
		reserveLabel.Text = "3 · Holstered"
	end
	itemViews[1].label.Text = string.format("Syringe %d\nCell %d", count("syringe"), count("shield_cell"))
	itemViews[2].label.Text = string.format("Medkit %d\nBattery %d", count("medkit"), count("shield_battery"))
	itemViews[3].label.Text = string.format("Phoenix\n%d", count("phoenix_kit"))
	itemViews[4].label.Text = string.format("Frag\n%d", count("frag"))
end

--------------------------------------------------------------------------------
-- Squad panel
--------------------------------------------------------------------------------
local squadPanel: Frame
type MateView = { frame: Frame, name: TextLabel, status: TextLabel, health: Theme.Bar, shield: Theme.Bar }
local mateViews: { MateView } = {}

local function buildSquad()
	squadPanel = panel("Squad", Vector2.new(0, 0), UDim2.fromOffset(24, 24), UDim2.fromOffset(250, 140))
	for i = 1, 2 do
		local frame = Theme.frame(squadPanel, {
			Position = UDim2.fromOffset(0, (i - 1) * 62),
			Size = UDim2.new(1, 0, 0, 56),
		})
		Theme.corner(frame, 6)
		Theme.padding(frame, 6)
		local name = Theme.text(frame, "", 14, { Size = UDim2.new(1, 0, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd })
		local status = Theme.text(frame, "", 11, {
			Size = UDim2.new(1, 0, 0, 16),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = C.dim,
		})
		local shield = Theme.bar(frame, { Position = UDim2.fromOffset(0, 22), Size = UDim2.new(1, 0, 0, 6) }, C.health)
		local health = Theme.bar(frame, { Position = UDim2.fromOffset(0, 31), Size = UDim2.new(1, 0, 0, 9) }, C.health)
		mateViews[i] = { frame = frame, name = name, status = status, health = health, shield = shield }
	end
end

local function findCharacterByName(name: string, squadId: number): Model?
	for _, model in State.characters() do
		if model:GetAttribute("DisplayName") == name and model:GetAttribute("SquadId") == squadId then
			return model
		end
	end
	return nil
end

local function updateSquad()
	local squad = State.mySquad()
	local show = State.inMatch() and squad ~= nil
	squadPanel.Visible = show
	if not show or not squad then
		return
	end
	local index = 0
	for _, member in squad.members do
		if member.userId == State.player.UserId and not member.bot then
			continue
		end
		index += 1
		local view = mateViews[index]
		if not view then
			break
		end
		view.frame.Visible = true
		local legend = Legends.get(member.legend)
		view.name.Text = member.name .. (if legend then "  ·  " .. legend.name else "")
		view.name.TextColor3 = if legend then legend.color else C.text
		local model = findCharacterByName(member.name, squad.id)
		local hum = if model then model:FindFirstChildOfClass("Humanoid") else nil
		if model and hum and hum.Health > 0 then
			local downed = model:GetAttribute("Downed") == true
			view.status.Text = if downed then "DOWNED" else ""
			view.status.TextColor3 = C.bad
			view.health.set(hum.Health / math.max(1, hum.MaxHealth), if downed then C.bad else C.health)
			local maxShield = model:GetAttribute("MaxShield")
			local shield = model:GetAttribute("Shield")
			if type(maxShield) == "number" and maxShield > 0 and type(shield) == "number" then
				view.shield.frame.Visible = true
				view.shield.set(shield / maxShield)
			else
				view.shield.frame.Visible = false
			end
		else
			view.status.Text = "ELIMINATED"
			view.status.TextColor3 = C.dim
			view.health.set(0)
			view.shield.frame.Visible = false
		end
	end
	for i = index + 1, #mateViews do
		mateViews[i].frame.Visible = false
	end
end

--------------------------------------------------------------------------------
-- Compass, ring timer, counters
--------------------------------------------------------------------------------
local compass: Frame
local compassStrip: Frame
local compassMarks: { { label: TextLabel, bearing: number } } = {}
local pingMarks: { [number]: TextLabel } = {}
local ringLabel: TextLabel
local countersLabel: TextLabel
local COMPASS_WIDTH = 520
local COMPASS_FOV = 150 -- degrees shown across the strip

local function buildCompass()
	compass = panel("Compass", Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0, 16), UDim2.fromOffset(COMPASS_WIDTH, 60))
	local bar = Theme.frame(compass, { Size = UDim2.new(1, 0, 0, 26), ClipsDescendants = true, BackgroundTransparency = 0.45 })
	Theme.corner(bar, 4)
	compassStrip = bar
	local names = { [0] = "N", [45] = "NE", [90] = "E", [135] = "SE", [180] = "S", [225] = "SW", [270] = "W", [315] = "NW" }
	for bearing = 0, 345, 15 do
		local text = names[bearing] or tostring(bearing)
		local major = names[bearing] ~= nil
		local label = Theme.text(bar, text, if major then 15 else 10, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(40, 20),
			TextXAlignment = Enum.TextXAlignment.Center,
			TextColor3 = if bearing == 0 then C.accent elseif major then C.text else C.dim,
		})
		table.insert(compassMarks, { label = label, bearing = bearing })
	end
	Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromOffset(2, 6),
		BackgroundColor3 = C.accent,
		BorderSizePixel = 0,
		Parent = bar,
	})
	ringLabel = Theme.text(compass, "", 14, {
		Position = UDim2.fromOffset(0, 30),
		Size = UDim2.new(1, 0, 0, 18),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeTransparency = 0.5,
	})
	countersLabel = Theme.text(screen, "", 14, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 246),
		Size = UDim2.fromOffset(260, 18),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextStrokeTransparency = 0.5,
	})
end

-- Bearing in degrees, 0 = north (-Z), clockwise.
local function bearingOf(dir: Vector3): number
	return (math.deg(math.atan2(dir.X, -dir.Z)) + 360) % 360
end

local function compassX(bearing: number, heading: number): number?
	local delta = ((bearing - heading + 540) % 360) - 180
	if math.abs(delta) > COMPASS_FOV / 2 then
		return nil
	end
	return COMPASS_WIDTH / 2 + delta / COMPASS_FOV * COMPASS_WIDTH
end

local function updateCompass()
	local mode = CameraController.mode()
	compass.Visible = mode == "play" or mode == "ship" or mode == "spectate"
	if not compass.Visible then
		return
	end
	local heading = bearingOf(workspace.CurrentCamera.CFrame.LookVector)
	for _, mark in compassMarks do
		local x = compassX(mark.bearing, heading)
		mark.label.Visible = x ~= nil
		if x then
			mark.label.Position = UDim2.fromOffset(x, 13)
		end
	end
	-- pings on the strip
	local root = State.root()
	local from = if root then root.Position else workspace.CurrentCamera.CFrame.Position
	local seen: { [number]: boolean } = {}
	for _, ping in State.pings do
		seen[ping.id] = true
		local label = pingMarks[ping.id]
		if not label then
			local style = Interact.PING_STYLE[ping.kind] or Interact.PING_STYLE.location
			local created = Theme.text(compassStrip, style.icon, 14, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(20, 20),
				TextXAlignment = Enum.TextXAlignment.Center,
				TextColor3 = style.color,
				ZIndex = 3,
			})
			pingMarks[ping.id] = created
			label = created
		end
		local x = compassX(bearingOf(ping.pos - from), heading)
		label.Visible = x ~= nil
		if x then
			label.Position = UDim2.fromOffset(x, 13)
		end
	end
	for id, label in pingMarks do
		if not seen[id] then
			label:Destroy()
			pingMarks[id] = nil
		end
	end

	-- ring status
	local ring = State.ring()
	local now = State.now()
	if ring then
		if now < ring.shrinkStart then
			ringLabel.Text = string.format("ROUND %d  ·  RING CLOSES IN %s", math.max(1, ring.round), Theme.fmtTime(ring.shrinkStart - now))
			ringLabel.TextColor3 = C.text
		elseif now < ring.shrinkEnd then
			ringLabel.Text = string.format("RING CLOSING  ·  %s", Theme.fmtTime(ring.shrinkEnd - now))
			ringLabel.TextColor3 = C.ring
		else
			ringLabel.Text = string.format("ROUND %d  ·  RING HOLDING", math.max(1, ring.round))
			ringLabel.TextColor3 = C.text
		end
	elseif State.inMatch() and State.phase() == "Playing" then
		ringLabel.Text = "THE RING FORMS SOON"
		ringLabel.TextColor3 = C.dim
	else
		ringLabel.Text = ""
	end

	if State.inMatch() and (State.phase() == "Playing" or State.phase() == "Ended") then
		countersLabel.Visible = true
		countersLabel.Text = string.format(
			"SQUADS %d  ·  PLAYERS %d  ·  KILLS %d",
			State.num("SquadsAlive"),
			State.num("PlayersAlive"),
			State.myNum("Kills")
		)
	else
		countersLabel.Visible = false
	end
end

--------------------------------------------------------------------------------
-- Kill feed and notifications
--------------------------------------------------------------------------------
local feedPanel: Frame
local toastPanel: Frame

local function buildFeeds()
	feedPanel = panel("KillFeed", Vector2.new(1, 0), UDim2.new(1, -24, 0, 272), UDim2.fromOffset(420, 200))
	local layout = Theme.list(feedPanel, 4, false, Enum.HorizontalAlignment.Right)
	layout.VerticalAlignment = Enum.VerticalAlignment.Top
	toastPanel = panel("Toasts", Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0, 86), UDim2.fromOffset(560, 150))
	Theme.list(toastPanel, 4, false, Enum.HorizontalAlignment.Center)
end

local feedOrder = 0

local function addFeed(data: { [string]: any })
	local victim = if type(data.victim) == "string" then data.victim else "?"
	local killer = if type(data.killer) == "string" then data.killer else nil
	local mySquad = State.squadId()
	local text: string
	if data.source == "ring" then
		text = `{victim} was consumed by the ring`
	elseif data.source == "bleedout" then
		text = `{victim} bled out`
	elseif killer and killer ~= victim then
		local verb = if data.kind == "knock" then "knocked" else "eliminated"
		text = `{killer}  {verb}  {victim}`
		if type(data.weapon) == "string" then
			text ..= `   [{data.weapon}]`
		end
	else
		text = if data.kind == "knock" then `{victim} was knocked` else `{victim} was eliminated`
	end
	local involvesUs = mySquad ~= 0 and (data.killerSquad == mySquad or data.victimSquad == mySquad)
	feedOrder += 1
	local label = Theme.text(feedPanel, text, 14, {
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 24),
		BackgroundTransparency = 0.35,
		BackgroundColor3 = if data.victimSquad == mySquad and mySquad ~= 0 then Color3.fromRGB(90, 20, 20) else C.panel,
		TextColor3 = if involvesUs then C.teammate else C.text,
		LayoutOrder = -feedOrder,
	})
	Theme.padding(label, 4)
	Theme.corner(label, 4)
	local labels: { TextLabel } = {}
	for _, c in feedPanel:GetChildren() do
		if c:IsA("TextLabel") then
			table.insert(labels, c :: TextLabel)
		end
	end
	if #labels > 6 then
		table.sort(labels, function(a: TextLabel, b: TextLabel): boolean
			return a.LayoutOrder > b.LayoutOrder
		end)
		labels[#labels]:Destroy()
	end
	task.delay(7, function()
		if label.Parent then
			TweenService:Create(label, TweenInfo.new(0.5), { TextTransparency = 1, BackgroundTransparency = 1 }):Play()
			task.wait(0.5)
			label:Destroy()
		end
	end)
end

local TOAST_COLORS: { [string]: Color3 } = {
	info = C.text,
	good = C.good,
	warn = C.warn,
	bad = C.bad,
}

local toastOrder = 0
local function toast(text: string, kind: string)
	toastOrder += 1
	local label = Theme.text(toastPanel, text, 15, {
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 26),
		BackgroundTransparency = 0.3,
		BackgroundColor3 = C.panel,
		TextColor3 = TOAST_COLORS[kind] or C.text,
		TextXAlignment = Enum.TextXAlignment.Center,
		LayoutOrder = toastOrder,
	})
	Theme.padding(label, 5)
	Theme.corner(label, 4)
	local labels: { TextLabel } = {}
	for _, c in toastPanel:GetChildren() do
		if c:IsA("TextLabel") then
			table.insert(labels, c :: TextLabel)
		end
	end
	if #labels > 4 then
		table.sort(labels, function(a: TextLabel, b: TextLabel): boolean
			return a.LayoutOrder < b.LayoutOrder
		end)
		labels[1]:Destroy()
	end
	task.delay(3.2, function()
		if label.Parent then
			TweenService:Create(label, TweenInfo.new(0.4), { TextTransparency = 1, BackgroundTransparency = 1 }):Play()
			task.wait(0.4)
			label:Destroy()
		end
	end)
end
HUD.toast = toast

--------------------------------------------------------------------------------
-- Center messages, progress bars, hints
--------------------------------------------------------------------------------
local bigText: TextLabel
local subText: TextLabel
local progressFrame: Frame
local progressLabel: TextLabel
local progressBar: Theme.Bar
local hintLabel: TextLabel
local vignette: Frame
local vignetteStroke: UIStroke
local deadeyeFrame: Frame
local damageFlash = 0

local function buildCenter()
	local center = panel("Center", Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0, 160), UDim2.fromOffset(700, 90))
	bigText = Theme.text(center, "", 30, {
		Size = UDim2.new(1, 0, 0, 36),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Theme.fonts.heavy,
		TextStrokeTransparency = 0.4,
	})
	subText = Theme.text(center, "", 16, {
		Position = UDim2.fromOffset(0, 40),
		Size = UDim2.new(1, 0, 0, 40),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextStrokeTransparency = 0.5,
	})

	progressFrame = panel("Progress", Vector2.new(0.5, 1), UDim2.new(0.5, 0, 1, -110), UDim2.fromOffset(320, 40))
	progressLabel = Theme.text(progressFrame, "", 14, {
		Size = UDim2.new(1, 0, 0, 18),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeTransparency = 0.5,
	})
	progressBar = Theme.bar(progressFrame, { Position = UDim2.fromOffset(0, 22), Size = UDim2.new(1, 0, 0, 8) }, C.accent)

	hintLabel = Theme.text(screen, "", 15, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.5, 60),
		Size = UDim2.fromOffset(400, 20),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeTransparency = 0.4,
	})

	vignette = Theme.make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 0,
		Parent = screen,
	})
	vignetteStroke = Theme.make("UIStroke", {
		Color = C.bad,
		Thickness = 60,
		Transparency = 1,
		Parent = vignette,
	})
	deadeyeFrame = Theme.make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = screen,
	})
	Theme.make("UIStroke", { Color = Color3.fromRGB(255, 200, 60), Thickness = 30, Transparency = 0.6, Parent = deadeyeFrame })
end

local function setProgress(label: string?, fraction: number, color: Color3?)
	progressFrame.Visible = label ~= nil
	if label then
		progressLabel.Text = label
		progressBar.set(fraction, color or C.accent)
	end
end

local function displayNameOf(model: Model): string
	local n = model:GetAttribute("DisplayName")
	return if type(n) == "string" then n else model.Name
end

local function updateCenter(dt: number)
	local now = State.now()
	local mode = CameraController.mode()
	local big = ""
	local sub = ""
	local bigColor = C.text

	if mode == "ship" then
		big = "DROP SHIP"
		local openAt = State.num("ShipOpenAt")
		local ejectAt = State.num("ShipEjectAt")
		local jumpmaster = State.my("Jumpmaster") == true
		local inFormation = State.my("InFormation") == true
		if now < openAt then
			sub = string.format("Doors open in %ds", math.ceil(openAt - now))
		elseif jumpmaster then
			sub = "You are the jumpmaster. SPACE to drop the squad."
		elseif inFormation then
			sub = "Your jumpmaster picks the drop. X to leave formation."
		else
			sub = "SPACE to jump"
		end
		if ejectAt > now then
			sub ..= string.format("\nEveryone drops in %ds", math.ceil(ejectAt - now))
		end
	elseif mode == "spectate" then
		local target = CameraController.spectateTarget()
		if State.eliminated then
			big = "SQUAD ELIMINATED"
			bigColor = C.bad
		else
			big = "YOU WERE ELIMINATED"
			bigColor = C.bad
		end
		-- what happens next for me: respawn drop > banner in a box > banner carried
		local respawnLeft = State.respawnAt - now
		local bannerLeft = State.myNum("BannerExpiresAt") - now
		local status = ""
		if respawnLeft > 0 then
			big = "RESPAWNING"
			bigColor = C.good
			status = string.format("Dropping in at the beacon in %ds", math.ceil(respawnLeft))
		elseif not State.eliminated and bannerLeft > 0 then
			status = "Your banner can be collected for " .. Theme.fmtTime(bannerLeft)
		elseif not State.eliminated and State.bannerCarrier then
			status = State.bannerCarrier .. " has your banner"
		end
		if target then
			sub = "Spectating " .. displayNameOf(target) .. "  ·  click to switch"
		end
		if status ~= "" then
			sub = if sub == "" then status else status .. "\n" .. sub
		end
	elseif mode == "play" then
		if State.isDowned() then
			big = "YOU'RE DOWN"
			bigColor = C.bad
			sub = "Crawl to cover. A teammate can revive you."
		elseif State.moveMode == "skydive" then
			local root = State.root()
			big = ""
			sub = string.format(
				"ALT %dm  ·  SPD %d%s",
				if root then math.floor(root.Position.Y * 0.28) else 0,
				math.floor(State.skydiveSpeed),
				if Movement.isFollowing() then "\nFollowing your jumpmaster  ·  X to break formation" else "\nLook down to dive, ahead to glide"
			)
		elseif State.outsideRing then
			big = "OUTSIDE THE RING"
			bigColor = C.ring
			sub = string.format("Taking %d damage per second", math.floor(State.num("RingDps")))
		end
		local banners = State.myNum("BannerCount")
		if banners > 0 and big == "" then
			-- carried banners don't expire; only ones left in a box do
			sub = string.format(
				"Carrying %d banner%s  ·  take %s to a respawn beacon",
				banners,
				if banners == 1 then "" else "s",
				if banners == 1 then "it" else "them"
			)
		end
	end
	bigText.Text = big
	bigText.TextColor3 = bigColor
	subText.Text = sub

	-- progress: revive > banner > item > reload
	local revive = State.revive
	local banner = State.bannerProgress
	local using = State.usingItem
	local inv = State.inventory
	if revive then
		local frac = 1 - (revive.endsAt - now) / math.max(0.1, revive.duration)
		setProgress(if revive.role == "reviver" then "Reviving " .. revive.other else revive.other .. " is reviving you", frac, C.good)
	elseif banner then
		setProgress("Retrieving banner", 1 - (banner.endsAt - now) / math.max(0.1, banner.duration), C.teammate)
	elseif using then
		local def = Items.get(using.itemId)
		setProgress(
			"Using " .. (if def then def.name else using.itemId) .. "  ·  X to cancel",
			1 - (using.endsAt - now) / math.max(0.1, using.duration),
			C.good
		)
	elseif inv and inv.reloading then
		local slot = if inv.reloading.slot == 1 then inv.weapon1 else inv.weapon2
		local total = 2
		local wdef = if slot then WeaponDefs.get(slot.id) else nil
		if slot and wdef then
			total = WeaponDefs.reloadTime(wdef, slot.rarity)
		end
		setProgress("Reloading", 1 - (inv.reloading.endsAt - now) / total, C.text)
	else
		setProgress(nil, 0)
	end

	-- hints
	local hint = ""
	if mode == "play" and State.canAct() and State.moveMode ~= "zipline" and State.moveMode ~= "skydive" then
		local line = Movement.nearZipline()
		if line then
			hint = "E  ·  Ride zipline"
		end
	elseif State.moveMode == "zipline" then
		hint = "SPACE  ·  Let go"
	end
	hintLabel.Text = hint

	-- damage flash and low health edges
	damageFlash = math.max(0, damageFlash - dt * 2.2)
	local hum = State.humanoid()
	local low = if hum and mode == "play" then 1 - math.clamp(hum.Health / math.max(1, hum.MaxHealth) / 0.35, 0, 1) else 0
	local edge = math.max(damageFlash, low * 0.6, if State.isDowned() then 0.5 else 0)
	vignetteStroke.Transparency = 1 - edge * 0.55
	deadeyeFrame.Visible = now < State.deadeyeUntil and mode == "play"
end

-- Callouts for match events that have no screen of their own.
local function onMatchEvent(name: string, data: any)
	if type(data) ~= "table" or not State.inMatch() then
		return
	end
	local me = State.player.DisplayName
	if name == "SquadOut" then
		local mine = State.player:GetAttribute("SquadId")
		if data.squadId ~= mine and type(data.remaining) == "number" then
			toast(string.format("Squad eliminated  ·  %d left", data.remaining), "info")
		end
	elseif name == "BannerTaken" then
		-- the carrier and the owners already get their own notice from the server
		if type(data.by) == "string" and data.by ~= me and type(data.names) == "table" and not table.find(data.names, me) then
			toast(data.by .. " picked up " .. table.concat(data.names, ", ") .. "'s banner", "good")
		end
	elseif name == "Respawned" then
		if type(data.name) == "string" and data.name ~= me then
			toast(data.name .. " is back in the fight", "good")
		end
	elseif name == "RingRound" and type(data.round) == "number" then
		toast(string.format("Round %d  ·  next ring marked on the map", data.round), "warn")
	end
end

--------------------------------------------------------------------------------
-- Damage direction
--------------------------------------------------------------------------------
local arrows: Frame

local function onDamage(from: any, amount: any)
	if type(amount) == "number" and amount > 0 then
		damageFlash = math.min(1, damageFlash + 0.35 + amount / 120)
	end
	if typeof(from) ~= "Vector3" then
		return
	end
	local camera = workspace.CurrentCamera
	local root = State.root()
	local origin = if root then root.Position else camera.CFrame.Position
	local rel = camera.CFrame:VectorToObjectSpace(from - origin)
	local angle = math.atan2(rel.X, -rel.Z)
	local arrow = Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(math.sin(angle) * 130, -math.cos(angle) * 130),
		Size = UDim2.fromOffset(70, 6),
		Rotation = math.deg(angle),
		BackgroundColor3 = C.bad,
		BorderSizePixel = 0,
		Parent = arrows,
	})
	Theme.round(arrow)
	TweenService:Create(arrow, TweenInfo.new(1.4), { BackgroundTransparency = 1 }):Play()
	task.delay(1.45, function()
		arrow:Destroy()
	end)
end

--------------------------------------------------------------------------------
function HUD.init(gui: ScreenGui)
	screen = Theme.make("Frame", {
		Name = "HUD",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	buildCrosshair()
	buildVitals()
	buildWeapons()
	buildSquad()
	buildCompass()
	buildFeeds()
	buildCenter()
	arrows = Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(0, 0),
		BackgroundTransparency = 1,
		Parent = screen,
	})

	State.Hit:Connect(onHit)
	State.DamageTaken:Connect(onDamage)
	State.Notified:Connect(toast)
	State.KillFeed:Connect(addFeed)
	State.MatchEvent:Connect(onMatchEvent)

	local function rescale()
		local y = workspace.CurrentCamera.ViewportSize.Y
		local s = math.clamp(y / 900, 0.65, 1.35)
		for _, scale in scales do
			scale.Scale = s
		end
	end
	rescale()
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)

	RunService.RenderStepped:Connect(function(dt)
		screen.Visible = not State.uiOpen("map") and not State.uiOpen("legendSelect")
		updateCrosshair()
		updateVitals()
		updateWeapons()
		updateSquad()
		updateCompass()
		updateCenter(dt)
	end)
end

return HUD
