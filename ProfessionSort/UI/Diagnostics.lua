-- Profit Sort :: UI :: /psort probe
-- A copyable report of which game, Auctionator and TSM functions this client
-- has. Useful after a WoW patch: paste it into a bug report.
-- 2.0.0: no longer saved to SavedVariables, and no longer calls unknown TSM
-- functions blindly (only documented TSM_API calls).
local _, ns = ...

local lines = {}
local function add(fmt, ...)
  local s = select("#", ...) > 0 and string.format(fmt, ...) or fmt
  lines[#lines + 1] = s
end

local function fnKeys(t)
  if type(t) ~= "table" then return "(" .. type(t) .. ")" end
  local ks = {}
  for k, v in pairs(t) do
    if type(v) == "function" then ks[#ks + 1] = tostring(k) end
  end
  table.sort(ks)
  return table.concat(ks, ", ")
end

local function allKeys(t)
  if type(t) ~= "table" then return "(" .. type(t) .. ")" end
  local ks = {}
  for k, v in pairs(t) do
    if type(k) == "string" and type(v) ~= "function" then
      local extra = ""
      if type(v) == "table" and v.GetObjectType then
        local ok, ot = pcall(v.GetObjectType, v)
        extra = ok and (":" .. tostring(ot)) or ""
      end
      ks[#ks + 1] = k .. "=" .. type(v) .. extra
    end
  end
  table.sort(ks)
  return table.concat(ks, ", ")
end

local function probe()
  wipe(lines)
  add("=== Profit Sort probe v3 ===")
  add(ns.VersionLine())

  add("")
  add("--- C_TradeSkillUI ---")
  add(fnKeys(C_TradeSkillUI))
  add("")
  add("--- Mixins of interest ---")
  for _, n in ipairs({ "ProfessionsRecipeListMixin", "ProfessionsFrameMixin",
      "ProfessionsCraftingPageMixin", "ProfessionsRecipeListRecipeMixin",
      "ProfessionsRecipeSchematicFormMixin" }) do
    add("%s: %s", n, fnKeys(_G[n]))
  end
  add("")
  add("MenuUtil=%s Menu=%s TooltipDataProcessor=%s", type(_G.MenuUtil), type(_G.Menu), type(_G.TooltipDataProcessor))

  add("")
  add("--- ProfessionsFrame ---")
  local pf = ns.TradeSkill.Frame()
  if pf then
    add("keys: %s", allKeys(pf))
    local rl = ns.TradeSkill.RecipeList()
    if rl then
      add("RecipeList keys: %s", allKeys(rl))
      local sb = rl.ScrollBox
      local dp = sb and sb.GetDataProvider and sb:GetDataProvider()
      if dp then
        local n = 0
        ns.TradeSkill.ForEachNode(dp, function(node)
          n = n + 1
          if n <= 4 then
            local d = ns.TradeSkill.NodeData(node) or {}
            local ri = d.recipeInfo
            add("  node[%d] keys=%s recipeID=%s", n, allKeys(d), tostring(ri and ri.recipeID))
          end
        end)
        add("  total nodes: %d", n)
      end
    end
  else
    add("ProfessionsFrame not loaded -- open a profession first")
  end

  add("")
  add("--- Auctionator ---")
  add("API.v1: %s", fnKeys(Auctionator and Auctionator.API and Auctionator.API.v1))
  add("crafting info frame: %s", tostring(ns.Auctionator.CraftingInfoFrame() ~= nil))

  add("")
  add("--- TSM_API ---")
  add(fnKeys(_G.TSM_API))
  if ns.TSM.Has() then
    local item = "i:10978" -- Small Glowing Shard
    for _, src in ipairs({ "DBMarket", "DBMinBuyout", "DBRecent", "DBRegionSaleRate", "DBRegionSoldPerDay" }) do
      add("  %s(%s) = %s", src, item, tostring(ns.TSM.Price(src, 10978)))
    end
  end

  add("")
  add("--- recipes ---")
  local ok, ids = pcall(function() return C_TradeSkillUI.GetAllRecipeIDs() end)
  add("GetAllRecipeIDs: %s", ok and type(ids) == "table" and tostring(#ids) or "n/a")
  if ok and type(ids) == "table" and ids[1] then
    local sch = ns.TradeSkill.Schematic(ids[1])
    add("first recipe %s schematic keys: %s", tostring(ids[1]), allKeys(sch))
  end
  add("legacy GetTradeSkillInfo=%s", type(_G.GetTradeSkillInfo))
  add("")
  add("=== end probe (%d lines) ===", #lines)
end

function ns.RunProbe()
  local ok, err = pcall(probe)
  if not ok then add("PROBE ERROR: %s", tostring(err)) end
  ns.ShowTextWindow(table.concat(lines, "\n"), "Profit Sort probe -- click text, Ctrl/Cmd+A, Ctrl/Cmd+C")
end
