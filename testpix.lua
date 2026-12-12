--==============================================================--
-- PIXEL EMPIRE | AUTO TOWER V1.1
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
    end

    local pay, floor = Enter.choose(info)
    if not pay then
        setStatus("Cannot start", "Not enough gold for the Tower fee.")
        return
    end
    setStatus("Starting a run", string.format("Paying with %s, starting at floor %d.", pay, floor))
    local done, answer = requestNow("towerEnter", { mode = "solo", pay = pay })
    Log.add(string.format("towerEnter pay=%s floor=%d: %s %s", pay, floor, tostring(done), Log.describe(answer)))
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
    if running then stopFarm("Stopped by you.") else startFarm() end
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
        if not ok and not UI.warned then
            UI.warned = true
            warn("[PE TOWER] " .. tostring(problem))
            Log.add("display error: " .. tostring(problem))
        end
        Log.save()
        task.wait(0.25)
    end
end)

print("[Pixel Empire] Auto Tower V1.1 loaded")
