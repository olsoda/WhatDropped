local ADDON, WD = ...
local Session, Comm, Tracker, UI = WD.Session, WD.Comm, WD.Tracker, WD.UI

-- Test mode shows a made-up session that is never saved or sent.
function WD:ViewSession()
    return self.test or self.session
end

function WD:ResetSession()
    local shared = self.session and self.session.shared
    self.session = Session.New(GetServerTime())
    WhatDroppedCharDB.session = self.session
    Comm.dirty = {}
    if shared then Comm:SendInterest() end -- now empty: withdraws it for everyone
    self:Changed()
end

function WD:NewList()
    local old = Session.FindOwner(self.session, self:Me())
    local seen = self.session.seen
    self:ResetSession()
    if old or self:IsMasterLooter() then
        -- Keep the bag baseline, or old loot would be picked up again. The new
        -- sid tells everyone else to start over too.
        self.session.seen = seen
        local owner = Session.OwnerFor(self.session, self:Me(), GetServerTime())
        if old then owner.sid = math.max(owner.sid, old.sid + 1) end
        Comm:SendDigest()
    end
    Comm:Request("*")
end

-- Changes to your list go through here so the raid hears about interest. Test
-- mode has its own session and stays quiet.
function WD:ToggleWant(key)
    local s = self:ViewSession()
    local interested = s.interest[key]
    Session.ToggleWant(s, key)
    if interested and s == self.session then Comm:SendInterest() end
    self:Changed()
end

function WD:ToggleInterest(key)
    local s = self:ViewSession()
    Session.ToggleInterest(s, key)
    if not Comm.InterestFits(s) then
        Session.ToggleInterest(s, key)
        return self:Print("That's as many items as you can be interested in at once.")
    end
    if s == self.session then Comm:SendInterest() end
    self:Changed()
end

-- Is this player still in the group? nil when we can't tell.
function WD:GroupCheck()
    if not IsInGroup() or self.test then return function() end end
    local names, complete = {}, true
    local prefix = IsInRaid() and "raid" or "party"
    for i = 1, IsInRaid() and GetNumGroupMembers() or GetNumSubgroupMembers() do
        local name = self.UnitFullName(prefix .. i)
        if name then names[#names + 1] = name else complete = false end
    end
    return function(who)
        for _, name in ipairs(names) do
            if self.SameName(name, who) then return true end
        end
        if complete then return false end
    end
end

-- Called before adding loot, so a new raid never lands on last night's list.
function WD:DropStaleList()
    if Session.IsStale(self.session, GetServerTime()) then self:NewList() end
end

-- Redraw soon. Many events arrive together, so do it once.
function WD:Changed()
    if self.redraw then return end
    self.redraw = true
    C_Timer.After(0.1, function()
        self.redraw = nil
        UI:Refresh()
    end)
end

function WD:PostToChat()
    local target = IsInRaid() and "RAID" or IsInGroup() and "PARTY"
    if not target then return self:Print("You're not in a group.") end
    if C_ChatInfo.InChatMessagingLockdown() then
        return self:Print("The game blocks addon chat during boss fights. Try again after the pull.")
    end
    local lines = {}
    for _, section in ipairs(UI.view) do
        for _, row in ipairs(section.key ~= "given" and section.rows or {}) do
            lines[#lines + 1] = { row.info.link .. (row.count > 1 and " x" .. row.count or ""), row }
        end
    end
    if #lines == 0 then return self:Print("Nothing to post.") end
    -- Don't give away which items are on your own list.
    table.sort(lines, function(a, b)
        if a[2].info.quality ~= b[2].info.quality then return a[2].info.quality > b[2].info.quality end
        return a[2].info.name < b[2].info.name
    end)
    for i, line in ipairs(lines) do
        C_Timer.After((i - 1) * 1, function()
            if not C_ChatInfo.InChatMessagingLockdown() then
                C_ChatInfo.SendChatMessage(line[1], target)
            end
        end)
    end
end

function WD:ToggleTest()
    if self.test then
        self.test = nil
    else
        -- { boss, minutes ago, items }; a full night, so there is something to scroll
        local night = {
            { "Lucifron", 118, "16800", "16863", "17109" },
            { "Magmadar", 104, "16814", "16847", "17069", "17073", "18203" },
            { "Gehennas", 91, "16812", "16826" },
            { false, 84, "16799", "11815", "12940" },
            { "Garr", 76, "18564", "17105", "18832" },
            { "Golemagg", 52, "17203", "17103", "17072" },
            { "Majordomo Executus", 31, "18646", "18703" },
            { "Ragnaros", 8, "17063", "18814", "18814", "17076", "17204", "16922", "17107", "18816" },
        }
        local now = GetServerTime()
        local s = Session.New(now)
        for _, kill in ipairs(night) do
            for i = 3, #kill do
                Session.Track(s, "Test Looter", kill[i], now, {
                    boss = kill[1] or nil, time = now - kill[2] * 60,
                    expires = kill[1] and now + (135 - kill[2]) * 60 or nil,
                })
            end
        end
        local items = s.owners["Test Looter"].items
        items[2].status, items[2].to = "g", "Test Winner"
        items[12].status, items[12].to = "g", "Another Winner"
        s.want, s.interest = { "17063", "16922" }, { ["17063"] = true }
        s.others = {
            ["Test Rogue"] = { class = "ROGUE", keys = { ["17063"] = true, ["18816"] = true } },
            ["Test Warrior"] = { class = "WARRIOR", keys = { ["17063"] = true, ["17076"] = true, ["16863"] = true } },
            ["Test Priest"] = { class = "PRIEST", keys = { ["16922"] = true, ["18814"] = true } },
        }
        self.test = s
    end
    UI:SetShown(true)
end

----------------------------------------------------------------------
-- Events
----------------------------------------------------------------------

local events = CreateFrame("Frame")
local on = {}

function on.ADDON_LOADED(name)
    if name ~= ADDON then return end
    WhatDroppedDB = WhatDroppedDB or {}
    for key, value in pairs(WD.defaults) do
        if WhatDroppedDB[key] == nil then WhatDroppedDB[key] = value end
    end
    WhatDroppedCharDB = WhatDroppedCharDB or {}
    C_ChatInfo.RegisterAddonMessagePrefix(WD.PREFIX)
    UI:Create()
end

function on.PLAYER_ENTERING_WORLD()
    if not WD.session then
        WD.session = WhatDroppedCharDB.session
        if not WD.session or Session.IsStale(WD.session, GetServerTime()) then WD:ResetSession() end
        WD.session.interest = WD.session.interest or {} -- saved by 0.2.0
        WD.session.others = WD.session.others or {}
        C_Timer.NewTicker(60, function()
            Tracker.refreshTimers = true
            Tracker:Scan()
            local owner = Session.FindOwner(WD.session, WD:Me())
            if owner and next(owner.items) then Comm:SendDigest() end
            Comm:RepeatInterest()
            WD:Changed()
        end)
    end
    -- Bags and group info are unreliable for a moment after a loading screen.
    Tracker.ready = false
    C_Timer.After(3, function()
        Tracker.ready, Tracker.refreshTimers = true, true
        Tracker:Scan()
        if IsInGroup() then
            Comm:SendDigest()
            Comm:Request("*")
            Comm:SendInterestSoon()
        end
        WD:Changed()
    end)
end

function on.GROUP_JOINED()
    C_Timer.After(3, function()
        Comm:Request("*")
        Comm:SendInterestSoon()
    end)
end

function on.BAG_UPDATE_DELAYED() Tracker:ScanSoon() end
function on.PARTY_LOOT_METHOD_CHANGED() Tracker:ScanSoon(0) end
function on.GROUP_ROSTER_UPDATE()
    Tracker:ScanSoon()
    WD:Changed()
end
function on.LOOT_READY() Tracker:ReadLootWindow() end
function on.LOOT_OPENED() Tracker:ReadLootWindow() end
function on.CHAT_MSG_LOOT(text) Tracker:LootMessage(text) end
function on.CHAT_MSG_RAID(text, sender) Tracker:RaidMessage(text, sender) end
on.CHAT_MSG_RAID_LEADER = on.CHAT_MSG_RAID
on.CHAT_MSG_RAID_WARNING = on.CHAT_MSG_RAID
on.CHAT_MSG_PARTY = on.CHAT_MSG_RAID
on.CHAT_MSG_PARTY_LEADER = on.CHAT_MSG_RAID
function on.CHAT_MSG_ADDON(...) Comm:Receive(...) end
function on.ENCOUNTER_END(_, name, _, _, success)
    if WD.Readable(success) and success == 1 then Tracker:BossKilled(name) end
end
function on.PLAYER_REGEN_DISABLED() Tracker:Pulled() end
function on.TRADE_SHOW() Tracker:TradeOpened() end
function on.TRADE_CLOSED() Tracker:TradeClosed() end
for _, window in ipairs({ "MAIL", "MERCHANT", "BANKFRAME", "AUCTION_HOUSE" }) do
    local show = window == "BANKFRAME" and "BANKFRAME_OPENED" or window .. "_SHOW"
    on[show] = function() Tracker:SetBusy(true) end
    on[window == "BANKFRAME" and "BANKFRAME_CLOSED" or window .. "_CLOSED"] = function() Tracker:SetBusy(false) end
end
function on.GET_ITEM_INFO_RECEIVED() if UI.frame then WD:Changed() end end
function on.SKILL_LINES_CHANGED() WD:ForgetItemInfo() end
function on.MODIFIER_STATE_CHANGED() UI:RefreshTooltip() end

events:SetScript("OnEvent", function(_, event, ...)
    -- Nothing but loading makes sense before there is a session.
    if WD.session or event == "ADDON_LOADED" or event == "PLAYER_ENTERING_WORLD" then on[event](...) end
end)
for event in pairs(on) do events:RegisterEvent(event) end

----------------------------------------------------------------------
-- Slash commands
----------------------------------------------------------------------

SLASH_WHATDROPPED1, SLASH_WHATDROPPED2 = "/whatdropped", "/wd"
SlashCmdList.WHATDROPPED = function(text)
    local command = strtrim(text or ""):lower()
    if command == "" then
        UI:Toggle()
    elseif command == "test" then
        WD:ToggleTest()
    elseif command == "new" then
        StaticPopup_Show("WHATDROPPED_NEW_LIST")
    elseif command == "post" then
        WD:PostToChat()
    elseif command == "scan" then
        if not WD:IsMasterLooter() then return WD:Print("Only the master looter can scan their bags.") end
        WD:Print(("Added %d tradeable items from your bags."):format(Tracker:Scan(true) or 0))
    elseif command == "reset" then
        WhatDroppedDB.point, WhatDroppedDB.minimized = nil, false
        WhatDroppedDB.width, WhatDroppedDB.height = WD.defaults.width, WD.defaults.height
        UI.frame:ClearAllPoints()
        UI.frame:SetPoint("RIGHT", UIParent, "RIGHT", -40, 0)
        UI.frame:SetSize(WhatDroppedDB.width, WhatDroppedDB.height)
        UI:SetShown(true)
    else
        WD:Print("/wd: show or hide the window")
        WD:Print("/wd test: try it with made-up loot")
        WD:Print("/wd scan: master looter: add tradeable items already in your bags")
        WD:Print("/wd post: post the list to group chat")
        WD:Print("/wd new: start a new list")
        WD:Print("/wd reset: move the window back to its default place")
    end
end
