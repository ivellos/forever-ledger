-- Shopping lists and the buying maths (ShoppingLists.lua): what you own, the most to pay
-- for an item, your usual price, and how many more a list still wants (the Buy queue's
-- guard against buying too many).
local T = ...
local ns, S = T.ns, T.S
local ME = ns.CharKey()

-- A list you buy from, with one item. Fresh lists each time.
local function buyList(item, extra)
  ns.db.shopping.lists = {}
  local list = ns:NewShoppingList("Raid")
  list.on = true
  for k, v in pairs(extra or {}) do list[k] = v end
  list.items[1] = item
  return list
end

local function price(id, rec)
  local key = ns.MarketKey()
  ns.db.prices[key] = ns.db.prices[key] or {}
  rec.t = rec.t or S.now
  ns.db.prices[key][id] = rec
end

-- Three days of history (before today) with this typical price, so the month's usual
-- price is known (it needs 3 points).
local function history(id, typical)
  local d = ns.LocalDay()
  local key = ns.MarketKey()
  ns.db.history[key] = ns.db.history[key] or {}
  ns.db.history[key][id] = ("%d:%d:%d|%d:%d:%d|%d:%d:%d"):format(d - 3, typical, typical, d - 2, typical, typical,
    d - 1, typical, typical)
end

---------------------------------------------------------------------------
-- What you own
---------------------------------------------------------------------------
T.test("OwnedCount: bags, bank, mail on the way and alts on this realm and faction", function()
  local ID = 50001
  ns.db.chars[ME] = { name = "Tester", realm = "Testrealm", faction = "Alliance" }
  ns.db.chars["Alt-Testrealm"] = { name = "Alt", realm = "Testrealm", faction = "Alliance" }
  ns.db.chars["Hordie-Testrealm"] = { name = "Hordie", realm = "Testrealm", faction = "Horde" }
  ns.db.chars["Far-Otherrealm"] = { name = "Far", realm = "Otherrealm", faction = "Alliance" }
  S.bags[ID], S.bank[ID] = 3, 4
  ns.db.inventory[ME] = { bags = { [ID] = 3 }, bank = { [ID] = 4 } }
  ns.db.inventory["Alt-Testrealm"] = { bags = { [ID] = 5 }, bank = { [ID] = 1 } }
  ns.db.inventory["Hordie-Testrealm"] = { bags = { [ID] = 10 }, bank = {} }
  ns.db.inventory["Far-Otherrealm"] = { bags = { [ID] = 20 }, bank = {} }
  ns.db.onTheWay = { [ME] = { [ID] = { n = 2, base = 7, t = S.now } } }
  local total, alts = ns:OwnedCount(ID)
  T.eq(alts, 6, "only the alt on this realm and faction")
  T.eq(total, 3 + 4 + 2 + 6)
end)

T.test("Mail on the way goes down as it reaches your bags", function()
  local ID = 50002
  S.bags[ID] = 1
  ns.db.onTheWay = { [ME] = { [ID] = { n = 5, base = 1, t = S.now } } }
  T.eq(ns:InTheMail(ID), 5)
  S.bags[ID] = 3
  T.eq(ns:InTheMail(ID), 3, "2 taken from the mail")
  S.bags[ID] = 10
  T.eq(ns:InTheMail(ID), 0, "all taken")
end)

T.test("Mail on the way is forgotten after 31 days", function()
  local ID = 50003
  ns.db.onTheWay = { [ME] = { [ID] = { n = 5, base = 0, t = S.now - 32 * 86400 } } }
  T.eq(ns:InTheMail(ID), 0)
end)

---------------------------------------------------------------------------
-- The most to pay
---------------------------------------------------------------------------
T.test("ItemLimit: what's in Up to, or nothing when it's off", function()
  local list = buyList({ id = 50010, max = 0 })
  T.eq(ns:ItemLimit(list, list.items[1]), nil, "off")
  list.items[1].max = 1500
  T.eq(ns:ItemLimit(list, list.items[1]), 1500)
end)

T.test("ItemLimit: any price is 3 times the usual price", function()
  local list = buyList({ id = 50011, max = -1 })
  price(50011, { m = 150, a = 200, q = 30 })
  local limit, how = ns:ItemLimit(list, list.items[1])
  T.eq(limit, 600)
  T.eq(how, "any")
  list.items[1].max = 500
  list.anyPrice = true
  T.eq((ns:ItemLimit(list, list.items[1])), 600, "the whole list at any price")
end)

T.test("AnyPriceLimit: no price means no limit (nil, not a huge number)", function()
  T.eq(ns:AnyPriceLimit(50020), nil, "never scanned")
  price(50020, { none = true })
  T.eq(ns:AnyPriceLimit(50020), nil, "none listed")
end)

T.test("AnyPriceLimit: 3 times the base price", function()
  price(50021, { m = 100, q = 30 })
  T.eq(ns:AnyPriceLimit(50021), 300, "from the cheapest when there's no average")
  price(50022, { m = 100, a = 120, q = 30 })
  T.eq(ns:AnyPriceLimit(50022), 360, "from the average of the cheapest")
end)

T.test("AnyPriceLimit: the usual price wins over today's", function()
  price(50023, { m = 900, a = 1000, q = 30 })
  history(50023, 200)
  T.eq(ns:AnyPriceLimit(50023), 600)
end)

T.test("AnyPriceLimit is never raised to a lone dear listing", function()
  price(50024, { m = 99999, a = 99999, q = 1 })
  history(50024, 100)
  T.eq(ns:AnyPriceLimit(50024), 300)
end)

-- Gold audit, November 9: with no history, a lone 999g listing was its own usual price.
T.test("With no history, a few listings set no cap and no usual price", function()
  price(50025, { m = 9990000, a = 9990000, q = 1 })
  T.eq(ns:AnyPriceLimit(50025), nil, "a lone listing")
  T.eq(ns:UsualPriceFor(50025), nil)
  price(50026, { m = 100, a = 100, q = 4 })
  T.eq(ns:AnyPriceLimit(50026), nil, "four")
  price(50027, { m = 100, a = 100, q = 5 })
  T.eq(ns:AnyPriceLimit(50027), 300, "five is enough to go on")
  T.eq(ns:UsualPriceFor(50027), 100)
  -- Codex's review of the fix, November 9: enough listed, but four days old.
  price(50028, { m = 100000, a = 100000, q = 12, t = S.now - 4 * 86400, src = "scan" })
  T.eq(ns:UsualPriceFor(50028), nil, "too old to go by")
  T.eq(ns:AnyPriceLimit(50028), nil)
end)

---------------------------------------------------------------------------
-- Usual prices filled into Up to
---------------------------------------------------------------------------
T.test("UsualPriceFor preserves copper precision before the allowance", function()
  price(50030, { m = 1200, a = 1234, q = 30 })
  T.eq(ns:UsualPriceFor(50030), 1234)
  price(50031, { m = 50, a = 55, q = 30 })
  T.eq(ns:UsualPriceFor(50031), 55, "under a silver: to the copper")
  history(50032, 250)
  T.eq(ns:UsualPriceFor(50032), 250, "from history")
  T.eq(ns:UsualPriceFor(50033), nil, "no price")
end)

T.test("FillUsualPrices fills only items at off, never a price set by hand", function()
  price(50040, { m = 500, a = 500, q = 30 })
  price(50041, { m = 500, a = 500, q = 30 })
  price(50042, { m = 500, a = 500, q = 30 })
  price(50043, { m = 500, a = 500, q = 30 })
  local list = buyList({ id = 50040, max = 0 })
  list.items[2] = { id = 50041, max = 0, offSet = true }   -- set to off by hand
  list.items[3] = { id = 50042, max = 777 }                 -- a price typed in
  list.items[4] = { id = 50043, max = 0, mode = "craft" }  -- crafted, not bought
  list.items[5] = { id = 50044, max = 0 }                   -- no price known
  T.eq(ns:FillUsualPrices(list), 1)
  T.eq(list.items[1].max, 550)
  T.eq(list.items[2].max, 0, "off by hand stays off")
  T.eq(list.items[3].max, 777, "a typed price stays")
  T.eq(list.items[4].max, 0, "craft items aren't priced")
  T.eq(list.items[5].max, 0)
  ns:FillUsualPrices(list)
  T.eq(list.items[2].max, 0, "and again: still off")
end)

---------------------------------------------------------------------------
-- How many more a list wants (the overbuy guard)
---------------------------------------------------------------------------
T.test("ListStillWanted counts down as you buy, then says no more", function()
  buyList({ id = 50050, max = 1000, qty = 5 })
  T.eq(ns:ListStillWanted(50050), 5)
  ns:NoteListPurchase(50050, 3)
  T.eq(ns:ListStillWanted(50050), 2)
  ns:NoteListPurchase(50050, 10)
  T.eq(ns:ListStillWanted(50050), 0, "bought more than wanted: none more")
  T.eq(ns.db.shopping.lists[1].items[1].bought, 5, "only what was wanted counts for the list")
end)

T.test("ListStillWanted: without a Want number, one", function()
  buyList({ id = 50051, max = 1000 })
  T.eq(ns:ListStillWanted(50051), 1)
  ns:NoteListPurchase(50051, 1)
  T.eq(ns:ListStillWanted(50051), 0)
end)

T.test("ListStillWanted: counts above 1000", function()
  buyList({ id = 50052, max = 10, qty = 5000 })
  T.eq(ns:ListStillWanted(50052), 5000)
  ns:NoteListPurchase(50052, 1200)
  T.eq(ns:ListStillWanted(50052), 3800)
  ns:NoteListPurchase(50052, 3800)
  T.eq(ns:ListStillWanted(50052), 0)
  ns:NoteListPurchase(50052, 1500)
  T.eq(ns:ListStillWanted(50052), 0, "buying more never makes it want more")
end)

T.test("ListStillWanted: any price items stop too", function()
  price(50053, { m = 100, a = 100, q = 50 })
  buyList({ id = 50053, max = -1, qty = 20 })
  T.eq(ns:ListStillWanted(50053), 20)
  ns:NoteListPurchase(50053, 20)
  T.eq(ns:ListStillWanted(50053), 0)
end)

-- Want "any" (CurseForge request, October 22): no limit while it's under Up to.
T.test("Want any keeps buying and is never done", function()
  buyList({ id = 50058, max = 1000, anyQty = true })
  T.eq(ns:ListStillWanted(50058), math.huge)
  ns:NoteListPurchase(50058, 5000)
  T.eq(ns:ListStillWanted(50058), math.huge, "still wanted after 5000")
  local list = ns.db.shopping.lists[1]
  T.eq(ns:ItemDone(list.items[1], list), false)
  T.eq(list.items[1].bought, 5000)
end)

T.test("Want any with Up to any buys only one", function()
  price(50059, { m = 100, a = 100, q = 50 })
  buyList({ id = 50059, max = -1, anyQty = true })
  T.eq(ns:ListStillWanted(50059), 1, "any of both would buy every listing")
end)

T.test("Want any survives sharing a list", function()
  local list = buyList({ id = 50060, max = 1000, anyQty = true })
  local text = ns:ExportShoppingList(list or ns.db.shopping.lists[1])
  T.ok(text:find("want any", 1, true), text)
end)

T.test("ListStillWanted: any price with no price known wants nothing yet", function()
  buyList({ id = 50054, max = 0, qty = 3 }, { anyPrice = true })
  T.eq(ns:ListStillWanted(50054), 0)
end)

T.test("ListStillWanted: off and unticked lists want nothing", function()
  buyList({ id = 50055, max = 0, qty = 3 })
  T.eq(ns:ListStillWanted(50055), 0, "Up to off")
  local list = buyList({ id = 50056, max = 100, qty = 3 })
  list.on = false
  T.eq(ns:ListStillWanted(50056), 0, "not ticked to buy from")
end)

-- Gold audit, November 9: the old list took the credit, so the Want was bought twice.
T.test("A purchase doesn't count against a list that's switched off", function()
  local ID = 50062
  local off = buyList({ id = ID, max = 100, qty = 5 })
  off.on = false
  local on = ns:NewShoppingList("This week")
  on.on = true
  on.items[1] = { id = ID, max = 100, qty = 5 }
  ns:NoteListPurchase(ID, 5)
  T.eq(off.items[1].bought, nil, "the old list")
  T.eq(on.items[1].bought, 5)
  T.eq(ns:ListStillWanted(ID), 0, "the list that's buying has all it wants")
end)

T.test("ListStillWanted: what you already own doesn't count on a normal list", function()
  S.bags[50057] = 50
  buyList({ id = 50057, max = 100, qty = 3 })
  T.eq(ns:ListStillWanted(50057), 3, "Want is how many to buy, whatever you have")
end)

T.test("Crate lists count what you have", function()
  local ID = 50060
  buyList({ id = ID, max = 100, qty = 10 }, { countHave = true })
  S.bags[ID] = 4
  T.eq(ns:ListStillWanted(ID), 6)
  ns:NoteListPurchase(ID, 6)
  T.eq(ns:ListStillWanted(ID), 6, "a purchase only counts once it's yours")
  S.bags[ID], S.bank[ID] = 7, 3
  T.eq(ns:ListStillWanted(ID), 0, "bags and bank")
end)

T.test("Crate lists count purchases still in the mail", function()
  local ID = 50061
  buyList({ id = ID, max = 100, qty = 10 }, { countHave = true })
  S.bags[ID] = 4
  ns.db.onTheWay = { [ME] = { [ID] = { n = 6, base = 4, t = S.now } } }
  T.eq(ns:ListStillWanted(ID), 0)
end)

---------------------------------------------------------------------------
-- Buy as a set (Xobekk, December 4): nothing bought until everything is cheap enough
---------------------------------------------------------------------------
T.test("Buy as a set: waits until every item is listed at or under its price", function()
  local list = buyList({ id = 50060, max = 100, qty = 4 }, { together = true })
  list.items[2] = { id = 50061, max = 200, qty = 2 }
  price(50060, { m = 90, q = 10, l = "90:6,120:10" })
  price(50061, { m = 250, q = 5, l = "250:5" })
  T.eq(ns:ListStillWanted(50060), 0, "the set isn't ready: nothing bought")
  T.eq(select(2, ns:ListStillWanted(50060)), "set")
  local short = ns:ListSetShort(list)
  T.eq(#short, 1); T.eq(short[1].t.id, 50061); T.eq(short[1].n, 0)
  local targets = ns:ShoppingTargets()
  T.eq(#targets, 2, "both still shown, as waiting")
  T.ok(targets[1].held and targets[2].held)
  -- The second item comes down: now both are bought.
  price(50061, { m = 150, q = 5, l = "150:3,250:5" })
  T.eq(ns:ListStillWanted(50060), 4)
  T.eq(ns:ListStillWanted(50061), 2)
  T.eq(#ns:ListSetShort(list), 0)
end)

T.test("Buy as a set: too few at the price, or prices too old, still waits", function()
  local list = buyList({ id = 50062, max = 100, qty = 10 }, { together = true })
  price(50062, { m = 90, q = 20, l = "90:6,150:20" })
  T.eq(ns:ListStillWanted(50062), 0, "6 at the price, 10 wanted")
  T.eq(ns:ListSetShort(list)[1].n, 6)
  price(50062, { m = 90, q = 20, l = "90:12", t = S.now - 13 * 3600 })
  T.eq(ns:ListSetShort(list)[1].n, nil, "older than prices are trusted: unknown")
  T.eq(ns:ListStillWanted(50062), 0)
  price(50062, { m = 90, q = 20, l = "90:12" })
  T.eq(ns:ListStillWanted(50062), 10)
end)

T.test("Buy as a set: scarcest first, and what's bought isn't needed again", function()
  local list = buyList({ id = 50063, max = 100, qty = 2 }, { together = true })
  list.items[2] = { id = 50064, max = 100, qty = 5 }
  price(50063, { m = 50, q = 40, l = "50:40" })
  price(50064, { m = 50, q = 6, l = "50:6" })
  local targets = ns:ShoppingTargets()
  T.eq(targets[1].id, 50064, "6 listed for 5 wanted goes first")
  T.eq(targets[2].id, 50063)
  ns:NoteListPurchase(50064, 5)
  price(50064, { m = 50, q = 1, l = "50:1" })
  T.eq(ns:ListStillWanted(50063), 2, "the bought item no longer holds the set")
end)

T.test("Buy as a set: another list buying the same item isn't held back", function()
  local set = buyList({ id = 50065, max = 100, qty = 1 }, { together = true })
  set.items[2] = { id = 50066, max = 100, qty = 1 }
  local plain = ns:NewShoppingList("Other")
  plain.on = true
  plain.items[1] = { id = 50065, max = 100, qty = 3 }
  price(50065, { m = 50, q = 10, l = "50:10" })
  price(50066, { m = 500, q = 10, l = "500:10" })
  T.eq(ns:ListStillWanted(50065), 3, "the other list's Want")
  local n = 0
  for _, t in ipairs(ns:ShoppingTargets()) do if t.id == 50065 then n = n + 1 end end
  T.eq(n, 1, "one row for it")
end)

T.test("Buy as a set: waiting names, and shared with the list", function()
  local short = { { t = { id = 50067, want = 10 }, n = 4 }, { t = { id = 50068, want = 1 }, n = 0 },
    { t = { id = 50069, want = 1 } }, { t = { id = 50070, want = 1 }, n = 0 }, { t = { id = 50071, want = 1 }, n = 0 } }
  local text = ns.SetWaitingNames(short)
  T.ok(text:find("(4 of 10 at your price)", 1, true), text)
  T.ok(text:find("(none at your price)", 1, true))
  T.ok(text:find("(not looked at lately)", 1, true))
  T.ok(text:find("and 2 more", 1, true))
  local list = buyList({ id = 50060, max = 100 }, { together = true })
  local shared = ns:ExportShoppingList(list)
  T.ok(shared:find("buy as a set", 1, true))
  ns.db.shopping.lists = {}
  T.ok(ns:ImportShoppingLists(shared))
  T.eq(ns.db.shopping.lists[1].together, true)
  T.eq(ns.db.shopping.lists[1].on, false, "imports never buy by themselves")
end)

---------------------------------------------------------------------------
-- One item wanted twice on a list: on its own and as a material (Codex review, December 7)
---------------------------------------------------------------------------
local FRAME, GEAR = 50170, 50171
-- Buy `own` gears, and craft a frame from `mat` gears.
local function ownAndMaterial(own, mat, ownMax, matMax, extra)
  S.items[GEAR] = { name = "Test Gear", stack = 20 }
  S.items[FRAME] = { name = "Test Frame", stack = 20 }
  ns.db.chars.gears = { name = "Gear Maker", profs = { Engineering = { recipes = {
    [71] = { n = "Test Frame", out = FRAME, oq = 1, r = { { GEAR, mat } } } } } } }
  ns:ForgetRecipeIndex()
  local list = buyList({ id = GEAR, max = ownMax, qty = own }, extra)
  list.items[2] = { id = FRAME, mode = "craft", qty = 1 }
  list.matMax = { [GEAR] = matMax }
  return list
end
local function done() ns.db.chars.gears = nil; ns:ForgetRecipeIndex() end

T.test("An item wanted on its own and as a material: both, in one row", function()
  local list = ownAndMaterial(1, 1, 100, 100)
  price(GEAR, { m = 50, q = 10, l = "50:10" })
  T.eq(#ns:ShoppingTargets(), 1)
  T.eq(ns:ShoppingTargets()[1].want, 2)
  T.eq(ns:ListStillWanted(GEAR), 2)
  ns:NoteListPurchase(GEAR, 1, 50)
  T.eq(ns:ListStillWanted(GEAR), 1)
  ns:NoteListPurchase(GEAR, 1, 50)
  T.eq(ns:ListStillWanted(GEAR), 0)
  T.eq(list.items[1].bought, 1); T.eq(list.matBought[GEAR], 1)
  done()
end)

T.test("Buy as a set: one listing doesn't cover an item wanted twice", function()
  local list = ownAndMaterial(1, 1, 100, 100, { together = true })
  price(GEAR, { m = 50, q = 1, l = "50:1" })
  T.eq(ns:ListStillWanted(GEAR), 0, "one listed, two needed")
  T.eq(ns:ListSetShort(list)[1].n, 1)
  T.ok(ns.SetWaitingNames(ns:ListSetShort(list)):find("1 of 2", 1, true))
  price(GEAR, { m = 50, q = 2, l = "50:2" })
  T.eq(ns:ListStillWanted(GEAR), 2)
  -- Different prices: 2 for 50c or less and 1 for 100c or less.
  list.items[1].max, list.items[1].qty = 50, 2
  price(GEAR, { m = 40, q = 3, l = "40:1,90:3" })
  T.eq(ns:ListStillWanted(GEAR), 0, "three listed, but only one at 50c or less")
  T.eq(ns:ListSetShort(list)[1].n, 2)
  price(GEAR, { m = 40, q = 3, l = "40:2,90:3" })
  T.eq(#ns:ListSetShort(list), 0)
  done()
end)

T.test("An item wanted at two prices: the low one is never passed", function()
  local list = ownAndMaterial(1, 1, 50, 100)
  price(GEAR, { m = 40, q = 3, l = "40:1,90:3" })
  local t = ns:ShoppingTargets()[1]
  T.eq(t.limit, 50, "the cheap one first"); T.eq(t.want, 2, "either may have it")
  T.eq(ns:ListStillWanted(GEAR, 100), 1, "only the material at up to 100c")
  ns:NoteListPurchase(GEAR, 1, 40)
  T.eq(list.items[1].bought, 1, "counted for the lower price")
  price(GEAR, { m = 90, q = 2, l = "90:2" })
  t = ns:ShoppingTargets()[1]
  T.eq(t.limit, 100); T.eq(t.want, 1)
  -- Nothing at 50c: only the material's is bought, and it isn't counted for the other.
  list = ownAndMaterial(1, 1, 50, 100)
  t = ns:ShoppingTargets()[1]
  T.eq(t.limit, 100); T.eq(t.want, 1)
  T.eq(ns:ListWantsHigher(GEAR, 50), true)
  ns:NoteListPurchase(GEAR, 1, 90)
  T.eq(list.items[1].bought, nil); T.eq(list.matBought[GEAR], 1)
  T.eq(ns:ListStillWanted(GEAR, 100), 0, "no second one at 90c")
  T.eq(ns:ListWantsHigher(GEAR, 50), false)
  done()
end)

T.test("A purchase over a line's price isn't counted for it, even when the others are full", function()
  -- (Codex review, December 7: two at 90c filled the 100c material and then the 50c line.)
  local list = ownAndMaterial(1, 1, 50, 100)
  price(GEAR, { m = 40, q = 3, l = "40:3" })
  ns:NoteListPurchase(GEAR, 2, 90)
  T.eq(list.matBought[GEAR], 1); T.eq(list.items[1].bought, nil)
  list = ownAndMaterial(1, 1, 50, 100)
  ns:NoteListPurchase(GEAR, 1, 200)
  T.eq(list.items[1].bought, nil, "over both"); T.eq(list.matBought, nil)
  -- Bought at any price: counts whatever it cost.
  list.items[1].max = -1
  ns:NoteListPurchase(GEAR, 1, 99999)
  T.eq(list.items[1].bought, 1)
  -- The price not known: items first, as before.
  list = ownAndMaterial(1, 1, 50, 100)
  ns:NoteListPurchase(GEAR, 2)
  T.eq(list.items[1].bought, 1); T.eq(list.matBought[GEAR], 1)
  done()
end)

T.test("Two Craft lines for one item share a craft that makes two", function()
  local list = ownAndMaterial(1, 1, 100, 100)
  ns.db.chars.gears.profs.Engineering.recipes[71].oq = 2
  ns:ForgetRecipeIndex()
  list.items = { { id = FRAME, qty = 1 }, { id = FRAME, qty = 1, mode = "craft" } }
  T.eq(ns:ListMaterials(list)[1].need, 1)
  list.items[1].mode = "craft"   -- (its Buy button, clicked)
  T.eq(ns:ListMaterials(list)[1].need, 1, "one craft makes both")
  list.items[1].qty = 2
  T.eq(ns:ListMaterials(list)[1].need, 2, "three need two crafts")
  done()
end)

T.test("ListStillWanted: a price lowered after the queue looked it up wants none at the old one", function()
  local list = buyList({ id = 50172, max = 100, qty = 3 })
  T.eq(ns:ListStillWanted(50172, 100), 3)
  list.items[1].max = 60
  T.eq(ns:ListStillWanted(50172, 100), 0)
  T.eq(ns:ListStillWanted(50172), 3, "still wanted, at 60c")
  T.eq(ns:ListStillWanted(50172, 60), 3)
end)
