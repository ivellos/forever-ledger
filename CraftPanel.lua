local _, ns = ...
local T = ns.Theme

---------------------------------------------------------------------------
-- Crafting profits in the profession window (Frank, November 29: step 3 of the plan,
-- CraftProfit-like from his screenshots, our own code). Three parts:
--   rows:   each recipe row of the game's list gets the profit per craft on its right, as
--           our own text on the row. The game's text, list and order are never changed:
--           writing into Blizzard's list is what can block Create with taint.
--   panel:  docked to the window's right. This recipe: what one craft brings on the
--           auction house, from a vendor and by disenchanting (the best counts), the
--           materials bought or made, the profit, the cost of a skill point, how fast it
--           sells, and Add materials to a shopping list. Most profit: the profession's
--           recipes by profit; a click selects one in the game's window.
--   quote:  ns:RecipeQuote (tested).
-- Unlearned recipes: GetAllRecipeIDs holds them (Frank's probe: 161 of 262 Enchanting,
-- 335 of 471 Tailoring) but Forever's Filter has no option to list them (November 30), so
-- Most profit's All shows them and a click shows one on the panel: the skill to learn it,
-- where it comes from, and after how many crafts the recipe pays for itself.
---------------------------------------------------------------------------

-- The chance of a skill point by the recipe's color (the game's relative difficulty: 0
-- orange, 1 yellow, 2 green, 3 gray). Yellow and green are estimates: the game gives
-- the color, not the odds.
local SKILL_CHANCE = { [0] = 1, [1] = 0.75, [2] = 0.25, [3] = 0 }
ns.CRAFT_SKILL_CHANCE = SKILL_CHANCE
local DIFFICULTY = {
  [0] = { 1, 0.5, 0.25, "orange" }, [1] = { 1, 1, 0, "yellow" },
  [2] = { 0.25, 0.75, 0.25, "green" }, [3] = { 0.55, 0.55, 0.55, "gray" },
}

local function setting(key, default)
  local v = ns.db and ns.db.settings and ns.db.settings[key]
  if v == nil then return default end
  return v
end

---------------------------------------------------------------------------
-- The quote
---------------------------------------------------------------------------

-- A material as CraftPlan wants it: the auction house's price ladder and a vendor, and
-- with makeMats a recipe one of your characters knows. Your bags are left out: the quote
-- is what the materials cost (what you have shows beside them).
local function matSource(id, makeMats)
  local out = { ladder = ns:GoldLadder(id), vendor = ns:GetVendorBuyPrice(id) }
  if makeMats and ns.RecipeFor then
    local r = ns:RecipeFor(id)
    if r and r.who and not r.classic and r.r and #r.r > 0 then
      out.recipe = { makes = math.max(1, math.floor(r.oq or 1)), mats = r.r }
    end
  end
  return out
end

-- What a recipe costs and brings. recipe = { r = { { itemID, qty } }, oq (made each
-- craft), out (item made, nil for enchants), d (the game's relative difficulty),
-- skillUps }. opts = { crafts (1), makeMats (make a material when that's cheaper, from a
-- recipe one of your characters knows), vendor (false: selling to a vendor doesn't
-- count), withHave (count what you have of each material), bonus (extra results, a
-- fraction: Master Chef) }.
-- Returns { crafts, oq, mats = { { id, qty (each craft), cost (all crafts), bought,
-- vendor, made (units), have } }, cost (one craft), missing (a material without a
-- price), ah, deposit, vendor, de (each item; de: disenchanting it, on average), deCounts
-- (one of your characters enchants), with compare each material also { buyCost, makeCost,
-- batches, parts = { { id, qty, cost } } } (all crafts), best ("ah" | "vendor" | "disenchant"), each,
-- brings (one craft), profit (one craft, the best way), ahProfit, vendorProfit, deProfit (one
-- craft sold that way), chance (skill points a craft), perPoint }.
function ns:RecipeQuote(recipe, opts)
  if not (recipe and recipe.r) then return end
  opts = opts or {}
  local n = math.max(1, math.floor(tonumber(opts.crafts) or 1))
  -- bonus: extra results a craft on average (Master Chef for Cooking, 0.1 = 10% more).
  local bonus = math.max(0, tonumber(opts.bonus) or 0)
  local q = { crafts = n, oq = math.max(recipe.oq or 1, 1) * (1 + bonus), bonus = bonus > 0 and bonus or nil, out = recipe.out, mats = {} }
  local sources = {}
  local function src(id)
    local s = sources[id]
    if not s then s = matSource(id, opts.makeMats); sources[id] = s end
    return s
  end
  -- One plan for all the materials: the cheap end of each ladder, a vendor, or a batch made,
  -- and no listing counted for two of them (Codex review, November 30: two materials made
  -- from the same one both took its single cheap listing).
  local want = {}
  for i, r in ipairs(recipe.r) do want[i] = { r[1], (r[2] or 1) * n } end
  local total, _, each = ns.CraftPlan(nil, src, { each = want })
  for i, r in ipairs(recipe.r) do
    local id, qty = r[1], r[2] or 1
    local e = each[i]
    local cost = e.cost
    local m = { id = id, qty = qty, cost = cost, bought = e.bought, vendor = e.vendor, made = e.made }
    if opts.withHave then
      local b, k, a = ns:ItemLocations(id)
      m.have = b + k + a
    end
    -- compare (the panel): buying all of it against making all of it from a recipe one of your
    -- characters knows, and what making takes (its own materials, bought).
    if opts.compare then
      local units = qty * n
      local function buyOnly(x) return matSource(x, false) end
      m.buyCost = ns.CraftPlan({ [id] = units }, buyOnly)
      local rs = matSource(id, true).recipe
      if rs then
        local mk = { recipe = rs }
        m.makeCost = ns.CraftPlan({ [id] = units }, function(x) if x == id then return mk end return buyOnly(x) end)
        m.batches = math.ceil(units / rs.makes)
        m.parts = {}
        for _, p in ipairs(rs.mats) do
          local pu = (p[2] or 1) * m.batches
          m.parts[#m.parts + 1] = { id = p[1], qty = pu, cost = (ns.CraftPlan({ [p[1]] = pu }, buyOnly)) }
        end
      end
    end
    q.mats[#q.mats + 1] = m
    if not cost then q.missing = q.missing or id end
  end
  if not q.missing then q.cost = total / n end

  -- What one item brings: the auction house as Worth to you counts it (after the cut and
  -- one unsold listing; not at a starting price), a vendor, and disenchanting it when one of your characters can.
  if recipe.out then
    local out = recipe.out
    for _, o in ipairs(ns:Options(out)) do
      if o.kind == "ah" and not o.starting then q.ah, q.deposit = o.value, o.deposit or 0; break end
    end
    q.vendor = ns:GetSellPrice(out)
    if q.vendor and q.vendor <= 0 then q.vendor = nil end
    local de = ns.DisenchantSaleValue and ns:DisenchantSaleValue(out)
    q.de = de and de > 0 and de or nil
    q.deCounts = ns.EnchantingSkill and ns.EnchantingSkill() ~= nil or false
    local best, kind
    local function try(v, k, counts)
      if v and counts and (not best or v > best) then best, kind = v, k end
    end
    try(q.ah, "ah", true)
    try(q.vendor, "vendor", opts.vendor ~= false)
    try(q.de, "disenchant", q.deCounts)
    q.each, q.best = best, kind
    if best then q.brings = best * q.oq end
    if q.brings and q.cost then q.profit = q.brings - q.cost end
    -- Each way on its own (a player, December 8: auction house and vendor side by side).
    if q.cost then
      q.ahProfit = q.ah and q.ah * q.oq - q.cost or nil
      q.vendorProfit = q.vendor and q.vendor * q.oq - q.cost or nil
      q.deProfit = q.de and q.deCounts and q.de * q.oq - q.cost or nil
    end
  end

  -- A skill point: what a craft loses (or costs, with nothing to sell), over the chance
  -- of a point. Orange recipes that give more than one point count them.
  local chance = SKILL_CHANCE[recipe.d]
  if recipe.d == 0 and (recipe.skillUps or 0) > 1 then chance = recipe.skillUps end
  -- skillBonus: Working Overtime, a share more likely (0.1 = 10% more); orange is sure already.
  if chance and chance > 0 and chance < 1 and (opts.skillBonus or 0) > 0 then chance = math.min(1, chance * (1 + opts.skillBonus)) end
  q.chance = chance
  if chance and chance > 0 and q.cost then
    q.perPoint = math.max(0, -(q.profit or -q.cost)) / chance
  end
  return q
end

-- Forever's recipe data by craft spell, the game's recipe ID.
local foreverById
local function foreverEntry(recipeID)
  if not foreverById then
    foreverById = {}
    for _, c in ipairs(ns.FOREVER_CRAFTS or {}) do foreverById[c.id] = c end
  end
  return foreverById[recipeID]
end

-- For a recipe nobody here knows yet: the skill to learn it (Forever's data, else
-- Classic's), where it comes from (RecipesTab.lua's best source: seen in game, Classic,
-- or the auction house), its recipe item and what that costs (a vendor's price or the
-- cheapest listed). { skill, source, item, cost }.
function ns:RecipeLearnInfo(recipeID, name)
  local info = {}
  name = ns.Readable(name)
  local fc = recipeID and foreverEntry(recipeID)
  local classic = name and ns.CLASSIC_RECIPES and ns.CLASSIC_RECIPES[name:lower()]
  info.skill = (fc and fc.learn) or (classic and classic.skill)
  if name then
    info.source = ns.RecipeBestSource and ns.RecipeBestSource(name)
    info.item = (classic and classic.item) or (ns.RecipeItemFor and ns.RecipeItemFor(name))
  end
  local cost = info.source and info.source.kind == "vendor" and info.source.cost or nil
  if info.item then
    local rec = (ns.db.prices[ns.MarketKey()] or {})[info.item]
    local ah = rec and not rec.none and rec.m or nil
    local vb = ns.db.vendorBuy[info.item]
    local vendor = vb and vb.p and vb.p > 0 and vb.p or nil
    for _, v in ipairs({ ah or false, vendor or false }) do
      if v and (not cost or v < cost) then cost = v end
    end
  end
  info.cost = cost
  return info
end

-- Where a recipe comes from, in a few words: "Trainer", "Vendor: Name (zone)".
local function sourceText(src, hasItem)
  if not src then return hasItem and ns.LocalizeText("A recipe item (not seen yet)") or ns.LocalizeText("Trainer") end
  local kind = src.kind
  if kind == "vendor" then
    return ns.LocalizeText("Vendor") .. (src.npc and (": " .. src.npc .. (src.zone and (" (" .. src.zone .. ")") or "")) or "")
  elseif kind == "trainer" then return ns.LocalizeText("Trainer") .. (src.npc and (": " .. src.npc) or "")
  elseif kind == "mob" or kind == "drop" then return ns.LocalizeText("Drop") .. (src.npc and (": " .. src.npc) or "")
  elseif kind == "quest" then return ns.LocalizeText("Quest") .. (src.quest and (": " .. src.quest) or "")
  elseif kind == "ah" then return ns.LocalizeText("On the auction house") end
  return kind or "?"
end
ns.CraftSourceText = sourceText   -- (tests)

---------------------------------------------------------------------------
-- The game's recipes
---------------------------------------------------------------------------
local function call(fn, ...)
  if not fn then return end
  local ok, a = pcall(fn, ...)
  if ok then return a end
end

-- A recipe as the game has it, with its materials read once (they don't change), and
-- its color, learned and skill-ups read fresh.
-- Read again once recipes change (RecipeCheck.lua after a hotfix; Codex review, December 12:
-- the quotes were worked out again from the materials kept here, the old ones).
local recipes, recipesStamp = {}, nil
local function gameRecipe(recipeID)
  local TS = C_TradeSkillUI
  local info = TS and call(TS.GetRecipeInfo, recipeID)
  if type(info) ~= "table" then return end
  if recipesStamp ~= ns.recipeBookStamp then recipes, recipesStamp = {}, ns.recipeBookStamp end
  local rec = recipes[recipeID]
  if not rec then
    local ready
    rec, ready = ns:ReadRecipe(recipeID, info)
    if not ready then return end   -- (no materials yet would look like a free craft: asked again next time)
    recipes[recipeID] = rec
  end
  rec.id, rec.d, rec.learned, rec.skillUps, rec.icon = recipeID, info.relativeDifficulty, info.learned, info.numSkillUps, info.icon
  rec.n = rec.n or ns.Readable(info.name)
  return rec
end

-- The open profession is Cooking (skill line 185): Master Chef's extra results count.
local function cookingOpen()
  local TS = C_TradeSkillUI
  local base = TS and call(TS.GetBaseProfessionInfo)
  if type(base) ~= "table" then return false end
  return base.professionID == 185 or base.parentProfessionID == 185
end
ns.CraftCookingOpen = cookingOpen

-- The open profession is at the skill cap: no skill point lines (Frank, December 3).
local SKILL_CAP = 300
local function skillMaxed()
  local TS = C_TradeSkillUI
  local base = TS and call(TS.GetBaseProfessionInfo)
  return type(base) == "table" and (base.skillLevel or 0) >= SKILL_CAP
end

-- Which profession the window shows (the Most profit list is redone when it changes).
local function openProfession()
  local TS = C_TradeSkillUI
  local base = TS and call(TS.GetBaseProfessionInfo)
  if type(base) ~= "table" then return "?" end
  return tostring(base.professionID or base.professionName or "?")
end

-- Legacy perks are spells on the character, and each one's text gives that character's
-- current percentage (Frank, December 3: Master Chef rank 4 reads "a 30% chance", Working
-- Overtime rank 5 "by 10%"). Read from the game, so nothing is typed in: 0 without the perk,
-- nil when the game can't say (then Settings' Master Chef number counts).
-- But the spell's text can be a rank behind (Frank, December 4: Master Chef rank 4's Legacy
-- tooltip says 40%, its spell text 30%), so the rank comes first from the Legacy tree the
-- window shows (C_Traits), with the tooltip text for that rank; the spell text is the fallback.
local LEGACY = { chef = 1225457, overtime = 1225451 }
local PER_RANK = { chef = 10 }   -- the Legacy tooltip: 40% at rank 4, 50% at 5
local legacyCache, legacySeen = {}, {}

-- Where each perk sits in the trait trees: [spellID] = { config, node, entry }, looked up once.
local traitAt, traitNote
local function findTraits()
  if traitAt then return traitAt end
  traitAt = {}
  local CT = C_Traits
  if not (CT and CT.GetConfigInfo and CT.GetTreeNodes and CT.GetNodeInfo and CT.GetEntryInfo and CT.GetDefinitionInfo) then
    traitNote = "no C_Traits"
    return traitAt
  end
  local want = {}
  for _, id in pairs(LEGACY) do want[id] = true end
  local configs, nConf, nNodes = {}, 0, 0
  local function add(id) if type(id) == "number" and id > 0 and not configs[id] then configs[id] = true; nConf = nConf + 1 end end
  for sys = 1, 100 do add(call(CT.GetConfigIDBySystemID, sys)) end
  for tree = 1, 2000 do add(call(CT.GetConfigIDByTreeID, tree)) end
  add(C_ClassTalents and call(C_ClassTalents.GetActiveConfigID))
  for config in pairs(configs) do
    local info = call(CT.GetConfigInfo, config)
    for _, tree in ipairs(type(info) == "table" and info.treeIDs or {}) do
      for _, node in ipairs(call(CT.GetTreeNodes, tree) or {}) do
        nNodes = nNodes + 1
        local ni = call(CT.GetNodeInfo, config, node)
        for _, entry in ipairs(type(ni) == "table" and ni.entryIDs or {}) do
          local ei = call(CT.GetEntryInfo, config, entry)
          local di = type(ei) == "table" and ei.definitionID and call(CT.GetDefinitionInfo, ei.definitionID)
          local spell = type(di) == "table" and di.spellID
          if spell and want[spell] then traitAt[spell] = { config = config, node = node, entry = entry } end
        end
      end
    end
  end
  traitNote = ("%d trait setups, %d nodes looked at"):format(nConf, nNodes)
  return traitAt
end

-- A perk's rank from the trait tree, and the percentage its tooltip gives at that rank.
local function traitRank(id)
  local at = findTraits()[id]
  if not at then return nil end
  local ni = call(C_Traits.GetNodeInfo, at.config, at.node)
  if type(ni) ~= "table" then return nil end
  local rank, max = ni.activeRank or ni.currentRank, ni.maxRanks
  local pct
  if rank and rank > 0 and C_TooltipInfo and C_TooltipInfo.GetTraitEntry then
    local data = call(C_TooltipInfo.GetTraitEntry, at.entry, rank)
    for _, l in ipairs(type(data) == "table" and data.lines or {}) do
      local t = l.leftText
      -- the first line with a percentage that isn't the next rank's
      if type(t) == "string" and t:find("%d+%%") then pct = tonumber(t:match("(%d+)%%")); break end
    end
  end
  return rank, max, pct
end

local function legacyPct(key)
  local v = legacyCache[key]
  if v ~= nil then return v end
  local id = LEGACY[key]
  if not (id and IsPlayerSpell) then return nil end
  if not IsPlayerSpell(id) then legacyCache[key] = 0; return 0 end
  local seen = { }
  local rank, max, tipPct = traitRank(id)
  seen.rank, seen.max, seen.tip = rank, max, tipPct
  local desc = C_Spell and C_Spell.GetSpellDescription and C_Spell.GetSpellDescription(id)
  seen.text = type(desc) == "string" and tonumber(desc:match("(%d+)%%")) or nil
  local pct = tipPct
  if not pct and rank and PER_RANK[key] then pct = rank * PER_RANK[key] end
  if not pct then pct = seen.text end
  seen.used = pct
  legacySeen[key] = seen
  legacyCache[key] = pct   -- (not kept while nothing could be read yet: asked again next time)
  return pct
end
ns.CraftLegacyPct = legacyPct

-- For /fl api: what each way of reading the perks gave.
function ns.CraftLegacyReport()
  local out = {}
  for _, key in ipairs({ "chef", "overtime" }) do
    legacyCache[key] = nil
    legacyPct(key)
    local s = legacySeen[key]
    local name = key == "chef" and "Master Chef" or "Working Overtime"
    if s then
      out[#out + 1] = ("%s: rank %s/%s, tooltip %s%%, spell text %s%%, counted %s%%"):format(name,
        tostring(s.rank), tostring(s.max), tostring(s.tip), tostring(s.text), tostring(s.used))
    else
      out[#out + 1] = name .. ": " .. tostring(legacyCache[key])
    end
  end
  return table.concat(out, "; ") .. " (" .. tostring(traitNote or "trees not looked at") .. ")"
end

-- Points spent or reset: read again.
local function forget()
  legacyCache = {}
  if traitAt and not next(traitAt) then traitAt = nil end   -- found nothing: look again
end
ns:On("SPELLS_CHANGED", forget)
ns:On("TRAIT_CONFIG_UPDATED", forget)
ns:On("TRAIT_NODE_CHANGED", forget)

local function bonusNow()
  if not cookingOpen() then return 0 end
  local pct = legacyPct("chef")
  if pct == nil then pct = tonumber(setting("craftCookBonus", 0)) or 0 end
  return pct > 0 and pct / 100 or 0
end

-- Working Overtime: a skill point that much more likely (counted as a share of the chance).
local function skillBonusNow() return (legacyPct("overtime") or 0) / 100 end

local function quoteOpts(extra)
  -- A material counts at the cheaper of buying and making it, and a vendor counts when it pays
  -- more (Frank, December 2: the panel shows each way, so no boxes for them).
  local o = { makeMats = true, vendor = true, bonus = bonusNow(), skillBonus = skillBonusNow() }
  for k, v in pairs(extra or {}) do o[k] = v end
  return o
end

local function flagsNow()
  return tostring(bonusNow()) .. tostring(skillBonusNow())
end

-- Any item's new price counts as a change, and a scan or the live watch makes many a second:
-- the numbers were worked out again each time (a player on Discord, December 7: a lot of CPU
-- with the auction house open). So after a change they're redone at once only when the last
-- time was a while ago; during a scan every PRICE_WAIT seconds, and the Most profit list
-- (every recipe of the profession) every LIST_WAIT.
local PRICE_WAIT, LIST_WAIT = 5, 20
local function valuesStamp() return ns.ValuesChanges and ns.ValuesChanges() or 0 end
local function due(kept, at, wait)
  return kept ~= valuesStamp() and (not at or GetTime() - at >= wait or GetTime() < at)
end

-- Quotes for the rows, kept until a setting changes or prices did (above).
local quotes, quoteStamp, quoteAt, quoteFlags, quoteWith, quoteBook = {}, nil, nil, nil, nil, nil
local flagsAt, flagsKept
local function quoteFor(recipeID)
  if flagsAt ~= GetTime() then flagsAt, flagsKept = GetTime(), flagsNow() end   -- (once a frame, not once a row)
  -- (New materials count at once; prices that moved wait their turn.)
  if flagsKept ~= quoteFlags or quoteBook ~= ns.recipeBookStamp or due(quoteStamp, quoteAt, PRICE_WAIT) then
    quotes, quoteStamp, quoteAt, quoteFlags, quoteWith = {}, valuesStamp(), GetTime(), flagsKept, quoteOpts()
    quoteBook = ns.recipeBookStamp
  end
  local q = quotes[recipeID]
  if q == nil then
    local rec = gameRecipe(recipeID)
    if not rec then return end
    q = ns:RecipeQuote(rec, quoteWith) or false
    quotes[recipeID] = q
  end
  return q or nil
end
local function forgetQuotes() quotes, flagsAt = {}, nil end

-- Another addon can have the window open without showing it, see-through or shrunk to a dot,
-- while it reads professions in the background (Linked Inn, December 7). Nothing of ours is
-- placed or worked out then: positions read from it are wrong, and nobody sees it.
local function concealed(pf)
  return (pf.GetAlpha and (pf:GetAlpha() or 1) < 0.05) or (pf.GetScale and (pf:GetScale() or 1) < 0.05) or false
end
ns._craftTest = { quoteFor = quoteFor, forgetQuotes = forgetQuotes, concealed = concealed, PRICE_WAIT = PRICE_WAIT }   -- (tests)

---------------------------------------------------------------------------
-- Profit on the game's recipe rows
---------------------------------------------------------------------------
local function signed(v)
  if v >= 0 then return "|cff7fd39c+" .. ns.MoneyShort(v) .. "|r" end
  return "|cffee8597-" .. ns.MoneyShort(-v) .. "|r"
end

-- A row's text: the profit per craft (gray when not learned), "?" when a material has
-- no price, the cost alone for a recipe that makes no item (enchants).
function ns.CraftRowText(q, learned)
  if not q then return "" end
  if q.profit then
    if learned == false then
      return "|cff8c8c8c" .. (q.profit >= 0 and "+" or "-") .. ns.MoneyShort(math.abs(q.profit)) .. "|r"
    end
    return signed(q.profit)
  end
  if q.missing then return "|cff8c8c8c?|r" end
  if q.cost and not q.out then   -- makes no item: what it costs, marked so it isn't read as profit
    return "|cff6f6f6f" .. ns.LocalizeText("cost") .. "|r |cff9a9a9a" .. ns.MoneyShort(q.cost) .. "|r"
  end
  if q.out then return "|cff8c8c8c?|r" end   -- no price for what it makes
  return ""
end

-- Most profit's two columns for a recipe that makes an item: its profit sold on the auction
-- house and to a vendor, the better one in color and the other gray ("-": no price there).
function ns.CraftSideTexts(q, learned)
  if q.missing then return "|cff8c8c8c?|r", "|cff8c8c8c?|r" end
  local a, v = q.ahProfit, q.vendorProfit
  local function show(x, better)
    if not x then return "|cff6f6f6f-|r" end
    local plain = (x >= 0 and "+" or "-") .. ns.MoneyShort(math.abs(x))
    if learned == false then return (better and "|cffb5b5b5" or "|cff6f6f6f") .. plain .. "|r" end
    return better and signed(x) or ("|cff8c8c8c" .. plain .. "|r")
  end
  return show(a, a and (not v or a >= v)), show(v, v and (not a or v >= a))
end

-- Most profit's rows: which recipes, in which order. sort: "best" (any way to sell it), "ah"
-- or "vendor"; onlyProfit goes by the same. list comes sorted by the best way already, and
-- recipes with no price for the chosen way keep that order at the end.
local SORT_FIELD = { best = "profit", ah = "ahProfit", vendor = "vendorProfit" }
function ns.CraftListRows(list, which, onlyProfit, sort)
  local field, rows, place = SORT_FIELD[sort] or "profit", {}, {}
  for i, e in ipairs(list or {}) do
    if (which == "all" or e.rec.learned ~= false) and (not onlyProfit or (e.q[field] or 0) > 0) then
      rows[#rows + 1] = e
      place[e] = i
    end
  end
  if field ~= "profit" then
    table.sort(rows, function(a, b)
      local x, y = a.q[field], b.q[field]
      if x ~= y then
        if not x or not y then return x ~= nil end
        return x > y
      end
      return place[a] < place[b]
    end)
  end
  return rows
end

local function infoOf(frame, elementData)
  local data = elementData
  if data == nil and frame and frame.GetElementData then data = call(frame.GetElementData, frame) end
  if type(data) == "table" and data.GetData then data = call(data.GetData, data) end
  local info = type(data) == "table" and data.recipeInfo
  return type(info) == "table" and info.recipeID and info or nil
end

local rowText = setmetatable({}, { __mode = "k" })   -- [the game's row] = our font string
local function decorate(frame, elementData)
  local fs = rowText[frame]
  local info = setting("craftRows", true) and infoOf(frame, elementData)
  if not info then
    if fs then fs:Hide(); fs.bg:Hide() end
    return
  end
  if not fs then
    -- On a small dark patch, so a long name with its count ("Heavy Runecloth Bandage
    -- [330]", Frank's screenshot) runs under it instead of through it. Both sit on a
    -- child frame: a texture never covers text in its own frame's layer (the row's name
    -- is OVERLAY text), but a child frame draws above all of the row. The child takes no
    -- mouse, so clicks still reach the row.
    local holder = CreateFrame("Frame", nil, frame)
    holder:SetAllPoints(frame)
    holder:SetFrameLevel(frame:GetFrameLevel() + 3)
    if holder.EnableMouse then holder:EnableMouse(false) end
    fs = holder:CreateFontString(nil, "OVERLAY")
    T:Font(fs, 11)
    fs:SetPoint("RIGHT", holder, "RIGHT", -6, 0)
    fs:SetJustifyH("RIGHT")
    fs.bg = holder:CreateTexture(nil, "BACKGROUND")
    fs.bg:SetColorTexture(0.07, 0.06, 0.05, 0.92)
    fs.bg:SetPoint("TOPLEFT", fs, "TOPLEFT", -5, 2)
    fs.bg:SetPoint("BOTTOMRIGHT", fs, "BOTTOMRIGHT", 3, -2)
    rowText[frame] = fs
  end
  local t = ns.CraftRowText(quoteFor(info.recipeID), info.learned)
  fs:SetText(t)
  fs:Show()
  fs.bg:SetShown(t ~= "")
end
-- Inside the game's list update: an error of ours must never stop it. The scroll box's
-- callback may pass its owner first (owner, frame, elementData); ForEachFrame doesn't.
local reported = false
local rowOwner = {}
local function safeDecorate(a, b, c)
  local frame, elementData = a, b
  if a == rowOwner then frame, elementData = b, c end
  if type(frame) ~= "table" or not frame.CreateFontString then return end
  if ProfessionsFrame and concealed(ProfessionsFrame) then return end   -- (drawn once it's shown: watchWindow)
  local ok, err = pcall(decorate, frame, elementData)
  if not ok and not reported then
    reported = true
    C_Timer.After(0, function() geterrorhandler()(err) end)
  end
end

local function recipeList()
  local pf = ProfessionsFrame
  local page = pf and pf.CraftingPage
  return page and page.RecipeList
end

local hookedBox
local function hookRows()
  local list = recipeList()
  local sb = list and list.ScrollBox
  if not sb or hookedBox == sb then return end
  if ScrollUtil and ScrollUtil.AddInitializedFrameCallback then
    ScrollUtil.AddInitializedFrameCallback(sb, safeDecorate, rowOwner, true)
    hookedBox = sb
  elseif sb.ForEachFrame and sb.Update then
    hooksecurefunc(sb, "Update", function(self) self:ForEachFrame(safeDecorate) end)
    hookedBox = sb
  end
end

local redrawRows = ns.Timed("Profession window: profit on the rows", function()
  local sb = hookedBox
  if sb and sb.ForEachFrame then pcall(sb.ForEachFrame, sb, safeDecorate) end
end)
ns.RedrawCraftRows = redrawRows

---------------------------------------------------------------------------
-- The panel
---------------------------------------------------------------------------
local W = 360
local panel
local state = { view = "recipe", crafts = 1, target = "new", list = "known", onlyProfit = false }
local shownID, shownStamp, shownFlags, shownAt

-- The selected recipe in the game's window.
local function selectedRecipeID()
  local pf = ProfessionsFrame
  local form = pf and pf.CraftingPage and pf.CraftingPage.SchematicForm
  if form then
    local info = form.GetRecipeInfo and call(form.GetRecipeInfo, form)
    if type(info) == "table" and info.recipeID then return info.recipeID end
    info = form.currentRecipeInfo
    if type(info) == "table" and info.recipeID then return info.recipeID end
  end
  local list = recipeList()
  local sel = list and list.selectionBehavior
  if sel and sel.GetFirstSelectedElementData then
    local info = infoOf(nil, call(sel.GetFirstSelectedElementData, sel))
    if info then return info.recipeID end
  end
end

-- A recipe clicked in Most profit (Frank, November 30: the panel jumped back to the game's
-- selection). It stays on the panel until the game's selection changes or This recipe is
-- clicked. Recipes in the game's list are selected there too, through the list's own
-- method; recipes not learned aren't in Forever's list (its Filter has no unlearned
-- option), so the panel alone shows them.
local pinned, pinnedFrom
local function shownRecipeID()
  local sel = selectedRecipeID()
  if pinned then
    if sel == pinned or sel == pinnedFrom then return pinned end
    pinned, pinnedFrom = nil, nil
  end
  return sel
end

local selectWorks
local function selectInGame(recipeID)
  if InCombatLockdown and InCombatLockdown() then return false end
  local list = recipeList()
  local TS = C_TradeSkillUI
  local info = TS and call(TS.GetRecipeInfo, recipeID)
  if list and list.SelectRecipe and type(info) == "table" then
    pcall(list.SelectRecipe, list, info, true)
    if selectedRecipeID() == recipeID then selectWorks = true; return true end
  end
  if TS and TS.OpenRecipe then pcall(TS.OpenRecipe, recipeID) end
  return selectedRecipeID() == recipeID
end

local function pinRecipe(recipeID)
  local before = selectedRecipeID()
  if selectInGame(recipeID) then
    pinned, pinnedFrom = nil, nil
  else
    pinned, pinnedFrom = recipeID, before
  end
end

---------------------------------------------------------------------------
-- Prices beside the game's own materials (Frank, November 30): under each material's name
-- in the recipe's details, what the amount one craft needs costs and how it's got (bought,
-- vendor, made). Our own font string on the game's slot; nothing of the game's changes.
---------------------------------------------------------------------------
local slotText = setmetatable({}, { __mode = "k" })
local reagentsFound

-- The game's material slots: { slot, id }.
local function reagentSlots(form)
  local out = {}
  local function add(slot)
    if type(slot) ~= "table" or not slot.GetReagentSlotSchematic then return end
    local s = call(slot.GetReagentSlotSchematic, slot)
    local r = type(s) == "table" and type(s.reagents) == "table" and s.reagents[1]
    if type(r) == "table" and r.itemID then out[#out + 1] = { slot = slot, id = r.itemID } end
  end
  if type(form.reagentSlots) == "table" then
    for _, group in pairs(form.reagentSlots) do
      if type(group) == "table" then for _, slot in ipairs(group) do add(slot) end end
    end
  end
  if #out == 0 and form.reagentSlotPool and form.reagentSlotPool.EnumerateActive then
    pcall(function() for slot in form.reagentSlotPool:EnumerateActive() do add(slot) end end)
  end
  return out
end

local function priceReagents()
  local pf = ProfessionsFrame
  local form = pf and pf.CraftingPage and pf.CraftingPage.SchematicForm
  if not form then return end
  for _, fs in pairs(slotText) do fs:Hide() end
  if not setting("craftReagents", true) then return end
  local id = selectedRecipeID()
  local q = id and quoteFor(id)
  if not q then return end
  local byId = {}
  for _, m in ipairs(q.mats) do byId[m.id] = m end
  local slots = reagentSlots(form)
  if #slots > 0 then reagentsFound = true end
  for _, s in ipairs(slots) do
    local m = byId[s.id]
    if m then
      local fs = slotText[s.slot]
      if not fs then
        fs = s.slot:CreateFontString(nil, "OVERLAY")
        T:Font(fs, 10)
        local anchor = s.slot.Name or s.slot.Button or s.slot
        if anchor == s.slot then fs:SetPoint("BOTTOMRIGHT", s.slot, "BOTTOMRIGHT", -2, 2)
        else fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -1) end
        slotText[s.slot] = fs
      end
      local how = (m.made > 0 and "make") or (m.vendor > 0 and m.bought == 0 and "vendor") or nil
      fs:SetText((m.cost and ns.Money(m.cost) or "|cffee8597?|r") .. (how and (" |cff8c8c8c" .. ns.LocalizeText(how) .. "|r") or ""))
      fs:Show()
    end
  end
end
local function safePriceReagents()
  if ProfessionsFrame and concealed(ProfessionsFrame) then return end
  local ok, err = pcall(priceReagents)
  if not ok and not reported then
    reported = true
    C_Timer.After(0, function() geterrorhandler()(err) end)
  end
end

ns.RedrawCraftRows = function() redrawRows(); safePriceReagents() end

-- After the game fills in a recipe's details (its own Init, then a frame for the slots to
-- be laid out). Also redone when the panel follows the selection and when prices change.
local hookedForm
local function hookReagents()
  local pf = ProfessionsFrame
  local form = pf and pf.CraftingPage and pf.CraftingPage.SchematicForm
  if not form or hookedForm == form then return end
  hookedForm = form
  local function later() C_Timer.After(0, safePriceReagents) end
  if form.Init then hooksecurefunc(form, "Init", later) end
  form:HookScript("OnShow", later)
end

local function text(parent, size, color, justify)
  local fs = T:Text(parent, size, color)
  fs:SetJustifyH(justify or "LEFT")
  fs:SetWordWrap(false)
  return fs
end

-- The panel sits at the window's right, often near the screen's edge: tooltips go to the
-- left when there's no room on the right (Frank's screenshot: cut off at the edge).
local function side()
  local right = panel and panel:GetRight()
  local screen = UIParent and UIParent:GetRight()
  if right and screen and right + 260 > screen then return "ANCHOR_LEFT" end
  return "ANCHOR_RIGHT"
end

local function tip(owner, title, body, anchor)
  GameTooltip:SetOwner(owner, anchor or side())
  ns:TooltipAddLine(title, 1, 1, 1)
  if body then ns:TooltipAddLine(body, 0.8, 0.8, 0.8, true) end
  GameTooltip:Show()
end
local function hideTip() GameTooltip:Hide() end

local refresh, refreshList, showView
local tab, tabSlot, openPanel, closePanel, dockBar, setChecked, coverOthers   -- the shared tab strip (further down)

-- This recipe reads top to bottom (Frank, December 2): the materials with what buying or
-- making each costs, their total, what the made items sell for each way that's open to
-- them, the profit, then the details and the shopping list at the bottom.
local COL = 70      -- a price column
local HAVE = 34     -- the Have column
local GRAY = "|cff8c8c8c"
local HEADER = { 1, 0.82, 0 }   -- the game's own heading gold ("Reagents:")
local TILE_H = 24

-- One way to sell: a full-width bar, the way on the left and what it brings on the right
-- (Frank, December 2: a line each rather than three boxes side by side).
local function makeTile(parent, label)
  local t = CreateFrame("Frame", nil, parent)
  t:SetSize(W - 24, TILE_H)
  T:Fill(t, { 1, 1, 1, 0.03 })
  T:Border(t, { 1, 1, 1, 0.12 })
  t.label = text(t, 11, T.dim)
  t.label:SetPoint("LEFT", 8, 0)
  t.label:SetText(label)
  t.value = text(t, 12, nil, "RIGHT")
  t.value:SetPoint("RIGHT", -8, 0)
  function t:SetBest(on)
    local c = on and { T.accent[1], T.accent[2], T.accent[3], 1 } or { 1, 1, 1, 0.12 }
    for _, e in ipairs(self.borders) do e:SetColorTexture(c[1], c[2], c[3], c[4]) end
    self.value:SetAlpha(on and 1 or 0.45)
    self.label:SetAlpha(on and 1 or 0.6)
  end
  t:EnableMouse(true)
  t:SetScript("OnLeave", hideTip)
  return t
end

-- A material row: name, have, buy, make. A part row (what making takes) uses the same.
local function matRow(v)
  local r = CreateFrame("Button", nil, v)
  r:SetSize(W - 24, 16)
  r.name = text(r, 11)
  r.name:SetPoint("LEFT", 0, 0)
  r.have = text(r, 10, T.dim, "RIGHT")
  r.have:SetWidth(HAVE)
  r.buy = text(r, 11, nil, "RIGHT")
  r.buy:SetWidth(COL)
  r.make = text(r, 11, nil, "RIGHT")
  r.make:SetWidth(COL)
  r:SetScript("OnEnter", function(self)
    local m = self.mat
    if not m then return end
    GameTooltip:SetOwner(self, side())
    GameTooltip:SetItemByID(m.id)
    if not self.part then
      local parts = {}
      if m.bought > 0 then parts[#parts + 1] = ns.LocalizeText("%d bought on the auction house"):format(m.bought) end
      if m.vendor > 0 then parts[#parts + 1] = ns.LocalizeText("%d from a vendor"):format(m.vendor) end
      if m.made > 0 then parts[#parts + 1] = ns.LocalizeText("%d made by your characters"):format(m.made) end
      ns:TooltipAddLine(" ")
      if #parts > 0 then ns:TooltipAddLine(ns.LocalizeText("Counted: ") .. table.concat(parts, ", "), 0.8, 0.8, 0.8, true)
      elseif not m.cost then ns:TooltipAddLine("No price for it yet: a full scan at the auction house prices it.", 0.93, 0.52, 0.59, true) end
      if m.makeCost then ns:TooltipAddLine(ns.LocalizeText("Make: %d crafts, the materials under it"):format(m.batches or 1), 0.8, 0.8, 0.8, true) end
      if m.have then ns:TooltipAddLine(ns.LocalizeText("You have %d (bags, bank and your other characters)"):format(m.have), 0.8, 0.8, 0.8) end
    end
    ns:TooltipAddLine("Click for its price window", 0.5, 0.83, 0.61)
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", hideTip)
  r:SetScript("OnClick", function(self) if self.mat and ns.ShowPriceWindow then ns:ShowPriceWindow(self.mat.id) end end)
  return r
end

-- The columns from the right: make (when any material can be made), buy, have.
local function placeColumns(r, withMake)
  local x = 0
  r.make:ClearAllPoints(); r.make:SetPoint("RIGHT", r, "RIGHT", x, 0); r.make:SetShown(withMake)
  if withMake then x = x - COL - 4 end
  r.buy:ClearAllPoints(); r.buy:SetPoint("RIGHT", r, "RIGHT", x, 0)
  x = x - COL - 4
  r.have:ClearAllPoints(); r.have:SetPoint("RIGHT", r, "RIGHT", x, 0)
  x = x - HAVE - 4
  r.name:SetWidth(W - 24 + x)
end

local function buildRecipeView(f)
  local v = CreateFrame("Frame", nil, f)
  v:SetPoint("TOPLEFT", 0, -30)
  v:SetPoint("BOTTOMRIGHT")

  v.icon = CreateFrame("Button", nil, v)
  v.icon:SetSize(32, 32)
  v.icon:SetPoint("TOPLEFT", 10, -8)
  v.icon.tex = v.icon:CreateTexture(nil, "ARTWORK")
  v.icon.tex:SetAllPoints()
  T:Border(v.icon, { 1, 1, 1, 0.25 })
  v.icon:SetScript("OnEnter", function(self)
    if not v.out then return end
    GameTooltip:SetOwner(self, side())
    GameTooltip:SetItemByID(v.out)
    GameTooltip:Show()
  end)
  v.icon:SetScript("OnLeave", hideTip)
  v.icon:SetScript("OnClick", function()
    if v.out and ns.ShowPriceWindow then ns:ShowPriceWindow(v.out) end
  end)
  v.name = text(v, 13)
  v.name:SetPoint("TOPLEFT", v.icon, "TOPRIGHT", 8, -1)
  v.name:SetWidth(W - 64)
  v.sub = text(v, 10, T.dim)
  v.sub:SetPoint("TOPLEFT", v.name, "BOTTOMLEFT", 0, -4)
  v.sub:SetWidth(W - 64)

  -- Materials: a heading row with the column names, then a row each (and what making takes).
  v.head = matRow(v)
  v.head:EnableMouse(false)
  T:Font(v.head.name, 12, HEADER)
  v.head.have:SetText(ns.LocalizeText("Have"))
  v.head.buy:SetText(GRAY .. ns.LocalizeText("Buy") .. "|r")
  v.head.make:SetText(GRAY .. ns.LocalizeText("Make") .. "|r")
  v.rows = {}

  v.rule = v:CreateTexture(nil, "ARTWORK")
  v.rule:SetColorTexture(1, 1, 1, 0.12)
  v.rule:SetHeight(1)
  v.total = matRow(v)
  v.total:EnableMouse(false)
  v.total:SetScript("OnEnter", nil)

  -- Selling: the ways open to what it makes, the best lit, the others grayed.
  v.sellHead = text(v, 12, HEADER)
  v.sellHead:SetText(ns.LocalizeText("Sell what it makes"))
  v.tiles = {
    ah = makeTile(v, ns.LocalizeText("Auction house")),
    vendor = makeTile(v, ns.LocalizeText("Vendor")),
    disenchant = makeTile(v, ns.LocalizeText("Disenchant")),
  }
  v.tiles.ah:SetScript("OnEnter", function(self)
    tip(self, "Auction house", "What it brings on the auction house, after the cut and one unsold listing's deposit, as Worth to you counts it.")
  end)
  v.tiles.vendor:SetScript("OnEnter", function(self) tip(self, "Vendor", "What a vendor pays for it.") end)
  v.tiles.disenchant:SetScript("OnEnter", function(self)
    tip(self, "Disenchant", "What disenchanting it brings on average (each disenchant gives one result). Shown when one of your characters has Enchanting.")
  end)

  -- The answer, in a box of its own so it stands out (Frank, December 2).
  v.profitBox = CreateFrame("Frame", nil, v)
  v.profitBox:SetHeight(34)
  T:Fill(v.profitBox, { T.accent[1], T.accent[2], T.accent[3], 0.12 })
  T:Border(v.profitBox, { T.accent[1], T.accent[2], T.accent[3], 0.9 })
  v.profitLabel = text(v.profitBox, 13, HEADER)
  v.profitLabel:SetPoint("LEFT", 10, 0)
  v.profit = text(v.profitBox, 18, nil, "RIGHT")
  v.profit:SetPoint("RIGHT", -10, 0)
  v.profitWhy = text(v, 10, T.dim)
  v.profitWhy:SetWidth(W - 24)

  -- Cooking: the Master Chef bonus set right here (Settings, Profession window has it too).
  v.chef = T:Number(v, { min = 0, max = 100, step = 10, suffix = "%" }, function(n)
    ns.db.settings.craftCookBonus = math.max(0, math.floor(n))
    forgetQuotes(); redrawRows(); refresh(true)
  end)
  v.chef:Hide()

  -- Details (bottom up, above the shopping list)
  v.lines = {}
  for i = 1, 6 do
    local l = CreateFrame("Frame", nil, v)
    l:SetSize(W - 24, 16)
    l.label = text(l, 11, T.dim)
    l.label:SetPoint("LEFT")
    l.value = text(l, 11, nil, "RIGHT")
    l.value:SetPoint("RIGHT")
    l.value:SetWidth(W - 100)
    l:EnableMouse(true)
    l:SetScript("OnEnter", function(self) if self.tipTitle then tip(self, self.tipTitle, self.tipBody) end end)
    l:SetScript("OnLeave", hideTip)
    v.lines[i] = l
  end

  v.craftsLabel = text(v, 11, T.dim)
  v.craftsLabel:SetText(ns.LocalizeText("Crafts"))
  v.crafts = T:Number(v, { min = 1, max = 1000, step = 1 }, function(n)
    state.crafts = math.floor(n)
    refresh(true)
  end)
  v.listPick = T:Dropdown(v, 110, function(val) state.target = val end)
  v.addMats = T:Button(v, "Add materials to a shopping list", W - 24, function()
    local rec, q = v.recipe, v.quote
    if not (rec and q) then return end
    local target = state.target ~= "new" and state.target or nil
    local list, err = ns:CraftToShoppingList(rec.out, state.crafts or 1, target, rec, q)
    if not list then ns:Print(err); return end
    state.target = list
    refresh(true)
  end, 22)
  v.addMats:SetPrimary(true)
  v.addMats:HookScript("OnEnter", function(self)
    tip(self, "Add materials to a shopping list", "Everything this many crafts need, added to what the list already wants. Materials worth making are set to Craft on the list, so it lists their own materials. Up to starts at your usual price plus the list's allowance; prices you typed stay.", "ANCHOR_TOP")
  end)
  v.addMats:HookScript("OnLeave", hideTip)
  -- Pinned to the bottom (Frank, December 2): the list button, Crafts and the list, the details above.
  v.addMats:SetPoint("BOTTOMLEFT", 12, 12)
  v.listPick:SetPoint("BOTTOMRIGHT", -12, 42)
  v.craftsLabel:SetPoint("LEFT", v, "LEFT", 12, 0)
  v.craftsLabel:SetPoint("TOP", v.listPick, "TOP", 0, -5)
  v.crafts:SetPoint("LEFT", v.craftsLabel, "RIGHT", 8, 0)

  -- No recipe picked: a cover that says what to do.
  local cover = CreateFrame("Frame", nil, v)
  cover:SetAllPoints()
  cover:SetFrameLevel(v:GetFrameLevel() + 50)
  T:Fill(cover, { T.bg[1], T.bg[2], T.bg[3], 1 })
  cover:EnableMouse(true)
  v.empty = text(cover, 12, T.dim, "CENTER")
  v.empty:SetPoint("TOP", 0, -60)
  v.empty:SetWidth(W - 40)
  v.empty:SetWordWrap(true)
  cover:Hide()
  v.cover = cover
  return v
end

local function colorName(rec)
  local c = DIFFICULTY[rec.d or -1]
  local name = rec.n or "?"
  if not c then return name end
  return ("|cff%02x%02x%02x%s|r"):format(c[1] * 255, c[2] * 255, c[3] * 255, name)
end

local function listOptions(out)
  local opts = { { value = "new", label = ns.LocalizeText("New list") } }
  local found = state.target == "new"
  for _, l in ipairs(ns:ShoppingLists()) do
    if not l.countHave and not l.temp and not l.crateID then
      opts[#opts + 1] = { value = l, label = l.name }
      if l == state.target then found = true end
    end
  end
  if not found then state.target = "new" end
  return opts
end

local function money(c, dim)
  if not c then return "|cffee8597?|r" end
  local s = ns.MoneyShort(c)
  return dim and (GRAY .. s .. "|r") or s
end

local function fillRecipe(v, recipeID)
  local rec = recipeID and gameRecipe(recipeID)
  if not rec then
    v.recipe, v.quote, v.out = nil, nil, nil
    v.empty:SetText(ns.LocalizeText("Pick a recipe in the list on the left."))
    v.cover:Show()
    return
  end
  v.cover:Hide()
  if v.forRecipe ~= recipeID then v.forRecipe, state.crafts = recipeID, 1 end

  local q = ns:RecipeQuote(rec, quoteOpts({ crafts = state.crafts, withHave = true, compare = true }))
  v.recipe, v.quote, v.out = rec, q, rec.out
  local n = q.crafts
  local icon = rec.icon or (rec.out and (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(rec.out) or GetItemIcon and GetItemIcon(rec.out)))
  v.icon.tex:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
  v.name:SetText(colorName(rec))
  local sub
  if rec.out then
    sub = q.oq ~= 1 and ns.LocalizeText("Each craft makes %s"):format(("%g"):format(q.oq)) or ns.LocalizeText("Each craft makes 1")
  else
    sub = ns.LocalizeText("Makes no item to sell (an enchant or a service)")
  end
  if rec.learned == false then sub = "|cffee8597" .. ns.LocalizeText("Not learned yet") .. "|r  " .. sub end
  if pinned == recipeID and selectedRecipeID() ~= recipeID then
    sub = sub .. "  " .. GRAY .. ns.LocalizeText("(from Most profit)") .. "|r"
  end
  v.sub:SetText(sub)

  -- Materials
  local withMake = false
  for _, m in ipairs(q.mats) do if m.makeCost then withMake = true end end
  local y = 54
  local function put(r, h, wrap)
    r:ClearAllPoints(); r:SetPoint("TOPLEFT", v, "TOPLEFT", 12, -y)
    placeColumns(r, withMake)
    -- A long material name goes onto a second line rather than being cut off (Frank's
    -- screenshot, December 4: "1 x Refreshing Spring W..." with room to spare below).
    r.name:SetWordWrap(wrap and true or false)
    if r.name.SetMaxLines then r.name:SetMaxLines(wrap and 2 or 1) end
    local rowH = 16
    if wrap then
      local sh = r.name:GetStringHeight() or 0
      if sh > 16 then rowH = math.ceil(sh) + 1; h = (h or 17) + rowH - 16 end
    end
    r:SetHeight(rowH)
    r:Show()
    y = y + (h or 17)
  end
  v.head.name:SetText(n == 1 and ns.LocalizeText("Materials") or ns.LocalizeText("Materials for %d crafts"):format(n))
  put(v.head, 19)
  local used = 0
  local function row()
    used = used + 1
    local r = v.rows[used]
    if not r then r = matRow(v); v.rows[used] = r end
    return r
  end
  local buyAll, buyKnown = 0, true
  for _, m in ipairs(q.mats) do
    local r = row()
    r.mat, r.part = m, nil
    T:Font(r.name, 11)
    r.name:SetText(("%d x %s"):format(m.qty * n, ns.ItemName(m.id) or ("item " .. m.id)))
    r.have:SetText(m.have and m.have > 0 and tostring(m.have) or "")
    -- (Part bought, part made: both lit; the hover says how many of each.)
    local making, buying = m.made > 0, m.bought + m.vendor > 0
    r.buy:SetText(money(m.buyCost, making and not buying))
    if m.vendor > 0 and m.bought == 0 and not making then r.buy:SetText(money(m.buyCost) .. GRAY .. " v|r") end
    r.make:SetText(m.makeCost and money(m.makeCost, not making) or "")
    put(r, nil, true)
    if m.buyCost then buyAll = buyAll + m.buyCost else buyKnown = false end
    for _, p in ipairs(m.parts or {}) do
      local pr = row()
      pr.mat, pr.part = { id = p.id }, true
      T:Font(pr.name, 10)
      pr.name:SetText(GRAY .. ("   %d x %s"):format(p.qty, ns.ItemName(p.id) or ("item " .. p.id)) .. "|r")
      pr.have:SetText(""); pr.buy:SetText("")
      -- One part costs what making costs, shown just above: its price only when there are several.
      pr.make:SetText(#m.parts > 1 and (GRAY .. (p.cost and ns.MoneyShort(p.cost) or "?") .. "|r") or "")
      put(pr, 15, true)
    end
  end
  for i = used + 1, #v.rows do v.rows[i]:Hide() end

  -- Total: what the cheaper way costs; buying everything beside it when that's dearer.
  y = y + 3
  v.rule:ClearAllPoints()
  v.rule:SetPoint("TOPLEFT", v, "TOPLEFT", 12, -y)
  v.rule:SetPoint("TOPRIGHT", v, "TOPRIGHT", -12, -y)
  y = y + 4
  local total = q.cost and q.cost * n
  v.total.name:SetText(ns.LocalizeText("Materials total"))
  v.total.have:SetText("")
  if withMake then
    v.total.buy:SetText(buyKnown and total and buyAll > total + 0.5 and money(buyAll, true) or "")
    v.total.make:SetText(money(total))
  else
    v.total.buy:SetText(money(total))
  end
  put(v.total, 26)

  -- Selling: only the ways open to it, the best lit.
  local shownTiles = {}
  if rec.out then
    shownTiles[#shownTiles + 1] = "ah"
    if q.vendor then shownTiles[#shownTiles + 1] = "vendor" end
    if q.de and q.deCounts then shownTiles[#shownTiles + 1] = "disenchant" end
  end
  for _, t in pairs(v.tiles) do t:Hide() end
  if #shownTiles > 0 then
    v.sellHead:ClearAllPoints(); v.sellHead:SetPoint("TOPLEFT", v, "TOPLEFT", 12, -y)
    v.sellHead:SetText(n == 1 and ns.LocalizeText("Sell what it makes") or ns.LocalizeText("Sell what %d crafts make"):format(n))
    v.sellHead:Show()
    y = y + 19
    local values = { ah = q.ah, vendor = q.vendor, disenchant = q.de }
    for _, kind in ipairs(shownTiles) do
      local t = v.tiles[kind]
      t:ClearAllPoints()
      t:SetPoint("TOPLEFT", v, "TOPLEFT", 12, -y)
      local val = values[kind]
      t.value:SetText(val and ns.MoneyShort(val * q.oq * n) or (GRAY .. "-|r"))
      t:SetBest(q.best == kind)
      t:Show()
      y = y + TILE_H + 4
    end
    y = y + 8
  else
    v.sellHead:Hide()
  end

  -- The answer
  v.profitBox:ClearAllPoints()
  v.profitBox:SetPoint("TOPLEFT", v, "TOPLEFT", 12, -y)
  v.profitBox:SetPoint("TOPRIGHT", v, "TOPRIGHT", -12, -y)
  local why = ""
  if q.profit then
    v.profitLabel:SetText(n == 1 and ns.LocalizeText("Profit per craft") or ns.LocalizeText("Profit for %d crafts"):format(n))
    v.profit:SetText(signed(q.profit * n))
  elseif q.cost and not rec.out then
    v.profitLabel:SetText(n == 1 and ns.LocalizeText("Cost per craft") or ns.LocalizeText("Cost for %d crafts"):format(n))
    v.profit:SetText(ns.Money(q.cost * n))
  else
    v.profitLabel:SetText(ns.LocalizeText("Profit per craft"))
    v.profit:SetText(GRAY .. "?|r")
    why = q.missing and "A material has no price yet: a full scan prices it" or "No price for what it makes yet"
  end
  v.profitWhy:SetText(ns.LocalizeText(why))
  v.profitWhy:ClearAllPoints(); v.profitWhy:SetPoint("TOPLEFT", v.profitBox, "BOTTOMLEFT", 2, -5)

  -- Details, at the bottom above the shopping list
  local lines = {}
  local function line(...) lines[#lines + 1] = { ... } end
  local maxed = skillMaxed()
  if maxed then
    -- nothing about skill points at the cap
  elseif q.chance == 0 then
    line("Skill point", GRAY .. ns.LocalizeText("none (gray)") .. "|r", "Skill point", "A gray recipe gives no more skill.")
  elseif q.perPoint then
    local color = DIFFICULTY[rec.d] and DIFFICULTY[rec.d][4] or ""
    local est = rec.d == 0 and "" or (" " .. ns.LocalizeText("(estimate)"))
    line("Skill point", (q.perPoint == 0 and ns.LocalizeText("free: it pays") or ns.Money(q.perPoint)) .. est,
      "Skill point",
      ns.LocalizeText("What each skill point costs when you craft this to level: what a craft loses (or costs, if it makes nothing to sell) over the chance of a point. Orange always gives a point; yellow is counted as 3 in 4 and green as 1 in 4, as the game shows only the color (this one is %s)."):format(ns.LocalizeText(color)))
  end
  if rec.out and ns.SellSpeed then
    local sp = ns:SellSpeed(rec.out)
    if sp then
      local st = ns:SellSpeedText(sp)
      line("Sells", st, "How fast it sells", st .. "\n\n" .. ns.LocalizeText("From your scans this month: how many leave the auction house a day against how many are listed."))
    end
  end
  if rec.learned == false then
    local li = ns:RecipeLearnInfo(recipeID, rec.n)
    line("Learn", (li.skill and (ns.LocalizeText("skill %d"):format(li.skill) .. ", ") or "") .. sourceText(li.source, li.item),
      "Learning it", "The skill to learn it and where it comes from: what your characters have seen in game first, otherwise original Classic's data (unconfirmed in Forever), or the auction house when its recipe item is listed.")
    if li.cost then
      local per = q.profit and q.profit > 0 and q.profit
      line("Recipe costs", ns.Money(li.cost) .. (per and (" " .. GRAY .. "(" .. ns.LocalizeText("pays back after %d crafts"):format(math.ceil(li.cost / per)) .. ")|r") or ""),
        "Recipe costs", "What its recipe item costs: a vendor's price or the cheapest listed, and how many crafts at today's profit pay for it.")
    end
  end
  local rec2 = rec.out and (ns.db.prices[ns.MarketKey()] or {})[rec.out]
  if rec2 and rec2.t then line("Prices from", ns.Age(rec2.t), "Prices from", "When the auction house last priced what this recipe makes. A full scan updates every price.") end
  -- Legacy perks, read from the game for this character (typed in only when it can't say).
  local overtime = legacyPct("overtime") or 0
  if overtime > 0 and not maxed and q.chance and q.chance > 0 and q.chance < 1 then
    line("Working Overtime", ns.LocalizeText("skill points %d%% more likely"):format(overtime),
      "Working Overtime", "Your Legacy perk, read from the game for this character: a skill point from this recipe counted as that much more likely (a share of its chance), so each point costs less.")
  end
  local chefPct = legacyPct("chef")
  local cooking = cookingOpen()
  if cooking and chefPct ~= nil then
    line("Master Chef", chefPct > 0 and ns.LocalizeText("%d%% extra food counted"):format(chefPct) or (GRAY .. ns.LocalizeText("not taken") .. "|r"),
      "Master Chef", "Your Legacy perk's chance of an extra Cooking result, read from the game for this character. Each craft counts that much more food.")
  elseif cooking then
    line("Master Chef: extra food", "", "Master Chef",
      "The Legacy perk's chance of an extra Cooking result. The game didn't say what yours is: set it here (or in Settings, Profession window) and each craft counts that much more food.", "chef")
  end
  cooking = cooking and chefPct == nil   -- (the box below shows only when it's typed in)
  v.chef:SetShown(cooking)
  for i, l in ipairs(v.lines) do
    local d = lines[i]
    if d then
      l:ClearAllPoints()
      l:SetPoint("LEFT", v, "LEFT", 12, 0)
      -- (the Master Chef box, last, is taller than a line: the lines above it make room)
      l:SetPoint("BOTTOM", v.listPick, "TOP", 0, 12 + (#lines - i) * 17 + ((cooking and i < #lines) and 6 or 0))
      l.label:SetText(ns.LocalizeText(d[1]))
      l.value:SetText(d[2] or "")
      l.tipTitle, l.tipBody = d[3], d[4]
      l:Show()
      if d[5] == "chef" then
        v.chef:ClearAllPoints()
        v.chef:SetPoint("RIGHT", l, "RIGHT", 0, 0)
        v.chef:SetValue(tonumber(setting("craftCookBonus", 0)) or 0)
      end
    else
      l:Hide()
    end
  end

  v.crafts:SetValue(state.crafts or 1)
  v.listPick:SetOptions(listOptions(rec.out))
  v.listPick:SetValue(state.target)
  v.addMats:SetEnabled(#q.mats > 0)
end

-- Most profit: the open profession's recipes by profit.
-- Two columns, auction house and vendor (Frank's friend, December 8: "I do like crafting
-- vendor stuff to be safe sometimes"); a click on a heading sorts by it.
local listRows, listData, listRun, listFlags = {}, nil, nil, nil
local SIDE_W = 76
local function listSort() return setting("craftSort", "best") end
local function buildListView(f)
  local v = CreateFrame("Frame", nil, f)
  v:SetPoint("TOPLEFT", 0, -30)
  v:SetPoint("BOTTOMRIGHT")
  v.which = T:Choice(v, { { value = "known", label = ns.LocalizeText("Known") }, { value = "all", label = ns.LocalizeText("All") } }, function(val)
    state.list = val; refreshList()
  end)
  v.which:SetPoint("TOPLEFT", 12, -8)
  v.which:EnableMouse(true)
  v.which:SetScript("OnEnter", function(self)
    tip(self, "Which recipes", "Known: the recipes this character has learned. All: every recipe of this profession, the ones not learned yet in gray. Click one for its details: the cost to learn it and where it comes from.")
  end)
  v.which:SetScript("OnLeave", hideTip)
  v.only = T:Check(v, function(self) state.onlyProfit = self:GetChecked(); refreshList() end)
  v.only.label:SetText(ns.LocalizeText("Only profitable"))
  v.only:SetPoint("LEFT", v.which, "RIGHT", 12, 0)
  v.only:HookScript("OnEnter", function(self)
    tip(self, "Only profitable", "Only recipes that make money the way the list is sorted: on the auction house, at a vendor, or either.")
  end)
  v.only:HookScript("OnLeave", hideTip)
  v.heads = {}
  local function head(key, label, title, body, justify)
    local h = CreateFrame("Button", nil, v)
    h:SetHeight(18)
    h.key, h.label = key, label
    h.fs = text(h, 10, T.dim, justify)
    h.fs:SetAllPoints()
    h:SetScript("OnClick", function(self) ns.db.settings.craftSort = self.key; refreshList() end)
    h:SetScript("OnEnter", function(self) tip(self, title, body) end)
    h:SetScript("OnLeave", hideTip)
    v.heads[#v.heads + 1] = h
    return h
  end
  local vendor = head("vendor", "Vendor", "Profit at a vendor", "What a vendor pays for what one craft makes, less its materials: no cut, no deposit, always sells. Click to sort by it.", "RIGHT")
  vendor:SetPoint("TOPRIGHT", -22, -50)
  vendor:SetWidth(SIDE_W)
  local ah = head("ah", "Auction house", "Profit on the auction house", "What one craft brings on the auction house after the cut and one unsold listing, less its materials. Click to sort by it.", "RIGHT")
  ah:SetPoint("RIGHT", vendor, "LEFT", -4, 0)
  ah:SetWidth(SIDE_W + 16)   -- (room for the label; the numbers under it are right-aligned)
  local best = head("best", "Recipe", "Best way to sell", "Click to sort by the most profit either way. The better of the two is in color. DE in front: disenchanting it makes the most.")
  best:SetPoint("TOPLEFT", 12, -50)
  best:SetPoint("RIGHT", ah, "LEFT", -4, 0)
  v.status = text(v, 10, T.dim)
  v.status:SetPoint("TOPLEFT", 12, -36)
  v.status:SetWidth(W - 24)
  v.scroll, v.content = T:Scroll(v)
  v.scroll:SetPoint("TOPLEFT", 8, -70)
  v.scroll:SetPoint("BOTTOMRIGHT", -6, 8)
  return v
end

local function listRow(content, i)
  local r = listRows[i]
  if r then return r end
  r = CreateFrame("Button", nil, content)
  r:SetHeight(18)
  r.hl = r:CreateTexture(nil, "HIGHLIGHT")
  r.hl:SetAllPoints()
  r.hl:SetColorTexture(1, 1, 1, 0.06)
  r.name = text(r, 11)
  r.name:SetPoint("LEFT", 4, 0)
  r.name:SetPoint("RIGHT", -(2 * SIDE_W + 12), 0)
  r.vendor = text(r, 11, nil, "RIGHT")
  r.vendor:SetPoint("RIGHT", -4, 0)
  r.vendor:SetWidth(SIDE_W)
  r.ah = text(r, 11, nil, "RIGHT")
  r.ah:SetPoint("RIGHT", r.vendor, "LEFT", -4, 0)
  r.ah:SetWidth(SIDE_W)
  r.value = text(r, 11, nil, "RIGHT")   -- (across both columns: a recipe that makes no item, its cost)
  r.value:SetPoint("RIGHT", -4, 0)
  r.value:SetWidth(2 * SIDE_W + 4)
  r:SetScript("OnClick", function(self)
    if not self.id then return end
    pinRecipe(self.id)
    showView("recipe")
  end)
  r:SetScript("OnEnter", function(self)
    local q = self.q
    GameTooltip:SetOwner(self, side())
    ns:TooltipAddLine(self.recName or "?", 1, 1, 1)
    if q and q.cost then ns:AddTooltipDoubleLine(GameTooltip, "Materials", ns.Money(q.cost), 0.8, 0.8, 0.8, 1, 1, 1) end
    for _, way in ipairs(q and { { "Auction house", q.ah, q.ahProfit, "ah" }, { "Vendor", q.vendor, q.vendorProfit, "vendor" }, { "Disenchanted", q.deCounts and q.de, q.deProfit, "disenchant" } } or {}) do
      if way[2] then
        local shown = ns.Money(way[2] * q.oq) .. (way[3] and ("  " .. signed(way[3])) or "")
        local b = q.best == way[4] and 1 or 0.7
        ns:AddTooltipDoubleLine(GameTooltip, way[1], shown, 0.8 * b, 0.8 * b, 0.8 * b, b, b, b)
      end
    end
    ns:TooltipAddLine("Click for its details", 0.5, 0.83, 0.61)
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", hideTip)
  listRows[i] = r
  return r
end

local function drawList(v)
  local sort = listSort()
  for _, h in ipairs(v.heads) do
    local on = h.key == sort
    local c = on and T.accent or T.dim
    h.fs:SetText(ns.LocalizeText(h.label) .. (on and " v" or ""))
    h.fs:SetTextColor(c[1], c[2], c[3], 1)
  end
  local rows = ns.CraftListRows(listData, state.list, state.onlyProfit, sort)
  local w = v.scroll:GetWidth() or 0
  if w < 50 then w = W - 14 end   -- (not laid out yet the first time)
  w = w - 12
  for i, e in ipairs(rows) do
    local r = listRow(v.content, i)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", 0, -(i - 1) * 18)
    r:SetWidth(w)
    r.id, r.q, r.recName = e.rec.id, e.q, e.rec.n
    r.name:SetText((e.q.out and e.q.best == "disenchant" and "|cffb48ef0DE|r " or "") .. colorName(e.rec))
    if e.q.out then
      local a, b = ns.CraftSideTexts(e.q, e.rec.learned)
      r.ah:SetText(a); r.vendor:SetText(b); r.value:SetText("")
    else
      r.ah:SetText(""); r.vendor:SetText(""); r.value:SetText(ns.CraftRowText(e.q, e.rec.learned))
    end
    r:Show()
  end
  for i = #rows + 1, #listRows do listRows[i]:Hide() end
  v.content:SetHeight(math.max(10, #rows * 18))
  if v.scroll.UpdateScrollBar then v.scroll:UpdateScrollBar() end
  if listData then
    v.status:SetText(#rows == 0 and ns.LocalizeText("Nothing matches. Try All, or untick Only profitable.")
      or ns.LocalizeText(sort == "ah" and "%d recipes, most auction house profit first" or sort == "vendor" and "%d recipes, most vendor profit first"
        or "%d recipes, most profit first"):format(#rows))
  end
end

local listStamp, listProf, listAt
-- quiet: an update for new prices, with the list left as it is until the new one is ready.
refreshList = function(force, quiet)
  local v = panel and panel.listView
  if not (v and v:IsShown()) then return end
  v.which:SetValue(state.list)
  v.only:SetChecked(state.onlyProfit)
  local prof = openProfession()
  local with = flagsNow() .. prof
  local same = listData and listFlags == with
  listProf = prof
  if not force and same and not due(listStamp, listAt, LIST_WAIT) then drawList(v); return end
  if listRun and not listRun.stopped then ns.StopSlices(listRun) end
  listStamp, listFlags, listAt = valuesStamp(), with, GetTime()
  if not (quiet and same) then v.status:SetText(ns.LocalizeText("Working out every recipe's profit...")) end
  local TS = C_TradeSkillUI
  local ids = TS and call(TS.GetAllRecipeIDs) or {}
  if ns.FreshValues then ns.FreshValues() end
  local opts = quoteOpts()
  listRun = ns.RunInSlices("Profession window: most profit", function()
    local out = {}
    for _, id in ipairs(ids) do
      local rec = gameRecipe(id)
      if rec and rec.r and #rec.r > 0 then
        local q = ns:RecipeQuote(rec, opts)
        if q then out[#out + 1] = { rec = rec, q = q } end
      end
      ns.MaybeYield()
    end
    local function key(e) return e.q.profit or (e.q.cost and -e.q.cost) or -math.huge end
    ns.SortInSlices(out, function(a, b) return key(a) > key(b) end)
    return out
  end, function(out)
    listData = out
    if panel and panel.listView:IsShown() then drawList(panel.listView) end
  end)
end

showView = function(view)
  state.view = view
  if not panel then return end
  panel.recipeTab:SetSelected(view == "recipe")
  panel.listTab:SetSelected(view == "list")
  panel.recipeView:SetShown(view == "recipe")
  panel.listView:SetShown(view == "list")
  if view == "list" then refreshList() else refresh(true) end
end

local function buildPanel()
  local pf = ProfessionsFrame
  local f = CreateFrame("Frame", "ForeverLedgerCraftPanel", pf)
  f:SetSize(W, 500)
  f:EnableMouse(true)
  T:Fill(f, T.bg)
  T:Border(f)
  local strip = CreateFrame("Frame", nil, f)
  strip:SetPoint("TOPLEFT", 1, -1)
  strip:SetPoint("TOPRIGHT", -1, -1)
  strip:SetHeight(28)
  T:Fill(strip, T.header)
  f.recipeTab = T:Tab(strip, ns.LocalizeText("This recipe"), function() pinned, pinnedFrom = nil, nil; showView("recipe") end)
  f.recipeTab:SetPoint("LEFT", 4, 0)
  f.listTab = T:Tab(strip, ns.LocalizeText("Most profit"), function() showView("list") end)
  f.listTab:SetPoint("LEFT", f.recipeTab, "RIGHT", 0, 0)
  f.close = T:Button(strip, "x", 22, function() closePanel(true) end, 22)
  f.close:SetPoint("RIGHT", -3, 0)
  f.close:HookScript("OnEnter", function(self) tip(self, "Hide the panel", "The coin tab beside the profession window brings it back.") end)
  f.close:HookScript("OnLeave", hideTip)
  T:DecorateWindow(f, nil, strip)
  f.recipeView = buildRecipeView(f)
  f.listView = buildListView(f)
  f.listView:Hide()

  -- The selected recipe and today's prices, checked a few times a second while shown.
  local wait = 0
  f:SetScript("OnUpdate", function(_, elapsed)
    wait = wait - elapsed
    if wait > 0 then return end
    wait = 0.25
    if concealed(ProfessionsFrame) then return end
    -- Another addon opened its panel (it may not find our slot to close us), or moved
    -- the tab strip back beside the window.
    local bar = _G.ProfessionsFrameTabSideBar
    if bar and tabSlot then
      if bar.selTab ~= tabSlot then closePanel(false); return end
      dockBar(f)
    end
    if state.view == "recipe" then refresh()
    elseif listProf and listProf ~= openProfession() then refreshList(true)
    elseif listData and (not listRun or listRun.stopped) and due(listStamp, listAt, LIST_WAIT) then refreshList(true, true) end
  end)
  f:SetScript("OnShow", function() shownID = nil; showView(state.view) end)
  return f
end

-- Places the panel right beside the window, as tall as it: the tab strip moves to its edge,
-- and other addons' tabs left beside the window (a recipe book, a trainer tab) are covered while it shows.
local function place()
  local pf = ProfessionsFrame
  panel:ClearAllPoints()
  panel:SetPoint("TOPLEFT", pf, "TOPRIGHT", 1, 0)   -- right at the edge, over other addons' tabs there (Frank, December 2)
  panel:SetFrameLevel(pf:GetFrameLevel() + 20)
  if coverOthers then coverOthers() end
  panel:SetHeight(math.max(420, pf:GetHeight() or 500))
end

---------------------------------------------------------------------------
-- Our tab on the tab strip beside the profession window, shared with other addons
---------------------------------------------------------------------------
-- All the Things and Profession Shopping List share one strip beside the window, the
-- global ProfessionsFrameTabSideBar: .Tabs by slot (1 and 2 are theirs), .selTab = the
-- open one's slot or 0. The open addon docks the strip, with Forever's profession tabs
-- moved into it, to its own panel's right edge; opening one closes the open one by
-- calling its tab's OnMouseUp. We join with a tab of our own, so one panel shows at a
-- time and the tabs stay at the outer edge (Frank, November 30).


local FOREVER_TABS = { "Overview", 1, 2, 3, 4, 5, 6, 7 }

local function sideBar()
  local bar = _G.ProfessionsFrameTabSideBar
  if not bar then
    local pf = ProfessionsFrame
    bar = CreateFrame("Frame", nil, pf)
    bar:SetWidth(1)
    bar:SetPoint("TOPLEFT", pf, "TOPRIGHT")
    bar:SetPoint("BOTTOMLEFT", pf, "BOTTOMRIGHT")
    _G.ProfessionsFrameTabSideBar = bar
  end
  bar.Tabs = bar.Tabs or {}
  bar.selTab = bar.selTab or 0
  if not (tabSlot and bar.Tabs[tabSlot] == tab) then
    local i = 3
    while bar.Tabs[i] and bar.Tabs[i] ~= tab do i = i + 1 end
    tabSlot = i
    bar.Tabs[i] = tab
  end
  return bar
end

-- Forever's own profession tabs go into the strip where they stand, so they follow it.
-- Never in combat: the game's tabs may be protected.
local function adoptGameTabs(bar)
  if InCombatLockdown() then return end
  local left, top = bar:GetLeft(), bar:GetTop()
  if not (left and top) then return end
  for _, key in ipairs(FOREVER_TABS) do
    local t = ProfessionsFrame["Professions" .. key .. "Tab"]
    if t and t.GetParent and t:GetParent() ~= bar then
      local l, tp = t:GetLeft(), t:GetTop()
      if l and tp then
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", bar, "TOPLEFT", l - left, tp - top)
        t:SetParent(bar)
      end
    end
  end
end

dockBar = function(to)
  local bar = _G.ProfessionsFrameTabSideBar
  if not bar or InCombatLockdown() then return end
  local _, rel = bar:GetPoint(1)
  if rel == to then return end
  bar:ClearAllPoints()
  bar:SetPoint("TOPLEFT", to, "TOPRIGHT")
  bar:SetPoint("BOTTOMLEFT", to, "BOTTOMRIGHT")
  if ns.CraftNoteMove then ns.CraftNoteMove("strip moved to " .. ((to.GetName and to:GetName()) or "our panel")) end
end

-- Tab-sized frames standing in a column beside the window: other addons' tabs that
-- aren't on the strip (Frank's screenshot: a book tab that covered ours) and the game's
-- extras (the ? under the profession tabs). Each frame is checked in a pcall: some are
-- forbidden to addons.
-- Looked for among the window's own parts, the strip's and the screen's, which is where addons
-- put such tabs. (Until December 7 every frame in the game was checked, up to 30,000, about
-- ten times at each opening: slow with many addons.)
-- A frame counts when it lies over the column by more than a few pixels, wherever its own edge
-- is (Codex review, December 2: one 15 pixels to the left was missed and the coin went over it).
local OVERHANG = 6
local function columnFrames(left, right, top, bottom)
  local found, checked, walked = {}, {}, {}
  local function check(f)
    if f == tab or f == panel or f == ProfessionsFrame or f == ProfessionsFrame.CloseButton or not f:IsVisible() then return end
    local l, t, w, h = f:GetLeft(), f:GetTop(), f:GetWidth(), f:GetHeight()
    if l and t and w > 20 and w < 80 and h > 20 and h < 80
      and l + w > left + OVERHANG and l < right - OVERHANG and t - h < top - 1 and t > bottom then
      found[#found + 1] = f
    end
  end
  -- (A frame met at the last level is gone into again when the strip, which is one of the
  -- window's parts, reaches further: Codex review, December 7.)
  local function children(parent, levels)
    if (walked[parent] or 0) >= levels then return end
    walked[parent] = levels
    local ok, list = pcall(function() return { parent:GetChildren() } end)
    for _, f in ipairs(ok and list or {}) do
      if not checked[f] then checked[f] = true; pcall(check, f) end
      if levels > 1 and f ~= panel and f ~= tab then children(f, levels - 1) end
    end
  end
  children(ProfessionsFrame, 2)
  if _G.ProfessionsFrameTabSideBar then children(_G.ProfessionsFrameTabSideBar, 2) end
  if UIParent then children(UIParent, 1) end
  return found
end

-- Where the game's tabs stand, from the strip's left edge: x, the gap between two tabs,
-- the tabs' size, and the shown ones.
local function gameTabs(bar)
  local shown, prevTop, step, size, x = {}
  for _, key in ipairs(FOREVER_TABS) do
    local t = ProfessionsFrame["Professions" .. key .. "Tab"]
    if t and t.IsShown and t:IsShown() and t:GetTop() and t:GetLeft() then
      if prevTop and not step then step = prevTop - t:GetTop() end
      prevTop = t:GetTop()
      size = size or t:GetWidth()
      x = x or (t:GetLeft() - (bar:GetLeft() or 0))
      shown[#shown + 1] = t
    end
  end
  step = (step and step > 20 and step < 90) and step or 48
  size = (size and size > 20 and size < 70) and size or 36
  return x or 0, step, size, shown
end

-- The panel over other addons' tabs left beside the window (Frank, December 2: the book and
-- the ? drew on top of it): its strata and level raised above theirs.
local STRATA = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }
coverOthers = function()
  local pf = ProfessionsFrame
  local right, top, bottom = pf:GetRight(), pf:GetTop(), pf:GetBottom()
  if not (right and top and bottom and panel) then return end
  local strata, level = panel:GetFrameStrata(), pf:GetFrameLevel() + 20
  local seen = 0
  for _, f in ipairs(columnFrames(right + 1, right + 97, top, bottom - 60)) do
    local p, ours = f, false
    for _ = 1, 12 do
      if not p then break end
      if p == panel then ours = true; break end
      p = p.GetParent and p:GetParent()
    end
    if not ours then
      seen = seen + 1
      local s = f:GetFrameStrata()
      if (STRATA[s] or 0) > (STRATA[strata] or 0) then strata, level = s, f:GetFrameLevel() + 5
      elseif s == strata then level = math.max(level, f:GetFrameLevel() + 5) end
    end
  end
  if strata ~= panel:GetFrameStrata() then panel:SetFrameStrata(strata) end
  panel:SetFrameLevel(math.min(level, 9000))
  panel.covered = ("%s %d, over %d"):format(strata, panel:GetFrameLevel(), seen)
end

-- Under the lowest tab in the column: the game's and other addons' on the strip, and,
-- while the strip is beside the window, anything else there too (Frank's Forever Recipe
-- Book and What Can I Train? tabs stay beside the window when the strip moves, so at a
-- panel's edge ours goes straight under the strip's tabs, with no gap).
local ROOM_ABOVE = 6   -- the coin may stand this far over the window's top edge: nothing is there
-- What stands where the coin could go while the strip is beside the window.
local function coinColumn(bar, x, size)
  local left = (bar:GetLeft() or 0) + x
  return columnFrames(left, left + (tab.dressW or size), (bar:GetTop() or 0) + ROOM_ABOVE, (ProfessionsFrame:GetBottom() or 0) - 60)
end

-- The coin tab dressed like the game's tabs (Frank, December 2: "the same size/border as the other
-- icons"): their textures are read from the tabs themselves, nothing copied by hand. A texture the
-- same on most tabs is the frame's art; the one different on every tab is the icon; the tab that
-- differs from the rest is the open profession's, and its art is the lit look.
local function regionInfo(r, t)
  local kind = r.GetObjectType and r:GetObjectType()
  if kind ~= "Texture" then return { skip = true, key = tostring(kind) } end
  local info = { shown = r:IsShown() and true or false, alpha = r:GetAlpha() }
  local a = r.GetAtlas and r:GetAtlas()
  if a and a ~= "" then info.atlas = a else info.file = r:GetTexture() end
  info.key = (info.atlas and ("a:" .. info.atlas)) or (info.file and ("t:" .. tostring(info.file))) or "none"
  info.layer, info.sub = r:GetDrawLayer()
  info.blend = r:GetBlendMode()
  info.color = { r:GetVertexColor() }
  info.coord = { r:GetTexCoord() }
  local l, tp, rt, bt, tl, tt = r:GetLeft(), r:GetTop(), r:GetRight(), r:GetBottom(), t:GetLeft(), t:GetTop()
  if l and tp and rt and bt and tl and tt then
    info.x, info.y, info.w, info.h = l - tl, tp - tt, rt - l, tp - bt
  end
  return info
end

local function applyInfo(tex, info)
  tex:SetDrawLayer(info.layer or "ARTWORK", info.sub or 0)
  if info.atlas then tex:SetAtlas(info.atlas) else tex:SetTexture(info.file) end
  if not info.atlas and info.coord and #info.coord == 8 then tex:SetTexCoord(unpack(info.coord)) end
  if info.blend then tex:SetBlendMode(info.blend) end
  if info.color and info.color[1] then tex:SetVertexColor(info.color[1], info.color[2], info.color[3], info.color[4] or 1) end
  tex:SetAlpha(info.alpha or 1)
  tex:ClearAllPoints()
  if info.w and info.w > 0 and info.h > 0 then
    tex:SetPoint("TOPLEFT", tab, "TOPLEFT", info.x, info.y)
    tex:SetSize(info.w, info.h)
  else
    tex:SetAllPoints(tab)
  end
  tex:SetShown(info.shown)
end

local function dressTab(shown)
  if tab.dressed or InCombatLockdown() then return end
  -- Tabs of one kind: the most common number of textures.
  local byCount, best = {}, nil
  for _, t in ipairs(shown) do
    local n = select("#", t:GetRegions())
    byCount[n] = (byCount[n] or 0) + 1
    if not best or byCount[n] > byCount[best] then best = n end
  end
  local tabs = {}
  for _, t in ipairs(shown) do if select("#", t:GetRegions()) == best then tabs[#tabs + 1] = t end end
  if #tabs < 3 or not best or best == 0 then tab.dressNote = "not copied (" .. #tabs .. " game tabs alike)"; return end
  local infos = {}
  for i, t in ipairs(tabs) do
    infos[i] = {}
    for j, r in ipairs({ t:GetRegions() }) do infos[i][j] = regionInfo(r, t) end
  end
  -- The icon: different on every tab; the biggest such texture.
  local icon, iconArea
  for j = 1, best do
    local seen, distinct = {}, true
    for i = 1, #tabs do
      local k = infos[i][j].key
      if infos[i][j].skip or seen[k] then distinct = false; break end
      seen[k] = true
    end
    local inf = infos[1][j]
    local area = (inf.w or 0) * (inf.h or 0)
    if distinct and (not icon or area > iconArea) then icon, iconArea = j, area end
  end
  -- The lit tab: the one that differs most from what most tabs show.
  local diffs = {}
  for j = 1, best do
    if j ~= icon and not infos[1][j].skip then
      local count, major = {}, nil
      for i = 1, #tabs do
        local s = infos[i][j].key .. (infos[i][j].shown and "+" or "-")
        count[s] = (count[s] or 0) + 1
        if not major or count[s] > count[major] then major = s end
      end
      for i = 1, #tabs do
        if infos[i][j].key .. (infos[i][j].shown and "+" or "-") ~= major then diffs[i] = (diffs[i] or 0) + 1 end
      end
    end
  end
  -- The one the game says is picked; else the only one that differs. With several, one may just
  -- have art of its own (Codex review, December 2), so the coin gets its glow instead.
  local lit, normal, differ, picked, nPicked = nil, nil, 0, nil, 0
  for i, t in ipairs(tabs) do
    local ok, on = pcall(function() return t.GetChecked and t:GetChecked() end)
    on = ok and on == true
    if (diffs[i] or 0) > 0 then
      lit, differ = i, differ + 1
      if on then picked, nPicked = i, nPicked + 1 end
    elseif not normal and not on then normal = i end
  end
  if nPicked == 1 then lit = picked elseif differ > 1 then lit = nil end
  if not normal then tab.dressNote = "not copied (no tab like the others)"; return end
  -- Our own plain look goes; the game's art comes in.
  for _, r in ipairs(tab.plain or {}) do r:Hide() end
  tab.art = {}
  for j = 1, best do
    if j ~= icon and not infos[normal][j].skip then
      local tex = tab:CreateTexture()
      tab.art[#tab.art + 1] = { tex = tex, normal = infos[normal][j], lit = lit and infos[lit][j] or nil }
      applyInfo(tex, infos[normal][j])
    end
  end
  if icon then
    local inf = infos[normal][icon]
    tab.icon:SetDrawLayer(inf.layer or "ARTWORK", inf.sub or 0)
    tab.icon:ClearAllPoints()
    if inf.w and inf.w > 0 then
      tab.icon:SetPoint("TOPLEFT", tab, "TOPLEFT", inf.x, inf.y)
      tab.icon:SetSize(inf.w, inf.h)
    end
  end
  local w, h = tabs[normal]:GetSize()
  tab.dressW, tab.dressH = w, h
  tab.dressed, tab.litArt = true, lit ~= nil
  tab.dressNote = ("copied %d textures, icon %s, lit look %s"):format(#tab.art, icon and "yes" or "no", lit and "yes" or "no")
  for _, a in ipairs(tab.art) do
    if a.normal.layer == "HIGHLIGHT" and tab.hl then tab.hl:SetTexture(nil) end   -- the game's own hover look instead
  end
  if tab.checked ~= nil then setChecked(tab.checked) end
end

local function frameName(f)
  local ok, name = pcall(function() return f.GetDebugName and f:GetDebugName() or f:GetName() end)
  return (ok and name) or "?"
end

-- The coin's last moves, for /fl api (Frank, December 3: it still moved on profession switches).
local coinMoves = {}
local lastNote
local function noteMove(text)
  if text == lastNote then return end   -- (looked at again and again while the window is open)
  lastNote = text
  coinMoves[#coinMoves + 1] = ("%.1f %s"):format(GetTime and (GetTime() % 1000) or 0, text)
  if #coinMoves > 8 then table.remove(coinMoves, 1) end
end
ns.CraftNoteMove = noteMove

local placeTab
placeTab = function(bar, settled)
  local barTop = bar:GetTop()
  if not barTop then return end
  local x, step, size, shown = gameTabs(bar)
  -- The game hides its tabs for a moment while it switches professions: the coin stays put
  -- (Frank, December 3: it flashed below the window, under the other tabs, then came back).
  if #shown == 0 and tab.where then noteMove("kept (no game tabs)"); return end
  if #shown > 0 then dressTab(shown) end
  local game = {}
  for _, t in ipairs(shown) do game[t] = true end
  local lowest, first
  local others = {}   -- tabs and frames that aren't the game's (nor parts of them)
  local function consider(t, isGame)
    local tp = t:GetTop()
    if tp then
      tp = tp - barTop
      if not lowest or tp < lowest then lowest = tp end
      if isGame then
        if not first or tp > first then first = tp end
      elseif not game[t] and not game[t:GetParent() or 0] then
        others[#others + 1] = { f = t, top = tp, bottom = tp - (t:GetHeight() or 0) }   -- (from the strip's top)
      end
    end
  end
  for _, t in ipairs(shown) do consider(t, true) end
  for _, other in pairs(bar.Tabs) do
    if other ~= tab and type(other) == "table" and other.IsShown and other:IsShown() and other.GetTop then consider(other) end
  end
  local _, rel = bar:GetPoint(1)
  if rel == ProfessionsFrame then
    for _, f in ipairs(coinColumn(bar, x, size)) do consider(f) end
  end
  local height = tab.dressH or size
  tab:SetSize(tab.dressW or size, height)
  -- What the coin would lie over with its top at y, or nil.
  local function inTheWay(y)
    for _, o in ipairs(others) do
      if o.top > y - height + 1 and o.bottom < y - 1 then return o end
    end
  end
  -- Once placed, a move waits a moment and happens only if it still holds then: while the
  -- game switches professions its tabs stand somewhere else for a frame or two.
  local function apply(y, where)
    local p = tab.placed
    local same = p and math.abs(p.x - x) <= 1 and math.abs(p.y - y) <= 1
    if p and not same and not settled then
      local token = {}
      tab.pending = token
      C_Timer.After(0.3, function()
        if tab.pending == token and ProfessionsFrame:IsShown() then placeTab(bar, true) end
      end)
      noteMove(("waiting (%s %d)"):format(where, math.floor(y + 0.5)))
      return
    end
    tab.pending = nil
    if same and tab:GetNumPoints() > 0 then return end
    tab:ClearAllPoints()
    tab:SetPoint("TOPLEFT", bar, "TOPLEFT", x, y)
    tab.placed = { x = x, y = y }
    noteMove(("%s %d, strip on %s"):format(where, math.floor(y + 0.5), frameName(select(2, bar:GetPoint(1)) or bar)))
  end
  -- Above the game's top tab when there's room and nothing else is in that spot (Frank,
  -- December 1): then it stays put whatever the other addons put under the tabs.
  if first then
    local y = math.max(first + size + math.min(8, math.max(4, step - size)), first + height + 1)   -- just above it, a small gap
    local blocker
    if y > ROOM_ABOVE then
      blocker = "no room"
    else
      local o = inTheWay(y)
      blocker = o and frameName(o.f)
    end
    if not blocker then
      tab.where = "above"
      apply(y, "above")
      return
    end
    tab.where = ("under (top game tab %d below the top, step %d, size %d; in the way: %s)"):format(
      math.floor(-first + 0.5), math.floor(step + 0.5), math.floor(size + 0.5), blocker)
  else
    tab.where = "under"
  end
  local y = lowest and (lowest - step) or -52
  for _ = 1, #others do   -- (a taller frame than a tab: under its bottom edge)
    local o = inTheWay(y)
    if not o then break end
    y = o.bottom - 4
  end
  apply(y, "under")
end
placeTab = ns.Timed("Profession window: the coin tab", placeTab)

-- An addon's tab can come, show or move at any time (Codex review, November 30: one added
-- after our last look covered the coin for good). Called every second while the window is
-- open: a cheap look at the strip's tabs and how many frames there are, the whole look only
-- when that changed, or every LOOK_SECONDS.
local LOOK_SECONDS = 5
local stripSeen, stripAt
local function watchTab()
  local bar = _G.ProfessionsFrameTabSideBar
  if not (bar and tab and bar.Tabs and tab:IsShown()) then return end
  local n, sum = 0, 0
  for slot, t in pairs(bar.Tabs) do
    if t ~= tab and type(t) == "table" and t.IsShown and t:IsShown() and t.GetTop then
      n, sum = n + 1, sum + (tonumber(slot) or 0) * 7 + math.floor((t:GetTop() or 0) + 0.5)
    end
  end
  local function count(f) return f and f.GetNumChildren and f:GetNumChildren() or 0 end
  local seen = ("%d:%d:%d:%d:%d"):format(n, sum, count(bar), count(ProfessionsFrame), count(UIParent))
  if seen == stripSeen and stripAt and GetTime() - stripAt < LOOK_SECONDS then return end
  stripSeen, stripAt = seen, GetTime()
  placeTab(bar)
end
ns._craftTest.columnFrames, ns._craftTest.placeTab, ns._craftTest.watchTab = columnFrames, placeTab, watchTab   -- (tests)
ns._craftTest.setTab = function(t) tab, stripSeen = t, nil end

-- For /fl api: the frames beside the window that aren't the game's tabs or on the strip.
local function strayNames(bar)
  local x, _, size = gameTabs(bar)
  local _, rel = bar:GetPoint(1)
  if rel ~= ProfessionsFrame then return "(close the panel to look)" end
  local mine = {}
  for _, key in ipairs(FOREVER_TABS) do mine[ProfessionsFrame["Professions" .. key .. "Tab"] or 0] = true end
  for _, t in pairs(bar.Tabs or {}) do mine[t] = true end
  local names = {}
  for _, f in ipairs(coinColumn(bar, x, size)) do
    if not mine[f] and not mine[f:GetParent() or 0] then
      names[#names + 1] = frameName(f)
    end
  end
  return #names > 0 and table.concat(names, ", ") or "none"
end

setChecked = function(on)
  if not tab then return end
  tab.checked = on
  if tab.dressed then
    for _, a in ipairs(tab.art) do applyInfo(a.tex, (on and a.lit) or a.normal) end
    tab.glow:SetShown(on and not tab.litArt)
    tab.icon:SetDesaturated(false)
  else
    tab.glow:SetShown(on); tab.icon:SetDesaturated(not on)
  end
end

openPanel = function(byHand)
  if byHand then ns.db.settings.craftPanel = true end
  local bar = sideBar()
  local other = bar.selTab ~= tabSlot and bar.Tabs[bar.selTab]
  if type(other) == "table" and other.GetScript then
    local close = other:GetScript("OnMouseUp")
    if close then pcall(close, other) end
  end
  bar.selTab = tabSlot
  place()
  if panel:IsShown() then showView(state.view) else panel:Show() end
  dockBar(panel)
  placeTab(bar)   -- at the panel's edge: straight under the strip's tabs
  C_Timer.After(0.5, function() if panel and panel:IsShown() and not concealed(ProfessionsFrame) then coverOthers() end end)
  setChecked(true)
end

closePanel = function(byHand)
  if byHand then ns.db.settings.craftPanel = false end
  local bar = _G.ProfessionsFrameTabSideBar
  if bar and bar.selTab == tabSlot then
    bar.selTab = 0
    dockBar(ProfessionsFrame)
  end
  if panel then panel:Hide() end
  setChecked(false)
  -- Next frame, once another addon that closed ours has moved the strip to its window.
  C_Timer.After(0, function() if bar and tab and ProfessionsFrame:IsShown() then placeTab(bar) end end)
end

local function buildTab()
  local pf = ProfessionsFrame
  local bar = _G.ProfessionsFrameTabSideBar or pf
  -- A plain frame with OnMouseUp only: the other addons close the open panel by calling
  -- its tab's OnMouseUp (with no mouse button), a real click passes one.
  tab = CreateFrame("Frame", "ForeverLedgerCraftTab", bar)
  tab:EnableMouse(true)
  tab:SetSize(36, 36)
  tab:SetFrameLevel(pf:GetFrameLevel() + 10)
  tab.plain = { T:Fill(tab, T.bg) }
  T:Border(tab)
  for _, b in ipairs(tab.borders or {}) do tab.plain[#tab.plain + 1] = b end
  tab.icon = tab:CreateTexture(nil, "ARTWORK")
  tab.icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  tab.icon:SetPoint("TOPLEFT", 3, -3)
  tab.icon:SetPoint("BOTTOMRIGHT", -3, 3)
  tab.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  tab.glow = tab:CreateTexture(nil, "OVERLAY")
  tab.glow:SetTexture("Interface\\Buttons\\CheckButtonHilight")
  tab.glow:SetBlendMode("ADD")
  tab.glow:SetAllPoints(tab.icon)
  tab.glow:Hide()
  local hl = tab:CreateTexture(nil, "HIGHLIGHT")
  hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
  hl:SetBlendMode("ADD")
  hl:SetAllPoints(tab.icon)
  tab.hl = hl
  tab:SetScript("OnMouseUp", function(self, mouse)
    if mouse and not self:IsMouseOver() then return end   -- pressed here, let go elsewhere
    local byHand = mouse ~= nil
    if panel and panel:IsShown() then closePanel(byHand) else openPanel(byHand) end
  end)
  tab:SetScript("OnEnter", function(self)
    tip(self, "Crafting profits", "Forever Ledger's panel: what each recipe costs and brings, and the recipes with the most profit. Click to show or hide it.", "ANCHOR_RIGHT")
  end)
  tab:SetScript("OnLeave", hideTip)
  setChecked(false)
  -- The window showing: the overview (K) opens with no TRADE_SKILL_SHOW, so the coin is set up here too.
  pf:HookScript("OnShow", function() C_Timer.After(0, function() ns:RefreshCraftPanel() end) end)
  -- The window closing: the strip goes back beside it (All the Things does the same).
  pf:HookScript("OnHide", function()
    local b = _G.ProfessionsFrameTabSideBar
    if b and b.selTab == tabSlot then b.selTab = 0; dockBar(pf) end
    setChecked(false)
  end)
end

local fill = ns.Timed("Profession window: the recipe's panel", function(id)
  fillRecipe(panel.recipeView, id)
  safePriceReagents()
end)
refresh = function(force)
  if not (panel and panel:IsShown() and state.view == "recipe") then return end
  local id, flags = shownRecipeID(), flagsNow()
  if not force and id == shownID and flags == shownFlags and not due(shownStamp, shownAt, PRICE_WAIT) then return end
  shownID, shownFlags, shownStamp, shownAt = id, flags, valuesStamp(), GetTime()
  fill(id)
end

-- While the window is open: new prices on the rows and the game's materials, whether or not
-- the panel shows, and the whole set-up once a window another addon had hidden is shown.
local watcher, setUpLater
local function watchWindow()
  if watcher then return end
  watcher = CreateFrame("Frame", nil, ProfessionsFrame)
  local wait = 0
  watcher:SetScript("OnUpdate", function(_, elapsed)
    wait = wait - elapsed
    if wait > 0 then return end
    wait = 1
    if concealed(ProfessionsFrame) then setUpLater = true; return end
    if not setUpLater and not InCombatLockdown() then watchTab() end
    if setUpLater then
      setUpLater = nil
      ns:RefreshCraftPanel()
      redrawRows(); safePriceReagents()
    elseif (setting("craftRows", true) or setting("craftReagents", true)) and due(quoteStamp, quoteAt, PRICE_WAIT) then
      redrawRows(); safePriceReagents()
    end
  end)
end

local settleToken

function ns:RefreshCraftPanel()
  local pf = ProfessionsFrame
  if not (pf and ns.db) then return end
  if not panel then panel = buildPanel(); buildTab() end
  watchWindow()
  if not pf:IsShown() then return end
  if concealed(pf) then setUpLater = true; return end
  setUpLater = nil
  local bar = sideBar()
  if tab:GetParent() ~= bar then tab:SetParent(bar); tab:SetFrameLevel(pf:GetFrameLevel() + 10) end
  adoptGameTabs(bar)
  placeTab(bar)
  tab:Show()
  local mine = bar.selTab == tabSlot
  if not setting("craftPanel", true) then
    if panel:IsShown() then closePanel(false) end
  elseif panel:IsShown() and mine then
    place(); showView(state.view); dockBar(panel)
  elseif bar.selTab == 0 or mine then
    openPanel(false)   -- open by default, unless another addon's panel is open
  else
    panel:Hide(); setChecked(false)
  end
  -- Other addons may add their tab a moment later: our tab goes under theirs. (The window
  -- showing and the profession opening both come here: only the last one's looks count.)
  local token = {}
  settleToken = token
  for _, wait in ipairs({ 0.5, 2 }) do
    C_Timer.After(wait, function()
      if settleToken ~= token or concealed(pf) then return end
      if tab and pf:IsShown() then placeTab(sideBar()) end
      if panel and panel:IsShown() then coverOthers() end   -- their tabs may show after ours
    end)
  end
end

local function setup()
  if not (ProfessionsFrame and ns.db) then return end
  hookRows()
  hookReagents()
  ns:RefreshCraftPanel()
end

-- The window's size and where its search box and Create All button are, for /fl api (Frank,
-- December 7: now and then both are far too wide until a /reload).
local function windowShape()
  local pf = ProfessionsFrame
  if not pf then return "not loaded" end
  local function rect(f)
    if not f then return "none" end
    local ok, t = pcall(function()
      return ("%dx%d at %d,%d%s"):format(f:GetWidth() or 0, f:GetHeight() or 0, f:GetLeft() or -1, f:GetTop() or -1, f:IsVisible() and "" or " hidden")
    end)
    return ok and t or "?"
  end
  local page = pf.CraftingPage or {}
  return ("window %s, scale %.2f, alpha %.2f; list %s; search %s; small search %s; Create All %s; Create %s; recipe %s"):format(rect(pf),
    pf:GetScale() or 0, pf:GetAlpha() or 0, rect(page.RecipeList), rect(page.RecipeList and page.RecipeList.SearchBox),
    rect(page.MinimizedSearchBox), rect(page.CreateAllButton), rect(page.CreateButton), rect(page.SchematicForm))
end

-- What /fl api says about the profession window: which parts we found.
function ns.CraftPanelReport()
  local list = recipeList()
  local listSelect = (list and list.SelectRecipe) and (selectWorks and "yes" or "found") or "no"
  -- The shared tab strip: our slot, the open one, and how many of the game's tabs are in it.
  local bar, strip = _G.ProfessionsFrameTabSideBar, "no"
  if bar then
    local moved, others = 0, 0
    for _, key in ipairs(FOREVER_TABS) do
      local t = ProfessionsFrame and ProfessionsFrame["Professions" .. key .. "Tab"]
      if t and t.GetParent and t:GetParent() == bar then moved = moved + 1 end
    end
    for i, t in pairs(bar.Tabs or {}) do if t ~= tab then others = others + 1 end end
    strip = ("our slot %s, open %s, game tabs in it %d, other addons %d; coin %s, look %s, panel at %s; also beside the window: %s; coin's last moves (seconds): %s"):format(tostring(tabSlot), tostring(bar.selTab), moved, others, tostring(tab and tab.where), tostring(tab and tab.dressNote), tostring(panel and panel.covered), strayNames(bar), #coinMoves > 0 and table.concat(coinMoves, ", ") or "none")
  end
  return ("window %s, recipe rows %s, selected recipe %s, select from our list %s, material prices %s, open profession %s, tab strip: %s; shape: %s"):format(
    ProfessionsFrame and "yes" or "no", hookedBox and "yes" or (list and list.ScrollBox and "found, not hooked" or "no"),
    selectedRecipeID() and "yes" or "no", listSelect, reagentsFound and "yes" or (hookedForm and "not seen yet" or "no"), openProfession(), strip, windowShape())
end

ns:On("TRADE_SKILL_SHOW", function() C_Timer.After(0, setup) end)
ns:On("ADDON_LOADED", function(name) if name == "Blizzard_Professions" then C_Timer.After(0, setup) end end)
-- Loaded before us by another addon: that event has passed (Codex review, December 2).
ns:OnReady(function() if ProfessionsFrame then C_Timer.After(0, setup) end end)
-- A new recipe or a skill point: colors and what's learned change. The game sends the same
-- update after every bag change (a craft, an auction bought or collected), when only how many
-- you have does: then just the panel's recipe is filled in again.
local pending, learnedNew, lastSkill = false, false, nil
local function skillNow()
  local TS = C_TradeSkillUI
  local base = TS and call(TS.GetBaseProfessionInfo)
  if type(base) ~= "table" then return "?" end
  return ("%s:%s:%s"):format(tostring(base.professionID), tostring(base.skillLevel), tostring(base.maxSkillLevel))
end
local function listUpdated()
  if pending or not panel then return end
  pending = true
  C_Timer.After(0.5, function()
    pending = false
    local pf = ProfessionsFrame
    if not pf:IsShown() or concealed(pf) then return end
    local skill = skillNow()
    if learnedNew or skill ~= lastSkill then
      learnedNew, lastSkill = false, skill
      forgetQuotes()
      listData = nil
      redrawRows()
      safePriceReagents()
      if panel:IsShown() and state.view == "list" then refreshList(true) end
    end
    refresh(true)
  end)
end
ns:On("TRADE_SKILL_LIST_UPDATE", listUpdated)
ns:On("NEW_RECIPE_LEARNED", function() learnedNew = true; listUpdated() end)
-- Closed in combat, the tab strip couldn't move back beside the window (Codex review,
-- November 30): done as the fight ends.
ns:On("PLAYER_REGEN_ENABLED", function()
  local pf, bar = ProfessionsFrame, _G.ProfessionsFrameTabSideBar
  if not (pf and bar and panel and tab) then return end
  local _, rel = bar:GetPoint(1)
  if rel == panel and not panel:IsShown() then dockBar(pf) end
  if pf:IsShown() and not concealed(pf) then adoptGameTabs(bar); placeTab(bar) end
end)
