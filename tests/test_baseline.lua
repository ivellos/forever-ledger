-- Starting prices (Baseline.lua, issue #53): the bundled usual prices, read only where the
-- player's own scans have nothing.
local T = ...
local ns = T.ns
local ID, OTHER = 2589, 2592
local KEY = "us|normal|Alliance"

local function b36(n)
  local d, s = "0123456789abcdefghijklmnopqrstuvwxyz", ""
  repeat local r = n % 36; s = d:sub(r + 1, r + 1) .. s; n = math.floor(n / 36) until n == 0
  return s
end
-- Linen Cloth (the first step is its ID): cheapest 10, typical 12, 300 listed; then Wool
-- Cloth (a step of 3): typical left out (= cheapest 50), listed left out (none).
local PACKED = ("%s.%s.%s.%s,%s.%s..,"):format(b36(ID), b36(10), b36(12), b36(300), b36(OTHER - ID), b36(50))

local function withData(fn, made, packed)
  local oldData, oldMarket = ns.BASELINE_DATA, ns.BaselineMarket
  ns.BASELINE_DATA = { made = made or 1789000000, markets = { [KEY] = { days = 14, d = packed or PACKED } } }
  ns.BaselineMarket = function() return KEY end
  local ok, err = pcall(fn)
  ns.BASELINE_DATA, ns.BaselineMarket = oldData, oldMarket
  ns.db.settings.startPrices = true
  if not ok then error(err, 0) end
end

T.test("Parse: steps, a typical left out, listed left out", function()
  local p = ns.ParseBaseline(PACKED)
  T.eq(p.n, 2)
  T.eq(p.m[ID], 10); T.eq(p.a[ID], 12); T.eq(p.q[ID], 300)
  T.eq(p.m[OTHER], 50); T.eq(p.a[OTHER], 50, "typical = cheapest"); T.eq(p.q[OTHER], 0)
  T.eq(ns.ParseBaseline("").n, 0)
  T.eq(ns.ParseBaseline(nil).n, 0)
end)

T.test("Realm type from the realm name", function()
  T.eq(ns.BaselineRealmType("PvE"), "normal")
  T.eq(ns.BaselineRealmType("PvP"), "pvp")
  T.eq(ns.BaselineRealmType("RP-PvP"), "rppvp")
  T.eq(ns.BaselineRealmType("RP"), "rp")
  T.eq(ns.BaselineRealmType("Classic Beta PvE 2"), nil)
  T.eq(ns.BaselineRealmType(nil), nil)
  T.eq(ns.BaselineKey("us", "normal", "Alliance"), KEY)
  T.eq(ns.BaselineKey(nil, "normal", "Alliance"), nil)
end)

T.test("Region from the game", function()
  local old = GetCurrentRegion
  GetCurrentRegion = function() return 3 end
  T.eq(ns.BaselineRegion(), "eu")
  GetCurrentRegion = function() return 2 end
  T.eq(ns.BaselineRegion(), nil, "no data for Korea")
  GetCurrentRegion = nil
  T.eq(ns.BaselineRegion(), nil)
  GetCurrentRegion = old
end)

T.test("A starting price: typical, cheapest, listed, days; off by setting", function()
  T.resetDB()
  withData(function()
    local typical, cheapest, listed, days, made = ns:BaselinePrice(ID)
    T.eq(typical, 12); T.eq(cheapest, 10); T.eq(listed, 300); T.eq(days, 14); T.eq(made, 1789000000)
    T.eq(ns:BaselinePrice(99999), nil, "not listed anywhere")
    T.eq(ns:BaselinePrice(ID, "eu|normal|Alliance"), nil, "another market")
    ns.db.settings.startPrices = false
    T.eq(ns:BaselinePrice(ID), nil, "turned off")
  end)
end)

T.test("GetPrice: a starting price only when this market has no record", function()
  T.resetDB()
  withData(function()
    local p, src, when = ns:GetPrice(ID)
    T.eq(p, 12); T.eq(src, "starting price"); T.eq(when, 1789000000)
    ns.db.prices[ns.MarketKey()] = { [ID] = { none = true, t = T.S.now } }
    T.eq((ns:GetPrice(ID)), nil, "our scan saw none listed")
    ns.db.prices[ns.MarketKey()] = { [ID] = { m = 20, t = 1 } }
    T.eq((ns:GetPrice(ID)), 20, "our own (old) scan")
    ns.db.prices[ns.MarketKey()] = {}
    ns.db.settings.source = "own"
    T.eq((ns:GetPrice(ID)), nil, "own scans only")
  end)
end)

T.test("Deals: the starting price stands in for too few days of our own", function()
  T.resetDB()
  ns.db.settings.dealHistory = "local"
  withData(function()
    local usual, basis = ns:DealUsualPrice(ID)
    T.eq(usual, 12); T.eq(basis, "starting")
    local st = ns:BaselineStats(ID)
    T.eq(st.usual, 12); T.eq(st.low, 10); T.eq(st.listed, 300); T.eq(st.points, 14); T.ok(st.starting)
    ns.db.settings.startPrices = false
    T.eq(ns:DealUsualPrice(ID), nil)
  end)
end)

-- What says to buy, craft or list needs a price seen on the auction house, even when the file
-- was made this minute (Codex review, December 6).
local MAT, EXTRA, OUT = 89101, 89102, 89103
local function scanned(id, p)
  ns.db.prices[ns.MarketKey()] = ns.db.prices[ns.MarketKey()] or {}
  ns.db.prices[ns.MarketKey()][id] = { m = p, a = p, q = 300, t = T.S.now }
  ns:InvalidateValues(true)
end
local function recipe(mats)
  T.resetDB()
  ns.db.chars[ns.CharKey()] = { name = "Tester", realm = "Testrealm", faction = "Alliance",
    profs = { Tailoring = { rank = 300, recipes = { [9877] = { n = "Test cloak", out = OUT, oq = 1, r = mats } } } } }
  ns:BuildUsageIndex()
  scanned(MAT, 10)
end
local function crafted()
  for _, section in ipairs({ ns:FindShuffles() }) do
    if type(section) == "table" then
      for _, s in ipairs(section) do if s.id == MAT and s.opt and s.opt.kind == "craft" then return s end end
    end
  end
end
local function ahWay(id)
  for _, o in ipairs(ns:Options(id)) do if o.kind == "ah" then return o.value end end
end

T.test("A new file's starting price isn't a price to sell at: no shuffle, limit or suggestion", function()
  recipe({ { MAT, 1 } })
  ns.db.vendorSell[OUT] = 1
  withData(function()
    ns:InvalidateValues(true)
    T.eq((ns:GetPrice(OUT)), 1200)
    T.eq((ns:SeenPrice(OUT)), nil)
    T.ok((ahWay(OUT) or 0) > 900 and ahWay(OUT) < 1000, "the item's own worth: its usual cheapest after the cut")
    T.eq(ns:SellFacts(OUT, false, true).ah, nil, "no suggestion to list it")
    T.eq(crafted(), nil, "no shuffle ending in it")
    T.ok((ns:BuyAtOrBelow(MAT) or 0) < 10, "no buying limit from it")
    scanned(OUT, 1000)
    T.ok(ns:SellFacts(OUT, false, true).ah, "scanned: a suggestion")
    T.ok(crafted(), "scanned: the shuffle")
    T.ok(ns:BuyAtOrBelow(MAT) > 500, "scanned: the limit")
  end, T.S.now, ("%s.%s.%s.%s"):format(b36(OUT), b36(1000), b36(1200), b36(300)))
end)

T.test("A starting price isn't something you can buy at: a material nobody was seen listing", function()
  for _, made in ipairs({ T.S.now, 1789000000 }) do
    recipe({ { MAT, 1 }, { EXTRA, 1 } })
    ns.db.vendorSell[OUT] = 100
    withData(function()
      ns:InvalidateValues(true)
      T.eq((ns:GetPrice(EXTRA)), 5)
      T.eq(crafted(), nil, "its other material was never seen")
      T.eq(ns:BuyAtOrBelow(MAT), nil)
      scanned(EXTRA, 5)
      T.ok(crafted(), "scanned: the shuffle")
    end, made, ("%s.%s.."):format(b36(EXTRA), b36(5)))
  end
  T.resetDB(); ns:BuildUsageIndex(); ns:InvalidateValues(true)
end)

T.test("The /fl api line: bars doubled, so chat doesn't read |n as a new line", function()
  local old = ns.BaselineRegion
  ns.BaselineRegion = function() return "us" end
  local ok, err = pcall(withData, function()
    T.eq(ns.BaselineReport():match("^[^,]+, %d+ items, %d+ days"), "us||normal||Alliance, 2 items, 14 days")
  end)
  ns.BaselineRegion = old
  if not ok then error(err, 0) end
end)

-- What a craft makes counts only once it was seen on the auction house (Codex's
-- recommendation, Frank agreed, December 7): no profit from a starting price, while a
-- vendor's price still gives one and Worth to you still shows it.
T.test("No craft profit from a starting price: profession window, Recipes, price window, tooltip", function()
  local r = { n = "Test cloak", out = OUT, oq = 1, r = { { MAT, 1 } } }
  local function craftLine()
    local found
    local tt = { AddLine = function() end, NumLines = function() return 0 end,
      AddDoubleLine = function(_, l) if tostring(l):find("Craft it", 1, true) then found = true end end }
    ns.TooltipLinesFor(tt, OUT)
    return found
  end
  for _, made in ipairs({ T.S.now, 1789000000 }) do
    recipe({ { MAT, 1 } })
    ns.db.settings.tooltip = true
    if ns.ForgetRecipeIndex then ns:ForgetRecipeIndex() end
    ns.db.vendorSell[OUT] = 100
    withData(function()
      ns:InvalidateValues(true)
      T.ok((ahWay(OUT) or 0) > 900, "Worth to you keeps it")
      T.eq(ns:BestOption(OUT).kind, "ah")
      T.eq(ns:SeenOption(OUT).kind, "vendor")
      local q = ns:RecipeQuote(r)
      T.eq(q.ah, nil); T.eq(q.best, "vendor"); T.eq(q.profit, 90, "the vendor's price still counts")
      local kind, profit = ns._recipesTest.autoType(r, "Tailoring")
      T.eq(profit, 90); T.eq(kind, "shuffle")
      local c = ns:CraftQuote(OUT)
      T.eq(c.cost, 10); T.eq(c.sells, nil); T.eq(c.profit, nil)
      T.eq(craftLine(), nil, "no Craft it line")
      scanned(OUT, 1000)
      T.eq(ns:RecipeQuote(r).best, "ah", "scanned: the auction house")
      T.ok(select(2, ns._recipesTest.autoType(r, "Tailoring")) > 800)
      T.ok(ns:CraftQuote(OUT).profit > 800)
      T.ok(craftLine(), "scanned: Craft it")
    end, made, ("%s.%s.%s.%s"):format(b36(OUT), b36(1000), b36(1200), b36(300)))
  end
  T.resetDB(); ns:BuildUsageIndex(); ns:InvalidateValues(true)
  if ns.ForgetRecipeIndex then ns:ForgetRecipeIndex() end
end)

T.test("The price window: the starting price until our own scans have 3 days, never for a craft", function()
  recipe({ { MAT, 1 } })
  if ns.ForgetRecipeIndex then ns:ForgetRecipeIndex() end
  withData(function()
    ns:InvalidateValues(true)
    local s = ns:ItemPriceSummary(OUT)
    T.eq(s.usual, nil); T.eq(s.startUsual, 1200)
    T.eq(s.craft and s.craft.cost, 10); T.eq(s.craft.profit, nil, "no craft profit from it")
    T.eq(ns:ItemPriceSummary(OUT, 1019).startUsual, nil, "not for one gear version")
    ns.db.settings.startPrices = false
    T.eq(ns:ItemPriceSummary(OUT).startUsual, nil, "turned off")
    ns.db.settings.startPrices = true
    local old = ns.PriceStats
    ns.PriceStats = function() return { points = 3, days = 3, usual = 700, low = 650 } end
    local ok, own = pcall(ns.ItemPriceSummary, ns, OUT)
    ns.PriceStats = old
    T.ok(ok, own)
    T.eq(own.usual, 700); T.eq(own.startUsual, nil, "3 days of our own: ours")
  end, T.S.now, ("%s.%s.%s.%s"):format(b36(OUT), b36(1000), b36(1200), b36(300)))
  T.resetDB(); ns:BuildUsageIndex(); ns:InvalidateValues(true)
  if ns.ForgetRecipeIndex then ns:ForgetRecipeIndex() end
end)
