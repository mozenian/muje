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
--   pungut/feed/take/hatch/upgrade : ProximityPrompt (BuyPrompt/EggPrompt/HatchPrompt/
--           UpgradePrompt) -> fireproximityprompt(prompt). Terbukti ada di executor.
--   home/placeegg/placepet : cukup JALAN ke base (pen/incubator); server auto-maju.
--   train : sama seperti chop -> diam + AutoSwing di pohon berdiri terdekat (BELUM diuji).
--
-- Gerak pakai PathfindingService + Humanoid:MoveTo (jalan normal) -- TANPA teleport/tween.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local LP = Players.LocalPlayer


local CFG = (type(getgenv) == "function" and type(getgenv().MozeAutoTutorialConfig) == "table")
    and getgenv().MozeAutoTutorialConfig or {}
local DEBUG = CFG.Debug ~= false          -- log langkah (default ON biar mudah debug)
local STEP_TIMEOUT = tonumber(CFG.StepTimeout) or 25 -- detik maks per step sebelum retry/skip
local TOTAL_TIMEOUT = tonumber(CFG.TotalTimeout) or 420

local function log(...) if DEBUG then print("[AutoTut]", ...) end end

-- ===== util =====
local function char() return LP.Character end
local function hum() local c = char() return c and c:FindFirstChildOfClass("Humanoid") end
local function hrp() local c = char() return c and c:FindFirstChild("HumanoidRootPart") end
local function step() return LP:GetAttribute("TutorialStep") end
local function num(v) return (type(v) == "number" and v == v) and v or 0 end

-- base = titik tengah incubator milikku (pen). Fallback: cari model Pen milikku.
local function baseAnchor()
    local sum, n = Vector3.zero, 0
    for _, m in ipairs(workspace:GetDescendants()) do
        if m:IsA("Model") and m.Name:match("Incubator") then
            local owner = m:GetAttribute("OwnerUserId") or m:GetAttribute("Owner")
            if owner == LP.UserId then
                sum = sum + m:GetPivot().Position
                n = n + 1
            end
        end
    end
    if n > 0 then return sum / n end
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
                while os.clock() - tw < 2 do
                    local hp = hrp()
                    if not hp then break end
                    if (hp.Position - wp.Position).Magnitude < 4 then break end
                    if (hp.Position - pos).Magnitude <= reachDist then return true end
                    task.wait(0.07)
                end
            end
        else
            h:MoveTo(pos) -- navmesh gagal -> lurus, re-path iterasi berikut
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

-- ===== driver per-step =====
local function handle(s, base)
    equipAxe()

    -- Pohon tutorial masih berdiri -> tebang (step "Chop"/sejenis).
    if myTree() then chopMyTree(); return end

    -- Buah tumbang -> pungut (BuyPrompt "Pick up"), dekat posisiku.
    if LP:GetAttribute("CarriedFruit") == nil and firePrompt("BuyPrompt", "pick", hrp() and hrp().Position, 60) then return end

    if s == "Feed" and firePrompt("EggPrompt", "feed", base, 45) then return end
    if s == "Take" and firePrompt("EggPrompt", "take", base, 45) then return end
    if s == "Hatch" and firePrompt("HatchPrompt", "hatch", base, 45) then return end
    if s == "Upgrade" and firePrompt("UpgradePrompt", nil, base, 45) then return end

    if s == "Train" then
        -- latih: tebang pohon berdiri terdekat pakai mekanik sama (diam + AutoSwing).
        local t = nearestStandingTree()
        if t then
            autoChop(t, 10)
        elseif base then
            walkTo(base, 10)
        end
        setAutoSwing(false)
        return
    end

    -- Home / PlaceEgg / PlacePet / lainnya: cukup jalan ke base, server auto-maju.
    if base then walkTo(base, 10) end
    -- fallback umum: coba picu prompt apa pun yang relevan di sekitar base.
    firePrompt("EggPrompt", nil, base, 30)
end

-- ===== main =====
local function run()
    if step() == nil then
        log("sudah lewat tutorial, lanjut.")
        return true
    end
    log("mulai auto-tutorial. step =", step(), "| BatCooldown =", BAT_COOLDOWN)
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
