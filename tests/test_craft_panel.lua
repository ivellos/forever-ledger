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
