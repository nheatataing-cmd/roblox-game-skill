--!strict
-- Server -> client cosmetic events over an UnreliableRemoteEvent.
-- Cosmetic only: dropping one of these never breaks gameplay.

local Players = game:GetService("Players")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Net = require(Shared.Net)

local Fx = {}

local remote: UnreliableRemoteEvent

function Fx.init()
	remote = Net.unreliable("FX")
end

local function nearPlayers(position: Vector3?, radius: number, except: Player?): { Player }
	local list = {}
	for _, player in Players:GetPlayers() do
		if player ~= except then
			if not position then
				table.insert(list, player)
			else
				local character = player.Character
				local root = character and character:FindFirstChild("HumanoidRootPart")
				local camFocus = if root and root:IsA("BasePart") then root.Position else nil
				-- Players without a character (in the drop ship, spectating) get everything.
				if not camFocus or (camFocus - position).Magnitude <= radius then
					table.insert(list, player)
				end
			end
		end
	end
	return list
end

-- Sends an effect to everyone within radius of position (or everyone).
function Fx.emit(kind: string, data: { [string]: any }, position: Vector3?, radius: number?, except: Player?)
	for _, player in nearPlayers(position, radius or 900, except) do
		remote:FireClient(player, kind, data)
	end
end

function Fx.emitTo(player: Player, kind: string, data: { [string]: any })
	remote:FireClient(player, kind, data)
end

-- Bullet tracers for everyone but the shooter (who already drew their own).
function Fx.shot(shooter: Player?, character: Model?, weaponId: string, origin: Vector3, endpoints: { Vector3 })
	Fx.emit("shot", {
		char = character,
		weapon = weaponId,
		origin = origin,
		ends = endpoints,
	}, origin, 700, shooter)
end

return Fx
