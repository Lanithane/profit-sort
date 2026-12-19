-- Profit Sort :: UI :: values on each recipe row
-- Blizzard fills each row in its Init(node); we draw the visible columns on
-- the right after that, whatever the sort or provider. Per-row state is kept
-- in weak tables here, not as fields on Blizzard's row frames.
local _, ns = ...

local R = {}
ns.Rows = R

local GAP = 4
R.GAP = GAP
R.rowInset = 0 -- gap between a row's right edge and the list's right edge

local cellsOf = setmetatable({}, { __mode = "k" })   -- [row] = { fontstrings }
local labelOf = setmetatable({}, { __mode = "k" })   -- [row] = { x/w Blizzard set, ours }
local hooked = setmetatable({}, { __mode = "k" })    -- [row] = true

local function width(col) return col.fitWidth or col.width end
R.Width = width

local function totalWidth(cols)
  local w = 0
  for _, col in ipairs(cols) do w = w + width(col) + GAP end
  return w
end

-- Keeps the recipe name clear of our columns. Blizzard sets the label's size
-- in its own Init; remember what it set and take our space from that.
local function fitLabel(frame, reserve)
  local label = frame.Label
  if not (label and label.GetNumPoints) then return end
  local info = labelOf[frame]
  local rp, rrel, rrp, rx, ry
  for i = 1, label:GetNumPoints() do
    local p, rel, relP, x, y = label:GetPoint(i)
    if p and p:find("RIGHT") then rp, rrel, rrp, rx, ry = p, rel, relP, x or 0, y or 0 end
  end
  if rp then
    -- Two-sided anchor: move the right edge in (only if it changed).
    if not info or math.abs(rx - (info.setX or math.huge)) > 0.5 then
      info = { x = rx }
      labelOf[frame] = info
    end
    local want = info.x - reserve
    if info.setX ~= want or math.abs(rx - want) > 0.5 then
      info.setX = want
      label:SetPoint(rp, rrel, rrp, want, ry)
    end
    return
  end
  local w = label:GetWidth() or 0
  if not info or math.abs(w - (info.setW or -1)) > 0.5 then
    info = { w = w } -- Blizzard (re)sized it since we last did
    labelOf[frame] = info
  end
  local target = info.w
  local fl, ll = frame:GetLeft(), label:GetLeft()
  if fl and ll and frame:GetWidth() > 0 then
    local room = frame:GetWidth() - (ll - fl) - reserve - 6
    if target <= 0 or room < target then target = room end
  elseif reserve > 0 then
    target = target - reserve
  end
  if target and target > 0 then
    target = math.max(30, target)
    if info.setW ~= target then
      info.setW = target
      label:SetWidth(target)
    end
  end
end

local function cellText(col, recipeID)
  local v = ns.Columns.Value(col, recipeID)
  if col.text then
    local ok, t = ns.SafeQuiet(col.where, col.text, recipeID, v)
    return ok and type(t) == "string" and t or ns.Format.DASH
  end
  return v ~= nil and ("|cffffffff" .. tostring(v) .. "|r") or ns.Format.DASH
end

-- Draws the visible columns on one recipe row (recipeID nil hides them).
function R.Decorate(frame, recipeID, cols)
  cols = cols or ns.Columns.Visible()
  local cells = cellsOf[frame]
  if not recipeID then
    if cells then for _, fs in ipairs(cells) do fs:Hide() end end
    return
  end
  if not cells then
    cells = {}
    cellsOf[frame] = cells
  end
  local x = 6
  for i = #cols, 1, -1 do
    local col = cols[i]
    local fs = cells[i]
    if not fs then
      fs = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      fs:SetJustifyH("RIGHT")
      fs:SetWordWrap(false)
      cells[i] = fs
    end
    -- Only move/resize a cell when its place changed; rows are redrawn
    -- constantly while scrolling and layout calls aren't free.
    local w = width(col)
    if fs.psX ~= x then
      fs:ClearAllPoints()
      fs:SetPoint("RIGHT", frame, "RIGHT", -x, 0)
      fs.psX = x
    end
    if fs.psW ~= w then fs:SetWidth(w) fs.psW = w end
    local text = cellText(col, recipeID)
    if fs.psText ~= text then fs:SetText(text) fs.psText = text end
    fs:Show()
    x = x + w + GAP
  end
  for i = #cols + 1, #cells do cells[i]:Hide() end
  fitLabel(frame, #cols > 0 and (totalWidth(cols) + 2) or 0)

  -- Measure once how far rows sit in from the list's edge, for the header.
  if not R.insetMeasured then
    local sb = ns.TradeSkill.ScrollBox()
    local r1, r2 = frame:GetRight(), sb and sb:GetRight()
    if r1 and r2 then
      R.rowInset = math.max(0, r2 - r1)
      R.insetMeasured = true
      ns.Events.Send("COLUMNS_CHANGED")
    end
  end
end

local visibleCols -- set while RefreshRows runs, so each row doesn't ask again

local function decorateImpl(frame, node)
  if not frame then return end
  local ed = node
  if not (ed and ed.GetData) then ed = frame.GetElementData and frame:GetElementData() end
  local _, ri = ns.TradeSkill.NodeData(ed)
  R.Decorate(frame, ri and ri.recipeID or nil, visibleCols)
end

-- Row errors are logged quietly (one per kind) so scrolling can't flood chat.
local function decorate(frame, node) ns.SafeQuiet("list values", decorateImpl, frame, node) end

local lastFullPass = -1
function R.RefreshRows()
  local sb = ns.TradeSkill.ScrollBox()
  visibleCols = ns.Columns.Visible()
  if sb and sb.ForEachFrame then
    sb:ForEachFrame(function(frame) decorate(frame) end)
  end
  visibleCols = nil
  lastFullPass = GetTime and GetTime() or 0
end

-- Scrolling and resizing fire OnLayout many times a frame: redraw once,
-- next frame, and not at all if a full pass already ran this frame.
R.RequestRowRefresh = ns.Debounce(0, "list values", function()
  if (GetTime and GetTime() or 0) == lastFullPass then return end
  if ns.resizing then return end
  R.RefreshRows()
end)

local mixinInit
local function hookRowInit(frame)
  if hooked[frame] or type(frame.Init) ~= "function" then return end
  hooked[frame] = true
  -- Rows created after our mixin hook already call decorate; don't double up.
  if mixinInit and frame.Init == mixinInit then return end
  hooksecurefunc(frame, "Init", function(self, node) decorate(self, node) end)
end

function R.Hook(sb)
  local owner = {}
  local mixin = rawget(_G, "ProfessionsRecipeListRecipeMixin")
  if mixin and mixin.Init then
    hooksecurefunc(mixin, "Init", function(self, node) decorate(self, node) end)
    mixinInit = mixin.Init
  end
  local function onAcquired(...)
    for i = 1, select("#", ...) do
      local v = select(i, ...)
      if type(v) == "table" and v.GetObjectType and v ~= sb then
        hookRowInit(v)
        return
      end
    end
  end
  if sb.ForEachFrame then sb:ForEachFrame(function(frame) hookRowInit(frame) end) end
  if ScrollUtil and ScrollUtil.AddAcquiredFrameCallback then
    pcall(ScrollUtil.AddAcquiredFrameCallback, sb, onAcquired, owner, true)
  elseif sb.RegisterCallback and ScrollBoxListMixin and ScrollBoxListMixin.Event then
    pcall(sb.RegisterCallback, sb, ScrollBoxListMixin.Event.OnAcquiredFrame, onAcquired, owner)
  end
  if sb.RegisterCallback and BaseScrollBoxEvents and BaseScrollBoxEvents.OnLayout then
    pcall(sb.RegisterCallback, sb, BaseScrollBoxEvents.OnLayout, function() R.RequestRowRefresh() end, owner)
  end
end

-- /psort rows: what the recipe list rows look like right now.
function R.Report()
  local sb = ns.TradeSkill.ScrollBox()
  local out = {}
  local function add(fmt, ...) out[#out + 1] = select("#", ...) > 0 and fmt:format(...) or fmt end
  local vis = {}
  for _, col in ipairs(ns.Columns.Visible()) do vis[#vis + 1] = col.id end
  add("columns=%s sortKey=%s desc=%s detail source=%s rowInset=%s", table.concat(vis, ","), tostring(ns.db.sortKey),
    tostring(ns.db.descending), ns.Pricing.ActiveSourceName(), tostring(R.rowInset))
  local mixin = rawget(_G, "ProfessionsRecipeListRecipeMixin")
  add("ScrollBox=%s ForEachFrame=%s mixinInit=%s", tostring(sb ~= nil), tostring(sb and sb.ForEachFrame ~= nil),
    tostring(mixin and mixin.Init ~= nil))
  add("row errors: see /psort errors (\"list values\")")
  if sb and sb.ForEachFrame then
    local n = 0
    sb:ForEachFrame(function(frame)
      n = n + 1
      if n > 12 then return end
      local ok, ed = pcall(function() return frame.GetElementData and frame:GetElementData() end)
      local d, ri = ns.TradeSkill.NodeData(ok and ed or nil)
      local fs = cellsOf[frame] and cellsOf[frame][1]
      local c = ri and ns.Profit.Compute(ri.recipeID)
      add("[%d] %s hooked=%s fs=%s shown=%s visible=%s text=%q | profit=%s cost=%s w=%s",
        n, ri and tostring(ri.name) or (d and d.categoryInfo and ("<cat " .. tostring(d.categoryInfo.name) .. ">") or "?"),
        tostring(hooked[frame] or false), tostring(fs ~= nil), tostring(fs and fs:IsShown()), tostring(fs and fs:IsVisible()),
        tostring(fs and fs:GetText()), tostring(c and c.profit), tostring(c and c.cost),
        tostring(frame.GetWidth and math.floor(frame:GetWidth())))
    end)
    add("frames seen: %d", n)
  end
  ns.ShowTextWindow(table.concat(out, "\n"), "Profit Sort: recipe rows")
end
