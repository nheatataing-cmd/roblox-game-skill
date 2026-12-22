--!nocheck
-- A scripted player for the headless playtest. It only uses the inputs a real
-- player has (keys, mouse movement, clicks on visible buttons) and reads the
-- world like a player would see it. Its job is to walk through as many code
-- paths as possible in one match, not to play well.

local roblox = require("@lune/roblox")
local Proxy = require("./Proxy")
local World = require("./World")
local Sched = require("./Sched")
local Report = require("./Report")

local Vector3, Vector2, CFrame, Enum = roblox.Vector3, roblox.Vector2, roblox.CFrame, roblox.Enum
local K = Enum.KeyCode
local M1, M2 = Enum.UserInputType.MouseButton1, Enum.UserInputType.MouseButton2

local SENSITIVITY = math.rad(0.3) -- must match CameraController
local DEFAULT_FOV = 70
local LEGENDS = { "VOLT", "HEX", "PATCH", "BASTION", "KESTREL" }

local Autopilot = {}
Autopilot.__index = Autopilot

function Autopilot.new(engine, player, ctx)
	local self = setmetatable({}, Autopilot)
	self.E = engine
	self.player = player
	self.ctx = ctx
	self.phase = nil
	self.next = {}
	self.releaseAt = {}
	self.finished = false
	self.sawPlaying = false
	self.sawEnd = false
	self.noted = {}
	self.goal = nil
	self.lastPos = nil
	self.lastProgress = 0
	self.firing = false
	self.ads = false
	self.legendIndex = 0
	return self
end

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
function Autopilot:note(key, text)
	if not self.noted[key] then
		self.noted[key] = true
		Report.mark(text or key)
	end
end

function Autopilot:every(name, interval, fn)
	local t = self.next[name]
	if t == nil or Sched.now >= t then
		self.next[name] = Sched.now + interval * (0.75 + math.random() * 0.5)
		fn()
		return true
	end
	return false
end

function Autopilot:press(key, duration)
	self.E.keyDown(self.ctx, key)
	self.releaseAt[key] = Sched.now + (duration or 0.1)
end

function Autopilot:hold(key)
	self.E.keyDown(self.ctx, key)
	self.releaseAt[key] = nil
end

function Autopilot:release(key)
	self.releaseAt[key] = nil
	self.E.keyUp(self.ctx, key)
end

function Autopilot:releaseExpired()
	for key, t in self.releaseAt do
		if Sched.now >= t then
			self.releaseAt[key] = nil
			self.E.keyUp(self.ctx, key)
		end
	end
end

function Autopilot:setFiring(on)
	if on ~= self.firing then
		self.firing = on
		if on then
			self.E.mouseDown(self.ctx, M1)
		else
			self.E.mouseUp(self.ctx, M1)
		end
	end
end

function Autopilot:setAds(on)
	if on ~= self.ads then
		self.ads = on
		if on then
			self.E.mouseDown(self.ctx, M2)
		else
			self.E.mouseUp(self.ctx, M2)
		end
	end
end

function Autopilot:character()
	return self.player.Character
end

function Autopilot:root()
	local c = self.player.Character
	local r = c and c:FindFirstChild("HumanoidRootPart")
	if r and not Proxy.destroyed[r] then
		return r
	end
	return nil
end

function Autopilot:position()
	local r = self:root()
	return r and r.CFrame.Position
end

function Autopilot:camera()
	return self.ctx.camera
end

-- Turns the camera toward a world point using mouse movement.
function Autopilot:aimAt(point)
	local cam = self:camera()
	if not cam then
		return
	end
	local cf = cam.CFrame
	local d = point - cf.Position
	if d.Magnitude < 1e-3 then
		return
	end
	d = d.Unit
	local look = cf.LookVector
	local yaw = math.atan2(-look.X, -look.Z)
	local pitch = math.asin(math.clamp(look.Y, -1, 1))
	local wantYaw = math.atan2(-d.X, -d.Z)
	local wantPitch = math.asin(math.clamp(d.Y, -1, 1))
	local dyaw = (yaw - wantYaw + math.pi) % (2 * math.pi) - math.pi
	local dpitch = pitch - wantPitch
	local sens = SENSITIVITY * (cam.FieldOfView / DEFAULT_FOV)
	self.E.look(self.ctx, dyaw / sens, dpitch / sens)
end

function Autopilot:lookPitch(target)
	local cam = self:camera()
	if not cam then
		return
	end
	local pitch = math.asin(math.clamp(cam.CFrame.LookVector.Y, -1, 1))
	local sens = SENSITIVITY * (cam.FieldOfView / DEFAULT_FOV)
	self.E.look(self.ctx, 0, (pitch - target) / sens)
end

-- Walks toward a world point (camera-relative move vector, like WASD).
function Autopilot:walkToward(point)
	local pos = self:position()
	local cam = self:camera()
	if not pos or not cam then
		return
	end
	local w = Vector3.new(point.X - pos.X, 0, point.Z - pos.Z)
	if w.Magnitude < 1 then
		self.E.move(self.ctx, Vector3.zero)
		return
	end
	w = w.Unit
	local f = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
	local r = Vector3.new(cam.CFrame.RightVector.X, 0, cam.CFrame.RightVector.Z)
	f = if f.Magnitude > 1e-3 then f.Unit else Vector3.new(0, 0, -1)
	r = if r.Magnitude > 1e-3 then r.Unit else Vector3.new(1, 0, 0)
	self.E.move(self.ctx, Vector3.new(w:Dot(r), 0, -w:Dot(f)))
end

function Autopilot:stop()
	self.E.move(self.ctx, Vector3.zero)
end

function Autopilot:gui()
	local pg = self.player:FindFirstChildOfClass("PlayerGui")
	return pg and pg:FindFirstChild("Skybreak")
end

-- Visible buttons, refreshed at most four times a second.
function Autopilot:visibleButtons()
	local cache = self.buttonCache
	if cache and Sched.now - cache.at < 0.25 then
		return cache.list
	end
	local gui = self:gui()
	local list = {}
	if gui then
		for _, d in gui:GetDescendants() do
			if d:IsA("GuiButton") and self.E.isVisible(d) then
				table.insert(list, d)
			end
		end
	end
	self.buttonCache = { at = Sched.now, list = list }
	return list
end

function Autopilot:buttons(predicate)
	local out = {}
	for _, d in self:visibleButtons() do
		if not Proxy.destroyed[d] and d.Parent and predicate(d) then
			table.insert(out, d)
		end
	end
	return out
end

local function labelText(button)
	local texts = {}
	if button:IsA("TextButton") and button.Text ~= "" then
		table.insert(texts, button.Text)
	end
	for _, d in button:GetDescendants() do
		if d:IsA("TextLabel") then
			table.insert(texts, d.Text)
		end
	end
	return table.concat(texts, " | ")
end

function Autopilot:click(button)
	self.E.click(self.ctx, button)
end

function Autopilot:mySquad()
	return self.player:GetAttribute("SquadId")
end

-- Closest living enemy we can see, as (model, aim point, distance). The
-- search runs five times a second; in between the last answer is reused.
function Autopilot:target(range)
	local cache = self.targetCache
	if cache and Sched.now - cache.at < 0.2 and cache.range == range then
		local model = cache.model
		if model and not Proxy.destroyed[model] and model.Parent then
			local torso = model:FindFirstChild("UpperTorso") or model:FindFirstChild("HumanoidRootPart")
			if torso then
				local pos = self:position()
				local point = torso.CFrame.Position
				return model, point, if pos then (point - pos).Magnitude else cache.distance
			end
		end
		if not model then
			return nil
		end
	end
	local model, point, distance = self:findTarget(range)
	self.targetCache = { at = Sched.now, range = range, model = model, distance = distance }
	return model, point, distance
end

function Autopilot:findTarget(range)
	local pos = self:position()
	local cam = self:camera()
	if not pos or not cam then
		return nil
	end
	local mine = self:mySquad()
	local myChar = self:character()
	local best, bestPoint, bestD = nil, nil, range
	for model, rec in self.E.chars do
		if model ~= myChar and not Proxy.destroyed[rec.root] then
			local squad = model:GetAttribute("SquadId")
			local alive = (Proxy.get(rec.hum, "Health") or 0) > 0
			if alive and (squad == nil or squad == 0 or squad ~= mine) then
				local torso = model:FindFirstChild("UpperTorso") or rec.root
				local point = torso.CFrame.Position
				local d = (point - pos).Magnitude
				if d < bestD then
					local from = cam.CFrame.Position
					local hit = World.raycast(from, point - from, { set = { [myChar] = true }, include = false, context = self.ctx })
					if hit and Proxy.real(hit.Instance) and Proxy.real(hit.Instance):IsDescendantOf(model) then
						best, bestPoint, bestD = model, point, d
					end
				end
			end
		end
	end
	return best, bestPoint, bestD
end

function Autopilot:nearestPrompt(range)
	local pos = self:position()
	if not pos then
		return nil
	end
	local best, bestD = nil, range
	for prompt in self.E.prompts do
		if not Proxy.destroyed[prompt] and not self.ignoredPrompts[prompt] then
			local p = self.E.cachedPromptPosition(prompt)
			if p and (p - pos).Magnitude < bestD and not prompt.Enabled then
				p = nil
			end
			if p then
				local d = (p - pos).Magnitude
				if d < bestD then
					best, bestD = prompt, d
				end
			end
		end
	end
	return best, bestD
end

--------------------------------------------------------------------------------
-- Phases
--------------------------------------------------------------------------------
function Autopilot:pickLegend()
	if self.picked then
		return
	end
	local buttons = self:buttons(function(b)
		local text = labelText(b)
		for _, name in LEGENDS do
			if text:find(name, 1, true) then
				return true
			end
		end
		return false
	end)
	if #buttons > 0 then
		local b = buttons[math.random(1, #buttons)]
		self:click(b)
		self.picked = true
		self:note("legend" .. tostring(self.matchCount), "clicked legend card: " .. labelText(b):match("^[^|]*"))
	end
end

-- Changes legend at the lobby kiosk, once. The countdown is too short to walk
-- there, so we get put in front of it; the rest goes through the real prompt
-- and menu. Returns true while busy.
function Autopilot:kiosk()
	local step = self.kioskStep or "go"
	if step == "done" then
		return false
	end
	if step == "check" then
		if Sched.now < self.kioskCheckAt then
			return false
		end
		self.kioskStep = "done"
		local character = self:character()
		local got = character and character:GetAttribute("Legend")
		if string.upper(tostring(got)) ~= self.kioskWant then
			Report.add("suspicious", nil, `kiosk: clicked {self.kioskWant} but the character is {tostring(got)}`)
		end
		return false
	end
	if step == "go" and (Sched.now < 3 or self.next.closeTab) then
		return false -- not while the inventory is open
	end
	self.kioskSince = self.kioskSince or Sched.now
	if Sched.now > self.kioskSince + 5 then
		self.kioskStep = "done"
		Report.add("suspicious", nil, "kiosk: could not change legend (stuck at step " .. step .. ")")
		return false
	end
	self:stop()
	if step == "go" then
		for prompt in self.E.prompts do
			if not Proxy.destroyed[prompt] and prompt.Name == "ChooseLegend" then
				local p = self.E.promptPosition(prompt)
				Proxy.pivotTo(self:character(), CFrame.new(p.X, self:position().Y, p.Z + 6))
				self.kioskPrompt = prompt
				self.kioskStep = "press"
				return true
			end
		end
	elseif step == "press" then
		if self.ctx.prompts.shown[self.kioskPrompt] then
			self:press(K.E, 0.1)
			self.kioskStep = "choose"
		end
	elseif step == "choose" then
		local cards = self:buttons(function(b)
			return labelText(b):find("CLICK TO SWITCH", 1, true) ~= nil
		end)
		if #cards > 0 then
			local card = cards[math.random(1, #cards)]
			local text = labelText(card)
			for _, name in LEGENDS do
				if text:find(name, 1, true) then
					self.kioskWant = name
				end
			end
			self:click(card)
			Report.mark(`kiosk: switched to {self.kioskWant}`)
			self.kioskStep = "check"
			self.kioskCheckAt = Sched.now + 1.5
		end
	end
	return true
end

function Autopilot:lobby()
	self:setFiring(false)
	self:setAds(false)
	local pos = self:position()
	if not pos then
		return
	end
	if self:kiosk() then
		return
	end
	-- try the UI once per lobby visit
	self:every("lobbyUi", 9, function()
		self:press(K.Tab, 0.05)
		self.next.closeTab = Sched.now + 1
	end)
	if self.next.closeTab and Sched.now >= self.next.closeTab then
		self.next.closeTab = nil
		self:press(K.Tab, 0.05)
	end
	-- shoot whatever dummy is in view
	local target, point = self:target(60)
	if target then
		self:aimAt(point)
		self:setFiring(math.floor(Sched.now * 2) % 3 ~= 0)
		self:note("lobbyShoot", "shooting a lobby target")
	end
	-- walk to the nearest prompt (weapon racks, kiosk) and press E
	local prompt = self:nearestPrompt(80)
	if prompt then
		self:walkToward(self.E.promptPosition(prompt))
		if self.ctx.prompts.shown[prompt] then
			self:every("lobbyE", 1.5, function()
				self:press(K.E, prompt.HoldDuration + 0.2)
				self.ignoredPrompts[prompt] = true
			end)
		end
	else
		self:every("wander", 3, function()
			self.wanderDir = Vector3.new(math.random() * 2 - 1, 0, math.random() * 2 - 1)
		end)
		if self.wanderDir then
			self:walkToward(pos + self.wanderDir * 20)
		end
	end
	self:every("lobbyKeys", 4, function()
		local keys = { K.One, K.Two, K.R, K.Three, K.H }
		self:press(keys[math.random(1, #keys)], 0.05)
	end)
end

function Autopilot:ship()
	self:stop()
	local state = self.E.game:GetService("ReplicatedStorage"):FindFirstChild("MatchState")
	local openAt = state and state:GetAttribute("ShipOpenAt") or 0
	local serverNow = self.E.config.epoch + Sched.now
	if serverNow > openAt + 3 then
		self:every("shipJump", 2, function()
			self:press(K.Space, 0.1)
			self:note("shipJump" .. tostring(self.matchCount), "pressed Space on the ship")
		end)
	end
end

function Autopilot:skydive()
	self:note("skydive" .. tostring(self.matchCount), "skydiving")
	local airborne = Sched.now - (self.skydiveStarted or Sched.now)
	-- dive first, then glide toward the ring center
	if airborne < 6 then
		self:lookPitch(math.rad(-70))
	else
		self:lookPitch(math.rad(-25))
	end
	self:press(K.W, 0.2)
end

function Autopilot:downed()
	self:setFiring(false)
	self:setAds(false)
	self:note("downed" .. tostring(self.matchCount) .. "_" .. tostring(self.knocks or 0), "player knocked down")
	if self.script == "respawn" then
		self:stop()
		return
	end
	self:press(K.W, 0.2)
end

function Autopilot:dead()
	self:setFiring(false)
	self:setAds(false)
	self:stop()
	self:note("dead" .. tostring(self.matchCount), "player eliminated, spectating")
	self:every("spectate", 4, function()
		self.E.mouseDown(self.ctx, M1)
		self.E.mouseUp(self.ctx, M1)
	end)
end

function Autopilot:fight(point, distance)
	self:aimAt(point)
	self:setAds(distance > 35)
	-- short bursts
	local t = Sched.now % 1.2
	self:setFiring(t < 0.8)
	self:note("fight" .. tostring(self.matchCount), "first fight")
	if distance < 6 then
		self:every("melee", 1, function()
			self:press(K.F, 0.05)
		end)
	end
	self:every("tactical", 8, function()
		self:press(K.Q, 0.05)
	end)
	self:every("ultimate", 15, function()
		self:press(K.Z, 0.05)
	end)
	if distance < 60 then
		self:every("grenade", 20, function()
			self:press(K.G, 0.05)
		end)
	end
	-- strafe a little
	local pos = self:position()
	if pos then
		local side = if math.floor(Sched.now / 1.5) % 2 == 0 then 1 else -1
		self.E.move(self.ctx, Vector3.new(side, 0, 0))
	end
end

function Autopilot:roam()
	self:setFiring(false)
	self:setAds(false)
	local pos = self:position()
	if not pos then
		return
	end
	local prompt, d = self:nearestPrompt(90)
	if prompt then
		local p = self.E.promptPosition(prompt)
		self:walkToward(p)
		if self.ctx.prompts.shown[prompt] then
			self:every("lootE", 0.6, function()
				self:press(K.E, prompt.HoldDuration + 0.2)
				self.promptTries[prompt] = (self.promptTries[prompt] or 0) + 1
				if self.promptTries[prompt] >= 2 then
					self.ignoredPrompts[prompt] = true
				end
				self:note("loot" .. tostring(self.matchCount), "looting with E")
			end)
		elseif d < 3 then
			self.ignoredPrompts[prompt] = true
		end
	else
		local state = self.E.game:GetService("ReplicatedStorage"):FindFirstChild("MatchState")
		local x = state and state:GetAttribute("RingX1") or 0
		local z = state and state:GetAttribute("RingZ1") or 0
		self:walkToward(Vector3.new(x, pos.Y, z))
	end
	-- sprint, slide, jump, look around
	self:hold(K.LeftShift)
	self:every("slide", 9, function()
		self:press(K.C, 0.05)
	end)
	self:every("jump", 6, function()
		self:press(K.Space, 0.15)
	end)
	-- unstick
	if not self.lastPos or (pos - self.lastPos).Magnitude > 3 then
		self.lastPos = pos
		self.lastProgress = Sched.now
	elseif Sched.now - self.lastProgress > 4 then
		self.lastProgress = Sched.now
		self.lastPos = pos
		if prompt then
			self.ignoredPrompts[prompt] = true
		end
		self:press(K.Space, 0.2)
	end
end

function Autopilot:chores()
	local hum = self.player.Character and self.player.Character:FindFirstChildOfClass("Humanoid")
	local health = hum and Proxy.get(hum, "Health") or 100
	local shield = self.player:GetAttribute("Shield") or 0
	local maxShield = self.player:GetAttribute("MaxShield") or 0
	if health < 70 or (maxShield > 0 and shield < maxShield * 0.5) then
		self:every("heal", 7, function()
			self:press(if math.random() < 0.5 then K.Four else K.Five, 0.05)
			self:note("heal" .. tostring(self.matchCount), "used a heal")
		end)
	end
	self:every("ping", 15, function()
		self:press(K.T, 0.05)
	end)
	self:every("reload", 11, function()
		self:press(K.R, 0.05)
	end)
	self:every("swap", 13, function()
		local options = { K.One, K.Two, K.Three }
		self:press(options[math.random(1, #options)], 0.05)
	end)
	self:every("wheel", 17, function()
		self.E.wheel(self.ctx, 1)
	end)
	self:every("map", 31, function()
		self:press(K.M, 0.05)
		self.next.closeMap = Sched.now + 1.5
	end)
	if self.next.closeMap and Sched.now >= self.next.closeMap then
		self.next.closeMap = nil
		-- click the map to ping somewhere, then close it
		self.E.mouseDown(self.ctx, M1)
		self.E.mouseUp(self.ctx, M1)
		self:press(K.M, 0.05)
	end
	self:every("inventory", 37, function()
		self:press(K.Tab, 0.05)
		self.next.closeInventory = Sched.now + 1.2
	end)
	if self.next.closeInventory and Sched.now >= self.next.closeInventory then
		self.next.closeInventory = nil
		local drops = self:buttons(function(b)
			local text = labelText(b)
			return text:find("Drop", 1, true) ~= nil
		end)
		if #drops > 0 and math.random() < 0.3 then
			self:click(drops[1])
			self:note("drop" .. tostring(self.matchCount), "dropped an item from the inventory")
		end
		self:press(K.Tab, 0.05)
	end
	-- death boxes: take what is offered
	local takes = self:buttons(function(b)
		local text = labelText(b)
		return text:find("Retrieve banner", 1, true) ~= nil or text:find("x%d") ~= nil or text:find("Take", 1, true) ~= nil
	end)
	if #takes > 0 then
		self:every("takeBox", 0.5, function()
			self:click(takes[1])
			self:note("box" .. tostring(self.matchCount), "took loot from a death box")
		end)
	end
end

-- Turns attribute changes into timeline entries (abilities, damage, kills).
function Autopilot:watch()
	local p = self.player
	local seen = self.seen or {}
	self.seen = seen
	local function changed(name)
		local v = p:GetAttribute(name)
		local old = seen[name]
		seen[name] = v
		return old, v
	end
	local m = tostring(self.matchCount)
	local oldT, t = changed("TacticalReadyAt")
	if oldT and t and t > oldT then
		self:note("tactical" .. m, "tactical ability used (" .. tostring(p:GetAttribute("Legend")) .. ")")
	end
	local oldU, u = changed("UltCharge")
	if oldU and u and u < oldU - 0.5 and self.phase == "Playing" then
		self:note("ultimate" .. m, "ultimate used (" .. tostring(p:GetAttribute("Legend")) .. ")")
	end
	local oldD, d = changed("Damage")
	if (oldD or 0) == 0 and d and d > 0 then
		self:note("damage" .. m, "first damage dealt")
	end
	local oldK, k = changed("Kills")
	if (oldK or 0) == 0 and k and k > 0 then
		self:note("kill" .. m, "first kill")
	end
	local oldB, b = changed("BannerCount")
	if (oldB or 0) == 0 and b and b > 0 then
		self:note("banner" .. m, "carrying a banner")
	end
	local oldS, st = changed("State")
	if oldS == "Dead" and st == "Alive" then
		Report.mark("player respawned")
	elseif oldS == "Downed" and st == "Alive" then
		Report.mark("player revived")
		self.revivedOnce = self.revivedOnce or Sched.now
	end
end

-- Dev panel (Studio): open with F2 and click buttons by label.
function Autopilot:dev(labels)
	self:press(Enum.KeyCode.F2, 0.05)
	self.devQueue = table.clone(labels)
	self.devAt = Sched.now + 0.4
end

function Autopilot:runDevQueue()
	if not self.devQueue or Sched.now < (self.devAt or 0) then
		return
	end
	local label = table.remove(self.devQueue, 1)
	if label then
		local found = self:buttons(function(b)
			return labelText(b) == label
		end)
		if #found > 0 then
			self:click(found[1])
			Report.mark("dev panel: " .. label)
		end
		self.devAt = Sched.now + 0.5
		self.buttonCache = nil
	else
		self.devQueue = nil
		self:press(Enum.KeyCode.F2, 0.05)
	end
end

--------------------------------------------------------------------------------
-- Main loop
--------------------------------------------------------------------------------
function Autopilot:update()
	self.ignoredPrompts = self.ignoredPrompts or {}
	self.promptTries = self.promptTries or {}
	self.matchCount = self.matchCount or 0
	self:releaseExpired()
	local state = self.E.game:GetService("ReplicatedStorage"):FindFirstChild("MatchState")
	local phase = state and state:GetAttribute("Phase")
	if phase ~= self.phase then
		self.phase = phase
		Report.mark("phase " .. tostring(phase))
		if phase == "LegendSelect" then
			self.picked = false
			self.matchCount += 1
			self.ignoredPrompts = {}
			self.promptTries = {}
		elseif phase == "Playing" then
			self.sawPlaying = true
		elseif phase == "Ended" then
			self.sawEnd = true
		end
	end
	if self.sawEnd and (phase == "Waiting" or phase == "Countdown") then
		self.sawEnd = false
		self.ended = (self.ended or 0) + 1
		if self.ended >= (self.matches or 1) then
			self.finished = true
			return
		end
	end
	self:watch()
	self:runDevQueue()

	local backToLobby = self:buttons(function(b)
		return labelText(b):find("Back to lobby", 1, true) ~= nil
	end)
	if #backToLobby > 0 then
		self:every("summary", 3, function()
			self:note("summary" .. tostring(self.matchCount), "summary screen: clicked Back to lobby")
			self:click(backToLobby[1])
		end)
		return
	end

	if phase == "LegendSelect" then
		self:stop()
		self:pickLegend()
		return
	end

	local inMatch = self.player:GetAttribute("InMatch") == true
	if not inMatch or phase ~= "Playing" then
		self:lobby()
		return
	end

	local myState = self.player:GetAttribute("State")
	local character = self:character()
	if self.trace then
		self:every("trace", self.trace, function()
			local r = self:root()
			local p = r and r.CFrame.Position
			local v = r and Proxy.get(r, "AssemblyLinearVelocity")
			local hum = character and character:FindFirstChildOfClass("Humanoid")
			local st = hum and self.E.hstate(hum)
			Report.mark(string.format(
				"trace pos=%s vel=%s move=%s state=%s ps=%s grounded=%s anchored=%s",
				p and string.format("%.0f,%.0f,%.0f", p.X, p.Y, p.Z) or "-",
				v and string.format("%.0f,%.0f,%.0f", v.X, v.Y, v.Z) or "-",
				tostring(character and character:GetAttribute("Move")),
				tostring(myState),
				tostring(hum and Proxy.get(hum, "PlatformStand")),
				tostring(st and st.grounded),
				tostring(r and r.Anchored)
			))
		end)
	end
	if self.player:GetAttribute("Aboard") == true then
		self.skydiveStarted = nil
		self:ship()
		return
	end
	if myState == "Dead" or not character or not self:root() then
		self:dead()
		return
	end
	if myState == "Downed" then
		self:downed()
		return
	end
	if character:GetAttribute("Move") == "skydive" then
		self.skydiveStarted = self.skydiveStarted or Sched.now
		self:skydive()
		return
	end
	self.skydiveStarted = nil
	if not self.noted["landed" .. tostring(self.matchCount)] then
		self.landedAt = Sched.now
	end
	self:note("landed" .. tostring(self.matchCount), "on the ground")
	local since = Sched.now - (self.landedAt or Sched.now)
	if self.script ~= "respawn" and since > 20 and not self.noted["devtour" .. tostring(self.matchCount)] then
		self:note("devtour" .. tostring(self.matchCount), "trying dev commands")
		self:dev({ "Full ultimate", "Purple armor", "Drop loot here", "Full heal", "Skip ring round" })
	end
	if self.script == "respawn" then
		-- knock ourselves twice: the first time a teammate revives us, the
		-- second time we bleed out and the teammate brings us back
		local knocks = self.knocks or 0
		if since > 8 and knocks == 0 then
			self.knocks = 1
			self:dev({ "Knock yourself" })
		elseif knocks == 1 and self.revivedOnce and Sched.now - self.revivedOnce > 6 then
			-- the second click lands while we're down, which finishes us
			self.knocks = 2
			self:dev({ "Knock yourself", "Knock yourself" })
		end
	end

	if self.script == "respawn" then
		self:stop()
		return
	end
	self:chores()
	local target, point, distance = self:target(150)
	if target then
		self:release(K.LeftShift)
		self:fight(point, distance)
	else
		self:roam()
	end
end

return Autopilot
