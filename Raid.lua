-- SimpleSR - Raid.lua
-- Guild-rank based SR allowances, per-raid adjustments, raid roster, and
-- whisper reservations ("!sr [item]").

local addonName, ns = ...

local GetNumRaidMembers = GetNumRaidMembers
local GetNumPartyMembers = GetNumPartyMembers
local GetRaidRosterInfo = GetRaidRosterInfo
local GetGuildInfo = GetGuildInfo
local GetNumGuildMembers = GetNumGuildMembers
local GetGuildRosterInfo = GetGuildRosterInfo
local UnitName = UnitName
local UnitClass = UnitClass
local UnitIsConnected = UnitIsConnected
local IsRaidLeader = IsRaidLeader
local IsPartyLeader = IsPartyLeader
local GetLootMethod = GetLootMethod
local tinsert, sort, concat, wipe = table.insert, table.sort, table.concat, wipe
local pairs, ipairs, tonumber, tostring = pairs, ipairs, tonumber, tostring
local format, strtrim = string.format, strtrim

-- Guild rank cache ----------------------------------------------------------------------------
ns.guildRanks = {}   -- [nameKey] = rankName (from the guild roster)
local lastRosterRequest = 0

function ns.RequestGuildRoster(force)
    if not IsInGuild() then return end
    local now = GetTime()
    if force or now - lastRosterRequest > 15 then
        lastRosterRequest = now
        GuildRoster()
    end
end

local function ReadGuildRoster()
    if not IsInGuild() then return end
    local n = GetNumGuildMembers(true) or 0
    local changed = false
    for i = 1, n do
        local name, rankName = GetGuildRosterInfo(i)
        local key = name and ns.NameKey(name)
        if key and rankName and ns.guildRanks[key] ~= rankName then
            ns.guildRanks[key] = rankName
            changed = true
        end
    end
    if changed then ns.Refresh() end
end

ns.RegisterEvent("GUILD_ROSTER_UPDATE", ReadGuildRoster)
ns.RegisterEvent("PLAYER_ENTERING_WORLD", function() ns.RequestGuildRoster(true) end)
ns.RegisterEvent("RAID_ROSTER_UPDATE", function() ns.RequestGuildRoster() ns.Refresh() end)
ns.RegisterEvent("PARTY_MEMBERS_CHANGED", function() ns.Refresh() end)

-- Returns the guild rank name of a player in *your* guild, or nil.
function ns.GetPlayerRank(name)
    local key = ns.NameKey(name)
    if not key then return nil end
    if ns.guildRanks[key] then return ns.guildRanks[key] end
    -- Fallback: group member in your guild whose roster entry hasn't arrived yet
    local myGuild = GetGuildInfo("player")
    if myGuild then
        local unit = ns.UnitForName(name)
        if unit then
            local g, rankName = GetGuildInfo(unit)
            if g == myGuild and rankName then
                ns.guildRanks[key] = rankName
                return rankName
            end
        end
    end
    return nil
end

-- Configured ranks ----------------------------------------------------------------------------
-- settings.guildRanks = { { name = "Thor", sr = 4 }, ... } top = highest
function ns.FindRank(rankName)
    if not rankName then return nil end
    local l = rankName:lower()
    for i, r in ipairs(ns.db.settings.guildRanks) do
        if r.name and r.name:lower() == l then return r, i end
    end
    return nil
end

-- Imports the rank names of your guild (keeps SR values of ranks that already exist).
function ns.LoadGuildRanks()
    if not IsInGuild() then
        ns.Print("You are not in a guild.")
        return
    end
    local n = GuildControlGetNumRanks() or 0
    if n == 0 then
        ns.Print("Guild ranks are not available yet, try again in a few seconds.")
        ns.RequestGuildRoster(true)
        return
    end
    local old = ns.db.settings.guildRanks
    local new = {}
    for i = 1, n do
        local rankName = GuildControlGetRankName(i)
        if rankName and rankName ~= "" then
            local existing = ns.FindRank(rankName)
            tinsert(new, { name = rankName, sr = existing and existing.sr or ns.db.settings.defaultSR })
        end
    end
    -- keep configured ranks that don't exist in the guild (e.g. custom names) at the end
    for _, r in ipairs(old) do
        local found = false
        for _, nr in ipairs(new) do
            if nr.name:lower() == (r.name or ""):lower() then found = true break end
        end
        if not found then tinsert(new, r) end
    end
    ns.db.settings.guildRanks = new
    ns.Print("Loaded %d guild rank(s). Set the SR amount for each rank in the Ranks tab.", n)
    ns.Refresh()
end

-- Allowance -----------------------------------------------------------------------------------
function ns.GetBaseAllowance(name)
    local rank = ns.GetPlayerRank(name)
    local r = ns.FindRank(rank)
    if r then return tonumber(r.sr) or 0, rank end
    return ns.db.settings.defaultSR or 0, rank
end

function ns.GetAdjustment(name)
    return ns.db.raid.adjustments[ns.NameKey(name) or ""] or 0
end

function ns.AdjustAllowance(name, delta)
    local key = ns.NameKey(name)
    if not key then return end
    local base = ns.GetBaseAllowance(name)
    local adj = (ns.db.raid.adjustments[key] or 0) + delta
    if base + adj < 0 then adj = -base end
    ns.db.raid.adjustments[key] = (adj ~= 0) and adj or nil
    ns.Refresh()
end

function ns.GetAllowance(name)
    local base = ns.GetBaseAllowance(name)
    local total = base + ns.GetAdjustment(name)
    return total > 0 and total or 0
end

function ns.GetWon(name)
    return ns.db.raid.won[ns.NameKey(name) or ""] or 0
end

function ns.AddWon(name, n, itemID)
    local key = ns.NameKey(name)
    if not key then return end
    n = n or 1
    ns.db.raid.won[key] = (ns.db.raid.won[key] or 0) + n
    if itemID then
        local list = ns.db.raid.wonItems[key] or {}
        ns.db.raid.wonItems[key] = list
        list[#list + 1] = { id = itemID, n = n }
    end
end

-- { { id = itemID, n = SRs spent }, ... } for items this player won with SRs this raid
function ns.GetWonItems(name)
    return ns.db.raid.wonItems[ns.NameKey(name) or ""] or {}
end

-- SRs still free to reserve (negative = over the limit, e.g. after a - adjustment)
function ns.GetLeft(name)
    return ns.GetAllowance(name) - ns.GetUsed(name)
end

-- SRs counted against the allowance: current reserves + SR items already won this raid.
function ns.GetUsed(name)
    return ns.CountPlayerReserves(name) + ns.GetWon(name)
end

-- New raid: clear reserves, hard reserves and all per-raid adjustments.
function ns.NewRaid()
    wipe(ns.db.reserves)
    wipe(ns.db.hardReserves)
    wipe(ns.db.raid.adjustments)
    wipe(ns.db.raid.won)
    wipe(ns.db.raid.wonItems)
    ns.db.raid.startedAt = time()
    ns.db.raid.locked = false
    if ns.ClearQueue then ns.ClearQueue() end
    ns.Print("New raid started: reserves, hard reserves and SR adjustments cleared.")
    ns.Refresh()
end

-- Roster ----------------------------------------------------------------------------------------
function ns.UnitForName(name)
    local key = ns.NameKey(name)
    if not key then return nil end
    if ns.NameKey(UnitName("player")) == key then return "player" end
    local nr = GetNumRaidMembers()
    if nr > 0 then
        for i = 1, nr do
            if ns.NameKey(UnitName("raid" .. i)) == key then return "raid" .. i end
        end
    else
        for i = 1, GetNumPartyMembers() do
            if ns.NameKey(UnitName("party" .. i)) == key then return "party" .. i end
        end
    end
    return nil
end

function ns.IsGroupMember(name)
    if not ns.InGroup() then return ns.NameKey(name) == ns.NameKey(UnitName("player")) end
    return ns.UnitForName(name) ~= nil
end

-- Returns sorted roster: group members + anyone holding reserves/adjustments.
-- entry = { name, key, class, rank, inGroup, online }
function ns.GetRoster()
    local list, seen = {}, {}
    local function add(name, class, online, inGroup)
        local key = ns.NameKey(name)
        if not key or seen[key] then return end
        seen[key] = true
        tinsert(list, { name = ns.NormName(name), key = key, class = class, online = online,
            inGroup = inGroup, rank = ns.GetPlayerRank(name) })
    end

    local nr = GetNumRaidMembers()
    if nr > 0 then
        for i = 1, nr do
            local name, _, _, _, _, fileName, _, online = GetRaidRosterInfo(i)
            if name then add(name, fileName, online, true) end
        end
    else
        local _, cls = UnitClass("player")
        add(UnitName("player"), cls, true, true)
        for i = 1, GetNumPartyMembers() do
            local unit = "party" .. i
            local name = UnitName(unit)
            local _, c = UnitClass(unit)
            if name then add(name, c, UnitIsConnected(unit), true) end
        end
    end
    -- reserve holders not in the group
    for _, l in pairs(ns.db.reserves) do
        for _, p in ipairs(l) do add(p, nil, false, false) end
    end
    for key in pairs(ns.db.raid.adjustments) do add(key, nil, false, false) end

    -- sort: in group first, then rank order (highest first), then name
    local rankPos = {}
    for i, r in ipairs(ns.db.settings.guildRanks) do rankPos[(r.name or ""):lower()] = i end
    sort(list, function(a, b)
        if a.inGroup ~= b.inGroup then return a.inGroup end
        local ra = a.rank and rankPos[a.rank:lower()] or 99
        local rb = b.rank and rankPos[b.rank:lower()] or 99
        if ra ~= rb then return ra < rb end
        return a.name < b.name
    end)
    return list
end

-- Loot authority: raid leader or master looter (or solo, for testing).
function ns.IsLootAuthority()
    if not ns.InGroup() then return true end
    local method, partyMaster, raidMaster = GetLootMethod()
    if method == "master" then
        if ns.InRaid() and raidMaster and UnitIsUnit("raid" .. raidMaster, "player") then return true end
        if not ns.InRaid() and partyMaster == 0 then return true end
    end
    if ns.InRaid() then return IsRaidLeader() and true or false end
    return IsPartyLeader() and true or false
end

-- Item lookup against the active raid -----------------------------------------------------------
function ns.ActiveRaidLabel()
    local r = ns.db.raid
    local inst = r.instance == "RS" and "RS" or "ICC"
    return inst .. " " .. (ns.ItemDB.difficultyNames[r.difficulty] or r.difficulty)
end

-- true if itemID drops in the active instance + difficulty
function ns.IsItemInActiveRaid(itemID)
    local entries = ns.ItemDB.byID[itemID]
    if not entries then return false end
    for _, e in ipairs(entries) do
        if e.inst == ns.db.raid.instance and e.diff == ns.db.raid.difficulty then return true, e end
    end
    return false, entries[1]
end

-- Finds items in the active raid whose name contains `query`. Returns array of {id, name}.
-- Lowercase, punctuation removed, single spaces: "Deathbringer's Will" -> "deathbringers will"
local function NormItemName(s)
    s = s:lower():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[%[%]]", "")
    s = s:gsub("[^%w%s]", ""):gsub("%s+", " ")
    return strtrim(s)
end
ns.NormItemName = NormItemName

function ns.FindItemsByName(query)
    query = NormItemName(query)
    local found, seen = {}, {}
    if query == "" then return found end
    local bosses = ns.ItemDB.loot[ns.db.raid.instance] and ns.ItemDB.loot[ns.db.raid.instance][ns.db.raid.difficulty]
    if not bosses then return found end
    for _, items in pairs(bosses) do
        for _, it in ipairs(items) do
            local lname = NormItemName(it[2])
            if not seen[it[1]] and lname:find(query, 1, true) then
                seen[it[1]] = true
                tinsert(found, { id = it[1], name = it[2], exact = (lname == query) })
            end
        end
    end
    for _, f in ipairs(found) do
        if f.exact then return { f } end
    end
    -- prefer matches at the start of a word ("ring" -> "Ring of ...", not "Smouldering")
    local wordStart = {}
    for _, f in ipairs(found) do
        if (" " .. NormItemName(f.name)):find(" " .. query, 1, true) then tinsert(wordStart, f) end
    end
    if #wordStart > 0 then return wordStart end
    return found
end

-- Item name -> itemID in the selected raid + difficulty. Returns id, or nil + reason.
function ns.ResolveItemName(text)
    local q = strtrim(text or "")
    if #NormItemName(q) < 3 then return nil, "item name too short" end
    local found = ns.FindItemsByName(q)
    if #found == 1 then return found[1].id end
    if #found > 1 then
        local names = {}
        for i = 1, math.min(3, #found) do tinsert(names, found[i].name) end
        return nil, format("\"%s\" matches %d items (%s%s)", q, #found, concat(names, ", "), #found > 3 and ", ..." or "")
    end
    return nil, format("no item named \"%s\" in %s", q, ns.ActiveRaidLabel())
end

function ns.ItemNameFromDB(itemID)
    local e = ns.ItemDB.byID[itemID]
    return e and e[1].name or nil
end

-- Whisper reservations ------------------------------------------------------------------------------
local REPLY = "[SR] "

local function Reply(target, msg)
    ns.Whisper(REPLY .. msg, target)
end

local function DescribeUsage(name)
    return format("%d/%d used", ns.GetUsed(name), ns.GetAllowance(name))
end

-- "[Item] x3, [Other Item]" for one player
local function ListFor(name)
    local key = ns.NameKey(name)
    local parts = {}
    for id, l in pairs(ns.db.reserves) do
        local n = 0
        for _, p in ipairs(l) do
            if ns.NameKey(p) == key then n = n + 1 end
        end
        if n > 0 then tinsert(parts, ns.ItemChatText(id) .. (n > 1 and (" x" .. n) or "")) end
    end
    return parts
end

-- Splits an optional SR count off the request:
--   "3 bryntroll", "3x bryntroll", "bryntroll x3", "[link] x3", "bryntroll *3", "all bryntroll" (remove)
-- Returns count (number or "all"), rest
local function ParseCount(text)
    text = strtrim(text)
    local all = text:match("^[aA][lL][lL]%s+(.+)$")
    if all then return "all", all end
    local n, rest = text:match("^(%d%d?)%s*[xX%*]?%s+(.+)$")
    if n then return tonumber(n), rest end
    rest, n = text:match("^(.-)%s*[xX%*]%s*(%d%d?)$")
    if rest and rest ~= "" then return tonumber(n), rest end
    return 1, text
end

local function ResolveItems(text)
    local ids = {}
    for id in text:gmatch("|Hitem:(%d+)") do tinsert(ids, tonumber(id)) end
    if #ids > 0 then return ids end
    for id in text:gmatch("%f[%d](%d%d%d%d%d)%f[%D]") do tinsert(ids, tonumber(id)) end
    if #ids > 0 then return ids end
    if #strtrim(text) >= 3 then
        local id, err = ns.ResolveItemName(text)
        if id then return { id } end
        return nil, err .. ". Be more specific or shift-click the item."
    end
    return nil, nil
end

-- Handles "!sr ..." from whispers and (optionally) raid/party chat. Replies are always whispered.
local function HandleWhisper(event, msg, sender)
    local s = ns.db and ns.db.settings
    if not s or not msg or not sender then return end
    if event == "CHAT_MSG_WHISPER" then
        if not s.whisperReserve then return end
    elseif not s.raidChatReserve then
        return
    end
    local body = msg:match("^%s*![sS][rR]%s*(.*)$")
    if not body then return end
    if not ns.IsLootAuthority() then return end
    sender = ns.NormName(sender)

    if ns.InGroup() and not ns.IsGroupMember(sender) then
        Reply(sender, "You must be in the raid to reserve items.")
        return
    end

    local cmd = body:lower()
    if cmd == "" or cmd == "list" then
        local parts = ListFor(sender)
        local rank = ns.GetPlayerRank(sender) or "no rank"
        if #parts == 0 then
            Reply(sender, format("You have no reserves (%s, %s). Whisper me: !sr [item]", rank, DescribeUsage(sender)))
        else
            Reply(sender, format("Your reserves (%s, %s): %s", rank, DescribeUsage(sender), concat(parts, ", ")))
        end
        return
    end
    if cmd == "left" or cmd == "remaining" or cmd == "count" or cmd == "srs" then
        local allowed, used = ns.GetAllowance(sender), ns.GetUsed(sender)
        local left = allowed - used
        if left < 0 then left = 0 end
        local base, rank = ns.GetBaseAllowance(sender)
        local adj = ns.GetAdjustment(sender)
        local won = ns.GetWon(sender)
        local details = rank and format("%d from rank %s", base, rank) or format("%d default, no guild rank", base)
        if adj ~= 0 then details = details .. format(", %+d this raid", adj) end
        if won > 0 then details = details .. format(", %d already won", won) end
        Reply(sender, format("You have %d SR%s left (%d/%d used; %s).%s", left, left == 1 and "" or "s",
            used, allowed, details, left > 0 and " Reserve with: !sr [item]" or ""))
        return
    end
    if cmd == "help" then
        Reply(sender, "!sr [item] = 1 SR, !sr 3 [item] = 3 SRs on one item, !sr remove [item] = remove 1 (remove all [item] = all), !sr = your list, !sr left = SRs remaining. Whisper me or type it in raid chat; item name or shift-click.")
        return
    end

    local removing = false
    local rest = body
    local r1 = body:match("^[rR][eE][mM][oO][vV][eE]%s+(.*)$") or body:match("^[dD][eE][lL]%s+(.*)$")
        or body:match("^%-%s*(.*)$")
    if r1 then removing, rest = true, r1 end
    local count
    count, rest = ParseCount(rest)
    if count ~= "all" and (count < 1 or count > 40) then
        Reply(sender, "Invalid number of SRs.")
        return
    end
    if count == "all" and not removing then count = 1 end

    if ns.db.raid.locked then
        Reply(sender, "Reserves are locked by the raid leader.")
        return
    end

    local ids, err = ResolveItems(rest)
    if not ids then
        Reply(sender, err or "Usage: !sr [item]  (shift-click the item into the whisper)")
        return
    end

    for _, id in ipairs(ids) do
        local link = ns.ItemChatText(id, nil)
        if not link:find("|H") then link = ns.ItemNameFromDB(id) or link end
        if removing then
            local removed = 0
            if count == "all" then
                removed = ns.RemoveReserve(sender, id, true)
            else
                for _ = 1, count do removed = removed + ns.RemoveReserve(sender, id) end
            end
            if removed > 0 then
                Reply(sender, format("Removed %s%s (%s).", link, removed > 1 and (" x" .. removed) or "", DescribeUsage(sender)))
                ns.Print("%s removed %d SR(s): %s", sender, removed, ns.ItemText(id))
            else
                Reply(sender, format("You have no reserve on %s.", link))
            end
        else
            local ok, where = true, nil
            if s.validateItems then ok, where = ns.IsItemInActiveRaid(id) end
            if not ok then
                if where then
                    Reply(sender, format("%s is the %s %s version. Current raid is %s - pick the right difficulty.",
                        link, where.inst, ns.ItemDB.difficultyNames[where.diff] or where.diff, ns.ActiveRaidLabel()))
                else
                    Reply(sender, format("%s does not drop in %s.", link, ns.ActiveRaidLabel()))
                end
            elseif count > 1 and not s.allowStacking then
                Reply(sender, "Stacking is disabled: you can put only 1 SR on each item.")
            elseif count > ns.GetAllowance(sender) - ns.GetUsed(sender) then
                -- all or nothing, so nobody ends up with half a request
                local left = ns.GetAllowance(sender) - ns.GetUsed(sender)
                Reply(sender, format("Not reserved: you asked for %d SRs on %s but have %d left (%s). Remove some with !sr remove [item].",
                    count, link, left > 0 and left or 0, DescribeUsage(sender)))
            else
                local added, why = 0, nil
                for _ = 1, count do
                    local ok2, err2 = ns.AddReserve(sender, id)
                    if not ok2 then why = err2 break end
                    added = added + 1
                end
                if added > 0 then
                    local onItem = ns.CountPlayerOnItem(sender, id)
                    Reply(sender, format("Reserved %s%s (%s).", link,
                        onItem > 1 and format(" - %d SRs on this item", onItem) or "", DescribeUsage(sender)))
                    ns.Print("%s reserved %s x%d (%s)", sender, ns.ItemText(id), added, DescribeUsage(sender))
                else
                    Reply(sender, format("Not reserved: %s", why))
                end
            end
        end
    end
    ns.Refresh()
end

ns.RegisterEvent("CHAT_MSG_WHISPER", HandleWhisper)
ns.RegisterEvent("CHAT_MSG_RAID", HandleWhisper)
ns.RegisterEvent("CHAT_MSG_RAID_LEADER", HandleWhisper)
ns.RegisterEvent("CHAT_MSG_PARTY", HandleWhisper)
ns.RegisterEvent("CHAT_MSG_PARTY_LEADER", HandleWhisper)

-- Hide "!sr" whispers and our "[SR]" replies from chat when enabled.
local function FilterIncoming(_, _, msg)
    local s = ns.db and ns.db.settings
    if s and s.whisperReserve and s.hideWhispers and msg and msg:match("^%s*![sS][rR]") and ns.IsLootAuthority() then
        return true
    end
    return false
end
local function FilterOutgoing(_, _, msg)
    local s = ns.db and ns.db.settings
    if s and s.hideWhispers and msg and msg:sub(1, #REPLY) == REPLY then return true end
    return false
end
ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER", FilterIncoming)
ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER_INFORM", FilterOutgoing)

-- Announce how to reserve
function ns.AnnounceInstructions()
    local parts = {}
    for _, r in ipairs(ns.db.settings.guildRanks) do
        tinsert(parts, format("%s %d", r.name, tonumber(r.sr) or 0))
    end
    tinsert(parts, format("others %d", ns.db.settings.defaultSR or 0))
    local me = ns.NormName(UnitName("player"))
    local how = ns.db.settings.raidChatReserve
        and format("Type !sr [item] in raid chat or whisper %s", me)
        or format("Whisper %s: !sr [item]", me)
    ns.Announce(format("SR is open for %s! %s (item name or shift-click from AtlasLoot). Several SRs on one item: !sr 3 [item]. !sr = your list, !sr left = SRs remaining, !sr remove [item] = undo.",
        ns.ActiveRaidLabel(), how))
    ns.Announce("SRs per rank: " .. concat(parts, ", "))
end
