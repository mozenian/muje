--[[
=============================================================================
  MOZEFRAME — LOADER TUNGGAL + GERBANG KEY
  Semua game. PlaceId dipetakan ke script lewat PETA di bawah.
=============================================================================

BERKAS INI DIJUAL TERPISAH DARI PAKET UTAMA

MENGGANTIKAN Luaegis (mati 2026-09-09) DAN kaitun_loader.txt sekaligus. Gerbang
key + HWID sekarang milik sendiri di Cloudflare Worker, dan satu berkas ini
melayani ketujuh script.
Buyer market memegang SATU baris ini saja, dan gerbangnya di sini -- bukan di
Luaegis, bukan di panel key lama.

    loadstring(game:HttpGet("<URL berkas ini>"))()

ALURNYA

    berkas ini  --(key + hwid)-->  Worker /cek
                                        |  sah
                                        v
                             Worker /s  --> isi gamingexperienc8.lua
                                        |
                                        v
                                   loadstring, jalan

SOURCE TIDAK IKUT DI BERKAS INI. Yang ada cuma alamat Worker, dan alamat itu
tidak berguna tanpa key. Inilah bedanya dengan raw.githubusercontent: di sana
siapa pun yang tahu URL-nya bisa mengunduh script utuh tanpa key sama sekali.

TIGA HAL YANG SENGAJA TIDAK DIULANG DARI SISTEM LAMA

1. GAGAL JARINGAN TIDAK MENENDANG SIAPA PUN.
   `/verify_login` yang lama memanggil forceRejoin() saat koneksi gagal:
   teleport ke place yang sama -> script jalan lagi -> gagal lagi -> teleport
   lagi. Lingkaran rejoin tanpa ujung, dan bot tidak pernah main. Di sini
   kegagalan jaringan memakai MASA TENGGANG lokal (24 jam sejak cek sukses
   terakhir); lewat itu ia berhenti dengan pesan, bukan menendang.

2. JSONDecode SELALU DI DALAM pcall.
   Yang lama tidak, dan domain kedaluwarsa yang membalas halaman parkir HTML
   berstatus 200 membuatnya meledak di baris decode -- terbaca seperti bug
   script, padahal servernya yang salah.

3. TIDAK MEMUAT UI LIBRARY DULU.
   uilib.lua 467 KB dan diambil dari jaringan. Gerbang harus berdiri sebelum
   ada fetch lain, jadi layar key di bawah dibuat manual dari Instance.new.

CACHE-BUST: tiap pengambilan menambahkan `&r=<os.time()>`. Bukan gaya-gayaan --
tanpa itu perbaikan terlihat "tidak berpengaruh" sampai cache lepas sendiri.
]]

-- =========================================================================
-- YANG PERLU DIISI  <-- dua baris ini saja
--
-- URL_WORKER : alamat workers.dev dari `wrangler deploy -c wrangler_market.toml`
--              TANPA garis miring di ujung.
-- URL_SENDIRI: alamat berkas INI setelah diunggah. Dititipkan lewat
--              queue_on_teleport supaya script pasang diri lagi sesudah hop
--              server. Key-nya tidak ikut dititipkan -- gerbang di bawah
--              membacanya sendiri dari berkas tersimpan.
local URL_WORKER  = "https://mozemarket.fengjiu1122.workers.dev"
local URL_SENDIRI = "https://raw.githubusercontent.com/mozenian/muje/refs/heads/main/gamingexperienc9.lua"

-- =========================================================================
-- PETA PLACE -> SCRIPT
--
-- Nilainya `f=` yang dikirim ke Worker; Worker memetakannya ke kunci KV lewat
-- daftar putih SCRIPT di sana. Nama di sini dan di Worker HARUS sama.
--
-- SATU DUNIA PUNYA BANYAK PLACE. Grow a Garden berjalan di beberapa shard, dan
-- game mengarahkan sendiri ke salah satunya saat masuk -- kalau shard-nya tidak
-- terdaftar, loader berhenti dengan pesan, bukan diam.
--
-- Daftar place terkini bisa diambil dengan:
--   curl "https://develop.roblox.com/v1/universes/<universeId>/places?limit=100"
local PETA = {
    -- Grow a Garden 2
    [97598239454123]  = "w1",
    [73504898027860]  = "w1",
    [77085202503540]  = "w1",
    [133438856880402] = "w1",
    -- Fall Harvest
    [126987765280963] = "w2",
    [129343810645058] = "w2",
    -- Pet Simulator 99
    [8737899170]      = "ps99",
    [16498369169]     = "ps99",
    [17503543197]     = "ps99",
    [140403681187145] = "ps99",
    [130404940988186] = "ps99",
    -- Steal An Egg
    [107778070777162] = "sae",
    -- Fish an Anime RNG
    [74729868188364]  = "faar",
    -- Grow a Garden 1
    [126884695634066] = "gag1",
    [124977557560410] = "gag1",
    -- Trade World
    [129954712878723] = "market",
    -- Anime Dice
    [113290951185459] = "dice",
}

-- Override eksplisit, dipakai tool yang TIDAK terikat PlaceId (harvest, mail).
-- Baris yang dibagikan generator menyetelnya sebelum memanggil loader ini:
--     getgenv().MozeF = "mail"
--     loadstring(game:HttpGet("<loader>"))()
-- Kalau diisi, PETA tidak dilihat sama sekali.
local F = (function()
    local paksa = rawget(getgenv(), "MozeF")
    if type(paksa) == "string" and paksa ~= "" then return paksa end
    return PETA[game.PlaceId]
end)()

-- Masa tenggang saat gerbang tidak bisa memutuskan. 24 jam: cukup panjang untuk
-- menutupi gangguan sesaat, cukup pendek supaya key yang dicabut tidak hidup
-- berhari-hari.
--
-- BATASNYA HARUS DISADARI, JANGAN DIJANJIKAN LEBIH: tenggang ini TIDAK membuat
-- script jalan waktu Worker benar-benar mati. Sourcenya juga ada di Worker,
-- jadi kalau ia tak terjangkau, tidak ada yang bisa dijalankan. Yang ditutupi
-- tenggang cuma kegagalan SEBAGIAN -- /cek gagal sesaat sementara /s masih
-- terlayani. Itu harga dari menahan source di server, dan itu memang disengaja.
-- Masa tenggang saat gerbang tidak bisa MENJAWAB (bukan saat ia menolak).
--
-- Dulu 24 jam karena gerbangnya menumpang VPS yang sering mati. Sekarang ia
-- Cloudflare Worker -- jauh lebih jarang tidak terjangkau, dan jendela 24 jam
-- berarti key yang baru dicabut masih bisa dipakai sehari penuh. 15 menit
-- cukup menutupi gangguan jaringan sesaat di sisi buyer.
--
-- Ini TIDAK menyentuh key kadaluarsa: yang kadaluarsa dijawab TEGAS oleh server
-- ("kadaluarsa"), dan jawaban tegas tidak pernah lewat jalur tenggang.
local TENGGANG = 15 * 60

-- Nama berkasnya SENGAJA tidak diganti walau loader ini bukan cuma market lagi.
-- Buyer Trade World yang sudah aktif akan kehilangan key tersimpannya kalau
-- namanya berubah, dan mereka harus mengetik ulang tanpa alasan.
local BERKAS_KEY = "MozeMarket_Key.txt"
local BERKAS_OK  = "MozeMarket_Ok.txt"

-- =========================================================================
local Players     = game:GetService("Players")
local HttpService = game:GetService("HttpService")

local function beritahu(judul, isi)
    warn("[MOZEFRAME] " .. judul .. " -- " .. isi)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", {
            Title = judul, Text = isi, Duration = 10,
        })
    end)
end

if URL_WORKER == "" then
    return beritahu("Loader belum diisi", "URL_WORKER masih kosong di baris atas.")
end

-- Dicek sebelum menyentuh jaringan sama sekali. Kalau nanti Trade World punya
-- place kedua (seperti GaG1 punya [New Players]), tambahkan di sini -- gejala
-- "script diam saja" jauh lebih mahal daripada satu baris cek.
if not F then
    return beritahu("Place belum terdaftar",
        "PlaceId " .. tostring(game.PlaceId) .. " belum ada di PETA loader. "
        .. "Kalau ini shard baru, tambahkan barisnya.")
end

-- =========================================================================
-- EKSEKUSI ULANG: BUANG YANG LAMA, JANGAN TOLAK YANG BARU
--
-- Alasannya sama seperti di loader utama: penanda "sudah jalan" disimpan di
-- getgenv() yang bertahan melintasi rejoin di banyak executor, jadi menolak
-- eksekusi kedua berarti ikut menolak eksekusi pertama di server baru.
do
    local f = getgenv().MozeMarketStop
    if type(f) == "function" then pcall(f) end
    getgenv().MozeframeGen = (tonumber(getgenv().MozeframeGen) or 0) + 1
end

-- =========================================================================
-- HWID
--
-- Pola yang sama dengan berkas-berkas lama di repo ini. gethwid() tidak ada di
-- semua executor; ClientId dipakai sebagai cadangan -- ia per-instalasi, bukan
-- per-perangkat, jadi install ulang executor memakan satu slot baru. Itu batas
-- yang jujur, bukan sesuatu yang bisa diperbaiki dari sini.
--
-- TIDAK DIPOTONG. Sistem lama memotongnya jadi 10 karakter dan device berbeda
-- bertabrakan jadi satu.
local function ambilHwid()
    local h
    pcall(function() h = gethwid and gethwid() end)
    if type(h) ~= "string" or #h < 4 then
        h = nil
        pcall(function()
            h = game:GetService("RbxAnalyticsService"):GetClientId()
        end)
    end
    if type(h) ~= "string" or #h < 4 then return "" end
    return (string.gsub(h, "%s", ""))
end

local HWID = ambilHwid()
if HWID == "" then
    return beritahu("HWID tidak terbaca",
        "Executor ini tidak menyediakan gethwid maupun ClientId.")
end

-- Yang dipendekkan cuma yang DITAMPILKAN di layar key; yang dikirim ke server
-- tetap utuh.
local HWID_SINGKAT = string.sub(HWID, 1, 16)

-- =========================================================================
-- BERKAS TERSIMPAN
local function bisaTulis()
    return type(writefile) == "function" and type(isfile) == "function"
end

local function baca(nama)
    if not (type(isfile) == "function" and isfile(nama)) then return "" end
    local ok, isi = pcall(readfile, nama)
    if not ok or type(isi) ~= "string" then return "" end
    return (string.gsub(isi, "^%s*(.-)%s*$", "%1"))
end

local function tulis(nama, isi)
    if not bisaTulis() then return end
    pcall(writefile, nama, tostring(isi))
end

local function dalamTenggang()
    local t = tonumber(baca(BERKAS_OK))
    return t ~= nil and (os.time() - t) < TENGGANG
end

-- =========================================================================
-- JARINGAN
local function sandi(s)
    return (string.gsub(tostring(s), "[^%w%-_%.~]", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

local function httpGet(url)
    local req = (syn and syn.request) or (http and http.request) or http_request
        or (fluxus and fluxus.request) or (type(request) == "function" and request)
    if req then
        local ok, res = pcall(req, { Url = url, Method = "GET" })
        if ok and type(res) == "table" then return res.Body, res.StatusCode end
        return nil, nil, tostring(res)
    end
    local ok, isi = pcall(function() return game:HttpGet(url, true) end)
    if ok then return isi, 200 end
    return nil, nil, tostring(isi)
end

-- Semua rute JSON Worker membalas HTTP 200 walau isinya penolakan, justru
-- supaya cabang ini tidak perlu membedakan "ditolak" dari "tidak sampai".
-- Yang sampai selalu bisa di-decode; yang gagal decode berarti bukan Worker
-- kita yang menjawab.
local function jsonGet(jalur, key)
    local galatTerakhir = "tidak diketahui"

    -- Dua percobaan. Pengambilan source di bawah sudah punya percobaan ulang,
    -- dan tanpa yang sama di sini satu gangguan sesaat pada /cek menghentikan
    -- sesi -- padahal Worker-nya sehat.
    for percobaan = 1, 2 do
        local url = URL_WORKER .. jalur
            .. "?key=" .. sandi(key)
            .. "&hwid=" .. sandi(HWID)
            .. "&r=" .. tostring(os.time()) .. tostring(percobaan)

        local badan, _, galat = httpGet(url)
        if type(badan) ~= "string" or badan == "" then
            galatTerakhir = "server tidak terjangkau (" .. tostring(galat) .. ")"
        else
            local ok, data = pcall(function() return HttpService:JSONDecode(badan) end)
            if ok and type(data) == "table" then return data end
            -- Balasan sampai tapi bukan JSON = bukan Worker kita yang menjawab
            -- (halaman parkir, portal wifi, proxy). Mengulang tidak menolong.
            return nil, "balasan bukan JSON: " .. string.gsub(string.sub(badan, 1, 60), "%s+", " ")
        end
        if percobaan < 2 then task.wait(2) end
    end
    return nil, galatTerakhir
end

-- Tiket sekali pakai dari /redeem. Diperlukan karena catatan pendaftaran
-- device butuh beberapa detik untuk terlihat di seluruh jaringan Cloudflare --
-- terukur 2026-09-05: /cek tepat sesudah /redeem masih menjawab
-- "belum_terdaftar". Tanpa tiket, buyer ditolak persis di percobaan
-- pertamanya, yaitu kegagalan yang paling mahal.
local TIKET = nil

-- Sisa hari key, dari balasan server mana pun yang menyebutkannya. Dipakai
-- HANYA untuk ditampilkan di panel Status script market -- key-nya sendiri
-- tidak pernah dikirim ke sana.
local SISA_HARI = nil

-- =========================================================================
-- LAYAR KEY
--
-- Dibuat manual, bukan lewat uilib: lihat alasan nomor 3 di kepala berkas.
local function layarKey(pesanAwal)
    local gui = Instance.new("ScreenGui")
    gui.Name = "MozeMarketKey"
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true

    local terpasang = false
    pcall(function()
        if gethui then gui.Parent = gethui(); terpasang = true end
    end)
    if not terpasang then
        pcall(function() gui.Parent = game:GetService("CoreGui"); terpasang = true end)
    end
    if not terpasang then
        gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
    end

    local kotak = Instance.new("Frame")
    kotak.Size = UDim2.new(0, 360, 0, 296)
    kotak.Position = UDim2.new(0.5, -180, 0.5, -148)
    kotak.BackgroundColor3 = Color3.fromRGB(24, 24, 27)
    kotak.BorderSizePixel = 0
    kotak.Active = true
    kotak.Draggable = true
    kotak.Parent = gui
    Instance.new("UICorner", kotak).CornerRadius = UDim.new(0, 12)

    -- Merah-oranye Feng Jiu, angka yang sama dengan panel web dan script market.
    local garis = Instance.new("UIStroke", kotak)
    garis.Thickness = 2
    garis.Color = Color3.fromRGB(239, 68, 68)

    local function label(teks, y, tinggi, ukuran, warna, tebal)
        local t = Instance.new("TextLabel")
        t.BackgroundTransparency = 1
        t.Position = UDim2.new(0, 18, 0, y)
        t.Size = UDim2.new(1, -36, 0, tinggi)
        t.Text = teks
        t.TextColor3 = warna
        t.TextSize = ukuran
        t.Font = tebal and Enum.Font.GothamBold or Enum.Font.Gotham
        t.TextWrapped = true
        t.TextXAlignment = Enum.TextXAlignment.Left
        t.Parent = kotak
        return t
    end

    label("MOZEFRAME", 16, 24, 18, Color3.fromRGB(249, 115, 22), true)
    label("Masukkan key untuk mengaktifkan device ini.",
        42, 32, 12, Color3.fromRGB(161, 161, 170))

    local isian = Instance.new("TextBox")
    isian.Size = UDim2.new(1, -36, 0, 38)
    isian.Position = UDim2.new(0, 18, 0, 84)
    isian.BackgroundColor3 = Color3.fromRGB(39, 39, 42)
    isian.TextColor3 = Color3.fromRGB(244, 244, 245)
    isian.PlaceholderText = "MOZE-XXXX-XXX"
    isian.Text = ""
    isian.Font = Enum.Font.Code
    isian.TextSize = 15
    isian.ClearTextOnFocus = false
    isian.Parent = kotak
    Instance.new("UICorner", isian).CornerRadius = UDim.new(0, 8)

    local function tombol(teks, x, lebar, warna, y)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(0, lebar, 0, 36)
        b.Position = UDim2.new(0, x, 0, y or 134)
        b.BackgroundColor3 = warna
        b.TextColor3 = Color3.fromRGB(255, 255, 255)
        b.Text = teks
        b.Font = Enum.Font.GothamBold
        b.TextSize = 14
        b.AutoButtonColor = true
        b.Parent = kotak
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 8)
        return b
    end

    local btnAktif = tombol("Aktifkan", 18, 180, Color3.fromRGB(239, 68, 68))
    local btnHwid  = tombol("Salin HWID", 206, 136, Color3.fromRGB(63, 63, 70))

    -- GANTI HP: tombol ini melepas device lama LALU mengikat HP ini dalam satu
    -- permintaan. Sengaja bukan sekadar "lepas": kalau ia cuma menghapus, HP ini
    -- harus mendaftar ulang lewat /redeem, dan pada jendela basi KV daftar lama
    -- masih terlihat penuh -- yang dipertahankan justru HP LAMA.
    --
    -- Berjeda 3 hari di sisi server. Tanpa jeda, satu key yang dibagi dua orang
    -- tinggal dipakai gantian dan batas device tidak berarti apa-apa.
    local btnPindah = tombol("Pindahkan key ke HP ini", 18, 324,
        Color3.fromRGB(63, 63, 70), 176)

    local status = label(pesanAwal or "", 222, 56, 12, Color3.fromRGB(248, 113, 113))

    -- HWID ditampilkan sebagian supaya buyer bisa mencocokkan saat minta reset,
    -- tanpa perlu menyalinnya lebih dulu.
    label("HWID: " .. HWID_SINGKAT .. "...", 268, 18, 11,
        Color3.fromRGB(113, 113, 122))

    local selesai = false
    local hasil = nil

    -- Tombol tutup. Tanpa ini layar tidak punya jalan keluar sama sekali, dan
    -- "script saya nyangkut di layar key" jadi keluhan yang tidak perlu ada.
    local btnTutup = Instance.new("TextButton")
    btnTutup.Size = UDim2.new(0, 28, 0, 28)
    btnTutup.Position = UDim2.new(1, -36, 0, 8)
    btnTutup.BackgroundTransparency = 1
    btnTutup.Text = "X"
    btnTutup.TextColor3 = Color3.fromRGB(113, 113, 122)
    btnTutup.Font = Enum.Font.GothamBold
    btnTutup.TextSize = 16
    btnTutup.Parent = kotak
    btnTutup.MouseButton1Click:Connect(function()
        hasil = nil
        selesai = true
    end)

    btnHwid.MouseButton1Click:Connect(function()
        if setclipboard then
            setclipboard(HWID)
            status.TextColor3 = Color3.fromRGB(134, 239, 172)
            status.Text = "HWID tersalin. Kirim ke penjual kalau minta reset."
        else
            status.TextColor3 = Color3.fromRGB(248, 113, 113)
            status.Text = "Executor tidak mendukung clipboard. HWID: " .. HWID
        end
    end)

    -- Satu fungsi, dua pemicu: tombol dan Enter di kotak isian. Buyer HP hampir
    -- selalu menekan Enter, dan tanpa jalur itu layarnya terlihat menggantung.
    -- `sedang` mencegah dua permintaan /redeem berangkat dari klik ganda -- dua
    -- tulis KV untuk satu device, dan jatah tulis harian tidak besar.
    local sedang = false
    local function aktifkan()
        if sedang or selesai then return end
        local key = string.upper((string.gsub(isian.Text, "%s", "")))
        if key == "" then
            status.TextColor3 = Color3.fromRGB(248, 113, 113)
            status.Text = "Key masih kosong."
            return
        end

        sedang = true
        btnAktif.Text = "Menghubungi server..."
        status.TextColor3 = Color3.fromRGB(161, 161, 170)
        status.Text = ""

        local data, galat = jsonGet("/redeem", key)
        btnAktif.Text = "Aktifkan"
        sedang = false

        if not data then
            status.TextColor3 = Color3.fromRGB(248, 113, 113)
            status.Text = "Gagal: " .. tostring(galat)
            return
        end
        if not data.ok then
            status.TextColor3 = Color3.fromRGB(248, 113, 113)
            status.Text = tostring(data.pesan or "Ditolak.")
            return
        end

        TIKET = data.tiket
        SISA_HARI = tonumber(data.sisa_hari) or SISA_HARI
        tulis(BERKAS_KEY, key)
        tulis(BERKAS_OK, os.time())
        if not bisaTulis() then
            status.TextColor3 = Color3.fromRGB(250, 204, 21)
            status.Text = "Aktif, tapi executor tidak bisa menyimpan berkas -- "
                .. "key harus ditempel lagi tiap kali."
            task.wait(2.5)
        end

        hasil = key
        selesai = true
    end

    btnAktif.MouseButton1Click:Connect(aktifkan)
    isian.FocusLost:Connect(function(enter)
        if enter then aktifkan() end
    end)

    btnPindah.MouseButton1Click:Connect(function()
        if sedang or selesai then return end

        -- Key diambil dari kotak isian; kalau kosong, dari yang tersimpan.
        -- Buyer yang HP-nya ditolak "slot penuh" sudah punya key tersimpan dan
        -- tidak perlu mengetiknya ulang cuma untuk memindahkan.
        local key = string.upper((string.gsub(isian.Text, "%s", "")))
        if key == "" then key = baca(BERKAS_KEY) end
        if key == "" then
            status.TextColor3 = Color3.fromRGB(248, 113, 113)
            status.Text = "Isi key-nya dulu, baru pindahkan."
            return
        end

        sedang = true
        btnPindah.Text = "Memindahkan..."
        status.TextColor3 = Color3.fromRGB(161, 161, 170)
        status.Text = ""

        local data, galat = jsonGet("/lepas", key)
        btnPindah.Text = "Pindahkan key ke HP ini"
        sedang = false

        if not data then
            status.TextColor3 = Color3.fromRGB(248, 113, 113)
            status.Text = "Gagal: " .. tostring(galat)
            return
        end
        if not data.ok then
            status.TextColor3 = Color3.fromRGB(248, 113, 113)
            status.Text = tostring(data.pesan or "Ditolak.")
            return
        end

        -- Tiketnya dipakai supaya /s bisa dilayani sekarang juga, tanpa menunggu
        -- catatan barunya menyebar ke seluruh edge.
        TIKET = data.tiket
        SISA_HARI = tonumber(data.sisa_hari) or SISA_HARI
        tulis(BERKAS_KEY, key)
        tulis(BERKAS_OK, os.time())
        status.TextColor3 = Color3.fromRGB(134, 239, 172)
        status.Text = tostring(data.pesan or "Berhasil.")
        task.wait(1.2)
        hasil = key
        selesai = true
    end)

    repeat task.wait(0.1) until selesai or gui.Parent == nil
    pcall(function() gui:Destroy() end)
    return hasil
end

-- =========================================================================
-- GERBANG
--- Key bisa datang dari EMPAT tempat, dan urutannya penting.
---
--- Yang paling menentukan `script_key`. Itu konvensi Luaegis, dan SELURUH
--- potongan yang sudah beredar di tangan buyer memakainya:
---
---     script_key = "V0A2..."
---     loadstring(game:HttpGet("<loader>"))()
---
--- Loader ini semula tidak membacanya sama sekali, jadi buyer yang menempel
--- potongan lamanya tetap dimintai key lewat layar gerbang -- padahal key-nya
--- sudah ada di baris pertama. Di mesin penjual gejalanya tidak muncul, karena
--- di sana MozeMarket_Key.txt sudah lama tersimpan.
---
--- Berkas simpanan ditaruh SESUDAH keduanya: kalau buyer mengganti key di
--- potongannya (perpanjangan, key baru), yang baru harus menang atas yang lama.
local function cariKey()
    local k = ""
    -- 1. script_key -- konvensi Luaegis, dipakai semua potongan lama.
    pcall(function()
        local g = (type(getgenv) == "function" and getgenv()) or nil
        if g and type(g.script_key) == "string" then k = g.script_key end
        if k == "" and type(script_key) == "string" then k = script_key end
    end)
    -- 2. PanelKey dari config panel web.
    if k == "" then
        pcall(function()
            local c = getgenv().MuzeAutoBuyConfig
            if type(c) == "table" and type(c.PanelKey) == "string" then k = c.PanelKey end
        end)
    end
    -- 3. MuzeKey.txt -- dipakai user VIP dengan master key.
    if k == "" then
        pcall(function()
            if isfile and readfile and isfile("MuzeKey.txt") then k = readfile("MuzeKey.txt") end
        end)
    end
    -- 4. Simpanan dari layar gerbang -- PALING BAWAH, dan itu disengaja.
    --    Kalau buyer memperpanjang dan menempel potongan berisi key BARU,
    --    key baru itu harus menang atas yang lama tersimpan. Urutan terbalik
    --    akan membuatnya memakai key kadaluarsa selamanya tanpa sebab yang
    --    kelihatan.
    local dariSimpanan = false
    if k == "" then
        k = baca(BERKAS_KEY)
        if k ~= "" then dariSimpanan = true end
    end
    return (string.gsub(tostring(k or ""), "^%s*(.-)%s*$", "%1")), dariSimpanan
end

local function gerbang()
    local key, dariSimpanan = cariKey()

    if key ~= "" then
        local data, galat = jsonGet("/cek", key)

        if not data then
            -- Server tidak terjangkau. TIDAK menendang, TIDAK rejoin.
            --
            -- Tenggang cuma berlaku untuk key yang PERNAH lolos di device ini
            -- (ada penanda MozeMarket_Ok.txt). Key yang baru pertama kali
            -- ditempel dan belum pernah divalidasi tidak boleh menumpang
            -- gangguan jaringan untuk jalan.
            if dalamTenggang() then
                beritahu("Mode tenggang",
                    "Server key tidak terjangkau; jalan pakai izin tersimpan. (" .. tostring(galat) .. ")")
                return key
            end
            beritahu("Server key tidak terjangkau",
                "Coba lagi nanti. Script tidak dijalankan. (" .. tostring(galat) .. ")")
            return nil
        end

        if data.ok then
            tulis(BERKAS_OK, os.time())
            local sisa = tonumber(data.sisa_hari) or 0
            SISA_HARI = sisa
            beritahu("Key aktif", sisa >= 999999 and "Seumur hidup."
                or ("Sisa " .. sisa .. " hari."))
            return key
        end

        -- Device baru pada key yang masih punya slot: daftarkan sendiri, jangan
        -- suruh buyer mengetik ulang key yang sudah tersimpan.
        if data.kode == "belum_terdaftar" then
            local red = jsonGet("/redeem", key)
            if red and red.ok then
                TIKET = red.tiket
                SISA_HARI = tonumber(red.sisa_hari) or SISA_HARI
                tulis(BERKAS_OK, os.time())
                beritahu("Device didaftarkan", tostring(red.pesan or ""))
                return key
            end
            return layarKey(red and tostring(red.pesan) or "Gagal mendaftarkan device.")
        end

        -- Ditolak dengan alasan jelas (kadaluarsa / slot penuh / diblokir).
        -- Key tersimpan dibuang supaya layar berikutnya tidak mengulang
        -- penolakan yang sama tanpa cara keluar.
        -- `diblokir` ikut dibuang: key yang dicabut penjual tidak boleh
        -- tertinggal di berkas dan dicoba lagi tiap kali masuk.
        if data.kode == "tidak_dikenal" or data.kode == "kadaluarsa"
           or data.kode == "diblokir" then
            tulis(BERKAS_KEY, "")
            tulis(BERKAS_OK, "")
        end
        return layarKey(tostring(data.pesan or "Key ditolak."))
    end

    return layarKey("")
end

local KEY = gerbang()
if not KEY or KEY == "" then
    return beritahu("Berhenti", "Script tidak dijalankan.")
end

-- =========================================================================
-- AMBIL SCRIPT DARI WORKER
--
-- Dicoba beberapa kali: gangguan sesaat lebih sering daripada script yang
-- benar-benar hilang, dan menyerah di percobaan pertama membuat buyer mengira
-- key-nya yang bermasalah.
local PERCOBAAN = 3

local function ambilSumber()
    local galatTerakhir = "tidak diketahui"
    for percobaan = 1, PERCOBAAN do
        -- `f` menentukan script mana yang dilayani. Tanpa ini Worker jatuh ke
        -- bawaan "market" dan tiap game akan menerima script Trade World.
        local url = URL_WORKER .. "/s?f=" .. sandi(F)
            .. "&key=" .. sandi(KEY) .. "&hwid=" .. sandi(HWID)
            .. "&r=" .. tostring(os.time()) .. tostring(percobaan)
        if TIKET then url = url .. "&tiket=" .. sandi(TIKET) end

        local isi, _, galatHttp = httpGet(url)
        if type(isi) ~= "string" or #isi == 0 then
            galatTerakhir = "server tidak terjangkau (" .. tostring(galatHttp) .. ")"
        else
            -- Penolakan datang sebagai komentar Lua, bukan JSON -- lihat
            -- tolakLua() di worker_market.js. Dikenali dari awalannya supaya
            -- pesannya bisa ditampilkan apa adanya.
            local tolak = string.match(isi, "^%-%- MOZE%-TOLAK: (.-)\n")
            if tolak then return nil, tolak end

            if #isi < 200 then
                galatTerakhir = "balasan cuma " .. #isi .. " byte: "
                    .. string.gsub(string.sub(isi, 1, 60), "%s+", " ")
            else
                return isi
            end
        end

        if percobaan < PERCOBAAN then task.wait(percobaan * 2) end
    end
    return nil, galatTerakhir
end

local sumber, galat = ambilSumber()
if not sumber then
    return beritahu("Gagal mengambil script", tostring(galat))
end

-- Penjaga berkas terpotong. Penanda harus ada di BARIS TAK-KOSONG TERAKHIR,
-- bukan sekadar ada di suatu tempat: berkas ini sendiri menyebut penandanya di
-- dalam kode pengeceknya, dan pemeriksaan "ada di mana saja" pernah membuat
-- loader memuat dirinya sendiri tanpa satu pun pesan.
local PENANDA = "@MOZEFRAME" .. "-EOF@"
local ekor = string.gsub(sumber, "%s+$", "")
local awalBaris = 1
for k = #ekor, 1, -1 do
    if string.sub(ekor, k, k) == string.char(10) then
        awalBaris = k + 1
        break
    end
end
if not string.find(string.sub(ekor, awalBaris), PENANDA, 1, true) then
    return beritahu("Script terpotong",
        "Penanda akhir tidak ada. Diterima " .. #sumber .. " byte -- "
        .. "kemungkinan isi src:" .. tostring(F) .. " di KV belum lengkap.")
end

-- =========================================================================
-- COMPILE, LALU JALANKAN
--
-- Dipisah supaya galat SINTAKS (source di KV rusak) tidak tertukar dengan galat
-- SAAT JALAN (bug di script).
local muat = getgenv().loadstring or loadstring
if type(muat) ~= "function" then
    return beritahu("Executor tidak didukung", "loadstring tidak tersedia.")
end

local fungsi, galatCompile = muat(sumber)
if not fungsi then
    return beritahu("Script gagal compile", tostring(galatCompile))
end

-- Dipakai fitur hop server di script market: sesudah teleport ia memasang
-- dirinya lagi lewat queue_on_teleport. Yang dititipkan alamat LOADER, bukan
-- alamat /s -- supaya key tidak ikut tertulis di antrean teleport, dan supaya
-- gerbang tetap berjalan di server baru.
-- Dititipkan ke script market untuk panel Status. Script market TIDAK PERNAH
-- menyentuh key: yang dikirim cuma HWID dan sisa hari, tidak ada key di sini.
getgenv().MozeMarketInfo = {
    hwid = HWID_SINGKAT .. "...",
    sisaHari = SISA_HARI,
}

if URL_SENDIRI ~= "" then
    getgenv().MozeMarketURL = URL_SENDIRI
else
    warn("[MARKET] URL_SENDIRI kosong -- script berhenti sesudah hop server.")
end

local ok, galatJalan = pcall(fungsi)
if not ok then
    beritahu("Script berhenti dengan galat", tostring(galatJalan))
end
