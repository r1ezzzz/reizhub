--==============================================================--
--  Fruit Inspector  --  finds where harvestable fruit UUIDs live
--  Run with grown/unharvested fruits on your plot, paste the output.
--==============================================================--

local TARGET_NAMES = { "Carrot", "Strawberry" }  -- harvestable fruit names
local MAX_FRUIT_DUMP = 6                          -- how many fruit instances to detail
local MAX_UUID_HITS  = 40                         -- cap for the global UUID sweep

local function looksUuid(v)
    return type(v) == "string"
        and v:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") ~= nil
end

local function nameHit(name)
    for _, n in ipairs(TARGET_NAMES) do
        if name == n or string.find(name, n, 1, true) then return true end
    end
    return false
end

--== PASS 1: detail each fruit-named instance (attributes + child values) ==--
print("======== PASS 1: fruit instances ========")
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
    warn("No Carrot/Strawberry Model/BasePart found in workspace.")
    warn("Tell me what the fruit/plant is actually named where it grows, and I'll retarget.")
end

--== PASS 2: sweep ALL of workspace for any UUID-valued attribute ==--
print("======== PASS 2: every UUID attribute in workspace ========")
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
