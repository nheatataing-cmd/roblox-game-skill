--!strict
-- Trove: collects things that need cleanup (connections, instances, threads,
-- callbacks) and cleans them all at once. Prevents the classic Roblox memory
-- leak of forgotten :Connect() handles (sharp edge SE-4).

local Trove = {}
Trove.__index = Trove

export type Trove = typeof(setmetatable({} :: { _items: { any } }, Trove))

function Trove.new(): Trove
	return setmetatable({ _items = {} }, Trove)
end

function Trove.Add<T>(self: Trove, item: T): T
	table.insert(self._items, item)
	return item
end

function Trove.Connect(self: Trove, signal: RBXScriptSignal, fn: (...any) -> ()): RBXScriptConnection
	local connection = signal:Connect(fn)
	table.insert(self._items, connection)
	return connection
end

local function cleanItem(item: any)
	local kind = typeof(item)
	if kind == "RBXScriptConnection" then
		item:Disconnect()
	elseif kind == "Instance" then
		item:Destroy()
	elseif kind == "function" then
		item()
	elseif kind == "thread" then
		if coroutine.status(item) ~= "dead" then
			pcall(task.cancel, item)
		end
	elseif kind == "table" then
		type Cleanable = {
			Destroy: ((any) -> ())?,
			Disconnect: ((any) -> ())?,
			Clean: ((any) -> ())?,
		}
		local t = item :: Cleanable
		local destroy, disconnect, clean = t.Destroy, t.Disconnect, t.Clean
		if destroy then
			destroy(t)
		elseif disconnect then
			disconnect(t)
		elseif clean then
			clean(t)
		end
	end
end

function Trove.Clean(self: Trove)
	local items = self._items
	self._items = {}
	for i = #items, 1, -1 do
		cleanItem(items[i])
	end
end

function Trove.Destroy(self: Trove)
	self:Clean()
end

return Trove
