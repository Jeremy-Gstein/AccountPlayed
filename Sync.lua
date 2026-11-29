--------------------------------------------------
-- Account Played - Sync Module (Export / Import)
--
-- Original idea and first implementation by Hadoukenww
-- (CurseForge: https://www.curseforge.com/members/hadoukenww)
--
-- WoW stores SavedVariables per *game* account
-- (WTF\Account\WOW1\..., WTF\Account\WOW2\..., etc)
-- and provides no API to read another account's data.
-- This module bridges that gap manually:
--   /aplayed export  -> copyable string of this account's DB
--   /aplayed import  -> paste a string from another account,
--                       merged into this account's DB
--------------------------------------------------
local _, addonTable = ...
local L = addonTable.L

AccountPlayed = AccountPlayed or {}
local AP = AccountPlayed

local EXPORT_PREFIX = "!APSYNC2!"

-- Sanity cap on a single character's played time (100 years in seconds).
local MAX_SECONDS = 3153600000

--------------------------------------------------
-- Serialization
--------------------------------------------------
-- DB layout (see AccountPlayed.lua):
--   AccountPlayedDB[key] = { time, class, name, realm, guid }
-- key is the character GUID, or "Realm-Name" for legacy entries.
--
-- Format: !APSYNC2!key:guid:name:realm:CLASS:seconds;key:guid:name:realm:CLASS:seconds;...
-- guid / name / realm may be empty (legacy entries). Keys, GUIDs, character names
-- and normalized realm names never contain ':' or ';', so plain delimiters are safe.

local function SerializeDB()
    local keys = {}
    for charKey in pairs(AccountPlayedDB) do
        keys[#keys + 1] = tostring(charKey)
    end
    table.sort(keys)

    local parts = { EXPORT_PREFIX }
    for _, charKey in ipairs(keys) do
        local data = AccountPlayedDB[charKey]
        local t, class, guid, name, realm
        if type(data) == "table" then
            t     = tonumber(data.time)
            class = data.class or "UNKNOWN"
            guid  = data.guid or ""
            name  = data.name or ""
            realm = data.realm or ""
        elseif type(data) == "number" then
            t, class, guid, name, realm = data, "UNKNOWN", "", "", "" -- pre-migration entry
        end
        if t and t > 0 and t <= MAX_SECONDS then
            parts[#parts + 1] = string.format("%s:%s:%s:%s:%s:%d;", charKey, guid, name, realm, class, t)
        end
    end
    return table.concat(parts)
end

-- Returns: imported, updated, skipped  (or nil, errorMessage)
local function ImportString(text)
    text = ((text or ""):gsub("[\r\n\t]", "")):match("^%s*(.-)%s*$")
    if text == "" then
        return nil, L["SYNC_ERR_EMPTY"]
    end
    if text:sub(1, #EXPORT_PREFIX) ~= EXPORT_PREFIX then
        return nil, L["SYNC_ERR_FORMAT"]
    end

    local body = text:sub(#EXPORT_PREFIX + 1)
    local imported, updated, skipped = 0, 0, 0

    for entry in body:gmatch("([^;]+)") do
        local charKey, guid, name, realm, class, secs =
            entry:match("^([^:]+):([^:]*):([^:]*):([^:]*):(%u+):(%d+)$")
        secs = tonumber(secs)
        if charKey and secs and secs > 0 and secs <= MAX_SECONDS then
            local existing = AccountPlayedDB[charKey]
            if type(existing) == "number" then
                existing = { time = existing, class = "UNKNOWN" }
                AccountPlayedDB[charKey] = existing
            end
            if type(existing) ~= "table" or not existing.time then
                AccountPlayedDB[charKey] = {
                    time  = secs,
                    class = class,
                    name  = name ~= "" and name or nil,
                    realm = realm ~= "" and realm or nil,
                    guid  = guid ~= "" and guid or nil,
                }
                imported = imported + 1
            elseif secs > existing.time then
                -- Same character, newer snapshot -> keep the larger time.
                existing.time = secs
                if class ~= "UNKNOWN" then existing.class = class end
                if name  ~= "" then existing.name  = name  end
                if realm ~= "" then existing.realm = realm end
                if guid  ~= "" then existing.guid  = guid  end
                updated = updated + 1
            else
                -- Keep the existing time, but fill in anything it is missing.
                if existing.class == "UNKNOWN" and class ~= "UNKNOWN" then
                    existing.class = class
                end
                if not existing.name  and name  ~= "" then existing.name  = name  end
                if not existing.realm and realm ~= "" then existing.realm = realm end
                if not existing.guid  and guid  ~= "" then existing.guid  = guid  end
                skipped = skipped + 1
            end
        end
    end

    if imported == 0 and updated == 0 and skipped == 0 then
        return nil, L["SYNC_ERR_FORMAT"]
    end
    return imported, updated, skipped
end

--------------------------------------------------
-- Shared Export/Import frame
--------------------------------------------------

local FRAME_W, FRAME_H = 460, 280

local function CreateSyncFrame()
    if AP.syncFrame then return AP.syncFrame end

    local f = CreateFrame("Frame", "AccountPlayedSyncFrame", UIParent, "BackdropTemplate")
    f:SetSize(FRAME_W, FRAME_H)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(120)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)

    f:SetBackdrop({
        bgFile   = "Interface\\ChatFrame\\ChatFrameBackground",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    f:SetBackdropColor(0.05, 0.05, 0.05, 0.95)

    f.titleText = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.titleText:SetPoint("TOP", f, "TOP", 0, -14)

    f.hintText = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.hintText:SetPoint("TOP", f.titleText, "BOTTOM", 0, -4)
    f.hintText:SetTextColor(0.8, 0.8, 0.8)

    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)

    local scroll = CreateFrame("ScrollFrame", "AccountPlayedSyncScroll", f, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -56)
    scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -34, 48)

    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetFontObject(ChatFontNormal)
    edit:SetWidth(FRAME_W - 56)
    edit:SetAutoFocus(false)
    edit:SetMaxLetters(0)
    edit:SetScript("OnEscapePressed", function() f:Hide() end)
    scroll:SetScrollChild(edit)
    f.editBox = edit

    -- In export mode, keep the full string selected so Ctrl+C "just works"
    -- and accidental typing can't corrupt it.
    edit:SetScript("OnTextChanged", function(self)
        if f.mode == "export" and self:GetText() ~= f.exportString then
            self:SetText(f.exportString or "")
            self:HighlightText()
        end
    end)
    edit:SetScript("OnEditFocusGained", function(self)
        if f.mode == "export" then
            self:HighlightText()
        end
    end)

    local actionBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    actionBtn:SetSize(120, 24)
    actionBtn:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
    actionBtn:SetScript("OnClick", function()
        if f.mode == "import" then
            local imported, updated, skipped = ImportString(f.editBox:GetText())
            if not imported then
                print("|cffff0000Account Played:|r " .. (updated or L["SYNC_ERR_FORMAT"]))
                return
            end
            print("|cff00ff00Account Played:|r "
                .. string.format(L["SYNC_IMPORT_RESULT"], imported, updated, skipped))
            if AP.popupFrame and AP.popupFrame:IsShown() then
                AP.popupFrame:UpdateDisplay()
            end
            f:Hide()
        else
            f.editBox:SetFocus()
            f.editBox:HighlightText()
        end
    end)
    f.actionBtn = actionBtn

    f:Hide()
    AP.syncFrame = f
    table.insert(UISpecialFrames, "AccountPlayedSyncFrame")
    return f
end

--------------------------------------------------
-- Public entry points
--------------------------------------------------

function AP.ShowExport()
    local f = CreateSyncFrame()
    f.mode = "export"
    f.exportString = SerializeDB()
    f.titleText:SetText(L["SYNC_EXPORT_TITLE"])
    f.hintText:SetText(L["SYNC_EXPORT_HINT"])
    f.actionBtn:SetText(L["SYNC_SELECT_ALL"])
    f.editBox:SetText(f.exportString)
    f:Show()
    f.editBox:SetFocus()
    f.editBox:HighlightText()
end

function AP.ShowImport()
    local f = CreateSyncFrame()
    f.mode = "import"
    f.exportString = nil
    f.titleText:SetText(L["SYNC_IMPORT_TITLE"])
    f.hintText:SetText(L["SYNC_IMPORT_HINT"])
    f.actionBtn:SetText(L["SYNC_IMPORT_BUTTON"])
    f.editBox:SetText("")
    f:Show()
    f.editBox:SetFocus()
end
