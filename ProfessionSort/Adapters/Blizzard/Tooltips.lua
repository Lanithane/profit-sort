-- Profit Sort :: Adapter :: tooltips
-- A hidden scanning tooltip, and a way to watch every named GameTooltip.
local _, ns = ...

local Plain = function(t) return ns.Format.Plain(t) end

local ST = {}
ns.ScanTooltip = ST

local tip
local TIP_NAME = "ProfessionSortScanTip"

-- Fills the hidden tooltip with an item and calls visit(leftText, rightText)
-- for each line (color codes removed) until visit returns true.
function ST.Read(itemID, visit)
  if not tip then
    tip = CreateFrame("GameTooltip", TIP_NAME, nil, "GameTooltipTemplate")
  end
  tip:SetOwner(WorldFrame, "ANCHOR_NONE")
  tip:ClearLines()
  local ok = pcall(tip.SetItemByID, tip, itemID)
  if not ok then tip:Hide() return end
  local okWalk, err = pcall(function()
    for i = 1, tip:NumLines() or 0 do
      local l = _G[TIP_NAME .. "TextLeft" .. i]
      local r = _G[TIP_NAME .. "TextRight" .. i]
      if visit(Plain(l and l:GetText()), Plain(r and r:GetText())) then break end
    end
  end)
  tip:Hide()
  if not okWalk then error(err, 0) end
end

-- Text of line i of a named tooltip, or nil.
function ST.Line(tt, i)
  local name = tt and tt.GetName and tt:GetName()
  local fs = name and _G[name .. "TextLeft" .. i]
  return fs and fs:GetText() or nil
end

-- Calls fn(tooltip) whenever any named GameTooltip shows. Hooks GameTooltip
-- now and every other named GameTooltip at login (and again a little later,
-- for tooltips that load on demand).
local watchers, hooked = {}, {}

local function onShow(tt)
  for i = 1, #watchers do pcall(watchers[i], tt) end
end

local function hook(f)
  if hooked[f] then return end
  hooked[f] = true
  pcall(f.HookScript, f, "OnShow", onShow)
end

local function hookAll()
  if not EnumerateFrames then return end
  local f = EnumerateFrames()
  while f do
    if not hooked[f] then
      local ok, isTip = pcall(function()
        return f:GetObjectType() == "GameTooltip" and f:GetName() ~= nil and not (f.IsForbidden and f:IsForbidden())
      end)
      if ok and isTip then hook(f) end
    end
    f = EnumerateFrames(f)
  end
end

local started = false
function ST.WatchAll(fn)
  watchers[#watchers + 1] = fn
  if started then return end
  started = true
  if GameTooltip and GameTooltip.HookScript then
    hook(GameTooltip)
    pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetSpell", onShow)
  end
  ns.Events.On("PLAYER_LOGIN", "tooltip hooks", function()
    hookAll()
    ns.After(5, "tooltip hooks", hookAll)
  end)
end
