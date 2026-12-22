--!nocheck
-- A small fake Roblox engine that runs the game's real scripts headless.
--
-- It loads the Rojo-built place, runs the server Script and each simulated
-- player's LocalScripts in their own "context", and emulates the parts of the
-- engine the game touches: services, players and characters, humanoid
-- movement, remotes (with payload checks), input, proximity prompts, tweens,
-- data stores and pathfinding. Time is virtual (see Sched.luau).
--
-- It is NOT Roblox. Physics is crude, nothing renders, replication is instant
-- for properties. What it is good at: running every code path the way the
-- engine would and reporting the errors Studio would print in red.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local serde = require("@lune/serde")
local roblox = require("@lune/roblox")

local Sched = require("./Sched")
local Proxy = require("./Proxy")
local World = require("./World")
local Report = require("./Report")

local Vector3, Vector2, CFrame, Color3 = roblox.Vector3, roblox.Vector2, roblox.CFrame, roblox.Color3
local UDim, UDim2, Enum = roblox.UDim, roblox.UDim2, roblox.Enum
local RInstance = roblox.Instance
local Signal = Sched.Signal
local wrap, unwrap = Proxy.wrap, Proxy.unwrap
local nativeTypeof = typeof

local Engine = {}

Engine.config = {
	studio = true, -- what RunService:IsStudio() answers
	latency = 0.05, -- one-way network delay in seconds
	epoch = 1765800000, -- workspace:GetServerTimeNow() at boot
	viewport = Vector2.new(1920, 1080),
	datastores = "ok", -- "ok" or "fail" (Studio without API access)
	creatorId = 0,
	echoPrints = false,
	newJoints = false, -- StarterPlayer.AvatarJointUpgrade: R15 rigs use AnimationConstraint
}

local gameReal, workspaceReal, playersReal, runServiceReal, uisReal, ppsReal
local sourceNames = {} -- script instance -> source file path
local fakeModules = {} -- ModuleScript instance -> fn(ctx) returning the module
local clients = {} -- Player instance -> client context
local puppets = {} -- Player instance -> puppet context
Engine.clients = clients
Engine.puppets = puppets
Engine.closeHandlers = {}

--------------------------------------------------------------------------------
-- Contexts
--------------------------------------------------------------------------------
local function newContext(kind, player)
	return {
		kind = kind,
		name = if player then `{kind} {player.Name}` else kind,
		player = player,
		modules = {},
		shared = {},
		G = {},
		bindings = {},
		input = {
			keys = {},
			buttons = {},
			mouse = Vector2.new(960, 540),
			delta = Vector2.zero,
			move = Vector3.zero,
		},
		camera = nil,
		alive = true,
		prompts = { shown = {}, hold = nil },
		startedAt = Sched.now,
		received = {},
	}
end

local SERVER = newContext("server")
Engine.SERVER = SERVER

local function ctxName()
	local ctx = Sched.context
	return if ctx then ctx.name else "engine"
end

local function scriptEnabled(s)
	local ok, v = pcall(function()
		return s.Enabled
	end)
	return not ok or v ~= false
end

local function isServer(ctx)
	return ctx ~= nil and ctx.kind == "server"
end

--------------------------------------------------------------------------------
-- Engine timers (callbacks that belong to no script)
--------------------------------------------------------------------------------
local timers = {}

function Engine.after(t, fn)
	table.insert(timers, { at = Sched.now + t, fn = fn })
end

local function runTimers()
	if #timers == 0 then
		return
	end
	local due, keep = {}, {}
	for _, t in timers do
		if t.at <= Sched.now then
			table.insert(due, t)
		else
			table.insert(keep, t)
		end
	end
	timers = keep
	for _, t in due do
		t.fn()
	end
end

--------------------------------------------------------------------------------
-- Globals handed to game scripts
--------------------------------------------------------------------------------
local function joinArgs(...)
	local n = select("#", ...)
	local parts = table.create(n)
	for i = 1, n do
		parts[i] = tostring((select(i, ...)))
	end
	return table.concat(parts, " ")
end

local function simPrint(...)
	local text = joinArgs(...)
	table.insert(Report.prints, string.format("%8.2f [%s] %s", Sched.now, ctxName(), text))
	if Engine.config.echoPrints then
		print(string.format("%8.2f [%s] %s", Sched.now, ctxName(), text))
	end
end

local function simWarn(...)
	Report.add("warn", Sched.context, joinArgs(...), debug.traceback())
end

local simOs = table.freeze({
	clock = function()
		return 100 + Sched.now
	end,
	time = function(t)
		if t ~= nil then
			return os.time(t)
		end
		return math.floor(Engine.config.epoch + Sched.now)
	end,
	date = function(fmt, t)
		return os.date(fmt, t or math.floor(Engine.config.epoch + Sched.now))
	end,
	difftime = os.difftime,
})

-- Random
local RandomMeta = {}
RandomMeta.__index = RandomMeta
local randomSeeds = 0

local function makeRandom(seed)
	if seed == nil then
		randomSeeds += 1
		seed = 9871 + randomSeeds * 7919
	end
	local s = math.floor(math.abs(tonumber(seed) or 0)) % 4294967296
	if s == 0 then
		s = 2463534242
	end
	return setmetatable({ _s = s }, RandomMeta)
end

local function nextUnit(self)
	local x = self._s
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	self._s = x
	return x / 4294967296
end

function RandomMeta.NextNumber(self, min, max)
	min = min or 0
	max = max or 1
	return min + (max - min) * nextUnit(self)
end

function RandomMeta.NextInteger(self, min, max)
	if type(min) ~= "number" or type(max) ~= "number" then
		error("invalid argument to NextInteger (number expected)", 2)
	end
	min, max = math.floor(min), math.floor(max)
	if max < min then
		error("invalid argument #2 to 'NextInteger' (interval is empty)", 2)
	end
	return min + math.floor(nextUnit(self) * (max - min + 1))
end

function RandomMeta.NextUnitVector(self)
	local theta = nextUnit(self) * math.pi * 2
	local z = nextUnit(self) * 2 - 1
	local r = math.sqrt(1 - z * z)
	return Vector3.new(r * math.cos(theta), r * math.sin(theta), z)
end

function RandomMeta.Shuffle(self, t)
	for i = #t, 2, -1 do
		local j = self:NextInteger(1, i)
		t[i], t[j] = t[j], t[i]
	end
end

function RandomMeta.Clone(self)
	return setmetatable({ _s = self._s }, RandomMeta)
end

local RandomLib = table.freeze({ new = makeRandom })

-- RaycastParams / OverlapParams: FilterDescendantsInstances returns a copy,
-- like Roblox, so table.insert on it does nothing.
local paramsData = setmetatable({}, { __mode = "k" })

local PARAM_FIELDS = {
	RaycastParams = { FilterType = true, IgnoreWater = true, CollisionGroup = true, RespectCanCollide = true, BruteForceAllSlow = true },
	OverlapParams = { FilterType = true, CollisionGroup = true, RespectCanCollide = true, MaxParts = true, BruteForceAllSlow = true },
}

local function validateFilter(list)
	if type(list) ~= "table" then
		error("Unable to cast value to Objects", 3)
	end
	local out = {}
	for i = 1, #list do
		local v = list[i]
		if not Proxy.isProxy(v) then
			error(`Unable to cast value to Objects (entry {i} is a {Proxy.typeof(v)})`, 3)
		end
		table.insert(out, v)
	end
	return out
end

local function makeParams(kind)
	local data = {
		filter = {},
		FilterType = Enum.RaycastFilterType.Exclude,
		IgnoreWater = false,
		CollisionGroup = "Default",
		RespectCanCollide = false,
		BruteForceAllSlow = false,
		MaxParts = 0,
	}
	local fields = PARAM_FIELDS[kind]
	local obj = setmetatable({}, {
		__index = function(_, k)
			if k == "FilterDescendantsInstances" then
				return table.clone(data.filter)
			elseif k == "AddToFilter" then
				return function(_, value)
					if Proxy.isProxy(value) then
						table.insert(data.filter, value)
					else
						for _, v in validateFilter(value) do
							table.insert(data.filter, v)
						end
					end
				end
			elseif fields[k] then
				return data[k]
			end
			error(`{k} is not a valid member of {kind}`, 2)
		end,
		__newindex = function(_, k, v)
			if k == "FilterDescendantsInstances" then
				data.filter = validateFilter(v)
			elseif fields[k] then
				data[k] = v
			else
				error(`{k} is not a valid member of {kind}`, 2)
			end
		end,
		__tostring = function()
			return kind
		end,
	})
	paramsData[obj] = data
	return obj
end

local RaycastParamsLib = table.freeze({
	new = function()
		return makeParams("RaycastParams")
	end,
})
local OverlapParamsLib = table.freeze({
	new = function()
		return makeParams("OverlapParams")
	end,
})

local function worldParams(params)
	local out = { context = Sched.context, include = false, respectCanCollide = false }
	if params == nil then
		return out
	end
	local data = paramsData[params]
	if not data then
		error("Unable to cast to RaycastParams", 3)
	end
	local set = {}
	local any = false
	for _, p in data.filter do
		local r = unwrap(p)
		if r then
			set[r] = true
			any = true
		end
	end
	out.include = data.FilterType == Enum.RaycastFilterType.Include
	if any or out.include then
		out.set = set
	end
	out.respectCanCollide = data.RespectCanCollide == true
	if data.CollisionGroup ~= "Default" then
		out.group = data.CollisionGroup
	end
	return out
end

local TweenInfoLib = table.freeze({
	new = function(time, style, direction, repeatCount, reverses, delayTime)
		if time ~= nil and type(time) ~= "number" then
			error("TweenInfo.new: time must be a number", 2)
		end
		return table.freeze({
			Time = time or 1,
			EasingStyle = style or Enum.EasingStyle.Quad,
			EasingDirection = direction or Enum.EasingDirection.Out,
			RepeatCount = repeatCount or 0,
			Reverses = reverses or false,
			DelayTime = delayTime or 0,
		})
	end,
})

local RayLib = roblox.Ray

local baseGlobals = {
	assert = assert,
	error = error,
	pcall = pcall,
	xpcall = xpcall,
	select = select,
	type = type,
	tostring = tostring,
	tonumber = tonumber,
	pairs = pairs,
	ipairs = ipairs,
	next = next,
	rawget = rawget,
	rawset = rawset,
	rawequal = rawequal,
	rawlen = rawlen,
	setmetatable = setmetatable,
	getmetatable = getmetatable,
	unpack = table.unpack,
	newproxy = newproxy,
	gcinfo = gcinfo,
	math = math,
	string = string,
	table = table,
	coroutine = coroutine,
	utf8 = utf8,
	bit32 = bit32,
	buffer = buffer,
	debug = debug,
	vector = vector,
}

local function makeEnv(scriptReal, ctx)
	local env = {
		game = wrap(gameReal),
		Game = wrap(gameReal),
		workspace = wrap(workspaceReal),
		Workspace = wrap(workspaceReal),
		script = wrap(scriptReal),
		require = function(m)
			return Engine.require(ctx, m)
		end,
		task = Sched.task,
		os = simOs,
		print = simPrint,
		warn = simWarn,
		typeof = Proxy.typeof,
		Instance = Proxy.InstanceLib,
		Random = RandomLib,
		RaycastParams = RaycastParamsLib,
		OverlapParams = OverlapParamsLib,
		TweenInfo = TweenInfoLib,
		tick = function()
			return Engine.config.epoch + Sched.now
		end,
		time = function()
			return Sched.now
		end,
		elapsedTime = function()
			return Sched.now
		end,
		wait = function(t)
			return Sched.task.wait(t or 0.03), Sched.now
		end,
		delay = function(t, f)
			Sched.task.delay(t, f)
		end,
		spawn = function(f)
			Sched.task.defer(f)
		end,
		shared = ctx.shared,
		_G = ctx.G,
		Vector3 = Vector3,
		Vector2 = Vector2,
		CFrame = CFrame,
		Color3 = Color3,
		UDim = UDim,
		UDim2 = UDim2,
		Enum = Enum,
		BrickColor = roblox.BrickColor,
		Font = roblox.Font,
		NumberRange = roblox.NumberRange,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		PhysicalProperties = roblox.PhysicalProperties,
		Rect = roblox.Rect,
		Region3 = roblox.Region3,
		Ray = RayLib,
		Faces = roblox.Faces,
		Axes = roblox.Axes,
		Vector3int16 = roblox.Vector3int16,
		Vector2int16 = roblox.Vector2int16,
		UserSettings = function()
			error("[sim gap] UserSettings() is not emulated", 2)
		end,
		settings = function()
			error("[sim gap] settings() is not emulated", 2)
		end,
		version = function()
			return "0.0.0.0"
		end,
	}
	return setmetatable(env, { __index = baseGlobals })
end

--------------------------------------------------------------------------------
-- Modules and scripts
--------------------------------------------------------------------------------
local LOADING = {}

function Engine.require(ctx, m)
	local real = Proxy.real(m)
	if not real then
		error("Attempted to call require with invalid argument(s).", 2)
	end
	local fake = fakeModules[real]
	if fake then
		return fake(ctx)
	end
	if not real:IsA("ModuleScript") then
		error("Attempted to call require with invalid argument(s).", 2)
	end
	local cache = ctx.modules
	local entry = cache[real]
	if entry == LOADING then
		error(`Requested module was required recursively ({real:GetFullName()})`, 2)
	end
	if entry then
		return entry.value
	end
	cache[real] = LOADING
	local name = sourceNames[real] or real:GetFullName()
	local ok, fn = pcall(luau.load, real.Source, { debugName = "@" .. name, environment = makeEnv(real, ctx) })
	if not ok then
		cache[real] = nil
		error(`Syntax error in {name}: {fn}`, 2)
	end
	local trace = nil
	local results = table.pack(xpcall(fn, function(err)
		trace = debug.traceback(tostring(err), 2)
		return err
	end))
	if not results[1] then
		cache[real] = nil
		Report.add("error", ctx, tostring(results[2]), trace)
		error(`Requested module experienced an error while loading ({name})`, 2)
	end
	if results.n ~= 2 then
		cache[real] = nil
		error(`Module code did not return exactly one value ({name})`, 2)
	end
	cache[real] = { value = results[2] }
	return results[2]
end

function Engine.runScript(real, ctx)
	local name = sourceNames[real] or real:GetFullName()
	local ok, fn = pcall(luau.load, real.Source, { debugName = "@" .. name, environment = makeEnv(real, ctx) })
	if not ok then
		Report.add("error", ctx, `Syntax error in {name}: {fn}`, "")
		return
	end
	Sched.spawnIn(ctx, fn)
	Sched.flush()
end

local function mapSources(original, clone)
	sourceNames[clone] = sourceNames[original]
	for _, child in original:GetChildren() do
		local c = clone:FindFirstChild(child.Name)
		if c then
			mapSources(child, c)
		end
	end
end

--------------------------------------------------------------------------------
-- Remote payloads: copied like the network does, and checked for the things
-- Roblox silently drops or refuses.
--------------------------------------------------------------------------------
local function isServerOnly(real)
	local a = real
	while a do
		local c = Proxy.className(a)
		if c == "ServerStorage" or c == "ServerScriptService" then
			return true
		end
		a = a.Parent
	end
	return false
end

local function isClientLocal(real)
	local a = real
	while a do
		local ctx = Proxy.createdIn[a]
		if ctx and ctx.kind ~= "server" then
			return true
		end
		a = a.Parent
	end
	return false
end

local function copyPayload(value, path, issues, seen, toServer)
	local t = Proxy.typeof(value)
	if value == nil or t == "boolean" or t == "string" then
		return value
	elseif t == "number" then
		if value ~= value then
			table.insert(issues, `{path} is NaN`)
		end
		return value
	elseif t == "Instance" then
		local real = unwrap(value)
		if Proxy.destroyed[real] or not real:IsDescendantOf(gameReal) then
			table.insert(issues, `{path} is an Instance outside the DataModel ({real.Name}); it arrives as nil`)
			return nil
		end
		if toServer and isClientLocal(real) then
			table.insert(issues, `{path} is a client-created Instance ({real.Name}); the server receives nil`)
			return nil
		end
		if not toServer and isServerOnly(real) then
			table.insert(issues, `{path} lives in server-only storage ({real:GetFullName()}); the client receives nil`)
			return nil
		end
		return value
	elseif t == "table" then
		if seen[value] then
			table.insert(issues, `{path} is a cyclic table`)
			return nil
		end
		if getmetatable(value) ~= nil and paramsData[value] == nil then
			table.insert(issues, `{path} has a metatable; it is stripped in transit`)
		end
		seen[value] = true
		local hasArray, hasString = false, false
		local maxIndex, count = 0, 0
		for k in value do
			local kt = Proxy.typeof(k)
			if kt == "number" and k == math.floor(k) and k >= 1 then
				hasArray = true
				count += 1
				if k > maxIndex then
					maxIndex = k
				end
			elseif kt == "string" then
				hasString = true
			else
				table.insert(issues, `{path} has a {kt} key ({tostring(k)}); only string keys and array indices survive`)
			end
		end
		if hasArray and hasString then
			table.insert(issues, `{path} mixes array entries and string keys; Roblox drops part of it`)
		end
		if hasArray and maxIndex ~= count then
			table.insert(issues, `{path} is a sparse array (largest index {maxIndex}, {count} entries); entries after the first gap are lost`)
		end
		local out = {}
		for k, v in value do
			out[k] = copyPayload(v, `{path}.{tostring(k)}`, issues, seen, toServer)
		end
		seen[value] = nil
		return out
	elseif t == "function" or t == "thread" or t == "userdata" then
		table.insert(issues, `{path} is a {t}; it can't be sent`)
		return nil
	end
	return value -- Vector3, CFrame, EnumItem, ...
end

local function estimateSize(value, depth)
	depth = depth or 0
	local t = Proxy.typeof(value)
	if t == "string" then
		return #value + 2
	elseif t == "number" then
		return 9
	elseif t == "boolean" or value == nil then
		return 1
	elseif t == "table" then
		if depth > 20 then
			return 0
		end
		local n = 2
		for k, v in value do
			n += estimateSize(k, depth + 1) + estimateSize(v, depth + 1)
		end
		return n
	elseif t == "Vector3" then
		return 13
	elseif t == "CFrame" then
		return 25
	end
	return 8
end

local function packPayload(label, toServer, unreliable, ...)
	local args = table.pack(...)
	local issues = {}
	local out = { n = args.n }
	for i = 1, args.n do
		out[i] = copyPayload(args[i], `arg{i}`, issues, {}, toServer)
	end
	if unreliable then
		local size = 0
		for i = 1, args.n do
			size += estimateSize(args[i])
		end
		if size > 900 then
			table.insert(issues, `payload is about {size} bytes; unreliable remotes drop anything over ~900`)
		end
	end
	if #issues > 0 then
		Report.add("payload", Sched.context, `{label}: {table.concat(issues, "; ")}`, debug.traceback())
	end
	return out
end

--------------------------------------------------------------------------------
-- Network
--------------------------------------------------------------------------------
local netQueue = {}

local function enqueue(fn)
	table.insert(netQueue, { at = Sched.now + Engine.config.latency, fn = fn })
end

local function pumpNetwork()
	if #netQueue == 0 then
		return
	end
	local due, keep = {}, {}
	for _, m in netQueue do
		if m.at <= Sched.now then
			table.insert(due, m)
		else
			table.insert(keep, m)
		end
	end
	netQueue = keep
	for _, m in due do
		m.fn()
	end
end

local pending = {} -- remote -> { server = { {player, payload} }, [Player] = { payload } }

local function remoteName(real)
	return real.Name
end

local function traceRemote(real, direction, payload)
	local watch = Engine.config.traceRemotes
	if watch and watch[real.Name] then
		local parts = {}
		for i = 1, payload.n do
			local v = payload[i]
			if type(v) == "table" then
				local fields = {}
				for k, x in v do
					table.insert(fields, `{tostring(k)}={tostring(x)}`)
				end
				table.insert(parts, "{" .. table.concat(fields, ", ") .. "}")
			else
				table.insert(parts, tostring(v))
			end
		end
		Report.mark(`net {direction} {real.Name}({table.concat(parts, ", ")})`)
	end
end

local function deliverServer(real, eventName, playerReal, payload)
	traceRemote(real, "->server", payload)
	if not playerReal.Parent then
		return
	end
	local s = Proxy.peekSignal(real, eventName)
	if s and s:HasConnections(isServer) then
		s:FireWhere(isServer, wrap(playerReal), table.unpack(payload, 1, payload.n))
	else
		pending[real] = pending[real] or {}
		pending[real].server = pending[real].server or {}
		table.insert(pending[real].server, { player = playerReal, payload = payload })
	end
end

local function deliverClient(real, eventName, playerReal, payload)
	traceRemote(real, "->client", payload)
	local ctx = clients[playerReal]
	if not ctx then
		local puppet = puppets[playerReal]
		if puppet then
			table.insert(puppet.received, { remote = remoteName(real), payload = payload, at = Sched.now })
			if #puppet.received > 400 then
				table.remove(puppet.received, 1)
			end
		end
		return
	end
	if not ctx.alive then
		return
	end
	local filter = function(c)
		return c == ctx
	end
	local s = Proxy.peekSignal(real, eventName)
	if s and s:HasConnections(filter) then
		s:FireWhere(filter, table.unpack(payload, 1, payload.n))
	else
		if Engine.config.traceRemotes and Engine.config.traceRemotes[real.Name] then
			local n = if s then #s._conns else -1
			Report.mark(`net {real.Name} queued: no client listener (connections: {n})`)
			if s then
				for _, c in s._conns do
					Report.mark(`   conn ctx={c._ctx and c._ctx.name or "nil"} connected={tostring(c.Connected)}`)
				end
			end
		end
		pending[real] = pending[real] or {}
		pending[real][playerReal] = pending[real][playerReal] or {}
		table.insert(pending[real][playerReal], payload)
	end
end

local function flushPending(real, eventName, ctx)
	local p = pending[real]
	if not p or not ctx then
		return
	end
	if ctx.kind == "server" and p.server then
		local list = p.server
		p.server = nil
		for _, item in list do
			deliverServer(real, eventName, item.player, item.payload)
		end
	elseif ctx.kind == "client" and p[ctx.player] then
		local list = p[ctx.player]
		p[ctx.player] = nil
		for _, payload in list do
			deliverClient(real, eventName, ctx.player, payload)
		end
	end
end

local function remoteSignal(real, name, side)
	local ctx = Sched.context
	if side == "server" and ctx and ctx.kind ~= "server" then
		error(`{name} can only be used on the server`, 3)
	elseif side == "client" and (not ctx or ctx.kind == "server") then
		error(`{name} can only be used on the client`, 3)
	end
	local s = Proxy.signal(real, name)
	if not s._onConnect then
		s._onConnect = function(conn)
			flushPending(real, name, conn._ctx)
		end
	end
	return s
end

local function defineRemoteEvent(cls, unreliable)
	Proxy.define(cls, "OnServerEvent", {
		get = function(_, real)
			return remoteSignal(real, "OnServerEvent", "server")
		end,
	})
	Proxy.define(cls, "OnClientEvent", {
		get = function(_, real)
			return remoteSignal(real, "OnClientEvent", "client")
		end,
	})
	Proxy.methods(cls, {
		FireServer = function(self, ...)
			local real = unwrap(self)
			local ctx = Sched.context
			if not ctx or ctx.kind == "server" then
				error("FireServer can only be called from the client", 2)
			end
			local payload = packPayload(`{cls} {real.Name}:FireServer`, true, unreliable, ...)
			local playerReal = ctx.player
			enqueue(function()
				deliverServer(real, "OnServerEvent", playerReal, payload)
			end)
		end,
		FireClient = function(self, player, ...)
			local real = unwrap(self)
			local ctx = Sched.context
			if not isServer(ctx) then
				error("FireClient can only be called from the server", 2)
			end
			local p = unwrap(player)
			if Proxy.typeof(player) ~= "Instance" or not p:IsA("Player") then
				error(`FireClient: player argument must be a Player object (got {Proxy.typeof(player)})`, 2)
			end
			local payload = packPayload(`{cls} {real.Name}:FireClient`, false, unreliable, ...)
			enqueue(function()
				deliverClient(real, "OnClientEvent", p, payload)
			end)
		end,
		FireAllClients = function(self, ...)
			local real = unwrap(self)
			if not isServer(Sched.context) then
				error("FireAllClients can only be called from the server", 2)
			end
			local payload = packPayload(`{cls} {real.Name}:FireAllClients`, false, unreliable, ...)
			local targets = {}
			for _, c in playersReal:GetChildren() do
				if c:IsA("Player") then
					table.insert(targets, c)
				end
			end
			enqueue(function()
				for _, p in targets do
					deliverClient(real, "OnClientEvent", p, payload)
				end
			end)
		end,
	})
end

defineRemoteEvent("RemoteEvent", false)
defineRemoteEvent("UnreliableRemoteEvent", true)

local callbacks = {} -- RemoteFunction/BindableFunction -> { [name] = fn }

local function callbackMember(cls, name, side)
	Proxy.define(cls, name, {
		get = function()
			error(`{name} is a callback member of {cls}; you can only set the callback value, get is not available`, 3)
		end,
		set = function(_, real, fn)
			if fn ~= nil and type(fn) ~= "function" then
				error(`{name} must be a function`, 3)
			end
			if side == "server" and not isServer(Sched.context) then
				error(`{name} can only be set on the server`, 3)
			end
			callbacks[real] = callbacks[real] or {}
			callbacks[real][name] = fn and { fn = fn, ctx = Sched.context } or nil
		end,
	})
end

callbackMember("RemoteFunction", "OnServerInvoke", "server")
callbackMember("RemoteFunction", "OnClientInvoke", "client")
callbackMember("BindableFunction", "OnInvoke", nil)

Proxy.methods("RemoteFunction", {
	InvokeServer = function(self, ...)
		local real = unwrap(self)
		local ctx = Sched.context
		if not ctx or ctx.kind == "server" then
			error("InvokeServer can only be called from the client", 2)
		end
		local payload = packPayload(`RemoteFunction {real.Name}:InvokeServer`, true, false, ...)
		local thread = coroutine.running()
		local playerReal = ctx.player
		local function attempt()
			local cb = callbacks[real] and callbacks[real].OnServerInvoke
			if not cb then
				Engine.after(0.1, attempt)
				return
			end
			Sched.spawnIn(SERVER, function()
				local trace
				local results = table.pack(xpcall(cb.fn, function(err)
					trace = debug.traceback(tostring(err), 2)
					return err
				end, wrap(playerReal), table.unpack(payload, 1, payload.n)))
				if not results[1] then
					Report.add("error", SERVER, tostring(results[2]), trace)
				end
				local back = if results[1]
					then packPayload(`RemoteFunction {real.Name} return`, false, false, table.unpack(results, 2, results.n))
					else nil
				enqueue(function()
					if results[1] then
						Sched.resume(thread, true, back)
					else
						Sched.resume(thread, false, results[2])
					end
				end)
			end)
		end
		enqueue(attempt)
		local ok, value = coroutine.yield()
		if not ok then
			error(value, 2)
		end
		return table.unpack(value, 1, value.n)
	end,
	InvokeClient = function()
		error("[sim gap] RemoteFunction:InvokeClient is not emulated", 2)
	end,
})

Proxy.events("BindableEvent", { "Event" })
Proxy.methods("BindableEvent", {
	Fire = function(self, ...)
		local payload = packPayload(`BindableEvent {unwrap(self).Name}:Fire`, false, false, ...)
		Proxy.signal(unwrap(self), "Event"):Fire(table.unpack(payload, 1, payload.n))
	end,
})
Proxy.methods("BindableFunction", {
	Invoke = function(self, ...)
		local real = unwrap(self)
		local cb = callbacks[real] and callbacks[real].OnInvoke
		while not cb do
			Sched.task.wait()
			cb = callbacks[real] and callbacks[real].OnInvoke
		end
		return cb.fn(...)
	end,
})

--------------------------------------------------------------------------------
-- DataModel and Workspace
--------------------------------------------------------------------------------
local function constant(v)
	return {
		get = function()
			return v
		end,
	}
end

Proxy.define("DataModel", "CreatorType", constant(Enum.CreatorType.User))
Proxy.define("DataModel", "CreatorId", {
	get = function()
		return Engine.config.creatorId
	end,
})
Proxy.define("DataModel", "PlaceId", constant(0))
Proxy.define("DataModel", "GameId", constant(0))
Proxy.define("DataModel", "JobId", constant(""))
Proxy.define("DataModel", "PlaceVersion", constant(0))
Proxy.define("DataModel", "PrivateServerId", constant(""))
Proxy.define("DataModel", "PrivateServerOwnerId", constant(0))
Proxy.events("DataModel", { "Loaded", "Close" })
Proxy.methods("DataModel", {
	BindToClose = function(_, fn)
		if not isServer(Sched.context) then
			error("BindToClose can only be called on the server", 2)
		end
		if type(fn) ~= "function" then
			error("BindToClose expects a function", 2)
		end
		table.insert(Engine.closeHandlers, fn)
	end,
	IsLoaded = function()
		return true
	end,
	GetService = function(_, name)
		local ok, s = pcall(function()
			return gameReal:GetService(name)
		end)
		if not ok or s == nil then
			error(`'{tostring(name)}' is not a valid Service name`, 2)
		end
		return wrap(s)
	end,
	FindService = function(_, name)
		local ok, s = pcall(function()
			return gameReal:FindService(name)
		end)
		return if ok then wrap(s) else nil
	end,
})

Proxy.define("Workspace", "CurrentCamera", {
	get = function(_, real)
		local ctx = Sched.context
		if ctx and ctx.camera then
			return wrap(ctx.camera)
		end
		return wrap(real.CurrentCamera)
	end,
	set = function(_, real, v)
		local ctx = Sched.context
		if ctx and ctx.kind == "client" then
			ctx.camera = unwrap(v)
		else
			real.CurrentCamera = unwrap(v)
		end
	end,
})
Proxy.define("Workspace", "DistributedGameTime", {
	get = function()
		return Sched.now
	end,
})

local function checkVector(v, what)
	if nativeTypeof(v) ~= "Vector3" then
		error(`Unable to cast {Proxy.typeof(v)} to Vector3 ({what})`, 3)
	end
end

--------------------------------------------------------------------------------
-- Collision groups
--------------------------------------------------------------------------------
local groups = { Default = true }
local apart = {} -- "a|b" and "b|a" -> true for groups that pass through each other

function World.groupsCollide(a, b)
	return not apart[a .. "|" .. b]
end

local function checkGroups(...)
	for _, name in { ... } do
		if not groups[name] then
			error(`Collision group "{tostring(name)}" is not registered`, 3)
		end
	end
end

Proxy.methods("PhysicsService", {
	RegisterCollisionGroup = function(_, name)
		if type(name) ~= "string" or name == "" or #name > 100 then
			error("Collision group names are strings of 1 to 100 characters", 2)
		end
		if groups[name] then
			error(`Collision group "{name}" already exists`, 2)
		end
		groups[name] = true
	end,
	IsCollisionGroupRegistered = function(_, name)
		return groups[name] == true
	end,
	CollisionGroupSetCollidable = function(_, a, b, collide)
		checkGroups(a, b)
		local off = if collide then nil else true
		apart[a .. "|" .. b] = off
		apart[b .. "|" .. a] = off
	end,
	CollisionGroupsAreCollidable = function(_, a, b)
		checkGroups(a, b)
		return World.groupsCollide(a, b)
	end,
	GetMaxCollisionGroups = function()
		return 32
	end,
})

Proxy.methods("Workspace", {
	Raycast = function(_, origin, direction, params)
		checkVector(origin, "origin")
		checkVector(direction, "direction")
		return World.raycast(origin, direction, worldParams(params))
	end,
	Spherecast = function(_, origin, radius, direction, params)
		checkVector(origin, "origin")
		checkVector(direction, "direction")
		if type(radius) ~= "number" or radius <= 0 or radius > 256 then
			error("Spherecast radius must be between 0 and 256", 2)
		end
		return World.raycast(origin, direction, worldParams(params))
	end,
	Blockcast = function(_, cf, _size, direction, params)
		checkVector(direction, "direction")
		return World.raycast(cf.Position, direction, worldParams(params))
	end,
	Shapecast = function(_, part, direction, params)
		checkVector(direction, "direction")
		return World.raycast(unwrap(part).CFrame.Position, direction, worldParams(params))
	end,
	GetServerTimeNow = function()
		return Engine.config.epoch + Sched.now
	end,
	GetRealPhysicsFPS = function()
		return 60
	end,
	GetPartBoundsInRadius = function(_, position, radius, params)
		checkVector(position, "position")
		local list = World.partsInBox(
			position.X - radius,
			position.Y - radius,
			position.Z - radius,
			position.X + radius,
			position.Y + radius,
			position.Z + radius,
			worldParams(params)
		)
		for i, r in list do
			list[i] = wrap(r)
		end
		return list
	end,
	GetPartBoundsInBox = function(_, cf, size, params)
		local half = size / 2
		local p = cf.Position
		local list = World.partsInBox(p.X - half.X, p.Y - half.Y, p.Z - half.Z, p.X + half.X, p.Y + half.Y, p.Z + half.Z, worldParams(params))
		for i, r in list do
			list[i] = wrap(r)
		end
		return list
	end,
	GetPartsInPart = function(_, part, params)
		local real = unwrap(part)
		local p = real.CFrame.Position
		local half = real.Size / 2
		local list = World.partsInBox(p.X - half.X, p.Y - half.Y, p.Z - half.Z, p.X + half.X, p.Y + half.Y, p.Z + half.Z, worldParams(params))
		local out = {}
		for _, r in list do
			if r ~= real then
				table.insert(out, wrap(r))
			end
		end
		return out
	end,
})

--------------------------------------------------------------------------------
-- Terrain: fills become invisible parts in workspace.SimTerrain, so raycasts
-- and footing work. Carving (Air) is not emulated.
--------------------------------------------------------------------------------
local TERRAIN_MATERIALS = {}
for _, name in {
	"Air",
	"Asphalt",
	"Basalt",
	"Brick",
	"Cobblestone",
	"Concrete",
	"CrackedLava",
	"Glacier",
	"Grass",
	"Ground",
	"Ice",
	"LeafyGrass",
	"Limestone",
	"Mud",
	"Pavement",
	"Rock",
	"Salt",
	"Sand",
	"Sandstone",
	"Slate",
	"Snow",
	"Water",
	"WoodPlanks",
} do
	TERRAIN_MATERIALS[name] = true
end

local terrainReal = nil
local simTerrain = nil
Engine.terrainColors = {} -- material name -> Color3
Engine.terrainFills = {} -- every fill in call order: { shape, size, cframe, material name }

local function checkTerrainMaterial(material, level)
	if nativeTypeof(material) ~= "EnumItem" or material.EnumType ~= Enum.Material then
		error("Terrain fill expects an Enum.Material", level + 1)
	end
	if not TERRAIN_MATERIALS[material.Name] then
		error(`{material.Name} is not a terrain material`, level + 1)
	end
end

local function terrainPart(shape, cf, size, material)
	table.insert(Engine.terrainFills, { shape, size, cf, material.Name })
	if material == Enum.Material.Air then
		return
	end
	if not simTerrain or not simTerrain.Parent then
		simTerrain = RInstance.new("Folder")
		simTerrain.Name = "SimTerrain"
		Proxy.createdIn[simTerrain] = SERVER
		Proxy.setParent(simTerrain, workspaceReal)
	end
	local p = RInstance.new(if shape == "wedge" then "WedgePart" else "Part")
	if shape == "ball" then
		p.Shape = Enum.PartType.Ball
	elseif shape == "cylinder" then
		p.Shape = Enum.PartType.Cylinder
	end
	p.Name = "Terrain" .. material.Name
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Transparency = 1
	if material == Enum.Material.Water then
		p.CanCollide = false
	end
	Proxy.createdIn[p] = SERVER
	Proxy.setParent(p, simTerrain)
end

Proxy.define("Workspace", "Terrain", {
	get = function()
		return wrap(terrainReal)
	end,
})

Proxy.methods("Terrain", {
	FillBlock = function(_, cf, size, material)
		checkTerrainMaterial(material, 2)
		if nativeTypeof(cf) ~= "CFrame" or nativeTypeof(size) ~= "Vector3" then
			error("FillBlock(cframe: CFrame, size: Vector3, material)", 2)
		end
		terrainPart("block", cf, size, material)
	end,
	FillBall = function(_, center, radius, material)
		checkTerrainMaterial(material, 2)
		checkVector(center, "center")
		terrainPart("ball", CFrame.new(center), Vector3.new(radius * 2, radius * 2, radius * 2), material)
	end,
	FillWedge = function(_, cf, size, material)
		checkTerrainMaterial(material, 2)
		terrainPart("wedge", cf, size, material)
	end,
	FillCylinder = function(_, cf, height, radius, material)
		checkTerrainMaterial(material, 2)
		terrainPart("cylinder", cf * CFrame.Angles(0, 0, math.rad(90)), Vector3.new(height, radius * 2, radius * 2), material)
	end,
	SetMaterialColor = function(_, material, color)
		checkTerrainMaterial(material, 2)
		if nativeTypeof(color) ~= "Color3" then
			error("SetMaterialColor expects a Color3", 2)
		end
		Engine.terrainColors[material.Name] = color
	end,
	GetMaterialColor = function(_, material)
		checkTerrainMaterial(material, 2)
		return Engine.terrainColors[material.Name] or Color3.new(0.5, 0.5, 0.5)
	end,
	Clear = function()
		table.clear(Engine.terrainFills)
		if simTerrain then
			Proxy.destroy(simTerrain)
			simTerrain = nil
		end
	end,
	ReplaceMaterial = function() end,
	FillRegion = function() end,
})

--------------------------------------------------------------------------------
-- RunService and UserInputService
--------------------------------------------------------------------------------
Proxy.methods("RunService", {
	IsServer = function()
		local ctx = Sched.context
		return ctx == nil or ctx.kind == "server"
	end,
	IsClient = function()
		local ctx = Sched.context
		return ctx ~= nil and ctx.kind == "client"
	end,
	IsStudio = function()
		return Engine.config.studio
	end,
	IsRunning = function()
		return true
	end,
	IsRunMode = function()
		return false
	end,
	IsEdit = function()
		return false
	end,
	BindToRenderStep = function(_, name, priority, fn)
		local ctx = Sched.context
		if not ctx or ctx.kind ~= "client" then
			error("BindToRenderStep can only be called from a LocalScript", 2)
		end
		if type(name) ~= "string" or type(priority) ~= "number" or type(fn) ~= "function" then
			error("BindToRenderStep(name: string, priority: number, fn: function) got bad arguments", 2)
		end
		ctx.bindings[name] = { name = name, priority = priority, fn = Sched.timed(fn) }
	end,
	UnbindFromRenderStep = function(_, name)
		local ctx = Sched.context
		if ctx and ctx.bindings then
			ctx.bindings[name] = nil
		end
	end,
})
Proxy.events("RunService", { "Heartbeat", "Stepped", "PreSimulation", "PostSimulation", "PreAnimation" })
for _, name in { "RenderStepped", "PreRender" } do
	Proxy.define("RunService", name, {
		event = true,
		check = function()
			local ctx = Sched.context
			if not ctx or ctx.kind ~= "client" then
				error(`{name} event can only be used from local scripts`, 4)
			end
		end,
	})
end

local function inputOf()
	local ctx = Sched.context
	return ctx and ctx.kind == "client" and ctx.input or nil
end

Proxy.methods("UserInputService", {
	IsKeyDown = function(_, key)
		local input = inputOf()
		return input ~= nil and input.keys[key] == true
	end,
	IsMouseButtonPressed = function(_, button)
		local input = inputOf()
		return input ~= nil and input.buttons[button] == true
	end,
	GetMouseLocation = function()
		local input = inputOf()
		return if input then input.mouse else Vector2.zero
	end,
	GetMouseDelta = function()
		local input = inputOf()
		return if input then input.delta else Vector2.zero
	end,
	GetKeysPressed = function()
		local input = inputOf()
		local out = {}
		if input then
			for k in input.keys do
				table.insert(out, { KeyCode = k, UserInputType = Enum.UserInputType.Keyboard, UserInputState = Enum.UserInputState.Begin })
			end
		end
		return out
	end,
	GetMouseButtonsPressed = function()
		return {}
	end,
	GetLastInputType = function()
		return Enum.UserInputType.Keyboard
	end,
	GetFocusedTextBox = function()
		return nil
	end,
	GetGamepadConnected = function()
		return false
	end,
	GetConnectedGamepads = function()
		return {}
	end,
	GetNavigationGamepads = function()
		return {}
	end,
	GetStringForKeyCode = function(_, key)
		return key.Name
	end,
})
Proxy.events("UserInputService", {
	"InputBegan",
	"InputEnded",
	"InputChanged",
	"JumpRequest",
	"LastInputTypeChanged",
	"TextBoxFocused",
	"TextBoxFocusReleased",
	"WindowFocused",
	"WindowFocusReleased",
	"TouchStarted",
	"TouchEnded",
	"TouchMoved",
	"TouchTap",
	"GamepadConnected",
	"GamepadDisconnected",
})
for prop, v in { TouchEnabled = false, KeyboardEnabled = true, MouseEnabled = true, GamepadEnabled = false, VREnabled = false, AccelerometerEnabled = false, GyroscopeEnabled = false } do
	Proxy.define("UserInputService", prop, constant(v))
end

--------------------------------------------------------------------------------
-- Small services
--------------------------------------------------------------------------------
local tagSignals = {}
local tagIndex = {} -- tag -> { [instance] = true }, only instances inside the game

local function indexTags(real, add)
	local function one(inst)
		for _, tag in inst:GetTags() do
			local set = tagIndex[tag]
			if add then
				if not set then
					set = {}
					tagIndex[tag] = set
				end
				if not set[inst] then
					set[inst] = true
					local s = tagSignals[tag]
					if s then
						s.added:Fire(wrap(inst))
					end
				end
			elseif set and set[inst] then
				set[inst] = nil
				local s = tagSignals[tag]
				if s then
					s.removed:Fire(wrap(inst))
				end
			end
		end
	end
	one(real)
	for _, d in real:GetDescendants() do
		one(d)
	end
end

function Engine.tagged(tag)
	return tagIndex[tag] or {}
end

Proxy.onTagChanged = function(real, tag, added)
	if not gameReal or not real:IsDescendantOf(gameReal) then
		return
	end
	tagIndex[tag] = tagIndex[tag] or {}
	if added then
		tagIndex[tag][real] = true
	else
		tagIndex[tag][real] = nil
	end
end

Proxy.methods("CollectionService", {
	GetTagged = function(_, tag)
		local out = {}
		for inst in tagIndex[tag] or {} do
			table.insert(out, wrap(inst))
		end
		return out
	end,
	HasTag = function(_, inst, tag)
		return unwrap(inst):HasTag(tag)
	end,
	AddTag = function(_, inst, tag)
		inst:AddTag(tag)
	end,
	RemoveTag = function(_, inst, tag)
		inst:RemoveTag(tag)
	end,
	GetTags = function(_, inst)
		return unwrap(inst):GetTags()
	end,
	GetInstanceAddedSignal = function(_, tag)
		tagSignals[tag] = tagSignals[tag] or { added = Signal.new("TagAdded " .. tag), removed = Signal.new("TagRemoved " .. tag) }
		return tagSignals[tag].added
	end,
	GetInstanceRemovedSignal = function(_, tag)
		tagSignals[tag] = tagSignals[tag] or { added = Signal.new("TagAdded " .. tag), removed = Signal.new("TagRemoved " .. tag) }
		return tagSignals[tag].removed
	end,
})

-- Tweens finish instantly at the end of their duration (no in-between values).
Proxy.methods("TweenService", {
	Create = function(_, inst, info, goals)
		local real = unwrap(inst)
		if not Proxy.isProxy(inst) then
			error("TweenService:Create expects an Instance", 2)
		end
		if type(info) ~= "table" or info.Time == nil then
			error("TweenService:Create expects a TweenInfo", 2)
		end
		if type(goals) ~= "table" then
			error("TweenService:Create expects a table of goals", 2)
		end
		for prop, goal in goals do
			local ok, current = pcall(function()
				return inst[prop]
			end)
			if not ok then
				error(`TweenService:Create no property named '{prop}' for object '{real.Name}'`, 2)
			end
			local tc, tg = Proxy.typeof(current), Proxy.typeof(goal)
			if tc ~= tg then
				error(`TweenService:Create property named '{prop}' cannot be tweened due to type mismatch (property is a '{tc}', but given type is '{tg}')`, 2)
			end
			if tc == "EnumItem" or tc == "string" or tc == "Instance" then
				error(`TweenService:Create property named '{prop}' on object '{real.Name}' is not a data type that can be tweened`, 2)
			end
		end
		local tween = { Instance = inst, TweenInfo = info, PlaybackState = Enum.PlaybackState.Begin }
		tween.Completed = Signal.new("Tween.Completed")
		local token = 0
		local ctx = Sched.context
		function tween.Play(self)
			token += 1
			local mine = token
			self.PlaybackState = Enum.PlaybackState.Playing
			local total = info.DelayTime + info.Time * (if info.Reverses then 2 else 1) * (math.max(info.RepeatCount, 0) + 1)
			Engine.after(total, function()
				if token ~= mine or Proxy.destroyed[real] then
					return
				end
				if not info.Reverses then
					Sched.spawnIn(ctx, function()
						for prop, goal in goals do
							inst[prop] = goal
						end
					end)
				end
				self.PlaybackState = Enum.PlaybackState.Completed
				self.Completed:Fire(Enum.PlaybackState.Completed)
			end)
		end
		function tween.Cancel(self)
			token += 1
			if self.PlaybackState == Enum.PlaybackState.Playing then
				self.PlaybackState = Enum.PlaybackState.Cancelled
				self.Completed:Fire(Enum.PlaybackState.Cancelled)
			end
		end
		function tween.Pause(self)
			token += 1
			self.PlaybackState = Enum.PlaybackState.Paused
		end
		function tween.Destroy()
			token += 1
		end
		return tween
	end,
	GetValue = function(_, alpha)
		return alpha
	end,
})

Proxy.methods("Debris", {
	AddItem = function(_, item, lifetime)
		local real = unwrap(item)
		if not Proxy.isProxy(item) then
			error("Debris:AddItem expects an Instance", 2)
		end
		Engine.after(tonumber(lifetime) or 10, function()
			if not Proxy.destroyed[real] then
				Proxy.destroy(real)
			end
		end)
	end,
})

-- Data stores: in memory, with the JSON rules real ones enforce.
local stores = {}

local function checkStorable(value, path, issues, seen)
	local t = Proxy.typeof(value)
	if t == "nil" or t == "boolean" or t == "string" then
		return
	elseif t == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			table.insert(issues, `{path} is NaN or infinite`)
		end
	elseif t == "table" then
		if seen[value] then
			table.insert(issues, `{path} is cyclic`)
			return
		end
		seen[value] = true
		local hasArray, hasString = false, false
		for k, v in value do
			if type(k) == "number" then
				hasArray = true
			elseif type(k) == "string" then
				hasString = true
			else
				table.insert(issues, `{path} has a {Proxy.typeof(k)} key`)
			end
			checkStorable(v, `{path}.{tostring(k)}`, issues, seen)
		end
		if hasArray and hasString then
			table.insert(issues, `{path} mixes array entries and string keys`)
		end
	else
		table.insert(issues, `{path} is a {t}, which data stores can't save`)
	end
end

local function deepCopy(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in v do
		out[k] = deepCopy(x)
	end
	return out
end

local function dataStore(name)
	local s = stores[name]
	if s then
		return s
	end
	local data = {}
	local function check(key)
		if type(key) ~= "string" or #key == 0 or #key > 50 then
			error("DataStore key must be a non-empty string of at most 50 characters", 3)
		end
		if Engine.config.datastores == "fail" then
			error("502: API Services rejected request with error. HTTP 403 (Forbidden)", 3)
		end
		Sched.task.wait(0.05)
	end
	local function store(key, value)
		local issues = {}
		checkStorable(value, "value", issues, {})
		if #issues > 0 then
			Report.add("payload", Sched.context, `DataStore {name}/{key}: {table.concat(issues, "; ")}`, debug.traceback())
			error("Data store can't save this value: " .. issues[1], 3)
		end
		data[key] = deepCopy(value)
	end
	s = {
		GetAsync = function(_, key)
			check(key)
			return deepCopy(data[key])
		end,
		SetAsync = function(_, key, value)
			check(key)
			store(key, value)
		end,
		UpdateAsync = function(_, key, fn)
			check(key)
			local result = fn(deepCopy(data[key]))
			if result ~= nil then
				store(key, result)
			end
			return deepCopy(data[key])
		end,
		IncrementAsync = function(_, key, delta)
			check(key)
			data[key] = (data[key] or 0) + (delta or 1)
			return data[key]
		end,
		RemoveAsync = function(_, key)
			check(key)
			local old = data[key]
			data[key] = nil
			return old
		end,
		_data = data,
	}
	stores[name] = s
	return s
end
Engine.stores = stores

Proxy.methods("DataStoreService", {
	GetDataStore = function(_, name)
		if type(name) ~= "string" then
			error("GetDataStore expects a name", 2)
		end
		return dataStore(name)
	end,
	GetGlobalDataStore = function()
		return dataStore("__global")
	end,
	GetOrderedDataStore = function()
		error("[sim gap] ordered data stores are not emulated", 2)
	end,
	GetRequestBudgetForRequestType = function()
		return 60
	end,
})

-- Pathfinding: straight lines that follow the ground.
Proxy.methods("PathfindingService", {
	CreatePath = function()
		local path = { Status = Enum.PathStatus.NoPath }
		local waypoints = {}
		path.Blocked = Signal.new("Path.Blocked")
		path.Unblocked = Signal.new("Path.Unblocked")
		function path.ComputeAsync(self, from, to)
			checkVector(from, "start")
			checkVector(to, "finish")
			Sched.task.wait()
			waypoints = {}
			local delta = to - from
			local steps = math.max(1, math.ceil(delta.Magnitude / 8))
			for i = 1, steps do
				local p = from + delta * (i / steps)
				local hit = World.raycast(p + Vector3.new(0, 40, 0), Vector3.new(0, -120, 0), { respectCanCollide = true })
				if hit then
					p = Vector3.new(p.X, hit.Position.Y, p.Z)
				end
				table.insert(waypoints, { Position = p, Action = Enum.PathWaypointAction.Walk, Label = "" })
			end
			self.Status = Enum.PathStatus.Success
		end
		function path.GetWaypoints()
			return table.clone(waypoints)
		end
		function path.CheckOcclusionAsync()
			return -1
		end
		function path.Destroy() end
		return path
	end,
})

Proxy.methods("StarterGui", {
	SetCoreGuiEnabled = function(_, coreType, enabled)
		if nativeTypeof(coreType) ~= "EnumItem" or type(enabled) ~= "boolean" then
			error("SetCoreGuiEnabled(Enum.CoreGuiType, boolean) got bad arguments", 2)
		end
	end,
	GetCoreGuiEnabled = function()
		return true
	end,
	SetCore = function(_, name)
		local ctx = Sched.context
		if not ctx or ctx.kind ~= "client" then
			error("SetCore can only be called from the client", 2)
		end
		if Sched.now - ctx.startedAt < 0.5 then
			error(`SetCore: {name} has not been registered by the CoreScripts`, 2)
		end
	end,
	GetCore = function()
		return nil
	end,
})

Proxy.methods("SoundService", {
	PlayLocalSound = function(_, sound)
		if not (Proxy.isProxy(sound) and unwrap(sound):IsA("Sound")) then
			error("PlayLocalSound expects a Sound", 2)
		end
	end,
})

local soundState = {}
Proxy.methods("Sound", {
	Play = function(self)
		soundState[unwrap(self)] = true
	end,
	Stop = function(self)
		soundState[unwrap(self)] = nil
	end,
	Pause = function(self)
		soundState[unwrap(self)] = nil
	end,
	Resume = function(self)
		soundState[unwrap(self)] = true
	end,
})
Proxy.define("Sound", "IsPlaying", {
	get = function(_, real)
		return soundState[real] == true
	end,
})
Proxy.define("Sound", "TimeLength", constant(1))
Proxy.define("Sound", "IsLoaded", constant(true))
Proxy.events("Sound", { "Ended", "Played", "Paused", "Resumed", "Stopped", "Loaded", "DidLoop" })

Proxy.methods("ParticleEmitter", {
	Emit = function() end,
	Clear = function() end,
})

local guidCount = 0
Proxy.methods("HttpService", {
	GenerateGUID = function(_, curly)
		guidCount += 1
		local hex = string.format("%08x-0000-4000-8000-%012x", guidCount, guidCount * 7919)
		return if curly == false then hex else "{" .. hex .. "}"
	end,
	JSONEncode = function(_, v)
		return serde.encode("json", v)
	end,
	JSONDecode = function(_, s)
		return serde.decode("json", s)
	end,
	UrlEncode = function(_, s)
		return (s:gsub("[^%w%-_%.~]", function(c)
			return string.format("%%%02X", string.byte(c))
		end))
	end,
})

Proxy.methods("TextService", {
	GetTextSize = function(_, text, size)
		return Vector2.new(#tostring(text) * size * 0.55, size)
	end,
})

Proxy.events("Tool", { "Activated", "Deactivated", "Equipped", "Unequipped" })
Proxy.methods("Tool", {
	Activate = function(self)
		Proxy.fire(unwrap(self), "Activated")
	end,
	Deactivate = function(self)
		Proxy.fire(unwrap(self), "Deactivated")
	end,
})

--------------------------------------------------------------------------------
-- GUI
--------------------------------------------------------------------------------
local function guiRect(real)
	if real:IsA("LayerCollector") then
		return Vector2.zero, Engine.config.viewport
	end
	local parent = real.Parent
	local ppos, psize
	if parent and parent:IsA("GuiBase2d") then
		ppos, psize = guiRect(parent)
	else
		ppos, psize = Vector2.zero, Engine.config.viewport
	end
	local size = real.Size
	local sx = psize.X * size.X.Scale + size.X.Offset
	local sy = psize.Y * size.Y.Scale + size.Y.Offset
	local pos = real.Position
	local anchor = real.AnchorPoint
	local px = ppos.X + psize.X * pos.X.Scale + pos.X.Offset - anchor.X * sx
	local py = ppos.Y + psize.Y * pos.Y.Scale + pos.Y.Offset - anchor.Y * sy
	return Vector2.new(px, py), Vector2.new(sx, sy)
end
Engine.guiRect = guiRect

Proxy.define("GuiBase2d", "AbsoluteSize", {
	get = function(_, real)
		local _, s = guiRect(real)
		return s
	end,
})
Proxy.define("GuiBase2d", "AbsolutePosition", {
	get = function(_, real)
		return (guiRect(real))
	end,
})
Proxy.define("GuiBase2d", "AbsoluteRotation", constant(0))
for _, cls in { "TextLabel", "TextButton", "TextBox" } do
	Proxy.define(cls, "TextBounds", {
		get = function(_, real)
			return Vector2.new(#real.Text * real.TextSize * 0.55, real.TextSize)
		end,
	})
	Proxy.define(cls, "TextFits", constant(true))
end
Proxy.define("UIGridStyleLayout", "AbsoluteContentSize", constant(Vector2.zero))
Proxy.define("ScrollingFrame", "AbsoluteCanvasSize", constant(Vector2.zero))
Proxy.define("ScrollingFrame", "AbsoluteWindowSize", constant(Vector2.zero))

Proxy.events("GuiButton", { "Activated", "MouseButton1Click", "MouseButton1Down", "MouseButton1Up", "MouseButton2Click", "MouseButton2Down", "MouseButton2Up" })
Proxy.events("GuiObject", { "InputBegan", "InputEnded", "InputChanged", "MouseEnter", "MouseLeave", "MouseMoved", "MouseWheelForward", "MouseWheelBackward", "SelectionGained", "SelectionLost", "TouchTap" })
Proxy.events("TextBox", { "FocusLost", "Focused", "ReturnPressedFromOnScreenKeyboard" })
Proxy.methods("TextBox", {
	CaptureFocus = function() end,
	ReleaseFocus = function() end,
	IsFocused = function()
		return false
	end,
})
Proxy.methods("GuiObject", {
	TweenPosition = function(self, pos)
		self.Position = pos
		return true
	end,
	TweenSize = function(self, size)
		self.Size = size
		return true
	end,
	TweenSizeAndPosition = function(self, size, pos)
		self.Size = size
		self.Position = pos
		return true
	end,
})

-- Camera
Proxy.define("Camera", "ViewportSize", {
	get = function()
		return Engine.config.viewport
	end,
})

local function project(cam, pos)
	local rel = cam.CFrame:PointToObjectSpace(pos)
	local depth = -rel.Z
	local vp = Engine.config.viewport
	local tanHalf = math.tan(math.rad(cam.FieldOfView) / 2)
	local aspect = vp.X / vp.Y
	local x = rel.X / (math.max(math.abs(depth), 1e-6) * tanHalf * aspect)
	local y = rel.Y / (math.max(math.abs(depth), 1e-6) * tanHalf)
	local sx = (x + 1) / 2 * vp.X
	local sy = (1 - y) / 2 * vp.Y
	return Vector3.new(sx, sy, depth), depth > 0 and sx >= 0 and sx <= vp.X and sy >= 0 and sy <= vp.Y
end

local function unproject(cam, x, y, depth)
	local vp = Engine.config.viewport
	local tanHalf = math.tan(math.rad(cam.FieldOfView) / 2)
	local aspect = vp.X / vp.Y
	local nx = (x / vp.X) * 2 - 1
	local ny = 1 - (y / vp.Y) * 2
	local dir = cam.CFrame:VectorToWorldSpace(Vector3.new(nx * tanHalf * aspect, ny * tanHalf, -1)).Unit
	return RayLib.new(cam.CFrame.Position + dir * (depth or 0), dir)
end

Proxy.methods("Camera", {
	WorldToViewportPoint = function(self, pos)
		return project(unwrap(self), pos)
	end,
	WorldToScreenPoint = function(self, pos)
		local v, on = project(unwrap(self), pos)
		return Vector3.new(v.X, v.Y - 58, v.Z), on
	end,
	ViewportPointToRay = function(self, x, y, depth)
		return unproject(unwrap(self), x, y, depth)
	end,
	ScreenPointToRay = function(self, x, y, depth)
		return unproject(unwrap(self), x, y + 58, depth)
	end,
	GetPartsObscuringTarget = function()
		return {}
	end,
})

--------------------------------------------------------------------------------
-- Proximity prompts
--------------------------------------------------------------------------------
local prompts = {} -- ProximityPrompt -> true (only those inside the workspace)
Engine.prompts = prompts

Proxy.events("ProximityPrompt", { "Triggered", "TriggerEnded", "PromptShown", "PromptHidden", "PromptButtonHoldBegan", "PromptButtonHoldEnded" })
Proxy.events("ProximityPromptService", { "PromptShown", "PromptHidden", "PromptTriggered", "PromptTriggerEnded", "PromptButtonHoldBegan", "PromptButtonHoldEnded" })

local function promptPosition(prompt)
	local parent = prompt.Parent
	if not parent then
		return nil
	end
	if parent:IsA("BasePart") then
		return parent.CFrame.Position
	elseif parent:IsA("Attachment") then
		local pp = parent.Parent
		local base = if pp and pp:IsA("BasePart") then pp.CFrame else CFrame.identity
		return (base * parent.CFrame).Position
	elseif parent:IsA("Model") then
		return Proxy.pivotOf(parent).Position
	end
	return nil
end
Engine.promptPosition = promptPosition

local function onlyCtx(ctx)
	return function(c)
		return c == ctx
	end
end

local function triggerPrompt(ctx, hold)
	hold.triggered = true
	local p = wrap(ctx.player)
	Proxy.fire(hold.prompt, "Triggered", p)
	Proxy.fire(ppsReal, "PromptTriggered", wrap(hold.prompt), p)
end

local function endHold(ctx)
	local hold = ctx.prompts.hold
	if not hold then
		return
	end
	ctx.prompts.hold = nil
	local p = wrap(ctx.player)
	Proxy.fire(hold.prompt, "PromptButtonHoldEnded", p)
	Proxy.fire(ppsReal, "PromptButtonHoldEnded", wrap(hold.prompt), p)
	if hold.triggered then
		Proxy.fire(hold.prompt, "TriggerEnded", p)
		Proxy.fire(ppsReal, "PromptTriggerEnded", wrap(hold.prompt), p)
	end
end

local promptCache = {} -- prompt -> { pos, at }

-- Where a prompt is, re-read at most twice a second (loot doesn't move much).
local function cachedPromptPosition(prompt)
	local c = promptCache[prompt]
	if c and Sched.now - c.at < 0.5 then
		return c.pos
	end
	local pos = promptPosition(prompt)
	promptCache[prompt] = { pos = pos, at = Sched.now }
	return pos
end
Engine.cachedPromptPosition = cachedPromptPosition

local function updatePrompts(ctx)
	local character = ctx.player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local shown = {}
	local enabled = Proxy.get(ppsReal, "Enabled")
	if root and enabled ~= false then
		local rootPos = root.CFrame.Position
		local best = {}
		for prompt in prompts do
			if Proxy.destroyed[prompt] then
				prompts[prompt] = nil
				promptCache[prompt] = nil
				continue
			end
			local pos = cachedPromptPosition(prompt)
			if pos and (pos - rootPos).Magnitude <= 40 and prompt.Enabled then
				pos = promptPosition(prompt)
				if pos then
					local d = (pos - rootPos).Magnitude
					if d <= prompt.MaxActivationDistance then
						if prompt.Exclusivity == Enum.ProximityPromptExclusivity.AlwaysShow then
							shown[prompt] = d
						else
							local key = prompt.KeyboardKeyCode
							local b = best[key]
							if not b or d < b.d then
								best[key] = { prompt = prompt, d = d }
							end
						end
					end
				end
			end
		end
		for _, b in best do
			shown[b.prompt] = b.d
		end
	end
	local filter = onlyCtx(ctx)
	for prompt in ctx.prompts.shown do
		if shown[prompt] == nil then
			local s = Proxy.peekSignal(prompt, "PromptHidden")
			if s then
				s:FireWhere(filter)
			end
			Proxy.signal(ppsReal, "PromptHidden"):FireWhere(filter, wrap(prompt))
			if ctx.prompts.hold and ctx.prompts.hold.prompt == prompt then
				endHold(ctx)
			end
		end
	end
	for prompt in shown do
		if not ctx.prompts.shown[prompt] then
			local s = Proxy.peekSignal(prompt, "PromptShown")
			if s then
				s:FireWhere(filter, Enum.ProximityPromptInputType.Keyboard)
			end
			Proxy.signal(ppsReal, "PromptShown"):FireWhere(filter, wrap(prompt), Enum.ProximityPromptInputType.Keyboard)
		end
	end
	ctx.prompts.shown = shown
	local hold = ctx.prompts.hold
	if hold and not hold.triggered then
		if not ctx.input.keys[hold.key] then
			endHold(ctx)
		elseif Sched.now - hold.start >= hold.prompt.HoldDuration then
			triggerPrompt(ctx, hold)
		end
	end
end

local function promptKeyDown(ctx, key)
	if ctx.prompts.hold then
		return
	end
	local best, bestD = nil, math.huge
	for prompt, d in ctx.prompts.shown do
		if prompt.KeyboardKeyCode == key and d < bestD then
			best, bestD = prompt, d
		end
	end
	if not best then
		return
	end
	local hold = { prompt = best, start = Sched.now, triggered = false, key = key }
	ctx.prompts.hold = hold
	local p = wrap(ctx.player)
	Proxy.fire(best, "PromptButtonHoldBegan", p)
	Proxy.fire(ppsReal, "PromptButtonHoldBegan", wrap(best), p)
	if best.HoldDuration <= 0 then
		triggerPrompt(ctx, hold)
	end
end

Proxy.methods("ProximityPrompt", {
	InputHoldBegin = function(self)
		local ctx = Sched.context
		if ctx and ctx.kind == "client" then
			ctx.prompts.hold = { prompt = unwrap(self), start = Sched.now, triggered = false, key = unwrap(self).KeyboardKeyCode }
		end
	end,
	InputHoldEnd = function()
		local ctx = Sched.context
		if ctx and ctx.kind == "client" then
			endHold(ctx)
		end
	end,
})

--------------------------------------------------------------------------------
-- Humanoids
--------------------------------------------------------------------------------
local HS = Enum.HumanoidStateType
local humanoids = {} -- Humanoid -> state

local function hstate(real)
	local st = humanoids[real]
	if not st then
		st = {
			state = HS.Running,
			moveDir = Vector3.zero,
			relative = false,
			relCtx = nil,
			moveTo = nil,
			vy = 0,
			grounded = false,
			dead = false,
			jump = false,
			lastRun = -1,
			disabled = {},
			moveDirection = Vector3.zero,
			ext = Vector3.zero,
			lastVel = nil,
			tracks = {},
		}
		humanoids[real] = st
	end
	return st
end
Engine.hstate = hstate

local function setState(real, st, new)
	if st.state == new then
		return
	end
	local old = st.state
	st.state = new
	Proxy.fire(real, "StateChanged", old, new)
	if new == HS.Freefall then
		Proxy.fire(real, "FreeFalling", true)
	elseif new == HS.Jumping then
		Proxy.fire(real, "Jumping", true)
	elseif new == HS.PlatformStanding then
		Proxy.fire(real, "PlatformStanding", true)
	end
end

function Engine.checkDeath(real)
	local st = hstate(real)
	if st.dead then
		return
	end
	local ok, h = pcall(function()
		return real.Health
	end)
	if ok and h <= 0 then
		st.dead = true
		setState(real, st, HS.Dead)
		Proxy.fire(real, "Died")
		local model = real.Parent
		local breakJoints = Proxy.get(real, "BreakJointsOnDeath")
		if model and breakJoints ~= false then
			for _, d in model:GetDescendants() do
				if d:IsA("JointInstance") then
					Proxy.destroy(d)
				end
			end
		end
	end
end

function Engine.killHumanoid(real)
	pcall(function()
		real.Health = 0
	end)
	Engine.checkDeath(real)
end

Proxy.onCreate("Humanoid", function(real)
	real.Health = 100
	real.MaxHealth = 100
end)

Proxy.define("Humanoid", "Health", {
	get = function(_, real)
		local v, ok = Proxy.get(real, "Health")
		return if ok and v then v else 100
	end,
	set = function(_, real, v)
		if type(v) ~= "number" then
			error(`Unable to assign property Health. number expected, got {Proxy.typeof(v)}`, 3)
		end
		if v ~= v then
			Report.add("suspicious", Sched.context, `Humanoid.Health set to NaN on {real:GetFullName()}`, debug.traceback())
		end
		local max = real.MaxHealth
		local clamped = if v ~= v then v else math.clamp(v, 0, max)
		real.Health = clamped
		Proxy.fire(real, "HealthChanged", clamped)
		if clamped <= 0 then
			Engine.checkDeath(real)
		end
	end,
})
Proxy.define("Humanoid", "MaxHealth", {
	get = function(_, real)
		return real.MaxHealth
	end,
	set = function(_, real, v)
		real.MaxHealth = v
		local h, ok = Proxy.get(real, "Health")
		if ok and h and h > v then
			real.Health = v
		end
	end,
})
Proxy.define("Humanoid", "MoveDirection", {
	get = function(_, real)
		return hstate(real).moveDirection
	end,
})
Proxy.define("Humanoid", "FloorMaterial", {
	get = function(_, real)
		return if hstate(real).grounded then Enum.Material.Plastic else Enum.Material.Air
	end,
})
Proxy.define("Humanoid", "RootPart", {
	get = function(_, real)
		local model = real.Parent
		local root = model and model:FindFirstChild("HumanoidRootPart")
		return wrap(root)
	end,
})
Proxy.define("Humanoid", "Jump", {
	get = function(_, real)
		return hstate(real).jump
	end,
	set = function(_, real, v)
		hstate(real).jump = v == true
	end,
})
Proxy.define("Humanoid", "Sit", {
	get = function()
		return false
	end,
	set = function() end,
})
Proxy.define("Humanoid", "SeatPart", constant(nil))
Proxy.define("Humanoid", "WalkToPoint", {
	get = function(_, real)
		local mt = hstate(real).moveTo
		return if mt then mt.pos else Vector3.zero
	end,
})
Proxy.events("Humanoid", {
	"Died",
	"HealthChanged",
	"StateChanged",
	"Running",
	"Jumping",
	"FreeFalling",
	"MoveToFinished",
	"Seated",
	"Climbing",
	"GettingUp",
	"FallingDown",
	"PlatformStanding",
	"Strafing",
	"Swimming",
	"Touched",
	"AnimationPlayed",
	"StateEnabledChanged",
})

local function newTrack(anim)
	local track = {
		Animation = wrap(anim),
		IsPlaying = false,
		Looped = false,
		Priority = Enum.AnimationPriority.Core,
		Speed = 1,
		WeightCurrent = 0,
		WeightTarget = 1,
		TimePosition = 0,
		Length = 1,
		Name = anim.Name,
	}
	track.Stopped = Signal.new("AnimationTrack.Stopped")
	track.Ended = Signal.new("AnimationTrack.Ended")
	track.DidLoop = Signal.new("AnimationTrack.DidLoop")
	track.KeyframeReached = Signal.new("AnimationTrack.KeyframeReached")
	function track.Play(self, _fade, _weight, speed)
		self.IsPlaying = true
		if speed then
			self.Speed = speed
		end
	end
	function track.Stop(self)
		if self.IsPlaying then
			self.IsPlaying = false
			self.Stopped:Fire()
		end
	end
	function track.AdjustSpeed(self, s)
		self.Speed = s
	end
	function track.AdjustWeight() end
	function track.GetMarkerReachedSignal()
		return Signal.new("Marker")
	end
	function track.GetTimeOfKeyframe()
		return 0
	end
	function track.Destroy(self)
		self:Stop()
	end
	return track
end

local function loadAnimation(owner, anim)
	local a = unwrap(anim)
	if not Proxy.isProxy(anim) or not a:IsA("Animation") then
		error("LoadAnimation: Unable to cast value to Object (an Animation is required)", 3)
	end
	if not owner:IsDescendantOf(gameReal) then
		Report.add("suspicious", Sched.context, `LoadAnimation on {owner:GetFullName()} before it is in the game; Roblox refuses this`, debug.traceback())
		error(`LoadAnimation requires the Animator object ({owner:GetFullName()}) to be a descendant of the game object`, 3)
	end
	if a.AnimationId == "" then
		Report.add("suspicious", Sched.context, "LoadAnimation with an empty AnimationId", debug.traceback())
	end
	local track = newTrack(a)
	table.insert(hstate(owner:IsA("Humanoid") and owner or (owner.Parent or owner)).tracks, track)
	return track
end

local function playingTracks(owner)
	local out = {}
	for _, t in hstate(owner).tracks do
		if t.IsPlaying then
			table.insert(out, t)
		end
	end
	return out
end

Proxy.methods("Animator", {
	LoadAnimation = function(self, anim)
		return loadAnimation(unwrap(self), anim)
	end,
	GetPlayingAnimationTracks = function(self)
		local real = unwrap(self)
		return if real.Parent then playingTracks(real.Parent) else {}
	end,
})

Proxy.methods("Humanoid", {
	TakeDamage = function(self, amount)
		local real = unwrap(self)
		local model = real.Parent
		if model and model:FindFirstChildOfClass("ForceField") then
			return
		end
		self.Health = self.Health - amount
	end,
	Move = function(self, dir, relative)
		checkVector(dir, "moveDirection")
		local st = hstate(unwrap(self))
		st.moveDir = dir
		st.relative = relative == true
		st.relCtx = Sched.context
		st.moveTo = nil
	end,
	MoveTo = function(self, pos, part)
		checkVector(pos, "location")
		local st = hstate(unwrap(self))
		st.moveTo = { pos = pos, part = unwrap(part), started = Sched.now }
		st.moveDir = Vector3.zero
	end,
	ChangeState = function(self, state)
		local real = unwrap(self)
		local st = hstate(real)
		if state == HS.Jumping then
			st.jump = true
		elseif state == HS.Dead then
			Engine.killHumanoid(real)
		else
			if state == HS.Freefall then
				st.grounded = false
			end
			setState(real, st, state)
		end
	end,
	GetState = function(self)
		return hstate(unwrap(self)).state
	end,
	SetStateEnabled = function(self, state, enabled)
		hstate(unwrap(self)).disabled[state] = enabled == false or nil
	end,
	GetStateEnabled = function(self, state)
		return not hstate(unwrap(self)).disabled[state]
	end,
	LoadAnimation = function(self, anim)
		return loadAnimation(unwrap(self), anim)
	end,
	GetPlayingAnimationTracks = function(self)
		return playingTracks(unwrap(self))
	end,
	EquipTool = function(self, tool)
		local real = unwrap(self)
		if real.Parent then
			tool.Parent = wrap(real.Parent)
		end
	end,
	UnequipTools = function(self)
		local real = unwrap(self)
		local model = real.Parent
		if not model then
			return
		end
		for _, p in playersReal:GetChildren() do
			if p:IsA("Player") and p.Character == model then
				local backpack = p:FindFirstChildOfClass("Backpack")
				for _, c in model:GetChildren() do
					if c:IsA("Tool") then
						Proxy.setParent(c, backpack)
					end
				end
			end
		end
	end,
	GetAccessories = function()
		return {}
	end,
	AddAccessory = function() end,
	RemoveAccessories = function() end,
	BuildRigFromAttachments = function() end,
	ApplyDescription = function(self, desc)
		if not (Proxy.isProxy(desc) and unwrap(desc):IsA("HumanoidDescription")) then
			error("ApplyDescription expects a HumanoidDescription", 2)
		end
		Engine.applyDescription(unwrap(self), unwrap(desc))
	end,
	ApplyDescriptionAsync = function(self, desc)
		Sched.task.wait()
		return self:ApplyDescription(desc)
	end,
	GetAppliedDescription = function()
		return Proxy.new("HumanoidDescription")
	end,
})

--------------------------------------------------------------------------------
-- Parts
--------------------------------------------------------------------------------
local loose = {} -- unanchored free parts the game threw (grenades)
local touchParts = {}
local chars = {} -- character model -> record

local function inCharacter(real)
	local a = real.Parent
	while a do
		if chars[a] then
			return chars[a]
		end
		a = a.Parent
	end
	return nil
end

local function velocitySet(_, real, v)
	if nativeTypeof(v) ~= "Vector3" then
		error(`Unable to assign property AssemblyLinearVelocity. Vector3 expected, got {Proxy.typeof(v)}`, 3)
	end
	real.AssemblyLinearVelocity = v
	if not real.Anchored and not inCharacter(real) then
		loose[real] = loose[real] or { rest = 0 }
	end
end
Proxy.define("BasePart", "AssemblyLinearVelocity", { set = velocitySet })
Proxy.define("BasePart", "Velocity", { set = velocitySet })

Proxy.define("BasePart", "Touched", {
	get = function(_, real)
		touchParts[real] = touchParts[real] or { touching = {} }
		return Proxy.signal(real, "Touched")
	end,
})
Proxy.events("BasePart", { "TouchEnded" })

local function networkCheck(real, what)
	if not isServer(Sched.context) then
		error(`{what} can only be called from the server`, 3)
	end
	if not real:IsDescendantOf(workspaceReal) then
		error(`Can only call Network Ownership API on a part that is descendent of Workspace ({real:GetFullName()})`, 3)
	end
	if real.Anchored then
		error(`Network Ownership API cannot be called on Anchored parts or parts welded to Anchored parts ({real:GetFullName()})`, 3)
	end
end

Proxy.methods("BasePart", {
	SetNetworkOwner = function(self, player)
		networkCheck(unwrap(self), "SetNetworkOwner")
		if player ~= nil and not (Proxy.isProxy(player) and unwrap(player):IsA("Player")) then
			error("SetNetworkOwner expects a Player or nil", 2)
		end
	end,
	SetNetworkOwnershipAuto = function(self)
		networkCheck(unwrap(self), "SetNetworkOwnershipAuto")
	end,
	GetNetworkOwner = function()
		return nil
	end,
	CanSetNetworkOwnership = function(self)
		local real = unwrap(self)
		if real.Anchored then
			return false, "Cannot change the network ownership of an anchored part"
		end
		return true, nil
	end,
	ApplyImpulse = function(self, impulse)
		checkVector(impulse, "impulse")
		local real = unwrap(self)
		local s = real.Size
		local mass = math.max(s.X * s.Y * s.Z * 0.7, 0.1)
		local v, ok = Proxy.get(real, "AssemblyLinearVelocity")
		velocitySet(nil, real, (if ok and v then v else Vector3.zero) + impulse / mass)
	end,
	ApplyAngularImpulse = function() end,
	GetMass = function(self)
		local s = unwrap(self).Size
		return s.X * s.Y * s.Z * 0.7
	end,
	GetTouchingParts = function()
		return {}
	end,
	GetConnectedParts = function(self)
		return { self }
	end,
	GetJoints = function()
		return {}
	end,
	BreakJoints = function() end,
	GetVelocityAtPosition = function(self)
		return self.AssemblyLinearVelocity
	end,
	IsGrounded = function(self)
		return unwrap(self).Anchored
	end,
	Resize = function()
		return false
	end,
})

--------------------------------------------------------------------------------
-- Characters
--------------------------------------------------------------------------------
local R15 = {
	-- name, size, offset from the root, color key, joint parent, joint name
	{ "LowerTorso", Vector3.new(2, 0.4, 1), Vector3.new(0, -0.8, 0), "torso", "HumanoidRootPart", "Root" },
	{ "UpperTorso", Vector3.new(2, 1.6, 1), Vector3.new(0, 0.2, 0), "torso", "LowerTorso", "Waist" },
	{ "Head", Vector3.new(1.2, 1.2, 1.2), Vector3.new(0, 1.6, 0), "head", "UpperTorso", "Neck" },
	{ "LeftUpperArm", Vector3.new(1, 1.1, 1), Vector3.new(-1.5, 0.45, 0), "leftArm", "UpperTorso", "LeftShoulder" },
	{ "LeftLowerArm", Vector3.new(1, 0.8, 1), Vector3.new(-1.5, -0.5, 0), "leftArm", "LeftUpperArm", "LeftElbow" },
	{ "LeftHand", Vector3.new(1, 0.3, 1), Vector3.new(-1.5, -1.05, 0), "leftArm", "LeftLowerArm", "LeftWrist" },
	{ "RightUpperArm", Vector3.new(1, 1.1, 1), Vector3.new(1.5, 0.45, 0), "rightArm", "UpperTorso", "RightShoulder" },
	{ "RightLowerArm", Vector3.new(1, 0.8, 1), Vector3.new(1.5, -0.5, 0), "rightArm", "RightUpperArm", "RightElbow" },
	{ "RightHand", Vector3.new(1, 0.3, 1), Vector3.new(1.5, -1.05, 0), "rightArm", "RightLowerArm", "RightWrist" },
	{ "LeftUpperLeg", Vector3.new(1, 1, 1), Vector3.new(-0.5, -1.5, 0), "leftLeg", "LowerTorso", "LeftHip" },
	{ "LeftLowerLeg", Vector3.new(1, 0.7, 1), Vector3.new(-0.5, -2.35, 0), "leftLeg", "LeftUpperLeg", "LeftKnee" },
	{ "LeftFoot", Vector3.new(1, 0.3, 1), Vector3.new(-0.5, -2.85, 0), "leftLeg", "LeftLowerLeg", "LeftAnkle" },
	{ "RightUpperLeg", Vector3.new(1, 1, 1), Vector3.new(0.5, -1.5, 0), "rightLeg", "LowerTorso", "RightHip" },
	{ "RightLowerLeg", Vector3.new(1, 0.7, 1), Vector3.new(0.5, -2.35, 0), "rightLeg", "RightUpperLeg", "RightKnee" },
	{ "RightFoot", Vector3.new(1, 0.3, 1), Vector3.new(0.5, -2.85, 0), "rightLeg", "RightLowerLeg", "RightAnkle" },
}

local function newReal(cls)
	local r = RInstance.new(cls)
	Proxy.createdIn[r] = Sched.context
	Proxy.initialize(r)
	return r
end

-- A rough version of Roblox's body scaling: longer, thinner limbs as
-- BodyTypeScale goes up. Enough to notice code that assumes one body size.
local function bodyBuild(desc)
	local function read(prop, default)
		if desc then
			local v, ok = Proxy.get(desc, prop)
			if ok and type(v) == "number" then
				return v
			end
		end
		return default
	end
	local function mix(a, b, t)
		return a + (b - a) * t
	end
	local slender = math.clamp(read("BodyTypeScale", 0.3), 0, 1)
	local narrow = math.clamp(read("ProportionScale", 1), 0, 1)
	local height, width = read("HeightScale", 1), read("WidthScale", 1)
	local b = {
		torso = height * mix(1, 1.15, slender),
		leg = height * mix(1, 1.35, slender),
		arm = height * mix(1, 1.2, slender),
		head = read("HeadScale", 1) * mix(1, 0.95, slender),
		torsoWidth = width * mix(1, 0.85, slender) * (1 - 0.1 * slender * narrow),
		limbWidth = width * mix(1, 0.8, slender),
		depth = read("DepthScale", 1) * mix(1, 0.9, slender),
	}
	function b.place(kind, size, offset)
		if kind == "head" then
			return size * b.head, Vector3.new(0, b.torso + size.Y * b.head / 2, 0)
		elseif kind == "torso" then
			return Vector3.new(size.X * b.torsoWidth, size.Y * b.torso, size.Z * b.depth), offset * b.torso
		elseif kind == "leftArm" or kind == "rightArm" then
			local side = math.sign(offset.X)
			return Vector3.new(size.X * b.limbWidth, size.Y * b.arm, size.Z * b.depth),
				Vector3.new(side * (b.torsoWidth + b.limbWidth / 2), b.torso - (1 - offset.Y) * b.arm, 0)
		end
		return Vector3.new(size.X * b.limbWidth, size.Y * b.leg, size.Z * b.depth),
			Vector3.new(offset.X * b.torsoWidth, -b.torso + (offset.Y + 1) * b.leg, 0)
	end
	return b
end

function Engine.buildRig(desc)
	local colors = {
		head = Color3.fromRGB(234, 184, 146),
		torso = Color3.fromRGB(70, 90, 120),
		leftArm = Color3.fromRGB(234, 184, 146),
		rightArm = Color3.fromRGB(234, 184, 146),
		leftLeg = Color3.fromRGB(45, 48, 56),
		rightLeg = Color3.fromRGB(45, 48, 56),
	}
	if desc then
		local function read(prop, key)
			local v, ok = Proxy.get(desc, prop)
			if ok and nativeTypeof(v) == "Color3" then
				colors[key] = v
			end
		end
		read("HeadColor", "head")
		read("TorsoColor", "torso")
		read("LeftArmColor", "leftArm")
		read("RightArmColor", "rightArm")
		read("LeftLegColor", "leftLeg")
		read("RightLegColor", "rightLeg")
	end
	local build = bodyBuild(desc)
	local model = newReal("Model")
	model.Name = "Rig"
	local parts = {}
	local root = newReal("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(2 * build.torsoWidth, 2 * build.torso, build.depth)
	root.Transparency = 1
	root.CFrame = CFrame.new()
	root.Parent = model
	parts.HumanoidRootPart = root
	for _, spec in R15 do
		local p = newReal("MeshPart")
		p.Name = spec[1]
		local size, offset = build.place(spec[4], spec[2], spec[3])
		p.Size = size
		p.CFrame = CFrame.new(offset)
		p.Color = colors[spec[4]]
		p.Parent = model
		parts[spec[1]] = p
	end
	for _, spec in R15 do
		local part1 = parts[spec[1]]
		local part0 = parts[spec[5]]
		local mid = (part0.CFrame.Position + part1.CFrame.Position) / 2
		local joint = CFrame.new(mid)
		if Engine.config.newJoints then
			local function rigAttachment(part)
				local a = newReal("Attachment")
				a.Name = spec[6] .. "RigAttachment"
				a.CFrame = part.CFrame:Inverse() * joint
				a.Parent = part
				return a
			end
			local a0, a1 = rigAttachment(part0), rigAttachment(part1)
			local c = newReal("AnimationConstraint")
			c.Name = spec[6]
			c.Attachment0 = a0
			c.Attachment1 = a1
			c.IsKinematic = true
			c.Parent = part1
			if spec[6] ~= "Root" then
				local socket = newReal("BallSocketConstraint")
				socket.Name = spec[6] .. "BallSocket"
				socket.Attachment0 = a0
				socket.Attachment1 = a1
				socket.LimitsEnabled = true
				socket.TwistLimitsEnabled = true
				socket.Parent = part1
			end
			continue
		end
		local m = newReal("Motor6D")
		m.Name = spec[6]
		m.Part0 = part0
		m.Part1 = part1
		m.C0 = part0.CFrame:Inverse() * joint
		m.C1 = part1.CFrame:Inverse() * joint
		m.Transform = CFrame.identity
		m.Parent = part1
	end
	local grip = newReal("Attachment")
	grip.Name = "RightGripAttachment"
	grip.CFrame = CFrame.new(0, -0.15, 0) * CFrame.Angles(math.rad(-90), 0, 0)
	grip.Parent = parts.RightHand
	local leftGrip = newReal("Attachment")
	leftGrip.Name = "LeftGripAttachment"
	leftGrip.CFrame = CFrame.new(0, -0.15, 0) * CFrame.Angles(math.rad(-90), 0, 0)
	leftGrip.Parent = parts.LeftHand
	local rootAttachment = newReal("Attachment")
	rootAttachment.Name = "RootAttachment"
	rootAttachment.Parent = root
	local humanoid = newReal("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R15
	humanoid.HipHeight = 2 * build.leg
	humanoid.Parent = model
	-- what a fresh avatar always comes with
	local face = newReal("Decal")
	face.Name = "face"
	face.Parent = parts.Head
	newReal("BodyColors").Parent = model
	newReal("Animator").Parent = humanoid
	model.PrimaryPart = root
	return model
end

Proxy.methods("Players", {
	GetPlayers = function()
		local out = {}
		for _, c in playersReal:GetChildren() do
			if c:IsA("Player") then
				table.insert(out, wrap(c))
			end
		end
		return out
	end,
	GetPlayerFromCharacter = function(_, character)
		local real = unwrap(character)
		if real == nil then
			return nil
		end
		for _, c in playersReal:GetChildren() do
			if c:IsA("Player") and c.Character == real then
				return wrap(c)
			end
		end
		return nil
	end,
	GetPlayerByUserId = function(_, id)
		for _, c in playersReal:GetChildren() do
			if c:IsA("Player") and c.UserId == id then
				return wrap(c)
			end
		end
		return nil
	end,
	CreateHumanoidModelFromDescription = function(_, desc, rigType)
		if not (Proxy.isProxy(desc) and unwrap(desc):IsA("HumanoidDescription")) then
			error("CreateHumanoidModelFromDescription expects a HumanoidDescription", 2)
		end
		if rigType ~= Enum.HumanoidRigType.R15 then
			error("[sim gap] only R15 rigs are emulated", 2)
		end
		return wrap(Engine.buildRig(unwrap(desc)))
	end,
	CreateHumanoidModelFromDescriptionAsync = function(self, desc, rigType)
		Sched.task.wait()
		return self:CreateHumanoidModelFromDescription(desc, rigType)
	end,
	GetHumanoidDescriptionFromUserId = function()
		return Proxy.new("HumanoidDescription")
	end,
	GetHumanoidDescriptionFromUserIdAsync = function()
		Sched.task.wait()
		return Proxy.new("HumanoidDescription")
	end,
})
Proxy.events("Players", { "PlayerAdded", "PlayerRemoving", "PlayerMembershipChanged" })
Proxy.define("Players", "LocalPlayer", {
	get = function()
		local ctx = Sched.context
		if ctx and ctx.kind == "client" then
			return wrap(ctx.player)
		end
		return nil
	end,
})

-- AnimationConstraint keeps Motor6D's wiring as read-only aliases.
for alias, side in { C0 = "Attachment0", C1 = "Attachment1", Part0 = "Attachment0", Part1 = "Attachment1" } do
	Proxy.define("AnimationConstraint", alias, {
		get = function(_, real)
			local a = real[side]
			if alias == "C0" or alias == "C1" then
				return if a then a.CFrame else CFrame.identity
			end
			return if a and a.Parent then wrap(a.Parent) else nil
		end,
		set = function()
			error(`Unable to assign property {alias}. Property is read only`, 3)
		end,
	})
end

local function checkDescription(desc, method)
	if not (Proxy.isProxy(desc) and unwrap(desc):IsA("HumanoidDescription")) then
		error(`{method} expects a HumanoidDescription`, 3)
	end
	return unwrap(desc)
end

-- Same Humanoid and root part, new limbs: that is what changes on a living
-- character when a description with another body is applied.
function Engine.applyDescription(hum, desc)
	local model = hum.Parent
	local root = model and model:FindFirstChild("HumanoidRootPart")
	if not root or not model:IsDescendantOf(gameReal) then
		error("Humanoid::ApplyDescription() DataModel was not available", 3)
	end
	local fresh = Engine.buildRig(desc)
	local freshRoot = fresh.HumanoidRootPart
	Proxy.pivotTo(fresh, root.CFrame)
	root.Size = freshRoot.Size
	hum.HipHeight = fresh:FindFirstChildOfClass("Humanoid").HipHeight
	for _, a in freshRoot:GetChildren() do
		local old = root:FindFirstChild(a.Name)
		if old then
			Proxy.destroy(old)
		end
		Proxy.setParent(a, root)
	end
	for _, spec in R15 do
		local old = model:FindFirstChild(spec[1])
		if old then
			Proxy.destroy(old)
		end
		Proxy.setParent(fresh[spec[1]], model)
	end
	local rootJoint = model.LowerTorso:FindFirstChild("Root")
	if rootJoint and rootJoint:IsA("Motor6D") then
		rootJoint.Part0 = root
	end
	Proxy.destroy(fresh)
	local rec = chars[model]
	if rec then
		rec.dirty = true
	end
end

function Engine.loadCharacter(playerReal, desc)
	if not isServer(Sched.context) then
		error("LoadCharacter can only be called by the backend server", 3)
	end
	if not playerReal.Parent then
		error("LoadCharacter can only be called when the Player is in the world", 3)
	end
	local old = playerReal.Character
	if old then
		Proxy.fire(playerReal, "CharacterRemoving", wrap(old))
		Proxy.destroy(old)
	end
	local model = Engine.buildRig(desc)
	model.Name = playerReal.Name
	local hum = model:FindFirstChildOfClass("Humanoid")
	local sp = gameReal:GetService("StarterPlayer")
	for from, to in { CharacterWalkSpeed = "WalkSpeed", CharacterJumpHeight = "JumpHeight", CharacterJumpPower = "JumpPower", CharacterUseJumpPower = "UseJumpPower", CharacterMaxSlopeAngle = "MaxSlopeAngle" } do
		local v, ok = Proxy.get(sp, from)
		if ok and v ~= nil then
			pcall(function()
				hum[to] = v
			end)
		end
	end
	local scripts = sp:FindFirstChildOfClass("StarterCharacterScripts")
	if scripts then
		for _, s in scripts:GetChildren() do
			local c = s:Clone()
			Proxy.createdIn[c] = SERVER
			c.Parent = model
			mapSources(s, c)
		end
	end
	Proxy.pivotTo(model, CFrame.new(0, 120, 0))
	Proxy.setParent(model, workspaceReal)
	playerReal.Character = model
	Proxy.fire(playerReal, "CharacterAdded", wrap(model))
	Proxy.fire(playerReal, "CharacterAppearanceLoaded", wrap(model))
	Sched.task.wait()
end

Proxy.methods("Player", {
	LoadCharacter = function(self)
		Engine.loadCharacter(unwrap(self))
	end,
	LoadCharacterAsync = function(self)
		Engine.loadCharacter(unwrap(self))
	end,
	LoadCharacterWithHumanoidDescription = function(self, desc)
		Engine.loadCharacter(unwrap(self), checkDescription(desc, "LoadCharacterWithHumanoidDescription"))
	end,
	LoadCharacterWithHumanoidDescriptionAsync = function(self, desc)
		Engine.loadCharacter(unwrap(self), checkDescription(desc, "LoadCharacterWithHumanoidDescriptionAsync"))
	end,
	Kick = function(self, message)
		local real = unwrap(self)
		Report.mark(`{real.Name} was kicked: {tostring(message)}`)
		Engine.after(0, function()
			Engine.removePlayer(real)
		end)
	end,
	GetNetworkPing = function()
		return Engine.config.latency
	end,
	IsFriendsWith = function()
		return false
	end,
	GetRankInGroup = function()
		return 0
	end,
	GetRoleInGroup = function()
		return "Guest"
	end,
	IsInGroup = function()
		return false
	end,
	GetJoinData = function()
		return {}
	end,
	HasAppearanceLoaded = function()
		return true
	end,
	DistanceFromCharacter = function(self, pos)
		local c = unwrap(self).Character
		local root = c and c:FindFirstChild("HumanoidRootPart")
		return if root then (root.CFrame.Position - pos).Magnitude else 0
	end,
	GetMouse = function()
		error("[sim gap] Player:GetMouse is not emulated", 2)
	end,
})
Proxy.events("Player", { "CharacterAdded", "CharacterRemoving", "CharacterAppearanceLoaded", "Chatted", "Idled", "OnTeleport" })

local function ownerContext(model)
	for player, ctx in clients do
		if player.Character == model then
			return ctx
		end
	end
	return SERVER
end

local function rebuildLimbs(rec)
	rec.limbs = {}
	local rootCF = rec.root.CFrame
	local rootInv = rootCF:Inverse()
	local handOffset = nil
	local hand = rec.model:FindFirstChild("RightHand") or rec.model:FindFirstChild("Right Arm")
	for _, d in rec.model:GetDescendants() do
		if d:IsA("BasePart") and d ~= rec.root and not d:FindFirstAncestorOfClass("Tool") then
			if not d.CanQuery and not d.CanCollide then
				-- worn gear: nothing can hit it, so it isn't moved every step.
				-- Its place on the body is noted once, while it is still right.
				rec.worn[d] = rec.worn[d] or rootInv * d.CFrame
				continue
			end
			local off = rootInv * d.CFrame
			table.insert(rec.limbs, { part = d, offset = off })
			if d == hand then
				handOffset = off
			end
		end
	end
	for _, tool in rec.model:GetChildren() do
		if tool:IsA("Tool") then
			local handle = tool:FindFirstChild("Handle")
			if handle and handle:IsA("BasePart") and handOffset then
				local gripAtt = hand:FindFirstChild("RightGripAttachment")
				local gripCF = if gripAtt then gripAtt.CFrame else CFrame.new(0, -1, 0)
				local toolGrip, ok = Proxy.get(tool, "Grip")
				local handleOffset = handOffset * gripCF * (if ok and toolGrip then toolGrip else CFrame.identity):Inverse()
				local handleInv = handle.CFrame:Inverse()
				for _, d in tool:GetDescendants() do
					if d:IsA("BasePart") then
						table.insert(rec.limbs, { part = d, offset = handleOffset * (handleInv * d.CFrame) })
					end
				end
			end
		end
	end
	for _, l in rec.limbs do
		World.follow(l.part, rec.root, l.offset)
	end
end

local function syncLimbs(rec)
	local rootCF = rec.root.CFrame
	if rec.syncedAt and rec.syncedAt == rootCF and not rec.dirtyLimbs then
		return
	end
	rec.syncedAt = rootCF
	for _, l in rec.limbs do
		if not Proxy.destroyed[l.part] then
			l.part.CFrame = rootCF * l.offset
		end
	end
end

-- Puts worn gear where it belongs, for whoever wants to look at it.
function Engine.syncWorn(model)
	local rec = chars[model]
	if rec then
		if rec.dirty then
			rec.dirty = false
			rebuildLimbs(rec)
		end
		syncLimbs(rec)
		for part, offset in rec.worn do
			if Proxy.destroyed[part] then
				rec.worn[part] = nil
			else
				part.CFrame = rec.root.CFrame * offset
			end
		end
	end
end

function Engine.track(model)
	if chars[model] then
		return
	end
	local hum = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if not hum or not root or not root:IsA("BasePart") then
		return
	end
	local rec = { model = model, hum = hum, root = root, dirty = true, worn = {} }
	rec.params = { set = { [model] = true }, include = false, respectCanCollide = true, context = ownerContext(model) }
	chars[model] = rec
end
Engine.chars = chars

local function untrackWithin(real)
	for model in chars do
		if model == real or model:IsDescendantOf(real) then
			chars[model] = nil
		end
	end
end

local function desiredDirection(rec, st, pos)
	local mt = st.moveTo
	if mt then
		local target = mt.pos
		if mt.part and not Proxy.destroyed[mt.part] then
			target = mt.part.CFrame.Position + mt.pos
		end
		local to = Vector3.new(target.X - pos.X, 0, target.Z - pos.Z)
		if to.Magnitude < 1.2 then
			st.moveTo = nil
			Proxy.fire(rec.hum, "MoveToFinished", true)
			return Vector3.zero
		end
		if Sched.now - mt.started > 8 then
			st.moveTo = nil
			Proxy.fire(rec.hum, "MoveToFinished", false)
			return Vector3.zero
		end
		return to.Unit
	end
	local d = st.moveDir
	if d.Magnitude < 1e-3 then
		return Vector3.zero
	end
	if st.relative and st.relCtx and st.relCtx.camera then
		local cam = st.relCtx.camera.CFrame
		local look = Vector3.new(cam.LookVector.X, 0, cam.LookVector.Z)
		local right = Vector3.new(cam.RightVector.X, 0, cam.RightVector.Z)
		look = if look.Magnitude > 1e-3 then look.Unit else Vector3.new(0, 0, -1)
		right = if right.Magnitude > 1e-3 then right.Unit else Vector3.new(1, 0, 0)
		d = right * d.X - look * d.Z
	else
		d = Vector3.new(d.X, 0, d.Z)
	end
	if d.Magnitude > 1 then
		d = d.Unit
	end
	return d
end

local function stepCharacter(rec, dt)
	local hum, root = rec.hum, rec.root
	if Proxy.destroyed[root] or Proxy.destroyed[hum] or not root:IsDescendantOf(workspaceReal) or hum.Parent ~= rec.model then
		chars[rec.model] = nil
		return
	end
	if rec.dirty then
		rec.dirty = false
		rebuildLimbs(rec)
		rec.params.context = ownerContext(rec.model)
	end
	local st = hstate(hum)
	if st.dead or root.Anchored then
		st.lastVel = nil
		syncLimbs(rec)
		return
	end
	local g = workspaceReal.Gravity
	local cf = root.CFrame
	local pos = cf.Position
	local halfY = root.Size.Y / 2
	local hip = hum.HipHeight
	local params = rec.params
	local newPos, newRot = pos, cf.Rotation
	local vel = (Proxy.get(root, "AssemblyLinearVelocity")) or Vector3.zero
	local platform = Proxy.get(hum, "PlatformStand") == true or st.state == HS.Physics

	if platform then
		vel += Vector3.new(0, -g * dt, 0)
		local step = vel * dt
		newPos = pos + step
		if step.Y < 0 then
			local hit = World.raycast(pos, Vector3.new(step.X, step.Y - halfY, step.Z), params)
			if hit then
				newPos = Vector3.new(newPos.X, hit.Position.Y + halfY, newPos.Z)
				vel = Vector3.new(vel.X * 0.8, 0, vel.Z * 0.8)
				st.grounded = true
			else
				st.grounded = false
			end
		end
		root.AssemblyLinearVelocity = vel
		st.lastVel = nil
	else
		-- velocity the game set since our last write counts as an impulse
		if st.lastVel and (vel - st.lastVel).Magnitude > 1 then
			local imp = vel - st.lastVel
			st.ext += Vector3.new(imp.X, 0, imp.Z)
			if imp.Y > 1 then
				st.vy = vel.Y
				st.grounded = false
				setState(hum, st, HS.Freefall)
			end
		end
		local dir = desiredDirection(rec, st, pos)
		local speed = hum.WalkSpeed
		local horiz = Vector3.new(dir.X, 0, dir.Z) * speed + st.ext
		st.ext *= if st.grounded then math.max(0, 1 - 6 * dt) else math.max(0, 1 - 0.4 * dt)
		if horiz.Magnitude > 1e-3 then
			local reach = horiz.Magnitude * dt + 1.2
			local hit = World.raycast(pos, horiz.Unit * reach, params)
			if hit and math.abs(hit.Normal.Y) < 0.65 then
				local probe = World.raycast(hit.Position + horiz.Unit * 0.6 + Vector3.new(0, 4, 0), Vector3.new(0, -8, 0), params)
				local feet = pos.Y - halfY - hip
				if not (probe and probe.Position.Y - feet <= 2.6) then
					local n = Vector3.new(hit.Normal.X, 0, hit.Normal.Z)
					if n.Magnitude > 1e-3 then
						n = n.Unit
						horiz -= n * horiz:Dot(n)
						st.ext -= n * st.ext:Dot(n)
					end
				end
			end
		end
		if st.jump then
			st.jump = false
			if st.grounded and not st.disabled[HS.Jumping] then
				local useJumpPower = Proxy.get(hum, "UseJumpPower")
				local h = if useJumpPower then (hum.JumpPower ^ 2) / (2 * g) else hum.JumpHeight
				st.vy = math.sqrt(2 * g * math.max(h, 0))
				st.grounded = false
				setState(hum, st, HS.Jumping)
			end
		end
		newPos = pos + horiz * dt
		if st.grounded then
			local hit = World.raycast(newPos + Vector3.new(0, 2, 0), Vector3.new(0, -(2 + halfY + hip + 3), 0), params)
			if hit then
				local y = hit.Position.Y + hip + halfY
				if y - pos.Y > 3 then
					newPos = pos
				else
					newPos = Vector3.new(newPos.X, y, newPos.Z)
				end
				if st.state ~= HS.Running and st.state ~= HS.RunningNoPhysics then
					setState(hum, st, HS.Running)
				end
			else
				st.grounded = false
				st.vy = 0
				setState(hum, st, HS.Freefall)
			end
		else
			st.vy -= g * dt
			newPos += Vector3.new(0, st.vy * dt, 0)
			if st.state == HS.Jumping and st.vy < 0 then
				setState(hum, st, HS.Freefall)
			end
			if st.vy <= 0 then
				local drop = newPos.Y - pos.Y
				local hit = World.raycast(Vector3.new(newPos.X, pos.Y, newPos.Z), Vector3.new(0, drop - halfY - hip - 0.05, 0), params)
				if hit then
					newPos = Vector3.new(newPos.X, hit.Position.Y + hip + halfY, newPos.Z)
					st.vy = 0
					st.grounded = true
					setState(hum, st, HS.Landed)
				end
			else
				local hit = World.raycast(pos, Vector3.new(0, st.vy * dt + halfY + 0.5, 0), params)
				if hit then
					st.vy = 0
				end
			end
		end
		local autoRotate = Proxy.get(hum, "AutoRotate")
		if autoRotate ~= false and horiz.Magnitude > 0.1 then
			newRot = CFrame.lookAt(Vector3.zero, Vector3.new(horiz.X, 0, horiz.Z)).Rotation
		end
		local written = Vector3.new(horiz.X, if st.grounded then 0 else st.vy, horiz.Z)
		root.AssemblyLinearVelocity = written
		st.lastVel = written
		st.moveDirection = if speed > 0 and dir.Magnitude > 0 then Vector3.new(dir.X, 0, dir.Z) else Vector3.zero
		if st.grounded then
			local s = Vector3.new(horiz.X, 0, horiz.Z).Magnitude
			if math.abs(s - st.lastRun) > 0.5 or (s == 0 and st.lastRun ~= 0) then
				st.lastRun = s
				Proxy.fire(hum, "Running", s)
			end
		end
	end

	root.CFrame = CFrame.new(newPos) * newRot
	World.moved(root)
	if newPos.Y < workspaceReal.FallenPartsDestroyHeight then
		Report.mark(`{rec.model.Name} fell out of the world at {math.floor(newPos.X)}, {math.floor(newPos.Z)}`)
		Engine.killHumanoid(hum)
		Proxy.destroy(root)
		return
	end
	syncLimbs(rec)
end

local function stepLoose(dt)
	local g = workspaceReal.Gravity
	for part, rec in loose do
		if Proxy.destroyed[part] or part.Anchored or not part:IsDescendantOf(workspaceReal) then
			loose[part] = nil
			continue
		end
		local v = (Proxy.get(part, "AssemblyLinearVelocity")) or Vector3.zero
		v += Vector3.new(0, -g * dt, 0)
		local cf = part.CFrame
		local pos = cf.Position
		local step = v * dt
		local radius = math.min(part.Size.X, part.Size.Y, part.Size.Z) / 2
		local hit = nil
		if step.Magnitude > 1e-6 then
			hit = World.raycast(pos, step + step.Unit * radius, { set = { [part] = true }, include = false, respectCanCollide = true, context = SERVER })
		end
		if hit then
			pos = hit.Position + hit.Normal * radius
			v = (v - hit.Normal * 2 * v:Dot(hit.Normal)) * 0.35
			rec.rest += dt
		else
			pos += step
			rec.rest = 0
		end
		part.CFrame = CFrame.new(pos) * cf.Rotation
		part.AssemblyLinearVelocity = v
		World.moved(part)
		if rec.rest > 1.5 and v.Magnitude < 1 then
			loose[part] = nil
		end
		if pos.Y < workspaceReal.FallenPartsDestroyHeight then
			Proxy.destroy(part)
			loose[part] = nil
		end
	end
end

local function stepTouch()
	for part, rec in touchParts do
		if Proxy.destroyed[part] then
			touchParts[part] = nil
			continue
		end
		local s = Proxy.peekSignal(part, "Touched")
		if not s or not part:IsDescendantOf(workspaceReal) or not part.CanTouch then
			continue
		end
		local cf, size = part.CFrame, part.Size
		local r = cf.Rotation
		local h = size / 2
		local ex = math.abs(r.RightVector.X) * h.X + math.abs(r.UpVector.X) * h.Y + math.abs(r.LookVector.X) * h.Z
		local ey = math.abs(r.RightVector.Y) * h.X + math.abs(r.UpVector.Y) * h.Y + math.abs(r.LookVector.Y) * h.Z
		local ez = math.abs(r.RightVector.Z) * h.X + math.abs(r.UpVector.Z) * h.Y + math.abs(r.LookVector.Z) * h.Z
		local p = cf.Position
		local now = {}
		for _, c in chars do
			local root = c.root
			if not Proxy.destroyed[root] and root.CanTouch then
				local rp = root.CFrame.Position
				local rh = root.Size / 2
				if math.abs(rp.X - p.X) <= ex + rh.X and math.abs(rp.Y - p.Y) <= ey + rh.Y and math.abs(rp.Z - p.Z) <= ez + rh.Z then
					now[root] = true
					if not rec.touching[root] then
						s:Fire(wrap(root))
					end
				end
			end
		end
		for other in rec.touching do
			if not now[other] then
				Proxy.fire(part, "TouchEnded", wrap(other))
			end
		end
		rec.touching = now
	end
end

--------------------------------------------------------------------------------
-- Hierarchy hooks
--------------------------------------------------------------------------------
local function considerCharacter(model)
	if model and model:IsA("Model") and model:FindFirstChildOfClass("Humanoid") and model:FindFirstChild("HumanoidRootPart") then
		Engine.track(model)
	end
end

local function enterWorkspace(real)
	if real:IsA("Model") then
		considerCharacter(real)
	elseif real:IsA("Humanoid") then
		considerCharacter(real.Parent)
	elseif real:IsA("ProximityPrompt") then
		prompts[real] = true
	end
	for _, d in real:GetDescendants() do
		if d:IsA("ProximityPrompt") then
			prompts[d] = true
		elseif d:IsA("Humanoid") then
			considerCharacter(d.Parent)
		end
	end
end

local function leaveWorkspace(real)
	untrackWithin(real)
	if real:IsA("ProximityPrompt") then
		prompts[real] = nil
	end
	for _, d in real:GetDescendants() do
		if d:IsA("ProximityPrompt") then
			prompts[d] = nil
		end
	end
end

local function markCharacterDirty(inst)
	local a = inst
	while a do
		local rec = chars[a]
		if rec then
			rec.dirty = true
			return
		end
		a = a.Parent
	end
end

local GEOMETRY = { Size = true, CanQuery = true, CanCollide = true, Shape = true, CFrame = true }

local function installHooks()
	Proxy.onMoved = World.moved
	Proxy.onSet = function(real, key)
		if GEOMETRY[key] and Proxy.isA(real, "BasePart") then
			World.onChanged(real, key)
		elseif key == "CollisionGroup" and Proxy.isA(real, "BasePart") then
			-- a typo here would silently act like the Default group
			if not groups[real.CollisionGroup] then
				Report.add("suspicious", Sched.context, `part put in collision group "{real.CollisionGroup}", which is not registered`, debug.traceback())
			end
			World.onGroupChanged(real)
		end
	end
	Proxy.onParentChanged = function(real, old, new)
		local wasInGame = old ~= nil and (old == gameReal or old:IsDescendantOf(gameReal))
		local isInGame = new ~= nil and (new == gameReal or new:IsDescendantOf(gameReal))
		if isInGame ~= wasInGame then
			indexTags(real, isInGame)
		end
		local wasIn = old ~= nil and (old == workspaceReal or old:IsDescendantOf(workspaceReal))
		local isIn = new ~= nil and (new == workspaceReal or new:IsDescendantOf(workspaceReal))
		if isIn and not wasIn then
			World.addTree(real)
			enterWorkspace(real)
		elseif wasIn and not isIn then
			World.removeTree(real)
			leaveWorkspace(real)
		elseif isIn then
			World.moveTree(real)
		end
		if old then
			markCharacterDirty(old)
		end
		if new then
			markCharacterDirty(new)
		end
	end
	Proxy.onInfiniteYield = function(message, trace)
		Report.add("yield", Sched.context, message, trace)
	end
	Proxy.onSuspicious = function(message, trace)
		Report.add("suspicious", Sched.context, message, trace)
	end
	Sched.onError = function(ctx, message, trace)
		Report.add("error", ctx, message, trace)
	end
	for _, name in { "Heartbeat", "Stepped", "RenderStepped", "PreSimulation", "PostSimulation", "PreRender" } do
		Proxy.signal(runServiceReal, name)._frame = true
	end
	Sched.onFrameYield = function(conn)
		local where = tostring(conn._source):gsub('^@', '')
		Report.add(
			"suspicious",
			conn._ctx,
			`a {conn._signal._name} handler yielded ({where}); the next frame runs it again while this run is still suspended`,
			"at " .. where .. "\n"
		)
	end
end

--------------------------------------------------------------------------------
-- Input (driven by the scenario)
--------------------------------------------------------------------------------
-- Roblox reports KeyCode.Unknown (value 0) for mouse input; Lune's enum
-- database calls value 0 "None".
local MOUSE_KEY = Enum.KeyCode:GetEnumItems()[1]
for _, item in Enum.KeyCode:GetEnumItems() do
	if item.Value == 0 then
		MOUSE_KEY = item
	end
end

local function inputObject(fields)
	return setmetatable(fields, {
		__index = {
			IsModifierKeyDown = function()
				return false
			end,
		},
	})
end

local function fireInput(ctx, name, ...)
	Proxy.signal(uisReal, name):FireWhere(onlyCtx(ctx), ...)
end

function Engine.keyDown(ctx, key)
	if ctx.input.keys[key] then
		return
	end
	ctx.input.keys[key] = true
	fireInput(ctx, "InputBegan", inputObject({
		KeyCode = key,
		UserInputType = Enum.UserInputType.Keyboard,
		UserInputState = Enum.UserInputState.Begin,
		Position = Vector3.zero,
		Delta = Vector3.zero,
	}), false)
	if key == Enum.KeyCode.Space then
		fireInput(ctx, "JumpRequest")
	end
	promptKeyDown(ctx, key)
end

function Engine.keyUp(ctx, key)
	if not ctx.input.keys[key] then
		return
	end
	ctx.input.keys[key] = nil
	fireInput(ctx, "InputEnded", inputObject({
		KeyCode = key,
		UserInputType = Enum.UserInputType.Keyboard,
		UserInputState = Enum.UserInputState.End,
		Position = Vector3.zero,
		Delta = Vector3.zero,
	}), false)
	local hold = ctx.prompts.hold
	if hold and hold.key == key then
		endHold(ctx)
	end
end

function Engine.mouseDown(ctx, button, processed)
	ctx.input.buttons[button] = true
	fireInput(ctx, "InputBegan", inputObject({
		KeyCode = MOUSE_KEY,
		UserInputType = button,
		UserInputState = Enum.UserInputState.Begin,
		Position = Vector3.new(ctx.input.mouse.X, ctx.input.mouse.Y, 0),
		Delta = Vector3.zero,
	}), processed == true)
end

function Engine.mouseUp(ctx, button, processed)
	ctx.input.buttons[button] = nil
	fireInput(ctx, "InputEnded", inputObject({
		KeyCode = MOUSE_KEY,
		UserInputType = button,
		UserInputState = Enum.UserInputState.End,
		Position = Vector3.new(ctx.input.mouse.X, ctx.input.mouse.Y, 0),
		Delta = Vector3.zero,
	}), processed == true)
end

function Engine.wheel(ctx, delta)
	fireInput(ctx, "InputChanged", inputObject({
		KeyCode = MOUSE_KEY,
		UserInputType = Enum.UserInputType.MouseWheel,
		UserInputState = Enum.UserInputState.Change,
		Position = Vector3.new(ctx.input.mouse.X, ctx.input.mouse.Y, delta),
		Delta = Vector3.zero,
	}), false)
end

function Engine.look(ctx, dx, dy)
	ctx.input.delta = Vector2.new(dx, dy)
end

function Engine.move(ctx, v)
	ctx.input.move = v
end

-- Clicks a GUI button the way a mouse click would.
function Engine.click(ctx, button)
	local filter = onlyCtx(ctx)
	local obj = inputObject({
		KeyCode = MOUSE_KEY,
		UserInputType = Enum.UserInputType.MouseButton1,
		UserInputState = Enum.UserInputState.Begin,
		Position = Vector3.new(ctx.input.mouse.X, ctx.input.mouse.Y, 0),
		Delta = Vector3.zero,
	})
	fireInput(ctx, "InputBegan", obj, true)
	for _, name in { "MouseButton1Down", "MouseButton1Up", "MouseButton1Click" } do
		local s = Proxy.peekSignal(button, name)
		if s then
			s:FireWhere(filter)
		end
	end
	local s = Proxy.peekSignal(button, "Activated")
	if s then
		s:FireWhere(filter, obj, 1)
	end
	fireInput(ctx, "InputEnded", obj, true)
end

function Engine.isVisible(gui)
	local a = gui
	while a do
		if a:IsA("GuiObject") then
			if not a.Visible then
				return false
			end
		elseif a:IsA("LayerCollector") then
			return a.Enabled ~= false
		end
		a = a.Parent
	end
	return false
end

--------------------------------------------------------------------------------
-- Players
--------------------------------------------------------------------------------
local nextUserId = 1000

-- The UserId the next player to join will get.
function Engine.nextUserId()
	return nextUserId + 1
end

function Engine.addPlayer(name, mode)
	nextUserId += 1
	local player = RInstance.new("Player")
	Proxy.createdIn[player] = SERVER
	player.Name = name
	player.DisplayName = name
	player.UserId = nextUserId
	for _, cls in { "Backpack", "PlayerGui", "PlayerScripts" } do
		local c = RInstance.new(cls)
		Proxy.createdIn[c] = SERVER
		c.Parent = player
	end
	local playerScripts = player:FindFirstChildOfClass("PlayerScripts")
	local ctx
	if mode == "client" then
		ctx = newContext("client", player)
		ctx.camera = workspaceReal.CurrentCamera
		clients[player] = ctx
		local sps = gameReal:GetService("StarterPlayer"):FindFirstChildOfClass("StarterPlayerScripts")
		if sps then
			for _, child in sps:GetChildren() do
				local c = child:Clone()
				Proxy.createdIn[c] = ctx
				c.Parent = playerScripts
				mapSources(child, c)
			end
		end
		local pm = RInstance.new("ModuleScript")
		pm.Name = "PlayerModule"
		pm.Parent = playerScripts
		fakeModules[pm] = function(c)
			local controls = {
				GetMoveVector = function()
					return c.input.move
				end,
				Enable = function() end,
				Disable = function() end,
				GetActiveController = function()
					return nil
				end,
			}
			return {
				GetControls = function()
					return controls
				end,
				GetCameras = function()
					return {}
				end,
			}
		end
	else
		ctx = newContext("puppet", player)
		puppets[player] = ctx
	end
	Sched.spawnIn(SERVER, function()
		Proxy.setParent(player, playersReal)
	end)
	Proxy.fire(playersReal, "PlayerAdded", wrap(player))
	Sched.flush()
	if mode == "client" then
		Engine.after(0.2, function()
			ctx.startedAt = Sched.now
			for _, d in playerScripts:GetDescendants() do
				if d:IsA("LocalScript") and scriptEnabled(d) then
					Engine.runScript(d, ctx)
				end
			end
		end)
	end
	Report.mark(`{name} joined ({mode})`)
	return player, ctx
end

function Engine.removePlayer(player)
	if not player.Parent then
		return
	end
	Proxy.fire(playersReal, "PlayerRemoving", wrap(player))
	Sched.flush()
	local ctx = clients[player] or puppets[player]
	if ctx then
		ctx.alive = false
	end
	local character = player.Character
	if character then
		Proxy.destroy(character)
	end
	Sched.spawnIn(SERVER, function()
		Proxy.setParent(player, nil)
	end)
	clients[player] = nil
	Report.mark(`{player.Name} left`)
end

-- Sends a remote event as a puppet player (no client code of its own).
function Engine.puppetFire(player, remoteName, ...)
	local ctx = puppets[player]
	local remote = gameReal:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
	remote = remote and remote:FindFirstChild(remoteName)
	if not remote then
		error("no remote " .. remoteName)
	end
	local args = table.pack(...)
	Sched.spawnIn(ctx, function()
		wrap(remote):FireServer(table.unpack(args, 1, args.n))
	end)
end

-- Holds a prompt as a puppet player (no client, so no key presses).
function Engine.puppetPrompt(player, prompt)
	local p = wrap(player)
	Proxy.fire(prompt, "PromptButtonHoldBegan", p)
	Proxy.fire(ppsReal, "PromptButtonHoldBegan", wrap(prompt), p)
	Engine.after(prompt.HoldDuration, function()
		Proxy.fire(prompt, "Triggered", p)
		Proxy.fire(ppsReal, "PromptTriggered", wrap(prompt), p)
		Engine.after(0.1, function()
			Proxy.fire(prompt, "PromptButtonHoldEnded", p)
			Proxy.fire(prompt, "TriggerEnded", p)
		end)
	end)
end

--------------------------------------------------------------------------------
-- Boot, frames, shutdown
--------------------------------------------------------------------------------
function Engine.boot(options)
	for k, v in options.config or {} do
		Engine.config[k] = v
	end
	if options.apiDefinitions then
		Proxy.loadApi(options.apiDefinitions)
	end
	gameReal = roblox.deserializePlace(fs.readFile(options.place))
	workspaceReal = gameReal:GetService("Workspace")
	playersReal = gameReal:GetService("Players")
	runServiceReal = gameReal:GetService("RunService")
	uisReal = gameReal:GetService("UserInputService")
	ppsReal = gameReal:GetService("ProximityPromptService")
	for _, name in { "ReplicatedStorage", "ServerScriptService", "ServerStorage", "StarterPlayer", "StarterGui", "Lighting", "SoundService", "TweenService", "CollectionService", "Debris", "DataStoreService", "PathfindingService", "HttpService", "TextService", "PhysicsService" } do
		pcall(function()
			gameReal:GetService(name)
		end)
	end
	Engine.game, Engine.workspace, Engine.players = gameReal, workspaceReal, playersReal

	terrainReal = workspaceReal:FindFirstChildOfClass("Terrain")
	if not terrainReal then
		terrainReal = RInstance.new("Terrain")
		terrainReal.Name = "Terrain"
		terrainReal.Parent = workspaceReal
	end

	local camera = workspaceReal:FindFirstChildOfClass("Camera")
	if not camera then
		camera = RInstance.new("Camera")
		camera.Name = "Camera"
		camera.Parent = workspaceReal
	end
	workspaceReal.CurrentCamera = camera
	camera.ViewportSize = Engine.config.viewport
	camera.FieldOfView = 70
	camera.CFrame = CFrame.new(0, 50, 0)

	if options.sourcemap then
		local tree = serde.decode("json", fs.readFile(options.sourcemap))
		local function walk(node, real)
			for _, path in node.filePaths or {} do
				if path:match("%.luau?$") then
					sourceNames[real] = path
					break
				end
			end
			for _, child in node.children or {} do
				local r = real:FindFirstChild(child.name)
				if r then
					walk(child, r)
				end
			end
		end
		walk(tree, gameReal)
	end

	indexTags(gameReal, true)
	local indexed = 0
	for _, child in workspaceReal:GetChildren() do
		if not child:IsA("Camera") then
			indexed += World.indexStatic(child)
		end
	end
	for _, d in workspaceReal:GetDescendants() do
		if d:IsA("ProximityPrompt") then
			prompts[d] = true
		end
	end
	installHooks()
	Report.mark(`booted: {indexed} map parts indexed`)

	-- server scripts start the way Roblox starts them: each in its own thread
	for _, root in { gameReal:GetService("ServerScriptService"), workspaceReal } do
		for _, d in root:GetDescendants() do
			if d:IsA("Script") and not d:IsA("LocalScript") and scriptEnabled(d) then
				Engine.runScript(d, SERVER)
			end
		end
	end
	Sched.flush()
end

-- Map folders the server built at runtime go in the static grid.
function Engine.promoteStatic(names)
	local n = 0
	for _, name in names do
		local root = workspaceReal:FindFirstChild(name)
		if root then
			n += World.promote(root)
		end
	end
	if n > 0 then
		Report.mark(`{n} runtime-built map parts moved to the static index`)
	end
end

local function renderClient(ctx, dt)
	local character = ctx.player.Character
	local hum = character and character:FindFirstChildOfClass("Humanoid")
	local list = {}
	for _, b in ctx.bindings do
		table.insert(list, b)
	end
	table.insert(list, {
		name = "ControlScriptRenderstep",
		priority = Enum.RenderPriority.Input.Value,
		engine = true,
		fn = function()
			if hum and not Proxy.destroyed[hum] then
				local st = hstate(hum)
				st.moveDir = ctx.input.move
				st.relative = true
				st.relCtx = ctx
				st.moveTo = nil
				if ctx.input.keys[Enum.KeyCode.Space] then
					st.jump = true
				end
			end
		end,
	})
	table.sort(list, function(a, b)
		if a.priority == b.priority then
			return a.name < b.name
		end
		return a.priority < b.priority
	end)
	for _, b in list do
		if b.engine then
			b.fn(dt)
		else
			Sched.spawnIn(ctx, b.fn, dt)
			Sched.flush()
		end
	end
	local filter = onlyCtx(ctx)
	Proxy.signal(runServiceReal, "RenderStepped"):FireWhere(filter, dt)
	Proxy.signal(runServiceReal, "PreRender"):FireWhere(filter, dt)
	Sched.flush()
	ctx.input.delta = Vector2.zero
end

Engine.profile = {}
local clockMark = 0
local function lap(name)
	local t = os.clock()
	Engine.profile[name] = (Engine.profile[name] or 0) + (t - clockMark)
	clockMark = t
end
Engine.lap = lap

function Engine.step(dt)
	clockMark = os.clock()
	Sched.advance(dt)
	runTimers()
	pumpNetwork()
	Sched.flush()
	lap("network + timers")
	for _, ctx in clients do
		if ctx.alive then
			renderClient(ctx, dt)
		end
	end
	lap("client render step")
	Proxy.signal(runServiceReal, "Stepped"):Fire(Sched.now, dt)
	Proxy.signal(runServiceReal, "PreSimulation"):Fire(dt)
	Sched.flush()
	lap("Stepped handlers")
	for _, rec in chars do
		stepCharacter(rec, dt)
	end
	stepLoose(dt)
	stepTouch()
	Sched.flush()
	lap("physics")
	for _, ctx in clients do
		if ctx.alive then
			updatePrompts(ctx)
		end
	end
	Sched.flush()
	lap("prompts")
	Proxy.signal(runServiceReal, "Heartbeat"):Fire(dt)
	Proxy.signal(runServiceReal, "PostSimulation"):Fire(dt)
	Sched.flush()
	lap("Heartbeat handlers")
	Sched.runDue()
	Sched.flush()
	lap("task.wait/delay resumptions")
end

-- Players leave, then BindToClose handlers get up to 30 seconds.
function Engine.shutdown(dt)
	for _, p in playersReal:GetChildren() do
		if p:IsA("Player") then
			Engine.removePlayer(p)
		end
	end
	local running = 0
	for _, fn in Engine.closeHandlers do
		running += 1
		Sched.spawnIn(SERVER, function()
			fn()
			running -= 1
		end)
	end
	local waited = 0
	while running > 0 and waited < 30 do
		Engine.step(dt)
		waited += dt
	end
	if running > 0 then
		Report.add("warn", SERVER, "BindToClose handlers were still running after 30 seconds", "")
	end
end

return Engine
