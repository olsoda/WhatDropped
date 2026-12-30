local _, WD = ...

WD.PREFIX = "WhatDropped"
WD.UNCOMMON, WD.RARE, WD.EPIC = 2, 3, 4
WD.STALE_AFTER = 6 * 60 * 60 -- a list untouched for this long belongs to an earlier raid

WD.defaults = {
    minQuality = WD.RARE,
    showGiven = true,
    sort = "use",
    locked = false,
    shown = true,
    minimized = false,
    width = 290,
    height = 380,
}

function WD:Print(text)
    DEFAULT_CHAT_FRAME:AddMessage("|cffe3b86bWhat Dropped:|r " .. text)
end

-- During boss fights the client can hand addons "secret" values that error when compared.
function WD.Readable(value)
    return value ~= nil and not (issecretvalue and issecretvalue(value))
end

----------------------------------------------------------------------
-- Names. Forever characters have a first and last name and no realm.
-- Depending on the API you get "Cline Gloomhaunt", "Cline-Gloomhaunt", or
-- either of those followed by "-ServerLabel". We store "Cline Gloomhaunt".
----------------------------------------------------------------------

local function squash(text)
    return (text:gsub("[%s%-]", "")):lower()
end

function WD.CleanName(name, lastName)
    if not WD.Readable(name) or type(name) ~= "string" or name == "" then return nil end
    local realm = squash(GetRealmName() or "")
    if WD.Readable(lastName) and type(lastName) == "string" and lastName ~= ""
        and squash(lastName) ~= realm and not name:find("[%s%-]") then
        name = name .. " " .. lastName
    end
    local before, after = name:match("^(.+)%-(.-)$")
    if before and realm ~= "" and squash(after) == realm then name = before end
    return (name:gsub("%-", " ", 1))
end

-- Some events only give the first name, so a missing last name still matches.
function WD.SameName(a, b)
    if not a or not b then return false end
    a, b = a:lower(), b:lower()
    if a == b then return true end
    local firstA, firstB = a:match("^%S+"), b:match("^%S+")
    return firstA == firstB and (firstA == a or firstB == b)
end

function WD.UnitFullName(unit)
    return WD.CleanName(UnitName(unit))
end

function WD:Me()
    self.me = self.me or self.UnitFullName("player")
    return self.me
end

function WD:MasterLooter()
    if not IsInGroup() then return nil end
    local method, partyID, raidID = C_PartyInfo.GetLootMethod()
    if method ~= Enum.LootMethod.Masterlooter then return nil end
    if raidID and raidID > 0 then return self.UnitFullName("raid" .. raidID) end
    if partyID == 0 then return self:Me() end
    if partyID then return self.UnitFullName("party" .. partyID) end
end

function WD:IsMasterLooter()
    return self.SameName(self:MasterLooter(), self:Me())
end

function WD:InGroupInstance()
    local inside, kind = IsInInstance()
    return IsInGroup() and inside and (kind == "raid" or kind == "party")
end
