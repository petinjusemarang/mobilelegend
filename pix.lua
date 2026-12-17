--==============================================================--
-- PIXEL EMPIRE | ALL IN ONE V3.3
-- Every script in one window, one tab each:
--   Home    : the main buttons (start raid / tower / both / AFK / sea / mining, party settings, fill tree)
--   Auto    : the Director (raid + Tower, solo or party, Auto Tower ON/OFF)
--   Raid    : Auto Raid V15.0        Tower   : Auto Tower V1.3
--             (V15.0: Raid tab switches "Join splinters" + "Open gates": Memory Shards)
--   AFK     : AFK Farm V2.6          Sea     : Sea Boss Farm V2.3 (+ ritual, mining, dodge, Safe Zones, Rahu)
--   Mine    : Auto Mine V1.5         Forge   : Auto Reforge V1.0
--             (switch "Statlock bosses": while mining, trips to every boss and mini-boss
--              of the whole map; Outer Port/Sunken/sea only with "Dangerous areas")
--   Tree    : Auto Passive V1.1      Ore     : Auto Ore Upgrade V1.4 (Bond Forge to a target, Retune with kept elements)
-- AFK Farm + sea: while the AFK Farm stands at its spot, a sea boss that is up or
-- about to come (or a ritual that is ready) sends it on a trip to the sea maps;
-- it comes back by itself (AFK tab, "Tidegrave + Aurelian bosses").
-- Only one script walks at a time: starting Raid, Tower, AFK, Sea or Mine stops the others.
-- After a reload or reconnect it resumes what was running (Home > Resume).
-- Bag 90% full or more: a reminder goes to the BAG Discord channel.
-- Walking (mining, sea, AFK travel, Town) uses the dash skill + Space on long straight paths.
-- SECRET: obfuscate this script before uploading it (Discord links inside).
--==============================================================--

local Hooks = { statStatus = nil, statNeedRead = nil, towerMode = nil, rejoinOnly = false, holdDoor = nil, acceptInvite = nil, placePanel = nil, claim = nil, userStop = nil, timerRows = nil, fromDirector = false, director = false }

local RaidMod = (function()
--==============================================================--
-- PIXEL EMPIRE | AUTO RAID V15.0
-- V15.0: Memory Shards. Switch "Join splinters": in Town it joins every 10 Memory
-- Splinters into a Memory Shard at the owl (raidSliver). Switch "Open gates": public
-- gate 1 closed and 1 shard in the bag -> opens it at the owl (raidOpen); after the
-- Prince falls (floor 2 offer, 60 s) and 2 shards -> opens gate 2 at the Seraph
-- (raid2Open), before the loot. Not enough shards: waits for others as before.
-- Raid loop, boss tracking, attack dodge and verified loot pickup
-- Gate of Darkness has two doors now: public and private (party). This script
-- only uses the PUBLIC one: it asks "raidEnter" (no "P"), waits away from the
-- gate while the public one is closed (standing on it lets the game walk us
-- into an open private room), and leaves a private room it ends up in.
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
local RaidRooms, Units
pcall(function() RaidRooms = require(ReplicatedStorage.Shared.Config.RaidRooms) end)
pcall(function() Units = require(ReplicatedStorage.Shared.Units) end)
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
    AUTO_SPLINTERS = true,     -- window switch: join 10 Memory Splinters into 1 Memory Shard at the owl in Town
    AUTO_OPEN = false,         -- window switch: open gate 1 (1 shard) and gate 2 (2 shards) when we have them
    OWL_REACH = 28,            -- this close to the owl / the Seraph before asking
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
local WINDOW_HEIGHT = 504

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
if (CONFIG.WEBHOOK_NORMAL or "") ~= "" or (CONFIG.WEBHOOK_SPECIAL or "") ~= "" then UI.discord.Visible = false end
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

-- Within this distance of gate 1 the game asks to enter by itself, and takes
-- the first open door. With the public one closed that is the private one.
function Gate.autoRadius()
    local radius = (tonumber(Raid.GATE_RADIUS) or 30) + (tonumber(Units and Units.INTERACT_RADIUS) or 20)
    return radius + 20
end

-- Our floor (1 or 2) when we stand in a private (party) raid room, else nil.
function Gate.privateFloor(zone)
    if RaidRooms and RaidRooms.PRIVATE and RaidRooms.key and RaidRooms.floor then
        local key = RaidRooms.key(zone)
        if key and RaidRooms.PRIVATE[key] then return RaidRooms.floor(zone), key end
        return nil
    end
    if zone == "O5P" then return 1, "P" end
    if zone == "RD2P" then return 2, "P" end
    return nil
end

-- In a private room: ask to leave it, every few seconds.
function Gate.leavePrivate(floor, key)
    local now = os.clock()
    if now - (Gate.leftAt or -math.huge) < 5 then return end
    Gate.leftAt = now
    local name = (floor == 2 and "raid2Leave" or "raidLeave") .. key
    local ok, accepted, reason = pcall(Store.request, name)
    print(string.format("[PE RAID] in a private room, %s: %s %s", name, tostring(ok and accepted),
        tostring(ok and reason or accepted)))
end

function Gate.isOpen(route)
    local attribute = (route == ROUTES[1] and Raid or Raid2).ATTR_UNTIL
    return type(attribute) == "string" and (getRemaining(attribute) or 0) > 0
end

--==============================================================--
-- MEMORY SHARDS (V15.0)
-- Join : "raidSliver" at the owl in Town, 10 splinters (safe in the bag) -> 1 shard.
-- Gate 1: "raidOpen" (the public door) at the owl, 1 shard, while it is closed.
-- Gate 2: "raid2Open" at the Seraph on floor 1, 2 shards, only while the floor 2
--         offer runs (R2Phase "offer": 60 s after the Prince falls).
-- Too few shards: nothing changes, it waits for someone else to open.
--==============================================================--

local Shard = { file = "pe_raidshard_" .. Player.UserId .. ".json", joinAt = 0, openAt = 0, open2At = 0,
    joined = 0, opened = 0, last = nil }

function Shard.load()
    pcall(function()
        if not isfile(Shard.file) then return end
        local saved = game:GetService("HttpService"):JSONDecode(readfile(Shard.file))
        if type(saved.join) == "boolean" then CONFIG.AUTO_SPLINTERS = saved.join end
        if type(saved.open) == "boolean" then CONFIG.AUTO_OPEN = saved.open end
    end)
end

function Shard.save()
    pcall(function()
        writefile(Shard.file, game:GetService("HttpService"):JSONEncode({
            join = CONFIG.AUTO_SPLINTERS, open = CONFIG.AUTO_OPEN }))
    end)
end
Shard.load()

function Shard.count(id)
    local mats = type(Store.data) == "table" and Store.data.mats
    return tonumber(type(mats) == "table" and mats[id]) or 0
end
function Shard.shards() return Shard.count(Raid.SHARD or "MemoryShard") end
function Shard.splinters() return Shard.count(Raid.SLIVER or "MemorySliver") end

-- Beside the owl in Town (its west side: away from the gate).
function Shard.owl()
    local x, y = 728, 992
    pcall(function()
        Shard.World = Shard.World or require(Client:WaitForChild("World", 1))
        for _, npc in pairs(Shard.World.map and Shard.World.map.npcs or {}) do
            if type(npc) == "table" and npc.id == (Raid.NPC or "VoidOwl") and tonumber(npc.x) then
                x, y = npc.x, npc.y
            end
        end
    end)
    return { x = x - 16, y = y }
end

-- One step towards a spot; true once there.
function Shard.walk(spot)
    local distance, dx, dy = distanceTo(spot)
    if distance == math.huge then
        releaseKeys()
        return false
    end
    if distance <= CONFIG.OWL_REACH then
        releaseKeys()
        return true
    end
    moveToward(dx, dy)
    return false
end

function Shard.ask(name)
    local ok, accepted, reason = pcall(Store.request, name)
    local answer = ok and reason or accepted
    Shard.last = string.format("%s: %s %s", name, tostring(ok and accepted), tostring(answer))
    print("[PE RAID] " .. Shard.last)
    return ok and accepted, answer
end

-- In Town, before gate 1: join splinters, open the gate. True while it uses the step.
function Shard.townStep()
    local now = os.clock()
    local join = CONFIG.AUTO_SPLINTERS and Shard.splinters() >= (tonumber(Raid.SLIVER_NEED) or 10)
        and now >= Shard.joinAt
    local open = CONFIG.AUTO_OPEN and not Gate.isOpen(ROUTES[1]) and Shard.shards() >= 1 and now >= Shard.openAt
    if not join and not open then return false end
    if not Shard.walk(Shard.owl()) then
        stage = join and "Joining splinters" or "Opening gate 1"
        setStatus(join and string.format("Walking to the owl: joining %d Memory Splinters.", Shard.splinters())
            or "Walking to the owl: opening gate 1 with a Memory Shard.", THEME.gold)
        return true
    end
    if join then
        local ok, reason = Shard.ask("raidSliver")
        if ok then
            Shard.joined = Shard.joined + 1
            Shard.joinAt = now + 3 -- the bag count follows a moment later
            setStatus("Joined 10 Memory Splinters into a Memory Shard.", THEME.green)
        else
            Shard.joinAt = now + 120 -- e.g. splinters not safe in the bag yet
            setStatus("Could not join the splinters (" .. tostring(reason) .. ").", THEME.gold)
        end
        return true
    end
    local ok, reason = Shard.ask("raidOpen")
    if ok then
        Shard.opened = Shard.opened + 1
        Shard.openAt = now + 15
        setStatus("Opened gate 1 with a Memory Shard.", THEME.green)
    else
        Shard.openAt = now + (reason == "raid_closing" and 5 or 30)
        setStatus("Could not open gate 1 (" .. tostring(reason) .. ").", THEME.gold)
    end
    return true
end

-- On floor 1 after the Prince: open gate 2 while its offer runs. True while it uses the step.
function Shard.gate2Step()
    if not CONFIG.AUTO_OPEN or getZone() ~= ROUTES[2].gate.zone then return false end
    local now = os.clock()
    if now < Shard.open2At or Shard.shards() < (tonumber(Raid2.COST) or 2) then return false end
    if workspace:GetAttribute(Raid2.ATTR_PHASE) ~= "offer" then return false end
    local seraph = type(Raid2.SERAPH) == "table" and Raid2.SERAPH or { x = 714, y = 472 }
    if not Shard.walk({ x = seraph.x, y = seraph.y }) then
        stage = "Opening gate 2"
        setStatus(string.format("Walking to the Seraph: opening gate 2 (%d shards).", Shard.shards()), THEME.gold)
        return true
    end
    local key = (RaidRooms and RaidRooms.key and RaidRooms.key(getZone())) or ""
    local ok, reason = Shard.ask("raid2Open" .. key)
    if ok then
        Shard.opened = Shard.opened + 1
        Shard.open2At = now + 15
        setStatus("Opened gate 2 with 2 Memory Shards.", THEME.green)
    else
        Shard.open2At = now + (reason == "raid2_not_ready" and 3 or 20)
        setStatus("Could not open gate 2 (" .. tostring(reason) .. ").", THEME.gold)
    end
    return true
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
    if Gate.privateFloor(zone) then
        floor = 1 -- started in a private room: leave it, then the public raid
    elseif floor == 1 and zone ~= "Town" and zone ~= ROUTES[1].boss.zone then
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

        -- A private (party) room: only the public raid is farmed. Leave it.
        local privateFloor, privateKey = Gate.privateFloor(currentZone)
        if privateFloor then
            releaseKeys()
            Loot.stop()
            stage = "Private room"
            setStatus("In the private (party) raid room. Leaving it for the public gate.", THEME.gold)
            Gate.leavePrivate(privateFloor, privateKey)
            task.wait(0.3)
            return
        end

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

        -- Gate 2 offer (60 s after the Prince falls): open it before the loot.
        if floor == 1 and currentZone == ROUTES[1].boss.zone and (Loot.collecting or floor1Clear)
            and Shard.gate2Step() then
            task.wait(CONFIG.MOVE_INTERVAL)
            return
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
                if Shard.townStep() then
                    task.wait(CONFIG.MOVE_INTERVAL)
                    return
                end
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
            -- Public gate closed: wait out of the game's reach, south of the gate.
            if currentZone == "Town" and not Gate.isOpen(ROUTES[1]) then
                target = { x = target.x, y = target.y + Gate.autoRadius() }
                distance, dx, dy = distanceTo(target)
                stage = "Waiting for gate 1"
                if distance <= 25 then
                    releaseKeys()
                    setStatus("Public gate closed. Waiting beside it (the party gate is never taken).", THEME.gold)
                    lastProgressPosition = nil
                    task.wait(0.2)
                    return
                end
            end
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

-- Memory Shards: join splinters, open the gates (V15.0).
do
    local function toggle(x, label, get, set)
        local card = makeCard(Body, x, 418, 136, 36)
        makeText(card, label, 10, 0, 76, 36, 11, THEME.text)
        local button = makeButton(card, "", 84, 5, 46, 26, THEME.line, THEME.text)
        button.TextSize = 12
        local function show()
            local on = get()
            button.Text = on and "ON" or "OFF"
            button.BackgroundColor3 = on and THEME.green or THEME.line
            button.TextColor3 = on and THEME.goldText or THEME.text
        end
        show()
        button.MouseButton1Click:Connect(function()
            set(not get())
            show()
            Shard.save()
        end)
    end
    toggle(10, "Join splinters", function() return CONFIG.AUTO_SPLINTERS end,
        function(v) CONFIG.AUTO_SPLINTERS = v end)
    toggle(154, "Open gates", function() return CONFIG.AUTO_OPEN end, function(v) CONFIG.AUTO_OPEN = v end)
end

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

print("[Pixel Empire] Auto Raid V15.0 module loaded")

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
-- PIXEL EMPIRE | AUTO TOWER V1.3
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
-- Dash (V1.3, CONFIG.SPRINT): outside the Tower (Town, the way to the keeper)
-- long straight walks use the dash skill and the dodge roll (Space).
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
    SPRINT = true,             -- dash (skill + Space) on long straight walks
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

--==============================================================--
-- SPRINT (dash while walking)
-- On a long straight piece of the path the dash skill of the class (E/R/Q,
-- e.g. the Ranger's roll) and the game's dodge roll (Space) carry us further
-- than walking. Only along the path the path finder found, and never past its
-- next corner, so a dash does not end in a wall. Sprint.allowed() says when
-- (not while fighting: then Space and the dash are kept for dodging).
--==============================================================--

local Sprint = { skills = 0, rolls = 0, skillAt = 0, rollAt = 0, busyUntil = 0, mods = nil }

function Sprint.allowed() return true end

function Sprint.modules()
    if Sprint.mods ~= nil then return Sprint.mods end
    local ok, mods = pcall(function()
        return {
            input = require(Client:WaitForChild("Input", 2)),
            ui = require(Client:WaitForChild("UI", 2)),
            skills = require(Shared.Config.Skills),
            classes = require(Shared.Config.Classes),
            units = require(Shared.Units),
        }
    end)
    if ok then
        pcall(function() mods.avatar = require(Client:FindFirstChild("Avatar")) end)
        Sprint.mods = mods
    else
        Sprint.mods = false
        Log.add("sprint: dash skill not usable: " .. tostring(mods))
    end
    return Sprint.mods
end

-- The dash skill of our class when it can be used now: { slot, distance }, or nil.
function Sprint.skill()
    local mods = Sprint.modules()
    if not mods then return nil end
    local found, ready
    local ok, problem = pcall(function()
        local data = Store.data or {}
        local class = mods.classes.list[data.class or "Novice"]
        for _, slot in ipairs({ "E", "R", "Q" }) do
            local id = (mods.avatar and mods.avatar.skillFor(slot)) or (class and class.skills[slot])
            local skill = id and mods.skills.list[id]
            if skill and skill.kind == "dash" then
                found = { slot = slot, id = id, mana = tonumber(skill.mana) or 0,
                    distance = mods.units.s(skill.distance or 16) * (tonumber(Player:GetAttribute("DashMult")) or 1) }
                break
            end
        end
        if found then
            local vitals = data.vitals
            ready = mods.ui.slotOpen(found.slot) and mods.ui.skillReady(found.slot)
                and not (vitals and tonumber(vitals.mp) and vitals.mp < found.mana)
        end
    end)
    if not ok and not Sprint.warned then
        Sprint.warned = true
        Log.add("sprint: " .. tostring(problem))
    end
    if found and Sprint.skillId ~= found.id then
        Sprint.skillId = found.id
        Log.add(string.format("sprint: dash skill %s on %s, %.0f far", tostring(found.id), found.slot, found.distance))
    end
    return ready and found or nil
end

-- Called by Nav.go while it walks from (px, py) straight to the corner (cx, cy).
-- keep: how far from the corner the dash must end (the arrive distance at the goal).
function Sprint.step(px, py, cx, cy, keep)
    if not CONFIG.SPRINT then return end
    local now = os.clock()
    if now < Sprint.busyUntil or Me.dead or World.loading then return end
    local dx, dy = cx - px, cy - py
    local length = math.sqrt(dx * dx + dy * dy)
    local room = length - math.max(keep or 0, 12)
    if room < 50 then return end
    local okAllowed, allowed = pcall(Sprint.allowed)
    if not (okAllowed and allowed) then return end
    dx, dy = dx / length, dy / length

    if now >= Sprint.skillAt then
        local skill = Sprint.skill()
        if skill and skill.distance <= room then
            Sprint.skillAt = now + 1 -- until the game shows the cooldown
            Sprint.busyUntil = now + 0.3
            Sprint.skills = Sprint.skills + 1
            local mods = Sprint.mods
            task.spawn(function()
                pcall(mods.input.useSkill, skill.slot,
                    { px + dx * skill.distance, py + dy * skill.distance }, true)
            end)
            return
        end
    end
    if room >= 50 and now >= Sprint.rollAt and now >= (tonumber(Me.dodgeReady) or 0) then
        Sprint.rollAt = now + 0.5
        Sprint.busyUntil = now + 0.3
        Sprint.rolls = Sprint.rolls + 1
        -- The roll goes where the walk keys and the phone stick point; the stick
        -- value counts at once, keys pressed this frame may not yet.
        task.spawn(function()
            local stick = Me.touch
            Me.touch = Vector2.new(dx, dy) * 100
            pcall(Me.dodge)
            Me.touch = stick
        end)
    end
end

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
        Sprint.step(px, py, point[1], point[2], Nav.index == #path and arrive or 0)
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

-- Dash while walking: only outside the Tower (in it Space is for dodging).
function Sprint.allowed()
    return getZone() ~= "Tower"
end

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

print("[Pixel Empire] Auto Tower V1.3 module loaded")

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
-- PIXEL EMPIRE | AFK FARM + BOSS ROUTE V2.6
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
-- Auto boss PORT (V1.8): only the bosses of Outer Port and Sunken; the maps past
-- Roman Port are left alone. PORT never switches to EASY by itself: a boss that
-- takes too long is only skipped.
-- Sea bosses (V1.9, All in One only): the switch "Tidegrave + Aurelian" on this
-- window sends the AFK Farm on trips to the bosses of Tidegrave Caverns and the
-- Aurelian Reef (the Sea tab does the fighting, with its own choices). Only with
-- Auto boss ON or PORT, so PORT is the four maps Outer Port, Sunken, Tidegrave
-- and Aurelian Reef.
--
-- Dash (V2.0, CONFIG.SPRINT): on long straight walks between maps the dash skill
-- of the class and the dodge roll (Space) are used to get there faster. Not
-- during a boss fight: then they are kept for dodging.
--
-- V2.1: Auto boss SEA+PORT (All in One) = PORT + the "Tidegrave + Aurelian
-- bosses" switch in one click: OFF -> ON -> EASY -> PORT -> SEA+PORT -> OFF.
--
-- V2.2 (All in One): switch "AFK spot" SUNKEN / AURELIAN. AURELIAN hands the AFK
-- Farm to the Sea page: it stands at the spot in the Aurelian Reef Shelf (UW1
-- 768.852, 853.416) and only fights the bosses of Tidegrave and Aurelian, once at
-- least 2 of them have spawned. The land bosses are left alone.
--
-- V2.3 (All in One): statlock trip for the Mine tab switch "Statlock bosses". While
-- mining, once the bosses of Rimeveil Abyss, The Crimson Deep and Ashveil Badlands
-- should all be up, the mining stops, Leefaan is read (Roman Port, through the
-- cave's back gate), and only when all three are up the three bosses are killed
-- (Stat Lock Stones). Then back to mining. See the STATLOCK TRIP section.
--
-- V2.4: the statlock maps are now Gilded Glass (O4), Mossbound (O6) and Duskhollow
-- (O7), one boss each. Their slots are the normal AFK Farm boss slots (flag
-- statlock); the AFK Farm still hunts these maps as before. During a trip only
-- these three maps are hunted. Route: Roman Port -> O4 -> O6 -> O7.
--
-- V2.5: statlock = every boss AND mini-boss. Outer Port and Sunken too with the Mine
-- tab switch "Dangerous areas". Trip when 2+ are up (or 1 and no other due soon); one
-- sweep along the row, the shorter side first; home by the Roman Port when next door.
-- The Town fountain may also use the paid warp (50,000 gold) when the free one is shut.
--
-- V2.6: statlock = every boss and mini-boss of the WHOLE map: W1-W6, E1-E6, S1-S6, N1-N6,
-- O1-O4, O6, O7 (Leefaan lists them all). Dangerous areas (Outer Port, Sunken; Tidegrave
-- and Aurelian go to the Sea page) still only with the Mine tab switch "Dangerous areas".
-- The trip finds its way over the gates of all maps (MAP_LINKS), the Waystones and the
-- Town fountain (shortest way first), visits each map at most once per trip and goes to
-- the nearest map with something up next.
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
    -- "sunken" = the spot above. "aurelian" (All in One only, V2.2): the Sea page stands
    -- at its spot in the Aurelian Reef and only fights the Tidegrave and Aurelian bosses,
    -- once at least 2 of them have spawned.
    SPOT = "sunken",
    AFK_DRIFT = 25,            -- walk back when pushed this far from the spot
    AUTO_BOSS = true,          -- start value of the switch in the window
    EASY_ONLY = false,         -- EASY: skip the bosses of the HARD maps below
    PORT_ONLY = false,         -- PORT: only the bosses of the HARD maps (Outer Port, Sunken)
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
    SPRINT = true,             -- dash (skill + Space) on long straight walks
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
    E5 = "Ashveil Badlands", S6 = "The Crimson Deep", N6 = "Rimeveil Abyss", CV1 = "Tidegrave Caverns",
    UW1 = "Aurelian Reef", O5 = "Lightless Realm",
    W1 = "Whisperwood", W2 = "Elderwood Deep", W3 = "Mirewood Bog", W4 = "Blightwood Wastes",
    W5 = "Coralhollow Reef", W6 = "Glimmerfen Hollows",
    E1 = "Sunscar Oasis", E2 = "Dunes of Khar", E3 = "Emberfall Caldera", E4 = "Bonebleach Barrens",
    E6 = "The Sunforge",
    S1 = "Fallen Outskirts", S2 = "Ashen Ruins", S3 = "Varn Necropolis", S4 = "Abyssal Rift",
    S5 = "Shardglow Caverns",
    N1 = "Frostvale Hills", N2 = "Glacier Pass", N3 = "Crown of Winter", N4 = "Skyreach Spires",
    N5 = "Starfall Isles",
    O1 = "Drumfield Carnival", O2 = "Candlewax Abbey", O3 = "Toppled Gameboard",
}
-- The gates between the maps (Shared.Maps warps, patch 2026-12-16). Nearly one long row:
--   Town - W1 - W2 - W3 - E1 - E2 - E3 - S1 - S2 - S3 - S4 - N1 - N2 - N3 - N4 - W4 - E4
--   - S5 - N5 - W5 - E5 - S6 - N6 - W6 - E6 - O1 - O2 - O3 - O4, then O4 - O6 - O7 and
--   O4 - Roman Port - Outer Port - Sunken. Town also has gates to W3, E2 and S1.
-- Besides: every map's Waystone leads to Town, Town's fountain to the Roman Port (or back
-- to the last Waystone), and the cave (CV1) has a back gate to the Roman Port.
local MAP_LINKS = {
    Town = { "W1", "W3", "E2", "S1" },
    W1 = { "Town", "W2" }, W2 = { "W1", "W3" }, W3 = { "W2", "E1", "Town" },
    E1 = { "W3", "E2" }, E2 = { "E1", "E3", "Town" }, E3 = { "E2", "S1" },
    S1 = { "E3", "S2", "Town" }, S2 = { "S1", "S3" }, S3 = { "S2", "S4" }, S4 = { "S3", "N1" },
    N1 = { "S4", "N2" }, N2 = { "N1", "N3" }, N3 = { "N2", "N4" }, N4 = { "N3", "W4" },
    W4 = { "N4", "E4" }, E4 = { "W4", "S5" }, S5 = { "E4", "N5" }, N5 = { "S5", "W5" },
    W5 = { "N5", "E5" }, E5 = { "W5", "S6" }, S6 = { "E5", "N6" }, N6 = { "S6", "W6" },
    W6 = { "N6", "E6" }, E6 = { "W6", "O1" },
    O1 = { "E6", "O2" }, O2 = { "O1", "O3" }, O3 = { "O2", "O4" }, O4 = { "O3", "O5", "O6", "RPT" },
    O5 = { "O4" }, O6 = { "O4", "O7" }, O7 = { "O6" },
    RPT = { "O4", "RP1" }, RP1 = { "RPT", "RP2" }, RP2 = { "RP1" },
}
-- Statlock trip (V2.6, All in One: Mine tab "Statlock bosses"): every boss and mini-boss
-- of the whole map. Outer Port and Sunken only with the Mine tab switch "Dangerous areas"
-- (StatOpts.danger, filled in by the build); Tidegrave and Aurelian are the Sea page's.
local STAT_WORLD = {
    "W1", "W2", "W3", "W4", "W5", "W6", "E1", "E2", "E3", "E4", "E5", "E6",
    "S1", "S2", "S3", "S4", "S5", "S6", "N1", "N2", "N3", "N4", "N5", "N6",
    "O1", "O2", "O3", "O4", "O6", "O7",
}
local STAT_SAFE = {}
for _, zone in ipairs(STAT_WORLD) do STAT_SAFE[zone] = true end
local STAT_RISKY = { RP1 = true, RP2 = true }
local StatOpts = {
    danger = function() return Hooks.statDanger ~= nil and Hooks.statDanger() == true end,
}
local function statDanger() return StatOpts ~= nil and StatOpts.danger() == true end
local STAT = setmetatable({}, { __index = function(_, zone)
    return STAT_SAFE[zone] or (statDanger() and STAT_RISKY[zone]) or nil
end })
local Stat = { trip = false, done = false, why = "", checkAt = 0, startedAt = 0, phase = nil, info = "" }
-- All in One only: { get, set } for the trips to the sea bosses (Tidegrave
-- Caverns, Aurelian Reef). Filled in by the build; the window then shows a switch.
local SeaLink = {
    get = function() return Hooks.seaLinkGet ~= nil and Hooks.seaLinkGet() end,
    set = function(on) if Hooks.seaLinkSet then Hooks.seaLinkSet(on) end end,
}
-- All in One only: { start, stop, running, status } of the Sea page as the AFK Farm
-- at the Aurelian spot (spot AURELIAN). Filled in by the build; the window then
-- shows the "AFK spot" switch.
local SeaAfk = {
    start = function() if Hooks.seaAfkStart then Hooks.seaAfkStart() end end,
    stop = function() if Hooks.seaAfkStop then Hooks.seaAfkStop() end end,
    running = function() return Hooks.seaAfkRunning ~= nil and Hooks.seaAfkRunning() end,
    status = function() if Hooks.seaAfkStatus then return Hooks.seaAfkStatus() end return "", "" end,
}
local function seaAfkOn() return SeaAfk ~= nil and SeaAfk.running() == true end
local function aurelian() return SeaAfk ~= nil and CONFIG.SPOT == "aurelian" end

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
        if type(saved.portOnly) == "boolean" then CONFIG.PORT_ONLY = saved.portOnly end
        if CONFIG.PORT_ONLY then CONFIG.EASY_ONLY = false end
        if saved.spot == "sunken" or saved.spot == "aurelian" then CONFIG.SPOT = saved.spot end
        if tonumber(saved.minMaps) then
            CONFIG.MIN_MAPS = math.clamp(math.floor(saved.minMaps), 1, #FARM - 1)
        end
    end)
end

function Settings.save()
    pcall(function()
        writefile(Settings.file, game:GetService("HttpService"):JSONEncode({
            autoBoss = CONFIG.AUTO_BOSS, easyOnly = CONFIG.EASY_ONLY, portOnly = CONFIG.PORT_ONLY, minMaps = CONFIG.MIN_MAPS,
            spot = CONFIG.SPOT }))
    end)
end

Settings.load()

local function stoppedText()
    if aurelian() then
        return "Press Start. It stands at the Aurelian Reef spot and goes out when 2 sea bosses are up."
    end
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
    -- V2.6: the other maps of the statlock trip, one boss and one mini-boss timer each
    -- (Leefaan: b T=600, m T=420). Not in the window (stat).
    for _, zone in ipairs(STAT_WORLD) do
        if not table.find(FARM, zone) then
            local spawns = Spawns[zone] or {}
            addSlot({ zone = zone, id = "boss", title = "Boss", cooldown = 600, stat = true }, spawns.bosses)
            addSlot({ zone = zone, id = "mini", title = "Mini-boss", mini = true, cooldown = 420, stat = true },
                spawns.miniBosses)
        end
    end
end

-- The slot of a monster id; the same id on two maps (BS146: E4 and S6 mini): the one of
-- the map we are on.
function Timer.slotFor(def)
    local slot = Timer.byDef[def or ""]
    if slot and slot.zone ~= getZone() then
        for _, other in ipairs(Timer.slots) do
            if other.zone == getZone() and table.find(other.defs, def) then return other end
        end
    end
    return slot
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
    if Stat.trip then return STAT[zone] == true end
    if CONFIG.PORT_ONLY then return HARD[zone] == true end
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
            if Hooks.timerRows then pcall(Hooks.timerRows, rows) end
            Timer.updatedAt = os.clock()
            -- The statlock maps that are up (boss or mini), once per change (to check the timers).
            local statRows = ""
            for _, row in ipairs(rows) do
                if type(row) == "table" and STAT[baseZone(row.z)] then
                    local b = type(row.b) == "table" and row.b.s or nil
                    local m = type(row.m) == "table" and row.m.s or nil
                    local bUp = b == "up" or b == "warn" or b == "ready"
                    local mUp = m == "up" or m == "warn"
                    if bUp or mUp then
                        statRows = statRows .. tostring(row.z) .. "(" .. (bUp and tostring(b) or "-")
                            .. "/" .. (mUp and tostring(m) or "-") .. ") "
                    end
                end
            end
            if statRows ~= (Timer.statRows or "") then
                Timer.statRows = statRows
                Log.add("statlock rows at " .. from .. ": " .. (statRows ~= "" and statRows or "none"))
            end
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

--==============================================================--
-- SPRINT (dash while walking)
-- On a long straight piece of the path the dash skill of the class (E/R/Q,
-- e.g. the Ranger's roll) and the game's dodge roll (Space) carry us further
-- than walking. Only along the path the path finder found, and never past its
-- next corner, so a dash does not end in a wall. Sprint.allowed() says when
-- (not while fighting: then Space and the dash are kept for dodging).
--==============================================================--

local Sprint = { skills = 0, rolls = 0, skillAt = 0, rollAt = 0, busyUntil = 0, mods = nil }

function Sprint.allowed() return true end

function Sprint.modules()
    if Sprint.mods ~= nil then return Sprint.mods end
    local ok, mods = pcall(function()
        return {
            input = require(Client:WaitForChild("Input", 2)),
            ui = require(Client:WaitForChild("UI", 2)),
            skills = require(Shared.Config.Skills),
            classes = require(Shared.Config.Classes),
            units = require(Shared.Units),
        }
    end)
    if ok then
        pcall(function() mods.avatar = require(Client:FindFirstChild("Avatar")) end)
        Sprint.mods = mods
    else
        Sprint.mods = false
        Log.add("sprint: dash skill not usable: " .. tostring(mods))
    end
    return Sprint.mods
end

-- The dash skill of our class when it can be used now: { slot, distance }, or nil.
function Sprint.skill()
    local mods = Sprint.modules()
    if not mods then return nil end
    local found, ready
    local ok, problem = pcall(function()
        local data = Store.data or {}
        local class = mods.classes.list[data.class or "Novice"]
        for _, slot in ipairs({ "E", "R", "Q" }) do
            local id = (mods.avatar and mods.avatar.skillFor(slot)) or (class and class.skills[slot])
            local skill = id and mods.skills.list[id]
            if skill and skill.kind == "dash" then
                found = { slot = slot, id = id, mana = tonumber(skill.mana) or 0,
                    distance = mods.units.s(skill.distance or 16) * (tonumber(Player:GetAttribute("DashMult")) or 1) }
                break
            end
        end
        if found then
            local vitals = data.vitals
            ready = mods.ui.slotOpen(found.slot) and mods.ui.skillReady(found.slot)
                and not (vitals and tonumber(vitals.mp) and vitals.mp < found.mana)
        end
    end)
    if not ok and not Sprint.warned then
        Sprint.warned = true
        Log.add("sprint: " .. tostring(problem))
    end
    if found and Sprint.skillId ~= found.id then
        Sprint.skillId = found.id
        Log.add(string.format("sprint: dash skill %s on %s, %.0f far", tostring(found.id), found.slot, found.distance))
    end
    return ready and found or nil
end

-- Called by Nav.go while it walks from (px, py) straight to the corner (cx, cy).
-- keep: how far from the corner the dash must end (the arrive distance at the goal).
function Sprint.step(px, py, cx, cy, keep)
    if not CONFIG.SPRINT then return end
    local now = os.clock()
    if now < Sprint.busyUntil or Me.dead or World.loading then return end
    local dx, dy = cx - px, cy - py
    local length = math.sqrt(dx * dx + dy * dy)
    local room = length - math.max(keep or 0, 12)
    if room < 50 then return end
    local okAllowed, allowed = pcall(Sprint.allowed)
    if not (okAllowed and allowed) then return end
    dx, dy = dx / length, dy / length

    if now >= Sprint.skillAt then
        local skill = Sprint.skill()
        if skill and skill.distance <= room then
            Sprint.skillAt = now + 1 -- until the game shows the cooldown
            Sprint.busyUntil = now + 0.3
            Sprint.skills = Sprint.skills + 1
            local mods = Sprint.mods
            task.spawn(function()
                pcall(mods.input.useSkill, skill.slot,
                    { px + dx * skill.distance, py + dy * skill.distance }, true)
            end)
            return
        end
    end
    if room >= 50 and now >= Sprint.rollAt and now >= (tonumber(Me.dodgeReady) or 0) then
        Sprint.rollAt = now + 0.5
        Sprint.busyUntil = now + 0.3
        Sprint.rolls = Sprint.rolls + 1
        -- The roll goes where the walk keys and the phone stick point; the stick
        -- value counts at once, keys pressed this frame may not yet.
        task.spawn(function()
            local stick = Me.touch
            Me.touch = Vector2.new(dx, dy) * 100
            pcall(Me.dodge)
            Me.touch = stick
        end)
    end
end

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
        Sprint.step(px, py, point[1], point[2], Nav.index == #path and arrive or 0)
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

-- The Town fountain to the Roman Port (Shared.Config.RomanPort, the game's own panel):
-- "free" after the offering at the Roman Port fountain (RpOpen / data.rpOpen), "paid"
-- (RETURN_COST, 50,000 gold a trip, the same rpGo) once the Roman Port was visited.
-- Returns the way, or nil and why not.
local PORT_FEE = 50000
pcall(function() PORT_FEE = tonumber(require(Shared.Config.RomanPort).RETURN_COST) or PORT_FEE end)
function Travel.portWarp()
    local data = type(Store.data) == "table" and Store.data or {}
    if Player:GetAttribute("RpOpen") == true or data.rpOpen == true then return "free" end
    if not (type(data.regions) == "table" and data.regions.RPT == true) then
        return nil, "the Roman Port was never visited: walk there once from the south"
    end
    if (tonumber(data.gold) or 0) < PORT_FEE then
        return nil, string.format("not enough gold for the paid warp (%d)", PORT_FEE)
    end
    return "paid"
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
        local way, why = Travel.portWarp()
        if not direct and not way then
            releaseKeys()
            setStatus("Cannot travel", "Fountain to the Roman Port: " .. tostring(why) .. ".")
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
    Log.add(string.format("%s still alive after %d s: skipped%s", target.name, CONFIG.BOSS_GIVE_UP,
        CONFIG.PORT_ONLY and " (PORT stays on)" or ", auto boss EASY (only Gilded Glass, Mossbound, Duskhollow)"))
    Hunt.avoid(target.slot, "still alive after " .. CONFIG.BOSS_GIVE_UP .. " s")
    Hunt.dead[target.key] = true
    Hunt.reset()
    Nav.reset()
    Dodge.clear()
    Dodge.enabled = false
    releaseKeys()
    if not CONFIG.EASY_ONLY and not CONFIG.PORT_ONLY and not Stat.trip then
        CONFIG.EASY_ONLY = true
        Settings.save()
        if UI.showAutoBoss then pcall(UI.showAutoBoss) end
    end
end

-- Dash while walking: not during a boss fight.
function Sprint.allowed()
    return Hunt.target == nil and not Dodge.enabled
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
        local slot = type(entity) == "table" and Timer.slotFor(entity.def)
        if type(entity) == "table" and entity.kind == "monster" and not Hunt.dead[key]
            and (slot or truthyFlag(entity.boss) or truthyFlag(entity.mini)) then
            local mini = truthyFlag(entity.mini) or (slot and slot.mini)
            local avoid = slot and slot.avoidUntil and os.clock() < slot.avoidUntil
            local x, y = entityPosition(entity)
            local gone = slot and Timer.isGone(slot, entity.def)
            local hard = not mini and not Timer.wanted(slot and slot.zone or getZone())
            if x and y and not avoid and not gone and not hard and (CONFIG.KILL_MINIS or Stat.trip or not mini) then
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
    Hunt.killedZone = getZone()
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
    if (zone == CONFIG.AFK_ZONE and not Stat.trip) or not Timer.zoneLive(zone) then return false end
    -- Only "due" left (an old timer ran out, no warn or spawn seen): just after a kill
    -- on this map we already see its arenas, so do not walk to the middle to wait.
    local sure = false
    for _, slot in ipairs(Timer.slots) do
        local state = slot.zone == zone and not slot.mini and Timer.state(slot)
        if state == "alive" or state == "soon" then sure = true end
    end
    if not sure and Hunt.killedAt and Hunt.killedZone == zone and now - Hunt.killedAt < 120 then
        for _, slot in ipairs(Timer.slots) do
            if slot.zone == zone and not slot.mini and Timer.isLive(slot) then
                slot.skipUntil = now + CONFIG.RECHECK
                Log.add("not waiting for " .. zone .. " " .. slot.title .. " (" .. Timer.state(slot) .. ", not announced)")
            end
        end
        Hunt.waitAt = nil
        return false
    end
    setStatus("Looking for the boss", (MAP_NAMES[zone] or zone) .. ", going to the middle of the map.")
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
        local slot = Timer.slotFor(data.def)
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
-- STATLOCK TRIP (V2.6, All in One: Mine tab "Statlock bosses")
-- Every boss and mini-boss drops Stat Lock Stones. V2.6: the whole map (STAT_WORLD, see
-- MAP_LINKS for how the maps hang together); Outer Port and Sunken only with the Mine tab
-- switch "Dangerous areas" (Tidegrave and Aurelian then go to the Sea page, see the Director).
-- While mining, the Director asks Stat.wants() (timers only, no walking):
--   2+ bosses/minis up (or due), or 1 up and nothing else due within STAT_BATCH s.
-- Then this trip:
--   1. read Leefaan (cave -> back gate -> Roman Port; elsewhere Waystone -> Town), unless
--      we already stand on a statlock map with fresh timers;
--   2. nothing up: done, back to mining;
--   3. else: always the nearest map (Route.plan: gates, Waystone, Town fountain) that still
--      has something up and was not visited on this trip. On each map: the bosses, then the
--      mini-boss (alive, announced or "ready" with a known spot, STAT_MINI_WAIT s at most);
--   4. home: next to the Roman Port walk there (Nerio is there), else the Waystone.
-- A death ends the trip.
--==============================================================--

local STAT_RECHECK = 120       -- at least this long between two Leefaan checks
local STAT_NOT_LISTED = 1800   -- timers this old (or never read): a check trip
local STAT_BATCH = 240         -- 1 up and another due within this: wait for both
local STAT_MINI_WAIT = 40      -- at a mini-boss spot that is "ready": wait this long at most

-- Ways out of a map for the route planner: { to, cost, how }, how = "gate", "waystone",
-- "confirm" (the cave's back gate), "rpGo" / "wsReturn" (Town's fountain). A cost of 1 is
-- about one walk across a map; the paid fountain (50,000 gold) costs more.
local Route = {}
local WAYSTONE_COST = 0.9

function Route.ways(zone)
    local list = {}
    for _, to in ipairs(MAP_LINKS[zone] or {}) do
        table.insert(list, { to = to, cost = 1, how = "gate" })
    end
    if zone == "Town" then
        local way = Travel.portWarp()
        if way then table.insert(list, { to = "RPT", cost = way == "free" and 1 or 2.5, how = "rpGo" }) end
        local back = Player:GetAttribute("WsReturn")
        back = type(back) == "string" and baseZone(back) or nil
        if back and back ~= "Town" and MAP_LINKS[back] and Travel.refused < 3 then
            table.insert(list, { to = back, cost = 1, how = "wsReturn" })
        end
    elseif zone == "CV1" then
        table.insert(list, { to = "RPT", cost = 1, how = "confirm" })
        table.insert(list, { to = "Town", cost = WAYSTONE_COST, how = "waystone" })
    elseif zone == "UW1" or MAP_LINKS[zone] then
        table.insert(list, { to = "Town", cost = WAYSTONE_COST, how = "waystone" })
    end
    return list
end

-- Shortest ways from a map: cost[zone], and first[zone] = the first way to take there.
function Route.plan(from)
    local cost, first, done = { [from] = 0 }, {}, {}
    while true do
        local best
        for zone, value in pairs(cost) do
            if not done[zone] and (not best or value < cost[best]) then best = zone end
        end
        if not best then break end
        done[best] = true
        for _, way in ipairs(Route.ways(best)) do
            local value = cost[best] + way.cost
            if value < (cost[way.to] or math.huge) then
                cost[way.to] = value
                first[way.to] = best == from and way or first[best]
            end
        end
    end
    return cost, first
end

function Stat.slots()
    local list = {}
    for _, slot in ipairs(Timer.slots) do
        if STAT[slot.zone] then table.insert(list, slot) end
    end
    return list
end

-- Up per Leefaan: spawned, announced, or "ready" (spawns as soon as someone comes).
local function statUp(slot)
    return slot.state == "up" or slot.state == "warn" or slot.state == "ready"
end

-- Worth a trip: a boss alive, announced or due (timer ran out); a mini-boss only when
-- alive or announced (a "ready" one is visited when we are on its map anyway).
local function statLive(slot)
    local state = Timer.state(slot)
    if state == "missing" then return false end
    if slot.mini then return state == "alive" or state == "soon" end
    return state == "alive" or state == "soon" or state == "due"
end

-- On its map: the same, plus a "ready" mini-boss with a known spot.
local function statHere(slot)
    if statLive(slot) then return true end
    return slot.mini and slot.x ~= nil and slot.state == "ready" and Timer.state(slot) ~= "missing"
end

local function statName(slot)
    return slot.zone .. (slot.mini and " mini" or (slot.id ~= "boss" and (" " .. slot.id) or ""))
end

-- Live slots now, and slots due within STAT_BATCH seconds.
function Stat.count()
    local now, up, soon = os.clock(), 0, 0
    for _, slot in ipairs(Stat.slots()) do
        if statLive(slot) then
            up = up + 1
        elseif slot.readyAt and slot.readyAt - now <= STAT_BATCH and Timer.state(slot) == "waiting"
            and not slot.mini then
            soon = soon + 1
        end
    end
    return up, soon
end

-- "up: O4, O6 mini | next O7 4:10" for logs and the Mine tab.
function Stat.summary()
    local now, up, nextSlot = os.clock(), {}, nil
    for _, slot in ipairs(Stat.slots()) do
        if statLive(slot) then
            table.insert(up, statName(slot))
        elseif slot.readyAt and Timer.state(slot) == "waiting" and (not nextSlot or slot.readyAt < nextSlot.readyAt) then
            nextSlot = slot
        end
    end
    local text = "none up"
    if #up > 6 then -- the whole map: keep it short
        text = string.format("%d up: %s +%d", #up, table.concat(up, ", ", 1, 6), #up - 6)
    elseif #up > 0 then
        text = "up: " .. table.concat(up, ", ")
    end
    if nextSlot then
        local left = math.max(0, math.ceil(nextSlot.readyAt - now))
        text = text .. string.format(" | next %s %d:%02d", statName(nextSlot), left // 60, left % 60)
    end
    return text
end

-- Asked by the Director while mining: is a trip (first a Leefaan check) worth it now?
function Stat.wants()
    if Stat.trip or os.clock() < Stat.checkAt then return false end
    if not Timer.updatedAt or os.clock() - Timer.updatedAt > STAT_NOT_LISTED then
        return true, "statlock timers not read yet (or old)"
    end
    local up, soon = Stat.count()
    if up >= 2 then return true, up .. " statlock bosses up (" .. Stat.summary() .. ")" end
    if up == 1 and soon == 0 then return true, "1 statlock boss up, no other soon (" .. Stat.summary() .. ")" end
    return false
end

-- What the Mine tab shows under the switch.
function Stat.status()
    if Stat.trip then return "On the trip: " .. tostring(Stat.phase) .. " | " .. Stat.summary() end
    local left = Stat.checkAt - os.clock()
    local text = Stat.summary()
    if left > 0 then text = text .. string.format(" | check in %d:%02d", left // 60, math.floor(left % 60)) end
    return text
end

function Stat.start()
    Stat.trip, Stat.done, Stat.why = true, false, ""
    Stat.startedAt, Stat.phase, Stat.miniAt = os.clock(), "check", nil
    Stat.visited = {} -- maps done on this trip: not again
    Log.add("statlock trip start at " .. place() .. (statDanger() and " (dangerous areas on)" or "")
        .. ": " .. Stat.summary())
end

function Stat.finish(why)
    Log.add("statlock trip done: " .. why .. " (" .. Stat.summary() .. ")")
    Stat.trip, Stat.done, Stat.why, Stat.phase = false, true, why, nil
    Stat.checkAt = math.max(Stat.checkAt, os.clock() + STAT_RECHECK)
    Hunt.reset()
    Nav.reset()
    Dodge.clear()
    Dodge.enabled = false
    releaseKeys()
    -- The loop stops here; the Director starts the mining again.
    running, touring = false, false
    session = session + 1
    setStatus("Statlock trip done", why)
end

-- Through a gate that asks for a confirm (the cave's back gate to the Roman Port).
function Stat.confirmGate(to)
    local map = World.map
    for index, warp in ipairs(map.warps or {}) do
        if type(warp) == "table" and warp.to == to and tonumber(warp.x) then
            local x, y, bounds = warp.x, warp.y, map.bounds
            if type(bounds) == "table" and tonumber(bounds[4]) then
                x = math.clamp(x, bounds[1] + 5, bounds[3] - 5)
                y = math.clamp(y, bounds[2] + 5, bounds[4] - 5)
            end
            setStatus("Statlock trip", string.format("Walking to the gate to %s, %.0f away.",
                MAP_NAMES[to] or to, distanceTo(x, y)))
            if (Nav.go(x, y, 20) or distanceTo(x, y) <= 40) and os.clock() - Travel.requestAt >= 3 then
                Travel.requestAt = os.clock()
                local ok, accepted, answer = pcall(Store.act, "gateGo", { i = index })
                Log.add(string.format("gateGo %d (%s) at %s: %s %s", index, to, place(),
                    tostring(ok and accepted), Log.describe(ok and answer or accepted)))
            end
            return true
        end
    end
    return false
end

-- One step towards a statlock map, the shortest way (Route.plan).
function Stat.travel(target)
    local zone = getZone()
    if zone == target then return true end
    setStatus("Statlock trip", "Going to " .. (MAP_NAMES[target] or target) .. ".")
    local _, first = Route.plan(zone)
    local way = first[target]
    if not way then
        Stat.finish("no way from " .. zone .. " to " .. target)
        return false
    end
    if Stat.wayShown ~= zone .. ">" .. target then
        Stat.wayShown = zone .. ">" .. target
        Log.add(string.format("statlock: %s -> %s, first %s to %s", zone, target, way.how, way.to))
    end
    if way.how == "gate" then
        Travel.walk(way.to)
    elseif way.how == "confirm" then
        if not Stat.confirmGate(way.to) then Travel.waystone() end
    elseif way.how == "waystone" then
        Travel.waystone()
    else -- in Town: the fountain
        setStatus("Statlock trip", way.how == "wsReturn"
            and ("Fountain: back to the Waystone of " .. tostring(MAP_NAMES[way.to] or way.to) .. ".")
            or (way.cost > 1 and ("Fountain: to the Roman Port (pays " .. PORT_FEE .. " gold).") or "Fountain: to the Roman Port."))
        if Nav.go(FOUNTAIN.x, FOUNTAIN.y, FOUNTAIN.reach) then
            Travel.request(way.how)
        end
    end
    return false
end

-- The next map: the nearest one (by Route.plan) that still has something up and was not
-- visited on this trip.
function Stat.nextStop(zone)
    local cost = Route.plan(zone)
    local best
    for _, slot in ipairs(Stat.slots()) do
        local z = slot.zone
        if z ~= zone and not Stat.visited[z] and cost[z] and statLive(slot)
            and (not best or cost[z] < cost[best]) then
            best = z
        end
    end
    if best and Stat.nextShown ~= best then
        Stat.nextShown = best
        Log.add(string.format("statlock: next %s (%.1f maps away) | %s", best, cost[best], Stat.summary()))
    end
    return best
end

-- A mini-boss of this map that is up or "ready": go to its spot and wait a little.
-- Returns true while busy with it.
function Stat.miniStep(zone)
    local now = os.clock()
    for _, slot in ipairs(Stat.slots()) do
        if slot.zone == zone and slot.mini and statHere(slot) then
            -- Its spot from the map's monster zones; unknown: the middle of the map.
            local x = slot.x or (World.map.w or 1536) / 2
            local y = slot.y or (World.map.h or 1536) / 2
            local distance = distanceTo(x, y)
            if distance > 60 then
                setStatus("Statlock trip", string.format("%s mini-boss: walking to its spot, %.0f away.", MAP_NAMES[zone] or zone, distance))
                Nav.go(x, y, 40)
                Stat.miniAt = nil
                return true
            end
            Stat.miniAt = Stat.miniAt or now
            local patience = (Timer.state(slot) == "alive" or Timer.state(slot) == "soon") and 120 or STAT_MINI_WAIT
            if now - Stat.miniAt < patience then
                releaseKeys()
                setStatus("Statlock trip", string.format("%s mini-boss: waiting at its spot (%d s).", MAP_NAMES[zone] or zone,
                    math.floor(patience - (now - Stat.miniAt))))
                return true
            end
            Stat.miniAt = nil
            slot.skipUntil = now + CONFIG.RECHECK
            Log.add("statlock: no mini-boss at its spot on " .. zone .. ", skipped")
        end
    end
    return false
end

function Stat.step(zone)
    if Stat.phase == "check" then
        -- Fresh timers from this trip: decide.
        if Timer.updatedAt and Timer.updatedAt >= Stat.startedAt then
            local up = 0
            for _, slot in ipairs(Stat.slots()) do
                if statUp(slot) and Timer.state(slot) ~= "missing" and (not slot.mini or slot.state ~= "ready") then
                    up = up + 1
                end
            end
            if up == 0 then
                Stat.finish("no statlock boss up (" .. Stat.summary() .. ")")
                return
            end
            Stat.phase = "hunt"
            Log.add("statlock: " .. up .. " up, going (" .. Stat.summary() .. ")")
            return
        end
        -- Already on a map of the trip with fresh timers: no need for Leefaan. (V2.6: with
        -- the whole map we may mine on a statlock map; old timers still need Leefaan.)
        if STAT[zone] and Timer.updatedAt and os.clock() - Timer.updatedAt < STAT_NOT_LISTED then
            Stat.phase = "hunt"
            return
        end
        if zone == "Town" or zone == "RPT" then
            if not Travel.askNpc() then
                if Travel.npcDone and not (Timer.updatedAt and Timer.updatedAt >= Stat.startedAt) then
                    Stat.checkAt = os.clock() + 600
                    Stat.finish("the boss timers could not be read (" .. tostring(Timer.reason) .. ")")
                end
            end
            return
        end
        if zone == "CV1" then
            if not Stat.confirmGate("RPT") then Travel.waystone() end
        else
            Travel.waystone()
        end
        return
    end

    if Stat.phase == "hunt" then
        if STAT[zone] and not Stat.visited[zone] then
            if Hunt.step(zone) or Stat.miniStep(zone) then return end
            Stat.visited[zone] = true
        end
        local stop = Stat.nextStop(zone)
        if stop then
            Stat.travel(stop)
            return
        end
        Stat.phase = "home"
        Log.add("statlock: nothing left on the map, going home from " .. zone)
    end

    -- Home: the Roman Port (Nerio, back to the cave) when it is next door, else the Waystone.
    if zone == "RPT" or zone == "Town" then
        Stat.finish("statlock bosses done")
        return
    end
    if table.find(MAP_LINKS.RPT, zone) then
        setStatus("Statlock trip", "Done, walking back to the Roman Port.")
        Travel.walk("RPT")
        return
    end
    setStatus("Statlock trip", "Done here, walking to the Waystone.")
    Travel.waystone()
end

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
    if Stat.trip then
        if fighting then Hunt.avoid(fighting, "died on the statlock trip") end
        Stat.finish("died at " .. place())
        return
    end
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

    if Stat.trip then
        Stat.step(zone)
        return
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
            CONFIG.PORT_ONLY and (SeaLink and SeaLink.get() == true and "SEA+PORT: " or "PORT: ") or CONFIG.EASY_ONLY and "EASY: " or "", Timer.liveMaps(), Timer.needMaps())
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
    if seaAfkOn() then SeaAfk.stop() end -- spot AURELIAN: the Sea page does the farming
    if Stat.trip then -- stopped during a statlock trip: no new trip right away
        Log.add("statlock trip stopped at " .. place())
        Stat.trip, Stat.phase = false, nil
        Stat.checkAt = math.max(Stat.checkAt, os.clock() + STAT_RECHECK)
    end
    running, touring = false, false
    session = session + 1
    Dodge.enabled = false
    Dodge.clear()
    releaseKeys()
    setStatus("Stopped", stoppedText())
end

local function startFarm(trip)
    if running then return end
    if Hooks.claim then Hooks.claim("afk") end
    -- "statlock" (All in One, from the Director while mining): only the statlock trip.
    if trip == "statlock" then Stat.start() else Stat.trip = false end
    -- Spot AURELIAN: the Sea page stands at the reef spot and fights the sea bosses.
    if aurelian() and not Stat.trip then
        if not seaAfkOn() then
            Log.add("start at the Aurelian spot (the Sea page does it)")
            SeaAfk.start()
        end
        return
    end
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
local SHOWN_SLOTS = 0 -- the statlock slots are not in the window
for _, slot in ipairs(Timer.slots) do if not slot.stat then SHOWN_SLOTS = SHOWN_SLOTS + 1 end end
local TIMER_HEIGHT = 30 + SHOWN_SLOTS * ROW_HEIGHT + 4 * 5 + 6
local WINDOW_WIDTH = 330
local HEADER_HEIGHT = 40
local SEA_ROW = SeaLink and 42 or 0 -- the switch for the sea bosses
local SPOT_ROW = SeaAfk and 42 or 0 -- the switch SUNKEN / AURELIAN
local WINDOW_HEIGHT = HEADER_HEIGHT + 62 + 8 + TIMER_HEIGHT + 8 + 34 + 8 + 34 + 8 + SEA_ROW + SPOT_ROW + 42 + 10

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
        if not slot.stat then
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
end

-- Hunt bosses, or only farm at the spot.
do
    local card = makeCard(Body, 10, 70 + TIMER_HEIGHT + 8, WINDOW_WIDTH - 20, 34)
    makeText(card, "Auto boss", 12, 0, 186, 34, 12, THEME.text)
    local switch = makeButton(card, "", 206, 5, 92, 24, THEME.line, THEME.text)
    -- ON = every map, EASY = only Gilded Glass, Mossbound, Duskhollow,
    -- PORT = only Outer Port and Sunken, SEA+PORT = PORT + trips to the Tidegrave
    -- and Aurelian bosses (All in One only: the sea switch below turned on).
    local function seaOn() return SeaLink ~= nil and SeaLink.get() == true end
    local function show()
        local easy = CONFIG.AUTO_BOSS and CONFIG.EASY_ONLY
        local port = CONFIG.AUTO_BOSS and CONFIG.PORT_ONLY
        switch.Text = not CONFIG.AUTO_BOSS and "OFF" or port and (seaOn() and "SEA+PORT" or "PORT")
            or easy and "EASY" or "ON"
        switch.BackgroundColor3 = not CONFIG.AUTO_BOSS and THEME.line or (easy or port) and THEME.gold or THEME.green
        switch.TextColor3 = CONFIG.AUTO_BOSS and THEME.goldText or THEME.text
    end
    show()
    UI.showAutoBoss = show
    -- Click: OFF -> ON -> EASY -> PORT -> SEA+PORT -> OFF (no SEA+PORT without the sea page)
    switch.MouseButton1Click:Connect(function()
        if not CONFIG.AUTO_BOSS then
            CONFIG.AUTO_BOSS, CONFIG.EASY_ONLY, CONFIG.PORT_ONLY = true, false, false
        elseif CONFIG.PORT_ONLY and SeaLink and not seaOn() then
            SeaLink.set(true) -- PORT -> SEA+PORT
        elseif CONFIG.PORT_ONLY then
            CONFIG.AUTO_BOSS, CONFIG.EASY_ONLY, CONFIG.PORT_ONLY = false, false, false
            if seaOn() then SeaLink.set(false) end -- SEA+PORT -> OFF
        elseif CONFIG.EASY_ONLY then
            CONFIG.EASY_ONLY, CONFIG.PORT_ONLY = false, true
            if seaOn() then SeaLink.set(false) end -- plain PORT first
        else
            CONFIG.EASY_ONLY = true
        end
        Log.add("auto boss " .. (not CONFIG.AUTO_BOSS and "off" or CONFIG.PORT_ONLY and (seaOn() and "sea+port" or "port")
            or CONFIG.EASY_ONLY and "easy" or "on"))
        if UI.showSea then pcall(UI.showSea) end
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

-- All in One: trips to the bosses of Tidegrave Caverns and the Aurelian Reef.
if SeaLink then
    local card = makeCard(Body, 10, 70 + TIMER_HEIGHT + 92, WINDOW_WIDTH - 20, 34)
    makeText(card, "Tidegrave + Aurelian bosses", 12, 0, 186, 34, 12, THEME.text)
    local switch = makeButton(card, "", 206, 5, 92, 24, THEME.line, THEME.text)
    local function show()
        local on = SeaLink.get() == true
        switch.Text = on and "ON" or "OFF"
        switch.BackgroundColor3 = on and THEME.green or THEME.line
        switch.TextColor3 = on and THEME.goldText or THEME.text
        if UI.showAutoBoss then pcall(UI.showAutoBoss) end -- PORT <-> SEA+PORT
    end
    show()
    UI.showSea = show
    switch.MouseButton1Click:Connect(function()
        local on = not (SeaLink.get() == true)
        SeaLink.set(on)
        Log.add("sea bosses (Tidegrave + Aurelian) " .. (on and "on" or "off"))
        show()
    end)
end

-- All in One: where to AFK. SUNKEN = the land route above, AURELIAN = the reef spot
-- (the Sea page, only the Tidegrave and Aurelian bosses, at least 2 up).
if SeaAfk then
    local card = makeCard(Body, 10, 70 + TIMER_HEIGHT + 92 + SEA_ROW, WINDOW_WIDTH - 20, 34)
    makeText(card, "AFK spot", 12, 0, 186, 34, 12, THEME.text)
    local switch = makeButton(card, "", 206, 5, 92, 24, THEME.line, THEME.text)
    local function show()
        local reef = CONFIG.SPOT == "aurelian"
        switch.Text = reef and "AURELIAN" or "SUNKEN"
        switch.BackgroundColor3 = reef and THEME.gold or THEME.green
        switch.TextColor3 = THEME.goldText
    end
    show()
    switch.MouseButton1Click:Connect(function()
        local wasOn = running or seaAfkOn()
        if wasOn then stopFarm() end
        CONFIG.SPOT = CONFIG.SPOT == "aurelian" and "sunken" or "aurelian"
        Log.add("AFK spot " .. CONFIG.SPOT)
        show()
        Settings.save()
        if wasOn then startFarm() else status = stoppedText() end
    end)
end

UI.start = makeButton(Body, "Start", 10, 70 + TIMER_HEIGHT + 92 + SEA_ROW + SPOT_ROW, WINDOW_WIDTH - 20, 42, THEME.gold, THEME.goldText)
UI.start.MouseButton1Click:Connect(function()
    if running or seaAfkOn() then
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
    local reefOn = seaAfkOn()
    local on = running or reefOn
    UI.light.BackgroundColor3 = on and THEME.green or THEME.muted
    if reefOn then
        local seaStage, seaStatus = SeaAfk.status()
        UI.stage.Text = "Aurelian: " .. tostring(seaStage)
        UI.status.Text = tostring(seaStatus)
    else
        UI.stage.Text = stage
        UI.status.Text = (not running and aurelian()) and stoppedText() or status
    end
    UI.kills.Text = Hunt.kills .. (Hunt.kills == 1 and " boss" or " bosses")
    UI.start.Text = on and "Stop" or "Start"
    UI.start.BackgroundColor3 = on and THEME.red or THEME.gold
    UI.start.TextColor3 = on and THEME.text or THEME.goldText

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
        if slot.label then
            slot.label.Text = slot.state == "up" and slot.def and Timer.bossName(slot.def) or slot.title
            slot.value.Text, slot.value.TextColor3 = slotText(slot)
        end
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

Hooks.afkSeaShow = function() if UI.showSea then UI.showSea() end end
-- The Mine tab shows the statlock timers under its switch.
Hooks.statStatus = function() return Stat.status() end
Hooks.statNeedRead = function() return Timer.updatedAt == nil end
print("[Pixel Empire] AFK Farm V2.6 module loaded")

return {
    start = startFarm,
    stop = function() if running or seaAfkOn() then stopFarm() end end,
    -- Spot AURELIAN: on while the Sea page farms there.
    running = function() return running or seaAfkOn() end,
    kills = function() return Hunt.kills end,
    -- On a boss tour or fighting (or at the Aurelian spot): no sea trip now.
    busy = function() return touring or Stat.trip or Hunt.target ~= nil or Hunt.lootUntil ~= nil or seaAfkOn() end,
    -- Sea trips only with Auto boss ON or PORT (OFF and EASY are for weak characters).
    seaOk = function() return CONFIG.AUTO_BOSS and not CONFIG.EASY_ONLY end,
    -- Statlock trip (Mine tab "Statlock bosses"): asked while mining.
    statWants = function() return Stat.wants() end,
    statStart = function() startFarm("statlock") end,
    statDone = function() return Stat.done and not running end,
    statTrip = function() return Stat.trip end,
    gui = Gui,
    main = Main,
    hide = { UI.minimize, UI.close },
}
end)()

local SeaMod = (function()
--==============================================================--
-- PIXEL EMPIRE | SEA BOSS FARM V2.3
-- Hunts the bosses, mini-bosses and roaming bosses of Tidegrave Caverns (CV1)
-- and the Aurelian Reef Shelf (UW1). Optionally also the eye monsters
-- (Goldvein Mole, Gilded Hippocamp) for Tialis' ritual.
--
-- Ritual (switch "Ritual"): once the ore in the bag plus what Tialis already
-- holds reaches 1,200 points, and there is a Golden Eye and a Sky-Gold Eye
-- (in the bag or already given), it walks to Tialis on the reef, offers just
-- enough (cheapest ore per point first, elemental ore never) and fights the
-- Crimson Devil-Ray Wyrm. A Wyrm woken by other players is fought too.
--   "Ritual: ore up to": the rarest ore it may give (default RARE). Ritual points
--   only come from ore: JOIN ONLY gives no ore, it only fights a Wyrm woken by
--   others (and gives the eyes when Tialis already has the 1,200 points).
--
-- Mining (switch "Mine while waiting"): while no boss is up or announced, it
-- mines in Tidegrave Caverns like mining.lua, also while a cave boss is due (near
-- its spot): the warn 10 s before the spawn stops the mining at once. Only a reef
-- boss makes it leave MINE_LEAD_AWAY seconds early. The ore goes to the ritual too.
--
-- In the All in One script it can also run as a trip of the AFK Farm (switch
-- "While AFK Farm"): the AFK Farm stays at its spot, a boss that is up or about
-- to come (or a ritual that is ready) sends it here, and when nothing is left
-- it goes back to the AFK Farm by itself.
--
-- V2.1 (All in One): AFK Farm spot AURELIAN. Started from the AFK Farm page, it
-- stands at AFK_SPOT in the Aurelian Reef and only goes out once AFK_MIN_BOSSES
-- bosses (cave boss, reef boss, roaming reef boss) have spawned; no minis, eye
-- monsters, ritual or mining. When none is left it walks back to the spot.
--
-- V2.2 (patch 2026-12-16):
--   * Safe Zones (Combat t="bsafe": 3 zones z, radius r, d s; "bsafeOff" by sid):
--     a big boss of the reef uses a skill, inside a zone that boss cannot hurt
--     us. It goes into the nearest zone it can reach in time (dash + roll on the
--     way), stands in its middle and leaves at "bsafeOff" or when it ends.
--   * Rahu (= the Crimson Devil-Ray Wyrm) dodge, from a logged fight: orb rings
--     (planned from "charge" 0.6 s early, its gap is safe), blade fans (boomerang
--     out and back), the guard ring wave (tgRing), the Bloodtide Whirlpools, and
--     the life link (tgLink/tgYou: walk out of the 480 x 270 box around it until
--     tgFree). While Rahu reflects shots (rwTele/rwOn .. rwOff) it stands out of
--     our attack range (REFLECT_RANGE), so no shot goes back to heal it.
--     V2.2b: the window is also seen from rsoak / rcatch (rwTele/rwOn never came in a
--     logged fight), and the shots it sends back (rshot) are dodged.
--     "DODGE" over Rahu = our hit missed (K.DODGE): gear, not position (Lumen runes
--     Foresight candles / glaze, Shadow seal work on Rahu since this patch).
--     Rahu's attacks carry src = our id: they were dropped as "ours" before.
--     V2.2f: RAHU_RETREAT = false: no walking away, it fights on (the log keeps HP and venom).
--     V2.2e: reads our venom (Client.Status): also leaves at RAHU_VENOM_MAX stacks, and
--     comes back only at RAHU_RETURN_HP with no venom left (HP jumps back up while it runs).
--     V2.2d: no dodge avoids the eddy, the bounced shots and the venoms: below
--     RAHU_RETREAT_HP it walks RAHU_SAFE_DIST away and heals up to RAHU_RETURN_HP.
--     Our HP goes into the dodge log during the fight.
--     V2.2c: WYRM_RANGE 170 -> 100. The auto skills aim at the nearest monster within 170
--     of us, so at 140-170 from Rahu they often hit reef monsters or nothing. floodGo
--     (6-7 s before the flood) walks to the arena middle, where the coral pockets are.
--   * RAHU_ONLY (the separate script autorahu.lua): only the ritual and Rahu.
--     Walks to the reef, offers at Tialis (ore up to the "Ritual" switch, COMMON
--     there), fights and dodges. Not enough points: mines in the cave (switch
--     "Mine while waiting"); no eyes or Tialis resting: waits at Tialis.
--
-- V2.3: Roman Port bridge walked with the analog touch stick on a computed lane (it got
-- stuck there); the Town fountain may use the paid warp (50,000 gold). All in One: statlock
-- trip from the Mine tab ("Dangerous areas" on): startFarm("stat") hunts every boss,
-- mini-boss and roaming boss of both sea maps, no ritual, no mining; Link.statWants().
--
-- How it finds bosses:
--   * the boss timers, read at Leefaan in Town like the AFK farm of autofull.lua
--     (the sea maps are timed zones: one boss slot per map, every 20-25 min after
--     a kill, plus a roaming slot on the reef). They count down by themselves
--     and are read again after REREAD seconds when nothing is due;
--   * the "Boss" remote: t="warn" 10 s before a spawn, with zone and x/y,
--     t="spawn", t="dead", t="pre" (a big boss in 1 minute);
--   * bosses it sees (they are visible from far away);
--   * spots learned from both, saved in pe_seaboss_spots.json, patrolled when
--     nothing is known.
-- It fights like the AFK script: the game attacks by itself, the script keeps
-- BOSS_RANGE away and walks through the corpse spot after the kill (also when
-- others killed it first), without stopping there.
-- Dodge (switch "Dodge attacks"): the red marks, waves, safe zones and gaps of
-- the sea bosses and most attacks of the Wyrm (see DODGE below). Projectiles are
-- not dodged yet. Files: seaboss_dodge.txt (each attack kind once, and how far
-- from the edge we were when it hit) and seaboss_events.txt (raw attack events).
--
-- Dash (V1.6, switch "Dash while walking"): on long straight walks (travel,
-- mining, patrol, loot) the dash skill of the class and the dodge roll (Space)
-- are used to get there faster. Not while fighting or while attacks are on the
-- ground: then they are kept for dodging.
--
-- V1.7: a sea boss that Leefaan calls "ready" appears the moment someone walks
-- into its map, so "ready" counts as up: the trip goes there at once. No warn
-- within 20 s of walking in = someone else killed it, it is dropped for the trip.
--
-- V1.8: the cave and reef walls stop our shots. In a fight the line to the boss
-- is checked with the game's own Collision:clearLine; when a wall is in the way
-- it walks to the nearest spot around the boss with a clear line (or closer when
-- there is none), and it never backs off behind a wall (CONFIG.SIGHT).
--
-- Travel: Town -> fountain (wsReturn, or rpGo) -> Nerio -> CV1 -> gate -> UW1.
-- The sea Waystone is not touched on purpose (a detour for nothing).
-- Log: seaboss_log.txt. Do not run it together with another walking script.
--==============================================================--

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local VIM = game:GetService("VirtualInputManager")
local UIS = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local Player = Players.LocalPlayer
local Client = Player:WaitForChild("PlayerScripts"):WaitForChild("Client")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local Me = require(Client:WaitForChild("Me"))
local Store = require(Client:WaitForChild("Store"))
local World = require(Client:WaitForChild("World"))
local Entities = require(Client:WaitForChild("Entities"))
local Net = require(Shared.Net)
local Mobs = require(Shared.Config.SeaCaveMobs)
local MiningDefs = require(Shared.Config.MiningDefs)
local Ritual = require(Shared.Config.GW03Defs)

--==============================================================--
-- CONFIG
--==============================================================--

local CONFIG = {
    MAPS = "both",             -- "both", "cave" (CV1) or "reef" (UW1); window switch
    KILL_MINIS = true,
    EYE_MOBS = true,           -- also Goldvein Mole and Gilded Hippocamp (eyes)
    ROAMING = true,            -- also the roaming reef bosses

    BOSS_RANGE = 110,          -- distance kept from a boss (the game cannot aim past 185)
    BOSS_RANGE_SLACK = 14,     -- back off once it is this much closer
    SIGHT = true,              -- walls stop our shots: keep a clear line to the boss (V1.8)
    SIGHT_WIDTH = 3,           -- half width of a shot for the wall check
    SIGHT_CLOSE = 35,          -- no clear spot around the boss: walk this close to it
    FIGHT_STALL = 120,         -- the target loses no health this long: skip it
    GIVE_UP = 600,             -- still alive after this many seconds: skip it
    SKIP_FOR = 1200,           -- seconds a skipped boss is left alone
    DEATH_LIMIT = 2,           -- deaths against one boss before it is skipped
    LOOT_TIME = 15,            -- at most this long walking over the drops
    LOOT_PASS = 12,            -- walk through the corpse spot (no stop there)
    LOOT_FAR = 1600,           -- a boss killed by others: pass its spot when it is this close
    WARN_FRESH = 90,           -- a warn/spawn event is worth a trip for this long
    SPOT_VISIT = 150,          -- seconds before a learned spot is patrolled again
    SWITCH_MAP = 300,          -- "both": nothing seen for this long, try the other map

    MIN_LEVEL = 800,
    NERIO = { id = "CaveGuide", x = 1170, y = 660, reach = 50 },   -- Roman Port
    FOUNTAIN = { x = 640, y = 630, reach = 80 },                   -- Town
    GATE_REACH = 40,           -- the game allows 52 from a confirm gate

    EVENT_SAMPLES = 40,        -- Combat events written per kind (seaboss_events.txt)

    -- Dodge of sea boss and Wyrm attacks (window switch "Dodge attacks").
    DODGE = true,
    DODGE_MARGIN = 10,         -- distance kept from the edge of an attack
    DODGE_LEAD = 0.25,         -- be out this many seconds before the hit (lag)
    DODGE_HORIZON = 3.2,       -- plan this many seconds ahead
    SHELTER = true,            -- go into a boss's Safe Zone (follows the "Dodge attacks" switch)
    REFLECT_RANGE = 250,       -- Rahu reflects shots: stand this far (our attacks reach 185)
    LINK_PAD = 45,             -- Rahu's life link: this far out of its 480 x 270 box
    -- Rahu hurts with things no dodge avoids: its basic eddy (225 around it, every 2 s),
    -- our own shots it bounces back (K.REFLECT) and two venoms that a new hit renews
    -- for 10 s. Below RETREAT_HP of our max HP it walks SAFE_DIST away from Rahu (no
    -- eddy, no shots, so nothing renews the venom) and comes back at RETURN_HP (V2.2d).
    RAHU_RETREAT = false,      -- false: never walk away from Rahu, fight on (V2.2f); HP/venom still logged
    RAHU_RETREAT_HP = 0.7,     -- one undertow took 88% in a logged fight: leave early
    RAHU_RETURN_HP = 0.95,     -- and only with no venom left (V2.2e)
    RAHU_VENOM_MAX = 5,        -- this many Rahu's Venom stacks (1% max HP/s each): leave too
    RAHU_SAFE_DIST = 320,
    RAHU_RETREAT_MAX = 45,     -- HP not back after this many seconds: back in at 0.8
    RAHU_ONLY = false,         -- autorahu.lua: only Tialis' ritual and Rahu

    -- Boss timers: only Leefaan in Town tells them. Read at the start, then the
    -- slots count down by themselves and the Boss events correct them.
    READ_TIMERS = true,        -- window switch
    REREAD = 1200,             -- read again after this many seconds, when nothing is due
    NPC_REACH = 55,
    BOSS_COOLDOWN = 1200,      -- Config.Difficulty.TIMED_ZONE: 1200-1500 s after a kill
    MINI_COOLDOWN = 900,       -- Config.Difficulty.TIMED.mini
    READY_WAIT = 20,           -- Leefaan "ready" boss: no warn this long after we walk in = gone
    DUE_WAIT = 240,            -- a "due" boss that does not come: try elsewhere after this

    -- Tialis' ritual and the Crimson Devil-Ray Wyrm.
    -- RITUAL: the rarest ore that may be offered ("Common", "Magic", "Rare", "Epic",
    -- "Legendary"), "join" (no ore: only fight a Wyrm woken by others, and give the
    -- eyes when Tialis already has the points) or "off"; window switch
    RITUAL = "Rare",
    RITUAL_POLL = 15,          -- seconds between ritual status requests on the reef
    RITUAL_POLL_FAR = 90,      -- the same anywhere else (the game may refuse there)
    OFFER_REACH = 22,          -- the game allows 36 from Tialis
    WYRM_RANGE = 100,          -- distance kept from the Wyrm. Its basic attack (eddy) reaches 225
                               -- around it, so standing further gains nothing. The game's auto skills
                               -- aim at the NEAREST monster within 170 (UI.autoTarget): close in, so
                               -- that is Rahu and not a reef monster (V2.2c; was 170).
    WYRM_STALL = 300,          -- the Wyrm loses no health this long: skip it
    WYRM_GIVE_UP = 1800,       -- fighting the Wyrm longer than this: skip it

    -- All in One only: trips from the AFK Farm.
    -- Mining while no boss is near (Tidegrave Caverns only, rules of mining.lua).
    MINE_WAIT = true,          -- window switch
    -- A boss sends a warn (with its spot) 10 s before it appears, so mining goes on
    -- until then: only a boss on the other map needs time to get there.
    MINE_LEAD = 15,            -- cave boss: stop mining this many seconds before its timer ends
    MINE_LEAD_AWAY = 45,       -- reef boss: the same (the walk to the reef takes longer)
    MINE_DUE = true,           -- a cave boss that is due: keep mining near its spot until the warn
    DUE_AWAY_WAIT = 90,        -- a due reef boss that does not come: mine again after this
    MINE_NEAR = 400,           -- boss soon: prefer rocks within this distance of its spot
    MINE_PERFECT = 0.86,       -- share of perfect answers (the server flags more than 0.98)
    MINE_PICK = "value",       -- window switch: value (ore value per second) / best / nearest
    MINE_SWING_TIME = 0.55,    -- seconds per hit of a rock, for VALUE/TIME (RULES.SWING)
    DIG_ROUND = 600,           -- no boss timer known: a round over the learned boss spots this often

    AFK_LINK = true,           -- window switch "While AFK Farm"
    -- A trip starts only when the big boss of BOTH sea maps (cave + reef; not minis, not
    -- the roaming boss) is up. Boss events only reach the map we stand on, so when the
    -- timers say both are due, the trip first asks Leefaan in Town (on the way anyway).
    LINK_CHECK = 120,          -- seconds between two such checks that found a boss not up yet
    LINK_FRESH = 60,           -- a Leefaan answer younger than this needs no new check
    -- Sea page started on its own while the AFK switch is on: when it would only wait
    -- for a timer, it hands over to the AFK Farm (EXP) and comes back as a trip.
    LINK_IDLE_AFK = true,
    -- All in One: AFK Farm spot AURELIAN (V2.1). The Sea page stands at this spot in the
    -- Aurelian Reef (the monsters there are farmed) and only goes out for the bosses
    -- (cave boss, reef boss, roaming reef boss; no minis, eyes or ritual) once
    -- AFK_MIN_BOSSES of them have spawned. It comes back when none is left.
    AFK_SPOT = { zone = "UW1", x = 768.852, y = 853.416 },
    AFK_MIN_BOSSES = 2,
    AFK_DRIFT = 25,            -- walk back when pushed this far from the spot
    AFK_NUDGE = 240,           -- seconds between small steps while AFK
    AFK_OUT_IDLE = 300,        -- out for bosses but no fight this long: back to the spot

    MOVE_INTERVAL = 0.05,
    LOOP_TIMEOUT = 15,
    AXIS_DEADZONE = 2.5,
    CELL = 16,
    BODY = 6,
    STUCK_TIME = 1.5,
    SPRINT = true,             -- dash (skill + Space) on long straight walks
}

local SEA = { CV1 = true, UW1 = true }
local MAP_NAMES = { CV1 = "Tidegrave Caverns", UW1 = "Aurelian Reef", RPT = "Roman Port", Town = "Town" }
local EXTRA_NAMES = { AureliaCourt_SQ20 = "Illumera the Pelagic Empress",
    [Ritual.DEF or "RitualGW03"] = "Crimson Devil-Ray Wyrm" }
local EYE_DEFS = { CvGoldveinMole = true, UwGildedHippocamp = true }
local WYRM = Ritual.DEF or "RitualGW03"
-- Ritual setting -> rarest ore allowed ("join" and "off": none).
local RARITY_RANK = { join = 0, off = 0, Common = 1, Magic = 2, Rare = 3, Epic = 4, Legendary = 5 }

-- Set to true by the All in One build: shows the "While AFK Farm" switch.
local Link = { full = true, trip = false, done = false }

-- Which kind every sea monster is: boss / mini / roam / eye.
local KIND = {}
for _, list in pairs(Mobs.BOSSES or {}) do
    for _, def in ipairs(list) do KIND[def] = "boss" end
end
for _, zone in pairs(Mobs.SPAWNS or {}) do
    for _, def in ipairs(type(zone) == "table" and zone.miniBosses or {}) do KIND[def] = "mini" end
end
for _, list in pairs(Mobs.FIELD or {}) do
    for _, def in ipairs(list) do KIND[def] = "roam" end
end
for def in pairs(EYE_DEFS) do KIND[def] = "eye" end
KIND[WYRM] = "wyrm"

local function bossName(def)
    local d = Mobs.DEFS and Mobs.DEFS[def or ""]
    if d and type(d.name) == "table" and d.name.en then return d.name.en end
    return EXTRA_NAMES[def or ""] or tostring(def)
end

local function wanted(kind)
    -- Statlock trip from the Mine tab (V2.3): every boss, mini-boss and roaming boss.
    if Link.stat then return kind == "boss" or kind == "mini" or kind == "roam" end
    -- AFK Farm at the Aurelian spot: only the bosses (the roaming one by its switch).
    if Link.afk then return kind == "boss" or (kind == "roam" and CONFIG.ROAMING) end
    if CONFIG.RAHU_ONLY then return kind == "wyrm" end
    if kind == "boss" then return true end
    if kind == "mini" then return CONFIG.KILL_MINIS end
    if kind == "roam" then return CONFIG.ROAMING end
    if kind == "eye" then return CONFIG.EYE_MOBS end
    if kind == "wyrm" then return CONFIG.RITUAL ~= "off" end
    return false
end

local function mapAllowed(zone)
    if Link.stat then return SEA[zone] == true end
    if CONFIG.MAPS == "cave" then return zone == "CV1" end
    if CONFIG.MAPS == "reef" then return zone == "UW1" end
    return SEA[zone] == true
end

--==============================================================--
-- SETTINGS, STATE AND LOG
--==============================================================--

local Settings = { file = "pe_seaboss_" .. Player.UserId .. ".json" }

function Settings.load()
    pcall(function()
        if not isfile(Settings.file) then return end
        local saved = HttpService:JSONDecode(readfile(Settings.file))
        if saved.maps == "both" or saved.maps == "cave" or saved.maps == "reef" then CONFIG.MAPS = saved.maps end
        if type(saved.minis) == "boolean" then CONFIG.KILL_MINIS = saved.minis end
        if type(saved.eyes) == "boolean" then CONFIG.EYE_MOBS = saved.eyes end
        if type(saved.roam) == "boolean" then CONFIG.ROAMING = saved.roam end
        if type(saved.timers) == "boolean" then CONFIG.READ_TIMERS = saved.timers end
        -- "ritual2": the old "ritual" (cheap/all) is not taken over, so all start at Rare.
        if RARITY_RANK[saved.ritual2 or ""] then CONFIG.RITUAL = saved.ritual2 end
        if type(saved.mineWait) == "boolean" then CONFIG.MINE_WAIT = saved.mineWait end
        if type(saved.afkLink) == "boolean" then CONFIG.AFK_LINK = saved.afkLink end
        if type(saved.dodge) == "boolean" then CONFIG.DODGE = saved.dodge end
        if type(saved.sprint) == "boolean" then CONFIG.SPRINT = saved.sprint end
        if saved.minePick == "value" or saved.minePick == "best" or saved.minePick == "nearest" then
            CONFIG.MINE_PICK = saved.minePick
        end
    end)
end

function Settings.save()
    pcall(function()
        writefile(Settings.file, HttpService:JSONEncode({ maps = CONFIG.MAPS, minis = CONFIG.KILL_MINIS,
            eyes = CONFIG.EYE_MOBS, roam = CONFIG.ROAMING, timers = CONFIG.READ_TIMERS,
            ritual2 = CONFIG.RITUAL, mineWait = CONFIG.MINE_WAIT, afkLink = CONFIG.AFK_LINK, dodge = CONFIG.DODGE,
            sprint = CONFIG.SPRINT, minePick = CONFIG.MINE_PICK }))
    end)
end

Settings.load()

local running = false
local session = 0
local stage, status = "Stopped", "Press Start. It walks to the sea maps by itself."
local heldKeys = {}
local keyCodes = { W = Enum.KeyCode.W, A = Enum.KeyCode.A, S = Enum.KeyCode.S, D = Enum.KeyCode.D }
local UI = { connections = {}, minimized = false }

local Log = { lines = {}, changed = false, savedAt = 0, startedAt = os.clock() }

function Log.describe(value, depth)
    depth = depth or 0
    if type(value) == "string" then return string.format("%q", value) end
    if type(value) ~= "table" then return tostring(value) end
    if depth >= 5 then return "{...}" end
    local parts = {}
    for key, item in pairs(value) do
        if key ~= "th" then table.insert(parts, tostring(key) .. "=" .. Log.describe(item, depth + 1)) end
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
    pcall(writefile, "seaboss_log.txt", table.concat(Log.lines, "\n"))
end

-- A stage is logged when it changes, but not again within 20 s (two stages that
-- take turns every step, like "Travelling" and "Going to ...", filled the log).
Log.stageAt = {}
local function setStatus(newStage, text)
    if newStage ~= stage and os.clock() - (Log.stageAt[newStage] or -math.huge) > 20 then
        Log.stageAt[newStage] = os.clock()
        Log.add("stage: " .. newStage .. " | " .. tostring(text or ""))
    end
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

-- Our HP as a share of max HP (Store.data.vitals), or nil.
local function myHealth()
    local vitals = type(Store.data) == "table" and Store.data.vitals
    local hp, max = type(vitals) == "table" and tonumber(vitals.hp), type(vitals) == "table" and tonumber(vitals.maxHp)
    if hp and max and max > 0 then return hp / max end
    return nil
end

-- Rahu's two venoms on us, from the game's own status list (Client.Status.mine):
-- stacks of "Rahu's Venom" (gwVenomStack) and the seconds the longest one still lasts.
local StatusModule
local function myVenom()
    if StatusModule == nil then
        local ok, module = pcall(function() return require(Client:WaitForChild("Status", 2)) end)
        StatusModule = ok and module or false
    end
    if not StatusModule then return 0, 0 end
    local stacks, left = 0, 0
    local ok = pcall(function()
        local now = os.clock()
        for _, item in ipairs(StatusModule.mine() or {}) do
            if (item.key == "gwVenomStack" or item.key == "gwVenom") and now < (item.untilT or 0) then
                if item.key == "gwVenomStack" then stacks = math.max(stacks, tonumber(item.stacks) or 1) end
                left = math.max(left, math.min(item.untilT - now, 60))
            end
        end
    end)
    if not ok then return 0, 0 end
    return stacks, left
end

local function level()
    return tonumber(type(Store.data) == "table" and Store.data.level) or 0
end

--==============================================================--
-- VIRTUAL WASD
--==============================================================--

local function holdKey(name, state)
    if heldKeys[name] == state then return end
    heldKeys[name] = state
    pcall(function() VIM:SendKeyEvent(state, keyCodes[name], false, game) end)
end

-- The bridge walk (Travel.lane) steers with the game's touch stick (Me.touch, analog):
-- every other move takes it back.
local function clearTouch()
    if Me.touchByScript then
        Me.touchByScript = nil
        pcall(function() Me.touch = Vector2.zero end)
    end
end

local function releaseKeys()
    clearTouch()
    for name in pairs(keyCodes) do holdKey(name, false) end
end

local function forceReleaseKeys()
    heldKeys = {}
    releaseKeys()
end

local function moveToward(dx, dy)
    clearTouch()
    local horizontal = math.abs(dx) > CONFIG.AXIS_DEADZONE
    local vertical = math.abs(dy) > CONFIG.AXIS_DEADZONE
    holdKey("A", horizontal and dx < 0)
    holdKey("D", horizontal and dx > 0)
    holdKey("W", vertical and dy < 0)
    holdKey("S", vertical and dy > 0)
end

--==============================================================--
-- PATH FINDING (same as the AFK script)
-- A* over the game's own collision map, in the eight WASD directions.
--==============================================================--

--==============================================================--
-- SPRINT (dash while walking)
-- On a long straight piece of the path the dash skill of the class (E/R/Q,
-- e.g. the Ranger's roll) and the game's dodge roll (Space) carry us further
-- than walking. Only along the path the path finder found, and never past its
-- next corner, so a dash does not end in a wall. Sprint.allowed() says when
-- (not while fighting: then Space and the dash are kept for dodging).
--==============================================================--

local Sprint = { skills = 0, rolls = 0, skillAt = 0, rollAt = 0, busyUntil = 0, mods = nil }

function Sprint.allowed() return true end

function Sprint.modules()
    if Sprint.mods ~= nil then return Sprint.mods end
    local ok, mods = pcall(function()
        return {
            input = require(Client:WaitForChild("Input", 2)),
            ui = require(Client:WaitForChild("UI", 2)),
            skills = require(Shared.Config.Skills),
            classes = require(Shared.Config.Classes),
            units = require(Shared.Units),
        }
    end)
    if ok then
        pcall(function() mods.avatar = require(Client:FindFirstChild("Avatar")) end)
        Sprint.mods = mods
    else
        Sprint.mods = false
        Log.add("sprint: dash skill not usable: " .. tostring(mods))
    end
    return Sprint.mods
end

-- The dash skill of our class when it can be used now: { slot, distance }, or nil.
function Sprint.skill()
    local mods = Sprint.modules()
    if not mods then return nil end
    local found, ready
    local ok, problem = pcall(function()
        local data = Store.data or {}
        local class = mods.classes.list[data.class or "Novice"]
        for _, slot in ipairs({ "E", "R", "Q" }) do
            local id = (mods.avatar and mods.avatar.skillFor(slot)) or (class and class.skills[slot])
            local skill = id and mods.skills.list[id]
            if skill and skill.kind == "dash" then
                found = { slot = slot, id = id, mana = tonumber(skill.mana) or 0,
                    distance = mods.units.s(skill.distance or 16) * (tonumber(Player:GetAttribute("DashMult")) or 1) }
                break
            end
        end
        if found then
            local vitals = data.vitals
            ready = mods.ui.slotOpen(found.slot) and mods.ui.skillReady(found.slot)
                and not (vitals and tonumber(vitals.mp) and vitals.mp < found.mana)
        end
    end)
    if not ok and not Sprint.warned then
        Sprint.warned = true
        Log.add("sprint: " .. tostring(problem))
    end
    if found and Sprint.skillId ~= found.id then
        Sprint.skillId = found.id
        Log.add(string.format("sprint: dash skill %s on %s, %.0f far", tostring(found.id), found.slot, found.distance))
    end
    return ready and found or nil
end

-- Called by Nav.go while it walks from (px, py) straight to the corner (cx, cy).
-- keep: how far from the corner the dash must end (the arrive distance at the goal).
function Sprint.step(px, py, cx, cy, keep)
    if not CONFIG.SPRINT then return end
    local now = os.clock()
    if now < Sprint.busyUntil or Me.dead or World.loading then return end
    local dx, dy = cx - px, cy - py
    local length = math.sqrt(dx * dx + dy * dy)
    local room = length - math.max(keep or 0, 12)
    if room < 50 then return end
    local okAllowed, allowed = pcall(Sprint.allowed)
    if not (okAllowed and allowed) then return end
    dx, dy = dx / length, dy / length

    if now >= Sprint.skillAt then
        local skill = Sprint.skill()
        if skill and skill.distance <= room then
            Sprint.skillAt = now + 1 -- until the game shows the cooldown
            Sprint.busyUntil = now + 0.3
            Sprint.skills = Sprint.skills + 1
            local mods = Sprint.mods
            task.spawn(function()
                pcall(mods.input.useSkill, skill.slot,
                    { px + dx * skill.distance, py + dy * skill.distance }, true)
            end)
            return
        end
    end
    if room >= 50 and now >= Sprint.rollAt and now >= (tonumber(Me.dodgeReady) or 0) then
        Sprint.rollAt = now + 0.5
        Sprint.busyUntil = now + 0.3
        Sprint.rolls = Sprint.rolls + 1
        -- The roll goes where the walk keys and the phone stick point; the stick
        -- value counts at once, keys pressed this frame may not yet.
        task.spawn(function()
            local stick = Me.touch
            Me.touch = Vector2.new(dx, dy) * 100
            pcall(Me.dodge)
            Me.touch = stick
        end)
    end
end

local Nav = { path = nil, index = 1, cells = {}, cellsOf = nil }

function Nav.reset()
    Nav.path, Nav.goalX, Nav.goalY = nil, nil, nil
    Nav.lastX, Nav.lastY, Nav.movedAt = nil, nil, os.clock()
    Nav.endPath = nil
end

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

function Nav.find(fromX, fromY, toX, toY)
    if not World.map or not World.col then return nil end
    local sx, sy = Nav.freeCell(fromX, fromY)
    local gx, gy = Nav.freeCell(toX, toY)
    if not sx or not gx then return nil end

    local heap, size = {}, 0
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
            if visited > 40000 then return nil end
            if visited % 1500 == 0 then task.wait() end
            for ox = -1, 1 do
                for oy = -1, 1 do
                    local nx, ny = cx + ox, cy + oy
                    if (ox ~= 0 or oy ~= 0) and not Nav.blocked(nx, ny)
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

    local cells, key = {}, goalKey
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
    if now - (Nav.calledAt or 0) > 0.5 then Nav.lastX = nil end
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
        Sprint.step(px, py, point[1], point[2], Nav.index == #path and arrive or 0)
        return false
    end
    local last = path[#path]
    if (last[1] - px)^2 + (last[2] - py)^2 > 50^2 then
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

local function request(kind, name, data)
    if os.clock() - Travel.requestAt < 3 then return end
    Travel.requestAt = os.clock()
    local from = place()
    local ok, accepted, answer = pcall(Store[kind], name, data)
    Log.add(string.format("%s at %s: %s %s", name, from, tostring(ok and accepted),
        Log.describe(ok and answer or accepted)))
    if not (ok and accepted) then
        Travel.refused = Travel.refused + 1
        setStatus(stage, "Refused (" .. tostring(ok and answer or accepted) .. "). Trying again.")
    end
end

-- Roman Port: the bridge to Nerio's pier (V1.4c / V2.2h, from the map data 147_RPT and
-- Units.PLAYER_RADIUS = 5). Walls y 616-624 and 656-664 for x 992-1112, so the middle of
-- our body must stay at y 629-651 there. A barrel at (1110, 638) r 5 leaves only y 648-651
-- beside it, and a barrel at (1124, 644) r 5 is passed below (y >= 654). The walk keys
-- had a dead zone of 2.5: entering at y 652 pushed into the wall corner for ever, and past
-- x 1112 the path finder walked straight into the second barrel. So the bridge is walked
-- here with the game's analog touch stick (Me.touch), holding the lane line laneY(x).
local BRIDGE = { west = 962, east = 1134, from = 948, to = 1152, band = 22 }

-- The line with the most room on both sides (computed from those walls and barrels): at
-- x 1116 (wall corner 1112,656 and the second barrel) there is only about 1 unit to spare.
local LANE_LINE = { { 1113, 649.4 }, { 1114, 649.8 }, { 1115, 650.6 }, { 1116, 651.5 }, { 1117, 652.6 },
    { 1118, 653.7 }, { 1119, 655 }, { 1120, 656.2 }, { 1124, 657 }, { 1130, 659 } }

local function laneY(x)
    if x <= LANE_LINE[1][1] then return 649.5 end
    for index = 2, #LANE_LINE do
        local a, b = LANE_LINE[index - 1], LANE_LINE[index]
        if x <= b[1] then return a[2] + (b[2] - a[2]) * (x - a[1]) / (b[1] - a[1]) end
    end
    return LANE_LINE[#LANE_LINE][2]
end

-- Returns true while it walks the bridge.
function Travel.lane(x, y)
    if getZone() ~= "RPT" then return false end
    local px, py = getPosition()
    if not px or not py then return false end
    local function pier(ax, ay) return ax > 1112 and ay > 600 and ay < 690 end
    local east = pier(x, y)
    local onLane = px > BRIDGE.from and px < BRIDGE.to and math.abs(py - laneY(px)) < BRIDGE.band
    if not onLane then
        clearTouch()
        if pier(px, py) == east then return false end
        -- To the mouth of the bridge on our side first.
        local mx = east and BRIDGE.west or BRIDGE.east + 6
        Nav.go(mx, laneY(mx), 4)
        return true
    end
    if (east and px >= BRIDGE.east) or (not east and px <= BRIDGE.west) then
        Travel.laneState = nil
        clearTouch()
        return false
    end
    Nav.reset()
    local now = os.clock()
    local lane = Travel.laneState
    if not lane or now - lane.calledAt > 1 then
        lane = { x = px, y = py, movedAt = now, back = 0 }
        Travel.laneState = lane
    end
    lane.calledAt = now
    if (px - lane.x)^2 + (py - lane.y)^2 >= 4 then
        lane.x, lane.y, lane.movedAt = px, py, now
    elseif now - lane.movedAt > 1.2 then
        -- Still caught: a step back, then line up again.
        lane.backUntil, lane.movedAt = now + 0.3, now
        Log.add(string.format("bridge: stuck at (%.1f, %.1f), lane y %.1f: a step back", px, py, laneY(px)))
    end
    local dy = laneY(px) - py
    local forward = east and 1 or -1
    if now < (lane.backUntil or 0) then forward = -forward end
    -- One tick moves about speed x 0.06 at full stick: the gain and the speed through the
    -- narrow part follow it, so no tick jumps past the line (checked in a simulation at
    -- speed 45-160 with ticks of 0.05-0.09 s).
    local derived = type(Store.data) == "table" and Store.data.derived
    local tickStep = math.clamp(derived and tonumber(derived.move) or 66, 30, 160) * 0.06
    local gain = math.min(0.45, 0.6 / tickStep)
    -- Not lined up at the narrow part yet: line up first, do not push into the wall.
    local mouth = (east and px < 990 and px > 978) or (not east and px > 1118 and px < 1130)
    if px > 1098 and px < 1132 then forward = forward * math.min(0.6, 1.2 / tickStep) end
    local side
    if mouth and math.abs(dy) > 1.5 then
        forward = 0
        side = math.sign(dy) * math.max(math.abs(dy) * gain, math.min(0.3, 1 / tickStep))
    else
        -- Follow the slope of the line and correct the offset.
        local slope = laneY(px + 0.5) - laneY(px - 0.5)
        side = math.clamp(slope * forward + dy * gain, -1, 1)
    end
    -- The stick is analog: a small offset gives a small sideways step (the keys moved
    -- 3+ units a tick, as much as the whole gap beside the first barrel).
    releaseKeys()
    Me.touch = Vector2.new(forward, side)
    Me.touchByScript = true
    return true
end

function Travel.waystone()
    local stone = World.map.waystone
    if type(stone) ~= "table" then
        releaseKeys()
        setStatus("Cannot travel from here", "Go to Town, the Roman Port or a sea map first.")
        return
    end
    setStatus("Travelling", "Walking to the Waystone, back to Town.")
    if Travel.lane(stone[1], stone[2]) then return end
    if Nav.go(stone[1], stone[2], 32) then request("request", "waystoneTown") end
end

-- Through a gate that asks for a confirm (CV1 <-> UW1).
function Travel.gate(to)
    local map = World.map
    for index, warp in ipairs(map.warps or {}) do
        if type(warp) == "table" and warp.to == to and tonumber(warp.x) then
            local x, y, bounds = warp.x, warp.y, map.bounds
            if type(bounds) == "table" and tonumber(bounds[4]) then
                x = math.clamp(x, bounds[1] + 5, bounds[3] - 5)
                y = math.clamp(y, bounds[2] + 5, bounds[4] - 5)
            end
            setStatus("Travelling", string.format("Walking to the gate to %s, %.0f away.",
                MAP_NAMES[to] or to, distanceTo(x, y)))
            if Nav.go(x, y, 20) or distanceTo(x, y) <= CONFIG.GATE_REACH then
                if warp.confirm then
                    request("act", "gateGo", { i = index })
                end
            end
            return
        end
    end
    Travel.waystone()
end

function Travel.nerio()
    local x, y = CONFIG.NERIO.x, CONFIG.NERIO.y
    for _, npc in pairs(World.map.npcs or {}) do
        if type(npc) == "table" and npc.id == CONFIG.NERIO.id and tonumber(npc.x) then x, y = npc.x, npc.y end
    end
    setStatus("Travelling", string.format("Walking to Nerio, %.0f away.", distanceTo(x, y)))
    if Travel.lane(x, y) then return end
    if Nav.go(x, y, CONFIG.NERIO.reach) then request("request", "caveEnter") end
end

-- The Town fountain to the Roman Port (Shared.Config.RomanPort, the game's own panel):
-- "free" after the offering at the Roman Port fountain (RpOpen / data.rpOpen), "paid"
-- (RETURN_COST, 50,000 gold a trip, the same rpGo) once the Roman Port was visited.
-- Returns the way, or nil and why not.
local PORT_FEE = 50000
pcall(function() PORT_FEE = tonumber(require(Shared.Config.RomanPort).RETURN_COST) or PORT_FEE end)
function Travel.portWarp()
    local data = type(Store.data) == "table" and Store.data or {}
    if Player:GetAttribute("RpOpen") == true or data.rpOpen == true then return "free" end
    if not (type(data.regions) == "table" and data.regions.RPT == true) then
        return nil, "the Roman Port was never visited: walk there once from the south"
    end
    if (tonumber(data.gold) or 0) < PORT_FEE then
        return nil, string.format("not enough gold for the paid warp (%d)", PORT_FEE)
    end
    return "paid"
end

-- One step towards a sea map. Returns true when we are there.
function Travel.to(target)
    local zone = getZone()
    if zone == target then return true end

    if zone == "CV1" or zone == "UW1" then
        Travel.gate(target)
        return false
    end
    if zone == "RPT" then
        Travel.nerio()
        return false
    end
    if zone == "Town" then
        local back = Player:GetAttribute("WsReturn")
        local direct = type(back) == "string" and SEA[baseZone(back)] and Travel.refused < 3
        local way, why = Travel.portWarp()
        if not direct and not way then
            releaseKeys()
            setStatus("Cannot travel", "Fountain to the Roman Port: " .. tostring(why) .. ".")
            return false
        end
        setStatus("Travelling", direct and "Fountain: back to the sea Waystone."
            or (way == "paid" and ("Fountain: to the Roman Port (pays " .. PORT_FEE .. " gold).")
            or "Fountain: to the Roman Port."))
        if Nav.go(CONFIG.FOUNTAIN.x, CONFIG.FOUNTAIN.y, CONFIG.FOUNTAIN.reach) then
            request("request", direct and "wsReturn" or "rpGo")
        end
        return false
    end
    Travel.waystone()
    return false
end

--==============================================================--
-- LEARNED SPOTS (shared by every account on this PC)
--==============================================================--

local Spots = { file = "pe_seaboss_spots.json", list = { CV1 = {}, UW1 = {} }, dirty = false, savedAt = 0,
    visited = {} }

function Spots.load()
    pcall(function()
        if not isfile(Spots.file) then return end
        local saved = HttpService:JSONDecode(readfile(Spots.file))
        for zone in pairs(SEA) do
            if type(saved[zone]) == "table" then Spots.list[zone] = saved[zone] end
        end
    end)
end

function Spots.save(now)
    if not Spots.dirty or (not now and os.clock() - Spots.savedAt < 15) then return end
    Spots.dirty, Spots.savedAt = false, os.clock()
    pcall(function() writefile(Spots.file, HttpService:JSONEncode(Spots.list)) end)
end

function Spots.learn(def, zone, x, y)
    zone = baseZone(zone)
    if not SEA[zone] or not tonumber(x) or not tonumber(y) then return end
    local list = Spots.list[zone]
    for _, spot in ipairs(list) do
        if (spot.x - x)^2 + (spot.y - y)^2 < 150^2 then
            spot.n = (spot.n or 1) + 1
            spot.defs = spot.defs or {}
            spot.defs[def] = true
            Spots.dirty = true
            return
        end
    end
    table.insert(list, { x = math.floor(x), y = math.floor(y), n = 1, defs = { [def] = true } })
    Spots.dirty = true
    Log.add(string.format("new spot %s (%.0f, %.0f) for %s", zone, x, y, bossName(def)))
end

-- A learned spot of this map nobody looked at lately, nearest first.
function Spots.next(zone)
    local now, best, bestDistance = os.clock(), nil, math.huge
    for index, spot in ipairs(Spots.list[zone] or {}) do
        local key = zone .. index
        local useful = false
        for def in pairs(spot.defs or {}) do
            if wanted(KIND[def]) then useful = true end
        end
        if useful and now - (Spots.visited[key] or -math.huge) > CONFIG.SPOT_VISIT then
            local distance = distanceTo(spot.x, spot.y)
            if distance < bestDistance then best, bestDistance = { key = key, x = spot.x, y = spot.y }, distance end
        end
    end
    return best
end

-- The learned spot where a boss of this kind showed up most often (nil when none).
function Spots.forKind(zone, kind)
    local best, bestCount
    for _, spot in ipairs(Spots.list[zone] or {}) do
        for def in pairs(spot.defs or {}) do
            if KIND[def] == kind and (not best or (spot.n or 1) > bestCount) then
                best, bestCount = spot, spot.n or 1
            end
        end
    end
    return best
end

Spots.load()

--==============================================================--
-- BOSS TIMERS (like the AFK farm of autofull.lua)
-- The sea maps are "timed zones": one boss slot per map, rolled when it
-- appears, every 20-25 min after a kill; the reef also has a roaming slot.
-- Rows of the "bossTimer" answer: { z = zone, b = boss, m = mini-boss,
-- g = { group, ... } } with s = "cd"/"ready"/"warn"/"up", l = seconds left,
-- hp, d = monster id. Every row of a sea map is written to the log, because
-- this script is the first to read them.
--==============================================================--

local Timer = { slots = {}, updatedAt = nil, failed = false, reason = nil, pending = false,
    askedAt = nil, rate = 3, npc = "Leefaan", logged = false }

do
    local Board = {}
    pcall(function() Board = require(Shared.Config.BossTimer) end)
    Timer.rate = tonumber(Board.RATE) or 3
    Timer.npc = Board.NPC or "Leefaan"
end

local function addSlot(zone, id, title, kind, cooldown)
    local slot = { zone = zone, id = id, title = title, kind = kind, cooldown = cooldown, state = "unknown" }
    table.insert(Timer.slots, slot)
    return slot
end
addSlot("CV1", "boss", "Cave boss", "boss", CONFIG.BOSS_COOLDOWN)
addSlot("CV1", "mini", "Cave mini-boss", "mini", CONFIG.MINI_COOLDOWN)
addSlot("UW1", "boss", "Reef boss", "boss", CONFIG.BOSS_COOLDOWN)
addSlot("UW1", "roam", "Reef roaming boss", "roam", CONFIG.BOSS_COOLDOWN)
addSlot("UW1", "mini", "Reef mini-boss", "mini", CONFIG.MINI_COOLDOWN)

function Timer.slot(zone, kind)
    for _, slot in ipairs(Timer.slots) do
        if slot.zone == zone and slot.kind == kind then return slot end
    end
    return nil
end

-- "alive", "soon", "due", "waiting" or "unknown".
function Timer.state(slot)
    local now = os.clock()
    if slot.state == "up" then return "alive" end
    if slot.state == "warn" then return "soon" end
    if slot.state == "ready" then return "due" end
    if slot.readyAt then return now >= slot.readyAt and "due" or "waiting" end
    return "unknown"
end

function Timer.wantedSlot(slot)
    return wanted(slot.kind) and mapAllowed(slot.zone)
end

function Timer.fill(slot, data)
    if type(data) ~= "table" or not slot then return end
    local state = tostring(data.s)
    if slot.killedAt and os.clock() - slot.killedAt < 10 and state ~= "cd" then return end
    slot.state = state
    slot.hp = tonumber(data.hp)
    slot.def = type(data.d) == "string" and data.d or nil
    slot.readyAt = state == "cd" and os.clock() + (tonumber(data.l) or 0) or nil
    slot.dueSince = nil
end

function Timer.read(rows)
    local found = 0
    for _, row in ipairs(rows) do
        local zone = type(row) == "table" and baseZone(row.z)
        if SEA[zone] then
            found = found + 1
            if not Timer.logged then Log.add("timer row " .. zone .. ": " .. Log.describe(row)) end
            Timer.fill(Timer.slot(zone, "boss"), row.b)
            Timer.fill(Timer.slot(zone, "mini"), row.m)
            -- Groups: the first is the boss when there is no b, the next the roaming slot.
            local groups = type(row.g) == "table" and row.g or {}
            local order = { "boss", "roam" }
            local start = row.b and 2 or 1
            for index, group in ipairs(groups) do
                local kind = order[start + index - 1]
                if kind then Timer.fill(Timer.slot(zone, kind), group) end
            end
            -- Any other timer field (the roaming slot may have its own name).
            for key, value in pairs(row) do
                if key ~= "b" and key ~= "m" and key ~= "g" and type(value) == "table" and value.s then
                    Timer.fill(Timer.slot(zone, "roam"), value)
                end
            end
        end
    end
    Timer.logged = Timer.logged or found > 0
    return found
end

function Timer.nearNpc()
    if getZone() ~= "Town" then return false end
    for _, npc in pairs(World.map and World.map.npcs or {}) do
        if type(npc) == "table" and npc.id == Timer.npc and tonumber(npc.x)
            and distanceTo(npc.x, npc.y) <= CONFIG.NPC_REACH then
            return true
        end
    end
    return false
end

function Timer.ask()
    local now = os.clock()
    if Timer.pending or not Timer.nearNpc() then return end
    if Timer.askedAt and now - Timer.askedAt < Timer.rate + 0.5 then return end
    Timer.pending, Timer.askedAt = true, now
    task.spawn(function()
        local ok, accepted, answer = pcall(Store.request, "bossTimer")
        local rows = ok and accepted and type(answer) == "table" and answer.rows
        local problem
        if type(rows) == "table" then
            local read, count = pcall(Timer.read, rows)
            if not read then
                problem = tostring(count)
            elseif count == 0 then
                problem = "no sea maps in the answer"
                Log.add("bossTimer without sea maps: " .. Log.describe(answer))
            end
            Timer.updatedAt = os.clock()
        else
            problem = ok and (type(answer) == "string" and answer or "no data") or tostring(accepted)
        end
        if problem ~= Timer.reason then Log.add("bossTimer: " .. tostring(problem or "ok")) end
        Timer.reason = problem
        Timer.failed = problem ~= nil
        Timer.pending = false
    end)
end

-- Do we want a trip to Leefaan now?
function Timer.wantRead()
    if not CONFIG.READ_TIMERS or Timer.giveUpRead then return false end
    if not Timer.updatedAt then return true end
    -- A trip of the AFK Farm: the AFK Farm reads them whenever it passes Town.
    if Link.trip then return false end
    if os.clock() - Timer.updatedAt < CONFIG.REREAD then return false end
    for _, slot in ipairs(Timer.slots) do
        local state = Timer.state(slot)
        if Timer.wantedSlot(slot) and (state == "alive" or state == "soon"
            or (slot.readyAt and slot.readyAt - os.clock() < 180)) then
            return false -- something is about to happen: stay
        end
    end
    return true
end

-- A Boss event for one of our monsters.
function Timer.onEvent(def, kind, zone, t)
    local slot = Timer.slot(baseZone(zone), kind == "eye" and "none" or kind)
    if not slot then return end
    if t == "warn" then
        slot.state, slot.readyAt, slot.dueSince = "warn", nil, nil
    elseif t == "spawn" then
        slot.state, slot.def, slot.dueSince = "up", def, nil
    elseif t == "dead" then
        slot.state, slot.hp, slot.def, slot.dueSince = "cd", nil, nil, nil
        slot.readyAt = os.clock() + slot.cooldown
        slot.killedAt = os.clock()
    end
end

-- The slot we should go to: alive or announced first, then due, then the
-- one that is ready soonest. Returns slot, state.
function Timer.best()
    local zone, best, bestScore, bestState = getZone(), nil, math.huge, nil
    local now = os.clock()
    for _, slot in ipairs(Timer.slots) do
        if Timer.wantedSlot(slot) then
            local state = Timer.state(slot)
            local score
            if state == "alive" or state == "soon" then
                score = 0
            elseif slot.kind == "mini" then
                -- A mini-boss whose timer ran out may still need monsters killed first:
                -- not worth waiting for. Its warn event (state "soon") brings us there.
                score = nil
            elseif state == "due" then
                if slot.zone == zone then slot.dueSince = slot.dueSince or now end
                -- A "ready" boss shows up the moment we walk in: no warn soon after = someone killed it.
                local patience = slot.state == "ready" and CONFIG.READY_WAIT or CONFIG.DUE_WAIT
                local stale = slot.dueSince and now - slot.dueSince > patience
                if stale and (Link.trip or Link.afk) then
                    -- A trip does not wait for it forever: forget it until the next read.
                    Log.add(slot.title .. " did not come after " .. CONFIG.DUE_WAIT .. " s, forgotten for this trip")
                    slot.state, slot.readyAt, slot.dueSince = "unknown", nil, nil
                    state = "unknown"
                else
                    -- Waited here long enough without a spawn: lower it.
                    score = stale and 2000 or 100
                end
            elseif state == "waiting" then
                score = 1000 + (slot.readyAt - now)
            end
            if score then
                if slot.kind == "mini" then score = score + 50 end
                if slot.zone ~= zone then score = score + 30 end
                if score < bestScore then best, bestScore, bestState = slot, score, state end
            end
        end
    end
    return best, bestState
end

-- Rows read by another script (the AFK Farm of the All in One) at Leefaan.
function Timer.fromRows(rows)
    if type(rows) ~= "table" then return end
    local ok, count = pcall(Timer.read, rows)
    if ok and count > 0 then
        Timer.updatedAt, Timer.failed, Timer.reason = os.clock(), false, nil
    end
end

-- In Town: walk to Leefaan and read. Returns true while busy.
function Travel.readTimers()
    for _, npc in pairs(World.map.npcs or {}) do
        if type(npc) == "table" and npc.id == Timer.npc and tonumber(npc.x) then
            setStatus("Reading boss timers", "Walking to Leefaan in Town.")
            if Nav.go(npc.x, npc.y, CONFIG.NPC_REACH - 20) then
                Travel.npcAt = Travel.npcAt or os.clock()
                setStatus("Reading boss timers", "Asking Leefaan.")
                if Timer.updatedAt and Timer.updatedAt >= Travel.npcAt then
                    Travel.npcAt = nil
                    if Timer.failed then Timer.giveUpRead = true end
                    return false
                elseif os.clock() - Travel.npcAt > Timer.rate * 2 + 8 then
                    Travel.npcAt = nil
                    Timer.giveUpRead = true
                    Log.add("the boss timers could not be read: " .. tostring(Timer.reason))
                    return false
                end
                Timer.ask()
            end
            return true
        end
    end
    Timer.giveUpRead = true
    Log.add("Leefaan not found in Town")
    return false
end

--==============================================================--
-- BOSS EVENTS
--==============================================================--

local Track = { info = {}, last = "No boss event yet." }

function Track.fresh(info)
    return info and (info.state == "warn" or info.state == "up") and os.clock() - info.at < CONFIG.WARN_FRESH
end

table.insert(UI.connections, Net.event("Boss").OnClientEvent:Connect(function(data)
    if type(data) ~= "table" then return end
    local def = data.def
    if not KIND[def or ""] and not SEA[baseZone(data.zone)] then return end
    Log.add("boss event at " .. place() .. ": " .. Log.describe(data))
    local now = os.clock()
    if data.t == "pre" then
        Track.preAt = now
        Track.last = "A great boss wakes in 1 minute."
        return
    end
    if not def then return end
    local info = Track.info[def] or {}
    Track.info[def] = info
    info.kind = KIND[def] or "boss"
    if data.zone then
        info.zone = baseZone(data.zone)
    elseif not info.zone and Mobs.ZONE_OF and Mobs.ZONE_OF[def] then
        info.zone = Mobs.ZONE_OF[def]
    end
    pcall(Timer.onEvent, def, info.kind, info.zone, data.t)
    if tonumber(data.x) then info.x, info.y = data.x, data.y end
    info.at = now
    if data.t == "warn" then
        info.state = "warn"
        Spots.learn(def, info.zone, info.x, info.y)
        Track.last = string.format("%s comes in 10 s (%s).", bossName(def), MAP_NAMES[info.zone or ""] or "?")
    elseif data.t == "spawn" then
        info.state = "up"
        Track.last = bossName(def) .. " has appeared."
    elseif data.t == "dead" then
        info.state = "dead"
        Track.last = bossName(def) .. " was defeated."
    end
end))

--==============================================================--
-- COMBAT EVENT RECORDER
-- Attacks of monsters (not our own skills) are written to seaboss_events.txt,
-- EVENT_SAMPLES per kind, so the dodge can be checked against real data.
--==============================================================--

local Recorder = { counts = {}, lines = {}, changed = false, savedAt = 0 }
local QUIET = { dmg = true, heal = true, num = true, hit = true, xp = true, cd = true, buff = true, proc = true,
    sx = true, manim = true, pdmg = true, status = true }

function Recorder.add(e)
    local key = tostring(e.t) .. ":" .. tostring(e.k)
    local count = Recorder.counts[key] or 0
    if count >= CONFIG.EVENT_SAMPLES or #Recorder.lines >= 3000 then return end
    Recorder.counts[key] = count + 1
    table.insert(Recorder.lines, string.format("[%8.1f] %s me=(%.0f,%.0f) %s",
        os.clock() - Log.startedAt, getZone(), tonumber(Me.x) or 0, tonumber(Me.y) or 0, Log.describe(e)))
    Recorder.changed = true
end

function Recorder.save(now)
    if not Recorder.changed or (not now and os.clock() - Recorder.savedAt < 15) then return end
    Recorder.changed, Recorder.savedAt = false, os.clock()
    pcall(writefile, "seaboss_events.txt", table.concat(Recorder.lines, "\n"))
end

--==============================================================--
-- DODGE
-- Sea boss attacks arrive on the "Combat" remote as t="sbfx" with k = kind.
-- The game's own handler turns that into t = kind before we see it (it changes
-- the same table), so both are read. Shapes come from the client renderer
-- (Client.SeaBossFx) and Shared.Config.GW03Defs:
--   tele      red mark: circle / cone / line / ring, hits after d s
--   wave      ring growing from r0 to r1 at sp, gaps (gn, ga, gh) are safe
--   gaps      disc r, safe only in gn sectors (ga + n*tau/gn, +-gh), after d s
--   safe      danger everywhere except the zones z = { x, y, r, _, angle } (cone
--             behind a pillar when angle and `half` are set), after d s
--   beam, spinbeam, charge, vortex: lines and circles for d s
-- The Wyrm (t="gw03", k = attack): slap (half ellipse on side f), undertow
-- (lines l = { angle, length }, width w), lock (ambush circle), dive, cracks,
-- pool, drip, beams, flood (safe only inside the coral pockets p).
-- Not dodged: projectiles (bar, rings, spiral, fan, blades), the Wyrm's eddy
-- (its basic attack, 225 around it: our attacks only reach 185).
-- Every attack becomes a hazard: a shape and the time it hurts. The planner
-- tries the eight walk directions for several walk times and takes the one that
-- stays out of all of them and ends closest to where we want to be.
-- seaboss_dodge.txt: what was dodged, and how far from the edge we were when it hit.
--==============================================================--

local Dodge = { hazards = {}, known = {}, freeCache = {}, active = false, lastDirection = 0,
    lines = {}, changed = false, savedAt = 0, dodged = 0, hits = 0, near = 0 }

Dodge.directions = {}
for step = 0, 7 do
    local angle = step * math.pi / 4
    Dodge.directions[step + 1] = { math.cos(angle), math.sin(angle) }
end
Dodge.walkTimes = { 0.15, 0.35, 0.6, 0.95, 1.4, 2, 3 }

local function num(value, default)
    return tonumber(value) or default
end

function Dodge.log(text)
    if #Dodge.lines >= 2000 then table.remove(Dodge.lines, 1) end
    table.insert(Dodge.lines, string.format("[%8.1f] %s", os.clock() - Log.startedAt, text))
    Dodge.changed = true
end

function Dodge.save(now)
    if not Dodge.changed or (not now and os.clock() - Dodge.savedAt < 10) then return end
    Dodge.changed, Dodge.savedAt = false, os.clock()
    pcall(writefile, "seaboss_dodge.txt", table.concat(Dodge.lines, "\n"))
end

function Dodge.clear()
    Dodge.hazards = {}
    Dodge.active = false
end

-- from / to: seconds from now. distance(x, y, clock): how far outside the danger
-- a point is (negative = inside). hit: seconds from now when it lands (for the result line).
function Dodge.add(from, to, distance, options)
    if #Dodge.hazards >= 120 then return end
    options = options or {}
    local now = os.clock()
    local hazard = {
        from = now + from,
        to = now + math.min(to, 20),
        distance = distance,
        margin = options.margin or CONFIG.DODGE_MARGIN,
        soft = options.soft or 8,
        step = options.step or 0.2,
        kind = Dodge.kind or "?",
    }
    table.insert(Dodge.hazards, hazard)
    -- When it lands: how far from its edge were we?
    local hit = options.hit
    if hit and hit >= 0 then
        task.delay(math.min(hit, 20), function()
            local px, py = getPosition()
            if not px or not running then return end
            local ok, clearance = pcall(distance, px, py, os.clock())
            if not ok then return end
            if clearance < 0 then
                Dodge.hits = Dodge.hits + 1
            elseif clearance < hazard.margin then
                Dodge.near = Dodge.near + 1
            end
            Dodge.log(string.format("RESULT %s: %s %.0f from the edge at %s", hazard.kind,
                clearance < 0 and "HIT, inside by" or "safe,", math.abs(clearance), place()))
        end)
    end
end

-- An attack that lands once, `delay` seconds from now.
function Dodge.addHit(delay, distance, options)
    options = options or {}
    options.hit = delay
    Dodge.add(delay - CONFIG.DODGE_LEAD, delay + 0.15, distance, options)
end

-- Shapes ---------------------------------------------------------

function Dodge.circle(x, y, radius)
    return function(px, py)
        return math.sqrt((px - x)^2 + (py - y)^2) - radius
    end
end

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

-- How far an angle is from the middle of the nearest gap (gn gaps at ga + n*tau/gn).
local function gapOff(angle, gn, ga)
    local step = math.pi * 2 / gn
    return math.abs(((angle - ga + step / 2) % step) - step / 2)
end

-- Several shapes: the deepest one counts.
function Dodge.union(list)
    return function(px, py, clock)
        local best = math.huge
        for _, shape in ipairs(list) do best = math.min(best, shape(px, py, clock)) end
        return best
    end
end

-- Danger everywhere except inside the safe shapes (positive inside a safe shape).
function Dodge.onlySafe(list)
    return function(px, py, clock)
        local best = -math.huge
        for _, shape in ipairs(list) do best = math.max(best, shape(px, py, clock)) end
        return best
    end
end

-- Sea boss attacks ----------------------------------------------

function Dodge.telegraph(e)
    local x, y = num(e.x), num(e.y)
    local delay = num(e.d, 1)
    local follow = e.follow or e.fol
    if follow ~= nil and follow == Entities.localId() then return end -- glued to us
    if not x or not y then return end
    if e.shape == "cone" then
        local half = num(e.half)
        if not half then
            local full = num(e.ang) or num(e.deg) or num(e.arc)
            half = full and full / 2 or 0.6
        end
        if half > math.pi then half = math.rad(half) end
        local angle = e.dx and math.atan2(num(e.dy, 0), num(e.dx, 1)) or num(e.a, 0)
        Dodge.addHit(delay, Dodge.cone(x, y, angle, num(e.len) or num(e.r, 170), half))
    elseif e.shape == "line" then
        local length = num(e.len, 200)
        local angle = e.dx and math.atan2(num(e.dy, 0), num(e.dx, 1)) or num(e.a, 0)
        Dodge.addHit(delay, Dodge.segment(x, y, x + math.cos(angle) * length, y + math.sin(angle) * length,
            num(e.w, 56) / 2))
    elseif e.shape == "ring" then
        Dodge.addHit(delay, Dodge.band(x, y, num(e.inner, 0), num(e.r, 380)))
    else
        local radius = num(e.r, 18)
        Dodge.addHit(delay, follow ~= nil and Dodge.entityCircle(follow, x, y, radius) or Dodge.circle(x, y, radius))
    end
end

-- Ring growing from r0 to r1; with gn the gaps in it are safe.
function Dodge.wave(e)
    local x, y = num(e.x), num(e.y)
    if not x or not y then return end
    local r0, r1, speed, width = num(e.r0, 0), num(e.r1, 190), math.max(num(e.sp, 140), 1), num(e.w, 18)
    local gn, ga, gh = num(e.gn), num(e.ga, 0), num(e.gh, 0)
    local start = os.clock()
    Dodge.add(0, (r1 - r0) / speed, function(px, py, clock)
        local dx, dy = px - x, py - y
        local radius = r0 + speed * math.max(0, clock - start)
        local outside = math.abs(math.sqrt(dx * dx + dy * dy) - radius) - width / 2
        if gn and gn > 0 and outside < 0 then
            local off = gapOff(math.atan2(dy / 0.8, dx), gn, ga)
            if off <= gh then return (gh - off) * math.max(radius, 20) end
        end
        return outside
    end, { step = 0.08, margin = 5 })
end

-- Disc of radius r after d s; only gn sectors are safe.
function Dodge.gaps(e)
    local x, y, r = num(e.x), num(e.y), num(e.r)
    local gn = num(e.gn)
    if not x or not y or not r or not gn or gn <= 0 then return end
    local ga, gh, squash = num(e.ga, 0), num(e.gh, 0.3), e.flat and 1 or 0.8
    local delay = num(e.d, 2)
    local shape = function(px, py)
        local dx, dy = px - x, (py - y) / squash
        local distance = math.sqrt(dx * dx + dy * dy)
        if distance > r then return distance - r end
        local off = gapOff(math.atan2(dy, dx), gn, ga)
        local reach = math.max(distance, 20)
        if off <= gh then return (gh - off) * reach end
        return -math.min(r - distance, (off - gh) * reach)
    end
    -- Into a gap from the start: it may be on the other side of the boss.
    Dodge.add(0, delay + 0.2, shape, { step = 0.25, hit = delay })
end

-- Danger everywhere but the safe zones, after d s.
function Dodge.safe(e)
    if type(e.z) ~= "table" or #e.z == 0 then return end
    local zones = {}
    for _, zone in ipairs(e.z) do
        local zx, zy, zr = num(zone[1]), num(zone[2]), num(zone[3])
        if zx and zy and zr then
            local angle = num(zone[5])
            if angle and num(e.half) then
                -- The shadow behind a pillar: a cone from the pillar, away from the boss.
                local half, reach = num(e.half), zr + num(e.len, 100)
                table.insert(zones, function(px, py)
                    local dx, dy = px - zx, py - zy
                    local distance = math.sqrt(dx * dx + dy * dy)
                    local off = math.atan2(dy, dx) - angle
                    off = math.abs(math.atan2(math.sin(off), math.cos(off)))
                    return math.min((half - off) * math.max(distance, 20), reach - distance)
                end)
            else
                table.insert(zones, function(px, py)
                    return zr - math.sqrt((px - zx)^2 + ((py - zy) / 0.8)^2)
                end)
            end
        end
    end
    if #zones == 0 then return end
    local delay = num(e.d, 3)
    Dodge.add(0, delay + 0.3, Dodge.onlySafe(zones), { step = 0.25, hit = delay, margin = 6 })
end

function Dodge.beam(e)
    local x, y = num(e.x), num(e.y)
    if not x or not y then return end
    local length = num(e.len, 400)
    local dx, dy = num(e.dx, 1), num(e.dy, 0)
    Dodge.add(0, num(e.d, 0.8), Dodge.segment(x, y, x + dx * length, y + dy * length, num(e.w, 30) / 2),
        { hit = 0.1 })
end

function Dodge.spinbeam(e)
    local x, y = num(e.x), num(e.y)
    if not x or not y then return end
    local count, length, half = math.max(1, num(e.n, 2)), num(e.len, 400), num(e.w, 24) / 2
    local a0, rate, duration = num(e.a, 0), num(e.rate, 1), num(e.d, 4)
    local start = os.clock()
    Dodge.add(0, duration, function(px, py, clock)
        local base = a0 + rate * math.max(0, clock - start)
        local best = math.huge
        for index = 0, count - 1 do
            local angle = base + index * math.pi * 2 / count
            best = math.min(best, Dodge.segment(x, y, x + math.cos(angle) * length,
                y + math.sin(angle) * length, half)(px, py))
        end
        return best
    end, { step = 0.1 })
end

function Dodge.charge(e)
    local x, y = num(e.x), num(e.y)
    if not x or not y then return end
    local fromX, fromY = entityPosition(e.o ~= nil and Entities.get(e.o) or nil)
    local duration = num(e.d, 0.8)
    if fromX then
        Dodge.add(0, duration + 0.2, Dodge.segment(fromX, fromY, x, y, 45), { hit = duration })
    else
        Dodge.addHit(duration, Dodge.circle(x, y, 60))
    end
end

function Dodge.vortex(e)
    local x, y = num(e.x), num(e.y)
    if not x or not y then return end
    Dodge.add(0, num(e.d, 3), Dodge.circle(x, y, num(e.r, 80)), { step = 0.3 })
end

Dodge.SEA = {
    tele = Dodge.telegraph, wave = Dodge.wave, gaps = Dodge.gaps, safe = Dodge.safe,
    beam = Dodge.beam, spinbeam = Dodge.spinbeam, charge = Dodge.charge, vortex = Dodge.vortex,
}
-- Sea boss kinds that need no dodge (effects, sounds, or the blast of a tele already planned).
Dodge.SEA_INFO = { shieldOn = true, shieldOff = true, aura = true, cloneIn = true, cast = true, pground = true,
    doomBlast = true, ringBoom = true, bar = true }

-- The Wyrm ------------------------------------------------------

local W = type(Ritual.K) == "table" and Ritual.K or {}
local function wyrmDef(name, key, default)
    local group = W[name]
    return type(group) == "table" and num(group[key], default) or default
end

-- Half ellipse beside (x, y) on side f: from x + f*off out to x + f*(off + rx), ry high.
function Dodge.slapShape(x, y, f, rx, ry, off)
    return function(px, py)
        local u = (px - x) * f - off
        local v = py - y
        if u < 0 then return math.max(-u, math.abs(v) - ry) end
        local e = math.sqrt((u / rx)^2 + (v / ry)^2)
        return (e - 1) * math.min(rx, ry)
    end
end

-- A list of points { x, y } in e.p, each a circle of radius r.
local function circles(points, radius)
    local list = {}
    for _, point in ipairs(type(points) == "table" and points or {}) do
        if type(point) == "table" and num(point[1]) and num(point[2]) then
            table.insert(list, Dodge.circle(point[1], point[2], radius))
        end
    end
    return list
end

Dodge.WYRM = {
    slap = function(e)
        local x, y = num(e.x), num(e.y)
        if not x or not y then return end
        Dodge.addHit(num(e.hit, wyrmDef("SLAP", "hit", 1.033)), Dodge.slapShape(x, y, num(e.f, -1),
            wyrmDef("SLAP", "rx", 208), wyrmDef("SLAP", "ry", 69), wyrmDef("SLAP", "off", 60)))
    end,
    undertow = function(e)
        local x, y = num(e.x), num(e.y)
        if not x or not y or type(e.l) ~= "table" then return end
        local half = num(e.w, wyrmDef("UNDERTOW", "w", 84)) / 2
        local lines = {}
        for _, line in ipairs(e.l) do
            local angle, length = num(line[1]), num(line[2], wyrmDef("UNDERTOW", "len", 600))
            if angle then
                table.insert(lines, Dodge.segment(x, y, x + math.cos(angle) * length, y + math.sin(angle) * length, half))
            end
        end
        if #lines > 0 then
            Dodge.addHit(num(e.hit, wyrmDef("UNDERTOW", "hit", 0.467)), Dodge.union(lines))
        end
    end,
    lock = function(e)
        local x, y = num(e.x), num(e.y)
        if not x or not y then return end
        Dodge.addHit(num(e.hit, 1.35), Dodge.circle(x, y, num(e.r, wyrmDef("AMBUSH", "r", 91))))
    end,
    pool = function(e)
        local x, y = num(e.x), num(e.y)
        if not x or not y then return end
        Dodge.add(0, num(e.d, wyrmDef("AMBUSH", "poolT", 4)),
            Dodge.circle(x, y, num(e.r, wyrmDef("AMBUSH", "poolR", 78))), { step = 0.3 })
    end,
    dive = function(e)
        local x, y = num(e.x), num(e.y)
        if not x or not y then return end
        Dodge.addHit(num(e.hit, wyrmDef("DIVE", "hit", 1.6)), Dodge.circle(x, y, num(e.r, wyrmDef("DIVE", "r", 113))))
    end,
    cracks = function(e)
        local list = circles(e.p, num(e.r, wyrmDef("DIVE", "crackR", 60)))
        if #list > 0 then Dodge.addHit(num(e.at, 0.45), Dodge.union(list)) end
    end,
    drip = function(e)
        local list = circles(e.p, num(e.r, wyrmDef("DRIP", "r", 53)))
        if #list > 0 then Dodge.addHit(num(e.d, wyrmDef("DRIP", "tele", 1)), Dodge.union(list)) end
    end,
    beams = function(e)
        local list = circles(e.p, num(e.r, wyrmDef("FLOOD", "beamR", 36)))
        if #list > 0 then Dodge.addHit(num(e.mark, 0.3) + num(e.act, 0.6), Dodge.union(list)) end
    end,
    -- Only the coral pockets are safe.
    flood = function(e)
        local radius = num(e.r, wyrmDef("FLOOD", "pocketR", 45))
        local pockets = {}
        for _, point in ipairs(type(e.p) == "table" and e.p or {}) do
            local x, y = num(point[1]), num(point[2])
            if x and y then
                table.insert(pockets, function(px, py) return radius - math.sqrt((px - x)^2 + (py - y)^2) end)
            end
        end
        if #pockets == 0 then return end
        local delay = num(e.d, wyrmDef("FLOOD", "warn", 0.5))
        Dodge.add(0, delay + 0.6, Dodge.onlySafe(pockets), { step = 0.15, hit = delay, margin = 4 })
    end,
}

-- Rahu (V2.2) -------------------------------------------------------
-- Shapes from Client.GW03Fx and Shared.Config.GW03Defs (K, WHIRL, TOUGH), checked
-- against a logged fight (rahu_*_events.txt).

local TOUGH = type(Ritual.TOUGH) == "table" and Ritual.TOUGH or {}
local WHIRL = type(Ritual.WHIRL) == "table" and Ritual.WHIRL or {}

-- Safe Zones of a big boss, Rahu's life link and its reflect window.
local Shelter = { zones = {}, active = false }   -- [sid] = { list = { {x, y} }, r, untilAt }
local Escape = { untilAt = 0, active = false }    -- Rahu's life link
local Reflect = { untilAt = 0 }                    -- Rahu reflects shots until
local Retreat = { on = false, since = 0, logAt = 0, lastHp = nil, used = 0 } -- low HP: away from Rahu

-- Projectiles flying straight out of (x, y) along `angles`. along(dt) is how far
-- they are from (x, y) dt seconds after t0 (nil: gone). Between two samples a
-- projectile moves `speed * step`, so half of that is added along its ray.
function Dodge.rays(x, y, angles, along, speed, radius, t0, life, step)
    local rays = {}
    for _, angle in ipairs(angles) do table.insert(rays, { math.cos(angle), math.sin(angle) }) end
    if #rays == 0 then return end
    local smear = speed * step / 2
    local now = os.clock()
    Dodge.add(math.max(0, t0 - now - CONFIG.DODGE_LEAD), t0 - now + life, function(px, py, clock)
        local rho = along(clock - t0)
        if not rho then return 999 end
        local dx, dy = px - x, py - y
        local best = math.huge
        for _, ray in ipairs(rays) do
            local forward = dx * ray[1] + dy * ray[2]
            local side = -dx * ray[2] + dy * ray[1]
            local gap = math.max(0, math.abs(forward - rho) - smear)
            best = math.min(best, math.sqrt(side * side + gap * gap) - radius)
        end
        return best
    end, { step = step, margin = 6, hit = math.max(0, t0 - now) + 0.3 })
end

-- One ring of n orbs (orb i at angle i * tau / n + rot), the gap orbs g .. g+gap-1
-- missing. Only the orbs next to our angle are checked.
function Dodge.orbRing(x, y, n, g, gap, rot, speed, range, radius, t0)
    local step = math.pi * 2 / n
    local now = os.clock()
    local life = range / speed
    Dodge.add(math.max(0, t0 - now - CONFIG.DODGE_LEAD), t0 - now + life, function(px, py, clock)
        local dt = clock - t0
        if dt < 0 or dt > life then return 999 end
        local rho = speed * dt
        local dx, dy = px - x, py - y
        local center = math.floor((math.atan2(dy, dx) - rot) / step + 0.5)
        local best = 999
        for i = center - 2, center + 2 do
            if (i - g) % n >= gap then
                local angle = i * step + rot
                local c, s = math.cos(angle), math.sin(angle)
                local forward = dx * c + dy * s
                local side = -dx * s + dy * c
                local off = math.max(0, math.abs(forward - rho) - speed * 0.05)
                best = math.min(best, math.sqrt(side * side + off * off) - radius)
            end
        end
        return best
    end, { step = 0.1, margin = 5, hit = math.max(0, t0 - now) + 0.4 })
end

local RINGS = W.RINGS or {}
local BLADES = W.BLADES or {}
Dodge.ringPlan = {}

-- The fan of boomerang blades: out at `out` to `reach`, then back at `back`.
function Dodge.blades(e, t0)
    local x, y = num(e.x), num(e.y)
    if not x or not y or type(e.aims) ~= "table" then return end
    local count = math.max(1, num(e.fan, num(BLADES.fan, 7)))
    local spread = math.rad(num(e.sp, num(BLADES.spread, 54)))
    local reach, out, back = num(e.reach, num(BLADES.reach, 420)), num(e.out, num(BLADES.out, 760)),
        num(e.back, num(BLADES.back, 600))
    local angles = {}
    for _, aim in ipairs(e.aims) do
        aim = num(aim)
        if aim then
            for index = 0, count - 1 do
                table.insert(angles, aim - spread / 2 + spread * index / math.max(1, count - 1))
            end
        end
    end
    local outTime = reach / out
    local life = outTime + reach / back
    Dodge.rays(x, y, angles, function(dt)
        if dt < 0 or dt > life then return nil end
        if dt <= outTime then return out * dt end
        return reach - back * (dt - outTime)
    end, out, num(e.r, num(BLADES.r, 12)) + CONFIG.BODY, t0, life, 0.08)
end

Dodge.WYRM.charge = function(e)
    -- 0.6 s before the orb rings: plan them now (each next ring turns RINGS.turn degrees).
    local x, y = num(e.x), num(e.y)
    if not x or not y then return end
    local n, g, gap = num(e.n, num(RINGS.orbs, 24)), num(e.g, 0), num(e.gap, num(RINGS.gap, 3))
    local start = os.clock() + num(e.d, num(RINGS.tele, 0.6))
    local turn = math.rad(num(RINGS.turn, 10))
    Dodge.ringPlan = { at = os.clock(), x = x, y = y, g = g, keys = {} }
    for index = 0, 2 do
        local rot = index * turn
        Dodge.ringPlan.keys[math.floor(rot * 100 + 0.5)] = true
        Dodge.orbRing(x, y, n, g, gap, rot, num(RINGS.speed, 440), num(RINGS.range, 700),
            num(RINGS.r, 10) + CONFIG.BODY, start + index * num(RINGS.every, 0.45))
    end
end
Dodge.WYRM.rings = function(e)
    local x, y = num(e.x), num(e.y)
    if not x or not y then return end
    local plan = Dodge.ringPlan
    local key = math.floor(num(e.rot, 0) * 100 + 0.5)
    if plan.at and os.clock() - plan.at < 5 and plan.x == x and plan.y == y and plan.keys[key] then return end
    Dodge.orbRing(x, y, num(e.n, 24), num(e.g, 0), num(e.gap, 3), num(e.rot, 0), num(e.v, 440), num(e.R, 700),
        num(e.r, 10) + CONFIG.BODY, os.clock())
end
Dodge.WYRM.fan = function(e)
    Dodge.fanAt = os.clock()
    Dodge.blades(e, os.clock() + num(e.d, num(BLADES.tele, 0.5)))
end
Dodge.WYRM.blades = function(e)
    if Dodge.fanAt and os.clock() - Dodge.fanAt < 1.2 then return end -- planned from the fan
    Dodge.blades(e, os.clock())
end
-- Guard: a ring wave from r0 to r1 at v, w wide, after tele.
Dodge.WYRM.tgRing = function(e)
    local x, y = num(e.x), num(e.y)
    if not x or not y then return end
    local ring = type(TOUGH.ring) == "table" and TOUGH.ring or {}
    local r0, r1 = num(e.r0, num(ring.r0, 40)), num(e.r1, num(ring.r1, 560))
    local speed = math.max(num(e.v, num(ring.speed, 700)), 1)
    local half = num(e.w, num(ring.w, 56)) / 2 + CONFIG.BODY
    local t0 = os.clock() + num(e.tele, num(ring.tele, 0.6))
    local life = (r1 - r0) / speed
    local smear = speed * 0.05 / 2
    Dodge.add(math.max(0, t0 - os.clock() - CONFIG.DODGE_LEAD), t0 - os.clock() + life, function(px, py, clock)
        local dt = clock - t0
        if dt < 0 or dt > life then return 999 end
        local distance = math.sqrt((px - x)^2 + (py - y)^2)
        return math.max(0, math.abs(distance - (r0 + speed * dt)) - smear) - half
    end, { step = 0.05, margin = 6, hit = t0 - os.clock() + 0.2 })
end
-- Bloodtide Whirlpool: red circles that pull in after tele; new ones every WHIRL.every s.
Dodge.WYRM.whirl = function(e)
    local list = circles(e.p, num(e.r, num(WHIRL.r, 80)) + num(WHIRL.pad, 5) + 10)
    if #list == 0 then return end
    local tele = num(e.tele, num(WHIRL.tele, 0.8))
    Dodge.add(0, tele + num(WHIRL.every, 3) + 0.3, Dodge.union(list), { step = 0.25, hit = tele })
end
-- Life link: out of the box around Rahu until tgFree / tgCut.
local function linkStart(e, why)
    Escape.untilAt = os.clock() + 15
    if e.id ~= nil then Escape.bossId = e.id end
    Dodge.log("link: " .. why .. " " .. Log.describe(e))
end
Dodge.WYRM.tgLink = function(e)
    local me = Entities.localId()
    for _, id in pairs(type(e.to) == "table" and e.to or { e.to }) do
        if id == me or tostring(id) == tostring(me) then linkStart(e, "tgLink") return end
    end
end
Dodge.WYRM.tgYou = function(e) linkStart(e, "tgYou") end
Dodge.WYRM.tgFree = function() Escape.untilAt = 0 end
-- Flood (phase 2): floodGo warns d s early, the safe coral pockets come only 0.5 s before
-- it hits. In a logged fight they were around the arena middle: be there by then.
Dodge.WYRM.floodGo = function(e) Dodge.floodUntil = os.clock() + num(e.d, 6) + 1 end
Dodge.WYRM.tgCut = function() Escape.untilAt = 0 end
-- Reflect window: rwTele (starts in d s), rwOn/rwPause (left s), rwOff/rwCancel.
local REFLECT_WIN = type(W.REFLECT_WIN) == "table" and W.REFLECT_WIN or {}
Dodge.WYRM.rwTele = function(e)
    Reflect.untilAt = os.clock() + num(e.d, num(REFLECT_WIN.tele, 0.8)) + num(REFLECT_WIN.dur, 5) + 0.5
end
Dodge.WYRM.rwOn = function(e) Reflect.untilAt = os.clock() + num(e.left, num(REFLECT_WIN.dur, 5)) + 0.5 end
Dodge.WYRM.rwPause = function(e) Reflect.untilAt = os.clock() + num(e.left, 3) + 0.5 end
Dodge.WYRM.rwOff = function() Reflect.untilAt = 0 end
Dodge.WYRM.rwCancel = function() Reflect.untilAt = 0 end
-- Logged fight: no rwTele/rwOn came, but rsoak / rcatch (Rahu catching our shots)
-- do while the window is on: they keep "holding fire" on for a moment.
Dodge.WYRM.rsoak = function() Reflect.untilAt = math.max(Reflect.untilAt, os.clock() + 2.5) end
Dodge.WYRM.rcatch = Dodge.WYRM.rsoak
-- A shot sent back at its shooter: from (x, y) along a, r far at v.
Dodge.WYRM.rshot = function(e)
    Reflect.untilAt = math.max(Reflect.untilAt, os.clock() + 2.5)
    local x, y, angle, speed, reach = num(e.x), num(e.y), num(e.a), num(e.v, 400), num(e.r)
    if not x or not y or not angle or not reach or speed <= 0 then return end
    Dodge.rays(x, y, { angle }, function(dt)
        if dt < 0 or dt > reach / speed then return nil end
        return speed * dt
    end, speed, num(REFLECT_WIN.r, 10) + CONFIG.BODY, os.clock(), reach / speed + 0.1, 0.08)
end

-- Safe Zones (all big bosses of the reef).
function Shelter.add(e)
    local sid = e.sid
    if sid == nil or type(e.z) ~= "table" then return end
    local list = {}
    for _, point in ipairs(e.z) do
        if type(point) == "table" and num(point[1]) and num(point[2]) then table.insert(list, { point[1], point[2] }) end
    end
    if #list == 0 then return end
    Shelter.zones[tostring(sid)] = { list = list, r = num(e.r, 42), untilAt = os.clock() + num(e.d, 7) - 0.2 }
    Dodge.log("safe zone " .. Log.describe(e) .. " at " .. place())
end

function Shelter.remove(e)
    if e.sid ~= nil then Shelter.zones[tostring(e.sid)] = nil end
end

-- Events --------------------------------------------------------

function Dodge.fromPlayer(e)
    for _, key in ipairs({ "by", "src", "o", "m" }) do
        local id = e[key]
        if id ~= nil and type(id) ~= "table" then
            local entity = Entities.get(id)
            if entity and entity.kind == "player" then return true end
        end
    end
    return false
end

-- Each kind once in the dodge log, with its fields, so new attacks can be found.
function Dodge.logKind(kind, e, handled)
    if Dodge.known[kind] then return end
    Dodge.known[kind] = true
    Dodge.log(string.format("%s %s: %s", handled and "dodges" or "ignores", kind, Log.describe(e)))
end

function Dodge.onEvent(e)
    local t = tostring(e.t)
    if QUIET[t] then return end
    if t == "bsafe" or t == "bsafeOff" then
        Recorder.add(e)
        Dodge.logKind(t, e, CONFIG.DODGE and CONFIG.SHELTER)
        if t == "bsafe" then Shelter.add(e) else Shelter.remove(e) end
        return
    end
    -- Rahu's attacks name the player they aim at in src: not ours.
    if t ~= "gw03" and Dodge.fromPlayer(e) then return end
    Recorder.add(e)
    local kind, handler
    if t == "gw03" then
        kind = "gw03/" .. tostring(e.k)
        handler = Dodge.WYRM[e.k]
    elseif t == "sbfx" and type(e.k) == "string" then
        kind = "sbfx/" .. e.k
        handler = Dodge.SEA[e.k]
    elseif Dodge.SEA[t] or Dodge.SEA_INFO[t] then
        kind = "sbfx/" .. t .. (e.shape and ("/" .. tostring(e.shape)) or "")
        handler = Dodge.SEA[t]
    else
        return
    end
    if not CONFIG.DODGE then handler = nil end
    Dodge.logKind(kind, e, handler ~= nil)
    if handler then
        Dodge.kind = kind
        Dodge.dodged = Dodge.dodged + 1
        handler(e)
    end
end

table.insert(UI.connections, Net.event("Combat").OnClientEvent:Connect(function(events)
    if not running or type(events) ~= "table" or not SEA[getZone()] then return end
    for _, e in ipairs(events) do
        if type(e) == "table" then
            local ok, problem = pcall(Dodge.onEvent, e)
            if not ok and not Dodge.known["error " .. tostring(e.t)] then
                Dodge.known["error " .. tostring(e.t)] = true
                Dodge.log("ERROR " .. tostring(e.t) .. "/" .. tostring(e.k) .. ": " .. tostring(problem))
            end
        end
    end
end))

table.insert(UI.connections, Net.event("BossBomb").OnClientEvent:Connect(function(data)
    if not running or not CONFIG.DODGE or type(data) ~= "table" or not SEA[getZone()] then return end
    if not tonumber(data.x) or not tonumber(data.y) then return end
    Dodge.kind = "bomb"
    Dodge.logKind("bomb", data, true)
    Dodge.addHit(num(data.d, 1.5), Dodge.circle(data.x, data.y, num(data.r, 150)))
end))

-- Planner --------------------------------------------------------

function Dodge.prune()
    local now = os.clock()
    for index = #Dodge.hazards, 1, -1 do
        if now >= Dodge.hazards[index].to then table.remove(Dodge.hazards, index) end
    end
end

function Dodge.speed()
    local derived = type(Store.data) == "table" and Store.data.derived
    return math.clamp(derived and tonumber(derived.move) or 66, 30, 132)
end

-- How far we can walk in each direction before a wall.
function Dodge.freeDistances(px, py, reach)
    local cache = Dodge.freeCache
    if cache.x and math.abs(cache.x - px) < 4 and math.abs(cache.y - py) < 4 and cache.zone == getZone() then
        return cache.list
    end
    local list, col = {}, World.col
    for index, direction in ipairs(Dodge.directions) do
        local free = reach
        if col then
            pcall(function()
                for distance = 15, reach, 15 do
                    local x, y = px + direction[1] * distance, py + direction[2] * distance
                    local rx, ry = col:resolve(x, y, CONFIG.BODY)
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

-- Cost of walking `walk` seconds in a direction and then standing still.
function Dodge.cost(samples, px, py, direction, walk, speed, free, dash, goal, limit)
    local cost = walk * 2
    for _, sample in ipairs(samples) do
        local moved
        if dash then
            moved = dash.distance * math.min(sample.t / dash.time, 1) + speed * math.clamp(sample.t - dash.time, 0, walk)
        else
            moved = speed * math.min(sample.t, walk)
        end
        moved = math.min(moved, free)
        local ok, clearance = pcall(sample.hazard.distance, px + direction[1] * moved,
            py + direction[2] * moved, sample.clock)
        clearance = (ok and clearance or 0) - sample.hazard.margin
        if clearance < 0 then
            cost = cost + 400 + math.min(-clearance, 250) * 4
            if cost >= limit then return cost end
        elseif clearance < sample.hazard.soft then
            cost = cost + (sample.hazard.soft - clearance)
        end
    end
    -- Where we end up: at range from the boss (goal.hold / goal.keep), or where we stand.
    local moved = math.min(speed * walk + (dash and dash.distance or 0), free)
    local gx = goal.x - px - direction[1] * moved
    local gy = goal.y - py - direction[2] * moved
    local distance = math.sqrt(gx * gx + gy * gy)
    return cost + math.max(0, distance - goal.hold, (goal.keep or 0) - distance) * 0.5
end

-- The game's own dodge roll (Space), when walking is not enough.
function Dodge.roll(direction)
    if os.clock() < (tonumber(Me.dodgeReady) or 0) or os.clock() < (Dodge.rollAt or 0) then return false end
    Dodge.rollAt = os.clock() + 0.4
    task.spawn(function()
        local stick = Me.touch
        Me.touch = Vector2.new(direction[1], direction[2]) * 100
        pcall(Me.dodge)
        Me.touch = stick
    end)
    return true
end

-- Moves for one tick while attacks are near. goal = { x, y, hold, keep }: where we
-- want to be (the boss and the range to keep). Returns false when nothing threatens us.
function Dodge.step(goal)
    Dodge.prune()
    Dodge.active = false
    if not CONFIG.DODGE or #Dodge.hazards == 0 then return false end
    local px, py = getPosition()
    if not px or not py then return false end
    local speed = Dodge.speed()
    local samples = Dodge.samples(px, py, speed)
    if #samples == 0 then return false end
    goal = goal or { x = px, y = py, hold = 40 }

    local free = Dodge.freeDistances(px, py, speed * 3 + 45)
    local best = Dodge.cost(samples, px, py, Dodge.directions[1], 0, speed, 0, nil, goal, math.huge)
    local bestDirection, lastCost = 0, math.huge
    for index, direction in ipairs(Dodge.directions) do
        local tolerance = index == Dodge.lastDirection and 6 or 0
        for _, walk in ipairs(Dodge.walkTimes) do
            local cost = Dodge.cost(samples, px, py, direction, walk, speed, free[index], nil, goal, best + tolerance)
            if index == Dodge.lastDirection then lastCost = math.min(lastCost, cost) end
            if cost < best then best, bestDirection = cost, index end
        end
    end
    if bestDirection ~= 0 and lastCost < best + 6 then best, bestDirection = lastCost, Dodge.lastDirection end

    local roll
    if best >= 400 and samples[1].t <= 0.6 then
        local dash = { distance = 42, time = 0.18 }
        for index, direction in ipairs(Dodge.directions) do
            if free[index] >= 30 then
                for _, walk in ipairs(Dodge.walkTimes) do
                    local cost = Dodge.cost(samples, px, py, direction, walk, speed, free[index], dash, goal, best)
                    if cost < best then best, bestDirection, roll = cost, index, true end
                end
            end
        end
    end

    Dodge.active = true
    Dodge.reason = samples[1].hazard.kind
    Dodge.lastDirection = bestDirection
    if bestDirection == 0 then
        releaseKeys()
        return true
    end
    local direction = Dodge.directions[bestDirection]
    moveToward(direction[1] * 100, direction[2] * 100)
    if roll and Dodge.roll(direction) then Dodge.log("roll against " .. tostring(Dodge.reason)) end
    return true
end

--==============================================================--
-- HUNT
--==============================================================--

-- Tialis' ritual: the state the game told us last (filled further down).
local Rite = { info = nil, infoAt = nil, askAt = -math.huge, asking = false, offering = false, offers = 0,
    offerAt = -math.huge, req = nil, reqAt = 0, problem = nil }

local Hunt = {
    dead = {},          -- [entity id] = true
    skip = {},          -- [def] = skipped until
    deathsBy = {},      -- [def] = deaths against it
    spots = {},         -- drops to walk over: { x, y, at }
    kills = { boss = 0, mini = 0, roam = 0, eye = 0, wyrm = 0 },
    deaths = 0,
    target = nil,
    fightSince = {},
}

-- Dash while walking: not while fighting or while attacks are on the ground.
function Sprint.allowed()
    return (Hunt.target == nil and #Dodge.hazards == 0) or Shelter.active or Escape.active or Retreat.on
end

function Hunt.reset()
    Hunt.target, Hunt.lootUntil, Hunt.waitAt = nil, nil, nil
    Hunt.spots = {}
end

function Hunt.skipDef(def, why)
    Hunt.skip[def] = os.clock() + CONFIG.SKIP_FOR
    Log.add("skipping " .. bossName(def) .. " for " .. CONFIG.SKIP_FOR .. " s: " .. why)
end

-- The target we fight, or the most useful one we can see on this map.
function Hunt.find()
    local now, best, bestScore = os.clock(), nil, math.huge
    for id, entity in pairs(Entities.views or {}) do
        local key = tostring(id)
        if type(entity) == "table" and entity.kind == "monster" and not Hunt.dead[key] then
            local def = entity.def or ""
            local bossId = Rite.info and Rite.info.bossId
            if bossId ~= nil and tostring(bossId) == key then def = WYRM end
            local kind = KIND[def] or (truthyFlag(entity.boss) and "boss") or (truthyFlag(entity.mini) and "mini")
            local x, y = entityPosition(entity)
            if kind and wanted(kind) and x and (Hunt.skip[def] or 0) <= now then
                local score = distanceTo(x, y) + (kind == "eye" and 500 or 0)
                if Hunt.target and Hunt.target.key == key then score = -1 end
                if score < bestScore then
                    best, bestScore = { key = key, entity = entity, def = def, kind = kind, x = x, y = y,
                        name = bossName(def) }, score
                end
            end
        end
    end
    return best
end

-- Line of sight. The narrow caves and reef walls stop our shots, so standing at range
-- is not enough: the line to the boss must be free. Uses the game's own check
-- (Collision:clearLine, the same walls the shots stop at).
local Sight = { spot = nil, searchAt = -math.huge, said = {} }

function Sight.clear(x0, y0, x1, y1)
    if not CONFIG.SIGHT then return true end
    local col = World.col
    if not col or type(col.clearLine) ~= "function" then return true end
    local ok, clear = pcall(col.clearLine, col, x0, y0, x1, y1, CONFIG.SIGHT_WIDTH)
    return not ok or clear ~= false
end

-- A spot near the boss with a clear line to it, as close to us as possible.
-- Returns { x, y } or false (none found). Kept while it stays good.
function Sight.find(target, hold, keep)
    local now = os.clock()
    local old = Sight.spot
    if old and old.key == target.key and (old.bx - target.x)^2 + (old.by - target.y)^2 < 24^2 then
        if old.none and now - Sight.searchAt < 1 then return false end
        if not old.none and now - Sight.searchAt < 3 and Sight.clear(old.x, old.y, target.x, target.y) then
            return old
        end
    end
    if now - Sight.searchAt < 0.4 and old and old.key == target.key then
        return old.none and false or old
    end
    Sight.searchAt = now
    local px, py = getPosition()
    if not px or not World.map or not World.col then return false end
    local best, bestCost
    -- Rings from the range we like down to close: a closer ring costs a little more.
    local rings = { (hold + keep) / 2, keep, hold - 4, keep * 0.65, CONFIG.SIGHT_CLOSE + 10 }
    for ring, radius in ipairs(rings) do
        for step = 0, 23 do
            local angle = step * math.pi / 12
            local cx = math.floor((target.x + math.cos(angle) * radius) / CONFIG.CELL)
            local cy = math.floor((target.y + math.sin(angle) * radius) / CONFIG.CELL)
            local x, y = (cx + 0.5) * CONFIG.CELL, (cy + 0.5) * CONFIG.CELL
            local cost = math.sqrt((x - px)^2 + (y - py)^2) + (ring - 1) * 25
            if (not bestCost or cost < bestCost) and not Nav.blocked(cx, cy)
                and Sight.clear(x, y, target.x, target.y) then
                best, bestCost = { x = x, y = y }, cost
            end
        end
    end
    local spot = best or { none = true }
    spot.key, spot.bx, spot.by = target.key, target.x, target.y
    Sight.spot = spot
    if not Sight.said[target.key] then
        Sight.said[target.key] = true
        Log.add(best and string.format("wall between us and %s: moving to (%.0f, %.0f)", target.name, best.x, best.y)
            or string.format("wall between us and %s, no clear spot around it: closing in", target.name))
    end
    return best or false
end

-- A free spot SAFE_DIST (+30) from Rahu, the nearest to us; kept while still good.
function Retreat.spot(target, px, py)
    local now = os.clock()
    local old = Retreat.target
    if old and now - old.at < 2 and (old.x - target.x)^2 + (old.y - target.y)^2 >= CONFIG.RAHU_SAFE_DIST^2 then
        return old
    end
    if not World.map or not World.col then return nil end
    local map = World.map
    local width, height = map.w or 1536, map.h or 1536
    local best, bestCost
    local radius = CONFIG.RAHU_SAFE_DIST + 30
    for _, extra in ipairs({ 0, 80, 160 }) do
        for step = 0, 23 do
            local angle = step * math.pi / 12
            local x, y = target.x + math.cos(angle) * (radius + extra), target.y + math.sin(angle) * (radius + extra)
            local cx, cy = math.floor(x / CONFIG.CELL), math.floor(y / CONFIG.CELL)
            if x > 20 and y > 20 and x < width - 20 and y < height - 20 and not Nav.blocked(cx, cy) then
                x, y = (cx + 0.5) * CONFIG.CELL, (cy + 0.5) * CONFIG.CELL
                -- Nearest to us, and not through Rahu: a spot behind it costs more.
                local cost = math.sqrt((x - px)^2 + (y - py)^2) + extra
                local tx, ty = target.x - px, target.y - py
                if (x - px) * tx + (y - py) * ty > 0 and tx * tx + ty * ty < (radius * 0.7)^2 then cost = cost + 400 end
                if not bestCost or cost < bestCost then best, bestCost = { x = x, y = y }, cost end
            end
        end
        if best then break end
    end
    if best then best.at = now end
    Retreat.target = best
    return best
end

function Hunt.fight(target)
    local now = os.clock()
    if not Hunt.target or Hunt.target.key ~= target.key then
        Log.add(string.format("fighting %s (%s) at (%.0f, %.0f) on %s", target.name, target.kind,
            target.x, target.y, getZone()))
        Hunt.low, Hunt.lowAt = math.huge, now
        Spots.learn(target.def, getZone(), target.x, target.y)
        Nav.reset()
    end
    Hunt.target, Hunt.seenAt, Hunt.lastSeenAt = target, now, now
    Hunt.fightSince[target.key] = Hunt.fightSince[target.key] or now
    -- The Wyrm has far more health than any other boss: more patience.
    local wyrm = target.kind == "wyrm"
    local giveUp = wyrm and CONFIG.WYRM_GIVE_UP or CONFIG.GIVE_UP
    local stall = wyrm and CONFIG.WYRM_STALL or CONFIG.FIGHT_STALL
    local range = wyrm and CONFIG.WYRM_RANGE or CONFIG.BOSS_RANGE
    -- Rahu reflects our shots (and heals from them): stand out of our attack range.
    local reflecting = wyrm and now < Reflect.untilAt
    if reflecting then range = CONFIG.REFLECT_RANGE end
    -- Low HP against Rahu: walk away until it is back (V2.2d).
    local hp = myHealth()
    if wyrm and hp then
        -- Logged fight: HP jumps from 40% back to 100% in a moment (heals) while the venom
        -- still runs, so coming back on HP alone walked straight into the next drop.
        local stacks, venomLeft = myVenom()
        if not CONFIG.RAHU_RETREAT then
            Retreat.on = false
        elseif not Retreat.on and (hp < CONFIG.RAHU_RETREAT_HP or stacks >= CONFIG.RAHU_VENOM_MAX) then
            Retreat.on, Retreat.since, Retreat.used = true, now, Retreat.used + 1
            Nav.reset()
            Log.add(string.format("rahu: HP %.0f%%, venom %d stacks (%.0f s): walking away to heal",
                hp * 100, stacks, venomLeft))
            Dodge.log(string.format("RETREAT at HP %.0f%%, venom %d stacks %.1f s", hp * 100, stacks, venomLeft))
        elseif Retreat.on and now - Retreat.since > 1.5 and ((hp >= CONFIG.RAHU_RETURN_HP and venomLeft <= 0)
            or (now - Retreat.since > CONFIG.RAHU_RETREAT_MAX and hp >= 0.8 and stacks < CONFIG.RAHU_VENOM_MAX)) then
            Retreat.on = false
            Nav.reset()
            Log.add(string.format("rahu: HP %.0f%%, venom %d after %.0f s, back in", hp * 100, stacks, now - Retreat.since))
            Dodge.log(string.format("RETURN at HP %.0f%%, venom %d stacks %.1f s", hp * 100, stacks, venomLeft))
        end
        -- HP and venom in the dodge log: what hurts us can be read next to the attacks.
        local venomKey = stacks * 100 + math.floor(venomLeft / 3)
        if now - Retreat.logAt >= 1 and (not Retreat.lastHp or math.abs(hp - Retreat.lastHp) >= 0.02
            or venomKey ~= Retreat.venomKey) then
            Retreat.logAt, Retreat.lastHp, Retreat.venomKey = now, hp, venomKey
            Dodge.log(string.format("hp %.0f%%, venom %d stacks %.0f s, %.0f from Rahu%s", hp * 100, stacks, venomLeft,
                distanceTo(target.x, target.y), Retreat.on and " (retreating)" or ""))
        end
    elseif not wyrm then
        Retreat.on = false
    end
    local retreating = wyrm and Retreat.on
    if now - Hunt.fightSince[target.key] > giveUp then
        Hunt.skipDef(target.def, "still alive after " .. giveUp .. " s")
        Hunt.dead[target.key] = true
        Hunt.target = nil
        return
    end
    local health = tonumber(target.entity.hpFrac) or 1
    if health < Hunt.low - (wyrm and 0 or 0.001) then Hunt.low, Hunt.lowAt = health, now end
    if now - Hunt.lowAt > stall then
        Hunt.skipDef(target.def, "it lost no health for " .. stall .. " s")
        Hunt.dead[target.key] = true
        Hunt.target = nil
        return
    end

    local distance = distanceTo(target.x, target.y)
    setStatus(wyrm and "Ritual boss fight" or "Boss fight",
        string.format("%s, %.2f%% health, %.0f away.%s", target.name, health * 100, distance,
            (retreating and string.format(" Low HP (%.0f%%): healing away from it.", (hp or 0) * 100))
            or (reflecting and " It reflects shots: holding fire.") or ""))
    local keep = range - CONFIG.BOSS_RANGE_SLACK * 2
    -- A wall between us and the boss eats our shots: find a spot with a clear line.
    local px, py = getPosition()
    local spot = nil
    if px and not retreating and distance <= range + 40 and not Sight.clear(px, py, target.x, target.y) then
        spot = Sight.find(target, range, keep)
    elseif Sight.spot and Sight.spot.key == target.key then
        Sight.spot = nil
    end
    -- Attacks on the ground: the dodge decides, it still tries to stay at range
    -- (or to reach the spot with a clear line).
    local goal = spot and { x = spot.x, y = spot.y, hold = 12 }
        or { x = target.x, y = target.y, hold = range, keep = keep }
    local flooding = wyrm and now < (Dodge.floodUntil or 0)
    local away = retreating and not flooding and px and Retreat.spot(target, px, py)
    if away then goal = { x = away.x, y = away.y, hold = 12 } end
    if flooding then goal = { x = tonumber(Ritual.CX) or 879, y = tonumber(Ritual.CY) or 626, hold = 40 } end
    if Dodge.step(goal) then
        status = status .. " Dodging " .. tostring(Dodge.reason) .. "."
        return
    end
    if flooding then
        status = status .. " Flood coming: to the arena middle."
        Nav.go(goal.x, goal.y, 30)
        return
    end
    if retreating then
        if away and distance < CONFIG.RAHU_SAFE_DIST then
            Nav.go(away.x, away.y, 10)
        elseif not away then
            moveToward(px - target.x, py - target.y)
        else
            releaseKeys()
        end
        return
    end
    if spot then
        status = status .. " Wall in the way: moving to a clear line."
        Nav.go(spot.x, spot.y, 8)
    elseif spot == false then
        -- No spot with a clear line around it: get closer, the walls matter less there.
        status = status .. " Wall in the way: closing in."
        Nav.go(target.x, target.y, CONFIG.SIGHT_CLOSE)
    elseif distance > range then
        Nav.go(target.x, target.y, range - 5)
    elseif distance < keep and px then
        -- Back off, but not behind a wall.
        local away = math.max(distance, 1)
        local bx, by = px + (px - target.x) / away * 30, py + (py - target.y) / away * 30
        if not World.map or not World.col or (Sight.clear(bx, by, target.x, target.y)
            and not Nav.blocked(math.floor(bx / CONFIG.CELL), math.floor(by / CONFIG.CELL))) then
            moveToward(px - target.x, py - target.y)
        else
            releaseKeys()
        end
    else
        releaseKeys()
    end
end

function Hunt.finished(target)
    Log.add("killed " .. target.name .. " on " .. getZone())
    if Hooks.seaKill then pcall(Hooks.seaKill, target.kind, target.name, getZone()) end
    Hunt.kills[target.kind] = (Hunt.kills[target.kind] or 0) + 1
    Hunt.deathsBy[target.def] = 0
    Hunt.target = nil
    Hunt.killedAt = os.clock()
    if target.kind == "wyrm" then Rite.askAt = -math.huge end
    Hunt.lootAt(target.x, target.y)
end

-- Walk once through a corpse spot: the drops are picked up on the way.
function Hunt.lootAt(x, y)
    if not tonumber(x) or not tonumber(y) then return end
    local now = os.clock()
    table.insert(Hunt.spots, { x = x, y = y, at = now })
    -- The walk there plus a little: far spots get more time.
    Hunt.lootUntil = math.max(Hunt.lootUntil or 0, now + CONFIG.LOOT_TIME + distanceTo(x, y) / 150)
    Nav.reset()
end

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
    -- Passed through: no waiting there, the next thing goes on at once.
    if bestDistance <= CONFIG.LOOT_PASS + 4 or Nav.go(spot.x, spot.y, CONFIG.LOOT_PASS) then
        table.remove(Hunt.spots, best)
        Nav.reset()
    end
    return #Hunt.spots == 0
end

-- One step of fighting on this map. Returns true while busy.
function Hunt.step()
    local now = os.clock()
    local old = Hunt.target
    if old and Hunt.dead[old.key] then Hunt.finished(old) end

    local target = Hunt.find()
    if target and not (Hunt.lootUntil and distanceTo(target.x, target.y) > 300) then
        Hunt.fight(target)
        return true
    end
    if Hunt.target then
        releaseKeys()
        local lost = Hunt.target
        local info = Track.info[lost.def]
        local died = info and info.state == "dead" and now - (info.at or 0) < 15
        -- Killed (by others too, when it dies far away we get no "die"): pass its spot at once.
        if not died and now - Hunt.seenAt < 3 then return true end
        Hunt.target = nil
        if died and distanceTo(lost.x, lost.y) <= CONFIG.LOOT_FAR then
            Log.add(string.format("%s died (%.0f away), passing its spot for the loot", lost.name,
                distanceTo(lost.x, lost.y)))
            Hunt.lootAt(lost.x, lost.y)
        else
            Log.add("lost sight of " .. lost.name)
        end
    end
    if Hunt.lootUntil then
        setStatus("Collecting loot", "Walking over the drops.")
        if Hunt.loot() then
            Hunt.lootUntil, Hunt.spots = nil, {}
            Nav.reset()
        end
        return true
    end
    return false
end

table.insert(UI.connections, Net.event("EntityEvent").OnClientEvent:Connect(function(data)
    if type(data) == "table" and data.t == "die" and data.id ~= nil then
        Hunt.dead[tostring(data.id)] = true
    end
end))
table.insert(UI.connections, Net.event("EntitySpawn").OnClientEvent:Connect(function(data)
    if type(data) ~= "table" then return end
    if data.id ~= nil then Hunt.dead[tostring(data.id)] = nil end
    for _, entity in pairs(data) do
        if type(entity) == "table" and entity.id ~= nil then Hunt.dead[tostring(entity.id)] = nil end
    end
end))

--==============================================================--
-- TIALIS' RITUAL
-- "gw03Info" answers { pts, need, g = golden eyes, s = sky eyes, ph = phase
-- ("dance", "boss", "rest" or none), bossId, rest }. "gw03Offer" takes
-- { req = GUID, items = { [id] = count } } at most 36 from Tialis, at most 200
-- pieces at once. 1,200 points + 1 Golden Eye + 1 Sky-Gold Eye wake the Wyrm.
--==============================================================--

local NEED = tonumber(type(Ritual.RITUAL) == "table" and Ritual.RITUAL.need) or 1200
local MAX_PIECES = tonumber(type(Ritual.RITUAL) == "table" and Ritual.RITUAL.maxPieces) or 200
local ORACLE = type(Ritual.ORACLE) == "table" and Ritual.ORACLE or { x = 1015, y = 473 }
local ARENA_X, ARENA_Y = tonumber(Ritual.CX) or 879, tonumber(Ritual.CY) or 626

-- Ore we may offer, cheapest per point first, and the eyes in the bag.
function Rite.bag()
    local mats = type(Store.data) == "table" and type(Store.data.mats) == "table" and Store.data.mats or {}
    local list, points, all = {}, 0, 0
    for id, ore in pairs(MiningDefs.ORES or {}) do
        local count = tonumber(mats[id]) or 0
        local each = tonumber(ore.points) or 0
        if count > 0 and each > 0 then
            all = all + each * count
            local plain = string.sub(tostring(id), 1, 3) == "CVO"
            local rank = RARITY_RANK[ore.rarity or ore.band or ""] or 99
            if plain and rank <= (RARITY_RANK[CONFIG.RITUAL] or 0) then
                table.insert(list, { id = id, count = count, points = each, cost = (tonumber(ore.value) or 0) / each })
                points = points + each * count
            end
        end
    end
    table.sort(list, function(a, b) return a.cost < b.cost end)
    return { list = list, points = points, all = all,
        golden = tonumber(mats[Ritual.GOLD_EYE]) or 0, sky = tonumber(mats[Ritual.SKY_EYE]) or 0 }
end

-- The last state the game told us, or nil when it is too old to trust.
function Rite.current()
    if not Rite.info or not Rite.infoAt or os.clock() - Rite.infoAt > 900 then return nil end
    return Rite.info
end

function Rite.setInfo(info, from)
    if type(info) ~= "table" then return end
    local old = Rite.info
    Rite.info, Rite.infoAt = info, os.clock()
    if not old or old.ph ~= info.ph then Log.add("ritual (" .. from .. "): " .. Log.describe(info)) end
end

-- Asks for the ritual state in its own thread, now and then.
function Rite.poll()
    if CONFIG.RITUAL == "off" or Rite.asking then return end
    local every = getZone() == Ritual.ZONE and CONFIG.RITUAL_POLL or CONFIG.RITUAL_POLL_FAR
    if os.clock() - Rite.askAt < every then return end
    Rite.askAt, Rite.asking = os.clock(), true
    task.spawn(function()
        local ok, accepted, answer = pcall(Store.request, "gw03Info", {})
        if ok and accepted and type(answer) == "table" then
            Rite.setInfo(answer, "info")
            Rite.problem = nil
        else
            local problem = tostring(ok and answer or accepted)
            if problem ~= Rite.problem then Log.add("gw03Info at " .. place() .. ": " .. problem) end
            Rite.problem = problem
        end
        Rite.asking = false
    end)
end

-- What the ritual wants from us: "fight", "offer" or nil, and a short text.
function Rite.goal()
    if CONFIG.RITUAL == "off" then return nil, "off" end
    local needLevel = tonumber(Ritual.LEVEL) or 0
    if level() > 0 and level() < needLevel then return nil, "needs Lv " .. needLevel end
    if (Hunt.skip[WYRM] or 0) > os.clock() then return nil, "Wyrm skipped for now" end
    local info = Rite.current()
    local phase = info and info.ph
    if phase == "dance" then return "fight", "Tialis is dancing" end
    if phase == "boss" then return "fight", "the Wyrm is awake" end
    if phase == "rest" then return nil, "Tialis is resting" end
    local bag = Rite.bag()
    local pts = info and tonumber(info.pts) or 0
    local need = info and tonumber(info.need) or NEED
    local golden = (info and tonumber(info.g) or 0) + bag.golden
    local sky = (info and tonumber(info.s) or 0) + bag.sky
    if pts + bag.points >= need and golden >= 1 and sky >= 1 then return "offer", "ready to offer" end
    if CONFIG.RITUAL == "join" and pts < need then
        return nil, string.format("no ore given, waiting for others (%d/%d pts)", pts, need)
    end
    local missing = {}
    if pts + bag.points < need then table.insert(missing, string.format("%d/%d pts", pts + bag.points, need)) end
    if golden < 1 then table.insert(missing, "no Golden Eye") end
    if sky < 1 then table.insert(missing, "no Sky Eye") end
    return nil, table.concat(missing, ", ")
end

-- The next offering: just enough ore, and the eyes Tialis does not have yet.
function Rite.items()
    local info = Rite.current() or {}
    local bag = Rite.bag()
    local items, pieces = {}, 0
    if (tonumber(info.g) or 0) < 1 and bag.golden > 0 then
        items[Ritual.GOLD_EYE], pieces = 1, pieces + 1
    end
    if (tonumber(info.s) or 0) < 1 and bag.sky > 0 then
        items[Ritual.SKY_EYE], pieces = 1, pieces + 1
    end
    local missing = (tonumber(info.need) or NEED) - (tonumber(info.pts) or 0)
    for _, ore in ipairs(bag.list) do
        if missing <= 0 or pieces >= MAX_PIECES then break end
        local take = math.min(ore.count, math.ceil(missing / ore.points), MAX_PIECES - pieces)
        if take > 0 then
            items[ore.id] = take
            pieces = pieces + take
            missing = missing - take * ore.points
        end
    end
    if pieces == 0 then return nil end
    return items
end

-- One step of offering at Tialis (we are on the reef).
function Rite.offer()
    local now = os.clock()
    local distance = distanceTo(ORACLE.x, ORACLE.y)
    if distance > CONFIG.OFFER_REACH then
        setStatus("Ritual", string.format("Walking to Tialis, %.0f away.", distance))
        Nav.go(ORACLE.x, ORACLE.y, CONFIG.OFFER_REACH - 6)
        return
    end
    releaseKeys()
    setStatus("Ritual", "Offering to Tialis.")
    if Rite.offering or now - Rite.offerAt < 4 then return end
    if not Rite.items() then
        Rite.askAt = -math.huge
        return
    end
    -- The same request id while a lost answer could still count, so nothing is offered twice.
    if not Rite.req or now - Rite.reqAt > 90 then Rite.req, Rite.reqAt = HttpService:GenerateGUID(false), now end
    Rite.offerAt, Rite.offering = now, true
    local req = Rite.req
    task.spawn(function()
        -- Several accounts may stand here: wait a moment (each a different time) and
        -- read what Tialis holds right now, so no ore goes in after 1,200 is reached.
        task.wait(0.5 + math.random() * 3)
        local fresh, acceptedInfo, info = pcall(Store.request, "gw03Info", {})
        if fresh and acceptedInfo and type(info) == "table" then Rite.setInfo(info, "before offer") end
        local goal = Rite.goal()
        local items = goal == "offer" and Rite.items() or nil
        if not items then
            Log.add("offer skipped: " .. tostring(goal or "nothing needed any more") .. " "
                .. Log.describe(Rite.current()))
            Rite.offerAt, Rite.offering = os.clock(), false
            return
        end
        local ok, accepted, answer = pcall(Store.request, "gw03Offer", { req = req, items = items })
        Log.add("gw03Offer " .. Log.describe(items) .. ": " .. tostring(ok and accepted) .. " "
            .. Log.describe(ok and answer or accepted))
        if ok and accepted then
            Rite.req = nil
            Rite.offers = Rite.offers + 1
            if type(answer) == "table" and type(answer.info) == "table" then Rite.setInfo(answer.info, "offer") end
        elseif ok and type(answer) == "string" then
            Rite.req = nil -- a clear "no" from the game
        end
        Rite.askAt = -math.huge
        Rite.offering = false
    end)
end

-- One step of the ritual. Returns true while it keeps us busy.
function Rite.step(zone)
    local goal = Rite.goal()
    if not goal then
        Rite.searchAt = nil
        return false
    end
    if zone ~= Ritual.ZONE then
        Travel.to(Ritual.ZONE)
        return true
    end
    if goal == "offer" then
        Rite.offer()
        return true
    end
    local info = Rite.current()
    if info and info.ph == "dance" then
        -- Out of the ring while the Wyrm comes up.
        setStatus("Ritual", "Tialis is dancing. The Wyrm wakes in a moment.")
        if Nav.go(ORACLE.x, ORACLE.y, 30) then releaseKeys() end
        Rite.searchAt = nil
        return true
    end
    Rite.searchAt = Rite.searchAt or os.clock()
    if os.clock() - Rite.searchAt > 150 then
        Rite.searchAt = nil
        Hunt.skipDef(WYRM, "the Wyrm was not found at the arena")
        return false
    end
    setStatus("Ritual", "The Wyrm is awake. Looking for it.")
    Nav.go(ARENA_X, ARENA_Y, CONFIG.WYRM_RANGE)
    return true
end

-- One line for the window.
function Rite.text()
    if CONFIG.RITUAL == "off" then return "Ritual: off", false end
    local bag = Rite.bag()
    local info = Rite.current()
    local goal, why = Rite.goal()
    local here = info and string.format("Tialis %d/%d, eyes %d+%d", tonumber(info.pts) or 0,
        tonumber(info.need) or NEED, tonumber(info.g) or 0, tonumber(info.s) or 0) or "Tialis ?"
    return string.format("%s | bag %d pts, eyes %d+%d | %s", here, bag.points, bag.golden, bag.sky,
        goal and string.upper(why) or why), goal
end

--==============================================================--
-- MINING WHILE WAITING
-- No boss up, announced or due within MINE_LEAD seconds: mine in Tidegrave
-- Caverns, with the rules of mining.lua (Auto Mine):
--   mineStart { id } (range 40), "h" every RULES.SWING (stay within 48),
--   prompt {t="p"} answered with "p", grades {t="r"}, ore {t="g"}, done {t="e"}, "q" stops.
-- About MINE_PERFECT of the answers are perfect: the server flags more than 98%.
-- A boss in sight or announced stops the mining at once (step order).
--==============================================================--

local MineEvent = Net.event("Mine")
local RULES = MiningDefs.RULES or {}
local Dig = { ZONE = "CV1", current = nil, target = nil, skip = {}, spotSeen = {}, active = false,
    perf = 0, good = 0, miss = 0, ores = 0, rocks = 0, last = nil, waitText = "" }

local function oreName(item)
    local ok, name = pcall(MiningDefs.name, "en", item)
    return ok and type(name) == "string" and name or tostring(item)
end

function Dig.stop(tell)
    if Dig.current and tell then pcall(function() MineEvent:FireServer("q") end) end
    Dig.current = nil
end

function Dig.skipRock(id, why)
    Dig.skip[id] = os.clock() + 600
    Log.add("mining: skip rock " .. tostring(id) .. ": " .. why)
    if Dig.target and Dig.target.id == id then Dig.target = nil end
    if Dig.current and Dig.current.id == id then Dig.stop(true) end
end

-- Is it a good time to mine? (slot, state: what Timer.best() says)
-- Sets Dig.anchor: the spot of a cave boss that comes soon, the mining stays near it.
function Dig.wanted(slot, state)
    Dig.anchor = nil
    if Link.afk or Link.stat then return false end -- AFK Farm at the Aurelian spot: no mining
    if not CONFIG.MINE_WAIT or not mapAllowed(Dig.ZONE) then return false end
    if not slot then
        -- No timer known: every DIG_ROUND seconds one round over the learned boss spots.
        Dig.roundAt = Dig.roundAt or os.clock()
        if os.clock() - Dig.roundAt > CONFIG.DIG_ROUND and Spots.next(getZone()) then return false end
        return true
    end
    local now = os.clock()
    local here = slot.zone == Dig.ZONE
    if state == "waiting" then
        local left = slot.readyAt - now
        if here and left < 180 then Dig.anchor = Spots.forKind(Dig.ZONE, slot.kind) end
        -- A cave boss: its warn comes 10 s before it does, mining goes on until then.
        if here and CONFIG.MINE_DUE then return true end
        return left > (here and CONFIG.MINE_LEAD or CONFIG.MINE_LEAD_AWAY)
    end
    if state == "due" then
        if here then
            if not CONFIG.MINE_DUE then return false end
            Dig.anchor = Spots.forKind(Dig.ZONE, slot.kind)
            return true
        end
        -- A reef boss that is late: wait there a while, then mine again.
        return slot.dueSince ~= nil and now - slot.dueSince > CONFIG.DUE_AWAY_WAIT
    end
    return false
end

-- How far a point is from the anchor (0 without one).
local function fromAnchor(x, y)
    local anchor = Dig.anchor
    if not anchor or not tonumber(x) or not tonumber(y) then return 0 end
    return math.sqrt((x - anchor.x) ^ 2 + (y - anchor.y) ^ 2)
end

-- The best rock in sight, by the "Mine: pick rocks" switch (V2.0, Sea only):
-- VALUE/TIME (ore value per second), BEST ORE or NEAREST.
-- A boss soon: rocks near its spot first; none there: any rock (V1.9: it no longer
-- stands at the spot waiting, the warn 10 s before the spawn brings it there).
function Dig.pick(anywhere)
    local now, best, bestScore = os.clock(), nil, -math.huge
    for id, view in pairs(Entities.views or {}) do
        if type(view) == "table" and view.kind == "vein" and view.vein and tonumber(view.x)
            and (Dig.skip[id] or 0) <= now and (anywhere or fromAnchor(view.x, view.y) <= CONFIG.MINE_NEAR) then
            local ore = MiningDefs.ORES and MiningDefs.ORES[view.item]
            local size = MiningDefs.SIZES and MiningDefs.SIZES[view.size] or {}
            local hits = (tonumber(view.mhp) or tonumber(size.hits) or 20)
                * math.clamp(tonumber(view.hpFrac) or 1, 0, 1)
            local value = ore and tonumber(ore.value) or 6
            local distance = distanceTo(view.x, view.y)
            local score
            if CONFIG.MINE_PICK == "nearest" then
                score = -distance
            elseif CONFIG.MINE_PICK == "best" then
                score = value * 10000 - distance -- the dearest ore; the nearest of those
            else
                -- "value": ore value per second. Expected ore of a rock (base + chance x bonus)
                -- times its value, over walk time (walls: x1.3) + swing time + start.
                local give = type(size.give) == "table" and size.give or {}
                local count = (tonumber(give.base) or 1) + (tonumber(give.chance) or 0) * (tonumber(give.bonus) or 0)
                local seconds = distance * 1.3 / Dodge.speed() + hits * CONFIG.MINE_SWING_TIME + 1.5
                score = value * count / seconds
            end
            if score > bestScore then best, bestScore = id, score end
        end
    end
    if not best and not anywhere and Dig.anchor then return Dig.pick(true) end
    return best
end

-- A rock spot nobody looked at lately, for when no rock is in sight.
function Dig.pickSpot(anywhere)
    local now, best, bestDistance = os.clock(), nil, math.huge
    for _, spot in ipairs(MiningDefs.SPOTS or {}) do
        if not spot.wall and tonumber(spot.x) and now - (Dig.spotSeen[spot.id] or -math.huge) > 300
            and (anywhere or fromAnchor(spot.x, spot.y) <= CONFIG.MINE_NEAR) then
            local distance = distanceTo(spot.x, spot.y)
            if distance < bestDistance then best, bestDistance = spot, distance end
        end
    end
    if not best and not anywhere and Dig.anchor then return Dig.pickSpot(true) end
    return best
end

local function between(from, to)
    return from + (to - from) * (math.random() + math.random()) / 2
end

-- Seconds after a prompt to answer. Game windows: good 0.45-0.60, perfect 0.60-0.76, good 0.76-0.85.
-- The chance to aim for perfect follows the real result, so lag is made up for.
function Dig.delay()
    local graded = Dig.perf + Dig.good + Dig.miss
    local target = CONFIG.MINE_PERFECT
    local chance = target
    if graded >= 15 then
        chance = math.clamp(target + (target - Dig.perf / graded) * 1.5, 0.5, math.min(0.96, target + 0.06))
    end
    if math.random() < chance then return between(0.62, 0.745) end
    if math.random() < 0.6 then return between(0.48, 0.575) end
    return between(0.78, 0.815)
end

function Dig.onMessage(message)
    local current = Dig.current
    if type(message) ~= "table" or not current then return end
    if message.t == "p" and message.r == current.id then
        current.activeAt = os.clock()
        local promptId, receivedAt = message.id, os.clock()
        task.delay(Dig.delay(), function()
            if Dig.current ~= current then return end
            pcall(function() MineEvent:FireServer("p", promptId, os.clock() - receivedAt) end)
        end)
    elseif message.t == "r" then
        current.activeAt = os.clock()
        if message.g == "perf" then
            Dig.perf = Dig.perf + 1
        elseif message.g == "good" then
            Dig.good = Dig.good + 1
        else
            Dig.miss = Dig.miss + 1
        end
    elseif message.t == "g" and type(message.i) == "string" then
        local count = tonumber(message.n) or 1
        Dig.ores = Dig.ores + count
        Dig.last = count .. "x " .. oreName(message.i)
        Log.add("mined " .. Dig.last)
    elseif message.t == "e" and (message.r == nil or message.r == current.id) then
        Dig.rocks = Dig.rocks + 1
        Dig.current, Dig.target = nil, nil
    end
end

table.insert(UI.connections, MineEvent.OnClientEvent:Connect(function(message)
    if running then pcall(Dig.onMessage, message) end
end))

function Dig.start(id, view)
    local ok, accepted, answer = pcall(Store.request, "mineStart", { id = id })
    if ok and accepted then
        local now = os.clock()
        Dig.current = { id = id, nextSwing = now, activeAt = now }
        Log.add(string.format("mining %s (%s) at %s", oreName(view.item), tostring(view.size), place()))
        return
    end
    local why = ok and answer or accepted
    if why == "far" and Dig.target then
        Nav.again = true
        Dig.target.tries = (Dig.target.tries or 0) + 1
        if Dig.target.tries >= 3 then Dig.skipRock(id, "too far 3 times") end
    else
        Dig.skipRock(id, "refused: " .. Log.describe(why))
    end
end

-- One step of mining (we are in the cave). Returns false when there is nothing to mine.
function Dig.step()
    local now = os.clock()
    Dig.active = true
    local current = Dig.current
    if current then
        local view = Entities.views[current.id]
        if not view then
            Dig.current, Dig.target = nil, nil
            return true
        end
        if now - current.activeAt > 20 then
            Dig.skipRock(current.id, "no answer for 20 s")
            return true
        end
        local distance = distanceTo(view.x, view.y)
        if distance > 42 then Nav.go(view.x, view.y, 24) else releaseKeys() end
        if distance <= (tonumber(RULES.RING) or 48) and now >= current.nextSwing then
            current.nextSwing = now + (tonumber(RULES.SWING) or 0.55) + math.random() * 0.08
            pcall(function() MineEvent:FireServer("h", current.id) end)
            pcall(function()
                Me.attackUntil = now + 0.3
                Me.face = view.x < Me.x and -1 or 1
            end)
        end
        setStatus("Mining while waiting", string.format("%s, %d%% left. %s", oreName(view.item),
            math.floor(math.clamp(tonumber(view.hpFrac) or 1, 0, 1) * 100 + 0.5), Dig.waitText))
        return true
    end

    local target = Dig.target
    local targetView = target and Entities.views[target.id]
    if target and (not targetView or (Dig.skip[target.id] or 0) > now) then
        target, Dig.target = nil, nil
    end
    if not target then
        local id = Dig.pick()
        if id then
            target = { id = id, since = now }
            Dig.target = target
            Nav.reset()
        end
    end
    if not target then
        local spot = Dig.pickSpot()
        if not spot then
            Dig.active = false
            return false
        end
        setStatus("Looking for rocks", string.format("Rock spot %s, %.0f away. %s", tostring(spot.id),
            distanceTo(spot.x, spot.y), Dig.waitText))
        if Nav.go(spot.x, spot.y, 30) then Dig.spotSeen[spot.id] = now end
        return true
    end

    local view = Entities.views[target.id]
    local distance = distanceTo(view.x, view.y)
    if distance <= 36 then
        releaseKeys()
        Dig.start(target.id, view)
        return true
    end
    if now - target.since > 40 then
        Dig.skipRock(target.id, "not reached in 40 s")
        return true
    end
    setStatus("Walking to a rock", string.format("%s, %.0f away. %s", oreName(view.item), distance, Dig.waitText))
    if Nav.go(view.x, view.y, 24) and distanceTo(view.x, view.y) > 36 then
        Dig.skipRock(target.id, string.format("the walls stop us %.0f away", distanceTo(view.x, view.y)))
    end
    return true
end

--==============================================================--
-- MAIN LOOP
--==============================================================--

local State = { zone = nil, wasDead = false, home = nil, seenAt = os.clock() }

local function homeZone()
    if CONFIG.MAPS == "cave" then return "CV1" end
    if CONFIG.MAPS == "reef" then return "UW1" end
    if not State.home then State.home = getZone() == "UW1" and "UW1" or "CV1" end
    return State.home
end

-- The freshest warned or living boss on an allowed map.
local function freshBoss()
    local zone, best, bestScore = getZone(), nil, math.huge
    for def, info in pairs(Track.info) do
        if Track.fresh(info) and wanted(info.kind) and mapAllowed(info.zone) and (Hunt.skip[def] or 0) <= os.clock() then
            local score = info.zone == zone and (info.x and distanceTo(info.x, info.y) or 0) or 5000
            if score < bestScore then best, bestScore = { def = def, info = info }, score end
        end
    end
    return best
end

--==============================================================--
-- TRIPS FROM THE AFK FARM (All in One)
-- The AFK Farm asks Link.wants() while it stands at its spot. A trip ends by
-- itself (Link.done) when nothing is left, or after LINK_IDLE seconds without
-- a fight; then no new trip for LINK_COOL seconds.
--==============================================================--

Link.activeAt, Link.coolUntil = 0, 0
local LINK_IDLE, LINK_COOL = 600, 600
local LINK_STAT_IDLE = 240 -- statlock trip: nothing to fight this long, back to mining

-- The big boss of both sea maps (only the allowed ones). Returns
-- "up" (all alive or announced), "due" (all alive or past their timer: ask Leefaan)
-- or nil, and the boss we still wait for.
Link.checkedAt, Link.verify = -math.huge, false
local function mainBosses()
    local now, count, allUp, allDue, waitFor = os.clock(), 0, true, true, nil
    for _, slot in ipairs(Timer.slots) do
        if slot.kind == "boss" and Timer.wantedSlot(slot) then
            count = count + 1
            local state = Timer.state(slot)
            -- Leefaan "ready": the boss appears as soon as someone walks into its map.
            if state == "due" and slot.state == "ready" then state = "alive" end
            if (Hunt.skip[slot.def or ""] or 0) > now then state = "skipped" end
            if state ~= "alive" and state ~= "soon" then
                allUp = false
                if state ~= "due" then allDue, waitFor = false, waitFor or slot end
            end
        end
    end
    if count == 0 then return nil end
    return (allUp and "up") or (allDue and "due") or nil, waitFor
end

-- During a trip: anything to fight right now (no waiting for timers)?
local function tripBusy()
    local goal, why = Rite.goal()
    if goal and not Link.stat then return true, "ritual: " .. why end
    local fresh = freshBoss()
    if fresh then return true, bossName(fresh.def) .. " announced" end
    local now = os.clock()
    for _, slot in ipairs(Timer.slots) do
        if Timer.wantedSlot(slot) and (Hunt.skip[slot.def or ""] or 0) <= now then
            local state = Timer.state(slot)
            if state == "alive" or state == "soon" then return true, slot.title .. " is up" end
            -- "ready" at Leefaan: it spawns when we walk in (not minis: they need monsters first).
            if state == "due" and slot.state == "ready" and slot.kind ~= "mini" then
                return true, slot.title .. " spawns when we walk in"
            end
        end
    end
    return false
end

-- Mine tab "Statlock bosses" with "Dangerous areas" (V2.3): a boss, mini-boss or roaming
-- boss of Tidegrave or Aurelian alive, announced, or "ready" at Leefaan (not minis: they
-- need monsters first). Asked while mining, the Sea page is not running then.
function Link.statWants()
    local now = os.clock()
    for def, info in pairs(Track.info) do
        local kind = info.kind
        if Track.fresh(info) and (kind == "boss" or kind == "mini" or kind == "roam") and SEA[info.zone or ""]
            and (Hunt.skip[def] or 0) <= now then
            return true, bossName(def) .. (info.state == "warn" and " is coming" or " is up")
        end
    end
    for _, slot in ipairs(Timer.slots) do
        if (Hunt.skip[slot.def or ""] or 0) <= now then
            local state = Timer.state(slot)
            if state == "alive" or state == "soon" or (slot.state == "ready" and slot.kind ~= "mini") then
                return true, slot.title .. " is up"
            end
        end
    end
    return false
end

-- Is a trip worth it now? Returns true and why.
function Link.wants()
    local now = os.clock()
    if Link.trip then return tripBusy() end
    if now < Link.coolUntil then return false end
    Rite.poll() -- also while the AFK Farm runs: a Wyrm woken by others counts too
    local goal, why = Rite.goal()
    if goal then return true, "ritual: " .. why end
    if CONFIG.READ_TIMERS and not Timer.updatedAt and not Timer.giveUpRead then
        return true, "boss timers not read yet"
    end
    -- Only when the cave boss AND the reef boss are up (minis and the roaming boss
    -- are fought during the trip, but never start one).
    local state = mainBosses()
    if not state then return false end
    local canRead = CONFIG.READ_TIMERS and not Timer.giveUpRead
    local fresh = Timer.updatedAt and now - Timer.updatedAt <= CONFIG.LINK_FRESH
    if state == "up" and (fresh or not canRead) then return true, "both bosses are up" end
    if not canRead then return false end -- no Leefaan: never guess from a timer
    if now - Link.checkedAt < CONFIG.LINK_CHECK then return false end
    return true, "both bosses should be up: checking at Leefaan"
end

-- Started on its own (not a trip) and only waiting for a timer that is not near:
-- the All in One then runs the AFK Farm meanwhile (EXP) and sends a trip later.
function Link.idle()
    if Link.trip or Link.afk or not CONFIG.AFK_LINK or not CONFIG.LINK_IDLE_AFK then return false end
    if not Link.waitAt or os.clock() - Link.waitAt > 2 then return false end
    return not Link.wants()
end

-- During a trip: is it over? Then Link.done tells the All in One.
local function tripOver()
    if not Link.trip then return false end
    local now = os.clock()
    local want, why = Link.wants()
    local idle = now - Link.activeAt > (Link.stat and LINK_STAT_IDLE or LINK_IDLE)
    if want and not idle then
        Link.reason = why
        return false
    end
    -- A statlock trip found nothing for a while: what the timers said is old (killed by
    -- others out of our sight), so it does not call the next trip at once.
    if Link.stat and want and idle then
        for _, slot in ipairs(Timer.slots) do
            if slot.state == "up" or slot.state == "warn" or slot.state == "ready" then
                slot.state, slot.readyAt, slot.dueSince = "unknown", nil, nil
            end
        end
        for _, info in pairs(Track.info) do info.at = -math.huge end
    end
    if not Link.done then
        Log.add("trip done: " .. (want and ("nothing happened for " .. LINK_IDLE .. " s (" .. tostring(why) .. ")")
            or "nothing left"))
        if want then Link.coolUntil = now + LINK_COOL end
    end
    Link.done = true
    releaseKeys()
    setStatus("Trip done", "Going back to the AFK Farm.")
    task.wait(0.3)
    return true
end

--==============================================================--
-- AFK FARM AT THE AURELIAN SPOT (All in One, V2.1)
-- Started from the AFK Farm page (spot AURELIAN). Stands at CONFIG.AFK_SPOT and
-- farms there. Goes out only once AFK_MIN_BOSSES bosses have spawned (alive,
-- announced, or "ready" at Leefaan: it appears when someone walks in), fights
-- all of them (the normal hunt), then walks back to the spot.
--==============================================================--

local AfkReef = { engaged = false, atSpot = false, nudgeAt = 0 }

-- Bosses up right now, and bosses whose timer ran out on the other map (maybe up:
-- ask Leefaan). On our own map a spawn comes as an event, so no event = not up.
function AfkReef.count()
    local now, zone, up, maybe = os.clock(), getZone(), 0, 0
    for _, slot in ipairs(Timer.slots) do
        if (slot.kind == "boss" or slot.kind == "roam") and Timer.wantedSlot(slot)
            and (Hunt.skip[slot.def or ""] or 0) <= now then
            local state = Timer.state(slot)
            if state == "alive" or state == "soon" or slot.state == "ready" then
                up = up + 1
            elseif state == "due" and slot.zone ~= zone then
                maybe = maybe + 1
            end
        end
    end
    return up, maybe
end

function AfkReef.text(up, maybe)
    return string.format("%d boss%s up, going at %d.%s", up, up == 1 and "" or "es", CONFIG.AFK_MIN_BOSSES,
        maybe > 0 and string.format(" %d more may be up (timer ran out).", maybe) or "")
end

-- true: this step was used (standing, walking to the spot, reading timers).
-- false: out for the bosses, the normal steps do the hunting.
function AfkReef.step(zone)
    local now = os.clock()
    local up, maybe = AfkReef.count()
    if AfkReef.engaged then
        local busy = up > 0 or freshBoss() or Hunt.target or Hunt.lootUntil
        -- Out long without any fight: what the timers said is old (killed by others).
        if busy and not Hunt.target and now - Link.activeAt > CONFIG.AFK_OUT_IDLE then
            for _, slot in ipairs(Timer.slots) do
                if slot.state == "up" or slot.state == "warn" or slot.state == "ready" then
                    slot.state, slot.readyAt, slot.dueSince = "unknown", nil, nil
                end
            end
            Log.add("AFK reef: no boss found for " .. CONFIG.AFK_OUT_IDLE .. " s, back to the spot")
            busy = false
        end
        if busy then return false end
        AfkReef.engaged, AfkReef.atSpot = false, false
        Log.add("AFK reef: no boss left, back to the spot")
        Nav.reset()
    elseif up >= CONFIG.AFK_MIN_BOSSES then
        AfkReef.engaged = true
        Link.activeAt = now
        Log.add("AFK reef: " .. up .. " bosses up, going")
        Nav.reset()
        return false
    end

    -- Timers: the first read, a check at Leefaan when enough bosses may be up, or a re-read.
    local canRead = CONFIG.READ_TIMERS and not Timer.giveUpRead
    local check = canRead and up + maybe >= CONFIG.AFK_MIN_BOSSES and now - Link.checkedAt >= CONFIG.LINK_CHECK
    if canRead and (not Timer.updatedAt or check or Timer.wantRead()) then
        if zone == "Town" then
            if Travel.readTimers() then return true end
            Link.checkedAt = os.clock()
            local nowUp = AfkReef.count()
            Log.add("AFK reef: timers read, " .. nowUp .. " bosses up")
        else
            AfkReef.atSpot = false
            Travel.waystone()
            setStatus("Going to Town", check and "Asking Leefaan which bosses are up." or "To read the boss timers at Leefaan.")
            return true
        end
    end

    local spot = CONFIG.AFK_SPOT
    if zone ~= spot.zone then
        AfkReef.atSpot = false
        if not Travel.to(spot.zone) then setStatus("Going to the AFK spot", "Aurelian Reef. " .. AfkReef.text(up, maybe)) end
        return true
    end
    local distance = distanceTo(spot.x, spot.y)
    if AfkReef.atSpot and distance > CONFIG.AFK_DRIFT then
        AfkReef.atSpot = false
        Nav.reset()
    end
    if not AfkReef.atSpot then
        setStatus("Going to the AFK spot", string.format("%.0f away. %s", distance, AfkReef.text(up, maybe)))
        AfkReef.atSpot = Nav.go(spot.x, spot.y, 8)
        AfkReef.nudgeAt = now
        return true
    end
    releaseKeys()
    setStatus("AFK farming (Aurelian)", AfkReef.text(up, maybe))
    if now - AfkReef.nudgeAt >= CONFIG.AFK_NUDGE then
        AfkReef.nudgeAt = now
        moveToward(100, 0)
        task.wait(0.12)
        moveToward(-100, 0)
        task.wait(0.12)
        releaseKeys()
    end
    task.wait(0.15)
    return true
end

--==============================================================--
-- SAFE ZONES, RAHU'S LINK, RAHU ONLY (V2.2)
--==============================================================--

-- The zone to stand in: the nearest one we can reach before it ends.
function Shelter.pick()
    local now, px, py = os.clock(), getPosition()
    if not px then return nil end
    local speed = Dodge.speed()
    local best, bestDistance
    for sid, entry in pairs(Shelter.zones) do
        if now >= entry.untilAt then
            Shelter.zones[sid] = nil
        else
            local reach = speed * math.max(0, entry.untilAt - now - 0.8) + 60
            for _, point in ipairs(entry.list) do
                local distance = math.sqrt((point[1] - px)^2 + (point[2] - py)^2)
                if distance <= reach and (not best or distance < bestDistance) then
                    best, bestDistance = { x = point[1], y = point[2], r = entry.r, sid = sid }, distance
                end
            end
        end
    end
    return best, bestDistance
end

-- Into the nearest Safe Zone and stay in its middle. Returns true while it does.
function Shelter.step()
    Shelter.active = false
    if not CONFIG.DODGE or not CONFIG.SHELTER or not next(Shelter.zones) then return false end
    local zone, distance = Shelter.pick()
    if not zone then return false end
    Shelter.active = true
    Hunt.seenAt = os.clock()
    if Shelter.sid ~= zone.sid then
        Shelter.sid = zone.sid
        Shelter.used = (Shelter.used or 0) + 1
        Nav.reset()
        Dodge.log(string.format("safe zone %s: going to (%.0f, %.0f), %.0f away", zone.sid, zone.x, zone.y, distance))
    end
    -- The drawn zone is an ellipse r wide and 0.8 r high: the middle third is safe either way.
    if distance <= zone.r * 0.35 then
        releaseKeys()
        setStatus("Safe Zone", "Standing in a Safe Zone until the boss skill ends.")
    else
        setStatus("Safe Zone", string.format("Going into a Safe Zone, %.0f away.", distance))
        Nav.go(zone.x, zone.y, zone.r * 0.25)
    end
    return true
end

-- Rahu's life link: walk out of the box (TOUGH.link hw x hh) around it.
function Escape.step()
    Escape.active = false
    if not CONFIG.DODGE or os.clock() >= Escape.untilAt then return false end
    local id = Escape.bossId or (Rite.info and Rite.info.bossId)
    local entity = id ~= nil and (Entities.get(id) or (Entities.views or {})[id]) or nil
    local bx, by = entityPosition(entity)
    local px, py = getPosition()
    if not bx or not px then return false end
    Escape.active = true
    local link = type(TOUGH.link) == "table" and TOUGH.link or {}
    local hw, hh = num(link.hw, 480) + CONFIG.LINK_PAD, num(link.hh, 270) + CONFIG.LINK_PAD
    if math.abs(px - bx) > hw or math.abs(py - by) > hh then
        releaseKeys()
        setStatus("Rahu's link", "Out of its reach, waiting for the link to break.")
        return true
    end
    -- The nearest way out: up/down (the box is lower than wide) or left/right.
    local map = World.map or {}
    local width, height = map.w or 1536, map.h or 1536
    local options = {
        { px, by - hh }, { px, by + hh }, { bx - hw, py }, { bx + hw, py },
    }
    local best, bestDistance
    for _, point in ipairs(options) do
        local x, y = point[1], point[2]
        if x > 20 and y > 20 and x < width - 20 and y < height - 20
            and not Nav.blocked(math.floor(x / CONFIG.CELL), math.floor(y / CONFIG.CELL)) then
            local distance = math.abs(x - px) + math.abs(y - py)
            if not best or distance < bestDistance then best, bestDistance = point, distance end
        end
    end
    if not best then
        moveToward(px - bx, py - by)
    else
        Nav.go(best[1], best[2], 10)
    end
    setStatus("Rahu's link", "Linked to Rahu: getting out of its reach.")
    return true
end

-- RAHU_ONLY: nothing to fight or offer now. Not enough points: mine in the cave;
-- else (no eyes, Tialis resting) wait at Tialis.
local function rahuIdle(zone)
    local _, why = Rite.goal()
    local info = Rite.current() or {}
    local bag = Rite.bag()
    local short = (tonumber(info.pts) or 0) + bag.points < (tonumber(info.need) or NEED)
    local phase = info.ph
    -- No rock known in the cave: no mining for a while (no walking back and forth).
    local noRocks = os.clock() - (Dig.noRocksAt or -math.huge) < 300
    if short and phase ~= "rest" and CONFIG.MINE_WAIT and CONFIG.RITUAL ~= "join" and not noRocks then
        if zone ~= Dig.ZONE then
            if not Travel.to(Dig.ZONE) then setStatus("Going to mine", "Ore for Rahu: " .. tostring(why) .. ".") end
            return
        end
        Dig.anchor = nil
        Dig.waitText = "Ore for Rahu: " .. tostring(why) .. "."
        if Dig.step() then return end
        Dig.noRocksAt = os.clock()
        Log.add("rahu: no rock known in the cave, waiting at Tialis for 5 min")
    end
    if zone ~= Ritual.ZONE then
        if not Travel.to(Ritual.ZONE) then setStatus("Going to Tialis", tostring(why) .. ".") end
        return
    end
    setStatus("Waiting for Rahu", "At Tialis: " .. tostring(why) .. ".")
    if Nav.go(ORACLE.x, ORACLE.y, 30) then task.wait(0.15) end
end

local function step()
    if Me.dead then
        releaseKeys()
        if not State.wasDead then
            State.wasDead = true
            Hunt.deaths = Hunt.deaths + 1
            local target = Hunt.target
            local lastHp = Retreat.lastHp
            Log.add("died at " .. place() .. (target and (" fighting " .. target.name) or "")
                .. (lastHp and string.format(" (last HP seen %.0f%%)", lastHp * 100) or ""))
            Dodge.log("DIED at " .. place())
            if target then
                Hunt.deathsBy[target.def] = (Hunt.deathsBy[target.def] or 0) + 1
                if Hunt.deathsBy[target.def] >= CONFIG.DEATH_LIMIT then
                    Hunt.deathsBy[target.def] = 0
                    Hunt.skipDef(target.def, "died against it " .. CONFIG.DEATH_LIMIT .. " times")
                end
            end
            Hunt.reset()
            Dodge.clear()
            Shelter.zones, Escape.untilAt, Reflect.untilAt, Retreat.on = {}, 0, 0, false
            Dig.current, Dig.target = nil, nil
        end
        setStatus("You died", "Waiting to wake up at the Waystone.")
        task.wait(0.5)
        return
    end
    if State.wasDead then
        State.wasDead = false
        Nav.reset()
    end
    if World.loading or not World.map then
        releaseKeys()
        task.wait(0.2)
        return
    end

    local zone = getZone()
    if zone ~= State.zone then
        Log.add("now at " .. place() .. " WsReturn=" .. tostring(Player:GetAttribute("WsReturn")))
        State.zone = zone
        Hunt.reset()
        Dodge.clear()
        Shelter.zones, Escape.untilAt, Reflect.untilAt, Retreat.on = {}, 0, 0, false
        Nav.reset()
        Dig.current, Dig.target = nil, nil
        Travel.refused = 0
        State.seenAt = os.clock()
    end

    if level() > 0 and level() < CONFIG.MIN_LEVEL then
        releaseKeys()
        setStatus("Level too low", "The sea maps need Lv " .. CONFIG.MIN_LEVEL .. ".")
        task.wait(1)
        return
    end

    -- Safe Zones and Rahu's link come before everything else.
    if SEA[zone] and Shelter.step() then
        Dig.stop(true)
        return
    end
    if zone == Ritual.ZONE and Escape.step() then
        Dig.stop(true)
        return
    end

    -- Attacks on the ground while not fighting (mining, looting, walking, at Tialis).
    if SEA[zone] and not Hunt.target and Dodge.step() then
        if Dig.current then Dig.active = true end -- the rock is kept, mining goes on after
        setStatus("Dodging", "Out of the way of " .. tostring(Dodge.reason) .. ".")
        return
    end

    Rite.poll()
    local ritual = Rite.goal()
    if Link.afk or Link.stat then ritual = nil end -- AFK Farm at the Aurelian spot / statlock trip: bosses only
    -- At the Aurelian spot: no fight until enough bosses are up (one already on is finished).
    local mayHunt = not Link.afk or AfkReef.engaged or Hunt.target ~= nil or Hunt.lootUntil ~= nil
    if mayHunt and (mapAllowed(zone) or (zone == Ritual.ZONE and ritual == "fight")) and Hunt.step() then
        State.seenAt, Link.activeAt, Rite.searchAt = os.clock(), os.clock(), nil
        return
    end

    -- Tialis' ritual: offer, or find the Wyrm.
    if ritual and Rite.step(zone) then
        Link.activeAt = os.clock()
        return
    end
    if CONFIG.RAHU_ONLY then
        rahuIdle(zone)
        return
    end

    -- A trip for the two big bosses: first make sure at Leefaan that both are up.
    if Link.trip and Link.verify then
        local now = os.clock()
        local fresh = Timer.updatedAt and now - Timer.updatedAt <= CONFIG.LINK_FRESH
        if ritual or fresh or not CONFIG.READ_TIMERS or Timer.giveUpRead then
            Link.verify = false
        elseif zone == "Town" then
            if Travel.readTimers() then return end
            Link.verify = false
        else
            Travel.waystone()
            setStatus("Going to Town", "Asking Leefaan if both sea bosses are up.")
            return
        end
        if not Link.verify and not ritual then
            Link.checkedAt = os.clock()
            local state, waitFor = mainBosses()
            if state == "up" then
                Log.add("both sea bosses are up: going")
            else
                local left = waitFor and waitFor.readyAt and math.max(0, waitFor.readyAt - os.clock())
                Log.add("not both sea bosses up yet" .. (waitFor and (": " .. waitFor.title .. " "
                    .. Timer.state(waitFor) .. (left and string.format(" (%d s)", left) or "")) or "")
                    .. ", back to the AFK Farm")
                Link.done = true
                releaseKeys()
                setStatus("Trip done", "Not both bosses up yet. Going back to the AFK Farm.")
                task.wait(0.3)
                return
            end
        end
    end

    if tripOver() then return end
    if Link.afk and AfkReef.step(zone) then return end

    -- The boss timers are only told in Town.
    if Timer.wantRead() then
        if zone == "Town" then
            if Travel.readTimers() then return end
        else
            Travel.waystone()
            setStatus("Going to Town", "To read the boss timers at Leefaan.")
            return
        end
    end

    -- Not on an allowed sea map: go there first.
    if not mapAllowed(zone) then
        local slot = Timer.best()
        Travel.to(slot and slot.zone or homeZone())
        return
    end

    -- A boss was announced: go there.
    local fresh = freshBoss()
    if fresh then
        local info = fresh.info
        if info.zone ~= zone then
            if not Travel.to(info.zone) then
                setStatus("Going to a boss", bossName(fresh.def) .. " on " .. (MAP_NAMES[info.zone] or info.zone) .. ".")
            end
            return
        end
        if info.x then
            setStatus("Going to a boss", string.format("%s, %.0f away.", bossName(fresh.def), distanceTo(info.x, info.y)))
            if Nav.go(info.x, info.y, CONFIG.BOSS_RANGE - 10) then
                setStatus("Waiting for a boss", bossName(fresh.def) .. " should show up here.")
            end
            return
        end
    end

    local now = os.clock()

    -- The timers say where to be.
    local slot, state = Timer.best()

    -- Nothing to fight for a while: mine in the cave (ore for the ritual too).
    if Dig.wanted(slot, state) then
        if zone ~= Dig.ZONE then
            if not Travel.to(Dig.ZONE) then setStatus("Going to mine", "No boss soon. Mining in the cave meanwhile.") end
            return
        end
        if slot and state == "waiting" then
            local left = math.max(0, math.ceil(slot.readyAt - now))
            Dig.waitText = string.format("%s in %d:%02d%s.", slot.title, left // 60, left % 60,
                Dig.anchor and ", near its spot" or "")
        elseif slot then
            Dig.waitText = slot.title .. " is due" .. (Dig.anchor and ", mining near its spot." or ".")
        else
            Dig.waitText = "No boss timer known."
        end
        if Dig.step() then return end
    end

    if slot then
        if slot.zone ~= zone then
            if state == "waiting" then Link.waitAt = now end
            if not Travel.to(slot.zone) then
                setStatus("Going to " .. (MAP_NAMES[slot.zone] or slot.zone),
                    slot.title .. " is " .. (state == "waiting" and "next" or state) .. ".")
            end
            return
        end
        local text
        if state == "waiting" then
            local left = math.max(0, math.ceil(slot.readyAt - now))
            text = string.format("%s in %d:%02d.", slot.title, left // 60, left % 60)
        else
            text = slot.title .. (state == "alive" and " is up, looking for it." or " should come any moment.")
        end
        local spot = Spots.next(zone)
        if spot and state ~= "waiting" then
            setStatus("Patrolling", text)
            if Nav.go(spot.x, spot.y, 80) then Spots.visited[spot.key] = now end
            return
        end
        -- Wait where it showed up before (the middle of the map when unknown).
        local map = World.map
        local at = Spots.forKind(zone, slot.kind)
        local x, y = at and at.x or (map.w or 1536) / 2, at and at.y or (map.h or 1536) / 2
        if state == "waiting" then Link.waitAt = now end
        setStatus(state == "waiting" and "Waiting for the timer" or "Waiting for a boss",
            text .. (at and " At its spot." or ""))
        if Nav.go(x, y, at and 80 or 110) then task.wait(0.15) end
        return
    end

    -- No timers known: patrol learned spots, then switch maps.
    if CONFIG.MAPS == "both" and now - State.seenAt > CONFIG.SWITCH_MAP then
        State.home = zone == "CV1" and "UW1" or "CV1"
        State.seenAt = now
        Log.add("nothing on " .. zone .. " for " .. CONFIG.SWITCH_MAP .. " s, going to " .. State.home)
    end
    if zone ~= homeZone() then
        Travel.to(homeZone())
        return
    end
    local spot = Spots.next(zone)
    if spot then
        setStatus("Patrolling", string.format("Checking a known boss spot, %.0f away.", distanceTo(spot.x, spot.y)))
        if Nav.go(spot.x, spot.y, 80) then Spots.visited[spot.key] = now end
        return
    end
    Dig.roundAt = now -- every spot seen: mining may go on
    local map = World.map
    setStatus("Waiting for bosses", "No boss known. Waiting in the middle of " .. (MAP_NAMES[zone] or zone) .. ".")
    if Nav.go((map.w or 1536) / 2, (map.h or 1536) / 2, 110) then task.wait(0.15) end
end

local function stopFarm()
    if running then Log.add("stop at " .. place()) end
    running = false
    session = session + 1
    Hunt.reset()
    Dig.stop(true)
    Dig.target = nil
    Link.trip, Link.afk, Link.stat = false, false, false
    AfkReef.engaged, AfkReef.atSpot = false, false
    forceReleaseKeys()
    setStatus("Stopped", "Press Start. It walks to the sea maps by itself.")
end

-- trip: started by the All in One from the AFK Farm; it ends by itself (Link.done).
-- trip == "afk": the AFK Farm at the Aurelian spot (runs until stopped).
local function startFarm(trip)
    if running then return end
    if Hooks.claim then Hooks.claim(trip == "afk" and "afk" or "sea") end
    session = session + 1
    local mySession = session
    running = true
    State.zone, State.wasDead, State.home, State.seenAt = nil, false, nil, os.clock()
    Timer.giveUpRead, Travel.npcAt = false, nil
    Link.trip, Link.done, Link.activeAt, Link.reason = trip == true or trip == "stat", false, os.clock(), nil
    Link.stat = trip == "stat" -- statlock trip from the Mine tab (dangerous areas on)
    Link.afk = trip == "afk"
    AfkReef.engaged, AfkReef.atSpot = false, false
    Link.waitAt, Link.verify = nil, trip == true
    Rite.searchAt, Rite.askAt = nil, -math.huge
    Hunt.reset()
    Nav.reset()
    Hunt.startedAt = Hunt.startedAt or os.clock()
    Log.add("start at " .. place() .. " level " .. level() .. " maps " .. CONFIG.MAPS .. " ritual " .. CONFIG.RITUAL
        .. (Link.trip and " (trip from the AFK Farm)" or "") .. (Link.afk and " (AFK Farm at the Aurelian spot)" or ""))

    task.spawn(function()
        while running and session == mySession do
            local beat, problem, ended = os.clock(), nil, false
            local worker = task.spawn(function()
                while running and session == mySession and not ended do
                    beat = os.clock()
                    Dig.active = false
                    local ok, message = pcall(step)
                    -- Something else came first (a boss, the ritual, travel): stop mining.
                    if not Dig.active and Dig.current then pcall(Dig.stop, true) end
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
                warn("[PE SEABOSS] loop restarted: " .. (problem or "no response"))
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
    local old = CoreGui:FindFirstChild("PE_SeaBoss")
    if old then old:Destroy() end
end)

local WINDOW_WIDTH = 330
local HEADER_HEIGHT = 40
local ROW = 38
local SWITCHES = Link.full and 11 or 10
local TIMER_HEIGHT = 28 + 5 * 18 + 6
local SWITCH_TOP = 178 + TIMER_HEIGHT + 8
local WINDOW_HEIGHT = HEADER_HEIGHT + 62 + 8 + 100 + 8 + TIMER_HEIGHT + 8 + ROW * SWITCHES + 42 + 10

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

local Gui = make("ScreenGui", CoreGui, { Name = "PE_SeaBoss", ResetOnSpawn = false, DisplayOrder = 998 })

local Main = make("Frame", Gui, {
    AnchorPoint = Vector2.new(0, 0.5),
    Position = UDim2.new(0, 16, 0.5, 0),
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
makeText(Header, "Sea Boss Farm", 30, 0, 180, HEADER_HEIGHT, 15, THEME.text, true)
UI.minimize = makeButton(Header, "-", WINDOW_WIDTH - 72, 7, 28, 26, THEME.card, THEME.muted)
UI.close = makeButton(Header, "X", WINDOW_WIDTH - 38, 7, 28, 26, THEME.card, THEME.muted)

local Body = make("Frame", Main, {
    Position = UDim2.fromOffset(0, HEADER_HEIGHT),
    Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT - HEADER_HEIGHT),
    BackgroundTransparency = 1,
})

do
    local card = makeCard(Body, 10, 0, WINDOW_WIDTH - 20, 62)
    UI.stage = makeText(card, "", 12, 7, WINDOW_WIDTH - 110, 18, 14, THEME.gold, true)
    UI.clock = makeText(card, "", WINDOW_WIDTH - 100, 7, 68, 18, 12, THEME.muted)
    UI.clock.TextXAlignment = Enum.TextXAlignment.Right
    UI.status = makeText(card, "", 12, 26, WINDOW_WIDTH - 44, 30, 12, THEME.text)
    UI.status.TextWrapped = true
    UI.status.TextYAlignment = Enum.TextYAlignment.Top
end

do
    local card = makeCard(Body, 10, 70, WINDOW_WIDTH - 20, 100)
    UI.kills = makeText(card, "", 12, 6, WINDOW_WIDTH - 44, 18, 13, THEME.text, true)
    UI.deaths = makeText(card, "", 12, 25, WINDOW_WIDTH - 44, 18, 12, THEME.muted)
    UI.event = makeText(card, "", 12, 43, WINDOW_WIDTH - 44, 18, 12, THEME.text)
    UI.ritual = makeText(card, "", 12, 61, WINDOW_WIDTH - 44, 18, 12, THEME.gold)
    UI.spots = makeText(card, "", 12, 79, WINDOW_WIDTH - 44, 16, 11, THEME.muted)
end

-- Every boss timer of the sea maps.
do
    local card = makeCard(Body, 10, 178, WINDOW_WIDTH - 20, TIMER_HEIGHT)
    makeText(card, "Boss timers", 12, 6, 90, 18, 13, THEME.text, true)
    UI.source = makeText(card, "", 100, 6, WINDOW_WIDTH - 132, 18, 11, THEME.muted)
    UI.source.TextXAlignment = Enum.TextXAlignment.Right
    for index, slot in ipairs(Timer.slots) do
        local y = 28 + (index - 1) * 18
        slot.label = makeText(card, slot.title, 12, y, 190, 18, 12, THEME.text)
        slot.value = makeText(card, "--", 200, y, 98, 18, 12, THEME.muted, true)
        slot.value.TextXAlignment = Enum.TextXAlignment.Right
    end
end

-- A row with a label and a switch that cycles through values.
local function switchRow(index, label, values, get, set)
    local card = makeCard(Body, 10, SWITCH_TOP + (index - 1) * ROW, WINDOW_WIDTH - 20, 32)
    makeText(card, label, 12, 0, 180, 32, 12, THEME.text)
    local button = makeButton(card, "", 196, 4, 102, 24, THEME.line, THEME.text)
    local function show()
        local value = get()
        for _, item in ipairs(values) do
            if item.value == value then
                button.Text = item.text
                button.BackgroundColor3 = item.color
                button.TextColor3 = item.color == THEME.line and THEME.text or THEME.goldText
            end
        end
    end
    show()
    button.MouseButton1Click:Connect(function()
        local current = get()
        for position, item in ipairs(values) do
            if item.value == current then
                set(values[position % #values + 1].value)
                break
            end
        end
        Hunt.target = nil
        show()
        Settings.save()
    end)
    return show
end

switchRow(1, "Maps", {
    { value = "both", text = "BOTH", color = THEME.green },
    { value = "cave", text = "CAVE", color = THEME.gold },
    { value = "reef", text = "REEF", color = THEME.gold },
}, function() return CONFIG.MAPS end, function(v) CONFIG.MAPS, State.home = v, nil end)

local onOff = {
    { value = true, text = "ON", color = THEME.green },
    { value = false, text = "OFF", color = THEME.line },
}
switchRow(2, "Mini-bosses", onOff, function() return CONFIG.KILL_MINIS end, function(v) CONFIG.KILL_MINIS = v end)
switchRow(3, "Roaming reef bosses", onOff, function() return CONFIG.ROAMING end, function(v) CONFIG.ROAMING = v end)
switchRow(4, "Eye monsters (ritual)", onOff, function() return CONFIG.EYE_MOBS end, function(v) CONFIG.EYE_MOBS = v end)
switchRow(5, "Read timers in Town", onOff, function() return CONFIG.READ_TIMERS end, function(v)
    CONFIG.READ_TIMERS = v
    Timer.giveUpRead = false
end)

-- The rarest ore Tialis may get. JOIN: no ore, only a Wyrm woken by others.
switchRow(6, "Ritual: ore up to", {
    { value = "Common", text = "COMMON", color = THEME.green },
    { value = "Magic", text = "MAGIC", color = THEME.green },
    { value = "Rare", text = "RARE", color = THEME.green },
    { value = "Epic", text = "EPIC", color = THEME.gold },
    { value = "Legendary", text = "LEGENDARY", color = THEME.red },
    { value = "join", text = "JOIN ONLY", color = THEME.gold },
    { value = "off", text = "OFF", color = THEME.line },
}, function() return CONFIG.RITUAL end, function(v) CONFIG.RITUAL = v end)
switchRow(7, "Mine while waiting (cave)", onOff, function() return CONFIG.MINE_WAIT end,
    function(v) CONFIG.MINE_WAIT = v end)
switchRow(8, "Mine: pick rocks", {
    { value = "value", text = "VALUE/TIME", color = THEME.green },
    { value = "best", text = "BEST ORE", color = THEME.gold },
    { value = "nearest", text = "NEAREST", color = THEME.gold },
}, function() return CONFIG.MINE_PICK end, function(v)
    CONFIG.MINE_PICK = v
    Dig.target = nil -- pick again with the new rule (a rock being mined is kept)
end)
switchRow(9, "Dodge attacks", onOff, function() return CONFIG.DODGE end, function(v)
    CONFIG.DODGE = v
    if not v then Dodge.clear() end
end)
switchRow(10, "Dash while walking", onOff, function() return CONFIG.SPRINT end,
    function(v) CONFIG.SPRINT = v end)
if Link.full then
    UI.showLink = switchRow(11, "While AFK Farm runs", onOff, function() return CONFIG.AFK_LINK end, function(v)
        CONFIG.AFK_LINK = v
        if Link.onChange then pcall(Link.onChange) end
    end)
end

UI.start = makeButton(Body, "Start", 10, SWITCH_TOP + ROW * SWITCHES, WINDOW_WIDTH - 20, 42, THEME.gold, THEME.goldText)
UI.start.MouseButton1Click:Connect(function()
    if running then
        if Hooks.userStop then Hooks.userStop(Link.afk and "afk" or "sea") end
        stopFarm()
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
            dragInput = input
            dragStart = input.Position
            startPosition = Main.Position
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

    local minutes = Hunt.startedAt and (os.clock() - Hunt.startedAt) / 60 or 0
    UI.clock.Text = string.format("%d:%02d", math.floor(minutes / 60), math.floor(minutes % 60))
    local k = Hunt.kills
    UI.kills.Text = string.format("Bosses %d | Minis %d | Roaming %d | Eyes %d | Wyrm %d",
        k.boss, k.mini, k.roam, k.eye, k.wyrm)
    local skipped = {}
    for def, untilAt in pairs(Hunt.skip) do
        if untilAt > os.clock() then table.insert(skipped, bossName(def)) end
    end
    UI.deaths.Text = string.format("Deaths %d  |  Dodged %d, hit %d, safe zones %d, heal breaks %d", Hunt.deaths, Dodge.dodged,
        Dodge.hits, Shelter.used or 0, Retreat.used)
        .. (#skipped > 0 and ("  |  Skipping: " .. table.concat(skipped, ", ")) or "")
    UI.event.Text = Track.last
    local ritualText, ritualReady = Rite.text()
    UI.ritual.Text = ritualText
    UI.ritual.TextColor3 = ritualReady and THEME.green or THEME.gold
    local graded = Dig.perf + Dig.good + Dig.miss
    UI.spots.Text = string.format("Mined %d rocks, %d ore%s  |  boss spots: cave %d, reef %d", Dig.rocks, Dig.ores,
        graded > 0 and string.format(" (%.0f%% perfect)", Dig.perf / graded * 100) or "", #Spots.list.CV1, #Spots.list.UW1)

    if Timer.updatedAt then
        local age = math.floor(os.clock() - Timer.updatedAt)
        UI.source.Text = Timer.failed and ("Could not read: " .. tostring(Timer.reason))
            or ("Read " .. (age < 60 and age .. " s ago" or (age // 60) .. " min ago"))
        UI.source.TextColor3 = Timer.failed and THEME.red or THEME.green
    else
        UI.source.Text = CONFIG.READ_TIMERS and "Not read yet, only at Leefaan in Town" or "Off: events only"
        UI.source.TextColor3 = THEME.gold
    end
    for _, slot in ipairs(Timer.slots) do
        local state = Timer.state(slot)
        local text, color
        if not Timer.wantedSlot(slot) then
            text, color = "off", THEME.muted
        elseif state == "alive" then
            text, color = slot.hp and string.format("ALIVE %.0f%%", slot.hp) or "ALIVE", THEME.green
        elseif state == "soon" then
            text, color = "Appearing", THEME.gold
        elseif state == "due" then
            text, color = "Ready", THEME.green
        elseif state == "waiting" then
            local left = math.max(0, math.ceil(slot.readyAt - os.clock()))
            text, color = string.format("%d:%02d", left // 60, left % 60), THEME.text
        else
            text, color = "Unknown", THEME.muted
        end
        slot.label.Text = slot.def and (slot.title .. ": " .. bossName(slot.def)) or slot.title
        slot.value.Text, slot.value.TextColor3 = text, color
    end
end

--==============================================================--
-- START
--==============================================================--

Gui.Destroying:Connect(function()
    stopFarm()
    for _, connection in ipairs(UI.connections) do connection:Disconnect() end
    Log.save(true)
    Recorder.save(true)
    Dodge.save(true)
    Spots.save(true)
end)

Log.add("loaded at " .. place() .. " level " .. level() .. " RpOpen=" .. tostring(Player:GetAttribute("RpOpen"))
    .. " WsReturn=" .. tostring(Player:GetAttribute("WsReturn")) .. " collision=" .. tostring(World.col ~= nil))

task.spawn(function()
    while Gui.Parent do
        local ok, problem = pcall(updateDisplay)
        if not ok and not UI.warned then
            UI.warned = true
            warn("[PE SEABOSS] " .. tostring(problem))
            Log.add("display error: " .. tostring(problem))
        end
        Log.save()
        Recorder.save()
        Dodge.save()
        Spots.save()
        task.wait(0.2)
    end
end)

-- The AFK window shows and changes "While AFK Farm runs" too.
Hooks.seaLinkGet = function() return CONFIG.AFK_LINK end
Hooks.seaLinkSet = function(on)
    CONFIG.AFK_LINK = on
    Settings.save()
    if UI.showLink then pcall(UI.showLink) end
end
Link.onChange = function() if Hooks.afkSeaShow then pcall(Hooks.afkSeaShow) end end
if Hooks.afkSeaShow then pcall(Hooks.afkSeaShow) end
-- The AFK Farm at the Aurelian spot (AFK page, spot AURELIAN) runs here.
Hooks.seaAfkStart = function() startFarm("afk") end
Hooks.seaAfkStop = function() if running and Link.afk then stopFarm() end end
Hooks.seaAfkRunning = function() return running and Link.afk == true end
Hooks.seaAfkStatus = function() return stage, status end
print("[Pixel Empire] Sea Boss Farm V2.3 module loaded")

return {
    start = function(trip) startFarm(trip) end,
    stop = function() if running then stopFarm() end end,
    running = function() return running end,
    afk = function() return running and Link.afk == true end,
    wants = function() return Link.wants() end,
    statWants = function() return Link.statWants() end,
    tripDone = function() return Link.done end,
    idle = function() return running and Link.idle() end,
    linkOn = function() return CONFIG.AFK_LINK end,
    timerRows = Timer.fromRows,
    kills = function()
        local k = Hunt.kills
        return k.boss + k.mini + k.roam + k.wyrm
    end,
    wyrm = function() return Hunt.kills.wyrm end,
    ores = function() return Dig.ores end,
    gui = Gui,
    main = Main,
    hide = { UI.minimize, UI.close },
}
end)()

local MineMod = (function()
--==============================================================--
-- PIXEL EMPIRE | AUTO MINE V1.5
-- Mines ore rocks in Tidegrave Caverns (zone CV1).
--
-- Travel: Town -> fountain (wsReturn to the cave, or rpGo to the Roman Port)
--         -> Nerio on the east pier -> "caveEnter" -> CV1.
-- On the first visit it touches the cave Waystone, so a death or the next
-- trip comes straight back to the cave.
-- Save at the Waystone: every few minutes (SAVE_EVERY) it walks back to the
-- Waystone when the game says some loot is not secured yet (Store.data.unsecured),
-- so a death does not lose it. Cave ores and bond stones are safe at once, so
-- with nothing unsecured the walk is skipped.
--
-- Mining follows the game's own client (Client.Mining):
--   Store.request("mineStart", { id = rock })      start on a rock (range 40)
--   Mine:FireServer("h", rock)  every 0.55 s       swing (stay within 48)
--   server {t="p", r=rock, id=prompt}               rhythm prompt
--   Mine:FireServer("p", prompt, elapsed)          answer it
--   server {t="r", g="perf"/"good"}, {t="g", i=ore, n=count}, {t="e"} rock done
--   Mine:FireServer("q")                            stop
--
-- The server flags a player after 300 prompts when more than 98% are perfect,
-- or when the answer times barely differ. So the answers are spread over the
-- perfect window and some are "good" on purpose, to hold PERFECT_TARGET.
--
-- Dash (V1.1): on long straight walks it uses the dash skill of the class and
-- the dodge roll (Space) to get there faster. Switch "Dash while walking".
--
-- Stone I first (V1.2): Bond Stone I (NyxBond1_*) can be dropped to another
-- player, cave ore and stone II/III cannot. Pick "STONE I" goes to a stone I
-- rock whenever one is up (even far away) and mines the best ore in between.
--
-- Statlock bosses (V1.3, All in One only): switch "Statlock bosses". When the
-- bosses of Gilded Glass, Mossbound and Duskhollow (V1.4) should all be up,
-- the mining stops and the AFK Farm makes a trip: it reads Leefaan first and only
-- goes when all three are up, kills them (Stat Lock Stones), then mining goes on.
-- If not all three are up it comes straight back to mining.
-- V1.5: every boss AND mini-boss drops them. A trip goes when 2+ are up (or 1 and no
-- other due soon), one sweep along the row of maps. Switch "Dangerous areas": also Outer
-- Port and Sunken (AFK Farm) and Tidegrave and Aurelian (Sea page, mode "stat").
-- AFK Farm V2.6: the trip covers the bosses and mini-bosses of the WHOLE map (W/E/S/N 1-6,
-- O1-O4, O6, O7), nearest map first; the dangerous areas above still only with the switch.
-- Roman Port bridge: walked with the analog touch stick on a computed lane. The Town
-- fountain may use the paid warp (50,000 gold) when the free one is not open.
--
-- What happened is saved in mine_log.txt (the executor's workspace folder).
-- Do not run it together with the raid, tower or AFK script: all press WASD.
--==============================================================--

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local VIM = game:GetService("VirtualInputManager")
local UIS = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local Player = Players.LocalPlayer
local Client = Player:WaitForChild("PlayerScripts"):WaitForChild("Client")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local Me = require(Client:WaitForChild("Me"))
local Store = require(Client:WaitForChild("Store"))
local World = require(Client:WaitForChild("World"))
local Entities = require(Client:WaitForChild("Entities"))
local Net = require(Shared.Net)
local Defs = require(Shared.Config.MiningDefs)
local Status
pcall(function() Status = require(Client:WaitForChild("Status", 5)) end)

local RULES = Defs.RULES
local MineEvent = Net.event("Mine")

--==============================================================--
-- CONFIG
--==============================================================--

local CONFIG = {
    PERFECT_TARGET = 0.90,     -- share of perfect answers (window: - / +)
    PERFECT_MIN = 0.70,
    PERFECT_MAX = 0.95,        -- the server flags above 0.98
    PICK = "stone1",           -- "stone1": Bond Stone I first, "best": value of the ore, "nearest": closest rock
    STONE1_BOOST = 100,        -- stone I rocks count this many times their value

    CAVE = "CV1",
    MIN_LEVEL = 800,           -- Nerio refuses below this
    NERIO = { id = "CaveGuide", x = 1170, y = 660, reach = 50 },   -- Roman Port
    FOUNTAIN = { x = 640, y = 630, reach = 80 },                   -- Town

    STAND = 24,                -- walk this close to a rock
    START_RANGE = 36,          -- start mining within this (the game allows 40)
    KEEP_RANGE = 42,           -- walk back in above this (the game stops at 48)
    WALK_LIMIT = 40,           -- seconds to reach a rock, else skip it
    SKIP_FOR = 600,            -- seconds an unreachable rock is skipped
    IDLE_LIMIT = 20,           -- mining without any answer for this long: next rock
    SWING_JITTER = 0.08,       -- added to RULES.SWING at random
    SPOT_VISIT = 300,          -- seconds before an empty rock spot is checked again
    SAVE_EVERY = 300,          -- seconds between Waystone saves (0 = off)
    SAVE_CHOICES = { 0, 120, 180, 300, 600 },
    SAVE_FINISH = 60,          -- a rock still being mined may finish for this long first

    -- Answer times (seconds after the prompt appears).
    -- Game windows: good 0.45-0.60, perfect 0.60-0.76, good 0.76-0.85.
    PERFECT_FROM = 0.62, PERFECT_TO = 0.745,
    GOOD_EARLY_FROM = 0.48, GOOD_EARLY_TO = 0.575,
    GOOD_LATE_FROM = 0.78, GOOD_LATE_TO = 0.815,

    MOVE_INTERVAL = 0.05,
    LOOP_TIMEOUT = 15,         -- loop silent for this long: restart it
    AXIS_DEADZONE = 2.5,
    CELL = 16,                 -- size of a path finding square
    BODY = 6,                  -- our radius for path finding
    STUCK_TIME = 1.5,
    SPRINT = true,             -- dash (skill + Space) on long straight walks
    STATLOCK = false,          -- All in One: trips to every boss and mini-boss (Stat Lock Stones)
    STAT_DANGER = false,       -- the same trips also to Outer Port, Sunken, Tidegrave and Aurelian
}

-- All in One only: { status } of the statlock trip (AFK Farm). Filled in by the
-- build; the window then shows the switch "Statlock bosses".
local StatLink = {
    status = function() if Hooks.statStatus then return Hooks.statStatus() end return "" end,
    needRead = function() return Hooks.statNeedRead ~= nil and Hooks.statNeedRead() end,
}

local MAP_NAMES = { CV1 = "Tidegrave Caverns", UW1 = "Aurelian Reef", RPT = "Roman Port", Town = "Town" }

--==============================================================--
-- SETTINGS, STATE AND LOG
--==============================================================--

local Settings = { file = "pe_mining_" .. Player.UserId .. ".json" }

function Settings.load()
    pcall(function()
        if not isfile(Settings.file) then return end
        local saved = HttpService:JSONDecode(readfile(Settings.file))
        if tonumber(saved.perfect) then
            CONFIG.PERFECT_TARGET = math.clamp(tonumber(saved.perfect), CONFIG.PERFECT_MIN, CONFIG.PERFECT_MAX)
        end
        -- Before V1.2 "best" was the default: it moves to "stone1" once (saved.v).
        if saved.pick == "stone1" or saved.pick == "nearest" or (saved.pick == "best" and saved.v == 2) then
            CONFIG.PICK = saved.pick
        end
        if tonumber(saved.saveEvery) then CONFIG.SAVE_EVERY = math.max(0, tonumber(saved.saveEvery)) end
        if type(saved.sprint) == "boolean" then CONFIG.SPRINT = saved.sprint end
        if type(saved.statlock) == "boolean" then CONFIG.STATLOCK = saved.statlock end
        if type(saved.statDanger) == "boolean" then CONFIG.STAT_DANGER = saved.statDanger end
    end)
end

function Settings.save()
    pcall(function()
        writefile(Settings.file, HttpService:JSONEncode({ v = 2, perfect = CONFIG.PERFECT_TARGET, pick = CONFIG.PICK,
            saveEvery = CONFIG.SAVE_EVERY, sprint = CONFIG.SPRINT, statlock = CONFIG.STATLOCK,
            statDanger = CONFIG.STAT_DANGER }))
    end)
end

Settings.load()

local running = false
local session = 0
local stage, status = "Stopped", "Press Start. It walks to the cave by itself."
local heldKeys = {}
local keyCodes = { W = Enum.KeyCode.W, A = Enum.KeyCode.A, S = Enum.KeyCode.S, D = Enum.KeyCode.D }
local UI = { connections = {}, minimized = false }

local Log = { lines = {}, changed = false, savedAt = 0, startedAt = os.clock() }

function Log.describe(value, depth)
    depth = depth or 0
    if type(value) == "string" then return string.format("%q", value) end
    if type(value) ~= "table" then return tostring(value) end
    if depth >= 5 then return "{...}" end
    local parts = {}
    for key, item in pairs(value) do
        if key ~= "th" then table.insert(parts, tostring(key) .. "=" .. Log.describe(item, depth + 1)) end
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
    pcall(writefile, "mine_log.txt", table.concat(Log.lines, "\n"))
end

local function setStatus(newStage, text)
    if newStage ~= stage then Log.add("stage: " .. newStage .. " | " .. tostring(text or "")) end
    stage, status = newStage, text or ""
end

--==============================================================--
-- PLAYER DATA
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

local function place()
    return string.format("%s (%.0f, %.0f)", tostring(Me.zone or Store.zone),
        tonumber(Me.x) or 0, tonumber(Me.y) or 0)
end

local function level()
    return tonumber(type(Store.data) == "table" and Store.data.level) or 0
end

--==============================================================--
-- VIRTUAL WASD
--==============================================================--

local function holdKey(name, state)
    if heldKeys[name] == state then return end
    heldKeys[name] = state
    pcall(function() VIM:SendKeyEvent(state, keyCodes[name], false, game) end)
end

-- The bridge walk (Travel.lane) steers with the game's touch stick (Me.touch, analog):
-- every other move takes it back.
local function clearTouch()
    if Me.touchByScript then
        Me.touchByScript = nil
        pcall(function() Me.touch = Vector2.zero end)
    end
end

local function releaseKeys()
    clearTouch()
    for name in pairs(keyCodes) do holdKey(name, false) end
end

local function forceReleaseKeys()
    heldKeys = {}
    releaseKeys()
end

local function moveToward(dx, dy)
    clearTouch()
    local horizontal = math.abs(dx) > CONFIG.AXIS_DEADZONE
    local vertical = math.abs(dy) > CONFIG.AXIS_DEADZONE
    holdKey("A", horizontal and dx < 0)
    holdKey("D", horizontal and dx > 0)
    holdKey("W", vertical and dy < 0)
    holdKey("S", vertical and dy > 0)
end

--==============================================================--
-- PATH FINDING (same as the AFK script)
-- A* over the game's own collision map, in the eight WASD directions.
--==============================================================--

--==============================================================--
-- SPRINT (dash while walking)
-- On a long straight piece of the path the dash skill of the class (E/R/Q,
-- e.g. the Ranger's roll) and the game's dodge roll (Space) carry us further
-- than walking. Only along the path the path finder found, and never past its
-- next corner, so a dash does not end in a wall. Sprint.allowed() says when
-- (not while fighting: then Space and the dash are kept for dodging).
--==============================================================--

local Sprint = { skills = 0, rolls = 0, skillAt = 0, rollAt = 0, busyUntil = 0, mods = nil }

function Sprint.allowed() return true end

function Sprint.modules()
    if Sprint.mods ~= nil then return Sprint.mods end
    local ok, mods = pcall(function()
        return {
            input = require(Client:WaitForChild("Input", 2)),
            ui = require(Client:WaitForChild("UI", 2)),
            skills = require(Shared.Config.Skills),
            classes = require(Shared.Config.Classes),
            units = require(Shared.Units),
        }
    end)
    if ok then
        pcall(function() mods.avatar = require(Client:FindFirstChild("Avatar")) end)
        Sprint.mods = mods
    else
        Sprint.mods = false
        Log.add("sprint: dash skill not usable: " .. tostring(mods))
    end
    return Sprint.mods
end

-- The dash skill of our class when it can be used now: { slot, distance }, or nil.
function Sprint.skill()
    local mods = Sprint.modules()
    if not mods then return nil end
    local found, ready
    local ok, problem = pcall(function()
        local data = Store.data or {}
        local class = mods.classes.list[data.class or "Novice"]
        for _, slot in ipairs({ "E", "R", "Q" }) do
            local id = (mods.avatar and mods.avatar.skillFor(slot)) or (class and class.skills[slot])
            local skill = id and mods.skills.list[id]
            if skill and skill.kind == "dash" then
                found = { slot = slot, id = id, mana = tonumber(skill.mana) or 0,
                    distance = mods.units.s(skill.distance or 16) * (tonumber(Player:GetAttribute("DashMult")) or 1) }
                break
            end
        end
        if found then
            local vitals = data.vitals
            ready = mods.ui.slotOpen(found.slot) and mods.ui.skillReady(found.slot)
                and not (vitals and tonumber(vitals.mp) and vitals.mp < found.mana)
        end
    end)
    if not ok and not Sprint.warned then
        Sprint.warned = true
        Log.add("sprint: " .. tostring(problem))
    end
    if found and Sprint.skillId ~= found.id then
        Sprint.skillId = found.id
        Log.add(string.format("sprint: dash skill %s on %s, %.0f far", tostring(found.id), found.slot, found.distance))
    end
    return ready and found or nil
end

-- Called by Nav.go while it walks from (px, py) straight to the corner (cx, cy).
-- keep: how far from the corner the dash must end (the arrive distance at the goal).
function Sprint.step(px, py, cx, cy, keep)
    if not CONFIG.SPRINT then return end
    local now = os.clock()
    if now < Sprint.busyUntil or Me.dead or World.loading then return end
    local dx, dy = cx - px, cy - py
    local length = math.sqrt(dx * dx + dy * dy)
    local room = length - math.max(keep or 0, 12)
    if room < 50 then return end
    local okAllowed, allowed = pcall(Sprint.allowed)
    if not (okAllowed and allowed) then return end
    dx, dy = dx / length, dy / length

    if now >= Sprint.skillAt then
        local skill = Sprint.skill()
        if skill and skill.distance <= room then
            Sprint.skillAt = now + 1 -- until the game shows the cooldown
            Sprint.busyUntil = now + 0.3
            Sprint.skills = Sprint.skills + 1
            local mods = Sprint.mods
            task.spawn(function()
                pcall(mods.input.useSkill, skill.slot,
                    { px + dx * skill.distance, py + dy * skill.distance }, true)
            end)
            return
        end
    end
    if room >= 50 and now >= Sprint.rollAt and now >= (tonumber(Me.dodgeReady) or 0) then
        Sprint.rollAt = now + 0.5
        Sprint.busyUntil = now + 0.3
        Sprint.rolls = Sprint.rolls + 1
        -- The roll goes where the walk keys and the phone stick point; the stick
        -- value counts at once, keys pressed this frame may not yet.
        task.spawn(function()
            local stick = Me.touch
            Me.touch = Vector2.new(dx, dy) * 100
            pcall(Me.dodge)
            Me.touch = stick
        end)
    end
end

local Nav = { path = nil, index = 1, cells = {}, cellsOf = nil }

function Nav.reset()
    Nav.path, Nav.goalX, Nav.goalY = nil, nil, nil
    Nav.lastX, Nav.lastY, Nav.movedAt = nil, nil, os.clock()
    Nav.endPath = nil
end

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

function Nav.find(fromX, fromY, toX, toY)
    if not World.map or not World.col then return nil end
    local sx, sy = Nav.freeCell(fromX, fromY)
    local gx, gy = Nav.freeCell(toX, toY)
    if not sx or not gx then return nil end

    local heap, size = {}, 0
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
            if visited > 40000 then return nil end
            if visited % 1500 == 0 then task.wait() end
            for ox = -1, 1 do
                for oy = -1, 1 do
                    local nx, ny = cx + ox, cy + oy
                    if (ox ~= 0 or oy ~= 0) and not Nav.blocked(nx, ny)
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

    local cells, key = {}, goalKey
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
    if now - (Nav.calledAt or 0) > 0.5 then Nav.lastX = nil end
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
        Sprint.step(px, py, point[1], point[2], Nav.index == #path and arrive or 0)
        return false
    end
    local last = path[#path]
    if (last[1] - px)^2 + (last[2] - py)^2 > 50^2 then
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
-- TRAVEL TO THE CAVE
--==============================================================--

local Travel = { requestAt = 0, refused = 0 }

function Travel.request(name)
    if os.clock() - Travel.requestAt < 2.5 then return end
    Travel.requestAt = os.clock()
    local from = place()
    local ok, accepted, answer = pcall(Store.request, name)
    Log.add(string.format("%s at %s: %s %s", name, from, tostring(ok and accepted),
        Log.describe(ok and answer or accepted)))
    if not (ok and accepted) then
        Travel.refused = Travel.refused + 1
        setStatus(stage, "Refused (" .. tostring(ok and answer or accepted) .. "). Trying again.")
    end
end

function Travel.gate(to)
    local map = World.map
    for _, list in ipairs({ map.warps or {}, map.gateMarks or {} }) do
        for _, gate in pairs(list) do
            if type(gate) == "table" and gate.to == to and tonumber(gate.x) and tonumber(gate.y) then
                local x, y, bounds = gate.ax or gate.x, gate.ay or gate.y, map.bounds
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

-- Roman Port: the bridge to Nerio's pier (V1.4c / V2.2h, from the map data 147_RPT and
-- Units.PLAYER_RADIUS = 5). Walls y 616-624 and 656-664 for x 992-1112, so the middle of
-- our body must stay at y 629-651 there. A barrel at (1110, 638) r 5 leaves only y 648-651
-- beside it, and a barrel at (1124, 644) r 5 is passed below (y >= 654). The walk keys
-- had a dead zone of 2.5: entering at y 652 pushed into the wall corner for ever, and past
-- x 1112 the path finder walked straight into the second barrel. So the bridge is walked
-- here with the game's analog touch stick (Me.touch), holding the lane line laneY(x).
local BRIDGE = { west = 962, east = 1134, from = 948, to = 1152, band = 22 }

-- The line with the most room on both sides (computed from those walls and barrels): at
-- x 1116 (wall corner 1112,656 and the second barrel) there is only about 1 unit to spare.
local LANE_LINE = { { 1113, 649.4 }, { 1114, 649.8 }, { 1115, 650.6 }, { 1116, 651.5 }, { 1117, 652.6 },
    { 1118, 653.7 }, { 1119, 655 }, { 1120, 656.2 }, { 1124, 657 }, { 1130, 659 } }

local function laneY(x)
    if x <= LANE_LINE[1][1] then return 649.5 end
    for index = 2, #LANE_LINE do
        local a, b = LANE_LINE[index - 1], LANE_LINE[index]
        if x <= b[1] then return a[2] + (b[2] - a[2]) * (x - a[1]) / (b[1] - a[1]) end
    end
    return LANE_LINE[#LANE_LINE][2]
end

-- Returns true while it walks the bridge.
function Travel.lane(x, y)
    if getZone() ~= "RPT" then return false end
    local px, py = getPosition()
    if not px or not py then return false end
    local function pier(ax, ay) return ax > 1112 and ay > 600 and ay < 690 end
    local east = pier(x, y)
    local onLane = px > BRIDGE.from and px < BRIDGE.to and math.abs(py - laneY(px)) < BRIDGE.band
    if not onLane then
        clearTouch()
        if pier(px, py) == east then return false end
        -- To the mouth of the bridge on our side first.
        local mx = east and BRIDGE.west or BRIDGE.east + 6
        Nav.go(mx, laneY(mx), 4)
        return true
    end
    if (east and px >= BRIDGE.east) or (not east and px <= BRIDGE.west) then
        Travel.laneState = nil
        clearTouch()
        return false
    end
    Nav.reset()
    local now = os.clock()
    local lane = Travel.laneState
    if not lane or now - lane.calledAt > 1 then
        lane = { x = px, y = py, movedAt = now, back = 0 }
        Travel.laneState = lane
    end
    lane.calledAt = now
    if (px - lane.x)^2 + (py - lane.y)^2 >= 4 then
        lane.x, lane.y, lane.movedAt = px, py, now
    elseif now - lane.movedAt > 1.2 then
        -- Still caught: a step back, then line up again.
        lane.backUntil, lane.movedAt = now + 0.3, now
        Log.add(string.format("bridge: stuck at (%.1f, %.1f), lane y %.1f: a step back", px, py, laneY(px)))
    end
    local dy = laneY(px) - py
    local forward = east and 1 or -1
    if now < (lane.backUntil or 0) then forward = -forward end
    -- One tick moves about speed x 0.06 at full stick: the gain and the speed through the
    -- narrow part follow it, so no tick jumps past the line (checked in a simulation at
    -- speed 45-160 with ticks of 0.05-0.09 s).
    local derived = type(Store.data) == "table" and Store.data.derived
    local tickStep = math.clamp(derived and tonumber(derived.move) or 66, 30, 160) * 0.06
    local gain = math.min(0.45, 0.6 / tickStep)
    -- Not lined up at the narrow part yet: line up first, do not push into the wall.
    local mouth = (east and px < 990 and px > 978) or (not east and px > 1118 and px < 1130)
    if px > 1098 and px < 1132 then forward = forward * math.min(0.6, 1.2 / tickStep) end
    local side
    if mouth and math.abs(dy) > 1.5 then
        forward = 0
        side = math.sign(dy) * math.max(math.abs(dy) * gain, math.min(0.3, 1 / tickStep))
    else
        -- Follow the slope of the line and correct the offset.
        local slope = laneY(px + 0.5) - laneY(px - 0.5)
        side = math.clamp(slope * forward + dy * gain, -1, 1)
    end
    -- The stick is analog: a small offset gives a small sideways step (the keys moved
    -- 3+ units a tick, as much as the whole gap beside the first barrel).
    releaseKeys()
    Me.touch = Vector2.new(forward, side)
    Me.touchByScript = true
    return true
end

function Travel.waystone()
    local stone = World.map.waystone
    if type(stone) ~= "table" then
        releaseKeys()
        setStatus("Cannot travel from here", "Go to Town, the Roman Port or the cave first.")
        return
    end
    setStatus("Going to the cave", "Walking to the Waystone, back to Town.")
    if Travel.lane(stone[1], stone[2]) then return end
    if Nav.go(stone[1], stone[2], 32) then Travel.request("waystoneTown") end
end

function Travel.nerio()
    local x, y = CONFIG.NERIO.x, CONFIG.NERIO.y
    for _, npc in pairs(World.map.npcs or {}) do
        if type(npc) == "table" and npc.id == CONFIG.NERIO.id and tonumber(npc.x) then
            x, y = npc.x, npc.y
        end
    end
    setStatus("Going to the cave", string.format("Walking to Nerio, %.0f away.", distanceTo(x, y)))
    if Travel.lane(x, y) then return end
    if Nav.go(x, y, CONFIG.NERIO.reach) then
        setStatus("Going to the cave", "Asking Nerio to dive.")
        Travel.request("caveEnter")
    end
end

-- All in One, Statlock ON: walk to Leefaan (Town or the Roman Port) first, so the AFK Farm
-- has read the boss timers before we go into the cave. True while busy with it.
function Travel.statRead(zone)
    if not (StatLink and StatLink.needRead and StatLink.needRead()) then
        Travel.statReadAt = nil
        return false
    end
    if Travel.statReadSkip or (zone ~= "Town" and zone ~= "RPT") then return false end
    local npc
    for _, entry in pairs(World.map.npcs or {}) do
        if type(entry) == "table" and entry.id == "Leefaan" and tonumber(entry.x) then npc = entry end
    end
    if not npc then return false end
    local distance = distanceTo(npc.x, npc.y)
    if distance > 40 then
        setStatus("Reading boss timers", string.format("Statlock: walking to Leefaan first, %.0f away.", distance))
        if Travel.lane(npc.x, npc.y) then return true end
        Nav.go(npc.x, npc.y, 30)
        return true
    end
    releaseKeys()
    Travel.statReadAt = Travel.statReadAt or os.clock()
    if os.clock() - Travel.statReadAt > 15 then
        Travel.statReadSkip = true
        Log.add("statlock: Leefaan gave no timers at " .. place() .. ", mining anyway")
        return false
    end
    setStatus("Reading boss timers", "Statlock: asking Leefaan before the cave.")
    task.wait(0.2)
    return true
end

-- The Town fountain to the Roman Port (Shared.Config.RomanPort, the game's own panel):
-- "free" after the offering at the Roman Port fountain (RpOpen / data.rpOpen), "paid"
-- (RETURN_COST, 50,000 gold a trip, the same rpGo) once the Roman Port was visited.
-- Returns the way, or nil and why not.
local PORT_FEE = 50000
pcall(function() PORT_FEE = tonumber(require(Shared.Config.RomanPort).RETURN_COST) or PORT_FEE end)
function Travel.portWarp()
    local data = type(Store.data) == "table" and Store.data or {}
    if Player:GetAttribute("RpOpen") == true or data.rpOpen == true then return "free" end
    if not (type(data.regions) == "table" and data.regions.RPT == true) then
        return nil, "the Roman Port was never visited: walk there once from the south"
    end
    if (tonumber(data.gold) or 0) < PORT_FEE then
        return nil, string.format("not enough gold for the paid warp (%d)", PORT_FEE)
    end
    return "paid"
end

-- One step towards the cave. Returns true when we are there.
function Travel.toCave()
    local zone = getZone()
    if zone == CONFIG.CAVE then return true end

    if zone == "Town" then
        local back = Player:GetAttribute("WsReturn")
        local direct = type(back) == "string" and baseZone(back) == CONFIG.CAVE and Travel.refused < 3
        local way, why = Travel.portWarp()
        if not direct and not way then
            releaseKeys()
            setStatus("Cannot travel", "Fountain to the Roman Port: " .. tostring(why) .. ".")
            return false
        end
        setStatus("Going to the cave", direct and "Fountain: back to the cave Waystone."
            or (way == "paid" and ("Fountain: to the Roman Port (pays " .. PORT_FEE .. " gold).")
            or "Fountain: to the Roman Port."))
        if Nav.go(CONFIG.FOUNTAIN.x, CONFIG.FOUNTAIN.y, CONFIG.FOUNTAIN.reach) then
            Travel.request(direct and "wsReturn" or "rpGo")
        end
        return false
    end

    if zone == "RPT" then
        Travel.nerio()
        return false
    end

    if zone == "UW1" then -- the reef: walk back through the gate
        local x, y = Travel.gate(CONFIG.CAVE)
        if x then
            setStatus("Going to the cave", "Walking to the gate back to the cave.")
            Nav.go(x, y, 5)
            return false
        end
    end

    Travel.waystone()
    return false
end

--==============================================================--
-- TIMING: how long after a prompt we answer
--==============================================================--

local Timing = { perf = 0, good = 0, miss = 0, answered = 0, wantPerf = 0, chance = CONFIG.PERFECT_TARGET }

local function between(from, to)
    -- Two dice: most answers near the middle, some near the edges.
    return from + (to - from) * (math.random() + math.random()) / 2
end

-- The chance to aim for perfect follows the real result, so lag that turns a
-- perfect into a good is made up for.
function Timing.update()
    local graded = Timing.perf + Timing.good + Timing.miss
    local target = CONFIG.PERFECT_TARGET
    if graded < 15 then
        Timing.chance = target
        return
    end
    local rate = Timing.perf / graded
    Timing.chance = math.clamp(target + (target - rate) * 1.5, 0.5, math.min(0.96, target + 0.06))
end

function Timing.pick()
    if math.random() < Timing.chance then
        Timing.wantPerf = Timing.wantPerf + 1
        return between(CONFIG.PERFECT_FROM, CONFIG.PERFECT_TO), "perf"
    end
    if math.random() < 0.6 then
        return between(CONFIG.GOOD_EARLY_FROM, CONFIG.GOOD_EARLY_TO), "good"
    end
    return between(CONFIG.GOOD_LATE_FROM, CONFIG.GOOD_LATE_TO), "good"
end

function Timing.rate()
    local graded = Timing.perf + Timing.good + Timing.miss
    if graded == 0 then return nil end
    return Timing.perf / graded
end

--==============================================================--
-- MINING
--==============================================================--

local Mine = {
    current = nil,     -- { id, x, y, startedAt, nextSwing, activeAt }
    target = nil,      -- rock we walk to: { id, since }
    skip = {},         -- [rock id] = skipped until
    spotSeen = {},     -- [spot id] = last visited
    rocks = 0, ores = 0, byRarity = {}, lastOre = nil, combo = 0, stone1 = 0,
    startedAt = nil,
}

local function oreInfo(item)
    local ore = Defs.ORES[item]
    if ore then return ore.value or 6, ore.rarity or ore.band or "Common" end
    local bond = Defs.BONDS and Defs.BONDS[item]
    if bond then return 150, bond.rarity or "Rare" end
    return 6, "Common"
end

local function isStone1(item)
    return type(item) == "string" and string.sub(item, 1, 9) == "NyxBond1_"
end

local function oreName(item)
    local ok, name = pcall(Defs.name, "en", item)
    return ok and type(name) == "string" and name or tostring(item)
end

-- Every rock the client knows about: id -> view.
local function rocks()
    local list = {}
    for id, view in pairs(Entities.views) do
        if type(view) == "table" and view.kind == "vein" and view.vein and tonumber(view.x) then
            list[id] = view
        end
    end
    return list
end

local function playersNear(x, y, radius)
    local count = 0
    for id, view in pairs(Entities.views) do
        if type(view) == "table" and view.kind == "player" and id ~= Entities.localId
            and tonumber(view.x) and (view.x - x)^2 + (view.y - y)^2 <= radius * radius then
            count = count + 1
        end
    end
    return count
end

local function crowdFactor(others)
    local share = 1
    for _, row in ipairs(Defs.CROWD or {}) do
        if others + 1 >= row[1] then share = row[2] end
    end
    return share
end

function Mine.pickRock()
    local now, best, bestScore = os.clock(), nil, -math.huge
    for id, view in pairs(rocks()) do
        if (Mine.skip[id] or 0) <= now then
            local distance = distanceTo(view.x, view.y)
            local score
            if CONFIG.PICK == "nearest" then
                score = -distance
            else
                local value = oreInfo(view.item)
                local size = Defs.SIZES[view.size] or Defs.SIZES.s
                local hitsLeft = (tonumber(view.mhp) or size.hits) * math.clamp(tonumber(view.hpFrac) or 1, 0, 1)
                if CONFIG.PICK == "stone1" and isStone1(view.item) then value = value * CONFIG.STONE1_BOOST end
                score = value * crowdFactor(playersNear(view.x, view.y, RULES.RING))
                    / (1 + distance / 250 + hitsLeft / 20)
            end
            if score > bestScore then best, bestScore = id, score end
        end
    end
    return best
end

-- A rock spot nobody has looked at lately, for when no rock is known.
function Mine.pickSpot()
    local now, best, bestDistance = os.clock(), nil, math.huge
    for _, spot in ipairs(Defs.SPOTS or {}) do
        if not spot.wall and now - (Mine.spotSeen[spot.id] or -math.huge) > CONFIG.SPOT_VISIT then
            local distance = distanceTo(spot.x, spot.y)
            if distance < bestDistance then best, bestDistance = spot, distance end
        end
    end
    return best
end

function Mine.stop(tell)
    if Mine.current and tell then pcall(function() MineEvent:FireServer("q") end) end
    Mine.current = nil
end

function Mine.reset()
    Mine.stop(true)
    Mine.target = nil
end

function Mine.skipRock(id, why)
    Mine.skip[id] = os.clock() + CONFIG.SKIP_FOR
    Log.add("skip rock " .. tostring(id) .. ": " .. why)
    if Mine.target and Mine.target.id == id then Mine.target = nil end
    if Mine.current and Mine.current.id == id then Mine.stop(true) end
end

function Mine.start(id, view)
    local ok, accepted, answer = pcall(Store.request, "mineStart", { id = id })
    if ok and accepted then
        local now = os.clock()
        Mine.current = { id = id, startedAt = now, nextSwing = now, activeAt = now }
        Mine.combo = type(answer) == "table" and tonumber(answer.k) or 0
        Log.add(string.format("mining %s %s (%s) at %s", tostring(id), oreName(view.item),
            tostring(view.size), place()))
        return true
    end
    local why = ok and answer or accepted
    Log.add("mineStart " .. tostring(id) .. " refused: " .. Log.describe(why))
    if why == "far" then
        Nav.again = true
        Mine.target.tries = (Mine.target.tries or 0) + 1
        if Mine.target.tries >= 3 then Mine.skipRock(id, "too far 3 times") end
    else
        Mine.skipRock(id, "refused: " .. tostring(why))
    end
    return false
end

-- Answers to the server.
function Mine.onMessage(message)
    if type(message) ~= "table" then return end
    local current = Mine.current
    local kind = message.t

    if kind == "p" then
        if not current or message.r ~= current.id then return end
        current.activeAt = os.clock()
        local promptId, receivedAt = message.id, os.clock()
        local delay, aim = Timing.pick()
        task.delay(delay, function()
            if not running or Mine.current ~= current then return end
            local elapsed = os.clock() - receivedAt
            pcall(function() MineEvent:FireServer("p", promptId, elapsed) end)
            Timing.answered = Timing.answered + 1
            if Log.verbose then Log.add(string.format("prompt %s aim %s at %.3f", tostring(promptId), aim, elapsed)) end
        end)

    elseif kind == "r" then
        if current then current.activeAt = os.clock() end
        Mine.combo = tonumber(message.k) or 0
        if message.g == "perf" then
            Timing.perf = Timing.perf + 1
        elseif message.g == "good" then
            Timing.good = Timing.good + 1
        else
            Timing.miss = Timing.miss + 1
        end
        Timing.update()

    elseif kind == "g" then
        local item, count = message.i, tonumber(message.n) or 1
        if type(item) == "string" then
            local _, rarity = oreInfo(item)
            Mine.ores = Mine.ores + count
            Mine.byRarity[rarity] = (Mine.byRarity[rarity] or 0) + count
            if isStone1(item) then Mine.stone1 = Mine.stone1 + count end
            Mine.lastOre = count .. "x " .. oreName(item)
            Log.add("got " .. Mine.lastOre .. " (" .. rarity .. ")")
        end

    elseif kind == "e" then
        if current and (message.r == nil or message.r == current.id) then
            Mine.rocks = Mine.rocks + 1
            Log.add("rock " .. tostring(current.id) .. " done " .. Log.describe(message))
            Mine.current, Mine.target = nil, nil
        end
    end
end

table.insert(UI.connections, MineEvent.OnClientEvent:Connect(function(message)
    if running then pcall(Mine.onMessage, message) end
end))

local function canSwing()
    if not Status then return true end
    local ok, cast = pcall(Status.canCast, nil)
    local okDodge, dodge = pcall(Status.canDodge)
    return not (ok and okDodge and not cast and not dodge)
end

-- One step of mining inside the cave.
function Mine.step()
    local now = os.clock()
    local current = Mine.current

    if current then
        local view = Entities.views[current.id]
        if not view then
            Log.add("rock " .. tostring(current.id) .. " is gone")
            Mine.current, Mine.target = nil, nil
            return
        end
        if now - current.activeAt > CONFIG.IDLE_LIMIT then
            Mine.skipRock(current.id, "no answer for " .. CONFIG.IDLE_LIMIT .. " s")
            return
        end
        local distance = distanceTo(view.x, view.y)
        if distance > CONFIG.KEEP_RANGE then
            Nav.go(view.x, view.y, CONFIG.STAND)
        else
            releaseKeys()
        end
        if distance <= RULES.RING and now >= current.nextSwing and canSwing() then
            current.nextSwing = now + RULES.SWING + math.random() * CONFIG.SWING_JITTER
            pcall(function() MineEvent:FireServer("h", current.id) end)
            pcall(function()
                Me.attackUntil = now + 0.3
                Me.face = view.x < Me.x and -1 or 1
            end)
        end
        local hp = math.clamp(tonumber(view.hpFrac) or 1, 0, 1)
        setStatus("Mining", string.format("%s (%s), %d%% left. Combo %d.",
            oreName(view.item), view.size == "b" and "big" or "small", math.floor(hp * 100 + 0.5), Mine.combo))
        return
    end

    -- Pick a rock, or keep walking to the one we picked.
    local target = Mine.target
    if target and (not Entities.views[target.id] or (Mine.skip[target.id] or 0) > now) then
        target, Mine.target = nil, nil
    end
    if not target then
        local id = Mine.pickRock()
        if id then
            target = { id = id, since = now }
            Mine.target = target
            Nav.reset()
        end
    end

    if not target then
        local spot = Mine.pickSpot()
        if not spot then
            releaseKeys()
            setStatus("Waiting for rocks", "Every rock is broken. They come back after 5 to 12 minutes.")
            return
        end
        setStatus("Looking for rocks", string.format("Walking to rock spot %s, %.0f away.",
            spot.id, distanceTo(spot.x, spot.y)))
        if Nav.go(spot.x, spot.y, 30) then Mine.spotSeen[spot.id] = now end
        return
    end

    local view = Entities.views[target.id]
    local distance = distanceTo(view.x, view.y)
    if distance <= CONFIG.START_RANGE then
        releaseKeys()
        Mine.start(target.id, view)
        return
    end
    if now - target.since > CONFIG.WALK_LIMIT then
        Mine.skipRock(target.id, "not reached in " .. CONFIG.WALK_LIMIT .. " s")
        return
    end
    setStatus("Walking to a rock", string.format("%s (%s), %.0f away.", oreName(view.item),
        view.size == "b" and "big" or "small", distance))
    if Nav.go(view.x, view.y, CONFIG.STAND) and distanceTo(view.x, view.y) > CONFIG.START_RANGE then
        Mine.skipRock(target.id, string.format("the walls stop us %.0f away", distanceTo(view.x, view.y)))
    end
end

--==============================================================--
-- MAIN LOOP
--==============================================================--

local State = { zone = nil, wasDead = false, waystoneDone = false, savedAt = 0, saves = 0 }

-- How many kinds of loot the game marks as not secured yet.
-- nil: the game gives no list, so we cannot tell.
local function unsecuredCount()
    local data = Store.data
    local list = type(data) == "table" and data.unsecured
    if type(list) ~= "table" then return nil end
    local count = 0
    for _, value in pairs(list) do
        if type(value) == "table" then
            for _, amount in pairs(value) do
                if type(amount) ~= "number" or amount > 0 then count = count + 1 end
            end
        elseif type(value) == "number" then
            if value > 0 then count = count + 1 end
        elseif value then
            count = count + 1
        end
    end
    return count
end

-- Every SAVE_EVERY seconds: back to the Waystone if loot is unsecured.
-- Returns true while it is busy with that.
local function saveTrip()
    if CONFIG.SAVE_EVERY <= 0 then return false end
    local stone = World.map and World.map.waystone
    if type(stone) ~= "table" then return false end
    local now = os.clock()
    if not State.saving then
        if now - State.savedAt < CONFIG.SAVE_EVERY then return false end
        local count = unsecuredCount()
        if count == 0 then
            State.savedAt = now
            Log.add("save check: nothing unsecured")
            return false
        end
        -- Let the rock being mined finish first, but not for too long.
        if Mine.current and now - State.savedAt < CONFIG.SAVE_EVERY + CONFIG.SAVE_FINISH then
            return false
        end
        State.saving = { since = now, count = count }
        Mine.reset()
        Log.add("save trip: " .. tostring(count) .. " unsecured at " .. place())
    end
    setStatus("Saving at the Waystone", "Loot not secured yet: walking to the Waystone so a death keeps it.")
    if Nav.go(stone[1], stone[2], 16) then
        State.saving.at = State.saving.at or now
        local count = unsecuredCount()
        if count == 0 or now - State.saving.at > 3 then
            State.saves = State.saves + 1
            Log.add("saved at the Waystone (unsecured now " .. tostring(count) .. ")")
            State.saving, State.savedAt = nil, now
            Nav.reset()
        end
    elseif now - State.saving.since > 90 then
        Log.add("save trip: could not reach the Waystone")
        State.saving, State.savedAt = nil, now
        Nav.reset()
    end
    return true
end

local function step()
    if Me.dead then
        releaseKeys()
        if not State.wasDead then
            State.wasDead = true
            Mine.current, Mine.target = nil, nil
            State.saving = nil
            Log.add("died at " .. place() .. " unsecured " .. tostring(unsecuredCount()))
        end
        setStatus("You died", "Waiting to wake up at the Waystone.")
        task.wait(0.5)
        return
    end
    if State.wasDead then
        State.wasDead = false
        Nav.reset()
    end
    if World.loading or not World.map then
        releaseKeys()
        task.wait(0.2)
        return
    end

    local zone = getZone()
    if zone ~= State.zone then
        Log.add("now at " .. place() .. " WsReturn=" .. tostring(Player:GetAttribute("WsReturn")))
        State.zone = zone
        Mine.current, Mine.target = nil, nil
        State.saving = nil
        Nav.reset()
        Travel.refused = 0
    end

    if level() > 0 and level() < CONFIG.MIN_LEVEL then
        releaseKeys()
        setStatus("Level too low", "The cave needs Lv " .. CONFIG.MIN_LEVEL .. ".")
        task.wait(1)
        return
    end

    -- Statlock ON: the boss timers first (Leefaan), then the cave.
    if CONFIG.STATLOCK and zone ~= CONFIG.CAVE and Travel.statRead(zone) then return end

    if not Travel.toCave() then return end

    -- First visit: touch the cave Waystone, so we wake up and return here.
    if not State.waystoneDone then
        local back = Player:GetAttribute("WsReturn")
        local stone = World.map.waystone
        if (type(back) == "string" and baseZone(back) == CONFIG.CAVE) or type(stone) ~= "table" then
            State.waystoneDone = true
        else
            setStatus("Touching the Waystone", "So a death or the next trip comes back to the cave.")
            if Nav.go(stone[1], stone[2], 16) then
                State.stoneAt = State.stoneAt or os.clock()
                if os.clock() - State.stoneAt > 3 then
                    State.waystoneDone = true
                    State.savedAt = os.clock()
                    Log.add("Waystone touched, WsReturn=" .. tostring(Player:GetAttribute("WsReturn")))
                end
            end
            return
        end
    end

    if saveTrip() then return end
    Mine.step()
end

local function stopMining()
    if running then Log.add("stop at " .. place()) end
    running = false
    session = session + 1
    Mine.stop(true)
    Mine.target = nil
    forceReleaseKeys()
    setStatus("Stopped", "Press Start. It walks to the cave by itself.")
end

local function startMining()
    if running then return end
    if Hooks.claim then Hooks.claim("mine") end
    session = session + 1
    local mySession = session
    running = true
    State.zone, State.wasDead, State.waystoneDone, State.stoneAt = nil, false, false, nil
    State.saving, State.savedAt = nil, os.clock()
    Travel.statReadAt, Travel.statReadSkip = nil, false
    Mine.current, Mine.target, Mine.skip = nil, nil, {}
    Mine.startedAt = Mine.startedAt or os.clock()
    Nav.reset()
    Log.add("start at " .. place() .. " level " .. level() .. " target perfect "
        .. math.floor(CONFIG.PERFECT_TARGET * 100) .. "% pick " .. CONFIG.PICK)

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
                Mine.stop(true)
                Log.add("ERROR, loop restarted: " .. (problem or "no response"))
                warn("[PE MINE] loop restarted: " .. (problem or "no response"))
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
    local old = CoreGui:FindFirstChild("PE_Mining")
    if old then old:Destroy() end
end)

local WINDOW_WIDTH = 330
local HEADER_HEIGHT = 40
local STAT_ROW = StatLink and 84 or 0 -- the switches "Statlock bosses" and "Dangerous areas"
local WINDOW_HEIGHT = HEADER_HEIGHT + 62 + 8 + 82 + 8 + 34 + 8 + 34 + 8 + 34 + 8 + 34 + 8 + STAT_ROW + 42 + 10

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

local Gui = make("ScreenGui", CoreGui, { Name = "PE_Mining", ResetOnSpawn = false, DisplayOrder = 998 })

local Main = make("Frame", Gui, {
    AnchorPoint = Vector2.new(0, 0.5),
    Position = UDim2.new(0, 16, 0.5, 0),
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
makeText(Header, "Auto Mine", 30, 0, 180, HEADER_HEIGHT, 15, THEME.text, true)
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
    UI.clock = makeText(card, "", WINDOW_WIDTH - 100, 7, 68, 18, 12, THEME.muted)
    UI.clock.TextXAlignment = Enum.TextXAlignment.Right
    UI.status = makeText(card, "", 12, 26, WINDOW_WIDTH - 44, 30, 12, THEME.text)
    UI.status.TextWrapped = true
    UI.status.TextYAlignment = Enum.TextYAlignment.Top
end

-- Totals of this session.
do
    local card = makeCard(Body, 10, 70, WINDOW_WIDTH - 20, 82)
    UI.totals = makeText(card, "", 12, 6, WINDOW_WIDTH - 44, 18, 13, THEME.text, true)
    UI.rarity = makeText(card, "", 12, 25, WINDOW_WIDTH - 44, 18, 12, THEME.muted)
    UI.perfect = makeText(card, "", 12, 43, WINDOW_WIDTH - 44, 18, 12, THEME.text)
    UI.last = makeText(card, "", 12, 61, WINDOW_WIDTH - 44, 16, 11, THEME.muted)
end

-- Share of perfect answers.
do
    local card = makeCard(Body, 10, 160, WINDOW_WIDTH - 20, 34)
    makeText(card, "Perfect target", 12, 0, 186, 34, 12, THEME.text)
    local less = makeButton(card, "-", 196, 5, 28, 24, THEME.line, THEME.text)
    local value = makeText(card, "", 226, 0, 42, 34, 14, THEME.gold, true)
    value.TextXAlignment = Enum.TextXAlignment.Center
    local more = makeButton(card, "+", 270, 5, 28, 24, THEME.line, THEME.text)
    local function show() value.Text = math.floor(CONFIG.PERFECT_TARGET * 100 + 0.5) .. "%" end
    local function change(by)
        CONFIG.PERFECT_TARGET = math.clamp(math.floor(CONFIG.PERFECT_TARGET * 100 + 0.5) / 100 + by,
            CONFIG.PERFECT_MIN, CONFIG.PERFECT_MAX)
        Timing.update()
        show()
        Settings.save()
        Log.add("perfect target " .. math.floor(CONFIG.PERFECT_TARGET * 100 + 0.5) .. "%")
    end
    show()
    less.MouseButton1Click:Connect(function() change(-0.01) end)
    more.MouseButton1Click:Connect(function() change(0.01) end)
end

-- Which rock to take next.
do
    local card = makeCard(Body, 10, 202, WINDOW_WIDTH - 20, 34)
    makeText(card, "Pick rocks", 12, 0, 186, 34, 12, THEME.text)
    local switch = makeButton(card, "", 196, 5, 102, 24, THEME.gold, THEME.goldText)
    local function show()
        switch.Text = CONFIG.PICK == "stone1" and "STONE I" or CONFIG.PICK == "best" and "BEST ORE" or "NEAREST"
        switch.BackgroundColor3 = CONFIG.PICK == "nearest" and THEME.green or THEME.gold
    end
    show()
    switch.MouseButton1Click:Connect(function()
        CONFIG.PICK = CONFIG.PICK == "stone1" and "best" or CONFIG.PICK == "best" and "nearest" or "stone1"
        Mine.target = nil
        show()
        Settings.save()
        Log.add("pick " .. CONFIG.PICK)
    end)
end

-- How often to walk back to the Waystone to secure loot.
do
    local card = makeCard(Body, 10, 244, WINDOW_WIDTH - 20, 34)
    makeText(card, "Save at Waystone", 12, 0, 186, 34, 12, THEME.text)
    local switch = makeButton(card, "", 196, 5, 102, 24, THEME.gold, THEME.goldText)
    local function show()
        local every = CONFIG.SAVE_EVERY
        switch.Text = every <= 0 and "OFF" or ("EVERY " .. math.floor(every / 60 + 0.5) .. " MIN")
        switch.BackgroundColor3 = every <= 0 and THEME.line or THEME.green
        switch.TextColor3 = every <= 0 and THEME.text or THEME.goldText
    end
    show()
    switch.MouseButton1Click:Connect(function()
        local choices, nextIndex = CONFIG.SAVE_CHOICES, 1
        for index, value in ipairs(choices) do
            if value == CONFIG.SAVE_EVERY then nextIndex = index % #choices + 1 end
        end
        CONFIG.SAVE_EVERY = choices[nextIndex]
        show()
        Settings.save()
        Log.add("save every " .. CONFIG.SAVE_EVERY .. " s")
    end)
end

-- Dash skill + Space on long straight walks.
do
    local card = makeCard(Body, 10, 286, WINDOW_WIDTH - 20, 34)
    makeText(card, "Dash while walking", 12, 0, 186, 34, 12, THEME.text)
    local switch = makeButton(card, "", 196, 5, 102, 24, THEME.green, THEME.goldText)
    local function show()
        switch.Text = CONFIG.SPRINT and "ON" or "OFF"
        switch.BackgroundColor3 = CONFIG.SPRINT and THEME.green or THEME.line
        switch.TextColor3 = CONFIG.SPRINT and THEME.goldText or THEME.text
    end
    show()
    switch.MouseButton1Click:Connect(function()
        CONFIG.SPRINT = not CONFIG.SPRINT
        show()
        Settings.save()
        Log.add("dash while walking " .. (CONFIG.SPRINT and "on" or "off"))
    end)
end

-- All in One: trips to the statlock bosses (the AFK Farm does them).
if StatLink then
    local card = makeCard(Body, 10, 328, WINDOW_WIDTH - 20, 34)
    makeText(card, "Statlock bosses", 12, 2, 186, 16, 12, THEME.text)
    UI.statInfo = makeText(card, "", 12, 17, 180, 14, 10, THEME.muted)
    UI.statInfo.TextTruncate = Enum.TextTruncate.AtEnd
    local switch = makeButton(card, "", 196, 5, 102, 24, THEME.green, THEME.goldText)
    local function show()
        switch.Text = CONFIG.STATLOCK and "ON" or "OFF"
        switch.BackgroundColor3 = CONFIG.STATLOCK and THEME.green or THEME.line
        switch.TextColor3 = CONFIG.STATLOCK and THEME.goldText or THEME.text
    end
    show()
    switch.MouseButton1Click:Connect(function()
        CONFIG.STATLOCK = not CONFIG.STATLOCK
        show()
        Settings.save()
        Log.add("statlock bosses " .. (CONFIG.STATLOCK and "on" or "off"))
    end)

    -- Outer Port, Sunken (AFK Farm) and Tidegrave, Aurelian (Sea page) on the trips too.
    local risky = makeCard(Body, 10, 370, WINDOW_WIDTH - 20, 34)
    makeText(risky, "Dangerous areas", 12, 2, 186, 16, 12, THEME.text)
    local riskyInfo = makeText(risky, "Outer Port, Sunken, Tidegrave, Aurelian", 12, 17, 180, 14, 10, THEME.muted)
    riskyInfo.TextTruncate = Enum.TextTruncate.AtEnd
    local riskySwitch = makeButton(risky, "", 196, 5, 102, 24, THEME.line, THEME.text)
    local function showRisky()
        riskySwitch.Text = CONFIG.STAT_DANGER and "ON" or "OFF"
        riskySwitch.BackgroundColor3 = CONFIG.STAT_DANGER and THEME.red or THEME.line
        riskySwitch.TextColor3 = THEME.text
    end
    showRisky()
    riskySwitch.MouseButton1Click:Connect(function()
        CONFIG.STAT_DANGER = not CONFIG.STAT_DANGER
        showRisky()
        Settings.save()
        Log.add("statlock dangerous areas " .. (CONFIG.STAT_DANGER and "on" or "off"))
    end)
end

UI.start = makeButton(Body, "Start", 10, 328 + STAT_ROW, WINDOW_WIDTH - 20, 42, THEME.gold, THEME.goldText)
UI.start.MouseButton1Click:Connect(function()
    if running then
        if Hooks.userStop then Hooks.userStop("mine") end
        stopMining()
    else
        startMining()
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
            dragInput = input
            dragStart = input.Position
            startPosition = Main.Position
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

    local minutes = Mine.startedAt and (os.clock() - Mine.startedAt) / 60 or 0
    UI.clock.Text = string.format("%d:%02d", minutes // 60, math.floor(minutes % 60))
    local perHour = minutes >= 1 and Mine.ores / minutes * 60 or 0
    UI.totals.Text = string.format("%d rocks  |  %d ores  |  %.0f / hour", Mine.rocks, Mine.ores, perHour)

    local parts = {}
    for _, rarity in ipairs({ "Legendary", "Epic", "Rare", "Magic", "Common" }) do
        if (Mine.byRarity[rarity] or 0) > 0 then
            table.insert(parts, Mine.byRarity[rarity] .. " " .. rarity)
        end
    end
    if Mine.stone1 > 0 then table.insert(parts, 1, Mine.stone1 .. " Stone I") end
    UI.rarity.Text = #parts > 0 and table.concat(parts, ", ") or "No ore yet"

    local graded = Timing.perf + Timing.good + Timing.miss
    local rate = Timing.rate()
    UI.perfect.Text = rate and string.format("Perfect %.0f%%  (%d perfect, %d good, %d miss)",
        rate * 100, Timing.perf, Timing.good, Timing.miss) or "Perfect: no prompt yet"
    UI.perfect.TextColor3 = (rate and graded >= 30 and rate > 0.96) and THEME.red or THEME.text
    local last = Mine.lastOre and ("Last: " .. Mine.lastOre) or ""
    if CONFIG.SAVE_EVERY > 0 and running then
        local left = math.max(0, CONFIG.SAVE_EVERY - (os.clock() - State.savedAt))
        last = last .. (last ~= "" and "  |  " or "") .. string.format("Save in %d:%02d (%d done)",
            left // 60, math.floor(left % 60), State.saves)
    end
    UI.last.Text = last
    if UI.statInfo then
        local ok, text = pcall(StatLink.status)
        UI.statInfo.Text = CONFIG.STATLOCK and (ok and tostring(text) or "")
            or "Every boss + mini: Gilded Glass, Mossbound, Duskhollow"
    end
end

--==============================================================--
-- START
--==============================================================--

Gui.Destroying:Connect(function()
    stopMining()
    for _, connection in ipairs(UI.connections) do connection:Disconnect() end
    Log.save(true)
end)

Log.add("loaded at " .. place() .. " level " .. level() .. " RpOpen=" .. tostring(Player:GetAttribute("RpOpen"))
    .. " WsReturn=" .. tostring(Player:GetAttribute("WsReturn")) .. " collision=" .. tostring(World.col ~= nil))

task.spawn(function()
    while Gui.Parent do
        local ok, problem = pcall(updateDisplay)
        if not ok and not UI.warned then
            UI.warned = true
            warn("[PE MINE] " .. tostring(problem))
            Log.add("display error: " .. tostring(problem))
        end
        Log.save()
        task.wait(0.2)
    end
end)

Hooks.statDanger = function() return CONFIG.STATLOCK and CONFIG.STAT_DANGER end
print("[Pixel Empire] Auto Mine V1.5 module loaded")

return {
    ores = function() return Mine.ores end,
    statlockOn = function() return CONFIG.STATLOCK end,
    statDanger = function() return CONFIG.STAT_DANGER end,
    start = startMining,
    stop = function() if running then stopMining() end end,
    running = function() return running end,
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

local BondMod = (function()
--==============================================================--
-- PIXEL EMPIRE | AUTO ORE UPGRADE V1.4
-- Bond Forge up to a target, and Retune (Alchemist > Bond). Same requests as
-- the game's own buttons: Store.act("bondForge", { el, tier, lens }) and
-- Store.act("bondRetune", { from, to, all }).
--
--   Tier I  -> II : 10 Bond Stone I  + 5 common cave ore + 10,000 gold
--   Tier II -> III: 10 Bond Stone II + 3 rare + 2 epic element ore + 100,000 gold
--   Retune        : 5 stones I of one element -> 1 stone I of another + 2,000 gold
--   (numbers are read from the game's BondDefs, so a patch is followed)
--
-- FORGE TO A TARGET (V1.3): "Goal III, target 10" = until the bag holds 10
-- stones III of each ticked element, then Auto turns itself off.
-- One try at a time, and stone I is only used when it is really needed:
--   1. target reached            -> nothing is forged
--   2. enough stone II           -> one II -> III try
--   3. too little stone II       -> one I -> II try, then look again
--   4. rare / epic ore or gold for the next III is missing -> wait, stone I is kept
-- "Stone I OFF" = only use the stone II that is already in the bag.
--
-- RETUNE: pick the element ("Into"), press Retune twice. The stone I of every
-- element that is green in the "Use" row is changed, then it stops by itself.
-- Grey in "Use" = that element is kept, never retuned (V1.4).
-- While Auto forge is on, the elements ticked for forging are not touched either.
-- Less than 5 of an element stays as it is.
--
-- Auto is OFF on the first load. If the game refuses a forge step twice, it is
-- left alone for 10 minutes.
--
-- "Keep gold" never spends below that much gold.
-- What happened is saved in bond_log.txt (the executor's workspace folder).
--==============================================================--

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local UIS = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local Player = Players.LocalPlayer
local Client = Player:WaitForChild("PlayerScripts"):WaitForChild("Client")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local Store = require(Client:WaitForChild("Store"))
local BondDefs = require(Shared.Config.BondDefs)

local CONFIG = {
    DELAY = 0.35,            -- seconds between forges
    CHECK = 5,               -- seconds between bag checks while waiting for materials
    BLOCK_FOR = 600,         -- seconds a refused step is left alone
    AUTO = false,            -- forge by itself until the target is reached
    WAIT_RESULT = 3,         -- seconds to wait for the bag to change after a forge
    KEEP_GOLD = 0,
    KEEP_STEP = 100000,
    KEEP_MAX = 5000000,
    GOAL = 3,                -- tier to make: 2 or 3
    TARGET = 10,             -- stones of that tier to hold, per ticked element
    TARGET_MAX = 999,
    USE_STONE1 = true,       -- may stone I be used up? (it is droppable, II/III are bound)
    RETUNE_TO = nil,         -- element key
    RETUNE_FROM = {},        -- [key] = true: this element's stone I may be retuned
    RETUNE_CONFIRM = 5,      -- seconds to press Retune a second time
    LENS = false,            -- use a lens on II -> III (+chance)
    ELEMENTS = {},           -- [key] = true
}

local ELEMENTS = {}
for _, element in ipairs(BondDefs.ELEMENTS or {}) do
    -- The names the Bond page uses: Ember, Frost, Storm, Halo, Night, Root, Gale.
    local word = BondDefs.WORD and BondDefs.WORD[element.key]
    table.insert(ELEMENTS, { key = element.key, name = word and word.en or element.en or element.key })
    CONFIG.ELEMENTS[element.key] = false
    CONFIG.RETUNE_FROM[element.key] = true
end

--==============================================================--
-- LOG AND SETTINGS
--==============================================================--

local Log = { lines = {}, changed = false, savedAt = 0, startedAt = os.clock() }

function Log.describe(value, depth)
    depth = depth or 0
    if type(value) == "string" then return string.format("%q", value) end
    if type(value) ~= "table" then return tostring(value) end
    if depth >= 4 then return "{...}" end
    local parts = {}
    for key, item in pairs(value) do
        if key ~= "th" then table.insert(parts, tostring(key) .. "=" .. Log.describe(item, depth + 1)) end
    end
    table.sort(parts)
    return "{ " .. table.concat(parts, ", ") .. " }"
end

function Log.add(text)
    if #Log.lines >= 3000 then table.remove(Log.lines, 1) end
    table.insert(Log.lines, string.format("[%8.1f] %s", os.clock() - Log.startedAt, text))
    Log.changed = true
end

function Log.save(now)
    if not Log.changed or (not now and os.clock() - Log.savedAt < 10) then return end
    Log.changed, Log.savedAt = false, os.clock()
    pcall(writefile, "bond_log.txt", table.concat(Log.lines, "\n"))
end

local Settings = { file = "pe_bond_" .. Player.UserId .. ".json" }

function Settings.load()
    pcall(function()
        if not isfile(Settings.file) then return end
        local saved = HttpService:JSONDecode(readfile(Settings.file))
        if type(saved.lens) == "boolean" then CONFIG.LENS = saved.lens end
        if type(saved.retuneFrom) == "table" then
            for _, element in ipairs(ELEMENTS) do
                CONFIG.RETUNE_FROM[element.key] = saved.retuneFrom[element.key] ~= false
            end
        end
        if tonumber(saved.keepGold) then CONFIG.KEEP_GOLD = math.clamp(tonumber(saved.keepGold), 0, CONFIG.KEEP_MAX) end
        -- Before V1.3 there was no target and every element was ticked: choose again once.
        if saved.v ~= 3 then return end
        if type(saved.auto) == "boolean" then CONFIG.AUTO = saved.auto end
        if type(saved.useStone1) == "boolean" then CONFIG.USE_STONE1 = saved.useStone1 end
        if saved.goal == 2 or saved.goal == 3 then CONFIG.GOAL = saved.goal end
        if tonumber(saved.target) then
            CONFIG.TARGET = math.clamp(math.floor(tonumber(saved.target)), 1, CONFIG.TARGET_MAX)
        end
        for _, element in ipairs(ELEMENTS) do
            if type(saved.elements) == "table" then
                CONFIG.ELEMENTS[element.key] = saved.elements[element.key] == true
            end
            if saved.retuneTo == element.key then CONFIG.RETUNE_TO = element.key end
        end
    end)
end

function Settings.save()
    pcall(function()
        writefile(Settings.file, HttpService:JSONEncode({
            v = 3, goal = CONFIG.GOAL, target = CONFIG.TARGET, useStone1 = CONFIG.USE_STONE1,
            lens = CONFIG.LENS, auto = CONFIG.AUTO, retuneTo = CONFIG.RETUNE_TO,
            keepGold = CONFIG.KEEP_GOLD, elements = CONFIG.ELEMENTS, retuneFrom = CONFIG.RETUNE_FROM,
        }))
    end)
end

Settings.load()

--==============================================================--
-- FORGE
--==============================================================--

local State = {
    running = false, session = 0,
    stage = "Off", status = "Tick the elements, set the target, press Auto.",
    asking = false,          -- a forge request is on its way
    tries = 0, wins = 0, fails = 0, gold = 0, made = {},
    blocked = {},            -- [tier .. el] = os.clock() until which it is left alone
    refused = {},            -- [tier .. el] = refusals in a row
}

local function setStatus(stage, text)
    if State.stage ~= stage or State.status ~= text then Log.add(stage .. ": " .. text) end
    State.stage, State.status = stage, text
end

local function mats()
    return Store.data and Store.data.mats or {}
end

local function have(id)
    return math.floor(tonumber(mats()[id]) or 0)
end

local function gold()
    return math.floor(tonumber(Store.data and Store.data.gold) or 0)
end

local function commonTotal()
    local total = 0
    for _, id in ipairs(BondDefs.COMMON or {}) do total = total + have(id) end
    return total
end

local function lensTotal()
    local total = 0
    for _, id in ipairs(BondDefs.LENS_IDS or { BondDefs.LENS }) do total = total + have(id) end
    return total
end

local function heat(tier, el)
    local list = Store.data and Store.data.bondHeat
    local value = type(list) == "table" and tonumber(list[BondDefs.heatKey(tier, el)]) or 0
    return math.clamp(math.floor(value or 0), 0, BondDefs.heatMax(tier))
end

local function useLens(tier)
    return CONFIG.LENS and tier == 2 and lensTotal() > 0
end

local function chance(tier, el)
    local ok, value = pcall(BondDefs.chance, tier, heat(tier, el), useLens(tier))
    return ok and tonumber(value) or 0
end

-- Can this step be forged now? Returns true, or false and what is missing.
-- withoutStones: only look at the ore and the gold.
local function canForge(tier, el, withoutStones)
    local cost = BondDefs.FORGE[tier]
    if not cost then return false, "no recipe" end
    if not withoutStones and have(BondDefs.stone(tier, el)) < cost.n then
        return false, "stone " .. BondDefs.ROMAN[tier]
    end
    if tier == 1 then
        if commonTotal() < (cost.common or 0) then return false, "common ore" end
    else
        if have(BondDefs.rare(el)) < (cost.rare or 0) then return false, "rare ore" end
        if have(BondDefs.epic(el)) < (cost.epic or 0) then return false, "epic ore" end
    end
    if gold() - (cost.gold or 0) < CONFIG.KEEP_GOLD then return false, "gold" end
    return true
end

local function goalDone(el)
    return have(BondDefs.stone(CONFIG.GOAL, el)) >= CONFIG.TARGET
end

-- The one step this element needs now: its tier, or nil and what is missing.
local function stepFor(el)
    if CONFIG.GOAL == 3 then
        -- No ore or gold for a tier III try: do not use up stone I for nothing.
        local ready, why = canForge(2, el, true)
        if not ready then return nil, why end
        if canForge(2, el) then return 2 end
    end
    if not CONFIG.USE_STONE1 then
        return nil, CONFIG.GOAL == 3 and "stone II (Stone I is off)" or "Stone I is off"
    end
    local ready, why = canForge(1, el)
    if ready then return 1 end
    return nil, why
end

-- The next step to forge, one element after the other in the game's order.
-- Returns tier, element; or nil, nil, what is missing, ticked, reached.
local function nextForge()
    local missing, ticked, reached = {}, 0, 0
    for _, element in ipairs(ELEMENTS) do
        if CONFIG.ELEMENTS[element.key] then
            ticked = ticked + 1
            if goalDone(element.key) then
                reached = reached + 1
            else
                local tier, why = stepFor(element.key)
                if tier then
                    local key = tier .. element.key
                    if not State.blocked[key] or os.clock() >= State.blocked[key] then
                        State.blocked[key] = nil
                        return tier, element
                    end
                    why = "refused by the game"
                end
                table.insert(missing, element.name .. ": " .. why)
            end
        end
    end
    return nil, nil, missing, ticked, reached
end

local function stoneName(tier, el)
    local ok, name = pcall(BondDefs.stoneName, "en", tier, el)
    return ok and name or BondDefs.stone(tier, el)
end

local function forgeOnce(tier, element)
    local el = element.key
    local stone = BondDefs.stone(tier, el)
    local before = have(stone)
    local cost = BondDefs.FORGE[tier]
    local lens = useLens(tier)
    local odds = chance(tier, el)
    setStatus("Forging", string.format("%s -> %s  (%d%%)", stoneName(tier, el), stoneName(cost.to, el),
        math.floor(odds * 100 + 0.5)))

    local goalStone = BondDefs.stone(cost.to, el)
    local goalBefore = have(goalStone)
    State.asking = true
    local ok, accepted, answer = pcall(Store.act, "bondForge", { el = el, tier = tier, lens = lens })
    State.asking = false
    if not ok then
        Log.add("bondForge error: " .. tostring(accepted))
        return false, "Error: " .. tostring(accepted)
    end
    if not accepted then
        Log.add("bondForge refused " .. tier .. el .. ": " .. Log.describe(answer))
        -- Once may be "too fast": wait and try again. Twice: leave it alone for a while.
        local key = tier .. el
        State.refused[key] = (State.refused[key] or 0) + 1
        if State.refused[key] >= 2 then
            State.refused[key] = nil
            State.blocked[key] = os.clock() + CONFIG.BLOCK_FOR
            Log.add("left alone for " .. CONFIG.BLOCK_FOR .. "s: tier " .. tier .. " " .. el)
        end
        task.wait(2)
        return true
    end

    State.refused[tier .. el] = nil
    State.tries = State.tries + 1
    State.gold = State.gold + (cost.gold or 0)
    local won = not (type(answer) == "table" and answer.win == false)
    if won then
        State.wins = State.wins + 1
        local made = stoneName(cost.to, el)
        State.made[made] = (State.made[made] or 0) + 1
    else
        State.fails = State.fails + 1
    end
    Log.add(string.format("forge %s tier %d lens %s chance %d%%: %s", el, tier, tostring(lens),
        math.floor(odds * 100 + 0.5), won and "WIN" or "fail"))

    -- Wait for the bag to show the result: an old count would forge past the target.
    local function shown()
        return have(stone) ~= before and (not won or have(goalStone) > goalBefore)
    end
    local waitUntil = os.clock() + CONFIG.WAIT_RESULT
    while os.clock() < waitUntil and not shown() do task.wait(0.05) end
    if not shown() then return false, "The bag has not shown the last forge yet." end
    return true
end

local function stopRun(stage, text)
    State.running = false
    State.session = State.session + 1
    setStatus(stage, text)
end

-- Retune: defined before the forge loop, which waits while it works.
local Retune = { running = false, armedUntil = 0, text = "", made = 0 }

-- Which stones I would be changed: list of { key, name, times }, total times.
function Retune.plan()
    local list, total = {}, 0
    local need = BondDefs.RETUNE.n
    for _, element in ipairs(ELEMENTS) do
        local forForge = State.running and CONFIG.ELEMENTS[element.key]
        if element.key ~= CONFIG.RETUNE_TO and not forForge and CONFIG.RETUNE_FROM[element.key] then
            local times = math.floor(have(BondDefs.stone(1, element.key)) / need)
            if times > 0 then
                table.insert(list, { key = element.key, name = element.name, times = times })
                total = total + times
            end
        end
    end
    return list, total
end

-- Changes the stones of one element. Returns false and why when everything must stop.
function Retune.element(from, to)
    local rule = BondDefs.RETUNE
    local stone = BondDefs.stone(1, from.key)
    local refused = 0
    while Retune.running do
        if State.running and CONFIG.ELEMENTS[from.key] then return true end
        if not CONFIG.RETUNE_FROM[from.key] then return true end
        local before = have(stone)
        local times = math.min(math.floor(before / rule.n), rule.batch or 1)
        if times < 1 then return true end
        local spare = gold() - CONFIG.KEEP_GOLD
        if spare < rule.gold then return false, "Stopped: not enough gold." end
        -- "All" lets the game decide the amount: only when the gold is there for all of it.
        local all = times > 1 and spare >= times * rule.gold
        Retune.text = string.format("%s -> %s, %d left", from.name, to.name, before)

        local ok, accepted, answer = pcall(Store.act, "bondRetune", { from = from.key, to = to.key, all = all })
        if not ok then
            Log.add("bondRetune error: " .. tostring(accepted))
            return false, "Error: " .. tostring(accepted)
        end
        if accepted then
            refused = 0
            local waitUntil = os.clock() + CONFIG.WAIT_RESULT
            while os.clock() < waitUntil and have(stone) >= before do task.wait(0.05) end
            local used = before - have(stone)
            Log.add(string.format("retune %s -> %s all %s: %d stones used", from.key, to.key, tostring(all), used))
            if used <= 0 then return false, "Stopped: the bag did not change." end
            Retune.made = Retune.made + math.floor(used / rule.n)
            task.wait(CONFIG.DELAY)
        else
            Log.add("bondRetune refused " .. from.key .. " -> " .. to.key .. ": " .. Log.describe(answer))
            refused = refused + 1
            if refused >= 2 then
                return false, "Refused: " .. (type(answer) == "string" and answer or "see bond_log.txt")
            end
            task.wait(2)
        end
    end
    return true
end

function Retune.start()
    if Retune.running then return end
    local to
    for _, element in ipairs(ELEMENTS) do
        if element.key == CONFIG.RETUNE_TO then to = element end
    end
    if not to then return end
    Retune.running, Retune.made = true, 0
    Retune.text = "Starting..."
    task.spawn(function()
        local ok, problem = pcall(function()
            while State.asking do task.wait(0.05) end
            for _, from in ipairs((Retune.plan())) do
                if not Retune.running then break end
                local fine, why = Retune.element(from, to)
                if not fine then return why end
            end
            return nil
        end)
        local stopped = not Retune.running
        Retune.running = false
        Retune.text = string.format("%s  Made %d %s I.", problem and tostring(problem)
            or (stopped and "Stopped." or "Done."), Retune.made, to.name)
        Log.add("retune: " .. Retune.text .. (ok and "" or " (script error)"))
    end)
end

local function startRun()
    if State.running then return end
    State.running = true
    State.session = State.session + 1
    State.blocked, State.refused = {}, {}
    local mySession = State.session
    local function active() return State.running and State.session == mySession end
    Log.add(string.format("auto on: goal tier %d target %d stone1 %s lens %s keep gold %d", CONFIG.GOAL,
        CONFIG.TARGET, tostring(CONFIG.USE_STONE1), tostring(CONFIG.LENS), CONFIG.KEEP_GOLD))

    task.spawn(function()
        while active() do
            -- Only the bag is read here; the game is asked only when a step is possible.
            local tier, element, missing, ticked, reached
            local loaded = Store.data and Store.data.mats
            if loaded and not Retune.running then tier, element, missing, ticked, reached = nextForge() end
            if tier then
                local ok, problem = forgeOnce(tier, element)
                if not active() then break end
                if not ok then
                    -- An error (not a refusal): wait a little and look again.
                    setStatus("Waiting", tostring(problem))
                    task.wait(CONFIG.CHECK * 2)
                else
                    task.wait(CONFIG.DELAY)
                end
            elseif ticked and ticked > 0 and reached == ticked then
                -- Off for good: stones used up later must not start a new round by themselves.
                CONFIG.AUTO = false
                Settings.save()
                stopRun("Target reached", string.format("%d stone %s of every ticked element. Auto is off.",
                    CONFIG.TARGET, BondDefs.ROMAN[CONFIG.GOAL]))
            else
                if Retune.running then
                    setStatus("Waiting", "Retune first, then forging goes on.")
                elseif not loaded then
                    setStatus("Waiting", "The bag is not loaded yet.")
                elseif ticked == 0 then
                    setStatus("Waiting", "Tick the elements you want to forge.")
                else
                    setStatus("Waiting for materials", "Short of " .. table.concat(missing, ", "))
                end
                local waitUntil = os.clock() + (Retune.running and 0.5 or CONFIG.CHECK)
                while os.clock() < waitUntil and active() do task.wait(0.25) end
            end
        end
    end)
end

--==============================================================--
-- WINDOW
--==============================================================--

pcall(function()
    local old = CoreGui:FindFirstChild("PE_Bond")
    if old then old:Destroy() end
end)

local UI = { connections = {}, minimized = false, rows = {} }

local ROW = 24
local WINDOW_WIDTH = 330
local HEADER_HEIGHT = 40
local ELEMENT_CARD = 22 + #ELEMENTS * ROW + 6
local WINDOW_HEIGHT = HEADER_HEIGHT + 62 + 8 + ELEMENT_CARD + 8 + 34 + 8 + 34 + 8 + 34 + 8 + 124 + 8 + 44 + 8 + 42 + 10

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

local function paintToggle(button, on, onText, offText)
    button.Text = on and onText or offText
    button.BackgroundColor3 = on and THEME.green or THEME.line
    button.TextColor3 = on and THEME.goldText or THEME.text
end

local Gui = make("ScreenGui", CoreGui, { Name = "PE_Bond", ResetOnSpawn = false, DisplayOrder = 998 })

local Main = make("Frame", Gui, {
    AnchorPoint = Vector2.new(0, 0.5),
    Position = UDim2.new(0, 16, 0.5, 0),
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
makeText(Header, "Auto Ore Upgrade", 30, 0, 200, HEADER_HEIGHT, 15, THEME.text, true)
UI.minimize = makeButton(Header, "-", WINDOW_WIDTH - 72, 7, 28, 26, THEME.card, THEME.muted)
UI.close = makeButton(Header, "X", WINDOW_WIDTH - 38, 7, 28, 26, THEME.card, THEME.muted)

local Body = make("Frame", Main, {
    Position = UDim2.fromOffset(0, HEADER_HEIGHT),
    Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT - HEADER_HEIGHT),
    BackgroundTransparency = 1,
})

local y = 0

-- What the script is doing right now.
do
    local card = makeCard(Body, 10, y, WINDOW_WIDTH - 20, 62)
    UI.stage = makeText(card, "", 12, 7, WINDOW_WIDTH - 44, 18, 14, THEME.gold, true)
    UI.status = makeText(card, "", 12, 26, WINDOW_WIDTH - 44, 30, 12, THEME.text)
    UI.status.TextWrapped = true
    UI.status.TextYAlignment = Enum.TextYAlignment.Top
    y = y + 62 + 8
end

-- One row per element: tick, stones I / II / III, chance of each step.
do
    local card = makeCard(Body, 10, y, WINDOW_WIDTH - 20, ELEMENT_CARD)
    makeText(card, "Element", 12, 3, 90, 18, 11, THEME.muted, true)
    makeText(card, "I   /   II   /   III", 100, 3, 110, 18, 11, THEME.muted, true)
    makeText(card, "chance", 222, 3, 80, 18, 11, THEME.muted, true)
    for index, element in ipairs(ELEMENTS) do
        local rowY = 22 + (index - 1) * ROW
        local tick = makeButton(card, "", 8, rowY + 2, 84, ROW - 4, THEME.line, THEME.text)
        tick.TextSize = 11
        local counts = makeText(card, "", 100, rowY, 116, ROW, 12, THEME.text)
        local odds = makeText(card, "", 222, rowY, 84, ROW, 11, THEME.muted)
        local function show()
            paintToggle(tick, CONFIG.ELEMENTS[element.key], element.name, element.name)
        end
        show()
        tick.MouseButton1Click:Connect(function()
            CONFIG.ELEMENTS[element.key] = not CONFIG.ELEMENTS[element.key]
            show()
            Settings.save()
        end)
        UI.rows[element.key] = { counts = counts, odds = odds }
    end
    y = y + ELEMENT_CARD + 8
end

-- The tier to make, may stone I be used, and the lens.
do
    local card = makeCard(Body, 10, y, WINDOW_WIDTH - 20, 34)
    local width = math.floor((WINDOW_WIDTH - 20 - 16 - 12) / 3)
    local one = makeButton(card, "", 8, 5, width, 24, THEME.line, THEME.text)
    local two = makeButton(card, "", 8 + width + 6, 5, width, 24, THEME.line, THEME.text)
    local lens = makeButton(card, "", 8 + (width + 6) * 2, 5, width, 24, THEME.line, THEME.text)
    for _, button in ipairs({ one, two, lens }) do button.TextSize = 11 end
    local function show()
        paintToggle(one, true, "Goal: " .. BondDefs.ROMAN[CONFIG.GOAL], "")
        paintToggle(two, CONFIG.USE_STONE1, "Stone I ON", "Stone I OFF")
        paintToggle(lens, CONFIG.LENS, "Lens ON", "Lens OFF")
    end
    show()
    one.MouseButton1Click:Connect(function() CONFIG.GOAL = CONFIG.GOAL == 3 and 2 or 3; show(); Settings.save() end)
    two.MouseButton1Click:Connect(function() CONFIG.USE_STONE1 = not CONFIG.USE_STONE1; show(); Settings.save() end)
    lens.MouseButton1Click:Connect(function() CONFIG.LENS = not CONFIG.LENS; show(); Settings.save() end)
    y = y + 34 + 8
end

-- How many stones of the goal tier to hold, per ticked element.
do
    local card = makeCard(Body, 10, y, WINDOW_WIDTH - 20, 34)
    makeText(card, "Target per element", 12, 0, 150, 34, 12, THEME.text)
    local less = makeButton(card, "-", 166, 5, 28, 24, THEME.line, THEME.text)
    local box = make("TextBox", card, {
        Position = UDim2.fromOffset(200, 5),
        Size = UDim2.fromOffset(64, 24),
        BackgroundColor3 = THEME.window,
        BorderSizePixel = 0,
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        TextColor3 = THEME.gold,
        ClearTextOnFocus = false,
        Text = tostring(CONFIG.TARGET),
    })
    round(box, 6)
    local more = makeButton(card, "+", 270, 5, 28, 24, THEME.line, THEME.text)
    local function set(value)
        -- Not a number: the old target stays.
        if value and value == value then
            CONFIG.TARGET = math.floor(math.clamp(value, 1, CONFIG.TARGET_MAX))
            Settings.save()
        end
        box.Text = tostring(CONFIG.TARGET)
    end
    less.MouseButton1Click:Connect(function() set(CONFIG.TARGET - 1) end)
    more.MouseButton1Click:Connect(function() set(CONFIG.TARGET + 1) end)
    box.FocusLost:Connect(function() set(tonumber(box.Text)) end)
    y = y + 34 + 8
end

-- Gold that is never spent.
do
    local card = makeCard(Body, 10, y, WINDOW_WIDTH - 20, 34)
    makeText(card, "Keep gold", 12, 0, 150, 34, 12, THEME.text)
    local less = makeButton(card, "-", 166, 5, 28, 24, THEME.line, THEME.text)
    local value = makeText(card, "", 196, 0, 72, 34, 13, THEME.gold, true)
    value.TextXAlignment = Enum.TextXAlignment.Center
    local more = makeButton(card, "+", 270, 5, 28, 24, THEME.line, THEME.text)
    local function show()
        local keep = CONFIG.KEEP_GOLD
        value.Text = keep >= 1000000 and string.format("%.1fM", keep / 1000000)
            or (keep > 0 and string.format("%dk", keep // 1000) or "0")
    end
    local function change(by)
        CONFIG.KEEP_GOLD = math.clamp(CONFIG.KEEP_GOLD + by, 0, CONFIG.KEEP_MAX)
        show()
        Settings.save()
    end
    show()
    less.MouseButton1Click:Connect(function() change(-CONFIG.KEEP_STEP) end)
    more.MouseButton1Click:Connect(function() change(CONFIG.KEEP_STEP) end)
    y = y + 34 + 8
end

-- Retune: "Into" = the element to make, "Use" = the elements that may be turned into it.
do
    local card = makeCard(Body, 10, y, WINDOW_WIDTH - 20, 124)
    UI.retuneInfo = makeText(card, "", 12, 4, WINDOW_WIDTH - 44, 18, 11, THEME.muted)
    local gap, label = 3, 34
    local width = math.floor((WINDOW_WIDTH - 20 - 16 - label - gap * (#ELEMENTS - 1)) / #ELEMENTS)
    makeText(card, "Into", 8, 26, label, 24, 11, THEME.muted, true)
    makeText(card, "Use", 8, 54, label, 24, 11, THEME.muted, true)
    local buttons, uses = {}, {}
    local function show()
        for key, button in pairs(buttons) do
            local on = CONFIG.RETUNE_TO == key
            button.BackgroundColor3 = on and THEME.green or THEME.line
            button.TextColor3 = on and THEME.goldText or THEME.text
        end
        -- Green = retuned, grey = kept. The "Into" element is never used.
        for key, button in pairs(uses) do
            local into = CONFIG.RETUNE_TO == key
            local on = CONFIG.RETUNE_FROM[key] and not into
            button.BackgroundColor3 = on and THEME.green or THEME.line
            button.TextColor3 = on and THEME.goldText or (into and THEME.muted or THEME.text)
            button.Text = into and "-" or button:GetAttribute("name")
        end
    end
    UI.showRetune = show
    for index, element in ipairs(ELEMENTS) do
        local x = 8 + label + (index - 1) * (width + gap)
        local button = makeButton(card, element.name, x, 26, width, 24, THEME.line, THEME.text)
        button.TextSize = 9
        buttons[element.key] = button
        button.MouseButton1Click:Connect(function()
            if Retune.running then return end
            CONFIG.RETUNE_TO = element.key
            Retune.armedUntil, Retune.text = 0, ""
            show()
            Settings.save()
        end)
        local use = makeButton(card, element.name, x, 54, width, 24, THEME.line, THEME.text)
        use.TextSize = 9
        use:SetAttribute("name", element.name)
        uses[element.key] = use
        use.MouseButton1Click:Connect(function()
            if CONFIG.RETUNE_TO == element.key then return end
            CONFIG.RETUNE_FROM[element.key] = not CONFIG.RETUNE_FROM[element.key]
            Retune.armedUntil = 0
            show()
            Settings.save()
        end)
    end
    show()
    UI.retune = makeButton(card, "Retune", 8, 86, WINDOW_WIDTH - 36, 30, THEME.gold, THEME.goldText)
    UI.retune.TextSize = 12
    UI.retune.MouseButton1Click:Connect(function()
        if Retune.running then
            Retune.running = false
            return
        end
        local _, total = Retune.plan()
        if not CONFIG.RETUNE_TO or total == 0 then return end
        if os.clock() < Retune.armedUntil then
            Retune.armedUntil = 0
            Retune.start()
        else
            -- It cannot be undone (5 stones become 1): ask for a second press.
            Retune.armedUntil = os.clock() + CONFIG.RETUNE_CONFIRM
        end
    end)
    y = y + 124 + 8
end

-- Totals of this session.
do
    local card = makeCard(Body, 10, y, WINDOW_WIDTH - 20, 44)
    UI.totals = makeText(card, "", 12, 4, WINDOW_WIDTH - 44, 18, 13, THEME.text, true)
    UI.made = makeText(card, "", 12, 22, WINDOW_WIDTH - 44, 18, 11, THEME.muted)
    y = y + 44 + 8
end

UI.start = makeButton(Body, "Auto: OFF", 10, y, WINDOW_WIDTH - 20, 42, THEME.gold, THEME.goldText)
UI.start.MouseButton1Click:Connect(function()
    if State.running then
        CONFIG.AUTO = false
        Settings.save()
        stopRun("Off", "Auto is off. Press Auto to turn it on.")
    else
        CONFIG.AUTO = true
        Settings.save()
        startRun()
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
            dragInput = input
            dragStart = input.Position
            startPosition = Main.Position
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

local function short(number)
    if number >= 1000000 then return string.format("%.1fM", number / 1000000) end
    if number >= 1000 then return string.format("%dk", number // 1000) end
    return tostring(number)
end

local function updateDisplay()
    UI.light.BackgroundColor3 = State.running and THEME.green or THEME.muted
    UI.stage.Text = State.stage
    UI.status.Text = State.status
    UI.start.Text = State.running and "Auto: ON  (press to stop)" or "Auto: OFF  (press to start)"
    UI.start.BackgroundColor3 = State.running and THEME.red or THEME.gold
    UI.start.TextColor3 = State.running and THEME.text or THEME.goldText

    for _, element in ipairs(ELEMENTS) do
        local row, el = UI.rows[element.key], element.key
        row.counts.Text = string.format("%d  /  %d  /  %d", have(BondDefs.stone(1, el)),
            have(BondDefs.stone(2, el)), have(BondDefs.stone(3, el)))
        row.counts.TextColor3 = CONFIG.ELEMENTS[el] and goalDone(el) and THEME.green or THEME.text
        row.odds.Text = string.format("%d%%  %d%%", math.floor(chance(1, el) * 100 + 0.5),
            math.floor(chance(2, el) * 100 + 0.5))
        row.odds.TextColor3 = stepFor(el) and THEME.green or THEME.muted
    end

    local _, total = Retune.plan()
    local rule = BondDefs.RETUNE
    local target = CONFIG.RETUNE_TO and BondDefs.WORD[CONFIG.RETUNE_TO].en
    UI.retuneInfo.Text = Retune.text ~= "" and Retune.text
        or string.format("Use: green = retuned, grey = kept. %d -> 1, %s gold", rule.n, short(rule.gold))
    local ready = target ~= nil and total > 0
    if Retune.running then
        UI.retune.Text = "Retuning...  (press to stop)"
    elseif not target then
        UI.retune.Text = "Pick the element you want"
    elseif total == 0 then
        UI.retune.Text = "Nothing to retune (tick Use, 5+ stone I)"
    elseif os.clock() < Retune.armedUntil then
        UI.retune.Text = string.format("Sure? %d stones -> %d %s  (press again)", total * rule.n, total, target)
    else
        UI.retune.Text = string.format("Retune to %s  (%d -> %d)", target, total * rule.n, total)
    end
    local red = Retune.running or (ready and os.clock() < Retune.armedUntil)
    UI.retune.BackgroundColor3 = red and THEME.red or (ready and THEME.gold or THEME.line)
    UI.retune.TextColor3 = (red or not ready) and THEME.text or THEME.goldText

    UI.totals.Text = string.format("%d tries  |  %d win  |  %d fail  |  %s gold", State.tries, State.wins,
        State.fails, short(State.gold))
    local parts = {}
    for name, count in pairs(State.made) do table.insert(parts, count .. " " .. name) end
    table.sort(parts)
    UI.made.Text = #parts > 0 and ("Made: " .. table.concat(parts, ", "))
        or string.format("Gold %s  |  common ore %d  |  lens %d", short(gold()), commonTotal(), lensTotal())
end

--==============================================================--
-- START
--==============================================================--

Gui.Destroying:Connect(function()
    if State.running then stopRun("Stopped", "Window closed.") end
    Retune.running = false
    for _, connection in ipairs(UI.connections) do connection:Disconnect() end
    Log.save(true)
end)

Log.add("loaded, gold " .. gold() .. " common ore " .. commonTotal())

if CONFIG.AUTO then task.defer(startRun) end

task.spawn(function()
    while Gui.Parent do
        local ok, problem = pcall(updateDisplay)
        if not ok and not UI.warned then
            UI.warned = true
            warn("[PE BOND] " .. tostring(problem))
            Log.add("display error: " .. tostring(problem))
        end
        Log.save()
        task.wait(0.3)
    end
end)

print("[Pixel Empire] Auto Ore Upgrade V1.4 module loaded")

return {
    running = function() return State.running or Retune.running end,
    start = startRun,
    stop = function()
        Retune.running = false
        if State.running then stopRun("Off", "Stopped from Home (auto stays on for the next load).") end
    end,
    gui = Gui,
    main = Main,
    hide = { UI.minimize, UI.close },
}
end)()

local ExtraMods = { afk = AfkMod, sea = SeaMod, mine = MineMod, reforge = ReforgeMod, passive = PassiveMod, bond = BondMod }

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
    resume = nil,              -- "director" / "raid" / "tower" / "afk" / "sea" / "mine": what to start after a reload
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
            or ((resume == "afk" or resume == "sea" or resume == "mine") and ExtraMods[resume]) then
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

local MOVERS = { raid = RaidMod, tower = TowerMod, afk = ExtraMods.afk, sea = ExtraMods.sea, mine = ExtraMods.mine }
local MOVER_NAMES = { raid = "Raid", tower = "Tower", afk = "AFK Farm", sea = "Sea bosses", mine = "Mining" }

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
    D.seaHome = nil
    if name == "sea" and D.seaTrip then
        D.seaTrip = nil
        setResume(nil)
    end
    if name == nil or D.resume == name then setResume(nil) end
end

-- A script that walks is starting: every other one that walks stops. Started by
-- hand (not by the Director) while the Director is on: the Director stops too.
Hooks.claim = function(name)
    if not Hooks.fromDirector then D.tripStopped = true; D.seaHome = nil end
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
    if ExtraMods.sea then
        pcall(function() bump("seaKills", ExtraMods.sea.kills()) end)
        pcall(function() bump("wyrm", ExtraMods.sea.wyrm()) end)
        pcall(function() bump("seaOres", ExtraMods.sea.ores()) end)
    end
    if ExtraMods.mine then pcall(function() bump("mineOres", ExtraMods.mine.ores()) end) end
    for _, module in pairs(MOVERS) do
        if isRunning(module) then
            D.busyTime = D.busyTime + dt
            break
        end
    end
end

-- A kill on the sea maps (Sea page). The Crimson Devil-Ray Wyrm goes to the
-- SPECIAL Discord channel, like special raid loot.
Hooks.seaKill = function(kind, name, zone)
    if kind ~= "wyrm" then return end
    local who = "?"
    pcall(function() who = RaidMod.who() end)
    local sent = false
    pcall(function()
        sent = RaidMod.notify("SPECIAL", {
            author = { name = who },
            title = "Wyrm defeated: " .. tostring(name),
            description = string.format("Tialis' ritual boss on %s. Loot is on the ground at the arena.", tostring(zone)),
            color = 0xD95663,
        })
    end)
    log("Wyrm defeated" .. (sent and ", sent to Discord" or ""))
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
    if isRunning(ExtraMods.sea) then table.insert(parts, D.seaTrip and "AFK Farm: sea trip" or "Sea bosses") end
    if isRunning(ExtraMods.mine) then table.insert(parts, "Mining") end
    if isRunning(ExtraMods.passive) then table.insert(parts, "Filling the tree") end
    if isRunning(ExtraMods.reforge) then table.insert(parts, "Reforging") end
    if isRunning(ExtraMods.bond) then table.insert(parts, "Upgrading ore") end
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
    elseif what == "sea" and ExtraMods.sea then
        ExtraMods.sea.start()
    elseif what == "mine" and ExtraMods.mine then
        ExtraMods.mine.start()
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
    pcall(function() Web.Monsters = require(Shared.Config.Monsters) end)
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

-- Pets, one entry per kind: { d = def, n = name, c = count, lk = locked, lv = best level, st = best stars }.
function Web.petList(data)
    local byDef, list = {}, {}
    for _, pet in pairs(type(data.pets) == "table" and data.pets or {}) do
        if type(pet) == "table" and pet.def ~= nil then
            local def = tostring(pet.def)
            local entry = byDef[def]
            if not entry then
                local name
                pcall(function() name = englishName(Web.Monsters[pet.def].name) end)
                entry = { d = def, n = name or def, c = 0, lk = 0, lv = 0, st = 0 }
                byDef[def] = entry
                table.insert(list, entry)
            end
            entry.c = entry.c + 1
            if pet.lock then entry.lk = entry.lk + 1 end
            entry.lv = math.max(entry.lv, tonumber(pet.lv) or 0)
            entry.st = math.max(entry.st, tonumber(pet.stars) or 0)
        end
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
        sea = isRunning(ExtraMods.sea),
        seaTrip = D.seaTrip == true,
        mine = isRunning(ExtraMods.mine),
    }
    D.paused, D.tripStopped = "Salvaging", false
    pcall(RaidMod.stop, "Salvaging at the Blacksmith.")
    pcall(TowerMod.stop, "Salvaging at the Blacksmith.")
    if ExtraMods.afk then pcall(ExtraMods.afk.stop) end
    if ExtraMods.sea then pcall(ExtraMods.sea.stop) end
    if ExtraMods.mine then pcall(ExtraMods.mine.stop) end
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
        elseif was.sea then
            pcall(ExtraMods.sea.start, was.seaTrip)
            D.seaTrip = was.seaTrip or nil
        elseif was.mine then
            pcall(ExtraMods.mine.start)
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
    body.pets = Web.petList(data)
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

--==============================================================--
-- AFK FARM + SEA BOSSES (All in One)
-- While the AFK Farm stands at its spot, the sea page is asked whether a trip
-- is worth it (a sea boss up or about to come, or Tialis' ritual ready). Then
-- the sea page runs until it says it is done, and the AFK Farm starts again.
-- Switch "Tidegrave + Aurelian bosses" on the AFK page (the same as "While AFK
-- Farm runs" on the Sea page); only with Auto boss ON or PORT.
--==============================================================--

local function seaLinkStep()
    local sea, afk = ExtraMods.sea, ExtraMods.afk
    -- The AFK Farm reads the boss timers at Leefaan: the sea page gets them too.
    Hooks.timerRows = sea and sea.timerRows or nil
    if not sea or not afk or D.on then
        D.seaTrip = nil
        return
    end
    if D.seaTrip then
        if not isRunning(sea) then
            D.seaTrip = nil -- stopped by you, or another script started
            log("sea trip ended")
            return
        end
        local ok, done = pcall(sea.tripDone)
        if ok and done then
            D.seaTrip, D.seaTripEnd = nil, os.clock()
            log("sea trip done, back to the AFK Farm")
            Hooks.fromDirector = true
            pcall(afk.start)
            Hooks.fromDirector = false
        end
        return
    end
    local ok, on = pcall(sea.linkOn)
    -- The Sea page on its own, only waiting for a timer that is still far: run the
    -- AFK Farm meanwhile (EXP). A trip brings it back before the boss comes.
    if ok and on and isRunning(sea) and not isRunning(afk) then
        local asked, idle = pcall(sea.idle)
        if asked and idle then
            log("sea: no boss soon, AFK Farm meanwhile")
            Hooks.fromDirector = true
            pcall(sea.stop)
            pcall(afk.start)
            Hooks.fromDirector = false
            D.seaHome = true
            D.seaTripEnd = os.clock()
        end
        return
    end
    if not (ok and on) or not isRunning(afk) or os.clock() - (D.seaTripEnd or -math.huge) < 20 then return end
    local free, busy = pcall(afk.busy)
    if free and busy then return end
    local allowed, ok2 = pcall(afk.seaOk)
    -- Auto boss OFF or EASY: no trips, unless the Sea page itself handed over to the AFK Farm.
    if allowed and ok2 == false and not D.seaHome then return end
    local asked, want, why = pcall(sea.wants)
    if asked and want then
        D.seaTrip = true
        log("sea trip: " .. tostring(why))
        Hooks.fromDirector = true
        pcall(sea.start, true)
        Hooks.fromDirector = false
    end
end

--==============================================================--
-- MINING + STATLOCK BOSSES (All in One)
-- Mine tab switch "Statlock bosses": every boss and mini-boss drops Stat Lock Stones.
-- While mining, the AFK Farm is asked whether a trip along the row of land maps is
-- worth it (2+ up, or 1 and no other due soon); then the mining stops and the AFK Farm
-- makes it (Leefaan first). With "Dangerous areas" ON the Sea page is asked first
-- (we mine in Tidegrave): a boss, mini-boss or roaming boss of Tidegrave or Aurelian
-- up starts it in mode "stat". When a trip says it is done, the mining starts again.
--==============================================================--

local function statLinkStep()
    local mine, afk, sea = ExtraMods.mine, ExtraMods.afk, ExtraMods.sea
    if not mine or not afk or type(afk.statWants) ~= "function" or D.on then
        D.statTrip, D.statSea = nil, nil
        return
    end
    if D.statSea then
        local ok, done = pcall(sea.tripDone)
        if ok and done then
            D.statSea, D.statSeaEnd = nil, os.clock()
            log("statlock sea trip done, back to mining")
            Hooks.fromDirector = true
            pcall(mine.start)
            Hooks.fromDirector = false
        elseif not isRunning(sea) then
            D.statSea = nil -- stopped by you, or another script started
            log("statlock sea trip ended")
        end
        return
    end
    if D.statTrip then
        local ok, done = pcall(afk.statDone)
        if ok and done then
            D.statTrip = nil
            log("statlock trip done, back to mining")
            Hooks.fromDirector = true
            pcall(mine.start)
            Hooks.fromDirector = false
        elseif not isRunning(afk) then
            D.statTrip = nil -- stopped by you, or another script started
            log("statlock trip ended")
        end
        return
    end
    if not isRunning(mine) then return end
    local ok, on = pcall(mine.statlockOn)
    if not (ok and on) then return end
    local risky, danger = pcall(mine.statDanger)
    if sea and type(sea.statWants) == "function" and risky and danger
        and os.clock() - (D.statSeaEnd or -math.huge) > 30 then
        local asked, want, why = pcall(sea.statWants)
        if asked and want then
            D.statSea = true
            log("statlock sea trip: " .. tostring(why))
            Hooks.fromDirector = true
            pcall(sea.start, "stat")
            Hooks.fromDirector = false
            return
        end
    end
    local asked, want, why = pcall(afk.statWants)
    if asked and want then
        D.statTrip = true
        log("statlock trip: " .. tostring(why))
        Hooks.fromDirector = true
        pcall(afk.statStart)
        Hooks.fromDirector = false
    end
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
    if not D.paused then
        local linked, problem5 = pcall(seaLinkStep)
        if not linked and not D.seaWarned then
            D.seaWarned = true
            log("sea trip error: " .. tostring(problem5))
        end
        local stat, problem6 = pcall(statLinkStep)
        if not stat and not D.statWarned then
            D.statWarned = true
            log("statlock trip error: " .. tostring(problem6))
        end
    end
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

local W = ExtraMods.sea and 380 or (ExtraMods.reforge and 360 or 330)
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
    afk = "AFK", sea = "Sea", mine = "Mine", reforge = "Forge", passive = "Tree", bond = "Ore" }
local TAB_MODULES = { raid = RaidMod, tower = TowerMod }
for _, name in ipairs({ "afk", "sea", "mine", "reforge", "passive", "bond" }) do
    if ExtraMods[name] then
        table.insert(TAB_NAMES, name)
        TAB_MODULES[name] = ExtraMods[name]
    end
end
local pages = {}
UIx.tabs = {}

do
    local gap = #TAB_NAMES > 7 and 3 or (#TAB_NAMES > 4 and 4 or 6)
    local width = math.floor((W - 20 - (#TAB_NAMES - 1) * gap) / #TAB_NAMES)
    for index, name in ipairs(TAB_NAMES) do
        local button = makeButton(Main, TAB_TITLES[name], 10 + (index - 1) * (width + gap), HEADER,
            width, 26, THEME.card, THEME.text)
        button.TextSize = #TAB_NAMES > 7 and 10 or (#TAB_NAMES > 4 and 11 or 13)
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

local SEA_ROW = (ExtraMods.sea or ExtraMods.mine) and 50 or 0
local HOME_H = 438 + SEA_ROW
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
        -- On while it farms, and while it is away on a sea trip.
        action(18 + half, 208, half, "AFK Farm", function() return isRunning(ExtraMods.afk) or D.seaTrip == true end,
            function(running)
                if running then
                    Hooks.userStop("afk")
                    if D.seaTrip and ExtraMods.sea then
                        D.seaTrip = nil
                        ExtraMods.sea.stop()
                    end
                    ExtraMods.afk.stop()
                else
                    ExtraMods.afk.start()
                end
            end)
    end
    -- Sea bosses on their own (not as a trip of the AFK Farm), and mining.
    local function solo(name, x, title)
        local module = ExtraMods[name]
        if not module then return end
        -- The Sea page as the AFK Farm at the Aurelian spot shows as "AFK Farm".
        action(x, 258, half, title, function()
            return isRunning(module) and not (name == "sea" and (D.seaTrip or (module.afk and module.afk())))
        end,
            function(running)
                if running then
                    Hooks.userStop(name)
                    module.stop()
                else
                    D.seaTrip = nil
                    module.start()
                end
            end)
    end
    solo("sea", 10, "Sea bosses")
    solo("mine", 18 + half, "Mining")

    -- Mode, role and efficiency.
    makeText(Home, "SETTINGS", 14, 260 + SEA_ROW, 200, 16, 11, THEME.muted, true)
    local settings = makeCard(Home, 10, 278 + SEA_ROW, W - 20, 56)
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
    makeText(Home, "TOOLS", 14, 342 + SEA_ROW, 200, 16, 11, THEME.muted, true)
    local stopX, stopWidth = 10, W - 20
    if ExtraMods.passive then
        action(10, 360 + SEA_ROW, half, "Fill passive tree", function() return isRunning(ExtraMods.passive) end,
            function(running)
                if running then ExtraMods.passive.stop() else ExtraMods.passive.start() end
            end)
        stopX, stopWidth = 18 + half, half
    end
    local stopEverything = makeButton(Home, "Stop everything", stopX, 360 + SEA_ROW, stopWidth, 44, THEME.red, THEME.text)
    stopEverything.TextSize = 13
    stopEverything.MouseButton1Click:Connect(function()
        Hooks.userStop(nil)
        D.seaTrip = nil
        if D.on then
            stopAll("Stopped from Home.")
            log("stopped from Home")
        end
        for _, module in pairs({ RaidMod, TowerMod, ExtraMods.afk, ExtraMods.sea, ExtraMods.mine, ExtraMods.passive,
            ExtraMods.reforge, ExtraMods.bond }) do
            if type(module) == "table" and module.stop then pcall(module.stop, "Stopped from Home.") end
        end
        pcall(UIx.homeUpdate)
    end)
    local hint = makeText(Home, ExtraMods.passive and "Fill uses the focus chosen in the Tree tab. Everything else is in the other tabs."
        or "Everything else is in the other tabs.", 14, 410 + SEA_ROW, W - 28, 28, 11, THEME.muted)
    hint.TextWrapped = true

    UIx.homeUpdate = function()
        if not Home.Visible then return end
        local running = runningText()
        local resumeIn = D.resumeAt and D.resume and math.max(0, math.ceil(D.resumeAt - os.clock()))
        local NAMES = { director = CFG.TOWER and "Raid + Tower" or "Raid only", raid = "Raid",
            tower = "Tower only", afk = "AFK Farm", sea = "Sea bosses", mine = "Mining" }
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
        home.session2.Text = string.format("Tower %d runs, %d floors, %d deaths%s%s%s  |  ran %d:%02d:%02d",
            s.towerRuns or 0, s.floors or 0, s.deaths or 0, s.best and (", best " .. s.best) or "",
            ExtraMods.afk and string.format("  |  AFK %d bosses", s.bosses or 0) or "",
            ExtraMods.sea and string.format("  |  sea %d%s, ore %d", s.seaKills or 0,
                (s.wyrm or 0) > 0 and string.format(" (Wyrm %d)", s.wyrm) or "",
                (s.seaOres or 0) + (s.mineOres or 0)) or "",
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
print("[Pixel Empire] " .. (FULL and "All in One V3.3" or "Auto Raid + Tower V1.3") .. " loaded")
