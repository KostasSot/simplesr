-- SimpleSR - VersionCheck.lua
-- Finds out if a guildmate or raid member runs a newer SimpleSR version.
--
-- Addons can't reach the internet, so versions are exchanged over the hidden
-- addon channel (prefix "SimpleSR", message "VER:x.y.z"):
--   * on login every client sends its version to the guild,
--   * when joining a group it sends it to the raid/party,
--   * whoever has a newer version whispers it back to older clients.
-- The newest version ever seen is saved, so the notice also appears when nobody
-- with the new version is online. Shows the Update button + a chat link.

local addonName, ns = ...

local SendAddonMessage = SendAddonMessage
local UnitName = UnitName
local format = string.format

local VersionCheck = {}
ns.VersionCheck = VersionCheck

local PREFIX = "SimpleSR"
local ANNOUNCE_DELAY = 15 -- seconds after login (guild data needs a moment)

VersionCheck.latest = nil -- newest version seen, if newer than ours

local notified = false
local repliedTo = {}      -- sender -> true, answer each older client once
local sentToGroup = false

-- "1.2.10" -> 1, 2, 10 (nil if it isn't a version)
local function Parse(v)
    local a, b, c = tostring(v or ""):match("^(%d+)%.(%d+)%.?(%d*)")
    if not a then return nil end
    return tonumber(a), tonumber(b), tonumber(c) or 0
end

-- true if version a is newer than version b
function VersionCheck.IsNewer(a, b)
    local a1, a2, a3 = Parse(a)
    local b1, b2, b3 = Parse(b)
    if not a1 or not b1 then return false end
    if a1 ~= b1 then return a1 > b1 end
    if a2 ~= b2 then return a2 > b2 end
    return a3 > b3
end

local function Notify()
    if notified or not VersionCheck.latest then return end
    notified = true
    ns.Print("Version %s is available (you have %s). |cff71d5ff|Hsimplesr:update|h[Update]|h|r",
        VersionCheck.latest, ns.version)
end

local function Announce()
    if ns.UI_UpdateAvailable then ns.UI_UpdateAvailable(VersionCheck.latest) end
end

-- Remember a newer version (saved) and tell the player.
local function Found(version)
    if not VersionCheck.IsNewer(version, ns.version) then return end
    if VersionCheck.latest and not VersionCheck.IsNewer(version, VersionCheck.latest) then return end
    VersionCheck.latest = version
    ns.db.latestVersion = version
    Announce()
    Notify()
end

-- Testing aid (/sr testupdate): pretend a newer version exists, this session only.
function VersionCheck.Simulate()
    local major, minor = Parse(ns.version)
    VersionCheck.latest = format("%d.%d.0", major or 0, (minor or 0) + 1)
    notified = false
    Announce()
    Notify()
end

local function Send(channel, target)
    SendAddonMessage(PREFIX, "VER:" .. ns.version, channel, target)
end

ns.RegisterEvent("PLAYER_LOGIN", function()
    -- a newer version seen in an earlier session?
    local saved = ns.db and ns.db.latestVersion
    if saved and VersionCheck.IsNewer(saved, ns.version) then
        VersionCheck.latest = saved
        Announce()
    elseif ns.db then
        ns.db.latestVersion = nil -- already updated
    end
    ns.After(ANNOUNCE_DELAY, function()
        Notify() -- saved from an earlier session (chat is ready by now)
        if IsInGuild() then Send("GUILD") end
    end)
end)

-- Tell the group once per group we join (covers raiders from other guilds).
local function OnGroupChanged()
    if not ns.InGroup() then
        sentToGroup = false
        return
    end
    if sentToGroup then return end
    sentToGroup = true
    ns.After(5, function()
        if ns.InRaid() then Send("RAID") elseif ns.InParty() then Send("PARTY") end
    end)
end
ns.RegisterEvent("RAID_ROSTER_UPDATE", OnGroupChanged)
ns.RegisterEvent("PARTY_MEMBERS_CHANGED", OnGroupChanged)

ns.RegisterEvent("CHAT_MSG_ADDON", function(_, prefix, message, channel, sender)
    if prefix ~= PREFIX or not ns.db or sender == UnitName("player") then return end
    local version = message and message:match("^VER:(.+)$")
    if not version then return end

    if VersionCheck.IsNewer(version, ns.version) then
        Found(version)
    elseif VersionCheck.IsNewer(ns.version, version) and not repliedTo[sender] then
        -- they're behind: tell them (once per session)
        repliedTo[sender] = true
        Send("WHISPER", sender)
    end
end)

-- Update popup: how to update, with the release link ready to copy.
-- (Addons can't open a browser or download files, so this is as far as WoW allows.)
local POPUP = "SIMPLESR_UPDATE"

local function EditBoxOf(popup)
    return popup.editBox or _G[popup:GetName() .. "EditBox"]
end

local function SelectLink(editBox)
    editBox:SetText(ns.RELEASES_URL)
    editBox:SetFocus()
    editBox:HighlightText()
end

StaticPopupDialogs[POPUP] = {
    text = "|cff33ff99SimpleSR|r %s\n\n"
        .. "1. Press Ctrl+C to copy the link below and open it in your browser.\n"
        .. "2. Download |cffffd100SimpleSR.zip|r.\n"
        .. "3. Close WoW, extract it into Interface\\AddOns (replace the files), start WoW.",
    button1 = OKAY,
    hasEditBox = 1,
    editBoxWidth = 350,
    OnShow = function(self)
        SelectLink(EditBoxOf(self))
    end,
    EditBoxOnTextChanged = function(self)
        -- keep the link intact if the player types into the box
        if self:GetText() ~= ns.RELEASES_URL then SelectLink(self) end
    end,
    EditBoxOnEnterPressed = function(self) self:GetParent():Hide() end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    timeout = 0,
    whileDead = 1,
    hideOnEscape = 1,
}

function VersionCheck.ShowPopup()
    local latest = VersionCheck.latest
    local line
    if latest then
        line = format("version |cff00ff00%s|r is available (you have %s).", latest, ns.version)
    else
        line = format("you have version %s, no newer version seen in your guild or raid.", ns.version)
    end
    StaticPopup_Show(POPUP, line)
end

-- Make the [Update] chat link clickable.
local origSetItemRef = SetItemRef
SetItemRef = function(link, ...)
    if link == "simplesr:update" then
        VersionCheck.ShowPopup()
        return
    end
    return origSetItemRef(link, ...)
end
