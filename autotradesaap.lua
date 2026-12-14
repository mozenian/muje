--!nocheck
-- AutoTrade (versi aman)
-- Target: TARGET_USERNAME. Kirim semua item target + (opsional) semua pack, auto Ready & Accept.
-- Config opsional lewat getgenv().AutoTradeConfig = { SendPacks=false, KeluarSetelahSelesai=false, MaxSlots=25 }
--
-- Perbaikan dari versi sebelumnya:
--  1. state.Them dipakai (server menamai sisi lawan "Them"), dengan fallback Theme kalau ada.
--  2. GetPlayerStacks dicoba dulu lalu GetPlayerItems; hasilnya di-dedup per Id (uuid), bukan per jenis.
--  3. Batas slot dihitung dari jumlah Id unik yang benar-benar masuk offer, satu tempat saja.
--  4. Pack ikut kena batas slot & dedup.
--  5. expectedCount di-reset saat offer kosong / trade ditutup.
--  6. Semua yang bisa error dibungkus pcall, termasuk PlayerData.Get dan akses Inventory.
--  7. State yang datang dari server divalidasi tipe-nya sebelum dipakai.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local TradeRemotes = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Trade")

local function safeRequire(parent, name)
	local ok, mod = pcall(function()
		return require(parent:WaitForChild(name, 10))
	end)
	if ok then return mod end
	warn("[AutoTrade] require gagal:", name, mod)
	return nil
end

local CosmeticUtil = safeRequire(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Utilities"), "CosmeticUtil")
local PlayerData = safeRequire(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Modules"):WaitForChild("DataReceiver"), "PlayerData")

local TARGET_USERNAME = "keekeekitty6"
local AUTO_READY_ACCEPT = true

local CFG = (type(getgenv().AutoTradeConfig) == "table") and getgenv().AutoTradeConfig or {}
local KELUAR_SELESAI = CFG.KeluarSetelahSelesai ~= false
local SEND_PACKS = CFG.SendPacks ~= false
local MAX_SLOTS = tonumber(CFG.MaxSlots) or 25

local TARGET_ITEMS = {
	Essence = true,
	GoldenSeal = true,
	DemonicSyringe = true,
	PermafrostSyringe = true,
	DemonSpiritFragment = true,
	BlackFlameFragment = true,
	DarkMetalFragment = true,
	BaryonFragment = true,
	SunGodFragment = true,
	StarFragment = true,
	StarShard = true,
	UniversalShard = true,
	TimeSkip = true,
	GradeSpell = true,
	MutateMachine = true,
	TraitReroll = true,
}

local function isTarget(name)
	if type(name) ~= "string" then return false end
	if TARGET_USERNAME == "" then return true end
	return string.lower(name) == string.lower(TARGET_USERNAME)
end

-- Ambil nama lawan dari state, apa pun bentuk field yang dipakai server.
local function themName(state)
	local them = state.Them or state.Theme
	if type(them) == "table" then return them.Name end
	return nil
end

local function collectItemIds()
	local ids, seen, seenSlot = {}, {}, {}
	local slots = 0
	local full = false

	local function push(id)
		if full or type(id) ~= "string" or seen[id] then return end
		seen[id] = true
		table.insert(ids, id)
		if #ids >= MAX_SLOTS then full = true end
	end

	-- 1) Item target dari cosmetic inventory (stacks dulu, lalu items).
	if CosmeticUtil then
		local getItems = CosmeticUtil.GetPlayerStacks or CosmeticUtil.GetPlayerItems
		if getItems then
			local ok, list = pcall(getItems, LocalPlayer)
			if ok and type(list) == "table" then
				for _, v in list do
					if full then break end
					local cid = type(v) == "table" and v.CosmeticId
					if cid and TARGET_ITEMS[cid] then
						-- Satu jenis item cukup satu slot di offer.
						if not seenSlot[cid] then
							seenSlot[cid] = true
							slots += 1
						end
						push(v.Id)
					end
				end
			elseif not ok then
				warn("[AutoTrade] gagal baca inventory:", list)
			end
		end
	end

	-- 2) Pack dari backpack.
	if SEND_PACKS and not full and PlayerData then
		local ok, bp = pcall(function()
			local inv = PlayerData.Get("Inventory")
			return inv and inv.Packs and inv.Packs.Backpack
		end)
		if ok and type(bp) == "table" then
			for _, p in bp do
				if full then break end
				if type(p) == "table" then push(p.Id) end
			end
		elseif not ok then
			warn("[AutoTrade] gagal baca pack:", bp)
		end
	end

	return ids
end

local inTrade = false
local lastOfferId, lastReadyId, lastConfirmId
local expectedCount = 0
local running = true

local function fillOffer(silent)
	local ids = collectItemIds()
	expectedCount = #ids
	if expectedCount == 0 then
		if not silent then warn("[AutoTrade] Tidak ada item target tersisa") end
		return
	end
	local ok, res = pcall(function()
		return TradeRemotes.Offer:InvokeServer(ids)
	end)
	if ok and type(res) == "table" and res.Success then
		print("[AutoTrade] Masuk", expectedCount, "item")
	else
		expectedCount = 0
		if not silent then
			warn("[AutoTrade] Offer gagal:", ok and (res and res.Message) or res)
		end
	end
end

TradeRemotes.State.OnClientEvent:Connect(function(state)
	if type(state) ~= "table" then return end
	inTrade = true

	if not isTarget(themName(state)) then return end

	local id = state.Id
	local you = type(state.You) == "table" and state.You or {}
	local youCount = type(you.Items) == "table" and #you.Items or 0

	if state.Phase == "Offer" then
		if id ~= lastOfferId then
			lastOfferId = id
			if youCount == 0 then fillOffer(false) end
		end

		if AUTO_READY_ACCEPT and id ~= lastReadyId and not you.Ready then
			if youCount > 0 and youCount >= expectedCount then
				lastReadyId = id
				task.wait(0.25)
				pcall(function() TradeRemotes.Ready:InvokeServer(true) end)
			end
		end
	elseif AUTO_READY_ACCEPT and state.Phase == "Confirm" then
		if id ~= lastConfirmId and not you.Accepted then
			lastConfirmId = id
			task.wait(0.25)
			pcall(function() TradeRemotes.Accept:InvokeServer() end)
		end
	end
end)

TradeRemotes.Closed.OnClientEvent:Connect(function()
	inTrade = false
	expectedCount = 0
end)

local function findTarget()
	for _, p in Players:GetPlayers() do
		if isTarget(p.Name) then return p end
	end
	return nil
end

local function tradeUnlocked(plr)
	local ok, v = pcall(function()
		return plr:GetAttribute("TradeUnlocked")
	end)
	return ok and v == true
end

task.spawn(function()
	local leftover = #collectItemIds()
	while running and leftover > 0 do
		if inTrade then
			task.wait(1)
		else
			local target = findTarget()
			local ok, res
			if target and tradeUnlocked(LocalPlayer) and tradeUnlocked(target) then
				ok, res = pcall(function()
					return TradeRemotes.Request:InvokeServer(target.UserId)
				end)
			end

			if ok and type(res) == "table" and res.Success then
				print("[AutoTrade] Request terkirim ke", target.Name)
				for _ = 1, 21 do
					task.wait(1)
					if inTrade then break end
				end
			else
				if ok and res then
					warn("[AutoTrade] Request ditolak:", type(res) == "table" and res.Message or res)
				end
				task.wait(3)
			end
		end
		leftover = #collectItemIds()
	end

	if not running then return end
	print("[AutoTrade] Semua item target terkirim!")

	if not KELUAR_SELESAI then return end

	-- Jangan putus saat trade terakhir masih terbuka: batch terakhir bisa batal.
	for _ = 1, 10 do
		if not inTrade then break end
		task.wait(0.5)
	end
	task.wait(1)
	print("[AutoTrade] Selesai -> keluar ke lobby")
	pcall(function() game:Shutdown() end)
	task.wait(1)
	if game.JobId ~= "" then
		pcall(function() LocalPlayer:Kick("[AutoTrade] Selesai") end)
	end
end)
