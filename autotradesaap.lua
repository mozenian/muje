local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local CosmeticUtil = require(ReplicatedStorage.Shared.Utilities.CosmeticUtil)
local PlayerData = require(ReplicatedStorage.Shared.Modules.DataReceiver.PlayerData)
local TradeRemotes = ReplicatedStorage.Remotes.Trade

local TARGET_USERNAME = "keekeekitty6"
local AUTO_READY_ACCEPT = true

-- Sesudah SEMUA item target terkirim, keluar instan ke lobby (balik home).
-- Default ON (diminta). Matikan: getgenv().AutoTradeConfig={KeluarSetelahSelesai=false}
local CFG = (type(getgenv().AutoTradeConfig) == "table") and getgenv().AutoTradeConfig or {}
local KELUAR_SELESAI = CFG.KeluarSetelahSelesai ~= false

-- Kirim SEMUA pack (karakter) di backpack juga. Default ON (diminta).
-- Matikan: getgenv().AutoTradeConfig={SendPacks=false}
local SEND_PACKS = CFG.SendPacks ~= false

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
	return TARGET_USERNAME == "" or string.lower(tostring(name or "")) == string.lower(TARGET_USERNAME)
end

local function collectItemIds()
	local ids, slots, slotCount = {}, {}, 0
	local getItems = CosmeticUtil.GetPlayerStacks or CosmeticUtil.GetPlayerItems
	if getItems then
		for _, v in getItems(LocalPlayer) do
			local cid = type(v) == "table" and v.CosmeticId
			if cid and TARGET_ITEMS[cid] and type(v.Id) == "string" then
				if not slots[cid] then
					if slotCount >= 25 then break end
					slots[cid] = true
					slotCount += 1
				end
				table.insert(ids, v.Id)
			end
		end
	end
	-- Pack = entri di Inventory.Packs.Backpack, tiap pack punya Id uuid sendiri.
	-- Trade UI resmi menaruhnya di offer yang sama, jadi Offer menerima uuid ini.
	if SEND_PACKS then
		local inv = PlayerData.Get("Inventory")
		local bp = inv and inv.Packs and inv.Packs.Backpack
		if type(bp) == "table" then
			for _, p in bp do
				if type(p) == "table" and type(p.Id) == "string" then
					table.insert(ids, p.Id)
				end
			end
		end
	end
	return ids
end

local inTrade = false
local lastOfferId, lastReadyId, lastConfirmId = nil, nil, nil
local expectedCount = 0

local function fillOffer(silent)
	local ids = collectItemIds()
	if #ids == 0 then
		expectedCount = 0
		if not silent then warn("[AutoTrade] No target items left") end
		return
	end
	expectedCount = #ids
	local ok, res = pcall(function()
		return TradeRemotes.Offer:InvokeServer(ids)
	end)
	if ok and type(res) == "table" and res.Success then
		print("[AutoTrade] Added", #ids, "items")
	elseif not silent then
		warn("[AutoTrade] Offer failed:", ok and (res and res.Message) or res)
	end
end

TradeRemotes.State.OnClientEvent:Connect(function(state)
	if type(state) ~= "table" then return end
	inTrade = true

	if not (state.Them and isTarget(state.Them.Name)) then return end

	if state.Phase == "Offer" then
		if state.Id ~= lastOfferId then
			lastOfferId = state.Id
			if #(state.You and state.You.Items or {}) == 0 then
				fillOffer(false)
			end
		end
		if AUTO_READY_ACCEPT and state.Id ~= lastReadyId and state.You and not state.You.Ready then
			local count = #(state.You.Items or {})
			if count > 0 and count >= expectedCount then
				lastReadyId = state.Id
				task.wait(0.25)
				pcall(function() TradeRemotes.Ready:InvokeServer(true) end)
			end
		end
	elseif AUTO_READY_ACCEPT and state.Phase == "Confirm" and state.Id ~= lastConfirmId then
		if state.You and not state.You.Accepted then
			lastConfirmId = state.Id
			task.wait(0.25)
			pcall(function() TradeRemotes.Accept:InvokeServer() end)
		end
	end
end)

TradeRemotes.Closed.OnClientEvent:Connect(function()
	inTrade = false
end)

if TARGET_USERNAME ~= "" then
	task.spawn(function()
		while #collectItemIds() > 0 do
			if not inTrade then
				local target
				for _, p in Players:GetPlayers() do
					if string.lower(p.Name) == string.lower(TARGET_USERNAME) then
						target = p
						break
					end
				end

				if target and LocalPlayer:GetAttribute("TradeUnlocked") == true and target:GetAttribute("TradeUnlocked") == true then
					local ok, res = pcall(function()
						return TradeRemotes.Request:InvokeServer(target.UserId)
					end)
					if ok and type(res) == "table" and res.Success then
						print("[AutoTrade] Request sent to", target.Name)
						for _ = 1, 21 do
							task.wait(1)
							if inTrade then break end
						end
					else
						task.wait(3)
					end
				else
					task.wait(3)
				end
			else
				task.wait(1)
			end
		end
		print("[AutoTrade] All target items sent!")

		if KELUAR_SELESAI then
			-- Jangan shutdown saat trade terakhir masih jalan (fase Accept) ->
			-- batch terakhir bisa batal. Tunggu Closed dulu (maks ~5 dtk), beri
			-- jeda singkat agar server benar-benar commit, baru keluar.
			for _ = 1, 10 do
				if not inTrade then break end
				task.wait(0.5)
			end
			task.wait(1)
			print("[AutoTrade] Selesai -> keluar ke lobby (instan)...")
			-- game:Shutdown() memutus koneksi TANPA dialog (balik home seketika).
			-- Kick fallback kalau executor tak mengizinkan Shutdown dari client.
			pcall(function() game:Shutdown() end)
			pcall(function() LocalPlayer:Kick("[AutoTrade] Selesai") end)
		end
	end)
end
