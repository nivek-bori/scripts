local makeLock = dofile("trigger/focus_lock.lua")
local types = { keyDown = 1, keyUp = 2, flagsChanged = 3, leftMouseDown = 4, leftMouseUp = 5,
  leftMouseDragged = 6, scrollWheel = 7, mouseMoved = 8, rightMouseDown = 9 }
local taps, timers, watchers = {}, {}, {}
local ready, focused, shows, refused = true, true, 0, false

local function resource(list, fn)
  local made = { fn = fn, stops = 0, healthy = true }
  function made:start() return self end
  function made:stop() self.stops = self.stops + 1 end
  list[#list + 1] = made
  return made
end

hs = {
  eventtap = { event = { types = types, properties = { eventTargetUnixProcessID = 1 } } },
  keycodes = { map = { [1] = "q", [2] = "a", [3] = "left", [4] = "escape" } },
  processInfo = { processID = 100 },
  timer = { doEvery = function(seconds, fn) assert(seconds == 0.2); return resource(timers, fn) end },
  application = { watcher = { activated = 1, new = function(fn) return resource(watchers, fn) end } },
}
local guard = {
  start = function(fn)
    if refused then return nil, "refused" end
    return resource(taps, fn)
  end,
  isHealthy = function(tap) return tap.healthy end,
}
local view = {
  status = function() return ready and "ready" or "opening" end,
  isFocused = function() return focused end,
  contains = function(point) return point.x > 10 end,
  show = function() shows = shows + 1; focused = true end,
}
local function blocked(kind, options)
  options = options or {}
  return taps[#taps].fn({
    getProperty = function() return options.pid or 0 end,
    location = function() return { x = options.x or 0 } end,
    getFlags = function() return options.flags or {} end,
    getKeyCode = function() return options.key or 0 end,
  }, kind)
end
local CMD = { cmd = true }

local plain = makeLock(guard, view)
assert(plain.startTap() == true and #taps == 1)
assert(plain.startTap() == true and #taps == 1)
assert(blocked(types.keyDown, { flags = CMD, key = 1 }) and blocked(types.keyDown, { flags = CMD, key = 3 }))
assert(not blocked(types.keyDown, { flags = CMD, key = 2 }) and blocked(types.rightMouseDown, { x = 20 }))
assert(not blocked(types.leftMouseDown, { x = 20 }) and blocked(types.leftMouseUp, { x = 0 }))
plain.stop()
assert(taps[1].stops == 1 and plain.startTap() == false and #taps == 1)

local ticks = 0
local lock = makeLock(guard, view, { commands = { "left" }, keepDrags = true })
lock.start(function() ticks = ticks + 1 end)
assert(#timers == 1 and #watchers == 1 and #taps == 1)
assert(lock.startTap())
assert(not blocked(types.keyDown, { flags = CMD, key = 3 }) and blocked(types.keyDown, { flags = CMD, key = 1 }))
assert(blocked(types.keyDown, { key = 4 }) and blocked(types.keyDown, { flags = { ctrl = true }, key = 2 }))
assert(not blocked(types.leftMouseDown, { x = 20 }))
assert(not blocked(types.leftMouseDragged, { x = 0 }) and not blocked(types.leftMouseUp, { x = 0 }))
assert(blocked(types.scrollWheel, { x = 0 }) and blocked(types.leftMouseDown, { x = 0 }))
assert(blocked(types.leftMouseDragged, { x = 0 }) and blocked(types.leftMouseUp, { x = 0 }))
assert(blocked(types.keyDown, { pid = 200 }))
ready = false
assert(not blocked(types.keyDown, { flags = CMD, key = 1 }))
focused = false
lock.present()
assert(shows == 0)
ready = true
watchers[1].fn(nil, 2)
assert(shows == 0)
watchers[1].fn(nil, 1)
assert(shows == 1 and focused)

taps[2].healthy, refused = false, true
local started, message = lock.startTap()
assert(started == false and message == "refused" and taps[2].stops == 1)
refused = false
assert(lock.startTap() and #taps == 3)

timers[1].fn()
assert(ticks == 1)
lock.stop()
lock.stop()
assert(taps[3].stops == 1 and timers[1].stops == 1 and watchers[1].stops == 1)
focused = false
timers[1].fn()
watchers[1].fn(nil, 1)
assert(ticks == 1 and shows == 1 and not blocked(types.keyDown, { flags = CMD, key = 1 }))

print("PASS focus lock: keys, drags, health, focus, teardown")
