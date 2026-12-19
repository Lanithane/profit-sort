-- Profit Sort :: Domain :: Catalog :: the built-in columns
-- Profit, margin, cost and price for each price source (both can show at
-- once), TSM sell rate and sold per day, and use level. The "1.5x" Cooking
-- columns follow the Master Chef multiplier and only show in Cooking.
local _, ns = ...

local C = ns.Columns
local Fmt = ns.Format

-- True while the open profession is Cooking. Checked once per frame; it's
-- asked for every column.
local cookAt, cookVal = -1, false
function C.IsCooking()
  local t = GetTime and GetTime() or 0
  if t == cookAt then return cookVal end
  cookAt = t
  local p = ns.TradeSkill.CurrentProfessionKey()
  cookVal = p ~= nil and ((p == "id:" .. ns.GameData.COOKING.skillLineID)
    or (p == "name:" .. ns.TradeSkill.CookingName()) or (p == "name:Cooking"))
  return cookVal
end

-- Master Chef columns: Cooking open and the talent is at least 1/5.
function C.ShowChefColumns()
  return C.IsCooking() and (ns.MasterChef.Rank() or 0) > 0
end

function C.ChefText()
  return (ns.MasterChef.Rank() or 0) .. "/" .. ns.GameData.CHEF.maxRank
end

-- "1.5x" for the current multiplier.
function C.MultText()
  local m = ns.MasterChef.Multiplier()
  m = math.floor(m * 10 + 0.5) / 10
  return (m == math.floor(m) and tostring(m) or ("%g"):format(m)) .. "x"
end

-- Puts the current multiplier into the Profit/Margin labels and headers.
function C.UpdateProfitLabels()
  local mt = C.MultText()
  for _, col in ipairs(C.All()) do
    if col.multLabel then
      col.header = col.header:gsub("[%d%.]+x$", mt)
      col.label = col.label:gsub("at [%d%.]+x", "at " .. mt)
    end
  end
  ns.Events.Send("COLUMNS_CHANGED")
end

local function hasAuc() return ns.Pricing.HasAuctionator() end
local function hasTSM() return ns.Pricing.HasTSM() end

local SOURCES = {
  { key = "auctionator", prefix = "auc", group = "Auctionator", tagName = "Auctionator", has = hasAuc },
  { key = "tsm", prefix = "tsm", group = "TradeSkillMaster", tagName = "TSM", has = hasTSM },
}

for _, src in ipairs(SOURCES) do
  local key = src.key
  local function field(name)
    return function(recipeID) return ns.Profit.Compute(recipeID, key)[name] end
  end
  local cookOnly = function() return src.has() and C.ShowChefColumns() end
  C.Register({ id = src.prefix .. "_profit", label = "Profit at 1.5x (" .. src.tagName .. ")", header = "Profit 1.5x",
    group = src.group, source = key, width = 54, defaultDesc = true, available = cookOnly, multLabel = true,
    desc = function() return "Profit per craft at " .. C.MultText() .. " (Master Chef " .. C.ChefText() .. ")." end,
    value = field("profit"), text = function(_, v) return Fmt.Profit(v) end, canBeNegative = true })
  C.Register({ id = src.prefix .. "_profitraw", label = "Profit (" .. src.tagName .. ")", header = "Profit", chefHeader = "Profit 1x",
    group = src.group, source = key, width = 54, defaultDesc = true, available = src.has,
    desc = "Sale price minus reagent cost, per craft.",
    value = field("profitRaw"), text = function(_, v) return Fmt.Profit(v) end, canBeNegative = true })
  C.Register({ id = src.prefix .. "_margin", label = "Profit margin % at 1.5x (" .. src.tagName .. ")", header = "Margin 1.5x",
    group = src.group, source = key, width = 40, defaultDesc = true, available = cookOnly, multLabel = true,
    desc = function() return "Profit at " .. C.MultText() .. " as a % of cost." end,
    value = field("margin"), text = function(_, v) return Fmt.Percent(v) end, canBeNegative = true })
  C.Register({ id = src.prefix .. "_marginraw", label = "Profit margin % (" .. src.tagName .. ")", header = "Margin", chefHeader = "Margin 1x",
    group = src.group, source = key, width = 40, defaultDesc = true, available = src.has,
    desc = "Profit as a % of cost.",
    value = field("marginRaw"), text = function(_, v) return Fmt.Percent(v) end, canBeNegative = true })
  C.Register({ id = src.prefix .. "_cost", label = "Cost to craft (" .. src.tagName .. ")", header = "Cost",
    group = src.group, source = key, width = 54, defaultDesc = false, available = src.has,
    desc = "Reagents for one craft (vendor items at vendor price).",
    value = function(recipeID)
      local v = ns.Profit.Compute(recipeID, key).cost
      return (v and v > 0) and v or nil
    end,
    text = function(_, v) return Fmt.PositiveMoney(v) end })
  C.Register({ id = src.prefix .. "_price", label = "Sale price, one item (" .. src.tagName .. ")", header = "Price",
    group = src.group, source = key, width = 54, defaultDesc = true, available = src.has,
    desc = "AH price of one item.",
    value = field("unitValue"), text = function(_, v) return Fmt.PositiveMoney(v) end })
end

C.Register({ id = "tsm_salerate", label = "Sell rate (TSM region)", header = "Rate",
  group = "TradeSkillMaster", source = "tsm", width = 36, defaultDesc = true, available = hasTSM,
  desc = "How often listings sell (TSM region).",
  value = function(recipeID) return ns.Profit.SaleRate(recipeID) end,
  text = function(_, v) return Fmt.Rate(v) end })
C.Register({ id = "tsm_soldperday", label = "Sold per day (TSM region)", header = "Sold/d",
  group = "TradeSkillMaster", source = "tsm", width = 38, defaultDesc = true, available = hasTSM,
  desc = "Sold per day across the region (TSM).",
  value = function(recipeID) return ns.Profit.SoldPerDay(recipeID) end,
  text = function(_, v) return Fmt.PerDay(v) end,
  -- The Min sold per day filter shows this column while it's on.
  autoShow = function() return ns.Filters.MinSoldActive() end })
C.Register({ id = "level", label = "Use level", header = "Lvl", group = "Item", width = 24, defaultDesc = true,
  desc = "Level needed to use the item.",
  value = function(recipeID)
    local lv = ns.Profit.UseLevel(recipeID)
    return type(lv) == "number" and lv or nil
  end,
  text = function(_, v)
    if v and v > 0 then return "|cffffffff" .. v .. "|r" end
    return Fmt.DASH
  end,
  -- A use-level filter shows its column while it's on.
  autoShow = function() return ns.Filters.LevelActive() end })

-- Master Chef rank changed: Cooking results and labels change with it.
ns.Events.Listen("MULTIPLIER_CHANGED", "profit labels", function()
  ns.Profit.InvalidateRecipes()
  C.UpdateProfitLabels()
  ns.Events.Send("PRICES_CHANGED", false)
end)
