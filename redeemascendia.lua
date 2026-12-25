-- Ascendia Online - auto redeem code
-- BUILD 2026-12-26a | pacer sadar-rate-limit + cache per-akun
--
-- MODEL RATE LIMIT (DIUKUR LANGSUNG di server, bukan tebakan -- lihat Settings.Redeem ->
-- NetRay Request {Action="Redeem"}). Server balas {ok=bool, message=string}. Ada DUA lapis:
--   1) "Slow down a moment"      -> jarak antar-request kependekan. Diukur: jeda 1 dtk KENA,
--                                   jeda 3 dtk BERSIH. Jadi lantai aman = 3 dtk antar request.
--   2) "Too many tries. Wait Ns" -> kuota burst. Diukur: ~5 request beруntun (walau sudah
--                                   dijeda 3 dtk) lalu tembok "Wait 45s" yang menghitung mundur
--                                   (45->42->39...). Server MENYEBUT sendiri berapa detik harus
--                                   nunggu -> kita cukup PATUHI angka itu, tak perlu nebak kuota.
-- KEDUANYA penolakan: code TIDAK ter-redeem -> WAJIB diulang, bukan dilewati. Bug versi lama:
-- jeda 1,8 dtk (< 3) -> sering "Slow down"; dan GIVEUP setelah 6 coba bisa membuang code yang
-- sebenarnya valid saat tembok kuota memakan jatah cobanya. Versi ini: patuhi "Wait Ns",
-- jeda dasar 3 dtk, dan code valid tidak pernah ditinggalkan selama masih kena rate-limit.
--
-- CACHE PER-AKUN: hasil PERMANEN (berhasil / sudah redeemed / kedaluwarsa / tak ada) disimpan di
-- getgenv per UserId. Run berikut di akun yang sama LANGSUNG skip code itu -> nol request -> tak
-- memicu rate limit lagi. Ini kunci efisiensi di akun yang sudah pernah jalan. Error jaringan
-- TIDAK di-cache (biar dicoba lagi lain kali).

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local Settings = require(RS.Modules.Controllers.Settings)
local LP = Players.LocalPlayer

local BASE_GAP   = 3.0   -- jeda minimum antar request (lantai "Slow down" terukur 3 dtk)
local MANY_BUF   = 1.5   -- buffer di atas "Wait Ns" yang disebut server
local MAX_RL      = 8    -- maksimum ulang khusus rate-limit per code (tiap kali patuh server; jarang kepakai)
local MAX_NET     = 3    -- maksimum ulang khusus error jaringan per code
local RESP_TIMEOUT = 8   -- tunggu callback Redeem (NetRay timeout 5 dtk)

local DEFAULT_CODES = {
	"IBYISGOATED",
	"KANESRIGHTABTDATDOE",
	"ANUBISFIX",
	"SubscribeToiaMiLb",
	"SmallDelay",
	"LOVEUGUYS",
	"FORTHECOM",
	"FLOOR3NEW",
	"ANUBIS",
	"AURAFIXMONDAY",
	"LOVEYAGUYS",
	"Sunshine",
	"WhoDecidedThat",
	"FADE",
	"Wrath",
	"500CCU",
	"400CCU",
	"KELIKRBX",
	"100CCU",
}

local function buildList()
	local seen, out = {}, {}
	local function add(list)
		if type(list) ~= "table" then return end
		for _, c in ipairs(list) do
			if type(c) == "string" and c ~= "" and not seen[c] then
				seen[c] = true
				out[#out + 1] = c
			end
		end
	end
	add(DEFAULT_CODES)
	add(getgenv and getgenv().AscendiaCodes) -- panel bisa menambah code lewat getgenv
	return out
end

-- Cache permanen per-akun (UserId) di getgenv -> bertahan antar run di sesi yang sama.
local function cacheFor()
	local g = (getgenv and getgenv()) or _G
	g.__AscendiaRedeemed = g.__AscendiaRedeemed or {}
	local uid = tostring(LP.UserId)
	g.__AscendiaRedeemed[uid] = g.__AscendiaRedeemed[uid] or {}
	return g.__AscendiaRedeemed[uid]
end

-- Satu tembakan: panggil Settings.Redeem, tunggu callback. Balas ok (bool|nil) + pesan.
-- ok==nil khusus untuk gagal-panggil/timeout (error transien, bukan jawaban server).
local function redeemOnce(code)
	local res = { done = false }
	local okCall = pcall(function()
		Settings.Redeem(code, function(ok, msg)
			res.ok = ok
			res.msg = msg
			res.done = true
		end)
	end)
	if not okCall then
		return nil, "panggilan Redeem gagal"
	end
	local t = 0
	while not res.done and t < RESP_TIMEOUT do
		task.wait(0.2)
		t = t + 0.2
	end
	if not res.done then
		return nil, "timeout"
	end
	return res.ok, tostring(res.msg)
end

-- Klasifikasi jawaban server -> { kind, resolved, perm, wait }.
--   resolved = code ini selesai (jangan ulang).  perm = aman di-cache (permanen).
--   wait     = kalau belum resolved, berapa detik tunggu sebelum ulang.
local function classify(ok, msg)
	msg = msg or ""
	if ok == true then
		return { kind = "ok", resolved = true, perm = true }
	end
	-- Rate-limit lapis 2: server menyebut lama tunggu -> patuhi persis (+buffer kecil).
	local n = msg:match("Wait%s+(%d+)%s*s")
	if msg:find("Too many") or n then
		local w = (tonumber(n) or 10) + MANY_BUF
		return { kind = "many", resolved = false, wait = w }
	end
	-- Rate-limit lapis 1: terlalu cepat -> cukup tunggu jeda dasar lalu ulang.
	if msg:find("Slow down") then
		return { kind = "slow", resolved = false, wait = BASE_GAP }
	end
	-- Hasil permanen (boleh di-cache, jangan ulang).
	if msg:find("Already redeemed") then
		return { kind = "already", resolved = true, perm = true }
	end
	if msg:find("expired") then
		return { kind = "expired", resolved = true, perm = true }
	end
	if msg:find("doesn't exist") or msg:find("Invalid") then
		return { kind = "dead", resolved = true, perm = true }
	end
	-- Error jaringan/transien: ulang terbatas, JANGAN cache.
	if ok == nil or msg:find("reach the server") or msg == "timeout" then
		return { kind = "net", resolved = false, wait = BASE_GAP, transient = true }
	end
	-- Pesan tak dikenal: perlakukan selesai (jangan loop tanpa henti), tapi jangan cache.
	return { kind = "other", resolved = true, perm = false }
end

-- Ulang satu code sampai TUNTAS (berhasil / permanen / mentok), selalu mematuhi rate limit.
-- Code valid tidak akan dilewati gara-gara rate limit.
local function redeemUntilResolved(code)
	local rl, net = 0, 0
	while true do
		local ok, msg = redeemOnce(code)
		local c = classify(ok, msg)
		if c.resolved then
			return c.kind, msg, c.perm
		end
		if c.transient then
			net = net + 1
			if net > MAX_NET then return "neterr", msg, false end
		else
			rl = rl + 1
			if rl > MAX_RL then return "retry", msg, false end -- mentok rate-limit; coba lagi run depan
		end
		task.wait(c.wait or BASE_GAP) -- tunggu sesuai arahan server SEBELUM menembak ulang
	end
end

-- ===== jalan =====
local codes = buildList()
local cache = cacheFor()
local n = { ok = 0, already = 0, expired = 0, dead = 0, other = 0, retry = 0, neterr = 0, skip = 0 }

print(("[Ascendia Redeem] BUILD 2026-12-26a | mulai - %d code, jeda %.1fs, patuh 'Wait Ns'"):format(#codes, BASE_GAP))

local fired = 0
for i, code in ipairs(codes) do
	if cache[code] then
		n.skip = n.skip + 1
		print(("[%d/%d] %-22s skip (sudah tuntas di akun ini)"):format(i, #codes, code))
	else
		-- Jeda dasar HANYA antar request sungguhan (bukan setelah skip) -> skip tetap instan.
		if fired > 0 then task.wait(BASE_GAP) end
		fired = fired + 1

		local kind, msg, perm = redeemUntilResolved(code)
		if perm then cache[code] = true end -- hasil permanen -> jangan tanya server lagi lain kali

		if kind == "ok" then
			n.ok = n.ok + 1
			print(("[%d/%d] %-22s BERHASIL - %s"):format(i, #codes, code, tostring(msg)))
		elseif kind == "already" then
			n.already = n.already + 1
			print(("[%d/%d] %-22s sudah pernah"):format(i, #codes, code))
		elseif kind == "expired" then
			n.expired = n.expired + 1
			print(("[%d/%d] %-22s kedaluwarsa"):format(i, #codes, code))
		elseif kind == "dead" then
			n.dead = n.dead + 1
			print(("[%d/%d] %-22s salah/tak ada"):format(i, #codes, code))
		elseif kind == "retry" then
			n.retry = n.retry + 1
			print(("[%d/%d] %-22s rate-limit terus -> coba lagi run depan"):format(i, #codes, code))
		elseif kind == "neterr" then
			n.neterr = n.neterr + 1
			print(("[%d/%d] %-22s gagal jaringan - %s"):format(i, #codes, code, tostring(msg)))
		else
			n.other = n.other + 1
			print(("[%d/%d] %-22s ? - %s"):format(i, #codes, code, tostring(msg)))
		end
	end
end

print(("[Ascendia Redeem] selesai - berhasil:%d sudah:%d kedaluwarsa:%d salah:%d skip:%d ulang:%d net:%d lain:%d")
	:format(n.ok, n.already, n.expired, n.dead, n.skip, n.retry, n.neterr, n.other))
