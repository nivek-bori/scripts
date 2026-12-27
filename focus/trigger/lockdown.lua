-- While any action is active: remove listed distractions on sight in Dia or Safari, with no grace,
-- and swallow input to a browser that shows one. Other apps are never looked at or blocked.
-- onBlocked hears only a real sighting that was removed; a tab that could not be read blocks input silently.
local CHECK_EVERY_NS = 0.5 * 1e9
local WATCHER_FAILED = "Couldn’t monitor app changes. Retrying."
local TAP_FAILED = "The input lock could not start. Retrying."

return function(distractions, inputGuard, log)
  log = log or function() end
  local lockdown = {}
  local active, checking = false, false
  local onBlocked, onNotice
  local watcher, watcherFailed, tap, tapError
  local checkTimer, upkeepTimer
  local blockedPID, unreadablePID
  local nextCheck = 0
  local lastNotice
  local appEvents = hs.application.watcher
  local flagsChanged = hs.eventtap.event.types.flagsChanged

  local function stopHandle(handle)
    if handle then pcall(handle.stop, handle) end
  end

  function lockdown.notice()
    local parts = {}
    if watcherFailed then parts[#parts + 1] = WATCHER_FAILED end
    if tapError then parts[#parts + 1] = tapError end
    return #parts > 0 and table.concat(parts, " ") or nil
  end

  local function report()
    local text = lockdown.notice()
    if text == lastNotice then return end
    lastNotice = text
    if onNotice then pcall(onNotice, text) end
  end

  function lockdown.blocksInput(event)
    if not blockedPID then return false end
    local front = hs.application.frontmostApplication()
    if front and front:pid() == blockedPID then return true end
    local properties = hs.eventtap.event.properties
    local key = properties and properties.eventTargetUnixProcessID
    if not key or not event then return false end
    local ok, target = pcall(event.getProperty, event, key)
    return ok and target == blockedPID
  end

  local function checkApp(app)
    local ok, sighting, status = pcall(distractions.lookAt, app)
    if not active then return end
    if not ok then
      print("[focus] could not check the active tab: " .. tostring(sighting))
      sighting, status = nil, "unconfirmed"
    end

    local pid = app:pid()
    if status == "clear" then
      if blockedPID == pid then blockedPID = nil end
      return
    end
    blockedPID = pid
    if status == "distraction" and sighting then
      log("lockdown removed %s", tostring(sighting.host))
      pcall(distractions.remove, sighting)
      if onBlocked then pcall(onBlocked, sighting) end
    else
      -- The tab could not be read (Dia busy, the read timed out): input to the browser stays blocked until a
      -- read succeeds, with one alert per browser. onBlocked is not called, because nothing was seen or closed,
      -- so no action's window is brought forward for it.
      if unreadablePID ~= pid then
        unreadablePID = pid
        hs.alert.show("Focus · Couldn’t check the active tab in " .. app:name() .. ".")
      end
    end
  end

  function lockdown.check(force)
    if not active or checking then return end
    local app = hs.application.frontmostApplication()
    if not app then return end
    local bundleID = app:bundleID()
    if bundleID ~= distractions.bundleID and bundleID ~= distractions.safariBundleID then return end
    local now = hs.timer.absoluteTime()
    if not force and now < nextCheck then return end
    nextCheck = now + CHECK_EVERY_NS

    checking = true
    local ok, err = pcall(checkApp, app)
    checking = false
    if not ok then error(err, 0) end
  end

  -- Starts the app watcher and the input tap if either is missing, and replaces an unhealthy tap.
  local function restore()
    if not watcher then
      local ok, started = pcall(function()
        return appEvents.new(function(_, event)
          if event == appEvents.activated then lockdown.check(true) end
        end):start()
      end)
      watcher = ok and started or nil
      watcherFailed = watcher == nil
    end
    if tap then
      local ok, healthy = pcall(inputGuard.isHealthy, tap)
      if not ok or not healthy then
        stopHandle(tap)
        tap = nil
      end
    end
    if not tap then
      local ok, started, message = pcall(inputGuard.start, function(event, kind)
        if kind == flagsChanged then return false end
        local checked, block = pcall(lockdown.blocksInput, event)
        return checked and block == true
      end)
      if ok and started then
        tap, tapError = started, nil
      else
        -- The notice is shown inside an action's window, so the guard's own "Focus · " prefix is dropped.
        tapError = (ok and type(message) == "string" and (message:gsub("^Focus · ", ""))) or TAP_FAILED
      end
    end
  end

  function lockdown.start(blocked, notice)
    onBlocked, onNotice = blocked, notice
    if active then return end
    active = true
    restore()
    checkTimer = hs.timer.doEvery(1, function() lockdown.check() end)
    upkeepTimer = hs.timer.doEvery(2, function()
      if not active then return end
      restore()
      report()
    end)
    report()
  end

  function lockdown.stop()
    active = false
    stopHandle(checkTimer); checkTimer = nil
    stopHandle(upkeepTimer); upkeepTimer = nil
    stopHandle(watcher); watcher = nil
    stopHandle(tap); tap = nil
    watcherFailed, tapError = false, nil
    blockedPID, unreadablePID = nil, nil
    nextCheck = 0
    report()
    onBlocked, onNotice = nil, nil
  end

  function lockdown.isActive() return active end

  return lockdown
end
