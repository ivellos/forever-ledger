local _, ns = ...

---------------------------------------------------------------------------
-- Recipes after a hotfix (Frank, December 8: Blizzard cut the materials of 191 recipes in one
-- go). A character's saved recipes were only read again when that character opened the
-- profession window, and a recipe once in the recipe book was never read again, so costs,
-- values and shopping lists kept the old amounts. Two ways to the new ones:
-- 1. ForeverHotfixes.lua: where materials from before a known hotfix are still saved, came
--    from a sync partner or are built in, the new ones replace them.
-- 2. The game itself, once a session: every recipe saved or built in is asked about over many
--    frames a while after login, so a later hotfix needs no update of the addon. What the
--    game can't say then is asked again when that profession's window opens.
---------------------------------------------------------------------------

-- The same materials in any order give the same text; none of an item is as if not there.
local function matsKey(r)
  local by, parts = {}, {}
  for _, m in ipairs(r or {}) do
    local id, n = m[1], m[2] or 1
    if id and n > 0 then by[id] = (by[id] or 0) + n end
  end
  for id, n in pairs(by) do parts[#parts + 1] = id .. ":" .. n end
  table.sort(parts)
  return table.concat(parts, ",")
end
ns.RecipeMatsKey = matsKey

local function parse(text)
  local out = {}
  for id, n in text:gmatch("(%d+):(%d+)") do out[#out + 1] = { tonumber(id), tonumber(n) } end
  return out
end

-- [recipeID] = { now = text, old = { [materials key] = true } }, made at first use.
local fixes
local function fixFor(id)
  if not fixes then
    fixes = {}
    for rid, t in pairs(ns.FOREVER_RECIPE_FIXES or {}) do
      local f = { now = t[1], old = {} }
      for i = 2, #t do f.old[matsKey(parse(t[i]))] = true end
      fixes[rid] = f
    end
  end
  return fixes[id]
end
-- The new materials of a recipe whose saved ones are from before a hotfix, else nil.
function ns.RecipeFix(id, r)
  local f = fixFor(id)
  if f and f.old[matsKey(r)] then return parse(f.now) end
end

local function fixCatalog()
  local n = 0
  for _, c in ipairs(ns.FOREVER_CRAFTS or {}) do
    local new = ns.RecipeFix(c.id, c.r)
    if new then c.r = new; n = n + 1 end
  end
  return n
end
ns.FixRecipeCatalog = fixCatalog   -- (tests)
fixCatalog()   -- (before anything is worked out from it)

-- fn(recipeID, record) for every saved recipe: each character's, and the recipe book's.
local function eachSaved(db, fn)
  for _, c in pairs(db.chars or {}) do
    for _, p in pairs(c.profs or {}) do
      for id, rec in pairs(p.recipes or {}) do if type(rec) == "table" then fn(id, rec) end end
    end
  end
  for _, book in pairs(db.recipeBook or {}) do
    for id, rec in pairs(book) do if type(rec) == "table" then fn(id, rec) end end
  end
end

local checked = {}       -- [recipeID] = its materials, once the game has told us this session
local function copyOf(mats)
  local out = {}
  for i, m in ipairs(mats) do out[i] = { m[1], m[2] } end
  return out
end
local function sameMats(a, b)
  local same = type(a) == "table" and #a == #b
  for i = 1, same and #a or 0 do
    if a[i][1] ~= b[i][1] or (a[i][2] or 1) ~= b[i][2] then same = false; break end
  end
  return same or matsKey(a) == matsKey(b)   -- (the same in another order)
end

-- Whatever reads a recipe from the game (a profession window, the recipe book, the panel's
-- quotes) tells us, so a newer reading is what later fixes use (Codex review, December 12: an
-- answer kept from earlier in the session put an older list back over a newer capture).
function ns.NoteRecipeMats(id, mats)
  if type(id) == "number" and type(mats) == "table" and #mats > 0 then checked[id] = copyOf(mats) end
end

-- Everything worked out from recipes is out of date.
local function recipesChanged()
  ns.recipeBookStamp = (ns.recipeBookStamp or 0) + 1
  if ns.ForgetRecipeIndex then ns:ForgetRecipeIndex() end
  if ns.usage and ns.BuildUsageIndex then ns:BuildUsageIndex() end
  if ns.InvalidateValues then ns:InvalidateValues() end
  if ns.ForgetWritCosts then ns.ForgetWritCosts() end
end

-- At login and after a sync or an import (a partner whose addon is older still sends the old
-- materials): what the game said this session first, then the known hotfixes. Returns how
-- many were put right. quiet: the caller sees to the rest (the game check, when it ends).
function ns:FixSavedRecipes(db, quiet)
  local n = 0
  eachSaved(db, function(id, rec)
    local game = checked[id]
    local new
    if not game then new = ns.RecipeFix(id, rec.r)
    elseif not sameMats(rec.r, game) then new = copyOf(game) end
    if new then rec.r = new; n = n + 1 end
  end)
  if n > 0 and not quiet then
    recipesChanged()
    ns:Debug("Recipes: new materials after a hotfix for", n, "saved recipes")
  end
  return n
end
ns:OnReady(function() ns:FixSavedRecipes(ns.db) end)

---------------------------------------------------------------------------
-- The game's own materials
---------------------------------------------------------------------------
local WAIT = 25          -- seconds after login (the game and other addons are busy before)
local run, waiting       -- waiting: recipe IDs asked for while a check was going, or ALL
local ALL = {}
local count = { asked = 0, read = 0, changed = 0 }

-- ids: only these (the open profession's), or nil for every recipe saved or built in.
function ns:CheckRecipes(ids)
  local get = C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic
  if not (get and ns.db and ns.ReadSchematic) then return end
  if run and not run.stopped then
    -- (Every recipe outweighs a few; a few more are added to those already waiting.)
    if not ids or waiting == ALL then waiting = ALL
    else
      waiting = waiting or {}
      for _, id in ipairs(ids) do waiting[#waiting + 1] = id end
    end
    return
  end
  local only
  if ids then
    only = {}
    local any = false
    for _, id in ipairs(ids) do if not checked[id] then only[id] = true; any = true end end
    if not any then return end
  end
  run = ns.RunInSlices("Recipes: checked with the game", function()
    -- Each recipe once, with every place that has it. Saved records are only looked at
    -- here: a sync or an import while this runs can put others in their place (Codex review,
    -- December 12), so what the game says is written into the saved data at the end, as it
    -- is then. The built-in list stays the same tables.
    local where, list = {}, {}
    local function add(id, rec)
      if type(id) ~= "number" or checked[id] or (only and not only[id]) then return end
      local t = where[id]
      if not t then t = {}; where[id] = t; list[#list + 1] = id end
      t[#t + 1] = rec
    end
    eachSaved(ns.db, add)
    ns.MaybeYield()
    for _, c in ipairs(ns.FOREVER_CRAFTS or {}) do add(c.id, c) end
    local changed, catalog = 0, 0
    local builtIn = {}
    for _, c in ipairs(ns.FOREVER_CRAFTS or {}) do builtIn[c] = true end
    for _, id in ipairs(list) do
      ns.MaybeYield()
      count.asked = count.asked + 1
      local ok, s = pcall(get, id, false)
      local mats, ready = {}, false
      if ok then mats, ready = ns.ReadSchematic(s) end
      if ready and #mats > 0 then
        checked[id] = mats
        count.read = count.read + 1
        local differs = false
        for _, rec in ipairs(where[id]) do
          if not sameMats(rec.r, mats) then
            differs = true
            if builtIn[rec] then rec.r = copyOf(mats); catalog = catalog + 1 end
          end
        end
        if differs then
          changed = changed + 1
          for _, m in ipairs(mats) do ns:RememberItem(m[1]) end
        end
      end
    end
    -- (No pause from here to the end: the saved data as it is now.)
    local saved = ns:FixSavedRecipes(ns.db, true)
    return changed, catalog + saved
  end, function(changed, written)
    if changed > 0 then count.changed = count.changed + changed end
    if (written or 0) > 0 then
      recipesChanged()
      ns:Debug("Recipes: the game has other materials for", changed, "recipes, saved")
      if ns.RefreshUI then ns:RefreshUI() end
    end
    local more = waiting
    waiting = nil
    if more then C_Timer.After(0, function() ns:CheckRecipes(more ~= ALL and more or nil) end) end
  end)
end

function ns.RecipeCheckReport()
  if count.asked == 0 then return "not yet (25 seconds after login)" end
  return ("%d asked, %d answered, %d had other materials%s"):format(count.asked, count.read, count.changed,
    run and not run.stopped and ", still going" or "")
end
ns._recipeCheckTest = { forget = function()   -- (tests)
  wipe(checked)
  run, waiting, count = nil, nil, { asked = 0, read = 0, changed = 0 }
end }

local started
ns:On("PLAYER_ENTERING_WORLD", function()
  if started then return end
  started = true
  C_Timer.After(WAIT, function() ns:CheckRecipes() end)
end)
