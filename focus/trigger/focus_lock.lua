local TICK_SECONDS = 0.2

return function(guard, view, options)
  options = options or {}
  local types = hs.eventtap.event.types
  local ownPID = hs.processInfo.processID
  local commands = { a = true, c = true, v = true, x = true, z = true }
  for _, key in ipairs(options.commands or {}) do commands[key] = true end
  local lock = {}
  local stopped, pressedInside = false, false
  local tap, timer, watcher

  local function shouldBlock(event, kind)
    if stopped or view.status() ~= "ready" then return false end
    if kind == types.mouseMoved then return false end
    if not view.isFocused() then return true end
    local target = event:getProperty(hs.eventtap.event.properties.eventTargetUnixProcessID)
    if target and target ~= 0 and target ~= ownPID then return true end
    if kind == types.leftMouseDown or kind == types.leftMouseUp or kind == types.leftMouseDragged
        or kind == types.scrollWheel then
      local inside = view.contains(event:location())
      if kind == types.leftMouseDown then pressedInside = inside end
      local finishing = options.keepDrags and pressedInside
        and (kind == types.leftMouseUp or kind == types.leftMouseDragged)
      return not (inside or finishing)
    end
    if kind == types.flagsChanged then return false end
    if kind ~= types.keyDown and kind ~= types.keyUp then return true end
    local flags = event:getFlags()
    local key = hs.keycodes.map[event:getKeyCode()]
    if flags.ctrl or key == "escape" or type(key) == "string" and key:match("^f%d+$") then return true end
    if not flags.cmd then return false end
    return flags.alt or not commands[key]
  end

  function lock.stopTap()
    local running = tap
    tap = nil
    if running then pcall(running.stop, running) end
  end

  function lock.startTap()
    if stopped then return false end
    if tap and not guard.isHealthy(tap) then lock.stopTap() end
    if tap then return true end
    local message
    tap, message = guard.start(shouldBlock)
    return tap ~= nil, message
  end

  function lock.present()
    if not stopped and view.status() == "ready" and not view.isFocused() then view.show() end
  end

  function lock.start(tick)
    timer = hs.timer.doEvery(TICK_SECONDS, function()
      if not stopped then tick() end
    end)
    watcher = hs.application.watcher.new(function(_, event)
      if event == hs.application.watcher.activated then lock.present() end
    end)
    watcher:start()
  end

  function lock.stop()
    stopped = true
    lock.stopTap()
    if watcher then pcall(watcher.stop, watcher); watcher = nil end
    if timer then pcall(timer.stop, timer); timer = nil end
  end

  return lock
end
