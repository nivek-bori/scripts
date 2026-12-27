-- Start and stop configured triggers. Timing and action lifecycle belong to their respective modules.
return function(parts)
  local engine = {}
  local call, lifecycle, grace = parts.call, parts.lifecycle, parts.grace
  local clock = parts.clock
  local suspended, stopped = false, false
  local schedules = {}

  lifecycle.onChange = function() if engine.onChange then engine.onChange() end end

  function engine.inactiveReason()
    if stopped or suspended then return "paused" end
    if lifecycle.previewing() then return "preview" end
    if lifecycle.isLockedDown() then return "locked_down" end
  end

  function engine.clockUnavailable()
    return stopped or suspended or lifecycle.previewing()
  end

  function engine.fire(sighting)
    if stopped or suspended or lifecycle.previewing() then return false end
    grace.breakStretch(false)
    return parts.fireDistraction(sighting) == true
  end

  function engine.poll()
    return call("rule_detector").fired
  end

  function engine.fireClock() return call("fire_clock") end
  function engine.checkClock() return call("check_clock") end

  local function checkClockSafely()
    local ok, result = pcall(engine.checkClock)
    if not ok then print("[focus] " .. tostring(result)) end
    return ok and result == true
  end

  local function invokeScheduled(name, parameters)
    if stopped or (suspended and name ~= "rule_detector") then return end
    return call(name, parameters)
  end

  function engine.start()
    if engine.appWatcher then return end
    suspended, stopped = false, false
    lifecycle.resume(parts.selected)
    local appEvents = hs.application.watcher
    engine.appWatcher = appEvents.new(function(_, event, app)
      if stopped then return end
      if (event == appEvents.activated and (not app or app:bundleID() ~= parts.bundleID))
        or (event == appEvents.terminated and app and app:bundleID() == parts.bundleID) then
        grace.breakStretch(false)
        if parts.onAppExit then parts.onAppExit() end
      end
    end):start()

    for _, spec in ipairs(parts.intervals) do
      local scheduler = parts.makeInterval(spec, invokeScheduled, hs.timer.new, function(err)
        print("[focus] " .. tostring(err))
      end)
      schedules[#schedules + 1] = scheduler
      local timer = scheduler.start()
      if spec.action == "rule_detector" then engine.pollTimer = timer end
      if spec.action == "check_clock" then engine.clockTimer = timer end
    end
    if engine.clockTimer then checkClockSafely() end
  end

  function engine.pause(suspend)
    if stopped then return end
    if suspend then suspended = true end
    grace.breakStretch(false)
    lifecycle.pause()
  end

  function engine.wake()
    if stopped then return end
    suspended = false
    if not checkClockSafely() then lifecycle.restoreLockdown() end
  end

  function engine.stop()
    stopped = true
    for _, schedule in ipairs(schedules) do schedule.stop() end
    schedules, engine.clockTimer = {}, nil
    if engine.appWatcher then pcall(engine.appWatcher.stop, engine.appWatcher); engine.appWatcher = nil end
    lifecycle.stop()
    grace.stop()
  end

  function engine.status()
    return { trigger = grace.name, enabled = parts.distractionNames, active = lifecycle.activeNames(),
      lockedDown = lifecycle.isLockedDown(), clock = clock and clock.next(os.date("*t")) or nil }
  end

  return engine
end
