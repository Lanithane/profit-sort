-- Profit Sort :: Application :: startup
-- Loads saved data, starts the domain services, and attaches the UI to the
-- profession window once Blizzard_Professions has loaded. Every step is
-- protected on its own and retried on the next chance if it failed, so one
-- broken piece (say, after a WoW patch) can't take the rest down.
local ADDON, ns = ...

local E = ns.Events
local B = {}
ns.Bootstrap = B

local done = {}
local function step(name, fn, ...)
  if done[name] then return true end
  if ns.Safe("setup: " .. name, fn, ...) then done[name] = true return true end
  return false
end
B.done = done

----------------------------------------------------------------------
-- Profession window open / close
----------------------------------------------------------------------
local function onOpen()
  ns.ViewState.Sync()
  -- TSM has no update event, so refresh prices on open, but only when
  -- they're over 5 minutes old (0.8.1: every open froze Tailoring).
  ns.Pricing.InvalidateIfStale(300)
  E.Send("PROFESSION_OPENED")
  ns.RequestRefresh(false)
end

-- Same window, different profession (or profession info arrived late).
local function onListChanged()
  if ns.TradeSkill.IsOpen() and ns.ViewState.Sync() then
    E.Send("PROFESSION_CHANGED")
    ns.RequestRefresh(false)
  end
end

local function onClose()
  if ns.ViewState.IsLoaded() then ns.ViewState.OnClose() end
  E.Send("PROFESSION_CLOSED")
end

local function wireOpenClose()
  local pf = ns.TradeSkill.Frame()
  pf:HookScript("OnShow", ns.Wrap("profession open", onOpen))
  pf:HookScript("OnHide", ns.Wrap("profession close", onClose))
  E.On("TRADE_SKILL_SHOW", "profession open", onOpen)
  E.On("TRADE_SKILL_CLOSE", "profession close", onClose)
  E.On("TRADE_SKILL_LIST_UPDATE", "profession change", onListChanged)
  E.On("TRADE_SKILL_DATA_SOURCE_CHANGED", "profession change", onListChanged)
  if pf:IsShown() then onOpen() end
end

----------------------------------------------------------------------
-- UI (needs Blizzard_Professions, which is load-on-demand)
----------------------------------------------------------------------
local function hookDetail()
  local form = ns.TradeSkill.SchematicForm()
  if not (form and form.Init) then error("details pane not found") end
  -- Clicking through recipes fast queues one detail redraw, not one per click.
  hooksecurefunc(form, "Init", function() ns.Detail.RequestRefresh() end)
end

function B.TryUI()
  if not ns.db then return end
  local list = ns.TradeSkill.RecipeList()
  if not (list and list.FilterDropdown and list.ScrollBox) then return end
  step("sort button", ns.FilterMenu.CreateButton, list)
  step("list values", ns.Rows.Hook, list.ScrollBox)
  step("column header", ns.Header.Create, list)
  step("filter menu", ns.FilterMenu.HookBlizzardFilter, list)
  step("sorting", ns.RecipeList.Attach)
  step("details pane", hookDetail)
  step("profession open/close", wireOpenClose)
end

----------------------------------------------------------------------
-- Events
----------------------------------------------------------------------
local function onAddonLoaded()
  if not ns.Safe("saved settings", ns.SavedVariables.Load) or not ns.db then
    ns.loadFailed = true
    return
  end
  step("learned yields", ns.Settings.SetupYield)
  step("saved per-profession state", ns.ViewState.Init)
  step("Master Chef", ns.MasterChef.Init)
  step("columns", ns.Columns.EnsureDB)
  step("column labels", ns.Columns.UpdateProfitLabels)
  step("shopping list", ns.Shop.Init)
  -- A new WoW build: mention it once, so a bug report says which build broke.
  local build = select(4, GetBuildInfo())
  if ns.db.lastBuild and build and ns.db.lastBuild ~= build then
    ns.Print(("WoW updated (interface %s -> %s). If something looks wrong, /psort errors has details.")
      :format(tostring(ns.db.lastBuild), tostring(build)))
  end
  ns.db.lastBuild = build
end

E.On("ADDON_LOADED", "startup", function(_, name)
  if name == ADDON then
    onAddonLoaded()
  elseif name == "Blizzard_Professions" then
    B.TryUI()
  end
end)

E.On("PLAYER_LOGIN", "startup", function()
  if not ns.db then return end
  step("prices", ns.Pricing.Init)
  step("TSM price strings", ns.SavedVariables.CheckTSMStrings)
  step("shopping list window", ns.Shop.OnLogin)
  B.TryUI()
end)

-- Retry any UI step that failed, each time a profession opens.
E.On("TRADE_SKILL_SHOW", "setup retry", function() B.TryUI() end)
