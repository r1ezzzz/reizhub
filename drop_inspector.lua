--==============================================================--
--  Drop Inspector  --  finds dropped items (hold-E pickups) + their UUIDs
--  Run while at least one dropped item is on the ground, then paste the output.
--==============================================================--

local Players   = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local function looksUuid(v)
    return type(v) == "string"
        and v:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") ~= nil
end

--== PASS 1: every ProximityPrompt in the workspace (which are pickups?) ==--
print("================ PASS 1: ProximityPrompts ================")
local n = 0
for _, inst in ipairs(workspace:GetDescendants()) do
    if inst:IsA("ProximityPrompt") then
        n += 1
        if n <= 40 then
            local owner = inst.Parent
            local ownerName = owner and owner.Name or "?"
            print(("    Action='%s' Object='%s' Name='%s' | parent=%s (%s) Enabled=%s")
                :format(inst.ActionText, inst.ObjectText, inst.Name,
                    ownerName, owner and owner.ClassName or "?", tostring(inst.Enabled)))
        end
    end
end
print(("    (total ProximityPrompts: %d)"):format(n))

--== PASS 2: top-level workspace children that look like drop containers ==--
print("================ PASS 2: workspace folders/models ================")
for _, c in ipairs(workspace:GetChildren()) do
    local nm = c.Name:lower()
    local flag = (nm:find("drop") or nm:find("collect") or nm:find("loot") or nm:find("item")) and "   <== maybe drops" or ""
    print(("    %s (%s) [%d children]%s"):format(c.Name, c.ClassName, #c:GetChildren(), flag))
end

--== PASS 3: workspace instances whose NAME is a UUID (drops often name the model by uuid) ==--
print("================ PASS 3: UUID-named instances in workspace ================")
local hits = 0
for _, inst in ipairs(workspace:GetDescendants()) do
    if looksUuid(inst.Name) and hits < 30 then
        hits += 1
        print(("    %s (%s) under %s"):format(inst.Name, inst.ClassName,
            inst.Parent and inst.Parent:GetFullName() or "?"))
    end
end
print(("    (uuid-named hits: %d)"):format(hits))

--== PASS 4: UUID attributes on workspace instances ==--
print("================ PASS 4: UUID attributes in workspace ================")
local ah = 0
for _, inst in ipairs(workspace:GetDescendants()) do
    for k, v in pairs(inst:GetAttributes()) do
        if looksUuid(v) and ah < 30 then
            ah += 1
            print(("    %s | %s = %s"):format(inst:GetFullName(), k, v))
        end
    end
end
print(("    (uuid attribute hits: %d)"):format(ah))

--== PASS 5: deep dump of workspace.DroppedItems (the real drop container) ==--
print("================ PASS 5: workspace.DroppedItems deep dump ================")
local di = workspace:FindFirstChild("DroppedItems")
if di then
    local shown = 0
    for _, drop in ipairs(di:GetChildren()) do
        shown += 1
        if shown > 4 then break end
        print(("=== drop: %s (%s)"):format(drop.Name, drop.ClassName))
        print(("    uuid-in-name: %s"):format(tostring(drop.Name:match(
            "%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x"))))
        for k, v in pairs(drop:GetAttributes()) do
            print(("    attr  %s = %s%s"):format(k, tostring(v), looksUuid(v) and "   <== UUID" or ""))
        end
        for _, d in ipairs(drop:GetDescendants()) do
            if d:IsA("ProximityPrompt") then
                print(("    PROMPT  Action='%s' Object='%s' Hold=%s MaxDist=%s Enabled=%s")
                    :format(d.ActionText, d.ObjectText, tostring(d.HoldDuration),
                        tostring(d.MaxActivationDistance), tostring(d.Enabled)))
            elseif d:IsA("ValueBase") then
                print(("    val   %s '%s' = %s%s"):format(d.ClassName, d.Name, tostring(d.Value),
                    looksUuid(d.Value) and "   <== UUID" or ""))
            end
            for k, v in pairs(d:GetAttributes()) do
                if looksUuid(v) then print(("    child-attr  %s.%s = %s   <== UUID"):format(d.Name, k, v)) end
            end
        end
    end
    print(("    (DroppedItems children: %d)"):format(#di:GetChildren()))
else
    warn("    workspace.DroppedItems not found")
end

print("================ done — paste everything above ================")
