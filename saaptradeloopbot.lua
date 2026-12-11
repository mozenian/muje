--[[
	Trade bolak-balik — SISI BOT (penerima) — Steal an Anime Pack.

	Alur:
	  1. Terima 5 unit dari main.
	  2. Jalankan claim all index (menebus hadiah dari entri yang baru terbuka).
	  3. Kirim 2 unit index (Hiei + The Batman Who Laughs) balik ke main.

	Index Unlocked di-set begitu sebuah unit PERNAH dimiliki, dan bertahan walau
	unitnya dikirim balik -- itu inti triknya: bot menyimpan unlock + hadiahnya,
	main menyimpan unitnya.

	Pasangannya saap_trade_main.lua. Keduanya WAJIB di server yang sama.
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")

local CFG = (type(getgenv().SAAPTradeConfig) == "table") and getgenv().SAAPTradeConfig or {}
local function opt(k, d)
	local v = CFG[k]
	if v == nil then return d end
	return v
end

local MAIN = tostring(opt("Main", "")) -- username akun main, WAJIB diisi
local INDEX = opt("IndexKeys", { "Hiei (Darkness Flame)", "The Batman Who Laughs" })
-- Mutasi unit index yang dibalikin -- WAJIB sama dengan yang dikirim main,
-- supaya yang kembali adalah unit Demonic yang baru diterima, bukan HIEL polos
-- nyasar milik bot. "" / false = tidak dibatasi mutasi.
local MUTASI = opt("IndexMutation", "Demonic")
if MUTASI == false then MUTASI = "" end
MUTASI = tostring(MUTASI)
local LOG = opt("Log", true) ~= false
local MAKS_TOLAK = tonumber(opt("MaksTolak", 5)) or 5

local INDEX_SET = {}
for _, k in ipairs(INDEX) do INDEX_SET[k] = true end

_G.__SAAP_TB2_GEN = (_G.__SAAP_TB2_GEN or 0) + 1
local GEN = _G.__SAAP_TB2_GEN
if _G.__SAAP_TB2_STOP then pcall(_G.__SAAP_TB2_STOP) end

local S = { jalan = true, fase = "boot", tolak = 0, diterima = 0, diklaim = 0, dibalikin = 0 }
local function hidup() return S.jalan and GEN == _G.__SAAP_TB2_GEN end
_G.__SAAP_TB2_STOP = function() S.jalan = false end
getgenv().SAAPTradeBotStop = _G.__SAAP_TB2_STOP
getgenv().SAAPTradeBotInfo = function()
	return { jalan = S.jalan, fase = S.fase, tolak = S.tolak,
		diterima = S.diterima, diklaim = S.diklaim, dibalikin = S.dibalikin }
end

local function log(...) if LOG then print("[TRADE-BOT2]", ...) end end

if MAIN == "" then
	log("BERHENTI: getgenv().SAAPTradeConfig.Main wajib diisi username main")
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

local Remotes = select(2, pcall(require, RS.Shared.Modules.Remotes))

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
-- Claim index: diulang nil + tiap mutasi, karena Claim All cuma mengklaim
-- mutasi yang terpilih. NothingToClaim adalah akhir wajar, bukan galat.
----------------------------------------------------------------------

local function claimIndex()
	if type(Remotes) ~= "table" or type(Remotes.Get) ~= "function" then return 0 end
	local Claim = Remotes.Get("Index", "ClaimReward")
	local GetState = Remotes.Get("Index", "GetState")
	if not Claim then return 0 end

	local mutasi = {}
	local okM, MC = pcall(require, RS.Shared.Configs.MutationConfig)
	if okM and type(MC) == "table" and type(MC.Order) == "table" then
		for _, m in ipairs(MC.Order) do mutasi[#mutasi + 1] = m end
	end

	local total = 0
	local function kuras(m)
		for _ = 1, 40 do
			local ok, sukses, _, jumlah = pcall(function()
				return Claim:Invoke(nil, nil, m)
			end)
			if not ok or sukses ~= true then return end
			local n = tonumber(jumlah) or 0
			if n <= 0 then return end
			total = total + n
			task.wait(0.35)
		end
	end

	-- Jeda settle + beberapa percobaan: trade BARU tutup, server kadang belum
	-- mendaftarkan unit yang diterima, jadi tembakan pertama bisa nihil.
	task.wait(1.5)
	local nihil = 0
	for _ = 1, 4 do
		local sebelum = total
		kuras(nil)
		for _, m in ipairs(mutasi) do kuras(m); task.wait(0.15) end
		if total == sebelum then nihil = nihil + 1 else nihil = 0 end
		if nihil >= 2 then break end
		task.wait(1.5)
	end
	return total
end

----------------------------------------------------------------------
-- Inventory: cari 2 unit index yang akan dibalikin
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

-- Unit index sah: nama cocok DAN (kalau diisi) mutasi cocok. Field .Mutation
-- string key ("Demonic"); unit polos nil. Bandingkan tanpa peduli huruf.
local function unitIndexSah(u)
	if not INDEX_SET[u.CharacterName] then return false end
	if MUTASI == "" then return true end
	return string.lower(tostring(u.Mutation or "")) == string.lower(MUTASI)
end

-- Satu Id per key index. Kalau bot punya lebih dari satu (mis. dari siklus
-- lama), pilih yang PALING BARU diklaim -- itu yang baru saja diterima.
local function idIndexDibalikin()
	local terbaik = {}
	for _, u in ipairs(backpackUnits()) do
		if unitIndexSah(u) then
			local lama = terbaik[u.CharacterName]
			if not lama or (tonumber(u.ClaimedAt) or 0) > (tonumber(lama.ClaimedAt) or 0) then
				terbaik[u.CharacterName] = u
			end
		end
	end
	local ids, nama = {}, {}
	for k in pairs(INDEX_SET) do
		if terbaik[k] then
			ids[#ids + 1] = terbaik[k].Id
			nama[#nama + 1] = k
		end
	end
	return ids, nama
end

local function cariMain()
	for _, p in ipairs(Players:GetPlayers()) do
		if string.lower(p.Name) == string.lower(MAIN) then return p end
	end
	return nil
end

----------------------------------------------------------------------
-- Mesin keadaan
----------------------------------------------------------------------

-- TERIMA 5 unit -> KLAIM index -> KIRIM 2 index balik -> SELESAI.
local FASE_TERIMA, FASE_KLAIM, FASE_KIRIM, FASE_SELESAI = 1, 2, 3, 4
local fase = FASE_TERIMA

local inTrade = false
local st = nil
local antrean = {}
local balikIds = nil
local sudahOffer, lastReady, lastAccept = false, nil, nil

local function dariMain(x)
	return x and string.lower(tostring(x.Name or x)) == string.lower(MAIN)
end

Trade.Incoming.OnClientEvent:Connect(function(req)
	if type(req) ~= "table" or type(req.UserId) ~= "number" then return end
	if req.Gone then antrean[req.UserId] = nil return end
	-- Hanya layani main. Permintaan dari pemain lain diabaikan.
	if not dariMain(req) then return end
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
	if fase == FASE_TERIMA then
		S.diterima = S.diterima + 1
		fase = FASE_KLAIM
		log("terima selesai, lanjut klaim index")
	elseif fase == FASE_KIRIM then
		S.dibalikin = S.dibalikin + 1
		fase = FASE_SELESAI
		log("kirim balik selesai")
	end
end)

local function cocokLawan(state)
	return state and state.Them and dariMain(state.Them)
end

local function tanganiState()
	local state = st
	if not cocokLawan(state) then return end
	local you = state.You or {}
	local them = state.Them or {}
	local phase = state.Phase

	if fase == FASE_TERIMA then
		-- Penerima: Ready saat main sudah menaruh unit, lalu Accept.
		if phase == "Offer" and #(them.Items or {}) > 0 and not you.Ready and state.Id ~= lastReady then
			lastReady = state.Id
			task.wait(0.3)
			panggil("Ready", true)
		elseif phase == "Confirm" and not you.Accepted and state.Id ~= lastAccept then
			lastAccept = state.Id
			task.wait(0.3)
			panggil("Accept")
		end
	elseif fase == FASE_KIRIM then
		-- Pengirim: taruh 2 index, Ready, Accept.
		if phase == "Offer" then
			if not sudahOffer and #(you.Items or {}) == 0 then
				local ok = panggil("Offer", balikIds)
				if ok then sudahOffer = true log("offer balik", #balikIds, "index") end
			end
			local n = #(you.Items or {})
			if n > 0 and n >= #balikIds and not you.Ready and state.Id ~= lastReady then
				lastReady = state.Id
				task.wait(0.3)
				panggil("Ready", true)
			end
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

task.spawn(function()
	log("gen " .. GEN .. " mulai. main=" .. MAIN)

	while hidup() and fase ~= FASE_SELESAI do
		if S.tolak >= MAKS_TOLAK then
			S.fase = "BERHENTI: " .. S.tolak .. " penolakan beruntun"
			log(S.fase)
			S.jalan = false
			return
		end

		if fase == FASE_KLAIM then
			S.fase = "klaim index"
			local n = claimIndex()
			S.diklaim = n
			log("index diklaim:", n, "entri")

			local ids, nama = idIndexDibalikin()
			if #ids == 0 then
				S.fase = "BERHENTI: unit index tidak ada untuk dibalikin"
				log(S.fase)
				S.jalan = false
				return
			end
			balikIds = ids
			log("akan balikin:", table.concat(nama, ", "))
			fase = FASE_KIRIM

		elseif inTrade and st then
			S.fase = "trade fase=" .. fase .. " phase=" .. tostring(st.Phase)
			tanganiState()
			task.wait(0.4)

		elseif fase == FASE_TERIMA then
			-- Terima permintaan dari main.
			local terlayani = false
			for uid, req in pairs(antrean) do
				if os.clock() > req.exp then
					antrean[uid] = nil
				else
					S.fase = "respond ke main"
					local ok = panggil("Respond", { From = req.UserId, Accept = true })
					if ok then
						antrean[uid] = nil
						log("menerima trade dari", req.Name)
					end
					terlayani = true
					break
				end
			end
			if not terlayani then S.fase = "menunggu request main" end
			task.wait(0.5)

		elseif fase == FASE_KIRIM then
			-- Mulai trade balik ke main.
			local main = cariMain()
			if not main then
				S.fase = "menunggu main di server"
				task.wait(2)
			elseif plr:GetAttribute("TradeUnlocked") ~= true then
				S.fase = "TradeUnlocked belum aktif di bot"
				task.wait(2)
			else
				S.fase = "request balik ke main"
				local ok = panggil("Request", main.UserId)
				if ok then log("request balik terkirim") end
				for _ = 1, 20 do
					task.wait(1)
					if inTrade then break end
				end
			end
		end
	end

	S.fase = "SELESAI: terima=" .. S.diterima .. " klaim=" .. S.diklaim .. " balik=" .. S.dibalikin
	log(S.fase)
	S.jalan = false
end)

log("terpasang. getgenv().SAAPTradeBotInfo() untuk status, SAAPTradeBotStop() untuk berhenti")

-- @MOZEFRAME-EOF@
