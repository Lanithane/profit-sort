-- Profit Sort :: UI :: use-level range panel (From / To boxes + two-handle slider)
-- Opened from "Use level" in Blizzard's Filter menu. Sits beside the recipe
-- list so you can watch the list change while you drag.
local _, ns = ...

local LR = {}
ns.LevelRange = LR

local panel

local function maxLevel() return ns.Filters.MaxLevel() end

-- Current range as plain numbers (1..max), whatever is stored.
local function current()
  local max = maxLevel()
  local lo = tonumber(ns.db.levelMin) or 1
  local hi = tonumber(ns.db.levelMax) or max
  lo = math.max(1, math.min(lo, max))
  hi = math.max(1, math.min(hi, max))
  if lo > hi then lo, hi = hi, lo end
  return lo, hi
end

-- Store a range. The full span means "no filter"; an open end is stored as
-- nil so items with no level requirement (0) still show when From is 1.
local function store(lo, hi)
  local max = maxLevel()
  if lo > hi then lo, hi = hi, lo end
  local sLo = lo > 1 and lo or nil
  local sHi = hi < max and hi or nil
  if sLo == ns.db.levelMin and sHi == ns.db.levelMax then return end
  ns.Filters.SetLevelRange(sLo, sHi)
end

-- Short text for the menu label: "Any", "35-60", "1-20".
function LR.Text()
  if not ns.Filters.LevelActive() then return "Any" end
  local lo, hi = current()
  return lo .. "-" .. hi
end

----------------------------------------------------------------------
-- Panel
----------------------------------------------------------------------
local TRACK_W, THUMB_W = 196, 16

local function levelToX(lv)
  local max = maxLevel()
  if max <= 1 then return 0 end
  return (lv - 1) / (max - 1) * TRACK_W
end

local function xToLevel(x)
  local max = maxLevel()
  local f = math.max(0, math.min(1, x / TRACK_W))
  return math.floor(1 + f * (max - 1) + 0.5)
end

local function cursorX(track)
  local x = GetCursorPosition()
  local left = track:GetLeft()
  if not left then return 0 end -- not laid out yet
  return x / track:GetEffectiveScale() - left
end

-- Draft values while editing; written to the filter on release / Enter.
local draftLo, draftHi

local function layout()
  if not panel then return end
  local t = panel.track
  panel.lowThumb:ClearAllPoints()
  panel.lowThumb:SetPoint("CENTER", t, "LEFT", levelToX(draftLo), 0)
  panel.highThumb:ClearAllPoints()
  panel.highThumb:SetPoint("CENTER", t, "LEFT", levelToX(draftHi), 0)
  panel.fill:ClearAllPoints()
  panel.fill:SetPoint("TOPLEFT", t, "TOPLEFT", levelToX(draftLo), 0)
  panel.fill:SetPoint("BOTTOMLEFT", t, "BOTTOMLEFT", levelToX(draftLo), 0)
  panel.fill:SetWidth(math.max(1, levelToX(draftHi) - levelToX(draftLo)))
  if not panel.fromBox:HasFocus() then panel.fromBox:SetText(draftLo) end
  if not panel.toBox:HasFocus() then panel.toBox:SetText(draftHi) end
  panel.maxLabel:SetText(maxLevel())
  local active = not (draftLo == 1 and draftHi == maxLevel())
  panel.anyButton:SetEnabled(active)
end

local function syncFromDB()
  draftLo, draftHi = current()
  layout()
end

local function commit()
  store(draftLo, draftHi)
end

-- One thumb is being dragged; the other is a hard stop (handles can meet).
local function startDrag(which)
  panel.dragging = which
  ns.SafeOnUpdate(panel, "level range", function()
    local lv = xToLevel(cursorX(panel.track))
    if which == "low" then
      draftLo = math.min(lv, draftHi)
    else
      draftHi = math.max(lv, draftLo)
    end
    layout()
  end, function() panel.dragging = nil end)
end

local function stopDrag()
  if not panel.dragging then return end
  panel.dragging = nil
  panel:SetScript("OnUpdate", nil)
  commit()
end

local function makeThumb(which)
  local b = CreateFrame("Button", nil, panel.track)
  b:SetSize(THUMB_W, 24)
  b:SetFrameLevel(panel.track:GetFrameLevel() + 3)
  b:SetNormalTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  b:SetHighlightTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal", "ADD")
  b:RegisterForClicks("LeftButtonUp")
  b:SetScript("OnMouseDown", function(_, btn) if btn == "LeftButton" then startDrag(which) end end)
  b:SetScript("OnMouseUp", stopDrag)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(which == "low" and "From level" or "To level")
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

local function makeBox(label, onSet)
  local eb = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  eb:SetSize(32, 20)
  eb:SetAutoFocus(false)
  eb:SetNumeric(true)
  eb:SetMaxLetters(3)
  eb:SetJustifyH("CENTER")
  local fs = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  fs:SetText(label)
  fs:SetPoint("RIGHT", eb, "LEFT", -8, 0)
  eb.label = fs
  local function apply(self)
    local v = tonumber(self:GetText())
    if v then onSet(math.max(1, math.min(v, maxLevel()))) end
    layout()
    commit()
  end
  eb:SetScript("OnEnterPressed", function(self) apply(self); self:ClearFocus() end)
  eb:SetScript("OnTabPressed", function(self)
    apply(self)
    if self == panel.fromBox then panel.toBox:SetFocus() else panel.fromBox:SetFocus() end
  end)
  eb:SetScript("OnEditFocusLost", function(self) apply(self) end)
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus(); layout() end)
  return eb
end

local function createPanel()
  local parent = ns.TradeSkill.Frame() or UIParent
  local ok, f = pcall(CreateFrame, "Frame", "ProfessionSortLevelRange", parent, "BackdropTemplate")
  if not ok then f = CreateFrame("Frame", "ProfessionSortLevelRange", parent) end
  panel = f
  f:SetSize(250, 118)
  f:SetFrameStrata("DIALOG")
  f:SetToplevel(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  if f.SetBackdrop then
    f:SetBackdrop({
      bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      tile = true, tileSize = 16, edgeSize = 16,
      insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    f:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
  end
  f:Hide()
  tinsert(UISpecialFrames, "ProfessionSortLevelRange") -- Esc closes it

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  title:SetPoint("TOPLEFT", 12, -10)
  title:SetText("Use level")

  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 0, 0)
  close:SetScript("OnClick", function() f:Hide() end)

  -- From [ 35 ]   To [ 60 ]
  f.fromBox = makeBox("From", function(v) draftLo = math.min(v, draftHi) end)
  f.fromBox:SetPoint("TOPLEFT", 52, -32)
  f.toBox = makeBox("To", function(v) draftHi = math.max(v, draftLo) end)
  f.toBox:SetPoint("LEFT", f.fromBox, "RIGHT", 40, 0)

  -- Slider track
  local track = CreateFrame("Frame", nil, f)
  track:SetSize(TRACK_W, 8)
  track:SetPoint("TOPLEFT", 27, -66)
  track:EnableMouse(true)
  local bg = track:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0, 0, 0, 0.8)
  local edge = track:CreateTexture(nil, "BORDER")
  edge:SetPoint("TOPLEFT", -1, 1)
  edge:SetPoint("BOTTOMRIGHT", 1, -1)
  edge:SetColorTexture(0.45, 0.45, 0.45, 1)
  edge:SetDrawLayer("BACKGROUND", -1)
  f.fill = track:CreateTexture(nil, "ARTWORK")
  f.fill:SetColorTexture(1, 0.82, 0, 0.75) -- Blizzard gold
  f.track = track
  -- Click on the track: move the nearer handle there and start dragging it.
  track:SetScript("OnMouseDown", function(_, btn)
    if btn ~= "LeftButton" then return end
    local lv = xToLevel(cursorX(track))
    local which = (math.abs(lv - draftLo) <= math.abs(lv - draftHi)) and "low" or "high"
    if lv < draftLo then which = "low" elseif lv > draftHi then which = "high" end
    startDrag(which)
  end)
  track:SetScript("OnMouseUp", stopDrag)

  f.lowThumb = makeThumb("low")
  f.highThumb = makeThumb("high")

  local minLabel = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  minLabel:SetPoint("TOPLEFT", track, "BOTTOMLEFT", 0, -6)
  minLabel:SetText("1")
  f.maxLabel = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.maxLabel:SetPoint("TOPRIGHT", track, "BOTTOMRIGHT", 0, -6)

  -- Clear button
  local any = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  any:SetSize(90, 20)
  any:SetPoint("BOTTOM", 0, 10)
  any:SetText("Any level")
  any:SetScript("OnClick", function()
    draftLo, draftHi = 1, maxLevel()
    layout()
    commit()
  end)
  f.anyButton = any

  -- Releasing the mouse anywhere ends a drag (cursor may leave the thumb).
  f:SetScript("OnMouseUp", stopDrag)
  f:SetScript("OnHide", function() stopDrag() end)
  f:SetScript("OnShow", syncFromDB)
end

-- Beside the recipe list, at the top of the recipe details.
local function anchor()
  local list = ns.TradeSkill.RecipeList()
  panel:ClearAllPoints()
  if list then
    panel:SetPoint("TOPLEFT", list, "TOPRIGHT", 6, 0)
  else
    panel:SetPoint("CENTER")
  end
end

function LR.Open()
  if not panel then createPanel() end
  anchor()
  panel:Show()
  syncFromDB()
end

function LR.Toggle()
  if panel and panel:IsShown() then panel:Hide() else LR.Open() end
end

-- Filters changed elsewhere (Filter reset X, /psort level, window reopened).
function LR.Refresh()
  if panel and panel:IsShown() and not panel.dragging then syncFromDB() end
end

-- The "Use level" line in the Filter menu.
function LR.AddMenuEntry(root)
  local label = "Use level: " .. LR.Text()
  if ns.Filters.LevelActive() then
    label = "Use level: |cff40ff40" .. LR.Text() .. "|r"
  end
  local b = root:CreateButton(label, function() LR.Open() end)
  if b and b.SetTooltip then
    b:SetTooltip(function(tooltip)
      tooltip:SetText("Use level")
      tooltip:AddLine("Pick a From and To level for the crafted item's \"Requires Level\".", 1, 1, 1, true)
    end)
  end
  return b
end

-- Keep the panel in step when filters change from anywhere else.
ns.Events.Listen("VIEW_REFRESHED", "level range", LR.Refresh)
