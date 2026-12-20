-- Profit Sort :: UI :: "Scale" button with a pop-out slider
-- Used in the title bar of the profession window and the shopping list.
-- Clicking the button opens a slider (20% to 150%, 5% steps, 100% default,
-- no numbers shown); dragging it resizes the window live. Right-click the
-- button for 100%.
local _, ns = ...

local S = {}
ns.ScaleControl = S

S.MIN, S.MAX, S.STEP, S.DEFAULT = 0.2, 1.5, 0.05, 1

function S.Clamp(v)
  v = tonumber(v)
  if not v or v ~= v then return S.DEFAULT end
  v = math.floor(v / S.STEP + 0.5) * S.STEP
  return math.max(S.MIN, math.min(S.MAX, v))
end

local popup -- one slider pop-out shared by every Scale button

local function createPopup()
  local ok, f = pcall(CreateFrame, "Frame", "ProfessionSortScalePopup", UIParent, "BackdropTemplate")
  if not ok then f = CreateFrame("Frame", "ProfessionSortScalePopup", UIParent) end
  f:SetSize(180, 44)
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  if f.SetBackdrop then
    f:SetBackdrop({
      bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      tile = true, tileSize = 16, edgeSize = 16,
      insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    f:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
  end
  local small = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  small:SetPoint("LEFT", 10, 0)
  small:SetText("A")
  local big = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  big:SetPoint("RIGHT", -10, 0)
  big:SetText("A")

  local s = CreateFrame("Slider", nil, f)
  s:SetOrientation("HORIZONTAL")
  s:SetSize(124, 16)
  s:SetPoint("CENTER", 0, 0)
  s:SetMinMaxValues(S.MIN, S.MAX)
  s:SetValueStep(S.STEP)
  if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
  s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  local track = s:CreateTexture(nil, "BACKGROUND")
  track:SetPoint("LEFT", 0, 0)
  track:SetPoint("RIGHT", 0, 0)
  track:SetHeight(6)
  track:SetColorTexture(0, 0, 0, 0.8)
  local edge = s:CreateTexture(nil, "BACKGROUND", nil, -1)
  edge:SetPoint("TOPLEFT", track, "TOPLEFT", -1, 1)
  edge:SetPoint("BOTTOMRIGHT", track, "BOTTOMRIGHT", 1, -1)
  edge:SetColorTexture(0.45, 0.45, 0.45, 1)
  s:SetScript("OnValueChanged", ns.Wrap("scale", function(self, v)
    if f.syncing or not f.owner then return end
    f.owner.setScale(S.Clamp(v))
  end))
  f.slider = s
  f:Hide()
  if UISpecialFrames then table.insert(UISpecialFrames, "ProfessionSortScalePopup") end
  -- Close when the window it belongs to closes.
  f:SetScript("OnUpdate", function(self)
    if self.owner and not self.owner:IsVisible() then self:Hide() end
  end)
  popup = f
end

local function open(btn)
  if not popup then createPopup() end
  if popup:IsShown() and popup.owner == btn then popup:Hide() return end
  popup.owner = btn
  popup:ClearAllPoints()
  popup:SetPoint("TOP", btn, "BOTTOM", 0, -4)
  popup.syncing = true
  popup.slider:SetValue(S.Clamp(btn.getScale()))
  popup.syncing = false
  popup:Show()
end

-- Window templates draw their border and title bar art in child frames with
-- very high frame levels (NineSlice/TitleContainer around 500). A button at
-- "parent level + a bit" sits underneath that art and is invisible: that is
-- what hid the 2.0/2.1 Scale button and, earlier, the Compact button. Put
-- the button above every other child of its window.
function S.RaiseAboveChrome(btn, parent, extra)
  local top = parent:GetFrameLevel()
  for _, c in ipairs({ parent:GetChildren() }) do
    if c ~= btn and c.GetFrameLevel then
      local l = c:GetFrameLevel()
      if l and l > top then top = l end
    end
  end
  local want = math.min(9000, top + 2 + (extra or 0))
  if btn:GetFrameLevel() < want then btn:SetFrameLevel(want) end
end

-- getScale() -> current scale; setScale(v) applies and saves it.
function S.Create(parent, getScale, setScale, what)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(48, 18)
  b:SetNormalFontObject("GameFontNormalSmall")
  b:SetHighlightFontObject("GameFontHighlightSmall")
  b:SetText("Scale")
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b.getScale, b.setScale = getScale, setScale
  b:SetScript("OnClick", ns.Wrap("scale", function(self, button)
    if button == "RightButton" then
      setScale(S.DEFAULT)
      if popup and popup.owner == self and popup:IsShown() then
        popup.syncing = true
        popup.slider:SetValue(S.DEFAULT)
        popup.syncing = false
      end
      return
    end
    open(self)
  end))
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Scale")
    GameTooltip:AddLine("Make the " .. (what or "window") .. " smaller or bigger. Right-click: normal size.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end
