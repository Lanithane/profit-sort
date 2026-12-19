-- Profit Sort :: Kernel :: copyable text window (errors, perf, diagnostics)
-- Chat truncates long output; this window lets the player Ctrl+A / Ctrl+C it.
local _, ns = ...

local DEFAULT_TITLE = "Profit Sort -- click text, Ctrl+A, Ctrl+C"
local win

local function create()
  win = CreateFrame("Frame", "ProfessionSortProbeWindow", UIParent, "BasicFrameTemplateWithInset")
  win:SetSize(700, 500)
  win:SetPoint("CENTER")
  win:SetMovable(true)
  win:SetClampedToScreen(true)
  win:EnableMouse(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:SetFrameStrata("DIALOG")
  win.title = win:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  win.title:SetPoint("TOP", 0, -5)

  local sf = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 12, -30)
  sf:SetPoint("BOTTOMRIGHT", -32, 12)
  local eb = CreateFrame("EditBox", nil, sf)
  eb:SetMultiLine(true)
  eb:SetAutoFocus(false)
  eb:SetFontObject(ChatFontNormal)
  eb:SetWidth(640)
  eb:SetScript("OnEscapePressed", function() win:Hide() end)
  sf:SetScrollChild(eb)
  win.edit = eb
  if UISpecialFrames then table.insert(UISpecialFrames, "ProfessionSortProbeWindow") end
end

function ns.ShowTextWindow(text, title)
  if not win then create() end
  win.title:SetText(title or DEFAULT_TITLE)
  win.edit:SetText(tostring(text or ""))
  win.edit:HighlightText()
  win.edit:SetFocus()
  win:Show()
end
