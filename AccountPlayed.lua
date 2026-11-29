--------------------------------------------------
-- Account Played - Main Module
--------------------------------------------------
local addonName, addonTable = ...
local L = addonTable.L

AccountPlayed = AccountPlayed or {}
local AP = AccountPlayed

-- SavedVariables (must NOT be local)
AccountPlayedDB = AccountPlayedDB or {}
AccountPlayedPopupDB = AccountPlayedPopupDB or {
    width = 520,
    height = 300,
    point = "CENTER",
    x = 0,
    y = 0,
    useYears = false,
    viewMode = "classes",
}

-- Throttle tracking
local lastPlayedRequest = 0

-- Frame references
AP.mainFrame = CreateFrame("Frame")
AP.popupFrame = nil
AP.popupRows = {}

--------------------------------------------------
-- Validation & Migration
--------------------------------------------------

local function MigrateOldData()
    if type(AccountPlayedDB) ~= "table" then
        print("|cffff0000" .. L["DB_CORRUPTED"] .. "|r")
        AccountPlayedDB = {}
    end

    if type(AccountPlayedPopupDB) ~= "table" then
        AccountPlayedPopupDB = {
            width = 520,
            height = 300,
            point = "CENTER",
            x = 0,
            y = 0,
            useYears = false,
            viewMode = "classes",
        }
    end

    if AccountPlayedPopupDB.viewMode == nil then
        AccountPlayedPopupDB.viewMode = "classes"
    end

    for charKey, data in pairs(AccountPlayedDB) do
        if type(data) == "number" then
            AccountPlayedDB[charKey] = { time = data, class = "UNKNOWN" }
        end
    end
end

--------------------------------------------------
-- Core Helpers
--------------------------------------------------

-- DB layout
--   AccountPlayedDB[key] = { time, class, name, realm, guid }
--
-- key is the character GUID (UnitGUID("player")), which is unique per
-- character in every WoW version and never depends on how names are
-- formatted (first name only, first + last name, realm suffixes, ...).
-- name / realm are stored as plain display data and refreshed on every
-- login, so renames and realm transfers keep the same entry.
--
-- Legacy entries (pre-GUID) are keyed "Realm-Name" and have no guid field.
-- They keep working and are claimed by the matching character on login.

local function GetCharInfo()
    local name = UnitName("player")
    local realm = GetNormalizedRealmName and GetNormalizedRealmName()
    if not realm or realm == "" then
        realm = GetRealmName() or ""
    end
    local guid = UnitGUID and UnitGUID("player")
    return realm, name, guid
end

local function GetLegacyKey(realm, name)
    if realm and realm ~= "" then
        return realm .. "-" .. name
    end
    return name
end

local function GetCharKey(realm, name, guid)
    return guid or GetLegacyKey(realm, name)
end

AP.GetCurrentKey = function()
    local realm, name, guid = GetCharInfo()
    if not guid and not (realm and name) then return nil end
    return GetCharKey(realm, name, guid)
end

-- Legacy keys are "Realm-Name"; split on the LAST hyphen.
local function ParseLegacyKey(key)
    local realm = key:match("^(.+)%-[^%-]+$")
    local name  = key:match("%-([^%-]+)$")
    return realm or "", name or key
end

-- Resolve realm and name for any entry (GUID-keyed or legacy).
local function GetEntryIdentity(key, data)
    local realm = type(data) == "table" and data.realm or nil
    local name  = type(data) == "table" and data.name or nil
    if not realm or not name then
        local pRealm, pName = ParseLegacyKey(tostring(key))
        realm = realm or pRealm
        name  = name or pName
    end
    return realm or "", name or tostring(key)
end

local function GetLocalizedClass(classFile)
    if not classFile or classFile == "UNKNOWN" then
        return L["UNKNOWN"] or "Unknown"
    end
    return LOCALIZED_CLASS_NAMES_MALE[classFile] or classFile
end

local function SafeRequestTimePlayed()
    local now = GetTime()
    if now - lastPlayedRequest >= 10 then
        RequestTimePlayed()
        lastPlayedRequest = now
        return true
    end
    return false
end

--------------------------------------------------
-- Time Formatting
--------------------------------------------------

local function FormatTime(seconds)
    seconds = tonumber(seconds) or 0
    local hours = math.floor(seconds / 3600)
    local days = math.floor(hours / 24)
    local remHours = hours % 24
    return string.format("%d%s %d%s", days, L["TIME_UNIT_DAY"], remHours, L["TIME_UNIT_HOUR"])
end

local function FormatTimeSmart(seconds, useYears)
    seconds = tonumber(seconds) or 0
    local hours = seconds / 3600

    if useYears then
        local totalHours = math.floor(hours)
        local days = math.floor(totalHours / 24)
        return days > 0 and string.format("%d%s", days, L["TIME_UNIT_DAY"]) or string.format("%d%s", totalHours, L["TIME_UNIT_HOUR"])
    else
        return string.format("%d%s", math.floor(hours), L["TIME_UNIT_HOUR"])
    end
end

local function FormatTimeDetailed(seconds, useYears)
    seconds = tonumber(seconds) or 0
    local hours = seconds / 3600

    if useYears then
        local totalHours = math.floor(hours)
        local days = math.floor(totalHours / 24)
        local remHours = totalHours % 24
        return days > 0 and string.format("%d%s %d%s", days, L["TIME_UNIT_DAY"], remHours, L["TIME_UNIT_HOUR"]) or string.format("%d%s", totalHours, L["TIME_UNIT_HOUR"])
    else
        local h = math.floor(hours)
        local m = math.floor((seconds % 3600) / 60)
        return string.format("%d%s %d%s", h, L["TIME_UNIT_HOUR"], m, L["TIME_UNIT_MINUTE"])
    end
end

local function FormatTimeTotal(seconds, useYears)
    seconds = tonumber(seconds) or 0
    local hours = seconds / 3600

    if useYears and hours >= 9000 then
        local totalHours = math.floor(hours)
        local days = math.floor(totalHours / 24)
        local years = math.floor(days / 365)
        local remDays = days % 365
        local remHours = totalHours % 24
        return years > 0 and string.format("%d%s %d%s %d%s (%d%s %d%s)",
            years, L["TIME_UNIT_YEAR"], remDays, L["TIME_UNIT_DAY"], remHours, L["TIME_UNIT_HOUR"],
            days, L["TIME_UNIT_DAY"], remHours, L["TIME_UNIT_HOUR"])
            or string.format("%d%s %d%s", days, L["TIME_UNIT_DAY"], remHours, L["TIME_UNIT_HOUR"])
    end
    return FormatTimeSmart(seconds, useYears)
end

--------------------------------------------------
-- Data Aggregation
--------------------------------------------------

local function GetAccountTotal()
    local total = 0
    for _, data in pairs(AccountPlayedDB) do
        if type(data) == "table" and data.time then
            total = total + data.time
        end
    end
    return total
end

local function GetClassTotals()
    local totals, accountTotal = {}, 0
    for _, data in pairs(AccountPlayedDB) do
        if type(data) == "table" and data.time and data.class then
            totals[data.class] = (totals[data.class] or 0) + data.time
            accountTotal = accountTotal + data.time
        end
    end
    return totals, accountTotal
end

-- Build a display label for each character. Plain name by default; if two
-- characters in the list share a name, add the realm (when non-empty); if they
-- still collide (same name on the same realm), add the tail of the entry key.
local function AssignLabels(chars)
    local nameCount = {}
    for _, c in ipairs(chars) do
        local k = c.name:lower()
        nameCount[k] = (nameCount[k] or 0) + 1
    end

    local labelCount = {}
    for _, c in ipairs(chars) do
        if nameCount[c.name:lower()] > 1 and c.realm and c.realm ~= "" then
            c.label = c.name .. "-" .. c.realm
        else
            c.label = c.name
        end
        local k = c.label:lower()
        labelCount[k] = (labelCount[k] or 0) + 1
    end

    for _, c in ipairs(chars) do
        if labelCount[c.label:lower()] > 1 then
            c.label = c.label .. " (" .. tostring(c.key):sub(-4) .. ")"
        end
    end
end

local function GetCharacters(className)
    local chars = {}
    for charKey, data in pairs(AccountPlayedDB) do
        if type(data) == "table" and data.time and (not className or data.class == className) then
            local realm, name = GetEntryIdentity(charKey, data)
            table.insert(chars, {
                key   = charKey,
                time  = data.time,
                class = data.class or "UNKNOWN",
                name  = name,
                realm = realm,
            })
        end
    end
    table.sort(chars, function(a, b) return a.time > b.time end)
    AssignLabels(chars)
    return chars
end

--------------------------------------------------
-- Debug
--------------------------------------------------

local function DebugListCharacters()
    print("|cffff0000" .. L["DEBUG_HEADER"] .. "|r")
    for charKey, data in pairs(AccountPlayedDB) do
        local time, class
        if type(data) == "table" then
            time, class = data.time or 0, data.class or "UNKNOWN"
        else
            time, class = data, "UNKNOWN"
        end
        local realm, name = GetEntryIdentity(charKey, type(data) == "table" and data or nil)
        local display = (realm ~= "") and (name .. "-" .. realm) or name
        print(string.format(" |cffffff00 - %s : %s (%s) [%s]|r", display, FormatTime(time), class, tostring(charKey)))
    end
end

SLASH_ACCOUNTPLAYEDDEBUG1 = "/apdebug"
SlashCmdList.ACCOUNTPLAYEDDEBUG = DebugListCharacters

--------------------------------------------------
-- Delete Character Command
--------------------------------------------------

StaticPopupDialogs["ACCOUNTPLAYED_CONFIRM_DELETE"] = {
    text          = "",
    button1       = DELETE,
    button2       = CANCEL,
    OnAccept      = function(self, data)
        if not data or not data.foundKey then return end
        local realm, name = GetEntryIdentity(data.foundKey, AccountPlayedDB[data.foundKey])
        local display = (realm ~= "") and (name .. "-" .. realm) or name
        AccountPlayedDB[data.foundKey] = nil
        print("|cff00ff00" .. string.format(L["CMD_DELETE_SUCCESS"], display) .. "|r")
        if AP.popupFrame and AP.popupFrame:IsShown() then
            AP.popupFrame:UpdateDisplay()
        end
    end,
    timeout       = 0,
    whileDead     = true,
    hideOnEscape  = true,
    preferredIndex = 3,
}

local function ConfirmDeleteKey(foundKey)
    local realm, name = GetEntryIdentity(foundKey, AccountPlayedDB[foundKey])
    local display = (realm ~= "") and (name .. "-" .. realm) or name
    StaticPopupDialogs["ACCOUNTPLAYED_CONFIRM_DELETE"].text =
        string.format(L["CMD_DELETE_CONFIRM"], display)
    StaticPopup_Show("ACCOUNTPLAYED_CONFIRM_DELETE", nil, nil, { foundKey = foundKey })
end

local function DeleteCharacter(input)
    input = input and input:match("^%s*(.-)%s*$") or ""

    if input == "" then
        print("|cffff9900" .. L["CMD_DELETE_USAGE"] .. "|r")
        return
    end

    local charName, realmName = input:match("^([^%-]+)%-(.+)$")
    if not charName or not realmName then
        print("|cffff9900" .. L["CMD_DELETE_USAGE"] .. "|r")
        return
    end

    local lowerName  = charName:lower()
    local lowerRealm = realmName:lower()

    -- Match on the stored name/realm (works for GUID-keyed and legacy entries).
    -- If several entries share a name and realm, the lowest key wins so the
    -- result is deterministic; the per-class panel can remove any specific one.
    local matches = {}
    for dbKey, data in pairs(AccountPlayedDB) do
        local realm, name = GetEntryIdentity(dbKey, type(data) == "table" and data or nil)
        if name:lower() == lowerName and realm:lower() == lowerRealm then
            matches[#matches + 1] = dbKey
        end
    end
    table.sort(matches)
    local foundKey = matches[1]

    if not foundKey then
        print("|cffff0000" .. string.format(L["CMD_DELETE_NOT_FOUND"], input) .. "|r")
        return
    end

    ConfirmDeleteKey(foundKey)
end

SLASH_ACCOUNTPLAYEDDELETE1 = "/apdelete"
SlashCmdList.ACCOUNTPLAYEDDELETE = DeleteCharacter

--------------------------------------------------
-- Character Management Panel
--------------------------------------------------

AP.charPanelClass = nil

local CPANEL_W        = 230
local CPANEL_ROW_H    = 22
local CPANEL_HEADER_H = 28
local CPANEL_PAD      = 6

local function CreateCharPanel()
    if AP.charPanel then return AP.charPanel end

    local p = CreateFrame("Frame", "AccountPlayedCharPanel", UIParent, "BackdropTemplate")
    p:SetWidth(CPANEL_W)
    p:SetHeight(CPANEL_HEADER_H + CPANEL_PAD)
    p:SetFrameStrata("DIALOG")
    p:SetFrameLevel(110)
    p:SetClampedToScreen(true)

    p:SetBackdrop({
        bgFile   = "Interface\\ChatFrame\\ChatFrameBackground",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    p:SetBackdropColor(0.05, 0.05, 0.05, 0.92)

    p.titleText = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    p.titleText:SetPoint("TOPLEFT",  p, "TOPLEFT",  12, -10)
    p.titleText:SetPoint("TOPRIGHT", p, "TOPRIGHT", -26, -10)
    p.titleText:SetJustifyH("LEFT")

    local closeBtn = CreateFrame("Button", nil, p, "UIPanelCloseButton")
    closeBtn:SetSize(20, 20)
    closeBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -2, -2)
    closeBtn:SetScript("OnClick", function()
        p:Hide()
        AP.charPanelClass = nil
    end)

    local div = p:CreateTexture(nil, "ARTWORK")
    div:SetHeight(1)
    div:SetPoint("TOPLEFT",  p, "TOPLEFT",  10, -(CPANEL_HEADER_H - 2))
    div:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, -(CPANEL_HEADER_H - 2))
    div:SetColorTexture(0.4, 0.4, 0.4, 0.8)

    p.charRows = {}
    for i = 1, 20 do
        local yOff = -(CPANEL_HEADER_H + CPANEL_PAD + (i - 1) * CPANEL_ROW_H)
        local row  = CreateFrame("Frame", nil, p)
        row:SetHeight(CPANEL_ROW_H)
        row:SetPoint("TOPLEFT",  p, "TOPLEFT",  10, yOff)
        row:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, yOff)

        row.bg = row:CreateTexture(nil, "BACKGROUND")
        row.bg:SetAllPoints()
        row.bg:SetColorTexture(1, 1, 1, 0)

        row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.nameText:SetPoint("LEFT", row, "LEFT", 0, 0)
        row.nameText:SetPoint("RIGHT", row, "RIGHT", -110, 0)
        row.nameText:SetJustifyH("LEFT")
        row.nameText:SetWordWrap(false)

        row.timeText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.timeText:SetPoint("RIGHT", row, "RIGHT", -52, 0)
        row.timeText:SetWidth(72)
        row.timeText:SetJustifyH("RIGHT")
        row.timeText:SetTextColor(0.75, 0.75, 0.75)

        local trashBtn = CreateFrame("Button", nil, row)
        trashBtn:SetSize(44, 18)
        trashBtn:SetPoint("RIGHT", row, "RIGHT", 0, 0)

        local trashLabel = trashBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        trashLabel:SetAllPoints()
        trashLabel:SetText("|cffff4040" .. DELETE .. "|r")
        trashLabel:SetJustifyH("CENTER")

        trashBtn:SetWidth(trashLabel:GetStringWidth() + 8)

        trashBtn:SetScript("OnEnter", function()
            row.bg:SetColorTexture(1, 0.25, 0.25, 0.15)
            GameTooltip:SetOwner(trashBtn, "ANCHOR_RIGHT")
            GameTooltip:SetText(L["CHAR_PANEL_REMOVE_TIP"], 1, 0.35, 0.35)
            GameTooltip:Show()
        end)
        trashBtn:SetScript("OnLeave", function()
            row.bg:SetColorTexture(1, 1, 1, 0)
            GameTooltip:Hide()
        end)
        trashBtn:SetScript("OnClick", function()
            if row.charKey then
                ConfirmDeleteKey(row.charKey)
            end
        end)

        row.trashBtn = trashBtn
        row:Hide()
        p.charRows[i] = row
    end

    p:Hide()
    AP.charPanel = p

    table.insert(UISpecialFrames, "AccountPlayedCharPanel")

    return p
end

function AP.ShowCharPanel(className, forceShow, anchorRow)
    local p = CreateCharPanel()

    if not forceShow and AP.charPanelClass == className and p:IsShown() then
        p:Hide()
        AP.charPanelClass = nil
        return
    end

    local chars = GetCharacters(className)
    if #chars == 0 then
        p:Hide()
        AP.charPanelClass = nil
        return
    end

    AP.charPanelClass = className

    if anchorRow then
        p:ClearAllPoints()
        p:SetPoint("TOPLEFT", anchorRow, "TOPRIGHT", 6, 0)
    elseif not p:IsShown() then
        p:ClearAllPoints()
        if AP.popupFrame and AP.popupFrame:IsShown() then
            p:SetPoint("TOPLEFT", AP.popupFrame, "TOPRIGHT", 4, 0)
        else
            p:SetPoint("CENTER")
        end
    end

    local color = RAID_CLASS_COLORS[className] or { r = 1, g = 1, b = 1 }
    p.titleText:SetText(GetLocalizedClass(className))
    p.titleText:SetTextColor(color.r, color.g, color.b)

    for i, row in ipairs(p.charRows) do
        local char = chars[i]
        if char then
            local name    = char.label
            local timeStr = FormatTimeDetailed(char.time, AccountPlayedPopupDB.useYears)
            row.nameText:SetText(name)
            row.nameText:SetTextColor(color.r, color.g, color.b)
            row.timeText:SetText(timeStr)
            row.charKey = char.key
            row:Show()
        else
            row.charKey = nil
            row:Hide()
        end
    end

    p:SetHeight(CPANEL_HEADER_H + CPANEL_PAD + #chars * CPANEL_ROW_H + CPANEL_PAD)
    p:Show()
end

--------------------------------------------------
-- UI Components
--------------------------------------------------

-- Layout constants for the main class rows.
--
-- "Death Knight" and "Demon Hunter" are the longest class names in every
-- locale, so the class column needs to be wide enough to fit them without
-- truncation. 140 px comfortably fits them at the default font size and
-- leaves room for the bar and value text.
--
-- Right-hand budget (from row right edge, working inward):
--   4px  outer margin  (was 6px, trimmed)
--   100px value text    (enough for "99.9% - 99999h")
--   4px  gap between value text and bar
--
-- Total reserved on the right: 108px
local CLASS_COL_W    = 140   -- wide enough for "Death Knight" / "Demon Hunter"
local CLASS_BAR_GAP  =   6   -- gap between class label and bar left edge
local VALUE_COL_W    = 100   -- value text width  ("99.9% - 99999h" fits easily)
local RIGHT_MARGIN   =   4   -- gap from row right edge to value text right edge
local BAR_RIGHT_OFS  = -(VALUE_COL_W + 4 + RIGHT_MARGIN)

local function CreateRow(parent, width, height)
    local row = CreateFrame("Button", nil, parent)
    row:SetSize(width, height)
    row:EnableMouse(true)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    row.highlight = row:CreateTexture(nil, "BACKGROUND")
    row.highlight:SetAllPoints()
    row.highlight:SetColorTexture(1, 1, 1, 0.1)
    row.highlight:Hide()

    -- Class name label — wide enough for the longest class names
    row.classText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.classText:SetPoint("LEFT", 0, 0)
    row.classText:SetWidth(CLASS_COL_W)
    row.classText:SetJustifyH("LEFT")
    row.classText:SetWordWrap(false)

    -- Progress bar fills the space between the class label and value text
    row.bar = CreateFrame("StatusBar", nil, row)
    row.bar:SetPoint("LEFT",  row.classText, "RIGHT", CLASS_BAR_GAP, 0)
    row.bar:SetPoint("RIGHT", row, "RIGHT", BAR_RIGHT_OFS, 0)
    row.bar:SetHeight(height - 4)
    row.bar:SetMinMaxValues(0, 1)
    row.bar:SetValue(0)
    row.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")

    row.bar.bg = row.bar:CreateTexture(nil, "BACKGROUND")
    row.bar.bg:SetAllPoints()
    row.bar.bg:SetColorTexture(0, 0, 0, 0.4)

    -- Value text — fixed width, right-justified, sits at the row's right edge
    row.valueText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.valueText:SetWidth(VALUE_COL_W)
    row.valueText:SetPoint("RIGHT", row, "RIGHT", -RIGHT_MARGIN, 0)
    row.valueText:SetJustifyH("RIGHT")
    row.valueText:SetWordWrap(false)

    row:SetScript("OnEnter", function(self)
        self.highlight:Show()
        if self.characterKey then
            local class = self.characterClass or "UNKNOWN"
            local color = RAID_CLASS_COLORS[class] or { r = 1, g = 1, b = 1 }
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(self.characterFullName or self.characterKey, color.r, color.g, color.b)
            GameTooltip:AddLine(GetLocalizedClass(class), 1, 1, 1)
            GameTooltip:AddLine(FormatTimeDetailed(self.characterTime, AccountPlayedPopupDB.useYears), 1, 1, 1)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L["CLICK_TO_PRINT"], 0.5, 0.5, 0.5)
            GameTooltip:AddLine(L["CHARACTER_RIGHT_CLICK_DELETE"] or "Right-click to remove", 0.5, 0.5, 0.5)
            GameTooltip:Show()
        elseif self.className then
            local chars = GetCharacters(self.className)
            if #chars > 0 then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(GetLocalizedClass(self.className), 1, 1, 1)
                GameTooltip:AddLine(" ")
                for _, char in ipairs(chars) do
                    local name = char.label
                    local timeStr = FormatTimeDetailed(char.time, AccountPlayedPopupDB.useYears)
                    local color = RAID_CLASS_COLORS[char.class] or { r = 1, g = 1, b = 1 }
                    GameTooltip:AddDoubleLine(name, timeStr, color.r, color.g, color.b, 1, 1, 1)
                end
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(L["CLICK_TO_PRINT"],         0.5, 0.5, 0.5)
                GameTooltip:AddLine(L["CHAR_PANEL_RIGHT_CLICK"], 0.5, 0.5, 0.5)
                GameTooltip:Show()
            end
        end
    end)

    row:SetScript("OnLeave", function(self)
        self.highlight:Hide()
        GameTooltip:Hide()
    end)

    row:SetScript("OnClick", function(self, button)
        if self.characterKey then
            if button == "RightButton" then
                ConfirmDeleteKey(self.characterKey)
            else
                local class = GetLocalizedClass(self.characterClass)
                local color = RAID_CLASS_COLORS[self.characterClass] or { r = 1, g = 1, b = 1 }
                local name = self.characterLabel or self.characterKey
                print(string.format("|cff%02x%02x%02x%s|r - %s (%s)",
                    color.r * 255, color.g * 255, color.b * 255, name,
                    FormatTimeDetailed(self.characterTime, AccountPlayedPopupDB.useYears), class))
            end
            return
        end
        if not self.className then return end

        if button == "RightButton" then
            GameTooltip:Hide()
            PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
            AP.ShowCharPanel(self.className, false, self)
        else
            local chars = GetCharacters(self.className)
            if #chars > 0 then
                PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
                local localizedName = GetLocalizedClass(self.className)
                print("|cff00ff00" .. localizedName .. ":|r")
                for _, char in ipairs(chars) do
                    local name = char.label
                    local timeStr = FormatTimeDetailed(char.time, AccountPlayedPopupDB.useYears)
                    local color = RAID_CLASS_COLORS[char.class] or { r = 1, g = 1, b = 1 }
                    print(string.format("  |cff%02x%02x%02x%s|r - %s",
                        color.r * 255, color.g * 255, color.b * 255, name, timeStr))
                end
            end
        end
    end)

    return row
end

local function UpdateScrollBarVisibility(frame)
    local sf = frame.scrollFrame
    local sb = sf and (sf.ScrollBar or sf.scrollBar)
    if not sb then return end

    if sf:GetVerticalScrollRange() > 0 then
        sb:Show()
    else
        sb:Hide()
        sf:SetVerticalScroll(0)
    end
end

--------------------------------------------------
-- Main Popup Window
--------------------------------------------------

local function CreatePopup()
    if AP.popupFrame then return AP.popupFrame end

    local START_W = AccountPlayedPopupDB.width or 540
    local START_H = AccountPlayedPopupDB.height or 300
    local MIN_W, MIN_H = 420, 200
    local MAX_W, MAX_H = 920, 400

    local f = CreateFrame("Frame", "AccountPlayedPopup", UIParent, "BackdropTemplate")
    f:SetSize(START_W, START_H)

    if AccountPlayedPopupDB.point then
        f:SetPoint(AccountPlayedPopupDB.point, UIParent, AccountPlayedPopupDB.point,
                   AccountPlayedPopupDB.x or 0, AccountPlayedPopupDB.y or 0)
    else
        f:SetPoint("CENTER")
    end

    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(100)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, _, x, y = self:GetPoint()
        AccountPlayedPopupDB.point = point
        AccountPlayedPopupDB.x = x
        AccountPlayedPopupDB.y = y
    end)

    f:SetResizable(true)
    if f.SetResizeBounds then
        f:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
    elseif f.SetMinResize then
        f:SetMinResize(MIN_W, MIN_H)
        f:SetMaxResize(MAX_W, MAX_H)
    end
    f:SetClampedToScreen(true)

    local br = CreateFrame("Button", nil, f)
    br:SetSize(16, 16)
    br:SetPoint("BOTTOMRIGHT", -6, 6)
    br:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    br:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    br:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    br:SetScript("OnMouseDown", function(self) self:GetParent():StartSizing("BOTTOMRIGHT") end)
    br:SetScript("OnMouseUp", function(self) self:GetParent():StopMovingOrSizing() end)

    f:SetBackdrop({
        bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true,
        tileSize = 32,
        edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 }
    })
    f:SetBackdropColor(0, 0, 0, 0.5)

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    f.title:SetPoint("TOP", f, "TOP", 0, -12)
    f.title:SetText(L["WINDOW_TITLE"])

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -10, -10)
    close:SetScript("OnClick", function()
        PlaySound(SOUNDKIT.IG_MAINMENU_CLOSE)
        f:Hide()
    end)

    table.insert(UISpecialFrames, "AccountPlayedPopup")

    f:SetScript("OnHide", function()
        if AP.charPanel then AP.charPanel:Hide() end
        AP.charPanelClass = nil
    end)

    local scrollFrame = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 15, -64)
    scrollFrame:SetPoint("BOTTOMRIGHT", -30, 50)
    f.scrollFrame = scrollFrame

    local content = CreateFrame("Frame", nil, scrollFrame)
    content:SetSize(1, 1)
    scrollFrame:SetScrollChild(content)
    f.content = content

    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local step = 20
        local new = self:GetVerticalScroll() - delta * step
        new = math.max(0, math.min(new, self:GetVerticalScrollRange()))
        self:SetVerticalScroll(new)
    end)

    f.totalRow = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    f.totalRow:SetPoint("BOTTOMLEFT", 15, 18)
    f.totalRow:SetTextColor(1, 0.82, 0)

    local rowHeight = 22
    for i = 1, 20 do
        local row = CreateRow(content, START_W - 60, rowHeight)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * rowHeight)
        row:Hide()
        AP.popupRows[i] = row
    end

    f:SetScript("OnSizeChanged", function(self, w, h)
        if w < MIN_W then self:SetWidth(MIN_W) end
        if h < MIN_H then self:SetHeight(MIN_H) end
        if w > MAX_W then self:SetWidth(MAX_W) end
        if h > MAX_H then self:SetHeight(MAX_H) end

        AccountPlayedPopupDB.width = self:GetWidth()
        AccountPlayedPopupDB.height = self:GetHeight()

        local cw = self.scrollFrame:GetWidth()
        self.content:SetWidth(cw)
        for _, row in ipairs(AP.popupRows) do
            row:SetWidth(cw)
        end

        UpdateScrollBarVisibility(self)
    end)

    -- Format toggle checkbox
    local checkBox = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    checkBox:SetSize(24, 24)
    checkBox:SetPoint("BOTTOMRIGHT", -28, 20)
    checkBox:SetChecked(AccountPlayedPopupDB.useYears)

    checkBox.text = checkBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    checkBox.text:SetPoint("RIGHT", checkBox, "LEFT", -4, 0)
    checkBox.text:SetText(L["USE_YEARS_LABEL"])
    checkBox.text:SetTextColor(0.9, 0.9, 0.9)

    checkBox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(L["TIME_FORMAT_TITLE"], 1, 1, 1)
        GameTooltip:AddLine(L["TIME_FORMAT_YEARS"], 0.8, 0.8, 0.8)
        GameTooltip:AddLine(L["TIME_FORMAT_HOURS"], 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)

    checkBox:SetScript("OnLeave", function() GameTooltip:Hide() end)

    checkBox:SetScript("OnClick", function(self)
        AccountPlayedPopupDB.useYears = self:GetChecked()
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        if AP.popupFrame and AP.popupFrame.UpdateDisplay then
            AP.popupFrame:UpdateDisplay()
        end
    end)

    f.formatCheckbox = checkBox

    local viewButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    viewButton:SetSize(130, 22)
    viewButton:SetPoint("TOPLEFT", 18, -39)
    viewButton:SetScript("OnClick", function()
        AccountPlayedPopupDB.viewMode = AccountPlayedPopupDB.viewMode == "characters" and "classes" or "characters"
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        if AP.popupFrame and AP.popupFrame.UpdateDisplay then
            AP.popupFrame:UpdateDisplay()
        end
    end)
    f.viewButton = viewButton

    -- Display update method
    f.UpdateDisplay = function(self)
        local accountTotal = GetAccountTotal()
        local isCharacterView = AccountPlayedPopupDB.viewMode == "characters"
        local sorted

        if isCharacterView then
            sorted = GetCharacters()
        else
            local totals = GetClassTotals()
            sorted = {}
            for class, time in pairs(totals) do
                table.insert(sorted, { class = class, time = time })
            end
            table.sort(sorted, function(a, b) return a.time > b.time end)
        end

        viewButton:SetText(
            isCharacterView
                and (L["VIEW_BY_CLASS"] or "View by Class")
                or (L["VIEW_BY_CHARACTER"] or "View by Character")
        )
        self.title:SetText(
            isCharacterView
                and (L["WINDOW_TITLE_CHARACTERS"] or "Account Played - Time by Character")
                or L["WINDOW_TITLE"]
        )

        if accountTotal == 0 or #sorted == 0 then
            AP.popupRows[1].classText:SetText(L["NO_DATA"])
            AP.popupRows[1].bar:SetValue(0)
            AP.popupRows[1].valueText:SetText("")
            AP.popupRows[1].className = nil
            AP.popupRows[1].characterKey = nil
            AP.popupRows[1].characterLabel = nil
            AP.popupRows[1].characterFullName = nil
            AP.popupRows[1]:Show()
            for i = 2, #AP.popupRows do AP.popupRows[i]:Hide() end
            self.content:SetHeight(22)
            UpdateScrollBarVisibility(self)
            self.totalRow:SetText(L["TOTAL"] .. FormatTimeTotal(0, AccountPlayedPopupDB.useYears))
            return
        end

        local topTime = sorted[1].time

        for i = #AP.popupRows + 1, #sorted do
            local row = CreateRow(self.content, self.scrollFrame:GetWidth(), 22)
            row:SetPoint("TOPLEFT", 0, -(i - 1) * 22)
            row:Hide()
            AP.popupRows[i] = row
        end

        for i, row in ipairs(AP.popupRows) do
            local entry = sorted[i]
            if entry then
                local percent    = entry.time / accountTotal
                local barPercent = entry.time / topTime
                local color      = RAID_CLASS_COLORS[entry.class] or { r = 1, g = 1, b = 1 }
                local label      = isCharacterView and entry.label or GetLocalizedClass(entry.class)
                local fullName   = isCharacterView and ((entry.realm ~= "") and (entry.name .. "-" .. entry.realm) or entry.name) or nil

                row.className         = not isCharacterView and entry.class or nil
                row.characterKey      = isCharacterView and entry.key or nil
                row.characterClass    = isCharacterView and entry.class or nil
                row.characterTime     = isCharacterView and entry.time or nil
                row.characterLabel    = isCharacterView and entry.label or nil
                row.characterFullName = fullName
                row.classText:SetWidth(isCharacterView and 180 or CLASS_COL_W)
                row.classText:SetText(label)
                row.classText:SetTextColor(color.r, color.g, color.b)
                row.bar:SetValue(barPercent)
                row.bar:SetStatusBarColor(color.r, color.g, color.b)

                -- Render the value column according to the player's display preference:
                --   "both"    -> "XX.X% NNNd"   (default)
                --   "days"    -> "NNNd"
                --   "percent" -> "XX.X%"
                local mode = AccountPlayedPopupDB.valueMode or "both"
                if mode == "days" then
                    row.valueText:SetText(FormatTimeSmart(entry.time, AccountPlayedPopupDB.useYears))
                elseif mode == "percent" then
                    row.valueText:SetText(string.format("%4.1f%%", percent * 100))
                else
                    row.valueText:SetText(string.format("%4.1f%% %s",
                        percent * 100,
                        FormatTimeSmart(entry.time, AccountPlayedPopupDB.useYears)))
                end

                row:Show()
            else
                row.className         = nil
                row.characterKey      = nil
                row.characterClass    = nil
                row.characterTime     = nil
                row.characterLabel    = nil
                row.characterFullName = nil
                row:Hide()
            end
        end

        self.content:SetHeight(#sorted * 22)
        UpdateScrollBarVisibility(self)
        self.totalRow:SetText(L["TOTAL"] .. FormatTimeTotal(accountTotal, AccountPlayedPopupDB.useYears))

        if AP.charPanel and AP.charPanel:IsShown() and AP.charPanelClass then
            AP.ShowCharPanel(AP.charPanelClass, true)
        end
    end

    f:Hide()
    AP.popupFrame = f
    return f
end

local function UpdatePopup()
    local f = CreatePopup()
    if f.formatCheckbox then
        f.formatCheckbox:SetChecked(AccountPlayedPopupDB.useYears)
    end
    f:UpdateDisplay()
    f:Show()
end

--------------------------------------------------
-- Slash Commands
--------------------------------------------------

AP.ToggleClassWindow = function()
    if AP.popupFrame and AP.popupFrame:IsShown() then
        PlaySound(SOUNDKIT.IG_MAINMENU_CLOSE)
        AP.popupFrame:Hide()
    else
        PlaySound(SOUNDKIT.IG_MAINMENU_OPEN)
        UpdatePopup()
    end
end

SLASH_ACCOUNTPLAYEDPOPUP1 = "/apclasswin"
SlashCmdList.ACCOUNTPLAYEDPOPUP = function()
    print("|cff00ff00Account Played:|r " .. L["MSG_CLASSWIN_DEPRECATED"])
    AP.ToggleClassWindow()
end

--------------------------------------------------
-- Events
--------------------------------------------------

AP.mainFrame:RegisterEvent("ADDON_LOADED")
AP.mainFrame:RegisterEvent("PLAYER_LOGIN")
AP.mainFrame:RegisterEvent("TIME_PLAYED_MSG")

AP.mainFrame:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        local loadedAddon = ...
        if loadedAddon == addonName then
            MigrateOldData()
            self:UnregisterEvent("ADDON_LOADED")
        end
    elseif event == "PLAYER_LOGIN" then
        SafeRequestTimePlayed()
    elseif event == "TIME_PLAYED_MSG" then
        local totalTimePlayed = ...
        local realm, name, guid = GetCharInfo()
        if not name or not (guid or realm) then return end
        local charKey = GetCharKey(realm, name, guid)
        local _, classFile = UnitClass("player")
        classFile = classFile or "UNKNOWN"

        local existing = AccountPlayedDB[charKey]
        if type(existing) ~= "table" then existing = nil end

        -- First login of a GUID-tracked character: claim its legacy
        -- "Realm-Name" entry, if there is one that plausibly belongs to it.
        -- Played time only ever grows, so a legacy entry with MORE time or a
        -- different class is a different character that happened to share the
        -- name; leave that one alone for its own owner to claim.
        if guid and not existing then
            local legacyKey = GetLegacyKey(realm, name)
            local legacy = AccountPlayedDB[legacyKey]
            if type(legacy) == "table" and legacy.time and not legacy.guid
                and legacy.time <= totalTimePlayed
                and (legacy.class == classFile or legacy.class == "UNKNOWN") then
                AccountPlayedDB[legacyKey] = nil
            end
        end

        if not existing or not existing.time or totalTimePlayed > existing.time then
            AccountPlayedDB[charKey] = {
                time  = totalTimePlayed,
                class = classFile,
                name  = name,
                realm = realm,
                guid  = guid,
            }
        else
            -- Time is not newer, but keep identity data current (renames, transfers).
            existing.class = classFile
            existing.name  = name
            existing.realm = realm
            existing.guid  = guid
        end
    end
end)

--------------------------------------------------
-- Minimap Slash Commands
--------------------------------------------------

SLASH_ACCOUNTPLAYED1 = "/aplayed"
SlashCmdList.ACCOUNTPLAYED = function(input)
    input = (input or ""):match("^%s*(.-)%s*$"):lower()
    if input == "minimap" then
        local show = AccountPlayedMinimapDB and AccountPlayedMinimapDB.hide
        AP.SetMinimapVisible(show)
        print("|cff00ff00Account Played:|r " .. L[show and "MSG_MINIMAP_SHOWN" or "MSG_MINIMAP_HIDDEN"])
    elseif input == "show" then
        AP.ToggleClassWindow()
    elseif input == "reset" then
        if AP.ResetMinimapButton then
            AP.ResetMinimapButton()
        else
            print("|cff00ff00Account Played:|r " .. L["MSG_MINIMAP_NOT_INIT"])
        end
    elseif input == "export" then
        if AP.ShowExport then AP.ShowExport() end
    elseif input == "import" then
        if AP.ShowImport then AP.ShowImport() end
    else
        print("|cff00ff00Account Played:|r " .. L["CMD_HELP_HEADER"])
        print("  |cffffff00/aplayed show|r     - " .. L["CMD_HELP_SHOW_DESC"])
        print("  |cffffff00/aplayed minimap|r  - " .. L["CMD_HELP_MINIMAP_DESC"])
        print("  |cffffff00/aplayed reset|r    - " .. L["CMD_HELP_RESET_DESC"])
        print("  |cffffff00/aplayed export|r   - " .. L["CMD_HELP_EXPORT_DESC"])
        print("  |cffffff00/aplayed import|r   - " .. L["CMD_HELP_IMPORT_DESC"])
    end
end

--------------------------------------------------
-- LibDataBroker plugin
--------------------------------------------------

local ldb = LibStub("LibDataBroker-1.1"):NewDataObject("AccountPlayed", {
    type = "data source",
    text = "AccountPlayed",
    icon = "Interface\\Icons\\INV_Misc_PocketWatch_01",
    OnTooltipShow = function(tooltip)
        tooltip:AddLine("|cffffffffAccount Played|r")
        tooltip:AddLine("Click to toggle the played time window")
    end,
    OnClick = function(_, button)
        if button == "LeftButton" then
            AP.ToggleClassWindow()
        end
    end,
})
