--!strict
-- Saved progression: level/XP and lifetime stats. Cosmetic only, nothing here
-- changes combat. If a load fails the player still plays, but that session is
-- never saved, so a DataStore outage can't wipe anyone's progress.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)

export type Data = {
	version: number,
	xp: number,
	wins: number,
	kills: number,
	matches: number,
	damage: number,
	topFive: number,
	bestKills: number,
	favoriteLegend: string,
}

export type MatchSummary = {
	placement: number,
	won: boolean,
	kills: number,
	knocks: number,
	damage: number,
	revives: number,
	respawns: number,
	legend: string,
}

export type XpResult = {
	gained: number,
	level: number,
	levelUp: boolean,
	lines: { { label: string, xp: number } },
	saved: boolean,
}

local PlayerData = {}

local store: DataStore? = nil
local cache: { [Player]: Data } = {}
local loadFailed: { [Player]: boolean } = {}
local dirty: { [Player]: boolean } = {}
local loading: { [Player]: boolean } = {}

local function defaults(): Data
	return {
		version = 1,
		xp = 0,
		wins = 0,
		kills = 0,
		matches = 0,
		damage = 0,
		topFive = 0,
		bestKills = 0,
		favoriteLegend = "",
	}
end

function PlayerData.levelFor(xp: number): number
	return math.floor(xp / Config.XP_PER_LEVEL) + 1
end

local function keyFor(player: Player): string
	return "u_" .. player.UserId
end

local function publish(player: Player, data: Data)
	if not player.Parent then
		return
	end
	local level = PlayerData.levelFor(data.xp)
	player:SetAttribute("Level", level)
	player:SetAttribute("XP", data.xp)
	player:SetAttribute("XPInLevel", data.xp % Config.XP_PER_LEVEL)
	player:SetAttribute("Wins", data.wins)
	player:SetAttribute("TotalKills", data.kills)
	player:SetAttribute("Matches", data.matches)

	local stats = player:FindFirstChild("leaderstats")
	if not stats then
		local folder = Instance.new("Folder")
		folder.Name = "leaderstats"
		local lvl = Instance.new("IntValue")
		lvl.Name = "Level"
		lvl.Parent = folder
		local wins = Instance.new("IntValue")
		wins.Name = "Wins"
		wins.Parent = folder
		folder.Parent = player
		stats = folder
	end
	local lvlValue = (stats :: Instance):FindFirstChild("Level")
	local winValue = (stats :: Instance):FindFirstChild("Wins")
	if lvlValue and lvlValue:IsA("IntValue") then
		lvlValue.Value = level
	end
	if winValue and winValue:IsA("IntValue") then
		winValue.Value = data.wins
	end
end

-- Loads (or creates) a player's data. Yields.
function PlayerData.load(player: Player): Data
	local existing = cache[player]
	if existing then
		return existing
	end
	loading[player] = true
	local data = defaults()
	local success = false
	if store then
		local key = keyFor(player)
		for attempt = 1, 3 do
			local ok, result = pcall(function()
				return (store :: DataStore):GetAsync(key)
			end)
			if ok then
				success = true
				if type(result) == "table" then
					for k, v in result do
						if (data :: any)[k] ~= nil and type(v) == type((data :: any)[k]) then
							(data :: any)[k] = v
						end
					end
				end
				break
			end
			warn(`[PlayerData] load attempt {attempt} failed for {player.Name}: {result}`)
			task.wait(attempt)
		end
	end
	loadFailed[player] = not success
	loading[player] = nil
	cache[player] = data
	publish(player, data)
	return data
end

function PlayerData.get(player: Player): Data?
	return cache[player]
end

function PlayerData.save(player: Player)
	local data = cache[player]
	if not store or not data or loadFailed[player] or not dirty[player] then
		return
	end
	local key = keyFor(player)
	for attempt = 1, 3 do
		local ok, err = pcall(function()
			(store :: DataStore):UpdateAsync(key, function(_old)
				return data
			end)
		end)
		if ok then
			dirty[player] = nil
			return
		end
		warn(`[PlayerData] save attempt {attempt} failed for {player.Name}: {err}`)
		task.wait(attempt)
	end
end

function PlayerData.setFavoriteLegend(player: Player, legendId: string)
	local data = cache[player]
	if data and data.favoriteLegend ~= legendId then
		data.favoriteLegend = legendId
		dirty[player] = true
	end
end

-- Adds a finished match to the player's record and returns the XP breakdown.
function PlayerData.recordMatch(player: Player, summary: MatchSummary): XpResult
	local data = cache[player] or defaults()
	local xp = Config.XP
	local lines: { { label: string, xp: number } } = {}
	local function add(label: string, amount: number)
		if amount > 0 then
			table.insert(lines, { label = label, xp = amount })
		end
	end
	add("Match played", xp.MATCH)
	add(`Kills x{summary.kills}`, summary.kills * xp.KILL)
	add(`Knockdowns x{summary.knocks}`, summary.knocks * xp.KNOCK)
	add(`Revives x{summary.revives}`, summary.revives * xp.REVIVE)
	add(`Respawns x{summary.respawns}`, summary.respawns * xp.RESPAWN)
	add(`Damage {math.floor(summary.damage)}`, math.floor(summary.damage / 100) * xp.DAMAGE_PER_100)
	if summary.won then
		add("Champions!", xp.WIN)
	elseif summary.placement > 0 and summary.placement <= 5 then
		add("Top five", xp.TOP_FIVE)
	end
	local gained = 0
	for _, line in lines do
		gained += line.xp
	end
	local before = PlayerData.levelFor(data.xp)
	data.xp += gained
	data.matches += 1
	data.kills += summary.kills
	data.damage += math.floor(summary.damage)
	data.bestKills = math.max(data.bestKills, summary.kills)
	if summary.won then
		data.wins += 1
	end
	if summary.placement > 0 and summary.placement <= 5 then
		data.topFive += 1
	end
	dirty[player] = true
	publish(player, data)
	local after = PlayerData.levelFor(data.xp)
	return {
		gained = gained,
		level = after,
		levelUp = after > before,
		lines = lines,
		saved = store ~= nil and not loadFailed[player],
	}
end

function PlayerData.release(player: Player)
	PlayerData.save(player)
	cache[player] = nil
	loadFailed[player] = nil
	dirty[player] = nil
end

function PlayerData.init()
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(Config.DATASTORE_NAME)
	end)
	if ok then
		store = result
	else
		warn("[PlayerData] DataStores unavailable, progress won't save this session:", result)
	end
end

function PlayerData.start()
	task.spawn(function()
		while true do
			task.wait(Config.AUTOSAVE_SECONDS)
			for _, player in Players:GetPlayers() do
				task.spawn(PlayerData.save, player)
			end
		end
	end)
	game:BindToClose(function()
		local pending = 0
		for _, player in Players:GetPlayers() do
			pending += 1
			task.spawn(function()
				PlayerData.save(player)
				pending -= 1
			end)
		end
		local started = os.clock()
		while pending > 0 and os.clock() - started < 25 do
			task.wait(0.1)
		end
	end)
end

return PlayerData
