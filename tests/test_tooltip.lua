-- The tooltip (Tooltip.lua, Frank, November 29): short with Shift for details, each and the
-- whole stack side by side on a stack, and Craft it when one of your characters can make it.
local T = ...
local ns, S = T.ns, T.S

local function market() local k = ns.MarketKey(); ns.db.prices[k] = ns.db.prices[k] or {}; return ns.db.prices[k] end
local step = 0
local function fresh()
  T.resetDB(); step = step + 1; S.now = S.now + step * 1000
  ns.db.settings.tooltip = true
  if ns.ForgetRecipeIndex then ns:ForgetRecipeIndex() end
  ns:InvalidateValues(true)
end
-- A stand-in tooltip that keeps its lines: { left, right }.
local function tip()
  local tt = { lines = {} }
  function tt:AddLine(text) self.lines[#self.lines + 1] = { text or "", "" } end
  function tt:AddDoubleLine(l, r) self.lines[#self.lines + 1] = { l or "", r or "" } end
  function tt:NumLines() return #self.lines end
  return tt
end
local function line(tt, text)
  for _, l in ipairs(tt.lines) do if l[1]:find(text, 1, true) then return l end end
end
local function has(s, part) return s ~= nil and s:find(part, 1, true) ~= nil end

T.test("Tooltip: a stack shows each and the whole stack, the details wait for Shift", function()
  fresh()
  local id = 72601
  S.items[id] = { name = "Test Weave", stack = 20, sell = 10 }
  market()[id] = { m = 100, a = 110, q = 500, t = time() }
  local tt = tip()
  ns.TooltipLinesFor(tt, id, nil, 200)   -- (the game's sell price for 20)
  local head = line(tt, "Auction house")
  T.ok(head and has(head[2], "stack of 20"), "the header says which column is the stack")
  local cheapest = line(tt, "Cheapest")
  T.ok(cheapest and has(cheapest[2], ns.Money(100)) and has(cheapest[2], ns.Money(2000)), "each and the stack")
  local worth = line(tt, "Worth to you")
  T.ok(worth and has(worth[2], " "), "Worth to you for each and the stack")
  T.eq(line(tt, "Average of the cheapest 20"), nil, "the average waits for Shift")
  T.ok(line(tt, "Shift for details"), "says what Shift does")

  local more = tip()
  ns.TooltipLinesFor(more, id, "details", 200)
  local avg = line(more, "Average of the cheapest 20")
  T.ok(avg and has(avg[2], ns.Money(110)) and has(avg[2], ns.Money(2200)), "Shift: the average, each and the stack")
  T.eq(line(more, "Auction house"), nil, "Shift adds only the details")
end)

T.test("Tooltip: one item shows one price, and no stack column", function()
  fresh()
  local id = 72602
  S.items[id] = { name = "Test Ring", stack = 1, sell = 10 }
  market()[id] = { m = 300, q = 3, t = time() }
  local tt = tip()
  ns.TooltipLinesFor(tt, id, nil, 10)
  T.eq(line(tt, "Auction house")[2], "")
  T.eq(line(tt, "Cheapest")[2], ns.Money(300))
end)

T.test("Tooltip: Craft it shows what one of your characters makes on each craft", function()
  fresh()
  local SACK, CLOTH, THREAD = 72611, 72612, 72613
  S.items[SACK] = { name = "Test Satchel", sell = 100 }
  S.items[CLOTH] = { name = "Test Linen", stack = 20 }
  S.items[THREAD] = { name = "Test Thread", stack = 20 }
  ns.db.chars.x = { name = "Crafter Person", profs = { Tailoring = { recipes = {
    [2] = { n = "Test Satchel", out = SACK, oq = 1, r = { { CLOTH, 4 }, { THREAD, 1 } } } } } } }
  market()[CLOTH] = { m = 10, q = 100, t = time() }
  market()[THREAD] = { m = 50, q = 5, t = time() }
  market()[SACK] = { m = 200, q = 5, t = time() }
  ns.db.vendorSell[SACK] = 100
  ns:InvalidateValues(true)
  local tt = tip()
  ns.TooltipLinesFor(tt, SACK)
  local craft = line(tt, "Craft it")
  T.ok(craft and has(craft[1], "Crafter"), "names who makes it")
  T.ok(craft and has(craft[2], "+" .. ns.Money(80)), "sells for 170 after the cut and deposit, materials 90")
  local more = tip()
  ns.TooltipLinesFor(more, SACK, "details")
  T.ok(line(more, "Materials") and has(line(more, "Materials")[2], ns.Money(90)), "Shift: what the materials cost")
end)

T.test("Tooltip: Everything at once shows the details without Shift", function()
  fresh()
  local id = 72621
  S.items[id] = { name = "Test Dust", stack = 20, sell = 5 }
  market()[id] = { m = 40, a = 45, q = 90, t = time() }
  ns.db.settings.tipMode = "all"
  local tt = tip()
  ns.TooltipLinesFor(tt, id)
  T.ok(line(tt, "Average of the cheapest 20"), "Everything at once: the details too")
  T.eq(line(tt, "Shift for details"), nil, "and no Shift hint")
  ns.db.settings.tipMode = "full"
end)

-- Codex review of eff7d51: a stack total is the unrounded value times the stack, not the
-- rounded each times the stack (7.4c each: 20 bring 1s 48c, not 1s 40c).
T.test("Tooltip: a stack's total isn't rounded from each", function()
  fresh()
  local id = 72631
  S.items[id] = { name = "Test Fluff", stack = 20, sell = 1 }
  market()[id] = { m = 7, a = 7.4, q = 500, t = time() }
  local tt = tip()
  ns.TooltipLinesFor(tt, id, "details", 20)
  local avg = line(tt, "Average of the cheapest 20")
  T.ok(avg and has(avg[2], ns.Money(148)), "20 x 7.4c = 1s 48c")
end)

-- Codex review of eff7d51: a recipe is valued by its own materials (not another route to
-- the same item), and found though its item spells the name differently.
T.test("Tooltip: a recipe is valued by what it uses, found by its name in any spelling", function()
  fresh()
  local CLOAK, CHEAP, DEAR, PATTERN = 72641, 72642, 72643, 72644
  S.items[CLOAK] = { name = "Test Cape", sell = 100 }
  S.items[CHEAP] = { name = "Test Scrap", stack = 20 }
  S.items[DEAR] = { name = "Test Silk", stack = 20 }
  S.items[PATTERN] = { name = "Pattern: Test Cape - Fancy", classID = 9 }
  ns.db.chars.x = { name = "Crafter Person", profs = { Tailoring = { rank = 100, recipes = {
    [5] = { n = "Test Cape", out = CLOAK, oq = 1, r = { { CHEAP, 1 } } } } } } }
  ns.db.recipeBook = ns.db.recipeBook or {}
  ns.db.recipeBook.Leatherworking = { [6] = { n = "Test Cape, Fancy", out = CLOAK, oq = 1, r = { { DEAR, 1 } } } }
  market()[CLOAK] = { m = 1000, q = 5, t = time() }
  market()[CHEAP] = { m = 10, q = 50, t = time() }
  market()[DEAR] = { m = 2000, q = 50, t = time() }
  ns.db.vendorSell[CLOAK] = 100
  ns:InvalidateValues(true)
  local oldInstant = rawget(_G, "GetItemInfoInstant")
  _G.GetItemInfoInstant = function(id)
    local i = S.items[id]
    if i then return id, "", "", "", 0, i.classID or 15, 0 end
  end
  local ok, err = pcall(function()
    local tt = tip()
    ns.TooltipLinesFor(tt, PATTERN)
    local makes = line(tt, "Each craft makes")
    local q = ns:CraftQuote(CLOAK, nil, nil, false, { r = { { DEAR, 1 } }, oq = 1 })
    T.ok(q and q.profit < 0, "the fancy cape loses money")
    T.ok(makes and has(makes[2], "-" .. ns.Money(-q.profit)), "the recipe's own loss, not the cheap route's profit")
    T.eq(line(tt, "Pays for itself"), nil, "a losing recipe never pays for itself")
  end)
  _G.GetItemInfoInstant = oldInstant
  ns.db.recipeBook.Leatherworking = nil
  assert(ok, err)
end)

-- Frank's screenshot, November 29: a 265 enchanting formula listed a character at
-- Enchanting 2 under Can learn. Recipes that make no item take Classic's skill by item ID.
T.test("Tooltip: Can learn leaves out characters without the skill", function()
  fresh()
  local FORMULA = 72661
  S.items[FORMULA] = { name = "Formula: Enchant Test - Greater Thing", classID = 9 }
  ns.db.chars.low = { name = "Novice Person", profs = { Enchanting = { rank = 2, recipes = {} } } }
  ns.db.chars.high = { name = "Expert Person", profs = { Enchanting = { rank = 300, recipes = {} } } }
  ns.db.recipeBook = ns.db.recipeBook or {}
  ns.db.recipeBook.Enchanting = { [7] = { n = "Enchant Test - Greater Thing" } }
  local oldClassic = ns.CLASSIC_RECIPES
  ns.CLASSIC_RECIPES = { ["enchant test - greater thing"] = { item = FORMULA, skill = 265 } }
  local oldInstant = rawget(_G, "GetItemInfoInstant")
  _G.GetItemInfoInstant = function(id)
    local i = S.items[id]
    if i then return id, "", "", "", 0, i.classID or 15, 0 end
  end
  local ok, err = pcall(function()
    local tt = tip()
    ns.TooltipLinesFor(tt, FORMULA)
    local can = line(tt, "Can learn")
    T.ok(can and has(can[2], "Expert"), "the one with the skill")
    T.ok(can and not has(can[2], "Novice"), "not the one at 2")
  end)
  _G.GetItemInfoInstant = oldInstant
  ns.CLASSIC_RECIPES = oldClassic
  ns.db.recipeBook.Enchanting = nil
  assert(ok, err)
end)

-- Codex review of f54a338: when Shift's details have a wider stack amount, the short rows
-- above are padded again, so the each column stays lined up.
T.test("Tooltip: wider details pad the short rows again", function()
  fresh()
  local id = 72651
  S.items[id] = { name = "Test Wool", stack = 20, sell = 1 }
  market()[id] = { m = 100, a = 556, q = 500, t = time() }
  local tt = tip()
  function tt:GetName() return "FLTestTip" end
  local oldAdd = tt.AddDoubleLine
  function tt:AddDoubleLine(l, r)
    oldAdd(self, l, r)
    local i, row = #self.lines, self.lines[#self.lines]
    _G["FLTestTipTextRight" .. i] = { SetText = function(_, text) row[2] = text end }
  end
  ns.TooltipLinesFor(tt, id, nil, 20)
  local before = line(tt, "Cheapest")[2]
  ns.TooltipLinesFor(tt, id, "details", 20)
  local after = line(tt, "Cheapest")[2]
  T.ok(has(after, ns.Money(100)) and has(after, ns.Money(2000)), "the amounts stay")
  T.ok(#after >= #before, "padded for the wider column (or the same where widths can't be measured)")
  for i = 1, #tt.lines do _G["FLTestTipTextRight" .. i] = nil end
end)

T.test("Quest items: a quest with no name doesn't ask to load again from inside the game's answer", function()
  local saved, asked = C_QuestLog, 0
  _G.C_QuestLog = {
    GetTitleForQuestID = function() return "" end,
    RequestLoadQuestByID = function(id)
      asked = asked + 1
      if asked < 20 then T.fire("QUEST_DATA_LOAD_RESULT", id, true) end
    end,
  }
  local ok, err = pcall(T.fire, "QUEST_TURNED_IN", 777001)
  _G.C_QuestLog = saved
  if not ok then error(err, 0) end
  T.eq(asked, 1, "requests")
end)
