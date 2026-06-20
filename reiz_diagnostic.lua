--==============================================================--
--  REIZ diagnostic  --  find a session-proof way to sell
--  Dumps the Packet module API + locates the in-game Sell button.
--==============================================================--

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players           = game:GetService("Players")
local LocalPlayer       = Players.LocalPlayer

local PacketFolder = ReplicatedStorage.SharedModules.Packet

print("================ PACKET MODULE ================")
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

print("================ SELL BUTTONS (PlayerGui) ================")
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

print("================ done ================")
