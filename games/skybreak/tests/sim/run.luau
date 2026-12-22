--!nocheck
-- Headless playtest: boots the built place, adds players and plays a match.
--
--   lune run tests/sim/run.luau <place.rbxl> [options]
--
-- Options:
--   --sourcemap <file>   rojo sourcemap, so errors point at src/ files
--   --defs <file>        luau-lsp Roblox definitions, to tell real API from sim gaps
--   --seconds <n>        simulated seconds to run (default 900)
--   --live               behave like a live server (not Studio)
--   --puppets <n>        extra players without client code (default 0)
--   --seed <n>           random seed (default 1)
--   --matches <n>        play this many matches back to back (default 1)
--   --scenario respawn   three puppet teammates; the tester gets knocked,
--                        revived, killed, and brought back with a beacon
--   --leave-at <s>       the first puppet quits at this time
--   --immediate          run signal handlers immediately instead of deferred
--   --trace <s>          log the tester's position every s seconds
--   --net <names>        log these remotes (comma separated)
--   --profile            show where the time went
--   --echo               print problems as they happen
--   --prints             echo the game's print() output too

local process = require("@lune/process")

local Sched = require("./Sched")
local Engine = require("./Engine")
local Report = require("./Report")
local Autopilot = require("./Autopilot")
local Puppet = require("./Puppet")
local Bodies = require("./Bodies")

local args = process.args
local place = args[1]
if not place or place:sub(1, 2) == "--" then
	print("usage: lune run tests/sim/run.luau <place.rbxl> [--sourcemap f] [--defs f] [--seconds n] [--live] [--new-joints] [--puppets n] [--seed n] [--echo]")
	process.exit(2)
end

local options = { seconds = 900, puppets = 0, seed = 1 }
local i = 2
while i <= #args do
	local a = args[i]
	if a == "--sourcemap" then
		options.sourcemap = args[i + 1]
		i += 1
	elseif a == "--defs" then
		options.defs = args[i + 1]
		i += 1
	elseif a == "--seconds" then
		options.seconds = tonumber(args[i + 1])
		i += 1
	elseif a == "--puppets" then
		options.puppets = tonumber(args[i + 1])
		i += 1
	elseif a == "--seed" then
		options.seed = tonumber(args[i + 1])
		i += 1
	elseif a == "--live" then
		options.live = true
	elseif a == "--new-joints" then
		options.newJoints = true
	elseif a == "--echo" then
		Report.echo = true
	elseif a == "--prints" then
		options.prints = true
	elseif a == "--net" then
		options.net = {}
		for name in string.gmatch(args[i + 1], "[^,]+") do
			options.net[name] = true
		end
		i += 1
	elseif a == "--immediate" then
		Sched.immediate = true
	elseif a == "--leave-at" then
		options.leaveAt = tonumber(args[i + 1])
		i += 1
	elseif a == "--matches" then
		options.matches = tonumber(args[i + 1])
		i += 1
	elseif a == "--scenario" then
		options.scenario = args[i + 1]
		i += 1
	elseif a == "--profile" then
		options.profile = true
	elseif a == "--trace" then
		options.trace = tonumber(args[i + 1])
		i += 1
	end
	i += 1
end

math.randomseed(options.seed)
if options.profile then
	Sched.handlerProfile = {}
end
local started = os.clock()
local DT = 1 / 20

Engine.boot({
	place = place,
	sourcemap = options.sourcemap,
	apiDefinitions = options.defs,
	config = { studio = not options.live, echoPrints = options.prints == true, traceRemotes = options.net, newJoints = options.newJoints == true },
})

-- let the server boot (and build the map if the place isn't baked)
for _ = 1, 20 do
	Engine.step(DT)
end
Engine.promoteStatic({ "Map", "Lobby", "SimTerrain" })

if options.scenario == "respawn" then
	-- four humans make two squads of two, so the tester always has a human
	-- teammate who can revive them and carry their banner
	options.puppets = math.max(options.puppets, 3)
end

-- the tester owns the place, so the dev panel works in live mode too
Engine.config.creatorId = Engine.nextUserId()
local player, ctx = Engine.addPlayer("Tester", "client")
local puppets = {}
for n = 1, options.puppets do
	local p = Engine.addPlayer("Puppet" .. n, "puppet")
	table.insert(puppets, Puppet.new(Engine, p, player))
end

local pilot = Autopilot.new(Engine, player, ctx)
pilot.trace = options.trace
pilot.matches = options.matches or 1
pilot.script = options.scenario
local limit = options.seconds
local steps = 0
while Sched.now < limit do
	local t0 = os.clock()
	pilot:update()
	if options.scenario == "respawn" then
		for _, puppet in puppets do
			puppet:update()
		end
	end
	if options.leaveAt and Sched.now >= options.leaveAt and puppets[1] then
		options.leaveAt = nil
		Engine.removePlayer(puppets[1].player)
		table.remove(puppets, 1)
	end
	Engine.profile.autopilot = (Engine.profile.autopilot or 0) + os.clock() - t0
	Engine.step(DT)
	steps += 1
	if steps % 2 == 0 then
		Bodies.update(Engine.chars, Engine.syncWorn, player.Character)
	end
	if pilot.finished then
		-- let the summary and saves settle
		for _ = 1, 100 do
			Engine.step(DT)
		end
		break
	end
end

Bodies.finish()
Engine.shutdown(DT)

Report.print()
if options.profile then
	print("")
	print("== Where the time went")
	local rows = {}
	for name, t in Engine.profile do
		table.insert(rows, { name, t })
	end
	table.sort(rows, function(a, b)
		return a[2] > b[2]
	end)
	for _, r in rows do
		print(string.format("  %-30s %6.2fs", r[1], r[2]))
	end
	local World = require("./World")
	print(string.format("  rays: %d, part tests: %d", World.stats.rays, World.stats.partTests))
	print("")
	print("== Slowest game handlers")
	local handlers = {}
	for src, t in Sched.handlerProfile do
		table.insert(handlers, { src, t })
	end
	table.sort(handlers, function(a, b)
		return a[2] > b[2]
	end)
	for i = 1, math.min(15, #handlers) do
		print(string.format("  %-60s %6.2fs", handlers[i][1], handlers[i][2]))
	end
end
local errors = Report.count("error") + Report.count("payload") + Report.count("yield") + Report.count("suspicious")
print("")
print(string.format("Simulated %.0fs in %.1fs real time. %d problem(s), %d simulator gap(s), %d warning(s).", Sched.now, os.clock() - started, errors, Report.count("sim"), Report.count("warn")))
process.exit(if errors > 0 then 1 else 0)
