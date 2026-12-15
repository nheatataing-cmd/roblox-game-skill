--!strict
-- Client entry point: builds the screen GUI and starts every controller.

local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")

local player = Players.LocalPlayer
local Controllers = script.Parent:WaitForChild("Controllers")
local UI = script.Parent:WaitForChild("UI")

local State = require(Controllers:WaitForChild("State"))
local CameraController = require(Controllers:WaitForChild("CameraController"))
local MovementController = require(Controllers:WaitForChild("MovementController"))
local EffectsController = require(Controllers:WaitForChild("EffectsController"))
local WeaponController = require(Controllers:WaitForChild("WeaponController"))
local AbilityController = require(Controllers:WaitForChild("AbilityController"))
local InteractController = require(Controllers:WaitForChild("InteractController"))
local WorldVisuals = require(Controllers:WaitForChild("WorldVisuals"))
local HUD = require(UI:WaitForChild("HUD"))
local MapUI = require(UI:WaitForChild("MapUI"))
local Menus = require(UI:WaitForChild("Menus"))

-- Our own weapon slots and health bars replace these. Resetting would let
-- players skip a knockdown, so the reset button goes too.
task.spawn(function()
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
	end)
	for _ = 1, 20 do
		local ok = pcall(function()
			StarterGui:SetCore("ResetButtonCallback", false)
		end)
		if ok then
			break
		end
		task.wait(0.5)
	end
end)

local gui = Instance.new("ScreenGui")
gui.Name = "Skybreak"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = player:WaitForChild("PlayerGui")
State.gui = gui

State.init()
CameraController.init()
MovementController.init()
EffectsController.init()
WeaponController.init()
AbilityController.init()
InteractController.init()
WorldVisuals.init()
HUD.init(gui)
MapUI.init(gui)
Menus.init(gui)
