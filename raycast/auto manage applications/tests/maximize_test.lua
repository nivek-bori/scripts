local modulePath = "hammerspoon shortcuts/hammerspoon/maximize-on-launch.lua"
local configPath = os.getenv("HOME") .. "/Library/Application Support/Auto Manage Applications/config.json"
local defaults = {"Blob", "Notion", "Dia", "Whiteboard", "Grok Build"}
local filter, windows, existing, pending, created, subscriptions, opens, reads
local contents, decoded, openError, readError

io.open = function(path, mode)
  assert(path == configPath and mode == "rb")
  opens = opens + 1
  if not contents then return nil, "open failed", openError end
  return {
    read = function(_, format)
      assert(format == "*a")
      if readError then return nil, "read failed", 5 end
      return contents
    end,
    close = function() end
  }
end

hs = {
  json = {
    decode = function(input)
      assert(input == contents)
      reads = reads + 1
      if decoded == false then error("invalid JSON") end
      return decoded
    end
  },
  timer = {
    doAfter = function(delay, callback)
      assert(delay == 0.3)
      pending[#pending + 1] = callback
    end
  },
  window = {
    get = function(id) return windows[id] end,
    filter = {
      windowCreated = "windowCreated",
      new = function(allApps)
        assert(allApps == true)
        created = created + 1
        return filter
      end
    }
  }
}

local function reset()
  windows, existing, pending = {}, {}, {}
  created, subscriptions, opens, reads = 0, 0, 0, 0
  contents, decoded, openError, readError = nil, nil, 2, false
  filter = {
    subscribe = function(self, event, callback, immediate)
      assert(self == filter and event == "windowCreated" and immediate == true)
      subscriptions = subscriptions + 1
      self.callback = callback
      for _, win in ipairs(existing) do callback(win) end
    end,
    unsubscribeAll = function(self) self.callback = nil end
  }
end

local function loadModule()
  assert(dofile(modulePath) == filter)
  assert(created == 1 and subscriptions == 1)
end

local function window(name, bundleID)
  local id = #windows + 1
  local win = {
    standard = true, visible = true, fullscreen = false, display = true, maximized = 0,
    isStandard = function(self) return self.standard end,
    isVisible = function(self) return self.visible end,
    isFullScreen = function(self) return self.fullscreen end,
    screen = function(self) return self.display end,
    id = function() return id end,
    application = function()
      return {
        name = function() return name end,
        bundleID = function() return bundleID end
      }
    end,
    maximize = function(self) self.maximized = self.maximized + 1 end
  }
  windows[id] = win
  return win
end

local function flush()
  local timers = pending
  pending = {}
  for _, callback in ipairs(timers) do callback() end
  assert(#pending == 0)
end

local function config(value, json)
  decoded = value
  contents = json or '{"apps":{}}'
end

local function settings(enabled)
  return {
    quit = {enabled = false, minutes = 30},
    minimize = {enabled = true, minutes = 5.5},
    open = {enabled = false, minutes = 15},
    maximize = {enabled = enabled}
  }
end

reset()
for _, name in ipairs(defaults) do
  existing[#existing + 1] = window(name)
end
local unrelated = window("Other")
existing[#existing + 1] = unrelated
loadModule()
assert(#pending == #defaults)
flush()
for index = 1, #defaults do assert(existing[index].maximized == 1, defaults[index]) end
assert(unrelated.maximized == 0 and opens == 11 and reads == 0)
filter:unsubscribeAll()
assert(filter.callback == nil)
print("PASS legacy defaults, initial windows, single subscription and cleanup")

reset()
local blob = window("Blob", "example.blob")
local sameName = window("Blob", "another.blob")
local arbitrary = window("Other", "example.other")
local legacy = window("Notion", "example.legacy")
local newOmitted = window("Dia", "example.omitted")
local omitted = settings(false)
omitted.maximize = nil
config({apps = {
  ["example.blob"] = settings(false),
  ["example.other"] = settings(true),
  ["example.legacy"] = {mode = "open", minutes = 30},
  ["example.omitted"] = omitted
}})
loadModule()
for _, win in ipairs({blob, sameName, arbitrary, legacy, newOmitted}) do filter.callback(win) end
assert(#pending == 4)
flush()
filter.callback(blob)
assert(blob.maximized == 0 and #pending == 0)
for _, win in ipairs({sameName, arbitrary, legacy, newOmitted}) do assert(win.maximized == 1) end
print("PASS bundle overrides, persistent opt-out and mixed legacy/current records")

reset()
blob = window("Blob", "example")
loadModule()
local invalid = {false, true, {}, {apps = false}, {apps = {example = false}}}
for _, rule in ipairs({false, true, "false", {}, {enabled = 0}, {enabled = "false"}}) do
  local malformed = settings(true)
  malformed.maximize = rule
  invalid[#invalid + 1] = {apps = {example = malformed}}
end
local mixedMode = settings(true)
mixedMode.mode = "quit"
local mixedMinutes = settings(true)
mixedMinutes.minutes = 15
local incomplete = settings(true)
incomplete.open = nil
local badInterval = settings(true)
badInterval.quit.minutes = math.huge
local conflicting = settings(true)
conflicting.quit.enabled = true
conflicting.open.enabled = true
for _, record in ipairs({mixedMode, mixedMinutes, incomplete, badInterval, conflicting}) do
  invalid[#invalid + 1] = {apps = {other = record}}
end
for _, value in ipairs(invalid) do
  config(value)
  filter.callback(blob)
  assert(#pending == 0)
end
for _, raw in ipairs({
  '{"apps":null}', '{"apps":[]}', '{"apps":{"example":null}}',
  '{"apps":{"example":{"mode":"none","minutes":15,"maximize":null}}}'
}) do
  config({apps = {}}, raw)
  filter.callback(blob)
  assert(#pending == 0)
end
contents, openError = nil, 13
filter.callback(blob)
assert(#pending == 0)
config({apps = {}})
readError = true
filter.callback(blob)
assert(#pending == 0)
readError = false
config({apps = {}}, [=[{"apps":{},"extra":"\"[null]\\"}]=])
filter.callback(blob)
assert(#pending == 1)
flush()
assert(blob.maximized == 1)
print("PASS invalid JSON/config, malformed explicit rules, mixed schema rejection and I/O failures")

reset()
arbitrary = window("Other", "example")
loadModule()
config({apps = {example = settings(true)}})
assert(#pending == 0 and arbitrary.maximized == 0)
filter.callback(arbitrary)
config({apps = {example = settings(false)}})
flush()
assert(arbitrary.maximized == 0 and reads == 2)
config({apps = {example = settings(true)}})
filter.callback(arbitrary)
config(false, "{")
flush()
assert(arbitrary.maximized == 0 and reads == 4)
config({apps = {example = settings(true)}})
filter.callback(arbitrary)
flush()
assert(arbitrary.maximized == 1 and reads == 6)
print("PASS delayed config revalidation and event-only enable")

reset()
loadModule()
filter.callback(nil)
local initial = window("Blob")
initial.standard = false
filter.callback(initial)
initial.standard, initial.fullscreen = true, true
filter.callback(initial)
initial.fullscreen = false
initial.id = function() return nil end
filter.callback(initial)
assert(#pending == 0)
for _, property in ipairs({"standard", "visible", "fullscreen", "display"}) do
  local win = window("Blob")
  filter.callback(win)
  win[property] = not win[property]
  assert(#pending == 1)
  flush()
  assert(win.maximized == 0, property)
end
local closed = window("Blob")
filter.callback(closed)
windows[closed:id()] = nil
assert(#pending == 1)
flush()
assert(closed.maximized == 0)
local original = window("Blob")
filter.callback(original)
local replacement = window("Blob")
windows[original:id()] = replacement
flush()
assert(original.maximized == 0 and replacement.maximized == 1)
print("PASS window ID re-resolution and all window guards")
