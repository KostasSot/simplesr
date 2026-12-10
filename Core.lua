-- SimpleSR - Core.lua
-- Addon initialization, SavedVariables, shared helpers, slash commands.
-- Target client: WoW 3.3.5a (Interface 30300)

local addonName, ns = ...

-- Cached globals ------------------------------------------------------------
local CreateFrame = CreateFrame
local GetItemInfo = GetItemInfo
local SendChatMessage = SendChatMessage
local GetNumRaidMembers = GetNumRaidMembers
local GetNumPartyMembers = GetNumPartyMembers
local IsRaidLeader = IsRaidLeader
local IsRaidOfficer = IsRaidOfficer
local tinsert, tremove, wipe, sort = table.insert, table.remove, wipe, table.sort
local pairs, ipairs, type, tonumber, tostring, select = pairs, ipairs, type, tonumber, tostring, select
local strtrim, format = strtrim, string.format

-- The version comes from "## Version:" in SimpleSR.toc (the release workflow reads the same line).
ns.version = GetAddOnMetadata(addonName, "Version") or "0.0.0"
-- Download page for players (release zips are published by .github/workflows/release.yml)
ns.RELEASES_URL = "https://github.com/KostasSot/simplesr/releases/latest"

-- Defaults --------------------------------------------------------------------
local DEFAULTS = {
    settings = {
        -- Guild ranks, top = highest. sr = soft reserves per raid for that rank.
        guildRanks = {
            { name = "Thor", sr = 4 },
            { name = "Kindred", sr = 3 },
            { name = "Wiping", sr = 2 },
            { name = "Ascender", sr = 1 },
        },
        defaultSR = 1,              -- players outside the guild / with an unlisted rank
        whisperReserve = true,      -- accept "!sr [item]" whispers from raid members
        raidChatReserve = true,     -- accept "!sr [item]" typed in raid / party chat
        hideWhispers = true,        -- hide "!sr" whispers and "[SR]" replies from your chat
        validateItems = true,       -- whispered items must drop in the selected raid + difficulty
        allowStacking = true,       -- same player may SR the same item more than once
        announceChannel = "RAID",   -- "RAID" or "RAID_WARNING"
        minQuality = 4,             -- unreserved items below this quality are not announced (4 = epic)
        onlyWhenLootMaster = true,  -- only announce when you are the master looter / leader
        removeOnWin = true,         -- consume a reserve when that player wins the item
        autoShowRollFrame = true,   -- pop up the roll tracker when SR loot is found
    },
    reserves = {},      -- [itemID] = { "PlayerA", "PlayerB", "PlayerA" (stacked) }
    hardReserves = {},  -- [itemID] = "PlayerName"
    history = {},       -- { timestamp, itemLink, itemID, winner, roll, kind }
    -- Per-raid state, cleared by "New Raid"
    raid = {
        instance = "ICC",   -- "ICC" or "RS"
        difficulty = "25N", -- "10N", "10H", "25N", "25H"
        adjustments = {},   -- [nameKey] = +/- SRs for this raid only
        won = {},           -- [nameKey] = SRs spent on items already won this raid (still count as used)
        wonItems = {},      -- [nameKey] = { { id = itemID, n = SRs spent }, ... }
        locked = false,     -- refuse whisper changes
        startedAt = 0,      -- time() of the last "New Raid"; the Winners tab shows wins since then
    },
}

local function DeepCopy(t)
    if type(t) ~= "table" then return t end
    local c = {}
    for k, v in pairs(t) do c[k] = DeepCopy(v) end
    return c
end

-- Restores the original rank list: Thor > Kindred > Wiping > Ascender.
function ns.ResetRanks()
    ns.db.settings.guildRanks = DeepCopy(DEFAULTS.settings.guildRanks)
    local parts = {}
    for _, r in ipairs(ns.db.settings.guildRanks) do tinsert(parts, format("%s %d", r.name, r.sr)) end
    ns.Print("Guild ranks reset to: %s", table.concat(parts, ", "))
    ns.Refresh()
end

-- Fills missing keys. Only "settings" and "raid" are merged key by key; other
-- tables are user data and only created when missing.
local function ApplyDefaults(dst, src, merge)
    for k, v in pairs(src) do
        if dst[k] == nil then
            dst[k] = DeepCopy(v)
        elseif type(v) == "table" and type(dst[k]) == "table" and merge then
            if k ~= "guildRanks" then ApplyDefaults(dst[k], v, true) end
        elseif type(v) == "table" and type(dst[k]) ~= "table" then
            dst[k] = DeepCopy(v)
        end
    end
end

-- Output ------------------------------------------------------------------------
local PREFIX = "|cff33ff99SimpleSR|r: "

function ns.Print(...)
    local msg = select("#", ...) > 1 and format(...) or tostring((...))
    DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. msg)
end

-- Names ---------------------------------------------------------------------------
-- Returns display name ("Playername") with realm stripped, or nil.
function ns.NormName(name)
    if type(name) ~= "string" then return nil end
    name = strtrim(name)
    name = name:match("^([^%-]+)") or name
    name = strtrim(name)
    if name == "" then return nil end
    return name:sub(1, 1):upper() .. name:sub(2):lower()
end

-- Case-insensitive comparison key.
function ns.NameKey(name)
    local n = ns.NormName(name)
    return n and n:lower() or nil
end

function ns.SameName(a, b)
    local ka, kb = ns.NameKey(a), ns.NameKey(b)
    return ka ~= nil and ka == kb
end

-- Items ---------------------------------------------------------------------------
function ns.ParseItemID(v)
    if type(v) == "number" then return v > 0 and math.floor(v) or nil end
    if type(v) ~= "string" then return nil end
    local id = v:match("item:(%d+)") or v:match("^%s*(%d+)%s*$")
    id = tonumber(id)
    if id and id > 0 then return id end
    return nil
end

-- GetItemInfo is not guaranteed to be cached on 3.3.5a and there is no
-- GET_ITEM_INFO_RECEIVED event, so uncached items are queried through a hidden
-- tooltip and polled until they arrive.
local scanTip = CreateFrame("GameTooltip", "SimpleSRScanTooltip", UIParent, "GameTooltipTemplate")
scanTip:SetOwner(UIParent, "ANCHOR_NONE")

local pendingItems = {}   -- [itemID] = attempts
local itemCallbacks = {}  -- functions called when any pending item resolves

function ns.OnItemCached(fn) tinsert(itemCallbacks, fn) end

function ns.GetItem(itemID)
    if not itemID then return nil end
    local name, link, quality, _, _, _, _, _, _, texture = GetItemInfo(itemID)
    if name then return name, link, quality, texture end
    if not pendingItems[itemID] then
        pendingItems[itemID] = 0
        scanTip:SetOwner(UIParent, "ANCHOR_NONE")
        scanTip:SetHyperlink("item:" .. itemID .. ":0:0:0:0:0:0:0")
        scanTip:Hide()
    end
    return nil
end

-- Best display string for an item: real link if cached, placeholder otherwise.
function ns.ItemText(itemID, fallbackLink)
    local _, link = ns.GetItem(itemID)
    if link or fallbackLink then return link or fallbackLink end
    local dbName = ns.ItemNameFromDB and ns.ItemNameFromDB(itemID)
    if dbName then return "|cffa335ee[" .. dbName .. "]|r" end
    return "|cff9d9d9d[item:" .. tostring(itemID) .. "]|r"
end

-- Chat-safe item reference: only a real link (or plain text) may go to SendChatMessage.
function ns.ItemChatText(itemID, fallbackLink)
    local _, link = ns.GetItem(itemID)
    return link or fallbackLink or (ns.ItemNameFromDB and ns.ItemNameFromDB(itemID)) or ("item " .. tostring(itemID))
end

-- Timers (no C_Timer on 3.3.5a) ---------------------------------------------------
local timers = {}
local timerFrame = CreateFrame("Frame")
local itemPollElapsed = 0

timerFrame:SetScript("OnUpdate", function(_, elapsed)
    -- one-shot timers
    local now = GetTime()
    for i = #timers, 1, -1 do
        local t = timers[i]
        if now >= t.at then
            tremove(timers, i)
            t.fn()
        end
    end
    -- item cache polling
    itemPollElapsed = itemPollElapsed + elapsed
    if itemPollElapsed >= 0.5 and next(pendingItems) then
        itemPollElapsed = 0
        local resolved = false
        for id, tries in pairs(pendingItems) do
            if GetItemInfo(id) then
                pendingItems[id] = nil
                resolved = true
            elseif tries >= 20 then
                pendingItems[id] = nil -- give up (invalid / unavailable item)
            else
                pendingItems[id] = tries + 1
                if tries % 4 == 3 then
                    scanTip:SetOwner(UIParent, "ANCHOR_NONE")
                    scanTip:SetHyperlink("item:" .. id .. ":0:0:0:0:0:0:0")
                    scanTip:Hide()
                end
            end
        end
        if resolved then
            for _, fn in ipairs(itemCallbacks) do fn() end
        end
    end
end)

function ns.After(seconds, fn)
    tinsert(timers, { at = GetTime() + seconds, fn = fn })
end

-- Chat / announcing ----------------------------------------------------------------
function ns.InRaid() return GetNumRaidMembers() > 0 end
function ns.InParty() return GetNumRaidMembers() == 0 and GetNumPartyMembers() > 0 end
function ns.InGroup() return GetNumRaidMembers() > 0 or GetNumPartyMembers() > 0 end

-- Resolves the configured channel to one we can actually use right now.
-- Returns nil when not grouped (output goes to the local chat frame).
function ns.ResolveChannel(wanted)
    wanted = wanted or ns.db.settings.announceChannel
    if ns.InRaid() then
        if wanted == "RAID_WARNING" and not (IsRaidLeader() or IsRaidOfficer()) then
            return "RAID"
        end
        return wanted
    elseif ns.InParty() then
        return "PARTY"
    end
    return nil
end

-- Sends a message to group chat (or prints locally when solo / in test mode).
-- Messages longer than the 255 byte chat limit are split on ", " boundaries.
function ns.SplitMessage(msg)
    local chunks = {}
    if #msg <= 250 then
        chunks[1] = msg
    else
        local cur = ""
        for part in (msg .. ", "):gmatch("(.-), ") do
            local candidate = (cur == "") and part or (cur .. ", " .. part)
            if #candidate > 250 and cur ~= "" then
                tinsert(chunks, cur)
                cur = part
            else
                cur = candidate
            end
        end
        if cur ~= "" then tinsert(chunks, cur) end
    end
    return chunks
end

function ns.Announce(msg, channel, localOnly)
    local chan = (not localOnly) and ns.ResolveChannel(channel) or nil
    for _, c in ipairs(ns.SplitMessage(msg)) do
        if chan then
            SendChatMessage(c, chan)
        else
            ns.Print(c)
        end
    end
end

function ns.Whisper(msg, target, localOnly)
    for i, c in ipairs(ns.SplitMessage(msg)) do
        if i > 1 and msg:sub(1, 5) == "[SR] " then c = "[SR] " .. c end
        if localOnly or not target then
            ns.Print("[whisper to %s] %s", tostring(target), c)
        else
            SendChatMessage(c, "WHISPER", nil, target)
        end
    end
end

-- Reserve data API ---------------------------------------------------------------
function ns.GetReservers(itemID, source)
    local res = (source or ns.db.reserves)[itemID]
    return res or {}
end

function ns.CountPlayerReserves(player, source)
    local key = ns.NameKey(player)
    local n = 0
    for _, list in pairs(source or ns.db.reserves) do
        for _, p in ipairs(list) do
            if ns.NameKey(p) == key then n = n + 1 end
        end
    end
    return n
end

function ns.CountPlayerOnItem(player, itemID, source)
    local key = ns.NameKey(player)
    local n = 0
    for _, p in ipairs(ns.GetReservers(itemID, source)) do
        if ns.NameKey(p) == key then n = n + 1 end
    end
    return n
end

-- Adds one reserve. Returns true or false, reason.
function ns.AddReserve(player, itemID, target)
    target = target or ns.db.reserves
    local s = ns.db.settings
    player = ns.NormName(player)
    itemID = ns.ParseItemID(itemID)
    if not player then return false, "invalid player name" end
    if not itemID then return false, "invalid item id" end
    local allowed = ns.GetAllowance(player)
    local used = ns.CountPlayerReserves(player, target)
    if target == ns.db.reserves then used = used + ns.GetWon(player) end
    if used >= allowed then
        return false, format("%s has used %d of %d SR(s) (%s)", player, used, allowed,
            ns.GetPlayerRank(player) or "no guild rank")
    end
    if not s.allowStacking and ns.CountPlayerOnItem(player, itemID, target) > 0 then
        return false, format("%s already reserved item %d (stacking disabled)", player, itemID)
    end
    target[itemID] = target[itemID] or {}
    tinsert(target[itemID], player)
    return true
end

-- Removes one (or all) reserves of player on itemID. Returns number removed.
function ns.RemoveReserve(player, itemID, all, target)
    target = target or ns.db.reserves
    local list = target[itemID]
    if not list then return 0 end
    local key, removed = ns.NameKey(player), 0
    for i = #list, 1, -1 do
        if ns.NameKey(list[i]) == key then
            tremove(list, i)
            removed = removed + 1
            if not all then break end
        end
    end
    if #list == 0 then target[itemID] = nil end
    return removed
end

function ns.SetHardReserve(itemID, player, target)
    target = target or ns.db.hardReserves
    itemID = ns.ParseItemID(itemID)
    player = ns.NormName(player)
    if not itemID then return false, "invalid item id" end
    if not player then return false, "invalid player name" end
    target[itemID] = player
    return true
end

function ns.AddHistory(entry)
    entry.timestamp = entry.timestamp or time()
    tinsert(ns.db.history, entry)
    ns.Refresh()
end

-- UI refresh hook (UI.lua replaces this)
function ns.Refresh() end

-- Events -----------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local handlers = {}

function ns.RegisterEvent(event, fn)
    if not handlers[event] then
        handlers[event] = {}
        pcall(eventFrame.RegisterEvent, eventFrame, event) -- ignore events this client lacks
    end
    tinsert(handlers[event], fn)
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if list then
        for _, fn in ipairs(list) do fn(event, ...) end
    end
end)

ns.RegisterEvent("ADDON_LOADED", function(_, name)
    if name ~= addonName then return end
    if type(SimpleSR_DB) ~= "table" then SimpleSR_DB = {} end
    ApplyDefaults(SimpleSR_DB, DEFAULTS, false)
    ApplyDefaults(SimpleSR_DB.settings, DEFAULTS.settings, true)
    ApplyDefaults(SimpleSR_DB.raid, DEFAULTS.raid, true)
    SimpleSR_DB.settings.maxSRPerPlayer = nil -- replaced by rank based allowances
    ns.db = SimpleSR_DB
    if ns.OnInitialize then ns.OnInitialize() end
    ns.Print("v%s loaded. Type /sr help for commands.", ns.version)
end)

-- Slash commands -------------------------------------------------------------------
local function PrintList()
    local items = {}
    for id in pairs(ns.db.reserves) do tinsert(items, id) end
    for id in pairs(ns.db.hardReserves) do
        if not ns.db.reserves[id] then tinsert(items, id) end
    end
    sort(items)
    if #items == 0 then
        ns.Print("No reserves loaded.")
        return
    end
    ns.Print("Active reserves (%d items):", #items)
    for _, id in ipairs(items) do
        local line = "  " .. ns.ItemText(id) .. " - "
        if ns.db.hardReserves[id] then
            line = line .. "|cffff4040HR: " .. ns.db.hardReserves[id] .. "|r "
        end
        line = line .. table.concat(ns.GetReservers(id), ", ")
        DEFAULT_CHAT_FRAME:AddMessage(line)
    end
end

local function OnOff(v)
    return v and "|cff00ff00on|r" or "|cffff0000off|r"
end

local function PrintSettings()
    local s = ns.db.settings
    local ranks = {}
    for _, r in ipairs(s.guildRanks) do tinsert(ranks, format("%s %d", r.name, tonumber(r.sr) or 0)) end
    ns.Print("Raid: %s  -  reserves %s", ns.ActiveRaidLabel(), ns.db.raid.locked and "|cffff4040LOCKED|r" or "|cff00ff00open|r")
    ns.Print("SRs per rank: %s, others %d", table.concat(ranks, ", "), s.defaultSR)
    ns.Print("stack=%s whispers=%s raidchat=%s channel=%s quality=%d mlonly=%s consume=%s",
        OnOff(s.allowStacking), OnOff(s.whisperReserve), OnOff(s.raidChatReserve), s.announceChannel, s.minQuality,
        OnOff(s.onlyWhenLootMaster), OnOff(s.removeOnWin))
end

local HELP = {
    "|cffffd100/sr|r - toggle the main window  (|cffffd100/sr commands|r opens the Commands tab)",
    "|cffffd100/sr raid|r / |cffffd100/sr loot|r / |cffffd100/sr ranks|r - open the Raid / Loot / Ranks tab",
    "|cffffd100/sr newraid|r - clear reserves and SR adjustments for a new raid",
    "|cffffd100/sr resetranks|r - restore the default ranks (Thor, Kindred, Wiping, Ascender)",
    "|cffffd100/sr lock|r / |cffffd100/sr unlock|r - stop / allow whisper reservations",
    "|cffffd100/sr instance icc/rs|r  |cffffd100/sr diff 10n/10h/25n/25h|r - select the raid",
    "|cffffd100/sr show|r - open the main window",
    "|cffffd100/sr list|r - print the reserve list to chat",
    "|cffffd100/sr import|r - open the import tab",
    "|cffffd100/sr history|r / |cffffd100/sr winners|r - open the Loot History / Winners tab",
    "|cffffd100/sr scale <0.7-1.8>|r - zoom the SimpleSR windows (text + buttons)",
    "|cffffd100/sr rolls|r - toggle the roll tracker",
    "|cffffd100/sr clear|r - clear all soft + hard reserves  (|cffffd100/sr clear history|r for history)",
    "|cffffd100/sr add <player> <item>|r / |cffffd100/sr del <player> <item>|r - edit reserves",
    "|cffffd100/sr hr <player> <item>|r / |cffffd100/sr hr del <item>|r - set / remove a hard reserve",
    "|cffffd100/sr roll <item>|r - start a roll for an item (link or id)",
    "|cffffd100/sr end|r / |cffffd100/sr cancel|r - finish / cancel the current roll",
    "|cffffd100/sr default <n>|r (SRs for non-guild)  |cffffd100/sr stack on/off|r  |cffffd100/sr channel raid/rw|r",
    "|cffffd100/sr whispers on/off|r  |cffffd100/sr raidchat on/off|r  |cffffd100/sr adjust <player> <+n/-n>|r",
    "|cffffd100/sr quality <0-5>|r  |cffffd100/sr mlonly on/off|r  |cffffd100/sr consume on/off|r",
    "|cffffd100/sr test|r - simulate a boss drop and rolls (local output only)",
    "|cffffd100/sr minimap|r - show / hide the minimap button",
    "|cffffd100/sr version|r - your version / how to update  (|cffffd100/sr testupdate|r simulates a new release)",
}

local function ParseBool(v)
    v = v and v:lower()
    if v == "on" or v == "1" or v == "true" or v == "yes" then return true end
    if v == "off" or v == "0" or v == "false" or v == "no" then return false end
    return nil
end

SLASH_SIMPLESR1 = "/sr"
SLASH_SIMPLESR2 = "/simplesr"
SlashCmdList["SIMPLESR"] = function(msg)
    if not ns.db then return end
    msg = strtrim(msg or "")
    local cmd, rest = msg:match("^(%S*)%s*(.-)$")
    cmd = (cmd or ""):lower()
    local s = ns.db.settings

    if cmd == "" then
        ns.UI_Toggle()
    elseif cmd == "show" then
        ns.UI_Show()
    elseif cmd == "raid" then
        ns.UI_Show("raid")
    elseif cmd == "loot" or cmd == "items" then
        ns.UI_Show("loot")
    elseif cmd == "ranks" or cmd == "options" then
        ns.UI_Show("ranks")
    elseif cmd == "reserves" then
        ns.UI_Show("reserves")
    elseif cmd == "commands" then
        ns.UI_Show("commands")
    elseif cmd == "version" or cmd == "update" then
        ns.VersionCheck.ShowPopup()
    elseif cmd == "testupdate" then
        ns.VersionCheck.Simulate()
    elseif cmd == "minimap" then
        ns.MinimapButton.Toggle()
    elseif cmd == "resetranks" then
        ns.ResetRanks()
    elseif cmd == "newraid" then
        ns.NewRaid()
    elseif cmd == "lock" or cmd == "unlock" then
        ns.db.raid.locked = (cmd == "lock")
        ns.Print("Reserves are now %s.", ns.db.raid.locked and "|cffff4040LOCKED|r" or "|cff00ff00open|r")
        ns.Refresh()
    elseif cmd == "instance" then
        local v = rest:upper()
        if v == "ICC" or v == "RS" then ns.db.raid.instance = v end
        ns.Print("Raid: %s", ns.ActiveRaidLabel())
        ns.Refresh()
    elseif cmd == "diff" or cmd == "difficulty" then
        local v = rest:upper()
        if ns.ItemDB.difficultyNames[v] then ns.db.raid.difficulty = v end
        ns.Print("Raid: %s", ns.ActiveRaidLabel())
        ns.Refresh()
    elseif cmd == "adjust" then
        local player, delta = rest:match("^(%S+)%s+([%+%-]?%d+)$")
        if not player then ns.Print("Usage: /sr adjust <player> <+1|-1>") return end
        ns.AdjustAllowance(player, tonumber(delta))
        ns.Print("%s: %d/%d SRs (adjustment %+d this raid)", ns.NormName(player), ns.GetUsed(player),
            ns.GetAllowance(player), ns.GetAdjustment(player))
    elseif cmd == "raidchat" then
        local b = ParseBool(rest); if b ~= nil then s.raidChatReserve = b end
        PrintSettings()
    elseif cmd == "whispers" then
        local b = ParseBool(rest); if b ~= nil then s.whisperReserve = b end
        PrintSettings()
    elseif cmd == "list" then
        PrintList()
    elseif cmd == "import" then
        ns.UI_Show("import")
    elseif cmd == "history" then
        ns.UI_Show("history")
    elseif cmd == "winners" then
        ns.UI_Show("winners")
    elseif cmd == "scale" or cmd == "size" then
        local n = tonumber(rest)
        if n then ns.SetUIScale(n) end
        ns.Print("Window zoom: %d%%  (use /sr scale 1.2, or the - / + buttons in the window title)",
            math.floor((s.uiScale or 1) * 100 + 0.5))
    elseif cmd == "rolls" or cmd == "tracker" then
        ns.RollUI_Toggle()
    elseif cmd == "clear" then
        if rest:lower() == "history" then
            wipe(ns.db.history)
            ns.Print("Loot history cleared.")
        else
            wipe(ns.db.reserves)
            wipe(ns.db.hardReserves)
            ns.Print("All soft and hard reserves cleared.")
        end
        ns.Refresh()
    elseif cmd == "add" or cmd == "del" or cmd == "remove" then
        local player, item = rest:match("^(%S+)%s+(.+)$")
        local itemID = ns.ParseItemID(item)
        if not player or not itemID then
            ns.Print("Usage: /sr %s <player> <item link or id>", cmd)
            return
        end
        if cmd == "add" then
            local ok, err = ns.AddReserve(player, itemID)
            if ok then ns.Print("Added SR: %s -> %s", ns.NormName(player), ns.ItemText(itemID))
            else ns.Print("|cffff4040Not added:|r %s", err) end
        else
            local n = ns.RemoveReserve(player, itemID)
            ns.Print(n > 0 and "Removed SR: %s -> %s" or "%s has no reserve on %s",
                ns.NormName(player), ns.ItemText(itemID))
        end
        ns.Refresh()
    elseif cmd == "hr" then
        local sub, arg = rest:match("^(%S+)%s*(.*)$")
        if sub and (sub:lower() == "del" or sub:lower() == "remove") then
            local itemID = ns.ParseItemID(arg)
            if itemID and ns.db.hardReserves[itemID] then
                ns.db.hardReserves[itemID] = nil
                ns.Print("Hard reserve removed from %s", ns.ItemText(itemID))
            else
                ns.Print("Usage: /sr hr del <item>  (item must be hard reserved)")
            end
        else
            local ok, err = ns.SetHardReserve(arg, sub)
            if ok then ns.Print("Hard reserve: %s -> %s", ns.ItemText(ns.ParseItemID(arg)), ns.NormName(sub))
            else ns.Print("Usage: /sr hr <player> <item>  (%s)", tostring(err)) end
        end
        ns.Refresh()
    elseif cmd == "roll" then
        local itemID = ns.ParseItemID(rest)
        if not itemID then
            ns.Print("Usage: /sr roll <item link or id>")
            return
        end
        ns.StartManualRoll(itemID, rest:match("(|c%x+|Hitem:.-|h|r)"))
    elseif cmd == "end" then
        ns.EndRoll()
    elseif cmd == "cancel" then
        ns.CancelRoll()
    elseif cmd == "default" or cmd == "max" then
        local n = tonumber(rest)
        if n and n >= 0 then s.defaultSR = math.floor(n) end
        PrintSettings()
    elseif cmd == "stack" then
        local b = ParseBool(rest); if b ~= nil then s.allowStacking = b end
        PrintSettings()
    elseif cmd == "channel" then
        local c = rest:lower()
        if c == "raid" then s.announceChannel = "RAID"
        elseif c == "rw" or c == "raid_warning" or c == "warning" then s.announceChannel = "RAID_WARNING" end
        PrintSettings()
    elseif cmd == "quality" then
        local n = tonumber(rest)
        if n and n >= 0 and n <= 5 then s.minQuality = math.floor(n) end
        PrintSettings()
    elseif cmd == "mlonly" then
        local b = ParseBool(rest); if b ~= nil then s.onlyWhenLootMaster = b end
        PrintSettings()
    elseif cmd == "consume" then
        local b = ParseBool(rest); if b ~= nil then s.removeOnWin = b end
        PrintSettings()
    elseif cmd == "settings" or cmd == "config" then
        PrintSettings()
    elseif cmd == "test" then
        ns.RunTest()
    else
        ns.Print("Commands:")
        for _, line in ipairs(HELP) do DEFAULT_CHAT_FRAME:AddMessage("  " .. line) end
        PrintSettings()
    end
end
