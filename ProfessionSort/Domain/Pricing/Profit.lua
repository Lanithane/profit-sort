-- Profit Sort :: Domain :: Pricing :: per-recipe cost and profit
-- Profit.Compute(recipeID, src) -> { cost, unitValue, profit, profitRaw,
--   margin, marginRaw, count, minCount, outputItemID, missingReagents, failed }
-- Any numeric field can be nil when prices are unknown.
--
-- Rules (see CHANGELOG):
--   * A reagent slot that accepts several items costs the cheapest one (0.8.5).
--   * Profit 1.5x assumes the Master Chef multiplier x the recipe's minimum
--     count (0.8.6), not the learned yield; Profit (raw) uses the count alone.
--   * No AH cut (1.1.3): it depends on the posting duration.
local _, ns = ...

local R = {}
ns.Profit = R

R.stats = { compute = 0 }

-- cache[src][recipeID] = result. Dropped when Pricing's generation changes
-- (new prices) or InvalidateRecipes() runs (multiplier changed).
local cache = { auctionator = {}, tsm = {} }
local cacheGen = -1
local recipeGen = 0

-- Changes whenever cached results were thrown away (for the sorter's warm-up).
function R.Generation()
  return ns.Pricing.generation * 100000 + recipeGen
end

local function bucket(src)
  if cacheGen ~= ns.Pricing.generation then
    for _, t in pairs(cache) do wipe(t) end
    cacheGen = ns.Pricing.generation
  end
  local b = cache[src]
  if not b then b = {} cache[src] = b end
  return b
end

function R.InvalidateRecipes()
  for _, t in pairs(cache) do wipe(t) end
  recipeGen = recipeGen + 1
end

-- Drops only the recipes that make one of these items (a learned yield
-- changed while crafting). Cheap, and the list doesn't re-sort from zero.
function R.InvalidateOutputs(items)
  for _, b in pairs(cache) do
    for recipeID, c in pairs(b) do
      if c.outputItemID and items[c.outputItemID] then b[recipeID] = nil end
    end
  end
end

local function fill(c, recipeID, src)
  local TS = ns.TradeSkill
  local sch = TS.Schematic(recipeID)
  if not sch then return end
  c.outputItemID = sch.outputItemID
  if not ns.Pricing.SourceAvailable(src) then return end

  local cost, missing, any = 0, 0, false
  for _, slot in ipairs(sch.reagentSlotSchematics or {}) do
    if TS.IsBasicReagentSlot(slot) then
      local qty = tonumber(slot.quantityRequired) or 0
      if qty > 0 and slot.reagents and slot.reagents[1] then
        local best
        for _, reagent in ipairs(slot.reagents) do
          if reagent.itemID then
            any = true
            local u = ns.Pricing.ReagentUnitPrice(reagent.itemID, src)
            if u and u > 0 and (not best or u < best) then best = u end
          end
        end
        if best then cost = cost + best * qty else missing = missing + 1 end
      end
    end
  end
  c.cost = any and cost or nil
  c.missingReagents = missing

  local outID = sch.outputItemID
  if not outID then return end
  -- Average items per craft: API min/max, refined by what was actually crafted.
  local okY, count, apiCount, learned = ns.Safe("yield", ns.Yield.Get, outID, sch.quantityMin, sch.quantityMax)
  if okY then
    c.count, c.apiCount = count, apiCount
    c.learnedCrafts = learned and learned.crafts or nil
  end
  c.minCount = math.max(1, tonumber(sch.quantityMin) or 1)
  local unit = ns.Pricing.OutputUnitPrice(outID, src)
  if unit and unit > 0 then
    local mult = ns.MasterChef.Multiplier()
    c.unitValue = unit
    c.multiplier = mult
    c.profit = unit * c.minCount * mult - cost
    c.profitRaw = unit * c.minCount - cost
    if cost > 0 then
      c.margin = c.profit / cost
      c.marginRaw = c.profitRaw / cost
    end
  end
end

function R.Compute(recipeID, src)
  src = src or ns.Pricing.ActiveSource()
  local b = bucket(src)
  local c = b[recipeID]
  if c then return c end
  R.stats.compute = R.stats.compute + 1
  c = { recipeID = recipeID, source = src }
  if not ns.SafeQuiet("recipe price", fill, c, recipeID, src) then
    c = { recipeID = recipeID, source = src, failed = true }
  end
  b[recipeID] = c
  return c
end

-- Recipe facts ---------------------------------------------------------
function R.OutputItemID(recipeID)
  return ns.TradeSkill.OutputItemID(recipeID)
end

-- Yield details for a recipe: avg, apiMin, apiMax, learned record (or nil), outputItemID.
function R.YieldInfo(recipeID)
  local sch = ns.TradeSkill.Schematic(recipeID)
  if not (sch and sch.outputItemID) then return nil end
  local qmin = tonumber(sch.quantityMin) or 1
  local qmax = tonumber(sch.quantityMax) or qmin
  local avg, _, learned = ns.Yield.Get(sch.outputItemID, qmin, qmax)
  return avg, qmin, qmax, learned, sch.outputItemID
end

-- TSM region sale rate (0-1) and average sold per day for the crafted item.
function R.SaleRate(recipeID)
  return ns.Pricing.TSMNumber("rate", "tsmSaleRateSource", R.OutputItemID(recipeID))
end

function R.SoldPerDay(recipeID)
  return ns.Pricing.TSMNumber("sold", "tsmSoldPerDaySource", R.OutputItemID(recipeID))
end

-- Use level = the crafted item's "Requires Level" (what you need to use/eat
-- it), not the recipe's skill requirement. Returns a number (0 = none), nil
-- while item data loads, or false if the recipe makes no item (enchants).
function R.UseLevel(recipeID)
  local id = R.OutputItemID(recipeID)
  if not id then return false end
  local f = ns.Items.Facts(id)
  return f and f.level
end

-- Item quality (0 Poor .. 5 Legendary), nil while loading, false if no item.
function R.Quality(recipeID)
  local id = R.OutputItemID(recipeID)
  if not id then return false end
  local f = ns.Items.Facts(id)
  return f and f.quality
end
