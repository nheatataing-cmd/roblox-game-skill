--!strict
-- Pure inventory slot math. Items stack per slot (e.g. 80 light ammo per slot).

local InventoryMath = {}

export type StackOf = (itemId: string) -> number

function InventoryMath.slotsFor(count: number, stack: number): number
	if count <= 0 then
		return 0
	end
	return math.ceil(count / math.max(1, stack))
end

function InventoryMath.slotsUsed(items: { [string]: number }, stackOf: StackOf): number
	local used = 0
	for id, count in items do
		used += InventoryMath.slotsFor(count, stackOf(id))
	end
	return used
end

-- How many more of itemId fit in the inventory.
function InventoryMath.spaceFor(items: { [string]: number }, itemId: string, capacity: number, stackOf: StackOf): number
	local stack = math.max(1, stackOf(itemId))
	local current = items[itemId] or 0
	local used = InventoryMath.slotsUsed(items, stackOf)
	local freeSlots = math.max(0, capacity - used)
	local ownSlots = InventoryMath.slotsFor(current, stack)
	local roomInPartial = ownSlots * stack - current
	return roomInPartial + freeSlots * stack
end

-- Adds up to `amount`. Returns how many were actually added.
function InventoryMath.add(items: { [string]: number }, itemId: string, amount: number, capacity: number, stackOf: StackOf): number
	if amount <= 0 then
		return 0
	end
	local added = math.min(amount, InventoryMath.spaceFor(items, itemId, capacity, stackOf))
	if added > 0 then
		items[itemId] = (items[itemId] or 0) + added
	end
	return added
end

-- Removes up to `amount`. Returns how many were actually removed.
function InventoryMath.remove(items: { [string]: number }, itemId: string, amount: number): number
	local current = items[itemId] or 0
	local removed = math.min(current, math.max(0, amount))
	local left = current - removed
	if left <= 0 then
		items[itemId] = nil
	else
		items[itemId] = left
	end
	return removed
end

-- When a backpack downgrade leaves too many slots in use, returns the stacks
-- that must be dropped (largest item ids first is not important, last
-- inserted order is not stable in Luau, so we sort by id for determinism).
function InventoryMath.overflow(items: { [string]: number }, capacity: number, stackOf: StackOf): { [string]: number }
	local excess: { [string]: number } = {}
	local used = InventoryMath.slotsUsed(items, stackOf)
	if used <= capacity then
		return excess
	end
	local ids = {}
	for id in items do
		table.insert(ids, id)
	end
	table.sort(ids)
	local toFree = used - capacity
	for i = #ids, 1, -1 do
		if toFree <= 0 then
			break
		end
		local id = ids[i]
		local stack = math.max(1, stackOf(id))
		local count = items[id]
		local slots = InventoryMath.slotsFor(count, stack)
		local freeHere = math.min(slots, toFree)
		-- Drop the partial stack first, then whole stacks.
		local partial = count - (slots - 1) * stack
		local dropCount = partial + (freeHere - 1) * stack
		dropCount = math.min(count, dropCount)
		excess[id] = dropCount
		toFree -= freeHere
	end
	return excess
end

return InventoryMath
