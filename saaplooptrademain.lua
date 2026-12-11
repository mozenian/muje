--[[
	Trade bolak-balik — SISI MAIN (pemberi) — Steal an Anime Pack.

	Per bot, satu siklus:
	  1. Kirim 5 unit: 2 index (Hiei + The Batman Who Laughs) + 3 non-index
	     bernilai terendah.
	  2. Tunggu trade kirim selesai.
	  3. TERIMA 2 unit index itu balik.
	Lalu lanjut ke bot berikutnya.

	Bot dicocokkan lewat PREFIX nama (default "footlessbird"), bukan nama persis,
	karena ada banyak dengan akhiran device acak (footlessbirdoasi477, dst).
	Main keliling tiap bot footlessbird* di server, satu siklus masing-masing,
	sampai dihentikan. Nama unit index dibaca sebagai CONFIG KEY, bukan ejaan
	layar: backpack menyimpan "Hiei (Darkness Flame)" (bukan "Hiel") dan
	"The Batman Who Laughs" (bukan "Batmann").

	Pasangannya saap_trade_bot.lua. Keduanya WAJIB di server yang sama.
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")

local CFG = (type(getgenv().SAAPTradeConfig) == "table") and getgenv().SAAPTradeConfig or {}
local function opt(k, d)
	local v = CFG[k]
	if v == nil then return d end
	return v
end

-- Prefix nama bot. "Bot" lama (nama persis) tetap didukung demi kompatibel.
local PREFIX = string.lower(tostring(opt("BotPrefix", opt("Bot", "footlessbird"))))
local INDEX = opt("IndexKeys", { "Hiei (Darkness Flame)", "The Batman Who Laughs" })
-- Mutasi WAJIB untuk unit index yang dikirim. "" / false = tidak dibatasi mutasi.
local MUTASI = opt("IndexMutation", "Demonic")
if MUTASI == false then MUTASI = "" end
MUTASI = tostring(MUTASI)
local JUMLAH_RANDOM = tonumber(opt("RandomCount", 3)) or 3
local LOG = opt("Log", true) ~= false
local MAKS_TOLAK = tonumber(opt("MaksTolak", 5)) or 5
-- Berhenti sesudah sekian bot (0 = tanpa batas, keliling sampai di-stop).
local MAKS_BOT = tonumber(opt("MaksBot", 0)) or 0
-- Berapa kali Request dikirim ke SATU bot sebelum menyerah dan lanjut bot lain.
-- Tanpa ini main nyangkut selamanya di bot pertama yang tak merespons -- itu
-- "bingung mau trade mana dulu" saat banyak bot di server.
local MAKS_REQUEST = tonumber(opt("MaksRequest", 3)) or 3

local INDEX_SET = {}
for _, k in ipairs(INDEX) do INDEX_SET[k] = true end

-- Unit index yang sah: nama cocok DAN (kalau MUTASI diisi) mutasinya cocok.
-- Field unit adalah .Mutation (string key, mis. "Demonic"); unit polos nil.
-- Bandingkan tanpa peduli huruf besar/kecil.
local function unitIndexSah(u)
	if not INDEX_SET[u.CharacterName] then return false end
	if MUTASI == "" then return true end
	return string.lower(tostring(u.Mutation or "")) == string.lower(MUTASI)
end

_G.__SAAP_TM_GEN = (_G.__SAAP_TM_GEN or 0) + 1
local GEN = _G.__SAAP_TM_GEN
if _G.__SAAP_TM_STOP then pcall(_G.__SAAP_TM_STOP) end

local S = { jalan = true, fase = "boot", tolak = 0, dikirim = 0, diterima = 0, botSelesai = 0 }
local function hidup() return S.jalan and GEN == _G.__SAAP_TM_GEN end
_G.__SAAP_TM_STOP = function() S.jalan = false end
getgenv().SAAPTradeMainStop = _G.__SAAP_TM_STOP
getgenv().SAAPTradeMainInfo = function()
	return { jalan = S.jalan, fase = S.fase, tolak = S.tolak,
		dikirim = S.dikirim, diterima = S.diterima, botSelesai = S.botSelesai }
end

local function log(...) if LOG then print("[TRADE-MAIN]", ...) end end

if PREFIX == "" then
	log("BERHENTI: BotPrefix kosong")
	return
end

----------------------------------------------------------------------
-- Remote & data
----------------------------------------------------------------------

local Trade = RS:WaitForChild("Remotes"):WaitForChild("Trade")
local plr = Players.LocalPlayer

local PlayerData
do
	local pd = plr.PlayerScripts:FindFirstChild("PlayerData", true) or RS:FindFirstChild("PlayerData", true)
	if pd then PlayerData = select(2, pcall(require, pd)) end
end
local function data(k)
	if type(PlayerData) ~= "table" or type(PlayerData.Get) ~= "function" then return nil end
	local ok, v = pcall(PlayerData.Get, k)
	if ok then return v end
	return nil
end

local function panggil(nama, arg)
	local r = Trade:FindFirstChild(nama)
	if not r then return false, "remote " .. nama .. " tidak ada" end
	local ok, res = pcall(function()
		if arg == nil then return r:InvokeServer() end
		return r:InvokeServer(arg)
	end)
	if not ok then S.tolak = S.tolak + 1 return false, tostring(res) end
	if type(res) == "table" then
		if res.Success == true then S.tolak = 0 return true, res end
		S.tolak = S.tolak + 1
		return false, tostring(res.Message or "ditolak")
	end
	if res == true then S.tolak = 0 return true, res end
	S.tolak = S.tolak + 1
	return false, "balasan tak dikenal"
end

----------------------------------------------------------------------
-- Inventory
----------------------------------------------------------------------

local function backpackUnits()
	local inv = data("Inventory")
	local bp = inv and inv.Packs and inv.Packs.Backpack
	local list = {}
	if type(bp) == "table" then
		for _, u in pairs(bp) do
			if type(u) == "table" and type(u.Id) == "string" and u.Kind == "Character" then
				list[#list + 1] = u
			end
		end
	end
	return list
end

-- Dibaca ULANG tiap siklus: unit index yang sama (dan Id-nya) bisa berubah
-- sesudah bolak-balik trade, dan unit random habis dipakai siklus sebelumnya.
local function pilihKirim()
	local semua = backpackUnits()
	local ketemu, nonIndex = {}, {}
	for _, u in ipairs(semua) do
		if unitIndexSah(u) then
			-- kalau ada duplikat, pakai yang ClaimedAt tertinggi
			local lama = ketemu[u.CharacterName]
			if not lama or (tonumber(u.ClaimedAt) or 0) > (tonumber(lama.ClaimedAt) or 0) then
				ketemu[u.CharacterName] = u
			end
		elseif not INDEX_SET[u.CharacterName] then
			-- Unit index dengan mutasi SALAH tidak boleh jadi fodder random.
			nonIndex[#nonIndex + 1] = u
		end
	end

	local kurang = {}
	for k in pairs(INDEX_SET) do
		if not ketemu[k] then kurang[#kurang + 1] = k end
	end
	if #kurang > 0 then
		local label = (MUTASI ~= "" and (MUTASI .. " ") or "") .. "index"
		return nil, "unit " .. label .. " tidak ada di backpack: " .. table.concat(kurang, ", ")
	end

	table.sort(nonIndex, function(a, b)
		return (tonumber(a.Weight) or 0) < (tonumber(b.Weight) or 0)
	end)

	local ids, nama = {}, {}
	for k in pairs(INDEX_SET) do
		ids[#ids + 1] = ketemu[k].Id
		nama[#nama + 1] = k
	end
	for i = 1, math.min(JUMLAH_RANDOM, #nonIndex) do
		ids[#ids + 1] = nonIndex[i].Id
		nama[#nama + 1] = nonIndex[i].CharacterName
	end
	return ids, nama
end

local function isBot(name)
	return string.sub(string.lower(tostring(name or "")), 1, #PREFIX) == PREFIX
end

-- Bot berikutnya yang belum beres DAN tidak sedang cooldown. Bot yang gagal
-- TIDAK langsung dibuang permanen: ia mungkin baru menjalankan script-nya
-- (bot bisa mulai bertahap), jadi dicoba lagi sesudah cooldown. Dibuang
-- permanen hanya sesudah beberapa kali gagal.
local function botBerikutnya(done, cooldown)
	local now = os.clock()
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= plr and isBot(p.Name) and not done[p.UserId]
			and (not cooldown[p.UserId] or cooldown[p.UserId] <= now) then
			return p
		end
	end
	return nil
end

----------------------------------------------------------------------
-- Mesin keadaan per-siklus
----------------------------------------------------------------------

local FASE_KIRIM, FASE_TERIMA = 1, 2

local inTrade = false
local st = nil
local antrean = {}
local curUid = nil -- UserId bot siklus ini; semua event digerbang ini
local kirimIds = nil
local fase = FASE_KIRIM
local siklusSelesai = false
local sudahOffer, lastReady, lastAccept = false, nil, nil

-- Hanya layani bot siklus ini. curUid mencegah bot lain ikut campur saat satu
-- siklus sedang berjalan.
Trade.Incoming.OnClientEvent:Connect(function(req)
	if type(req) ~= "table" or type(req.UserId) ~= "number" then return end
	if req.Gone then antrean[req.UserId] = nil return end
	if curUid and req.UserId ~= curUid then return end
	if not isBot(req.Name) then return end
	antrean[req.UserId] = { UserId = req.UserId, Name = req.Name, exp = os.clock() + 18 }
end)

Trade.State.OnClientEvent:Connect(function(state)
	if type(state) ~= "table" then return end
	inTrade = true
	st = state
	table.clear(antrean)
end)

Trade.Closed.OnClientEvent:Connect(function()
	inTrade = false
	st = nil
	sudahOffer, lastReady, lastAccept = false, nil, nil
	if fase == FASE_KIRIM then
		S.dikirim = S.dikirim + 1
		fase = FASE_TERIMA
		log("trade kirim selesai, menunggu index balik")
	elseif fase == FASE_TERIMA then
		S.diterima = S.diterima + 1
		siklusSelesai = true
		log("index diterima balik, siklus selesai")
	end
end)

local function lawanCocok(state)
	-- Them harus bot siklus ini (via curUid kalau ada UserId di state, atau prefix).
	if not (state and state.Them) then return false end
	if curUid and state.Them.UserId then return state.Them.UserId == curUid end
	return isBot(state.Them.Name)
end

local function tanganiState()
	local state = st
	if not lawanCocok(state) then return end
	local you = state.You or {}
	local them = state.Them or {}
	local phase = state.Phase

	if fase == FASE_KIRIM then
		if phase == "Offer" then
			if not sudahOffer and #(you.Items or {}) == 0 then
				local ok, kenapa = panggil("Offer", kirimIds)
				if ok then sudahOffer = true log("offer", #kirimIds, "unit")
				else log("offer gagal:", tostring(kenapa)) end
			end
			local n = #(you.Items or {})
			if n > 0 and n >= #kirimIds and not you.Ready and state.Id ~= lastReady then
				lastReady = state.Id
				task.wait(0.3)
				panggil("Ready", true)
			end
		elseif phase == "Confirm" and not you.Accepted and state.Id ~= lastAccept then
			lastAccept = state.Id
			task.wait(0.3)
			panggil("Accept")
		end
	elseif fase == FASE_TERIMA then
		if phase == "Offer" and #(them.Items or {}) > 0 and not you.Ready and state.Id ~= lastReady then
			lastReady = state.Id
			task.wait(0.3)
			panggil("Ready", true)
		elseif phase == "Confirm" and not you.Accepted and state.Id ~= lastAccept then
			lastAccept = state.Id
			task.wait(0.3)
			panggil("Accept")
		end
	end
end

----------------------------------------------------------------------
-- Loop
----------------------------------------------------------------------

local function satuSiklus(bot)
	fase = FASE_KIRIM
	siklusSelesai = false
	sudahOffer, lastReady, lastAccept = false, nil, nil
	curUid = bot.UserId
	local reqCoba = 0

	kirimIds = (function()
		local ids, info = pilihKirim()
		if not ids then return nil, info end
		log("ke " .. bot.Name .. " kirim:", table.concat(info, ", "))
		return ids
	end)()
	if not kirimIds then return false, "pilih kirim gagal" end

	while hidup() and not siklusSelesai do
		if S.tolak >= MAKS_TOLAK then return false, S.tolak .. " penolakan beruntun" end

		-- Bot keluar server di tengah siklus: index bisa tertahan di dia.
		if not Players:GetPlayerByUserId(curUid) and not inTrade then
			return false, "bot keluar server"
		end

		if inTrade and st then
			S.fase = "bot " .. bot.Name .. " fase=" .. fase .. " phase=" .. tostring(st.Phase)
			tanganiState()
			task.wait(0.4)
		elseif fase == FASE_KIRIM then
			if plr:GetAttribute("TradeUnlocked") ~= true then
				S.fase = "TradeUnlocked belum aktif di main"
				task.wait(2)
			else
				-- Menyerah sesudah MAKS_REQUEST kali tak direspons, lalu outer
				-- loop menaruhnya di cooldown dan mencoba bot berikutnya. Ini
				-- yang mencegah main macet di satu bot yang tak mau trade.
				reqCoba = reqCoba + 1
				if reqCoba > MAKS_REQUEST then
					return false, "tak merespons " .. MAKS_REQUEST .. "x, lanjut bot lain"
				end
				S.fase = "request ke " .. bot.Name .. " (" .. reqCoba .. "/" .. MAKS_REQUEST .. ")"
				panggil("Request", curUid)
				log("request ke", bot.Name, reqCoba)
				for _ = 1, 10 do
					task.wait(0.8)
					if inTrade or not hidup() then break end
				end
			end
		else
			-- FASE_TERIMA: bot memulai trade balik, kita Respond.
			local terlayani = false
			for uid, req in pairs(antrean) do
				if os.clock() > req.exp then
					antrean[uid] = nil
				else
					S.fase = "respond index balik dari " .. tostring(req.Name)
					local ok = panggil("Respond", { From = req.UserId, Accept = true })
					if ok then antrean[uid] = nil log("terima index balik dari", req.Name) end
					terlayani = true
					break
				end
			end
			if not terlayani then S.fase = "menunggu " .. bot.Name .. " kembalikan index" end
			task.wait(0.6)
		end
	end

	curUid = nil
	return siklusSelesai, siklusSelesai and "ok" or "berhenti"
end

local MAKS_GAGAL_BOT = tonumber(opt("MaksGagalBot", 3)) or 3
local COOLDOWN_GAGAL = tonumber(opt("CooldownGagal", 30)) or 30

task.spawn(function()
	log("gen " .. GEN .. " mulai. prefix=" .. PREFIX)
	local done, cooldown, gagal = {}, {}, {}

	while hidup() do
		if MAKS_BOT > 0 and S.botSelesai >= MAKS_BOT then
			S.fase = "SELESAI: " .. S.botSelesai .. " bot (batas tercapai)"
			log(S.fase)
			break
		end

		local bot = botBerikutnya(done, cooldown)
		if not bot then
			S.fase = "menunggu bot " .. PREFIX .. "* siap"
			task.wait(3)
		else
			local uid = bot.UserId
			local ok, kenapa = satuSiklus(bot)
			if ok then
				done[uid] = true
				S.botSelesai = S.botSelesai + 1
				log("bot " .. bot.Name .. " BERES (total " .. S.botSelesai .. ")")
			else
				-- Gagal: cooldown lalu coba lagi nanti (bot mungkin belum siap).
				-- Baru dibuang permanen sesudah beberapa kali gagal.
				gagal[uid] = (gagal[uid] or 0) + 1
				if gagal[uid] >= MAKS_GAGAL_BOT then
					done[uid] = true
					log("bot " .. bot.Name .. " dibuang (gagal " .. gagal[uid] .. "x):", tostring(kenapa))
				else
					cooldown[uid] = os.clock() + COOLDOWN_GAGAL
					log("bot " .. bot.Name .. " ditunda (" .. gagal[uid] .. "x):", tostring(kenapa))
				end
				if S.tolak >= MAKS_TOLAK then
					S.fase = "BERHENTI: terlalu banyak penolakan"
					log(S.fase)
					break
				end
				S.tolak = 0
			end
			task.wait(1)
		end
	end

	S.fase = "berhenti. bot beres=" .. S.botSelesai
	log(S.fase)
	S.jalan = false
end)

log("terpasang. getgenv().SAAPTradeMainInfo() untuk status, SAAPTradeMainStop() untuk berhenti")

-- @MOZEFRAME-EOF@
