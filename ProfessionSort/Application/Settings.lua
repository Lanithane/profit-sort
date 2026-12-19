-- Profit Sort :: Application :: settings and the refresh pipeline
-- One place that turns "something changed" into "redraw the profession
-- window". Domain code never calls the UI; it sends a message
-- (VIEW_CHANGED, PRICES_CHANGED, ITEM_INFO_RECEIVED, YIELD_CHANGED) and this
-- file decides what to redo.
--
-- Performance rules (see the performance review):
--   * Nothing is recomputed while the profession window is closed; the work
--     is remembered and done once when it opens.
--   * Bursts (an AH scan, many item-info replies) are merged into one pass.
--   * Refresh never recurses: a refresh asked for during a refresh runs next frame.
local _, ns = ...

local Settings = {}
ns.Settings = Settings

-- Settings that change what a price is: the price cache must be dropped.
local PRICE_KEYS = { source = true, tsmValueSource = true, tsmMatSource = true, profitMultiplier = true,
  tsmSaleRateSource = true, tsmSoldPerDaySource = true }

function Settings.Set(key, value)
  if not ns.db then return end
  ns.db[key] = value
  ns.Refresh(PRICE_KEYS[key] or false)
end

----------------------------------------------------------------------
-- Refresh
----------------------------------------------------------------------
ns.viewGen = 0
local refreshing = false
local pendingWhileHidden, pendingInvalidate = false, false

local function windowOpen()
  return ns.TradeSkill.IsOpen()
end

local function refreshImpl(invalidatePrices)
  ns.viewGen = ns.viewGen + 1
  local t = debugprofilestop and debugprofilestop()
  if invalidatePrices then ns.Safe("prices", ns.Pricing.Invalidate) end
  ns.Safe("sort", ns.RecipeList.Apply)
  ns.Safe("list values", ns.Rows.RefreshRows)
  ns.Safe("column header", ns.Header.Refresh)
  ns.Safe("detail", ns.Detail.Refresh)
  ns.Safe("sort button", ns.FilterMenu.RefreshButton)
  ns.Events.Send("VIEW_REFRESHED")
  if t then ns.Perf("refresh", debugprofilestop() - t) end
end

local requestQueued, requestInvalidate = false, false

function ns.Refresh(invalidatePrices)
  if not ns.db then return end
  if not windowOpen() then
    -- Closed window: nothing to draw. Remember to do it on open.
    pendingWhileHidden = true
    pendingInvalidate = pendingInvalidate or invalidatePrices or false
    if invalidatePrices then ns.Safe("prices", ns.Pricing.Invalidate) end
    return
  end
  if refreshing then return ns.RequestRefresh(invalidatePrices) end
  refreshing = true
  ns.Safe("refresh", refreshImpl, invalidatePrices)
  refreshing = false
end

-- Several things ask for a refresh when a window opens; run it once, next frame.
function ns.RequestRefresh(invalidatePrices)
  requestInvalidate = requestInvalidate or invalidatePrices or false
  if requestQueued then return end
  requestQueued = true
  local function run()
    requestQueued = false
    local inv = requestInvalidate
    requestInvalidate = false
    ns.Refresh(inv)
  end
  if C_Timer and C_Timer.After then ns.After(0, "refresh", run) else ns.Safe("refresh", run) end
end

-- Prices changed (AH scan, vendor visit, setting). Merged over 1 s, since
-- an Auctionator scan fires many updates. invalidate=false: only item info
-- or a label changed, keep cached prices.
local pricesChanged = ns.Debounce(1, "price update", function(inv) ns.Refresh(inv) end, ns.MergeAny)

----------------------------------------------------------------------
-- Messages
----------------------------------------------------------------------
local E = ns.Events
E.Listen("VIEW_CHANGED", "refresh", function(inv) ns.Refresh(inv or false) end)
E.Listen("PRICES_CHANGED", "refresh", function(inv)
  if not windowOpen() then
    pendingWhileHidden = true
    if inv ~= false then pendingInvalidate = true end
    return
  end
  pricesChanged(inv ~= false)
end)
E.Listen("ITEM_INFO_RECEIVED", "refresh", function()
  if windowOpen() then pricesChanged(false) else pendingWhileHidden = true end
end)
E.Listen("PROFESSION_OPENED", "refresh", function()
  local inv = pendingInvalidate
  pendingWhileHidden, pendingInvalidate = false, false
  ns.RequestRefresh(inv)
end)

----------------------------------------------------------------------
-- Learned yields (Domain/Recipes/Yield.lua)
----------------------------------------------------------------------
function Settings.SetupYield()
  ns.Yield.Setup({
    store = function() return ns.db and ns.db.yields end,
    resolve = function(spellID)
      local id = ns.Profit.OutputItemID(spellID)
      if not id and ns.Shop and ns.Shop.Recipes and ns.Shop.Recipes.OutputOf then
        id = ns.Shop.Recipes.OutputOf(spellID)
      end
      return id
    end,
    onChanged = function(items)
      if items then ns.Profit.InvalidateOutputs(items) else ns.Profit.InvalidateRecipes() end
      if windowOpen() then pricesChanged(false) else pendingWhileHidden = true end
      E.Send("YIELD_CHANGED")
    end,
  })
end
