--!strict
-- Minimal signal implementation (no BindableEvent overhead, no data copying).

export type Connection = {
	Connected: boolean,
	Disconnect: (self: Connection) -> (),
}

type Listener = {
	fn: (...any) -> (),
	once: boolean,
	connection: Connection,
}

local Signal = {}
Signal.__index = Signal

export type Signal = typeof(setmetatable(
	{} :: {
		_listeners: { Listener },
	},
	Signal
))

function Signal.new(): Signal
	return setmetatable({ _listeners = {} }, Signal)
end

local function makeConnection(signal: Signal, listener: Listener): Connection
	local connection = {} :: any
	connection.Connected = true
	function connection.Disconnect(self: Connection)
		if not self.Connected then
			return
		end
		self.Connected = false
		local list = signal._listeners
		for i = #list, 1, -1 do
			if list[i] == listener then
				table.remove(list, i)
				break
			end
		end
	end
	return connection
end

function Signal.Connect(self: Signal, fn: (...any) -> ()): Connection
	local listener = { fn = fn, once = false } :: any
	local connection = makeConnection(self, listener)
	listener.connection = connection
	table.insert(self._listeners, listener)
	return connection
end

function Signal.Once(self: Signal, fn: (...any) -> ()): Connection
	local listener = { fn = fn, once = true } :: any
	local connection = makeConnection(self, listener)
	listener.connection = connection
	table.insert(self._listeners, listener)
	return connection
end

function Signal.Fire(self: Signal, ...: any)
	-- Iterate over a snapshot so listeners may disconnect while firing.
	local snapshot = table.clone(self._listeners)
	for _, listener in snapshot do
		if listener.connection.Connected then
			if listener.once then
				listener.connection:Disconnect()
			end
			task.spawn(listener.fn, ...)
		end
	end
end

function Signal.Wait(self: Signal): ...any
	local thread = coroutine.running()
	self:Once(function(...)
		task.spawn(thread, ...)
	end)
	return coroutine.yield()
end

function Signal.DisconnectAll(self: Signal)
	for _, listener in table.clone(self._listeners) do
		listener.connection:Disconnect()
	end
	table.clear(self._listeners)
end

return Signal
