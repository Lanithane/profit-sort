-- Profit Sort :: UI :: shopping list window
-- Movable, resizable shopping list window (stays where you put it).
-- Native Blizzard templates only (no StaticPopups: they share frames with
-- Blizzard's secure dialogs). Prices come from ns.Prices (the addon's price
-- service), recipe trees from ns.Recipes (RecipeBook).
local _, root = ...
root.Shop = root.Shop or {}
local ns = root.Shop -- the shopping list context's own namespace

local UI = {}
ns.UI = UI

local FRAME_NAME = "ProfitSortShoppingListFrame"
local ROW_H = 20
local HINT_H = 13
local INDENT = 14
local TOGGLE_SIZE = 16
local MIN_W, MIN_H, MAX_W, MAX_H = 300, 320, 900, 1200

local ICON_BUY = "Interface\\Icons\\INV_Misc_Coin_01"
local ICON_CRAFT = "Interface\\Icons\\Trade_BlackSmithing"
local ICON_FALLBACK = 134400
local READY = "|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t"
local TSM_COLOR = "|cff8fb7d9"
local GREY = "|cff808080"

-- Shared column layout so craft rows and reagent rows line up.
local PAD_R, GAP = 4, 6
local COL_TOTAL, COL_BUY, COL_HAVE = 86, 52, 56
local BUY_RIGHT = -(PAD_R + COL_TOTAL + GAP)          -- right edge of the Buy / quantity column
local HAVE_RIGHT = BUY_RIGHT - COL_BUY - GAP

-- Frames and pools
local frame, content
local craftRows, matRows, hintRows, profHeaders = {}, {}, {}, {}
local fallbackMenu

-- Forward declarations (locals referenced by closures before their definition).
local applyPosition, savePoint, refreshImpl, confirmClear, searchAH, showMenu
local expand, sources, unitCost, costOf, craftCost

----------------------------------------------------------------------
-- Small helpers
----------------------------------------------------------------------
local function charDB() return ns.CharDB() end

-- Tolerate both {itemID=, qty=} and positional {itemID, qty} shapes.
local function pairItem(t) return t.itemID or t[1], tonumber(t.qty or t[2]) or 0 end

local function recipeEntry(recipeID)
  if not (recipeID and ns.Recipes and ns.Recipes.Get) then return nil end
  local ok, e = root.SafeQuiet("shopping list: recipe", ns.Recipes.Get, recipeID)
  if ok and type(e) == "table" then return e end
end

local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:1:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:1:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:1:0|t"

-- Short money with coin icons: 123g / 12g 34s / 34s 56c / 56c. full=true shows every coin.
local function money(copper, full)
  if not copper then return GREY .. "?|r" end
  copper = math.floor(math.abs(copper) + 0.5)
  local g = math.floor(copper / 10000)
  local s = math.floor(copper / 100) % 100
  local c = copper % 100
  if full then
    if GetCoinTextureString then
      local ok, txt = pcall(GetCoinTextureString, copper, 10)
      if ok and txt then return txt end
    end
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. GOLD end
    if s > 0 or (g > 0 and c > 0) then parts[#parts + 1] = s .. SILVER end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. COPPER end
    return table.concat(parts, " ")
  end
  if g >= 100 then return g .. GOLD end
  if g >= 1 then return g .. GOLD .. (s > 0 and (s .. SILVER) or "") end
  if s >= 1 then return s .. SILVER .. (c > 0 and (c .. COPPER) or "") end
  return c .. COPPER
end
UI.Money = money

local function qualityColor(q)
  local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  return (c and c.hex) or "|cffffffff"
end

-- Item info cached for one refresh (the same reagent is looked up for its row,
-- hint lines and parent labels). Only loaded names are cached; wiped per refresh.
local itemCache = {}
local function itemInfo(itemID)
  if not itemID then return nil end
  local c = itemCache[itemID]
  if c then return c[1], c[2], c[3] end
  local name, q, icon = ns.ItemInfo(itemID)
  if name then itemCache[itemID] = { name, q, icon } end
  return name, q, icon
end

local function itemLabel(itemID)
  local name = itemInfo(itemID)
  return name or ("item " .. tostring(itemID))
end

local function hideTooltip() GameTooltip:Hide() end

local function srcLabel(src)
  return src == "tsm" and (TSM_COLOR .. "TSM|r") or "|cffffd100AH|r"
end

----------------------------------------------------------------------
-- Prices
----------------------------------------------------------------------
local function hasAH() return ns.Prices and ns.Prices.HasAuctionator and ns.Prices.HasAuctionator() and true or false end
local function hasTSM() return ns.Prices and ns.Prices.HasTSM and ns.Prices.HasTSM() and true or false end

sources = function()
  local c, list = charDB(), {}
  local ah, tsm = hasAH(), hasTSM()
  if c.showAH and ah then list[#list + 1] = "auctionator" end
  if c.showTSM and tsm then list[#list + 1] = "tsm" end
  if #list == 0 then
    if ah then list[1] = "auctionator" elseif tsm then list[1] = "tsm" end
  end
  return list
end

unitCost = function(itemID, src)
  if not (src and itemID and ns.Prices and ns.Prices.Unit) then return nil end
  local ok, v = root.SafeQuiet("shopping list: price", ns.Prices.Unit, itemID, src)
  v = ok and tonumber(v) or nil
  if v and v > 0 then return v end
end

-- Cost of a list of {itemID, qty}; nil when any priced item is unknown.
costOf = function(list, src, mult)
  if not list then return nil end
  mult = mult or 1
  local total = 0
  for _, r in ipairs(list) do
    local id, q = pairItem(r)
    if q > 0 then
      local u = unitCost(id, src)
      if not u then return nil end
      total = total + u * q * mult
    end
  end
  return total
end

-- Cost of the basic reagents for one craft of a recipe.
craftCost = function(recipeID, src)
  local e = recipeEntry(recipeID)
  if not (e and e.reagents and #e.reagents > 0) then return nil end
  return costOf(e.reagents, src)
end

----------------------------------------------------------------------
-- Tree expansion
----------------------------------------------------------------------
-- 1.1.0: every queued recipe is expanded on its own, so its reagents (and any
-- crafted intermediates) can be listed right under it, scaled to its quantity.
-- Bags + bank are shared: what one recipe uses isn't counted again for the next.
-- Returns { groups = { { name = profession, blocks = { { it, entry, rows } } } },
--           buy = combined { {itemID, qty} } for the totals and Search AH }.
local function professionGroups(items)
  local groups, byProf = {}, {}
  for _, it in ipairs(items) do
    local e = recipeEntry(it.recipeID)
    if not it.prof and e and e.prof then it.prof = e.prof end
    local name = (type(it.prof) == "string" and it.prof ~= "") and it.prof or "Other"
    local g = byProf[name]
    if not g then
      g = { name = name, blocks = {} }
      byProf[name] = g
      groups[#groups + 1] = g
    end
    g.blocks[#g.blocks + 1] = { it = it, entry = e, rows = {} }
  end
  return groups
end

-- The last plan, reused when only the window size changed.
local lastPlan, layoutOnly = nil, false

expand = function()
  if layoutOnly and lastPlan then return lastPlan end
  lastPlan = nil
  local c = charDB()
  local plan = { groups = professionGroups(c.items), buy = {} }
  if not (ns.Recipes and ns.Recipes.Expand) then return plan end
  local used, buyIdx = {}, {}
  local function countFn(id)
    return math.max(0, (ns.ItemCount(id) or 0) - (used[id] or 0))
  end
  for _, g in ipairs(plan.groups) do
    for _, blk in ipairs(g.blocks) do
      local ok, res = ns.Try("expand", ns.Recipes.Expand, { blk.it }, c.craft, countFn)
      if ok and type(res) == "table" then
        blk.rows = res.rows or {}
        for _, row in ipairs(blk.rows) do
          row.itemID = row.itemID or row[1]
          local h = tonumber(row.have) or 0
          if row.itemID and h > 0 then used[row.itemID] = (used[row.itemID] or 0) + h end
        end
        for _, b in ipairs(res.buy or {}) do
          local id, qty = pairItem(b)
          if id and qty > 0 then
            local k = buyIdx[id]
            if k then plan.buy[k][2] = plan.buy[k][2] + qty
            else plan.buy[#plan.buy + 1] = { id, qty }; buyIdx[id] = #plan.buy end
          end
        end
      end
    end
  end
  lastPlan = plan
  return plan
end

----------------------------------------------------------------------
-- Widgets
----------------------------------------------------------------------
local function smallButton(parent, text, w)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w or 20, 18)
  b:SetText(text)
  local fs = b:GetFontString()
  if fs then fs:SetFontObject("GameFontNormalSmall") end
  return b
end

local function makeIcon(row, size)
  local t = row:CreateTexture(nil, "ARTWORK")
  t:SetSize(size, size)
  t:SetPoint("LEFT", 2, 0)
  t:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  return t
end

local function simpleTooltip(widget, title, body)
  widget:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(title, 1, 1, 1)
    if body then GameTooltip:AddLine(body, nil, nil, nil, true) end
    GameTooltip:Show()
  end)
  widget:SetScript("OnLeave", hideTooltip)
end

local function craftRow(i)
  local r = craftRows[i]
  if r then return r end
  r = CreateFrame("Button", nil, content)
  r:SetHeight(ROW_H + 2)
  r:RegisterForClicks("RightButtonUp")
  r.icon = makeIcon(r, 18)
  r.cost = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.cost:SetPoint("RIGHT", -PAD_R, 0)
  r.cost:SetWidth(COL_TOTAL)
  r.cost:SetJustifyH("RIGHT")
  -- Typed quantity, right-aligned in the same column as "Buy" below.
  local e = CreateFrame("EditBox", nil, r, "InputBoxTemplate")
  e:SetSize(COL_BUY - 8, 18)
  e:SetPoint("RIGHT", r, "RIGHT", BUY_RIGHT, 0)
  e:SetAutoFocus(false)
  e:SetNumeric(true)
  e:SetMaxLetters(4)
  e:SetJustifyH("RIGHT")
  e:SetFontObject("GameFontHighlightSmall")
  if e.SetTextInsets then e:SetTextInsets(0, 2, 0, 0) end
  local function apply(self)
    if not r.recipeID then return end
    local n = tonumber(self:GetText())
    if n and n ~= r.count then ns.API.SetQty(r.recipeID, n) else self:SetText(r.count or "") end
  end
  e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  e:SetScript("OnEditFocusLost", apply)
  e:SetScript("OnEscapePressed", function(self) self:SetText(r.count or ""); self:ClearFocus() end)
  e:SetScript("OnTabPressed", function(self) self:ClearFocus() end)
  r.qty = e
  -- Crafts count for sub-crafts (no edit box).
  r.qtyText = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.qtyText:SetPoint("RIGHT", r, "RIGHT", BUY_RIGHT - 2, 0)
  r.qtyText:SetWidth(COL_BUY)
  r.qtyText:SetJustifyH("RIGHT")
  r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 5, 0)
  r.name:SetPoint("RIGHT", r, "RIGHT", BUY_RIGHT - COL_BUY - 2, 0)
  r.name:SetJustifyH("LEFT")
  r.name:SetWordWrap(false)
  local hl = r:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.06)
  r:SetScript("OnClick", function(self)
    if self.recipeID and not self.sub then ns.API.SetQty(self.recipeID, 0) end -- right-click removes
  end)
  r:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(self.recipeName or "", 1, 1, 1)
    if self.sub then
      GameTooltip:AddLine(("Sub-craft: %d craft%s%s"):format(self.count or 0, self.count == 1 and "" or "s",
        self.forText and (" for " .. self.forText) or ""), 1, 0.82, 0, true)
      GameTooltip:AddLine("Switch it back to buying with the coin/hammer button in the Reagents list.", 0.7, 0.7, 0.7, true)
    else
      GameTooltip:AddLine("Crafts to make: " .. tostring(self.count or 0), 1, 0.82, 0)
      GameTooltip:AddLine("Type how many to make; the reagents below update to match (0 removes). Right-click to remove.", 0.7, 0.7, 0.7, true)
    end
    if self.known and #self.known > 0 then
      GameTooltip:AddLine("Known by: " .. table.concat(self.known, ", "), 0.6, 0.8, 1, true)
    end
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", hideTooltip)
  craftRows[i] = r
  return r
end

local function toggleTooltip(self)
  local row = self:GetParent()
  local e = row and row.data
  if not e then return end
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  local itemID = e.itemID
  GameTooltip:AddLine(itemLabel(itemID), 1, 1, 1)
  local remaining = math.max(0, (e.need or 0) - math.min(e.have or 0, e.need or 0))
  local srcs = sources()
  GameTooltip:AddLine(e.crafting and "Currently: crafting" or "Currently: buying", 1, 0.82, 0)

  -- Buy option
  local buyQty = remaining
  if e.alt and e.alt.kind == "buy" and e.alt.raw and e.alt.raw[1] then
    local _, q = pairItem(e.alt.raw[1]); if q > 0 then buyQty = q end
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(("Buy %d %s"):format(buyQty, itemLabel(itemID)), e.crafting and 0.8 or 0.4, e.crafting and 0.8 or 1, e.crafting and 0.8 or 0.4)
  for _, src in ipairs(srcs) do
    local u = unitCost(itemID, src)
    GameTooltip:AddDoubleLine("  " .. srcLabel(src), money(u and u * buyQty, true), 1, 1, 1, 1, 1, 1)
  end

  -- Craft option
  local entry = recipeEntry(e.producer)
  local made = tonumber(e.made) or (entry and ns.Recipes.Yield(entry)) or 1
  if made <= 0 then made = 1 end
  local crafts = e.crafts
  if not crafts and e.alt and e.alt.kind == "craft" then crafts = e.alt.crafts end
  crafts = crafts or ns.Recipes.CraftsFor(remaining, made)
  local fractional = math.abs(made - math.floor(made + 0.5)) >= 0.005
  local fmt = (ns.Yield and ns.Yield.Format) or function(v) return ("%.2f"):format(v) end
  local makes = ""
  -- 1.0.4: no "(makes ~X each)" caption for averaged yields any more.
  if not fractional and made > 1.005 then
    makes = " (makes " .. fmt(made) .. ")"
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(("Craft %d x %s%s"):format(crafts, (entry and entry.name) or itemLabel(itemID), makes), e.crafting and 0.4 or 0.8, e.crafting and 1 or 0.8, e.crafting and 0.4 or 0.8)
  if entry and entry.reagents then
    for _, r in ipairs(entry.reagents) do
      local id, q = pairItem(r)
      GameTooltip:AddLine(("    %d %s"):format(q * crafts, itemLabel(id)), 0.8, 0.8, 0.8)
    end
    for _, src in ipairs(srcs) do
      GameTooltip:AddDoubleLine("  " .. srcLabel(src), money(costOf(entry.reagents, src, crafts), true), 1, 1, 1, 1, 1, 1)
    end
    if ns.Recipes and ns.Recipes.KnownBy then
      local ok, who = pcall(ns.Recipes.KnownBy, entry)
      if ok and type(who) == "table" and #who > 0 then
        GameTooltip:AddLine("Known by: " .. table.concat(who, ", "), 0.6, 0.8, 1, true)
      else
        GameTooltip:AddLine("Nobody has learned this recipe yet (as far as the list knows).", 1, 0.5, 0.25, true)
      end
    end
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(e.crafting and "Click to buy it instead." or "Click to craft it instead.", 0.7, 0.7, 0.7)
  GameTooltip:Show()
end

local function matRow(i)
  local r = matRows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, content)
  r:SetHeight(ROW_H)
  r:EnableMouse(true)
  r.icon = makeIcon(r, 16)
  r.total = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.total:SetPoint("RIGHT", -PAD_R, 0)
  r.total:SetWidth(COL_TOTAL)
  r.total:SetJustifyH("RIGHT")
  r.buy = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  r.buy:SetPoint("RIGHT", r, "RIGHT", BUY_RIGHT - 2, 0)
  r.buy:SetWidth(COL_BUY)
  r.buy:SetJustifyH("RIGHT")
  r.buy:SetWordWrap(false)
  r.have = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.have:SetPoint("RIGHT", r, "RIGHT", HAVE_RIGHT, 0)
  r.have:SetWidth(COL_HAVE)
  r.have:SetJustifyH("RIGHT")
  r.have:SetWordWrap(false)
  r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 5, 0)
  r.name:SetPoint("RIGHT", r.have, "LEFT", -4, 0)
  r.name:SetJustifyH("LEFT")
  r.name:SetWordWrap(false)
  if i > 0 then
    -- Buy/craft toggle for craftable intermediates.
    local t = CreateFrame("Button", nil, r)
    t:SetSize(TOGGLE_SIZE, TOGGLE_SIZE)
    t.tex = t:CreateTexture(nil, "ARTWORK")
    t.tex:SetAllPoints()
    t.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    t:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    t:SetScript("OnClick", function(self)
      local e = self:GetParent().data
      if not (e and e.itemID) then return end
      local c = charDB()
      if c.craft[e.itemID] then c.craft[e.itemID] = nil else c.craft[e.itemID] = true end
      UI.Refresh()
      if GameTooltip:IsOwned(self) then pcall(toggleTooltip, self) end
    end)
    t:SetScript("OnEnter", function(self)
      local ok, err = pcall(toggleTooltip, self)
      if not ok then ns.Error("tooltip", err) end
    end)
    t:SetScript("OnLeave", hideTooltip)
    t:Hide()
    r.toggle = t
    r:SetScript("OnEnter", function(self)
      if not self.itemID then return end
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      pcall(GameTooltip.SetItemByID, GameTooltip, self.itemID)
      GameTooltip:Show()
    end)
    r:SetScript("OnLeave", hideTooltip)
  end
  matRows[i] = r
  return r
end

local function hintRow(i)
  local r = hintRows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, content)
  r:SetHeight(HINT_H)
  r.text = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.text:SetJustifyH("LEFT")
  r.text:SetWordWrap(false)
  hintRows[i] = r
  return r
end

local function profHeader(i)
  local fs = profHeaders[i]
  if fs then return fs end
  fs = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  fs:SetJustifyH("LEFT")
  profHeaders[i] = fs
  return fs
end

local function placeRow(r, y)
  r:ClearAllPoints()
  r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
  r:SetPoint("RIGHT", content, "RIGHT", 0, 0)
  r:Show()
end

----------------------------------------------------------------------
-- Hint line text for a craftable reagent row
----------------------------------------------------------------------
local function listText(list, max)
  max = max or 3
  local parts = {}
  for i, r in ipairs(list) do
    if i > max then parts[#parts + 1] = ("+%d more"):format(#list - max) break end
    local id, q = pairItem(r)
    parts[#parts + 1] = q .. " " .. itemLabel(id)
  end
  return table.concat(parts, ", ")
end

-- Returns the hint text or nil.
local function hintFor(e, primary)
  local alt = e.alt
  if type(alt) ~= "table" then return nil end
  local remaining = math.max(0, (e.need or 0) - math.min(e.have or 0, e.need or 0))
  if remaining <= 0 then return nil end
  local altList, altCost, curCost, label
  if alt.kind == "craft" then
    altList = alt.raw or {}
    if #altList == 0 then return nil end
    label = "Craft instead: "
    altCost = costOf(altList, primary)
    local u = unitCost(e.itemID, primary)
    curCost = u and u * remaining
  elseif alt.kind == "buy" then
    altList = (alt.raw and #alt.raw > 0) and alt.raw or { { e.itemID, remaining } }
    label = "Buy instead: "
    altCost = costOf(altList, primary)
    local entry = recipeEntry(e.producer)
    curCost = entry and costOf(entry.reagents, primary, e.crafts or alt.crafts or 0)
  else
    return nil
  end
  local txt = label .. listText(altList)
  if altCost then txt = txt .. " (~" .. money(altCost) .. ")" end
  if altCost and curCost and altCost <= curCost * 0.99 then txt = txt .. " |cff40ff40cheaper|r" end
  return txt
end

----------------------------------------------------------------------
-- Refresh
----------------------------------------------------------------------
local function knownBy(entry)
  if not (entry and ns.Recipes and ns.Recipes.KnownBy) then return nil end
  local ok, who = pcall(ns.Recipes.KnownBy, entry)
  if ok and type(who) == "table" then return who end
end

local function hasCachedRecipes()
  local db = ns.DB()
  return type(db.recipes) == "table" and next(db.recipes) ~= nil
end

refreshImpl = function()
  local c = charDB()
  local srcs = sources()
  local primary = srcs[1]
  local f = frame
  local y = -4

  -- Top bar
  f.ahToggle:SetChecked(c.showAH and true or false)
  f.tsmToggle:SetChecked(c.showTSM and true or false)
  f.ahToggle:SetEnabled(hasAH())
  f.tsmToggle:SetEnabled(hasTSM())

  local plan = expand()
  local rowCount, covered, mi, hn, ci, hi = 0, 0, 0, 0, 0, 0
  content.craftHeader:Hide()
  content.craftCostHeader:Hide()
  content.divider:Hide()

  -- Column headings (same layout as a reagent row, so the columns line up).
  local mh = content.matHead
  mh.name:SetText("To craft")
  if #c.items > 0 then
    placeRow(mh, y)
    y = y - 20
  else
    mh:Hide()
  end

  if #c.items == 0 then
    local txt = "Nothing queued. In a profession window click \"Add to list\" or Alt-click a recipe."
    if not hasCachedRecipes() then txt = txt .. "\n\nOpen each profession once so the list learns its recipes." end
    content.empty:SetText(txt)
    content.empty:ClearAllPoints()
    content.empty:SetPoint("TOPLEFT", 6, y)
    content.empty:SetPoint("RIGHT", content, "RIGHT", -6, 0)
    content.empty:Show()
    y = y - ((content.empty:GetStringHeight() or 24) + 8)
  else
    content.empty:Hide()
  end

  local function addHint(txt, indent)
    hn = hn + 1
    local hr = hintRow(hn)
    hr.text:ClearAllPoints()
    hr.text:SetPoint("LEFT", hr, "LEFT", indent, 0)
    hr.text:SetPoint("RIGHT", hr, "RIGHT", -PAD_R, 0)
    hr.text:SetText(txt)
    placeRow(hr, y + 3)
    y = y - HINT_H + 1
  end

  -- One reagent row (depth 0 = directly under its recipe).
  local function reagentRow(e)
    rowCount = rowCount + 1
    mi = mi + 1
    local r = matRow(mi)
    r.data = e
    r.itemID = e.itemID
    local need = tonumber(e.need) or 0
    local have = math.min(tonumber(e.have) or 0, need)
    local buy = tonumber(e.buy) or 0
    local indent = ((tonumber(e.depth) or 0) + 1) * INDENT
    local name, q, icon = itemInfo(e.itemID)
    name = name or "..."

    -- Layout: [indent][toggle][icon] name
    r.icon:ClearAllPoints()
    if e.craftable then
      r.toggle:ClearAllPoints()
      r.toggle:SetPoint("LEFT", r, "LEFT", indent + 2, 0)
      r.toggle.tex:SetTexture(e.crafting and ICON_CRAFT or ICON_BUY)
      r.toggle:Show()
      r.icon:SetPoint("LEFT", r, "LEFT", indent + 4 + TOGGLE_SIZE, 0)
    else
      r.toggle:Hide()
      r.icon:SetPoint("LEFT", r, "LEFT", indent + 2, 0)
    end
    r.icon:SetTexture(icon or ICON_FALLBACK)
    r.have:SetText(have .. "/" .. need)

    if have >= need then covered = covered + 1 end
    if e.crafting and (tonumber(e.crafts) or 0) > 0 then
      r.name:SetText(qualityColor(q) .. name .. "|r")
      r.buy:SetText("|cffffd100craft " .. e.crafts .. "|r")
      r.total:SetText(GREY .. "-|r")
      r:SetAlpha(1)
    elseif buy <= 0 then
      r.name:SetText(GREY .. name .. "|r")
      r.buy:SetText(READY)
      r.total:SetText(GREY .. "-|r")
      r:SetAlpha(0.55)
    else
      r.name:SetText(qualityColor(q) .. name .. "|r")
      r.buy:SetText(buy)
      local u = unitCost(e.itemID, primary)
      r.total:SetText(primary and money(u and u * buy) or (GREY .. "-|r"))
      r:SetAlpha(1)
    end
    placeRow(r, y)
    y = y - ROW_H

    if e.craftable then
      local txt = hintFor(e, primary)
      if txt then addHint(txt, indent + 6 + TOGGLE_SIZE) end
    end
  end

  local rowH = (#srcs > 1) and (ROW_H + 8) or (ROW_H + 2)
  for _, g in ipairs(plan.groups) do
    hi = hi + 1
    local h = profHeader(hi)
    h:SetText(g.name)
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", content, "TOPLEFT", 4, y - 2)
    h:Show()
    y = y - 16

    for _, blk in ipairs(g.blocks) do
      local it, entry = blk.it, blk.entry
      -- Recipe header: what you're making, how many (editable), cost of all of it.
      ci = ci + 1
      local r = craftRow(ci)
      r:SetHeight(rowH)
      r.sub = false
      r.recipeID, r.count, r.forText = it.recipeID, it.qty, nil
      r.known = knownBy(entry)
      local name, q, icon
      if entry and entry.out then name, q, icon = itemInfo(entry.out) end
      if (not icon or not name) and C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo then
        local ok, ri = pcall(C_TradeSkillUI.GetRecipeInfo, it.recipeID)
        if ok and type(ri) == "table" then icon = icon or ri.icon; name = name or ri.name end
      end
      name = name or it.name or (entry and entry.name) or ("Recipe " .. it.recipeID)
      it.name = it.name or name
      r.recipeName = name
      r.icon:SetTexture(icon or ICON_FALLBACK)
      r.icon:SetDesaturated(false)
      r.name:SetText(qualityColor(q) .. name .. "|r")
      r.qty:Show()
      r.qtyText:Hide()
      if not r.qty:HasFocus() then r.qty:SetText(it.qty) end
      local lines = {}
      for _, src in ipairs(srcs) do
        local one = craftCost(it.recipeID, src)
        local txt = money(one and one * (tonumber(it.qty) or 1))
        if #srcs > 1 then txt = srcLabel(src) .. " " .. txt end
        lines[#lines + 1] = txt
      end
      r.cost:SetText(table.concat(lines, "\n"))
      r:SetAlpha(1)
      placeRow(r, y)
      y = y - rowH

      -- Its reagents, scaled to the quantity, crafted intermediates nested below them.
      if #blk.rows == 0 then
        addHint(entry and "No reagents." or ("Open " .. (it.prof or "its profession") .. " once so the list learns the reagents."), INDENT + 4)
      end
      for _, e in ipairs(blk.rows) do reagentRow(e) end
      y = y - 6
    end
  end
  for i = ci + 1, #craftRows do craftRows[i]:Hide() end
  for i = hi + 1, #profHeaders do profHeaders[i]:Hide() end
  for i = mi + 1, #matRows do matRows[i]:Hide() end
  for i = hn + 1, #hintRows do hintRows[i]:Hide() end
  content:SetHeight(-y + 8)
  local result = plan

  -- Footer totals from the final buy list
  local totals, unknown = {}, {}
  for _, src in ipairs(srcs) do totals[src] = 0 end
  for _, b in ipairs(result.buy) do
    local id, qty = pairItem(b)
    if qty > 0 then
      for _, src in ipairs(srcs) do
        local u = unitCost(id, src)
        if u then totals[src] = totals[src] + u * qty else unknown[src] = true end
      end
    end
  end
  local ft = f.footer
  local function tot(src) return money(totals[src], true) .. (unknown[src] and " |cffff8040+?|r" or "") end
  if primary then
    ft.totalLabel:SetText("Total to buy" .. (#srcs > 1 and " (Auctionator)" or (primary == "tsm" and " (TSM)" or "")))
    ft.total:SetText(tot(primary))
  else
    ft.totalLabel:SetText("Total to buy")
    ft.total:SetText(GREY .. "no price source|r")
  end
  if srcs[2] then
    ft.second:SetText(TSM_COLOR .. "TSM estimate|r")
    ft.secondValue:SetText(tot(srcs[2]))
    ft.second:Show(); ft.secondValue:Show()
  else
    ft.second:Hide(); ft.secondValue:Hide()
  end
  ft.status:SetText(rowCount == 0 and "" or (covered .. " of " .. rowCount .. " reagents covered (bags + bank)"))
  ft.search:SetEnabled(hasAH() and #result.buy > 0)
  ft.clear:SetEnabled(#c.items > 0)
end

local function clock() return (debugprofilestop and debugprofilestop()) or 0 end

-- onlyLayout = true: the window was resized; reuse the last plan.
function UI.Refresh(onlyLayout)
  if not (frame and frame:IsShown()) then return end
  layoutOnly = onlyLayout == true
  if not layoutOnly then wipe(itemCache) end
  local t0 = clock()
  ns.Try("refresh", refreshImpl)
  layoutOnly = false
  local st = ns.stats
  if st then
    local ms = clock() - t0
    st.refreshes = st.refreshes + 1
    st.refreshMs = st.refreshMs + ms
    if ms > st.maxRefreshMs then st.maxRefreshMs = ms end
  end
end

----------------------------------------------------------------------
-- Search AH: hand the final buy list to an Auctionator shopping list
----------------------------------------------------------------------
searchAH = function()
  local A = root.Auctionator
  if not A.HasShoppingLists() then ns.Print("Auctionator's shopping list API isn't available.") return end
  local terms, missing = {}, 0
  for _, b in ipairs(expand().buy) do
    local id, qty = pairItem(b)
    if qty > 0 then
      local name = itemInfo(id)
      if name then
        terms[#terms + 1] = A.SearchString(name, qty) or ('"' .. name .. '"')
      else
        missing = missing + 1
      end
    end
  end
  if #terms == 0 then
    ns.Print(missing > 0 and "item names are still loading; try again in a moment." or "nothing left to buy.")
    return
  end
  local ok, err = A.CreateShoppingList(ns.LIST_NAME, terms)
  if not ok then
    ns.Error("Auctionator list", err)
    ns.Print("|cffff4040couldn't create the Auctionator list:|r " .. tostring(err):gsub("|", "||"))
    return
  end
  local atAH = AuctionHouseFrame and AuctionHouseFrame:IsShown()
  ns.Print(("sent %d item%s to Auctionator's \"%s\" shopping list%s%s"):format(#terms, #terms == 1 and "" or "s", ns.LIST_NAME,
    atAH and "." or ". Open it on the Shopping tab at the auction house.",
    missing > 0 and (" (" .. missing .. " still loading, search again shortly)") or ""))
end
UI.SearchAH = searchAH
UI._expand = function() return expand() end -- offline tests

----------------------------------------------------------------------
-- Clear / menu
----------------------------------------------------------------------
-- Two clicks instead of a confirmation popup: the first click turns the
-- Clear button into "Sure?" for 3 seconds; Shift-click (or a list of one)
-- clears at once.
local CONFIRM_SECONDS = 3
local armedUntil = 0
local function setArmed(on)
  local b = frame and frame.footer and frame.footer.clear
  if not b then return end
  b:SetText(on and "|cffff4040Sure?|r" or (CLEAR_ALL or "Clear"))
end
confirmClear = function()
  local now = GetTime and GetTime() or 0
  if IsShiftKeyDown() or #charDB().items <= 1 or now < armedUntil then
    armedUntil = 0
    setArmed(false)
    ns.API.Clear()
    return
  end
  armedUntil = now + CONFIRM_SECONDS
  setArmed(true)
  root.After(CONFIRM_SECONDS, "shopping list: clear", function()
    if (GetTime and GetTime() or 0) >= armedUntil then armedUntil = 0 setArmed(false) end
  end)
  ns.Print("click Clear again to empty the shopping list (Shift-click clears at once).")
end

local function buildFallbackMenu(owner)
  local m = CreateFrame("Frame", nil, frame)
  m:SetSize(260, 92)
  m:SetFrameStrata("DIALOG")
  m:EnableMouse(true)
  local bg = m:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0.05, 0.05, 0.05, 0.95)
  local function check(label, y, get, set)
    local cb = CreateFrame("CheckButton", nil, m, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb:SetPoint("TOPLEFT", 6, y)
    local t = cb.Text or cb.text
    if not t then t = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetPoint("LEFT", cb, "RIGHT", 0, 1); cb.Text = t end
    t:SetFontObject("GameFontHighlightSmall")
    t:SetText(label)
    cb.get = get
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    return cb
  end
  m.checks = {
    check("Open with auction house", -6, function() return charDB().openWithAH end, function(v) charDB().openWithAH = v end),
    check("Keep profession window open at AH/vendor", -30, function() return root.Window.KeepOpen() end,
      function(v) root.Window.SetKeepOpen(v) end),
  }
  local clear = smallButton(m, "Clear list", 90)
  clear:SetPoint("BOTTOMLEFT", 10, 8)
  clear:SetScript("OnClick", function() m:Hide(); confirmClear() end)
  local close = smallButton(m, CLOSE or "Close", 70)
  close:SetPoint("BOTTOMRIGHT", -10, 8)
  close:SetScript("OnClick", function() m:Hide() end)
  m:SetScript("OnShow", function(self)
    for _, cb in ipairs(self.checks) do cb:SetChecked(cb.get() and true or false) end
  end)
  m:Hide()
  return m
end

showMenu = function(owner)
  if MenuUtil and MenuUtil.CreateContextMenu then
    local ok = pcall(MenuUtil.CreateContextMenu, owner, function(_, root)
      root:CreateTitle("Shopping List")
      root:CreateCheckbox("Open with auction house",
        function() return charDB().openWithAH end,
        function() charDB().openWithAH = not charDB().openWithAH end)
      root:CreateCheckbox("Keep profession window open at AH/vendor",
        function() return root.Window.KeepOpen() end,
        function() root.Window.SetKeepOpen(not root.Window.KeepOpen()) end)
      root:CreateDivider()
      root:CreateButton("Clear list", function() confirmClear() end)
    end)
    if ok then return end
  end
  if not fallbackMenu then fallbackMenu = buildFallbackMenu(owner) end
  if fallbackMenu:IsShown() then fallbackMenu:Hide() return end
  fallbackMenu:ClearAllPoints()
  fallbackMenu:SetPoint("TOPRIGHT", owner, "BOTTOMRIGHT", 0, -2)
  fallbackMenu:Show()
end

----------------------------------------------------------------------
-- Position (saved per character; the window no longer attaches to the
-- profession window)
----------------------------------------------------------------------
applyPosition = function()
  if not frame then return end
  local c = charDB()
  frame:ClearAllPoints()
  local p = type(c.point) == "table" and c.point or {}
  local ok = pcall(frame.SetPoint, frame, p[1] or "CENTER", UIParent, p[3] or p[1] or "CENTER",
    tonumber(p[4]) or 0, tonumber(p[5]) or 0)
  if not ok then frame:ClearAllPoints(); frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0) end
end

savePoint = function()
  if not frame then return end
  local l, t = frame:GetLeft(), frame:GetTop()
  if l and t then
    charDB().point = { "TOPLEFT", nil, "BOTTOMLEFT", math.floor(l + 0.5), math.floor(t + 0.5) }
  end
end

function UI.GetScale()
  return root.ScaleControl.Clamp(root.db and root.db.shopScale or 1)
end

-- Keeps the window's top-left corner where it is on screen while scaling.
function UI.SetScale(v)
  v = root.ScaleControl.Clamp(v)
  if root.db then root.db.shopScale = v end
  if not frame then return end
  local old = frame:GetScale() or 1
  local l, t = frame:GetLeft(), frame:GetTop()
  frame:SetScale(v)
  if l and t and not frame.moving and not frame.sizing then
    frame:ClearAllPoints()
    local x, y = math.floor(l * old / v + 0.5), math.floor(t * old / v + 0.5)
    frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y)
    charDB().point = { "TOPLEFT", nil, "BOTTOMLEFT", x, y }
  end
end

----------------------------------------------------------------------
-- Building the window
----------------------------------------------------------------------
local function build()
  local c = charDB()
  local ok, p = pcall(CreateFrame, "Frame", FRAME_NAME, UIParent, "ButtonFrameTemplate")
  if not ok or not p then p = CreateFrame("Frame", FRAME_NAME, UIParent, "BasicFrameTemplateWithInset") end
  frame = p
  p:Hide()
  p:SetSize(math.max(MIN_W, tonumber(c.width) or 360), math.max(MIN_H, tonumber(c.height) or 520))
  p:SetFrameStrata("MEDIUM")
  p:SetToplevel(true)
  p:SetClampedToScreen(true)
  p:SetMovable(true)
  p:SetResizable(true)
  pcall(p.SetDontSavePosition, p, true)
  if p.SetResizeBounds then
    pcall(p.SetResizeBounds, p, MIN_W, MIN_H, MAX_W, MAX_H)
  else
    if p.SetMinResize then pcall(p.SetMinResize, p, MIN_W, MIN_H) end
    if p.SetMaxResize then pcall(p.SetMaxResize, p, MAX_W, MAX_H) end
  end
  if ButtonFrameTemplate_HidePortrait then pcall(ButtonFrameTemplate_HidePortrait, p) end
  if ButtonFrameTemplate_HideButtonBar then pcall(ButtonFrameTemplate_HideButtonBar, p) end
  if p.Inset then
    p.Inset:ClearAllPoints()
    p.Inset:SetPoint("TOPLEFT", 8, -52)
    p.Inset:SetPoint("BOTTOMRIGHT", -6, 124)
  end
  if p.SetTitle then pcall(p.SetTitle, p, "Shopping List")
  else
    local tt = p.TitleText or _G[FRAME_NAME .. "TitleText"]
    if tt then tt:SetText("Shopping List") end
  end
  local close = p.CloseButton or _G[FRAME_NAME .. "CloseButton"]
  if close then close:SetScript("OnClick", function() UI.Hide() end) end
  if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, FRAME_NAME) end -- Escape closes

  -- Title-bar drag region
  local drag = CreateFrame("Frame", nil, p)
  drag:SetPoint("TOPLEFT", p, "TOPLEFT", 4, 0)
  drag:SetPoint("TOPRIGHT", p, "TOPRIGHT", -80, 0)
  drag:SetHeight(22)
  drag:EnableMouse(true)
  drag:SetScript("OnMouseDown", function(_, button)
    if button ~= "LeftButton" then return end
    p.moving = true
    p:StartMoving()
  end)
  drag:SetScript("OnMouseUp", root.Wrap("shopping list: move", function()
    if not p.moving then return end
    p.moving = false
    p:StopMovingOrSizing()
    pcall(p.SetUserPlaced, p, false)
    savePoint()
    applyPosition()
  end))
  p.drag = drag

  -- Scale button (title bar, left of the close button): size box 20%-150%.
  local scaleBtn = root.ScaleControl.Create(p, function() return UI.GetScale() end,
    function(v) UI.SetScale(v) end, "shopping list")
  if close then scaleBtn:SetPoint("RIGHT", close, "LEFT", -2, 0) else scaleBtn:SetPoint("TOPRIGHT", -28, -3) end
  p.scaleButton = scaleBtn
  pcall(p.SetScale, p, UI.GetScale())

  -- Resize grip
  local grip = CreateFrame("Button", nil, p)
  p.grip = grip
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -4, 4)
  grip:SetFrameLevel(p:GetFrameLevel() + 10)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function(_, button)
    if button ~= "LeftButton" then return end
    p.sizing = true
    p:StartSizing("BOTTOMRIGHT")
  end)
  grip:SetScript("OnMouseUp", root.Wrap("shopping list: resize", function()
    if not p.sizing then return end
    p.sizing = false
    p:StopMovingOrSizing()
    pcall(p.SetUserPlaced, p, false)
    local w, h = p:GetSize()
    charDB().width, charDB().height = math.floor(w + 0.5), math.floor(h + 0.5)
    savePoint()
    applyPosition()
    UI.Refresh(true)
  end))

  -- Source toggles (both can be on)
  local function toggle(label, key, x)
    local cb = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb:SetPoint("TOPLEFT", x, -26)
    local t = cb.Text or cb.text
    if not t then t = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetPoint("LEFT", cb, "RIGHT", 0, 1); cb.Text = t end
    t:SetFontObject("GameFontHighlightSmall")
    t:SetText(label)
    cb:SetScript("OnClick", function(self)
      charDB()[key] = self:GetChecked() and true or false
      UI.Refresh()
    end)
    return cb
  end
  p.ahToggle = toggle("Auctionator", "showAH", 12)
  p.tsmToggle = toggle(TSM_COLOR .. "TSM|r", "showTSM", 104)

  -- Gear menu
  local gear = CreateFrame("Button", nil, p)
  gear:SetSize(20, 20)
  gear:SetPoint("TOPRIGHT", -12, -27)
  gear:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
  gear:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  gear:SetScript("OnClick", function(self) showMenu(self) end)
  simpleTooltip(gear, "Options", "Open with auction house, keep the profession window open at the AH or a vendor, clear the list.")
  p.gear = gear

  -- Footer
  local f = CreateFrame("Frame", nil, p)
  p.footer = f
  f:SetPoint("BOTTOMLEFT", 18, 16)
  f:SetPoint("BOTTOMRIGHT", -22, 16)
  f:SetHeight(96)
  f.search = smallButton(f, "Search AH", 120)
  f.search:SetHeight(22)
  f.search:SetPoint("BOTTOMLEFT", 0, 0)
  f.search:SetScript("OnClick", function() ns.Try("search AH", searchAH) end)
  simpleTooltip(f.search, "Search AH", "Creates the Auctionator shopping list \"" .. ns.LIST_NAME .. "\" with what you still need to buy. At the auction house, open it on the Shopping tab.")
  f.clear = smallButton(f, CLEAR_ALL or "Clear", 80)
  f.clear:SetHeight(22)
  f.clear:SetPoint("BOTTOMRIGHT", 0, 0)
  f.clear:SetScript("OnClick", function() confirmClear() end)
  f.status = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.status:SetPoint("BOTTOMLEFT", f.search, "TOPLEFT", 0, 8)
  f.secondValue = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.secondValue:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 52)
  f.second = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.second:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 52)
  f.total = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  f.total:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 72)
  f.totalLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.totalLabel:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 72)
  local line = f:CreateTexture(nil, "ARTWORK")
  line:SetColorTexture(0.6, 0.5, 0.3, 0.5)
  line:SetHeight(1)
  line:SetPoint("TOPLEFT", 0, 2)
  line:SetPoint("TOPRIGHT", 0, 2)

  -- Scrolling content; its width follows the window.
  local sf = CreateFrame("ScrollFrame", FRAME_NAME .. "Scroll", p, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 16, -58)
  sf:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", -14, 14)
  local cf = CreateFrame("Frame", nil, sf)
  cf:SetSize(math.max(50, p:GetWidth() - 60), 10)
  sf:SetScrollChild(cf)
  sf:SetScript("OnSizeChanged", function(_, w) if w and w > 0 then cf:SetWidth(math.max(50, w)) end end)
  p.scroll = sf
  content = cf

  cf.craftHeader = cf:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  cf.craftHeader:SetJustifyH("LEFT")
  cf.craftHeader:SetText("To craft")
  cf.craftCostHeader = cf:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  cf.craftCostHeader:SetText("Cost each")
  cf.empty = cf:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  cf.empty:SetJustifyH("LEFT")
  if cf.empty.SetWordWrap then cf.empty:SetWordWrap(true) end
  cf.divider = cf:CreateTexture(nil, "ARTWORK")
  cf.divider:SetColorTexture(0.6, 0.5, 0.3, 0.4)
  cf.divider:SetHeight(1)
  -- Column header row uses the same layout as a reagent row so columns line up.
  local mh = matRow(0)
  mh:EnableMouse(false)
  mh.icon:Hide()
  mh.name:ClearAllPoints()
  mh.name:SetPoint("LEFT", 4, 0)
  mh.name:SetPoint("RIGHT", mh.have, "LEFT", -4, 0)
  mh.name:SetFontObject("GameFontNormal")
  mh.name:SetText("Reagents")
  for _, k in ipairs({ "have", "buy", "total" }) do mh[k]:SetFontObject("GameFontDisableSmall") end
  mh.have:SetText("Have")
  mh.buy:SetText("Buy")
  mh.total:SetText("Total")
  mh:Hide()
  cf.matHead = mh

  p:SetScript("OnShow", function()
    charDB().open = true
    -- Above the template's border art (see UI/ScaleControl.lua).
    for _, b in ipairs({ p.scaleButton, p.gear, p.grip }) do
      if b then root.ScaleControl.RaiseAboveChrome(b, p) end
    end
    root.Events.Send("SHOP_WINDOW_TOGGLED", true)
    applyPosition()
    UI.Refresh()
  end)
  p:SetScript("OnHide", function(self)
    -- OnHide also fires when UIParent hides (Alt-Z); only a real close counts.
    if not self:IsShown() then charDB().open = false end
    root.Events.Send("SHOP_WINDOW_TOGGLED", false)
    if self.moving or self.sizing then
      self.moving, self.sizing = false, false
      self:StopMovingOrSizing()
    end
    if fallbackMenu then fallbackMenu:Hide() end
  end)
  -- While sizing, only re-lay out (the plan didn't change), at most every 0.15 s.
  local relayout = root.Debounce(0.15, "shopping list: resize", function() UI.Refresh(true) end)
  p:SetScript("OnSizeChanged", function()
    if p.sizing then relayout() end
  end)

  applyPosition()
end

----------------------------------------------------------------------
-- Public UI functions
----------------------------------------------------------------------
local initialized = false
function UI.Init()
  if initialized then return end
  initialized = true
  if not ns.Try("window", build) then
    -- Never keep a half-built window: the next Show tries again.
    if frame then frame:Hide() end
    frame, content = nil, nil
    initialized = false
    return
  end
end

function UI.Show()
  if not frame then UI.Init() end
  if not frame then return end
  if frame:IsShown() then UI.Refresh() else frame:Show() end
end

function UI.Hide()
  if frame then frame:Hide() end
end

function UI.Toggle()
  if frame and frame:IsShown() then UI.Hide() else UI.Show() end
end

function UI.IsShown()
  return (frame and frame:IsShown()) and true or false
end
