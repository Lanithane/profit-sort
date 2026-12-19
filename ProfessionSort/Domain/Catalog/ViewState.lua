-- Profit Sort :: Domain :: Catalog :: per-profession view state
-- Sort and filter choices are remembered separately for each profession,
-- per character, in ProfessionSortCharDB.professionState. Closing the window
-- (or switching profession, or logging out / reloading) saves them; opening
-- that profession again brings them back.
local _, ns = ...

local V = {}
ns.ViewState = V

-- Keys of ns.db that belong to "the current view" of one profession.
-- `fresh` gives the value a profession starts with the first time it opens
-- (this character); no `fresh` means "keep whatever the last profession had"
-- (preferences like Highest first).
local KEYS = {
  sortKey         = { fresh = function() return "default" end },
  descending      = {},
  keepCategories  = {},
  levelMin        = { fresh = function() return nil end },
  levelMax        = { fresh = function() return nil end },
  hiddenQualities = { fresh = function() return {} end },
  minSoldPerDay   = { fresh = function() return nil end },
  hideNegative    = { fresh = function() return {} end },
}
local ORDER = { "sortKey", "descending", "keepCategories", "levelMin", "levelMax",
  "hiddenQualities", "minSoldPerDay", "hideNegative" }

-- Other parts of the addon can join the saved state:
--   ns.ViewState.RegisterKey("columns", function() return { "auc_profit" } end)
function V.RegisterKey(key, freshFn)
  if not KEYS[key] then ORDER[#ORDER + 1] = key end
  KEYS[key] = { fresh = freshFn }
end

local saved = {}     -- [professionKey] = { key = value, ... }; bound by Init
local current = nil  -- profession whose state is loaded in ns.db right now

local function snapshot()
  local t = {}
  for _, k in ipairs(ORDER) do t[k] = ns.Copy(ns.db[k]) end
  return t
end

local function apply(t)
  if type(t) ~= "table" then t = nil end
  for _, k in ipairs(ORDER) do
    local spec = KEYS[k]
    if t and (t[k] ~= nil or not spec.fresh) then
      ns.db[k] = ns.Copy(t[k])
    elseif spec.fresh then
      ns.db[k] = spec.fresh()
    end -- else: keep the value from the previous profession
  end
  ns.SavedVariables.SanitizeView(ns.db)
  if type(ns.db.hiddenQualities) ~= "table" then ns.db.hiddenQualities = {} end
  if type(ns.db.hideNegative) ~= "table" then ns.db.hideNegative = {} end
  if type(ns.db.sortKey) ~= "string" then ns.db.sortKey = "default" end
  if type(ns.db.descending) ~= "boolean" then ns.db.descending = true end
  if type(ns.db.keepCategories) ~= "boolean" then ns.db.keepCategories = false end
  ns.Columns.InvalidateVisible()
end

function V.CurrentProfession() return ns.TradeSkill.CurrentProfessionKey() end

-- Save the profession that is loaded now (window closing, or switching away).
function V.Save()
  if current and ns.db then saved[current] = snapshot() end
end

-- Loads the open profession's state if it isn't the one loaded already.
-- Returns true if a different profession's state was loaded.
function V.Sync()
  if not ns.db then return false end
  local key = V.CurrentProfession()
  if not key or key == current then return false end
  V.Save()
  apply(saved[key])
  current = key
  return true
end

-- Window closed: remember, and forget which profession was loaded so the
-- next open always restores from the saved copy.
function V.OnClose()
  V.Save()
  current = nil
end

function V.IsLoaded() return current ~= nil end

-- Addon load: bind to this character's saved state. Nothing is loaded into
-- ns.db until a profession window opens.
function V.Init()
  saved = ns.charDB and ns.charDB.professionState or {}
  current = nil
  if ns.db then apply(nil) end
end

-- Forget everything saved for this character (/psort state reset).
function V.ClearAll()
  wipe(saved)
  current = nil
  if ns.db then apply(nil) end
end

function V.Describe()
  local n = 0
  for _ in pairs(saved) do n = n + 1 end
  return ("open=%s, professions saved=%d"):format(tostring(current), n)
end

function V.SavedFor(key) return saved[key] end
