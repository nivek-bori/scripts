-- Isolated live smoke test, run inside a throwaway Hammerspoon started by live_smoke.sh (never the real config).
-- Settings, AppleScript, URL opening and the input tap are replaced before the project loads; it fires once and quits.
local logPath = FOCUS_LIVE_DIR .. "/log.txt"
local function log(line)
  local file = io.open(logPath, "a")
  if file then file:write(line, "\n"); file:close() end
end
log("SENTINEL")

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

  -- 2. Load main.lua with the default config and the trigger under test (options.config: no file watcher).
  local config = dofile(FOCUS_ROOT .. "/config.lua")
  config.distraction_trigger.trigger = FOCUS_LIVE_TRIGGER
  config.time_trigger = nil                    -- a weekday run after 2:45 PM must not start a clock action
  config.shortcuts = { proof_window = { "ctrl", "alt", "cmd", "f" } }
  local focus = assert(loadfile(FOCUS_ROOT .. "/main.lua"))({ config = config })
  log("PASS loaded")

  local status = focus.status()
  log(string.format("status: trigger=%s enabled=%s active=%s lockedDown=%s", status.trigger,
    table.concat(status.enabled, ","), table.concat(status.active, ","), tostring(status.lockedDown)))
  expect("trigger is " .. FOCUS_LIVE_TRIGGER, focus.trigger.name == FOCUS_LIVE_TRIGGER and status.trigger == FOCUS_LIVE_TRIGGER)
  expect("remove_distraction and require_progress_proof are loaded",
    focus.actions.remove_distraction ~= nil and focus.actions.require_progress_proof ~= nil)
  expect("the switched-off input lock is not loaded", focus.actions.lock_input_temporarily == nil)
  expect("the one-stage proof is selected", focus.proofAction == focus.actions.require_progress_proof)
  expect("no Focus test menu; proof window shortcut and Raycast APIs exist",
    focus.testUIMenu == nil and focus.hotkeys.proof_window ~= nil and focus.shortcutLabels.proof_window == "⌃⌥⌘F"
    and type(focus.preview) == "function" and type(focus.previewSuccessNotice) == "function")
  expect("no file watcher with options.config", focus.configWatcher == nil)

  local function saved()
    local value = memory["focus.activeActions.v1"]
    return type(value) == "table" and value.version == 1 and type(value.names) == "table"
      and table.concat(value.names, ",") or ""
  end

  -- 3. Fire once, then shut the proof down: it must stay saved as active.
  FOCUS_LIVE.timers.fire = hs.timer.doAfter(1, guarded(function()
    expect("focus.fire returns true", focus.fire("https://www.youtube.com/watch?v=x") == true)
    expect("only require_progress_proof is saved as active (" .. saved() .. ")", saved() == "require_progress_proof")
    expect("locked down", focus.engine.status().lockedDown == true)
    expect("the lockdown's tap is the fake one", FOCUS_LIVE.taps >= 1)

    FOCUS_LIVE.timers.stop = hs.timer.doAfter(1, guarded(function()
      focus.actions.require_progress_proof.stop()
      expect("stop() leaves the proof saved as active (" .. saved() .. ")", saved() == "require_progress_proof")
      pcall(focus.engine.stop)                 -- leave nothing running before quitting
      quit()
    end))
  end))
end)()
