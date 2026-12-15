--!nocheck
-- Virtual-time scheduler for the headless simulator.
--
-- Every piece of game code runs inside a coroutine resumed from here, tagged
-- with the "context" it belongs to (the server, or one player's client). Time
-- only moves when the engine steps a frame, so a ten-minute match runs in a
-- few seconds and every run is deterministic.

local Sched = {}

Sched.now = 0 -- virtual seconds since boot
Sched.frame = 0
Sched.context = nil -- context of the running thread

local contextOf = {} -- thread -> context
local cancelled = setmetatable({}, { __mode = "k" })

-- error/warning sink, replaced by the reporter
Sched.onError = function(_context, message, trace)
	print("ERROR", message, trace)
end

--------------------------------------------------------------------------------
-- Timed queue (binary heap ordered by time, then insertion order)
--------------------------------------------------------------------------------
local heap = {}
local seq = 0

local function less(a, b)
	if a.at ~= b.at then
		return a.at < b.at
	end
	return a.seq < b.seq
end

local function push(entry)
	seq += 1
	entry.seq = seq
	table.insert(heap, entry)
	local i = #heap
	while i > 1 do
		local parent = i // 2
		if less(heap[i], heap[parent]) then
			heap[i], heap[parent] = heap[parent], heap[i]
			i = parent
		else
			break
		end
	end
end

local function pop()
	local top = heap[1]
	local last = table.remove(heap)
	if #heap > 0 then
		heap[1] = last
		local i = 1
		local n = #heap
		while true do
			local l, r = i * 2, i * 2 + 1
			local smallest = i
			if l <= n and less(heap[l], heap[smallest]) then
				smallest = l
			end
			if r <= n and less(heap[r], heap[smallest]) then
				smallest = r
			end
			if smallest == i then
				break
			end
			heap[i], heap[smallest] = heap[smallest], heap[i]
			i = smallest
		end
	end
	return top
end

--------------------------------------------------------------------------------
-- Deferred queue (runs before the frame moves on, like Roblox's deferred mode)
--------------------------------------------------------------------------------
local deferred = {}
local head, tail = 1, 0

local function pushDeferred(item)
	tail += 1
	deferred[tail] = item
end

--------------------------------------------------------------------------------
-- Resuming
--------------------------------------------------------------------------------
function Sched.contextOf(thread)
	return contextOf[thread]
end

function Sched.setContext(thread, context)
	contextOf[thread] = context
end

function Sched.resume(thread, ...)
	if cancelled[thread] then
		return
	end
	local owner = contextOf[thread]
	if owner and owner.alive == false then
		return
	end
	local status = coroutine.status(thread)
	if status ~= "suspended" then
		if status ~= "dead" then
			Sched.onError(Sched.context, "cannot resume non-suspended coroutine", debug.traceback())
		end
		return
	end
	local previous = Sched.context
	Sched.context = contextOf[thread] or previous
	local ok, err = coroutine.resume(thread, ...)
	if not ok then
		Sched.onError(Sched.context, tostring(err), debug.traceback(thread))
	end
	if coroutine.status(thread) == "dead" then
		contextOf[thread] = nil
	end
	Sched.context = previous
end

-- Runs `fn` in a new thread under `context` right away.
function Sched.spawnIn(context, fn, ...)
	local thread = coroutine.create(fn)
	contextOf[thread] = context
	Sched.resume(thread, ...)
	return thread
end

-- Queues `fn` to run in a new thread under `context` at the next flush.
function Sched.deferIn(context, fn, ...)
	local thread = coroutine.create(fn)
	contextOf[thread] = context
	pushDeferred({ thread = thread, args = table.pack(...) })
	return thread
end

function Sched.flush()
	local guard = 0
	while head <= tail do
		local item = deferred[head]
		deferred[head] = nil
		head += 1
		guard += 1
		if guard > 200000 then
			Sched.onError(nil, "deferred queue never drained (runaway re-entrancy)", "")
			break
		end
		Sched.resume(item.thread, table.unpack(item.args, 1, item.args.n))
		if item.conn then
			Sched.checkYield(item.conn, item.thread)
		end
	end
	if head > tail then
		head, tail = 1, 0
	end
end

-- Runs every timed resumption that is due, flushing deferred work after each.
function Sched.runDue()
	while heap[1] and heap[1].at <= Sched.now do
		local entry = pop()
		if entry.waitStart then
			Sched.resume(entry.thread, Sched.now - entry.waitStart)
		else
			Sched.resume(entry.thread, table.unpack(entry.args, 1, entry.args.n))
		end
		Sched.flush()
	end
end

function Sched.advance(dt)
	Sched.now += dt
	Sched.frame += 1
end

function Sched.pending()
	return #heap
end

--------------------------------------------------------------------------------
-- The `task` library handed to game code
--------------------------------------------------------------------------------
local EPSILON = 1e-6 -- anything shorter than a frame still waits for the next one

local function threadFor(f)
	if type(f) == "thread" then
		return f
	end
	assert(type(f) == "function", "invalid argument #1 to task function (function or thread expected)")
	local thread = coroutine.create(f)
	contextOf[thread] = Sched.context
	return thread
end

local task = {}

function task.spawn(f, ...)
	local thread = threadFor(f)
	if contextOf[thread] == nil then
		contextOf[thread] = Sched.context
	end
	Sched.resume(thread, ...)
	return thread
end

function task.defer(f, ...)
	local thread = threadFor(f)
	if contextOf[thread] == nil then
		contextOf[thread] = Sched.context
	end
	pushDeferred({ thread = thread, args = table.pack(...) })
	return thread
end

function task.delay(t, f, ...)
	local thread = threadFor(f)
	if contextOf[thread] == nil then
		contextOf[thread] = Sched.context
	end
	push({ at = Sched.now + math.max(tonumber(t) or 0, EPSILON), thread = thread, args = table.pack(...) })
	return thread
end

function task.wait(t)
	local thread = coroutine.running()
	if not contextOf[thread] then
		contextOf[thread] = Sched.context
	end
	push({ at = Sched.now + math.max(tonumber(t) or 0, EPSILON), thread = thread, waitStart = Sched.now })
	return coroutine.yield()
end

function task.cancel(thread)
	cancelled[thread] = true
	if coroutine.status(thread) == "suspended" then
		coroutine.close(thread)
	end
end

function task.synchronize() end
function task.desynchronize() end

Sched.task = table.freeze(task)

--------------------------------------------------------------------------------
-- Engine signals (RBXScriptSignal look-alike)
--------------------------------------------------------------------------------
local Signal = {}
Signal.__index = Signal

local Connection = {}
Connection.__index = Connection

function Connection.Disconnect(self)
	if not self.Connected then
		return
	end
	self.Connected = false
	local list = self._signal._conns
	for i = #list, 1, -1 do
		if list[i] == self then
			table.remove(list, i)
			break
		end
	end
end

function Signal.new(name)
	return setmetatable({ _conns = {}, _name = name }, Signal)
end

-- When set to a table, handler run times are summed per source line here.
Sched.handlerProfile = nil

function Sched.timed(fn)
	local profile = Sched.handlerProfile
	if not profile then
		return fn
	end
	local src = debug.info(fn, "s") .. ":" .. tostring(debug.info(fn, "l"))
	return function(...)
		local t = os.clock()
		fn(...)
		profile[src] = (profile[src] or 0) + os.clock() - t
	end
end

function Signal.Connect(self, fn)
	assert(type(fn) == "function", "Attempt to connect failed: Passed value is not a function")
	local source = debug.info(fn, "s") .. ":" .. tostring(debug.info(fn, "l"))
	fn = Sched.timed(fn)
	local conn = setmetatable({ Connected = true, _fn = fn, _ctx = Sched.context, _signal = self, _source = source }, Connection)
	table.insert(self._conns, conn)
	if self._onConnect then
		self._onConnect(conn)
	end
	return conn
end

function Signal.Once(self, fn)
	local conn = Signal.Connect(self, fn)
	conn._once = true
	return conn
end

Signal.connect = Signal.Connect

function Signal.Wait(self)
	local thread = coroutine.running()
	local conn
	conn = Signal.Connect(self, function(...)
		conn:Disconnect()
		Sched.resume(thread, ...)
	end)
	return coroutine.yield()
end

-- Workspace.SignalBehavior: "Deferred" queues handlers until the current
-- thread yields; "Immediate" runs them inside Fire().
Sched.immediate = false

-- Per-frame signals (Heartbeat and friends) whose handlers should never
-- yield: the next frame fires them again while the first run is suspended.
Sched.onFrameYield = nil
function Sched.checkYield(conn, thread)
	if conn._signal._frame and Sched.onFrameYield and coroutine.status(thread) == "suspended" then
		Sched.onFrameYield(conn)
	end
end

local function deliver(conn, args)
	if conn._ctx and conn._ctx.alive == false then
		return
	end
	if conn._once then
		conn:Disconnect()
	end
	local thread = coroutine.create(conn._fn)
	contextOf[thread] = conn._ctx
	if Sched.immediate then
		Sched.resume(thread, table.unpack(args, 1, args.n))
		Sched.checkYield(conn, thread)
	else
		pushDeferred({ thread = thread, args = args, conn = conn })
	end
end

-- Fires every connection (deferred, each in the context it connected from).
function Signal.Fire(self, ...)
	local args = table.pack(...)
	for _, conn in table.clone(self._conns) do
		if conn.Connected then
			deliver(conn, args)
		end
	end
end

-- Fires only connections whose context passes `filter`. Returns how many ran.
function Signal.FireWhere(self, filter, ...)
	local args = table.pack(...)
	local n = 0
	for _, conn in table.clone(self._conns) do
		if conn.Connected and filter(conn._ctx) then
			deliver(conn, args)
			n += 1
		end
	end
	return n
end

function Signal.HasConnections(self, filter)
	for _, conn in self._conns do
		if conn.Connected and (filter == nil or filter(conn._ctx)) then
			return true
		end
	end
	return false
end

function Signal.DisconnectAll(self)
	for _, conn in table.clone(self._conns) do
		conn:Disconnect()
	end
end

Signal.__tostring = function(self)
	return "Signal " .. tostring(self._name)
end

Sched.Signal = Signal

return Sched
