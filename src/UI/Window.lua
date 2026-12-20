-- Profit Sort :: UI :: profession window size, scale and "stay open"
--
-- 1. Resizable: a grip in the bottom-right corner of the profession window
--    and a strip on its right edge. Extra width goes to the recipe list (the
--    details pane slides right), extra height makes the list taller. Saved
--    and shared by all professions. Right-click the grip for default size.
-- 2. Scale: a "Scale" button in the title bar opens a size box (20%-150%).
-- 3. Stay open (opt-in since 2.0.0): Blizzard's panel manager closes the
--    profession window when the auction house or a vendor opens. When on, we
--    take the window out of that manager (Esc still closes it) and park it to
--    the right of the AH/vendor. This writes UIPanelLayout attributes on
--    Blizzard's frame, which is why it is off by default.
--
-- Every part of the setup is a separate step that is retried on the next
-- open if it failed (in 1.1.3 one early error meant no grip and no title-bar
-- button for the rest of the session). The Compact view was removed in 2.0.0
-- (the Scale button replaces it).
--
-- Slash: /psort window (width <n> | height <n> | reset | keepopen | scale | art | info)
local ADDON, ns = ...

local Window = {}
ns.Window = Window

local DOCK_FRAMES = { "AuctionHouseFrame", "AuctionFrame", "MerchantFrame" }
local DEFAULT_LEFT, DEFAULT_TOP = 16, -116
local MAX_EXTRA = 4000      -- no screen-size cap on purpose
local TITLE_H = 21

local pf, page, list, grip, edge, scaleBtn
local managedOff, pendingUnmanage = false, false
local baseW, baseH, baseListW
local applying = false
local rawSetWidth
local done = {} -- setup steps that succeeded

local function db()
  local d = ns.db or {}
  if d.windowExtraW == nil then d.windowExtraW = 0 end
  if d.windowExtraH == nil then d.windowExtraH = 0 end
  return d
end

local function canTouch()
  return pf and not (pf:IsProtected() and InCombatLockdown())
end

local function minimized()
  return ProfessionsUtil and ProfessionsUtil.IsCraftingMinimized
    and ProfessionsUtil.IsCraftingMinimized() or false
end

-- True when the full recipes page (list + details) is what's showing.
local function wideRecipesPage()
  if not page:IsShown() or not list:IsShown() or minimized() then return false end
  if pf.GetTab and pf.recipesTabID then return pf:GetTab() == pf.recipesTabID end
  return true
end

local function sizeKeys()
  return "windowExtraW", "windowExtraH", 0
end

------------------------------------------------------------------------
-- Scale
------------------------------------------------------------------------
function Window.GetScale()
  return ns.ScaleControl.Clamp(ns.db and ns.db.professionScale or 1)
end

local function applyScale()
  if not canTouch() then return end
  local s = Window.GetScale()
  if math.abs((pf:GetScale() or 1) - s) > 0.001 then pf:SetScale(s) end
end

function Window.SetScale(v)
  v = ns.ScaleControl.Clamp(v)
  if ns.db then ns.db.professionScale = v end
  if not pf then return end
  if not canTouch() then
    ns.Print("Can't change the profession window in combat; the new scale applies after combat.")
    return
  end
  applyScale()
  Window.Place()
  Window.Apply()
  -- The side tabs and our shopping list tab are measured in window units.
  if ns.ShoppingList and ns.ShoppingList.PlaceTab then ns.ShoppingList.PlaceTab(false) end
end

------------------------------------------------------------------------
-- Layout
------------------------------------------------------------------------
local function applyImpl()
  if not pf or not baseW or applying or not canTouch() then return end
  local d = db()
  local wide = wideRecipesPage()
  local kw, kh, minH = sizeKeys()
  local ew = wide and math.min(math.max(d[kw], 0), MAX_EXTRA) or 0
  local eh = wide and math.min(math.max(d[kh], minH), MAX_EXTRA) or 0
  local listW = baseListW + ew
  local w = baseW + ew
  applying = true
  rawSetWidth(pf, w)
  pf:SetHeight(baseH + eh)
  list:SetWidth(listW)
  applyScale()
  -- Clamping a window wider than the screen would shove it sideways.
  local s = pf:GetEffectiveScale() / UIParent:GetEffectiveScale()
  pf:SetClampedToScreen(managedOff and w * s <= UIParent:GetWidth()
    and (baseH + eh) * s <= UIParent:GetHeight())
  applying = false
  if grip then grip:SetShown(wide) end
  if edge then edge:SetShown(wide) end
  -- Keep our buttons above the window's border art (see ScaleControl).
  for _, b in ipairs({ scaleBtn, grip, edge }) do
    if b then ns.ScaleControl.RaiseAboveChrome(b, pf) end
  end
  Window.UpdateHeader()
end

-- Apply runs from Blizzard's own SetWidth/Refresh hooks: protect it, and
-- never leave `applying` stuck true.
function Window.Apply(...)
  local ok = ns.Safe("window layout", applyImpl, ...)
  if not ok then applying = false end
end

------------------------------------------------------------------------
-- Header strip: Blizzard's art there has a fixed width and stops partway
-- when the window is widened, so a black panel covers the strip from under
-- the title bar down to the search row. Things that live in the strip
-- (portrait, border, rank bar) are kept above it.
------------------------------------------------------------------------
local header

local function rectsOverlap(f, top, bottom)
  local t, b = f:GetTop(), f:GetBottom()
  return t and b and t > bottom and b < top
end

local function raiseAbove(frame, level, top, bottom)
  if not frame or not frame.GetChildren then return end
  for _, c in ipairs({ frame:GetChildren() }) do
    if c ~= header and c ~= page and c ~= list and c ~= page.SchematicForm and c:IsShown()
        and c:GetFrameStrata() == header:GetFrameStrata() and rectsOverlap(c, top, bottom)
        and c:GetFrameLevel() <= level then
      c:SetFrameLevel(level + 1)
    end
  end
end

local function updateHeaderImpl()
  if not pf then return end
  local show = not db().keepOriginalArt and page:IsShown() and list:IsShown() and not minimized()
  if not show then
    if header then header:Hide() end
    return
  end
  if not header then
    header = CreateFrame("Frame", nil, page)
    local bg = header:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 1)
    header:SetPoint("TOPLEFT", pf, "TOPLEFT", 2, -TITLE_H)
    header:SetPoint("TOPRIGHT", pf, "TOPRIGHT", -2, -TITLE_H)
    header:SetPoint("BOTTOMLEFT", list, "TOPLEFT", -3, 0)
  end
  local level = math.max(page:GetFrameLevel(), page.SchematicForm and page.SchematicForm:GetFrameLevel() or 0) + 1
  header:SetFrameLevel(level)
  header:Show()
  local top, bottom = header:GetTop(), header:GetBottom()
  if top and bottom then
    raiseAbove(pf, level, top, bottom)
    raiseAbove(page, level, top, bottom)
  end
end
function Window.UpdateHeader() ns.Safe("window header", updateHeaderImpl) end

-- /psort window art: list every texture in the header strip, to identify it.
local function scanHeaderArt()
  local out = {}
  local pt, pl = pf:GetTop(), pf:GetLeft()
  local listTop = list:GetTop()
  if not (pt and pl and listTop) then return "Open a profession first." end
  local function walk(frame, path, depth)
    for _, r in ipairs({ frame:GetRegions() }) do
      if r.GetObjectType and r:GetObjectType() == "Texture" and r:IsShown() then
        local t, b, l, rr = r:GetTop(), r:GetBottom(), r:GetLeft(), r:GetRight()
        if t and b and l and rr and t > listTop and b < pt - 5 and rr - l > 40 then
          out[#out + 1] = ("%s [%s] %s  x %d..%d  y %d..%d  layer %s  alpha %.2f"):format(
            path, r.GetDebugName and r:GetDebugName() or "?",
            tostring((r.GetAtlas and r:GetAtlas()) or r:GetTexture()),
            math.floor(l - pl), math.floor(rr - pl), math.floor(pt - t), math.floor(pt - b),
            tostring(r:GetDrawLayer()), r:GetAlpha())
        end
      end
    end
    if depth > 0 then
      for i, c in ipairs({ frame:GetChildren() }) do
        if c ~= header then
          local name = c.GetDebugName and c:GetDebugName() or ""
          walk(c, path .. "." .. (name:match("[^%.]+$") or i), depth - 1)
        end
      end
    end
  end
  walk(pf, "ProfessionsFrame", 4)
  return #out > 0 and table.concat(out, "\n") or "No textures found in the header strip."
end

------------------------------------------------------------------------
-- Resize grip and right edge
------------------------------------------------------------------------
local function cursor()
  local x, y = GetCursorPosition()
  if not x then return nil end
  local s = pf:GetEffectiveScale()
  return x / s, y / s
end

local function endDrag(self)
  ns.SafeOnUpdate(self, "window resize", nil)
  self.start = nil
  if ns.resizing then
    ns.resizing = false
    if ns.ShoppingList and ns.ShoppingList.PlaceTab then ns.ShoppingList.PlaceTab(true) end
    if ns.RequestRefresh then ns.RequestRefresh() end
  end
end

-- Shared by the corner grip (width + height) and the right edge (width only).
local function startDrag(self, button, widthOnly)
  if button ~= "LeftButton" then return end
  local d = db()
  local x, y = cursor()
  if not x then return end
  local kw, kh, minH = sizeKeys()
  self.start = { x = x, y = y, w = d[kw], h = d[kh] }
  ns.resizing = true -- row and tab updates wait until the drag ends
  ns.SafeOnUpdate(self, "window resize", function()
    local cx, cy = cursor()
    if not cx or not self.start then return end
    local nw = math.floor(math.min(MAX_EXTRA, math.max(0, self.start.w + cx - self.start.x)) + 0.5)
    local nh = d[kh]
    if not widthOnly then
      nh = math.floor(math.min(MAX_EXTRA, math.max(minH, self.start.h + self.start.y - cy)) + 0.5)
    end
    if nw == d[kw] and nh == d[kh] then return end -- mouse didn't move far enough
    d[kw], d[kh] = nw, nh
    Window.Apply()
  end, endDrag)
end

local function tip(self, title, text)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:SetText(title)
  GameTooltip:AddLine(text, 1, 1, 1, true)
  GameTooltip:Show()
end
local function hideTip() GameTooltip:Hide() end

local function createGrip()
  local g = CreateFrame("Button", nil, pf)
  g:SetSize(22, 22)
  g:SetPoint("BOTTOMRIGHT", -2, 2)
  g:SetFrameLevel(pf:GetFrameLevel() + 60)
  g:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  g:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  g:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  g:RegisterForClicks("RightButtonUp")
  g:SetScript("OnMouseDown", function(self, button) startDrag(self, button, false) end)
  g:SetScript("OnMouseUp", endDrag)
  g:SetScript("OnHide", endDrag)
  g:SetScript("OnClick", ns.Wrap("window reset", function() Window.Reset() end))
  g:SetScript("OnEnter", function(self)
    tip(self, "Resize", "Drag to resize. Right-click for default size. /psort window width 600 sets the recipe list width directly.")
  end)
  g:SetScript("OnLeave", hideTip)

  -- Right edge: drag sideways to widen. Highlights on hover so it can be found.
  local e = CreateFrame("Button", nil, pf)
  e:SetWidth(8)
  e:SetPoint("TOPRIGHT", pf, "TOPRIGHT", 2, -40)
  e:SetPoint("BOTTOMRIGHT", pf, "BOTTOMRIGHT", 2, 26)
  e:SetFrameLevel(pf:GetFrameLevel() + 60)
  local hl = e:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 0.82, 0, 0.35)
  e:RegisterForClicks("RightButtonUp")
  e:SetScript("OnMouseDown", function(self, button) startDrag(self, button, true) end)
  e:SetScript("OnMouseUp", endDrag)
  e:SetScript("OnHide", endDrag)
  e:SetScript("OnClick", ns.Wrap("window reset", function() Window.Reset() end))
  e:SetScript("OnEnter", function(self)
    tip(self, "Widen", "Drag to make the window (and recipe list) wider. Right-click for default size.")
  end)
  e:SetScript("OnLeave", hideTip)
  grip, edge = g, e
end

function Window.Reset()
  local d = db()
  local kw, kh = sizeKeys()
  d[kw], d[kh] = 0, 0
  Window.Apply()
  if ns.RequestRefresh then ns.RequestRefresh() end
end

------------------------------------------------------------------------
-- Stay open: leave Blizzard's panel manager, dock beside AH / vendor
------------------------------------------------------------------------
local function setAttr(name, value)
  if pf.SetAttributeNoHandler then
    pf:SetAttributeNoHandler(name, value)
  else
    pf:SetAttribute(name, value)
  end
end

local function inSpecialFrames()
  if type(UISpecialFrames) ~= "table" then return end
  for i, name in ipairs(UISpecialFrames) do
    if name == "ProfessionsFrame" then return i end
  end
end

local function dockTarget()
  for _, name in ipairs(DOCK_FRAMES) do
    local f = _G[name]
    if f and f ~= pf and f.IsShown and f:IsShown() then return f end
  end
end

local function defaultOffsets()
  local left, top = DEFAULT_LEFT, DEFAULT_TOP
  if GetUIPanelLayoutAttribute then
    local ok, l = pcall(GetUIPanelLayoutAttribute, "LEFT_OFFSET")
    if ok and type(l) == "number" then left = l end
    local ok2, t = pcall(GetUIPanelLayoutAttribute, "TOP_OFFSET")
    if ok2 and type(t) == "number" then top = t end
  end
  return left, top
end

local function placeImpl()
  if not managedOff or not pf:IsShown() or not canTouch() then return end
  local target = dockTarget()
  pf:ClearAllPoints()
  if target then
    pf:SetPoint("TOPLEFT", target, "TOPRIGHT", 4, 0)
  else
    local left, top = defaultOffsets()
    local s = pf:GetScale()
    pf:SetPoint("TOPLEFT", UIParent, "TOPLEFT", left / s, top / s)
  end
  pf:Raise()
end
function Window.Place() if pf then ns.Safe("window position", placeImpl) end end

local function unmanage()
  if managedOff or not db().keepWindowOpen then return end
  if pf:IsShown() or InCombatLockdown() then
    pendingUnmanage = true -- switch over once it closes, so the manager isn't left confused
    return
  end
  pendingUnmanage = false
  setAttr("UIPanelLayout-defined", true)
  setAttr("UIPanelLayout-area", nil)
  setAttr("UIPanelLayout-pushable", nil)
  if type(UISpecialFrames) == "table" and not inSpecialFrames() then
    tinsert(UISpecialFrames, "ProfessionsFrame") -- Esc closes it
  end
  managedOff = true
end

local function remanage()
  if not managedOff then pendingUnmanage = false return end
  if pf:IsShown() or InCombatLockdown() then
    ns.Print("Keep-open change applies after you close the profession window.")
    pendingUnmanage = true
    return
  end
  setAttr("UIPanelLayout-defined", nil) -- Blizzard re-reads UIPanelWindows next time
  local i = inSpecialFrames()
  if i then tremove(UISpecialFrames, i) end
  managedOff = false
  pendingUnmanage = false
end

local function syncManaged()
  if db().keepWindowOpen then unmanage() else remanage() end
end

local hookedDock = {}
local function hookDockFrames()
  for _, name in ipairs(DOCK_FRAMES) do
    local f = _G[name]
    if f and not hookedDock[name] and f.HookScript then
      hookedDock[name] = true
      f:HookScript("OnShow", function() ns.After(0, "window position", Window.Place) end)
      f:HookScript("OnHide", function() ns.After(0, "window position", Window.Place) end)
    end
  end
end

------------------------------------------------------------------------
-- Title bar: Scale button (left, by the portrait)
------------------------------------------------------------------------
-- Scale sits where the Compact button used to be (title bar, left, by the
-- portrait). The right end of the title bar belongs to TSM's button, which
-- covered anything we put there.
local function placeScaleButton()
  if not scaleBtn then return end
  scaleBtn:ClearAllPoints()
  scaleBtn:SetPoint("TOPLEFT", pf, "TOPLEFT", 66, -2)
end

local function createScaleButton()
  scaleBtn = ns.ScaleControl.Create(pf, Window.GetScale, Window.SetScale, "profession window")
  ns.ScaleControl.RaiseAboveChrome(scaleBtn, pf)
  placeScaleButton()
end

-- On open: 0.8.3 used Blizzard's minimized mode for its compact view; if
-- that is still switched on, go back to the full window.
local function restoreView()
  if minimized() and pf.SetMaximized and canTouch() then
    local mm = pf.MaximizeMinimize
    if mm and mm.Maximize then mm:Maximize() else pf:SetMaximized() end
  end
end

------------------------------------------------------------------------
-- Init (each step retried until it succeeds)
------------------------------------------------------------------------
local function step(name, fn)
  if done[name] then return true end
  if ns.Safe("window setup: " .. name, fn) then done[name] = true return true end
  return false
end

local function findSetWidth(f)
  local mt = getmetatable(f)
  local idx = mt and type(mt.__index) == "table" and mt.__index
  local fn = idx and idx.SetWidth
  if type(fn) ~= "function" then fn = f.SetWidth end
  return fn
end

local function measure()
  rawSetWidth = findSetWidth(pf)
  baseW = pf.currentPageWidth or pf:GetWidth()
  baseH = pf:GetHeight()
  baseListW = list:GetWidth()
  if not baseW or baseW < 50 then baseW = 942 end
  if not baseH or baseH < 50 then baseH = 658 end
  if not baseListW or baseListW < 50 then baseListW = 274 end
end

local function hookBlizzard()
  -- Blizzard sets the frame width per tab / minimized mode; add our extra on top.
  hooksecurefunc(pf, "SetWidth", function(_, w)
    if applying or type(w) ~= "number" then return end
    baseW = w
    Window.Apply()
  end)
  for _, m in ipairs({ "SetMaximized", "SetMinimized" }) do
    if page[m] then
      hooksecurefunc(page, m, function() ns.After(0, "window layout", Window.Apply) end)
    end
  end
  if EventRegistry and EventRegistry.RegisterCallback then
    pcall(EventRegistry.RegisterCallback, EventRegistry, "ProfessionsFrame.TabSet",
      function() Window.Apply() end, Window)
  end
end

local function hookShowHide()
  pf:HookScript("OnShow", ns.Wrap("window open", function()
    Window.TryInit() -- retry any part that failed last time
    Window.Apply()
    Window.Place()
    ns.After(0, "window", function()
      restoreView(); Window.Apply(); Window.Place()
    end)
  end))
  pf:HookScript("OnHide", ns.Wrap("window close", function()
    if pendingUnmanage then ns.After(0, "window", syncManaged) end
  end))
end

function Window.TryInit()
  if not pf then
    local f = _G.ProfessionsFrame
    if not (f and f.CraftingPage and f.CraftingPage.RecipeList) then return end
    pf, page, list = f, f.CraftingPage, f.CraftingPage.RecipeList
  end
  if not step("measure", measure) then return end
  step("hooks", hookBlizzard)
  step("show/hide", hookShowHide)
  step("resize grip", createGrip)
  step("scale button", createScaleButton)
  step("keep open", unmanage)
  hookDockFrames()
  Window.Apply()
end

ns.Events.On("ADDON_LOADED", "window", function(_, name)
  -- Blizzard_Professions is load-on-demand; the AH UI may be too.
  if name == "Blizzard_Professions" then Window.TryInit()
  elseif pf and name ~= ADDON then hookDockFrames() end
end)
ns.Events.On("PLAYER_LOGIN", "window", function() Window.TryInit() end)
ns.Events.On("PLAYER_REGEN_ENABLED", "window", function()
  if not pf then return end
  if pendingUnmanage and not pf:IsShown() then syncManaged() end
  Window.Apply()
end)

-- Keep-open setting (also a checkbox in the shopping list's options menu).
function Window.KeepOpen() return db().keepWindowOpen and true or false end
function Window.SetKeepOpen(on)
  db().keepWindowOpen = on and true or false
  if pf then syncManaged() end
end

------------------------------------------------------------------------
-- Slash: /psort window ... (also /pswindow)
------------------------------------------------------------------------
local function onOff(arg, current)
  if arg == "on" then return true elseif arg == "off" then return false end
  return not current
end

function ns.WindowSlash(msg)
  local cmd, arg = strsplit(" ", strlower(strtrim(msg or "")), 2)
  local d = db()
  if cmd == "reset" then
    Window.Reset()
    ns.Print("Profession window back to default size.")
  elseif cmd == "width" or cmd == "height" then
    local n = tonumber(arg)
    if not n or n ~= n then
      ns.Print("Usage: /psort window width <recipe list width>  or  /psort window height <extra height>")
      return
    end
    if cmd == "width" then
      d.windowExtraW = math.max(0, math.min(MAX_EXTRA, math.floor(n - (baseListW or 274))))
    else
      d.windowExtraH = math.max(0, math.min(MAX_EXTRA, math.floor(n)))
    end
    Window.Apply()
    if ns.RequestRefresh then ns.RequestRefresh() end
    ns.Print(("Recipe list width %d, extra height %d."):format((baseListW or 274) + d.windowExtraW, d.windowExtraH))
  elseif cmd == "scale" then
    if arg == "reset" then Window.SetScale(1) ns.Print("Profession window back to normal size.")
    else ns.Print("Use the Scale button in the profession window's title bar (right-click it for normal size), or /psort window scale reset.") end
  elseif cmd == "art" then
    if arg == "original" then
      d.keepOriginalArt = true
      Window.UpdateHeader()
      ns.Print("Header back to Blizzard's art. /psort window art black for the black strip.")
    elseif arg == "black" then
      d.keepOriginalArt = nil
      Window.UpdateHeader()
      ns.Print("Header strip is plain black.")
    elseif pf then
      ns.ShowTextWindow(scanHeaderArt(), "Profit Sort: header textures")
    else
      ns.Print("Open a profession first.")
    end
  elseif cmd == "keepopen" then
    Window.SetKeepOpen(onOff(arg, d.keepWindowOpen))
    ns.Print("Keep profession window open with AH/vendor: " .. (d.keepWindowOpen and "on" or "off"))
  elseif cmd == "compact" then
    ns.Print("The Compact view was replaced by the Scale button in the profession window's title bar.")
  elseif cmd == "info" then
    ns.Print(("scale %d%%"):format(math.floor(Window.GetScale() * 100 + 0.5)))
    ns.Print(("extra width %d, extra height %d, keep open %s, unmanaged %s, base %s x %s, list %s")
      :format(d.windowExtraW, d.windowExtraH, tostring(d.keepWindowOpen), tostring(managedOff),
        tostring(baseW and math.floor(baseW)), tostring(baseH and math.floor(baseH)),
        tostring(baseListW and math.floor(baseListW))))
    local missing = {}
    for _, n in ipairs({ "measure", "hooks", "show/hide", "resize grip", "scale button" }) do
      if not done[n] then missing[#missing + 1] = n end
    end
    if pf and #missing > 0 then ns.Print("not set up yet: " .. table.concat(missing, ", ") .. " (see /psort errors)") end
  else
    ns.Print("/psort window width <n> | height <n> | reset | keepopen [on|off] | scale reset | art [black|original] | info  (or drag the corner grip / right edge)")
  end
end
