-- Persist and coordinate active actions. Completion policy is injected by the caller.
local SAVE_FAILED = "The pending block could not be saved. Retrying while distractions stay blocked."

return function(parts)
  local all, store, lockdown = parts.actions, parts.activeActions, parts.lockdown
  local log = parts.log or function() end
  local lifecycle = {}
  local names = {}
  for name in pairs(all) do names[#names + 1] = name end
  table.sort(names)

  local sessions, pending, noticeSent = {}, {}, {}
  local upkeepTimer
  local batchDepth = 0
  local stopped = false

  local function needsDistractionLockdown()
    for _, name in ipairs(store.names()) do
      if not all[name] or all[name].blocksDistractions ~= false then return true end
    end
    return false
  end

  local function changed()
    if lifecycle.onChange then pcall(lifecycle.onChange) end
  end

  local function sendNotice()
    local text = {}
    if not store.inSync() then text[#text + 1] = SAVE_FAILED end
    local lockdownNotice = lockdown.notice()
    if lockdownNotice then text[#text + 1] = lockdownNotice end
    local message = #text > 0 and table.concat(text, " ") or nil
    for _, name in ipairs(names) do
      local action = all[name]
      if store.isActive(name) and type(action.setNotice) == "function" and noticeSent[name] ~= message then
        noticeSent[name] = message
        pcall(action.setNotice, message)
      end
    end
  end

  local function stopUpkeep()
    if upkeepTimer then upkeepTimer:stop(); upkeepTimer = nil end
  end

  local function onBlocked(sighting)
    for _, name in ipairs(names) do
      local action = all[name]
      if store.isActive(name) and type(action.onDistractionBlocked) == "function" then
        pcall(action.onDistractionBlocked, sighting)
      end
    end
    if lifecycle.onDistractionBlocked then pcall(lifecycle.onDistractionBlocked, sighting) end
  end

  local function settle(name)
    local completion = pending[name]
    if not store.deactivate(name) then
      lifecycle.startUpkeep()
      return false
    end
    sessions[name], pending[name], noticeSent[name] = nil, nil, nil
    log("%s released", name)
    if completion and completion.result ~= nil and parts.onComplete then
      local ok, err = pcall(parts.onComplete, name, completion.result)
      if not ok then print("[focus] " .. tostring(err)) end
    end
    if batchDepth == 0 then
      if not needsDistractionLockdown() then lockdown.stop() end
      if not store.any() then stopUpkeep() end
      changed()
    end
    return true
  end

  local function upkeep()
    if stopped then return end
    if not store.inSync() then store.retry() end
    for _, name in ipairs(store.names()) do
      if pending[name] then settle(name) end
    end
    sendNotice()
    if not store.any() and store.inSync() then stopUpkeep() end
  end

  function lifecycle.startUpkeep()
    if not upkeepTimer then upkeepTimer = hs.timer.doEvery(2, upkeep) end
  end

  function lifecycle.restoreLockdown()
    if stopped or not store.any() then return end
    if needsDistractionLockdown() then
      lockdown.start(onBlocked, sendNotice)
      lockdown.check(true)
    else
      lockdown.stop()
    end
    lifecycle.startUpkeep()
    sendNotice()
  end

  -- Stage synchronous results until startup returns. A refused or throwing startup
  -- retires the pending entry and discards any result it attempted to report.
  local function begin(name, fn, ...)
    local session = { starting = true }
    sessions[name], noticeSent[name] = session, nil
    local function release(result)
      if stopped or sessions[name] ~= session then return true end
      if not pending[name] then pending[name] = { result = result } end
      if session.starting then return false end
      return settle(name)
    end
    local ok, result = pcall(fn, release, ...)
    session.starting = false
    if not ok then
      print("[focus] " .. name .. " could not start: " .. tostring(result))
      hs.alert.show("Focus · " .. name .. " could not start.")
    end
    if not ok or result == false then
      -- Invalidate callbacks from the failed activation, even while retiring its saved entry.
      sessions[name] = nil
      pending[name] = {}
    end
    if pending[name] then settle(name) end
    return ok and result ~= false
  end

  function lifecycle.batch(fn)
    batchDepth = batchDepth + 1
    local ok, result = pcall(fn)
    batchDepth = batchDepth - 1
    if batchDepth == 0 then
      if store.any() then lifecycle.restoreLockdown() else lockdown.stop(); stopUpkeep() end
      changed()
    end
    if not ok then error(result, 0) end
    return result
  end

  function lifecycle.activate(name, sighting)
    if stopped or not all[name] then return false end
    local action = all[name]
    if store.isActive(name) then
      if type(action.onDistractionBlocked) == "function" then pcall(action.onDistractionBlocked, sighting) end
      return false
    end
    local function start()
      store.activate(name)
      log("%s activated", name)
      return begin(name, function(release) return action.activate(sighting, release) end)
    end
    if batchDepth > 0 then return start() end
    return lifecycle.batch(start)
  end

  function lifecycle.resume(selected)
    stopped = false
    lifecycle.batch(function()
      for _, name in ipairs(store.names()) do
        local action = all[name]
        if selected[name] and action and type(action.resume) == "function" then
          log("%s resumed", name)
          begin(name, action.resume)
        else
          pending[name] = {}
          settle(name)
        end
      end
    end)
  end

  function lifecycle.previewing()
    for _, name in ipairs(names) do
      local action = all[name]
      if type(action.isPreviewing) == "function" then
        local ok, yes = pcall(action.isPreviewing)
        if ok and yes then return true end
      end
    end
    return false
  end

  local function stopActions(includingActive)
    for _, name in ipairs(names) do
      if includingActive or not store.isActive(name) then
        local action = all[name]
        if type(action.stop) == "function" then pcall(action.stop) end
      end
    end
  end

  function lifecycle.pause() stopActions(false) end

  function lifecycle.stop()
    stopped = true
    sessions, pending, noticeSent = {}, {}, {}
    stopUpkeep()
    lockdown.stop()
    stopActions(true)
  end

  function lifecycle.isLockedDown() return store.any() end
  function lifecycle.activeNames() return store.names() end

  return lifecycle
end
