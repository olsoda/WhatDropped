local _, WD = ...
local Session = WD.Session

--[[
Messages, all sent to the whole group and prefixed with the protocol version:

  1;I;sid;entry;entry...   the sender's items, new or changed
  1;D;sid;count;sum        digest of the sender's full list
  1;R;owner                please resend everything ("*" asks everyone for
                           their digest and interest)
  1;W;class;key;key...     every item the sender is interested in

The master looter sends items as they change and a digest afterwards and every
minute. Anyone whose copy doesn't match asks for a resend. That one rule covers
late joiners, reloads, disconnects and lost messages.

Interest is small enough to always send whole. Anyone who has shared some
repeats it now and then, even when it is empty again, so a lost message heals.

The client refuses addon messages during boss fights. Changes are kept as a set
of dirty items, not a queue of messages, so waiting costs nothing.
]]

local Comm = { dirty = {}, tokens = 5, checks = {} }
WD.Comm = Comm

local PROTOCOL = "1"
local MAX_BYTES = 250
local BURST = 5
local MAX_ITEMS = 2000
local RESEND_EVERY = 15
local INTEREST_EVERY = 120

----------------------------------------------------------------------
-- Encoding
----------------------------------------------------------------------

local function clean(text)
    return text and (text:gsub("[;,%c|]", " ")) or ""
end

function Comm.EncodeEntry(e)
    return table.concat({
        e.uid, e.status, e.count, e.time or "", e.expires or "", clean(e.to), clean(e.boss):sub(1, 40), e.item,
    }, ",")
end

function Comm.DecodeEntry(text)
    local uid, status, count, time, expires, to, boss, item =
        text:match("^(%d+),([agx]),(%d+),(%d*),(%d*),([^,]*),([^,]*),(%d[%-%d:]*)$")
    if not uid then return nil end
    return {
        uid = tonumber(uid), status = status, count = tonumber(count),
        time = tonumber(time), expires = tonumber(expires),
        to = to ~= "" and to or nil, boss = boss ~= "" and boss or nil, item = item,
    }
end

----------------------------------------------------------------------
-- Sending
----------------------------------------------------------------------

local function channel()
    if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
    if IsInRaid() then return "RAID" end
    if IsInGroup() then return "PARTY" end
end

local function send(text)
    local target = channel()
    if not target or C_ChatInfo.InChatMessagingLockdown() then return false end
    local result = C_ChatInfo.SendAddonMessage(WD.PREFIX, PROTOCOL .. ";" .. text, target)
    return result == Enum.SendAddonMessageResult.Success or result == true
end

local function mine()
    return WD.session and Session.FindOwner(WD.session, WD:Me())
end

function Comm:Start()
    if self.ticker then return end
    self.ticker = C_Timer.NewTicker(1, function() self:Flush() end)
end

function Comm:MarkDirty(uid)
    self.dirty[uid] = true
    self.sendDigest = true
    self:Start()
end

function Comm:MarkAllDirty()
    local owner = mine()
    if not owner then return end
    for uid in pairs(owner.items) do self:MarkDirty(uid) end
    self.sendDigest = true
    self:Start()
end

function Comm:SendDigest()
    if not mine() then return end
    self.sendDigest = true
    self:Start()
end

function Comm:Request(who)
    self.request = who
    self:Start()
end

function Comm:SendInterest()
    WD.session.shared = true
    self.interest = true
    self:Start()
end

-- Everyone answers the same request, so spread the answers out.
function Comm:SendInterestSoon()
    if not WD.session.shared or self.interestPending then return end
    self.interestPending = true
    C_Timer.After(2 + math.random() * 8, function()
        self.interestPending = nil
        self:SendInterest()
    end)
end

function Comm:RepeatInterest()
    if GetTime() - (self.interestAt or 0) >= INTEREST_EVERY then self:SendInterestSoon() end
end

local function interestText(s)
    local keys = {}
    for key in pairs(s.interest) do keys[#keys + 1] = key end
    table.sort(keys)
    local _, class = UnitClass("player")
    return "W;" .. class .. (#keys > 0 and ";" .. table.concat(keys, ";") or "")
end

function Comm.InterestFits(s)
    return #interestText(s) <= MAX_BYTES
end

-- One second's worth of sending. The game allows roughly one addon message a
-- second per prefix after a short burst.
function Comm:Flush()
    self.tokens = math.min(BURST, self.tokens + 1)
    if not IsInGroup() then
        self.dirty, self.sendDigest, self.request, self.interest = {}, nil, nil, nil
    end
    local owner = mine()
    if not owner then self.dirty, self.sendDigest = {}, nil end

    while self.tokens > 0 do
        local ok
        if self.request then
            ok = send("R;" .. self.request)
            if ok then self.request = nil end
        elseif self.interest then
            ok = send(interestText(WD.session))
            if ok then self.interest, self.interestAt = nil, GetTime() end
        elseif next(self.dirty) then
            local uids = {}
            for uid in pairs(self.dirty) do uids[#uids + 1] = uid end
            table.sort(uids)
            local text, sent = "I;" .. owner.sid, {}
            for _, uid in ipairs(uids) do
                local entry = owner.items[uid]
                local part = entry and Comm.EncodeEntry(entry)
                if part and #text + #part + 1 > MAX_BYTES then break end
                if part then text = text .. ";" .. part end
                sent[#sent + 1] = uid
            end
            if #sent == 0 then sent[1] = uids[1] end -- cannot fit; never block the rest
            ok = send(text)
            if ok then
                for _, uid in ipairs(sent) do self.dirty[uid] = nil end
            end
        elseif self.sendDigest then
            local n, sum = Session.Digest(owner)
            ok = send(("D;%d;%d;%d"):format(owner.sid, n, sum))
            if ok then self.sendDigest = nil end
        else
            self.ticker:Cancel()
            self.ticker = nil
            return
        end
        if not ok then return end
        self.tokens = self.tokens - 1
    end
end

----------------------------------------------------------------------
-- Receiving
----------------------------------------------------------------------

-- Loot lists are accepted from the master looter, from someone who already
-- shared one this session, and from the raid leader or assistants (a previous
-- master looter is usually one of those).
local function mayShare(sender)
    if WD.SameName(sender, WD:MasterLooter()) or Session.FindOwner(WD.session, sender) then return true end
    return UnitIsGroupLeader(sender) or UnitIsGroupAssistant(sender) or false
end

-- Returns the sender's record for this sid, or nil if the message is outdated.
local function ownerFor(sender, sid)
    local owner = Session.FindOwner(WD.session, sender)
    if owner and sid < owner.sid then return nil end
    if owner and sid > owner.sid then
        -- They started a new list, so everything we have is from the last one.
        WD:ResetSession()
        owner = nil
    end
    if not owner then owner = Session.OwnerFor(WD.session, sender, sid) end
    return owner
end

function Comm:CheckDigest(sender)
    local owner = Session.FindOwner(WD.session, sender)
    if not owner or not owner.digest then return end
    local n, sum = Session.Digest(owner)
    if n ~= owner.digest[1] or sum ~= owner.digest[2] then self:Request(sender) end
end

function Comm:Receive(prefix, text, _, rawSender)
    if prefix ~= WD.PREFIX or not WD.session then return end
    if not WD.Readable(text) then return end
    local sender = WD.CleanName(rawSender)
    if not sender or WD.SameName(sender, WD:Me()) then return end

    local parts = { strsplit(";", text) }
    if parts[1] ~= PROTOCOL then
        if not self.warned and (tonumber(parts[1]) or 0) > tonumber(PROTOCOL) then
            self.warned = true
            WD:Print("Someone in your group has a newer What Dropped. Update to keep your list in sync.")
        end
        return
    end

    local kind = parts[2]
    if kind == "R" then
        if parts[3] == "*" then
            self:SendDigest()
            self:SendInterestSoon()
        elseif WD.SameName(parts[3], WD:Me()) then
            -- Many raiders may ask at once; one resend answers them all.
            local wait = (self.lastResend or -RESEND_EVERY) + RESEND_EVERY - GetTime()
            if not self.resendPending then
                self.resendPending = true
                C_Timer.After(math.max(1, wait), function()
                    self.resendPending = nil
                    self.lastResend = GetTime()
                    self:MarkAllDirty()
                end)
            end
        end
        return
    end

    if kind == "W" then
        local class = parts[3]
        if not class or not RAID_CLASS_COLORS[class] then return end
        local keys = {}
        for i = 4, #parts do
            if parts[i]:find("^%d+:?%-?%d*$") then keys[parts[i]] = true end
        end
        WD.session.others[sender] = { class = class, keys = keys }
        WD:Changed()
        return
    end

    local sid = tonumber(parts[3])
    if not sid or not mayShare(sender) then return end

    if kind == "I" then
        local owner = ownerFor(sender, sid)
        if not owner then return end
        for i = 4, #parts do
            local entry = Comm.DecodeEntry(parts[i])
            if entry and entry.uid <= MAX_ITEMS then owner.items[entry.uid] = entry end
        end
        WD.session.lastActivity = GetServerTime()
        WD:Changed()
    elseif kind == "D" then
        local owner = ownerFor(sender, sid)
        if not owner then return end
        owner.digest = { tonumber(parts[4]), tonumber(parts[5]) }
        -- Spread the requests out, then look again: someone else's request may
        -- already have fixed our copy.
        if not self.checks[sender] then
            self.checks[sender] = true
            C_Timer.After(1 + math.random() * 4, function()
                self.checks[sender] = nil
                self:CheckDigest(sender)
            end)
        end
        WD:Changed()
    end
end
