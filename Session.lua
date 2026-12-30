local _, WD = ...

--[[
The session is everything the addon knows about tonight's loot.

  owners[name]  loot tracked by a master looter's addon. Only that player's
                addon changes it; everyone else holds a synced copy.
  loot          what this client noticed by itself (loot window, chat). Used
                when the master looter doesn't run the addon.
  want          item keys the player marked, best first. Never sent anywhere.
  interest      item keys the player told the raid about. Always also in want.
  others[name]  what other players told us: { class, keys = { [key] = true } }

Item status: "a" available, "g" given out, "x" removed by its owner.
]]

local Session = {}
WD.Session = Session

function Session.New(now)
    return {
        lastActivity = now, owners = {}, loot = {}, windows = {},
        want = {}, interest = {}, others = {}, hidden = {}, seen = nil,
    }
end

function Session.IsStale(s, now)
    return now - (s.lastActivity or 0) > WD.STALE_AFTER
end

-- "|cff..|Hitem:19019::::|h[..]|h|r" or "item:19019::::" -> "19019"
function Session.ItemString(link)
    if type(link) ~= "string" then return nil end
    local body = link:match("item:([%-%d:]+)")
    return body and (body:gsub(":+$", "")) or nil
end

-- Same item and same random suffix means the same row.
function Session.Key(item)
    local fields, i = {}, 0
    for field in (item .. ":"):gmatch("([^:]*):") do
        i = i + 1
        fields[i] = field
    end
    local suffix = fields[7]
    if suffix and suffix ~= "" and suffix ~= "0" then return fields[1] .. ":" .. suffix end
    return fields[1]
end

function Session.ItemID(item)
    return tonumber(item:match("^%d+"))
end

----------------------------------------------------------------------
-- Synced loot
----------------------------------------------------------------------

function Session.FindOwner(s, name)
    if s.owners[name] then return s.owners[name], name end
    for ownerName, owner in pairs(s.owners) do
        if WD.SameName(ownerName, name) then return owner, ownerName end
    end
end

function Session.OwnerFor(s, name, now)
    local owner = Session.FindOwner(s, name)
    if not owner then
        owner = { sid = now, counter = 0, items = {} }
        s.owners[name] = owner
    end
    return owner
end

function Session.Track(s, name, item, now, fields)
    local owner = Session.OwnerFor(s, name, now)
    owner.counter = owner.counter + 1
    local entry = { uid = owner.counter, item = item, status = "a", count = 1, time = now }
    for k, v in pairs(fields or {}) do entry[k] = v end
    owner.items[entry.uid] = entry
    s.lastActivity = now
    return entry
end

-- Order independent, so both sides agree however the messages arrived.
-- Times are left out on purpose: expiry drifts, and neither affects the list's contents.
function Session.Digest(owner)
    local n, sum = 0, 0
    for uid, e in pairs(owner.items) do
        n = n + 1
        local h = uid
        local text = e.status .. ":" .. e.count .. ":" .. (e.to or "") .. ":" .. e.item
        for i = 1, #text do h = (h * 31 + text:byte(i)) % 16777213 end
        sum = (sum + h) % 16777213
    end
    return n, sum
end

----------------------------------------------------------------------
-- Loot this client saw by itself
----------------------------------------------------------------------

local function addLocal(s, item, now, fields)
    local entry = { item = item, key = Session.Key(item), count = 1, time = now }
    for k, v in pairs(fields) do entry[k] = v end
    s.loot[#s.loot + 1] = entry
    s.lastActivity = now
    return entry
end

-- The same drop can be seen in the loot window, then linked in raid chat,
-- then looted. Later sightings fill in the earlier entry.
local function findUnclaimed(s, key, allowed)
    for _, e in ipairs(s.loot) do
        if e.key == key and not e.to and not e.holder and allowed[e.src] then return e end
    end
end

-- items: list of item strings currently on one corpse
function Session.SawCorpse(s, source, items, now, boss)
    local known = s.windows[source] or {}
    s.windows[source] = known
    local counts, changed = {}, false
    for _, item in ipairs(items) do
        local key = Session.Key(item)
        counts[key] = (counts[key] or 0) + 1
        if counts[key] > (known[key] or 0) then
            known[key] = counts[key]
            local entry = findUnclaimed(s, key, { chat = true })
            if entry then
                entry.src, entry.boss = "window", entry.boss or boss
            else
                addLocal(s, item, now, { src = "window", boss = boss })
            end
            changed = true
        end
    end
    return changed
end

-- The master looter linked it in raid chat. Links repeat (roll calls, awards),
-- so this only ever adds an item we have no other trace of.
function Session.SawLink(s, item, now, boss)
    local key = Session.Key(item)
    for _, e in ipairs(s.loot) do
        if e.key == key then return false end
    end
    addLocal(s, item, now, { src = "chat", boss = boss })
    return true
end

function Session.SawLooted(s, item, now, who, isMasterLooter, count, boss)
    local entry = findUnclaimed(s, Session.Key(item), { chat = true, window = true })
        or addLocal(s, item, now, { src = "looted", boss = boss, count = count or 1 })
    if isMasterLooter then entry.holder = who else entry.to = who end
    s.lastActivity = now
end

----------------------------------------------------------------------
-- Personal priorities
----------------------------------------------------------------------

function Session.WantIndex(s, key)
    for i, k in ipairs(s.want) do
        if k == key then return i end
    end
end

function Session.ToggleWant(s, key)
    local i = Session.WantIndex(s, key)
    if i then
        table.remove(s.want, i)
        s.interest[key] = nil
    else
        s.want[#s.want + 1] = key
    end
end

-- Interest is public, so it always comes with a place on your own list. Taking
-- it back leaves the item there: you may still want to keep an eye on it.
function Session.ToggleInterest(s, key)
    if s.interest[key] then
        s.interest[key] = nil
    else
        s.interest[key] = true
        if not Session.WantIndex(s, key) then s.want[#s.want + 1] = key end
    end
end

-- Other players interested in an item, by name. inGroup(name) may return false
-- for people who left; they are listed last and marked.
function Session.Interested(s, key, inGroup)
    local list, present = {}, 0
    for name, other in pairs(s.others) do
        if other.keys[key] then
            local gone = inGroup(name) == false
            if not gone then present = present + 1 end
            list[#list + 1] = { name = name, class = other.class, gone = gone }
        end
    end
    table.sort(list, function(a, b)
        if a.gone ~= b.gone then return b.gone end
        return a.name < b.name
    end)
    return list, present
end

function Session.SwapWant(s, a, b)
    local i, j = Session.WantIndex(s, a), Session.WantIndex(s, b)
    if i and j then s.want[i], s.want[j] = s.want[j], s.want[i] end
end

----------------------------------------------------------------------
-- What the window shows
----------------------------------------------------------------------

-- Every known drop as flat records. Once a master looter's addon is talking,
-- its list replaces our own guesses about loot nobody has been given yet.
function Session.Drops(s)
    local drops, synced = {}, false
    for ownerName, owner in pairs(s.owners) do
        if next(owner.items) then synced = true end
        for _, e in pairs(owner.items) do
            if e.status ~= "x" then
                drops[#drops + 1] = {
                    item = e.item, key = Session.Key(e.item), count = e.count, boss = e.boss,
                    given = e.status == "g", to = e.to, holder = ownerName,
                    expires = e.expires, time = e.time, uid = e.uid, owner = ownerName,
                }
            end
        end
    end
    for _, e in ipairs(s.loot) do
        if e.to or not synced then
            drops[#drops + 1] = {
                item = e.item, key = e.key, count = e.count, boss = e.boss,
                given = e.to ~= nil, to = e.to, holder = e.holder, time = e.time,
            }
        end
    end
    return drops
end

local function byQuality(a, b)
    if a.info.quality ~= b.info.quality then return a.info.quality > b.info.quality end
    if a.info.name ~= b.info.name then return a.info.name < b.info.name end
    if a.key ~= b.key then return a.key < b.key end
    return (a.to or "") < (b.to or "")
end

local function byUse(a, b)
    if a.info.usable ~= b.info.usable then return a.info.usable end
    return byQuality(a, b)
end

local function byTime(a, b)
    if a.time ~= b.time then return a.time > b.time end
    return byQuality(a, b)
end

-- Where a row goes in each sort mode: section key, title, order within it.
local MODES = {
    use = function(row)
        if row.want then return "want", "My list" end
        if row.info.usable then return "usable", "You can use" end
        return "other", "Everything else"
    end,
    boss = function(row)
        if row.boss then return "boss:" .. row.boss, row.boss end
        return "trash", "Trash and other"
    end,
    time = function() return "time", "Newest first" end,
}
local FIXED_ORDER = { want = 1, usable = 2, other = 3, given = 1e12 }

--[[
Returns the sections to draw, top to bottom:
  { { key, label, rows, time }, ..., ranked = { item keys on the list, best first }, available = n }

options.sort: "use"  my list, usable, everything else
              "boss" one section per boss, latest kill first
              "time" one list, newest first
info(item) -> { name, quality, usable, ... } or nil while the client loads it
]]
function Session.View(s, options, info)
    local mode = MODES[options.sort] and options.sort or "use"
    local groups, rows = {}, {}
    for _, drop in ipairs(Session.Drops(s)) do
        local data = info(drop.item)
        local wanted = Session.WantIndex(s, drop.key)
        if data and not s.hidden[drop.key]
            and (wanted or data.quality >= options.minQuality)
            and (options.showGiven or not drop.given) then
            local id = drop.key
            if drop.given then
                id = id .. "/given/" .. (drop.to or "")
            elseif mode == "boss" then
                id = id .. "/boss/" .. (drop.boss or "")
            end
            local row = groups[id]
            if not row then
                row = {
                    key = drop.key, item = drop.item, info = data, count = 0, time = 0,
                    given = drop.given, to = drop.to, want = wanted, boss = drop.boss,
                    bosses = {}, drops = {},
                }
                groups[id] = row
                rows[#rows + 1] = row
            end
            row.count = row.count + drop.count
            row.holder = row.holder or drop.holder
            row.time = math.max(row.time, drop.time or 0)
            row.drops[#row.drops + 1] = drop
            if drop.boss then row.bosses[drop.boss] = true end
            if drop.expires and (not row.expires or drop.expires < row.expires) then
                row.expires = drop.expires
            end
        end
    end

    local view, byKey = { ranked = {}, available = 0 }, {}
    local onList = {}
    for _, row in ipairs(rows) do
        local key, label = "given", "Given out"
        if not row.given then
            key, label = MODES[mode](row)
            view.available = view.available + row.count
            if row.want then onList[row.key] = true end
        end
        local section = byKey[key]
        if not section then
            section = { key = key, label = label, rows = {}, time = 0 }
            byKey[key] = section
            view[#view + 1] = section
        end
        table.insert(section.rows, row)
        section.time = math.max(section.time, row.time)
    end

    -- Ranks count only what is still up for grabs, so they always start at 1.
    local rank = {}
    for _, key in ipairs(s.want) do
        if onList[key] then
            view.ranked[#view.ranked + 1] = key
            rank[key] = #view.ranked
        end
    end
    for _, row in ipairs(rows) do
        if not row.given then row.rank = rank[row.key] end
    end

    for _, section in ipairs(view) do
        table.sort(section.rows, section.key == "want" and function(a, b) return a.rank < b.rank end
            or section.key == "given" and byQuality
            or mode == "boss" and byUse or mode == "time" and byTime or byQuality)
    end
    table.sort(view, function(a, b)
        local x, y = FIXED_ORDER[a.key], FIXED_ORDER[b.key]
        if x or y then return (x or 0) < (y or 0) end
        if a.time ~= b.time then return a.time > b.time end
        return a.key < b.key
    end)
    return view
end
