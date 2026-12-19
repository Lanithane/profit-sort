-- Profit Sort :: UI :: details pane lines
-- "To Craft" / "Profit" lines (with the Cooking 1.5x line when Master Chef
-- applies) and the last-scan line, drawn where Auctionator's own block sits
-- (Auctionator's lines take off a 5% AH cut, which we don't, so its block is
-- hidden while ours shows). Bottom right in Cooking: the learned extra-craft
-- multiplier.
local _, ns = ...

local D = {}
ns.Detail = D

local Fmt = ns.Format
local infoFrame, yieldStat

local function ensureInfoFrame(form)
  if infoFrame then return infoFrame end
  infoFrame = CreateFrame("Frame", nil, form)
  infoFrame:SetSize(300, 16)
  infoFrame:SetFrameLevel((form:GetFrameLevel() or 1) + 5)
  infoFrame.Text = infoFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  infoFrame.Text:SetPoint("TOPLEFT")
  infoFrame.Text:SetJustifyH("LEFT")
  infoFrame.Text:SetSpacing(1.5)
  return infoFrame
end

-- Text for the Cooking yield stat, or nil plus the reason it's hidden
-- (shown by /psort yield).
function D.YieldStatText(recipeID)
  if not ns.Columns.IsCooking() then return nil, "not Cooking" end
  local _, qmin, _, learned, outID = ns.Profit.YieldInfo(recipeID)
  if not outID then return nil, "recipe has no output item" end
  if not (learned and (learned.crafts or 0) > 0) then return nil, "no crafts recorded for item " .. tostring(outID) end
  -- Only recipes that have actually made extras.
  local base = math.max(1, qmin or 1)
  if (learned.made or 0) <= learned.crafts * base then return nil, "never made extras" end
  local mult = learned.made / learned.crafts / base
  return ("Extra craft multiplier: %sx learned over %d craft%s"):format(ns.Yield.Format(mult),
    math.floor(learned.crafts), learned.crafts == 1 and "" or "s")
end

local function refreshYieldStat(form, recipeID)
  if not yieldStat then
    -- On its own frame above the form's children (drawn straight on the
    -- form it sat underneath them and never showed).
    local holder = CreateFrame("Frame", nil, form)
    holder:SetAllPoints(form)
    holder:SetFrameLevel((form:GetFrameLevel() or 1) + 20)
    yieldStat = holder:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    yieldStat:SetTextColor(0.65, 0.65, 0.65)
    yieldStat:SetJustifyH("RIGHT")
    local track = form.TrackRecipeCheckbox or form.TrackRecipeCheckBox
    if track then
      yieldStat:SetPoint("BOTTOMRIGHT", track, "TOPRIGHT", 0, 4)
    else
      yieldStat:SetPoint("BOTTOMRIGHT", form, "BOTTOMRIGHT", -12, 40)
    end
  end
  local text = D.YieldStatText(recipeID)
  yieldStat:SetText(text or "")
  yieldStat:SetShown(text ~= nil)
end

function D.Refresh()
  local form = ns.TradeSkill.SchematicForm()
  if not (form and form:IsVisible()) then return end
  local ri = ns.TradeSkill.SelectedRecipe()
  if not ri then
    if infoFrame then infoFrame:Hide() end
    return
  end

  local P = ns.Pricing
  local src = P.ActiveSource()
  local A = ns.Auctionator
  -- With no usable price source, leave Auctionator's block alone.
  if not P.SourceAvailable(src) then
    A.SetCraftingInfoHidden(false)
    if infoFrame then infoFrame:Hide() end
    return
  end

  local f = ensureInfoFrame(form)
  local c = ns.Profit.Compute(ri.recipeID)
  local aFrame = A.CraftingInfoFrame()
  local aVisible = aFrame and aFrame:IsShown()
  local label = src == "tsm" and " (TSM)" or ""
  local lines = {}

  if c.failed then
    lines[#lines + 1] = "|cffff8000price error (/psort errors)|r"
  else
    if c.cost then lines[#lines + 1] = "To Craft" .. label .. ": " .. Fmt.FullMoney(c.cost) end
    if c.profit then
      local warn = (c.missingReagents or 0) > 0 and " |cffff8000(missing reagent prices)|r" or ""
      local chef = ns.Columns.ShowChefColumns()
      lines[#lines + 1] = "Profit" .. label .. (chef and ", raw 1x: " or ": ") .. Fmt.FullMoney(c.profitRaw) .. warn
      if chef then
        lines[#lines + 1] = "Profit" .. label .. " at " .. ns.Columns.MultText() .. ": " .. Fmt.FullMoney(c.profit)
      end
    elseif c.outputItemID then
      lines[#lines + 1] = "Profit" .. label .. ": |cff808080no price for this item|r"
    end
  end

  A.SetCraftingInfoHidden(true)
  f:ClearAllPoints()
  if aVisible then
    f:SetPoint("TOPLEFT", aFrame, "TOPLEFT")
  else
    f:SetPoint("TOPLEFT", form.Reagents or form, "BOTTOMLEFT", 0, -8)
  end
  refreshYieldStat(form, ri.recipeID)
  local age = c.outputItemID and src == "auctionator" and P.AuctionatorAgeDays(c.outputItemID) or nil
  lines[#lines + 1] = "|cffa0a0a0" .. P.LastScanText(age, c.outputItemID) .. "|r"

  f.Text:SetText(table.concat(lines, "\n"))
  f:SetHeight(16 * #lines)
  f:Show()
end

-- Clicking through recipes fast queues one redraw, not one per click.
D.RequestRefresh = ns.Debounce(0, "detail", function() D.Refresh() end)
