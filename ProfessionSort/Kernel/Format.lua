-- Profit Sort :: Kernel :: text formatting shared by columns, detail pane and shopping list
local _, ns = ...

local F = {}
ns.Format = F

local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:1:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:1:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:1:0|t"
F.DASH = "|cff808080-|r"

-- Short money with coin icons: 123g / 12g 34s / 34s 56c / 56c.
function F.Money(copper, color)
  copper = math.floor(copper + 0.5) -- round first so -0.3c doesn't show as "-0c"
  local neg = copper < 0
  copper = math.abs(copper)
  local g = math.floor(copper / 10000)
  local s = math.floor(copper / 100) % 100
  local c = copper % 100
  local hex = "|c" .. (color or "ffffffff")
  local function n(v) return hex .. v .. "|r" end
  local parts
  if g >= 100 then parts = n(g) .. GOLD
  elseif g >= 1 then parts = n(g) .. GOLD .. (s > 0 and (n(s) .. SILVER) or "")
  elseif s >= 1 then parts = n(s) .. SILVER .. (c > 0 and (n(c) .. COPPER) or "")
  else parts = n(c) .. COPPER end
  return (neg and n("-") or "") .. parts
end

-- Full money string from the game (gold, silver and copper), red if negative.
function F.FullMoney(copper)
  copper = math.floor(copper + 0.5)
  local str = GetMoneyString and function(v) return GetMoneyString(v, true) end
    or function(v) return F.Money(v) end
  if copper >= 0 then
    return WHITE_FONT_COLOR and WHITE_FONT_COLOR:WrapTextInColorCode(str(copper)) or str(copper)
  end
  local s = "-" .. str(-copper)
  return RED_FONT_COLOR and RED_FONT_COLOR:WrapTextInColorCode(s) or ("|cffff4040" .. s .. "|r")
end

function F.Profit(v)
  if not v then return F.DASH end
  return F.Money(v, v >= 0 and "ff40ff40" or "ffff4040")
end

function F.PositiveMoney(v)
  if not v or v <= 0 then return F.DASH end
  return F.Money(v)
end

function F.Percent(v)
  if not v then return F.DASH end
  local pct = math.floor(v * 100 + 0.5)
  return (pct >= 0 and "|cff40ff40" or "|cffff4040") .. pct .. "%|r"
end

function F.Rate(v)
  if not v then return F.DASH end
  return "|cffffffff" .. ("%.3f"):format(v) .. "|r"
end

function F.PerDay(v)
  if not v then return F.DASH end
  local s
  if v >= 1000 then s = ("%.1fk"):format(v / 1000)
  elseif v >= 10 then s = tostring(math.floor(v + 0.5))
  else s = ("%.1f"):format(v) end
  return "|cffffffff" .. s .. "|r"
end

function F.Ago(seconds)
  if seconds < 60 then return "just now" end
  if seconds < 3600 then return math.floor(seconds / 60) .. "m ago" end
  if seconds < 86400 then return math.floor(seconds / 3600) .. "h ago" end
  return math.floor(seconds / 86400) .. "d ago"
end

-- Removes color codes, textures and hyperlinks so text from other addons or
-- the game can be shown or matched safely.
function F.Plain(t)
  if type(t) ~= "string" then return "" end
  return (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|H.-|h(.-)|h", "%1"))
end
