--==============================================================--
--   REIZ HUB  --  combined script (fruit_inspector + diagnostic + hub)
--   Execute as owner in your game via a script executor.
--   Fruit Inspector and Diagnostic run first (output to console),
--   then the Hub GUI launches automatically.
--==============================================================--

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService  = game:GetService("UserInputService")
local TweenService      = game:GetService("TweenService")
local Players           = game:GetService("Players")
local LocalPlayer       = Players.LocalPlayer

----------------------------------------------------------------
--  SHARED UTILS
----------------------------------------------------------------

local function looksUuid(v)
    return type(v) == "string"
        and v:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") ~= nil
end

----------------------------------------------------------------
--  FRUIT INSPECTOR
--  Scans workspace for fruit UUIDs (helps you identify packet IDs)
----------------------------------------------------------------
do
    local TARGET_NAMES   = { "Carrot", "Strawberry" }
    local MAX_FRUIT_DUMP = 6
    local MAX_UUID_HITS  = 40

    local function nameHit(name)
        for _, n in ipairs(TARGET_NAMES) do
            if name == n or string.find(name, n, 1, true) then return true end
        end
        return false
    end

    print("======== FRUIT INSPECTOR: PASS 1 (fruit instances) ========")
    local dumped = 0
    for _, inst in ipairs(workspace:GetDescendants()) do
        if dumped >= MAX_FRUIT_DUMP then break end
        if nameHit(inst.Name) and (inst:IsA("Model") or inst:IsA("BasePart")) then
            dumped += 1
            print(("=== [%d] %s  (%s)"):format(dumped, inst:GetFullName(), inst.ClassName))
            local hasAttr = false
            for k, v in pairs(inst:GetAttributes()) do
                hasAttr = true
                print(("    attr  %s = %s%s"):format(k, tostring(v), looksUuid(v) and "   <== UUID" or ""))
            end
            if not hasAttr then print("    (no attributes)") end
            for _, c in ipairs(inst:GetDescendants()) do
                if c:IsA("ValueBase") then
                    print(("    val   %s '%s' = %s%s"):format(
                        c.ClassName, c.Name, tostring(c.Value), looksUuid(c.Value) and "   <== UUID" or ""))
                end
                for k, v in pairs(c:GetAttributes()) do
                    if looksUuid(v) then
                        print(("    child-attr  %s.%s = %s   <== UUID"):format(c.Name, k, v))
                    end
                end
            end
        end
    end
    if dumped == 0 then
        warn("[inspector] No Carrot/Strawberry Model/BasePart found in workspace.")
    end

    print("======== FRUIT INSPECTOR: PASS 2 (all UUID attributes) ========")
    local hits = 0
    for _, inst in ipairs(workspace:GetDescendants()) do
        if hits >= MAX_UUID_HITS then break end
        for k, v in pairs(inst:GetAttributes()) do
            if looksUuid(v) then
                hits += 1
                print(("    %s  |  %s = %s"):format(inst:GetFullName(), k, v))
            end
        end
    end
    print(("======== done (%d fruit dumps, %d uuid hits) ========"):format(dumped, hits))
end

----------------------------------------------------------------
--  REIZ DIAGNOSTIC
--  Dumps the Packet module API and locates the in-game Sell button
----------------------------------------------------------------
do
    local PacketFolder = ReplicatedStorage:FindFirstChild("SharedModules")
        and ReplicatedStorage.SharedModules:FindFirstChild("Packet")

    if not PacketFolder then
        warn("[diagnostic] ReplicatedStorage.SharedModules.Packet not found — skipping diagnostic.")
    else
        print("================ DIAGNOSTIC: PACKET MODULE ================")
        local ok, mod = pcall(require, PacketFolder)
        if ok then
            print("require ->", typeof(mod))
            if type(mod) == "table" then
                for k, v in pairs(mod) do
                    print(("    %s = %s"):format(tostring(k), typeof(v)))
                end
            end
        else
            warn("require failed:", mod)
        end

        print("---------------- Packet descendants ----------------")
        for _, c in ipairs(PacketFolder:GetDescendants()) do
            print("    ", c.ClassName, c.Name)
        end

        print("---------------- modules that look like id maps ----------------")
        for _, m in ipairs(PacketFolder:GetDescendants()) do
            if m:IsA("ModuleScript") then
                local ok2, t = pcall(require, m)
                if ok2 and type(t) == "table" then
                    local parts, n = {}, 0
                    for k, v in pairs(t) do
                        n += 1
                        if n <= 12 then parts[#parts + 1] = tostring(k) .. "=" .. typeof(v) end
                    end
                    if n > 0 then
                        print(("    [%s] (%d keys): %s"):format(m.Name, n, table.concat(parts, ", ")))
                    end
                end
            end
        end
    end

    print("================ DIAGNOSTIC: SELL BUTTONS (PlayerGui) ================")
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if pg then
        local found = 0
        for _, inst in ipairs(pg:GetDescendants()) do
            if inst:IsA("GuiButton") then
                local nm = string.lower(inst.Name)
                local tx = inst:IsA("TextButton") and string.lower(inst.Text) or ""
                if string.find(nm, "sell", 1, true) or string.find(tx, "sell", 1, true) then
                    found += 1
                    print(("    %s | Name='%s' Text='%s' Class=%s"):format(
                        inst:GetFullName(), inst.Name,
                        inst:IsA("TextButton") and inst.Text or "", inst.ClassName))
                end
            end
        end
        if found == 0 then print("    (no button with 'sell' in name/text found)") end
    else
        warn("    no PlayerGui")
    end
    print("================ diagnostic done ================")
end

----------------------------------------------------------------
--  REIZ HUB  --  red / black theme, animated intro
--  Sell + Harvest All (ProximityPrompt / UUID packet fallback)
----------------------------------------------------------------

local Event = ReplicatedStorage.SharedModules.Packet.RemoteEvent

--==[ OPCODE AUTO-CALIBRATION ]==--
-- The game's packet library reassigns each action's opcode byte every session, so any hardcoded
-- byte breaks on rejoin. Instead we hook the outgoing RemoteEvent and LEARN the current opcode
-- from the player's own clicks, matched by packet signature:
--   favorite : 73 00 <op> 24 <36-char uuid> 01
--   sell     : A6 00 <op> 24 <36-char uuid>
-- Do the action once manually each session and every bulk feature uses the right byte.
local LearnedOp = { fav = nil, sell = nil }

local function learnFromPacket(s)
    if type(s) ~= "string" or #s < 41 then return end
    if s:byte(2) ~= 0x00 or s:byte(4) ~= 0x24 then return end        -- \x00 ... '$'
    if not looksUuid(s:sub(5, 40)) then return end                   -- 36-char uuid at 5..40
    local b0, op = s:byte(1), string.char(s:byte(3))
    if b0 == 0x73 and s:byte(41) == 0x01 then                        -- 's' + ... + favorited flag
        if LearnedOp.fav ~= op then LearnedOp.fav = op
            print(("[reiz] learned favorite opcode 0x%02X"):format(s:byte(3))) end
    elseif b0 == 0xA6 then                                           -- individual sell
        if LearnedOp.sell ~= op then LearnedOp.sell = op
            print(("[reiz] learned sell opcode 0x%02X"):format(s:byte(3))) end
    end
end

do  -- install the hook (best-effort across executors)
    local function read(a)
        if typeof(a) == "buffer" then pcall(learnFromPacket, buffer.tostring(a))
        elseif type(a) == "string" then pcall(learnFromPacket, a) end
    end
    local ok = pcall(function()
        if typeof(hookmetamethod) == "function" then
            local old; old = hookmetamethod(game, "__namecall", function(self, ...)
                if self == Event and getnamecallmethod() == "FireServer" then read((...)) end
                return old(self, ...)
            end)
        elseif typeof(getrawmetatable) == "function" then
            local mt = getrawmetatable(game); local old = mt.__namecall
            setreadonly(mt, false)
            mt.__namecall = newcclosure(function(self, ...)
                if self == Event and getnamecallmethod() == "FireServer" then read((...)) end
                return old(self, ...)
            end)
            setreadonly(mt, true)
        end
    end)
    if not ok then warn("[reiz] opcode auto-calibration unavailable (executor lacks hooks)") end
end

------------------------------------------------ CONFIG
local FRUIT_NAMES       = { "Carrot", "Strawberry" }
local HARVEST_KEYWORDS  = { "harvest", "pick", "collect" }
local HARVEST_DELAY     = 0.03
-- WARNING: packet IDs change every session/rejoin — update after inspecting console output above
local SELL_PACKETS      = { "\xAA\x00\x14", "\xA9\x00\x15" }
local SPECIAL_VARIANTS  = { "gold", "rainbow" }   -- variants to auto-favorite (lowercase)
local autoFavInv        = true                     -- auto-favorite gold/rainbow as they enter inventory
local favoriteFruitFilter = {}                     -- [fruitType]=false to exclude; absent/true = include
local weightThreshold   = 0                         -- kg; 0 = no weight filtering on harvest
local weightMode        = "max"                    -- "max": harvest weight <= threshold (2kg = 2kg & below); "min": >= threshold

-- pull every fruit type from the seed shop so all fruits are covered (not just Carrot/Strawberry)
do
    local sv = ReplicatedStorage:FindFirstChild("StockValues")
    local ss = sv and sv:FindFirstChild("SeedShop")
    local items = ss and ss:FindFirstChild("Items")
    if items then
        local names = {}
        for _, it in ipairs(items:GetChildren()) do
            if it:IsA("ValueBase") then names[#names + 1] = it.Name end
        end
        if #names > 0 then FRUIT_NAMES = names end
    end
end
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

--==[ BUY ]==--
-- buy packet:  "w" (0x77) + \x00 + <name length byte> + <seed name>
local function buySeed(name)
    pcall(function()
        Event:FireServer(buffer.fromstring("w\x00" .. string.char(#name) .. name))
    end)
end

--==[ FAVORITE ]==--
-- favorite packet:  "s\x00<OP>$" + uuid + "\x01"   ($ = 0x24 = uuid length 36, \x01 = favorited)
-- The <OP> byte is reassigned every session. We use the LEARNED op from auto-calibration when
-- available (favorite one fruit manually once); otherwise we fall back to previously-seen bytes.
-- favorite works on bag AND hotbar fruit by uuid — the only thing that ever broke it was a stale op.
local FAV_FALLBACK = { "\x14", "\x30", "\x2D" }   -- last-known favorite opcodes (newest first)
local function favOps()
    return LearnedOp.fav and { LearnedOp.fav } or FAV_FALLBACK
end
local function favoriteFruit(uuid)
    for _, op in ipairs(favOps()) do
        pcall(function()
            Event:FireServer(buffer.fromstring("s\x00" .. op .. string.char(#uuid) .. uuid .. "\x01"))
        end)
    end
end
local function unfavoriteFruit(uuid)
    for _, op in ipairs(favOps()) do
        pcall(function()
            Event:FireServer(buffer.fromstring("s\x00" .. op .. string.char(#uuid) .. uuid .. "\x00"))
        end)
    end
end

-- fruit type from a tool name: "Strawberry [Rainbow] [1.39kg]" -> "Strawberry"
local function fruitTypeOf(toolName)
    return (toolName:match("^%s*(.-)%s*%[")) or toolName
end
-- is this fruit type allowed to be favorited? (filter UI sets entries to false to exclude)
local function fruitAllowed(toolName)
    return favoriteFruitFilter[fruitTypeOf(toolName)] ~= false
end

--==[ HARVEST helpers ]==--
local function isFruit(name)
    for _, n in ipairs(FRUIT_NAMES) do
        if name == n or string.find(name, n, 1, true) then return true end
    end
    return false
end

-- a fruit instance is identified by its attributes (the Model name is a UUID, not the type)
local function isFruitInstance(o)
    if not (o:IsA("Model") or o:IsA("BasePart")) then return false end
    if o:GetAttribute("CorePartName") ~= nil
        or o:GetAttribute("SizeMulti") ~= nil
        or o:GetAttribute("FruitId") ~= nil then
        return true
    end
    return isFruit(o.Name)   -- fallback for type-named fruits
end

-- fruit type: CorePartName attribute (e.g. "Strawberry"), fallback to name
local function fruitTypeOfInstance(inst)
    local cpn = inst:GetAttribute("CorePartName")
    if type(cpn) == "string" then return cpn end
    return inst.Name
end

-- read a fruit's weight (kg) = SizeMulti attribute; fallbacks: Weight attr/child, then "X.XXkg" in name
local function getFruitWeight(inst)
    local sm = inst:GetAttribute("SizeMulti")
    if type(sm) == "number" then return sm end
    local wa = inst:GetAttribute("Weight")
    if type(wa) == "number" then return wa end
    local wc = inst:FindFirstChild("Weight")
    if wc and wc:IsA("ValueBase") and type(wc.Value) == "number" then return wc.Value end
    local n = inst.Name:match("([%d%.]+)%s*[kK][gG]")
    return n and tonumber(n) or nil
end

-- does this weight pass the user's harvest threshold?
local function weightPasses(w)
    if weightThreshold <= 0 then return true end   -- filtering off
    if not w then return true end                  -- unknown weight -> don't block harvest
    if weightMode == "max" then return w <= weightThreshold end
    return w >= weightThreshold                     -- "min"
end

-- walk up from a prompt to the fruit Model/BasePart it belongs to (for weight lookup)
local function promptFruitAncestor(prompt)
    local a = prompt.Parent
    while a and a ~= workspace do
        if isFruitInstance(a) then return a end
        a = a.Parent
    end
    return nil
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
            local fruit = promptFruitAncestor(inst)
            if weightPasses(fruit and getFruitWeight(fruit) or nil) then
                out[#out + 1] = inst
            end
        end
    end
    return out
end

local function harvestPacket(uuid)
    return "\xB4\x00" .. string.char(#uuid) .. uuid .. "\x00"
end

local function uuidFromInstance(inst)
    for _, v in pairs(inst:GetAttributes()) do if looksUuid(v) then return v end end
    for _, c in ipairs(inst:GetDescendants()) do
        if c:IsA("ValueBase") and looksUuid(c.Value) then return c.Value end
        for _, v in pairs(c:GetAttributes()) do if looksUuid(v) then return v end end
    end
    return nil
end

-- fruit's unique id for harvest/favorite/sell packets. Inventory Tools store it in the "Id"
-- attribute (e.g. Id = 3d85aa7e-...); workspace fruit may use "FruitId". Check named attributes
-- first (deterministic), then fall back to any uuid-ish attribute/child value.
local UUID_ATTRS = { "Id", "FruitId", "UUID", "Uuid", "GUID", "Guid" }
local function fruitUuid(inst)
    for _, attr in ipairs(UUID_ATTRS) do
        local v = inst:GetAttribute(attr)
        if type(v) == "string" and looksUuid(v) then return v end
    end
    return uuidFromInstance(inst)
end

local function collectUuids()
    local list, seen = {}, {}
    for _, inst in ipairs(workspace:GetDescendants()) do
        if isFruitInstance(inst) and weightPasses(getFruitWeight(inst)) then
            local id = fruitUuid(inst)
            if id and not seen[id] then seen[id] = true; list[#list + 1] = id end
        end
    end
    return list
end

-- is this fruit a Gold/Rainbow variant? checks name + attributes (self and children)
local function isSpecialFruit(inst)
    local function hit(s)
        if type(s) ~= "string" then return false end
        s = string.lower(s)
        for _, v in ipairs(SPECIAL_VARIANTS) do
            if string.find(s, v, 1, true) then return true end
        end
        return false
    end
    if hit(inst.Name) then return true end
    for _, v in pairs(inst:GetAttributes()) do if hit(v) then return true end end
    for _, c in ipairs(inst:GetDescendants()) do
        if hit(c.Name) then return true end
        if c:IsA("ValueBase") and hit(c.Value) then return true end
        for _, v in pairs(c:GetAttributes()) do if hit(v) then return true end end
    end
    return false
end

-- cheap UUID read from an instance's OWN attributes only (no descendant walk)
local function ownUuid(inst)
    for _, attr in ipairs(UUID_ATTRS) do
        local v = inst:GetAttribute(attr)
        if type(v) == "string" and looksUuid(v) then return v end
    end
    for _, v in pairs(inst:GetAttributes()) do if looksUuid(v) then return v end end
    return nil
end

-- favorites all Gold/Rainbow fruit the player owns. The bottom hotbar is the Roblox
-- Backpack (real Tools); the top "Fruits" panel is the game's CUSTOM inventory, stored
-- elsewhere and drawn in PlayerGui. We sweep both so bag fruit is included, not just hotbar.
local favoritedSeen = {}  -- uuid -> true (avoid re-favoriting the same item every cycle)
local function favoriteInventory(verbose, force)
    local count = 0
    local handled = {}  -- uuid -> true within this pass (don't process the same id twice)

    local function take(inst, id)
        if not id or handled[id] then return end
        if not (isSpecialFruit(inst) and fruitAllowed(inst.Name)) then return end
        handled[id] = true
        if force or not favoritedSeen[id] then
            favoritedSeen[id] = true
            favoriteFruit(id)
            count += 1
            task.wait(0.06)
        end
    end

    -- 1) everything under the player: hotbar Tools (Backpack/Character) AND any custom
    --    inventory folder that holds fruit Tools / fruit instances
    for _, inst in ipairs(LocalPlayer:GetDescendants()) do
        if inst:IsA("Tool") or isFruitInstance(inst) then
            take(inst, fruitUuid(inst))
        end
    end

    -- 2) the custom "Fruits" inventory panel: slots live in PlayerGui carrying the fruit's
    --    UUID as an attribute. Cheap own-attribute read first, then confirm gold/rainbow.
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if pg then
        for _, inst in ipairs(pg:GetDescendants()) do
            local id = ownUuid(inst)
            if id then take(inst, id) end
        end
    end

    if verbose then print("[reiz] favorited " .. count .. " gold/rainbow item(s) in inventory") end
    return count
end

-- UUIDs of Gold/Rainbow fruit in the WORKSPACE (capture BEFORE harvest — uuid is on the fruit
-- instance there, which is the reliable source the working version used). Filtered by fruit type.
local function collectSpecialUuids()
    local list, seen = {}, {}
    for _, inst in ipairs(workspace:GetDescendants()) do
        if isFruitInstance(inst) and isSpecialFruit(inst)
           and (favoriteFruitFilter[fruitTypeOfInstance(inst)] ~= false) then
            local id = fruitUuid(inst)
            if id and not seen[id] then seen[id] = true; list[#list + 1] = id end
        end
    end
    return list
end

-- favorite the captured special UUIDs (runs after harvest so they're in inventory)
local function favoriteSpecials(uuids, verbose)
    if #uuids == 0 then return 0 end
    task.wait(0.25)  -- let the harvest settle into inventory
    local n = 0
    for _, id in ipairs(uuids) do
        if not favoritedSeen[id] then
            favoritedSeen[id] = true
            favoriteFruit(id)
            n += 1
            task.wait(0.08)
        end
    end
    if verbose and n > 0 then print("[reiz] favorited " .. n .. " gold/rainbow fruit") end
    return n
end

local function harvestAll(verbose)
    -- capture gold/rainbow UUIDs from workspace BEFORE harvesting (they vanish once picked)
    local specials = autoFavInv and collectSpecialUuids() or {}
    local function favLater()
        if #specials > 0 then task.spawn(favoriteSpecials, specials, verbose) end
    end

    if fireproximityprompt then
        local prompts = collectPrompts()
        if #prompts > 0 then
            if verbose then print("[reiz] firing " .. #prompts .. " harvest prompt(s)") end
            for _, p in ipairs(prompts) do
                pcall(fireproximityprompt, p)
                task.wait(HARVEST_DELAY)
            end
            favLater()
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
        favLater()
        return #uuids
    end
    if verbose then warn("[reiz] nothing to harvest (no fruit prompts / UUIDs found)") end
    return 0
end

--==[ AUTO PICKUP — dropped items (hold-E to collect, like pets) ]==--
-- pickup packet:  "q\x00<OP>$" + uuid       (no trailing flag byte)
--   $ = 0x24 = uuid length 36. OP is the hold-E pickup opcode (0x48 'H' captured; was 0x42 'B'
--   a prior session). Like SELL_PACKETS / favorites this byte changes on rejoin/update —
--   re-capture a pickup packet and update PICKUP_OP below if auto-pickup stops collecting.
--   NOTE: the server still requires you to be NEAR the drop, so auto-pickup only grabs drops
--   within range of your character (it can't vacuum the whole map without moving to them).
local PICKUP_OP       = "\x48"
local PICKUP_KEYWORDS = { "pick", "collect", "grab", "loot" }   -- prompt text that means "drop"
local DROP_CONTAINERS = { "drop", "drops", "droppeditems", "dropped",
                          "collectables", "collectibles", "loot", "worlddrops" }

local function pickupDrop(uuid)
    pcall(function()
        Event:FireServer(buffer.fromstring("q\x00" .. PICKUP_OP .. string.char(#uuid) .. uuid))
    end)
end

-- pull a uuid out of a string (drops are named "DroppedItem_<uuid>", not a bare uuid)
local function uuidInString(s)
    if type(s) ~= "string" then return nil end
    return s:match("%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x")
end

-- resolve a drop's uuid by walking up from a part/prompt (uuid in name or a uuid attribute)
local function dropUuidOf(inst)
    local a = inst
    while a and a ~= workspace do
        local nameId = uuidInString(a.Name)
        if nameId then return nameId end
        local id = ownUuid(a)
        if id then return id end
        a = a.Parent
    end
    return nil
end

-- a "pickup" ProximityPrompt (hold-E). Found even when the game hides it (Enabled=false).
local function isPickupPrompt(prompt)
    if not prompt:IsA("ProximityPrompt") then return false end
    local txt = string.lower((prompt.ActionText or "") .. " "
        .. (prompt.ObjectText or "") .. " " .. prompt.Name)
    for _, kw in ipairs(PICKUP_KEYWORDS) do
        if string.find(txt, kw, 1, true) then return true end
    end
    return false
end

-- world position of a drop (Model pivot / BasePart / first BasePart descendant)
local function dropPosition(inst)
    if inst:IsA("BasePart") then return inst.Position end
    if inst:IsA("Model") then
        local ok, cf = pcall(function() return inst:GetPivot() end)
        if ok and cf then return cf.Position end
        if inst.PrimaryPart then return inst.PrimaryPart.Position end
    end
    for _, d in ipairs(inst:GetDescendants()) do
        if d:IsA("BasePart") then return d.Position end
    end
    return nil
end

-- gather every dropped item in the workspace as { id = uuid, pos = Vector3? }
local function collectDrops()
    local list, seen = {}, {}
    local function add(id, inst)
        if id and not seen[id] then
            seen[id] = true
            list[#list + 1] = { id = id, inst = inst, pos = inst and dropPosition(inst) or nil }
        end
    end
    -- strategy 1: dedicated drop container (e.g. workspace.DroppedItems). Each child is a
    -- drop model named "DroppedItem_<uuid>" — pull the uuid straight out of the name.
    for _, inst in ipairs(workspace:GetChildren()) do
        local n = string.lower(inst.Name)
        for _, cn in ipairs(DROP_CONTAINERS) do
            if n == cn then
                for _, d in ipairs(inst:GetChildren()) do
                    add(uuidInString(d.Name) or ownUuid(d), d)
                end
                break
            end
        end
    end
    -- strategy 2: hold-E pickup prompts anywhere in the workspace
    for _, inst in ipairs(workspace:GetDescendants()) do
        if isPickupPrompt(inst) then add(dropUuidOf(inst.Parent), inst.Parent) end
    end
    return list
end

-- "hold E" on a drop = fire its ProximityPrompt (the collect prompt, even if hidden).
-- fireproximityprompt completes the hold instantly. Returns true if a prompt was fired.
local function holdPickup(inst)
    if not inst or not fireproximityprompt then return false end
    if inst:IsA("ProximityPrompt") then pcall(fireproximityprompt, inst); return true end
    local fired = false
    for _, d in ipairs(inst:GetDescendants()) do
        if d:IsA("ProximityPrompt") then
            pcall(fireproximityprompt, d)
            fired = true
        end
    end
    return fired
end

local autoPickupTP = true   -- teleport to each drop so the server's proximity check passes
local pickupCount   = 0
local function pickupAll(verbose)
    local drops = collectDrops()
    local char  = LocalPlayer.Character
    local hrp   = char and char:FindFirstChild("HumanoidRootPart")
    for _, d in ipairs(drops) do
        if autoPickupTP and hrp and d.pos then
            pcall(function() hrp.CFrame = CFrame.new(d.pos + Vector3.new(0, 3, 0)) end)
            task.wait(0.1)    -- let the server register the new position first
        end
        holdPickup(d.inst)    -- simulate hold-E via the collect ProximityPrompt
        pickupDrop(d.id)      -- packet fallback (in case the prompt is hidden/removed)
        task.wait(0.06)
    end
    if verbose then
        if #drops > 0 then print("[reiz] picked up " .. #drops .. " drop(s)")
        else warn("[reiz] no drops found (no drop container / pickup prompts in workspace)") end
    end
    return #drops
end

--==[ SELL COMMON FRUIT ONLY — favorite Gold/Rainbow, then Sell-All ]==--
-- The game's Sell-All SKIPS favorited fruit, so "sell commons, keep specials" =
--   1) favorite every Gold/Rainbow (protects them),  2) fire Sell-All (clears the unfavorited).
-- This avoids per-fruit selling / the bag->hotbar move entirely and is the game's own mechanic.

-- is this Tool/instance a fruit of any variant? (Shovel/Build/seeds are excluded)
-- Backpack fruit Tools are named like "Strawberry [Gold] [1.39kg]" — a weight tag in brackets
-- is the reliable giveaway (seeds/tools never have one). FRUIT_NAMES is a fallback only, since
-- SeedShop entries may be named "<Fruit> Seed" and not match the bare fruit type.
local function isFruitItem(inst)
    if isFruitInstance(inst) then return true end
    if inst.Name:match("%[%s*[%d%.]+%s*[kK][gG]%s*%]") then return true end
    return isFruit(fruitTypeOf(inst.Name))
end

-- count common (unfavorited-eligible) fruit currently owned, for status display
local function countCommonFruit()
    local n, seen = 0, {}
    for _, inst in ipairs(LocalPlayer:GetDescendants()) do
        if (inst:IsA("Tool") or isFruitInstance(inst))
           and isFruitItem(inst) and not isSpecialFruit(inst) then
            local id = fruitUuid(inst)
            if id and not seen[id] then seen[id] = true; n += 1 end
        end
    end
    return n
end

local function sellCommonFruit(verbose)
    -- SAFETY: never Sell-All until the favorite opcode is calibrated, otherwise Gold/Rainbow
    -- wouldn't be protected and would be sold too. Favorite one fruit manually to calibrate.
    if not LearnedOp.fav then
        if verbose then warn("[reiz] favorite not calibrated yet — favorite ONE fruit manually first "
            .. "(skipping sell so gold/rainbow stay safe)") end
        return 0
    end
    local commons = countCommonFruit()
    favoriteInventory(false, false)   -- protect every Gold/Rainbow (cached, so cheap after first)
    task.wait(0.3)                    -- let the favorite packets land before selling
    sell()                            -- Sell-All; the game skips favorited (= keeps specials)
    if verbose then print("[reiz] sell-all fired; ~" .. commons .. " common fruit sold, gold/rainbow kept") end
    return commons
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
local autoPickup = false
local autoSellCommon = false
local interval = 1.0
local sellCount, harvestCount = 0, 0
local stockPanel        -- forward-declared so closeBtn / toggle handlers can see it
local favPanel          -- favorite-fruit filter panel (also left side)
local leftPanel = nil   -- which left panel is open: nil | "stock" | "fav"

------------------------------------------------ UI helpers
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

------------------------------------------------ ROOT GUI
local gui = Instance.new("ScreenGui")
gui.Name = "ReizHub"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")

------------------------------------------------ MAIN PANEL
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

-- header bar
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

local accent = Instance.new("Frame")
accent.Size = UDim2.new(1, 0, 0, 2)
accent.Position = UDim2.new(0, 0, 1, -2)
accent.BackgroundColor3 = C.red
accent.BorderSizePixel = 0
accent.Parent = bar

local title = Instance.new("TextLabel")
title.BackgroundTransparency = 1
title.Position = UDim2.fromOffset(14, 0)
title.Size = UDim2.new(1, -104, 1, 0)
title.Font = Enum.Font.GothamBold
title.Text = "REIZ HUB"
title.TextColor3 = C.text
title.TextSize = 17
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = bar

local dot = Instance.new("TextLabel")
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

-- stock panel toggle (left of close)
local function headerToggle(icon, x)
    local b = Instance.new("TextButton")
    b.AnchorPoint = Vector2.new(1, 0.5)
    b.Position = UDim2.new(1, x, 0.5, 0)
    b.Size = UDim2.fromOffset(24, 24)
    b.Text = icon
    b.Font = Enum.Font.GothamBold
    b.TextSize = 13
    b.TextColor3 = C.text
    b.AutoButtonColor = false
    b.Parent = bar
    corner(b, 6)
    setBase(b, C.button); addHover(b)
    return b
end

local favToggle   = headerToggle("★", -70)   -- favorite-fruit filter panel
local stockToggle = headerToggle("▦", -40)   -- stock panel

local function setLeftPanel(which)
    leftPanel = which
    if stockPanel then stockPanel.Visible = (which == "stock") end
    if favPanel   then favPanel.Visible   = (which == "fav")   end
    setBase(stockToggle, which == "stock" and C.red or C.button)
    setBase(favToggle,   which == "fav"   and C.red or C.button)
end
stockToggle.MouseButton1Click:Connect(function()
    setLeftPanel(leftPanel == "stock" and nil or "stock")
end)
favToggle.MouseButton1Click:Connect(function()
    setLeftPanel(leftPanel == "fav" and nil or "fav")
end)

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
local favoriteBtn    = makeButton("Auto Favorite : ON", 220, false)
local favoriteInvBtn = makeButton("★  Favorite Inventory", 262, true)
local autoPickupBtn  = makeButton("Auto Pickup : OFF", 304, false)
local sellCommonBtn  = makeButton("Auto Sell Common : OFF", 346, false)

local label = Instance.new("TextLabel")
label.BackgroundTransparency = 1
label.Position = UDim2.fromOffset(16, 390)
label.Size = UDim2.fromOffset(130, 28)
label.Font = Enum.Font.Gotham
label.Text = "Auto interval (sec)"
label.TextColor3 = C.sub
label.TextSize = 13
label.TextXAlignment = Enum.TextXAlignment.Left
label.Parent = main

local box = Instance.new("TextBox")
box.AnchorPoint = Vector2.new(1, 0)
box.Position = UDim2.new(1, -14, 0, 390)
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

-- weight threshold row
local wlabel = Instance.new("TextLabel")
wlabel.BackgroundTransparency = 1
wlabel.Position = UDim2.fromOffset(16, 426)
wlabel.Size = UDim2.fromOffset(78, 28)
wlabel.Font = Enum.Font.Gotham
wlabel.Text = "Weight (kg)"
wlabel.TextColor3 = C.sub
wlabel.TextSize = 13
wlabel.TextXAlignment = Enum.TextXAlignment.Left
wlabel.Parent = main

local wmodeBtn = Instance.new("TextButton")
wmodeBtn.Position = UDim2.fromOffset(98, 426)
wmodeBtn.Size = UDim2.fromOffset(34, 28)
wmodeBtn.Text = "≤"               -- ≤ harvest lighter-or-equal (default); ≥ harvest heavier-or-equal
wmodeBtn.Font = Enum.Font.GothamBold
wmodeBtn.TextSize = 15
wmodeBtn.TextColor3 = C.text
wmodeBtn.AutoButtonColor = false
wmodeBtn.Parent = main
corner(wmodeBtn, 6)
setBase(wmodeBtn, C.button); addHover(wmodeBtn)

local wbox = Instance.new("TextBox")
wbox.AnchorPoint = Vector2.new(1, 0)
wbox.Position = UDim2.new(1, -14, 0, 426)
wbox.Size = UDim2.fromOffset(70, 28)
wbox.BackgroundColor3 = C.button
wbox.Text = tostring(weightThreshold)
wbox.Font = Enum.Font.GothamMedium
wbox.TextSize = 13
wbox.TextColor3 = C.text
wbox.ClearTextOnFocus = false
wbox.Parent = main
corner(wbox, 6)
stroke(wbox, C.redDark, 1, 0.3)

local status = Instance.new("TextLabel")
status.BackgroundTransparency = 1
status.Position = UDim2.fromOffset(14, 466)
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

local PANEL_SIZE = UDim2.fromOffset(280, 524)

------------------------------------------------ BUTTON BEHAVIOR
box.FocusLost:Connect(function()
    local n = tonumber(box.Text)
    if n and n > 0 then interval = n else box.Text = tostring(interval) end
end)

wbox.FocusLost:Connect(function()
    local n = tonumber(wbox.Text)
    if n and n >= 0 then
        weightThreshold = n
        status.Text = (n <= 0) and "weight filter off"
            or ("harvest " .. wmodeBtn.Text .. " " .. n .. "kg")
    else
        wbox.Text = tostring(weightThreshold)
    end
end)

wmodeBtn.MouseButton1Click:Connect(function()
    weightMode = (weightMode == "min") and "max" or "min"
    wmodeBtn.Text = (weightMode == "min") and "≥" or "≤"
    status.Text = (weightThreshold <= 0) and "weight filter off"
        or ("harvest " .. wmodeBtn.Text .. " " .. weightThreshold .. "kg")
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

-- auto-favorite loop: repeatedly favorites gold/rainbow fruit, INCLUDING fruit already
-- sitting in the bag (Backpack) + equipped. Runs every ~1.5s while ON. favoritedSeen keeps
-- it from re-sending packets for items already favorited, so the loop is cheap.
local favLoopRunning = false
local function startFavLoop()
    if favLoopRunning then return end
    favLoopRunning = true
    task.spawn(function()
        while autoFavInv do
            pcall(favoriteInventory, false, false)
            task.wait(1.5)
        end
        favLoopRunning = false
    end)
end

-- auto-favorite toggle (default ON; loops over inventory + bag every ~1.5s)
setBase(favoriteBtn, autoFavInv and C.red or C.button)
if autoFavInv then startFavLoop() end
favoriteBtn.MouseButton1Click:Connect(function()
    autoFavInv = not autoFavInv
    favoriteBtn.Text = "Auto Favorite : " .. (autoFavInv and "ON" or "OFF")
    setBase(favoriteBtn, autoFavInv and C.red or C.button)
    status.Text = "auto-favorite: " .. (autoFavInv and "ON" or "OFF")
    if autoFavInv then startFavLoop() end
end)

favoriteInvBtn.MouseButton1Click:Connect(function()
    local n = favoriteInventory(true, true)   -- force: favorite all matching now
    status.Text = (n > 0) and ("favorited " .. n .. " item(s)") or "no gold/rainbow in inventory"
end)

-- auto-pickup toggle: continuously collects dropped items (hold-E pickups) while ON
autoPickupBtn.MouseButton1Click:Connect(function()
    autoPickup = not autoPickup
    autoPickupBtn.Text = "Auto Pickup : " .. (autoPickup and "ON" or "OFF")
    setBase(autoPickupBtn, autoPickup and C.red or C.button)
    if autoPickup then
        task.spawn(function()
            while autoPickup do
                local ok, n = pcall(pickupAll, false)
                if ok and n and n > 0 then
                    pickupCount += n
                    status.Text = "auto-pickup total: " .. pickupCount
                end
                task.wait(0.5)
            end
        end)
    else
        status.Text = "auto-pickup: OFF"
    end
end)

-- auto-sell-common toggle: continuously sells common fruit, keeps gold/rainbow
sellCommonBtn.MouseButton1Click:Connect(function()
    autoSellCommon = not autoSellCommon
    sellCommonBtn.Text = "Auto Sell Common : " .. (autoSellCommon and "ON" or "OFF")
    setBase(sellCommonBtn, autoSellCommon and C.red or C.button)
    if autoSellCommon then
        task.spawn(function()
            while autoSellCommon do
                local ok, n = pcall(sellCommonFruit, false)
                if ok and n and n > 0 then status.Text = "auto-sold " .. n .. " common fruit" end
                task.wait(interval)
            end
        end)
    else
        status.Text = "auto-sell common: OFF"
    end
end)

closeBtn.MouseButton1Click:Connect(function()
    autoSell, autoHarvest, autoPickup, autoSellCommon = false, false, false, false
    if stockPanel then stockPanel.Visible = false end
    if favPanel then favPanel.Visible = false end
    main.ClipsDescendants = true   -- re-clip for the shrink animation
    TweenService:Create(main, TweenInfo.new(0.25, Enum.EasingStyle.Quad), {Size = UDim2.fromOffset(0, 0)}):Play()
    task.wait(0.28)
    gui:Destroy()
end)

-- drag (header)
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

------------------------------------------------ STOCK DISPLAY (left side, toggle via ▦ in header)
-- Reads ReplicatedStorage.StockValues.<SeedShop|GearShop>.Items
-- (NumberValue per item, .Value = stock count). Only in-stock items are shown.
local STOCK_W = 264          -- width of the stock panel
local ROW_H   = 26           -- height of each item row

stockPanel = Instance.new("Frame")
stockPanel.Name = "StockPanel"
stockPanel.AnchorPoint = Vector2.new(1, 0)
stockPanel.Position = UDim2.new(0, -10, 0, 0)      -- 10px gap to the left of main
stockPanel.Size = UDim2.new(0, STOCK_W, 1, 0)      -- same height as main
stockPanel.BackgroundColor3 = C.panel
stockPanel.BorderSizePixel = 0
stockPanel.Visible = false                          -- hidden by default; toggle with ▦
stockPanel.Parent = main
corner(stockPanel, 12)
stroke(stockPanel, C.red, 1.4, 0.15)
do
    local g = Instance.new("UIGradient", stockPanel)
    g.Rotation = 90
    g.Color = ColorSequence.new(C.panel, C.bg)
end

-- header
local sbar = Instance.new("Frame")
sbar.Size = UDim2.new(1, 0, 0, 40)
sbar.BackgroundColor3 = C.bg
sbar.BorderSizePixel = 0
sbar.Parent = stockPanel
corner(sbar, 12)
do
    local g = Instance.new("UIGradient", sbar)
    g.Color = ColorSequence.new(C.redDark, C.bg)
    g.Offset = Vector2.new(-0.35, 0)
end
do
    local sAccent = Instance.new("Frame")
    sAccent.Size = UDim2.new(1, 0, 0, 2)
    sAccent.Position = UDim2.new(0, 0, 1, -2)
    sAccent.BackgroundColor3 = C.red
    sAccent.BorderSizePixel = 0
    sAccent.Parent = sbar
end

local sTitle2 = Instance.new("TextLabel")
sTitle2.BackgroundTransparency = 1
sTitle2.Position = UDim2.fromOffset(14, 0)
sTitle2.Size = UDim2.new(1, -78, 1, 0)
sTitle2.Font = Enum.Font.GothamBold
sTitle2.Text = "STOCK"
sTitle2.TextColor3 = C.text
sTitle2.TextSize = 15
sTitle2.TextXAlignment = Enum.TextXAlignment.Left
sTitle2.Parent = sbar

-- filter toggle: show ALL items vs only in-stock
local stockShowAll = true       -- changed mind: default to showing everything
local allRefresh = {}           -- row refresh callbacks (re-run when filter flips)

local filterBtn = Instance.new("TextButton")
filterBtn.AnchorPoint = Vector2.new(1, 0.5)
filterBtn.Position = UDim2.new(1, -10, 0.5, 0)
filterBtn.Size = UDim2.fromOffset(54, 22)
filterBtn.Text = "ALL"
filterBtn.Font = Enum.Font.GothamBold
filterBtn.TextSize = 11
filterBtn.TextColor3 = C.text
filterBtn.AutoButtonColor = false
filterBtn.Parent = sbar
corner(filterBtn, 5)
setBase(filterBtn, C.red); addHover(filterBtn)
filterBtn.MouseButton1Click:Connect(function()
    stockShowAll = not stockShowAll
    filterBtn.Text = stockShowAll and "ALL" or "AVAIL"   -- AVAIL = in-stock only
    setBase(filterBtn, stockShowAll and C.red or C.button)
    for _, f in ipairs(allRefresh) do f() end
end)

-- scrolling list
local listFrame = Instance.new("ScrollingFrame")
listFrame.Position = UDim2.fromOffset(8, 48)
listFrame.Size = UDim2.new(1, -16, 1, -58)
listFrame.BackgroundTransparency = 1
listFrame.BorderSizePixel = 0
listFrame.ScrollBarThickness = 4
listFrame.ScrollBarImageColor3 = C.red
listFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
listFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
listFrame.Parent = stockPanel
do
    local lay = Instance.new("UIListLayout", listFrame)
    lay.SortOrder = Enum.SortOrder.LayoutOrder   -- section headers + alpha rows
    lay.Padding = UDim.new(0, 2)
end

-- shared auto-buy state across all shops (keyed by item name)
local autoBuySet = {}
local autoBuyRunning = false
local shopFolders = {}    -- list of Items folders to search for auto-buy

local function startAutoBuyLoop()
    if autoBuyRunning then return end
    autoBuyRunning = true
    task.spawn(function()
        while next(autoBuySet) ~= nil do
            for name in pairs(autoBuySet) do
                for _, folder in ipairs(shopFolders) do
                    local item = folder:FindFirstChild(name)
                    if item and (item.Value or 0) > 0 then
                        buySeed(name)       -- buy packet: "w" + len + name
                        task.wait(0.1)
                        break
                    end
                end
            end
            task.wait(interval)
        end
        autoBuyRunning = false
    end)
end

-- builds one shop section (header + in-stock rows) into the shared list
local function buildShop(folderName, title, baseOrder)
    local sv = ReplicatedStorage:FindFirstChild("StockValues")
    local shop = sv and sv:FindFirstChild(folderName)
    local items = shop and shop:FindFirstChild("Items")
    if not items then return false end
    shopFolders[#shopFolders + 1] = items
    local nextRestock = shop:FindFirstChild("UnixNextRestock")

    -- section header (auto-hides when nothing in stock)
    local header = Instance.new("Frame")
    header.LayoutOrder = baseOrder
    header.Size = UDim2.new(1, 0, 0, 22)
    header.BackgroundTransparency = 1
    header.Visible = false
    header.Parent = listFrame

    local hLbl = Instance.new("TextLabel")
    hLbl.BackgroundTransparency = 1
    hLbl.Position = UDim2.fromOffset(2, 0)
    hLbl.Size = UDim2.new(0.6, 0, 1, 0)
    hLbl.Font = Enum.Font.GothamBold
    hLbl.Text = title
    hLbl.TextColor3 = C.red
    hLbl.TextSize = 12
    hLbl.TextXAlignment = Enum.TextXAlignment.Left
    hLbl.Parent = header

    local tLbl = Instance.new("TextLabel")   -- per-shop restock timer
    tLbl.AnchorPoint = Vector2.new(1, 0)
    tLbl.BackgroundTransparency = 1
    tLbl.Position = UDim2.new(1, -2, 0, 0)
    tLbl.Size = UDim2.new(0.4, 0, 1, 0)
    tLbl.Font = Enum.Font.Gotham
    tLbl.Text = ""
    tLbl.TextColor3 = C.sub
    tLbl.TextSize = 11
    tLbl.TextXAlignment = Enum.TextXAlignment.Right
    tLbl.Parent = header

    local rows = {}        -- name -> row frame
    local visibleCount = 0
    local function updateHeader()
        header.Visible = visibleCount > 0
        hLbl.Text = ("%s (%d)"):format(title, visibleCount)
    end

    local function makeRow(item, order)
        local row = Instance.new("Frame")
        row.Name = item.Name
        row.LayoutOrder = order
        row.Size = UDim2.new(1, 0, 0, ROW_H)
        row.BackgroundColor3 = C.button
        row.BackgroundTransparency = 0.55
        row.BorderSizePixel = 0
        row.Visible = false        -- shown only when in stock
        row.Parent = listFrame
        corner(row, 5)

        local nameLbl = Instance.new("TextLabel")
        nameLbl.BackgroundTransparency = 1
        nameLbl.Position = UDim2.fromOffset(8, 0)
        nameLbl.Size = UDim2.new(1, -142, 1, 0)   -- room for count + buy + auto
        nameLbl.Font = Enum.Font.Gotham
        nameLbl.Text = item.Name
        nameLbl.TextColor3 = C.text
        nameLbl.TextSize = 12
        nameLbl.TextXAlignment = Enum.TextXAlignment.Left
        nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
        nameLbl.Parent = row

        local countLbl = Instance.new("TextLabel")
        countLbl.AnchorPoint = Vector2.new(1, 0.5)
        countLbl.BackgroundTransparency = 1
        countLbl.Position = UDim2.new(1, -98, 0.5, 0)
        countLbl.Size = UDim2.fromOffset(30, ROW_H)
        countLbl.Font = Enum.Font.GothamBold
        countLbl.TextColor3 = Color3.fromRGB(90, 220, 120)
        countLbl.TextSize = 12
        countLbl.TextXAlignment = Enum.TextXAlignment.Right
        countLbl.Parent = row

        -- one-time buy
        local buyBtn = Instance.new("TextButton")
        buyBtn.AnchorPoint = Vector2.new(1, 0.5)
        buyBtn.Position = UDim2.new(1, -50, 0.5, 0)
        buyBtn.Size = UDim2.fromOffset(42, ROW_H - 8)
        buyBtn.Text = "BUY"
        buyBtn.Font = Enum.Font.GothamBold
        buyBtn.TextSize = 11
        buyBtn.TextColor3 = C.text
        buyBtn.AutoButtonColor = false
        buyBtn.Parent = row
        corner(buyBtn, 5)
        setBase(buyBtn, C.red); addHover(buyBtn)
        buyBtn.MouseButton1Click:Connect(function()
            buySeed(item.Name)
            status.Text = "bought " .. item.Name
        end)

        -- auto-buy toggle
        local autoBtn = Instance.new("TextButton")
        autoBtn.AnchorPoint = Vector2.new(1, 0.5)
        autoBtn.Position = UDim2.new(1, -4, 0.5, 0)
        autoBtn.Size = UDim2.fromOffset(42, ROW_H - 8)
        autoBtn.Text = "AUTO"
        autoBtn.Font = Enum.Font.GothamBold
        autoBtn.TextSize = 10
        autoBtn.TextColor3 = C.sub
        autoBtn.AutoButtonColor = false
        autoBtn.Parent = row
        corner(autoBtn, 5)
        setBase(autoBtn, C.button); addHover(autoBtn)
        autoBtn.MouseButton1Click:Connect(function()
            if autoBuySet[item.Name] then
                autoBuySet[item.Name] = nil
                setBase(autoBtn, C.button)
                autoBtn.TextColor3 = C.sub
                status.Text = "auto-buy off: " .. item.Name
            else
                autoBuySet[item.Name] = true
                setBase(autoBtn, C.red)
                autoBtn.TextColor3 = C.text
                status.Text = "auto-buy on: " .. item.Name
                startAutoBuyLoop()
            end
        end)

        local function refresh()
            local v = item.Value or 0
            countLbl.Text = "x" .. tostring(v)
            if v > 0 then        -- in stock: bright
                countLbl.TextColor3 = Color3.fromRGB(90, 220, 120)
                nameLbl.TextColor3 = C.text
                row.BackgroundTransparency = 0.55
                setBase(buyBtn, C.red)
                buyBtn.TextColor3 = C.text
            else                 -- out of stock: dimmed
                countLbl.TextColor3 = C.sub
                nameLbl.TextColor3 = C.sub
                row.BackgroundTransparency = 0.8
                setBase(buyBtn, C.button)
                buyBtn.TextColor3 = C.sub
            end
            local shown = stockShowAll or v > 0
            if row.Visible ~= shown then
                row.Visible = shown
                visibleCount += shown and 1 or -1
                updateHeader()
            end
        end
        refresh()
        item:GetPropertyChangedSignal("Value"):Connect(refresh)
        allRefresh[#allRefresh + 1] = refresh
        rows[item.Name] = row
    end

    -- build rows alphabetically (LayoutOrder = baseOrder + index)
    local sorted = {}
    for _, item in ipairs(items:GetChildren()) do
        if item:IsA("ValueBase") then sorted[#sorted + 1] = item end
    end
    table.sort(sorted, function(a, b) return a.Name < b.Name end)
    for i, item in ipairs(sorted) do makeRow(item, baseOrder + i) end

    -- keep in sync with added/removed items
    items.ChildAdded:Connect(function(c)
        if c:IsA("ValueBase") and not rows[c.Name] then
            makeRow(c, baseOrder + 999)   -- appended; order within section is cosmetic
        end
    end)
    items.ChildRemoved:Connect(function(c)
        local r = rows[c.Name]
        if r then
            if r.Visible then visibleCount -= 1; updateHeader() end
            r:Destroy(); rows[c.Name] = nil
        end
        autoBuySet[c.Name] = nil
    end)

    -- per-shop restock countdown
    if nextRestock then
        task.spawn(function()
            while stockPanel.Parent do
                local remaining = math.floor((nextRestock.Value or 0) - os.time())
                if remaining > 0 then
                    tLbl.Text = ("%d:%02d"):format(remaining // 60, remaining % 60)
                    tLbl.TextColor3 = C.sub
                else
                    tLbl.Text = "ready"
                    tLbl.TextColor3 = Color3.fromRGB(90, 220, 120)
                end
                task.wait(1)
            end
        end)
    end
    return true
end

-- builds the WILD PETS section (catch via "K" packet + WildPetRef instance)
local function buildWildPets(baseOrder)
    local map = workspace:FindFirstChild("Map")
    local spawns = map and map:FindFirstChild("WildPetSpawns")
    local petRef = map and map:FindFirstChild("WildPetRef")
    if not spawns then return false end

    -- header with AUTO-catch toggle
    local header = Instance.new("Frame")
    header.LayoutOrder = baseOrder
    header.Size = UDim2.new(1, 0, 0, 22)
    header.BackgroundTransparency = 1
    header.Visible = false
    header.Parent = listFrame

    local hLbl = Instance.new("TextLabel")
    hLbl.BackgroundTransparency = 1
    hLbl.Position = UDim2.fromOffset(2, 0)
    hLbl.Size = UDim2.new(1, -50, 1, 0)
    hLbl.Font = Enum.Font.GothamBold
    hLbl.Text = "WILD PETS"
    hLbl.TextColor3 = C.red
    hLbl.TextSize = 12
    hLbl.TextXAlignment = Enum.TextXAlignment.Left
    hLbl.Parent = header

    local autoCatchBtn = Instance.new("TextButton")
    autoCatchBtn.AnchorPoint = Vector2.new(1, 0.5)
    autoCatchBtn.Position = UDim2.new(1, -2, 0.5, 0)
    autoCatchBtn.Size = UDim2.fromOffset(42, 18)
    autoCatchBtn.Text = "AUTO"
    autoCatchBtn.Font = Enum.Font.GothamBold
    autoCatchBtn.TextSize = 10
    autoCatchBtn.TextColor3 = C.sub
    autoCatchBtn.AutoButtonColor = false
    autoCatchBtn.Parent = header
    corner(autoCatchBtn, 5)
    setBase(autoCatchBtn, C.button); addHover(autoCatchBtn)

    local rows = {}        -- spawn instance -> row frame
    local count = 0
    local order = baseOrder
    local autoCatch = false

    local function updateHeader()
        header.Visible = count > 0
        hLbl.Text = ("WILD PETS (%d)"):format(count)
    end

    local function speciesOf(spawn)
        return spawn.Name:match("^WildPet_(.-)_WildPet_") or spawn.Name
    end

    local function refForSpawn(spawn)
        local uuid = spawn.Name:match(
            "(%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x)")
        if uuid and petRef then
            return petRef:FindFirstChild("WildPet_" .. uuid)
        end
        return nil
    end

    -- world position of the pet (server checks proximity, so we must be near it)
    local function targetCFrame(spawn, ref)
        local function cf(o)
            if not o then return nil end
            if o:IsA("BasePart") then return o.CFrame end
            if o:IsA("Model") then
                local ok, p = pcall(function() return o:GetPivot() end)
                if ok then return p end
            end
            return nil
        end
        return cf(spawn) or cf(ref)
    end

    -- teleport to the pet and fire the catch packet a few times (the "hold E")
    -- does NOT restore position; the caller saves/restores so batch catches are smooth
    local function doCatch(spawn)
        local ref = refForSpawn(spawn)
        if not ref then return false end
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        if not hrp then return false end

        local cf = targetCFrame(spawn, ref)
        if cf then
            hrp.CFrame = cf + Vector3.new(0, 4, 0)   -- stand on the pet
            task.wait(0.2)                            -- let the server register proximity
        end
        for _ = 1, 4 do                               -- simulate holding E
            pcall(function() Event:FireServer(buffer.fromstring("K\x00"), { ref }) end)
            task.wait(0.12)
        end
        return true
    end

    local PET_ROW_H = 40
    local RARITY_COLORS = {
        Common    = Color3.fromRGB(170, 170, 180),
        Uncommon  = Color3.fromRGB(90, 220, 120),
        Rare      = Color3.fromRGB(80, 150, 255),
        Epic      = Color3.fromRGB(180, 110, 255),
        Legendary = Color3.fromRGB(255, 190, 70),
        Mythic    = Color3.fromRGB(255, 90, 90),
    }
    local function commas(n)
        local s = tostring(math.floor(tonumber(n) or 0))
        local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
        return (out:gsub("^,", ""))
    end

    local function makeRow(spawn)
        if rows[spawn] then return end
        order += 1
        local ref     = refForSpawn(spawn)
        local pname   = (ref and ref:GetAttribute("PetName")) or speciesOf(spawn)
        local rarity  = ref and ref:GetAttribute("Rarity")
        local price   = ref and ref:GetAttribute("Price")

        local row = Instance.new("Frame")
        row.Name = spawn.Name
        row.LayoutOrder = order
        row.Size = UDim2.new(1, 0, 0, PET_ROW_H)
        row.BackgroundColor3 = C.button
        row.BackgroundTransparency = 0.55
        row.BorderSizePixel = 0
        row.Parent = listFrame
        corner(row, 5)

        local nameLbl = Instance.new("TextLabel")
        nameLbl.BackgroundTransparency = 1
        nameLbl.Position = UDim2.fromOffset(8, 3)
        nameLbl.Size = UDim2.new(1, -66, 0, 18)
        nameLbl.Font = Enum.Font.GothamMedium
        nameLbl.Text = pname
        nameLbl.TextColor3 = C.text
        nameLbl.TextSize = 13
        nameLbl.TextXAlignment = Enum.TextXAlignment.Left
        nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
        nameLbl.Parent = row

        -- subtitle: rarity (colored) + price
        local subLbl = Instance.new("TextLabel")
        subLbl.BackgroundTransparency = 1
        subLbl.Position = UDim2.fromOffset(8, 20)
        subLbl.Size = UDim2.new(1, -66, 0, 16)
        subLbl.Font = Enum.Font.Gotham
        subLbl.TextSize = 11
        subLbl.TextXAlignment = Enum.TextXAlignment.Left
        subLbl.TextTruncate = Enum.TextTruncate.AtEnd
        subLbl.TextColor3 = (rarity and RARITY_COLORS[rarity]) or C.sub
        local parts = {}
        if rarity then parts[#parts + 1] = tostring(rarity) end
        if price then parts[#parts + 1] = "$" .. commas(price) end
        subLbl.Text = (#parts > 0) and table.concat(parts, "  •  ") or "—"
        subLbl.Parent = row

        local catchBtn = Instance.new("TextButton")
        catchBtn.AnchorPoint = Vector2.new(1, 0.5)
        catchBtn.Position = UDim2.new(1, -4, 0.5, 0)
        catchBtn.Size = UDim2.fromOffset(52, PET_ROW_H - 12)
        catchBtn.Text = "CATCH"
        catchBtn.Font = Enum.Font.GothamBold
        catchBtn.TextSize = 11
        catchBtn.TextColor3 = C.text
        catchBtn.AutoButtonColor = false
        catchBtn.Parent = row
        corner(catchBtn, 5)
        setBase(catchBtn, C.red); addHover(catchBtn)
        catchBtn.MouseButton1Click:Connect(function()
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            local original = hrp and hrp.CFrame
            local ok = doCatch(spawn)
            if hrp and original then task.wait(0.1); hrp.CFrame = original end  -- return home
            status.Text = ok and ("caught " .. pname) or ("can't catch " .. pname)
        end)

        rows[spawn] = row
        count += 1
        updateHeader()
    end

    for _, s in ipairs(spawns:GetChildren()) do
        if s:IsA("Model") or s:IsA("BasePart") or s:IsA("Folder") then makeRow(s) end
    end

    spawns.ChildAdded:Connect(function(c)
        task.wait()  -- let the name populate
        makeRow(c)
    end)
    spawns.ChildRemoved:Connect(function(c)
        local r = rows[c]
        if r then r:Destroy(); rows[c] = nil; count -= 1; updateHeader() end
    end)

    autoCatchBtn.MouseButton1Click:Connect(function()
        autoCatch = not autoCatch
        setBase(autoCatchBtn, autoCatch and C.red or C.button)
        autoCatchBtn.TextColor3 = autoCatch and C.text or C.sub
        status.Text = "auto-catch: " .. (autoCatch and "ON" or "OFF")
        if autoCatch then
            task.spawn(function()
                while autoCatch do
                    local char = LocalPlayer.Character
                    local hrp = char and char:FindFirstChild("HumanoidRootPart")
                    local original = hrp and hrp.CFrame
                    for _, s in ipairs(spawns:GetChildren()) do
                        if not autoCatch then break end
                        doCatch(s)
                    end
                    if hrp and original then hrp.CFrame = original end  -- return home after the sweep
                    task.wait(interval)
                end
            end)
        end
    end)

    return true
end

do
    local builtSeed = buildShop("SeedShop", "SEEDS", 0)
    local builtGear = buildShop("GearShop", "GEAR", 1000)
    local builtPets = buildWildPets(2000)
    if not (builtSeed or builtGear or builtPets) then
        local none = Instance.new("TextLabel")
        none.BackgroundTransparency = 1
        none.Size = UDim2.new(1, 0, 0, 40)
        none.Font = Enum.Font.Gotham
        none.Text = "No SeedShop / GearShop /\nWildPetSpawns found"
        none.TextColor3 = C.sub
        none.TextSize = 12
        none.TextWrapped = true
        none.Parent = listFrame
    end
end

------------------------------------------------ FAVORITE FILTER PANEL (left side, ★)
favPanel = Instance.new("Frame")
favPanel.Name = "FavPanel"
favPanel.AnchorPoint = Vector2.new(1, 0)
favPanel.Position = UDim2.new(0, -10, 0, 0)
favPanel.Size = UDim2.new(0, STOCK_W, 1, 0)
favPanel.BackgroundColor3 = C.panel
favPanel.BorderSizePixel = 0
favPanel.Visible = false
favPanel.Parent = main
corner(favPanel, 12)
stroke(favPanel, C.red, 1.4, 0.15)
do
    local g = Instance.new("UIGradient", favPanel)
    g.Rotation = 90
    g.Color = ColorSequence.new(C.panel, C.bg)
end

do
    local fbar = Instance.new("Frame")
    fbar.Size = UDim2.new(1, 0, 0, 40)
    fbar.BackgroundColor3 = C.bg
    fbar.BorderSizePixel = 0
    fbar.Parent = favPanel
    corner(fbar, 12)
    local g = Instance.new("UIGradient", fbar)
    g.Color = ColorSequence.new(C.redDark, C.bg)
    g.Offset = Vector2.new(-0.35, 0)
    local acc = Instance.new("Frame")
    acc.Size = UDim2.new(1, 0, 0, 2)
    acc.Position = UDim2.new(0, 0, 1, -2)
    acc.BackgroundColor3 = C.red
    acc.BorderSizePixel = 0
    acc.Parent = fbar
    local ft = Instance.new("TextLabel")
    ft.BackgroundTransparency = 1
    ft.Position = UDim2.fromOffset(14, 0)
    ft.Size = UDim2.new(1, -28, 1, 0)
    ft.Font = Enum.Font.GothamBold
    ft.Text = "FAVORITE FRUITS"
    ft.TextColor3 = C.text
    ft.TextSize = 15
    ft.TextXAlignment = Enum.TextXAlignment.Left
    ft.Parent = fbar
end

local fnote = Instance.new("TextLabel")
fnote.BackgroundTransparency = 1
fnote.Position = UDim2.fromOffset(14, 46)
fnote.Size = UDim2.new(1, -110, 0, 16)
fnote.Font = Enum.Font.Gotham
fnote.Text = "ON = auto-favorite"
fnote.TextColor3 = C.sub
fnote.TextSize = 11
fnote.TextXAlignment = Enum.TextXAlignment.Left
fnote.Parent = favPanel

local favRows = {}   -- name -> setter(bool)
local function setAllFav(v)
    for _, setter in pairs(favRows) do setter(v) end
end

local function favQuickBtn(text, xOff)
    local b = Instance.new("TextButton")
    b.AnchorPoint = Vector2.new(1, 0)
    b.Position = UDim2.new(1, xOff, 0, 45)
    b.Size = UDim2.fromOffset(40, 18)
    b.Text = text
    b.Font = Enum.Font.GothamBold
    b.TextSize = 10
    b.TextColor3 = C.text
    b.AutoButtonColor = false
    b.Parent = favPanel
    corner(b, 5)
    setBase(b, C.button); addHover(b)
    return b
end
favQuickBtn("ALL", -10).MouseButton1Click:Connect(function() setAllFav(true) end)
favQuickBtn("NONE", -54).MouseButton1Click:Connect(function() setAllFav(false) end)

local fList = Instance.new("ScrollingFrame")
fList.Position = UDim2.fromOffset(8, 68)
fList.Size = UDim2.new(1, -16, 1, -78)
fList.BackgroundTransparency = 1
fList.BorderSizePixel = 0
fList.ScrollBarThickness = 4
fList.ScrollBarImageColor3 = C.red
fList.CanvasSize = UDim2.new(0, 0, 0, 0)
fList.AutomaticCanvasSize = Enum.AutomaticSize.Y
fList.Parent = favPanel
do
    local lay = Instance.new("UIListLayout", fList)
    lay.SortOrder = Enum.SortOrder.Name
    lay.Padding = UDim.new(0, 2)
end

local function makeFavRow(name)
    if favRows[name] then return end
    local enabled = favoriteFruitFilter[name] ~= false

    local row = Instance.new("Frame")
    row.Name = name
    row.Size = UDim2.new(1, 0, 0, ROW_H)
    row.BackgroundColor3 = C.button
    row.BackgroundTransparency = 0.55
    row.BorderSizePixel = 0
    row.Parent = fList
    corner(row, 5)

    local nm = Instance.new("TextLabel")
    nm.BackgroundTransparency = 1
    nm.Position = UDim2.fromOffset(8, 0)
    nm.Size = UDim2.new(1, -56, 1, 0)
    nm.Font = Enum.Font.Gotham
    nm.Text = name
    nm.TextSize = 12
    nm.TextXAlignment = Enum.TextXAlignment.Left
    nm.TextTruncate = Enum.TextTruncate.AtEnd
    nm.Parent = row

    local tg = Instance.new("TextButton")
    tg.AnchorPoint = Vector2.new(1, 0.5)
    tg.Position = UDim2.new(1, -4, 0.5, 0)
    tg.Size = UDim2.fromOffset(42, ROW_H - 8)
    tg.Font = Enum.Font.GothamBold
    tg.TextSize = 10
    tg.AutoButtonColor = false
    tg.Parent = row
    corner(tg, 5)
    addHover(tg)

    local function paint()
        tg.Text = enabled and "ON" or "OFF"
        setBase(tg, enabled and C.red or C.button)
        tg.TextColor3 = enabled and C.text or C.sub
        nm.TextColor3 = enabled and C.text or C.sub
    end
    paint()
    tg.MouseButton1Click:Connect(function()
        enabled = not enabled
        favoriteFruitFilter[name] = enabled and nil or false
        paint()
    end)
    favRows[name] = function(v)
        enabled = v
        favoriteFruitFilter[name] = v and nil or false
        paint()
    end
end

do  -- populate from SeedShop fruit names
    local names, seen = {}, {}
    local sv = ReplicatedStorage:FindFirstChild("StockValues")
    local ss = sv and sv:FindFirstChild("SeedShop")
    local items = ss and ss:FindFirstChild("Items")
    if items then
        for _, it in ipairs(items:GetChildren()) do
            if it:IsA("ValueBase") and not seen[it.Name] then
                seen[it.Name] = true; names[#names + 1] = it.Name
            end
        end
    end
    table.sort(names)
    if #names == 0 then
        fnote.Text = "no fruit list found"
    else
        for _, n in ipairs(names) do makeFavRow(n) end
    end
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
    for _, o in ipairs({sTitle, sSub}) do
        TweenService:Create(o, TweenInfo.new(0.3), {TextTransparency = 1}):Play()
    end
    TweenService:Create(splash, TweenInfo.new(0.3), {BackgroundTransparency = 1, Size = UDim2.fromOffset(280, 130)}):Play()
    task.wait(0.32)
    splash:Destroy()
    main.Visible = true
    TweenService:Create(main, TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
        {Size = PANEL_SIZE}):Play()
    task.wait(0.46)
    -- unclip so the left-side stock panel (child positioned outside main) can show when toggled
    main.ClipsDescendants = false
end)

print("[reiz] loaded.")
