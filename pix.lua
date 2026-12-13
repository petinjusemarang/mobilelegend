--==============================================================--
-- PIXEL EMPIRE | ALL IN ONE V1.1
-- Every script in one window, one tab each:
--   Home    : the main buttons (start raid / tower / both / AFK, party settings, fill tree)
--   Auto    : the Director (raid + Tower, solo or party, Auto Tower ON/OFF)
--   Raid    : Auto Raid V14.8        Tower   : Auto Tower V1.2
--   AFK     : AFK Farm V1.7          Forge   : Auto Reforge V1.0
--   Passive : Auto Passive V1.1
-- Only one script walks at a time: starting Raid, Tower or AFK stops the others.
-- After a reload or reconnect it resumes what was running (Home > Resume).
-- Bag 90% full or more: a reminder goes to the BAG Discord channel.
-- SECRET: obfuscate this script before uploading it (Discord links inside).
--==============================================================--

local Hooks = { towerMode = nil, rejoinOnly = false, holdDoor = nil, acceptInvite = nil, placePanel = nil, claim = nil, userStop = nil, fromDirector = false, director = false }

local RaidMod = (function()
--==============================================================--
-- PIXEL EMPIRE | AUTO RAID V14.8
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
    -- SECRET: obfuscate this script before uploading it. Anyone who can read these
    -- links can post to the channels. Empty ("") = use the link saved on the device.
    WEBHOOK_NORMAL = "https://discord.com/api/webhooks/1581235540714586254/US_du_tgaF5_n1D3n0W4MTmmuncD4mywV7u0b9ag8X1abEijOjJCsKDqAPjsoxFd57PS",
    WEBHOOK_SPECIAL = "https://discord.com/api/webhooks/1581235659392426014/eCKhNP1QcOUmG8SYig4uBqjYAEWrZx95tMKCDHApzJpFopceHRuII_DZrIzeKuAauYza",
    WEBHOOK_BAG = "https://discord.com/api/webhooks/1581487791106424902/kmI3V06Q_EWuaN2RZ5IRar0MRVb3tedGh8Nq8vsbHFDJAvffuAtf8YqzMuAn7XMb_Mrm", -- bag reminder (All in One / Raid + Tower only)
    WEB_URL = "https://vezapix-production.up.railway.app",              -- Veza website, e.g. "https://name.vercel.app" (All in One / Raid + Tower only)
    WEB_KEY = "PZWTm13ZR4x_LpEBfkwqJco46HR7KrnIOlHo8jpiJZo", -- same value as AGENT_KEY on Vercel
    DISCORD_USER_ID = "",      -- your Discord user ID: mentions you for god tier loot
    -- Special equipment: weapons from SPECIAL_DAMAGE up and these item rarities.
    SPECIAL_RARITY = { GOD = true },
    -- Every rune goes to the special channel; these kinds at once, with a mention.
    GOD_RUNES = { "Shadow God", "Lumen God", "Elite God" },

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
    SPECIAL_DAMAGE = 360000,   -- weapons with at least this Weapon Damage count as special loot
    AUTO_LOCK_DAMAGE = nil,    -- lock found weapons with at least this Weapon Damage; nil = off (you sort them)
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

makeText(Header, "Auto Raid", 30, 0, 180, HEADER_HEIGHT, 15, THEME.text, true)

UI.minimize = makeButton(Header, "-", WINDOW_WIDTH - 72, 7, 28, 26, THEME.card, THEME.muted)
UI.discord = makeButton(Header, "Discord", WINDOW_WIDTH - 142, 7, 64, 26, THEME.card, THEME.muted)
UI.discord.TextSize = 12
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
    Body.Visible = not UI.minimized and not UI.linkPanel.Visible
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
        if Hooks.placePanel then Hooks.placePanel(panel) return end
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
-- DISCORD LOG
-- Normal channel : one message per raid with all equipment
-- Special channel: god tier loot seconds after the pickup, and one message per
--                  raid with the other runes
--==============================================================--

local Stats -- filled in below

local Discord = {
    Http = game:GetService("HttpService"),
    fresh = {},        -- loot not yet judged as normal or special
    gear = {},         -- judged drops for the report of this raid
    runes = {},        -- { rune, amount } for the report of this raid
    changedAt = 0,     -- last time something was added
    queue = {},        -- messages waiting to be sent
    sending = false,
    reported = 0,      -- number of the last finished raid that was reported
    greeted = false,
}

-- The links: from CONFIG, else pe_webhook.json = { "NORMAL": "https://...", "SPECIAL": "https://..." }
Discord.links = {}
do
    local ok, saved = pcall(function()
        return Discord.Http:JSONDecode(readfile("pe_webhook.json"))
    end)
    if ok and type(saved) == "table" then
        Discord.links = saved
    else
        Discord.firstTime = true -- the window asks for the links
    end
    -- Links written in CONFIG win over the saved ones.
    for channel, link in pairs({ NORMAL = CONFIG.WEBHOOK_NORMAL, SPECIAL = CONFIG.WEBHOOK_SPECIAL,
        BAG = CONFIG.WEBHOOK_BAG or "" }) do
        if link ~= "" then
            Discord.links[channel] = link
            Discord.firstTime = nil
        end
    end
end

-- Returns true when the links can be read back from this device.
function Discord.saveLinks()
    local ok, same = pcall(function()
        local text = Discord.Http:JSONEncode({
            NORMAL = Discord.links.NORMAL or "", SPECIAL = Discord.links.SPECIAL or "" })
        writefile("pe_webhook.json", text)
        return readfile("pe_webhook.json") == text
    end)
    return ok and same
end

function Discord.url(channel)
    local url = Discord.links[channel]
    return type(url) == "string" and url ~= "" and url or nil
end

function Discord.logsLoot()
    return Discord.url("NORMAL") ~= nil or Discord.url("SPECIAL") ~= nil
end

function Discord.addGear(drop)
    if not Discord.logsLoot() and not Hooks.loot then return end
    table.insert(Discord.fresh, { drop = drop, at = os.clock() })
    Discord.changedAt = os.clock()
end

function Discord.addRune(name, amount)
    if not Discord.logsLoot() and not Hooks.loot then return end
    table.insert(Discord.fresh, { rune = name, amount = amount, at = os.clock() })
    Discord.changedAt = os.clock()
end

-- Sending --------------------------------------------------------

-- Returns true when Discord accepted the message. Never prints the link.
function Discord.send(message)
    local Http = Discord.Http
    local send = request or http_request or (type(http) == "table" and http.request)
    if type(send) ~= "function" then
        warn("[PE DISCORD] this executor has no request function")
        return false
    end
    for attempt = 1, 4 do
        local ok, answer = pcall(send, {
            Url = message.url,
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = message.body,
        })
        local code = ok and type(answer) == "table" and tonumber(answer.StatusCode) or 0
        if code >= 200 and code < 300 then return true end
        if code == 400 or code == 401 or code == 403 or code == 404 then
            warn(string.format("[PE DISCORD] %s channel refused with code %d. Check its webhook link.",
                message.channel, code))
            return false
        end
        local delay = attempt * 3
        if code == 429 then -- too many messages: Discord says how long to wait
            pcall(function()
                delay = math.clamp(tonumber(Http:JSONDecode(answer.Body).retry_after) or delay, 1, 60)
            end)
        end
        if attempt < 4 then task.wait(delay) end
    end
    warn("[PE DISCORD] message could not be sent to the " .. message.channel .. " channel")
    return false
end

-- Sends in its own thread, one message at a time, so the raid never waits.
function Discord.post(channel, embeds, ping)
    local url = Discord.url(channel)
    if not url then return end
    local payload = {
        username = "Pixel Empire Raid",
        embeds = embeds,
        allowed_mentions = { parse = Discord.Http:JSONDecode("[]") },
    }
    local id = tostring(CONFIG.DISCORD_USER_ID or "")
    if ping and string.match(id, "^%d+$") then
        payload.content = "<@" .. id .. ">"
        payload.allowed_mentions = { users = { id } }
    end
    table.insert(Discord.queue, { url = url, channel = channel,
        body = Discord.Http:JSONEncode(payload) })
    if Discord.sending then return end
    Discord.sending = true
    task.spawn(function()
        while #Discord.queue > 0 do
            local message = table.remove(Discord.queue, 1)
            local ok, problem = pcall(Discord.send, message)
            if not ok then warn("[PE DISCORD] " .. tostring(problem)) end
            task.wait(1)
        end
        Discord.sending = false
    end)
end

-- Text -----------------------------------------------------------

function Discord.thousands(number)
    local text = string.format("%.0f", number):reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (text:gsub("^,", ""))
end

-- Joins lines up to a size limit.
function Discord.join(lines, limit)
    local text = ""
    for index, line in ipairs(lines) do
        if #text + #line > limit then
            return text .. string.format("...and %d more lines", #lines - index + 1)
        end
        text = text .. line .. "\n"
    end
    return text
end

-- Who found it: "Name (@username), Ranger Lv 3000"; the username only when it differs.
function Discord.who()
    local data = type(Store.data) == "table" and Store.data or {}
    local name = Player.DisplayName
    if name ~= Player.Name then name = string.format("%s (@%s)", name, Player.Name) end
    return string.format("%s, %s Lv %s", name, tostring(data.class or "?"), tostring(data.level or "?"))
end

function Discord.footer()
    local text = "Running for " .. UI.runtime.Text
    pcall(function()
        local used, size = Stats.bag()
        text = text .. string.format(", bag %d/%d", used, size)
    end)
    return { text = text }
end

function Discord.isLocked(drop)
    local item = Store.data.items and Store.data.items[drop.uid]
    return item ~= nil and item.lock and true or false
end

-- Only the stats of a tooltip ("+29% Damage"), on one line. Set bonuses, sockets
-- and the price do not start with a signed number, so they are left out.
function Discord.stats(lines)
    local list = {}
    for _, line in ipairs(lines) do
        -- Weapon Damage is shown separately.
        if string.match(line, "^%s*[%+%-]%d") and not string.find(line, "Weapon Damage", 1, true) then
            table.insert(list, (string.match(line, "^%s*(.-)%s*$")))
        end
    end
    return table.concat(list, ", ")
end

-- One item: its name and damage, then (unless short) its kind and stats.
function Discord.gearText(drop, short)
    local text = "**" .. (drop.name ~= "" and drop.name or "Unknown item") .. "**"
    if drop.damage > 0 then text = text .. " | **" .. Discord.thousands(drop.damage) .. " damage**" end
    if Discord.isLocked(drop) then text = text .. " | Locked" end
    if short then return text .. "\n" end
    local lines = Drops.itemLines(drop.item)
    if lines[1] then text = text .. "\n*" .. lines[1] .. "*" end
    local stats = Discord.stats(lines)
    if stats ~= "" then text = text .. "\n" .. stats end
    return text .. "\n"
end

-- Loot -----------------------------------------------------------

function Discord.isSpecialGear(drop)
    local minimum = CONFIG.SPECIAL_DAMAGE
    if minimum and drop.damage >= minimum then return true end
    return type(drop.item) == "table" and CONFIG.SPECIAL_RARITY[tostring(drop.item.r)] == true
end

-- The kind ("Shadow God rune") is in the first three tooltip lines. Later ones
-- may mention other kinds, so they are not searched.
function Discord.isGodRune(name)
    local lines = Drops.runeLines(name)
    local head = string.lower(table.concat(lines, "\n", 1, math.min(3, #lines)))
    for _, words in ipairs(CONFIG.GOD_RUNES) do
        if string.find(head, string.lower(words), 1, true) then return true end
    end
    return false
end

-- Moves new loot to the report of this raid; god tier loot is posted now.
-- A few seconds old, an item has its name, damage and auto-lock.
function Discord.judge(all)
    local now = os.clock()
    for index = #Discord.fresh, 1, -1 do
        local entry = Discord.fresh[index]
        local ready = now - entry.at >= 4 and (entry.rune or entry.drop.name ~= "")
        if all or ready or now - entry.at >= 15 then
            table.remove(Discord.fresh, index)
            local embed
            if entry.rune then
                if Discord.isGodRune(entry.rune) and (Discord.url("SPECIAL") or Hooks.loot) then
                    -- Kind, stats and effect; the lines after that are general rules.
                    local lines = Drops.runeLines(entry.rune)
                    embed = {
                        title = string.format("%s x%d", Drops.runeName(entry.rune), entry.amount),
                        description = table.concat(lines, "\n", math.min(3, #lines + 1), math.min(6, #lines)),
                        color = 0xFF93D2,
                    }
                else
                    table.insert(Discord.runes, entry)
                end
            else
                entry.drop.special = Discord.isSpecialGear(entry.drop)
                table.insert(Discord.gear, entry.drop)
                if entry.drop.special then
                    embed = { description = Discord.gearText(entry.drop), color = 0xE8B85C }
                end
            end
            if embed then
                if Hooks.loot then pcall(Hooks.loot, entry, embed) end
                embed.author = { name = Discord.who() }
                embed.footer = Discord.footer()
                Discord.post("SPECIAL", { embed }, true)
            end
        end
    end
end

-- The report of one raid: one message with the equipment, one with the runes.
function Discord.report()
    Discord.judge(true)
    local gear, runes = Discord.gear, Discord.runes
    if #gear == 0 and #runes == 0 then return end
    Discord.gear, Discord.runes = {}, {}
    local finished = Stats.raids > Discord.reported
    Discord.reported = Stats.raids
    local raid = finished and string.format("Raid #%d", Stats.raids) or "Raid not finished"

    local function post(channel, title, text, color)
        Discord.post(channel, { {
            author = { name = Discord.who() },
            title = raid .. ": " .. title,
            description = text,
            color = color,
            footer = Discord.footer(),
        } })
    end

    if #gear > 0 then
        table.sort(gear, function(a, b)
            if a.damage ~= b.damage then return a.damage > b.damage end
            return a.order < b.order
        end)
        -- Discord allows 4096 characters. When it gets full, the last items only
        -- get their name; special ones were posted in full already.
        local texts, size = {}, 0
        for _, drop in ipairs(gear) do
            local posted = drop.special and Discord.url("SPECIAL") ~= nil
            local text = Discord.gearText(drop, posted)
            if size + #text > 3000 then text = Discord.gearText(drop, true) end
            if drop.special then text = "[SPECIAL] " .. text end
            size = size + #text + 1
            table.insert(texts, text)
        end
        post("NORMAL", #gear .. " equipment", Discord.join(texts, 3900), 0x76CC98)
    end

    if #runes > 0 then
        local totals, names, count = {}, {}, 0
        for _, entry in ipairs(runes) do
            if not totals[entry.rune] then table.insert(names, entry.rune) end
            totals[entry.rune] = (totals[entry.rune] or 0) + entry.amount
            count = count + entry.amount
        end
        local lines = {}
        for _, name in ipairs(names) do
            local stats = Discord.stats(Drops.runeLines(name))
            table.insert(lines, string.format("**%s** x%d%s", Drops.runeName(name), totals[name],
                stats ~= "" and " | " .. stats or ""))
        end
        table.sort(lines)
        post(Discord.url("SPECIAL") and "SPECIAL" or "NORMAL", count .. (count == 1 and " rune" or " runes"),
            Discord.join(lines, 3900), 0xCDA0FF)
    end
end

-- Called a few times per second.
function Discord.update()
    Discord.judge(false)
    -- The raid report goes out once we are back in Town or stopped. The short
    -- wait lets the last pickups arrive.
    if os.clock() - Discord.changedAt >= 4
        and (not running or (getZone() == "Town" and os.clock() - Stats.raidZoneAt >= 4)) then
        Discord.report()
    end
end

function Discord.greet()
    if Discord.greeted or not Discord.logsLoot() then return end
    Discord.greeted = true
    for channel, text in pairs({
        NORMAL = "The equipment of every raid will be posted here.",
        SPECIAL = "God tier equipment and all runes will be posted here.",
    }) do
        Discord.post(channel, { { author = { name = Discord.who() }, title = "Auto Raid connected",
            description = text, color = 0x76CC98 } })
    end
end

function Discord.start()
    Discord.reported = 0
    Discord.greet()
end

--==============================================================--
-- STATISTICS
-- Read from the profile the game keeps in Store.data:
--   items = { [uid] = item }, mats = { [stack name] = amount }, slots = bag
--==============================================================--

Stats = {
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
                    Discord.addGear(Drops.add(uid, item))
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
                    Discord.addRune(name, gained)
                end
            end
        end
        Stats.runeAmounts = amounts
    end
end

function Stats.start()
    pcall(Discord.report) -- loot of a run that was stopped a moment ago
    Stats.raids, Stats.gear, Stats.runes = 0, 0, 0
    Stats.startedAt, Stats.elapsed = os.clock(), 0
    Stats.knownItems, Stats.runeAmounts = {}, {}
    Stats.raidZoneAt = -math.huge
    Discord.start()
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

    if Hooks.claim then Hooks.claim("raid") end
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
    if Hooks.userStop then Hooks.userStop("raid") end
    stopNavigation("Stopped.")
end)

--==============================================================--
-- DISCORD LINKS
-- Asked for once per device. Saved links are never shown again.
--==============================================================--

UI.linkPanel = make("Frame", Main, {
    Position = UDim2.fromOffset(0, HEADER_HEIGHT),
    Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT - HEADER_HEIGHT),
    BackgroundTransparency = 1,
    Visible = false,
})

do
    local panel = UI.linkPanel
    local boxes = {}
    makeText(panel, "Discord webhook links", 12, 4, 270, 20, 14, THEME.gold, true)
    local help = makeText(panel, "Paste your links and press Save. They stay on this device and are not in the script.",
        12, 26, 270, 34, 12, THEME.muted)
    help.TextWrapped = true

    local function addBox(channel, title, y)
        makeText(panel, title, 12, y, 270, 18, 12, THEME.text, true)
        local box = make("TextBox", panel, {
            Position = UDim2.fromOffset(10, y + 22),
            Size = UDim2.fromOffset(280, 36),
            BackgroundColor3 = THEME.card,
            BorderSizePixel = 0,
            ClearTextOnFocus = false,
            ClipsDescendants = true,
            Font = Enum.Font.Gotham,
            Text = "",
            TextSize = 12,
            TextColor3 = THEME.text,
            PlaceholderColor3 = THEME.muted,
            TextXAlignment = Enum.TextXAlignment.Left,
        })
        round(box, 8)
        make("UIPadding", box, { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) })
        boxes[channel] = box
    end
    addBox("NORMAL", "Normal loot", 72)
    addBox("SPECIAL", "Special loot", 142)
    local message = makeText(panel, "", 12, 210, 270, 34, 12, THEME.text)
    message.TextWrapped = true
    local save = makeButton(panel, "Save", 10, 252, 136, 46, THEME.gold, THEME.goldText)
    local back = makeButton(panel, "Back", 154, 252, 136, 46, THEME.card, THEME.text)

    local function say(text, color)
        message.Text, message.TextColor3 = text, color
    end
    local function show(open)
        for channel, box in pairs(boxes) do
            box.Text = ""
            box.PlaceholderText = Discord.url(channel) and "Saved. Paste a new link to replace it."
                or "Paste the link here"
        end
        panel.Visible = open
        Body.Visible = not open and not UI.minimized
    end

    save.MouseButton1Click:Connect(function()
        local new = {}
        for channel, box in pairs(boxes) do
            local link = string.gsub(box.Text, "%s+", "")
            if link ~= "" then
                if not string.match(link, "^https://[%w%.]*discord%.com/api/webhooks/%d+/[%w_%-]+$")
                    and not string.match(link, "^https://discordapp%.com/api/webhooks/%d+/[%w_%-]+$") then
                    say("The " .. string.lower(channel) .. " link is not a Discord webhook link.", THEME.red)
                    return
                end
                new[channel] = link
            end
        end
        if next(new) == nil then
            say("Paste at least one link first.", THEME.red)
            return
        end
        for channel, link in pairs(new) do Discord.links[channel] = link end
        local saved = Discord.saveLinks()
        show(true)
        if saved then
            say("Saved. A test message is on its way to Discord.", THEME.green)
        else
            say("This executor cannot save files. The links work until you close the game.", THEME.gold)
        end
        Discord.greeted = false
        Discord.greet()
    end)
    back.MouseButton1Click:Connect(function()
        if Discord.firstTime then -- do not ask again on this device
            Discord.firstTime = nil
            if not Discord.logsLoot() then Discord.saveLinks() end
        end
        show(false)
    end)
    UI.discord.MouseButton1Click:Connect(function()
        if UI.minimized then return end
        say("", THEME.text)
        show(not panel.Visible)
    end)
    if Discord.firstTime then show(true) end
end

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
        local sent, trouble = pcall(Discord.update)
        if not sent and not Discord.warned then
            Discord.warned = true
            warn("[PE DISCORD] " .. tostring(trouble))
        end
        task.wait(0.2)
    end
end)

--==============================================================--
-- CLEANUP
--==============================================================--

Gui.Destroying:Connect(function()
    running = false
    pcall(Discord.report)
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

print("[Pixel Empire] Auto Raid V14.8 module loaded")

return {
    start = startRoute,
    stop = function(text) if running then stopNavigation(text) end end,
    running = function() return running end,
    gateOpen = function() return Gate.isOpen(ROUTES[1]) end,
    gateLeft = function() return getRemaining(Raid.ATTR_UNTIL) end,
    raidZones = { [ROUTES[1].boss.zone] = true, [ROUTES[2].boss.zone] = true },
    floor2Zone = ROUTES[2].boss.zone,
    stats = function() return Stats.raids, Stats.gear, Stats.runes end,
    bag = function() return Stats.bag() end,
    who = function() return Discord.who() end,
    web = function() return CONFIG.WEB_URL or "", CONFIG.WEB_KEY or "" end,
    notify = function(channel, embed)
        if not Discord.url(channel) then return false end
        Discord.post(channel, { embed })
        return true
    end,
    gui = Gui,
    main = Main,
    hide = { UI.minimize, UI.close },
}
end)()

local TowerMod = (function()
--==============================================================--
-- PIXEL EMPIRE | AUTO TOWER V1.2
-- Climbs the Tower by itself:
--   Town: walks to the Tower keeper, starts a solo run from the highest floor
--         the game lets you skip to (or floor 1), pays with gold.
--   Tower: fights every wave from a distance, dodges the red warnings, the
--         lasers and the meteors, keeps off the pressure plates, then walks
--         through the door at the top when the floor is clear.
--   After a death or the end of a run it starts a new run (Repeat ON).
--
-- Floor and wave come from the game's own Tower text ("Floor 12/100",
-- "Wave 2/3"). Turn on Settings > "Tower: wait between waves" > Always skip.
-- Bring Phoenix Potions: a death ends the run.
--
-- What happened is saved in tower_log.txt (the executor's workspace folder).
-- Do not run it together with the raid or AFK script: all press the walk keys.
--==============================================================--

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local VIM = game:GetService("VirtualInputManager")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Player = Players.LocalPlayer
local Client = Player:WaitForChild("PlayerScripts"):WaitForChild("Client")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local Me = require(Client:WaitForChild("Me"))
local Store = require(Client:WaitForChild("Store"))
local World = require(Client:WaitForChild("World"))
local Entities = require(Client:WaitForChild("Entities"))
local Net = require(Shared.Net)

local TowerCfg = {}
pcall(function() TowerCfg = require(Shared.Config.Tower) end)
local TowerClient
pcall(function()
    local module = Client:FindFirstChild("Tower")
    if module then TowerClient = require(module) end
end)

--==============================================================--
-- CONFIG
--==============================================================--

local CONFIG = {
    NPC_X = 1001.5,            -- Tower keeper in Town
    NPC_Y = 1033.1,
    NPC_REACH = 40,
    DOOR_X = 322,              -- door to the next floor (top of the room)
    DOOR_Y = 111,
    CENTRE_X = 320,
    CENTRE_Y = 352,
    CHEST_X = 500,             -- chest after a boss floor
    CHEST_Y = 178,

    START_HIGHEST = true,      -- start value: skip to the highest floor allowed
    REPEAT = true,             -- start value: start a new run after it ends
    USE_GEMS = false,          -- pay the fee with diamonds when gold is short
    RANGE = 100,               -- distance kept from monsters (the game aims up to 185)
    RANGE_SLACK = 10,
    CLEAR_QUIET = 4,           -- no monster for this long (last wave): floor is clear
    WAIT_QUIET = 25,           -- no monster and no wave info for this long: try the door
    DOOR_RETRY = 6,            -- at the door this long without a new floor: step off, again
    ENTER_RETRY = 6,           -- seconds between start requests

    MOVE_INTERVAL = 0.05,
    LOOP_TIMEOUT = 10,
    AXIS_DEADZONE = 2.5,
    CELL = 16,
    BODY = 6,
    STUCK_TIME = 1.5,
    DODGE_MARGIN = 10,
    DODGE_LEAD = 0.25,
    DODGE_HORIZON = 3.2,
    ARENA_RADIUS = 230,
    PLATE_MARGIN = 6,          -- distance kept from a pressure plate
}

--==============================================================--
-- STATE AND LOG
--==============================================================--

local Settings = { file = "pe_autotower_" .. Player.UserId .. ".json" }

function Settings.load()
    pcall(function()
        if not isfile(Settings.file) then return end
        local saved = game:GetService("HttpService"):JSONDecode(readfile(Settings.file))
        if type(saved.highest) == "boolean" then CONFIG.START_HIGHEST = saved.highest end
        if type(saved.again) == "boolean" then CONFIG.REPEAT = saved.again end
        if tonumber(saved.range) then CONFIG.RANGE = math.clamp(tonumber(saved.range), 40, 180) end
    end)
end

function Settings.save()
    pcall(function()
        writefile(Settings.file, game:GetService("HttpService"):JSONEncode({
            highest = CONFIG.START_HIGHEST, again = CONFIG.REPEAT, range = CONFIG.RANGE }))
    end)
end

Settings.load()

local running = false
local session = 0
local stage, status = "Stopped", "Press Start. Stand anywhere; it walks to the Tower keeper."
local heldKeys = {}
local moveToward, releaseKeys
local keyCodes = {
    W = Enum.KeyCode.W,
    A = Enum.KeyCode.A,
    S = Enum.KeyCode.S,
    D = Enum.KeyCode.D,
}
local UI = { connections = {}, minimized = false }

local Log = { lines = {}, changed = false, savedAt = 0, startedAt = os.clock() }

function Log.describe(value, depth)
    depth = depth or 0
    if type(value) == "string" then return string.format("%q", value) end
    if type(value) ~= "table" then return tostring(value) end
    if depth >= 6 then return "{...}" end
    local parts = {}
    for key, item in pairs(value) do
        if key ~= "th" then
            table.insert(parts, tostring(key) .. "=" .. Log.describe(item, depth + 1))
        end
    end
    table.sort(parts)
    return "{ " .. table.concat(parts, ", ") .. " }"
end

function Log.add(text)
    if #Log.lines >= 5000 then table.remove(Log.lines, 1) end
    table.insert(Log.lines, string.format("[%8.1f] %s", os.clock() - Log.startedAt, text))
    Log.changed = true
end

function Log.save(now)
    if not Log.changed or (not now and os.clock() - Log.savedAt < 10) then return end
    Log.changed, Log.savedAt = false, os.clock()
    pcall(writefile, "tower_log.txt", table.concat(Log.lines, "\n"))
end

local function setStatus(newStage, text)
    if newStage ~= stage then Log.add("stage: " .. newStage .. " | " .. tostring(text or "")) end
    stage, status = newStage, text or ""
end

--==============================================================--
-- PLAYER AND ENTITY DATA
--==============================================================--

local function baseZone(zone)
    return string.match(tostring(zone or ""), "^[^#]+") or "UNKNOWN"
end

local function getZone()
    return baseZone(Me.zone or Store.zone)
end

local function getPosition()
    return tonumber(Me.x), tonumber(Me.y)
end

local function distanceTo(x, y)
    local px, py = getPosition()
    if not px or not py then return math.huge end
    return math.sqrt((x - px)^2 + (y - py)^2)
end

local function entityPosition(entity)
    if not entity then return nil, nil end
    local sample = entity.samples and entity.samples[#entity.samples]
    if sample then return tonumber(sample[2]), tonumber(sample[3]) end
    return tonumber(entity.x), tonumber(entity.y)
end

local function truthyFlag(v)
    return v == true or v == 1 or v == "true"
end

local function place()
    return string.format("%s (%.0f, %.0f)", tostring(Me.zone or Store.zone),
        tonumber(Me.x) or 0, tonumber(Me.y) or 0)
end

--==============================================================--
-- VIRTUAL KEYS
--==============================================================--

local function holdKey(name, state)
    if heldKeys[name] == state then return end
    heldKeys[name] = state
    pcall(function() VIM:SendKeyEvent(state, keyCodes[name], false, game) end)
end

releaseKeys = function()
    for name in pairs(keyCodes) do holdKey(name, false) end
end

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

-- The interact key, for the door or the chest if walking in is not enough.
local function pressInteract()
    pcall(function()
        VIM:SendKeyEvent(true, Enum.KeyCode.E, false, game)
        task.wait(0.08)
        VIM:SendKeyEvent(false, Enum.KeyCode.E, false, game)
    end)
end

--==============================================================--
-- PRESSURE PLATES
-- Stepping on one fires a volley of arrows across the room. The plate list
-- comes from the server; the path finder and the dodge planner keep off them.
--==============================================================--

local Plates = { list = {}, feet = 0 }
pcall(function() Plates.feet = tonumber(TowerCfg.TRAP.feet) or 0 end)

function Plates.inside(x, y, margin)
    margin = margin or 0
    local feetY = y - Plates.feet
    for _, plate in ipairs(Plates.list) do
        if x >= plate.x - margin and x < plate.x + plate.ps + margin
            and feetY >= plate.y - margin and feetY < plate.y + plate.ps + margin then
            return true
        end
    end
    return false
end

--==============================================================--
-- DODGE
-- Taken from the raid script. Boss attacks arrive on the "Combat" remote as a list of events:
--   t = "tele"                      red warning (circle, cone, line, ring)
--   t = "wave", "rring", "storm"... moving attacks
-- Every attack becomes a hazard: a shape and the time span in which it hurts.
-- The planner then picks the walk that stays out of all of them and ends
-- closest to the boss.
--==============================================================--

local Dodge = {
    hazards = {},
    known = {},        -- event kinds already printed
    freeCache = {},
    active = false,
    enabled = false,   -- only during a boss fight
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

-- Prints each event kind once, so missing attacks can be found in the console.
function Dodge.logKind(e, handled)
    local kind = tostring(e.t) .. (type(e.k) == "string" and ("/" .. e.k) or "")
        .. (e.shape and ("/" .. tostring(e.shape)) or "")
    local roman = e.t == "rbs"
    if roman then kind = kind .. "/" .. tostring(e.s) end
    if Dodge.known[kind] then return end
    Dodge.known[kind] = true
    if roman then
        Log.add("attack: ignores " .. kind .. ": " .. string.sub(Log.describe(e), 1, 1500))
        return
    end
    local fields = {}
    for key, value in pairs(e) do
        table.insert(fields, tostring(key) .. "=" .. (type(value) == "table" and "{...}" or tostring(value)))
    end
    table.sort(fields)
    Log.add(string.format("attack: %s %s: %s", handled and "dodges" or "ignores",
        kind, table.concat(fields, " ")))
end

function Dodge.onEvent(e)
    if e.t == "b21set" or Dodge.isPlayer(e.m or e.o) then return end
    local handler = Dodge.byType[e.t]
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
    Dodge.logKind(e, handler ~= nil)
    Dodge.kind = type(e.k) == "string" and e.k or tostring(e.shape or e.t)
    if handler then handler(e) end
end

pcall(function()
    table.insert(UI.connections, Net.event("Combat").OnClientEvent:Connect(function(events)
        if type(events) ~= "table" or not Dodge.enabled then return end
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
        if type(data) ~= "table" or not Dodge.enabled or not tonumber(data.x) or not tonumber(data.y) then return end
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
    Log.add(string.format("far: %s, %.0f from the middle, attacks: %s", reason,
        outside + CONFIG.ARENA_RADIUS, #names > 0 and table.concat(names, ", ") or "none"))
end

-- Cost of walking `walk` seconds in a direction and then standing still.
function Dodge.cost(samples, px, py, direction, walk, speed, free, dash, goal, hold, limit)
    local cost = walk * 2
    for _, sample in ipairs(samples) do
        local moved = speed * math.min(sample.t, walk)
        if dash then moved = moved + 42 * math.min(sample.t / 0.18, 1) end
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
    local moved = math.min(speed * walk + (dash and 42 or 0), free)
    local gx = goal.x - px - direction[1] * moved
    local gy = goal.y - py - direction[2] * moved
    local distance = math.sqrt(gx * gx + gy * gy)
    -- goal.keep: do not end up closer to the boss than this.
    local off = math.max(0, distance - hold, (goal.keep or 0) - distance)
    -- Avoiding a hit (400+) always wins over staying in the middle.
    -- Never end on a pressure plate.
    local plate = Plates.inside(goal.x - gx, goal.y - gy, CONFIG.PLATE_MARGIN) and 300 or 0
    return cost + off * 0.5 + plate + Dodge.outside(goal.x - gx, goal.y - gy, goal.center)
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
    local best = Dodge.cost(samples, px, py, Dodge.directions[1], 0, speed, 0, false, goal, hold, math.huge)
    local bestDirection = 0
    local lastCost = math.huge
    for index, direction in ipairs(Dodge.directions) do
        -- The last direction is compared below with a small tolerance.
        local tolerance = index == Dodge.lastDirection and 6 or 0
        for _, walk in ipairs(Dodge.walkTimes) do
            local cost = Dodge.cost(samples, px, py, direction, walk, speed, free[index],
                false, goal, hold, best + tolerance)
            if index == Dodge.lastDirection then lastCost = math.min(lastCost, cost) end
            if cost < best then best, bestDirection = cost, index end
        end
    end
    -- Keep the last direction when it is about as good as another one (avoids
    -- jitter). Never when standing still is best, or we would run on forever.
    if bestDirection ~= 0 and lastCost < best + 6 then
        best, bestDirection = lastCost, Dodge.lastDirection
    end

    -- Walking is not enough: use the game's own dodge roll when the hit is close.
    local dash = false
    if best >= 400 and samples[1].t <= 0.6 and os.clock() >= (tonumber(Me.dodgeReady) or 0) then
        for index, direction in ipairs(Dodge.directions) do
            for _, walk in ipairs(Dodge.walkTimes) do
                local cost = Dodge.cost(samples, px, py, direction, walk, speed, free[index],
                    true, goal, hold, best)
                if cost < best then best, bestDirection, dash = cost, index, true end
            end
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
    if dash then
        task.wait() -- the roll follows the keys held this frame
        -- In its own thread: called directly, the game's function could take the
        -- raid loop down with it while the walk keys were still held.
        task.spawn(function() pcall(Me.dodge) end)
    end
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
    local distance = distanceTo(boss.x, boss.y)
    -- Start at `keep`, stop just short of the full range, so we do not jitter.
    if distance >= (Dodge.backing and range - 5 or boss.keep) then
        Dodge.backing = false
        return false
    end

    local free = Dodge.freeDistances(px, py, Dodge.speed() * 3 + 45)
    local best, bestDirection
    -- Only as far as needed: a longer step would make circling look better than
    -- walking straight back.
    local need = math.clamp(range - distance, 15, 40)
    for index, direction in ipairs(Dodge.directions) do
        local walk = math.min(free[index], need)
        if walk >= 15 then
            local x, y = px + direction[1] * walk, py + direction[2] * walk
            local after = math.sqrt((x - boss.x)^2 + (y - boss.y)^2)
            if after > distance + 2 and not Plates.inside(x, y, CONFIG.PLATE_MARGIN) then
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

--==============================================================--
-- PATH FINDING
-- A* over the game's own collision map. The path only uses the eight directions
-- WASD can produce, so we really follow it.
--==============================================================--

local Nav = { path = nil, index = 1, cells = {}, cellsOf = nil }

function Nav.reset()
    Nav.path, Nav.goalX, Nav.goalY = nil, nil, nil
    Nav.lastX, Nav.lastY, Nav.movedAt = nil, nil, os.clock()
    Nav.endPath = nil
end

-- Would we stand in a wall in the middle of this square?
function Nav.blocked(cx, cy)
    local map, col = World.map, World.col
    if Nav.cellsOf ~= col then Nav.cells, Nav.cellsOf = {}, col end
    local key = cx * 4096 + cy
    local known = Nav.cells[key]
    if known ~= nil then return known end
    local x, y = (cx + 0.5) * CONFIG.CELL, (cy + 0.5) * CONFIG.CELL
    local blocked = cx < 0 or cy < 0 or x > (map.w or 1536) or y > (map.h or 1536)
    local bounds = map.bounds
    if not blocked and type(bounds) == "table" and tonumber(bounds[4]) then
        blocked = x < bounds[1] or y < bounds[2] or x > bounds[3] or y > bounds[4]
    end
    if not blocked then
        local ok, rx, ry = pcall(col.resolve, col, x, y, CONFIG.BODY)
        blocked = ok and math.abs(rx - x) + math.abs(ry - y) > 1
    end
    if not blocked and #Plates.list > 0 then
        blocked = Plates.inside(x, y, CONFIG.BODY + CONFIG.PLATE_MARGIN)
    end
    Nav.cells[key] = blocked
    return blocked
end

-- The free square nearest to a point.
function Nav.freeCell(x, y)
    local cx, cy = math.floor(x / CONFIG.CELL), math.floor(y / CONFIG.CELL)
    for ring = 0, 8 do
        local bestX, bestY, bestDistance
        for ox = -ring, ring do
            for oy = -ring, ring do
                if math.max(math.abs(ox), math.abs(oy)) == ring and not Nav.blocked(cx + ox, cy + oy) then
                    local distance = ((cx + ox + 0.5) * CONFIG.CELL - x)^2
                        + ((cy + oy + 0.5) * CONFIG.CELL - y)^2
                    if not bestDistance or distance < bestDistance then
                        bestX, bestY, bestDistance = cx + ox, cy + oy, distance
                    end
                end
            end
        end
        if bestX then return bestX, bestY end
    end
    return nil
end

-- Returns the corners of the shortest path, or nil.
function Nav.find(fromX, fromY, toX, toY)
    if not World.map or not World.col then return nil end
    local sx, sy = Nav.freeCell(fromX, fromY)
    local gx, gy = Nav.freeCell(toX, toY)
    if not sx or not gx then return nil end

    local heap, size = {}, 0 -- smallest estimate first: { estimate, cx, cy, cost }
    local function push(entry)
        size = size + 1
        local at = size
        while at > 1 do
            local above = at // 2
            if heap[above][1] <= entry[1] then break end
            heap[at] = heap[above]
            at = above
        end
        heap[at] = entry
    end
    local function pop()
        local top, last = heap[1], heap[size]
        heap[size] = nil
        size = size - 1
        if size > 0 then
            local at = 1
            while at * 2 <= size do
                local child = at * 2
                if child < size and heap[child + 1][1] < heap[child][1] then child = child + 1 end
                if heap[child][1] >= last[1] then break end
                heap[at] = heap[child]
                at = child
            end
            heap[at] = last
        end
        return top
    end
    local function estimate(cx, cy)
        local dx, dy = math.abs(cx - gx), math.abs(cy - gy)
        return math.max(dx, dy) + 0.4142 * math.min(dx, dy)
    end

    local startKey, goalKey = sx * 4096 + sy, gx * 4096 + gy
    local costs, parents, closed = { [startKey] = 0 }, {}, {}
    push({ estimate(sx, sy), sx, sy, 0 })
    local visited = 0
    while size > 0 do
        local node = pop()
        local cx, cy = node[2], node[3]
        local key = cx * 4096 + cy
        if key == goalKey then break end
        if not closed[key] then
            closed[key] = true
            visited = visited + 1
            if visited > 30000 then return nil end
            if visited % 1500 == 0 then task.wait() end
            for ox = -1, 1 do
                for oy = -1, 1 do
                    local nx, ny = cx + ox, cy + oy
                    if (ox ~= 0 or oy ~= 0) and not Nav.blocked(nx, ny)
                        -- Diagonal steps may not cut a corner.
                        and (ox == 0 or oy == 0 or not (Nav.blocked(nx, cy) or Nav.blocked(cx, ny))) then
                        local nextKey = nx * 4096 + ny
                        local nextCost = node[4] + ((ox ~= 0 and oy ~= 0) and 1.4142 or 1)
                        if not closed[nextKey] and nextCost < (costs[nextKey] or math.huge) then
                            costs[nextKey], parents[nextKey] = nextCost, key
                            push({ nextCost + estimate(nx, ny), nx, ny, nextCost })
                        end
                    end
                end
            end
        end
    end
    if goalKey ~= startKey and not parents[goalKey] then return nil end

    local cells, key = {}, goalKey -- from the goal back to the start
    while key do
        table.insert(cells, { key // 4096, key % 4096 })
        key = parents[key]
    end
    local corners = {}
    for index = #cells, 1, -1 do
        local before, cell, after = cells[index + 1], cells[index], cells[index - 1]
        if not before or not after or before[1] + after[1] ~= 2 * cell[1]
            or before[2] + after[2] ~= 2 * cell[2] then
            table.insert(corners, { (cell[1] + 0.5) * CONFIG.CELL, (cell[2] + 0.5) * CONFIG.CELL })
        end
    end
    return corners
end

-- One step towards a point. Returns true once we are `arrive` away from it, or
-- as close as the walls allow.
function Nav.go(x, y, arrive)
    local now = os.clock()
    local px, py = getPosition()
    if not px or not py or World.loading then
        releaseKeys()
        return false
    end
    if now - (Nav.calledAt or 0) > 0.5 then Nav.lastX = nil end -- we stood still on purpose
    Nav.calledAt = now
    if distanceTo(x, y) <= arrive then
        Nav.lastX = nil
        releaseKeys()
        return true
    end

    local zone = getZone()
    local moved = Nav.goalX ~= nil and (x - Nav.goalX)^2 + (y - Nav.goalY)^2 > 32^2
    if Nav.goalX == nil or Nav.zone ~= zone or Nav.again or (moved and now - Nav.foundAt > 0.6) then
        Nav.zone, Nav.goalX, Nav.goalY, Nav.foundAt, Nav.again = zone, x, y, now, nil
        Nav.path, Nav.index, Nav.endPath = Nav.find(px, py, x, y), 1, nil
        if not Nav.path then
            Log.add(string.format("no path from %s to (%.0f, %.0f), walking straight", place(), x, y))
        end
        px, py = getPosition()
    end

    -- Held up by something that is not on the collision map: step aside, look again.
    if not Nav.lastX or (px - Nav.lastX)^2 + (py - Nav.lastY)^2 >= 9 then
        Nav.lastX, Nav.lastY, Nav.movedAt = px, py, now
    elseif now - Nav.movedAt >= CONFIG.STUCK_TIME then
        Nav.side = (Nav.side or 0) + 1
        Nav.sideUntil = now + 0.5
        Nav.lastX, Nav.again = nil, true
    end
    if now < (Nav.sideUntil or 0) then
        local angle = (Nav.side or 0) * 2.4
        moveToward(math.cos(angle) * 100, math.sin(angle) * 100)
        return false
    end

    local path = Nav.path
    if not path then
        moveToward(x - px, y - py)
        return false
    end
    while path[Nav.index] and (path[Nav.index][1] - px)^2 + (path[Nav.index][2] - py)^2 <= 81 do
        Nav.index = Nav.index + 1
    end
    local point = path[Nav.index]
    if point then
        Nav.endPath = nil
        moveToward(point[1] - px, point[2] - py)
        return false
    end
    -- End of the path: the last bit is a straight line, unless a wall stops us.
    local last = path[#path]
    if (last[1] - px)^2 + (last[2] - py)^2 > 50^2 then -- pushed away in the meantime
        Nav.again = true
        return false
    end
    if Nav.endPath ~= path then Nav.endPath, Nav.endAt = path, now end
    if now - Nav.endAt > 1 then
        Nav.lastX = nil
        releaseKeys()
        return true
    end
    moveToward(x - px, y - py)
    return false
end

--==============================================================--
-- TOWER INFO
-- Floor and wave are read from the game's Tower text, wherever it shows.
--==============================================================--

-- Party invites to the Tower; the functions are further down.
local Invite = { answered = {}, pending = nil, scannedAt = 0, clickedAt = 0 }

local Info = {
    floor = nil, floorMax = nil,
    wave = nil, waveMax = nil,
    text = "",
    label = nil,       -- the text label that showed "Floor x/y" last time
    scannedAt = 0,
    best = nil,        -- best floor, from towerInfo
    known = {},        -- Tower message shapes already logged
}

function Info.parse(text)
    if type(text) ~= "string" or text == "" then return false end
    local lower = string.lower(text)
    local f1, f2 = string.match(lower, "floor%s*(%d+)%s*/%s*(%d+)")
    local w1, w2 = string.match(lower, "wave%s*(%d+)%s*/%s*(%d+)")
    if not f1 then f1 = string.match(lower, "floor%s*(%d+)") end
    if f1 then Info.floor, Info.floorMax = tonumber(f1), tonumber(f2) or Info.floorMax end
    if w1 then Info.wave, Info.waveMax = tonumber(w1), tonumber(w2) end
    if f1 or w1 then Info.text = text end
    return f1 ~= nil or w1 ~= nil
end

local function textOf(label)
    local ok, text = pcall(function() return label.ContentText ~= "" and label.ContentText or label.Text end)
    return ok and text or ""
end

-- Looks through the game's screen for "Floor x/y" and "Wave x/y".
function Info.scan()
    local gui = Player:FindFirstChildOfClass("PlayerGui")
    if not gui then return end
    local found = false
    for _, object in ipairs(gui:GetDescendants()) do
        if object:IsA("TextLabel") and object.Visible then
            local text = textOf(object)
            if #text < 120 and (string.find(string.lower(text), "floor", 1, true)
                or string.find(string.lower(text), "wave", 1, true)) and Info.parse(text) then
                found = true
                if string.find(string.lower(text), "floor", 1, true) then Info.label = object end
            end
        end
    end
    return found
end

function Info.update(inTower)
    if not inTower then
        Info.floor, Info.wave, Info.waveMax, Info.text = nil, nil, nil, ""
        return
    end
    -- The floor number the map itself uses.
    pcall(function()
        local value = workspace:GetAttribute(TowerCfg.floorAttr(Me.zone or Store.zone))
            or Player:GetAttribute("TowerFloor")
        if tonumber(value) then Info.floor = tonumber(value) end
    end)
    local got = false
    if TowerClient and TowerClient.objective then
        local ok, text = pcall(TowerClient.objective)
        if ok then got = Info.parse(text) end
    end
    if Info.label and Info.label.Parent then got = Info.parse(textOf(Info.label)) or got end
    if not got and os.clock() - Info.scannedAt > 1.5 then
        Info.scannedAt = os.clock()
        Info.scan()
    end
    Info.floorMax = Info.floorMax or tonumber(TowerCfg.MAX_FLOOR)
end

-- Is the last wave of this floor done? nil when the game does not tell.
function Info.lastWave()
    if not Info.wave or not Info.waveMax then return nil end
    return Info.wave >= Info.waveMax
end

function Info.bossFloor()
    local every = tonumber(TowerCfg.BOSS_EVERY)
    return Info.floor and every and every > 0 and Info.floor % every == 0 or false
end

-- Messages on the Tower remote: plates, attacks, floor and wave numbers.
function Info.message(msg, depth)
    if type(msg) ~= "table" or (depth or 0) > 2 then return end
    local keys = {}
    for key in pairs(msg) do table.insert(keys, tostring(key)) end
    table.sort(keys)
    local shape = table.concat(keys, ",")
    if not Info.known[shape] and #Log.lines < 4500 then
        Info.known[shape] = true
        Log.add("tower msg: " .. string.sub(Log.describe(msg), 1, 700))
    end

    if type(msg.list) == "table" and (msg.ps ~= nil or msg.floor ~= nil)
        and (#msg.list == 0 or type(msg.list[1]) == "table") then
        local plates = {}
        local size = tonumber(msg.ps) or (TowerCfg.TRAP and tonumber(TowerCfg.TRAP.size)) or 24
        for _, entry in ipairs(msg.list) do
            if tonumber(entry[1]) and tonumber(entry[2]) then
                table.insert(plates, { x = tonumber(entry[1]), y = tonumber(entry[2]), ps = size })
            end
        end
        Plates.list = plates
        Nav.cells = {}
        Log.add("plates: " .. #plates .. " on floor " .. tostring(msg.floor))
    end
    if Invite.check then pcall(Invite.check, msg) end
    if tonumber(msg.floor) and not msg.list then Info.floor = tonumber(msg.floor) end
    if tonumber(msg.wave) then Info.wave = tonumber(msg.wave) end
    if tonumber(msg.waves) then Info.waveMax = tonumber(msg.waves) end

    if type(msg.t) == "string" or type(msg.b) == "table" or type(msg.m) == "table" then
        if type(msg.t) == "string" or Dodge.isLineList(msg.b)
            or (type(msg.m) == "table" and type(msg.m[1]) == "table") then
            pcall(Dodge.onEvent, msg)
        end
    end
    for _, value in pairs(msg) do
        if type(value) == "table" and (type(value.t) == "string" or type(value[1]) == "table") then
            if type(value.t) == "string" then
                Info.message(value, (depth or 0) + 1)
            else
                for _, item in ipairs(value) do
                    if type(item) == "table" and type(item.t) == "string" then
                        Info.message(item, (depth or 0) + 1)
                    end
                end
            end
        end
    end
end

pcall(function()
    table.insert(UI.connections, Net.event("Tower").OnClientEvent:Connect(function(...)
        for _, arg in ipairs({ ... }) do
            local ok, problem = pcall(Info.message, arg, 0)
            if not ok then Log.add("tower msg error: " .. tostring(problem)) end
        end
    end))
end)

--==============================================================--
-- ENTERING THE TOWER
--==============================================================--

local Enter = { askedAt = 0, info = nil, tries = 0, runs = 0, refused = {} }
-- A skip the server refused (e.g. a party member's best floor is too low) is
-- not tried again for REFUSED_FOR seconds: we step down to the next one.
local REFUSED_FOR = 300

local function towerGold()
    return Store.data and tonumber(Store.data.gold) or 0
end

-- The best way to pay: the highest skip we may use, else the normal fee.
function Enter.choose(info)
    local best = tonumber(info and info.best) or 0
    local gold = towerGold()
    local choice, floor = nil, 1
    if CONFIG.START_HIGHEST and type(TowerCfg.SKIP_ORDER) == "table" and TowerCfg.skipOf then
        for _, key in ipairs(TowerCfg.SKIP_ORDER) do
            local ok, skip = pcall(TowerCfg.skipOf, key)
            local refusedAt = Enter.refused[key]
            if ok and type(skip) == "table" and best >= (tonumber(skip.need) or math.huge)
                and not (refusedAt and os.clock() - refusedAt < REFUSED_FOR)
                and gold >= (tonumber(skip.gold) or 0) and (tonumber(skip.floor) or 0) > floor then
                choice, floor = key, tonumber(skip.floor)
            end
        end
    end
    if choice then return choice, floor end
    if gold >= (tonumber(TowerCfg.FEE_GOLD) or 0) then return "gold", 1 end
    local gems = Store.data and tonumber(Store.data.diamonds) or 0
    if CONFIG.USE_GEMS and gems >= (tonumber(TowerCfg.FEE_GEMS) or math.huge) then return "gem", 1 end
    return nil, 1
end

function Enter.keeper()
    local keeper = TowerCfg.KEEPER
    for _, npc in pairs(World.map and World.map.npcs or {}) do
        if type(npc) == "table" and keeper ~= nil and npc.id == keeper and tonumber(npc.x) then
            return npc.x, npc.y
        end
    end
    return CONFIG.NPC_X, CONFIG.NPC_Y
end

local function requestNow(name, data)
    local ok, accepted, answer = pcall(Store.request, name, data)
    if not ok then return false, tostring(accepted) end
    return accepted, answer
end

local function errorText(answer)
    if type(answer) == "table" and answer.key then
        local ok, text = pcall(Store.t, answer.key, table.unpack(answer.args or {}))
        if ok and type(text) == "string" then return text end
        return tostring(answer.key)
    end
    if type(answer) == "string" then
        local ok, text = pcall(Store.t, answer)
        if ok and type(text) == "string" and text ~= "" then return text end
        return answer
    end
    return Log.describe(answer)
end

-- One step in Town. Starts the run when we stand next to the keeper.
function Enter.step()
    local x, y = Enter.keeper()
    if not Nav.go(x, y, CONFIG.NPC_REACH) then
        setStatus("Going to the Tower", string.format("Walking to the Tower keeper, %.0f away.", distanceTo(x, y)))
        return
    end
    releaseKeys()
    local now = os.clock()
    if now - Enter.askedAt < CONFIG.ENTER_RETRY then return end
    Enter.askedAt = now

    local ok, info = requestNow("towerInfo")
    if ok and type(info) == "table" then
        Enter.info = info
        Info.best = tonumber(info.best) or Info.best
        if Enter.tries == 0 then
            Log.add("towerInfo: " .. string.sub(Log.describe(info), 1, 900))
        end
    else
        Log.add("towerInfo refused: " .. errorText(info))
    end
    Enter.tries = Enter.tries + 1

    if type(info) == "table" and info.rejoin then
        setStatus("Starting a run", "Rejoining the run at floor " .. tostring(info.rejoin.floor) .. ".")
        local done, answer = requestNow("towerRejoin", nil)
        Log.add("towerRejoin: " .. tostring(done) .. " " .. Log.describe(answer))
        if done then return end
    elseif type(info) == "table" and type(info.midJoin) == "table" and Hooks.rejoinOnly then
        local mid = info.midJoin
        local pay = towerGold() >= (tonumber(mid.fee) or math.huge) and "gold"
            or (CONFIG.USE_GEMS and "gem" or nil)
        if pay then
            setStatus("Joining the party", "Joining the party run at floor " .. tostring(mid.floor) .. ".")
            local done, answer = requestNow("towerRejoin", { pay = pay })
            Log.add("towerRejoin mid " .. pay .. ": " .. tostring(done) .. " " .. Log.describe(answer))
            if done then return end
        else
            setStatus("Cannot join", "Not enough gold to join the party run.")
            return
        end
    end
    if Hooks.rejoinOnly then
        setStatus("Waiting for the party", "No party run to join yet. Waiting at the Tower keeper.")
        return
    end

    local pay, floor = Enter.choose(info)
    if not pay then
        setStatus("Cannot start", "Not enough gold for the Tower fee.")
        return
    end
    setStatus("Starting a run", string.format("Paying with %s, starting at floor %d.", pay, floor))
    local mode = Hooks.towerMode or "solo"
    local done, answer = requestNow("towerEnter", { mode = mode, pay = pay })
    Log.add(string.format("towerEnter mode=%s pay=%s floor=%d: %s %s", mode, pay, floor, tostring(done),
        Log.describe(answer)))
    if done then
        Enter.runs = Enter.runs + 1
        Enter.tries = 0
    else
        if pay ~= "gold" and pay ~= "gem" then
            Enter.refused[pay] = os.clock()
            Enter.askedAt = 0 -- try the next choice at once
            setStatus("Start refused", errorText(answer) .. " Trying a lower floor.")
        else
            setStatus("Start refused", errorText(answer) .. " Trying again.")
        end
    end
end

--==============================================================--
-- PARTY INVITES
-- "X wants to enter the Tower as a party": accepted by clicking the game's own
-- Accept button. If the button cannot be found, a Tower message that looks like
-- the invite is answered with towerAnswer { id, yes = true }.
-- Who may accept: Hooks.acceptInvite (Raid + Tower script), else while running.
--==============================================================--

function Invite.allowed()
    if type(Hooks) == "table" and type(Hooks.acceptInvite) == "function" then
        local ok, yes = pcall(Hooks.acceptInvite, running)
        return ok and yes == true
    end
    return running
end

-- A Tower message with a number id that is not an attack or a plate list.
function Invite.check(msg)
    local id = tonumber(msg.id)
    if not id or msg.x ~= nil or msg.list ~= nil or msg.b ~= nil or msg.m ~= nil then return end
    local kind = string.lower(tostring(msg.t or msg.k or msg.kind or msg.type or ""))
    local looks = string.find(kind, "ask", 1, true) or string.find(kind, "invit", 1, true)
        or string.find(kind, "vote", 1, true) or string.find(kind, "party", 1, true)
        or string.find(kind, "req", 1, true) or msg.leader ~= nil or msg.from ~= nil or msg.by ~= nil
        or msg.host ~= nil or msg.who ~= nil or msg.name ~= nil or msg.lv ~= nil or msg.minLevel ~= nil
    if not looks or Invite.answered[id] then return end
    Invite.pending = { id = id, at = os.clock() }
    Log.add("invite message: " .. string.sub(Log.describe(msg), 1, 600))
end

-- The Accept button of the invite window, if it is on screen.
function Invite.findButton()
    local gui = Player:FindFirstChildOfClass("PlayerGui")
    if not gui then return nil end
    for _, label in ipairs(gui:GetDescendants()) do
        if label:IsA("TextLabel") and label.Visible
            and string.find(string.lower(textOf(label)), "enter the tower as a party", 1, true) then
            local frame = label.Parent
            for _ = 1, 4 do
                if not frame then break end
                for _, button in ipairs(frame:GetDescendants()) do
                    if button:IsA("GuiButton") and button.Visible then
                        local text = button:IsA("TextButton") and textOf(button) or ""
                        if text == "" then
                            local inner = button:FindFirstChildWhichIsA("TextLabel", true)
                            text = inner and textOf(inner) or ""
                        end
                        if string.lower(text) == "accept" or string.find(string.lower(text), "accept", 1, true) then
                            return button
                        end
                    end
                end
                frame = frame.Parent
            end
        end
    end
    return nil
end

function Invite.click(button)
    local fired = false
    if getconnections then
        for _, signal in ipairs({ button.MouseButton1Click, button.Activated }) do
            local ok, list = pcall(getconnections, signal)
            if ok and type(list) == "table" and #list > 0 then
                for _, connection in ipairs(list) do
                    pcall(function() connection:Fire() end)
                end
                fired = true
                break
            end
        end
    end
    if not fired and firesignal then
        fired = pcall(firesignal, button.MouseButton1Click)
    end
    if not fired then
        local inset = GuiService:GetGuiInset()
        local at = button.AbsolutePosition + button.AbsoluteSize / 2 + inset
        pcall(function()
            VIM:SendMouseButtonEvent(at.X, at.Y, 0, true, game, 0)
            task.wait(0.05)
            VIM:SendMouseButtonEvent(at.X, at.Y, 0, false, game, 0)
        end)
    end
    return fired and "signal" or "mouse"
end

-- Called twice a second, also while stopped.
function Invite.step()
    local now = os.clock()
    if now - Invite.scannedAt < 0.5 then return end
    Invite.scannedAt = now
    if not Invite.allowed() then return end
    local button = now - Invite.clickedAt > 2 and Invite.findButton()
    if button then
        Invite.clickedAt = now
        local how = Invite.click(button)
        Log.add("invite: pressed Accept (" .. how .. ")")
        setStatus("Joining the party", "Accepted the party invite to the Tower.")
        if Invite.pending then Invite.answered[Invite.pending.id] = true end
        Invite.pending = nil
        return
    end
    local pending = Invite.pending
    if pending and not Invite.answered[pending.id] and now - pending.at < 20 then
        Invite.answered[pending.id] = true
        Invite.pending = nil
        local done, answer = requestNow("towerAnswer", { id = pending.id, yes = true })
        Log.add(string.format("towerAnswer id=%d: %s %s", pending.id, tostring(done), Log.describe(answer)))
    end
end

--==============================================================--
-- FIGHT AND FLOOR
--==============================================================--

local Run = {
    dead = {},         -- [entity id] = true
    bosses = {},       -- [entity id] = { x, y } while a boss lives
    spots = {},        -- where bosses died: { x, y }
    deaths = 0,
    floorsDone = 0,
    zoneId = nil,
    quietSince = nil,
    doorAt = nil,
    pressed = false,
    chestDone = false,
    lootUntil = nil,
}

pcall(function()
    table.insert(UI.connections, Net.event("EntityEvent").OnClientEvent:Connect(function(data)
        if type(data) == "table" and data.t == "die" and data.id ~= nil then
            local key = tostring(data.id)
            Run.dead[key] = true
            local boss = Run.bosses[key]
            if boss then
                table.insert(Run.spots, { x = boss.x, y = boss.y })
                Run.bosses[key] = nil
            end
        end
    end))
    table.insert(UI.connections, Net.event("EntitySpawn").OnClientEvent:Connect(function(data)
        if type(data) ~= "table" then return end
        if data.id ~= nil then Run.dead[tostring(data.id)] = nil end
        for _, entity in pairs(data) do
            if type(entity) == "table" and entity.id ~= nil then Run.dead[tostring(entity.id)] = nil end
        end
    end))
end)

-- Living monsters: the nearest, how many, and whether a boss is among them.
function Run.monsters()
    local best, bestDistance, count = nil, nil, 0
    for id, entity in pairs(Entities.views or {}) do
        local key = tostring(id)
        if type(entity) == "table" and entity.kind == "monster" and not Run.dead[key]
            and (tonumber(entity.hpFrac) or 1) > 0 then
            local x, y = entityPosition(entity)
            if x and y then
                count = count + 1
                local boss = truthyFlag(entity.boss)
                if boss then Run.bosses[key] = { x = x, y = y } end
                local distance = distanceTo(x, y)
                if boss then distance = distance - 60 end -- the boss goes first
                if not best or distance < bestDistance then
                    best, bestDistance = { key = key, entity = entity, x = x, y = y, boss = boss }, distance
                end
            end
        end
    end
    return best, count
end

local CENTRE = { x = CONFIG.CENTRE_X, y = CONFIG.CENTRE_Y }

function Run.fight(target)
    local distance = distanceTo(target.x, target.y)
    local health = tonumber(target.entity.hpFrac) or 1
    setStatus(target.boss and "Boss fight" or "Fighting", string.format("%s%.0f%% health, %.0f away.",
        target.boss and "Boss, " or "", health * 100, distance))
    local goal = { x = target.x, y = target.y, center = CENTRE, keep = CONFIG.RANGE - CONFIG.RANGE_SLACK }
    if Dodge.step(goal, CONFIG.RANGE) or Dodge.backOff(goal, CONFIG.RANGE, CENTRE) then
        Nav.reset()
    elseif distance <= CONFIG.RANGE then
        releaseKeys()
    else
        Nav.go(target.x, target.y, CONFIG.RANGE - 5)
    end
end

-- Dodges while there is nothing to fight; true while busy.
function Run.dodgeOnly()
    local px, py = getPosition()
    if not px then return false end
    return Dodge.step({ x = px, y = py, center = CENTRE }, 40)
end

function Run.newFloor(why)
    Log.add(string.format("floor %s (%s) at %s", tostring(Info.floor), why, place()))
    Run.quietSince, Run.doorAt, Run.pressed, Run.chestDone = nil, nil, false, false
    Run.spots, Run.bosses, Run.lootUntil = {}, {}, nil
    Info.wave, Info.waveMax = nil, nil
    Dodge.clear()
    Nav.reset()
end

-- After the last wave: drops of the bosses, the chest, then the door.
function Run.leaveFloor()
    local now = os.clock()
    if #Run.spots > 0 then
        Run.lootUntil = Run.lootUntil or now + 15
        local spot = Run.spots[1]
        setStatus("Collecting loot", "Passing where the boss died.")
        if Nav.go(spot.x, spot.y, 8) or now > Run.lootUntil then
            table.remove(Run.spots, 1)
            Nav.reset()
        end
        return
    end
    if Info.bossFloor() and not Run.chestDone then
        setStatus("Boss chest", "Walking to the chest.")
        if Nav.go(CONFIG.CHEST_X, CONFIG.CHEST_Y, 14) then
            Run.chestAt = Run.chestAt or now
            if not Run.chestPressed and now - Run.chestAt > 1 then
                Run.chestPressed = true
                pressInteract()
            end
            if now - Run.chestAt > 3 then
                Run.chestDone, Run.chestAt, Run.chestPressed = true, nil, false
                Nav.reset()
            end
        end
        return
    end
    if Hooks.holdDoor then
        local hold, text = Hooks.holdDoor(Info.floor)
        if hold then
            Run.doorAt, Run.pressed = nil, false
            if Nav.go(CONFIG.DOOR_X, CONFIG.DOOR_Y + 70, 12) then releaseKeys() end
            setStatus("Before the door", text or "Waiting for the party.")
            return
        end
    end
    if not Nav.go(CONFIG.DOOR_X, CONFIG.DOOR_Y, 6) then
        setStatus("Floor clear", string.format("Walking to the door, %.0f away.", distanceTo(CONFIG.DOOR_X, CONFIG.DOOR_Y)))
        Run.doorAt, Run.pressed = nil, false
        return
    end
    Run.doorAt = Run.doorAt or now
    setStatus("At the door", "Waiting for the next floor.")
    if not Run.pressed and now - Run.doorAt > 1.5 then
        Run.pressed = true
        pressInteract()
    end
    if now - Run.doorAt > CONFIG.DOOR_RETRY then -- step off and walk in again
        Log.add("door did not react at " .. place() .. " text=" .. tostring(Info.text))
        Run.doorAt, Run.pressed = nil, false
        moveToward(0, 100)
        task.wait(0.7)
        releaseKeys()
        Nav.reset()
    end
end

function Run.step()
    local now = os.clock()
    Dodge.enabled = true
    local target, count = Run.monsters()
    if target then
        Run.quietSince, Run.doorAt, Run.pressed = nil, nil, false
        Run.fight(target)
        return
    end
    if Run.dodgeOnly() then
        Nav.reset()
        return
    end
    Run.quietSince = Run.quietSince or now
    local quiet = now - Run.quietSince
    local last = Info.lastWave()
    if (last == true and quiet >= CONFIG.CLEAR_QUIET) or (last == nil and quiet >= CONFIG.WAIT_QUIET) then
        Run.leaveFloor()
        return
    end
    -- Between waves: wait in the middle of the room.
    local text = Info.wave and string.format("Wave %d/%s done, waiting for the next one.",
        Info.wave, tostring(Info.waveMax or "?")) or "Waiting for monsters."
    setStatus("Waiting", text)
    if not Nav.go(CENTRE.x, CENTRE.y + 40, 30) then return end
    releaseKeys()
end

--==============================================================--
-- MAIN LOOP
--==============================================================--

local function onDeath()
    Run.deaths = Run.deaths + 1
    Log.add(string.format("died at %s, floor %s wave %s/%s", place(), tostring(Info.floor),
        tostring(Info.wave), tostring(Info.waveMax)))
end

local Loop = { wasDead = false, zone = nil, floor = nil, stopAfter = false }

local function stopFarm(text)
    running = false
    session = session + 1
    Dodge.enabled = false
    Dodge.clear()
    releaseKeys()
    setStatus("Stopped", text or "Press Start.")
end

local function step()
    if Me.dead then
        releaseKeys()
        Dodge.clear()
        if not Loop.wasDead then
            Loop.wasDead = true
            onDeath()
        end
        setStatus("You died", "Use a Phoenix Potion now to stay in the run, or wait to respawn.")
        task.wait(0.5)
        return
    end
    if Loop.wasDead then
        Loop.wasDead = false
        Nav.reset()
    end
    if World.loading or not World.map then
        releaseKeys()
        task.wait(0.2)
        return
    end

    local zoneId = tostring(Me.zone or Store.zone)
    local zone = getZone()
    local inTower = zone == "Tower"
    Info.update(inTower)

    if zoneId ~= Loop.zone then
        Log.add("now at " .. place())
        local wasTower = Loop.zone and baseZone(Loop.zone) == "Tower"
        Loop.zone = zoneId
        Nav.reset()
        Dodge.clear()
        if inTower then
            Run.newFloor("new room")
        elseif wasTower then
            Log.add(string.format("run ended, last floor %s", tostring(Loop.floor)))
            if not CONFIG.REPEAT then
                stopFarm("The run ended at floor " .. tostring(Loop.floor) .. ". Repeat is off.")
                return
            end
        end
    end
    if inTower and Info.floor and Info.floor ~= Loop.floor then
        if Loop.floor and Info.floor > Loop.floor then Run.floorsDone = Run.floorsDone + 1 end
        Loop.floor = Info.floor
        Run.newFloor("floor number")
    end

    if inTower then
        Run.step()
        return
    end
    Dodge.enabled = false
    if zone == "Town" then
        Enter.step()
        return
    end
    -- Anywhere else: the waystone takes us to Town.
    local stone = World.map.waystone
    if type(stone) ~= "table" then
        releaseKeys()
        setStatus("Cannot travel", "Go to Town or a map with a waystone first.")
        return
    end
    setStatus("Going to Town", "Walking to the waystone.")
    if Nav.go(stone[1], stone[2], 32) and os.clock() - (Loop.stoneAt or 0) > 3 then
        Loop.stoneAt = os.clock()
        local done, answer = requestNow("waystoneTown")
        Log.add("waystoneTown: " .. tostring(done) .. " " .. Log.describe(answer))
    end
end

local function startFarm()
    if running then return end
    if Hooks.claim then Hooks.claim("tower") end
    session = session + 1
    local mySession = session
    running = true
    Loop.zone, Loop.floor, Loop.wasDead = nil, nil, false
    Enter.askedAt, Enter.tries = 0, 0
    Nav.reset()
    Log.add("start at " .. place())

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
                    task.wait(CONFIG.MOVE_INTERVAL)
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
                Nav.reset()
                Log.add("ERROR, loop restarted: " .. (problem or "no response"))
                warn("[PE TOWER] loop restarted: " .. (problem or "no response"))
                task.wait(0.5)
            end
        end
        if session == mySession or not running then forceReleaseKeys() end
    end)
end

--==============================================================--
-- WINDOW
--==============================================================--

pcall(function()
    local old = CoreGui:FindFirstChild("PE_AutoTower")
    if old then old:Destroy() end
end)

local WINDOW_WIDTH = 330
local HEADER_HEIGHT = 40
local WINDOW_HEIGHT = HEADER_HEIGHT + 62 + 8 + 96 + 8 + 34 + 8 + 34 + 8 + 34 + 8 + 42 + 10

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
    Name = "PE_AutoTower",
    ResetOnSpawn = false,
    DisplayOrder = 998,
})

local Main = make("Frame", Gui, {
    AnchorPoint = Vector2.new(0, 0.5),
    Position = UDim2.new(0, 360, 0.5, 0),
    Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT),
    BackgroundColor3 = THEME.window,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Active = true,
})
round(Main, 12)
make("UIStroke", Main, { Color = THEME.line, Thickness = 1 })

do
    local camera = workspace.CurrentCamera
    local height = camera and camera.ViewportSize.Y or 0
    if height > 0 then
        make("UIScale", Main, { Scale = math.clamp((height - 32) / WINDOW_HEIGHT, 0.5, 1) })
    end
end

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
makeText(Header, "Auto Tower", 30, 0, 180, HEADER_HEIGHT, 15, THEME.text, true)
UI.minimize = makeButton(Header, "-", WINDOW_WIDTH - 72, 7, 28, 26, THEME.card, THEME.muted)
UI.close = makeButton(Header, "X", WINDOW_WIDTH - 38, 7, 28, 26, THEME.card, THEME.muted)

local Body = make("Frame", Main, {
    Position = UDim2.fromOffset(0, HEADER_HEIGHT),
    Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT - HEADER_HEIGHT),
    BackgroundTransparency = 1,
})

do
    local card = makeCard(Body, 10, 0, WINDOW_WIDTH - 20, 62)
    UI.stage = makeText(card, "", 12, 7, WINDOW_WIDTH - 44, 18, 14, THEME.gold, true)
    UI.status = makeText(card, "", 12, 26, WINDOW_WIDTH - 44, 30, 12, THEME.text)
    UI.status.TextWrapped = true
    UI.status.TextYAlignment = Enum.TextYAlignment.Top
end

-- Floor, wave and counters.
do
    local card = makeCard(Body, 10, 70, WINDOW_WIDTH - 20, 96)
    local rows = { "Floor", "Wave", "Best floor", "This session" }
    UI.values = {}
    for index, name in ipairs(rows) do
        local y = 6 + (index - 1) * 21
        makeText(card, name, 12, y, 110, 20, 12, THEME.muted)
        local value = makeText(card, "--", 120, y, WINDOW_WIDTH - 152, 20, 12, THEME.text, true)
        value.TextXAlignment = Enum.TextXAlignment.Right
        UI.values[name] = value
    end
end

local function makeSwitch(y, title, getText, onClick)
    local card = makeCard(Body, 10, y, WINDOW_WIDTH - 20, 34)
    makeText(card, title, 12, 0, 186, 34, 12, THEME.text)
    local switch = makeButton(card, "", 196, 5, 102, 24, THEME.line, THEME.text)
    local function show()
        local text, on = getText()
        switch.Text = text
        switch.BackgroundColor3 = on and THEME.green or THEME.line
        switch.TextColor3 = on and THEME.goldText or THEME.text
    end
    show()
    switch.MouseButton1Click:Connect(function()
        onClick()
        show()
        Settings.save()
    end)
    return card
end

makeSwitch(174, "Start floor", function()
    return CONFIG.START_HIGHEST and "HIGHEST" or "FLOOR 1", CONFIG.START_HIGHEST
end, function() CONFIG.START_HIGHEST = not CONFIG.START_HIGHEST end)

makeSwitch(216, "New run after it ends", function()
    return CONFIG.REPEAT and "ON" or "OFF", CONFIG.REPEAT
end, function() CONFIG.REPEAT = not CONFIG.REPEAT end)

-- Distance kept from monsters.
do
    local card = makeCard(Body, 10, 258, WINDOW_WIDTH - 20, 34)
    makeText(card, "Distance from monsters", 12, 0, 186, 34, 12, THEME.text)
    local less = makeButton(card, "-", 196, 5, 28, 24, THEME.line, THEME.text)
    local value = makeText(card, tostring(CONFIG.RANGE), 226, 0, 44, 34, 14, THEME.gold, true)
    value.TextXAlignment = Enum.TextXAlignment.Center
    local more = makeButton(card, "+", 270, 5, 28, 24, THEME.line, THEME.text)
    local function change(by)
        CONFIG.RANGE = math.clamp(CONFIG.RANGE + by, 40, 180)
        value.Text = tostring(CONFIG.RANGE)
        Settings.save()
    end
    less.MouseButton1Click:Connect(function() change(-10) end)
    more.MouseButton1Click:Connect(function() change(10) end)
end

UI.start = makeButton(Body, "Start", 10, 300, WINDOW_WIDTH - 20, 42, THEME.gold, THEME.goldText)
UI.start.MouseButton1Click:Connect(function()
    if running then
        if Hooks.userStop then Hooks.userStop("tower") end
        stopFarm("Stopped by you.")
    else
        startFarm()
    end
end)

UI.minimize.MouseButton1Click:Connect(function()
    UI.minimized = not UI.minimized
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
    Gui:Destroy()
end)

do
    local dragInput, dragStart, startPosition
    Header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragInput, dragStart, startPosition = input, input.Position, Main.Position
        end
    end)
    table.insert(UI.connections, UIS.InputChanged:Connect(function(input)
        if not dragInput then return end
        if input ~= dragInput and not (input.UserInputType == Enum.UserInputType.MouseMovement
            and dragInput.UserInputType == Enum.UserInputType.MouseButton1) then
            return
        end
        local delta = input.Position - dragStart
        Main.Position = UDim2.new(startPosition.X.Scale, startPosition.X.Offset + delta.X,
            startPosition.Y.Scale, startPosition.Y.Offset + delta.Y)
    end))
    table.insert(UI.connections, UIS.InputEnded:Connect(function(input)
        if input == dragInput or input.UserInputType == Enum.UserInputType.MouseButton1 then
            dragInput = nil
        end
    end))
end

local function updateDisplay()
    UI.light.BackgroundColor3 = running and THEME.green or THEME.muted
    UI.stage.Text = stage
    UI.status.Text = status
    UI.start.Text = running and "Stop" or "Start"
    UI.start.BackgroundColor3 = running and THEME.red or THEME.gold
    UI.start.TextColor3 = running and THEME.text or THEME.goldText

    local inTower = getZone() == "Tower"
    if not running then Info.update(inTower) end
    UI.values["Floor"].Text = inTower and Info.floor
        and (Info.floor .. (Info.floorMax and (" / " .. Info.floorMax) or "")) or "not in the Tower"
    UI.values["Wave"].Text = inTower and Info.wave
        and (Info.wave .. " / " .. tostring(Info.waveMax or "?")) or "--"
    UI.values["Best floor"].Text = Info.best and tostring(Info.best) or "--"
    local laser = tonumber(Player:GetAttribute("TowerLaser")) or 0
    UI.values["This session"].Text = string.format("%d runs, %d floors, %d deaths%s",
        Enter.runs, Run.floorsDone, Run.deaths, laser > 0 and (", laser hits " .. laser .. "/3") or "")
    UI.values["This session"].TextColor3 = laser >= 2 and THEME.red or THEME.text
end

--==============================================================--
-- START
--==============================================================--

Gui.Destroying:Connect(function()
    stopFarm()
    for _, connection in ipairs(UI.connections) do connection:Disconnect() end
    Log.save(true)
end)

do
    local keys = {}
    for key, value in pairs(TowerCfg) do
        table.insert(keys, tostring(key) .. "=" .. (type(value) == "table" and "{...}"
            or type(value) == "function" and "fn" or tostring(value)))
    end
    table.sort(keys)
    Log.add("Config.Tower: " .. table.concat(keys, " "))
    local client = {}
    for key, value in pairs(type(TowerClient) == "table" and TowerClient or {}) do
        table.insert(client, tostring(key) .. ":" .. type(value))
    end
    table.sort(client)
    Log.add("Client.Tower: " .. (TowerClient and table.concat(client, " ") or "not found"))
    pcall(function()
        for _, key in ipairs(TowerCfg.SKIP_ORDER or {}) do
            Log.add("skip " .. tostring(key) .. " = " .. Log.describe(TowerCfg.skipOf(key)))
        end
    end)
    Log.add("loaded at " .. place())
end

task.spawn(function()
    while Gui.Parent do
        local ok, problem = pcall(updateDisplay)
        local asked, trouble = pcall(Invite.step)
        if not asked and not Invite.warned then
            Invite.warned = true
            Log.add("invite error: " .. tostring(trouble))
        end
        if not ok and not UI.warned then
            UI.warned = true
            warn("[PE TOWER] " .. tostring(problem))
            Log.add("display error: " .. tostring(problem))
        end
        Log.save()
        task.wait(0.25)
    end
end)

print("[Pixel Empire] Auto Tower V1.2 module loaded")

return {
    start = startFarm,
    stop = function(text) if running then stopFarm(text) end end,
    running = function() return running end,
    floor = function() return Info.floor end,
    -- Path finding for the Director (salvage trip): true once there.
    walk = function(x, y, arrive) return Nav.go(x, y, arrive) end,
    halt = function() releaseKeys() Nav.reset() end,
    stats = function() return Enter.runs, Run.floorsDone, Run.deaths, Info.best end,
    gui = Gui,
    main = Main,
    hide = { UI.minimize, UI.close },
}
end)()

local AfkMod = (function()
--==============================================================--
-- PIXEL EMPIRE | AFK FARM + BOSS ROUTE V1.7
-- Farms monsters at one spot in Sunken Ruins and walks the boss route when
-- enough maps have a living boss.
--
-- The server only tells the boss timers next to the NPC Leefaan in Town. So the
-- script makes a short trip there after Start, counts down by itself, and reads
-- them again every time it passes through Town.
--
-- Route out : Sunken -> waystone -> Town -> Roman Port -> Gilded Glass
--             -> Mossbound -> Duskhollow (only as far as there are bosses)
-- Route back: waystone -> Town -> Roman Port -> Outer Port -> Sunken
--
-- Auto boss OFF: for characters that are too weak for bosses. It only farms at the
-- spot, and walks back there after a death.
-- Auto boss EASY: only the bosses of Gilded Glass, Mossbound and Duskhollow; the
-- heavy ones of Sunken and Outer Port are left alone. A boss that is still alive
-- after 5 minutes of fighting is skipped and switches Auto boss to EASY by itself.
--
-- What happened is saved in farm_log.txt (the executor's workspace folder).
-- Do not run it together with the raid script: both press the walk keys.
--==============================================================--

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local VIM = game:GetService("VirtualInputManager")
local UIS = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Player = Players.LocalPlayer
local Client = Player:WaitForChild("PlayerScripts"):WaitForChild("Client")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local Me = require(Client:WaitForChild("Me"))
local Store = require(Client:WaitForChild("Store"))
local World = require(Client:WaitForChild("World"))
local Entities = require(Client:WaitForChild("Entities"))
local Net = require(Shared.Net)

--==============================================================--
-- CONFIG
--==============================================================--

local CONFIG = {
    AFK_ZONE = "RP2",
    AFK_X = 346.06,
    AFK_Y = 787,
    AFK_DRIFT = 25,            -- walk back when pushed this far from the spot
    AUTO_BOSS = true,          -- start value of the switch in the window
    EASY_ONLY = false,         -- EASY: skip the bosses of the HARD maps below
    MIN_MAPS = 3,              -- other maps that need a living boss before we leave
    KILL_MINIS = true,         -- also kill mini-bosses on the maps we visit
    NUDGE_EVERY = 240,         -- seconds between small steps while AFK

    POLL_EVERY = 30,           -- seconds between boss timer requests near the NPC
    NPC_REACH = 55,            -- close enough to the timer NPC to ask
    SEARCH_WAIT = 4,           -- wait in the middle of a map for a boss to show up
    SPAWN_WAIT = 12,           -- same, when it should spawn about now
    RECHECK = 600,             -- boss not found: look again after this many seconds
    DEATH_LIMIT = 2,           -- deaths on one map before its bosses are skipped
    DEATH_SKIP = 1200,         -- seconds to skip them
    FIGHT_STALL = 120,         -- boss loses no health for this long: skip it
    BOSS_GIVE_UP = 300,        -- boss still alive after this many seconds: skip it, Auto boss EASY

    BOSS_RANGE = 100,          -- distance kept from a boss (the game cannot aim past 185)
    BOSS_RANGE_SLACK = 10,     -- walk back once the boss is this much closer
    LOOT_TIME = 25,            -- at most this long per boss
    LOOT_PASS = 8,             -- this close to where the boss died counts as passed
    LOOT_APPEAR = 1,           -- time the drops get to appear after the kill

    MOVE_INTERVAL = 0.05,
    LOOP_TIMEOUT = 10,         -- farm loop silent for this long: restart it
    AXIS_DEADZONE = 2.5,
    CELL = 16,                 -- size of a path finding square
    BODY = 6,                  -- our radius for path finding
    STUCK_TIME = 1.5,
    DODGE_MARGIN = 10,         -- distance kept from the edge of an attack
    DODGE_LEAD = 0.25,         -- be out this many seconds before the hit (lag)
    DODGE_HORIZON = 3.2,       -- plan this many seconds ahead
    ARENA_RADIUS = 220,        -- stay this close to the middle of the fight
}

local FOUNTAIN = { x = 640, y = 630, reach = 80 } -- in Town; the game allows 92
local FARM = { "O4", "O6", "O7", "RP1", "RP2" }
local OUTWARD = { "O4", "O6", "O7" }
local HARD = { RP1 = true, RP2 = true } -- bosses EASY leaves alone
-- The maps lie in one row; neighbours are connected by a gate.
local CHAIN = { "RP2", "RP1", "RPT", "O4", "O6", "O7" }
local MAP_NAMES = {
    O4 = "Gilded Glass", O6 = "Mossbound", O7 = "Duskhollow",
    RP1 = "Outer Port", RP2 = "Sunken", RPT = "Roman Port", Town = "Town",
}

--==============================================================--
-- STATE AND LOG
--==============================================================--

-- The choices made in the window, one file per account.
local Settings = { file = "pe_afkfarm_" .. Player.UserId .. ".json" }

function Settings.load()
    pcall(function()
        if not isfile(Settings.file) then return end
        local saved = game:GetService("HttpService"):JSONDecode(readfile(Settings.file))
        if type(saved.autoBoss) == "boolean" then CONFIG.AUTO_BOSS = saved.autoBoss end
        if type(saved.easyOnly) == "boolean" then CONFIG.EASY_ONLY = saved.easyOnly end
        if tonumber(saved.minMaps) then
            CONFIG.MIN_MAPS = math.clamp(math.floor(saved.minMaps), 1, #FARM - 1)
        end
    end)
end

function Settings.save()
    pcall(function()
        writefile(Settings.file, game:GetService("HttpService"):JSONEncode({
            autoBoss = CONFIG.AUTO_BOSS, easyOnly = CONFIG.EASY_ONLY, minMaps = CONFIG.MIN_MAPS }))
    end)
end

Settings.load()

local function stoppedText()
    return CONFIG.AUTO_BOSS and "Press Start. It reads the boss timers in Town first."
        or "Press Start. It only farms at the AFK spot."
end
local running = false
local session = 0
local touring = false
local stage, status = "Stopped", stoppedText()
local heldKeys = {}
local moveToward, releaseKeys
local keyCodes = {
    W = Enum.KeyCode.W,
    A = Enum.KeyCode.A,
    S = Enum.KeyCode.S,
    D = Enum.KeyCode.D,
}
local UI = { connections = {}, minimized = false }

local Log = { lines = {}, changed = false, savedAt = 0, startedAt = os.clock() }

-- Any value as text on one line. Thai names are left out.
function Log.describe(value, depth)
    depth = depth or 0
    if type(value) == "string" then return string.format("%q", value) end
    if type(value) ~= "table" then return tostring(value) end
    if depth >= 7 then return "{...}" end
    local parts = {}
    for key, item in pairs(value) do
        if key ~= "th" then
            table.insert(parts, tostring(key) .. "=" .. Log.describe(item, depth + 1))
        end
    end
    table.sort(parts)
    return "{ " .. table.concat(parts, ", ") .. " }"
end

function Log.add(text)
    if #Log.lines >= 4000 then table.remove(Log.lines, 1) end
    table.insert(Log.lines, string.format("[%8.1f] %s", os.clock() - Log.startedAt, text))
    Log.changed = true
end

function Log.save(now)
    if not Log.changed or (not now and os.clock() - Log.savedAt < 10) then return end
    Log.changed, Log.savedAt = false, os.clock()
    pcall(writefile, "farm_log.txt", table.concat(Log.lines, "\n"))
end

local function setStatus(newStage, text)
    if newStage ~= stage then Log.add("stage: " .. newStage .. " | " .. tostring(text or "")) end
    stage, status = newStage, text or ""
end

--==============================================================--
-- PLAYER AND ENTITY DATA
--==============================================================--

-- "RP2#3" is a copy of RP2.
local function baseZone(zone)
    return string.match(tostring(zone or ""), "^[^#]+") or "UNKNOWN"
end

local function getZone()
    return baseZone(Me.zone or Store.zone)
end

local function getPosition()
    return tonumber(Me.x), tonumber(Me.y)
end

local function distanceTo(x, y)
    local px, py = getPosition()
    if not px or not py then return math.huge end
    return math.sqrt((x - px)^2 + (y - py)^2)
end

local function entityPosition(entity)
    if not entity then return nil, nil end
    local sample = entity.samples and entity.samples[#entity.samples]
    if sample then return tonumber(sample[2]), tonumber(sample[3]) end
    return tonumber(entity.x), tonumber(entity.y)
end

local function truthyFlag(v)
    return v == true or v == 1 or v == "true"
end

local function place()
    return string.format("%s (%.0f, %.0f)", tostring(Me.zone or Store.zone),
        tonumber(Me.x) or 0, tonumber(Me.y) or 0)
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


--==============================================================--
-- BOSS TIMERS
-- One slot per boss timer. The server's "bossTimer" answer is used wherever it
-- is allowed; in between (and where it is refused) the slots count on their own.
--==============================================================--

local Timer = {
    slots = {},
    byDef = {},        -- [monster id] = slot
    allowed = nil,     -- the last answer: true / false
    failed = false,    -- the NPC in Town did not give us the timers either
    reason = nil,
    updatedAt = nil,
    nextAt = 0,
    pending = false,
    rate = 0,
    npc = nil,
}

do
    local Monsters, Spawns, Roman, Board = {}, {}, {}, {}
    pcall(function() Monsters = require(Shared.Config.Monsters) end)
    pcall(function() Spawns = require(Shared.Config.Spawns) end)
    pcall(function() Roman = require(Shared.Config.RomanPort) end)
    pcall(function() Board = require(Shared.Config.BossTimer) end)
    Timer.rate = tonumber(Board.RATE) or 0
    Timer.npc = Board.NPC
    Log.add("Config.BossTimer=" .. Log.describe(Board))

    function Timer.bossName(def)
        local monster = Monsters[def]
        local name = type(monster) == "table" and monster.name
        return type(name) == "table" and name.en or tostring(def)
    end

    local function addSlot(slot, defs)
        slot.state = "unknown"
        slot.defs, slot.fallen = defs or {}, {} -- fallen[monster id] = time of death
        table.insert(Timer.slots, slot)
        for _, def in ipairs(defs or {}) do Timer.byDef[def] = slot end
    end

    -- The map files hold the arenas, the gates and the waystones.
    local function mapOf(zone)
        local ok, map = pcall(function() return require(Shared.Maps:FindFirstChild(zone)) end)
        return ok and type(map) == "table" and map or {}
    end
    for _, zone in ipairs({ "Town", "RPT", "O4", "O6" }) do -- not in our data yet
        local map = mapOf(zone)
        for _, field in ipairs({ "bounds", "waystone", "warps", "gateMarks", "markers", "arenas", "npcs" }) do
            if map[field] ~= nil then Log.add("map " .. zone .. " " .. field .. "=" .. Log.describe(map[field])) end
        end
    end

    local GROUPS = { RP1 = { "G1", "G2", "G3" }, RP2 = { "S1", "S2", "S3" } }
    for _, zone in ipairs(FARM) do
        local spawns = Spawns[zone] or {}
        local map = mapOf(zone)
        if GROUPS[zone] then
            for _, id in ipairs(GROUPS[zone]) do
                local group = (Roman.GROUPS or {})[id] or {}
                local slot = { zone = zone, id = id,
                    cooldown = tonumber(group.cd) or (zone == "RP1" and 2100 or 3000) }
                for _, arena in ipairs(map.arenas or {}) do
                    if arena.id == id then slot.x, slot.y = arena.x, arena.y end
                end
                local words = {}
                for _, def in ipairs(group.bosses or {}) do
                    table.insert(words, string.match(Timer.bossName(def), "^%S+") or "?")
                end
                slot.title = #words > 0 and table.concat(words, " + ") or "Boss group " .. id
                addSlot(slot, group.bosses)
            end
        else
            addSlot({ zone = zone, id = "boss", title = "Boss", cooldown = 1200 }, spawns.bosses)
        end
        local mini = { zone = zone, id = "mini", title = "Mini-boss", mini = true, cooldown = 900 }
        for _, area in ipairs(map.mobZones or {}) do
            if table.find(spawns.miniBosses or {}, "Roman" .. tostring(area.mob)) then
                mini.x, mini.y = area.x, area.y
            end
        end
        addSlot(mini, spawns.miniBosses)
    end
end

-- "alive", "soon" (announced), "due" (should be there, not confirmed), "waiting",
-- "missing" (skipped for now) or "unknown".
function Timer.state(slot)
    local now = os.clock()
    if slot.skipUntil and now < slot.skipUntil then return "missing" end
    if slot.state == "up" then return "alive" end
    if slot.state == "warn" then return "soon" end
    if slot.state == "ready" then return "due" end
    if slot.readyAt then return now >= slot.readyAt and "due" or "waiting" end
    return "unknown"
end

-- Is it worth walking to this boss? Unknown ones only count when the timers
-- cannot be read at all.
function Timer.isLive(slot)
    local state = Timer.state(slot)
    return state == "alive" or state == "soon" or state == "due"
        or (state == "unknown" and Timer.failed)
end

-- Are the bosses of this map hunted at all?
function Timer.wanted(zone)
    return not (CONFIG.EASY_ONLY and HARD[zone])
end

function Timer.zoneLive(zone)
    if not Timer.wanted(zone) then return false end
    for _, slot in ipairs(Timer.slots) do
        if slot.zone == zone and not slot.mini and Timer.isLive(slot) then return true end
    end
    return false
end

-- Maps with a living boss, apart from the one we farm on.
function Timer.liveMaps()
    local count = 0
    for _, zone in ipairs(FARM) do
        if zone ~= CONFIG.AFK_ZONE and Timer.zoneLive(zone) then count = count + 1 end
    end
    return count
end

-- Maps with a boss needed before we leave; EASY has fewer maps to count.
function Timer.needMaps()
    local wanted = 0
    for _, zone in ipairs(FARM) do
        if zone ~= CONFIG.AFK_ZONE and Timer.wanted(zone) then wanted = wanted + 1 end
    end
    return math.max(1, math.min(CONFIG.MIN_MAPS, wanted))
end

function Timer.killed(slot)
    slot.state, slot.hp, slot.def = "cd", nil, nil
    slot.readyAt = os.clock() + slot.cooldown
    slot.killedAt = os.clock()
    slot.skipUntil = nil
end

-- The server announced a death. A group is done when all its bosses are dead.
function Timer.fell(slot, def)
    local now = os.clock()
    slot.fallen[def] = now
    for _, other in ipairs(slot.defs) do
        local at = slot.fallen[other]
        if (slot.zone == "RP1" or slot.zone == "RP2") and not slot.mini and not (at and now - at < 600) then
            return
        end
    end
    Timer.killed(slot)
end

-- Copies of a boss stay on the map for a while after it died: not a target.
function Timer.isGone(slot, def)
    local at = slot.fallen[def]
    if not at then return false end
    return os.clock() - at < 20 or Timer.state(slot) == "waiting"
end

function Timer.fill(slot, data)
    if type(data) ~= "table" then return end
    local state = tostring(data.s)
    -- An answer sent just before the kill must not bring the boss back.
    if slot.killedAt and os.clock() - slot.killedAt < 10 and state ~= "cd" then return end
    slot.state = state
    slot.hp = tonumber(data.hp)
    slot.def = type(data.d) == "string" and data.d or nil
    slot.readyAt = state == "cd" and os.clock() + (tonumber(data.l) or 0) or nil
    if type(data.bs) == "table" then -- a group: show its healthiest boss
        for _, boss in ipairs(data.bs) do
            if type(boss) == "table" and not boss.x and tonumber(boss.hp) then
                slot.hp = math.max(slot.hp or 0, tonumber(boss.hp))
            end
        end
    end
end

-- Rows: { z = zone, b = boss, m = mini-boss, g = { group, ... } }
-- Returns how many of our maps were in the answer.
function Timer.read(rows)
    local found = 0
    for _, row in ipairs(rows) do
        local zone = type(row) == "table" and baseZone(row.z)
        local slots = {}
        for _, slot in ipairs(Timer.slots) do
            if slot.zone == zone then table.insert(slots, slot) end
        end
        if #slots > 0 then
            found = found + 1
            if type(row.g) == "table" then
                for index, group in ipairs(row.g) do
                    local slot = slots[index]
                    local first = type(group.bs) == "table" and group.bs[1]
                    if type(first) == "table" and Timer.byDef[first.d] then slot = Timer.byDef[first.d] end
                    if slot and not slot.mini then Timer.fill(slot, group) end
                end
            end
            for _, slot in ipairs(slots) do
                if slot.mini then
                    Timer.fill(slot, row.m)
                elseif slot.id == "boss" then
                    Timer.fill(slot, row.b)
                end
            end
        end
    end
    return found
end

function Timer.nearNpc()
    for _, npc in pairs(World.map and World.map.npcs or {}) do
        if type(npc) == "table" and npc.id == Timer.npc and tonumber(npc.x) and tonumber(npc.y)
            and distanceTo(npc.x, npc.y) <= CONFIG.NPC_REACH then
            return true
        end
    end
    return false
end

-- Asks in its own thread. The game's own boss timer panel sends the same request.
function Timer.ask(force)
    local now = os.clock()
    if Timer.pending or (now < Timer.nextAt and not force) or not Timer.nearNpc() then return end
    if Timer.askedAt and now - Timer.askedAt < Timer.rate + 0.5 then return end
    Timer.pending, Timer.askedAt = true, now
    task.spawn(function()
        local from = place()
        local ok, accepted, answer = pcall(Store.request, "bossTimer")
        local rows = ok and accepted and type(answer) == "table" and answer.rows
        local allowed = type(rows) == "table"
        local problem
        if allowed then
            local read, count = pcall(Timer.read, rows)
            Timer.updatedAt = os.clock()
            if not read then
                problem = tostring(count)
            elseif count < #FARM then
                problem = string.format("only %d of %d maps in the answer", count, #FARM)
            end
        elseif ok then
            problem = type(answer) == "string" and answer or "no data"
        else
            problem = tostring(accepted)
        end
        if allowed ~= Timer.allowed or problem ~= Timer.reason then
            Log.add(string.format("bossTimer at %s: %s, %s, %s", from, tostring(allowed),
                tostring(problem), Log.describe(answer)))
        end
        Timer.reason, Timer.allowed = problem, allowed
        if allowed then Timer.failed = false end
        Timer.nextAt = os.clock() + math.max(CONFIG.POLL_EVERY, Timer.rate + 1)
        Timer.pending = false
    end)
end

--==============================================================--
-- DODGE
-- Taken from the raid script. Boss attacks arrive on the "Combat" remote as a list of events:
--   t = "tele"                      red warning (circle, cone, line, ring)
--   t = "wave", "rring", "storm"... moving attacks
-- Every attack becomes a hazard: a shape and the time span in which it hurts.
-- The planner then picks the walk that stays out of all of them and ends
-- closest to the boss.
--==============================================================--

local Dodge = {
    hazards = {},
    known = {},        -- event kinds already printed
    freeCache = {},
    active = false,
    enabled = false,   -- only during a boss fight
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

-- Prints each event kind once, so missing attacks can be found in the console.
function Dodge.logKind(e, handled)
    local kind = tostring(e.t) .. (type(e.k) == "string" and ("/" .. e.k) or "")
        .. (e.shape and ("/" .. tostring(e.shape)) or "")
    local roman = e.t == "rbs"
    if roman then kind = kind .. "/" .. tostring(e.s) end
    if Dodge.known[kind] then return end
    Dodge.known[kind] = true
    if roman then
        Log.add("attack: ignores " .. kind .. ": " .. string.sub(Log.describe(e), 1, 1500))
        return
    end
    local fields = {}
    for key, value in pairs(e) do
        table.insert(fields, tostring(key) .. "=" .. (type(value) == "table" and "{...}" or tostring(value)))
    end
    table.sort(fields)
    Log.add(string.format("attack: %s %s: %s", handled and "dodges" or "ignores",
        kind, table.concat(fields, " ")))
end

function Dodge.onEvent(e)
    if e.t == "b21set" or Dodge.isPlayer(e.m or e.o) then return end
    local handler = Dodge.byType[e.t]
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
    Dodge.logKind(e, handler ~= nil)
    Dodge.kind = type(e.k) == "string" and e.k or tostring(e.shape or e.t)
    if handler then handler(e) end
end

pcall(function()
    table.insert(UI.connections, Net.event("Combat").OnClientEvent:Connect(function(events)
        if type(events) ~= "table" or not Dodge.enabled then return end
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
        if type(data) ~= "table" or not Dodge.enabled or not tonumber(data.x) or not tonumber(data.y) then return end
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
    Log.add(string.format("far: %s, %.0f from the middle, attacks: %s", reason,
        outside + CONFIG.ARENA_RADIUS, #names > 0 and table.concat(names, ", ") or "none"))
end

-- Cost of walking `walk` seconds in a direction and then standing still.
function Dodge.cost(samples, px, py, direction, walk, speed, free, dash, goal, hold, limit)
    local cost = walk * 2
    for _, sample in ipairs(samples) do
        local moved = speed * math.min(sample.t, walk)
        if dash then moved = moved + 42 * math.min(sample.t / 0.18, 1) end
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
    local moved = math.min(speed * walk + (dash and 42 or 0), free)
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
    local best = Dodge.cost(samples, px, py, Dodge.directions[1], 0, speed, 0, false, goal, hold, math.huge)
    local bestDirection = 0
    local lastCost = math.huge
    for index, direction in ipairs(Dodge.directions) do
        -- The last direction is compared below with a small tolerance.
        local tolerance = index == Dodge.lastDirection and 6 or 0
        for _, walk in ipairs(Dodge.walkTimes) do
            local cost = Dodge.cost(samples, px, py, direction, walk, speed, free[index],
                false, goal, hold, best + tolerance)
            if index == Dodge.lastDirection then lastCost = math.min(lastCost, cost) end
            if cost < best then best, bestDirection = cost, index end
        end
    end
    -- Keep the last direction when it is about as good as another one (avoids
    -- jitter). Never when standing still is best, or we would run on forever.
    if bestDirection ~= 0 and lastCost < best + 6 then
        best, bestDirection = lastCost, Dodge.lastDirection
    end

    -- Walking is not enough: use the game's own dodge roll when the hit is close.
    local dash = false
    if best >= 400 and samples[1].t <= 0.6 and os.clock() >= (tonumber(Me.dodgeReady) or 0) then
        for index, direction in ipairs(Dodge.directions) do
            for _, walk in ipairs(Dodge.walkTimes) do
                local cost = Dodge.cost(samples, px, py, direction, walk, speed, free[index],
                    true, goal, hold, best)
                if cost < best then best, bestDirection, dash = cost, index, true end
            end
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
    if dash then
        task.wait() -- the roll follows the keys held this frame
        -- In its own thread: called directly, the game's function could take the
        -- raid loop down with it while the walk keys were still held.
        task.spawn(function() pcall(Me.dodge) end)
    end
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
    local distance = distanceTo(boss.x, boss.y)
    -- Start at `keep`, stop just short of the full range, so we do not jitter.
    if distance >= (Dodge.backing and range - 5 or boss.keep) then
        Dodge.backing = false
        return false
    end

    local free = Dodge.freeDistances(px, py, Dodge.speed() * 3 + 45)
    local best, bestDirection
    -- Only as far as needed: a longer step would make circling look better than
    -- walking straight back.
    local need = math.clamp(range - distance, 15, 40)
    for index, direction in ipairs(Dodge.directions) do
        local walk = math.min(free[index], need)
        if walk >= 15 then
            local x, y = px + direction[1] * walk, py + direction[2] * walk
            local after = math.sqrt((x - boss.x)^2 + (y - boss.y)^2)
            if after > distance + 2 then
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

--==============================================================--
-- PATH FINDING
-- A* over the game's own collision map. The path only uses the eight directions
-- WASD can produce, so we really follow it.
--==============================================================--

local Nav = { path = nil, index = 1, cells = {}, cellsOf = nil }

function Nav.reset()
    Nav.path, Nav.goalX, Nav.goalY = nil, nil, nil
    Nav.lastX, Nav.lastY, Nav.movedAt = nil, nil, os.clock()
    Nav.endPath = nil
end

-- Would we stand in a wall in the middle of this square?
function Nav.blocked(cx, cy)
    local map, col = World.map, World.col
    if Nav.cellsOf ~= col then Nav.cells, Nav.cellsOf = {}, col end
    local key = cx * 4096 + cy
    local known = Nav.cells[key]
    if known ~= nil then return known end
    local x, y = (cx + 0.5) * CONFIG.CELL, (cy + 0.5) * CONFIG.CELL
    local blocked = cx < 0 or cy < 0 or x > (map.w or 1536) or y > (map.h or 1536)
    local bounds = map.bounds
    if not blocked and type(bounds) == "table" and tonumber(bounds[4]) then
        blocked = x < bounds[1] or y < bounds[2] or x > bounds[3] or y > bounds[4]
    end
    if not blocked then
        local ok, rx, ry = pcall(col.resolve, col, x, y, CONFIG.BODY)
        blocked = ok and math.abs(rx - x) + math.abs(ry - y) > 1
    end
    Nav.cells[key] = blocked
    return blocked
end

-- The free square nearest to a point.
function Nav.freeCell(x, y)
    local cx, cy = math.floor(x / CONFIG.CELL), math.floor(y / CONFIG.CELL)
    for ring = 0, 8 do
        local bestX, bestY, bestDistance
        for ox = -ring, ring do
            for oy = -ring, ring do
                if math.max(math.abs(ox), math.abs(oy)) == ring and not Nav.blocked(cx + ox, cy + oy) then
                    local distance = ((cx + ox + 0.5) * CONFIG.CELL - x)^2
                        + ((cy + oy + 0.5) * CONFIG.CELL - y)^2
                    if not bestDistance or distance < bestDistance then
                        bestX, bestY, bestDistance = cx + ox, cy + oy, distance
                    end
                end
            end
        end
        if bestX then return bestX, bestY end
    end
    return nil
end

-- Returns the corners of the shortest path, or nil.
function Nav.find(fromX, fromY, toX, toY)
    if not World.map or not World.col then return nil end
    local sx, sy = Nav.freeCell(fromX, fromY)
    local gx, gy = Nav.freeCell(toX, toY)
    if not sx or not gx then return nil end

    local heap, size = {}, 0 -- smallest estimate first: { estimate, cx, cy, cost }
    local function push(entry)
        size = size + 1
        local at = size
        while at > 1 do
            local above = at // 2
            if heap[above][1] <= entry[1] then break end
            heap[at] = heap[above]
            at = above
        end
        heap[at] = entry
    end
    local function pop()
        local top, last = heap[1], heap[size]
        heap[size] = nil
        size = size - 1
        if size > 0 then
            local at = 1
            while at * 2 <= size do
                local child = at * 2
                if child < size and heap[child + 1][1] < heap[child][1] then child = child + 1 end
                if heap[child][1] >= last[1] then break end
                heap[at] = heap[child]
                at = child
            end
            heap[at] = last
        end
        return top
    end
    local function estimate(cx, cy)
        local dx, dy = math.abs(cx - gx), math.abs(cy - gy)
        return math.max(dx, dy) + 0.4142 * math.min(dx, dy)
    end

    local startKey, goalKey = sx * 4096 + sy, gx * 4096 + gy
    local costs, parents, closed = { [startKey] = 0 }, {}, {}
    push({ estimate(sx, sy), sx, sy, 0 })
    local visited = 0
    while size > 0 do
        local node = pop()
        local cx, cy = node[2], node[3]
        local key = cx * 4096 + cy
        if key == goalKey then break end
        if not closed[key] then
            closed[key] = true
            visited = visited + 1
            if visited > 30000 then return nil end
            if visited % 1500 == 0 then task.wait() end
            for ox = -1, 1 do
                for oy = -1, 1 do
                    local nx, ny = cx + ox, cy + oy
                    if (ox ~= 0 or oy ~= 0) and not Nav.blocked(nx, ny)
                        -- Diagonal steps may not cut a corner.
                        and (ox == 0 or oy == 0 or not (Nav.blocked(nx, cy) or Nav.blocked(cx, ny))) then
                        local nextKey = nx * 4096 + ny
                        local nextCost = node[4] + ((ox ~= 0 and oy ~= 0) and 1.4142 or 1)
                        if not closed[nextKey] and nextCost < (costs[nextKey] or math.huge) then
                            costs[nextKey], parents[nextKey] = nextCost, key
                            push({ nextCost + estimate(nx, ny), nx, ny, nextCost })
                        end
                    end
                end
            end
        end
    end
    if goalKey ~= startKey and not parents[goalKey] then return nil end

    local cells, key = {}, goalKey -- from the goal back to the start
    while key do
        table.insert(cells, { key // 4096, key % 4096 })
        key = parents[key]
    end
    local corners = {}
    for index = #cells, 1, -1 do
        local before, cell, after = cells[index + 1], cells[index], cells[index - 1]
        if not before or not after or before[1] + after[1] ~= 2 * cell[1]
            or before[2] + after[2] ~= 2 * cell[2] then
            table.insert(corners, { (cell[1] + 0.5) * CONFIG.CELL, (cell[2] + 0.5) * CONFIG.CELL })
        end
    end
    return corners
end

-- One step towards a point. Returns true once we are `arrive` away from it, or
-- as close as the walls allow.
function Nav.go(x, y, arrive)
    local now = os.clock()
    local px, py = getPosition()
    if not px or not py or World.loading then
        releaseKeys()
        return false
    end
    if now - (Nav.calledAt or 0) > 0.5 then Nav.lastX = nil end -- we stood still on purpose
    Nav.calledAt = now
    if distanceTo(x, y) <= arrive then
        Nav.lastX = nil
        releaseKeys()
        return true
    end

    local zone = getZone()
    local moved = Nav.goalX ~= nil and (x - Nav.goalX)^2 + (y - Nav.goalY)^2 > 32^2
    if Nav.goalX == nil or Nav.zone ~= zone or Nav.again or (moved and now - Nav.foundAt > 0.6) then
        Nav.zone, Nav.goalX, Nav.goalY, Nav.foundAt, Nav.again = zone, x, y, now, nil
        Nav.path, Nav.index, Nav.endPath = Nav.find(px, py, x, y), 1, nil
        if not Nav.path then
            Log.add(string.format("no path from %s to (%.0f, %.0f), walking straight", place(), x, y))
        end
        px, py = getPosition()
    end

    -- Held up by something that is not on the collision map: step aside, look again.
    if not Nav.lastX or (px - Nav.lastX)^2 + (py - Nav.lastY)^2 >= 9 then
        Nav.lastX, Nav.lastY, Nav.movedAt = px, py, now
    elseif now - Nav.movedAt >= CONFIG.STUCK_TIME then
        Nav.side = (Nav.side or 0) + 1
        Nav.sideUntil = now + 0.5
        Nav.lastX, Nav.again = nil, true
    end
    if now < (Nav.sideUntil or 0) then
        local angle = (Nav.side or 0) * 2.4
        moveToward(math.cos(angle) * 100, math.sin(angle) * 100)
        return false
    end

    local path = Nav.path
    if not path then
        moveToward(x - px, y - py)
        return false
    end
    while path[Nav.index] and (path[Nav.index][1] - px)^2 + (path[Nav.index][2] - py)^2 <= 81 do
        Nav.index = Nav.index + 1
    end
    local point = path[Nav.index]
    if point then
        Nav.endPath = nil
        moveToward(point[1] - px, point[2] - py)
        return false
    end
    -- End of the path: the last bit is a straight line, unless a wall stops us.
    local last = path[#path]
    if (last[1] - px)^2 + (last[2] - py)^2 > 50^2 then -- pushed away in the meantime
        Nav.again = true
        return false
    end
    if Nav.endPath ~= path then Nav.endPath, Nav.endAt = path, now end
    if now - Nav.endAt > 1 then
        Nav.lastX = nil
        releaseKeys()
        return true
    end
    moveToward(x - px, y - py)
    return false
end

--==============================================================--
-- TRAVEL
--==============================================================--

local Travel = { requestAt = 0, refused = 0 }

function Travel.portOpen()
    return Player:GetAttribute("RpOpen") == true
end

-- A request that moves us to another map, at most once per 2.5 seconds.
function Travel.request(name)
    if os.clock() - Travel.requestAt < 2.5 then return end
    Travel.requestAt = os.clock()
    local from = place()
    local ok, accepted, answer = pcall(Store.request, name)
    Log.add(string.format("%s at %s: %s %s", name, from, tostring(ok and accepted),
        Log.describe(ok and answer or accepted)))
    if not (ok and accepted) then
        Travel.refused = Travel.refused + 1
        setStatus(stage, "Warp refused (" .. tostring(ok and answer or accepted) .. "). Trying again.")
    end
end

-- Where the gate to a neighbouring map is.
function Travel.gate(to)
    local map = World.map
    for _, list in ipairs({ map.warps or {}, map.gateMarks or {} }) do
        for _, gate in pairs(list) do
            if type(gate) == "table" and gate.to == to and tonumber(gate.x) and tonumber(gate.y) then
                local x, y, bounds = gate.x, gate.y, map.bounds
                if type(bounds) == "table" and tonumber(bounds[4]) then
                    x = math.clamp(x, bounds[1] + 5, bounds[3] - 5)
                    y = math.clamp(y, bounds[2] + 5, bounds[4] - 5)
                end
                return x, y
            end
        end
    end
    return nil
end

function Travel.walk(to)
    local x, y = Travel.gate(to)
    local name = MAP_NAMES[to] or to
    if not x then
        releaseKeys()
        setStatus("No gate found", "This map has no gate to " .. name .. ". See farm_log.txt.")
        if Travel.missing ~= to then
            Travel.missing = to
            Log.add("no gate to " .. to .. " at " .. place() .. " warps=" .. Log.describe(World.map.warps)
                .. " gateMarks=" .. Log.describe(World.map.gateMarks))
        end
        return
    end
    if not Nav.go(x, y, 5) then
        setStatus(stage, string.format("Walking to the gate to %s, %.0f away.", name, distanceTo(x, y)))
        return
    end
    Travel.gateAt = Travel.gateAt or os.clock()
    setStatus(stage, "At the gate to " .. name .. ".")
    if os.clock() - Travel.gateAt > 4 then -- step off the gate and walk in again
        Travel.gateAt = nil
        Log.add("gate to " .. to .. " did not react at " .. place())
        local px, py = getPosition()
        moveToward((World.map.w or 1536) / 2 - px, (World.map.h or 1536) / 2 - py)
        task.wait(0.8)
        Nav.reset()
    end
end

-- The waystone takes us to Town.
function Travel.waystone()
    local stone = World.map.waystone
    if type(stone) ~= "table" then
        releaseKeys()
        setStatus("Cannot travel from here", "Go to Town or to a map of the route first.")
        return
    end
    setStatus(stage, "Walking to the waystone.")
    if Nav.go(stone[1], stone[2], 32) then Travel.request("waystoneTown") end
end

-- In Town: visit the timer NPC, once per visit. Returns true while busy.
function Travel.askNpc()
    if Travel.npcDone then return false end
    for _, npc in pairs(World.map.npcs or {}) do
        if type(npc) == "table" and npc.id == Timer.npc and tonumber(npc.x) and tonumber(npc.y) then
            setStatus("Reading the boss timers", "Walking to Leefaan in Town.")
            if Nav.go(npc.x, npc.y, 34) then
                Travel.npcAt = Travel.npcAt or os.clock()
                setStatus(stage, "Asking Leefaan.")
                local read = Timer.updatedAt ~= nil and Timer.updatedAt >= Travel.npcAt
                if read then
                    Travel.npcDone = true
                elseif os.clock() - Travel.npcAt > Timer.rate * 2 + 8 then
                    Travel.npcDone = true
                    Timer.failed = Timer.updatedAt == nil
                    Log.add("the boss timers could not be read: " .. tostring(Timer.reason))
                else
                    Timer.ask(true)
                end
            end
            return true
        end
    end
    Travel.npcDone = true
    Timer.failed = Timer.updatedAt == nil
    Log.add("timer NPC " .. tostring(Timer.npc) .. " not found in Town")
    return false
end

-- One step towards a map. Returns true when we are there.
function Travel.to(target)
    local zone = getZone()
    if zone == target then return true end
    setStatus("Going to " .. (MAP_NAMES[target] or target), status)

    if zone == "Town" then
        -- The fountain leads to the Roman Port, or back to the last waystone.
        local back = Player:GetAttribute("WsReturn")
        local direct = type(back) == "string" and baseZone(back) == target and Travel.refused < 3
        if not direct and not Travel.portOpen() then
            releaseKeys()
            setStatus("Cannot travel", "Make an offering at the Roman Port fountain first. It opens the free warp.")
            return false
        end
        setStatus(stage, "Walking to the fountain in Town.")
        if Nav.go(FOUNTAIN.x, FOUNTAIN.y, FOUNTAIN.reach) then
            Travel.request(direct and "wsReturn" or "rpGo")
        end
        return false
    end

    local from, to = table.find(CHAIN, zone), table.find(CHAIN, target)
    if not from then
        Travel.waystone()
        return false
    end
    -- Through Town when that is shorter: from Sunken to the north, and from the
    -- last two maps back to the Roman side.
    local shortcut = (zone == "RP2" and to >= 3) or (from >= 5 and to <= 3)
    if shortcut and Travel.portOpen() then
        Travel.waystone()
    else
        Travel.walk(CHAIN[from + (to > from and 1 or -1)])
    end
    return false
end

--==============================================================--
-- BOSS HUNT
--==============================================================--

local Hunt = {
    dead = {},         -- [entity id] = true
    deaths = {},       -- [zone] = how often we died there on this tour
    spots = {},        -- where bosses died and we still have to pass: { x, y, at }
    kills = 0,
    target = nil,
    fightSince = {},   -- [entity id] = when we started fighting it
}

-- The boss takes too long: skip it, and from now on only hunt the easy maps.
function Hunt.giveUp(target)
    Log.add(string.format("%s still alive after %d s: skipped, auto boss EASY "
        .. "(only Gilded Glass, Mossbound, Duskhollow)", target.name, CONFIG.BOSS_GIVE_UP))
    Hunt.avoid(target.slot, "still alive after " .. CONFIG.BOSS_GIVE_UP .. " s")
    Hunt.dead[target.key] = true
    Hunt.reset()
    Nav.reset()
    Dodge.clear()
    Dodge.enabled = false
    releaseKeys()
    if not CONFIG.EASY_ONLY then
        CONFIG.EASY_ONLY = true
        Settings.save()
        if UI.showAutoBoss then pcall(UI.showAutoBoss) end
    end
end

function Hunt.reset()
    Hunt.target, Hunt.waitAt, Hunt.lootUntil = nil, nil, nil
    Hunt.spots = {}
end

-- The boss we are fighting, or else the nearest one we can see.
function Hunt.find()
    local best, bestDistance
    for id, entity in pairs(Entities.views or {}) do
        local key = tostring(id)
        local slot = type(entity) == "table" and Timer.byDef[entity.def or ""]
        if type(entity) == "table" and entity.kind == "monster" and not Hunt.dead[key]
            and (slot or truthyFlag(entity.boss) or truthyFlag(entity.mini)) then
            local mini = truthyFlag(entity.mini) or (slot and slot.mini)
            local avoid = slot and slot.avoidUntil and os.clock() < slot.avoidUntil
            local x, y = entityPosition(entity)
            local gone = slot and Timer.isGone(slot, entity.def)
            local hard = not mini and not Timer.wanted(slot and slot.zone or getZone())
            if x and y and not avoid and not gone and not hard and (CONFIG.KILL_MINIS or not mini) then
                local distance = distanceTo(x, y)
                if Hunt.target and Hunt.target.key == key then distance = -1 end
                if not best or distance < bestDistance then
                    best, bestDistance = { key = key, entity = entity, slot = slot or nil, x = x, y = y,
                        name = Timer.bossName(entity.def) }, distance
                end
            end
        end
    end
    return best
end

function Hunt.avoid(slot, why)
    if not slot then return end
    slot.avoidUntil = os.clock() + CONFIG.DEATH_SKIP
    slot.skipUntil = slot.avoidUntil
    Log.add("skipping " .. slot.zone .. " " .. slot.title .. ": " .. why)
end

-- One step of passing the places where bosses died, each once. The game picks up
-- the drops by itself. Returns true when done.
function Hunt.loot()
    local now = os.clock()
    if now >= Hunt.lootUntil then return true end
    local best, bestDistance
    for index, spot in ipairs(Hunt.spots) do
        local distance = distanceTo(spot.x, spot.y)
        if not best or distance < bestDistance then best, bestDistance = index, distance end
    end
    if not best then return true end
    local spot = Hunt.spots[best]
    -- Also true when a wall keeps us from getting closer.
    if Nav.go(spot.x, spot.y, CONFIG.LOOT_PASS) and now - spot.at >= CONFIG.LOOT_APPEAR then
        table.remove(Hunt.spots, best)
        Nav.reset()
    end
    return #Hunt.spots == 0
end

function Hunt.fight(target)
    local now = os.clock()
    if not Hunt.target or Hunt.target.key ~= target.key then
        Log.add(string.format("fighting %s at (%.0f, %.0f) on %s", target.name, target.x, target.y, getZone()))
        Hunt.low, Hunt.lowAt = math.huge, now
        local slot = target.slot
        Hunt.center = slot and slot.x and { x = slot.x, y = slot.y } or { x = target.x, y = target.y }
        Nav.reset()
    end
    Hunt.target, Hunt.seenAt = target, now
    Hunt.fightSince[target.key] = Hunt.fightSince[target.key] or now
    if now - Hunt.fightSince[target.key] > CONFIG.BOSS_GIVE_UP then
        Hunt.giveUp(target)
        return
    end
    Dodge.enabled = true
    local health = tonumber(target.entity.hpFrac) or 1
    if health < Hunt.low - 0.001 then Hunt.low, Hunt.lowAt = health, now end
    if now - Hunt.lowAt > CONFIG.FIGHT_STALL then
        Hunt.avoid(target.slot, "it lost no health for " .. CONFIG.FIGHT_STALL .. " s")
        Hunt.dead[target.key] = true
        Hunt.target = nil
        return
    end

    local distance = distanceTo(target.x, target.y)
    setStatus("Boss fight", string.format("%s, %.1f%% health, %.0f away.", target.name, health * 100, distance))
    local goal = { x = target.x, y = target.y, center = Hunt.center,
        keep = CONFIG.BOSS_RANGE - CONFIG.BOSS_RANGE_SLACK }
    if Dodge.step(goal, CONFIG.BOSS_RANGE)
        or Dodge.backOff(goal, CONFIG.BOSS_RANGE, Hunt.center) then
        Nav.reset()
    elseif distance <= CONFIG.BOSS_RANGE then
        releaseKeys()
    else
        Nav.go(target.x, target.y, CONFIG.BOSS_RANGE - 5)
    end
end

function Hunt.finished(target)
    Log.add("killed " .. target.name .. " on " .. getZone())
    Hunt.kills = Hunt.kills + 1
    Hunt.target = nil
    Hunt.killedAt = os.clock()
    table.insert(Hunt.spots, { x = target.x, y = target.y, at = Hunt.killedAt })
    Hunt.lootUntil = Hunt.killedAt + CONFIG.LOOT_TIME
    Dodge.clear()
    Nav.reset()
    Timer.nextAt = math.min(Timer.nextAt, os.clock() + 10)
end

-- One step of clearing this map. Returns true while there is something to do.
function Hunt.step(zone)
    local now = os.clock()
    local old = Hunt.target
    if old and (Hunt.dead[old.key] or (old.slot and Timer.isGone(old.slot, old.entity.def))) then
        Hunt.finished(old)
    end

    local target = Hunt.find()
    if target and not (Hunt.lootUntil and distanceTo(target.x, target.y) > 300) then
        Hunt.fight(target)
        return true
    end
    if Hunt.target then -- out of sight: wait a moment, then search again
        releaseKeys()
        if now - Hunt.seenAt < 3 then return true end
        Log.add("lost sight of " .. Hunt.target.name)
        Hunt.target = nil
    end
    Dodge.enabled = false
    if Hunt.lootUntil then
        setStatus("Collecting loot", "Passing the place where the boss died.")
        if Hunt.loot() then
            Log.add(string.format("loot done after %.1f s", now - Hunt.killedAt))
            Hunt.lootUntil, Hunt.spots = nil, {}
            Nav.reset()
        end
        return true
    end

    -- Bosses are visible from far away (seen at 826). From the farm spot we see
    -- every arena of Sunken Ruins, and from the middle of a map all of it.
    if zone == CONFIG.AFK_ZONE or not Timer.zoneLive(zone) then return false end
    setStatus("Looking for the boss", MAP_NAMES[zone] .. ", going to the middle of the map.")
    if not Nav.go((World.map.w or 1536) / 2, (World.map.h or 1536) / 2, 110) then
        Hunt.waitAt = nil
        return true
    end
    Hunt.waitAt = Hunt.waitAt or now
    local patience = CONFIG.SEARCH_WAIT
    for _, slot in ipairs(Timer.slots) do
        local state = slot.zone == zone and not slot.mini and Timer.state(slot)
        if state == "soon" or state == "due" then patience = CONFIG.SPAWN_WAIT end
    end
    if now - Hunt.waitAt < patience then return true end
    Hunt.waitAt = nil
    for _, slot in ipairs(Timer.slots) do
        if slot.zone == zone and not slot.mini and Timer.isLive(slot) then
            slot.skipUntil = now + CONFIG.RECHECK
            Log.add("not found: " .. zone .. " " .. slot.title)
        end
    end
    return false
end

pcall(function()
    table.insert(UI.connections, Net.event("EntityEvent").OnClientEvent:Connect(function(data)
        if type(data) == "table" and data.t == "die" and data.id ~= nil then
            Hunt.dead[tostring(data.id)] = true
        end
    end))
    -- An id that appears again is a new monster.
    table.insert(UI.connections, Net.event("EntitySpawn").OnClientEvent:Connect(function(data)
        if type(data) ~= "table" then return end
        if data.id ~= nil then Hunt.dead[tostring(data.id)] = nil end
        for _, entity in pairs(data) do
            if type(entity) == "table" and entity.id ~= nil then Hunt.dead[tostring(entity.id)] = nil end
        end
    end))
end)

pcall(function()
    table.insert(UI.connections, Net.event("Boss").OnClientEvent:Connect(function(data)
        if type(data) ~= "table" then return end
        Log.add("boss event at " .. place() .. ": " .. Log.describe(data))
        local slot = Timer.byDef[data.def or ""]
        if slot and data.t == "dead" then
            Timer.fell(slot, data.def)
        elseif slot and (data.t == "warn" or data.t == "spawn") then
            slot.fallen[data.def] = nil
            slot.state = data.t == "warn" and "warn" or "up"
            slot.readyAt, slot.killedAt = nil, nil
            if not (slot.avoidUntil and os.clock() < slot.avoidUntil) then slot.skipUntil = nil end
        end
    end))
end)

--==============================================================--
-- FARM LOOP
--==============================================================--

-- The next map of the tour, or nil when the tour is over.
local function nextStop(zone)
    -- Never turn around for a map we already passed.
    local passed = table.find(OUTWARD, zone) or 0
    for index, candidate in ipairs(OUTWARD) do
        if index > passed and Timer.zoneLive(candidate) then return candidate end
    end
    -- Outer Port lies on the way home, so it only needs a trip when nothing else does.
    if zone == CONFIG.AFK_ZONE and Timer.zoneLive("RP1") then return "RP1" end
    return nil
end

local function onDeath()
    local zone = getZone()
    local fighting = Hunt.target and Hunt.target.slot
    Hunt.deaths[zone] = (Hunt.deaths[zone] or 0) + 1
    Log.add("died at " .. place() .. ", death " .. Hunt.deaths[zone] .. " on this map")
    if not CONFIG.AUTO_BOSS or Hunt.deaths[zone] < CONFIG.DEATH_LIMIT then return end
    Hunt.deaths[zone] = 0
    for _, slot in ipairs(Timer.slots) do
        if slot.zone == zone and not slot.mini and (slot == fighting or Timer.isLive(slot)) then
            Hunt.avoid(slot, "died here too often")
        end
    end
end

local function step()
    if Me.dead then
        releaseKeys()
        Dodge.clear()
        if not Hunt.wasDead then
            Hunt.wasDead = true
            onDeath()
        end
        setStatus("You died", "Waiting to respawn.")
        task.wait(0.5)
        return
    end
    if Hunt.wasDead then
        Hunt.wasDead, Hunt.atSpot = false, false
        Hunt.reset()
        Nav.reset()
    end
    if World.loading or not World.map then
        releaseKeys()
        task.wait(0.2)
        return
    end

    local zone = getZone()
    if zone ~= Hunt.zone then
        Log.add("now at " .. place() .. " WsReturn=" .. tostring(Player:GetAttribute("WsReturn")))
        Hunt.zone, Hunt.atSpot = zone, false
        Hunt.reset()
        Nav.reset()
        Dodge.clear()
        Dodge.enabled = false
        Travel.gateAt, Travel.npcAt, Travel.npcDone, Travel.refused = nil, nil, nil, 0
    end

    if not CONFIG.AUTO_BOSS then
        touring = false
        if Hunt.target or Hunt.lootUntil then -- switched off during a fight
            Hunt.reset()
            Nav.reset()
            Dodge.clear()
        end
    elseif table.find(FARM, zone) and Hunt.step(zone) then
        Hunt.atSpot = false
        return
    end
    Dodge.enabled = false

    if not CONFIG.AUTO_BOSS then
        -- No boss timers needed: straight to the farm spot.
    elseif zone == "Town" then
        if Travel.askNpc() then return end
        -- Fresh timers: is the tour still worth it?
        if touring and Timer.liveMaps() < Timer.needMaps() then
            Log.add("tour cancelled, maps with a boss: " .. Timer.liveMaps())
            touring = false
        end
    elseif Timer.updatedAt == nil and not Timer.failed and zone ~= "RPT"
        and type(World.map.waystone) == "table" then
        setStatus("Going to Town", "The boss timers can only be read there.")
        Travel.waystone()
        return
    end

    if CONFIG.AUTO_BOSS and not touring and (zone == CONFIG.AFK_ZONE or zone == "Town") and Timer.liveMaps() >= Timer.needMaps() then
        touring = true
        Hunt.deaths = {}
        Log.add("tour started, maps with a boss: " .. Timer.liveMaps())
    end
    if touring then
        local stop = nextStop(zone)
        if stop then
            Travel.to(stop)
            return
        end
        touring = false
        Log.add("tour finished, going home")
    end

    if not Travel.to(CONFIG.AFK_ZONE) then return end
    local distance = distanceTo(CONFIG.AFK_X, CONFIG.AFK_Y)
    if Hunt.atSpot and distance > CONFIG.AFK_DRIFT then
        Hunt.atSpot = false
        Nav.reset()
    end
    if not Hunt.atSpot then
        setStatus("Going to the AFK spot", string.format("%.0f away.", distance))
        Hunt.atSpot = Nav.go(CONFIG.AFK_X, CONFIG.AFK_Y, 8)
        Hunt.nudgeAt = os.clock()
        return
    end
    releaseKeys()
    setStatus("AFK farming", CONFIG.AUTO_BOSS
        and string.format("%s%d other maps have a boss. Leaving at %d.",
            CONFIG.EASY_ONLY and "EASY: " or "", Timer.liveMaps(), Timer.needMaps())
        or string.format("Auto boss is off. Deaths so far: %d.", Hunt.deaths[zone] or 0))
    if os.clock() - Hunt.nudgeAt >= CONFIG.NUDGE_EVERY then
        Hunt.nudgeAt = os.clock()
        moveToward(100, 0)
        task.wait(0.12)
        moveToward(-100, 0)
        task.wait(0.12)
        releaseKeys()
    end
    task.wait(0.15)
end

local function stopFarm()
    running, touring = false, false
    session = session + 1
    Dodge.enabled = false
    Dodge.clear()
    releaseKeys()
    setStatus("Stopped", stoppedText())
end

local function startFarm()
    if running then return end
    if Hooks.claim then Hooks.claim("afk") end
    session = session + 1
    local mySession = session
    running, touring = true, false
    Hunt.zone, Hunt.atSpot, Hunt.deaths, Hunt.wasDead = nil, false, {}, false
    Hunt.fightSince = {}
    Hunt.reset()
    Nav.reset()
    Log.add("start at " .. place())

    -- Runs the steps and restarts them when they crash or hang.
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
                    task.wait(CONFIG.MOVE_INTERVAL)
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
                Nav.reset()
                Log.add("ERROR, loop restarted: " .. (problem or "no response"))
                warn("[PE FARM] loop restarted: " .. (problem or "no response"))
                task.wait(0.5)
            end
        end
        if session == mySession or not running then forceReleaseKeys() end
    end)
end

--==============================================================--
-- WINDOW
--==============================================================--

pcall(function()
    local old = CoreGui:FindFirstChild("PE_AfkFarm")
    if old then old:Destroy() end
end)

local ROW_HEIGHT = 19
local TIMER_HEIGHT = 30 + #Timer.slots * ROW_HEIGHT + 4 * 5 + 6
local WINDOW_WIDTH = 330
local HEADER_HEIGHT = 40
local WINDOW_HEIGHT = HEADER_HEIGHT + 62 + 8 + TIMER_HEIGHT + 8 + 34 + 8 + 34 + 8 + 42 + 10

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
    Name = "PE_AfkFarm",
    ResetOnSpawn = false,
    DisplayOrder = 998,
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
        make("UIScale", Main, { Scale = math.clamp((height - 32) / WINDOW_HEIGHT, 0.5, 1) })
    end
end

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
makeText(Header, "AFK Farm", 30, 0, 180, HEADER_HEIGHT, 15, THEME.text, true)
UI.minimize = makeButton(Header, "-", WINDOW_WIDTH - 72, 7, 28, 26, THEME.card, THEME.muted)
UI.close = makeButton(Header, "X", WINDOW_WIDTH - 38, 7, 28, 26, THEME.card, THEME.muted)

local Body = make("Frame", Main, {
    Position = UDim2.fromOffset(0, HEADER_HEIGHT),
    Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT - HEADER_HEIGHT),
    BackgroundTransparency = 1,
})

-- What the script is doing right now.
do
    local card = makeCard(Body, 10, 0, WINDOW_WIDTH - 20, 62)
    UI.stage = makeText(card, "", 12, 7, WINDOW_WIDTH - 110, 18, 14, THEME.gold, true)
    UI.kills = makeText(card, "", WINDOW_WIDTH - 100, 7, 68, 18, 12, THEME.muted)
    UI.kills.TextXAlignment = Enum.TextXAlignment.Right
    UI.status = makeText(card, "", 12, 26, WINDOW_WIDTH - 44, 30, 12, THEME.text)
    UI.status.TextWrapped = true
    UI.status.TextYAlignment = Enum.TextYAlignment.Top
end

-- Every boss timer, grouped by map.
do
    local card = makeCard(Body, 10, 70, WINDOW_WIDTH - 20, TIMER_HEIGHT)
    makeText(card, "Boss timers", 12, 6, 90, 18, 13, THEME.text, true)
    UI.source = makeText(card, "", 100, 6, WINDOW_WIDTH - 132, 18, 11, THEME.muted)
    UI.source.TextXAlignment = Enum.TextXAlignment.Right
    local y, zone = 28, nil
    for _, slot in ipairs(Timer.slots) do
        if slot.zone ~= zone then
            if zone then y = y + 5 end
            zone = slot.zone
            makeText(card, MAP_NAMES[zone], 12, y, 84, ROW_HEIGHT, 12, THEME.gold, true)
        end
        slot.label = makeText(card, slot.title, 98, y, 128, ROW_HEIGHT, 12, THEME.text)
        slot.value = makeText(card, "--", 228, y, 70, ROW_HEIGHT, 12, THEME.muted, true)
        slot.value.TextXAlignment = Enum.TextXAlignment.Right
        y = y + ROW_HEIGHT
    end
end

-- Hunt bosses, or only farm at the spot.
do
    local card = makeCard(Body, 10, 70 + TIMER_HEIGHT + 8, WINDOW_WIDTH - 20, 34)
    makeText(card, "Auto boss", 12, 0, 186, 34, 12, THEME.text)
    local switch = makeButton(card, "", 206, 5, 92, 24, THEME.line, THEME.text)
    -- ON = every map, EASY = only Gilded Glass, Mossbound, Duskhollow.
    local function show()
        local easy = CONFIG.AUTO_BOSS and CONFIG.EASY_ONLY
        switch.Text = not CONFIG.AUTO_BOSS and "OFF" or easy and "EASY" or "ON"
        switch.BackgroundColor3 = not CONFIG.AUTO_BOSS and THEME.line or easy and THEME.gold or THEME.green
        switch.TextColor3 = CONFIG.AUTO_BOSS and THEME.goldText or THEME.text
    end
    show()
    UI.showAutoBoss = show
    -- Click: OFF -> ON -> EASY -> OFF
    switch.MouseButton1Click:Connect(function()
        if not CONFIG.AUTO_BOSS then
            CONFIG.AUTO_BOSS, CONFIG.EASY_ONLY = true, false
        elseif not CONFIG.EASY_ONLY then
            CONFIG.EASY_ONLY = true
        else
            CONFIG.AUTO_BOSS, CONFIG.EASY_ONLY = false, false
        end
        Log.add("auto boss " .. (not CONFIG.AUTO_BOSS and "off" or CONFIG.EASY_ONLY and "easy" or "on"))
        show()
        Settings.save()
        if not running then status = stoppedText() end
    end)
end

-- How many maps need a boss before we leave.
do
    local y = 70 + TIMER_HEIGHT + 50
    local card = makeCard(Body, 10, y, WINDOW_WIDTH - 20, 34)
    makeText(card, "Leave when maps with a boss", 12, 0, 186, 34, 12, THEME.text)
    local less = makeButton(card, "-", 206, 5, 28, 24, THEME.line, THEME.text)
    local value = makeText(card, tostring(CONFIG.MIN_MAPS), 236, 0, 32, 34, 14, THEME.gold, true)
    value.TextXAlignment = Enum.TextXAlignment.Center
    local more = makeButton(card, "+", 270, 5, 28, 24, THEME.line, THEME.text)
    local function change(by)
        CONFIG.MIN_MAPS = math.clamp(CONFIG.MIN_MAPS + by, 1, #FARM - 1)
        value.Text = tostring(CONFIG.MIN_MAPS)
        Settings.save()
    end
    less.MouseButton1Click:Connect(function() change(-1) end)
    more.MouseButton1Click:Connect(function() change(1) end)
end

UI.start = makeButton(Body, "Start", 10, 70 + TIMER_HEIGHT + 92, WINDOW_WIDTH - 20, 42, THEME.gold, THEME.goldText)
UI.start.MouseButton1Click:Connect(function()
    if running then
        if Hooks.userStop then Hooks.userStop("afk") end
        stopFarm()
    else
        startFarm()
    end
end)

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
    Gui:Destroy() -- the cleanup handler below stops everything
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

-- Text and color of one timer.
local function slotText(slot)
    local state = Timer.state(slot)
    if CONFIG.AUTO_BOSS and not slot.mini and not Timer.wanted(slot.zone) then
        return "EASY: off", THEME.muted
    end
    if state == "alive" then
        return slot.hp and string.format("ALIVE %.0f%%", slot.hp) or "ALIVE", THEME.green
    elseif state == "soon" then
        return "Spawning", THEME.gold
    elseif state == "due" then
        return "Ready", THEME.green
    elseif state == "waiting" then
        local left = math.max(0, math.ceil(slot.readyAt - os.clock()))
        return string.format("%d:%02d", left // 60, left % 60), THEME.text
    elseif state == "missing" then
        return "Skipped", THEME.muted
    end
    return "Unknown", THEME.muted
end

local function updateDisplay()
    UI.light.BackgroundColor3 = running and THEME.green or THEME.muted
    UI.stage.Text = stage
    UI.status.Text = status
    UI.kills.Text = Hunt.kills .. (Hunt.kills == 1 and " boss" or " bosses")
    UI.start.Text = running and "Stop" or "Start"
    UI.start.BackgroundColor3 = running and THEME.red or THEME.gold
    UI.start.TextColor3 = running and THEME.text or THEME.goldText

    if not CONFIG.AUTO_BOSS then
        UI.source.Text, UI.source.TextColor3 = "Auto boss is off", THEME.muted
    elseif Timer.updatedAt then
        local age = math.floor(os.clock() - Timer.updatedAt)
        UI.source.Text = "Read " .. (age < 60 and age .. " s ago" or (age // 60) .. " min ago")
        UI.source.TextColor3 = THEME.green
    elseif Timer.failed then
        UI.source.Text, UI.source.TextColor3 = "Could not read: " .. tostring(Timer.reason), THEME.red
    else
        UI.source.Text, UI.source.TextColor3 = "Not read yet, only works in Town", THEME.gold
    end
    for _, slot in ipairs(Timer.slots) do
        slot.label.Text = slot.state == "up" and slot.def and Timer.bossName(slot.def) or slot.title
        slot.value.Text, slot.value.TextColor3 = slotText(slot)
    end
end

--==============================================================--
-- START
--==============================================================--

Gui.Destroying:Connect(function()
    stopFarm()
    for _, connection in ipairs(UI.connections) do connection:Disconnect() end
    Log.save(true)
end)

Log.add("loaded at " .. place() .. " RpOpen=" .. tostring(Player:GetAttribute("RpOpen"))
    .. " WsReturn=" .. tostring(Player:GetAttribute("WsReturn"))
    .. " autoBoss=" .. tostring(CONFIG.AUTO_BOSS) .. " collision=" .. tostring(World.col ~= nil))

task.spawn(function()
    while Gui.Parent do
        Timer.ask()
        local ok, problem = pcall(updateDisplay)
        if not ok and not UI.warned then
            UI.warned = true
            warn("[PE FARM] " .. tostring(problem))
            Log.add("display error: " .. tostring(problem))
        end
        Log.save()
        task.wait(0.2)
    end
end)

print("[Pixel Empire] AFK Farm V1.7 module loaded")

return {
    start = startFarm,
    stop = function() if running then stopFarm() end end,
    running = function() return running end,
    kills = function() return Hunt.kills end,
    gui = Gui,
    main = Main,
    hide = { UI.minimize, UI.close },
}
end)()

local ReforgeMod = (function()
--==============================================================--
-- PIXEL EMPIRE | AUTO REFORGE V1.0
-- Rerolls the bonus stats of one item (Enchanter > Reforge) until a stat you
-- want shows up with at least the value you typed. Then it stops, so you can
-- lock it and pick the next targets.
--
-- 1. Pick item: choose the item from the list.
-- 2. Lock: tick the stats that must stay (costs 1 Stat Lock Stone each per reroll).
-- 3. Targets: tick the stats you want and type the minimum value.
-- 4. Start. It stops at a match, at the roll limit, when stones or gold run out,
--    or when you press Stop.
--
-- Stop when ANY : one unlocked stat reaches its target.
-- Stop when ALL : every ticked target is on the item at once (locked ones count).
--
-- Each reroll costs the same as the game's Reforge button.
-- What happened is saved in reforge_log.txt (the executor's workspace folder).
--==============================================================--

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local UIS = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Player = Players.LocalPlayer
local Client = Player:WaitForChild("PlayerScripts"):WaitForChild("Client")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local Store = require(Client:WaitForChild("Store"))
local ItemUtil = require(Shared:WaitForChild("ItemUtil"))
local Items = require(Shared.Config.Items)
local Economy = require(Shared.Config.Economy)
local Locale
pcall(function() Locale = require(Shared.Locale) end)

local CONFIG = {
    DELAY = 0.25,          -- seconds between rerolls
    MAX_ROLLS = 200,       -- start value of the roll limit (0 = no limit)
    WAIT_RESULT = 3,       -- seconds to wait for the new stats after a reroll
}

local REFORGE = Economy.REFORGE or {}
REFORGE.stone = REFORGE.stone or "ReforgeStone"
REFORGE.stones = REFORGE.stones or 1
REFORGE.gold = REFORGE.gold or 20000
REFORGE.lock = REFORGE.lock or "LockStone"

--==============================================================--
-- LOG
--==============================================================--

local Log = { lines = {}, changed = false, savedAt = 0, startedAt = os.clock() }

function Log.describe(value, depth)
    depth = depth or 0
    if type(value) == "string" then return string.format("%q", value) end
    if type(value) ~= "table" then return tostring(value) end
    if depth >= 5 then return "{...}" end
    local parts = {}
    for key, item in pairs(value) do
        if key ~= "th" then
            table.insert(parts, tostring(key) .. "=" .. Log.describe(item, depth + 1))
        end
    end
    table.sort(parts)
    return "{ " .. table.concat(parts, ", ") .. " }"
end

function Log.add(text)
    if #Log.lines >= 4000 then table.remove(Log.lines, 1) end
    table.insert(Log.lines, string.format("[%8.1f] %s", os.clock() - Log.startedAt, text))
    Log.changed = true
end

function Log.save(now)
    if not Log.changed or (not now and os.clock() - Log.savedAt < 10) then return end
    Log.changed, Log.savedAt = false, os.clock()
    pcall(writefile, "reforge_log.txt", table.concat(Log.lines, "\n"))
end

--==============================================================--
-- ITEM DATA
--==============================================================--

local State = {
    uid = nil,
    locks = {},        -- [line index] = affix id
    targets = {},      -- [stat] = { on = bool, min = number }
    mode = "ANY",
    maxRolls = CONFIG.MAX_ROLLS,
    running = false,
    session = 0,
    rolls = 0,         -- this run
    total = 0,         -- since the script was loaded
    stage = "Idle",
    status = "Pick an item first.",
    matched = {},      -- [line index] = true, lines that meet a target
}

local function itemOf(uid)
    local items = Store.data and Store.data.items
    return uid ~= nil and items and items[uid] or nil
end

local function uniqueOf(item)
    return item and item.u and Items.UNIQUES and Items.UNIQUES[item.u] or nil
end

-- Same rule as the game's Reforge tab.
local function canReforge(item)
    if type(item) ~= "table" or type(item.a) ~= "table" or #item.a == 0 then return false end
    local unique = uniqueOf(item)
    if unique and (unique.rl or unique.xm) then
        return type(unique.pool) == "table" and #unique.pool > 0
    end
    if unique and unique.boss and not unique.sw then return false end
    return true
end

local function itemName(item)
    local ok, name = pcall(ItemUtil.displayName, item, "en")
    return ok and type(name) == "string" and name or tostring(item.id or item.base or "Item")
end

local function itemColor(item)
    local rarity = Items.RARITY and Items.RARITY[item.r]
    return rarity and rarity.color or Color3.fromRGB(238, 233, 244)
end

local function affixOf(line)
    return type(line) == "table" and ItemUtil.AFFIX_BY_ID and ItemUtil.AFFIX_BY_ID[line.id] or nil
end

-- The value the game shows for a line.
local function lineValue(item, stat, value)
    local ok, result = pcall(ItemUtil.lineValue, item, stat, value)
    return ok and tonumber(result) or tonumber(value) or 0
end

local function statText(stat, value)
    if Locale and Locale.stat then
        local ok, text = pcall(Locale.stat, "en", stat, value)
        if ok and type(text) == "string" then return text end
    end
    for _, affix in ipairs(Items.AFFIXES or {}) do
        if affix.stat == stat and type(affix.name) == "table" then
            local ok, text = pcall(string.format, affix.name.en or "", value)
            if ok then return text end
        end
    end
    return tostring(stat) .. " " .. tostring(value)
end

-- "+X% Damage"
local function statLabel(stat)
    return (string.gsub(statText(stat, 0), "%d+", "X", 1))
end

local function lineText(item, line)
    local affix = affixOf(line)
    if not affix then return "?" end
    return statText(affix.stat, lineValue(item, affix.stat, line.v))
end

local function number(value)
    value = tonumber(value) or 0
    local text = tostring(math.floor(value))
    while true do
        local changed
        text, changed = string.gsub(text, "^(-?%d+)(%d%d%d)", "%1,%2")
        if changed == 0 then break end
    end
    return text
end

-- The stats this item can roll: { stat, label, low, high }.
local function poolOf(item)
    local list, seen = {}, {}
    local unique = uniqueOf(item)
    local function add(stat, low, high)
        if stat == nil or seen[stat] then return end
        seen[stat] = true
        if low then
            low = lineValue(item, stat, low)
            high = lineValue(item, stat, high or low)
        end
        table.insert(list, { stat = stat, label = statLabel(stat), low = low, high = high })
    end
    if unique and type(unique.pool) == "table" and #unique.pool > 0 then
        for _, entry in ipairs(unique.pool) do
            local low, high = tonumber(entry[2]), tonumber(entry[3])
            high = math.max(low or 0, high or low or 0)
            local res = false
            pcall(function() res = unique.rl and ItemUtil.isRes(entry[1]) end)
            if res and ItemUtil.RES_MIN then low, high = ItemUtil.RES_MIN, ItemUtil.RES_MAX end
            add(entry[1], low, high)
        end
    else
        for _, line in ipairs(item.a or {}) do
            local affix = affixOf(line)
            if affix then
                local ok, low, high = pcall(ItemUtil.lineSpan, item, line)
                add(affix.stat, ok and tonumber(low) or nil, ok and tonumber(high) or nil)
            end
        end
        for _, affix in ipairs(Items.AFFIXES or {}) do add(affix.stat) end
    end
    return list
end

local function signature(item)
    local parts = {}
    for index, line in ipairs(item and item.a or {}) do
        parts[index] = tostring(line.id) .. ":" .. tostring(line.v)
    end
    return table.concat(parts, "|")
end

-- Drops locks whose line changed (another reroll, or a different item).
local function syncLocks(item)
    for index, id in pairs(State.locks) do
        local line = item and item.a and item.a[index]
        if not line or line.id ~= id then State.locks[index] = nil end
    end
end

local function lockCount()
    local count = 0
    for _ in pairs(State.locks) do count = count + 1 end
    return count
end

local function chosenTargets()
    local chosen, count = {}, 0
    for stat, target in pairs(State.targets) do
        if target.on then
            chosen[stat] = target.min or 0
            count = count + 1
        end
    end
    return chosen, count
end

-- Does the item meet the targets? Also fills State.matched.
local function check(item)
    State.matched = {}
    local chosen, count = chosenTargets()
    if count == 0 or not item then return false end
    local met, hits = {}, 0
    for index, line in ipairs(item.a or {}) do
        local affix = affixOf(line)
        local need = affix and chosen[affix.stat]
        if need and lineValue(item, affix.stat, line.v) >= need then
            State.matched[index] = true
            if State.mode == "ALL" or not State.locks[index] then
                if not met[affix.stat] then hits = hits + 1 end
                met[affix.stat] = true
            end
        end
    end
    if State.mode == "ANY" then return hits > 0 end
    return hits >= count
end

local function describeItem(item, locks)
    local parts = {}
    for index, line in ipairs(item.a or {}) do
        table.insert(parts, (locks and locks[index] and "[L] " or "") .. lineText(item, line))
    end
    return table.concat(parts, ", ")
end

--==============================================================--
-- REROLL
--==============================================================--

local function setStatus(stage, text)
    State.stage, State.status = stage, text or ""
end

local function errorText(answer)
    if type(answer) ~= "string" then return Log.describe(answer) end
    local ok, text = pcall(Store.t, answer)
    if ok and type(text) == "string" and text ~= "" then return text end
    return answer
end

-- One reroll. Returns true, or false and the reason.
local function rollOnce()
    local item = itemOf(State.uid)
    if not item then return false, "The item is gone (sold, moved or traded)." end
    syncLocks(item)
    local locks, ids = {}, {}
    for index in pairs(State.locks) do table.insert(locks, index) end
    table.sort(locks)
    for position, index in ipairs(locks) do ids[position] = State.locks[index] end
    if #locks >= #item.a then return false, "Leave at least one stat unlocked." end

    local data = Store.data or {}
    local mats = data.mats or {}
    if (mats[REFORGE.stone] or 0) < REFORGE.stones then return false, "Out of Reforge Stones." end
    if (mats[REFORGE.lock] or 0) < #locks then return false, "Not enough Stat Lock Stones." end
    if (data.gold or 0) < REFORGE.gold then return false, "Not enough gold." end

    local before = signature(item)
    local ok, accepted, answer = pcall(Store.request, "reforge",
        { uid = State.uid, locks = locks, ids = ids })
    if not ok then
        Log.add("reforge error: " .. tostring(accepted))
        return false, "Error: " .. tostring(accepted)
    end
    if not accepted then
        Log.add("reforge refused: " .. Log.describe(answer))
        return false, "Refused: " .. errorText(answer)
    end

    local waitUntil = os.clock() + CONFIG.WAIT_RESULT
    while os.clock() < waitUntil do
        local now = itemOf(State.uid)
        if now and signature(now) ~= before then break end
        task.wait(0.05)
    end
    State.rolls = State.rolls + 1
    State.total = State.total + 1
    return true
end

local function stopRun(stage, text)
    State.running = false
    State.session = State.session + 1
    setStatus(stage, text)
    Log.add(stage .. ": " .. tostring(text))
end

local function startRun()
    if State.running then return end
    local item = itemOf(State.uid)
    if not item then
        setStatus("Idle", "Pick an item first.")
        return
    end
    local _, count = chosenTargets()
    if count == 0 then
        setStatus("Idle", "Tick at least one target stat.")
        return
    end
    if check(item) then
        setStatus("Match", "The item already meets the targets. Lock it or change the targets.")
        return
    end

    State.running, State.rolls = true, 0
    State.session = State.session + 1
    local mySession = State.session
    Log.add("start on " .. itemName(item) .. " mode=" .. State.mode .. " limit=" .. State.maxRolls
        .. " targets=" .. Log.describe(chosenTargets()) .. " now: " .. describeItem(item))
    setStatus("Rolling", "Starting...")

    task.spawn(function()
        while State.running and State.session == mySession do
            if State.maxRolls > 0 and State.rolls >= State.maxRolls then
                stopRun("Limit reached", State.rolls .. " rolls without a match. Raise Max rolls to go on.")
                break
            end
            local ok, why = rollOnce()
            if State.session ~= mySession then break end
            if not ok then
                stopRun("Stopped", why)
                break
            end
            local now = itemOf(State.uid)
            if now then
                syncLocks(now)
                Log.add("roll " .. State.rolls .. ": " .. describeItem(now, State.locks))
                if check(now) then
                    stopRun("MATCH!", string.format("Found after %d rolls. Lock what you want to keep, "
                        .. "then pick the next targets.", State.rolls))
                    break
                end
            end
            setStatus("Rolling", string.format("Roll %d%s, no match yet.", State.rolls,
                State.maxRolls > 0 and (" of " .. State.maxRolls) or ""))
            task.wait(CONFIG.DELAY)
        end
    end)
end

--==============================================================--
-- WINDOW
--==============================================================--

pcall(function()
    local old = CoreGui:FindFirstChild("PE_AutoReforge")
    if old then old:Destroy() end
end)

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
    purple = Color3.fromRGB(120, 80, 170),
}

local MAX_LINES = 6
local ROW = 22
local WINDOW_WIDTH = 360
local HEADER_HEIGHT = 40
local STATUS_Y, STATUS_H = 0, 58
local ITEM_Y, ITEM_H = 66, 40
local LINES_Y, LINES_H = 114, 26 + MAX_LINES * ROW + 6
local TARGET_Y, TARGET_H = LINES_Y + LINES_H + 8, 214
local OPTION_Y = TARGET_Y + TARGET_H + 8
local MATS_Y = OPTION_Y + 42
local START_Y = MATS_Y + 34
local WINDOW_HEIGHT = HEADER_HEIGHT + START_Y + 42 + 10

local UI = { connections = {}, minimized = false, lines = {}, targetRows = {} }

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
        AutoButtonColor = true,
        Font = Enum.Font.GothamBold,
        Text = text,
        TextSize = 13,
        TextColor3 = textColor,
    })
    round(obj, 6)
    return obj
end

local function makeBox(parent, text, x, y, width, height)
    local box = make("TextBox", parent, {
        Position = UDim2.fromOffset(x, y),
        Size = UDim2.fromOffset(width, height),
        BackgroundColor3 = THEME.window,
        BorderSizePixel = 0,
        ClearTextOnFocus = false,
        Font = Enum.Font.GothamBold,
        Text = text,
        PlaceholderText = "min",
        PlaceholderColor3 = THEME.muted,
        TextSize = 12,
        TextColor3 = THEME.gold,
    })
    round(box, 6)
    make("UIStroke", box, { Color = THEME.line, Thickness = 1 })
    return box
end

-- "12,500" or "12.5k" -> 12500
local function readNumber(text)
    text = string.lower(string.gsub(tostring(text or ""), "[,%s%%+]", ""))
    local scale = 1
    if string.sub(text, -1) == "k" then scale, text = 1000, string.sub(text, 1, -2) end
    if string.sub(text, -1) == "m" then scale, text = 1000000, string.sub(text, 1, -2) end
    local value = tonumber(text)
    return value and value * scale or nil
end

local Gui = make("ScreenGui", CoreGui, {
    Name = "PE_AutoReforge",
    ResetOnSpawn = false,
    DisplayOrder = 999,
})

local Main = make("Frame", Gui, {
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -16, 0.5, 0),
    Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT),
    BackgroundColor3 = THEME.window,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Active = true,
})
round(Main, 12)
make("UIStroke", Main, { Color = THEME.line, Thickness = 1 })

do
    local camera = workspace.CurrentCamera
    local height = camera and camera.ViewportSize.Y or 0
    if height > 0 then
        make("UIScale", Main, { Scale = math.clamp((height - 32) / WINDOW_HEIGHT, 0.5, 1) })
    end
end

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
makeText(Header, "Auto Reforge", 30, 0, 200, HEADER_HEIGHT, 15, THEME.text, true)
UI.minimize = makeButton(Header, "-", WINDOW_WIDTH - 72, 7, 28, 26, THEME.card, THEME.muted)
UI.close = makeButton(Header, "X", WINDOW_WIDTH - 38, 7, 28, 26, THEME.card, THEME.muted)

local Body = make("Frame", Main, {
    Position = UDim2.fromOffset(0, HEADER_HEIGHT),
    Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT - HEADER_HEIGHT),
    BackgroundTransparency = 1,
})

-- What is happening.
do
    local card = makeCard(Body, 10, STATUS_Y, WINDOW_WIDTH - 20, STATUS_H)
    UI.stage = makeText(card, "", 12, 6, WINDOW_WIDTH - 130, 18, 14, THEME.gold, true)
    UI.count = makeText(card, "", WINDOW_WIDTH - 130, 6, 98, 18, 12, THEME.muted)
    UI.count.TextXAlignment = Enum.TextXAlignment.Right
    UI.status = makeText(card, "", 12, 25, WINDOW_WIDTH - 44, 30, 12, THEME.text)
    UI.status.TextWrapped = true
    UI.status.TextYAlignment = Enum.TextYAlignment.Top
end

-- The item.
do
    local card = makeCard(Body, 10, ITEM_Y, WINDOW_WIDTH - 20, ITEM_H)
    UI.itemName = makeText(card, "No item", 12, 0, WINDOW_WIDTH - 130, ITEM_H, 13, THEME.muted, true)
    UI.pick = makeButton(card, "Pick item", WINDOW_WIDTH - 116, 7, 84, 26, THEME.purple, THEME.text)
end

-- Current bonus stats, with lock boxes.
do
    local card = makeCard(Body, 10, LINES_Y, WINDOW_WIDTH - 20, LINES_H)
    makeText(card, "Bonus stats now", 12, 4, 200, 20, 13, THEME.text, true)
    local hint = makeText(card, "Lock", WINDOW_WIDTH - 82, 4, 50, 20, 11, THEME.muted)
    hint.TextXAlignment = Enum.TextXAlignment.Right
    for index = 1, MAX_LINES do
        local y = 26 + (index - 1) * ROW
        local label = makeText(card, "", 12, y, WINDOW_WIDTH - 80, ROW, 13, THEME.text, true)
        local box = makeButton(card, "", WINDOW_WIDTH - 54, y + 2, 20, 18, THEME.window, THEME.goldText)
        make("UIStroke", box, { Color = THEME.line, Thickness = 1 })
        UI.lines[index] = { label = label, box = box }
        box.MouseButton1Click:Connect(function()
            local item = itemOf(State.uid)
            local line = item and item.a and item.a[index]
            if not line then return end
            if State.locks[index] then
                State.locks[index] = nil
            else
                if lockCount() + 1 >= #item.a then
                    setStatus(State.stage, "Leave at least one stat unlocked.")
                    return
                end
                local mats = Store.data and Store.data.mats or {}
                if (mats[REFORGE.lock] or 0) < lockCount() + 1 then
                    setStatus(State.stage, "Not enough Stat Lock Stones for another lock.")
                    return
                end
                State.locks[index] = line.id
            end
            Log.add("locks: " .. Log.describe(State.locks))
        end)
    end
end

-- Target stats with their minimum.
local TargetList
do
    local card = makeCard(Body, 10, TARGET_Y, WINDOW_WIDTH - 20, TARGET_H)
    makeText(card, "Targets", 12, 4, 120, 20, 13, THEME.text, true)
    local hint = makeText(card, "minimum", WINDOW_WIDTH - 112, 4, 80, 20, 11, THEME.muted)
    hint.TextXAlignment = Enum.TextXAlignment.Right
    TargetList = make("ScrollingFrame", card, {
        Position = UDim2.fromOffset(6, 26),
        Size = UDim2.fromOffset(WINDOW_WIDTH - 32, TARGET_H - 32),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = THEME.line,
        CanvasSize = UDim2.fromOffset(0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y,
    })
    make("UIListLayout", TargetList, { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder })
end

local function paintCheck(button, on)
    button.BackgroundColor3 = on and THEME.gold or THEME.window
    button.Text = on and "x" or ""
end

local function buildTargets(item)
    for _, child in ipairs(TargetList:GetChildren()) do
        if child:IsA("GuiObject") then child:Destroy() end
    end
    UI.targetRows = {}
    if not item then return end
    for order, entry in ipairs(poolOf(item)) do
        local stat = entry.stat
        local target = State.targets[stat] or { on = false, min = nil }
        State.targets[stat] = target
        local row = make("Frame", TargetList, {
            Size = UDim2.fromOffset(WINDOW_WIDTH - 44, 24),
            BackgroundTransparency = 1,
            LayoutOrder = order,
        })
        local tick = makeButton(row, "", 4, 3, 18, 18, THEME.window, THEME.goldText)
        make("UIStroke", tick, { Color = THEME.line, Thickness = 1 })
        paintCheck(tick, target.on)
        local range = entry.low and string.format("  (%s - %s)", number(entry.low), number(entry.high)) or ""
        local label = makeText(row, entry.label .. range, 30, 0, WINDOW_WIDTH - 150, 24, 12,
            target.on and THEME.text or THEME.muted)
        local box = makeBox(row, target.min and tostring(target.min) or "", WINDOW_WIDTH - 118, 2, 72, 20)
        tick.MouseButton1Click:Connect(function()
            target.on = not target.on
            paintCheck(tick, target.on)
            label.TextColor3 = target.on and THEME.text or THEME.muted
        end)
        box.FocusLost:Connect(function()
            target.min = readNumber(box.Text)
            box.Text = target.min and tostring(target.min) or ""
            if target.min and not target.on then
                target.on = true
                paintCheck(tick, true)
                label.TextColor3 = THEME.text
            end
        end)
        UI.targetRows[stat] = { check = tick, label = label, box = box }
    end
end

-- Stop rule and roll limit.
do
    local card = makeCard(Body, 10, OPTION_Y, WINDOW_WIDTH - 20, 34)
    makeText(card, "Stop when", 12, 0, 70, 34, 12, THEME.text)
    UI.mode = makeButton(card, "", 82, 5, 60, 24, THEME.green, THEME.goldText)
    makeText(card, "Max rolls", WINDOW_WIDTH - 172, 0, 70, 34, 12, THEME.text)
    UI.limit = makeBox(card, tostring(State.maxRolls), WINDOW_WIDTH - 102, 6, 70, 22)
    UI.limit.PlaceholderText = "0 = none"
    UI.mode.MouseButton1Click:Connect(function()
        State.mode = State.mode == "ANY" and "ALL" or "ANY"
    end)
    UI.limit.FocusLost:Connect(function()
        State.maxRolls = math.max(0, math.floor(readNumber(UI.limit.Text) or 0))
        UI.limit.Text = tostring(State.maxRolls)
    end)
end

-- Stones and gold.
do
    local card = makeCard(Body, 10, MATS_Y, WINDOW_WIDTH - 20, 26)
    UI.mats = makeText(card, "", 12, 0, WINDOW_WIDTH - 44, 26, 12, THEME.muted)
end

UI.start = makeButton(Body, "Start", 10, START_Y, WINDOW_WIDTH - 20, 42, THEME.gold, THEME.goldText)
UI.start.TextSize = 15
UI.start.MouseButton1Click:Connect(function()
    if State.running then
        stopRun("Stopped", "Stopped by you after " .. State.rolls .. " rolls.")
    else
        startRun()
    end
end)

-- Item picker, on top of everything else.
local Picker = make("Frame", Body, {
    Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT - HEADER_HEIGHT),
    BackgroundColor3 = THEME.window,
    BorderSizePixel = 0,
    Visible = false,
    ZIndex = 10,
    Active = true,
})
do
    local search = makeBox(Picker, "", 10, 4, WINDOW_WIDTH - 100, 28)
    search.PlaceholderText = "Search name..."
    search.TextColor3 = THEME.text
    search.TextXAlignment = Enum.TextXAlignment.Left
    search.ZIndex = 11
    make("UIPadding", search, { PaddingLeft = UDim.new(0, 8) })
    local back = makeButton(Picker, "Back", WINDOW_WIDTH - 82, 4, 72, 28, THEME.line, THEME.text)
    back.ZIndex = 11
    local list = make("ScrollingFrame", Picker, {
        Position = UDim2.fromOffset(10, 40),
        Size = UDim2.fromOffset(WINDOW_WIDTH - 20, WINDOW_HEIGHT - HEADER_HEIGHT - 50),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = THEME.line,
        CanvasSize = UDim2.fromOffset(0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        ZIndex = 11,
    })
    make("UIListLayout", list, { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder })

    local function fill()
        for _, child in ipairs(list:GetChildren()) do
            if child:IsA("GuiObject") then child:Destroy() end
        end
        local word = string.lower(search.Text or "")
        local found = {}
        for uid, item in pairs(Store.data and Store.data.items or {}) do
            if canReforge(item) then
                local name = itemName(item)
                if word == "" or string.find(string.lower(name), word, 1, true) then
                    table.insert(found, { uid = uid, item = item, name = name })
                end
            end
        end
        table.sort(found, function(a, b)
            if a.name ~= b.name then return a.name < b.name end
            return tostring(a.uid) < tostring(b.uid)
        end)
        for order, entry in ipairs(found) do
            local button = make("TextButton", list, {
                Size = UDim2.fromOffset(WINDOW_WIDTH - 30, 40),
                BackgroundColor3 = THEME.card,
                BorderSizePixel = 0,
                Text = "",
                LayoutOrder = order,
                ZIndex = 12,
            })
            round(button, 6)
            local name = makeText(button, entry.name, 10, 3, WINDOW_WIDTH - 50, 18, 13, itemColor(entry.item), true)
            name.ZIndex = 13
            local summary = makeText(button, describeItem(entry.item), 10, 20, WINDOW_WIDTH - 50, 16, 11, THEME.muted)
            summary.ZIndex = 13
            button.MouseButton1Click:Connect(function()
                if State.running then stopRun("Stopped", "Item changed.") end
                State.uid = entry.uid
                State.locks = {}
                buildTargets(entry.item)
                Log.add("picked " .. entry.name .. " uid=" .. tostring(entry.uid)
                    .. " u=" .. tostring(entry.item.u) .. " now: " .. describeItem(entry.item))
                setStatus("Idle", "Tick the target stats, type their minimum, then press Start.")
                Picker.Visible = false
            end)
        end
        if #found == 0 then
            local none = makeText(list, "No item that can be reforged.", 4, 0, WINDOW_WIDTH - 40, 24, 12, THEME.muted)
            none.ZIndex = 12
        end
    end

    UI.pick.MouseButton1Click:Connect(function()
        if State.running then return end
        Picker.Visible = true
        fill()
    end)
    back.MouseButton1Click:Connect(function() Picker.Visible = false end)
    search:GetPropertyChangedSignal("Text"):Connect(function()
        if Picker.Visible then fill() end
    end)
end

UI.minimize.MouseButton1Click:Connect(function()
    UI.minimized = not UI.minimized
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
    Gui:Destroy()
end)

-- Drag by the header.
do
    local dragInput, dragStart, startPosition
    Header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragInput, dragStart, startPosition = input, input.Position, Main.Position
        end
    end)
    table.insert(UI.connections, UIS.InputChanged:Connect(function(input)
        if not dragInput then return end
        if input ~= dragInput and not (input.UserInputType == Enum.UserInputType.MouseMovement
            and dragInput.UserInputType == Enum.UserInputType.MouseButton1) then
            return
        end
        local delta = input.Position - dragStart
        Main.Position = UDim2.new(startPosition.X.Scale, startPosition.X.Offset + delta.X,
            startPosition.Y.Scale, startPosition.Y.Offset + delta.Y)
    end))
    table.insert(UI.connections, UIS.InputEnded:Connect(function(input)
        if input == dragInput or input.UserInputType == Enum.UserInputType.MouseButton1 then
            dragInput = nil
        end
    end))
end

local function updateDisplay()
    local item = itemOf(State.uid)
    if item then syncLocks(item) end
    if not State.running then check(item) end

    UI.light.BackgroundColor3 = State.running and THEME.green or THEME.muted
    UI.stage.Text = State.stage
    UI.stage.TextColor3 = State.stage == "MATCH!" and THEME.green or THEME.gold
    UI.status.Text = State.status
    UI.count.Text = State.total .. " rolls total"
    UI.start.Text = State.running and "Stop" or "Start"
    UI.start.BackgroundColor3 = State.running and THEME.red or THEME.gold
    UI.start.TextColor3 = State.running and THEME.text or THEME.goldText
    UI.mode.Text = State.mode
    UI.mode.BackgroundColor3 = State.mode == "ANY" and THEME.green or THEME.gold

    if item then
        UI.itemName.Text = itemName(item)
        UI.itemName.TextColor3 = itemColor(item)
    else
        UI.itemName.Text, UI.itemName.TextColor3 = "No item", THEME.muted
    end
    for index, row in ipairs(UI.lines) do
        local line = item and item.a and item.a[index]
        row.label.Visible, row.box.Visible = line ~= nil, line ~= nil and #item.a > 1
        if line then
            local locked = State.locks[index] ~= nil
            row.label.Text = lineText(item, line)
            row.label.TextColor3 = locked and THEME.gold
                or State.matched[index] and THEME.green or THEME.text
            paintCheck(row.box, locked)
        end
    end

    local data = Store.data or {}
    local mats = data.mats or {}
    UI.mats.Text = string.format("Reforge %s  |  Lock %s (uses %d)  |  Gold %s",
        number(mats[REFORGE.stone]), number(mats[REFORGE.lock]), lockCount(), number(data.gold))
end

--==============================================================--
-- START
--==============================================================--

Gui.Destroying:Connect(function()
    State.running = false
    State.session = State.session + 1
    for _, connection in ipairs(UI.connections) do connection:Disconnect() end
    Log.save(true)
end)

Log.add("loaded, REFORGE=" .. Log.describe(REFORGE) .. " locale=" .. tostring(Locale ~= nil))

task.spawn(function()
    while Gui.Parent do
        local ok, problem = pcall(updateDisplay)
        if not ok and not UI.warned then
            UI.warned = true
            warn("[PE REFORGE] " .. tostring(problem))
            Log.add("display error: " .. tostring(problem))
        end
        Log.save()
        task.wait(0.25)
    end
end)

print("[Pixel Empire] Auto Reforge V1.0 module loaded")

return {
    running = function() return State.running end,
    stop = function() if State.running then stopRun("Stopped", "Stopped from Home.") end end,
    gui = Gui,
    main = Main,
    hide = { UI.minimize, UI.close },
}
end)()

local PassiveMod = (function()
--==============================================================--
-- PIXEL EMPIRE | AUTO PASSIVE V1.1
-- Copy : turns your learned passive tree (and ascendancy) into a build code.
-- Fill : learns the nodes of a build code on another account, as far as its
--        points go. Focus DEX / INT / STR picks the build, and the branch that
--        is filled first while points are short.
-- Build codes come from, in this order: the paste box, the builds saved on this
-- device, and BUILDS below.
--==============================================================--

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local UIS = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Player = Players.LocalPlayer
local Client = Player:WaitForChild("PlayerScripts"):WaitForChild("Client")
local Store = require(Client:WaitForChild("Store"))
local Tree = require(ReplicatedStorage.Shared.Config.PassiveTree)
local Classes = require(ReplicatedStorage.Shared.Config.Classes)

-- Built-in builds: paste a code between the quotes, e.g. DEX = "PEPT1|Ranger|...".
-- MAIN: the Beastmaster tree of the main account (2026-12-13). All three focuses use
-- it; the focus only decides which branch is filled first while points are short.
local MAIN = "PEPT1|Beastmaster|R1,R3,R5,R7,FAI_gate,STR_gate,DEX_gate,INT_gate,FAI_b2_1,FAI_b3_1,STR_b2_1,DEX_b2_1,INT_b2_1,FAI_b2_2,FAI_b3_2,STR_b2_2,DEX_b2_2,INT_b2_2,FAI_b2_3,FAI_b3_3,STR_b2_3,DEX_b2_3,INT_b2_3,FAI_b2_4,FAI_S1,FAI_b3_4,STR_b2_4,STR_S1,DEX_b2_4,DEX_S1,INT_b2_4,INT_S1,FAI_b2_N,FAI_b3_N,STR_b2_N,DEX_b2_N,INT_b2_N,FAI_b2_5,FAI_b3_5,STR_b2_5,DEX_b2_5,INT_b2_5,FAI_b2_6,FAI_b3_6,STR_b2_6,DEX_b2_6,INT_b2_6,FAI_S2,KS_SwarmLord,Saint_T1,STR_M,STR_S2,DEX_M,DEX_S2,INT_M,INT_S2,Saint_T2,Warlord_T1,Beastmaster_T1,Spellblade_T1,Saint_HUB1,Warlord_T2,Beastmaster_T2,Spellblade_T2,Saint_L1,Warlord_HUB1,Beastmaster_HUB1,Spellblade_HUB1,Saint_L2,Warlord_M1,Warlord_R1,Beastmaster_L1,Beastmaster_M1,Beastmaster_R1,Spellblade_M1,Saint_L3,Warlord_M2,Warlord_R2,Beastmaster_L2,Beastmaster_M2,Beastmaster_R2,Spellblade_M2,Saint_L4,Warlord_HUB2,Warlord_R3,Beastmaster_L3,Beastmaster_HUB2,Beastmaster_R3,Spellblade_HUB2,Saint_L5,Warlord_B1,Warlord_R4,Beastmaster_L4,Beastmaster_A1,Beastmaster_B1,Beastmaster_R4,Spellblade_A1,Spellblade_B1,Saint_LCAP,Warlord_B2,Warlord_R5,Beastmaster_L5,Beastmaster_A2,Beastmaster_B2,Beastmaster_R5,Spellblade_A2,Spellblade_B2,Warlord_BN,Berserker_L5,Beastmaster_LCAP,Shadowstalker_R5,Beastmaster_AN,Beastmaster_BN,Marksman_L5,Spellblade_AN,Spellblade_BN,Warlord_MS,Berserker_LCAP,Shadowstalker_R4,Beastmaster_ACAP,Beastmaster_MS,Marksman_L4,Marksman_LCAP,Spellblade_ACAP,Spellblade_MS,NX_Warlord_1,Shadowstalker_R3,NX_Beastmaster_1,Marksman_L3,NX_Spellblade_1,NX_Warlord_2,Shadowstalker_R2,NX_Beastmaster_2,Marksman_L2,NX_Spellblade_2,NX_Warlord_3,Shadowstalker_R1,NX_Beastmaster_3,Marksman_L1,NX_Spellblade_3,NX_Warlord_4,Shadowstalker_HUB1,Marksman_HUB1,NX_Spellblade_4,NX_Warlord_5,Shadowstalker_T2,Marksman_T2,Marksman_M1,Marksman_R1,NX_Spellblade_5,NX_Warlord_6,Shadowstalker_T1,Shadowstalker_SP1,Marksman_T1,Marksman_M2,Marksman_R2,NX_Spellblade_6,NX_Warlord_7,DEX_b1_6,Shadowstalker_SPN,DEX_b3_6,Marksman_HUB2,Marksman_R3,NX_Spellblade_7,NX_Warlord_8,DEX_b1_5,DEX_b3_5,KS_GlassCannon,Marksman_A1,Marksman_B1,Marksman_R4,NX_Spellblade_8,NX_STR_C5,DEX_b3_N,Marksman_A2,Marksman_B2,Marksman_R5,NX_INT_C5,NX_STR_G,DEX_b3_4,Marksman_AN,Marksman_BN,HY3_8,NX_INT_G,BR3_1,Marksman_ACAP,Marksman_MS,HY3_7,HY3_9,BR3_2,NX_Marksman_1,HY3_10,BR3_3,NX_Marksman_2,HY3_11,INT_b1_4,NX_Marksman_3,AG_1,NX_Marksman_4,AG_2,NX_Marksman_5,AG_3,NX_Marksman_6,AG_4,AG_L1,AG_R1,AG_L2,AG_R2,AG_L3,AG_L4|AlphaBond,FeralCommand,SpiritLink,NewCompanion"

local BUILDS = {
    DEX = MAIN,
    INT = MAIN,
    STR = MAIN,
}

local CONFIG = {
    WAIT = 3,          -- seconds to wait for the game to confirm one node
    GAP = 0.15,        -- pause between two nodes
}

local FOCUS_ORDER = { "DEX", "INT", "STR" }
local BUILD_FILE = "pe_passive_builds.json"   -- shared by every account on this device
local SETTINGS_FILE = "pe_autopassive_" .. Player.UserId .. ".json"

local state = {
    focus = "DEX",
    running = false,
    session = 0,
    stage = "Ready",
    status = "Copy your tree, or pick a focus and press Fill.",
    saved = {},        -- [focus] = code, from BUILD_FILE
    learned = 0,
}

--==============================================================--
-- FILES
--==============================================================--

local function readJson(name)
    local ok, value = pcall(function()
        if not (isfile and readfile and isfile(name)) then return nil end
        return HttpService:JSONDecode(readfile(name))
    end)
    return ok and type(value) == "table" and value or nil
end

local function writeJson(name, value)
    return pcall(function() writefile(name, HttpService:JSONEncode(value)) end)
end

do
    local saved = readJson(BUILD_FILE)
    if saved then
        for _, focus in ipairs(FOCUS_ORDER) do
            if type(saved[focus]) == "string" then state.saved[focus] = saved[focus] end
        end
    end
    local settings = readJson(SETTINGS_FILE)
    if settings and table.find(FOCUS_ORDER, settings.focus) then state.focus = settings.focus end
end

local function saveSettings()
    writeJson(SETTINGS_FILE, { focus = state.focus })
end

local function setStatus(stage, text)
    state.stage, state.status = stage, text
end

--==============================================================--
-- TREE DATA
--==============================================================--

local function data()
    return Store.data or {}
end

local function learned()
    return data().passive or {}
end

local function points()
    return tonumber(data().passivePoints) or 0
end

local function costOf(id)
    local ok, cost = pcall(Tree.costOf, id)
    return ok and tonumber(cost) or 1
end

local function ascList()
    local class = Classes.list and Classes.list[data().class]
    local list = {}
    for _, node in ipairs(class and class.ascendancy or {}) do
        if type(node) == "table" and node.id ~= nil then table.insert(list, node.id) end
    end
    return list
end

-- Learned nodes in an order the game accepts: each one next to an earlier one.
local function orderedLearned()
    local have, order, seen = learned(), {}, { [Tree.START] = true }
    local queue = { Tree.START }
    while #queue > 0 do
        local id = table.remove(queue, 1)
        local node = Tree.nodes[id]
        for _, next in ipairs(node and node.links or {}) do
            if have[next] and not seen[next] then
                seen[next] = true
                table.insert(order, next)
                table.insert(queue, next)
            end
        end
    end
    -- Anything not reached that way (should not happen) goes last.
    for id in pairs(have) do
        if not seen[id] and id ~= Tree.START then table.insert(order, id) end
    end
    return order
end

-- Which side of the tree a node belongs to: its own label, or the nearest side by angle.
local Side = { angle = nil }

local function angleOf(node)
    return math.atan2(tonumber(node.y) or 0, tonumber(node.x) or 0)
end

function Side.build()
    local sums = {}
    for _, node in pairs(Tree.nodes) do
        local quad = type(node.quad) == "string" and node.quad or nil
        if quad == "DEX" or quad == "INT" or quad == "STR" then
            local sum = sums[quad] or { x = 0, y = 0 }
            local length = math.sqrt((node.x or 0) ^ 2 + (node.y or 0) ^ 2)
            if length > 0 then
                sum.x, sum.y = sum.x + node.x / length, sum.y + node.y / length
            end
            sums[quad] = sum
        end
    end
    Side.angle = {}
    for quad, sum in pairs(sums) do Side.angle[quad] = math.atan2(sum.y, sum.x) end
end

function Side.of(id, focus)
    local node = Tree.nodes[id]
    if not node then return false end
    local quad = type(node.quad) == "string" and node.quad or ""
    if quad ~= "" then return string.find(quad, focus, 1, true) ~= nil end
    if not Side.angle then Side.build() end
    local mine, best, bestGap = angleOf(node), nil, math.huge
    for name, angle in pairs(Side.angle) do
        local gap = math.abs((mine - angle + math.pi) % (2 * math.pi) - math.pi)
        if gap < bestGap then best, bestGap = name, gap end
    end
    return best == focus
end

--==============================================================--
-- BUILD CODES
-- PEPT1|<class>|<node>,<node>,...|<asc node>,...
--==============================================================--

local function makeCode()
    local asc, have = {}, data().asc or {}
    for _, id in ipairs(ascList()) do
        if have[id] then table.insert(asc, tostring(id)) end
    end
    return table.concat({ "PEPT1", tostring(data().class or "?"),
        table.concat(orderedLearned(), ","), table.concat(asc, ",") }, "|")
end

local function split(text)
    local list = {}
    for item in string.gmatch(text or "", "[^,]+") do
        item = string.gsub(item, "^%s+", "")
        item = string.gsub(item, "%s+$", "")
        if item ~= "" then table.insert(list, item) end
    end
    return list
end

-- Returns { class, nodes = {...}, asc = {...}, unknown = n } or nil, reason.
local function readCode(code)
    code = string.gsub(code or "", "%s+", "")
    if code == "" then return nil, "empty" end
    local tag, class, nodes, asc = string.match(code, "^(PEPT1)|([^|]*)|([^|]*)|?(.*)$")
    if not tag then return nil, "not a build code" end
    local build = { class = class, nodes = {}, asc = split(asc), unknown = 0 }
    for _, id in ipairs(split(nodes)) do
        if Tree.nodes[id] then table.insert(build.nodes, id) else build.unknown = build.unknown + 1 end
    end
    if #build.nodes == 0 then return nil, "no known nodes" end
    return build
end

local UI = { connections = {}, minimized = false }

-- The build for the current focus, and where it came from.
local function currentBuild()
    local typed = UI.box and UI.box.Text or ""
    if string.find(typed, "PEPT1", 1, true) then
        local build, reason = readCode(typed)
        if build then return build, "paste box" end
        return nil, "paste box: " .. reason
    end
    local saved = state.saved[state.focus]
    if saved and saved ~= "" then
        local build = readCode(saved)
        if build then return build, "saved on this device" end
    end
    local builtIn = BUILDS[state.focus]
    if builtIn and builtIn ~= "" then
        local build = readCode(builtIn)
        if build then return build, "built into the script" end
    end
    return nil, "no " .. state.focus .. " build yet"
end

--==============================================================--
-- FILLING
--==============================================================--

-- Nodes of the build we could learn right now, best first.
local function candidates(build)
    local have, list = learned(), {}
    for index, id in ipairs(build.nodes) do
        if not have[id] then
            local ok, can = pcall(Tree.canAllocate, have, id)
            if ok and can then
                table.insert(list, { id = id, index = index, side = Side.of(id, state.focus) and 0 or 1 })
            end
        end
    end
    table.sort(list, function(a, b)
        if a.side ~= b.side then return a.side < b.side end
        return a.index < b.index
    end)
    return list
end

local function remaining(build)
    local have, count = learned(), 0
    for _, id in ipairs(build.nodes) do
        if not have[id] then count = count + 1 end
    end
    return count
end

local function waitFor(check)
    local until_ = os.clock() + CONFIG.WAIT
    while os.clock() < until_ do
        if check() then return true end
        task.wait(0.1)
    end
    return check()
end

local function fill(mySession)
    local build, source = currentBuild()
    if not build then
        setStatus("No build", "There is " .. source .. ". Paste a code or save one first.")
        return
    end
    if build.class ~= tostring(data().class) then
        setStatus("Other class", string.format("This build is for %s, you are %s. Filling the tree anyway; ascendancy is skipped.",
            build.class, tostring(data().class)))
        task.wait(1.5)
    end
    state.learned = 0
    local failed = {}

    while state.running and state.session == mySession do
        local list = candidates(build)
        local pick
        for _, entry in ipairs(list) do
            if not failed[entry.id] and costOf(entry.id) <= points() then pick = entry break end
        end
        if not pick then break end
        local id = pick.id
        setStatus("Learning", string.format("%s node %s (%d left in the build, %d points).",
            pick.side == 0 and state.focus or "path", tostring(id), remaining(build), points()))
        pcall(Store.act, "treeAlloc", { id = id })
        if waitFor(function() return learned()[id] ~= nil end) then
            state.learned = state.learned + 1
        else
            failed[id] = true
            warn("[PE PASSIVE] not learned: " .. tostring(id))
        end
        task.wait(CONFIG.GAP)
    end

    -- Ascendancy: only for the same class, in the order of the build.
    local ascLearned = 0
    if state.running and state.session == mySession and build.class == tostring(data().class) then
        local cost = tonumber(Classes.ASC_COST) or 2
        for _, id in ipairs(build.asc) do
            if not (state.running and state.session == mySession) then break end
            local have = data().asc or {}
            if not have[id] and (tonumber(data().ascPoints) or 0) >= cost then
                setStatus("Learning", "Ascendancy node " .. id .. ".")
                pcall(Store.act, "ascAlloc", { id = id })
                if waitFor(function() return (data().asc or {})[id] ~= nil end) then
                    ascLearned = ascLearned + 1
                end
                task.wait(CONFIG.GAP)
            end
        end
    end

    local left = remaining(build)
    local text = string.format("Learned %d nodes%s. %d of the build left, %d points left.",
        state.learned, ascLearned > 0 and (" and " .. ascLearned .. " ascendancy") or "", left, points())
    if left > 0 and points() > 0 then
        text = text .. " The rest cannot be reached yet (locked, blocked or needs a choice)."
    end
    setStatus(left == 0 and "Build complete" or "Done for now", text)
end

local function start()
    if state.running then return end
    state.running = true
    state.session = state.session + 1
    local mySession = state.session
    task.spawn(function()
        local ok, problem = pcall(fill, mySession)
        if not ok then
            setStatus("Error", tostring(problem))
            warn("[PE PASSIVE] " .. tostring(problem))
        end
        if state.session == mySession then state.running = false end
    end)
end

local function stop()
    state.running = false
    state.session = state.session + 1
    setStatus("Stopped", "Stopped by you.")
end

--==============================================================--
-- WINDOW
--==============================================================--

pcall(function()
    local old = CoreGui:FindFirstChild("PE_AutoPassive")
    if old then old:Destroy() end
end)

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
    DEX = Color3.fromRGB(120, 200, 110),
    INT = Color3.fromRGB(110, 160, 230),
    STR = Color3.fromRGB(222, 100, 80),
}

local W = 320
local HEADER = 40
local H = HEADER + 62 + 8 + 88 + 8 + 36 + 8 + 32 + 8 + 70 + 8 + 30 + 8 + 42 + 10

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

local Gui = make("ScreenGui", CoreGui, { Name = "PE_AutoPassive", ResetOnSpawn = false, DisplayOrder = 997 })
local Main = make("Frame", Gui, {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.new(0.5, 0, 0.5, 0),
    Size = UDim2.fromOffset(W, H),
    BackgroundColor3 = THEME.window,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Active = true,
})
round(Main, 12)
make("UIStroke", Main, { Color = THEME.line, Thickness = 1 })
do
    local camera = workspace.CurrentCamera
    local height = camera and camera.ViewportSize.Y or 0
    if height > 0 then make("UIScale", Main, { Scale = math.clamp((height - 32) / H, 0.5, 1) }) end
end

local Header = make("Frame", Main, { Size = UDim2.fromOffset(W, HEADER), BackgroundTransparency = 1, Active = true })
UI.light = make("Frame", Header, {
    Position = UDim2.fromOffset(14, 16), Size = UDim2.fromOffset(8, 8),
    BackgroundColor3 = THEME.muted, BorderSizePixel = 0,
})
round(UI.light, 4)
makeText(Header, "Auto Passive", 30, 0, 180, HEADER, 15, THEME.text, true)
UI.minimize = makeButton(Header, "-", W - 72, 7, 28, 26, THEME.card, THEME.muted)
UI.close = makeButton(Header, "X", W - 38, 7, 28, 26, THEME.card, THEME.muted)

local Body = make("Frame", Main, {
    Position = UDim2.fromOffset(0, HEADER), Size = UDim2.fromOffset(W, H - HEADER), BackgroundTransparency = 1,
})

local y = 0
do
    local card = makeCard(Body, 10, y, W - 20, 62)
    UI.stage = makeText(card, "", 12, 6, W - 44, 18, 14, THEME.gold, true)
    UI.status = makeText(card, "", 12, 25, W - 44, 32, 12, THEME.text)
    UI.status.TextWrapped = true
    UI.status.TextYAlignment = Enum.TextYAlignment.Top
    y = y + 70
end

UI.values = {}
do
    local rows = { "Class", "Points", "Learned", "Build" }
    local card = makeCard(Body, 10, y, W - 20, 88)
    for index, name in ipairs(rows) do
        local ry = 4 + (index - 1) * 20
        makeText(card, name, 12, ry, 70, 20, 12, THEME.muted)
        local value = makeText(card, "--", 80, ry, W - 112, 20, 12, THEME.text, true)
        value.TextXAlignment = Enum.TextXAlignment.Right
        UI.values[name] = value
    end
    y = y + 96
end

UI.copy = makeButton(Body, "Copy my tree (build code)", 10, y, W - 20, 36, THEME.line, THEME.text)
y = y + 44

do
    local card = makeCard(Body, 10, y, W - 20, 32)
    makeText(card, "Focus", 12, 0, 60, 32, 12, THEME.text)
    UI.focus = {}
    for index, name in ipairs(FOCUS_ORDER) do
        local button = makeButton(card, name, 80 + (index - 1) * 74, 4, 68, 24, THEME.line, THEME.text)
        button.MouseButton1Click:Connect(function()
            if state.running then return end
            state.focus = name
            saveSettings()
        end)
        UI.focus[name] = button
    end
    y = y + 40
end

UI.box = make("TextBox", Body, {
    Position = UDim2.fromOffset(10, y),
    Size = UDim2.fromOffset(W - 20, 70),
    BackgroundColor3 = THEME.card,
    BorderSizePixel = 0,
    ClearTextOnFocus = false,
    ClipsDescendants = true,
    MultiLine = true,
    TextWrapped = true,
    Font = Enum.Font.Code,
    Text = "",
    PlaceholderText = "Paste a build code here (PEPT1|...)",
    TextSize = 11,
    TextColor3 = THEME.text,
    PlaceholderColor3 = THEME.muted,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
})
round(UI.box, 8)
make("UIPadding", UI.box, {
    PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 6),
})
y = y + 78

UI.save = makeButton(Body, "Save as DEX", 10, y, (W - 28) / 2, 30, THEME.line, THEME.text)
UI.clear = makeButton(Body, "Clear box", 18 + (W - 28) / 2, y, (W - 28) / 2, 30, THEME.line, THEME.text)
y = y + 38

UI.fill = makeButton(Body, "Fill tree", 10, y, W - 20, 42, THEME.gold, THEME.goldText)

UI.copy.MouseButton1Click:Connect(function()
    local code = makeCode()
    UI.box.Text = code
    local copied = setclipboard and pcall(setclipboard, code)
    local name = string.format("passive_build_%s_%s.txt", Player.Name, os.date("%Y%m%d_%H%M%S"))
    local written = pcall(function() writefile(name, code) end)
    setStatus("Copied", string.format("%d nodes.%s%s Send this code, or press Save as %s.",
        #orderedLearned(), copied and " In your clipboard." or "", written and (" File: " .. name .. ".") or "",
        state.focus))
end)

UI.save.MouseButton1Click:Connect(function()
    local build, reason = readCode(UI.box.Text)
    if not build then
        setStatus("Not saved", "The box has no valid code (" .. tostring(reason) .. ").")
        return
    end
    state.saved[state.focus] = string.gsub(UI.box.Text, "%s+", "")
    local ok = writeJson(BUILD_FILE, state.saved)
    setStatus("Saved", string.format("%s build: %d nodes, %d ascendancy.%s", state.focus, #build.nodes, #build.asc,
        ok and " Every account on this device can use it." or " This executor cannot save files."))
end)

UI.clear.MouseButton1Click:Connect(function()
    UI.box.Text = ""
end)

UI.fill.MouseButton1Click:Connect(function()
    if state.running then stop() else start() end
end)

UI.minimize.MouseButton1Click:Connect(function()
    UI.minimized = not UI.minimized
    Body.Visible = not UI.minimized
    Main.Size = UDim2.fromOffset(W, UI.minimized and HEADER or H)
    UI.minimize.Text = UI.minimized and "+" or "-"
end)

UI.close.MouseButton1Click:Connect(function() Gui:Destroy() end)

do
    local dragInput, dragStart, startPosition
    Header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragInput, dragStart, startPosition = input, input.Position, Main.Position
        end
    end)
    table.insert(UI.connections, UIS.InputChanged:Connect(function(input)
        if not dragInput then return end
        if input ~= dragInput and not (input.UserInputType == Enum.UserInputType.MouseMovement
            and dragInput.UserInputType == Enum.UserInputType.MouseButton1) then
            return
        end
        local delta = input.Position - dragStart
        Main.Position = UDim2.new(startPosition.X.Scale, startPosition.X.Offset + delta.X,
            startPosition.Y.Scale, startPosition.Y.Offset + delta.Y)
    end))
    table.insert(UI.connections, UIS.InputEnded:Connect(function(input)
        if input == dragInput or input.UserInputType == Enum.UserInputType.MouseButton1 then dragInput = nil end
    end))
end

local function display()
    UI.light.BackgroundColor3 = state.running and THEME.green or THEME.muted
    UI.stage.Text = state.stage
    UI.status.Text = state.status
    UI.fill.Text = state.running and "Stop" or ("Fill tree (" .. state.focus .. ")")
    UI.fill.BackgroundColor3 = state.running and THEME.red or THEME.gold
    UI.fill.TextColor3 = state.running and THEME.text or THEME.goldText
    UI.save.Text = "Save as " .. state.focus
    for name, button in pairs(UI.focus) do
        local on = name == state.focus
        button.BackgroundColor3 = on and THEME[name] or THEME.line
        button.TextColor3 = on and THEME.goldText or THEME.text
    end

    local count = 0
    for id in pairs(learned()) do if id ~= Tree.START then count = count + 1 end end
    UI.values.Class.Text = tostring(data().class or "?")
    UI.values.Points.Text = string.format("%d passive, %d ascendancy", points(), tonumber(data().ascPoints) or 0)
    UI.values.Learned.Text = count .. " nodes"
    local build, source = currentBuild()
    if build then
        UI.values.Build.Text = string.format("%d nodes, %d to learn (%s)", #build.nodes, remaining(build), source)
        UI.values.Build.TextColor3 = THEME.text
    else
        UI.values.Build.Text = source
        UI.values.Build.TextColor3 = THEME.muted
    end
end

Gui.Destroying:Connect(function()
    state.running = false
    state.session = state.session + 1
    for _, connection in ipairs(UI.connections) do connection:Disconnect() end
end)

task.spawn(function()
    while Gui.Parent do
        local ok, problem = pcall(display)
        if not ok and not UI.warned then
            UI.warned = true
            warn("[PE PASSIVE] " .. tostring(problem))
        end
        task.wait(0.3)
    end
end)

print("[Pixel Empire] Auto Passive V1.1 module loaded")

return {
    running = function() return state.running end,
    start = start,
    stop = function() if state.running then stop() end end,
    gui = Gui,
    main = Main,
    hide = { UI.minimize, UI.close },
}
end)()

local ExtraMods = { afk = AfkMod, reforge = ReforgeMod, passive = PassiveMod }

--==============================================================--
-- DIRECTOR
-- Chooses between the raid and the Tower, and drives both modules.
--==============================================================--

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local UIS = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")

local Player = Players.LocalPlayer
local Client = Player:WaitForChild("PlayerScripts"):WaitForChild("Client")
local Me = require(Client:WaitForChild("Me"))
local Store = require(Client:WaitForChild("Store"))

local CFG = {
    MODE = "solo",             -- "solo" or "party"
    TOWER = true,              -- OFF: raid only, never the Tower
    ROLE = "raider",           -- party only: "guardian" or "raider"
    EFFICIENCY = false,        -- party only: raiders join the guardian on MILESTONES
    DEBUG = false,
    IDLE_MIN = 10,             -- no raid for this many minutes: go to the Tower
    BUSY_COUNT = 3,            -- this many gate openings in a row ...
    BUSY_GAP_MIN = 12,         -- ... each at most this many minutes apart = raids are busy
    COMMIT_FLOOR = 80,         -- solo: from this floor on, finish the Tower even when the gate opens
    GUARD_FLOOR = 95,          -- from this floor on, stay even when raids are busy
    RAID_FIRST = true,         -- gate open: everyone leaves the Tower at once, guardian too, any floor
    MILESTONES = { [85] = true, [90] = true, [95] = true, [100] = true },
    DOOR_WAIT = 60,            -- guardian: seconds at the door before a milestone, waiting for raiders
    SETTLE = 3,                -- a new choice must hold this many seconds before we switch
    LEAVE_RETRY = 6,           -- seconds between towerLeave requests
    START_RETRY = 3,           -- seconds between start attempts of a module
    RESUME = true,             -- after a reload or reconnect, start again what was running
    RESUME_DELAY = 8,          -- seconds after loading before it resumes (time to press Stop)
    BAG_WARN = 0.9,            -- bag this full: reminder to the BAG Discord channel
    BAG_REARM = 0.85,          -- emptied below this: the next reminder can go out
    BAG_REPEAT_MIN = 30,       -- still full after this many minutes: remind again
}

local D = {
    on = false,
    want = nil,                -- "raid" / "tower" in effect
    reason = "Press Start.",
    candidate = nil,
    candidateSince = 0,
    openings = {},             -- os.time() of each gate opening we saw
    wasOpen = false,
    lastRaidAt = os.time(),    -- last time a gate was open or we were in a raid
    simBusy = false,
    simQuiet = false,          -- debug: act as if no raid ran for IDLE_MIN
    simGateUntil = 0,
    dry = false,
    tab = "home",             -- page shown in the window
    leftAt = 0,
    startAt = 0,
    doorFloor = nil,
    doorSince = 0,
    lines = {},
    fileLines = {},
    changed = false,
    savedAt = 0,
    resume = nil,              -- "director" / "raid" / "tower" / "afk": what to start after a reload
    resumeTower = nil,         -- Tower mode of a resumed "tower"
    resumeAt = nil,            -- os.clock() when the resume starts
    loadedAt = os.clock(),
    stats = {},                -- session totals, see countStats()
    seen = {},                 -- last value read from each module counter
    busySince = nil,
    busyTime = 0,              -- seconds something walked since loading
    bag = { used = 0, size = 0, warned = false, full = false, at = 0, checkedAt = 0 },
}

local FILE = "pe_raidtower_" .. Player.UserId .. ".json"
local LOG_FILE = "raidtower_log.txt"

local function saveSettings()
    pcall(function()
        if not writefile then return end
        writefile(FILE, HttpService:JSONEncode({
            mode = CFG.MODE, tower = CFG.TOWER, role = CFG.ROLE, eff = CFG.EFFICIENCY, raidFirst = CFG.RAID_FIRST, debug = CFG.DEBUG,
            idle = CFG.IDLE_MIN, commit = CFG.COMMIT_FLOOR, dry = D.dry,
            openings = D.openings, lastRaid = D.lastRaidAt, tab = D.tab,
            resumeOn = CFG.RESUME, resume = D.resume or "", resumeTower = D.resumeTower or "",
        }))
    end)
end

local function loadSettings()
    pcall(function()
        if not (isfile and readfile and isfile(FILE)) then return end
        local saved = HttpService:JSONDecode(readfile(FILE))
        if type(saved) ~= "table" then return end
        if saved.mode == "solo" or saved.mode == "party" then CFG.MODE = saved.mode end
        if type(saved.tower) == "boolean" then CFG.TOWER = saved.tower end
        if saved.role == "guardian" or saved.role == "raider" then CFG.ROLE = saved.role end
        if type(saved.eff) == "boolean" then CFG.EFFICIENCY = saved.eff end
        if type(saved.raidFirst) == "boolean" then CFG.RAID_FIRST = saved.raidFirst end
        if type(saved.debug) == "boolean" then CFG.DEBUG = saved.debug end
        if type(saved.dry) == "boolean" then D.dry = saved.dry end
        if type(saved.tab) == "string" then D.tab = saved.tab end
        if tonumber(saved.idle) then CFG.IDLE_MIN = math.clamp(tonumber(saved.idle), 1, 60) end
        if tonumber(saved.commit) then CFG.COMMIT_FLOOR = math.clamp(tonumber(saved.commit), 1, 100) end
        if type(saved.openings) == "table" then
            for _, t in ipairs(saved.openings) do
                if tonumber(t) then table.insert(D.openings, tonumber(t)) end
            end
        end
        if tonumber(saved.lastRaid) then D.lastRaidAt = tonumber(saved.lastRaid) end
        if type(saved.resumeOn) == "boolean" then CFG.RESUME = saved.resumeOn end
        local resume = saved.resume
        if resume == "director" or resume == "raid" or resume == "tower"
            or (resume == "afk" and ExtraMods.afk) then
            D.resume = resume
        end
        if saved.resumeTower == "solo" or saved.resumeTower == "party" then D.resumeTower = saved.resumeTower end
    end)
end
loadSettings()

local function log(text)
    local line = os.date("%H:%M:%S ") .. text
    table.insert(D.lines, line)
    while #D.lines > 6 do table.remove(D.lines, 1) end
    table.insert(D.fileLines, line)
    while #D.fileLines > 400 do table.remove(D.fileLines, 1) end
    D.changed = true
    if CFG.DEBUG then print("[PE DIRECTOR] " .. text) end
end

local function saveLog(now)
    if not D.changed or (not now and os.clock() - D.savedAt < 5) then return end
    D.changed, D.savedAt = false, os.clock()
    pcall(function()
        if writefile then writefile(LOG_FILE, table.concat(D.fileLines, "\n")) end
    end)
end

local function mmss(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    return string.format("%d:%02d", seconds // 60, seconds % 60)
end

local function baseZone()
    return string.match(tostring(Me.zone or Store.zone or ""), "^[^#]+") or "UNKNOWN"
end

--==============================================================--
-- WHAT IS GOING ON
--==============================================================--

local function gateOpen()
    if CFG.DEBUG and D.simQuiet then return false end
    if CFG.DEBUG and os.clock() < D.simGateUntil then return true, "simulated" end
    local ok, open = pcall(RaidMod.gateOpen)
    return ok and open == true
end

-- Openings at the end of the list that came at most BUSY_GAP_MIN apart.
local function streak()
    local list, gap = D.openings, CFG.BUSY_GAP_MIN * 60
    local n = #list
    if n == 0 or os.time() - list[n] > gap then return 0 end
    local count = 1
    for i = n, 2, -1 do
        if list[i] - list[i - 1] > gap then break end
        count = count + 1
    end
    return count
end

local function raidBusy()
    if CFG.DEBUG and D.simQuiet then return false end
    if CFG.DEBUG and D.simBusy then return true, "simulated" end
    return streak() >= CFG.BUSY_COUNT
end

local function idleFor()
    local idle = os.time() - D.lastRaidAt
    if CFG.DEBUG and D.simQuiet then return math.max(idle, CFG.IDLE_MIN * 60), true end
    return idle
end

-- Other members of our party, as Player objects.
local function partyPlayers()
    local list = {}
    local party = Store.party
    if type(party) ~= "table" or type(party.members) ~= "table" then return list end
    for _, member in pairs(party.members) do
        local id = type(member) == "table" and tonumber(member.userId) or tonumber(member)
        if id and id ~= Player.UserId then
            local other = Players:GetPlayerByUserId(id)
            if other then table.insert(list, other) end
        end
    end
    return list
end

local function towerFloorOf(player)
    local value = tonumber(player:GetAttribute("TowerFloor"))
    if value and value > 0 then return value end
    return nil
end

-- Highest floor any other member is on, and how many members are on that floor.
local function partyFloor()
    local best, onIt, members = nil, 0, 0
    for _, other in ipairs(partyPlayers()) do
        members = members + 1
        local floor = towerFloorOf(other)
        if floor and (not best or floor > best) then best = floor end
    end
    if best then
        for _, other in ipairs(partyPlayers()) do
            if towerFloorOf(other) == best then onIt = onIt + 1 end
        end
    end
    return best, onIt, members
end

local function myFloor()
    local ok, floor = pcall(TowerMod.floor)
    floor = ok and tonumber(floor) or nil
    return floor or towerFloorOf(Player)
end

local function inParty()
    return #partyPlayers() > 0
end

--==============================================================--
-- THE CHOICE
--==============================================================--

local function decide()
    local zone = baseZone()
    local inTower = zone == "Tower"
    local inRaid = RaidMod.raidZones[zone] == true
    local floor = inTower and myFloor() or nil
    local f = floor or 0
    local gate = gateOpen()
    local busy = raidBusy()
    local idle = idleFor()
    local idleDone = idle >= CFG.IDLE_MIN * 60
    local idleText = string.format("no raid for %s of %d:00", mmss(idle), CFG.IDLE_MIN)

    if not CFG.TOWER then
        if inTower then return "raid", "Auto Tower is OFF. Leaving the Tower for the raid." end
        if inRaid then return "raid", "In a raid. Finishing it." end
        return "raid", "Auto Tower is OFF: raid only."
    end

    -- Raid first: the gate opens, everyone goes, whatever the floor or role.
    if CFG.RAID_FIRST then
        if gate then
            return "raid", inTower and string.format("Raid first: gate open, leaving the Tower at floor %d.", f)
                or "Raid first: the raid gate is open."
        end
        if inRaid then return "raid", "Raid first: in a raid. Finishing it." end
    end

    if CFG.MODE ~= "party" then
        if inTower then
            if busy and f < CFG.GUARD_FLOOR then
                return "raid", string.format("Raids are busy and floor %d < %d.", f, CFG.GUARD_FLOOR)
            end
            if gate and f < CFG.COMMIT_FLOOR then
                return "raid", string.format("Gate open and floor %d < %d.", f, CFG.COMMIT_FLOOR)
            end
            if gate or busy then
                return "tower", string.format("Raid is on, but floor %d is worth finishing.", f)
            end
            return "tower", "Climbing the Tower."
        end
        if inRaid then return "raid", "In a raid. Finishing it." end
        if gate then return "raid", "The raid gate is open." end
        if busy then return "raid", "Raids are busy." end
        if idleDone then return "tower", "No raid for " .. CFG.IDLE_MIN .. " min. Going to the Tower." end
        return "raid", "Waiting at the gate, " .. idleText .. "."
    end

    if CFG.ROLE == "guardian" then
        if inTower then
            if busy and f < CFG.GUARD_FLOOR then
                return "raid", string.format("Raids are busy and floor %d < %d. Guardian joins.", f, CFG.GUARD_FLOOR)
            end
            return "tower", busy and string.format("Raids are busy, but floor %d is too good to leave.", f)
                or "Guarding the party run."
        end
        if inRaid then return "raid", "In a raid. Finishing it." end
        if busy then return "raid", "Raids are busy. Guardian joins." end
        return "tower", "Guardian goes back to the Tower."
    end

    -- Raider.
    local pf = partyFloor()
    local effWant = CFG.EFFICIENCY and pf ~= nil and (CFG.MILESTONES[pf] or CFG.MILESTONES[pf + 1]) or false
    if inTower then
        if effWant then return "tower", string.format("Efficiency: party is on floor %d.", pf) end
        if busy and f < CFG.GUARD_FLOOR then return "raid", "Raids are busy." end
        if gate then return "raid", "The raid gate is open." end
        if CFG.EFFICIENCY and pf and not idleDone then
            return "raid", string.format("Efficiency floor done (party on %d). Back to the raid.", pf)
        end
        return "tower", "In the party run. Leaving when the gate opens."
    end
    if inRaid then return "raid", "In a raid. Finishing it." end
    if effWant then return "tower", string.format("Efficiency: party reaches floor %d. Joining.", pf) end
    if gate then return "raid", "The raid gate is open." end
    if busy then return "raid", "Raids are busy." end
    if idleDone then return "tower", "No raid for " .. CFG.IDLE_MIN .. " min. Rejoining the Tower." end
    return "raid", "Waiting at the gate, " .. idleText .. "."
end

--==============================================================--
-- ACTIONS
--==============================================================--

local function apply(want)
    local zone = baseZone()
    local now = os.clock()
    if want == "raid" then
        if TowerMod.running() then TowerMod.stop("The Director sent us to the raid.") end
        if zone == "Tower" then
            if now - D.leftAt > CFG.LEAVE_RETRY then
                D.leftAt = now
                local ok, problem = pcall(Store.act, "towerLeave")
                log("leaving the Tower at floor " .. tostring(myFloor()) .. (ok and "" or (": " .. tostring(problem))))
            end
            return
        end
        if not RaidMod.running() and now - D.startAt > CFG.START_RETRY then
            D.startAt = now
            Hooks.fromDirector = true
            pcall(function()
                if zone == RaidMod.floor2Zone then RaidMod.start(2) else RaidMod.start(1) end
            end)
            Hooks.fromDirector = false
            if RaidMod.running() then log("raid started in " .. zone) end
        end
    elseif want == "tower" then
        if RaidMod.running() then RaidMod.stop("The Director sent us to the Tower.") end
        Hooks.towerMode = (CFG.MODE == "party" and CFG.ROLE == "guardian" and inParty()) and "party" or "solo"
        Hooks.rejoinOnly = CFG.MODE == "party" and CFG.ROLE == "raider"
        if not TowerMod.running() and now - D.startAt > CFG.START_RETRY then
            D.startAt = now
            Hooks.fromDirector = true
            pcall(TowerMod.start)
            Hooks.fromDirector = false
            log("tower started (" .. Hooks.towerMode .. (Hooks.rejoinOnly and ", rejoin only" or "") .. ")")
        end
    end
end

-- Guardian: before a milestone floor, wait at the door so the raiders can come in.
Hooks.holdDoor = function(floor)
    if not (D.on and CFG.MODE == "party" and CFG.ROLE == "guardian" and CFG.EFFICIENCY) then return false end
    floor = tonumber(floor)
    if not floor or not CFG.MILESTONES[floor + 1] then return false end
    if D.doorFloor ~= floor then
        D.doorFloor, D.doorSince = floor, os.clock()
        log(string.format("waiting at the door before floor %d", floor + 1))
    end
    local left = CFG.DOOR_WAIT - (os.clock() - D.doorSince)
    if left <= 0 then return false end
    local others = partyPlayers()
    local inside = 0
    for _, other in ipairs(others) do
        if towerFloorOf(other) == floor then inside = inside + 1 end
    end
    if #others > 0 and inside >= #others then return false end
    return true, string.format("Efficiency: waiting for the party, %d/%d inside, %ds left.",
        inside, #others, math.ceil(left))
end

-- Party invite to the Tower ("X wants to enter the Tower as a party").
-- Raider: yes, unless in a raid or the raid gate is open. Director off: only
-- while the Tower module runs.
Hooks.acceptInvite = function(towerRunning)
    if not D.on or D.dry then return towerRunning and not D.on end
    if CFG.MODE ~= "party" or not CFG.TOWER then return false end
    if RaidMod.raidZones[baseZone()] then return false end
    return not gateOpen()
end

local MOVERS = { raid = RaidMod, tower = TowerMod, afk = ExtraMods.afk }
local MOVER_NAMES = { raid = "Raid", tower = "Tower", afk = "AFK Farm" }

local stopAll, startDirector

local function isRunning(module)
    if type(module) ~= "table" or type(module.running) ~= "function" then return false end
    local ok, on = pcall(module.running)
    return ok and on == true
end

-- What to start again after a reload. nil: nothing (stopped by you).
local function setResume(name, towerMode)
    if D.resume == name and D.resumeTower == towerMode then return end
    D.resume, D.resumeTower = name, towerMode
    D.resumeAt = nil -- a choice made now wins over a pending resume
    saveSettings()
end

-- A Stop pressed by you: do not start it again after a reload.
Hooks.userStop = function(name)
    D.tripStopped = true -- a salvage trip does not start it again
    if name == nil or D.resume == name then setResume(nil) end
end

-- A script that walks is starting: every other one that walks stops. Started by
-- hand (not by the Director) while the Director is on: the Director stops too.
Hooks.claim = function(name)
    if not Hooks.fromDirector then D.tripStopped = true end
    if D.on and not Hooks.fromDirector then
        stopAll((MOVER_NAMES[name] or name) .. " was started by hand. Director stopped.")
        log("stopped: " .. tostring(name) .. " started by hand")
    end
    if not Hooks.fromDirector then
        setResume(name, name == "tower" and (Hooks.towerMode or "solo") or nil)
    end
    for other, module in pairs(MOVERS) do
        if other ~= name then pcall(module.stop, "Another script started.") end
    end
end

stopAll = function(text)
    D.on = false
    Hooks.towerMode, Hooks.rejoinOnly = nil, false
    D.want, D.candidate = nil, nil
    Hooks.director = false
    pcall(RaidMod.stop, text)
    pcall(TowerMod.stop, text)
    D.reason = text or "Stopped."
end

-- Runs always: records gate openings, even while the Director is off.
local function track()
    local ok, open = pcall(RaidMod.gateOpen)
    open = ok and open == true
    if open and not D.wasOpen then
        table.insert(D.openings, os.time())
        while #D.openings > 20 do table.remove(D.openings, 1) end
        log(string.format("raid gate opened (streak %d)", streak()))
        saveSettings()
    end
    D.wasOpen = open
    local zone = baseZone()
    if open or RaidMod.raidZones[zone] then
        D.lastRaidAt = os.time()
    end
end

--==============================================================--
-- SESSION TOTALS
-- The modules count on their own (the raid resets its numbers at every Start),
-- so only what was added since the last look is summed here.
--==============================================================--

local function bump(key, value)
    value = tonumber(value)
    if not value then return end
    local last = D.seen[key]
    local added = (last == nil or value >= last) and value - (last or 0) or value
    D.seen[key] = value
    D.stats[key] = (D.stats[key] or 0) + math.max(0, added)
end

local function countStats(dt)
    pcall(function()
        local raids, gear, runes = RaidMod.stats()
        bump("raids", raids) bump("gear", gear) bump("runes", runes)
    end)
    pcall(function()
        local runs, floors, deaths, best = TowerMod.stats()
        bump("towerRuns", runs) bump("floors", floors) bump("deaths", deaths)
        if tonumber(best) then D.stats.best = tonumber(best) end
    end)
    if ExtraMods.afk then pcall(function() bump("bosses", ExtraMods.afk.kills()) end) end
    for _, module in pairs(MOVERS) do
        if isRunning(module) then
            D.busyTime = D.busyTime + dt
            break
        end
    end
end

-- "Raid + Tower: TOWER", "AFK Farm", "Idle" ...
local function runningText()
    local parts = {}
    if D.on then
        table.insert(parts, (CFG.TOWER and "Auto: " or "Raid only: ") .. (D.want and string.upper(D.want) or "..."))
    else
        if isRunning(RaidMod) then table.insert(parts, "Raid") end
        if isRunning(TowerMod) then table.insert(parts, "Tower") end
    end
    if isRunning(ExtraMods.afk) then table.insert(parts, "AFK Farm") end
    if isRunning(ExtraMods.passive) then table.insert(parts, "Filling the tree") end
    if isRunning(ExtraMods.reforge) then table.insert(parts, "Reforging") end
    if D.paused then table.insert(parts, 1, D.paused) end
    return #parts > 0 and table.concat(parts, " + ") or nil
end

--==============================================================--
-- BAG REMINDER
-- 90% full or more: one message to the BAG Discord channel. Again when it is
-- completely full, and every BAG_REPEAT_MIN while it stays above 90%.
--==============================================================--

local function checkBag()
    local bag, now = D.bag, os.clock()
    if now - bag.checkedAt < 5 then return end
    bag.checkedAt = now
    local ok, used, size = pcall(RaidMod.bag)
    if not ok or not tonumber(used) or not tonumber(size) or size <= 0 then return end
    bag.used, bag.size = used, size
    local share, full = used / size, used >= size
    if share < CFG.BAG_REARM then
        bag.warned, bag.full = false, false
        return
    end
    if share < CFG.BAG_WARN then return end
    local again = bag.warned and now - bag.at >= CFG.BAG_REPEAT_MIN * 60
    if bag.warned and not again and not (full and not bag.full) then return end
    bag.warned, bag.full, bag.at = true, full, now

    local who = "?"
    pcall(function() who = RaidMod.who() end)
    local zone = baseZone()
    local floor = zone == "Tower" and myFloor() or nil
    local sent = false
    pcall(function()
        sent = RaidMod.notify("BAG", {
            author = { name = who },
            title = full and string.format("Bag FULL (%d/%d)", used, size)
                or string.format("Bag %d%% full (%d/%d)", math.floor(share * 100), used, size),
            description = string.format("%s\nNow: %s, at %s%s.",
                full and "Loot is no longer picked up. Sell or store items."
                    or "Almost full. Sell or store items soon.",
                runningText() or "idle", zone, floor and (" floor " .. floor) or ""),
            color = full and 0xDE5458 or 0xE8B85C,
        })
    end)
    log(string.format("bag %d/%d%s", used, size, sent and ", reminder sent to Discord" or ", no BAG link set"))
end

--==============================================================--
-- RESUME AFTER A RELOAD
--==============================================================--

local function resumeStep()
    if not D.resumeAt or os.clock() < D.resumeAt then return end
    if not Store.data or not (Me.zone or Store.zone) then
        D.resumeAt = os.clock() + 1 -- the game is still loading
        return
    end
    D.resumeAt = nil
    local what = D.resume
    if not what or not CFG.RESUME or D.on then return end
    for _, module in pairs(MOVERS) do
        if isRunning(module) then return end -- you started something yourself
    end
    log("resuming " .. what)
    if what == "director" then
        startDirector()
    elseif what == "raid" then
        RaidMod.start(baseZone() == RaidMod.floor2Zone and 2 or 1)
    elseif what == "tower" then
        Hooks.towerMode = (D.resumeTower == "party" and inParty()) and "party" or "solo"
        Hooks.rejoinOnly = false
        TowerMod.start()
    elseif what == "afk" and ExtraMods.afk then
        ExtraMods.afk.start()
    end
end

--==============================================================--
-- WEBSITE (Veza)
-- Every WEB_EVERY seconds: status, bag, gold, materials and session totals go to
-- WEB_URL/api/report. The item list only when it changed, or every WEB_ITEMS_EVERY.
-- WEB_URL and WEB_KEY live in the raid CONFIG; both empty = nothing is sent.
--==============================================================--

local Web = { busy = false, sentAt = -math.huge, itemsAt = -math.huge, itemsSig = nil,
    known = {}, failures = 0, EVERY = 30, ITEMS_EVERY = 600,
    iconQueue = {}, iconDone = {}, iconAt = 0, ICON_EVERY = 4, ICON_BATCH = 15 }
Web.sentAt = os.clock() - Web.EVERY + 6 -- first report a few seconds after loading
do
    local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
    pcall(function() Web.ItemUtil = require(Shared:WaitForChild("ItemUtil", 5)) end)
    pcall(function() Web.Items = require(Shared.Config.Items) end)
    pcall(function() Web.ItemText = require(Client:WaitForChild("UI", 5):WaitForChild("ItemText", 5)) end)
    pcall(function() Web.Assets = require(Shared:WaitForChild("Assets", 5)) end)
end

-- The icon name the game's bag shows for an item or a material, or nil.
function Web.iconOf(item)
    local ok, name = pcall(Web.ItemUtil.icon, item)
    return ok and type(name) == "string" and name ~= "" and name or nil
end

function Web.stackIconOf(key)
    local ok, name = pcall(Web.ItemUtil.stackIcon, key)
    return ok and type(name) == "string" and name ~= "" and name or nil
end

function Web.link()
    local ok, url, key = pcall(RaidMod.web)
    if not ok or type(url) ~= "string" or url == "" or type(key) ~= "string" or key == "" then return nil end
    return (string.gsub(url, "/+$", "")), key
end

local function englishName(value)
    if type(value) == "table" then value = value.en end
    return type(value) == "string" and value or nil
end

local function hexColor(color)
    if typeof(color) ~= "Color3" then return nil end
    return string.format("#%02X%02X%02X", math.floor(color.R * 255 + 0.5),
        math.floor(color.G * 255 + 0.5), math.floor(color.B * 255 + 0.5))
end

-- Cheap fingerprint of the inventory: which items, locked or not, + level.
function Web.itemSignature(data)
    local parts = {}
    for uid, item in pairs(type(data.items) == "table" and data.items or {}) do
        if type(item) == "table" then
            local lines = {}
            for _, line in ipairs(type(item.a) == "table" and item.a or {}) do
                if type(line) == "table" then table.insert(lines, tostring(line.id) .. "=" .. tostring(line.v)) end
            end
            local runes = {}
            for _, rune in ipairs(type(item.ru) == "table" and item.ru or {}) do table.insert(runes, tostring(rune)) end
            table.insert(parts, tostring(uid) .. ":" .. (item.lock and "L" or "") .. tostring(item.enh or 0)
                .. ":" .. table.concat(lines, ";") .. ":" .. table.concat(runes, ";"))
        end
    end
    table.sort(parts)
    local worn = {}
    for slot, uid in pairs(type(data.equip) == "table" and data.equip or {}) do
        table.insert(worn, tostring(slot) .. "=" .. tostring(uid))
    end
    table.sort(worn)
    return table.concat(parts, ",") .. "|" .. table.concat(worn, ",")
end

-- The item's tooltip as plain lines, without the name: kind, stats, set bonus...
function Web.itemLines(item, level)
    local list = {}
    if not Web.ItemText then return list end
    local ok, lines = pcall(Web.ItemText.item, item, "en", { level = level })
    if not ok or type(lines) ~= "table" then return list end
    for index, line in ipairs(lines) do
        if index > 1 and #list < 30 and type(line) == "table" and type(line[1]) == "string" then
            local text = string.gsub(string.gsub(line[1], "<[^<>]->", ""), "^%s*(.-)%s*$", "%1")
            if text ~= "" then table.insert(list, string.sub(text, 1, 160)) end
        end
    end
    return list
end

-- Rune keys socketed in an item.
function Web.itemRunes(item)
    local list = {}
    for _, rune in ipairs(type(item.ru) == "table" and item.ru or {}) do
        if type(rune) == "string" then table.insert(list, rune) end
    end
    return list
end

-- Runes in the passive tree: { [rune key] = count }.
function Web.treeRunes(data)
    local list = {}
    for _, rune in pairs(type(data.treeRunes) == "table" and data.treeRunes or {}) do
        if type(rune) == "string" then list[rune] = (list[rune] or 0) + 1 end
    end
    return list
end

function Web.itemList(data)
    local worn, list = {}, {}
    for _, uid in pairs(type(data.equip) == "table" and data.equip or {}) do worn[tostring(uid)] = true end
    local ItemUtil, Items = Web.ItemUtil, Web.Items
    for uid, item in pairs(type(data.items) == "table" and data.items or {}) do
        if type(item) == "table" then
            local rarity = Items and Items.RARITY and Items.RARITY[item.r]
            local name, damage, numbers
            if ItemUtil then
                local ok, text = pcall(ItemUtil.displayName, item, "en")
                if ok and type(text) == "string" then name = text end
                local fine, stats = pcall(ItemUtil.stats, item)
                if fine and type(stats) == "table" then
                    damage = tonumber(stats.weaponDmg)
                    numbers = {}
                    for stat, value in pairs(stats) do
                        if type(value) == "number" and value ~= 0 then numbers[tostring(stat)] = value end
                    end
                end
            end
            local base = type(item.b) == "table" and item.b or {}
            table.insert(list, {
                uid = tostring(uid),
                name = name or tostring(item.id or item.base or uid),
                r = item.r ~= nil and tostring(item.r) or nil,
                ri = type(rarity) == "table" and tonumber(rarity.idx) or nil,
                rn = type(rarity) == "table" and englishName(rarity.name) or nil,
                color = type(rarity) == "table" and hexColor(rarity.color) or nil,
                slot = base.slot ~= nil and tostring(base.slot) or nil,
                g = base.g ~= nil and tostring(base.g) or nil,
                enh = tonumber(item.enh) or 0,
                dmg = damage or 0,
                lock = item.lock and true or false,
                eq = worn[tostring(uid)] == true,
                ic = Web.iconOf(item),
                ln = Web.itemLines(item, data.level),
                ru = Web.itemRunes(item),
                sv = numbers,
            })
        end
    end
    return list
end

-- Names of materials the website does not know yet. Runes also get their kind.
function Web.matInfo(mats)
    local info, any = {}, false
    for key in pairs(mats) do
        if not Web.known[key] then
            local name, kind
            pcall(function() name = englishName(Web.Items.STACK[key].name) end)
            if Web.ItemText and (not name or string.sub(tostring(key), 1, 5) == "Rune_") then
                pcall(function()
                    local lines = Web.ItemText.stack(key, 1, "en")
                    local first, third = lines[1], lines[3] or lines[2]
                    if type(first) == "table" and type(first[1]) == "string" then
                        name = name or (string.gsub(first[1], "<[^<>]->", ""))
                    end
                    if type(third) == "table" and type(third[1]) == "string" then
                        kind = (string.gsub(third[1], "<[^<>]->", ""))
                    end
                end)
            end
            info[tostring(key)] = { n = name or tostring(key), k = kind, i = Web.stackIconOf(key) }
            any = true
        end
    end
    return any and info or nil
end

-- Special loot: the same as the SPECIAL Discord channel (god tier gear, weapons
-- from SPECIAL_DAMAGE up, god runes). Waits here until a report carried it;
-- a new one makes the next report go out within a few seconds.
Web.loot, Web.lootCount = {}, 0
Hooks.loot = function(entry, embed)
    if not Web.link() then return end
    Web.lootCount = Web.lootCount + 1
    local record = { at = os.time(), zone = baseZone() }
    if entry.rune then
        local lines = {}
        for line in string.gmatch(tostring(embed and embed.description or ""), "[^\n]+") do
            table.insert(lines, string.sub(line, 1, 160))
        end
        record.kind = "rune"
        record.id = string.format("rune:%s:%d:%d", tostring(entry.rune), record.at, Web.lootCount)
        record.name = (string.gsub(tostring(embed and embed.title or entry.rune), " x%d+$", ""))
        record.amount = tonumber(entry.amount) or 1
        record.ic = Web.stackIconOf(entry.rune)
        record.ln = lines
    else
        local drop = entry.drop
        local item = type(drop.item) == "table" and drop.item or {}
        local rarity = Web.Items and Web.Items.RARITY and Web.Items.RARITY[item.r]
        record.kind = "gear"
        record.id = "gear:" .. tostring(drop.uid)
        record.uid = tostring(drop.uid)
        record.name = drop.name ~= "" and drop.name or "Unknown item"
        record.dmg = tonumber(drop.damage) or 0
        record.r = item.r ~= nil and tostring(item.r) or nil
        record.rn = type(rarity) == "table" and englishName(rarity.name) or nil
        record.color = type(rarity) == "table" and hexColor(rarity.color) or nil
        record.ic = Web.iconOf(item)
        record.ln = Web.itemLines(item, type(Store.data) == "table" and Store.data.level or nil)
    end
    table.insert(Web.loot, record)
    while #Web.loot > 100 do table.remove(Web.loot, 1) end
    Web.sentAt = math.min(Web.sentAt, os.clock() - Web.EVERY + 3)
end

-- Commands from the website, handed out with the answer to a report: "lock",
-- "unlock" and "salvage". The game's lock request is a toggle, so "lock" is only
-- sent while the item is unlocked and "unlock" only while it is locked, and a
-- command id is never carried out twice.
Web.commands, Web.results, Web.doneIds = {}, {}, {}

function Web.lock(command)
    local function result(ok, why) return { id = command.id, ok = ok, why = why } end
    local want = command.kind == "lock"
    if command.kind ~= "lock" and command.kind ~= "unlock" then return result(false, "unknown command") end
    local data = Store.data
    local key, item
    for uid, value in pairs(type(data) == "table" and type(data.items) == "table" and data.items or {}) do
        if tostring(uid) == command.uid then key, item = uid, value break end
    end
    if type(item) ~= "table" then return result(false, "not in the bag any more") end
    if (item.lock and true or false) == want then return result(true, want and "already locked" or "already unlocked") end
    for _, worn in pairs(type(data.equip) == "table" and data.equip or {}) do
        if tostring(worn) == command.uid then return result(false, "equipped") end
    end
    local ok, done, problem = pcall(Store.act, "lock", { uid = key })
    if not (ok and done) then return result(false, "refused: " .. tostring(ok and problem or done)) end
    local deadline = os.clock() + 5
    while os.clock() < deadline do
        local now = data.items and data.items[key]
        if not now then return result(false, "item gone") end
        if (now.lock and true or false) == want then return result(true, nil) end
        task.wait(0.1)
    end
    return result(false, "no answer from the game")
end

-- One command at a time, in its own thread. Salvage commands are gathered for
-- one trip to the Blacksmith (see SALVAGE).
function Web.runCommands()
    for index = #Web.commands, 1, -1 do
        local command = Web.commands[index]
        if command.kind == "salvage" then
            table.remove(Web.commands, index)
            if Web.doneIds[command.id] then
                table.insert(Web.results, Web.doneIds[command.id])
            elseif not Web.salvageIds[command.id] then
                Web.salvageIds[command.id] = true
                table.insert(Web.salvage, command)
            end
        end
    end
    if Web.cmdBusy or #Web.commands == 0 then return end
    local command = table.remove(Web.commands, 1)
    local earlier = Web.doneIds[command.id]
    if earlier then -- sent again: only report the result again
        table.insert(Web.results, earlier)
        return
    end
    Web.cmdBusy = true
    task.spawn(function()
        local ok, answer = pcall(Web.lock, command)
        if not ok then answer = { id = command.id, ok = false, why = "error: " .. tostring(answer) } end
        Web.doneIds[command.id] = answer
        table.insert(Web.results, answer)
        log(string.format("website: %s %s %s%s", command.kind, command.uid, answer.ok and "done" or "failed",
            answer.why and (" (" .. answer.why .. ")") or ""))
        -- Tell the site soon, once the queue is done (not after every item of a bulk lock).
        if #Web.commands == 0 then Web.sentAt = math.min(Web.sentAt, os.clock() - Web.EVERY + 2) end
        task.wait(0.25)
        Web.cmdBusy = false
    end)
end

--------------------------------------------------------------------
-- SALVAGE FROM THE WEBSITE
-- The website sends one "salvage" command per item. They are broken down
-- together with the game's own salvage request, in batches of SMITH.batch.
-- First it is tried where we stand. If the game refuses, the character walks to
-- the Blacksmith the next time it is in Town with the raid gate closed: what
-- runs is stopped for the trip and started again afterwards.
-- Never salvages a locked or equipped item, a pet or a capsule.
--------------------------------------------------------------------

local SMITH = { zone = "Town", x = 445.8, y = 856.0, reach = 10, batch = 40, walkFor = 60 }
Web.salvage, Web.salvageIds = {}, {}
Web.salvageWalk = false    -- the game wants us at the Blacksmith
Web.salvageBusy = false
Web.salvageAt = -math.huge

function Web.salvageAnswer(command, ok, why)
    local answer = { id = command.id, ok = ok, why = why }
    Web.doneIds[command.id] = answer
    Web.salvageIds[command.id] = nil
    table.insert(Web.results, answer)
end

-- Takes the waiting commands; those that may not be salvaged get their answer.
-- Returns { command, key } for the rest.
function Web.salvageReady()
    local data = type(Store.data) == "table" and Store.data or {}
    local byText, worn = {}, {}
    for uid in pairs(type(data.items) == "table" and data.items or {}) do byText[tostring(uid)] = uid end
    for _, uid in pairs(type(data.equip) == "table" and data.equip or {}) do worn[tostring(uid)] = true end
    local ready, list = {}, Web.salvage
    Web.salvage = {}
    for _, command in ipairs(list) do
        local key = byText[command.uid]
        local item = key ~= nil and data.items[key]
        local capsule = false
        pcall(function() capsule = item and Web.ItemUtil.isCapsule(item) end)
        if type(item) ~= "table" then
            Web.salvageAnswer(command, false, "not in the bag any more")
        elseif item.lock then
            Web.salvageAnswer(command, false, "locked")
        elseif worn[command.uid] then
            Web.salvageAnswer(command, false, "equipped")
        elseif type(item.b) ~= "table" or item.b.g == "pet" or capsule then
            Web.salvageAnswer(command, false, "not equipment")
        else
            table.insert(ready, { command = command, key = key })
        end
    end
    return ready
end

-- Salvages in batches and waits until the items are gone. Returns what is left,
-- the game's last refusal, and whether anything was salvaged at all.
function Web.salvageBatches(list, size)
    local left, refusal, any, gained = {}, nil, false, {}
    for first = 1, #list, size do
        local batch, uids = {}, {}
        for index = first, math.min(#list, first + size - 1) do
            table.insert(batch, list[index])
            table.insert(uids, list[index].key)
        end
        local ok, accepted, answer = pcall(Store.act, "salvage", { uids = uids })
        if not ok then
            refusal = "error: " .. tostring(accepted)
        elseif not accepted then
            refusal = tostring(answer)
        elseif type(answer) == "table" then
            for mat, amount in pairs(answer) do
                if tonumber(amount) then gained[mat] = (gained[mat] or 0) + tonumber(amount) end
            end
        end
        local deadline = os.clock() + (ok and accepted and 5 or 1)
        while true do
            local items = Store.data and Store.data.items or {}
            local still = 0
            for _, entry in ipairs(batch) do
                if items[entry.key] then still = still + 1 end
            end
            if still == 0 or os.clock() > deadline then break end
            task.wait(0.1)
        end
        local items = Store.data and Store.data.items or {}
        for _, entry in ipairs(batch) do
            if items[entry.key] then
                table.insert(left, entry)
            else
                any = true
                Web.salvageAnswer(entry.command, true, nil)
            end
        end
        task.wait(0.3)
    end
    local parts = {}
    for mat, amount in pairs(gained) do table.insert(parts, "+" .. amount .. " " .. tostring(mat)) end
    table.sort(parts)
    if #parts > 0 then log("website: salvage gave " .. table.concat(parts, ", ")) end
    return left, refusal, any
end

-- Salvages what is ready. With `final` the leftovers fail; else they wait for
-- the trip to the Blacksmith. Returns true when the game refused everything.
function Web.salvageRun(final)
    local ready = Web.salvageReady()
    if #ready == 0 then return false end
    local count = #ready
    local left, refusal, any = Web.salvageBatches(ready, SMITH.batch)
    if #left > 0 and any then
        -- Some went through: maybe the batch was too big. Once more, smaller.
        left, refusal = Web.salvageBatches(left, 10)
        any = true
    end
    log(string.format("website: salvaged %d of %d items%s", count - #left, count,
        refusal and (" (game: " .. refusal .. ")") or ""))
    if #left > 0 and not any and not final then
        for _, entry in ipairs(left) do table.insert(Web.salvage, entry.command) end
        return true, refusal
    end
    for _, entry in ipairs(left) do
        Web.salvageAnswer(entry.command, false, "still in the bag" .. (refusal and (": " .. refusal) or ""))
    end
    Web.sentAt = math.min(Web.sentAt, os.clock() - Web.EVERY + 2) -- new item list soon
    return false
end

-- Walks to the Blacksmith, salvages, and starts again what ran before.
function Web.salvageTrip()
    local was = {
        director = D.on,
        raid = not D.on and isRunning(RaidMod),
        tower = not D.on and isRunning(TowerMod),
        afk = isRunning(ExtraMods.afk),
    }
    D.paused, D.tripStopped = "Salvaging", false
    pcall(RaidMod.stop, "Salvaging at the Blacksmith.")
    pcall(TowerMod.stop, "Salvaging at the Blacksmith.")
    if ExtraMods.afk then pcall(ExtraMods.afk.stop) end
    log(string.format("website: walking to the Blacksmith to salvage %d items", #Web.salvage))
    local arrived, why = false, "the raid gate opened"
    local deadline = os.clock() + SMITH.walkFor
    while os.clock() < deadline do
        if baseZone() ~= SMITH.zone then why = "left Town" break end
        if Me.dead then why = "died" break end
        if gateOpen() then break end
        local ok, there = pcall(TowerMod.walk, SMITH.x, SMITH.y, SMITH.reach)
        if not ok then why = tostring(there) break end
        if there then arrived = true break end
        task.wait(0.05)
    end
    pcall(TowerMod.halt)
    if arrived then
        task.wait(0.5)
        Web.salvageRun(true)
    else
        if os.clock() >= deadline then why = "the way was too long" end
        log("website: salvage trip stopped (" .. why .. "), trying again later")
    end
    D.paused = nil
    D.startAt = 0
    if not was.director and not D.tripStopped then
        Hooks.fromDirector = true
        if was.raid then
            pcall(RaidMod.start, 1)
        elseif was.tower then
            pcall(TowerMod.start)
        elseif was.afk then
            pcall(ExtraMods.afk.start)
        end
        Hooks.fromDirector = false
    end
end

-- Called from tick.
function Web.salvageStep()
    if Web.salvageBusy or #Web.salvage == 0 or D.dry then return end
    local now = os.clock()
    if Web.salvageWalk then
        if baseZone() ~= SMITH.zone or Me.dead or gateOpen() or now - Web.salvageAt < 20 then return end
    elseif now - Web.salvageAt < 5 then
        return
    end
    Web.salvageAt = now
    Web.salvageBusy = true
    task.spawn(function()
        local ok, problem
        if Web.salvageWalk then
            ok, problem = pcall(Web.salvageTrip)
        else
            local refused, reason
            ok, refused, reason = pcall(Web.salvageRun, false)
            problem = refused
            if ok and refused then
                Web.salvageWalk = true
                log("website: the game wants us at the Blacksmith (" .. tostring(reason)
                    .. "), going there the next time we are in Town")
            end
        end
        if not ok then
            D.paused = nil
            log("website: salvage error: " .. tostring(problem))
        end
        Web.salvageBusy = false
    end)
end

function Web.step()
    local now = os.clock()
    if Web.busy or now - Web.sentAt < Web.EVERY then return end
    local url, key = Web.link()
    local data = Store.data
    if not url or type(data) ~= "table" then return end
    Web.sentAt = now

    local mats = {}
    for name, amount in pairs(type(data.mats) == "table" and data.mats or {}) do
        if tonumber(amount) then mats[tostring(name)] = tonumber(amount) end
    end
    local stats = {}
    for name, value in pairs(D.stats) do stats[name] = value end
    stats.busyTime = math.floor(D.busyTime)

    local zone = baseZone()
    local body = {
        player = { id = Player.UserId, name = Player.Name, display = Player.DisplayName },
        class = data.class, level = data.level,
        zone = zone, floor = zone == "Tower" and myFloor() or nil,
        activity = runningText() or "Idle",
        bag = { used = D.bag.used, size = D.bag.size },
        gold = tonumber(data.gold), diamonds = tonumber(data.diamonds),
        mats = mats, stats = stats,
    }
    local named = table.clone(mats)
    local tree = Web.treeRunes(data)
    body.treeRunes = tree
    for rune in pairs(tree) do named[rune] = named[rune] or 0 end
    for _, item in pairs(type(data.items) == "table" and data.items or {}) do
        if type(item) == "table" then
            for _, rune in ipairs(Web.itemRunes(item)) do named[rune] = named[rune] or 0 end
        end
    end
    local info = Web.matInfo(named)
    body.matInfo = info
    local signature = Web.itemSignature(data)
    if signature ~= Web.itemsSig or now - Web.itemsAt >= Web.ITEMS_EVERY then
        body.items = Web.itemList(data)
    end
    if #Web.loot > 0 then
        body.loot = {}
        for index = 1, math.min(#Web.loot, 40) do body.loot[index] = Web.loot[index] end
    end
    if #Web.results > 0 then body.results = table.clone(Web.results) end

    local send = request or http_request or (type(http) == "table" and http.request)
    if type(send) ~= "function" then
        if not Web.noRequest then
            Web.noRequest = true
            log("website: this executor cannot send web requests")
        end
        return
    end
    local ok, json = pcall(HttpService.JSONEncode, HttpService, body)
    if not ok then
        log("website: could not encode the report: " .. tostring(json))
        return
    end
    Web.busy = true
    task.spawn(function()
        local fine, answer = pcall(send, {
            Url = url .. "/api/report",
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json", ["x-agent-key"] = key },
            Body = json,
        })
        local code = fine and type(answer) == "table" and tonumber(answer.StatusCode) or 0
        if code >= 200 and code < 300 then
            if Web.failures > 0 then log("website: reports arrive again") end
            Web.failures = 0
            if info then for name in pairs(info) do Web.known[name] = true end end
            if body.items then Web.itemsSig, Web.itemsAt = signature, os.clock() end
            -- Icons the site does not have yet.
            local read, reply = pcall(HttpService.JSONDecode, HttpService, tostring(answer.Body or ""))
            -- Loot the site stored is forgotten; without the loot table it is kept.
            if body.loot and read and type(reply) == "table" and reply.loot == true then
                local sent = {}
                for _, record in ipairs(body.loot) do sent[record] = true end
                for index = #Web.loot, 1, -1 do
                    if sent[Web.loot[index]] then table.remove(Web.loot, index) end
                end
            end
            if body.results then
                local sent = {}
                for _, entry in ipairs(body.results) do sent[entry] = true end
                for index = #Web.results, 1, -1 do
                    if sent[Web.results[index]] then table.remove(Web.results, index) end
                end
            end
            if read and type(reply) == "table" and type(reply.commands) == "table" then
                for _, command in ipairs(reply.commands) do
                    local cid = type(command) == "table" and tonumber(command.id)
                    if cid and type(command.uid) == "string" and type(command.kind) == "string" then
                        local queued = false
                        for _, other in ipairs(Web.commands) do
                            if other.id == cid then queued = true break end
                        end
                        if not queued and #Web.commands < 500 then
                            table.insert(Web.commands, { id = cid, kind = command.kind, uid = command.uid })
                        end
                    end
                end
            end
            if read and type(reply) == "table" and type(reply.needIcons) == "table" then
                for _, name in ipairs(reply.needIcons) do
                    if type(name) == "string" and not Web.iconDone[name] then Web.iconQueue[name] = true end
                end
            end
        else
            Web.failures = Web.failures + 1
            if Web.failures == 1 or Web.failures % 20 == 0 then
                -- Never logs the link or the key.
                log(string.format("website: report refused (code %d)%s", code,
                    code == 401 and ", WEB_KEY is not the AGENT_KEY of the site" or ""))
            end
        end
        Web.busy = false
    end)
end

--------------------------------------------------------------------
-- ICONS
-- The game draws an icon as a piece of a sprite sheet: Assets.sprites["I_" .. name]
-- = { sheet, x, y, w, h, ... } and Assets.sheets[sheet] = "rbxassetid://...".
-- The sheet is opened as an EditableImage, the piece is read and its pixels go to
-- WEB_URL/api/icons. Only icons the site asked for, a few at a time.
--------------------------------------------------------------------

local BASE64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

function Web.base64(data)
    local out, byte, sub = {}, string.byte, string.sub
    for i = 1, #data, 3 do
        local a, b, c = byte(data, i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local d1, d2, d3, d4 = n // 262144 % 64, n // 4096 % 64, n // 64 % 64, n % 64
        out[#out + 1] = sub(BASE64, d1 + 1, d1 + 1) .. sub(BASE64, d2 + 1, d2 + 1)
            .. (b and sub(BASE64, d3 + 1, d3 + 1) or "=") .. (c and sub(BASE64, d4 + 1, d4 + 1) or "=")
    end
    return table.concat(out)
end

function Web.openSheet(sheet)
    local AssetService = game:GetService("AssetService")
    local ok, image = pcall(function()
        return AssetService:CreateEditableImageAsync(Content.fromUri(sheet))
    end)
    if not (ok and image) then
        local again, other = pcall(function() return AssetService:CreateEditableImageAsync(sheet) end)
        if again and other then return other end
        return nil, tostring(image)
    end
    return image
end

-- { name, w, h, px } for each icon that could be read, { name, none = true } for
-- names the game has no picture for. Names whose sheet cannot be opened are left out.
function Web.cutIcons(names)
    local Assets = Web.Assets
    local images, list, problem = {}, {}, nil
    for _, name in ipairs(names) do
        local info = type(Assets) == "table" and type(Assets.sprites) == "table" and Assets.sprites["I_" .. name]
        local sheet = type(info) == "table" and type(Assets.sheets) == "table" and Assets.sheets[info[1]]
        if type(sheet) ~= "string" then
            table.insert(list, { name = name, none = true })
        else
            if images[sheet] == nil then
                local image, why = Web.openSheet(sheet)
                images[sheet] = image or false
                problem = problem or why
            end
            local image = images[sheet]
            local w, h = math.floor(tonumber(info[4]) or 0), math.floor(tonumber(info[5]) or 0)
            if image and w > 0 and h > 0 and w <= 512 and h <= 512 then
                local ok, pixels = pcall(function()
                    return image:ReadPixelsBuffer(Vector2.new(info[2], info[3]), Vector2.new(w, h))
                end)
                if ok and pixels then
                    table.insert(list, { name = name, w = w, h = h, px = Web.base64(buffer.tostring(pixels)) })
                else
                    problem = problem or tostring(pixels)
                end
            end
        end
    end
    for _, image in pairs(images) do
        if image then pcall(function() image:Destroy() end) end
    end
    return list, problem
end

function Web.iconStep()
    local now = os.clock()
    if Web.busy or Web.iconsOff or now - Web.iconAt < Web.ICON_EVERY or next(Web.iconQueue) == nil then return end
    local url, key = Web.link()
    local send = request or http_request or (type(http) == "table" and http.request)
    if not url or type(send) ~= "function" then return end
    Web.iconAt = now
    local names = {}
    for name in pairs(Web.iconQueue) do
        table.insert(names, name)
        if #names >= Web.ICON_BATCH then break end
    end
    for _, name in ipairs(names) do Web.iconQueue[name] = nil end
    Web.busy = true
    task.spawn(function()
        local ok, list, problem = pcall(Web.cutIcons, names)
        if not ok then list, problem = {}, tostring(list) end
        local read = 0
        for _, icon in ipairs(list) do
            if icon.px then read = read + 1 end
        end
        if read == 0 and #list < #names then
            -- The sheets cannot be opened here (executor or game rules): stop trying.
            Web.iconsOff = true
            log("website: icons cannot be read here: " .. tostring(problem))
        end
        if #list > 0 then
            local fine, json = pcall(HttpService.JSONEncode, HttpService, { icons = list })
            local answer
            if fine then
                fine, answer = pcall(send, {
                    Url = url .. "/api/icons",
                    Method = "POST",
                    Headers = { ["Content-Type"] = "application/json", ["x-agent-key"] = key },
                    Body = json,
                })
            end
            local code = fine and type(answer) == "table" and tonumber(answer.StatusCode) or 0
            if code >= 200 and code < 300 then
                for _, icon in ipairs(list) do Web.iconDone[icon.name] = true end
                if not Web.iconsLogged then
                    Web.iconsLogged = true
                    log(string.format("website: sending icons (%d in the first batch)", read))
                end
            else
                for _, icon in ipairs(list) do Web.iconQueue[icon.name] = true end -- try again later
                Web.iconFails = (Web.iconFails or 0) + 1
                log(string.format("website: icons refused (code %d)%s", code,
                    Web.iconFails >= 3 and ", icons stopped until the script is run again" or ""))
                if Web.iconFails >= 3 then Web.iconsOff = true end
            end
        end
        Web.busy = false
    end)
end

local function tick(dt)
    track()
    pcall(countStats, dt or 0)
    local ok, problem = pcall(checkBag)
    if not ok and not D.bagWarned then
        D.bagWarned = true
        log("bag check error: " .. tostring(problem))
    end
    local sent, trouble = pcall(Web.step)
    if not sent and not D.webWarned then
        D.webWarned = true
        log("website error: " .. tostring(trouble))
    end
    local ran, problem3 = pcall(Web.runCommands)
    if not ran and not D.cmdWarned then
        D.cmdWarned = true
        log("website command error: " .. tostring(problem3))
    end
    local broke, problem4 = pcall(Web.salvageStep)
    if not broke and not D.salvageWarned then
        D.salvageWarned = true
        log("website salvage error: " .. tostring(problem4))
    end
    local cut, problem2 = pcall(Web.iconStep)
    if not cut and not D.iconWarned then
        D.iconWarned = true
        log("website icon error: " .. tostring(problem2))
    end
    resumeStep()
    if not D.on or D.paused then return end
    local want, reason = decide()
    local now = os.clock()
    if want ~= D.candidate then
        D.candidate, D.candidateSince = want, now
    end
    D.reason = reason
    local urgent = want == "raid" and CFG.RAID_FIRST and gateOpen()
    if want ~= D.want and (D.want == nil or urgent or now - D.candidateSince >= CFG.SETTLE) then
        log(string.format("%s -> %s: %s", tostring(D.want or "start"), want, reason))
        D.want = want
    end
    if D.dry then
        pcall(RaidMod.stop, "Dry run.")
        pcall(TowerMod.stop, "Dry run.")
        return
    end
    if D.want then apply(D.want) end
end

--==============================================================--
-- WINDOW
--==============================================================--

pcall(function()
    local old = CoreGui:FindFirstChild("PE_RaidTowerDirector")
    if old then old:Destroy() end
end)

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
    blue = Color3.fromRGB(110, 160, 230),
}

local W = ExtraMods.reforge and 360 or 330
local FULL = next(ExtraMods) ~= nil
local HEADER = 40
local TABS = 34             -- tab bar under the header
local UIx = { connections = {}, minimized = false }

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
        TextSize = 12,
        TextColor3 = textColor,
        AutoButtonColor = true,
    })
    round(obj, 8)
    return obj
end

local Gui = make("ScreenGui", CoreGui, {
    Name = "PE_RaidTowerDirector",
    ResetOnSpawn = false,
    DisplayOrder = 999,
})

local Main = make("Frame", Gui, {
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -16, 0.5, 0),
    Size = UDim2.fromOffset(W, 400),
    BackgroundColor3 = THEME.window,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Active = true,
})
round(Main, 12)
make("UIStroke", Main, { Color = THEME.blue, Thickness = 1 })
local Scale = make("UIScale", Main, { Scale = 1 })

local Header = make("Frame", Main, {
    Size = UDim2.fromOffset(W, HEADER),
    BackgroundTransparency = 1,
    Active = true,
})
UIx.light = make("Frame", Header, {
    Position = UDim2.fromOffset(14, 16),
    Size = UDim2.fromOffset(8, 8),
    BackgroundColor3 = THEME.muted,
    BorderSizePixel = 0,
})
round(UIx.light, 4)
makeText(Header, FULL and "Pixel Empire" or "Raid + Tower", 30, 0, 170, HEADER, 15, THEME.text, true)
UIx.minimize = makeButton(Header, "-", W - 72, 7, 28, 26, THEME.card, THEME.muted)
UIx.close = makeButton(Header, "X", W - 38, 7, 28, 26, THEME.card, THEME.muted)

local Body = make("Frame", Main, {
    Position = UDim2.fromOffset(0, HEADER + TABS),
    Size = UDim2.fromOffset(W, 360),
    BackgroundTransparency = 1,
})

-- Decision card.
do
    local card = makeCard(Body, 10, 0, W - 20, 62)
    UIx.decision = makeText(card, "OFF", 12, 7, W - 44, 18, 14, THEME.gold, true)
    UIx.reason = makeText(card, D.reason, 12, 26, W - 44, 30, 12, THEME.text)
    UIx.reason.TextWrapped = true
    UIx.reason.TextYAlignment = Enum.TextYAlignment.Top
end

-- Facts.
local ROWS = { "Raid gate", "Raid busy", "No raid for", "My floor", "Party floor" }
UIx.values = {}
do
    local card = makeCard(Body, 10, 70, W - 20, 8 + #ROWS * 20)
    for index, name in ipairs(ROWS) do
        local y = 4 + (index - 1) * 20
        makeText(card, name, 12, y, 100, 20, 12, THEME.muted)
        local value = makeText(card, "--", 110, y, W - 142, 20, 12, THEME.text, true)
        value.TextXAlignment = Enum.TextXAlignment.Right
        UIx.values[name] = value
    end
end

local switches = {}
local y = 70 + 8 + #ROWS * 20 + 8

local function makeSwitch(parent, sy, title, getText, onClick)
    local card = makeCard(parent, 10, sy, W - 20, 32)
    local label = makeText(card, title, 12, 0, 170, 32, 12, THEME.text)
    local switch = makeButton(card, "", W - 128, 4, 104, 24, THEME.line, THEME.text)
    local function show()
        local text, on, color = getText()
        switch.Text = text
        switch.BackgroundColor3 = color or (on and THEME.green or THEME.line)
        switch.TextColor3 = (on or color) and THEME.goldText or THEME.text
    end
    show()
    switch.MouseButton1Click:Connect(function()
        onClick()
        saveSettings()
        for _, other in ipairs(switches) do other.show() end
    end)
    local entry = { card = card, label = label, show = show }
    table.insert(switches, entry)
    return entry
end

local function makeNumber(parent, sy, title, get, change)
    local card = makeCard(parent, 10, sy, W - 20, 32)
    local label = makeText(card, title, 12, 0, 170, 32, 12, THEME.text)
    local less = makeButton(card, "-", W - 128, 4, 28, 24, THEME.line, THEME.text)
    local value = makeText(card, tostring(get()), W - 98, 0, 44, 32, 14, THEME.gold, true)
    value.TextXAlignment = Enum.TextXAlignment.Center
    local more = makeButton(card, "+", W - 52, 4, 28, 24, THEME.line, THEME.text)
    less.MouseButton1Click:Connect(function() change(-1) value.Text = tostring(get()) saveSettings() end)
    more.MouseButton1Click:Connect(function() change(1) value.Text = tostring(get()) saveSettings() end)
    return { card = card, label = label }
end

makeSwitch(Body, y, "Auto Tower", function()
    return CFG.TOWER and "ON" or "OFF (raid only)", CFG.TOWER
end, function() CFG.TOWER = not CFG.TOWER end)
y = y + 38

makeSwitch(Body, y, "Raid first (leave Tower)", function()
    return CFG.RAID_FIRST and "ON" or "OFF", CFG.RAID_FIRST
end, function() CFG.RAID_FIRST = not CFG.RAID_FIRST end)
y = y + 38

makeSwitch(Body, y, "Mode", function()
    return CFG.MODE == "party" and "PARTY" or "SOLO", CFG.MODE == "party"
end, function() CFG.MODE = CFG.MODE == "party" and "solo" or "party" end)
y = y + 38

local roleRow = makeSwitch(Body, y, "Role (party)", function()
    if CFG.ROLE == "guardian" then return "GUARDIAN", true, THEME.blue end
    return "RAIDER", true, THEME.gold
end, function() CFG.ROLE = CFG.ROLE == "guardian" and "raider" or "guardian" end)
y = y + 38

local effRow = makeSwitch(Body, y, "Efficiency (85/90/95/100)", function()
    return CFG.EFFICIENCY and "ON" or "OFF", CFG.EFFICIENCY
end, function() CFG.EFFICIENCY = not CFG.EFFICIENCY end)
y = y + 38

local idleRow = makeNumber(Body, y, "Tower after no raid (min)", function() return CFG.IDLE_MIN end,
    function(by) CFG.IDLE_MIN = math.clamp(CFG.IDLE_MIN + by, 1, 60) end)
y = y + 38

local commitRow = makeNumber(Body, y, "Solo: finish Tower from floor", function() return CFG.COMMIT_FLOOR end,
    function(by) CFG.COMMIT_FLOOR = math.clamp(CFG.COMMIT_FLOOR + by * 5, 5, 100) end)
y = y + 38

makeSwitch(Body, y, "Debug mode", function()
    return CFG.DEBUG and "ON" or "OFF", CFG.DEBUG
end, function()
    CFG.DEBUG = not CFG.DEBUG
    if not CFG.DEBUG then D.simBusy, D.simQuiet, D.simGateUntil, D.dry = false, false, 0, false end
end)
y = y + 38

-- Debug tools.
local DEBUG_HEIGHT = 32 + 6 + 32 + 6 + 32 + 6 + 32 + 6 + 92
local DebugCard = make("Frame", Body, {
    Position = UDim2.fromOffset(0, y),
    Size = UDim2.fromOffset(W, DEBUG_HEIGHT),
    BackgroundTransparency = 1,
})
do
    makeSwitch(DebugCard, 0, "Simulate raid busy", function()
        return D.simBusy and "BUSY" or "OFF", D.simBusy, D.simBusy and THEME.red or nil
    end, function()
        D.simBusy = not D.simBusy
        if D.simBusy then D.simQuiet = false end
        log(D.simBusy and "DEBUG: raid busy simulated ON" or "DEBUG: raid busy simulated OFF")
    end)
    makeSwitch(DebugCard, 38, "Simulate gate open (60s)", function()
        local left = D.simGateUntil - os.clock()
        return left > 0 and ("OPEN " .. math.ceil(left) .. "s") or "OPEN IT", left > 0
    end, function()
        if D.simGateUntil > os.clock() then
            D.simGateUntil = 0
            log("DEBUG: gate simulation OFF")
        else
            D.simGateUntil = os.clock() + 60
            D.simQuiet = false
            log("DEBUG: gate open simulated for 60s")
        end
    end)
    makeSwitch(DebugCard, 76, "Simulate raid quiet (" .. CFG.IDLE_MIN .. " min)", function()
        return D.simQuiet and "QUIET" or "OFF", D.simQuiet, D.simQuiet and THEME.blue or nil
    end, function()
        D.simQuiet = not D.simQuiet
        if D.simQuiet then D.simBusy, D.simGateUntil = false, 0 end
        log(D.simQuiet and "DEBUG: raid quiet simulated ON (no gate, no busy, idle done)"
            or "DEBUG: raid quiet simulated OFF")
    end)
    makeSwitch(DebugCard, 114, "Dry run (decide, do not move)", function()
        return D.dry and "ON" or "OFF", D.dry
    end, function() D.dry = not D.dry end)
    local card = makeCard(DebugCard, 10, 152, W - 20, 86)
    UIx.debugLog = makeText(card, "", 8, 4, W - 36, 78, 11, THEME.muted)
    UIx.debugLog.TextWrapped = true
    UIx.debugLog.TextYAlignment = Enum.TextYAlignment.Top
    UIx.debugLog.TextTruncate = Enum.TextTruncate.None
    UIx.debugLog.Font = Enum.Font.Code
end

UIx.start = makeButton(Body, "Start", 10, y, W - 20, 42, THEME.gold, THEME.goldText)
UIx.start.TextSize = 14

--==============================================================--
-- TABS
-- One window: this page, and the raid and Tower windows moved in as pages.
--==============================================================--

local layout
local TAB_NAMES = { "home", "director", "raid", "tower" }
local TAB_TITLES = { home = "Home", director = FULL and "Auto" or "Director", raid = "Raid", tower = "Tower",
    afk = "AFK", reforge = "Forge", passive = "Tree" }
local TAB_MODULES = { raid = RaidMod, tower = TowerMod }
for _, name in ipairs({ "afk", "reforge", "passive" }) do
    if ExtraMods[name] then
        table.insert(TAB_NAMES, name)
        TAB_MODULES[name] = ExtraMods[name]
    end
end
local pages = {}
UIx.tabs = {}

do
    local gap = #TAB_NAMES > 4 and 4 or 6
    local width = math.floor((W - 20 - (#TAB_NAMES - 1) * gap) / #TAB_NAMES)
    for index, name in ipairs(TAB_NAMES) do
        local button = makeButton(Main, TAB_TITLES[name], 10 + (index - 1) * (width + gap), HEADER,
            width, 26, THEME.card, THEME.text)
        button.TextSize = #TAB_NAMES > 4 and 11 or 13
        button.MouseButton1Click:Connect(function()
            D.tab = name
            saveSettings()
            layout()
        end)
        UIx.tabs[name] = button
    end
end

-- The loot list of the raid page opens beside this window.
Hooks.placePanel = function(panel)
    UIx.panel = panel
    local at, size = Main.AbsolutePosition, Main.AbsoluteSize
    local width = panel.AbsoluteSize.X > 0 and panel.AbsoluteSize.X or 300
    local x = at.X - width - 8
    if x < 0 then x = at.X + size.X + 8 end
    panel.Position = UDim2.fromOffset(x, at.Y + size.Y / 2)
end
table.insert(UIx.connections, Main:GetPropertyChangedSignal("AbsolutePosition"):Connect(function()
    if UIx.panel and UIx.panel.Visible then Hooks.placePanel(UIx.panel) end
end))
table.insert(UIx.connections, Main:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
    if UIx.panel and UIx.panel.Visible then Hooks.placePanel(UIx.panel) end
end))

local function embed(name, module)
    local frame = type(module) == "table" and module.main
    if typeof(frame) ~= "Instance" then return end
    for _, button in ipairs(module.hide or {}) do button.Visible = false end
    for _, class in ipairs({ "UIScale", "UIStroke" }) do
        local child = frame:FindFirstChildOfClass(class)
        if child then child:Destroy() end
    end
    frame.BackgroundTransparency = 1
    frame.AnchorPoint = Vector2.zero
    local spot = UDim2.fromOffset(math.floor((W - frame.Size.X.Offset) / 2), HEADER + TABS - 6)
    frame.Position = spot
    frame.Parent = Main
    -- Its own header can still be dragged: the page stays where it is.
    table.insert(UIx.connections, frame:GetPropertyChangedSignal("Position"):Connect(function()
        if frame.Position ~= spot then frame.Position = spot end
    end))
    pages[name] = frame
end
for name, module in pairs(TAB_MODULES) do
    local ok, problem = pcall(embed, name, module)
    if not ok then warn("[PE DIRECTOR] tab " .. name .. ": " .. tostring(problem)) end
end

--==============================================================--
-- HOME
-- The main buttons of every tab on one page.
--==============================================================--

startDirector = function()
    if ExtraMods.afk then pcall(ExtraMods.afk.stop) end
    setResume("director")
    D.on = true
    Hooks.director = true
    D.want, D.candidate = nil, nil
    log(string.format("started: %s%s%s%s", CFG.TOWER and "" or "raid only, ", CFG.MODE,
        CFG.MODE == "party" and (" " .. CFG.ROLE) or "",
        CFG.MODE == "party" and CFG.EFFICIENCY and " efficiency" or ""))
end

local HOME_H = 438
local Home = make("Frame", Main, {
    Position = UDim2.fromOffset(0, HEADER + TABS),
    Size = UDim2.fromOffset(W, HOME_H),
    BackgroundTransparency = 1,
    Visible = false,
})
local home = { buttons = {} }

do
    local half = math.floor((W - 28) / 2)
    local quarter = math.floor((W - 20 - 16 - 24) / 4)

    -- What runs now.
    local card = makeCard(Home, 10, 0, W - 20, 78)
    home.now = makeText(card, "Idle", 12, 7, W - 44, 18, 14, THEME.gold, true)
    home.detail = makeText(card, "", 12, 27, W - 44, 46, 12, THEME.text)
    home.detail.TextWrapped = true
    home.detail.TextYAlignment = Enum.TextYAlignment.Top
    home.detail.TextTruncate = Enum.TextTruncate.None

    -- What this session brought in.
    local session = makeCard(Home, 10, 86, W - 20, 46)
    home.session1 = makeText(session, "", 12, 4, W - 44, 18, 12, THEME.text, true)
    home.session2 = makeText(session, "", 12, 23, W - 44, 18, 11, THEME.muted)

    -- A button that starts something, or stops it while it runs.
    local function action(x, y, width, title, isOn, toggle, primary)
        local button = makeButton(Home, title, x, y, width, 44, THEME.card, THEME.text)
        button.TextSize = 13
        button.TextWrapped = true
        button.MouseButton1Click:Connect(function()
            local ok, problem = pcall(toggle, isOn())
            if not ok then warn("[PE HOME] " .. tostring(problem)) end
            pcall(UIx.homeUpdate)
        end)
        table.insert(home.buttons, { button = button, title = title, isOn = isOn, primary = primary })
        return button
    end

    makeText(Home, "START", 14, 140, 200, 16, 11, THEME.muted, true)
    local function setTower(on)
        return function(running)
            if running then
                stopAll("Stopped from Home.")
                Hooks.userStop("director")
                log("stopped from Home")
                return
            end
            CFG.TOWER = on
            saveSettings()
            if not D.on then startDirector() end
        end
    end
    action(10, 158, half, "Raid + Tower", function() return D.on and CFG.TOWER end, setTower(true), true)
    action(18 + half, 158, half, "Raid only", function() return D.on and not CFG.TOWER end, setTower(false))
    action(10, 208, half, "Tower only", function() return isRunning(TowerMod) and not D.on end, function(running)
        if running then
            Hooks.userStop("tower")
            TowerMod.stop("Stopped from Home.")
            return
        end
        if D.on then stopAll("Tower only, started from Home.") end
        Hooks.towerMode = (CFG.MODE == "party" and inParty()) and "party" or "solo"
        Hooks.rejoinOnly = false
        TowerMod.start()
    end)
    if ExtraMods.afk then
        action(18 + half, 208, half, "AFK Farm", function() return isRunning(ExtraMods.afk) end, function(running)
            if running then
                Hooks.userStop("afk")
                ExtraMods.afk.stop()
            else
                ExtraMods.afk.start()
            end
        end)
    end

    -- Mode, role and efficiency.
    makeText(Home, "SETTINGS", 14, 260, 200, 16, 11, THEME.muted, true)
    local settings = makeCard(Home, 10, 278, W - 20, 56)
    home.settings = {}
    local function setting(index, title, getText, onClick)
        local x = 8 + (index - 1) * (quarter + 8)
        makeText(settings, title, x + 2, 4, quarter, 16, 11, THEME.muted)
        local button = makeButton(settings, "", x, 22, quarter, 26, THEME.line, THEME.text)
        button.MouseButton1Click:Connect(function()
            onClick()
            saveSettings()
            for _, entry in ipairs(switches) do entry.show() end
            pcall(UIx.homeUpdate)
        end)
        table.insert(home.settings, { button = button, getText = getText })
    end
    setting(1, "Mode", function()
        return CFG.MODE == "party" and "PARTY" or "SOLO", CFG.MODE == "party" and THEME.green
    end, function() CFG.MODE = CFG.MODE == "party" and "solo" or "party" end)
    setting(2, "Role", function()
        if CFG.MODE ~= "party" then return CFG.ROLE == "guardian" and "Guardian" or "Raider" end
        return CFG.ROLE == "guardian" and "GUARDIAN" or "RAIDER", CFG.ROLE == "guardian" and THEME.blue or THEME.gold
    end, function() CFG.ROLE = CFG.ROLE == "guardian" and "raider" or "guardian" end)
    setting(3, "Efficiency", function()
        return CFG.EFFICIENCY and "ON" or "OFF", CFG.EFFICIENCY and CFG.MODE == "party" and THEME.green
    end, function() CFG.EFFICIENCY = not CFG.EFFICIENCY end)
    setting(4, "Resume", function()
        return CFG.RESUME and "ON" or "OFF", CFG.RESUME and THEME.green
    end, function()
        CFG.RESUME = not CFG.RESUME
        if not CFG.RESUME then D.resumeAt = nil end
    end)

    -- Tools.
    makeText(Home, "TOOLS", 14, 342, 200, 16, 11, THEME.muted, true)
    local stopX, stopWidth = 10, W - 20
    if ExtraMods.passive then
        action(10, 360, half, "Fill passive tree", function() return isRunning(ExtraMods.passive) end,
            function(running)
                if running then ExtraMods.passive.stop() else ExtraMods.passive.start() end
            end)
        stopX, stopWidth = 18 + half, half
    end
    local stopEverything = makeButton(Home, "Stop everything", stopX, 360, stopWidth, 44, THEME.red, THEME.text)
    stopEverything.TextSize = 13
    stopEverything.MouseButton1Click:Connect(function()
        Hooks.userStop(nil)
        if D.on then
            stopAll("Stopped from Home.")
            log("stopped from Home")
        end
        for _, module in pairs({ RaidMod, TowerMod, ExtraMods.afk, ExtraMods.passive, ExtraMods.reforge }) do
            if type(module) == "table" and module.stop then pcall(module.stop, "Stopped from Home.") end
        end
        pcall(UIx.homeUpdate)
    end)
    local hint = makeText(Home, ExtraMods.passive and "Fill uses the focus chosen in the Tree tab. Everything else is in the other tabs."
        or "Everything else is in the other tabs.", 14, 410, W - 28, 28, 11, THEME.muted)
    hint.TextWrapped = true

    UIx.homeUpdate = function()
        if not Home.Visible then return end
        local running = runningText()
        local resumeIn = D.resumeAt and D.resume and math.max(0, math.ceil(D.resumeAt - os.clock()))
        local NAMES = { director = CFG.TOWER and "Raid + Tower" or "Raid only", raid = "Raid",
            tower = "Tower only", afk = "AFK Farm" }
        if resumeIn and not running then
            home.now.Text = string.format("Resuming %s in %ds", NAMES[D.resume] or D.resume, resumeIn)
            home.now.TextColor3 = THEME.blue
        else
            home.now.Text = running or "Idle"
            home.now.TextColor3 = running and THEME.green or THEME.gold
        end

        local s = D.stats
        local bag = D.bag
        local bagText = bag.size > 0 and string.format("bag %d/%d", bag.used, bag.size) or "bag --"
        home.session1.Text = string.format("Raids %d  |  Gear %d  |  Runes %d  |  %s",
            s.raids or 0, s.gear or 0, s.runes or 0, bagText)
        home.session1.TextColor3 = bag.size > 0 and bag.used / bag.size >= CFG.BAG_WARN and THEME.red or THEME.text
        local busy = math.floor(D.busyTime)
        home.session2.Text = string.format("Tower %d runs, %d floors, %d deaths%s%s  |  ran %d:%02d:%02d",
            s.towerRuns or 0, s.floors or 0, s.deaths or 0, s.best and (", best " .. s.best) or "",
            ExtraMods.afk and string.format("  |  AFK %d bosses", s.bosses or 0) or "",
            busy // 3600, busy // 60 % 60, busy % 60)

        local open, sim = gateOpen()
        local raidsBusy = raidBusy()
        local inTower = baseZone() == "Tower"
        local floor = inTower and myFloor() or nil
        local where = baseZone() .. (floor and (", floor " .. floor) or "")
        home.detail.Text = string.format("%s | gate %s | raids %s\n%s", where,
            open and (sim and "open (sim)" or "open") or "closed",
            raidsBusy and "busy" or string.format("%d/%d", math.min(streak(), 99), CFG.BUSY_COUNT),
            D.on and D.reason or "Pick what to run below.")

        for _, entry in ipairs(home.buttons) do
            local on = entry.isOn()
            entry.button.Text = on and ("Stop " .. string.lower(entry.title)) or entry.title
            entry.button.BackgroundColor3 = on and THEME.red or (entry.primary and THEME.gold or THEME.card)
            entry.button.TextColor3 = (entry.primary and not on) and THEME.goldText or THEME.text
        end
        for _, entry in ipairs(home.settings) do
            local text, color = entry.getText()
            entry.button.Text = text
            entry.button.BackgroundColor3 = color or THEME.line
            entry.button.TextColor3 = color and THEME.goldText or THEME.text
        end
    end
end

layout = function()
    local tab = (D.tab == "home" or D.tab == "director" or pages[D.tab]) and D.tab or "home"
    local startY = y + (CFG.DEBUG and DEBUG_HEIGHT or 0)
    DebugCard.Visible = CFG.DEBUG
    UIx.start.Position = UDim2.fromOffset(10, startY)
    Body.Size = UDim2.fromOffset(W, startY + 42 + 10)
    local height = HEADER + TABS + startY + 42 + 10
    if tab == "home" then
        height = HEADER + TABS + HOME_H + 10
    elseif tab ~= "director" then
        height = HEADER + TABS - 6 + pages[tab].Size.Y.Offset + 4
    end
    Body.Visible = tab == "director" and not UIx.minimized
    Home.Visible = tab == "home" and not UIx.minimized
    for name, frame in pairs(pages) do frame.Visible = name == tab and not UIx.minimized end
    for name, button in pairs(UIx.tabs) do
        local module = TAB_MODULES[name]
        local busy = name == "director" and D.on
        if module then
            local ok, on = pcall(module.running)
            busy = ok and on
        end
        local active = name == tab
        button.Visible = name == "home" or name == "director" or pages[name] ~= nil
        button.BackgroundColor3 = active and THEME.gold or THEME.card
        button.TextColor3 = active and THEME.goldText or (busy and THEME.green or THEME.text)
    end
    if UIx.panel and (tab ~= "raid" or UIx.minimized) then UIx.panel.Visible = false end
    Main.Size = UDim2.fromOffset(W, UIx.minimized and HEADER or height)
    local camera = workspace.CurrentCamera
    local screen = camera and camera.ViewportSize.Y or 0
    if screen > 0 then Scale.Scale = math.clamp((screen - 32) / height, 0.5, 1) end
    local party = CFG.MODE == "party"
    local tower = CFG.TOWER
    roleRow.label.TextColor3 = party and tower and THEME.text or THEME.muted
    effRow.label.TextColor3 = party and tower and THEME.text or THEME.muted
    commitRow.label.TextColor3 = tower and not party and not CFG.RAID_FIRST and THEME.text or THEME.muted
    idleRow.label.TextColor3 = tower and THEME.text or THEME.muted
end

UIx.start.MouseButton1Click:Connect(function()
    if D.on then
        stopAll("Stopped by you.")
        Hooks.userStop("director")
        log("stopped")
    else
        startDirector()
    end
end)

UIx.minimize.MouseButton1Click:Connect(function()
    UIx.minimized = not UIx.minimized
    Body.Visible = not UIx.minimized
    UIx.minimize.Text = UIx.minimized and "+" or "-"
    layout()
end)

UIx.close.MouseButton1Click:Connect(function()
    Gui:Destroy()
end)

do
    local dragInput, dragStart, startPosition
    Header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragInput, dragStart, startPosition = input, input.Position, Main.Position
        end
    end)
    table.insert(UIx.connections, UIS.InputChanged:Connect(function(input)
        if not dragInput then return end
        if input ~= dragInput and not (input.UserInputType == Enum.UserInputType.MouseMovement
            and dragInput.UserInputType == Enum.UserInputType.MouseButton1) then
            return
        end
        local delta = input.Position - dragStart
        Main.Position = UDim2.new(startPosition.X.Scale, startPosition.X.Offset + delta.X,
            startPosition.Y.Scale, startPosition.Y.Offset + delta.Y)
    end))
    table.insert(UIx.connections, UIS.InputEnded:Connect(function(input)
        if input == dragInput or input.UserInputType == Enum.UserInputType.MouseButton1 then
            dragInput = nil
        end
    end))
end

local function display()
    layout()
    pcall(UIx.homeUpdate)
    for _, entry in ipairs(switches) do entry.show() end
    UIx.light.BackgroundColor3 = D.on and THEME.green or THEME.muted
    UIx.start.Text = D.on and "Stop" or "Start"
    UIx.start.BackgroundColor3 = D.on and THEME.red or THEME.gold
    UIx.start.TextColor3 = D.on and THEME.text or THEME.goldText

    if D.on then
        local want = D.want and string.upper(D.want) or "..."
        if D.dry then want = "DRY RUN: would " .. want end
        UIx.decision.Text = want
        UIx.decision.TextColor3 = D.want == "tower" and THEME.blue or THEME.gold
        UIx.reason.Text = D.reason
    else
        -- Show what it would choose, so the rules can be checked while stopped.
        local ok, want, reason = pcall(decide)
        UIx.decision.Text = "OFF" .. (ok and (" (would " .. string.upper(want) .. ")") or "")
        UIx.decision.TextColor3 = THEME.muted
        UIx.reason.Text = ok and reason or "Press Start."
    end

    local open, sim = gateOpen()
    local left = 0
    pcall(function() left = tonumber(RaidMod.gateLeft()) or 0 end)
    UIx.values["Raid gate"].Text = sim and "OPEN (simulated)" or (open and ("OPEN " .. mmss(left)) or "closed")
    UIx.values["Raid gate"].TextColor3 = open and THEME.green or THEME.text

    local busy, simBusy = raidBusy()
    local n = streak()
    local last = D.openings[#D.openings]
    local reset = last and (CFG.BUSY_GAP_MIN * 60 - (os.time() - last)) or 0
    UIx.values["Raid busy"].Text = simBusy and "YES (simulated)"
        or string.format("%s %d/%d%s", busy and "YES" or "no", math.min(n, 99), CFG.BUSY_COUNT,
            n > 0 and (", ends in " .. mmss(reset)) or "")
    UIx.values["Raid busy"].TextColor3 = busy and THEME.red or THEME.text

    local idle, simQuiet = idleFor()
    UIx.values["No raid for"].Text = string.format("%s / %d:00%s", mmss(idle), CFG.IDLE_MIN,
        simQuiet and " (simulated)" or "")
    UIx.values["No raid for"].TextColor3 = idle >= CFG.IDLE_MIN * 60 and THEME.blue or THEME.text

    local inTower = baseZone() == "Tower"
    local mine = inTower and myFloor() or nil
    UIx.values["My floor"].Text = mine and tostring(mine) or (inTower and "?" or "not in the Tower")
    local pf, onIt, members = partyFloor()
    if CFG.MODE ~= "party" then
        UIx.values["Party floor"].Text = "solo"
    elseif members == 0 then
        UIx.values["Party floor"].Text = "no party"
    else
        UIx.values["Party floor"].Text = pf and string.format("%d (%d of %d there)%s", pf, onIt, members,
            CFG.MILESTONES[pf] and " *" or "") or ("nobody inside, " .. members .. " members")
    end

    if CFG.DEBUG then
        UIx.debugLog.Text = table.concat(D.lines, "\n")
    end
end

Gui.Destroying:Connect(function()
    stopAll("Closed.")
    for _, connection in ipairs(UIx.connections) do connection:Disconnect() end
    -- The raid and Tower modules clean up when their own windows go.
    for _, module in pairs(TAB_MODULES) do
        pcall(function() module.gui:Destroy() end)
    end
    saveSettings()
    saveLog(true)
end)

task.spawn(function()
    local last = os.clock()
    while Gui.Parent do
        local now = os.clock()
        local ok, problem = pcall(tick, now - last)
        last = now
        if not ok then
            log("error: " .. tostring(problem))
            warn("[PE DIRECTOR] " .. tostring(problem))
        end
        local shown, trouble = pcall(display)
        if not shown and not UIx.warned then
            UIx.warned = true
            warn("[PE DIRECTOR] display: " .. tostring(trouble))
        end
        saveLog()
        task.wait(0.5)
    end
end)

log("loaded, zone " .. baseZone())
if CFG.RESUME and D.resume then
    D.resumeAt = os.clock() + CFG.RESUME_DELAY
    log("will resume " .. D.resume .. " in " .. CFG.RESUME_DELAY .. "s (press Stop everything to cancel)")
end
print("[Pixel Empire] " .. (FULL and "All in One V1.1" or "Auto Raid + Tower V1.2") .. " loaded")
