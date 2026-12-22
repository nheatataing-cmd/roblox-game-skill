--!strict
-- Server entry point. Creates remotes, makes sure the map exists, then boots
-- every service: all init() first (wiring), then all start() (behaviour).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
Net.init()

local Services = script.Parent:WaitForChild("Services")
local World = require(Services:WaitForChild("World")) :: any
World.init()

local ORDER = {
	"Ragdoll",
	"Combatants",
	"Squads",
	"Fx",
	"Spawner",
	"Inventory",
	"Loot",
	"Damage",
	"Knockdown",
	"Weapons",
	"Abilities",
	"Ring",
	"DropShip",
	"Respawn",
	"Pings",
	"PlayerData",
	"Bots",
	"Lobby",
	"Match",
	"Dev",
}

local services: { [string]: any } = { World = World }
for _, name in ORDER do
	services[name] = require(Services:WaitForChild(name)) :: any
end

for _, name in ORDER do
	local init = services[name].init
	if init ~= nil then
		(init :: any)(services)
	end
end

for _, name in ORDER do
	local start = services[name].start
	if start ~= nil then
		local ok, err = pcall(start :: any)
		if not ok then
			warn(`[Server] {name}.start failed: {err}`)
		end
	end
end

print("[Skybreak] server ready")
