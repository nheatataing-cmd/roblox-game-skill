--!strict
-- Makes sure the arena and lobby exist (builds them if the place has no baked
-- map) and indexes the interactive pieces other services need.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local Config = require(Shared.Config)
local MapBuilder = require(Shared.Map.MapBuilder)
local Landscape = require(script.Parent.Landscape)

local World = {}

export type LootPoint = { position: Vector3, tier: number }

World.lootPoints = {} :: { LootPoint }
World.map = nil :: Folder?
World.lobby = nil :: Folder?
-- Runtime-only stuff (loot items, death boxes, deployables, effects).
World.dynamic = nil :: Folder?
World.lootFolder = nil :: Folder?
World.boxFolder = nil :: Folder?
World.deployables = nil :: Folder?
World.botsFolder = nil :: Folder?
World.projectiles = nil :: Folder?

local function ensureFolder(parent: Instance, name: string): Folder
	local existing = parent:FindFirstChild(name)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

function World.init()
	local map = workspace:FindFirstChild("Map")
	if not map then
		local started = os.clock()
		local built, stats = MapBuilder.buildMap(workspace)
		map = built
		print(string.format("[World] Built map at runtime in %.2fs (%d parts)", os.clock() - started, stats.parts))
	end
	local lobby = workspace:FindFirstChild("Lobby")
	if not lobby then
		lobby = MapBuilder.buildLobby(workspace)
	end
	World.map = map :: Folder
	World.lobby = lobby :: Folder

	-- natural ground: stand-in parts become real terrain
	local started = os.clock()
	local fills = Landscape.apply(map :: Instance)
	if fills > 0 then
		print(string.format("[World] Terrain: %d fills in %.2fs", fills, os.clock() - started))
	end

	local dynamic = ensureFolder(workspace, "Dynamic")
	World.dynamic = dynamic
	World.lootFolder = ensureFolder(dynamic, "Loot")
	World.boxFolder = ensureFolder(dynamic, "DeathBoxes")
	World.deployables = ensureFolder(dynamic, "Deployables")
	World.botsFolder = ensureFolder(dynamic, "Bots")
	World.projectiles = ensureFolder(dynamic, "Projectiles")
	-- Client-only effects go in workspace.Effects (created by clients).

	-- Loot points are attachments under Map.LootPoints
	table.clear(World.lootPoints)
	local holder = (map :: Instance):FindFirstChild("LootPoints")
	if holder then
		for _, att in holder:GetChildren() do
			if att:IsA("Attachment") then
				local tier = att:GetAttribute("Tier")
				table.insert(World.lootPoints, {
					position = att.WorldPosition,
					tier = if type(tier) == "number" then tier else 1,
				})
			end
		end
	end
	print(`[World] {#World.lootPoints} loot points, {#World.tagged("SupplyBin")} supply bins`)
end

function World.tagged(tag: string): { Instance }
	local list = {}
	for _, inst in CollectionService:GetTagged(tag) do
		if inst:IsDescendantOf(workspace) then
			table.insert(list, inst)
		end
	end
	return list
end

function World.lobbySpawnCFrame(): CFrame
	local lobby = World.lobby
	local spawn = lobby and lobby:FindFirstChild("LobbySpawn")
	if spawn and spawn:IsA("BasePart") then
		return spawn.CFrame + Vector3.new(0, 4, 0)
	end
	return CFrame.new(Config.LOBBY_ORIGIN + Vector3.new(0, 5, 50))
end

function World.hangarCFrame(index: number): CFrame
	local base = Config.LOBBY_ORIGIN + Vector3.new(0, -140 + 3, 0)
	local row = math.floor((index - 1) / 8)
	local col = (index - 1) % 8
	return CFrame.new(base + Vector3.new(-35 + col * 10, 0, -35 + row * 10))
end

-- Raycast straight down onto world geometry (ignores characters and loot).
function World.groundAt(x: number, z: number, fromY: number?): Vector3?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude: { Instance } = {}
	if World.dynamic then
		table.insert(exclude, World.dynamic)
	end
	local map = World.map
	local barriers = map and map:FindFirstChild("Barriers")
	if barriers then
		table.insert(exclude, barriers)
	end
	-- players' bodies live straight in the workspace, not under World.dynamic:
	-- without this a dead player's box lands on their own head
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(exclude, player.Character)
		end
	end
	params.FilterDescendantsInstances = exclude
	local origin = Vector3.new(x, fromY or 600, z)
	local result = workspace:Raycast(origin, Vector3.new(0, -((fromY or 600) + 50), 0), params)
	if result then
		return result.Position
	end
	return nil
end

-- Params for line-of-sight checks: only static world geometry blocks.
function World.losParams(extraExclude: { Instance }?): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude: { Instance } = {}
	if World.lootFolder then
		table.insert(exclude, World.lootFolder)
	end
	if World.boxFolder then
		table.insert(exclude, World.boxFolder)
	end
	if World.botsFolder then
		table.insert(exclude, World.botsFolder)
	end
	if World.projectiles then
		table.insert(exclude, World.projectiles)
	end
	local effects = workspace:FindFirstChild("Effects")
	if effects then
		table.insert(exclude, effects)
	end
	local map = World.map
	local barriers = map and map:FindFirstChild("Barriers")
	if barriers then
		table.insert(exclude, barriers)
	end
	local lobby = World.lobby
	local lobbyBarriers = lobby and lobby:FindFirstChild("Barrier")
	if lobbyBarriers then
		table.insert(exclude, lobbyBarriers)
	end
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(exclude, player.Character)
		end
	end
	if extraExclude then
		for _, inst in extraExclude do
			table.insert(exclude, inst)
		end
	end
	params.FilterDescendantsInstances = exclude
	return params
end

-- True if nothing solid sits between a and b.
function World.hasLineOfSight(a: Vector3, b: Vector3, extraExclude: { Instance }?): boolean
	local dir = b - a
	if dir.Magnitude < 0.5 then
		return true
	end
	local result = workspace:Raycast(a, dir, World.losParams(extraExclude))
	return result == nil
end

return World
