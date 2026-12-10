
-- RAID 2 EVENT LISTENER v2.0
-- Mobile | START / STOP
-- Read-only | Volt

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreGui = game:GetService("CoreGui")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- CLEAN OLD GUI
pcall(function()
    CoreGui:FindFirstChild("Raid2MobileListener"):Destroy()
end)

pcall(function()
    playerGui:FindFirstChild("Raid2MobileListener"):Destroy()
end)

-- GUI
local gui = Instance.new("ScreenGui")
gui.Name = "Raid2MobileListener"
gui.ResetOnSpawn = false

local ok = pcall(function()
    gui.Parent = CoreGui
end)

if not ok then
    gui.Parent = playerGui
end

local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(260, 170)
main.Position = UDim2.new(0.5, -130, 0.5, -85)
main.BackgroundColor3 = Color3.fromRGB(20, 22, 29)
main.BorderSizePixel = 0
main.Parent = gui

Instance.new("UICorner", main).CornerRadius =
    UDim.new(0, 10)

-- TITLE
local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -20, 0, 30)
title.Position = UDim2.fromOffset(10, 8)
title.BackgroundTransparency = 1
title.Text = "RAID 2 LISTENER"
title.TextColor3 = Color3.fromRGB(255, 90, 90)
title.Font = Enum.Font.GothamBold
title.TextSize = 15
title.Parent = main

-- STATUS
local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -20, 0, 25)
status.Position = UDim2.fromOffset(10, 42)
status.BackgroundTransparency = 1
status.Text = "STATUS: STOPPED"
status.TextColor3 = Color3.fromRGB(180, 180, 190)
status.Font = Enum.Font.Gotham
status.TextSize = 12
status.Parent = main

-- EVENT COUNT
local countLabel = Instance.new("TextLabel")
countLabel.Size = UDim2.new(1, -20, 0, 22)
countLabel.Position = UDim2.fromOffset(10, 68)
countLabel.BackgroundTransparency = 1
countLabel.Text = "Events received: 0"
countLabel.TextColor3 = Color3.fromRGB(210, 215, 225)
countLabel.Font = Enum.Font.Gotham
countLabel.TextSize = 11
countLabel.Parent = main

-- BUTTON CREATOR
local function createButton(text, x, color)
    local button = Instance.new("TextButton")
    button.Size = UDim2.fromOffset(112, 38)
    button.Position = UDim2.fromOffset(x, 112)
    button.BackgroundColor3 = color
    button.Text = text
    button.TextColor3 = Color3.new(1, 1, 1)
    button.Font = Enum.Font.GothamBold
    button.TextSize = 13
    button.Parent = main

    Instance.new("UICorner", button).CornerRadius =
        UDim.new(0, 7)

    return button
end

local startButton = createButton(
    "START", 12, Color3.fromRGB(35, 145, 85)
)

local stopButton = createButton(
    "STOP", 136, Color3.fromRGB(170, 55, 55)
)

-- DRAG MOBILE / PC
local UIS = game:GetService("UserInputService")
local dragging = false
local dragInput
local dragStart
local startPosition

title.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then

        dragging = true
        dragStart = input.Position
        startPosition = main.Position

        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                dragging = false
            end
        end)
    end
end)

UIS.InputChanged:Connect(function(input)
    if dragging and (
        input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch
    ) then
        local delta = input.Position - dragStart

        main.Position = UDim2.new(
            startPosition.X.Scale,
            startPosition.X.Offset + delta.X,
            startPosition.Y.Scale,
            startPosition.Y.Offset + delta.Y
        )
    end
end)

-- LISTENER
local running = false
local connections = {}
local eventCount = 0

local function updateCount()
    countLabel.Text = "Events received: " .. eventCount
end

local function stopListener()
    running = false

    for _, connection in ipairs(connections) do
        pcall(function()
            connection:Disconnect()
        end)
    end

    table.clear(connections)

    status.Text = "STATUS: STOPPED"
    status.TextColor3 = Color3.fromRGB(180, 180, 190)
end

local function startListener()
    if running then return end

    running = true
    eventCount = 0
    updateCount()

    local remotes = ReplicatedStorage:FindFirstChild("Remotes")

    if not remotes then
        status.Text = "STATUS: REMOTES NOT FOUND"
        running = false
        return
    end

    local names = {
        "Boss",
        "BossBomb"
    }

    local connected = 0

    for _, name in ipairs(names) do
        local remote = remotes:FindFirstChild(name)

        if remote and remote:IsA("RemoteEvent") then
            local connection = remote.OnClientEvent:Connect(
                function(...)
                    if not running then return end

                    eventCount += 1
                    updateCount()

                    -- Output only event name and argument count.
                    print(
                        "[RAID 2 LISTENER]",
                        name,
                        "Arguments:",
                        select("#", ...)
                    )
                end
            )

            table.insert(connections, connection)
            connected += 1
        end
    end

    if connected == 0 then
        running = false
        status.Text = "STATUS: NO EVENTS FOUND"
        return
    end

    status.Text = "STATUS: LISTENING"
    status.TextColor3 = Color3.fromRGB(100, 220, 140)
end

startButton.MouseButton1Click:Connect(startListener)
stopButton.MouseButton1Click:Connect(stopListener)

-- CLEANUP
gui.Destroying:Connect(function()
    stopListener()
end)

print("[RAID 2 LISTENER] Loaded")
