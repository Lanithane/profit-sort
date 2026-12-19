-- Profit Sort :: Kernel :: game data
-- Every hardcoded game ID and default lives here, so a WoW Forever patch that
-- changes one is a one-line fix.
local _, ns = ...

ns.GameData = {
  -- Master Chef (WoW Forever Legacy talent, Professions tree): +10% chance per
  -- rank to make an extra result. One spell at every rank; the rank lives in
  -- the Legacy talent tree (trait entries below, used as a fast path).
  CHEF = {
    spellID = 1225457,
    spellSpan = 10,                 -- nearby IDs checked when the exact one isn't known
    entryIDs = { [135544] = true, [141613] = true },
    maxRank = 5,
    pctPerRank = 10,
    englishName = "Master Chef",    -- fallback only; the real name comes from the spell
  },
  COOKING = { skillLineID = 185, spellID = 2550 },

  -- TSM price strings (defaults; players can change value and mats with /psort tsm).
  TSM = {
    value = "DBMarket",
    mats = "first(VendorBuy, MatPrice, DBMinBuyout, DBMarket)",
    saleRate = "DBRegionSaleRate",
    soldPerDay = "DBRegionSoldPerDay",
  },

  -- Item qualities shown in the Rarity filter (fallback names and colors).
  QUALITY_FALLBACK = {
    [0] = { "Poor", "ff9d9d9d" }, [1] = { "Common", "ffffffff" }, [2] = { "Uncommon", "ff1eff00" },
    [3] = { "Rare", "ff0070dd" }, [4] = { "Epic", "ffa335ee" }, [5] = { "Legendary", "ffff8000" },
  },

  -- Bounds for numbers typed by the player or read from saved data.
  LIMITS = {
    minSoldPerDay = 100000,
    yieldCount = 1000000,
    shopQty = 9999,
  },
}

-- Qualities the Rarity filter offers: Poor..Epic, plus Legendary if the
-- client's Enum knows it.
function ns.GameData.Qualities()
  local q = { 0, 1, 2, 3, 4 }
  local E = Enum and Enum.ItemQuality
  if E and E.Legendary then q[#q + 1] = E.Legendary end
  return q
end
