-- Profit Sort :: Domain :: Shopping :: shopping list
-- The list of queued recipes (ProfessionSortCharDB.shop.items), quantities
-- and per-item buy/craft choices, and the public API other code calls
-- (ns.Shop.API). The window is UI/Shop/ShopWindow.lua; recipe trees come
-- from Domain/Recipes/RecipeBook.lua; prices from Domain/Pricing.
local _, root = ...
root.Shop = root.Shop or {}
local ns = root.Shop -- the shopping list context's own namespace

ns.CALLER = root.CALLER
ns.LIST_NAME = "Profit Sort"   -- Auctionator shopping list name
ns.VERSION = root.VERSION
ns.Yield = root.Yield

local clampQty = function(q) return root.SavedVariables.ClampQty(q) end

-- One error log and one printer for the whole addon.
function ns.Print(msg) root.Print(msg) end
function ns.Error(key, err, stack) root.ReportError("shopping list: " .. tostring(key or "?"), err, stack) end
function ns.Try(key, fn, ...) return root.Safe("shopping list: " .. tostring(key or "?"), fn, ...) end

-- Saved data (sanitized by Application/SavedVariables.lua on load).
function ns.DB()
  ns.db = root.db and root.db.shop or ns.db or { recipes = {}, settings = {} }
  return ns.db
end
function ns.CharDB()
  ns.char = root.charDB and root.charDB.shop or ns.char or { items = {}, craft = {} }
  return ns.char
end
function ns.InitDB() return ns.DB(), ns.CharDB() end

-- Prices: the addon's one price service (vendor-first rule, one cache).
ns.Prices = {
  Unit = function(itemID, src) return root.Pricing.ReagentUnitPrice(tonumber(itemID), src) end,
  HasAuctionator = function() return root.Pricing.HasAuctionator() end,
  HasTSM = function() return root.Pricing.HasTSM() end,
}

-- Item helpers (shared with the window).
function ns.ItemCount(itemID) return root.Items.Count(itemID) end
function ns.ItemInfo(itemID) return root.Items.Info(itemID) end
function ns.OpenProfessionName() return root.TradeSkill.OpenProfessionName() end

----------------------------------------------------------------------
-- Coalesced refresh
----------------------------------------------------------------------
local REFRESH_DELAY = 0.15
local PRICE_DELAY = 0.5      -- price updates arrive in bursts during AH scans
local refreshPending = false

ns.stats = { refreshes = 0, refreshMs = 0, maxRefreshMs = 0 }

local function doRefresh()
  refreshPending = false
  if ns.UI and ns.UI.IsShown and ns.UI.IsShown() then
    ns.Try("refresh", ns.UI.Refresh)
  end
end

-- Prices changed (Auctionator DB update, AH closed, vendor prices).
function ns.OnPricesChanged()
  ns.RequestRefresh(PRICE_DELAY)
end

function ns.RequestRefresh(delay)
  if refreshPending then return end
  if not (ns.UI and ns.UI.IsShown and ns.UI.IsShown()) then return end -- OnShow refreshes anyway
  refreshPending = true
  if C_Timer and C_Timer.After then
    C_Timer.After(tonumber(delay) or REFRESH_DELAY, doRefresh)
  else
    doRefresh()
  end
end

----------------------------------------------------------------------
-- Public API (other addons call these, so none of them may throw)
----------------------------------------------------------------------
local API = {}
API.version = ns.VERSION
ns.API = API

local function findItem(recipeID)
  if not recipeID then return nil end
  for i, it in ipairs(ns.CharDB().items) do
    if it.recipeID == recipeID then return i, it end
  end
end

local function recipeEntry(recipeID)
  if not (ns.Recipes and ns.Recipes.Get) then return nil end
  local ok, e = ns.Try("recipe lookup", ns.Recipes.Get, recipeID)
  if ok and type(e) == "table" then return e end
end

local function addImpl(recipeID, qty, name, prof)
  recipeID = tonumber(recipeID)
  if not recipeID then return end
  qty = clampQty(qty)
  local _, it = findItem(recipeID)
  local entry = recipeEntry(recipeID)
  if type(name) ~= "string" then name = nil end
  if type(prof) ~= "string" then prof = nil end
  if it then
    it.qty = clampQty(it.qty + qty)
    if not it.prof then it.prof = prof or (entry and entry.prof) or ns.OpenProfessionName() end
  else
    if not name then
      name = entry and entry.name
      if not name then
        local ri = root.TradeSkill.RecipeInfo(recipeID)
        name = ri and ri.name or nil
      end
    end
    prof = (entry and entry.prof) or prof or ns.OpenProfessionName()
    table.insert(ns.CharDB().items, { recipeID = recipeID, qty = qty, name = name, prof = prof })
  end
  API.Show()
  ns.RequestRefresh()
  return true
end

local function setQtyImpl(recipeID, qty)
  local i, it = findItem(tonumber(recipeID))
  if not it then return end
  qty = math.floor(tonumber(qty) or 0)
  if qty <= 0 then table.remove(ns.CharDB().items, i) else it.qty = clampQty(qty) end
  ns.RequestRefresh()
  return true
end

function API.Add(...) return (select(2, ns.Try("add", addImpl, ...))) end
function API.SetQty(...) return (select(2, ns.Try("set quantity", setQtyImpl, ...))) end
function API.Remove(recipeID) return API.SetQty(recipeID, 0) end

local function clearImpl()
  wipe(ns.CharDB().items)
  ns.RequestRefresh()
end

local function getItemsImpl()
  local out = {}
  for i, it in ipairs(ns.CharDB().items) do
    out[i] = { recipeID = it.recipeID, qty = it.qty, name = it.name, prof = it.prof }
  end
  return out
end

function API.Clear() ns.Try("clear", clearImpl) end
function API.GetItems() return select(2, ns.Try("get items", getItemsImpl)) or {} end

function API.Show()
  if ns.UI and ns.UI.Show then ns.Try("show", ns.UI.Show) end
end

function API.Hide()
  if ns.UI and ns.UI.Hide then ns.Try("hide", ns.UI.Hide) end
end

function API.Toggle()
  if ns.UI and ns.UI.Toggle then ns.Try("toggle", ns.UI.Toggle) end
end

function API.IsShown()
  return (ns.UI and ns.UI.IsShown and ns.UI.IsShown()) and true or false
end


function API.Scan()
  if ns.Recipes and ns.Recipes.Scan then ns.Try("scan", ns.Recipes.Scan, true) end
end

----------------------------------------------------------------------
-- Events
----------------------------------------------------------------------
local initialized = false
function ns.Init()
  if initialized then return end
  initialized = true
  ns.InitDB()
  if ns.Recipes and ns.Recipes.Init then ns.Try("recipes init", ns.Recipes.Init) end
  if ns.Recipes and ns.Recipes.OnScanned then
    ns.Recipes.OnScanned(function() ns.RequestRefresh() end)
  end
  if ns.UI and ns.UI.Init then ns.Try("window", ns.UI.Init) end
end

local function hasItems()
  local c = ns.char
  return c and #c.items > 0
end

function ns.OnLogin()
  ns.Init()
  if ns.CharDB().open then API.Show() end
end

local E = root.Events
E.On("AUCTION_HOUSE_SHOW", "shopping list", function()
  local c = ns.CharDB()
  -- Only pop up when there is something queued (an empty list at every AH visit is noise).
  if c.openWithAH and #c.items > 0 and not API.IsShown() then API.Show() end
end)
local function bagsChanged() if hasItems() then ns.RequestRefresh() end end
for _, e in ipairs({ "BAG_UPDATE_DELAYED", "BANKFRAME_OPENED", "PLAYERBANKSLOTS_CHANGED" }) do
  E.On(e, "shopping list", bagsChanged)
end
E.Listen("ITEM_INFO_RECEIVED", "shopping list", function() ns.RequestRefresh() end)
E.Listen("PRICES_CHANGED", "shopping list", function() ns.OnPricesChanged() end)
E.Listen("YIELD_CHANGED", "shopping list", function() ns.RequestRefresh() end)

----------------------------------------------------------------------
-- /psort list ... (and /pslist, /shop), registered in Application/Commands.lua
----------------------------------------------------------------------
function ns.HelpLines()
  return {
    "  /psort list  (or /shop)  -- show or hide the shopping list",
    "  /psort list clear  -- empty the shopping list",
    "  /psort list scan  -- re-read the recipes of the open profession window",
    "  /psort list perf  -- shopping list refresh and scan timings",
  }
end

local function perf()
  local s = ns.stats
  local avg = s.refreshes > 0 and (s.refreshMs / s.refreshes) or 0
  ns.Print(("shopping list refreshes: %d, average %.1f ms, slowest %.1f ms"):format(s.refreshes, avg, s.maxRefreshMs))
  if ns.Recipes and ns.Recipes.stats then
    local r = ns.Recipes.stats
    print(("  recipe scans: %d, last one checked %d recipes in %.1f ms, %d changes")
      :format(r.scans or 0, r.lastCount or 0, r.lastMs or 0, r.lastChanged or 0))
  end
end

function ns.Slash(msg)
  msg = strtrim(msg or ""):lower()
  if msg == "" or msg == "toggle" then
    API.Toggle()
  elseif msg == "show" then
    API.Show()
  elseif msg == "hide" then
    API.Hide()
  elseif msg == "clear" then
    API.Clear()
    ns.Print("shopping list cleared.")
  elseif msg == "scan" then
    if not (ProfessionsFrame and ProfessionsFrame:IsShown()) then
      ns.Print("open a profession window first; its recipes are learned automatically.")
    end
    API.Scan()
  elseif msg == "perf" then
    perf()
  else
    for _, l in ipairs(ns.HelpLines()) do print(l) end
  end
end
