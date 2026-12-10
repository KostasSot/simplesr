-- SimpleSR - MinimapButton.lua
-- Icon on the minimap edge.
--   Left-click: open/close the main window.  Right-click: open/close the Roll Tracker.
--   Drag: move it around the minimap.
-- Position (angle) and visibility are saved in ns.db.settings.minimap.
-- Works with round minimaps and square ones (e.g. ElvUI) via GetMinimapShape().

local addonName, ns = ...

local MinimapButton = {}
ns.MinimapButton = MinimapButton

local ICON = "Interface\\Icons\\INV_Misc_Dice_02"

local button = CreateFrame("Button", "SimpleSRMinimapButton", Minimap)
button:SetWidth(31); button:SetHeight(31)
button:SetFrameStrata("MEDIUM")
button:SetFrameLevel(8)
button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
button:RegisterForDrag("LeftButton")
button:Hide() -- shown once saved settings are loaded

local background = button:CreateTexture(nil, "BACKGROUND")
background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
background:SetWidth(20); background:SetHeight(20)
background:SetPoint("TOPLEFT", 7, -5)

local icon = button:CreateTexture(nil, "ARTWORK")
icon:SetTexture(ICON)
icon:SetWidth(20); icon:SetHeight(20)
icon:SetPoint("TOPLEFT", 7, -5)
icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)

local border = button:CreateTexture(nil, "OVERLAY")
border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
border:SetWidth(53); border:SetHeight(53)
border:SetPoint("TOPLEFT")

local function Settings()
    local s = ns.db.settings
    s.minimap = s.minimap or {}
    if s.minimap.angle == nil then s.minimap.angle = 200 end
    return s.minimap
end

----------------------------------------------------------------------
-- Position
----------------------------------------------------------------------
local function UpdatePosition()
    local angle = math.rad(Settings().angle)
    local x, y = math.cos(angle), math.sin(angle)
    local w = Minimap:GetWidth() / 2 + 5
    local h = Minimap:GetHeight() / 2 + 5
    local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
    if shape == "SQUARE" then
        -- push out along the diagonal, then clamp to the square's edges
        local dw, dh = math.sqrt(2 * w * w) - 10, math.sqrt(2 * h * h) - 10
        x = math.max(-w, math.min(x * dw, w))
        y = math.max(-h, math.min(y * dh, h))
    else
        x, y = x * w, y * h
    end
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function OnDragUpdate()
    local mx, my = Minimap:GetCenter()
    local px, py = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    px, py = px / scale, py / scale
    Settings().angle = math.deg(math.atan2(py - my, px - mx)) % 360
    UpdatePosition()
end

button:SetScript("OnDragStart", function(self)
    self:LockHighlight()
    self:SetScript("OnUpdate", OnDragUpdate)
end)

button:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
    self:UnlockHighlight()
end)

----------------------------------------------------------------------
-- Click + tooltip
----------------------------------------------------------------------
button:SetScript("OnClick", function(_, mouseButton)
    if mouseButton == "RightButton" then
        ns.RollUI_Toggle()
    else
        ns.UI_Toggle()
    end
end)

button:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddDoubleLine("SimpleSR", ns.version, 1, 0.82, 0, 0.6, 0.6, 0.6)
    if ns.VersionCheck and ns.VersionCheck.latest then
        GameTooltip:AddLine("Update available: " .. ns.VersionCheck.latest, 0, 1, 0)
    end
    if ns.db then
        local total = 0
        for _, list in pairs(ns.db.reserves) do total = total + #list end
        GameTooltip:AddLine(string.format("%s  -  %d SR(s)  -  reserves %s", ns.ActiveRaidLabel(), total,
            ns.db.raid.locked and "|cffff4040locked|r" or "|cff00ff00open|r"), 0.8, 0.8, 0.8)
    end
    GameTooltip:AddLine("Left-click: open / close", 1, 1, 1)
    GameTooltip:AddLine("Right-click: Roll Tracker", 1, 1, 1)
    GameTooltip:AddLine("Drag: move around the minimap", 1, 1, 1)
    GameTooltip:AddLine("/sr minimap: hide this button", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end)

button:SetScript("OnLeave", function()
    GameTooltip:Hide()
end)

----------------------------------------------------------------------
-- Show / hide
----------------------------------------------------------------------
local function ApplyVisibility()
    if Settings().hide then
        button:Hide()
    else
        UpdatePosition()
        button:Show()
    end
end

function MinimapButton.IsShown()
    return not Settings().hide
end

-- Used by the "Show minimap button" checkbox (Ranks & Options).
function MinimapButton.SetShown(show)
    Settings().hide = not show
    ApplyVisibility()
end

function MinimapButton.Toggle()
    local m = Settings()
    MinimapButton.SetShown(m.hide)
    ns.Print(m.hide
        and "Minimap button hidden. /sr minimap or Ranks & Options to show it again."
        or "Minimap button shown.")
    ns.Refresh()
end

-- PLAYER_LOGIN fires after ADDON_LOADED, so ns.db exists.
ns.RegisterEvent("PLAYER_LOGIN", function()
    if ns.db then ApplyVisibility() end
end)
-- UI addons (e.g. ElvUI) may resize/reshape the minimap after we load: re-place then.
ns.RegisterEvent("PLAYER_ENTERING_WORLD", function()
    if ns.db and not Settings().hide then UpdatePosition() end
end)
