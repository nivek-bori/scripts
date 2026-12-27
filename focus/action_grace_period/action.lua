local ALLOWANCE_NS <const> = 600 * 1000000000
local SAVE_INTERVAL_NS <const> = 5 * 1000000000
local IMPULSE_BUFFER_NS <const> = 5 * 1000000000

return function(host)
  local memory, countdown = host.memory, host.countdown
  local immediate = host.mode == "immediate"
  local used, stretch = 0, nil
  local saved = not immediate and memory and memory.load()
  if type(saved) == "number" and saved == saved and saved > 0 then
    used = math.min(saved, ALLOWANCE_NS)
  end
  local lastSaved = used
  if host.exhausted and not immediate then used = ALLOWANCE_NS end
  -- When this exhaustion first started its consequences; ones resumed from before a reload count from now.
  local expiredAt = used == ALLOWANCE_NS and host.resumed and host.now() or nil
  local retrySave = false

  local function save(force)
    if immediate or not memory then return true end
    if not force and not retrySave and used - lastSaved < SAVE_INTERVAL_NS then return true end
    local ok, result = pcall(memory.save, used)
    if ok and result ~= false then
      lastSaved, retrySave = used, false
      return true
    end
    retrySave = true
    return false
  end

  local grace = { name = immediate and "immediate_trigger" or "grace_trigger" }

  function grace.allowsImpulse(now)
    if immediate then return true end
    return expiredAt ~= nil and now - expiredAt > IMPULSE_BUFFER_NS
  end

  function grace.hideCountdown()
    if countdown then pcall(countdown.hide) end
  end

  function grace.breakStretch(unconfirmed)
    stretch = nil
    save(used ~= lastSaved)
    if not countdown then return end
    if unconfirmed then
      local ok, showing = pcall(countdown.isShowing)
      if ok and showing then pcall(countdown.update, ALLOWANCE_NS - used, false) end
    else
      grace.hideCountdown()
    end
  end

  local function reset()
    used, stretch, expiredAt = 0, nil, nil
    grace.hideCountdown()
    return save(true)
  end

  local function observe(parameters)
    local now = parameters.observed_at_ns
    if not parameters.is_distraction_open or parameters.status == "unconfirmed" then
      grace.breakStretch(parameters.status == "unconfirmed")
      return false
    end
    if immediate then return host.expire(parameters.sighting) == true end

    local current = stretch
    if not current then
      current = { lastSeen = now, completed = {} }
      stretch = current
    elseif now > current.lastSeen then
      used = math.min(ALLOWANCE_NS, used + now - current.lastSeen)
      current.lastSeen = now
    end
    save(used == ALLOWANCE_NS and used ~= lastSaved)
    if used < ALLOWANCE_NS then
      if countdown then pcall(countdown.update, ALLOWANCE_NS - used, true) end
      return false
    end
    if current.fired then return false end

    grace.hideCountdown()
    expiredAt = expiredAt or now
    local dispatched, complete = host.expire(parameters.sighting, current.completed)
    current.fired = dispatched == true and complete ~= false
    return dispatched == true
  end

  grace.observation = {
    parameters = {
      is_distraction_open = { type = "boolean" },
      observed_at_ns = { type = "number" },
      sighting = { type = "table", optional = true },
      status = { type = "string", optional = true },
    },
    outputs = { fired = "boolean, true when consequence actions were dispatched" },
    code = observe,
  }
  grace.resetAction = {
    parameters = {},
    outputs = { saved = "boolean, true when the refill is saved" },
    code = reset,
  }

  if host.exhausted then save(used ~= lastSaved) end

  if not immediate then
    function grace.remaining() return ALLOWANCE_NS - used end
  end

  function grace.stop()
    grace.breakStretch(false)
    if countdown then pcall(countdown.stop) end
  end

  return grace
end
