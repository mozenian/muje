--[[
	Trade loop (tutorial) — SISI MAIN (pemberi) — Steal an Anime Pack.

	Disederhanakan 2026-12-12: dulu kirim 5 unit (2 index Demonic + 3 fodder)
	lalu MENUNGGU 2 index itu dibalikin. Sekarang:
	  Per bot, satu siklus = kirim 3 unit lalu SELESAI. Tidak ada index, tidak
	  ada trade balikan. Tujuannya cuma menuntaskan satu trade (langkah tutorial)
	  di tiap bot footlessbird.

	Unit yang dikirim = 3 TERMURAH (bobot terkecil). Sengaja termurah, BUKAN RNG:
	trade ini satu-arah (unit tak kembali), jadi jangan sampai sengaja memberi
	unit mahal. "random" di sini artinya "sembarang yang murah".

	Bot dicocokkan lewat PREFIX nama (default "footlessbird"): banyak bot
	berakhiran device acak (footlessbirdoasi477, dst). Main keliling tiap bot,
	satu siklus masing-masing, sampai dihentikan.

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
local JUMLAH_KIRIM = tonumber(opt("RandomCount", 3)) or 3
local LOG = opt("Log", true) ~= false
local MAKS_TOLAK = tonumber(opt("MaksTolak", 5)) or 5
-- Berhenti sesudah sekian bot (0 = tanpa batas, keliling sampai di-stop).
local MAKS_BOT = tonumber(opt("MaksBot", 0)) or 0
-- Berapa kali Request dikirim ke SATU bot sebelum menyerah dan lanjut bot lain.
-- Tanpa ini main nyangkut selamanya di bot pertama yang tak merespons -- itu
-- "bingung mau trade mana dulu" saat banyak bot di server.
local MAKS_REQUEST = tonumber(opt("MaksRequest", 3)) or 3

_G.__SAAP_TM_GEN = (_G.__SAAP_TM_GEN or 0) + 1
local GEN = _G.__SAAP_TM_GEN
if _G.__SAAP_TM_STOP then pcall(_G.__SAAP_TM_STOP) end

local S = { jalan = true, fase = "boot", tolak = 0, dikirim = 0, botSelesai = 0 }
local function hidup() return S.jalan and GEN == _G.__SAAP_TM_GEN end
_G.__SAAP_TM_STOP = function() S.jalan = false end
getgenv().SAAPTradeMainStop = _G.__SAAP_TM_STOP
getgenv().SAAPTradeMainInfo = function()
	return { jalan = S.jalan, fase = S.fase, tolak = S.tolak,
		dikirim = S.dikirim, botSelesai = S.botSelesai }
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

-- Dibaca ULANG tiap siklus: unit termurah siklus lalu sudah terpakai. Ambil
-- JUMLAH_KIRIM unit dengan bobot terkecil.
local function pilihKirim()
	local semua = backpackUnits()
	if #semua == 0 then return nil, "backpack kosong, tak ada unit untuk dikirim" end
	table.sort(semua, function(a, b)
		return (tonumber(a.Weight) or 0) < (tonumber(b.Weight) or 0)
	end)
	local ids, nama = {}, {}
	for i = 1, math.min(JUMLAH_KIRIM, #semua) do
		ids[#ids + 1] = semua[i].Id
		nama[#nama + 1] = semua[i].CharacterName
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
-- Mesin keadaan per-siklus (SATU fase: kirim lalu selesai)
----------------------------------------------------------------------

local inTrade = false
local st = nil
local curUid = nil -- UserId bot siklus ini; semua event digerbang ini
local kirimIds = nil
local siklusSelesai = false
local sudahOffer, lastReady, lastAccept, sudahAccept = false, nil, nil, false

Trade.State.OnClientEvent:Connect(function(state)
	if type(state) ~= "table" then return end
	inTrade = true
	st = state
end)

Trade.Closed.OnClientEvent:Connect(function()
	inTrade = false
	st = nil
	sudahOffer, lastReady, lastAccept = false, nil, nil
	-- Hanya hitung sukses kalau kita SUDAH Accept. Trade yang batal sebelum
	-- accept (bot belum siap) tidak dianggap selesai -- biar outer loop
	-- cooldown + coba lagi, bukan menandai bot beres padahal belum dapat unit.
	if sudahAccept then
		S.dikirim = S.dikirim + 1
		siklusSelesai = true
		log("kirim 3 unit selesai, siklus bot selesai")
	else
		log("trade batal sebelum accept")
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
	local phase = state.Phase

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
		if panggil("Accept") then sudahAccept = true end
	end
end

----------------------------------------------------------------------
-- Loop
----------------------------------------------------------------------

local function satuSiklus(bot)
	siklusSelesai = false
	sudahOffer, lastReady, lastAccept, sudahAccept = false, nil, nil, false
	curUid = bot.UserId
	local reqCoba = 0

	local ids, info = pilihKirim()
	if not ids then curUid = nil return false, info end
	kirimIds = ids
	log("ke " .. bot.Name .. " kirim:", table.concat(info, ", "))

	while hidup() and not siklusSelesai do
		if S.tolak >= MAKS_TOLAK then curUid = nil return false, S.tolak .. " penolakan beruntun" end

		-- Bot keluar server di tengah: batalkan siklus, coba bot lain.
		if not Players:GetPlayerByUserId(curUid) and not inTrade then
			curUid = nil
			return false, "bot keluar server"
		end

		if inTrade and st then
			S.fase = "bot " .. bot.Name .. " phase=" .. tostring(st.Phase)
			tanganiState()
			task.wait(0.4)
		else
			if plr:GetAttribute("TradeUnlocked") ~= true then
				S.fase = "TradeUnlocked belum aktif di main"
				task.wait(2)
			else
				-- Menyerah sesudah MAKS_REQUEST kali tak direspons, lalu outer
				-- loop menaruhnya di cooldown dan mencoba bot berikutnya. Ini
				-- yang mencegah main macet di satu bot yang tak mau trade.
				reqCoba = reqCoba + 1
				if reqCoba > MAKS_REQUEST then
					curUid = nil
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
