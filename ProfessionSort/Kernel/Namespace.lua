-- Profit Sort :: Kernel :: namespace
-- Shared kernel, loaded first. Everything in the addon hangs off the private
-- namespace table `ns` that WoW passes to every file listed in the TOC; the
-- addon creates no globals except its SavedVariables and slash commands.
--
-- Layout (see README.md):
--   Kernel/        namespace, errors, events + message bus, scheduler, formatting, text window
--   Adapters/      the only code that talks to Blizzard, Auctionator and TSM APIs
--   Domain/        pricing, recipes + yield, talents, catalog (columns, filters, sort, view state), shopping list
--   Application/   saved variables + migrations, settings + refresh, slash commands
--   UI/            frames: recipe list, detail pane, menus, window, shopping list window, diagnostics
local ADDON, ns = ...

ns.ADDON = ADDON
ns.CALLER = "ProfessionSort" -- caller ID passed to Auctionator's public API
ns.NAME = "Profit Sort"

-- One version for the whole addon, read from the TOC.
ns.VERSION = "?"
do
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  if get then
    local ok, v = pcall(get, ADDON, "Version")
    if ok and type(v) == "string" and v ~= "" then ns.VERSION = v end
  end
end

function ns.Print(msg)
  print("|cff33ff99Profit Sort|r: " .. tostring(msg))
end

-- Deep copy of plain data (saved-variable values).
function ns.Copy(v)
  if type(v) ~= "table" then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = ns.Copy(x) end
  return t
end

-- Milliseconds, high resolution when the client has it.
function ns.Now()
  return debugprofilestop and debugprofilestop() or 0
end
