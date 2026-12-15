--!nocheck
-- Instance proxies for the headless simulator.
--
-- Lune's Roblox library stores instance data but is not an engine: setting
-- Part.Position does not move the part, events don't exist, Destroy() makes the
-- instance unreadable. Game code never touches Lune instances directly. It gets
-- a userdata proxy per instance, and every read, write and method call goes
-- through here, so the simulator can add engine behaviour on top.

local roblox = require("@lune/roblox")
local fs = require("@lune/fs")
local Sched = require("./Sched")

local RInstance = roblox.Instance
local Vector3, Vector2, CFrame, Color3 = roblox.Vector3, roblox.Vector2, roblox.CFrame, roblox.Color3
local UDim, UDim2, Enum = roblox.UDim, roblox.UDim2, roblox.Enum
local nativeTypeof = typeof
local db = roblox.getReflectionDatabase()
local Signal = Sched.Signal

local Proxy = {}

local realOf = {} -- proxy -> Lune instance
local proxyOf = {} -- Lune instance -> proxy
local destroyed = {} -- Lune instance -> true
local signals = {} -- Lune instance -> { [event] = Signal }
local changeWatch = {} -- Lune instance -> { [property] = Signal }
local attrWatch = {} -- Lune instance -> { [attribute] = Signal }
local createdIn = {} -- Lune instance -> context that created it
local classOf = {} -- Lune instance -> ClassName (cached)

Proxy.destroyed = destroyed
Proxy.createdIn = createdIn

-- shared metamethods; every proxy gets its own metatable pointing at these
local meta = {}

--------------------------------------------------------------------------------
-- Wrapping
--------------------------------------------------------------------------------
function Proxy.wrap(real)
	if real == nil then
		return nil
	end
	local p = proxyOf[real]
	if p then
		return p
	end
	p = newproxy(true)
	local m = getmetatable(p)
	m.__index = meta.__index
	m.__newindex = meta.__newindex
	m.__tostring = meta.__tostring
	m.__metatable = "The metatable is locked"
	proxyOf[real] = p
	realOf[p] = real
	return p
end
local wrap = Proxy.wrap

function Proxy.unwrap(v)
	if v == nil then
		return nil
	end
	return realOf[v] or v
end
local unwrap = Proxy.unwrap

function Proxy.real(p)
	return realOf[p]
end

function Proxy.isProxy(v)
	return v ~= nil and realOf[v] ~= nil
end

function Proxy.className(real)
	local c = classOf[real]
	if not c then
		c = real.ClassName
		classOf[real] = c
	end
	return c
end
local className = Proxy.className

-- IsA from the cached class chain (no native call)
local isACache = {}
function Proxy.isA(real, cls)
	local name = className(real)
	local byClass = isACache[name]
	if not byClass then
		byClass = {}
		isACache[name] = byClass
	end
	local v = byClass[cls]
	if v == nil then
		v = table.find(Proxy.chain(name), cls) ~= nil
		byClass[cls] = v
	end
	return v
end

-- typeof that reports proxies as "Instance"
function Proxy.typeof(v)
	if v ~= nil and realOf[v] then
		return "Instance"
	end
	return nativeTypeof(v)
end

--------------------------------------------------------------------------------
-- Class hierarchy and reflection
--------------------------------------------------------------------------------
local chainCache = {}
function Proxy.chain(cls)
	local c = chainCache[cls]
	if c then
		return c
	end
	c = {}
	local name = cls
	while name do
		table.insert(c, name)
		local info = db:GetClass(name)
		name = info and info.Superclass or nil
	end
	chainCache[cls] = c
	return c
end

local propInfoCache = {}
function Proxy.propInfo(cls, key)
	local byClass = propInfoCache[cls]
	if not byClass then
		byClass = {}
		propInfoCache[cls] = byClass
	end
	local v = byClass[key]
	if v == nil then
		v = false
		for _, name in Proxy.chain(cls) do
			local info = db:GetClass(name)
			local prop = info and info.Properties[key]
			if prop then
				v = prop
				break
			end
		end
		byClass[key] = v
	end
	return v or nil
end

local function defaultForDatatype(dt)
	if dt == "Float32" or dt == "Float64" or dt == "Int32" or dt == "Int64" then
		return 0
	elseif dt == "Bool" then
		return false
	elseif dt == "String" or dt == "Content" or dt == "BinaryString" or dt == "ContentId" then
		return ""
	elseif dt == "Vector3" then
		return Vector3.zero
	elseif dt == "Vector2" then
		return Vector2.zero
	elseif dt == "CFrame" then
		return CFrame.identity
	elseif dt == "Color3" then
		return Color3.new()
	elseif dt == "UDim2" then
		return UDim2.new()
	elseif dt == "UDim" then
		return UDim.new()
	elseif type(dt) == "string" and dt:sub(1, 5) == "Enum." then
		local enum = Enum[dt:sub(6)]
		return enum and enum:GetEnumItems()[1] or nil
	end
	return nil
end

--------------------------------------------------------------------------------
-- Real Roblox API (optional): tells "the game used an API that doesn't exist"
-- apart from "the simulator doesn't emulate this yet".
--------------------------------------------------------------------------------
local api = nil -- class -> { super = string?, members = set }

function Proxy.loadApi(path)
	local ok, text = pcall(fs.readFile, path)
	if not ok then
		return false
	end
	api = {}
	local current = nil
	for line in text:gmatch("[^\n]+") do
		local cls, super = line:match("^declare class (%w+) extends (%w+)")
		if not cls then
			cls = line:match("^declare class (%w+)")
		end
		if cls then
			current = { super = super, members = {} }
			api[cls] = current
		elseif line:match("^end") then
			current = nil
		elseif current then
			local fn = line:match("^%s+function (%w+)%(")
			local prop = line:match("^%s+([%w_]+):")
			local name = fn or prop
			if name then
				current.members[name] = true
			end
		end
	end
	return true
end

function Proxy.apiHas(cls, key)
	if not api then
		return nil
	end
	local name = cls
	while name do
		local c = api[name]
		if not c then
			return false
		end
		if c.members[key] then
			return true
		end
		name = c.super
	end
	return false
end

--------------------------------------------------------------------------------
-- Special members registered by the engine
--------------------------------------------------------------------------------
local specials = {} -- class -> key -> handler
local handlerCache = {} -- class -> key -> handler | false

-- handler: { get = fn(p, real) } | { set = fn(p, real, v) } | { method = fn(self, ...) } | { event = true }
function Proxy.define(cls, key, handler)
	specials[cls] = specials[cls] or {}
	local existing = specials[cls][key]
	if existing then
		for k, v in handler do
			existing[k] = v
		end
	else
		specials[cls][key] = handler
	end
	table.clear(handlerCache)
end

function Proxy.events(cls, names)
	for _, name in names do
		Proxy.define(cls, name, { event = true })
	end
end

function Proxy.methods(cls, map)
	for name, fn in map do
		Proxy.define(cls, name, { method = fn })
	end
end

local function handlerFor(cls, key)
	local byClass = handlerCache[cls]
	if not byClass then
		byClass = {}
		handlerCache[cls] = byClass
	end
	local h = byClass[key]
	if h == nil then
		h = false
		for _, name in Proxy.chain(cls) do
			local s = specials[name]
			if s and s[key] then
				h = s[key]
				break
			end
		end
		byClass[key] = h
	end
	return h
end

--------------------------------------------------------------------------------
-- Signals attached to instances
--------------------------------------------------------------------------------
function Proxy.signal(real, name)
	local byName = signals[real]
	if not byName then
		byName = {}
		signals[real] = byName
	end
	local s = byName[name]
	if not s then
		s = Signal.new(className(real) .. "." .. name)
		byName[name] = s
	end
	return s
end

function Proxy.peekSignal(real, name)
	local byName = signals[real]
	return byName and byName[name]
end

function Proxy.fire(real, name, ...)
	local s = Proxy.peekSignal(real, name)
	if s then
		s:Fire(...)
	end
end

--------------------------------------------------------------------------------
-- Native access with Roblox-like coercion
--------------------------------------------------------------------------------
local function nativeGet(real, key)
	return real[key]
end

local function nativeSet(real, key, value)
	real[key] = value
end

local function memberError(real, key)
	local cls = className(real)
	local full = real:GetFullName()
	local has = Proxy.apiHas(cls, key)
	if has then
		return `[sim gap] {cls}.{key} exists in Roblox but the simulator doesn't emulate it ({full})`
	end
	return `{key} is not a valid member of {cls} "{full}"`
end

local function coerce(real, key, value)
	local info = Proxy.propInfo(className(real), key)
	if not info then
		return nil
	end
	local dt = tostring(info.Datatype)
	if (dt == "String" or dt == "Content" or dt == "ContentId") and type(value) == "number" then
		return tostring(value)
	end
	if dt:sub(1, 5) == "Enum." then
		local enum = Enum[dt:sub(6)]
		if enum and type(value) == "string" then
			local ok, item = pcall(function()
				return enum:FromName(value)
			end)
			if ok then
				return item
			end
		elseif enum and type(value) == "number" then
			for _, item in enum:GetEnumItems() do
				if item.Value == value then
					return item
				end
			end
		end
	end
	return nil
end

function Proxy.get(real, key)
	local ok, v = pcall(nativeGet, real, key)
	if ok then
		return v, true
	end
	local msg = tostring(v)
	if msg:find("missing default value", 1, true) or msg:find("malformed property info", 1, true) then
		local info = Proxy.propInfo(className(real), key)
		return defaultForDatatype(info and tostring(info.Datatype)), true
	end
	return nil, false
end

function Proxy.set(real, key, value)
	if destroyed[real] and key == "Parent" then
		error(`The Parent property of {real.Name} is locked, current parent: NULL, new parent {value and value.Name or "NULL"}`, 3)
	end
	local ok, err = pcall(nativeSet, real, key, value)
	if ok then
		return
	end
	local fixed = coerce(real, key, value)
	if fixed ~= nil then
		nativeSet(real, key, fixed)
		return
	end
	local msg = tostring(err)
	if msg:find("is not a valid member", 1, true) then
		error(memberError(real, key), 3)
	end
	error(`Unable to assign property {key} of {className(real)} "{real:GetFullName()}": {msg:match("^[^\n]*")}`, 3)
end

--------------------------------------------------------------------------------
-- Hierarchy
--------------------------------------------------------------------------------
Proxy.onParentChanged = nil -- fn(real, oldParent, newParent), set by the engine

local function fireChanged(real, key)
	local w = changeWatch[real]
	if w and w[key] then
		w[key]:Fire()
	end
	local s = Proxy.peekSignal(real, "Changed")
	if s then
		s:Fire(key)
	end
end
Proxy.fireChanged = fireChanged

local descendantListeners = 0

function Proxy.setParent(real, newParent)
	if destroyed[real] then
		error(`The Parent property of {real.Name} is locked, current parent: NULL, new parent {newParent and newParent.Name or "NULL"}`, 3)
	end
	local old = real.Parent
	if old == newParent then
		return
	end
	if newParent then
		if newParent == real or newParent:IsDescendantOf(real) then
			error(`Attempt to set parent of {real:GetFullName()} to {newParent:GetFullName()} would result in circular reference`, 3)
		end
	end
	real.Parent = newParent
	local p = wrap(real)
	if old then
		Proxy.fire(old, "ChildRemoved", p)
	end
	if newParent then
		Proxy.fire(newParent, "ChildAdded", p)
	end
	if descendantListeners > 0 then
		local a = old
		while a do
			Proxy.fire(a, "DescendantRemoving", p)
			a = a.Parent
		end
		a = newParent
		while a do
			Proxy.fire(a, "DescendantAdded", p)
			a = a.Parent
		end
	end
	Proxy.fire(real, "AncestryChanged", p, wrap(newParent))
	fireChanged(real, "Parent")
	if Proxy.onParentChanged then
		Proxy.onParentChanged(real, old, newParent)
	end
end

function Proxy.destroy(real)
	if destroyed[real] then
		return
	end
	Proxy.fire(real, "Destroying")
	for _, child in real:GetChildren() do
		Proxy.destroy(child)
	end
	if real.Parent ~= nil then
		Proxy.setParent(real, nil)
	end
	destroyed[real] = true
	local byName = signals[real]
	if byName then
		for _, s in byName do
			s:DisconnectAll()
		end
	end
	signals[real] = nil
	changeWatch[real] = nil
	attrWatch[real] = nil
end

--------------------------------------------------------------------------------
-- The proxy metatable
--------------------------------------------------------------------------------
local methodWrappers = {}

local function wrapResult(v)
	local t = nativeTypeof(v)
	if t == "Instance" then
		return wrap(v)
	elseif t == "table" then
		for i, x in v do
			if nativeTypeof(x) == "Instance" then
				v[i] = wrap(x)
			end
		end
	end
	return v
end

local function nativeMethod(key)
	local w = methodWrappers[key]
	if w then
		return w
	end
	w = function(self, ...)
		local real = realOf[self]
		if not real then
			error(`Expected ':' not '.' calling member function {key}`, 2)
		end
		local args = table.pack(...)
		for i = 1, args.n do
			local r = realOf[args[i]]
			if r then
				args[i] = r
			end
		end
		local results = table.pack(real[key](real, table.unpack(args, 1, args.n)))
		for i = 1, results.n do
			results[i] = wrapResult(results[i])
		end
		return table.unpack(results, 1, results.n)
	end
	methodWrappers[key] = w
	return w
end

meta.__index = function(p, key)
	local real = realOf[p]
	local cls = className(real)
	local h = handlerFor(cls, key)
	if h then
		if h.get then
			return h.get(p, real)
		elseif h.method then
			return h.method
		elseif h.event then
			if h.check then
				h.check(real)
			end
			return Proxy.signal(real, key)
		end
	end
	local v, ok = Proxy.get(real, key)
	if not ok then
		error(memberError(real, key), 2)
	end
	local t = nativeTypeof(v)
	if t == "function" then
		return nativeMethod(key)
	elseif t == "Instance" then
		return wrap(v)
	end
	return v
end

meta.__newindex = function(p, key, value)
	local real = realOf[p]
	local cls = className(real)
	local h = handlerFor(cls, key)
	if h and h.set then
		h.set(p, real, value)
		fireChanged(real, key)
		return
	end
	if h and (h.method or h.event) then
		error(`{key} is not a valid property of {cls} and cannot be assigned`, 2)
	end
	if key == "Parent" then
		Proxy.setParent(real, unwrap(value))
		return
	end
	if key == "ClassName" then
		error("Unable to assign property ClassName. Property is read only", 2)
	end
	Proxy.set(real, key, unwrap(value))
	if Proxy.onSet then
		Proxy.onSet(real, key)
	end
	fireChanged(real, key)
end

meta.__tostring = function(p)
	local real = realOf[p]
	return real and real.Name or "<proxy>"
end


--------------------------------------------------------------------------------
-- Generic Instance members every class gets
--------------------------------------------------------------------------------
local creators = {} -- class -> list of fn(real)

function Proxy.onCreate(cls, fn)
	creators[cls] = creators[cls] or {}
	table.insert(creators[cls], fn)
end

function Proxy.initialize(real)
	for i = #Proxy.chain(className(real)), 1, -1 do
		local name = Proxy.chain(className(real))[i]
		local list = creators[name]
		if list then
			for _, fn in list do
				fn(real)
			end
		end
	end
end

function Proxy.new(cls, parent)
	if type(cls) ~= "string" then
		error(`Unable to create an Instance of type "{tostring(cls)}"`, 2)
	end
	local ok, real = pcall(RInstance.new, cls)
	if not ok then
		error(`Unable to create an Instance of type "{cls}"`, 2)
	end
	createdIn[real] = Sched.context
	Proxy.initialize(real)
	if parent ~= nil then
		Proxy.setParent(real, unwrap(parent))
	end
	return wrap(real)
end

Proxy.InstanceLib = table.freeze({
	new = Proxy.new,
	fromExisting = function(existing)
		local real = unwrap(existing)
		local clone = RInstance.new(className(real))
		createdIn[clone] = Sched.context
		Proxy.initialize(clone)
		return wrap(clone)
	end,
})

Proxy.events("Instance", { "ChildAdded", "ChildRemoved", "AncestryChanged", "Destroying", "AttributeChanged", "Changed" })
Proxy.define("Instance", "DescendantAdded", {
	event = true,
	check = function()
		descendantListeners += 1
	end,
})
Proxy.define("Instance", "DescendantRemoving", {
	event = true,
	check = function()
		descendantListeners += 1
	end,
})

local function waitForChild(self, name, timeout)
	local real = realOf[self]
	if type(name) ~= "string" then
		error("Argument 1 missing or nil", 2)
	end
	local child = real:FindFirstChild(name)
	if child then
		return wrap(child)
	end
	local start = Sched.now
	local warned = false
	while true do
		Sched.task.wait()
		if destroyed[real] then
			return nil
		end
		child = real:FindFirstChild(name)
		if child then
			return wrap(child)
		end
		if timeout and Sched.now - start >= timeout then
			return nil
		end
		if not timeout and not warned and Sched.now - start >= 5 then
			warned = true
			if Proxy.onInfiniteYield then
				Proxy.onInfiniteYield(`Infinite yield possible on '{real:GetFullName()}:WaitForChild("{name}")'`, debug.traceback())
			end
		end
	end
end

local function selfOf(self, name)
	local real = realOf[self]
	if not real then
		error(`Expected ':' not '.' calling member function {name}`, 3)
	end
	return real
end

Proxy.methods("Instance", {
	GetAttribute = function(self, name)
		return selfOf(self, "GetAttribute"):GetAttribute(name)
	end,
	IsA = function(self, cls)
		return Proxy.isA(selfOf(self, "IsA"), cls)
	end,
	FindFirstChild = function(self, name, recursive)
		return wrap(selfOf(self, "FindFirstChild"):FindFirstChild(name, recursive))
	end,
	FindFirstChildOfClass = function(self, cls)
		return wrap(selfOf(self, "FindFirstChildOfClass"):FindFirstChildOfClass(cls))
	end,
	FindFirstChildWhichIsA = function(self, cls, recursive)
		return wrap(selfOf(self, "FindFirstChildWhichIsA"):FindFirstChildWhichIsA(cls, recursive))
	end,
	FindFirstAncestor = function(self, name)
		return wrap(selfOf(self, "FindFirstAncestor"):FindFirstAncestor(name))
	end,
	FindFirstAncestorOfClass = function(self, cls)
		return wrap(selfOf(self, "FindFirstAncestorOfClass"):FindFirstAncestorOfClass(cls))
	end,
	FindFirstAncestorWhichIsA = function(self, cls)
		return wrap(selfOf(self, "FindFirstAncestorWhichIsA"):FindFirstAncestorWhichIsA(cls))
	end,
	GetChildren = function(self)
		local list = selfOf(self, "GetChildren"):GetChildren()
		for i, c in list do
			list[i] = wrap(c)
		end
		return list
	end,
	GetDescendants = function(self)
		local list = selfOf(self, "GetDescendants"):GetDescendants()
		for i, c in list do
			list[i] = wrap(c)
		end
		return list
	end,
	IsDescendantOf = function(self, other)
		local o = realOf[other]
		if o == nil then
			if other == nil then
				error("Argument 1 missing or nil", 2)
			end
			return false
		end
		return selfOf(self, "IsDescendantOf"):IsDescendantOf(o)
	end,
	IsAncestorOf = function(self, other)
		local o = realOf[other]
		return o ~= nil and selfOf(self, "IsAncestorOf"):IsAncestorOf(o)
	end,
	AddTag = function(self, tag)
		local real = selfOf(self, "AddTag")
		real:AddTag(tag)
		if Proxy.onTagChanged then
			Proxy.onTagChanged(real, tag, true)
		end
	end,
	RemoveTag = function(self, tag)
		local real = selfOf(self, "RemoveTag")
		real:RemoveTag(tag)
		if Proxy.onTagChanged then
			Proxy.onTagChanged(real, tag, false)
		end
	end,
	HasTag = function(self, tag)
		return selfOf(self, "HasTag"):HasTag(tag)
	end,
	WaitForChild = waitForChild,
	Destroy = function(self)
		local real = realOf[self]
		if not real then
			error("Expected ':' not '.' calling member function Destroy", 2)
		end
		Proxy.destroy(real)
	end,
	Remove = function(self)
		Proxy.setParent(realOf[self], nil)
	end,
	ClearAllChildren = function(self)
		for _, child in realOf[self]:GetChildren() do
			Proxy.destroy(child)
		end
	end,
	Clone = function(self)
		local real = realOf[self]
		local ok, clone = pcall(function()
			return real:Clone()
		end)
		if not ok then
			return nil
		end
		createdIn[clone] = Sched.context
		return wrap(clone)
	end,
	SetAttribute = function(self, name, value)
		local real = realOf[self]
		if type(name) ~= "string" then
			error("Attribute name must be a string", 2)
		end
		if #name > 100 or not name:match("^[%w_]+$") or name:sub(1, 3) == "RBX" then
			error(`Attribute name "{name}" is not valid`, 2)
		end
		local t = nativeTypeof(value)
		if Proxy.isProxy(value) then
			error(`SetAttribute: "{name}": Instance values are not supported as attributes`, 2)
		end
		if t == "number" and value ~= value then
			-- NaN is allowed by Roblox but almost always a bug
			if Proxy.onSuspicious then
				Proxy.onSuspicious(`SetAttribute("{name}", NaN) on {real:GetFullName()}`, debug.traceback())
			end
		end
		local old = real:GetAttribute(name)
		local ok, err = pcall(function()
			real:SetAttribute(name, value)
		end)
		if not ok then
			error(`SetAttribute("{name}") on {real:GetFullName()} failed: {tostring(err):match("^[^\n]*")}`, 2)
		end
		if old ~= value then
			local w = attrWatch[real]
			if w and w[name] then
				w[name]:Fire()
			end
			Proxy.fire(real, "AttributeChanged", name)
		end
	end,
	GetPropertyChangedSignal = function(self, prop)
		local real = realOf[self]
		local _, ok = Proxy.get(real, prop)
		if not ok and not handlerFor(className(real), prop) then
			error(`{prop} is not a valid property name.`, 2)
		end
		changeWatch[real] = changeWatch[real] or {}
		local s = changeWatch[real][prop]
		if not s then
			s = Signal.new(className(real) .. ":" .. prop .. " changed")
			changeWatch[real][prop] = s
		end
		return s
	end,
	GetAttributeChangedSignal = function(self, name)
		local real = realOf[self]
		attrWatch[real] = attrWatch[real] or {}
		local s = attrWatch[real][name]
		if not s then
			s = Signal.new(className(real) .. ":" .. name .. " attribute changed")
			attrWatch[real][name] = s
		end
		return s
	end,
	GetActor = function()
		return nil
	end,
})

--------------------------------------------------------------------------------
-- Positions
--------------------------------------------------------------------------------
local function partCFrame(real)
	return real.CFrame
end

Proxy.define("BasePart", "Position", {
	get = function(_, real)
		return partCFrame(real).Position
	end,
	set = function(_, real, v)
		if nativeTypeof(v) ~= "Vector3" then
			error("Unable to assign property Position. Vector3 expected, got " .. nativeTypeof(v), 3)
		end
		real.CFrame = CFrame.new(v) * partCFrame(real).Rotation
		if Proxy.onMoved then
			Proxy.onMoved(real)
		end
	end,
})

Proxy.define("BasePart", "CFrame", {
	get = function(_, real)
		return real.CFrame
	end,
	set = function(_, real, v)
		if nativeTypeof(v) ~= "CFrame" then
			error("Unable to assign property CFrame. CFrame expected, got " .. nativeTypeof(v), 3)
		end
		real.CFrame = v
		if Proxy.onMoved then
			Proxy.onMoved(real)
		end
	end,
})

local function toDegrees(rx, ry, rz)
	return Vector3.new(math.deg(rx), math.deg(ry), math.deg(rz))
end

Proxy.define("BasePart", "Orientation", {
	get = function(_, real)
		return toDegrees(real.CFrame:ToOrientation())
	end,
	set = function(_, real, v)
		real.CFrame = CFrame.new(real.CFrame.Position) * CFrame.fromOrientation(math.rad(v.X), math.rad(v.Y), math.rad(v.Z))
	end,
})

Proxy.define("BasePart", "Rotation", {
	get = function(_, real)
		return toDegrees(real.CFrame:ToEulerAnglesXYZ())
	end,
	set = function(_, real, v)
		real.CFrame = CFrame.new(real.CFrame.Position) * CFrame.Angles(math.rad(v.X), math.rad(v.Y), math.rad(v.Z))
	end,
})

local function velocityGet(_, real)
	local v, ok = Proxy.get(real, "AssemblyLinearVelocity")
	return if ok and v then v else Vector3.zero
end
local function velocitySet(_, real, v)
	real.AssemblyLinearVelocity = v
end
Proxy.define("BasePart", "AssemblyLinearVelocity", { get = velocityGet, set = velocitySet })
Proxy.define("BasePart", "Velocity", { get = velocityGet, set = velocitySet })

local function mass(real)
	local s = real.Size
	return s.X * s.Y * s.Z * 0.7
end
Proxy.define("BasePart", "Mass", {
	get = function(_, real)
		return mass(real)
	end,
})
Proxy.define("BasePart", "AssemblyMass", {
	get = function(_, real)
		return mass(real)
	end,
})
Proxy.define("BasePart", "CenterOfMass", {
	get = function(_, real)
		return real.CFrame.Position
	end,
})
Proxy.define("BasePart", "ExtentsCFrame", {
	get = function(_, real)
		return real.CFrame
	end,
})
Proxy.define("BasePart", "ExtentsSize", {
	get = function(_, real)
		return real.Size
	end,
})

-- Attachments: CFrame is relative to the parent part.
local function attachmentParentCFrame(real)
	local parent = real.Parent
	if parent and parent:IsA("BasePart") then
		return parent.CFrame
	end
	return CFrame.identity
end

Proxy.define("Attachment", "Position", {
	get = function(_, real)
		return real.CFrame.Position
	end,
	set = function(_, real, v)
		real.CFrame = CFrame.new(v) * real.CFrame.Rotation
	end,
})
Proxy.define("Attachment", "Orientation", {
	get = function(_, real)
		return toDegrees(real.CFrame:ToOrientation())
	end,
	set = function(_, real, v)
		real.CFrame = CFrame.new(real.CFrame.Position) * CFrame.fromOrientation(math.rad(v.X), math.rad(v.Y), math.rad(v.Z))
	end,
})
Proxy.define("Attachment", "WorldCFrame", {
	get = function(_, real)
		return attachmentParentCFrame(real) * real.CFrame
	end,
	set = function(_, real, v)
		real.CFrame = attachmentParentCFrame(real):Inverse() * v
	end,
})
Proxy.define("Attachment", "WorldPosition", {
	get = function(_, real)
		return (attachmentParentCFrame(real) * real.CFrame).Position
	end,
	set = function(_, real, v)
		local parent = attachmentParentCFrame(real)
		real.CFrame = CFrame.new(parent:PointToObjectSpace(v)) * real.CFrame.Rotation
	end,
})
Proxy.define("Attachment", "WorldAxis", {
	get = function(_, real)
		return (attachmentParentCFrame(real) * real.CFrame).RightVector
	end,
})
Proxy.define("Attachment", "Axis", {
	get = function(_, real)
		return real.CFrame.RightVector
	end,
})
Proxy.define("Attachment", "SecondaryAxis", {
	get = function(_, real)
		return real.CFrame.UpVector
	end,
})

-- Pivots
local function boundingCenter(real)
	local min, max = nil, nil
	for _, d in real:GetDescendants() do
		if d:IsA("BasePart") then
			local pos = d.CFrame.Position
			local half = d.Size / 2
			local lo, hi = pos - half, pos + half
			min = if min then min:Min(lo) else lo
			max = if max then max:Max(hi) else hi
		end
	end
	if not min then
		return CFrame.identity
	end
	return CFrame.new((min + max) / 2)
end

function Proxy.pivotOf(real)
	if real:IsA("BasePart") then
		local offset, ok = Proxy.get(real, "PivotOffset")
		return real.CFrame * (if ok and offset then offset else CFrame.identity)
	end
	if real:IsA("Model") then
		local primary = real.PrimaryPart
		if primary then
			local offset, ok = Proxy.get(primary, "PivotOffset")
			return primary.CFrame * (if ok and offset then offset else CFrame.identity)
		end
		local ok, wp = pcall(function()
			return real.WorldPivot
		end)
		if ok and wp then
			return wp
		end
		return boundingCenter(real)
	end
	error(`GetPivot is not supported on {className(real)}`, 3)
end

function Proxy.pivotTo(real, target)
	if nativeTypeof(target) ~= "CFrame" then
		error("PivotTo expects a CFrame, got " .. nativeTypeof(target), 3)
	end
	if real:IsA("BasePart") then
		local offset, ok = Proxy.get(real, "PivotOffset")
		real.CFrame = target * (if ok and offset then offset else CFrame.identity):Inverse()
		if Proxy.onMoved then
			Proxy.onMoved(real)
		end
		return
	end
	local current = Proxy.pivotOf(real)
	local delta = target * current:Inverse()
	for _, d in real:GetDescendants() do
		if d:IsA("BasePart") then
			d.CFrame = delta * d.CFrame
			if Proxy.onMoved then
				Proxy.onMoved(d)
			end
		end
	end
	if not real.PrimaryPart then
		pcall(function()
			real.WorldPivot = target
		end)
	end
end

Proxy.methods("PVInstance", {
	GetPivot = function(self)
		return Proxy.pivotOf(realOf[self])
	end,
	PivotTo = function(self, target)
		Proxy.pivotTo(realOf[self], target)
	end,
})

Proxy.methods("Model", {
	GetBoundingBox = function(self)
		local real = realOf[self]
		local min, max = nil, nil
		for _, d in real:GetDescendants() do
			if d:IsA("BasePart") then
				local pos = d.CFrame.Position
				local half = d.Size / 2
				min = if min then min:Min(pos - half) else pos - half
				max = if max then max:Max(pos + half) else pos + half
			end
		end
		if not min then
			return CFrame.identity, Vector3.zero
		end
		return CFrame.new((min + max) / 2), max - min
	end,
	GetExtentsSize = function(self)
		local _, size = self:GetBoundingBox()
		return size
	end,
	MoveTo = function(self, position)
		local real = realOf[self]
		local pivot = Proxy.pivotOf(real)
		Proxy.pivotTo(real, CFrame.new(position) * pivot.Rotation)
	end,
	SetPrimaryPartCFrame = function(self, cf)
		local real = realOf[self]
		if not real.PrimaryPart then
			error("Model:SetPrimaryPartCFrame() failed because no PrimaryPart has been set", 2)
		end
		Proxy.pivotTo(real, cf)
	end,
	GetPrimaryPartCFrame = function(self)
		local real = realOf[self]
		return real.PrimaryPart and real.PrimaryPart.CFrame or nil
	end,
})

Proxy.define("Model", "WorldPivot", {
	get = function(_, real)
		return Proxy.pivotOf(real)
	end,
	set = function(_, real, v)
		pcall(function()
			real.WorldPivot = v
		end)
	end,
})

return Proxy
