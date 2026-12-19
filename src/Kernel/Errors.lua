-- Profit Sort :: Kernel :: error capture
-- Every hook, timer and event handler runs through ns.Safe (or SafeQuiet on
-- per-row / per-recipe hot paths), so one bad recipe or a Blizzard change
-- can't throw Lua errors at the player or stop the rest of the addon.
-- All failures land in one log: /psort errors (copyable, with versions).
-- Rule: no bare pcall outside Adapters/ (which may pcall a game or addon API
-- to turn a missing function into nil).
local _, ns = ...

local MAX_ERRORS = 30
local MAX_MSG = 500          -- keep one runaway message from filling the log
local CHAT_PER_MINUTE = 5    -- chat lines announcing new errors, at most
local SAVED_ERRORS = 10      -- kept in ProfessionSortDB.lastErrors for the next session

ns.errors = {}               -- newest last: { where, msg, stack, count, time }
local errorIndex = {}        -- [where .. msg] = entry
local announced = {}         -- [where .. msg] = true once printed in chat
local chatWindowStart, chatCount = 0, 0

local function now() return time and time() or 0 end

local function handler(err)
  local stack = debugstack and debugstack(2, 8, 0)
    or (debug and debug.traceback and debug.traceback("", 2)) or ""
  return { msg = tostring(err), stack = stack }
end

local function announce(key, where, msg)
  if announced[key] then return end
  local t = now()
  if t - chatWindowStart >= 60 then chatWindowStart, chatCount = t, 0 end
  if chatCount >= CHAT_PER_MINUTE then return end
  chatCount = chatCount + 1
  announced[key] = true
  ns.Print("|cffff4040" .. where .. " error:|r " .. msg:gsub("|", "||")
    .. "  |cffa0a0a0(/psort errors for details)|r")
end

-- quiet = log only, never print (hot paths such as column values per row).
function ns.ReportError(where, err, stack, quiet)
  where = tostring(where or "?")
  local msg = tostring(err)
  if #msg > MAX_MSG then msg = msg:sub(1, MAX_MSG) .. "..." end
  local key = where .. "\0" .. msg
  local e = errorIndex[key]
  if e then
    e.count = e.count + 1
    e.time = now()
  else
    e = { where = where, msg = msg, stack = stack, count = 1, time = now() }
    errorIndex[key] = e
    ns.errors[#ns.errors + 1] = e
    if #ns.errors > MAX_ERRORS then
      local old = table.remove(ns.errors, 1)
      errorIndex[old.where .. "\0" .. old.msg] = nil
    end
    -- Players who use BugSack/BugGrabber see it there as well.
    local bg = rawget(_G, "BugGrabber")
    if bg and geterrorhandler then pcall(geterrorhandler(), "Profit Sort [" .. where .. "]: " .. msg) end
  end
  if not quiet then announce(key, where, msg) end
end

-- xpcall with arguments (WoW supports it; plain Lua 5.1 does not). Checked
-- once so the hot path doesn't build a closure and an args table per call.
local xpcallArgs = select(2, xpcall(function(a) return a end, handler, true)) == true

local function report(where, info, quiet)
  if type(info) == "table" then
    ns.ReportError(where, info.msg, info.stack, quiet)
  else
    ns.ReportError(where, info, nil, quiet)
  end
end

local function finish(where, quiet, ok, ...)
  if ok then return true, ... end
  report(where, (...), quiet)
  return false
end

local function run(where, quiet, fn, ...)
  if type(fn) ~= "function" then return false end
  if xpcallArgs then return finish(where, quiet, xpcall(fn, handler, ...)) end
  local n, args = select("#", ...), { ... }
  if n == 0 then return finish(where, quiet, xpcall(fn, handler)) end
  return finish(where, quiet, xpcall(function() return fn(unpack(args, 1, n)) end, handler))
end

-- Runs fn(...) protected. Returns true plus fn's results, or false on error
-- (already reported).
function ns.Safe(where, fn, ...) return run(where, false, fn, ...) end
function ns.SafeQuiet(where, fn, ...) return run(where, true, fn, ...) end

-- Protected versions of fn, for hooks and timers. Return fn's first result.
function ns.Wrap(where, fn)
  return function(...) return select(2, run(where, false, fn, ...)) end
end
function ns.WrapQuiet(where, fn)
  return function(...) return select(2, run(where, true, fn, ...)) end
end

-- C_Timer.After with the callback protected.
function ns.After(delay, where, fn)
  if not (C_Timer and C_Timer.After) then return end
  C_Timer.After(delay, function() run(where, false, fn) end)
end

-- OnUpdate scripts run every frame: one error would show Blizzard's error
-- popup every frame. This removes the script after its first error and
-- calls onError (e.g. to reset drag state).
function ns.SafeOnUpdate(frame, where, fn, onError)
  if not fn then frame:SetScript("OnUpdate", nil) return end
  frame:SetScript("OnUpdate", function(self, elapsed)
    if not run(where, false, fn, self, elapsed) then
      self:SetScript("OnUpdate", nil)
      if onError then pcall(onError, self) end
    end
  end)
end

-- Header for bug reports: versions of everything that matters.
function ns.VersionLine()
  local build = GetBuildInfo and select(4, GetBuildInfo()) or "?"
  local function addonVersion(name)
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    if not (get and loaded) then return "?" end
    local okL, isLoaded = pcall(loaded, name)
    if not (okL and isLoaded) then return "none" end
    local ok, v = pcall(get, name, "Version")
    return ok and tostring(v or "?") or "?"
  end
  local db = ns.db or {}
  return ("Profit Sort %s | WoW %s | Auctionator %s | TSM %s | source=%s sort=%s"):format(
    ns.VERSION, tostring(build), addonVersion("Auctionator"), addonVersion("TradeSkillMaster"),
    tostring(db.source), tostring(db.sortKey))
end

-- Keep the last few errors for the next session (players /reload right
-- after a problem, which used to lose the log). Called at logout.
function ns.SaveErrors(db)
  if type(db) ~= "table" then return end
  local out = {}
  for i = math.max(1, #ns.errors - SAVED_ERRORS + 1), #ns.errors do
    local e = ns.errors[i]
    out[#out + 1] = { where = e.where, msg = e.msg, count = e.count, time = e.time,
      stack = e.stack and e.stack:match("[^\n]+") or nil }
  end
  db.lastErrors = #out > 0 and out or nil
end

function ns.ErrorReport()
  local prev = ns.db and type(ns.db.lastErrors) == "table" and ns.db.lastErrors or nil
  if #ns.errors == 0 and not prev then return nil end
  local out = { ns.VersionLine(), "" }
  if ns.loadFailed then out[#out + 1] = "LOAD FAILED: some features are off this session." out[#out + 1] = "" end
  out[#out + 1] = ("Errors since /reload (%d kinds, newest last):"):format(#ns.errors)
  out[#out + 1] = ""
  for i, e in ipairs(ns.errors) do
    out[#out + 1] = ("%d. [%s] x%d  %s"):format(i, e.where, e.count, e.msg)
    if e.stack and e.stack ~= "" then
      for line in e.stack:gmatch("[^\n]+") do out[#out + 1] = "     " .. line end
    end
    out[#out + 1] = ""
  end
  if prev then
    out[#out + 1] = "From the previous session:"
    for i, e in ipairs(prev) do
      if type(e) == "table" then
        out[#out + 1] = ("%d. [%s] x%s  %s  %s"):format(i, tostring(e.where), tostring(e.count),
          tostring(e.msg), e.stack and ("(" .. tostring(e.stack) .. ")") or "")
      end
    end
    out[#out + 1] = ""
  end
  out[#out + 1] = "Copy this (Ctrl+A, Ctrl+C) when reporting a problem.  /psort errors clear  to empty the list."
  return table.concat(out, "\n")
end

function ns.ShowErrors()
  local text = ns.ErrorReport()
  if not text then ns.Print("no errors since /reload") return end
  if ns.ShowTextWindow then
    ns.ShowTextWindow(text, "Profit Sort: errors")
  else
    print(text)
  end
end

function ns.ClearErrors()
  wipe(ns.errors)
  wipe(errorIndex)
  wipe(announced)
  if ns.db then ns.db.lastErrors = nil end
end
