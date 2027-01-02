-- PIXEL ZOMBIE APOCALYPSE | AUTO FARM V3.0
-- Built from the game dump of 2027-01-02. Uses the game's own functions: the waves are really
-- played, nothing is reported that did not happen, and nothing ever opens a Robux purchase.
--
-- What it does by itself:
--   * Phases:  EARLY (under 7 countries), MID (under 20), LATE (under 50), END: each has its own plan
--   * Battle:  the game's own AUTO places the zombies, map travel skipped, best speed you own
--   * Route:   the easiest new country first: normal, Nightmare (from 20) or Space (from 50).
--              Loses too often: farms where it earns the most per minute, comes back stronger.
--              Much stronger than last time: one Endless run for the record (gene + shards)
--   * Points:  Rich Marrow while it pays itself back (it raises points AND shards), then the
--              upgrade with the biggest real step for its price
--   * Shards:  fuse, mutation and every luck lever are compared by "team strength per shard",
--              with the real odds, the pity counter and your shards per minute
--   * Team:    strongest zombies in the slots, best gear on, spare cheap gear sold
--   * Free:    milestones, genes, daily serum, event drops, the free 3x speed trial
--   * Popups:  tutorial, news, update log, VS card and the revive offer do not cost time
--   * Exchange (from 10 countries): sells doubles, buys zombies that are cheaper than hatching
--   * Crew:    one MAIN account, the others (HELPERS, same PC) hatch for it, join its server and
--              give it their Extinction+ zombies and Divine+ gear with the game's own Trade
--   * Stays on: no AFK kick, joins again after a disconnect
--
-- Files in the executor workspace: pza_auto_<id>.json (switches), pza_log_<name>.txt (log),
-- pza_crew (how your accounts find each other).
-- To go on after a rejoin: put this file in the autoexec folder, or save a copy in the
-- workspace folder as pza_autorun.lua.

local PLACE = 123439348072949
if game.PlaceId ~= PLACE then return end
if not game:IsLoaded() then game.Loaded:Wait() end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local UIS = game:GetService("UserInputService")
local TeleportService = game:GetService("TeleportService")
local GuiService = game:GetService("GuiService")
local CoreGui = game:GetService("CoreGui")
local Player = Players.LocalPlayer or Players.PlayerAdded:Wait()

local ENV = (type(getgenv) == "function" and getgenv()) or _G
if ENV.PZA_STOP then pcall(ENV.PZA_STOP) end

local VERSION = "V3.0"
local CFG = {
    LOSSES = 3,            -- losses in one country before it leaves
    LOSSES_HELPED = 6,     -- same, while the game makes humans 10% weaker after every loss
    LOSSES_NIGHT = 2,      -- same, in Nightmare (the game itself leaves after 3)
    COUNTRIES_STUCK = 2,   -- different countries lost before it goes farming
    FARM_CLEARS = 3,       -- farm rounds before the next try (2 more after every failed try)
    FARM_CLEARS_MAX = 11,
    STRONGER = 1.12,       -- or try again as soon as the horde is this much stronger
    RETEST = 15,           -- farm rounds after which a farm place is measured again
    STUCK_SECONDS = 180,   -- no human turned for this long = leave the country
    SHARD_VALUE = 3,       -- 1 shard counts as this many points when farm places are compared
    SAVE_MINUTES = 6,      -- waits for a better upgrade when it is at most this many minutes away
    LUCK_MINUTES = 10,     -- the lever is chosen for the shards of this many minutes
    HATCH_CALLS = 60,      -- hatch requests a minute the script can make at most
    ENDLESS_STRONGER = 1.3, -- a record run in Endless when the horde is this much stronger than last time
    ENDLESS_FROM = 7,      -- not in the early game: there every new country is worth more
    ENDLESS_GAP = 30,      -- minutes between two record runs
    MAIN_STRONGER = 1.15,  -- the MAIN goes for Endless records more often: that is the leaderboard
    MAIN_GAP = 20,
    HELPER_KEEPS_TEAM = 10, -- a helper under this many countries gives only doubles, not its team
    HELPER_WEIGHT = 2,     -- for a helper: what the main gains counts this much against its own gain
    MAIN_SPARE_ITEMS = 6,  -- the main takes gear until it has this many spare pieces
    EXCHANGE_SECONDS = 150, -- how often the Exchange is looked at
    SELL_NOW = 0.8,        -- sells at once to a buyer who pays at least this part of the guide price
    BUY_MAX = 1.25,        -- never buys above this part of the guide price
    SELL_BELOW = 4,        -- spare gear up to this rarity is sold (4 = Epic)
}

local Session = { alive = true, links = {} }
local function alive() return Session.alive end
local function link(signal, fn)
    local connection = signal:Connect(fn)
    table.insert(Session.links, connection)
    return connection
end

--==============================================================--
-- SETTINGS AND LOG
--==============================================================--

local SWITCHES = {
    { "run", "Auto battle", "plays the waves" },
    { "route", "Smart route", "push, farm when stuck" },
    { "nightmare", "Nightmare", "when easier than normal" },
    { "endless", "Endless", "records + farm" },
    { "upgrades", "Buy upgrades", "mutation points" },
    { "hatch", "Hatch zombies", "shards" },
    { "fuse", "Fuse zombies", "team only" },
    { "mutate", "Roll mutations", "keeps S and SS" },
    { "team", "Best team + gear", "after every wave" },
    { "sell", "Sell spare gear", "Epic and below" },
    { "claim", "Claim free rewards", "milestones, genes, daily" },
    { "items", "Use battle items", "cheap ones + 2x boosts" },
    { "rare", "Use rare items too", "Divine and up" },
    { "trial", "Free trials", "3x speed, Plague King" },
    { "rejoin", "Rejoin on disconnect", "" },
    { "skip", "Skip popups", "tutorial, news, VS card" },
    { "exchange", "Exchange", "sell doubles, buy cheap" },
    { "main", "This is the MAIN", "ON for one account only" },
    { "trade", "Trade in the crew", "helpers give to the main" },
    { "follow", "Join the main's server", "helpers, needed to trade" },
}
local Set = {}
for _, row in ipairs(SWITCHES) do Set[row[1]] = true end
Set.rare, Set.main = false, false

local FILE = "pza_auto_" .. Player.UserId .. ".json"
local function saveSettings()
    pcall(function() writefile(FILE, HttpService:JSONEncode(Set)) end)
end
pcall(function()
    if isfile(FILE) then
        for key, value in pairs(HttpService:JSONDecode(readfile(FILE))) do
            if Set[key] ~= nil and type(value) == "boolean" then Set[key] = value end
        end
    end
end)

local Log = { lines = {}, dirty = false }
local function log(text)
    table.insert(Log.lines, os.date("%H:%M:%S ") .. text)
    if #Log.lines > 400 then table.remove(Log.lines, 1) end
    Log.dirty = true
end
local function flushLog()
    if not Log.dirty then return end
    Log.dirty = false
    pcall(function() writefile("pza_log_" .. Player.Name .. ".txt", table.concat(Log.lines, "\n")) end)
end

-- Runs fn; an error goes to the log once per place, never into the game's own code.
local seenErrors = {}
local function safe(name, fn, ...)
    local result = table.pack(pcall(fn, ...))
    if result[1] then return table.unpack(result, 2, result.n) end
    local text = name .. ": " .. tostring(result[2])
    if not seenErrors[text] then
        seenErrors[text] = true
        log("ERROR " .. text)
    end
    return nil
end

--==============================================================--
-- GAME MODULES
--==============================================================--

local Status = { crew = "", head = "Waiting for the game...", phase = "", plan = "", luck = "", earn = "", last = "" }

local Foundation = RS:WaitForChild("Foundation")
local Game = require(Foundation:WaitForChild("Game"))
local Net = require(Foundation:WaitForChild("Net"))
local State = require(Foundation:WaitForChild("State"))
local Defs = require(Foundation:WaitForChild("Defs"))
local PlayerData = require(Foundation:WaitForChild("PlayerData"))
local Combat = require(RS:WaitForChild("Combat"))
local Placement = require(RS:WaitForChild("Placement"))
local WorldMap = require(RS:WaitForChild("WorldMap"))
local Incubator = require(RS:WaitForChild("Incubator"))
local Odds = require(RS.Incubator:WaitForChild("Odds"))
local Growth = require(RS:WaitForChild("Growth"))
local Upgrades = require(RS:WaitForChild("Upgrades"))
local Mutations = require(RS:WaitForChild("Mutations"))
local Items = require(RS:WaitForChild("Items"))
local UseClient = require(RS.Items:WaitForChild("UseClient"))
local Levels = require(RS:WaitForChild("Levels"))
local Shop = require(RS:WaitForChild("Shop"))
local Daily = require(RS:WaitForChild("Daily"))
local Endless = require(RS:WaitForChild("Endless"))
local PixelUI = require(RS:WaitForChild("PixelUI"))
local Rules = WorldMap.Rules

local function data() return PlayerData.Get() end
local function points() return tonumber(State.Get("mutationPoints")) or 0 end
local function shards() return tonumber(State.Get("shards")) or 0 end
local function now() return workspace:GetServerTimeNow() end
local function short(n)
    n = tonumber(n) or 0
    if n >= 1e9 then return string.format("%.2fB", n / 1e9) end
    if n >= 1e6 then return string.format("%.2fM", n / 1e6) end
    if n >= 1e3 then return string.format("%.1fK", n / 1e3) end
    return tostring(math.floor(n + 0.5))
end
local function countryName(id)
    local country = Defs.Countries[id]
    return country and country.name or tostring(id)
end

--==============================================================--
-- EARNINGS (only what comes in, spending does not count)
--==============================================================--

local Earn = { points = 0, shards = 0, startedAt = os.clock(), slices = {} }
do
    local lastPoints, lastShards
    local function gained(key, last, value)
        value = tonumber(value) or 0
        if last and value > last then Earn[key] = Earn[key] + value - last end
        return value
    end
    lastPoints, lastShards = points(), shards()
    link(State.Changed("mutationPoints"), function(value) lastPoints = gained("points", lastPoints, value) end)
    link(State.Changed("shards"), function(value) lastShards = gained("shards", lastShards, value) end)
end

-- Per minute over the last ten minutes.
function Earn.step()
    local t = os.clock()
    table.insert(Earn.slices, { t = t, p = Earn.points, s = Earn.shards })
    while #Earn.slices > 2 and t - Earn.slices[1].t > 600 do table.remove(Earn.slices, 1) end
end
function Earn.rate()
    local first = Earn.slices[1]
    if not first then return 0, 0 end
    local minutes = math.max(0.5, (os.clock() - first.t) / 60)
    return (Earn.points - first.p) / minutes, (Earn.shards - first.s) / minutes
end

--==============================================================--
-- PHASES: the same question has another answer early and late
--   payback = Rich Marrow is bought first while it earns itself back within this many minutes
--   econ    = how much +1% points counts against +1% strength
--==============================================================--

local PHASES = {
    { name = "EARLY", to = 7, payback = 12, econ = 1.5, goal = "new countries (each one = more points and shards forever)" },
    { name = "MID", to = 20, payback = 25, econ = 1.2, goal = "strong team + mutations, reach Nightmare" },
    { name = "LATE", to = 50, payback = 45, econ = 1, goal = "Nightmare and normal, whichever is easier" },
    { name = "END", to = math.huge, payback = 90, econ = 0.8, goal = "alien tech, Space, records" },
}
local function phase()
    local cleared = Rules.ClearedCount(WorldMap.Progress())
    for _, row in ipairs(PHASES) do
        if cleared < row.to then return row, cleared end
    end
    return PHASES[#PHASES], cleared
end

--==============================================================--
-- TEAM: how strong a zombie is, best ones in the slots, gear
--==============================================================--

local Team = { gearAt = -100, gearKey = "", busy = false }

-- How many of it one wave gets: 3 Rotten or Festering, 2 Rabid or Plagued, 1 above, + Fresh Batch.
function Team.stock(d, id)
    local z, config = Defs.Zombies[id], Placement.Config
    return (z.stock or (config.StockByRarity or {})[z.rarity or ""] or config.DefaultStock or 1)
        + Upgrades.Rules.Level(d, "FreshBatch")
end

-- level: what it is counted as; nil = the level it has.
function Team.score(d, id, level)
    local z = Defs.Zombies[id]
    if not z then return 0 end
    local rarity = Defs.Rarities[z.rarity or ""]
    local stats = Items.StatsFor(d, id)
    local base = math.sqrt((z.hp or 1) * (z.damage or 1) * (z.attackRate or 1))
    local ability = math.sqrt(rarity and rarity.statMult or 1) -- abilities get better with rarity
    local strain = Growth.StatMult(Growth.Strain(d, id))
    local levels = Levels.StatMult(level or Levels.Level(d, id))
    local mutation = 1 + ((stats.hp or 0) + (stats.damage or 0) + (stats.atkSpeed or 0)) / 3
    return base * ability * strain * levels * mutation * Team.stock(d, id) ^ 0.8
end

-- Levels come back fast, so a fresh zombie counts as half the best level you own: a level 1
-- Nightmare must not lose against a level 90 Rabid for ever.
function Team.levelFloor(d)
    local best = 1
    for id in pairs(d.zombieXp or {}) do best = math.max(best, Levels.Level(d, id)) end
    return best * 0.5
end

-- Without gear: gear moves to whoever is in the team, it must not decide who gets in.
function Team.bare(d, id, floor)
    local shown = { mut = d.mut, growth = d.growth, zombieXp = d.zombieXp, upgrades = d.upgrades }
    return Team.score(shown, id, math.max(Levels.Level(d, id), floor or Team.levelFloor(d)))
end

function Team.slots(d)
    return Shop.Rules.Slots(d, Incubator.Config.BASE_SLOTS, Incubator.Config.MAX_SLOTS)
end

function Team.ranked(d)
    local list, floor = {}, Team.levelFloor(d)
    for id, count in pairs(d.zombies or {}) do
        local z = Defs.Zombies[id]
        if (tonumber(count) or 0) > 0 and z and (z.rollable or z.exclusive) then
            table.insert(list, { id = id, score = Team.bare(d, id, floor) })
        end
    end
    -- The free trial: he is not in the bag, but he may be used.
    if (tonumber((d.zombies or {}).PlagueKing) or 0) <= 0 and Defs.Zombies.PlagueKing and table.find(d.team or {}, "PlagueKing")
        and Shop.Has("PlagueKing") then
        table.insert(list, { id = "PlagueKing", score = math.huge })
    end
    table.sort(list, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.id < b.id
    end)
    return list
end

-- One number for "how strong am I", to know when a lost country is worth a new try.
function Team.power()
    local d = data()
    if not d then return 1 end
    local total = 0
    for _, id in pairs(d.team or {}) do
        if type(id) == "string" then total = total + Team.score(d, id) end
    end
    local mods = Combat.Mods or {}
    return math.max(1, total)
        * math.sqrt((mods.damage or 1) / math.max(0.1, mods.damageTaken or 1))
        * (1 + (mods.turnBonus or 0)) * math.sqrt((mods.lifespan or 1) * (mods.infected or 1))
end

-- Only between waves, so a running wave never gets a fresh slot.
function Team.equip()
    local d = data()
    if not d or Team.busy then return end
    Team.busy = true
    safe("team", function()
        local slots, ranked = Team.slots(d), Team.ranked(d)
        local wanted, want = {}, {}
        for i = 1, math.min(slots, #ranked) do
            wanted[ranked[i].id] = true
            want[i] = ranked[i]
        end
        local team, used = d.team or {}, {}
        for i = 1, slots do
            if type(team[i]) == "string" and wanted[team[i]] then used[team[i]] = true end
        end
        local nextSlot = 1
        for _, entry in ipairs(want) do
            if not used[entry.id] then
                while nextSlot <= slots and type(team[nextSlot]) == "string" and wanted[team[nextSlot]] do
                    nextSlot = nextSlot + 1
                end
                if nextSlot > slots then break end
                local old = team[nextSlot]
                if type(old) ~= "string" or entry.score > Team.bare(d, old) * 1.03 then
                    Incubator.SetTeamSlot(nextSlot, entry.id)
                    log("team slot " .. nextSlot .. ": " .. (Defs.Zombies[entry.id].name or entry.id))
                    task.wait(0.2)
                end
                nextSlot = nextSlot + 1
            end
        end
    end)
    Team.busy = false
end

-- Gear: the game's own free EQUIP BEST, when something changed. Then the spare cheap gear is sold.
function Team.gear()
    local d = data()
    -- Free today. If it ever becomes a paid pass, calling it would open a Robux prompt: then never.
    if not d or not Shop.Owns("EquipBest") or os.clock() - Team.gearAt < 20 then return end
    local parts = {}
    for id, count in pairs(d.items or {}) do
        local def = Items.Defs[id]
        if def and def.kind == "equip" and (tonumber(count) or 0) > 0 then table.insert(parts, id .. count) end
    end
    if #parts == 0 then return end
    table.sort(parts)
    for _, id in pairs(d.team or {}) do table.insert(parts, tostring(id)) end
    local key = table.concat(parts, ",")
    if key == Team.gearKey then return end
    Team.gearAt = os.clock()
    local result = Shop.EquipBest()
    if type(result) ~= "table" or not result.ok then return end
    Team.gearKey = key
    if not Set.sell then return end
    task.wait(1.5) -- the new bag arrives
    d = data()
    local sell = {}
    for id, count in pairs(d.items or {}) do
        local def = Items.Defs[id]
        local rarity = def and Items.Rarities[def.rarity]
        if def and def.kind == "equip" and (tonumber(count) or 0) > 0 and not def.limited and not def.special
            and not def.nightmare and rarity and rarity.order <= CFG.SELL_BELOW then
            table.insert(sell, id)
        end
    end
    if #sell > 0 then
        local ok, sold = pcall(function() return Net.Function("Items_Sell"):InvokeServer(sell) end)
        if ok and type(sold) == "table" and sold.ok then
            log("sold spare gear: +" .. short(sold.shards) .. " shards")
        end
    end
end

--==============================================================--
-- POINTS: upgrades
--==============================================================--

-- PULL: 1% more of this stat against 1% more damage. FLAT: one level of a stat that is added.
-- Every level adds the same number, so level 30 of 40 is a much smaller step than level 1.
local PULL = { damage = 1, damageTaken = 1, speed = 0.6, lifespan = 0.7, infectedPower = 0.7, placeRadius = 0.15,
    vialRadius = 0.4, placeCooldown = 0.15, senseRange = 0.15, legFeed = 0.1 }
local FLAT = { vialMin = 0.1, infectChance = 0.02, turnBonus = 0.03, lifeOnTurn = 0.01, itemsPerWave = 0.02,
    legUnlocked = 0.15, legBites = 0.03, legFury = 0.015, legsPerWave = 0.08, forceField = 0.05, growthSpurt = 0.05,
    zeroGravity = 0.06, mothership = 0.08 }
local Buy = { goal = "", stuck = false }

-- How much better one more level makes that stat (0.05 = 5%).
function Buy.step(d, id)
    local up, R = Defs.Upgrades[id], Upgrades.Rules
    local level, mastery = R.Level(d, id), R.Mastery(d, id)
    if up.mode ~= "mul" then return 1 end
    local old = 1 + up.perLevel * level + R.MasteryAt(up, mastery)
    local new = level < up.maxLevel and 1 + up.perLevel * (level + 1) or 1 + up.perLevel * level + R.MasteryAt(up, mastery + 1)
    return math.abs(math.log(math.max(new, 0.05) / math.max(old, 0.05)))
end

function Buy.worth(d, id, stage)
    local stat = Defs.Upgrades[id].stat
    if stat == "pointsGain" then
        -- Stuck = strength first. Winning = money first, it buys the strength later.
        return Buy.step(d, id) * stage.econ * (Buy.stuck and 0.6 or 1.2)
    elseif stat == "hotbarSlots" then
        local slots = Team.slots(d)
        return math.log((slots + 1) / slots)
    elseif stat == "zombieStock" then
        local total, count = 0, 0
        for _, zombie in pairs(d.team or {}) do
            if Defs.Zombies[zombie] then total, count = total + Team.stock(d, zombie), count + 1 end
        end
        local stock = count > 0 and total / count or 2
        return 0.8 * math.log((stock + 1) / stock)
    elseif FLAT[stat] then
        return FLAT[stat]
    end
    return (PULL[stat] or 0.1) * Buy.step(d, id)
end

function Buy.upgrades()
    Buy.goal = ""
    for _ = 1, 8 do
        local d = data()
        if not d or not alive() then return end
        local stage = phase()
        local have, perMinute = points(), (Earn.rate())
        local list = {}
        for id in pairs(Defs.Upgrades) do
            if not Upgrades.Rules.Blocked(d, id) then
                local cost = Upgrades.Rules.Next(d, id)
                if cost then
                    local value = Buy.worth(d, id, stage) / cost
                    if id == "RichMarrow" and perMinute > 0
                        and cost / (perMinute * Buy.step(d, id)) <= stage.payback then
                        value = math.huge -- pays itself back soon: before anything else
                    end
                    table.insert(list, { id = id, cost = cost, value = value })
                end
            end
        end
        table.sort(list, function(a, b) return a.value > b.value end)
        local pick
        for _, entry in ipairs(list) do
            if entry.cost <= have then
                pick = entry
                break
            elseif entry.cost - have <= perMinute * CFG.SAVE_MINUTES then
                Buy.goal = Defs.Upgrades[entry.id].name .. " " .. short(entry.cost)
                return -- soon enough: save for it
            end
        end
        if not pick or not Upgrades.Buy(pick.id) then return end
        local wait = os.clock() + 5
        repeat task.wait(0.1) until Upgrades.Buying <= 0 or os.clock() > wait
        task.wait(0.15)
        if points() >= have then return end -- refused by the server: no hammering
        log("upgrade " .. Defs.Upgrades[pick.id].name .. " for " .. short(pick.cost))
    end
end

--==============================================================--
-- CREW: your own accounts. They find each other through the folder pza_crew in the executor
-- workspace, so only accounts on this PC can be in it; nobody else is ever traded with.
--   MAIN   = the switch "This is the MAIN account" (one account only)
--   HELPER = every other account while the main is online
--   SOLO   = no main online
--==============================================================--

local Crew = { folder = "pza_crew", can = false, mine = { id = Player.UserId, name = Player.Name }, ids = {}, main = nil,
    count = 1, startedLate = workspace.DistributedGameTime }
pcall(function()
    if not isfolder(Crew.folder) then makefolder(Crew.folder) end
    local file = Crew.folder .. "/" .. Player.UserId .. ".json"
    if isfile(file) then
        local old = HttpService:JSONDecode(readfile(file))
        Crew.mine.week, Crew.mine.triedAt, Crew.mine.triedJob = old.week, old.triedAt, old.triedJob
    end
    Crew.can = type(listfiles) == "function"
end)

function Crew.role()
    if Set.main then return "MAIN" end
    return Crew.main and "HELPER" or "SOLO"
end

-- Copies of this zombie an account can still use: one to own it, the rest up to strain V.
function Crew.useful(d, id)
    local need, strain = 1, Growth.Strain(d, id)
    while Growth.FuseCost(strain) do
        need = need + Growth.FuseCost(strain)
        strain = strain + 1
    end
    return math.max(0, need - (tonumber((d.zombies or {})[id]) or 0))
end

local function tradeable(id)
    local z = Defs.Zombies[id]
    local rarity = z and z.rollable and Defs.Rarities[z.rarity or ""]
    return rarity and rarity.order >= Defs.Rarities.Extinction.order or false
end

-- Spare Divine+ gear in the bag (EQUIP BEST has taken what it wanted).
function Crew.spareItems(d)
    local total = 0
    for id, count in pairs(d.items or {}) do
        local def = Items.Defs[id]
        local rarity = def and Items.Rarities[def.rarity or ""]
        if def and def.kind == "equip" and rarity and rarity.order >= Items.Rarities.Divine.order then
            total = total + (tonumber(count) or 0)
        end
    end
    return total
end

-- What the main wants: how much stronger (part of its team) one copy makes it, and how many copies.
function Crew.wants(d, plainGain)
    local total, floor = 0, Team.levelFloor(d)
    for _, id in pairs(d.team or {}) do
        if type(id) == "string" and Defs.Zombies[id] then total = total + Team.bare(d, id, floor) end
    end
    local list = {}
    for id in pairs(Defs.Zombies) do
        if tradeable(id) then
            local need = Crew.useful(d, id)
            local strain = Growth.Strain(d, id)
            local score = Team.bare(d, id, floor)
            local gain = table.find(d.team or {}, id) and Growth.FuseCost(strain)
                and score * 0.15 / Growth.StatMult(strain) / Growth.FuseCost(strain) or plainGain(id)
            if need > 0 and gain > 0 then list[id] = { g = gain / math.max(1, total), n = need } end
        end
    end
    return list
end

function Crew.step(d, plainGain)
    if not Crew.can then return end
    local mine = Crew.mine
    mine.at, mine.job, mine.main = os.time(), game.JobId, Set.main
    mine.countries = Rules.ClearedCount(WorldMap.Progress())
    mine.wants = Set.main and Crew.wants(d, plainGain) or nil
    mine.items = Set.main and Crew.spareItems(d) < CFG.MAIN_SPARE_ITEMS or nil
    pcall(function() writefile(Crew.folder .. "/" .. Player.UserId .. ".json", HttpService:JSONEncode(mine)) end)
    local ids, main, count = {}, nil, 1
    local ok, files = pcall(listfiles, Crew.folder)
    for _, file in ipairs(ok and files or {}) do
        pcall(function()
            local other = HttpService:JSONDecode(readfile(file))
            if type(other.id) ~= "number" or other.id == Player.UserId or os.time() - (other.at or 0) > 60 then return end
            ids[other.id], count = other, count + 1
            if other.main and (not main or other.at > main.at) then main = other end
        end)
    end
    Crew.ids, Crew.main, Crew.count = ids, not Set.main and main or nil, count
end

-- Trading needs the same server: a helper moves to the main's server, once, and plays on there.
function Crew.follow()
    local main = Crew.main
    if not Set.follow or not Set.trade or not main or main.job == game.JobId or main.job == "" or Endless.Run then return end
    if Crew.mine.countries < 5 then return end -- trading opens there
    -- Only when this script comes back by itself after the jump.
    local comesBack = false
    pcall(function() comesBack = isfile("pza_autorun.lua") end)
    if not comesBack and Crew.startedLate > 90 then
        if not Crew.told then
            Crew.told = true
            log("to join the main's server: put this file in autoexec or save it as pza_autorun.lua in the workspace")
        end
        return
    end
    local mine = Crew.mine
    if mine.triedJob == main.job and os.time() - (mine.triedAt or 0) < 600 then return end -- server full: later again
    mine.triedJob, mine.triedAt = main.job, os.time()
    pcall(function() writefile(Crew.folder .. "/" .. Player.UserId .. ".json", HttpService:JSONEncode(mine)) end)
    log("joining the server of " .. tostring(main.name))
    flushLog()
    pcall(function() TeleportService:TeleportToPlaceInstance(PLACE, main.job, Player) end)
end

--==============================================================--
-- TRADE: helpers give the main every Extinction+ zombie and Divine+ item it can use (no tax).
-- The main offers nothing and only says yes to accounts of the crew.
--==============================================================--

local Trade = { state = nil, busy = false, nextAt = 0 }
local TradeConfig, ExchangeConfig
pcall(function() TradeConfig = require(RS:WaitForChild("Trade", 20):WaitForChild("Config", 10)) end)
pcall(function() ExchangeConfig = require(RS:WaitForChild("Exchange", 20):WaitForChild("Config", 10)) end)

local function ask(remote, ...)
    local args = table.pack(...)
    local ok, result = pcall(function() return Net.Function(remote):InvokeServer(table.unpack(args, 1, args.n)) end)
    return ok and type(result) == "table" and result or { ok = false, reason = "no answer" }
end

-- What goes to the main: { [key] = count }, at most 12 kinds.
function Trade.goods(d)
    local main, offer, kinds = Crew.main, {}, 0
    if not TradeConfig or not main then return offer, 0 end
    local left = {}
    for id, want in pairs(main.wants or {}) do left[id] = want.n end
    for _, row in ipairs(TradeConfig.Mine(d)) do
        local entry = row.entry
        if kinds >= TradeConfig.MAX_KINDS then break end
        if not row.blocked then
            local n = TradeConfig.Max(d, entry, offer)
            if entry.kind == "zombie" then
                n = math.min(n, left[entry.id] or 0)
                -- A young helper keeps its own team: it still has to grow.
                if Crew.mine.countries < CFG.HELPER_KEEPS_TEAM and table.find(d.team or {}, entry.id) then
                    n = math.min(n, (tonumber(d.zombies[entry.id]) or 0) - 1)
                end
            elseif not main.items or entry.def.kind ~= "equip" then
                n = 0
            end
            if n > 0 then
                offer[entry.key], kinds = n, kinds + 1
                if entry.kind == "zombie" then left[entry.id] = left[entry.id] - n end
            end
        end
    end
    return offer, kinds
end

local function offered(list)
    local result = {}
    for _, row in ipairs(list or {}) do result[row.k] = row.n end
    return result
end

function Trade.give()
    local main = Crew.main
    if not Set.trade or not main or Trade.busy or Trade.state or os.clock() < Trade.nextAt or not TradeConfig then return end
    if Player:GetAttribute(TradeConfig.ATTR) ~= "ok" then return end
    local other = Players:GetPlayerByUserId(main.id)
    if not other or other:GetAttribute(TradeConfig.ATTR) ~= "ok" then return end
    local offer, kinds = Trade.goods(data())
    if kinds == 0 then return end
    Trade.busy, Trade.nextAt = true, os.clock() + 90
    safe("trade", function()
        if not ask("Trade_Ask", "request", main.id).ok then return end
        local stop = os.clock() + 25
        repeat task.wait(0.2) until Trade.state or os.clock() > stop
        local state = Trade.state
        if not state or state.them.id ~= main.id then
            if not state then ask("Trade_Ask", "unrequest") end
            return
        end
        for key, n in pairs(offer) do
            local result = ask("Trade_Ask", "set", key, n)
            if not result.ok then
                offer[key] = nil
                if (tonumber(result.max) or 0) > 0 and ask("Trade_Ask", "set", key, result.max).ok then offer[key] = result.max end
            end
            task.wait(0.15)
        end
        stop = os.clock() + 60
        while Trade.state and os.clock() < stop and alive() do
            state = Trade.state
            local shown, same = offered(state.me.offer), next(offer) ~= nil
            for key, n in pairs(offer) do same = same and shown[key] == n end
            if same and state.phase == "open" and not state.me.ready and now() >= (state.lock or 0) then
                ask("Trade_Ask", "ready", state.v, true)
            end
            task.wait(0.5)
        end
        if Trade.state then ask("Trade_Ask", "cancel") end
    end)
    Trade.busy = false
end

-- The main's side.
function Trade.accept()
    local state = Trade.state
    if not state or not Set.main or not Set.trade or not Crew.ids[state.them.id] then return end
    if #(state.me.offer or {}) > 0 or #(state.them.offer or {}) == 0 then return end
    if state.phase == "open" and state.them.ready and not state.me.ready and now() >= (state.lock or 0) then
        ask("Trade_Ask", "ready", state.v, true)
    end
end

safe("trade events", function()
    link(Net.Event("Trade_Push").OnClientEvent, function(kind, info)
        if not alive() or type(info) ~= "table" then return end
        if kind == "request" then
            if Set.main and Set.trade and Crew.ids[info.from] and not Trade.state then
                task.wait(0.5)
                ask("Trade_Ask", "answer", info.from, true)
            end
        elseif kind == "state" then
            Trade.state = info
            if Crew.ids[info.them.id] then
                task.delay(0.6, function() -- the trade goes on without its window
                    if PixelUI.Panels.Current == "Trade" then pcall(PixelUI.Panels.Close) end
                end)
            end
        elseif kind == "closed" then
            if Trade.state and Trade.state.id == info.id then Trade.state = nil end
            if info.why == "done" then
                local parts = {}
                for _, list in ipairs({ info.got or {}, info.gave or {} }) do
                    for _, row in ipairs(list) do table.insert(parts, row.n .. "x " .. tostring(row.k)) end
                end
                log("TRADE done with " .. tostring(info.name) .. ": " .. table.concat(parts, ", "))
                Trade.nextAt = os.clock() + 25
            else
                log("trade closed: " .. tostring(info.why) .. " " .. tostring(info.reason or ""))
            end
        end
    end)
end)

--==============================================================--
-- EXCHANGE: sells doubles nobody in the crew can use, buys zombies that are cheaper than hatching
--==============================================================--

local Market = { view = {}, at = -1000, off = 0 }

function Market.open(d)
    return Set.exchange and ExchangeConfig and ExchangeConfig.Unlocked(d) and os.clock() >= Market.off
        and Player:GetAttribute(ExchangeConfig.ATTR) ~= false
end
local function slotsOf(d) return d.exchange and d.exchange.s or {} end
function Market.free(d)
    local free = 0
    for i = 1, ExchangeConfig.MAX_SLOTS do
        if ExchangeConfig.SlotOpen(d, i) and not (slotsOf(d)[i] or slotsOf(d)[tostring(i)]) then free = free + 1 end
    end
    return free
end
function Market.guide(entry)
    local view = Market.view[entry.key]
    if view and view.l and view.g then return view.g end
    local base = entry.base and Market.view[entry.base.key]
    return ExchangeConfig.Start(entry, base and base.l and base.g or nil)
end
function Market.running(d, key)
    for _, slot in pairs(slotsOf(d)) do
        if slot.b == key then return true end
    end
    return false
end

-- Things nobody of us can use: { entry, n }.
function Market.spare(d)
    local list, main = {}, Crew.main
    for id in pairs(d.zombies or {}) do
        local base = tradeable(id) and ExchangeConfig.Get("z_" .. id)
        if base then
            local own = math.max(Crew.useful(d, id) > 0 and table.find(d.team or {}, id) and math.huge or 0,
                main and main.wants and main.wants[id] and math.huge or 0)
            if own == 0 then
                for _, row in ipairs(ExchangeConfig.SellList(d, base)) do
                    -- active = the copy with the mutation the team fights with
                    if not row.active then table.insert(list, { entry = row.entry, n = row.n }) end
                end
            end
        end
    end
    -- Gear only after EQUIP BEST chose, and not while the main still wants it.
    if Team.gearKey ~= "" and not (main and main.items) then
        for id, count in pairs(d.items or {}) do
            local def, entry = Items.Defs[id], ExchangeConfig.Get("i_" .. id)
            if entry and (def.kind == "equip" or not Set.rare) and (tonumber(count) or 0) > 0 and not def.limited then
                table.insert(list, { entry = entry, n = ExchangeConfig.Sellable(d, entry) })
            end
        end
    end
    table.sort(list, function(a, b) return Market.guide(a.entry) > Market.guide(b.entry) end)
    return list
end

function Market.step()
    local d = data()
    if not d or os.clock() - Market.at < CFG.EXCHANGE_SECONDS or not Market.open(d) then return end
    Market.at = os.clock()
    for _, slot in pairs(slotsOf(d)) do
        local info = ExchangeConfig.SlotInfo(slot)
        if slot.st ~= "opening" and slot.st ~= "closing" and (info.items > 0 or info.shards > 0) then
            local result = ask("Exchange_Ask", "collect")
            if result.ok then log("exchange: collected") end
            task.wait(1)
            break
        end
    end
    local result = ask("Exchange_Ask", "market")
    if not result.ok or type(result.market) ~= "table" then
        Market.off = os.clock() + (result.reason == "region" and 1e6 or 300)
        return
    end
    Market.view = result.market
    d = data()
    -- One slot stays free: to buy.
    local free = Market.free(d) - 1
    for _, row in ipairs(Market.spare(d)) do
        if free <= 0 then break end
        local entry = row.entry
        if row.n > 0 and not Market.running(d, entry.key) then
            local view, guide = Market.view[entry.key] or {}, Market.guide(entry)
            local low, high = ExchangeConfig.Range(entry, guide)
            local price
            if view.b and view.b >= guide * CFG.SELL_NOW then
                price = view.b -- somebody waits with the shards: sold at once
            else
                price = math.max(guide * 0.7, math.min(guide, (view.s or math.huge) * 0.99))
            end
            price = math.clamp(math.floor(price), low, high)
            local n = math.min(row.n, ExchangeConfig.MAX_QTY)
            local placed = ask("Exchange_Ask", "place", entry.key, "s", price, n)
            if placed.ok then
                free = free - 1
                log(string.format("exchange: selling %dx %s for %s each", n, ExchangeConfig.FullName(entry), short(price)))
            else
                log("exchange: " .. entry.key .. " not placed: " .. tostring(placed.reason))
            end
            task.wait(1)
        end
    end
end

-- Zombies somebody sells right now, as offers for the shard plan.
function Market.offers(d, gain, offers)
    if not Market.open(d) or os.clock() - Market.at > CFG.EXCHANGE_SECONDS * 2 or Market.free(d) < 1 then return end
    for key, view in pairs(Market.view) do
        local entry = type(view) == "table" and view.s and (view.sn or 0) > 0 and ExchangeConfig.Get(key)
        if entry and entry.kind == "zombie" and not entry.variant and not Market.running(d, key)
            and view.s <= Market.guide(entry) * CFG.BUY_MAX then
            local value = gain(entry.id)
            if value > 0 then
                table.insert(offers, { kind = "buy", key = key, cost = view.s, value = value / view.s, name = "buy " .. entry.name })
            end
        end
    end
end

function Market.buy(offer)
    local result = ask("Exchange_Ask", "place", offer.key, "b", offer.cost, 1)
    Market.view[offer.key] = nil -- next time with a fresh price
    if not result.ok then return false end
    log("exchange: " .. offer.name .. " for " .. short(offer.cost))
    task.wait(1.5)
    ask("Exchange_Ask", "collect")
    task.wait(1)
    return true
end

--==============================================================--
-- SHARDS: fuse, mutations, hatch
--==============================================================--

-- Everything that costs shards answers one question: how much stronger does the team get per shard?
-- The best answer is paid first; a better one that is only minutes away is saved for.
local Lab = { hatched = 0, goal = "", why = "" }

-- What one hatched zombie of this kind would add to the own team.
function Lab.plainGains(d)
    local floor, slots = Team.levelFloor(d), Team.slots(d)
    local inTeam, weakest, count = {}, math.huge, 0
    for _, id in pairs(d.team or {}) do
        if type(id) == "string" and Defs.Zombies[id] then
            inTeam[id] = true
            weakest = math.min(weakest, Team.bare(d, id, floor))
            count = count + 1
        end
    end
    if count < slots then weakest = 0 end
    return function(id)
        local score = Team.bare(d, id, floor)
        if not inTeam[id] then return math.max(0, score - weakest) end
        local strain = Growth.Strain(d, id)
        local need = Growth.FuseCost(strain)
        if not need then return 0 end -- strain V: copies are worth nothing
        local state = Growth.FuseState(d, id, math.huge)
        if state ~= "copies" then return 0 end -- enough copies for the next fusion already
        return score * 0.15 / Growth.StatMult(strain) / need
    end
end

-- The same, and for a helper also what it would do for the main.
function Lab.gains(d)
    local plain, main = Lab.plainGains(d), Crew.main
    if not main or not main.wants or not Set.trade then return plain end
    local total, floor = 0, Team.levelFloor(d)
    for _, id in pairs(d.team or {}) do
        if type(id) == "string" and Defs.Zombies[id] then total = total + Team.bare(d, id, floor) end
    end
    return function(id)
        local want = main.wants[id]
        return plain(id) + (want and want.n > 0 and want.g * total * CFG.HELPER_WEIGHT or 0)
    end
end

-- Team strength one shard buys with this lever: real odds, luck boosts and the pity counter.
function Lab.perShard(d, stage, gain)
    local context = Odds.Context(d, stage, now())
    local base = Odds.Table(context)
    local price = Incubator.PriceOf(1, stage)
    local plain = 0
    for id, p in pairs(base.byId) do plain = plain + p * gain(id) end
    local rule = Odds.PityRule(stage)
    if not rule then return plain / price, math.huge end
    local hit = 0
    for _, row in ipairs(base.rarities) do
        if row.order >= rule.order then hit = hit + row.p end
    end
    local forced = 0
    for id, p in pairs(Odds.Table(Odds.WithPity(context)).byId) do forced = forced + p * gain(id) end
    -- Over the long run, and over just the rolls left to the next guaranteed one.
    local left = math.max(1, rule.every - Odds.PityCount(d, stage))
    local long = plain + forced * (1 - hit) ^ (rule.every - 1) / rule.every
    local near = plain + forced * (1 - hit) ^ (left - 1) / left
    return math.max(long, near) / price, near > long * 1.05 and left or math.huge
end

-- NORMAL gives the most per shard for almost everything; the dear levers win when only Void and up
-- still helps, when their guaranteed hatch is close, or when shards come in faster than NORMAL
-- can spend them. So: what the shards of the next minutes buy, for every lever.
function Lab.lever(d, gain, income)
    local budget = shards() + income * CFG.LUCK_MINUTES
    local top = Shop.Rules.CanHatch(d, 100, Incubator.Config.MULTI) and 100 or 50
    local best
    for stage, lever in ipairs(Incubator.Config.LUCK) do
        local value, left = Lab.perShard(d, stage, gain)
        local price = Incubator.PriceOf(1, stage)
        local rolls = budget / price
        if stage == 1 or rolls >= math.min(left, 30) then
            local spend = math.min(budget, Incubator.PriceOf(top, stage) * CFG.HATCH_CALLS * CFG.LUCK_MINUTES)
            local total = value * spend
            if not best or total > best.total then
                best = { stage = stage, total = total, value = value, left = left, name = lever.name, top = top }
            end
        end
    end
    local first = Incubator.PriceOf(top, 1) * CFG.HATCH_CALLS * CFG.LUCK_MINUTES
    best.why = best.left < math.huge and ("guaranteed hatch in " .. best.left)
        or best.stage == 1 and "most per shard"
        or budget > first and "more shards than NORMAL can spend" or "only the rarest still help"
    return best
end

function Lab.market(d, income)
    local offers, floor = {}, Team.levelFloor(d)
    for _, id in pairs(d.team or {}) do
        if type(id) == "string" and (tonumber((d.zombies or {})[id]) or 0) > 0 and Defs.Zombies[id] then
            local score = Team.bare(d, id, floor)
            local name = Defs.Zombies[id].name or id
            -- A helper does not fuse what the main is waiting for.
            local forMain = Crew.main and Set.trade and Crew.main.wants and Crew.main.wants[id]
            if Set.fuse and not forMain then
                local state, _, cost = Growth.FuseState(d, id, shards())
                if (state == "ready" or state == "shards") and cost and cost > 0 then
                    local strain = Growth.Strain(d, id)
                    local gain = score * 0.15 / Growth.StatMult(strain)
                    if strain + 1 == Mutations.SLOT2_STRAIN then gain = gain + score * 0.05 end -- second mutation slot
                    table.insert(offers, { kind = "fuse", id = id, cost = cost, value = gain / cost, name = "fuse " .. name })
                end
            end
            if Set.mutate and Mutations.Unlocked(d) then
                for slot = 1, Mutations.SlotCount(d, id) do
                    if not Mutations.Get(d, id, slot) then
                        local cost = Mutations.Cost(id)
                        table.insert(offers, { kind = "mutate", id = id, slot = slot, cost = cost, value = score * 0.08 / cost,
                            name = "mutation " .. name })
                        break
                    end
                end
            end
        end
    end
    if Set.hatch and not Incubator.Auto then
        local lever = Lab.lever(d, Lab.gains(d), income)
        Lab.why = lever.name .. " (" .. lever.why .. ")"
        if lever.value > 0 then
            table.insert(offers, { kind = "hatch", stage = lever.stage, top = lever.top, left = lever.left, value = lever.value,
                cost = Incubator.PriceOf(1, lever.stage), name = "hatch " .. lever.name })
        end
    end
    safe("exchange offers", Market.offers, d, Lab.gains(d), offers)
    table.sort(offers, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        return a.name < b.name
    end)
    return offers
end

function Lab.fuse(offer)
    local before = Growth.Strain(data(), offer.id)
    if not Growth.Fuse(offer.id) then return false end
    local wait = os.clock() + 4
    repeat task.wait(0.1) until Growth.Strain(data(), offer.id) > before or os.clock() > wait
    if Growth.Strain(data(), offer.id) <= before then return false end
    log(offer.name .. " to strain " .. (before + 1))
    return true
end

function Lab.mutate(id, slot, pay)
    local ok, result = pcall(function() return Net.Function("Mutations_Roll"):InvokeServer(id, slot, pay) end)
    if not ok or type(result) ~= "table" or not result.ok then return false end
    log("mutation roll on " .. (Defs.Zombies[id].name or id) .. " (" .. pay .. ")")
    task.wait(0.5)
    return true
end

-- saving: shards that belong to a better offer that is only minutes away.
function Lab.hatch(offer, saving)
    local d = data()
    local amount
    for _, n in ipairs({ 1, 10, 50, 100 }) do
        local allowed = n == 1 or Shop.Rules.CanHatch(d, n, Incubator.Config.MULTI)
        -- Up to the guaranteed hatch and not past it: after that the lever is judged again.
        if allowed and (n == 1 or n <= offer.left) and Incubator.PriceOf(n, offer.stage) <= shards() - saving then amount = n end
    end
    if not amount then return false end
    local ok, result = pcall(function() return Net.Function("Incubator_Roll"):InvokeServer(amount, offer.stage) end)
    if not ok or type(result) ~= "table" or not result.ok then return false end
    Lab.hatched = Lab.hatched + amount
    for _, hit in ipairs(result.results or { result }) do
        local z = Defs.Zombies[hit.zombieId or ""]
        local rarity = z and Defs.Rarities[z.rarity or ""]
        if rarity and (rarity.order >= 5 or hit.isNew and rarity.order >= 3) then
            log("hatched " .. rarity.name .. " " .. (z.name or hit.zombieId) .. (hit.isNew and " (new)" or ""))
        end
    end
    task.wait(0.7)
    return true
end

function Lab.step()
    -- Mutagen has no other use: every team slot below S. S and SS are never rolled over.
    local d = data()
    if not d then return end
    if Set.mutate and Mutations.Unlocked(d) and Mutations.Mutagen(d) >= Mutations.MUTAGEN_COST then
        local best
        for _, id in pairs(d.team or {}) do
            if type(id) == "string" and (tonumber((d.zombies or {})[id]) or 0) > 0 then
                for slot = 1, Mutations.SlotCount(d, id) do
                    local def = Mutations.Get(d, id, slot)
                    if not def or Mutations.Grades[def.grade].order < 4 then
                        local value = Team.bare(d, id) * (def and 1 or 1.5)
                        if not best or value > best.value then best = { id = id, slot = slot, value = value } end
                    end
                end
            end
        end
        if best then Lab.mutate(best.id, best.slot, "mutagen") end
    end
    for _ = 1, 12 do
        d = data()
        if not d or not alive() or Trade.busy then return end
        local _, income = Earn.rate()
        Lab.goal = ""
        local done, saving = false, 0
        for _, offer in ipairs(Lab.market(d, income)) do
            if offer.kind == "hatch" then
                done = Lab.hatch(offer, saving)
            elseif offer.cost <= shards() - saving then
                if offer.kind == "fuse" then
                    done = Lab.fuse(offer)
                elseif offer.kind == "buy" then
                    done = Market.buy(offer)
                else
                    done = Lab.mutate(offer.id, offer.slot, "shards")
                end
            elseif saving == 0 and offer.cost - shards() <= income * CFG.SAVE_MINUTES then
                saving = offer.cost
                Lab.goal = offer.name .. " " .. short(offer.cost)
            end
            if done then break end
        end
        if not done then return end
    end
end

--==============================================================--
-- FREE REWARDS
--==============================================================--

local GENES = { "Spillover", "CleanPlate", "DominoEffect", "TwinTrouble", "FreshMeat", "BackFromTheDead",
    "SecondHelping", "ShockBite", "CoughingFit", "AdrenalineRush", "BloodInTheWater", "SnackBreak", "PackLeader",
    "FinalFeast", "DeathRattle", "FleshFusion", "PatientZero", "BrainFood", "MaggotFarm", "ViralLoad",
    "StickyLanding", "AcidBlood", "MassHysteria", "LastGasp" }
local geneRank = {}
for i, id in ipairs(GENES) do geneRank[id] = i end

local Free = { dailyAt = -1000 }

function Free.claim()
    local d = data()
    if not d then return end
    for _, milestone in ipairs(Growth.Config.Milestones) do
        local _, tier, _, ready = Growth.Milestone(d, milestone)
        if tier and ready and Growth.Claim(milestone.id) then
            log("milestone " .. milestone.name)
            task.wait(1)
            return
        end
    end
    local growth = Growth.Of(d)
    local offer = growth.geneOffer or {}
    if (tonumber(growth.genePicks) or 0) > 0 and #offer > 0 then
        local best, bestRank
        for i, id in ipairs(offer) do
            local rank = (geneRank[id] or 50) + (Growth.GeneStacks(d, id) >= Growth.Config.GENE_MAX and 100 or 0)
            if not bestRank or rank < bestRank then best, bestRank = i, rank end
        end
        if Growth.PickGene(best) then
            log("gene " .. tostring(offer[best]))
            task.wait(1)
        end
    end
    if Daily.Ready(d, now()) and os.clock() - Free.dailyAt > 120 then
        Free.dailyAt = os.clock()
        -- Red every day it is offered: 4 or more of one color = the pure zombie, twice.
        local pair = Daily.PAIRS[Daily.Today(d)]
        local color = pair and (table.find(pair, "R") and "R" or pair[1]) or nil
        local ok, result = pcall(function() return Net.Function("Daily_Claim"):InvokeServer(color) end)
        if ok and type(result) == "table" and result.ok then log("daily reward claimed") end
    end
end

function Free.trial()
    if Shop.TrialState("Speed3x") == "ready" and Shop.StartTrial("Speed3x") then
        log("free 3x speed trial started (15 minutes)")
    end
    -- 15 minutes with the Plague King, once: kept for the first time nothing else gets through.
    if Buy.stuck and Shop.TrialState("PlagueKing") == "ready" and Shop.StartTrial("PlagueKing") then
        log("free Plague King trial started (15 minutes)")
        task.wait(2)
        local d = data()
        if not table.find(d.team or {}, "PlagueKing") then Incubator.SetTeamSlot(Team.slots(d), "PlagueKing") end
    end
end

-- Falling drops of a server event.
safe("event drops", function()
    local remote = Net.Event("AdminAbuse_Event")
    link(remote.OnClientEvent, function(message)
        if not alive() or not Set.claim or type(message) ~= "table" or message.kind ~= "drop" then return end
        local id = message.id
        if type(id) ~= "number" then return end
        task.delay(0.8 + math.random() * 1.2, function()
            if alive() then pcall(function() remote:FireServer({ kind = "claim", id = id }) end) end
        end)
    end)
end)

--==============================================================--
-- ITEMS
--==============================================================--

local CHEAP = { "CannedZombies", "AlarmClock", "RottenBurger", "StinkBomb" }
local RARE = { "TitanTonic", "FrenzyFizz", "GhostPotion", "FreezeBomb", "ShrinkRay", "LoveLetter", "PocketMeteor",
    "PatientBlood", "CloneVat", "KaijuJuice", "EvilMegaphone", "BlackHoleJar", "DoomsdayButton" }
local BREWS = { { "BrainJuice", "points" }, { "ShardMagnet", "shards" }, { "LuckySoda", "luck" } }
local Use = { at = 0 }

local function owned(id)
    local d = data()
    return d and d.items and (tonumber(d.items[id]) or 0) or 0
end

function Use.one(id)
    if owned(id) < 1 or not Items.Defs[id] or type(UseClient.Why) ~= "function" or UseClient.Why(id) then
        return false
    end
    local result = UseClient.Use(id)
    if type(result) == "table" and result.ok then
        log("used " .. Items.Defs[id].name)
        return true
    end
    return false
end

-- hard = a boss is on the map, or this country was lost before.
function Use.step(hard)
    local d = data()
    if not d or os.clock() - Use.at < 4 then return end
    Use.at = os.clock()
    for _, brew in ipairs(BREWS) do
        if Items.BrewLeft(d, brew[2]) <= 0 and Use.one(brew[1]) then return end
    end
    if Combat.Round.Phase ~= "playing" or not hard then return end
    if (tonumber(State.Get("infected")) or 0) <= 0 or (tonumber(State.Get("humansLeft")) or 0) < 6 then return end
    for _, id in ipairs(CHEAP) do
        if Use.one(id) then return end
    end
    if Set.rare then
        for _, id in ipairs(RARE) do
            if Use.one(id) then return end
        end
    end
end

--==============================================================--
-- ROUTE: push forward, farm when stuck
--   kinds: night (Nightmare), earth, space. Inside one kind every new country is as hard as the
--   next one, so a kind is closed after losing COUNTRIES_STUCK of them, until we are stronger.
--==============================================================--

local Route = {
    plan = nil,        -- { kind, country, night, farm = key or nil }
    losses = 0,        -- in the country we are in
    stuck = {},        -- [kind] = { marks = {country = true}, n, closed, power, clears, times }
    clears = 0,        -- farm rounds done
    farm = {},         -- [key] = { rate, round }
    drop = 0,          -- normal farm: this many ranks below the best
    mark = nil,        -- earnings at the start of the plan
    endless = nil,     -- how strong the horde was at the last Endless run
    busy = false,
}

local function kindOf(country, night)
    if night then return "night" end
    return Rules.IsSpace and Rules.IsSpace(country) and "space" or "earth"
end

function Route.open(kind)
    local s = Route.stuck[kind]
    if not s or not s.closed then return true end
    if Route.clears >= s.clears or Team.power() >= s.power * CFG.STRONGER then
        s.closed, s.marks, s.n = false, {}, 0
        return true
    end
    return false
end

function Route.fail(kind, country)
    local s = Route.stuck[kind]
    if not s then
        s = { marks = {}, n = 0, times = 0 }
        Route.stuck[kind] = s
    end
    if not s.marks[country] then
        s.marks[country] = true
        s.n = s.n + 1
    end
    if s.n >= CFG.COUNTRIES_STUCK then
        s.closed, s.power = true, Team.power()
        s.clears = Route.clears + math.min(CFG.FARM_CLEARS_MAX, CFG.FARM_CLEARS + 2 * s.times)
        s.times = s.times + 1
    end
end

-- How strong the humans are there (1 = the first country), waves and boss together.
function Route.hard(progress, kind, country)
    local hp, damage, bossHp, bossDamage
    if kind == "night" then
        local step = Rules.NightmareStep(progress, country)
        hp, damage = Rules.NightmareHpMult(step), Rules.NightmareDamageMult(step)
        bossHp, bossDamage = Rules.NightmareBossHpMult(step), Rules.NightmareBossDamageMult(step)
    else
        local tier, level = Rules.Tier(progress, country), Rules.Level(progress, country)
        local a, b, c = Rules.CountryCurve(level, progress, country)
        local help = Rules.LossHelp(progress, country)
        hp, damage = Rules.HpMult(tier) * a * help, Rules.DamageMult(tier) * b * help
        bossHp, bossDamage = Rules.BossHpMult(tier) * c * help, Rules.BossDamageMult(tier) * b * help
    end
    return (hp * damage * bossHp * bossDamage) ^ 0.25
end

-- Countries of this kind that are open and not beaten yet; the game's own choice first.
function Route.frontier(progress, kind)
    local marks = Route.stuck[kind] and Route.stuck[kind].marks or {}
    local night = kind == "night"
    local here = progress.currentCountry or ""
    local neighbors = Defs.Countries[here] and Defs.Countries[here].neighbors or {}
    local best, bestValue
    for _, id in ipairs(Rules.Ids()) do
        local fits
        if night then
            fits = not (Rules.IsSpace and Rules.IsSpace(id)) and not Rules.IsNightmareCleared(progress, id)
                and Rules.CanTravelNightmare(progress, id)
        else
            fits = kindOf(id, false) == kind and not Rules.IsCleared(progress, id) and Rules.CanTravel(progress, id)
        end
        if fits and #Rules.SceneList(id, progress) > 0 then
            local value = (marks[id] and -100 or 0) + (id == here and 2 or 0) + (table.find(neighbors, id) and 1 or 0)
            if not bestValue or value > bestValue then best, bestValue = id, value end
        end
    end
    return best
end

-- Points of all humans of one wave, on average.
function Route.worth(progress, country)
    local total, list = 0, Rules.SceneList(country, progress)
    for _, scene in ipairs(list) do
        for _, spawn in pairs(Defs.Scenes[scene].spawns or {}) do
            local human = Defs.Humans[spawn.human]
            total = total + (human and human.points or 0) * (spawn.count or 0)
        end
    end
    return total / math.max(1, #list)
end

-- Farm places: a beaten country, a beaten Nightmare country, Endless.
function Route.farmPlaces(progress)
    local places, cleared = {}, {}
    for _, id in ipairs(Rules.Ids()) do
        if Rules.IsCleared(progress, id) and kindOf(id, false) == "earth" and Rules.CanTravel(progress, id) then
            local rank = Rules.Rank(progress, id) or 1
            if rank <= Rules.MAX_TIER then table.insert(cleared, { id = id, rank = rank }) end -- pay stops growing there
        end
    end
    table.sort(cleared, function(a, b)
        if a.rank ~= b.rank then return a.rank > b.rank end
        return a.id < b.id
    end)
    if #cleared > 0 then
        -- Of the five hardest we can hold: the two with the most points per wave. Both get measured.
        local from = math.clamp(1 + Route.drop, 1, #cleared)
        local rich = {}
        for i = from, math.min(#cleared, from + 4) do
            local id = cleared[i].id
            table.insert(rich, { id = id, pay = Rules.PointsMult(Rules.Tier(progress, id)) * Route.worth(progress, id) })
        end
        table.sort(rich, function(a, b)
            if a.pay ~= b.pay then return a.pay > b.pay end
            return a.id < b.id
        end)
        for i = 1, math.min(2, #rich) do
            table.insert(places, { key = "earth " .. rich[i].id, country = rich[i].id, night = false, earth = true })
        end
    end
    if Set.nightmare and Rules.NightmareUnlocked(progress) then
        local red = Rules.NightmareEasiestRed(progress, {})
        if red and not (Rules.IsSpace and Rules.IsSpace(red)) then
            table.insert(places, { key = "night", country = red, night = true })
        end
    end
    if Set.endless and type(Endless.Play) == "function" and Endless.Unlocked() then
        table.insert(places, { key = "endless" })
    end
    return places
end

function Route.choose()
    local progress = WorldMap.Progress()
    local kinds = {}
    if Set.nightmare and Rules.NightmareUnlocked(progress) then table.insert(kinds, "night") end
    table.insert(kinds, "earth")
    if Rules.SpaceUnlocked and Rules.SpaceUnlocked(progress) then table.insert(kinds, "space") end
    -- Much stronger than at the last run: Endless pays shards and a gene for a new record. And one
    -- run every week, for the weekly board and its prizes.
    local week = math.floor((now() - 345600) / 604800)
    local stronger, gap = CFG.ENDLESS_STRONGER, CFG.ENDLESS_GAP
    if Set.main then stronger, gap = CFG.MAIN_STRONGER, CFG.MAIN_GAP end
    if Set.endless and Endless.Unlocked() and Rules.ClearedCount(progress) >= CFG.ENDLESS_FROM
        and os.clock() - (Route.endlessAt or -1e6) >= gap * 60
        and (Team.power() >= (Route.endless or 0) * stronger or Crew.mine.week ~= week) then
        return { kind = "endless", night = false, farm = "endless", record = true, week = week }
    end
    -- The easiest new country. Nightmare pays more and always gives a gene, so it may be a bit harder.
    local push, pushHard
    for _, kind in ipairs(kinds) do
        if Route.open(kind) then
            local country = Route.frontier(progress, kind)
            if country then
                local hard = Route.hard(progress, kind, country) * (kind == "night" and 0.85 or 1)
                if not pushHard or hard < pushHard then
                    push, pushHard = { kind = kind, country = country, night = kind == "night" }, hard
                end
            end
        end
    end
    Buy.stuck = push == nil
    if push then return push end
    local places = Route.farmPlaces(progress)
    local best, bestRate
    for _, place in ipairs(places) do
        local known = Route.farm[place.key]
        local rate = known and Route.clears - known.round <= CFG.RETEST and known.rate or math.huge
        if not bestRate or rate > bestRate then best, bestRate = place, rate end
    end
    if best then
        return { kind = best.key, country = best.country, night = best.night == true, farm = best.key, earth = best.earth }
    end
    -- Nothing beaten yet: stay with the first country.
    local country = Route.frontier(progress, "earth")
    return country and { kind = "earth", country = country, night = false } or nil
end

-- The farm round is over: what did it earn per minute?
function Route.settle()
    local plan, mark = Route.plan, Route.mark
    if not plan or not plan.farm or not mark then return end
    local minutes = (os.clock() - mark.t) / 60
    if minutes < 0.2 then return end
    local rate = ((Earn.points - mark.p) + (Earn.shards - mark.s) * CFG.SHARD_VALUE) / minutes
    local known = Route.farm[plan.farm]
    if known then rate = known.rate * 0.4 + rate * 0.6 end
    Route.farm[plan.farm] = { rate = rate, round = Route.clears }
    Route.clears = Route.clears + 1
    log(string.format("farm %s: %s per minute", plan.farm, short(rate)))
end

function Route.take(plan)
    Route.plan = plan
    Route.losses = 0
    Route.mark = { t = os.clock(), p = Earn.points, s = Earn.shards }
    if not plan then return end
    if plan.farm == "endless" then
        Route.endless, Route.endlessAt = math.max(Route.endless or 0, Team.power()), os.clock()
        Crew.mine.week = plan.week or Crew.mine.week
    end
    if plan.country then
        log((plan.farm and "farm " or "push ") .. countryName(plan.country) .. (plan.night and " (Nightmare)" or ""))
    else
        log("farm Endless")
    end
end

-- Goes to the plan now (not through the game's countdown after a beaten country).
function Route.go()
    local plan = Route.plan
    if not plan or Route.busy then return end
    Route.busy = true
    safe("travel", function()
        if plan.farm == "endless" then
            local ok, why = Endless.Play()
            if not ok then
                log("Endless did not start: " .. tostring(why))
                Route.farm.endless = { rate = 0, round = Route.clears }
                Route.take(Route.choose())
                plan = Route.plan
            end
        end
        if plan and plan.country then
            WorldMap.SetNightmareView(plan.night)
            local ok, why = WorldMap.Travel(plan.country, plan.night and "nightmare" or "normal")
            if not ok then log("travel to " .. countryName(plan.country) .. ": " .. tostring(why)) end
        end
    end)
    Route.busy = false
end

-- After a beaten country the game travels by itself: these two tell it where to.
ENV.PZA_ORIGINAL = ENV.PZA_ORIGINAL or { NextBest = Rules.NextBest, NightmareNextBest = Rules.NightmareNextBest }
local Original = ENV.PZA_ORIGINAL
local function steering()
    return alive() and Set.run and Set.route and Route.plan ~= nil and Route.plan.country ~= nil
end
Rules.NextBest = function(progress, country, ...)
    local plan = Route.plan
    if steering() and not plan.night and (plan.farm or plan.country ~= country)
        and Rules.CanTravel(progress, plan.country) then
        return plan.country
    end
    return Original.NextBest(progress, country, ...)
end
Rules.NightmareNextBest = function(progress, country, ...)
    local plan = Route.plan
    if steering() and plan.night and (plan.farm or plan.country ~= country)
        and Rules.CanTravelNightmare(progress, plan.country) then
        return plan.country
    end
    return Original.NightmareNextBest(progress, country, ...)
end

-- Fired by the game before its countdown starts, so the new plan is ready in time.
link(WorldMap.CountryCleared, function(country, _, night)
    if not alive() then return end
    safe("cleared", function()
        log("beaten: " .. countryName(country) .. (night and " (Nightmare)" or ""))
        if not Set.run or not Set.route then return end
        local plan = Route.plan
        if plan and plan.farm then
            Route.settle()
        else
            Route.stuck[kindOf(country, night == true)] = nil
            Route.drop = math.max(0, Route.drop - 1)
        end
        Route.take(Route.choose())
        if Route.plan then
            if Route.plan.farm == "endless" then
                task.spawn(Route.go)
            else
                WorldMap.SetNightmareView(Route.plan.night)
            end
        end
    end)
end)

link(WorldMap.WipedOut, function(country, _, wave)
    if not alive() then return end
    safe("lost", function()
        if not Set.run or not Set.route then return end
        Route.losses = Route.losses + 1
        local progress = WorldMap.Progress()
        local night = Rules.InNightmare(progress, country)
        local limit = night and CFG.LOSSES_NIGHT
            or (Rules.LossHelpOpen(progress, country) and CFG.LOSSES_HELPED or CFG.LOSSES)
        log(string.format("lost %s wave %s (%d/%d)", countryName(country), tostring(wave), Route.losses, limit))
        if Route.losses < limit then return end
        Route.leave(country, night)
    end)
end)

function Route.leave(country, night)
    local plan = Route.plan
    if plan and plan.farm then
        if plan.earth then Route.drop = Route.drop + 2 end
        Route.farm[plan.farm] = { rate = 0, round = Route.clears }
    else
        Route.fail(kindOf(country, night), country)
    end
    Route.take(Route.choose())
    task.delay(1, function()
        if alive() and Set.run and Set.route then Route.go() end
    end)
end

--==============================================================--
-- POPUPS: everything that covers the screen or stops the clock
--==============================================================--

local Skip = { pausedAt = nil, old = {} }
local function optional(...)
    local args = { ... }
    local ok, result = pcall(function()
        local at = RS
        for _, name in ipairs(args) do at = at:FindFirstChild(name) end
        return require(at)
    end)
    return ok and type(result) == "table" and result or nil
end
local News, UpdateLog, Intro, BossShow, Revive = optional("NewsReport"), optional("UpdateLog", "Client"), optional("Intro"),
    optional("BossShow"), optional("Shop", "ReviveOffer")

-- The VS card, the slow motion and the 6 seconds of the paid revive offer after a loss.
local SHORT = {
    { BossShow and BossShow.Config, { CardTime = 0.4, CardAuto = 0.4, CardFast = 0.4, FinishTime = 0.3, LastTime = 0.15, LastFast = 0.1 } },
    { Revive, { OFFER_SECONDS = 0.2 } },
}
function Skip.tune(on)
    for i, row in ipairs(SHORT) do
        if type(row[1]) == "table" then
            Skip.old[i] = Skip.old[i] or table.clone(row[1])
            for key, value in pairs(row[2]) do
                if Skip.old[i][key] ~= nil then row[1][key] = on and value or Skip.old[i][key] end
            end
        end
    end
end

function Skip.step()
    local gui = Player:FindFirstChild("PlayerGui")
    local function shown(name)
        local screen = gui and gui:FindFirstChild(name)
        return screen and screen:IsA("ScreenGui") and screen.Enabled and screen or nil
    end
    if Intro and Intro.Skip and shown("PZI_IntroSkip") then pcall(Intro.Skip) end
    if News and News.Skip and shown("PZI_NewsReport") then pcall(News.Skip) end
    if UpdateLog and UpdateLog.Close and shown("PZI_UpdateLog") then pcall(UpdateLog.Close) end
    local offline = shown("PZI_OfflineReward") -- already paid by the server, this is only the message
    if offline then
        offline.Enabled = false
        offline:SetAttribute("Settled", true)
    end
    local hints = PixelUI.Hints
    if type(hints) == "table" and hints.Running == true and type(hints.Stop) == "function" then
        hints.Seen = true
        pcall(function() Net.Event("PixelUI_SetSetting"):FireServer("hintsSeen", true) end)
        pcall(hints.Stop)
        log("tutorial skipped")
    end
    -- The clock stands still: no window = go on at once, a window you may be reading = after 45 s.
    if State.Get("paused") == true then
        Skip.pausedAt = Skip.pausedAt or os.clock()
        if os.clock() - Skip.pausedAt > (PixelUI.Panels.Current and 45 or 4) then
            Skip.pausedAt = nil
            if PixelUI.Panels.Current then pcall(PixelUI.Panels.Close) end
            if type(Game.SetPaused) == "function" then pcall(Game.SetPaused, false) end
        end
    else
        Skip.pausedAt = nil
    end
end

--==============================================================--
-- BATTLE
--==============================================================--

-- Where and when zombies drop is left to the game's own AUTO. Tested with the game's battle code
-- outside Roblox: 7 own placement rules did not beat it, 15 other settings of it were all a tie.
-- A V2 that ran before changed its settings: put them back.
if ENV.PZA_AUTO then
    for key, value in pairs(ENV.PZA_AUTO) do Placement.Config.Auto[key] = value end
end

local Battle = { left = nil, leftAt = os.clock(), waitingAt = nil, overAt = nil, resting = false }

function Battle.locked()
    local at = Player:GetAttribute("AutoBattleUnlockAt")
    return type(at) == "number" and math.max(0, at - now()) or 0
end

function Battle.hard()
    if Route.losses > 0 then return true end
    local store = Game.World.store
    for i = 1, store.hi do
        if store.alive[i] and Combat.IsBoss(i) then return true end
    end
    return false
end

function Battle.step()
    local locked = Battle.locked()
    if locked > 0 then
        Status.head = string.format("The game unlocks AUTO in %d:%02d - play by hand until then", locked // 60, locked % 60)
        return
    end
    if State.Get("autoPlace") ~= true then State.Set("autoPlace", true) end
    if State.Get("autoBattle") ~= true then State.Set("autoBattle", true) end
    if State.Get("skipTravel") ~= true then
        State.Set("skipTravel", true)
        pcall(function() Net.Event("PixelUI_SetSetting"):FireServer("skipTravel", true) end)
    end
    local speed = Shop.Has("Speed3x") and 3 or 2 -- 3x only with the pass or the free trial
    if State.Get("speed") ~= speed then Game.SetSpeed(speed) end

    local run = Endless.Run
    if run then
        Status.head = "Endless wave " .. tostring(run.wave) .. (run.over and " (over)" or "")
        if run.over then
            Battle.overAt = Battle.overAt or os.clock()
            if os.clock() - Battle.overAt > 3 then -- time for the record and its gene
                Battle.overAt = nil
                log("Endless: " .. tostring(run.survived) .. " waves")
                Route.settle()
                Endless.Leave()
                pcall(PixelUI.Panels.Close)
                if Set.route then
                    Route.take(Route.choose())
                    Route.go()
                end
            end
        end
        return
    end
    Battle.overAt = nil

    local progress = WorldMap.Progress()
    local country = progress.currentCountry or ""
    Status.head = country == "" and "First lab wave" or string.format("%s%s  wave %d/%d  humans %d  horde %d",
        countryName(country), Rules.InNightmare(progress, country) and " (Nightmare)" or "", progress.sceneIndex or 1,
        #Rules.SceneList(country, progress), tonumber(State.Get("humansLeft")) or 0, tonumber(State.Get("infected")) or 0)

    -- The very first country, or the map stayed open after a beaten one.
    if WorldMap.Picking() or WorldMap.Waiting() then
        Battle.waitingAt = Battle.waitingAt or os.clock()
        if os.clock() - Battle.waitingAt > (WorldMap.Picking() and 3 or 10) then
            Battle.waitingAt = nil
            if Set.route then
                Route.take(Route.choose())
                Route.go()
            else
                WorldMap.Travel(Original.NextBest(progress, country ~= "" and country or nil), "normal")
            end
        end
        return
    end
    Battle.waitingAt = nil

    -- Nobody turned for minutes: a human nobody can reach.
    local left = State.Get("humansLeft")
    if left ~= Battle.left or Combat.Round.Phase ~= "playing" or State.Get("paused") then
        Battle.left, Battle.leftAt = left, os.clock()
    elseif os.clock() - Battle.leftAt > CFG.STUCK_SECONDS and country ~= "" and Set.route then
        Battle.leftAt = os.clock()
        log("stuck in " .. countryName(country) .. ", leaving")
        Route.leave(country, Rules.InNightmare(progress, country))
    end
end

-- Team and gear between two waves.
link(Combat.Round.Ended, function()
    if not alive() or not Set.team then return end
    task.spawn(Team.equip)
end)

--==============================================================--
-- STAYING ONLINE
--==============================================================--

link(Player.Idled, function()
    if not alive() then return end
    pcall(function()
        local VirtualUser = game:GetService("VirtualUser")
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end)

local function queueSelf()
    pcall(function()
        if type(queue_on_teleport) == "function" and isfile("pza_autorun.lua") then
            queue_on_teleport([[pcall(function() loadstring(readfile("pza_autorun.lua"))() end)]])
        end
    end)
end
queueSelf() -- the game itself rejoins idle players

local rejoining = false
link(GuiService.ErrorMessageChanged, function(text)
    if not alive() or not Set.rejoin or rejoining or type(text) ~= "string" or text == "" then return end
    rejoining = true
    log("disconnected: " .. text)
    flushLog()
    task.spawn(function()
        while alive() do
            task.wait(5)
            pcall(function() TeleportService:Teleport(PLACE, Player) end)
            task.wait(15)
        end
    end)
end)

--==============================================================--
-- WINDOW
--==============================================================--

local Gui = Instance.new("ScreenGui")
Gui.Name = "PZA_AutoFarm"
Gui.ResetOnSpawn = false
Gui.DisplayOrder = 950
Gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
if not pcall(function() Gui.Parent = type(gethui) == "function" and gethui() or CoreGui end) then
    Gui.Parent = Player:WaitForChild("PlayerGui")
end

local DARK, ROW, GREEN, GREY = Color3.fromRGB(20, 22, 28), Color3.fromRGB(32, 35, 44), Color3.fromRGB(104, 196, 72),
    Color3.fromRGB(84, 88, 102)
local function make(class, parent, props)
    local object = Instance.new(class)
    for key, value in pairs(props) do object[key] = value end
    object.Parent = parent
    return object
end
local function round(object, px) make("UICorner", object, { CornerRadius = UDim.new(0, px) }) end
local function label(parent, props)
    local base = { BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = 13, TextColor3 = Color3.fromRGB(226, 230, 238),
        TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Text = "" }
    for key, value in pairs(props) do base[key] = value end
    return make("TextLabel", parent, base)
end

local Main = make("Frame", Gui, { Size = UDim2.fromOffset(360, 440), Position = UDim2.new(0, 90, 0.5, -200),
    BackgroundColor3 = DARK, BorderSizePixel = 0, Active = true, ClipsDescendants = true })
round(Main, 8)
make("UISizeConstraint", Main, { MaxSize = Vector2.new(360, 440) })
local Header = make("Frame", Main, { Size = UDim2.new(1, 0, 0, 36), BackgroundTransparency = 1, Active = true })
label(Header, { Text = "Zombie Apocalypse " .. VERSION, Font = Enum.Font.GothamBold, TextSize = 14,
    Size = UDim2.new(1, -90, 1, 0), Position = UDim2.fromOffset(12, 0) })
local function headerButton(text, x)
    return make("TextButton", Header, { Text = text, Size = UDim2.fromOffset(30, 26), Position = UDim2.new(1, x, 0, 5),
        BackgroundColor3 = ROW, BorderSizePixel = 0, Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = Color3.new(1, 1, 1) })
end
local FoldButton, CloseButton = headerButton("-", -72), headerButton("X", -36)
round(FoldButton, 6)
round(CloseButton, 6)

local Info = {}
for i, key in ipairs({ "head", "phase", "plan", "luck", "earn", "crew", "last" }) do
    Info[key] = label(Main, { Size = UDim2.new(1, -24, 0, 18), Position = UDim2.fromOffset(12, 36 + (i - 1) * 18),
        TextSize = 12, TextColor3 = i == 1 and Color3.fromRGB(170, 255, 110) or Color3.fromRGB(190, 196, 208) })
end

local List = make("ScrollingFrame", Main, { Size = UDim2.new(1, -16, 1, -176), Position = UDim2.fromOffset(8, 168),
    BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 4, CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y })
make("UIListLayout", List, { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder })

for i, row in ipairs(SWITCHES) do
    local key = row[1]
    local line = make("TextButton", List, { Size = UDim2.new(1, -8, 0, 30), LayoutOrder = i, BackgroundColor3 = ROW,
        BorderSizePixel = 0, AutoButtonColor = false, Text = "" })
    round(line, 6)
    label(line, { Text = row[2], Size = UDim2.new(0.5, -10, 1, 0), Position = UDim2.fromOffset(10, 0) })
    label(line, { Text = row[3], TextSize = 11, TextColor3 = Color3.fromRGB(140, 146, 160),
        Size = UDim2.new(0.5, -56, 1, 0), Position = UDim2.new(0.5, 0, 0, 0) })
    local mark = make("TextLabel", line, { Size = UDim2.fromOffset(42, 20), Position = UDim2.new(1, -48, 0.5, -10),
        BorderSizePixel = 0, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = Color3.new(1, 1, 1) })
    round(mark, 5)
    local function show()
        mark.Text = Set[key] and "ON" or "OFF"
        mark.BackgroundColor3 = Set[key] and GREEN or GREY
    end
    show()
    line.Activated:Connect(function()
        Set[key] = not Set[key]
        show()
        saveSettings()
        log(row[2] .. (Set[key] and " ON" or " OFF"))
        if key == "skip" then Skip.tune(Set.skip) end
        if key == "main" then Crew.at = nil end
        if key == "run" then
            if not Set.run then
                State.Set("autoBattle", false)
                State.Set("autoPlace", false)
            end
        end
    end)
end

local folded = false
FoldButton.Activated:Connect(function()
    folded = not folded
    FoldButton.Text = folded and "+" or "-"
    List.Visible = not folded
    Main.Size = UDim2.fromOffset(360, folded and 168 or 440)
end)

do -- drag
    local from, start
    Header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            from, start = input.Position, Main.Position
        end
    end)
    link(UIS.InputChanged, function(input)
        if from and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local move = input.Position - from
            Main.Position = UDim2.new(start.X.Scale, start.X.Offset + move.X, start.Y.Scale, start.Y.Offset + move.Y)
        end
    end)
    link(UIS.InputEnded, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then from = nil end
    end)
end

ENV.PZA_STOP = function()
    if not Session.alive then return end
    Session.alive = false
    for _, connection in ipairs(Session.links) do pcall(function() connection:Disconnect() end) end
    Rules.NextBest, Rules.NightmareNextBest = Original.NextBest, Original.NightmareNextBest
    Skip.tune(false)
    flushLog()
    Gui:Destroy()
end
CloseButton.Activated:Connect(function() ENV.PZA_STOP() end)

--==============================================================--
-- LOOPS
--==============================================================--

local function ready()
    return WorldMap.Started and WorldMap.Panel and Placement.Started and Growth.Started and Growth.Fuse and Upgrades.Started
        and Upgrades.Buy and Incubator.Started and Incubator.PriceOf and Endless.Started and Levels.Started and data() ~= nil
end

task.spawn(function()
    while alive() and not ready() do task.wait(0.5) end
    if not alive() then return end
    log("started " .. VERSION .. ", countries beaten: " .. Rules.ClearedCount(WorldMap.Progress()))
    Skip.tune(Set.skip)

    -- Go on where the save is: an unbeaten country stays the goal.
    local progress = WorldMap.Progress()
    local country = progress.currentCountry or ""
    local night = Rules.InNightmare(progress, country)
    local beaten = country ~= "" and (night and Rules.IsNightmareCleared(progress, country)
        or not night and Rules.IsCleared(progress, country))
    if country ~= "" and not beaten then
        Route.take({ kind = kindOf(country, night), country = country, night = night })
    elseif country ~= "" and Set.run and Set.route and not Endless.Run and Battle.locked() <= 0 then
        Route.take(Route.choose())
        Route.go()
    end

    -- Everything that spends: one after the other, never two requests at once.
    task.spawn(function()
        while alive() do
            safe("crew", function()
                if Crew.at and os.clock() - Crew.at < 10 then return end
                Crew.at = os.clock()
                Crew.step(data(), Lab.plainGains(data()))
                Crew.follow()
            end)
            Trade.give()
            if Set.claim then safe("claim", Free.claim) end
            if Set.trial then safe("trial", Free.trial) end
            if Set.upgrades then safe("upgrades", Buy.upgrades) end
            if Set.exchange then safe("exchange", Market.step) end
            if Set.fuse or Set.mutate or Set.hatch then safe("lab", Lab.step) end
            if Set.team then
                if Combat.Round.Phase == "waiting" then Team.equip() end
                safe("gear", Team.gear)
            end
            task.wait(3)
        end
    end)

    -- A line to learn from: how fast is every phase, where is the time lost?
    local function report()
        local d = data()
        local stage, cleared = phase()
        local team = {}
        for _, id in pairs(d.team or {}) do
            if Defs.Zombies[id] then
                table.insert(team, string.format("%s L%d S%d", id, Levels.Level(d, id), Growth.Strain(d, id)))
            end
        end
        local p, s = Earn.rate()
        log(string.format("REPORT " .. Crew.role() .. " %s countries %d nightmare %d power %s points %s (%s/min) shards %s (%s/min) luck %s team %s",
            stage.name, cleared, Rules.NightmareCount(WorldMap.Progress()), short(Team.power()), short(points()), short(p),
            short(shards()), short(s), Lab.why, table.concat(team, ", ")))
    end

    local tick = 0
    while alive() do
        tick = tick + 1
        if Set.run then
            safe("battle", Battle.step)
            if Set.items then safe("items", function() Use.step(Battle.hard()) end) end
        else
            Status.head = "Auto battle is off"
        end
        if Set.skip then safe("popups", Skip.step) end
        if Trade.state then safe("trade accept", Trade.accept) end
        if tick % 10 == 1 then Earn.step() end
        if tick % 300 == 60 then safe("report", report) end
        if tick % 15 == 0 then flushLog() end
        safe("status", function()
            local plan = Route.plan
            Status.plan = not Set.route and "Route: the game's own order"
                or plan and ((plan.farm and "Farming " or "Pushing ") .. (plan.country and countryName(plan.country) or "Endless")
                    .. (plan.night and " (Nightmare)" or "") .. "   losses " .. Route.losses) or "Route: starting"
            local stage, cleared = phase()
            Status.phase = string.format("%s GAME (%d countries): %s", stage.name, cleared, stage.goal)
            Status.luck = "Luck: " .. (Lab.why ~= "" and Lab.why or "-")
            local saving = {}
            if Buy.goal ~= "" then table.insert(saving, Buy.goal) end
            if Lab.goal ~= "" then table.insert(saving, Lab.goal) end
            if #saving > 0 then Status.luck = Status.luck .. "   saving: " .. table.concat(saving, ", ") end
            local p, s = Earn.rate()
            Status.earn = string.format("%s points/min   %s shards/min   hatched %d", short(p), short(s), Lab.hatched)
            local role = Crew.role()
            Status.crew = role == "SOLO" and "Crew: no MAIN online (" .. Crew.count .. " account)"
                or role == "MAIN" and string.format("Crew: MAIN, %d helper online", Crew.count - 1)
                or string.format("Crew: HELPER of %s%s", tostring(Crew.main.name),
                    Crew.main.job == game.JobId and " (same server)" or " (other server)")
            Status.last = Log.lines[#Log.lines] or ""
        end)
        for key, object in pairs(Info) do object.Text = Status[key] end
        task.wait(1)
    end
end)
