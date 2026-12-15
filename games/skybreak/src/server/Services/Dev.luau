--!strict
-- Developer shortcuts for testing. Only works in Studio or for the owner of a
-- user-owned place; everyone else's requests are ignored.

local Players = game:GetService("Players")

local Combatants = require(script.Parent.Combatants)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local RateLimiter = require(Shared.Util.RateLimiter)
local LootTables = require(Shared.Logic.LootTables)

local Dev = {}
local S: any

local limiter = RateLimiter.new(3, 5)

local function allowed(player: Player): boolean
	if Config.IS_STUDIO then
		return true
	end
	return game.CreatorType == Enum.CreatorType.User and game.CreatorId == player.UserId
end

local function rand(): number
	return math.random()
end

local commands: { [string]: (Player, Combatants.Combatant?, any) -> () } = {
	start = function()
		S.Match.forceStart()
	end,
	finish = function()
		S.Match.forceEnd()
	end,
	ring = function()
		S.Ring.skip()
	end,
	ult = function(_, c)
		if c then
			c.ultCharge = 1
			c.tacticalReadyAt = 0
			Combatants.sync(c)
		end
	end,
	armor = function(_, c, arg)
		if c then
			S.Inventory.setArmor(c, if type(arg) == "number" then arg else 4, nil)
		end
	end,
	heal = function(_, c)
		if c and c.humanoid and c.state == "Alive" then
			c.humanoid.Health = Config.MAX_HEALTH
			c.shield = Combatants.maxShield(c)
			Combatants.sync(c)
		end
	end,
	loot = function(_, c)
		if c and c.root then
			S.Loot.dropNear(c, LootTables.rollCarePackage(rand))
		end
	end,
	down = function(_, c)
		if c then
			S.Damage.apply(nil, c, 500, { source = "dev", bypassShield = true })
		end
	end,
}

function Dev.init(services)
	S = services
	Net.event("DevCommand").OnServerEvent:Connect(function(player, cmd, arg)
		if not limiter:Check(player) or not allowed(player) or type(cmd) ~= "string" then
			return
		end
		local fn = commands[cmd]
		if not fn then
			return
		end
		fn(player, Combatants.getByPlayer(player), arg)
		S.Match.notify(player, "[dev] " .. cmd, "info")
	end)
end

function Dev.start()
	local function mark(player: Player)
		player:SetAttribute("IsDev", allowed(player))
	end
	Players.PlayerAdded:Connect(mark)
	for _, player in Players:GetPlayers() do
		mark(player)
	end
end

return Dev
