--==============================================================--
-- PIXEL EMPIRE - AUTO FOLLOW (escort) V1.0
--
-- Follows one player everywhere: on the same map it walks after them (path finding
-- around walls, dash on long straight walks); when they change map it takes the
-- shortest way there (gates, Waystone to Town, Town fountain), like the AFK script.
--
-- Which map the player is on comes from the PARTY: be in a party with them.
-- Not in a party = only followed while on the same map (the window says so).
--
-- Cannot follow into: Tidegrave Caverns (CV1), Aurelian Reef (UW1), raids, Tower,
-- private rooms. Then it waits where it is until they come back out.
--
-- Do not run it together with the other scripts: they all press the walk keys.
-- Log: follow_log.txt in the executor's workspace folder.
--==============================================================--

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local VIM = game:GetService("VirtualInputManager")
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

local CONFIG = {
    TARGET = "ProfessionalUnemploy", -- Roblox name or display name (start of it is enough)
    KEEP = 40,                 -- stand this close to them
    RESUME = 70,               -- walk again once they are this far
    AUTO_RESPAWN = true,       -- press Respawn at once when we die
    MOVE_INTERVAL = 0.05,
    AXIS_DEADZONE = 2.5,
    CELL = 16,                 -- size of a path finding square
    BODY = 6,                  -- our radius for path finding
    STUCK_TIME = 1.5,
    SPRINT = true,             -- dash (skill + roll) on long straight walks
}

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
-- The gates between the maps (Shared.Maps warps, patch 2026-12-16), copied from the AFK script.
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
local FOUNTAIN = { x = 640, y = 630, reach = 80 } -- in Town

--==============================================================--
-- SETTINGS, LOG
--==============================================================--

local Settings = { file = "pe_follow_" .. Player.UserId .. ".json" }

function Settings.load()
    pcall(function()
        if not isfile(Settings.file) then return end
        local saved = HttpService:JSONDecode(readfile(Settings.file))
        if type(saved.target) == "string" and saved.target ~= "" then CONFIG.TARGET = saved.target end
        if tonumber(saved.keep) then CONFIG.KEEP = math.clamp(math.floor(saved.keep), 10, 200) end
        if type(saved.respawn) == "boolean" then CONFIG.AUTO_RESPAWN = saved.respawn end
    end)
    CONFIG.RESUME = CONFIG.KEEP + 30
end

function Settings.save()
    pcall(function()
        writefile(Settings.file, HttpService:JSONEncode({
            target = CONFIG.TARGET, keep = CONFIG.KEEP, respawn = CONFIG.AUTO_RESPAWN }))
    end)
end

Settings.load()

local Log = { lines = {}, changed = false, savedAt = 0, startedAt = os.clock() }

function Log.describe(value, depth)
    depth = depth or 0
    if type(value) ~= "table" then return tostring(value) end
    if depth >= 2 then return "{...}" end
    local parts, count = {}, 0
    for k, v in pairs(value) do
        count = count + 1
        if count > 12 then table.insert(parts, "..."); break end
        table.insert(parts, tostring(k) .. "=" .. Log.describe(v, depth + 1))
    end
    return "{" .. table.concat(parts, ", ") .. "}"
end

function Log.add(text)
    table.insert(Log.lines, string.format("[%7.1f] %s", os.clock() - Log.startedAt, tostring(text)))
    if #Log.lines > 400 then table.remove(Log.lines, 1) end
    Log.changed = true
end

function Log.save(now)
    if not Log.changed or now - Log.savedAt < 5 then return end
    Log.changed, Log.savedAt = false, now
    pcall(writefile, "follow_log.txt", table.concat(Log.lines, "\n"))
end

local Status = { title = "Stopped", text = "Press START.", changed = true }
local function setStatus(title, text)
    if Status.title ~= title or Status.text ~= text then
        Status.title, Status.text, Status.changed = title, text or "", true
    end
end

--==============================================================--
-- WHERE WE ARE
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

local function mapName(zone)
    return MAP_NAMES[zone] or tostring(zone)
end

--==============================================================--
-- VIRTUAL WASD
--==============================================================--

local heldKeys = {}
local keyCodes = { W = Enum.KeyCode.W, A = Enum.KeyCode.A, S = Enum.KeyCode.S, D = Enum.KeyCode.D }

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
-- PATH FINDING AND DASH (the AFK script's, unchanged)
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
-- THE PLAYER WE FOLLOW
--==============================================================--

local Target = { userId = nil, name = nil, seenAt = -math.huge, x = nil, y = nil, zone = nil, lastZone = nil }

local function lower(text) return string.lower(tostring(text or "")) end

-- The Roblox player whose name or display name starts with CONFIG.TARGET (exact match first).
function Target.findPlayer()
    local want = lower(CONFIG.TARGET)
    if want == "" then return nil end
    local best
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= Player then
            local name, shown = lower(p.Name), lower(p.DisplayName)
            if name == want or shown == want then return p end
            if not best and (string.sub(name, 1, #want) == want or string.sub(shown, 1, #want) == want) then
                best = p
            end
        end
    end
    return best
end

-- Their party row (zone), when we are in a party with them.
function Target.partyRow()
    local party = Store.party
    local want = lower(CONFIG.TARGET)
    for _, m in ipairs(type(party) == "table" and party.members or {}) do
        if type(m) == "table" and m.userId ~= Player.UserId then
            if (Target.userId and m.userId == Target.userId)
                or string.sub(lower(m.name), 1, #want) == want then
                return m
            end
        end
    end
    return nil
end

-- Their character on our map: { x, y } or nil.
function Target.entity()
    for id, view in pairs(Entities.views or {}) do
        if type(view) == "table" and view.kind == "player" and id ~= Entities.localId and not view.isLocal then
            local match = (Target.userId and (view.uid == Target.userId or view.ownerId == Target.userId))
                or (not Target.userId and view.name and string.sub(lower(view.name), 1, #CONFIG.TARGET) == lower(CONFIG.TARGET))
            if match then
                local sample = view.samples and view.samples[#view.samples]
                local x = sample and tonumber(sample[2]) or tonumber(view.x)
                local y = sample and tonumber(sample[3]) or tonumber(view.y)
                if x and y then return x, y end
            end
        end
    end
    return nil
end

function Target.update()
    local p = Target.findPlayer()
    if p then
        if Target.userId ~= p.UserId then Log.add("following " .. p.Name .. " (" .. p.UserId .. ")") end
        Target.userId, Target.name = p.UserId, p.Name
    end
    local x, y = Target.entity()
    if x then
        Target.x, Target.y, Target.zone, Target.seenAt = x, y, getZone(), os.clock()
        Target.where = "here"
        return
    end
    local row = Target.partyRow()
    if row and row.zone then
        Target.zone = baseZone(row.zone)
        Target.where = Target.zone == getZone() and "near" or "away"
    elseif os.clock() - Target.seenAt > 3 then
        Target.where = p and "unknown" or "offline"
    end
    if Target.zone ~= Target.lastZone then
        Target.lastZone = Target.zone
        Log.add("target map: " .. tostring(Target.zone))
    end
end

--==============================================================--
-- TRAVEL BETWEEN MAPS
--==============================================================--

local Travel = { requestAt = 0, refused = 0 }

local PORT_FEE = 50000
pcall(function() PORT_FEE = tonumber(require(Shared.Config.RomanPort).RETURN_COST) or PORT_FEE end)
function Travel.portWarp()
    local data = type(Store.data) == "table" and Store.data or {}
    if Player:GetAttribute("RpOpen") == true or data.rpOpen == true then return "free" end
    if not (type(data.regions) == "table" and data.regions.RPT == true) then return nil end
    if (tonumber(data.gold) or 0) < PORT_FEE then return nil end
    return "paid"
end

function Travel.request(name)
    if os.clock() - Travel.requestAt < 2.5 then return end
    Travel.requestAt = os.clock()
    local from = place()
    local ok, accepted, answer = pcall(Store.request, name)
    Log.add(string.format("%s at %s: %s %s", name, from, tostring(ok and accepted),
        Log.describe(ok and answer or accepted)))
    if not (ok and accepted) then Travel.refused = Travel.refused + 1 end
end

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

function Travel.walk(to, title)
    local x, y = Travel.gate(to)
    if not x then
        releaseKeys()
        setStatus(title, "This map has no gate to " .. mapName(to) .. ".")
        return
    end
    if not Nav.go(x, y, 5) then
        setStatus(title, string.format("Walking to the gate to %s, %.0f away.", mapName(to), distanceTo(x, y)))
        Travel.gateAt = nil
        return
    end
    Travel.gateAt = Travel.gateAt or os.clock()
    setStatus(title, "At the gate to " .. mapName(to) .. ".")
    if os.clock() - Travel.gateAt > 4 then -- step off the gate and walk in again
        Travel.gateAt = nil
        Log.add("gate to " .. to .. " did not react at " .. place())
        local px, py = getPosition()
        moveToward((World.map.w or 1536) / 2 - px, (World.map.h or 1536) / 2 - py)
        task.wait(0.8)
        Nav.reset()
    end
end

function Travel.waystone(title)
    local stone = World.map.waystone
    if type(stone) ~= "table" then
        releaseKeys()
        setStatus(title, "No Waystone on this map.")
        return
    end
    setStatus(title, "Walking to the Waystone (to Town).")
    if Nav.go(stone[1], stone[2], 32) then Travel.request("waystoneTown") end
end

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
    elseif zone == "CV1" or zone == "UW1" or zone == "O5" or MAP_LINKS[zone] then
        table.insert(list, { to = "Town", cost = WAYSTONE_COST, how = "waystone" })
    end
    return list
end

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

-- One step towards a map. Returns false when there is no known way.
function Travel.to(target)
    local zone = getZone()
    local title = "Going to " .. mapName(target)
    local _, first = Route.plan(zone)
    local way = first[target]
    if not way then return false end
    if way.how == "gate" then
        Travel.walk(way.to, title)
    elseif way.how == "waystone" then
        Travel.waystone(title)
    else -- rpGo / wsReturn: the fountain in Town
        setStatus(title, "Walking to the fountain in Town.")
        if Nav.go(FOUNTAIN.x, FOUNTAIN.y, FOUNTAIN.reach) then Travel.request(way.how) end
    end
    return true
end

--==============================================================--
-- RESPAWN
--==============================================================--

local Respawn = { askedAt = -math.huge, busy = false }

function Respawn.step()
    if not CONFIG.AUTO_RESPAWN or Respawn.busy then return end
    local now = os.clock()
    if not Me.dead or now - Respawn.askedAt < 2 then return end
    Respawn.askedAt, Respawn.busy = now, true
    task.spawn(function()
        local ok, done, answer = pcall(Store.request, "allyRevive", { act = "respawn" })
        Respawn.busy = false
        Log.add("respawn at the save point: " .. tostring(ok and done) .. " " .. tostring(ok and answer or done))
    end)
end

--==============================================================--
-- FOLLOW LOOP
--==============================================================--

local Follow = { on = false, standing = false, wasDead = false }

local function step()
    if Me.dead then
        releaseKeys()
        Follow.wasDead = true
        setStatus("You died", CONFIG.AUTO_RESPAWN and "Respawning, then back to them." or "Waiting to be revived.")
        Respawn.step()
        task.wait(0.5)
        return
    end
    if Follow.wasDead then
        Follow.wasDead = false
        Nav.reset()
    end
    if World.loading or not World.map then
        releaseKeys()
        task.wait(0.2)
        return
    end

    Target.update()
    local who = Target.name or CONFIG.TARGET
    local zone = getZone()

    if Target.where == "here" then
        Travel.refused = 0
        local d = distanceTo(Target.x, Target.y)
        if Follow.standing and d <= CONFIG.RESUME then
            releaseKeys()
            setStatus("Following " .. who, string.format("Next to them (%.0f) on %s.", d, mapName(zone)))
            return
        end
        Follow.standing = false
        if Nav.go(Target.x, Target.y, CONFIG.KEEP) then
            Follow.standing = true
            releaseKeys()
        end
        setStatus("Following " .. who, string.format("%.0f away on %s.", d, mapName(zone)))
        return
    end

    Follow.standing = false
    if Target.where == "away" and Target.zone then
        if not Travel.to(Target.zone) then
            releaseKeys()
            setStatus("Waiting for " .. who, "They are in " .. mapName(Target.zone)
                .. ": no way to follow there. Waiting until they come out.")
        end
        return
    end

    releaseKeys()
    if Target.where == "near" then
        -- Same map per the party but not seen: walk to where they were last seen.
        if Target.x and Target.zone == zone and distanceTo(Target.x, Target.y) > CONFIG.KEEP then
            Nav.go(Target.x, Target.y, CONFIG.KEEP)
            setStatus("Looking for " .. who, "On this map but not in sight: going to where they were last.")
        else
            setStatus("Looking for " .. who, "On this map but not in sight.")
        end
    elseif Target.where == "offline" then
        setStatus("Waiting for " .. who, "Not in this server.")
    else
        setStatus("Waiting for " .. who, "Not on this map. Join their party so the script knows where they are.")
    end
end

local function loop()
    while Follow.on do
        local ok, problem = pcall(step)
        if not ok then
            Log.add("error: " .. tostring(problem))
            releaseKeys()
            task.wait(0.5)
        end
        Log.save(os.clock())
        task.wait(CONFIG.MOVE_INTERVAL)
    end
    forceReleaseKeys()
end

--==============================================================--
-- WINDOW
--==============================================================--

local old = CoreGui:FindFirstChild("PE_Follow")
if old then old:Destroy() end

local function make(class, parent, props)
    local obj = Instance.new(class)
    for k, v in pairs(props or {}) do obj[k] = v end
    obj.Parent = parent
    return obj
end
local function corner(obj, r) make("UICorner", obj, { CornerRadius = UDim.new(0, r or 6) }) end

local Gui = make("ScreenGui", CoreGui, { Name = "PE_Follow", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
local Frame = make("Frame", Gui, {
    Size = UDim2.fromOffset(260, 196), Position = UDim2.new(0, 20, 0.5, -98),
    BackgroundColor3 = Color3.fromRGB(24, 22, 30), BorderSizePixel = 0, Active = true, Draggable = true,
})
corner(Frame, 8)
make("UIStroke", Frame, { Color = Color3.fromRGB(90, 80, 120), Thickness = 1 })
make("TextLabel", Frame, {
    Size = UDim2.new(1, -40, 0, 26), Position = UDim2.fromOffset(10, 4), BackgroundTransparency = 1,
    Text = "Auto Follow V1.0", Font = Enum.Font.GothamBold, TextSize = 14,
    TextColor3 = Color3.fromRGB(255, 215, 120), TextXAlignment = Enum.TextXAlignment.Left,
})
local Close = make("TextButton", Frame, {
    Size = UDim2.fromOffset(24, 22), Position = UDim2.new(1, -30, 0, 6), Text = "X",
    BackgroundColor3 = Color3.fromRGB(80, 40, 48), TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 12,
})
corner(Close, 4)

local function label(text, y)
    make("TextLabel", Frame, {
        Size = UDim2.fromOffset(70, 22), Position = UDim2.fromOffset(10, y), BackgroundTransparency = 1,
        Text = text, Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = Color3.fromRGB(180, 175, 200),
        TextXAlignment = Enum.TextXAlignment.Left,
    })
end
local function box(text, y, width)
    local b = make("TextBox", Frame, {
        Size = UDim2.fromOffset(width, 22), Position = UDim2.fromOffset(80, y), Text = text, ClearTextOnFocus = false,
        BackgroundColor3 = Color3.fromRGB(40, 36, 50), TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Gotham, TextSize = 12,
    })
    corner(b, 4)
    return b
end

label("Player", 34)
local NameBox = box(CONFIG.TARGET, 34, 170)
label("Distance", 62)
local KeepBox = box(tostring(CONFIG.KEEP), 62, 60)
local RespawnBtn = make("TextButton", Frame, {
    Size = UDim2.fromOffset(104, 22), Position = UDim2.fromOffset(146, 62),
    BackgroundColor3 = Color3.fromRGB(40, 36, 50), TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Gotham, TextSize = 11,
})
corner(RespawnBtn, 4)
local StartBtn = make("TextButton", Frame, {
    Size = UDim2.new(1, -20, 0, 28), Position = UDim2.fromOffset(10, 92), Font = Enum.Font.GothamBold, TextSize = 13,
    TextColor3 = Color3.new(1, 1, 1),
})
corner(StartBtn, 6)
local TitleLbl = make("TextLabel", Frame, {
    Size = UDim2.new(1, -20, 0, 18), Position = UDim2.fromOffset(10, 126), BackgroundTransparency = 1,
    Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = Color3.fromRGB(150, 230, 255),
    TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
})
local TextLbl = make("TextLabel", Frame, {
    Size = UDim2.new(1, -20, 0, 44), Position = UDim2.fromOffset(10, 144), BackgroundTransparency = 1,
    Font = Enum.Font.Gotham, TextSize = 11, TextColor3 = Color3.fromRGB(200, 195, 215), TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
})

local function refresh()
    StartBtn.Text = Follow.on and "STOP" or "START"
    StartBtn.BackgroundColor3 = Follow.on and Color3.fromRGB(170, 60, 60) or Color3.fromRGB(60, 150, 80)
    RespawnBtn.Text = "Auto respawn: " .. (CONFIG.AUTO_RESPAWN and "ON" or "OFF")
end
refresh()

NameBox.FocusLost:Connect(function()
    local text = string.gsub(NameBox.Text, "^%s*(.-)%s*$", "%1")
    if text ~= "" then
        CONFIG.TARGET = text
        Target.userId, Target.name, Target.x, Target.zone = nil, nil, nil, nil
        Settings.save()
    end
    NameBox.Text = CONFIG.TARGET
end)
KeepBox.FocusLost:Connect(function()
    local n = tonumber(KeepBox.Text)
    if n then
        CONFIG.KEEP = math.clamp(math.floor(n), 10, 200)
        CONFIG.RESUME = CONFIG.KEEP + 30
        Settings.save()
    end
    KeepBox.Text = tostring(CONFIG.KEEP)
end)
RespawnBtn.MouseButton1Click:Connect(function()
    CONFIG.AUTO_RESPAWN = not CONFIG.AUTO_RESPAWN
    Settings.save()
    refresh()
end)
StartBtn.MouseButton1Click:Connect(function()
    Follow.on = not Follow.on
    refresh()
    if Follow.on then
        Nav.reset()
        Log.add("start, target " .. CONFIG.TARGET .. " at " .. place())
        task.spawn(loop)
    else
        setStatus("Stopped", "Press START.")
    end
end)
Close.MouseButton1Click:Connect(function()
    Follow.on = false
    forceReleaseKeys()
    Gui:Destroy()
end)

task.spawn(function()
    while Gui.Parent do
        if Status.changed then
            Status.changed = false
            TitleLbl.Text = Status.title
            TextLbl.Text = Status.text
        end
        task.wait(0.2)
    end
end)

print("Pixel Empire Auto Follow V1.0 loaded")
