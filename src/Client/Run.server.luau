-- Runs on every client (RunContext Client; the server puts this folder in ReplicatedStorage): tells the server which
-- device this is and when the player is tabbed out or AFK, and shows the feedback button.
local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")
local VRService = game:GetService("VRService")

local folder = script.Parent
local Shared = require(folder:WaitForChild("Shared"))
local report = folder:WaitForChild("Report")

local function getPlatform()
	if VRService.VREnabled then
		return "VR"
	elseif GuiService:IsTenFootInterface() then
		return "Console"
	elseif UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		local camera = workspace.CurrentCamera
		local viewport = if camera then camera.ViewportSize else Vector2.zero
		return if math.min(viewport.X, viewport.Y) >= 700 then "Tablet" else "Mobile"
	end
	return "PC"
end

report:FireServer("Device", getPlatform())
if folder:GetAttribute("Button") ~= "" then
	require(folder:WaitForChild("FeedbackWindow")).showButton(folder:GetAttribute("Button"))
end

local lastInput = os.clock()
local focusLostAt = nil
local function touched()
	lastInput = os.clock()
end
UserInputService.InputBegan:Connect(touched)
UserInputService.InputChanged:Connect(touched)
UserInputService.WindowFocusReleased:Connect(function()
	focusLostAt = os.clock()
end)
UserInputService.WindowFocused:Connect(function()
	focusLostAt = nil
	touched()
end)

-- Sent when it changes, so the latest state always gets there
local sent, sentAt = "Active", -math.huge
while true do
	task.wait(1)
	local now = os.clock()
	local state, length = "Active", 0
	if focusLostAt then
		state, length = "Tabbed", now - focusLostAt
	elseif now - lastInput >= Shared.AFK_AFTER then
		state, length = "Idle", now - lastInput
	end
	if state ~= sent and now - sentAt >= Shared.PRESENCE_GAP then
		sent, sentAt = state, now
		report:FireServer("Presence", state, math.floor(length))
	end
end
