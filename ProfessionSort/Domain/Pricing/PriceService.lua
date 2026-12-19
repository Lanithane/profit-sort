-- Profit Sort :: Domain :: Pricing :: price service
-- What one item costs to buy (reagent) or sells for (crafted item), from
-- either price source. One cache for the whole addon: the recipe list and
-- the shopping list both use it.
--
-- Rules:
--   * A reagent any vendor sells always costs the vendor price, for both
--     sources (0.8.6). Vendor prices come from Auctionator's vendor cache,
--     merchants this addon has seen, then TSM's VendorBuy.
--   * Crafted items are valued one item at a time, as listed on the AH.
local _, ns = ...

local P = {}
ns.Pricing = P

P.stats = { priceLookups = 0, priceMs = 0, invalidations = 0 }

-- Bumped whenever cached prices are thrown away, so anything that keeps its
-- own per-recipe values (Profit, the sorter) knows to drop them too.
P.generation = 0
local lastInvalidate = 0

-- unitCache[kind][src][itemID] = copper | NONE
local unitCache = {}
local NONE = {}

function P.Invalidate()
  wipe(unitCache)
  ns.TSM.ForgetScanAges()
  P.generation = P.generation + 1
  P.stats.invalidations = P.stats.invalidations + 1
  lastInvalidate = GetTime and GetTime() or 0
end

-- TSM has no update event: prices are refreshed when a profession opens, but
-- only when they are older than maxAge seconds (0.8.1: refreshing on every
-- open froze big professions).
function P.InvalidateIfStale(maxAge)
  local now = GetTime and GetTime() or 0
  if lastInvalidate == 0 or now - lastInvalidate > (maxAge or 300) then
    P.Invalidate()
    return true
  end
  return false
end

function P.HasAuctionator() return ns.Auctionator.Has() end
function P.HasTSM() return ns.TSM.Has() end

-- The source actually in use for the detail pane (falls back if the chosen
-- addon isn't loaded).
function P.ActiveSource()
  local s = ns.db and ns.db.source or "auctionator"
  if s == "tsm" and not P.HasTSM() then s = "auctionator" end
  if s == "auctionator" and not P.HasAuctionator() and P.HasTSM() then s = "tsm" end
  return s
end

function P.ActiveSourceName()
  return P.ActiveSource() == "tsm" and "TSM" or "Auctionator"
end

function P.SourceAvailable(src)
  return (src == "tsm" and P.HasTSM()) or (src == "auctionator" and P.HasAuctionator()) or false
end

local function setting(key)
  return ns.db and ns.db[key] or ns.GameData.TSM[key]
end

local function cached(kind, src, itemID, fn)
  if not itemID then return nil end
  local byKind = unitCache[kind]
  if not byKind then byKind = {} unitCache[kind] = byKind end
  local bucket = byKind[src]
  if not bucket then bucket = {} byKind[src] = bucket end
  local v = bucket[itemID]
  if v == nil then
    P.stats.priceLookups = P.stats.priceLookups + 1
    local t = ns.Now()
    local ok, res = ns.SafeQuiet("price lookup", fn, itemID)
    v = ok and type(res) == "number" and res == res and res or nil
    P.stats.priceMs = P.stats.priceMs + (ns.Now() - t)
    bucket[itemID] = (v == nil) and NONE or v
    return v
  end
  if v == NONE then return nil end
  return v
end

local function positive(v) return type(v) == "number" and v > 0 and v or nil end

-- What a vendor charges for one, or nil if no vendor sells it (as far as we know).
function P.VendorPrice(itemID)
  local v = positive(ns.Auctionator.VendorPrice(itemID))
  if v then return v end
  local own = ns.db and ns.db.vendorPrices and positive(ns.db.vendorPrices[itemID])
  if own then return own end
  return positive(ns.TSM.Price("VendorBuy", itemID))
end

local reagentFns = {
  tsm = function(itemID)
    return P.VendorPrice(itemID) or ns.TSM.Price(setting("tsmMatSource"), itemID)
  end,
  auctionator = function(itemID)
    return P.VendorPrice(itemID) or ns.Auctionator.AuctionPrice(itemID)
  end,
}
local outputFns = {
  tsm = function(itemID) return ns.TSM.Price(setting("tsmValueSource"), itemID) end,
  auctionator = function(itemID) return ns.Auctionator.AuctionPrice(itemID) end,
}

-- What it costs to buy one of a reagent.
function P.ReagentUnitPrice(itemID, src)
  local fn = reagentFns[src]
  return fn and cached("r", src, itemID, fn)
end

-- What one crafted item sells for (no AH cut: it depends on posting duration).
function P.OutputUnitPrice(itemID, src)
  local fn = outputFns[src]
  return fn and cached("o", src, itemID, fn)
end

-- A plain number from a TSM source (not money). TSM rounds custom price
-- results, so scale by 1000 first the way TSM's own tooltip does.
-- kind is a short constant ("rate", "sold") so cache hits build no strings.
local numberFns = {}
function P.TSMNumber(kind, settingKey, itemID)
  if not (itemID and P.HasTSM()) then return nil end
  local fn = numberFns[kind]
  if not fn then
    fn = function(id)
      local v = ns.TSM.Price("(" .. setting(settingKey) .. ") * 1000", id)
      return v and v / 1000 or nil
    end
    numberFns[kind] = fn
  end
  return cached(kind, "tsm", itemID, fn)
end

-- Age in days of Auctionator's price for an item, or nil.
function P.AuctionatorAgeDays(itemID)
  return ns.Auctionator.AgeDays(itemID)
end

-- One line describing how fresh the price data is, for the active source.
function P.LastScanText(itemAgeDays, itemID)
  if P.ActiveSource() == "tsm" then
    local scan = itemID and ns.TSM.ScanAge(itemID)
    if scan then return "TSM scan: " .. scan end
    return "TSM scan: not shown for this item"
  end
  local parts = {}
  local t = ns.db and ns.db.lastAuctionatorUpdate
  if t and time then
    parts[#parts + 1] = "Last scan: " .. ns.Format.Ago(math.max(0, time() - t))
  else
    parts[#parts + 1] = "Last scan: not seen yet"
  end
  if itemAgeDays ~= nil then
    parts[#parts + 1] = itemAgeDays == 0 and "this price: today" or ("this price: " .. itemAgeDays .. "d old")
  end
  return table.concat(parts, "  ·  ")
end

function P.Init()
  ns.Auctionator.OnDatabaseUpdate(function()
    if not ns.db then return end
    ns.db.lastAuctionatorUpdate = time and time() or nil
    ns.Events.Send("PRICES_CHANGED", true)
  end)
  -- Leaving the AH: TSM may have new data from the scan.
  ns.Events.On("AUCTION_HOUSE_CLOSED", "prices", function() ns.Events.Send("PRICES_CHANGED", true) end)
end
