-- Crafting profits in the profession window (CraftPanel.lua, Frank, November 29): what a
-- recipe costs and brings, the best way to sell, making materials, skill points, recipes
-- not learned yet, and Add materials to a shopping list.
local T = ...
local ns, S = T.ns, T.S

local function market() local k = ns.MarketKey(); ns.db.prices[k] = ns.db.prices[k] or {}; return ns.db.prices[k] end
local step = 0
local SACK, CLOTH, THREAD, FIBER = 72711, 72712, 72713, 72714
local function fresh()
  T.resetDB(); step = step + 1; S.now = S.now + step * 1000
  if ns.ForgetRecipeIndex then ns:ForgetRecipeIndex() end
  S.items[SACK] = { name = "Test Satchel", sell = 100 }
  S.items[CLOTH] = { name = "Test Linen", stack = 20 }
  S.items[THREAD] = { name = "Test Thread", stack = 20 }
  S.items[FIBER] = { name = "Test Fiber", stack = 20 }
  market()[CLOTH] = { m = 10, q = 100, t = time() }
  market()[THREAD] = { m = 50, q = 5, t = time() }
  market()[FIBER] = { m = 5, q = 100, t = time() }
  market()[SACK] = { m = 200, q = 5, t = time() }
  ns.db.vendorSell[SACK] = 100
  ns:InvalidateValues(true)
end
local SATCHEL = { r = { { CLOTH, 4 }, { THREAD, 1 } }, oq = 1, out = SACK, d = 0 }

T.test("Profession window: a recipe's cost, what it brings and its profit", function()
  fresh()
  local q = ns:RecipeQuote(SATCHEL)
  T.eq(q.cost, 90, "4 cloth at 10c and a thread at 50c")
  T.eq(q.best, "ah", "the auction house brings the most")
  T.eq(q.brings, q.ah, "one craft brings one satchel")
  T.eq(q.profit, q.ah - 90)
  T.eq(q.vendor, 100, "a vendor's price shows too")
  T.eq(q.perPoint, 0, "an orange recipe that makes money: skill points are free")
  T.ok(ns.CraftRowText(q, true):find("+", 1, true), "the row shows a gain")
end)

T.test("Profession window: a vendor counts when it pays more, unless turned off", function()
  fresh()
  -- (Its own item: the game's item info for the satchel is kept from the first test.)
  local CHEST = 72716
  S.items[CHEST] = { name = "Test Chest", sell = 300 }
  market()[CHEST] = { m = 200, q = 5, t = time() }
  ns.db.vendorSell[CHEST] = 300
  ns:InvalidateValues(true)
  local recipe = { r = SATCHEL.r, oq = 1, out = CHEST, d = 0 }
  local q = ns:RecipeQuote(recipe)
  T.eq(q.best, "vendor")
  T.eq(q.profit, 300 - 90)
  local off = ns:RecipeQuote(recipe, { vendor = false })
  T.eq(off.best, "ah", "vendor off: the auction house")
  T.eq(off.vendor, 300, "the vendor's price still shows")
end)

T.test("Profession window: Make the materials uses a recipe of yours when it's cheaper", function()
  fresh()
  ns.db.chars.x = { name = "Crafter Person", profs = { Tailoring = { recipes = {
    [9] = { n = "Test Thread", out = THREAD, oq = 1, r = { { FIBER, 2 } } } } } } }
  ns:ForgetRecipeIndex()
  local bought = ns:RecipeQuote(SATCHEL)
  T.eq(bought.cost, 90, "off: the thread is bought at 50c")
  local made = ns:RecipeQuote(SATCHEL, { makeMats = true })
  T.eq(made.cost, 50, "on: the thread is made from 2 fibers at 5c")
  T.eq(made.mats[2].made, 1, "and marked as made")
  T.eq(made.mats[1].made, 0, "cloth has no recipe: bought")
end)

T.test("Profession window: crafts multiply the materials, not the cost of one craft", function()
  fresh()
  local q = ns:RecipeQuote(SATCHEL, { crafts = 3, withHave = true })
  T.eq(q.crafts, 3)
  T.eq(q.mats[1].cost, 120, "12 cloth")
  T.eq(q.cost, 90, "cost is still per craft")
  T.eq(q.mats[1].have, 0, "what you have is counted")
end)

T.test("Profession window: an enchant shows its cost, a missing price shows ?", function()
  fresh()
  local q = ns:RecipeQuote({ r = { { CLOTH, 4 } }, d = 1 })
  T.eq(q.cost, 40)
  T.eq(q.profit, nil, "nothing to sell")
  T.eq(q.perPoint, 40 / 0.75, "yellow: the cost over a 3 in 4 chance")
  T.ok(ns.CraftRowText(q, true):find(ns.MoneyShort(40), 1, true), "the row shows the cost")
  T.ok(ns.CraftRowText(q, true):find("cost", 1, true), "marked as a cost, not a profit")
  market()[CLOTH] = nil
  ns:InvalidateValues(true)
  local none = ns:RecipeQuote(SATCHEL)
  T.eq(none.missing, CLOTH, "names the material without a price")
  T.eq(none.profit, nil)
  T.ok(ns.CraftRowText(none, true):find("?", 1, true))
end)

T.test("Profession window: skill points by color", function()
  fresh()
  local losing = { r = { { CLOTH, 40 } }, oq = 1, out = SACK, d = 2 }
  local q = ns:RecipeQuote(losing)
  T.ok(q.profit < 0, "400c of cloth for one satchel")
  T.eq(q.perPoint, -q.profit / 0.25, "green: the loss over a 1 in 4 chance")
  local gray = ns:RecipeQuote({ r = losing.r, oq = 1, out = SACK, d = 3 })
  T.eq(gray.chance, 0)
  T.eq(gray.perPoint, nil, "gray: no skill points")
  local double = ns:RecipeQuote({ r = losing.r, oq = 1, out = SACK, d = 0, skillUps = 2 })
  T.eq(double.perPoint, -double.profit / 2, "an orange recipe giving 2 points")
end)

T.test("Profession window: a recipe not learned yet says what learning it takes", function()
  fresh()
  local PLAN = 72721
  S.items[PLAN] = { name = "Plans: Test Thing" }
  market()[PLAN] = { m = 500, q = 1, t = time() }
  local old = ns.CLASSIC_RECIPES
  ns.CLASSIC_RECIPES = { ["test thing"] = { item = PLAN, skill = 150, kind = "quest", quest = "A Test Quest" } }
  local ok, err = pcall(function()
    local li = ns:RecipeLearnInfo(nil, "Test Thing")
    T.eq(li.skill, 150, "Classic's skill")
    T.eq(li.item, PLAN)
    T.eq(li.cost, 500, "the cheapest listed")
    T.eq(li.source and li.source.kind, "quest")
    T.ok(ns.CraftSourceText(li.source):find("A Test Quest", 1, true), "where from, in words")
    T.ok(ns.CraftSourceText(nil):find("Trainer", 1, true), "no source and no item: a trainer")
  end)
  ns.CLASSIC_RECIPES = old
  assert(ok, err)
end)

T.test("Profession window: Add materials takes the window's recipe, made ones set to Craft", function()
  fresh()
  ns.db.chars.x = { name = "Crafter Person", profs = { Tailoring = { recipes = {
    [9] = { n = "Test Thread", out = THREAD, oq = 1, r = { { FIBER, 2 } } } } } } }
  ns:ForgetRecipeIndex()
  local recipe = { r = { { CLOTH, 4 }, { THREAD, 1 } }, n = "Enchant Test - Shine" }
  local q = ns:RecipeQuote(recipe, { makeMats = true, crafts = 2 })
  local list = ns:CraftToShoppingList(nil, 2, nil, recipe, q)
  T.ok(list, "a new list")
  T.eq(list.name, "Enchant Test - Shine", "named after the recipe (it makes no item)")
  local byId = {}
  for _, e in ipairs(list.items) do byId[e.id] = e end
  T.eq(byId[CLOTH].qty, 8)
  T.eq(byId[THREAD].qty, 2)
  T.eq(byId[THREAD].mode, "craft", "the thread is made")
  T.eq(byId[CLOTH].mode, nil, "the cloth is bought")
end)

T.test("Profession window: Master Chef's extra results count as more food each craft", function()
  fresh()
  local plain = ns:RecipeQuote(SATCHEL)
  local chef = ns:RecipeQuote(SATCHEL, { bonus = 0.2 })
  T.eq(chef.oq, 1.2, "20% more results")
  T.eq(chef.bonus, 0.2)
  T.eq(chef.cost, plain.cost, "the materials cost the same")
  T.eq(chef.brings, plain.brings * 1.2, "a craft brings 20% more")
  T.eq(plain.bonus, nil, "no bonus: nothing changes")
end)

T.test("Profession window: a result with no price yet shows ? on its row", function()
  fresh()
  local NOPRICE = 72722
  S.items[NOPRICE] = { name = "Test Cookie" }
  local q = ns:RecipeQuote({ r = SATCHEL.r, oq = 1, out = NOPRICE, d = 0 })
  T.eq(q.cost, 90, "the materials are priced")
  T.eq(q.profit, nil, "nothing to sell it for")
  T.ok(ns.CraftRowText(q, true):find("?", 1, true), "the row says ?, not nothing")
end)

T.test("Profession window: each material's buy and make prices side by side", function()
  fresh()
  ns.db.chars.x = { name = "Crafter Person", profs = { Tailoring = { recipes = {
    [9] = { n = "Test Thread", out = THREAD, oq = 1, r = { { FIBER, 2 } } } } } } }
  ns:ForgetRecipeIndex()
  local q = ns:RecipeQuote(SATCHEL, { makeMats = true, compare = true, crafts = 2 })
  T.eq(q.mats[1].buyCost, 80, "8 cloth bought")
  T.eq(q.mats[1].makeCost, nil, "cloth has no recipe")
  T.eq(q.mats[2].buyCost, 100, "2 thread bought at 50c")
  T.eq(q.mats[2].makeCost, 20, "2 thread made from 4 fibers at 5c")
  T.eq(q.mats[2].batches, 2)
  T.eq(q.mats[2].parts[1].id, FIBER)
  T.eq(q.mats[2].parts[1].qty, 4)
  T.eq(q.mats[2].parts[1].cost, 20)
end)

-- A player on Discord (December 7): a lot of CPU in the profession window with the auction
-- house open. Every scanned price, whatever the item, made every number be worked out again.
T.test("Profession window: numbers are kept during a scan, then follow the new prices", function()
  fresh()
  local C = ns._craftTest
  local old = C_TradeSkillUI
  C_TradeSkillUI = {
    GetRecipeInfo = function() return { name = "Test Satchel", relativeDifficulty = 0, learned = true } end,
    GetRecipeSchematic = function()
      return { outputItemID = SACK, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {
        { reagents = { { itemID = CLOTH } }, quantityRequired = 4 }, { reagents = { { itemID = THREAD } }, quantityRequired = 1 } } }
    end,
  }
  local ok, err = pcall(function()
    local first = C.quoteFor(990001)
    T.eq(first.cost, 90)
    for i = 1, 50 do ns:InvalidateItem(80000 + i) end   -- other items' prices, all in one moment
    T.ok(C.quoteFor(990001) == first, "kept, not worked out again")
    market()[CLOTH] = { m = 20, q = 100, t = time() }
    ns:InvalidateItem(CLOTH)
    T.eq(C.quoteFor(990001).cost, 90, "still the kept one a moment later")
    S.now = S.now + C.PRICE_WAIT
    T.eq(C.quoteFor(990001).cost, 130, "the new price after the wait")
    S.now = S.now + 60
    market()[CLOTH] = { m = 30, q = 100, t = time() }
    ns:InvalidateItem(CLOTH)
    T.eq(C.quoteFor(990001).cost, 170, "at once when nothing changed for a while")
    local kept = C.quoteFor(990001)
    C.forgetQuotes()
    T.ok(C.quoteFor(990001) ~= kept, "a skill point or a new recipe: again at once")
  end)
  C_TradeSkillUI = old
  if not ok then error(err, 0) end
end)

T.test("Profession window: a window another addon has hidden is left alone", function()
  local function window(alpha, scale) return { GetAlpha = function() return alpha end, GetScale = function() return scale end } end
  local hidden = ns._craftTest.concealed
  T.eq(hidden(window(1, 1)), false)
  T.eq(hidden(window(1, 0.6)), false, "a small window is still a window")
  T.eq(hidden(window(0, 1)), true, "see-through")
  T.eq(hidden(window(1, 0.01)), true, "shrunk to a dot")
end)

T.test("Recipe capture: a bag change asks the game about no recipe once two looks agree", function()
  fresh()
  local old, oldRefresh = C_TradeSkillUI, ns.RefreshUI
  ns.RefreshUI = function() end
  local asked, rank = 0, 100
  C_TradeSkillUI = {
    GetBaseProfessionInfo = function() return { professionName = "Testcraft", professionID = 999, skillLevel = rank, maxSkillLevel = 300 } end,
    GetAllRecipeIDs = function() return { 990011, 990012 } end,
    GetRecipeInfo = function() asked = asked + 1; return { name = "Test Satchel", relativeDifficulty = 0, learned = true } end,
    GetRecipeSchematic = function() return { outputItemID = SACK, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {} } end,
  }
  local ok, err = pcall(function()
    ns:CaptureTradeSkill()
    ns:CaptureTradeSkill()
    local before = asked
    T.ok(before > 0)
    ns:CaptureTradeSkill()
    T.eq(asked, before, "nothing asked")
    rank = 101
    ns:CaptureTradeSkill()
    T.ok(asked > before, "a skill point: looked at again")
    T.eq(ns:GetChar().profs.Testcraft.rank, 101)
  end)
  C_TradeSkillUI, ns.RefreshUI = old, oldRefresh
  if not ok then error(err, 0) end
end)

-- Codex reviews, November 30 to December 7.
local PARTA, PARTB, MADE = 72731, 72732, 72733
local function twoParts()
  fresh()
  for id, name in pairs({ [PARTA] = "Test Part A", [PARTB] = "Test Part B", [MADE] = "Test Machine" }) do
    S.items[id] = { name = name, sell = id == MADE and 110 or 0, stack = 20 }
  end
  ns.db.vendorSell[MADE] = 110
  ns.db.chars.x = { name = "Crafter Person", profs = { Engineering = { recipes = {
    [21] = { n = "Test Part A", out = PARTA, oq = 1, r = { { FIBER, 1 } } },
    [22] = { n = "Test Part B", out = PARTB, oq = 1, r = { { FIBER, 1 } } } } } } }
  ns:ForgetRecipeIndex()
end

T.test("Profession window: one cheap listing isn't counted for two materials", function()
  twoParts()
  market()[PARTA] = { m = 1000, q = 10, t = time() }
  market()[PARTB] = { m = 1000, q = 10, t = time() }
  market()[FIBER] = { m = 1, q = 11, l = "1:1,100:11", t = time() }
  ns:InvalidateValues(true)
  local q = ns:RecipeQuote({ r = { { PARTA, 1 }, { PARTB, 1 } }, oq = 1, out = MADE, d = 3 }, { makeMats = true })
  T.eq(q.cost, 101, "one fiber at 1c, the next at 100c")
  T.eq(q.mats[1].cost + q.mats[2].cost, 101, "shared out over the two")
  T.eq(q.mats[1].made, 1); T.eq(q.mats[2].made, 1)
  T.eq(q.profit, 9)
end)

T.test("Profession window: one material without a price leaves the others their cost", function()
  fresh()
  market()[THREAD] = nil
  ns:InvalidateValues(true)
  local q = ns:RecipeQuote(SATCHEL)
  T.eq(q.missing, THREAD); T.eq(q.cost, nil)
  T.eq(q.mats[1].cost, 40); T.eq(q.mats[2].cost, nil)
end)

local function lines(list)
  local out = {}
  for _, e in ipairs(list.items) do out[#out + 1] = ("%d %s %d"):format(e.id, e.mode or "buy", e.qty or 1) end
  table.sort(out)
  return table.concat(out, ", ")
end

T.test("Profession window: part bought, part made goes on the list as both, again and again", function()
  twoParts()
  market()[PARTA] = { m = 1, q = 11, l = "1:1,1000:11", t = time() }
  market()[FIBER] = { m = 100, q = 50, t = time() }
  ns:InvalidateValues(true)
  local recipe = { r = { { PARTA, 2 } }, oq = 1, out = MADE, d = 3, n = "Test Machine" }
  local q = ns:RecipeQuote(recipe, { makeMats = true })
  T.eq(q.cost, 101); T.eq(q.mats[1].bought, 1); T.eq(q.mats[1].made, 1)
  local list = ns:CraftToShoppingList(MADE, 1, nil, recipe, q)
  local both = ("%d buy 1, %d craft 1"):format(PARTA, PARTA)
  T.eq(lines(list), both)
  local mats = ns:ListMaterials(list)
  T.eq(#mats, 1); T.eq(mats[1].id, FIBER); T.eq(mats[1].need, 1, "fiber for the one that's made")
  -- Shared as text and read back: still both lines.
  local ok = ns:ImportShoppingLists(ns:ExportShoppingList(list))
  T.ok(ok)
  local lists = ns:ShoppingLists()
  T.eq(lines(lists[#lists]), both, "imported")
  -- Everything bought, then one more craft: one more of each is wanted.
  list.on = true
  ns:NoteListPurchase(PARTA, 1); ns:NoteListPurchase(FIBER, 1)
  ns:ListMaterials(list)
  for _, e in ipairs(list.items) do T.ok(ns:ItemDone(e, list), "done") end
  T.eq(ns:CraftToShoppingList(MADE, 1, list, recipe, q), list, "the same list again")
  T.eq(lines(list), ("%d buy 2, %d craft 2"):format(PARTA, PARTA))
  for _, e in ipairs(list.items) do
    T.ok(not ns:ItemDone(e, list), "open again")
    if e.mode ~= "craft" then T.eq(e.bought, 1, "what was bought still counts") end
  end
  mats = ns:ListMaterials(list)
  T.eq(mats[1].need, 2); T.eq(mats[1].buy, 1, "one fiber more")
end)

T.test("Profession window: a list that makes the material out of this very item is refused", function()
  twoParts()
  ns.db.chars.x.profs.Engineering.recipes[21].r = { { MADE, 1 } }
  ns:ForgetRecipeIndex()
  local list = ns:NewShoppingList("Circle")
  list.items[1] = { id = PARTA, mode = "craft", qty = 1 }
  market()[PARTA] = { m = 1, q = 10, t = time() }
  ns:InvalidateValues(true)
  local recipe = { r = { { PARTA, 1 } }, oq = 1, out = MADE, d = 3 }
  local got, err = ns:CraftToShoppingList(MADE, 1, list, recipe, ns:RecipeQuote(recipe))
  T.eq(got, nil); T.ok(err); T.eq(#list.items, 1)
end)

T.test("Recipe capture: recipes the game hasn't got ready yet are waited for", function()
  fresh()
  wipe(S.timers)
  local old, oldRefresh = C_TradeSkillUI, ns.RefreshUI
  ns.RefreshUI = function() end
  local asked, ready, mats = 0, { [990021] = true }, { [990021] = true, [990022] = true }
  C_TradeSkillUI = {
    GetBaseProfessionInfo = function() return { professionName = "Waitcraft", professionID = 998, skillLevel = 100, maxSkillLevel = 300 } end,
    GetAllRecipeIDs = function() return { 990021, 990022 } end,
    GetRecipeInfo = function(id) asked = asked + 1; return ready[id] and { name = "Wait " .. id, relativeDifficulty = 0, learned = true } or nil end,
    GetRecipeSchematic = function(id)
      return mats[id] and { outputItemID = SACK, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {
        { reagents = { { itemID = CLOTH } }, quantityRequired = 4 } } } or nil
    end,
  }
  local ok, err = pcall(function()
    local profs = ns:GetChar().profs
    profs.Waitcraft = { recipes = { [990022] = { n = "Saved before", r = { { CLOTH, 4 } } } } }
    for _ = 1, 3 do ns:CaptureTradeSkill() end
    T.ok(profs.Waitcraft.recipes[990021], "the ready one is saved")
    T.eq(profs.Waitcraft.recipes[990022].n, "Saved before", "the other keeps what was saved")
    asked = 0
    ns:CaptureTradeSkill()
    T.eq(asked, 1, "only the missing one is asked about")
    ready[990022], mats[990022] = true, nil
    ns:CaptureTradeSkill()
    T.eq(#profs.Waitcraft.recipes[990022].r, 1, "known, its materials not yet: the saved ones stay")
    mats[990022] = true
    ns:CaptureTradeSkill(); ns:CaptureTradeSkill()
    T.eq(profs.Waitcraft.recipes[990022].n, "Wait 990022", "all there: read from the game")
    T.eq(profs.Waitcraft.recipeCount, 2)
    ns:CaptureTradeSkill()
    asked = 0
    ns:CaptureTradeSkill()
    T.eq(asked, 0, "and then nothing more is asked")
    T.ok(T.runTimers() < 50, "our own looks end")
  end)
  C_TradeSkillUI, ns.RefreshUI = old, oldRefresh
  if not ok then error(err, 0) end
end)

T.test("Profession window: a hidden recipe name isn't looked into", function()
  fresh()
  local real = issecretvalue
  issecretvalue = function(v) return v == "Hidden Recipe" end
  local ok, li = pcall(function() return ns:RecipeLearnInfo(nil, "Hidden Recipe") end)
  issecretvalue = real
  assert(ok, li)
  T.eq(li.source, nil); T.eq(li.item, nil)
end)

-- A window with its strip of tabs: frames with a place on the screen and a parent.
local function screen()
  local function frame(parent, left, top, w, h)
    local f = { kids = {}, parent = parent, left = left, top = top, w = w, h = h, shown = true }
    function f:GetChildren() return unpack(self.kids) end
    function f:GetNumChildren() return #self.kids end
    function f:GetParent() return self.parent end
    function f:GetLeft() return self.left end
    function f:GetTop() return self.top end
    function f:GetBottom() return self.top - self.h end
    function f:GetRight() return self.left + self.w end
    function f:GetWidth() return self.w end
    function f:GetHeight() return self.h end
    function f:IsShown() return self.shown end
    f.IsVisible = f.IsShown
    function f:GetName() return nil end
    function f:SetSize(a, b) self.w, self.h = a, b end
    function f:GetNumPoints() return self.point and 1 or 0 end
    function f:ClearAllPoints() self.point = nil end
    function f:SetPoint(_, rel, _, x, y) self.point = { rel, x, y }; self.left, self.top = rel.left + x, rel.top + y end
    function f:GetPoint() return "TOPLEFT", self.parent end
    function f:GetRegions() end
    if parent then parent.kids[#parent.kids + 1] = f end
    return f
  end
  local pf = frame(nil, 100, 700, 700, 600)
  local bar = frame(pf, 800, 700, 1, 600)
  bar.Tabs, bar.selTab = {}, 0
  pf.ProfessionsOverviewTab = frame(bar, 800, 650, 36, 36)
  pf.Professions1Tab = frame(bar, 800, 602, 36, 36)
  local coin = frame(bar, 0, 0, 36, 36)
  bar.Tabs[3] = coin
  return pf, bar, coin, frame
end
local function onScreen(fn)
  local C = ns._craftTest
  local realPf, realBar, realUI = ProfessionsFrame, ProfessionsFrameTabSideBar, UIParent
  local pf, bar, coin, frame = screen()
  ProfessionsFrame, ProfessionsFrameTabSideBar, UIParent = pf, bar, frame(nil, 0, 1000, 1900, 1000)
  C.setTab(coin)
  wipe(S.timers)
  local ok, err = pcall(fn, C, pf, bar, coin, frame)
  C.setTab(nil)
  ProfessionsFrame, ProfessionsFrameTabSideBar, UIParent = realPf, realBar, realUI
  wipe(S.timers)
  assert(ok, err)
end

T.test("Profession window: the coin stands above the game's tabs, and not over another addon's", function()
  onScreen(function(C, _, bar, coin)
    C.placeTab(bar, true)
    T.eq(coin.top, 694, "above the top tab")
    T.eq(coin.left, 800)
  end)
  -- Its left edge is well left of the column, but it lies over it.
  onScreen(function(C, pf, bar, coin, frame)
    frame(pf, 785, 694, 36, 36)
    C.placeTab(bar, true)
    T.eq(coin.top, 602 - 48, "under the game's tabs instead")
  end)
  -- A few pixels over the edge (the window's own buttons) don't count.
  onScreen(function(C, pf, bar, coin, frame)
    frame(pf, 780, 694, 24, 24)
    C.placeTab(bar, true)
    T.eq(coin.top, 694)
  end)
  -- Higher than the strip's top, as the coin itself may be.
  onScreen(function(C, pf, bar, coin, frame)
    pf.ProfessionsOverviewTab.top, pf.Professions1Tab.top = 662, 614
    frame(pf, 800, 706, 36, 36)
    C.placeTab(bar, true)
    T.eq(coin.top, 614 - 48)
  end)
  -- Inside another frame on the strip.
  onScreen(function(C, _, bar, coin, frame)
    frame(frame(bar, 800, 700, 1, 600), 800, 694, 36, 36)
    C.placeTab(bar, true)
    T.eq(coin.top, 602 - 48)
  end)
end)

T.test("Profession window: a tab another addon adds or shows later moves the coin", function()
  onScreen(function(C, pf, bar, coin, frame)
    C.watchTab()
    T.eq(coin.top, 694)
    local late = frame(pf, 800, 694, 36, 36)
    C.watchTab(); T.runTimers()
    T.eq(coin.top, 554, "added: seen at the next look")
    late.shown = false
    S.now = S.now + 5
    C.watchTab(); T.runTimers()
    T.eq(coin.top, 694, "hidden again: seen within a few seconds")
    late.shown = true
    C.watchTab(); T.runTimers()
    T.eq(coin.top, 694, "not looked for every second")
    S.now = S.now + 5
    C.watchTab(); T.runTimers()
    T.eq(coin.top, 554)
  end)
end)

-- Codex review, December 7: the material without an item was left out, so the craft looked free.
T.test("Recipe capture: a recipe with one material not there yet isn't saved or priced", function()
  fresh()
  wipe(S.timers)
  local old, oldRefresh = C_TradeSkillUI, ns.RefreshUI
  ns.RefreshUI = function() end
  local slot, asked = { reagents = {}, quantityRequired = 4 }, 0
  C_TradeSkillUI = {
    GetBaseProfessionInfo = function() return { professionName = "Partcraft", professionID = 997, skillLevel = 100, maxSkillLevel = 300 } end,
    GetAllRecipeIDs = function() return { 990031 } end,
    GetRecipeInfo = function() asked = asked + 1; return { name = "Part recipe", relativeDifficulty = 0, learned = true } end,
    GetRecipeSchematic = function() return { outputItemID = SACK, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = { slot } } end,
  }
  local ok, err = pcall(function()
    local rec, ready = ns:ReadRecipe(990031, { name = "Part recipe" })
    T.eq(#rec.r, 0); T.eq(ready, false)
    for _ = 1, 3 do ns:CaptureTradeSkill() end
    local prof = ns:GetChar().profs.Partcraft
    T.eq(prof.recipes[990031], nil, "left out until it's whole")
    asked = 0
    ns:CaptureTradeSkill()
    T.eq(asked, 0, "only its materials are asked about")
    slot.reagents[1] = { itemID = CLOTH }
    ns:CaptureTradeSkill()
    T.eq(prof.recipes[990031].r[1][1], CLOTH); T.eq(prof.recipes[990031].r[1][2], 4)
    T.eq(prof.recipeCount, 1)
    T.eq(select(2, ns:ReadRecipe(990031, { name = "Part recipe" })), true)
    T.ok(T.runTimers() < 50, "our own looks end")
  end)
  C_TradeSkillUI, ns.RefreshUI = old, oldRefresh
  if not ok then error(err, 0) end
end)

-- A player, December 8: auction house and vendor profit side by side, to sort by either.
T.test("Most profit: auction house and vendor profit, each on its own", function()
  fresh()
  local q = ns:RecipeQuote(SATCHEL)
  T.eq(q.ahProfit, q.ah - 90); T.eq(q.vendorProfit, 100 - 90)
  local two = ns:RecipeQuote({ r = SATCHEL.r, oq = 2, out = SACK, d = 0 })
  T.eq(two.vendorProfit, 2 * 100 - 90, "for all one craft makes")
  local a, v = ns.CraftSideTexts(q, true)
  T.ok(a:find("7fd39c", 1, true), "the better one in color"); T.ok(v:find("8c8c8c", 1, true), "the other gray")
  a, v = ns.CraftSideTexts({ vendorProfit = 5 }, true)
  T.ok(a:find("-", 1, true) and not a:find("+", 1, true), "no auction house price"); T.ok(v:find("+", 1, true))
  a, v = ns.CraftSideTexts({ missing = 1 }, true)
  T.ok(a:find("?", 1, true) and v:find("?", 1, true))
end)

T.test("Most profit: sorted by either column, and only profitable goes by the same", function()
  local function row(n, best, ah, vendor, learned) return { rec = { n = n, learned = learned }, q = { profit = best, ahProfit = ah, vendorProfit = vendor } } end
  -- (As the list comes: the best way first.)
  local list = { row("A", 90, 90, -5), row("B", 60, 10, 60), row("C", 40, nil, 40), row("D", 30, 30, nil, false), row("E", -5, -9, -5), row("F") }
  local function names(...)
    local out = {}
    for _, e in ipairs(ns.CraftListRows(list, ...)) do out[#out + 1] = e.rec.n end
    return table.concat(out)
  end
  T.eq(names("all", false, "best"), "ABCDEF")
  T.eq(names("all", false, "ah"), "ADBECF", "no price at the end, best first")
  T.eq(names("all", false, "vendor"), "BCAEDF")
  T.eq(names("known", true, "best"), "ABC")
  T.eq(names("known", true, "ah"), "AB")
  T.eq(names("known", true, "vendor"), "BC")
end)

-- Codex review, December 12: after a hotfix the recipe was put right, but the panel worked its
-- quote out again from the materials it had kept, the old ones.
T.test("Profession window: new materials from the game count at once", function()
  fresh()
  local C = ns._craftTest
  local old, cloth = C_TradeSkillUI, 4
  C_TradeSkillUI = {
    GetRecipeInfo = function() return { name = "Test Satchel", relativeDifficulty = 0, learned = true } end,
    GetRecipeSchematic = function()
      return { outputItemID = SACK, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {
        { reagents = { { itemID = CLOTH } }, quantityRequired = cloth }, { reagents = { { itemID = THREAD } }, quantityRequired = 1 } } }
    end,
  }
  local ok, err = pcall(function()
    T.eq(C.quoteFor(990002).cost, 90)
    cloth = 2
    ns.recipeBookStamp = (ns.recipeBookStamp or 0) + 1   -- (what RecipeCheck.lua does when recipes change)
    T.eq(C.quoteFor(990002).cost, 70, "2 cloth, not 4, without waiting")
  end)
  C_TradeSkillUI = old
  if not ok then error(err, 0) end
end)
