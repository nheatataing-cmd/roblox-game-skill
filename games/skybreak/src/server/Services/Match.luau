--!strict
-- Match flow: Waiting -> Countdown -> LegendSelect -> Playing -> Ended.
--
-- Public state lives in attributes on ReplicatedStorage.MatchState so every
-- client can draw timers and counters without extra remotes.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Combatants = require(script.Parent.Combatants)
local Squads = require(script.Parent.Squads)
local World = require(script.Parent.World)
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local RateLimiter = require(Shared.Util.RateLimiter)
local Legends = require(Shared.Defs.Legends)

type Combatant = Combatants.Combatant
type Squad = Squads.Squad

export type Phase = "Waiting" | "Countdown" | "LegendSelect" | "Playing" | "Ended"

local Match = {}
local S: any

local stateFolder: Folder
local notifyRemote: RemoteEvent
local matchEvent: RemoteEvent

local phase: Phase = "Waiting"
local matchId = 0
local matchStartedAt = 0
local endRequested = false
local forceStartRequested = false
local participants: { [Combatant]: boolean } = {}
local recorded: { [Combatant]: boolean } = {}
local selectLimiter = RateLimiter.new(4, 6)
local lobbyLimiter = RateLimiter.new(1, 2)

local function now(): number
	return workspace:GetServerTimeNow()
end

--------------------------------------------------------------------------------
-- Messaging helpers (used by every service)
--------------------------------------------------------------------------------
function Match.state(): Folder
	return stateFolder
end

function Match.phase(): Phase
	return phase
end

function Match.notify(player: Player, text: string, kind: string?)
	if player.Parent then
		notifyRemote:FireClient(player, text, kind or "info")
	end
end

function Match.send(player: Player, name: string, data: any)
	if player.Parent then
		matchEvent:FireClient(player, name, data)
	end
end

function Match.broadcast(name: string, data: any)
	matchEvent:FireAllClients(name, data)
end

function Match.broadcastSquad(squadId: number, name: string, data: any)
	for _, player in Squads.playersOf(squadId) do
		matchEvent:FireClient(player, name, data)
	end
end

local function setPhase(p: Phase, duration: number?)
	phase = p
	stateFolder:SetAttribute("Phase", p)
	stateFolder:SetAttribute("PhaseEndsAt", if duration then now() + duration else 0)
end

local function updateCounts()
	stateFolder:SetAttribute("SquadsAlive", Squads.aliveCount())
	stateFolder:SetAttribute("SquadsTotal", Squads.startedWith())
	stateFolder:SetAttribute("PlayersAlive", Squads.alivePlayers())
end

--------------------------------------------------------------------------------
-- Lobby / countdown
--------------------------------------------------------------------------------
local function eligiblePlayers(): { Player }
	local list = {}
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("DataReady") == true then
			table.insert(list, player)
		end
	end
	return list
end

function Match.forceStart()
	if phase == "Waiting" or phase == "Countdown" then
		forceStartRequested = true
	end
end

function Match.forceEnd()
	if phase == "Playing" then
		endRequested = true
	end
end

local function runLobby(): { Player }
	setPhase("Waiting")
	while true do
		local forced = forceStartRequested
		local list = eligiblePlayers()
		if #list > 0 and (#list >= Config.MIN_PLAYERS_TO_START or forced) then
			forceStartRequested = false
			local duration = if forced then 3 else Config.LOBBY_COUNTDOWN
			setPhase("Countdown", duration)
			local endsAt = now() + duration
			local cancelled = false
			while now() < endsAt do
				task.wait(0.25)
				if forceStartRequested then
					forceStartRequested = false
					forced = true
					endsAt = math.min(endsAt, now() + 3)
					stateFolder:SetAttribute("PhaseEndsAt", endsAt)
				end
				local count = #eligiblePlayers()
				if count == 0 or (count < Config.MIN_PLAYERS_TO_START and not forced) then
					cancelled = true
					break
				end
			end
			if not cancelled then
				return eligiblePlayers()
			end
			setPhase("Waiting")
		end
		task.wait(0.5)
	end
end

--------------------------------------------------------------------------------
-- Squads and legend select
--------------------------------------------------------------------------------
local function roster()
	local list = {}
	for _, squad in Squads.all() do
		local members = {}
		for _, m in squad.members do
			table.insert(members, {
				name = m.name,
				legend = m.legendId,
				bot = m.isBot,
				userId = if m.player then m.player.UserId else 0,
			})
		end
		table.insert(list, { id = squad.id, members = members })
	end
	return list
end

local function legendTaken(squad: Squad, legendId: string, except: Combatant?): boolean
	for _, m in squad.members do
		if m ~= except and m.legendId == legendId then
			return true
		end
	end
	return false
end

local function setupSquads(players: { Player })
	Squads.reset()
	table.clear(participants)
	table.clear(recorded)
	-- humans first so they get the low squad numbers
	local humanSquads = Squads.formHumanSquads(players)
	for _, player in players do
		local c = Combatants.forPlayer(player)
		Combatants.resetForMatch(c)
		c.inMatch = true
		c.legendId = ""
		participants[c] = true
		S.Inventory.clear(c)
		Combatants.sync(c)
	end
	S.Bots.fillSquads(humanSquads)
	updateCounts()
end

local function autoPick(c: Combatant, squad: Squad)
	if c.legendId ~= "" then
		return
	end
	if c.player then
		local data = S.PlayerData.get(c.player)
		local favorite = if data then data.favoriteLegend else ""
		if Legends.exists(favorite) and not legendTaken(squad, favorite, c) then
			c.legendId = favorite
			return
		end
	end
	local options = {}
	for _, def in Legends.list do
		if not legendTaken(squad, def.id, c) then
			table.insert(options, def.id)
		end
	end
	c.legendId = if #options > 0 then options[math.random(1, #options)] else Legends.DEFAULT
end

local function allHumansPicked(): boolean
	for c in participants do
		if c.inMatch and c.player and c.player.Parent and c.legendId == "" then
			return false
		end
	end
	return true
end

local function runLegendSelect()
	setPhase("LegendSelect", Config.LEGEND_SELECT_TIME)
	Match.broadcast("LegendSelect", { roster = roster(), endsAt = now() + Config.LEGEND_SELECT_TIME })
	local endsAt = now() + Config.LEGEND_SELECT_TIME
	while now() < endsAt do
		task.wait(0.25)
		if allHumansPicked() then
			task.wait(1.5)
			break
		end
	end
	for _, squad in Squads.all() do
		for _, m in squad.members do
			autoPick(m, squad)
			Combatants.sync(m)
		end
	end
	Match.broadcast("LegendRoster", { roster = roster() })
end

local function onSelectLegend(player: Player, legendId: any)
	if not selectLimiter:Check(player) or phase ~= "LegendSelect" or not Legends.exists(legendId) then
		return
	end
	local c = Combatants.getByPlayer(player)
	if not c or not c.inMatch then
		return
	end
	local squad = Squads.of(c)
	if not squad then
		return
	end
	if legendTaken(squad, legendId, c) then
		Match.notify(player, "A teammate already picked that legend", "warn")
		return
	end
	c.legendId = legendId
	Combatants.sync(c)
	Match.broadcast("LegendRoster", { roster = roster() })
end

--------------------------------------------------------------------------------
-- Playing
--------------------------------------------------------------------------------
local function checkEnd()
	if phase ~= "Playing" or endRequested then
		return
	end
	if Squads.aliveCount() <= 1 or not Squads.hasHumansAlive() then
		endRequested = true
	end
end

function Match.onSquadEliminated(squad: Squad)
	for _, m in squad.members do
		if m.player and m.player.Parent and m.inMatch then
			Match.send(m.player, "SquadEliminated", {
				placement = squad.placement,
				total = Squads.startedWith(),
			})
		end
	end
	Match.broadcast("SquadOut", { squadId = squad.id, remaining = Squads.aliveCount() })
	updateCounts()
	checkEnd()
end

function Match.onCombatantDied(victim: Combatant, killer: Combatant?)
	if victim.player and victim.player.Parent and victim.inMatch then
		Match.send(victim.player, "YouDied", {
			killer = if killer then killer.name else nil,
			-- a body that is already gone would arrive as nil anyway
			killerCharacter = if killer and killer.character and killer.character.Parent then killer.character else nil,
		})
	end
	updateCounts()
end

-- Anyone in the match whose body vanished (fell out of the world, failed to
-- load) is counted as dead so squads can still be eliminated.
local function sweep()
	for _, c in Combatants.inMatch() do
		if c.state ~= "Dead" and not S.DropShip.isAboard(c) then
			local character = c.character
			if not character or not character.Parent then
				S.Knockdown.kill(c, c.lastDamager, { source = "void" })
			end
		end
	end
end

local function runPlaying()
	S.Loot.spawnMatchLoot()
	local index = 0
	for c in participants do
		if c.inMatch and c.player and c.player.Parent then
			index += 1
			c.state = "Alive"
			S.Spawner.spawnPlayer(c, World.hangarCFrame(index), true)
			S.Inventory.clear(c)
			Combatants.sync(c)
		end
	end
	matchStartedAt = now()
	setPhase("Playing")
	stateFolder:SetAttribute("MatchStartedAt", matchStartedAt)
	local shipStart = now() + 2
	S.DropShip.begin(Squads.all(), shipStart)
	S.Ring.begin(shipStart, math.random(1, 2 ^ 30))
	Match.broadcast("MatchStarted", { squads = Squads.startedWith(), matchId = matchId })
	updateCounts()

	while not endRequested do
		task.wait(0.5)
		sweep()
		updateCounts()
		checkEnd()
		if now() - matchStartedAt > Config.MAX_MATCH_SECONDS then
			warn("[Match] hit MAX_MATCH_SECONDS, ending")
			break
		end
	end
end

--------------------------------------------------------------------------------
-- Results
--------------------------------------------------------------------------------
local function placementOf(c: Combatant, winner: Squad?): number
	local squad = Squads.of(c)
	if not squad then
		return 0
	end
	if winner == squad then
		return 1
	end
	if squad.eliminated then
		return squad.placement
	end
	return Squads.aliveCount()
end

local function recordFor(c: Combatant, winner: Squad?)
	local player = c.player
	if recorded[c] or not participants[c] or not player then
		return
	end
	recorded[c] = true
	local placement = placementOf(c, winner)
	local won = winner ~= nil and Squads.of(c) == winner
	local xp = S.PlayerData.recordMatch(player, {
		placement = placement,
		won = won,
		kills = c.stats.kills,
		knocks = c.stats.knocks,
		damage = c.stats.damage,
		revives = c.stats.revives,
		respawns = c.stats.respawns,
		legend = c.legendId,
	})
	if player.Parent then
		local winnerNames = {}
		if winner then
			for _, m in winner.members do
				table.insert(winnerNames, m.name)
			end
		end
		Match.send(player, "MatchSummary", {
			placement = placement,
			total = Squads.startedWith(),
			won = won,
			winners = winnerNames,
			stats = {
				kills = c.stats.kills,
				knocks = c.stats.knocks,
				damage = math.floor(c.stats.damage),
				revives = c.stats.revives,
				respawns = c.stats.respawns,
			},
			xp = xp,
		})
	end
end

local function runEnded()
	local alive = Squads.aliveSquads()
	local winner: Squad? = if #alive == 1 then alive[1] else nil
	if winner then
		winner.placement = 1
	end
	S.Ring.stop()
	setPhase("Ended", Config.END_SCREEN_TIME)
	local names = {}
	if winner then
		for _, m in winner.members do
			table.insert(names, m.name)
		end
	end
	stateFolder:SetAttribute("WinnerSquad", if winner then winner.id else 0)
	Match.broadcast("MatchEnded", { winners = names, winnerSquad = if winner then winner.id else 0 })
	for c in participants do
		recordFor(c, winner)
	end
	task.wait(Config.END_SCREEN_TIME)
end

local function cleanup()
	endRequested = false
	S.DropShip.reset()
	S.Ring.stop()
	S.Abilities.reset()
	S.Knockdown.reset()
	S.Respawn.reset()
	S.Bots.clear()
	S.Loot.clearAll()
	local toLobby: { Player } = {}
	for _, c in Combatants.all() do
		if c.player and c.inMatch then
			c.inMatch = false
			table.insert(toLobby, c.player)
		end
	end
	Squads.reset()
	table.clear(participants)
	table.clear(recorded)
	stateFolder:SetAttribute("WinnerSquad", 0)
	stateFolder:SetAttribute("SquadsAlive", 0)
	stateFolder:SetAttribute("PlayersAlive", 0)
	for _, player in toLobby do
		task.spawn(S.Lobby.sendToLobby, player)
	end
end

--------------------------------------------------------------------------------
-- Players joining, leaving, quitting to lobby
--------------------------------------------------------------------------------
local function onPlayerAdded(player: Player)
	Combatants.forPlayer(player)
	S.PlayerData.load(player)
	if not player.Parent then
		return
	end
	player:SetAttribute("DataReady", true)
	S.Lobby.sendToLobby(player)
end

local function onPlayerRemoving(player: Player)
	local c = Combatants.getByPlayer(player)
	if c then
		if c.inMatch then
			recordFor(c, nil)
			if c.state ~= "Dead" and not S.DropShip.isAboard(c) then
				S.Knockdown.kill(c, c.lastDamager, { source = "disconnect" })
			end
			c.inMatch = false
			S.DropShip.forget(c)
			Squads.removeMember(c)
			updateCounts()
			checkEnd()
		end
		S.Weapons.forget(c)
		S.Abilities.forget(c)
		S.Inventory.remove(c)
	end
	S.PlayerData.release(player)
end

local function onReturnToLobby(player: Player)
	if not lobbyLimiter:Check(player) then
		return
	end
	local c = Combatants.getByPlayer(player)
	if not c or not c.inMatch then
		return
	end
	local squad = Squads.of(c)
	local out = c.state == "Dead" or phase == "Ended" or (squad ~= nil and squad.eliminated)
	if not out then
		Match.notify(player, "You can leave once you're out of the fight", "warn")
		return
	end
	recordFor(c, nil)
	c.inMatch = false
	c.bannerExpiresAt = nil
	Combatants.sync(c)
	if squad then
		Squads.evaluate(squad)
	end
	S.Lobby.sendToLobby(player)
	updateCounts()
	checkEnd()
end

--------------------------------------------------------------------------------
function Match.init(services)
	S = services
	local existing = ReplicatedStorage:FindFirstChild("MatchState")
	if existing and existing:IsA("Folder") then
		stateFolder = existing
	else
		local folder = Instance.new("Folder")
		folder.Name = "MatchState"
		folder.Parent = ReplicatedStorage
		stateFolder = folder
	end
	stateFolder:SetAttribute("Phase", "Waiting")
	stateFolder:SetAttribute("PhaseEndsAt", 0)
	stateFolder:SetAttribute("MinPlayers", Config.MIN_PLAYERS_TO_START)

	notifyRemote = Net.event("Notify")
	matchEvent = Net.event("MatchEvent")
	Net.event("SelectLegend").OnServerEvent:Connect(onSelectLegend)
	Net.event("ReturnToLobby").OnServerEvent:Connect(onReturnToLobby)
end

function Match.start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end

	task.spawn(function()
		while true do
			local players = runLobby()
			matchId += 1
			stateFolder:SetAttribute("MatchId", matchId)
			local ok, err = pcall(function()
				setupSquads(players)
				runLegendSelect()
				runPlaying()
				runEnded()
			end)
			if not ok then
				warn("[Match] match crashed:", err)
			end
			local cleaned, cleanupErr = pcall(cleanup)
			if not cleaned then
				warn("[Match] cleanup failed:", cleanupErr)
			end
			task.wait(1)
		end
	end)
end

return Match
