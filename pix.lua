
--========================================================
-- RAID 2 - SEAMSTRESS RAW SKILL LISTENER v1.2
-- Read-only diagnostic listener
-- Logs BossSkillFx.play + BossBomb payloads
--========================================================

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local GUI_NAME = "Raid2RawListenerV12"

-- Remove previous GUI
pcall(function()
    local old = CoreGui:FindFirstChild(GUI_NAME)
    if old then old:Destroy() end
    old = PlayerGui:FindFirstChild(GUI_NAME)
    if old then old:Destroy() end
end)

--========================================================
-- GUI
--========================================================

local Gui = Instance.new("ScreenGui")
Gui.Name = GUI_NAME
Gui.ResetOnSpawn = false
Gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local parentSuccess = pcall(function()
    Gui.Parent = CoreGui
end)

if not parentSuccess or not Gui.Parent then
    Gui.Parent = PlayerGui
end

local Main = Instance.new("Frame")
Main.Name = "Main"
Main.Size = UDim2.fromOffset(470, 430)
Main.Position = UDim2.new(0, 20, 0.5, -215)
Main.BackgroundColor3 = Color3.fromRGB(17, 20, 28)
Main.BorderSizePixel = 0
Main.Parent = Gui

local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0, 8)
mainCorner.Parent = Main

local Stroke = Instance.new("UIStroke")
Stroke.Color = Color3.fromRGB(55, 65, 85)
Stroke.Thickness = 1
Stroke.Parent = Main

local Header = Instance.new("Frame")
Header.Size = UDim2.new(1, 0, 0, 38)
Header.BackgroundColor3 = Color3.fromRGB(29, 34, 46)
Header.BorderSizePixel = 0
Header.Parent = Main

local HeaderCorner = Instance.new("UICorner")
HeaderCorner.CornerRadius = UDim.new(0, 8)
HeaderCorner.Parent = Header

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(1, -55, 1, 0)
Title.Position = UDim2.fromOffset(12, 0)
Title.BackgroundTransparency = 1
Title.Text = "RAID 2 / RAW SKILL LOGGER v1.2"
Title.TextColor3 = Color3.fromRGB(235, 240, 255)
Title.Font = Enum.Font.GothamBold
Title.TextSize = 13
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = Header

local Close = Instance.new("TextButton")
Close.Size = UDim2.fromOffset(30, 27)
Close.Position = UDim2.new(1, -36, 0, 5)
Close.BackgroundColor3 = Color3.fromRGB(170, 55, 65)
Close.Text = "X"
Close.TextColor3 = Color3.new(1, 1, 1)
Close.Font = Enum.Font.GothamBold
Close.TextSize = 14
Close.Parent = Header
Instance.new("UICorner", Close).CornerRadius = UDim.new(0, 5)

Close.MouseButton1Click:Connect(function()
    Gui:Destroy()
end)

local Status = Instance.new("TextLabel")
Status.Size = UDim2.new(1, -20, 0, 25)
Status.Position = UDim2.fromOffset(10, 45)
Status.BackgroundTransparency = 1
Status.Text = "INITIALIZING..."
Status.TextColor3 = Color3.fromRGB(120, 190, 255)
Status.Font = Enum.Font.Gotham
Status.TextSize = 11
Status.TextXAlignment = Enum.TextXAlignment.Left
Status.Parent = Main

local Warning = Instance.new("TextLabel")
Warning.Size = UDim2.new(1, -20, 0, 42)
Warning.Position = UDim2.fromOffset(10, 72)
Warning.BackgroundColor3 = Color3.fromRGB(38, 43, 55)
Warning.Text = "WAITING FOR SKILL EVENTS..."
Warning.TextColor3 = Color3.fromRGB(235, 235, 245)
Warning.Font = Enum.Font.GothamBold
Warning.TextSize = 13
Warning.TextWrapped = true
Warning.Parent = Main
Instance.new("UICorner", Warning).CornerRadius = UDim.new(0, 6)

local LogFrame = Instance.new("ScrollingFrame")
LogFrame.Name = "Logs"
LogFrame.Size = UDim2.new(1, -20, 1, -165)
LogFrame.Position = UDim2.fromOffset(10, 122)
LogFrame.BackgroundColor3 = Color3.fromRGB(9, 12, 18)
LogFrame.BorderSizePixel = 0
LogFrame.ScrollBarThickness = 5
LogFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
LogFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
LogFrame.Parent = Main
Instance.new("UICorner", LogFrame).CornerRadius = UDim.new(0, 6)

local Padding = Instance.new("UIPadding")
Padding.PaddingTop = UDim.new(0, 7)
Padding.PaddingBottom = UDim.new(0, 7)
Padding.PaddingLeft = UDim.new(0, 7)
Padding.PaddingRight = UDim.new(0, 7)
Padding.Parent = LogFrame

local Layout = Instance.new("UIListLayout")
Layout.Padding = UDim.new(0, 5)
Layout.SortOrder = Enum.SortOrder.LayoutOrder
Layout.Parent = LogFrame

local ButtonFrame = Instance.new("Frame")
ButtonFrame.Size = UDim2.new(1, -20, 0, 34)
ButtonFrame.Position = UDim2.new(0, 10, 1, -40)
ButtonFrame.BackgroundTransparency = 1
ButtonFrame.Parent = Main

local function makeButton(name, text, color, x, width)
    local b = Instance.new("TextButton")
    b.Name = name
    b.Size = UDim2.new(0, width, 1, 0)
    b.Position = UDim2.fromOffset(x, 0)
    b.BackgroundColor3 = color
    b.Text = text
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Font = Enum.Font.GothamBold
    b.TextSize = 11
    b.Parent = ButtonFrame
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
    return b
end

local ClearButton = makeButton(
    "Clear",
    "CLEAR LOG",
    Color3.fromRGB(55, 70, 90),
    0,
    105
)

local TestButton = makeButton(
    "Test",
    "TEST LOGGER",
    Color3.fromRGB(35, 115, 80),
    112,
    105
)

local PauseButton = makeButton(
    "Pause",
    "PAUSE LOG",
    Color3.fromRGB(100, 85, 45),
    224,
    105
)

--========================================================
-- DRAG
--========================================================

local dragging = false
local dragStart
local startPos

Header.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
    or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        startPos = Main.Position
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if dragging and (
        input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch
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

UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
    or input.UserInputType == Enum.UserInputType.Touch then
        dragging = false
    end
end)

--========================================================
-- LOGGER
--========================================================

local paused = false
local logCount = 0
local MAX_LOGS = 45

local function timestamp()
    return os.date("%H:%M:%S")
end

local function addLog(message, color)
    if paused then return end

    logCount += 1

    local label = Instance.new("TextLabel")
    label.Name = "Log_" .. logCount
    label.Size = UDim2.new(1, -4, 0, 34)
    label.BackgroundColor3 = Color3.fromRGB(24, 28, 38)
    label.BorderSizePixel = 0
    label.TextColor3 = color or Color3.fromRGB(130, 220, 165)
    label.Font = Enum.Font.Code
    label.TextSize = 11
    label.TextWrapped = true
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.TextYAlignment = Enum.TextYAlignment.Center
    label.Text = timestamp() .. " | " .. tostring(message)
    label.LayoutOrder = logCount
    label.Parent = LogFrame

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 4)
    corner.Parent = label

    local all = {}
    for _, child in ipairs(LogFrame:GetChildren()) do
        if child:IsA("TextLabel") then
            table.insert(all, child)
        end
    end

    while #all > MAX_LOGS do
        all[1]:Destroy()
        table.remove(all, 1)
    end

    task.defer(function()
        LogFrame.CanvasPosition = Vector2.new(
            0,
            math.max(0, LogFrame.AbsoluteCanvasSize.Y)
        )
    end)
end

local function serialize(value, depth, seen)
    depth = depth or 0
    seen = seen or {}

    local valueType = typeof(value)

    if valueType == "string" then
        return string.format("%q", value)
    elseif valueType ~= "table" then
        return tostring(value)
    end

    if seen[value] then
        return "<CYCLE>"
    end

    if depth >= 4 then
        return "{...}"
    end

    seen[value] = true

    local result = {}
    local count = 0

    for key, item in pairs(value) do
        count += 1
        if count > 25 then
            table.insert(result, "...")
            break
        end

        local keyText = tostring(key)
        local itemText = serialize(item, depth + 1, seen)

        table.insert(result, keyText .. "=" .. itemText)
    end

    seen[value] = nil

    return "{" .. table.concat(result, ", ") .. "}"
end

local function inspectPayload(payload)
    if typeof(payload) == "table" then
        local parts = {}

        for _, key in ipairs({
            "k", "o", "x", "y", "r", "d", "def",
            "id", "name", "skill", "type", "action"
        }) do
            if payload[key] ~= nil then
                table.insert(
                    parts,
                    key .. "=" .. serialize(payload[key])
                )
            end
        end

        if #parts > 0 then
            return table.concat(parts, " | ")
        end
    end

    return serialize(payload)
end

local function detectKeyword(payloadText)
    local lower = string.lower(payloadText)

    if string.find(lower, "scissor", 1, true)
    or string.find(lower, "spin", 1, true)
    or string.find(lower, "blade", 1, true) then
        Warning.Text = "POSSIBLE SCISSOR SPIN DETECTED - MOVE AWAY!"
        Warning.BackgroundColor3 = Color3.fromRGB(150, 35, 40)
        Warning.TextColor3 = Color3.new(1, 1, 1)
        return true
    end

    if string.find(lower, "needle", 1, true) then
        Warning.Text = "POSSIBLE NEEDLE ATTACK - MOVE OUT OF THE LINE!"
        Warning.BackgroundColor3 = Color3.fromRGB(130, 85, 30)
        Warning.TextColor3 = Color3.new(1, 1, 1)
        return true
    end

    if string.find(lower, "thread", 1, true) then
        Warning.Text = "POSSIBLE THREAD ATTACK - CREATE DISTANCE!"
        Warning.BackgroundColor3 = Color3.fromRGB(110, 65, 140)
        Warning.TextColor3 = Color3.new(1, 1, 1)
        return true
    end

    return false
end

ClearButton.MouseButton1Click:Connect(function()
    for _, child in ipairs(LogFrame:GetChildren()) do
        if child:IsA("TextLabel") then
            child:Destroy()
        end
    end

    logCount = 0
    Warning.Text = "LOG CLEARED - WAITING FOR EVENTS..."
    Warning.BackgroundColor3 = Color3.fromRGB(38, 43, 55)
end)

TestButton.MouseButton1Click:Connect(function()
    addLog("TEST LOGGER BUTTON WORKING", Color3.fromRGB(100, 200, 255))
    Warning.Text = "GUI TEST SUCCESSFUL"
    Warning.BackgroundColor3 = Color3.fromRGB(35, 115, 80)
end)

PauseButton.MouseButton1Click:Connect(function()
    paused = not paused
    PauseButton.Text = paused and "RESUME LOG" or "PAUSE LOG"

    if not paused then
        addLog("LOGGING RESUMED")
    end
end)

--========================================================
-- BOSSBOMB LISTENER
--========================================================

local bombConnected = false
local bombCount = 0

local function connectBossBomb()
    local found = {}

    for _, obj in ipairs(ReplicatedStorage:GetDescendants()) do
        if obj.Name == "BossBomb" and obj:IsA("RemoteEvent") then
            table.insert(found, obj)
        end
    end

    if #found == 0 then
        addLog("BossBomb RemoteEvent NOT FOUND", Color3.fromRGB(255, 130, 100))
        return false
    end

    for _, remote in ipairs(found) do
        local success, err = pcall(function()
            remote.OnClientEvent:Connect(function(...)
                bombCount += 1

                local args = {...}
                addLog(
                    "BossBomb #" .. bombCount .. " | " ..
                    inspectPayload(args),
                    Color3.fromRGB(255, 180, 110)
                )

                for i, arg in ipairs(args) do
                    if typeof(arg) == "table" then
                        detectKeyword(serialize(arg))
                    end
                end
            end)
        end)

        if success then
            bombConnected = true
            addLog("BossBomb connected: " .. remote:GetFullName())
        else
            addLog("BossBomb connection error: " .. tostring(err),
                Color3.fromRGB(255, 100, 100))
        end
    end

    return bombConnected
end

--========================================================
-- BOSSSKILLFX HOOK
--========================================================

local skillHooked = false
local skillCount = 0

local function tryHookModule(moduleScript)
    if not moduleScript:IsA("ModuleScript") then
        return false
    end

    local success, module = pcall(require, moduleScript)

    if not success then
        addLog(
            "Require failed: " .. moduleScript:GetFullName() ..
            " | " .. tostring(module),
            Color3.fromRGB(255, 110, 110)
        )
        return false
    end

    if typeof(module) ~= "table" then
        return false
    end

    if typeof(module.play) ~= "function" then
        return false
    end

    if skillHooked then
        return true
    end

    if typeof(hookfunction) ~= "function" then
        addLog("hookfunction unavailable in this executor",
            Color3.fromRGB(255, 110, 110))
        return false
    end

    local originalFunction

    local hookSuccess, hookResult = pcall(function()
        originalFunction = hookfunction(module.play, function(...)
            local args = {...}
            skillCount += 1

            local payload = args[1]
            local raw = inspectPayload(payload)

            addLog(
                "BossSkillFx.play #" .. skillCount .. " | " .. raw,
                Color3.fromRGB(120, 210, 255)
            )

            if typeof(payload) == "table" then
                local fullText = serialize(payload)
                detectKeyword(fullText)
            end

            return originalFunction(...)
        end)
    end)

    if hookSuccess and typeof(hookResult) == "function" then
        skillHooked = true
        addLog("BossSkillFx hook installed: " .. moduleScript:GetFullName())
        return true
    end

    addLog(
        "BossSkillFx hook failed: " .. tostring(hookResult),
        Color3.fromRGB(255, 110, 110)
    )

    return false
end

local function findBossSkillFx()
    local containers = {
        ReplicatedStorage,
        LocalPlayer:FindFirstChild("PlayerScripts"),
        game:GetService("ReplicatedFirst")
    }

    local candidates = {}

    for _, container in ipairs(containers) do
        if container then
            for _, obj in ipairs(container:GetDescendants()) do
                if obj:IsA("ModuleScript") and obj.Name == "BossSkillFx" then
                    table.insert(candidates, obj)
                end
            end
        end
    end

    if #candidates == 0 then
        addLog("BossSkillFx ModuleScript NOT FOUND",
            Color3.fromRGB(255, 110, 110))
        return false
    end

    for _, candidate in ipairs(candidates) do
        if tryHookModule(candidate) then
            return true
        end
    end

    return false
end

--========================================================
-- INITIALIZE
--========================================================

addLog("GUI created successfully")
Status.Text = "GUI READY | SCANNING RAID 2 EVENTS..."

task.spawn(function()
    task.wait(1)

    local bombOK = connectBossBomb()

    task.wait(1)

    local skillOK = findBossSkillFx()

    Status.Text = string.format(
        "Bomb: %s | SkillFX: %s | Skills: %d | Bombs: %d",
        tostring(bombOK),
        tostring(skillOK),
        skillCount,
        bombCount
    )

    if skillOK or bombOK then
        Warning.Text = "LISTENING - USE YOUR NORMAL RAID GAMEPLAY"
        Warning.BackgroundColor3 = Color3.fromRGB(35, 90, 65)
    else
        Warning.Text = "NO LISTENER CONNECTED - CHECK LOG"
        Warning.BackgroundColor3 = Color3.fromRGB(130, 40, 40)
    end

    -- Keep status counters refreshed
    while Gui.Parent do
        Status.Text = string.format(
            "Bomb: %s | SkillFX: %s | Skills: %d | Bombs: %d",
            tostring(bombConnected),
            tostring(skillHooked),
            skillCount,
            bombCount
        )
        task.wait(1)
    end
end)

addLog("Listener initialization started")
