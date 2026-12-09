local Players = game:GetService("Players")
local WS = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")

local S = {}
S.raw = (type(getgenv().SAAPBoostConfig) == "table") and getgenv().SAAPBoostConfig or {}

local function opt(key, fallback)
	local v = S.raw[key]
	if v == nil then return fallback end
	return v
end

S.cfg = {
	Leaderboards  = opt("Leaderboards", true),
	FluidForces   = opt("FluidForces", true),
	Decals        = opt("Decals", true),
	PostEffects   = opt("PostEffects", true),
	Particles     = opt("Particles", true),
	Beams         = opt("Beams", true),
	Lights        = opt("Lights", true),
	Highlights    = opt("Highlights", true),
	Shadows       = opt("Shadows", true),
	FreezeAnim    = opt("FreezeAnim", true),
	DropAnimator  = opt("DropAnimator", true),
	Texts         = opt("Texts", true),
	MyAura        = opt("MyAura", true),
	KeepNpcText   = opt("KeepNpcText", true),
	Clutter       = opt("Clutter", true),
	MeshFidelity  = opt("MeshFidelity", true),
	Enemies       = opt("Enemies", true),
	OtherPens     = opt("OtherPens", true),
	UnownedPens   = opt("UnownedPens", false),
	WipePens      = opt("WipePens", true),
	OtherChars    = opt("OtherChars", false),
	GameSettings  = opt("GameSettings", true),
	SettingsOn    = opt("SettingsOn", { "HideMyUnits", "HideOthersPacks", "HideMyPacks" }),
	SettingsOff   = opt("SettingsOff", { "HideOthersUnits" }),
	Batch         = opt("Batch", 400),
	PenEvery      = opt("PenEvery", 20),
	Quiet         = opt("Quiet", false),
}

_G.__SAAP_GEN = (_G.__SAAP_GEN or 0) + 1
local GEN = _G.__SAAP_GEN
if _G.__SAAP_STOP then pcall(_G.__SAAP_STOP) end

S.running = true
S.conns = {}
S.myPlot = nil
S.n = { killed = 0, fluid = 0, anim = 0, pen = 0, lb = 0, enemy = 0, animate = 0, text = 0 }

local function log(...)
	if not S.cfg.Quiet then print("[SAAP]", ...) end
end

local function alive()
	return S.running and GEN == _G.__SAAP_GEN
end

_G.__SAAP_STOP = function()
	S.running = false
	for _, c in ipairs(S.conns) do pcall(function() c:Disconnect() end) end
	S.conns = {}
end
getgenv().SAAPBoostStop = _G.__SAAP_STOP
getgenv().SAAPBoostInfo = function()
	return { running = S.running, dibuang = S.n, plotKu = S.myPlot and S.myPlot.Name or nil }
end

local CLUTTER = {
	Blimp = true, Eagles = true, AdminAbuseMeteors = true,
	ChristmasGifts = true, Decorations = true, ClientEffects = true,
}

local function myChar()
	local p = Players.LocalPlayer
	return p and p.Character
end

local function mine(inst)
	local c = myChar()
	if not c then return false end
	return inst == c or inst:IsDescendantOf(c)
end

local function inClutter(inst)
	local cur = inst
	while cur and cur.Parent ~= WS do cur = cur.Parent end
	return cur ~= nil and CLUTTER[cur.Name] == true
end

local function inNPCs(inst)
	local npcs = WS:FindFirstChild("NPCs")
	return npcs ~= nil and inst:IsDescendantOf(npcs)
end

local function inGamePacks(inst)
	local g = WS:FindFirstChild("Game")
	local packs = g and g:FindFirstChild("Packs")
	return packs ~= nil and inst:IsDescendantOf(packs)
end

local function handle(d)
	if not alive() then return end

	if S.cfg.Enemies and d:IsA("Model") and d.Name == "Enemy" and inGamePacks(d) then
		d:Destroy()
		S.n.enemy = (S.n.enemy or 0) + 1
		return
	end

	if d:IsA("BasePart") then
		if S.cfg.FluidForces and d.EnableFluidForces then
			d.EnableFluidForces = false
			S.n.fluid = S.n.fluid + 1
		end
		if S.cfg.Shadows and d.CastShadow then d.CastShadow = false end
		if S.cfg.MeshFidelity and d:IsA("MeshPart")
			and d.RenderFidelity ~= Enum.RenderFidelity.Performance then
			d.RenderFidelity = Enum.RenderFidelity.Performance
		end
		if S.cfg.Clutter and inClutter(d) and not mine(d) then
			d:Destroy()
			S.n.killed = S.n.killed + 1
		end
		return
	end

	if (d:IsA("Decal") or d:IsA("Texture")) then
		if S.cfg.Decals and not mine(d) then
			d:Destroy()
			S.n.killed = S.n.killed + 1
		end
		return
	end

	if d:IsA("ParticleEmitter") or d:IsA("Smoke") or d:IsA("Fire") or d:IsA("Sparkles") then
		if S.cfg.Particles and (S.cfg.MyAura or not mine(d)) then
			d:Destroy()
			S.n.killed = S.n.killed + 1
		end
		return
	end

	if d:IsA("Beam") or d:IsA("Trail") then
		if S.cfg.Beams and (S.cfg.MyAura or not mine(d)) then
			d:Destroy()
			S.n.killed = S.n.killed + 1
		end
		return
	end

	if d:IsA("BillboardGui") or d:IsA("SurfaceGui") then
		if S.cfg.Texts and not mine(d) then
			if not (S.cfg.KeepNpcText and inNPCs(d)) then
				d:Destroy()
				S.n.text = (S.n.text or 0) + 1
			end
		end
		return
	end

	if d:IsA("Light") then
		if S.cfg.Lights then
			d:Destroy()
			S.n.killed = S.n.killed + 1
		end
		return
	end

	if d:IsA("Highlight") or d:IsA("SelectionBox") then
		if S.cfg.Highlights then
			d:Destroy()
			S.n.killed = S.n.killed + 1
		end
		return
	end

	if S.cfg.FreezeAnim and not mine(d) and not inNPCs(d) then
		if d:IsA("Animator") then
			local ok, tracks = pcall(function() return d:GetPlayingAnimationTracks() end)
			if ok and type(tracks) == "table" then
				for _, t in ipairs(tracks) do
					pcall(function() t:Stop(0) end)
					S.n.anim = S.n.anim + 1
				end
			end
			if S.cfg.DropAnimator then pcall(function() d:Destroy() end) end
			return
		end
		if (d:IsA("LocalScript") or d:IsA("Script")) and d.Name == "Animate" then
			d.Disabled = true
			pcall(function() d:Destroy() end)
			S.n.animate = (S.n.animate or 0) + 1
			return
		end
	end
end

local function handleGui(d)
	if not alive() then return end
	if not (d:IsA("SurfaceGui") or d:IsA("BillboardGui")) then return end
	if not S.cfg.Leaderboards then return end
	if not d.Name:lower():find("leaderboard") then return end
	d:Destroy()
	S.n.lb = S.n.lb + 1
end

local function sweepOnce(root, fn)
	local kids = root:GetDescendants()
	local batch = math.max(100, tonumber(S.cfg.Batch) or 400)
	for i, d in ipairs(kids) do
		if not alive() then return end
		pcall(fn, d)
		if i % batch == 0 then task.wait() end
	end
	return #kids
end

local function applyLighting()
	pcall(function()
		Lighting.GlobalShadows = false
		Lighting.Brightness = 1
	end)
	for _, d in ipairs(Lighting:GetChildren()) do
		if d:IsA("PostEffect") or d:IsA("Atmosphere") or d:IsA("Sky") then
			pcall(function() d:Destroy() end)
		end
	end
	pcall(function()
		local t = WS:FindFirstChildOfClass("Terrain")
		local c = t and t:FindFirstChildOfClass("Clouds")
		if c then c:Destroy() end
	end)
end

local function plotOwnerId(plot)
	for _, d in ipairs(plot:GetDescendants()) do
		for k, v in pairs(d:GetAttributes()) do
			if tostring(k):lower():find("owneruserid") then
				local id = tonumber(v)
				if id and id > 0 then return id end
			end
		end
	end
	return nil
end

local function plotOwnerName(plot)
	for _, d in ipairs(plot:GetDescendants()) do
		if d:IsA("TextLabel") and type(d.Text) == "string" then
			local at = d.Text:match("^@(%S+)")
			if at then return at end
		end
	end
	return nil
end

local function stripPlot(plot)
	local n = 0
	if S.cfg.WipePens then
		for _, c in ipairs(plot:GetChildren()) do
			n = n + 1 + #c:GetDescendants()
			pcall(function() c:Destroy() end)
			task.wait()
		end
		return n
	end
	for i, d in ipairs(plot:GetDescendants()) do
		if d:IsA("BasePart") or d:IsA("Decal") or d:IsA("Texture")
			or d:IsA("ParticleEmitter") or d:IsA("Beam") or d:IsA("Trail")
			or d:IsA("BillboardGui") or d:IsA("SurfaceGui") or d:IsA("Light") then
			pcall(function() d:Destroy() end)
			n = n + 1
		end
		if i % 300 == 0 then task.wait() end
	end
	return n
end

local function pens()
	local plots = WS:FindFirstChild("Plots")
	if not plots then return 0 end
	local me = Players.LocalPlayer
	local meName = me.Name:lower()
	local meId = me.UserId
	local n = 0

	if not S.myPlot and getgenv().__SAAP_MYPLOT then
		S.myPlot = plots:FindFirstChild(tostring(getgenv().__SAAP_MYPLOT))
	end

	for _, plot in ipairs(plots:GetChildren()) do
		if not alive() then break end

		local ownerId = plotOwnerId(plot)
		local ownerName = plotOwnerName(plot)

		if ownerId == meId or (ownerName and ownerName:lower() == meName) then
			S.myPlot = plot
			getgenv().__SAAP_MYPLOT = plot.Name
		end
	end

	for _, plot in ipairs(plots:GetChildren()) do
		if not alive() then break end

		local ownerId = plotOwnerId(plot)
		local ownerName = plotOwnerName(plot)
		local isMine = (plot == S.myPlot)
			or (ownerId ~= nil and ownerId == meId)
			or (ownerName ~= nil and ownerName:lower() == meName)
		local unowned = (ownerId == nil)
			and (ownerName == nil or ownerName:upper() == "UNOWNED")

		if not isMine and (not unowned or S.cfg.UnownedPens) then
			n = n + stripPlot(plot)
		end
	end
	S.n.pen = S.n.pen + n
	return n
end

local function settingsPanel()
	local pg = Players.LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then return nil end
	for _, d in ipairs(pg:GetDescendants()) do
		if d.Name == "HideOthersPacks" and d.Parent then return d.Parent end
	end
	return nil
end

local function toggleState(row)
	local lbl = row and row:FindFirstChild("On/Off", true)
	return lbl and tostring(lbl.Text) or nil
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

local function setToggle(name, want)
	local panel = settingsPanel()
	if not panel then return false end
	local row = panel:FindFirstChild(name)
	if not row then return false end
	for _ = 1, 3 do
		if toggleState(row) == want then return true end
		if not pressToggle(row) then return false end
		task.wait(1.2)
	end
	return toggleState(row) == want
end

local function applyGameSettings()
	local hasil = {}
	for _, n in ipairs(S.cfg.SettingsOn or {}) do
		hasil[#hasil + 1] = n .. "=" .. (setToggle(n, "ON") and "ON" or "gagal")
	end
	for _, n in ipairs(S.cfg.SettingsOff or {}) do
		hasil[#hasil + 1] = n .. "=" .. (setToggle(n, "OFF") and "OFF" or "gagal")
	end
	log("setelan game:", table.concat(hasil, " "))
end

task.spawn(function()
	pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)

	if S.cfg.GameSettings then
		pcall(applyGameSettings)
	end

	pcall(applyLighting)

	local t0 = os.clock()

	if S.cfg.OtherPens then pcall(pens) end

	local n = sweepOnce(WS, handle) or 0
	local pg = Players.LocalPlayer:FindFirstChild("PlayerGui")
	if pg then sweepOnce(pg, handleGui) end
	log(string.format("sapuan awal selesai: %d objek, %.1f dtk, dibuang=%d",
		n, os.clock() - t0, S.n.killed))

	S.conns[#S.conns + 1] = WS.DescendantAdded:Connect(function(d)
		pcall(handle, d)
	end)
	if pg then
		S.conns[#S.conns + 1] = pg.DescendantAdded:Connect(function(d)
			pcall(handleGui, d)
		end)
	end

	while alive() do
		task.wait(math.max(10, tonumber(S.cfg.PenEvery) or 20))
		if not alive() then break end
		if S.cfg.OtherPens then pcall(pens) end
	end

	log("berhenti")
end)

-- @MOZEFRAME-EOF@
