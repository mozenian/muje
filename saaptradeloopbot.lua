--[[
	Trade loop (tutorial) — SISI BOT (penerima) — Steal an Anime Pack.

	Bot = penerima pasif: selama jalan ia melayani SETIAP Request dari main
	(Ready + Accept), menerima unit, lalu siap lagi. Tutorial cukup satu trade;
	menerima lebih dari sekali tidak masalah. Dihentikan manual (atau oleh user
	saat main sudah keliling semua bot).

	CLAIM INDEX menyatu di sini (2026-12-13), BUKAN script terpisah: tiap kali
	unit baru masuk lewat trade, entri Index yang baru terbuka ditebus hadiahnya
	(Cash/Speed/Boost). "Index Unlocked" menempel permanen begitu sebuah unit
	PERNAH dimiliki, jadi hadiahnya tetap bisa diklaim walau unit-nya ditrade
	keluar lagi. Mekanisme claim diukur di saap_claim_index.lua: Claim All di UI
	cuma menyambar mutasi terpilih, jadi "all" sungguhan WAJIB diulang untuk entri
	polos (nil) DAN tiap mutasi. Matikan dengan SAAPTradeConfig.ClaimIndex=false.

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
local LOG = opt("Log", true) ~= false
local MAKS_TOLAK = tonumber(opt("MaksTolak", 5)) or 5

_G.__SAAP_TB2_GEN = (_G.__SAAP_TB2_GEN or 0) + 1
local GEN = _G.__SAAP_TB2_GEN
if _G.__SAAP_TB2_STOP then pcall(_G.__SAAP_TB2_STOP) end

local S = { jalan = true, fase = "boot", tolak = 0, diterima = 0 }
local function hidup() return S.jalan and GEN == _G.__SAAP_TB2_GEN end
_G.__SAAP_TB2_STOP = function() S.jalan = false end
getgenv().SAAPTradeBotStop = _G.__SAAP_TB2_STOP
getgenv().SAAPTradeBotInfo = function()
	return { jalan = S.jalan, fase = S.fase, tolak = S.tolak, diterima = S.diterima,
		indexDiklaim = S.indexDiklaim or 0 }
end

local function log(...) if LOG then print("[TRADE-BOT2]", ...) end end

if MAIN == "" then
	log("BERHENTI: getgenv().SAAPTradeConfig.Main wajib diisi username main")
	return
end

----------------------------------------------------------------------
-- Remote
----------------------------------------------------------------------

local Trade = RS:WaitForChild("Remotes"):WaitForChild("Trade")
local plr = Players.LocalPlayer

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

local function dariMain(x)
	return x and string.lower(tostring(x.Name or x)) == string.lower(MAIN)
end

----------------------------------------------------------------------
-- Claim Index (INLINE — menyatu, bukan script terpisah)
----------------------------------------------------------------------

local CLAIM_INDEX = opt("ClaimIndex", true) ~= false
local CLAIM_JEDA = tonumber(opt("ClaimJeda", 0.35)) or 0.35
-- Pengaman putaran: tiap mutasi dipanggil sampai NothingToClaim; batas ini
-- menjaga dari loop tak berujung kalau server terus balas angka > 0.
local CLAIM_MAKS_PUTARAN = tonumber(opt("ClaimMaksPutaran", 40)) or 40

local ClaimReward, MutOrder
do
	-- Path persis seperti saap_claim_index.lua yang sudah terukur di akun bot.
	local okR, Remotes = pcall(require, RS.Shared.Modules.Remotes)
	if okR and type(Remotes) == "table" and type(Remotes.Get) == "function" then
		ClaimReward = Remotes.Get("Index", "ClaimReward")
	end
	local okM, MC = pcall(require, RS.Shared.Configs.MutationConfig)
	if okM and type(MC) == "table" and type(MC.Order) == "table" then
		MutOrder = MC.Order
	end
end

-- Satu "drain": ClaimReward(nil, nil, mutasi) berulang sampai server berhenti
-- memberi (success ~= true atau jumlah 0). mutasi=nil = entri polos.
-- Balasan: (success, reason, jumlah, hadiah).
local function drain(mutasi)
	local total, cash, speed, boost = 0, 0, 0, 0
	for _ = 1, CLAIM_MAKS_PUTARAN do
		if not hidup() then break end
		local ok, success, _reason, jumlah, hadiah = pcall(function()
			return ClaimReward:Invoke(nil, nil, mutasi)
		end)
		if not ok or success ~= true then break end
		local n = tonumber(jumlah) or 0
		if n <= 0 then break end
		total = total + n
		if type(hadiah) == "table" then
			cash = cash + (tonumber(hadiah.Cash) or 0)
			speed = speed + (tonumber(hadiah.Speed) or 0)
			boost = boost + (tonumber(hadiah.Boost) or 0)
		end
		task.wait(CLAIM_JEDA)
	end
	return total, cash, speed, boost
end

-- Claim semua: entri polos (nil) DULU, lalu tiap mutasi. Sekali nil cuma
-- menyambar mutasi terpilih di UI (terukur: nil beri 4 entri lalu
-- NothingToClaim padahal 12 tersisa), jadi "all" wajib keliling semua mutasi.
local function claimIndexAll()
	if not CLAIM_INDEX or not ClaimReward then return end
	local total, cash, speed, boost = drain(nil)
	if type(MutOrder) == "table" then
		for _, mutasi in ipairs(MutOrder) do
			if not hidup() then break end
			local t, c, s, b = drain(mutasi)
			total, cash, speed, boost = total + t, cash + c, speed + s, boost + b
			task.wait(CLAIM_JEDA)
		end
	end
	S.indexDiklaim = (S.indexDiklaim or 0) + total
	if total > 0 then
		log(string.format("claim index: +%d entri | cash +%s speed +%s boost +%s (total %d)",
			total, tostring(cash), tostring(speed), tostring(boost), S.indexDiklaim))
	end
end

----------------------------------------------------------------------
-- Mesin keadaan: penerima pasif
----------------------------------------------------------------------

local inTrade = false
local st = nil
local antrean = {}
local lastReady, lastAccept = nil, nil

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
	lastReady, lastAccept = nil, nil
	S.diterima = S.diterima + 1
	log("terima trade selesai (total " .. S.diterima .. ")")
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

	-- Penerima: Ready saat main sudah menaruh unit, lalu Accept di Confirm.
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

----------------------------------------------------------------------
-- Loop
----------------------------------------------------------------------

task.spawn(function()
	log("gen " .. GEN .. " mulai. main=" .. MAIN)

	-- Tebus Index yang mungkin sudah bisa diklaim dari unit yang sudah dimiliki.
	claimIndexAll()
	local lastClaim = S.diterima

	while hidup() do
		if S.tolak >= MAKS_TOLAK then
			S.fase = "BERHENTI: " .. S.tolak .. " penolakan beruntun"
			log(S.fase)
			S.jalan = false
			return
		end

		if inTrade and st then
			S.fase = "trade phase=" .. tostring(st.Phase)
			tanganiState()
			task.wait(0.4)
		else
			-- Unit baru saja masuk lewat trade -> entri Index baru terbuka, tebus.
			if S.diterima > lastClaim then
				lastClaim = S.diterima
				claimIndexAll()
			end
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
		end
	end

	S.fase = "berhenti. diterima=" .. S.diterima
	log(S.fase)
	S.jalan = false
end)

log("terpasang. getgenv().SAAPTradeBotInfo() untuk status, SAAPTradeBotStop() untuk berhenti")

-- @MOZEFRAME-EOF@
