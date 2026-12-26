----------------------------------------------------------------------
-- VoidGPS 2.0: a stub. The GPS moved into VoidMap (the VoidMap merge, 2026-12-21: "combining = one real addon").
-- This addon runs no GPS; it only keeps VoidGPS's saved data (VoidGPSDB) loadable. VoidMap lists it in OptionalDeps,
-- so it loads first and VoidMap takes that data over while VoidMap loads (VoidMap\Parts.lua), once per account.
-- VoidMap stands its copy down only for VoidGPS versions before 2.
----------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    local M = _G.VoidMap
    if not (M and M.PART_MOVED and M.PART_MOVED.gps) then
        print("|cff00c7ffVoidGPS|r: the GPS is part of |cff00c7ffVoidMap|r now (0.5 or newer). Install, update or turn on VoidMap to get it back; your data waits here until then.")
    elseif M.gpsHandedOver then
        C_Timer.After(8, function()
            print("|cff00c7ffVoidGPS|r: your GPS data (recent searches, errands, costs, rare log) is in |cff00c7ffVoidMap|r now. Search from the map's toolbar or /gps. You can remove VoidGPS.")
        end)
    end
end)
