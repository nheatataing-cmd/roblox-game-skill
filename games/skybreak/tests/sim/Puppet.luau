--!nocheck
-- Puppet teammates for scenario runs: players with no client code. They act
-- through the same remotes and prompts a client would use, but get around by
-- teleporting, since their movement isn't what the scenario tests.

local roblox = require("@lune/roblox")
local Proxy = require("./Proxy")
local Sched = require("./Sched")
local Report = require("./Report")

local Vector3, CFrame = roblox.Vector3, roblox.CFrame

local Puppet = {}
Puppet.__index = Puppet

function Puppet.new(engine, player, buddy)
	return setmetatable({ E = engine, player = player, buddy = buddy, revives = 0, busyUntil = 0 }, Puppet)
end

function Puppet:character()
	local c = self.player.Character
	if c and not Proxy.destroyed[c] and c.Parent then
		return c
	end
	return nil
end

function Puppet:teleport(position)
	local c = self:character()
	if c then
		Proxy.pivotTo(c, CFrame.new(position + Vector3.new(0, 3, 0)))
	end
end

local function rootOf(model)
	local r = model and model:FindFirstChild("HumanoidRootPart")
	return if r and not Proxy.destroyed[r] then r else nil
end

function Puppet:update()
	if Sched.now < self.busyUntil then
		return
	end
	local p, buddy = self.player, self.buddy
	if p:GetAttribute("InMatch") ~= true or p:GetAttribute("State") ~= "Alive" or p:GetAttribute("Aboard") == true then
		return
	end
	-- (no client, so nothing resets the Move attribute after landing; don't
	-- wait for it)
	if not self:character() then
		return
	end
	if buddy:GetAttribute("SquadId") ~= p:GetAttribute("SquadId") then
		return
	end
	local state = buddy:GetAttribute("State")

	-- first knock: walk over and revive
	if state == "Downed" and self.revives == 0 then
		local root = rootOf(buddy.Character)
		if root then
			self:teleport(root.CFrame.Position + Vector3.new(2.5, 0, 0))
			self.E.puppetFire(p, "Revive", "start", Proxy.wrap(buddy.Character))
			self.revives += 1
			self.busyUntil = Sched.now + 1
			Report.mark(`{p.Name} is reviving {buddy.Name}`)
		end
		return
	end

	-- dead: fetch the banner from the death box
	local banners = p:GetAttribute("BannerCount") or 0
	if state == "Dead" and banners == 0 then
		local dynamic = self.E.workspace:FindFirstChild("Dynamic")
		local folder = dynamic and dynamic:FindFirstChild("DeathBoxes")
		for _, box in if folder then folder:GetChildren() else {} do
			if box:GetAttribute("HasBanner") == true and box:GetAttribute("SquadId") == p:GetAttribute("SquadId") then
				self:teleport(Proxy.pivotOf(box).Position + Vector3.new(3, 0, 0))
				self.E.puppetFire(p, "RetrieveBanner", box:GetAttribute("BoxId"))
				-- retrieving takes a few seconds; asking again restarts it
				self.busyUntil = Sched.now + 5
				Report.mark(`{p.Name} is retrieving a banner from {box:GetAttribute("Owner")}'s box`)
				return
			end
		end
	end

	-- carrying a banner: take it to a beacon
	if banners > 0 then
		for beacon in self.E.tagged("RespawnBeacon") do
			if beacon:GetAttribute("Used") ~= true then
				local prompt = beacon:FindFirstChildWhichIsA("ProximityPrompt", true)
				local pos = prompt and self.E.promptPosition(prompt)
				if pos then
					self:teleport(pos + Vector3.new(2, 0, 0))
					self.E.puppetPrompt(p, prompt)
					self.busyUntil = Sched.now + prompt.HoldDuration + 2
					Report.mark(`{p.Name} is using a respawn beacon`)
					return
				end
			end
		end
	end
end

return Puppet
