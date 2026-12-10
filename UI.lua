-- SimpleSR - UI.lua
-- Main window: Raid / Loot / Reserves / Ranks / Import / History tabs.
-- 3.3.5a: no BackdropTemplate; frames call SetBackdrop directly.

local addonName, ns = ...

local CreateFrame = CreateFrame
local GameTooltip = GameTooltip
local tinsert, sort, concat, wipe = table.insert, table.sort, table.concat, wipe
local pairs, ipairs, format, date, tonumber = pairs, ipairs, string.format, date, tonumber

-- Shared helpers (also used by RollUI.lua) ---------------------------------------------------
local U = {}
ns.UIUtil = U

U.BACKDROP = {
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
}
U.INSET_BACKDROP = {
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

function U.MakeMovable(f, savedKey)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint()
        ns.db.settings[savedKey] = { point, relPoint, x, y }
    end)
end

function U.RestorePosition(f, savedKey, default)
    local p = ns.db.settings[savedKey]
    f:ClearAllPoints()
    if p then
        f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        f:SetPoint(unpack(default))
    end
end

function U.Button(parent, text, width, height)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetWidth(width or 100)
    b:SetHeight(height or 22)
    b:SetText(text)
    return b
end

function U.ItemTooltip(owner, itemID, link)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    if link and link:find("|Hitem:") then
        GameTooltip:SetHyperlink(link:match("|H(item:[^|]+)|h"))
    elseif itemID then
        GameTooltip:SetHyperlink("item:" .. itemID .. ":0:0:0:0:0:0:0")
    end
    GameTooltip:Show()
end

function U.Inset(parent)
    local box = CreateFrame("Frame", nil, parent)
    box:SetBackdrop(U.INSET_BACKDROP)
    box:SetBackdropColor(0, 0, 0, 0.6)
    box:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
    return box
end

function U.Text(parent, font, text)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    fs:SetJustifyH("LEFT")
    if text then fs:SetText(text) end
    return fs
end

local checkCount = 0
function U.Check(parent, label, getter, setter, tooltip)
    checkCount = checkCount + 1
    local name = "SimpleSRCheck" .. checkCount
    local c = CreateFrame("CheckButton", name, parent, "UICheckButtonTemplate")
    c:SetWidth(24)
    c:SetHeight(24)
    _G[name .. "Text"]:SetText(label)
    _G[name .. "Text"]:SetFontObject(GameFontHighlightSmall)
    c:SetScript("OnClick", function(self) setter(self:GetChecked() and true or false) ns.Refresh() end)
    c.Update = function(self) self:SetChecked(getter() and true or false) end
    if tooltip then
        c:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(label, 1, 1, 1)
            GameTooltip:AddLine(tooltip, nil, nil, nil, true)
            GameTooltip:Show()
        end)
        c:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    return c
end

-- EditBox that commits on Enter / focus loss.
-- InputBoxTemplate (3.3.5a) anchors its Left/Middle/Right textures by $parent name,
-- so every edit box needs a unique global name or the textures end up misplaced.
local inputCount = 0
function U.Input(parent, width, numeric, onCommit)
    inputCount = inputCount + 1
    local e = CreateFrame("EditBox", "SimpleSRInput" .. inputCount, parent, "InputBoxTemplate")
    e:SetWidth(width)
    e:SetHeight(20)
    e:SetAutoFocus(false)
    if numeric then e:SetNumeric(true) e:SetMaxLetters(2) end
    local function commit(self)
        if self.committing then return end
        self.committing = true
        onCommit(self, self:GetText())
        self.committing = false
    end
    e:SetScript("OnEnterPressed", function(self) commit(self) self:ClearFocus() end)
    e:SetScript("OnEditFocusLost", function(self) commit(self) end)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    return e
end

-- Sets text only when the user isn't typing in the box.
local function SafeSetText(editBox, text)
    if not editBox:HasFocus() then editBox:SetText(text or "") end
end

function U.ClassColor(class)
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if not c then return "|cffffffff" end
    return format("|cff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255)
end

function U.QualityColor(q)
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 4]
    return c and c.hex or "|cffa335ee"
end

-- Item display: real link if cached, otherwise the AtlasLoot name in quality color.
function U.ItemLabel(itemID)
    local _, link = ns.GetItem(itemID)
    if link then return link end
    local e = ns.ItemDB.byID[itemID]
    if e then return U.QualityColor(e[1].quality) .. "[" .. e[1].name .. "]|r" end
    return "|cff9d9d9d[item " .. tostring(itemID) .. "]|r"
end

function U.ItemShortName(itemID)
    local name = ns.GetItem(itemID)
    if name then return name end
    return ns.ItemNameFromDB(itemID) or ("item " .. itemID)
end

function U.ItemIcon(itemID)
    local _, _, _, texture = ns.GetItem(itemID)
    return texture or "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- Scroll list with reusable rows created by buildRow(content).
function U.ScrollList(parent, name, rowHeight, buildRow)
    local scroll = CreateFrame("ScrollFrame", name, parent, "UIPanelScrollFrameTemplate")
    local content = CreateFrame("Frame", nil, scroll)
    content:SetWidth(10)
    content:SetHeight(1)
    scroll:SetScrollChild(content)
    scroll:SetScript("OnSizeChanged", function(self, w)
        if w and w > 0 then content:SetWidth(w) end
    end)
    scroll.rows = {}

    function scroll:GetRow(i)
        local row = self.rows[i]
        if not row then
            row = buildRow(content)
            row:SetHeight(rowHeight)
            row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * rowHeight)
            row:SetPoint("RIGHT", content, "RIGHT", 0, 0)
            self.rows[i] = row
        end
        row:Show()
        return row
    end

    function scroll:Finish(count)
        for i = count + 1, #self.rows do self.rows[i]:Hide() end
        local w = self:GetWidth()
        if w and w > 0 then content:SetWidth(w) end
        content:SetHeight(math.max(1, count * rowHeight))
        self:UpdateScrollChildRect()
    end

    return scroll
end

-- Standard item row: icon + item text + right text, item tooltip, shift-click link.
local function BuildItemRow(content, leftWidth)
    local row = CreateFrame("Button", nil, content)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetWidth(18)
    row.icon:SetHeight(18)
    row.icon:SetPoint("LEFT", 2, 0)

    row.left = U.Text(row)
    row.left:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
    row.left:SetWidth(leftWidth)
    row.left:SetHeight(18)

    row.right = U.Text(row)
    row.right:SetPoint("LEFT", row.left, "RIGHT", 6, 0)
    row.right:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    row.right:SetHeight(18)

    row:SetScript("OnEnter", function(self)
        if self.itemID then U.ItemTooltip(self, self.itemID, self.link) end
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local function TryLinkItem(itemID, link)
    if not IsModifiedClick("CHATLINK") then return false end
    local _, l = ns.GetItem(itemID)
    l = l or link
    if l and l:find("|Hitem:") then ChatEdit_InsertLink(l) end
    return true
end

-- Raid + difficulty selector: [ICC][RS]  [10N][10H][25N][25H], anchored at the parent's top right.
-- The selected buttons are shown in green.
function U.RaidSelector(parent, yOffset)
    local sel = { inst = {}, diff = {} }
    local prev
    for _, d in ipairs({ "25H", "25N", "10H", "10N" }) do
        local b = U.Button(parent, d, 42, 20)
        if prev then b:SetPoint("RIGHT", prev, "LEFT", -2, 0) else b:SetPoint("TOPRIGHT", 0, yOffset or -4) end
        b:SetScript("OnClick", function()
            ns.db.raid.difficulty = d
            ns.Print("Raid set to %s.", ns.ActiveRaidLabel())
            ns.Refresh()
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(ns.ItemDB.difficultyNames[d], 1, 1, 1)
            GameTooltip:AddLine("Whispered / imported item names are matched against this difficulty.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        sel.diff[d] = b
        prev = b
    end
    for _, i in ipairs({ "RS", "ICC" }) do
        local b = U.Button(parent, i, 42, 20)
        b:SetPoint("RIGHT", prev, "LEFT", i == "RS" and -8 or -2, 0)
        b:SetScript("OnClick", function()
            ns.db.raid.instance = i
            ns.Print("Raid set to %s.", ns.ActiveRaidLabel())
            ns.Refresh()
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(i == "ICC" and "Icecrown Citadel" or "Ruby Sanctum", 1, 1, 1)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        sel.inst[i] = b
        prev = b
    end
    sel.label = U.Text(parent, "GameFontNormal", "Raid:")
    sel.label:SetPoint("RIGHT", prev, "LEFT", -6, 0)

    function sel:Update()
        local raid = ns.db.raid
        for k, b in pairs(self.inst) do
            if k == raid.instance then b:LockHighlight() b:SetText("|cff00ff00" .. k .. "|r")
            else b:UnlockHighlight() b:SetText(k) end
        end
        for k, b in pairs(self.diff) do
            if k == raid.difficulty then b:LockHighlight() b:SetText("|cff00ff00" .. k .. "|r")
            else b:UnlockHighlight() b:SetText(k) end
        end
    end
    return sel
end

-- Selected player (shared by Raid and Loot tabs)
local function SelectedPlayer()
    if not ns.selectedPlayer then ns.selectedPlayer = ns.NormName(UnitName("player")) end
    return ns.selectedPlayer
end

local function UsageText(name)
    local used, allowed = ns.GetUsed(name), ns.GetAllowance(name)
    local color = used > allowed and "|cffff4040" or (used == allowed and "|cffffd100" or "|cff00ff00")
    return format("%s%d/%d|r", color, used, allowed)
end

-- Main frame -----------------------------------------------------------------------------------------
local main, tabs, panels = nil, {}, {}
local currentTab = "raid"

local function SelectTab(key)
    if not panels[key] then key = "raid" end
    currentTab = key
    for k, panel in pairs(panels) do
        if k == key then panel:Show() else panel:Hide() end
    end
    for k, tab in pairs(tabs) do
        if k == key then tab:LockHighlight() else tab:UnlockHighlight() end
    end
    ns.Refresh()
end
ns.UI_SelectTab = SelectTab

-- ================================== RAID TAB ======================================================
local function BuildRaidPanel(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints(parent)

    p.status = U.Text(p, "GameFontNormalSmall")
    p.raidSel = U.RaidSelector(p, 2)
    p.status:SetPoint("TOPLEFT", 4, -2)
    p.status:SetPoint("RIGHT", p.raidSel.label, "LEFT", -8, 0)

    -- column headers
    local COLS = { name = 8, rank = 150, minus = 262, allow = 284, plus = 318, used = 352, left = 392, items = 436 }
    local function Header(text, x)
        local h = U.Text(p, "GameFontNormalSmall", text)
        h:SetPoint("TOPLEFT", x + 6, -20)
        return h
    end
    Header("Player", COLS.name)
    Header("Guild rank", COLS.rank)
    Header("SRs", COLS.allow - 4)
    Header("Used", COLS.used)
    Header("Left", COLS.left)
    Header("Reserved items", COLS.items)

    local box = U.Inset(p)
    box:SetPoint("TOPLEFT", 0, -34)
    box:SetPoint("BOTTOMRIGHT", 0, 142)

    p.list = U.ScrollList(box, "SimpleSRRaidScroll", 20, function(content)
        local row = CreateFrame("Button", nil, content)
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        row.sel = row:CreateTexture(nil, "BACKGROUND")
        row.sel:SetAllPoints()
        row.sel:SetTexture(1, 0.82, 0, 0.18)

        row.name = U.Text(row); row.name:SetPoint("LEFT", COLS.name, 0); row.name:SetWidth(136); row.name:SetHeight(18)
        row.rank = U.Text(row); row.rank:SetPoint("LEFT", COLS.rank, 0); row.rank:SetWidth(108); row.rank:SetHeight(18)

        row.minus = U.Button(row, "-", 22, 18)
        row.minus:SetPoint("LEFT", COLS.minus, 0)
        row.minus:SetScript("OnClick", function(self) ns.AdjustAllowance(self:GetParent().player, -1) end)

        row.allow = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.allow:SetPoint("LEFT", COLS.allow, 0); row.allow:SetWidth(32); row.allow:SetJustifyH("CENTER")

        row.plus = U.Button(row, "+", 22, 18)
        row.plus:SetPoint("LEFT", COLS.plus, 0)
        row.plus:SetScript("OnClick", function(self) ns.AdjustAllowance(self:GetParent().player, 1) end)

        row.used = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.used:SetPoint("LEFT", COLS.used, 0); row.used:SetWidth(30); row.used:SetJustifyH("CENTER")
        row.left = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        row.left:SetPoint("LEFT", COLS.left, 0); row.left:SetWidth(30); row.left:SetJustifyH("CENTER")
        row.items = U.Text(row); row.items:SetPoint("LEFT", COLS.items, 0); row.items:SetPoint("RIGHT", -4, 0); row.items:SetHeight(18)

        row:SetScript("OnClick", function(self)
            ns.selectedPlayer = self.player
            ns.Refresh()
        end)
        row:SetScript("OnDoubleClick", function(self)
            ns.selectedPlayer = self.player
            SelectTab("loot")
        end)
        local function tip(self)
            local owner = self.player and self or self:GetParent()
            local name = owner.player
            if not name then return end
            GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
            local base, rank = ns.GetBaseAllowance(name)
            GameTooltip:AddLine(name, 1, 1, 1)
            GameTooltip:AddDoubleLine("Guild rank", rank or "none / not in guild")
            GameTooltip:AddDoubleLine("SRs from rank", base)
            GameTooltip:AddDoubleLine("Adjustment this raid", format("%+d", ns.GetAdjustment(name)))
            GameTooltip:AddDoubleLine("Total SRs", ns.GetAllowance(name))
            GameTooltip:AddDoubleLine("Reserved now", ns.CountPlayerReserves(name))
            GameTooltip:AddDoubleLine("Spent on won items", ns.GetWon(name))
            GameTooltip:AddDoubleLine("Left", math.max(0, ns.GetLeft(name)), nil, nil, nil, 0, 1, 0)
            GameTooltip:AddLine("Click to select, double-click to pick items.", 0.6, 0.6, 0.6)
            GameTooltip:Show()
        end
        row:SetScript("OnEnter", tip)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return row
    end)
    p.list:SetPoint("TOPLEFT", 6, -6)
    p.list:SetPoint("BOTTOMRIGHT", -28, 6)

    p.empty = U.Text(box, "GameFontDisable", "Not in a group. Players with reserves will be listed here.")
    p.empty:SetPoint("CENTER")

    -- selected player detail -----------------------------------------------------------
    local detail = U.Inset(p)
    detail:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -4)
    detail:SetPoint("RIGHT", 0, 0)
    detail:SetHeight(104)

    p.selTitle = U.Text(detail, "GameFontNormal")
    p.selTitle:SetPoint("TOPLEFT", 10, -9)
    p.selTitle:SetPoint("RIGHT", -150, 0)

    p.pickBtn = U.Button(detail, "Pick Items >>", 130)
    p.pickBtn:SetPoint("TOPRIGHT", -8, -6)
    p.pickBtn:SetScript("OnClick", function() SelectTab("loot") end)

    -- item chips: icon + name + xN + X button, 3 columns x 2 rows
    local CHIP_COLS, CHIP_ROWS = 3, 2
    p.chips = {}
    for i = 1, CHIP_COLS * CHIP_ROWS do
        local col, rowN = (i - 1) % CHIP_COLS, math.floor((i - 1) / CHIP_COLS)
        local c = CreateFrame("Button", nil, detail)
        c:SetWidth(212)
        c:SetHeight(22)
        c:SetPoint("TOPLEFT", 8 + col * 218, -30 - rowN * 24)
        c:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        c.bg = c:CreateTexture(nil, "BACKGROUND")
        c.bg:SetAllPoints()
        c.bg:SetTexture(1, 1, 1, 0.06)

        c.icon = c:CreateTexture(nil, "ARTWORK")
        c.icon:SetWidth(20); c.icon:SetHeight(20)
        c.icon:SetPoint("LEFT", 1, 0)

        c.del = CreateFrame("Button", nil, c, "UIPanelButtonTemplate")
        c.del:SetWidth(22); c.del:SetHeight(18)
        c.del:SetText("|cffff4040X|r")
        c.del:SetPoint("RIGHT", -2, 0)

        c.count = c:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        c.count:SetPoint("RIGHT", c.del, "LEFT", -4, 0)

        c.name = U.Text(c)
        c.name:SetPoint("LEFT", c.icon, "RIGHT", 4, 0)
        c.name:SetPoint("RIGHT", c.count, "LEFT", -4, 0)
        c.name:SetHeight(18)

        c:SetScript("OnEnter", function(self) U.ItemTooltip(self, self.itemID) end)
        c:SetScript("OnLeave", function() GameTooltip:Hide() end)
        c:SetScript("OnClick", function(self) TryLinkItem(self.itemID) end)

        c.del:SetScript("OnClick", function(self)
            local chip = self:GetParent()
            local who = SelectedPlayer()
            if chip.isHR then
                ns.db.hardReserves[chip.itemID] = nil
                ns.Print("Hard reserve removed: %s -> %s", who, U.ItemLabel(chip.itemID))
            elseif ns.RemoveReserve(who, chip.itemID) > 0 then
                ns.Print("SR removed: %s -> %s (%d/%d)", who, U.ItemLabel(chip.itemID), ns.GetUsed(who), ns.GetAllowance(who))
            end
            ns.Refresh()
        end)
        c.del:SetScript("OnEnter", function(self)
            local chip = self:GetParent()
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(chip.isHR and "Delete this hard reserve"
                or (chip.n > 1 and "Delete 1 of the stacked SRs" or "Delete this SR"), 1, 1, 1)
            GameTooltip:Show()
        end)
        c.del:SetScript("OnLeave", function() GameTooltip:Hide() end)
        p.chips[i] = c
    end
    p.selHint = U.Text(detail, "GameFontDisableSmall")
    p.selHint:SetPoint("BOTTOMLEFT", 10, 6)

    -- bottom buttons
    local announce = U.Button(p, "Announce SR Rules", 140)
    announce:SetPoint("BOTTOMLEFT", 0, 2)
    announce:SetScript("OnClick", function() ns.AnnounceInstructions() end)

    p.lockBtn = U.Button(p, "Lock Reserves", 120)
    p.lockBtn:SetPoint("LEFT", announce, "RIGHT", 4, 0)
    p.lockBtn:SetScript("OnClick", function()
        ns.db.raid.locked = not ns.db.raid.locked
        if ns.db.raid.locked then
            ns.Announce("Soft reserves are now LOCKED.")
        else
            ns.Announce("Soft reserves are OPEN again - whisper me !sr [item].")
        end
        ns.Refresh()
    end)

    local listBtn = U.Button(p, "Announce List", 110)
    listBtn:SetPoint("LEFT", p.lockBtn, "RIGHT", 4, 0)
    listBtn:SetScript("OnClick", function() ns.AnnounceReserveList() end)

    local rolls = U.Button(p, "Roll Tracker", 100)
    rolls:SetPoint("LEFT", listBtn, "RIGHT", 4, 0)
    rolls:SetScript("OnClick", function() ns.RollUI_Toggle() end)

    local newRaid = U.Button(p, "New Raid", 100)
    newRaid:SetPoint("BOTTOMRIGHT", 0, 2)
    newRaid:SetScript("OnClick", function()
        if IsShiftKeyDown() then ns.NewRaid()
        else ns.Print("Hold Shift and click New Raid to clear all reserves and SR adjustments.") end
    end)
    newRaid:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("New Raid (Shift-click)", 1, 1, 1)
        GameTooltip:AddLine("Clears all soft reserves, hard reserves, +/- SR adjustments and the Winners tab. Loot History is kept.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    newRaid:SetScript("OnLeave", function() GameTooltip:Hide() end)

    function p:Update()
        ns.RequestGuildRoster()
        local roster = ns.GetRoster()
        local inGroup = 0
        for _, e in ipairs(roster) do if e.inGroup then inGroup = inGroup + 1 end end
        local on, off = "|cff00ff00on|r", "|cffff4040off|r"
        self.raidSel:Update()
        self.status:SetText(format("%d in group  -  reserves %s  -  !sr: whispers %s, raid chat %s",
            inGroup,
            ns.db.raid.locked and "|cffff4040LOCKED|r" or "|cff00ff00OPEN|r",
            ns.db.settings.whisperReserve and on or off,
            ns.db.settings.raidChatReserve and on or off))
        self.lockBtn:SetText(ns.db.raid.locked and "Unlock Reserves" or "Lock Reserves")

        -- reserved items per player
        local byPlayer = {}
        for id, l in pairs(ns.db.reserves) do
            for _, n in ipairs(l) do
                local k = ns.NameKey(n)
                byPlayer[k] = byPlayer[k] or {}
                tinsert(byPlayer[k], id)
            end
        end

        local selKey = ns.NameKey(SelectedPlayer())
        for i, e in ipairs(roster) do
            local row = self.list:GetRow(i)
            row.player = e.name
            local nameColor = e.inGroup and U.ClassColor(e.class) or "|cff808080"
            row.name:SetText(nameColor .. e.name .. "|r" .. ((e.inGroup and not e.online) and " |cff808080(off)|r" or ""))
            local r = ns.FindRank(e.rank)
            row.rank:SetText(e.rank and ((r and "|cffffffff" or "|cff9d9d9d") .. e.rank .. "|r") or "|cff808080-|r")
            local adj = ns.GetAdjustment(e.name)
            local allowed = ns.GetAllowance(e.name)
            local adjText = adj ~= 0 and format(adj > 0 and "|cff00ff00%d|r" or "|cffff4040%d|r", allowed) or tostring(allowed)
            row.allow:SetText(adjText)
            local used, left = ns.GetUsed(e.name), ns.GetLeft(e.name)
            row.used:SetText(used > allowed and ("|cffff4040" .. used .. "|r") or tostring(used))
            if left > 0 then row.left:SetText("|cff00ff00" .. left .. "|r")
            elseif left == 0 then row.left:SetText("|cff9d9d9d0|r")
            else row.left:SetText("|cffff4040" .. left .. "|r") end
            -- reserved items (stacks grouped), then items already won
            local names, counts, order = {}, {}, {}
            for _, id in ipairs(byPlayer[e.key] or {}) do
                if not counts[id] then counts[id] = 0; tinsert(order, id) end
                counts[id] = counts[id] + 1
            end
            for _, id in ipairs(order) do
                tinsert(names, U.ItemShortName(id) .. (counts[id] > 1 and ("|cffffd100 x" .. counts[id] .. "|r") or ""))
            end
            local listed = 0
            for _, w in ipairs(ns.GetWonItems(e.name)) do
                listed = listed + w.n
                tinsert(names, "|cff00ff00WON: " .. U.ItemShortName(w.id) .. (w.n > 1 and (" x" .. w.n) or "") .. "|r")
            end
            local won = ns.GetWon(e.name)
            if won > listed then tinsert(names, format("|cff00ff00+%d won|r", won - listed)) end
            row.items:SetText(concat(names, ", "))
            if e.key == selKey then row.sel:Show() else row.sel:Hide() end
        end
        self.list:Finish(#roster)
        if #roster == 0 then self.empty:Show() else self.empty:Hide() end

        -- detail
        local sel = SelectedPlayer()
        local base, rank = ns.GetBaseAllowance(sel)
        local adj = ns.GetAdjustment(sel)
        local selLeft = ns.GetLeft(sel)
        self.selTitle:SetText(format("|cff9d9d9dSelected player:|r  %s  |cff9d9d9d(%s)|r   SRs: %d total, %s used, %s left%s",
            sel, rank or "no guild rank", ns.GetAllowance(sel),
            ns.GetUsed(sel) > ns.GetAllowance(sel) and ("|cffff4040" .. ns.GetUsed(sel) .. "|r") or tostring(ns.GetUsed(sel)),
            selLeft > 0 and ("|cff00ff00" .. selLeft .. "|r") or (selLeft == 0 and "|cff9d9d9d0|r" or ("|cffff4040" .. selLeft .. "|r")),
            adj ~= 0 and format("  |cff9d9d9d(%d from rank, %+d this raid)|r", base, adj) or ""))
        self.pickBtn:SetText("Pick Items for " .. (#sel > 10 and sel:sub(1, 10) or sel))

        -- group stacked SRs: one chip per item with a count
        local items, idx = {}, {}
        for _, id in ipairs(byPlayer[ns.NameKey(sel)] or {}) do
            if idx[id] then
                idx[id].n = idx[id].n + 1
            else
                idx[id] = { id = id, n = 1 }
                tinsert(items, idx[id])
            end
        end
        sort(items, function(a, b) return U.ItemShortName(a.id) < U.ItemShortName(b.id) end)
        for id, who in pairs(ns.db.hardReserves) do
            if ns.SameName(who, sel) then tinsert(items, 1, { id = id, n = 1, hr = true }) end
        end
        for _, w in ipairs(ns.GetWonItems(sel)) do
            tinsert(items, { id = w.id, n = w.n, won = true })
        end

        for i, c in ipairs(self.chips) do
            local it = items[i]
            if it then
                c.itemID, c.isHR, c.n = it.id, it.hr, it.n
                c.icon:SetTexture(U.ItemIcon(it.id))
                c.name:SetText(U.ItemLabel(it.id))
                if it.hr then c.count:SetText("|cffff4040HR|r")
                elseif it.won then c.count:SetText("|cff00ff00WON" .. (it.n > 1 and (" x" .. it.n) or "") .. "|r")
                elseif it.n > 1 then c.count:SetText("|cffffd100x" .. it.n .. "|r")
                else c.count:SetText("") end
                -- won items are history: no delete button
                if it.won then c.del:Hide(); c.bg:SetTexture(0, 1, 0, 0.10)
                else c.del:Show(); c.bg:SetTexture(1, 1, 1, 0.06) end
                c:Show()
            else
                c:Hide()
            end
        end
        local extra = #items - #self.chips
        if #items == 0 then
            self.selHint:SetText("No reserves yet. Click \"Pick Items\", or the player types !sr [item] (whisper or raid chat).")
        elseif extra > 0 then
            self.selHint:SetText(format("|cffffd100+%d more item(s) - see the All Reserves tab.|r  X deletes one SR.", extra))
        else
            self.selHint:SetText("X deletes one SR (x3 = 3 SRs on that item). Green WON = item won, those SRs stay spent this raid.")
        end
    end

    return p
end

-- ================================== LOOT TAB (item picker) ===========================================
local lootBoss = {} -- [instance] = boss key

local function BuildLootPanel(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints(parent)

    local forLabel = U.Text(p, "GameFontNormal", "Reserving for:")
    forLabel:SetPoint("TOPLEFT", 4, -6)

    p.target = U.Input(p, 110, false, function(self, text)
        local n = ns.NormName(text)
        if n then ns.selectedPlayer = n end
        ns.Refresh()
    end)
    p.target:SetPoint("LEFT", forLabel, "RIGHT", 10, 0)

    p.usage = U.Text(p, "GameFontHighlightSmall")
    p.usage:SetPoint("LEFT", p.target, "RIGHT", 8, 0)
    p.usage:SetWidth(170)

    -- instance + difficulty buttons
    p.raidSel = U.RaidSelector(p, -4)

    -- boss list
    local bossBox = U.Inset(p)
    bossBox:SetPoint("TOPLEFT", 0, -30)
    bossBox:SetPoint("BOTTOMLEFT", 0, 22)
    bossBox:SetWidth(180)
    p.bossBtns = {}
    for i = 1, 14 do
        local b = CreateFrame("Button", nil, bossBox)
        b:SetHeight(22)
        b:SetPoint("TOPLEFT", 6, -6 - (i - 1) * 23)
        b:SetPoint("RIGHT", -6, 0)
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        b.sel = b:CreateTexture(nil, "BACKGROUND")
        b.sel:SetAllPoints()
        b.sel:SetTexture(1, 0.82, 0, 0.25)
        b.text = U.Text(b, "GameFontNormalSmall")
        b.text:SetPoint("LEFT", 6, 0)
        b.count = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.count:SetPoint("RIGHT", -4, 0)
        b:SetScript("OnClick", function(self)
            lootBoss[ns.db.raid.instance] = self.boss
            ns.Refresh()
        end)
        p.bossBtns[i] = b
    end

    -- item list
    local itemBox = U.Inset(p)
    itemBox:SetPoint("TOPLEFT", bossBox, "TOPRIGHT", 4, 0)
    itemBox:SetPoint("BOTTOMRIGHT", 0, 22)

    p.list = U.ScrollList(itemBox, "SimpleSRLootScroll", 22, function(content)
        local row = BuildItemRow(content, 210)
        row.mine = row:CreateTexture(nil, "BACKGROUND")
        row.mine:SetAllPoints()
        row.mine:SetTexture(0, 1, 0, 0.12)
        row:SetScript("OnClick", function(self, button)
            if TryLinkItem(self.itemID, self.link) then return end
            local who = SelectedPlayer()
            if IsAltKeyDown() then
                if ns.SameName(ns.db.hardReserves[self.itemID], who) then
                    ns.db.hardReserves[self.itemID] = nil
                    ns.Print("Hard reserve removed: %s", U.ItemLabel(self.itemID))
                else
                    ns.SetHardReserve(self.itemID, who)
                    ns.Print("Hard reserve: %s -> %s", U.ItemLabel(self.itemID), who)
                end
            elseif button == "RightButton" then
                if ns.RemoveReserve(who, self.itemID) > 0 then
                    ns.Print("Removed SR: %s -> %s", who, U.ItemLabel(self.itemID))
                end
            else
                local ok, err = ns.AddReserve(who, self.itemID)
                if ok then
                    ns.Print("SR added: %s -> %s (%d/%d)", who, U.ItemLabel(self.itemID), ns.GetUsed(who), ns.GetAllowance(who))
                else
                    ns.Print("|cffff4040Not added:|r %s. Use + in the Raid tab to give an extra SR.", err)
                end
            end
            ns.Refresh()
        end)
        return row
    end)
    p.list:SetPoint("TOPLEFT", 6, -6)
    p.list:SetPoint("BOTTOMRIGHT", -28, 6)

    p.empty = U.Text(itemBox, "GameFontDisable", "No loot data for this boss/difficulty.")
    p.empty:SetPoint("CENTER")

    local hint = U.Text(p, "GameFontDisableSmall",
        "Click: reserve for player  -  Right-click: remove  -  Alt-click: hard reserve  -  Shift-click: link in chat")
    hint:SetPoint("BOTTOMLEFT", 4, 4)

    function p:Update()
        local raid = ns.db.raid
        local who = SelectedPlayer()
        SafeSetText(self.target, who)
        local _, rank = ns.GetBaseAllowance(who)
        self.usage:SetText(format("%s SRs used  |cff9d9d9d(%s)|r", UsageText(who), rank or "no guild rank"))

        self.raidSel:Update()

        local DB = ns.ItemDB
        local bosses = DB.loot[raid.instance] and DB.loot[raid.instance][raid.difficulty] or {}
        local order = {}
        for _, key in ipairs(DB.bossOrder[raid.instance] or {}) do
            if bosses[key] then tinsert(order, key) end
        end
        local current = lootBoss[raid.instance]
        if not current or not bosses[current] then current = order[1]; lootBoss[raid.instance] = current end

        for i, b in ipairs(self.bossBtns) do
            local key = order[i]
            if key then
                b.boss = key
                b.text:SetText(DB.bossNames[key] or key)
                local n = 0
                for _, it in ipairs(bosses[key]) do
                    if ns.db.reserves[it[1]] then n = n + #ns.db.reserves[it[1]] end
                end
                b.count:SetText(n > 0 and ("|cff00ff00" .. n .. "|r") or "")
                if key == current then b.sel:Show() else b.sel:Hide() end
                b:Show()
            else
                b:Hide()
            end
        end

        local items = current and bosses[current] or {}
        local selKey = ns.NameKey(who)
        for i, it in ipairs(items) do
            local id = it[1]
            local row = self.list:GetRow(i)
            row.itemID = id
            local _, link = ns.GetItem(id)
            row.link = link
            row.icon:SetTexture(U.ItemIcon(id))
            row.left:SetText(link or (U.QualityColor(it[3]) .. "[" .. it[2] .. "]|r"))
            local parts, mine = {}, false
            local hr = ns.db.hardReserves[id]
            if hr then tinsert(parts, "|cffff4040HR: " .. hr .. "|r") end
            local counts, order2 = {}, {}
            for _, n in ipairs(ns.GetReservers(id)) do
                local k = ns.NameKey(n)
                if k == selKey then mine = true end
                if not counts[k] then counts[k] = 0; tinsert(order2, n) end
                counts[k] = counts[k] + 1
            end
            for _, n in ipairs(order2) do
                local c = counts[ns.NameKey(n)]
                local col = ns.NameKey(n) == selKey and "|cff00ff00" or "|cffffffff"
                tinsert(parts, col .. n .. (c > 1 and (" x" .. c) or "") .. "|r")
            end
            row.right:SetText(concat(parts, ", "))
            if mine or ns.SameName(hr, who) then row.mine:Show() else row.mine:Hide() end
        end
        self.list:Finish(#items)
        if #items == 0 then self.empty:Show() else self.empty:Hide() end
    end

    return p
end

-- ================================== RESERVES TAB ===================================================
-- One row per player + item (stacked SRs shown as x2), with an X button to delete it.
local function BuildReservesPanel(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints(parent)

    p.summary = U.Text(p, "GameFontNormalSmall")
    p.summary:SetPoint("TOPLEFT", 4, -2)

    local hdrItem = U.Text(p, "GameFontNormalSmall", "Item")
    hdrItem:SetPoint("TOPLEFT", 32, -18)
    local hdrPlayer = U.Text(p, "GameFontNormalSmall", "Player")
    hdrPlayer:SetPoint("TOPLEFT", 330, -18)

    local box = U.Inset(p)
    box:SetPoint("TOPLEFT", 0, -32)
    box:SetPoint("BOTTOMRIGHT", 0, 30)

    p.list = U.ScrollList(box, "SimpleSRReserveScroll", 22, function(content)
        local row = BuildItemRow(content, 290)
        row:SetScript("OnClick", function(self) TryLinkItem(self.itemID, self.link) end)

        row.del = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.del:SetWidth(22)
        row.del:SetHeight(18)
        row.del:SetText("|cffff4040X|r")
        row.del:SetPoint("RIGHT", row, "RIGHT", -4, 0)
        row.del:SetScript("OnClick", function(self)
            local r = self:GetParent()
            if r.isHR then
                if ns.SameName(ns.db.hardReserves[r.itemID], r.player) then ns.db.hardReserves[r.itemID] = nil end
                ns.Print("Hard reserve removed: %s -> %s", r.player, U.ItemLabel(r.itemID))
            elseif ns.RemoveReserve(r.player, r.itemID) > 0 then
                ns.Print("SR removed: %s -> %s (%d/%d)", r.player, U.ItemLabel(r.itemID),
                    ns.GetUsed(r.player), ns.GetAllowance(r.player))
            end
            ns.Refresh()
        end)
        row.del:SetScript("OnEnter", function(self)
            local r = self:GetParent()
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText(r.isHR and "Delete this hard reserve" or
                (r.count > 1 and "Delete one of the stacked SRs" or "Delete this SR"), 1, 1, 1)
            GameTooltip:Show()
        end)
        row.del:SetScript("OnLeave", function() GameTooltip:Hide() end)

        -- player column sits left of the X button
        row.right:ClearAllPoints()
        row.right:SetPoint("LEFT", row.left, "RIGHT", 6, 0)
        row.right:SetPoint("RIGHT", row.del, "LEFT", -6, 0)
        return row
    end)
    p.list:SetPoint("TOPLEFT", 6, -6)
    p.list:SetPoint("BOTTOMRIGHT", -28, 6)

    p.empty = U.Text(box, "GameFontDisable", "No reserves yet. Use the Loot tab, whispers (!sr [item]) or Import.")
    p.empty:SetPoint("CENTER")

    local announce = U.Button(p, "Announce List", 110)
    announce:SetPoint("BOTTOMLEFT", 0, 2)
    announce:SetScript("OnClick", function() ns.AnnounceReserveList() end)

    local hint = U.Text(p, "GameFontDisableSmall", "X deletes one SR.  Shift-click a row to link the item.")
    hint:SetPoint("LEFT", announce, "RIGHT", 10, 0)

    function p:Update()
        local db = ns.db
        local entries, players, total, items = {}, {}, 0, 0
        for id, list in pairs(db.reserves) do
            items = items + 1
            local counts, order = {}, {}
            for _, n in ipairs(list) do
                local k = ns.NameKey(n)
                if not counts[k] then counts[k] = 0; tinsert(order, n) end
                counts[k] = counts[k] + 1
                players[k] = true
                total = total + 1
            end
            for _, n in ipairs(order) do
                tinsert(entries, { id = id, player = n, count = counts[ns.NameKey(n)] })
            end
        end
        for id, who in pairs(db.hardReserves) do
            tinsert(entries, { id = id, player = who, count = 1, hr = true })
        end
        local pc = 0
        for _ in pairs(players) do pc = pc + 1 end

        local nameCache = {}
        local function iname(id)
            if not nameCache[id] then nameCache[id] = U.ItemShortName(id) end
            return nameCache[id]
        end
        sort(entries, function(a, b)
            local na, nb = iname(a.id), iname(b.id)
            if na ~= nb then return na < nb end
            if a.hr ~= b.hr then return a.hr and true or false end
            return a.player < b.player
        end)

        self.summary:SetText(format("%d reserves  -  %d players  -  %d items", total, pc, items))

        for i, e in ipairs(entries) do
            local row = self.list:GetRow(i)
            local _, link = ns.GetItem(e.id)
            row.itemID, row.link = e.id, link
            row.player, row.count, row.isHR = e.player, e.count, e.hr
            row.icon:SetTexture(U.ItemIcon(e.id))
            row.left:SetText(U.ItemLabel(e.id))
            if e.hr then
                row.right:SetText("|cffff4040HR|r  " .. e.player)
            else
                row.right:SetText(e.player .. (e.count > 1 and format("  |cffffd100x%d|r", e.count) or ""))
            end
        end
        self.list:Finish(#entries)
        if #entries == 0 then self.empty:Show() else self.empty:Hide() end
    end

    return p
end

-- ================================== RANKS & OPTIONS TAB =============================================
local MAX_RANKS = 10

local function BuildRanksPanel(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints(parent)

    local title = U.Text(p, "GameFontNormal", "Guild ranks  (top = highest)")
    title:SetPoint("TOPLEFT", 4, -4)
    local hdr1 = U.Text(p, "GameFontNormalSmall", "Rank name (as in the guild)")
    hdr1:SetPoint("TOPLEFT", 58, -24)
    local hdr2 = U.Text(p, "GameFontNormalSmall", "SRs")
    hdr2:SetPoint("TOPLEFT", 236, -24)

    local function ranks() return ns.db.settings.guildRanks end

    p.rows = {}
    for i = 1, MAX_RANKS do
        local row = CreateFrame("Frame", nil, p)
        row:SetHeight(24)
        row:SetWidth(330)
        row:SetPoint("TOPLEFT", 4, -40 - (i - 1) * 26)

        row.up = CreateFrame("Button", nil, row)
        row.up:SetWidth(22); row.up:SetHeight(22)
        row.up:SetPoint("LEFT", 0, 0)
        row.up:SetNormalTexture("Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Up")
        row.up:SetPushedTexture("Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Down")
        row.up:SetDisabledTexture("Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Disabled")
        row.up:SetHighlightTexture("Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Highlight", "ADD")
        row.up:SetScript("OnClick", function()
            local r = ranks()
            if i > 1 then r[i], r[i - 1] = r[i - 1], r[i] end
            ns.Refresh()
        end)

        row.down = CreateFrame("Button", nil, row)
        row.down:SetWidth(22); row.down:SetHeight(22)
        row.down:SetPoint("LEFT", row.up, "RIGHT", 0, 0)
        row.down:SetNormalTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up")
        row.down:SetPushedTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Down")
        row.down:SetDisabledTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Disabled")
        row.down:SetHighlightTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Highlight", "ADD")
        row.down:SetScript("OnClick", function()
            local r = ranks()
            if i < #r then r[i], r[i + 1] = r[i + 1], r[i] end
            ns.Refresh()
        end)

        row.name = U.Input(row, 160, false, function(self, text)
            local r = ranks()[i]
            text = strtrim(text or "")
            if r and text ~= "" then r.name = text end
            ns.Refresh()
        end)
        row.name:SetPoint("LEFT", row.down, "RIGHT", 10, 0)

        row.sr = U.Input(row, 30, true, function(self, text)
            local r = ranks()[i]
            local n = tonumber(text)
            if r and n then r.sr = n end
            ns.Refresh()
        end)
        row.sr:SetPoint("LEFT", row.name, "RIGHT", 12, 0)

        row.del = U.Button(row, "X", 24, 20)
        row.del:SetPoint("LEFT", row.sr, "RIGHT", 8, 0)
        row.del:SetScript("OnClick", function()
            table.remove(ranks(), i)
            ns.Refresh()
        end)
        p.rows[i] = row
    end

    p.addBtn = U.Button(p, "Add Rank", 100)
    p.addBtn:SetPoint("TOPLEFT", 4, -46 - MAX_RANKS * 26)
    p.addBtn:SetScript("OnClick", function()
        local r = ranks()
        if #r < MAX_RANKS then tinsert(r, { name = "New Rank", sr = ns.db.settings.defaultSR }) end
        ns.Refresh()
    end)

    local loadBtn = U.Button(p, "Load From My Guild", 150)
    loadBtn:SetPoint("LEFT", p.addBtn, "RIGHT", 6, 0)
    loadBtn:SetScript("OnClick", function() ns.LoadGuildRanks() end)

    local resetBtn = U.Button(p, "Reset to Default", 130)
    resetBtn:SetPoint("LEFT", loadBtn, "RIGHT", 6, 0)
    resetBtn:SetScript("OnClick", function()
        if IsShiftKeyDown() then ns.ResetRanks()
        else ns.Print("Hold Shift and click Reset to Default to restore Thor, Kindred, Wiping, Ascender.") end
    end)
    resetBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Reset to Default (Shift-click)", 1, 1, 1)
        GameTooltip:AddLine("Replaces the list with: Thor 4, Kindred 3, Wiping 2, Ascender 1.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    resetBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local defLabel = U.Text(p, "GameFontHighlightSmall", "SRs for players without a listed rank (other guilds, pugs):")
    defLabel:SetPoint("TOPLEFT", p.addBtn, "BOTTOMLEFT", 0, -12)
    p.defaultSR = U.Input(p, 30, true, function(self, text)
        local n = tonumber(text)
        if n then ns.db.settings.defaultSR = n end
        ns.Refresh()
    end)
    p.defaultSR:SetPoint("LEFT", defLabel, "RIGHT", 10, 0)

    local note = U.Text(p, "GameFontDisableSmall",
        "Ranks are matched by name with your guild roster. Changes apply instantly.\nUse +/- in the Raid tab to change one player's SRs for the current raid only.")
    note:SetPoint("TOPLEFT", defLabel, "BOTTOMLEFT", 0, -10)

    -- options (right column)
    local optTitle = U.Text(p, "GameFontNormal", "Options")
    optTitle:SetPoint("TOPLEFT", 380, -4)
    local s = function() return ns.db.settings end
    local opts = {
        { "Accept whisper reservations (!sr [item])", "whisperReserve",
            "Raid members whisper you \"!sr [item]\" to reserve. Their rank limit is enforced automatically." },
        { "Accept !sr [item] typed in raid chat", "raidChatReserve",
            "Players can type \"!sr [item]\" in raid or party chat. The confirmation is whispered to them." },
        { "Hide !sr whispers and replies in my chat", "hideWhispers",
            "A short summary line is printed instead." },
        { "Whispered items must match selected raid", "validateItems",
            "Rejects items from the wrong difficulty (e.g. a 10-man item in a 25-man raid)." },
        { "Allow stacking (same item reserved twice)", "allowStacking",
            "A player may spend several SRs on one item to get extra rolls." },
        { "Consume SR when the item is won", "removeOnWin",
            "The won item still counts as a used SR for this raid." },
        { "Announce loot only as master looter / leader", "onlyWhenLootMaster", nil },
        { "Show roll tracker when SR loot drops", "autoShowRollFrame", nil },
    }
    p.checks = {}
    for i, o in ipairs(opts) do
        local key = o[2]
        local c = U.Check(p, o[1], function() return s()[key] end, function(v) s()[key] = v end, o[3])
        c:SetPoint("TOPLEFT", 376, -22 - (i - 1) * 26)
        tinsert(p.checks, c)
    end
    local rw = U.Check(p, "Use Raid Warning for announcements",
        function() return s().announceChannel == "RAID_WARNING" end,
        function(v) s().announceChannel = v and "RAID_WARNING" or "RAID" end,
        "Needs raid leader or assist; falls back to raid chat otherwise.")
    rw:SetPoint("TOPLEFT", 376, -22 - #opts * 26)
    tinsert(p.checks, rw)
    local mm = U.Check(p, "Show minimap button",
        function() return ns.MinimapButton.IsShown() end,
        function(v) ns.MinimapButton.SetShown(v) end,
        "Left-click opens SimpleSR, right-click the Roll Tracker, drag to move it. Same as /sr minimap.")
    mm:SetPoint("TOPLEFT", 376, -22 - (#opts + 1) * 26)
    tinsert(p.checks, mm)

    local qLabel = U.Text(p, "GameFontHighlightSmall", "Announce unreserved drops of quality:")
    qLabel:SetPoint("TOPLEFT", 380, -30 - (#opts + 2) * 26)
    p.qBtns = {}
    local prev
    for _, q in ipairs({ 2, 3, 4, 5 }) do
        local b = U.Button(p, ({ [2] = "Green", [3] = "Blue", [4] = "Epic", [5] = "Legend" })[q], 60, 20)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 2, 0) else b:SetPoint("TOPLEFT", qLabel, "BOTTOMLEFT", 0, -4) end
        b:SetScript("OnClick", function() s().minQuality = q ns.Refresh() end)
        p.qBtns[q] = b
        prev = b
    end

    function p:Update()
        local r = ranks()
        for i, row in ipairs(self.rows) do
            local rank = r[i]
            if rank then
                SafeSetText(row.name, rank.name)
                SafeSetText(row.sr, tostring(rank.sr or 0))
                if i == 1 then row.up:Disable() else row.up:Enable() end
                if i == #r then row.down:Disable() else row.down:Enable() end
                row:Show()
            else
                row:Hide()
            end
        end
        if #r >= MAX_RANKS then self.addBtn:Disable() else self.addBtn:Enable() end
        SafeSetText(self.defaultSR, tostring(ns.db.settings.defaultSR or 0))
        for _, c in ipairs(self.checks) do c:Update() end
        for q, b in pairs(self.qBtns) do
            if q == ns.db.settings.minQuality then b:LockHighlight() else b:UnlockHighlight() end
        end
    end

    return p
end

-- ================================== IMPORT TAB =======================================================
local function BuildImportPanel(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints(parent)

    local help = U.Text(p, "GameFontNormalSmall",
        "One reserve per line:  |cffffffffPlayer, Item Name|r   (e.g.  Kostas, Bryntroll the Bone Arbiter)\n"
        .. "Also works: Player: Item  /  Player - Item  /  Player,ItemID  /  HR,Player,Item  /  softres.it CSV or JSON.")
    help:SetPoint("TOPLEFT", 4, -2)
    help:SetPoint("RIGHT", -4, 0)

    p.matchText = U.Text(p, "GameFontHighlightSmall")
    p.matchText:SetPoint("TOPLEFT", 4, -30)

    local box = U.Inset(p)
    box:SetBackdropColor(0, 0, 0, 0.8)
    box:SetPoint("TOPLEFT", 0, -44)
    box:SetPoint("BOTTOMRIGHT", 0, 170)

    local scroll = CreateFrame("ScrollFrame", "SimpleSRImportScroll", box, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 8, -8)
    scroll:SetPoint("BOTTOMRIGHT", -28, 8)

    local edit = CreateFrame("EditBox", "SimpleSRImportEditBox", scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetFontObject(ChatFontNormal)
    edit:SetWidth(620)
    edit:SetHeight(176)
    edit:SetMaxLetters(0)
    edit:EnableMouse(true)
    edit:SetScript("OnEscapePressed", edit.ClearFocus)
    edit:SetScript("OnTextChanged", function() scroll:UpdateScrollChildRect() end)
    edit:SetScript("OnCursorChanged", function(self, x, y, w, h)
        local offset, height = scroll:GetVerticalScroll(), scroll:GetHeight()
        y = -y
        if y < offset then
            scroll:SetVerticalScroll(y)
        elseif y + h > offset + height then
            scroll:SetVerticalScroll(math.max(0, y + h - height))
        end
    end)
    scroll:SetScrollChild(edit)
    scroll:SetScript("OnSizeChanged", function(self, w, h)
        if w and w > 0 then edit:SetWidth(w) end
        if h and h > 0 then edit:SetHeight(h) end
    end)
    box:EnableMouse(true)
    box:SetScript("OnMouseDown", function() edit:SetFocus() end)

    local replace = CreateFrame("CheckButton", "SimpleSRReplaceCheck", p, "UICheckButtonTemplate")
    replace:SetWidth(24)
    replace:SetHeight(24)
    replace:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -4)
    replace:SetChecked(true)
    _G["SimpleSRReplaceCheckText"]:SetText("Replace existing list (uncheck to merge)")

    local parse = U.Button(p, "Parse & Save", 110)
    parse:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", 0, -4)

    local clearText = U.Button(p, "Clear Text", 90)
    clearText:SetPoint("RIGHT", parse, "LEFT", -4, 0)
    clearText:SetScript("OnClick", function() edit:SetText("") edit:SetFocus() end)

    local result = U.Text(p, "GameFontHighlightSmall", "")
    result:SetPoint("TOPLEFT", replace, "BOTTOMLEFT", 4, -6)
    result:SetPoint("RIGHT", p, "RIGHT", -4, 0)
    result:SetJustifyV("TOP")

    parse:SetScript("OnClick", function()
        edit:ClearFocus()
        local summary = ns.ImportText(edit:GetText(), replace:GetChecked() and true or false)
        local text = ns.FormatImportSummary(summary)
        result:SetText(text)
        for line in text:gmatch("[^\n]+") do
            if not line:match("^  ") then ns.Print(line) end
        end
        for _, why in ipairs(summary.skipped) do ns.Print("  skipped: %s", why) end
    end)

    function p:Update()
        self.matchText:SetText(format("Item names are matched against: |cff00ff00%s|r  (change raid/difficulty on the Loot tab)",
            ns.ActiveRaidLabel()))
    end
    return p
end

-- ================================== HISTORY TAB ======================================================
local function BuildHistoryPanel(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints(parent)

    p.summary = U.Text(p, "GameFontNormalSmall")
    p.summary:SetPoint("TOPLEFT", 4, -2)

    local box = U.Inset(p)
    box:SetPoint("TOPLEFT", 0, -16)
    box:SetPoint("BOTTOMRIGHT", 0, 30)

    p.list = U.ScrollList(box, "SimpleSRHistoryScroll", 20, function(content)
        local row = BuildItemRow(content, 260)
        row:SetScript("OnClick", function(self) TryLinkItem(self.itemID, self.link) end)
        return row
    end)
    p.list:SetPoint("TOPLEFT", 6, -6)
    p.list:SetPoint("BOTTOMRIGHT", -28, 6)

    p.empty = U.Text(box, "GameFontDisable", "No loot awarded yet.")
    p.empty:SetPoint("CENTER")

    local clear = U.Button(p, "Clear History", 110)
    clear:SetPoint("BOTTOMRIGHT", 0, 2)
    clear:SetScript("OnClick", function()
        if IsShiftKeyDown() then
            wipe(ns.db.history)
            ns.Print("Loot history cleared.")
            ns.Refresh()
        else
            ns.Print("Hold Shift and click Clear History to wipe the history.")
        end
    end)

    local hint = U.Text(p, "GameFontDisableSmall", "Newest first. Shift-click a row to link the item.")
    hint:SetPoint("BOTTOMLEFT", 4, 8)

    function p:Update()
        local h = ns.db.history
        local n = #h
        self.summary:SetText(format("%d item(s) awarded", n))
        for i = 1, n do
            local e = h[n - i + 1]
            local row = self.list:GetRow(i)
            row.itemID, row.link = e.itemID, e.itemLink
            row.icon:SetTexture(U.ItemIcon(e.itemID))
            row.left:SetText(e.itemLink or U.ItemLabel(e.itemID))
            local rollText = e.roll and format(" (%d)", e.roll) or ""
            row.right:SetText(format("|cff9d9d9d%s|r  %s |cffffd100%s%s|r",
                date("%m/%d %H:%M", e.timestamp or 0), e.winner or "?", e.kind or "", rollText))
        end
        self.list:Finish(n)
        if n == 0 then self.empty:Show() else self.empty:Hide() end
    end

    return p
end

-- ================================== COMMANDS TAB =====================================================
-- Reference of every slash command and every !sr chat command. Static text in a scroll list.
local COMMANDS = {
    { "Raiders: whisper the raid leader (or type in raid chat if enabled)" },
    { "!sr [item]", "Reserve an item (1 SR). Item name or shift-click link." },
    { "!sr 3 [item]", "Put 3 SRs on one item = 3 rolls (also: [item] x3, all [item])." },
    { "!sr", "Show your reserves." },
    { "!sr left", "How many SRs you have left (also: remaining, count, srs)." },
    { "!sr remove [item]", "Remove 1 SR from an item (also: del, -)." },
    { "!sr remove all [item]", "Remove every SR you put on that item." },
    { "!sr help", "Short help, whispered back." },
    {},
    { "Windows" },
    { "/sr", "Open / close SimpleSR (or left-click the minimap button)." },
    { "/sr raid  /sr loot  /sr ranks", "Open the Raid / Loot (ICC/RS) / Ranks & Options tab." },
    { "/sr reserves  /sr import", "Open the All Reserves / Import tab." },
    { "/sr history  /sr winners", "Open the Loot History / Winners tab." },
    { "/sr rolls", "Open / close the Roll Tracker (or right-click the minimap button)." },
    { "/sr scale 1.2", "Zoom the windows (0.7 - 1.8). Same as the - / + buttons." },
    { "/sr minimap", "Show / hide the minimap button." },
    {},
    { "Raid setup" },
    { "/sr newraid", "Clear reserves, +/- adjustments and winners for a new raid." },
    { "/sr instance icc|rs", "Select Icecrown Citadel or Ruby Sanctum." },
    { "/sr diff 10n|10h|25n|25h", "Select the difficulty." },
    { "/sr lock  /sr unlock", "Stop / allow new reservations." },
    { "/sr adjust <player> +1|-1", "Give or take SRs from one player for this raid." },
    { "/sr list", "Announce the reserve list in chat." },
    { "/sr settings", "Print the current settings." },
    {},
    { "Reserves" },
    { "/sr add <player> <item>", "Add a reserve for a player." },
    { "/sr del <player> <item>", "Remove a player's reserve." },
    { "/sr hr <player> <item>", "Hard reserve: the item goes to that player, no roll." },
    { "/sr hr del <item>", "Remove a hard reserve." },
    { "/sr clear", "Clear all soft + hard reserves." },
    { "/sr clear history", "Clear the loot history." },
    {},
    { "Rolls" },
    { "/sr roll <item>", "Start a roll for an item (link or item ID)." },
    { "/sr end", "End the roll and announce the winner." },
    { "/sr cancel", "Cancel the current roll." },
    { "/sr test", "Simulate a boss drop and rolls (only you see it)." },
    {},
    { "Options" },
    { "/sr default <n>", "SRs for players not in the guild." },
    { "/sr whispers on|off", "Accept !sr by whisper." },
    { "/sr raidchat on|off", "Accept !sr typed in raid chat." },
    { "/sr stack on|off", "Allow several SRs on the same item." },
    { "/sr channel raid|rw", "Announce in raid chat or raid warning." },
    { "/sr quality 0-5", "Lowest quality announced for unreserved drops (4 = epic)." },
    { "/sr mlonly on|off", "Announce loot only as master looter / leader." },
    { "/sr consume on|off", "A won item uses up the SR." },
    { "/sr resetranks", "Restore the default ranks (Thor, Kindred, Wiping, Ascender)." },
    {},
    { "Updates" },
    { "/sr version", "Show your version and the download link." },
    { "/sr testupdate", "Pretend a new version exists (to see the Update button)." },
}

local function BuildCommandsPanel(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints(parent)

    local intro = U.Text(p, "GameFontNormalSmall",
        "All commands. Type them in chat. |cff9d9d9d(/simplesr works too)|r")
    intro:SetPoint("TOPLEFT", 4, -2)

    local box = U.Inset(p)
    box:SetPoint("TOPLEFT", 0, -20)
    box:SetPoint("BOTTOMRIGHT", 0, 4)

    p.list = U.ScrollList(box, "SimpleSRCommandsScroll", 18, function(content)
        local row = CreateFrame("Frame", nil, content)
        row.cmd = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.cmd:SetPoint("LEFT", 10, 0)
        row.cmd:SetWidth(230)
        row.cmd:SetJustifyH("LEFT")
        row.desc = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.desc:SetPoint("LEFT", row.cmd, "RIGHT", 8, 0)
        row.desc:SetPoint("RIGHT", row, "RIGHT", -6, 0)
        row.desc:SetJustifyH("LEFT")
        row.desc:SetHeight(18)
        return row
    end)
    p.list:SetPoint("TOPLEFT", 6, -6)
    p.list:SetPoint("BOTTOMRIGHT", -28, 6)

    function p:Update()
        for i, c in ipairs(COMMANDS) do
            local row = self.list:GetRow(i)
            if c[2] then
                row.cmd:SetText("|cffffd100" .. c[1]:gsub("|", "||") .. "|r")
                row.desc:SetText(c[2])
            elseif c[1] then
                row.cmd:SetText("|cff00ccff" .. c[1] .. "|r")
                row.desc:SetText("")
            else
                row.cmd:SetText("")
                row.desc:SetText("")
            end
            -- section titles span the whole row
            row.cmd:SetWidth((c[1] and not c[2]) and 700 or 230)
        end
        self.list:Finish(#COMMANDS)
    end

    return p
end

-- ================================== WINNERS TAB ======================================================
-- Simple list: winner, item, winning roll (newest first).
local function BuildWinnersPanel(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints(parent)

    p.summary = U.Text(p, "GameFontNormalSmall")
    p.summary:SetPoint("TOPLEFT", 4, -2)

    local h1 = U.Text(p, "GameFontNormal", "Winner")
    h1:SetPoint("TOPLEFT", 12, -20)
    local h2 = U.Text(p, "GameFontNormal", "Item")
    h2:SetPoint("TOPLEFT", 180, -20)
    local h3 = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h3:SetText("Roll")
    h3:SetPoint("TOPRIGHT", -48, -20)

    local box = U.Inset(p)
    box:SetPoint("TOPLEFT", 0, -36)
    box:SetPoint("BOTTOMRIGHT", 0, 4)

    p.list = U.ScrollList(box, "SimpleSRWinnersScroll", 24, function(content)
        local row = CreateFrame("Button", nil, content)
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

        row.winner = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.winner:SetPoint("LEFT", 6, 0)
        row.winner:SetWidth(160)
        row.winner:SetJustifyH("LEFT")

        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetWidth(20); row.icon:SetHeight(20)
        row.icon:SetPoint("LEFT", 168, 0)

        row.roll = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
        row.roll:SetPoint("RIGHT", -14, 0)
        row.roll:SetWidth(60)
        row.roll:SetJustifyH("CENTER")

        row.item = U.Text(row, "GameFontHighlight")
        row.item:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.item:SetPoint("RIGHT", row.roll, "LEFT", -8, 0)
        row.item:SetHeight(20)

        row:SetScript("OnEnter", function(self)
            if self.itemID then U.ItemTooltip(self, self.itemID, self.link) end
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:SetScript("OnClick", function(self) TryLinkItem(self.itemID, self.link) end)
        return row
    end)
    p.list:SetPoint("TOPLEFT", 6, -6)
    p.list:SetPoint("BOTTOMRIGHT", -28, 6)

    p.empty = U.Text(box, "GameFontDisable", "No winners in this raid yet.")
    p.empty:SetPoint("CENTER")

    function p:Update()
        -- only wins since the last "New Raid"
        local since = ns.db.raid.startedAt or 0
        local h = {}
        for _, e in ipairs(ns.db.history) do
            if (e.timestamp or 0) >= since then tinsert(h, e) end
        end
        local n = #h
        if since > 0 then
            self.summary:SetText(format("%d winner(s) this raid  |cff9d9d9d(since New Raid at %s - older wins are in Loot History)|r",
                n, date("%m/%d %H:%M", since)))
        else
            self.summary:SetText(format("%d winner(s)  |cff9d9d9d(click New Raid on the Raid tab to start a fresh list)|r", n))
        end
        for i = 1, n do
            local e = h[n - i + 1]
            local row = self.list:GetRow(i)
            row.itemID, row.link = e.itemID, e.itemLink
            row.winner:SetText(e.winner or "?")
            row.icon:SetTexture(U.ItemIcon(e.itemID))
            row.item:SetText(e.itemLink or U.ItemLabel(e.itemID))
            if e.roll then
                row.roll:SetText("|cff00ff00" .. e.roll .. "|r")
            else
                row.roll:SetText("|cff9d9d9d-|r")
            end
        end
        self.list:Finish(n)
        if n == 0 then self.empty:Show() else self.empty:Hide() end
    end

    return p
end

-- ================================== MAIN FRAME ======================================================
local function BuildMain()
    main = CreateFrame("Frame", "SimpleSRMainFrame", UIParent)
    local MIN_W, MIN_H = 840, 500 -- 7 tabs need ~800px
    local size = ns.db.settings.mainSize
    main:SetWidth(math.max(MIN_W, size and size[1] or 880))
    main:SetHeight(math.max(MIN_H, size and size[2] or 620))
    main:SetResizable(true)
    main:SetMinResize(MIN_W, MIN_H)
    main:SetMaxResize(1600, 1100)
    main:SetFrameStrata("DIALOG")
    main:SetBackdrop(U.BACKDROP)
    main:SetToplevel(true)
    U.MakeMovable(main, "mainPos")
    U.RestorePosition(main, "mainPos", { "CENTER", UIParent, "CENTER", 0, 60 })
    main:Hide()
    tinsert(UISpecialFrames, "SimpleSRMainFrame") -- close with Escape

    local title = main:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -16)
    title:SetText("SimpleSR - Soft Reserves")

    local close = CreateFrame("Button", nil, main, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -6, -6)

    -- Update button (top-left), only visible when a newer version exists
    local updateBtn = U.Button(main, "|cff00ff00Update|r", 80, 20)
    updateBtn:SetPoint("TOPLEFT", 16, -12)
    updateBtn:SetScript("OnClick", function() ns.VersionCheck.ShowPopup() end)
    updateBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:AddLine("New version available")
        GameTooltip:AddLine(format("%s -> |cff00ff00%s|r", ns.version, ns.VersionCheck.latest or "?"), 1, 1, 1)
        GameTooltip:AddLine("Click for the download link.", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    updateBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    if ns.VersionCheck.latest then updateBtn:Show() else updateBtn:Hide() end
    main.updateBtn = updateBtn

    local verText = main:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    verText:SetPoint("TOP", title, "BOTTOM", 0, -2)
    verText:SetText("v" .. ns.version)

    -- zoom: scales the whole window (text, buttons, lists)
    local zoomIn = U.Button(main, "+", 24, 20)
    zoomIn:SetPoint("RIGHT", close, "LEFT", -2, 1)
    zoomIn:SetScript("OnClick", function() ns.SetUIScale((ns.db.settings.uiScale or 1) + 0.1) end)
    local zoomOut = U.Button(main, "-", 24, 20)
    zoomOut:SetPoint("RIGHT", zoomIn, "LEFT", -2, 0)
    zoomOut:SetScript("OnClick", function() ns.SetUIScale((ns.db.settings.uiScale or 1) - 0.1) end)
    main.zoomText = main:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    main.zoomText:SetPoint("RIGHT", zoomOut, "LEFT", -4, 0)
    for _, b in ipairs({ zoomIn, zoomOut }) do
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(self == zoomIn and "Bigger" or "Smaller", 1, 1, 1)
            GameTooltip:AddLine("Zooms the SimpleSR windows (text and buttons).", 0.8, 0.8, 0.8)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    main:SetScale(ns.db.settings.uiScale or 1)
    main.zoomText:SetText(format("Zoom %d%%", math.floor((ns.db.settings.uiScale or 1) * 100 + 0.5)))

    -- resize grip (bottom-right corner); right-click resets the size
    local grip = CreateFrame("Button", nil, main)
    grip:SetWidth(16)
    grip:SetHeight(16)
    grip:SetPoint("BOTTOMRIGHT", -8, 8)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:RegisterForClicks("RightButtonUp")
    grip:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then main:StartSizing("BOTTOMRIGHT") end
    end)
    grip:SetScript("OnMouseUp", function()
        main:StopMovingOrSizing()
        ns.db.settings.mainSize = { math.floor(main:GetWidth() + 0.5), math.floor(main:GetHeight() + 0.5) }
        local point, _, relPoint, x, y = main:GetPoint()
        ns.db.settings.mainPos = { point, relPoint, x, y }
        ns.Refresh()
    end)
    grip:SetScript("OnClick", function()
        ns.db.settings.mainSize = nil
        main:SetWidth(880)
        main:SetHeight(620)
        ns.Refresh()
    end)
    grip:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Drag to resize", 1, 1, 1)
        GameTooltip:AddLine("Right-click to reset the size.", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function() GameTooltip:Hide() end)
    main:SetScript("OnSizeChanged", function() ns.Refresh() end)

    local body = CreateFrame("Frame", nil, main)
    body:SetPoint("TOPLEFT", 18, -70)
    body:SetPoint("BOTTOMRIGHT", -18, 18)

    local defs = {
        { "raid", "Raid", BuildRaidPanel },
        { "loot", "Loot (ICC/RS)", BuildLootPanel },
        { "reserves", "All Reserves", BuildReservesPanel },
        { "ranks", "Ranks & Options", BuildRanksPanel },
        { "import", "Import", BuildImportPanel },
        { "history", "Loot History", BuildHistoryPanel },
        { "winners", "Winners", BuildWinnersPanel },
        { "commands", "Commands", BuildCommandsPanel },
    }
    local prev
    for _, d in ipairs(defs) do
        local key = d[1]
        local tab = U.Button(main, d[2], 100, 22)
        if prev then tab:SetPoint("LEFT", prev, "RIGHT", 2, 0)
        else tab:SetPoint("TOPLEFT", 18, -40) end
        tab:SetScript("OnClick", function() SelectTab(key) end)
        tabs[key] = tab
        panels[key] = d[3](body)
        panels[key]:Hide()
        prev = tab
    end

    main:SetScript("OnShow", function() ns.RequestGuildRoster() ns.Refresh() end)
end

-- Called by VersionCheck when a newer version is seen.
function ns.UI_UpdateAvailable()
    if main and main.updateBtn then main.updateBtn:Show() end
end

-- Zoom both SimpleSR windows (0.7 - 1.8), saved between sessions.
function ns.SetUIScale(v)
    v = math.floor(math.max(0.7, math.min(1.8, v)) * 10 + 0.5) / 10
    ns.db.settings.uiScale = v
    if main then
        main:SetScale(v)
        main.zoomText:SetText(format("Zoom %d%%", math.floor(v * 100 + 0.5)))
    end
    if SimpleSRRollFrame and SimpleSRRollFrame.SetScale then SimpleSRRollFrame:SetScale(v) end
end

function ns.UI_Show(tab)
    if not main then BuildMain() end
    main:Show()
    SelectTab(tab or currentTab)
end

function ns.UI_Toggle()
    if not main then BuildMain() end
    if main:IsShown() then main:Hide() else ns.UI_Show(currentTab) end
end

function ns.AnnounceReserveList()
    local ids = {}
    for id in pairs(ns.db.reserves) do tinsert(ids, id) end
    sort(ids, function(a, b) return U.ItemShortName(a) < U.ItemShortName(b) end)
    if #ids == 0 then ns.Print("Nothing to announce.") return end
    ns.Announce("Soft reserves:")
    for _, id in ipairs(ids) do
        ns.Announce(ns.ItemChatText(id, ns.ItemNameFromDB(id)) .. ": " .. concat(ns.GetReservers(id), ", "))
    end
end

-- Refresh wiring (throttled to once per frame) ------------------------------------------------------
local refreshPending = false
local refreshFrame = CreateFrame("Frame")
refreshFrame:Hide()
refreshFrame:SetScript("OnUpdate", function(self)
    self:Hide()
    refreshPending = false
    if main and main:IsShown() then
        local panel = panels[currentTab]
        if panel and panel.Update then panel:Update() end
    end
    if ns.RollUI_Update then ns.RollUI_Update() end
end)

function ns.Refresh()
    if not refreshPending then
        refreshPending = true
        refreshFrame:Show()
    end
end

-- Redraw when item info arrives from the server.
ns.OnItemCached(function() ns.Refresh() end)
