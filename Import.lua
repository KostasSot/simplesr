-- SimpleSR - Import.lua
-- Parses CSV / JSON / softres.it export strings into reserve tables.
--
-- Supported input:
--   * One reserve per line by item NAME:   Player,Item Name   (also "Player: Item" / "Player - Item")
--     Names are matched against the raid + difficulty selected in the Loot tab.
--   * Plain CSV, one reserve per line:     Player,ItemID   (or ItemID,Player)
--     Separators: comma, semicolon or tab. Item links work in place of IDs.
--     Hard reserves:                       HR,Player,ItemID
--     Lines starting with # or // are comments.
--   * CSV with a header row (softres.it CSV export), e.g.
--       Item,ItemId,From,Name,Class,Spec,Note,Plus,Date
--     The player column is Name/Player/Character, the item column ItemId/Id.
--   * JSON (softres.it JSON export and generic shapes):
--       { "reserved": [ { "name": "A", "items": [123, 456] } ], "hardreserves": [...] }
--       [ { "player": "A", "itemId": 123 }, ... ]
--       { "PlayerA": [123, 456], "PlayerB": [789] }
--       { "123": ["PlayerA", "PlayerB"] }

local addonName, ns = ...

local tinsert, concat = table.insert, table.concat
local pairs, ipairs, type, tonumber, tostring = pairs, ipairs, type, tonumber, tostring
local strtrim, format = strtrim, string.format

-- Minimal JSON decoder (Lua 5.1) ----------------------------------------------------
local JSON = {}

local function jsonError(str, pos, msg)
    error(format("JSON error at position %d: %s", pos, msg), 0)
end

local function skipWS(str, pos)
    local _, e = str:find("^[ \n\r\t]*", pos)
    return e + 1
end

local parseValue

local escapes = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local function utf8char(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    end
    return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local function parseString(str, pos)
    pos = pos + 1 -- skip opening quote
    local buf = {}
    while true do
        local c = str:sub(pos, pos)
        if c == "" then jsonError(str, pos, "unterminated string") end
        if c == '"' then return concat(buf), pos + 1 end
        if c == "\\" then
            local n = str:sub(pos + 1, pos + 1)
            if n == "u" then
                local hex = str:sub(pos + 2, pos + 5)
                local cp = tonumber(hex, 16)
                if not cp then jsonError(str, pos, "bad \\u escape") end
                tinsert(buf, utf8char(cp))
                pos = pos + 6
            elseif escapes[n] then
                tinsert(buf, escapes[n])
                pos = pos + 2
            else
                jsonError(str, pos, "bad escape")
            end
        else
            local s, e = str:find('^[^"\\]+', pos)
            tinsert(buf, str:sub(s, e))
            pos = e + 1
        end
    end
end

local function parseNumber(str, pos)
    local s, e = str:find("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
    if not s then jsonError(str, pos, "bad number") end
    local n = tonumber(str:sub(s, e))
    if not n then jsonError(str, pos, "bad number") end
    return n, e + 1
end

local function parseArray(str, pos)
    local arr = {}
    pos = skipWS(str, pos + 1)
    if str:sub(pos, pos) == "]" then return arr, pos + 1 end
    while true do
        local v
        v, pos = parseValue(str, pos)
        arr[#arr + 1] = v
        pos = skipWS(str, pos)
        local c = str:sub(pos, pos)
        if c == "]" then return arr, pos + 1 end
        if c ~= "," then jsonError(str, pos, "expected ',' or ']'") end
        pos = skipWS(str, pos + 1)
    end
end

local function parseObject(str, pos)
    local obj = {}
    pos = skipWS(str, pos + 1)
    if str:sub(pos, pos) == "}" then return obj, pos + 1 end
    while true do
        if str:sub(pos, pos) ~= '"' then jsonError(str, pos, "expected key string") end
        local key
        key, pos = parseString(str, pos)
        pos = skipWS(str, pos)
        if str:sub(pos, pos) ~= ":" then jsonError(str, pos, "expected ':'") end
        pos = skipWS(str, pos + 1)
        local v
        v, pos = parseValue(str, pos)
        obj[key] = v
        pos = skipWS(str, pos)
        local c = str:sub(pos, pos)
        if c == "}" then return obj, pos + 1 end
        if c ~= "," then jsonError(str, pos, "expected ',' or '}'") end
        pos = skipWS(str, pos + 1)
    end
end

parseValue = function(str, pos)
    pos = skipWS(str, pos)
    local c = str:sub(pos, pos)
    if c == "{" then return parseObject(str, pos)
    elseif c == "[" then return parseArray(str, pos)
    elseif c == '"' then return parseString(str, pos)
    elseif c == "-" or c:match("%d") then return parseNumber(str, pos)
    elseif str:sub(pos, pos + 3) == "true" then return true, pos + 4
    elseif str:sub(pos, pos + 4) == "false" then return false, pos + 5
    elseif str:sub(pos, pos + 3) == "null" then return nil, pos + 4
    end
    jsonError(str, pos, "unexpected character '" .. c .. "'")
end

function JSON.decode(str)
    local ok, result = pcall(function()
        local v, pos = parseValue(str, 1)
        pos = skipWS(str, pos)
        if pos <= #str then jsonError(str, pos, "trailing characters") end
        return v
    end)
    if ok then return result end
    return nil, result
end

ns.JSON = JSON

-- Helpers ------------------------------------------------------------------------------
local PLAYER_KEYS = { name = true, player = true, character = true, char = true, playername = true, charactername = true }
local ITEM_KEYS = { itemid = true, item_id = true, id = true, item = true }
local ITEMS_KEYS = { items = true, itemids = true, reserves = true, reserved = true, sr = true }

local function lowerKeyLookup(obj, keyset)
    for k, v in pairs(obj) do
        if type(k) == "string" and keyset[k:lower():gsub("[%s_]", "")] then return v end
    end
    for k, v in pairs(obj) do
        if type(k) == "string" and keyset[k:lower()] then return v end
    end
    return nil
end

local function isArray(t)
    if type(t) ~= "table" then return false end
    local n = #t
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k > n then return false end
    end
    return true
end

-- Extracts an item ID from a number, a numeric string, an item link, or an object {id=..}.
local function toItemID(v)
    if type(v) == "table" then
        v = lowerKeyLookup(v, ITEM_KEYS)
    end
    return ns.ParseItemID(v)
end

-- JSON → entries -----------------------------------------------------------------------
local function collectJSON(node, entries, isHard, depth)
    if type(node) ~= "table" or depth > 12 then return end

    if not isArray(node) then
        -- Object describing one player (or one hard reserve)
        local player = lowerKeyLookup(node, PLAYER_KEYS)
        if type(player) == "string" then
            local items = lowerKeyLookup(node, ITEMS_KEYS)
            if type(items) == "table" then
                for _, it in ipairs(items) do
                    tinsert(entries, { player = player, item = toItemID(it), hard = isHard, raw = player })
                end
                return
            end
            local single = lowerKeyLookup(node, ITEM_KEYS)
            if single ~= nil then
                tinsert(entries, { player = player, item = toItemID(single), hard = isHard, raw = player })
                return
            end
        end
        -- Hard reserve object without a player ({ id = 123, note = ... })
        if isHard then
            local single = lowerKeyLookup(node, ITEM_KEYS)
            if single ~= nil and type(single) ~= "table" then
                local note = node.note or node.Note
                local who = (type(note) == "string" and note:match("^%a+$")) and note or "RaidLeader"
                tinsert(entries, { player = who, item = toItemID(single), hard = true, raw = tostring(single) })
                return
            end
        end
        -- Map shapes: { Player = {ids} } or { ["itemID"] = {names} }
        local handled = false
        for k, v in pairs(node) do
            if type(k) == "string" and isArray(v) and #v > 0 then
                local kl = k:lower()
                local keyIsItem = tonumber(k) ~= nil
                local allIDs, allNames = true, true
                for _, x in ipairs(v) do
                    if not toItemID(x) then allIDs = false end
                    if type(x) ~= "string" or tonumber(x) then allNames = false end
                end
                if keyIsItem and allNames then
                    for _, p in ipairs(v) do
                        tinsert(entries, { player = p, item = tonumber(k), hard = isHard, raw = k })
                    end
                    handled = true
                elseif not keyIsItem and allIDs and not ITEMS_KEYS[kl] and not kl:match("^hard") then
                    for _, x in ipairs(v) do
                        tinsert(entries, { player = k, item = toItemID(x), hard = isHard, raw = k })
                    end
                    handled = true
                end
            end
        end
        if handled then return end
        -- Recurse
        for k, v in pairs(node) do
            local hard = isHard or (type(k) == "string" and k:lower():match("^hard") ~= nil)
            collectJSON(v, entries, hard, depth + 1)
        end
    else
        for _, v in ipairs(node) do
            collectJSON(v, entries, isHard, depth + 1)
        end
    end
end

-- CSV → entries ------------------------------------------------------------------------
local function splitCSVLine(line)
    local sep = ","
    if not line:find(",") then
        if line:find("\t") then sep = "\t" elseif line:find(";") then sep = ";" end
    end
    local fields, i, len = {}, 1, #line
    while i <= len + 1 do
        local c = line:sub(i, i)
        if c == '"' then
            local buf, j = {}, i + 1
            while j <= len do
                local d = line:sub(j, j)
                if d == '"' then
                    if line:sub(j + 1, j + 1) == '"' then
                        tinsert(buf, '"'); j = j + 2
                    else
                        j = j + 1; break
                    end
                else
                    tinsert(buf, d); j = j + 1
                end
            end
            tinsert(fields, strtrim(concat(buf)))
            local nextSep = line:find(sep, j, true)
            i = (nextSep or len + 1) + 1
        else
            local nextSep = line:find(sep, i, true)
            if nextSep then
                tinsert(fields, strtrim(line:sub(i, nextSep - 1)))
                i = nextSep + 1
            else
                tinsert(fields, strtrim(line:sub(i)))
                break
            end
        end
    end
    return fields
end

local function looksLikeName(s)
    return type(s) == "string" and s ~= "" and not tonumber(s) and not s:find("item:", 1, true)
        and not s:find("%s") and #s <= 24
end

local function collectCSV(text, entries, skipped)
    local header = nil -- { player = idx, item = idx, itemName = idx }
    local lineNo = 0
    for rawLine in (text .. "\n"):gmatch("(.-)\r?\n") do
        lineNo = lineNo + 1
        local line = strtrim(rawLine)
        -- "Player: Item" / "Player - Item" (Discord style) -> "Player,Item"
        if line ~= "" and not line:find("[,;\t]") and not line:find("|H", 1, true) then
            if line:find(":", 1, true) then
                line = line:gsub("%s*:%s*", ",", 1)
            elseif line:find(" %- ") then
                line = line:gsub("%s+%-%s+", ",", 1)
            end
        end
        if line ~= "" and not line:match("^#") and not line:match("^//") then
            local f = splitCSVLine(line)

            -- Header detection (first meaningful line only)
            if not header and lineNo <= 3 then
                local map = {}
                for idx, name in ipairs(f) do
                    local k = name:lower():gsub("[%s_\"]", "")
                    if (k == "name" or k == "player" or k == "character" or k == "char" or k == "playername") and not map.player then
                        map.player = idx
                    elseif (k == "itemid" or k == "id") and not map.item then
                        map.item = idx
                    elseif k == "item" or k == "itemname" then
                        map.itemName = idx
                    end
                end
                if map.player and (map.item or map.itemName) then
                    header = map
                    f = nil
                end
            end

            if f then
                local player, itemID, hard, nameErr
                if header then
                    player = f[header.player]
                    itemID = header.item and ns.ParseItemID(f[header.item])
                    if not itemID and header.itemName then itemID = ns.ParseItemID(f[header.itemName]) end
                    if not itemID and header.itemName and f[header.itemName] then
                        itemID, nameErr = ns.ResolveItemName(f[header.itemName])
                    end
                else
                    local start = 1
                    if f[1] and (f[1]:upper() == "HR" or f[1]:upper() == "HARD") then
                        hard = true
                        start = 2
                    end
                    for idx = start, #f do
                        local v = f[idx]
                        local id = ns.ParseItemID(v)
                        if id and not itemID then
                            itemID = id
                        elseif not player and looksLikeName(v) then
                            player = v
                        end
                    end
                    -- No ID or link: "Player,Item Name" (the item name may itself contain commas)
                    if not itemID and #f - start >= 1 then
                        local function rest(a, b)
                            local t = {}
                            for i = a, b do tinsert(t, f[i]) end
                            return concat(t, ", ")
                        end
                        local id, err
                        if looksLikeName(f[start]) then
                            id, err = ns.ResolveItemName(rest(start + 1, #f))
                            if id then player = f[start] end
                        end
                        -- reversed order: "Item Name,Player"
                        if not id and looksLikeName(f[#f]) then
                            local id2 = ns.ResolveItemName(rest(start, #f - 1))
                            if id2 then id, player, err = id2, f[#f], nil end
                        end
                        itemID, nameErr = id, err
                    end
                end
                if player and itemID then
                    tinsert(entries, { player = player, item = itemID, hard = hard, raw = line })
                elseif nameErr then
                    tinsert(skipped, format("line %d: %s", lineNo, nameErr))
                else
                    tinsert(skipped, format("line %d: could not read player/item from \"%s\"", lineNo, line:sub(1, 40)))
                end
            end
        end
    end
end

-- Public: parse text without touching the database -----------------------------------
function ns.ParseImport(text)
    text = strtrim(text or "")
    local entries, skipped = {}, {}
    if text == "" then return entries, skipped, "empty" end
    local first = text:sub(1, 1)
    if first == "{" or first == "[" then
        local data, err = JSON.decode(text)
        if data == nil then
            tinsert(skipped, err or "invalid JSON")
            return entries, skipped, "json"
        end
        collectJSON(data, entries, false, 0)
        return entries, skipped, "json"
    end
    collectCSV(text, entries, skipped)
    return entries, skipped, "csv"
end

-- Public: parse and store. replace = wipe existing lists first.
-- Returns a summary table.
function ns.ImportText(text, replace)
    local entries, skipped, fmt = ns.ParseImport(text)
    local summary = { format = fmt, added = 0, hard = 0, players = 0, items = 0, skipped = skipped }

    if #entries == 0 then
        if #skipped == 0 then tinsert(skipped, "no reserves found in the input") end
        summary.error = true
        return summary
    end

    -- Build into fresh tables, so the live list is only touched on success.
    local reserves, hardReserves = {}, {}
    if not replace then
        for id, list in pairs(ns.db.reserves) do
            reserves[id] = {}
            for i, p in ipairs(list) do reserves[id][i] = p end
        end
        for id, p in pairs(ns.db.hardReserves) do hardReserves[id] = p end
    end

    for _, e in ipairs(entries) do
        if not e.item then
            tinsert(skipped, format("%s: missing or invalid item id", tostring(e.raw)))
        elseif e.hard then
            local ok, err = ns.SetHardReserve(e.item, e.player, hardReserves)
            if ok then summary.hard = summary.hard + 1
            else tinsert(skipped, format("HR %s: %s", tostring(e.raw), err)) end
        else
            local ok, err = ns.AddReserve(e.player, e.item, reserves)
            if ok then summary.added = summary.added + 1
            else tinsert(skipped, format("\"%s\": %s", tostring(e.raw):sub(1, 45), err)) end
        end
    end

    if summary.added == 0 and summary.hard == 0 then
        summary.error = true
        return summary
    end

    ns.db.reserves = reserves
    ns.db.hardReserves = hardReserves
    SimpleSR_DB.reserves = reserves
    SimpleSR_DB.hardReserves = hardReserves

    local seenPlayers = {}
    for id, list in pairs(reserves) do
        summary.items = summary.items + 1
        for _, p in ipairs(list) do
            local k = ns.NameKey(p)
            if not seenPlayers[k] then
                seenPlayers[k] = true
                summary.players = summary.players + 1
            end
        end
        ns.GetItem(id) -- warm the item cache for the UI
    end
    for id in pairs(hardReserves) do ns.GetItem(id) end

    ns.Refresh()
    return summary
end

function ns.FormatImportSummary(summary)
    local lines = {}
    if summary.error then
        tinsert(lines, "|cffff4040Import failed|r - nothing was changed.")
    else
        tinsert(lines, format("|cff00ff00Imported (%s):|r %d reserve(s), %d hard reserve(s).",
            summary.format:upper(), summary.added, summary.hard))
        tinsert(lines, format("List now has %d item(s) reserved by %d player(s).  Item names matched against %s.",
            summary.items, summary.players, ns.ActiveRaidLabel()))
    end
    local n = #summary.skipped
    if n > 0 then
        tinsert(lines, format("|cffffd100%d skipped:|r", n))
        for i = 1, math.min(n, 10) do tinsert(lines, "  - " .. summary.skipped[i]) end
        if n > 10 then tinsert(lines, format("  ... and %d more (see chat)", n - 10)) end
    end
    return concat(lines, "\n")
end
