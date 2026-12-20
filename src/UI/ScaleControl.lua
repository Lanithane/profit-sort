-- Profit Sort :: UI :: "Scale" button with a pop-out input box
-- Used in the title bar of the profession window and the shopping list.
-- Clicking the button opens a small box: type a size in percent (20 to 150)
-- and press OK or Enter. Right-click the button for 100%.
-- 2.1.2: was a slider, but scaling the window moved the slider under the
-- mouse while dragging, so it jumped around.
local _, ns = ...

local S = {}
ns.ScaleControl = S

S.MIN, S.MAX, S.DEFAULT = 0.2, 1.5, 1

function S.Clamp(v)
  v = tonumber(v)
  if not v or v ~= v then return S.DEFAULT end
  v = math.floor(v * 100 + 0.5) / 100 -- whole percent
  return math.max(S.MIN, math.min(S.MAX, v))
end

local popup -- one pop-out shared by every Scale button

local function percent(v) return tostring(math.floor((v or 1) * 100 + 0.5)) end

local function apply()
  local f = popup
  if not (f and f.owner) then return end
  local n = tonumber(f.edit:GetText())
  if not n then
    f.edit:SetText(percent(f.owner.getScale()))
    f.edit:HighlightText()
    return
  end
  local v = S.Clamp(n / 100)
  f.owner.setScale(v)
  f.edit:SetText(percent(v))
  f:Hide()
end

local function createPopup()
  local ok, f = pcall(CreateFrame, "Frame", "ProfessionSortScalePopup", UIParent, "BackdropTemplate")
  if not ok then f = CreateFrame("Frame", "ProfessionSortScalePopup", UIParent) end
  f:SetSize(170, 40)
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
  local label = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  label:SetPoint("LEFT", 10, 0)
  label:SetText("Scale")

  local e = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
  e:SetSize(38, 20)
  e:SetPoint("LEFT", label, "RIGHT", 10, 0)
  e:SetAutoFocus(false)
  e:SetMaxLetters(3)
  if e.SetNumeric then e:SetNumeric(true) end
  e:SetJustifyH("RIGHT")
  e:SetScript("OnEnterPressed", ns.Wrap("scale", apply))
  e:SetScript("OnEscapePressed", function() f:Hide() end)
  f.edit = e
  local pct = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pct:SetPoint("LEFT", e, "RIGHT", 3, 0)
  pct:SetText("%")

  local okBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  okBtn:SetSize(40, 20)
  okBtn:SetPoint("RIGHT", -8, 0)
  okBtn:SetText(OKAY or "OK")
  okBtn:SetScript("OnClick", ns.Wrap("scale", apply))
  f.ok = okBtn

  f:Hide()
  if UISpecialFrames then table.insert(UISpecialFrames, "ProfessionSortScalePopup") end
  -- Close when the window it belongs to closes.
  f:SetScript("OnUpdate", function(self)
    if self.owner and not self.owner:IsVisible() then self:Hide() end
  end)
  f:SetScript("OnHide", function(self) self.edit:ClearFocus() end)
  popup = f
end

local function open(btn)
  if not popup then createPopup() end
  if popup:IsShown() and popup.owner == btn then popup:Hide() return end
  popup.owner = btn
  popup:ClearAllPoints()
  popup:SetPoint("TOPLEFT", btn, "BOTTOMLEFT", 0, -4)
  popup.edit:SetText(percent(btn.getScale()))
  popup:Show()
  popup.edit:SetFocus()
  popup.edit:HighlightText()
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
      if popup and popup.owner == self and popup:IsShown() then popup.edit:SetText("100") end
      return
    end
    open(self)
  end))
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Scale")
    GameTooltip:AddLine("Make the " .. (what or "window") .. " smaller or bigger (20% to 150%). Right-click: normal size.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end
