-- The feedback button and its window. A game with its own button can open the window itself, from a client script:
-- require(ReplicatedStorage:WaitForChild("GameStatsClient"):WaitForChild("FeedbackWindow")).open()
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local folder = script.Parent
local Shared = require(folder:WaitForChild("Shared"))

local FeedbackWindow = {}

local INK = Color3.fromRGB(28, 32, 36)
local SOFT = Color3.fromRGB(98, 106, 114)
local PAPER = Color3.fromRGB(255, 255, 255)
local FIELD = Color3.fromRGB(238, 241, 243)
local PICKED = Color3.fromRGB(255, 214, 92)
local SEND = Color3.fromRGB(28, 128, 92)
local BAD = Color3.fromRGB(186, 40, 48)

local MOODS = {
	{ Value = "Positive", Face = "😀", Label = "Good" },
	{ Value = "Neutral", Face = "😐", Label = "Okay" },
	{ Value = "Negative", Face = "🙁", Label = "Bad" },
}

local screen = nil
local window = nil
local parts = {}
local mood = nil
local sending = false

local function make(class, properties, children)
	local instance = Instance.new(class)
	for name, value in properties do
		if name ~= "Parent" then
			instance[name] = value
		end
	end
	for _, child in children or {} do
		child.Parent = instance
	end
	instance.Parent = properties.Parent
	return instance
end

local function rounded(radius)
	return make("UICorner", { CornerRadius = UDim.new(0, radius) })
end

local function label(properties)
	properties.BackgroundTransparency = 1
	properties.FontFace = properties.FontFace or Font.fromEnum(Enum.Font.BuilderSans)
	properties.TextColor3 = properties.TextColor3 or INK
	properties.TextWrapped = true
	return make("TextLabel", properties)
end

local function getScreen()
	if not screen then
		screen = make("ScreenGui", {
			Name = "GameStatsFeedback",
			ResetOnSpawn = false,
			DisplayOrder = 50,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
			Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
		})
	end
	return screen
end

local function say(text, color)
	parts.Note.Text = text
	parts.Note.TextColor3 = color or SOFT
end

local function setMood(value)
	mood = value
	for _, option in MOODS do
		parts[option.Value].BackgroundColor3 = if option.Value == value then PICKED else FIELD
	end
end

function FeedbackWindow.close()
	if window then
		window.Visible = false
		GuiService.SelectedObject = nil
	end
end

local function send()
	if sending then
		return
	end
	local text = string.match(parts.Box.Text, "^%s*(.-)%s*$")
	if (utf8.len(text) or 0) < Shared.MIN_FEEDBACK then
		say("Write a few words first.", BAD)
		return
	end
	sending = true
	parts.Send.Text = "Sending…"
	local ok, sent, message = pcall(function()
		return folder:WaitForChild("Feedback"):InvokeServer(text, mood)
	end)
	sending = false
	parts.Send.Text = "Send"
	if ok and sent then
		parts.Box.Text = ""
		setMood(nil)
		say("Sent. Thank you!", SEND)
		task.delay(1.6, FeedbackWindow.close)
	else
		say(if ok and type(message) == "string" then message else "It couldn't be sent. Try again.", BAD)
	end
end

local function build()
	local moods = {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalFlex = Enum.UIFlexAlignment.Fill,
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	}
	for index, option in MOODS do
		local button = make("TextButton", {
			Name = option.Value,
			LayoutOrder = index,
			Size = UDim2.new(0, 60, 1, 0),
			BackgroundColor3 = FIELD,
			AutoButtonColor = true,
			FontFace = Font.fromEnum(Enum.Font.BuilderSansMedium),
			Text = `{option.Face} {option.Label}`,
			TextColor3 = INK,
			TextSize = 18,
		}, { rounded(10) })
		button.Activated:Connect(function()
			setMood(if mood == option.Value then nil else option.Value)
		end)
		parts[option.Value] = button
		table.insert(moods, button)
	end
	parts.Box = make("TextBox", {
		Name = "Box",
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 104),
		BackgroundColor3 = FIELD,
		ClearTextOnFocus = false,
		MultiLine = true,
		TextWrapped = true,
		FontFace = Font.fromEnum(Enum.Font.BuilderSans),
		PlaceholderText = "A bug, an idea, what you love…",
		PlaceholderColor3 = SOFT,
		Text = "",
		TextColor3 = INK,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
	}, {
		rounded(10),
		make("UIPadding", {
			PaddingLeft = UDim.new(0, 12),
			PaddingRight = UDim.new(0, 12),
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
		}),
	})
	parts.Box:GetPropertyChangedSignal("Text"):Connect(function()
		local text = parts.Box.Text
		if (utf8.len(text) or 0) > Shared.MAX_FEEDBACK then
			parts.Box.Text = string.sub(text, 1, utf8.offset(text, Shared.MAX_FEEDBACK + 1) - 1)
		end
	end)
	parts.Note = label({
		Name = "Note",
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 20),
		Text = "",
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	parts.Send = make("TextButton", {
		Name = "Send",
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 46),
		BackgroundColor3 = SEND,
		FontFace = Font.fromEnum(Enum.Font.BuilderSansBold),
		Text = "Send",
		TextColor3 = PAPER,
		TextSize = 20,
	}, { rounded(10) })
	parts.Send.Activated:Connect(send)
	local close = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(40, 40),
		BackgroundTransparency = 1,
		FontFace = Font.fromEnum(Enum.Font.BuilderSansBold),
		Text = "✕",
		TextColor3 = SOFT,
		TextSize = 22,
	})
	close.Activated:Connect(FeedbackWindow.close)
	window = make("Frame", {
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -24, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = PAPER,
		Visible = false,
		Active = true,
		Parent = getScreen(),
	}, {
		rounded(16),
		make("UISizeConstraint", { MaxSize = Vector2.new(400, math.huge) }),
		make("UIPadding", {
			PaddingLeft = UDim.new(0, 18),
			PaddingRight = UDim.new(0, 18),
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 18),
		}),
		make("UIListLayout", { Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }),
		make("Frame", { Name = "Head", LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 40), BackgroundTransparency = 1 }, {
			label({
				Name = "Title",
				Size = UDim2.new(1, -44, 1, 0),
				FontFace = Font.fromEnum(Enum.Font.BuilderSansBold),
				Text = "How's the game?",
				TextSize = 24,
				TextXAlignment = Enum.TextXAlignment.Left,
			}),
			close,
		}),
		make("Frame", { Name = "Moods", LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 44), BackgroundTransparency = 1 }, moods),
		parts.Box,
		parts.Note,
		parts.Send,
		make("UIScale", { Name = "Scale" }),
	})
end

function FeedbackWindow.open()
	if not window then
		build()
	end
	if window.Visible then
		return
	end
	say("")
	-- A phone lying down is shorter than the window
	local camera = workspace.CurrentCamera
	local fits = if camera then math.clamp((camera.ViewportSize.Y - 24) / 320, 0.6, 1) else 1
	window.Scale.Scale = fits * 0.94
	window.Visible = true
	TweenService:Create(window.Scale, TweenInfo.new(0.14, Enum.EasingStyle.Quad), { Scale = fits }):Play()
	if UserInputService:GetLastInputType().Name == "Gamepad1" then
		GuiService.SelectedObject = parts.Positive
	end
end

function FeedbackWindow.showButton(side)
	local right = side == "Right"
	local button = make("TextButton", {
		Name = "Open",
		AnchorPoint = Vector2.new(if right then 1 else 0, 0.5),
		Position = UDim2.new(if right then 1 else 0, if right then -10 else 10, 0.5, 0),
		Size = UDim2.fromOffset(44, 44),
		BackgroundColor3 = PAPER,
		FontFace = Font.fromEnum(Enum.Font.BuilderSansBold),
		Text = "💬",
		TextColor3 = INK,
		TextSize = 24,
		Parent = getScreen(),
	}, { rounded(12), make("UIStroke", { Color = INK, Transparency = 0.85, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }) })
	button.Activated:Connect(function()
		if window and window.Visible then
			FeedbackWindow.close()
		else
			FeedbackWindow.open()
		end
	end)
end

return FeedbackWindow
