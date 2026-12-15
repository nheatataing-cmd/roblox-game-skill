--!strict
-- Central list of every remote in the game. The server creates them once at
-- boot (Net.init); clients wait for them. Asking for a name that is not in the
-- list errors immediately, which catches typos on both sides.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Net = {}

local EVENTS = {
	-- client -> server
	"SelectLegend",
	"PracticeLegend",
	"ShipJump",
	"LeaveFormation",
	"Fire",
	"Reload",
	"EquipSlot",
	"UseItem",
	"CancelUse",
	"UseAbility",
	"DropItem",
	"TakeFromBox",
	"RetrieveBanner",
	"Ping",
	"Melee",
	"ThrowGrenade",
	"Revive",
	"ReturnToLobby",
	"DevCommand",
	"MoveState",
	-- server -> client
	"Notify",
	"InventoryUpdate",
	"HitConfirm",
	"DamageTaken",
	"KillFeed",
	"PingEvent",
	"Reveal",
	"AbilityEvent",
	"Skydive",
	"ReviveState",
	"UseState",
	"MatchEvent",
}

local UNRELIABLE = {
	"FX",
}

local FUNCTIONS = {
	"GetSnapshot",
}

local FOLDER_NAME = "Remotes"

local known: { [string]: string } = {}
for _, name in EVENTS do
	known[name] = "RemoteEvent"
end
for _, name in UNRELIABLE do
	known[name] = "UnreliableRemoteEvent"
end
for _, name in FUNCTIONS do
	known[name] = "RemoteFunction"
end

local folder: Folder? = nil

-- Server only: create every remote. Safe to call more than once.
function Net.init()
	assert(RunService:IsServer(), "Net.init is server-only")
	local existing = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	local f: Folder
	if existing and existing:IsA("Folder") then
		f = existing
	else
		f = Instance.new("Folder")
		f.Name = FOLDER_NAME
		f.Parent = ReplicatedStorage
	end
	for name, className in known do
		if not f:FindFirstChild(name) then
			local remote = Instance.new(className)
			remote.Name = name
			remote.Parent = f
		end
	end
	folder = f
end

local function getFolder(): Folder
	if folder then
		return folder
	end
	local f = ReplicatedStorage:WaitForChild(FOLDER_NAME) :: Folder
	folder = f
	return f
end

local function get(name: string, className: string): Instance
	local expected = known[name]
	assert(expected ~= nil, `Unknown remote "{name}"`)
	assert(expected == className, `Remote "{name}" is a {expected}, not a {className}`)
	return getFolder():WaitForChild(name)
end

function Net.event(name: string): RemoteEvent
	return get(name, "RemoteEvent") :: RemoteEvent
end

function Net.unreliable(name: string): UnreliableRemoteEvent
	return get(name, "UnreliableRemoteEvent") :: UnreliableRemoteEvent
end

function Net.func(name: string): RemoteFunction
	return get(name, "RemoteFunction") :: RemoteFunction
end

return Net
