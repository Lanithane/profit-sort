-- Profit Sort :: Kernel :: game events and the internal message bus
-- One frame listens to every game event the addon needs; handlers register
-- by name and always run protected. Bounded contexts talk to each other
-- through messages (ns.Events.Send / Listen) instead of calling into each
-- other's internals, e.g. Pricing sends "PRICES_CHANGED" and the application
-- layer decides when to redraw.
--
-- Messages in use:
--   VIEW_CHANGED (invalidatePrices)   a setting, sort or filter changed -> refresh now
--   PRICES_CHANGED (invalidate)       new price data; invalidate=false: only item info arrived
--   MULTIPLIER_CHANGED ()             Master Chef rank changed (Cooking columns relabel)
--   ITEM_INFO_RECEIVED (itemID)       item data arrived (Adapters/Blizzard/Items.lua)
--   YIELD_CHANGED ()                  a learned yield changed
--   PROFESSION_OPENED / PROFESSION_CLOSED / PROFESSION_CHANGED
local _, ns = ...

local E = {}
ns.Events = E

local frame = CreateFrame("Frame")
local handlers = {}   -- [event] = { { where, fn }, ... }

-- Register fn for a game event. Returns false if this client doesn't know the
-- event (future-proof: a removed event just disables that one feature).
function E.On(event, where, fn)
  local list = handlers[event]
  if not list then
    local ok = pcall(frame.RegisterEvent, frame, event)
    if not ok then return false end
    list = {}
    handlers[event] = list
  end
  list[#list + 1] = { where, fn }
  return true
end

frame:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if not list then return end
  for i = 1, #list do
    local h = list[i]
    ns.Safe(h[1], h[2], event, ...)
  end
end)

-- Unit events get their own frame so we only hear about one unit
-- (UNIT_SPELLCAST_SUCCEEDED for every raid member is a lot of calls).
function E.OnUnit(event, unit, where, fn)
  local f = CreateFrame("Frame")
  local ok = pcall(f.RegisterUnitEvent, f, event, unit)
  if not ok then ok = pcall(f.RegisterEvent, f, event) end
  if not ok then return false end
  f:SetScript("OnEvent", function(_, ev, u, ...)
    if u == unit then ns.Safe(where, fn, ev, u, ...) end
  end)
  return true
end

-- Internal messages. Listeners run in registration order, protected.
local listeners = {}  -- [message] = { { where, fn }, ... }

function E.Listen(msg, where, fn)
  local list = listeners[msg]
  if not list then list = {} listeners[msg] = list end
  list[#list + 1] = { where, fn }
end

function E.Send(msg, ...)
  local list = listeners[msg]
  if not list then return end
  for i = 1, #list do
    local h = list[i]
    ns.Safe(h[1], h[2], ...)
  end
end

-- For offline tests and /psort diagnostics.
function E.Fire(event, ...)
  local list = handlers[event]
  if not list then return end
  for i = 1, #list do ns.Safe(list[i][1], list[i][2], event, ...) end
end
