--!nocheck
-- Writes a contact sheet of generated shapes for the preview renderer.
--
--   lune run tools/preview/shapes.luau <out.json> <spacing> <name[:color[:material]]> ...
--
-- Names can carry several meshes that share a frame: "umbrella1.wood+umbrella1.leaf".

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Loader = require("../loader")
local Geometry = require("./geometry")

local shared, requireNode = Loader.mount("src/shared", "Shared")
local Library = requireNode(shared.Shapes.Library)

local out, spacing = process.args[1], tonumber(process.args[2])
local DEFAULTS = {
	wood = { { 112, 92, 74 }, "Wood" },
	leaf = { { 112, 128, 66 }, "LeafyGrass" },
	sage = { { 122, 128, 92 }, "LeafyGrass" },
	tuft = { { 186, 162, 98 }, "LeafyGrass" },
	vines = { { 92, 112, 58 }, "LeafyGrass" },
	saguaro = { { 92, 112, 74 }, "Fabric" },
	deadwood = { { 158, 146, 130 }, "Wood" },
	boulder = { { 186, 130, 90 }, "Sandstone" },
	slab = { { 190, 138, 98 }, "Sandstone" },
	cliff = { { 182, 124, 86 }, "Sandstone" },
	hoodoo = { { 190, 134, 92 }, "Sandstone" },
	crag = { { 128, 118, 108 }, "Rock" },
	stone = { { 128, 118, 108 }, "Rock" },
	butte = { { 182, 124, 86 }, "Sandstone" },
	talus = { { 178, 126, 88 }, "Sandstone" },
}
local scene = {
	parts = {}, terrain = {}, palette = {}, materials = {}, meshes = {},
	lighting = { clock = 15.6, latitude = 34, brightness = 3, fog = { 200, 180, 160 }, density = 0.3 },
}
local index = {}
local function material(name)
	if not index[name] then
		table.insert(scene.materials, name)
		index[name] = #scene.materials - 1
	end
	return index[name]
end
local x = 0
for i = 3, #process.args do
	local names, color, mat = string.match(process.args[i], "^([^:]+):?([^:]*):?(.*)$")
	for name in string.gmatch(names, "[^+]+") do
		local g = Library.get(name)
		scene.meshes[name] = Geometry.pack(g, Library.isLeafy(name))
		local default = DEFAULTS[string.match(name, "%.(%a+)$") or string.match(name, "^%a+")] or { { 150, 150, 150 }, "SmoothPlastic" }
		local rgb = default[1]
		if color ~= "" then
			rgb = {}
			for v in string.gmatch(color, "%d+") do
				table.insert(rgb, tonumber(v))
			end
		end
		table.insert(scene.parts, {
			"mesh:" .. name,
			{ g.size.X, g.size.Y, g.size.Z },
			{ x + g.center.X, g.center.Y, g.center.Z, 1, 0, 0, 0, 1, 0, 0, 0, 1 },
			rgb,
			material(if mat ~= "" then mat else default[2]),
			0, 0, name,
		})
	end
	x += spacing
end
fs.writeFile(out, serde.encode("json", scene))
print(`{out}: {#scene.parts} meshes, {x} studs long`)
