-- Profit Sort :: Application :: saved variables
-- One place that knows the shape of ProfessionSortDB (account) and
-- ProfessionSortCharDB (character): defaults, type and range checks, and an
-- ordered list of migrations keyed by db.schema. Domain code can trust what
-- it reads from ns.db after Load().
--
-- WoW stores saved variables in WTF/.../SavedVariables/<folder name>.lua.
-- The folder was renamed ProfessionSort -> profit-sort in 2.1.0 (the WTF
-- files were copied to the new name). The variable names inside stay
-- ProfessionSortDB / ProfessionSortCharDB: renaming them would lose data.
local ADDON, ns = ...

local SV = {}
ns.SavedVariables = SV

SV.SCHEMA = 2

local GD = ns.GameData

----------------------------------------------------------------------
-- Value checks
----------------------------------------------------------------------
local function finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- Number clamped to lo..hi, or `default` if it isn't a finite number.
function SV.Num(v, lo, hi, default)
  v = tonumber(v)
  if not finite(v) then return default end
  return math.min(hi, math.max(lo, v))
end

function SV.Int(v, lo, hi, default)
  v = SV.Num(v, lo, hi, nil)
  if v == nil then return default end
  return math.floor(v + 0.5)
end

local function bool(v, default)
  if type(v) == "boolean" then return v end
  return default
end

local function str(v, default, maxLen)
  if type(v) == "string" and v ~= "" and #v <= (maxLen or 500) then return v end
  return default
end

-- Table whose keys pass keyOk and values are `true`.
local function flagSet(v, keyOk)
  local out = {}
  if type(v) == "table" then
    for k, x in pairs(v) do if x == true and keyOk(k) then out[k] = true end end
  end
  return out
end

local function isQuality(k) return type(k) == "number" and k >= 0 and k <= 8 and k == math.floor(k) end
local function isString(k) return type(k) == "string" end

----------------------------------------------------------------------
-- The "view" keys: sort and filters, also saved per profession (ViewState)
----------------------------------------------------------------------
-- Cleans a table holding view keys (ns.db itself, or a saved per-profession
-- entry). Keys that are absent stay absent.
function SV.SanitizeView(t)
  if type(t) ~= "table" then return nil end
  if t.sortKey ~= nil then t.sortKey = str(t.sortKey, "default", 64) end
  if t.descending ~= nil then t.descending = bool(t.descending, true) end
  if t.keepCategories ~= nil then t.keepCategories = bool(t.keepCategories, false) end
  t.levelMin = SV.Int(t.levelMin, 0, 1000, nil)
  t.levelMax = SV.Int(t.levelMax, 0, 1000, nil)
  t.minSoldPerDay = SV.Num(t.minSoldPerDay, 0, GD.LIMITS.minSoldPerDay, nil)
  if t.minSoldPerDay == 0 then t.minSoldPerDay = nil end
  if t.hiddenQualities ~= nil then t.hiddenQualities = flagSet(t.hiddenQualities, isQuality) end
  if t.hideNegative ~= nil then t.hideNegative = flagSet(t.hideNegative, isString) end
  return t
end

----------------------------------------------------------------------
-- Account data
----------------------------------------------------------------------
local DEFAULTS = {
  sortKey = "default",
  descending = true,
  keepCategories = false,
  source = "auctionator",          -- auctionator | tsm (detail pane)
  showListValues = true,
  tsmValueSource = GD.TSM.value,
  tsmMatSource = GD.TSM.mats,
  tsmSaleRateSource = GD.TSM.saleRate,
  tsmSoldPerDaySource = GD.TSM.soldPerDay,
  profitMultiplier = 1.5,
  keepWindowOpen = false,           -- 2.0.0: opt-in (changes Blizzard's panel manager)
  windowExtraW = 0,
  windowExtraH = 0,
}

local function sanitizeYields(y)
  local out = {}
  if type(y) ~= "table" then return out end
  local cap = 1e7
  for itemID, r in pairs(y) do
    if type(itemID) == "number" and type(r) == "table" then
      local crafts = SV.Num(r.crafts, 0, cap, nil)
      local made = SV.Num(r.made, 0, cap, 0)
      if crafts and crafts > 0 then out[itemID] = { crafts = crafts, made = made } end
    end
  end
  return out
end

local function sanitizeAccount(db)
  SV.SanitizeView(db)
  db.source = (db.source == "tsm" or db.source == "auctionator") and db.source or nil
  db.showListValues = bool(db.showListValues, nil)
  for _, k in ipairs({ "tsmValueSource", "tsmMatSource", "tsmSaleRateSource", "tsmSoldPerDaySource" }) do
    db[k] = str(db[k], nil, 500)
  end
  db.profitMultiplier = SV.Num(db.profitMultiplier, 1, 3, nil)
  db.lastAuctionatorUpdate = SV.Num(db.lastAuctionatorUpdate, 0, 4e9, nil)
  db.chefRankOverride = SV.Int(db.chefRankOverride, 0, GD.CHEF.maxRank, nil)
  db.chefRankSeen = SV.Int(db.chefRankSeen, 0, GD.CHEF.maxRank, nil)
  db.windowExtraW = SV.Num(db.windowExtraW, -2000, 4000, nil)
  db.windowExtraH = SV.Num(db.windowExtraH, -2000, 4000, nil)
  db.compactWindow, db.compactExtraH = nil, nil -- Compact view removed in 2.0.0 (Scale replaces it)
  -- Scale slider (2.0.0): 20% to 150%.
  db.professionScale = SV.Num(db.professionScale, 0.2, 1.5, nil)
  db.shopScale = SV.Num(db.shopScale, 0.2, 1.5, nil)
  db.lastBuild = SV.Int(db.lastBuild, 0, 1e7, nil)
  for _, k in ipairs({ "keepWindowOpen", "keepOriginalArt" }) do db[k] = bool(db[k], nil) end
  db.yields = sanitizeYields(db.yields)

  local vp = {}
  if type(db.vendorPrices) == "table" then
    for id, p in pairs(db.vendorPrices) do
      if type(id) == "number" and finite(p) and p > 0 then vp[id] = p end
    end
  end
  db.vendorPrices = vp

  if db.columns ~= nil then
    local clean, seen = {}, {}
    if type(db.columns) == "table" then
      for _, id in ipairs(db.columns) do
        if type(id) == "string" and not seen[id] then seen[id] = true clean[#clean + 1] = id end
      end
    end
    db.columns = clean
  end
  if type(db.chefNode) ~= "table" then db.chefNode = nil end
  if type(db.lastErrors) ~= "table" then db.lastErrors = nil end
  if type(db.shop) ~= "table" then db.shop = nil end
end

----------------------------------------------------------------------
-- Character data
----------------------------------------------------------------------
local SHOP_CHAR_DEFAULTS = {
  open = false, width = 360, height = 520, showAH = true, showTSM = true,
  openWithAH = true, migrated = false,
}

local function clampQty(q)
  return SV.Int(q, 1, GD.LIMITS.shopQty, 1)
end
SV.ClampQty = clampQty

local function sanitizeShop(acct, char)
  -- Account part: recipe cache (cleaned by Domain/Recipes/RecipeBook.lua) and settings.
  local s = acct
  s.version = s.version or 1
  if type(s.recipes) ~= "table" then s.recipes = {} end
  if type(s.settings) ~= "table" then s.settings = {} end
  s.yields = nil -- learned yields live in ProfessionSortDB.yields only

  local c = char
  if type(c.items) ~= "table" then c.items = {} end
  if type(c.craft) ~= "table" then c.craft = {} end
  c.dock = nil -- "attach to profession window" was removed in 2.0.0
  local p = c.point
  if not (type(p) == "table" and type(p[1]) == "string" and finite(p[4] or 0) and finite(p[5] or 0)) then
    c.point = { "CENTER", nil, "CENTER", 0, 0 }
  end
  for k, v in pairs(SHOP_CHAR_DEFAULTS) do
    if c[k] == nil or type(c[k]) ~= type(v) then c[k] = v end
  end
  c.width = SV.Num(c.width, 200, 4000, SHOP_CHAR_DEFAULTS.width)
  c.height = SV.Num(c.height, 200, 4000, SHOP_CHAR_DEFAULTS.height)
  -- Queue: drop malformed entries, merge duplicates, cap quantities.
  local seen = {}
  for i = #c.items, 1, -1 do
    local it = c.items[i]
    if type(it) ~= "table" or type(it.recipeID) ~= "number" then
      table.remove(c.items, i)
    else
      it.qty = clampQty(it.qty)
      if type(it.name) ~= "string" then it.name = nil end
      if type(it.prof) ~= "string" then it.prof = nil end
      local first = seen[it.recipeID]
      if first then
        first.qty = clampQty(first.qty + it.qty)
        table.remove(c.items, i)
      else
        seen[it.recipeID] = it
      end
    end
  end
  for k, v in pairs(c.craft) do
    if type(k) ~= "number" or v ~= true then c.craft[k] = nil end
  end
end

----------------------------------------------------------------------
-- Migrations (db.schema). Each runs once, protected; one failing migration
-- doesn't stop the others or the rest of loading.
----------------------------------------------------------------------
local MIGRATIONS = {}

-- 1: everything 0.2 - 1.1.3 did with one-off checks and flags.
MIGRATIONS[1] = function(db, char, existed)
  if db.tsmMatSource == "first(VendorBuy, DBMinBuyout, DBMarket)"
     or db.tsmMatSource == "first(MatPrice, VendorBuy, DBMinBuyout, DBMarket)" then
    db.tsmMatSource = GD.TSM.mats -- 0.2.0 and 0.8.5 defaults -> vendor-first (0.8.6)
  end
  if db.levelMin == 45 and db.levelMax == 60 then db.levelMin = 35 end -- 0.4.0 "End game" preset
  if not db.valuesRestored053 then db.showListValues = true end
  db.ahCut = nil -- 1.1.3: profit no longer takes an AH cut
  -- Columns: first set from the 0.6 single-value setting, then 0.8.6 / 0.8.7 additions.
  if db.columns == nil then
    local src = db.source == "tsm" and "tsm" or "auc"
    db.columns = (db.showListValues ~= false) and { src .. "_profit" } or {}
  end
  local function addAfter(after, new)
    for _, p in ipairs({ "auc", "tsm" }) do
      for i, id in ipairs(db.columns) do
        if id == p .. after then table.insert(db.columns, i + 1, p .. new) break end
      end
    end
  end
  if not db.rawProfitColumn086 then addAfter("_profit", "_profitraw") end
  if not db.rawMarginColumn087 then addAfter("_margin", "_marginraw") end
  -- Keep-open was on by default up to 1.1.3; keep it on for existing installs.
  if existed and db.keepWindowOpen == nil then db.keepWindowOpen = true end
end

-- 2: flags replaced by the schema number; the Filter-menu flag is per session now.
MIGRATIONS[2] = function(db)
  db.valuesRestored053, db.rawProfitColumn086, db.rawMarginColumn087 = nil, nil, nil
  db.filterMenuWorks = nil
end

----------------------------------------------------------------------
-- Load (ADDON_LOADED)
----------------------------------------------------------------------
function SV.Load()
  local db = rawget(_G, "ProfessionSortDB")
  local existed = type(db) == "table" and next(db) ~= nil
  if type(db) ~= "table" then db = {} end
  ProfessionSortDB = db
  local char = rawget(_G, "ProfessionSortCharDB")
  if type(char) ~= "table" then char = {} end
  ProfessionSortCharDB = char
  -- Set first, so /psort errors works even if something below fails.
  ns.db, ns.charDB = db, char

  ns.Safe("saved settings", sanitizeAccount, db)
  local schema = SV.Int(db.schema, 0, 1000, 0)
  for v = schema + 1, SV.SCHEMA do
    if MIGRATIONS[v] then ns.Safe("migration " .. v, MIGRATIONS[v], db, char, existed) end
  end
  db.schema = SV.SCHEMA
  for k, v in pairs(DEFAULTS) do
    if db[k] == nil then db[k] = v end
  end
  if type(db.hiddenQualities) ~= "table" then db.hiddenQualities = {} end
  if type(db.hideNegative) ~= "table" then db.hideNegative = {} end
  if type(db.columns) ~= "table" then db.columns = {} end

  if type(char.professionState) ~= "table" then char.professionState = {} end
  for key, entry in pairs(char.professionState) do
    if type(key) ~= "string" or type(entry) ~= "table" then
      char.professionState[key] = nil
    else
      SV.SanitizeView(entry)
    end
  end

  if type(db.shop) ~= "table" then db.shop = {} end
  if type(char.shop) ~= "table" then char.shop = {} end
  ns.Safe("shopping list data", sanitizeShop, db.shop, char.shop)
  -- 0.7 kept the list inside ProfessionSortCharDB.shopping; carried over once.
  ns.Safe("shopping list migration", SV.MigrateOldShoppingList, char)
  return db, char
end

function SV.MigrateOldShoppingList(char)
  local c = char.shop
  if c.migrated then return end
  local old = char.shopping
  if type(old) == "table" then
    if type(old.items) == "table" and #old.items > 0 and #c.items == 0 then
      for _, it in ipairs(old.items) do
        if type(it) == "table" and type(it.recipeID) == "number" then
          c.items[#c.items + 1] = { recipeID = it.recipeID, qty = clampQty(it.qty),
            name = type(it.name) == "string" and it.name or nil }
        end
      end
    end
    if old.showAH ~= nil then c.showAH = old.showAH and true or false end
    if old.showTSM ~= nil then c.showTSM = old.showTSM and true or false end
  end
  c.migrated = true
end

-- After PLAYER_LOGIN (TSM loaded): a saved TSM price string TSM rejects
-- would give "no price" everywhere; fall back to the default and say so.
function SV.CheckTSMStrings()
  if not (ns.db and ns.TSM.Has()) then return end
  for key, default in pairs({ tsmValueSource = GD.TSM.value, tsmMatSource = GD.TSM.mats,
      tsmSaleRateSource = GD.TSM.saleRate, tsmSoldPerDaySource = GD.TSM.soldPerDay }) do
    local cur = ns.db[key]
    if cur ~= default then
      local ok, why = ns.TSM.Validate(cur)
      if not ok then
        ns.db[key] = default
        ns.Print(("TSM rejected the saved price string %q (%s); using %s."):format(
          tostring(cur):gsub("|", "||"), tostring(why or "invalid"):gsub("|", "||"), default))
      end
    end
  end
end

-- Logout (also /reload): keep the last errors for the next session.
ns.Events.On("PLAYER_LOGOUT", "save errors", function() ns.SaveErrors(ns.db) end)
