-- Profit Sort :: Kernel :: timing helpers
-- Debounce: many callers ask for the same work in one burst (an AH scan fires
-- hundreds of updates, scrolling fires OnLayout every frame); run it once.
local _, ns = ...

-- Returns a function that schedules fn(delay later) once, however often it is
-- called before then. Arguments are merged with `merge(prev, ...)` if given.
function ns.Debounce(delay, where, fn, merge)
  local queued, acc = false, nil
  return function(...)
    if merge then acc = merge(acc, ...) end
    if queued then return end
    queued = true
    local function run()
      queued = false
      local a = acc
      acc = nil
      ns.Safe(where, fn, a)
    end
    if C_Timer and C_Timer.After then C_Timer.After(delay, run) else run() end
  end
end

-- "Did any caller ask to invalidate?" merge for Debounce.
function ns.MergeAny(prev, v)
  return prev or v or false
end

-- Timing for /psort perf (milliseconds, last value and worst seen).
ns.perfLog = {}
function ns.Perf(name, ms)
  local e = ns.perfLog[name] or { count = 0, total = 0, max = 0 }
  e.count, e.total, e.last = e.count + 1, e.total + ms, ms
  if ms > e.max then e.max = ms end
  ns.perfLog[name] = e
end

function ns.PerfReport()
  local out = { "Profit Sort timing (ms) since /reload:", "" }
  local names = {}
  for k in pairs(ns.perfLog) do names[#names + 1] = k end
  table.sort(names)
  for _, k in ipairs(names) do
    local e = ns.perfLog[k]
    out[#out + 1] = ("%-24s runs %4d   last %7.2f   avg %7.2f   worst %7.2f")
      :format(k, e.count, e.last, e.total / e.count, e.max)
  end
  return out
end
