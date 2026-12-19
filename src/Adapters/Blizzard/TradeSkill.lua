-- Profit Sort :: Adapter :: Blizzard profession (tradeskill) API
-- Forever uses the retail-style ProfessionsFrame + C_TradeSkillUI. Every
-- lookup is feature-checked and protected, so a client that renames or drops
-- one of these only loses that piece of information.
local _, ns = ...

local TS = {}
ns.TradeSkill = TS

TS.stats = { schematic = 0 }
-- Recipe schematics never change in a session. A failed lookup (profession
-- data not loaded yet, linked profession) is retried after RETRY seconds and
-- whenever the profession list updates, instead of being remembered forever.
local schematics = {}  -- [recipeID] = schematic table
local failedAt = {}    -- [recipeID] = GetTime() of the last failed lookup
local RETRY = 10

local function clock() return GetTime and GetTime() or 0 end

function TS.Schematic(recipeID)
  if not recipeID then return nil end
  local s = schematics[recipeID]
  if s then return s end
  local f = failedAt[recipeID]
  if f and clock() - f < RETRY then return nil end
  TS.stats.schematic = TS.stats.schematic + 1
  local fn = C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic
  local ok, sch = false, nil
  if fn then ok, sch = pcall(fn, recipeID, false) end
  if ok and type(sch) == "table" then
    schematics[recipeID] = sch
    failedAt[recipeID] = nil
    return sch
  end
  failedAt[recipeID] = clock()
  return nil
end

function TS.ForgetFailedLookups() wipe(failedAt) end

-- The item a recipe makes, or nil (enchants and the like).
function TS.OutputItemID(recipeID)
  local sch = TS.Schematic(recipeID)
  return sch and sch.outputItemID
end

function TS.RecipeInfo(recipeID)
  local fn = C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo
  if not fn then return nil end
  local ok, ri = pcall(fn, recipeID)
  if ok and type(ri) == "table" then return ri end
end

-- Basic (required, not optional/finishing) reagent slot?
function TS.IsBasicReagentSlot(slot)
  if slot.required == false then return false end
  local E = Enum and Enum.CraftingReagentType
  if E and E.Basic ~= nil and slot.reagentType ~= nil then
    return slot.reagentType == E.Basic
  end
  return true
end

-- Frames ---------------------------------------------------------------
function TS.Frame()
  local f = rawget(_G, "ProfessionsFrame")
  return type(f) == "table" and f or nil
end

function TS.IsOpen()
  local f = TS.Frame()
  return f ~= nil and f.IsShown ~= nil and f:IsShown() and true or false
end

function TS.CraftingPage()
  local f = TS.Frame()
  return f and f.CraftingPage
end

function TS.RecipeList()
  local cp = TS.CraftingPage()
  return cp and cp.RecipeList
end

function TS.SchematicForm()
  local cp = TS.CraftingPage()
  return cp and cp.SchematicForm
end

function TS.ScrollBox()
  local list = TS.RecipeList()
  return list and list.ScrollBox
end

-- Calls fn(node) for every node of a recipe-list data provider, collapsed
-- categories included.
function TS.ForEachNode(dp, fn)
  if dp.ForEach then
    dp:ForEach(fn, false) -- false = include collapsed nodes
  elseif dp.EnumerateEntireRange then
    for _, node in dp:EnumerateEntireRange() do fn(node) end
  end
end

-- The data table and recipeInfo behind a list node (either may be nil:
-- category rows have data but no recipeInfo).
function TS.NodeData(node)
  local d = node and node.GetData and node:GetData()
  return d, d and d.recipeInfo
end

function TS.ChildNodes(node)
  if node.GetNodes then return node:GetNodes() or {} end
  return node.nodes or {}
end

-- Blizzard's tree data provider constructor (name differs between builds).
function TS.NewTreeProvider()
  local ctor = rawget(_G, "CreateTreeDataProvider") or rawget(_G, "CreateTreeListDataProvider")
  return ctor and ctor() or nil
end

-- recipeInfo of the recipe shown in the details pane, or nil.
function TS.SelectedRecipe()
  local form = TS.SchematicForm()
  if not (form and form.GetRecipeInfo) then return nil end
  local ok, ri = pcall(form.GetRecipeInfo, form)
  if ok and type(ri) == "table" and ri.recipeID then return ri end
end

-- The Create All / Create buttons under the details pane (known keys first).
function TS.CreateButtons()
  local cp = TS.CraftingPage()
  if not cp then return nil, nil end
  return cp.CreateAllButton, cp.CreateButton
end

-- Professions -----------------------------------------------------------
local function profInfo(fname)
  local fn = C_TradeSkillUI and C_TradeSkillUI[fname]
  if not fn then return nil end
  local ok, info = pcall(fn)
  if ok and type(info) == "table" then return info end
end

-- A stable id for the open profession ("id:185" / "name:Cooking"). Uses the
-- base profession so expansion tiers of the same craft share one key.
function TS.CurrentProfessionKey()
  local info = profInfo("GetBaseProfessionInfo")
  if info then
    if info.professionID and info.professionID ~= 0 then return "id:" .. info.professionID end
    if info.professionName and info.professionName ~= "" then return "name:" .. info.professionName end
  end
  info = profInfo("GetChildProfessionInfo")
  if info then
    local name = info.parentProfessionName or info.professionName
    if info.parentProfessionID and info.parentProfessionID ~= 0 then return "id:" .. info.parentProfessionID end
    if name and name ~= "" then return "name:" .. name end
  end
  if GetTradeSkillLine then
    local ok, name = pcall(GetTradeSkillLine)
    if ok and name and name ~= "" and name ~= "UNKNOWN" then return "name:" .. name end
  end
  return nil
end

-- The open window's base profession name, or nil.
function TS.OpenProfessionName()
  if not TS.IsOpen() then return nil end
  for _, fname in ipairs({ "GetBaseProfessionInfo", "GetChildProfessionInfo" }) do
    local info = profInfo(fname)
    if info and info.professionName and info.professionName ~= "" then return info.professionName end
  end
  if GetTradeSkillLine then
    local ok, n = pcall(GetTradeSkillLine)
    if ok and type(n) == "string" and n ~= "" and n ~= "UNKNOWN" then return n end
  end
end

-- Localized "Cooking" (spell 2550), for matching the profession key.
function TS.CookingName()
  if PROFESSIONS_COOKING and PROFESSIONS_COOKING ~= "" then return PROFESSIONS_COOKING end
  return ns.Spells.Name(2550) or "Cooking"
end

-- Spells (used by Talents and Yield) -----------------------------------
local Sp = {}
ns.Spells = Sp

function Sp.Name(id)
  if C_Spell and C_Spell.GetSpellName then
    local ok, n = pcall(C_Spell.GetSpellName, id)
    if ok and n then return n end
  end
  if GetSpellInfo then
    local ok, n = pcall(GetSpellInfo, id)
    if ok then return n end
  end
end

function Sp.IsKnown(id)
  for _, fn in ipairs({ IsPlayerSpell or false, IsSpellKnownOrOverridesKnown or false, IsSpellKnown or false }) do
    if fn then
      local ok, v = pcall(fn, id)
      if ok and v then return true end
    end
  end
  return false
end

-- Lookups that failed while the profession was loading get another chance.
ns.Events.On("TRADE_SKILL_LIST_UPDATE", "recipe lookups", TS.ForgetFailedLookups)
ns.Events.On("TRADE_SKILL_DATA_SOURCE_CHANGED", "recipe lookups", TS.ForgetFailedLookups)
