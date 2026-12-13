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

print("[Pixel Empire] Auto Passive V1.1 loaded")
