-- PIXEL ZOMBIE APOCALYPSE | AUTO FARM V4.4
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
--   * Team:    every zombie has a worth measured in the game's own battle code (stats AND ability).
--              Hard places: the strongest team of today. Easy places: one slot trains a new zombie
--              that will be stronger later; it joins the real team once it really is
--   * Free:    milestones, genes, daily serum, event drops, the free 3x speed trial
--   * Popups:  tutorial, news, update log, VS card and the revive offer do not cost time
--   * Exchange (from 10 countries): sells doubles, buys zombies that are cheaper than hatching.
--              Players make the prices: it remembers them, waits in expensive hours, buys the dips
--   * Chase:   Void, Omega, Cataclysm, Eternal: saves for one as soon as that beats every other
--              way to spend the shards; the window shows which one and how long it takes
--   * Crew:    one MAIN account, the others (HELPERS, same PC or linked by the website) hatch for it, join its server and
--              give it their Extinction+ zombies and Divine+ gear with the game's own Trade
--   * Stays on: no AFK kick, joins again after a disconnect
--
-- Website (accounts on different devices): every account shows up there with its username; press Accept
-- once. Its key is private: it stays in pza_web_<id>.json on the device, never write it into this file.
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

-- Raids and co-op run on servers of their own: nothing to farm there, and travelling would spoil the
-- fight. The script waits for the way back to the normal server.
do
    local coop, from, mode = RS:WaitForChild("Coop", 10), os.clock(), nil
    repeat
        mode = coop and coop:GetAttribute("Mode")
        if not mode then task.wait(0.2) end
    until mode or not coop or os.clock() - from > 10
    if mode and mode ~= "lobby" then
        pcall(function()
            queue_on_teleport(isfile("pza_autorun.lua") and [[pcall(function() loadstring(readfile("pza_autorun.lua"))() end)]]
                or string.format("pcall(function() loadstring(game:HttpGet(%q))() end)", ENV.PZA_SRC
                    or "https://raw.githubusercontent.com/petinjusemarang/mobilelegend/refs/heads/main/zom2.lua"))
        end)
        return
    end
end

local VERSION = "V4.4"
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
    BUY_MAX = 1.15,        -- never buys above this part of the usual price of the last days
    PATIENCE = 30,         -- an offer this many minutes away counts half
    CHASE_MINUTES = 120,   -- never saves longer than this for one thing
    HORIZON = 1000,        -- "later" = after this many more turned humans for each zombie (about 1-2 hours)
    TRAIN_GAIN = 1.1,      -- a new zombie is trained when it will be this much better than the one it replaces
    REST_MINUTES = 8,      -- after a loss only the strongest team for this long
    SELL_BELOW = 4,        -- spare gear up to this rarity is sold (4 = Epic)
}

local Session = { alive = true, links = {}, won = 0, lost = 0 }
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
    { "run", "Auto battle", "Plays wave after wave" },
    { "route", "Smart route", "Takes new countries, earns when stuck" },
    { "nightmare", "Nightmare", "When it is easier than the next country" },
    { "endless", "Endless", "Record runs, and earning while stuck" },
    { "upgrades", "Buy upgrades", "With mutation points, best value first" },
    { "hatch", "Hatch zombies", "With shards, best lever for your income" },
    { "fuse", "Fuse zombies", "Only zombies the team uses" },
    { "mutate", "Roll mutations", "Keeps S and SS" },
    { "team", "Best team and gear", "Checked after every wave" },
    { "sell", "Sell spare gear", "Epic and below" },
    { "claim", "Claim free rewards", "Milestones, genes, daily" },
    { "items", "Use battle items", "Cheap ones and 2x boosts" },
    { "rare", "Use rare items too", "Divine and up, in hard fights" },
    { "trial", "Free trials", "3x speed, Plague King" },
    { "rejoin", "Rejoin on disconnect", "Comes back to the game by itself" },
    { "skip", "Skip popups", "Tutorial, news, FREE windows" },
    { "exchange", "Exchange", "Sells doubles, buys what the team needs" },
    { "main", "This is the main account", "On for one account only" },
    { "trade", "Trade between accounts", "Helpers give to the main" },
    { "follow", "Join the main's server", "Helpers, needed to trade" },
}
local Set = {}
for _, row in ipairs(SWITCHES) do Set[row[1]] = true end
Set.rare, Set.main = false, false
Set.undercut = 10 -- percent under the cheapest seller on the Exchange; changed on the website

local FILE = "pza_auto_" .. Player.UserId .. ".json"
local function saveSettings()
    pcall(function() writefile(FILE, HttpService:JSONEncode(Set)) end)
end
pcall(function()
    if isfile(FILE) then
        for key, value in pairs(HttpService:JSONDecode(readfile(FILE))) do
            if Set[key] ~= nil and type(value) == type(Set[key]) then Set[key] = value end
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
local identity = setthreadidentity or setidentity or set_thread_identity or function() end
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

-- The same for the steps of the main loop, each in its own thread: a game call that never answers
-- stops only its own step, and the log says where.
local running = {}
local function guard(name, fn)
    local old = running[name]
    if old then
        local seconds = os.clock() - old.t
        if seconds > 20 and not old.told then
            old.told = true
            log("STUCK in " .. name .. ": " .. tostring(debug.traceback(old.thread)):gsub("%s*\n%s*", " < "))
        end
        if seconds < 90 then return end
    end
    local entry = { t = os.clock() }
    running[name] = entry
    entry.thread = coroutine.create(function()
        safe(name, fn)
        if running[name] == entry then running[name] = nil end
    end)
    task.spawn(entry.thread)
end

--==============================================================--
-- GAME MODULES
--==============================================================--

local Status = { chase = "", team = "", crew = "", head = "Waiting for the game...", phase = "", plan = "", luck = "", earn = "", last = "" }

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

-- What a zombie is worth in a fight when all have the same level (Walker = 1), ability and stock
-- included. Measured: the game's own battle code, outside Roblox, in Japan, Japan (Nightmare) and
-- USA (Nightmare) with tanks, snipers and bosses. The stats alone say little: a Leviathan has nine
-- times the stats of a Screamer and wins less.
Team.WORTH = {
    -- Rotten
    Stumbler = 1.5, Gnasher = 1.2, Walker = 1, Shuffler = 1, Crawler = 1, Mutt = 0.8,
    -- Festering
    Legger = 2.5, SporeHead = 2.1, Burner = 2.1, Bloatbag = 1.8, Lurker = 1.1,
    -- Rabid
    Juggernaut = 3, Wailer = 2, Hocker = 1.5, Frostbite = 1.5, Leaper = 1.4, Ripper = 0.6,
    -- Plagued
    RiotHusk = 5.3, Wrecker = 3.5, Splitter = 3.5, Mimic = 3.3, Screamer = 3.1, Ember = 3.1, Leech = 2.6, Broodmother
    = 1.9,
    -- Abomination
    Molotov = 6.5, LiveWire = 5.3, Gravecaller = 3.3, Titan = 3.1, Stitcher = 2.8, Hurler = 0.8,
    -- Nightmare
    Blitz7 = 20.1, Stalker = 8.6, Puppeteer = 7.9, Crusher7 = 4.3, TermiteQueen = 3.9, Gloop7 = 3.7, Hivemind = 2.8,
    Ratking = 2.2, Admin = 2.1,
    -- Extinction
    Chimera = 17.6, Glutton = 11, Leviathan = 5.7, SubjectZero = 5.2, Host = 4.7,
    -- Apocalypse
    PlagueKing = 116.2, Gearhead = 57, Kraken = 26.8, WreckingBall = 18.3, Digger = 17.4, Stormcaller = 13.1, Shrinker
    = 12.8, MadameHex = 3.4,
    -- Void
    BlackHole = 96.4, Rainmaker = 60.8, TickTock = 58.9, Goalie = 42.2, Phantom = 26.9, Tremor = 23.8,
    -- Omega
    Parasite = 101.3, Magnetar = 66.4, Goliath = 38.1, Gatekeeper = 6.7, QueenEclipse = 6.6,
    -- Cataclysm
    Starfall = 347.5, Rift = 150.3, Legion = 98.6,
    -- Eternal
    Pulsar = 491.9, Nebula = 198.1,
}

-- Not measured (new after an update): from the stats, like the average of its rarity.
function Team.worth(id)
    local known = Team.WORTH[id]
    if known then return known end
    local z = Defs.Zombies[id]
    local rarity = z and Defs.Rarities[z.rarity or ""]
    if not z then return 0 end
    local base = math.sqrt((z.hp or 1) * (z.damage or 1) * (z.attackRate or 1)) / 24.5
    return base ^ 0.9 * math.sqrt(rarity and rarity.statMult or 1) * 0.6
end

local Infection
pcall(function() Infection = require(RS:WaitForChild("Balance", 10):WaitForChild("Infection", 10)) end)

-- A level gives 1.5% stats, and below 40 a zombie also turns fewer humans and in a smaller circle.
local function levelWorth(level)
    local worth = Levels.StatMult(level)
    if Infection then
        worth = worth * (Infection.TurnChance(level) / Infection.TurnChance(40)) ^ 0.7 * Infection.RadiusMult(level) ^ 0.3
    end
    return worth
end

-- level: what it is counted as; nil = the level it has.
function Team.score(d, id, level)
    local z = Defs.Zombies[id]
    if not z then return 0 end
    local stats = Items.StatsFor(d, id)
    local mutation = 1 + ((stats.hp or 0) + (stats.damage or 0) + (stats.atkSpeed or 0)) / 3
    local fresh = Upgrades.Rules.Level(d, "FreshBatch")
    local stock = Team.stock(d, id)
    return 10 * Team.worth(id) * Growth.StatMult(Growth.Strain(d, id)) * levelWorth(level or Levels.Level(d, id)) * mutation
        * (stock / math.max(1, stock - fresh)) ^ 0.6
end

-- Without gear: gear moves to whoever is in the team, it must not decide who gets in.
function Team.now(d, id, level)
    return Team.score({ mut = d.mut, growth = d.growth, zombieXp = d.zombieXp, upgrades = d.upgrades }, id, level)
end

-- The same after HORIZON more humans: the first levels are quick, so a fresh zombie catches up.
function Team.later(d, id)
    return Team.now(d, id, (Levels.FromXp(Levels.Xp(d, id) + CFG.HORIZON * Levels.XP_PER_HUMAN)))
end

function Team.slots(d)
    return Shop.Rules.Slots(d, Incubator.Config.BASE_SLOTS, Incubator.Config.MAX_SLOTS)
end

-- The best group of this size. 330 random teams were tested for a bonus of mixing roles (tanks, stunners,
-- summoners, area): there is none that can be measured. What counts is the worth of every member.
function Team.best(list, size, key)
    table.sort(list, function(a, b)
        if a[key] ~= b[key] then return a[key] > b[key] end
        return a.id < b.id
    end)
    local best = {}
    for i = 1, math.min(size, #list) do best[i] = list[i] end
    return best
end

-- Wins follow the DOUBLINGS of every member added up: one member twice as strong helps as much as
-- another one twice as strong. So everything that is bought is counted in doublings.
Team.EMPTY = 1.7 -- an empty slot, on the same scale
function Team.doublings(new, old)
    return math.log(math.max(new, Team.EMPTY) / math.max(old, Team.EMPTY), 2)
end

function Team.owned(d)
    local list = {}
    for id, count in pairs(d.zombies or {}) do
        local z = Defs.Zombies[id]
        if (tonumber(count) or 0) > 0 and z and (z.rollable or z.exclusive) then
            table.insert(list, { id = id, now = Team.now(d, id), later = Team.later(d, id) })
        end
    end
    -- The free trial: he is not in the bag, but he may be used.
    if (tonumber((d.zombies or {}).PlagueKing) or 0) <= 0 and Defs.Zombies.PlagueKing and table.find(d.team or {}, "PlagueKing")
        and Shop.Has("PlagueKing") then
        table.insert(list, { id = "PlagueKing", now = 1e9, later = 0 })
    end
    return list
end

-- The team we are going to have: shards are spent on these. { [id] = true }, and the weakest of them.
function Team.goal(d)
    local slots, set, weakest, count = Team.slots(d), {}, math.huge, 0
    for _, entry in ipairs(Team.best(Team.owned(d), slots, "later")) do
        if entry.later > 0 then
            set[entry.id] = true
            weakest = math.min(weakest, entry.later)
            count = count + 1
        end
    end
    return set, count < slots and 0 or weakest
end

-- May a slot be used for training now? Never where a loss costs something.
function Team.mayTrain()
    if Team.trainOk then return Team.trainOk() end
    return false
end

-- Who goes in: the strongest of today, and in easy places the best newcomers instead of the
-- weakest members that will be replaced anyway.
function Team.pick(d)
    local slots, owned = Team.slots(d), Team.owned(d)
    local fight, training = Team.best(owned, slots, "now"), {}
    Team.lineup = {}
    if not Team.mayTrain() then return fight, training end
    local goal, inFight = Team.best(owned, slots, "later"), {}
    local isGoal = {}
    for _, entry in ipairs(goal) do isGoal[entry.id] = true end
    for _, entry in ipairs(fight) do inFight[entry.id] = true end
    table.sort(goal, function(a, b) return a.later > b.later end)
    for _, entry in ipairs(goal) do
        if #training >= (slots >= 6 and 2 or 1) then break end
        if not inFight[entry.id] then
            local out
            for i, old in ipairs(fight) do
                if not isGoal[old.id] and old.now < 1e9 and (not out or old.now < fight[out].now) then out = i end
            end
            if out and entry.later >= fight[out].later * CFG.TRAIN_GAIN then
                fight[out] = entry
                table.insert(training, entry.id)
            end
        end
    end
    return fight, training
end

-- One number for "how strong am I", to know when a lost country is worth a new try.
function Team.power()
    local d = data()
    if not d then return 1 end
    local total, best, leader = 0, 0, nil
    for _, id in pairs(d.team or {}) do
        if type(id) == "string" then
            local score = Team.score(d, id)
            total = total + Team.doublings(score, Team.EMPTY)
            if score > best then best, leader = score, id end
        end
    end
    Team.leader = leader
    local mods = Combat.Mods or {}
    return 2 ^ (total / 5)
        * math.sqrt((mods.damage or 1) / math.max(0.1, mods.damageTaken or 1))
        * (1 + (mods.turnBonus or 0)) * math.sqrt((mods.lifespan or 1) * (mods.infected or 1))
end

-- Only between waves, so a running wave never gets a fresh slot.
function Team.equip()
    local d = data()
    if not d or Team.busy then return end
    Team.busy = true
    safe("team", function()
        local slots = Team.slots(d)
        local want, training = Team.pick(d)
        local wanted = {}
        for _, entry in ipairs(want) do wanted[entry.id] = true end
        Team.training = training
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
                local trains = table.find(training, entry.id)
                -- A trainee that stays out of a hard place is replaced even for a small difference.
                if type(old) ~= "string" or trains or not Team.now(d, old) or entry.now > Team.now(d, old) * 1.03 then
                    Incubator.SetTeamSlot(nextSlot, entry.id)
                    log(string.format("team slot %d: %s level %d%s%s", nextSlot, Defs.Zombies[entry.id].name or entry.id,
                        Levels.Level(d, entry.id), trains and " (training)" or "",
                        type(old) == "string" and ", out: " .. (Defs.Zombies[old] and Defs.Zombies[old].name or old) or ""))
                    task.wait(0.2)
                end
                nextSlot = nextSlot + 1
            end
        end
    end)
    Team.busy = false
end

function Team.line()
    local d, parts = data(), {}
    for _, id in pairs(d and d.team or {}) do
        if Defs.Zombies[id] then
            table.insert(parts, string.format("%s L%d S%d%s", Defs.Zombies[id].name or id, Levels.Level(d, id), Growth.Strain(d, id),
                table.find(Team.training or {}, id) and " (training)" or ""))
        end
    end
    return table.concat(parts, ", ")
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
        Buy.list, Buy.next = {}, nil
        for i = 1, math.min(6, #list) do
            Buy.list[i] = { name = Defs.Upgrades[list[i].id].name, cost = list[i].cost, level = Upgrades.Rules.Level(d, list[i].id) }
        end
        local pick
        for _, entry in ipairs(list) do
            if entry.cost <= have then
                pick = entry
                break
            elseif entry.cost - have <= perMinute * CFG.SAVE_MINUTES then
                Buy.goal = Defs.Upgrades[entry.id].name .. " " .. short(entry.cost)
                Buy.next = { name = Defs.Upgrades[entry.id].name, cost = entry.cost }
                return -- soon enough: save for it
            end
        end
        if not pick then
            Buy.next = Buy.list[1]
            return
        end
        if not Upgrades.Buy(pick.id) then return end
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

local Lab = { hatched = 0, goal = "", why = "" }
-- Every Void and better this account got: counted in the bag, so it also sees what the game's own
-- hatching or you by hand brought in. Kept on the device; the website shows it for all accounts.
local Jack = { file = "pza_jackpots_" .. Player.UserId .. ".json", list = {}, hint = {} }
pcall(function()
    if isfile(Jack.file) then
        local old = HttpService:JSONDecode(readfile(Jack.file))
        Jack.list, Jack.seen = old.list or {}, old.seen
    end
end)
function Jack.big(id)
    local z = Defs.Zombies[id or ""]
    local rarity = z and z.rollable and Defs.Rarities[z.rarity or ""]
    return rarity and rarity.order >= Defs.Rarities.Void.order and rarity or nil
end
function Jack.save()
    pcall(function() writefile(Jack.file, HttpService:JSONEncode({ list = Jack.list, seen = Jack.seen })) end)
end
-- how: hatched, bought, trade, got (not by this script), had (before this log began), gave
function Jack.add(id, n, how, who)
    local rarity = Jack.big(id)
    if not rarity then return end
    Jack.count = (Jack.count or 0) + 1
    local ok, color = pcall(function() return rarity.color:ToHex() end)
    table.insert(Jack.list, { k = os.time() .. "-" .. id .. "-" .. Jack.count, at = os.time(), n = Defs.Zombies[id].name or id, q = n,
        r = rarity.name or Defs.Zombies[id].rarity, c = ok and color or nil, s = how, w = who })
    while #Jack.list > 30 do table.remove(Jack.list, 1) end
    log(string.format("JACKPOT %dx %s %s: %s%s", n, rarity.name or "", Defs.Zombies[id].name or id, how, who and " " .. who or ""))
end
function Jack.step(d)
    local first, changed = Jack.seen == nil, false
    local seen = {}
    for id, old in pairs(Jack.seen or {}) do seen[id] = old end
    for id, count in pairs(d.zombies or {}) do
        count = tonumber(count) or 0
        if Jack.big(id) and count ~= (seen[id] or 0) then
            if count > (seen[id] or 0) then
                local hint = Jack.hint[id]
                if not hint or os.clock() - hint.t > 60 then hint = nil end
                Jack.add(id, count - (seen[id] or 0), first and "had" or hint and hint.how or "got", hint and hint.who)
            end
            seen[id], changed = count, true
        end
    end
    for id, old in pairs(seen) do
        if old > 0 and (tonumber((d.zombies or {})[id]) or 0) <= 0 then seen[id], changed = 0, true end
    end
    Jack.seen = seen
    if changed or first then Jack.save() end
end

local Web = { on = false, others = {}, text = "" }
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
-- g = the next copy, f = a copy after that (only good to fuse).
function Crew.wants(d, plainGain)
    local goal = Team.goal(d)
    local list = {}
    for id in pairs(Defs.Zombies) do
        if tradeable(id) then
            local need = Crew.useful(d, id)
            local strain = Growth.Strain(d, id)
            local copy = Lab.fuseGain(strain)
            local gain = goal[id] and copy or plainGain(id)
            if need > 0 and gain > 0 then
                list[id] = { g = gain, f = math.min(copy, gain), n = need }
            end
        end
    end
    return list
end

function Crew.step(d, plainGain)
    if not Crew.can and not Web.on then return end
    local mine = Crew.mine
    mine.at, mine.job, mine.main = os.time(), game.JobId, Set.main
    mine.countries = Rules.ClearedCount(WorldMap.Progress())
    mine.wants = Set.main and Crew.wants(d, plainGain) or nil
    mine.p, mine.s = Earn.rate()
    mine.p, mine.s = math.floor(mine.p), math.floor(mine.s)
    mine.lead = Team.leader
    mine.doing = Endless.Run and "Endless, wave " .. tostring(Endless.Run.wave) or countryName(WorldMap.Progress().currentCountry or "")
    -- What a helper keeps ready for the main, so two helpers do not pay for the same thing.
    mine.have = nil
    if Crew.main and Crew.main.wants then
        mine.have = {}
        for id in pairs(Crew.main.wants) do
            local count = tonumber((d.zombies or {})[id]) or 0
            if count > 0 then mine.have[id] = count end
        end
    end
    mine.sells = nil -- our prices on the Exchange: our accounts do not undercut each other
    for _, slot in pairs(d.exchange and d.exchange.s or {}) do
        if type(slot) == "table" and slot.k == "s" and slot.b and slot.p and (tonumber(slot.r) or 0) > 0 then
            mine.sells = mine.sells or {}
            mine.sells[slot.b] = slot.p
        end
    end
    mine.items = Set.main and Crew.spareItems(d) < CFG.MAIN_SPARE_ITEMS or nil
    pcall(function() writefile(Crew.folder .. "/" .. Player.UserId .. ".json", HttpService:JSONEncode(mine)) end)
    local ids, main, count = {}, nil, 1
    local function meet(other)
        if type(other.id) ~= "number" or other.id == Player.UserId or os.time() - (other.at or 0) > (other.far and 180 or 60) then return end
        local known = ids[other.id]
        if known and known.at >= other.at then return end -- on this PC and on the website: the newer one
        ids[other.id] = other
        if not known then count = count + 1 end
    end
    local ok, files = false, nil
    if Crew.can then ok, files = pcall(listfiles, Crew.folder) end
    for _, file in ipairs(ok and files or {}) do
        pcall(function() meet(HttpService:JSONDecode(readfile(file))) end)
    end
    for _, other in ipairs(Web.others) do meet(other) end
    for _, other in pairs(ids) do
        if other.main and (not main or other.at > main.at) then main = other end
    end
    Crew.ids, Crew.main, Crew.count = ids, not Set.main and main or nil, count
    Crew.held = {}
    for _, other in pairs(ids) do
        if not other.main then
            for id, n in pairs(other.have or {}) do Crew.held[id] = (Crew.held[id] or 0) + n end
        end
    end
end

-- Trading needs the same server: a helper moves to the main's server, once, and plays on there.
function Crew.follow()
    local main = Crew.main
    if not Set.follow or not Set.trade or not main or main.job == game.JobId or main.job == "" or Endless.Run then return end
    if Crew.mine.countries < 5 then return end -- trading opens there
    -- Only when this script comes back by itself after the jump.
    local comesBack = false
    pcall(function() comesBack = type(queue_on_teleport) == "function" and (isfile("pza_autorun.lua") or Web.src ~= nil) end)
    if not comesBack and Crew.startedLate > 90 then
        if not Crew.told then
            Crew.told = true
            log("to join the main's server: put this file in autoexec")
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
-- WEBSITE: the same crew for accounts on other devices, and its page shows and switches them
--==============================================================--

-- No loader and no key to copy: the account asks the website with its username, you press Accept there
-- once, and the website gives this account its own key, kept on this device.
Web.url = ENV.PZA_WEB or "https://vezapix-production.up.railway.app"
Web.src = ENV.PZA_SRC or "https://raw.githubusercontent.com/petinjusemarang/mobilelegend/refs/heads/main/zom2.lua"
Web.file = "pza_web_" .. Player.UserId .. ".json"
function Web.save()
    pcall(function() writefile(Web.file, HttpService:JSONEncode({ key = Web.key, me = Web.me })) end)
end
pcall(function()
    if isfile(Web.file) then
        local old = HttpService:JSONDecode(readfile(Web.file))
        Web.key, Web.me = old.key, old.me
    end
end)
if not Web.me then
    Web.me = HttpService:GenerateGUID(false)
    Web.save()
end
Web.send = request or http_request or (type(http) == "table" and http.request) or nil
Web.on = type(Web.send) == "function"
Web.text = Web.on and "connecting" or "this executor cannot send web requests"

local function rough(n) -- four digits are enough, and it keeps the report small
    n = tonumber(n) or 0
    if n ~= n or n == 0 or math.abs(n) == math.huge then return 0 end
    local size = 10 ^ (3 - math.floor(math.log10(math.abs(n))))
    return math.floor(n * size + 0.5) / size
end

local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

-- The long parts go out only when they changed; the website keeps what it has for the rest.
Web.sent, Web.wait = {}, 15
function Web.light(body)
    local now, skip = {}, {}
    for _, key in ipairs({ "log", "jack", "team", "wants", "sells" }) do
        now[key] = body[key]
        if body[key] ~= nil and same(body[key], Web.sent[key]) then
            body[key] = nil
            table.insert(skip, key)
        end
    end
    body.same = skip
    return body, now
end

function Web.body()
    local d, mine, progress = data(), Crew.mine, WorldMap.Progress()
    local p, s = Earn.rate()
    local wants, team, lines = nil, {}, {}
    if mine.wants then
        wants = {}
        for id, want in pairs(mine.wants) do wants[id] = { g = rough(want.g), f = rough(want.f), n = want.n } end
    end
    for _, id in pairs(d and d.team or {}) do
        local z = Defs.Zombies[id]
        if z then
            local rarity = Defs.Rarities[z.rarity or ""]
            local ok, color = pcall(function() return rarity.color:ToHex() end)
            table.insert(team, { n = z.name or id, c = ok and color or nil, l = Levels.Level(d, id), s = Growth.Strain(d, id),
                t = table.find(Team.training or {}, id) ~= nil })
        end
    end
    for i = #Log.lines, math.max(1, #Log.lines - 11), -1 do table.insert(lines, Log.lines[i]) end
    local goal = Lab.saving or Lab.target
    return { id = Player.UserId, name = Player.Name, v = VERSION, job = game.JobId, countries = Rules.ClearedCount(progress),
        night = Rules.NightmareCount(progress), best = d and d.endless and d.endless.best or 0, p = math.floor(p), s = math.floor(s),
        points = math.floor(points()), shards = math.floor(shards()), won = Session.won, lost = Session.lost, lead = Team.leader,
        doing = Endless.Run and "Endless, wave " .. tostring(Endless.Run.wave) or Status.head, items = mine.items, have = mine.have, sells = mine.sells,
        jack = { table.unpack(Jack.list, math.max(1, #Jack.list - 11)) },
        wants = wants, rev = Web.rev, team = team, set = Set, log = lines,
        saving = goal and { n = goal.name, cost = math.floor(goal.cost), wait = rough(goal.wait) } or nil }
end

-- change(key, value) turns a switch, also in the window.
function Web.step(change)
    local sent = os.time()
    local report, now
    if Web.key then
        report, now = Web.light(Web.body())
    else
        report = { id = Player.UserId, name = Player.Name, me = Web.me }
    end
    Web.wait = 30 -- no answer: not so fast again
    local ok, answer = pcall(function()
        return Web.send({ Url = Web.url .. "/api/zombie/report", Method = "POST",
            Headers = { ["Content-Type"] = "application/json", ["x-zombie-key"] = Web.key or "" }, Body = HttpService:JSONEncode(report) })
    end)
    local code = ok and type(answer) == "table" and tonumber(answer.StatusCode) or nil
    local body = code == 200 and HttpService:JSONDecode(answer.Body) or nil
    local text = body and body.wait and "waiting, press Accept for " .. Player.Name .. " on the page Zombie" or code == 200 and "connected"
        or code == 401 and "asking again" or code and "error " .. code
        or ok and "no answer" or tostring(answer)
    if text ~= Web.text then
        Web.text = text
        log("website: " .. text)
    end
    if code == 401 and Web.key then
        Web.key, Web.sent, Web.wait = nil, {}, 3
        Web.save()
    end
    if not body then return end
    if body.wait or body.key then
        if type(body.key) == "string" then
            Web.key = body.key
            Web.save()
        end
        Web.wait = math.clamp(tonumber(body.next) or 20, 3, 300)
        return
    end
    if body.full then -- the website was restarted and has nothing yet: everything once more
        Web.sent, Web.wait = {}, 3
        return
    end
    Web.sent, Web.wait = now, math.clamp(tonumber(body.next) or 15, 10, 90)
    local others = {}
    for _, other in ipairs(type(body.others) == "table" and body.others or {}) do
        other.at, other.far = sent - (tonumber(other.age) or 0), true
        if other.main then
            if type(other.wants) == "table" then Web.wants, Web.rev = other.wants, other.rev end
            other.wants = other.rev == Web.rev and Web.wants or nil
        end
        table.insert(others, other)
    end
    Web.others, Web.at = others, os.clock()
    for key, value in pairs(type(body.set) == "table" and body.set or {}) do
        if Set[key] ~= nil and type(value) == type(Set[key]) and Set[key] ~= value then
            if key == "undercut" then value = math.clamp(math.floor(value), 0, 30) end
            change(key, value)
        end
    end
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
                safe("trade jackpots", function()
                    for _, row in ipairs(info.got or {}) do
                        local entry = TradeConfig.Get(row.k)
                        if entry and entry.kind == "zombie" then Jack.hint[entry.id] = { how = "trade", who = "from " .. tostring(info.name), t = os.clock() } end
                    end
                    for _, row in ipairs(info.gave or {}) do
                        local entry = TradeConfig.Get(row.k)
                        if entry and entry.kind == "zombie" and Jack.big(entry.id) then Jack.add(entry.id, row.n, "gave", "to " .. tostring(info.name)) end
                    end
                    Jack.save()
                end)
            else
                log("trade closed: " .. tostring(info.why) .. " " .. tostring(info.reason or ""))
            end
        end
    end)
end)

--==============================================================--
-- EXCHANGE: sells doubles nobody in the crew can use, buys zombies that are cheaper than hatching
--==============================================================--

local Market = { view = {}, at = -1000, off = 0, dear = {}, bids = {} }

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
-- Players set the prices, so they move all day. What the cheapest seller asked in the last days, seen
-- by all your accounts on this PC: { [key] = { { time, price }, ... } }
local Prices = { file = "pza_prices.json", seen = {} }
pcall(function()
    if isfile(Prices.file) then Prices.seen = HttpService:JSONDecode(readfile(Prices.file)) end
end)
function Prices.note(view)
    pcall(function() -- what the other accounts saw since then
        if not isfile(Prices.file) then return end
        for key, list in pairs(HttpService:JSONDecode(readfile(Prices.file))) do
            local mine = Prices.seen[key]
            if not mine or (list[#list] or { 0 })[1] > (mine[#mine] or { 0 })[1] then Prices.seen[key] = list end
        end
    end)
    local t = os.time()
    for key, row in pairs(view) do
        if type(row) == "table" and row.s and (row.sn or 0) > 0 then
            local list = Prices.seen[key] or {}
            Prices.seen[key] = list
            local last = list[#list]
            if not last or t - last[1] >= 1200 then table.insert(list, { t, row.s }) end
            while #list > 60 or list[1] and t - list[1][1] > 4 * 86400 do table.remove(list, 1) end
        end
    end
    pcall(function() writefile(Prices.file, HttpService:JSONEncode(Prices.seen)) end)
end

-- The usual price: the middle of what was asked; with few notes yet, the guide of the game helps.
function Prices.usual(entry, guide)
    local list = {}
    for _, row in ipairs(Prices.seen[entry.key] or {}) do table.insert(list, row[2]) end
    local view = Market.view[entry.key]
    if #list < 6 and (view and view.l or #list == 0) then
        for _ = 1, 3 do table.insert(list, guide) end
    end
    table.sort(list)
    return list[math.ceil(#list / 2)]
end

function Market.guide(entry)
    local view = Market.view[entry.key]
    if view and view.l and view.g then return view.g end
    local base = entry.base and Market.view[entry.base.key]
    return ExchangeConfig.Start(entry, base and base.l and base.g or nil)
end
-- Is this price of one of our other accounts?
function Market.ours(key, price)
    for _, other in pairs(Crew.ids) do
        if type(other.sells) == "table" and other.sells[key] == price then return true end
    end
    return false
end
function Market.running(d, key)
    for _, slot in pairs(slotsOf(d)) do
        if slot.b == key then return true end
    end
    return false
end

-- Things nobody of us can use: { entry, n }.
function Market.spare(d)
    local list, main, goal = {}, Crew.main, Team.goal(d)
    for id in pairs(d.zombies or {}) do
        local base = tradeable(id) and ExchangeConfig.Get("z_" .. id)
        if base then
            local own = math.max(Crew.useful(d, id) > 0 and (goal[id] or table.find(d.team or {}, id)) and math.huge or 0,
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
    Prices.note(Market.view)
    -- Our own order that somebody undercuts: taken back, it goes up again below at the new price.
    for i, slot in pairs(slotsOf(d)) do
        local view = Market.view[slot.b]
        local entry = ExchangeConfig.Get(slot.b)
        if slot.k == "s" and slot.st ~= "opening" and slot.st ~= "closing" and (tonumber(slot.r) or 0) > 0 and slot.p and entry
            and view and view.s and view.s < slot.p * 0.95 and not Market.ours(slot.b, view.s) and view.s >= Prices.usual(entry, Market.guide(entry)) * 0.7 then
            if ask("Exchange_Ask", "cancel", tonumber(i) or i).ok then
                log("exchange: " .. slot.b .. " undercut, new price")
                task.wait(1)
                ask("Exchange_Ask", "collect")
                task.wait(1)
            end
            break
        end
    end
    -- Our own bid that somebody else was quicker for: it would block the slot for buying and its shards.
    for i, slot in pairs(slotsOf(data())) do
        local bidAt = slot.k == "b" and Market.bids[slot.b]
        if bidAt and os.clock() - bidAt > 60 and slot.st ~= "opening" and slot.st ~= "closing" and (tonumber(slot.r) or 0) > 0 then
            if ask("Exchange_Ask", "cancel", tonumber(i) or i).ok then
                Market.bids[slot.b] = nil
                log("exchange: bid for " .. slot.b .. " not filled, taken back")
                task.wait(1)
                ask("Exchange_Ask", "collect")
                task.wait(1)
            end
            break
        end
    end
    d = data()
    -- One slot stays free: to buy.
    local free = Market.free(d) - 1
    for _, row in ipairs(Market.spare(d)) do
        if free <= 0 then break end
        local entry = row.entry
        if row.n > 0 and not Market.running(d, entry.key) then
            local view, guide = Market.view[entry.key] or {}, Market.guide(entry)
            local low, high = ExchangeConfig.Range(entry, guide)
            local usual = Prices.usual(entry, guide)
            local price
            if view.b and view.b >= usual * CFG.SELL_NOW then
                price = view.b -- somebody waits with the shards: sold at once
            else
                -- Under the cheapest seller (the same price when that is one of us); in a cheap hour not
                -- below 70% of the usual price.
                local under = view.s and Market.ours(entry.key, view.s) and 1 or 1 - Set.undercut / 100
                price = math.max(usual * 0.7, math.min(usual * 1.1, (view.s or math.huge) * under))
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
    Market.dear = {}
    for key, view in pairs(Market.view) do
        local entry = type(view) == "table" and view.s and (view.sn or 0) > 0 and ExchangeConfig.Get(key)
        if entry and entry.kind == "zombie" and not entry.variant and not Market.running(d, key)
            then
            local value, usual = gain(entry.id), Prices.usual(entry, Market.guide(entry))
            if value > 0 and view.s > usual * CFG.BUY_MAX then
                Market.dear[entry.name] = view.s / usual -- an expensive hour: it comes down again
            elseif value > 0 then
                table.insert(offers, { kind = "buy", key = key, cost = view.s, value = value / view.s, name = "buy " .. entry.name, id = entry.id,
                    rarity = (Defs.Rarities[Defs.Zombies[entry.id].rarity] or {}).order })
            end
        end
    end
end

function Market.buy(offer)
    -- The price of this second, not of two minutes ago.
    local book = ask("Exchange_Ask", "book", offer.key)
    local live = book.ok and type(book.view) == "table" and book.view.s
    if live and live > offer.cost * 1.02 then
        Market.view[offer.key] = book.view
        return false
    end
    offer.cost = live or offer.cost
    local result = ask("Exchange_Ask", "place", offer.key, "b", offer.cost, 1)
    Market.view[offer.key] = nil -- next time with a fresh price
    if not result.ok then return false end
    Market.bids[offer.key] = os.clock()
    Jack.hint[offer.id] = { how = "bought", who = "for " .. short(offer.cost), t = os.clock() }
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

-- One copy more, as its part of the next fusion (+15% stats).
function Lab.fuseGain(strain)
    local need = Growth.FuseCost(strain)
    return need and math.log(1 + 0.15 / Growth.StatMult(strain), 2) / need or 0
end

-- What one hatched zombie of this kind would add to the team we are going to have.
function Lab.plainGains(d)
    local goal, weakest = Team.goal(d)
    local known = {}
    local function gain(id)
        local later = Team.later(d, id)
        if not goal[id] then return math.max(0, Team.doublings(later, weakest)) end
        local strain = Growth.Strain(d, id)
        local need = Growth.FuseCost(strain)
        if not need then return 0 end -- strain V: copies are worth nothing
        local state = Growth.FuseState(d, id, math.huge)
        if state ~= "copies" then return 0 end -- enough copies for the next fusion already
        return Lab.fuseGain(strain)
    end
    return function(id)
        if not known[id] then known[id] = gain(id) end
        return known[id]
    end
end

-- The same, and for a helper also what it would do for the main.
function Lab.gains(d)
    local plain, main = Lab.plainGains(d), Crew.main
    if not main or not main.wants or not Set.trade then return plain end
    return function(id)
        local want = main.wants[id]
        if not want then return plain(id) end
        -- Copies that wait in the bags of the crew: the main gets those already.
        local ready = (Crew.held and Crew.held[id] or 0) + (tonumber((d.zombies or {})[id]) or 0)
        if ready >= want.n then return plain(id) end
        return plain(id) + (ready > 0 and want.f or want.g) * CFG.HELPER_WEIGHT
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

-- When do we go for Void, Omega, Cataclysm, Eternal? As soon as one of them is the best thing to
-- pay for, the time it takes included. This line says how far away that is.
function Lab.chaseLine(d, offers)
    if not ExchangeConfig or not ExchangeConfig.Unlocked(d) then return "Chase: opens with the Exchange (10 countries)" end
    Lab.target = nil
    local top, from, best = offers[1], Defs.Rarities.Void.order, nil
    for _, offer in ipairs(offers) do
        if offer.rarity and offer.rarity >= from then
            best = offer
            break
        end
    end
    if not best then
        local name, times = next(Market.dear)
        return name and string.format("Chase: %s costs %.1fx its usual price, waiting", name, times)
            or "Chase: nobody sells a Void+ that makes the team stronger"
    end
    local what = string.format("%s %s, %d min", (best.name:gsub("^buy ", "")), short(best.cost), math.ceil(best.wait))
    Lab.target = best
    if best == top then return "Chase NOW: " .. what end
    return string.format("Chase later: %s (%s is %.1fx better per shard)", what, top.name, top.rank / math.max(best.rank, 1e-12))
end

function Lab.market(d, income)
    local offers, goal, spend = {}, Team.goal(d), {}
    for id in pairs(goal) do spend[id] = true end
    for _, id in pairs(d.team or {}) do
        if type(id) == "string" then spend[id] = true end
    end
    for id in pairs(spend) do
        if (tonumber((d.zombies or {})[id]) or 0) > 0 and Defs.Zombies[id] then
            -- It fights today but will be replaced: only what is very cheap.
            local weight = goal[id] and 1 or 0.25
            local name = Defs.Zombies[id].name or id
            -- A helper does not fuse what the main is waiting for.
            local forMain = Crew.main and Set.trade and Crew.main.wants and Crew.main.wants[id]
            if Set.fuse and not forMain then
                local state, _, cost = Growth.FuseState(d, id, shards())
                if (state == "ready" or state == "shards") and cost and cost > 0 then
                    local strain = Growth.Strain(d, id)
                    local gain = weight * Lab.fuseGain(strain) * Growth.FuseCost(strain)
                    if strain + 1 == Mutations.SLOT2_STRAIN then gain = gain + weight * 0.07 end -- second mutation slot
                    table.insert(offers, { kind = "fuse", id = id, cost = cost, value = gain / cost, name = "fuse " .. name })
                end
            end
            if Set.mutate and Mutations.Unlocked(d) then
                for slot = 1, Mutations.SlotCount(d, id) do
                    if not Mutations.Get(d, id, slot) then
                        local cost = Mutations.Cost(id)
                        table.insert(offers, { kind = "mutate", id = id, slot = slot, cost = cost, value = weight * 0.11 / cost,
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
    -- Something that is an hour away must be much better than what can be had now.
    for _, offer in ipairs(offers) do
        offer.wait = math.max(0, offer.cost - shards()) / math.max(1, income)
        offer.rank = offer.value / (1 + offer.wait / CFG.PATIENCE)
    end
    table.sort(offers, function(a, b)
        if a.rank ~= b.rank then return a.rank > b.rank end
        return a.name < b.name
    end)
    Lab.offers, Lab.chase = offers, Lab.chaseLine(d, offers)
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
        if rarity then Jack.hint[hit.zombieId] = { how = "hatched", t = os.clock() } end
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
        for id in pairs((Team.goal(d))) do
            if (tonumber((d.zombies or {})[id]) or 0) > 0 then
                for slot = 1, Mutations.SlotCount(d, id) do
                    local def = Mutations.Get(d, id, slot)
                    if not def or Mutations.Grades[def.grade].order < 4 then
                        local value = Team.later(d, id) * (def and 1 or 1.5)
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
        Lab.goal, Lab.saving = "", nil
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
            elseif saving == 0 and offer.wait <= CFG.CHASE_MINUTES then
                saving, Lab.saving = offer.cost, offer
                Lab.goal = string.format("%s %s (%d min)", offer.name, short(offer.cost), math.ceil(offer.wait))
                if Lab.told ~= offer.name then
                    Lab.told = offer.name
                    log("saving for " .. Lab.goal)
                end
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
    if plan.country and not plan.farm then
        plan.relative = Route.relative(plan)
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
    if not plan or Route.busy and os.clock() - Route.busyAt < 40 then return end
    Route.busy, Route.busyAt = true, os.clock()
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

-- Training is for places where a weaker slot costs nothing: farm rounds (not a record run), and new
-- countries clearly easier than one we already beat without a loss.
function Route.relative(plan)
    local progress = WorldMap.Progress()
    return Route.hard(progress, plan.kind, plan.country) / Team.power()
end
function Team.trainOk()
    local plan = Route.plan
    if not plan or os.clock() < (Team.restUntil or 0) or Route.losses > 0 then return false end
    if plan.farm then return not plan.record end
    return Route.proven ~= nil and Route.relative(plan) <= Route.proven * 0.75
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
    Session.won = Session.won + 1
    safe("cleared", function()
        log("beaten: " .. countryName(country) .. (night and " (Nightmare)" or ""))
        if not Set.run or not Set.route then return end
        local plan = Route.plan
        if plan and plan.farm then
            Route.settle()
        else
            if plan and plan.country == country and plan.relative and Route.losses == 0 then
                Route.proven = math.max(Route.proven or 0, plan.relative)
            end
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
    Session.lost = Session.lost + 1
    safe("lost", function()
        if not Set.run or not Set.route then return end
        Route.losses = Route.losses + 1
        -- Only the strongest team now, right away for the next try.
        Team.restUntil = os.clock() + CFG.REST_MINUTES * 60
        if Route.plan and Route.plan.relative then Route.proven = math.min(Route.proven or math.huge, Route.plan.relative * 0.9) end
        local progress = WorldMap.Progress()
        local night = Rules.InNightmare(progress, country)
        local limit = night and CFG.LOSSES_NIGHT
            or (Rules.LossHelpOpen(progress, country) and CFG.LOSSES_HELPED or CFG.LOSSES)
        log(string.format("lost %s%s wave %s (%d/%d), humans left %s, team %s", countryName(country), night and " (Nightmare)" or "",
            tostring(wave), Route.losses, limit, tostring(State.Get("humansLeft")), Team.line()))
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

-- FREE TRIAL (when a trial ends) and FREE REWARD open by themselves, and while a window is open the
-- game does not restart Endless. Closed at once; a window you opened yourself stays until nobody
-- has touched anything for 30 seconds.
local touchedAt = -100
link(UIS.InputBegan, function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.Keyboard then touchedAt = os.clock() end
end)
function Skip.panel()
    local panels = PixelUI.Panels
    local open = panels and panels.Current
    if not alive() or not Set.skip or not Set.run or not open then return end
    if open == "WorldMap" and WorldMap.Picking() then return end
    local idle = os.clock() - touchedAt
    if idle > 30 or idle > 1.5 and (open == "Trial" or open == "Social") and Skip.opened ~= "hand" then
        panels.Close()
        log("closed the window " .. tostring(open))
    end
end
safe("panel events", function()
    link(PixelUI.Panels.Changed, function(open)
        if not alive() then return end
        Skip.opened = open and os.clock() - touchedAt <= 1.5 and "hand" or "game"
        if open then task.delay(0.4, function() guard("panel", Skip.panel) end) end
    end)
end)

function Skip.step()
    Skip.panel()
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

    -- The most humans this wave had, for the window.
    local humans = tonumber(State.Get("humansLeft")) or 0
    local scene = tostring(State.Get("sceneId")) .. tostring(Endless.Run and Endless.Run.wave)
    if scene ~= Battle.scene or Combat.Round.Phase ~= "playing" then Battle.scene, Battle.most = scene, humans end
    Battle.most = math.max(Battle.most or 0, humans)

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
        if type(queue_on_teleport) ~= "function" then return end
        if isfile("pza_autorun.lua") then
            queue_on_teleport([[pcall(function() loadstring(readfile("pza_autorun.lua"))() end)]])
        elseif Web.src then
            queue_on_teleport(string.format("pcall(function() loadstring(game:HttpGet(%q))() end)", Web.src))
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
-- WINDOW: a control room for the outbreak. Pictures and colors come from the game itself.
-- One thread writes it (see LOOPS); only the page that is open is drawn.
--==============================================================--

local Gui = Instance.new("ScreenGui")
Gui.Name = "PZA_AutoFarm"
Gui.ResetOnSpawn = false
Gui.DisplayOrder = 950
Gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
if not pcall(function() Gui.Parent = type(gethui) == "function" and gethui() or CoreGui end) then
    Gui.Parent = Player:WaitForChild("PlayerGui")
end

local rgb = Color3.fromRGB
local C = {
    ink = rgb(27, 20, 48), deep = rgb(19, 13, 36), panel = rgb(40, 31, 70), raised = rgb(58, 46, 98), line = rgb(84, 68, 136),
    bone = rgb(245, 238, 222), ash = rgb(172, 161, 206), toxic = rgb(150, 224, 78), amber = rgb(250, 188, 70),
    blood = rgb(238, 84, 88), sky = rgb(104, 200, 255), sea = rgb(22, 17, 44), land = rgb(50, 41, 84), open = rgb(92, 78, 146),
}
local ICON = PixelUI.Theme and type(PixelUI.Theme.IconImages) == "table" and PixelUI.Theme.IconImages or {}
local WIDTH, HEIGHT, NAV = 860, 562, 134
local BODY_W, BODY_H = WIDTH - NAV - 28, HEIGHT - 56 - 14

local function make(class, parent, props)
    local object = Instance.new(class)
    for key, value in pairs(props) do object[key] = value end
    object.Parent = parent
    return object
end
local function round(object, px) make("UICorner", object, { CornerRadius = UDim.new(0, px) }) end
local function box(parent, x, y, w, h, color, radius)
    local frame = make("Frame", parent, { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), BorderSizePixel = 0,
        BackgroundColor3 = color or C.panel, BackgroundTransparency = color and 0 or 1 })
    if radius then round(frame, radius) end
    return frame
end
-- opts: bold, right, center, wrap, color
local function text(parent, x, y, w, h, size, opts)
    opts = opts or {}
    return make("TextLabel", parent, { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), BackgroundTransparency = 1,
        Font = opts.bold and Enum.Font.GothamBold or Enum.Font.GothamMedium, TextSize = size, TextColor3 = opts.color or C.bone,
        TextXAlignment = opts.right and Enum.TextXAlignment.Right or opts.center and Enum.TextXAlignment.Center or Enum.TextXAlignment.Left,
        TextYAlignment = opts.wrap and not opts.middle and Enum.TextYAlignment.Top or Enum.TextYAlignment.Center, TextWrapped = opts.wrap == true,
        TextTruncate = Enum.TextTruncate.AtEnd, Text = opts.text or "" })
end
local function picture(parent, x, y, size, image)
    return make("ImageLabel", parent, { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(size, size), BackgroundTransparency = 1,
        ScaleType = Enum.ScaleType.Fit, ResampleMode = Enum.ResamplerMode.Pixelated, Image = image or "" })
end
-- A bar with a pale part behind it: where it is now, where it will be.
local function meter(parent, x, y, w, h, color)
    local back = box(parent, x, y, w, h, C.deep, math.floor(h / 2))
    local ghost = box(back, 0, 0, w, h, color, math.floor(h / 2))
    ghost.BackgroundTransparency = 0.68
    local fill = box(back, 0, 0, w, h, color, math.floor(h / 2))
    return function(part, later, newColor)
        part = math.clamp(part == part and part or 0, 0, 1)
        later = math.clamp(later and later == later and later or 0, 0, 1)
        fill.Size, ghost.Size = UDim2.new(part, 0, 1, 0), UDim2.new(math.max(part, later), 0, 1, 0)
        fill.Visible, ghost.Visible = part > 0.004, later > part
        if newColor then fill.BackgroundColor3, ghost.BackgroundColor3 = newColor, newColor end
    end
end
-- The five strains of a zombie as five squares.
local function pips(parent, x, y, size)
    local list = {}
    for i = 1, 5 do list[i] = box(parent, x + (i - 1) * (size + 2), y, size, size, C.raised, 1) end
    return function(strain)
        for i = 1, 5 do list[i].BackgroundColor3 = i <= strain and C.amber or C.raised end
    end
end
local function button(parent, x, y, w, h, label, color, fn)
    local object = make("TextButton", parent, { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), BorderSizePixel = 0,
        BackgroundColor3 = color, AutoButtonColor = true, Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = C.bone, Text = label })
    round(object, 7)
    object.Activated:Connect(fn)
    return object
end
local function tween(object, seconds, props)
    pcall(function()
        game:GetService("TweenService"):Create(object, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props):Play()
    end)
end

local function zombieImage(id)
    local z = Defs.Zombies[id or ""]
    return z and type(z.icon) == "string" and z.icon or ICON.zombie or ""
end
local function zombieName(id) return Defs.Zombies[id or ""] and Defs.Zombies[id].name or tostring(id) end
local function rarityColor(id)
    local z = Defs.Zombies[id or ""]
    local rarity = z and Defs.Rarities[z.rarity or ""]
    return rarity and typeof(rarity.color) == "Color3" and rarity.color or C.ash
end
local function ago(seconds)
    seconds = math.max(0, math.floor(seconds))
    if seconds < 60 then return seconds .. " s" end
    if seconds < 3600 then return seconds // 60 .. " min" end
    return string.format("%d h %d min", seconds // 3600, seconds // 60 % 60)
end

local function waitText(minutes) return ago(math.ceil(minutes) * 60) end
-- "hatch MUTANT" reads as "Hatch, mutant lever"
local function title(name)
    local lever = name:match("^hatch (.+)$")
    if lever then return "Hatch, " .. lever:lower() .. " lever" end
    return name:sub(1, 1):upper() .. name:sub(2)
end

local Main = make("Frame", Gui, { Size = UDim2.fromOffset(WIDTH, HEIGHT), Position = UDim2.fromScale(0.5, 0.5),
    AnchorPoint = Vector2.new(0.5, 0), BackgroundColor3 = C.ink, BorderSizePixel = 0, Active = true, ClipsDescendants = true })
round(Main, 12)
make("UIStroke", Main, { Color = C.line, Thickness = 1.5 })
local Zoom = make("UIScale", Main, { Scale = 1 })
local Head = make("Frame", Main, { Size = UDim2.new(1, 0, 0, 56), BackgroundColor3 = C.deep, BorderSizePixel = 0, Active = true })
local face = box(Head, 12, 8, 40, 40, C.panel, 8)
local facePicture = picture(face, 3, 3, 34, ICON.zombie)
local headTitle = text(Head, 62, 9, 400, 20, 16, { bold = true, text = "Outbreak autopilot" })
local headLine = text(Head, 62, 29, WIDTH - 300, 17, 12, { color = C.ash })
local runButton, foldButton, Body, Nav
local Pages, Tabs, current, folded = {}, {}, "Overview", false

local function zoomNow()
    local size = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
    return math.clamp(math.min(size.X * 0.94 / WIDTH, size.Y * 0.9 / HEIGHT), 0.45, 1)
end

local function showRun()
    runButton.Text = Set.run and "Pause" or "Start"
    runButton.BackgroundColor3 = Set.run and C.raised or C.toxic
    runButton.TextColor3 = Set.run and C.bone or C.deep
end
local switchShows = {}
local function setSwitch(key, value)
    Set[key] = value
    saveSettings()
    for _, row in ipairs(SWITCHES) do
        if row[1] == key then log(row[2] .. (value and " ON" or " OFF")) end
    end
    if key == "undercut" then log("sells " .. value .. "% under the cheapest seller") end
    if key == "skip" then Skip.tune(value) end
    if key == "main" then Crew.at = nil end
    if key == "run" then
        if not value then
            State.Set("autoBattle", false)
            State.Set("autoPlace", false)
        end
        showRun()
    end
    if switchShows[key] then switchShows[key]() end
end
runButton = button(Head, WIDTH - 202, 12, 92, 32, "Pause", C.raised, function() setSwitch("run", not Set.run) end)
foldButton = button(Head, WIDTH - 102, 12, 42, 32, "–", C.raised, function()
    folded = not folded
    foldButton.Text = folded and "+" or "–"
    Body.Visible, Nav.Visible = not folded, not folded
    tween(Main, 0.16, { Size = UDim2.fromOffset(folded and 540 or WIDTH, folded and 56 or HEIGHT) })
end)
local closeButton = button(Head, WIDTH - 54, 12, 42, 32, "×", C.raised, function() ENV.PZA_STOP() end)
for object, x in pairs({ [runButton] = -202, [foldButton] = -102, [closeButton] = -54 }) do object.Position = UDim2.new(1, x, 0, 12) end
showRun()

Nav = box(Main, 0, 56, NAV, HEIGHT - 56, C.deep)
Body = box(Main, NAV + 14, 70, BODY_W, BODY_H)
local function open(name)
    current = name
    for key, page in pairs(Pages) do page.frame.Visible = key == name end
    for key, tab in pairs(Tabs) do
        tab.button.BackgroundColor3 = key == name and C.panel or C.deep
        tab.button.TextColor3 = key == name and C.bone or C.ash
        tab.mark.Visible = key == name
    end
    if Pages[name] and Pages[name].draw then pcall(Pages[name].draw) end
end
-- draw() is called once a second while the page is open.
local function page(name, scroll)
    local frame
    if scroll then
        frame = make("ScrollingFrame", Body, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0,
            ScrollBarThickness = 5, ScrollBarImageColor3 = C.line, CanvasSize = UDim2.new(), Visible = false,
            ScrollingDirection = Enum.ScrollingDirection.Y })
    else
        frame = make("Frame", Body, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false })
    end
    Pages[name] = { frame = frame }
    local index = 0
    for _ in pairs(Tabs) do index = index + 1 end
    local tab = make("TextButton", Nav, { Position = UDim2.fromOffset(10, 12 + index * 42), Size = UDim2.fromOffset(NAV - 20, 36),
        BorderSizePixel = 0, AutoButtonColor = false, BackgroundColor3 = C.deep, Font = Enum.Font.GothamMedium, TextSize = 14,
        TextColor3 = C.ash, TextXAlignment = Enum.TextXAlignment.Left, Text = "     " .. name })
    round(tab, 7)
    local mark = box(tab, 5, 9, 4, 18, C.amber, 2)
    Tabs[name] = { button = tab, mark = mark }
    tab.Activated:Connect(function() open(name) end)
    return Pages[name], frame
end
-- Rows that are made once and filled again and again.
local function rows(build)
    local list = {}
    return function(count, fill)
        for i = 1, math.max(count, #list) do
            if i <= count and not list[i] then list[i] = build(i) end
            list[i].frame.Visible = i <= count
            if i <= count then fill(i, list[i]) end
        end
    end
end

----------------------------------------------------------------- overview
-- The world of the game itself (WorldMap.MapData: a grid of 512 x 280 country numbers), three grid
-- squares to one small square here. Every run of the same country is one frame, so a country is colored at once.
local Atlas = { parts = {}, center = {}, names = {} }
function Atlas.build(parent, x, y, px, top, bottom)
    local folder = RS:WaitForChild("WorldMap")
    local map, art = require(folder:WaitForChild("MapData", 5)), nil
    pcall(function() art = require(folder:WaitForChild("Art", 5)) end)
    local pictures = art and art.Countries or {}
    local idOf = {}
    for _, id in ipairs(Rules.Ids()) do
        local known = Defs.Countries[id]
        if known then idOf[pictures[id] and pictures[id].mapName or known.name or id] = id end
        local middle = pictures[id] and pictures[id].center
        if middle and art.World then
            Atlas.center[id] = Vector2.new(x + middle[1] / art.World.w * map.W / 3 * px, y + (middle[2] / art.World.h * map.H / 3 - top) * px)
        end
    end
    local cells, at = {}, 0
    for code, count in map.grid:gmatch("(%u%u)([%l%d]+)") do
        local number, n = (code:byte(1) - 65) * 26 + code:byte(2) - 65, tonumber(count, 36)
        if number > 0 then
            for i = at, at + n - 1 do cells[i] = number end
        end
        at = at + n
    end
    local wide = map.W // 3
    for row = top, bottom do
        local from, last = 0, nil
        for column = 0, wide do
            local number = column < wide and cells[(row * 3 + 1) * map.W + column * 3 + 1] or nil
            local id = number and (idOf[map.names[number]] or "other") or nil
            if id ~= last then
                if last then
                    local part = make("Frame", parent, { Position = UDim2.fromOffset(x + from * px, y + (row - top) * px),
                        Size = UDim2.fromOffset((column - from) * px, px), BorderSizePixel = 0, BackgroundColor3 = last == "other" and C.land or C.open })
                    if last ~= "other" then
                        Atlas.parts[last] = Atlas.parts[last] or {}
                        table.insert(Atlas.parts[last], part)
                    end
                end
                from, last = column, id
            end
        end
    end
end
local shown = {}
function Atlas.color(id, color)
    if shown[id] == color then return end
    shown[id] = color
    for _, part in ipairs(Atlas.parts[id] or {}) do part.BackgroundColor3 = color end
end

do
    local p, f = page("Overview")
    local MAP_H = 246
    local world = box(f, 0, 0, BODY_W, MAP_H, C.sea, 10)
    world.ClipsDescendants = true
    local mapped, problem = pcall(Atlas.build, world, 4, 2, 3, 8, 88)
    if not mapped then log("map: " .. tostring(problem)) end
    local ids = {}
    for _, id in ipairs(Rules.Ids()) do
        if not (Rules.IsSpace and Rules.IsSpace(id)) then table.insert(ids, id) end
    end
    -- The ring around the country that is played now.
    local ring = box(world, 0, 0, 16, 16, nil)
    ring.AnchorPoint, ring.ZIndex, ring.Visible = Vector2.new(0.5, 0.5), 5, false
    make("UICorner", ring, { CornerRadius = UDim.new(0, 30) })
    make("UIStroke", ring, { Color = C.amber, Thickness = 2 })
    -- What the colors mean, with the numbers, in the empty ocean.
    local legend = {}
    for i, color in ipairs({ C.toxic, C.blood, C.open }) do
        box(world, 14, 172 + (i - 1) * 21, 10, 10, color, 2)
        legend[i] = text(world, 30, 168 + (i - 1) * 21, 110, 18, 12)
    end

    local x, w = 524, BODY_W - 524 - 14
    local place = text(world, x, 12, w, 24, 19, { bold = true })
    place.TextScaled = true
    make("UITextSizeConstraint", place, { MaxTextSize = 19, MinTextSize = 11 })
    local wave = text(world, x, 37, w, 16, 12)
    local why = text(world, x, 54, w, 32, 12, { color = C.ash, wrap = true })
    local humans = text(world, x, 90, w, 16, 12)
    local turned = meter(world, x, 110, w, 12, C.toxic)
    picture(world, x, 140, 36, ICON.coin)
    local coins = text(world, x + 44, 138, w - 44, 22, 19, { bold = true })
    local coinRate = text(world, x + 44, 160, w - 44, 16, 12, { color = C.ash })
    picture(world, x, 191, 36, ICON.shard)
    local gems = text(world, x + 44, 189, w - 44, 22, 19, { bold = true })
    local gemRate = text(world, x + 44, 211, w - 44, 16, 12, { color = C.ash })

    local tiles, wide = {}, (BODY_W + 7) / 8
    for i = 1, 8 do
        local tw = math.floor(wide - 7)
        local tile = box(f, math.floor((i - 1) * wide), MAP_H + 10, tw, 112, C.panel, 8)
        local image = picture(tile, (tw - 58) // 2, 5, 58)
        local level = text(tile, 4, 66, tw - 8, 16, 12, { bold = true, center = true })
        local strain = pips(tile, (tw - 43) // 2, 87, 7)
        local edge = box(tile, 10, 102, tw - 20, 3, C.ash, 1)
        tiles[i] = { image = image, level = level, strain = strain, edge = edge, frame = tile }
    end

    local goals, third = {}, (BODY_W + 10) / 3
    for i, label in ipairs({ "Next upgrade", "Next for shards", "Long-term chase" }) do
        local cw = math.floor(third - 10)
        local card = box(f, math.floor((i - 1) * third), MAP_H + 132, cw, 60, C.panel, 8)
        text(card, 12, 6, cw - 90, 15, 11, { color = C.ash, text = label })
        goals[i] = { name = text(card, 12, 21, cw - 24, 18, 13, { bold = true }), cost = text(card, cw - 92, 6, 80, 15, 11, { right = true }),
            bar = meter(card, 12, 45, cw - 24, 7, i == 1 and C.amber or i == 2 and C.toxic or C.sky) }
    end
    local lines = {}
    for i = 1, 2 do lines[i] = text(f, 2, MAP_H + 200 + (i - 1) * 18, BODY_W - 4, 16, 12, { color = i == 1 and C.bone or C.ash }) end

    function p.draw()
        local d = data()
        if not d then return end
        local progress, run, plan = WorldMap.Progress(), Endless.Run, Route.plan
        local country = progress.currentCountry or ""
        local night = not run and Rules.InNightmare(progress, country)
        place.Text = run and "Endless" or country == "" and "First lab wave" or countryName(country)
        place.TextColor3 = night and C.blood or C.bone
        wave.Text = run and string.format("Wave %s, best %s", tostring(run.wave), tostring(d.endless and d.endless.best or 0))
            or string.format("%s %d of %d", night and "Nightmare, wave" or "Wave", progress.sceneIndex or 1, math.max(1, #Rules.SceneList(country, progress)))
        why.Text = not Set.run and "Paused. Press Start to go on."
            or (plan and (plan.record and "Playing for a new record" or plan.farm and "Earning until the team is stronger"
                or "Taking a new country") or "Starting") .. (Route.losses > 0 and string.format(", lost %d here", Route.losses) or "")
        local left, horde = tonumber(State.Get("humansLeft")) or 0, tonumber(State.Get("infected")) or 0
        local all = math.max(Battle.most or 0, left)
        humans.Text = all > 0 and string.format("%d humans left, horde %d", left, horde) or "Waiting for the next wave"
        turned(all > 0 and 1 - left / all or 0, 0, night and C.blood or C.toxic)
        local perPoint, perShard = Earn.rate()
        coins.Text, gems.Text = short(points()), short(shards())
        coinRate.Text, gemRate.Text = short(perPoint) .. " a minute", short(perShard) .. " a minute"

        local count = { 0, 0, 0 }
        for _, id in ipairs(ids) do
            local state = Rules.IsNightmareCleared(progress, id) and 2 or Rules.IsCleared(progress, id) and 1 or 3
            count[state] = count[state] + 1
            Atlas.color(id, id == country and not run and C.amber or state == 2 and C.blood or state == 1 and C.toxic or C.open)
        end
        legend[1].Text, legend[2].Text, legend[3].Text = count[1] .. " infected", count[2] .. " in Nightmare", count[3] .. " still clean"
        local middle = not run and Atlas.center[country]
        ring.Visible = middle ~= nil and middle ~= false
        if middle then
            ring.Position, ring.Size = UDim2.fromOffset(middle.X, middle.Y), UDim2.fromOffset(6, 6)
            tween(ring, 0.8, { Size = UDim2.fromOffset(26, 26) })
        end

        local slots, team = Team.slots(d), d.team or {}
        for i, tile in ipairs(tiles) do
            local id = team[i]
            local known = type(id) == "string" and Defs.Zombies[id] ~= nil
            tile.frame.BackgroundTransparency = i <= slots and 0 or 0.65
            tile.image.Image = known and zombieImage(id) or i > slots and ICON.lock or ""
            tile.image.ImageTransparency = known and 0 or 0.6
            tile.edge.BackgroundColor3 = known and rarityColor(id) or C.raised
            tile.strain(known and Growth.Strain(d, id) or 0)
            local trains = known and table.find(Team.training or {}, id)
            tile.level.Text = known and (trains and "Trains " or "Level ") .. Levels.Level(d, id) or i <= slots and "Empty" or "Locked"
            tile.level.TextColor3 = trains and C.amber or known and C.bone or C.ash
        end

        local function goal(i, name, cost, have, rate)
            goals[i].name.Text = name
            goals[i].cost.Text = cost and short(cost) or ""
            goals[i].bar(cost and have / cost or 0, cost and (have + rate * 10) / cost or 0)
        end
        local up = Buy.next
        goal(1, up and up.name or "All affordable ones bought", up and up.cost, points(), perPoint)
        local offer = Lab.saving or Lab.offers and Lab.offers[1]
        goal(2, offer and title(offer.name) or "Nothing to buy yet", offer and offer.cost, shards(), perShard)
        local chase = Lab.target
        goal(3, chase and chase.name:gsub("^buy ", "") .. (chase.wait > 0 and ", in " .. waitText(chase.wait) or ", now")
            or "Nothing within reach yet", chase and chase.cost, shards(), perShard)
        for i, line in ipairs(lines) do line.Text = Log.lines[#Log.lines - i + 1] or "" end
        facePicture.Image = zombieImage(Team.leader)
    end
end

----------------------------------------------------------------- team
do
    local p, f = page("Team", true)
    local note = text(f, 2, 0, BODY_W - 20, 18, 12, { color = C.ash })
    local bench = text(f, 2, 0, 400, 20, 14, { bold = true, text = "On the bench" })
    local fill = rows(function()
        local row = box(f, 0, 0, BODY_W - 12, 54, C.panel, 9)
        return { frame = row, image = picture(row, 8, 6, 42), name = text(row, 60, 8, 180, 18, 14, { bold = true }),
            what = text(row, 60, 28, 200, 16, 11, { color = C.ash }), level = text(row, 268, 8, 90, 16, 12), xp = meter(row, 268, 30, 84, 8, C.sky),
            strain = pips(row, 372, 23, 8), now = text(row, 440, 7, 130, 16, 12, { bold = true }), bar = meter(row, 440, 30, 120, 8, C.toxic),
            state = text(row, 572, 6, BODY_W - 12 - 584, 42, 11, { right = true, wrap = true, middle = true, color = C.ash }) }
    end)
    function p.draw()
        local d = data()
        if not d then return end
        local list, inTeam, most = {}, {}, 1
        for _, id in pairs(d.team or {}) do
            if type(id) == "string" and Defs.Zombies[id] then
                inTeam[id] = true
                table.insert(list, { id = id, now = Team.now(d, id), later = Team.later(d, id) })
            end
        end
        table.sort(list, function(a, b) return a.now > b.now end)
        local size, rest = #list, {}
        for _, entry in ipairs(Team.owned(d)) do
            if not inTeam[entry.id] then table.insert(rest, entry) end
        end
        table.sort(rest, function(a, b) return a.later > b.later end)
        for i = 1, math.min(8, #rest) do table.insert(list, rest[i]) end
        for _, entry in ipairs(list) do most = math.max(most, entry.later < 1e8 and entry.later or 0) end
        local goal = Team.goal(d)
        note.Text = "Strength counts stats, level, strain and what the ability really does in a fight. Pale: after training."
        bench.Position = UDim2.fromOffset(2, 28 + size * 60)
        fill(#list, function(i, row)
            local entry = list[i]
            local id, z = entry.id, Defs.Zombies[entry.id]
            row.frame.Position = UDim2.fromOffset(0, 24 + (i - 1) * 60 + (i > size and 30 or 0))
            row.image.Image, row.name.Text, row.name.TextColor3 = zombieImage(id), z.name or id, rarityColor(id)
            row.what.Text = tostring(z.rarity) .. ", " .. (tostring(z.desc or ""):match("^([^:]+):") or "no ability")
            local level, have, need = Levels.FromXp(Levels.Xp(d, id))
            row.level.Text = "Level " .. level
            row.xp((tonumber(need) or 0) > 0 and have / need or 1)
            row.strain(Growth.Strain(d, id))
            row.now.Text = "Strength " .. math.floor(math.min(entry.now, 99999))
            row.bar((entry.now / most) ^ 0.5, (entry.later / most) ^ 0.5)
            local trains = table.find(Team.training or {}, id)
            row.state.Text = i <= size and (trains and "Training in easy waves" or goal[id] and "Fights, stays" or "Fights until a better one is ready")
                or goal[id] and "Next to be trained" or "Not needed"
            row.state.TextColor3 = trains and C.amber or (i <= size or goal[id]) and C.toxic or C.ash
        end)
        f.CanvasSize = UDim2.fromOffset(0, 30 + #list * 60 + 30)
    end
end

----------------------------------------------------------------- spending
do
    local p, f = page("Spending", true)
    local luck = box(f, 0, 0, BODY_W - 12, 62, C.panel, 9)
    picture(luck, 10, 10, 42, ICON.tube)
    local lever = text(luck, 64, 11, 480, 20, 14, { bold = true })
    local leverWhy = text(luck, 64, 32, 480, 18, 12, { color = C.ash })
    text(f, 2, 72, 500, 20, 14, { bold = true, text = "Best use of shards, strongest first" })
    local upgradeTitle = text(f, 2, 0, 400, 20, 14, { bold = true, text = "Next upgrades" })
    local function build()
        local row = box(f, 0, 0, BODY_W - 12, 42, C.panel, 8)
        return { frame = row, image = picture(row, 8, 5, 32), name = text(row, 52, 4, 220, 18, 13), sub = text(row, 52, 21, 220, 15, 11, { color = C.ash }),
            bar = meter(row, 290, 17, 240, 8, C.toxic), cost = text(row, 540, 4, BODY_W - 12 - 552, 18, 13, { right = true, bold = true }),
            wait = text(row, 540, 21, BODY_W - 12 - 552, 15, 11, { right = true, color = C.ash }) }
    end
    local fillOffers, fillUpgrades = rows(build), rows(build)
    function p.draw()
        local offers, ups = Lab.offers or {}, Buy.list or {}
        lever.Text = "Lab lever: " .. (Lab.why ~= "" and Lab.why:gsub(" %(.*", "") or "not chosen yet")
        leverWhy.Text = (Lab.why:match("%((.*)%)") or "chosen for your shards a minute") .. ". Hatched " .. Lab.hatched .. " this session."
        local n = math.min(8, #offers)
        local top = offers[1] and offers[1].rank or 1
        fillOffers(n, function(i, row)
            local offer = offers[i]
            row.frame.Position = UDim2.fromOffset(0, 96 + (i - 1) * 47)
            row.image.Image = offer.id and zombieImage(offer.id) or ICON.tube or ""
            row.name.Text = title(offer.name)
            row.sub.Text = offer.kind == "fuse" and "15% stronger" or offer.kind == "mutate" and "a free slot for a mutation"
                or offer.kind == "buy" and "from another player" or "real odds and pity counted"
            row.bar(offer.rank / math.max(top, 1e-12), 0, i == 1 and C.toxic or C.line)
            row.cost.Text = short(offer.cost)
            row.wait.Text = offer.wait > 0 and "in " .. waitText(offer.wait) or "affordable"
        end)
        local y = 104 + n * 47
        upgradeTitle.Position = UDim2.fromOffset(2, y)
        local m, have = math.min(6, #ups), points()
        fillUpgrades(m, function(i, row)
            local up = ups[i]
            row.frame.Position = UDim2.fromOffset(0, y + 24 + (i - 1) * 47)
            row.image.Image = ICON.upgrade or ""
            row.name.Text, row.sub.Text = up.name, "level " .. up.level
            row.bar(have / up.cost, 0, C.amber)
            row.cost.Text, row.wait.Text = short(up.cost), have >= up.cost and "affordable" or math.floor(have / up.cost * 100) .. "%"
        end)
        f.CanvasSize = UDim2.fromOffset(0, y + 30 + m * 47)
    end
end

----------------------------------------------------------------- market
do
    local p, f = page("Market", true)
    local note = text(f, 2, 0, BODY_W - 16, 18, 12, { color = C.ash })
    local empty = text(f, 2, 30, BODY_W - 30, 60, 14, { wrap = true })
    local HISTORY = 26
    local fill = rows(function()
        local row = box(f, 0, 0, BODY_W - 12, 50, C.panel, 8)
        local bars = {}
        for i = 1, HISTORY do
            bars[i] = make("Frame", row, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromOffset(250 + (i - 1) * 6, 42),
                Size = UDim2.fromOffset(4, 4), BorderSizePixel = 0, BackgroundColor3 = C.line })
        end
        return { frame = row, bars = bars, image = picture(row, 8, 6, 38), name = text(row, 56, 7, 166, 18, 13, { bold = true }),
            sub = text(row, 56, 26, 166, 16, 11, { color = C.ash }), price = text(row, 428, 7, 90, 18, 14, { right = true, bold = true }),
            usual = text(row, 428, 26, 90, 16, 11, { right = true, color = C.ash }),
            verdict = text(row, 530, 7, BODY_W - 12 - 542, 36, 12, { right = true, wrap = true }) }
    end)
    function p.draw()
        local d = data()
        if not d then return end
        if not ExchangeConfig or not ExchangeConfig.Unlocked(d) then
            note.Text, empty.Text = "", "The Exchange opens at 10 countries. Prices show up here after that."
            fill(0)
            return
        end
        local list = {}
        for _, slot in pairs(d.exchange and d.exchange.s or {}) do
            local entry = type(slot) == "table" and ExchangeConfig.Get(slot.b)
            if entry then table.insert(list, { entry = entry, order = slot, rank = 1e9 }) end
        end
        local value = {}
        for _, offer in ipairs(Lab.offers or {}) do
            if offer.kind == "buy" then value[offer.key] = offer end
        end
        for key, view in pairs(Market.view) do
            local entry = type(view) == "table" and view.s and ExchangeConfig.Get(key)
            if entry and entry.kind == "zombie" and not entry.variant then
                table.insert(list, { entry = entry, view = view, offer = value[key], rank = value[key] and value[key].rank
                    or (Market.dear[entry.name] and 1e-9 or 1e-12 / view.s) })
            end
        end
        table.sort(list, function(a, b)
            if a.rank ~= b.rank then return a.rank > b.rank end
            return a.entry.key < b.entry.key
        end)
        local n = math.min(14, #list)
        note.Text = string.format("Players set these prices. Last look %s ago, %d order slots free. Sells %d%% under the cheapest.", ago(os.clock() - Market.at), Market.free(d), Set.undercut)
        empty.Text = n == 0 and "No prices yet. The Exchange is read every few minutes while the script runs." or ""
        fill(n, function(i, row)
            local item = list[i]
            local entry, view, order = item.entry, item.view, item.order
            row.frame.Position = UDim2.fromOffset(0, 24 + (i - 1) * 55)
            row.image.Image = entry.kind == "zombie" and zombieImage(entry.id) or Items.Defs[entry.id] and Items.Defs[entry.id].icon or ""
            row.name.Text = ExchangeConfig.FullName(entry)
            row.name.TextColor3 = entry.kind == "zombie" and rarityColor(entry.id) or C.bone
            local seen = Prices.seen[entry.key] or {}
            local low, high = math.huge, 0
            for k = math.max(1, #seen - HISTORY + 1), #seen do low, high = math.min(low, seen[k][2]), math.max(high, seen[k][2]) end
            for k, bar in ipairs(row.bars) do
                local note2 = seen[#seen - HISTORY + k]
                bar.Visible = note2 ~= nil
                if note2 then
                    local part = high > low and (note2[2] - low) / (high - low) or 0.4
                    bar.Size = UDim2.fromOffset(4, math.floor(6 + part * 28))
                    bar.BackgroundColor3 = k == HISTORY and C.amber or C.line
                end
            end
            if order then
                row.sub.Text = order.k == "s" and "our sale" or "our bid"
                row.price.Text, row.usual.Text = short(order.p), string.format("%d of %d left", order.r or 0, order.q or 0)
                row.verdict.Text, row.verdict.TextColor3 = order.k == "s" and "Selling" or "Buying", C.sky
                return
            end
            local usual = Prices.usual(entry, Market.guide(entry))
            local change = math.floor((view.s / usual - 1) * 100 + 0.5)
            row.sub.Text = tostring(Defs.Zombies[entry.id].rarity) .. ", " .. (view.sn or 0) .. " for sale"
            row.price.Text, row.usual.Text = short(view.s), "usual " .. short(usual)
            local percent = change == 0 and "usual price" or math.abs(change) .. (change < 0 and "% cheaper" or "% dearer")
            row.verdict.Text = percent .. "\n" .. (item.offer and (item.offer.wait <= 0 and "Worth it"
                or (Lab.target == item.offer or Lab.saving == item.offer) and "Saving, " .. waitText(item.offer.wait) or "Possible in " .. waitText(item.offer.wait))
                or Market.dear[entry.name] and "Waiting" or "Not needed")
            row.verdict.TextColor3 = item.offer and C.toxic or Market.dear[entry.name] and C.blood or C.ash
        end)
        f.CanvasSize = UDim2.fromOffset(0, 30 + n * 55)
    end
end

----------------------------------------------------------------- accounts
do
    local p, f = page("Accounts", true)
    local note = text(f, 2, 0, BODY_W - 16, 34, 12, { color = C.ash, wrap = true })
    local wantsTitle = text(f, 2, 0, 400, 20, 14, { bold = true, text = "The main wants" })
    local fill = rows(function()
        local row = box(f, 0, 0, BODY_W - 12, 54, C.panel, 9)
        return { frame = row, image = picture(row, 8, 6, 42), name = text(row, 60, 8, 190, 18, 14, { bold = true }),
            what = text(row, 60, 28, 190, 16, 11, { color = C.ash }), countries = text(row, 262, 8, 120, 18, 13), place = text(row, 262, 28, 180, 16, 11, { color = C.ash }),
            coins = text(row, 430, 8, 90, 18, 13, { right = true }), gems = text(row, 430, 28, 90, 16, 11, { right = true, color = C.ash }),
            seen = text(row, 536, 8, BODY_W - 12 - 548, 38, 12, { right = true, color = C.ash }) }
    end)
    local fillWants = rows(function()
        local tile = box(f, 0, 0, 79, 84, C.panel, 8)
        return { frame = tile, image = picture(tile, 17, 6, 44), name = text(tile, 3, 52, 73, 14, 10, { center = true }),
            n = text(tile, 3, 66, 73, 14, 10, { center = true, color = C.ash }) }
    end)
    function p.draw()
        local perPoint, perShard = Earn.rate()
        local mine = { name = Player.Name, main = Set.main, countries = Crew.mine.countries, job = game.JobId, at = os.time(), p = perPoint, s = perShard,
            lead = Team.leader, doing = Crew.mine.doing }
        local list = { mine }
        for _, other in pairs(Crew.ids) do table.insert(list, other) end
        table.sort(list, function(a, b)
            if (a.main == true) ~= (b.main == true) then return a.main == true end
            return tostring(a.name) < tostring(b.name)
        end)
        note.Text = #list == 1 and "Only this account is online. Accounts on this PC find each other; the others join on the website, page Zombie."
            or string.format("%d accounts work together. Helpers hatch and buy what the main needs and trade it over.", #list)
        note.Text = note.Text .. "\nWebsite: " .. Web.text .. (Web.at and ", last answer " .. ago(os.clock() - Web.at) .. " ago" or "")
        fill(#list, function(i, row)
            local a = list[i]
            row.frame.Position = UDim2.fromOffset(0, 38 + (i - 1) * 60)
            row.image.Image = zombieImage(a.lead)
            row.name.Text, row.name.TextColor3 = tostring(a.name), a.main and C.amber or C.bone
            row.what.Text = (a.main and "Main account" or Crew.main and "Helper" or "On its own") .. (a == mine and ", this one" or "")
            row.countries.Text, row.place.Text = (a.countries or 0) .. " countries", tostring(a.doing or "")
            row.coins.Text, row.gems.Text = short(a.p) .. " a min", short(a.s) .. " shards"
            row.seen.Text = a.job == game.JobId and "Same server" or "Other server"
            row.seen.TextColor3 = a.job == game.JobId and C.toxic or C.ash
        end)
        local wants = {}
        for id, want in pairs(Set.main and Crew.mine.wants or Crew.main and Crew.main.wants or {}) do
            table.insert(wants, { id = id, g = want.g, n = want.n })
        end
        table.sort(wants, function(a, b)
            if a.g ~= b.g then return a.g > b.g end
            return a.id < b.id
        end)
        local y, n = 46 + #list * 60, math.min(16, #wants)
        wantsTitle.Visible, wantsTitle.Position = n > 0, UDim2.fromOffset(2, y)
        fillWants(n, function(i, tile)
            tile.frame.Position = UDim2.fromOffset(((i - 1) % 8) * 86, y + 26 + ((i - 1) // 8) * 90)
            tile.image.Image, tile.name.Text, tile.name.TextColor3 = zombieImage(wants[i].id), zombieName(wants[i].id), rarityColor(wants[i].id)
            tile.n.Text = "up to " .. wants[i].n
        end)
        f.CanvasSize = UDim2.fromOffset(0, y + 40 + math.ceil(n / 8) * 90)
    end
end

----------------------------------------------------------------- log
do
    local p, f = page("Log", true)
    local COLORS = { { "ERROR", C.blood }, { "STUCK", C.blood }, { "lost ", C.blood }, { "beaten", C.toxic }, { "TRADE", C.sky }, { "exchange", C.sky },
        { "JACKPOT", C.sky }, { "hatched", C.amber }, { "team slot", C.amber }, { "fuse", C.amber }, { "saving", C.amber } }
    local fill = rows(function(i)
        local row = box(f, 0, (i - 1) * 20, BODY_W - 12, 19)
        return { frame = row, time = text(row, 4, 0, 62, 19, 11, { color = C.ash }), line = text(row, 70, 0, BODY_W - 86, 19, 12) }
    end)
    function p.draw()
        local n = math.min(80, #Log.lines)
        fill(n, function(i, row)
            local line = Log.lines[#Log.lines - i + 1]
            row.time.Text, row.line.Text = line:sub(1, 8), line:sub(10)
            local color = C.bone
            for _, pair in ipairs(COLORS) do
                if line:find(pair[1], 10, true) then
                    color = pair[2]
                    break
                end
            end
            row.line.TextColor3 = color
        end)
        f.CanvasSize = UDim2.fromOffset(0, n * 20 + 6)
    end
end

----------------------------------------------------------------- settings
do
    local _, f = page("Settings", true)
    local w = math.floor((BODY_W - 22) / 2)
    for i, row in ipairs(SWITCHES) do
        local key = row[1]
        local line = make("TextButton", f, { Position = UDim2.fromOffset(((i - 1) % 2) * (w + 10), ((i - 1) // 2) * 44), Size = UDim2.fromOffset(w, 39),
            BackgroundColor3 = C.panel, BorderSizePixel = 0, AutoButtonColor = false, Text = "" })
        round(line, 8)
        text(line, 12, 4, w - 76, 18, 13, { text = row[2] })
        text(line, 12, 20, w - 76, 15, 11, { color = C.ash, text = row[3] })
        local track = box(line, w - 54, 9, 42, 21, C.raised, 10)
        local knob = box(track, 3, 3, 15, 15, C.bone, 7)
        switchShows[key] = function()
            tween(track, 0.12, { BackgroundColor3 = Set[key] and C.toxic or C.raised })
            tween(knob, 0.12, { Position = UDim2.fromOffset(Set[key] and 24 or 3, 3) })
        end
        track.BackgroundColor3 = Set[key] and C.toxic or C.raised
        knob.Position = UDim2.fromOffset(Set[key] and 24 or 3, 3)
        line.Activated:Connect(function() setSwitch(key, not Set[key]) end)
    end
    f.CanvasSize = UDim2.fromOffset(0, math.ceil(#SWITCHES / 2) * 44 + 4)
end

local facts = {}
for i = 1, 5 do facts[i] = text(Nav, 16, HEIGHT - 56 - 20 - (6 - i) * 18, NAV - 20, 16, 11, { color = C.ash }) end
facts[5].Text = "Version " .. VERSION:sub(2)

-- Once a second, from its own thread.
local function drawWindow()
    headLine.Text = Status.head
    facts[1].Text = "Running " .. ago(os.clock() - Earn.startedAt)
    facts[2].Text, facts[3].Text = Session.won .. " countries won", Session.lost .. (Session.lost == 1 and " fight lost" or " fights lost")
    facts[4].Text = Lab.hatched .. " hatched"
    if folded then
        local perPoint, perShard = Earn.rate()
        headTitle.Text = string.format("%s points, %s shards a minute", short(perPoint), short(perShard))
    else
        headTitle.Text = "Outbreak autopilot"
        if Pages[current].draw then Pages[current].draw() end
    end
end
open("Overview")
Main.Position = UDim2.new(0.5, 0, 0.5, -HEIGHT / 2 * zoomNow())
Zoom.Scale = zoomNow() * 0.92
tween(Zoom, 0.2, { Scale = zoomNow() })
if workspace.CurrentCamera then
    link(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), function() Zoom.Scale = zoomNow() end)
end

do -- drag
    local from, start
    Head.InputBegan:Connect(function(input)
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
            -- Not while a trade is open: its end says who it came from.
            if data() and not Trade.state then safe("jackpots", Jack.step, data()) end
            if Set.team then
                if Combat.Round.Phase == "waiting" then Team.equip() end
                safe("gear", Team.gear)
            end
            task.wait(3)
        end
    end)

    if Web.on then
        task.spawn(function()
            while alive() do
                safe("website", Web.step, function(key, value)
                    pcall(identity, 8)
                    log("from the website: " .. key)
                    setSwitch(key, value)
                end)
                task.wait(Web.wait)
            end
        end)
    end

    -- The window and the log file have their own thread: they go on whatever happens elsewhere. A game
    -- function can take away the right to write into the protected gui folder: then the window moves.
    task.spawn(function()
        local moved = false
        while alive() do
            local ok, problem = pcall(function()
                drawWindow()
            end)
            if not ok and not moved then
                moved = true
                log("window: " .. tostring(problem))
                pcall(identity, 8)
                if not pcall(drawWindow) then
                    pcall(function() Gui.Parent = Player:WaitForChild("PlayerGui") end)
                end
            end
            flushLog()
            task.wait(1)
        end
    end)

    -- A line to learn from: how fast is every phase, where is the time lost?
    local function report()
        local stage, cleared = phase()
        local p, s = Earn.rate()
        log(string.format("REPORT " .. Crew.role() .. " %s countries %d nightmare %d power %s points %s (%s/min) shards %s (%s/min) luck %s team %s",
            stage.name, cleared, Rules.NightmareCount(WorldMap.Progress()), short(Team.power()), short(points()), short(p),
            short(shards()), short(s), Lab.why, Team.line()))
    end

    local tick = 0
    while alive() do
        tick = tick + 1
        pcall(identity, 8)
        if Set.run then
            guard("battle", Battle.step)
            if Set.items then guard("items", function() Use.step(Battle.hard()) end) end
        else
            Status.head = "Auto battle is off"
        end
        if Set.skip then guard("popups", Skip.step) end
        if Trade.state then guard("trade accept", Trade.accept) end
        if tick % 10 == 1 then Earn.step() end
        if tick % 300 == 60 then safe("report", report) end
        task.wait(1)
    end
end)
