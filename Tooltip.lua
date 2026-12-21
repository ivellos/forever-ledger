local _, ns = ...

local LR, LG, LB = 0.73, 0.64, 1.0   -- label colour
local clock = debugprofilestop or function() return GetTime() * 1000 end

-- What shows is set in Settings (tester feedback: the tooltip grew long): compact mode
-- shows one line and the rest while Shift is held; each section can be turned off; and
-- "Worth to you" lists only the best few ways.
-- The item on GameTooltip right now, and whether its full lines are already there
-- (compact mode: pressing Shift adds them to the tooltip that's showing).
local shownID, shownFull, shownCopyPrice
local flushed = setmetatable({}, { __mode = "k" })   -- [tooltip] = { width, rows }: its stack column so far
local debugLinks = {}   -- tooltip links already shown in debug

-- Price history while Ctrl is held (ForeverForge has the same; owner, October 3):
-- the range of the cheapest price over the last 14 days, which way it's heading, the
-- usual price this month, how many are usually listed and the lowest price ever seen.
local function historyLines(tt, id)
  local days = ns.PriceHistory and ns:PriceHistory(id) or {}
  if #days == 0 then
    ns:AddTooltipLine(tt, "No price history yet: it builds up with each scan", 0.5, 0.5, 0.5, true)
    return
  end
  -- The range of each day's typical price (the average of the cheapest 20): the very
  -- cheapest swings with one odd listing (owner's test, October 3: Strange Dust showed
  -- "20c to 2s 31c" from a single 20c listing). The lowest ever seen is still below.
  local lo, hi
  for _, d in ipairs(days) do
    lo, hi = math.min(lo or d[3], d[3]), math.max(hi or d[3], d[3])
  end
  ns:AddTooltipLine(tt, "Price history", LR, LG, LB)
  ns:AddTooltipDoubleLine(tt, "  Typical, last " .. #days .. (#days == 1 and " day" or " days"),
    lo == hi and ns.Money(lo) or (ns.Money(lo) .. " to " .. ns.Money(hi)), 0.7, 0.7, 0.7, 1, 1, 1)
  -- Trend: the last 3 days' typical price against the days before them.
  if #days >= 5 then
    local recent, older, rn, pn = 0, 0, 0, 0
    for i, d in ipairs(days) do
      if i > #days - 3 then recent, rn = recent + d[3], rn + 1 else older, pn = older + d[3], pn + 1 end
    end
    local change = older > 0 and (recent / rn) / (older / pn) - 1 or 0
    local text, r, g, b = "steady", 0.7, 0.7, 0.7
    if change >= 0.1 then text, r, g, b = ("rising, %d%% up"):format(change * 100 + 0.5), 0.5, 0.83, 0.61
    elseif change <= -0.1 then text, r, g, b = ("falling, %d%% down"):format(-change * 100 + 0.5), 1, 0.5, 0.4 end
    ns:AddTooltipDoubleLine(tt, "  Trend", text, 0.7, 0.7, 0.7, r, g, b)
  end
  -- (The usual price is in the short part above: Frank's screenshot, November 29.)
  local stats = ns.PriceStats and ns:PriceStats(id, "month")
  if stats then
    if stats.listed then
      ns:AddTooltipDoubleLine(tt, "  Usually listed", tostring(math.floor(stats.listed + 0.5)), 0.7, 0.7, 0.7, 1, 1, 1)
    end
  end
  -- Lowest ever: the all-time record only gets finished days, so today's (and the
  -- recent days' cheapest, and what's listed now) count too (Magic, October 3: "lowest
  -- ever seen 35g" with one listed at 20g).
  local allLow = ns.AllTimePrice and ns:AllTimePrice(id)
  for _, d in ipairs(days) do allLow = math.min(allLow or d[2], d[2]) end
  local rec = (ns.db.prices[ns.MarketKey()] or {})[id]
  if rec and rec.m and not rec.none then allLow = math.min(allLow or rec.m, rec.m) end
  if allLow then ns:AddTooltipDoubleLine(tt, "  Lowest ever seen", ns.Money(allLow), 0.7, 0.7, 0.7, 1, 1, 1) end
end

---------------------------------------------------------------------------
-- Bag value (roadmap, October 4): on a bag, what one slot costs at today's cheapest
-- price (auction house or a vendor), and which bag is the cheapest per slot right now,
-- so you buy the cheapest space first. Plain bags only (not profession bags).
---------------------------------------------------------------------------
local bagSlots = {}   -- [itemID] = slots, or false (not a plain bag / unknown), this session
local function slotsPattern(format)
  local p = format:gsub("|4[^;]*;", "\1"):gsub("%%%d+%$", "%%"):gsub("([%(%)%.%-%+%*%?%[%]%^%$])", "%%%1")
  return (p:gsub("\1", ".-"):gsub("%%d", "(%%d+)"):gsub("%%s", ".+"))
end
local SLOTS_PATTERN = slotsPattern(CONTAINER_SLOTS or "%d Slot %s")
local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant

local function slotsOf(id)
  if bagSlots[id] ~= nil then return bagSlots[id] end
  local slots = false
  local ok, _, _, _, _, _, classID, subclassID = pcall(instant, id)
  local container = (Enum and Enum.ItemClass and Enum.ItemClass.Container) or 1
  if ok and classID == container and subclassID == 0 and C_TooltipInfo and C_TooltipInfo.GetItemByID then
    local ok2, data = pcall(C_TooltipInfo.GetItemByID, id)
    for _, line in ipairs(ok2 and data and data.lines or {}) do
      local text = ns.Readable(line.leftText)
      local n = text and tonumber(text:match(SLOTS_PATTERN))
      if n then slots = n; break end
    end
  end
  bagSlots[id] = slots
  return slots
end

-- The cheapest one costs now: the auction house's cheapest or a vendor's price.
local function bagCost(id, market)
  local rec = market[id]
  local ah = rec and not rec.none and rec.m
  local buy = ns.db.vendorBuy[id]
  local vendor = buy and buy.p
  if ah and vendor then return math.min(ah, vendor) end
  return ah or vendor
end

local cheapestBag, cheapestAt = nil, 0
local function cheapestPerSlot()
  if cheapestBag ~= nil and GetTime() - cheapestAt < 300 then return cheapestBag end
  cheapestAt = GetTime()
  local market, best = ns.db.prices[ns.MarketKey()] or {}, false
  local ids = {}
  for id in pairs(market) do ids[id] = true end
  for id in pairs(ns.db.vendorBuy) do ids[id] = true end
  for id in pairs(ids) do
    local slots = slotsOf(id)
    local cost = slots and slots > 0 and bagCost(id, market)
    if cost then
      local per = cost / slots
      if not best or per < best.per then best = { id = id, per = per, slots = slots } end
    end
  end
  cheapestBag = best
  return best
end

-- What a disenchant gives and what each material brings, so the number can be checked by
-- hand (Magic and the owner, November 6). True if anything was added.
function ns:AddDisenchantLines(tt, id)
  local total, parts = ns:DisenchantSaleValue(id)
  if not total then return end
  if #parts == 0 then
    local names = {}
    for _, y in ipairs(ns:DisenchantYield(id)) do
      names[#names + 1] = ("%.2f %s"):format(y[2], ns:DisenchantMaterialName(y[1]))
    end
    ns:AddTooltipLine(tt, "Disenchants to about " .. table.concat(names, ", "), LR, LG, LB, true)
    return true
  end
  ns:AddTooltipDoubleLine(tt, "Disenchants to, average after the cut", ns.Money(total), LR, LG, LB, 1, 1, 1)
  for _, p in ipairs(parts) do
    local amount = p.low == p.high and tostring(p.low) or (p.low .. "-" .. p.high)
    ns:AddTooltipDoubleLine(tt, ns.LocalizeText("  %d%%: %s %s at %s"):format(p.chance, amount, ns:DisenchantMaterialName(p.id), ns.Money(p.each)),
      ns.Money(p.when), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
  end
  ns:AddTooltipLine(tt, "  You get one of these each time.", 0.5, 0.5, 0.5)
  return true
end

-- details: the cheapest bag per slot now (Shift); else the per-slot cost itself.
local function bagLines(tt, id, details)
  local slots = slotsOf(id)
  if not slots or slots <= 0 then return end
  local market = ns.db.prices[ns.MarketKey()] or {}
  local cost = bagCost(id, market)
  if not cost then return end
  if not details then
    ns:AddTooltipDoubleLine(tt, ns.LocalizeText("Per slot (%d slots)"):format(slots), ns.Money(math.floor(cost / slots + 0.5)), LR, LG, LB, 1, 1, 1)
    return
  end
  local best = cheapestPerSlot()
  if best and best.id ~= id and best.per < cost / slots then
    ns:AddTooltipDoubleLine(tt, "  cheapest per slot now", ns.LocalizeText("%s, %s"):format(ns.ItemName(best.id) or "?", ns.Money(math.floor(best.per + 0.5))),
      0.7, 0.7, 0.7, 0.5, 0.83, 0.61)
  elseif best and best.id == id then
    ns:AddTooltipLine(tt, "  the cheapest bag per slot right now", 0.5, 0.83, 0.61)
  end
end

-- Quests and crafts (Frank, November 14: the information helps you see what an item is
-- for, but the lists made tooltips very long). The normal view has one short line for each,
-- "Quests (3)" and "Used in crafts (12): Tailoring 8, Leatherworking 4"; holding Shift (at
-- the hover or pressed later) lists them.
local ORANGE = { 1, 0.62, 0.3 }
local function summaryLines(tt, id, s)
  if s.tipQuest ~= false and ns.QuestSummary then
    local n, keep = ns:QuestSummary(id)
    if n then
      if keep > 0 then ns:AddTooltipLine(tt, ns.LocalizeText("Quests (%d): keep it"):format(n), 1, 0.82, 0)
      else ns:AddTooltipLine(tt, ns.LocalizeText("Quests (%d)"):format(n), ORANGE[1], ORANGE[2], ORANGE[3]) end
    end
  end
  if s.tipUsedBy ~= false and ns.CraftsUsingSummary then
    local line = ns:CraftsUsingSummary(id)
    if line then ns:AddTooltipLine(tt, line, ORANGE[1], ORANGE[2], ORANGE[3], true) end
  end
end
local function listLines(tt, id, s)
  if s.tipQuest ~= false and ns.QuestLines then
    for _, q in ipairs(ns:QuestLines(id, false) or {}) do
      if q.keep then ns:AddTooltipLine(tt, q.text .. ": keep it", 1, 0.82, 0, true)
      else ns:AddTooltipLine(tt, q.text, LR, LG, LB, true) end
    end
  end
  if s.tipUsedBy == false or not ns.CraftsUsingByProfession then return end
  -- Every craft that uses it, one a line by profession, lowest skill first, like
  -- ProfTooltip (Frank, AN12, November 14); green when one of your characters knows it.
  -- (Two calls: "a and f()" keeps only f's first value, which made the count 0.)
  local order, total = ns:CraftsUsingByProfession(id)
  if not order then return end
  ns:AddTooltipLine(tt, ns.LocalizeText("Used to craft (%d):"):format(total), 1, 0.82, 0)
  for i, p in ipairs(order) do
    if i > 4 then ns:AddTooltipLine(tt, ns.LocalizeText("  and %d more professions"):format(#order - 4), 0.6, 0.6, 0.6); break end
    ns:AddTooltipLine(tt, "  " .. p.prof, ORANGE[1], ORANGE[2], ORANGE[3])
    for j, c in ipairs(p.crafts) do
      if j > 6 then ns:AddTooltipLine(tt, ns.LocalizeText("   - and %d more"):format(#p.crafts - 6), 0.6, 0.6, 0.6); break end
      local mine = ns.KnowsRecipe and ns:KnowsRecipe(p.prof, c.rid)
      local skill = c.skill and (" |cff999999(%d)|r"):format(c.skill) or ""
      if mine then ns:AddTooltipLine(tt, "   - " .. (c.n or "?") .. skill, 0.5, 0.83, 0.61)
      else ns:AddTooltipLine(tt, "   - " .. (c.n or "?") .. skill, 1, 1, 1) end
    end
  end
end
---------------------------------------------------------------------------
-- Stacks (Frank, November 29: "confusing to tell if prices are for the stack or for
-- individual items ... often both sets of information are valuable"): on a stack the money
-- lines show each and the whole stack side by side, under a header that says which is which.
---------------------------------------------------------------------------
local itemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local function maxStack(id)
  if not itemInfo then return end
  local ok, _, _, _, _, _, _, _, most = pcall(itemInfo, id)
  return ok and tonumber(most) or nil
end
-- How many the hovered copy is. Its sell price line is for the whole stack, so that over one
-- item's vendor price (works with any bag addon); else the bag slot it's in. 1 if unknown.
local function stackOf(tt, id, copyPrice)
  local most = maxStack(id)
  if not most or most <= 1 then return 1 end
  local each = ns:GetSellPrice(id)
  if copyPrice and each and each > 0 then
    local n = math.floor(copyPrice / each + 0.5)
    if n >= 1 and n <= most then return n end
  end
  local owner = tt.GetOwner and tt:GetOwner()
  if owner and owner.GetBagID and owner.GetID and C_Container and C_Container.GetContainerItemInfo then
    local ok, info = pcall(function() return C_Container.GetContainerItemInfo(owner:GetBagID(), owner:GetID()) end)
    if ok and type(info) == "table" and info.itemID == id and (info.stackCount or 1) >= 1 then return info.stackCount or 1 end
  end
  return 1
end
---------------------------------------------------------------------------
-- Lining up the columns (Frank, November 29: "figure out a way to line up the costs on the
-- right"). The lines are gathered first (buffer below), then written: the stack amounts are
-- right-aligned by the tooltip, and each "each" amount is padded with spaces to the width
-- of the widest stack amount, so the each column lines up too (to about a space's width).
---------------------------------------------------------------------------
local measureFS
local function textWidth(text)
  if not measureFS then
    measureFS = UIParent and UIParent.CreateFontString and UIParent:CreateFontString(nil, "OVERLAY", "GameTooltipText")
    if not measureFS then return 0 end
    if measureFS.Hide then measureFS:Hide() end
  end
  local ref = _G.GameTooltipTextRight2 or _G.GameTooltipTextRight1
  if ref and ref.GetFont and measureFS.SetFont then
    local font, size, flags = ref:GetFont()
    if font then measureFS:SetFont(font, size, flags) end
  end
  measureFS:SetText(text)
  return tonumber(measureFS:GetStringWidth()) or 0
end
local function spaces(px)
  local w = (textWidth("a" .. string.rep(" ", 20) .. "a") - textWidth("aa")) / 20
  if not w or w <= 0 then w = 3 end
  return string.rep(" ", math.max(1, math.floor(px / w + 0.5)))
end
local COL_GAP = 14   -- pixels between the each and stack columns

-- Gathers the tooltip's lines: AddLine and AddDoubleLine as a tooltip has them (so every
-- helper can write to it), plus Money rows (each and stack) and the Auction house header.
local function newBuffer(real)
  local b = { rows = {} }
  function b:AddLine(text, r, g, bl, wrap) self.rows[#self.rows + 1] = { text = text, r = r, g = g, b = bl, wrap = wrap } end
  function b:AddDoubleLine(l, rt, lr, lg, lb, rr, rg, rb)
    self.rows[#self.rows + 1] = { text = l, right = rt, r = lr, g = lg, b = lb, rr = rr, rg = rg, rb = rb }
  end
  function b:NumLines() return #self.rows end
  function b:GetItem() if real.GetItem then return real:GetItem() end end
  -- each: one item's value (unrounded); n: how many in the stack.
  function b:Money(left, each, n, lr, lg, lb)
    local row = { text = ns.LocalizeDisplayText(left), r = lr, g = lg, b = lb, rr = 1, rg = 1, rb = 1 }
    row.each = ns.LocalizeDisplayText(ns.Money(math.floor(each + 0.5)))
    if n > 1 then row.stack = ns.LocalizeDisplayText(ns.Money(math.floor(each * n + 0.5))) end
    self.rows[#self.rows + 1] = row
  end
  function b:Header(left, n, lr, lg, lb)
    local row = { text = ns.LocalizeDisplayText(left), r = lr, g = lg, b = lb, rr = 0.6, rg = 0.6, rb = 0.6 }
    if n > 1 then row.each, row.stack = ns.LocalizeText("each"), ns.LocalizeText("stack of %d"):format(n) else row.right = "" end
    self.rows[#self.rows + 1] = row
  end
  -- Writes it all to the real tooltip. width and earlier: the stack column's width so far on
  -- this tooltip and its rows already written ({ line, each, stack }), so the details line up
  -- with the short part above them; when the details are wider, those rows are padded again
  -- (Codex review of f54a338). Returns the width used and every stack row written.
  function b:Flush(width, earlier)
    width = width or 0
    local start = width
    for _, row in ipairs(self.rows) do
      if row.stack then width = math.max(width, textWidth(row.stack)) end
    end
    local written = {}
    for _, r in ipairs(earlier or {}) do written[#written + 1] = r end
    local name = real.GetName and real:GetName()
    if width > start and name then
      for _, r in ipairs(written) do
        local fs = _G[name .. "TextRight" .. r.line]
        if fs and fs.SetText then fs:SetText(r.each .. spaces(width - textWidth(r.stack) + COL_GAP) .. r.stack) end
      end
    end
    for _, row in ipairs(self.rows) do
      if row.stack then
        local pad = spaces(width - textWidth(row.stack) + COL_GAP)
        real:AddDoubleLine(row.text, row.each .. pad .. row.stack, row.r, row.g, row.b, row.rr, row.rg, row.rb)
        if real.NumLines then written[#written + 1] = { line = real:NumLines(), each = row.each, stack = row.stack } end
      elseif row.each then
        real:AddDoubleLine(row.text, row.each, row.r, row.g, row.b, row.rr, row.rg, row.rb)
      elseif row.right then
        real:AddDoubleLine(row.text, row.right, row.r, row.g, row.b, row.rr, row.rg, row.rb)
      else
        real:AddLine(row.text, row.r, row.g, row.b, row.wrap)
      end
    end
    return width, written
  end
  return b
end
-- Today's cheapest against the usual price: a word when it's clearly off.
local function priceTag(now, usual)
  if not (now and usual and usual > 0) then return "" end
  local r = now / usual
  if r <= 0.85 then return " |cff7fd39c" .. ns.LocalizeText("low") .. "|r" end
  if r >= 1.2 then return " |cffee8597" .. ns.LocalizeText("high") .. "|r" end
  return ""
end
local function signed(v)
  v = math.floor(v + 0.5)
  if v >= 0 then return "|cff7fd39c+" .. ns.Money(v) .. "|r" end
  return "|cffee8597-" .. ns.Money(-v) .. "|r"
end
local function firstName(c, key) return ((c and c.name) or key or "?"):match("^(%S+)") or "?" end

---------------------------------------------------------------------------
-- Recipes (CraftProfit-like, our own; Frank, November 29): on a recipe item, who of your
-- characters knows it, who could learn it, what each craft makes and how many crafts pay
-- back the recipe.
---------------------------------------------------------------------------
-- Names are compared without case, spaces or punctuation ("Transmute Iron to Gold" in the
-- item, "Transmute: Iron to Gold" in Forever's data; Codex review of eff7d51).
local function nameKey(name) return (name:lower():gsub("[%p%s]", "")) end
local recipeNames, recipeNamesAt = nil, 0
local function recipesByName()
  if recipeNames and GetTime() - recipeNamesAt < 60 then return recipeNames end
  local idx = {}
  -- r and oq: the recipe's own materials and output, so a recipe is valued as itself and
  -- not by another route to the same item (Codex review of eff7d51: Gold Bar).
  local function add(name, prof, out, skill, r, oq)
    if type(name) ~= "string" or not prof then return end
    local k = nameKey(name)
    local e = idx[k]
    if not e then idx[k] = { name = name, prof = prof, out = out, skill = skill, r = r, oq = oq }
    else e.out, e.skill, e.r, e.oq = e.out or out, e.skill or skill, e.r or r, e.oq or oq end
  end
  -- Recipes seen in game first (in the player's language), then Forever's data.
  for prof, book in pairs(ns.db.recipeBook or {}) do
    for _, r in pairs(book) do add(r.n, prof, r.out, nil, r.r, r.oq) end
  end
  for _, c in ipairs(ns.FOREVER_CRAFTS or {}) do
    add(c.n, c.prof, c.out, c.learn or c.skill, c.r, ((c.low or 1) + (c.high or c.low or 1)) / 2)
  end
  recipeNames, recipeNamesAt = idx, GetTime()
  return idx
end
-- The recipe a recipe item teaches: its name and { name, prof, out, skill, r, oq }. Recipe
-- items are found by the game's item class (an ID); the name after the first colon is then
-- the recipe's in any language ("Pattern: ...", "配方：...").
local function recipeTaught(id)
  local info = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant   -- (looked up now: tests)
  if not info then return end
  local ok, _, _, _, _, _, classID = pcall(info, id)
  local recipeClass = (Enum and Enum.ItemClass and Enum.ItemClass.Recipe) or 9
  if not ok or classID ~= recipeClass then return end
  local name = ns.Readable(ns.ItemName(id))
  if not name then return end
  local rest = name:match("^[^:]-:%s*(.+)$") or name:match("^.-：%s*(.+)$")
  if not rest then return end
  local e = recipesByName()[nameKey(rest)]
  if e then return e.name, e end
end
-- Your characters (this auction house's) who know it, and who have the profession and the
-- skill to learn it ("Name (skill)"); skill nil = any with the profession.
local function recipeOwners(prof, recipeName, skill)
  local k = nameKey(recipeName)
  local know, can = {}, {}
  for key, c in pairs(ns.db.chars or {}) do
    local p = c.profs and c.profs[prof]
    if p and ns:SameMarketChar(key) then
      local has = false
      for _, r in pairs(p.recipes or {}) do
        if type(r) == "table" and type(r.n) == "string" and nameKey(r.n) == k then has = true; break end
      end
      if has then know[#know + 1] = firstName(c, key)
      elseif not skill or (p.rank or 0) >= skill then
        can[#can + 1] = firstName(c, key) .. (p.rank and (" (" .. p.rank .. ")") or "")
      end
    end
  end
  table.sort(know); table.sort(can)
  return know, can
end
-- The skill a recipe item needs when Forever's data has none (recipes that make no item,
-- such as enchants): Classic's, by the recipe item's ID (Frank's screenshot, November 29:
-- Enchant Cloak - Greater Resistance, 265, listed Enchanting 2 under Can learn).
local classicSkill, classicFrom
local function skillToLearn(id, e)
  if e.skill then return e.skill end
  if not classicSkill or classicFrom ~= ns.CLASSIC_RECIPES then
    classicSkill, classicFrom = {}, ns.CLASSIC_RECIPES
    for _, r in pairs(ns.CLASSIC_RECIPES or {}) do
      if type(r) == "table" and r.item and r.skill then classicSkill[r.item] = r.skill end
    end
  end
  return classicSkill[id]
end
local function recipeLines(tt, id)
  local name, e = recipeTaught(id)
  if not name then return end
  local know, can = recipeOwners(e.prof, name, skillToLearn(id, e))
  if #know > 0 then ns:AddTooltipDoubleLine(tt, "You know it", table.concat(know, ", "), LR, LG, LB, 0.5, 0.83, 0.61) end
  if #can > 0 then ns:AddTooltipDoubleLine(tt, "Can learn", table.concat(can, ", "), LR, LG, LB, 1, 1, 1) end
  -- (This recipe's own materials when known, not another route to the same item.)
  local q = e.out and ns.CraftQuote and ns:CraftQuote(e.out, nil, nil, false,
    e.r and { r = e.r, oq = e.oq or 1, prof = e.prof } or nil)
  if q and q.profit then
    ns:AddTooltipDoubleLine(tt, ns.LocalizeText("Each craft makes") .. " |cff999999(" .. (ns.ItemName(e.out) or "?") .. ")|r",
      signed(q.profit * q.oq), LR, LG, LB, 1, 1, 1)
    -- The recipe's price: the cheapest listed, or a vendor's.
    local rec = (ns.db.prices[ns.MarketKey()] or {})[id]
    local cost = rec and not rec.none and rec.m
    local buy = ns.db.vendorBuy[id]
    if buy and buy.p and buy.p > 0 then cost = math.min(cost or buy.p, buy.p) end
    local per = q.profit * q.oq
    if cost and per > 0 then
      local n = math.ceil(cost / per)
      ns:AddTooltipDoubleLine(tt, "  Pays for itself after", ns.LocalizeText(n == 1 and "%d craft" or "%d crafts"):format(n), 0.7, 0.7, 0.7, 1, 1, 1)
    end
  end
end

---------------------------------------------------------------------------
-- The tooltip (Frank, November 29): short by default, answering "what is it worth, and
-- should I buy, sell, craft, disenchant or vendor it?"; Shift adds why and the other
-- options. Settings "Tooltip size": "full" = short with Shift for details (the default;
-- "compact" from before is the same), "all" = details always.
---------------------------------------------------------------------------
-- part: nil for a new tooltip, "details" when Shift is pressed on one showing.
-- copyPrice: what a vendor pays for this copy (ns.TooltipSellPrice), if the game said.
local function addLines(realTT, id, part, copyPrice)
  local s = ns.db and ns.db.settings
  if not id or not s or not s.tooltip then return end
  local tt = newBuffer(realTT)   -- (written to realTT at the end, columns lined up)
  -- Each section's time, in /fl perf as "Tooltip: ..." (Frank's AN30, November 17: one freeze
  -- was 468 ms in our tooltip lines); a freeze names the slowest section and the item.
  if ns.NoteTipItem then ns.NoteTipItem(id) end
  local lapAt = clock()
  -- AHledger's credit, once, wherever its prices went into what this tooltip shows (Codex
  -- review, November 17: Worth to you from an AHledger material price had none).
  local ahlBefore = ns.AHledgerUses and ns.AHledgerUses() or 0
  local credited
  local function credit()
    if credited then return end
    credited = true
    ns:AddTooltipLine(tt, ns.AHLEDGER_CREDIT, 0.5, 0.5, 0.5)
  end
  local function usedAHledger() return ns.AHledgerUses and ns.AHledgerUses() ~= ahlBefore end
  local lapMem = ns.MemKB and ns.MemKB()
  local function lap(label)
    local now = clock()
    local mem = ns.MemKB and ns.MemKB()
    if ns.PerfNote then ns.PerfNote("Tooltip: " .. label, now - lapAt, true, mem and lapMem and mem - lapMem) end
    lapAt, lapMem = now, mem
  end
  ns:RememberItem(id)
  ns.CheckSell(id)
  local addingDetails = part == "details"
  if realTT == GameTooltip then
    if addingDetails then copyPrice = shownCopyPrice else shownCopyPrice = copyPrice end
  end
  local function on(key) return s[key] ~= false end
  local shift = IsShiftKeyDown and IsShiftKeyDown()
  local details = addingDetails or s.tipMode == "all" or shift
  if shift and not addingDetails then ns.db.tipShiftUses = (ns.db.tipShiftUses or 0) + 1 end
  if realTT == GameTooltip then shownID, shownFull = id, details end
  local n = stackOf(realTT, id, copyPrice)

  local price, src, t, rec = ns:GetPrice(id)
  local own = rec and rec.m and not rec.none and not ns.EXTERNAL_NAMES[src or ""]
  lap("price")
  local best, options = ns:GetValue(id, true)
  -- (A stack's sell price is for the stack: one item's share of it.)
  best, options = ns:WorthOfCopy(best, options, copyPrice and copyPrice / n)
  if ns.SellTooltipFlags and (ns.SellTooltipFlags(realTT)) then best, options = ns:WorthOfBoundCopy(best, options, id) end
  options = options or {}
  lap("worth to you")
  -- An auction sale valued below today's cheapest: with few listed it uses this month's
  -- usual price (CurseForge comment, October 22), said in three words on its label.
  local function onUsual(o)
    if not (o and o.kind == "ah" and own) then return false end
    return o.value < ns:AfterCut(rec.m) - (o.deposit or 0) - 1
  end
  local function label(o)
    if not o then return end
    if onUsual(o) then return (o.label or "") .. ns.LocalizeText(", usual price") end
    return o.label
  end
  -- The short part names the way in a word or two (Frank's screenshot, November 29: the
  -- full label made the tooltip twice as wide); the details keep the full wording.
  local function shortLabel(o)
    if not o then return end
    local w
    if o.kind == "ah" then w = ns.LocalizeText(onUsual(o) and "auction house, usual price" or "auction house")
    elseif o.kind == "vendor" then w = ns.LocalizeText(o.vendorInstead and "vendor, deposit risk" or "vendor")
    elseif o.kind == "disenchant" then w = ns.LocalizeText("disenchant")
    else w = o.step and ns.LocalizeDisplayText(o.step) or label(o) end
    return w
  end
  local stats = on("tipPrice") and ns.PriceStats and ns:PriceStats(id, "month")
  local usual = stats and stats.points >= 3 and stats.usual or nil
  local seenUsual = usual   -- (a craft's profit never comes from a starting price)
  -- Fewer than 3 days of our own: the bundled starting price (Baseline.lua), labelled so.
  local startUsual = not usual and on("tipPrice") and ns.BaselinePrice and ns:BaselinePrice(id) or nil
  usual = usual or startUsual
  local quote = on("tipWorth") and s.worthCraft ~= false and ns.CraftQuote and ns:CraftQuote(id, nil, seenUsual or (own and rec.m) or nil)
  if quote and not (quote.who and quote.profit) then quote = nil end   -- (only what one of yours can make)
  lap("craft")

  -------------------------------------------------------------------------
  -- The short part
  -------------------------------------------------------------------------
  if not addingDetails then
    -- Sell suggestion (SellAdvice.lua) straight under the game's own lines (Frank, AN4,
    -- November 13). Bound and usable are read from the game's lines before ours go on.
    if on("tipSell") and ns.AddSellLines and ns.ItemCount(id) > 0 then
      local bound, usable
      if ns.SellTooltipFlags then bound, usable = ns.SellTooltipFlags(realTT) end
      local ok, err = pcall(ns.AddSellLines, ns, tt, id, bound, usable, copyPrice)
      if not ok then
        ns:Debug("Sell suggestion skipped for", id, err)
        -- Once a session to BugSack too, so a line that never shows can be found.
        if not ns.sellErrorShown and geterrorhandler then
          ns.sellErrorShown = true
          geterrorhandler()("Sell suggestion: " .. tostring(err))
        end
      end
    end
    lap("sell suggestion")
    -- Darkmoon Faire turn-ins: one line in coral red, always (Frank, November 14).
    if on("tipDarkmoon") and ns.DarkmoonLine then
      local dmf = ns:DarkmoonLine(id)
      if dmf then ns:AddTooltipLine(tt, dmf, 1, 0.45, 0.4) end
    end

    -- Auction house: today's cheapest (and how long ago), and the usual price.
    if on("tipPrice") and (price or (rec and rec.none) or usual) then
      tt:Header("Auction house", n, LR, LG, LB)
      local age = t and ns.Age(t) or ""
      age = age ~= "" and (" |cff999999" .. age .. "|r") or ""
      if own then
        tt:Money(ns.LocalizeText("  Cheapest") .. age .. priceTag(rec.m, usual), rec.m, n, 0.85, 0.85, 0.85)
      elseif rec and rec.none then
        ns:AddTooltipDoubleLine(tt, "  Cheapest", ns.LocalizeText("none listed") .. " |cff999999" .. ns.Age(rec.t) .. "|r", 0.85, 0.85, 0.85, 0.7, 0.7, 0.7)
      elseif price and src ~= "starting price" then   -- (a starting price shows as the usual price below)
        -- Another addon's price (AHledger's packaged copy can be weeks old: say so).
        local from = src or "?"
        if src == "AHledger" then
          local p = ns.AHledgerInfo(id)
          if p and p.snapshot then from = ns.LocalizeText("AHledger, packaged copy") end
        end
        tt:Money(ns.LocalizeText("  Price (%s)"):format(from) .. age, price, n, 0.85, 0.85, 0.85)
      end
      if startUsual then
        tt:Money("  Usual, starting price", usual, n, 0.85, 0.85, 0.85)
      elseif usual then
        tt:Money("  Usual this month", usual, n, 0.85, 0.85, 0.85)
      end
      -- Gear with random stats: the price of this exact version ("of the Eagle").
      if tt.GetItem then
        local _, link = tt:GetItem()
        link = ns.Readable(link)   -- (a hidden link: no version, and nothing to log; Codex review)
        local suffix = link and ns:VersionOfLink(id, link)
        if suffix then
          ns:LearnVersionName(id, suffix, link)
          local m, q = ns:SuffixPrice(id, suffix)
          local vname = ns:VersionName(suffix) or ns.LocalizeText("these stats")
          if m and m > 0 then
            ns:AddTooltipDoubleLine(tt, "  " .. ns.LocalizeText("This version (%s)"):format(vname), ns.Money(m) .. " |cff999999" .. ns.LocalizeText("%d listed"):format(q) .. "|r",
              0.85, 0.85, 0.85, 1, 1, 1)
          elseif m == 0 then
            ns:AddTooltipDoubleLine(tt, "  " .. ns.LocalizeText("This version (%s)"):format(vname), "none listed", 0.85, 0.85, 0.85, 0.7, 0.7, 0.7)
          end
        end
        -- Checking tooltip links against the scan (/fl debug), once per link.
        if link and rec and rec.sx and s.debug and not debugLinks[link] then
          debugLinks[link] = true
          ns:Debug("Tooltip version:", link:match("%[(.-)%]") or "?", "=", link:match("item:[%-%d:]*") or "?",
            "version:", suffix or "none (group)", "scan has:", rec.sx:sub(1, 80))
        end
      end
    end
    lap("auction house")

    -- Worth to you: the best way only; the others with Shift.
    if best and on("tipWorth") then
      local how = shortLabel(options[1])
      tt:Money(ns.LocalizeText("Worth to you") .. (how and (" |cff999999(" .. how .. ")|r") or ""), best, n, LR, LG, LB)
    end
    -- Craft it: what one of your characters makes on each craft, after buying the materials.
    if quote then
      ns:AddTooltipDoubleLine(tt, ns.LocalizeText("Craft it") .. " |cff999999(" .. (tostring(quote.who):match("^(%S+)") or "?") .. ")|r",
        signed(quote.profit) .. (quote.oq > 1 and (" |cff999999" .. ns.LocalizeText("each") .. "|r") or ""), LR, LG, LB, 1, 1, 1)
    end
    if on("tipWorth") then recipeLines(tt, id) end
    lap("worth lines")
    if on("tipBagSlot") then bagLines(tt, id) end
    -- Quests and crafts: one short line each; the lists with the details.
    if not details then summaryLines(tt, id, s) end
    -- A writ this character has already done: the game doesn't say (Writs.lua).
    local doneLine = on("tipCrate") and ns.WritDoneLine and ns:WritDoneLine(id)
    if doneLine then ns:AddTooltipLine(tt, doneLine, 0.93, 0.52, 0.59, true) end
    lap("quests and crafts")
  end

  -------------------------------------------------------------------------
  -- The details (Shift, or Settings "Everything at once")
  -------------------------------------------------------------------------
  if details then
    if own and on("tipPrice") then
      if rec.a and rec.a ~= rec.m then
        -- With 20 or fewer listed it's the average of all of them, so say so (Magic, October 3).
        tt:Money((rec.q and rec.q <= 20) and ns.LocalizeText("  Average of all %d"):format(rec.q) or "  Average of the cheapest 20",
          rec.a, n, 0.7, 0.7, 0.7)
      end
      if rec.q then ns:AddTooltipDoubleLine(tt, "  Listed now", tostring(rec.q), 0.7, 0.7, 0.7, 1, 1, 1) end
    end
    -- How fast it sells, once there are enough scans to say (History.lua SellSpeed).
    if on("tipSpeed") and ns.SellSpeed then
      local ok, sp = pcall(ns.SellSpeed, ns, id)
      if ok and sp then ns:AddTooltipDoubleLine(tt, "  Sells", ns:SellSpeedText(sp), 0.7, 0.7, 0.7, 1, 1, 1) end
      if ok and sp and sp.from == "AHledger" then credit() end
    end
    -- An auction house group of gear ("Items in this group may vary"): the cheapest versions.
    if on("tipPrice") and rec and rec.sx and tt.GetItem then
      local _, link = tt:GetItem()
      link = ns.Readable(link)
      if not (link and ns:VersionOfLink(id, link)) then
        local list = {}
        for sx, m, q in rec.sx:gmatch("(%-?%d+):(%d+):(%d+)") do
          list[#list + 1] = { s = tonumber(sx), m = tonumber(m), q = tonumber(q) }
        end
        table.sort(list, function(a, b) return a.m < b.m end)
        if #list > 0 then
          ns:AddTooltipDoubleLine(tt, "  Versions on sale", tostring(#list), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
          for i = 1, math.min(3, #list) do
            local v = list[i]
            ns:AddTooltipDoubleLine(tt, "    " .. (ns:VersionName(v.s) or ns.LocalizeText("other stats")), ns.Money(v.m) .. " |cff999999" .. ns.LocalizeText("%d listed"):format(v.q) .. "|r",
              0.7, 0.7, 0.7, 1, 1, 1)
          end
        end
      end
    end
    -- Booty Bay, only when it's clearly better there (owner, October 5; off by default, and
    -- never while you're at a neutral one, where the prices above are its own already).
    if s.tipNeutral and not ns.neutralAH and ns.NeutralCompare then
      local c = ns:NeutralCompare(id)
      if c and c.gain > 0 and c.pct >= 0.25 then
        ns:AddTooltipDoubleLine(tt, "  Neutral AH (15% cut)", ns.LocalizeText("%s, |cff7fd39c+%d%%|r %s"):format(ns.Money(c.there),
          math.floor(c.pct * 100 + 0.5), "|cff999999" .. ns.Age(c.t) .. "|r"), 0.7, 0.7, 0.7, 1, 1, 1)
      end
    end
    local buy = ns.db.vendorBuy[id]
    if buy and on("tipPrice") then
      -- The standing it was seen at, when above Neutral (reputation discounts).
      local standing = buy.rep and buy.rep > 4 and (_G["FACTION_STANDING_LABEL" .. buy.rep] or ("standing " .. buy.rep))
      -- Under a copper each (ammo): the stack price, "1c for 5".
      local shown = (buy.p < 1 and buy.n) and (ns.Money(math.floor(buy.p * buy.n + 0.5)) .. " for " .. buy.n) or ns.Money(buy.p)
      ns:AddTooltipDoubleLine(tt, "Vendor sells it for", shown .. (buy.lim and " |cff999999limited|r" or "")
        .. (standing and (" |cff999999at " .. standing .. "|r") or ""), LR, LG, LB, 1, 1, 1)
    end
    lap("prices in detail")
    -- The other ways to use it, after the best one above.
    if best and on("tipWorth") and #options > 1 then
      ns:AddTooltipLine(tt, "Other ways to use it", LR, LG, LB)
      local limit = math.max(s.tipOptions or 3, 2)
      for i = 2, #options do
        if i > limit then
          ns:AddTooltipLine(tt, ns.LocalizeText("  and %d more ways"):format(#options - limit), 0.5, 0.5, 0.5)
          break
        end
        tt:Money("  " .. (label(options[i]) or "?"), options[i].value, n, 0.7, 0.7, 0.7)
      end
    end
    -- What Craft it is made of.
    if quote then
      ns:AddTooltipDoubleLine(tt, quote.oq > 1 and "  Materials, each" or "  Materials", ns.Money(math.floor(quote.cost + 0.5)), 0.7, 0.7, 0.7, 1, 1, 1)
      ns:AddTooltipDoubleLine(tt, "  Sells for, after the cut", ns.Money(math.floor(quote.sells + 0.5)), 0.7, 0.7, 0.7, 1, 1, 1)
    end
    -- Green when the auction price is already at or below it.
    local maxBuy = on("tipBuy") and ns:BuyAtOrBelow(id, true)
    if maxBuy then
      local good = price and price <= maxBuy
      ns:AddTooltipDoubleLine(tt, "Buy at or below", ns.Money(maxBuy), LR, LG, LB, good and 0.5 or 1, good and 0.83 or 1, good and 0.61 or 1)
    end
    lap("ways and buying")
    local crateLine = on("tipCrate") and ns.CrateTooltipLine and ns:CrateTooltipLine(id)
    if crateLine then ns:AddTooltipLine(tt, crateLine, LR, LG, LB, true) end
    -- Craftsman's Writs: what the order asks for and costs (Writs.lua; the same setting).
    local writLines = on("tipCrate") and ns.WritTooltipLines and ns:WritTooltipLines(id)
    for _, l in ipairs(writLines or {}) do ns:AddTooltipLine(tt, l, LR, LG, LB, true) end
    if on("tipBagSlot") then bagLines(tt, id, true) end
    if on("tipDisenchant") and ns:AddDisenchantLines(tt, id) then ns.disenchantLinesFor = id end
    lap("crates, bags and disenchant")
    if on("tipHistory") and price then historyLines(tt, id) end
    listLines(tt, id, s)
    lap("history and lists")
  end

  if (src == "AHledger" and on("tipPrice")) or usedAHledger() then credit() end
  -- The hint: what Shift and the click show, until Shift has been used a few times (Frank,
  -- November 29: "hidden once you've used Shift a few times").
  if not details and tt:NumLines() > 0 and (ns.db.tipShiftUses or 0) < 5 then
    local text = ns.LocalizeText("Shift for details")
    if on("priceWindow") and price then text = text .. ", " .. ns:PriceClickName() .. ns.LocalizeText(" for a price graph") end
    ns:AddTooltipLine(tt, text, 0.5, 0.5, 0.5, true)
  end
  -- Written out, the details lined up with the short part already on the tooltip.
  local prev = addingDetails and flushed[realTT]
  local width, written = tt:Flush(prev and prev.width or 0, prev and prev.rows or nil)
  flushed[realTT] = { width = width, rows = written }
  lap("hints")
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
    if tt == GameTooltip or tt == ItemRefTooltip then addLines(tt, data and data.id, nil, ns.TooltipSellPrice(data)) end
  end)
else
  local function hook(tt)
    local _, link = tt:GetItem()
    addLines(tt, ns.ItemIDFromLink(link))
  end
  GameTooltip:HookScript("OnTooltipSetItem", hook)
  if ItemRefTooltip then ItemRefTooltip:HookScript("OnTooltipSetItem", hook) end
end

addLines = ns.Timed("Tooltip lines", addLines)   -- for /fl perf
ns.TooltipLinesFor = function(tt, id, part, copyPrice) return addLines(tt, id, part, copyPrice) end   -- (tests)

-- Pressing Shift adds the details to the tooltip that's showing. (Tests 1 and 2: asking the
-- game to redraw the tooltip, by RefreshData or by hovering the item again, did nothing
-- with the owner's EllesmereUI bags, so add the lines directly.) They stay until the next
-- hover; holding Shift before hovering shows them too.
GameTooltip:HookScript("OnHide", function() shownID, shownFull, shownCopyPrice = nil, nil, nil end)
if GameTooltip.HookScript then
  pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipCleared", function() shownID, shownFull, shownCopyPrice = nil, nil, nil end)
end
ns:On("MODIFIER_STATE_CHANGED", function(key, down)
  if not key then return end
  -- Pressed is 1 in most clients; some report true. Anything else is a release.
  if not (down == 1 or down == true) then return end   -- (tested September 30: works in bags with EllesmereUI)
  if not key:find("SHIFT") then return end
  if not (ns.db and ns.db.settings.tooltip) then return end
  if not GameTooltip:IsShown() or not shownID or shownFull then return end
  ns.db.tipShiftUses = (ns.db.tipShiftUses or 0) + 1
  addLines(GameTooltip, shownID, "details")
  GameTooltip:Show()   -- resize to fit the new lines
end)
