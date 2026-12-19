-- Profit Sort :: Application :: slash commands
-- One command for everything: /psort (also /profitsort).
-- /shop and /pslist = /psort list ..., /pswindow = /psort window ...
-- errors, help and probe work even if the saved settings failed to load.
local _, ns = ...

local GD = ns.GameData
local Commands = {}
ns.Commands = Commands

local function esc(s) return (tostring(s or ""):gsub("|", "||")) end

local function help()
  ns.Print("commands:")
  local d = ns.db or {}
  print("  /psort  -- status (price source, last scan)")
  print("  /psort source auctionator | tsm")
  print("  /psort tsm value <price string>   (now: " .. esc(d.tsmValueSource) .. ")")
  print("  /psort tsm mats <price string>    (now: " .. esc(d.tsmMatSource) .. ")")
  print("  /psort chef [0-5|auto]            (Master Chef rank for the Cooking profit column)")
  print("  /psort level <min> <max> | endgame | off   (use level" .. (ns.db and (", now: " .. ns.Filters.LevelRangeText()) or "") .. ")")
  print("  /psort level hidden  -- list recipes the level filter is hiding, with their levels")
  print("  /psort yield  -- average yield of the selected recipe (learned from your crafts)")
  print("  /psort yield set <crafts> <made> | reset  -- enter or clear past crafts for the selected recipe")
  print("  /psort state reset  -- forget saved sort/filters for every profession")
  print("  /psort rows   -- recipe list diagnostics")
  print("  /psort perf   -- timing")
  print("  /psort errors [clear]  -- errors caught (copyable, for bug reports)")
  print("  /psort probe  -- diagnostics window (which game/addon functions exist)")
  print("  /psort tabs   -- profession window side-tab diagnostics")
  if ns.Shop and ns.Shop.HelpLines then
    for _, l in ipairs(ns.Shop.HelpLines()) do print(l) end
  end
  print("  /psort window width <n> | height <n> | reset | keepopen | scale reset | art | info  -- profession window")
end
Commands.Help = help

local function status()
  local P = ns.Pricing
  ns.Print("price source: " .. P.ActiveSourceName() .. "  |  " .. P.LastScanText())
  ns.Print("use level: " .. ns.Filters.LevelRangeText())
  ns.Print("sort: " .. tostring(ns.db.sortKey) .. (ns.db.descending and " (highest first)" or " (lowest first)")
    .. (ns.db.keepCategories and ", keep categories" or ", flat list") .. "   -- /psort help for commands")
  ns.Print("saved per profession: " .. ns.ViewState.Describe() .. "  (/psort state reset to clear)")
end

local function yieldCommand(rest)
  local ri = ns.TradeSkill.SelectedRecipe()
  if not ri then ns.Print("open a profession and select a recipe first") return end
  local name = ri.name or ("recipe " .. tostring(ri.recipeID))
  local avg, qmin, qmax, learned, outID = ns.Profit.YieldInfo(ri.recipeID)
  if not avg then ns.Print(name .. " doesn't make an item") return end
  local Y = ns.Yield
  local a, b = rest:match("^set%s+(%d+)%s+(%d+)$")
  if a then
    a, b = tonumber(a), tonumber(b)
    local cap = GD.LIMITS.yieldCount
    if a < 1 or b < 1 or a > cap or b > cap then
      ns.Print("usage: /psort yield set <crafts> <items made>  (1 to " .. cap .. ")")
      return
    end
    Y.Set(outID, a, b)
    ns.Print(("%s: recorded %d crafts making %d (%s each)"):format(name, a, b, Y.Format(b / a)))
    return
  elseif rest:lower() == "reset" then
    Y.Set(outID, nil)
    ns.Print(name .. ": learned yield cleared")
    return
  elseif rest ~= "" then
    ns.Print("usage: /psort yield  |  /psort yield set <crafts> <made>  |  /psort yield reset")
    return
  end
  ns.Print(("%s: game says %s per craft; using %s"):format(name,
    qmin == qmax and tostring(qmin) or (qmin .. "-" .. qmax), Y.Format(avg)))
  if learned then
    ns.Print(("  learned: %d crafts made %d (%s each)"):format(learned.crafts, learned.made or 0,
      Y.Format((learned.made or 0) / learned.crafts)))
  else
    ns.Print("  no crafts recorded yet; crafting it teaches the real average")
  end
  local text, why = ns.Detail.YieldStatText(ri.recipeID)
  ns.Print("  panel stat: " .. (text and ("shown " .. text) or ("hidden (" .. tostring(why) .. ")"))
    .. "  [output item " .. tostring(outID) .. "]")
end

local function chefCommand(rest)
  local n = tonumber(rest)
  local r = rest:lower()
  if n and n >= 0 and n <= GD.CHEF.maxRank and n == math.floor(n) then
    ns.db.chefRankOverride = n
  elseif r == "auto" then
    ns.db.chefRankOverride = nil
    ns.db.chefRankSeen = nil
    ns.MasterChef.Rescan()
  elseif r ~= "" then
    ns.Print("usage: /psort chef  |  /psort chef 0-" .. GD.CHEF.maxRank .. "  |  /psort chef auto") return
  end
  local found, how = ns.MasterChef.Detect()
  ns.MasterChef.Recheck()
  ns.Events.Send("MULTIPLIER_CHANGED")
  local rank = ns.MasterChef.Rank()
  ns.Print(("Master Chef: %d/%d -> Cooking profit at %sx%s"):format(rank, GD.CHEF.maxRank,
    tostring(ns.MasterChef.Multiplier()),
    ns.db.chefRankOverride and " (set by hand; /psort chef auto to detect)" or ""))
  ns.Print(("Detected: %d/%d from %s  (Master Chef spells known: %s)"):format(found, GD.CHEF.maxRank,
    tostring(how), tostring(ns.MasterChef.seen)))
end

local function levelCommand(rest)
  local F = ns.Filters
  local a, b = rest:match("^(%d+)%s*[%-%s]%s*(%d+)$")
  local single = rest:match("^(%d+)%+?$")
  local r = rest:lower()
  if a then
    F.SetLevelRange(tonumber(a), tonumber(b))
    ns.Print("showing use level " .. F.LevelRangeText())
  elseif single then
    F.SetLevelRange(tonumber(single), nil)
    ns.Print("showing use level " .. F.LevelRangeText())
  elseif r == "endgame" or r == "end" then
    F.SetLevelRange(F.EndGameRange())
    ns.Print("showing use level " .. F.LevelRangeText())
  elseif r == "hidden" then
    ns.RecipeList.ReportHidden()
  elseif r == "off" or r == "any" then
    F.SetLevelRange(nil, nil)
    ns.Print("use level filter off")
  else
    ns.Print("usage: /psort level 45 60  |  /psort level endgame  |  /psort level off")
  end
end

local function tsmCommand(rest)
  local which, str = rest:match("^(%S+)%s+(.+)$")
  if which ~= "value" and which ~= "mats" then
    ns.Print("usage: /psort tsm value <price string>  or  /psort tsm mats <price string>")
    return
  end
  if not ns.TSM.Has() then ns.Print("TSM isn't loaded.") return end
  local valid, why = ns.TSM.Validate(str)
  if not valid then
    ns.Print("TSM didn't accept that price string: " .. esc(why or str))
  elseif which == "value" then
    ns.Settings.Set("tsmValueSource", str)
    ns.Print("TSM item value source: " .. esc(str))
  else
    ns.Settings.Set("tsmMatSource", str)
    ns.Print("TSM reagent cost source: " .. esc(str))
  end
end

local function perfCommand()
  local out = ns.PerfReport()
  out[#out + 1] = ""
  out[#out + 1] = ("recipes priced %d, recipe lookups %d, price lookups %d, price cache resets %d")
    :format(ns.Profit.stats.compute, ns.TradeSkill.stats.schematic, ns.Pricing.stats.priceLookups,
      ns.Pricing.stats.invalidations)
  out[#out + 1] = ("Master Chef tree scans %d (talent reads %d)"):format(ns.MasterChef.stats.scans,
    ns.MasterChef.stats.nodeReads)
  out[#out + 1] = "Shopping list timings: /psort list perf"
  ns.ShowTextWindow(table.concat(out, "\n"), "Profit Sort: performance")
end

-- Commands that don't need saved settings.
local EARLY = {
  help = help,
  errors = function(rest)
    if rest:lower() == "clear" then ns.ClearErrors() ns.Print("error list cleared")
    else ns.ShowErrors() end
  end,
  probe = function() ns.RunProbe() end,
}

local HANDLERS = {
  state = function(rest)
    if rest:lower() == "reset" then
      ns.ViewState.ClearAll()
      ns.Refresh()
      ns.Print("cleared saved sort and filters for every profession")
    else
      ns.Print("usage: /psort state reset   (" .. ns.ViewState.Describe() .. ")")
    end
  end,
  yield = yieldCommand,
  source = function(rest)
    local s = rest:lower()
    if s == "tsm" or s == "auctionator" then
      if s == "tsm" and not ns.Pricing.HasTSM() then ns.Print("TSM isn't loaded.") return end
      ns.Settings.Set("source", s)
      ns.Print("price source set to " .. ns.Pricing.ActiveSourceName())
    else
      ns.Print("usage: /psort source auctionator | tsm")
    end
  end,
  tsm = tsmCommand,
  chef = chefCommand,
  level = levelCommand,
  perf = perfCommand,
  rows = function() ns.Rows.Report() end,
  list = function(rest) ns.Shop.Slash(rest) end,
  window = function(rest) ns.WindowSlash(rest) end,
  tabs = function() ns.ShoppingList.DiagTabs() end,
}
HANDLERS.shop = HANDLERS.list

local function run(msg)
  msg = strtrim(msg or "")
  local cmd, rest = msg:match("^(%S*)%s*(.-)$")
  cmd = (cmd or ""):lower()
  rest = rest or ""
  if EARLY[cmd] then return EARLY[cmd](rest) end
  if not ns.db then
    ns.Print(ns.loadFailed and "settings failed to load; see /psort errors" or "still loading, try again in a moment")
    return
  end
  if cmd == "" then return status() end
  local h = HANDLERS[cmd]
  if h then h(rest) else help() end
end

function ns.SlashCommand(msg)
  ns.Safe("/psort", run, msg)
end

SLASH_PROFESSIONSORT1 = "/psort"
SLASH_PROFESSIONSORT2 = "/profitsort"
SlashCmdList["PROFESSIONSORT"] = ns.SlashCommand
SLASH_PROFITSORTSHOP1 = "/shop"
SLASH_PROFITSORTSHOP2 = "/pslist"
SlashCmdList["PROFITSORTSHOP"] = function(msg) ns.SlashCommand("list " .. (msg or "")) end
SLASH_PROFITSORTWINDOW1 = "/pswindow"
SlashCmdList["PROFITSORTWINDOW"] = function(msg) ns.SlashCommand("window " .. (msg or "")) end
