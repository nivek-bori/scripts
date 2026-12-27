-- Run from the repository root: lua trigger/tests/lockdown.lua
-- Loads trigger/lockdown.lua for real, with fake watcher, timers, input tap, alerts and browsers.
-- Nothing here touches a browser or an event tap.

local function check(condition, message)
  if not condition then error(message, 2) end
end

-- Deterministic serializer standing in for hs.inspect (sorted keys).
local function inspect(value)
  if type(value) == "string" then return string.format("%q", value) end
  if type(value) ~= "table" then return tostring(value) end
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = {}
  for _, key in ipairs(keys) do
    parts[#parts + 1] = tostring(key) .. " = " .. inspect(value[key])
  end
  return "{" .. table.concat(parts, ", ") .. "}"
end

local function resource(fn)
  return {
    fn = fn,
    running = false,
    start = function(self) self.running = true; return self end,
    stop = function(self) self.running = false end,
    isEnabled = function(self) return self.running end,
  }
end

local function app(bundleID, pid, name)
  return {
    bundleID = function() return bundleID end,
    pid = function() return pid end,
    name = function() return name end,
  }
end

local DIA = app("company.thebrowser.dia", 12, "Dia")
local SAFARI = app("com.apple.Safari", 13, "Safari")
local OTHER = app("com.example.notes", 55, "Notes")

-- Blob: any key other than these three is recorded, and returns a no-op.
local touched = {}
local BLOB = setmetatable({
  bundleID = function() return "cloud.blob.desktop" end,
  pid = function() return 77 end,
  name = function() return "Blob" end,
}, { __index = function(_, key) touched[#touched + 1] = key; return function() end end })

local DIA_SIGHTING = {
  rule = { domain = "youtube.com" }, url = "https://www.youtube.com/watch?v=1",
  host = "www.youtube.com", tabID = "t1", browser = "dia", pid = 12,
}
local SAFARI_SIGHTING = {
  rule = { domain = "youtube.com" }, url = "https://www.youtube.com/",
  host = "www.youtube.com", browser = "safari", pid = 13,
}

-- Everything below is reset before each case.
local now, frontApp, watcherFails, printed, alerts
local timers, watchers, taps, notices, blocks, removed, lookedApps
local looks, windowCalls, appGets
local answer, guard, distractions, lockdown

local hs = {
  inspect = inspect,
  timer = {
    absoluteTime = function() return now * 1e9 end,
    doEvery = function(interval, fn)
      local timer = resource(fn)
      timer.interval = interval
      timers[#timers + 1] = timer
      return timer:start()
    end,
  },
  application = {
    frontmostApplication = function() return frontApp end,
    get = function() appGets = appGets + 1; return nil end,
    watcher = {
      activated = 1,
      terminated = 2,
      new = function(fn)
        if watcherFails then error("watcher cannot start", 0) end
        local watcher = resource(fn)
        watchers[#watchers + 1] = watcher
        return watcher
      end,
    },
  },
  eventtap = {
    event = {
      types = { flagsChanged = 12, keyDown = 10 },
      properties = { eventTargetUnixProcessID = 40 },
    },
  },
  alert = { show = function(text) alerts[#alerts + 1] = text end },
  window = setmetatable({}, { __index = function() return function() windowCalls = windowCalls + 1 end end }),
}

local env = setmetatable({
  hs = hs,
  print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end,
}, { __index = _G })

local factory = assert(loadfile("trigger/lockdown.lua", "t", env))()

local function reset()
  now = 100
  frontApp = DIA
  watcherFails = false
  touched = {}
  printed, alerts = {}, {}
  timers, watchers, taps, notices, blocks, removed, lookedApps = {}, {}, {}, {}, {}, {}, {}
  looks, windowCalls, appGets = 0, 0, 0
  answer = { sighting = nil, status = "clear", raise = false }

  guard = { calls = 0, failWith = nil, raise = false }
  function guard.start(shouldBlock)
    guard.calls = guard.calls + 1
    if guard.raise then error("guard raised", 0) end
    if guard.failWith then return nil, guard.failWith end
    local tap = { running = true, healthy = true, shouldBlock = shouldBlock }
    function tap.stop(self) self.running = false end
    taps[#taps + 1] = tap
    return tap
  end
  function guard.isHealthy(tap) return tap.healthy == true end

  distractions = {
    bundleID = "company.thebrowser.dia",
    safariBundleID = "com.apple.Safari",
    lookAt = function(front)
      looks = looks + 1
      lookedApps[#lookedApps + 1] = front
      if answer.raise then error("lookAt raised", 0) end
      return answer.sighting, answer.status
    end,
    remove = function(sighting) removed[#removed + 1] = sighting; return true end,
  }
end

local function newLockdown()
  return factory(distractions, guard, function() end)
end

local function onBlocked(sighting) blocks[#blocks + 1] = { sighting } end
local function onNotice(text) notices[#notices + 1] = { text } end

-- Fake AppleScript-free look result for the next lookAt.
local function ask(sighting, status) answer.sighting, answer.status = sighting, status end

-- A keyboard or mouse event whose target process is targetPid.
local function event(targetPid)
  return {
    getProperty = function(self, key)
      if key == 40 then return targetPid end
      return nil
    end,
  }
end

-- The running timer with this interval (1 = check timer, 2 = upkeep timer).
local function timerFor(interval)
  local found
  for _, timer in ipairs(timers) do
    if timer.interval == interval and timer.running then found = timer end
  end
  check(found, "a running timer every " .. interval .. " s")
  return found
end

local function case(name, fn)
  reset()
  local ok, err = pcall(fn)
  if not ok then error(name .. ": " .. tostring(err), 0) end
  check(appGets == 0, name .. ": hs.application.get must never be called")
  check(windowCalls == 0, name .. ": no window calls")
  check(#touched == 0, name .. ": Blob must not be touched, but got " .. table.concat(touched, ", "))
end

-- Removing and blocking

case("a listed Dia tab is removed and onBlocked fires with the sighting", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  ask(DIA_SIGHTING, "distraction")
  lockdown.check(true)
  check(looks == 1 and lookedApps[1] == DIA, "Dia looked at once")
  check(#removed == 1 and removed[1] == DIA_SIGHTING, "the listed tab is removed")
  check(#blocks == 1 and blocks[1][1] == DIA_SIGHTING, "onBlocked(sighting) fires once")
  check(#alerts == 0, "no alert for a readable tab")
end)

case("a listed Safari tab is removed and remove gets the safari sighting", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  frontApp = SAFARI
  ask(SAFARI_SIGHTING, "distraction")
  lockdown.check(true)
  check(lookedApps[1] == SAFARI, "Safari looked at")
  check(#removed == 1 and removed[1] == SAFARI_SIGHTING, "remove gets the Safari sighting")
  check(removed[1].browser == "safari", "browser is safari")
  check(#blocks == 1 and blocks[1][1] == SAFARI_SIGHTING, "onBlocked(sighting) fires")
end)

case("an unreadable browser blocks input and alerts once per pid, but never calls onBlocked", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  ask(nil, "unconfirmed")
  lockdown.check(true)
  check(#alerts == 1 and alerts[1] == "Focus · Couldn’t check the active tab in Dia.", "alert text: " .. tostring(alerts[1]))
  check(#blocks == 0, "onBlocked is not called for an unreadable tab")
  check(#removed == 0, "nothing removed when unreadable")

  check(lockdown.blocksInput(event(0)), "input blocked while Dia is frontmost")
  frontApp = OTHER
  check(lockdown.blocksInput(event(12)), "input whose target is Dia's pid is blocked while Notes is frontmost")
  check(not lockdown.blocksInput(event(55)), "input aimed at Notes passes")
  check(taps[1].shouldBlock(event(12), 10) == true, "a keyDown aimed at Dia is swallowed by the tap")

  frontApp = DIA
  lockdown.check(true)
  check(#alerts == 1, "no second alert for the same pid")
  check(#blocks == 0, "still no onBlocked on a second unreadable check")

  frontApp = SAFARI
  ask(nil, "unconfirmed")
  lockdown.check(true)
  check(#alerts == 2 and alerts[2] == "Focus · Couldn’t check the active tab in Safari.", "a new pid alerts once")
  lockdown.check(true)
  check(#alerts == 2, "Safari alerts once too")
  check(#blocks == 0, "no onBlocked for an unreadable Safari tab either")
end)

-- What made the proof window jump forward every second: Dia in front with a tab that cannot be read.
case("Dia in front and unreadable: forced, timed and app-activation checks never call onBlocked", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  ask(nil, "unconfirmed")
  lockdown.check(true)
  for second = 1, 5 do
    now = 100 + second
    timerFor(1).fn()
  end
  check(looks == 6, "the timed checks ran, got " .. looks)
  frontApp = OTHER
  watchers[1].fn(OTHER, 1)
  frontApp = DIA
  watchers[1].fn(DIA, 1)
  check(looks == 7, "the activation check ran, got " .. looks)
  check(#blocks == 0, "onBlocked never called, got " .. #blocks)
  check(#alerts == 1, "the alert shows once, got " .. #alerts)
  check(#removed == 0, "nothing removed")
  check(lockdown.blocksInput(event(0)), "input to Dia is blocked")
  check(taps[1].shouldBlock(event(12), 10) == true, "a keyDown aimed at Dia is swallowed")

  -- A readable listed tab then still closes it and calls onBlocked with the sighting.
  ask(DIA_SIGHTING, "distraction")
  lockdown.check(true)
  check(#removed == 1 and removed[1] == DIA_SIGHTING, "the listed tab is removed")
  check(#blocks == 1 and blocks[1][1] == DIA_SIGHTING, "onBlocked(sighting) fires once")

  -- And a clear tab unblocks input.
  ask(nil, "clear")
  lockdown.check(true)
  check(not lockdown.blocksInput(event(12)) and not lockdown.blocksInput(event(0)), "input to Dia passes once clear")
  check(#blocks == 1, "clearing does not call onBlocked")
end)

case("an unlisted tab clears the block", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  ask(nil, "unconfirmed")
  lockdown.check(true)
  check(lockdown.blocksInput(event(0)), "blocked while unreadable")

  ask(nil, "clear")
  lockdown.check(true)
  check(not lockdown.blocksInput(event(12)), "Dia is no longer blocked")
  check(not lockdown.blocksInput(event(0)), "no input blocked once clear")
  check(taps[1].shouldBlock(event(12), 10) == false, "the tap lets keys through once clear")
  check(#blocks == 0 and #removed == 0, "clearing does not block or remove")
end)

-- Blob

case("with Blob in front nothing is looked at, blocked, minimised or redirected", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  frontApp = BLOB
  ask(DIA_SIGHTING, "distraction")
  lockdown.check(true)
  lockdown.check(true)
  check(looks == 0, "lookAt is never called with Blob in front")
  check(#removed == 0, "nothing removed")
  check(#blocks == 0, "onBlocked never fires")
  check(#alerts == 0, "no alert")
  check(not lockdown.blocksInput(event(77)), "Blob's own input passes")
  check(not lockdown.blocksInput(event(12)), "no block for Dia while Blob is in front")
  check(taps[1].shouldBlock(event(77), 10) == false, "the tap passes Blob's keys")
end)

case("with Blob in front an existing block on Dia is left alone and not re-checked", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  ask(nil, "unconfirmed")
  lockdown.check(true)
  frontApp = BLOB
  ask(DIA_SIGHTING, "distraction")
  lockdown.check(true)
  check(looks == 1, "Dia is not looked at again while Blob is in front")
  check(#removed == 0 and #blocks == 0, "no removal or new block")
  check(not lockdown.blocksInput(event(77)), "Blob's events still pass")
end)

case("input to an unrelated app passes, and that app is never looked at", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  ask(nil, "unconfirmed")
  lockdown.check(true)
  frontApp = OTHER
  lockdown.check(true)
  check(looks == 1, "Notes is never looked at")
  check(not lockdown.blocksInput(event(55)), "Notes input passes")
  check(taps[1].shouldBlock(event(55), 10) == false, "the tap passes Notes' keys")
end)

case("flagsChanged always passes through the tap callback, even while blocked", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  ask(nil, "unconfirmed")
  lockdown.check(true)
  check(taps[1].shouldBlock(event(12), 10) == true, "keyDown is swallowed (sanity)")
  check(taps[1].shouldBlock(event(12), 12) == false, "flagsChanged passes while Dia is frontmost")
  frontApp = OTHER
  check(taps[1].shouldBlock(event(12), 12) == false, "flagsChanged passes while Dia is blocked behind Notes")
end)

-- Upkeep, tap and watcher

case("the 1 s check timer and the 2 s upkeep timer are both started", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  check(#timers == 2, "two timers")
  check(timers[1].interval == 1 and timers[1].running, "1 s check timer running")
  check(timers[2].interval == 2 and timers[2].running, "2 s upkeep timer running")
  check(#watchers == 1 and watchers[1].running, "one app watcher running")
  check(guard.calls == 1 and taps[1].running, "one input tap running")
end)

case("an unhealthy tap is replaced by the 2 s upkeep timer", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  check(#taps == 1, "first tap")
  taps[1].healthy = false
  timerFor(2).fn()
  check(taps[1].running == false, "the unhealthy tap is stopped")
  check(#taps == 2 and taps[2].running, "a new tap replaces it")
  check(guard.calls == 2, "the guard was asked for a new tap")
end)

case("a tap that failed to start is retried by the upkeep timer", function()
  guard.failWith = "Focus · Secure Input is active. The lock could not start."
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  check(#taps == 0, "no tap yet")
  local stripped = "Secure Input is active. The lock could not start."
  check(lockdown.notice() == stripped, "notice is the tap's message without its Focus prefix: " .. tostring(lockdown.notice()))
  check(#notices == 1 and notices[1][1] == stripped, "onNotice got the tap's message without its Focus prefix")

  guard.failWith = nil
  timerFor(2).fn()
  check(#taps == 1 and taps[1].running, "upkeep started the tap")
  check(lockdown.notice() == nil, "notice cleared")
  check(#notices == 2 and notices[2][1] == nil, "onNotice(nil) on clearing")
end)

case("a tap message without the Focus prefix is kept as it is", function()
  guard.failWith = "Input lock could not start. Check Hammerspoon’s Accessibility access."
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  check(lockdown.notice() == guard.failWith, "unprefixed message kept: " .. tostring(lockdown.notice()))
  guard.failWith = nil
end)

case("a tap whose start raises reports the default message", function()
  guard.raise = true
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  check(lockdown.notice() == "The input lock could not start. Retrying.", "default message: " .. tostring(lockdown.notice()))
end)

case("notice joins watcher and tap failures, reports on change only, and clears once fixed", function()
  local WATCHER = "Couldn’t monitor app changes. Retrying."
  watcherFails = true
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  check(lockdown.notice() == WATCHER, "watcher failure alone: " .. tostring(lockdown.notice()))
  check(#watchers == 0, "no watcher was created")
  check(#notices == 1 and notices[1][1] == WATCHER, "onNotice fired once")

  timerFor(2).fn()
  check(#notices == 1, "an identical upkeep tick does not report again")

  -- The tap started at once; make it unhealthy so the next upkeep tick must restart it, and that fails.
  taps[1].healthy = false
  guard.failWith = "tap says no"
  timerFor(2).fn()
  check(taps[1].running == false, "the unhealthy tap was stopped")
  check(lockdown.notice() == WATCHER .. " tap says no", "both failures joined by a space: " .. tostring(lockdown.notice()))
  check(#notices == 2 and notices[2][1] == WATCHER .. " tap says no", "onNotice fired on change")

  watcherFails = false
  timerFor(2).fn()
  check(#watchers == 1 and watchers[1].running, "upkeep restarted the watcher")
  check(lockdown.notice() == "tap says no", "only the tap failure left")
  check(#notices == 3 and notices[3][1] == "tap says no", "onNotice fired on change again")

  guard.failWith = nil
  timerFor(2).fn()
  check(lockdown.notice() == nil, "notice cleared once fixed")
  check(#notices == 4 and notices[4][1] == nil, "onNotice(nil) once cleared")
  timerFor(2).fn()
  check(#notices == 4, "no further reports once clear")
end)

case("app activation runs a forced check, while other watcher events do not", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  ask(nil, "clear")
  now = 100
  lockdown.check()
  check(looks == 1, "first check runs")
  watchers[1].fn(SAFARI, 2) -- terminated: nothing to do
  check(looks == 1, "a terminated event does not look")
  frontApp = SAFARI
  watchers[1].fn(SAFARI, 1) -- activated, inside the throttle window
  check(looks == 2, "an activated event forces a check")
end)

-- Start, stop and throttle

case("start twice creates one watcher and one tap, and only replaces the callbacks", function()
  lockdown = newLockdown()
  local firstBlocks, secondBlocks = {}, {}
  lockdown.start(function(s) firstBlocks[#firstBlocks + 1] = { s } end, nil)
  lockdown.start(function(s) secondBlocks[#secondBlocks + 1] = { s } end, onNotice)
  check(#watchers == 1, "one watcher, got " .. #watchers)
  check(guard.calls == 1, "one tap, got " .. guard.calls)
  check(#timers == 2, "two timers in total, got " .. #timers)

  ask(DIA_SIGHTING, "distraction")
  lockdown.check(true)
  check(#firstBlocks == 0, "the first callback was replaced")
  check(#secondBlocks == 1 and secondBlocks[1][1] == DIA_SIGHTING, "the second callback is used")
end)

case("stop stops the watcher, the tap and both timers, forgets the block, and is idempotent", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  ask(nil, "unconfirmed")
  lockdown.check(true)
  check(lockdown.blocksInput(event(0)), "blocked before stop")

  lockdown.stop()
  check(lockdown.isActive() == false, "inactive after stop")
  check(watchers[1].running == false, "watcher stopped")
  check(taps[1].running == false, "tap stopped")
  check(timers[1].running == false and timers[2].running == false, "both timers stopped")
  check(not lockdown.blocksInput(event(0)), "stop forgets the blocked browser")

  local before = looks
  lockdown.check(true)
  check(looks == before, "a stopped lockdown looks at nothing")

  lockdown.stop()
  check(lockdown.isActive() == false, "still inactive after a second stop")
  check(watchers[1].running == false and taps[1].running == false, "still stopped")
  check(lockdown.notice() == nil, "notice cleared")
end)

case("stop before start does nothing and creates nothing", function()
  lockdown = newLockdown()
  lockdown.stop()
  lockdown.stop()
  check(lockdown.isActive() == false, "inactive")
  check(lockdown.notice() == nil, "no notice")
  check(#timers == 0 and #watchers == 0 and #taps == 0, "nothing created")
end)

case("the 0.5 s throttle: unforced checks within 0.5 s of the last do nothing, check(true) skips it", function()
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  ask(nil, "clear")

  now = 100
  timerFor(1).fn()
  check(looks == 1, "the 1 s timer's check runs")

  now = 100.2
  lockdown.check()
  check(looks == 1, "an unforced check within 0.5 s does nothing")

  lockdown.check(true)
  check(looks == 2, "check(true) skips the throttle")

  now = 100.8
  lockdown.check()
  check(looks == 3, "an unforced check after 0.5 s runs")
end)

case("removal and onBlocked cannot re-enter an active lockdown check", function()
  ask(DIA_SIGHTING, "distraction")
  local remove = distractions.remove
  function distractions.remove(sighting)
    remove(sighting)
    if #removed == 1 then lockdown.check(true) end
  end
  lockdown = newLockdown()
  lockdown.start(function(sighting)
    onBlocked(sighting)
    if #blocks == 1 then lockdown.check(true) end
    error("callback failed")
  end, onNotice)
  lockdown.check(true)
  check(looks == 1 and #removed == 1 and #blocks == 1, "nested forced checks were ignored")
  ask(nil, "clear")
  lockdown.check(true)
  check(looks == 2, "checking flag cleared after callback failure")
end)

case("a lookAt that raises is printed and treated as unreadable", function()
  answer.raise = true
  lockdown = newLockdown()
  lockdown.start(onBlocked, onNotice)
  lockdown.check(true)
  check(#printed == 1 and printed[1]:find("[focus] could not check the active tab: lookAt raised", 1, true) == 1,
    "printed: " .. tostring(printed[1]))
  check(#alerts == 1 and alerts[1] == "Focus · Couldn’t check the active tab in Dia.", "alert shown")
  check(#blocks == 0, "no onBlocked for a tab that could not be read")
  check(lockdown.blocksInput(event(0)), "input blocked")
end)

-- With the real trigger/distractions.lua and fake AppleScript: what Kevin sees in Dia during a lockdown.
case("a listed Dia tab seen during the lockdown is closed and Dia switches to its 2nd profile", function()
  local scripts = {}
  hs.osascript = { applescript = function(script)
    scripts[#scripts + 1] = script
    if script:find("return {u, id of selectedTab}", 1, true) then
      return true, { "https://www.youtube.com/watch?v=1", "t1" }
    elseif script:find("set foundTabs", 1, true) then
      return true, { { "w1", 0, "t1", "https://www.youtube.com/watch?v=1" }, { "w1", 2, "t9", "https://notes.example.org/" } }
    elseif script:find("set closedCount", 1, true) then
      return true, 1
    elseif script:find("focus profile 2", 1, true) then
      return true, true
    end
    error("unexpected AppleScript: " .. script:sub(1, 80))
  end }
  local real = assert(loadfile("trigger/distractions.lua", "t", env))()({ { domain = "youtube.com" } }, function() end)
  local ok, err = pcall(function()
    lockdown = factory(real, guard, function() end)
    lockdown.start(onBlocked, onNotice)
    lockdown.check(true)
  end)
  hs.osascript = nil
  check(ok, tostring(err))
  local function indexOf(text)
    for index, script in ipairs(scripts) do if script:find(text, 1, true) then return index end end
  end
  check(indexOf("set closedCount"), "the listed tab was closed")
  local close = scripts[indexOf("set closedCount")]
  check(close:find('"t1"', 1, true) and not close:find('"t9"', 1, true), "only the listed tab is targeted")
  check(indexOf("focus profile 2"), "the profile-2 script ran")
  check(scripts[indexOf("focus profile 2")]:find('tell application id "company.thebrowser.dia"', 1, true), "in Dia")
  check(indexOf("set closedCount") < indexOf("focus profile 2"), "closed first, then switched")
  check(#blocks == 1 and blocks[1][1].host == "www.youtube.com", "onBlocked gets the sighting")
  check(lockdown.blocksInput(event(0)), "input to Dia is blocked")
  lockdown.stop()
end)

print("PASS trigger/tests/lockdown.lua")
