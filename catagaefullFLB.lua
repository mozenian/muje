-- chop_tree_choco.lua
-- Standalone Chocolate-mutation ESP & Auto Chop script for "Chop a Tree and Grow an Egg".
--
-- Features:
--   * Chocolate ESP (screen-space anti-overlap labels + Deep Scan force-streaming)
--   * Auto Chop Choco (scans Chocolate trees in reachable zones, walks, equips EggGameAxe,
--     chops with axe:Activate() when within Reach, optional straight-road Pickup & Deposit -> GUI Base)
--   * Auto Buy Speed Trails, Auto Buy Mounts (rotating cash shop), Auto Upgrade Training (all ON by default)
--   * Risk (phase tree/wall obstacles) & Anti-hit (swerve) ON by default
--   * FPS Boost toggle + Multi-layer Anti-AFK (beats Roblox Idled + game AfkHopClient)
--   * Server Monitor Webhook (Nebula/Astral/Divine/Glitched/1000% -> Discord webhook)
--   * Auto Trade (accept QB & optional Points, cancel non-QB; auto-send Pcoin & Chocolate ONLY to keekeekitty6 / Ikelforhair)
--   * Auto Tutorial (from chop_autotutorial.lua, runs ONLY when TutorialStep ~= nil under unified task scheduler)
--   * (DIHAPUS) Avoid Same Bot / Anti-Collision Bot Hop -- toggle dibuang, flag selalu false; engine AVOID dibiarkan inert

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local UIS = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local TextService = game:GetService("TextService")
local VirtualUser = game:GetService("VirtualUser")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")
local TeleportService = game:GetService("TeleportService")

local LP = Players.LocalPlayer
if not LP then
    local t0 = os.clock()
    repeat task.wait() until Players.LocalPlayer or os.clock() - t0 > 10
    LP = Players.LocalPlayer
end
if not LP then
    warn("[ChocoFarm] LocalPlayer nil after 10s, aborting.")
    return
end

local alive = true

-- ===== Config & State =====
local CHOCO_COLOR = Color3.fromRGB(205, 140, 92)
local SCAN_X = { 50, 150, 250, 350, 450, 550, 650, 750, 850, 950, 1050, 1150, 1250, 1350, 1450, 1550 }
local SCAN_INTERVAL = 4

local S = {
    espOn = true,
    deepScan = true,
    monitor = true,       -- default ON: chop_server_monitor webhook (Nebula/Astral/Divine/Glitched/1000%)
    autoChoco = false,    -- default OFF: akun monitor, diam (tidak auto nebang coklat)
    pickupFruit = false,  -- default OFF (per user screenshot)
    antiHit = true,       -- default ON: swerve around nearby players
    risk = true,          -- default ON: phase through tree/wall obstacles
    noclip = true,        -- default ON: full character noclip (dekorasi sering bikin nyangkut, bukan cuma tree/wall)
    autoTrails = true,    -- default ON: auto buy & equip better speed trails
    autoMounts = true,    -- default ON: auto buy rotating shop cash mounts & equip best
    autoTrainUp = true,   -- default ON: auto upgrade training pad level
    autoTrade = true,     -- default ON: accept trade, wait, cancel non-QB, ready on QB
    tradePoints = true,   -- default ON: also accept Points-only trades (merged with chop_autotrade_points)
    autoSendMain = true,  -- default ON: send TimePoints + Chocolate ONLY to whitelisted main accounts
    autoTutorial = true,  -- default ON: complete tutorial automatically ONLY when TutorialStep ~= nil
    avoidSameBot = false, -- DIHAPUS: fitur "Avoid Same Bot" dimatikan permanen (toggle dibuang,
                          -- engine AVOID dibiarkan ada tapi inert karena flag ini selalu false)
    fpsBoost = true,      -- default ON: reduce shadows/particles/post-effects for higher FPS
    antiAfk = true,       -- default ON: multi-layer Anti-AFK (Idled + UIS InputBegan for AfkHopClient)
    monEvent = true,      -- default ON (penting): deteksi target EVENT-DRIVEN. Listener Mutation/State/
                          -- HangingFruit tiap pohon -> lapor DETIK itu, tak nunggu sweep ~10 dtk (target
                          -- sering ketebang < 10 dtk). Juga lepas `reported` saat pohon KELUAR status
                          -- target -> kemunculan berikutnya (mutasi sama) di server yang sama dilapor lagi.
}

local CFG_FILE = "flb_choco_config_v3.json"
local PERSIST = {
    "espOn", "deepScan", "monitor", "pickupFruit",
    "antiHit", "risk", "noclip", "autoTrails", "autoMounts", "autoTrainUp",
    "autoTrade", "tradePoints", "autoSendMain", "autoTutorial",
    "fpsBoost", "antiAfk", "monEvent",
}

local function saveCfg()
    local t = {}
    for _, k in ipairs(PERSIST) do t[k] = S[k] end
    local ok, enc = pcall(function() return HttpService:JSONEncode(t) end)
    if ok and type(writefile) == "function" then pcall(writefile, CFG_FILE, enc) end
end

local function loadCfg()
    if type(isfile) ~= "function" or type(readfile) ~= "function" or not isfile(CFG_FILE) then return end
    local ok, data = pcall(function() return HttpService:JSONDecode(readfile(CFG_FILE)) end)
    if not ok or type(data) ~= "table" then return end
    for _, k in ipairs(PERSIST) do
        if data[k] ~= nil then S[k] = data[k] and true or false end
    end
end

loadCfg()

local function isChocoMut(mut)
    return string.find(tostring(mut), "Chocolate", 1, true) ~= nil
end

-- ===== Multi-layer Anti-AFK (Idled + UIS InputBegan so AfkHopClient never rejoins) =====
local VIM_OK, VIM = pcall(function() return game:GetService("VirtualInputManager") end)

local function pulseInput()
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
    -- VirtualUser alone does NOT fire UserInputService.InputBegan, so the game's
    -- AfkHopClient would still hit 1140s (19 min) and force-rejoin! Triggering a
    -- harmless Unknown key event resets AfkHopClient's input clock too.
    local sentVim = false
    if VIM_OK and VIM then
        sentVim = pcall(function()
            VIM:SendKeyEvent(true, Enum.KeyCode.Unknown, false, game)
            task.wait(0.05)
            VIM:SendKeyEvent(false, Enum.KeyCode.Unknown, false, game)
        end)
    end
    if not sentVim and type(firesignal) == "function" then
        pcall(firesignal, UIS.InputBegan, {
            UserInputType = Enum.UserInputType.Keyboard,
            KeyCode = Enum.KeyCode.Unknown,
        }, false)
    end
end

local idledConn
idledConn = LP.Idled:Connect(function()
    if not alive then idledConn:Disconnect(); return end
    if not S.antiAfk then return end
    pulseInput()
end)

task.spawn(function()
    while alive do
        task.wait(math.random(65, 110))
        if not alive then break end
        if S.antiAfk then
            pulseInput()
            pcall(function()
                local cam = workspace.CurrentCamera
                if cam and cam.CameraType == Enum.CameraType.Custom then
                    local ang = (math.random(0, 1) == 0 and 1 or -1) * math.rad(0.4)
                    cam.CFrame = cam.CFrame * CFrame.Angles(0, ang, 0)
                end
            end)
        end
    end
end)

-- ===== FPS Boost =====
local FPS = { applied = false, saved = {}, conn = nil }

function FPS.stripFx(inst)
    if not S.fpsBoost then return end
    if inst:IsA("ParticleEmitter") or inst:IsA("Trail") or inst:IsA("Beam")
        or inst:IsA("Fire") or inst:IsA("Smoke") or inst:IsA("Sparkles") then
        if FPS.saved[inst] == nil then FPS.saved[inst] = inst.Enabled end
        inst.Enabled = false
    elseif inst:IsA("PostEffect") then
        if FPS.saved[inst] == nil then FPS.saved[inst] = inst.Enabled end
        inst.Enabled = false
    end
end

function FPS.apply(on)
    if on then
        FPS.applied = true
        pcall(function()
            if FPS.saved._shadows == nil then FPS.saved._shadows = Lighting.GlobalShadows end
            if FPS.saved._fog == nil then FPS.saved._fog = Lighting.FogEnd end
            Lighting.GlobalShadows = false
            Lighting.FogEnd = 9e9
        end)
        pcall(function()
            local t = workspace:FindFirstChildOfClass("Terrain")
            if t then
                if FPS.saved._wave == nil then FPS.saved._wave = t.WaterWaveSize end
                t.WaterWaveSize = 0
                t.WaterReflectance = 0
            end
        end)
        pcall(function()
            settings().Rendering.QualityLevel = Enum.QualityLevel.Level01
        end)
        pcall(function()
            local egg = ReplicatedStorage:FindFirstChild("EggGame")
            local rem = egg and egg:FindFirstChild("Remotes")
            local setRem = rem and rem:FindFirstChild("Settings")
            if setRem and setRem:IsA("RemoteEvent") then
                setRem:FireServer("LowGraphics", true)
            end
        end)
        for _, d in ipairs(Lighting:GetChildren()) do FPS.stripFx(d) end
        for _, d in ipairs(workspace:GetDescendants()) do FPS.stripFx(d) end
        if not FPS.conn then
            FPS.conn = workspace.DescendantAdded:Connect(function(d)
                if alive and S.fpsBoost then FPS.stripFx(d) end
            end)
        end
    else
        if not FPS.applied then return end
        FPS.applied = false
        if FPS.conn then FPS.conn:Disconnect(); FPS.conn = nil end
        pcall(function()
            if FPS.saved._shadows ~= nil then Lighting.GlobalShadows = FPS.saved._shadows end
            if FPS.saved._fog ~= nil then Lighting.FogEnd = FPS.saved._fog end
        end)
        pcall(function()
            local t = workspace:FindFirstChildOfClass("Terrain")
            if t and FPS.saved._wave ~= nil then t.WaterWaveSize = FPS.saved._wave end
        end)
        for inst, prev in pairs(FPS.saved) do
            if typeof(inst) == "Instance" and inst.Parent and type(prev) == "boolean" then
                pcall(function() inst.Enabled = prev end)
            end
        end
        table.clear(FPS.saved)
    end
end

-- ===== Auto Chop & Upgrades Table =====
local AC = {
    msg = "",
    shopMsg = "",
    REACH = 12,
    chocoList = nil,
}
do
    local ok, t = pcall(function() return require(ReplicatedStorage.EggGame.Trees) end)
    AC.Trees = ok and t or nil
    local okCfg, cfg = pcall(function() return require(ReplicatedStorage.EggGame.Config) end)
    AC.Config = okCfg and cfg or nil
    local okSCfg, scfg = pcall(function() return require(ReplicatedStorage.Shared.Config) end)
    AC.SharedConfig = okSCfg and scfg or nil
    local okMnt, mnt = pcall(function() return require(ReplicatedStorage.EggGame.Mounts) end)
    AC.Mounts = okMnt and mnt or nil

    local egg = ReplicatedStorage:FindFirstChild("EggGame")
    local rem = egg and egg:FindFirstChild("Remotes")
    AC.travelRemote = rem and rem:FindFirstChild("Travel")
    AC.trailRemote = rem and rem:FindFirstChild("Trail")
    AC.mountRemote = rem and rem:FindFirstChild("MountShop")
    AC.trainUpRemote = rem and rem:FindFirstChild("TrainUpgrade")
    AC.TreesInst = egg and egg:FindFirstChild("Trees")
    AC.tradeRemote = rem and rem:FindFirstChild("Trade")
    local okZ, zMod = pcall(function() return require(egg.Zones) end)
    AC.Zones = okZ and zMod or nil
end

function AC.cash()
    local w = LP:FindFirstChild("Wallet")
    local c = w and w:FindFirstChild("Cash")
    return (c and (c:IsA("NumberValue") or c:IsA("IntValue"))) and c.Value or 0
end

function AC.curtain()
    local ti = AC.TreesInst
    if not ti then return false, 0, 999 end
    local now = workspace:GetServerTimeNow()
    local closed = ti:GetAttribute("CurtainClosed") == true
    local openAt = ti:GetAttribute("CurtainOpenAt")
    local nextClose = ti:GetAttribute("CurtainNextClose")
    local untilOpen = (typeof(openAt) == "number") and math.max(0, openAt - now) or 0
    local untilClose = (typeof(nextClose) == "number") and math.max(0, nextClose - now) or 999
    return closed, untilOpen, untilClose
end

-- ===== Auto Buy: Speed Trails, Mounts, Training Upgrade =====
function AC.stepTrails()
    local trails = AC.SharedConfig and AC.SharedConfig.Trails
    if not S.autoTrails or not AC.trailRemote or not trails then return end
    local ownedAttr = LP:GetAttribute("Trails")
    local ownedMap = {}
    if type(ownedAttr) == "string" then
        local ok, arr = pcall(function() return HttpService:JSONDecode(ownedAttr) end)
        if ok and type(arr) == "table" then
            for _, k in ipairs(arr) do ownedMap[k] = true end
        end
    end

    local cash = AC.cash()
    local bought = false
    for _, tr in ipairs(trails) do
        if tr.Key and type(tr.Price) == "number" and not ownedMap[tr.Key] and cash >= tr.Price then
            pcall(function() AC.trailRemote:FireServer("buy", tr.Key) end)
            AC.shopMsg = "Buy trail: " .. tr.Key
            bought = true
            task.wait(0.45)
            cash = AC.cash()
        end
    end

    -- Refresh owned & equip best owned trail
    ownedAttr = LP:GetAttribute("Trails")
    ownedMap = {}
    if type(ownedAttr) == "string" then
        local ok, arr = pcall(function() return HttpService:JSONDecode(ownedAttr) end)
        if ok and type(arr) == "table" then
            for _, k in ipairs(arr) do ownedMap[k] = true end
        end
    end
    local bestKey, bestBoost = nil, -1
    for _, tr in ipairs(trails) do
        if tr.Key and ownedMap[tr.Key] and (tr.Boost or 0) > bestBoost then
            bestKey, bestBoost = tr.Key, (tr.Boost or 0)
        end
    end
    local curLook = LP:GetAttribute("TrailLook") or LP:GetAttribute("Trail")
    if bestKey and curLook ~= bestKey then
        pcall(function() AC.trailRemote:FireServer("wear", bestKey) end)
        if not bought then AC.shopMsg = "Equip trail: " .. bestKey end
    end
end

function AC.stepMounts()
    if not S.autoMounts or not AC.mountRemote or not AC.Mounts then return end
    local ownedStr = LP:GetAttribute("MountsOwned")
    local ownedMap = {}
    if type(ownedStr) == "string" then
        for k in string.gmatch(ownedStr, "[^,]+") do ownedMap[k] = true end
    end

    -- Determine currently on-sale rotating cash mounts
    local onSale = {}
    local msLobby = workspace:FindFirstChild("Lobby") and workspace.Lobby:FindFirstChild("MountShop")
    local sources = { msLobby, AC.mountRemote }
    local now = workspace:GetServerTimeNow()
    for _, src in ipairs(sources) do
        if src then
            local attr = src:GetAttribute("OnSale")
            local nextAt = src:GetAttribute("NextChangeAt")
            if type(attr) == "string" and (type(nextAt) ~= "number" or now < nextAt) then
                for k in string.gmatch(attr, "[^,]+") do
                    if AC.Mounts.byKey and AC.Mounts.byKey[k] then
                        table.insert(onSale, k)
                    end
                end
                if #onSale > 0 then break end
            end
        end
    end
    if #onSale == 0 and type(AC.Mounts.currentShopSet) == "function" then
        local ok, set = pcall(AC.Mounts.currentShopSet, now)
        if ok and type(set) == "table" then onSale = set end
    end

    local cash = AC.cash()
    for _, key in ipairs(onSale) do
        local info = AC.Mounts.byKey and AC.Mounts.byKey[key]
        if info and info.Source == "Shop" and not ownedMap[key] then
            local okP, price = pcall(AC.Mounts.shopPrice, key)
            price = (okP and type(price) == "number") and price or info.Price
            if type(price) == "number" and cash >= price then
                local okBuy, okRes = pcall(function() return AC.mountRemote:InvokeServer("Buy", key) end)
                if okBuy and okRes ~= false then
                    AC.shopMsg = "Buy mount: " .. (info.DisplayName or key)
                    ownedMap[key] = true
                    task.wait(0.45)
                    cash = AC.cash()
                end
            end
        end
    end

    -- Equip highest-bonus owned mount
    ownedStr = LP:GetAttribute("MountsOwned")
    if type(ownedStr) == "string" then
        for k in string.gmatch(ownedStr, "[^,]+") do ownedMap[k] = true end
    end
    local bestKey, bestBonus = nil, -1
    if AC.Mounts.List then
        for _, m in ipairs(AC.Mounts.List) do
            if m.Key and ownedMap[m.Key] and (m.Bonus or 0) > bestBonus then
                bestKey, bestBonus = m.Key, (m.Bonus or 0)
            end
        end
    end
    local eq = LP:GetAttribute("EquippedMount")
    if bestKey and eq ~= bestKey then
        pcall(function() AC.mountRemote:InvokeServer("Equip", bestKey) end)
        AC.shopMsg = "Equip mount: " .. bestKey
    end
end

function AC.stepTrainUpgrade()
    if not S.autoTrainUp or not AC.trainUpRemote or not (AC.Config and AC.Config.Training and AC.Config.Training.Levels) then
        return
    end
    local levels = AC.Config.Training.Levels
    local cur = tonumber(LP:GetAttribute("TrainingLevel")) or 1
    local nxt = levels[cur + 1]
    if nxt and type(nxt.Price) == "number" and AC.cash() >= nxt.Price then
        pcall(function() AC.trainUpRemote:FireServer() end)
        AC.shopMsg = ("Upgrade Train -> Lv%d"):format(cur + 1)
        task.wait(0.4)
    end
end

-- ===== Webhook poster (dipakai Server Monitor lapor buah mutasi) =====
function AC.postWebhook(url, payload)
    local req = (syn and syn.request) or (http and http.request) or http_request or request
        or (fluxus and fluxus.request)
    if not req then return false end
    local ok, res = pcall(req, {
        Url = url,
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = HttpService:JSONEncode(payload),
    })
    local code = ok and res and (res.StatusCode or res.status_code)
    return code == 200 or code == 204
end

-- ===== Auto Trade (merged from chop_autotrade_points + Quantum Berry filter + Send Pcoin/Choco to Main) =====
-- STRICT WHITELIST: selain akun main di bawah ini, JANGAN pernah kasih Pcoin (TimePoints) ataupun Chocolate.
local MAIN_ACCOUNTS = {
    keekeekitty6 = true,
    ikelforhair = true,
}

local TRD = {
    state = nil,
    openedAt = 0,
    msg = "",
    conn = nil,
    sending = false,
    cooldownUntil = {},
    isSelfMain = MAIN_ACCOUNTS[string.lower(LP.Name)] == true,
}

function TRD.num(v) return (type(v) == "number" and v == v) and v or 0 end
function TRD.timePoints() return math.floor(TRD.num(LP:GetAttribute("TimePoints"))) end
function TRD.chocolateHave() return math.floor(TRD.num(LP:GetAttribute("Chocolate"))) end

function TRD.isMainName(name)
    return type(name) == "string" and MAIN_ACCOUNTS[string.lower(name)] == true
end

function TRD.isMainUserId(uid)
    if type(uid) ~= "number" then return false end
    local p = Players:GetPlayerByUserId(uid)
    return p ~= nil and TRD.isMainName(p.Name)
end

function TRD.busy()
    return TRD.sending or (TRD.state ~= nil)
end
AC.isTradeOpen = function() return TRD.state ~= nil end

function TRD.okToTrade(plr)
    if not plr then return false end
    if plr:GetAttribute("TutorialStep") ~= nil then return false end
    if plr:GetAttribute("CarriedFruit") ~= nil then return false end
    if plr:GetAttribute("CarriedGift") ~= nil then return false end
    local char = plr.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hrp then return false end
    if AC.Zones and AC.Zones.isPvP then
        local ok, pvp = pcall(AC.Zones.isPvP, hrp.Position)
        if ok and pvp then return false end
    end
    return true
end

function TRD.findMain()
    local now = os.clock()
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and TRD.isMainName(p.Name) and (TRD.cooldownUntil[p.UserId] or 0) <= now then
            if TRD.okToTrade(p) then return p end
        end
    end
    return nil
end

function TRD.walkToPlayer(target, reach, timeout)
    local reachDist = reach or 10
    local deadline = os.clock() + (timeout or 40)
    local function goalPos()
        local c = target and target.Character
        local h = c and c:FindFirstChild("HumanoidRootPart")
        return h and h.Position or nil
    end

    while os.clock() < deadline do
        if not alive or not S.autoSendMain or TRD.state ~= nil then return false end
        local char = LP.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        local myHrp = char and char:FindFirstChild("HumanoidRootPart")
        local g = goalPos()
        if not (hum and myHrp and g) then return false end
        if (myHrp.Position - g).Magnitude <= reachDist then return true end
        if not (TRD.okToTrade(LP) and TRD.okToTrade(target)) then return false end

        local path = PathfindingService:CreatePath({
            AgentRadius = 3, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 6,
        })
        local okc = pcall(function() path:ComputeAsync(myHrp.Position, g) end)
        if okc and path.Status == Enum.PathStatus.Success then
            for _, wp in ipairs(path:GetWaypoints()) do
                if not alive or not S.autoSendMain or TRD.state ~= nil then return false end
                if wp.Action == Enum.PathWaypointAction.Jump then hum.Jump = true end
                hum:MoveTo(wp.Position)
                local tw = os.clock()
                while os.clock() - tw < 2 do
                    if not alive or not S.autoSendMain or TRD.state ~= nil then return false end
                    if (myHrp.Position - wp.Position).Magnitude < 4 then break end
                    local gg = goalPos()
                    if gg and (myHrp.Position - gg).Magnitude <= reachDist then return true end
                    task.wait(0.08)
                end
            end
        else
            hum:MoveTo(g)
            task.wait(0.4)
        end
    end
    local myHrp = AC.hrp()
    local g = goalPos()
    return (myHrp and g and (myHrp.Position - g).Magnitude <= reachDist) or false
end

local function waitUntil(pred, timeout)
    local t = os.clock()
    repeat
        if pred() then return true end
        task.wait(0.2)
    until not alive or os.clock() - t > timeout
    return pred()
end

function TRD.submitMainOffer(expectedUserId)
    local st = TRD.state
    if not st or not AC.tradeRemote then return false end
    if TRD.isSelfMain or not S.autoSendMain then return false end
    if expectedUserId and st.partner ~= expectedUserId then return false end
    if not TRD.isMainUserId(st.partner) then
        pcall(function() AC.tradeRemote:FireServer("cancel") end)
        return false
    end

    local partnerId = st.partner
    local wantPts = TRD.timePoints()
    local wantChoc = TRD.chocolateHave()
    if wantPts < 1 and wantChoc < 1 then return false end

    TRD.msg = ("offer %dP + %dC"):format(wantPts, wantChoc)
    pcall(function()
        AC.tradeRemote:FireServer("offer", {
            points = wantPts,
            chocolate = wantChoc,
            pets = {},
            eggs = {},
            fruits = {},
        })
    end)

    waitUntil(function()
        local s = TRD.state
        if not s then return true end
        local m = s.mine
        return type(m) == "table" and (TRD.num(m.points) > 0 or TRD.num(m.chocolate) > 0)
    end, 6)

    st = TRD.state
    if not st then
        TRD.cooldownUntil[partnerId] = os.clock() + 8
        return false
    end
    if not TRD.isMainUserId(st.partner) then
        pcall(function() AC.tradeRemote:FireServer("cancel") end)
        return false
    end

    local m = type(st.mine) == "table" and st.mine or {}
    local ackPts, ackChoc = TRD.num(m.points), TRD.num(m.chocolate)
    if ackPts < 1 and ackChoc < 1 then
        pcall(function() AC.tradeRemote:FireServer("cancel") end)
        TRD.cooldownUntil[partnerId] = os.clock() + 10
        return false
    end

    TRD.msg = ("send %dP + %dC!"):format(ackPts, ackChoc)
    pcall(function()
        AC.tradeRemote:FireServer("ready", true, { points = ackPts, chocolate = ackChoc })
    end)

    waitUntil(function() return TRD.state == nil end, 22)
    if TRD.state and TRD.state.countdown ~= nil then
        waitUntil(function() return TRD.state == nil end, 8)
    end
    if TRD.state then
        pcall(function() AC.tradeRemote:FireServer("cancel") end)
        TRD.cooldownUntil[partnerId] = os.clock() + 12
        return false
    end

    TRD.msg = ("sent %dP+%dC OK"):format(ackPts, ackChoc)
    TRD.cooldownUntil[partnerId] = os.clock() + 4
    return true
end

if AC.tradeRemote and AC.tradeRemote:IsA("RemoteEvent") then
    TRD.conn = AC.tradeRemote.OnClientEvent:Connect(function(kind, a, _b)
        if not alive then return end
        if kind == "state" then
            if not TRD.state then TRD.openedAt = os.clock() end
            TRD.state = a
        elseif kind == "requested" then
            local allowReq = S.autoTrade or (S.autoSendMain and TRD.isMainUserId(a))
            if allowReq and not TRD.state then
                task.delay(0.2, function()
                    if alive and not TRD.state and (S.autoTrade or (S.autoSendMain and TRD.isMainUserId(a))) then
                        pcall(function() AC.tradeRemote:FireServer("answer", a, true) end)
                        TRD.msg = "accepted request"
                    end
                end)
            end
        elseif kind == "closed" then
            TRD.state = nil
        end
    end)
end

-- Incoming / Receiving trade handler (QB + Points; Main accepts bots' Points + Chocolate too)
task.spawn(function()
    while alive do
        task.wait(0.35)
        local st = TRD.state
        if not st or not AC.tradeRemote then continue end
        local partnerIsMain = TRD.isMainUserId(st.partner)

        -- If active send-to-main session is running with a whitelisted Main, let send loop manage it
        if TRD.sending and partnerIsMain then continue end

        local m = type(st.mine) == "table" and st.mine or {}
        local mineItems = #(m.pets or {}) + #(m.eggs or {}) + #(m.fruits or {})
        local minePts = TRD.num(m.points)
        local mineChoc = TRD.num(m.chocolate)

        -- STRICT GUARD: never allow giving Pcoin/Chocolate/items to any non-main player!
        if (not partnerIsMain) and (mineItems > 0 or minePts > 0 or mineChoc > 0) then
            TRD.msg = "BLOCKED non-main!"
            pcall(function() AC.tradeRemote:FireServer("cancel") end)
            task.wait(0.6)
            continue
        end
        if mineItems > 0 or minePts > 0 or mineChoc > 0 then
            continue
        end

        local t = type(st.theirs) == "table" and st.theirs or {}
        local pets = t.pets or {}
        local eggs = t.eggs or {}
        local fruits = t.fruits or {}
        local pts = TRD.num(t.points)
        local choc = TRD.num(t.chocolate)

        -- If Main requested us and hasn't offered a fruit (or readied empty), auto-send Pcoin + Chocolate to Main!
        if partnerIsMain and S.autoSendMain and not TRD.isSelfMain
            and #pets == 0 and #eggs == 0 and #fruits == 0 and pts == 0 and choc == 0
            and (TRD.timePoints() >= 1 or TRD.chocolateHave() >= 1)
            and (st.readyTheirs or (os.clock() - TRD.openedAt > 2)) then
            TRD.sending = true
            pcall(TRD.submitMainOffer, st.partner)
            TRD.sending = false
            continue
        end

        if not S.autoTrade then continue end

        -- Non-main accounts reject Chocolate; whitelisted Main accounts accept Chocolate + Points from bots
        local hasBad = (#pets > 0) or (#eggs > 0) or ((not TRD.isSelfMain) and choc > 0)
        local hasQB = false
        for _, f in ipairs(fruits) do
            if type(f) == "table" and f.Fruit == "Quantum Berry" then
                hasQB = true
            else
                hasBad = true
                break
            end
        end

        if hasBad or (pts > 0 and not S.tradePoints and not TRD.isSelfMain and not hasQB) then
            TRD.msg = "cancel (non-QB)"
            pcall(function() AC.tradeRemote:FireServer("cancel") end)
            task.wait(0.6)
            continue
        end

        local validOffer = hasQB
            or (S.tradePoints and pts > 0)
            or (TRD.isSelfMain and (pts > 0 or choc > 0))
        if validOffer then
            if not st.readyMine and st.countdown == nil then
                TRD.msg = hasQB and "acc Quantum Berry!"
                    or (choc > 0 and ("acc %dP + %dC"):format(pts, choc) or ("acc %d Pts"):format(pts))
                pcall(function() AC.tradeRemote:FireServer("ready", true, { points = 0, chocolate = 0 }) end)
            end
        else
            -- Nothing offered yet: wait patiently; if partner readies empty or >25s idle -> cancel
            if st.readyTheirs or (os.clock() - TRD.openedAt > 25) then
                TRD.msg = "cancel (empty/timeout)"
                pcall(function() AC.tradeRemote:FireServer("cancel") end)
                task.wait(0.6)
            else
                TRD.msg = "waiting offer..."
            end
        end
    end
end)

-- Outgoing Send checks & synchronous runner (invoked ONLY by the unified character scheduler so movement never collides)
function TRD.shouldSendMain()
    if not S.autoSendMain or TRD.isSelfMain or not AC.tradeRemote then return false end
    if LP:GetAttribute("TutorialStep") ~= nil then return false end
    if TRD.state or TRD.sending then return false end
    if TRD.timePoints() < 1 and TRD.chocolateHave() < 1 then return false end
    if not (AC.char() and AC.hrp() and AC.hum()) then return false end
    return TRD.findMain() ~= nil
end

function TRD.doSendMain()
    if not TRD.shouldSendMain() then return false end
    local targetMain = TRD.findMain()
    if not targetMain then return false end

    -- Clear CarriedFruit cleanly before checking okToTrade if pickupFruit left fruit in hand
    if LP:GetAttribute("CarriedFruit") ~= nil then
        if S.pickupFruit then
            AC.msg = "deposit sebelum trade"
            AC.deposit(35)
        end
        if LP:GetAttribute("CarriedFruit") ~= nil then return false end
    end
    if not TRD.okToTrade(LP) or not TRD.okToTrade(targetMain) then return false end

    TRD.sending = true
    local okSend = pcall(function()
        AC.disarmAxe()
        TRD.msg = "to main: " .. targetMain.Name

        -- If we are in the Forest while main is in Base/Lobby, MUST Travel("Base") safely first
        local mHrp = targetMain.Character and targetMain.Character:FindFirstChild("HumanoidRootPart")
        local myPos = AC.pos()
        local hx = AC.homePos()
        if mHrp and myPos and myPos.X >= hx - 5 and mHrp.Position.X < hx then
            if not AC.ensureInBase() then
                TRD.cooldownUntil[targetMain.UserId] = os.clock() + 4
                return
            end
        end

        if not TRD.walkToPlayer(targetMain, 10, 40) then
            TRD.msg = "walk main failed"
            TRD.cooldownUntil[targetMain.UserId] = os.clock() + 10
            return
        end
        if TRD.state or not TRD.isMainName(targetMain.Name) then return end
        if not (TRD.okToTrade(LP) and TRD.okToTrade(targetMain)) then return end

        TRD.msg = "req -> " .. targetMain.Name
        pcall(function() AC.tradeRemote:FireServer("request", targetMain.UserId) end)
        if not waitUntil(function() return TRD.state ~= nil end, 14) then
            TRD.msg = "main no reply"
            TRD.cooldownUntil[targetMain.UserId] = os.clock() + 15
            return
        end

        local st = TRD.state
        -- Double-check partner is strictly whitelisted Main before offering anything
        if not (st and st.partner == targetMain.UserId and TRD.isMainUserId(st.partner)) then
            pcall(function() AC.tradeRemote:FireServer("cancel") end)
            TRD.cooldownUntil[targetMain.UserId] = os.clock() + 10
            return
        end

        TRD.submitMainOffer(targetMain.UserId)
    end)
    TRD.sending = false
    if not okSend then task.wait(0.5) end
    return okSend
end

-- ===== Auto Tutorial (from chop_autotutorial.lua; runs ONLY if TutorialStep ~= nil) =====
local TUT = {
    msg = "",
    STEP_TIMEOUT = 8,
    baseCache = nil,
    trainCache = nil,
    myPlotCache = nil,
    BASE_STEPS = { Feed = true, Take = true, PlaceEgg = true, Hatch = true, PlacePet = true, Upgrade = true },
}

function TUT.step() return LP:GetAttribute("TutorialStep") end
function TUT.isNeeded() return S.autoTutorial and TUT.step() ~= nil end
function TUT.active() return S.autoTutorial and TUT.step() ~= nil and alive end

function TUT.plotOwnerOf(m)
    local a = m
    while a and a.Parent and a.Parent ~= workspace do
        a = a.Parent
        local o = a:GetAttribute("OwnerUserId")
        if o ~= nil then return o end
    end
    return nil
end

function TUT.myPlot()
    if TUT.myPlotCache and TUT.myPlotCache.Parent then return TUT.myPlotCache end
    local plots = workspace:FindFirstChild("Plots")
    for _, p in ipairs(plots and plots:GetChildren() or {}) do
        if p:GetAttribute("OwnerUserId") == LP.UserId then TUT.myPlotCache = p; return p end
    end
    return nil
end

function TUT.baseAnchor()
    if TUT.baseCache then return TUT.baseCache end
    local sum, n = Vector3.zero, 0
    local scope = TUT.myPlot() or workspace
    for _, m in ipairs(scope:GetDescendants()) do
        if m:IsA("Model") and m.Name:match("^Incubator%d") and TUT.plotOwnerOf(m) == LP.UserId then
            sum = sum + m:GetPivot().Position
            n = n + 1
        end
    end
    if n > 0 then TUT.baseCache = sum / n; return TUT.baseCache end
    return nil
end

function TUT.trainingSpot()
    if TUT.trainCache and TUT.trainCache.Parent then return TUT.trainCache.Position end
    local p = TUT.myPlot()
    if p then
        local base = p:FindFirstChild("Base")
        local tr = base and base:FindFirstChild("Training")
        local spot = tr and (tr:FindFirstChild("TrainingSpot") or tr:FindFirstChild("TrainingPad"))
        if spot and spot:IsA("BasePart") then TUT.trainCache = spot; return spot.Position end
    end
    return nil
end

function TUT.walkTo(pos, reachDist)
    reachDist = reachDist or 8
    local h, myHrp = AC.hum(), AC.hrp()
    if not (h and myHrp and pos) then return false end
    local deadline = os.clock() + 25
    while os.clock() < deadline do
        if not TUT.active() then return false end
        myHrp, h = AC.hrp(), AC.hum()
        if not (myHrp and h) then return false end
        if (myHrp.Position - pos).Magnitude <= reachDist then return true end
        local path = PathfindingService:CreatePath({ AgentRadius = 3, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 6 })
        local ok = pcall(function() path:ComputeAsync(myHrp.Position, pos) end)
        if ok and path.Status == Enum.PathStatus.Success then
            for _, wp in ipairs(path:GetWaypoints()) do
                if not TUT.active() then return false end
                if wp.Action == Enum.PathWaypointAction.Jump then h.Jump = true end
                h:MoveTo(wp.Position)
                local tw = os.clock()
                local lastPos, lastChk = myHrp.Position, os.clock()
                while os.clock() - tw < 2 do
                    if not TUT.active() then return false end
                    local hp = AC.hrp()
                    if not hp then break end
                    if (hp.Position - wp.Position).Magnitude < 4 then break end
                    if (hp.Position - pos).Magnitude <= reachDist then return true end
                    if os.clock() - lastChk > 0.4 then
                        if (hp.Position - lastPos).Magnitude < 1 then h.Jump = true end
                        lastPos, lastChk = hp.Position, os.clock()
                    end
                    task.wait(0.07)
                end
            end
        else
            h:MoveTo(pos)
            h.Jump = true
            task.wait(0.4)
        end
    end
    local hp = AC.hrp()
    return (hp and (hp.Position - pos).Magnitude <= reachDist) or false
end

function TUT.setAutoSwing(on)
    pcall(function() LP:SetAttribute("AutoSwing", on and true or nil) end)
end

function TUT.equipAxe()
    local c, h = AC.char(), AC.hum()
    if not (c and h) then return end
    local held = c:FindFirstChildOfClass("Tool")
    if held and CollectionService:HasTag(held, "EggGameAxe") then return end
    local bp = LP:FindFirstChildOfClass("Backpack")
    for _, v in ipairs((bp and bp:GetChildren()) or {}) do
        if v:IsA("Tool") and CollectionService:HasTag(v, "EggGameAxe") then
            pcall(function() h:EquipTool(v) end)
            return
        end
    end
end

function TUT.baseButton()
    local pg = LP:FindFirstChild("PlayerGui")
    local n = pg and pg:FindFirstChild("Travel")
    n = n and n:FindFirstChild("Buttons")
    n = n and n:FindFirstChild("Base")
    n = n and n:FindFirstChild("Button")
    return (n and n:IsA("GuiButton")) and n or nil
end

function TUT.pressBase()
    if AC.travelRemote then pcall(function() AC.travelRemote:FireServer("Base") end) end
    local b = TUT.baseButton()
    if not b then return AC.travelRemote ~= nil end
    if type(firesignal) == "function" then
        pcall(function() firesignal(b.MouseButton1Down) end)
        task.wait(0.05)
        pcall(function() firesignal(b.MouseButton1Up) end)
        pcall(function() firesignal(b.Activated) end)
        return true
    elseif type(getconnections) == "function" then
        for _, sig in ipairs({ "MouseButton1Down", "MouseButton1Up", "Activated" }) do
            pcall(function()
                for _, c in ipairs(getconnections(b[sig])) do if c.Fire then c:Fire() end end
            end)
        end
        return true
    end
    return false
end

function TUT.ensureAtBase(base)
    local myHrp = AC.hrp()
    if base and myHrp and (myHrp.Position - base).Magnitude <= 45 then return true end
    if TUT.pressBase() then
        local t0 = os.clock()
        repeat task.wait(0.2) until (not TUT.active()) or (base and AC.hrp() and (AC.hrp().Position - base).Magnitude <= 45) or os.clock() - t0 > 6
        return true
    end
    if base then return TUT.walkTo(base, 12) end
    return false
end

function TUT.equipFruit()
    local c, h = AC.char(), AC.hum()
    if not (c and h) then return nil end
    local held = c:FindFirstChildOfClass("Tool")
    if held and typeof(held:GetAttribute("Fruit")) == "string" then return held end
    local bp = LP:FindFirstChildOfClass("Backpack")
    for _, v in ipairs((bp and bp:GetChildren()) or {}) do
        if v:IsA("Tool") and typeof(v:GetAttribute("Fruit")) == "string" then
            pcall(function() h:EquipTool(v) end)
            task.wait(0.25)
            return v
        end
    end
    return nil
end

function TUT.equipEgg()
    local c, h = AC.char(), AC.hum()
    if not (c and h) then return nil end
    local held = c:FindFirstChildOfClass("Tool")
    if held and (held:GetAttribute("EggId") ~= nil or held:GetAttribute("EggTier") ~= nil) then return held end
    local bp = LP:FindFirstChildOfClass("Backpack")
    for _, v in ipairs((bp and bp:GetChildren()) or {}) do
        if v:IsA("Tool") and (v:GetAttribute("EggId") ~= nil or v:GetAttribute("EggTier") ~= nil) then
            pcall(function() h:EquipTool(v) end)
            return v
        end
    end
    return nil
end

function TUT.equipPet()
    local c, h = AC.char(), AC.hum()
    if not (c and h) then return nil end
    local held = c:FindFirstChildOfClass("Tool")
    if held and (held:GetAttribute("PetSpecies") ~= nil or held:GetAttribute("PetId") ~= nil) then return held end
    local bp = LP:FindFirstChildOfClass("Backpack")
    for _, v in ipairs((bp and bp:GetChildren()) or {}) do
        if v:IsA("Tool") and (v:GetAttribute("PetSpecies") ~= nil or v:GetAttribute("PetId") ~= nil) then
            pcall(function() h:EquipTool(v) end)
            return v
        end
    end
    return nil
end

function TUT.faceAndHalt(targetPos)
    local h, myHrp = AC.hum(), AC.hrp()
    if not (h and myHrp) then return end
    h:MoveTo(myHrp.Position)
    h:Move(Vector3.new(0, 0, 0), false)
    if targetPos then
        myHrp.CFrame = CFrame.lookAt(myHrp.Position, Vector3.new(targetPos.X, myHrp.Position.Y, targetPos.Z))
    end
end

function TUT.standpointNear(treePos, dist)
    local myHrp = AC.hrp()
    local from = myHrp and myHrp.Position or treePos
    local dir = Vector3.new(from.X - treePos.X, 0, from.Z - treePos.Z)
    if dir.Magnitude < 0.5 then dir = Vector3.new(0, 0, 1) end
    return Vector3.new(treePos.X, from.Y, treePos.Z) + dir.Unit * (dist or 5)
end

function TUT.penAnchor()
    local p = TUT.myPlot()
    if not p then return nil end
    local hp = AC.hrp()
    local eggsF = p:FindFirstChild("Eggs")
    if eggsF and #eggsF:GetChildren() > 0 then
        local best, bd
        for _, e in ipairs(eggsF:GetChildren()) do
            local ep = e:GetPivot().Position
            local d = hp and (Vector3.new(ep.X, 0, ep.Z) - Vector3.new(hp.Position.X, 0, hp.Position.Z)).Magnitude or 0
            if not bd or d < bd then best, bd = ep, d end
        end
        if best then return best end
    end
    local plate = p:FindFirstChild("Plate")
    if plate and plate:IsA("BasePart") then return plate.Position end
    return p:GetPivot().Position
end

local function tutHasItem(check)
    local c = AC.char()
    if c then for _, v in ipairs(c:GetChildren()) do if v:IsA("Tool") and check(v) then return true end end end
    local bp = LP:FindFirstChildOfClass("Backpack")
    for _, v in ipairs((bp and bp:GetChildren()) or {}) do if v:IsA("Tool") and check(v) then return true end end
    return false
end
local function tutIsEgg(t) return t:GetAttribute("EggId") ~= nil or t:GetAttribute("EggTier") ~= nil end
local function tutIsPet(t) return t:GetAttribute("PetSpecies") ~= nil or t:GetAttribute("PetId") ~= nil end

function TUT.placeInPen(check, equipFn)
    if not tutHasItem(check) then return true end
    for _ = 1, 5 do
        if not TUT.active() or not tutHasItem(check) then return not tutHasItem(check) end
        local item = equipFn()
        if not item then return not tutHasItem(check) end
        local anchor = TUT.penAnchor()
        if anchor then
            local hp = AC.hrp()
            local stand = anchor + Vector3.new(-6, 0, 0)
            TUT.walkTo(Vector3.new(stand.X, hp and hp.Position.Y or stand.Y, stand.Z), 7)
            TUT.faceAndHalt(anchor)
        end
        item = equipFn()
        if item then pcall(function() item:Activate() end) end
        task.wait(0.8)
    end
    return not tutHasItem(check)
end

function TUT.myTree()
    for _, t in ipairs(CollectionService:GetTagged("FruitTree")) do
        if t:GetAttribute("OnlyFor") == LP.UserId and t:GetAttribute("State") == "Standing" then
            return t
        end
    end
    return nil
end

function TUT.myGroundFruit()
    local gf = workspace:FindFirstChild("GroundFruits")
    for _, m in ipairs(gf and gf:GetChildren() or {}) do
        if m:IsA("Model") and m:GetAttribute("OnlyFor") == LP.UserId then return m end
    end
    return nil
end

function TUT.pickMyFruit()
    local fruit = TUT.myGroundFruit()
    if not fruit then return false end
    local bp
    for _, d in ipairs(fruit:GetDescendants()) do
        if d:IsA("ProximityPrompt") and d.Name == "BuyPrompt" then bp = d; break end
    end
    if not bp then return false end
    TUT.walkTo(fruit:GetPivot().Position, math.max(4, bp.MaxActivationDistance - 2))
    for _ = 1, 6 do
        if not TUT.active() or LP:GetAttribute("CarriedFruit") ~= nil then return LP:GetAttribute("CarriedFruit") ~= nil end
        if not (fruit.Parent and bp.Parent) then return true end
        pcall(function() fireproximityprompt(bp, math.max(0.1, bp.HoldDuration)) end)
        task.wait(0.4)
    end
    return LP:GetAttribute("CarriedFruit") ~= nil
end

function TUT.chopMyTree()
    local tree = TUT.myTree()
    if not tree then return false end
    local tpos = tree:GetPivot().Position
    TUT.equipAxe()
    TUT.walkTo(TUT.standpointNear(tpos, 5), 2)
    TUT.faceAndHalt(tpos)
    TUT.equipAxe()
    TUT.setAutoSwing(true)
    local t0 = os.clock()
    while TUT.active() and tree.Parent and tree:GetAttribute("State") == "Standing" and os.clock() - t0 < 16 do
        TUT.setAutoSwing(true)
        local hp = AC.hrp()
        if hp and (Vector3.new(hp.Position.X, 0, hp.Position.Z) - Vector3.new(tpos.X, 0, tpos.Z)).Magnitude > 7 then
            TUT.walkTo(TUT.standpointNear(tpos, 5), 2)
        end
        TUT.faceAndHalt(tpos)
        task.wait(0.5)
    end
    TUT.setAutoSwing(false)
    AC.disarmAxe()
    return true
end

function TUT.trainAtSpot(timeout)
    local spot = TUT.trainingSpot()
    if not spot then return false end
    local startStep = TUT.step()
    TUT.equipAxe()
    TUT.walkTo(spot, 4)
    TUT.faceAndHalt(spot)
    TUT.equipAxe()
    TUT.setAutoSwing(true)
    local t0 = os.clock()
    while TUT.active() and TUT.step() == startStep and os.clock() - t0 < (timeout or 120) do
        TUT.setAutoSwing(true)
        local hp = AC.hrp()
        if hp and (Vector3.new(hp.Position.X, 0, hp.Position.Z) - Vector3.new(spot.X, 0, spot.Z)).Magnitude > 8 then
            TUT.walkTo(spot, 4)
        end
        TUT.faceAndHalt(spot)
        task.wait(0.5)
    end
    TUT.setAutoSwing(false)
    AC.disarmAxe()
    return TUT.step() ~= startStep
end

function TUT.walkHome()
    local dest = TUT.baseAnchor()
    if not dest then
        local p = TUT.myPlot()
        local plate = p and p:FindFirstChild("Plate")
        dest = plate and plate.Position
    end
    local h = AC.hum()
    if not (dest and h) then return end
    local t0 = os.clock()
    while TUT.active() and TUT.step() == "Home" and os.clock() - t0 < 25 do
        local hp = AC.hrp()
        if not hp then break end
        local path = PathfindingService:CreatePath({ AgentRadius = 3, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 8 })
        local ok = pcall(function() path:ComputeAsync(hp.Position, dest) end)
        if ok and path.Status == Enum.PathStatus.Success then
            for _, wp in ipairs(path:GetWaypoints()) do
                if not TUT.active() or TUT.step() ~= "Home" then return end
                if wp.Action == Enum.PathWaypointAction.Jump then h.Jump = true end
                h:MoveTo(wp.Position)
                local tw = os.clock()
                local lastPos, lastChk = hp.Position, os.clock()
                repeat
                    task.wait(0.1)
                    local now = AC.hrp()
                    if now and os.clock() - lastChk > 0.4 then
                        if (now.Position - lastPos).Magnitude < 1 then h.Jump = true end
                        lastPos, lastChk = now.Position, os.clock()
                    end
                until (not TUT.active()) or (not AC.hrp()) or (AC.hrp().Position - wp.Position).Magnitude < 4
                    or os.clock() - tw > 1.5 or TUT.step() ~= "Home"
            end
        else
            h:MoveTo(dest)
            h.Jump = true
            task.wait(0.4)
        end
    end
end

function TUT.firePrompt(wantName, actionSub, nearPos, radius)
    radius = radius or 50
    local best, bestD
    for _, p in ipairs(workspace:GetDescendants()) do
        if p:IsA("ProximityPrompt") and (not wantName or p.Name == wantName) then
            local act = p.ActionText or ""
            if (not actionSub) or string.find(string.lower(act), string.lower(actionSub), 1, true) then
                local part = p.Parent
                local ppos = part and (part:IsA("BasePart") and part.Position
                    or (part:IsA("Attachment") and part.WorldPosition)
                    or (part.GetPivot and part:GetPivot().Position))
                if ppos and (not nearPos or (ppos - nearPos).Magnitude <= radius) then
                    local d = (AC.hrp() and (ppos - AC.hrp().Position).Magnitude) or 0
                    if not bestD or d < bestD then best, bestD = p, d end
                end
            end
        end
    end
    if not best then return false end
    local part = best.Parent
    local ppos = part:IsA("BasePart") and part.Position or (part:IsA("Attachment") and part.WorldPosition) or part:GetPivot().Position
    TUT.walkTo(ppos, math.max(4, best.MaxActivationDistance - 2))
    task.wait(0.2)
    pcall(function() fireproximityprompt(best, math.max(0.1, best.HoldDuration)) end)
    return true
end

function TUT.firePromptInMyPlot(wantName, actionSub)
    local p = TUT.myPlot()
    if not p then return false end
    local myHrp = AC.hrp()
    local best, bestD, bestPos
    for _, d in ipairs(p:GetDescendants()) do
        if d:IsA("ProximityPrompt") and d.Name == wantName and d.Enabled then
            local act = (d.ActionText or ""):lower()
            if (not actionSub) or act:find(actionSub, 1, true) then
                local part = d.Parent
                local pp = part and (part:IsA("BasePart") and part.Position
                    or (part:IsA("Attachment") and part.WorldPosition)
                    or (part:IsA("Model") and part:GetPivot().Position))
                if pp then
                    local dd = myHrp and (pp - myHrp.Position).Magnitude or 0
                    if not bestD or dd < bestD then best, bestD, bestPos = d, dd, pp end
                end
            end
        end
    end
    if not best then return false end
    TUT.walkTo(bestPos, math.max(4, best.MaxActivationDistance - 2))
    for _ = 1, 5 do
        if not TUT.active() then return false end
        pcall(function()
            if best.HoldDuration > 0 then
                fireproximityprompt(best, best.HoldDuration)
            else
                fireproximityprompt(best)
            end
        end)
        task.wait(0.45)
        if not best.Parent or not best.Enabled then return true end
    end
    return true
end

function TUT.handleStep(s, base)
    TUT.msg = tostring(s)

    if TUT.myTree() then
        TUT.chopMyTree()
        task.wait(0.6)
        TUT.pickMyFruit()
        return
    end

    if s == "Home" then
        TUT.walkHome()
        return
    end

    if LP:GetAttribute("CarriedFruit") == nil and TUT.myGroundFruit() then
        TUT.pickMyFruit()
        return
    end

    if s == "Train" then
        TUT.ensureAtBase(base)
        TUT.trainAtSpot(120)
        return
    end

    if s == "Upgrade" then
        if AC.trainUpRemote then
            pcall(function() AC.trainUpRemote:FireServer() end)
        else
            TUT.firePrompt("UpgradePrompt", nil, base, 45)
        end
        return
    end

    if TUT.BASE_STEPS[s] then TUT.ensureAtBase(base) end

    if s == "PlaceEgg" then
        TUT.placeInPen(tutIsEgg, TUT.equipEgg)
        return
    end
    if s == "PlacePet" then
        TUT.placeInPen(tutIsPet, TUT.equipPet)
        return
    end

    if s == "Feed" then
        TUT.equipFruit()
        if TUT.firePromptInMyPlot("EggPrompt", "feed") then return end
        return
    end

    if s == "Take" then
        local h = AC.hum(); if h then pcall(function() h:UnequipTools() end) end
        task.wait(0.15)
        if TUT.firePromptInMyPlot("EggPrompt", "take") then return end
        return
    end

    if s == "Hatch" then
        local h = AC.hum(); if h then pcall(function() h:UnequipTools() end) end
        task.wait(0.15)
        if TUT.firePromptInMyPlot("HatchPrompt", "hatch") then return end
        return
    end
end

function TUT.runOnce()
    local s = TUT.step()
    if s == nil or not S.autoTutorial then
        TUT.msg = ""
        return false
    end
    local base = TUT.baseAnchor()
    local tStep = os.clock()
    pcall(TUT.handleStep, s, base)
    while alive and S.autoTutorial and TUT.step() == s and os.clock() - tStep < TUT.STEP_TIMEOUT do
        task.wait(0.3)
    end
    if TUT.step() == nil then
        TUT.setAutoSwing(false)
        AC.disarmAxe()
        AC.chocoList = nil
        TUT.msg = ""
    end
    return true
end

-- ===== Server Monitor (webhook reporter for Nebula/Astral/Divine/Glitched/1000%) =====
local MON = {
    WEBHOOK = "https://discord.com/api/webhooks/1584474455311261807/mRc78eFWJxp4ho0EFdxE1DR66kClXeeDmNYJ_JsrD9DvIIIAhFBHJFq_ChldGQaa0GJh",
    STAFF_ROLE_ID = "1584689018275106816",
    TARGET_MUT = { Astral = true, Divine = true, Glitched = true, Nebula = true },
    TARGET_LIST = { "Astral", "Divine", "Glitched", "Nebula" },
    GIANT_MIN = 1000,
    STAT_FILE = "chop_monitor_stats.json",
    SCAN_PERIOD = 25,
    reported = {},
    lastClosed = false,
    sweeps = 0,
    hits = 0,
    lastRun = 0,
}

do
    if type(isfile) == "function" and type(readfile) == "function" and isfile(MON.STAT_FILE) then
        local ok, d = pcall(function() return HttpService:JSONDecode(readfile(MON.STAT_FILE)) end)
        if ok and type(d) == "table" then
            MON.sweeps = tonumber(d.sweeps) or 0
            MON.hits = tonumber(d.hits) or 0
        end
    end
end

function MON.saveStat()
    if type(writefile) == "function" then
        pcall(writefile, MON.STAT_FILE, HttpService:JSONEncode({ sweeps = MON.sweeps, hits = MON.hits }))
    end
end

function MON.hasTargetMut(mut)
    local s = tostring(mut or "")
    if MON.TARGET_MUT[s] then return true end
    for _, name in ipairs(MON.TARGET_LIST) do
        if string.find(s, name, 1, true) then return true end
    end
    return false
end

function MON.hasStaffPing(mut)
    local s = tostring(mut or "")
    return string.find(s, "Divine", 1, true) ~= nil or string.find(s, "Glitched", 1, true) ~= nil
end

function MON.isTarget(mut, giant)
    return MON.hasTargetMut(mut) or (giant or 0) >= MON.GIANT_MIN
end

function MON.stageText(zone)
    local z = tonumber(zone) or 0
    if z <= 0 then return "Stage ?" end
    local zInfo = AC.Trees and AC.Trees.Zones and AC.Trees.Zones[z]
    local zName = zInfo and zInfo.Name
    return zName and ("Stage " .. z .. " - " .. zName) or ("Stage " .. z)
end

function MON.labelOf(t)
    local main
    if MON.hasTargetMut(t.mut) then
        main = t.mut .. " " .. t.fruit
        if (t.giant or 0) >= MON.GIANT_MIN then main = main .. (" +%d%%"):format(t.giant) end
    else
        main = ("+%d%% %s"):format(t.giant or 0, t.fruit)
    end
    return main .. " (" .. MON.stageText(t.zone) .. ")"
end

local function fmtClock(sec)
    sec = math.max(0, math.ceil(sec))
    return ("%d:%02d"):format(math.floor(sec / 60), sec % 60)
end

function MON.resetStatus()
    local ti = AC.TreesInst
    if not ti then return "?" end
    local now = workspace:GetServerTimeNow()
    if ti:GetAttribute("CurtainClosed") == true then
        local o = ti:GetAttribute("CurtainOpenAt")
        return type(o) == "number" and ("sedang reset (buka " .. fmtClock(o - now) .. ")") or "sedang reset"
    end
    local nc = ti:GetAttribute("CurtainNextClose")
    return type(nc) == "number" and fmtClock(nc - now) or "?"
end

-- Retry kirim: sinyal HP bisa putus sesaat / Discord kadang menolak sementara.
-- Jeda makin panjang (2s, 5s, 10s) supaya tidak membanjiri webhook.
MON.RETRY_DELAYS = { 2, 5, 10 }

function MON.postRetry(payload)
    if AC.postWebhook(MON.WEBHOOK, payload) then return true end
    for _, d in ipairs(MON.RETRY_DELAYS) do
        task.wait(d)
        if not alive then return false end
        if AC.postWebhook(MON.WEBHOOK, payload) then return true end
    end
    return false
end

function MON.sendWebhook(targets)
    local placeId, jobId = game.PlaceId, game.JobId
    local lines = {}
    local pingStaff = false
    for _, t in ipairs(targets) do
        if MON.hasStaffPing(t.mut) then pingStaff = true end
        lines[#lines + 1] = "\xE2\x80\xA2 **" .. MON.labelOf(t) .. "**"
    end
    local tpCode = ('game:GetService("TeleportService"):TeleportToPlaceInstance(%s, "%s")'):format(tostring(placeId), tostring(jobId))
    local payload = {
        username = "Chop Monitor",
        content = pingStaff and ("<@&" .. MON.STAFF_ROLE_ID .. ">") or nil,
        embeds = { {
            title = "\xF0\x9F\x91\x80 Target muncul di server!",
            description = table.concat(lines, "\n")
                .. "\n\n**Join cepat (PC):**\n```lua\n" .. tpCode .. "\n```",
            color = pingStaff and 0xF59E0B or 0x22C55E,
            fields = {
                { name = "Pemain", value = ("%d/%d"):format(#Players:GetPlayers(), Players.MaxPlayers), inline = true },
                { name = "Reset", value = MON.resetStatus(), inline = true },
                { name = "JobId", value = "``" .. jobId .. "``", inline = false },
            },
            footer = { text = "Place " .. placeId .. " \xC2\xB7 choco + monitor" },
        } },
        allowed_mentions = pingStaff and { roles = { MON.STAFF_ROLE_ID } } or { parse = {} },
    }
    local ok = MON.postRetry(payload)

    -- Copy di HP: kode inline (``...``) tidak bisa di-tap-copy, dan kalau satu
    -- embed memuat dua blok, long-press malah menyalin seluruh pesan. Jadi versi
    -- mobile dikirim sebagai pesan TERPISAH yang isinya HANYA satu blok kode --
    -- tap/long-press = copy kode teleport saja, tanpa embel-embel. Dikirim
    -- setelah pesan utama (bukan task.spawn) supaya urutannya tidak kebalik.
    -- Hanya kalau pesan utama sudah terkirim; kalau gagal, coba sekali lagi.
    if ok then
        local mobile = {
            username = "Chop Monitor",
            content = "```lua\n" .. tpCode .. "\n```",
            allowed_mentions = { parse = {} },
        }
        if not AC.postWebhook(MON.WEBHOOK, mobile) and alive then
            task.wait(2)
            AC.postWebhook(MON.WEBHOOK, mobile)
        end
    end
    return ok
end

-- Relay ringkas ke frame: daftar server yang lagi ada target (dipakai panel internal).
-- Dikirim TIAP sweep yang ada target (bukan cuma yang baru) supaya entri di frame tetap
-- segar; begitu target hilang / server reset, entri kedaluwarsa sendiri (TTL di frame).
-- Pakai AC.postWebhook (poster JSON generik) -- gagal kirim diabaikan, tak ganggu webhook.
MON.RELAY = "https://frame.tail7bc394.ts.net/mping?tok=e13579b8db9b405533b0a5a4232f0d75"
function MON.ping(found)
    local labels, n = {}, 0
    for _, d in pairs(found) do n = n + 1; labels[#labels + 1] = MON.labelOf(d) end
    if n == 0 then return end
    pcall(function()
        AC.postWebhook(MON.RELAY, {
            p = game.PlaceId, j = game.JobId, n = table.concat(labels, ", "),
            c = #Players:GetPlayers(), m = Players.MaxPlayers, r = MON.resetStatus(),
        })
    end)
end

function MON.onSweep(found)
    if not S.monitor then return end
    -- Jangan reset `reported` saat tirai tutup/reset. Dulu di sini ada
    -- `if closed and not MON.lastClosed then MON.reported = {} end`, akibatnya
    -- pohon target yang masih berdiri sebelum reset memicu alert KEDUA untuk
    -- server (JobId) yang sama, cuma beda status "Reset" (1:01 -> sedang reset).
    -- Satu target = satu alert per sesi script; kalau mau alert ulang di server
    -- yang sama, reload script-nya.
    MON.lastClosed = AC.curtain()

    MON.sweeps = MON.sweeps + 1
    MON.ping(found)   -- relay daftar server ke frame (selalu, biar entri tetap segar)
    local baru, baruIds = {}, {}
    for id, data in pairs(found) do
        -- Dedup di-key per (tree + mutasi + size), BUKAN tree-id saja. Akun monitor AFK
        -- diam di satu server (tak hop/reload) -> `reported` tak pernah bersih. Tiap tree
        -- re-roll mutasi ~300 dtk dengan id sama; kalau key cuma tree-id, rare BARU di
        -- tree yang pernah dilapor ikut terbungkam selamanya -> alert mengering jadi ~0
        -- semalaman. Signature: fruit rare yang SAMA tetap satu alert (tak dobel saat
        -- status tirai berganti), tapi re-roll jadi rare BERBEDA = alert lagi.
        local sig = tostring(data.mut) .. "|" .. tostring(data.giant or 0)
        if MON.reported[id] ~= sig then
            MON.reported[id] = sig
            baru[#baru + 1] = data
            baruIds[#baruIds + 1] = id
        end
    end
    if #baru > 0 then
        MON.hits = MON.hits + 1
        task.spawn(function()
            local ok = MON.sendWebhook(baru)
            if not ok then
                -- Gagal kirim setelah semua retry (mis. sinyal mati total): lepas
                -- tanda reported supaya sweep berikutnya mencoba kirim lagi.
                for _, id in ipairs(baruIds) do MON.reported[id] = nil end
            end
        end)
    end
    MON.saveStat()
end

-- ===== Monitor EVENT-DRIVEN (lapor target SEKETIKA, tak nunggu sweep) =====
-- KENAPA: sweep baca pohon tiap ~10 dtk; target sering ketebang < 10 dtk (chat "appeared ->
-- took" beruntun) jadi jendela Standing-nya lewat di antara sweep -> alert mengering walau
-- akun monitor jelas ADA di server itu (sudah pernah lapor). Listener GetAttributeChangedSignal
-- menembak DETIK pohon jadi target. BONUS DEDUP: reported[id] tak pernah bersih seumur sesi, jadi
-- pohon yg pernah dilapor lalu MUNCUL target lagi (mutasi sama) di-diamkan. checkTree melepas tanda
-- saat pohon KELUAR status target (Felled / bukan target) -> kemunculan berikutnya dilapor lagi.
-- Dedup dibagi dgn sweep (MON.reported) -> event & sweep tak pernah dobel kirim satu target.
MON.pending = {}
MON.flushScheduled = false
MON.EVENT_DEBOUNCE = 1.2   -- kumpulkan burst reset jadi satu webhook (hindari spam + rate limit Discord)
MON.hooked = setmetatable({}, { __mode = "k" })  -- pohon yg sudah dipasangi listener (weak: ikut GC saat stream-out)
MON.evtHits = 0

function MON.flushPending()
    MON.flushScheduled = false
    if not (S.monitor and S.monEvent) then MON.pending = {} return end
    local baru, baruIds, found = {}, {}, {}
    for id, data in pairs(MON.pending) do
        found[id] = data
        local sig = tostring(data.mut) .. "|" .. tostring(data.giant or 0)
        if MON.reported[id] ~= sig then
            MON.reported[id] = sig
            baru[#baru + 1] = data
            baruIds[#baruIds + 1] = id
        end
    end
    MON.pending = {}
    if next(found) then pcall(MON.ping, found) end   -- relay daftar server ke frame juga (biar entri segar)
    if #baru > 0 then
        MON.hits = MON.hits + 1
        MON.evtHits = MON.evtHits + 1
        print(("[MON-EVENT] lapor %d target (event-driven)"):format(#baru))
        task.spawn(function()
            local ok = MON.sendWebhook(baru)
            if not ok then for _, id in ipairs(baruIds) do MON.reported[id] = nil end end
        end)
        MON.saveStat()
    end
end

function MON.queue(id, data)
    MON.pending[id] = data
    if not MON.flushScheduled then
        MON.flushScheduled = true
        task.delay(MON.EVENT_DEBOUNCE, MON.flushPending)
    end
end

function MON.checkTree(tree)
    if not (S.monitor and S.monEvent) then return end
    local id = tostring(tree:GetAttribute("TreeId") or tree:GetDebugId())
    local mut = tostring(tree:GetAttribute("Mutation"))
    local giant = tonumber(tree:GetAttribute("Giant")) or 0
    if MON.isTarget(mut, giant) then
        -- Masih target (mutasi/giant target). Lapor HANYA saat siap dipanen: Standing + ada
        -- HangingFruit. Saat DITEBANG (Felled, HangingFruit lepas) mutasi TETAP target -> JANGAN
        -- bersihkan dedup, biar pohon yg sama tumbuh lagi (mutasi sama) TAK dilapor ulang
        -- (user: "nebang, pas drop malah muncul lagi"). Dedup lepas hanya saat re-roll asli (di
        -- cabang elseif), bukan karena ditebang.
        if tree:GetAttribute("State") == "Standing" and tree:FindFirstChild("HangingFruit") then
            MON.queue(id, {
                fruit = tostring(tree:GetAttribute("Fruit")),
                mut = mut, giant = giant,
                zone = tonumber(tree:GetAttribute("Zone")) or 0,
            })
        end
    elseif MON.reported[id] ~= nil then
        -- mutasi/giant BERUBAH jadi non-target (re-roll asli) -> lepas tanda biar kemunculan
        -- target berikutnya (re-roll balik ke target) di pohon ini dilapor lagi.
        MON.reported[id] = nil
    end
end

function MON.hookTree(tree)
    if MON.hooked[tree] then return end
    MON.hooked[tree] = true
    local function cb() task.spawn(function() pcall(MON.checkTree, tree) end) end
    pcall(function() tree:GetAttributeChangedSignal("Mutation"):Connect(cb) end)
    pcall(function() tree:GetAttributeChangedSignal("State"):Connect(cb) end)
    pcall(function() tree:GetAttributeChangedSignal("Giant"):Connect(cb) end)
    pcall(function() tree.ChildAdded:Connect(function(c) if c.Name == "HangingFruit" then cb() end end) end)
    cb()   -- cek awal: tangkap target yang SUDAH berdiri saat pohon pertama kelihatan / stream-in
end

function MON.startEvents()
    if MON.eventsStarted then return end
    MON.eventsStarted = true
    for _, t in ipairs(CollectionService:GetTagged("FruitTree")) do MON.hookTree(t) end
    CollectionService:GetInstanceAddedSignal("FruitTree"):Connect(MON.hookTree)
end

-- ===== Cache & Stream Scanner (Chocolate ONLY + optional Monitor capture) =====
local cache = {}

local function readStreamed(monFound)
    for _, tree in ipairs(CollectionService:GetTagged("FruitTree")) do
        local id = tostring(tree:GetAttribute("TreeId") or tree:GetDebugId())
        local hf = tree:FindFirstChild("HangingFruit")
        if tree:GetAttribute("State") == "Standing" and hf then
            local fruit = tostring(tree:GetAttribute("Fruit"))
            local mut = tostring(tree:GetAttribute("Mutation"))
            local giant = tonumber(tree:GetAttribute("Giant")) or 0
            local zone = tonumber(tree:GetAttribute("Zone")) or 0
            if monFound and MON.isTarget(mut, giant) then
                monFound[id] = { fruit = fruit, mut = mut, giant = giant, zone = zone }
            end
            if isChocoMut(mut) then
                local ok, piv = pcall(function() return hf:GetPivot().Position end)
                if not ok then ok, piv = pcall(function() return tree:GetPivot().Position end) end
                if ok and piv then
                    cache[id] = {
                        pos = piv,
                        fruit = fruit,
                        mutation = mut,
                        giant = giant,
                        zone = zone,
                        t = os.clock(),
                    }
                end
            else
                cache[id] = nil
            end
        else
            cache[id] = nil
        end
    end
end

local function forceStream(pos, settle)
    task.spawn(function() pcall(function() LP:RequestStreamAroundAsync(pos, 2) end) end)
    task.wait(settle)
end

local function scanOnce()
    local monFound = S.monitor and {} or nil
    readStreamed(monFound)
    if S.deepScan then
        for _, x in ipairs(SCAN_X) do
            if not alive or not S.espOn then return end
            forceStream(Vector3.new(x, 5, 0), 0.35)
            readStreamed(monFound)
        end
        if monFound and S.monitor then
            MON.lastRun = os.clock()
            MON.onSweep(monFound)
        end
    end
    local now = os.clock()
    for id, e in pairs(cache) do
        if now - e.t > 20 then cache[id] = nil end
    end
end

function MON.standaloneSweep()
    local found = {}
    local function readMon()
        for _, t in ipairs(CollectionService:GetTagged("FruitTree")) do
            if t:GetAttribute("State") == "Standing" and t:FindFirstChild("HangingFruit") then
                local mut = tostring(t:GetAttribute("Mutation"))
                local giant = tonumber(t:GetAttribute("Giant")) or 0
                if MON.isTarget(mut, giant) then
                    local id = tostring(t:GetAttribute("TreeId") or t:GetDebugId())
                    found[id] = {
                        fruit = tostring(t:GetAttribute("Fruit")),
                        mut = mut,
                        giant = giant,
                        zone = tonumber(t:GetAttribute("Zone")) or 0,
                    }
                end
            end
        end
    end
    readMon()
    for _, x in ipairs(SCAN_X) do
        if not alive or not S.monitor then return end
        forceStream(Vector3.new(x, 5, 0), 0.35)
        readMon()
    end
    MON.lastRun = os.clock()
    MON.onSweep(found)
end

-- Clean up any previous instance if re-executed
do
    local cg = game:GetService("CoreGui")
    local roots = { cg }
    if gethui then table.insert(roots, gethui()) end
    for _, r in ipairs(roots) do
        local old1 = r:FindFirstChild("MozeChocoESPMarkers")
        if old1 then old1:Destroy() end
        local old2 = r:FindFirstChild("MozeChocoESPUI")
        if old2 then old2:Destroy() end
    end
end

-- ===== ESP Markers (screen-space, anti-overlap) =====
local markerGui = Instance.new("ScreenGui")
markerGui.Name = "MozeChocoESPMarkers"
markerGui.ResetOnSpawn = false
markerGui.IgnoreGuiInset = true
markerGui.DisplayOrder = 10
markerGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
pcall(function()
    if typeof(syn) == "table" and syn.protect_gui then syn.protect_gui(markerGui) end
    markerGui.Parent = (gethui and gethui()) or game:GetService("CoreGui")
end)
if not markerGui.Parent then markerGui.Parent = game:GetService("CoreGui") end

-- Monitor event-driven: pasang listener per pohon -> target dilapor SEKETIKA (tak nunggu sweep).
if S.monEvent then task.spawn(MON.startEvents) end

task.spawn(function()
    while alive and markerGui.Parent do
        if S.espOn then
            pcall(scanOnce)
        elseif S.monitor and os.clock() - MON.lastRun >= MON.SCAN_PERIOD then
            pcall(MON.standaloneSweep)
        end
        if S.espOn and not S.deepScan and S.monitor and os.clock() - MON.lastRun >= MON.SCAN_PERIOD then
            pcall(MON.standaloneSweep)
        end
        task.wait(S.espOn and SCAN_INTERVAL or 1)
    end
end)

local LABEL_H = 22
local LABEL_GAP = 3
local markers = {}

local function colorText(e)
    local txt = e.mutation .. " " .. e.fruit
    if e.giant > 0 then txt = txt .. (" +%d%%"):format(e.giant) end
    return CHOCO_COLOR, "[" .. txt .. "]"
end

local function makeMarker()
    local frame = Instance.new("Frame")
    frame.AnchorPoint = Vector2.new(0.5, 0.5)
    frame.Size = UDim2.fromOffset(140, LABEL_H)
    frame.BackgroundColor3 = Color3.fromRGB(16, 12, 10)
    frame.BackgroundTransparency = 0.3
    frame.BorderSizePixel = 0
    frame.Visible = false
    frame.Parent = markerGui
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 5)
    corner.Parent = frame
    local stroke = Instance.new("UIStroke")
    stroke.Color = Color3.fromRGB(0, 0, 0)
    stroke.Thickness = 1
    stroke.Transparency = 0.5
    stroke.Parent = frame
    local lbl = Instance.new("TextLabel")
    lbl.BackgroundTransparency = 1
    lbl.Size = UDim2.new(1, -8, 1, 0)
    lbl.Position = UDim2.fromOffset(4, 0)
    lbl.Font = Enum.Font.GothamBold
    lbl.TextSize = 14
    lbl.TextStrokeTransparency = 0.4
    lbl.TextXAlignment = Enum.TextXAlignment.Center
    lbl.Parent = frame
    return { frame = frame, lbl = lbl, w = 140, lastLabel = nil }
end

local function fitWidth(m, labelText)
    if labelText == m.lastLabel then return end
    m.lastLabel = labelText
    local ok, sz = pcall(function()
        return TextService:GetTextSize(labelText .. "   00000m", 14, Enum.Font.GothamBold, Vector2.new(6000, LABEL_H))
    end)
    m.w = math.clamp((ok and sz and sz.X or 300) + 16, 120, 540)
    m.frame.Size = UDim2.fromOffset(m.w, LABEL_H)
end

local function rectsOverlap(ax, ay, aw, ah, bx, by, bw, bh)
    return ax < bx + bw and bx < ax + aw and ay < by + bh and by < ay + ah
end

local markerConn
markerConn = RunService.RenderStepped:Connect(function()
    if not alive or not markerGui.Parent then
        alive = false
        markerConn:Disconnect()
        return
    end
    if not S.espOn then
        for id, m in pairs(markers) do m.frame:Destroy(); markers[id] = nil end
        return
    end
    for id, m in pairs(markers) do
        if not cache[id] then m.frame:Destroy(); markers[id] = nil end
    end
    local cam = workspace.CurrentCamera
    if not cam then return end
    local char = LP.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local origin = (hrp and hrp.Position) or cam.CFrame.Position

    local cand = {}
    for id, e in pairs(cache) do
        local vis = false
        local vp, onScreen = cam:WorldToViewportPoint(e.pos)
        if vp.Z > 0 and onScreen then
            cand[#cand + 1] = { id = id, e = e, x = vp.X, y = vp.Y, dist = (e.pos - origin).Magnitude }
            vis = true
        end
        if not vis and markers[id] then markers[id].frame.Visible = false end
    end

    table.sort(cand, function(a, b) return a.dist < b.dist end)

    local placed = {}
    for _, c in ipairs(cand) do
        local m = markers[c.id]
        if not m then m = makeMarker(); markers[c.id] = m end
        local color, text = colorText(c.e)
        m.lbl.TextColor3 = color
        fitWidth(m, text)
        m.lbl.Text = text .. "   " .. math.floor(c.dist) .. "m"

        local left, top = c.x - m.w / 2, c.y - LABEL_H / 2
        local guard = 0
        while guard < 60 do
            local hit = false
            for _, p in ipairs(placed) do
                if rectsOverlap(left, top, m.w, LABEL_H, p.x, p.y, p.w, p.h) then hit = true; break end
            end
            if not hit then break end
            top = top + (LABEL_H + LABEL_GAP)
            guard = guard + 1
        end
        placed[#placed + 1] = { x = left, y = top, w = m.w, h = LABEL_H }
        m.frame.Position = UDim2.fromOffset(left + m.w / 2, top + LABEL_H / 2)
        m.frame.Visible = true
    end
end)

-- ===== GUI =====
local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

local gui = Instance.new("ScreenGui")
gui.Name = "MozeChocoESPUI"
gui.ResetOnSpawn = false
gui.DisplayOrder = 25
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
pcall(function()
    if typeof(syn) == "table" and syn.protect_gui then syn.protect_gui(gui) end
    gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")
end)
if not gui.Parent then gui.Parent = game:GetService("CoreGui") end

local PANEL_H = 508
local main = mk("Frame", {
    Size = UDim2.fromOffset(240, PANEL_H),
    Position = UDim2.new(0, 20, 0, 20),
    BackgroundColor3 = Color3.fromRGB(26, 22, 20),
    BorderSizePixel = 0,
    Active = true,
}, gui)
mk("UICorner", { CornerRadius = UDim.new(0, 10) }, main)
mk("UIStroke", { Color = Color3.fromRGB(130, 88, 56), Thickness = 1.5 }, main)
main.ClipsDescendants = true

local UI = { full = UDim2.fromOffset(240, PANEL_H), collapsed = false }
UI.scale = mk("UIScale", { Scale = 1 }, main)
UI.applyScale = function()
    local cam = workspace.CurrentCamera
    local vp = (cam and cam.ViewportSize) or Vector2.new(1280, 720)
    local s = math.min(1, (vp.Y - 40) / PANEL_H, (vp.X * 0.45) / 240)
    UI.scale.Scale = math.clamp(s, 0.4, 1)
end
UI.toggleMin = function()
    UI.collapsed = not UI.collapsed
    main.Size = UI.collapsed and UDim2.fromOffset(240, 30) or UI.full
    if UI.minBtn then UI.minBtn.Text = UI.collapsed and "+" or "\xE2\x80\x93" end
end
local vpConn
UI.hook = function()
    if vpConn then vpConn:Disconnect(); vpConn = nil end
    local c = workspace.CurrentCamera
    if c then vpConn = c:GetPropertyChangedSignal("ViewportSize"):Connect(UI.applyScale) end
end
UI.hook()
local camConn = workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function() UI.hook(); UI.applyScale() end)
UI.applyScale()

local bar = mk("Frame", {
    Size = UDim2.new(1, 0, 0, 30),
    BackgroundColor3 = Color3.fromRGB(54, 38, 28),
    BorderSizePixel = 0,
}, main)
mk("UICorner", { CornerRadius = UDim.new(0, 10) }, bar)
mk("TextLabel", {
    Size = UDim2.new(1, -64, 1, 0),
    Position = UDim2.fromOffset(10, 0),
    BackgroundTransparency = 1,
    Text = "Choco Farm",
    TextColor3 = Color3.fromRGB(245, 232, 220),
    Font = Enum.Font.GothamBold,
    TextSize = 14,
    TextXAlignment = Enum.TextXAlignment.Left,
}, bar)
local btnClose = mk("TextButton", {
    Size = UDim2.fromOffset(26, 26),
    Position = UDim2.new(1, -28, 0, 2),
    BackgroundColor3 = Color3.fromRGB(170, 60, 70),
    Text = "X",
    TextColor3 = Color3.fromRGB(255, 255, 255),
    Font = Enum.Font.GothamBold,
    TextSize = 13,
}, bar)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, btnClose)
UI.minBtn = mk("TextButton", {
    Size = UDim2.fromOffset(26, 26),
    Position = UDim2.new(1, -56, 0, 2),
    BackgroundColor3 = Color3.fromRGB(90, 68, 52),
    Text = "\xE2\x80\x93",
    TextColor3 = Color3.fromRGB(255, 255, 255),
    Font = Enum.Font.GothamBold,
    TextSize = 16,
}, bar)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, UI.minBtn)
UI.minBtn.MouseButton1Click:Connect(UI.toggleMin)

local function rowBtn(y)
    local b = mk("TextButton", {
        Size = UDim2.new(1, -20, 0, 25),
        Position = UDim2.fromOffset(10, y),
        BackgroundColor3 = Color3.fromRGB(58, 48, 42),
        Text = "",
        TextColor3 = Color3.fromRGB(245, 240, 235),
        Font = Enum.Font.GothamMedium,
        TextSize = 12,
    }, main)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
    return b
end

local bESP = rowBtn(36)
local bDeep = rowBtn(65)

mk("TextLabel", {
    Size = UDim2.new(1, -20, 0, 15), Position = UDim2.fromOffset(10, 94),
    BackgroundTransparency = 1, Text = "— Auto Choco —",
    TextColor3 = Color3.fromRGB(215, 165, 120), Font = Enum.Font.GothamBold, TextSize = 11,
}, main)

AC.bChoco = rowBtn(111)
AC.bPickup = rowBtn(140)
AC.bAnti = rowBtn(169)
AC.bRisk = rowBtn(198)

mk("TextLabel", {
    Size = UDim2.new(1, -20, 0, 15), Position = UDim2.fromOffset(10, 227),
    BackgroundTransparency = 1, Text = "— Auto Buy / Utils —",
    TextColor3 = Color3.fromRGB(215, 165, 120), Font = Enum.Font.GothamBold, TextSize = 11,
}, main)

AC.bTrails = rowBtn(244)
AC.bMounts = rowBtn(273)
AC.bTrainUp = rowBtn(302)
AC.bTutorial = rowBtn(331)
AC.bFps = rowBtn(360)
AC.bAntiAfk = rowBtn(389)
AC.bNoclip = rowBtn(418)

local status = mk("TextLabel", {
    Size = UDim2.new(1, -20, 0, 52),
    Position = UDim2.fromOffset(10, 448),
    BackgroundColor3 = Color3.fromRGB(16, 14, 12),
    BorderSizePixel = 0,
    Text = "",
    TextColor3 = Color3.fromRGB(220, 200, 185),
    Font = Enum.Font.Code,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
    TextWrapped = true,
}, main)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, status)
mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingTop = UDim.new(0, 3) }, status)

local function tcolor(on) return on and Color3.fromRGB(130, 82, 48) or Color3.fromRGB(58, 48, 42) end

local function refresh()
    bESP.Text = "ESP (Choco): " .. (S.espOn and "ON" or "OFF")
    bESP.BackgroundColor3 = S.espOn and Color3.fromRGB(130, 82, 48) or Color3.fromRGB(120, 56, 56)
    bDeep.Text = "Deep Scan (far): " .. (S.deepScan and "ON" or "OFF")
    bDeep.BackgroundColor3 = tcolor(S.deepScan)

    AC.bChoco.Text = "Auto Chop Choco: " .. (S.autoChoco and "ON" or "OFF")
    AC.bChoco.BackgroundColor3 = S.autoChoco and Color3.fromRGB(64, 126, 72) or Color3.fromRGB(58, 48, 42)
    AC.bPickup.Text = "Pickup & Deposit: " .. (S.pickupFruit and "ON" or "OFF")
    AC.bPickup.BackgroundColor3 = tcolor(S.pickupFruit)
    AC.bAnti.Text = "Anti-hit (swerve): " .. (S.antiHit and "ON" or "OFF")
    AC.bAnti.BackgroundColor3 = tcolor(S.antiHit)
    AC.bRisk.Text = "Risk (phase walls): " .. (S.risk and "ON" or "OFF")
    AC.bRisk.BackgroundColor3 = S.risk and Color3.fromRGB(175, 55, 55) or Color3.fromRGB(72, 44, 44)

    AC.bTrails.Text = "Auto Buy Trails: " .. (S.autoTrails and "ON" or "OFF")
    AC.bTrails.BackgroundColor3 = tcolor(S.autoTrails)
    AC.bMounts.Text = "Auto Buy Mounts: " .. (S.autoMounts and "ON" or "OFF")
    AC.bMounts.BackgroundColor3 = tcolor(S.autoMounts)
    AC.bTrainUp.Text = "Auto Up Training: " .. (S.autoTrainUp and "ON" or "OFF")
    AC.bTrainUp.BackgroundColor3 = tcolor(S.autoTrainUp)
    AC.bTutorial.Text = "Auto Tutorial: " .. (S.autoTutorial and "ON" or "OFF")
    AC.bTutorial.BackgroundColor3 = tcolor(S.autoTutorial)
    AC.bFps.Text = "FPS Boost: " .. (S.fpsBoost and "ON" or "OFF")
    AC.bFps.BackgroundColor3 = tcolor(S.fpsBoost)
    AC.bAntiAfk.Text = "Anti-AFK (safe): " .. (S.antiAfk and "ON" or "OFF")
    AC.bAntiAfk.BackgroundColor3 = tcolor(S.antiAfk)
    AC.bNoclip.Text = "Noclip (tembus): " .. (S.noclip and "ON" or "OFF")
    AC.bNoclip.BackgroundColor3 = S.noclip and Color3.fromRGB(175, 55, 55) or Color3.fromRGB(72, 44, 44)

    local nc = 0
    for _ in pairs(cache) do nc = nc + 1 end
    local chocAttr = LP:GetAttribute("Chocolate") or 0
    local tlvl = LP:GetAttribute("TrainingLevel") or 1
    local line2 = (AVOID and AVOID.msg ~= "" and AVOID.msg)
        or (TUT.isNeeded() and ("Tutorial: " .. (TUT.msg ~= "" and TUT.msg or tostring(TUT.step()))))
        or (TRD.busy() and ("Trade: " .. (TRD.msg ~= "" and TRD.msg or "busy")))
        or (AC.msg ~= "" and ("Auto: " .. AC.msg))
        or (TRD.msg ~= "" and ("Trade: " .. TRD.msg))
        or (AC.shopMsg ~= "" and AC.shopMsg)
        or "Standby. Interact manually too!"
    status.Text = ("Choco: %d (%s) | Mon: %d/%d\nTrain Lv%s | %s"):format(nc, tostring(chocAttr), MON.sweeps, MON.hits, tostring(tlvl), line2)
end

bESP.MouseButton1Click:Connect(function() S.espOn = not S.espOn; saveCfg(); refresh() end)
bDeep.MouseButton1Click:Connect(function() S.deepScan = not S.deepScan; saveCfg(); refresh() end)
AC.bChoco.MouseButton1Click:Connect(function() S.autoChoco = not S.autoChoco; AC.chocoList = nil; saveCfg(); refresh() end)
AC.bPickup.MouseButton1Click:Connect(function() S.pickupFruit = not S.pickupFruit; saveCfg(); refresh() end)
AC.bAnti.MouseButton1Click:Connect(function() S.antiHit = not S.antiHit; saveCfg(); refresh() end)
AC.bRisk.MouseButton1Click:Connect(function() S.risk = not S.risk; saveCfg(); refresh() end)
AC.bTrails.MouseButton1Click:Connect(function() S.autoTrails = not S.autoTrails; saveCfg(); refresh() end)
AC.bMounts.MouseButton1Click:Connect(function() S.autoMounts = not S.autoMounts; saveCfg(); refresh() end)
AC.bTrainUp.MouseButton1Click:Connect(function() S.autoTrainUp = not S.autoTrainUp; saveCfg(); refresh() end)
AC.bTutorial.MouseButton1Click:Connect(function()
    S.autoTutorial = not S.autoTutorial
    if not S.autoTutorial then TUT.setAutoSwing(false); AC.disarmAxe(); TUT.msg = "" end
    saveCfg()
    refresh()
end)
AC.bFps.MouseButton1Click:Connect(function()
    S.fpsBoost = not S.fpsBoost
    FPS.apply(S.fpsBoost)
    saveCfg()
    refresh()
end)
AC.bAntiAfk.MouseButton1Click:Connect(function() S.antiAfk = not S.antiAfk; saveCfg(); refresh() end)
AC.bNoclip.MouseButton1Click:Connect(function() S.noclip = not S.noclip; saveCfg(); refresh() end)

-- drag
local dragging, dragStart, startPos
bar.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
        dragging, dragStart, startPos = true, i.Position, main.Position
        i.Changed:Connect(function()
            if i.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end)
local uisConn = UIS.InputChanged:Connect(function(i)
    if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
        local d = i.Position - dragStart
        main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
    end
end)

btnClose.MouseButton1Click:Connect(function()
    alive = false
    S.espOn = false
    S.autoChoco = false
    S.autoTutorial = false
    S.risk = false
    TUT.setAutoSwing(false)
    AC.disarmAxe()
    FPS.apply(false)
    if markerConn then markerConn:Disconnect() end
    if idledConn then idledConn:Disconnect() end
    if uisConn then uisConn:Disconnect() end
    if vpConn then vpConn:Disconnect() end
    if camConn then camConn:Disconnect() end
    if TRD.conn then TRD.conn:Disconnect() end
    if AVOID and AVOID.failConn then AVOID.failConn:Disconnect() end
    if AVOID and AVOID.joinConn then AVOID.joinConn:Disconnect() end
    markerGui:Destroy()
    gui:Destroy()
end)

task.spawn(function()
    while alive and gui.Parent do refresh(); task.wait(1) end
end)

-- Apply FPS boost on startup if enabled
if S.fpsBoost then task.spawn(function() FPS.apply(true) end) end

-- Background auto-buy watcher (attribute-only, never moves character; paused during Tutorial & Trade)
task.spawn(function()
    while alive and gui.Parent do
        if not TUT.isNeeded() and not TRD.busy() then
            pcall(AC.stepTrainUpgrade)
            pcall(AC.stepTrails)
            pcall(AC.stepMounts)
        end
        task.wait(3)
    end
end)

refresh()
print("[ChocoFarm] ready. Choco ESP, Auto Chop, Auto Buy Trails/Mounts/Training, FPS Boost & Anti-AFK loaded.")

-- ===================== AUTO CHOP CHOCO (driver) =====================
function AC.char() return LP.Character end
function AC.hrp() local c = AC.char() return c and c:FindFirstChild("HumanoidRootPart") end
function AC.hum() local c = AC.char() return c and c:FindFirstChildOfClass("Humanoid") end
function AC.pos() local p = AC.hrp() return p and p.Position end

function AC.maxZone()
    if not AC.Trees then return 1 end
    local f = LP:GetAttribute("Force") or 0
    local mz = 1
    for i = 1, #AC.Trees.Zones do
        local rf = AC.Trees.recommendedForce(i)
        if type(rf) == "number" and f >= rf then mz = i end
    end
    return mz
end

function AC.homePos()
    local lb = workspace:FindFirstChild("Lobby")
    local fc = lb and lb:FindFirstChild("ForestCurtain")
    if fc then
        local pv = fc:GetPivot().Position
        return pv.X, pv.Z
    end
    return 91, 0
end

function AC.equipAxe()
    local c = AC.char() local h = AC.hum() if not (c and h) then return nil end
    local held = c:FindFirstChildOfClass("Tool")
    if held and CollectionService:HasTag(held, "EggGameAxe") then return held end
    local bp = LP:FindFirstChild("Backpack")
    local axe
    if bp then
        for _, t in ipairs(bp:GetChildren()) do
            if t:IsA("Tool") and CollectionService:HasTag(t, "EggGameAxe") then axe = t break end
        end
    end
    if axe then pcall(function() h:EquipTool(axe) end) task.wait(0.15) return axe end
    return nil
end

function AC.nearestThreat()
    local p = AC.hrp() if not p then return nil end
    local me = p.Position local best, bd
    for _, pl in ipairs(Players:GetPlayers()) do
        if pl ~= LP and pl.Character then
            local oh = pl.Character:FindFirstChild("HumanoidRootPart")
            if oh then
                local d = (oh.Position - me).Magnitude
                if d < 26 and (not bd or d < bd) then best, bd = oh, d end
            end
        end
    end
    return best
end

function AC.dodge(aim)
    if not S.antiHit then return aim end
    local p = AC.hrp() if not p then return aim end
    local me = p.Position
    local th = AC.nearestThreat() if not th then return aim end
    local fwd = Vector3.new(aim.X - me.X, 0, aim.Z - me.Z)
    if fwd.Magnitude < 0.1 then return aim end
    fwd = fwd.Unit
    local toT = Vector3.new(th.Position.X - me.X, 0, th.Position.Z - me.Z)
    local td = toT.Magnitude
    if td < 0.1 or toT:Dot(fwd) <= 0 then return aim end
    local perp = Vector3.new(-fwd.Z, 0, fwd.X)
    if os.clock() > (AC.dodgeSideT or 0) then
        AC.dodgeSide = (toT:Dot(perp) > 0) and -1 or 1
        AC.dodgeSideT = os.clock() + 0.6
    end
    local prox = math.clamp((26 - td) / 26, 0, 1)
    local off = 12 * prox * (AC.dodgeSide or 1)
    return Vector3.new(aim.X + perp.X * off, aim.Y, aim.Z + perp.Z * off)
end

function AC.disarmAxe()
    pcall(function() LP:SetAttribute("AutoSwing", nil) end)
    local c = AC.char()
    local held = c and c:FindFirstChildOfClass("Tool")
    if held and CollectionService:HasTag(held, "EggGameAxe") then
        pcall(function() held:Deactivate() end)
        if type(firesignal) == "function" then
            pcall(firesignal, held.Deactivated)
        end
        local h = AC.hum()
        if h then pcall(function() h:UnequipTools() end) end
    end
end

function AC.preempt()
    return (not alive) or (not S.autoChoco) or TUT.isNeeded() or TRD.busy() or TRD.shouldSendMain() or (AVOID and AVOID.hopping)
end

function AC.maxXForZone(mz)
    return math.min(1550, 140 + (mz or 1) * 56)
end

-- ===== Blacklist pohon yang gagal/error ditebang =====
-- Kenapa: pohon yang error/gagal pas ditebang (unreachable, prompt tak selesai, dll) akan
-- ditemukan ULANG oleh scanChoco tiap siklus lalu dicoba lagi tanpa henti -> karakter mandek
-- di pohon rusak ("diem"), dan path "kosong -> pulang + latihan" tak pernah tercapai. Dengan
-- menandai pohon itu buruk selama 25 dtk, scan melewatinya; kalau tak ada choco lain lagi,
-- chocoCycle masuk cabang kosong -> gotoTrainPad (pulang + latihan). 25 dtk cukup pendek untuk
-- dicoba lagi nanti (buah/mutasi bisa berubah, jalur bisa terbuka).
AC.badTrees = {}
function AC.markBadTree(id)
    if id then AC.badTrees[id] = os.clock() + 25 end
end
function AC.treeBad(id)
    local exp = AC.badTrees[id]
    if not exp then return false end
    if os.clock() > exp then AC.badTrees[id] = nil; return false end
    return true
end

function AC.collectLiveChoco(mz, refPos)
    local found, seen = {}, {}
    for _, tr in ipairs(CollectionService:GetTagged("FruitTree")) do
        local id = tostring(tr:GetAttribute("TreeId") or tr:GetDebugId())
        if tr:GetAttribute("State") == "Standing" and isChocoMut(tr:GetAttribute("Mutation")) and not AC.treeBad(id) then
            local z = tonumber(tr:GetAttribute("Zone")) or 0
            local hb = tr:FindFirstChild("Hitbox")
            if z <= mz and hb and hb:IsA("BasePart") and not seen[id] then
                seen[id] = true
                found[#found + 1] = { id = id, x = hb.Position.X, z = hb.Position.Z, zone = z }
            end
        else
            cache[id] = nil
        end
    end
    local now = os.clock()
    for id, e in pairs(cache) do
        if not seen[id] and not AC.treeBad(id) and e and (now - (e.t or 0)) < 18 and (e.zone or 99) <= mz and e.pos then
            seen[id] = true
            found[#found + 1] = { id = id, x = e.pos.X, z = e.pos.Z, zone = e.zone or 0 }
        end
    end
    local hx = AC.homePos()
    local myX = (refPos and refPos.X) or hx
    table.sort(found, function(a, b)
        local da = math.min(math.abs(a.x - myX), (myX > 250) and (50 + math.abs(a.x - hx)) or 9e9)
        local db = math.min(math.abs(b.x - myX), (myX > 250) and (50 + math.abs(b.x - hx)) or 9e9)
        return da < db
    end)
    return found
end

function AC.popBestChoco(list, refPos)
    if not list or #list == 0 then return nil end
    local hx = AC.homePos()
    local myX = (refPos and refPos.X) or hx
    local bestIdx, bestScore
    for i, c in ipairs(list) do
        local d = math.min(math.abs(c.x - myX), (myX > 250) and (50 + math.abs(c.x - hx)) or 9e9)
        if not bestScore or d < bestScore then
            bestIdx, bestScore = i, d
        end
    end
    return table.remove(list, bestIdx)
end

function AC.alignToRoad(hz, tol, budget, abortFn)
    local h = AC.hum() if not h then return false end
    local last = AC.pos() if not last then return false end
    local targetTol = tol or 5
    if math.abs(last.Z - hz) <= targetTol then return true end
    local t0 = os.clock()
    local stuck = 0
    while math.abs(last.Z - hz) > targetTol and os.clock() - t0 < (budget or 6) do
        if not alive or (abortFn and abortFn()) then return false end
        h:MoveTo(Vector3.new(last.X, last.Y, hz))
        task.wait(0.15)
        local p = AC.pos() if not p then return false end
        if (p - last).Magnitude < 0.7 then
            stuck = stuck + 1
            if stuck >= 3 then h.Jump = true end
        else
            stuck = 0
        end
        last = p
        if stuck >= 10 then break end
    end
    local p = AC.pos()
    return p ~= nil and math.abs(p.Z - hz) <= targetTol + 2
end

function AC.walkToChoco(targetX, targetZ, budget)
    AC.disarmAxe()
    local h = AC.hum() if not h then return false end
    local _, hz = AC.homePos()
    local tz = targetZ or hz
    local last = AC.pos()
    if not last then return false end
    local function stopWalk()
        return AC.preempt() or AC.curtain()
    end

    -- Unless target is literally right next to us (<= 18 studs), ALWAYS walk straight onto
    -- the center road (Z = hz) FIRST before turning toward another tree/zone.
    local sameLocalSpot = math.abs(targetX - last.X) <= 18 and math.abs(tz - last.Z) <= 18
    if not sameLocalSpot then
        if not AC.alignToRoad(hz, 5, 6, stopWalk) then
            -- If curtain closed or preempted, bail cleanly; otherwise keep going on road
            if stopWalk() then return false end
        end
    end

    local t0 = os.clock() last = AC.pos() local stuck = 0
    if not last then return false end
    while os.clock() - t0 < budget do
        if stopWalk() then return false end
        local dx = targetX - last.X
        local dz = tz - last.Z
        if math.abs(dx) <= 11 and math.abs(dz) <= 11 then return true end

        local aim
        if sameLocalSpot or math.abs(dx) <= 22 then
            -- Already lined up in X (or right next to target): turn straight to tree
            aim = Vector3.new(targetX, last.Y, tz)
        elseif math.abs(last.Z - hz) > 7 then
            -- Drifted off center road (e.g. from dodge): return straight to Z = hz first!
            aim = Vector3.new(last.X, last.Y, hz)
        else
            -- Travel strictly along center road Z = hz until near targetX
            local step = math.clamp(dx, -55, 55)
            aim = Vector3.new(last.X + step, last.Y, hz)
        end

        h:MoveTo((math.abs(dx) > 22 and math.abs(last.Z - hz) <= 7) and AC.dodge(aim) or aim)
        task.wait(0.14)
        local p = AC.pos() if not p then return false end
        if (p - last).Magnitude < 0.8 then
            stuck = stuck + 1
            if stuck >= 3 then h.Jump = true end
        else
            stuck = 0
        end
        last = p
        if stuck >= 7 then return false end
    end
    local p = AC.pos()
    return p ~= nil and math.abs(p.X - targetX) <= 14
end

function AC.findTreeNear(p, mz)
    local function search()
        local best, bd
        for _, tr in ipairs(CollectionService:GetTagged("FruitTree")) do
            if tr:GetAttribute("State") == "Standing" and isChocoMut(tr:GetAttribute("Mutation")) then
                local z = tonumber(tr:GetAttribute("Zone")) or 0
                local hb = tr:FindFirstChild("Hitbox")
                if z <= mz and hb and hb:IsA("BasePart") then
                    local d = (hb.Position - p).Magnitude
                    if d <= 65 and (not bd or d < bd) then best, bd = tr, d end
                end
            end
        end
        return best
    end
    local best = search()
    if best then return best end
    task.spawn(function() pcall(function() LP:RequestStreamAroundAsync(p, 2) end) end)
    task.wait(0.18)
    return search()
end

function AC.distXZ(a, part)
    local dx = a.X - part.Position.X local dz = a.Z - part.Position.Z
    return math.sqrt(dx * dx + dz * dz)
end

function AC.chopTree(tree, budget)
    local h = AC.hum() if not (h and tree) then return false end
    local hb = tree:FindFirstChild("Hitbox") if not hb then return false end
    local id = tostring(tree:GetAttribute("TreeId") or tree:GetDebugId())
    local axe = nil
    local t0 = os.clock() local last = AC.pos() local stuck = 0
    if not last then return false end
    local okChop = false
    while os.clock() - t0 < budget do
        if not alive or not S.autoChoco or TUT.isNeeded() then break end
        if tree:GetAttribute("State") ~= "Standing" then okChop = true; break end
        local p = AC.pos() if not p then break end
        if AC.distXZ(p, hb) <= AC.REACH then
            h:MoveTo(Vector3.new(hb.Position.X, p.Y, hb.Position.Z))
            axe = AC.equipAxe() or axe
            if not axe then break end
            if tree:GetAttribute("State") ~= "Standing" then okChop = true; break end
            pcall(function() axe:Activate() end)
            task.wait(0.03)
            pcall(function() axe:Deactivate() end)
            if type(firesignal) == "function" then
                pcall(firesignal, axe.Deactivated)
            end
            stuck = 0
            task.wait(0.14)
        else
            AC.disarmAxe()
            h:MoveTo(AC.dodge(Vector3.new(hb.Position.X, p.Y, hb.Position.Z)))
            if (p - last).Magnitude < 1 then stuck = stuck + 1 else stuck = 0 end
            last = p
            if stuck >= 8 then break end
            task.wait(0.08)
        end
    end
    AC.disarmAxe()
    local done = okChop or (tree:GetAttribute("State") ~= "Standing")
    if done then cache[id] = nil end
    return done
end

function AC.pickupNear(anchor, preFruit, budget)
    local h = AC.hum()
    local t0 = os.clock()
    local nextPromptAt = 0
    while os.clock() - t0 < budget do
        if not alive or not S.autoChoco then return false end
        if LP:GetAttribute("CarriedFruit") ~= nil then return true end
        local gf = workspace:FindFirstChild("GroundFruits")
        local best, bp, bd
        if gf then
            for _, m in ipairs(gf:GetChildren()) do
                if not (preFruit and preFruit[m]) then
                    local okp, mp = pcall(function() return m:GetPivot().Position end)
                    if okp then
                        local d = (mp - anchor).Magnitude
                        if d <= 40 and (not bd or d < bd) then best, bp, bd = m, mp, d end
                    end
                end
            end
        end
        if best then
            local pr = best:FindFirstChildWhichIsA("ProximityPrompt", true)
            local p = AC.pos()
            if p then
                local dx, dz = p.X - bp.X, p.Z - bp.Z
                local dist = math.sqrt(dx * dx + dz * dz)
                -- Prompt "Pick up" punya MaxActivationDistance ~10 dan HoldDuration 0.5.
                -- Dulu: baru jalan kalau >14 stud, jadi di 11-14 stud karakter diem
                -- sementara prompt (jauh) gagal terus -> fruit tak pernah terambil.
                if h and dist > 6 then
                    h:MoveTo(Vector3.new(bp.X, p.Y, bp.Z))
                end
                local reach = math.max(8, (pr and pr.MaxActivationDistance or 10) - 1)
                if pr and pr.Enabled and dist <= reach and os.clock() >= nextPromptAt then
                    -- Potassium butuh argumen hold; tanpa HoldDuration prompt 0.5 dtk
                    -- tidak pernah selesai. Spasi 0.55 dtk supaya hold tidak di-reset.
                    nextPromptAt = os.clock() + 0.55
                    local hold = math.max(0.1, pr.HoldDuration or 0)
                    pcall(function() fireproximityprompt(pr, hold) end)
                end
            end
        end
        task.wait(0.1)
    end
    return LP:GetAttribute("CarriedFruit") ~= nil
end

-- Jalan kaki keluar hutan sampai depan gerbang (X < hx-5) lewat jalan tengah.
-- Kenapa: tombol Travel disembunyikan & server menolak Travel("Base") selama karakter
-- masih di zona hutan (PvP). Dulu gotoTrainPad memanggil travel("Base") dari tengah
-- hutan, gagal diam-diam, lalu chocoCycle memindai terus di tempat yang sama (diam).
function AC.walkOutOfForest(budget)
    AC.disarmAxe()
    local h = AC.hum()
    local hx, hz = AC.homePos()
    local p = AC.pos()
    if not (h and p) then return false end
    if p.X < hx - 5 then return true end
    local function stopWalk()
        return (not alive) or (not S.autoChoco) or AC.preempt()
    end
    AC.alignToRoad(hz, 4, 7, stopWalk)
    local t0 = os.clock()
    local last = AC.pos() or p
    local stuck = 0
    while os.clock() - t0 < (budget or 75) do
        if stopWalk() then return false end
        local cur = AC.pos()
        if not cur then return false end
        if cur.X < hx - 5 then return true end
        local aim
        if math.abs(cur.Z - hz) > 6 then
            aim = Vector3.new(cur.X, cur.Y, hz)
        else
            -- Langkah besar ke -X, berhenti tepat di depan gerbang (hx-6).
            aim = Vector3.new(math.max(hx - 6, cur.X - 45), cur.Y, hz)
        end
        h:MoveTo(AC.dodge(aim))
        AC.msg = "pulang ke Base"
        task.wait(0.12)
        local np = AC.pos()
        if np and (np - last).Magnitude < 0.8 then
            stuck = stuck + 1
            if stuck >= 3 then h.Jump = true end
        else
            stuck = 0
        end
        last = np or last
        if stuck >= 12 then
            -- Tetap nyangkut (pohon/pagar): lompat dan lanjut supaya tidak macet selamanya.
            h.Jump = true
            stuck = 0
        end
    end
    local endP = AC.pos()
    return endP ~= nil and endP.X < hx - 5
end

function AC.travel(dest)
    if not AC.travelRemote then return false end
    if dest == "Base" and LP:GetAttribute("CarriedFruit") ~= nil then return false end
    local hx = AC.homePos()
    local function atDest(p)
        if not p then return false end
        -- Pakai hx-30, bukan hx-5: Travel("Trees") mendarat di x~83 (hx-8), jadi
        -- cek lama mengira sudah di Base padahal baru di gerbang Farm -> Travel tidak
        -- pernah menunggu teleport dan gotoTrainPad menganggap dirinya sudah pulang.
        if dest == "Base" then return p.X < hx - 30 end
        if dest == "Trees" then return p.X >= hx - 35 and p.X <= hx + 20 end
        return false
    end
    for attempt = 1, 2 do
        local waitCd = (AC.lastTravelAt or 0) + 2.1 - os.clock()
        if waitCd > 0 then task.wait(waitCd) end
        local before = AC.pos()
        pcall(function() AC.travelRemote:FireServer(dest) end)
        AC.lastTravelAt = os.clock()
        local t0 = os.clock()
        repeat
            task.wait(0.06)
            local p = AC.pos()
            if atDest(p) or (p and before and (p - before).Magnitude > 20) then break end
        until os.clock() - t0 > 2.2
        task.wait(0.1)
        if atDest(AC.pos()) then return true end
        if attempt == 1 and dest == "Base" and LP:GetAttribute("CarriedFruit") ~= nil then
            return false
        end
    end
    return atDest(AC.pos())
end

function AC.ensureInBase()
    local hx = AC.homePos()
    local p = AC.pos()
    if not p then return false end
    if p.X >= hx - 5 then
        -- Masih di hutan/PvP: Travel ditolak server, jadi jalan kaki dulu keluar.
        if not AC.walkOutOfForest(75) then return false end
        p = AC.pos()
        if not p then return false end
    end
    -- Di gerbang Farm (x ~83-86) belum benar-benar di Base: pakai patokan pad sendiri.
    local world = AC.ownPadWorld()
    if p.X < hx - 30 and (not world or (p - world).Magnitude <= 80) then return true end
    if not AC.travel("Base") then return false end
    p = AC.pos()
    return p ~= nil and p.X < hx - 30
end

-- Straight return along center road (Z = hz ~ 0) across ForestCurtain until deposited,
-- THEN trigger GUI Base ("Travel" -> "Base").
function AC.deposit(budget)
    AC.disarmAxe()
    local h = AC.hum()
    local hx, hz = AC.homePos()
    if not h then return false end
    local function stopDep()
        return (not alive) or (not S.autoChoco) or (LP:GetAttribute("CarriedFruit") == nil)
    end

    -- Step 1: ALWAYS return straight onto the center road (Z = hz) FIRST before going -X
    AC.alignToRoad(hz, 4, 7, stopDep)

    -- Step 2: walk straight down the center road (Z = hz) through ForestCurtain
    local t0 = os.clock()
    local last = AC.pos()
    local stuck = 0
    if not last then return false end
    while os.clock() - t0 < budget do
        if not alive or not S.autoChoco then return false end
        if LP:GetAttribute("CarriedFruit") == nil then
            -- Deposited! Now trigger GUI Base
            AC.msg = "deposit OK -> GUI Base"
            AC.travel("Base")
            return true
        end

        local aim
        if math.abs(last.Z - hz) > 6 then
            -- Off-center: snap back perpendicular to center road before continuing -X
            aim = Vector3.new(last.X, last.Y, hz)
        else
            local stepX = math.max(hx - 10, last.X - 45)
            aim = Vector3.new(stepX, last.Y, hz)
            if last.X > hx + 55 then aim = AC.dodge(aim) end
        end

        h:MoveTo(aim)
        task.wait(0.16)
        local p = AC.pos() if not p then return false end
        if (p - last).Magnitude < 0.8 then
            stuck = stuck + 1
            if stuck >= 3 then h.Jump = true end
        else
            stuck = 0
        end
        last = p
        if stuck >= 8 then
            if LP:GetAttribute("CarriedFruit") == nil then
                AC.travel("Base")
                return true
            end
            return false
        end
    end
    if LP:GetAttribute("CarriedFruit") == nil then
        AC.travel("Base")
        return true
    end
    return false
end

function AC.scanChoco(mz)
    -- 0ms hit: reuse live Workspace / ESP cache first before doing a full stream sweep
    local fast = AC.collectLiveChoco(mz, AC.pos())
    if #fast > 0 then return fast end

    local maxX = AC.maxXForZone(mz)
    local total = 0
    for _, x in ipairs(SCAN_X) do if x <= maxX then total = total + 1 end end
    local idx = 0
    for _, x in ipairs(SCAN_X) do
        if x > maxX or AC.preempt() or AC.curtain() then break end
        idx = idx + 1
        AC.msg = ("scan %d/%d"):format(idx, math.max(1, total))
        forceStream(Vector3.new(x, 5, 0), 0.16)
    end
    return AC.collectLiveChoco(mz, AC.pos())
end

function AC.ownPadWorld()
    local ok, res = pcall(function()
        local Config = require(ReplicatedStorage.Shared.Config)
        local Zones = require(ReplicatedStorage.EggGame.Zones)
        local plot = Zones.plotOf(LP)
        local frame = plot and Zones.frameOf(plot)
        local pad = Config.Layout and Config.Layout.Training and Config.Layout.Training.Pad
        if not (frame and pad and frame.cframe) then return nil end
        local s = frame.scale or 1
        local cx, cz = (pad[1] + pad[2]) / 2, (pad[3] + pad[4]) / 2
        return frame.cframe:PointToWorldSpace(Vector3.new(cx * s, 0, -cz * s))
    end)
    return ok and res or nil
end

function AC.waitAtFarmCurtain(mz)
    AC.disarmAxe()
    local hx, hz = AC.homePos()
    local prewarmed = false
    while not AC.preempt() do
        local closed, untilOpen, untilClose = AC.curtain()
        if not closed and untilClose > 10 then
            -- Curtain opened! Pre-collect immediately and sprint right into forest
            return
        end
        local me = AC.pos()
        if not me then task.wait(0.1); continue end

        -- Dari Base/Lobby: Travel("Trees") (aman, di luar PvP). Dari dalam hutan: jalan
        -- kaki keluar dulu -- Travel ditolak server selama karakter di zona hutan.
        if me.X < hx - 30 then
            AC.msg = "ke Farm -> tunggu tirai"
            AC.travel("Trees")
            me = AC.pos()
            if not me then task.wait(0.1); continue end
        elseif me.X >= hx - 5 then
            AC.msg = "pulang ke gerbang"
            AC.walkOutOfForest(75)
            me = AC.pos()
            if not me then task.wait(0.1); continue end
        end

        -- Stay on center road Z = hz BEFORE walking toward gatePos (never cut diagonally into side walls/HolidayGoblin)
        local gatePos = Vector3.new(hx - 6, me.Y, hz)
        if math.abs(me.Z - hz) > 5 then
            local h = AC.hum()
            if h then h:MoveTo(Vector3.new(me.X, me.Y, hz)) end
        elseif me.X > hx + 2 then
            local h = AC.hum()
            if h then h:MoveTo(Vector3.new(math.max(gatePos.X, me.X - 45), me.Y, hz)) end
        elseif math.abs(me.X - gatePos.X) > 4 then
            local h = AC.hum()
            if h then h:MoveTo(gatePos) end
        end

        -- Pre-stream forest zones during the last ~3.5s so trees are ready at open
        if closed and untilOpen <= 3.5 and not prewarmed then
            prewarmed = true
            task.spawn(function()
                local maxX = AC.maxXForZone(mz)
                for _, x in ipairs(SCAN_X) do
                    if x > maxX or AC.preempt() then break end
                    pcall(function() LP:RequestStreamAroundAsync(Vector3.new(x, 5, 0), 1.5) end)
                    task.wait(0.08)
                end
            end)
        end

        AC.msg = closed
            and ("Farm: buka %ds"):format(math.ceil(untilOpen))
            or ("Farm: reset %ds"):format(math.ceil(untilClose))
        task.wait(0.08)
    end
end

function AC.gotoTrainPad()
    AC.disarmAxe()
    if LP:GetAttribute("Training") == true then return true end
    local hx = AC.homePos()
    local world = AC.ownPadWorld()
    local me = AC.pos()
    local nearPad = world and me and me.X < hx - 30 and (me - world).Magnitude <= 60
    if not nearPad then
        if not AC.ensureInBase() then
            AC.msg = "train: belum di Base"
            return false
        end
        world = AC.ownPadWorld()
    end
    if not world then AC.msg = "train: plot belum ter-stream"; return false end
    local h = AC.hum()
    local t0 = os.clock()
    while os.clock() - t0 < 8 and not AC.preempt() do
        if LP:GetAttribute("Training") == true then return true end
        local closed, _, untilClose = AC.curtain()
        if closed or untilClose <= 10 then return false end
        local p = AC.pos()
        if h and p then h:MoveTo(Vector3.new(world.X, p.Y, world.Z)) end
        AC.msg = "train: ke pad"
        task.wait(0.12)
    end
    return LP:GetAttribute("Training") == true
end

function AC.chocoCycle()
    AC.fastNext = false
    AC.curChopId = nil -- pohon yg sedang dikerjakan (utk di-blacklist kalau error pas nebang)
    if AC.preempt() then
        AC.disarmAxe()
        return
    end

    local mz = AC.maxZone()
    local closed, _, untilClose = AC.curtain()

    -- Night / Reset: stay at Farm right in front of ForestCurtain (NEVER bounce back to Base!)
    if closed then
        AC.chocoList = nil
        AC.waitAtFarmCurtain(mz)
        AC.fastNext = true
        return
    end

    if S.pickupFruit and LP:GetAttribute("CarriedFruit") ~= nil then
        AC.busyChop = true
        AC.msg = "pulang lurus -> deposit"
        pcall(AC.deposit, 35)
        AC.busyChop = false
        return
    end

    if not AC.chocoList or #AC.chocoList == 0 then
        AC.chocoList = AC.scanChoco(mz)
        if AC.preempt() then AC.chocoList = nil; return end
        closed, _, untilClose = AC.curtain()
        if closed then AC.chocoList = nil; AC.fastNext = true; return end
        if #AC.chocoList == 0 then
            -- Before night curtain closes (<=10s), head to Farm gate ready for reset
            if untilClose <= 10 then
                AC.waitAtFarmCurtain(mz)
                AC.fastNext = true
                return
            end
            AC.gotoTrainPad()
            AC.msg = (LP:GetAttribute("Training") == true)
                and "train (tunggu choco)" or "menuju pad..."
            return
        end
    end

    if AC.preempt() then return end
    AC.busyChop = true
    local okRun, errRun = pcall(function()
        local me = AC.pos()
        if not me then return end
        local c = AC.popBestChoco(AC.chocoList, me)
        if not c or AC.preempt() then return end
        AC.curChopId = c.id -- ingat pohon ini supaya bisa di-blacklist kalau error

        local hx = AC.homePos()
        -- Only Travel("Trees") if we are still in Base/Lobby OR jumping to Farm saves >250 studs
        local curPos = AC.pos()
        if curPos and (curPos.X < hx - 12 or (c.x < curPos.X - 280 and math.abs(c.x - hx) + 60 < math.abs(c.x - curPos.X))) then
            AC.msg = ("%d choco -> Farm"):format(#AC.chocoList + 1)
            AC.travel("Trees")
        end

        AC.msg = ("choco z%d (%d)"):format(c.zone, #AC.chocoList + 1)
        if not AC.walkToChoco(c.x, c.z, 30) then
            if AC.curtain() then AC.chocoList = nil; return end
            AC.markBadTree(c.id) -- tak terjangkau: lewati biar tak nyangkut di sini terus
            AC.msg = "walk stuck"
            return
        end
        if AC.preempt() or AC.curtain() then return end

        local tr = AC.findTreeNear(Vector3.new(c.x, 5, c.z), mz)
        if not tr then
            if c.id then cache[c.id] = nil end
            AC.fastNext = true
            return
        end

        local trHb = tr:FindFirstChild("Hitbox")
        local dropAt = (trHb and trHb.Position) or Vector3.new(c.x, 5, c.z)
        local preFruit = {}
        if S.pickupFruit then
            local gf0 = workspace:FindFirstChild("GroundFruits")
            if gf0 then for _, m in ipairs(gf0:GetChildren()) do preFruit[m] = true end end
        end

        AC.msg = "tebang z" .. tostring(c.zone)
        if not AC.chopTree(tr, 25) then
            AC.markBadTree(c.id) -- gagal nebang: lewati sementara (kalau tak ada choco lain -> pulang latihan)
            AC.msg = "chop gagal"
            return
        end
        AC.curChopId = nil -- berhasil: tak perlu di-blacklist

        if S.pickupFruit then
            AC.msg = "pickup"
            if AC.pickupNear(dropAt, preFruit, 10) then
                AC.msg = "pulang lurus -> deposit"
                if not AC.deposit(35) then AC.msg = "deposit failed" end
            else
                -- Check immediately for next choco instead of wasted Base return
                AC.chocoList = AC.collectLiveChoco(mz, AC.pos())
                AC.fastNext = (#AC.chocoList > 0)
            end
        else
            -- Tanpa pickup/deposit: cukup tebang (Chocolate langsung masuk). Kalau masih
            -- ada choco lain lanjut ke sana; kalau habis, siklus berikutnya scan lalu
            -- pulang ke Base/pad lewat jalan kaki keluar hutan (lihat ensureInBase).
            AC.chocoList = AC.collectLiveChoco(mz, AC.pos())
            AC.fastNext = true
        end
    end)
    AC.disarmAxe()
    AC.busyChop = false
    if not okRun then
        -- ERROR pas nebang: JANGAN re-raise (bikin scheduler mengulang pohon yg sama -> diem).
        -- Blacklist pohonnya, lalu PULANG + LATIHAN. Siklus berikut pohon ini dilewati; kalau
        -- tak ada choco lain, cabang kosong -> gotoTrainPad juga. Dua-duanya berujung latihan.
        if AC.curChopId then AC.markBadTree(AC.curChopId); AC.curChopId = nil end
        AC.chocoList = nil
        AC.msg = "chop error -> pulang latihan: " .. tostring(errRun):sub(1, 40)
        pcall(AC.gotoTrainPad)
    end
end

-- ===== Same-Server Bot Avoidance (same-fleet) =====
-- Two same-fleet bots must NEVER stay in the same server.
-- Deterministic tie-break: when two bots meet, ONLY the one with the higher UserId
-- (never the smaller UserId) leaves for a quiet server, preventing both from
-- hopping out at once or hopping into the same server together.
local AVOID = {
    -- Prefix nama fleet (lowercase; nama dicek setelah di-lowercase). Satu nama
    -- dianggap bot bila diawali SALAH SATU prefix ini + akhiran acak (mis. satesmax123).
    PREFIXES = { "josemaxis", "satesmax", "wisnuontop", "bimaxfarm", "toscaxx" },
    -- Batas huni server. Dipakai dua arah: (1) kandidat server tujuan harus < HOP_MAX
    -- orang (cari yang paling sepi), dan (2) begitu populasi server sekarang MELEBIHI
    -- HOP_MAX (orang ke-6 masuk) -> bot pindah. Lihat AVOID.checkNow.
    HOP_MAX = 5,
    TRY_LIMIT = 6,
    FALLBACK_MAX = 2,
    HOP_TIMEOUT = 25,
    hopping = false,
    msg = "",
    list = nil,
    idx = 0,
    fallbacks = 0,
    hopStart = 0,
    lastAttempt = -1e9,
}

function AVOID.isBotName(name)
    if type(name) ~= "string" then return false end
    -- Nama bot: salah satu prefix fleet + huruf/angka acak (mis. satesmax123).
    -- Dinormalisasi dulu (lowercase + buang non-alfanumerik) supaya beda huruf
    -- besar/kecil atau garis bawah tetap kena.
    local low = string.gsub(string.lower(name), "[^%w]", "")
    for _, pre in ipairs(AVOID.PREFIXES) do
        if string.sub(low, 1, #pre) == pre then return true end
    end
    return false
end

function AVOID.siblingToAvoid()
    if not S.avoidSameBot or TRD.isSelfMain then return nil end
    if not AVOID.isBotName(LP.Name) then return nil end
    local myId = LP.UserId
    local myLow = string.lower(LP.Name)
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and AVOID.isBotName(p.Name) then
            -- Higher UserId yields and hops; smaller UserId stays put and farms.
            if (p.UserId < myId) or (p.UserId == myId and string.lower(p.Name) < myLow) then
                return p
            end
        end
    end
    return nil
end

function AVOID.hopAttempt()
    if not alive or not AVOID.hopping then return end
    AVOID.idx = AVOID.idx + 1
    if not AVOID.list or AVOID.idx > #AVOID.list or AVOID.idx > AVOID.TRY_LIMIT then
        if AVOID.fallbacks >= AVOID.FALLBACK_MAX then
            -- Jangan retry teleport tanpa akhir kalau semua server gagal: lepas kunci
            -- supaya bot tetap farm dan pengecekan berkala mencoba lagi nanti.
            AVOID.hopping = false
            AVOID.msg = ""
            AVOID.lastAttempt = os.clock()
            return
        end
        AVOID.fallbacks = AVOID.fallbacks + 1
        AVOID.msg = "bot sama -> fallback server"
        local ok = pcall(function() TeleportService:Teleport(game.PlaceId, LP) end)
        if not ok then
            AVOID.hopping = false
            AVOID.msg = ""
            AVOID.lastAttempt = os.clock()
        end
        return
    end
    AVOID.msg = ("bot sama -> hop (%d/%d)"):format(AVOID.idx, math.min(#AVOID.list, AVOID.TRY_LIMIT))
    local ok = pcall(function()
        TeleportService:TeleportToPlaceInstance(game.PlaceId, AVOID.list[AVOID.idx], LP)
    end)
    if not ok then
        task.wait(0.4)
        AVOID.hopAttempt()
    end
end

AVOID.failConn = TeleportService.TeleportInitFailed:Connect(function(plr)
    if plr ~= LP or not AVOID.hopping then return end
    task.wait(0.6)
    AVOID.hopAttempt()
end)

function AVOID.startHop(siblingName)
    if not alive or AVOID.hopping then return end
    -- Throttle hanya berlaku setelah ada percobaan; lastAttempt awal -1e9 agar
    -- hop pertama di detik-detik awal tidak ikut tertahan.
    if os.clock() - AVOID.lastAttempt < 6 then return end
    AVOID.hopping = true
    AVOID.hopStart = os.clock()
    AVOID.fallbacks = 0
    AVOID.lastAttempt = os.clock()
    AVOID.msg = "ada " .. tostring(siblingName) .. " -> cari server"
    task.spawn(function()
        local placeId, jobId = game.PlaceId, game.JobId
        local reqFn = (syn and syn.request) or (http and http.request) or http_request or request
            or (fluxus and fluxus.request)
        local candidates, cursor, pages = {}, "", 0
        repeat
            if not alive or not S.avoidSameBot then AVOID.hopping = false; AVOID.msg = ""; return end
            local url = ("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100"):format(placeId)
            if cursor ~= "" then url = url .. "&cursor=" .. cursor end
            local body, httpStatus
            if reqFn then
                local ok, res = pcall(reqFn, { Url = url, Method = "GET" })
                if ok and type(res) == "table" then
                    httpStatus = res.StatusCode or res.status_code
                    body = res.Body or res.body
                end
            end
            if not body then
                local ok, r = pcall(function() return game:HttpGet(url) end)
                if ok then body = r end
            end
            if httpStatus == 429 then task.wait(3 + math.random() * 3) end
            if type(body) == "string" then
                local ok, data = pcall(function() return HttpService:JSONDecode(body) end)
                if ok and type(data) == "table" then
                    local reachedHigh = false
                    for _, s in ipairs(data.data or {}) do
                        if type(s.playing) == "number" and type(s.maxPlayers) == "number" and s.id ~= jobId then
                            if s.playing < AVOID.HOP_MAX and s.playing < s.maxPlayers then
                                candidates[#candidates + 1] = s.id
                            elseif s.playing >= AVOID.HOP_MAX then
                                reachedHigh = true
                            end
                        end
                    end
                    cursor = reachedHigh and "" or (data.nextPageCursor or "")
                else
                    cursor = ""
                end
            else
                cursor = ""
            end
            pages = pages + 1
        until cursor == "" or pages >= 6 or #candidates >= 60

        if #candidates == 0 then
            AVOID.msg = "bot sama -> random server"
            local ok = pcall(function() TeleportService:Teleport(placeId, LP) end)
            if not ok then
                AVOID.hopping = false
                AVOID.msg = ""
            end
            return
        end

        for i = #candidates, 2, -1 do
            local j = math.random(1, i)
            candidates[i], candidates[j] = candidates[j], candidates[i]
        end
        AVOID.list, AVOID.idx = candidates, 0
        AVOID.hopAttempt()
    end)
end

function AVOID.checkNow()
    if not alive or not S.avoidSameBot then return end
    if AVOID.hopping then
        -- Teleport bisa gagal diam-diam tanpa memicu TeleportInitFailed. Kalau
        -- masih di server yang sama setelah HOP_TIMEOUT, lepas kunci supaya bot
        -- tidak berhenti farm selamanya.
        if os.clock() - AVOID.hopStart > AVOID.HOP_TIMEOUT then
            AVOID.hopping = false
            AVOID.msg = ""
            AVOID.lastAttempt = -1e9
        else
            return
        end
    end
    if TRD.busy() then return end -- never abandon an active/sending trade mid-dialog
    -- Batas populasi: bot wajib di server sepi. Begitu orang ke-(HOP_MAX+1) masuk ->
    -- pindah ke server < HOP_MAX orang. Berlaku untuk SEMUA bot (tak perlu kenal nama,
    -- karena akun fleet pakai nama acak), kecuali akun main yang harus diam nerima trade.
    if not TRD.isSelfMain and #Players:GetPlayers() > AVOID.HOP_MAX then
        AVOID.startHop(("ramai %d org"):format(#Players:GetPlayers()))
        return
    end
    local sib = AVOID.siblingToAvoid()
    if sib then
        AVOID.startHop(sib.Name)
    end
end

AVOID.joinConn = Players.PlayerAdded:Connect(function(p)
    -- Cek tiap ada yang join (bukan cuma bot): batas populasi harus bereaksi ke
    -- pemain mana pun. checkNow sendiri sudah dijaga throttle + status trade.
    if alive and S.avoidSameBot then
        task.delay(0.5, AVOID.checkNow)
    end
end)

task.spawn(function()
    task.wait(1.5)
    while alive and gui.Parent do
        pcall(AVOID.checkNow)
        task.wait(4)
    end
end)

-- ===== Unified Character Scheduler (STRICTLY 1 task moves the character at a time; zero collision) =====
task.spawn(function()
    while alive and gui.Parent do
        if AVOID.hopping then
            AC.disarmAxe()
            task.wait(0.4)
        elseif not (AC.char() and AC.hrp() and AC.hum()) then
            task.wait(0.25)
        elseif TUT.isNeeded() then
            -- Priority 1: Auto Tutorial (only if TutorialStep ~= nil)
            AC.chocoList = nil
            AC.disarmAxe()
            AC.msg = ""
            TUT.runOnce()
            task.wait(0.15)
        elseif TRD.state ~= nil then
            -- Priority 2: Active trade dialog -> hold still & disarm axe until closed
            AC.disarmAxe()
            local h, p = AC.hum(), AC.pos()
            if h and p then pcall(function() h:MoveTo(p) end) end
            task.wait(0.25)
        elseif TRD.shouldSendMain() then
            -- Priority 3: Send Pcoin & Chocolate ONLY to whitelisted Main accounts
            AC.msg = ""
            TRD.doSendMain()
            task.wait(0.2)
        elseif S.autoChoco and AC.Trees then
            -- Priority 5: Auto Chop Choco (zero idle between trees)
            local ok, err = pcall(AC.chocoCycle)
            if not ok then AC.msg = "err: " .. tostring(err); task.wait(0.5) end
            if AC.fastNext then
                task.wait()
            else
                task.wait(0.12)
            end
        else
            if AC.msg ~= "" then AC.msg = "" end
            AC.chocoList = nil
            task.wait(0.3)
        end
    end
end)

-- ===== Risk: phase through OBSTACLES (trees & walls) while Risk is ON =====
do
    local saved = {}
    local lastTick = 0
    local function isTreePart(inst)
        local n = inst
        for _ = 1, 5 do
            if not n then break end
            if CollectionService:HasTag(n, "FruitTree") then return true end
            n = n.Parent
        end
        return false
    end
    local function isObstacle(part)
        return isTreePart(part) or string.find(part.Name, "InvisibleWall", 1, true) ~= nil
    end
    local function restoreAll()
        for part in pairs(saved) do
            if part.Parent then part.CanCollide = true end
            saved[part] = nil
        end
    end
    local function sweep(here)
        for part in pairs(saved) do
            if (not part.Parent) or (part.Position - here).Magnitude > 26 then
                if part.Parent then part.CanCollide = true end
                saved[part] = nil
            end
        end
        local ok, near = pcall(function()
            return workspace:GetPartBoundsInRadius(here, 16)
        end)
        if ok and near then
            for _, part in ipairs(near) do
                if part.CanCollide and not saved[part] and isObstacle(part) then
                    saved[part] = true
                    part.CanCollide = false
                end
            end
        end
    end
    local conn
    conn = RunService.Heartbeat:Connect(function()
        if not alive or not gui.Parent then conn:Disconnect(); restoreAll(); return end
        if not S.risk then
            if next(saved) then restoreAll() end
            return
        end
        local p = AC.hrp()
        if p and os.clock() - lastTick > 0.1 then
            lastTick = os.clock()
            sweep(p.Position)
        end
    end)
end

-- ===== Noclip: tembus SELURUH karakter (Risk cuma tree/wall; dekorasi lain tetap nyangkut) =====
-- Humanoid tetap deteksi lantai lewat raycast sendiri, jadi karakter TIDAK jatuh walau semua
-- BasePart CanCollide=false; yang hilang cuma tabrakan ke samping (dekorasi/benda nyangkut).
do
    local saved = {} -- part -> CanCollide asli (selalu true; kita cuma sentuh yang tadinya collidable)
    local function restoreAll()
        for part, orig in pairs(saved) do
            if part.Parent then pcall(function() part.CanCollide = orig end) end
            saved[part] = nil
        end
    end
    local conn
    conn = RunService.Stepped:Connect(function()
        if not alive or not gui.Parent then conn:Disconnect(); restoreAll(); return end
        if not S.noclip then
            if next(saved) then restoreAll() end
            return
        end
        local c = AC.char()
        if not c then return end
        for _, part in ipairs(c:GetDescendants()) do
            if part:IsA("BasePart") and part.CanCollide then
                if saved[part] == nil then saved[part] = true end
                part.CanCollide = false
            end
        end
        -- buang entri part lama saat respawn (karakter ganti) biar tabel tidak menumpuk
        for part in pairs(saved) do
            if not part.Parent then saved[part] = nil end
        end
    end)
end
