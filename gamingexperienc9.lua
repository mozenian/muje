
local URL_WORKER  = "https://mozemarket.fengjiu1122.workers.dev"
local URL_SENDIRI = "https://raw.githubusercontent.com/framemozejiu/frame/refs/heads/main/gamingexperienc9.lua"

local PLACE_MARKET = 129954712878723
local TENGGANG = 24 * 60 * 60

local BERKAS_KEY = "MozeMarket_Key.txt"
local BERKAS_OK  = "MozeMarket_Ok.txt"

-- =========================================================================
local Players     = game:GetService("Players")
local HttpService = game:GetService("HttpService")

local function beritahu(judul, isi)
    warn("[MARKET] " .. judul .. " -- " .. isi)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", {
            Title = judul, Text = isi, Duration = 10,
        })
    end)
end

if URL_WORKER == "" then
    return beritahu("Loader belum diisi", "URL_WORKER masih kosong di baris atas.")
end

if game.PlaceId ~= PLACE_MARKET then
    return beritahu("Bukan Trade World",
        "Script market cuma untuk place " .. PLACE_MARKET .. ". Kamu di " .. game.PlaceId .. ".")
end

do
    local f = getgenv().MozeMarketStop
    if type(f) == "function" then pcall(f) end
    getgenv().MozeframeGen = (tonumber(getgenv().MozeframeGen) or 0) + 1
end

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


local HWID_SINGKAT = string.sub(HWID, 1, 16)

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

local function jsonGet(jalur, key)
    local galatTerakhir = "tidak diketahui"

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

local TIKET = nil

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
    kotak.Size = UDim2.new(0, 360, 0, 250)
    kotak.Position = UDim2.new(0.5, -180, 0.5, -125)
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

    label("MOZEFRAME MARKET", 16, 24, 18, Color3.fromRGB(249, 115, 22), true)
    label("Trade World - masukkan key untuk mengaktifkan device ini.",
        42, 32, 12, Color3.fromRGB(161, 161, 170))

    local isian = Instance.new("TextBox")
    isian.Size = UDim2.new(1, -36, 0, 38)
    isian.Position = UDim2.new(0, 18, 0, 84)
    isian.BackgroundColor3 = Color3.fromRGB(39, 39, 42)
    isian.TextColor3 = Color3.fromRGB(244, 244, 245)
    isian.PlaceholderText = "MZM-XXXX-XXXX-XXXX"
    isian.Text = ""
    isian.Font = Enum.Font.Code
    isian.TextSize = 15
    isian.ClearTextOnFocus = false
    isian.Parent = kotak
    Instance.new("UICorner", isian).CornerRadius = UDim.new(0, 8)

    local function tombol(teks, x, lebar, warna)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(0, lebar, 0, 36)
        b.Position = UDim2.new(0, x, 0, 134)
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

    local status = label(pesanAwal or "", 180, 56, 12, Color3.fromRGB(248, 113, 113))

    label("HWID: " .. HWID_SINGKAT .. "...", 222, 18, 11,
        Color3.fromRGB(113, 113, 122))

    local selesai = false
    local hasil = nil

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

    repeat task.wait(0.1) until selesai or gui.Parent == nil
    pcall(function() gui:Destroy() end)
    return hasil
end

-- =========================================================================
-- GERBANG
local function gerbang()
    local key = baca(BERKAS_KEY)

    if key ~= "" then
        local data, galat = jsonGet("/cek", key)

        if not data then
            -- Server tidak terjangkau. TIDAK menendang, TIDAK rejoin.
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
                tulis(BERKAS_OK, os.time())
                beritahu("Device didaftarkan", tostring(red.pesan or ""))
                return key
            end
            return layarKey(red and tostring(red.pesan) or "Gagal mendaftarkan device.")
        end

        -- Ditolak dengan alasan jelas (kadaluarsa / slot penuh / diblokir).
        -- Key tersimpan dibuang supaya layar berikutnya tidak mengulang
        -- penolakan yang sama tanpa cara keluar.
        if data.kode == "tidak_dikenal" or data.kode == "kadaluarsa" then
            tulis(BERKAS_KEY, "")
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
        local url = URL_WORKER .. "/s?key=" .. sandi(KEY) .. "&hwid=" .. sandi(HWID)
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
        .. "kemungkinan isi src:market di KV belum lengkap.")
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
if URL_SENDIRI ~= "" then
    getgenv().MozeMarketURL = URL_SENDIRI
else
    warn("[MARKET] URL_SENDIRI kosong -- script berhenti sesudah hop server.")
end

local ok, galatJalan = pcall(fungsi)
if not ok then
    beritahu("Script berhenti dengan galat", tostring(galatJalan))
end
