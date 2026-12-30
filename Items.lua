local _, WD = ...
local Session = WD.Session

----------------------------------------------------------------------
-- Reading tooltips. C_TooltipInfo.GetBagItem is reported to error on
-- Forever, so we read a hidden tooltip instead.
----------------------------------------------------------------------

local scanner

local function tooltipLines(method, ...)
    if not scanner then
        scanner = CreateFrame("GameTooltip", "WhatDroppedScanTooltip", nil, "GameTooltipTemplate")
    end
    scanner:SetOwner(UIParent, "ANCHOR_NONE")
    scanner:ClearLines()
    scanner[method](scanner, ...)
    local lines = {}
    for i = 1, scanner:NumLines() do
        local line = _G["WhatDroppedScanTooltipTextLeft" .. i]
        local text = line and line:GetText()
        if WD.Readable(text) then lines[#lines + 1] = text end
    end
    scanner:Hide()
    return lines
end

-- Turns a format string such as "Classes: %s" into a pattern.
function WD.FormatToPattern(format)
    local pattern = format:gsub("%%%d%$", "%%")
    pattern = pattern:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
    return "^" .. pattern:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)") .. "$"
end

-- "%d |4hour:hrs;" -> { "hour", "hrs" }
local function unitWords(format)
    local words = {}
    for word in format:gsub("%%d", ""):gsub("|4", ""):gsub("[:;]", " "):gmatch("%S+") do
        words[#words + 1] = word
    end
    return words
end

function WD.ParseDuration(text)
    local units = {
        { unitWords(INT_SPELL_DURATION_HOURS), 3600 },
        { unitWords(INT_SPELL_DURATION_MIN), 60 },
        { unitWords(INT_SPELL_DURATION_SEC), 1 },
    }
    local total, found = 0, false
    for _, unit in ipairs(units) do
        for _, word in ipairs(unit[1]) do
            local start = text:find("%d+%s*" .. word:gsub("%p", "%%%0"))
            if start then
                total = total + tonumber(text:match("%d+", start)) * unit[2]
                found = true
                break
            end
        end
    end
    return found and total or nil
end

-- Seconds left to trade this bag item, or nil if it has no trade timer.
function WD:TradeSecondsLeft(bag, slot)
    self.tradePattern = self.tradePattern or self.FormatToPattern(BIND_TRADE_TIME_REMAINING)
    for _, line in ipairs(tooltipLines("SetBagItem", bag, slot)) do
        local left = line:gsub("\n", " "):match(self.tradePattern)
        if left then return self.ParseDuration(left) or 0 end
    end
end

----------------------------------------------------------------------
-- "Can I use this?" means the class can equip or learn it, ignoring level.
-- It says nothing about whether it is an upgrade.
----------------------------------------------------------------------

local function set(...)
    local t = {}
    for _, v in ipairs({ ... }) do t[v] = true end
    return t
end

-- Enum.ItemArmorSubclass: 1 cloth 2 leather 3 mail 4 plate 6 shield 7 libram 8 idol 9 totem
local ARMOR = {
    WARRIOR = set(1, 2, 3, 4, 6), PALADIN = set(1, 2, 3, 4, 6, 7),
    HUNTER = set(1, 2, 3), SHAMAN = set(1, 2, 3, 6, 9),
    ROGUE = set(1, 2), DRUID = set(1, 2, 8),
    PRIEST = set(1), MAGE = set(1), WARLOCK = set(1),
}
-- Enum.ItemWeaponSubclass: 0/1 axe 2 bow 3 gun 4/5 mace 6 polearm 7/8 sword
-- 10 staff 13 fist 15 dagger 16 thrown 18 crossbow 19 wand
local WEAPON = {
    WARRIOR = set(0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 15, 16, 18),
    PALADIN = set(0, 1, 4, 5, 6, 7, 8),
    HUNTER = set(0, 1, 2, 3, 6, 7, 8, 10, 13, 15, 16, 18),
    ROGUE = set(2, 3, 4, 7, 13, 15, 16, 18),
    SHAMAN = set(0, 1, 4, 5, 10, 13, 15),
    DRUID = set(4, 5, 10, 13, 15),
    PRIEST = set(4, 10, 15, 19),
    MAGE = set(7, 10, 15, 19), WARLOCK = set(7, 10, 15, 19),
}
local CLASS_WEAPON, CLASS_ARMOR = 2, 4

function WD.ClassCanEquip(class, equipLoc, classID, subClassID)
    if classID == CLASS_WEAPON then
        return WEAPON[class] and WEAPON[class][subClassID] or false
    elseif classID == CLASS_ARMOR then
        -- Rings, necks, trinkets, off-hand frills and cloaks fit everyone.
        if subClassID == 0 or equipLoc == "INVTYPE_CLOAK" then return true end
        return ARMOR[class] and ARMOR[class][subClassID] or false
    end
    return false
end

-- Tier pieces and tokens carry a "Classes: Priest, Mage" line.
function WD.ClassLineAllows(lines, className)
    local pattern = WD.FormatToPattern(ITEM_CLASSES_ALLOWED)
    for _, line in ipairs(lines) do
        local list = line:match(pattern)
        if list then
            for name in (list .. ","):gmatch("%s*(.-)%s*,") do
                if name == className then return true end
            end
            return false
        end
    end
    return nil
end

local function isUsable(itemID, itemLink, equipLoc, classID, subClassID)
    local className, class = UnitClass("player")
    local allowed = WD.ClassLineAllows(tooltipLines("SetHyperlink", itemLink), className)
    if allowed == false then return false end
    if WD.ClassCanEquip(class, equipLoc, classID, subClassID) then return true end
    if classID ~= CLASS_WEAPON and classID ~= CLASS_ARMOR and allowed then return true end
    -- Recipes, plus any proficiency Forever added that the tables don't know.
    return C_PlayerInfo.CanUseItem(itemID)
end

local cache = {}

function WD:ItemInfo(item)
    local data = cache[item]
    if data then return data end
    local itemID = Session.ItemID(item)
    local name, link, quality = C_Item.GetItemInfo("item:" .. item)
    if not name then
        C_Item.RequestLoadItemDataByID(itemID)
        return nil
    end
    local _, _, _, equipLoc, icon, classID, subClassID = C_Item.GetItemInfoInstant("item:" .. item)
    data = {
        name = name, link = link, quality = quality, icon = icon,
        slot = equipLoc ~= "" and _G[equipLoc] or "",
        usable = isUsable(itemID, link, equipLoc, classID, subClassID),
    }
    cache[item] = data
    return data
end

-- Learning a profession or weapon changes what is usable.
function WD:ForgetItemInfo()
    wipe(cache)
end
