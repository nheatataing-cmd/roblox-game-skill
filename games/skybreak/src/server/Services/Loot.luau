--!strict
-- World loot: floor items, supply bins, death boxes and care packages.

local Combatants = require(script.Parent.Combatants)
local World = require(script.Parent.World)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Validate = require(Shared.Util.Validate)
local RateLimiter = require(Shared.Util.RateLimiter)
local Items = require(Shared.Defs.Items)
local Weapons = require(Shared.Defs.Weapons)
local Rarity = require(Shared.Defs.Rarity)
local LootTables = require(Shared.Logic.LootTables)

type Combatant = Combatants.Combatant
type LootEntry = Items.LootEntry

export type DeathBox = {
	id: string,
	model: Model,
	ownerName: string,
	squadId: number,
	entries: { LootEntry },
	banners: { Combatant },
}

local Loot = {}
local S: any

local worldItems: { [string]: { model: Model, entry: LootEntry } } = {}
local deathBoxes: { [string]: DeathBox } = {}
local nextId = 0
local binPrompts: { [Model]: ProximityPrompt } = {}
local takeLimiter = RateLimiter.new(10, 15)
local matchEvent: RemoteEvent

local function newId(prefix: string): string
	nextId += 1
	return prefix .. nextId
end

local function rand(): number
	return math.random()
end

--------------------------------------------------------------------------------
-- Visuals
--------------------------------------------------------------------------------
local function entryName(entry: LootEntry): string
	if entry.kind == "weapon" then
		local def = Weapons.get(entry.id)
		return `{Rarity.name(entry.rarity)} {if def then def.name else entry.id}`
	end
	return Items.describe(entry)
end
Loot.entryName = entryName

local function entryColor(entry: LootEntry): Color3
	if entry.kind == "item" then
		local def = Items.get(entry.id)
		return if def then def.color else Color3.new(1, 1, 1)
	end
	return Rarity.color(entry.rarity)
end

local function makePart(parent: Instance, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CastShadow = false
	p.Size = size
	if shape then
		p.Shape = shape
	end
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- Builds the little 3D model for a loot entry, resting at `position`.
local function buildItemModel(entry: LootEntry, position: Vector3): (Model, BasePart)
	local model = Instance.new("Model")
	model.Name = "LootItem"
	local yaw = math.random() * math.pi * 2
	local base = CFrame.new(position) * CFrame.Angles(0, yaw, 0)
	local color = entryColor(entry)
	local main: BasePart
	if entry.kind == "weapon" then
		local def = Weapons.get(entry.id)
		local len = if def then def.length else 2
		main = makePart(model, Vector3.new(0.5, 0.7, len), base * CFrame.new(0, 0.35, 0), if def then def.bodyColor else Color3.new(0.2, 0.2, 0.2), Enum.Material.Metal)
		makePart(model, Vector3.new(0.3, 0.3, len * 0.5), base * CFrame.new(0, 0.55, -len * 0.6), Color3.fromRGB(40, 40, 44), Enum.Material.Metal)
		makePart(model, Vector3.new(0.52, 0.2, len * 0.6), base * CFrame.new(0, 0.62, 0.1), color, Enum.Material.Neon)
	elseif entry.kind == "armor" then
		main = makePart(model, Vector3.new(1.6, 1.8, 0.7), base * CFrame.new(0, 0.9, 0), Color3.fromRGB(60, 62, 70), Enum.Material.Fabric)
		makePart(model, Vector3.new(1.65, 0.5, 0.75), base * CFrame.new(0, 1.1, 0), color, Enum.Material.Neon)
	elseif entry.kind == "backpack" then
		main = makePart(model, Vector3.new(1.4, 1.6, 0.9), base * CFrame.new(0, 0.8, 0), Color3.fromRGB(90, 80, 60), Enum.Material.Fabric)
		makePart(model, Vector3.new(1.45, 0.3, 0.95), base * CFrame.new(0, 1.2, 0), color, Enum.Material.Neon)
	else
		local def = Items.get(entry.id)
		local kind = if def then def.kind else "ammo"
		if kind == "heal" then
			main = makePart(model, Vector3.new(1.2, 0.9, 0.9), base * CFrame.new(0, 0.45, 0) * CFrame.Angles(0, 0, math.rad(90)), color, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
		elseif kind == "grenade" then
			main = makePart(model, Vector3.new(0.9, 0.9, 0.9), base * CFrame.new(0, 0.45, 0), color, Enum.Material.Metal, Enum.PartType.Ball)
		else
			main = makePart(model, Vector3.new(1.2, 0.8, 0.9), base * CFrame.new(0, 0.4, 0), color, Enum.Material.SmoothPlastic)
		end
	end
	-- rarity glow disc
	if entry.rarity > 0 then
		makePart(model, Vector3.new(0.12, 2.6, 2.6), base * CFrame.new(0, 0.06, 0) * CFrame.Angles(0, 0, math.rad(90)), color, Enum.Material.Neon, Enum.PartType.Cylinder).Transparency = 0.45
	end
	model.PrimaryPart = main
	return model, main
end

local function updatePrompt(prompt: ProximityPrompt, entry: LootEntry)
	prompt.ObjectText = entryName(entry)
	prompt.ActionText = "Pick up"
end

--------------------------------------------------------------------------------
-- Floor items
--------------------------------------------------------------------------------
function Loot.spawnEntry(entry: LootEntry, position: Vector3): string
	local id = newId("L")
	local model, main = buildItemModel(entry, position)
	model:SetAttribute("LootId", id)
	model:SetAttribute("LootName", entryName(entry))
	model:SetAttribute("Rarity", entry.rarity)
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "Pickup"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 9
	prompt.RequiresLineOfSight = false
	prompt.Exclusivity = Enum.ProximityPromptExclusivity.OnePerButton
	prompt.Style = Enum.ProximityPromptStyle.Default
	updatePrompt(prompt, entry)
	prompt.Parent = main
	model.Parent = World.lootFolder
	worldItems[id] = { model = model, entry = entry }

	prompt.Triggered:Connect(function(player)
		Loot.tryPickup(player, id)
	end)
	return id
end

-- Spawns entries scattered around a point (death drops, bins, care packages).
function Loot.scatter(entries: { LootEntry }, center: Vector3, radius: number)
	for i, entry in entries do
		local a = (i / math.max(1, #entries)) * math.pi * 2 + math.random() * 0.5
		local r = radius * (0.5 + math.random() * 0.5)
		local x = center.X + math.cos(a) * r
		local z = center.Z + math.sin(a) * r
		local ground = World.groundAt(x, z, center.Y + 6)
		local pos = if ground and math.abs(ground.Y - center.Y) < 10 then ground else Vector3.new(x, center.Y, z)
		Loot.spawnEntry(entry, pos + Vector3.new(0, 0.1, 0))
	end
end

-- Drops entries in front of a combatant.
function Loot.dropNear(c: Combatant, entries: { LootEntry })
	local root = c.root
	if not root or #entries == 0 then
		return
	end
	local forward = root.CFrame.LookVector * 3
	local ground = World.groundAt(root.Position.X + forward.X, root.Position.Z + forward.Z, root.Position.Y + 2)
	local center = if ground then ground else root.Position - Vector3.new(0, 2.5, 0)
	Loot.scatter(entries, center, 2.5)
end

function Loot.tryPickup(player: Player, id: string)
	if not takeLimiter:Check(player) then
		return
	end
	local item = worldItems[id]
	if not item then
		return
	end
	local c = Combatants.getByPlayer(player)
	if not c or not Combatants.isStanding(c) then
		return
	end
	local root = c.root
	local main = item.model.PrimaryPart
	if not root or not main or (root.Position - main.Position).Magnitude > Config.PICKUP_DISTANCE then
		return
	end
	local entry = item.entry
	if not S.Inventory.wants(c, entry) then
		S.Match.notify(player, "Inventory full", "warn")
		return
	end
	local taken, displaced = S.Inventory.giveEntry(c, entry)
	if taken <= 0 then
		S.Match.notify(player, "Inventory full", "warn")
		return
	end
	if entry.kind == "item" and taken < entry.count then
		entry.count -= taken
		local prompt = main:FindFirstChildOfClass("ProximityPrompt")
		if prompt then
			updatePrompt(prompt, entry)
		end
		item.model:SetAttribute("LootName", entryName(entry))
	else
		worldItems[id] = nil
		item.model:Destroy()
	end
	if #displaced > 0 then
		Loot.dropNear(c, displaced)
	end
end

function Loot.get(id: string)
	return worldItems[id]
end

--------------------------------------------------------------------------------
-- Match setup
--------------------------------------------------------------------------------
local function openBin(model: Model, player: Player?)
	local prompt = binPrompts[model]
	if not prompt or not prompt.Enabled then
		return
	end
	if player then
		local c = Combatants.getByPlayer(player)
		local body = model.PrimaryPart
		if not c or not Combatants.isStanding(c) or not c.root or not body then
			return
		end
		if (c.root.Position - body.Position).Magnitude > Config.PICKUP_DISTANCE then
			return
		end
	end
	prompt.Enabled = false
	local lid = model:FindFirstChild("Lid")
	if lid and lid:IsA("BasePart") then
		lid.CFrame = lid.CFrame * CFrame.new(0, 0.6, 1.1) * CFrame.Angles(math.rad(-70), 0, 0)
	end
	local body = model.PrimaryPart
	if body then
		local tier = model:GetAttribute("Tier")
		local entries = LootTables.rollBin(if type(tier) == "number" then tier else 1, rand)
		local front = body.CFrame * CFrame.new(0, 0, -2.6)
		Loot.scatter(entries, front.Position - Vector3.new(0, 0.9, 0), 2.2)
	end
end

local function resetBins()
	for _, inst in World.tagged("SupplyBin") do
		if not inst:IsA("Model") then
			continue
		end
		local model = inst :: Model
		local body = model.PrimaryPart
		if not body then
			continue
		end
		-- reset lid
		local lid = model:FindFirstChild("Lid")
		if lid and lid:IsA("BasePart") then
			local original = lid:GetAttribute("ClosedCFrame")
			if typeof(original) == "CFrame" then
				lid.CFrame = original
			else
				lid:SetAttribute("ClosedCFrame", lid.CFrame)
			end
		end
		local prompt = binPrompts[model]
		if not prompt then
			local p = Instance.new("ProximityPrompt")
			p.Name = "Open"
			p.ActionText = "Open"
			p.ObjectText = "Supply Bin"
			p.KeyboardKeyCode = Enum.KeyCode.E
			p.GamepadKeyCode = Enum.KeyCode.ButtonX
			p.HoldDuration = 0.25
			p.MaxActivationDistance = 9
			p.RequiresLineOfSight = false
			p.Parent = body
			p.Triggered:Connect(function(player)
				openBin(model, player)
			end)
			binPrompts[model] = p
			prompt = p
		end
		(prompt :: ProximityPrompt).Enabled = true
	end
end

function Loot.spawnMatchLoot()
	Loot.clearAll()
	resetBins()
	local count = 0
	for _, point in World.lootPoints do
		if math.random() < Config.LOOT_SPAWN_CHANCE then
			local entries = LootTables.rollGround(point.tier, rand)
			if #entries == 1 then
				Loot.spawnEntry(entries[1], point.position - Vector3.new(0, 1.3, 0))
			else
				Loot.scatter(entries, point.position - Vector3.new(0, 1.3, 0), 1.6)
			end
			count += #entries
		end
	end
	print(`[Loot] Spawned {count} floor items`)
end

-- Bots "loot" by opening bins they walk past.
function Loot.openBinNear(position: Vector3, radius: number)
	for model, prompt in binPrompts do
		local body = model.PrimaryPart
		if prompt.Enabled and body and (body.Position - position).Magnitude <= radius then
			openBin(model, nil)
			return
		end
	end
end

function Loot.clearAll()
	for _, item in worldItems do
		item.model:Destroy()
	end
	table.clear(worldItems)
	for _, box in deathBoxes do
		box.model:Destroy()
	end
	table.clear(deathBoxes)
	if World.lootFolder then
		World.lootFolder:ClearAllChildren()
	end
	if World.boxFolder then
		World.boxFolder:ClearAllChildren()
	end
end

--------------------------------------------------------------------------------
-- Death boxes
--------------------------------------------------------------------------------
local function boxSnapshot(box: DeathBox, viewer: Combatant?)
	local entries = {}
	for i, entry in box.entries do
		entries[i] = {
			index = i,
			kind = entry.kind,
			id = entry.id,
			rarity = entry.rarity,
			count = entry.count,
			name = entryName(entry),
		}
	end
	local banners = {}
	for _, owner in box.banners do
		table.insert(banners, owner.name)
	end
	local canRetrieve = false
	if viewer and #box.banners > 0 and viewer.squadId == box.squadId then
		canRetrieve = true
	end
	return {
		id = box.id,
		owner = box.ownerName,
		entries = entries,
		banners = banners,
		canRetrieve = canRetrieve,
	}
end

local function sendBox(player: Player, box: DeathBox)
	local c = Combatants.getByPlayer(player)
	matchEvent:FireClient(player, "BoxOpened", boxSnapshot(box, c))
end

function Loot.createDeathBox(owner: Combatant, position: Vector3, entries: { LootEntry }, banners: { Combatant }): DeathBox?
	if #entries == 0 and #banners == 0 then
		return nil
	end
	local id = newId("B")
	local ground = World.groundAt(position.X, position.Z, position.Y + 4)
	local pos = if ground then ground else position - Vector3.new(0, 2.5, 0)
	local model = Instance.new("Model")
	model.Name = "DeathBox"
	local best = 0
	for _, entry in entries do
		if entry.kind ~= "item" then
			best = math.max(best, entry.rarity)
		end
	end
	local body = makePart(model, Vector3.new(3.2, 2.2, 2.2), CFrame.new(pos + Vector3.new(0, 1.1, 0)) * CFrame.Angles(0, math.random() * 6.28, 0), Color3.fromRGB(46, 48, 54), Enum.Material.DiamondPlate)
	body.CanCollide = true
	makePart(model, Vector3.new(3.25, 0.35, 2.25), body.CFrame * CFrame.new(0, 0.5, 0), Rarity.color(math.max(best, 1)), Enum.Material.Neon)
	model.PrimaryPart = body
	model:SetAttribute("BoxId", id)
	model:SetAttribute("Owner", owner.name)
	model:SetAttribute("SquadId", owner.squadId)
	model:SetAttribute("HasBanner", #banners > 0)

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "Open"
	prompt.ActionText = "Open"
	prompt.ObjectText = `{owner.name}'s Box`
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = body
	model.Parent = World.boxFolder

	local box: DeathBox = {
		id = id,
		model = model,
		ownerName = owner.name,
		squadId = owner.squadId,
		entries = entries,
		banners = banners,
	}
	deathBoxes[id] = box
	prompt.Triggered:Connect(function(player)
		local c = Combatants.getByPlayer(player)
		if not c or not Combatants.isStanding(c) or not c.root then
			return
		end
		if (c.root.Position - body.Position).Magnitude > Config.BOX_DISTANCE then
			return
		end
		sendBox(player, box)
	end)
	return box
end

function Loot.getBox(id: string): DeathBox?
	return deathBoxes[id]
end

local function boxInReach(c: Combatant, box: DeathBox): boolean
	local root = c.root
	local body = box.model.PrimaryPart
	return root ~= nil and body ~= nil and (root.Position - body.Position).Magnitude <= Config.BOX_DISTANCE + 2
end

function Loot.refreshBoxVisual(box: DeathBox)
	box.model:SetAttribute("HasBanner", #box.banners > 0)
	if #box.entries == 0 and #box.banners == 0 then
		deathBoxes[box.id] = nil
		box.model:Destroy()
	end
end

-- Removes banners from a box (Respawn service calls this when one is taken).
function Loot.takeBanners(box: DeathBox): { Combatant }
	local taken = box.banners
	box.banners = {}
	Loot.refreshBoxVisual(box)
	return taken
end

function Loot.boxCanReach(c: Combatant, box: DeathBox): boolean
	return boxInReach(c, box)
end

function Loot.sendBox(player: Player, box: DeathBox)
	sendBox(player, box)
end

--------------------------------------------------------------------------------
-- Care packages (Patch ultimate)
--------------------------------------------------------------------------------
function Loot.dropCarePackage(position: Vector3)
	local model = Instance.new("Model")
	model.Name = "CarePackage"
	local crate = makePart(model, Vector3.new(5, 4, 5), CFrame.new(position + Vector3.new(0, 2, 0)), Color3.fromRGB(70, 74, 82), Enum.Material.DiamondPlate)
	crate.CanCollide = true
	makePart(model, Vector3.new(5.1, 0.6, 5.1), crate.CFrame * CFrame.new(0, 1.4, 0), Color3.fromRGB(70, 220, 120), Enum.Material.Neon)
	model.PrimaryPart = crate
	model.Parent = World.lootFolder
	Loot.scatter(LootTables.rollCarePackage(rand), position, 5)
end

--------------------------------------------------------------------------------
-- Remotes
--------------------------------------------------------------------------------
function Loot.init(services)
	S = services
	matchEvent = Net.event("MatchEvent")

	Net.event("TakeFromBox").OnServerEvent:Connect(function(player, boxId, index)
		if not takeLimiter:Check(player) or not Validate.string(boxId, 16) or not Validate.integer(index, 1, 64) then
			return
		end
		local c = Combatants.getByPlayer(player)
		local box = deathBoxes[boxId]
		if not c or not box or not Combatants.isStanding(c) or not boxInReach(c, box) then
			return
		end
		local entry = box.entries[index]
		if not entry then
			sendBox(player, box)
			return
		end
		if not S.Inventory.wants(c, entry) then
			S.Match.notify(player, "Inventory full", "warn")
			return
		end
		local taken, displaced = S.Inventory.giveEntry(c, entry)
		if taken > 0 then
			if entry.kind == "item" and taken < entry.count then
				entry.count -= taken
			else
				table.remove(box.entries, index)
			end
		end
		-- Swapped-out gear goes into the box, like the genre does it.
		for _, d in displaced do
			table.insert(box.entries, d)
		end
		Loot.refreshBoxVisual(box)
		if deathBoxes[boxId] then
			sendBox(player, box)
		else
			matchEvent:FireClient(player, "BoxClosed", { id = boxId })
		end
	end)
end

return Loot
