--!strict
-- Every screen that is not the HUD: lobby banner and controls card, legend
-- select, the lobby legend kiosk, death boxes, the inventory (Tab), the
-- death and end-of-match screens, and the developer panel (F2).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Legends = require(Shared.Defs.Legends)
local Items = require(Shared.Defs.Items)
local Rarity = require(Shared.Defs.Rarity)
local WeaponDefs = require(Shared.Defs.Weapons)

local Controllers = script.Parent.Parent.Controllers
local State = require(Controllers.State)
local Sounds = require(Controllers.Sounds)
local Theme = require(script.Parent.Theme)

local Menus = {}
local C = Theme.colors

local gui: ScreenGui

local function overlay(name: string, transparency: number?): Frame
	return Theme.make("Frame", {
		Name = name,
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = C.bg,
		BackgroundTransparency = transparency or 0.25,
		Visible = false,
		ZIndex = 30,
		Parent = gui,
	})
end

local function window(parent: Instance, title: string, size: UDim2): (Frame, Frame)
	local frame = Theme.frame(parent, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = size,
		BackgroundTransparency = 0.05,
	})
	Theme.corner(frame, 10)
	Theme.stroke(frame, C.line, 1, 0.3)
	Theme.text(frame, title, 22, {
		Position = UDim2.fromOffset(20, 14),
		Size = UDim2.new(1, -40, 0, 28),
		FontFace = Theme.fonts.heavy,
	})
	local body = Theme.make("Frame", {
		Position = UDim2.fromOffset(20, 52),
		Size = UDim2.new(1, -40, 1, -68),
		BackgroundTransparency = 1,
		Parent = frame,
	})
	return frame, body
end

local function clearChildren(parent: Instance, keepLayouts: boolean?)
	for _, child in parent:GetChildren() do
		if keepLayouts and (child:IsA("UIListLayout") or child:IsA("UIGridLayout") or child:IsA("UIPadding")) then
			continue
		end
		child:Destroy()
	end
end

--------------------------------------------------------------------------------
-- Lobby banner and controls card
--------------------------------------------------------------------------------
local lobbyBanner: Frame
local lobbyTitle: TextLabel
local lobbySub: TextLabel
local profileLabel: TextLabel
local controlsCard: Frame

local CONTROLS = {
	{ "WASD", "Move" },
	{ "Space", "Jump · mantle ledges" },
	{ "Shift", "Sprint" },
	{ "C / Ctrl", "Crouch · slide while sprinting" },
	{ "LMB / RMB", "Fire / aim" },
	{ "R", "Reload" },
	{ "1 · 2 · 3", "Weapons · holster" },
	{ "4 · 5", "Small / big heal (smart)" },
	{ "6 · 7", "Phoenix kit · ult accelerant" },
	{ "G · F", "Grenade · melee" },
	{ "Q · Z", "Tactical · ultimate" },
	{ "E", "Interact · revive · zipline" },
	{ "T / MMB", "Ping (twice = danger)" },
	{ "Tab · M", "Inventory · map" },
	{ "X", "Cancel heal · leave formation" },
	{ "L", "Back to lobby when you're out" },
}

local function buildLobby()
	lobbyBanner = Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 90),
		Size = UDim2.fromOffset(640, 90),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	lobbyTitle = Theme.text(lobbyBanner, "", 30, {
		Size = UDim2.new(1, 0, 0, 36),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Theme.fonts.heavy,
		TextStrokeTransparency = 0.4,
	})
	lobbySub = Theme.text(lobbyBanner, "", 16, {
		Position = UDim2.fromOffset(0, 40),
		Size = UDim2.new(1, 0, 0, 20),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeTransparency = 0.5,
	})
	profileLabel = Theme.text(lobbyBanner, "", 14, {
		Position = UDim2.fromOffset(0, 64),
		Size = UDim2.new(1, 0, 0, 18),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = C.dim,
		TextStrokeTransparency = 0.6,
	})

	controlsCard = Theme.frame(gui, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 24, 0.5, 0),
		Size = UDim2.fromOffset(300, 30 + #CONTROLS * 19),
		BackgroundTransparency = 0.3,
	})
	Theme.corner(controlsCard, 8)
	Theme.padding(controlsCard, 10)
	Theme.text(controlsCard, "CONTROLS  ·  H to hide", 13, { Size = UDim2.new(1, 0, 0, 18), TextColor3 = C.accent })
	for i, row in CONTROLS do
		Theme.text(controlsCard, row[1], 12, {
			Position = UDim2.fromOffset(0, 4 + i * 19),
			Size = UDim2.fromOffset(78, 18),
			TextColor3 = C.warn,
		})
		Theme.text(controlsCard, row[2], 12, {
			Position = UDim2.fromOffset(84, 4 + i * 19),
			Size = UDim2.new(1, -84, 0, 18),
			FontFace = Theme.fonts.medium,
		})
	end
	Theme.make("UIScale", { Parent = controlsCard })
end

local controlsHidden = false

local function updateLobby()
	local inLobby = not State.inMatch()
	lobbyBanner.Visible = inLobby
	controlsCard.Visible = inLobby and not controlsHidden and not State.uiOpen()
	if not inLobby then
		return
	end
	local phase = State.phase()
	local now = State.now()
	if phase == "Waiting" then
		local need = State.num("MinPlayers")
		local have = #Players:GetPlayers()
		lobbyTitle.Text = "WAITING FOR PLAYERS"
		lobbySub.Text = string.format("%d / %d needed  ·  bots fill the rest of the lobby", have, math.max(need, 1))
	elseif phase == "Countdown" then
		lobbyTitle.Text = "MATCH STARTS IN " .. tostring(math.max(0, math.ceil(State.num("PhaseEndsAt") - now)))
		lobbySub.Text = "Warm up on the firing range while you wait"
	else
		lobbyTitle.Text = "MATCH IN PROGRESS"
		lobbySub.Text = "You'll drop into the next one"
	end
	profileLabel.Text = string.format(
		"LEVEL %d  ·  %d / %d XP  ·  WINS %d  ·  KILLS %d  ·  MATCHES %d",
		math.max(1, State.myNum("Level")),
		State.myNum("XPInLevel"),
		Config.XP_PER_LEVEL,
		State.myNum("Wins"),
		State.myNum("TotalKills"),
		State.myNum("Matches")
	)
end

--------------------------------------------------------------------------------
-- Legend cards (legend select and the lobby kiosk)
--------------------------------------------------------------------------------
type Card = { id: string, button: TextButton, status: TextLabel }

local function buildCards(parent: Instance, onPick: (string) -> ()): { Card }
	local grid = Theme.make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = parent,
	})
	Theme.make("UIGridLayout", {
		CellSize = UDim2.new(0.2, -10, 1, -10),
		CellPadding = UDim2.fromOffset(10, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = grid,
	})
	local cards: { Card } = {}
	for i, legend in Legends.list do
		local button = Theme.make("TextButton", {
			Text = "",
			AutoButtonColor = true,
			BackgroundColor3 = C.panelLight,
			BorderSizePixel = 0,
			LayoutOrder = i,
			Parent = grid,
		})
		Theme.corner(button, 8)
		Theme.padding(button, 12)
		Theme.make("Frame", {
			Size = UDim2.new(1, 0, 0, 4),
			BackgroundColor3 = legend.color,
			BorderSizePixel = 0,
			Parent = button,
		})
		Theme.text(button, legend.name, 22, {
			Position = UDim2.fromOffset(0, 10),
			TextColor3 = legend.color,
			FontFace = Theme.fonts.heavy,
		})
		Theme.text(button, legend.role:upper(), 12, { Position = UDim2.fromOffset(0, 38), TextColor3 = C.dim })
		Theme.text(button, legend.tagline, 12, {
			Position = UDim2.fromOffset(0, 58),
			Size = UDim2.new(1, 0, 0, 34),
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			FontFace = Theme.fonts.medium,
		})
		local y = 98
		for _, ability in {
			{ "PASSIVE", legend.passive.name, legend.passive.description },
			{ "TACTICAL  Q", legend.tactical.name, legend.tactical.description },
			{ "ULTIMATE  Z", legend.ultimate.name, legend.ultimate.description },
		} do
			Theme.text(button, ability[1] .. "  ·  " .. ability[2], 12, {
				Position = UDim2.fromOffset(0, y),
				TextColor3 = C.warn,
				TextTruncate = Enum.TextTruncate.AtEnd,
			})
			Theme.text(button, ability[3], 11, {
				Position = UDim2.fromOffset(0, y + 17),
				Size = UDim2.new(1, 0, 0, 44),
				TextWrapped = true,
				TextYAlignment = Enum.TextYAlignment.Top,
				FontFace = Theme.fonts.regular,
				TextColor3 = C.dim,
			})
			y += 66
		end
		local status = Theme.text(button, "", 14, {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.fromScale(0, 1),
			TextXAlignment = Enum.TextXAlignment.Center,
		})
		button.Activated:Connect(function()
			Sounds.play("click")
			onPick(legend.id)
		end)
		table.insert(cards, { id = legend.id, button = button, status = status })
	end
	return cards
end

local selectOverlay: Frame
local selectTimer: TextLabel
local selectRoster: TextLabel
local selectCards: { Card }
local selectRemote: RemoteEvent

local function buildLegendSelect()
	selectOverlay = overlay("LegendSelect", 0.15)
	Theme.text(selectOverlay, "CHOOSE YOUR LEGEND", 34, {
		Position = UDim2.fromOffset(40, 26),
		Size = UDim2.new(1, -80, 0, 40),
		FontFace = Theme.fonts.heavy,
	})
	selectTimer = Theme.text(selectOverlay, "", 28, {
		Position = UDim2.fromOffset(40, 26),
		Size = UDim2.new(1, -80, 0, 40),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = C.accent,
		FontFace = Theme.fonts.heavy,
	})
	selectRoster = Theme.text(selectOverlay, "", 16, {
		Position = UDim2.fromOffset(40, 70),
		Size = UDim2.new(1, -80, 0, 22),
		TextColor3 = C.dim,
	})
	local holder = Theme.make("Frame", {
		Position = UDim2.fromOffset(40, 110),
		Size = UDim2.new(1, -80, 1, -150),
		BackgroundTransparency = 1,
		Parent = selectOverlay,
	})
	selectCards = buildCards(holder, function(id)
		selectRemote:FireServer(id)
	end)
end

local function updateLegendSelect()
	local open = State.phase() == "LegendSelect" and State.inMatch()
	selectOverlay.Visible = open
	State.setUi("legendSelect", open)
	if not open then
		return
	end
	selectTimer.Text = tostring(math.max(0, math.ceil(State.num("PhaseEndsAt") - State.now())))
	local squad = State.mySquad()
	local taken: { [string]: string } = {}
	local parts = {}
	if squad then
		for _, m in squad.members do
			local legend = Legends.get(m.legend)
			table.insert(parts, m.name .. ": " .. (if legend then legend.name else "picking..."))
			if m.legend ~= "" then
				taken[m.legend] = m.name
			end
		end
	end
	selectRoster.Text = "YOUR SQUAD  ·  " .. table.concat(parts, "   ·   ")
	local mine = State.legend()
	for _, card in selectCards do
		local who = taken[card.id]
		if card.id == mine then
			card.status.Text = "SELECTED"
			card.status.TextColor3 = C.good
			card.button.BackgroundColor3 = Color3.fromRGB(40, 58, 44)
		elseif who then
			card.status.Text = "TAKEN BY " .. who:upper()
			card.status.TextColor3 = C.bad
			card.button.BackgroundColor3 = Color3.fromRGB(46, 30, 30)
		else
			card.status.Text = "CLICK TO PICK"
			card.status.TextColor3 = C.dim
			card.button.BackgroundColor3 = C.panelLight
		end
	end
end

local kioskOverlay: Frame
local kioskCards: { Card }
local practiceRemote: RemoteEvent

local function setKiosk(open: boolean)
	kioskOverlay.Visible = open
	State.setUi("kiosk", open)
end

local function buildKiosk()
	kioskOverlay = overlay("LegendKiosk", 0.2)
	Theme.text(kioskOverlay, "PRACTICE AS...", 30, {
		Position = UDim2.fromOffset(40, 26),
		Size = UDim2.new(1, -80, 0, 36),
		FontFace = Theme.fonts.heavy,
	})
	Theme.button(kioskOverlay, "Close", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -40, 0, 24),
		Size = UDim2.fromOffset(110, 36),
	}, function()
		setKiosk(false)
	end)
	local holder = Theme.make("Frame", {
		Position = UDim2.fromOffset(40, 80),
		Size = UDim2.new(1, -80, 1, -120),
		BackgroundTransparency = 1,
		Parent = kioskOverlay,
	})
	kioskCards = buildCards(holder, function(id)
		practiceRemote:FireServer(id)
		setKiosk(false)
	end)
end

local function updateKiosk()
	if not kioskOverlay.Visible then
		return
	end
	local mine = State.legend()
	for _, card in kioskCards do
		card.status.Text = if card.id == mine then "CURRENT" else "CLICK TO SWITCH"
		card.status.TextColor3 = if card.id == mine then C.good else C.dim
	end
end

--------------------------------------------------------------------------------
-- Death boxes
--------------------------------------------------------------------------------
local boxOverlay: Frame
local boxWindow: Frame
local boxList: ScrollingFrame
local boxTitle: TextLabel
local boxId: string? = nil
local takeRemote: RemoteEvent
local retrieveRemote: RemoteEvent

local function setBox(open: boolean)
	boxOverlay.Visible = open
	State.setUi("box", open)
	if not open then
		boxId = nil
	end
end

local function buildBox()
	boxOverlay = overlay("DeathBox", 1)
	local frame, body = window(boxOverlay, "DEATH BOX", UDim2.fromOffset(460, 520))
	boxWindow = frame
	boxTitle = Theme.text(boxWindow, "", 14, {
		Position = UDim2.fromOffset(20, 40),
		Size = UDim2.new(1, -40, 0, 16),
		TextColor3 = C.dim,
	})
	Theme.button(boxWindow, "Close", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 14),
		Size = UDim2.fromOffset(80, 30),
	}, function()
		setBox(false)
	end)
	boxList = Theme.make("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 12),
		Size = UDim2.new(1, 0, 1, -12),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = body,
	})
	Theme.list(boxList, 6)
end

local function showBox(data: any)
	if type(data) ~= "table" or type(data.id) ~= "string" or type(data.entries) ~= "table" then
		return
	end
	boxId = data.id
	boxTitle.Text = (if type(data.owner) == "string" then data.owner .. "'s box" else "Box") .. "  ·  click an item to take it"
	clearChildren(boxList, true)
	local order = 0
	if data.canRetrieve and type(data.banners) == "table" and #data.banners > 0 then
		order += 1
		local names = table.concat(data.banners, ", ")
		local b = Theme.button(boxList, "Retrieve banner: " .. names, {
			Size = UDim2.new(1, -8, 0, 40),
			BackgroundColor3 = Color3.fromRGB(30, 70, 90),
			LayoutOrder = order,
		}, function()
			retrieveRemote:FireServer(boxId)
		end)
		b.TextWrapped = true
	end
	for _, entry in data.entries do
		if type(entry) ~= "table" then
			continue
		end
		order += 1
		local rarity = if type(entry.rarity) == "number" then entry.rarity else 0
		local label = tostring(entry.name or entry.id)
		if type(entry.count) == "number" and entry.count > 1 then
			label ..= "  x" .. entry.count
		end
		local b = Theme.button(boxList, label, {
			Size = UDim2.new(1, -8, 0, 36),
			TextXAlignment = Enum.TextXAlignment.Left,
			LayoutOrder = order,
		}, function()
			if boxId and type(entry.index) == "number" then
				takeRemote:FireServer(boxId, entry.index)
				Sounds.play("click")
			end
		end)
		Theme.padding(b, 10)
		Theme.make("Frame", {
			Position = UDim2.fromOffset(-10, -10),
			Size = UDim2.new(0, 4, 1, 20),
			BackgroundColor3 = if rarity > 0 then Rarity.color(rarity) else C.line,
			BorderSizePixel = 0,
			Parent = b,
		})
	end
	if order == 0 then
		Theme.text(boxList, "Empty", 16, { TextColor3 = C.dim })
	end
	setBox(true)
end

local function boxModel(id: string): Model?
	local folder = State.dynamicFolder("DeathBoxes")
	if not folder then
		return nil
	end
	for _, m in folder:GetChildren() do
		if m:IsA("Model") and m:GetAttribute("BoxId") == id then
			return m
		end
	end
	return nil
end

local function updateBox()
	local id = boxId
	if not id or not boxOverlay.Visible then
		return
	end
	local model = boxModel(id)
	local root = State.root()
	if not model or not root or not State.canAct() then
		setBox(false)
		return
	end
	if (model:GetPivot().Position - root.Position).Magnitude > Config.BOX_DISTANCE + 4 then
		setBox(false)
	end
end

--------------------------------------------------------------------------------
-- Inventory (Tab)
--------------------------------------------------------------------------------
local invOverlay: Frame
local invBody: GuiObject
local invOpen = false
local dropRemote: RemoteEvent
local useRemote: RemoteEvent

local function setInventory(open: boolean)
	invOpen = open
	invOverlay.Visible = open
	State.setUi("inventory", open)
end

type RowButton = { label: string, fn: () -> () }

local function itemRow(parent: Instance, order: number, color: Color3, text: string, buttons: { RowButton })
	local row = Theme.frame(parent, {
		Size = UDim2.new(1, -8, 0, 34),
		LayoutOrder = order,
		BackgroundColor3 = C.panelLight,
	})
	Theme.corner(row, 4)
	Theme.make("Frame", {
		Size = UDim2.new(0, 4, 1, 0),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = row,
	})
	Theme.text(row, text, 14, {
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -12 - #buttons * 74, 1, 0),
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	for i, spec in buttons do
		Theme.button(row, spec.label, {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -4 - (i - 1) * 74, 0.5, 0),
			Size = UDim2.fromOffset(68, 26),
			TextSize = 13,
		}, spec.fn)
	end
end

local function refreshInventory()
	if not invOpen then
		return
	end
	clearChildren(invBody, true)
	local inv = State.inventory
	if not inv then
		Theme.text(invBody, "Nothing yet", 16, { TextColor3 = C.dim })
		return
	end
	local order = 0
	local function header(text: string)
		order += 1
		Theme.text(invBody, text, 13, { LayoutOrder = order, TextColor3 = C.accent })
	end
	header("WEAPONS")
	for i = 1, 2 do
		local slot = if i == 1 then inv.weapon1 else inv.weapon2
		order += 1
		if slot then
			local def = WeaponDefs.get(slot.id)
			local name = if def then def.name else slot.id
			itemRow(invBody, order, Rarity.color(slot.rarity), string.format("%d · %s (%s)  %d/%d", i, name, Rarity.name(slot.rarity), slot.mag, slot.magSize), {
				{
					label = "Drop",
					fn = function()
						dropRemote:FireServer("weapon", i)
					end,
				},
			})
		else
			itemRow(invBody, order, C.line, string.format("%d · Empty", i), {})
		end
	end
	header("GEAR")
	order += 1
	itemRow(invBody, order, Rarity.color(inv.armor), if inv.armor > 0 then Rarity.name(inv.armor) .. " armor" else "No armor", {})
	order += 1
	itemRow(invBody, order, Rarity.color(inv.backpack), if inv.backpack > 0 then Rarity.name(inv.backpack) .. " backpack" else "No backpack", {})
	header(string.format("BACKPACK  %d / %d slots%s", inv.used, inv.capacity, if inv.infinite then "  ·  infinite ammo" else ""))
	local ids = {}
	for id, n in inv.items do
		if n > 0 then
			table.insert(ids, id)
		end
	end
	table.sort(ids, function(a, b)
		local da, db = Items.get(a), Items.get(b)
		return (if da then da.sortOrder else 99) < (if db then db.sortOrder else 99)
	end)
	for _, id in ids do
		local def = Items.get(id)
		order += 1
		local buttons: { RowButton } = {
			{
				label = "Drop",
				fn = function()
					dropRemote:FireServer("item", id)
				end,
			},
		}
		if def and (def.kind == "heal" or def.kind == "utility") then
			table.insert(buttons, {
				label = "Use",
				fn = function()
					useRemote:FireServer(id)
					setInventory(false)
				end,
			})
		end
		itemRow(invBody, order, if def then def.color else C.line, string.format("%s  x%d", if def then def.name else id, inv.items[id]), buttons)
	end
end

local function buildInventory()
	invOverlay = overlay("Inventory", 0.45)
	local _, body = window(invOverlay, "INVENTORY  ·  Tab to close", UDim2.fromOffset(520, 600))
	local scroll = Theme.make("ScrollingFrame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = body,
	})
	invBody = scroll
	Theme.list(scroll, 6)
end

--------------------------------------------------------------------------------
-- Death and end screens
--------------------------------------------------------------------------------
local deathHint: TextLabel
local placementLabel: TextLabel
local summaryOverlay: Frame
local summaryBody: Frame
local summaryTitle: TextLabel
local returnRemote: RemoteEvent

local function setSummary(open: boolean)
	summaryOverlay.Visible = open
	State.setUi("summary", open)
end

local function buildEndScreens()
	deathHint = Theme.text(gui, "", 15, {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -40),
		Size = UDim2.fromOffset(600, 20),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeTransparency = 0.4,
	})
	placementLabel = Theme.text(gui, "", 20, {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -64),
		Size = UDim2.fromOffset(600, 26),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Theme.fonts.heavy,
		TextStrokeTransparency = 0.4,
	})

	summaryOverlay = overlay("Summary", 0.2)
	local frame, body = window(summaryOverlay, "", UDim2.fromOffset(560, 560))
	summaryTitle = Theme.text(frame, "", 40, {
		Position = UDim2.fromOffset(20, 12),
		Size = UDim2.new(1, -40, 0, 46),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Theme.fonts.heavy,
	})
	body.Position = UDim2.fromOffset(20, 70)
	body.Size = UDim2.new(1, -40, 1, -140)
	summaryBody = body
	Theme.list(body, 4)
	Theme.button(frame, "Back to lobby", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -18),
		Size = UDim2.fromOffset(220, 42),
		BackgroundColor3 = C.accent,
	}, function()
		returnRemote:FireServer()
		setSummary(false)
	end)
end

local function line(text: string, size: number, color: Color3?, order: number)
	Theme.text(summaryBody, text, size, { LayoutOrder = order, TextColor3 = color or C.text })
end

local function showSummary(data: any)
	if type(data) ~= "table" then
		return
	end
	clearChildren(summaryBody, true)
	local placement = if type(data.placement) == "number" then data.placement else 0
	local total = if type(data.total) == "number" then data.total else 0
	if data.won then
		summaryTitle.Text = "CHAMPIONS"
		summaryTitle.TextColor3 = C.warn
	else
		summaryTitle.Text = string.format("#%d of %d", placement, total)
		summaryTitle.TextColor3 = C.text
	end
	local order = 0
	local function add(text: string, size: number, color: Color3?)
		order += 1
		line(text, size, color, order)
	end
	if type(data.winners) == "table" and #data.winners > 0 then
		add("Winning squad: " .. table.concat(data.winners, ", "), 15, C.dim)
	end
	local stats = if type(data.stats) == "table" then data.stats else {}
	add(" ", 6)
	add(
		string.format(
			"Kills %d   ·   Knocks %d   ·   Damage %d",
			tonumber(stats.kills) or 0,
			tonumber(stats.knocks) or 0,
			tonumber(stats.damage) or 0
		),
		18
	)
	add(string.format("Revives %d   ·   Respawns %d", tonumber(stats.revives) or 0, tonumber(stats.respawns) or 0), 16, C.dim)
	local xp = data.xp
	if type(xp) == "table" then
		add(" ", 6)
		add("EXPERIENCE", 14, C.accent)
		if type(xp.lines) == "table" then
			for _, entry in xp.lines do
				if type(entry) == "table" then
					add(string.format("%s   +%d", tostring(entry.label), tonumber(entry.xp) or 0), 15)
				end
			end
		end
		add(string.format("Total   +%d XP   ·   Level %d", tonumber(xp.gained) or 0, tonumber(xp.level) or 1), 17, C.good)
		if xp.levelUp then
			add("LEVEL UP!", 20, C.warn)
		end
		if xp.saved == false then
			add("Progress couldn't be saved this time (data store unavailable)", 12, C.bad)
		end
	end
	setSummary(true)
end

local function updateDeath()
	local out = State.inMatch() and (State.myState() == "Dead" or State.eliminated)
	if out and not summaryOverlay.Visible then
		deathHint.Text = "L  ·  return to the lobby" .. (if not State.eliminated then "   ·   your squad can still respawn you" else "")
	else
		deathHint.Text = ""
	end
	if not out then
		placementLabel.Text = ""
	end
end

--------------------------------------------------------------------------------
-- Dev panel (F2) for Studio testing and the place owner
--------------------------------------------------------------------------------
local devOverlay: Frame
local devRemote: RemoteEvent

local function buildDev()
	devOverlay = Theme.frame(gui, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 24, 0.5, 0),
		Size = UDim2.fromOffset(180, 360),
		Visible = false,
		ZIndex = 40,
	})
	Theme.corner(devOverlay, 8)
	Theme.padding(devOverlay, 8)
	Theme.list(devOverlay, 4)
	Theme.text(devOverlay, "DEV  ·  F2", 14, { TextColor3 = C.accent })
	local commands = {
		{ "start", "Start match now" },
		{ "finish", "End match" },
		{ "ring", "Skip ring round" },
		{ "ult", "Full ultimate" },
		{ "armor", "Purple armor" },
		{ "heal", "Full heal" },
		{ "loot", "Drop loot here" },
		{ "down", "Knock yourself" },
	}
	for i, cmd in commands do
		Theme.button(devOverlay, cmd[2], {
			Size = UDim2.new(1, 0, 0, 32),
			TextSize = 13,
			LayoutOrder = i,
		}, function()
			devRemote:FireServer(cmd[1])
		end)
	end
end

local function setDev(open: boolean)
	devOverlay.Visible = open
	State.setUi("dev", open)
end

--------------------------------------------------------------------------------
function Menus.init(screenGui: ScreenGui)
	gui = screenGui
	selectRemote = Net.event("SelectLegend")
	practiceRemote = Net.event("PracticeLegend")
	takeRemote = Net.event("TakeFromBox")
	retrieveRemote = Net.event("RetrieveBanner")
	dropRemote = Net.event("DropItem")
	useRemote = Net.event("UseItem")
	returnRemote = Net.event("ReturnToLobby")
	devRemote = Net.event("DevCommand")

	buildLobby()
	buildLegendSelect()
	buildKiosk()
	buildBox()
	buildInventory()
	buildEndScreens()
	buildDev()

	State.MatchEvent:Connect(function(name: string, data: any)
		if name == "OpenLegendKiosk" then
			setKiosk(true)
		elseif name == "BoxOpened" then
			showBox(data)
		elseif name == "BoxClosed" then
			if type(data) == "table" and data.id == boxId then
				setBox(false)
			end
		elseif name == "MatchSummary" then
			showSummary(data)
		elseif name == "SquadEliminated" then
			if type(data) == "table" and type(data.placement) == "number" then
				placementLabel.Text = string.format("Your squad placed #%d of %d", data.placement, tonumber(data.total) or 0)
			end
		elseif name == "MatchEnded" then
			if type(data) == "table" and type(data.winners) == "table" and #data.winners > 0 then
				State.Notified:Fire("Champions: " .. table.concat(data.winners, ", "), "good")
			end
		elseif name == "EnteredLobby" then
			setSummary(false)
			setBox(false)
			setInventory(false)
			placementLabel.Text = ""
		elseif name == "MatchStarted" then
			setKiosk(false)
			setSummary(false)
		end
	end)
	State.InventoryChanged:Connect(refreshInventory)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		local key = input.KeyCode
		if key == Enum.KeyCode.Tab then
			if invOpen then
				setInventory(false)
			elseif not State.uiOpen() and State.humanoid() then
				setInventory(true)
				refreshInventory()
			end
		elseif key == Enum.KeyCode.Escape then
			if invOpen then
				setInventory(false)
			end
			if boxOverlay.Visible then
				setBox(false)
			end
			if kioskOverlay.Visible then
				setKiosk(false)
			end
			if devOverlay.Visible then
				setDev(false)
			end
		elseif key == Enum.KeyCode.H then
			controlsHidden = not controlsHidden
		elseif key == Enum.KeyCode.L then
			if State.inMatch() and (State.myState() == "Dead" or State.eliminated or State.phase() == "Ended") then
				returnRemote:FireServer()
			end
		elseif key == Enum.KeyCode.F2 then
			if State.my("IsDev") == true then
				setDev(not devOverlay.Visible)
			end
		end
	end)

	RunService.RenderStepped:Connect(function()
		updateLobby()
		updateLegendSelect()
		updateKiosk()
		updateBox()
		updateDeath()
		if invOpen and (not State.humanoid() or State.aboard()) then
			setInventory(false)
		end
	end)
end

return Menus
