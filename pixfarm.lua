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
    if running then stopFarm() else startFarm() end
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

print("[Pixel Empire] AFK Farm V1.7 loaded")
