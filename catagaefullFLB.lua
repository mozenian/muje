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
--   * Auto Garden (unlock Garden + Fertilizer Lv1 once, plant Quantum Berry < 100Ud, swap at >= 100Ud)
--   * Auto Trade (accept QB & optional Points, cancel non-QB; auto-send Pcoin & Chocolate ONLY to keekeekitty6 / Ikelforhair)
--   * Auto Tutorial (from chop_autotutorial.lua, runs ONLY when TutorialStep ~= nil under unified task scheduler)
--   * Anti-Collision Bot Hop (keeps footlessbird* bots out of the same server via deterministic tie-break)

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
    autoChoco = true,     -- default ON (per user screenshot)
    pickupFruit = false,  -- default OFF (per user screenshot)
    antiHit = true,       -- default ON: swerve around nearby players
    risk = true,          -- default ON: phase through tree/wall obstacles
    autoTrails = true,    -- default ON: auto buy & equip better speed trails
    autoMounts = true,    -- default ON: auto buy rotating shop cash mounts & equip best
    autoTrainUp = true,   -- default ON: auto upgrade training pad level
    autoGarden = true,    -- default ON: unlock Garden+Fertilizer once, plant QB <100Ud, swap >=100Ud
    autoTrade = true,     -- default ON: accept trade, wait, cancel non-QB, ready on QB
    tradePoints = true,   -- default ON: also accept Points-only trades (merged with chop_autotrade_points)
    autoSendMain = true,  -- default ON: send TimePoints + Chocolate ONLY to whitelisted main accounts
    autoTutorial = true,  -- default ON: complete tutorial automatically ONLY when TutorialStep ~= nil
    avoidSameBot = true,  -- default ON: hop server if another footlessbird* bot is in the same server
    fpsBoost = true,      -- default ON: reduce shadows/particles/post-effects for higher FPS
    antiAfk = true,       -- default ON: multi-layer Anti-AFK (Idled + UIS InputBegan for AfkHopClient)
}

local CFG_FILE = "flb_choco_config_v3.json"
local PERSIST = {
    "espOn", "deepScan", "monitor", "autoChoco", "pickupFruit",
    "antiHit", "risk", "autoTrails", "autoMounts", "autoTrainUp",
    "autoGarden", "autoTrade", "tradePoints", "autoSendMain", "autoTutorial",
    "avoidSameBot", "fpsBoost", "antiAfk",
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
