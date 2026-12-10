-- SimpleSR - LootTracker.lua
-- Detects reserved drops on LOOT_OPENED, runs roll sessions and parses /roll
-- results from CHAT_MSG_SYSTEM. Also contains the /sr test simulation.

local addonName, ns = ...

local GetNumLootItems = GetNumLootItems
local GetLootSlotLink = GetLootSlotLink
local GetLootSlotInfo = GetLootSlotInfo
local GetLootMethod = GetLootMethod
local UnitIsUnit = UnitIsUnit
local UnitName = UnitName
local IsRaidLeader = IsRaidLeader
local IsPartyLeader = IsPartyLeader
local tinsert, tremove, sort, concat, wipe = table.insert, table.remove, table.sort, table.concat, wipe
local pairs, ipairs, tonumber, tostring = pairs, ipairs, tonumber, tostring
local format = string.format

ns.queue = {}     -- upcoming roll sessions
ns.session = nil  -- current roll session

local announcedLoot = {} -- [signature] = time()
local DEDUPE_SECONDS = 30 * 60

-- Roll message pattern from the localized global string -------------------------------
local ROLL_PATTERN
do
    local p = RANDOM_ROLL_RESULT or "%s rolls %d (%d-%d)"
    p = p:gsub("%%%d%$", "%%")                         -- "%1$s" -> "%s"
    p = p:gsub("([%(%)%.%[%]%*%+%-%?%^%$])", "%%%1")    -- escape magic characters
    p = p:gsub("%%s", "(.+)")
    p = p:gsub("%%d", "(%%d+)")
    ROLL_PATTERN = "^" .. p .. "$"
end

local function RollUIUpdate()
    if ns.RollUI_Update then ns.RollUI_Update() end
end

local function Out(session, msg, channel)
    ns.Announce(msg, channel, session and session.test)
end

-- Who may announce ---------------------------------------------------------------------
function ns.CanAnnounceLoot()
    if not ns.db.settings.onlyWhenLootMaster then return true end
    if not ns.InGroup() then return true end
    local method, partyMaster, raidMaster = GetLootMethod()
    if method == "master" then
        if ns.InRaid() then
            return raidMaster ~= nil and UnitIsUnit("raid" .. raidMaster, "player")
        end
        return partyMaster == 0
    end
    if ns.InRaid() then return IsRaidLeader() and true or false end
    return IsPartyLeader() and true or false
end

-- Helpers --------------------------------------------------------------------------------
-- Unique reserver names (display) and stack counts {key = count}, minus excluded keys.
local function ReserverInfo(itemID, reserves, exclude)
    local names, counts = {}, {}
    for _, p in ipairs(reserves[itemID] or {}) do
        local k = ns.NameKey(p)
        if k and not (exclude and exclude[k]) then
            if not counts[k] then
                counts[k] = 0
                tinsert(names, ns.NormName(p))
            end
            counts[k] = counts[k] + 1
        end
    end
    return names, counts
end

local function NamesWithStacks(names, counts)
    local out = {}
    for _, n in ipairs(names) do
        local c = counts[ns.NameKey(n)] or 1
        tinsert(out, c > 1 and format("%s(x%d)", n, c) or n)
    end
    return concat(out, ", ")
end

local function RecordAward(session, winner, roll, kind)
    if session.test then return end
    ns.AddHistory({
        itemLink = session.link,
        itemID = session.itemID,
        winner = winner,
        roll = roll,
        kind = kind,
    })
    if kind ~= "HR" and ns.db.settings.removeOnWin then
        -- the reserve is consumed, but still counts as a used SR for this raid
        -- stacked SRs on this item are all spent by the win
        local spent = ns.RemoveReserve(winner, session.itemID, true, session.source.reserves)
        if spent > 0 then
            ns.AddWon(winner, spent, session.itemID)
            ns.Print("%s spent %d SR(s) on %s - %d SR(s) left.", winner, spent, session.link,
                math.max(0, ns.GetLeft(winner)))
        end
    end
    ns.Refresh()
end

-- Loot handling ---------------------------------------------------------------------------
-- items: array of { link, itemID, quality }
-- opts:  { reserves = tbl, hardReserves = tbl, test = bool }
function ns.HandleLoot(items, opts)
    opts = opts or {}
    local source = {
        reserves = opts.reserves or ns.db.reserves,
        hardReserves = opts.hardReserves or ns.db.hardReserves,
    }
    local test = opts.test

    -- Group identical items (e.g. two copies of a token)
    local order, byID = {}, {}
    for _, it in ipairs(items) do
        if not byID[it.itemID] then
            byID[it.itemID] = { link = it.link, itemID = it.itemID, quality = it.quality, copies = 0 }
            tinsert(order, it.itemID)
        end
        byID[it.itemID].copies = byID[it.itemID].copies + 1
    end

    local queuedAny = false
    for _, id in ipairs(order) do
        local g = byID[id]
        local copies = g.copies
        local link = g.link
        local exclude = {} -- players already awarded a copy from this loot
        local baseSession = { itemID = id, link = link, test = test, source = source, exclude = exclude }

        -- Hard reserve: first copy goes to the HR holder
        local hr = source.hardReserves[id]
        if hr then
            Out(baseSession, format("%s is HARD RESERVED for %s.", link, hr))
            RecordAward(baseSession, hr, nil, "HR")
            exclude[ns.NameKey(hr)] = true
            copies = copies - 1
        end

        if copies > 0 then
            local names, counts = ReserverInfo(id, source.reserves, exclude)
            if #names == 0 then
                if hr == nil then
                    Out(baseSession, format("%s - no soft reserves. MS > OS roll.", link))
                end
                for _ = 1, copies do
                    tinsert(ns.queue, { itemID = id, link = link, kind = "OPEN", test = test,
                        source = source, exclude = exclude, state = "pending", rolls = {} })
                    queuedAny = true
                end
            elseif #names <= copies then
                -- Enough copies for everyone who reserved it: direct awards
                for _, n in ipairs(names) do
                    Out(baseSession, format("%s - SR by %s: awarded to %s.", link, n, n))
                    RecordAward(baseSession, n, nil, "SR")
                    exclude[ns.NameKey(n)] = true
                end
                for _ = 1, copies - #names do
                    Out(baseSession, format("%s - extra copy, MS > OS roll.", link))
                    tinsert(ns.queue, { itemID = id, link = link, kind = "OPEN", test = test,
                        source = source, exclude = exclude, state = "pending", rolls = {} })
                    queuedAny = true
                end
            else
                Out(baseSession, format("%s - SR by %s. Only reservers may roll.", link, NamesWithStacks(names, counts)))
                for _ = 1, copies do
                    tinsert(ns.queue, { itemID = id, link = link, kind = "SR", test = test,
                        source = source, exclude = exclude, state = "pending", rolls = {} })
                    queuedAny = true
                end
            end
        end
    end

    if (not ns.session or ns.session.state == "done") and #ns.queue > 0 then
        ns.session = tremove(ns.queue, 1)
    end
    if queuedAny and ns.db.settings.autoShowRollFrame and ns.RollUI_Show then
        ns.RollUI_Show()
    end
    RollUIUpdate()
end

local function OnLootOpened()
    if not ns.db or not ns.CanAnnounceLoot() then return end
    local s = ns.db.settings
    local items, links = {}, {}
    for slot = 1, GetNumLootItems() do
        local link = GetLootSlotLink(slot)
        if link then
            local id = tonumber(link:match("item:(%d+)"))
            local _, _, _, quality = GetLootSlotInfo(slot)
            quality = quality or 0
            if id then
                local reserved = ns.db.reserves[id] ~= nil or ns.db.hardReserves[id] ~= nil
                if reserved or quality >= s.minQuality then
                    tinsert(items, { link = link, itemID = id, quality = quality })
                    tinsert(links, link)
                end
            end
        end
    end
    if #items == 0 then return end

    -- Don't re-announce the same corpse when the loot window is reopened.
    sort(links)
    local sig = concat(links, ";")
    local now = time()
    for k, t in pairs(announcedLoot) do
        if now - t > DEDUPE_SECONDS then announcedLoot[k] = nil end
    end
    if announcedLoot[sig] then return end
    announcedLoot[sig] = now

    ns.HandleLoot(items)
end

-- Roll sessions ----------------------------------------------------------------------------
function ns.StartRoll()
    local session = ns.session
    if not session then ns.Print("No item queued for rolling.") return end
    if session.state == "rolling" then ns.Print("Already rolling for %s.", session.link) return end

    wipe(session.rolls)
    session.used = {}
    session.winner, session.winRoll = nil, nil
    session.tieEligible, session.eligible = nil, nil

    if session.kind == "SR" then
        local names, counts = ReserverInfo(session.itemID, session.source.reserves, session.exclude)
        if #names == 0 then
            session.kind = "OPEN"
        else
            session.eligible = {}
            for k, c in pairs(counts) do
                session.eligible[k] = ns.db.settings.allowStacking and c or 1
            end
            session.names = names
            session.state = "rolling"
            Out(session, format("ROLL: %s - SR by %s. Reservers /roll now!", session.link,
                NamesWithStacks(names, counts)))
            RollUIUpdate()
            return
        end
    end

    if session.kind == "OPEN" then
        session.eligible = session.tieEligible
        session.names = nil
        session.state = "rolling"
        Out(session, format("ROLL: %s - MS = /roll, OS = /roll 99", session.link))
    end
    RollUIUpdate()
end

-- Begin a roll for an arbitrary item (e.g. from bags): /sr roll <item>
function ns.StartManualRoll(itemID, link)
    if ns.session and ns.session.state == "rolling" then
        ns.Print("Finish or cancel the current roll first (/sr end or /sr cancel).")
        return
    end
    link = link or ns.ItemChatText(itemID)
    local source = { reserves = ns.db.reserves, hardReserves = ns.db.hardReserves }
    local names = ReserverInfo(itemID, source.reserves)
    local session = { itemID = itemID, link = link, kind = (#names > 0) and "SR" or "OPEN",
        source = source, exclude = {}, state = "pending", rolls = {} }
    if ns.session then tinsert(ns.queue, 1, ns.session) end
    ns.session = session
    if ns.RollUI_Show then ns.RollUI_Show() end
    ns.StartRoll()
end

function ns.HandleRollMessage(msg)
    local session = ns.session
    if not session or session.state ~= "rolling" then return end
    local name, roll, minR, maxR = msg:match(ROLL_PATTERN)
    if not name then return end
    roll, minR, maxR = tonumber(roll), tonumber(minR), tonumber(maxR)
    local key = ns.NameKey(name)
    name = ns.NormName(name)
    if not key then return end

    -- eligibility
    if session.eligible and not session.eligible[key] then
        ns.Print("Ignored roll from %s: not eligible for %s.", name, session.link)
        return
    end

    -- bounds
    local isOS = false
    if minR ~= 1 then
        ns.Print("Ignored roll from %s: invalid range (%d-%d).", name, minR, maxR)
        return
    end
    if maxR ~= 100 then
        if session.kind == "OPEN" and not session.tieEligible and maxR == 99 then
            isOS = true
        else
            ns.Print("Ignored roll from %s: invalid range (%d-%d).", name, minR, maxR)
            return
        end
    end

    -- duplicates
    local allowed = (session.kind == "SR" and session.eligible) and session.eligible[key] or 1
    local used = session.used[key] or 0
    if used >= allowed then
        ns.Print("Ignored extra roll from %s (%d of %d allowed).", name, used + 1, allowed)
        return
    end
    session.used[key] = used + 1

    tinsert(session.rolls, { name = name, roll = roll, os = isOS })
    RollUIUpdate()
end

-- Rolls sorted best first: MS before OS, then by value. Only each player's best roll counts.
function ns.SortedRolls(session)
    session = session or ns.session
    if not session then return {} end
    local best = {}
    for _, r in ipairs(session.rolls) do
        local k = ns.NameKey(r.name)
        local b = best[k]
        if not b or (b.os and not r.os) or (b.os == r.os and r.roll > b.roll) then
            best[k] = r
        end
    end
    local list = {}
    for _, r in pairs(best) do tinsert(list, r) end
    sort(list, function(a, b)
        if a.os ~= b.os then return not a.os end
        if a.roll ~= b.roll then return a.roll > b.roll end
        return a.name < b.name
    end)
    return list
end

function ns.EndRoll()
    local session = ns.session
    if not session or session.state ~= "rolling" then
        ns.Print("No roll in progress.")
        return
    end
    local list = ns.SortedRolls(session)
    if #list == 0 then
        session.state = "pending"
        Out(session, format("No valid rolls for %s.", session.link))
        RollUIUpdate()
        return
    end

    local top = list[1]
    local tied = { top.name }
    for i = 2, #list do
        if list[i].roll == top.roll and list[i].os == top.os then
            tinsert(tied, list[i].name)
        end
    end

    if #tied > 1 then
        session.tieEligible = {}
        for _, n in ipairs(tied) do session.tieEligible[ns.NameKey(n)] = 1 end
        session.eligible = session.tieEligible
        session.used = {}
        wipe(session.rolls)
        Out(session, format("TIE on %s (%d) between %s - reroll now with /roll!",
            session.link, top.roll, concat(tied, ", ")))
        RollUIUpdate()
        return
    end

    session.state = "done"
    session.winner = top.name
    session.winRoll = top.roll
    local kind = session.kind == "SR" and "SR" or (top.os and "OS" or "MS")
    session.winKind = kind
    Out(session, format("%s won by %s (%s roll %d).", session.link, top.name, kind, top.roll))
    RecordAward(session, top.name, top.roll, kind)
    session.exclude[ns.NameKey(top.name)] = true
    RollUIUpdate()
end

function ns.CancelRoll()
    if not ns.session then ns.Print("No roll to cancel.") return end
    if ns.session.state == "rolling" then
        Out(ns.session, format("Roll for %s cancelled.", ns.session.link))
    end
    ns.NextItem()
end

function ns.NextItem()
    ns.session = tremove(ns.queue, 1)
    RollUIUpdate()
end

function ns.ClearQueue()
    wipe(ns.queue)
    ns.session = nil
    RollUIUpdate()
end

function ns.AnnounceWinner()
    local s = ns.session
    if not s or not s.winner then ns.Print("No winner to announce.") return end
    Out(s, format("Winner of %s: %s (%s roll %d). Congratulations!", s.link, s.winner, s.winKind or "", s.winRoll or 0))
end

function ns.WhisperWinner()
    local s = ns.session
    if not s or not s.winner then ns.Print("No winner to whisper.") return end
    ns.Whisper(format("You won %s with a roll of %d. Please trade/loot it from the master looter.",
        s.link, s.winRoll or 0), s.winner, s.test)
end

-- Events --------------------------------------------------------------------------------
ns.RegisterEvent("LOOT_OPENED", OnLootOpened)
ns.RegisterEvent("CHAT_MSG_SYSTEM", function(_, msg)
    if ns.db then ns.HandleRollMessage(msg) end
end)

-- /sr test ------------------------------------------------------------------------------
-- ICC 25 items used as mock drops (only displayed locally, nothing is sent to chat).
local TEST_ITEMS = {
    HR = 49623,     -- Shadowmourne
    SINGLE = 50363, -- Deathbringer's Will
    MULTI = 50730,  -- Glorenzelg, High-Blade of the Silver Hand
    OPEN = 50732,   -- Bloodsurge, Kel'Thuzad's Blade of Agony
}

function ns.RunTest()
    if ns.session and ns.session.state == "rolling" then
        ns.Print("Finish or cancel the current roll before running the test.")
        return
    end
    local me = ns.NormName(UnitName("player")) or "You"
    local reserves = {
        [TEST_ITEMS.SINGLE] = { me },
        [TEST_ITEMS.MULTI] = { "Testwarrior", "Testpaladin", "Testpaladin", me },
    }
    local hardReserves = { [TEST_ITEMS.HR] = "Raidleader" }

    local items = {}
    for _, key in ipairs({ "HR", "SINGLE", "MULTI", "OPEN" }) do
        local id = TEST_ITEMS[key]
        tinsert(items, { itemID = id, link = ns.ItemText(id), quality = 4 })
    end

    ns.Print("|cffffd100--- TEST: simulating a boss drop (output is local only) ---|r")
    -- Put test sessions in front of anything already queued
    local saved = {}
    if ns.session then tinsert(saved, ns.session) end
    for _, s in ipairs(ns.queue) do tinsert(saved, s) end
    wipe(ns.queue)
    ns.session = nil

    ns.HandleLoot(items, { reserves = reserves, hardReserves = hardReserves, test = true })
    for _, s in ipairs(saved) do tinsert(ns.queue, s) end
    if ns.RollUI_Show then ns.RollUI_Show() end
    RollUIUpdate()

    local testSession = ns.session
    local function Fake(name, roll, lo, hi)
        return function()
            if ns.session == testSession then
                ns.HandleRollMessage(format(RANDOM_ROLL_RESULT or "%s rolls %d (%d-%d)", name, roll, lo, hi))
            end
        end
    end

    ns.After(1.0, function()
        if ns.session == testSession then
            ns.StartRoll()
        end
    end)
    ns.After(1.8, Fake("Testwarrior", 64, 1, 100))
    ns.After(2.4, Fake("Outsider", 99, 1, 100))         -- not a reserver: ignored
    ns.After(3.0, Fake("Testpaladin", 72, 1, 100))
    ns.After(3.6, Fake("Testpaladin", 88, 1, 100))      -- 2nd stacked SR: accepted
    ns.After(4.2, Fake("Testpaladin", 95, 1, 100))      -- 3rd roll: ignored duplicate
    ns.After(4.8, Fake("Testwarrior", 150, 1, 200))     -- bad range: ignored
    ns.After(5.4, Fake(me, math.random(1, 100), 1, 100))
    ns.After(7.0, function()
        if ns.session == testSession and testSession.state == "rolling" then
            ns.EndRoll()
            ns.Print("|cffffd100--- TEST: roll finished. Click Next in the roll tracker for the MS/OS test item; your own /roll and /roll 99 are tracked. ---|r")
        end
    end)
end
