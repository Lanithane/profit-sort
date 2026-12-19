-- Profit Sort :: Domain :: Recipes :: learned average yield
-- Average yield for recipes that make a variable number of items
-- (e.g. 280 crafts -> 509 items). Used by both the recipe list (Pricing)
-- and the shopping list (RecipeBook); wired up in Application/Bootstrap.lua.
--
-- Yield = blend of the API's (quantityMin + quantityMax) / 2 and what this
-- account has actually crafted. The API average counts as PRIOR crafts, so a
-- few lucky crafts don't swing it, while hundreds of crafts dominate.
local _, ns = ...

local Y = {}
ns.Yield = Y

local PRIOR = 2      -- weight of the API average, in crafts
local WINDOW = 15    -- seconds a craft stays open for its "You create" message
local ORPHAN = 3     -- seconds a "You create" message waits for its cast

local getStore, resolveOutput, onChanged
local lastCast, orphan = {}, {}
local changedItems = {} -- itemIDs whose learned yield changed since the last onChanged

-- opts.store()            -> table to keep { [itemID] = { crafts=, made= } }
-- opts.resolve(spellID)   -> output itemID of a recipe/spell, or nil
-- opts.onChanged(items)   -> called (batched) after learned yields change;
--                            items = { [itemID] = true } of the outputs that changed
function Y.Setup(opts)
  getStore = opts.store
  resolveOutput = opts.resolve
  onChanged = opts.onChanged
  Y.StartLearning()
end

local function store()
  local s = getStore and getStore()
  return type(s) == "table" and s or nil
end

-- The learned record for an item, if any crafts were recorded.
function Y.Learned(itemID)
  if not itemID then return nil end
  local t = store()
  local r = t and t[itemID]
  if type(r) == "table" and type(r.crafts) == "number" and r.crafts > 0 then
    if type(r.made) ~= "number" then r.made = 0 end
    return r
  end
end

-- Average items per craft. qmin/qmax are the recipe schematic's values.
function Y.Get(itemID, qmin, qmax)
  qmin = tonumber(qmin) or 1
  if qmin < 1 then qmin = 1 end
  qmax = tonumber(qmax) or qmin
  if qmax < qmin then qmax = qmin end
  local api = (qmin + qmax) / 2
  local r = Y.Learned(itemID)
  if r and r.crafts > 0 and (r.made or 0) > 0 then
    return (api * PRIOR + r.made) / (PRIOR + r.crafts), api, r
  end
  return api, api, nil
end

-- "1.82" / "2" for display.
function Y.Format(v)
  if not v then return "?" end
  if math.abs(v - math.floor(v + 0.5)) < 0.005 then return tostring(math.floor(v + 0.5)) end
  return ("%.2f"):format(v)
end

-- Crafting (Create All) records one craft every couple of seconds: tell
-- listeners once per 2 s, with the set of items that changed.
local flush = ns.Debounce(2, "yield changed", function()
  local items = changedItems
  changedItems = {}
  if onChanged then onChanged(items) end
end)
local function changed(itemID)
  if itemID then changedItems[itemID] = true end
  flush()
end

local function record(itemID, crafts, made)
  local s = store()
  if not (s and itemID) then return end
  local r = s[itemID]
  if type(r) ~= "table" then r = { crafts = 0, made = 0 } s[itemID] = r end
  r.crafts = (tonumber(r.crafts) or 0) + crafts
  r.made = (tonumber(r.made) or 0) + made
  changed(itemID)
end

function Y.Set(itemID, crafts, made)
  local s = store()
  if not (s and itemID) then return end
  crafts, made = tonumber(crafts), tonumber(made)
  if crafts and crafts > 0 and crafts == crafts then
    s[itemID] = { crafts = crafts, made = (made and made == made and made >= 0) and made or crafts }
  else
    s[itemID] = nil
  end
  changed(itemID)
end

------------------------------------------------------------------ learning

local function now() return GetTime and GetTime() or 0 end

-- "You create: %sx%d." -> Lua pattern with captures.
local function toPattern(fmt)
  if type(fmt) ~= "string" then return nil end
  local p = fmt:gsub("%%%d?%$?([sd])", "\001%1")       -- mark %s / %d (and %1$s)
  p = p:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")   -- escape magic characters
  p = p:gsub("\001s", "(.+)"):gsub("\001d", "(%%d+)")
  return "^" .. p .. "$"
end

local patMulti, patSingle
local function parseCreate(msg)
  patMulti = patMulti or toPattern(LOOT_ITEM_CREATED_SELF_MULTIPLE or "You create: %sx%d.")
  patSingle = patSingle or toPattern(LOOT_ITEM_CREATED_SELF or "You create: %s.")
  local link, n = msg:match(patMulti)
  if not link then link = msg:match(patSingle) n = 1 end
  if not link then return nil end
  local id = tonumber(link:match("item:(%d+)"))
  return id, tonumber(n) or 1
end

local function selectedOutput(spellID)
  -- Fallback when spell IDs and recipe IDs differ: the recipe shown in the
  -- profession window, if the spell has its name.
  local ri = ns.TradeSkill.SelectedRecipe()
  if not ri then return nil end
  local name = ns.Spells.Name(spellID)
  if name and name == ri.name then return resolveOutput(ri.recipeID) end
end

local function onCast(spellID)
  if not ns.TradeSkill.IsOpen() then return end
  local out = resolveOutput and resolveOutput(spellID)
  if not out then out = selectedOutput(spellID) end
  if not out then return end
  local t = now()
  lastCast[out] = t
  local o = orphan[out]
  orphan[out] = nil
  if o and t - o.t <= ORPHAN then
    record(out, 1, o.n)
  else
    record(out, 1, 0)
  end
end

local function onLoot(msg)
  local id, n = parseCreate(msg or "")
  if not id then return end
  local t = now()
  if lastCast[id] and t - lastCast[id] <= WINDOW then
    record(id, 0, n)
  else
    local o = orphan[id]
    if o and t - o.t <= ORPHAN then o.n = o.n + n o.t = t else orphan[id] = { n = n, t = t } end
  end
end

local started = false
function Y.StartLearning()
  if started then return end
  started = true
  ns.Events.On("CHAT_MSG_LOOT", "yield learning", function(_, msg) onLoot(msg) end)
  ns.Events.OnUnit("UNIT_SPELLCAST_SUCCEEDED", "player", "yield learning", function(_, _, _, spellID)
    onCast(spellID)
  end)
end

Y._parseCreate = parseCreate -- for offline tests
