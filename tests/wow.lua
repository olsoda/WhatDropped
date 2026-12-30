-- A small fake of the WoW client: enough to load What Dropped several times and let
-- the copies talk to each other. Each client gets its own globals.
local World = { now = 1000000, clients = {}, timers = {}, locked = false, sent = 0, drop = nil }
World.__index = World

function World.New()
    return setmetatable({ now = 1000000, clients = {}, timers = {}, sent = 0 }, World)
end

local ITEMS = { -- id = name, quality, equipLoc, classID, subClassID, class line
    [100] = { "Plate Helm", 4, "INVTYPE_HEAD", 4, 4 },
    [101] = { "Cloth Hood", 4, "INVTYPE_HEAD", 4, 1 },
    [102] = { "Ring", 4, "INVTYPE_FINGER", 4, 0 },
    [103] = { "Blue Staff", 3, "INVTYPE_2HWEAPON", 2, 10 },
    [104] = { "Green Belt", 2, "INVTYPE_WAIST", 4, 1 },
    [105] = { "Priest Token", 4, "", 15, 0, "Classes: Priest, Mage" },
    [107] = { "Hearthstone", 1, "", 15, 0 },
    [106] = { "Orange Hammer", 5, "INVTYPE_2HWEAPON", 2, 5 },
}
function World.Link(id) return ("|cffa335ee|Hitem:%d::::::::60:::::|h[%s]|h|r"):format(id, ITEMS[id][1]) end

function World:Advance(seconds)
    local target = self.now + seconds
    while true do
        local due
        for t in pairs(self.timers) do
            if t.at <= target and (not due or t.at < due.at or (t.at == due.at and t.id < due.id)) then due = t end
        end
        if not due then break end
        self.now = math.max(self.now, due.at)
        if due.every then due.at = due.at + due.every else self.timers[due] = nil end
        due.fn()
    end
    self.now = target
end

local ids = 0
function World:Timer(delay, fn, every)
    ids = ids + 1
    local t = { at = self.now + delay, fn = fn, every = every, id = ids }
    t.Cancel = function() self.timers[t] = nil end
    self.timers[t] = true
    return t
end

local function widget()
    local w = { shown = true, w = 200, h = 100, scripts = {} }
    return setmetatable(w, { __index = function(_, k)
        if k == "IsShown" then return function() return w.shown end end
        if k == "Show" then return function() w.shown = true end end
        if k == "Hide" then return function() w.shown = false end end
        if k == "SetShown" then return function(_, v) w.shown = not not v end end
        if k == "SetScript" then return function(_, n, f) w.scripts[n] = f end end
        if k == "SetText" then return function(_, v) w.text = tostring(v) end end
        if k == "GetText" then return function() return w.text end end
        if k == "SetHeight" then return function(_, v) w.h = v end end
        if k == "SetSize" then return function(_, a, b) w.w, w.h = a, b end end
        if k == "GetHeight" then return function() return w.h end end
        if k == "GetWidth" then return function() return w.w end end
        if k == "GetMinMaxValues" then return function() return 0, 0 end end
        if k == "GetValue" or k == "GetVerticalScroll" then return function() return 0 end end
        if k == "GetFrameLevel" then return function() return 1 end end
        if k == "GetLeft" or k == "GetTop" or k == "GetCenter" then return function() return 100 end end
        if k == "GetPoint" then return function() return "CENTER", nil, "CENTER", 0, 0 end end
        if k:match("^Create") then return function() return widget() end end
        if k:match("^[A-Z]") then return function() end end
    end })
end

-- opts: first, last, class, lead
function World:Client(opts)
    local world, c = self, { bags = { [60] = { id = 107, guid = opts.first .. "stone", bound = true } }, group = true, opts = opts, loot = {}, chat = {} }
    local env = setmetatable({}, { __index = _G })
    c.env, env._G = env, env
    c.name = opts.first .. " " .. opts.last

    local tipLines = {}
    env.CreateFrame = function(kind, name)
        local w = widget()
        if name then env[name] = w end
        if kind == "GameTooltip" then
            rawset(w, "SetBagItem", function(_, _, slot)
                local item = c.bags[slot]
                tipLines = { "Name" }
                if item.timer then
                    local left = item.timer - world.now
                    if left > 0 and not item.lateTimer then
                        tipLines[2] = ("You may trade this item with players that were also eligible to loot this item for the next %d hour %d min."):format(left / 3600, left % 3600 / 60)
                    end
                    item.lateTimer = nil
                end
            end)
            rawset(w, "SetHyperlink", function(_, link)
                tipLines = { "Name", ITEMS[tonumber(link:match("item:(%d+)"))][6] }
            end)
            rawset(w, "NumLines", function() return #tipLines end)
        end
        if kind == "Frame" and not name then c.lastFrame = w end
        w.RegisterEvent = function(_, e) c.eventFrame = w end
        return w
    end
    for i = 1, 5 do
        env["WhatDroppedScanTooltipTextLeft" .. i] = { GetText = function() return tipLines[i] end }
    end

    env.UIParent, env.GameTooltip = widget(), widget()
    env.GameTooltip.shown = false
    env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, t) c.printed = t end }
    env.StaticPopupDialogs, env.SlashCmdList = {}, {}
    env.StaticPopup_Show = function() end
    env.TooltipUtil = { ShouldDoItemComparison = function() return false end }
    env.GameTooltip_HideShoppingTooltips = function() end
    env.MenuUtil = { CreateContextMenu = function() end }
    env.IsModifiedClick = function() return false end
    env.HandleModifiedItemClick = function() end
    env.ITEM_QUALITY_COLORS = setmetatable({}, { __index = function() return { r = 1, g = 1, b = 1, hex = "|cffffffff" } end })
    env.CreateColor = function() return {} end
    env.YES, env.NO = "Yes", "No"
    env.INVTYPE_HEAD, env.INVTYPE_FINGER, env.INVTYPE_2HWEAPON, env.INVTYPE_WAIST = "Head", "Finger", "Two-Hand", "Waist"
    env.INT_SPELL_DURATION_HOURS, env.INT_SPELL_DURATION_MIN, env.INT_SPELL_DURATION_SEC = "%d |4hour:hrs;", "%d min", "%d sec"
    env.BIND_TRADE_TIME_REMAINING = "You may trade this item with players that were also eligible to loot this item for the next %s."
    env.ITEM_CLASSES_ALLOWED = "Classes: %s"
    env.LOOT_ITEM, env.LOOT_ITEM_MULTIPLE = "%s receives loot: %s.", "%s receives loot: %sx%d."
    env.LOOT_ITEM_SELF, env.LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %s.", "You receive loot: %sx%d."
    env.LE_PARTY_CATEGORY_INSTANCE, env.NUM_BAG_SLOTS = 2, 0
    env.date = os.date
    env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    env.strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
    env.strsplit = function(sep, s)
        local out = {}
        for part in (s .. sep):gmatch("(.-)" .. sep) do out[#out + 1] = part end
        return unpack(out)
    end
    env.GetTime = function() return world.now end
    env.GetServerTime = function() return math.floor(world.now) end
    env.GetRealmName = function() return "Test Realm" end
    env.C_Timer = {
        After = function(d, f) world:Timer(d, f) end,
        NewTicker = function(d, f) return world:Timer(d, f, d) end,
    }

    local function unit(u)
        if u == "player" then return c end
        if u == "npc" then return c.partner end
        local i = tonumber(u:match("^raid(%d+)$"))
        if i then return world.clients[i] end
        for _, o in ipairs(world.clients) do if o.name == u then return o end end
    end
    env.UnitName = function(u) local o = unit(u) if o then return o.opts.first, o.opts.last end end
    env.UnitClass = function() return opts.class:sub(1, 1) .. opts.class:sub(2):lower(), opts.class end
    env.UnitIsGroupLeader = function(u) local o = unit(u) return o and o.opts.lead or false end
    env.GetNumGroupMembers = function() return #world.clients end
    env.RAID_CLASS_COLORS = setmetatable({}, { __index = function(_, k) return k:match("^%u+$") and { WrapTextInColorCode = function(_, t) return t end } or nil end })
    env.UnitIsGroupAssistant = function() return false end
    env.IsInGroup = function(category) return c.group and category == nil end
    env.IsInRaid = function() return c.group end
    env.IsInInstance = function() return true, "raid" end
    env.Enum = { UITextureSliceMode = { Stretched = 0 }, LootMethod = { Masterlooter = 2, Group = 3 }, SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3, AddOnMessageLockdown = 11 } }
    env.C_PartyInfo = { GetLootMethod = function()
        if not world.ml then return 3 end
        for i, o in ipairs(world.clients) do if o == world.ml then return 2, nil, i end end
    end }
    env.C_PlayerInfo = { CanUseItem = function() return false end }
    env.C_ChatInfo = {
        RegisterAddonMessagePrefix = function() end,
        InChatMessagingLockdown = function() return world.locked or false end,
        SendChatMessage = function(t) c.chat[#c.chat + 1] = t end,
        SendAddonMessage = function(prefix, text, channel)
            assert(#text <= 255, "message too long: " .. #text)
            assert(not world.locked, "sent during lockdown")
            world.sent = world.sent + 1
            for _, o in ipairs(world.clients) do
                if o.group and not (world.lose and world.lose(o, text)) then
                    o:Fire("CHAT_MSG_ADDON", prefix, text, channel, c.opts.first .. "-" .. c.opts.last)
                end
            end
            return 0
        end,
    }
    env.C_Item = {
        GetItemInfo = function(s)
            local id = tonumber(s:match("(%d+)")) local i = ITEMS[id]
            return i[1], World.Link(id), i[2]
        end,
        GetItemInfoInstant = function(s)
            local id = tonumber(s:match("(%d+)")) local i = ITEMS[id]
            return id, "", "", i[3], 1, i[4], i[5]
        end,
        GetItemQualityByID = function(id) return ITEMS[id][2] end,
        RequestLoadItemDataByID = function() end,
        DoesItemExist = function() return true end,
        GetItemGUID = function(l) return c.bags[l.slot].guid end,
    }
    env.ItemLocation = { CreateFromBagAndSlot = function(_, _, slot) return { slot = slot } end }
    env.C_Container = {
        GetContainerNumSlots = function() return 60 end,
        GetContainerItemInfo = function(_, slot)
            local i = c.bags[slot]
            return i and { quality = ITEMS[i.id][2], hyperlink = World.Link(i.id), stackCount = i.count or 1, isBound = i.bound }
        end,
    }
    env.GetNumLootItems = function() return #c.loot end
    env.GetLootSlotLink = function(i) return World.Link(c.loot[i]) end
    env.GetLootSlotInfo = function(i) return nil, nil, 1, nil, ITEMS[c.loot[i]][2] end
    env.GetLootSourceInfo = function() return c.corpse end

    function c:Fire(event, ...) if self.eventFrame then self.eventFrame.scripts.OnEvent(nil, event, ...) end end
    function c:Load()
        local WD = {}
        self.WD = WD
        for _, file in ipairs({ "Core", "Session", "Items", "Comm", "Tracker", "UI", "Main" }) do
            local chunk = assert(loadfile(file .. ".lua"))
            setfenv(chunk, env)
            chunk("WhatDropped", WD)
        end
        self:Fire("ADDON_LOADED", "WhatDropped")
        self:Fire("PLAYER_ENTERING_WORLD")
    end
    local serial = 0
    function c:Gain(id, extra)
        serial = serial + 1
        local item = { id = id, guid = c.name .. serial }
        for k, v in pairs(extra or {}) do item[k] = v end
        local slot = 1
        while self.bags[slot] do slot = slot + 1 end
        self.bags[slot] = item
        self:Fire("BAG_UPDATE_DELAYED")
        return slot
    end
    function c:Lose(slot) self.bags[slot] = nil self:Fire("BAG_UPDATE_DELAYED") end
    -- who is interested in an item, as this client shows it
    function c:Interest(key)
        self.WD.UI:Refresh()
        for _, section in ipairs(self.WD.UI.view) do
            for _, r in ipairs(section.rows) do
                if r.key == key then
                    local names = { r.interested and "me" or nil }
                    for _, who in ipairs(r.others) do names[#names + 1] = who.name .. (who.gone and " (left)" or "") end
                    return table.concat(names, ", ")
                end
            end
        end
    end
    -- "section: Name xN" for each row, in order
    function c:Rows()
        self.WD.UI:Refresh()
        local out, view = {}, self.WD.UI.view
        for _, section in ipairs(view) do
            for _, r in ipairs(section.rows) do
                out[#out + 1] = section.key .. ": " .. r.info.name .. (r.count > 1 and " x" .. r.count or "") .. (r.to and " > " .. r.to or "")
            end
        end
        return table.concat(out, " | ")
    end
    self.clients[#self.clients + 1] = c
    return c
end

return World
