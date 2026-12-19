-- Profit Sort :: Domain :: Catalog :: column registry and column settings
-- A column is a value per recipe (used for sorting and filtering) plus a
-- display text. Which columns show, their order, the sort key and the
-- "hide rows below 0" flags are saved in ns.db (columns, sortKey,
-- descending, hideNegative). Frames that draw columns live in UI/RecipeList.
--
-- Other parts of the addon (or other addons, through ns) can add a column:
--   ns.Columns.Register({
--     id = "my_col",                 -- unique; also used as ns.db.sortKey
--     label = "Full name for menus", -- shown in menus and the header tooltip
--     header = "Short",              -- header text (keep it to ~6 letters)
--     group = "Item",                -- menu group title
--     width = 40,                    -- pixels
--     defaultDesc = true,            -- first header click sorts highest first
--     value = function(recipeID) return number_or_nil end, -- sorting
--     text = function(recipeID, value) return "display text" end, -- optional
--     available = function() return true end,  -- optional (e.g. needs TSM)
--     autoShow = function() return false end,   -- optional: show while true
--   })
local _, ns = ...

local C = {}
ns.Columns = C

local registry, order = {}, {}
local function changed() ns.Events.Send("VIEW_CHANGED") end

function C.Register(spec)
  assert(type(spec) == "table" and type(spec.id) == "string" and type(spec.value) == "function",
    "column needs an id and a value function")
  spec.width = spec.width or 44
  spec.header = spec.header or spec.label or spec.id
  spec.label = spec.label or spec.header
  if spec.defaultDesc == nil then spec.defaultDesc = true end
  spec.where = "column " .. spec.id -- error-log label, built once
  if not registry[spec.id] then order[#order + 1] = spec.id end
  registry[spec.id] = spec
  C.InvalidateVisible()
  ns.Events.Send("COLUMNS_CHANGED")
  return spec
end

function C.Get(id) return id and registry[id] end

function C.All()
  local t = {}
  for _, id in ipairs(order) do t[#t + 1] = registry[id] end
  return t
end

function C.IsAvailable(col)
  if not col then return false end
  if col.available then
    local ok, v = ns.SafeQuiet(col.where, col.available)
    return ok and v and true or false
  end
  return true
end

-- A column's value for a recipe: finite numbers only (anything else, NaN
-- included, counts as "no value" so sorting can never break).
function C.Value(col, recipeID)
  local ok, v = ns.SafeQuiet(col.where, col.value, recipeID)
  if ok and type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then return v end
  return nil
end

----------------------------------------------------------------------
-- Settings
----------------------------------------------------------------------
local OLD_SORT = { profit = "_profit", margin = "_margin", cost = "_cost" }

-- Maps sort keys from 0.6 and earlier ("profit", "cost"...) to column ids.
function C.NormalizeKey(key)
  if key and OLD_SORT[key] then
    local src = ns.db and ns.db.source == "tsm" and "tsm" or "auc"
    return src .. OLD_SORT[key]
  end
  return key
end

function C.EnsureDB()
  local db = ns.db
  if not db then return end
  if type(db.columns) ~= "table" then db.columns = {} end
  if type(db.hideNegative) ~= "table" then db.hideNegative = {} end
  db.sortKey = C.NormalizeKey(db.sortKey) or "default"
end

-- The sort that's actually in effect ("default" if the column can't be used).
function C.SortKey()
  local db = ns.db
  if not db then return "default" end
  local k = C.NormalizeKey(db.sortKey)
  if k ~= db.sortKey then db.sortKey = k end
  if k == nil or k == "default" or k == "name" then return k or "default" end
  if C.IsAvailable(registry[k]) then return k end
  return "default"
end

function C.IsShown(id)
  if not ns.db then return false end
  for _, v in ipairs(ns.db.columns or {}) do if v == id then return true end end
  return false
end

function C.Show(id)
  C.EnsureDB()
  if not ns.db or not registry[id] or C.IsShown(id) then return end
  table.insert(ns.db.columns, id)
  changed()
end

function C.Hide(id)
  C.EnsureDB()
  if not ns.db then return end
  for i, v in ipairs(ns.db.columns) do
    if v == id then table.remove(ns.db.columns, i) break end
  end
  -- Hiding the column you sort by goes back to the default order, and its
  -- "hide negative" filter goes away with it.
  if ns.db.sortKey == id then ns.db.sortKey = "default" end
  ns.db.hideNegative[id] = nil
  changed()
end

-- Moves a shown column one place left (-1) or right (+1).
function C.Move(id, delta)
  C.EnsureDB()
  if not ns.db then return end
  local list = ns.db.columns
  for i, v in ipairs(list) do
    if v == id then
      local j = i + delta
      if j >= 1 and j <= #list then
        list[i], list[j] = list[j], list[i]
        changed()
      end
      return
    end
  end
end

-- New left-to-right order after moving `id` to slot `index` (1 = far left)
-- among the visible columns. Columns that aren't shown keep their place at
-- the end of the saved list.
function C.MoveTo(id, index)
  C.EnsureDB()
  if not ns.db then return end
  local vis = {}
  for _, col in ipairs(C.Visible()) do
    if col.id ~= id then vis[#vis + 1] = col.id end
  end
  index = math.max(1, math.min(index, #vis + 1))
  table.insert(vis, index, id)
  local keep, out = {}, {}
  for _, v in ipairs(vis) do
    -- Auto-shown columns (e.g. Lvl while the level filter is on) only become
    -- permanent if they're the one being dragged.
    if v == id or C.IsShown(v) then out[#out + 1] = v; keep[v] = true end
  end
  for _, v in ipairs(ns.db.columns) do
    if not keep[v] then out[#out + 1] = v end
  end
  ns.db.columns = out
  changed()
end

C.DEFAULT_COLUMNS = { "auc_profit" }

function C.IsDefaultSet()
  local cur, def = ns.db and ns.db.columns or {}, C.DEFAULT_COLUMNS
  if #cur ~= #def then return false end
  for i, id in ipairs(def) do if cur[i] ~= id then return false end end
  return true
end

function C.ResetColumns()
  C.EnsureDB()
  if not ns.db then return end
  ns.db.columns = {}
  for _, id in ipairs(C.DEFAULT_COLUMNS) do ns.db.columns[#ns.db.columns + 1] = id end
  if ns.db.sortKey ~= "default" and ns.db.sortKey ~= "name" and not C.IsShown(ns.db.sortKey) then
    ns.db.sortKey = "default"
  end
  changed()
end

function C.Toggle(id)
  if C.IsShown(id) then C.Hide(id) else C.Show(id) end
end

-- Sort by a column (from a menu): uses its natural direction and makes sure
-- it's on screen.
function C.SortBy(id)
  C.EnsureDB()
  if not ns.db then return end
  if id == "default" or id == "name" then
    ns.db.sortKey = id
    if id == "name" then ns.db.descending = false end
  else
    local col = registry[id]
    if not col then return end
    ns.db.sortKey = id
    ns.db.descending = col.defaultDesc
    if not C.IsShown(id) then table.insert(ns.db.columns, id) end
  end
  changed()
end

-- Header click: first click sorts, second reverses, third goes back to default.
function C.CycleSort(id)
  C.EnsureDB()
  if not ns.db then return end
  local first = false -- names start A to Z
  if id ~= "name" then
    if not registry[id] then return end
    first = registry[id].defaultDesc
  end
  if C.SortKey() ~= id then
    ns.db.sortKey = id
    ns.db.descending = first
  elseif ns.db.descending == first then
    ns.db.descending = not first
  else
    ns.db.sortKey = "default"
  end
  changed()
end

----------------------------------------------------------------------
-- "Hide rows below 0", per column (ns.db.hideNegative[id] = true)
----------------------------------------------------------------------
function C.IsHidingNegative(id)
  return ns.db and ns.db.hideNegative and ns.db.hideNegative[id] and true or false
end

function C.NegativeFilterActive()
  local t = ns.db and ns.db.hideNegative
  if not t then return false end
  for id in pairs(t) do
    if C.IsAvailable(registry[id]) then return true end
  end
  return false
end

function C.SetHideNegative(id, on)
  C.EnsureDB()
  if not ns.db then return end
  if on then
    ns.db.hideNegative[id] = true
    if not C.IsShown(id) and registry[id] then table.insert(ns.db.columns, id) end
  else
    ns.db.hideNegative[id] = nil
  end
  changed()
end

-- Rows with a known negative value in a filtered column are hidden; rows with
-- no price yet stay visible.
function C.PassesNegative(recipeID)
  local t = ns.db and ns.db.hideNegative
  if not t then return true end
  for id in pairs(t) do
    local col = registry[id]
    if col and C.IsAvailable(col) then
      local v = C.Value(col, recipeID)
      if v and v < 0 then return false end
    end
  end
  return true
end

----------------------------------------------------------------------
-- Columns on screen, left to right
----------------------------------------------------------------------
-- Every recipe row asks for this when Blizzard draws it (scrolling draws
-- many). Answer from a cache that lasts for one frame and is dropped
-- whenever the view changes (ns.viewGen) or InvalidateVisible() is called.
-- Callers must not change the returned table.
local visibleCache, visibleAt, visibleGen
function C.InvalidateVisible() visibleCache = nil end

local function visibleImpl()
  C.EnsureDB()
  local out, seen = {}, {}
  for _, id in ipairs(ns.db and ns.db.columns or {}) do
    local col = registry[id]
    if col and not seen[id] and C.IsAvailable(col) then
      seen[id] = true
      out[#out + 1] = col
    end
  end
  for _, id in ipairs(order) do
    local col = registry[id]
    if not seen[id] and col.autoShow and C.IsAvailable(col) then
      local ok, on = ns.SafeQuiet(col.where, col.autoShow)
      if ok and on then
        seen[id] = true
        out[#out + 1] = col
      end
    end
  end
  return out
end

function C.Visible()
  local now = GetTime and GetTime() or 0
  local gen = ns.viewGen or 0
  if visibleCache and visibleAt == now and visibleGen == gen then return visibleCache end
  local out = visibleImpl()
  visibleCache, visibleAt, visibleGen = out, now, gen
  return out
end
