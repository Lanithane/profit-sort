-- Profit Sort :: Adapter :: item data
-- Item data can be uncached at first: we ask the client to load it and send
-- ITEM_INFO_RECEIVED (itemID) when one we were waiting for arrives.
local _, ns = ...

local I = {}
ns.Items = I

local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local getCount = (C_Item and C_Item.GetItemCount) or GetItemCount
local getIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
local requestLoad = C_Item and C_Item.RequestLoadItemDataByID

local facts = {}    -- [itemID] = { level, quality }; item data never changes in a session
local waiting = {}  -- [itemID] = true while we wait for GET_ITEM_INFO_RECEIVED

local function request(itemID)
  if waiting[itemID] then return end
  waiting[itemID] = true
  if requestLoad then pcall(requestLoad, itemID) end
end

local function raw(itemID)
  if not getInfo then return nil end
  local ok, name, _, quality, _, minLevel, _, _, _, _, icon = pcall(getInfo, itemID)
  if ok then return name, quality, minLevel, icon end
end

-- { level = requiresLevel, quality = 0..4 } for an item, or nil while loading.
function I.Facts(itemID)
  if not itemID then return nil end
  local c = facts[itemID]
  if c then return c end
  local _, quality, minLevel = raw(itemID)
  if minLevel then
    c = { level = minLevel, quality = quality }
    facts[itemID] = c
    return c
  end
  request(itemID)
end

-- name, quality, icon (name may be nil until the item data loads).
function I.Info(itemID)
  if not itemID then return nil end
  local name, quality, _, icon = raw(itemID)
  if not name then request(itemID) end
  if not icon and getIcon then
    local ok, ic = pcall(getIcon, itemID)
    if ok then icon = ic end
  end
  return name, quality, icon
end

-- How many the player has, bank included.
function I.Count(itemID)
  if not itemID or not getCount then return 0 end
  local ok, n = pcall(getCount, itemID, true)
  return (ok and tonumber(n)) or 0
end

-- Item ID from an item link, or nil.
function I.IDFromLink(link)
  return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
end

ns.Events.On("GET_ITEM_INFO_RECEIVED", "item info", function(_, itemID)
  itemID = tonumber(itemID)
  if itemID and waiting[itemID] then
    waiting[itemID] = nil
    ns.Events.Send("ITEM_INFO_RECEIVED", itemID)
  end
end)
