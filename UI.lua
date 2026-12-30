local _, WD = ...
local Session = WD.Session

local UI = { rows = {}, collapsed = {} }
WD.UI = UI

local ART = "Interface\\AddOns\\WhatDropped\\Art\\"
local HEADER, FOOTER, ROW, SECTION = 28, 22, 26, 24
local SHADOW, SLICE = 8, 22        -- frame texture: shadow outside the window, corner size
local BAR = 6                      -- scrollbar width
local MIN_WIDTH, MIN_HEIGHT = 210, 160
local TIMER_FROM = 30 * 60         -- only mention the trade timer when it starts to matter

local GOLD = { 0.89, 0.72, 0.42 }
local BRONZE = { 0.55, 0.40, 0.21 }
local PARCHMENT = { 0.62, 0.55, 0.45 }
local EMBER = { 1, 0.45, 0.32 }

local SORTS = { { "use", "What I can use" }, { "boss", "Boss" }, { "time", "Newest first" } }

local function setting(key, value)
    if value ~= nil then WhatDroppedDB[key] = value end
    return WhatDroppedDB[key]
end

local function duration(seconds)
    if seconds <= 0 then return "expired" end
    if seconds < 3600 then return math.ceil(seconds / 60) .. "m" end
    return ("%dh %02dm"):format(math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

local function clock(time)
    return time > 0 and date("%H:%M", time) or ""
end

local function classColored(who)
    local name = RAID_CLASS_COLORS[who.class]:WrapTextInColorCode(who.name)
    return who.gone and name .. " |cff808080(left)|r" or name
end

----------------------------------------------------------------------
-- Drawing helpers
----------------------------------------------------------------------

local function text(parent, size, color, justify)
    local t = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    local font = t:GetFont()
    t:SetFont(font, size, "")
    t:SetTextColor(unpack(color))
    t:SetJustifyH(justify or "LEFT")
    t:SetWordWrap(false)
    return t
end

-- A bar of one color fading between two opacities.
local function fade(parent, layer, orientation, color, from, to)
    local t = parent:CreateTexture(nil, layer)
    t:SetColorTexture(1, 1, 1, 1)
    local r, g, b = unpack(color)
    t:SetGradient(orientation, CreateColor(r, g, b, from), CreateColor(r, g, b, to))
    return t
end

local function iconButton(parent, art, tip, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(20, 20)
    b.art = b:CreateTexture(nil, "ARTWORK")
    b.art:SetSize(14, 14)
    b.art:SetPoint("CENTER")
    b.art:SetTexture(ART .. art)
    b.art:SetVertexColor(unpack(BRONZE))
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function()
        b.art:SetVertexColor(unpack(GOLD))
        GameTooltip:SetOwner(b, "ANCHOR_TOP")
        GameTooltip:SetText(type(tip) == "function" and tip() or tip)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
        b.art:SetVertexColor(unpack(BRONZE))
        GameTooltip:Hide()
    end)
    return b
end

----------------------------------------------------------------------
-- Item tooltip and menu
----------------------------------------------------------------------

local function showTooltip(button)
    local row = button.row
    if not row then return end
    local onRight = (UI.frame:GetCenter() or 0) > UIParent:GetWidth() / 2
    GameTooltip:SetOwner(button, onRight and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink(row.info.link)
    GameTooltip:AddLine(" ")
    local function detail(label, value)
        GameTooltip:AddDoubleLine(label, value, PARCHMENT[1], PARCHMENT[2], PARCHMENT[3], 1, 1, 1)
    end
    local bosses = {}
    for boss in pairs(row.bosses) do bosses[#bosses + 1] = boss end
    table.sort(bosses)
    if #bosses > 0 then detail("Dropped by", table.concat(bosses, ", ")) end
    if row.time > 0 then detail("Dropped at", clock(row.time)) end
    if row.given then
        detail("Went to", row.to or "unknown")
    else
        if row.holder then detail("Held by", row.holder) end
        if row.expires then detail("Tradeable for", duration(row.expires - GetServerTime())) end
    end
    if row.interested then GameTooltip:AddLine("You're interested in this", unpack(GOLD)) end
    for _, who in ipairs(row.others) do
        GameTooltip:AddLine(classColored(who) .. (row.interested and " is also interested in this" or " is interested in this"), 1, 1, 1)
    end
    GameTooltip:AddLine("Right-click for options", unpack(GOLD))
    GameTooltip:Show()
    if TooltipUtil.ShouldDoItemComparison(GameTooltip) then
        GameTooltip_ShowCompareItem(GameTooltip)
    else
        GameTooltip_HideShoppingTooltips(GameTooltip)
    end
end

local function rowMenu(button)
    local row = button.row
    local s = WD:ViewSession()
    MenuUtil.CreateContextMenu(button, function(_, menu)
        menu:CreateTitle(row.info.name)
        if not row.given then
            menu:CreateButton(row.interested and "Stop sharing that I'm interested" or "Share that I'm interested",
                function() WD:ToggleInterest(row.key) end)
            menu:CreateButton(row.want and "Remove from my list" or "Add to my list (private)",
                function() WD:ToggleWant(row.key) end)
        end
        if row.rank then
            local ranked = UI.view.ranked
            local function move(label, other)
                if other then
                    menu:CreateButton(label, function()
                        Session.SwapWant(s, row.key, other)
                        UI:Refresh()
                    end)
                end
            end
            move("Move up", ranked[row.rank - 1])
            move("Move down", ranked[row.rank + 1])
        end
        menu:CreateButton("Hide this item", function()
            s.hidden[row.key] = true
            UI:Refresh()
        end)
        local mine = {}
        for _, drop in ipairs(row.drops) do
            if drop.owner and drop.owner == WD:Me() then mine[#mine + 1] = drop.uid end
        end
        if #mine > 0 then
            menu:CreateButton("Not raid loot, remove for everyone", function()
                for _, uid in ipairs(mine) do WD.Tracker:Remove(uid) end
            end)
        end
    end)
end

-- Left-click only does the usual item things (shift to link, ctrl to try on),
-- so a stray click can't change your list.
local function onRowClick(button, mouse)
    if button.section then
        UI.collapsed[button.section] = not UI.collapsed[button.section]
        UI:Refresh()
    elseif mouse == "RightButton" then
        rowMenu(button)
    elseif IsModifiedClick() then
        HandleModifiedItemClick(button.row.info.link)
    end
end

----------------------------------------------------------------------
-- Rows. One kind of button draws both items and section titles.
----------------------------------------------------------------------

local function createRow(parent)
    local b = CreateFrame("Button", nil, parent)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", onRowClick)
    b:SetScript("OnEnter", showTooltip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local hover = fade(b, "HIGHLIGHT", "HORIZONTAL", GOLD, 0.16, 0)
    hover:SetAllPoints()

    -- Item
    b.item = CreateFrame("Frame", nil, b)
    b.item:SetAllPoints()
    b.border = b.item:CreateTexture(nil, "BACKGROUND")
    b.border:SetSize(22, 22)
    b.border:SetPoint("LEFT", 7, 0)
    b.icon = b.item:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(20, 20)
    b.icon:SetPoint("CENTER", b.border)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.badge = b.item:CreateTexture(nil, "OVERLAY", nil, 1)
    b.badge:SetSize(15, 15)
    b.badge:SetPoint("CENTER", b.border, "TOPLEFT", 2, -3)
    b.badge:SetTexture(ART .. "badge")
    b.rank = text(b.item, 9, GOLD, "CENTER")
    b.rank:SetDrawLayer("OVERLAY", 2)
    b.rank:SetPoint("CENTER", b.badge, 0.5, 0)
    b.right = text(b.item, 10, PARCHMENT, "RIGHT")
    b.right:SetPoint("RIGHT", -5, 0)
    b.name = text(b.item, 12, { 1, 1, 1 })
    b.name:SetPoint("LEFT", b.border, "RIGHT", 7, 0)
    -- How many people are interested; gold when you are one of them.
    b.crowd = text(b.item, 10, PARCHMENT, "RIGHT")
    b.crowd:SetPoint("RIGHT", b.right, "LEFT", -8, 0)
    b.people = b.item:CreateTexture(nil, "ARTWORK")
    b.people:SetSize(12, 12)
    b.people:SetPoint("RIGHT", b.crowd, "LEFT", -1, 0)
    b.people:SetTexture(ART .. "person")

    -- Section title
    b.head = CreateFrame("Frame", nil, b)
    b.head:SetAllPoints()
    b.chevron = b.head:CreateTexture(nil, "ARTWORK")
    b.chevron:SetSize(11, 11)
    b.chevron:SetPoint("LEFT", 3, -2)
    b.chevron:SetVertexColor(unpack(BRONZE))
    b.title = text(b.head, 11, GOLD)
    b.title:SetPoint("LEFT", b.chevron, "RIGHT", 4, 0)
    b.when = text(b.head, 10, PARCHMENT, "RIGHT")
    b.when:SetPoint("RIGHT", -5, -2)
    local rule = fade(b.head, "ARTWORK", "HORIZONTAL", BRONZE, 0.7, 0)
    rule:SetHeight(1)
    rule:SetPoint("BOTTOMLEFT", 3, 1)
    rule:SetPoint("BOTTOMRIGHT", -3, 1)
    return b
end

local function setRow(b, row)
    b.row, b.section = row, nil
    b.head:Hide()
    b.item:Show()
    local color = ITEM_QUALITY_COLORS[row.info.quality]
    b.border:SetColorTexture(color.r * 0.8, color.g * 0.8, color.b * 0.8)
    b.icon:SetTexture(row.info.icon)
    b.icon:SetDesaturated(row.given)
    b.badge:SetShown(row.rank ~= nil)
    b.rank:SetText(row.rank or "")
    b.name:SetText(row.info.name .. (row.count > 1 and " |cffe3b86bx" .. row.count .. "|r" or ""))
    b.name:SetTextColor(color.r, color.g, color.b)

    local crowd = row.given and 0 or row.present + (row.interested and 1 or 0)
    b.people:SetShown(crowd > 0)
    b.crowd:SetText(crowd > 0 and crowd or "")
    b.name:SetPoint("RIGHT", crowd > 0 and b.people or b.right, "LEFT", -8, 0)
    local tint = row.interested and GOLD or PARCHMENT
    b.people:SetVertexColor(unpack(tint))
    b.crowd:SetTextColor(unpack(tint))

    -- Outside the default sort nothing else says you can't use it, so dim it.
    local dim = setting("sort") ~= "use" and not row.info.usable and not row.want
    b.item:SetAlpha(row.given and 0.45 or dim and 0.7 or 1)

    local left = row.expires and row.expires - GetServerTime()
    local urgent = not row.given and left and left < TIMER_FROM
    b.right:SetTextColor(unpack(urgent and EMBER or PARCHMENT))
    if row.given then
        b.right:SetText(row.to and row.to:match("^%S+") or "")
    elseif urgent then
        b.right:SetText(duration(left))
    elseif setting("sort") == "time" then
        b.right:SetText(clock(row.time))
    else
        b.right:SetText(row.info.slot)
    end
end

local function setSection(b, section)
    b.row, b.section = nil, section.key
    b.item:Hide()
    b.head:Show()
    b.chevron:SetTexture(ART .. (UI.collapsed[section.key] and "chevron-right" or "chevron"))
    b.title:SetText(("%s  |cff9e8c73%d|r"):format(section.label, #section.rows))
    b.when:SetText(section.key:find("^boss:") and clock(section.time) or "")
end

----------------------------------------------------------------------
-- Window
----------------------------------------------------------------------

local function sortMenu(button)
    MenuUtil.CreateContextMenu(button, function(_, menu)
        menu:CreateTitle("Sort by")
        for _, sort in ipairs(SORTS) do
            menu:CreateRadio(sort[2], function() return setting("sort") == sort[1] end, function()
                setting("sort", sort[1])
                UI:ScrollTo(0)
                UI:Refresh()
            end)
        end
    end)
end

local function optionsMenu(button)
    MenuUtil.CreateContextMenu(button, function(_, menu)
        menu:CreateTitle("Show items of at least")
        for _, quality in ipairs({ WD.UNCOMMON, WD.RARE, WD.EPIC }) do
            menu:CreateRadio(ITEM_QUALITY_COLORS[quality].hex .. _G["ITEM_QUALITY" .. quality .. "_DESC"] .. "|r",
                function() return setting("minQuality") == quality end,
                function()
                    setting("minQuality", quality)
                    UI:Refresh()
                end)
        end
        menu:CreateDivider()
        menu:CreateCheckbox("Show given out items", function() return setting("showGiven") end, function()
            setting("showGiven", not setting("showGiven"))
            UI:Refresh()
        end)
        menu:CreateCheckbox("Lock window", function() return setting("locked") end, function()
            setting("locked", not setting("locked"))
            UI:Refresh()
        end)
        menu:CreateButton("Unhide all items", function()
            wipe(WD:ViewSession().hidden)
            UI:Refresh()
        end)
        menu:CreateDivider()
        menu:CreateButton("Post list to group chat", function() WD:PostToChat() end)
        menu:CreateButton("Start a new list", function() StaticPopup_Show("WHATDROPPED_NEW_LIST") end)
    end)
end

local function createHeader(f, savePlace)
    local head = CreateFrame("Frame", nil, f)
    head:SetPoint("TOPLEFT", 4, -4)
    head:SetPoint("TOPRIGHT", -4, -4)
    head:SetHeight(HEADER - 4)
    head:EnableMouse(true)
    head:RegisterForDrag("LeftButton")
    head:SetScript("OnDragStart", function()
        if setting("locked") then return end
        UI.dragging = true
        f:StartMoving()
    end)
    head:SetScript("OnDragStop", savePlace)
    fade(head, "BACKGROUND", "VERTICAL", BRONZE, 0.06, 0.32):SetAllPoints()

    f.title = text(head, 12, GOLD)
    f.title:SetPoint("LEFT", 7, 0)

    local close = iconButton(head, "close", "Close (/wd to reopen)", function() UI:SetShown(false) end)
    close:SetPoint("RIGHT", -2, 0)
    f.minimize = iconButton(head, "minimize",
        function() return setting("minimized") and "Expand" or "Minimize" end,
        function()
            setting("minimized", not setting("minimized"))
            UI:Refresh()
        end)
    f.minimize:SetPoint("RIGHT", close, "LEFT")
    local options = iconButton(head, "gear", "Options", optionsMenu)
    options:SetPoint("RIGHT", f.minimize, "LEFT")
    f.title:SetPoint("RIGHT", options, "LEFT", -4, 0)
end

local function createFooter(f, savePlace)
    local foot = CreateFrame("Frame", nil, f)
    f.foot = foot
    foot:SetPoint("BOTTOMLEFT", 4, 4)
    foot:SetPoint("BOTTOMRIGHT", -4, 4)
    foot:SetHeight(FOOTER - 4)
    local rule = foot:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(BRONZE[1], BRONZE[2], BRONZE[3], 0.35)
    rule:SetHeight(1)
    rule:SetPoint("TOPLEFT")
    rule:SetPoint("TOPRIGHT")

    local sort = CreateFrame("Button", nil, foot)
    sort:SetPoint("TOPLEFT", 0, -1)
    sort:SetPoint("BOTTOMRIGHT", -20, 0)
    f.sort = text(sort, 10, PARCHMENT)
    f.sort:SetPoint("LEFT", 7, 0)
    local arrow = sort:CreateTexture(nil, "ARTWORK")
    arrow:SetSize(10, 10)
    arrow:SetPoint("LEFT", f.sort, "RIGHT", 3, -1)
    arrow:SetTexture(ART .. "chevron")
    arrow:SetVertexColor(unpack(BRONZE))
    sort:SetScript("OnClick", sortMenu)
    sort:SetScript("OnEnter", function() f.sort:SetTextColor(unpack(GOLD)) end)
    sort:SetScript("OnLeave", function() f.sort:SetTextColor(unpack(PARCHMENT)) end)

    f.grip = CreateFrame("Button", nil, foot)
    f.grip:SetSize(16, 16)
    f.grip:SetPoint("BOTTOMRIGHT")
    local art = f.grip:CreateTexture(nil, "ARTWORK")
    art:SetAllPoints()
    art:SetTexture(ART .. "grip")
    art:SetVertexColor(unpack(BRONZE))
    f.grip:SetScript("OnEnter", function() art:SetVertexColor(unpack(GOLD)) end)
    f.grip:SetScript("OnLeave", function() art:SetVertexColor(unpack(BRONZE)) end)
    f.grip:SetScript("OnMouseDown", function()
        UI.dragging = true
        f:StartSizing("BOTTOMRIGHT")
    end)
    f.grip:SetScript("OnMouseUp", savePlace)
end

local function createList(f)
    local scroll = CreateFrame("ScrollFrame", nil, f)
    f.scroll = scroll
    scroll:SetPoint("TOPLEFT", 6, -HEADER - 1)
    scroll:SetPoint("BOTTOMRIGHT", -6 - BAR - 2, FOOTER + 1)
    scroll:EnableMouseWheel(true)
    f.content = CreateFrame("Frame", nil, scroll)
    f.content:SetSize(1, 1)
    scroll:SetScrollChild(f.content)

    local bar = CreateFrame("Slider", nil, f)
    f.bar = bar
    bar:SetOrientation("VERTICAL")
    bar:SetWidth(BAR)
    bar:SetPoint("TOPRIGHT", -6, -HEADER - 4)
    bar:SetPoint("BOTTOMRIGHT", -6, FOOTER + 4)
    bar:SetHitRectInsets(-4, -4, 0, 0)
    bar:SetMinMaxValues(0, 0)
    bar:SetValue(0)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(0, 0, 0, 0.45)
    local thumb = bar:CreateTexture(nil, "ARTWORK")
    f.thumb = thumb
    thumb:SetColorTexture(BRONZE[1], BRONZE[2], BRONZE[3], 0.9)
    thumb:SetSize(BAR, 30)
    bar:SetThumbTexture(thumb)
    bar:SetScript("OnEnter", function() thumb:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.9) end)
    bar:SetScript("OnLeave", function() thumb:SetColorTexture(BRONZE[1], BRONZE[2], BRONZE[3], 0.9) end)
    bar:SetScript("OnValueChanged", function(_, value)
        scroll:SetVerticalScroll(value)
        UI:UpdateMore()
    end)

    -- Shade over the last row while there is more below.
    f.more = CreateFrame("Frame", nil, f)
    f.more:SetFrameLevel(scroll:GetFrameLevel() + 20)
    f.more:SetPoint("BOTTOMLEFT", scroll)
    f.more:SetPoint("BOTTOMRIGHT", scroll)
    f.more:SetHeight(26)
    fade(f.more, "OVERLAY", "VERTICAL", { 0.05, 0.04, 0.03 }, 0.95, 0):SetAllPoints()

    scroll:SetScript("OnMouseWheel", function(_, delta) UI:ScrollTo(bar:GetValue() - delta * ROW * 3) end)
    scroll:SetScript("OnSizeChanged", function(_, width)
        f.content:SetWidth(width)
        UI:UpdateScroll()
    end)
end

function UI:Create()
    local f = CreateFrame("Frame", "WhatDroppedFrame", UIParent)
    self.frame = f
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:SetResizable(true)
    f:SetSize(setting("width"), setting("height"))
    local p = setting("point")
    if p then f:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else f:SetPoint("RIGHT", UIParent, "RIGHT", -40, 0) end
    f:EnableMouse(true)

    local art = f:CreateTexture(nil, "BACKGROUND")
    art:SetPoint("TOPLEFT", -SHADOW, SHADOW)
    art:SetPoint("BOTTOMRIGHT", SHADOW, -SHADOW)
    art:SetTexture(ART .. "frame")
    art:SetTextureSliceMargins(SLICE, SLICE, SLICE, SLICE)
    art:SetTextureSliceMode(Enum.UITextureSliceMode.Stretched)

    local function savePlace()
        f:StopMovingOrSizing()
        self.dragging = false
        local point, _, relative, x, y = f:GetPoint(1)
        setting("point", { point, relative, x, y })
        if not setting("minimized") then
            setting("width", f:GetWidth())
            setting("height", f:GetHeight())
        end
        self:Refresh()
    end
    createList(f)
    createHeader(f, savePlace)
    createFooter(f, savePlace)

    f.empty = text(f, 11, PARCHMENT, "CENTER")
    f.empty:SetPoint("CENTER", 0, 0)
    f.empty:SetText("Nothing has dropped yet")

    StaticPopupDialogs.WHATDROPPED_NEW_LIST = {
        text = "Start a new What Dropped list?\n\nThis clears your list. If your items are shared with the raid, it clears them for everyone.",
        button1 = YES, button2 = NO, timeout = 0, whileDead = true, hideOnEscape = true,
        OnAccept = function() WD:NewList() end,
    }
    f:Hide()
end

function UI:ScrollTo(offset)
    local _, range = self.frame.bar:GetMinMaxValues()
    self.frame.bar:SetValue(math.min(math.max(0, offset), range))
end

function UI:UpdateMore()
    local f = self.frame
    local _, range = f.bar:GetMinMaxValues()
    f.more:SetShown(f.scroll:IsShown() and f.bar:GetValue() < range - 1)
end

-- Fits the scrollbar to the content, keeping the current position if it can.
function UI:UpdateScroll()
    local f = self.frame
    local visible, total = f.scroll:GetHeight(), f.content:GetHeight()
    local range = math.max(0, total - visible)
    local offset = math.min(f.bar:GetValue(), range)
    f.bar:SetMinMaxValues(0, range)
    f.bar:SetValue(offset)
    f.bar:SetShown(range > 0 and f.scroll:IsShown())
    if range > 0 then f.thumb:SetHeight(math.max(24, f.bar:GetHeight() * visible / total)) end
    self:UpdateMore()
end

-- Keeps the title bar where it is when the height changes.
function UI:SetHeightFromTop(height)
    local f = self.frame
    local left, top = f:GetLeft(), f:GetTop()
    if left and top and math.abs(f:GetHeight() - height) > 0.5 then
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        setting("point", { "TOPLEFT", "BOTTOMLEFT", left, top })
    end
    f:SetHeight(height)
end

function UI:Refresh()
    local f = self.frame
    if not f or not WD.session then return end
    local s = WD:ViewSession()
    local view = Session.View(s, WhatDroppedDB, function(item) return WD:ItemInfo(item) end)
    self.view = view
    local inGroup = WD:GroupCheck()
    for _, section in ipairs(view) do
        for _, row in ipairs(section.rows) do
            row.interested = s.interest[row.key]
            row.others, row.present = Session.Interested(s, row.key, inGroup)
        end
    end
    local empty = #view == 0

    -- Closed stays closed; otherwise appear once there is something to show.
    f:SetShown(setting("shown") and (self.forced or not empty))
    if not f:IsShown() then return end

    f.title:SetText("What Dropped  |cff9e8c73" .. view.available .. "|r" .. (WD.test and "  |cffff7352test|r" or ""))
    for _, sort in ipairs(SORTS) do
        if sort[1] == setting("sort") then f.sort:SetText("Sort: " .. sort[2]) end
    end
    local minimized = setting("minimized")
    f:SetResizeBounds(MIN_WIDTH, minimized and HEADER + 2 or MIN_HEIGHT, 520, 1000)
    if not self.dragging then self:SetHeightFromTop(minimized and HEADER + 2 or setting("height")) end
    f.minimize.art:SetTexture(ART .. (minimized and "expand" or "minimize"))
    f.scroll:SetShown(not minimized)
    f.foot:SetShown(not minimized)
    f.grip:SetShown(not setting("locked"))
    f.empty:SetShown(empty and not minimized)

    local used, y = 0, 0
    local function nextRow(height)
        used = used + 1
        local b = self.rows[used] or createRow(f.content)
        self.rows[used] = b
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 0, -y)
        b:SetPoint("TOPRIGHT", 0, -y)
        b:SetHeight(height)
        b:Show()
        y = y + height
        return b
    end
    for _, section in ipairs(view) do
        setSection(nextRow(SECTION), section)
        if not self.collapsed[section.key] then
            for _, row in ipairs(section.rows) do setRow(nextRow(ROW), row) end
        end
    end
    for i = used + 1, #self.rows do
        self.rows[i].row = nil
        self.rows[i]:Hide()
    end
    f.content:SetHeight(math.max(1, y + 4))
    self:UpdateScroll()
    self:RefreshTooltip()
end

-- The row under the mouse may now show another item, or shift was pressed.
function UI:RefreshTooltip()
    local owner = GameTooltip:IsShown() and GameTooltip:GetOwner()
    for _, b in ipairs(self.rows) do
        if b == owner then
            if b.row and b:IsShown() then showTooltip(b) else GameTooltip:Hide() end
            return
        end
    end
end

function UI:SetShown(shown)
    setting("shown", shown)
    self.forced = shown
    self:Refresh()
end

function UI:Toggle()
    self:SetShown(not self.frame:IsShown())
end

function WhatDropped_OnAddonCompartmentClick()
    UI:Toggle()
end
