-- Profit Sort :: UI :: shopping list hooks on the profession window
-- The "Add to list" button beside Create All, Alt-click on recipe rows and the
-- side tab; the list itself is Domain/Shopping (ns.Shop.API) and its window
-- UI/Shop/ShopWindow.lua.
local _, ns = ...

local SL = {}
ns.ShoppingList = SL

local tab, addButton
local sideTabs = { list = {}, right = 0 }
local BAG_ICON = "Interface\\Icons\\INV_Misc_Bag_10"

-- Forward declarations (late-defined locals referenced from earlier closures would be nil globals).
local placeTab, placeTabImpl, findSideTabs, rectOf, cloneTabLook, buildTab, buildAddButton
local findCreateButtons, selectedRecipeID, hookRowFrame, hookRows, refreshTab, hookPSL, copyable

----------------------------------------------------------------------
-- Bridge helpers
----------------------------------------------------------------------
local function psl()
  return ns.Shop and ns.Shop.API
end

local function currentProfession()
  return ns.TradeSkill.OpenProfessionName()
end

function SL.Add(recipeID, qty, name)
  if not recipeID then return end
  local p = psl()
  if not (p and p.Add) then return end
  if not name then
    local ri = ns.TradeSkill.RecipeInfo(recipeID)
    name = ri and ri.name or nil
  end
  p.Add(recipeID, qty or 1, name, currentProfession())
end

function SL.Toggle()
  local p = psl()
  if p and p.Toggle then p.Toggle() end
  if refreshTab then refreshTab() end
end

function SL.Show()
  local p = psl()
  if p and p.Show then p.Show() end
  if refreshTab then refreshTab() end
end

function SL.Hide()
  local p = psl()
  if p and p.Hide then p.Hide() end
  if refreshTab then refreshTab() end
end

-- Stubs kept for callers of the old embedded panel.
function SL.Refresh() if refreshTab then refreshTab() end end
function SL.SetQty(recipeID, qty)
  local p = psl()
  if p and p.SetQty then p.SetQty(recipeID, qty) end
end
function SL.Clear()
  local p = psl()
  if p and p.Clear then p.Clear() end
end

----------------------------------------------------------------------
-- Side tab column: the profession window has a column of profession tabs
-- (one per profession, plus "?") on its right edge. We find those tabs at
-- runtime and add our tab to the bottom of the profession stack in the same style.
----------------------------------------------------------------------
function rectOf(f, scale)
  local ok, l, b, w, h = pcall(f.GetRect, f)
  if not ok or not l then return end
  local s = f:GetEffectiveScale() / scale
  return l * s, b * s, w * s, h * s
end

-- Collect visible, tab-sized frames that sit in the strip just right of the frame.
-- strip = every frame seen there (any size), for /psort tabs.
function findSideTabs(strip)
  local pf = ProfessionsFrame
  local scale = pf:GetEffectiveScale()
  local pl, pb, pw, ph = rectOf(pf, scale)
  if not pl then return {} end
  local pr, pt = pl + pw, pb + ph
  local found, seen = {}, {}
  local skip = {}
  for _, f in ipairs({ tab or false, pf.CloseButton or false }) do skip[f] = true end
  local consider
  local function considerSafe(f, depth)
    if seen[f] or skip[f] then return end
    seen[f] = true
    pcall(consider, f, depth)
  end
  consider = function(f, depth)
    if f.IsForbidden and f:IsForbidden() then return end
    if not (f.IsVisible and f:IsVisible()) then return end
    local l, b, w, h = rectOf(f, scale)
    if not l then return end
    local inStrip = not (l + w < pr - 2 or l > pr + 140 or b > pt + 20 or b + h < pb - 20)
    if inStrip and l >= pr - 6 then
      if strip then strip[#strip + 1] = { frame = f, l = l - pr, top = b + h - pt, w = w, h = h, depth = depth } end
      -- A tab: roughly square, tab sized, below the title bar, takes clicks.
      local mouse = (f.IsMouseEnabled and f:IsMouseEnabled()) or (f.IsObjectType and f:IsObjectType("Button"))
      if mouse and w >= 20 and w <= 110 and h >= 20 and h <= 110 and math.abs(w - h) <= 24 and b + h < pt - 10 then
        found[#found + 1] = { frame = f, l = l, b = b, w = w, h = h, top = b + h }
      end
    end
    if depth < 6 and f.GetChildren and (inStrip or depth == 1) then
      for _, c in ipairs({ f:GetChildren() }) do considerSafe(c, depth + 1) end
    end
  end
  for _, c in ipairs({ pf:GetChildren() }) do considerSafe(c, 1) end
  for _, c in ipairs({ UIParent:GetChildren() }) do
    if c ~= pf then considerSafe(c, 1) end
  end
  -- Drop frames nested inside another found tab (icon, border, glow).
  local tabs = {}
  for _, a in ipairs(found) do
    local inner = false
    for _, b in ipairs(found) do
      if a ~= b and a.l >= b.l - 1 and a.l + a.w <= b.l + b.w + 1 and a.b >= b.b - 1 and a.top <= b.top + 1
        and (a.w * a.h < b.w * b.h) then inner = true break end
    end
    if not inner then tabs[#tabs + 1] = a end
  end
  table.sort(tabs, function(a, b) return a.top > b.top end)
  return tabs, pr, pt
end


-- Copy the look of a real profession tab onto ours: every texture layer of the
-- reference tab (frame, bevel, mask, highlight) is recreated on our tab, except
-- the icon, which is the one texture that differs between two tabs. The layer
-- shown on only one of the two (the "selected" glow) becomes our selected state.
local function textureKey(t)
  local a = t.GetAtlas and t:GetAtlas()
  if a and a ~= "" then return "atlas:" .. a end
  local f = t.GetTexture and t:GetTexture()
  return f and ("file:" .. tostring(f)) or nil
end

local function regionsOf(frame)
  local out = {}
  local function add(owner)
    for _, r in ipairs({ owner:GetRegions() }) do
      if r.IsObjectType and (r:IsObjectType("Texture") or r:IsObjectType("MaskTexture")) then
        out[#out + 1] = { region = r, owner = owner }
      end
    end
  end
  add(frame)
  for _, c in ipairs({ frame:GetChildren() }) do add(c) end
  return out
end

function cloneTabLook(ref, other)
  local refRegs, otherShown, otherKeys = regionsOf(ref), {}, {}
  for _, e in ipairs(regionsOf(other)) do
    local k = textureKey(e.region)
    if k then
      otherKeys[k] = true
      if e.region:IsShown() then otherShown[k] = true end
    end
  end
  local map, made, iconSrc = {}, {}, nil
  local function copyTex(src, dst, keepFile)
    if not keepFile then
      local a = src.GetAtlas and src:GetAtlas()
      if a and a ~= "" then dst:SetAtlas(a) else dst:SetTexture(src:GetTexture()) end
    end
    if src.GetTexCoord and dst.SetTexCoord then dst:SetTexCoord(src:GetTexCoord()) end
    if src.GetBlendMode and dst.SetBlendMode then dst:SetBlendMode(src:GetBlendMode()) end
    if src.GetVertexColor and dst.SetVertexColor then dst:SetVertexColor(src:GetVertexColor()) end
    if src.GetDesaturated and dst.SetDesaturated then dst:SetDesaturated(src:GetDesaturated()) end
    dst:SetSize(src:GetSize())
  end
  -- Masks first, so textures can use them.
  for pass = 1, 2 do
    for _, e in ipairs(refRegs) do
      local src = e.region
      local isMask = src:IsObjectType("MaskTexture")
      if (pass == 1) == isMask then
        local k = textureKey(src)
        local layer, sub = src:GetDrawLayer()
        local dst
        if isMask then
          dst = tab:CreateMaskTexture()
          copyTex(src, dst)
        elseif k and not otherKeys[k] and not iconSrc then
          iconSrc = src
          dst = tab:CreateTexture(nil, layer, nil, sub)
          dst:SetTexture(BAG_ICON)
          copyTex(src, dst, true)
          tab.icon = dst
        else
          dst = tab:CreateTexture(nil, layer, nil, sub)
          copyTex(src, dst)
          local shownRef, shownOther = src:IsShown(), k and otherShown[k]
          if shownRef ~= (shownOther and true or false) then
            tab.selTex = dst -- shown on only one tab: the selected state
            dst:Hide()
          elseif not shownRef then
            dst:Hide()
          end
        end
        map[src] = dst
        made[#made + 1] = { src = src, dst = dst, owner = e.owner }
      end
    end
  end
  -- Anchors: relative to the tab (or its child) become relative to our tab;
  -- relative to another layer become relative to its copy.
  for _, m in ipairs(made) do
    m.dst:ClearAllPoints()
    local n = m.src:GetNumPoints()
    if n == 0 then m.dst:SetAllPoints(tab) end
    for i = 1, n do
      local pt, rel, relPt, x, y = m.src:GetPoint(i)
      local target = map[rel] or tab
      m.dst:SetPoint(pt, target, relPt, x, y)
    end
    if not m.src:IsObjectType("MaskTexture") and m.src.GetNumMaskTextures then
      for i = 1, m.src:GetNumMaskTextures() do
        local mk = map[m.src:GetMaskTexture(i)]
        if mk then m.dst:AddMaskTexture(mk) end
      end
    end
  end
  if not iconSrc then return false end
  for _, t in ipairs(tab.defaultArt) do t:Hide() end
  if not tab.selTex then
    tab.selTex = tab.defaultArt[3]
  end
  local hl = tab:GetHighlightTexture()
  if hl and ref.GetHighlightTexture and ref:GetHighlightTexture() then hl:SetAlpha(0) end
  tab:SetChecked(tab.checked)
  return true
end

-- Texture regions of a frame and its direct children, with their owner.
local function texturesOf(frame)
  local out = {}
  local function add(owner)
    for _, r in ipairs({ owner:GetRegions() }) do
      if r.IsObjectType and r:IsObjectType("Texture") then out[#out + 1] = { region = r, owner = owner } end
    end
  end
  add(frame)
  for _, c in ipairs({ frame:GetChildren() }) do add(c) end
  return out
end

-- Rect of a region relative to the tab's top-left, in our tab's units.
local function relRect(r, owner, ref)
  local ok, l, b, w, h = pcall(r.GetRect, r)
  local ok2, rl, rb, rw, rh = pcall(ref.GetRect, ref)
  if not (ok and ok2 and l and rl) then return end
  local os, rs, ts = owner:GetEffectiveScale(), ref:GetEffectiveScale(), tab:GetEffectiveScale()
  local x = (l * os - rl * rs) / ts
  local y = ((b + h) * os - (rb + rh) * rs) / ts
  return x, y, w * os / ts, h * os / ts
end

-- Only real art files and atlases are copied: GetTexture on a color fill or
-- a generated texture gives back something SetTexture can't draw properly.
function copyable(r)
  local a = r.GetAtlas and r:GetAtlas()
  if a and a ~= "" then return true end
  local f = r.GetTexture and r:GetTexture()
  if type(f) == "number" then return f > 0 end
  return type(f) == "string" and f:lower():find("^interface[\\/]") ~= nil
end

-- 0.9.3: frame art = textures shown on both profession tabs with the same
-- file/atlas; the icon = the biggest shown texture that differs between them.
function SL.CopyTabArt(ref, other)
  local otherShown = {}
  for _, e in ipairs(texturesOf(other)) do
    local k = textureKey(e.region)
    if k and e.region:IsShown() then otherShown[k] = true end
  end
  local shared, iconE, iconArea = {}, nil, 0
  for _, e in ipairs(texturesOf(ref)) do
    local r = e.region
    local k = textureKey(r)
    if k and r:IsShown() and (r:GetAlpha() or 1) > 0 then
      local _, _, w, h = relRect(r, e.owner, ref)
      if w and w > 2 and h > 2 then
        if otherShown[k] then
          shared[#shared + 1] = e
        else
          -- Skip glows (ADD blend, e.g. the selected tab's highlight); an icon
          -- is a plain file texture, so atlases count for less.
          local blend = r.GetBlendMode and r:GetBlendMode()
          local score = w * h * (k:sub(1, 5) == "file:" and 1 or 0.25)
          if blend ~= "ADD" and score > iconArea then iconE, iconArea = e, score end
        end
      end
    end
  end
  if not iconE or #shared == 0 then return false end
  local function place(dst, e)
    local x, y, w, h = relRect(e.region, e.owner, ref)
    dst:ClearAllPoints()
    dst:SetPoint("TOPLEFT", tab, "TOPLEFT", x, y)
    dst:SetSize(w, h)
  end
  for _, e in ipairs(shared) do
    local src = e.region
    if not copyable(src) then
      -- 1.1.1: skip it (a color fill read back through GetTexture copies as a
      -- solid white square over the icon).
    else
    local layer, sub = src:GetDrawLayer()
    local dst = tab:CreateTexture(nil, layer, nil, sub)
    local a = src.GetAtlas and src:GetAtlas()
    if a and a ~= "" then dst:SetAtlas(a) else dst:SetTexture(src:GetTexture()) end
    if src.GetTexCoord then dst:SetTexCoord(src:GetTexCoord()) end
    if src.GetBlendMode then dst:SetBlendMode(src:GetBlendMode()) end
    if src.GetVertexColor then dst:SetVertexColor(src:GetVertexColor()) end
    place(dst, e)
    end
  end
  tab.bg:Hide()
  local layer, sub = iconE.region:GetDrawLayer()
  -- 1.1.1: one sublevel above the profession icon's, so copied art on the same
  -- layer can't cover our icon; and our own crop, not the profession icon's
  -- texture coordinates (those belong to a different texture file).
  tab.icon:SetDrawLayer(layer, math.min(7, (sub or 0) + 1))
  place(tab.icon, iconE)
  tab.icon:SetTexture(BAG_ICON)
  tab.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  tab.icon:SetVertexColor(1, 1, 1, 1)
  tab.icon:Show()
  tab.selTex:ClearAllPoints()
  tab.selTex:SetAllPoints(tab.icon)
  local hl = tab:GetHighlightTexture()
  if hl then hl:ClearAllPoints() hl:SetAllPoints(tab.icon) end
  return true
end

-- For /psort tabs: what the first profession tab is drawn with.
function SL.DescribeTab(f)
  local out = {}
  for _, e in ipairs(texturesOf(f)) do
    local r = e.region
    local x, y, w, h = relRect(r, e.owner, f)
    local layer = r:GetDrawLayer()
    out[#out + 1] = ("    %s %s shown=%s %s at %.0f,%.0f %.0fx%.0f"):format(layer or "?", tostring(textureKey(r)),
      tostring(r:IsShown()), e.owner == f and "self" or "child", x or 0, y or 0, w or 0, h or 0)
  end
  return out
end

-- reuse = true (window resized): the side tabs didn't move relative to the
-- window, so skip searching UIParent for them again.
function placeTab(reuse)
  if ns.resizing then return end -- Window.lua places once when the drag ends
  ns.Safe("shopping list button", SL.PlaceAddButton)
  ns.Safe("shopping list tab", placeTabImpl, reuse)
end
local lastFound
placeTabImpl = function(reuse)
  if not tab then return end
  local pf = ns.TradeSkill.Frame()
  if not pf then return end
  local found, pr, pt
  if reuse and lastFound then
    found, pr, pt = lastFound[1], lastFound[2], lastFound[3]
  else
    found, pr, pt = findSideTabs()
    lastFound = { found, pr, pt }
  end
  sideTabs.list = found or {}
  tab:ClearAllPoints()
  if not found or #found == 0 then
    -- No side tabs: a plain tab on the right edge.
    sideTabs.right = 34
    tab:SetSize(32, 32)
    tab:SetPoint("TOPLEFT", pf, "TOPRIGHT", 2, -60)
    return
  end
  -- The profession stack is the run of tabs from the top with regular spacing;
  -- anything after a big gap (the "?" button) is left alone.
  local last, step = found[1], nil
  for i = 2, #found do
    local gap = found[i - 1].top - found[i].top
    if step == nil then step = gap end
    if gap > step * 1.6 then break end
    last = found[i]
  end
  step = step or (last.h + 12)
  local rightmost = 0
  for _, t in ipairs(found) do rightmost = math.max(rightmost, t.l + t.w) end
  sideTabs.right = rightmost - pr
  tab:SetSize(last.w, last.h)
  -- 0.9.3: the measured size is the whole tab, frame included. Copy the
  -- frame art the profession tabs share (by position, not anchors), and put
  -- our bag icon where their icon sits. Fallback: a plain inset icon.
  if not tab.styled then
    tab.styled = true
    local ok, res = false, nil
    if #found >= 2 then ok, res = ns.Safe("shopping list tab art", SL.CopyTabArt, found[1].frame, found[2].frame) end
    if not (ok and res) then
      tab.bg:Hide()
      local inset = math.floor(last.w * 0.08 + 0.5)
      tab.icon:ClearAllPoints()
      tab.icon:SetPoint("TOPLEFT", inset, -inset)
      tab.icon:SetPoint("BOTTOMRIGHT", -inset, inset)
      tab.selTex:ClearAllPoints()
      tab.selTex:SetAllPoints(tab.icon)
    end
  end
  -- 2.1.2: anchor straight to the last profession tab (one step below it),
  -- with its size, so ours lines up at any window scale. The profession tabs
  -- may not scale with the window, so convert between the two scales.
  local lf = last.frame
  local ps = pf:GetEffectiveScale() / tab:GetEffectiveScale()
  local ls = lf:GetEffectiveScale() / tab:GetEffectiveScale()
  local w, h = lf:GetWidth(), lf:GetHeight()
  if w and h and w > 0 and h > 0 then tab:SetSize(w * ls, h * ls) end
  local ok = pcall(tab.SetPoint, tab, "TOPLEFT", lf, "TOPLEFT", 0, -step * ps)
  if not ok then
    tab:ClearAllPoints()
    tab:SetPoint("TOPLEFT", pf, "TOPRIGHT", (last.l - pr) * ps, (last.top - step - pt) * ps)
  end
end
SL.PlaceTab = placeTab

function buildTab()
  local pf = ns.TradeSkill.Frame()
  tab = CreateFrame("Button", "ProfessionSortShoppingListTab", pf)
  tab:SetSize(32, 32)
  tab:SetFrameLevel(pf:GetFrameLevel() + 6)
  -- Same frame art as the classic profession/skill-line side tabs.
  local bg = tab:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\SpellBook\\SpellBook-SkillLineTab")
  bg:SetPoint("TOPLEFT", tab, "TOPLEFT", -3, 11)
  bg:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", 29, -21)
  tab.bg = bg
  -- Plain artwork icon (not the button's normal texture, which the client
  -- darkens/swaps on state changes).
  local icon = tab:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints()
  icon:SetTexture(BAG_ICON)
  tab.icon = icon
  tab:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  local sel = tab:CreateTexture(nil, "OVERLAY")
  sel:SetAllPoints()
  sel:SetTexture("Interface\\Buttons\\CheckButtonHilight")
  sel:SetBlendMode("ADD")
  sel:Hide()
  tab.selTex = sel
  tab.defaultArt = { bg, icon, sel }
  tab.SetChecked = function(self, on)
    self.checked = on and true or false
    if self.selTex then self.selTex:SetShown(self.checked) end
  end
  tab:SetScript("OnClick", function() ns.Safe("shopping list", SL.Toggle) end)
  tab:SetScript("OnShow", ns.Wrap("shopping list tab", function() refreshTab() end))
  -- (No polling: the checked state follows API.Show/Hide/Toggle, hooked in hookPSL.)
  tab:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Shopping List", 1, 1, 1)
    local p = psl()
    if p and p.GetItems then
      local items = p.GetItems()
      local n = type(items) == "table" and #items or 0
      GameTooltip:AddLine(n == 0 and "Nothing queued" or (n .. " recipe" .. (n == 1 and "" or "s") .. " queued"), 1, 0.82, 0)
    end
    GameTooltip:Show()
  end)
  tab:SetScript("OnLeave", function() GameTooltip:Hide() end)
  placeTab()
end

function selectedRecipeID()
  local ri = ns.TradeSkill.SelectedRecipe()
  if ri then return ri.recipeID, ri.name end
end

local function plain(t) return t and (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- Blizzard's Create / Create All controls: the known keys first; only if
-- neither exists, search the crafting page by label (skipping the recipe
-- list, which has hundreds of rows).
function findCreateButtons()
  local cp = ns.TradeSkill.CraftingPage()
  local hits = {}
  local all, one = ns.TradeSkill.CreateButtons()
  for _, f in ipairs({ all or false, one or false }) do
    if f and f.IsShown and f:IsShown() then hits[#hits + 1] = f end
  end
  if #hits > 0 then return hits end
  local skip = ns.TradeSkill.RecipeList()
  local want = {
    [plain(CREATE_PROFESSION or "Create")] = true, ["Create"] = true,
    [plain(CREATE_ALL or "Create All")] = true, ["Create All"] = true,
  }
  local function scan(f, depth)
    if f == addButton or f == skip then return end
    if f.IsObjectType and f:IsObjectType("Button") and f.GetText then
      local ok, t = pcall(f.GetText, f)
      if ok and type(t) == "string" and want[strtrim(plain(t))] and f:IsShown() then hits[#hits + 1] = f end
    end
    if depth < 5 and f.GetChildren then
      for _, c in ipairs({ f:GetChildren() }) do scan(c, depth + 1) end
    end
  end
  if cp then scan(cp, 1) end
  local box = cp and cp.CreateMultipleInputBox
  if box and box.IsShown and box:IsShown() then hits[#hits + 1] = box end
  return hits
end

-- Sit just above the leftmost Create control (Create All); there's no room to its left.
function SL.PlaceAddButton()
  if not addButton then return end
  local best, bestL
  for _, f in ipairs(findCreateButtons()) do
    local l = f:GetLeft()
    if l and (not bestL or l < bestL) then best, bestL = f, l end
  end
  if best then
    if addButton.anchor ~= best then
      addButton:ClearAllPoints()
      addButton:SetPoint("BOTTOMLEFT", best, "TOPLEFT", 0, 6)
      addButton.anchor = best
    end
    local w, h = best:GetSize()
    if w and w > 60 then addButton:SetSize(w, h and h > 16 and h or 22) end
    addButton:Show()
  else
    addButton:Hide() -- no Create button showing
  end
end

-- Adds the recipe selected in the profession window (count from the craft count box).
function SL.AddSelected()
  local id, name = selectedRecipeID()
  if not id then ns.Print("select a recipe first.") return end
  local n = 1
  local cp = ns.TradeSkill.CraftingPage()
  local box = cp and cp.CreateMultipleInputBox
  if box and box.GetValue then
    local ok, v = pcall(box.GetValue, box)
    if ok and tonumber(v) and tonumber(v) > 1 then n = tonumber(v) end
  end
  SL.Add(id, n, name)
end

function buildAddButton()
  local cp = ns.TradeSkill.CraftingPage()
  if not cp then return end
  addButton = CreateFrame("Button", "ProfessionSortAddToListButton", cp, "UIPanelButtonTemplate")
  addButton:SetText("Add to list")
  addButton:SetSize(100, 22)
  addButton:Hide() -- placed next to Create by SL.PlaceAddButton()
  addButton:SetScript("OnClick", function() ns.Safe("shopping list add", SL.AddSelected) end)
  addButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Add to shopping list", 1, 1, 1)
    GameTooltip:AddLine("Adds this recipe (using the craft count box) to the shopping list. Tip: Alt-click recipes in the list too.", nil, nil, nil, true)
    GameTooltip:Show()
  end)
  addButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- Alt-click a recipe row to add one craft. Which rows are hooked is kept
-- here (weak keys), not as a field on Blizzard's frames.
local hookedRows = setmetatable({}, { __mode = "k" })
function hookRowFrame(frame)
  if not frame or hookedRows[frame] or not frame.HookScript then return end
  hookedRows[frame] = true
  frame:HookScript("OnMouseDown", function(self, button)
    if button ~= "LeftButton" or not IsAltKeyDown() then return end
    ns.Safe("shopping list add", function()
      local ok, ed = pcall(self.GetElementData, self)
      local d = ok and ed and ed.GetData and ed:GetData()
      local ri = d and d.recipeInfo
      if ri and ri.recipeID then SL.Add(ri.recipeID, 1, ri.name) end
    end)
  end)
end

function hookRows()
  if ProfessionsRecipeListRecipeMixin and ProfessionsRecipeListRecipeMixin.Init then
    hooksecurefunc(ProfessionsRecipeListRecipeMixin, "Init", function(self) hookRowFrame(self) end)
  end
  local sb = ns.TradeSkill.ScrollBox()
  if sb and sb.ForEachFrame then sb:ForEachFrame(hookRowFrame) end
  if sb and ScrollUtil and ScrollUtil.AddAcquiredFrameCallback then
    pcall(ScrollUtil.AddAcquiredFrameCallback, sb, function(...)
      for i = 1, select("#", ...) do
        local v = select(i, ...)
        if type(v) == "table" and v.GetObjectType and v ~= sb then hookRowFrame(v) return end
      end
    end, SL, true)
  end
end

----------------------------------------------------------------------
-- Tab checked state follows the shopping list window
----------------------------------------------------------------------
function refreshTab()
  if not tab then return end
  local p = psl()
  local on = false
  if p and p.IsShown then on = p.IsShown() and true or false end
  if tab.checked ~= on then tab:SetChecked(on) end
end

-- The window's own X (and Esc) hide it without going through the API, so
-- follow the window itself (2.1.0 left the tab highlighted after closing).
ns.Events.Listen("SHOP_WINDOW_TOGGLED", "shopping list tab", function() refreshTab() end)

local hooked = false
function hookPSL()
  if hooked then return end
  local p = psl()
  if type(p) ~= "table" then return end
  hooked = true
  for _, fn in ipairs({ "Show", "Hide", "Toggle" }) do
    if type(p[fn]) == "function" then hooksecurefunc(p, fn, function() refreshTab() end) end
  end
end

-- Diagnostics: /psort tabs
function SL.DiagTabs()
  if not ns.TradeSkill.IsOpen() then
    ns.Print("open a profession window first.")
    return
  end
  placeTab()
  local strip = {}
  findSideTabs(strip)
  local out = { ("tabs used: %d, column width %.0f"):format(#sideTabs.list, sideTabs.right) }
  local function nm(f) return tostring(f:GetName() or (f.GetDebugName and f:GetDebugName()) or "?") end
  for i, t in ipairs(sideTabs.list) do
    out[#out + 1] = ("tab %d. %s %.0fx%.0f top %.0f"):format(i, nm(t.frame), t.w, t.h, t.top)
    if i == 1 then
      local ok, lines = pcall(SL.DescribeTab, t.frame)
      if ok then for _, l in ipairs(lines) do out[#out + 1] = l end end
    end
  end
  out[#out + 1] = "frames right of the window (x from edge, top from window top):"
  for _, t in ipairs(strip) do
    out[#out + 1] = ("  d%d %s [%s] x%.0f top%.0f %.0fx%.0f mouse=%s"):format(t.depth, nm(t.frame),
      t.frame.GetObjectType and t.frame:GetObjectType() or "?", t.l, t.top, t.w, t.h,
      tostring(t.frame.IsMouseEnabled and t.frame:IsMouseEnabled()))
  end
  if ns.ShowTextWindow then ns.ShowTextWindow(table.concat(out, "\n"), "Shopping list: side tabs")
  else for _, l in ipairs(out) do print(l) end end
end

----------------------------------------------------------------------
-- Init / events
----------------------------------------------------------------------
local ready = {}
local function step(name, fn)
  if ready[name] then return end
  if ns.Safe("shopping list " .. name, fn) then ready[name] = true end
end

-- Each part is set up on its own, so one failing part doesn't take the
-- others down, and a part that failed is tried again on the next open.
function SL.TryInit()
  local pf = ns.TradeSkill.Frame()
  if not pf then return end
  step("hooks", hookPSL)
  step("tab", buildTab)
  step("button", buildAddButton)
  step("rows", hookRows)
  step("window hooks", function()
    pf:HookScript("OnShow", ns.Wrap("shopping list", function()
      SL.TryInit()
      hookPSL()
      placeTab()
      refreshTab()
      ns.After(0.1, "shopping list tab", placeTab) -- side tabs can be laid out a moment later
    end))
    local form = ns.TradeSkill.SchematicForm()
    if form and form.Init then
      -- Init fires on every recipe click: place the button once per frame.
      local queuePlace = ns.Debounce(0, "shopping list button", SL.PlaceAddButton)
      hooksecurefunc(form, "Init", function() queuePlace() end)
    end
    local queueTab = ns.Debounce(0, "shopping list tab", function() placeTab(true) end)
    pf:HookScript("OnSizeChanged", function() queueTab() end)
    if EventRegistry and EventRegistry.RegisterCallback then
      pcall(EventRegistry.RegisterCallback, EventRegistry, "ProfessionsFrame.TabSet",
        function() ns.After(0, "shopping list tab", placeTab) end, SL)
    end
  end)
  placeTab()
  refreshTab()
end

ns.Events.On("ADDON_LOADED", "shopping list", function(_, name)
  if name == "Blizzard_Professions" then SL.TryInit() end
end)
ns.Events.On("PLAYER_LOGIN", "shopping list", function() SL.TryInit() end)
