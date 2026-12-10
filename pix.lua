
--==============================================================--
-- PIXEL EMPIRE | RAID AUTO NAVIGATOR V8 + BOSS SKzILL REPORT
-- Room Boss Scanner (Boss/Mini/Elite) + Target Rotation + Multi-Circle Dodge
--==============================================================--

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local VIM = game:GetService("VirtualInputManager")
local UIS = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Player = Players.LocalPlayer
local Client = Player:WaitForChild("PlayerScripts"):WaitForChild("Client")

local Me = require(Client:WaitForChild("Me"))
local Store = require(Client:WaitForChild("Store"))

local Raid = require(ReplicatedStorage.Shared.Config.Raid)
local Raid2 = require(ReplicatedStorage.Shared.Config.Raid2)
local Net = require(ReplicatedStorage.Shared.Net)
local Entities = require(Client:WaitForChild("Entities"))

--==============================================================--
-- CONFIG
--==============================================================--

local CONFIG = {
    ARRIVAL_DISTANCE = 9,
    MOVE_INTERVAL = 0.05,
    ENTER_RETRY = 2,
    AXIS_DEADZONE = 2.5,
    STUCK_TIMEOUT = 12,
    STUCK_DISTANCE = 2,
    BOSS_SAFE_MARGIN = 18,
    BOSS_RETURN_DISTANCE = 12,
    BOSS_DEATH_CONFIRM = 8, -- wait for the next room target to spawn/replicate
    BOSS_MATCH_DISTANCE = 9999,
    BOSS_HOLD_DISTANCE = 10,
    BOSS_REACQUIRE_DISTANCE = 14,
}

local ROUTES = {
    [1] = {
        name = "GATE 1 -> FLOOR 1",
        gate = {
            zone = "Town",
            x = 772.05572,
            y = 985.46489,
            action = "raidEnter",
        },
        boss = {
            zone = "O5",
            name = "HOLLOWCHAIN PRINCE",
            x = 768,
            y = 790,
        },
    },

    [2] = {
        name = "GATE 2 -> FLOOR 2",
        gate = {
            zone = "O5",
            x = 770.44396,
            y = 475.38653,
            action = "raid2Enter",
        },
        boss = {
            zone = "RD2",
            name = "SEAMSTRESS",
            x = 760,
            y = 772.6146698,
        },
    },
}

--==============================================================--
-- STATE
--==============================================================--

local running = false
local selectedRoute = nil
local stage = "IDLE"
local heldKeys = {}
local session = 0
local lastRequest = 0
local bossEntityId = nil
local bossSeen = false
local bossMissingSince = nil
local bossDeathEvent = false
local deadBossIds = {}
local bossTargetsSeen = 0
local noBossSince = nil
local bossCandidateCount = 0
local activeBombs = {}
local lastBombSummary = "NONE"
local targetBossName = nil
local dodgeState = "IDLE"
local lastBombAt = 0
local bossBombConnected = false
local bossBombEvents = 0
local bossBombLastError = "NONE"
local bossScanCount = 0
local bossCandidatesText = "--"
local moveToward, releaseKeys

local keyCodes = {
    W = Enum.KeyCode.W,
    A = Enum.KeyCode.A,
    S = Enum.KeyCode.S,
    D = Enum.KeyCode.D,
}

--==============================================================--
-- GUI CLEANUP
--==============================================================--

pcall(function()
    local old = CoreGui:FindFirstChild("PE_RaidNavigator")
    if old then
        old:Destroy()
    end
end)

--==============================================================--
-- GUI
--==============================================================--

local Gui = Instance.new("ScreenGui")
Gui.Name = "PE_RaidNavigator"
Gui.ResetOnSpawn = false
Gui.DisplayOrder = 999
Gui.Parent = CoreGui

local Main = Instance.new("Frame")
Main.Size = UDim2.fromOffset(370, 750)
Main.Position = UDim2.new(0.5, -185, 0.5, -375)
Main.BackgroundColor3 = Color3.fromRGB(18, 21, 29)
Main.BorderSizePixel = 0
Main.Parent = Gui

Instance.new("UICorner", Main).CornerRadius = UDim.new(0, 10)

local Border = Instance.new("UIStroke")
Border.Color = Color3.fromRGB(65, 85, 120)
Border.Thickness = 1
Border.Parent = Main

local function label(text, pos, size, color, fontSize, bold)
    local obj = Instance.new("TextLabel")
    obj.BackgroundTransparency = 1
    obj.Position = pos
    obj.Size = size
    obj.Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham
    obj.Text = text
    obj.TextColor3 = color or Color3.new(1, 1, 1)
    obj.TextSize = fontSize or 12
    obj.TextXAlignment = Enum.TextXAlignment.Left
    obj.TextYAlignment = Enum.TextYAlignment.Center
    obj.TextWrapped = true
    obj.Parent = Main
    return obj
end

local function button(text, y, color)
    local obj = Instance.new("TextButton")
    obj.Size = UDim2.new(1, -30, 0, 38)
    obj.Position = UDim2.fromOffset(15, y)
    obj.BackgroundColor3 = color
    obj.BorderSizePixel = 0
    obj.Font = Enum.Font.GothamBold
    obj.Text = text
    obj.TextSize = 12
    obj.TextColor3 = Color3.new(1, 1, 1)
    obj.Parent = Main

    Instance.new("UICorner", obj).CornerRadius = UDim.new(0, 7)
    return obj
end

label(
    "PIXEL EMPIRE",
    UDim2.fromOffset(15, 9),
    UDim2.new(1, -30, 0, 24),
    Color3.fromRGB(120, 180, 255),
    17,
    true
)

label(
    "AUTO RAID LOOP + LIVE BOSS TRACKING V9",
    UDim2.fromOffset(15, 32),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(135, 145, 165),
    10
)

local divider = Instance.new("Frame")
divider.Position = UDim2.fromOffset(15, 57)
divider.Size = UDim2.new(1, -30, 0, 1)
divider.BackgroundColor3 = Color3.fromRGB(55, 65, 80)
divider.BorderSizePixel = 0
divider.Parent = Main

-- PLAYER STATUS

label("PLAYER STATUS", UDim2.fromOffset(15, 65),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(120, 180, 255), 11, true)

local zoneLabel = label("ZONE: --", UDim2.fromOffset(15, 87),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(100, 220, 165), 11, true)

local positionLabel = label("POSITION: --", UDim2.fromOffset(15, 107),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(195, 200, 215), 10)

local routeLabel = label("ROUTE: NONE", UDim2.fromOffset(15, 127),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(195, 200, 215), 10)

local stageLabel = label("STAGE: IDLE", UDim2.fromOffset(15, 147),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(255, 205, 110), 10, true)

local distanceLabel = label("DISTANCE: --", UDim2.fromOffset(15, 167),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(110, 190, 255), 10)

local statusLabel = label("READY", UDim2.fromOffset(15, 187),
    UDim2.new(1, -30, 0, 28),
    Color3.fromRGB(180, 190, 210), 10)

-- RAID STATUS PANEL

local raidDivider = Instance.new("Frame")
raidDivider.Position = UDim2.fromOffset(15, 220)
raidDivider.Size = UDim2.new(1, -30, 0, 1)
raidDivider.BackgroundColor3 = Color3.fromRGB(55, 65, 80)
raidDivider.BorderSizePixel = 0
raidDivider.Parent = Main

label("LIVE RAID STATUS", UDim2.fromOffset(15, 228),
    UDim2.new(1, -30, 0, 20),
    Color3.fromRGB(255, 205, 110), 12, true)

local raidZoneLabel = label("RAID ZONE: NOT IN RAID",
    UDim2.fromOffset(15, 252),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(190, 195, 210), 10, true)

local raidPhaseLabel = label("PHASE: --",
    UDim2.fromOffset(15, 274),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(100, 220, 165), 11, true)

local raidWaveLabel = label("WAVE: --",
    UDim2.fromOffset(15, 296),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(120, 180, 255), 11, true)

local raidFightLabel = label("FIGHT: --",
    UDim2.fromOffset(15, 318),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(195, 200, 215), 10)

local raidTimerLabel = label("COUNTDOWN: --",
    UDim2.fromOffset(15, 340),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(255, 205, 110), 10)

local raidExtraLabel = label("EXTRA: --",
    UDim2.fromOffset(15, 362),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(195, 200, 215), 10)

local raidStatusLabel = label("MONITOR: ACTIVE",
    UDim2.fromOffset(15, 384),
    UDim2.new(1, -30, 0, 18),
    Color3.fromRGB(100, 220, 165), 10, true)

-- BOSS STATUS PANEL

local bossDivider = Instance.new("Frame")
bossDivider.Position = UDim2.fromOffset(15, 410)
bossDivider.Size = UDim2.new(1, -30, 0, 1)
bossDivider.BackgroundColor3 = Color3.fromRGB(55, 65, 80)
bossDivider.BorderSizePixel = 0
bossDivider.Parent = Main

label("BOSS STATUS", UDim2.fromOffset(15, 418),
    UDim2.new(1, -30, 0, 20), Color3.fromRGB(255, 145, 125), 12, true)

local bossNameLabel = label("BOSS: WAITING", UDim2.fromOffset(15, 442),
    UDim2.new(1, -30, 0, 18), Color3.fromRGB(230, 230, 240), 11, true)
local bossHpLabel = label("HP: --", UDim2.fromOffset(15, 462),
    UDim2.new(1, -30, 0, 18), Color3.fromRGB(255, 130, 130), 10, true)
local bossPositionLabel = label("POSITION: -- | DISTANCE: --", UDim2.fromOffset(15, 482),
    UDim2.new(1, -30, 0, 18), Color3.fromRGB(190, 200, 215), 10)
local bossStateLabel = label("STATE: NOT DETECTED", UDim2.fromOffset(15, 502),
    UDim2.new(1, -30, 0, 18), Color3.fromRGB(255, 205, 110), 10, true)
local scanListLabel = label("ROOM SCAN: --", UDim2.fromOffset(15, 522),
    UDim2.new(1, -30, 0, 28), Color3.fromRGB(150, 205, 255), 9)
scanListLabel.TextWrapped = true
local bombLabel = label("AOE: NO CIRCLE WARNING", UDim2.fromOffset(15, 552),
    UDim2.new(1, -30, 0, 18), Color3.fromRGB(100, 220, 165), 10)
local bombDebugLabel = label("BOSSBOMB: CONNECTING | EVENTS: 0", UDim2.fromOffset(15, 572),
    UDim2.new(1, -30, 0, 18), Color3.fromRGB(190, 200, 215), 9)
local dodgeLabel = label("DODGE: IDLE", UDim2.fromOffset(15, 592),
    UDim2.new(1, -30, 0, 18), Color3.fromRGB(120, 180, 255), 10, true)

-- BUTTONS

local gate1Button = button(
    "START AUTO RAID LOOP",
    615,
    Color3.fromRGB(48, 105, 175)
)

local gate2Button = button(
    "START FROM FLOOR 2",
    660,
    Color3.fromRGB(105, 75, 165)
)

local stopButton = button(
    "STOP NAVIGATION",
    705,
    Color3.fromRGB(175, 55, 65)
)

--==============================================================--
-- DRAG SUPPORT
--==============================================================--

local dragging = false
local dragStart
local startPosition

Main.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then

        dragging = true
        dragStart = input.Position
        startPosition = Main.Position
    end
end)

UIS.InputChanged:Connect(function(input)
    if dragging and (
        input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch
    ) then
        local delta = input.Position - dragStart

        Main.Position = UDim2.new(
            startPosition.X.Scale,
            startPosition.X.Offset + delta.X,
            startPosition.Y.Scale,
            startPosition.Y.Offset + delta.Y
        )
    end
end)

UIS.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        dragging = false
    end
end)

--==============================================================--
-- PLAYER DATA
--==============================================================--

local function getZone()
    return tostring(Me.zone or Store.zone or "UNKNOWN")
end

local function getPosition()
    return tonumber(Me.x), tonumber(Me.y)
end

local function distanceTo(target)
    local x, y = getPosition()

    if not x or not y then
        return math.huge
    end

    local dx = target.x - x
    local dy = target.y - y

    return math.sqrt(dx * dx + dy * dy), dx, dy
end

local function formatTime(seconds)
    seconds = math.max(0, math.ceil(seconds))
    return string.format("%d:%02d", seconds // 60, seconds % 60)
end

local function getRemaining(attribute)
    local value = workspace:GetAttribute(attribute)

    if typeof(value) ~= "number" then
        return nil
    end

    return math.max(0, value - workspace:GetServerTimeNow())
end

--==============================================================--
-- RAID STATUS MONITOR
--==============================================================--

local function updateRaidStatus()
    local zone = getZone()

    if zone == Raid.ZONE then
        -- FLOOR 1 / O5

        local phase = workspace:GetAttribute(Raid.ATTR_PHASE)
        local wave = workspace:GetAttribute(Raid.ATTR_WAVE)
        local remaining = getRemaining(Raid.ATTR_PHASE_END)

        raidZoneLabel.Text = "RAID ZONE: FLOOR 1 / O5"
        raidPhaseLabel.Text = "PHASE: " .. tostring(phase or "UNKNOWN")

        raidWaveLabel.Text = string.format(
            "WAVE: %s / %s",
            tostring(wave or "--"),
            tostring(Raid.WAVES)
        )

        raidFightLabel.Text = "BOSS: HOLLOWCHAIN PRINCE"

        raidTimerLabel.Text = "PHASE TIMER: " ..
            (remaining and formatTime(remaining) or "--")

        raidExtraLabel.Text = "MINI-BOSS PHASE: " ..
            (phase == "minis" and "ACTIVE" or "INACTIVE")

        raidStatusLabel.Text = "MONITOR: FLOOR 1 ACTIVE"

    elseif zone == Raid2.ZONE then
        -- FLOOR 2 / RD2

        local phase = workspace:GetAttribute(Raid2.ATTR_PHASE)
        local fight = workspace:GetAttribute(Raid2.ATTR_FIGHT)
        local minis = workspace:GetAttribute(Raid2.ATTR_MINIS)

        local timerAttribute

        if fight == "count" or fight == "done" then
            timerAttribute = Raid2.ATTR_FIGHT_END
        elseif phase == "offer" then
            timerAttribute = Raid2.ATTR_OFFER
        elseif phase == "live" then
            timerAttribute = Raid2.ATTR_CLOSE
        end

        local remaining = timerAttribute
            and getRemaining(timerAttribute)
            or nil

        raidZoneLabel.Text = "RAID ZONE: FLOOR 2 / RD2"
        raidPhaseLabel.Text = "PHASE: " .. tostring(phase or "UNKNOWN")
        raidWaveLabel.Text = "WAVE: NOT USED ON FLOOR 2"
        raidFightLabel.Text = "FIGHT: " .. tostring(fight or "UNKNOWN")

        raidTimerLabel.Text = "PHASE TIMER: " ..
            (remaining and formatTime(remaining) or "--")

        raidExtraLabel.Text = "MINI-BOSS: " ..
            (minis == true and "ACTIVE" or "INACTIVE")

        raidStatusLabel.Text = "MONITOR: FLOOR 2 ACTIVE"

    else
        raidZoneLabel.Text = "RAID ZONE: NOT IN RAID"
        raidPhaseLabel.Text = "PHASE: --"
        raidWaveLabel.Text = "WAVE: --"
        raidFightLabel.Text = "FIGHT: --"
        raidTimerLabel.Text = "COUNTDOWN: --"
        raidExtraLabel.Text = "EXTRA: --"
        raidStatusLabel.Text = "MONITOR: WAITING FOR RAID"
    end
end

--==============================================================--
-- BOSS ENTITY + BOSSBOMB CIRCLE TRACKING
--==============================================================--

local function entityPosition(entity)
    if not entity then return nil, nil end
    local sample = entity.samples and entity.samples[#entity.samples]
    if sample then return tonumber(sample[2]), tonumber(sample[3]) end
    return tonumber(entity.x), tonumber(entity.y)
end

local function normalizedName(value)
    return string.upper(tostring(value or "")):gsub("[^%w]", "")
end

local function truthyFlag(v)
    return v == true or v == 1 or v == "true"
end

local function isBossCandidate(entity)
    if not entity then return false end
    -- Entities.create maps server flags b/mi/el to boss/mini/elite.
    -- Include all boss classes in the current room, not only the route's named final boss.
    return truthyFlag(entity.boss)
        or truthyFlag(entity.mini)
        or truthyFlag(entity.elite)
end

local function findBossEntity(route)
    local views = Entities and Entities.views
    if type(views) ~= "table" then
        bossCandidatesText = "ENTITIES.VIEWS UNAVAILABLE"
        bossCandidateCount = 0
        return nil
    end

    bossScanCount = bossScanCount + 1
    local candidates = {}
    local ranked = {}
    local px, py = getPosition()

    for id, entity in pairs(views) do
        if entity and isBossCandidate(entity) and not deadBossIds[tostring(id)] then
            local ex, ey = entityPosition(entity)
            local labelName = tostring(entity.name or entity.def or "UNKNOWN")
            local class = truthyFlag(entity.boss) and "BOSS"
                or (truthyFlag(entity.mini) and "MINI" or "ELITE")
            table.insert(candidates, class .. ":" .. labelName)

            local d = math.huge
            if ex and ey and px and py then
                d = math.sqrt((ex - px)^2 + (ey - py)^2)
            end
            table.insert(ranked, {
                id = id,
                entity = entity,
                name = labelName,
                class = class,
                distance = d,
            })
        end
    end

    bossCandidateCount = #ranked
    table.sort(candidates)
    bossCandidatesText = #candidates > 0
        and table.concat(candidates, ", "):sub(1, 140)
        or "NO BOSS / MINI / ELITE IN ROOM"

    table.sort(ranked, function(a, b)
        return a.distance < b.distance
    end)

    local chosen = ranked[1]
    if chosen then
        bossTargetsSeen = bossTargetsSeen + 1
        noBossSince = nil
        if tostring(bossEntityId) ~= tostring(chosen.id) then
            bossEntityId = chosen.id
            targetBossName = chosen.name
            bossDeathEvent = false
        end
        return chosen.entity
    end

    return nil
end

local function updateBossPanel(route)
    if not route or getZone() ~= route.boss.zone then
        bossNameLabel.Text = "BOSS SCANNER: WAITING FOR ROOM"
        bossHpLabel.Text = "TARGETS: --"
        bossPositionLabel.Text = "POSITION: -- | DISTANCE: --"
        bossStateLabel.Text = "SCAN: --"
        scanListLabel.Text = "ROOM SCAN: --"
        return nil
    end

    local entity = findBossEntity(route)
    if entity then
        bossSeen = true
        bossMissingSince = nil
        local ex, ey = entityPosition(entity)
        local px, py = getPosition()
        local dist = (ex and ey and px and py)
            and math.sqrt((ex - px)^2 + (ey - py)^2) or nil
        local hpFrac = tonumber(entity.hpFrac)
        if hpFrac then hpFrac = math.clamp(hpFrac, 0, 1) end
        local hp = tonumber(entity.hp)
        local maxHp = tonumber(entity.maxHp)
        if hpFrac and maxHp and maxHp > 0 then hp = maxHp * hpFrac end

        local class = truthyFlag(entity.boss) and "BOSS"
            or (truthyFlag(entity.mini) and "MINI-BOSS" or "ELITE")
        bossNameLabel.Text = string.format("TARGET: %s | %s", class,
            tostring(entity.name or entity.def or "UNKNOWN"))
        if hpFrac then
            bossHpLabel.Text = string.format("HP: %.1f%% | ROOM TARGETS: %d", hpFrac * 100, bossCandidateCount)
        elseif hp and maxHp and maxHp > 0 then
            bossHpLabel.Text = string.format("HP: %.0f / %.0f | TARGETS: %d", hp, maxHp, bossCandidateCount)
        else
            bossHpLabel.Text = string.format("HP: DATA UNAVAILABLE | TARGETS: %d", bossCandidateCount)
        end
        bossPositionLabel.Text = string.format("POSITION: %s | DISTANCE: %s",
            ex and ey and string.format("%.1f / %.1f", ex, ey) or "--",
            dist and string.format("%.1f", dist) or "--")
        bossStateLabel.Text = "SCAN: LIVE | NEAREST TARGET LOCKED"
        scanListLabel.Text = "ROOM SCAN (" .. tostring(bossCandidateCount) .. "): " .. bossCandidatesText
        return entity
    end

    if bossTargetsSeen > 0 then
        noBossSince = noBossSince or os.clock()
        local remaining = math.max(0, CONFIG.BOSS_DEATH_CONFIRM - (os.clock() - noBossSince))
        bossNameLabel.Text = "TARGET: SEARCHING NEXT SPAWN"
        bossHpLabel.Text = string.format("TARGETS: 0 | WAIT: %.1fs", remaining)
        bossPositionLabel.Text = "POSITION: -- | DISTANCE: --"
        bossStateLabel.Text = "SCAN: ROOM CLEAR CHECK"
        scanListLabel.Text = "ROOM SCAN: NO LIVE BOSS-CLASS TARGETS"
        if remaining <= 0 then
            return false -- no boss/mini/elite candidates remain after grace period
        end
    else
        bossNameLabel.Text = "TARGET: SCANNING ROOM"
        bossHpLabel.Text = string.format("TARGETS: %d FOUND", bossCandidateCount)
        bossPositionLabel.Text = "POSITION: -- | DISTANCE: --"
        bossStateLabel.Text = "SCAN: LOOKING FOR BOSS / MINI / ELITE"
        scanListLabel.Text = "ROOM SCAN: " .. bossCandidatesText
    end
    return nil
end

-- A death event removes only the current target from the scan rotation.
-- It does NOT finish the floor; the next scan selects another live candidate.
pcall(function()
    Net.event("EntityEvent").OnClientEvent:Connect(function(data)
        if type(data) ~= "table" or data.t ~= "die" or data.id == nil then return end
        local idKey = tostring(data.id)
        deadBossIds[idKey] = true
        if bossEntityId ~= nil and idKey == tostring(bossEntityId) then
            bossDeathEvent = true
            bossEntityId = nil
            noBossSince = nil
        end
    end)
end)

local function onBossBomb(data)
    if type(data) ~= "table" then return end
    local x, y = tonumber(data.x), tonumber(data.y)
    if not x or not y then return end
    local radius = tonumber(data.r) or 150
    local duration = tonumber(data.d) or 1.5
    if radius <= 0 or duration <= 0 then return end

    table.insert(activeBombs, {
        x = x, y = y, r = radius,
        expires = os.clock() + duration,
        def = data.def,
        id = data.id,
    })
    lastBombAt = os.clock()
    lastBombSummary = string.format("%s r%.0f/%.1fs", tostring(data.def or "circle"), radius, duration)
end

do
    local ok, result = pcall(function()
        return Net.event("BossBomb").OnClientEvent:Connect(function(data)
            bossBombEvents = bossBombEvents + 1
            local good, err = pcall(onBossBomb, data)
            if not good then bossBombLastError = tostring(err) end
        end)
    end)
    bossBombConnected = ok and result ~= nil
    if not ok then bossBombLastError = tostring(result) end
end

local function pruneBombs()
    local now = os.clock()
    for i = #activeBombs, 1, -1 do
        if now >= activeBombs[i].expires then
            table.remove(activeBombs, i)
        end
    end
end

local function updateBombPanel()
    pruneBombs()
    if #activeBombs > 0 then
        local remain = 0
        for _, bomb in ipairs(activeBombs) do
            remain = math.max(remain, bomb.expires - os.clock())
        end
        bombLabel.Text = string.format("AOE: %d CIRCLES ACTIVE | %.1fs", #activeBombs, remain)
        bombLabel.TextColor3 = Color3.fromRGB(255, 110, 110)
    else
        bombLabel.Text = "AOE: NO CIRCLE WARNING"
        bombLabel.TextColor3 = Color3.fromRGB(100, 220, 165)
    end
    dodgeLabel.Text = "DODGE: " .. dodgeState
    bombDebugLabel.Text = string.format("BOSSBOMB: %s | EVENTS: %d | %s",
        bossBombConnected and "CONNECTED" or "FAILED", bossBombEvents, lastBombSummary)
end

local function handleCircleDodge(route)
    pruneBombs()
    updateBombPanel()
    if #activeBombs == 0 then
        if dodgeState ~= "IDLE" then
            releaseKeys()
            dodgeState = "RETURNING TO BOSS"
        end
        return false
    end

    local px, py = getPosition()
    if not px or not py then
        releaseKeys()
        dodgeState = "WAITING FOR POSITION"
        return true
    end

    -- If player is in any active circle, score eight escape directions against ALL circles.
    local insideAny = false
    for _, bomb in ipairs(activeBombs) do
        local d = math.sqrt((px-bomb.x)^2 + (py-bomb.y)^2)
        if d < bomb.r + CONFIG.BOSS_SAFE_MARGIN then insideAny = true break end
    end
    if not insideAny then
        releaseKeys()
        dodgeState = "OUTSIDE ALL CIRCLES"
        return false
    end

    local bestAngle, bestScore = nil, -math.huge
    for step = 0, 15 do
        local angle = (math.pi * 2 * step) / 16
        local tx = px + math.cos(angle) * 95
        local ty = py + math.sin(angle) * 95
        local clearance = math.huge
        for _, bomb in ipairs(activeBombs) do
            local d = math.sqrt((tx-bomb.x)^2 + (ty-bomb.y)^2) - (bomb.r + CONFIG.BOSS_SAFE_MARGIN)
            clearance = math.min(clearance, d)
        end
        if clearance > bestScore then
            bestScore = clearance
            bestAngle = angle
        end
    end

    if bestAngle then
        local targetX = px + math.cos(bestAngle) * 95
        local targetY = py + math.sin(bestAngle) * 95
        moveToward(targetX - px, targetY - py)
        dodgeState = "ESCAPING " .. tostring(#activeBombs) .. " CIRCLES"
    end
    return true
end

--==============================================================--
-- NAVIGATION DISPLAY
--==============================================================--

local function updateDisplay()
    local x, y = getPosition()

    zoneLabel.Text = "ZONE: " .. getZone()

    if x and y then
        positionLabel.Text = string.format(
            "POSITION: %.2f / %.2f",
            x,
            y
        )
    else
        positionLabel.Text = "POSITION: UNKNOWN"
    end

    routeLabel.Text = "ROUTE: " ..
        (selectedRoute and selectedRoute.name or "NONE")

    stageLabel.Text = "STAGE: " .. stage

    if running and selectedRoute then
        local target

        if getZone() == selectedRoute.gate.zone then
            target = selectedRoute.gate
        elseif getZone() == selectedRoute.boss.zone then
            local liveBoss = findBossEntity(selectedRoute)
            local bx, by = entityPosition(liveBoss)
            target = (bx and by) and {x = bx, y = by} or selectedRoute.boss
        end

        if target then
            local distance = distanceTo(target)

            distanceLabel.Text = string.format(
                "DISTANCE TO TARGET: %.1f",
                distance
            )
        else
            distanceLabel.Text = "DISTANCE: --"
        end
    else
        distanceLabel.Text = "DISTANCE: --"
    end

    updateRaidStatus()
    updateBossPanel(selectedRoute)
    updateBombPanel()
end

local function setStatus(message, color)
    statusLabel.Text = message
    statusLabel.TextColor3 = color or Color3.fromRGB(180, 190, 210)
end

--==============================================================--
-- VIRTUAL WASD
--==============================================================--

local function holdKey(name, state)
    if heldKeys[name] == state then
        return
    end

    heldKeys[name] = state

    pcall(function()
        VIM:SendKeyEvent(
            state,
            keyCodes[name],
            false,
            game
        )
    end)
end

releaseKeys = function()
    for name in pairs(keyCodes) do
        holdKey(name, false)
    end
end

moveToward = function(dx, dy)
    local horizontal = math.abs(dx) > CONFIG.AXIS_DEADZONE
    local vertical = math.abs(dy) > CONFIG.AXIS_DEADZONE

    holdKey("A", horizontal and dx < 0)
    holdKey("D", horizontal and dx > 0)
    holdKey("W", vertical and dy < 0)
    holdKey("S", vertical and dy > 0)
end

--==============================================================--
-- STOP
--==============================================================--

local function stopNavigation(message, completed)
    running = false
    session = session + 1
    releaseKeys()
    dodgeState = "IDLE"
    if completed then
        stage = "FLOOR DONE"
        updateDisplay()
        setStatus(message or "FLOOR DONE", Color3.fromRGB(100, 230, 155))
    else
        stage = "IDLE"
        selectedRoute = nil
        updateDisplay()
        setStatus(message or "NAVIGATION STOPPED", Color3.fromRGB(255, 115, 120))
    end
end

--==============================================================--
-- RAID ENTRY
--==============================================================--

local function tryEnter(route)
    if os.clock() - lastRequest < CONFIG.ENTER_RETRY then
        return
    end

    lastRequest = os.clock()

    local ok, accepted, reason = pcall(function()
        return Store.request(route.gate.action)
    end)

    if not ok then
        setStatus(
            "ENTRY ERROR: " .. tostring(accepted),
            Color3.fromRGB(255, 115, 120)
        )
        return
    end

    if accepted then
        setStatus(
            "ENTRY REQUEST ACCEPTED - WAITING FOR ZONE",
            Color3.fromRGB(100, 220, 160)
        )
    else
        setStatus(
            "GATE NOT READY - RETRYING: " .. tostring(reason or "WAITING"),
            Color3.fromRGB(255, 205, 110)
        )
    end
end

--==============================================================--
-- NAVIGATION ENGINE
--==============================================================--

local function startRoute(startFloor)
    if running then stopNavigation("RESTARTING AUTO LOOP") end

    local zone = getZone()
    local floor = startFloor or 1
    if floor == 1 and zone ~= "Town" and zone ~= ROUTES[1].boss.zone then
        setStatus("START IN TOWN OR FLOOR 1", Color3.fromRGB(255, 120, 120))
        return
    elseif floor == 2 and zone ~= ROUTES[2].gate.zone and zone ~= ROUTES[2].boss.zone then
        setStatus("START IN FLOOR 1 GATE OR FLOOR 2", Color3.fromRGB(255, 120, 120))
        return
    end

    session = session + 1
    local mySession = session
    running = true
    lastRequest = 0
    bossEntityId, targetBossName = nil, nil
    bossSeen, bossMissingSince, bossDeathEvent = false, nil, false
    deadBossIds = {}
    bossTargetsSeen, noBossSince, bossCandidateCount = 0, nil, 0
    activeBombs = {}
    dodgeState = "IDLE"
    releaseKeys()

    local lastProgressTime = os.clock()
    local lastProgressPosition = nil
    local floor1Clear = false
    local floor2Clear = false

    task.spawn(function()
        while running and session == mySession do
            updateDisplay()
            if Me.dead then
                releaseKeys()
                setStatus("PLAYER DEAD - WAITING FOR RESPAWN")
                task.wait(0.5)
                continue
            end

            local currentZone = getZone()

            -- Detect successful Gate 2 transition into Floor 2.
            if floor == 1 and currentZone == ROUTES[2].boss.zone then
                floor = 2
                bossEntityId, targetBossName = nil, nil
                bossSeen, bossMissingSince, bossDeathEvent = false, nil, false
                deadBossIds = {}
                bossTargetsSeen, noBossSince, bossCandidateCount = 0, nil, 0
                activeBombs = {}
                lastProgressPosition = nil
                setStatus("FLOOR 2 ENTERED - ACQUIRING BOSS", Color3.fromRGB(100, 230, 155))
            end

            local route = floor == 1 and ROUTES[1] or ROUTES[2]
            selectedRoute = route

            -- Returning to Town after Floor 2 means the full cycle is complete.
            if floor == 2 and currentZone == "Town" then
                releaseKeys()
                floor = 1
                floor1Clear, floor2Clear = false, false
                bossEntityId, targetBossName = nil, nil
                bossSeen, bossMissingSince, bossDeathEvent = false, nil, false
                deadBossIds = {}
                bossTargetsSeen, noBossSince, bossCandidateCount = 0, nil, 0
                activeBombs = {}
                lastRequest = 0
                lastProgressPosition = nil
                route = ROUTES[1]
                selectedRoute = route
                setStatus("CYCLE COMPLETE - RESTARTING FROM GATE 1", Color3.fromRGB(100, 230, 155))
                task.wait(1)
                continue
            end

            local target
            if floor == 1 then
                if currentZone == "Town" then
                    target = ROUTES[1].gate
                    stage = "FLOOR 1: GATE 1"
                elseif currentZone == ROUTES[1].boss.zone then
                    if not floor1Clear then
                        local bossResult = updateBossPanel(ROUTES[1])
                        if bossResult == false then
                            floor1Clear = true
                            releaseKeys()
                            setStatus("FLOOR 1 CLEAR - MOVING TO GATE 2", Color3.fromRGB(100, 230, 155))
                            lastProgressPosition = nil
                        end
                    end
                    if floor1Clear then
                        route = ROUTES[2]
                        selectedRoute = route
                        target = route.gate
                        stage = "FLOOR 1 CLEAR: WAIT GATE 2"
                    else
                        local liveBoss = findBossEntity(ROUTES[1])
                        local bx, by = entityPosition(liveBoss)
                        target = (bx and by) and {x = bx, y = by} or ROUTES[1].boss
                        stage = "FLOOR 1: BOSS"
                    end
                else
                    releaseKeys()
                    setStatus("WAITING FOR FLOOR 1 / TOWN TRANSITION")
                    task.wait(0.3)
                    continue
                end
            else
                if currentZone == ROUTES[2].gate.zone then
                    target = ROUTES[2].gate
                    stage = "FLOOR 2: GATE 2"
                elseif currentZone == ROUTES[2].boss.zone then
                    local bossResult = updateBossPanel(ROUTES[2])
                    if bossResult == false then
                        floor2Clear = true
                        releaseKeys()
                        stage = "FLOOR 2 CLEAR: WAIT TOWN"
                        setStatus("FLOOR 2 CLEAR - WAITING FOR TOWN")
                        task.wait(0.3)
                        continue
                    end
                    local liveBoss = findBossEntity(ROUTES[2])
                    local bx, by = entityPosition(liveBoss)
                    target = (bx and by) and {x = bx, y = by} or ROUTES[2].boss
                    stage = "FLOOR 2: BOSS"
                elseif currentZone == "Town" then
                    -- handled at top of loop
                    task.wait(0.2)
                    continue
                else
                    releaseKeys()
                    setStatus("WAITING FOR FLOOR 2 / TOWN TRANSITION")
                    task.wait(0.3)
                    continue
                end
            end

            if not target then task.wait(0.1) continue end
            local distance, dx, dy = distanceTo(target)
            if distance == math.huge then
                releaseKeys()
                task.wait(0.2)
                continue
            end

            local atGate = (floor == 1 and currentZone == "Town") or
                (floor == 1 and floor1Clear and currentZone == ROUTES[2].gate.zone) or
                (floor == 2 and currentZone == ROUTES[2].gate.zone)
            local atBoss = (floor == 1 and not floor1Clear and currentZone == ROUTES[1].boss.zone) or
                (floor == 2 and currentZone == ROUTES[2].boss.zone)

            if atGate and distance <= CONFIG.ARRIVAL_DISTANCE then
                releaseKeys()
                stage = floor1Clear and "WAITING FOR GATE 2" or (floor == 1 and "WAITING FOR GATE 1" or "WAITING FOR GATE 2")
                setStatus("AT GATE - REQUESTING ENTRY", Color3.fromRGB(255, 205, 110))
                tryEnter(floor1Clear and ROUTES[2] or route)
                task.wait(0.2)
                continue
            end

            if atBoss then
                local bossResult = updateBossPanel(route)
                if bossResult == false then
                    if floor == 1 then
                        floor1Clear = true
                        releaseKeys()
                        setStatus("FLOOR 1 CLEAR - MOVING TO GATE 2", Color3.fromRGB(100, 230, 155))
                    else
                        floor2Clear = true
                        releaseKeys()
                        stage = "FLOOR 2 CLEAR: WAIT TOWN"
                        setStatus("FLOOR 2 CLEAR - WAITING FOR TOWN")
                    end
                    task.wait(0.2)
                    continue
                end
                local dodging = handleCircleDodge(route)
                if not dodging then
                    local liveBoss = findBossEntity(route)
                    local bx, by = entityPosition(liveBoss)
                    if bx and by then
                        target = {x = bx, y = by}
                        distance, dx, dy = distanceTo(target)
                    end
                    if distance <= CONFIG.BOSS_HOLD_DISTANCE then
                        releaseKeys()
                        stage = "BOSS FIGHT"
                        setStatus("BOSS IN RANGE - AUTO-HIT ACTIVE", Color3.fromRGB(100, 230, 155))
                        task.wait(CONFIG.MOVE_INTERVAL)
                        continue
                    end
                else
                    task.wait(CONFIG.MOVE_INTERVAL)
                    continue
                end
            end

            moveToward(dx, dy)
            setStatus(string.format("%s | DISTANCE: %.1f", stage, distance), Color3.fromRGB(110, 190, 255))

            local x, y = getPosition()
            if x and y then
                if not lastProgressPosition then
                    lastProgressPosition = Vector2.new(x, y)
                    lastProgressTime = os.clock()
                elseif (Vector2.new(x, y) - lastProgressPosition).Magnitude >= CONFIG.STUCK_DISTANCE then
                    lastProgressPosition = Vector2.new(x, y)
                    lastProgressTime = os.clock()
                elseif os.clock() - lastProgressTime >= CONFIG.STUCK_TIMEOUT then
                    releaseKeys()
                    setStatus("MOVEMENT BLOCKED - CHECK PATH", Color3.fromRGB(255, 170, 100))
                    task.wait(1)
                    lastProgressPosition = nil
                    lastProgressTime = os.clock()
                end
            end
            task.wait(CONFIG.MOVE_INTERVAL)
        end
        releaseKeys()
    end)
end

--==============================================================--
-- BUTTON EVENTS
--==============================================================--

gate1Button.MouseButton1Click:Connect(function()
    startRoute(1)
end)

gate2Button.MouseButton1Click:Connect(function()
    startRoute(2)
end)

stopButton.MouseButton1Click:Connect(function()
    stopNavigation("MANUALLY STOPPED")
end)

--==============================================================--
-- LIVE MONITOR LOOP
--==============================================================--

task.spawn(function()
    while Gui.Parent do
        updateDisplay()
        task.wait(0.2)
    end
end)

--==============================================================--
-- BOSS SKILL REPORT LOGGER (V8)
-- Hooks the game's BossSkillFx.play entry point, plus BossBomb.
--==============================================================--

local SkillReport = {
    entries = {},
    total = 0,
    hooked = false,
    hookError = "NONE",
    maxEntries = 120,
}

local SKILL_NAMES = {
    S01 = "Rending Quake",
    S02 = "Mire Flood",
    S03 = "Reel-In Hook",
    S04 = "Titan's Hammer",
    S05 = "Magma Geysers",
    S06 = "Star Corona",
    S07 = "Fault Line",
    S08 = "Tidal Rush",
    S09 = "Focusing Lens",
    S10 = "Entangling Moss",
    S11 = "Tribunal Vines",
    S12 = "Pressure Torrent",
    S13 = "Urchin Mortar",
    S14 = "Shell Spiral",
    S15 = "Lost Echo",
    S16 = "Signal Lattice",
    S17 = "Counterweight Swing",
    S18 = "Pressure Plates",
    S19 = "Rib Cage",
    S20 = "Crushing Leap",
    S21 = "Dusk Lanterns",
    S22 = "Storm Hook",
}

local function scalar(v)
    local t = typeof(v)
    if t == "Vector2" then return string.format("(%.2f, %.2f)", v.X, v.Y) end
    if t == "Vector3" then return string.format("(%.2f, %.2f, %.2f)", v.X, v.Y, v.Z) end
    if t == "Color3" then return string.format("Color3(%.2f,%.2f,%.2f)", v.R, v.G, v.B) end
    if t == "Instance" then return v:GetFullName() end
    if type(v) == "string" then return string.format("%q", v) end
    if type(v) == "number" or type(v) == "boolean" or v == nil then return tostring(v) end
    return "<" .. t .. ">"
end

local function compactTable(value, depth, seen)
    if type(value) ~= "table" then return scalar(value) end
    if depth > 2 then return "{...}" end
    if seen[value] then return "<cycle>" end
    seen[value] = true
    local out, count = {}, 0
    for k, v in pairs(value) do
        count = count + 1
        if count > 24 then table.insert(out, "..."); break end
        table.insert(out, tostring(k) .. "=" .. compactTable(v, depth + 1, seen))
    end
    seen[value] = nil
    table.sort(out)
    return "{" .. table.concat(out, ", ") .. "}"
end

local function formatSkillPayload(data)
    local keys = {}
    for k in pairs(data) do table.insert(keys, tostring(k)) end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do
        local v = data[k]
        if k ~= "k" then
            table.insert(out, k .. "=" .. compactTable(v, 0, {}))
        end
    end
    return table.concat(out, " | ")
end

local function addSkillReport(kind, data)
    if type(data) ~= "table" then return end
    local key = tostring(data.k or data.def or kind)
    local skillId = string.sub(key, 1, 3)
    local skillName = SKILL_NAMES[skillId] or "Unmapped / Other FX"
    local bossEntity = data.o and Entities and Entities.get and Entities.get(data.o)
    local bossName = bossEntity and (bossEntity.name or bossEntity.def) or "Unknown source"
    local stamp = os.date("%H:%M:%S")
    local line = string.format(
        "[%s] %s | %s | ID=%s | BOSS=%s | PAYLOAD: %s",
        stamp, kind, skillName, key, tostring(bossName), formatSkillPayload(data)
    )
    SkillReport.total = SkillReport.total + 1
    table.insert(SkillReport.entries, 1, line)
    while #SkillReport.entries > SkillReport.maxEntries do
        table.remove(SkillReport.entries)
    end
end

-- Separate compact report window so the navigator layout stays unchanged.
local ReportGui = Instance.new("Frame")
ReportGui.Name = "BossSkillReport"
ReportGui.Size = UDim2.fromOffset(430, 390)
ReportGui.Position = UDim2.new(1, -450, 0.5, -195)
ReportGui.BackgroundColor3 = Color3.fromRGB(17, 20, 28)
ReportGui.BorderSizePixel = 0
ReportGui.Parent = Gui
Instance.new("UICorner", ReportGui).CornerRadius = UDim.new(0, 9)
local reportStroke = Instance.new("UIStroke")
reportStroke.Color = Color3.fromRGB(75, 95, 130)
reportStroke.Parent = ReportGui

local reportTitle = Instance.new("TextLabel")
reportTitle.BackgroundTransparency = 1
reportTitle.Position = UDim2.fromOffset(12, 7)
reportTitle.Size = UDim2.new(1, -24, 0, 24)
reportTitle.Font = Enum.Font.GothamBold
reportTitle.TextSize = 14
reportTitle.TextXAlignment = Enum.TextXAlignment.Left
reportTitle.TextColor3 = Color3.fromRGB(130, 190, 255)
reportTitle.Text = "BOSS SKILL REPORT | LIVE"
reportTitle.Parent = ReportGui

local reportStatus = Instance.new("TextLabel")
reportStatus.BackgroundTransparency = 1
reportStatus.Position = UDim2.fromOffset(12, 31)
reportStatus.Size = UDim2.new(1, -24, 0, 18)
reportStatus.Font = Enum.Font.Gotham
reportStatus.TextSize = 10
reportStatus.TextXAlignment = Enum.TextXAlignment.Left
reportStatus.TextColor3 = Color3.fromRGB(180, 190, 210)
reportStatus.Text = "Hooking BossSkillFx..."
reportStatus.Parent = ReportGui

local reportScroll = Instance.new("ScrollingFrame")
reportScroll.Position = UDim2.fromOffset(10, 54)
reportScroll.Size = UDim2.new(1, -20, 1, -105)
reportScroll.BackgroundColor3 = Color3.fromRGB(10, 13, 19)
reportScroll.BorderSizePixel = 0
reportScroll.ScrollBarThickness = 5
reportScroll.CanvasSize = UDim2.new()
reportScroll.Parent = ReportGui
Instance.new("UICorner", reportScroll).CornerRadius = UDim.new(0, 6)

local reportText = Instance.new("TextLabel")
reportText.BackgroundTransparency = 1
reportText.Position = UDim2.fromOffset(8, 7)
reportText.Size = UDim2.new(1, -16, 0, 20)
reportText.Font = Enum.Font.Code
reportText.TextSize = 10
reportText.TextColor3 = Color3.fromRGB(220, 225, 235)
reportText.TextXAlignment = Enum.TextXAlignment.Left
reportText.TextYAlignment = Enum.TextYAlignment.Top
reportText.TextWrapped = true
reportText.Text = "Waiting for boss skill events..."
reportText.Parent = reportScroll

local function reportButton(text, x, width, color)
    local b = Instance.new("TextButton")
    b.Position = UDim2.new(0, x, 1, -42)
    b.Size = UDim2.fromOffset(width, 32)
    b.BackgroundColor3 = color
    b.BorderSizePixel = 0
    b.Font = Enum.Font.GothamBold
    b.TextSize = 11
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Text = text
    b.Parent = ReportGui
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
    return b
end

local copyReportButton = reportButton("COPY REPORT", 10, 130, Color3.fromRGB(45, 115, 185))
local clearReportButton = reportButton("CLEAR", 148, 90, Color3.fromRGB(95, 75, 120))

local function refreshSkillReport()
    reportStatus.Text = string.format("HOOK: %s | EVENTS: %d | STORED: %d",
        SkillReport.hooked and "ACTIVE" or "FAILED", SkillReport.total, #SkillReport.entries)
    reportText.Text = #SkillReport.entries > 0
        and table.concat(SkillReport.entries, "\n\n")
        or "Waiting for boss skill events..."
    task.defer(function()
        reportScroll.CanvasSize = UDim2.fromOffset(0, reportText.TextBounds.Y + 18)
    end)
end

copyReportButton.MouseButton1Click:Connect(function()
    local content = "PIXEL EMPIRE BOSS SKILL REPORT\nTOTAL EVENTS: " .. SkillReport.total
        .. "\n\n" .. table.concat(SkillReport.entries, "\n\n")
    local copied = false
    if type(setclipboard) == "function" then
        copied = pcall(setclipboard, content)
    elseif type(toclipboard) == "function" then
        copied = pcall(toclipboard, content)
    end
    reportStatus.Text = copied and "REPORT COPIED TO CLIPBOARD" or "CLIPBOARD API UNAVAILABLE"
end)

clearReportButton.MouseButton1Click:Connect(function()
    table.clear(SkillReport.entries)
    SkillReport.total = 0
    refreshSkillReport()
end)

-- Hook BossSkillFx.play: the decompiled client module routes each incoming skill
-- through this function with payload.k (S01...S22 + optional suffix).
do
    local ok, result = pcall(function()
        local module = require(Client:WaitForChild("BossSkillFx"))
        assert(type(module) == "table" and type(module.play) == "function", "BossSkillFx.play unavailable")
        if not module.__PE_skill_report_wrapped then
            local originalPlay = module.play
            module.play = function(data)
                pcall(addSkillReport, "BOSS SKILL", data)
                return originalPlay(data)
            end
            module.__PE_skill_report_wrapped = true
        end
        return true
    end)
    SkillReport.hooked = ok and result == true
    if not ok then SkillReport.hookError = tostring(result) end
end

-- Also record BossBomb payloads; these may be emitted separately from BossSkillFx.
pcall(function()
    Net.event("BossBomb").OnClientEvent:Connect(function(data)
        pcall(addSkillReport, "BOSS CIRCLE", data)
    end)
end)

-- Draggable report window.
do
    local dragging, dragInput, dragStart, startPos = false, nil, nil, nil
    ReportGui.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = ReportGui.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then dragging = false end
            end)
        end
    end)
    ReportGui.InputChanged:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            dragInput = input
        end
    end)
    UIS.InputChanged:Connect(function(input)
        if dragging and input == dragInput then
            local delta = input.Position - dragStart
            ReportGui.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X,
                startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end)
end

task.spawn(function()
    while Gui.Parent do
        refreshSkillReport()
        task.wait(0.25)
    end
end)

--==============================================================--
-- CLEANUP
--==============================================================--

Gui.Destroying:Connect(function()
    running = false
    session = session + 1
    releaseKeys()
end)

--==============================================================--
-- START
--==============================================================--

updateDisplay()

print("====================================")
print(" PIXEL EMPIRE RAID NAVIGATOR V8")
print(" Room Boss/Mini/Elite Scanner + Nearest Target Rotation + Multi-Circle Dodge + Raid Monitor")
print(" Floor 1: RaidPhase / RaidWave")
print(" Floor 2: R2Phase / R2Fight")
print(" Targets: all boss/mini/elite entities; nearest live target; rotate on die; multiple BossBomb circles")
print("====================================")
