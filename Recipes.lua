----------------------------------------------------------------------
-- Recipes.lua — what vendors sell and where (Places.lua: VoidDB's vendor
-- lists, item data from Blizzard's Forever API; holiday vendors left out).
--
--   VoidGPS.Goods:All(kind)      -> { entry, ... } vendors your faction can use, nearest first;
--                                   kind nil = everything, or one of:
--                                   r recipe, p pet, g gear, t trade goods / reagent, c consumable, o other
--   VoidGPS.Goods:Get(item)      -> that entry, or nil
--   VoidGPS.Goods:Go(item)       -> route to the nearest vendor of it: ok, vendor, map, yards
--   VoidGPS.Goods:GoVendor(v, label)
--   VoidGPS.Recipes              -> the same for recipes only (VoidProf 1.2.0 uses it)
--
-- entry = { item, name, kind, line, skill, buy, qty, limited, gold, vendors = { { name, map, x, y,
-- limited, yards, cost, rep }, ... } }. cost = nil when it's bought with gold, else Costs:Offer's
-- table (Merchant's Favor / another currency); rep = reputation the offer needs ("Friendly"),
-- gold or not; gold = some vendor sells it for gold. line = the profession's skill line (171 Alchemy, 164
-- Blacksmithing, 185 Cooking, 333 Enchanting, 202 Engineering, 129 First Aid, 356 Fishing,
-- 165 Leatherworking, 197 Tailoring); skill = skill needed to learn it; buy = vendor price
-- in copper for qty of it; limited = some vendor has it in limited stock.
----------------------------------------------------------------------
local _, ns = ...
local G, Geo = ns.G, ns.Geo

local byItem   -- item -> entry (built once, for your faction)

-- Built into a local table and only published when complete (the user, 2026-11-17: "probably why a lot of
-- things fail in voidgps, some stuff doesnt work even though i know they exist"): an error part-way used
-- to leave byItem half-built for the whole session, and every caller's pcall hid it. Each item a vendor
-- was SEEN selling is merged on its own, so one odd item can't cut the rest short.
-- An NPC that walks a route (ns.WALKS, NorgannonDB's waypoints): the box it covers, 0..1, or nil. Felika sells
-- Weak Flux but walks the Valley of Strength, so her one pin was usually empty (the user, 2026-11-28, "multiple
-- times i have had to search for this person"); vendors that stand still are preferred and walkers say so.
local walkByName
local function walkBox(w) return w and { x1 = w[1] / 10000, y1 = w[2] / 10000, x2 = w[3] / 10000, y2 = w[4] / 10000 } or nil end
local function walkOf(idx) return walkBox(ns.WALKS and ns.WALKS[idx]) end
local function walkOfName(name, map)
    if not walkByName then
        walkByName = {}
        for idx, w in pairs(ns.WALKS or {}) do
            local npc = ns.NPCS and ns.NPCS[idx]
            if npc then walkByName[npc[1] .. "@" .. npc[3]] = w end
        end
    end
    return walkBox(walkByName[(name or "") .. "@" .. tostring(map)])
end
G.WalkOf = walkOfName   -- (name, uiMapID) -> box or nil, for other modules' labels

local function build()
    local byItem = {}
    local fac = G:FactionLetter()
    local goods = ns.GOODS or {}
    for idx, list in pairs(ns.SELLS or {}) do
        local npc = ns.NPCS and ns.NPCS[idx]
        if npc and (fac == "" or npc[6]:find(fac, 1, true)) then
            local vx, vy = npc[4] / 10000, npc[5] / 10000
            local cont, wx, wy = Geo.ToWorld(npc[3], vx, vy)   -- once per vendor
            for tok in list:gmatch("[^,]+") do
                local item = tonumber(tok:match("^%d+"))
                local lim = tok:sub(-1) == "*"
                local info = item and goods[item]
                if info then
                    local e = byItem[item]
                    if not e then
                        e = { item = item, name = info[1], kind = info[2], line = info[3], skill = info[4],
                              buy = info[5], qty = info[6] or 1, limited = false, vendors = {} }
                        byItem[item] = e
                    end
                    -- what this vendor wants for it besides gold (Costs.lua): Merchant's Favor + reputation, or a currency
                    -- v.cost only when it's paid with something else; v.rep = reputation it needs either way
                    local c = ns.Costs and ns.Costs:Offer(npc[1], npc[3], item, info[2])
                    local cost = c and c.pay and c or nil
                    e.vendors[#e.vendors + 1] = { name = npc[1], map = npc[3], x = vx, y = vy, limited = lim,
                        cont = cont, wx = wx, wy = wy, cost = cost, rep = c and c.rep, note = c and c.note, walks = walkOf(idx) }
                    if lim then e.limited = true end
                    if not cost then e.gold = true end   -- at least one vendor sells it for gold
                end
            end
        end
    end
    -- What you've SEEN vendors sell (Costs.lua, VoidGPSDB.stock) wins over VoidDB: a
    -- vendor you opened that doesn't stock an item drops off that item; a vendor that does is
    -- added (or moved to where you stood), marked verified. (Wrong vial vendor, 2026-11-09.)
    local stock = VoidGPSDB and VoidGPSDB.stock
    if stock then
        local byName = {}
        for _, s in pairs(stock) do
            if s.name and (fac == "" or not s.fac or s.fac == fac) then byName[s.name] = s end
        end
        for _, e in pairs(byItem) do
            for i = #e.vendors, 1, -1 do
                local v = e.vendors[i]
                local s = byName[v.name]
                if s and s.map == v.map and not s.items[e.item] then table.remove(e.vendors, i) end
            end
        end
        for _, s in pairs(byName) do
            local cont, wx, wy = Geo.ToWorld(s.map, s.x, s.y)
            for item, it in pairs(s.items) do pcall(function()
                local e = byItem[item]
                if not e then
                    local name = C_Item.GetItemNameByID and C_Item.GetItemNameByID(item)
                    local classID = select(6, C_Item.GetItemInfoInstant(item))
                    local kind = (classID == 9 and "r") or (classID == 7 and "t") or (classID == 0 and "c")
                        or ((classID == 2 or classID == 4) and "g") or "o"
                    e = { item = item, name = name or ("item " .. item), kind = kind, buy = it.buy or 0,
                          qty = it.qty or 1, limited = false, vendors = {} }
                    byItem[item] = e
                end
                local have
                for _, v in ipairs(e.vendors) do
                    if v.name == s.name then have = v end
                end
                if have then
                    have.verified = true
                    have.map, have.x, have.y, have.cont, have.wx, have.wy = s.map, s.x, s.y, cont, wx, wy
                else
                    -- what it costs there besides gold, as for listed vendors (Sol review)
                    local c = ns.Costs and ns.Costs:Offer(s.name, s.map, item, e.kind)
                    local cost = c and c.pay and c or nil
                    e.vendors[#e.vendors + 1] = { name = s.name, map = s.map, x = s.x, y = s.y, cont = cont,
                        wx = wx, wy = wy, limited = it.limited or false, verified = true, cost = cost, rep = c and c.rep, note = c and c.note,
                        walks = walkOfName(s.name, s.map) }
                    if not cost and it.buy then e.gold = true end
                end
            end) end
        end
    end
    return byItem
end

-- a vendor scan learned a cost (Costs.lua): build again on next use
function ns.GoodsDirty() byItem = nil end

-- the index, built if needed: true when it's there. A failed build is reported like any Lua error and
-- tried again on the next use, never kept half-done.
local function ensure()
    if byItem then return true end
    local ok, t = pcall(build)
    if ok then byItem = t; return true end
    if geterrorhandler then geterrorhandler()(t) end
    return false
end

-- a zone you're too low for (Zephras Isle at 31) goes last among far vendors (2026-11-10: the only
-- other-continent Mining Pick vendors were Brill and Zephras Isle; the name decided)
local levelCache = {}
local function tooHigh(map)
    local lvl = UnitLevel("player") or 0
    local c = levelCache[map]
    if c == nil then
        local ok, minL = pcall(C_Map.GetMapLevels, map)
        c = (ok and type(minL) == "number") and minL or 0
        levelCache[map] = c
    end
    return c > lvl + 5
end

local function sortVendors(e, cont, px, py)
    -- learned from a shop before the game had the item's name: ask again ("item 262801" = Barkskin Satchel)
    if e.name == "item " .. e.item then
        e.name = C_Item.GetItemNameByID(e.item) or e.name
        if e.name == "item " .. e.item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(e.item) end
    end
    for _, v in ipairs(e.vendors) do
        v.yards = (cont and v.cont == cont) and Geo.Dist(px, py, v.wx, v.wy) or nil
    end
    table.sort(e.vendors, function(a, b)
        if (a.yards ~= nil) ~= (b.yards ~= nil) then return a.yards ~= nil end
        if not a.yards then
            local ha, hb = tooHigh(a.map), tooHigh(b.map)
            if ha ~= hb then return hb end
        end
        -- a vendor who stands still always comes before one who walks a route: the walker is only the backup, when
        -- no static vendor sells it (the user, 2026-11-29: "select static vendors with a backup of roaming"; Felika
        -- sells Weak Flux but walks the Valley of Strength, so her pin was usually empty)
        if (a.walks and true or false) ~= (b.walks and true or false) then return not a.walks end
        -- a vendor you have seen selling it (verified) wins over a listed one up to 150 yards nearer
        if a.yards and b.yards then
            local da = a.yards - (a.verified and 150 or 0)
            local db = b.yards - (b.verified and 150 or 0)
            if da ~= db then return da < db end
        end
        return a.name < b.name
    end)
end

local function make(onlyKind)
    local R = {}
    function R:All(kind)
        kind = onlyKind or kind
        if not ensure() then return {} end
        local cont, px, py = Geo.Player()
        local out = {}
        for _, e in pairs(byItem) do
            if not kind or e.kind == kind then
                sortVendors(e, cont, px, py)
                out[#out + 1] = e
            end
        end
        table.sort(out, function(a, b) return a.name < b.name end)
        return out
    end
    function R:Get(item)
        if not ensure() then return nil end
        local e = byItem[item]
        if not e or (onlyKind and e.kind ~= onlyKind) then return nil end
        local cont, px, py = Geo.Player()
        sortVendors(e, cont, px, py)
        return e
    end
    -- route to one given vendor (an entry of e.vendors)
    function R:GoVendor(v, label)
        if not (v and v.map) then return false end
        -- a walker: say so and where its route runs (the pin is just one point of it)
        local w = v.walks or walkOfName(v.name, v.map)
        local sub = label and ("Sells " .. label) or "Vendor"
        if w then
            sub = sub .. (" · walks around %.0f-%.0f, %.0f-%.0f"):format(w.x1 * 100, w.x2 * 100, w.y1 * 100, w.y2 * 100)
            print(("|cff00c7ffVoidGPS|r: %s walks a route (about %.0f-%.0f, %.0f-%.0f on the map), so may not be at the pin: look along the route.")
                :format(v.name, w.x1 * 100, w.x2 * 100, w.y1 * 100, w.y2 * 100))
        end
        ns.Guide:Start({ name = v.name, sub = sub, map = v.map, x = v.x, y = v.y })
        return true
    end
    -- the nearest vendor that sells it for plain gold; only if none does, the nearest one at all
    -- (a recipe route led to a Merchant's Favor vendor, 2026-11-07)
    function R:Go(item)
        local e = self:Get(item)
        if not e then return false end
        local v
        for _, x in ipairs(e.vendors) do if not x.cost then v = x; break end end
        v = v or e.vendors[1]
        if not v then return false end
        self:GoVendor(v, e.name)
        return true, v.name, v.map, v.yards
    end
    return R
end

ns.Goods = make(nil)
G.Goods = ns.Goods
ns.Recipes = make("r")
G.Recipes = ns.Recipes

-- VoidGPS.Trainers:For(spellID) -> the trainers that teach a profession recipe (Places.lua ns.TRAINS,
-- from CMaNGOS classic-db), your faction's, nearest first: { { name, title, map, x, y (0..1), req
-- (skill needed), cost (copper), yards }, ... }. nil = no trainer teaches it (a book, a drop or a
-- quest); an empty list = only the other faction's trainers do. (The user, 2026-11-15: Heavy
-- Mageweave Bandage is only taught by the two Trauma Surgeons, not by First Aid trainers.)
-- VoidGPS.Trainers:Go(t) -> route to one of them
ns.Trainers = {}
function ns.Trainers:For(spell)
    local s = ns.TRAINS and spell and ns.TRAINS[spell]
    if not s then return nil end
    local fac = G:FactionLetter()
    local cont, px, py = Geo.Player()
    local out = {}
    for row, req, cost in s:gmatch("(%d+):(%d+):(%d+)") do
        local npc = ns.NPCS and ns.NPCS[tonumber(row)]
        if npc and (fac == "" or npc[6]:find(fac, 1, true)) then
            local vx, vy = npc[4] / 10000, npc[5] / 10000
            local c, wx, wy = Geo.ToWorld(npc[3], vx, vy)
            out[#out + 1] = { name = npc[1], title = npc[2], map = npc[3], x = vx, y = vy, req = tonumber(req),
                cost = tonumber(cost), yards = (cont and c == cont and wx) and Geo.Dist(px, py, wx, wy) or nil }
        end
    end
    table.sort(out, function(a, b)
        if (a.yards ~= nil) ~= (b.yards ~= nil) then return a.yards ~= nil end
        if a.yards and b.yards and a.yards ~= b.yards then return a.yards < b.yards end
        if not a.yards then
            local ha, hb = tooHigh(a.map), tooHigh(b.map)
            if ha ~= hb then return hb end
        end
        return a.name < b.name
    end)
    return out
end
-- a profession rank by name ("Journeyman Skinning", "Artisan Tailoring"): the trainers of it
-- When CMaNGOS (Classic) has no trainer of it for your faction, the trainers whose title says the rank
-- (WoW Forever moved Artisan Enchanting from Annora inside Uldaman to Hgarth / Kitta Firewind,
-- "Artisan Enchanter"; found by the skill-cap test 2026-11-15).
local NOUN = { Alchemy = "Alchemist", Blacksmithing = "Blacksmith", Enchanting = "Enchanter", Engineering = "Engineer",
    Herbalism = "Herbalis", Leatherworking = "Leatherworker", Mining = "Min", Skinning = "Skinn", Tailoring = "Tailor",
    Cooking = "Cook", Fishing = "Fish", ["First Aid"] = "First Aid" }
function ns.Trainers:ForRank(name)
    local spell = ns.TRAINRANK and name and ns.TRAINRANK[name]
    local list = spell and self:For(spell) or nil
    if list and #list > 0 then return list end
    local rank, prof = (name or ""):match("^(%a+) (.+)$")
    local noun = prof and NOUN[prof]
    if not noun then return list end
    local fac = G:FactionLetter()
    local cont, px, py = Geo.Player()
    local out = {}
    for _, npc in ipairs(ns.NPCS or {}) do
        if npc[7] == 1 and npc[2]:find(rank, 1, true) and npc[2]:find(noun, 1, true)
            and (fac == "" or npc[6]:find(fac, 1, true)) then
            local vx, vy = npc[4] / 10000, npc[5] / 10000
            local c, wx, wy = Geo.ToWorld(npc[3], vx, vy)
            out[#out + 1] = { name = npc[1], title = npc[2], map = npc[3], x = vx, y = vy,
                yards = (cont and c == cont and wx) and Geo.Dist(px, py, wx, wy) or nil }
        end
    end
    table.sort(out, function(a, b)
        if (a.yards ~= nil) ~= (b.yards ~= nil) then return a.yards ~= nil end
        if a.yards and b.yards and a.yards ~= b.yards then return a.yards < b.yards end
        return a.name < b.name
    end)
    return out
end
function ns.Trainers:Go(t)
    if not (t and t.map) then return false end
    ns.Guide:Start({ name = t.name, sub = t.title ~= "" and t.title or "Trainer", map = t.map, x = t.x, y = t.y })
    return true
end
G.Trainers = ns.Trainers

-- VoidGPS.Skin (Skin.lua, tools/cmd/vgps-skin): the normal hostile mobs you can skin.
--   :For(minL, maxL) -> { { mob, map, minL, maxL, n (spawns there), x, y (0..1), yards }, ... } whose
--                       levels overlap minL..maxL, nearest first (same continent), then most spawns
--   :Go(e)           -> route to one of them
-- VoidProf's Skinning guide uses it (the user, 2026-11-15: "do the skinning guide").
ns.Skin = {}
function ns.Skin:For(minL, maxL)
    local cont, px, py = Geo.Player()
    local out = {}
    for map, list in pairs(ns.SKIN or {}) do
        for _, m in ipairs(list) do
            if m[3] >= minL and m[2] <= maxL then
                local c, wx, wy = Geo.ToWorld(map, m[5], m[6])
                out[#out + 1] = { mob = m[1], map = map, minL = m[2], maxL = m[3], n = m[4], x = m[5], y = m[6],
                    yards = (cont and c == cont and wx) and Geo.Dist(px, py, wx, wy) or nil }
            end
        end
    end
    table.sort(out, function(a, b)
        if (a.yards ~= nil) ~= (b.yards ~= nil) then return a.yards ~= nil end
        if a.yards and b.yards and a.yards ~= b.yards then return a.yards < b.yards end
        if a.n ~= b.n then return a.n > b.n end
        return a.mob < b.mob
    end)
    return out
end
function ns.Skin:Go(e)
    if not (e and e.map) then return false end
    ns.Guide:Start({ name = e.mob, sub = ("Skin: level %d-%d"):format(e.minL, e.maxL), map = e.map, x = e.x, y = e.y })
    return true
end
G.Skin = ns.Skin

-- VoidGPS.Drops:Get(item) ->{ { mob, uiMap, minLevel, maxLevel, drop %, x, y, spawns }, ... } or nil:
-- the normal mobs that drop a crafting material (Drops.lua, from VoidDB). VoidProf's leveling
-- plan prices "farm it yourself" from it.
ns.Drops = {}
function ns.Drops:Get(item) return ns.DROPS and ns.DROPS[item] end
G.Drops = ns.Drops
