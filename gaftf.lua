--[[ Trial Tower Kaitun — Grow a Fruit to Fight  (1x execute)
  Tujuan: auto-spam Trial Tower untuk farm SHARD (mata uang tower). TANPA leveling.
  Strategi (pilihan user): mulai dari blok tertinggi yg bisa di-start, naik terus
  sambil bunuh semua, bertarung SAMPAI MATI, lalu restart otomatis. Shard aman karena
  server mengkredit tiap lantai beres (event "gagnee" -> attribute TrialShards).

  INTI = punch basic (jalan TANPA buah -> aman untuk akun bot). BONUS = jurus fruit
  (Z/X/C/V) dipakai otomatis kalau akun kebetulan punya buah.

  SEMUA TERUKUR LANGSUNG DI GAME:
   - Combat client-authoritative: Combat tool punya RemoteEvent "Server".
     punch = Server:FireServer("Coup", combo, {musuh...}, isLast, false). Server hitung
     damage dari STAT kita (BUKAN instant-kill, HP musuh server-side, rate di-throttle).
     Musuh di-tag CollectionService "Ennemi".
   - Trial: FireServer("demarrer", floorAwalBlok) / FireServer("sortir").
     Event server->client: debut, manche, combat, restants(<n>), gagnee{shards}, boss, fin{raison}.
   - START WAJIB dekat Workspace.Map.TrialTower.Entree (ada cek jarak server).
   - Shard/lantai = 1.045^(floor-1), lantai boss (kelipatan 5) x3.
   - Jurus (kalau ada buah): keys Z,X,C,V = moves 1..4; Fox Fire 225 / Triple Tail 330
     (base, x mult), Awakening = -50% damage + heal 40% (dipakai utk survive).
]]

local Players            = game:GetService("Players")
local ReplicatedStorage  = game:GetService("ReplicatedStorage")
local CollectionService  = game:GetService("CollectionService")
local UserInputService   = game:GetService("UserInputService")
local VIM                = game:GetService("VirtualInputManager")
local RunService         = game:GetService("RunService")
local Lighting           = game:GetService("Lighting")
local UGS                = UserSettings():GetService("UserGameSettings")
local LP                 = Players.LocalPlayer

local FruitSystem = ReplicatedStorage:WaitForChild("FruitSystem")
local Trial       = FruitSystem:WaitForChild("Remotes"):WaitForChild("Trial")
local Hud         = FruitSystem:WaitForChild("Remotes"):WaitForChild("Hud") -- upgrade stat via InvokeServer("stat",{id,n})
local okTC, TrialConfig = pcall(function() return require(FruitSystem:WaitForChild("TrialConfig")) end)
local okFC, FruitConfig = pcall(function() return require(FruitSystem:WaitForChild("FruitConfig")) end)

-- ===== bersihkan instance lama kalau script dijalankan ulang =====
if _G.TrialKaitun then
    _G.TrialKaitun.alive = false
    for _, c in ipairs(_G.TrialKaitun.conns or {}) do pcall(function() c:Disconnect() end) end
    if _G.TrialKaitun.gui then pcall(function() _G.TrialKaitun.gui:Destroy() end) end
end
local H = { alive = true, conns = {} }
_G.TrialKaitun = H

-- ===== konfigurasi (default; bisa diubah lewat GUI) =====
-- CATATAN: atas permintaan user, fitur inti default NYALA (bukan mati) — ini bot 1x-execute
-- langsung kerja. Semua tetap punya saklar di panel.
local S = {
    auto       = true,        -- saklar utama: langsung farming saat dieksekusi
    useMoves   = true,        -- pakai jurus kalau akun punya buah (no-op kalau tak ada)
    manualFloor= nil,         -- nil = auto (blok tertinggi); angka = paksa start di floor itu
    hitRange   = 60,          -- radius kumpul target utk 1 pukulan
    fly        = true,        -- HOVER di atas musuh (dipakai HANYA kalau godmode OFF)
    hoverHeight= 20,          -- tinggi hover di atas gerombolan (TERUKUR 20 = hit kena + no dmg)
    godmode    = true,        -- MaxHealth 1e6 + pin -> serap SEMUA damage. TERUKUR 0 mati di tanah,
                              -- server terima HP 1e6 tanpa kick (record 21->33 sesi uji). Boss tiap
                              -- kelipatan 5 punya serangan lethal >=MaxHealth ~8 dtk setelah wave
                              -- mulai -> cuma lewat kalau DPS bunuh boss <8 dtk (auto-stat naikkan).
                              -- JANGAN digabung hover: reposisi hover keluar batas arena = force-kill.
    godMaxHealth= 1000000,
    fpsBoost   = true,        -- setting ringan bawaan game (Potato + sembunyikan plot/efek + mute)
                              -- + quality Roblox serendah mungkin. TANPA hapus instance (biar NPC/
                              -- toko/HRP tak rusak — pelajaran dari boost game lain).
    autoRedeem = true,        -- redeem semua code di daftar saat start (server tolak yg invalid/expired)
    -- Codes:InvokeServer(code) -> {ok,message}. TAMBAH code baru di sini saat rilis.
    -- Valid per 2026-12-23: 100MEMBERS/500MEMBERS/TRIALS/1000MEMBERS (server yg validasi).
    codes      = { "100MEMBERS", "500MEMBERS", "TRIALS", "1000MEMBERS" },
    autoStat   = true,        -- belanja PointsStats otomatis ke statTargets (seimbang)
    statTargets= { "Combat", "Fruit", "Defense" }, -- fokus: DPS punch + DPS jurus + survive
}
H.cfg = S -- expose utk kontrol eksternal / debug
local STAT_MAX = 3000

-- ===== state =====
local inRun       = false
local combatPhase = false
local curFloor    = 0
local runCount    = 0
local sessionBase = LP:GetAttribute("TrialShards") or 0  -- shard saat script mulai
local lastFin     = 0
local dbg         = {}  -- log event/aksi utk diagnosa
local function log(s) dbg[#dbg+1] = string.format("%.1f %s", os.clock() % 1000, s); if #dbg > 20 then table.remove(dbg, 1) end; H.dbg = dbg end

-- ===== util =====
local function char() return LP.Character end
local function hrpOf() local c = char(); return c and c:FindFirstChild("HumanoidRootPart") end
local function humOf() local c = char(); return c and c:FindFirstChildOfClass("Humanoid") end

-- blok start tertinggi yg valid dari TrialRecord (start harus (f-1)%5==0 dan <= record+1)
local function highestStart()
    local rec = LP:GetAttribute("TrialRecord") or 0
    local cand = math.floor(rec / 5) * 5 + 1
    if cand > rec + 1 then cand = cand - 5 end
    return math.max(1, cand)
end

-- belanja PointsStats ke statTargets secara SEIMBANG (selalu isi stat target yg nilainya
-- paling kecil & belum mentok). Poin datang dari naik level saat clear lantai -> makin kuat.
local autoStatBusy = false
local function autoStat()
    if not S.autoStat or autoStatBusy then return end
    autoStatBusy = true
    local guard = 0
    while H.alive and (LP:GetAttribute("PointsStats") or 0) > 0 and guard < 300 do
        guard = guard + 1
        local pick, pickVal
        for _, id in ipairs(S.statTargets) do
            local cur = LP:GetAttribute("Stat_" .. id) or 0
            if cur < STAT_MAX and (not pickVal or cur < pickVal) then pick, pickVal = id, cur end
        end
        if not pick then break end
        local pts = LP:GetAttribute("PointsStats") or 0
        local add = math.min(pts, 10) -- batch 10 biar seimbang & hemat panggilan
        local ok = pcall(function() return Hud:InvokeServer("stat", { pick, add }) end)
        if not ok then task.wait(0.3) end
        task.wait(0.12)
    end
    autoStatBusy = false
end

local function entrancePos()
    local tt = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("TrialTower")
    local e  = tt and tt:FindFirstChild("Entree")
    return e and e:GetPivot().Position or nil
end

local function tpEntrance()
    local hrp = hrpOf()
    local ep  = entrancePos()
    if hrp and ep then
        hrp.CFrame = CFrame.new(ep + Vector3.new(0, 5, 0))
        return true
    end
    return false
end

-- TP ke entrance lalu PASTIKAN benar-benar sampai (<25 stud) sebelum demarrer.
-- Pasca-respawn karakter sering masih dipindah server; tanpa ini demarrer gagal -> dobel.
local function ensureAtEntrance()
    local ep = entrancePos(); if not ep then return false end
    for _ = 1, 8 do
        local hrp = hrpOf()
        if hrp then
            if (hrp.Position - ep).Magnitude < 25 then return true end
            hrp.CFrame = CFrame.new(ep + Vector3.new(0, 5, 0))
        end
        task.wait(0.25)
    end
    return false
end

-- Combat tool bisa di Character (equipped) atau Backpack. Ambil remote "Server"-nya.
local function combatRemote()
    local c = char() and char():FindFirstChild("Combat") or LP.Backpack:FindFirstChild("Combat")
    if not c then return nil end
    local hb = c:FindFirstChild("HitboxSettings1")
    return hb and hb:FindFirstChild("Server"), c
end

local function equipCombat()
    local hum = humOf()
    local c   = (char() and char():FindFirstChild("Combat")) or LP.Backpack:FindFirstChild("Combat")
    if hum and c and c.Parent ~= char() then pcall(function() hum:EquipTool(c) end) end
end

-- kumpulkan musuh ter-tag "Ennemi" dlm radius; balikan daftar, terdekat, jaraknya, centroid
local function gatherTargets(range)
    local hrp = hrpOf()
    if not hrp then return {}, nil, nil, nil end
    local t, cx, cy, cz, n = {}, 0, 0, 0, 0
    local nearest, nd
    for _, m in ipairs(CollectionService:GetTagged("Ennemi")) do
        local r = m.PrimaryPart or m:FindFirstChild("HumanoidRootPart")
        local h = m:FindFirstChildOfClass("Humanoid")
        if r and h and h.Health > 0 and m:IsDescendantOf(workspace) then
            local d = (r.Position - hrp.Position).Magnitude
            if d < range then
                t[#t + 1] = m; cx = cx + r.Position.X; cy = cy + r.Position.Y; cz = cz + r.Position.Z; n = n + 1
            end
            if not nd or d < nd then nd = d; nearest = r end
        end
    end
    local centroid = n > 0 and Vector3.new(cx / n, cy / n, cz / n) or nil -- 3D (utk hover)
    return t, nearest, nd, centroid
end

-- ===== jurus (kalau punya buah) =====
local MOVE_KEYS = { Enum.KeyCode.Z, Enum.KeyCode.X, Enum.KeyCode.C, Enum.KeyCode.V } -- moves 1..4
local MOVE_CD   = { 5, 8, 12, 45 } -- fallback; coba baca dari FruitConfig
do
    if okFC and FruitConfig and FruitConfig.Fruits then
        local fr = FruitConfig.Fruits[LP:GetAttribute("Fruit") or ""]
        if fr and fr.moves then
            for i = 1, 4 do if fr.moves[i] and fr.moves[i].cd then MOVE_CD[i] = fr.moves[i].cd end end
        end
    end
end
local lastCast = { 0, 0, 0, 0 }
local function pressKey(key)
    VIM:SendKeyEvent(true, key, false, game); task.wait(0.03); VIM:SendKeyEvent(false, key, false, game)
end
-- cast 1 jurus yg sudah off-cooldown. Prioritas V (Awakening: -50% dmg + heal) lalu Z,X,C.
local function castMove(faceTo)
    if not (S.useMoves and LP:GetAttribute("Fruit")) then return end
    local hrp = hrpOf(); if not hrp then return end
    if faceTo then
        pcall(function()
            hrp.CFrame = CFrame.lookAt(hrp.Position, Vector3.new(faceTo.X, hrp.Position.Y, faceTo.Z))
        end)
    end
    local now = os.clock()
    for _, i in ipairs({ 4, 1, 3, 2 }) do -- V dulu, lalu Z, C, X (X=dash, paling akhir)
        if now - lastCast[i] >= MOVE_CD[i] + 0.3 then
            lastCast[i] = now
            pressKey(MOVE_KEYS[i])
            return
        end
    end
end

-- apakah kita benar-benar DI DALAM arena? arena di langit (Y~3000), overworld Y~5-20.
-- KRUSIAL: jangan sentuh musuh "Ennemi" overworld sebelum server TP kita ke arena,
-- karena TP ke musuh overworld = keluar batas tower = run langsung berakhir.
local function inArena()
    local hrp = hrpOf()
    return hrp ~= nil and hrp.Position.Y > 500
end

-- hover aktif hanya kalau fly ON DAN godmode OFF (godmode tempur di tanah; hover+godmode mematikan)
local function flyActive() return S.fly and not S.godmode end

-- HOVER STABIL: anchor HRP di titik hover biar DIAM (tak geter/jatuh), dan hanya reposisi
-- kalau gerombolan geser >8 stud. Anchored = gravitasi tak menarik, tak pernah mencelup ke
-- jangkauan melee -> HP aman. Posisi tetap replikasi ke server jadi pukulan tetap diterima.
local lastHover = nil
local function moveToAttack(centroid)
    local hrp = hrpOf()
    if not (hrp and centroid) then return end
    if flyActive() then
        local target = centroid + Vector3.new(0, S.hoverHeight, 0)
        if not lastHover or (target - lastHover).Magnitude > 8 then
            hrp.CFrame = CFrame.new(target)
            lastHover = target
        end
        hrp.Anchored = true -- DIAM di udara
    else
        hrp.Anchored = false
        hrp.CFrame = CFrame.new(centroid + Vector3.new(0, 3, 0))
    end
end

-- lepas anchor (saat antar-wave, keluar run, atau auto mati) biar bisa gerak/jatuh normal
local function unhover()
    local hrp = hrpOf()
    if hrp and hrp.Anchored then hrp.Anchored = false end
    lastHover = nil
end

-- GODMODE: set MaxHealth gede + pin Health tiap frame. Simpan max asli utk dipulihkan saat OFF.
local origMaxHealth = nil
local function applyGod()
    local hum = humOf(); if not hum then return end
    if S.godmode then
        if not origMaxHealth and hum.MaxHealth > 0 and hum.MaxHealth < S.godMaxHealth then
            origMaxHealth = hum.MaxHealth
        end
        if hum.MaxHealth ~= S.godMaxHealth then hum.MaxHealth = S.godMaxHealth end
        if hum.Health < S.godMaxHealth then hum.Health = S.godMaxHealth end
    end
end
-- pulihkan MaxHealth ke nilai asli saat godmode dimatikan (server juga mengoreksi saat respawn)
local function restoreMax()
    local hum = humOf()
    if hum and origMaxHealth then
        hum.MaxHealth = origMaxHealth
        if hum.Health > origMaxHealth then hum.Health = origMaxHealth end
    end
    origMaxHealth = nil
end

-- ===== FPS BOOST =====
-- Pakai SETTING RINGAN BAWAAN GAME (attribute LocalPlayer yg dibaca lokal utk rendering) +
-- quality Roblox. SENGAJA TANPA hapus/ClearAllChildren instance: boost agresif di game lain
-- terbukti menghapus NPC/toko/HumanoidRootPart. Set attribute ke nilai sama = no-op (tak flicker).
local fpsOrig = nil
local function applyFps()
    -- bawaan game: Potato + sembunyikan plot & efek skill (diri + orang lain) + mute
    pcall(function() LP:SetAttribute("Qualite", 0) end)            -- 0 = Potato (materi polos, nyaris tanpa efek)
    pcall(function() LP:SetAttribute("CacherPlots", true) end)     -- sembunyikan pohon/buah plot pemain lain
    pcall(function() LP:SetAttribute("CacherEffetsMiens", true) end)
    pcall(function() LP:SetAttribute("CacherEffetsAutres", true) end)
    pcall(function() LP:SetAttribute("VolMusique", 0) end)
    pcall(function() LP:SetAttribute("VolEffets", 0) end)
    -- simpan kondisi asli (sekali) utk dipulihkan saat boost dimatikan
    if not fpsOrig then
        fpsOrig = { q = UGS.SavedQualityLevel, shadows = Lighting.GlobalShadows, fx = {} }
        for _, e in ipairs(Lighting:GetChildren()) do
            if e:IsA("PostEffect") then fpsOrig.fx[e] = e.Enabled end
        end
    end
    -- quality render Roblox serendah mungkin + matikan bayangan & efek pasca-proses
    pcall(function() UGS.SavedQualityLevel = Enum.SavedQualitySetting.QualityLevel1 end)
    pcall(function() Lighting.GlobalShadows = false end)
    for _, e in ipairs(Lighting:GetChildren()) do
        if e:IsA("PostEffect") then pcall(function() e.Enabled = false end) end
    end
end
-- pulihkan tampilan normal (hanya level Roblox/Lighting; attribute game dibiarkan — itu setelan game)
local function restoreFps()
    if not fpsOrig then return end
    pcall(function() UGS.SavedQualityLevel = fpsOrig.q end)
    pcall(function() Lighting.GlobalShadows = fpsOrig.shadows end)
    for e, v in pairs(fpsOrig.fx) do pcall(function() e.Enabled = v end) end
end

-- ===== AUTO REDEEM CODE =====
-- Codes:InvokeServer(code) -> {ok=bool, message=str}. ok=true berhasil. Server punya cooldown
-- ("Please wait a moment...") -> ulang. Jeda 2,5 dtk antar-code TERUKUR cukup hindari rate limit.
-- Code invalid/expired ditolak aman (tak error). Jalan sekali per sesi; bisa dipicu ulang manual.
local redeemRunning = false
local redeemStatus  = "Redeem Codes"
local function redeemAll()
    if redeemRunning then return end
    redeemRunning = true
    local cr = FruitSystem:FindFirstChild("Remotes") and FruitSystem.Remotes:FindFirstChild("Codes")
    local baru, total = 0, #S.codes
    if cr then
        for _, code in ipairs(S.codes) do
            if not H.alive then break end
            local tries = 0
            while tries < 5 and H.alive do
                tries = tries + 1
                local ok, res = pcall(function() return cr:InvokeServer(code) end)
                local msg = (ok and type(res) == "table" and res.message) or ""
                local good = (ok and type(res) == "table" and res.ok) == true
                local low = tostring(msg):lower()
                if low:find("wait") or low:find("moment") then
                    task.wait(2.5) -- kena cooldown server, tunggu & ulang
                else
                    if good then baru = baru + 1; log("code OK " .. code) end
                    break
                end
            end
            task.wait(2.5) -- jeda antar-code
        end
    end
    redeemStatus = string.format("Redeem: +%d/%d", baru, total)
    log(redeemStatus)
    redeemRunning = false
    return baru, total
end

-- ===== serang satu siklus =====
local function attackOnce()
    if not inArena() then
        task.wait(0.2) -- belum di-TP ke arena; JANGAN serang apa pun (hindari musuh overworld)
        return
    end
    equipCombat()
    local tg, nearest, nd, centroid = gatherTargets(S.hitRange)
    if #tg == 0 then
        unhover() -- tak ada target dekat: lepas anchor biar bisa gerak/jatuh normal
        -- di arena tapi tak ada dlm radius: dekati musuh arena terdekat (cap <400, jgn lintas-peta)
        if nearest and nd and nd > 12 and nd < 400 then
            local hrp = hrpOf()
            if hrp then hrp.CFrame = CFrame.new(nearest.Position + Vector3.new(0, flyActive() and S.hoverHeight or 3, 0)) end
            task.wait(0.1)
        else
            task.wait(0.2) -- jeda antar-wave / intro
        end
        return
    end
    castMove(centroid)
    local srv = combatRemote()
    if not srv then task.wait(0.2); return end
    -- kombo 5 pukul; re-gather + re-hover tiap pukul (target segar + tetap mengambang)
    for c = 1, 5 do
        local tg2, _, _, cen2 = gatherTargets(S.hitRange)
        if #tg2 == 0 then break end
        moveToAttack(cen2 or centroid)
        pcall(function() srv:FireServer("Animation", "Combo" .. c) end)
        pcall(function() srv:FireServer("Coup", c, tg2, c == 5, false) end)
        if not (H.alive and S.auto and inRun) then break end
        task.wait(0.12)
    end
end

-- ===== listener event Trial =====
table.insert(H.conns, Trial.OnClientEvent:Connect(function(t, d)
    if t == "debut" then
        inRun = true; combatPhase = false
        curFloor = (okTC and TrialConfig.floor and d and d.etage) and TrialConfig.floor(d.etage, 1) or curFloor
        log("debut etage=" .. tostring(d and d.etage))
    elseif t == "manche" then
        combatPhase = false
    elseif t == "combat" then
        combatPhase = true
    elseif t == "gagnee" then
        curFloor = curFloor + 1
        log("gagnee floor->" .. curFloor)
    elseif t == "boss" then
        combatPhase = true
    elseif t == "fin" then
        inRun = false; combatPhase = false; lastFin = os.clock()
        log("fin raison=" .. tostring(d and d.raison))
    end
end))

-- belanja stat tiap PointsStats bertambah (naik level saat clear lantai)
table.insert(H.conns, LP:GetAttributeChangedSignal("PointsStats"):Connect(function()
    if S.autoStat and (LP:GetAttribute("PointsStats") or 0) > 0 then task.spawn(autoStat) end
end))
task.spawn(autoStat) -- habiskan poin yg sudah ada saat start

-- FPS boost: terapkan saat start (kalau nyala) + jaga tiap 3 dtk (tangkap efek baru di arena)
if S.fpsBoost then applyFps() end
task.spawn(function()
    while H.alive do
        if S.fpsBoost then applyFps() end
        task.wait(3)
    end
end)

-- Auto redeem semua code sekali saat start (non-blok; tak ganggu farming)
if S.autoRedeem then task.spawn(redeemAll) end

-- ===== loop utama =====
task.spawn(function()
    while H.alive do
        if not S.auto then
            unhover() -- auto mati: jangan tinggalkan karakter membeku di udara
            task.wait(0.3)
        elseif not inRun then
            unhover() -- run selesai/mati: lepas anchor sebelum respawn & TP entrance
            -- WAJIB tunggu karakter respawn & HIDUP penuh dulu. Ini yg menghilangkan
            -- "demarrer dobel": dulu kita nembak demarrer saat masih mati -> gagal -> retry.
            local hum = humOf()
            if not (hum and hum.Health > 0 and hrpOf()) then
                task.wait(0.4)
            else
                equipCombat()
                autoStat()          -- pakai poin yg nambah dari naik level (sebelum masuk)
                if not ensureAtEntrance() then task.wait(0.4) end
                task.wait(0.3)
                local sf = S.manualFloor or highestStart()
                log("demarrer " .. sf)
                Trial:FireServer("demarrer", sf)
                runCount = runCount + 1
                local t0 = os.clock()
                repeat task.wait(0.2) until inRun or os.clock() - t0 > 7 or not (H.alive and S.auto)
                if not inRun then task.wait(1.2) end -- start gagal (jauh/invalid), coba lagi
            end
        else
            attackOnce()
        end
    end
end)

-- ===== GUI =====
local gui = Instance.new("ScreenGui")
gui.Name = "TrialKaitun_Panel"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
pcall(function() gui.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
if not gui.Parent then gui.Parent = LP:WaitForChild("PlayerGui") end
H.gui = gui

local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

local panel = mk("Frame", {
    Size = UDim2.fromOffset(234, 382), Position = UDim2.fromScale(0.012, 0.24),
    BackgroundColor3 = Color3.fromRGB(18, 20, 28), BorderSizePixel = 0, Active = true, Draggable = true,
}, gui)
mk("UICorner", { CornerRadius = UDim.new(0, 10) }, panel)
mk("UIStroke", { Color = Color3.fromRGB(90, 180, 255), Thickness = 1.5 }, panel)
mk("TextLabel", {
    Size = UDim2.new(1, -16, 0, 26), Position = UDim2.fromOffset(8, 6), BackgroundTransparency = 1,
    Font = Enum.Font.GothamBold, Text = "TRIAL TOWER KAITUN", TextColor3 = Color3.fromRGB(120, 210, 255),
    TextSize = 14, TextXAlignment = Enum.TextXAlignment.Left,
}, panel)

local function tcolor(on) return on and Color3.fromRGB(40, 130, 70) or Color3.fromRGB(120, 40, 45) end
local function wideBtn(y, txt)
    return mk("TextButton", {
        Size = UDim2.new(1, -16, 0, 26), Position = UDim2.fromOffset(8, y),
        BackgroundColor3 = Color3.fromRGB(60, 60, 70), BorderSizePixel = 0,
        Font = Enum.Font.GothamSemibold, Text = txt, TextColor3 = Color3.fromRGB(235, 235, 240), TextSize = 13,
    }, panel)
end

local bAuto   = wideBtn(36, "")
local bGod    = wideBtn(66, "")
local bFps    = wideBtn(96, "")
local bFly    = wideBtn(126, "")
local bMoves  = wideBtn(156, "")
local bStat   = wideBtn(186, "")
local bRedeem = wideBtn(216, "Redeem Codes") -- klik = redeem ulang semua code sekarang
local bFloorD = mk("TextButton", { Size = UDim2.fromOffset(30, 26), Position = UDim2.fromOffset(8, 246),
    BackgroundColor3 = Color3.fromRGB(60, 60, 70), BorderSizePixel = 0, Font = Enum.Font.GothamBold,
    Text = "-", TextColor3 = Color3.fromRGB(235, 235, 240), TextSize = 16 }, panel)
local bFloor  = mk("TextButton", { Size = UDim2.new(1, -16 - 64, 0, 26), Position = UDim2.fromOffset(42, 246),
    BackgroundColor3 = Color3.fromRGB(45, 48, 58), BorderSizePixel = 0, Font = Enum.Font.GothamSemibold,
    Text = "", TextColor3 = Color3.fromRGB(235, 235, 240), TextSize = 12 }, panel)
local bFloorU = mk("TextButton", { Size = UDim2.fromOffset(30, 26), Position = UDim2.new(1, -38, 0, 246),
    BackgroundColor3 = Color3.fromRGB(60, 60, 70), BorderSizePixel = 0, Font = Enum.Font.GothamBold,
    Text = "+", TextColor3 = Color3.fromRGB(235, 235, 240), TextSize = 16 }, panel)

local status = mk("TextLabel", {
    Size = UDim2.new(1, -16, 0, 96), Position = UDim2.fromOffset(8, 278), BackgroundColor3 = Color3.fromRGB(12, 13, 18),
    BorderSizePixel = 0, Font = Enum.Font.Code, Text = "", TextColor3 = Color3.fromRGB(180, 230, 255),
    TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true,
}, panel)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, status)
mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingTop = UDim.new(0, 4) }, status)

local function refreshBtns()
    bAuto.Text  = "Auto: " .. (S.auto and "ON" or "OFF"); bAuto.BackgroundColor3 = tcolor(S.auto)
    bGod.Text   = "GODMODE: " .. (S.godmode and "ON" or "OFF"); bGod.BackgroundColor3 = tcolor(S.godmode)
    bFps.Text   = "FPS Boost: " .. (S.fpsBoost and "ON" or "OFF"); bFps.BackgroundColor3 = tcolor(S.fpsBoost)
    -- hover dimatikan godmode -> tampilkan status efektif biar tak bingung
    bFly.Text   = "Fly (hover " .. S.hoverHeight .. "): " .. (S.godmode and "OFF (god)" or (S.fly and "ON" or "OFF"))
    bFly.BackgroundColor3 = tcolor(S.fly and not S.godmode)
    bMoves.Text = "Pakai Jurus: " .. (S.useMoves and "ON" or "OFF"); bMoves.BackgroundColor3 = tcolor(S.useMoves)
    bStat.Text  = "Auto Stat (C/F/D): " .. (S.autoStat and "ON" or "OFF"); bStat.BackgroundColor3 = tcolor(S.autoStat)
    bRedeem.Text = redeemRunning and "Redeem... (tunggu)" or redeemStatus
    bFloor.Text = S.manualFloor and ("Floor: " .. S.manualFloor) or ("Floor: Auto (" .. highestStart() .. ")")
end
bAuto.MouseButton1Click:Connect(function() S.auto = not S.auto; refreshBtns() end)
bGod.MouseButton1Click:Connect(function()
    S.godmode = not S.godmode
    if S.godmode then unhover() else restoreMax() end -- nyala: pastikan tak nyangkut anchor; mati: pulihkan max
    refreshBtns()
end)
bFps.MouseButton1Click:Connect(function()
    S.fpsBoost = not S.fpsBoost
    if S.fpsBoost then applyFps() else restoreFps() end
    refreshBtns()
end)
bMoves.MouseButton1Click:Connect(function() S.useMoves = not S.useMoves; refreshBtns() end)
bFly.MouseButton1Click:Connect(function() S.fly = not S.fly; refreshBtns() end)
bStat.MouseButton1Click:Connect(function()
    S.autoStat = not S.autoStat; refreshBtns()
    if S.autoStat then task.spawn(autoStat) end
end)
bRedeem.MouseButton1Click:Connect(function() task.spawn(redeemAll) end) -- redeem ulang manual
bFloor.MouseButton1Click:Connect(function() S.manualFloor = nil; refreshBtns() end) -- klik tengah = balik Auto
bFloorD.MouseButton1Click:Connect(function()
    local base = S.manualFloor or highestStart(); S.manualFloor = math.max(1, base - 5); refreshBtns()
end)
bFloorU.MouseButton1Click:Connect(function()
    local base = S.manualFloor or highestStart(); S.manualFloor = base + 5; refreshBtns()
end)
refreshBtns()

-- update status 0.5s
local lastShards, lastT = sessionBase, os.clock()
local rateShown = 0
table.insert(H.conns, RunService.Heartbeat:Connect(applyGod)) -- pin godmode tiap frame (no-op kalau OFF)
task.spawn(function()
    while H.alive and gui.Parent do
        local cur = LP:GetAttribute("TrialShards") or sessionBase
        local gained = cur - sessionBase
        local dt = os.clock() - lastT
        if dt >= 5 then
            rateShown = ((cur - lastShards) / dt) * 60
            lastShards, lastT = cur, os.clock()
        end
        refreshBtns() -- label tombol ikut berubah walau S diubah lewat kode/config panel (bukan klik)
        local hum = humOf()
        local fr  = LP:GetAttribute("Fruit")
        status.Text = string.format(
            "Run: %d   Floor: %s\nShard sesi: +%d  (%d)  ~%.0f/min\nHP: %s   Buah: %s\nStat C/F/D: %d/%d/%d  Poin: %d\nLvl: %s",
            runCount,
            inRun and tostring(curFloor) or (S.auto and "(mulai...)" or "-"),
            gained, cur, rateShown,
            hum and tostring(math.floor(hum.Health)) .. "/" .. tostring(math.floor(hum.MaxHealth)) or "-",
            fr and (tostring(fr)) or "punch",
            LP:GetAttribute("Stat_Combat") or 0, LP:GetAttribute("Stat_Fruit") or 0, LP:GetAttribute("Stat_Defense") or 0,
            LP:GetAttribute("PointsStats") or 0,
            tostring(LP:GetAttribute("Niveau"))
        )
        task.wait(0.5)
    end
end)

print("[Trial Kaitun] jalan. Record=" .. tostring(LP:GetAttribute("TrialRecord"))
    .. " Shards=" .. tostring(LP:GetAttribute("TrialShards"))
    .. " | start-floor auto=" .. highestStart()
    .. " | buah=" .. tostring(LP:GetAttribute("Fruit")) .. ". Nyalakan 'Auto' di panel.")
