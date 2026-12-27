-- Validates the independent distraction and time trigger settings, shared action maps, shortcuts and domain rules.
-- Returns the same config table when valid; otherwise raises a message suitable for the user's config alert.
local function fail(message) error("Focus config: " .. message, 0) end

local function sortedKeys(t)
  local keys = {}
  for key in pairs(t) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  return keys
end

local function isArray(t)
  local count = 0
  for _ in pairs(t) do count = count + 1 end
  for i = 1, count do if t[i] == nil then return false end end
  return true
end

local MODIFIERS = { ctrl = true, alt = true, cmd = true, shift = true }
local DISTRACTION_KEYS = { trigger = true, actions = true, immediate_actions = true }
local TIME_KEYS = { on = true, at = true, days = true, actions = true }

local function isShortcut(value)
  if type(value) ~= "table" or not isArray(value) or #value < 2 then return false end
  local seen = {}
  for i = 1, #value - 1 do
    local modifier = value[i]
    if type(modifier) ~= "string" or not MODIFIERS[modifier] or seen[modifier] then return false end
    seen[modifier] = true
  end
  local key = value[#value]
  return type(key) == "string" and key ~= "" and key == key:lower() and not MODIFIERS[key]
end

local function isTime(value)
  if type(value) ~= "string" then return false end
  local hour, minute = value:match("^(%d%d):(%d%d)$")
  return hour ~= nil and tonumber(hour) <= 23 and tonumber(minute) <= 59
end

local function isDomain(value)
  return type(value) == "string" and value ~= "" and value == value:lower() and not value:find("[/:%s]")
end

return function(config, known)
  local triggers = table.concat(known.triggers, " or ")
  local actions = table.concat(known.actions, ", ")
  local knownTrigger, knownAction = {}, {}
  for _, name in ipairs(known.triggers) do knownTrigger[name] = true end
  for _, name in ipairs(known.actions) do knownAction[name] = true end
  for _, name in ipairs(known.actionAliases or {}) do knownAction[name] = true end
  local knownShortcut = {}
  for _, name in ipairs(known.shortcuts or {}) do knownShortcut[name] = true end

  if type(config) ~= "table" then fail("config.lua must return a table.") end
  for _, key in ipairs(sortedKeys(config)) do
    if key ~= "distraction_trigger" and key ~= "time_trigger" and key ~= "shortcuts" and key ~= "rules" then
      fail(string.format("unknown setting %q.", tostring(key)))
    end
  end

  local distraction = config.distraction_trigger
  if type(distraction) ~= "table" then
    fail('distraction_trigger must look like { trigger = "grace_trigger", actions = { ... } }.')
  end
  for _, key in ipairs(sortedKeys(distraction)) do
    if not DISTRACTION_KEYS[key] then fail(string.format('unknown distraction_trigger setting %q.', tostring(key))) end
  end
  if type(distraction.trigger) ~= "string" or not knownTrigger[distraction.trigger] then
    fail("distraction_trigger.trigger must be one of: " .. triggers .. ".")
  end

  local anyOn = false
  local function checkActions(map, label)
    if type(map) ~= "table" then fail(label .. ".actions must be a table of action booleans.") end
    for _, key in ipairs(sortedKeys(map)) do
      if not knownAction[key] then fail(string.format('unknown action %q in %s.actions.', tostring(key), label)) end
    end
    for _, key in ipairs(sortedKeys(map)) do
      local value = map[key]
      if value ~= true and value ~= false then
        fail(string.format('%s.actions.%s must be true or false.', label, tostring(key)))
      end
      anyOn = anyOn or value
    end
  end
  checkActions(distraction.actions, "distraction_trigger")
  if distraction.immediate_actions ~= nil then
    checkActions(distraction.immediate_actions, "distraction_trigger.immediate")
  end

  local clock = config.time_trigger
  if clock ~= nil then
    if type(clock) ~= "table" then
      fail('time_trigger must look like { on = true, at = "14:45", days = "weekdays", actions = { ... } }.')
    end
    for _, key in ipairs(sortedKeys(clock)) do
      if not TIME_KEYS[key] then fail(string.format('unknown time_trigger setting %q.', tostring(key))) end
    end
    if clock.on ~= true and clock.on ~= false then fail("time_trigger.on must be true or false.") end
    if not isTime(clock.at) then fail('time_trigger.at must be a 24-hour time like "14:45".') end
    if clock.days ~= "weekdays" and clock.days ~= "every day" then
      fail('time_trigger.days must be "weekdays" or "every day".')
    end
    checkActions(clock.actions, "time_trigger")
  end
  if not anyOn and not known.allowIntervalOnly then fail("turn on at least one action across distraction_trigger.actions and time_trigger.actions: " .. actions .. ".") end

  if config.shortcuts ~= nil then
    if type(config.shortcuts) ~= "table" then
      fail('shortcuts must look like { proof_window = { "ctrl", "alt", "cmd", "f" } }.')
    end
    for _, name in ipairs(sortedKeys(config.shortcuts)) do
      if not knownShortcut[name] then fail(string.format('unknown shortcut %q.', tostring(name))) end
    end
    for _, name in ipairs(sortedKeys(config.shortcuts)) do
      if not isShortcut(config.shortcuts[name]) then
        fail(string.format('shortcut %q must list modifiers (ctrl, alt, cmd, shift) and then one key, like { "ctrl", "alt", "cmd", "p" }.', name))
      end
    end
  end

  if type(config.rules) ~= "table" or not isArray(config.rules) then
    fail('rules must be a list of { domain = "example.com" }.')
  end
  for index, rule in ipairs(config.rules) do
    local valid = type(rule) == "table" and isDomain(rule.domain)
    if valid then for key in pairs(rule) do if key ~= "domain" then valid = false end end end
    if not valid then fail(string.format('rule %d must look like { domain = "example.com" }.', index)) end
  end
  return config
end
