--==============================================================--
-- PIXEL EMPIRE | AUTO RAID V14.6 - BLACK SCREEN TEST 8
-- Copy of autofarmraid.lua without Discord, plus the Reduce lag button.
-- Raid loop, boss tracking, attack dodge and verified loot pickup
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

--==============================================================--
-- LOOT DATA
-- Where the drops are : the game's own LootView table (event mirror as fallback)
-- Whether any are left: the RaidOwed1 / RaidOwed2 player attributes, which are
--                       what the game's "Pick up your loot (N)" banner shows
--==============================================================--

local Loot = {
    collecting = false,
    targetId = nil,
    targetName = nil,
    targetX = nil,
    targetY = nil,
    attempts = {},     -- [id] = times we stood on it and it did not disappear
    cleared = 0,       -- targets whose ID disappeared
    seen = 0,          -- every drop the client knows about
    mine = 0,          -- drops this player may take
    owedNow = 0,
    quietSince = nil,
    searchSince = nil,
    sweepIndex = 1,
    sweepAt = 0,
    bossSpots = {},    -- last known position of each boss-class entity
    mirror = {},
    source = "EVENTS",
    gameTable = nil,
    dumped = false,
    connections = {},
}

-- LootView.clear() closes over exactly one table: the live drop list.
pcall(function()
    local LootView = require(Client:WaitForChild("LootView", 5))
    local readUpvalues = (type(debug) == "table" and debug.getupvalues) or getupvalues
    if type(readUpvalues) ~= "function" or type(LootView.clear) ~= "function" then return end
    for _, value in pairs(readUpvalues(LootView.clear)) do
        if type(value) == "table" and value ~= LootView then
            Loot.gameTable = value
            Loot.source = "GAME"
            break
        end
    end
end)

local function isLootMate(userId)
    local party = Store.party
    if not userId or type(party) ~= "table" or type(party.members) ~= "table" then return false end
    if party.share and party.share.loot == false then return false end
    for _, member in ipairs(party.members) do
        if member.userId == userId then return true end
    end
    return false
end

-- Same ownership rules as LootView.make().
local function isMyLoot(data)
    if data.toss then
        return data.toss ~= Player.UserId and not data.hold
    end
    return data.own == nil
        or data.own == Player.UserId
        or (data.pm == true and isLootMate(data.own))
end

local function mirrorAdd(data)
    if type(data) == "table" and data.id ~= nil then
        Loot.mirror[data.id] = { d = data, mine = isMyLoot(data) }
    end
end

-- Payload shapes are taken from LootView.init():
-- add {d}, take/expire/gone {ids}, sync {list} (adds/updates, not a full snapshot), clear
pcall(function()
    table.insert(Loot.connections, Net.event("Loot").OnClientEvent:Connect(function(payload)
        if type(payload) ~= "table" then return end
        if payload.t == "add" then
            mirrorAdd(payload.d)
        elseif payload.t == "sync" then
            for _, data in ipairs(payload.list or {}) do mirrorAdd(data) end
        elseif payload.t == "take" or payload.t == "expire" or payload.t == "gone" then
            for _, id in ipairs(payload.ids or {}) do Loot.mirror[id] = nil end
        elseif payload.t == "clear" then
            table.clear(Loot.mirror)
        end
    end))
    -- The game empties its list on a real zone change, so the mirror does too.
    table.insert(Loot.connections, Net.event("ZoneChanged").OnClientEvent:Connect(function(data)
        if type(data) == "table" and not data.update and not data.correct then
            table.clear(Loot.mirror)
        end
    end))
end)

-- Number of raid items the server still holds for this player on a floor.
function Loot.owed(floor)
    local value = Player:GetAttribute(floor == 1 and Raid.ATTR_OWED1 or Raid.ATTR_OWED2)
    if type(value) ~= "number" then
        return 0, false
    end
    return value, true
end

function Loot.scan()
    local list = {}
    local seen = 0
    for id, entry in pairs(Loot.gameTable or Loot.mirror) do
        local data = type(entry) == "table" and entry.d
        if type(data) == "table" then
            seen = seen + 1
            local x, y = tonumber(data.x), tonumber(data.y)
            if entry.mine and x and y then
                local raidItem = data.own == Player.UserId and (data.kind == "item"
                    or (data.kind == "stack" and string.sub(tostring(data.s), 1, 5) == "Rune_"))
                local item = data.item
                if type(item) == "table" then item = item.id or item.k or item.name end
                table.insert(list, {
                    id = id,
                    name = tostring(item or data.s or data.kind or "LOOT"),
                    x = x,
                    y = y,
                    raidItem = raidItem,
                })
            end
        end
    end
    Loot.seen, Loot.mine = seen, #list
    return list
end

-- Raid items first, then drops not yet tried, then the nearest.
function Loot.pick(list, owed, px, py)
    local best, bestRank, bestTries, bestDistance
    for _, drop in ipairs(list) do
        local tries = Loot.attempts[drop.id] or 0
        -- Ordinary drops are skipped after one failed try (e.g. unticked rarity).
        -- Our raid items are retried for as long as the server still owes us loot.
        if tries < 1 or (owed > 0 and drop.raidItem) then
            local rank = drop.raidItem and 0 or 1
            local distance = (drop.x - px)^2 + (drop.y - py)^2
            local better = best == nil
            if not better then
                if tries ~= bestTries then
                    better = tries < bestTries
                elseif rank ~= bestRank then
                    better = rank < bestRank
                else
                    better = distance < bestDistance
                end
            end
            if better then
                best, bestRank, bestTries, bestDistance = drop, rank, tries, distance
            end
        end
    end
    return best
end

function Loot.setTarget(drop)
    local now = os.clock()
    Loot.targetId = drop and drop.id or nil
    Loot.targetName = drop and drop.name or nil
    Loot.targetX = drop and drop.x or nil
    Loot.targetY = drop and drop.y or nil
    Loot.arrivedAt = nil
    Loot.progressX, Loot.progressY, Loot.progressAt = nil, nil, now
    Loot.sideSteps, Loot.sideUntil = 0, 0
end

function Loot.stop()
    Loot.collecting = false
    Loot.quietSince, Loot.searchSince = nil, nil
    Loot.setTarget(nil)
end

-- Called when the floor changes. Never wipes the drop list itself.
function Loot.resetFloor()
    Loot.stop()
    Loot.attempts = {}
    Loot.bossSpots = {}
    Loot.cleared = 0
    Loot.dumped = false
    Loot.gaveUp = false
    Loot.raidCounted = false
end

local Entities = require(Client:WaitForChild("Entities"))

--==============================================================--
-- CONFIG
--==============================================================--

local CONFIG = {
    GATE_DISTANCE = 6,         -- this close to the middle of a gate before asking to enter
    GATE_STEP_OFF = 0.35,      -- refused at an open gate: walk off it this many seconds, then back
    MOVE_INTERVAL = 0.05,
    LOOP_TIMEOUT = 6,          -- raid loop silent for this long: restart it
    ENTER_RETRY = 2,
    AXIS_DEADZONE = 2.5,
    STUCK_TIMEOUT = 1.5,       -- no movement for this long: step sideways
    STUCK_DISTANCE = 2,
    DODGE_MARGIN = 10,         -- distance kept from the edge of an attack
    SPIN_DISTANCE = 195,       -- distance from the Scissor Spin (tuned in game; it reaches 180)
    SPIN_TIME = 3,             -- stay away this many seconds after the boss starts it
    FLOOR2_DODGE_ONLY = { spin = true }, -- floor 2 attacks worth dodging; nil = dodge all
    DODGE_LEAD = 0.25,         -- be out this many seconds before the hit (lag)
    DODGE_HORIZON = 3.2,       -- plan this many seconds ahead
    BOSS_RETURN_DISTANCE = 12,
    BOSS_DEATH_CONFIRM = 8, -- wait for the next room target to spawn/replicate
    BOSS_MATCH_DISTANCE = 9999,
    BOSS_HOLD_DISTANCE = 10,   -- used while no boss is in sight
    BOSS_RANGE = 100,          -- distance kept from a boss (the game cannot aim past 185)
    BOSS_RANGE_FLOOR2 = 130,   -- same on floor 2: a shorter way out of the Scissor Spin
    BACK_OFF = true,           -- keep BOSS_RANGE when the boss comes closer; false: stand still
    BOSS_RANGE_SLACK = 14,     -- back off once the boss is this much closer (30 FPS walks in bigger steps)
    BOSS_REACQUIRE_DISTANCE = 14,
    ARENA_RADIUS = 220,        -- stay this close to the middle of the boss room
    RUN_FROM_TETHER = false,   -- true: run from the Seamstress's thread to snap it
    LOOT_ARRIVAL = 9,          -- item pickup radius in the game is 14
    LOOT_CREEP_AFTER = 1.5,    -- still there after this long: step closer
    LOOT_RETRY_AFTER = 6,      -- still there after this long: try another drop, then come back
    LOOT_RETRY_ORDINARY = 3,   -- same for ordinary drops, which are then skipped
    LOOT_GIVE_UP = 15,         -- floor 1: nothing picked up for this long: go to gate 2
    LOOT_SETTLE = 4,           -- nothing owed and nothing visible for this long = cleared
    LOOT_SETTLE_UNKNOWN = 6,   -- same, when the owed attribute is not set
    LOOT_SEARCH_DELAY = 2,     -- loot owed but not visible: wait, then walk the boss spots
    LOOT_STUCK_TIME = 1.5,
    AUTO_LOCK_DAMAGE = 360000, -- lock found weapons with at least this Weapon Damage; nil = off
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
local stage = "Idle"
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
local finalBossSeen = false
local targetBossName = nil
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

local THEME = {
    window = Color3.fromRGB(20, 17, 26),
    card = Color3.fromRGB(31, 27, 40),
    line = Color3.fromRGB(62, 53, 78),
    text = Color3.fromRGB(238, 233, 244),
    muted = Color3.fromRGB(160, 151, 175),
    gold = Color3.fromRGB(232, 184, 92),
    goldText = Color3.fromRGB(34, 25, 10),
    green = Color3.fromRGB(118, 204, 152),
    red = Color3.fromRGB(222, 84, 88),
}

local WINDOW_WIDTH = 300
local HEADER_HEIGHT = 40
local WINDOW_HEIGHT = 460

local UI = { connections = {}, minimized = false }

local function make(class, parent, props)
    local obj = Instance.new(class)
    for key, value in pairs(props) do obj[key] = value end
    obj.Parent = parent
    return obj
end

local function round(obj, radius)
    make("UICorner", obj, { CornerRadius = UDim.new(0, radius) })
end

local function makeText(parent, text, x, y, width, height, size, color, bold)
    return make("TextLabel", parent, {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(x, y),
        Size = UDim2.fromOffset(width, height),
        Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham,
        Text = text,
        TextSize = size,
        TextColor3 = color,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Center,
        TextTruncate = Enum.TextTruncate.AtEnd,
    })
end

local function makeCard(parent, x, y, width, height)
    local card = make("Frame", parent, {
        Position = UDim2.fromOffset(x, y),
        Size = UDim2.fromOffset(width, height),
        BackgroundColor3 = THEME.card,
        BorderSizePixel = 0,
    })
    round(card, 8)
    return card
end

local function makeButton(parent, text, x, y, width, height, background, textColor)
    local obj = make("TextButton", parent, {
        Position = UDim2.fromOffset(x, y),
        Size = UDim2.fromOffset(width, height),
        BackgroundColor3 = background,
        BorderSizePixel = 0,
        Font = Enum.Font.GothamBold,
        Text = text,
        TextSize = 13,
        TextColor3 = textColor,
    })
    round(obj, 8)
    return obj
end

local Gui = make("ScreenGui", CoreGui, {
    Name = "PE_RaidNavigator",
    ResetOnSpawn = false,
    DisplayOrder = 999,
})

local Main = make("Frame", Gui, {
    AnchorPoint = Vector2.new(0, 0.5),
    Position = UDim2.new(0, 16, 0.5, 0),
    Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT),
    BackgroundColor3 = THEME.window,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Active = true, -- clicks on the window do not reach the game
})
round(Main, 12)
make("UIStroke", Main, { Color = THEME.line, Thickness = 1 })

-- Shrinks the window on small screens so it always fits.
do
    local camera = workspace.CurrentCamera
    local height = camera and camera.ViewportSize.Y or 0
    if height > 0 then
        make("UIScale", Main, { Scale = math.clamp((height - 32) / WINDOW_HEIGHT, 0.6, 1) })
    end
end

-- Header: drag handle, running light, minimize and close.

local Header = make("Frame", Main, {
    Size = UDim2.fromOffset(WINDOW_WIDTH, HEADER_HEIGHT),
    BackgroundTransparency = 1,
    Active = true,
})

UI.light = make("Frame", Header, {
    Position = UDim2.fromOffset(14, 16),
    Size = UDim2.fromOffset(8, 8),
    BackgroundColor3 = THEME.muted,
    BorderSizePixel = 0,
})
round(UI.light, 4)

makeText(Header, "Auto Raid (test 8)", 30, 0, 180, HEADER_HEIGHT, 15, THEME.text, true)

UI.minimize = makeButton(Header, "-", WINDOW_WIDTH - 72, 7, 28, 26, THEME.card, THEME.muted)
UI.log = makeButton(Header, "Log", WINDOW_WIDTH - 122, 7, 44, 26, THEME.card, THEME.muted)
UI.log.TextSize = 12
UI.close = makeButton(Header, "X", WINDOW_WIDTH - 38, 7, 28, 26, THEME.card, THEME.muted)

local Body = make("Frame", Main, {
    Position = UDim2.fromOffset(0, HEADER_HEIGHT),
    Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT - HEADER_HEIGHT),
    BackgroundTransparency = 1,
})

-- What the script is doing right now.

do
    local card = makeCard(Body, 10, 0, 280, 66)
    UI.stage = makeText(card, "Idle", 12, 8, 256, 18, 14, THEME.gold, true)
    UI.status = makeText(card, "Press Start in Town or on floor 1.", 12, 27, 256, 32, 12, THEME.text)
    UI.status.TextWrapped = true
    UI.status.TextYAlignment = Enum.TextYAlignment.Top
end

-- Location, raid progress and timer.

do
    local function tile(name, x, width)
        local card = makeCard(Body, x, 74, width, 46)
        makeText(card, name, 10, 6, width - 14, 14, 11, THEME.muted)
        return makeText(card, "--", 10, 21, width - 14, 18, 13, THEME.text, true)
    end
    UI.location = tile("Location", 10, 86)
    UI.progress = tile("Progress", 102, 112)
    UI.timer = tile("Time left", 220, 70)
end

-- Current target: the boss while fighting, the drop while looting.

do
    local card = makeCard(Body, 10, 128, 280, 76)
    UI.targetKind = makeText(card, "Target", 12, 8, 170, 14, 11, THEME.muted)
    UI.targetValue = makeText(card, "", 184, 8, 84, 14, 12, THEME.text, true)
    UI.targetValue.TextXAlignment = Enum.TextXAlignment.Right
    UI.targetName = makeText(card, "None", 12, 23, 256, 18, 13, THEME.text, true)
    local track = make("Frame", card, {
        Position = UDim2.fromOffset(12, 45),
        Size = UDim2.fromOffset(256, 5),
        BackgroundColor3 = THEME.line,
        BorderSizePixel = 0,
    })
    round(track, 3)
    UI.bar = make("Frame", track, {
        Size = UDim2.fromScale(0, 1),
        BackgroundColor3 = THEME.red,
        BorderSizePixel = 0,
    })
    round(UI.bar, 3)
    UI.targetInfo = makeText(card, "", 12, 55, 256, 14, 11, THEME.muted)
end

-- Bag space and the results since Start.

do
    local function tile(name, x, y, width)
        local card = makeCard(Body, x, y, width, 46)
        makeText(card, name, 10, 6, width - 14, 14, 11, THEME.muted)
        return makeText(card, "--", 10, 21, width - 14, 18, 13, THEME.text, true)
    end
    UI.bag = tile("Bag", 10, 212, 88)
    UI.raids = tile("Raids done", 106, 212, 88)
    UI.runtime = tile("Running for", 202, 212, 88)
    UI.gear = tile("Equipment found", 10, 266, 136)
    UI.runes = tile("Runes found", 154, 266, 136)
    UI.gear.Size = UDim2.fromOffset(74, 18)
    UI.viewGear = makeButton(Body, "View", 94, 276, 46, 26, THEME.line, THEME.text)
    UI.viewGear.TextSize = 12
    UI.runes.Size = UDim2.fromOffset(74, 18)
    UI.viewRunes = makeButton(Body, "View", 238, 276, 46, 26, THEME.line, THEME.text)
    UI.viewRunes.TextSize = 12
end

-- Start buttons while stopped, one Stop button while running.

local gate1Button = makeButton(Body, "Start", 10, 320, 136, 46, THEME.gold, THEME.goldText)
local gate2Button = makeButton(Body, "Start from floor 2", 154, 320, 136, 46, THEME.card, THEME.text)
local stopButton = makeButton(Body, "Stop", 10, 320, 280, 46, THEME.red, THEME.text)
gate2Button.TextSize = 12
stopButton.Visible = false

UI.minimize.MouseButton1Click:Connect(function()
    UI.minimized = not UI.minimized
    -- Keep the header in place: the window is anchored at its vertical middle.
    local scale = Main:FindFirstChildOfClass("UIScale")
    local shift = (WINDOW_HEIGHT - HEADER_HEIGHT) / 2 * (scale and scale.Scale or 1)
    if UI.minimized then shift = -shift end
    local position = Main.Position
    Body.Visible = not UI.minimized
    Main.Size = UDim2.fromOffset(WINDOW_WIDTH, UI.minimized and HEADER_HEIGHT or WINDOW_HEIGHT)
    Main.Position = UDim2.new(position.X.Scale, position.X.Offset, position.Y.Scale, position.Y.Offset + shift)
    UI.minimize.Text = UI.minimized and "+" or "-"
end)

UI.close.MouseButton1Click:Connect(function()
    Gui:Destroy() -- the cleanup handler below stops the raid loop
end)

--==============================================================--
-- DRAG SUPPORT
--==============================================================--

do
    local dragInput, dragStart, startPosition

    Header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragInput = input
            dragStart = input.Position
            startPosition = Main.Position
        end
    end)

    table.insert(UI.connections, UIS.InputChanged:Connect(function(input)
        if not dragInput then return end
        -- A touch drag only follows the finger that started it.
        if input ~= dragInput and not (input.UserInputType == Enum.UserInputType.MouseMovement
            and dragInput.UserInputType == Enum.UserInputType.MouseButton1) then
            return
        end
        local delta = input.Position - dragStart
        Main.Position = UDim2.new(
            startPosition.X.Scale, startPosition.X.Offset + delta.X,
            startPosition.Y.Scale, startPosition.Y.Offset + delta.Y
        )
    end))

    table.insert(UI.connections, UIS.InputEnded:Connect(function(input)
        if input == dragInput or input.UserInputType == Enum.UserInputType.MouseButton1 then
            dragInput = nil
        end
    end))
end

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
-- RAID STATUS
--==============================================================--

-- "HollowchainPrince" / "RS_R01_Weapon" -> readable text
local function readable(value)
    if type(value) == "table" then value = value.en end
    local text = tostring(value or "")
    text = text:gsub("^B21", ""):gsub("_", " "):gsub("(%l)(%u)", "%1 %2")
    return (text:gsub("^%l", string.upper))
end

local PHASE_NAMES = {
    wait = "Waiting",
    count = "Starting",
    minis = "Mini-bosses",
    rise = "Boss rising",
    offer = "Gate offer",
    done = "Cleared",
}

local function updateRaidStatus()
    local zone = getZone()
    local location, progress, remaining = readable(zone), "--", nil

    if zone == Raid.ZONE then
        local phase = workspace:GetAttribute(Raid.ATTR_PHASE)
        location = "Floor 1"
        remaining = getRemaining(Raid.ATTR_PHASE_END)
        if phase == "wave" then
            progress = string.format("Wave %s/%s",
                tostring(workspace:GetAttribute(Raid.ATTR_WAVE) or "?"), tostring(Raid.WAVES))
        elseif phase then
            progress = PHASE_NAMES[phase] or readable(phase)
        end
    elseif zone == Raid2.ZONE then
        local phase = workspace:GetAttribute(Raid2.ATTR_PHASE)
        local fight = workspace:GetAttribute(Raid2.ATTR_FIGHT)
        location = "Floor 2"
        if fight == "count" or fight == "done" then
            remaining = getRemaining(Raid2.ATTR_FIGHT_END)
        elseif phase == "offer" then
            remaining = getRemaining(Raid2.ATTR_OFFER)
        elseif phase == "live" then
            remaining = getRemaining(Raid2.ATTR_CLOSE)
        end
        if fight then
            progress = PHASE_NAMES[fight] or readable(fight)
        end
    end

    UI.location.Text = location
    UI.progress.Text = progress
    UI.timer.Text = remaining and remaining > 0 and formatTime(remaining) or "--"
end

-- fraction: 0..1 fills the bar
local function showTarget(kind, name, value, fraction, info, barColor)
    UI.targetKind.Text = kind
    UI.targetName.Text = name
    UI.targetValue.Text = value or ""
    UI.bar.Size = UDim2.fromScale(math.clamp(fraction or 0, 0, 1), 1)
    UI.bar.BackgroundColor3 = barColor or THEME.red
    UI.targetInfo.Text = info or ""
    UI.targetInfo.TextColor3 = THEME.muted
end

--==============================================================--
-- BOSS ENTITY TRACKING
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
        bossCandidateCount = 0
        return nil
    end

    local ranked = {}
    local px, py = getPosition()

    for id, entity in pairs(views) do
        if entity and isBossCandidate(entity) and not deadBossIds[tostring(id)] then
            local ex, ey = entityPosition(entity)
            local labelName = tostring(entity.name or entity.def or "UNKNOWN")
            local class = truthyFlag(entity.boss) and "BOSS"
                or (truthyFlag(entity.mini) and "MINI" or "ELITE")

            if ex and ey then
                Loot.bossSpots[tostring(id)] = { x = ex, y = ey, at = os.clock() }
            end

            local d = math.huge
            if ex and ey and px and py then
                d = math.sqrt((ex - px)^2 + (ey - py)^2)
                -- Floor 2: something in the room goes before something at the far walls.
                if route == ROUTES[2] and math.sqrt((ex - route.boss.x)^2 + (ey - route.boss.y)^2) > 400 then
                    d = d + 10000
                end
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
        showTarget("Target", "None")
        return nil
    end

    if Loot.collecting then
        local total = Loot.cleared + Loot.mine
        local info
        if Loot.targetX then
            info = string.format("%.0f away, ", (distanceTo({ x = Loot.targetX, y = Loot.targetY })))
        else
            info = ""
        end
        showTarget("Loot", Loot.targetName and readable(Loot.targetName) or "No drop in sight",
            string.format("%d left", math.max(Loot.mine, Loot.owedNow)),
            total > 0 and Loot.cleared / total or 0,
            info .. string.format("server holds %d (source: %s)", Loot.owedNow, Loot.source:lower()),
            THEME.gold)
        return nil
    end

    local entity = findBossEntity(route)
    if entity then
        bossSeen = true
        bossMissingSince = nil
        local entityName = normalizedName(entity.name or entity.def)
        local finalName = normalizedName(route.boss.name)
        if finalName ~= "" and string.find(entityName, finalName, 1, true) then
            finalBossSeen = true
        end

        local ex, ey = entityPosition(entity)
        local hpFrac = tonumber(entity.hpFrac)
        if not hpFrac then
            local hp, maxHp = tonumber(entity.hp), tonumber(entity.maxHp)
            if hp and maxHp and maxHp > 0 then hpFrac = hp / maxHp end
        end

        local class = truthyFlag(entity.boss) and "Boss"
            or (truthyFlag(entity.mini) and "Mini-boss" or "Elite")
        local info = ex and ey and string.format("%.0f away", (distanceTo({ x = ex, y = ey }))) or ""
        if bossCandidateCount > 1 then
            info = info .. string.format(", %d more in the room", bossCandidateCount - 1)
        end
        showTarget(class, readable(entity.name or entity.def or "Unknown"),
            hpFrac and string.format("%.1f%%", math.clamp(hpFrac, 0, 1) * 100) or "",
            hpFrac or 0, info)
        return entity
    end

    if bossTargetsSeen > 0 then
        noBossSince = noBossSince or os.clock()
        showTarget("Target", "Waiting for the next one")
        -- Fallback only: the raid state normally decides when the floor is finished.
        if finalBossSeen and os.clock() - noBossSince >= CONFIG.BOSS_DEATH_CONFIRM then
            return false
        end
    else
        showTarget("Target", "Looking for a boss")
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

--==============================================================--
-- DODGE
-- Raid attacks arrive on the "Combat" remote as a list of events:
--   t = "tele"                      red warning (circle, cone, line, ring)
--   t = "wave", "rring", "storm"... moving attacks
--   k = "spin", "toss", "fan"...    floor 2 bosses
-- Every attack becomes a hazard: a shape and the time span in which it hurts.
-- The planner then picks the walk that stays out of all of them and ends
-- closest to the boss.
--==============================================================--

local Dodge = {
    hazards = {},
    known = {},        -- event kinds already printed
    freeCache = {},
    active = false,
    lastDirection = 0,
}

-- The eight directions WASD can produce.
Dodge.directions = {}
for step = 0, 7 do
    local angle = step * math.pi / 4
    Dodge.directions[step + 1] = { math.cos(angle), math.sin(angle) }
end

Dodge.walkTimes = { 0.15, 0.35, 0.6, 0.95, 1.4, 2, 3 }

function Dodge.clear()
    Dodge.hazards = {}
    Dodge.active = false
end

-- from / to: seconds from now. distance(x, y, clock): how far outside the shape
-- a point is (negative = inside).
function Dodge.add(from, to, distance, options)
    if #Dodge.hazards >= 120 then return end
    options = options or {}
    local now = os.clock()
    table.insert(Dodge.hazards, {
        from = now + from,
        to = now + math.min(to, 20),
        distance = distance,
        margin = options.margin or CONFIG.DODGE_MARGIN,
        soft = options.soft or 8, -- extra room we like to have, but do not need
        step = options.step or 0.2,
        id = options.id,
        center = options.center,
        kind = Dodge.kind or "?",
    })
end

-- An attack that lands once, `delay` seconds from now.
function Dodge.addHit(delay, distance, options)
    Dodge.add(delay - CONFIG.DODGE_LEAD, delay + 0.15, distance, options)
end

-- Shapes ---------------------------------------------------------

function Dodge.circle(x, y, radius)
    return function(px, py)
        return math.sqrt((px - x)^2 + (py - y)^2) - radius
    end
end

-- Circle that stays on an entity; falls back to the start position.
function Dodge.entityCircle(id, x, y, radius)
    return function(px, py)
        local ex, ey = entityPosition(Entities.get(id))
        if ex and ey then x, y = ex, ey end
        return math.sqrt((px - x)^2 + (py - y)^2) - radius
    end
end

function Dodge.segment(x0, y0, x1, y1, halfWidth)
    local dx, dy = x1 - x0, y1 - y0
    local length2 = math.max(dx * dx + dy * dy, 0.01)
    return function(px, py)
        local along = math.clamp(((px - x0) * dx + (py - y0) * dy) / length2, 0, 1)
        return math.sqrt((px - x0 - dx * along)^2 + (py - y0 - dy * along)^2) - halfWidth
    end
end

function Dodge.cone(x, y, angle, length, halfAngle)
    return function(px, py)
        local dx, dy = px - x, py - y
        local distance = math.sqrt(dx * dx + dy * dy)
        local off = math.atan2(dy, dx) - angle
        off = math.abs(math.atan2(math.sin(off), math.cos(off))) - halfAngle
        local side = distance * math.sin(math.clamp(off, -math.pi / 2, math.pi / 2))
        return math.max(side, distance - length)
    end
end

-- Dangerous between inner and outer, safe in the middle.
function Dodge.band(x, y, inner, outer)
    return function(px, py)
        local distance = math.sqrt((px - x)^2 + (py - y)^2)
        return math.max(inner - distance, distance - outer)
    end
end

-- Shock ring that grows from r0 to r1.
function Dodge.addWave(delay, x, y, r0, r1, speed, width)
    speed = math.max(speed, 1)
    local start = os.clock() + delay
    Dodge.add(delay, delay + (r1 - r0) / speed, function(px, py, clock)
        local radius = r0 + speed * math.max(0, clock - start)
        return math.abs(math.sqrt((px - x)^2 + (py - y)^2) - radius) - width / 2
    end, { step = 0.08, margin = 5 })
end

-- Projectile flying in a straight line.
function Dodge.addShot(x, y, angle, speed, range, radius, id)
    speed = math.max(speed, 1)
    local start = os.clock()
    local vx, vy = math.cos(angle) * speed, math.sin(angle) * speed
    local life = range / speed
    Dodge.add(0, life, function(px, py, clock)
        local t = math.clamp(clock - start, 0, life)
        -- Cover the path of the next 0.1 s so fast shots are not stepped over.
        return Dodge.segment(x + vx * t, y + vy * t,
            x + vx * (t + 0.1), y + vy * (t + 0.1), radius)(px, py)
    end, { step = 0.1, margin = 6, id = id })
end

-- Events ---------------------------------------------------------

local function num(value, default)
    return tonumber(value) or default
end

function Dodge.isPlayer(id)
    if id == nil then return false end
    local entity = Entities.get(id)
    return entity ~= nil and entity.kind == "player"
end

function Dodge.isMonster(id)
    if id == nil then return false end
    local entity = Entities.get(id)
    return entity ~= nil and entity.kind == "monster"
end

-- A list of { x0, y0, x1, y1 } lines.
function Dodge.isLineList(list)
    return type(list) == "table" and type(list[1]) == "table" and tonumber(list[1][4]) ~= nil
end

function Dodge.telegraph(e)
    local x, y = num(e.x), num(e.y)
    local delay = num(e.d, 0.5)
    local follow = e.follow or e.fol
    if follow ~= nil and follow == Entities.localId() then
        return -- glued to us: walking cannot avoid it
    end
    if not x or not y then return end

    if e.shape == "cone" then
        local half = num(e.half)
        if not half then
            local full = num(e.ang) or num(e.deg) or num(e.arc)
            half = full and full / 2 or 36
        end
        if half > math.pi then half = math.rad(half) end
        local angle = e.dx and math.atan2(num(e.dy, 0), num(e.dx, 1)) or num(e.a, 0)
        Dodge.addHit(delay, Dodge.cone(x, y, angle, num(e.len) or num(e.r, 170), half))
    elseif e.shape == "line" then
        local length = num(e.len, 200)
        Dodge.addHit(delay, Dodge.segment(x, y,
            x + num(e.dx, 1) * length, y + num(e.dy, 0) * length, num(e.w, 56) / 2))
    elseif e.shape == "ring" then
        Dodge.addHit(delay, Dodge.band(x, y, num(e.inner, 0), num(e.r, 380)))
    else
        local radius = num(e.r, 18)
        Dodge.addHit(delay, follow ~= nil
            and Dodge.entityCircle(follow, x, y, radius) or Dodge.circle(x, y, radius))
    end
end

Dodge.byType = {
    tele = Dodge.telegraph,

    wave = function(e)
        Dodge.addWave(0, e.x, e.y, num(e.r0, 0), num(e.r1, 190), num(e.sp, 140), num(e.w, 18))
    end,
    rring = function(e)
        for index = 0, num(e.n, 3) - 1 do
            Dodge.addWave(num(e.start, 0.6) + index * num(e.gap, 0.35),
                e.x, e.y, 0, num(e.max, 190), num(e.speed, 140), 12)
        end
    end,
    -- Chain bursting out of the floor, then standing there.
    raidChain = function(e)
        local warn = num(e.warn, 1)
        Dodge.add(warn - CONFIG.DODGE_LEAD, warn + num(e.hold, 1.45), Dodge.circle(e.x, e.y, 16))
    end,
    storm = function(e)
        local form, travel = num(e.form, 0.66), num(e.T, 0.8)
        for index = 2, #e.pts do
            local a, b = e.pts[index - 1], e.pts[index]
            Dodge.add(form - CONFIG.DODGE_LEAD, form + travel + 0.25,
                Dodge.segment(a[1], a[2], b[1], b[2], num(e.w, 40) / 2))
        end
    end,
    -- Beams that spiral into the centre and explode there.
    lspiral = function(e)
        local warn, travel = num(e.T0, 1), num(e.T1, 2)
        local start = os.clock() + warn
        for _, beam in ipairs(e.ps) do
            Dodge.add(warn - CONFIG.DODGE_LEAD, warn + travel, function(px, py, clock)
                local t = math.clamp((clock - start) / travel, 0, 1)
                t = t * t * (3 - 2 * t)
                local angle, radius = beam[1] + t * math.pi * 2.4, beam[2] * (1 - t)
                return math.sqrt((px - e.x - math.cos(angle) * radius)^2
                    + (py - e.y - math.sin(angle) * radius * 0.8)^2) - 13
            end, { step = 0.1 })
        end
        Dodge.addHit(warn + travel, Dodge.circle(e.x, e.y, 75))
    end,
    pool = function(e)
        if Dodge.isMonster(e.m or e.o) then
            Dodge.add(0, num(e.d, 3), Dodge.circle(e.x, e.y, num(e.r, 20)), { margin = 6 })
        end
    end,
    proj = function(e)
        -- Homing shots cannot be outwalked, so they are left alone.
        if e.s == "enemy" and e.h == nil and e.a then
            Dodge.addShot(e.x, e.y, e.a, num(e.v, 63), num(e.r, 300), 6, e.id)
        end
    end,
    pend = function(e)
        for index = #Dodge.hazards, 1, -1 do
            if Dodge.hazards[index].id ~= nil and Dodge.hazards[index].id == e.id then
                table.remove(Dodge.hazards, index)
            end
        end
    end,
}

-- Floor 2 only. Payload fields come from B21Fx (Seamstress) and Raid2MiniFx.
Dodge.byKey = {
    spin = function(e)
        local windUp = num(e.w, 0.55)
        Dodge.add(windUp - CONFIG.DODGE_LEAD, CONFIG.SPIN_TIME,
            function(px, py)
                return math.sqrt((px - e.x)^2 + (py - e.y)^2) - CONFIG.SPIN_DISTANCE
            end, { margin = 0, soft = 0, center = { x = e.x, y = e.y } })
        -- Where were we when it started to hurt, and did we survive?
        task.delay(windUp, function()
            local x, y = getPosition()
            if not running or not x or not y then return end
            local distance = math.sqrt((x - e.x)^2 + (y - e.y)^2)
            Dodge.log(string.format("RESULT: %.0f from the scissors when they hit, %s", distance,
                Me.dead and "already dead" or (distance > 180 and "safe" or "NOT out yet")))
            if Me.dead then return end
            task.wait(2)
            if Me.dead then Dodge.log("RESULT: died within 2 s") end
        end)
    end,
    toss = function(e)
        local range, angle = num(e.r, 360), num(e.a, 0)
        Dodge.add(0, 1.45, Dodge.segment(e.x, e.y,
            e.x + math.cos(angle) * range, e.y + math.sin(angle) * range, 20))
    end,
    crescent = function(e)
        Dodge.addShot(e.x, e.y, num(e.a, 0), num(e.v, 900), num(e.r, 700), 40)
    end,
    stomp = function(e)
        Dodge.addHit(0.25, Dodge.circle(e.x, e.y, 110))
    end,
    dash = function(e)
        Dodge.add(0, num(e.d, 0.3) + 0.15, Dodge.segment(e.x0, e.y0, e.x1, e.y1, 25))
    end,
    charge = function(e)
        Dodge.addHit(num(e.d, 2.4), Dodge.circle(e.x, e.y, 120))
    end,
    red = function(e)
        Dodge.addHit(num(e.d, 0.3), Dodge.circle(e.x, e.y, num(e.r, 60)))
    end,
    fan = function(e)
        for _, angle in ipairs(e.a) do
            Dodge.addShot(e.x, e.y, angle, num(e.v, 600), num(e.r, 260), 14)
        end
    end,
    vortex = function(e)
        local duration = num(e.d, 2)
        Dodge.add(duration - 0.4, duration + 1, Dodge.circle(e.x, e.y, num(e.r, 300)))
    end,
    tri = function(e)
        local warn, duration = num(e.ch, 2.4), num(e.d, 7)
        for index = 1, 3 do
            local a, b = e.c[index], e.c[index % 3 + 1]
            Dodge.add(warn - CONFIG.DODGE_LEAD, warn + duration,
                Dodge.segment(a[1], a[2], b[1], b[2], 12))
        end
    end,
    roll = function(e)
        Dodge.add(0, num(e.d, 0.9), Dodge.segment(e.x0, e.y0, e.x1, e.y1, 22))
    end,
    swoop = function(e)
        Dodge.add(0, 2.5, Dodge.circle(e.x, e.y, 40))
    end,
    -- Drains life until we are far enough from the caster.
    tether = function(e)
        -- The snapping distance is unknown, so by default we stay and keep hitting.
        if CONFIG.RUN_FROM_TETHER and e.p ~= nil and e.p == Entities.localId() then
            Dodge.add(0, math.min(num(e.d, 6), 6),
                Dodge.entityCircle(e.id, num(e.x, 0), num(e.y, 0), 240),
                { id = "tether" .. tostring(e.id), step = 0.4 })
        end
    end,
    untether = function(e)
        if e.p == Entities.localId() then
            Dodge.byType.pend({ id = "tether" .. tostring(e.id) })
        end
    end,
}

-- Prints each event kind once, so missing attacks can be found in the console.
function Dodge.logKind(e, handled)
    local kind = tostring(e.t) .. (type(e.k) == "string" and ("/" .. e.k) or "")
        .. (e.shape and ("/" .. tostring(e.shape)) or "")
    if Dodge.known[kind] then return end
    Dodge.known[kind] = true
    local fields = {}
    for key, value in pairs(e) do
        table.insert(fields, tostring(key) .. "=" .. (type(value) == "table" and "{...}" or tostring(value)))
    end
    table.sort(fields)
    print(string.format("[PE DODGE] %s %s: %s", handled and "dodges" or "ignores",
        kind, table.concat(fields, " ")))
end

-- On floor 2 we hold our ground against everything except the listed attacks.
function Dodge.isIgnored(kind)
    local only = CONFIG.FLOOR2_DODGE_ONLY
    return only ~= nil and getZone() == Raid2.ZONE and not only[kind]
end

function Dodge.onEvent(e)
    if e.t == "b21set" or Dodge.isPlayer(e.m or e.o) then return end
    local handler = Dodge.byType[e.t]
    if not handler and getZone() == Raid2.ZONE and type(e.k) == "string" then
        handler = Dodge.byKey[e.k]
    end
    if not handler then
        -- Laser lines and meteors, recognised by their payload.
        if Dodge.isLineList(e.b) then
            handler = function()
                local delay = num(e.d, 1.2)
                for _, line in ipairs(e.b) do
                    Dodge.add(delay - CONFIG.DODGE_LEAD, delay + 0.35,
                        Dodge.segment(line[1], line[2], line[3], line[4], num(e.w, 18) / 2))
                end
            end
        elseif type(e.m) == "table" and type(e.m[1]) == "table" and tonumber(e.m[1][2]) then
            handler = function()
                for _, rock in ipairs(e.m) do
                    Dodge.addHit(num(e.d, 1.2) + num(rock[3], 0), Dodge.circle(rock[1], rock[2], num(e.r, 36)))
                end
            end
        elseif type(e.b) == "table" and tonumber(e.b[4]) and tonumber(e.st) then
            -- Rotating beams around a point; st is in server time.
            handler = function()
                local delay = e.st - workspace:GetServerTimeNow()
                local start = os.clock() + delay
                local count = num(e.n, 2)
                local x, y = num(e.x, 0), num(e.y, 0)
                Dodge.add(delay - CONFIG.DODGE_LEAD, delay + num(e.d, 5), function(px, py, clock)
                    local ox, oy = x, y
                    if e.id then
                        local ex, ey = entityPosition(Entities.get(e.id))
                        ox, oy = ex or x, ey or y
                    end
                    oy = oy - num(e.rise, 0)
                    local base = num(e.a0, 0) + num(e.sp, 1.8) * math.max(0, clock - start)
                    local best = math.huge
                    for index = 0, count - 1 do
                        local angle = base + index * math.pi * 2 / count
                        best = math.min(best, Dodge.segment(ox, oy,
                            ox + math.cos(angle) * 1500, oy + math.sin(angle) * 1500,
                            num(e.w, 18) / 2)(px, py))
                    end
                    return best
                end, { step = 0.1 })
            end
        end
    end
    if Dodge.isIgnored(e.k) then handler = nil end
    Dodge.logKind(e, handler ~= nil)
    Dodge.kind = type(e.k) == "string" and e.k or tostring(e.shape or e.t)
    if handler then handler(e) end
end

pcall(function()
    table.insert(UI.connections, Net.event("Combat").OnClientEvent:Connect(function(events)
        local zone = getZone()
        if type(events) ~= "table" or (zone ~= Raid.ZONE and zone ~= Raid2.ZONE) then return end
        for _, e in ipairs(events) do
            if type(e) == "table" then
                local ok, problem = pcall(Dodge.onEvent, e)
                if not ok and not Dodge.known["error " .. tostring(e.t)] then
                    Dodge.known["error " .. tostring(e.t)] = true
                    warn("[PE DODGE] " .. tostring(e.t) .. "/" .. tostring(e.k) .. ": " .. tostring(problem))
                end
            end
        end
    end))
end)

pcall(function()
    table.insert(UI.connections, Net.event("BossBomb").OnClientEvent:Connect(function(data)
        if type(data) ~= "table" or not tonumber(data.x) or not tonumber(data.y) then return end
        if Dodge.isIgnored("bomb") then return end
        Dodge.kind = "bomb"
        Dodge.addHit(num(data.d, 1.5), Dodge.circle(data.x, data.y, num(data.r, 150)))
    end))
end)

-- Planner --------------------------------------------------------

function Dodge.prune()
    local now = os.clock()
    for index = #Dodge.hazards, 1, -1 do
        if now >= Dodge.hazards[index].to then table.remove(Dodge.hazards, index) end
    end
end

function Dodge.speed()
    local derived = Store.data and Store.data.derived
    return math.clamp(derived and tonumber(derived.move) or 66, 30, 132)
end

-- How far we can walk in each direction before a wall.
function Dodge.freeDistances(px, py, reach)
    local cache = Dodge.freeCache
    if cache.x and math.abs(cache.x - px) < 4 and math.abs(cache.y - py) < 4
        and cache.zone == getZone() then
        return cache.list
    end
    local list = {}
    local collision
    pcall(function() collision = require(Client:WaitForChild("World", 1)).col end)
    for index, direction in ipairs(Dodge.directions) do
        local free = reach
        if collision then
            pcall(function()
                for distance = 15, reach, 15 do
                    local x, y = px + direction[1] * distance, py + direction[2] * distance
                    local rx, ry = collision:resolve(x, y, 5)
                    if math.abs(rx - x) + math.abs(ry - y) > 1 then
                        free = distance - 15
                        break
                    end
                end
            end)
        end
        list[index] = free
    end
    Dodge.freeCache = { x = px, y = py, zone = getZone(), list = list }
    return list
end

-- Danger points (hazard, seconds from now) that could matter for us.
function Dodge.samples(px, py, speed)
    local now, list = os.clock(), {}
    for _, hazard in ipairs(Dodge.hazards) do
        local from, to = math.max(0, hazard.from - now), hazard.to - now
        if from <= CONFIG.DODGE_HORIZON then
            to = math.min(to, CONFIG.DODGE_HORIZON)
            local t = from
            while true do
                local ok, distance = pcall(hazard.distance, px, py, now + t)
                if ok and distance - hazard.margin < speed * t + 50 then
                    table.insert(list, { hazard = hazard, t = t, clock = now + t })
                end
                if t >= to then break end
                t = math.min(to, t + hazard.step)
            end
        end
    end
    table.sort(list, function(a, b) return a.t < b.t end)
    for index = #list, 161, -1 do list[index] = nil end
    return list
end

-- How far a point is outside the part of the room we want to fight in.
function Dodge.outside(x, y, center)
    if not center then return 0 end
    return math.max(0, math.sqrt((x - center.x)^2 + (y - center.y)^2) - CONFIG.ARENA_RADIUS)
end

-- Tells in the console why we are far from the middle of the room.
function Dodge.logFar(reason, px, py, center)
    local now = os.clock()
    local outside = Dodge.outside(px, py, center)
    if outside < 40 or now - (Dodge.farAt or 0) < 3 then return end
    Dodge.farAt = now
    local kinds = {}
    for _, hazard in ipairs(Dodge.hazards) do kinds[hazard.kind] = (kinds[hazard.kind] or 0) + 1 end
    local names = {}
    for kind, count in pairs(kinds) do table.insert(names, kind .. " x" .. count) end
    print(string.format("[PE FAR] %s, %.0f from the middle, attacks: %s", reason,
        outside + CONFIG.ARENA_RADIUS, #names > 0 and table.concat(names, ", ") or "none"))
end

-- Dashes ---------------------------------------------------------
-- Space (the game's dodge) follows the walk keys. The dash skill of the class
-- (E, the Ranger's roll) goes to a point we pass along; by hand that is the mouse.
-- While a dash runs the game does not walk, so it replaces walking.

function Dodge.log(text)
    Dodge.lines = Dodge.lines or {}
    if #Dodge.lines >= 300 then table.remove(Dodge.lines, 1) end
    table.insert(Dodge.lines, string.format("[%.2f] %s", os.clock(), text))
    print("[PE DASH] " .. text)
    local lines = table.concat(Dodge.lines, "\n")
    task.spawn(function() pcall(writefile, "raid_dash_log.txt", lines) end)
end

-- The dash skill of our class: { slot, mana, distance, time }, or nil.
function Dodge.findSkill()
    local modules = Dodge.modules
    if not modules then
        local config = ReplicatedStorage.Shared.Config
        modules = {
            input = require(Client:FindFirstChild("Input")),
            ui = require(Client:FindFirstChild("UI")),
            skills = require(config.Skills),
            classes = require(config.Classes),
            units = require(ReplicatedStorage.Shared.Units),
        }
        pcall(function() modules.avatar = require(Client:FindFirstChild("Avatar")) end)
        Dodge.modules = modules
    end
    local class = modules.classes.list[Store.data.class or "Novice"]
    for _, slot in ipairs({ "E", "R", "Q" }) do
        local replaced = modules.avatar and modules.avatar.skillFor(slot)
        local id = replaced or class.skills[slot]
        local skill = id and modules.skills.list[id]
        if skill and skill.kind == "dash" then
            local found = { slot = slot, mana = num(skill.mana, 0), time = 0.15,
                distance = modules.units.s(skill.distance or 16) * num(Player:GetAttribute("DashMult"), 1) }
            if Dodge.skillId ~= id then
                Dodge.skillId = id
                Dodge.log(string.format("dash skill: %s on %s, distance %.0f, cooldown %s, mana %s",
                    tostring(id), slot, found.distance, tostring(skill.cd or skill.cooldown), tostring(skill.mana)))
            end
            return found
        end
    end
    return nil
end

-- The dashes we can use right now, the fastest first.
function Dodge.dashes()
    local now, list = os.clock(), {}
    if now < (Dodge.dashUntil or 0) then return list end
    local ok, problem = pcall(function()
        local skill = Dodge.findSkill()
        local ui = Dodge.modules.ui
        local vitals = Store.data.vitals
        if skill and now >= (Dodge.skillAt or 0) and ui.slotOpen(skill.slot) and ui.skillReady(skill.slot)
            and not (vitals and tonumber(vitals.mp) and vitals.mp < skill.mana) then
            table.insert(list, skill)
        end
    end)
    if not ok and not Dodge.skillProblem then
        Dodge.skillProblem = true
        Dodge.log("dash skill not usable: " .. tostring(problem))
    end
    if now >= (tonumber(Me.dodgeReady) or 0) then
        table.insert(list, { distance = 42, time = 0.18 })
    end
    return list
end

-- Starts a dash. The walk keys already point in this direction.
function Dodge.start(dash, px, py, direction)
    local now = os.clock()
    Dodge.dashUntil = now + dash.time + 0.03
    Dodge.used = (Dodge.used or "") .. (dash.slot or "Space") .. " "
    -- In its own thread: called directly, the game's function could take the
    -- raid loop down with it while the walk keys were still held.
    if dash.slot then
        Dodge.skillAt = now + 1 -- until the server has confirmed the cooldown
        task.spawn(function()
            pcall(Dodge.modules.input.useSkill, dash.slot,
                { px + direction[1] * 100, py + direction[2] * 100 }, true)
        end)
    else
        -- The game's dodge adds up the walk keys and the phone joystick. Keys pressed
        -- just now may not count yet; then it would roll the way we face, which is
        -- towards the boss. The joystick value counts at once and outweighs the keys.
        task.spawn(function()
            local stick = Me.touch
            Me.touch = Vector2.new(direction[1], direction[2]) * 100
            pcall(Me.dodge)
            Me.touch = stick
        end)
    end
    Dodge.dashFrom = { x = px, y = py, at = now }
    task.delay(dash.time + 0.05, function()
        local x, y = getPosition()
        if not x or not y then return end
        local center = Dodge.spin and Dodge.spin.center
        Dodge.log(string.format("%s: %.0f of %.0f the planned way%s", dash.slot or "Space",
            (x - px) * direction[1] + (y - py) * direction[2], dash.distance,
            center and string.format(", now %.0f from the scissors",
                math.sqrt((x - center.x)^2 + (y - center.y)^2)) or ""))
    end)
end

-- The server puts us back when it does not accept a movement.
pcall(function()
    table.insert(UI.connections, Net.event("ZoneChanged").OnClientEvent:Connect(function(data)
        local from = Dodge.dashFrom
        if type(data) == "table" and data.correct and tonumber(data.x) and tonumber(data.y)
            and from and os.clock() - from.at < 2 then
            Dodge.log(string.format("server put us back, %.0f from where the dash started",
                math.sqrt((data.x - from.x)^2 + (data.y - from.y)^2)))
        end
    end))
end)

-- 1 = straight away from the middle of the spin, -1 = straight into it.
function Dodge.outward(spin, px, py, direction)
    local dx, dy = px - spin.center.x, py - spin.center.y
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 1 then return 1 end
    return (dx * direction[1] + dy * direction[2]) / length
end

-- Returns the Scissor Spin we are inside of, or nil. Logs how long getting out took.
function Dodge.inSpin(px, py)
    local now = os.clock()
    for _, hazard in ipairs(Dodge.hazards) do
        if hazard.kind == "spin" then
            local depth = -hazard.distance(px, py, now)
            -- Until they hit we want the full distance. After that the last 10 are only
            -- reserve, not worth a dash.
            local reserve = now < hazard.from + CONFIG.DODGE_LEAD and 0 or 10
            if depth > reserve then
                if Dodge.spin ~= hazard then
                    Dodge.spin, Dodge.spinAt, Dodge.used = hazard, now, ""
                    Dodge.log(string.format("spin: %.0f to go, hits in %.2f s", depth,
                        hazard.from + CONFIG.DODGE_LEAD - now))
                end
                return hazard
            elseif Dodge.spin == hazard and Dodge.spinAt then
                Dodge.log(string.format("spin: out after %.2f s, used: %s", now - Dodge.spinAt,
                    Dodge.used ~= "" and Dodge.used or "walking only"))
                Dodge.spinAt = nil
            end
        end
    end
    return nil
end

-- Cost of walking `walk` seconds in a direction and then standing still.
-- dash: { distance, time } done before walking, or nil.
function Dodge.cost(samples, px, py, direction, walk, speed, free, dash, goal, hold, limit)
    local cost = walk * 2
    for _, sample in ipairs(samples) do
        local moved
        if dash then
            moved = dash.distance * math.min(sample.t / dash.time, 1)
                + speed * math.clamp(sample.t - dash.time, 0, walk)
        else
            moved = speed * math.min(sample.t, walk)
        end
        moved = math.min(moved, free)
        local clearance = sample.hazard.distance(
            px + direction[1] * moved, py + direction[2] * moved, sample.clock) - sample.hazard.margin
        if clearance < 0 then
            cost = cost + 400 + math.min(-clearance, 250) * 4
            if cost >= limit then return cost end
        elseif clearance < sample.hazard.soft then
            cost = cost + (sample.hazard.soft - clearance)
        end
    end
    local moved = math.min(speed * walk + (dash and dash.distance or 0), free)
    local gx = goal.x - px - direction[1] * moved
    local gy = goal.y - py - direction[2] * moved
    local distance = math.sqrt(gx * gx + gy * gy)
    -- goal.keep: do not end up closer to the boss than this.
    local off = math.max(0, distance - hold, (goal.keep or 0) - distance)
    -- Avoiding a hit (400+) always wins over staying in the middle.
    return cost + off * 0.5 + Dodge.outside(goal.x - gx, goal.y - gy, goal.center)
end

-- Moves for one tick while attacks are near.
-- Returns false when nothing threatens us, so normal movement can continue.
function Dodge.step(goal, hold)
    Dodge.prune()
    Dodge.active = false
    if #Dodge.hazards == 0 then return false end
    local px, py = getPosition()
    if not px or not py then return false end

    local speed = Dodge.speed()
    local samples = Dodge.samples(px, py, speed)
    if #samples == 0 then return false end
    goal = goal or { x = px, y = py }

    local free = Dodge.freeDistances(px, py, speed * 3 + 45)
    local best = Dodge.cost(samples, px, py, Dodge.directions[1], 0, speed, 0, nil, goal, hold, math.huge)
    local bestDirection = 0
    local lastCost = math.huge
    local spinning = Dodge.inSpin(px, py)
    for index, direction in ipairs(Dodge.directions) do
        -- The last direction is compared below with a small tolerance.
        local tolerance = index == Dodge.lastDirection and 6 or 0
        -- Never back into the spin; sideways is allowed, to get around a wall.
        local allowed = not spinning or Dodge.outward(spinning, px, py, direction) >= -0.2
        for _, walk in ipairs(allowed and Dodge.walkTimes or {}) do
            local cost = Dodge.cost(samples, px, py, direction, walk, speed, free[index],
                nil, goal, hold, best + tolerance)
            if index == Dodge.lastDirection then lastCost = math.min(lastCost, cost) end
            if cost < best then best, bestDirection = cost, index end
        end
    end
    -- Keep the last direction when it is about as good as another one (avoids
    -- jitter). Never when standing still is best, or we would run on forever.
    if bestDirection ~= 0 and lastCost < best + 6 then
        best, bestDirection = lastCost, Dodge.lastDirection
    end

    -- Walking is not enough: dash when the hit is close. The Scissor Spin leaves
    -- only half a second, so there we use every dash we have, one after another.
    -- Touching only its rim (inSpin is nil then) is not worth a dash: walking is enough.
    local dash
    if spinning or (best >= 400 and samples[1].t <= 0.6 and samples[1].hazard.kind ~= "spin") then
        local ready = Dodge.dashes()
        local plan = ready[1]
        if spinning and ready[2] then
            plan = { distance = ready[1].distance + ready[2].distance, time = ready[1].time + ready[2].time }
        end
        if plan then
            if spinning then best = math.huge end
            for index, direction in ipairs(Dodge.directions) do
                -- Out of the spin a dash only goes away from the boss.
                local allowed = not spinning
                    or (Dodge.outward(spinning, px, py, direction) >= 0.5 and free[index] >= 30)
                for _, walk in ipairs(allowed and Dodge.walkTimes or {}) do
                    local cost = Dodge.cost(samples, px, py, direction, walk, speed, free[index],
                        plan, goal, hold, best)
                    if cost < best then best, bestDirection, dash = cost, index, ready[1] end
                end
            end
            if dash and free[bestDirection] < 15 then dash = nil end -- a wall right there
        end
    end

    Dodge.active = true
    Dodge.reason = samples[1].hazard.kind
    Dodge.logFar("dodging", px, py, goal.center)
    Dodge.lastDirection = bestDirection
    if bestDirection == 0 then
        releaseKeys()
        return true
    end
    local direction = Dodge.directions[bestDirection]
    moveToward(direction[1] * 100, direction[2] * 100)
    if dash and spinning and Dodge.outward(spinning, px, py, direction) >= 0.9 then
        -- A dash is not tied to the eight walk directions: go straight out.
        local dx, dy = px - spinning.center.x, py - spinning.center.y
        local length = math.max(math.sqrt(dx * dx + dy * dy), 1)
        direction = { dx / length, dy / length }
    end
    if dash then Dodge.start(dash, px, py, direction) end
    return true
end

-- Backs away from a boss that came too close. Near the rim of the arena it
-- circles around the boss instead of being chased into a wall.
-- Returns false when we are far enough or there is nowhere better to go.
function Dodge.backOff(boss, range, center)
    local px, py = getPosition()
    if not boss.keep or not px or not py then
        Dodge.backing = false
        return false
    end
    local distance = distanceTo(boss)
    -- Start at `keep`, stop just short of the full range, so we do not jitter.
    if distance >= (Dodge.backing and range - 5 or boss.keep) then
        Dodge.backing = false
        return false
    end

    local free = Dodge.freeDistances(px, py, Dodge.speed() * 3 + 45)
    local best, bestDirection
    -- Already chased out of the room: going around the boss, back in, is fine too.
    local chased = Dodge.outside(px, py, center) > 40
    -- Only as far as needed: a longer step would make circling look better than
    -- walking straight back.
    local need = math.clamp(range - distance, 15, 40)
    for index, direction in ipairs(Dodge.directions) do
        local walk = math.min(free[index], need)
        if walk >= 15 then
            local x, y = px + direction[1] * walk, py + direction[2] * walk
            local after = math.sqrt((x - boss.x)^2 + (y - boss.y)^2)
            if after > distance + 2 or (chased and after >= 70) then
                local score = math.abs(range - after)
                    + 0.15 * math.sqrt((x - center.x)^2 + (y - center.y)^2)
                    + 3 * Dodge.outside(x, y, center)
                    - (index == Dodge.backDirection and 6 or 0)
                if not best or score < best then best, bestDirection = score, index end
            end
        end
    end
    Dodge.backing = bestDirection ~= nil
    Dodge.backDirection = bestDirection
    if not bestDirection then return false end
    Dodge.logFar("backing off", px, py, center)
    local direction = Dodge.directions[bestDirection]
    moveToward(direction[1] * 100, direction[2] * 100)
    return true
end

-- Replaces the target's info line while attacks are on the ground.
local function updateDodgePanel()
    Dodge.prune()
    if #Dodge.hazards > 0 then
        UI.targetInfo.Text = string.format("%s %d attack%s",
            running and Dodge.active and ("Dodging " .. tostring(Dodge.reason) .. ",") or "Nearby:",
            #Dodge.hazards, #Dodge.hazards == 1 and "" or "s")
        UI.targetInfo.TextColor3 = THEME.red
    end
end

--==============================================================--
-- EQUIPMENT AND RUNES FOUND
-- A window with what was picked up since Start, one list for each.
-- Equipment is sorted by Weapon Damage, which is also compared with the weapon
-- we wear at the same + level: a fresh drop is always +0.
-- Names, stats and tooltips come from the game's own ItemUtil and ItemText.
--==============================================================--

local Drops = {
    list = {},         -- { uid, item, order, ...results of evaluate() }
    order = 0,
    max = 50,
    upgrades = 0,
    signature = nil,
    checkedAt = 0,
    detail = nil,      -- the drop whose tooltip is open
    runes = {},        -- { name = "Rune_...", amount }, newest first
    runesChanged = false,
    runeDetail = nil,  -- the rune whose tooltip is open
    view = "gear",     -- which list the window shows: "gear" or "runes"
}

do
    local ItemUtil, ItemText, Items, Classes
    pcall(function() ItemUtil = require(ReplicatedStorage.Shared.ItemUtil) end)
    pcall(function() Items = require(ReplicatedStorage.Shared.Config.Items) end)
    pcall(function() Classes = require(ReplicatedStorage.Shared.Config.Classes) end)
    pcall(function() ItemText = require(Client:WaitForChild("UI", 5):WaitForChild("ItemText", 5)) end)

    -- Runs a game function in its own thread, so it cannot affect ours.
    -- Returns nil when it fails.
    local function ask(fn, ...)
        local args, result = table.pack(...), nil
        task.spawn(function()
            result = table.pack(pcall(fn, table.unpack(args, 1, args.n)))
        end)
        if result and result[1] then return result[2], result[3] end
        return nil
    end

    local function commas(number)
        local text = string.format("%.0f", number)
        local count
        repeat
            text, count = string.gsub(text, "^(-?%d+)(%d%d%d)", "%1,%2")
        until count == 0
        return text
    end

    local function weaponDamage(item)
        local stats = ask(ItemUtil.stats, item)
        return type(stats) == "table" and tonumber(stats.weaponDmg) or 0
    end

    -- What we wear in this item's slot (for rings: the weaker one).
    local function wornFor(item)
        local data = Store.data
        local worn, wornDamage
        for _, slot in ipairs(ask(ItemUtil.slotsFor, item) or {}) do
            local other = data.equip and data.equip[slot] and data.items[data.equip[slot]]
            if not other then return nil, 0 end
            local damage = weaponDamage(other)
            if not worn or damage < wornDamage then worn, wornDamage = other, damage end
        end
        return worn, wornDamage or 0
    end

    local function isWorn(uid)
        for _, wornUid in pairs(Store.data.equip or {}) do
            if wornUid == uid then return true end
        end
        return false
    end

    local function evaluate(drop)
        local data = Store.data
        local current = data.items and data.items[drop.uid]
        local item = current or drop.item
        drop.item = item
        drop.name = ask(ItemUtil.displayName, item, "en") or "Unknown item"
        drop.damage = weaponDamage(item)
        drop.note, drop.percent, drop.sameLevel, drop.wornEnhance = nil, nil, nil, nil
        drop.upgrade = false

        if not current then
            drop.note = "Not in bag"
            return
        elseif isWorn(drop.uid) then
            drop.note = "Equipped"
            return
        elseif drop.damage <= 0 then
            return -- armor and the like: nothing to compare
        end

        local class = data.class or "Novice"
        local usable, reason = ask(ItemUtil.canEquip, item, class,
            Classes and ask(Classes.lineOf, class), tonumber(data.level) or 1)
        if not usable then
            if reason ~= "err_level" then
                drop.note = reason == "err_broken" and "Broken" or "Other class"
                return
            end
            drop.note = "Lv " .. tostring(ask(ItemUtil.reqLevel, item) or "?")
        end

        local worn, wornDamage = wornFor(item)
        if not worn or wornDamage <= 0 then
            drop.upgrade = true
            return
        end
        local copy = table.clone(item)
        copy.enh = math.max(tonumber(item.enh) or 0, tonumber(worn.enh) or 0)
        drop.wornEnhance = copy.enh
        drop.sameLevel = weaponDamage(copy)
        drop.percent = (drop.sameLevel / wornDamage - 1) * 100
        drop.upgrade = drop.percent >= 0.05
    end

    -- Window -----------------------------------------------------

    local panel = make("Frame", Gui, {
        AnchorPoint = Vector2.new(0, 0.5),
        Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT),
        BackgroundColor3 = THEME.window,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        Active = true,
        Visible = false,
    })
    round(panel, 12)
    make("UIStroke", panel, { Color = THEME.line, Thickness = 1 })
    local mainScale = Main:FindFirstChildOfClass("UIScale")
    local scale = mainScale and mainScale.Scale or 1
    make("UIScale", panel, { Scale = scale })

    local title = makeText(panel, "Equipment found", 14, 0, 170, HEADER_HEIGHT, 15, THEME.text, true)
    local back = makeButton(panel, "Back", WINDOW_WIDTH - 94, 7, 50, 26, THEME.card, THEME.text)
    local close = makeButton(panel, "X", WINDOW_WIDTH - 38, 7, 28, 26, THEME.card, THEME.muted)
    back.TextSize = 12
    back.Visible = false
    local detailLock = makeButton(panel, "Lock", WINDOW_WIDTH - 162, 7, 62, 26, THEME.card, THEME.text)
    detailLock.TextSize = 12
    detailLock.Visible = false

    local scroll = make("ScrollingFrame", panel, {
        Position = UDim2.fromOffset(10, HEADER_HEIGHT),
        Size = UDim2.fromOffset(WINDOW_WIDTH - 16, WINDOW_HEIGHT - HEADER_HEIGHT - 10),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = THEME.line,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
    })
    local layout = make("UIListLayout", scroll, {
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 6),
    })

    -- Beside the main window, on the side that has room.
    local function place()
        local camera = workspace.CurrentCamera
        local screen = camera and camera.ViewportSize.X or 0
        local position = Main.Position
        local left = position.X.Scale * screen + position.X.Offset
        local shift = (WINDOW_WIDTH + 8) * scale
        if left + 2 * shift > screen and left - shift >= 0 then shift = -shift end
        panel.Position = UDim2.new(position.X.Scale, position.X.Offset + shift,
            position.Y.Scale, position.Y.Offset)
    end

    local lockButtons = {} -- [button in the list] = its drop

    local function clearRows()
        table.clear(lockButtons)
        for _, child in ipairs(scroll:GetChildren()) do
            if child:IsA("GuiObject") then child:Destroy() end
        end
        scroll.CanvasPosition = Vector2.zero
    end

    local function addLine(order, text, color, size)
        return make("TextLabel", scroll, {
            BackgroundTransparency = 1,
            Size = UDim2.new(1, -8, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            Font = Enum.Font.GothamMedium,
            RichText = true,
            Text = text,
            TextColor3 = color,
            TextSize = size,
            TextWrapped = true,
            TextXAlignment = Enum.TextXAlignment.Left,
            LayoutOrder = order,
        })
    end

    local function percentText(percent)
        return string.format("%+.1f%%", percent)
    end

    -- Only for items lying in the bag, like the game's own Lock button.
    local function paintLock(button, drop)
        local item = Store.data.items and Store.data.items[drop.uid]
        button.Visible = item ~= nil and not isWorn(drop.uid)
        button.Text = drop.locking and "..." or (item and item.lock and "Locked" or "Lock")
        button.TextColor3 = item and item.lock and THEME.gold or THEME.text
    end

    -- The server's "lock" request is a toggle, so a second one is not sent
    -- before the first has shown up in the profile (or 3 seconds have passed).
    local function toggleLock(drop)
        local item = Store.data.items and Store.data.items[drop.uid]
        if not item or drop.locking or isWorn(drop.uid) then return end
        local before = item.lock and true or false
        drop.locking = true
        Drops.checkedAt = 0
        task.spawn(function()
            local ok, done, problem = pcall(Store.act, "lock", { uid = drop.uid })
            if ok and done then
                drop.lockHandled = true -- auto-lock leaves it alone from now on
                local deadline = os.clock() + 3
                while os.clock() < deadline do
                    local now = Store.data.items and Store.data.items[drop.uid]
                    if not now or (now.lock and true or false) ~= before then break end
                    task.wait(0.1)
                end
            else
                warn("[PE DROPS] lock failed: " .. tostring(ok and problem or done))
            end
            drop.locking = nil
            Drops.checkedAt = 0
        end)
    end

    -- Locks a strong weapon once. If you unlock it afterwards it stays unlocked.
    -- Only a refused request is repeated: an accepted one sent twice would unlock.
    local function autoLock(drop)
        local minimum = CONFIG.AUTO_LOCK_DAMAGE
        local item = Store.data.items and Store.data.items[drop.uid]
        if not minimum or not item or item.lock or drop.lockHandled or drop.locking
            or item.b.g ~= "weapon" or drop.damage < minimum or isWorn(drop.uid)
            or (drop.lockTries or 0) >= 3 or os.clock() < (drop.lockRetryAt or 0) then
            return
        end
        drop.lockTries = (drop.lockTries or 0) + 1
        drop.lockRetryAt = os.clock() + 3
        print(string.format("[PE LOCK] %s, %s Weapon Damage", drop.name, commas(drop.damage)))
        toggleLock(drop)
    end

    -- The game's tooltip: a list of { text, color, size }.
    local function addTooltip(lines)
        if type(lines) ~= "table" then
            addLine(2, "The game's tooltip could not be read.", THEME.muted, 12)
            return
        end
        for index, line in ipairs(lines) do
            -- Socket icons and custom rows have no text.
            if type(line) == "table" and type(line[1]) == "string" and line[1] ~= "" then
                addLine(index + 1, line[1], typeof(line[2]) == "Color3" and line[2] or THEME.text,
                    math.min(tonumber(line[3]) or 12, 15))
            end
        end
    end

    local function showDetail(drop)
        Drops.detail = drop
        back.Visible = true
        paintLock(detailLock, drop)
        title.Text = "Details"
        layout.Padding = UDim.new(0, 2)
        clearRows()

        if drop.percent then
            addLine(1, string.format("At +%d like yours: %s Weapon Damage (%s)",
                drop.wornEnhance, commas(drop.sameLevel), percentText(drop.percent)),
                drop.upgrade and THEME.green or THEME.red, 13)
        elseif drop.note then
            addLine(1, drop.note, THEME.gold, 13)
        end

        addTooltip(ItemText and ask(ItemText.item, drop.item, "en", {
            level = Store.data.level,
            equipped = (wornFor(drop.item)),
        }))
    end

    local function showList()
        Drops.view = "gear"
        Drops.detail, Drops.runeDetail = nil, nil
        back.Visible = false
        detailLock.Visible = false
        title.Text = "Equipment found"
        layout.Padding = UDim.new(0, 6)
        clearRows()
        if #Drops.list == 0 then
            addLine(1, "Nothing yet. Equipment picked up in the raid appears here.", THEME.muted, 12)
            return
        end
        for index, drop in ipairs(Drops.list) do
            local row = make("TextButton", scroll, {
                Size = UDim2.new(1, -8, 0, 46),
                BackgroundColor3 = THEME.card,
                BorderSizePixel = 0,
                Text = "",
                LayoutOrder = index,
            })
            round(row, 8)
            local rarity = Items and Items.RARITY[drop.item.r]
            makeText(row, drop.name, 10, 5, 190, 18, 13, rarity and rarity.color or THEME.text, true)
            if drop.damage > 0 then
                makeText(row, commas(drop.damage) .. " damage", 10, 23, 138, 18, 14, THEME.gold, true)
            else
                makeText(row, drop.item.b.g == "weapon" and "Damage unknown" or readable(drop.item.b.slot),
                    10, 24, 138, 16, 12, THEME.muted)
            end
            local verdict, color = drop.note or "", THEME.muted
            if drop.upgrade then
                verdict = (drop.percent and percentText(drop.percent) or "Upgrade")
                    .. (drop.note and (", " .. drop.note) or "")
                color = THEME.green
            elseif drop.percent then
                verdict, color = percentText(drop.percent), THEME.red
            end
            local label = makeText(row, verdict, 150, 24, 116, 16, 12, color, true)
            label.TextXAlignment = Enum.TextXAlignment.Right
            local lock = makeButton(row, "Lock", 206, 4, 60, 19, THEME.window, THEME.text)
            lock.TextSize = 11
            lockButtons[lock] = drop
            paintLock(lock, drop)
            lock.MouseButton1Click:Connect(function()
                toggleLock(drop)
                paintLock(lock, drop)
            end)
            row.MouseButton1Click:Connect(function() showDetail(drop) end)
        end
    end

    local function runeTooltip(name)
        return ItemText and ask(ItemText.stack, name, 1, "en")
    end

    local function showRune(rune)
        Drops.runeDetail = rune
        back.Visible = true
        title.Text = "Details"
        layout.Padding = UDim.new(0, 2)
        clearRows()
        addLine(1, string.format("%d found since Start", rune.amount), THEME.gold, 13)
        addTooltip(runeTooltip(rune.name))
    end

    local function showRunes()
        Drops.view = "runes"
        Drops.detail, Drops.runeDetail = nil, nil
        Drops.runesChanged = false
        back.Visible = false
        detailLock.Visible = false
        title.Text = "Runes found"
        layout.Padding = UDim.new(0, 6)
        clearRows()
        if #Drops.runes == 0 then
            addLine(1, "Nothing yet. Runes picked up in the raid appear here.", THEME.muted, 12)
            return
        end
        for index, rune in ipairs(Drops.runes) do
            local row = make("TextButton", scroll, {
                Size = UDim2.new(1, -8, 0, 46),
                BackgroundColor3 = THEME.card,
                BorderSizePixel = 0,
                Text = "",
                LayoutOrder = index,
            })
            round(row, 8)
            -- Tooltip lines: 1 = name, 2 = rarity, 3 = kind of rune.
            local lines = runeTooltip(rune.name)
            local name = type(lines) == "table" and lines[1] or {}
            local kind = type(lines) == "table" and (lines[3] or lines[2]) or {}
            makeText(row, type(name[1]) == "string" and name[1] or readable(rune.name), 10, 5, 200, 18, 13,
                typeof(name[2]) == "Color3" and name[2] or THEME.text, true)
            makeText(row, type(kind[1]) == "string" and kind[1] or "", 10, 24, 200, 16, 12, THEME.muted)
            local amount = makeText(row, "x" .. rune.amount, 212, 14, 54, 18, 14, THEME.gold, true)
            amount.TextXAlignment = Enum.TextXAlignment.Right
            row.MouseButton1Click:Connect(function() showRune(rune) end)
        end
    end

    -- Data -------------------------------------------------------

    function Drops.addRune(name, amount)
        local rune
        for index, known in ipairs(Drops.runes) do
            if known.name == name then
                rune = table.remove(Drops.runes, index)
                break
            end
        end
        rune = rune or { name = name, amount = 0 }
        rune.amount = rune.amount + amount
        table.insert(Drops.runes, 1, rune)
        Drops.runesChanged = true
    end

    -- A game tooltip as plain lines of text.
    local function plainLines(lines)
        local list = {}
        for _, line in ipairs(type(lines) == "table" and lines or {}) do
            if type(line) == "table" and type(line[1]) == "string" and line[1] ~= "" then
                table.insert(list, (string.gsub(line[1], "<[^<>]->", "")))
            end
        end
        return list
    end

    -- Without the first line, which is the name.
    function Drops.itemLines(item)
        local lines = plainLines(ItemText and ask(ItemText.item, item, "en", { level = Store.data.level }))
        table.remove(lines, 1)
        return lines
    end

    function Drops.runeLines(name)
        return plainLines(runeTooltip(name))
    end

    function Drops.runeName(name)
        local lines = runeTooltip(name)
        local first = type(lines) == "table" and lines[1]
        return type(first) == "table" and type(first[1]) == "string" and first[1] or readable(name)
    end

    function Drops.clear()
        Drops.runes, Drops.runesChanged, Drops.runeDetail = {}, true, nil
        Drops.list, Drops.upgrades, Drops.signature = {}, 0, nil
        Drops.detail = nil
    end

    function Drops.add(uid, item)
        Drops.order = Drops.order + 1
        local drop = { uid = uid, item = item, order = Drops.order,
            name = "", damage = 0, upgrade = false }
        table.insert(Drops.list, drop)
        Drops.checkedAt = 0
        return drop
    end

    -- Re-checks every drop (we may have sold it or changed weapon) and redraws
    -- the list only when something is different.
    function Drops.refresh()
        local now = os.clock()
        if now - Drops.checkedAt < 2 or not ItemUtil then return end
        Drops.checkedAt = now

        local list = table.clone(Drops.list)
        local upgrades = 0
        for _, drop in ipairs(list) do
            evaluate(drop)
            autoLock(drop)
            if drop.upgrade then upgrades = upgrades + 1 end
        end
        -- Highest Weapon Damage first; armor and the like follow, newest first.
        table.sort(list, function(a, b)
            if a.damage ~= b.damage then return a.damage > b.damage end
            return a.order > b.order
        end)
        for index = #list, Drops.max + 1, -1 do list[index] = nil end

        Drops.list, Drops.upgrades = list, upgrades
        local parts = {}
        for _, drop in ipairs(list) do
            table.insert(parts, string.format("%s|%s|%s|%s|%s", tostring(drop.uid), drop.name,
                tostring(drop.damage), tostring(drop.note), drop.percent and percentText(drop.percent) or ""))
        end
        if Drops.detail then paintLock(detailLock, Drops.detail) end
        for button, drop in pairs(lockButtons) do paintLock(button, drop) end
        local signature = table.concat(parts, ";")
        if not panel.Visible then return end
        if Drops.view == "runes" then
            if Drops.runesChanged and not Drops.runeDetail then showRunes() end
        elseif signature ~= Drops.signature and not Drops.detail then
            Drops.signature = signature
            showList()
        end
    end

    local function setOpen(open, view)
        panel.Visible = open
        Drops.detail, Drops.runeDetail, Drops.signature = nil, nil, nil
        Drops.checkedAt = 0
        if open then
            place()
            if view == "runes" then showRunes() else showList() end
        end
    end

    -- Opens a list, switches to it, or closes it when it is already showing.
    UI.viewGear.MouseButton1Click:Connect(function()
        setOpen(not (panel.Visible and Drops.view == "gear"), "gear")
    end)
    UI.viewRunes.MouseButton1Click:Connect(function()
        setOpen(not (panel.Visible and Drops.view == "runes"), "runes")
    end)
    close.MouseButton1Click:Connect(function() setOpen(false) end)
    back.MouseButton1Click:Connect(function()
        if Drops.view == "runes" then showRunes() else showList() end
    end)
    detailLock.MouseButton1Click:Connect(function()
        if not Drops.detail then return end
        toggleLock(Drops.detail)
        paintLock(detailLock, Drops.detail)
    end)
    Main:GetPropertyChangedSignal("Position"):Connect(place)
    Body:GetPropertyChangedSignal("Visible"):Connect(function()
        if not Body.Visible then setOpen(false) end
    end)
end

--==============================================================--
-- STATISTICS
-- Read from the profile the game keeps in Store.data:
--   items = { [uid] = item }, mats = { [stack name] = amount }, slots = bag
--==============================================================--

local Stats = {
    raids = 0,
    gear = 0,
    runes = 0,
    startedAt = nil,
    elapsed = 0,
    knownItems = {},   -- every uid seen since Start, so nothing counts twice
    runeAmounts = {},
    raidZoneAt = -math.huge,
    checkedAt = 0,
}

do
    local ItemConfig, Monetization, ItemUtil
    pcall(function() ItemConfig = require(ReplicatedStorage.Shared.Config.Items) end)
    pcall(function() Monetization = require(ReplicatedStorage.Shared.Config.Monetization) end)
    pcall(function() ItemUtil = require(ReplicatedStorage.Shared.ItemUtil) end)

    -- Same calculation as bagFree() in the game's capsule panel.
    function Stats.bag()
        local data = Store.data
        local used = 0
        if type(data.slots) == "table" then
            for _, slot in ipairs(data.slots) do
                if slot then used = used + 1 end
            end
        else
            used = #(data.bag or {})
        end
        return used, ItemConfig.BAG_SIZE + Monetization.bagExtra(data)
    end

    -- Pets and capsules share the item list with equipment.
    function Stats.isGear(item)
        if type(item) ~= "table" or type(item.b) ~= "table" or item.b.g == "pet" then return false end
        return not (ItemUtil and ItemUtil.isCapsule(item))
    end
end

-- Compares the profile with what we knew. New things only count when `count`
-- is true; otherwise they just become known.
function Stats.compare(count)
    local data = Store.data
    if type(data) ~= "table" then return end
    if type(data.items) == "table" then
        for uid, item in pairs(data.items) do
            if not Stats.knownItems[uid] then
                Stats.knownItems[uid] = true
                if count and Stats.isGear(item) then
                    Stats.gear = Stats.gear + 1
                    Drops.add(uid, item)
                end
            end
        end
    end
    if type(data.mats) == "table" then
        local amounts = {}
        for name, amount in pairs(data.mats) do
            if type(amount) == "number" and string.sub(tostring(name), 1, 5) == "Rune_" then
                amounts[name] = amount
                local gained = amount - (Stats.runeAmounts[name] or 0)
                if count and gained > 0 then
                    Stats.runes = Stats.runes + gained
                    Drops.addRune(name, gained)
                end
            end
        end
        Stats.runeAmounts = amounts
    end
end

function Stats.start()
    Stats.raids, Stats.gear, Stats.runes = 0, 0, 0
    Stats.startedAt, Stats.elapsed = os.clock(), 0
    Stats.knownItems, Stats.runeAmounts = {}, {}
    Stats.raidZoneAt = -math.huge
    Drops.clear()
    pcall(Stats.compare, false)
end

function Stats.update()
    local now = os.clock()
    if now - Stats.checkedAt < 0.5 then return end
    Stats.checkedAt = now

    if running and Stats.startedAt then
        Stats.elapsed = now - Stats.startedAt
        local zone = getZone()
        if zone == Raid.ZONE or zone == Raid2.ZONE then Stats.raidZoneAt = now end
        -- Shopping or storage in Town must not count. The few extra seconds are
        -- for pickups the server confirms just after we left the raid.
        pcall(Stats.compare, now - Stats.raidZoneAt <= 3)
    end

    local ok, used, size = pcall(Stats.bag)
    if ok then
        UI.bag.Text = string.format("%d/%d", used, size)
        UI.bag.TextColor3 = used >= size and THEME.red or (size - used <= 5 and THEME.gold or THEME.text)
    end
    local seconds = math.floor(Stats.elapsed)
    UI.runtime.Text = string.format("%d:%02d:%02d", seconds // 3600, seconds // 60 % 60, seconds % 60)
    UI.raids.Text = tostring(Stats.raids)
    UI.gear.Text = Drops.upgrades > 0 and string.format("%d (%d up)", Stats.gear, Drops.upgrades)
        or tostring(Stats.gear)
    UI.gear.TextColor3 = Drops.upgrades > 0 and THEME.green or THEME.text
    UI.runes.Text = tostring(Stats.runes)
end

--==============================================================--
-- DISPLAY
--==============================================================--

local function updateDisplay()
    UI.light.BackgroundColor3 = running and THEME.green or THEME.muted
    UI.stage.Text = stage
    gate1Button.Visible = not running
    gate2Button.Visible = not running
    stopButton.Visible = running

    updateRaidStatus()
    updateBossPanel(selectedRoute)
    updateDodgePanel()
    Stats.update()
end

local function setStatus(message, color)
    UI.status.Text = message
    UI.status.TextColor3 = color or THEME.text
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

-- Sends key-up for every key, even those we believe are already up.
local function forceReleaseKeys()
    heldKeys = {}
    releaseKeys()
end

moveToward = function(dx, dy)
    local horizontal = math.abs(dx) > CONFIG.AXIS_DEADZONE
    local vertical = math.abs(dy) > CONFIG.AXIS_DEADZONE

    holdKey("A", horizontal and dx < 0)
    holdKey("D", horizontal and dx > 0)
    holdKey("W", vertical and dy < 0)
    holdKey("S", vertical and dy > 0)
end

-- Keeps the game's input equal to ours. A walk key or the phone joystick that the
-- game still counts as held sends us into a wall for good, because we believe it
-- is released and never release it again. Runs every tick of the raid loop.
Dodge.input = { wrong = 0, blocked = 0 }
pcall(function() Dodge.input.kit = require(Client:WaitForChild("UI", 5):WaitForChild("Kit", 5)) end)

-- One line with everything that can make us walk.
function Dodge.describe()
    local x, y = getPosition()
    local ours, real = "", ""
    for _, name in ipairs({ "W", "A", "S", "D" }) do
        if heldKeys[name] then ours = ours .. name end
        pcall(function() if UIS:IsKeyDown(keyCodes[name]) then real = real .. name end end)
    end
    local effects = {}
    pcall(function()
        for _, effect in ipairs(require(Client:WaitForChild("Status", 1)).mine()) do
            table.insert(effects, tostring(effect.key))
        end
    end)
    local stick = Me.touch
    local goal = Dodge.goal
    return string.format("at %.0f,%.0f | target %s | keys %s, game has %s | stick %.1f,%.1f%s | effects %s | %s",
        x or 0, y or 0,
        goal and string.format("%s at %.0f,%.0f", tostring(targetBossName), goal.x, goal.y) or "none",
        ours ~= "" and ours or "-", real ~= "" and real or "-",
        typeof(stick) == "Vector2" and stick.X or 0, typeof(stick) == "Vector2" and stick.Y or 0,
        Dodge.input.kit and Dodge.input.kit.stickTouch and " (finger on it)" or "",
        #effects > 0 and table.concat(effects, ",") or "none", tostring(UI.status.Text))
end

function Dodge.repair(reason)
    local now, input = os.clock(), Dodge.input
    if now - (input.repairAt or -10) < 2 then return end
    input.repairAt = now
    if now - (input.loggedAt or -10) >= 5 then
        input.loggedAt = now
        Dodge.log("WALK: " .. reason .. " | " .. Dodge.describe())
    end
    -- Press and release: a release alone may be dropped for a key already "up".
    for name, code in pairs(keyCodes) do
        local ok, down = pcall(function() return UIS:IsKeyDown(code) end)
        if ok and down then
            pcall(function()
                VIM:SendKeyEvent(true, code, false, game)
                VIM:SendKeyEvent(false, code, false, game)
            end)
        end
    end
    forceReleaseKeys()
    if not (input.kit and input.kit.stickTouch) then Me.touch = Vector2.zero end
    pcall(function() require(Client:WaitForChild("TapMove", 1)).stop() end)
end

function Dodge.guard()
    local now, input = os.clock(), Dodge.input
    local x, y = getPosition()
    if not x or not y then return end
    -- The real joystick never goes past 1; our dash uses 100 for an instant.
    if typeof(Me.touch) == "Vector2" and Me.touch.Magnitude > 1.5 then Me.touch = Vector2.zero end

    -- 1. The game's keys differ from ours for half a second.
    local different = {}
    for name, code in pairs(keyCodes) do
        local ok, down = pcall(function() return UIS:IsKeyDown(code) end)
        if ok and down ~= (heldKeys[name] == true) then
            table.insert(different, name .. (down and " stuck down" or " not pressed"))
        end
    end
    input.keysSince = #different > 0 and (input.keysSince or now) or nil
    if input.keysSince and now - input.keysSince >= 0.5 then
        input.keysSince = nil
        Dodge.repair("key " .. table.concat(different, ", "))
    end

    -- 2. Where we go is not where the keys point.
    local zone = getZone()
    local last = input.last
    if not last or last.zone ~= zone or now - last.at > 0.5 or now < (Dodge.dashUntil or 0) + 0.2
        or (input.kit and input.kit.stickTouch) then
        input.window, input.wrong, input.blocked = nil, 0, 0
    else
        local window = input.window or { x = last.x, y = last.y, at = last.at, ex = 0, ey = 0 }
        input.window = window
        local dx = (heldKeys.D and 1 or 0) - (heldKeys.A and 1 or 0)
        local dy = (heldKeys.S and 1 or 0) - (heldKeys.W and 1 or 0)
        local length = math.max(math.sqrt(dx * dx + dy * dy), 1)
        local step = Dodge.speed() * (now - last.at)
        window.ex, window.ey = window.ex + dx / length * step, window.ey + dy / length * step
        if now - window.at >= 0.6 then
            input.window = nil
            local mx, my = x - window.x, y - window.y
            local moved = math.sqrt(mx * mx + my * my)
            local wanted = math.sqrt(window.ex^2 + window.ey^2)
            local along = wanted > 0 and (mx * window.ex + my * window.ey) / wanted or 0
            local wrong = (wanted < 5 and moved > 20) or (wanted > 20 and along < -10)
            input.wrong = wrong and input.wrong + 1 or 0
            input.blocked = (wanted > 20 and moved < 4) and input.blocked + 1 or 0
            if input.wrong >= 2 then
                input.wrong = 0
                Dodge.repair(string.format("moved %.0f,%.0f but wanted %.0f,%.0f", mx, my, window.ex, window.ey))
            elseif input.blocked >= 4 then
                input.blocked = 0
                Dodge.repair("pushing against a wall")
            end
        end
    end
    input.last = { x = x, y = y, at = now, zone = zone }

    -- 3. Far from the middle of the floor 2 room, after the fight there has begun.
    if zone ~= Raid2.ZONE then
        input.arrived = false
    elseif math.sqrt((x - ROUTES[2].boss.x)^2 + (y - ROUTES[2].boss.y)^2) <= CONFIG.ARENA_RADIUS then
        input.arrived = true
    elseif input.arrived and Dodge.outside(x, y, ROUTES[2].boss) > 100
        and now - (input.farAt or -10) >= 5 then
        input.farAt = now
        Dodge.log("FAR: " .. Dodge.describe())
    end
end


--==============================================================--
-- LOOT COLLECTION
--==============================================================--

-- The game's own fight state: "done" once the floor's final boss is dead.
local function getFightState(floor)
    local value
    if floor == 1 then
        value = workspace:GetAttribute(Raid.ATTR_PHASE)
    else
        value = workspace:GetAttribute(Raid2.ATTR_FIGHT)
    end
    return type(value) == "string" and value or nil
end

-- bossResult (scanner based) is only used when the game state is unavailable.
local function isFightFinished(floor, bossResult)
    local state = getFightState(floor)
    if state then return state == "done" end
    return bossResult == false
end

local function beginLootCollection()
    if Loot.collecting then return end
    Loot.stop()
    Loot.collecting = true
    Loot.sweepIndex, Loot.sweepAt = 1, 0
    Loot.gainKey, Loot.gainAt = nil, os.clock()
    Dodge.clear() -- the fight is over: leftover attacks must not hold us back
    releaseKeys()
    stage = "Collecting loot"
    -- The floor 2 boss is dead: that is one full raid.
    if getZone() == Raid2.ZONE and not Loot.raidCounted then
        Loot.raidCounted = true
        Stats.raids = Stats.raids + 1
    end
end

-- True when neither a drop nor the owed count has changed for too long
-- (full bag, unticked rarity, drop out of reach).
local function isLootStalled()
    local now = os.clock()
    local key = Loot.cleared .. ":" .. Loot.owedNow
    if key ~= Loot.gainKey then
        Loot.gainKey, Loot.gainAt = key, now
    end
    return now - Loot.gainAt >= CONFIG.LOOT_GIVE_UP
end

-- Printed once per floor when the server owes loot that we cannot see.
local function dumpLoot(owed)
    if Loot.dumped then return end
    Loot.dumped = true
    print(string.format("[PE LOOT] server owed=%d, visible=%d, mine=%d, source=%s",
        owed, Loot.seen, Loot.mine, Loot.source))
    for id, entry in pairs(Loot.gameTable or Loot.mirror) do
        local d = type(entry) == "table" and entry.d
        if type(d) == "table" then
            print(string.format("[PE LOOT] id=%s kind=%s own=%s pm=%s toss=%s x=%s y=%s mine=%s",
                tostring(id), tostring(d.kind), tostring(d.own), tostring(d.pm),
                tostring(d.toss), tostring(d.x), tostring(d.y), tostring(entry.mine)))
        end
    end
end

-- The server does the pickup by proximity, so walking over the places where
-- bosses died can collect a drop even if the client never received it.
local function sweepForLoot(route, now)
    local spots = {}
    for _, spot in pairs(Loot.bossSpots) do table.insert(spots, spot) end
    table.sort(spots, function(a, b) return a.at > b.at end)
    table.insert(spots, { x = route.boss.x, y = route.boss.y })

    if Loot.sweepAt == 0 then Loot.sweepAt = now end
    local spot = spots[(Loot.sweepIndex - 1) % #spots + 1]
    local distance, dx, dy = distanceTo(spot)
    if distance <= CONFIG.LOOT_ARRIVAL or now - Loot.sweepAt > 8 then
        releaseKeys()
        Loot.sweepIndex = Loot.sweepIndex + 1
        Loot.sweepAt = now
    else
        moveToward(dx, dy)
    end
end

-- One tick of loot collection. Returns true only when the floor is verified clear.
local function stepLootCollection(route, floor)
    local now = os.clock()
    local px, py = getPosition()
    if not px or not py then
        releaseKeys()
        return false
    end

    local list = Loot.scan()
    local owed, owedKnown = Loot.owed(floor)
    Loot.owedNow = owed

    -- Stay on the current target until its ID is gone.
    local drop
    if Loot.targetId ~= nil then
        for _, candidate in ipairs(list) do
            if candidate.id == Loot.targetId then drop = candidate break end
        end
        if not drop then
            Loot.cleared = Loot.cleared + 1
            Loot.setTarget(nil)
            releaseKeys()
        end
    end
    if not drop then
        drop = Loot.pick(list, owed, px, py)
        if drop then Loot.setTarget(drop) end
    end

    if not drop then
        stage = "Collecting loot"
        if owed > 0 then
            Loot.quietSince = nil
            Loot.searchSince = Loot.searchSince or now
            setStatus(string.format("%d of your drops are not visible. Searching the room.", owed),
                THEME.gold)
            if now - Loot.searchSince >= CONFIG.LOOT_SEARCH_DELAY then
                dumpLoot(owed)
                sweepForLoot(route, now)
            else
                releaseKeys()
            end
            return false
        end

        releaseKeys()
        Loot.searchSince = nil
        Loot.quietSince = Loot.quietSince or now
        local settle = owedKnown and CONFIG.LOOT_SETTLE or CONFIG.LOOT_SETTLE_UNKNOWN
        local left = settle - (now - Loot.quietSince)
        if left <= 0 then return true end
        setStatus(string.format("No loot left. Checking again for %.0fs.", left), THEME.gold)
        return false
    end

    Loot.quietSince, Loot.searchSince = nil, nil
    Loot.targetX, Loot.targetY = drop.x, drop.y
    stage = "Collecting loot"
    local distance, dx, dy = distanceTo(drop)

    if distance <= CONFIG.LOOT_ARRIVAL then
        Loot.arrivedAt = Loot.arrivedAt or now
        local waited = now - Loot.arrivedAt
        if waited >= (drop.raidItem and CONFIG.LOOT_RETRY_AFTER or CONFIG.LOOT_RETRY_ORDINARY) then
            releaseKeys()
            Loot.attempts[drop.id] = (Loot.attempts[drop.id] or 0) + 1
            Loot.setTarget(nil)
            setStatus("Drop was not picked up. Is your bag full? Trying again later.", THEME.gold)
            return false
        end
        if waited >= CONFIG.LOOT_CREEP_AFTER and distance > 4 then
            moveToward(dx, dy)
            task.wait()
        end
        releaseKeys()
        setStatus(string.format("Waiting for drop %s to be picked up.", tostring(drop.id)),
            THEME.gold)
        return false
    end

    -- Walk to the drop; step sideways when something blocks the straight line.
    if not Loot.progressX
        or (px - Loot.progressX)^2 + (py - Loot.progressY)^2 >= CONFIG.STUCK_DISTANCE^2 then
        Loot.progressX, Loot.progressY, Loot.progressAt = px, py, now
    elseif now - Loot.progressAt >= CONFIG.LOOT_STUCK_TIME then
        Loot.sideSteps = Loot.sideSteps + 1
        Loot.sideUntil = now + math.min(1.6, 0.4 + 0.2 * Loot.sideSteps)
        Loot.progressX, Loot.progressAt = nil, now
        if Loot.sideSteps > 8 then
            releaseKeys()
            Loot.attempts[drop.id] = (Loot.attempts[drop.id] or 0) + 1
            Loot.setTarget(nil)
            setStatus("The way to this drop is blocked. Trying again later.", THEME.gold)
            return false
        end
    end
    if now < Loot.sideUntil then
        local side = Loot.sideSteps % 2 == 0 and 1 or -1
        moveToward(-dy * side, dx * side)
    else
        moveToward(dx, dy)
    end
    setStatus(string.format("Walking to a drop, %.0f away.", distance),
        THEME.text)
    return false
end

--==============================================================--
-- STOP
--==============================================================--

local function stopNavigation(message, completed)
    running = false
    Loot.stop()
    session = session + 1
    releaseKeys()
    if completed then
        stage = "Floor done"
        updateDisplay()
        setStatus(message or "Floor done.", THEME.green)
    else
        stage = "Idle"
        selectedRoute = nil
        updateDisplay()
        setStatus(message or "Stopped.", THEME.red)
    end
end

--==============================================================--
-- RAID ENTRY
--==============================================================--

-- The server only learns where we are while we move, and such a message can get
-- lost. It then believes we are still away from the gate and says "move closer",
-- however long we stand there. Stepping off the gate and back on sends it again.
local Gate = { stepUntil = 0 }

-- The middle of the gate from the game's own config, or the nearest free spot.
function Gate.spot(route)
    local known = route.gate
    local gate = (route == ROUTES[1] and Raid or Raid2).GATE
    local x, y = known.x, known.y
    if type(gate) == "table" and tonumber(gate.x) and tonumber(gate.y) then
        x, y = gate.x, gate.y
        pcall(function()
            local rx, ry = require(Client:WaitForChild("World", 1)).col:resolve(x, y, 5)
            if tonumber(rx) and tonumber(ry) then x, y = rx, ry end
        end)
        -- Pushed far away by a wall: the spot we know from before is better.
        if math.sqrt((x - gate.x)^2 + (y - gate.y)^2) > 15 then x, y = known.x, known.y end
    end
    return { x = x, y = y }
end

function Gate.isOpen(route)
    local attribute = (route == ROUTES[1] and Raid or Raid2).ATTR_UNTIL
    return type(attribute) == "string" and (getRemaining(attribute) or 0) > 0
end

local function tryEnter(route)
    if os.clock() - lastRequest < CONFIG.ENTER_RETRY then
        return
    end

    lastRequest = os.clock()
    local zone = getZone()

    local ok, accepted, reason = pcall(function()
        return Store.request(route.gate.action)
    end)

    if not ok then
        setStatus(
            "Could not enter: " .. tostring(accepted),
            THEME.red
        )
        return
    end

    -- The game asks by itself too when we walk up to the gate. When its request was
    -- first we are already inside, and ours is refused as "too far".
    local away = distanceTo(Gate.spot(route))
    if accepted or getZone() ~= zone or away > 100 then
        setStatus(
            "Entering the gate.",
            THEME.green
        )
    elseif Gate.isOpen(route) then
        Gate.stepUntil = os.clock() + CONFIG.GATE_STEP_OFF
        Dodge.log(string.format("gate: refused (%s), %.0f from the middle. Stepping off and back on.",
            tostring(reason or "no reason"), away))
        setStatus("The gate did not let us in (" .. tostring(reason or "no reason")
            .. "). Stepping back on it.", THEME.gold)
    else
        setStatus(
            "Gate is not open yet. Retrying (" .. tostring(reason or "waiting") .. ").",
            THEME.gold
        )
    end
end

--==============================================================--
-- NAVIGATION ENGINE
--==============================================================--

local function startRoute(startFloor)
    if running then stopNavigation("Restarting.") end

    local zone = getZone()
    local floor = startFloor or 1
    if floor == 1 and zone ~= "Town" and zone ~= ROUTES[1].boss.zone then
        setStatus("Go to Town or floor 1 first, then press Start.", THEME.red)
        return
    elseif floor == 2 and zone ~= ROUTES[2].gate.zone and zone ~= ROUTES[2].boss.zone then
        setStatus("Go to floor 1 or floor 2 first, then press this button.", THEME.red)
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
    finalBossSeen = false
    Loot.resetFloor()
    Dodge.clear()
    releaseKeys()
    Stats.start()

    local lastProgressTime = os.clock()
    local lastProgressPosition = nil
    local detour = { steps = 0, untilTime = 0, zone = nil, best = math.huge }
    local floor1Clear = false
    local floor2Clear = false

    -- One tick of the raid.
    local function step()
        updateDisplay()
        if Me.dead then
            releaseKeys()
            setStatus("You died. Waiting to respawn.")
            task.wait(0.5)
            return
        end
        Dodge.guard()

        local currentZone = getZone()

        -- Detect successful Gate 2 transition into Floor 2.
        if floor == 1 and currentZone == ROUTES[2].boss.zone then
            floor = 2
            bossEntityId, targetBossName = nil, nil
            bossSeen, bossMissingSince, bossDeathEvent = false, nil, false
            deadBossIds = {}
            bossTargetsSeen, noBossSince, bossCandidateCount = 0, nil, 0
            finalBossSeen = false
            Loot.resetFloor()
            Dodge.clear()
            lastProgressPosition = nil
            setStatus("Entered floor 2. Looking for the boss.", THEME.green)
        end

        local route = floor == 1 and ROUTES[1] or ROUTES[2]
        selectedRoute = route

        -- Returning to Town after Floor 2 means the full cycle is complete.
        if floor == 2 and currentZone == "Town" then
            releaseKeys()
            local cycleDone = floor2Clear
            floor = 1
            floor1Clear, floor2Clear = false, false
            bossEntityId, targetBossName = nil, nil
            bossSeen, bossMissingSince, bossDeathEvent = false, nil, false
            deadBossIds = {}
            bossTargetsSeen, noBossSince, bossCandidateCount = 0, nil, 0
            finalBossSeen = false
            Loot.resetFloor()
            Dodge.clear()
            lastRequest = 0
            lastProgressPosition = nil
            route = ROUTES[1]
            selectedRoute = route
            if cycleDone then
                setStatus("Raid complete. Starting the next one.", THEME.green)
            else
                setStatus("Left floor 2 before it was cleared. Going back in.", THEME.gold)
            end
            task.wait(1)
            return
        end

        -- Sent back to Town during floor 1 (death or room closed): start the floor fresh.
        if floor == 1 and currentZone == "Town"
            and (floor1Clear or Loot.collecting or bossTargetsSeen > 0) then
            releaseKeys()
            floor1Clear = false
            bossEntityId, targetBossName = nil, nil
            bossSeen, bossMissingSince, bossDeathEvent = false, nil, false
            deadBossIds = {}
            bossTargetsSeen, noBossSince, bossCandidateCount = 0, nil, 0
            finalBossSeen = false
            Loot.resetFloor()
            Dodge.clear()
            lastRequest = 0
            lastProgressPosition = nil
        end

        if Loot.collecting then
            local state = getFightState(floor)
            if currentZone ~= route.boss.zone or (state and state ~= "done") then
                Loot.stop()
                releaseKeys()
            else
                local finished = stepLootCollection(route, floor)
                if not finished and floor == 1 and isLootStalled() then
                    finished = true
                    Loot.gaveUp = true
                    print(string.format("[PE LOOT] gave up: server owed=%d, visible=%d, mine=%d. Going to gate 2.",
                        Loot.owedNow, Loot.seen, Loot.mine))
                end
                if finished then
                    Loot.stop()
                    releaseKeys()
                    lastProgressPosition = nil
                    if floor == 1 then
                        floor1Clear = true
                        detour.zone = nil -- new destination
                        setStatus(Loot.gaveUp and "Some loot could not be picked up. Going to gate 2."
                            or "All loot collected. Going to gate 2.", Loot.gaveUp and THEME.gold or THEME.green)
                    else
                        floor2Clear = true
                        stage = "Floor 2 complete"
                        setStatus("All loot collected.", THEME.green)
                    end
                end
                task.wait(CONFIG.MOVE_INTERVAL)
                return
            end
        end

        local target
        if floor == 1 then
            if currentZone == "Town" then
                target = ROUTES[1].gate
                stage = "Going to gate 1"
            elseif currentZone == ROUTES[1].boss.zone then
                if not floor1Clear then
                    local bossResult = updateBossPanel(ROUTES[1])
                    if isFightFinished(1, bossResult) then
                        beginLootCollection()
                        return
                    end
                end
                -- Looting happens once per floor: later drops are other players' junk.
                if floor1Clear then
                    route = ROUTES[2]
                    selectedRoute = route
                    target = route.gate
                    stage = "Going to gate 2"
                else
                    local liveBoss = findBossEntity(ROUTES[1])
                    local bx, by = entityPosition(liveBoss)
                    target = (bx and by) and {x = bx, y = by} or ROUTES[1].boss
                    stage = "Floor 1"
                end
            else
                releaseKeys()
                setStatus("Waiting for the zone to change.")
                task.wait(0.3)
                return
            end
        else
            if currentZone == ROUTES[2].gate.zone then
                target = ROUTES[2].gate
                stage = "Going to gate 2"
            elseif currentZone == ROUTES[2].boss.zone then
                local bossResult = updateBossPanel(ROUTES[2])
                if isFightFinished(2, bossResult) then
                    if floor2Clear then -- looted once, ignore later drops
                        releaseKeys()
                        stage = "Floor 2 complete"
                        setStatus("All loot collected. Waiting to return to Town.", THEME.green)
                        task.wait(0.3)
                    else
                        beginLootCollection()
                    end
                    return
                end
                local liveBoss = findBossEntity(ROUTES[2])
                local bx, by = entityPosition(liveBoss)
                target = (bx and by) and {x = bx, y = by} or ROUTES[2].boss
                stage = "Floor 2"
            elseif currentZone == "Town" then
                -- handled at top of loop
                task.wait(0.2)
                return
            else
                releaseKeys()
                setStatus("Waiting for the zone to change.")
                task.wait(0.3)
                return
            end
        end

        if not target then task.wait(0.1) return end
        local distance, dx, dy = distanceTo(target)
        if distance == math.huge then
            releaseKeys()
            task.wait(0.2)
            return
        end

        local atGate = (floor == 1 and currentZone == "Town") or
            (floor == 1 and floor1Clear and currentZone == ROUTES[2].gate.zone) or
            (floor == 2 and currentZone == ROUTES[2].gate.zone)
        local atBoss = (floor == 1 and not floor1Clear and currentZone == ROUTES[1].boss.zone) or
            (floor == 2 and currentZone == ROUTES[2].boss.zone)

        if atGate then
            if os.clock() < Gate.stepUntil then
                moveToward(0, 100) -- both gates are open ground on this side
                lastProgressPosition = nil
                task.wait(CONFIG.MOVE_INTERVAL)
                return
            end
            target = Gate.spot(currentZone == "Town" and ROUTES[1] or ROUTES[2])
            distance, dx, dy = distanceTo(target)
        end

        if atGate and distance <= CONFIG.GATE_DISTANCE then
            releaseKeys()
            stage = floor1Clear and "Waiting for gate 2" or (floor == 1 and "Waiting for gate 1" or "Waiting for gate 2")
            setStatus("At the gate. Asking to enter.", THEME.gold)
            tryEnter(floor1Clear and ROUTES[2] or route)
            task.wait(0.2)
            return
        end

        if atBoss then
            local bossResult = updateBossPanel(route)
            if isFightFinished(floor, bossResult) then
                beginLootCollection()
                return
            end
            local liveBoss = findBossEntity(route)
            local bx, by = entityPosition(liveBoss)
            if bx and by then
                target = {x = bx, y = by}
                distance, dx, dy = distanceTo(target)
            end
            local hold = CONFIG.BOSS_HOLD_DISTANCE
            if bx and by then
                hold = floor == 2 and CONFIG.BOSS_RANGE_FLOOR2 or CONFIG.BOSS_RANGE
                target.center = route.boss
                -- Without target.keep we hold our ground when the boss comes closer.
                if CONFIG.BACK_OFF and hold > 30 then target.keep = hold - CONFIG.BOSS_RANGE_SLACK end
            end
            Dodge.goal = target
            if Dodge.step(target, hold) then
                stage = "Boss fight"
                setStatus("Avoiding attacks.", THEME.gold)
                lastProgressPosition = nil
                task.wait(CONFIG.MOVE_INTERVAL)
                return
            end
            if Dodge.backOff(target, hold, route.boss) then
                stage = "Boss fight"
                setStatus(string.format("Boss came closer, %.0f away. Keeping distance.", distance), THEME.gold)
                lastProgressPosition = nil
                task.wait(CONFIG.MOVE_INTERVAL)
                return
            end
            if distance <= hold then
                releaseKeys()
                stage = "Boss fight"
                setStatus(string.format("Holding position, %.0f from the target.", distance), THEME.green)
                lastProgressPosition = nil
                task.wait(CONFIG.MOVE_INTERVAL)
                return
            end
        end

        -- Forget old detours in a new zone or once we are clearly getting closer.
        if detour.zone ~= currentZone or distance < detour.best - 20 then
            detour.zone, detour.best, detour.steps = currentZone, distance, 0
        end
        if os.clock() < detour.untilTime then
            local side = detour.steps % 2 == 0 and 1 or -1
            moveToward(-dy * side, dx * side)
            setStatus("Walking around an obstacle.", THEME.gold)
        else
            moveToward(dx, dy)
            setStatus(string.format("Moving, %.0f away.", distance), THEME.text)
        end

        local x, y = getPosition()
        if x and y then
            if not lastProgressPosition then
                lastProgressPosition = Vector2.new(x, y)
                lastProgressTime = os.clock()
            elseif (Vector2.new(x, y) - lastProgressPosition).Magnitude >= CONFIG.STUCK_DISTANCE then
                lastProgressPosition = Vector2.new(x, y)
                lastProgressTime = os.clock()
            elseif os.clock() - lastProgressTime >= CONFIG.STUCK_TIMEOUT then
                detour.steps = detour.steps + 1
                detour.untilTime = os.clock() + math.min(2.5, 0.4 + 0.2 * detour.steps)
                lastProgressPosition = nil
                lastProgressTime = os.clock()
            end
        end
        task.wait(CONFIG.MOVE_INTERVAL)
    end

    -- Runs the ticks and restarts them when they crash or hang. All progress
    -- lives outside step(), so a restart continues where it left off.
    task.spawn(function()
        while running and session == mySession do
            local beat, problem, ended = os.clock(), nil, false
            local worker = task.spawn(function()
                while running and session == mySession and not ended do
                    beat = os.clock()
                    local ok, message = pcall(step)
                    if not ok then
                        problem = tostring(message)
                        break
                    end
                end
                ended = true
            end)
            while not ended and running and session == mySession
                and os.clock() - beat < CONFIG.LOOP_TIMEOUT do
                task.wait(0.1)
            end
            if running and session == mySession then
                ended = true
                pcall(task.cancel, worker)
                forceReleaseKeys()
                warn("[PE ERROR] raid loop restarted: " .. (problem or "no response"))
                task.wait(0.2)
            end
        end
        if session == mySession or not running then forceReleaseKeys() end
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
    stopNavigation("Stopped.")
end)

--==============================================================--
-- REDUCE LAG
-- Off  : normal picture
-- Low  : other players, their pets, effects, drops and numbers are hidden
-- Black: nothing of the world is drawn
-- Nothing is deleted: the game keeps positions and health in the same objects,
-- and our script reads them. Everything comes back when it is switched off.
--==============================================================--

local Lag = {
    mode = 1,
    names = { "Off", "Low", "Black" },
    fps = 30,          -- limit in Black
    file = "pe_lag_" .. Player.UserId .. ".txt",
    hidden = {},       -- [object] = true, shown again when switched off
    was = {},          -- [game setting] = { value before us }
    frames = 0,
}
pcall(function() Lag.World = require(Client:WaitForChild("World", 5)) end)
pcall(function()
    if isfile(Lag.file) then Lag.mode = table.find(Lag.names, readfile(Lag.file)) or 1 end
end)

-- The game's own display settings, changed on this screen only.
Lag.settings = { othersFx = 2, othersPets = 2, othersLoot = 2, numsOthers = 2, bossOthers = 2,
    weather = 2, mineFx = 3, numsMine = 3 } -- [setting] = off from this mode on

function Lag.hide(object)
    if typeof(object) == "Instance" and object:IsA("GuiObject") and object.Visible then
        Lag.hidden[object] = true
        object.Visible = false
    end
end

-- Repeated twice a second: new players and maps arrive all the time.
function Lag.apply()
    local settings = Store.data and Store.data.settings
    if type(settings) == "table" then
        for key, from in pairs(Lag.settings) do
            if Lag.mode >= from and settings[key] ~= "off" then
                Lag.was[key] = { settings[key] }
                settings[key] = "off"
            end
        end
    end
    for object in pairs(Lag.hidden) do
        if not object.Parent then Lag.hidden[object] = nil end
    end
    for _, entity in pairs(Entities.views or {}) do
        if type(entity) == "table" and entity.kind == "player" and not entity.isLocal then
            Lag.hide(entity.box)
            Lag.hide(entity.shadow)
            for _, part in pairs(type(entity.aura) == "table" and entity.aura.parts or {}) do
                Lag.hide(part)
            end
        end
    end
    local World = Lag.World
    if Lag.mode < 3 or not World or not World.view then return end
    for _, layer in ipairs(World.view:GetChildren()) do Lag.hide(layer) end
    if not Lag.black then
        Lag.black = { color = World.view.BackgroundColor3, viewport = World.viewport }
        World.view.BackgroundColor3 = Color3.new(0, 0, 0)
        -- The game skips the animation of everything outside the picture. Positions
        -- and health are still updated.
        World.viewport = function() return Vector2.new(0, 0) end
        pcall(function()
            local ok, old = pcall(function() return getfpscap() end)
            Lag.oldFps = ok and tonumber(old) or 60
            setfpscap(Lag.fps)
        end)
        pcall(function() game:GetService("RunService"):Set3dRenderingEnabled(false) end)
    end
end

function Lag.restore()
    local World = Lag.World
    if Lag.black then
        World.view.BackgroundColor3 = Lag.black.color
        World.viewport = Lag.black.viewport
        Lag.black = nil
        pcall(function() setfpscap(Lag.oldFps) end)
        pcall(function() game:GetService("RunService"):Set3dRenderingEnabled(true) end)
    end
    for object in pairs(Lag.hidden) do
        if object.Parent then object.Visible = true end
    end
    Lag.hidden = {}
    local settings = Store.data and Store.data.settings
    if type(settings) == "table" then
        for key, old in pairs(Lag.was) do settings[key] = old[1] end
    end
    Lag.was = {}
end

function Lag.run(fn)
    local ok, problem = pcall(fn)
    if not ok and not Lag.warned then
        Lag.warned = true
        warn("[PE LAG] " .. tostring(problem))
    end
end

do
    local card = makeCard(Body, 10, 374, 280, 36)
    makeText(card, "Reduce lag", 12, 0, 90, 36, 12, THEME.text)
    local counter = makeText(card, "", 104, 0, 70, 36, 12, THEME.muted)
    local button = makeButton(card, "", 184, 5, 86, 26, THEME.line, THEME.text)
    local function show()
        button.Text = Lag.names[Lag.mode]
        button.BackgroundColor3 = Lag.mode > 1 and THEME.green or THEME.line
        button.TextColor3 = Lag.mode > 1 and THEME.goldText or THEME.text
    end
    show()
    button.MouseButton1Click:Connect(function()
        Lag.run(Lag.restore)
        Lag.mode = Lag.mode % #Lag.names + 1
        show()
        if Lag.mode > 1 then Lag.run(Lag.apply) end
        pcall(function() writefile(Lag.file, Lag.names[Lag.mode]) end)
    end)

    table.insert(UI.connections, game:GetService("RunService").Heartbeat:Connect(function()
        Lag.frames = Lag.frames + 1
    end))
    Gui.Destroying:Connect(function()
        Lag.closed = true
        Lag.run(Lag.restore)
    end)
    task.spawn(function()
        task.wait(0.5) -- an older copy of this script may still be cleaning up
        Lag.frames = 0
        local since = os.clock()
        while Gui.Parent and not Lag.closed do
            if Lag.mode > 1 then Lag.run(Lag.apply) end
            local now = os.clock()
            if now - since >= 1 then
                counter.Text = string.format("%.0f FPS", Lag.frames / (now - since))
                Lag.frames, since = 0, now
            end
            task.wait(0.5)
        end
    end)
end

--==============================================================--
-- DASH LOG WINDOW
-- The last dashes on screen, for phones where the log file is hard to reach.
--==============================================================--

do
    local panel = make("Frame", Body, {
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = THEME.window,
        BorderSizePixel = 0,
        Active = true, -- the buttons behind it cannot be pressed
        Visible = false,
        ZIndex = 50,
    })
    local text = makeText(panel, "", 12, 4, WINDOW_WIDTH - 24, 352, 11, THEME.text)
    text.TextWrapped = true
    text.TextYAlignment = Enum.TextYAlignment.Bottom
    text.ZIndex = 51
    local copy = makeButton(panel, "Copy all", 10, 366, 136, 44, THEME.gold, THEME.goldText)
    local back = makeButton(panel, "Back", 154, 366, 136, 44, THEME.card, THEME.text)
    copy.ZIndex, back.ZIndex = 51, 51

    local function refresh()
        local lines = Dodge.lines or {}
        text.Text = #lines > 0 and table.concat(lines, "\n", math.max(1, #lines - 17))
            or "No dash yet. Dashes against the spinning scissors on floor 2 appear here."
    end
    UI.log.MouseButton1Click:Connect(function()
        if UI.minimized then return end
        panel.Visible = not panel.Visible
        copy.Text = "Copy all"
        refresh()
    end)
    back.MouseButton1Click:Connect(function() panel.Visible = false end)
    copy.MouseButton1Click:Connect(function()
        local ok = pcall(function() setclipboard(table.concat(Dodge.lines or {}, "\n")) end)
        copy.Text = ok and "Copied" or "Not supported"
    end)
    task.spawn(function()
        while Gui.Parent do
            if panel.Visible then refresh() end
            task.wait(0.5)
        end
    end)
end

--==============================================================--
-- LIVE MONITOR LOOP
--==============================================================--

task.spawn(function()
    while Gui.Parent do
        updateDisplay()
        local ok, problem = pcall(Drops.refresh)
        if not ok and not Drops.warned then
            Drops.warned = true
            warn("[PE DROPS] " .. tostring(problem))
        end
        task.wait(0.2)
    end
end)

--==============================================================--
-- CLEANUP
--==============================================================--

Gui.Destroying:Connect(function()
    running = false
    for _, connection in ipairs(Loot.connections) do connection:Disconnect() end
    for _, connection in ipairs(UI.connections) do connection:Disconnect() end
    session = session + 1
    releaseKeys()
end)

--==============================================================--
-- START
--==============================================================--

updateDisplay()

-- Prints the numbers of our auto-attack, to help choose the boss distance.
pcall(function()
    local Config = ReplicatedStorage.Shared.Config
    local class = require(Config.Classes).list[Store.data.class or "Novice"]
    local skill = require(Config.Skills).list[class.skills.auto]
    local fields = {}
    for key, value in pairs(skill) do
        if type(value) == "number" then
            table.insert(fields, tostring(key) .. "=" .. tostring(value))
        end
    end
    table.sort(fields)
    print(string.format("[PE RANGE] %s %s: %s", tostring(Store.data.class),
        tostring(class.skills.auto), table.concat(fields, " ")))
end)

print("[Pixel Empire] Auto Raid V14.6 black screen test 8 loaded")
