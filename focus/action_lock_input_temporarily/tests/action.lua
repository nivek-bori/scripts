-- Tests for lock_input_temporarily with a fake clock, fake canvases and a fake input guard.
local clock = 0
local timers, canvases, alerts = {}, {}, {}
local secureInput, hasScreen = false, true

local Canvas = {}
function Canvas:level() return self end
function Canvas:behavior() return self end
function Canvas:clickActivating() return self end
function Canvas:appendElements(...)
  local first = ...
  local list = (select("#", ...) == 1 and first[1] ~= nil) and first or { ... }
  for _, element in ipairs(list) do
    if element.id then self.byID[element.id] = element end
  end
  return self
end
function Canvas:show() self.showing = true; return self end
function Canvas:isShowing() return self.showing and not self.deleted end
function Canvas:delete() self.deleted = true end
local canvasMeta = { __index = function(self, key) return Canvas[key] or rawget(self, "byID")[key] end }

hs = {
  timer = {
    absoluteTime = function() return clock * 1e9 end,
    doEvery = function(interval, fn)
      local t = { interval = interval, fn = fn, stopped = false }
      function t:stop() self.stopped = true end
      timers[#timers + 1] = t
      return t
    end,
  },
  canvas = {
    windowLevels = { overlay = 102 },
    new = function(frame)
      local c = setmetatable({ frame = frame, byID = {}, showing = false, deleted = false }, canvasMeta)
      canvases[#canvases + 1] = c
      return c
    end,
  },
  screen = { mainScreen = function()
    if not hasScreen then return nil end
    return { frame = function() return { x = 0, y = 0, w = 1440, h = 900 } end }
  end },
  eventtap = {
    isSecureInputEnabled = function() return secureInput end,
    event = { types = { mouseMoved = 5, leftMouseDragged = 6, rightMouseDragged = 7,
      otherMouseDragged = 27, tabletPointer = 23, keyDown = 10 } },
  },
  mouse = { absolutePosition = function() return { x = 10, y = 10 } end },
  alert = { show = function(message) alerts[#alerts + 1] = message end },
}

local makeAction = dofile("action_lock_input_temporarily/action.lua")
local passed, failed = 0, 0
local function check(name, condition)
  if condition then passed = passed + 1 else failed = failed + 1; io.stderr:write("FAIL " .. name .. "\n") end
end
local function equal(name, got, want) check(name .. " (got " .. tostring(got) .. ")", got == want) end

local state
local function fixture(opts)
  opts = opts or {}
  clock, timers, canvases, alerts = 1000, {}, {}, {}
  secureInput, hasScreen = opts.secure == true, opts.noScreen ~= true
  state = { guardStarts = 0, tapStops = 0, taps = {} }
  local guard = {
    start = function(block)
      state.guardStarts = state.guardStarts + 1
      if opts.guardFails then return nil, "Focus · tap failed" end
      local tap = { enabled = true }
      tap.stop = function() tap.enabled = false; state.tapStops = state.tapStops + 1 end
      state.block, state.taps[#state.taps + 1] = block, tap
      return tap
    end,
    isHealthy = function(tap) return tap.enabled and not tap.unhealthy end,
  }
  local action = makeAction({ distractions = {}, inputGuard = guard, log = function() end })
  return action
end
local function counter()
  local r = { count = 0 }
  r.fn = function() r.count = r.count + 1; return true end
  return r
end
local function tick() for _, t in ipairs(timers) do if not t.stopped then t.fn() end end end
local function liveCanvases()
  local n = 0
  for _, c in ipairs(canvases) do if c:isShowing() then n = n + 1 end end
  return n
end

-- activate draws, starts the tap, does not release
do
  local action = fixture()
  equal("name", action.name, "lock_input_temporarily")
  local r = counter()
  equal("activate returns true", action.activate({ url = "https://youtube.com" }, r.fn), true)
  equal("two canvases", #canvases, 2)
  equal("both showing", liveCanvases(), 2)
  equal("tap started", state.guardStarts, 1)
  equal("not released", r.count, 0)
  equal("countdown text", canvases[2].countdown.text, "1:30 left")
  equal("blocks input", state.block({ location = function() return { x = 10, y = 10 } end }, 10), true)

  -- ticks short of 90 seconds update the countdown and do not release
  clock = 1000 + 30.1
  tick()
  equal("countdown after 30s", canvases[2].countdown.text, "1:00 left")
  clock = 1000 + 89.5
  tick()
  equal("countdown at 89.5s", canvases[2].countdown.text, "0:01 left")
  equal("still not released", r.count, 0)
  equal("timer interval", timers[1].interval, 0.2)

  -- at 90 seconds everything ends and release is called once
  clock = 1000 + 90
  tick()
  equal("canvases deleted", liveCanvases(), 0)
  equal("tap stopped", state.tapStops, 1)
  check("timer stopped", timers[1].stopped)
  equal("released once", r.count, 1)
  tick()
  equal("still released once", r.count, 1)
  check("tap lets input through after deadline", state.block({}, 10) == false)
end

-- an unhealthy tap ends the lock, alerts, releases once
do
  local action = fixture()
  local r = counter()
  action.activate(nil, r.fn)
  state.taps[1].unhealthy = true
  clock = clock + 5
  tick()
  equal("unhealthy released once", r.count, 1)
  equal("unhealthy canvases gone", liveCanvases(), 0)
  equal("unhealthy alert", alerts[#alerts], "Focus · Input lock ended because macOS stopped intercepting input.")
  tick()
  equal("unhealthy still once", r.count, 1)
end

-- failures to start release at once
for _, case in ipairs({ { guardFails = true }, { secure = true }, { noScreen = true } }) do
  local label = next(case)
  local action = fixture(case)
  local r = counter()
  equal(label .. ": activate returns false", action.activate(nil, r.fn), false)
  equal(label .. ": released once", r.count, 1)
  equal(label .. ": nothing showing", liveCanvases(), 0)
  check(label .. ": not previewing", not action.isPreviewing())
end

-- stop() during a live lock tears down and never releases
do
  local action = fixture()
  local r = counter()
  action.activate(nil, r.fn)
  action.stop()
  equal("stop: canvases gone", liveCanvases(), 0)
  equal("stop: tap stopped", state.tapStops, 1)
  check("stop: timer stopped", timers[1].stopped)
  equal("stop: not released", r.count, 0)
  clock = clock + 100
  tick()
  equal("stop: still not released", r.count, 0)
end

-- resume behaves like activate
do
  local action = fixture()
  local r = counter()
  equal("resume returns true", action.resume(r.fn), true)
  equal("resume tap", state.guardStarts, 1)
  equal("resume full 90s", canvases[2].countdown.text, "1:30 left")
  clock = clock + 90
  tick()
  equal("resume released once", r.count, 1)
  local failing = fixture({ secure = true })
  local r2 = counter()
  equal("resume failure false", failing.resume(r2.fn), false)
  equal("resume failure released", r2.count, 1)
end

-- preview: no tap, isPreviewing during, not after; live activate replaces it
do
  local action = fixture()
  check("not previewing at first", not action.isPreviewing())
  equal("preview starts", action.preview(), true)
  equal("preview no tap", state.guardStarts, 0)
  check("previewing", action.isPreviewing())
  equal("preview text", canvases[2].countdown.text, "Preview · 0:12")
  clock = clock + 12
  tick()
  check("preview over", not action.isPreviewing())
  equal("preview canvases gone", liveCanvases(), 0)

  action.preview()
  local previewCanvases = { canvases[3], canvases[4] }
  local r = counter()
  equal("activate during preview", action.activate(nil, r.fn), true)
  check("preview replaced", previewCanvases[1].deleted and previewCanvases[2].deleted)
  check("live now", not action.isPreviewing())
  equal("live tap", state.guardStarts, 1)
  equal("not released yet", r.count, 0)
  equal("preview while live refused", action.preview(), false)
end

-- activate while a live lock runs: second released at once, first keeps running
do
  local action = fixture()
  local first, second = counter(), counter()
  action.activate(nil, first.fn)
  equal("second activate false", action.activate(nil, second.fn), false)
  equal("second released once", second.count, 1)
  equal("first not released", first.count, 0)
  equal("first still showing", liveCanvases(), 2)
  equal("one tap", state.guardStarts, 1)
  clock = clock + 90
  tick()
  equal("first released at end", first.count, 1)
  equal("second still once", second.count, 1)
end

print(string.format("lock_input_temporarily: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
