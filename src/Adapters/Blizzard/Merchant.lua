-- Profit Sort :: Adapter :: merchants
-- Remembers what vendors charge (ProfessionSortDB.vendorPrices), so vendor
-- reagents are priced right even if Auctionator hasn't cached them.
local _, ns = ...

local MAX_ITEMS = 500 -- no vendor sells more; guards against a bad API answer

local function itemAt(i)
  local price, qty, extended
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local ok, info = pcall(C_MerchantFrame.GetItemInfo, i)
    if ok and type(info) == "table" then
      price, qty, extended = info.price, info.stackCount, info.hasExtendedCost
    end
  end
  if price == nil and GetMerchantItemInfo then
    local ok, _, _, p, q, _, _, _, ext = pcall(GetMerchantItemInfo, i)
    if ok then price, qty, extended = p, q, ext end
  end
  local id = GetMerchantItemID and GetMerchantItemID(i)
  if not id and GetMerchantItemLink then id = ns.Items.IDFromLink(GetMerchantItemLink(i)) end
  return id, price, qty, extended
end

local function scan()
  if not (ns.db and GetMerchantNumItems) then return end
  if type(ns.db.vendorPrices) ~= "table" then ns.db.vendorPrices = {} end
  local store = ns.db.vendorPrices
  local changed = false
  for i = 1, math.min(GetMerchantNumItems() or 0, MAX_ITEMS) do
    local id, price, qty, extended = itemAt(i)
    if type(id) == "number" and type(price) == "number" and price > 0 and not extended then
      local unit = price / math.max(1, tonumber(qty) or 1)
      if store[id] ~= unit then store[id] = unit changed = true end
    end
  end
  if changed then ns.Events.Send("PRICES_CHANGED", true) end
end

-- MERCHANT_UPDATE can fire many times while a vendor loads; scan once.
local queueScan = ns.Debounce(0.2, "vendor prices", scan)
ns.Events.On("MERCHANT_SHOW", "vendor prices", queueScan)
ns.Events.On("MERCHANT_UPDATE", "vendor prices", queueScan)
