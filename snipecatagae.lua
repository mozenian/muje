-- chop_automarket.lua  ("FLB Snipe")
-- Auto-SNIPE pet di Market "Chop a Tree and Grow an Egg": beli pet yang income/detik
-- >= ambang (default 1sx) selama harga <= budget (default 200 Points/"purple coin").
-- Dibangun dari protokol TERUKUR live (bukan tebakan). Ada GUI + webhook Discord
-- saat target kebeli.
--
-- Protokol Market (remote EggGame.Remotes.Market, RemoteFunction) -- terukur live:
--   list : Market:InvokeServer("list","Pet",currency,tier,page)
--          -> { ok=true, code="List", entries={...}, page=N, pages=M }
--          currency = "Points" (purple coin) atau "Cash". tier WAJIB satu nilai
--          ("Celestial"/"Cosmic"/...); CSV "Celestial,Cosmic" ditolak code="Bad".
--          page 1-based. Argumen salah -> code="Bad" (bukan error).
--   buy  : Market:InvokeServer("buy", entry.Id, entry.Currency, entry.Price)
--          -> { ok=true, code="Bought" } sukses; { ok=false, code="Gone" } kalau
--          listing sudah keburu dibeli orang (listing murah DIPEREBUTKAN, sering
--          "Gone" dalam hitungan milidetik -> wajib beli SEGERA saat ketemu, tanpa
--          jeda). code "Poor"=points kurang, "Later"=kena throttle sesaat.
--   Tiap entry: { Name, Tier, Mutation ("A+B+C.." / "Normal"), Giant (angka),
--                 XP, Price, Currency, Id ("userId_hash"), Seller, EndsAt, Mine }
--   Income/detik TIDAK ada di entry -- dihitung client persis seperti game:
--     Config.petIncome(Tier, Mutation, Giant, Name)  (urutan dari MarketMenu).
--     = Income[Tier] * SpeciesIncome * mutasi.IncomeMultiplier * giantScale(Giant).
--   Purple coin = atribut LP "TimePoints" (token currency-nya "Points").
--
-- Catatan ukuran pasar (terukur ~240 listing Points): maksimum income ~$75Qi/dtk;
-- 1sx (1e21) itu godroll Cosmic (stack mutasi + Giant besar) -> JARANG tapi ADA,
-- kadang dijual < 300 Points. Jadi bot ini idle sampai deal langka itu muncul.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")
local LP = Players.LocalPlayer

-- Guard: kalau bukan game-nya (tak ada EggGame.Remotes.Market), diam saja.
local EggGame = ReplicatedStorage:FindFirstChild("EggGame")
local Remotes = EggGame and EggGame:FindFirstChild("Remotes")
local MarketRemote = Remotes and Remotes:FindFirstChild("Market")
local okCfg, Config2 = pcall(function() return require(EggGame:WaitForChild("Config", 5)) end)
if not (MarketRemote and MarketRemote:IsA("RemoteFunction") and okCfg and type(Config2) == "table" and Config2.petIncome) then
    warn("[FLB Snipe] bukan game Chop-a-Tree atau Market/Config tak ketemu -> script berhenti.")
    return
end

-- ===== Konfigurasi (dari panel/getgenv; tabel default dilewati, tiap kunci ada fallback) =====
local CFG = (type(getgenv) == "function" and type(getgenv().MozeAutoMarketConfig) == "table")
    and getgenv().MozeAutoMarketConfig or {}

local function num(v) return (type(v) == "number" and v == v) and v or 0 end
local function toNum(v, d) v = tonumber(v); return (v and v == v) and v or d end

-- Parser income: terima angka (1e21) atau string bersufiks ("1sx","1oc",...).
local SUFFIX = { K = 1e3, M = 1e6, B = 1e9, T = 1e12, Qa = 1e15, Qi = 1e18,
    Sx = 1e21, Sp = 1e24, Oc = 1e27, No = 1e30, De = 1e33 }
local function parseIncome(v)
    if type(v) == "number" then return v end
    if type(v) == "string" then
        local n, suf = v:match("^%s*([%d%.]+)%s*(%a*)%s*$")
        n = tonumber(n)
        if n then
            if suf == "" then return n end
            for k, mult in pairs(SUFFIX) do
                if k:lower() == suf:lower() then return n * mult end
            end
        end
    end
    return nil
end

-- Aturan tawar: {income/detik minimal, harga maks (Points)}. Pet yang income-nya
-- lebih tinggi boleh ditebus lebih mahal (makin bagus pet, makin berani bayar).
local function normalizeBids(raw)
    if type(raw) ~= "table" or #raw == 0 then return nil end
    local out = {}
    for _, r in ipairs(raw) do
        local inc = parseIncome(r.income or r[1])
        local price = tonumber(r.maxPrice or r.price or r[2])
        if inc and price then out[#out + 1] = { inc, price } end
    end
    if #out == 0 then return nil end
    table.sort(out, function(a, b) return a[1] > b[1] end) -- income desc
    return out
end

-- WEBHOOK: ditaruh di sini biar jalan langsung. PERINGATAN: siapa pun yang baca
-- berkas ini bisa lihat URL-nya. Kalau berkas diupload publik, lebih aman isi lewat
-- getgenv().MozeAutoMarketConfig.Webhook dan kosongkan default di bawah.
local DEFAULT_WEBHOOK = "https://discord.com/api/webhooks/1582925099156242503/1GqFZAzPuOEzg2_bxNXshpys4dhYSShXOBcnfHcj4VfleytyjxrZ2tcytC6UAZHn-Uyk"

-- Aturan tawar default: income >= 1e23 sampai 1000 Points, 1sx+ (1e21) sampai 300.
-- Dukung juga kunci lama CFG.Budget/MinIncome (jadi satu aturan) kalau CFG.Bids kosong.
local defaultBids = normalizeBids(CFG.Bids)
if not defaultBids then
    if CFG.Budget or CFG.MinIncome then
        defaultBids = { { parseIncome(CFG.MinIncome) or 1e21, toNum(CFG.Budget, 200) } }
    else
        defaultBids = { { 1e23, 1000 }, { 1e21, 300 } }
    end
end

local S = {
    on = CFG.Aktif ~= false,                              -- toggle, DEFAULT NYALA: mati hanya kalau config kirim Aktif=false
    bids = defaultBids,                                    -- {income, hargaMaks} diurut income desc
    currency = tostring(CFG.Currency or "Points"),         -- mata uang listing yang dipindai
    tiers = (type(CFG.Tiers) == "table" and #CFG.Tiers > 0) and CFG.Tiers or { "Cosmic", "Celestial" },
    maxPages = toNum(CFG.MaxHalaman, 3),                    -- kedalaman scan per tier
    rest = toNum(CFG.JedaSiklus, 1),                       -- jeda antar siklus scan penuh (detik)
}

-- Harga maks yang berani dibayar utk income segini (aturan income-tertinggi yang cocok).
-- nil = tak ada aturan cocok -> jangan beli.
local function maxBidFor(inc)
    for _, r in ipairs(S.bids) do
        if inc >= r[1] then return r[2] end
    end
    return nil
end
local WEBHOOK = tostring(CFG.Webhook or DEFAULT_WEBHOOK)
local DEBUG = CFG.Debug ~= false

-- Aman di-run ulang: loop & GUI lama dimatikan saat script dimuat lagi (token generasi).
S._gen = {}
_G.MozeAutoMarketGen = S._gen
_G.MozeAutoMarket = S -- handle instance aktif (buat toggle dari panel/luar & debug)
local function alive() return _G.MozeAutoMarketGen == S._gen end

local function log(...) if DEBUG then print("[FLB Snipe]", ...) end end
local function fmtCash(n)
    local ok, r = pcall(Config2.formatCash, n)
    return ok and r or tostring(n)
end

-- Ringkas aturan tawar jadi teks, mis. "1Oc+<=600P  1Sx+<=300P".
local function bidsText()
    local parts = {}
    for _, r in ipairs(S.bids) do
        parts[#parts + 1] = (fmtCash(r[1]):gsub("^%$", "")) .. "+<=" .. r[2] .. "P"
    end
    return table.concat(parts, "  ")
end

print(("[FLB Snipe] BUILD 2026-12-17g | on=%s | bids=[%s] | tiers=%s | webhook=%s")
    :format(tostring(S.on), bidsText(), table.concat(S.tiers, ","),
        (WEBHOOK ~= "" and "ada" or "-")))

-- ===== Hitung income/detik persis seperti game =====
local function incomeOf(e)
    local ok, r = pcall(Config2.petIncome, e.Tier, e.Mutation, e.Giant, e.Name)
    return (ok and type(r) == "number") and r or 0
end

-- ===== Remote wrappers =====
local function fetchList(tier, page)
    -- "Later" = throttle sesaat -> tunggu lalu ulang (maks 3x).
    for _ = 1, 3 do
        local ok, res = pcall(function()
            return MarketRemote:InvokeServer("list", "Pet", S.currency, tier, page)
        end)
        if ok and type(res) == "table" then
            if res.code == "Later" then task.wait(1.1) else return res end
        else
            task.wait(0.4)
        end
    end
    return nil
end

local function tryBuy(e)
    local ok, res = pcall(function()
        return MarketRemote:InvokeServer("buy", e.Id, e.Currency, e.Price)
    end)
    if ok and type(res) == "table" then return res.ok == true, tostring(res.code) end
    return false, "err"
end

-- ===== Webhook Discord (cuma saat sukses beli) =====
local reqFn = (syn and syn.request) or (http and http.request) or http_request
    or (type(request) == "function" and request) or nil
local webhookOk = (reqFn ~= nil and WEBHOOK ~= "")

local function sendWebhook(e, income)
    if not webhookOk then return end
    local payload = {
        username = "FLB Snipe",
        embeds = { {
            title = "Target kebeli!",
            color = 5763719, -- hijau Discord
            fields = {
                { name = "Pet", value = tostring(e.Name), inline = true },
                { name = "Tier", value = tostring(e.Tier), inline = true },
                { name = "Income/dtk", value = fmtCash(income), inline = true },
                { name = "Harga", value = tostring(e.Price) .. " P", inline = true },
                { name = "Giant", value = tostring(e.Giant or 0), inline = true },
                { name = "Mutasi",
                  value = (type(e.Mutation) == "string" and e.Mutation ~= "" and e.Mutation ~= "Normal")
                      and e.Mutation or "-", inline = false },
            },
            footer = { text = "Akun: " .. LP.Name },
        } },
    }
    local body = HttpService:JSONEncode(payload)
    pcall(reqFn, {
        Url = WEBHOOK, Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = body,
    })
end

-- ===== Statistik + anti beli-ganda =====
local stat = { scanned = 0, bought = 0, last = "idle", attempts = {} }
S.stat = stat -- biar bisa dibaca dari luar (panel/debug)

-- triedRecently cuma MEMERIKSA; markTried menandai. Dipisah supaya kode "Busy"/"Later"
-- (server sibuk sesaat) TIDAK ikut ditandai -> target langka boleh dicoba lagi siklus depan.
local function triedRecently(id)
    local t = stat.attempts[id]
    return t and (os.clock() - t < 6)
end
local function markTried(id) stat.attempts[id] = os.clock() end

local function pruneAttempts()
    local now = os.clock()
    for id, t in pairs(stat.attempts) do
        if now - t > 30 then stat.attempts[id] = nil end
    end
end

-- ===== Satu siklus scan: temukan target -> beli SEGERA =====
local function scanOnce()
    for _, tier in ipairs(S.tiers) do
        for page = 1, S.maxPages do
            if not S.on then return end
            local res = fetchList(tier, page)
            if not (res and res.ok and type(res.entries) == "table") then break end
            for _, e in ipairs(res.entries) do
                if not S.on then return end
                stat.scanned = stat.scanned + 1
                if not e.Mine and type(e.Price) == "number" and e.Price > 0 then
                    local inc = incomeOf(e)
                    local cap = maxBidFor(inc) -- harga maks utk income segini (nil = lewati)
                    if cap and e.Price <= cap and not triedRecently(e.Id) then
                        -- modal minim: cuma beli kalau punya cukup points
                        if num(LP:GetAttribute("TimePoints")) >= e.Price then
                            local okBuy, code = tryBuy(e) -- beli tanpa jeda (adu cepat sniper lain)
                            if okBuy then
                                markTried(e.Id)
                                stat.bought = stat.bought + 1
                                stat.last = ("BELI %s %s/dtk @%dP"):format(e.Name, fmtCash(inc), e.Price)
                                log(stat.last)
                                sendWebhook(e, inc)
                                task.wait(0.4) -- beri napas; beli beruntun langsung kena "Busy"
                            elseif code == "Busy" or code == "Later" then
                                -- server sibuk sesaat: JANGAN markTried, coba lagi nanti
                                stat.last = "server sibuk (" .. code .. "), ulang"
                                task.wait(0.4)
                            else -- Gone / Bad / dll: tandai biar tak diulang terus
                                markTried(e.Id)
                                stat.last = ("gagal %s: %s"):format(e.Name, code)
                                log(stat.last)
                                if code == "Poor" then return end -- points habis, stop siklus
                            end
                        end
                    end
                end
            end
            if page >= (res.pages or 1) then break end
            task.wait(0.3)
        end
    end
    pruneAttempts()
end

-- ===== Loop utama =====
task.spawn(function()
    while alive() do
        if S.on then
            local ok, err = pcall(scanOnce)
            if not ok then log("scan error:", err) end
        end
        task.wait(S.rest)
    end
end)

-- ===================== GUI =====================
local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

-- Buang GUI lama (kalau script dimuat ulang) biar tak menumpuk.
for _, host in ipairs({ (gethui and gethui()) or nil, game:GetService("CoreGui") }) do
    if host then
        for _, nm in ipairs({ "FLBSnipeUI", "MozeAutoMarketUI" }) do -- nama baru + lama
            local old = host:FindFirstChild(nm)
            if old then old:Destroy() end
        end
    end
end

local gui = Instance.new("ScreenGui")
gui.Name = "FLBSnipeUI"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
pcall(function()
    if typeof(syn) == "table" and syn.protect_gui then syn.protect_gui(gui) end
    gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")
end)
if not gui.Parent then gui.Parent = game:GetService("CoreGui") end

local main = mk("Frame", {
    Size = UDim2.fromOffset(250, 236),
    Position = UDim2.new(0, 20, 0.5, -118),
    BackgroundColor3 = Color3.fromRGB(28, 24, 34),
    BorderSizePixel = 0,
    Active = true,
}, gui)
mk("UICorner", { CornerRadius = UDim.new(0, 10) }, main)
mk("UIStroke", { Color = Color3.fromRGB(120, 90, 160), Thickness = 1.5 }, main)

local bar = mk("Frame", {
    Size = UDim2.new(1, 0, 0, 30),
    BackgroundColor3 = Color3.fromRGB(52, 42, 66),
    BorderSizePixel = 0,
}, main)
mk("UICorner", { CornerRadius = UDim.new(0, 10) }, bar)
mk("TextLabel", {
    Size = UDim2.new(1, -36, 1, 0),
    Position = UDim2.fromOffset(10, 0),
    BackgroundTransparency = 1,
    Text = "FLB Snipe",
    TextColor3 = Color3.fromRGB(238, 230, 248),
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
btnClose.MouseButton1Click:Connect(function() gui:Destroy() end)

-- Tombol toggle lebar
local bToggle = mk("TextButton", {
    Size = UDim2.new(1, -20, 0, 30),
    Position = UDim2.fromOffset(10, 38),
    BackgroundColor3 = Color3.fromRGB(120, 56, 56),
    Text = "",
    TextColor3 = Color3.fromRGB(245, 240, 248),
    Font = Enum.Font.GothamBold,
    TextSize = 13,
}, main)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, bToggle)

-- Baris dengan label + tombol - / +
local function adjustRow(y, labelFn, dec, inc)
    local lbl = mk("TextLabel", {
        Size = UDim2.fromOffset(150, 26),
        Position = UDim2.fromOffset(10, y),
        BackgroundColor3 = Color3.fromRGB(44, 38, 54),
        BorderSizePixel = 0,
        Text = "",
        TextColor3 = Color3.fromRGB(230, 224, 240),
        Font = Enum.Font.GothamMedium,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, main)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, lbl)
    mk("UIPadding", { PaddingLeft = UDim.new(0, 8) }, lbl)
    local function smallBtn(x, txt, fn)
        local b = mk("TextButton", {
            Size = UDim2.fromOffset(26, 26),
            Position = UDim2.fromOffset(x, y),
            BackgroundColor3 = Color3.fromRGB(70, 58, 90),
            Text = txt,
            TextColor3 = Color3.fromRGB(255, 255, 255),
            Font = Enum.Font.GothamBold,
            TextSize = 16,
        }, main)
        mk("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
        b.MouseButton1Click:Connect(fn)
        return b
    end
    smallBtn(168, "-", dec)
    smallBtn(214, "+", inc)
    return lbl, labelFn -- labelFn dikembalikan (Instance tak boleh dititipi field sembarang)
end

local refresh -- fwd

-- Dua baris aturan tawar (tier income tertinggi dulu). Tombol -/+ ubah harga maks ±50.
local function bidLabel(i)
    return (fmtCash(S.bids[i][1]):gsub("^%$", "")) .. "+  <= " .. S.bids[i][2] .. " P"
end

local lblBid1, fnBid1 = adjustRow(74,
    function() return bidLabel(1) end,
    function() S.bids[1][2] = math.max(1, S.bids[1][2] - 50); refresh() end,
    function() S.bids[1][2] = S.bids[1][2] + 50; refresh() end)

local lblBid2, fnBid2
if S.bids[2] then
    lblBid2, fnBid2 = adjustRow(106,
        function() return bidLabel(2) end,
        function() S.bids[2][2] = math.max(1, S.bids[2][2] - 50); refresh() end,
        function() S.bids[2][2] = S.bids[2][2] + 50; refresh() end)
end

local status = mk("TextLabel", {
    Size = UDim2.new(1, -20, 0, 84),
    Position = UDim2.fromOffset(10, 142),
    BackgroundColor3 = Color3.fromRGB(18, 15, 22),
    BorderSizePixel = 0,
    Text = "",
    TextColor3 = Color3.fromRGB(205, 198, 220),
    Font = Enum.Font.Code,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
    TextWrapped = true,
}, main)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, status)
mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingTop = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }, status)

refresh = function()
    bToggle.Text = "Auto Buy: " .. (S.on and "ON" or "OFF")
    bToggle.BackgroundColor3 = S.on and Color3.fromRGB(56, 120, 70) or Color3.fromRGB(120, 56, 56)
    lblBid1.Text = fnBid1()
    if lblBid2 then lblBid2.Text = fnBid2() end
    status.Text = ("points: %s\nscan: %d  beli: %d\nwebhook: %s\n%s"):format(
        (fmtCash(num(LP:GetAttribute("TimePoints"))):gsub("^%$", "")),
        stat.scanned, stat.bought,
        webhookOk and "ON" or "OFF (tak ada http)",
        stat.last)
end

bToggle.MouseButton1Click:Connect(function()
    S.on = not S.on
    if S.on then stat.last = "scanning..." end
    refresh()
end)

-- Geser panel lewat drag di bar
local dragging, dragStart, startPos = false, nil, nil
bar.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
        dragging = true; dragStart = i.Position; startPos = main.Position
    end
end)
bar.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
        dragging = false
    end
end)
UserInputService.InputChanged:Connect(function(i)
    if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
        local d = i.Position - dragStart
        main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
    end
end)

task.spawn(function()
    while gui.Parent do refresh(); task.wait(1) end
end)
refresh()

print("[FLB Snipe] GUI siap. Auto Buy " .. (S.on and "NYALA otomatis" or "MATI, toggle untuk mulai") .. ".")
