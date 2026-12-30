local _, WD = ...
local Session = WD.Session

--[[
Two ways of noticing loot:

  Master looter: on Forever master loot goes straight into their bags, so we
  watch the bags. Each physical item has a GUID, which makes duplicates and
  hand-outs exact.

  Everyone else: the loot window, loot messages, and items the master looter
  links in raid chat. A best effort for when the master looter doesn't have the addon.
]]

local Tracker = { missing = {}, missingTrade = {}, tries = {} }
WD.Tracker = Tracker

local BOSS_CREDIT = 600   -- loot is "from" a boss for this long, or until the next pull
local PULL_GRACE = 15     -- dropping in and out of combat right after a kill is not a pull
local TRADE_CREDIT = 6    -- an item gone this soon after a trade went to that partner
local GONE_AFTER = 1.5    -- bags can look empty for a moment while zoning
local MAX_TRIES = 4

function Tracker:Boss()
    if self.boss and GetTime() - self.bossTime < BOSS_CREDIT then return self.boss end
end

----------------------------------------------------------------------
-- Master looter: bags
----------------------------------------------------------------------

local function isRaidDrop(self, bag, slot, info, guid)
    if (info.quality or 0) < WD.UNCOMMON then return false end
    local seconds = WD:TradeSecondsLeft(bag, slot)
    if seconds then return true, seconds end
    if info.isBound then
        -- The trade timer can show up a moment after the item does.
        self.tries[guid] = (self.tries[guid] or 0) + 1
        if self.tries[guid] < MAX_TRIES then return nil end
        return false
    end
    -- Bind-on-equip: anything new that didn't come from another window.
    return not self.busy
end

local function expiry(seconds)
    return seconds and GetServerTime() + seconds or nil
end

-- everything: also pick up items that were in the bags before tracking began
function Tracker:Scan(everything)
    if not WD.session or not self.ready then return end
    if WD:IsMasterLooter() and WD:InGroupInstance() then WD:DropStaleList() end
    local s = WD.session
    local me, isML = WD:Me(), WD:IsMasterLooter()
    local owner = Session.FindOwner(s, me)
    if not isML and not everything and not (owner and next(owner.items)) then
        s.seen = nil
        return
    end

    local tracked = {}
    for _, e in pairs(owner and owner.items or {}) do
        if e.guid then tracked[e.guid] = e end
    end

    local baseline = s.seen == nil
    if baseline then s.seen = {} end
    local tracking = isML and WD:InGroupInstance()
    local present, any, retry, added = {}, false, false, 0

    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local location = info and ItemLocation:CreateFromBagAndSlot(bag, slot)
            local guid = location and C_Item.DoesItemExist(location) and C_Item.GetItemGUID(location)
            if guid then
                any, present[guid] = true, true
                local entry = tracked[guid]
                if entry then
                    self.missing[guid], self.missingTrade[guid] = nil, nil
                    local changed = entry.status == "g" or entry.count ~= info.stackCount
                    if entry.status == "g" then entry.status, entry.to = "a", nil end
                    entry.count = info.stackCount
                    if self.refreshTimers and entry.expires then
                        local fresh = expiry(WD:TradeSecondsLeft(bag, slot)) or GetServerTime()
                        if math.abs(fresh - entry.expires) > 90 then
                            entry.expires, changed = fresh, true
                        end
                    end
                    if changed then WD.Comm:MarkDirty(entry.uid) WD:Changed() end
                elseif everything or not s.seen[guid] then
                    local drop, seconds = false, nil
                    if everything then
                        seconds = WD:TradeSecondsLeft(bag, slot)
                        drop = seconds ~= nil and (info.quality or 0) >= WD.UNCOMMON
                    elseif tracking and not baseline then
                        drop, seconds = isRaidDrop(self, bag, slot, info, guid)
                    end
                    if drop == nil then
                        retry = true
                    else
                        s.seen[guid], self.tries[guid] = true, nil
                        if drop then
                            local item = Session.ItemString(info.hyperlink)
                            local entry = item and Session.Track(s, me, item, GetServerTime(), {
                                guid = guid, count = info.stackCount, boss = self:Boss(),
                                expires = expiry(seconds),
                            })
                            if entry then
                                added = added + 1
                                WD.Comm:MarkDirty(entry.uid)
                            end
                        end
                    end
                end
            end
        end
    end
    self.refreshTimers = nil

    if any then
        for guid, entry in pairs(tracked) do
            if entry.status == "a" and not present[guid] then
                self.missing[guid] = self.missing[guid] or GetTime()
                if GetTime() - self.missing[guid] >= GONE_AFTER then
                    self.missing[guid] = nil
                    entry.status, entry.to = "g", self.missingTrade[guid]
                    self.missingTrade[guid] = nil
                    WD.Comm:MarkDirty(entry.uid)
                    WD:Changed()
                else
                    -- Remember the partner now; the recheck may come too late.
                    if self.trade and GetTime() - self.trade.time < TRADE_CREDIT then
                        self.missingTrade[guid] = self.trade.name
                    end
                    retry = true
                end
            end
        end
    end

    if added > 0 then WD:Changed() end
    if retry then self:ScanSoon(0.8) end
    return added
end

function Tracker:ScanSoon(delay)
    if self.scanPending then return end
    self.scanPending = true
    C_Timer.After(delay or 0.2, function()
        self.scanPending = nil
        self:Scan()
    end)
end

function Tracker:Remove(uid)
    local owner = Session.FindOwner(WD.session, WD:Me())
    local entry = owner and owner.items[uid]
    if not entry then return end
    entry.status = "x"
    WD.Comm:MarkDirty(uid)
    WD:Changed()
end

----------------------------------------------------------------------
-- Everyone else: loot window and chat
----------------------------------------------------------------------

function Tracker:ReadLootWindow()
    if WD:IsMasterLooter() or not WD:InGroupInstance() then return end
    WD:DropStaleList()
    local corpses = {}
    for slot = 1, GetNumLootItems() do
        local item = Session.ItemString(GetLootSlotLink(slot))
        local quality = select(5, GetLootSlotInfo(slot)) or 0
        local source = GetLootSourceInfo(slot)
        if item and quality >= WD.UNCOMMON and source and not source:find("^Item") then
            corpses[source] = corpses[source] or {}
            table.insert(corpses[source], item)
        end
    end
    for source, items in pairs(corpses) do
        if Session.SawCorpse(WD.session, source, items, GetServerTime(), self:Boss()) then
            WD:Changed()
        end
    end
end

local function goodQuality(item)
    return (C_Item.GetItemQualityByID(Session.ItemID(item)) or WD.UNCOMMON) >= WD.UNCOMMON
end

-- CHAT_MSG_LOOT also carries roll results, so the message has to match one of
-- the "receives loot" formats exactly.
local lootFormats

function WD.ParseLootMessage(text)
    lootFormats = lootFormats or {
        { WD.FormatToPattern(LOOT_ITEM_SELF_MULTIPLE), true },
        { WD.FormatToPattern(LOOT_ITEM_SELF), true },
        { WD.FormatToPattern(LOOT_ITEM_MULTIPLE), false },
        { WD.FormatToPattern(LOOT_ITEM), false },
    }
    for _, format in ipairs(lootFormats) do
        local a, b, c = text:match(format[1])
        if a and format[2] then return true, a, tonumber(b) or 1 end
        if a then return a, b, tonumber(c) or 1 end
    end
end

function Tracker:LootMessage(text)
    if not WD.Readable(text) or not WD:InGroupInstance() then return end
    local who, link, count = WD.ParseLootMessage(text)
    local item = Session.ItemString(link)
    if not item or not goodQuality(item) then return end
    who = who == true and WD:Me() or WD.CleanName(who)
    local ml = WD:MasterLooter()
    local byML = ml and WD.SameName(who, ml) or false
    if byML and WD:IsMasterLooter() then return end -- the bag scan has it
    WD:DropStaleList()
    Session.SawLooted(WD.session, item, GetServerTime(), who, byML, count, self:Boss())
    WD:Changed()
end

function Tracker:RaidMessage(text, sender)
    if not WD.Readable(text) or not WD.Readable(sender) then return end
    if WD:IsMasterLooter() or not WD:InGroupInstance() then return end
    if not WD.SameName(WD.CleanName(sender), WD:MasterLooter()) then return end
    WD:DropStaleList()
    for link in text:gmatch("|H(item:[^|]+)|h") do
        local item = Session.ItemString(link)
        if item and goodQuality(item)
            and Session.SawLink(WD.session, item, GetServerTime(), self:Boss()) then
            WD:Changed()
        end
    end
end

----------------------------------------------------------------------
-- Context: bosses, trades, and windows that also put items in bags
----------------------------------------------------------------------

function Tracker:BossKilled(name)
    if not WD.Readable(name) then return end
    self.boss, self.bossTime = name, GetTime()
end

function Tracker:Pulled()
    if self.boss and GetTime() - self.bossTime > PULL_GRACE then self.boss = nil end
end

function Tracker:TradeOpened()
    self.partner = WD.UnitFullName("npc")
    self:SetBusy(true)
end

function Tracker:TradeClosed()
    if self.partner then self.trade = { name = self.partner, time = GetTime() } end
    self.partner = nil
    self:SetBusy(false)
    self:ScanSoon()
end

function Tracker:SetBusy(busy)
    self.busyToken = (self.busyToken or 0) + 1
    if busy then
        self.busy = true
        return
    end
    local token = self.busyToken
    C_Timer.After(2, function()
        if self.busyToken == token then self.busy = false end
    end)
end
