-- Profit Sort :: Domain :: Catalog :: sort order and filter evaluation
-- Pure ordering rules for the recipe list. UI/RecipeList/Provider.lua builds
-- the list and asks this module how to order and filter it.
--
-- A sort pass is Begin(key) ... End(): the sort key, each recipe's value and
-- the filter settings are worked out once per pass, not on every comparison
-- (a big list does thousands of comparisons).
local _, ns = ...

local S = {}
ns.Sorter = S

local activeKey        -- sort key for the pass in progress
local memo = {}        -- [recipeID] = value or NONE, for activeKey
local NONE = {}
local snap             -- filter snapshot for the pass

function S.CurrentKey()
  return ns.Columns.SortKey()
end

function S.Begin(key)
  activeKey = key or S.CurrentKey()
  wipe(memo)
  local ok, s = ns.Safe("filters", ns.Filters.Snapshot)
  snap = ok and s or { any = false }
  return activeKey
end

function S.End()
  activeKey, snap = nil, nil
  wipe(memo)
end

function S.ActiveKey() return activeKey end
function S.FiltersOn() return snap and snap.any or ns.Filters.AnyActive() end

-- Sort key value for a recipe, or nil if unknown. Names sort as strings;
-- columns give finite numbers only (ns.Columns.Value).
local function keyFor(ri, k)
  if k == "name" then return type(ri.name) == "string" and ri.name or nil end
  local id = ri.recipeID
  if k == activeKey and id then
    local v = memo[id]
    if v ~= nil then
      if v == NONE then return nil end
      return v
    end
  end
  local col = ns.Columns.Get(k)
  if not col then return nil end
  local v = ns.Columns.Value(col, id)
  if k == activeKey and id then memo[id] = (v == nil) and NONE or v end
  return v
end

-- A total order: non-recipe rows keep their place first, then recipes with a
-- known value (sorted), then recipes with no value, ties by original order.
function S.Less(dataA, orderA, dataB, orderB)
  local ra = dataA and dataA.recipeInfo
  local rb = dataB and dataB.recipeInfo
  local k = activeKey or S.CurrentKey()
  if k == "default" or not ra or not rb then
    local rankA, rankB = ra and 1 or 0, rb and 1 or 0
    if k ~= "default" and rankA ~= rankB then return rankA < rankB end
    return orderA < orderB
  end
  local ka, kb = keyFor(ra, k), keyFor(rb, k)
  if (ka == nil) ~= (kb == nil) then return ka ~= nil end
  if ka == nil or ka == kb then return orderA < orderB end
  if type(ka) ~= type(kb) then return orderA < orderB end
  if ns.db and ns.db.descending then return ka > kb end
  return ka < kb
end

-- Does a list entry pass the filters? Category rows always pass.
function S.Passes(data)
  local ri = data and data.recipeInfo
  if not (ri and ri.recipeID) then return true end
  return ns.Filters.Passes(ri.recipeID, snap or ns.Filters.Snapshot())
end

----------------------------------------------------------------------
-- Warm-up: price-based sorts and filters need a value for every recipe.
-- The first time (or after prices refresh) that can mean hundreds of TSM /
-- Auctionator lookups; do them a slice per frame instead of freezing the
-- game, and sort once they're all cached.
----------------------------------------------------------------------
local WARM_BUDGET_MS = 10
local warming -- { token, k, gen, ids, i, scheduled }

local function needsAllValues(k)
  if k ~= "default" and k ~= "name" then return true end
  return ns.Columns.NegativeFilterActive() or ns.Filters.MinSoldActive()
end

function S.StopWarming() warming = nil end

-- token identifies the list (the data provider); listIDs() returns its
-- recipe IDs; resume() is called next frame to continue. Returns true when
-- every value is cached.
function S.Warm(token, k, listIDs, resume)
  if not (debugprofilestop and C_Timer and needsAllValues(k)) then return true end
  local gen = ns.Profit.Generation()
  local w = warming
  if not (w and w.token == token and w.k == k and w.gen == gen) then
    w = { token = token, k = k, gen = gen, ids = listIDs(), i = 1 }
    warming = w
  end
  local col = (k ~= "default" and k ~= "name") and ns.Columns.Get(k) or nil
  local negative = ns.Columns.NegativeFilterActive()
  local minSold = ns.Filters.MinSoldActive()
  local t0 = debugprofilestop()
  while w.i <= #w.ids do
    local id = w.ids[w.i]
    w.i = w.i + 1
    if col then ns.Columns.Value(col, id) end
    if negative then ns.Columns.PassesNegative(id) end
    if minSold then ns.Profit.SoldPerDay(id) end
    if w.i <= #w.ids and debugprofilestop() - t0 > WARM_BUDGET_MS then
      ns.Perf("price warm-up slice", debugprofilestop() - t0)
      if not w.scheduled then
        w.scheduled = true
        C_Timer.After(0, function()
          w.scheduled = false
          if warming == w then resume() end
        end)
      end
      return false
    end
  end
  ns.Perf("price warm-up slice", debugprofilestop() - t0)
  warming = nil
  return true
end
