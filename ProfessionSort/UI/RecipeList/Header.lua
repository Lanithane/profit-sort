-- Profit Sort :: UI :: clickable column header above the recipe list
-- Click: sort, again: reverse, again: back to default order. Drag: reorder.
-- Right-click: choose columns / hide rows below 0.
local _, ns = ...

local H = {}
ns.Header = H

local C = ns.Columns
local Rows = ns.Rows
local HEADER_H = 16
local headerFrame

-- Header text; adds a source tag when the same kind of column is shown for
-- both Auctionator and TSM (e.g. "Profit A" and "Profit T"). Raw profit and
-- margin say "1x" only next to the Cooking 1.5x columns.
local function baseHeader(col)
  if col.chefHeader and C.ShowChefColumns() then return col.chefHeader end
  return col.header
end
local function headerText(col, cols)
  local h = baseHeader(col)
  if col.source then
    for _, other in ipairs(cols) do
      if other ~= col and other.header == col.header and other.source and other.source ~= col.source then
        return h .. " |cffa0a0a0" .. (col.source == "tsm" and "T" or "A") .. "|r"
      end
    end
  end
  return h
end
H.HeaderText = headerText

local function playClick()
  if PlaySound and SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON then
    pcall(PlaySound, SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  end
end

local function keepOpen() return MenuResponse and MenuResponse.Refresh end

-- Column chooser, also used by the Columns button menu.
function H.AddColumnMenu(root)
  local groups, groupOrder = {}, {}
  for _, col in ipairs(C.All()) do
    local g = col.group or "Other"
    if not groups[g] then groups[g] = {}; groupOrder[#groupOrder + 1] = g end
    table.insert(groups[g], col)
  end
  for gi, g in ipairs(groupOrder) do
    if gi > 1 then root:CreateDivider() end
    root:CreateTitle(g)
    for _, col in ipairs(groups[g]) do
      local cb = root:CreateCheckbox(col.label,
        function() return C.IsShown(col.id) end,
        function() C.Toggle(col.id) return keepOpen() end)
      if not C.IsAvailable(col) and cb and cb.SetEnabled then cb:SetEnabled(false) end
    end
  end
end

-- "Hide rows below 0" checkboxes for every profit/margin column available.
function H.AddNegativeMenu(root)
  local any = false
  for _, col in ipairs(C.All()) do
    if col.canBeNegative and C.IsAvailable(col) then
      any = true
      root:CreateCheckbox(col.label,
        function() return C.IsHidingNegative(col.id) end,
        function()
          C.SetHideNegative(col.id, not C.IsHidingNegative(col.id))
          return keepOpen()
        end)
    end
  end
  return any
end

local function showColumnMenu(owner)
  if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
  local col = owner and owner.sortId and C.Get(owner.sortId)
  MenuUtil.CreateContextMenu(owner, function(_, root)
    ns.Safe("column menu", function()
      if col and col.canBeNegative then
        root:CreateTitle(col.label)
        root:CreateCheckbox("Hide rows below 0",
          function() return C.IsHidingNegative(col.id) end,
          function() C.SetHideNegative(col.id, not C.IsHidingNegative(col.id)) end)
        root:CreateDivider()
      end
      root:CreateTitle("Columns")
      H.AddColumnMenu(root)
    end)
  end)
end

local function setArrow(btn, state)
  local a = btn.Arrow
  if state == nil then a:Hide() return end
  -- The arrow art points down; flip it for ascending.
  if state == "desc" then a:SetTexCoord(0, 0.5625, 0, 1) else a:SetTexCoord(0, 0.5625, 1, 0) end
  a:Show()
end

local function cursorX(frame)
  local x = GetCursorPosition()
  return x / (frame:GetEffectiveScale() or 1)
end

----------------------------------------------------------------------
-- Drag a header to reorder columns
----------------------------------------------------------------------
-- Slot the cursor is over (1 = far left) among the other visible columns,
-- and the x position for the drop marker.
local function dropIndex(h, dragged)
  local x = cursorX(h)
  local slots = {}
  for _, b in ipairs(h.buttons) do
    if b:IsShown() and b.colIndex and b ~= dragged then slots[#slots + 1] = b end
  end
  table.sort(slots, function(a, b) return a.colIndex < b.colIndex end)
  local idx = 1
  for n, b in ipairs(slots) do
    local l, r = b:GetLeft(), b:GetRight()
    if l and r and x > (l + r) / 2 then idx = n + 1 end
  end
  local markerX
  if idx > #slots then
    local last = slots[#slots]
    markerX = last and last:GetRight() and (last:GetRight() + Rows.GAP / 2)
  else
    local l = slots[idx]:GetLeft()
    markerX = l and (l - Rows.GAP / 2)
  end
  return idx, markerX
end

local function endDrag(h, drop)
  local b = h.dragging
  if not b then return end
  h.dragging = nil
  h:SetScript("OnUpdate", nil)
  if h.marker then h.marker:Hide() end
  b:SetAlpha(1)
  b.isDragging, b.pressX = nil, nil
  b:SetScript("OnUpdate", nil)
  if drop then
    local idx = dropIndex(h, b)
    if idx ~= b.colIndex then C.MoveTo(b.sortId, idx) end
  end
end

local function startDrag(b)
  local h = headerFrame
  if not h or b.sortId == "name" then return end
  h.dragging = b
  b:SetAlpha(0.45)
  if not h.marker then
    h.marker = h:CreateTexture(nil, "OVERLAY")
    h.marker:SetColorTexture(1, 0.82, 0, 0.9)
    h.marker:SetWidth(2)
  end
  ns.SafeOnUpdate(h, "column drag", function(self)
    local _, mx = dropIndex(self, b)
    local left = self:GetLeft()
    if mx and left then
      self.marker:ClearAllPoints()
      self.marker:SetPoint("TOP", self, "TOPLEFT", mx - left, 0)
      self.marker:SetPoint("BOTTOM", self, "BOTTOMLEFT", mx - left, 0)
      self.marker:Show()
    else
      self.marker:Hide()
    end
  end, function(self) endDrag(self, false) end)
end

local function makeHeaderButton(parent, justify)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(HEADER_H)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b.Text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  b.Text:SetJustifyH(justify)
  b.Text:SetWordWrap(false)
  b.Text:SetPoint(justify, b, justify, 0, 0)
  b.Arrow = b:CreateTexture(nil, "OVERLAY")
  b.Arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
  b.Arrow:SetSize(9, 8)
  if justify == "RIGHT" then
    b.Arrow:SetPoint("RIGHT", b.Text, "LEFT", -1, 0)
  else
    b.Arrow:SetPoint("LEFT", b.Text, "RIGHT", 2, 0)
  end
  b.Arrow:Hide()
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetTexture("Interface\\Buttons\\UI-Listbox-Highlight2")
  hl:SetBlendMode("ADD")
  hl:SetVertexColor(1, 1, 1, 0.25)
  hl:SetAllPoints()
  b:SetScript("OnClick", ns.Wrap("column header", function(self, button)
    if button == "RightButton" then showColumnMenu(self) end
    -- Left button is handled in OnMouseUp (click vs drag).
  end))
  b:SetScript("OnEnter", ns.Wrap("column header", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(self.tipTitle or "", 1, 1, 1)
    local desc = self.tipDesc
    if type(desc) == "function" then desc = desc() end
    if desc then GameTooltip:AddLine(desc, 1, 0.82, 0, true) end
    if C.SortKey() == self.sortId then
      local dir = ns.db.descending and "highest first" or "lowest first"
      if self.sortId == "name" then dir = ns.db.descending and "Z to A" or "A to Z" end
      GameTooltip:AddLine("Sorted " .. dir, 0.25, 1, 0.25)
    end
    if C.IsHidingNegative(self.sortId) then GameTooltip:AddLine("Hiding rows below 0", 0.25, 1, 0.25) end
    GameTooltip:AddLine(self.sortId == "name" and "Click to sort. Right-click: columns."
      or "Click to sort. Drag to move. Right-click: columns.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end))
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- A press that moves more than a few pixels is a drag (reorder);
  -- otherwise it's a click (sort).
  b:SetScript("OnMouseDown", function(self, button)
    if button ~= "LeftButton" then return end
    self.pressX = cursorX(self)
    ns.SafeOnUpdate(self, "column header", function(me)
      if not me.pressX then me:SetScript("OnUpdate", nil) return end
      if not me.isDragging and math.abs(cursorX(me) - me.pressX) > 6 and me.sortId ~= "name" then
        me.isDragging = true
        GameTooltip:Hide()
        startDrag(me)
      end
    end, function(me) me.pressX, me.isDragging = nil, nil end)
  end)
  b:SetScript("OnMouseUp", ns.Wrap("column header", function(self, button)
    if button ~= "LeftButton" then return end
    self:SetScript("OnUpdate", nil)
    self.pressX = nil
    if self.isDragging then
      self.isDragging = nil
      endDrag(headerFrame, true)
      return
    end
    if self:IsMouseOver() then
      playClick()
      C.CycleSort(self.sortId)
    end
  end))
  return b
end

-- Moves the scroll box down to make room for the header.
local function shiftScrollBox(sb, dy)
  local pts = {}
  for i = 1, sb:GetNumPoints() do pts[i] = { sb:GetPoint(i) } end
  if #pts == 0 then return false end
  sb:ClearAllPoints()
  for _, p in ipairs(pts) do
    local point, rel, rp, x, y = p[1], p[2], p[3], p[4] or 0, p[5] or 0
    if point:find("TOP") then y = y - dy end
    sb:SetPoint(point, rel, rp, x, y)
  end
  return true
end

function H.Create(list)
  if headerFrame then return headerFrame end
  local sb = list.ScrollBox
  local h = CreateFrame("Frame", "ProfessionSortColumnHeader", list)
  h:SetHeight(HEADER_H)
  h:SetPoint("BOTTOMLEFT", sb, "TOPLEFT", 0, 1)
  h:SetPoint("BOTTOMRIGHT", sb, "TOPRIGHT", 0, 1)
  h:SetFrameLevel(sb:GetFrameLevel() + 2)
  h:EnableMouse(true)
  h:SetScript("OnMouseUp", ns.Wrap("column header", function(self, button)
    if button == "RightButton" then showColumnMenu(self) end
  end))
  -- Window closed mid-drag: don't leave a half-transparent button behind.
  h:SetScript("OnHide", function(self) pcall(endDrag, self, false) end)
  local line = h:CreateTexture(nil, "ARTWORK")
  line:SetColorTexture(1, 0.82, 0, 0.25)
  line:SetHeight(1)
  line:SetPoint("BOTTOMLEFT", 4, 0)
  line:SetPoint("BOTTOMRIGHT", -4, 0)

  h.nameButton = makeHeaderButton(h, "LEFT")
  h.nameButton.sortId = "name"
  h.nameButton.tipTitle = "Recipe name"
  h.nameButton.Text:SetText(NAME or "Name")
  h.nameButton:SetPoint("LEFT", h, "LEFT", 8, 0)
  h.nameButton:SetWidth(60)
  h.buttons = {}
  headerFrame = h
  shiftScrollBox(sb, HEADER_H + 2)
  H.Refresh()
  return h
end

local function styleSorted(b, sorted)
  local font = sorted and GameFontHighlightSmall or GameFontNormalSmall
  if b.font ~= font then b.Text:SetFontObject(font) b.font = font end
  setArrow(b, sorted and (ns.db.descending and "desc" or "asc") or nil)
end

-- Re-lays out the header; each button is only touched where something changed.
function H.Refresh()
  local h = headerFrame
  if not (h and ns.db) then return end
  local cols = C.Visible()
  local key = C.SortKey()
  local x = 6 + (Rows.rowInset or 0)
  for i = #cols, 1, -1 do
    local col = cols[i]
    local b = h.buttons[i]
    if not b then
      b = makeHeaderButton(h, "RIGHT")
      h.buttons[i] = b
    end
    b.sortId = col.id
    b.colIndex = i
    b.tipTitle = col.label
    b.tipDesc = col.desc
    local ht = headerText(col, cols)
    if C.IsHidingNegative(col.id) then ht = ht .. " |cff40ff40+|r" end
    if b.lastText ~= ht then
      b.Text:SetText(ht)
      b.lastText = ht
      b.textW = b.Text:GetStringWidth() or 0
    end
    -- Fit the header: text + room for the sort arrow + a little padding.
    col.fitWidth = math.max(col.width, math.ceil(b.textW or 0) + 12)
    local w = Rows.Width(col)
    if b.lastX ~= x or b.lastW ~= w then
      b:ClearAllPoints()
      b:SetPoint("RIGHT", h, "RIGHT", -x, 0)
      b:SetWidth(w)
      b.lastX, b.lastW = x, w
    end
    styleSorted(b, key == col.id)
    b:Show()
    x = x + w + Rows.GAP
  end
  for i = #cols + 1, #h.buttons do h.buttons[i]:Hide() end
  styleSorted(h.nameButton, key == "name")
end

ns.Events.Listen("COLUMNS_CHANGED", "column header", H.Refresh)
