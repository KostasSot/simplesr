-- SimpleSR - RollUI.lua
-- Roll Tracker widget: current item, eligible players, live sorted rolls, winner buttons.

local addonName, ns = ...

local tinsert, sort, concat = table.insert, table.sort, table.concat
local pairs, ipairs, format = pairs, ipairs, string.format
local U = ns.UIUtil
local BACKDROP, INSET_BACKDROP = U.BACKDROP, U.INSET_BACKDROP
local MakeMovable, RestorePosition, Button, ItemTooltip = U.MakeMovable, U.RestorePosition, U.Button, U.ItemTooltip

-- Roll Tracker widget --------------------------------------------------------------------
local roll

local function BuildRollFrame()
    roll = CreateFrame("Frame", "SimpleSRRollFrame", UIParent)
    roll:SetWidth(300)
    roll:SetHeight(330)
    roll:SetFrameStrata("DIALOG")
    roll:SetScale(ns.db.settings.uiScale or 1)
    roll:SetBackdrop(BACKDROP)
    MakeMovable(roll, "rollPos")
    RestorePosition(roll, "rollPos", { "LEFT", UIParent, "LEFT", 120, 60 })
    roll:Hide()
    tinsert(UISpecialFrames, "SimpleSRRollFrame")

    local title = roll:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", 0, -16)
    title:SetText("SimpleSR - Roll Tracker")

    local close = CreateFrame("Button", nil, roll, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -6, -6)

    roll.queueText = roll:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    roll.queueText:SetPoint("TOPLEFT", 20, -36)

    -- item button
    local itemBtn = CreateFrame("Button", nil, roll)
    itemBtn:SetWidth(36)
    itemBtn:SetHeight(36)
    itemBtn:SetPoint("TOPLEFT", 20, -52)
    itemBtn.icon = itemBtn:CreateTexture(nil, "ARTWORK")
    itemBtn.icon:SetAllPoints()
    itemBtn:SetScript("OnEnter", function(self)
        local s = ns.session
        if s then ItemTooltip(self, s.itemID, s.link) end
    end)
    itemBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    itemBtn:SetScript("OnClick", function()
        local s = ns.session
        if s and IsModifiedClick("CHATLINK") and s.link:find("|Hitem:") then ChatEdit_InsertLink(s.link) end
    end)
    roll.itemBtn = itemBtn

    roll.itemText = roll:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    roll.itemText:SetPoint("TOPLEFT", itemBtn, "TOPRIGHT", 8, -2)
    roll.itemText:SetPoint("RIGHT", roll, "RIGHT", -20, 0)
    roll.itemText:SetJustifyH("LEFT")

    roll.modeText = roll:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    roll.modeText:SetPoint("TOPLEFT", roll.itemText, "BOTTOMLEFT", 0, -4)
    roll.modeText:SetPoint("RIGHT", roll, "RIGHT", -20, 0)
    roll.modeText:SetJustifyH("LEFT")

    roll.eligibleText = roll:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    roll.eligibleText:SetPoint("TOPLEFT", 20, -96)
    roll.eligibleText:SetPoint("RIGHT", roll, "RIGHT", -20, 0)
    roll.eligibleText:SetJustifyH("LEFT")

    local box = CreateFrame("Frame", nil, roll)
    box:SetPoint("TOPLEFT", 16, -124)
    box:SetPoint("RIGHT", -16, 0)
    box:SetHeight(122)
    box:SetBackdrop(INSET_BACKDROP)
    box:SetBackdropColor(0, 0, 0, 0.6)
    box:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)

    roll.lines = {}
    for i = 1, 8 do
        local l = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        l:SetPoint("TOPLEFT", 8, -6 - (i - 1) * 14)
        l:SetPoint("RIGHT", box, "RIGHT", -8, 0)
        l:SetJustifyH("LEFT")
        roll.lines[i] = l
    end

    roll.statusText = roll:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    roll.statusText:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 4, -6)
    roll.statusText:SetPoint("RIGHT", roll, "RIGHT", -20, 0)
    roll.statusText:SetJustifyH("LEFT")

    -- buttons: row 1
    roll.startBtn = Button(roll, "Start Roll", 84)
    roll.startBtn:SetPoint("BOTTOMLEFT", 18, 44)
    roll.startBtn:SetScript("OnClick", function() ns.StartRoll() end)

    roll.endBtn = Button(roll, "End Roll", 84)
    roll.endBtn:SetPoint("LEFT", roll.startBtn, "RIGHT", 4, 0)
    roll.endBtn:SetScript("OnClick", function() ns.EndRoll() end)

    roll.nextBtn = Button(roll, "Next", 84)
    roll.nextBtn:SetPoint("LEFT", roll.endBtn, "RIGHT", 4, 0)
    roll.nextBtn:SetScript("OnClick", function()
        if ns.session and ns.session.state == "rolling" then ns.CancelRoll() else ns.NextItem() end
    end)

    -- buttons: row 2
    roll.announceBtn = Button(roll, "Announce Winner", 128)
    roll.announceBtn:SetPoint("BOTTOMLEFT", 18, 18)
    roll.announceBtn:SetScript("OnClick", function() ns.AnnounceWinner() end)

    roll.whisperBtn = Button(roll, "Whisper Winner", 128)
    roll.whisperBtn:SetPoint("LEFT", roll.announceBtn, "RIGHT", 4, 0)
    roll.whisperBtn:SetScript("OnClick", function() ns.WhisperWinner() end)
end

function ns.RollUI_Update()
    if not roll or not roll:IsShown() then return end
    local s = ns.session
    local queued = #ns.queue

    roll.queueText:SetText(queued > 0 and format("%d more item(s) queued", queued) or "")

    if not s then
        roll.itemBtn.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        roll.itemText:SetText("|cff9d9d9dNo item queued|r")
        roll.modeText:SetText("Loot a boss, or use /sr roll <item>")
        roll.eligibleText:SetText("")
        for _, l in ipairs(roll.lines) do l:SetText("") end
        roll.statusText:SetText("")
        roll.startBtn:Disable(); roll.endBtn:Disable(); roll.nextBtn:Disable()
        roll.announceBtn:Disable(); roll.whisperBtn:Disable()
        return
    end

    local _, _, _, texture = ns.GetItem(s.itemID)
    roll.itemBtn.icon:SetTexture(texture or "Interface\\Icons\\INV_Misc_QuestionMark")
    roll.itemText:SetText(s.link)

    local mode
    if s.kind == "SR" then mode = "|cff00ff00Soft Reserve roll|r - reservers only, (1-100)"
    else mode = "|cff66ccffMS > OS roll|r - MS (1-100), OS (1-99)" end
    if s.tieEligible then mode = mode .. "  |cffff8000[tie reroll]|r" end
    if s.test then mode = mode .. "  |cffff4040[TEST]|r" end
    roll.modeText:SetText(mode)

    -- eligible list
    if s.eligible then
        local parts = {}
        local names = {}
        for k in pairs(s.eligible) do tinsert(names, k) end
        sort(names)
        for _, k in ipairs(names) do
            local allowed = s.eligible[k]
            local used = s.used and s.used[k] or 0
            local disp = ns.NormName(k)
            local color = used > 0 and "|cff9d9d9d" or "|cffffffff"
            tinsert(parts, color .. disp .. (allowed > 1 and format(" (%d/%d)", used, allowed) or "") .. "|r")
        end
        roll.eligibleText:SetText("Eligible: " .. concat(parts, ", "))
    elseif s.state == "rolling" then
        roll.eligibleText:SetText("Eligible: everyone")
    else
        roll.eligibleText:SetText("")
    end

    -- rolls
    local list = ns.SortedRolls(s)
    for i, l in ipairs(roll.lines) do
        local r = list[i]
        if r then
            local color = (i == 1) and "|cff00ff00" or "|cffffffff"
            l:SetText(format("%s%d.  %s|r  %s%d%s", color, i, r.name, r.os and "|cff9d9d9dOS |r" or "", r.roll,
                (i == #roll.lines and #list > #roll.lines) and format("  (+%d more)", #list - #roll.lines) or ""))
        else
            l:SetText((i == 1 and s.state == "rolling") and "|cff9d9d9dWaiting for rolls...|r" or "")
        end
    end

    if s.state == "rolling" then
        roll.statusText:SetText("|cffffd100Rolling...|r")
    elseif s.state == "done" then
        roll.statusText:SetText(format("|cff00ff00Winner: %s (%d)|r", s.winner or "?", s.winRoll or 0))
    else
        roll.statusText:SetText("|cff9d9d9dReady - press Start Roll|r")
    end

    if s.state == "rolling" then roll.startBtn:Disable() else roll.startBtn:Enable() end
    if s.state == "done" then roll.startBtn:Disable() end
    if s.state == "rolling" then roll.endBtn:Enable() else roll.endBtn:Disable() end
    roll.nextBtn:Enable()
    roll.nextBtn:SetText(s.state == "rolling" and "Cancel" or "Next")
    if s.winner then roll.announceBtn:Enable(); roll.whisperBtn:Enable()
    else roll.announceBtn:Disable(); roll.whisperBtn:Disable() end
end

function ns.RollUI_Show()
    if not roll then BuildRollFrame() end
    roll:Show()
    ns.RollUI_Update()
end

function ns.RollUI_Toggle()
    if not roll then BuildRollFrame() end
    if roll:IsShown() then roll:Hide() else ns.RollUI_Show() end
end

