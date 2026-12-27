-- Accept the old maps at the boundary, then use a single actions/time-triggers model.
local LEGACY_PROOF, PROOF = "require_progress_proof", "require_proof_blocker"
local DEFAULT_INTERVAL = { interval = 1, action = "rule_detector" }
local ACTION_KEYS = { grace_period = true, rule_detector = true }
local GRACE_KEYS = { mode = true, consequences = true }
local TIME_KEYS = { intervals = true, daily = true }
local INTERVAL_KEYS = { interval = true, action = true, parameters = true }

local function fail(message) error("Focus config: " .. message, 0) end

local function fields(value, label, keys)
  if type(value) ~= "table" then fail(label .. " must be a table.") end
  for key in pairs(value) do
    if not keys[key] then fail("unknown " .. label .. " setting " .. tostring(key) .. ".") end
  end
end

local function canonicalName(name)
  return name == LEGACY_PROOF and PROOF or name
end

local function canonicalMap(map)
  local result = {}
  for name, value in pairs(map) do
    local canonical = canonicalName(name)
    if result[canonical] ~= nil and result[canonical] ~= value then
      fail("conflicting selections for " .. canonical .. ".")
    end
    result[canonical] = value
  end
  return result
end

return function(config, validate, known)
  local legacy = config
  local intervals = { DEFAULT_INTERVAL }
  if type(config) == "table" and (config.actions ~= nil or config.time_triggers ~= nil) then
    if config.distraction_trigger ~= nil or config.time_trigger ~= nil then
      fail("use either actions and time_triggers or the legacy trigger settings.")
    end
    fields(config, "config", { actions = true, time_triggers = true, rules = true, shortcuts = true })
    fields(config.actions, "actions", ACTION_KEYS)
    local detector = config.actions.rule_detector or { consequences = {} }
    fields(detector, "actions.rule_detector", { consequences = true })
    local grace = config.actions.grace_period
    fields(grace, "actions.grace_period", GRACE_KEYS)
    if grace.mode ~= "grace" and grace.mode ~= "immediate" then
      fail('actions.grace_period.mode must be "grace" or "immediate".')
    end
    local time = config.time_triggers or {}
    fields(time, "time_triggers", TIME_KEYS)
    legacy = {
      distraction_trigger = { trigger = grace.mode .. "_trigger", actions = grace.consequences,
        immediate_actions = detector.consequences },
      time_trigger = time.daily, rules = config.rules, shortcuts = config.shortcuts,
    }
    if time.intervals ~= nil then
      if type(time.intervals) ~= "table" then fail("time_triggers.intervals must be a list.") end
      local count, detector = 0, false
      intervals = {}
      for _ in pairs(time.intervals) do count = count + 1 end
      for index = 1, count do
        local spec = time.intervals[index]
        fields(spec, "interval " .. index, INTERVAL_KEYS)
        if type(spec.interval) ~= "number" or not (spec.interval > 0 and spec.interval < math.huge) then
          fail("interval " .. index .. " must use a positive number of seconds.")
        end
        if type(spec.action) ~= "string" or spec.action == "" then
          fail("interval " .. index .. " must name an action.")
        end
        if spec.parameters ~= nil and type(spec.parameters) ~= "table" then
          fail("interval " .. index .. " parameters must be a table.")
        end
        if spec.action == "rule_detector" then
          if detector or spec.interval ~= 1 then fail("rule_detector must run once every second.") end
          detector = true
        end
        intervals[#intervals + 1] = {
          interval = spec.interval, action = canonicalName(spec.action), parameters = spec.parameters,
        }
      end
      if not detector then table.insert(intervals, 1, DEFAULT_INTERVAL) end
    end
  end
  local validation = {}
  for key, value in pairs(known) do validation[key] = value end
  validation.allowIntervalOnly = #intervals > 1
  validate(legacy, validation)

  local distraction = legacy.distraction_trigger
  local daily = legacy.time_trigger
  return {
    actions = {
      rule_detector = { consequences = canonicalMap(distraction.immediate_actions or {}) },
      grace_period = {
        mode = distraction.trigger == "immediate_trigger" and "immediate" or "grace",
        consequences = canonicalMap(distraction.actions),
      },
    },
    time_triggers = {
      intervals = intervals,
      daily = daily and { on = daily.on, at = daily.at, days = daily.days, actions = canonicalMap(daily.actions) },
    },
    rules = legacy.rules, shortcuts = legacy.shortcuts,
  }
end
