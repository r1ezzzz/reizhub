--==============================================================--
--  Packet Logger  --  prints the EXACT bytes the game sends on the
--  Packet RemoteEvent, so we can read the current-session opcodes.
--
--  HOW TO USE (do these one at a time, slowly):
--    1) run this script
--    2) FAVORITE one fruit that's in the BAG  (note the line it prints)
--    3) DRAG one bag fruit to the hotbar
--    4) SELL that fruit
--    5) (optional) stand on a dropped item and pick it up
--  Then paste ALL the [pkt] lines back.
--==============================================================--

local RS    = game:GetService("ReplicatedStorage")
local Event = RS.SharedModules.Packet.RemoteEvent

-- print one outgoing payload as hex + printable ascii
local function dump(payload)
    local s
    if typeof(payload) == "buffer" then s = buffer.tostring(payload)
    elseif type(payload) == "string" then s = payload
    else print("[pkt] (non-buffer arg: " .. typeof(payload) .. ")"); return end

    local hex, asc = {}, {}
    for i = 1, #s do
        local b = string.byte(s, i)
        hex[#hex + 1] = string.format("%02X", b)
        asc[#asc + 1] = (b >= 32 and b < 127) and string.char(b) or "."
    end
    print(("[pkt] len=%d | %s | %s"):format(#s, table.concat(hex, " "), table.concat(asc)))
end

-- install a hook on FireServer (works across the common executors)
local installed = false

-- preferred: hookmetamethod on __namecall
if not installed and typeof(hookmetamethod) == "function" then
    local ok = pcall(function()
        local old
        old = hookmetamethod(game, "__namecall", function(self, ...)
            if self == Event and getnamecallmethod() == "FireServer" then
                pcall(dump, (...))
            end
            return old(self, ...)
        end)
    end)
    installed = ok
end

-- fallback: raw metatable swap
if not installed and typeof(getrawmetatable) == "function" then
    local ok = pcall(function()
        local mt  = getrawmetatable(game)
        local old = mt.__namecall
        setreadonly(mt, false)
        mt.__namecall = newcclosure(function(self, ...)
            if self == Event and getnamecallmethod() == "FireServer" then
                pcall(dump, (...))
            end
            return old(self, ...)
        end)
        setreadonly(mt, true)
    end)
    installed = ok
end

-- last resort: hook the method directly
if not installed and typeof(hookfunction) == "function" then
    local ok = pcall(function()
        local old
        old = hookfunction(Event.FireServer, function(self, ...)
            if self == Event then pcall(dump, (...)) end
            return old(self, ...)
        end)
    end)
    installed = ok
end

if installed then
    print("[pkt] logger installed. Now: favorite a BAG fruit, drag one to the hotbar, sell it.")
    print("[pkt] paste every [pkt] line above back to me.")
else
    warn("[pkt] could not install a hook (executor lacks hookmetamethod/getrawmetatable/hookfunction)")
end
