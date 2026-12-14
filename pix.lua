--==============================================================--
-- PIXEL EMPIRE | SEA BOSS FARM V1.5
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

    -- Boss timers: only Leefaan in Town tells them. Read at the start, then the
    -- slots count down by themselves and the Boss events correct them.
    READ_TIMERS = true,        -- window switch
    REREAD = 1200,             -- read again after this many seconds, when nothing is due
    NPC_REACH = 55,
    BOSS_COOLDOWN = 1200,      -- Config.Difficulty.TIMED_ZONE: 1200-1500 s after a kill
    MINI_COOLDOWN = 900,       -- Config.Difficulty.TIMED.mini
    DUE_WAIT = 240,            -- a "due" boss that does not come: try elsewhere after this

    -- Tialis' ritual and the Crimson Devil-Ray Wyrm.
    -- RITUAL: the rarest ore that may be offered ("Common", "Magic", "Rare", "Epic",
    -- "Legendary"), "join" (no ore: only fight a Wyrm woken by others, and give the
    -- eyes when Tialis already has the points) or "off"; window switch
    RITUAL = "Rare",
    RITUAL_POLL = 15,          -- seconds between ritual status requests on the reef
    RITUAL_POLL_FAR = 90,      -- the same anywhere else (the game may refuse there)
    OFFER_REACH = 22,          -- the game allows 36 from Tialis
    WYRM_RANGE = 170,          -- distance kept from the Wyrm. Its basic attack (eddy) reaches 225
                               -- around it, but our attacks only reach 185: it cannot be outranged.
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
    DIG_ROUND = 600,           -- no boss timer known: a round over the learned boss spots this often

    AFK_LINK = true,           -- window switch "While AFK Farm"
    LINK_LEAD = 150,           -- leave the AFK spot this many seconds before a timer ends

    MOVE_INTERVAL = 0.05,
    LOOP_TIMEOUT = 15,
    AXIS_DEADZONE = 2.5,
    CELL = 16,
    BODY = 6,
    STUCK_TIME = 1.5,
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
local Link = { full = false, trip = false, done = false }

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
    if kind == "boss" then return true end
    if kind == "mini" then return CONFIG.KILL_MINIS end
    if kind == "roam" then return CONFIG.ROAMING end
    if kind == "eye" then return CONFIG.EYE_MOBS end
    if kind == "wyrm" then return CONFIG.RITUAL ~= "off" end
    return false
end

local function mapAllowed(zone)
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
    end)
end

function Settings.save()
    pcall(function()
        writefile(Settings.file, HttpService:JSONEncode({ maps = CONFIG.MAPS, minis = CONFIG.KILL_MINIS,
            eyes = CONFIG.EYE_MOBS, roam = CONFIG.ROAMING, timers = CONFIG.READ_TIMERS,
            ritual2 = CONFIG.RITUAL, mineWait = CONFIG.MINE_WAIT, afkLink = CONFIG.AFK_LINK, dodge = CONFIG.DODGE }))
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

local function releaseKeys()
    for name in pairs(keyCodes) do holdKey(name, false) end
end

local function forceReleaseKeys()
    heldKeys = {}
    releaseKeys()
end

local function moveToward(dx, dy)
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

function Travel.waystone()
    local stone = World.map.waystone
    if type(stone) ~= "table" then
        releaseKeys()
        setStatus("Cannot travel from here", "Go to Town, the Roman Port or a sea map first.")
        return
    end
    setStatus("Travelling", "Walking to the Waystone, back to Town.")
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
    if Nav.go(x, y, CONFIG.NERIO.reach) then request("request", "caveEnter") end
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
        if not direct and Player:GetAttribute("RpOpen") ~= true then
            releaseKeys()
            setStatus("Cannot travel", "Make an offering at the Roman Port fountain first. It opens the free warp.")
            return false
        end
        setStatus("Travelling", direct and "Fountain: back to the sea Waystone." or "Fountain: to the Roman Port.")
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
            elseif state == "due" then
                if slot.zone == zone then slot.dueSince = slot.dueSince or now end
                local stale = slot.dueSince and now - slot.dueSince > CONFIG.DUE_WAIT
                if stale and Link.trip then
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
    if Dodge.fromPlayer(e) then return end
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
        string.format("%s, %.2f%% health, %.0f away.", target.name, health * 100, distance))
    local keep = range - CONFIG.BOSS_RANGE_SLACK * 2
    -- Attacks on the ground: the dodge decides, it still tries to stay at range.
    if Dodge.step({ x = target.x, y = target.y, hold = range, keep = keep }) then
        status = status .. " Dodging " .. tostring(Dodge.reason) .. "."
        return
    end
    if distance > range then
        Nav.go(target.x, target.y, range - 5)
    elseif distance < keep then
        local px, py = getPosition()
        moveToward(px - target.x, py - target.y)
    else
        releaseKeys()
    end
end

function Hunt.finished(target)
    Log.add("killed " .. target.name .. " on " .. getZone())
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

-- The best rock in sight: ore value, distance and hits left.
-- A boss soon: only rocks near its spot (none: wait at the spot).
function Dig.pick()
    local now, best, bestScore = os.clock(), nil, -math.huge
    for id, view in pairs(Entities.views or {}) do
        if type(view) == "table" and view.kind == "vein" and view.vein and tonumber(view.x)
            and (Dig.skip[id] or 0) <= now and fromAnchor(view.x, view.y) <= CONFIG.MINE_NEAR then
            local ore = MiningDefs.ORES and MiningDefs.ORES[view.item]
            local size = MiningDefs.SIZES and MiningDefs.SIZES[view.size] or {}
            local hits = (tonumber(view.mhp) or tonumber(size.hits) or 20)
                * math.clamp(tonumber(view.hpFrac) or 1, 0, 1)
            local score = (ore and tonumber(ore.value) or 6) / (1 + distanceTo(view.x, view.y) / 250 + hits / 20)
            if score > bestScore then best, bestScore = id, score end
        end
    end
    return best
end

-- A rock spot nobody looked at lately, for when no rock is in sight.
function Dig.pickSpot()
    local now, best, bestDistance = os.clock(), nil, math.huge
    for _, spot in ipairs(MiningDefs.SPOTS or {}) do
        if not spot.wall and tonumber(spot.x) and now - (Dig.spotSeen[spot.id] or -math.huge) > 300
            and fromAnchor(spot.x, spot.y) <= CONFIG.MINE_NEAR then
            local distance = distanceTo(spot.x, spot.y)
            if distance < bestDistance then best, bestDistance = spot, distance end
        end
    end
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
    if target and (not targetView or (Dig.skip[target.id] or 0) > now
        or fromAnchor(targetView.x, targetView.y) > CONFIG.MINE_NEAR) then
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

-- Is a trip worth it now? Returns true and why.
function Link.wants()
    local now = os.clock()
    if now < Link.coolUntil and not Link.trip then return false end
    Rite.poll() -- also while the AFK Farm runs: a Wyrm woken by others counts too
    local goal, why = Rite.goal()
    if goal then return true, "ritual: " .. why end
    local fresh = freshBoss()
    if fresh then return true, bossName(fresh.def) .. " announced" end
    if CONFIG.READ_TIMERS and not Timer.updatedAt and not Timer.giveUpRead then
        return true, "boss timers not read yet"
    end
    for _, slot in ipairs(Timer.slots) do
        if Timer.wantedSlot(slot) and (Hunt.skip[slot.def or ""] or 0) <= now then
            local state = Timer.state(slot)
            if state == "alive" or state == "soon" then return true, slot.title .. " is up" end
            -- Mini-bosses only when they are up: they may need monsters killed first.
            if slot.kind ~= "mini" then
                if state == "due" then return true, slot.title .. " is ready" end
                if state == "waiting" and slot.readyAt - now <= CONFIG.LINK_LEAD then
                    return true, slot.title .. " is ready soon"
                end
            end
        end
    end
    return false
end

-- During a trip: is it over? Then Link.done tells the All in One.
local function tripOver()
    if not Link.trip then return false end
    local now = os.clock()
    local want, why = Link.wants()
    local idle = now - Link.activeAt > LINK_IDLE
    if want and not idle then
        Link.reason = why
        return false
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

local function step()
    if Me.dead then
        releaseKeys()
        if not State.wasDead then
            State.wasDead = true
            Hunt.deaths = Hunt.deaths + 1
            local target = Hunt.target
            Log.add("died at " .. place() .. (target and (" fighting " .. target.name) or ""))
            if target then
                Hunt.deathsBy[target.def] = (Hunt.deathsBy[target.def] or 0) + 1
                if Hunt.deathsBy[target.def] >= CONFIG.DEATH_LIMIT then
                    Hunt.deathsBy[target.def] = 0
                    Hunt.skipDef(target.def, "died against it " .. CONFIG.DEATH_LIMIT .. " times")
                end
            end
            Hunt.reset()
            Dodge.clear()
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

    -- Attacks on the ground while not fighting (mining, looting, walking, at Tialis).
    if SEA[zone] and not Hunt.target and Dodge.step() then
        if Dig.current then Dig.active = true end -- the rock is kept, mining goes on after
        setStatus("Dodging", "Out of the way of " .. tostring(Dodge.reason) .. ".")
        return
    end

    Rite.poll()
    local ritual = Rite.goal()
    if (mapAllowed(zone) or (zone == Ritual.ZONE and ritual == "fight")) and Hunt.step() then
        State.seenAt, Link.activeAt, Rite.searchAt = os.clock(), os.clock(), nil
        return
    end

    -- Tialis' ritual: offer, or find the Wyrm.
    if ritual and Rite.step(zone) then
        Link.activeAt = os.clock()
        return
    end

    if tripOver() then return end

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
    Link.trip = false
    forceReleaseKeys()
    setStatus("Stopped", "Press Start. It walks to the sea maps by itself.")
end

-- trip: started by the All in One from the AFK Farm; it ends by itself (Link.done).
local function startFarm(trip)
    if running then return end
    session = session + 1
    local mySession = session
    running = true
    State.zone, State.wasDead, State.home, State.seenAt = nil, false, nil, os.clock()
    Timer.giveUpRead, Travel.npcAt = false, nil
    Link.trip, Link.done, Link.activeAt, Link.reason = trip == true, false, os.clock(), nil
    Rite.searchAt, Rite.askAt = nil, -math.huge
    Hunt.reset()
    Nav.reset()
    Hunt.startedAt = Hunt.startedAt or os.clock()
    Log.add("start at " .. place() .. " level " .. level() .. " maps " .. CONFIG.MAPS .. " ritual " .. CONFIG.RITUAL
        .. (Link.trip and " (trip from the AFK Farm)" or ""))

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
local SWITCHES = Link.full and 9 or 8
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
switchRow(8, "Dodge attacks", onOff, function() return CONFIG.DODGE end, function(v)
    CONFIG.DODGE = v
    if not v then Dodge.clear() end
end)
if Link.full then
    switchRow(9, "While AFK Farm runs", onOff, function() return CONFIG.AFK_LINK end,
        function(v) CONFIG.AFK_LINK = v end)
end

UI.start = makeButton(Body, "Start", 10, SWITCH_TOP + ROW * SWITCHES, WINDOW_WIDTH - 20, 42, THEME.gold, THEME.goldText)
UI.start.MouseButton1Click:Connect(function()
    if running then stopFarm() else startFarm() end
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
    UI.deaths.Text = string.format("Deaths %d  |  Dodged %d, hit %d", Hunt.deaths, Dodge.dodged, Dodge.hits)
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

print("[Pixel Empire] Sea Boss Farm V1.5 loaded")
