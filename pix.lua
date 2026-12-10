
-- PIXEL EMPIRE | RAID 2 MOBILE MONITOR
-- Minimal START / STOP
-- Read-only monitoring

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Player = Players.LocalPlayer
local Net = require(ReplicatedStorage.Shared.Net)
local Raid2 = require(ReplicatedStorage.Shared.Config.Raid2)

pcall(function()
    local old = CoreGui:FindFirstChild("PE_Raid2_Mobile")
    if old then old:Destroy() end
end)

local Gui = Instance.new("ScreenGui")
Gui.Name = "PE_Raid2_Mobile"
Gui.ResetOnSpawn = false

local ok = pcall(function()
    Gui.Parent = CoreGui
end)

if not ok then
    Gui.Parent = Player:WaitForChild("PlayerGui")
end

local Main = Instance.new("Frame")
Main.Size = UDim2.fromOffset(190, 112)
Main.Position = UDim2.new(0.5, -95, 0.75, -56)
Main.BackgroundColor3 = Color3.fromRGB(20, 23, 31)
Main.BorderSizePixel = 0
Main.Parent = Gui

Instance.new("UICorner", Main).CornerRadius = UDim.new(0, 10)

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(1, -16, 0, 25)
Title.Position = UDim2.fromOffset(8, 5)
Title.BackgroundTransparency = 1
Title.Text = "RAID 2 MONITOR"
Title.TextColor3 = Color3.fromRGB(130, 190, 255)
Title.Font = Enum.Font.GothamBold
Title.TextSize = 13
Title.Parent = Main

local Status = Instance.new("TextLabel")
Status.Size = UDim2.new(1, -16, 0, 20)
Status.Position = UDim2.fromOffset(8, 31)
Status.BackgroundTransparency = 1
Status.Text = "STOPPED"
Status.TextColor3 = Color3.fromRGB(180, 180, 190)
Status.Font = Enum.Font.Gotham
Status.TextSize = 11
Status.Parent = Main

local function makeButton(text, x, color)
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(80, 35)
    b.Position = UDim2.fromOffset(x, 65)
    b.BackgroundColor3 = color
    b.Text = text
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Font = Enum.Font.GothamBold
    b.TextSize = 12
    b.Parent = Main

    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 7)
    return b
end

local Start = makeButton(
    "START", 9, Color3.fromRGB(35, 145, 85)
)

local Stop = makeButton(
    "STOP", 101, Color3.fromRGB(170, 55, 55)
)

-- DRAG
local UIS = game:GetService("UserInputService")
local dragging = false
local dragStart
local startPos

Title.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true
        dragStart = input.Position
        startPos = Main.Position
    end
end)

UIS.InputChanged:Connect(function(input)
    if dragging and (
        input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseMovement
    ) then
        local delta = input.Position - dragStart
        Main.Position = UDim2.new(
            startPos.X.Scale,
            startPos.X.Offset + delta.X,
            startPos.Y.Scale,
            startPos.Y.Offset + delta.Y
        )
    end
end)

UIS.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = false
    end
end)

-- MONITOR
local running = false
local connections = {}
local eventCount = 0

local function stopMonitor()
    running = false

    for _, connection in ipairs(connections) do
        pcall(function()
            connection:Disconnect()
        end)
    end

    table.clear(connections)

    Status.Text = "STOPPED"
    Status.TextColor3 = Color3.fromRGB(180, 180, 190)
end

local function startMonitor()
    if running then return end

    running = true
    eventCount = 0

    local remote = Net.event("BossBomb")

    local connection = remote.OnClientEvent:Connect(function(data)
        if not running then return end

        eventCount += 1

        if type(data) == "table" then
            print(
                "[RAID 2]",
                "BossBomb received",
                "x:", data.x,
                "y:", data.y,
                "radius:", data.r,
                "duration:", data.d,
                "def:", data.def
            )
        end
    end)

    table.insert(connections, connection)

    Status.Text = "MONITORING"
    Status.TextColor3 = Color3.fromRGB(100, 220, 145)
end

Start.MouseButton1Click:Connect(startMonitor)
Stop.MouseButton1Click:Connect(stopMonitor)

Gui.Destroying:Connect(stopMonitor)

print("[RAID 2 MOBILE MONITOR] Loaded")
