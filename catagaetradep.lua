-- chop_autotrade_points.lua
-- Auto-trade Purple Points (atribut "TimePoints") ke akun MAIN di
-- "Chop a Tree and Grow an Egg". Mirip autotrade SAAP: 1 script, peran otomatis.
--
--   Akun yang namanya == MainUsername  -> MAIN (auto-accept + ready kosong).
--   Akun lain                          -> BOT  (jalan ke main, kirim semua points).
--
-- Kenapa jalan kaki (bukan teleport): trade butuh jarak <= 12 stud (Config.Trade
-- PromptDistance), dan teleport/tween karakter itu bannable. Jadi bot pakai
-- PathfindingService + Humanoid:MoveTo = gerak pemain normal, kecepatan default.
--
-- Protokol trade (terukur dari TradeMenu, remote EggGame.Remotes.Trade):
--   kirim : FireServer("request", userId)                         -> minta trade
--           FireServer("answer", requesterUserId, true)           -> terima request
--           FireServer("offer",  {points,chocolate,pets,eggs,fruits})
--           FireServer("ready",  true, {points,chocolate})        -> konfirmasi
--           FireServer("cancel")
--   terima: OnClientEvent("state",     stateObj)  stateObj.mine={points,chocolate,...}
--           OnClientEvent("requested", requesterUserId)
--           OnClientEvent("closed")
-- Points cuma bisa ikut lewat field offer.points (di-clamp server ke TimePoints).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")
local LocalPlayer = Players.LocalPlayer

local EggGame = ReplicatedStorage:WaitForChild("EggGame")
local Remotes = EggGame:WaitForChild("Remotes")
local TradeRemote = Remotes:WaitForChild("Trade")

-- Zones.isPvP: trade ditolak server kalau salah satu pihak di zona PvP. Dipakai
-- supaya bot tak buang waktu minta trade yang pasti ditolak. Opsional (pcall).
local Zones
pcall(function() Zones = require(EggGame:WaitForChild("Zones")) end)

-- ===== Konfigurasi =====
local CFG = (type(getgenv) == "function" and type(getgenv().MozeTradePointConfig) == "table")
    and getgenv().MozeTradePointConfig or {}

local MAIN_USERNAME  = tostring(CFG.MainUsername or "")        -- WAJIB: username akun penerima
local RESERVE_POINTS = tonumber(CFG.SisakanPoints) or 0        -- sisakan sekian points di bot
local MIN_SEND       = tonumber(CFG.MinKirim) or 1             -- mulai trade kalau points >= ini
local SEND_CHOCOLATE = CFG.KirimChocolate == true             -- ikut kirim Chocolate (default mati)
local REACH_DIST     = tonumber(CFG.JarakDekat) or 10          -- berhenti jalan saat <= ini (<12)
local WALK_TIMEOUT   = tonumber(CFG.BatasJalanDetik) or 40     -- batas waktu jalan ke main
local ALLOWED_BOTS   = CFG.BotUsernames                        -- MAIN: daftar nama bot yg boleh (nil=siapa saja)

local ROLE = (MAIN_USERNAME ~= "" and string.lower(LocalPlayer.Name) == string.lower(MAIN_USERNAME))
    and "MAIN" or "BOT"

if MAIN_USERNAME == "" then
    warn("[AutoTradePoints] MainUsername kosong. Isi: getgenv().MozeTradePointConfig={MainUsername=\"NamaMain\"}")
    return
end

print(("[AutoTradePoints] BUILD 2026-12-17a | role=%s | main=%s | reserve=%d | choco=%s")
    :format(ROLE, MAIN_USERNAME, RESERVE_POINTS, tostring(SEND_CHOCOLATE)))

-- ===== State trade (dilacak sendiri lewat OnClientEvent, tak lewat UI) =====
local tradeState = nil -- stateObj terakhir, atau nil kalau tak sedang trade

local function num(v) return (type(v) == "number" and v == v) and v or 0 end
local function timePoints() return math.floor(num(LocalPlayer:GetAttribute("TimePoints"))) end
local function chocolateHave() return math.floor(num(LocalPlayer:GetAttribute("Chocolate"))) end

-- canTrade (dari sumber): tak sedang tutorial, tak sedang menggendong fruit, tak di PvP.
local function okToTrade(plr)
    if plr:GetAttribute("TutorialStep") ~= nil then return false end
    if plr:GetAttribute("CarriedFruit") ~= nil then return false end
    local char = plr.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hrp then return false end
    if Zones and Zones.isPvP then
        local ok, pvp = pcall(Zones.isPvP, hrp.Position)
        if ok and pvp then return false end
    end
    return true
end

-- ===== Gerak jalan normal ke pemain (pathfinding, tanpa teleport/tween) =====
local function hrpOf(plr)
    local c = plr.Character
    return c and c:FindFirstChild("HumanoidRootPart")
end

local function walkToPlayer(target)
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local myHrp = char and char:FindFirstChild("HumanoidRootPart")
    if not (hum and myHrp) then return false end

    local function goalPos()
        local h = hrpOf(target)
        return h and h.Position
    end

    local deadline = os.clock() + WALK_TIMEOUT
    while os.clock() < deadline do
        local g = goalPos()
        if not g then return false end
        if (myHrp.Position - g).Magnitude <= REACH_DIST then return true end

        local path = PathfindingService:CreatePath({
            AgentRadius = 3, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 6,
        })
        local okc = pcall(function() path:ComputeAsync(myHrp.Position, g) end)
        if okc and path.Status == Enum.PathStatus.Success then
            for _, wp in path:GetWaypoints() do
                if wp.Action == Enum.PathWaypointAction.Jump then hum.Jump = true end
                hum:MoveTo(wp.Position)
                -- Tunggu sampai dekat waypoint (maks 2 dtk / waypoint biar tak macet).
                local tw = os.clock()
                while os.clock() - tw < 2 do
                    if (myHrp.Position - wp.Position).Magnitude < 4 then break end
                    local gg = goalPos()
                    if gg and (myHrp.Position - gg).Magnitude <= REACH_DIST then return true end
                    task.wait(0.08)
                end
            end
        else
            -- Navmesh gagal -> jalan lurus ke target, nanti re-path di iterasi berikut.
            hum:MoveTo(g)
            task.wait(0.4)
        end
    end
    local g = goalPos()
    return (g and (myHrp.Position - g).Magnitude <= REACH_DIST) or false
end

-- ===== Listener state (dipakai kedua peran) =====
local function botAllowed(name)
    if type(ALLOWED_BOTS) ~= "table" then return true end -- tak ada daftar -> terima siapa saja
    local low = string.lower(name)
    for _, n in ALLOWED_BOTS do
        if string.lower(tostring(n)) == low then return true end
    end
    return false
end

local function onRequested(requesterUserId)
    if ROLE ~= "MAIN" then return end
    if tradeState then return end -- main lagi sibuk trade -> abaikan, biar bot lain antre
    local p = Players:GetPlayerByUserId(requesterUserId)
    if not p or not botAllowed(p.Name) then return end
    task.wait(0.2)
    pcall(function() TradeRemote:FireServer("answer", requesterUserId, true) end)
end

TradeRemote.OnClientEvent:Connect(function(kind, a, _b)
    if kind == "state" then
        tradeState = a
    elseif kind == "requested" then
        onRequested(a)
    elseif kind == "closed" then
        tradeState = nil
    end
end)

-- ===== MAIN: ready kosong (tak pernah memberi apa pun) =====
if ROLE == "MAIN" then
    task.spawn(function()
        while true do
            task.wait(0.4)
            local st = tradeState
            if st and type(st.mine) == "table" then
                local m = st.mine
                local items = #(m.pets or {}) + #(m.eggs or {}) + #(m.fruits or {})
                -- Hanya konfirmasi kalau tawaranku BENAR-BENAR kosong -> mustahil rugi.
                if num(m.points) == 0 and num(m.chocolate) == 0 and items == 0
                    and not st.readyMine and st.countdown == nil then
                    pcall(function() TradeRemote:FireServer("ready", true, { points = 0, chocolate = 0 }) end)
                end
            end
        end
    end)
    print("[AutoTradePoints] MAIN siap: auto-accept + ready kosong.")
    return
end

-- ===== BOT: jalan ke main lalu kirim semua points =====
local function findMain()
    for _, p in Players:GetPlayers() do
        if p ~= LocalPlayer and string.lower(p.Name) == string.lower(MAIN_USERNAME) then
            return p
        end
    end
    return nil
end

local function waitUntil(pred, timeout)
    local t = os.clock()
    repeat
        if pred() then return true end
        task.wait(0.2)
    until os.clock() - t > timeout
    return pred()
end

task.spawn(function()
    while true do
        task.wait(1)
        if tradeState then continue end                 -- lagi trade
        if timePoints() - RESERVE_POINTS < MIN_SEND then continue end
        if not okToTrade(LocalPlayer) then continue end  -- aku bawa fruit / tutorial / PvP

        local main = findMain()
        if not main then continue end                    -- main belum di server ini
        if not okToTrade(main) then continue end         -- main bawa fruit / tutorial / PvP

        -- 1) Jalan ke main sampai <= REACH_DIST (<12 stud).
        if not walkToPlayer(main) then continue end
        if tradeState then continue end

        -- 2) Minta trade. Server kirim "state" kalau main menerima (RequestSeconds=15).
        pcall(function() TradeRemote:FireServer("request", main.UserId) end)
        if not waitUntil(function() return tradeState ~= nil end, 14) then
            continue -- tak dijawab / timeout
        end

        -- 3) Tawarkan SEMUA points (server clamp ke TimePoints). Chocolate opsional.
        local want = timePoints() - RESERVE_POINTS
        if want < 1 then pcall(function() TradeRemote:FireServer("cancel") end); continue end
        pcall(function()
            TradeRemote:FireServer("offer", {
                points = want,
                chocolate = SEND_CHOCOLATE and chocolateHave() or 0,
                pets = {}, eggs = {}, fruits = {},
            })
        end)

        -- 4) Tunggu server ACK (state.mine.points terisi), lalu ready pakai nilai ACK
        --    PERSIS (server tolak ready kalau angka tak cocok -> anti scam).
        waitUntil(function()
            return (not tradeState) or (tradeState.mine and num(tradeState.mine.points) > 0)
        end, 6)
        if not tradeState then continue end
        local m = tradeState.mine or {}
        local pts, choc = num(m.points), num(m.chocolate)
        if pts < 1 then pcall(function() TradeRemote:FireServer("cancel") end); continue end
        pcall(function() TradeRemote:FireServer("ready", true, { points = pts, chocolate = choc }) end)

        -- 5) Tunggu trade selesai (server kirim "closed") atau timeout -> loop lagi.
        waitUntil(function() return tradeState == nil end, 20)
        print(("[AutoTradePoints] Kirim %d points -> %s"):format(pts, MAIN_USERNAME))
        task.wait(1)
    end
end)

print("[AutoTradePoints] BOT siap: nunggu points >= " .. MIN_SEND .. " lalu jalan ke main.")
