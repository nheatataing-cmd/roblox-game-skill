--!strict
-- Colors, fonts and tiny constructors for building UI in code.

local Theme = {}

Theme.colors = {
	bg = Color3.fromRGB(10, 12, 16),
	panel = Color3.fromRGB(18, 21, 27),
	panelLight = Color3.fromRGB(32, 36, 44),
	line = Color3.fromRGB(60, 66, 78),
	text = Color3.fromRGB(240, 238, 232),
	dim = Color3.fromRGB(150, 153, 160),
	accent = Color3.fromRGB(255, 106, 61),
	good = Color3.fromRGB(110, 220, 120),
	info = Color3.fromRGB(120, 190, 255),
	warn = Color3.fromRGB(255, 196, 70),
	bad = Color3.fromRGB(240, 70, 60),
	health = Color3.fromRGB(238, 238, 238),
	healthLow = Color3.fromRGB(240, 84, 70),
	teammate = Color3.fromRGB(90, 200, 255),
	enemy = Color3.fromRGB(255, 70, 60),
	ring = Color3.fromRGB(255, 92, 48),
	ringNext = Color3.fromRGB(255, 255, 255),
}

local FAMILY = "rbxasset://fonts/families/GothamSSm.json"
Theme.fonts = {
	regular = Font.new(FAMILY, Enum.FontWeight.Regular),
	medium = Font.new(FAMILY, Enum.FontWeight.Medium),
	bold = Font.new(FAMILY, Enum.FontWeight.Bold),
	heavy = Font.new(FAMILY, Enum.FontWeight.Heavy),
}

-- Instance.new with properties and children. Parent is set last.
function Theme.make(className: string, props: { [string]: any }?, children: { Instance }?): any
	local inst: any = Instance.new(className :: any)
	local parent: Instance? = nil
	if props then
		for key, value in props do
			if key == "Parent" then
				parent = value
			else
				inst[key] = value
			end
		end
	end
	if children then
		for _, child in children do
			child.Parent = inst
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

function Theme.corner(parent: Instance, radius: number?): UICorner
	return Theme.make("UICorner", { CornerRadius = UDim.new(0, radius or 6), Parent = parent })
end

function Theme.round(parent: Instance): UICorner
	return Theme.make("UICorner", { CornerRadius = UDim.new(0.5, 0), Parent = parent })
end

function Theme.stroke(parent: Instance, color: Color3?, thickness: number?, transparency: number?): UIStroke
	return Theme.make("UIStroke", {
		Color = color or Theme.colors.line,
		Thickness = thickness or 1,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = parent,
	})
end

function Theme.padding(parent: Instance, px: number)
	Theme.make("UIPadding", {
		PaddingTop = UDim.new(0, px),
		PaddingBottom = UDim.new(0, px),
		PaddingLeft = UDim.new(0, px),
		PaddingRight = UDim.new(0, px),
		Parent = parent,
	})
end

function Theme.list(parent: Instance, padding: number?, horizontal: boolean?, align: Enum.HorizontalAlignment?): UIListLayout
	return Theme.make("UIListLayout", {
		Padding = UDim.new(0, padding or 4),
		FillDirection = if horizontal then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical,
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = align or Enum.HorizontalAlignment.Left,
		Parent = parent,
	})
end

function Theme.frame(parent: Instance, props: { [string]: any }?): Frame
	local f = Theme.make("Frame", {
		BackgroundColor3 = Theme.colors.panel,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Parent = parent,
	})
	if props then
		for k, v in props do
			(f :: any)[k] = v
		end
	end
	return f
end

function Theme.text(parent: Instance, text: string, size: number, props: { [string]: any }?): TextLabel
	local label = Theme.make("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		TextSize = size,
		FontFace = Theme.fonts.bold,
		TextColor3 = Theme.colors.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		Size = UDim2.new(1, 0, 0, size + 4),
		Parent = parent,
	})
	if props then
		for k, v in props do
			(label :: any)[k] = v
		end
	end
	return label
end

function Theme.button(parent: Instance, text: string, props: { [string]: any }?, onClick: (() -> ())?): TextButton
	local b = Theme.make("TextButton", {
		AutoButtonColor = true,
		BackgroundColor3 = Theme.colors.panelLight,
		BorderSizePixel = 0,
		Text = text,
		TextSize = 16,
		FontFace = Theme.fonts.bold,
		TextColor3 = Theme.colors.text,
		Size = UDim2.fromOffset(160, 38),
		Parent = parent,
	})
	Theme.corner(b, 6)
	if props then
		for k, v in props do
			(b :: any)[k] = v
		end
	end
	if onClick then
		b.Activated:Connect(onClick)
	end
	return b
end

export type Bar = { frame: Frame, fill: Frame, set: (number, Color3?) -> () }

-- A horizontal fill bar. set(fraction, color?)
function Theme.bar(parent: Instance, props: { [string]: any }?, color: Color3?): Bar
	local frame = Theme.frame(parent, {
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
	})
	if props then
		for k, v in props do
			(frame :: any)[k] = v
		end
	end
	local fill = Theme.make("Frame", {
		BackgroundColor3 = color or Theme.colors.health,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Parent = frame,
	})
	local function set(fraction: number, newColor: Color3?)
		fill.Size = UDim2.fromScale(math.clamp(fraction, 0, 1), 1)
		if newColor then
			fill.BackgroundColor3 = newColor
		end
	end
	return { frame = frame, fill = fill, set = set }
end

function Theme.fmtTime(seconds: number): string
	local s = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", s // 60, s % 60)
end

-- A straight line between two points inside a container (offset pixels).
function Theme.line(parent: Instance, color: Color3, thickness: number): Frame
	return Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(0, thickness),
		Parent = parent,
	})
end

function Theme.placeLine(line: Frame, a: Vector2, b: Vector2)
	local d = b - a
	local mid = (a + b) / 2
	line.Position = UDim2.fromOffset(mid.X, mid.Y)
	line.Size = UDim2.fromOffset(d.Magnitude, line.Size.Y.Offset)
	line.Rotation = math.deg(math.atan2(d.Y, d.X))
end

-- An outlined circle (used for the ring on maps).
function Theme.circle(parent: Instance, color: Color3, thickness: number): Frame
	local f = Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = parent,
	})
	Theme.round(f)
	Theme.make("UIStroke", { Color = color, Thickness = thickness, Parent = f })
	return f
end

return Theme
