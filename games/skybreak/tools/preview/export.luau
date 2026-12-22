--!nocheck
-- Boots the game in the simulator and writes scenes for the preview renderer.
--
--   lune run tools/preview/export.luau <place.rbxl> <out dir> [sourcemap] [defs]
--
-- Writes map.json (the whole world) and lineup.json (every legend's outfit).

local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local Engine = require("../../tests/sim/Engine")
local Proxy = require("../../tests/sim/Proxy")
local Snapshot = require("../../tests/sim/Snapshot")

local place, out, sourcemap, defs = process.args[1], process.args[2], process.args[3], process.args[4]
assert(place and out, "usage: lune run tools/preview/export.luau <place.rbxl> <out dir> [sourcemap] [defs]")
if not fs.isDir(out) then
	fs.writeDir(out)
end

math.randomseed(1)
Engine.boot({ place = place, sourcemap = sourcemap, apiDefinitions = defs, config = { studio = true } })
for _ = 1, 20 do
	Engine.step(1 / 20)
end
local map = Snapshot.write(out .. "/map.json", Engine)
print(`map.json: {#map.parts} parts, {#map.terrain} terrain fills`)

-- everybody in a row, standing on nothing
local services = Engine.game:GetService("ServerScriptService").Server.Services
local function service(name)
	return Engine.require(Engine.SERVER, Proxy.wrap(services[name]))
end
local Rig, Outfit = service("Rig"), service("Outfit")
local row = roblox.Instance.new("Folder")
local x = 0
for i, legend in { "volt", "hex", "patch", "bastion", "kestrel", "training" } do
	local model = Rig.build({ name = legend, look = { legend = legend, seed = i * 7, squadColor = Outfit.squadColor(i) } })
	model:PivotTo(roblox.CFrame.new(x, 0, 0) * roblox.CFrame.Angles(0, math.rad(180), 0))
	model.Parent = Proxy.wrap(row)
	x += 5
end
local lineup = Snapshot.write(out .. "/lineup.json", Engine, { only = row })
print(`lineup.json: {#lineup.parts} parts`)
process.exit(0)
