local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local LP = Players.LocalPlayer

local CMC = require(RS.Shared.Configs.CraftMachineConfig)
local Remotes = require(RS.Shared.Modules.Remotes)

local UNITS = CMC.Units
local UNIT_FRAG, WILD_ID = {}, nil
for _, f in ipairs(CMC.Fragments) do
    if f.Wild then
        WILD_ID = f.Id
    elseif f.Unit then
        UNIT_FRAG[f.Unit] = f.Id
    end
end

local NS = CMC.Remote.Namespace or "Craft"
local SPIN = Remotes.Get(NS, CMC.Remote.Spin or "Spin")
local OPT = Remotes.Get(NS, CMC.Remote.Options or "Options")
local RATE = (CMC.RateLimit or 0.8) + 0.1

local S = {
    enabled = false,
    unitIdx = 1,
    useWild = false,
    skip = true,
    spins = 0,
    pity = tonumber(LP:GetAttribute("CraftPity")) or 0,
    msg = "",
}

local function targetUnit()
    return UNITS[S.unitIdx]
end

local function targetName()
    return targetUnit() or "Any"
end

local function fragCount(id)
    return tonumber(LP:GetAttribute((id or "") .. "Count")) or 0
end

local function applySkip()
    pcall(function() OPT:Invoke({ SkipShow = S.skip == true }) end)
end

local function buildPayload()
    local tu = targetUnit()
    if S.useWild and tu then
        if not WILD_ID or fragCount(WILD_ID) < 3 then
            return nil, (WILD_ID or "StarFragment") .. " < 3"
        end
        return { Slots = {
            { Id = WILD_ID, Target = tu },
            { Id = WILD_ID, Target = tu },
            { Id = WILD_ID, Target = tu },
        } }
    elseif tu then
        local fid = UNIT_FRAG[tu]
        if not fid or fragCount(fid) < 3 then
            return nil, (fid or "?") .. " < 3"
        end
        return { Slots = { { Id = fid }, { Id = fid }, { Id = fid } } }
    else
        local pool = {}
        for _, f in ipairs(CMC.Fragments) do
            for _ = 1, fragCount(f.Id) do
                pool[#pool + 1] = f.Id
                if #pool >= 3 then break end
            end
            if #pool >= 3 then break end
        end
        if #pool < 3 then return nil, "total fragments < 3" end
        return { Slots = { { Id = pool[1] }, { Id = pool[2] }, { Id = pool[3] } } }
    end
end

local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

local gui = Instance.new("ScreenGui")
gui.Name = "MozeAutoCraft"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.IgnoreGuiInset = true
pcall(function()
    if typeof(syn) == "table" and syn.protect_gui then syn.protect_gui(gui) end
    gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")
end)
if not gui.Parent then gui.Parent = game:GetService("CoreGui") end

local main = mk("Frame", {
    Size = UDim2.fromOffset(250, 236),
    Position = UDim2.new(0.5, -125, 0.5, -118),
    BackgroundColor3 = Color3.fromRGB(24, 24, 32),
    BorderSizePixel = 0,
    Active = true,
}, gui)
mk("UICorner", { CornerRadius = UDim.new(0, 10) }, main)
mk("UIStroke", { Color = Color3.fromRGB(80, 70, 140), Thickness = 1.5 }, main)

local bar = mk("Frame", {
    Size = UDim2.new(1, 0, 0, 30),
    BackgroundColor3 = Color3.fromRGB(40, 36, 60),
    BorderSizePixel = 0,
}, main)
mk("UICorner", { CornerRadius = UDim.new(0, 10) }, bar)
mk("TextLabel", {
    Size = UDim2.new(1, -36, 1, 0),
    Position = UDim2.fromOffset(10, 0),
    BackgroundTransparency = 1,
    Text = "Auto Craft",
    TextColor3 = Color3.fromRGB(235, 235, 245),
    Font = Enum.Font.GothamBold,
    TextSize = 14,
    TextXAlignment = Enum.TextXAlignment.Left,
}, bar)
local btnClose = mk("TextButton", {
    Size = UDim2.fromOffset(26, 26),
    Position = UDim2.new(1, -28, 0, 2),
    BackgroundColor3 = Color3.fromRGB(180, 60, 70),
    Text = "X",
    TextColor3 = Color3.fromRGB(255, 255, 255),
    Font = Enum.Font.GothamBold,
    TextSize = 13,
}, bar)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, btnClose)

local function rowBtn(y, color)
    local b = mk("TextButton", {
        Size = UDim2.new(1, -20, 0, 30),
        Position = UDim2.fromOffset(10, y),
        BackgroundColor3 = color or Color3.fromRGB(52, 48, 74),
        Text = "",
        TextColor3 = Color3.fromRGB(240, 240, 250),
        Font = Enum.Font.GothamMedium,
        TextSize = 13,
    }, main)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
    return b
end

local btnUnit = rowBtn(38)
local btnWild = rowBtn(72)
local btnSkip = rowBtn(106)
local btnRun = rowBtn(140, Color3.fromRGB(46, 120, 70))

local status = mk("TextLabel", {
    Size = UDim2.new(1, -20, 0, 54),
    Position = UDim2.fromOffset(10, 176),
    BackgroundColor3 = Color3.fromRGB(16, 16, 22),
    BorderSizePixel = 0,
    Text = "",
    TextColor3 = Color3.fromRGB(190, 200, 215),
    Font = Enum.Font.Code,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
    TextWrapped = true,
}, main)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, status)
mk("UIPadding", {
    PaddingLeft = UDim.new(0, 6),
    PaddingTop = UDim.new(0, 4),
    PaddingRight = UDim.new(0, 6),
}, status)

local function refresh()
    local tu = targetUnit()
    btnUnit.Text = "Target: " .. targetName()
    btnWild.Text = "Use Star (Wild): " .. (S.useWild and "ON" or "OFF")
    btnWild.BackgroundColor3 = (S.useWild and tu) and Color3.fromRGB(70, 90, 140) or Color3.fromRGB(52, 48, 74)
    btnSkip.Text = "Skip Animation: " .. (S.skip and "ON" or "OFF")
    btnSkip.BackgroundColor3 = S.skip and Color3.fromRGB(70, 90, 140) or Color3.fromRGB(52, 48, 74)
    btnRun.Text = S.enabled and "STOP" or "START"
    btnRun.BackgroundColor3 = S.enabled and Color3.fromRGB(150, 60, 66) or Color3.fromRGB(46, 120, 70)

    local first
    if S.useWild and tu then
        first = (WILD_ID or "Star") .. ": " .. fragCount(WILD_ID or "")
    elseif tu then
        local fid = UNIT_FRAG[tu] or "?"
        first = fid .. ": " .. fragCount(fid)
    else
        local tot = 0
        for _, f in ipairs(CMC.Fragments) do tot = tot + fragCount(f.Id) end
        first = "Total fragments: " .. tot
    end
    status.Text = first
        .. ("\nSpins: %d | Pity: %s"):format(S.spins, tostring(S.pity))
        .. (S.msg ~= "" and ("\n» " .. S.msg) or "")
end

btnUnit.MouseButton1Click:Connect(function()
    S.unitIdx = S.unitIdx % (#UNITS + 1) + 1
    refresh()
end)
btnWild.MouseButton1Click:Connect(function()
    S.useWild = not S.useWild
    refresh()
end)
btnSkip.MouseButton1Click:Connect(function()
    S.skip = not S.skip
    applySkip()
    refresh()
end)
btnRun.MouseButton1Click:Connect(function()
    if not S.enabled and not CMC.IsOpen() then
        S.msg = "Machine not open"
        refresh()
        return
    end
    S.enabled = not S.enabled
    S.msg = S.enabled and "running..." or "stopped"
    refresh()
end)
btnClose.MouseButton1Click:Connect(function()
    S.enabled = false
    gui:Destroy()
end)

local dragging, dragStart, startPos
bar.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
        dragging, dragStart, startPos = true, i.Position, main.Position
        i.Changed:Connect(function()
            if i.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end)
UIS.InputChanged:Connect(function(i)
    if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
        local d = i.Position - dragStart
        main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
    end
end)

task.spawn(function()
    while gui.Parent do
        if S.enabled then
            if not CMC.IsOpen() then
                S.enabled = false
                S.msg = "Machine not open"
            else
                local payload, why = buildPayload()
                if not payload then
                    S.enabled = false
                    S.msg = "Stopped: " .. tostring(why)
                else
                    local ok, res = pcall(function() return SPIN:Invoke(payload) end)
                    if ok and type(res) == "table" and res.Success == true then
                        S.spins = S.spins + 1
                        S.pity = tonumber(res.Pity) or S.pity
                        S.msg = "OK: " .. tostring(res.Unit or "?")
                    elseif ok and type(res) == "table" then
                        local m = tostring(res.Message or "rejected")
                        S.msg = "Rejected: " .. m
                        if m == CMC.Messages.NotEnough or m == CMC.Messages.Missing or m == CMC.Messages.SoldOut then
                            S.enabled = false
                        end
                    else
                        S.msg = "Error: " .. tostring(res)
                    end
                end
            end
        end
        refresh()
        task.wait(S.enabled and RATE or 0.4)
    end
end)

applySkip()
refresh()
print("[AutoCraft] ready | open: " .. tostring(CMC.IsOpen()) .. " | units: " .. tostring(#UNITS))
