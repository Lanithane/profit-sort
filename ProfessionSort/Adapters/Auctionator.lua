-- Profit Sort :: Adapter :: Auctionator
-- Only Auctionator's documented public API (Auctionator.API.v1) is used.
-- Auctionator is All Rights Reserved: never copy its code, only call this API.
local _, ns = ...

local A = {}
ns.Auctionator = A

local function api()
  local a = rawget(_G, "Auctionator")
  return type(a) == "table" and type(a.API) == "table" and type(a.API.v1) == "table" and a.API.v1 or nil
end

function A.Has() return api() ~= nil end

-- Calls Auctionator.API.v1[fname](caller, ...) protected. Returns a number
-- result or nil (missing function, error, NaN, or non-number).
local function call(fname, ...)
  local v1 = api()
  local fn = v1 and v1[fname]
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ns.CALLER, ...)
  if ok and type(v) == "number" and v == v then return v end
end

function A.AuctionPrice(itemID) return call("GetAuctionPriceByItemID", itemID) end
function A.VendorPrice(itemID) return call("GetVendorPriceByItemID", itemID) end
function A.AgeDays(itemID) return call("GetAuctionAgeByItemID", itemID) end

-- fn() runs after every Auctionator price database update.
function A.OnDatabaseUpdate(fn)
  local v1 = api()
  if not (v1 and type(v1.RegisterForDBUpdate) == "function") then return false end
  local ok, err = pcall(v1.RegisterForDBUpdate, ns.CALLER, ns.Wrap("Auctionator update", fn))
  if not ok then ns.ReportError("Auctionator link", err) end
  return ok
end

-- Sends a named shopping list to Auctionator's Shopping tab.
-- searchTerms: array of plain item names. Returns ok, err.
function A.CreateShoppingList(name, searchTerms)
  local v1 = api()
  if not (v1 and type(v1.CreateShoppingList) == "function") then return false, "unavailable" end
  return pcall(v1.CreateShoppingList, ns.CALLER, name, searchTerms)
end

-- Auctionator's own search string for an exact item name and quantity, or nil.
function A.SearchString(name, qty)
  local v1 = api()
  if not (v1 and type(v1.ConvertToSearchString) == "function") then return nil end
  local ok, v = pcall(v1.ConvertToSearchString, ns.CALLER, { searchString = name, isExact = true, quantity = qty })
  if ok and type(v) == "string" then return v end
end

function A.HasShoppingLists()
  local v1 = api()
  return v1 ~= nil and type(v1.CreateShoppingList) == "function"
end

-- Auctionator's own "To Craft / Profit" block in the profession details pane.
-- Not part of its API: found by its global frame name, or by its text, and
-- only ever hidden/shown (alpha), never changed otherwise. If it can't be
-- found, our own lines are drawn under the reagents instead.
local craftFrame, craftAlpha

local function textHas(fs, needle)
  if not (fs and fs.GetText and needle) then return false end
  local t = fs:GetText()
  return t and t:find(needle, 1, true) ~= nil
end

function A.CraftingInfoFrame()
  if craftFrame then return craftFrame end
  local form = ns.TradeSkill.SchematicForm()
  local named = rawget(_G, "AuctionatorCraftingInfoProfessionsFrame")
  if type(named) == "table" and named.GetObjectType then
    craftFrame = named
    return craftFrame
  end
  local cp = ns.TradeSkill.CraftingPage()
  if not cp then return nil end
  local toCraft = rawget(_G, "AUCTIONATOR_L_TO_CRAFT_COLON")
  local profit = rawget(_G, "AUCTIONATOR_L_PROFIT_COLON")
  if not (toCraft or profit) then return nil end
  for _, parent in ipairs({ form, cp }) do
    if parent and parent.GetChildren then
      for _, child in ipairs({ parent:GetChildren() }) do
        local fs = child.Total
        if fs and (textHas(fs, toCraft) or textHas(fs, profit)) then
          craftFrame = child
          return child
        end
      end
    end
  end
end

-- Hide (true) or restore (false) Auctionator's block.
function A.SetCraftingInfoHidden(hidden)
  local f = A.CraftingInfoFrame()
  if not (f and f.SetAlpha) then return end
  if hidden then
    if craftAlpha == nil then craftAlpha = f:GetAlpha() or 1 end
    f:SetAlpha(0)
  elseif craftAlpha ~= nil then
    f:SetAlpha(craftAlpha)
    craftAlpha = nil
  end
end
