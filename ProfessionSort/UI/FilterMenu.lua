-- Profit Sort :: UI :: Columns button and filter menu entries
-- The Columns button sits left of Blizzard's Filter dropdown (same template).
-- Use level, Rarity, Min sold per day and Hide rows below 0 are added to
-- Blizzard's own Filter menu; until that menu has accepted them this session,
-- they show in the Columns menu instead.
local _, ns = ...

local M = {}
ns.FilterMenu = M

local C, F = ns.Columns, ns.Filters
local button
-- Session flag (never saved): a patch that renames Blizzard's menu tag then
-- only means the items stay in our Columns menu, instead of vanishing.
M.blizzardMenuWorks = false

local function keepOpen() return MenuResponse and MenuResponse.Refresh end

local function qualityLabel(q)
  local fb = ns.GameData.QUALITY_FALLBACK[q] or { "Quality " .. q, "ffffffff" }
  local name = _G["ITEM_QUALITY" .. q .. "_DESC"] or fb[1]
  local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  if c and c.hex then return c.hex .. name .. "|r" end
  return "|c" .. fb[2] .. name .. "|r"
end

----------------------------------------------------------------------
-- "Custom..." min sold per day: a small number box of our own (no
-- StaticPopup: those frames are shared with Blizzard's secure dialogs).
----------------------------------------------------------------------
local askFrame
function M.AskMinSold()
  if not askFrame then
    local f = CreateFrame("Frame", "ProfessionSortMinSoldPrompt", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(300, 110)
    f:SetPoint("CENTER", 0, 120)
    f:SetFrameStrata("DIALOG")
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    if f.TitleText then f.TitleText:SetText("Min sold per day (TSM)") end
    local t = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    t:SetPoint("TOPLEFT", 14, -30)
    t:SetPoint("TOPRIGHT", -14, -30)
    t:SetJustifyH("LEFT")
    t:SetText("Hide recipes that sell fewer than this many per day (TSM region):")
    local eb = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    eb:SetSize(80, 20)
    eb:SetPoint("BOTTOMLEFT", 20, 14)
    eb:SetAutoFocus(true)
    eb:SetMaxLetters(7)
    local function accept()
      F.SetMinSoldPerDay(tonumber(eb:GetText()))
      f:Hide()
    end
    eb:SetScript("OnEnterPressed", ns.Wrap("min sold", accept))
    eb:SetScript("OnEscapePressed", function() f:Hide() end)
    local ok = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    ok:SetSize(70, 22)
    ok:SetPoint("LEFT", eb, "RIGHT", 12, 0)
    ok:SetText(OKAY or "OK")
    ok:SetScript("OnClick", ns.Wrap("min sold", accept))
    local cancel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    cancel:SetSize(70, 22)
    cancel:SetPoint("LEFT", ok, "RIGHT", 6, 0)
    cancel:SetText(CANCEL or "Cancel")
    cancel:SetScript("OnClick", function() f:Hide() end)
    f.edit = eb
    askFrame = f
    if UISpecialFrames then table.insert(UISpecialFrames, "ProfessionSortMinSoldPrompt") end
  end
  askFrame.edit:SetText(tostring(ns.db.minSoldPerDay or ""))
  askFrame:Show()
  askFrame.edit:SetFocus()
  askFrame.edit:HighlightText()
end

-- Use level + Rarity + Min sold + Hide below 0.
function M.AddFilterItems(root)
  root:CreateDivider()
  ns.LevelRange.AddMenuEntry(root)

  local rarLabel = "Rarity"
  if F.RarityActive() then rarLabel = rarLabel .. " |cff40ff40*|r" end
  local rar = root:CreateButton(rarLabel)
  rar:CreateButton(CHECK_ALL or "Check All", function() F.SetAllQualitiesHidden(false) return keepOpen() end)
  rar:CreateButton(UNCHECK_ALL or "Uncheck All", function() F.SetAllQualitiesHidden(true) return keepOpen() end)
  for _, q in ipairs(ns.GameData.Qualities()) do
    rar:CreateCheckbox(qualityLabel(q),
      function() return not ns.db.hiddenQualities[q] end,
      function() F.SetQualityHidden(q, not ns.db.hiddenQualities[q]) end)
  end

  local minLabel = "Min sold per day (TSM): "
  if F.MinSoldActive() then
    minLabel = minLabel .. "|cff40ff40" .. tostring(ns.db.minSoldPerDay) .. "|r"
  else
    minLabel = minLabel .. "off"
  end
  local minBtn = root:CreateButton(minLabel)
  for _, n in ipairs({ 1, 5, 10, 25, 50, 100 }) do
    minBtn:CreateRadio(tostring(n),
      function() return tonumber(ns.db.minSoldPerDay) == n end,
      function() F.SetMinSoldPerDay(n) return keepOpen() end)
  end
  minBtn:CreateButton("Custom...", function() ns.Safe("min sold", M.AskMinSold) end)
  minBtn:CreateButton("Off", function() F.SetMinSoldPerDay(nil) end)
  if not ns.TSM.Has() and minBtn.SetEnabled then minBtn:SetEnabled(false) end
  if minBtn.SetTooltip then
    minBtn:SetTooltip(function(tooltip)
      tooltip:SetText("Min sold per day (TSM)")
      tooltip:AddLine("Hide recipes whose crafted item sells fewer than this many a day in your region (TSM DBRegionSoldPerDay). "
        .. "Items TSM has no sales data for are hidden too.", 1, 1, 1, true)
    end)
  end

  local negLabel = "Hide rows below 0"
  if C.NegativeFilterActive() then negLabel = negLabel .. " |cff40ff40*|r" end
  local neg = root:CreateButton(negLabel)
  if not ns.Header.AddNegativeMenu(neg) and neg.SetEnabled then neg:SetEnabled(false) end
  if neg.SetTooltip then
    neg:SetTooltip(function(tooltip)
      tooltip:SetText("Hide rows below 0")
      tooltip:AddLine("Hide recipes whose value in the chosen column is negative. Recipes with no price stay visible.", 1, 1, 1, true)
    end)
  end
end

-- Columns menu. Sorting itself is done by clicking the column headers.
local function menuGenerator(_, root)
  root:CreateTitle("Show columns")
  ns.Header.AddColumnMenu(root)

  local shown = C.Visible()
  if #shown > 1 then
    root:CreateDivider()
    local arrange = root:CreateButton("Arrange columns")
    for i, col in ipairs(shown) do
      if C.IsShown(col.id) then
        local item = arrange:CreateButton(col.label)
        local left = item:CreateButton("Move left", function() C.Move(col.id, -1) return keepOpen() end)
        if i == 1 and left and left.SetEnabled then left:SetEnabled(false) end
        local right = item:CreateButton("Move right", function() C.Move(col.id, 1) return keepOpen() end)
        if i == #shown and right and right.SetEnabled then right:SetEnabled(false) end
        item:CreateButton("Hide", function() C.Hide(col.id) end)
      end
    end
  end

  root:CreateDivider()
  root:CreateCheckbox("Keep categories when sorting",
    function() return ns.db.keepCategories end,
    function() ns.Settings.Set("keepCategories", not ns.db.keepCategories) end)
  root:CreateButton("Reset columns", function() C.ResetColumns() end)

  if not M.blizzardMenuWorks then M.AddFilterItems(root) end

  root:CreateDivider()
  root:CreateTitle("Detail pane prices")
  root:CreateRadio("Auctionator",
    function() return ns.Pricing.ActiveSource() == "auctionator" end,
    function() ns.Settings.Set("source", "auctionator") end)
  local tsmItem = root:CreateRadio("TradeSkillMaster",
    function() return ns.Pricing.ActiveSource() == "tsm" end,
    function() ns.Settings.Set("source", "tsm") end)
  if not ns.TSM.Has() and tsmItem and tsmItem.SetEnabled then tsmItem:SetEnabled(false) end
end

local function isDefault()
  if not C.IsDefaultSet() then return false end
  return M.blizzardMenuWorks or not F.AnyActive()
end

function M.RefreshButton()
  if not button then return end
  local label = "Columns"
  if F.AnyActive() and not M.blizzardMenuWorks then label = label .. " |cff40ff40*|r" end
  if button.OverrideText then
    pcall(button.OverrideText, button, label)
  else
    button:SetText(label)
  end
  if button.ValidateResetState then pcall(button.ValidateResetState, button) end
end

function M.CreateButton(list)
  local filter = list.FilterDropdown
  local btn
  for _, frameType in ipairs({ "DropdownButton", "Button" }) do
    local ok, b = pcall(CreateFrame, frameType, "ProfessionSortSortButton", list, "WowStyle1FilterDropdownTemplate")
    if ok and b then btn = b break end
  end
  if btn and btn.SetupMenu then
    btn:SetupMenu(function(owner, root) ns.Safe("columns menu", menuGenerator, owner, root) end)
    if btn.SetDefaultCallback then
      btn:SetDefaultCallback(ns.Wrap("reset columns", function()
        if not M.blizzardMenuWorks then F.ClearAll(true) end
        C.ResetColumns()
      end))
    end
    if btn.SetIsDefaultCallback then
      btn:SetIsDefaultCallback(function()
        local ok, v = pcall(isDefault)
        return not ok or v
      end)
    end
  else
    -- Fallback: plain button that opens the same menu.
    btn = CreateFrame("Button", "ProfessionSortSortButton", list, "UIPanelButtonTemplate")
    btn:SetScript("OnClick", ns.Wrap("columns menu", function(self)
      if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(self, function(owner, root) ns.Safe("columns menu", menuGenerator, owner, root) end)
      end
    end))
  end

  local w, h = filter:GetWidth(), filter:GetHeight()
  btn:SetSize(math.max(w, 90), h)
  btn:SetPoint("RIGHT", filter, "LEFT", -4, 0)

  -- Make room: re-anchor the search box to our button instead of Filter.
  local sbx = list.SearchBox
  if sbx then
    local points, moved = {}, false
    for i = 1, sbx:GetNumPoints() do
      local p, rel, rp, x, y = sbx:GetPoint(i)
      if rel == filter then rel = btn; moved = true end
      points[i] = { p, rel, rp, x, y }
    end
    if moved then
      sbx:ClearAllPoints()
      for _, pt in ipairs(points) do sbx:SetPoint(unpack(pt)) end
    else
      sbx:SetWidth(math.max(80, sbx:GetWidth() - btn:GetWidth() - 4))
    end
  end
  button = btn
  M.RefreshButton()
end

-- Adds our items to Blizzard's Filter menu and makes its reset X clear ours.
function M.HookBlizzardFilter(list)
  if Menu and Menu.ModifyMenu then
    pcall(Menu.ModifyMenu, "MENU_PROFESSIONS_FILTER", function(_, root)
      if not M.blizzardMenuWorks then
        M.blizzardMenuWorks = true
        ns.Safe("button", M.RefreshButton)
      end
      -- A failure here must not break Blizzard's own Filter menu.
      ns.Safe("filter menu", M.AddFilterItems, root)
    end)
  end
  local reset = list.FilterDropdown and list.FilterDropdown.ResetButton
  if reset and reset.HookScript then
    reset:HookScript("OnClick", ns.Wrap("filter reset", function()
      if F.AnyActive() then F.ClearAll() end
    end))
  end
end
