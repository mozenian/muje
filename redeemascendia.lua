local RS = game:GetService("ReplicatedStorage")
local Settings = require(RS.Modules.Controllers.Settings)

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
	add(getgenv and getgenv().AscendiaCodes)
	return out
end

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
	while not res.done and t < 8 do
		task.wait(0.2)
		t = t + 0.2
	end
	if not res.done then
		return nil, "timeout"
	end
	return res.ok, tostring(res.msg)
end

local function waitSeconds(msg)
	if not msg then return nil end
	local n = msg:match("Wait%s+(%d+)%s*s")
	if n then return tonumber(n) + 1 end
	if msg:find("Slow down") then return 2 end
	if msg:find("Too many") then return 6 end
	return nil
end

local function redeemCode(code)
	local tries = 0
	while tries < 6 do
		tries = tries + 1
		local ok, msg = redeemOnce(code)
		if ok == true then
			return "OK", msg
		end
		local wait = waitSeconds(msg)
		if wait then
			task.wait(wait)
		elseif ok == nil then
			task.wait(2)
		else
			return "DONE", msg
		end
	end
	return "GIVEUP", "kena rate-limit terus"
end

local codes = buildList()
print(string.format("[Ascendia Redeem] mulai - %d code", #codes))

local nOK, nAlready, nExpired, nDead, nOther = 0, 0, 0, 0, 0
local attempts = 0

for i, code in ipairs(codes) do
	if attempts > 0 and attempts % 3 == 0 then
		task.wait(6)
	end
	attempts = attempts + 1

	local status, msg = redeemCode(code)
	if status == "OK" then
		nOK = nOK + 1
		print(string.format("[%d/%d] %-22s BERHASIL - %s", i, #codes, code, msg))
	elseif msg and msg:find("Already redeemed") then
		nAlready = nAlready + 1
		print(string.format("[%d/%d] %-22s sudah pernah", i, #codes, code))
	elseif msg and msg:find("expired") then
		nExpired = nExpired + 1
		print(string.format("[%d/%d] %-22s kedaluwarsa", i, #codes, code))
	elseif msg and msg:find("doesn't exist") then
		nDead = nDead + 1
		print(string.format("[%d/%d] %-22s salah/tak ada", i, #codes, code))
	else
		nOther = nOther + 1
		print(string.format("[%d/%d] %-22s ? - %s", i, #codes, code, tostring(msg)))
	end

	task.wait(1.8)
end

print(string.format(
	"[Ascendia Redeem] selesai - berhasil:%d sudah:%d kedaluwarsa:%d salah:%d lain:%d",
	nOK, nAlready, nExpired, nDead, nOther))
