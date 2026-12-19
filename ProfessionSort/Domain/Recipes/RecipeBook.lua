-- Profit Sort :: Domain :: Recipes :: recipe book (shopping list)
-- Account-wide cache of every recipe seen in an open profession window
-- (ProfessionSortDB.shop.recipes): output item, yield and basic reagents,
-- plus which characters know it. No hardcoded recipe data: each profession
-- has to be opened once per account. R.Expand turns queued recipes into a
-- reagent tree (craft or buy each intermediate).
local _, root = ...
root.Shop = root.Shop or {}
local ns = root.Shop -- the shopping list context's own namespace

local R = {}
ns.Recipes = R

local CHUNK = 50
local DEBOUNCE = 0.5
local MAX_DEPTH = 6

local db                 -- ProfessionSortDB.shop, set in Init
local producers          -- lazily built { [itemID] = { recipeID... } }
local failed = {}        -- [recipeID] = GetTime() of a live-fallback miss (retried later)
local RETRY = 10
local readThisSession = {} -- [recipeID]=true once its schematic was read since login
local callbacks = {}

-- /psort list perf numbers.
R.stats = { scans = 0, lastCount = 0, lastMs = 0, lastChanged = 0 }
local scanGen, scanning, dirty, pendingTimer = 0, false, false, false
local frame

local charKey, recipes, invalidate, buildProducers, liveFetch, isBasicSlot
local readSchematic, profName, flag, doScan, scheduleScan, fireScanned, entryKnownRank

------------------------------------------------------------------------ helpers

charKey = function()
  local n = UnitName and UnitName("player") or "?"
  local r = GetRealmName and GetRealmName() or "?"
  return tostring(n) .. "-" .. tostring(r)
end
R.CharKey = charKey

recipes = function()
  if not db then
    db = ns.db
  end
  if db then
    if type(db.recipes) ~= "table" then db.recipes = {} end
    return db.recipes
  end
  return {}
end

invalidate = function()
  producers = nil
end

isBasicSlot = function(slot) return root.TradeSkill.IsBasicReagentSlot(slot) end

-- Returns out, made (min), reagents, madeMax from a schematic table (or nil if unusable).
readSchematic = function(sch)
  if type(sch) ~= "table" then return nil end
  local reagents = {}
  for _, slot in ipairs(sch.reagentSlotSchematics or {}) do
    if isBasicSlot(slot) then
      local rg = slot.reagents and slot.reagents[1]
      local q = slot.quantityRequired or 0
      if rg and rg.itemID and q > 0 then
        reagents[#reagents + 1] = { rg.itemID, q }
      end
    end
  end
  local made = sch.quantityMin or 1
  if made < 1 then made = 1 end
  local madeMax = sch.quantityMax or made
  if madeMax < made then madeMax = made end
  return sch.outputItemID, made, reagents, madeMax
end

profName = function()
  local C = C_TradeSkillUI
  if C then
    for _, fn in ipairs({ "GetBaseProfessionInfo", "GetChildProfessionInfo" }) do
      if C[fn] then
        local ok, info = pcall(C[fn])
        if ok and type(info) == "table" and info.professionName and info.professionName ~= "" then
          return info.professionName
        end
      end
    end
  end
  if GetTradeSkillLine then
    local ok, n = pcall(GetTradeSkillLine)
    if ok and type(n) == "string" and n ~= "" then return n end
  end
  return nil
end

flag = function(fname)
  local C = C_TradeSkillUI
  if not (C and C[fname]) then return false end
  local ok, v = pcall(C[fname])
  return ok and v and true or false
end

------------------------------------------------------------------------ cache API

-- Live fallback: ask the client directly for a recipe we have never scanned.
local function clock() return GetTime and GetTime() or 0 end

liveFetch = function(recipeID)
  local f = failed[recipeID]
  if f and clock() - f < RETRY then return nil end
  local sch = root.TradeSkill.Schematic(recipeID)
  if not sch then failed[recipeID] = clock() return nil end
  local out, made, reagents, madeMax = readSchematic(sch)
  if #reagents == 0 and not out then failed[recipeID] = clock() return nil end
  failed[recipeID] = nil
  local info = root.TradeSkill.RecipeInfo(recipeID)
  local e = { name = (info and info.name) or ("Recipe " .. recipeID), out = out, made = made, madeMax = madeMax,
              reagents = reagents, known = {}, seen = time and time() or 0 }
  local rs = recipes()
  rs[recipeID] = e
  -- Add to the producer index instead of rebuilding it for every recipe.
  if producers and out and #reagents > 0 then
    local t = producers[out]
    if not t then t = {} producers[out] = t end
    t[#t + 1] = recipeID
  end
  return e
end

function R.Get(recipeID)
  if not recipeID then return nil end
  local e = recipes()[recipeID]
  if e then return e end
  return liveFetch(recipeID)
end

-- Output item of a cached recipe (no live lookup: used for every spell cast).
function R.OutputOf(recipeID)
  local e = recipeID and recipes()[recipeID]
  return e and e.out or nil
end

-- Average items one craft makes: schematic min/max, refined by real crafts (Yield.lua).
function R.Yield(entry)
  if not entry then return 1 end
  if not (ns.Yield and entry.out) then return math.max(1, entry.made or 1) end
  local y = ns.Yield.Get(entry.out, entry.made, entry.madeMax)
  return (y and y > 0) and y or 1
end

-- Crafts needed for qty items at an average yield (tiny epsilon so 2.0000001 stays 2).
function R.CraftsFor(qty, yield)
  if not qty or qty <= 0 then return 0 end
  return math.ceil(qty / (yield or 1) - 1e-6)
end

function R.KnownBy(entry)
  local list = {}
  if entry and entry.known then
    for k, v in pairs(entry.known) do if v then list[#list + 1] = k end end
  end
  table.sort(list)
  return list
end

buildProducers = function()
  local idx = {}
  for id, e in pairs(recipes()) do
    if type(e) == "table" and e.out and type(e.reagents) == "table" and #e.reagents > 0 then
      local t = idx[e.out]
      if not t then t = {} idx[e.out] = t end
      t[#t + 1] = id
    end
  end
  local me = charKey()
  local rs = recipes()
  local function rank(id)
    local k = rs[id].known
    if type(k) ~= "table" then return 2 end
    if k[me] then return 0 end
    if next(k) then return 1 end
    return 2
  end
  for _, t in pairs(idx) do
    table.sort(t, function(a, b)
      local ra, rb = rank(a), rank(b)
      if ra ~= rb then return ra < rb end
      return a < b
    end)
  end
  producers = idx
end

function R.ProducerOf(itemID)
  if not itemID then return nil end
  if not producers then buildProducers() end
  local t = producers[itemID]
  if t and t[1] then return t[1], recipes()[t[1]] end
  return nil
end

function R.OnScanned(cb)
  if type(cb) == "function" then callbacks[#callbacks + 1] = cb end
end

fireScanned = function()
  for _, cb in ipairs(callbacks) do ns.Try("recipes callback", cb) end
end

------------------------------------------------------------------------ scanning

-- Recipe IDs of the open profession. GetAllRecipeIDs first; if this client
-- lacks it, GetFilteredRecipeIDs, then whatever the recipe list is showing.
local function openRecipeIDs()
  local C = C_TradeSkillUI
  for _, fn in ipairs({ "GetAllRecipeIDs", "GetFilteredRecipeIDs" }) do
    if C and C[fn] then
      local ok, ids = pcall(C[fn])
      if ok and type(ids) == "table" and #ids > 0 then return ids end
    end
  end
  local ids, seen = {}, {}
  local TS = root.TradeSkill
  local sb = TS.ScrollBox()
  local dp = sb and sb.GetDataProvider and sb:GetDataProvider()
  if dp then
    ns.Try("recipe list read", TS.ForEachNode, dp, function(node)
      local _, ri = TS.NodeData(node)
      if ri and ri.recipeID and not seen[ri.recipeID] then
        seen[ri.recipeID] = true
        ids[#ids + 1] = ri.recipeID
      end
    end)
  end
  return ids
end

local function sameReagents(a, b)
  if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then return false end
  for k = 1, #a do
    local x, y = a[k], b[k]
    if type(x) ~= "table" or type(y) ~= "table" or x[1] ~= y[1] or x[2] ~= y[2] then return false end
  end
  return true
end

local function now()
  return (debugprofilestop and debugprofilestop()) or 0
end

doScan = function()
  local C = C_TradeSkillUI
  if not (C and C.GetRecipeSchematic) then return end
  local ids = openRecipeIDs()
  if #ids == 0 then return end
  local rs = recipes()
  scanGen = scanGen + 1
  local gen = scanGen
  scanning, dirty = true, false
  local prof = profName()
  local me = charKey()
  local trackKnown = not (flag("IsTradeSkillLinked") or flag("IsTradeSkillGuild") or flag("IsNPCCrafting"))
  local n, i = #ids, 1
  local changed, spent = 0, 0
  local stamp = time and time() or 0

  -- One recipe. Schematics don't change during a session, so after the first
  -- read only the cheap recipe info (learned or not) is checked again.
  local function scanOne(id)
    local e = rs[id]
    local info
    if C.GetRecipeInfo then
      local okI, inf = pcall(C.GetRecipeInfo, id)
      if okI and type(inf) == "table" then info = inf end
    end
    local isNew = false
    if not (e and readThisSession[id]) then
      local okS, sch = pcall(C.GetRecipeSchematic, id, false)
      if not (okS and type(sch) == "table") then return end
      local out, made, reagents, madeMax = readSchematic(sch)
      if not e then e = { known = {} } rs[id] = e isNew = true end
      if isNew or e.out ~= out or e.made ~= made or e.madeMax ~= madeMax or not sameReagents(e.reagents, reagents) then
        e.out, e.made, e.madeMax, e.reagents = out, made, madeMax, reagents
        changed = changed + 1
      end
      readThisSession[id] = true
    end
    if type(e.known) ~= "table" then e.known = {} end
    local name = (info and info.name) or e.name or ("Recipe " .. id)
    if e.name ~= name then e.name = name end
    if prof and e.prof ~= prof then e.prof = prof changed = changed + 1 end
    e.seen = stamp
    if trackKnown and info then
      local was = e.known[me] and true or false
      local is = info.learned and true or false
      if was ~= is then
        e.known[me] = is or nil
        changed = changed + 1
      end
    end
  end

  local function finish()
    scanning = false
    local st = R.stats
    st.scans = st.scans + 1
    st.lastCount, st.lastMs, st.lastChanged = n, spent, changed
    if changed > 0 then
      invalidate()
      fireScanned()
    end
    if dirty then dirty = false scheduleScan() end
  end

  local function step()
    if gen ~= scanGen then return end
    local t0 = now()
    local ok = ns.Try("recipe scan", function()
      local last = math.min(i + CHUNK - 1, n)
      for j = i, last do
        local id = ids[j]
        if type(id) == "number" then scanOne(id) end
      end
      i = last + 1
    end)
    spent = spent + (now() - t0)
    if not ok then
      -- Never leave the scanner stuck in "scanning": keep what we have, stop.
      i = n + 1
    end
    if i <= n then
      C_Timer.After(0, step)
    else
      finish()
    end
  end
  step()
end

scheduleScan = function()
  if scanning then dirty = true return end
  if pendingTimer then return end
  pendingTimer = true
  C_Timer.After(DEBOUNCE, function()
    pendingTimer = false
    if scanning then dirty = true return end
    if not ns.Try("recipe scan", doScan) then scanning = false end
  end)
end

-- force=true (from /psort list scan) re-reads every schematic, not just learned flags.
function R.Scan(force)
  if force then wipe(readThisSession) end
  scheduleScan()
end

-- Drop broken cache entries (bad saved data must never break the list).
local function sanitize(rs)
  local dropped = 0
  for id, e in pairs(rs) do
    if type(id) ~= "number" or type(e) ~= "table" then
      rs[id] = nil dropped = dropped + 1
    else
      if type(e.reagents) ~= "table" then e.reagents = {} end
      for k = #e.reagents, 1, -1 do
        local rg = e.reagents[k]
        if type(rg) ~= "table" or type(rg[1]) ~= "number" or type(rg[2]) ~= "number" or rg[2] <= 0 then
          table.remove(e.reagents, k)
        end
      end
      if e.out ~= nil and type(e.out) ~= "number" then e.out = nil end
      if type(e.made) ~= "number" or e.made < 1 then e.made = 1 end
      if type(e.madeMax) ~= "number" or e.madeMax < e.made then e.madeMax = e.made end
      if type(e.known) ~= "table" then e.known = {} end
      if e.name ~= nil and type(e.name) ~= "string" then e.name = nil end
      if e.prof ~= nil and type(e.prof) ~= "string" then e.prof = nil end
    end
  end
  return dropped
end

function R.Init()
  db = ns.DB()
  if db then
    if type(db.recipes) ~= "table" then db.recipes = {} end
    sanitize(db.recipes)
  end
  invalidate()
  if frame then return end
  frame = true
  -- TRADE_SKILL_LIST_UPDATE also fires after every craft and skill-up; a
  -- rescan then only re-checks "learned", so it runs only in the first few
  -- seconds after the window opens (data still arriving) or after a recipe
  -- was learned.
  local openAt, learned = -100, false
  local E = root.Events
  local function opened() openAt = clock() scheduleScan() end
  E.On("TRADE_SKILL_SHOW", "recipe scan", opened)
  E.On("TRADE_SKILL_DATA_SOURCE_CHANGED", "recipe scan", opened)
  E.On("NEW_RECIPE_LEARNED", "recipe scan", function() learned = true end)
  E.On("TRADE_SKILL_LIST_UPDATE", "recipe scan", function()
    if not (learned or clock() - openAt < 5) then return end
    learned = false
    scheduleScan()
  end)
end

------------------------------------------------------------------------ expansion

-- items: { {recipeID=, qty=}, ... }; craftSet: [itemID]=true; countFn(itemID)->have
-- See DESIGN.md for the result shape. Extras: row.qty-less; alt.kind=="buy" also has alt.qty.
function R.Expand(items, craftSet, countFn)
  craftSet = craftSet or {}
  countFn = countFn or function() return 0 end

  local demand = {}      -- itemID -> total need
  local topOrder = {}    -- top-level reagent ids in encounter order
  local haveCache = {}
  local prodCache = {}   -- itemID -> { rid, entry } or false

  local function have(id)
    local h = haveCache[id]
    if h == nil then
      local ok, v = ns.Try("item count", countFn, id)
      h = (ok and tonumber(v)) or 0
      if h < 0 then h = 0 end
      haveCache[id] = h
    end
    return h
  end
  local function producer(id)
    local p = prodCache[id]
    if p == nil then
      local rid, e = R.ProducerOf(id)
      if rid and e and e.reagents and #e.reagents > 0 then
        p = { rid, e, R.Yield(e) }
      else
        p = false
      end
      prodCache[id] = p
    end
    return p or nil
  end

  -- 1. top-level demand
  local seenTop = {}
  for _, it in ipairs(items or {}) do
    local e = R.Get(it.recipeID)
    local qty = tonumber(it.qty) or 0
    if e and qty > 0 and e.reagents then
      for _, rg in ipairs(e.reagents) do
        local id = rg[1]
        demand[id] = (demand[id] or 0) + rg[2] * qty
        if not seenTop[id] then seenTop[id] = true topOrder[#topOrder + 1] = id end
      end
    end
  end

  -- 2. candidate set: craftSet items with a producer, reachable within MAX_DEPTH
  local cand, candList, depthOf = {}, {}, {}
  local queue, qh = {}, 1
  for _, id in ipairs(topOrder) do
    if craftSet[id] and producer(id) and not cand[id] then
      cand[id] = true depthOf[id] = 0 candList[#candList + 1] = id queue[#queue + 1] = id
    end
  end
  while qh <= #queue do
    local id = queue[qh] qh = qh + 1
    if depthOf[id] < MAX_DEPTH then
      for _, rg in ipairs(producer(id)[2].reagents) do
        local c = rg[1]
        if not cand[c] and craftSet[c] and producer(c) then
          cand[c] = true depthOf[c] = depthOf[id] + 1
          candList[#candList + 1] = c queue[#queue + 1] = c
        end
      end
    end
  end
  local order = {}
  for i, id in ipairs(candList) do order[id] = i end

  -- edges parent -> child among candidates
  local kids, pars, indeg = {}, {}, {}
  for _, id in ipairs(candList) do kids[id] = {} pars[id] = {} indeg[id] = 0 end
  for _, id in ipairs(candList) do
    local seen = {}
    for _, rg in ipairs(producer(id)[2].reagents) do
      local c = rg[1]
      if cand[c] and not seen[c] then
        seen[c] = true
        kids[id][#kids[id] + 1] = c
        pars[c][#pars[c] + 1] = id
        indeg[c] = indeg[c] + 1
      end
    end
  end

  -- 3. topological processing (Kahn); cycles are broken by turning one node into a buy
  local info = {}        -- itemID -> { need, have, buy, crafts, parents, ... }
  local parentsOf = {}   -- itemID -> { parent itemIDs } (crafted parents with crafts>0)
  local processed, procOrder, cycleBroken = {}, {}, {}
  local ready = {}
  for _, id in ipairs(candList) do if indeg[id] == 0 then ready[#ready + 1] = id end end
  local remaining = #candList

  local function removeNode(id)  -- node leaves the graph (processed or broken)
    for _, c in ipairs(kids[id]) do
      indeg[c] = indeg[c] - 1
      if indeg[c] == 0 and not processed[c] and not cycleBroken[c] then ready[#ready + 1] = c end
    end
  end

  while remaining > 0 do
    if #ready == 0 then
      -- all remaining nodes sit on or below a cycle: walk parents back until one repeats
      local start
      for _, id in ipairs(candList) do
        if not processed[id] and not cycleBroken[id] then start = id break end
      end
      if not start then break end -- bookkeeping drifted; stop rather than loop
      local walk, pos, cur = {}, {}, start
      while cur and not pos[cur] do
        walk[#walk + 1] = cur pos[cur] = #walk
        local nxt
        for _, p in ipairs(pars[cur]) do
          if not processed[p] and not cycleBroken[p] then nxt = p break end
        end
        cur = nxt
      end
      local pick = cur or start
      for k = pos[pick] or 1, #walk do
        if order[walk[k]] > order[pick] then pick = walk[k] end
      end
      cycleBroken[pick] = true
      remaining = remaining - 1
      removeNode(pick)
    else
      local id = table.remove(ready, 1)
      if not processed[id] and not cycleBroken[id] then
        processed[id] = true
        remaining = remaining - 1
        procOrder[#procOrder + 1] = id
        local need = demand[id] or 0
        local h = math.min(have(id), need)
        local rem = need - h
        local pr = producer(id)
        local made = pr[3]
        local crafts = R.CraftsFor(rem, made)
        info[id] = { need = need, have = h, buy = 0, crafts = crafts, crafting = true, rem = rem }
        if crafts > 0 then
          for _, rg in ipairs(pr[2].reagents) do
            demand[rg[1]] = (demand[rg[1]] or 0) + rg[2] * crafts
            local ps = parentsOf[rg[1]]
            if not ps then ps = {} parentsOf[rg[1]] = ps end
            local dup
            for _, x in ipairs(ps) do if x == id then dup = true break end end
            if not dup then ps[#ps + 1] = id end
          end
        end
        removeNode(id)
      end
    end
  end

  -- 4. non-crafted items (including cycle breaks): plain buy
  for id, need in pairs(demand) do
    if not info[id] then
      local h = math.min(have(id), need)
      info[id] = { need = need, have = h, buy = need - h, rem = need - h }
    end
  end

  -- 5. rows: depth-first under the first top-level reagent that needed each item
  local rows, emitted = {}, {}
  local function emit(id, depth)
    if emitted[id] then return end
    local d = info[id]
    if not d or d.need <= 0 then return end
    emitted[id] = true
    local pr = producer(id)
    local craftable = pr and not cycleBroken[id] and true or false
    local row = {
      itemID = id, depth = depth, need = d.need, have = d.have, buy = d.buy,
      crafts = d.crafting and d.crafts or nil,
      craftable = craftable, crafting = d.crafting and true or false,
      producer = craftable and pr[1] or nil, made = craftable and pr[3] or 1,
      parents = parentsOf[id] or {},
    }
    if craftable then
      if d.crafting then
        if d.rem > 0 then
          row.alt = { kind = "buy", qty = d.rem, raw = { { id, d.rem } } }
        end
      elseif d.rem > 0 then
        local crafts = R.CraftsFor(d.rem, pr[3])
        local raw = {}
        for _, rg in ipairs(pr[2].reagents) do raw[#raw + 1] = { rg[1], rg[2] * crafts } end
        row.alt = { kind = "craft", crafts = crafts, raw = raw }
      end
    end
    rows[#rows + 1] = row
    if d.crafting and d.crafts > 0 then
      for _, rg in ipairs(producer(id)[2].reagents) do emit(rg[1], depth + 1) end
    end
  end
  for _, id in ipairs(topOrder) do emit(id, 0) end

  -- 6. outputs
  local buy, buyIdx = {}, {}
  for _, row in ipairs(rows) do
    if row.buy > 0 and not buyIdx[row.itemID] then
      buyIdx[row.itemID] = true
      buy[#buy + 1] = { row.itemID, row.buy }
    end
  end
  local subcrafts = {}
  for k = #procOrder, 1, -1 do   -- children first: the order you would craft them
    local id = procOrder[k]
    local d = info[id]
    if d.crafts > 0 then subcrafts[#subcrafts + 1] = { producer(id)[1], d.crafts, id } end
  end

  return { rows = rows, buy = buy, subcrafts = subcrafts }
end
