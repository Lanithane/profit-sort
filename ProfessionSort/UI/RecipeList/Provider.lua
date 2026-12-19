-- Profit Sort :: UI :: recipe list provider
-- Blizzard rebuilds the recipe list's data provider whenever its filters or
-- search change. We hook that, remember Blizzard's provider, and (when a
-- sort or filter is on) hand the ScrollBox our own sorted/filtered copy in
-- one step. Rule (0.8.1): never put a comparator on Blizzard's provider for
-- the normal path; building our own and setting it once is what keeps big
-- professions from freezing. Order and filter rules: Domain/Catalog/Sorter.lua.
local _, ns = ...

local P = {}
ns.RecipeList = P

local TS = ns.TradeSkill
local Sorter = ns.Sorter

local guard = false     -- true while we set a provider ourselves
local blizzProvider     -- Blizzard's own provider for the current list
local ourProvider       -- the last provider we built and set

-- Per-node / per-provider state kept here (weak keys), never as fields on
-- Blizzard's objects.
local order = setmetatable({}, { __mode = "k" })     -- [node] = original position
local stamped = setmetatable({}, { __mode = "k" })   -- [provider] = true once numbered
local sortedInPlace = setmetatable({}, { __mode = "k" })

local function stamp(dp)
  local i = 0
  TS.ForEachNode(dp, function(node)
    i = i + 1
    order[node] = i
  end)
  stamped[dp] = true
end

local function nodeLess(a, b)
  return Sorter.Less(a:GetData(), order[a] or 0, b:GetData(), order[b] or 0)
end

-- Fallback only: sort Blizzard's tree in place.
local function applyInPlace(dp)
  if not dp.SetSortComparator then return false end
  local k = Sorter.ActiveKey() or Sorter.CurrentKey()
  if k == "default" and not sortedInPlace[dp] then return true end
  sortedInPlace[dp] = k ~= "default" or nil
  local ok = pcall(dp.SetSortComparator, dp, nodeLess, true)
  if ok and dp.Sort then pcall(dp.Sort, dp) end
  if dp.Invalidate then pcall(dp.Invalidate, dp) end
  return ok
end

local function buildFlat(dp)
  local flat = TS.NewTreeProvider()
  if not flat then return nil end
  local list, seen = {}, {}
  TS.ForEachNode(dp, function(node)
    local d, ri = TS.NodeData(node)
    if ri and ri.recipeID and not seen[ri.recipeID] and Sorter.Passes(d) then
      seen[ri.recipeID] = true
      list[#list + 1] = { data = d, order = order[node] or #list }
    end
  end)
  table.sort(list, function(a, b) return Sorter.Less(a.data, a.order, b.data, b.order) end)
  for _, e in ipairs(list) do flat:Insert(e.data) end
  return flat
end

-- Copy of Blizzard's tree with filters applied and each level sorted.
-- Categories left with no recipes are dropped.
local function buildTree(dp)
  if not dp.GetRootNode then return nil end
  local tree = TS.NewTreeProvider()
  if not tree then return nil end

  local function collect(node)
    local kept = {}
    for _, child in ipairs(TS.ChildNodes(node)) do
      local d, ri = TS.NodeData(child)
      if ri then
        if Sorter.Passes(d) then kept[#kept + 1] = { data = d, order = order[child] or 0, kids = {} } end
      else
        local kids, anyRecipe = collect(child)
        if anyRecipe then
          kept[#kept + 1] = { data = d, order = order[child] or 0, kids = kids,
            collapsed = child.IsCollapsed and child:IsCollapsed() }
        end
      end
    end
    table.sort(kept, function(a, b) return Sorter.Less(a.data, a.order, b.data, b.order) end)
    local any = false
    for _, e in ipairs(kept) do
      if e.data and e.data.recipeInfo or #e.kids > 0 then any = true break end
    end
    return kept, any
  end

  local function insert(parent, entries)
    for _, e in ipairs(entries) do
      local n = parent:Insert(e.data)
      if n and #e.kids > 0 then
        insert(n, e.kids)
        if e.collapsed and n.SetCollapsed then pcall(n.SetCollapsed, n, true) end
      end
    end
  end

  insert(tree, (collect(dp:GetRootNode())))
  return tree
end

local function setProvider(scrollBox, dp)
  guard = true
  local retain = ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition
  local ok, err = pcall(scrollBox.SetDataProvider, scrollBox, dp, retain)
  guard = false
  if ok and dp ~= blizzProvider then ourProvider = dp end
  return ok, err
end

local function reselectCurrent()
  local list = TS.RecipeList()
  local ri = TS.SelectedRecipe()
  if ri and list and list.SelectRecipe then pcall(list.SelectRecipe, list, ri, false) end
end

-- If building our list fails, put Blizzard's own list back so the player
-- never ends up with an empty or half-built recipe list.
local function restoreBlizzard()
  local sb = TS.ScrollBox()
  if sb and blizzProvider and sb:GetDataProvider() ~= blizzProvider then
    setProvider(sb, blizzProvider)
  end
end

local function listIDs()
  local ids, seen = {}, {}
  TS.ForEachNode(blizzProvider, function(node)
    local _, ri = TS.NodeData(node)
    if ri and ri.recipeID and not seen[ri.recipeID] then
      seen[ri.recipeID] = true
      ids[#ids + 1] = ri.recipeID
    end
  end)
  return ids
end

-- Swaps in a built provider; on failure logs it and puts Blizzard's back.
local function swapIn(sb, built, what)
  local ok, err = setProvider(sb, built)
  if ok then reselectCurrent() return true end
  ns.ReportError("recipe list", "couldn't set the " .. what .. ": " .. tostring(err))
  setProvider(sb, blizzProvider)
  return false
end

local function applyImpl()
  local sb = TS.ScrollBox()
  local dp = blizzProvider
  if not (sb and dp) then return end
  local k = Sorter.ActiveKey()

  -- Default order, no filters, Blizzard's list untouched: nothing to do.
  if k == "default" and not Sorter.FiltersOn() and sb:GetDataProvider() == dp and not sortedInPlace[dp] then
    Sorter.StopWarming()
    return
  end
  if not stamped[dp] then stamp(dp) end

  -- Not every value is cached yet: keep showing the list as it is and finish
  -- looking prices up over the next frames (Warm calls Apply again).
  if not Sorter.Warm(dp, k, listIDs, function() ns.Safe("sort", P.Apply) end) then return end

  local grouped = k == "default" or (ns.db and ns.db.keepCategories)
  if Sorter.FiltersOn() then
    local built = grouped and buildTree(dp) or buildFlat(dp)
    if built and swapIn(sb, built, "filtered list") then return end
  end

  if grouped then
    if k ~= "default" then
      local built = buildTree(dp)
      if built and swapIn(sb, built, "sorted list") then return end
    end
    if sb:GetDataProvider() ~= dp then
      setProvider(sb, dp)
      reselectCurrent()
    end
    applyInPlace(dp)
  else
    local flat = buildFlat(dp)
    if not (flat and swapIn(sb, flat, "flat list")) then applyInPlace(dp) end
  end
end

local applying = false
function P.Apply()
  if applying then return end -- re-entered from a provider change we made
  applying = true
  Sorter.Begin()
  local ok, err = pcall(applyImpl)
  Sorter.End()
  applying = false
  if not ok then
    Sorter.StopWarming()
    pcall(restoreBlizzard)
    error(err, 0)
  end
end

local function onBlizzardProvider(dp)
  if guard then return end
  blizzProvider = dp
  local t = ns.Now()
  ns.Safe("sort", P.Apply)
  ns.Perf("sort on list rebuild", ns.Now() - t)
end

-- Watchdog: if Blizzard ever changes the list without going through
-- SetDataProvider (or the hook stops firing), notice on the next list update.
local watchdogWarned = false
local function watchdog()
  local sb = TS.ScrollBox()
  local cur = sb and sb.GetDataProvider and sb:GetDataProvider()
  if cur and cur ~= blizzProvider and cur ~= ourProvider then
    if blizzProvider and not watchdogWarned then
      watchdogWarned = true
      ns.ReportError("recipe list", "list changed without the provider hook firing; re-applying sort", nil, true)
    end
    onBlizzardProvider(cur)
  end
end

function P.Attach()
  local sb = TS.ScrollBox()
  if not sb or P.attached then return end
  P.attached = true
  hooksecurefunc(sb, "SetDataProvider", function(_, dp) onBlizzardProvider(dp) end)
  if sb.GetDataProvider and sb:GetDataProvider() then
    blizzProvider = sb:GetDataProvider()
    ns.Safe("sort", P.Apply)
  end
  local queueWatch = ns.Debounce(0.1, "recipe list watchdog", watchdog)
  ns.Events.On("TRADE_SKILL_LIST_UPDATE", "recipe list watchdog", queueWatch)
  ns.Events.Listen("PROFESSION_OPENED", "recipe list watchdog", queueWatch)
end

function P.HasList() return blizzProvider ~= nil end

-- Lists every recipe in the current (Blizzard-filtered) list that our
-- filters hide, with the use level and rarity we read for it.
function P.ReportHidden()
  local dp = blizzProvider
  if not dp then ns.Print("open a profession first") return end
  local rows, seen = {}, {}
  Sorter.Begin()
  local okWalk, errWalk = pcall(TS.ForEachNode, dp, function(node)
    local d, ri = TS.NodeData(node)
    if ri and ri.recipeID and not seen[ri.recipeID] then
      seen[ri.recipeID] = true
      if not Sorter.Passes(d) then
        local lv = ns.Profit.UseLevel(ri.recipeID)
        local q = ns.Profit.Quality(ri.recipeID)
        local qName = type(q) == "number" and (_G["ITEM_QUALITY" .. q .. "_DESC"] or ("quality " .. q)) or "?"
        local why = lv == false and "makes no item" or ("use level " .. tostring(lv) .. ", " .. qName)
        rows[#rows + 1] = { lv = type(lv) == "number" and lv or -1, text = tostring(ri.name or "?") .. "  --  " .. why }
      end
    end
  end)
  Sorter.End()
  if not okWalk then error(errWalk, 0) end
  table.sort(rows, function(a, b) if a.lv ~= b.lv then return a.lv > b.lv end return a.text < b.text end)
  local out = { "Filters (use level " .. ns.Filters.LevelRangeText() .. ") are hiding " .. #rows .. " recipe(s):", "" }
  for _, r in ipairs(rows) do out[#out + 1] = r.text end
  ns.ShowTextWindow(table.concat(out, "\n"), "Profit Sort: hidden by filters")
end
