--==============================================================--
--   REIZ HUB   --   red / black theme, animated intro
--   Sell  +  Harvest All  (E-key / ProximityPrompt based)
--==============================================================--

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService  = game:GetService("UserInputService")
local TweenService      = game:GetService("TweenService")

local Event = ReplicatedStorage.SharedModules.Packet.RemoteEvent

------------------------------------------------ CONFIG
local FRUIT_NAMES      = { "Carrot", "Strawberry" }
local HARVEST_KEYWORDS = { "harvest", "pick", "collect" }
local HARVEST_DELAY    = 0.03
local SELL_PACKETS     = { "\xAA\x00\x14", "\xA9\x00\x15" }  -- WARNING: these IDs change every session/rejoin
------------------------------------------------

--==[ THEME ]==--
local C = {
    bg      = Color3.fromRGB(14, 14, 17),
    panel   = Color3.fromRGB(20, 20, 24),
    button  = Color3.fromRGB(30, 30, 35),
    red     = Color3.fromRGB(220, 38, 48),
    redDark = Color3.fromRGB(120, 20, 26),
    text    = Color3.fromRGB(236, 236, 240),
    sub     = Color3.fromRGB(150, 150, 160),
}

--==[ SELL ]==--
local function sell()
    for _, p in ipairs(SELL_PACKETS) do
        pcall(function() Event:FireServer(buffer.fromstring(p)) end)
        task.wait(0.05)
    end
end

--==[ HARVEST helpers ]==--
local function isFruit(name)
    for _, n in ipairs(FRUIT_NAMES) do
        if name == n or string.find(name, n, 1, true) then return true end
    end
    return false
end

local function isHarvestPrompt(prompt)
    local a = prompt.Parent
    while a and a ~= workspace do
        if isFruit(a.Name) then return true end
        a = a.Parent
    end
    local txt = string.lower((prompt.ActionText or "") .. " " .. (prompt.ObjectText or ""))
    for _, kw in ipairs(HARVEST_KEYWORDS) do
        if string.find(txt, kw, 1, true) then return true end
    end
    return false
end

local function collectPrompts()
    local out = {}
    for _, inst in ipairs(workspace:GetDescendants()) do
        if inst:IsA("ProximityPrompt") and isHarvestPrompt(inst) then
            out[#out + 1] = inst
        end
    end
    return out
end

-- fallback: 0xB4 packet by UUID  (B4 00 <len=0x24> <uuid> 00)
local function harvestPacket(uuid)
    return "\xB4\x00" .. string.char(#uuid) .. uuid .. "\x00"
end
local function looksUuid(v)
    return type(v) == "string"
        and v:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") ~= nil
end
local function uuidFromInstance(inst)
    for _, v in pairs(inst:GetAttributes()) do if looksUuid(v) then return v end end
    for _, c in ipairs(inst:GetDescendants()) do
        if c:IsA("ValueBase") and looksUuid(c.Value) then return c.Value end
        for _, v in pairs(c:GetAttributes()) do if looksUuid(v) then return v end end
    end
    return nil
end
local function collectUuids()
    local list, seen = {}, {}
    for _, inst in ipairs(workspace:GetDescendants()) do
        if isFruit(inst.Name) and (inst:IsA("Model") or inst:IsA("BasePart")) then
            local id = uuidFromInstance(inst)
            if id and not seen[id] then seen[id] = true; list[#list + 1] = id end
        end
    end
    return list
end

local function harvestAll(verbose)
    if fireproximityprompt then
        local prompts = collectPrompts()
        if #prompts > 0 then
            if verbose then print("[reiz] firing " .. #prompts .. " harvest prompt(s)") end
            for _, p in ipairs(prompts) do
                pcall(fireproximityprompt, p)
                task.wait(HARVEST_DELAY)
            end
            return #prompts
        end
    end
    local uuids = collectUuids()
    if #uuids > 0 then
        if verbose then print("[reiz] no prompts; harvesting " .. #uuids .. " by packet") end
        for _, uuid in ipairs(uuids) do
            pcall(function() Event:FireServer(buffer.fromstring(harvestPacket(uuid))) end)
            task.wait(HARVEST_DELAY)
        end
        return #uuids
    end
    if verbose then warn("[reiz] nothing to harvest (no fruit prompts / UUIDs found)") end
    return 0
end

do
    local total, harvest = 0, 0
    for _, inst in ipairs(workspace:GetDescendants()) do
        if inst:IsA("ProximityPrompt") then
            total += 1
            if isHarvestPrompt(inst) then harvest += 1 end
        end
    end
    print(("[reiz] prompts: %d total, %d harvest | fireproximityprompt=%s")
        :format(total, harvest, tostring(fireproximityprompt ~= nil)))
end

------------------------------------------------ STATE
local autoSell, autoHarvest = false, false
local interval = 1.0
local sellCount, harvestCount = 0, 0

------------------------------------------------ small UI helpers
local function corner(p, r) local u = Instance.new("UICorner", p); u.CornerRadius = UDim.new(0, r); return u end
local function stroke(p, col, th, tr)
    local s = Instance.new("UIStroke", p)
    s.Color = col; s.Thickness = th or 1; s.Transparency = tr or 0
    return s
end
local function setBase(btn, c) btn:SetAttribute("BaseColor", c); btn.BackgroundColor3 = c end
local function addHover(btn)
    btn.MouseEnter:Connect(function()
        local base = btn:GetAttribute("BaseColor") or btn.BackgroundColor3
        TweenService:Create(btn, TweenInfo.new(0.15), {BackgroundColor3 = base:Lerp(Color3.new(1,1,1), 0.14)}):Play()
    end)
    btn.MouseLeave:Connect(function()
        TweenService:Create(btn, TweenInfo.new(0.15), {BackgroundColor3 = btn:GetAttribute("BaseColor")}):Play()
    end)
end

------------------------------------------------ ROOT
local gui = Instance.new("ScreenGui")
gui.Name = "ReizHub"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")

------------------------------------------------ MAIN PANEL (hidden until intro ends)
local main = Instance.new("Frame")
main.AnchorPoint = Vector2.new(0.5, 0.5)
main.Position = UDim2.fromScale(0.5, 0.5)
main.Size = UDim2.fromOffset(0, 0)
main.BackgroundColor3 = C.panel
main.BorderSizePixel = 0
main.Visible = false
main.ClipsDescendants = true
main.Parent = gui
corner(main, 12)
stroke(main, C.red, 1.4, 0.15)
do
    local g = Instance.new("UIGradient", main)
    g.Rotation = 90
    g.Color = ColorSequence.new(C.panel, C.bg)
end

-- header
local bar = Instance.new("Frame")
bar.Size = UDim2.new(1, 0, 0, 40)
bar.BackgroundColor3 = C.bg
bar.BorderSizePixel = 0
bar.Parent = main
corner(bar, 12)
do
    local g = Instance.new("UIGradient", bar)
    g.Color = ColorSequence.new(C.redDark, C.bg)
    g.Rotation = 0
    g.Offset = Vector2.new(-0.35, 0)
end

local accent = Instance.new("Frame")  -- thin red underline on header
accent.Size = UDim2.new(1, 0, 0, 2)
accent.Position = UDim2.new(0, 0, 1, -2)
accent.BackgroundColor3 = C.red
accent.BorderSizePixel = 0
accent.Parent = bar

local title = Instance.new("TextLabel")
title.BackgroundTransparency = 1
title.Position = UDim2.fromOffset(14, 0)
title.Size = UDim2.new(1, -50, 1, 0)
title.Font = Enum.Font.GothamBold
title.Text = "REIZ HUB"
title.TextColor3 = C.text
title.TextSize = 17
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = bar

local dot = Instance.new("TextLabel")  -- little red accent before/after title
dot.BackgroundTransparency = 1
dot.Position = UDim2.fromOffset(96, 0)
dot.Size = UDim2.fromOffset(20, 40)
dot.Font = Enum.Font.GothamBold
dot.Text = "•"
dot.TextColor3 = C.red
dot.TextSize = 20
dot.Parent = bar

local closeBtn = Instance.new("TextButton")
closeBtn.AnchorPoint = Vector2.new(1, 0.5)
closeBtn.Position = UDim2.new(1, -10, 0.5, 0)
closeBtn.Size = UDim2.fromOffset(24, 24)
closeBtn.BackgroundColor3 = C.red
closeBtn.Text = "✕"
closeBtn.Font = Enum.Font.GothamBold
closeBtn.TextSize = 12
closeBtn.TextColor3 = C.text
closeBtn.Parent = bar
corner(closeBtn, 6)
setBase(closeBtn, C.red); addHover(closeBtn)

-- body buttons
local function makeButton(text, y, filled)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -28, 0, 34)
    b.Position = UDim2.fromOffset(14, y)
    b.Text = text
    b.Font = Enum.Font.GothamMedium
    b.TextSize = 14
    b.TextColor3 = C.text
    b.AutoButtonColor = false
    b.Parent = main
    corner(b, 8)
    setBase(b, filled and C.red or C.button)
    if not filled then stroke(b, C.redDark, 1, 0.3) end
    addHover(b)
    return b
end

local harvestBtn  = makeButton("⟡  Harvest All", 52, true)
local autoHarvBtn = makeButton("Auto Harvest : OFF", 94, false)
local sellBtn     = makeButton("⛁  Sell Now", 136, true)
local autoSellBtn = makeButton("Auto Sell : OFF", 178, false)

local label = Instance.new("TextLabel")
label.BackgroundTransparency = 1
label.Position = UDim2.fromOffset(16, 222)
label.Size = UDim2.fromOffset(130, 28)
label.Font = Enum.Font.Gotham
label.Text = "Auto interval (sec)"
label.TextColor3 = C.sub
label.TextSize = 13
label.TextXAlignment = Enum.TextXAlignment.Left
label.Parent = main

local box = Instance.new("TextBox")
box.AnchorPoint = Vector2.new(1, 0)
box.Position = UDim2.new(1, -14, 0, 222)
box.Size = UDim2.fromOffset(70, 28)
box.BackgroundColor3 = C.button
box.Text = tostring(interval)
box.Font = Enum.Font.GothamMedium
box.TextSize = 13
box.TextColor3 = C.text
box.ClearTextOnFocus = false
box.Parent = main
corner(box, 6)
stroke(box, C.redDark, 1, 0.3)

local status = Instance.new("TextLabel")
status.BackgroundTransparency = 1
status.Position = UDim2.fromOffset(14, 262)
status.Size = UDim2.new(1, -28, 0, 34)
status.Font = Enum.Font.Gotham
status.Text = "ready"
status.TextWrapped = true
status.TextColor3 = C.sub
status.TextSize = 12
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextYAlignment = Enum.TextYAlignment.Top
status.Parent = main

local footer = Instance.new("TextLabel")
footer.BackgroundTransparency = 1
footer.Position = UDim2.new(0, 14, 1, -22)
footer.Size = UDim2.new(1, -28, 0, 16)
footer.Font = Enum.Font.Gotham
footer.Text = "REIZ HUB"
footer.TextColor3 = C.redDark
footer.TextSize = 11
footer.TextXAlignment = Enum.TextXAlignment.Right
footer.Parent = main

local PANEL_SIZE = UDim2.fromOffset(280, 318)

------------------------------------------------ BEHAVIOR
box.FocusLost:Connect(function()
    local n = tonumber(box.Text)
    if n and n > 0 then interval = n else box.Text = tostring(interval) end
end)

harvestBtn.MouseButton1Click:Connect(function()
    local n = harvestAll(true)
    status.Text = (n > 0) and ("harvested " .. n .. " fruit(s)") or "nothing found (check console)"
end)

sellBtn.MouseButton1Click:Connect(function()
    sell(); sellCount += 1
    status.Text = "sold x" .. sellCount
end)

autoHarvBtn.MouseButton1Click:Connect(function()
    autoHarvest = not autoHarvest
    autoHarvBtn.Text = "Auto Harvest : " .. (autoHarvest and "ON" or "OFF")
    setBase(autoHarvBtn, autoHarvest and C.red or C.button)
    if autoHarvest then
        task.spawn(function()
            while autoHarvest do
                local ok, n = pcall(harvestAll, false)
                if ok and n and n > 0 then harvestCount += n end
                status.Text = "auto-harvest total: " .. harvestCount
                task.wait(interval)
            end
        end)
    end
end)

autoSellBtn.MouseButton1Click:Connect(function()
    autoSell = not autoSell
    autoSellBtn.Text = "Auto Sell : " .. (autoSell and "ON" or "OFF")
    setBase(autoSellBtn, autoSell and C.red or C.button)
    if autoSell then
        task.spawn(function()
            while autoSell do
                pcall(sell)
                sellCount += 1
                status.Text = "auto-sold x" .. sellCount
                task.wait(interval)
            end
        end)
    end
end)

closeBtn.MouseButton1Click:Connect(function()
    autoSell, autoHarvest = false, false
    TweenService:Create(main, TweenInfo.new(0.25, Enum.EasingStyle.Quad), {Size = UDim2.fromOffset(0, 0)}):Play()
    task.wait(0.28)
    gui:Destroy()
end)

-- dragging (header)
do
    local dragging, dragStart, startPos
    bar.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            dragging, dragStart, startPos = true, input.Position, main.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then dragging = false end
            end)
        end
    end)
    UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch) then
            local d = input.Position - dragStart
            main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                                      startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end)
end

------------------------------------------------ INTRO ANIMATION
local splash = Instance.new("Frame")
splash.AnchorPoint = Vector2.new(0.5, 0.5)
splash.Position = UDim2.fromScale(0.5, 0.5)
splash.Size = UDim2.fromOffset(320, 150)
splash.BackgroundColor3 = C.bg
splash.BorderSizePixel = 0
splash.Parent = gui
corner(splash, 14)
stroke(splash, C.red, 1.4, 0.1)
do
    local g = Instance.new("UIGradient", splash)
    g.Rotation = 90
    g.Color = ColorSequence.new(C.bg, Color3.fromRGB(8, 8, 10))
end

local sTitle = Instance.new("TextLabel")
sTitle.BackgroundTransparency = 1
sTitle.AnchorPoint = Vector2.new(0.5, 0.5)
sTitle.Position = UDim2.fromScale(0.5, 0.38)
sTitle.Size = UDim2.fromOffset(300, 44)
sTitle.Font = Enum.Font.GothamBold
sTitle.Text = "REIZ HUB"
sTitle.TextColor3 = C.text
sTitle.TextSize = 30
sTitle.TextTransparency = 1
sTitle.Parent = splash

local sSub = Instance.new("TextLabel")
sSub.BackgroundTransparency = 1
sSub.AnchorPoint = Vector2.new(0.5, 0.5)
sSub.Position = UDim2.fromScale(0.5, 0.6)
sSub.Size = UDim2.fromOffset(300, 20)
sSub.Font = Enum.Font.Gotham
sSub.Text = "initializing..."
sSub.TextColor3 = C.sub
sSub.TextSize = 12
sSub.TextTransparency = 1
sSub.Parent = splash

local track = Instance.new("Frame")
track.AnchorPoint = Vector2.new(0.5, 0.5)
track.Position = UDim2.fromScale(0.5, 0.82)
track.Size = UDim2.fromOffset(240, 5)
track.BackgroundColor3 = Color3.fromRGB(40, 40, 46)
track.BorderSizePixel = 0
track.Parent = splash
corner(track, 4)

local fill = Instance.new("Frame")
fill.Size = UDim2.fromScale(0, 1)
fill.BackgroundColor3 = C.red
fill.BorderSizePixel = 0
fill.Parent = track
corner(fill, 4)

task.spawn(function()
    TweenService:Create(sTitle, TweenInfo.new(0.5), {TextTransparency = 0}):Play()
    TweenService:Create(sSub,   TweenInfo.new(0.5), {TextTransparency = 0}):Play()
    task.wait(0.15)
    TweenService:Create(fill, TweenInfo.new(1.5, Enum.EasingStyle.Quad), {Size = UDim2.fromScale(1, 1)}):Play()
    task.wait(1.6)
    sSub.Text = "ready"
    task.wait(0.2)
    -- fade splash out
    for _, o in ipairs({sTitle, sSub}) do
        TweenService:Create(o, TweenInfo.new(0.3), {TextTransparency = 1}):Play()
    end
    TweenService:Create(splash, TweenInfo.new(0.3), {BackgroundTransparency = 1, Size = UDim2.fromOffset(280, 130)}):Play()
    task.wait(0.32)
    splash:Destroy()
    -- reveal panel with a pop
    main.Visible = true
    TweenService:Create(main, TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
        {Size = PANEL_SIZE}):Play()
end)

print("[reiz] loaded.")
