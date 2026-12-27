-- Isolated live check of the test shortcuts, run inside a throwaway Hammerspoon started by live_shortcuts.sh.
-- Real hotkeys and posted key events; settings, AppleScript, URL opening, the input tap and reload are replaced.
local logPath = FOCUS_LIVE_DIR .. "/log.txt"
local function log(line)
  local file = io.open(logPath, "a")
  if file then file:write(line, "\n"); file:close() end
end
log("SENTINEL pid=" .. tostring(hs.processInfo.processID))
pcall(hs.closeConsole)

FOCUS_LIVE = { timers = {} }                 -- global, so the timers are not collected
local exiting = false
local function quit()
  if exiting then return end
  exiting = true
  if hs.shutdownCallback then
    local ok, err = pcall(hs.shutdownCallback)
    if not ok then log("ERROR shutdown " .. tostring(err)) end
  end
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
local function later(name, seconds, fn) FOCUS_LIVE.timers[name] = hs.timer.doAfter(seconds, guarded(fn)) end

guarded(function()
  FOCUS_LIVE.timers.watchdog = hs.timer.doAfter(12, function() log("ERROR watchdog"); quit() end)

  -- 1. Nothing real is touched. hs.hotkey.bind and hs.eventtap.keyStroke stay real.
  local memory = {}
  hs.settings.get = function(key) return memory[key] end
  hs.settings.set = function(key, value) memory[key] = value end
  hs.settings.clear = function(key) memory[key] = nil; return true end
  hs.osascript.applescript = function(script)
    if script:find("return {u, id of selectedTab}", 1, true) then return true, { "https://example.com/", "tab-1" } end
    return true, false
  end
  hs.urlevent.openURL = function() return true end
  hs.urlevent.openURLWithBundle = function() return true end
  hs.eventtap.new = function()
    local tap = { enabled = false }
    function tap:start() self.enabled = true; return self end
    function tap:stop() self.enabled = false; return self end
    function tap:isEnabled() return self.enabled end
    return tap
  end
  hs.reload = function() log("FAIL reload called") end

  -- 2. The real config with both shortcuts (options.config: no file watcher), and no time trigger, so a weekday
  -- run after 2:45 PM does not start a clock action.
  local config = dofile(FOCUS_ROOT .. "/config.lua")
  config.time_trigger = nil
  config.shortcuts = { proof_window = { "ctrl", "alt", "cmd", "f" }, test_grace_countdown = { "ctrl", "alt", "cmd", "g" } }
  local focus = assert(loadfile(FOCUS_ROOT .. "/main.lua"))({ config = config })
  log("PASS loaded (trigger " .. tostring(focus.trigger.name) .. ")")
  expect("both shortcuts are in focus.hotkeys",
    focus.hotkeys.proof_window ~= nil and focus.hotkeys.test_grace_countdown ~= nil)
  expect("focus.shortcutLabels.proof_window is ⌃⌥⌘F", focus.shortcutLabels.proof_window == "⌃⌥⌘F")
  local proof = focus.proofAction
  expect("the selected proof action is require_progress_proof", proof ~= nil and proof == focus.actions.require_progress_proof)

  -- 3. ⌃⌥⌘F opens the proof preview, and ⌃⌥⌘F again closes it.
  later("f", 1, function()
    hs.eventtap.keyStroke({ "ctrl", "alt", "cmd" }, "f", 20000)
    later("fCheck", 1.3, function()
      expect("posted ⌃⌥⌘F -> proof preview open", proof.isPreviewing() == true)
      hs.eventtap.keyStroke({ "ctrl", "alt", "cmd" }, "f", 20000)
      later("fAgainCheck", 1, function()
        expect("posted ⌃⌥⌘F again -> proof preview closed", proof.isPreviewing() == false)

        -- 4. ⌃⌥⌘G shows the countdown preview.
        later("g", 0.7, function()
          hs.eventtap.keyStroke({ "ctrl", "alt", "cmd" }, "g", 20000)
          later("gCheck", 1, function()
            expect("posted ⌃⌥⌘G -> countdown preview showing (" .. tostring(focus.countdown and focus.countdown.text()) .. ")",
              focus.countdown ~= nil and focus.countdown.text() ~= nil)

            -- 5. The old shortcuts do nothing.
            later("t", 0.5, function()
              hs.eventtap.keyStroke({ "ctrl", "alt", "cmd" }, "t", 20000)
              later("p", 1, function()
                hs.eventtap.keyStroke({ "ctrl", "alt", "cmd" }, "p", 20000)
                later("tpCheck", 1, function()
                  expect("posted ⌃⌥⌘T and ⌃⌥⌘P -> proof preview not open", proof.isPreviewing() == false)
                  quit()                       -- 6. shutdown callback, EXIT, quit
                end)
              end)
            end)
          end)
        end)
      end)
    end)
  end)
end)()
