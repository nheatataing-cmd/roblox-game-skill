--!strict
-- Every generated shape by name. "boulder3" is variant 3 of the "boulder"
-- generator, "umbrella2.leaf" the leaves that belong to "umbrella2.wood".
-- The same name gives the same geometry everywhere, so the map builder can
-- size and place a shape that the client only builds later.

local Mesh = require(script.Parent.Mesh)
local Nature = require(script.Parent.Nature)

export type Geometry = Mesh.Geometry

local Library = {}

local GENERATORS: { [string]: Nature.Generator } = {}
for _, set in { Nature } do
	for name, generator in set do
		assert(not GENERATORS[name], `two shapes are called {name}`)
		GENERATORS[name] = generator
	end
end

-- Shapes made of thin leaves, seen from both sides.
local LEAVES = { leaf = true, sage = true, tuft = true, vines = true }

local cache: { [string]: Geometry } = {}

-- "umbrella2.leaf" -> "umbrella.leaf", 2
local function parse(name: string): (string, number)
	local base, digits, part = string.match(name, "^(%a+)(%d*)(.*)$")
	assert(base and digits and part, `bad shape name {name}`)
	return base .. part, tonumber(digits) or 1
end

local function stream(seed: number): () -> number
	local state = seed % 2147483646 + 1
	return function(): number
		state = (state * 16807) % 2147483647
		return (state - 1) / 2147483646
	end
end

function Library.exists(name: string): boolean
	local base = parse(name)
	return GENERATORS[base] ~= nil
end

function Library.get(name: string): Geometry
	local found = cache[name]
	if found then
		return found
	end
	local base, variant = parse(name)
	local generator = GENERATORS[base]
	assert(generator, `no shape called {name}`)
	-- the parts of one tree share a seed
	local seed = variant * 7919
	for c in string.gmatch(string.match(base, "^%a+") :: string, ".") do
		seed = (seed * 31 + string.byte(c)) % 2147483000
	end
	local rand = stream(seed)
	for _ = 1, 3 do
		rand()
	end
	local geometry = generator(rand)
	cache[name] = geometry
	return geometry
end

function Library.isLeafy(name: string): boolean
	local base = parse(name)
	return LEAVES[base] == true or LEAVES[string.match(base, "%a+$") :: string] == true
end

-- Generator names without variant numbers, sorted.
function Library.names(): { string }
	local list = {}
	for name in GENERATORS do
		table.insert(list, name)
	end
	table.sort(list)
	return list
end

-- Drops cached geometry once nobody needs it any more.
function Library.forget(name: string)
	cache[name] = nil
end

return Library
