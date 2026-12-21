-- RecipeCheck.lua: recipes after a hotfix (Frank, December 8: Blizzard changed the materials
-- of 191 recipes, and saved recipes kept the old ones).
local T = ...
local ns, S = T.ns, T.S
local C = ns._recipeCheckTest

local BAG = 18405   -- Runecloth Bag: its dyes went on December 8
local OLD = { { 14048, 5 }, { 8170, 2 }, { 14341, 1 }, { 249430, 4 }, { 249409, 2 } }
local NEW = "14048:5,14341:1,8170:2"
local function copy(r) local out = {}; for i, m in ipairs(r) do out[i] = { m[1], m[2] } end; return out end

T.test("Recipes: the hotfix file's rows are whole, and no old list is also the new one", function()
  local n = 0
  for id, t in pairs(ns.FOREVER_RECIPE_FIXES) do
    n = n + 1
    T.ok(type(id) == "number" and #t >= 2, "row " .. tostring(id))
    local seen = {}
    for _, text in ipairs(t) do
      T.ok(text:find("^%d+:[1-9]%d*[,%d:]*$"), text)
      local r = {}
      for item, q in text:gmatch("(%d+):(%d+)") do r[#r + 1] = { tonumber(item), tonumber(q) } end
      local key = ns.RecipeMatsKey(r)
      T.eq(seen[key], nil, "twice: " .. id); seen[key] = true
    end
  end
  T.eq(n, 200)
end)

T.test("Recipes: the built-in list gets the new materials, whole", function()
  local data = {}
  assert(loadfile("ForeverCrafts.lua"))("ForeverLedger", data)
  local was = ns.FOREVER_CRAFTS
  ns.FOREVER_CRAFTS = data.FOREVER_CRAFTS
  local n, bag = ns.FixRecipeCatalog(), nil
  for _, c in ipairs(data.FOREVER_CRAFTS) do if c.id == BAG then bag = c end end
  local again = ns.FixRecipeCatalog()
  ns.FOREVER_CRAFTS = was
  T.eq(n, 185, "every changed recipe in the list")
  T.eq(again, 0, "once is enough")
  T.eq(ns.RecipeMatsKey(bag.r), NEW)
end)

T.test("Recipes: saved ones from before the hotfix are put right, others left alone", function()
  T.resetDB(); C.forget()
  ns.db.chars.x = { name = "Sewer Person", profs = { Tailoring = { recipes = { [BAG] = { n = "Runecloth Bag", r = copy(OLD) } } } } }
  ns.db.recipeBook.Tailoring = {
    [BAG] = { n = "Runecloth Bag", r = { OLD[5], OLD[1], OLD[3], OLD[2], OLD[4] } },   -- (in another order)
    [5] = { n = "Other", r = { { 14048, 5 } } },
  }
  local stamp = ns.recipeBookStamp or 0
  T.eq(ns:FixSavedRecipes(ns.db), 2)
  T.eq(ns.RecipeMatsKey(ns.db.chars.x.profs.Tailoring.recipes[BAG].r), NEW)
  T.eq(ns.RecipeMatsKey(ns.db.recipeBook.Tailoring[BAG].r), NEW)
  T.eq(ns.RecipeMatsKey(ns.db.recipeBook.Tailoring[5].r), "14048:5")
  T.ok(ns.recipeBookStamp > stamp, "lists made from recipes are made again")
  T.eq(ns:FixSavedRecipes(ns.db), 0)
  -- Something newer read from the game stays.
  ns.db.recipeBook.Tailoring[BAG].r = { { 14048, 3 } }
  T.eq(ns:FixSavedRecipes(ns.db), 0)
end)

T.test("Recipes: a material cut to zero isn't a material", function()
  local mats, ready = ns.ReadSchematic({ reagentSlotSchematics = {
    { reagents = { { itemID = 4305 } }, quantityRequired = 6 }, { reagents = { { itemID = 11082 } }, quantityRequired = 0 } } })
  T.eq(#mats, 1); T.eq(mats[1][1], 4305); T.eq(ready, true)
end)

T.test("Recipes: the game's own materials replace saved and built-in ones; no answer changes nothing", function()
  T.resetDB(); C.forget()
  wipe(S.timers)
  local old, oldF, oldRefresh = C_TradeSkillUI, ns.FOREVER_CRAFTS, ns.RefreshUI
  ns.RefreshUI = function() end
  local asked, known = 0, { [501] = { { 70001, 2 } } }
  C_TradeSkillUI = { GetRecipeSchematic = function(id)
    asked = asked + 1
    local k = known[id]
    if not k then return id == 503 and {} or nil end
    local slots = {}
    for i, m in ipairs(k) do slots[i] = { reagents = { { itemID = m[1] } }, quantityRequired = m[2] } end
    return { reagentSlotSchematics = slots }
  end }
  ns.FOREVER_CRAFTS = { { id = 501, prof = "Testing", out = 70009, r = { { 70001, 9 } } }, { id = 503, prof = "Testing", out = 70008, r = { { 70001, 4 } } } }
  ns.db.recipeBook.Testing = { [501] = { n = "One", r = { { 70001, 9 } } }, [502] = { n = "Two", r = { { 70001, 7 } } } }
  local ok, err = pcall(function()
    ns:CheckRecipes(); T.runTimers()
    local book = ns.db.recipeBook.Testing
    T.eq(book[501].r[1][2], 2); T.eq(ns.FOREVER_CRAFTS[1].r[1][2], 2)
    T.eq(book[502].r[1][2], 7, "no answer: as it was"); T.eq(ns.FOREVER_CRAFTS[2].r[1][2], 4, "an empty answer: as it was")
    T.eq(asked, 3, "each recipe once")
    -- The profession window opens: only what the game couldn't say is asked again.
    known[502] = { { 70001, 3 }, { 70002, 1 } }
    ns:CheckRecipes({ 501, 502 }); T.runTimers()
    T.eq(asked, 4); T.eq(#book[502].r, 2)
    ns:CheckRecipes({ 501, 502 }); T.runTimers()
    T.eq(asked, 4, "once a session")
    -- A sync partner's older copy of it is put right from what the game said.
    ns.db.chars.y = { name = "Partner Person", profs = { Testing = { recipes = { [501] = { n = "One", r = { { 70001, 9 } } } } } } }
    T.eq(ns:FixSavedRecipes(ns.db), 1)
    T.eq(ns.db.chars.y.profs.Testing.recipes[501].r[1][2], 2)
    T.ok(ns.RecipeCheckReport():find("4 asked, 2 answered, 2 had other materials", 1, true), ns.RecipeCheckReport())
  end)
  C_TradeSkillUI, ns.FOREVER_CRAFTS, ns.RefreshUI = old, oldF, oldRefresh
  C.forget(); wipe(S.timers)
  if not ok then error(err, 0) end
end)

-- Codex review, December 12: three ways an older list of materials could stay or come back.
local function gameStub(known, asked)
  return { GetRecipeSchematic = function(id)
    asked[#asked + 1] = id
    local k = known[id]
    if not k then return nil end
    local slots = {}
    for i, m in ipairs(k) do slots[i] = { reagents = { { itemID = m[1] } }, quantityRequired = m[2] } end
    return { reagentSlotSchematics = slots }
  end }
end
local function withGame(known, asked, fn, slow)
  T.resetDB(); C.forget(); wipe(S.timers)
  local old, oldF, oldRefresh, realClock = C_TradeSkillUI, ns.FOREVER_CRAFTS, ns.RefreshUI, debugprofilestop
  ns.RefreshUI = function() end
  ns.FOREVER_CRAFTS = {}
  C_TradeSkillUI = gameStub(known, asked)
  if slow then local ms = 0; debugprofilestop = function() ms = ms + 10; return ms end end   -- (a pause at every chance)
  local ok, err = pcall(fn)
  C_TradeSkillUI, ns.FOREVER_CRAFTS, ns.RefreshUI, debugprofilestop = old, oldF, oldRefresh, realClock
  C.forget(); wipe(S.timers)
  if not ok then error(err, 0) end
end

T.test("Recipes: a sync while the game check runs gets the game's materials too", function()
  local asked = {}
  withGame({ [501] = { { 70001, 2 } } }, asked, function()
    ns.db.chars.x = { name = "Me Person", profs = { Testing = { recipes = { [501] = { n = "One", r = { { 70001, 9 } } } } } } }
    ns:CheckRecipes({ 501 })
    -- (paused: a newer copy from a partner takes the old one's place)
    ns.db.chars.x.profs.Testing.recipes[501] = { n = "One", r = { { 70001, 7 } } }
    T.runTimers()
    T.eq(ns.db.chars.x.profs.Testing.recipes[501].r[1][2], 2, "the record there now, not the one replaced")
  end, true)
end)

T.test("Recipes: a newer reading from the game wins over one from earlier in the session", function()
  local asked = {}
  local known = { [501] = { { 70001, 4 } } }
  withGame(known, asked, function()
    ns:CheckRecipes({ 501 }); T.runTimers()
    known[501] = { { 70001, 2 } }
    local rec, ready = ns:ReadRecipe(501, { name = "One" })   -- (the profession window reads it)
    T.ok(ready); T.eq(rec.r[1][2], 2)
    ns.db.chars.y = { name = "Partner Person", profs = { Testing = { recipes = { [501] = { n = "One", r = { { 70001, 4 } } } } } } }
    ns:FixSavedRecipes(ns.db)
    T.eq(ns.db.chars.y.profs.Testing.recipes[501].r[1][2], 2, "not the 4 asked earlier")
  end)
end)

T.test("Recipes: asking for every recipe during a profession's check isn't lost", function()
  local asked = {}
  withGame({ [501] = { { 70001, 2 } }, [502] = { { 70001, 3 } } }, asked, function()
    ns.db.recipeBook.Testing = { [501] = { n = "One", r = { { 70001, 9 } } }, [502] = { n = "Two", r = { { 70001, 9 } } } }
    ns:CheckRecipes({ 501 })
    ns:CheckRecipes()   -- (the login check, while the profession's runs)
    T.runTimers()
    T.eq(ns.db.recipeBook.Testing[502].r[1][2], 3, "the full check ran after")
  end, true)
end)
