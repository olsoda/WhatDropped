-- Run from the addon folder with Lua 5.1: lua tests/run.lua
local World = dofile("tests/wow.lua")
local HOURS = 3600
local passed, failed = 0, 0

local function test(name, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if ok then passed = passed + 1 else failed = failed + 1 print("FAIL " .. name .. "\n" .. err) end
end
local function eq(got, want)
    if got ~= want then error(("\n  got:  %s\n  want: %s"):format(tostring(got), tostring(want)), 2) end
end
local function raid()
    local w = World.New()
    local ml = w:Client({ first = "Cline", last = "Gloomhaunt", class = "WARRIOR" })
    local priest = w:Client({ first = "Ana", last = "Dawn", class = "PRIEST" })
    w.ml = ml
    return w, ml, priest
end
local function boe() return {} end
local function bop(w) return { bound = true, timer = w.now + 2 * HOURS } end

test("master looter's drops reach a raider, sorted by use", function()
    local w, ml, priest = raid()
    ml:Gain(102, { bound = true })
    ml:Load() priest:Load() w:Advance(10)
    ml:Fire("ENCOUNTER_END", 1, "Ragnaros", 1, 40, 1)
    ml:Gain(100, bop(w)) ml:Gain(101, bop(w)) ml:Gain(101, bop(w)) ml:Gain(103, boe()) ml:Gain(104, boe())
    w:Advance(15)
    eq(priest:Rows(), "usable: Cloth Hood x2 | usable: Blue Staff | other: Plate Helm")
    eq(ml:Rows(), "usable: Cloth Hood x2 | usable: Plate Helm | usable: Blue Staff")
    local row = priest.WD.UI.view[2].rows[1]
    eq(next(row.bosses), "Ragnaros")
    eq(row.holder, "Cline Gloomhaunt")
    eq(math.abs(row.expires - (w.now + 2 * HOURS)) < 120, true)
end)

test("quality filter and class tokens", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    ml:Gain(104, boe()) ml:Gain(105, bop(w)) w:Advance(10)
    eq(priest:Rows(), "usable: Priest Token")
    eq(ml:Rows(), "other: Priest Token")
    priest.env.WhatDroppedDB.minQuality = 2
    eq(priest:Rows(), "usable: Priest Token | usable: Green Belt")
end)

test("trading an item marks who got it; getting it back undoes that", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    local slot = ml:Gain(101, bop(w)) w:Advance(5)
    local item = ml.bags[slot]
    ml.partner = priest
    ml:Fire("TRADE_SHOW") ml:Lose(slot) ml:Fire("TRADE_CLOSED") w:Advance(10)
    eq(priest:Rows(), "given: Cloth Hood > Ana Dawn")
    ml.bags[slot] = item ml:Fire("BAG_UPDATE_DELAYED") w:Advance(10)
    eq(priest:Rows(), "usable: Cloth Hood")
end)

test("personal gear, vendor buys and traded-in items are not raid loot", function()
    local w, ml = raid()
    ml:Load() w:Advance(10)
    ml:Gain(100, { bound = true })
    ml:Fire("MERCHANT_SHOW") ml:Gain(103, boe()) w:Advance(1) ml:Fire("MERCHANT_CLOSED") w:Advance(10)
    eq(ml:Rows(), "")
end)

test("a trade timer that shows up late is still caught", function()
    local w, ml = raid()
    ml:Load() w:Advance(10)
    local item = bop(w) item.lateTimer = true
    ml:Gain(100, item) w:Advance(10)
    eq(ml:Rows(), "usable: Plate Helm")
end)

test("nothing is sent during a boss fight, everything arrives after", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    w.locked = true
    ml:Gain(100, bop(w)) ml:Gain(101, bop(w)) w:Advance(120)
    eq(priest:Rows(), "")
    w.locked = false w:Advance(10)
    eq(priest:Rows(), "usable: Cloth Hood | other: Plate Helm")
end)

test("late joiner catches up on a big list", function()
    local w, ml, priest = raid()
    ml:Load() w:Advance(10)
    for _ = 1, 40 do ml:Gain(101, bop(w)) end
    w:Advance(60)
    priest:Load() w:Advance(60)
    eq(priest:Rows(), "usable: Cloth Hood x40")
end)

test("lost messages are repaired", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    w.lose = function(_, text) return text:match("^1;I") end
    ml:Gain(101, bop(w)) w:Advance(5)
    eq(priest:Rows(), "")
    w.lose = nil w:Advance(90)
    eq(priest:Rows(), "usable: Cloth Hood")
end)

test("traffic goes quiet when nothing changes", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    ml:Gain(101, bop(w)) w:Advance(120)
    local before = w.sent w:Advance(600)
    eq(w.sent - before <= 11, true)
end)

test("reload keeps the list and catches loot from the gap", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    ml:Gain(100, bop(w)) w:Advance(10)
    w.timers = {}
    local slot = 2
    ml.bags[slot] = { id = 101, guid = "gap", bound = true, timer = w.now + 2 * HOURS }
    ml:Load() priest:Load() w:Advance(30)
    eq(ml:Rows(), "usable: Cloth Hood | usable: Plate Helm")
    eq(priest:Rows(), "usable: Cloth Hood | other: Plate Helm")
end)

test("priorities rank, reorder and stay private", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    ml:Gain(100, bop(w)) ml:Gain(101, bop(w)) ml:Gain(102, bop(w)) w:Advance(10)
    local S, s = priest.WD.Session, priest.WD.session
    local sent = w.sent
    S.ToggleWant(s, "102") S.ToggleWant(s, "101")
    eq(priest:Rows(), "want: Ring | want: Cloth Hood | other: Plate Helm")
    S.SwapWant(s, "102", "101")
    eq(priest:Rows(), "want: Cloth Hood | want: Ring | other: Plate Helm")
    w:Advance(5) eq(w.sent, sent)
end)

test("master looter starting a new list clears everyone", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    ml:Gain(100, bop(w)) w:Advance(10)
    ml.WD:NewList() w:Advance(10)
    eq(priest:Rows(), "") eq(ml:Rows(), "")
    ml:Gain(101, bop(w)) w:Advance(10)
    eq(priest:Rows(), "usable: Cloth Hood") eq(ml:Rows(), "usable: Cloth Hood")
end)

test("a raider clearing their list gets it back from the master looter", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    ml:Gain(101, bop(w)) w:Advance(10)
    priest.WD:NewList() eq(priest:Rows(), "") w:Advance(40)
    eq(priest:Rows(), "usable: Cloth Hood")
end)

test("last night's list is dropped when new loot arrives", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    ml:Gain(100, bop(w)) w:Advance(10)
    w:Advance(20 * HOURS)
    ml:Gain(101, bop(w)) w:Advance(30)
    eq(ml:Rows(), "usable: Cloth Hood") eq(priest:Rows(), "usable: Cloth Hood")
end)

test("solo: corpse, raid link and loot message count once", function()
    local w, _, priest = raid()
    priest:Load() w:Advance(10)
    priest.corpse, priest.loot = "Creature-1", { 100, 101, 101 }
    priest:Fire("LOOT_READY") priest:Fire("LOOT_OPENED")
    priest:Fire("CHAT_MSG_RAID_WARNING", World.Link(100), "Cline-Gloomhaunt")
    priest:Fire("CHAT_MSG_LOOT", "Cline-Gloomhaunt receives loot: " .. World.Link(100) .. ".")
    eq(priest:Rows(), "usable: Cloth Hood x2 | other: Plate Helm")
end)

test("solo: only the master looter's links count", function()
    local w, _, priest = raid()
    priest:Load() w:Advance(10)
    priest:Fire("CHAT_MSG_RAID", "look at my " .. World.Link(106), "Bob-Stone")
    eq(priest:Rows(), "")
    priest:Fire("CHAT_MSG_RAID", "Roll on " .. World.Link(103), "Cline-Gloomhaunt")
    priest:Fire("CHAT_MSG_RAID", "Bob won " .. World.Link(103), "Cline-Gloomhaunt")
    eq(priest:Rows(), "usable: Blue Staff")
end)

test("solo guesses give way once the master looter syncs", function()
    local w, ml, priest = raid()
    priest:Load() w:Advance(10)
    priest:Fire("CHAT_MSG_RAID", World.Link(101), "Cline-Gloomhaunt")
    ml:Load() w:Advance(10) ml:Gain(101, bop(w)) w:Advance(10)
    eq(priest:Rows(), "usable: Cloth Hood")
end)

test("group loot shows winners and ignores roll messages", function()
    local w, _, priest = raid()
    w.ml = nil
    priest:Load() w:Advance(10)
    priest:Fire("CHAT_MSG_LOOT", "Bob-Stone has selected Need for: " .. World.Link(101))
    eq(priest:Rows(), "")
    priest:Fire("CHAT_MSG_LOOT", "Bob-Stone receives loot: " .. World.Link(101) .. ".")
    priest:Fire("CHAT_MSG_LOOT", "You receive loot: " .. World.Link(102) .. ".")
    eq(priest:Rows(), "given: Cloth Hood > Bob Stone | given: Ring > Ana Dawn")
end)

test("a random raider can't inject loot", function()
    local w, ml, priest = raid()
    local rogue = w:Client({ first = "Sly", last = "Fox", class = "ROGUE" })
    ml:Load() priest:Load() rogue:Load() w:Advance(10)
    rogue.env.C_ChatInfo.SendAddonMessage("WhatDropped", "1;I;5;1,a,1,,,,106", "RAID")
    priest:Fire("CHAT_MSG_ADDON", "WhatDropped", "1;I;zz;%%%;;", "RAID", "Cline-Gloomhaunt")
    eq(priest:Rows(), "")
end)

test("handing over master looter keeps both lists", function()
    local w, ml, priest = raid()
    local second = w:Client({ first = "Sly", last = "Fox", class = "ROGUE" })
    ml:Load() priest:Load() second:Load() w:Advance(10)
    ml:Gain(100, bop(w)) w:Advance(10)
    w.ml = second
    for _, c in ipairs(w.clients) do c:Fire("PARTY_LOOT_METHOD_CHANGED") end
    w:Advance(5)
    second:Gain(101, bop(w)) w:Advance(20)
    eq(priest:Rows(), "usable: Cloth Hood | other: Plate Helm")
end)

test("test mode never leaks into the real list", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    local sent = w.sent
    ml.env.C_Item.GetItemInfo = function() return "Fake", World.Link(100), 4 end
    ml.env.C_Item.GetItemInfoInstant = function() return 100, "", "", "", 1, 4, 4 end
    ml.WD:ToggleTest() eq(#ml:Rows() > 0, true) ml.WD:ToggleTest() w:Advance(5)
    eq(ml:Rows(), "") eq(w.sent, sent)
end)

test("sorting by boss and by time", function()
    local w, ml, priest = raid()
    ml:Load() priest:Load() w:Advance(10)
    ml:Fire("ENCOUNTER_END", 1, "Lucifron", 1, 40, 1)
    ml:Gain(100, bop(w)) ml:Gain(102, bop(w)) w:Advance(60)
    ml:Fire("PLAYER_REGEN_DISABLED") ml:Gain(103, boe()) w:Advance(60)
    ml:Fire("ENCOUNTER_END", 2, "Ragnaros", 1, 40, 1)
    ml:Fire("PLAYER_REGEN_DISABLED")
    ml:Gain(102, bop(w)) ml:Gain(101, bop(w)) w:Advance(20)
    priest.WD.Session.ToggleWant(priest.WD.session, "102")
    eq(priest:Rows(), "want: Ring x2 | usable: Cloth Hood | usable: Blue Staff | other: Plate Helm")
    priest.env.WhatDroppedDB.sort = "boss"
    eq(priest:Rows(), "boss:Ragnaros: Cloth Hood | boss:Ragnaros: Ring | trash: Blue Staff | boss:Lucifron: Ring | boss:Lucifron: Plate Helm")
    eq(priest.WD.UI.view[1].rows[2].rank, 1)
    priest.env.WhatDroppedDB.sort = "time"
    eq(priest:Rows(), "time: Cloth Hood | time: Ring x2 | time: Blue Staff | time: Plate Helm")
end)

local function threeRaiders()
    local w, ml, priest = raid()
    local rogue = w:Client({ first = "Sly", last = "Fox", class = "ROGUE" })
    ml:Load() priest:Load() rogue:Load() w:Advance(20)
    ml:Gain(102, bop(w)) ml:Gain(101, bop(w)) w:Advance(10)
    return w, ml, priest, rogue
end

test("interest reaches everyone and can be withdrawn", function()
    local w, ml, priest, rogue = threeRaiders()
    priest.WD:ToggleInterest("102") rogue.WD:ToggleInterest("102") w:Advance(3)
    eq(priest:Interest("102"), "me, Sly Fox")
    eq(ml:Interest("102"), "Ana Dawn, Sly Fox")
    eq(ml:Interest("101"), "")
    eq(priest:Rows(), "want: Ring | usable: Cloth Hood")
    priest.WD:ToggleInterest("102") w:Advance(3)
    eq(ml:Interest("102"), "Sly Fox")
    eq(priest:Rows(), "want: Ring | usable: Cloth Hood")
    rogue.WD:ToggleWant("102") w:Advance(3)
    eq(ml:Interest("102"), "")
end)

test("the private list alone tells nobody", function()
    local w, ml, priest = threeRaiders()
    local sent = w.sent
    priest.WD:ToggleWant("102") w:Advance(5)
    eq(ml:Interest("102"), "") eq(w.sent, sent)
end)

test("late joiners learn interest, and a lost withdrawal heals", function()
    local w, ml, priest = threeRaiders()
    priest.WD:ToggleInterest("102") w:Advance(3)
    local late = w:Client({ first = "Bo", last = "Late", class = "MAGE" })
    late:Load() w:Advance(40)
    eq(late:Interest("102"), "Ana Dawn")
    w.lose = function(_, text) return text:match("^1;W") end
    priest.WD:ToggleInterest("102") w:Advance(3)
    eq(ml:Interest("102"), "Ana Dawn")
    w.lose = nil w:Advance(260)
    eq(ml:Interest("102"), "")
end)

test("interest waits out a boss fight and survives a reload", function()
    local w, ml, priest = threeRaiders()
    w.locked = true
    priest.WD:ToggleInterest("102") w:Advance(60)
    eq(ml:Interest("102"), "")
    w.locked = false w:Advance(3)
    eq(ml:Interest("102"), "Ana Dawn")
    priest:Load() ml:Load() w:Advance(30)
    eq(priest:Interest("102"), "me") eq(ml:Interest("102"), "Ana Dawn")
end)

test("a new list clears interest; people who left are marked", function()
    local w, ml, priest, rogue = threeRaiders()
    priest.WD:ToggleInterest("102") rogue.WD:ToggleInterest("102") w:Advance(3)
    table.remove(w.clients, 3)
    eq(ml:Interest("102"), "Ana Dawn, Sly Fox (left)")
    ml.WD:NewList() w:Advance(15) ml:Gain(102, bop(w)) w:Advance(15)
    eq(ml:Interest("102"), "") eq(priest:Interest("102"), "")
end)

test("interest is capped to one message and never uses chat", function()
    local w, ml, priest = threeRaiders()
    for i = 1, 80 do priest.WD:ToggleInterest(tostring(20000 + i)) end
    w:Advance(5)
    eq(priest.printed:find("as many items") ~= nil, true)
    eq(ml.WD.session.others["Ana Dawn"].keys["20001"], true)
    eq(#priest.chat, 0)
end)

test("names and durations", function()
    local w, ml = raid()
    ml:Load()
    local WD = ml.WD
    eq(WD.CleanName("Cline-Gloomhaunt-TestRealm"), "Cline Gloomhaunt")
    eq(WD.CleanName("Cline", "Gloomhaunt"), "Cline Gloomhaunt")
    eq(WD.CleanName("Cline", "Test Realm"), "Cline")
    eq(WD.SameName("Cline", "Cline Gloomhaunt"), true)
    eq(WD.SameName("Cline Stone", "Cline Gloomhaunt"), false)
    eq(WD.ParseDuration("1 hour 59 min"), 7140)
    eq(WD.ParseDuration("3 hrs 5 min"), 11100)
    eq(WD.ParseDuration("45 sec"), 45)
end)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
