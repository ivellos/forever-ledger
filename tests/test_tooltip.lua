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
