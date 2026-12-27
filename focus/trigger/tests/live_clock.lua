-- Isolated live check of the time trigger, run inside a throwaway Hammerspoon started by live_clock.sh (never the real
-- config). Settings, AppleScript, URL opening, the input tap and the clock's action are fakes; the clock is Tuesday.
local logPath = FOCUS_LIVE_DIR .. "/log.txt"
local function log(line)
  local file = io.open(logPath, "a")
  if file then file:write(line, "\n"); file:close() end
end
log("SENTINEL pid=" .. tostring(hs.processInfo.processID))

local CLOCKED, LAST_DAY_KEY = "lock_input_temporarily", "focus.timeTrigger.lastDay.v1"
FOCUS_LIVE = { timers = {} }                 -- global, so the timers are not collected
local exiting = false
local function quit()
  if exiting then return end
  exiting = true
  log("EXIT")
  FOCUS_LIVE.timers.exit = hs.timer.doAfter(0.3, function() os.exit(0) end)
end
local function guarded(fn)
  return function(...)
    local ok, err = xpcall(fn, debug.traceback, ...)
    if not ok then
      log("ERROR " .. tostring(err):gsub("\n", " | "))
      quit()
    end
  end
end
local function expect(name, condition)
  log((condition and "PASS " or "FAIL ") .. name)
end

guarded(function()
  FOCUS_LIVE.timers.watchdog = hs.timer.doAfter(25, function() log("ERROR watchdog"); quit() end)

  -- 1. Nothing real is touched: in-memory settings, no AppleScript, no URL opening, no input tap, no reload.
  local memory = {}
  FOCUS_LIVE.settings = memory
  hs.settings.get = function(key) return memory[key] end
  hs.settings.set = function(key, value) memory[key] = value end
  hs.settings.clear = function(key) memory[key] = nil; return true end
  hs.osascript.applescript = function(script)
    if script:find("return {u, id of selectedTab}", 1, true) then return true, { "https://example.com/", "tab-1" } end
    return true, false
  end
  hs.urlevent.openURL = function() return true end
  hs.urlevent.openURLWithBundle = function() return true end
  FOCUS_LIVE.taps = 0
  hs.eventtap.new = function()
    FOCUS_LIVE.taps = FOCUS_LIVE.taps + 1
    local tap = { enabled = false }
    function tap:start() self.enabled = true; return self end
    function tap:stop() self.enabled = false; return self end
    function tap:isEnabled() return self.enabled end
    return tap
  end
  hs.reload = function() log("FAIL reload called") end
  hs.closeConsole()

  -- 2. The clock's action is a fake, so nothing is locked or drawn.
  local clocked = { activations = 0 }
  local function fakeClocked()
    local action = { name = CLOCKED }
    function action.activate(_, release) clocked.activations, clocked.release = clocked.activations + 1, release end
    function action.resume(release) clocked.release = release end
    function action.isPreviewing() return false end
    function action.stop() end
    return action
  end
  local realDofile = dofile
  dofile = function(path, ...)
    if type(path) == "string" and path:match("/action_lock_input_temporarily/action%.lua$") then return fakeClocked end
    return realDofile(path, ...)
  end

  -- 3. The clock: the first os.date("*t") sees Tuesday 14:44, every later one Tuesday 14:45.
  local realDate, dateCalls = os.date, 0
  os.date = function(format, time)
    if format == "*t" and time == nil then
      dateCalls = dateCalls + 1
      return { year = 2026, month = 12, day = 15, hour = 14, min = dateCalls == 1 and 44 or 45, sec = 0, wday = 3,
        yday = 349, isdst = false }
    end
    return realDate(format, time)
  end

  -- 4. Load main.lua with the default config plus the time trigger (options.config: no file watcher).
  local config = dofile(FOCUS_ROOT .. "/config.lua")
  config.time_trigger = { on = true, at = "14:45", days = "weekdays", actions = { [CLOCKED] = true } }
  local focus = assert(loadfile(FOCUS_ROOT .. "/main.lua"))({ config = config })
  log("PASS loaded")

  local function saved()
    local value = memory["focus.activeActions.v1"]
    return type(value) == "table" and type(value.names) == "table" and table.concat(value.names, ",") or ""
  end
  expect("nothing started at load (14:44)", clocked.activations == 0 and saved() == "" and memory[LAST_DAY_KEY] == nil
    and dateCalls == 1)
  expect("the clock is built and its action loaded but not switched on",
    focus.clock ~= nil and focus.actions[CLOCKED] ~= nil
    and not table.concat(focus.engine.status().enabled, ","):find(CLOCKED, 1, true))
  expect("the clock checks every 30 s", focus.engine.clockTimer ~= nil)

  FOCUS_LIVE.timers.check = hs.timer.doAfter(1, guarded(function()
    expect("checkClock at 14:45 returns true", focus.engine.checkClock() == true)
    expect("it started the fake action (" .. saved() .. ")", clocked.activations == 1 and saved() == CLOCKED)
    expect("it saved the day (" .. tostring(memory[LAST_DAY_KEY]) .. ")", memory[LAST_DAY_KEY] == "2026-12-15")
    expect("the lockdown is on", focus.engine.status().lockedDown == true and FOCUS_LIVE.taps >= 1)
    expect("no Focus test menu", focus.testUIMenu == nil)
    expect("a second check starts nothing new", focus.engine.checkClock() == false and clocked.activations == 1)
    local status = focus.engine.status()
    log("status: clock=" .. tostring(status.clock) .. " active=" .. table.concat(status.active, ","))

    expect("the release ends the lockdown", clocked.release() == true and focus.engine.status().lockedDown == false)
    pcall(focus.engine.stop)                   -- leave nothing running before quitting
    for _, binding in pairs(focus.hotkeys) do pcall(binding.delete, binding) end
    quit()
  end))
end)()
