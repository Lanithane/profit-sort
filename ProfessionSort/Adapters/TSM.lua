-- Profit Sort :: Adapter :: TradeSkillMaster
-- Only TSM's public API (TSM_API) is used, plus reading the "TSM AuctionDB"
-- line of an item tooltip for the scan age (TSM_API has no scan-time call).
local _, ns = ...

local T = {}
ns.TSM = T

local function api()
  local t = rawget(_G, "TSM_API")
  return type(t) == "table" and t or nil
end

function T.Has()
  local t = api()
  return t ~= nil and type(t.GetCustomPriceValue) == "function"
end

-- Value of a TSM custom price string for an item, or nil. NaN and errors are nil.
function T.Price(priceString, itemID)
  if not (itemID and type(priceString) == "string" and T.Has()) then return nil end
  local ok, v = pcall(api().GetCustomPriceValue, priceString, "i:" .. itemID)
  if ok and type(v) == "number" and v == v then return v end
end

local MAX_STRING = 500 -- a price string longer than this is a paste accident

-- Checks a TSM price string before saving it. Returns ok, reason.
function T.Validate(str)
  if not T.Has() then return false, "TSM isn't loaded" end
  if type(str) ~= "string" or strtrim(str) == "" then return false, "empty" end
  if #str > MAX_STRING then return false, "too long" end
  if str:find("|", 1, true) then return false, "contains | (color code or link)" end
  local t = api()
  if type(t.IsCustomPriceValid) == "function" then
    local ok, valid, err = pcall(t.IsCustomPriceValid, str)
    if ok then return valid and true or false, err end
  end
  return true
end

-- TSM prints the scan age on item tooltips
-- ("TSM AuctionDB   79 auctions (58 Min 4 Sec ago)"). The scan time is the
-- same for every item, so one answer is shared by all items for a minute;
-- items whose tooltip has no such line are remembered as misses for a
-- minute too. The line's text is TSM's and may be localized: no match just
-- means the line is not shown.
local TTL = 60
local shared          -- { at, text }
local misses = {}     -- [itemID] = time of a miss

local function read(itemID)
  local found
  ns.ScanTooltip.Read(itemID, function(left, right)
    if left:find("AuctionDB", 1, true) then
      found = right:match("%(%s*([^%(%)]-)%s*%)%s*$")
      return true
    end
  end)
  return found
end

function T.ScanAge(itemID)
  if not (itemID and T.Has()) then return nil end
  local now = GetTime and GetTime() or 0
  if shared and now - shared.at < TTL then return shared.text end
  if misses[itemID] and now - misses[itemID] < TTL then return nil end
  local ok, text = pcall(read, itemID)
  if ok and text then
    shared = { at = now, text = text }
    return text
  end
  misses[itemID] = now
  return nil
end

function T.ForgetScanAges() shared = nil wipe(misses) end
