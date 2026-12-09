local Players = game:GetService("Players")
local WS = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")

local S = {}
S.raw = (type(getgenv().SAAPDungeonConfig) == "table") and getgenv().SAAPDungeonConfig or {}

local function opt(key, fallback)
	local v = S.raw[key]
	if v == nil then return fallback end
	return v
end

S.cfg = {
	Particles    = opt("Particles", true),
	Beams        = opt("Beams", true),
	Lights       = opt("Lights", true),
	Highlights   = opt("Highlights", true),
	Decals       = opt("Decals", true),
	Shadows      = opt("Shadows", true),
	MeshFidelity = opt("MeshFidelity", true),
	PostEffects  = opt("PostEffects", true),
	HudSpam      = opt("HudSpam", true),
	HudTargets   = opt("HudTargets", { "DungeonHud", "Notifications" }),
	WorldText    = opt("WorldText", true),
	KeepOverhead = opt("KeepOverhead", false),
	FreezeAnim   = opt("FreezeAnim", true),
	DropAnimator = opt("DropAnimator", true),
	HudKill      = opt("HudKill", { "Bottom/UnitBar", "TeamHealth" }),
	CameraShake  = opt("CameraShake", true),
	RenderFx     = opt("RenderFx", true),
	RenderFxList = opt("RenderFxList", { "SpeedLines" }),
	MyAura       = opt("MyAura", true),
	GameSettings = opt("GameSettings", true),
	SettingsWant = opt("SettingsWant", {
		{ "DungeonVFX", "OFF" },
		{ "Potato", "ON" },
		{ "DamageNumbers", "OFF" },
		{ "NoCutscenes", "ON" },
	}),
	StripRoom    = opt("StripRoom", true),
	RoomKeep     = opt("RoomKeep", { "Arena", "InvisibleWalls", "EnemySpawns", "PlayerSpawn", "Root" }),
	Batch        = opt("Batch", 400),
	Quiet        = opt("Quiet", false),
}

_G.__SAAPDG_GEN = (_G.__SAAPDG_GEN or 0) + 1
local GEN = _G.__SAAPDG_GEN
if _G.__SAAPDG_STOP then pcall(_G.__SAAPDG_STOP) end

S.running = true
S.conns = {}
S.n = { fxOff = 0, light = 0, decal = 0, hud = 0, text = 0, anim = 0, shake = 0, render = 0, room = 0 }

local function log(...)
	if not S.cfg.Quiet then print("[DUNGEON]", ...) end
end

local function alive()
	return S.running and GEN == _G.__SAAPDG_GEN
end

_G.__SAAPDG_STOP = function()
	S.running = false
	for _, c in ipairs(S.conns) do pcall(function() c:Disconnect() end) end
	S.conns = {}
end
getgenv().SAAPDungeonStop = _G.__SAAPDG_STOP
getgenv().SAAPDungeonInfo = function()
	return { running = S.running, hasil = S.n }
end

local function myChar()
	local p = Players.LocalPlayer
	return p and p.Character
end

local function mine(inst)
	local c = myChar()
	if not c then return false end
	return inst == c or inst:IsDescendantOf(c)
end

local function handleWorld(d)
	if not alive() then return end

	if d:IsA("ParticleEmitter") or d:IsA("Smoke") or d:IsA("Fire") or d:IsA("Sparkles") then
		if S.cfg.Particles and (S.cfg.MyAura or not mine(d)) then
			if d.Enabled then
				d.Enabled = false
				S.n.fxOff = S.n.fxOff + 1
			end
			if d:IsA("ParticleEmitter") then pcall(function() d:Clear() end) end
		end
		return
	end

	if d:IsA("Beam") or d:IsA("Trail") then
		if S.cfg.Beams and (S.cfg.MyAura or not mine(d)) and d.Enabled then
			d.Enabled = false
			S.n.fxOff = S.n.fxOff + 1
		end
		return
	end

	if d:IsA("Light") then
		if S.cfg.Lights then
			d:Destroy()
			S.n.light = S.n.light + 1
		end
		return
	end

	if d:IsA("Highlight") or d:IsA("SelectionBox") then
		if S.cfg.Highlights then
			d:Destroy()
			S.n.light = S.n.light + 1
		end
		return
	end

	if d:IsA("Decal") or d:IsA("Texture") then
		if S.cfg.Decals and not mine(d) then
			d:Destroy()
			S.n.decal = S.n.decal + 1
		end
		return
	end

	if d:IsA("BillboardGui") then
		if S.cfg.WorldText and not mine(d) then
			if not (S.cfg.KeepOverhead and d.Name:lower():find("overhead")) then
				d:Destroy()
				S.n.text = S.n.text + 1
			end
		end
		return
	end

	if d:IsA("BasePart") then
		if S.cfg.Shadows and d.CastShadow then d.CastShadow = false end
		if S.cfg.MeshFidelity and d:IsA("MeshPart")
			and d.RenderFidelity ~= Enum.RenderFidelity.Performance then
			d.RenderFidelity = Enum.RenderFidelity.Performance
		end
		return
	end

	if S.cfg.FreezeAnim and not mine(d) then
		if d:IsA("Animator") then
			local ok, tracks = pcall(function() return d:GetPlayingAnimationTracks() end)
			if ok and type(tracks) == "table" then
				for _, t in ipairs(tracks) do
					pcall(function() t:Stop(0) end)
					S.n.anim = S.n.anim + 1
				end
			end
			if S.cfg.DropAnimator then
				pcall(function() d:Destroy() end)
				S.n.anim = S.n.anim + 1
			end
			return
		end
		if (d:IsA("LocalScript") or d:IsA("Script")) and d.Name == "Animate" then
			d.Disabled = true
			pcall(function() d:Destroy() end)
			S.n.anim = S.n.anim + 1
		end
	end
end

local function handleHud(d)
	if not alive() then return end
	if d:IsA("Frame") or d:IsA("ImageLabel") then
		d:Destroy()
		S.n.hud = S.n.hud + 1
	end
end

local function sweepWorld()
	local kids = WS:GetDescendants()
	local batch = math.max(100, tonumber(S.cfg.Batch) or 400)
	for i, d in ipairs(kids) do
		if not alive() then return 0 end
		pcall(handleWorld, d)
		if i % batch == 0 then task.wait() end
	end
	return #kids
end

local function applyLighting()
	pcall(function()
		Lighting.GlobalShadows = false
		Lighting.Brightness = 1
	end)
	if not S.cfg.PostEffects then return end
	for _, d in ipairs(Lighting:GetChildren()) do
		if d:IsA("PostEffect") or d:IsA("Atmosphere") then
			pcall(function() d:Destroy() end)
		end
	end
	pcall(function()
		local t = WS:FindFirstChildOfClass("Terrain")
		local c = t and t:FindFirstChildOfClass("Clouds")
		if c then c:Destroy() end
	end)
end

local function killCameraShake()
	local shared = game:GetService("ReplicatedStorage"):FindFirstChild("Shared")
	local mods = shared and shared:FindFirstChild("Modules")
	local csInst = mods and mods:FindFirstChild("CameraShaker")
	if not csInst then return 0 end

	local ok, CS = pcall(require, csInst)
	if not ok or type(CS) ~= "table" then return 0 end

	local kosong = function() end
	local n = 0
	for _, nama in ipairs({ "Shake", "ShakeOnce", "ShakeSustain", "StartShake", "ShakeSustained" }) do
		if type(rawget(CS, nama)) == "function" then
			if pcall(function() CS[nama] = kosong end) then n = n + 1 end
		end
	end

	if type(getgc) == "function" then
		for _, v in pairs(getgc(true)) do
			if type(v) == "table" and rawget(v, "_camShakeInstances") and rawget(v, "_running") then
				pcall(function() v:Stop() end)
				n = n + 1
			end
		end
	end
	S.n.shake = S.n.shake + n
	return n
end

local function killRenderFx()
	if type(getconnections) ~= "function" then return 0 end
	local blok = {}
	for _, nm in ipairs(S.cfg.RenderFxList or {}) do blok[tostring(nm):lower()] = true end

	local n = 0
	for _, sig in ipairs({ "RenderStepped", "Heartbeat" }) do
		local ok, conns = pcall(getconnections, RunService[sig])
		if ok and type(conns) == "table" then
			for _, c in ipairs(conns) do
				local okf, fn = pcall(function() return c.Function end)
				if okf and type(fn) == "function" then
					local oks, src = pcall(debug.info, fn, "s")
					if oks and src then
						local nama = tostring(src):match("([^%.]+)$")
						if nama and blok[nama:lower()] then
							pcall(function() c:Disable() end)
							n = n + 1
						end
					end
				end
			end
		end
	end
	S.n.render = S.n.render + n
	return n
end

local function stripRoom()
	local room = WS:FindFirstChild("DungeonRoom")
	if not room then return 0 end

	local simpan = {}
	for _, nm in ipairs(S.cfg.RoomKeep or {}) do simpan[tostring(nm):lower()] = true end

	local n = 0
	for _, c in ipairs(room:GetChildren()) do
		if not alive() then break end
		if not simpan[c.Name:lower()] then
			n = n + #c:GetDescendants() + 1
			pcall(function() c:Destroy() end)
			task.wait()
		end
	end
	S.n.room = (S.n.room or 0) + n
	return n
end

local function settingsPanel()
	local pg = Players.LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then return nil end
	for _, d in ipairs(pg:GetDescendants()) do
		if d.Name == "DungeonVFX" and d.Parent then return d.Parent end
	end
	return nil
end

local function toggleState(row)
	for _, d in ipairs(row:GetDescendants()) do
		if d:IsA("TextLabel") then
			local t = tostring(d.Text):upper()
			if t == "ON" or t == "OFF" then return t end
		end
	end
	return nil
end

local function pressToggle(row)
	local bar = row:FindFirstChild("ControlBar")
	local btn = bar and bar:FindFirstChild("Btn")
	if not btn then return false end
	if type(getconnections) ~= "function" then
		return pcall(function() firesignal(btn.Activated) end)
	end
	for _, sig in ipairs({ "Activated", "MouseButton1Click" }) do
		local ok, conns = pcall(getconnections, btn[sig])
		if ok and type(conns) == "table" and #conns > 0 then
			for _, c in ipairs(conns) do pcall(function() c:Fire() end) end
			return true
		end
	end
	return false
end

local function applyGameSettings()
	local panel = settingsPanel()
	if not panel then return "panel tidak ketemu" end

	local hasil = {}
	for _, pasangan in ipairs(S.cfg.SettingsWant or {}) do
		local nama, mau = pasangan[1], tostring(pasangan[2]):upper()
		local row = panel:FindFirstChild(nama)
		if not row then
			hasil[#hasil + 1] = nama .. "=tidak ada"
		else
			local ok = false
			for _ = 1, 3 do
				if toggleState(row) == mau then ok = true break end
				if not pressToggle(row) then break end
				task.wait(1)
			end
			if not ok then ok = (toggleState(row) == mau) end
			hasil[#hasil + 1] = nama .. "=" .. (ok and mau or ("GAGAL/" .. tostring(toggleState(row))))
			if ok then S.n.setting = (S.n.setting or 0) + 1 end
		end
	end
	return table.concat(hasil, " ")
end

local function killHudParts()
	local pg = Players.LocalPlayer:FindFirstChild("PlayerGui")
	local hud = pg and pg:FindFirstChild("DungeonHud")
	if not hud then return 0 end

	local n = 0
	for _, jalur in ipairs(S.cfg.HudKill or {}) do
		local node = hud
		for bagian in tostring(jalur):gmatch("[^/]+") do
			node = node and node:FindFirstChild(bagian)
		end
		if node then
			n = n + #node:GetDescendants() + 1
			pcall(function() node:Destroy() end)
		end
	end
	S.n.hudGui = (S.n.hudGui or 0) + n
	return n
end

local function hookHud()
	local pg = Players.LocalPlayer:FindFirstChild("PlayerGui")
	if not pg or not S.cfg.HudSpam then return 0 end

	local n = 0
	for _, nama in ipairs(S.cfg.HudTargets or {}) do
		local gui = pg:FindFirstChild(nama)
		if gui then
			S.conns[#S.conns + 1] = gui.DescendantAdded:Connect(function(d)
				pcall(handleHud, d)
			end)
			n = n + 1
		end
	end

	S.conns[#S.conns + 1] = pg.ChildAdded:Connect(function(g)
		for _, nama in ipairs(S.cfg.HudTargets or {}) do
			if g.Name == nama then
				S.conns[#S.conns + 1] = g.DescendantAdded:Connect(function(d)
					pcall(handleHud, d)
				end)
			end
		end
	end)
	return n
end

task.spawn(function()
	pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
	pcall(applyLighting)

	if S.cfg.GameSettings then
		local ok, r = pcall(applyGameSettings)
		log("setelan game:", ok and tostring(r) or ("gagal " .. tostring(r)))
	end

	if S.cfg.CameraShake then
		local ok, n = pcall(killCameraShake)
		log("camera shake:", ok and tostring(n) or ("gagal " .. tostring(n)))
	end
	if S.cfg.RenderFx then
		local ok, n = pcall(killRenderFx)
		log("render fx:", ok and tostring(n) or ("gagal " .. tostring(n)))
	end

	if S.cfg.StripRoom then
		local ok, n = pcall(stripRoom)
		log("arena-only:", ok and (tostring(n) .. " instance pemandangan dibuang") or ("gagal " .. tostring(n)))
	end

	local okHud, nHud = pcall(killHudParts)
	log("gui unit:", okHud and (tostring(nHud) .. " dibuang") or ("gagal " .. tostring(nHud)))

	local t0 = os.clock()
	local n = sweepWorld()
	local h = hookHud()
	log(string.format("sapuan awal: %d objek %.1f dtk | fxOff=%d decal=%d text=%d hud hook=%d",
		n, os.clock() - t0, S.n.fxOff, S.n.decal, S.n.text, h))

	S.conns[#S.conns + 1] = WS.DescendantAdded:Connect(function(d)
		pcall(handleWorld, d)
	end)

	while alive() do task.wait(5) end
	log("berhenti")
end)

-- @MOZEFRAME-EOF@
