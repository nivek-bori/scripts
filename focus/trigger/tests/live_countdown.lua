-- View-only live check of trigger/grace_countdown.lua, run inside a throwaway Hammerspoon started by live_countdown.sh.
-- Loads that one file with in-memory settings: no main.lua, no hotkeys, no menu, no AppleScript, no real settings.
local logPath = FOCUS_LIVE_DIR .. "/log.txt"
local function log(line)
  local file = io.open(logPath, "a")
  if file then file:write(line, "\n"); file:close() end
end
local pid = hs.processInfo.processID
log("SENTINEL pid=" .. tostring(pid))
pcall(hs.closeConsole)

FOCUS_LIVE = { timers = {} }                 -- global, so neither the timers nor the countdown are collected
local exiting = false
local function quit()
  if exiting then return end
  exiting = true
  if FOCUS_LIVE.countdown then pcall(FOCUS_LIVE.countdown.stop) end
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
local function expect(name, condition, detail)
  log((condition and "PASS " or "FAIL ") .. name .. (detail and (" · " .. detail) or ""))
end
local function later(name, seconds, fn) FOCUS_LIVE.timers[name] = hs.timer.doAfter(seconds, guarded(fn)) end

-- This process's windows above the normal level, below the menu bar's (its status item lives at 25).
local function myWindows()
  local found, others = {}, {}
  for _, info in ipairs(hs.window.list() or {}) do
    if info.kCGWindowOwnerPID == pid then
      local layer = info.kCGWindowLayer or 0
      if layer > 0 and layer < 24 then found[#found + 1] = info else others[#others + 1] = info end
    end
  end
  return found, others
end
local function bounds(info)
  local b = info.kCGWindowBounds or {}
  return { x = b.X, y = b.Y, w = b.Width, h = b.Height }
end
local function describe(b) return string.format("x=%s y=%s w=%s h=%s", b.x, b.y, b.w, b.h) end

guarded(function()
  FOCUS_LIVE.timers.watchdog = hs.timer.doAfter(15, function() log("ERROR watchdog"); quit() end)

  local memory = {}                          -- the countdown's settings, in memory only
  local settings = {
    get = function(key) return memory[key] end,
    set = function(key, value) memory[key] = value end,
  }
  local countdown = dofile(FOCUS_ROOT .. "/trigger/grace_countdown.lua")(settings)
  FOCUS_LIVE.countdown = countdown
  countdown.update(600 * 1e9, true)
  log("shown: " .. tostring(countdown.text()) .. " · HelveticaNeue-Light available: "
    .. tostring(hs.styledtext.validFont("HelveticaNeue-Light")))

  later("first", 1.2, function()
    local found, others = myWindows()
    for _, info in ipairs(others) do
      log(string.format("(not counted: layer %s, %s)", tostring(info.kCGWindowLayer), describe(bounds(info))))
    end
    expect("one window of this process above the normal level", #found == 1, tostring(#found) .. " found")
    local info = found[1]
    if info then
      local b = bounds(info)
      local f = hs.screen.mainScreen():frame()
      log("window " .. describe(b) .. " · layer " .. tostring(info.kCGWindowLayer) .. " · screen frame " .. describe(f))
      expect("right edge within 12 points of the screen frame's", math.abs((f.x + f.w) - (b.x + b.w)) <= 12)
      expect("top within 12 points of the screen frame's", math.abs(b.y - f.y) <= 12)
      expect("at most 220 wide and 100 high", b.w <= 220 and b.h <= 100)
      local image = hs.window.snapshotForID(info.kCGWindowNumber, true)
      local path = FOCUS_LIVE_DIR .. "/countdown.png"
      local saved = image and image:saveToFile(path)
      expect("snapshot saved", saved == true)
      if saved then os.execute("cp '" .. path .. "' /tmp/focus-countdown.png") end
    end
    local text = countdown.text()
    expect("it is counting", text == "9:59" or text == "9:58", tostring(text))

    countdown.update(120 * 1e9, false)
    later("held", 1.2, function()
      expect("a held value stays", countdown.text() == "2:00", tostring(countdown.text()))
      countdown.hide()
      later("hidden", 0.4, function()
        expect("hidden: no window listed", #myWindows() == 0)
        memory["focus.countdownPosition.v1"] = { x = 240, y = 180 }
        countdown.update(60 * 1e9, false)
        later("placed", 0.4, function()
          local placed = myWindows()[1]
          local b = placed and bounds(placed) or {}
          expect("a saved position is used", b.x == 240 and b.y == 180, describe(b))
          expect("shows 1:00", countdown.text() == "1:00", tostring(countdown.text()))
          countdown.hide()
          quit()
        end)
      end)
    end)
  end)
end)()
