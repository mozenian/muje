-- chop_autotutorial.lua
-- Auto-selesaikan tutorial "Chop a Tree and Grow an Egg" lalu lanjut (mis. auto-trade).
-- Dibangun dari REKAMAN pemain asli (bukan tebakan). Urutan step terekam:
--   Chop -> (pungut buah) -> Home -> Feed -> Take -> PlaceEgg -> Hatch -> PlacePet
--   -> Upgrade -> Train -> selesai (TutorialStep = nil)
--
-- Mekanisme terukur (DIKOREKSI 2026-12-17 dari uji live, bukan tebakan):
--   chop  : kapak di-tag EggGameAxe, BUKAN EggGameBat -> BatSwingClient TIDAK
--           menangani kapak. Menembak Remotes.BatSwing langsung DITOLAK (terukur:
--           5x BatSwing jarak 2 stud = HP tetap 3). Chop MURNI server-side lewat
--           fitur auto-swing: set atribut LP "AutoSwing"=true + kapak dipegang +
--           karakter DIAM menghadap pohon dalam ~5 stud -> server menebang ~1 dtk.
--           KUNCI: karakter WAJIB berhenti jalan. MoveTo ke posisi pohon bikin
--           karakter terus nabrak batang (status jalan) dan server tak pernah menebang.
--           Pohon tutorial: tag FruitTree, atribut OnlyFor==UserId, State "Standing".
--   pungut/feed/take/hatch : ProximityPrompt (BuyPrompt/EggPrompt/HatchPrompt) ->
--           fireproximityprompt(prompt). Terbukti ada di executor; Hatch sudah diuji live.
--   home : bawa buah KELUAR zona chop dgn JALAN (travel DIBLOKIR server saat bawa buah --
--           itu arti "RUN OUT WITH YOUR FRUIT"). Keluar zona ~65 stud -> buah secured ->
--           step maju. JANGAN teleport di sini (ditolak). Lihat walkHome.
--   travel ke base (step non-Home) : Remotes.Travel:FireServer("Base") = teleport bawaan
--           (jalur asli UI.TravelButtons; melewati gate UI yg bikin firesignal gagal diam).
--   upgrade : Remotes.TrainUpgrade:FireServer() TANPA argumen -> TrainingLevel 1->2,
--           step->Train (TERBUKTI live 2026-12-17). Bukan prompt.
--   train : latih di Plot-ku Base.Training.TrainingSpot -> diam + AutoSwing (bukan pohon).
--           Gate BUKAN Force>=900 (di Force=3511 masih "Train"); perlu latihan AKTIF
--           BERKELANJUTAN sampai tick training server melewatinya. Loop sampai step=nil.
--           TERBUKTI SELESAI live (mozeacx2, Force 3511->19651 -> TutorialStep=nil).
--   placeegg/placepet : TERBUKTI live 2026-12-17. Tak ada remote place/drop; penempatan
--           = `tool:Activate()` (aktivasi Tool NATIVE, direplikasi server tanpa RemoteEvent --
--           dari kode game PlayerScripts.EggTapClient). Server menaruh di pen asal pemain
--           DEKAT pusat pen (gate Config.Tutorial.PenInside=14; 18 stud gagal, 6 stud sukses).
--           Jadi: equip item -> jalan ke dalam ~7 stud pusat pen (part Plate) -> :Activate().
--
-- Gerak pakai PathfindingService + Humanoid:MoveTo (jalan normal) -- TANPA teleport/tween.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local LP = Players.LocalPlayer

-- Remote upgrade latihan (step Upgrade). TrainUpgrade:FireServer() tanpa argumen.
local REMOTES = ReplicatedStorage:FindFirstChild("EggGame") and ReplicatedStorage.EggGame:FindFirstChild("Remotes")
local TRAIN_UPGRADE = REMOTES and REMOTES:FindFirstChild("TrainUpgrade")
-- Travel:FireServer("Base") = teleport ke base (jalur sebenarnya dari UI.TravelButtons).
-- Ini melewati gate UI (u4.Visible) yang bikin firesignal tombol gagal diam-diam.
-- CATATAN: server MENOLAK travel saat masih bawa buah (step Home) -- itu memang desain,
-- Home diselesaikan dengan JALAN keluar zona chop, bukan teleport.
local TRAVEL = REMOTES and REMOTES:FindFirstChild("Travel")


local CFG = (type(getgenv) == "function" and type(getgenv().MozeAutoTutorialConfig) == "table")
    and getgenv().MozeAutoTutorialConfig or {}
local DEBUG = CFG.Debug ~= false          -- log langkah (default ON biar mudah debug)
local STEP_TIMEOUT = tonumber(CFG.StepTimeout) or 8 -- detik tunggu step maju sebelum ulang handle
local TOTAL_TIMEOUT = tonumber(CFG.TotalTimeout) or 420

local function log(...) if DEBUG then print("[AutoTut]", ...) end end

-- ===== util =====
local function char() return LP.Character end
local function hum() local c = char() return c and c:FindFirstChildOfClass("Humanoid") end
local function hrp() local c = char() return c and c:FindFirstChild("HumanoidRootPart") end
local function step() return LP:GetAttribute("TutorialStep") end
local function num(v) return (type(v) == "number" and v == v) and v or 0 end

-- OwnerUserId ada di PLOT (ancestor Plots.PlotN), BUKAN di model Incubator-nya.
-- Telusuri ke atas sampai ketemu atribut OwnerUserId.
local function plotOwnerOf(m)
    local a = m
    while a and a.Parent and a.Parent ~= workspace do
        a = a.Parent
        local o = a:GetAttribute("OwnerUserId")
        if o ~= nil then return o end
    end
    return nil
end

-- base = titik tengah Incubator1..4 di plot milikku (di-cache, tak berubah).
local baseCache
local function baseAnchor()
    if baseCache then return baseCache end
    local sum, n = Vector3.zero, 0
    for _, m in ipairs(workspace:GetDescendants()) do
        if m:IsA("Model") and m.Name:match("^Incubator%d") and plotOwnerOf(m) == LP.UserId then
            sum = sum + m:GetPivot().Position
            n = n + 1
        end
    end
    if n > 0 then baseCache = sum / n return baseCache end
    return nil
end

-- Slot incubator KOSONG milikku yang terdekat (posisi EggSlot kalau ada). Dipakai PlaceEgg.
local function nearestEmptySlot()
    local myHrp = hrp()
    local bestM, bestPos, bestD
    for _, m in ipairs(workspace:GetDescendants()) do
        if m:IsA("Model") and m.Name:match("^Incubator%d") and plotOwnerOf(m) == LP.UserId then
            if not m:FindFirstChild("Egg") then
                local slot = m:FindFirstChild("EggSlot", true)
                local spos = slot and (slot:IsA("Attachment") and slot.WorldPosition or (slot:IsA("BasePart") and slot.Position)) or m:GetPivot().Position
                local d = myHrp and (spos - myHrp.Position).Magnitude or 0
                if not bestD or d < bestD then bestM, bestPos, bestD = m, spos, d end
            end
        end
    end
    return bestM, bestPos
end

-- Titik latih di plot milikku: Plots.PlotN.Base.Training.TrainingSpot (Part).
-- Dipakai step Train -- latihan terjadi DI SINI, bukan di pohon.
local trainCache
local function trainingSpot()
    if trainCache and trainCache.Parent then return trainCache.Position end
    for _, p in ipairs(workspace.Plots:GetChildren()) do
        if p:GetAttribute("OwnerUserId") == LP.UserId then
            local base = p:FindFirstChild("Base")
            local tr = base and base:FindFirstChild("Training")
            local spot = tr and (tr:FindFirstChild("TrainingSpot") or tr:FindFirstChild("TrainingPad"))
            if spot and spot:IsA("BasePart") then trainCache = spot return spot.Position end
        end
    end
    return nil
end

-- ===== gerak jalan normal =====
local function walkTo(pos, reachDist)
    reachDist = reachDist or 8
    local h, myHrp = hum(), hrp()
    if not (h and myHrp and pos) then return false end
    local deadline = os.clock() + 25
    while os.clock() < deadline do
        myHrp = hrp(); h = hum()
        if not (myHrp and h) then return false end
        if (myHrp.Position - pos).Magnitude <= reachDist then return true end
        local path = PathfindingService:CreatePath({ AgentRadius = 3, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 6 })
        local ok = pcall(function() path:ComputeAsync(myHrp.Position, pos) end)
        if ok and path.Status == Enum.PathStatus.Success then
            for _, wp in ipairs(path:GetWaypoints()) do
                if wp.Action == Enum.PathWaypointAction.Jump then h.Jump = true end
                h:MoveTo(wp.Position)
                local tw = os.clock()
                local lastPos, lastChk = myHrp.Position, os.clock()
                while os.clock() - tw < 2 do
                    local hp = hrp()
                    if not hp then break end
                    if (hp.Position - wp.Position).Magnitude < 4 then break end
                    if (hp.Position - pos).Magnitude <= reachDist then return true end
                    -- NYANGKUT -> LONCAT (saran user: nabrak benda, loncat biasanya lolos).
                    -- Cek tiap ~0.4 dtk: gerak < 1 stud = tersangkut.
                    if os.clock() - lastChk > 0.4 then
                        if (hp.Position - lastPos).Magnitude < 1 then h.Jump = true end
                        lastPos, lastChk = hp.Position, os.clock()
                    end
                    task.wait(0.07)
                end
            end
        else
            h:MoveTo(pos); h.Jump = true -- navmesh gagal -> lurus + loncat, re-path iterasi berikut
            task.wait(0.4)
        end
    end
    local hp = hrp()
    return (hp and (hp.Position - pos).Magnitude <= reachDist) or false
end

-- ===== kapak =====
local function equipAxe()
    local c, h = char(), hum()
    if not (c and h) then return end
    if c:FindFirstChildOfClass("Tool") then return end -- sudah dipegang
    local bp = LP:FindFirstChildOfClass("Backpack")
    for _, v in ipairs((bp and bp:GetChildren()) or {}) do
        if v:IsA("Tool") and CollectionService:HasTag(v, "EggGameAxe") then
            h:EquipTool(v); return
        end
    end
end

-- Nyalakan/matikan auto-swing bawaan game. Server yang membaca atribut ini lalu
-- menebang (terbukti: set true -> pohon tumbang ~1 dtk tanpa klik sama sekali).
local function setAutoSwing(on)
    LP:SetAttribute("AutoSwing", on and true or nil)
end

-- ===== tombol Base (travel ke base; TERBUKTI jalan: firesignal Activated -> teleport) =====
-- Step di base (Home/Feed/PlaceEgg/Hatch/dll) butuh ADA di base. Jangan jalan jauh
-- (bikin muter + nyangkut di gerbang) -- pencet tombol "Base" di UI = teleport bawaan game.
local function baseButton()
    local pg = LP:FindFirstChild("PlayerGui")
    local n = pg and pg:FindFirstChild("Travel")
    n = n and n:FindFirstChild("Buttons"); n = n and n:FindFirstChild("Base")
    n = n and n:FindFirstChild("Button")
    return (n and n:IsA("GuiButton")) and n or nil
end

local function pressBase()
    -- UTAMA: fire remote Travel langsung (melewati gate UI yang bikin firesignal gagal diam).
    if TRAVEL then pcall(function() TRAVEL:FireServer("Base") end) end
    local b = baseButton()
    if not b then return TRAVEL ~= nil end
    if type(firesignal) == "function" then
        pcall(function() firesignal(b.MouseButton1Down) end)
        task.wait(0.05)
        pcall(function() firesignal(b.MouseButton1Up) end)
        pcall(function() firesignal(b.Activated) end)   -- game dengar di Activated (1 koneksi)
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

-- Pastikan di base: kalau jauh, pencet Base (teleport game) lalu tunggu sampai.
local function ensureAtBase(base)
    local myHrp = hrp()
    if base and myHrp and (myHrp.Position - base).Magnitude <= 45 then return true end
    if pressBase() then
        local t0 = os.clock()
        repeat task.wait(0.2) until (base and hrp() and (hrp().Position - base).Magnitude <= 45) or os.clock() - t0 > 6
        return true
    end
    if base then return walkTo(base, 12) end -- fallback kalau tombol tak ada
    return false
end

-- Pegang telur (Tool beratribut EggId, mis. "Sand Egg") buat step PlaceEgg.
local function equipEgg()
    local c, h = char(), hum()
    if not (c and h) then return nil end
    local held = c:FindFirstChildOfClass("Tool")
    if held and held:GetAttribute("EggId") ~= nil then return held end
    local bp = LP:FindFirstChildOfClass("Backpack")
    for _, v in ipairs((bp and bp:GetChildren()) or {}) do
        if v:IsA("Tool") and v:GetAttribute("EggId") ~= nil then
            h:EquipTool(v); return v
        end
    end
    return nil
end

-- Pegang pet (Tool beratribut PetSpecies/PetId) buat step PlacePet.
local function equipPet()
    local c, h = char(), hum()
    if not (c and h) then return nil end
    local held = c:FindFirstChildOfClass("Tool")
    if held and (held:GetAttribute("PetSpecies") ~= nil or held:GetAttribute("PetId") ~= nil) then return held end
    local bp = LP:FindFirstChildOfClass("Backpack")
    for _, v in ipairs((bp and bp:GetChildren()) or {}) do
        if v:IsA("Tool") and (v:GetAttribute("PetSpecies") ~= nil or v:GetAttribute("PetId") ~= nil) then
            h:EquipTool(v); return v
        end
    end
    return nil
end

-- Paksa karakter BERHENTI jalan lalu menghadap target (rotasi di tempat saja,
-- posisi tak berubah). Diam = syarat wajib server mau menebang.
local function faceAndHalt(targetPos)
    local h, myHrp = hum(), hrp()
    if not (h and myHrp) then return end
    h:MoveTo(myHrp.Position)              -- batalkan tujuan jalan sebelumnya
    h:Move(Vector3.new(0, 0, 0), false)   -- paksa MoveDirection = 0
    if targetPos then
        myHrp.CFrame = CFrame.lookAt(myHrp.Position, Vector3.new(targetPos.X, myHrp.Position.Y, targetPos.Z))
    end
end

-- Titik berdiri ~dist stud dari batang, di sisi arah karakter sekarang. JANGAN
-- berdiri di dalam batang -> karakter bakal terus nabrak = status jalan = gagal nebang.
local function standpointNear(treePos, dist)
    local myHrp = hrp()
    local from = myHrp and myHrp.Position or treePos
    local dir = Vector3.new(from.X - treePos.X, 0, from.Z - treePos.Z)
    if dir.Magnitude < 0.5 then dir = Vector3.new(0, 0, 1) end
    return Vector3.new(treePos.X, from.Y, treePos.Z) + dir.Unit * (dist or 5)
end

-- ===== penempatan egg/pet ke pen (TERBUKTI live 2026-12-17) =====
-- Mekanik dari kode game sendiri (PlayerScripts.EggTapClient): tap sambil pegang
-- egg/pet -> game panggil `tool:Activate()` (aktivasi Tool NATIVE, direplikasi ke
-- server TANPA RemoteEvent -- itu sebab tak ada FireServer yg ketangkap). Server
-- menaruh egg di pen asal pemain cukup DEKAT pusat pen. Gate = Config.Tutorial.PenInside=14
-- (terukur: berdiri 18 stud GAGAL, 6 stud BERHASIL). :Activate() dari thread executor
-- mereplikasi aktivasi (sama jalur seperti InputEnded di mobile).
local myPlotCache
local function myPlot()
    if myPlotCache and myPlotCache.Parent then return myPlotCache end
    for _, p in ipairs(workspace.Plots:GetChildren()) do
        if p:GetAttribute("OwnerUserId") == LP.UserId then myPlotCache = p return p end
    end
    return nil
end

-- Titik berdiri buat menaruh: kalau pen sudah ada egg -> dekat egg terdekat (terbukti);
-- kalau pen kosong (egg tutorial pertama) -> pusat part Plate = pusat pen.
local function penAnchor()
    local p = myPlot()
    if not p then return nil end
    local hp = hrp()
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

-- Masih ada Tool yang cocok (predikat) di karakter/tas? Dipakai cek "sudah tertaruh".
local function hasItem(check)
    local c = char()
    if c then for _, v in ipairs(c:GetChildren()) do if v:IsA("Tool") and check(v) then return true end end end
    local bp = LP:FindFirstChildOfClass("Backpack")
    for _, v in ipairs((bp and bp:GetChildren()) or {}) do if v:IsA("Tool") and check(v) then return true end end
    return false
end
local function isEgg(t) return t:GetAttribute("EggId") ~= nil end
local function isPet(t) return t:GetAttribute("PetSpecies") ~= nil or t:GetAttribute("PetId") ~= nil end

-- Taruh item di pen: equip -> jalan ke ~7 stud dari pusat pen -> tool:Activate().
-- Berhasil = tool-nya hilang dari karakter/tas (server menyerap jadi Model di folder pen).
local function placeInPen(check, equipFn)
    if not hasItem(check) then return true end
    for _ = 1, 5 do
        if not hasItem(check) then return true end
        local item = equipFn()
        if not item then return not hasItem(check) end
        local anchor = penAnchor()
        if anchor then
            local hp = hrp()
            local stand = anchor + Vector3.new(-6, 0, 0)   -- sedikit menepi biar tak numpuk
            walkTo(Vector3.new(stand.X, hp and hp.Position.Y or stand.Y, stand.Z), 7)
            faceAndHalt(anchor)
        end
        item = equipFn()                                   -- re-equip kalau lepas saat jalan
        if item then pcall(function() item:Activate() end) end
        task.wait(0.8)
    end
    return not hasItem(check)
end

-- ===== pohon =====
local function myTree()
    for _, t in ipairs(CollectionService:GetTagged("FruitTree")) do
        if t:GetAttribute("OnlyFor") == LP.UserId and t:GetAttribute("State") == "Standing" then
            return t
        end
    end
    return nil
end

-- pohon berdiri terdekat (apa pun pemiliknya) -- dipakai step Train.
local function nearestStandingTree()
    local myHrp = hrp()
    if not myHrp then return nil end
    local best, bestD
    for _, t in ipairs(CollectionService:GetTagged("FruitTree")) do
        if t:IsA("Model") and t:GetAttribute("State") == "Standing" then
            local d = (t:GetPivot().Position - myHrp.Position).Magnitude
            if not bestD or d < bestD then best, bestD = t, d end
        end
    end
    return best
end

-- Tebang satu pohon: dekati titik berdiri ~5 stud, BERHENTI, menghadap, lalu
-- biarkan auto-swing bawaan game menebangnya. Pertahankan diam + AutoSwing.
local function autoChop(tree, timeout)
    if not tree then return false end
    local tpos = tree:GetPivot().Position
    equipAxe()
    walkTo(standpointNear(tpos, 5), 2)   -- reach kecil: berhenti SEBELUM batang
    faceAndHalt(tpos)
    equipAxe()
    setAutoSwing(true)
    local t0 = os.clock()
    while tree.Parent and tree:GetAttribute("State") == "Standing" and os.clock() - t0 < (timeout or 14) do
        setAutoSwing(true)
        local hp = hrp()
        -- kalau terdorong menjauh, dekati lagi; kalau sudah dekat pastikan diam + hadap
        if hp and (Vector3.new(hp.Position.X, 0, hp.Position.Z) - Vector3.new(tpos.X, 0, tpos.Z)).Magnitude > 7 then
            walkTo(standpointNear(tpos, 5), 2)
        end
        faceAndHalt(tpos)
        task.wait(0.5)
    end
    local felled = not (tree.Parent and tree:GetAttribute("State") == "Standing")
    log("chop: pohon tumbang?", felled)
    return felled
end

local function chopMyTree()
    local tree = myTree()
    if not tree then return false end
    log("chop: pohon-ku id", tree:GetAttribute("TreeId"), "| jarak",
        hrp() and math.floor((tree:GetPivot().Position - hrp().Position).Magnitude) or "?")
    autoChop(tree, 16)
    setAutoSwing(false)   -- matikan lagi biar tak menebang pohon lain di step berikut
    return true
end

-- Latihan step Train: berdiri di TrainingSpot plot-ku, DIAM + AutoSwing, dan LOOP
-- sampai TutorialStep berubah. KUNCI: gate-nya BUKAN Force>=900 (terukur: di Force=3511
-- step masih "Train"); butuh latihan AKTIF berkelanjutan sampai tick training server
-- melewatinya (terbukti selesai saat Force menanjak jauh). Timeout longgar.
local function trainAtSpot(timeout)
    local spot = trainingSpot()
    if not spot then log("train: TrainingSpot tak ketemu"); return false end
    local startStep = step()
    equipAxe()
    walkTo(spot, 4)
    faceAndHalt(spot)
    equipAxe()
    setAutoSwing(true)
    local t0 = os.clock()
    while step() == startStep and os.clock() - t0 < (timeout or 120) do
        setAutoSwing(true)
        local hp = hrp()
        if hp and (Vector3.new(hp.Position.X, 0, hp.Position.Z) - Vector3.new(spot.X, 0, spot.Z)).Magnitude > 8 then
            walkTo(spot, 4)   -- kalau terdorong menjauh, balik ke titik latih
        end
        faceAndHalt(spot)
        task.wait(0.5)
    end
    setAutoSwing(false)
    local advanced = step() ~= startStep
    log("train: latihan selesai? step", startStep, "->", step())
    return advanced
end

-- Step "Home": bawa buah KELUAR zona chop. Travel DIBLOKIR server selama bawa buah
-- (itu arti banner "RUN OUT WITH YOUR FRUIT"). Begitu keluar zona, buah "secured" dan
-- step maju sendiri (TERUKUR: cukup ~65 stud jalan ke arah base, bukan harus sampai base).
-- Jadi: jalan ke arah base/pen, dan BERHENTI begitu step bukan "Home" lagi.
local function walkHome()
    local dest = baseAnchor()
    if not dest then
        local p = myPlot()
        local plate = p and p:FindFirstChild("Plate")
        dest = plate and plate.Position
    end
    local h = hum()
    if not (dest and h) then return end
    local t0 = os.clock()
    while step() == "Home" and os.clock() - t0 < 25 do
        local hp = hrp()
        if not hp then break end
        local path = PathfindingService:CreatePath({ AgentRadius = 3, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 8 })
        local ok = pcall(function() path:ComputeAsync(hp.Position, dest) end)
        if ok and path.Status == Enum.PathStatus.Success then
            for _, wp in ipairs(path:GetWaypoints()) do
                if step() ~= "Home" then return end       -- buah sudah secured -> stop
                if wp.Action == Enum.PathWaypointAction.Jump then h.Jump = true end
                h:MoveTo(wp.Position)
                local tw = os.clock()
                local lastPos, lastChk = hp.Position, os.clock()
                repeat
                    task.wait(0.1)
                    local now = hrp()
                    if now and os.clock() - lastChk > 0.4 then       -- nyangkut -> loncat
                        if (now.Position - lastPos).Magnitude < 1 then h.Jump = true end
                        lastPos, lastChk = now.Position, os.clock()
                    end
                until (not hrp()) or (hrp().Position - wp.Position).Magnitude < 4
                    or os.clock() - tw > 1.5 or step() ~= "Home"
            end
        else
            h:MoveTo(dest); h.Jump = true; task.wait(0.4)  -- navmesh gagal -> lurus + loncat
        end
    end
end

-- ===== prompt =====
-- Cari ProximityPrompt terdekat (nama cocok + ActionText memuat substr) dalam radius
-- dari titik acuan, jalan ke dalam jangkauannya, lalu picu.
local function firePrompt(wantName, actionSub, nearPos, radius)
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
                    local d = (hrp() and (ppos - hrp().Position).Magnitude) or 0
                    if not bestD or d < bestD then best, bestD = p, d; best = p end
                end
            end
        end
    end
    if not best then return false end
    local part = best.Parent
    local ppos = part:IsA("BasePart") and part.Position or (part:IsA("Attachment") and part.WorldPosition) or part:GetPivot().Position
    log("prompt:", best.Name, "/", best.ActionText, "jalan ke", tostring(ppos))
    walkTo(ppos, math.max(4, best.MaxActivationDistance - 2))
    task.wait(0.2)
    pcall(function() fireproximityprompt(best, math.max(0.1, best.HoldDuration)) end)
    return true
end

-- Buah tumbang MILIKKU di GroundFruits (atribut OnlyFor==UserId). KUNCI: di zona chop ramai
-- buah pemain lain -- BuyPrompt mereka disabled utk kita, dan firePrompt "terdekat" bikin bot
-- SALAH JALAN ke buah orang lain (terbukti live: buahku 15 stud, dia malah ke buah dist 0 milik
-- pemain lain yg promptnya mati). Jadi pungut WAJIB difilter pemilik.
local function myGroundFruit()
    local gf = workspace:FindFirstChild("GroundFruits")
    for _, m in ipairs(gf and gf:GetChildren() or {}) do
        if m:IsA("Model") and m:GetAttribute("OnlyFor") == LP.UserId then return m end
    end
    return nil
end

local function pickMyFruit()
    local fruit = myGroundFruit()
    if not fruit then return false end
    local bp
    for _, d in ipairs(fruit:GetDescendants()) do
        if d:IsA("ProximityPrompt") and d.Name == "BuyPrompt" then bp = d break end
    end
    if not bp then return false end
    log("pungut: buahku", fruit.Name, "jarak", hrp() and math.floor((fruit:GetPivot().Position - hrp().Position).Magnitude) or "?")
    walkTo(fruit:GetPivot().Position, math.max(4, bp.MaxActivationDistance - 2))
    for _ = 1, 6 do
        if LP:GetAttribute("CarriedFruit") ~= nil then return true end
        if not (fruit.Parent and bp.Parent) then return true end
        pcall(function() fireproximityprompt(bp, math.max(0.1, bp.HoldDuration)) end)
        task.wait(0.4)
    end
    return LP:GetAttribute("CarriedFruit") ~= nil
end

-- Picu ProximityPrompt (nama + ActionText) yang ADA DI DALAM plot-ku saja. Lebih aman dari
-- firePrompt generik: di area ramai, nearest-match bisa kena prompt pemain lain yg disabled.
-- Dipakai Feed/Take/Hatch (egg/incubator-ku bisa >45 stud dari pusat base -> radius lama miss).
local function firePromptInMyPlot(wantName, actionSub)
    local p = myPlot()
    if not p then return false end
    local myHrp = hrp()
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
    log("prompt(plot):", best.Name, "/", best.ActionText)
    walkTo(bestPos, math.max(4, best.MaxActivationDistance - 2))
    for _ = 1, 5 do
        pcall(function() fireproximityprompt(best, math.max(0.1, best.HoldDuration)) end)
        task.wait(0.4)
        if not best.Parent then return true end
    end
    return true
end

-- ===== driver per-step =====
-- Step di base -> pulang dulu (tombol/remote Base). Home TIDAK di sini (travel diblokir
-- saat bawa buah; Home diselesaikan dengan JALAN keluar zona -> lihat walkHome).
local BASE_STEPS = { Feed = true, Take = true, PlaceEgg = true, Hatch = true, PlacePet = true, Upgrade = true }

local function handle(s, base)
    equipAxe()

    -- Pohon tutorial masih berdiri -> tebang, lalu LANGSUNG pungut di pass yang sama.
    -- (Dulu return di sini bikin nunggu 25 dtk penuh sebelum memungut -- itu "lama"-nya.)
    if myTree() then
        chopMyTree()
        task.wait(0.6)                                   -- beri waktu buah spawn di GroundFruits
        pickMyFruit()                                    -- pungut buahKU (bukan punya pemain lain)
        return
    end

    -- Home: bawa buah keluar zona chop dengan JALAN (travel diblokir saat bawa buah).
    if s == "Home" then walkHome(); return end

    -- Buah-KU tumbang (tanpa pohon berdiri) -> pungut. Tak ada buahku = lewati (murah).
    if LP:GetAttribute("CarriedFruit") == nil and myGroundFruit() then pickMyFruit(); return end

    -- Train: latih di TrainingSpot plot-ku (DIAM + AutoSwing), loop sampai step maju.
    -- Bukan di pohon. Pulang dulu biar titik latih dekat, lalu latihan berkelanjutan.
    if s == "Train" then
        ensureAtBase(base)
        trainAtSpot(120)
        return
    end

    -- Upgrade: fire TrainUpgrade:FireServer() TANPA argumen (terbukti: TrainingLevel 1->2,
    -- step->Train). Tak perlu di base, tapi pulang dulu tak masalah. Prompt = cadangan.
    if s == "Upgrade" then
        if TRAIN_UPGRADE then
            log("upgrade: TrainUpgrade:FireServer()")
            pcall(function() TRAIN_UPGRADE:FireServer() end)
        else
            firePrompt("UpgradePrompt", nil, base, 45)
        end
        return
    end

    -- Semua step sisanya di base -> teleport pulang dulu (tombol Base = anti muter/nyangkut).
    if BASE_STEPS[s] then ensureAtBase(base) end

    -- PlaceEgg / PlacePet: equip item -> jalan ke dalam pen -> tool:Activate() (terbukti).
    if s == "PlaceEgg" then
        log("PlaceEgg:", placeInPen(isEgg, equipEgg) and "egg masuk pen" or "GAGAL (cek posisi pen)")
        return
    end
    if s == "PlacePet" then
        log("PlacePet:", placeInPen(isPet, equipPet) and "pet masuk pen" or "GAGAL (cek posisi pen)")
        return
    end

    -- Feed/Take/Hatch: prompt pada egg/incubator DI PLOT-KU (bukan nearest yg bisa punya orang).
    if s == "Feed" and firePromptInMyPlot("EggPrompt", "feed") then return end
    if s == "Take" and firePromptInMyPlot("EggPrompt", "take") then return end
    if s == "Hatch" and firePromptInMyPlot("HatchPrompt", "hatch") then return end

    -- Lainnya: sudah di base (ensureAtBase); server auto-maju.
end

-- ===== main =====
local function run()
    if step() == nil then
        log("sudah lewat tutorial, lanjut.")
        return true
    end
    -- Penanda BUILD: kalau log tak menunjukkan baris ini, berarti bot me-load salinan
    -- LAMA dari cache CDN (raw.githubusercontent ~5 mnt) -- rejoin lalu jalankan lagi.
    log("BUILD 2026-12-17d | pungut+hatch filter-pemilik + loncat-kalau-nyangkut + walkHome + StepTimeout=8")
    log("mulai auto-tutorial. step =", step())
    local start = os.clock()
    while step() ~= nil do
        if os.clock() - start > TOTAL_TIMEOUT then
            log("TIMEOUT total. berhenti di step", step())
            return false
        end
        local s = step()
        local base = baseAnchor()
        local tStep = os.clock()
        handle(s, base)
        -- tunggu step berubah (maks STEP_TIMEOUT) sebelum ulang handle
        while step() == s and os.clock() - tStep < STEP_TIMEOUT do task.wait(0.3) end
        if step() == s then
            log("step", s, "belum maju setelah", STEP_TIMEOUT, "dtk -> ulangi")
        else
            log("step maju:", s, "->", step())
        end
    end
    log("TUTORIAL SELESAI (TutorialStep = nil)")
    return true
end

return run()
