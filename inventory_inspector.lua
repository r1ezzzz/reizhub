--==============================================================--
--  Inventory Inspector  --  finds where the "Fruits" bag stores its UUIDs
--  Run with fruits sitting in your inventory (the top "5/100 Fruits" panel,
--  NOT just the bottom hotbar), then paste the WHOLE output back.
--==============================================================--

local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local LocalPlayer       = Players.LocalPlayer

local function looksUuid(v)
    return type(v) == "string"
        and v:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") ~= nil
end

-- dump every attribute / child ValueBase of an instance, flagging UUIDs
local function dumpInst(inst, indent)
    indent = indent or "    "
    for k, v in pairs(inst:GetAttributes()) do
        print(("%sattr  %s = %s%s"):format(indent, k, tostring(v), looksUuid(v) and "   <== UUID" or ""))
    end
    for _, c in ipairs(inst:GetChildren()) do
        if c:IsA("ValueBase") then
            print(("%sval   %s '%s' = %s%s"):format(
                indent, c.ClassName, c.Name, tostring(c.Value), looksUuid(c.Value) and "   <== UUID" or ""))
        end
    end
end

--== PASS 1: LocalPlayer top-level layout (find inventory folders) ==--
print("================ PASS 1: LocalPlayer children ================")
for _, c in ipairs(LocalPlayer:GetChildren()) do
    local extra = ""
    if c:IsA("Folder") or c:IsA("Configuration") or c.Name:lower():find("inv")
       or c.Name:lower():find("fruit") or c.Name:lower():find("data") then
        extra = "   <== inspect this"
    end
    print(("    %s (%s)%s"):format(c.Name, c.ClassName, extra))
end

--== PASS 2: every Tool anywhere under LocalPlayer (where do bag fruits live?) ==--
print("================ PASS 2: Tools under LocalPlayer ================")
local toolCount = 0
for _, c in ipairs(LocalPlayer:GetDescendants()) do
    if c:IsA("Tool") then
        toolCount += 1
        if toolCount <= 30 then
            local uuid = nil
            for k, v in pairs(c:GetAttributes()) do if looksUuid(v) then uuid = v break end end
            print(("    %s  | name='%s' uuid=%s"):format(c:GetFullName(), c.Name, tostring(uuid)))
        end
    end
end
print(("    (total Tools under LocalPlayer: %d)"):format(toolCount))

--== PASS 3: any UUID-valued attribute anywhere under LocalPlayer ==--
print("================ PASS 3: UUID attributes under LocalPlayer ================")
local hits = 0
for _, inst in ipairs(LocalPlayer:GetDescendants()) do
    for k, v in pairs(inst:GetAttributes()) do
        if looksUuid(v) and hits < 50 then
            hits += 1
            print(("    %s | %s = %s"):format(inst:GetFullName(), k, v))
        end
    end
end
print(("    (uuid attribute hits: %d)"):format(hits))

--== PASS 4: ReplicatedStorage player-data folders (server-replicated inventory) ==--
print("================ PASS 4: ReplicatedStorage data-ish folders ================")
for _, c in ipairs(ReplicatedStorage:GetChildren()) do
    local n = c.Name:lower()
    if n:find("data") or n:find("inv") or n:find("player") or n:find("save") or n:find("fruit") then
        print(("    %s (%s)"):format(c:GetFullName(), c.ClassName))
        for _, d in ipairs(c:GetChildren()) do
            print(("        - %s (%s)"):format(d.Name, d.ClassName))
        end
    end
end

--== PASS 5: PlayerGui inventory frames that carry a UUID (maps a visible slot -> uuid) ==--
print("================ PASS 5: PlayerGui elements with a UUID ================")
local pg = LocalPlayer:FindFirstChild("PlayerGui")
local guiHits = 0
if pg then
    for _, inst in ipairs(pg:GetDescendants()) do
        for k, v in pairs(inst:GetAttributes()) do
            if looksUuid(v) and guiHits < 40 then
                guiHits += 1
                -- try to find a nearby weight/name label for context
                local label = ""
                for _, d in ipairs(inst:GetDescendants()) do
                    if d:IsA("TextLabel") and d.Text ~= "" then label = label .. " | " .. d.Text end
                end
                print(("    %s | %s = %s%s"):format(inst:GetFullName(), k, v, label))
            end
        end
    end
end
print(("    (PlayerGui uuid hits: %d)"):format(guiHits))

print("================ done — paste everything above ================")
