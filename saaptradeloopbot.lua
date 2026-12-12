--[[
	Trade loop (tutorial) — SISI BOT (penerima) — Steal an Anime Pack.

	Disederhanakan 2026-12-12: dulu terima 5 unit -> claim all index -> kirim 2
	index balik ke main. Sekarang cuma:
	  Terima trade dari main. Titik. Tidak claim index, tidak balikin apa pun.

	Bot = penerima pasif: selama jalan ia melayani SETIAP Request dari main
	(Ready + Accept), menerima 3 unit, lalu siap lagi. Tutorial cukup satu trade;
	menerima lebih dari sekali tidak masalah. Dihentikan manual (atau oleh user
	saat main sudah keliling semua bot).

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
	return { jalan = S.jalan, fase = S.fase, tolak = S.tolak, diterima = S.diterima }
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
