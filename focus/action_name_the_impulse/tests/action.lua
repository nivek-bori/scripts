local makeAction = dofile("action_name_the_impulse/action.lua")
local types = {
  keyDown = 1, keyUp = 2, flagsChanged = 3, leftMouseDown = 4,
  leftMouseUp = 5, leftMouseDragged = 6, scrollWheel = 7, mouseMoved = 8, systemDefined = 9,
}

local function fixture()
  local f = { taps = {}, timers = {}, watchers = {}, answers = {}, now = 0, viewsOpened = 0, reviews = {} }
  local front = { pid = function() return 200 end, activate = function() f.restored = true end }
  local function resource(list, callback)
    local obj = { callback = callback, enabled = true }
    function obj:start() return self end
    function obj:stop() self.enabled = false end
    list[#list + 1] = obj
    return obj
  end
  hs = {
    eventtap = { event = { types = types, properties = { eventTargetUnixProcessID = 1 } } },
    keycodes = { map = { [1] = "tab", [2] = "h", [3] = "a", [4] = "f3", [5] = "escape", [6] = "space" } },
    timer = {
      absoluteTime = function() return f.now end,
      doEvery = function(_, callback) return resource(f.timers, callback) end,
    },
    application = {
      frontmostApplication = function() return front end,
      watcher = { activated = 1, new = function(callback) return resource(f.watchers, callback) end },
    },
    processInfo = { processID = 100 },
    alert = { show = function(message) f.alert = message end },
  }
  f.shows = 0
  f.view = {
    open = function(submit, edit, state)
      f.viewsOpened = f.viewsOpened + 1
      f.submit, f.edit, f.openedState = submit, edit, state
      return not f.failOpen
    end,
    contains = function(point) return point.x > 10 end,
    status = function() return f.status or "ready" end,
    isFocused = function() return f.focused == true end,
    show = function() f.focused = true; f.shows = f.shows + 1 end,
    close = function() f.closed = true end,
    render = function(state) f.form = state end,
  }
  f.guard = {
    start = function(callback)
      if f.failTap then return nil, "Input lock could not start." end
      return resource(f.taps, callback)
    end,
    isHealthy = function(tap) return tap.enabled end,
  }
  local review = { start = function(answer, domain, done)
    if f.failStart then return nil, "Could not start." end
    local request = resource(f.reviews, done)
    request.answer, request.domain = answer, domain
    return { stop = function() request:stop() end }
  end }
  f.action = makeAction({ view = f.view, inputGuard = f.guard, review = review })
  function f.release(...)
    f.answers[#f.answers + 1] = table.pack(...)
    return not f.failRelease
  end
  return f
end

local f = fixture()
assert(f.action.name == "name_the_impulse" and f.action.blocksDistractions == false)
assert(f.action.activate({ host = "example.org", url = "https://example.org/private?secret=true" }, f.release))
assert(f.action.isActive() and f.focused)
local shows = f.shows
f.action.show()
assert(f.shows == shows + 1, "explicit show raises even before native focus loss is reported")
for _, blank in ipairs({ false, {}, "", "\t \n", "\194\133", " \194\160\227\128\128", "\239\187\191", "\255", string.rep("x", 8193) }) do
  f.submit(blank)
  assert(#f.reviews == 0 and #f.answers == 0)
end
f.edit("check the news")
assert(f.openedState.draft == "check the news")
f.submit("check the news")
f.submit("duplicate")
assert(#f.reviews == 1 and f.reviews[1].answer == "check the news" and f.reviews[1].domain == "example.org")
assert(f.form.phase == "reviewing" and #f.answers == 0)
f.reviews[1].callback({ verified = false, feedback = "Describe why you opened it." })
assert(f.action.isActive() and f.form.phase == "rejected" and f.form.feedback == "Describe why you opened it.")
assert(f.form.draft == "check the news" and #f.answers == 0)
f.reviews[1].callback({ verified = true })
assert(#f.answers == 0)
f.failStart = true
f.submit("check the news again")
assert(f.form.phase == "error" and f.form.feedback == "Could not start." and f.action.isActive())
f.failStart = false
f.submit("check the news again")
f.reviews[2].callback(nil, "Codex review timed out.")
assert(f.form.phase == "error" and f.form.feedback == "Codex review timed out." and f.action.isActive())
f.failRelease = true
f.submit("I opened the news to delay starting my essay.")
f.reviews[1].callback({ verified = true })
assert(#f.answers == 0 and f.form.phase == "reviewing")
f.reviews[3].callback({ verified = true })
assert(f.action.isActive() and #f.answers == 1 and f.answers[1].n == 1 and f.answers[1][1].answered)
assert(f.answers[1][1].answer == nil and f.form.phase == "complete" and f.form.draft == "")
f.failRelease = false
f.now = 2e9
f.timers[1].callback()
assert(not f.action.isActive() and #f.answers == 2 and f.closed and f.restored and #f.reviews == 3)
assert(not f.taps[1].enabled and not f.timers[1].enabled and not f.watchers[1].enabled)
local staleSubmit = f.submit
assert(f.action.resume(f.release) and f.openedState.draft == "")
staleSubmit("stale")
assert(#f.reviews == 3)
f.submit("fresh")
assert(f.reviews[4].domain == nil)
f.action.stop()
f.submit("stopped")
f.reviews[4].callback({ verified = true })
assert(not f.action.isActive() and #f.answers == 2 and not f.taps[2].enabled)
assert(not f.reviews[4].enabled)

f = fixture()
f.failOpen = true
assert(not f.action.activate(nil, f.release) and f.closed and not f.action.isActive())
assert(#f.answers == 0 and #f.taps == 0)
f.failOpen, f.failTap = false, true
assert(not f.action.activate(nil, f.release) and f.alert and not f.action.isActive())
assert(#f.answers == 0 and #f.timers == 0)

f = fixture()
assert(f.action.activate(nil, f.release))
local function blocked(kind, options)
  options = options or {}
  return f.taps[#f.taps].callback({
    getProperty = function() return options.pid or 0 end,
    location = function() return { x = options.x or 0 } end,
    getFlags = function() return options.flags or {} end,
    getKeyCode = function() return options.key or 0 end,
  }, kind)
end
assert(not blocked(types.mouseMoved))
assert(blocked(types.keyDown, { pid = 200 }))
assert(not blocked(types.keyDown))
assert(not blocked(types.keyDown, { flags = { cmd = true }, key = 3 }))
assert(blocked(types.keyDown, { flags = { cmd = true }, key = 1 }))
assert(blocked(types.keyDown, { flags = { cmd = true }, key = 2 }))
assert(blocked(types.keyDown, { flags = { cmd = true }, key = 6 }))
assert(blocked(types.keyDown, { flags = { ctrl = true }, key = 3 }))
assert(blocked(types.keyDown, { key = 4 }) and blocked(types.keyDown, { key = 5 }))
assert(blocked(types.systemDefined))
assert(blocked(types.leftMouseDown) and blocked(types.scrollWheel))
assert(not blocked(types.leftMouseDown, { x = 15 }))
f.focused = false
assert(blocked(types.leftMouseDown, { x = 15 }) and blocked(types.keyDown))
f.watchers[1].callback(nil, hs.application.watcher.activated)
assert(f.focused)
f.taps[1].enabled = false
f.timers[1].callback()
assert(#f.taps == 2 and f.taps[2].enabled)
f.edit("unfinished reflection")
f.status = "failed"
assert(not blocked(types.keyDown))
f.now = 2e9
f.timers[1].callback()
assert(f.viewsOpened == 2 and f.action.isActive() and f.openedState.draft == "unfinished reflection")
f.action.stop()

print("Name the impulse action passed")
