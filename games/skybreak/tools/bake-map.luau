--!nocheck
-- Lune script: bakes the map and lobby into a place file built by Rojo, so the
-- world is visible and editable in Studio edit mode.
--
--   lune run tools/bake-map.luau build/Skybreak.rbxl
--
-- The server still builds the map at runtime if workspace.Map is missing,
-- so live-syncing with `rojo serve` into an empty place also works.

local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local Loader = require("./loader")

local placePath = process.args[1]
assert(placePath, "usage: lune run tools/bake-map.luau <place.rbxl>")

local projectRoot = process.cwd
local shared, requireModule = Loader.mount(projectRoot .. "/src/shared", "Shared")
local MapBuilder = requireModule(shared.Map.MapBuilder)

local game = roblox.deserializePlace(fs.readFile(placePath))
local workspace = game:GetService("Workspace")

for _, name in { "Map", "Lobby" } do
	local old = workspace:FindFirstChild(name)
	if old then
		old:Destroy()
	end
end

local _, stats = MapBuilder.buildMap(workspace)
MapBuilder.buildLobby(workspace)

fs.writeFile(placePath, roblox.serializePlace(game))
print(`Baked map into {placePath}: {stats.parts} parts, {stats.loot} loot points, {stats.bins} supply bins`)
