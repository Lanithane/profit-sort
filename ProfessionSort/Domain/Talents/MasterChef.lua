-- Profit Sort :: Domain :: Talents :: Master Chef
-- The Cooking profit columns follow the WoW Forever Legacy talent "Master
-- Chef" (Professions tree, 5 ranks, +10% chance per rank to make an extra
-- result). Multiplier = 1 + 0.1 x rank; rank 0 hides the Cooking columns.
--
-- Where the rank comes from, best first:
--   1. /psort chef <0-5> (db.chefRankOverride)
--   2. The rank shown when hovering the talent in the Legacy Tree tooltip
--      ("Rank N/5", remembered in db.chefRankSeen)
--   3. The talent tree node itself (C_Traits), found once and remembered
--      in db.chefNode so later checks read one node
--   4. The spell is known -> 5/5 assumed (its text says 30% at every rank)
local _, ns = ...

local M = {}
ns.MasterChef = M

local CHEF = ns.GameData.CHEF
M.stats = { scans = 0, nodeReads = 0 }

local rank, how          -- detected this session (nil = not checked yet)
local scannedThisSession = false

local function chefName()
  return ns.Spells.Name(CHEF.spellID) or CHEF.englishName
end

local function build()
  return GetBuildInfo and select(4, GetBuildInfo()) or 0
end

local function traitsAPI()
  return C_Traits and C_Traits.GetConfigInfo and C_Traits.GetTreeNodes and C_Traits.GetNodeInfo
end

-- Does this trait entry belong to Master Chef? Known entry IDs are a fast
-- path; otherwise compare the entry's spell with the Master Chef spell.
local function isChefEntry(configID, entryID)
  if CHEF.entryIDs[entryID] then return true end
  if not (C_Traits.GetEntryInfo and C_Traits.GetDefinitionInfo) then return false end
  local ok, e = pcall(C_Traits.GetEntryInfo, configID, entryID)
  if not (ok and type(e) == "table" and e.definitionID) then return false end
  local okD, d = pcall(C_Traits.GetDefinitionInfo, e.definitionID)
  return okD and type(d) == "table" and d.spellID == CHEF.spellID
end

local function nodeRank(configID, nodeID)
  M.stats.nodeReads = M.stats.nodeReads + 1
  local ok, node = pcall(C_Traits.GetNodeInfo, configID, nodeID)
  if not (ok and type(node) == "table") then return nil end
  for _, e in ipairs(node.entryIDs or {}) do
    if isChefEntry(configID, e) then
      local r = node.activeRank or node.currentRank or node.ranksPurchased
      if type(r) == "number" then return math.max(0, math.min(CHEF.maxRank, r)) end
    end
  end
end

local function configIDs()
  local ids, seen = {}, {}
  local function add(id)
    if type(id) == "number" and id > 0 and not seen[id] then seen[id] = true ids[#ids + 1] = id end
  end
  if C_ClassTalents and C_ClassTalents.GetActiveConfigID then add(select(2, pcall(C_ClassTalents.GetActiveConfigID))) end
  if C_Traits.GetConfigIDBySystemID then
    for sys = 1, 100 do
      local ok, id = pcall(C_Traits.GetConfigIDBySystemID, sys)
      if ok then add(id) end
    end
  end
  if C_Traits.GetConfigIDByTreeID then
    for tree = 1, 1500 do
      local ok, id = pcall(C_Traits.GetConfigIDByTreeID, tree)
      if ok then add(id) end
    end
  end
  return ids
end

-- Full search of every reachable talent tree (expensive: runs at most once
-- per session, and only when the remembered node can't be read).
local function scan()
  M.stats.scans = M.stats.scans + 1
  scannedThisSession = true
  for _, configID in ipairs(configIDs()) do
    local ok, info = pcall(C_Traits.GetConfigInfo, configID)
    for _, treeID in ipairs(ok and info and info.treeIDs or {}) do
      local okN, nodes = pcall(C_Traits.GetTreeNodes, treeID)
      for _, nodeID in ipairs(okN and nodes or {}) do
        local r = nodeRank(configID, nodeID)
        if r then
          if ns.db then ns.db.chefNode = { build = build(), configID = configID, nodeID = nodeID } end
          return r, "Legacy talent node " .. nodeID .. " (config " .. configID .. ")"
        end
      end
    end
  end
end

local function treeRank()
  if not traitsAPI() then return nil end
  local n = ns.db and ns.db.chefNode
  if n and n.build == build() and type(n.configID) == "number" and type(n.nodeID) == "number" then
    local r = nodeRank(n.configID, n.nodeID)
    if r then return r, "Legacy talent node " .. n.nodeID .. " (remembered)" end
  end
  if scannedThisSession then return nil end
  return scan()
end

local ASSUMED = "(assumed 5/5; hover Master Chef in the Legacy Tree to confirm)"

local function isChefSpell(id, name)
  return id == CHEF.spellID or name == chefName() or name == CHEF.englishName
end

-- Returns rank (0-5) and a short note on where it came from.
function M.Detect()
  local okT, r, where = pcall(treeRank)
  if okT and r then return r, where end
  local ids = {}
  for id = CHEF.spellID - CHEF.spellSpan, CHEF.spellID + CHEF.spellSpan do
    if ns.Spells.IsKnown(id) and isChefSpell(id, ns.Spells.Name(id)) then ids[#ids + 1] = id end
  end
  M.seen = (#ids > 0) and table.concat(ids, ", ") or "none"
  if #ids > 0 then return CHEF.maxRank, "spell " .. ids[1] .. " known " .. ASSUMED end
  for i = 1, 80 do
    local a
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
      local ok, d = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
      a = ok and d or nil
    elseif UnitBuff then
      local name, _, _, _, _, _, _, _, _, sid = UnitBuff("player", i)
      a = name and { name = name, spellId = sid } or nil
    end
    if not a then break end
    if isChefSpell(a.spellId, a.name) then
      return CHEF.maxRank, "aura " .. tostring(a.spellId) .. " " .. ASSUMED
    end
  end
  return 0, "not found"
end

function M.Rank()
  local o = ns.db and tonumber(ns.db.chefRankOverride)
  if o then return o, "set by /psort chef" end
  local seen = ns.db and tonumber(ns.db.chefRankSeen)
  if seen then return seen, "Legacy Tree tooltip" end
  if rank == nil then rank, how = M.Detect() end
  return rank, how
end

-- Items per craft the Cooking profit columns assume (1.0 to 1.5).
function M.Multiplier()
  return 1 + (CHEF.pctPerRank / 100) * (M.Rank() or 0)
end

local function announce()
  ns.Events.Send("MULTIPLIER_CHANGED")
end

-- Forget the detected rank and check again; tell listeners if it changed.
function M.Recheck()
  local before = M.Multiplier()
  rank = nil
  if M.Multiplier() ~= before then announce() end
end

-- /psort chef auto: search the tree again even if it was searched this session.
function M.Rescan()
  scannedThisSession = false
  if ns.db then ns.db.chefNode = nil end
  M.Recheck()
end

-- Watch tooltips for "Master Chef" + "Rank N/5" (hovering the talent in
-- the Legacy Tree) and remember N.
local function readTooltip(tt)
  if not (ns.db and tt and tt.NumLines) then return end
  local first = ns.ScanTooltip.Line(tt, 1)
  if not (first and (first == chefName() or first == CHEF.englishName)) then return end
  for i = 2, math.min(4, tt:NumLines() or 0) do
    local text = ns.ScanTooltip.Line(tt, i)
    local r = tonumber(text and text:match("(%d)%s*/%s*" .. CHEF.maxRank))
    if r and r >= 0 and r <= CHEF.maxRank then
      if ns.db.chefRankSeen ~= r then
        ns.db.chefRankSeen = r
        rank = nil
        announce()
      end
      return
    end
  end
end

function M.Init()
  -- Spell/trait tooltips through the tooltip data processor when the client
  -- has it. Until the rank has been seen once, also every named GameTooltip
  -- (the Legacy Tree may use its own tooltip); after that, no extra hooks.
  local TDP = rawget(_G, "TooltipDataProcessor")
  local types = Enum and Enum.TooltipDataType
  if TDP and TDP.AddTooltipPostCall and types then
    for _, t in ipairs({ types.Spell, types.Trait }) do
      if t then pcall(TDP.AddTooltipPostCall, t, function(tt) pcall(readTooltip, tt) end) end
    end
  end
  if not (ns.db and ns.db.chefRankSeen) then
    ns.ScanTooltip.WatchAll(function(tt) if not ns.db.chefRankSeen then readTooltip(tt) end end)
  end

  local queueCheck = ns.Debounce(1, "Master Chef check", M.Recheck)
  for _, e in ipairs({ "TRAIT_CONFIG_UPDATED", "TRAIT_NODE_CHANGED", "LEARNED_SPELL_IN_TAB", "TRADE_SKILL_SHOW" }) do
    ns.Events.On(e, "Master Chef check", queueCheck)
  end
end
