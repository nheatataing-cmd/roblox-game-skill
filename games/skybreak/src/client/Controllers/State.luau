--!strict
-- Shared client state: the latest inventory snapshot, match attributes,
-- helpers for the local character, and flags the controllers read from each
-- other (aiming, movement mode, open menus). Keeping them here avoids
-- require cycles between controllers.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)
local RingMath = require(Shared.Logic.RingMath)

export type WeaponSnap = { id: string, rarity: number, mag: number, magSize: number }
export type Snapshot = {
	weapon1: WeaponSnap?,
	weapon2: WeaponSnap?,
	equipped: number,
	armor: number,
	backpack: number,
	items: { [string]: number },
	capacity: number,
	used: number,
	reloading: { slot: number, endsAt: number }?,
	using: { itemId: string, endsAt: number }?,
	infinite: boolean,
}
export type Progress = { endsAt: number, duration: number }
export type RosterMember = { name: string, legend: string, bot: boolean, userId: number }
export type RosterSquad = { id: number, members: { RosterMember } }
export type Ping = {
	id: number,
	from: string,
	kind: string,
	pos: Vector3,
	label: string?,
	anchor: Instance?,
	expires: number,
}

local player = Players.LocalPlayer

local State = {
	player = player,
	matchState = ReplicatedStorage:WaitForChild("MatchState"),
	gui = nil :: ScreenGui?,
	inventory = nil :: Snapshot?,

	-- written by controllers, read by others
	ads = false,
	adsAlpha = 0,
	adsFov = 60,
	scoped = false,
	spread = 0, -- degrees, for the crosshair
	moveMode = "stand", -- stand | crouch | slide | zipline | skydive | mantle
	sprinting = false,
	firing = false,
	glideEnergy = 1,
	skydiveSpeed = 0,
	outsideRing = false,
	deadeyeUntil = 0,

	-- written from server messages
	usingItem = nil :: { itemId: string, endsAt: number, duration: number }?,
	revive = nil :: { role: string, other: string, endsAt: number, duration: number }?,
	bannerProgress = nil :: Progress?,
	roster = {} :: { RosterSquad },
	killer = nil :: Model?,
	killerName = nil :: string?,
	spectating = nil :: Model?,
	pings = {} :: { Ping },
	eliminated = false,
	respawnAt = 0, -- server time my respawn drop starts, 0 when none is coming
	bannerCarrier = nil :: string?, -- teammate carrying my banner

	InventoryChanged = Signal.new(),
	MatchEvent = Signal.new(), -- (name, data)
	Notified = Signal.new(), -- (text, kind)
	UiChanged = Signal.new(), -- (name, open)
	Hit = Signal.new(), -- (data)
	DamageTaken = Signal.new(), -- (fromPosition, amount, source)
	PingAdded = Signal.new(), -- (ping)
	KillFeed = Signal.new(), -- (data)
}

function State.now(): number
	return workspace:GetServerTimeNow()
end

--------------------------------------------------------------------------------
-- Menus that free the mouse
--------------------------------------------------------------------------------
local openUi: { [string]: boolean } = {}

function State.setUi(name: string, open: boolean)
	if (openUi[name] == true) == open then
		return
	end
	openUi[name] = if open then true else nil
	State.UiChanged:Fire(name, open)
end

function State.uiOpen(name: string?): boolean
	if name then
		return openUi[name] == true
	end
	return next(openUi) ~= nil
end

--------------------------------------------------------------------------------
-- Match attributes
--------------------------------------------------------------------------------
function State.attr(name: string): any
	return State.matchState:GetAttribute(name)
end

function State.num(name: string): number
	local v = State.matchState:GetAttribute(name)
	return if type(v) == "number" then v else 0
end

function State.phase(): string
	local v = State.matchState:GetAttribute("Phase")
	return if type(v) == "string" then v else "Waiting"
end

function State.my(name: string): any
	return player:GetAttribute(name)
end

function State.myNum(name: string): number
	local v = player:GetAttribute(name)
	return if type(v) == "number" then v else 0
end

function State.inMatch(): boolean
	return player:GetAttribute("InMatch") == true
end

function State.myState(): string
	local v = player:GetAttribute("State")
	return if type(v) == "string" then v else "Lobby"
end

function State.aboard(): boolean
	return player:GetAttribute("Aboard") == true
end

function State.legend(): string
	local v = player:GetAttribute("Legend")
	return if type(v) == "string" then v else ""
end

--------------------------------------------------------------------------------
-- Local character
--------------------------------------------------------------------------------
function State.character(): Model?
	return player.Character
end

function State.humanoid(): Humanoid?
	local c = player.Character
	return if c then c:FindFirstChildOfClass("Humanoid") else nil
end

function State.root(): BasePart?
	local c = player.Character
	local r = if c then c:FindFirstChild("HumanoidRootPart") else nil
	return if r and r:IsA("BasePart") then r else nil
end

function State.head(): BasePart?
	local c = player.Character
	local h = if c then c:FindFirstChild("Head") else nil
	return if h and h:IsA("BasePart") then h else nil
end

function State.isDowned(): boolean
	local c = player.Character
	return c ~= nil and c:GetAttribute("Downed") == true
end

-- Alive, on their feet and controllable.
function State.canAct(): boolean
	local h = State.humanoid()
	local r = State.root()
	if not h or not r or h.Health <= 0 or r.Anchored then
		return false
	end
	if State.isDowned() or State.aboard() then
		return false
	end
	return true
end

--------------------------------------------------------------------------------
-- Other characters
--------------------------------------------------------------------------------
local function dynamicFolder(name: string): Instance?
	local dynamic = workspace:FindFirstChild("Dynamic")
	return if dynamic then dynamic:FindFirstChild(name) else nil
end
State.dynamicFolder = dynamicFolder

-- Every character model in the world: players, bots and range dummies.
function State.characters(): { Model }
	local list = {}
	for _, p in Players:GetPlayers() do
		local c = p.Character
		if c and c.Parent then
			table.insert(list, c)
		end
	end
	local bots = dynamicFolder("Bots")
	if bots then
		for _, m in bots:GetChildren() do
			if m:IsA("Model") then
				table.insert(list, m)
			end
		end
	end
	return list
end

function State.squadId(): number
	return State.myNum("SquadId")
end

function State.isTeammate(model: Model): boolean
	if model == player.Character or not State.inMatch() then
		return false
	end
	local mine = State.squadId()
	return mine ~= 0 and model:GetAttribute("SquadId") == mine
end

function State.teammates(): { Model }
	local list = {}
	for _, c in State.characters() do
		if State.isTeammate(c) then
			table.insert(list, c)
		end
	end
	return list
end

function State.characterOf(inst: Instance): Model?
	local current: Instance? = inst
	while current and current ~= workspace do
		if current:IsA("Model") and current:FindFirstChildOfClass("Humanoid") then
			return current
		end
		current = current.Parent
	end
	return nil
end

function State.rootOf(model: Model): BasePart?
	local r = model:FindFirstChild("HumanoidRootPart")
	return if r and r:IsA("BasePart") then r else nil
end

function State.mySquad(): RosterSquad?
	for _, squad in State.roster do
		for _, m in squad.members do
			if m.userId == player.UserId then
				return squad
			end
		end
	end
	return nil
end

--------------------------------------------------------------------------------
-- Raycasts that ignore cosmetics, loot and our own body
--------------------------------------------------------------------------------
local clientFx: Folder = Instance.new("Folder")
clientFx.Name = "ClientFx"
clientFx.Parent = workspace
State.fxFolder = clientFx

function State.rayParams(includeLoot: boolean?): RaycastParams
	local exclude: { Instance } = { clientFx }
	local c = player.Character
	if c then
		table.insert(exclude, c)
	end
	if not includeLoot then
		for _, name in { "Loot", "DeathBoxes", "Projectiles" } do
			local f = dynamicFolder(name)
			if f then
				table.insert(exclude, f)
			end
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.IgnoreWater = true
	return params
end

--------------------------------------------------------------------------------
-- Ring and drop ship, rebuilt from replicated numbers
--------------------------------------------------------------------------------
function State.ring(): RingMath.RingState?
	if State.attr("RingActive") ~= true then
		return nil
	end
	return {
		round = State.num("RingRound"),
		x0 = State.num("RingX0"),
		z0 = State.num("RingZ0"),
		r0 = State.num("RingR0"),
		x1 = State.num("RingX1"),
		z1 = State.num("RingZ1"),
		r1 = State.num("RingR1"),
		shrinkStart = State.num("RingShrinkStart"),
		shrinkEnd = State.num("RingShrinkEnd"),
		dps = State.num("RingDps"),
	}
end

-- Current circle (cx, cz, r), or nil when there is no ring.
function State.ringCircle(): (number?, number?, number?)
	local ring = State.ring()
	if not ring then
		return nil, nil, nil
	end
	local cx, cz, r = RingMath.circleAt(ring, State.now())
	return cx, cz, r
end

function State.shipActive(): boolean
	return State.attr("ShipActive") == true
end

function State.shipPosition(t: number?): Vector3?
	if not State.shipActive() then
		return nil
	end
	local duration = State.num("ShipDuration")
	if duration <= 0 then
		return nil
	end
	local a = math.clamp(((t or State.now()) - State.num("ShipT0")) / duration, 0, 1)
	local from = Vector3.new(State.num("ShipAX"), State.num("ShipY"), State.num("ShipAZ"))
	local to = Vector3.new(State.num("ShipBX"), State.num("ShipY"), State.num("ShipBZ"))
	return from:Lerp(to, a)
end

function State.shipDirection(): Vector3
	local d = Vector3.new(State.num("ShipBX") - State.num("ShipAX"), 0, State.num("ShipBZ") - State.num("ShipAZ"))
	return if d.Magnitude > 1e-3 then d.Unit else Vector3.new(0, 0, -1)
end

--------------------------------------------------------------------------------
-- Server messages
--------------------------------------------------------------------------------
local nextPingId = 0

function State.init()
	Net.event("InventoryUpdate").OnClientEvent:Connect(function(snap: any)
		if type(snap) == "table" then
			State.inventory = snap
			State.InventoryChanged:Fire(snap)
		end
	end)

	Net.event("UseState").OnClientEvent:Connect(function(data: any)
		State.usingItem = if type(data) == "table" then data else nil
	end)

	Net.event("ReviveState").OnClientEvent:Connect(function(data: any)
		State.revive = if type(data) == "table" then data else nil
	end)

	Net.event("Notify").OnClientEvent:Connect(function(text: any, kind: any)
		if type(text) == "string" then
			State.Notified:Fire(text, if type(kind) == "string" then kind else "info")
		end
	end)

	Net.event("HitConfirm").OnClientEvent:Connect(function(data: any)
		if type(data) == "table" then
			State.Hit:Fire(data)
		end
	end)

	Net.event("DamageTaken").OnClientEvent:Connect(function(from: any, amount: any, source: any)
		State.DamageTaken:Fire(from, amount, source)
	end)

	Net.event("KillFeed").OnClientEvent:Connect(function(data: any)
		if type(data) == "table" then
			State.KillFeed:Fire(data)
		end
	end)

	Net.event("PingEvent").OnClientEvent:Connect(function(data: any)
		if type(data) ~= "table" or typeof(data.pos) ~= "Vector3" then
			return
		end
		nextPingId += 1
		local life = if data.kind == "enemy" or data.kind == "danger" then 7 else 12
		local ping: Ping = {
			id = nextPingId,
			from = if type(data.from) == "string" then data.from else "?",
			kind = if type(data.kind) == "string" then data.kind else "location",
			pos = data.pos,
			label = if type(data.label) == "string" then data.label else nil,
			anchor = if typeof(data.anchor) == "Instance" then data.anchor else nil,
			expires = os.clock() + life,
		}
		-- one location ping per teammate at a time
		if ping.kind == "location" or ping.kind == "going" then
			for i = #State.pings, 1, -1 do
				local old = State.pings[i]
				if old.from == ping.from and (old.kind == "location" or old.kind == "going") then
					table.remove(State.pings, i)
				end
			end
		end
		table.insert(State.pings, ping)
		State.PingAdded:Fire(ping)
	end)

	Net.event("MatchEvent").OnClientEvent:Connect(function(name: any, data: any)
		if type(name) ~= "string" then
			return
		end
		if name == "BannerProgress" then
			State.bannerProgress = if type(data) == "table" then data else nil
		elseif (name == "LegendSelect" or name == "LegendRoster") and type(data) == "table" and type(data.roster) == "table" then
			State.roster = data.roster
		elseif name == "YouDied" and type(data) == "table" then
			local kc: any = data.killerCharacter
			State.killer = if typeof(kc) == "Instance" and (kc :: Instance):IsA("Model") then kc :: Model else nil
			State.killerName = if type(data.killer) == "string" then data.killer else nil
		elseif name == "SquadEliminated" then
			State.eliminated = true
		elseif name == "RespawnIncoming" and type(data) == "table" then
			State.respawnAt = if type(data.at) == "number" then data.at else 0
			State.bannerCarrier = nil
		elseif name == "Respawned" and type(data) == "table" then
			if data.name == player.DisplayName then
				State.respawnAt = 0
			end
		elseif name == "BannerTaken" and type(data) == "table" and type(data.names) == "table" then
			if table.find(data.names, player.DisplayName) and type(data.by) == "string" then
				State.bannerCarrier = data.by
			end
		elseif name == "EnteredLobby" or name == "MatchStarted" then
			State.eliminated = false
			State.killer = nil
			State.killerName = nil
			State.spectating = nil
			State.respawnAt = 0
			State.bannerCarrier = nil
			table.clear(State.pings)
		end
		State.MatchEvent:Fire(name, data)
	end)

	task.spawn(function()
		local ok, snap = pcall(function()
			return Net.func("GetSnapshot"):InvokeServer()
		end)
		if ok and type(snap) == "table" and not State.inventory then
			State.inventory = snap
			State.InventoryChanged:Fire(snap)
		end
	end)
end

return State
