-- Profit Sort :: Domain :: Catalog :: recipe filters
-- Use level (crafted item's "Requires Level"), rarity, TSM minimum sold per
-- day, and "hide rows below 0" per column (Columns.lua). Settings live in
-- ns.db (and are saved per profession by ViewState). Changing one sends
-- VIEW_CHANGED; the application layer redraws.
local _, ns = ...

local F = {}
ns.Filters = F

local function changed() ns.Events.Send("VIEW_CHANGED") end

function F.MaxLevel()
  return (GetMaxPlayerLevel and GetMaxPlayerLevel()) or 60
end

-- End-game preset: the top 25 levels (35-60 at level 60). Most top-tier buff
-- food (Grilled Squid, Dragonbreath Chili, Nightfin Soup) requires 35.
function F.EndGameRange()
  local max = F.MaxLevel()
  return math.max(1, max - 25), max
end

function F.LevelActive()
  return ns.db ~= nil and (ns.db.levelMin ~= nil or ns.db.levelMax ~= nil)
end

function F.RarityActive()
  if not ns.db then return false end
  if type(ns.db.hiddenQualities) ~= "table" then ns.db.hiddenQualities = {} end
  return next(ns.db.hiddenQualities) ~= nil
end

-- Hide recipes whose crafted item sells fewer than N a day (TSM).
function F.MinSoldActive()
  local n = ns.db and tonumber(ns.db.minSoldPerDay)
  return n ~= nil and n > 0 and ns.TSM.Has() or false
end

function F.AnyActive()
  return F.LevelActive() or F.RarityActive() or F.MinSoldActive() or ns.Columns.NegativeFilterActive()
end

function F.SetMinSoldPerDay(n)
  if not ns.db then return end
  n = ns.SavedVariables.Num(n, 0, ns.GameData.LIMITS.minSoldPerDay, nil)
  if n and n <= 0 then n = nil end
  ns.db.minSoldPerDay = n
  changed()
end

function F.SetLevelRange(lo, hi)
  if not ns.db then return end
  local max = F.MaxLevel()
  lo = ns.SavedVariables.Int(lo, 1, max, nil)
  hi = ns.SavedVariables.Int(hi, 1, max, nil)
  if lo and hi and lo > hi then lo, hi = hi, lo end
  ns.db.levelMin, ns.db.levelMax = lo, hi
  changed()
end

function F.LevelRangeText()
  if not F.LevelActive() then return "any" end
  if ns.db.levelMax == nil then return (ns.db.levelMin or 1) .. "+" end
  return (ns.db.levelMin or 1) .. "-" .. ns.db.levelMax
end

function F.SetQualityHidden(q, hidden)
  if not ns.db then return end
  ns.db.hiddenQualities[q] = hidden and true or nil
  changed()
end

function F.SetAllQualitiesHidden(hidden)
  if not ns.db then return end
  wipe(ns.db.hiddenQualities)
  if hidden then
    for _, q in ipairs(ns.GameData.Qualities()) do ns.db.hiddenQualities[q] = true end
  end
  changed()
end

-- Clears every filter (Blizzard's Filter reset X clears ours too).
function F.ClearAll(skipRefresh)
  if not ns.db then return end
  ns.db.minSoldPerDay = nil
  ns.db.levelMin, ns.db.levelMax = nil, nil
  ns.db.hiddenQualities = {}
  ns.db.hideNegative = {}
  if not skipRefresh then changed() end
end

----------------------------------------------------------------------
-- Evaluation. Which filters are on is worked out once per list rebuild
-- (Snapshot), not again for every recipe.
----------------------------------------------------------------------
function F.Snapshot()
  local s = { any = F.AnyActive() }
  if not s.any then return s end
  s.negative = ns.Columns.NegativeFilterActive()
  s.minSold = F.MinSoldActive() and tonumber(ns.db.minSoldPerDay) or nil
  s.level = F.LevelActive()
  s.rarity = F.RarityActive()
  s.lo = tonumber(ns.db.levelMin) or 0
  s.hi = tonumber(ns.db.levelMax) or math.huge
  s.hiddenQ = ns.db.hiddenQualities or {}
  return s
end

-- Does this recipe pass? Items still loading pass for now (the list redraws
-- once they load); recipes that make no item (enchants) are hidden while a
-- level or rarity filter is on. No TSM sales data counts as 0 sold.
function F.Passes(recipeID, snap)
  if not snap.any then return true end
  if snap.negative and not ns.Columns.PassesNegative(recipeID) then return false end
  if snap.minSold then
    local sold = ns.Profit.SoldPerDay(recipeID)
    if not sold or sold < snap.minSold then return false end
  end
  if not (snap.level or snap.rarity) then return true end
  local lv = ns.Profit.UseLevel(recipeID)
  if lv == false then return false end
  if snap.level and lv ~= nil then
    if lv < snap.lo or lv > snap.hi then return false end
  end
  if snap.rarity then
    local q = ns.Profit.Quality(recipeID)
    if q ~= nil and q ~= false and snap.hiddenQ[q] then return false end
  end
  return true
end
