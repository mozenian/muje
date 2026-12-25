--[[ ============================================================================
  Pull a Potato  —  Auto All-in-One  (Mozeframe)
  PlaceId 82057374485703  |  BUILD 2026-12-25a

  Alasan desain penting (ringkas, biar gampang maintenance):
  - PULL wajib input ASLI: server memvalidasi hold prompt 0.5 dtk. fireproximityprompt
    & InputHoldBegin DITOLAK (cuma kirim Triggered tanpa hold). Yang jalan: teleport
    ke slot (<=12 stud, teleport DITERIMA server) lalu tahan tombol E via
    VirtualInputManager ~0.6 dtk -> rantai HoldBegan->HoldEnded->Triggered asli.
    (terbukti live: TotalPotatoPulls naik.)
    Gerbang LUCK: slot bisa dipull di LuckMultiplier 64, grow laser menaikkan x2 tiap
    hit. Pull cuma saat luck >= ambang (ambang ikut cash) biar tak dapat kentang jelek.
  - GROW pakai fungsi game sendiri GrowLaserRoll.StartUpgradeRoll{autoRoll=true}:
    handshake StartGrowLaser->Finalize->Ack ditangani game, tak perlu ditiru manual.
  - SELL cuma menyentuh Inventory (kentang BELUM ditaruh). Kentang income yang
    terpasang ada di GrowArea -> tak akan kejual. PlaceBest ditaruh DULU sebelum sell
    supaya kentang bagus hasil pull tidak ikut kejual.
  - POTION "pakai semua" = pakai semua TIPE, satu-per-tipe saat buff habis
    (cek Data.ActivePotionEndsAt[Key]). BUKAN bakar seluruh stack sekaligus.
  - COLLECT cash: income TIDAK pasif (diam = Cash tak naik). Panen dgn menyentuh
    part CollectTouch tiap tile di Floor1/Floor2.Slots (server Touched). JANGAN zona
    AllCollect -> itu gamepass Robux, menyentuhnya memunculkan prompt beli.

  Cara pakai: loadstring(...)()  lalu jalan sendiri. Stop: _G.PaP.running=false
============================================================================ ]]

------------------------------------------------------------ KONFIGURASI (default)
-- Semua fitur default ON. AutoTower masih EXPERIMENTAL (alur instance belum diuji
-- penuh) tapi dinyalakan sesuai permintaan — matikan via _G.PaP.set("AutoTower",false).
local DEFAULTS = {
    AutoPull        = true,   -- tarik kentang di field (teleport + hold E)
    AutoPlaceBest   = true,   -- taruh kentang terbaik ke plot (maks income + lindungi dari sell)
    AutoGrowLaser   = true,   -- auto roll grow laser (pakai fungsi game)
    AutoSell        = true,   -- jual kentang Inventory yg income/dtk < SellIncomeBelow
    AutoRebirth     = true,   -- rebirth saat Cash cukup
    AutoCollectCash = true,   -- panen cash (berdiri di zona collect / tile)
    AutoPotion      = true,   -- pakai semua TIPE potion saat buff-nya habis
    AutoTower       = true,   -- EXPERIMENTAL

    -- Ambang sell: jual kentang dgn income < nilai ini (per detik). SKIP Favorite/Protected.
    -- Naikkan seiring progres. Default kecil = aman (cuma buang junk recehan).
    SellIncomeBelow = 5000,

    -- Auto Pull: JANGAN tarik di luck rendah (hasil jelek). Slot jadi bisa dipull di
    -- LuckMultiplier 64, lalu grow laser menaikkannya x2 tiap hit (64->128->256...).
    -- Tarik cuma saat luck >= ambang; makin tinggi cash, makin tinggi ambang (tunggu bagus).
    LuckAutoScale = true,    -- ambang ikut cash (disarankan). false = pakai MinPullLuck tetap
    MinPullLuck   = 1024,    -- ambang tetap kalau LuckAutoScale=false
    LuckBase      = 64,      -- luck dasar saat slot mulai bisa dipull
    LuckCashExp   = 6,       -- orde cash (log10) di atas ini mulai nambah 1x lipat (x2) ambang
    MaxPullLuck   = 65536,   -- batas atas ambang (biar tak nunggu selamanya)
    MaxLuckWait   = 120,     -- dtk: kalau slot nyangkut tak capai ambang selama ini, pull paksa

    -- Tower (kalau AutoTower=true)
    TowerId         = "Infected",  -- Order: Infected/Slime/Undead/Dragon (Infected termudah)

    -- Timing (detik)
    PullSettle      = 0.35,   -- jeda setelah teleport biar server lihat posisi baru
    PullHold        = 0.6,    -- lama tahan E (HoldDuration game 0.5 + margin)
    GrowInterval    = 1.0,    -- jeda antar roll grow
    EconInterval    = 6.0,    -- jeda loop sell/rebirth/potion
    PhysPause       = 2.0,    -- jeda antar siklus fisik (pull+place+collect)
}

-- ----- Persistensi config (auto-save ke filesystem executor) -----
-- Kenapa: biar setelan yg diubah (toggle/ambang) nggak balik ke default tiap rejoin.
local HttpService = game:GetService("HttpService")
local CONFIG_FILE = "PaP_config.json"
local function canFile() return (type(writefile)=="function" and type(readfile)=="function" and type(isfile)=="function") end

local CONFIG = {}
for k, v in pairs(DEFAULTS) do CONFIG[k] = v end

local function saveConfig()
    if not canFile() then return false end
    local ok = pcall(function() writefile(CONFIG_FILE, HttpService:JSONEncode(CONFIG)) end)
    return ok
end

local function loadConfig()
    if not canFile() then return end
    pcall(function()
        if isfile(CONFIG_FILE) then
            local saved = HttpService:JSONDecode(readfile(CONFIG_FILE))
            if type(saved) == "table" then
                -- cuma kunci yg dikenal (biar file lama tak nyuntik kunci asing)
                for k, v in pairs(saved) do if DEFAULTS[k] ~= nil then CONFIG[k] = v end end
            end
        end
    end)
end

loadConfig()
-- override gaya-panel (opsional, prioritas tertinggi): getgenv().PaPConfig
if type(getgenv) == "function" then
    local g = getgenv().PaPConfig
    if type(g) == "table" then
        for k, v in pairs(g) do if DEFAULTS[k] ~= nil then CONFIG[k] = v end end
    end
end
saveConfig()  -- persist current state (auto-save saat start)

------------------------------------------------------------ SERVICE & MODUL
local Players  = game:GetService("Players")
local RS       = game:GetService("ReplicatedStorage")
local VIM      = game:GetService("VirtualInputManager")
local me       = Players.LocalPlayer

local RB        = require(RS.RemoteBank)
local Config    = require(RS.Shared.Config)
local ItemUtils = require(RS.Shared.Modules.ItemUtils)
local Rebirth   = require(RS.Shared.Modules.RebirthUtils)
local PS        = me:WaitForChild("PlayerScripts")
local DataAgg   = require(PS.ClientModules.DataAggregation)
local GrowRoll  = require(PS.ClientModules.GrowLaserRoll)
local rep       = DataAgg.WaitForReplica()

local PROMPT_TAG = (Config.GrowField and Config.GrowField.PromptTag) or "PotatoPullPrompt"
local TEAM_SIZE  = (Config.Towers and Config.Towers.TeamSize) or 4

------------------------------------------------------------ STATE GLOBAL (stop switch)
_G.PaP = _G.PaP or {}
_G.PaP.running = true
_G.PaP.config  = CONFIG
_G.PaP.save    = saveConfig
-- ubah setelan saat runtime + auto-save. Contoh: _G.PaP.set("AutoTower", false)
_G.PaP.set = function(key, val)
    if DEFAULTS[key] == nil then return false, "kunci tak dikenal" end
    CONFIG[key] = val
    saveConfig()
    return true
end
local function alive() return _G.PaP.running end

------------------------------------------------------------ HELPER
local function char() return me.Character end
local function hrp()
    local c = char()
    return c and c:FindFirstChild("HumanoidRootPart")
end

-- plot milikku dicari dinamis (slot plot bisa beda tiap join)
local function myPlot()
    local map = workspace:FindFirstChild("Map")
    if not map then return nil end
    local target = "Plot_" .. me.UserId
    for _, f in ipairs(map:GetChildren()) do
        local p = f:FindFirstChild(target)
        if p then return p end
    end
    return nil
end

local function tpTo(pos)
    local h = hrp()
    if h then h.CFrame = CFrame.new(pos + Vector3.new(0, 3, 0)) end
end

-- tahan tombol prompt via input asli (satu-satunya cara server terima pull)
local function holdPrompt(prompt)
    local key = prompt.KeyboardKeyCode
    if key == nil or key == Enum.KeyCode.Unknown then key = Enum.KeyCode.E end
    pcall(function() VIM:SendKeyEvent(true,  key, false, game) end)
    task.wait(CONFIG.PullHold)
    pcall(function() VIM:SendKeyEvent(false, key, false, game) end)
end

------------------------------------------------------------ FITUR: PULL
-- Ambang luck dari cash: luck naik x2 tiap hit, jadi ambang juga kelipatan 2.
-- Tiap orde (x10) cash di atas LuckCashExp menambah satu kali lipat (x2) ambang.
local function minPullLuck()
    if not CONFIG.LuckAutoScale then return CONFIG.MinPullLuck end
    local cash = tonumber(rep.Data.Cash) or 0
    if cash < 10 then return CONFIG.LuckBase end
    local mag = math.floor(math.log10(cash))
    local doublings = math.max(0, mag - CONFIG.LuckCashExp)
    return math.min(CONFIG.LuckBase * (2 ^ doublings), CONFIG.MaxPullLuck)
end

local pullSeen = {}   -- slot -> os.clock saat pertama terlihat enabled (utk stall-guard)
local function doPullSweep()
    local plot = myPlot(); if not plot then return end
    local field = plot:FindFirstChild("Field"); if not field then return end
    local th = minPullLuck()
    for _, d in ipairs(field:GetDescendants()) do
        if not alive() then return end
        if d:IsA("ProximityPrompt") and d.Name == "PullPrompt" then
            local slot = d.Parent
            if d.Enabled then
                local luck = tonumber(slot:GetAttribute("LuckMultiplier")) or 0
                if pullSeen[slot.Name] == nil then pullSeen[slot.Name] = os.clock() end
                local stalled = (os.clock() - pullSeen[slot.Name]) > CONFIG.MaxLuckWait
                if luck >= th or stalled then
                    tpTo(slot.WorldPosition)
                    task.wait(CONFIG.PullSettle)
                    if d.Enabled and alive() then
                        holdPrompt(d)   -- pull; hasil di-antre server, tak perlu tunggu animasi penuh
                    end
                    pullSeen[slot.Name] = nil
                    task.wait(0.1)
                end
                -- luck belum cukup & belum stall -> biarkan grow laser naikkan, skip dulu
            else
                pullSeen[slot.Name] = nil   -- slot kosong/belum siap, reset timer
            end
        end
    end
end

------------------------------------------------------------ FITUR: PLACE BEST
local function doPlaceBest()
    pcall(function() RB.PlaceBestPotatoes:InvokeServer() end)
end

------------------------------------------------------------ FITUR: GROW LASER
local function doGrow()
    -- pakai antrean roll milik game; kalau Busy/NoPendingRoll ya di-skip sendiri
    pcall(function() GrowRoll.StartUpgradeRoll({ priority = -10, autoRoll = true }) end)
end

------------------------------------------------------------ FITUR: SELL
local function doSell()
    local data = rep.Data
    local inv = data.Inventory; if type(inv) ~= "table" then return end
    local batch = {}
    for _, it in pairs(inv) do
        if type(it) == "table" and it.ItemType == "Potato" and not it.IsFavorite then
            local protected, sellable, income = false, true, 0
            pcall(function() if ItemUtils.IsProtected then protected = ItemUtils.IsProtected(it) end end)
            pcall(function() if ItemUtils.IsSellable then sellable = ItemUtils.IsSellable(it) end end)
            pcall(function() income = ItemUtils.GetIncome(it) or 0 end)
            if (not protected) and sellable and income < CONFIG.SellIncomeBelow then
                batch[#batch + 1] = it   -- elemen = tabel item (sesuai .Item di menu Sell game)
            end
        end
    end
    if #batch > 0 then
        pcall(function() RB.SellItems:FireServer(batch) end)
    end
end

------------------------------------------------------------ FITUR: REBIRTH
local function doRebirth()
    local data = rep.Data
    local cost = Rebirth.GetNextCost(data)      -- number; non-number = sudah max
    if type(cost) == "number" and (tonumber(data.Cash) or 0) >= cost then
        pcall(function() RB.PerformRebirth:FireServer() end)
    end
end

------------------------------------------------------------ FITUR: POTION
local function doPotion()
    local data = rep.Data
    local inv = data.Inventory; if type(inv) ~= "table" then return end
    local active = data.ActivePotionEndsAt or {}
    local now = os.time()
    local seen = {}  -- satu konsumsi per TIPE per putaran (jangan bakar stack)
    for _, it in pairs(inv) do
        if type(it) == "table" and it.ItemType == "Potion" and it.UUID and not seen[it.Key] then
            local endsAt = active[it.Key]
            if (not endsAt) or (tonumber(endsAt) or 0) <= now then
                seen[it.Key] = true
                pcall(function() RB.ConsumePotion:InvokeServer(it.UUID) end)
                task.wait(0.25)
            end
        end
    end
end

------------------------------------------------------------ FITUR: COLLECT CASH
local function doCollect()
    -- Panen cash dgn MENYENTUH part CollectTouch tiap tile di Floor1/Floor2.Slots
    -- (server deteksi Touched -> kredit cash tile itu). GRATIS.
    -- JANGAN pakai zona AllCollect: itu gamepass "Collect All [PERMANENT]" ->
    -- tanpa gamepass malah memunculkan prompt beli Robux (Rp90.000), bukan panen.
    local plot = myPlot(); if not plot then return end
    for _, fn in ipairs({ "Floor1", "Floor2" }) do
        local f = plot:FindFirstChild(fn)
        local slots = f and f:FindFirstChild("Slots")
        if slots then
            for _, slot in ipairs(slots:GetChildren()) do
                if not alive() then return end
                local ct = slot:FindFirstChild("CollectTouch")
                if ct and ct:IsA("BasePart") then
                    local h = hrp(); if not h then return end
                    h.CFrame = CFrame.new(ct.Position + Vector3.new(0, 2, 0))
                    task.wait(0.18)   -- cukup utk memicu Touched di server
                end
            end
        end
    end
end

------------------------------------------------------------ FITUR: TOWER (experimental)
local function doTower()
    local data = rep.Data
    local st = data.Tower
    if st and (tonumber(st.RunsToday) or 0) >= ((Config.Towers and Config.Towers.MaxDailyRuns) or 50) then
        return  -- jatah harian habis
    end
    -- sudah di dalam run? pastikan auto nyala
    if st and st.CurrentRun and st.CurrentRun.Fighters and next(st.CurrentRun.Fighters) ~= nil then
        pcall(function() RB.SetTowerAuto:InvokeServer(true) end)
        return
    end
    -- rakit tim dari fighter yg lolos CanFight
    local team = {}
    local okF, fighters = pcall(function() return ItemUtils.GetOwnedFighters(data) end)
    if okF and type(fighters) == "table" then
        for _, f in ipairs(fighters) do
            local can = false
            pcall(function() can = ItemUtils.CanFight(f, data) end)
            if can and f.UUID then
                team[#team + 1] = f.UUID
                if #team >= TEAM_SIZE then break end
            end
        end
    end
    if #team == 0 then return end
    pcall(function() RB.StartTower:InvokeServer(CONFIG.TowerId, team) end)
    task.wait(1.0)
    pcall(function() RB.SetTowerAuto:InvokeServer(true) end)
end

------------------------------------------------------------ LOOP
-- Loop fisik: tugas yg butuh karakter (pull -> place -> collect), berurutan
task.spawn(function()
    while alive() do
        if CONFIG.AutoPull       then pcall(doPullSweep) end
        if CONFIG.AutoPlaceBest  then pcall(doPlaceBest)  end
        if CONFIG.AutoCollectCash then pcall(doCollect)   end
        task.wait(CONFIG.PhysPause)
    end
end)

-- Loop grow: cepat & tak gerakkan karakter
task.spawn(function()
    while alive() do
        if CONFIG.AutoGrowLaser then pcall(doGrow) end
        task.wait(CONFIG.GrowInterval)
    end
end)

-- Loop ekonomi: sell / rebirth / potion
task.spawn(function()
    while alive() do
        if CONFIG.AutoSell    then pcall(doSell)    end
        if CONFIG.AutoRebirth then pcall(doRebirth) end
        if CONFIG.AutoPotion  then pcall(doPotion)  end
        task.wait(CONFIG.EconInterval)
    end
end)

-- Loop tower (opsional)
task.spawn(function()
    while alive() do
        if CONFIG.AutoTower then pcall(doTower) end
        task.wait(5.0)
    end
end)

print("[PaP] BUILD 2026-12-25a | jalan | pull="..tostring(CONFIG.AutoPull)
    .." grow="..tostring(CONFIG.AutoGrowLaser).." sell="..tostring(CONFIG.AutoSell)
    .." rebirth="..tostring(CONFIG.AutoRebirth).." collect="..tostring(CONFIG.AutoCollectCash)
    .." potion="..tostring(CONFIG.AutoPotion).." tower="..tostring(CONFIG.AutoTower))
-- @MOZEFRAME-EOF@
