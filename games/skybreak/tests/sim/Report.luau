--!nocheck
-- Collects everything the simulated game did wrong: script errors, warnings,
-- bad remote payloads, infinite yields. Duplicates are counted, not repeated.

local Sched = require("./Sched")

local Report = {}

local entries = {} -- key -> entry
local order = {} -- entries in first-seen order
Report.prints = {}
Report.timeline = {}
Report.echo = false

local KINDS = {
	error = "Script errors",
	payload = "Remote payload problems",
	yield = "Infinite yields",
	warn = "Warnings (warn() calls)",
	suspicious = "Suspicious behaviour",
	sim = "Simulator gaps (not game bugs)",
}
Report.KINDS = KINDS

local function contextName(ctx)
	if not ctx then
		return "engine"
	end
	return ctx.name or "?"
end

-- "src/x.luau:12" for a stack line that points at game code, else nil
local function gameFrame(line)
	local file, lineNo = line:match('%[string "(src/[^"]+)"%]:(%d+)')
	if not file then
		file, lineNo = line:match("(src/[%w_/%.]+):(%d+)")
	end
	return file and (file .. ":" .. lineNo) or nil
end

-- Keeps only stack lines that point at game code.
local function gameFrames(trace)
	local out = {}
	for line in tostring(trace or ""):gmatch("[^\n]+") do
		local frame = gameFrame(line)
		if frame and not table.find(out, frame) then
			table.insert(out, frame)
		end
	end
	return out
end
Report.gameFrames = gameFrames

-- Strips Lune's embedded stack dumps and noise from an error message.
local function clean(message)
	message = message:gsub("\nstack traceback:.*$", ""):gsub("\n%[Stack Begin%].*$", "")
	message = message:gsub("^runtime error: ", "")
	return (message:gsub("%s+$", ""))
end

-- First frame of the trace that is Lua code (not [C] or Lune internals).
local function firstLuaFrame(trace)
	for line in tostring(trace or ""):gmatch("[^\n]+") do
		if not line:find("[C]", 1, true) and not line:find("__mlua", 1, true) and not line:match("^stack traceback") and line:find(":%d+") then
			return line
		end
	end
	return nil
end

-- Game bug or simulator bug? An error whose message starts at a game file is
-- the game's (the simulator raises Roblox-style errors at the caller's line).
local function classify(kind, message, trace)
	if kind ~= "error" then
		return kind
	end
	if message:find("[sim gap]", 1, true) then
		return "sim"
	end
	if message:match("^src/") then
		return kind
	end
	local first = firstLuaFrame(trace) or firstLuaFrame(message) or ""
	if first:find("tests/sim/", 1, true) then
		return "sim"
	end
	return kind
end

function Report.add(kind, ctx, message, trace)
	message = clean(tostring(message))
	kind = classify(kind, message, trace)
	local frames = gameFrames(trace)
	local key = kind .. "|" .. message .. "|" .. (frames[1] or "")
	local e = entries[key]
	if e then
		e.count += 1
		e.lastTime = Sched.now
		return e
	end
	e = {
		kind = kind,
		context = contextName(ctx),
		message = message,
		frames = frames,
		trace = trace,
		count = 1,
		time = Sched.now,
		lastTime = Sched.now,
	}
	entries[key] = e
	table.insert(order, e)
	if Report.echo then
		print(string.format("[%7.2fs] %s (%s): %s", Sched.now, kind, e.context, message))
		if frames[1] then
			print("            at " .. table.concat(frames, " < ", 1, math.min(#frames, 4)))
		end
	end
	return e
end

function Report.mark(text)
	table.insert(Report.timeline, string.format("%7.1fs  %s", Sched.now, text))
	if Report.echo then
		print(string.format("[%7.2fs] -- %s", Sched.now, text))
	end
end

function Report.count(kind)
	local n = 0
	for _, e in order do
		if kind == nil or e.kind == kind then
			n += 1
		end
	end
	return n
end

function Report.entries()
	return order
end

function Report.print(options)
	options = options or {}
	print("")
	print("== Timeline")
	for _, line in Report.timeline do
		print("  " .. line)
	end
	for _, kind in { "error", "payload", "yield", "suspicious", "warn", "sim" } do
		local list = {}
		for _, e in order do
			if e.kind == kind then
				table.insert(list, e)
			end
		end
		if #list > 0 then
			print("")
			print(`== {KINDS[kind]} ({#list})`)
			for i, e in list do
				print(string.format("%2d. [%s, first at %.1fs, x%d] %s", i, e.context, e.time, e.count, e.message))
				if #e.frames > 0 then
					print("      at " .. table.concat(e.frames, "\n         ", 1, math.min(#e.frames, options.frames or 6)))
				elseif options.fullTrace and e.trace then
					print(e.trace)
				end
			end
		end
	end
end

return Report
