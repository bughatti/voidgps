----------------------------------------------------------------------
-- Search.lua — type a name, a service, a zone, coordinates or a group member.
--
--   "wulan", "trigore"         an NPC or a rare by name
--   "cooking trainer", "bank"  a service: the nearest ones first
--   "flight", "mailbox"        flight masters, mailboxes, anvils, forges
--   "desolace", "orgrimmar"    a zone or city
--   "18 slot bag", "14+ slot"  bags by size: quests that give one, vendors that sell one
--   "ony", "hyjal", "raid"     a raid's entrance (WoW Forever)
--   "26 69", "desolace 26 69"  coordinates (on the map you're on / that zone)
--   a party member's name      live route to them
--   a friend's name            their zone (the game tells addons no more)
-- A click opens a card: what it is, where it comes from, and a Route button (S:ShowCard). Right-click = go at once.
-- Empty box: your recent places. Up / Down / Enter / Esc work.
--
-- The box sits in VoidMap's toolbar when VoidMap is installed; otherwise (or
-- when the map is closed) /gps, the key binding or the Void hub icon opens a
-- small search window.
----------------------------------------------------------------------
local _, ns = ...
local G = ns.G
local Geo = ns.Geo
local S = {}
ns.Search = S
G.SearchModule = S   -- (for /run timing checks: debugprofilestop around VoidGPS.SearchModule:Find(q))

local A = { 0, 0.78, 1 }
local FONT = "Fonts\\FRIZQT__.TTF"
local MAX = 8

local FLIGHT = { "wind rider master", "gryphon master", "hippogryph master", "bat handler", "flight master" }
local SYN = {
    flight = FLIGHT, fp = FLIGHT, ["flight master"] = FLIGHT, ["flight path"] = FLIGHT, flightmaster = FLIGHT,
    bank = { "banker" }, banker = { "banker" },
    inn = { "innkeeper" }, innkeeper = { "innkeeper" }, hearth = { "innkeeper" },
    mail = { "mailbox" }, mailbox = { "mailbox" },
    zeppelin = { "zeppelin master" }, zep = { "zeppelin master" },
    stable = { "stable master" },
    anvil = { "anvil" }, forge = { "forge" },
    food = { "food & drink", "innkeeper" }, drink = { "food & drink", "innkeeper" },
    rare = { "rare" },
    herb = { "herb" }, herbs = { "herb" }, herbalism = { "herb" },
    ore = { "ore" }, mining = { "ore" }, vein = { "ore" },
}

-- what people call a vendor item -> its real name (the user, 2026-11-10: "mining pick or pick axe
-- doesnt show anything")
local ITEM_ALIAS = {
    ["pick axe"] = "mining pick", pickaxe = "mining pick", ["pick-axe"] = "mining pick", pick = "mining pick",
    ["fishing rod"] = "fishing pole", rod = "fishing pole", pole = "fishing pole",
    flint = "flint and tinder", tinder = "flint and tinder", ["flint & tinder"] = "flint and tinder",
    ["skinning knife"] = "skinning knife", knife = "skinning knife",
    hammer = "blacksmith hammer", ["smith hammer"] = "blacksmith hammer",
    vial = "empty vial", vials = "empty vial", thread = "coarse thread",
}

----------------------------------------------------------------------
-- Index
----------------------------------------------------------------------
local index
local goods   -- vendor items your faction can buy: { item, name, lname } (Recipes.lua's Goods)
local quests  -- quest names (VoidQuest's data): searched from 3 letters on, so short queries stay fast
local zoneMaps = {}   -- Azeroth's zone maps (buildIndex): where the game's raid entrance pins are read

----------------------------------------------------------------------
-- Raids (WoW Forever): the way to a raid's entrance (the portal). The ones open on WoW Forever since
-- 2026-12-09; Molten Core isn't open yet (its line is ready below: take the "--" off when it opens).
-- Where an entrance is, first found wins:
--   1. the game's own entrance pins (C_EncounterJournal.GetDungeonEntrancesForMap on the zone maps)
--   2. at = shipped spots { uiMap, x, y }: VoidDB's instance list (credits: NOTICE.txt), the same data as
--      VoidMap's dungeon entrances (tools/cmd/vdungeon-entrances)
--   3. VoidMap's dungeon guide (VoidDungeon:EntranceOf, by the names in guide): entrances it learned from
--      players walking in
-- None of them: the raid is still listed and says its entrance isn't known yet (never a made-up spot).
-- also = other things people type (lower case).
----------------------------------------------------------------------
local FOREVER = (select(4, GetBuildInfo()) or 0) < 100000
local RAIDS = {
    -- Dustwallow Marsh 52.6, 76.8 (VoidDB instances["onyxias-lair"].entrance = { area 15, 52.6, 76.8 })
    { name = "Onyxia's Lair", also = { "ony", "onyxia", "onyxias lair", "onyxia lair" }, guide = { "Onyxia's Lair" },
      at = { { 1445, 0.5260, 0.7680 } } },
    -- no entrance in any data we have (VoidDB lists "Mount Hyjal" / "Barrow Deeps" with no spot; the game tables
    -- we have are from before they opened): the game's pins or VoidMap's walk-ins only
    { name = "Hyjal Summit", also = { "hyjal", "hyjal raid" }, guide = { "Hyjal Summit", "Mount Hyjal" } },
    { name = "Barrow Deeps", also = { "barrow", "the barrow deeps", "barrow raid" }, guide = { "Barrow Deeps" } },
    -- not open yet (VoidDB: Searing Gorge and Burning Steppes):
    -- { name = "Molten Core", also = { "mc", "the molten core" }, guide = { "The Molten Core" },
    --   at = { { 1427, 0.3480, 0.8530 }, { 1428, 0.2940, 0.3830 } } },
}
S.RAIDS = RAIDS   -- (tools/cmd/vgps-search-test)

local function buildIndex()
    index = {}
    goods = {}
    quests = {}
    if ns.Goods then
        for _, e in ipairs(ns.Goods:All() or {}) do
            if e.name and #e.vendors > 0 then goods[#goods + 1] = { item = e.item, name = e.name, lname = e.name:lower(), lsub = "" } end
        end
    end
    local fac = G:FactionLetter()
    for _, n in ipairs(ns.NPCS or {}) do
        local f = n[6]
        if f == "R" or (fac ~= "" and f:find(fac, 1, true)) then
            local rare = f == "R"
            index[#index + 1] = {
                kind = rare and "rare" or "npc", name = n[1], sub = rare and ((n[2] ~= "" and (n[2] .. " · ") or "") .. "Rare") or n[2],
                map = n[3], x = n[4] / 10000, y = n[5] / 10000, npc = true,
                lname = n[1]:lower(), lsub = rare and "rare" or n[2]:lower(),
            }
        end
    end
    -- vendors you've opened that the list doesn't have (Costs.lua: Dala Fairmaw's bag was found, she wasn't)
    local known = {}
    for _, n in ipairs(ns.NPCS or {}) do known[n[1]] = true end
    for _, s in pairs(VoidGPSDB and VoidGPSDB.stock or {}) do
        if type(s) == "table" and s.name and s.map and s.x and s.y and not known[s.name] and (fac == "" or not s.fac or s.fac == fac) then
            known[s.name] = true
            index[#index + 1] = { kind = "npc", name = s.name, sub = "Vendor", map = s.map, x = s.x, y = s.y, npc = true,
                lname = s.name:lower(), lsub = "vendor" }
        end
    end
    for _, o in ipairs(ns.OBJECTS or {}) do
        index[#index + 1] = { kind = "obj", name = o[1], sub = "", map = o[2], x = o[3] / 10000, y = o[4] / 10000,
            lname = o[1]:lower(), lsub = o[1]:lower() }
    end
    -- herbs and ore (Nodes.lua): one entry per name, routed to the nearest spot
    for name, d in pairs(ns.NODES or {}) do
        local k = ns.Nodes and ns.Nodes.KIND[d[1]] or "Node"
        index[#index + 1] = { kind = "node", name = name, sub = k .. " · nearest spot",
            lname = name:lower(), lsub = k:lower() }
    end
    -- quest rewards (Rewards.lua, WoW Forever): an item routes to the giver of the quest that gives
    -- it (the user, 2026-11-13: "Sword of Omen is a sword from sm and i cant find it")
    for _, r in ipairs(ns.QREWARDS or {}) do
        local side = r[6]
        if side == "" or fac == "" or side == fac then
            local sub = "Quest reward · " .. r[3] .. (r[5] > 0 and (" (" .. r[5] .. "+)") or "")
                .. (r[11] == 1 and " · pick one" or "") .. " · from " .. r[7]
            index[#index + 1] = { kind = "reward", name = r[1], sub = sub, map = r[8], x = r[9] / 10000, y = r[10] / 10000,
                npc = true, item = r[2], giver = r[7], quest = r[3], rqid = r[4], lname = r[1]:lower(), lsub = "quest reward" }
        end
    end
    -- what dungeon and raid bosses drop (VoidMap's dungeon guide): greens and better, and recipes. The user, 2026-12-19:
    -- someone names a sword you've never heard of: look it up, see who drops it
    local vd = rawget(_G, "VoidDungeon")
    -- raids WoW Forever hasn't opened yet: still worth looking up, but say so (VoidQuest's QuestBook has the same list)
    local CLOSED = (select(4, GetBuildInfo()) or 0) < 100000 and { ["Molten Core"] = true, ["Blackwing Lair"] = true, ["Zul'Gurub"] = true,
        ["Ahn'Qiraj"] = true, ["Ruins of Ahn'Qiraj"] = true, ["Temple of Ahn'Qiraj"] = true, ["Naxxramas"] = true } or {}
    local function closed(b) return CLOSED[((b.dungeon or ""):gsub("^The ", ""))] and true or false end
    if vd and vd.DropIndex and vd.LootInfo then
        local got, drops = pcall(vd.DropIndex, vd)
        for item, list in pairs(got and type(drops) == "table" and drops or {}) do
            local ok, name, q = pcall(vd.LootInfo, vd, item)
            if ok and type(name) == "string" and #list > 0 and ((q or 0) >= 2 or select(6, C_Item.GetItemInfoInstant(item)) == 9) then
                local best = list[1]
                for _, b in ipairs(list) do   -- the best chance, a place you can go to first
                    if closed(best) and not closed(b) or (closed(best) == closed(b) and (b.pct or 0) > (best.pct or 0)) then best = b end
                end
                local at = best.at and best.at[1]
                index[#index + 1] = { kind = "drop", name = name, item = item, map = at and at[1], x = at and at[2], y = at and at[3],
                    sub = "Drops from " .. best.boss .. " · " .. best.dungeon .. (closed(best) and " (raid not open yet)" or "") .. (#list > 1 and (" (+%d more)"):format(#list - 1) or ""),
                    lname = name:lower(), lsub = "boss drop" }
            end
        end
    end
    -- quests by name (WoW Forever, with VoidQuest's data). Where it sends you depends on where you are
    -- with the quest (the user, 2026-11-18: "if i dont have a quest and i look it up, it make sense to send
    -- me to the quest giver, not where the quest is"): questTarget() below, worked out when you search.
    local vq = rawget(_G, "VoidQuest")
    if vq and vq.ForeverQuests then
        local side = vq.ForeverFaction or {}
        for qid, r in pairs(vq.ForeverQuests) do
            local title = type(r) == "table" and r[1]
            local f = side[qid]
            if type(title) == "string" and title ~= "" and f ~= "X" and (not f or fac == "" or f == fac) then
                quests[#quests + 1] = { kind = "quest", qid = qid, name = title, sub = "Quest",
                    lname = title:lower(), lsub = "quest" }
            end
        end
        -- One name, several quests (the user, 2026-11-19: "i am on the second part of Broken Alliances and
        -- voidgps doesnt seem to be able to find it, its only looking for the first part ... there are lots of
        -- quests like this": 838 Forever titles are shared). Each part is its own result, numbered when the
        -- chain proves the order (VoidQuest's ForeverRules: a part's earlier quests, py), and ranked by where
        -- you are with it (Find: in your log first, done last).
        local byName = {}
        for _, e in ipairs(quests) do
            byName[e.lname] = byName[e.lname] or {}
            table.insert(byName[e.lname], e)
        end
        local rules = vq.ForeverRules or {}
        for _, group in pairs(byName) do
            if #group > 1 then
                local inGroup = {}
                for _, e in ipairs(group) do inGroup[e.qid] = true; e.shared = true end
                -- how many same-named quests come before this one in its chain (walks earlier quests)
                -- (Sol 2026-11-20: a visit-once `seen` cut a branch short -- Q4 needing Q2 and Q3 counted 2, not 3;
                -- now the loop guard covers only the path being walked, and each answer is kept)
                local memo, onPath = {}, {}
                local function depth(q)
                    if memo[q] then return memo[q] end
                    if onPath[q] then return 0 end   -- a loop in the data
                    onPath[q] = true
                    local best = 0
                    for _, p in ipairs((rules[q] and rules[q].py) or {}) do
                        local d = depth(p) + (inGroup[p] and 1 or 0)
                        if d > best then best = d end
                    end
                    onPath[q] = nil
                    memo[q] = best
                    return best
                end
                local chained = false
                for _, e in ipairs(group) do
                    e.depth = depth(e.qid)
                    if e.depth > 0 then chained = true end
                end
                if chained then
                    table.sort(group, function(a, b)
                        if a.depth ~= b.depth then return a.depth < b.depth end
                        return a.qid < b.qid
                    end)
                    -- parts only when every quest sits on one line (no two at the same step)
                    local line = true
                    for i = 2, #group do
                        if group[i].depth == group[i - 1].depth then line = false end
                    end
                    if line then
                        for i, e in ipairs(group) do
                            e.name = ("%s (part %d of %d)"):format(e.name, i, #group)
                        end
                    end
                end
            end
        end
    end
    -- named places inside zones (Areas.lua, WoW Forever: the game's own map outlines), with who's there. The user,
    -- 2026-11-20: "i need to go see people at ravenholt manor but that doesnt show in gps, just the mobs in that manor"
    -- every NPC of a name per zone: several share one (Spirit Healer: Codex Sol 11-20, the last one won and a
    -- place could send you to another Spirit Healer outside it). The one inside the place, else the nearest.
    local npcAt = {}
    for _, e in ipairs(index) do
        if e.kind == "npc" then
            local k = e.lname .. "@" .. e.map
            local l = npcAt[k]
            if not l then l = {}; npcAt[k] = l end
            l[#l + 1] = e
        end
    end
    local function pick(list, a)
        if not list then return nil end
        if #list == 1 then return list[1] end
        local x1, y1, x2, y2 = (a[5] or 0) / 10000, (a[6] or 0) / 10000, (a[7] or 0) / 10000, (a[8] or 0) / 10000
        local hx, hy = a[3] / 10000, a[4] / 10000
        local best, bd
        for _, e in ipairs(list) do
            local inside = e.x and e.x >= x1 and e.x <= x2 and e.y >= y1 and e.y <= y2
            local d = ((e.x or 9) - hx) ^ 2 + ((e.y or 9) - hy) ^ 2 - (inside and 100 or 0)
            if not bd or d < bd then best, bd = e, d end
        end
        return best
    end
    for _, a in ipairs(ns.AREAS or {}) do
      -- an enemy town (a[10] = its faction, vgps-areas) is never offered: the user, 2026-11-20, "i should not be
      -- running around looking for a flight master of the opposite faction, nor should i see a quest giver of
      -- the opposite faction"
      local side = a[10] or ""
      if side == "" or fac == "" or side == fac then
        local who = {}
        for n in (a[9] or ""):gmatch("[^;]+") do
            local p = pick(npcAt[n:lower() .. "@" .. a[2]], a)   -- only people of your side (the NPC list is faction-filtered)
            if p then who[#who + 1] = p end
        end
        local names = {}
        for i = 1, math.min(3, #who) do names[i] = who[i].name end
        local zi = C_Map.GetMapInfo(a[2])
        index[#index + 1] = { kind = "place", name = a[1], map = a[2], x = a[3] / 10000, y = a[4] / 10000, people = who,
            sub = "Place · " .. (zi and zi.name or "?") .. (#names > 0 and (" · " .. table.concat(names, ", ")
                .. (#who > 3 and (" +" .. (#who - 3)) or "")) or ""),
            lname = a[1]:lower(), lsub = "place" }
      end
    end
    -- raids (WoW Forever): their entrance is worked out when you search (raidTarget), not here
    if FOREVER then
        for _, r in ipairs(RAIDS) do
            -- "raid" / "raids" list them all, above the Raider NPCs
            local also = { "raid", "raids" }
            for _, a in ipairs(r.also or {}) do also[#also + 1] = a end
            index[#index + 1] = { kind = "raid", name = r.name, raid = r, also = also, sub = "Raid",
                lname = r.name:lower(), lsub = "raid" }
        end
    end
    local seen = {}
    zoneMaps = {}
    for _, root in ipairs({ 946, 947 }) do
        for _, z in ipairs(C_Map.GetMapChildrenInfo(root, Enum.UIMapType.Zone, true) or {}) do
            if not seen[z.mapID] then
                seen[z.mapID] = true
                zoneMaps[#zoneMaps + 1] = z.mapID
                local parent = C_Map.GetMapInfo(z.parentMapID)
                index[#index + 1] = { kind = "zone", name = z.name, sub = "Zone" .. (parent and (" · " .. parent.name) or ""),
                    map = z.mapID, x = 0.5, y = 0.5, lname = z.name:lower(), lsub = "zone" }
            end
        end
    end
    -- word-start forms, made once (score() used to build them per entry per keystroke)
    for _, list in ipairs({ index, goods, quests }) do
        for _, e in ipairs(list) do e.wn, e.ws = " " .. e.lname, " " .. (e.lsub or "") end
    end
end

----------------------------------------------------------------------
-- Quests: where a quest sends you right now (VoidQuest's data, WoW Forever)
--   not taken      -> its giver            done            -> nowhere ("done")
--   in your log    -> the nearest spot of what it needs (kill / use / loot targets first, droppers next)
--   ready          -> the turn-in NPC      (a step we have no spot for falls back to the giver)
----------------------------------------------------------------------
local function safeCall(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, r = pcall(fn, ...)
    if ok then return r end
end

-- a key's spots as world points, decoded once (Sol: not on every keystroke)
local ptCache = {}
local function pointsOf(vq, key)
    local pts = ptCache[key]
    if pts then return pts end
    pts = {}
    for map, s in pairs(vq.ForeverSpawns and vq.ForeverSpawns[key] or {}) do
        for i = 1, #s - 5, 6 do
            local x, y = tonumber(s:sub(i, i + 2)), tonumber(s:sub(i + 3, i + 5))
            if x and y then
                x, y = x / 1000, y / 1000
                local c, wx, wy = Geo.ToWorld(map, x, y)
                pts[#pts + 1] = { map = map, x = x, y = y, c = c, wx = wx, wy = wy }
            end
        end
    end
    ptCache[key] = pts
    return pts
end

-- an objective you've already finished, by its name in the quest log ("Vale Screecher slain: 3/3")
local function finishedFor(qid)
    local done = {}
    local objs = safeCall(C_QuestLog and C_QuestLog.GetQuestObjectives, qid)
    for _, o in ipairs(type(objs) == "table" and objs or {}) do
        if o.finished and type(o.text) == "string" and not (issecretvalue and issecretvalue(o.text)) then
            done[#done + 1] = o.text:lower()
        end
    end
    return done
end

local function nearestObjective(vq, qid)
    local refs = vq.ForeverMobs and vq.ForeverMobs[qid]
    if not refs then return nil end
    local cont, px, py = Geo.Player()
    local done = finishedFor(qid)
    local function finished(name)
        if not name then return false end
        local l = name:lower()
        for _, t in ipairs(done) do if t:find(l, 1, true) then return true end end
        return false
    end
    for pass = 1, 2 do   -- 1: what the quest itself names; 2: mobs that drop what it needs
        local best, bestD
        for _, ref in ipairs(refs) do
            local kind, key = ref[1], ref[2]
            local dropper = kind == "d" or kind == "r"
            local name = vq.ForeverMobNames and vq.ForeverMobNames[key] or nil
            if (pass == 1) ~= dropper and not finished(name) then
                for _, p in ipairs(pointsOf(vq, key)) do
                    -- this continent first by distance; another continent after any here
                    local d = (p.c and cont and p.c == cont and px) and Geo.Dist(px, py, p.wx, p.wy) or (p.c and 1e7 or 2e7)
                    if not bestD or d < bestD then
                        bestD = d
                        best = { map = p.map, x = p.x, y = p.y, name = name }
                    end
                end
            end
        end
        if best then return best end
    end
end

-- A quest whose target only shows up after you do something at an object (VoidQuest's ForeverSteps: Facing
-- Negolash -> load the Ruined Lifeboat with wine and buzzard wings, then Negolash comes out of the water). The
-- user, 2026-11-20: "I'd like it to where it takes somebody to the boat first and then pop up the boss". The
-- step counts as done once you hand in the object's little quest (QUEST_TURNED_IN, kept 20 min: the boss
-- despawns, and then it's the boat again) or once an objective is finished.
local STEP_FRESH = 20 * 60
local function stepKey(qid) return tostring(UnitGUID("player") or "?") .. ":" .. qid end
local function stepDone(qid)
    local t = VoidGPSDB and VoidGPSDB.stepDone and VoidGPSDB.stepDone[stepKey(qid)]
    return t and time() - t < STEP_FRESH or false
end
local function firstStep(vq, qid)
    local s = vq.ForeverSteps and vq.ForeverSteps[qid]
    if not s or stepDone(qid) or #finishedFor(qid) > 0 then return nil end
    local cont, px, py = Geo.Player()
    local best, bestD
    for map, str in pairs(s.spots or {}) do
        for i = 1, #str - 5, 6 do
            local x, y = tonumber(str:sub(i, i + 2)), tonumber(str:sub(i + 3, i + 5))
            if x and y then
                x, y = x / 1000, y / 1000
                local c, wx, wy = Geo.ToWorld(map, x, y)
                local d = (c and cont and c == cont and px) and Geo.Dist(px, py, wx, wy) or (c and 1e7 or 2e7)
                if not bestD or d < bestD then bestD, best = d, { map = map, x = x, y = y } end
            end
        end
    end
    if not best then return nil end
    local bring = {}
    for _, id in ipairs(s.items or {}) do
        local n = C_Item and C_Item.GetItemNameByID and safeCall(C_Item.GetItemNameByID, id)
        if type(n) == "string" then
            bring[#bring + 1] = n
        elseif C_Item and C_Item.RequestLoadItemDataByID then
            safeCall(C_Item.RequestLoadItemDataByID, id)   -- not loaded yet: there next time you look
        end
    end
    return { step = "first: " .. s.name, name = s.name, map = best.map, x = best.x, y = best.y, npc = false, stepOf = qid,
             sub = "Quest · in your log · first: " .. s.name .. (#bring > 0 and (" (bring " .. table.concat(bring, ", ") .. ")") or "")
                   .. " · " .. Geo.MapName(best.map) }
end

-- where the game itself points for a quest in your log (its map blob), when our data has no spot: { map, x, y } or nil
local function gameSpot(qid)
    local function good(m, x, y)
        if type(m) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then return nil end
        if issecretvalue and (issecretvalue(m) or issecretvalue(x) or issecretvalue(y)) then return nil end
        return x > 0 and x < 1 and y > 0 and y < 1 and { map = m, x = x, y = y } or nil
    end
    if not C_QuestLog then return nil end
    if C_QuestLog.GetNextWaypoint then
        local ok, m, x, y = pcall(C_QuestLog.GetNextWaypoint, qid)
        local s = ok and good(m, x, y)
        if s then return s end
    end
    if not C_QuestLog.GetQuestsOnMap then return nil end
    local St = (rawget(_G, "VoidQuest") or {}).Starts
    local at, to = St and safeCall(St.Get, St, qid), St and safeCall(St.TurninSpot, St, qid)
    for _, m in pairs({ safeCall(C_Map.GetBestMapForUnit, "player") or false, at and at.m or false, to and to.m or false }) do
        for _, q in ipairs(m and safeCall(C_QuestLog.GetQuestsOnMap, m) or {}) do
            local s = q.questID == qid and good(m, q.x, q.y)
            if s then return s end
        end
    end
end

-- A quest you can't take yet because of an earlier one: the part of its line you're on now (its ID and title), from
-- VoidQuest's rules. The user, 2026-12-19, 13 quests before the Demon Hide Sack: "gps is not telling me the next
-- parts" -- it sent them to the giver of the last one. nil when nothing comes first (or you have it / did it).
local function lineStep(qid)
    local vq = rawget(_G, "VoidQuest")
    local F = vq and vq.Forever
    if not (F and F.FirstStep and qid) or safeCall(C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted, qid)
        or safeCall(C_QuestLog and C_QuestLog.GetLogIndexForQuestID, qid) then return nil end
    local q = safeCall(F.FirstStep, F, qid)
    if type(q) ~= "number" or q == qid then return nil end
    return q, vq.ForeverQuests and vq.ForeverQuests[q] and vq.ForeverQuests[q][1] or "an earlier quest"
end

-- { step, name, sub, map, x, y, npc } or { step = "done" } or nil (VoidQuest not loaded / no data)
local questTarget
function questTarget(qid)
    local vq = rawget(_G, "VoidQuest")
    if not (vq and qid) then return nil end
    if safeCall(C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted, qid) then
        return { step = "done", sub = "Quest · already done" }
    end
    local inLog = safeCall(C_QuestLog and C_QuestLog.GetLogIndexForQuestID, qid)
    local St = vq.Starts
    if inLog then
        if safeCall(C_QuestLog and C_QuestLog.IsComplete, qid) then
            local t = St and safeCall(St.TurninSpot, St, qid)
            local who = St and safeCall(St.Turnin, St, qid)
            if t and t.m then
                return { step = "turn in", name = who or "turn-in", map = t.m, x = t.x, y = t.y, npc = true,
                         sub = "Quest · ready: turn in to " .. (who or "the turn-in") .. " · " .. Geo.MapName(t.m) }
            end
        else
            local f = firstStep(vq, qid)   -- the boat before the boss
            if f then return f end
            local o = nearestObjective(vq, qid)
            if o then
                return { step = "objective", name = o.name or "objective", map = o.map, x = o.x, y = o.y,
                         sub = "Quest · in your log · " .. (o.name and (o.name .. ", ") or "") .. Geo.MapName(o.map) }
            end
            -- the work is inside a dungeon (VoidDungeon's dungeon quests): its nearest entrance. The user, 2026-11-20,
            -- The Talisman of Kazdor (in Zul'Farrak): "i dont really see any real data about it other than what it says"
            local vd = rawget(_G, "VoidDungeon")
            local dn = vd and vd.DungeonOfQuest and safeCall(vd.DungeonOfQuest, vd, qid)
            local at = dn and vd.EntranceOf and safeCall(vd.EntranceOf, vd, dn)
            if type(at) == "table" and at[1] then
                local cont, px, py = Geo.Player()
                local best, bestD
                for _, e in ipairs(at) do
                    local c, wx, wy = Geo.ToWorld(e[1], e[2], e[3])
                    local d = (c and cont and c == cont and px) and Geo.Dist(px, py, wx, wy) or (c and 1e7 or 2e7)
                    if not bestD or d < bestD then best, bestD = e, d end
                end
                return { step = "inside " .. dn, name = dn .. " entrance", map = best[1], x = best[2], y = best[3], npc = false,
                         sub = "Quest · in your log · inside " .. dn .. " · the entrance, " .. Geo.MapName(best[1]) }
            end
            local g = gameSpot(qid)
            if g then
                return { step = "objective", name = "quest area", map = g.map, x = g.x, y = g.y,
                         sub = "Quest · in your log · " .. Geo.MapName(g.map) }
            end
        end
    end
    local s = St and safeCall(St.Get, St, qid)
    local giver = St and safeCall(St.Giver, St, qid)
    -- not takeable yet (an earlier part, a level) or never: say so instead of "take it from" (2026-11-19,
    -- Broken Alliances part 2 before part 1)
    local state, why
    if not inLog and vq.Forever and vq.Forever.Rule then
        local ok, a, b = pcall(vq.Forever.Rule, vq.Forever, qid)
        if ok then state, why = a, b end
    end
    -- an earlier part comes first: the way to that one
    local q1, title1 = nil, nil
    if state ~= "never" then q1, title1 = lineStep(qid) end
    local t1 = q1 and questTarget(q1)
    if t1 and t1.map and not t1.never then
        return { step = t1.step, name = t1.name, map = t1.map, x = t1.x, y = t1.y, npc = t1.npc,
                 stepOf = t1.stepOf, line = q1, lineTitle = title1, later = t1.later,
                 sub = "Quest · an earlier part first: " .. title1 .. " · " .. (t1.sub or ""):gsub("^Quest · ", "") }
    end
    if s and s.m and s.x and s.y then
        local how = (inLog and "Quest · in your log, from " or "Quest · take it from ") .. (giver or "its giver")
        if state == "later" and why then how = "Quest · not yet: " .. why .. " · from " .. (giver or "its giver")
        elseif state == "never" and why then how = "Quest · not for you: " .. why end
        return { step = "pick up", name = giver or "quest giver", map = s.m, x = s.x, y = s.y, npc = s.how ~= "object",
                 never = state == "never" or nil, later = state == "later" and why or nil,
                 sub = how .. " · " .. Geo.MapName(s.m) }
    end
    return { step = "unknown", sub = inLog and "Quest · in your log (no spot known)" or "Quest · where it starts isn't known yet" }
end

-- A creature or object a quest needs: "for 'Screecher Spirits': take it from Yeh'kinya first" (the user,
-- 2026-11-18: VoidGPS sent them to Feralas for a quest they hadn't picked up yet). nil when it's no quest's.
local questsOf   -- [lower name] = { qid, ... }
local function questNote(name)
    local vq = rawget(_G, "VoidQuest")
    if not (vq and vq.ForeverMobs and vq.ForeverMobNames and name) then return nil end
    if not questsOf then
        questsOf = {}
        for qid, refs in pairs(vq.ForeverMobs) do
            for _, ref in ipairs(refs) do
                local n = vq.ForeverMobNames[ref[2]]
                if n then
                    local l = n:lower()
                    questsOf[l] = questsOf[l] or {}
                    table.insert(questsOf[l], qid)
                end
            end
        end
    end
    local fallback
    for _, qid in ipairs(questsOf[name:lower()] or {}) do
        local r = vq.ForeverQuests and vq.ForeverQuests[qid]
        local title = r and r[1]
        if title and not safeCall(C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted, qid) then
            if safeCall(C_QuestLog and C_QuestLog.GetLogIndexForQuestID, qid) then
                return ("for '%s' (in your log)"):format(title)
            end
            if not fallback then
                local giver = vq.Starts and safeCall(vq.Starts.Giver, vq.Starts, qid)
                fallback = giver and ("for '%s': take it from %s first"):format(title, giver)
                    or ("for '%s' (not taken yet)"):format(title)
            end
        end
    end
    return fallback
end
S.QuestTarget, S.QuestNote = questTarget, questNote   -- (tools/cmd/vgps-quest-test)

----------------------------------------------------------------------
-- Raids: where a raid's entrance is (see RAIDS at the top)
----------------------------------------------------------------------
local function norm(s) return ((s or ""):lower():gsub("^the ", ""):gsub("[^%w]", "")) end

-- the game's own entrance pins on every zone map, by name: { [norm name] = { {uiMap, x, y}, ... } }. Read on a
-- raid search, then kept: for good once every raid has one, else read again at most once a minute (a pin may
-- only show once you've been there: Sol review 12-10), never on every keystroke
local doors, doorsAt, doorsAll
local DOORS_AGAIN = 60
local function gameDoors()
    local now = GetTime and GetTime() or 0
    if doors and (doorsAll or now - doorsAt < DOORS_AGAIN) then return doors end
    doors, doorsAt = {}, now
    local get = C_EncounterJournal and C_EncounterJournal.GetDungeonEntrancesForMap
    if type(get) ~= "function" then return doors end
    for _, m in ipairs(zoneMaps) do
        local ok, list = pcall(get, m)
        for _, e in ipairs(ok and type(list) == "table" and list or {}) do
            local n, pos = e.name, e.position
            if type(n) == "string" and not (issecretvalue and issecretvalue(n)) and pos and pos.GetXY then
                local x, y = pos:GetXY()
                if type(x) == "number" and type(y) == "number" and not (issecretvalue and (issecretvalue(x) or issecretvalue(y)))
                   and x > 0 and x < 1 and y > 0 and y < 1 then
                    local k = norm(n)
                    doors[k] = doors[k] or {}
                    table.insert(doors[k], { m, x, y })
                end
            end
        end
    end
    doorsAll = true
    for _, r in ipairs(RAIDS) do
        local found = doors[norm(r.name)]
        for _, n in ipairs(r.guide or {}) do found = found or doors[norm(n)] end
        if not found then doorsAll = false end
    end
    return doors
end

-- a raid's entrance spots and where they came from ("game" / "data" / "learned"), or nil
local function raidDoors(r)
    local d = gameDoors()
    local got = d[norm(r.name)]
    for _, n in ipairs(r.guide or {}) do got = got or d[norm(n)] end
    if got then return got, "game" end
    if r.at then return r.at, "data" end
    local vd = rawget(_G, "VoidDungeon")
    if vd and vd.EntranceOf then
        for _, n in ipairs(r.guide or {}) do
            local at = safeCall(vd.EntranceOf, vd, n)
            if type(at) == "table" and type(at[1]) == "table" and at[1][1] then return at, "learned" end
        end
    end
end

-- { map, x, y, sub } for the nearest entrance, or { sub } when no entrance is known
local function raidTarget(r)
    local at, how = raidDoors(r)
    if not at then return { sub = "Raid · entrance not known yet" } end
    local cont, px, py = Geo.Player()
    local best, bestD
    for _, e in ipairs(at) do
        local c, wx, wy = Geo.ToWorld(e[1], e[2], e[3])
        local d = (c and cont and c == cont and px and wx) and Geo.Dist(px, py, wx, wy) or (c and 1e7 or 2e7)
        if not bestD or d < bestD then best, bestD = e, d end
    end
    return { map = best[1], x = best[2], y = best[3], how = how,
             sub = "Raid entrance · " .. Geo.MapName(best[1]) .. (how == "learned" and " (where players walked in)" or "") }
end
S.RaidTarget = raidTarget   -- (tools/cmd/vgps-search-test)

local function zoneByName(q)
    if not index then buildIndex() end
    local best
    for _, e in ipairs(index) do
        if e.kind == "zone" then
            if e.lname == q then return e end
            if not best and e.lname:sub(1, #q) == q then best = e end
        end
    end
    return best
end

local fuzzyAll = false   -- Find sets it for its second try, when nothing matched

-- Typos: is q within 1 edit (2 for 6+ letters) of the start of n? A swap counts as one edit, so
-- "ogr" and "ogrimmar" find Orgrimmar (the user, 2026-11-10: "it doesnt find ogr").
-- (three rows reused for every call: the typo pass runs this over thousands of names, and a new
-- table per row made each of those keystrokes freeze the screen, 2026-11-16)
local R1, R2, R3 = {}, {}, {}
local function editDist(a, b, maxd)
    local la, lb = #a, #b
    if math.abs(la - lb) > maxd then return maxd + 1 end
    local prev2, prev, cur = R1, R2, R3
    for j = 0, lb do prev[j] = j end
    for i = 1, la do
        cur[0] = i
        local best = i
        local ai = a:byte(i)
        for j = 1, lb do
            local cost = (ai == b:byte(j)) and 0 or 1
            local v = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
            if i > 1 and j > 1 and ai == b:byte(j - 1) and a:byte(i - 1) == b:byte(j) then
                v = math.min(v, prev2[j - 2] + 1)   -- a swap ("ogr" / "org")
            end
            cur[j] = v
            if v < best then best = v end
        end
        if best > maxd then return maxd + 1 end   -- can't get back under: stop early
        prev2, prev, cur = prev, cur, prev2   -- rotate: row i becomes prev, row i-1 prev2
    end
    return prev[lb]
end

local function nearPrefix(n, q)
    if #q < 3 then return false end
    local maxd = #q >= 6 and 2 or 1
    for len = #q - maxd, #q + maxd do   -- 2 edits can be 2 extra / missing letters (Sol review)
        if len >= 1 and len <= #n and editDist(q, n:sub(1, len), maxd) <= maxd then return true end
    end
    return false
end

-- e.wn / e.ws = " " .. name / " " .. sub, made once in buildIndex (building them for every entry on
-- every keystroke was most of the garbage); qs = " " .. q, made once per search.
local function score(e, q, syn, qs)
    local n, s = e.lname, e.lsub
    if n == q then return 1000 end
    local at = n:find(q, 1, true)
    if at == 1 then return 800 end
    local ws = e.ws or (" " .. s)
    if syn then
        -- from the start of a word: "ore" is in "armorer" ("mining" listed Armorer & Shieldcrafters, 2026-11-10)
        for _, t in ipairs(syn) do if s == t or ws:find(" " .. t, 1, true) then return 650 end end
    end
    qs = qs or (" " .. q)
    if at and (e.wn or (" " .. n)):find(qs, 1, true) then return 600 end
    -- a service: from the start of a word, or anywhere for 4+ letters ("smith" -> Blacksmithing
    -- Supplies; "ore" must not find Armorers)
    if s ~= "" and (ws:find(qs, 1, true) or (#q >= 4 and s:find(q, 1, true))) then return 550 end
    if at then return 400 end
    -- a zone or city spelled a bit wrong: always (few of them); anything else: only when asked, and
    -- only names starting with the same letter (the whole-list typo pass froze the screen per key)
    if e.kind == "zone" and nearPrefix(n, q) then return 620 end
    if fuzzyAll and n:byte(1) == q:byte(1) and nearPrefix(n, q) then return 300 end
    return 0
end

-- -> list of results { name, sub, map, x, y, kind, npc, unit, dist }
function S:Find(q)
    q = (q or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local out = {}
    if q == "" then
        for _, r in ipairs(VoidGPSDB.recent or {}) do
            -- the shown " · recent" must not be saved back when you pick it again (it piled
            -- up: "Rare · recent · recent · recent"); strip it from older saves too
            local base = (r.sub or ""):gsub("%s*·%s*recent", ""):gsub("^recent$", "")
            out[#out + 1] = { name = r.name, sub = (base ~= "" and (base .. " · ") or "") .. "recent", baseSub = base,
                map = r.map, x = r.x, y = r.y, npc = r.npc, kind = r.node and "node" or nil }
        end
        return out
    end

    -- coordinates: "26 69" / "26.2, 69.7" / "desolace 26 69"
    local zq, cx, cy = q:match("^(.-)%s*(%d+%.?%d*)[%s,]+(%d+%.?%d*)$")
    if cx then
        cx, cy = tonumber(cx), tonumber(cy)
        local map
        if zq and zq ~= "" then
            local z = zoneByName(zq)
            map = z and z.map
        else
            map = (WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame:GetMapID()) or C_Map.GetBestMapForUnit("player")
        end
        if map and cx <= 100 and cy <= 100 then
            out[#out + 1] = { name = ("%s %.1f, %.1f"):format(Geo.MapName(map), cx, cy), sub = "Coordinates", map = map, x = cx / 100, y = cy / 100, kind = "coords" }
            return out
        end
    end

    -- group members (live) and friends (their zone)
    local n = GetNumGroupMembers() or 0
    for i = 1, n do
        local unit = IsInRaid() and ("raid" .. i) or ("party" .. i)
        local name = UnitName(unit)
        if name and not (issecretvalue and issecretvalue(name)) and name:lower():find(q, 1, true) then
            out[#out + 1] = { name = name, sub = "In your group · live", unit = unit, guid = UnitGUID(unit), kind = "unit" }
        end
    end
    if C_FriendList and C_FriendList.GetNumFriends then
        for i = 1, C_FriendList.GetNumFriends() or 0 do
            local f = C_FriendList.GetFriendInfoByIndex(i)
            if f and f.connected and f.name and f.name:lower():find(q, 1, true) and f.area then
                local z = zoneByName(f.area:lower())
                if z then out[#out + 1] = { name = f.name, sub = "Friend · in " .. f.area, map = z.map, x = 0.5, y = 0.5, kind = "friend" } end
            end
        end
    end

    if not index then buildIndex() end
    local syn = SYN[q]
    local iq = ITEM_ALIAS[q]
    local hits, ih
    local qs = " " .. q
    -- a bag size: the bags that fit, and nothing else (no name says "18 slot"). Biggest first
    local size, plus, rest
    if ns.ItemFind then size, plus, rest = ns.ItemFind.Size(q) end
    local function bagScore(item, lname)
        local s = item and ns.ItemFind.Slots(item)
        if not s or (plus and s < size) or (not plus and s ~= size) then return 0 end
        local class, sub = select(6, C_Item.GetItemInfoInstant(item))
        local ammo = class == 11                       -- quivers and ammo pouches
        local quiver = ammo and sub == 2
        for w in rest:gmatch("%S+") do
            if w == "bag" or w == "bags" then
                if ammo then return 0 end
            elseif not (quiver and (w == "quiver" or w == "quivers")) and not lname:find(w, 1, true) then
                return 0
            end
        end
        return 700 + s
    end
    local function collect()
        hits, ih = {}, {}
        if size then
            for _, e in ipairs(index) do
                local sc = (e.kind == "reward" or e.kind == "drop") and bagScore(e.item, e.lname) or 0
                if sc > 0 then hits[#hits + 1] = { e = e, s = sc } end
            end
            for _, g in ipairs(goods or {}) do
                local sc = bagScore(g.item, g.lname)
                if sc > 0 then ih[#ih + 1] = { g = g, s = sc } end
            end
            return
        end
        for _, e in ipairs(index) do
            local sc = score(e, q, syn, qs)
            -- a quest reward ranks under a vendor selling the same item (the shop next to you, not a
            -- quest across the world: "mining pick" is also a Stepping Stones reward)
            if sc > 0 and e.kind == "reward" then sc = sc - 2 elseif sc > 0 and e.kind == "drop" then sc = sc - 3 end
            -- the place before mobs named after it; a place your words start ("ravenholdt") even before an NPC of
            -- exactly that name (Hillsbrad's "Ravenholdt" came first; you wanted the manor and its people)
            if sc > 0 and e.kind == "place" then sc = sc + (sc >= 800 and 201 or 1) end
            -- a raid: also by what people call it ("ony", "onyxias lair"), and above the zone / mobs named
            -- after it ("hyjal": Hyjal Summit before the Mount Hyjal zone and its Hyjal Stags)
            if e.kind == "raid" then
                for _, a in ipairs(e.also) do
                    local s2 = (a == q and 1000) or (a:find(q, 1, true) == 1 and 800) or 0
                    if s2 > sc then sc = s2 end
                end
                if sc > 0 then sc = sc + (sc >= 800 and 201 or 1) end
            end
            if sc > 0 then hits[#hits + 1] = { e = e, s = sc } end
        end
        -- a place found by name brings its people, right under it ("ravenholdt" -> Ravenholdt Manor, then Fahrad,
        -- Lord Jorach Ravenholdt ...), not only the guards whose names match
        local n = #hits
        for i = 1, n do
            local h = hits[i]
            if h.e.kind == "place" and h.e.people and h.s >= 600 then
                for j, p in ipairs(h.e.people) do
                    hits[#hits + 1] = { e = p, s = h.s - 0.5 - j * 0.001 }
                end
            end
        end
        if #q >= 3 then
            -- quests: the name only, no typo matching (4,600 names on every keystroke; the user, 2026-11-16:
            -- "whenever i type in it it lags"). Same scale as score(): exact 1000, start 800, a word 600.
            for _, e in ipairs(quests) do
                local n = e.lname
                local sc = (n == q and 1000) or (n:find(q, 1, true) == 1 and 800) or (e.wn:find(qs, 1, true) and 600) or 0
                -- a name several quests share: the part you're on first, then ones still to do, done last
                -- (only these: two quest-log calls each, not for every quest a short query matches)
                if sc > 0 and e.shared then
                    if safeCall(C_QuestLog and C_QuestLog.GetLogIndexForQuestID, e.qid) then
                        sc = sc + 20
                    elseif safeCall(C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted, e.qid) then
                        sc = sc - 20
                    end
                end
                if sc > 0 then hits[#hits + 1] = { e = e, s = sc } end
            end
        end
        -- items vendors sell: the alias AND what you typed ("thread" -> Coarse Thread first, Fine
        -- Thread still listed; Sol review)
        for _, g in ipairs(goods or {}) do
            local sc = score(g, q, nil, qs)
            if iq then sc = math.max(sc, score(g, iq, nil)) end
            if sc > 0 then ih[#ih + 1] = { g = g, s = sc - 1 } end   -- a place with the same name wins a tie
        end
    end
    collect()
    if #hits == 0 and #ih == 0 then   -- nothing at all: try again allowing a typo in any name
        fuzzyAll = true
        collect()
        fuzzyAll = false
    end
    -- items: routed to the nearest vendor that has it (for gold first). The best 8 matches only,
    -- so a short query doesn't sort every vendor of a thousand items.
    table.sort(ih, function(a, b) if a.s ~= b.s then return a.s > b.s end return a.g.name < b.g.name end)
    for i = 1, math.min(#ih, MAX) do
        local e = ns.Goods:Get(ih[i].g.item)
        local v
        for _, x in ipairs(e and e.vendors or {}) do if not x.cost then v = x; break end end
        v = v or (e and e.vendors[1])
        if v then
            hits[#hits + 1] = { s = ih[i].s, d = v.yards or 1e7, e = { kind = "item", name = e.name, item = ih[i].g.item,
                sub = "Sold by " .. v.name .. (v.note and (" · " .. v.note) or ""), map = v.map, x = v.x, y = v.y, npc = true, vendor = v } }
        end
    end
    -- distance for ranking: the nearest of a kind first (a service), exact names first
    local cont, px, py = Geo.Player()
    table.sort(hits, function(a, b) return a.s > b.s end)
    -- distances for every hit scoring at least the MAX-th one (all its ties: e.g. every
    -- mailbox), so the nearest of a kind is never cut off; capped for one-letter queries
    local cutoff = hits[math.min(#hits, MAX)] and hits[math.min(#hits, MAX)].s or 0
    local keep = 0
    for i = 1, #hits do
        if hits[i].s < cutoff or i > 3000 then break end
        keep = i
        local e = hits[i].e
        if hits[i].d then
            -- an item: its vendor's distance is already known
        elseif e.kind == "quest" then
            -- ranking only: where it starts (cheap). The real destination is worked out for the few shown
            -- (questTarget below), not for every quest a short query matches (keystroke lag, 2026-11-16)
            local vq = rawget(_G, "VoidQuest")
            local t = vq and vq.Starts and safeCall(vq.Starts.Get, vq.Starts, e.qid)
            if t and t.m and t.x then
                local c, x, y = Geo.ToWorld(t.m, t.x, t.y)
                hits[i].d = (c and c == cont) and Geo.Dist(px, py, x, y) or (c and 1e7 or 2e7)
            else
                hits[i].d = 2e7
            end
        elseif e.kind == "node" then
            local _, _, _, _, yd = ns.Nodes:Nearest({ e.name })
            hits[i].d = yd or 1e7
        elseif e.kind == "raid" then
            -- its nearest entrance, worked out now (VoidMap may have learned one since)
            local t = raidTarget(e.raid)
            hits[i].t = t
            local c, x, y
            if t.map then c, x, y = Geo.ToWorld(t.map, t.x, t.y) end
            hits[i].d = (c and c == cont and px and x) and Geo.Dist(px, py, x, y) or (c and 1e7 or 2e7)
        else
            local c, x, y
            if e.map then c, x, y = Geo.ToWorld(e.map, e.x, e.y) end
            hits[i].d = (c and c == cont) and Geo.Dist(px, py, x, y) or (c and 1e7 or 2e7)
        end
    end
    local kept = {}   -- a fresh list, not a nil-trimmed one (a sort over trailing nil slots can see nil)
    for i = 1, keep do kept[i] = hits[i] end
    hits = kept
    -- parts of one quest name in the same state rank as one: by the nearest part's distance, then part order
    -- (in game 2026-11-20: both done, part 2 showed above part 1 because its giver was nearer). One key per
    -- hit, so the sort below stays a proper order.
    local near = {}
    for _, h in ipairs(hits) do
        if h.e.shared then
            local k = h.e.lname .. "\0" .. h.s
            near[k] = math.min(near[k] or 3e7, h.d or 3e7)
        end
    end
    for _, h in ipairs(hits) do
        if h.e.shared then h.gd = near[h.e.lname .. "\0" .. h.s] end
    end
    table.sort(hits, function(a, b)
        if a.s ~= b.s then return a.s > b.s end
        local ad, bd = a.gd or a.d or 3e7, b.gd or b.d or 3e7
        if ad ~= bd then return ad < bd end
        local ae, be = a.e, b.e
        if (ae.lname or "") ~= (be.lname or "") then return (ae.lname or "") < (be.lname or "") end
        if (ae.depth or 0) ~= (be.depth or 0) then return (ae.depth or 0) < (be.depth or 0) end
        return (ae.name or "") < (be.name or "")   -- a full tie: by name, so the list never shuffles
    end)
    local seen = {}
    local shownItem = {}     -- one line per item: its card lists every place it comes from
    for _, h in ipairs(hits) do
        if #out >= MAX then break end
        local e = h.e
        if e.kind == "quest" then
            -- where this quest sends you now: its giver, what it needs, or its turn-in
            local t = questTarget(e.qid) or { sub = "Quest" }
            e = { kind = "quest", name = e.name, qid = e.qid, sub = t.sub, map = t.map, x = t.x, y = t.y, npc = t.npc, target = t }
            -- the distance shown is to where it sends you now (objective, turn-in), not where it starts;
            -- none for a quest that's done or has no spot (in game 2026-11-18: "already done · 7,618 yd")
            local qd
            if t.map then
                local c, wx, wy = Geo.ToWorld(t.map, t.x, t.y)
                qd = (c and c == cont and px) and Geo.Dist(px, py, wx, wy) or nil
            end
            h = { e = h.e, s = h.s, d = qd }
        elseif e.kind == "raid" then
            local t = h.t or raidTarget(e.raid)
            e = { kind = "raid", name = e.name, sub = t.sub, map = t.map, x = t.x, y = t.y, npc = false }
        elseif e.kind == "npc" or e.kind == "rare" or e.kind == "obj" then
            -- a quest's creature or object: say which quest (worked out per search: you may take it later)
            local note = questNote(e.name)
            if note then
                local c = {}
                for k2, v in pairs(e) do c[k2] = v end
                c.sub = (e.sub and e.sub ~= "" and (e.sub .. " · ") or "") .. note
                e = c
            end
        end
        -- (a quest by its ID: two parts of one name with no spot each are still two results)
        local k = (e.qid and ("q" .. e.qid .. "|") or "") .. e.name .. "|" .. (e.map or 0) .. "|" .. math.floor((e.x or 0) * 100) .. "|" .. math.floor((e.y or 0) * 100)
        if not seen[k] and not (e.item and shownItem[e.item]) then
            seen[k] = true
            if e.item then shownItem[e.item] = true end
            out[#out + 1] = { name = e.name, sub = e.sub, map = e.map, x = e.x, y = e.y, kind = e.kind, npc = e.npc,
                vendor = e.vendor, giver = e.giver, quest = e.quest, qid = e.qid, target = e.target,
                item = e.item, people = e.people, rqid = e.rqid,
                dist = h.d and h.d < 1e7 and h.d or nil }
        end
    end
    return out
end

----------------------------------------------------------------------
-- The widget: an edit box with a result list under it
----------------------------------------------------------------------
local widgets = {}

-- the route to where a quest sends you (questTarget's answer): arrival names the NPC or creature, the subtitle says
-- which quest and what to do there. goal: the quest you asked for, which the route keeps following (Follow below)
local function questRoute(qid, name, t)
    local q = t.lineTitle or name
    ns.Guide:Start({ name = t.name or q, sub = q .. " · " .. (t.step or "quest"), map = t.map, x = t.x, y = t.y, npc = t.npc,
                     stepOf = t.stepOf, qname = name, goal = qid })
end

local go
function go(r)
    if not r then return end
    if r.kind == "node" and ns.Nodes then
        if not ns.Nodes:Go({ r.name }) then G:Print("No spots known for " .. r.name .. ".") end
        return
    end
    if r.kind == "item" and r.vendor and ns.Goods then
        ns.Goods:GoVendor(r.vendor, r.name)   -- the way to the vendor ("Sells Mining Pick")
        return
    end
    if r.kind == "quest" then
        -- where it sends you NOW: you may have taken, finished or turned it in since you typed (Sol)
        local t = questTarget(r.qid) or r.target or {}
        if not t.map then G:Print(r.name .. ": " .. (t.sub or r.sub or "no spot known")); return end
        questRoute(r.qid, r.name, t)
        if WorldMapFrame and WorldMapFrame:IsShown() then WorldMapFrame:SetMapID(t.map) end
        return
    end
    if r.kind == "raid" and not r.map then
        G:Print(r.name .. ": the entrance isn't known yet, so there's no route to it.")
        return
    end
    if r.kind == "drop" then
        local a = S:About(r)
        for pass = 1, 2 do     -- the boss the result names first, any other source only when his door isn't known
            for _, s in ipairs(a and a.spots or {}) do
                if s.go and (pass == 2 or s.boss) then s.go(); return end
            end
        end
        G:Print(r.name .. ": the dungeon's entrance isn't known yet.")
        return
    end
    if r.kind == "reward" and r.giver then
        -- you're on its quest, or on an earlier part of that line: on from where you are
        local mine = r.rqid and safeCall(C_QuestLog and C_QuestLog.GetLogIndexForQuestID, r.rqid)
        if rawget(_G, "VoidQuest") and (mine or lineStep(r.rqid)) then
            go({ kind = "quest", qid = r.rqid, name = r.quest, map = r.map, x = r.x, y = r.y })
            return
        end
        -- the way to the quest giver (named for arrival), the item and quest in the subtitle
        ns.Guide:Start({ name = r.giver, sub = r.quest .. " · reward: " .. r.name, map = r.map, x = r.x, y = r.y, npc = true, goal = r.rqid })
        if WorldMapFrame and WorldMapFrame:IsShown() and r.map then WorldMapFrame:SetMapID(r.map) end
        return
    end
    if r.unit then
        ns.Guide:Start({ name = r.name, unit = r.unit, guid = r.guid, sub = "group member" })
    else
        ns.Guide:Start({ name = r.name, sub = r.baseSub or r.sub, map = r.map, x = r.x, y = r.y, npc = r.npc })
        if WorldMapFrame and WorldMapFrame:IsShown() and r.map then WorldMapFrame:SetMapID(r.map) end
    end
end

local function makeWidget(parent, width, listParent)
    local w = {}
    local eb = CreateFrame("EditBox", nil, parent)
    eb:SetSize(width, 20)
    eb:SetAutoFocus(false)
    eb:SetFont(FONT, 11, "")
    eb:SetTextInsets(20, 6, 0, 0)
    eb:SetMaxLetters(60)
    local bg = eb:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.10, 0.12, 0.15, 1)
    local edge = eb:CreateTexture(nil, "BORDER")
    edge:SetPoint("BOTTOMLEFT"); edge:SetPoint("BOTTOMRIGHT"); edge:SetHeight(1)
    edge:SetColorTexture(A[1], A[2], A[3], 0.7)
    local icon = eb:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\Common\\UI-Searchbox-Icon")
    icon:SetSize(12, 12)
    icon:SetPoint("LEFT", 5, 0)
    icon:SetVertexColor(0.6, 0.9, 1)
    local hint = eb:CreateFontString(nil, "OVERLAY")
    hint:SetFont(FONT, 10, "")
    hint:SetPoint("LEFT", 20, 0)
    hint:SetTextColor(0.5, 0.5, 0.56)
    hint:SetText("GPS: where to? (name, service, zone)")
    w.eb = eb

    -- "Rares" toggle: the any-rare alert (Hunt.lua) on or off. The host anchors it.
    local rb = CreateFrame("Button", nil, parent)
    rb:SetSize(46, 20)
    local rbg = rb:CreateTexture(nil, "BACKGROUND")
    rbg:SetAllPoints()
    local rt = rb:CreateFontString(nil, "OVERLAY")
    rt:SetFont(FONT, 10, "")
    rt:SetPoint("CENTER")
    rt:SetText("Rares")
    w.rb = rb
    function w:PaintRares(hover)
        local on = not (VoidGPSDB and VoidGPSDB.rareAlerts == false)
        local k = hover and 0.5 or 0.35
        if on then rbg:SetColorTexture(A[1] * k, A[2] * k, A[3] * k, 1)
        else rbg:SetColorTexture(hover and 0.16 or 0.10, hover and 0.18 or 0.12, hover and 0.22 or 0.15, 1) end
        rt:SetTextColor(on and 1 or 0.55, on and 1 or 0.55, on and 1 or 0.6)
    end
    local function rareTip(self)
        local on = not (VoidGPSDB and VoidGPSDB.rareAlerts == false)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Rare alerts: " .. (on and "|cff33ff33on|r" or "|cffff5050off|r"), 1, 1, 1)
        GameTooltip:AddLine("A sound and \"<name> is up!\" when any rare shows on a nameplate, your target or your mouseover. Click to turn it " .. (on and "off." or "on."), 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end
    rb:SetScript("OnEnter", function(self) w:PaintRares(true); rareTip(self) end)
    rb:SetScript("OnLeave", function() w:PaintRares(false); GameTooltip:Hide() end)
    rb:SetScript("OnClick", function(self)
        G:SetRareAlerts(VoidGPSDB.rareAlerts == false)
        if GameTooltip:IsOwned(self) then rareTip(self) end
    end)
    w:PaintRares(false)

    local list = CreateFrame("Frame", nil, listParent or parent)
    list:SetPoint("TOPLEFT", eb, "BOTTOMLEFT", 0, -2)
    list:SetWidth(math.max(width, 300))
    list:SetFrameStrata("DIALOG")
    local lbg = list:CreateTexture(nil, "BACKGROUND")
    lbg:SetAllPoints()
    lbg:SetColorTexture(0.05, 0.05, 0.07, 0.97)
    local ledge = list:CreateTexture(nil, "BORDER")
    ledge:SetPoint("TOPLEFT"); ledge:SetPoint("BOTTOMLEFT"); ledge:SetWidth(2)
    ledge:SetColorTexture(A[1], A[2], A[3], 1)
    list:Hide()
    w.list, w.rows, w.results, w.sel = list, {}, {}, 1

    local function row(i)
        local r = w.rows[i]
        if r then return r end
        r = CreateFrame("Button", nil, list)
        r:SetHeight(32)
        r:SetPoint("TOPLEFT", 2, -(i - 1) * 32)
        r:SetPoint("RIGHT")
        r.hl = r:CreateTexture(nil, "BACKGROUND")
        r.hl:SetAllPoints()
        r.hl:SetColorTexture(A[1], A[2], A[3], 0.18)
        r.name = r:CreateFontString(nil, "OVERLAY")
        r.name:SetFont(FONT, 11, "")
        r.name:SetPoint("TOPLEFT", 8, -4)
        r.name:SetPoint("RIGHT", -8, 0)
        r.name:SetJustifyH("LEFT")
        r.name:SetWordWrap(false)
        r.sub = r:CreateFontString(nil, "OVERLAY")
        r.sub:SetFont(FONT, 9, "")
        r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
        r.sub:SetPoint("RIGHT", -8, 0)
        r.sub:SetJustifyH("LEFT")
        r.sub:SetWordWrap(false)
        r.sub:SetTextColor(0.6, 0.6, 0.66)
        r:SetScript("OnEnter", function() w.sel = i; w:Paint() end)
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        r:SetScript("OnClick", function(_, b) w:Choose(i, true, b == "RightButton") end)
        w.rows[i] = r
        return r
    end

    function w:Paint()
        for i, r in ipairs(self.rows) do r.hl:SetShown(i == self.sel and self.results[i] ~= nil) end
    end

    function w:Update()
        local res = S:Find(eb:GetText())
        self.results = res
        self.sel = 1
        for i = 1, MAX do
            local r, e = row(i), res[i]
            if e then
                local where = e.map and Geo.MapName(e.map) or nil
                local bits = {}
                if e.sub and e.sub ~= "" then bits[#bits + 1] = e.sub end
                -- not twice: raid and quest lines name the zone already ("Dustwallow Marsh · Dustwallow Marsh", live 12-10)
                if where and e.kind ~= "zone" and e.kind ~= "coords" and not (e.sub and e.sub:find(where, 1, true)) then
                    bits[#bits + 1] = where
                end
                if e.dist then bits[#bits + 1] = Geo.Yards(e.dist) .. " yd" end
                r.name:SetText(e.kind == "rare" and ("|cffff6060" .. e.name .. "|r") or e.name)
                r.sub:SetText(table.concat(bits, " · "))
                r:Show()
            else
                r:Hide()
            end
        end
        list:SetHeight(math.max(1, #res) * 32 + 4)
        list:SetShown(#res > 0 and eb:HasFocus())
        self:Paint()
    end

    function w:Choose(i, fromClick, now)
        -- a row clicked while a search is still waiting belongs to the old text: show the new list
        -- instead of routing somewhere you didn't mean (Sol review)
        if fromClick and self.dirty then
            self.dirty = nil
            self:Update()
            return
        end
        local e = self.results[i]
        eb:ClearFocus()
        list:Hide()
        S:Pick(e, now)
        if self.onChosen then self.onChosen() end
    end

    -- Search once you pause typing, not on every letter: a search over every NPC, item and quest
    -- reward per keystroke lagged the whole screen, worst in a fight (the user, 2026-11-16). Enter and
    -- the arrows run a waiting search first, so they always act on what's typed.
    local pendingTok = 0
    local function flush()
        if w.dirty then w.dirty = nil; w:Update() end
    end
    eb:SetScript("OnTextChanged", function(self)
        local text = self:GetText()
        hint:SetShown(text == "")
        if text == "" then w.dirty = nil; w:Update() return end   -- recent places: instant
        if VoidGPSCard and VoidGPSCard:IsShown() then VoidGPSCard:Hide() end   -- a new search: the old card was over its list
        w.dirty = true
        pendingTok = pendingTok + 1
        local tok = pendingTok
        C_Timer.After(InCombatLockdown() and 0.35 or 0.15, function()
            if tok == pendingTok then flush() end
        end)
    end)
    eb:SetScript("OnEditFocusGained", function() w.dirty = nil; w:Update() end)
    eb:SetScript("OnEditFocusLost", function() C_Timer.After(0.2, function() if not eb:HasFocus() then list:Hide() end end) end)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus(); list:Hide(); if w.onEscape then w.onEscape() end end)
    eb:SetScript("OnEnterPressed", function() flush(); w:Choose(w.sel) end)
    eb:SetScript("OnArrowPressed", function(_, key)
        flush()
        if key == "DOWN" then w.sel = math.min(#w.results, w.sel + 1)
        elseif key == "UP" then w.sel = math.max(1, w.sel - 1) end
        w:Paint()
    end)
    eb:SetScript("OnTabPressed", function() flush(); w.sel = (w.sel % math.max(1, #w.results)) + 1; w:Paint() end)
    widgets[#widgets + 1] = w
    return w
end

----------------------------------------------------------------------
-- Hosts: VoidMap's toolbar, and a small window of its own
----------------------------------------------------------------------
local inMap, window

-- Docked: the search box stays on screen, where you dragged it (the user, 2026-11-10: "that gps
-- box needs to always be up"). On by default; its x (or the Void hub's quick box, /gps dock)
-- turns it off, and then /gps opens it as a popup that closes after a pick, as before.
-- Default: on in WoW Forever (vendors, herbs, ore to find), off on retail (zones and coordinates only).
local function docked()
    local v = VoidGPSDB and VoidGPSDB.searchDock
    if v == nil then return G.FOREVER and true or false end
    return v
end

local function placeWindow()
    window:ClearAllPoints()
    -- docked and popup each keep their own spot (the user, 11-12: every box stays where it was moved)
    local p = VoidGPSDB and VoidGPSDB[docked() and "searchPos" or "searchPopPos"]   -- (an and/or on the values mixed them up)
    if type(p) == "table" and p[1] then
        window:SetPoint(p[1], UIParent, p[2] or p[1], p[3] or 0, p[4] or 0)
    else
        window:SetPoint("TOP", UIParent, "TOP", 0, docked() and -72 or -120)
    end
    window:SetFrameStrata(docked() and "MEDIUM" or "DIALOG")   -- docked: never over dialogs and bags
end

local function buildWindow()
    window = CreateFrame("Frame", "VoidGPSSearchWindow", UIParent)
    window:SetSize(408, 30)
    window:EnableMouse(true)
    window:SetMovable(true)
    window:SetClampedToScreen(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, rel, x, y = self:GetPoint(1)
        if point and VoidGPSDB then
            VoidGPSDB[docked() and "searchPos" or "searchPopPos"] = { point, rel, math.floor(x + 0.5), math.floor(y + 0.5) }
        end
    end)
    local bg = window:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.05, 0.05, 0.07, 0.95)
    local t = window:CreateFontString(nil, "OVERLAY")
    t:SetFont(FONT, 11, "OUTLINE")
    t:SetPoint("LEFT", 8, 0)
    t:SetText("|cff00c7ffVoidGPS|r")
    -- x: docked, it turns the docked box off; else it just closes the popup
    local x = CreateFrame("Button", nil, window)
    x:SetSize(16, 16)
    x:SetPoint("RIGHT", -5, 0)
    local xt = x:CreateFontString(nil, "OVERLAY")
    xt:SetFont(FONT, 11, "")
    xt:SetPoint("CENTER")
    xt:SetText("x")
    xt:SetTextColor(0.6, 0.6, 0.66)
    x:SetScript("OnEnter", function(self)
        xt:SetTextColor(1, 0.4, 0.4)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        if docked() then
            GameTooltip:SetText("Hide the search box", 1, 1, 1)
            GameTooltip:AddLine("Bring it back with /gps dock or the Void hub's quick box (left-click the hub icon). /gps still opens it any time.", 0.8, 0.8, 0.8, true)
        else
            GameTooltip:SetText("Close", 1, 1, 1)
        end
        GameTooltip:Show()
    end)
    x:SetScript("OnLeave", function() xt:SetTextColor(0.6, 0.6, 0.66); GameTooltip:Hide() end)
    x:SetScript("OnClick", function()
        GameTooltip:Hide()
        if docked() then S:SetDocked(false) else window:Hide() end
    end)
    local w = makeWidget(window, 260, window)
    w.eb:SetPoint("RIGHT", x, "LEFT", -4, 0)
    w.rb:SetPoint("RIGHT", w.eb, "LEFT", -4, 0)
    w.onChosen = function()
        if docked() then w.eb:SetText("") else window:Hide() end
    end
    w.onEscape = function()
        if docked() then w.eb:SetText("") else window:Hide() end
    end
    window.w = w
    placeWindow()
    window:Hide()
end

function S:Docked() return docked() end
function S:SetDocked(on)
    VoidGPSDB.searchDock = on and true or false
    if not window then buildWindow() end
    placeWindow()
    window:SetShown(on)
    if not on then G:Print("search box hidden. /gps opens it when you need it; /gps dock keeps it on screen again.") end
end

function S:Open(text)
    if inMap and WorldMapFrame and WorldMapFrame:IsShown() then
        inMap.eb:SetFocus()
        if text then inMap.eb:SetText(text) end
        return
    end
    if not window then buildWindow() end
    window:Show()
    window.w.eb:SetText(text or "")
    window.w.eb:SetFocus()
end

local function hostInVoidMap()
    local M = VoidMap
    if inMap or not (M and M.toolbar) then return end
    inMap = makeWidget(M.toolbar, 230, WorldMapFrame)
    inMap.rb:SetPoint("RIGHT", M.toolbarRight or M.toolbar, "LEFT", -10, 0)
    inMap.eb:SetPoint("RIGHT", inMap.rb, "LEFT", -4, 0)
    inMap.eb:SetFrameLevel(M.toolbar:GetFrameLevel() + 6)
    inMap.rb:SetFrameLevel(M.toolbar:GetFrameLevel() + 6)
end

function S:PaintRares()
    for _, w in ipairs(widgets) do w:PaintRares(false) end
end

G:OnReady(function()
    if docked() then
        if not window then buildWindow() end
        window:Show()
    end
    hostInVoidMap()
    if not inMap then C_Timer.After(1, hostInVoidMap) end
    if WorldMapFrame then WorldMapFrame:HookScript("OnShow", hostInVoidMap) end
    -- build the search index a few seconds after login, out of combat, so the first letter you type
    -- doesn't pay for it (it was the slowest keystroke of all)
    local function warm()
        if index then return end
        if InCombatLockdown() then C_Timer.After(5, warm) return end
        buildIndex()
    end
    C_Timer.After(6, warm)
end)

-- The object's little quest handed in (Enticing Negolash at the lifeboat): the boss is coming. Remember it 20 min
-- and, if the arrow was on the object, turn it to the boss (questTarget now skips the step).
local stepEv = CreateFrame("Frame")
stepEv:RegisterEvent("QUEST_TURNED_IN")
stepEv:SetScript("OnEvent", function(_, _, questID)
    local vq = rawget(_G, "VoidQuest")
    local steps = vq and vq.ForeverSteps
    if not (steps and questID and VoidGPSDB) then return end
    for parent, s in pairs(steps) do
        if s.child == questID and safeCall(C_QuestLog and C_QuestLog.GetLogIndexForQuestID, parent) then
            local db = VoidGPSDB.stepDone or {}
            VoidGPSDB.stepDone = db
            for k, t in pairs(db) do if time() - t >= STEP_FRESH then db[k] = nil end end
            db[stepKey(parent)] = time()
            local a = ns.Guide and ns.Guide:Active()
            if a and a.target and a.target.stepOf == parent then
                local t = questTarget(parent)
                if t and t.map then
                    local qname = a.target.qname or "quest"
                    ns.Guide:Start({ name = t.name or qname, sub = qname .. " · " .. (t.step or "quest"), map = t.map, x = t.x, y = t.y,
                                     npc = t.npc, qname = qname, goal = a.target.goal })
                    G:Print(("%s done: now %s."):format(s.name, t.name or "the objective"))
                end
            end
        end
    end
end)

----------------------------------------------------------------------
-- A quest's route goes on by itself (the user, 2026-12-19: "gps is not telling me the next parts ... voidgps should be
-- designed for that, for all quests"). Picking a quest, or an item a quest gives, makes it the goal. Each time you
-- accept, finish or turn in a quest, where the goal sends you now is worked out again (questTarget: the part of its
-- line you're on), and only a new step moves the arrow. Goal turned in: on to the next quest of its line. It ends
-- with the Stop button, any other route, or after 12 hours without a step; a reload keeps it.
----------------------------------------------------------------------
do
local Follow = {}
ns.Follow = Follow
local KEEP = 12 * 3600
local NEAR = 30              -- yards: you're standing at it already, so say it instead of drawing a route

local function slot()
    if not VoidGPSDB then return nil end
    VoidGPSDB.follow = VoidGPSDB.follow or {}
    return VoidGPSDB.follow, tostring(UnitGUID("player") or "?")
end
local function goal()
    local db, me = slot()
    local g = db and db[me]
    if g and time() - (g.t or 0) > KEEP then db[me] = nil; return nil end
    return g
end
local function titleOf(q)
    local vq = rawget(_G, "VoidQuest")
    local r = vq and vq.ForeverQuests and vq.ForeverQuests[q]
    return r and r[1] or "the next quest"
end
-- one step, whatever the distance: the part you're on, what to do, and how many of its objectives are finished
-- (never the nearest mob's name: that changes as you walk)
local function keyOf(q, t)
    local on = t.line or q
    return on .. "|" .. (t.step or "?") .. "|" .. (t.step == "objective" and #finishedFor(on) or 0) .. (t.later and "|later" or "")
end
-- the next quest in the line after q that this character can ever do
local function nextOf(q)
    local vq = rawget(_G, "VoidQuest")
    local how, seen = vq and vq.ForeverHow or {}, { [q] = true }
    local n = how[q] and how[q].n
    while n and not seen[n] do
        seen[n] = true
        if vq.Forever and vq.Forever.ForMe and not safeCall(vq.Forever.ForMe, vq.Forever, n) then return nil end
        local t = questTarget(n)
        if not t or t.never then return nil end
        if t.step ~= "done" then return n, t end
        n = how[n] and how[n].n              -- did that one already: the one after
    end
end

function Follow:Started(target)
    local db, me = slot()
    if not db then return end
    local q = target and target.goal
    local t = q and questTarget(q)
    db[me] = t and { qid = q, key = keyOf(q, t), on = t.line or q, step = t.step, t = time() } or nil
end
function Follow:Ended()
    local db, me = slot()
    if db then db[me] = nil end
end

local DO = { ["pick up"] = "pick it up from ", ["turn in"] = "turn it in to ", objective = "" }
local function say(q, t, before)
    local what = t.map and ((DO[t.step] or "") .. (t.name or "there") .. " in " .. Geo.MapName(t.map)) or "where isn't known yet"
    G:Print(before .. "|cffffd100" .. (t.lineTitle or titleOf(q)) .. "|r: " .. what .. ".")
end
local function near(t)
    local cont, px, py = Geo.Player()
    local c, wx, wy = Geo.ToWorld(t.map, t.x, t.y)
    return c and c == cont and px and Geo.Dist(px, py, wx, wy) < NEAR
end

function Follow:Check(last)
    local g = goal()
    if not g then return end
    local q = g.qid
    local t = questTarget(q)
    if not t then return end
    local before = "Next: "
    if t.step == "done" then
        before = titleOf(q) .. " done. Next in this line: "
        local n, nt = nextOf(q)
        if not n then
            local a = ns.Guide:Active()
            if a and a.target and a.target.goal == q then ns.Guide:Stop("arrived") end
            self:Ended()
            G:Print(titleOf(q) .. " done.")
            return
        end
        q, t = n, nt
    elseif keyOf(q, t) == g.key then return
    elseif t.step == "pick up" and g.step ~= "pick up" and (t.line or q) == g.on then
        -- you had it and it's back at its giver: abandoned, or a repeatable one handed in. Not sent there again
        if last then
            ns.Guide:Stop("arrived")
            self:Ended()
        end
        return
    end
    if t.later then                          -- a level, a reputation: say so, no arrow to a giver who won't offer it (Sol)
        ns.Guide:Stop("arrived")
        self:Started({ goal = q })
        G:Print(before .. "|cffffd100" .. (t.lineTitle or titleOf(q)) .. "|r, not yet: " .. t.later .. ".")
        return
    end
    if t.map and not near(t) then
        questRoute(q, titleOf(q), t)         -- (Started keeps the new goal and step)
    else
        ns.Guide:Stop("arrived")             -- the old arrow is for a step you've done
        self:Started({ goal = q })
    end
    say(q, t, before)
end

-- The log and the "done" flag settle a moment after the event: looked at once after it, and once more
local waiting, more = false, false
local function soon()
    if not goal() then return end
    if waiting then more = true return end
    waiting, more = true, false
    C_Timer.After(1, function() Follow:Check() end)
    C_Timer.After(3, function()
        waiting = false
        Follow:Check(not more)
        if more then soon() end              -- another quest event meanwhile: look again after that one
    end)
end
local ev = CreateFrame("Frame")
ev:RegisterEvent("QUEST_ACCEPTED")
ev:RegisterEvent("QUEST_TURNED_IN")
ev:RegisterEvent("QUEST_REMOVED")
if ev.RegisterUnitEvent then ev:RegisterUnitEvent("UNIT_QUEST_LOG_CHANGED", "player") end
ev:SetScript("OnEvent", soon)
end

----------------------------------------------------------------------
-- The card (the user, 2026-12-19: "instead of it immediately starting a route, maybe i search something, i click on it,
-- it pops up a box about the relevant information, and in that box i can click then a button that says route to").
-- What it is, where it comes from, what stands in the way, and a Route button per place. Plain places (a mailbox,
-- coordinates, a friend, a recent one) still go at once; so does a right-click on any result.
--   S:About(result) -> { name, kind, item, text = { { words, r, g, b, right } }, head, spots = { { name, sub, go, map, x, y, more } } }
----------------------------------------------------------------------
do
local FAST = { coords = true, unit = true, friend = true, obj = true }
local SPOTS, LINES = 8, 18      -- itemSpots: at most 2 vendors, 2 quests, 3 bosses, 1 mob

local function VQ() return rawget(_G, "VoidQuest") end
local function VD() local d = rawget(_G, "VoidDungeon"); return d and d.DropsOf and d or nil end
local function plain(v) if issecretvalue and issecretvalue(v) then return nil end return v end

local function start(t)
    ns.Guide:Start(t)
    if WorldMapFrame and WorldMapFrame:IsShown() and t.map then WorldMapFrame:SetMapID(t.map) end
end

local function coin(c)
    if not c or c <= 0 then return nil end
    local f = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or _G.GetCoinTextureString
    if f then return f(c) end
    local g, s = math.floor(c / 10000), math.floor(c / 100) % 100
    return (g > 0 and (g .. "g ") or "") .. (s > 0 and (s .. "s ") or "") .. (c % 100 > 0 and (c % 100 .. "c") or "")
end

-- the nearest of { {map, x, y}, ... }
local function nearestOf(at)
    local cont, px, py = Geo.Player()
    local best, bestD
    for _, e in ipairs(at or {}) do
        local c, wx, wy = Geo.ToWorld(e[1], e[2], e[3])
        local d = (c and c == cont and px and wx) and Geo.Dist(px, py, wx, wy) or (c and 1e7 or 2e7)
        if not bestD or d < bestD then best, bestD = e, d end
    end
    return best
end

-- where you are with a quest, in words: text, r, g, b
local function questState(qid)
    local vq = VQ()
    if not (vq and qid) then return nil end
    if safeCall(C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted, qid) then return "You've done this quest", 0.6, 0.6, 0.6 end
    if safeCall(C_QuestLog and C_QuestLog.GetLogIndexForQuestID, qid) then
        if safeCall(C_QuestLog.IsComplete, qid) then return "Ready to turn in", 0.4, 1, 0.4 end
        return "In your quest log", 1, 0.82, 0
    end
    if vq.Forever and vq.Forever.Rule then
        local ok, st, why = pcall(vq.Forever.Rule, vq.Forever, qid)
        if ok and st == "later" and why then return "Not yet: " .. why, 1, 0.5, 0.25 end
        if ok and st == "never" and why then return "Not for you: " .. why, 1, 0.35, 0.35 end
    end
    local lv = vq.Forever and safeCall(vq.Forever.KnownLevel, vq.Forever, qid) or 0
    if type(lv) == "number" and lv >= (UnitLevel("player") or 60) + 5 then return "Level " .. lv .. ": high for you", 1, 0.5, 0.25 end
    return "You can take it now", 0.4, 1, 0.4
end

-- every place an item comes from, as far as our data goes: vendors, quests, bosses, normal mobs
local function itemSpots(item, name)
    local out = {}
    local e = ns.Goods and ns.Goods:Get(item)
    for i, v in ipairs(e and e.vendors or {}) do
        if i > 2 then
            out[#out].sub = out[#out].sub .. ("  (+%d more)"):format(#e.vendors - 2)
            break
        end
        local price = v.note or coin(e.buy)
        out[#out + 1] = { name = "Sold by " .. v.name, map = v.map, x = v.x, y = v.y,
            sub = Geo.MapName(v.map) .. (price and (" · " .. price) or "") .. (v.limited and " · limited stock" or ""),
            go = function() ns.Goods:GoVendor(v, name) end }
    end
    local fac = G:FactionLetter()
    -- the quests that give it, the one you can take first (the Supply Bag has four, one per Argent Dawn standing)
    local quests = {}
    for i, r in ipairs(ns.QREWARDS or {}) do
        if r[2] == item and (r[6] == "" or fac == "" or r[6] == fac) then
            local st = questState(r[4]) or ""
            local rank = (st:find("^In your") or st:find("^Ready")) and 0 or st:find("^You can") and 1 or st:find("^Not for") and 4
                or st:find("^You've done") and 5 or st == "" and 2 or 3
            quests[#quests + 1] = { r = r, rank = rank, i = i }
        end
    end
    table.sort(quests, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.i < b.i end)
    for nq, q in ipairs(quests) do
        local r = q.r
        do
            if nq <= 2 then
                local st = questState(r[4])
                local done = safeCall(C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted, r[4])
                local mine = safeCall(C_QuestLog and C_QuestLog.GetLogIndexForQuestID, r[4])
                local t = not done and questTarget(r[4])
                local line = t and t.line and t or nil      -- an earlier part first: Route goes there
                out[#out + 1] = { name = "Quest: " .. r[3], map = line and line.map or r[8],
                    x = line and line.x or r[9] / 10000, y = line and line.y or r[10] / 10000,
                    sub = "from " .. r[7] .. ", " .. Geo.MapName(r[8]) .. (r[5] > 0 and (" · level " .. r[5] .. "+") or "")
                        .. (r[11] == 1 and " · pick one" or "") .. (st and (" · " .. st) or "")
                        .. (line and (" · Route: to " .. line.name .. ", " .. Geo.MapName(line.map)) or ""),
                    more = VQ() and VQ().ForeverQuests and VQ().ForeverQuests[r[4]] and { kind = "quest", qid = r[4], name = r[3] } or nil,
                    go = not done and function()
                        -- already in your log: what's next for it (the objective, the turn-in), not its giver again
                        if (mine or line) and VQ() then go({ kind = "quest", qid = r[4], name = r[3] }) return end
                        start({ name = r[7], sub = r[3] .. " · reward: " .. name, map = r[8], x = r[9] / 10000, y = r[10] / 10000, npc = true, goal = r[4] })
                    end or nil }
            end
        end
    end
    local d = VD()
    local drops = {}
    for _, b in ipairs(d and safeCall(d.DropsOf, d, item) or {}) do drops[#drops + 1] = b end
    table.sort(drops, function(a, b)
        if (a.pct or 0) ~= (b.pct or 0) then return (a.pct or 0) > (b.pct or 0) end
        return a.boss < b.boss
    end)
    for i, b in ipairs(drops) do
        if i > 3 then
            out[#out].sub = out[#out].sub .. ("  (+%d more bosses)"):format(#drops - 3)
            break
        end
        local at = nearestOf(b.at)
        out[#out + 1] = { name = "Drops from " .. b.boss, boss = true, map = at and at[1], x = at and at[2], y = at and at[3],
            sub = b.dungeon .. (b.lv and (" (" .. b.lv .. ")") or "") .. ((b.pct or 0) > 0 and (" · %g%% chance"):format(b.pct) or "")
                .. (at and "" or " · entrance not known yet"),
            go = at and function()
                start({ name = b.dungeon .. " entrance", sub = name .. " · from " .. b.boss, map = at[1], x = at[2], y = at[3] })
            end or nil }
    end
    for i, m in ipairs(ns.DROPS and ns.DROPS[item] or {}) do
        if i > 1 then break end
        out[#out + 1] = { name = "Drops from " .. m[1], map = m[2], x = m[6], y = m[7],
            sub = ("%s · level %s · %g%% chance"):format(Geo.MapName(m[2]), m[3] == m[4] and m[3] or (m[3] .. "-" .. m[4]), m[5]),
            go = function() start({ name = m[1], sub = "drops " .. name, map = m[2], x = m[6], y = m[7], npc = true }) end }
    end
    return out
end

-- the item's own tooltip, line by line (its name left out); false while the game is still loading it
local function itemText(item)
    local data = C_TooltipInfo and safeCall(C_TooltipInfo.GetItemByID, item)
    local lines = type(data) == "table" and data.lines
    local first = lines and lines[1] and plain(lines[1].leftText)
    if not first or first == RETRIEVING_ITEM_INFO then return false end
    local out = {}
    for i, l in ipairs(lines) do
        local t, right = plain(l.leftText), plain(l.rightText)
        if i > 1 and type(t) == "string" and t:gsub("%s", "") ~= "" and #out < LINES then
            local c = l.leftColor
            out[#out + 1] = { t, c and c.r or 1, c and c.g or 1, c and c.b or 1, type(right) == "string" and right ~= "" and right or nil }
        end
    end
    return out
end

local function itemAbout(r, kind)
    local q = C_Item.GetItemQualityByID and safeCall(C_Item.GetItemQualityByID, r.item)
    if not q then
        local d = VD()
        if d and d.LootInfo then
            local ok, _, dq = pcall(d.LootInfo, d, r.item)
            if ok then q = dq end
        end
    end
    local c = plain(q) and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    local text = itemText(r.item)
    local a = { name = r.name, color = c, kind = kind, item = r.item, loading = text == false,
                text = text or { { "The game is still loading this item...", 0.6, 0.6, 0.6 } },
                head = "Where to get it", spots = itemSpots(r.item, r.name) }
    if #a.spots == 0 then a.head = "Where it comes from isn't in our data yet." end
    return a
end

-- what a quest asks for, from its mobs and objects: "Kill: A, B" ...
local DOES = { { "k", "Kill" }, { "c", "Kill" }, { "d", "Get it from" }, { "r", "Get it from" }, { "o", "Find" }, { "u", "Use your item on" } }
local function questWork(vq, qid)
    local by, seen = {}, {}
    for _, ref in ipairs(vq.ForeverMobs and vq.ForeverMobs[qid] or {}) do
        local n = vq.ForeverMobNames and vq.ForeverMobNames[ref[2]]
        for _, d in ipairs(DOES) do
            if d[1] == ref[1] and n and not seen[d[2] .. n] then
                seen[d[2] .. n] = true
                by[d[2]] = by[d[2]] or {}
                table.insert(by[d[2]], n)
            end
        end
    end
    local out, did = {}, {}
    for _, d in ipairs(DOES) do
        local l = by[d[2]]
        if l and not did[d[2]] then
            did[d[2]] = true
            local more = #l - 4
            out[#out + 1] = d[2] .. ": " .. table.concat(l, ", ", 1, math.min(4, #l)) .. (more > 0 and (" and " .. more .. " more") or "")
        end
    end
    return out
end

local function questAbout(r)
    local vq, qid = VQ(), r.qid
    if not vq then return { name = r.name, kind = "Quest", text = {}, spots = {} } end
    local F, St = vq.Forever, vq.Starts
    local a = { name = r.name, color = { r = 1, g = 0.82, b = 0 }, text = {}, head = "Where to go", spots = {} }
    local function add(t, cr, cg, cb)
        if type(t) == "string" and t ~= "" then a.text[#a.text + 1] = { t, cr or 0.85, cg or 0.85, cb or 0.88 } end
    end
    local lv = F and safeCall(F.KnownLevel, F, qid) or 0
    local info = vq.ForeverQuests and vq.ForeverQuests[qid] or {}
    local zone = vq.ForeverNames and (vq.ForeverNames[info[2] or 0] or vq.ForeverNames[info[9] or 0])
    a.kind = "Quest" .. ((type(lv) == "number" and lv > 0) and (" · level " .. lv) or "") .. (zone and (" · " .. zone) or "")
    add(questState(qid))
    -- what to do: your log's own words, else what our data knows
    local inLog = safeCall(C_QuestLog and C_QuestLog.GetLogIndexForQuestID, qid)
    local said
    if inLog then
        for _, o in ipairs(safeCall(C_QuestLog.GetQuestObjectives, qid) or {}) do
            local t = plain(o.text)
            if type(t) == "string" and t ~= "" then
                said = true
                add("- " .. t, o.finished and 0.5 or 1, o.finished and 0.8 or 1, o.finished and 0.5 or 1)
            end
        end
    end
    if not said then for _, l in ipairs(questWork(vq, qid)) do add("- " .. l, 1, 1, 1) end end
    local how = vq.ForeverHow and vq.ForeverHow[qid]
    if how and how.f then add("Where it comes from: " .. how.f) end
    local dn = VD() and VD().DungeonOfQuest and safeCall(VD().DungeonOfQuest, VD(), qid)
    if dn then add("Inside the dungeon: " .. dn, 0.55, 0.8, 1) end
    local rew = F and F.RewardText and safeCall(F.RewardText, F, qid)
    if rew then add("Reward: " .. rew, 0.4, 1, 0.4) end
    local rep = {}
    for id, n in tostring(info[12] or ""):gmatch("(%d+):(%-?%d+)") do
        local who = vq.ForeverFactions and vq.ForeverFactions[tonumber(id)]
        if who and tonumber(n) > 0 and #rep < 3 then rep[#rep + 1] = "+" .. n .. " " .. who end
    end
    if #rep > 0 then add("Reputation: " .. table.concat(rep, ", "), 0.55, 0.65, 1) end
    local steps = F and F.ChainSteps and safeCall(F.ChainSteps, F, qid)
    if type(steps) == "table" and #steps > 0 then
        add("First you have to do:", 1, 0.5, 0.25)
        for i, l in ipairs(steps) do if i <= 4 then add("   " .. l) end end
        if #steps > 4 then add(("   ...and %d more"):format(#steps - 4)) end
    end
    local Wo = vq.Worth
    local worth = Wo and Wo.Lines and safeCall(Wo.Lines, Wo, qid)
    for _, l in ipairs(type(worth) == "table" and worth or {}) do add(l) end
    -- the places: what's next for you on top
    local done = safeCall(C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted, qid)
    local ready = inLog and safeCall(C_QuestLog.IsComplete, qid)
    local function spot(label, who, m, x, y, npc, extra)
        if not (m and x and y) then return end
        a.spots[#a.spots + 1] = { name = label .. ": " .. who, sub = Geo.MapName(m), map = m, x = x, y = y,
            go = function()
                local t = { name = who, sub = r.name .. " · " .. label:lower(), map = m, x = x, y = y, npc = npc, qname = r.name, goal = qid }
                for k, v in pairs(extra or {}) do t[k] = v end
                start(t)
            end }
    end
    -- an earlier part of its line comes first: that one on top, its name opens its own card
    local function line()
        local t = questTarget(qid)
        if not (t and t.line) then return end
        local step = { kind = "quest", qid = t.line, name = t.lineTitle }
        a.spots[#a.spots + 1] = { name = "Next for you: " .. t.lineTitle, map = t.map, x = t.x, y = t.y, more = step,
            sub = (t.step == "turn in" and "turn in to " or t.step == "pick up" and "pick up from " or "") .. (t.name and (t.name .. ", ") or "")
                .. Geo.MapName(t.map),
            go = function() go({ kind = "quest", qid = qid, name = r.name }) end }
    end
    local function pick()
        local s = St and safeCall(St.Get, St, qid)
        if s then spot("Pick up", safeCall(St.Giver, St, qid) or "quest giver", s.m, s.x, s.y, s.how ~= "object") end
    end
    local function work()
        local first = firstStep(vq, qid)
        if first and first.map then spot("Do first", first.name or "first step", first.map, first.x, first.y, nil, { stepOf = first.stepOf }) end
        local o = nearestObjective(vq, qid)
        local at = not o and dn and VD().EntranceOf and nearestOf(safeCall(VD().EntranceOf, VD(), dn))
        if o then spot("Do it", o.name or "objective", o.map, o.x, o.y)
        elseif at then spot("Do it", dn .. " entrance", at[1], at[2], at[3])
        else
            local g = inLog and gameSpot(qid)
            if g then spot("Do it", "quest area", g.map, g.x, g.y)
            else add("Where to do it isn't in our data yet.", 0.6, 0.6, 0.6) end
        end
    end
    local function turnin()
        local t = St and safeCall(St.TurninSpot, St, qid)
        if t then spot("Turn in", safeCall(St.Turnin, St, qid) or "turn-in", t.m, t.x, t.y, true) end
    end
    if ready then turnin() elseif inLog then work(); turnin() elseif not done then line(); pick(); work(); turnin() end
    if #a.spots == 0 then a.head = done and "Nothing left to do here." or "Where it starts isn't in our data yet." end
    return a
end

local function creatureAbout(r)
    local a = { name = r.name, kind = (r.sub and r.sub ~= "") and r.sub or (r.kind == "rare" and "Rare" or "NPC"), text = {},
                head = "Where to go", spots = {} }
    if r.kind == "rare" then a.color = { r = 1, g = 0.38, b = 0.38 } end
    local function add(t, cr, cg, cb) a.text[#a.text + 1] = { t, cr or 0.85, cg or 0.85, cb or 0.88 } end
    -- what they sell: seen in their shop, else the vendor list (Places.lua: it goes by the NPC's place in the list)
    local seen
    for _, s in pairs(VoidGPSDB and VoidGPSDB.stock or {}) do
        if type(s) == "table" and s.name == r.name and s.map == r.map then
            local names, total = {}, 0
            for item in pairs(s.items or {}) do
                total = total + 1
                local n = ns.GOODS and ns.GOODS[item] and ns.GOODS[item][1] or safeCall(C_Item.GetItemNameByID, item)
                if type(n) == "string" and plain(n) then names[#names + 1] = n end
            end
            table.sort(names)
            if #names > 0 then
                seen = true
                local n = math.min(6, #names)
                add("Sells: " .. table.concat(names, ", ", 1, n) .. (total > n and (" and %d more"):format(total - n) or ""))
            end
        end
    end
    local x4, y4 = math.floor((r.x or 0) * 10000 + 0.5), math.floor((r.y or 0) * 10000 + 0.5)
    for idx, n in ipairs(not seen and ns.NPCS or {}) do
        if n[1] == r.name and n[3] == r.map and n[4] == x4 and n[5] == y4 then
            local names, total = {}, 0
            for tok in (ns.SELLS and ns.SELLS[idx] or ""):gmatch("[^,]+") do
                local g = ns.GOODS and ns.GOODS[tonumber(tok:match("^%d+"))]
                if g then
                    total = total + 1
                    if #names < 6 then names[#names + 1] = g[1] end
                end
            end
            if total > 0 then
                add("Sells: " .. table.concat(names, ", ") .. (total > #names and (" and %d more"):format(total - #names) or ""))
            end
            break
        end
    end
    -- quests they start that are still open to you
    local vq = VQ()
    if vq and vq.ForeverSeed and vq.Forever and vq.ForeverQuests then
        local list = {}
        for qid, s in pairs(vq.ForeverSeed) do
            local q = type(s) == "table" and s.giver == r.name and vq.ForeverQuests[qid]
            if q and safeCall(vq.Forever.Eligible, vq.Forever, q)
                and not safeCall(C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted, qid) then
                list[#list + 1] = q[1]
            end
        end
        table.sort(list)
        if #list > 0 then
            add("Starts: " .. table.concat(list, ", ", 1, math.min(5, #list)) .. (#list > 5 and (" and %d more"):format(#list - 5) or ""), 1, 0.82, 0)
        end
    end
    a.spots[1] = { name = r.name, sub = Geo.MapName(r.map), map = r.map, x = r.x, y = r.y, go = function() go(r) end }
    return a
end

function S:About(r)
    if not r then return nil end
    if r.item and (r.kind == "item" or r.kind == "reward" or r.kind == "drop") then
        return itemAbout(r, r.kind == "item" and "Sold by a vendor" or r.kind == "reward" and "Quest reward" or "Boss drop")
    end
    if r.kind == "quest" then return questAbout(r) end
    if r.kind == "npc" or r.kind == "rare" then return creatureAbout(r) end
    local a = { name = r.name, kind = r.sub, text = {}, head = "Where to go", spots = {} }
    if r.kind == "zone" then
        a.kind = "Zone"
        local ok, lo, hi = pcall(C_Map.GetMapLevels, r.map)
        if ok and type(lo) == "number" and lo > 0 then a.text[1] = { ("Level %d-%d"):format(lo, hi or lo), 1, 1, 1 } end
    elseif r.kind == "place" then
        a.kind = "Place"
        local who = {}
        for _, p in ipairs(r.people or {}) do
            if #who < 10 then who[#who + 1] = p.name .. ((p.sub and p.sub ~= "") and (" (" .. p.sub .. ")") or "") end
        end
        if #who > 0 then
            a.text[1] = { "Here: " .. table.concat(who, ", ") .. (#r.people > #who and (" and %d more"):format(#r.people - #who) or ""), 0.85, 0.85, 0.88 }
        end
    elseif r.kind == "raid" then
        a.kind = "Raid"
        if not r.map then a.head = "The entrance isn't known yet, so there's no route to it."; return a end
    end
    a.spots[1] = { name = r.kind == "node" and "The nearest spot" or r.kind == "raid" and "The entrance" or r.name,
        sub = r.map and Geo.MapName(r.map) or (r.sub or ""), map = r.map, x = r.x, y = r.y, go = function() go(r) end }
    return a
end

----------------------------------------------------------------------
-- how it looks
----------------------------------------------------------------------
local card
local W = 360
local function button(parent, w, label, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, 20)
    b.bg = b:CreateTexture(nil, "BACKGROUND"); b.bg:SetAllPoints(); b.bg:SetColorTexture(0, 0.32, 0.45, 1)
    b.t = b:CreateFontString(nil, "OVERLAY"); b.t:SetFont(FONT, 11, ""); b.t:SetPoint("CENTER"); b.t:SetText(label)
    b:SetScript("OnEnter", function(s) s.bg:SetColorTexture(0, 0.5, 0.7, 1) end)
    b:SetScript("OnLeave", function(s) s.bg:SetColorTexture(0, 0.32, 0.45, 1) end)
    b:SetScript("OnClick", onClick)
    return b
end

local function text(parent, size, r, g, b)
    local t = parent:CreateFontString(nil, "OVERLAY")
    t:SetFont(FONT, size, ""); t:SetJustifyH("LEFT"); t:SetTextColor(r or 1, g or 1, b or 1)
    return t
end

local function build()
    local f = CreateFrame("Frame", "VoidGPSCard", UIParent)
    card = f
    f:SetSize(W, 120)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetPoint("TOP", UIParent, "TOP", 0, -120)
    local bg = f:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(0.04, 0.04, 0.06, 0.97)
    local edge = f:CreateTexture(nil, "BORDER")
    edge:SetPoint("TOPLEFT"); edge:SetPoint("BOTTOMLEFT"); edge:SetWidth(2); edge:SetColorTexture(A[1], A[2], A[3], 1)
    f.icon = CreateFrame("Button", nil, f)
    f.icon:SetSize(32, 32); f.icon:SetPoint("TOPLEFT", 12, -10)
    f.icon.t = f.icon:CreateTexture(nil, "ARTWORK"); f.icon.t:SetAllPoints()
    f.icon:SetScript("OnEnter", function(s)     -- the real tooltip: your other addons' lines and the comparison
        if not f.item then return end
        GameTooltip:SetOwner(s, "ANCHOR_LEFT"); GameTooltip:SetItemByID(f.item); GameTooltip:Show()
    end)
    f.icon:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.icon:SetScript("OnClick", function()      -- shift-click links it, ctrl-click tries it on
        local link = f.item and select(2, C_Item.GetItemInfo(f.item))
        if link and IsModifiedClick and IsModifiedClick() and HandleModifiedItemClick then HandleModifiedItemClick(link) end
    end)
    f.title = text(f, 14); f.title:SetWordWrap(false)
    f.kind = text(f, 10, 0.6, 0.6, 0.66); f.kind:SetWordWrap(false)
    f.kind:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -3)   -- widths, not a RIGHT anchor: that pins the height too
    f.head = text(f, 11, A[1], A[2], A[3])
    f.way = text(f, 10, 0.6, 0.6, 0.66)
    local x = CreateFrame("Button", nil, f)
    x:SetSize(18, 18); x:SetPoint("TOPRIGHT", -5, -5)
    x.t = text(x, 12, 0.6, 0.6, 0.66); x.t:SetPoint("CENTER"); x.t:SetText("x")
    x:SetScript("OnEnter", function() x.t:SetTextColor(1, 0.4, 0.4) end)
    x:SetScript("OnLeave", function() x.t:SetTextColor(0.6, 0.6, 0.66) end)
    x:SetScript("OnClick", function() f:Hide() end)
    f.lines, f.rights, f.rows = {}, {}, {}
    f:SetScript("OnHide", function() f.waiting = nil end)
    -- an item the game was still loading: drawn once more when it arrives (only that one item)
    f:RegisterEvent("ITEM_DATA_LOAD_RESULT")
    f:SetScript("OnEvent", function(_, _, id, ok)
        if not f.waiting or id ~= f.waiting then return end
        f.waiting = nil
        if ok and f:IsShown() and f.result then S:ShowCard(f.result, true) end
    end)
    if ns.Move then ns.Move(f, { db = function() return VoidGPSDB end, key = "card" }) end
    if UISpecialFrames then table.insert(UISpecialFrames, "VoidGPSCard") end   -- Esc closes it
    f:Hide()
end

local function spotRow(i)
    local r = card.rows[i]
    if r then return r end
    r = CreateFrame("Button", nil, card)
    r.name = text(r, 11); r.name:SetWordWrap(false)
    r.name:SetPoint("TOPLEFT", 0, -2); r.name:SetWidth(W - 24 - 64)
    r.sub = text(r, 10, 0.62, 0.62, 0.68)
    r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2); r.sub:SetWidth(W - 24 - 64)
    r.b = button(r, 56, "Route", function()
        local s = r.spot
        card:Hide()
        if s and s.go then s.go() end
    end)
    r.b:SetPoint("TOPRIGHT", 0, -3)
    -- a quest's line opens the quest's own card
    r:SetScript("OnClick", function() if r.spot and r.spot.more then GameTooltip:Hide(); S:ShowCard(r.spot.more) end end)
    r:SetScript("OnEnter", function()
        if r.spot and r.spot.more then
            r.name:SetTextColor(A[1], A[2], A[3])
            GameTooltip:SetOwner(r, "ANCHOR_TOP"); GameTooltip:SetText("Click: more about this quest", 1, 1, 1); GameTooltip:Show()
        end
    end)
    r:SetScript("OnLeave", function() r.name:SetTextColor(1, 1, 1); GameTooltip:Hide() end)
    card.rows[i] = r
    return r
end

function S:ShowCard(r, again)
    local a = self:About(r)
    if not a then return end
    if not card then build() end
    local f = card
    f.result, f.item = r, a.item
    f.waiting = nil
    if a.loading and not again and C_Item.RequestLoadItemDataByID then
        f.waiting = a.item
        C_Item.RequestLoadItemDataByID(a.item)
    end
    f.icon:SetShown(a.item ~= nil)
    if a.item then f.icon.t:SetTexture(C_Item.GetItemIconByID and C_Item.GetItemIconByID(a.item) or 134400) end
    f.title:ClearAllPoints()
    f.title:SetPoint("TOPLEFT", a.item and 52 or 12, -12)
    f.title:SetWidth(W - (a.item and 52 or 12) - 28); f.kind:SetWidth(W - (a.item and 52 or 12) - 12)
    f.title:SetText(a.name or "?")
    local c = a.color
    f.title:SetTextColor(c and c.r or 1, c and c.g or 1, c and c.b or 1)
    f.kind:SetText(a.kind or "")
    local y = 50
    for i = 1, math.max(#a.text, #f.lines) do
        local t = i <= LINES and a.text[i] or nil
        local l = f.lines[i]
        if t then
            if not l then
                l = text(f, 11); l:SetSpacing(1)
                f.lines[i] = l
                f.rights[i] = text(f, 11); f.rights[i]:SetJustifyH("RIGHT")
            end
            l:ClearAllPoints()
            l:SetPoint("TOPLEFT", 12, -y)
            l:SetWidth(W - 24 - (t[5] and 90 or 0))
            l:SetText(t[1]); l:SetTextColor(t[2], t[3], t[4]); l:Show()
            f.rights[i]:ClearAllPoints(); f.rights[i]:SetPoint("TOPRIGHT", -12, -y)
            f.rights[i]:SetText(t[5] or ""); f.rights[i]:Show()
            y = y + math.max(12, l:GetStringHeight() or 12) + 3
        elseif l then
            l:Hide(); f.rights[i]:Hide()
        end
    end
    y = y + 6
    f.head:ClearAllPoints(); f.head:SetPoint("TOPLEFT", 12, -y); f.head:SetWidth(W - 24); f.head:SetText(a.head or "")
    y = y + math.max(12, f.head:GetStringHeight() or 12) + 4
    for i = 1, math.max(#a.spots, #f.rows) do
        local s = i <= SPOTS and a.spots[i] or nil
        if s then
            local row = spotRow(i)
            row.spot = s
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 12, -y); row:SetWidth(W - 24)
            row.name:SetText(s.name .. (s.more and "  |cff00c7ff...|r" or "")); row.name:SetTextColor(1, 1, 1)
            row.sub:SetText(s.sub or "")
            row.b:SetShown(s.go ~= nil)
            local h = 18 + math.max(10, row.sub:GetStringHeight() or 10) + 6
            row:SetHeight(h); row:Show()
            y = y + h
        elseif f.rows[i] then
            f.rows[i]:Hide()
        end
    end
    -- the trip to the first one, in words
    local s1
    for _, s in ipairs(a.spots) do if s.go and s.map then s1 = s break end end
    local way, cost
    if s1 and s1.map and s1.x and G.DescribeRoute then
        local ok, t, sec = pcall(G.DescribeRoute, G, { name = s1.name, map = s1.map, x = s1.x, y = s1.y })
        if ok then way, cost = t, sec end
    end
    if way and type(cost) == "number" then way = way .. (" (about %d min)"):format(math.max(1, math.ceil(cost / 60))) end
    f.way:ClearAllPoints(); f.way:SetPoint("TOPLEFT", 12, -y - 2); f.way:SetWidth(W - 24)
    f.way:SetText(way and ((#a.spots > 1 and s1 == a.spots[1] and "To the first: " or "Getting there: ") .. way) or "")
    if way then y = y + (f.way:GetStringHeight() or 10) + 4 end
    f:SetHeight(y + 10)
    f:Show()
end

-- a result was picked: its card, or straight there for a plain place / a right-click
function S:Pick(r, now)
    if not r then return end
    if now or not r.kind or FAST[r.kind] then go(r) else self:ShowCard(r) end
end
end

-- Read-only hooks for the all-in-one VoidHub window (2026-11-24): the hub's GPS page searches with S:Find and
-- opens the same card this box does. Nothing here changes the box.
S.Hub = { Go = function(r) S:Pick(r) end, MapName = Geo.MapName, Yards = Geo.Yards, MAX = MAX }
