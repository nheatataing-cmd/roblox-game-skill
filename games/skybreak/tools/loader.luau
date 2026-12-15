--!nocheck
-- Lune helper: loads the game's ModuleScripts straight from src/ with a fake
-- `script` hierarchy, so `require(script.Parent.X)` works outside Roblox.
-- Used by the test runner and the map baker.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local Loader = {}

-- Globals the game modules expect, backed by Lune's Roblox datatypes.
local function baseEnv()
	return {
		Vector3 = roblox.Vector3,
		Vector2 = roblox.Vector2,
		CFrame = roblox.CFrame,
		Color3 = roblox.Color3,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Enum = roblox.Enum,
		Instance = roblox.Instance,
		BrickColor = roblox.BrickColor,
		Font = roblox.Font,
		NumberRange = roblox.NumberRange,
		NumberSequence = roblox.NumberSequence,
		ColorSequence = roblox.ColorSequence,
		typeof = roblox.typeof or typeof,
	}
end

-- A node mirrors one file or folder. Indexing a node returns its child node.
local nodeMeta = {}
nodeMeta.__index = function(self, key)
	local children = rawget(self, "__children")
	if key == "Parent" then
		return rawget(self, "__parent")
	end
	if key == "Name" then
		return rawget(self, "__name")
	end
	local child = children[key]
	if child == nil then
		error(`{rawget(self, "__path")} has no child "{key}"`, 2)
	end
	return child
end

local function makeNode(name, path, parent, isFile)
	return setmetatable({
		__name = name,
		__path = path,
		__parent = parent,
		__children = {},
		__isFile = isFile,
	}, nodeMeta)
end

local function stripExt(name)
	return name:gsub("%.server%.luau$", ""):gsub("%.client%.luau$", ""):gsub("%.luau$", ""):gsub("%.lua$", "")
end

local function scan(dirPath, node)
	for _, entry in fs.readDir(dirPath) do
		local full = dirPath .. "/" .. entry
		if fs.isDir(full) then
			local child = makeNode(entry, full, node, false)
			rawget(node, "__children")[entry] = child
			scan(full, child)
		elseif entry:match("%.luau$") then
			local name = stripExt(entry)
			local child = makeNode(name, full, node, true)
			rawget(node, "__children")[name] = child
		end
	end
end

-- Mounts a directory as a virtual instance tree. `extraGlobals` are merged
-- into every module environment.
function Loader.mount(rootPath, rootName, extraGlobals)
	local root = makeNode(rootName, rootPath, nil, false)
	scan(rootPath, root)
	local cache = {}

	local function requireNode(node)
		if type(node) ~= "table" or getmetatable(node) ~= nodeMeta then
			error("require() expects a module from the mounted tree")
		end
		if cache[node] ~= nil then
			return cache[node]
		end
		local path = rawget(node, "__path")
		assert(rawget(node, "__isFile"), `{path} is a folder, not a module`)
		local env = baseEnv()
		for k, v in extraGlobals or {} do
			env[k] = v
		end
		env.script = node
		env.require = requireNode
		local fn = luau.load(fs.readFile(path), { debugName = path, environment = env })
		local result = fn()
		cache[node] = result
		return result
	end

	return root, requireNode
end

return Loader
