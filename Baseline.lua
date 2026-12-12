-- Starting prices (issue #53, December 5; Frank approved): a 14-day usual price for every
-- item listed on each Forever auction house, from Blizzard's own auction data, bundled in
-- BaselineData.lua (tools/build-baseline.ps1). Used only where the player's own scans have
-- nothing yet, so a new player's tooltips, values and Deals work from the first scan:
--   * ns:GetPrice's last source, when the item has no record of our own at all;
--   * the tooltip's usual price, when our own history has fewer than 3 days;
--   * Deals' usual price (Shuffles.lua DealUsualPrice), when our own has too few days.
-- Never for what says to buy, craft or list: shuffles, buying limits, material costs, craft
-- profits and the sell suggestion need a price seen on the auction house (Prices.lua
-- ns:SeenPrice, Values.lua ns:SeenOption).
-- Always labelled "starting price", never saved, synced or given to other addons (API.lua
-- reads our own scans only). Settings, Global settings, Prices: startPrices turns it off.
local _, ns = ...

-- The realm type from the realm's name (ns.RealmName, the server part already gone):
-- "PvE" on the live servers is the Normal ruleset (Frank's, matched against his scans).
-- The others are guesses until players on those rulesets confirm them (/fl api).
local REALM_TYPES = { pve = "normal", normal = "normal", pvp = "pvp", rp = "rp", rppvp = "rppvp" }
function ns.BaselineRealmType(realm)
  if type(realm) ~= "string" then return end
  return REALM_TYPES[(realm:lower():gsub("[^%a]", ""))]
end

-- GetCurrentRegion: 1 Americas, 3 Europe (the regions Blizzard's data covers for Forever).
local REGIONS = { [1] = "us", [3] = "eu" }
function ns.BaselineRegion()
  if not GetCurrentRegion then return end
  local ok, r = pcall(GetCurrentRegion)
  return ok and REGIONS[r] or nil
end

-- "us|normal|Alliance", or nil when one part isn't known.
function ns.BaselineKey(region, realmType, faction)
  if not (region and realmType and faction) then return end
  return region .. "|" .. realmType .. "|" .. faction
end
function ns.BaselineMarket()
  local faction = ns.neutralAH and "Neutral" or (UnitFactionGroup and UnitFactionGroup("player"))
  return ns.BaselineKey(ns.BaselineRegion(), ns.BaselineRealmType(ns.RealmName and ns.RealmName()), faction)
end

-- A market's packed text into three tables by item ID: cheapest, typical, listed. Each
-- entry is "step.cheapest.typical.listed" in base 36 (typical and listed may be empty:
-- the same as cheapest, and none).
function ns.ParseBaseline(packed)
  local m, a, q, id, n = {}, {}, {}, 0, 0
  for step, cm, ca, cq in tostring(packed or ""):gmatch("(%w+)%.(%w+)%.(%w*)%.(%w*)") do
    id = id + tonumber(step, 36)
    local cheapest = tonumber(cm, 36)
    m[id] = cheapest
    a[id] = ca ~= "" and tonumber(ca, 36) or cheapest
    q[id] = cq ~= "" and tonumber(cq, 36) or 0
    n = n + 1
  end
  return { m = m, a = a, q = q, n = n }
end

-- Read once a market, when first asked.
local parsed, parsedFrom = {}, nil
local function market(key)
  local data = ns.BASELINE_DATA
  if not (key and data and data.markets) then return end
  if data ~= parsedFrom then parsed, parsedFrom = {}, data end
  local p = parsed[key]
  if p == nil then
    local e = data.markets[key]
    p = e and ns.ParseBaseline(e.d) or false
    if p then p.days = e.days or 0; e.d = nil end   -- (the text isn't needed once read)
    parsed[key] = p
  end
  return p or nil
end

local function on() return not (ns.db and ns.db.settings and ns.db.settings.startPrices == false) end

-- An item's starting price: typical (the usual price), cheapest, units usually listed,
-- days it's from, when it was made. Nil when there's none or it's turned off.
function ns:BaselinePrice(id, key)
  if not (id and on()) then return end
  local p = market(key or ns.BaselineMarket())
  local typical = p and p.a[id]
  if not typical or typical <= 0 then return end
  return typical, p.m[id], p.q[id], p.days, ns.BASELINE_DATA.made
end

-- The same as a PriceStats-like table, for Deals (Shuffles.lua judgeUsual).
function ns:BaselineStats(id, key)
  local typical, cheapest, listed, days = ns:BaselinePrice(id, key)
  if not typical then return end
  return { usual = typical, low = math.min(cheapest, typical), listed = listed, points = days, days = days, starting = true }
end

-- For /fl api: which starting prices this character gets, or why none.
function ns.BaselineReport()
  local data = ns.BASELINE_DATA
  if not (data and data.markets) then return "none bundled" end
  local region, realm = ns.BaselineRegion(), ns.RealmName and ns.RealmName()
  local key = ns.BaselineMarket()
  if not region then return ("none for this region (%s)"):format(tostring(GetCurrentRegion and GetCurrentRegion())) end
  if not key then return ("none for this realm (%s)"):format(tostring(realm)) end
  local p = market(key)
  local shown = key:gsub("|", "||") -- chat reads a single "|n" (us|normal) as a new line
  if not p then return ("none for %s"):format(shown) end
  return ("%s, %d items, %d days, made %s%s"):format(shown, p.n, p.days, date("%Y-%m-%d", data.made or 0),
    on() and "" or ", turned off")
end

-- Once the realm is known, the other regions' and realm types' prices are let go (each is
-- about 75 KB of text; a character never changes either without logging out).
ns:OnReady(function()
  local data = ns.BASELINE_DATA
  local region, realmType = ns.BaselineRegion(), ns.BaselineRealmType(ns.RealmName and ns.RealmName())
  if not (data and data.markets and region and realmType) then return end
  local keep = region .. "|" .. realmType .. "|"
  for key in pairs(data.markets) do
    if key:sub(1, #keep) ~= keep then data.markets[key] = nil end
  end
end)
