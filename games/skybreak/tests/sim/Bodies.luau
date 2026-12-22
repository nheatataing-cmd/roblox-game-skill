--!nocheck
-- Watches bodies while the playtest runs, for things that go wrong without an
-- error message: a pose or flinch that never reaches the joints, an offset
-- that piles up or stays behind, a dead body still held together by animated
-- joints or by something that keeps it upright.

local Vector3 = require("@lune/roblox").Vector3
local Report = require("./Report")
local Sched = require("./Sched")
local Proxy = require("./Proxy")

local Bodies = { ragdolls = 0, posed = 0, flinches = 0, dressed = 0, hurtInView = 0 }
-- how far away the server still tells players about a hit is 350; stay inside
local VIEW = 300

local watched = {} -- model -> { joints, downedAt, calmAt, ragdollAt, audited, flinching }

local MOVERS = { "AlignOrientation", "AlignPosition", "AngularVelocity", "LinearVelocity", "LineForce", "Torque", "VectorForce" }
local ROOTS = { Root = true, RootJoint = true }

local function problem(model, what)
	Report.add("suspicious", nil, `{model.Name}: {what}`)
end

-- Rotation of a joint's Transform in degrees.
local function bend(joint)
	local t, ok = Proxy.get(joint, "Transform")
	if not ok or not t then
		return 0
	end
	local _, _, _, a, _, _, _, b, _, _, _, c = t:GetComponents()
	return math.deg(math.acos(math.clamp((a + b + c - 1) / 2, -1, 1)))
end

local function ends(joint)
	if joint:IsA("Motor6D") then
		return joint.Part0, joint.Part1
	end
	local a0, a1 = joint.Attachment0, joint.Attachment1
	return a0 and a0.Parent, a1 and a1.Parent
end

local function jointsOf(model)
	local list = {}
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") or d:IsA("AnimationConstraint") then
			table.insert(list, d)
		end
	end
	return list
end

local function auditRagdoll(model, w)
	Bodies.ragdolls += 1
	local held = {} -- "part|part" -> true, for enabled physical joints
	for _, d in model:GetDescendants() do
		if d:IsA("BallSocketConstraint") or d:IsA("HingeConstraint") then
			local a0, a1 = d.Attachment0, d.Attachment1
			if d.Enabled and a0 and a1 and a0.Parent and a1.Parent then
				held[tostring(a0.Parent.Name) .. "|" .. tostring(a1.Parent.Name)] = true
				held[tostring(a1.Parent.Name) .. "|" .. tostring(a0.Parent.Name)] = true
			end
		elseif d:IsA("BasePart") and d.Anchored then
			problem(model, `dead body has an anchored part ({d.Name})`)
		else
			for _, class in MOVERS do
				if d:IsA(class) and d.Enabled then
					problem(model, `dead body is still pushed around by a {class}`)
				end
			end
		end
	end
	for _, joint in w.joints do
		local p0, p1 = ends(joint)
		if ROOTS[joint.Name] then
			if not joint.Enabled then
				problem(model, "ragdoll let go of its root joint")
			elseif bend(joint) > 3 then
				problem(model, "a pose was left on a dead body")
			end
		elseif p0 and p1 then
			if joint.Enabled then
				problem(model, `ragdoll still animates {joint.Name}`)
			end
			if not held[p0.Name .. "|" .. p1.Name] then
				problem(model, `nothing holds {joint.Name} together`)
			end
			for _, part in { p0, p1 } do
				local c = part:FindFirstChild("RagdollCollider")
				if not c or not c.CanCollide or c.CollisionGroup ~= "Corpse" then
					problem(model, `{part.Name} has no collider and would sink into the floor`)
				end
			end
		end
	end
end

-- The gap between two parts along `b`'s own axes. 0 means they may touch,
-- anything above is a real gap.
local function gap(a, b)
	local rel = b.CFrame:Inverse() * a.CFrame
	local h = a.Size / 2
	local x, y, z = rel.RightVector, rel.UpVector, rel.LookVector
	local reach = b.Size / 2
		+ Vector3.new(
			math.abs(x.X) * h.X + math.abs(y.X) * h.Y + math.abs(z.X) * h.Z,
			math.abs(x.Y) * h.X + math.abs(y.Y) * h.Y + math.abs(z.Y) * h.Z,
			math.abs(x.Z) * h.X + math.abs(y.Z) * h.Y + math.abs(z.Z) * h.Z
		)
	local d = rel.Position
	return math.max(math.abs(d.X) - reach.X, math.abs(d.Y) - reach.Y, math.abs(d.Z) - reach.Z, 0)
end

-- Everyone wears gear: welded to the body, sitting on it, out of the way of
-- physics and bullets. No default smiles.
local function auditGear(model)
	Bodies.dressed += 1
	local gear = model:FindFirstChild("Gear")
	if not gear then
		problem(model, "wears no gear")
		return
	end
	local pieces = {}
	for _, p in gear:GetDescendants() do
		if p:IsA("BasePart") then
			table.insert(pieces, p)
		end
	end
	if #pieces < 10 then
		problem(model, `only wears {#pieces} pieces of gear`)
	end
	for _, p in pieces do
		local weld = p:FindFirstChildOfClass("WeldConstraint")
		local limb = weld and weld.Part0
		if not limb or weld.Part1 ~= p or limb.Parent ~= model then
			problem(model, "a piece of gear isn't welded to the body")
			continue
		end
		if p.CanCollide or p.CanQuery or p.CanTouch or not p.Massless or p.Anchored then
			problem(model, `gear on {limb.Name} gets in the way of physics or bullets`)
		end
		local nearest = gap(p, limb)
		for _, other in pieces do
			if other ~= p and nearest > 0.05 then
				nearest = math.min(nearest, gap(p, other))
			end
		end
		if nearest > 0.05 then
			problem(model, string.format("gear floats %.2f studs off %s", nearest, limb.Name))
		end
	end
	local head = model:FindFirstChild("Head")
	if head and head:FindFirstChildOfClass("Decal") then
		problem(model, "still has the default face")
	end
	if model:FindFirstChildOfClass("BodyColors") then
		problem(model, "BodyColors would repaint the clothes")
	end
end

local function toughness(model, hum)
	local health, ok = Proxy.get(hum, "Health")
	return (if ok and health then health else 100) + (model:GetAttribute("Shield") or 0)
end

-- Call every few steps. chars: the engine's table of live character models.
-- syncWorn: puts a model's gear in place before it is looked at.
-- viewer: the simulated player's character, whose client draws the flinches.
function Bodies.update(chars, syncWorn, viewer)
	local now = Sched.now
	local eye = viewer and not Proxy.destroyed[viewer] and viewer:FindFirstChild("HumanoidRootPart")
	for model, rec in chars do
		local w = watched[model]
		if w and w.root and Proxy.destroyed[w.root] then
			w = nil -- another body: its limbs were replaced
		end
		if not w then
			w = { joints = jointsOf(model), calmAt = now, flinching = false, seenAt = now }
			for _, joint in w.joints do
				if ROOTS[joint.Name] then
					w.root = joint
				elseif joint.Name == "Waist" or (joint.Name == "Neck" and not w.spine) then
					w.spine = joint
				end
			end
			watched[model] = w
		end
		if not w.dressAudited and now - w.seenAt > 0.3 then
			w.dressAudited = true
			syncWorn(model)
			auditGear(model)
		end
		if model:GetAttribute("Ragdoll") == true then
			w.ragdollAt = w.ragdollAt or now
			if not w.audited and now - w.ragdollAt > 0.25 then
				w.audited = true
				auditRagdoll(model, w)
			end
			continue
		end
		local left = toughness(model, rec.hum)
		if eye and w.left and left < w.left - 8 and (eye.CFrame.Position - rec.root.CFrame.Position).Magnitude < VIEW then
			Bodies.hurtInView += 1
		end
		w.left = left
		local root, spine = w.root, w.spine
		if spine then
			local flinching = bend(spine) > 2
			if flinching and not w.flinching then
				Bodies.flinches += 1
			end
			w.flinching = flinching
		end
		if not root then
			continue
		end
		if model:GetAttribute("Downed") == true then
			w.calmAt = now
			w.downedAt = w.downedAt or now
			if now - w.downedAt > 1 and not w.posed then
				w.posed = true
				Bodies.posed += 1
				if bend(root) < 45 then
					problem(model, "is downed but still standing upright (the pose never reached the root joint)")
				end
			end
			continue
		end
		w.downedAt = nil
		w.posed = nil
		local move = model:GetAttribute("Move")
		if (move ~= nil and move ~= "stand") or w.flinching then
			w.calmAt = now
		elseif now - w.calmAt > 1.5 and now >= (w.nextCalmCheck or 0) then
			w.nextCalmCheck = now + 1
			for _, joint in w.joints do
				if bend(joint) > 3 then
					problem(model, `{joint.Name} stays bent while standing still`)
				end
			end
		end
	end
	for model in watched do
		if not chars[model] then
			watched[model] = nil
		end
	end
end

function Bodies.finish()
	Report.mark(`bodies: {Bodies.dressed} outfits and {Bodies.ragdolls} ragdolls checked, {Bodies.posed} downed poses, {Bodies.flinches} flinches from {Bodies.hurtInView} hits in view`)
	if Bodies.hurtInView >= 3 and Bodies.flinches == 0 then
		Report.add("suspicious", nil, `{Bodies.hurtInView} hits landed in view and nobody flinched: hit reactions don't reach the joints`)
	end
end

return Bodies
