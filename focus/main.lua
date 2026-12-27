-- Compose the action runtime, policy and Hammerspoon adapters.
local options = ...        -- tests pass { config = …, settings = …, views = { [name] = … }, activityView = … }
options = type(options) == "table" and options or {}
local root = debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$") or "."

local TRIGGERS = { "immediate_trigger", "grace_trigger" }
local PROOF = "require_proof_blocker"
local STORED_PROOF = "require_progress_proof"
local ACTIONS = { "remove_distraction", "lock_input_temporarily", PROOF, "name_the_impulse" }
local function storageName(name) return name == PROOF and STORED_PROOF or name end
local SHORTCUTS = { "proof_window", "test_grace_countdown" }
local DEFAULT_SHORTCUTS = { proof_window = { "ctrl", "alt", "cmd", "f" } }
local GRACE_KEY = "focus.graceUsed.v1"
local LAUNCH_KEY = "focus.launchedPID.v1"
local LAST_DAY_KEY = "focus.timeTrigger.lastDay.v1"

-- 1. The console handle
focus = { debug = false }
diaFolder = focus
local function log(fmt, ...)
  if focus.debug then print("[focus] " .. string.format(fmt, ...)) end
end

-- 2. Saving config.lua applies it. Installed before validating, so fixing a broken config applies too.
if options.config == nil then
  local configPath = root .. "/config.lua"
  local resolved = hs.fs and hs.fs.pathToAbsolute and hs.fs.pathToAbsolute(configPath) or configPath
  local reloading = false
  local ok, watcher = pcall(function()
    return hs.pathwatcher.new(root, function(paths)
      if reloading then return end
      for _, path in ipairs(paths or {}) do
        if path == configPath or path == resolved then
          reloading = true
          hs.reload()
          return
        end
      end
    end):start()
  end)
  if ok then focus.configWatcher = watcher else print("[focus] could not watch config.lua: " .. tostring(watcher)) end
end

-- 3. Load and check the config
local function refuse(message)
  hs.alert.show(message, 8)
  error(message, 0)
end
local config = options.config
if config == nil then
  local loaded, result = pcall(dofile, root .. "/config.lua")
  if not loaded then refuse("Focus config: " .. tostring(result)) end
  config = result
end
local valid, normalized = pcall(dofile(root .. "/trigger/config_normalize.lua"), config,
  dofile(root .. "/trigger/config_check.lua"),
  { triggers = TRIGGERS, actions = { "remove_distraction", "lock_input_temporarily", STORED_PROOF, "name_the_impulse" },
    actionAliases = { PROOF }, shortcuts = SHORTCUTS })
if not valid then refuse(tostring(normalized)) end

-- The shortcuts in force: config.lua's, or the default when it has no shortcuts section at all.
local shortcuts = config.shortcuts
if shortcuts == nil then shortcuts = DEFAULT_SHORTCUTS end

-- The one-stage proof UI is available when switched on.
local graceSettings = normalized.actions.grace_period
local distractionChoices = graceSettings.consequences
local immediateChoices = normalized.actions.rule_detector.consequences
local daily = normalized.time_triggers.daily
local timeChoices = daily and daily.on and daily.actions or {}
local intervals = normalized.time_triggers.intervals
local intervalChoices = {}
for _, spec in ipairs(intervals) do intervalChoices[spec.action] = true end
local proofName = (distractionChoices[PROOF] or immediateChoices[PROOF] or timeChoices[PROOF] or intervalChoices[PROOF]) and STORED_PROOF or nil
local successNotice
if proofName then
  local made, notice = pcall(function()
    return dofile(root .. "/action_require_progress_proof/success_notice.lua")()
  end)
  if made then successNotice = notice end
end

-- { "ctrl", "alt", "cmd", "f" } -> "⌃⌥⌘F": modifier glyphs in macOS order, then the key in upper case.
local function label(shortcut)
  local held = {}
  for i = 1, #shortcut - 1 do held[shortcut[i]] = true end
  local text = ""
  for _, modifier in ipairs({ { "ctrl", "⌃" }, { "alt", "⌥" }, { "shift", "⇧" }, { "cmd", "⌘" } }) do
    if held[modifier[1]] then text = text .. modifier[2] end
  end
  return text .. shortcut[#shortcut]:upper()
end

local settings = options.settings or hs.settings
local distractions = dofile(root .. "/trigger/distractions.lua")(normalized.rules, log)
local function settingsMemory(key)
  return {
    load = function()
      local ok, value = pcall(settings.get, key)
      return ok and value or nil
    end,
    save = function(value)
      local wrote, result = pcall(settings.set, key, value)
      if not wrote or result == false then return false end
      local read, saved = pcall(settings.get, key)
      return read and saved == value
    end,
  }
end

-- A new Hammerspoon process is a launch; a config reload keeps the process, so it is not.
local processID = hs.processInfo and hs.processInfo.processID
local launch = settingsMemory(LAUNCH_KEY)
local launched = processID ~= nil and launch.load() ~= processID
if launched then launch.save(processID) end

local clock = daily and daily.on and dofile(root .. "/trigger/time_trigger.lua")(daily, settingsMemory(LAST_DAY_KEY))
local countdown
if graceSettings.mode == "grace" then
  local made, result = pcall(function() return dofile(root .. "/trigger/grace_countdown.lua")(settings) end)
  if made then
    countdown = result
  else
    print("[focus] the grace countdown could not load: " .. tostring(result))
  end
end
local activeActions = dofile(root .. "/trigger/active_actions.lua")(settings)
local inputGuard = dofile(root .. "/trigger/input_guard.lua")
local lockdown = dofile(root .. "/trigger/lockdown.lua")(distractions, inputGuard, log)
local runtime = dofile(root .. "/action_registry.lua")()

-- Load the selected actions and any saved action that may need to be retired.
local all, selected, distractionNames, clockNames, statusNames, immediateNames = {}, {}, {}, {}, {}, {}
for _, actionName in ipairs(ACTIONS) do
  local name = storageName(actionName)
  local on, onClock = distractionChoices[actionName], timeChoices[actionName]
  selected[name] = on or onClock or immediateChoices[actionName] or intervalChoices[actionName]
  if selected[name] or activeActions.isActive(name) then
    local host = {
      distractions = distractions, inputGuard = inputGuard, log = log, settings = settings,
      view = options.views and (options.views[actionName] or options.views[name]),
    }
    if name == STORED_PROOF then
      host.successNotice = successNotice
      host.suspended = function()
        return activeActions.isActive("name_the_impulse") or focus.engine ~= nil and focus.engine.inactiveReason() == "paused"
      end
      if options.activityView ~= nil then host.view = options.activityView end
    end
    if name == proofName and shortcuts.proof_window then host.showShortcut = label(shortcuts.proof_window) end
    local ok, result = pcall(dofile, root .. "/action_" .. name .. "/action.lua")
    if ok then ok, result = pcall(result, host) end
    if ok and type(result) == "table" then
      all[name] = result
      if on then
        distractionNames[#distractionNames + 1] = actionName
        statusNames[#statusNames + 1] = name
      end
      if immediateChoices[actionName] then
        immediateNames[#immediateNames + 1] = actionName
        if not on then statusNames[#statusNames + 1] = name end
      end
      if onClock then clockNames[#clockNames + 1] = actionName end
    else
      print("[focus] " .. name .. " could not load: " .. tostring(result))
      hs.alert.show("Focus · " .. name .. " could not load.")
    end
  end
end

local detector, grace
local resumedImpulse = activeActions.isActive("name_the_impulse")
local lifecycle = dofile(root .. "/trigger/action_lifecycle.lua")({
  actions = all, activeActions = activeActions, lockdown = lockdown, log = log,
  onComplete = function(name, result)
    if name == "name_the_impulse" and resumedImpulse and type(result) == "table" and result.answered then
      resumedImpulse = false
      detector.acknowledgeNext()
    end
    if name == STORED_PROOF and type(result) == "table" and result.verified == true then
      runtime.call("reset_grace_period")
    end
  end,
})
local function impulseSuppressed()
  return not activeActions.isActive("name_the_impulse") and not grace.allowsImpulse(hs.timer.absoluteTime())
end
for _, actionName in ipairs(ACTIONS) do
  local name = storageName(actionName)
  if selected[name] and all[name] then
    local definition = {
      parameters = { sighting = { type = "table", optional = true } },
      outputs = { started = "boolean, true when activation succeeded" },
      code = function(parameters)
        if lifecycle.previewing() then return false end
        if name == "name_the_impulse" and impulseSuppressed() then return false end
        return lifecycle.activate(name, parameters.sighting)
      end,
    }
    runtime.register(actionName, definition)
    if name ~= actionName then runtime.register(name, definition) end
  end
end

local function dispatch(names, sighting, completed)
  if #names == 0 then return false end
  local complete = true
  lifecycle.batch(function()
    for _, name in ipairs(names) do
      if not completed or not completed[name] then
        local started = runtime.call(name, { sighting = sighting })
        if started then
          if completed then completed[name] = true end
        else
          complete = false
        end
      end
    end
  end)
  return true, complete
end
local function fireDistraction(sighting, completed)
  return dispatch(distractionNames, sighting, completed)
end
grace = dofile(root .. "/action_grace_period/action.lua")({
  mode = graceSettings.mode, memory = settingsMemory(GRACE_KEY), countdown = countdown, expire = fireDistraction,
  now = hs.timer.absoluteTime,
  exhausted = launched, resumed = #activeActions.names() > 0,
})
runtime.register("grace_period", grace.observation)
runtime.register("reset_grace_period", grace.resetAction)

-- A suppressed impulse is left out, so it cannot make the other entry actions retry every tick.
local function dispatchEntry(sighting)
  local names, suppressed = {}, impulseSuppressed()
  for _, name in ipairs(immediateNames) do
    if name ~= "name_the_impulse" or not suppressed then names[#names + 1] = name end
  end
  return dispatch(names, sighting)
end

local engine
detector = dofile(root .. "/action_rule_detector/action.lua")({
  read = distractions.look, now = hs.timer.absoluteTime, log = log,
  inactiveReason = function() return engine.inactiveReason() end,
  observe = function(parameters) return runtime.call("grace_period", parameters) end,
  onEntry = #immediateNames > 0 and dispatchEntry or nil,
})
runtime.register("rule_detector", detector)

local fireClock, checkClock = dofile(root .. "/trigger/daily_actions.lua")({
  clock = clock, hasActions = #clockNames > 0,
  unavailable = function() return engine.clockUnavailable() end,
  now = function() return os.date("*t") end,
  dispatch = function() return dispatch(clockNames) == true end,
  fire = function() return runtime.call("fire_clock") end,
})
runtime.register("fire_clock", fireClock)
runtime.register("check_clock", checkClock)
if clock and #clockNames > 0 and not intervalChoices.check_clock then
  intervals[#intervals + 1] = { interval = 30, action = "check_clock" }
end

engine = dofile(root .. "/trigger/engine.lua")({
  call = runtime.call, lifecycle = lifecycle, grace = grace, clock = clock,
  distractionNames = statusNames, fireDistraction = fireDistraction, selected = selected,
  bundleID = distractions.bundleID, intervals = intervals,
  onAppExit = function()
    if not lifecycle.isLockedDown() then detector.resetEntry() end
  end,
  makeInterval = dofile(root .. "/trigger/interval_trigger.lua"),
})
lifecycle.onDistractionBlocked = function(sighting)
  if engine.clockUnavailable() then return end
  local inactive = {}
  for _, name in ipairs(immediateNames) do
    if not activeActions.isActive(storageName(name)) then inactive[#inactive + 1] = name end
  end
  dispatch(inactive, sighting)
  for _, name in ipairs(immediateNames) do
    local stored = storageName(name)
    local action = all[stored]
    if activeActions.isActive(stored) and type(action.show) == "function" then pcall(action.show) end
  end
end
focus.config, focus.configuration, focus.engine, focus.trigger, focus.clock = config, normalized, engine, grace, clock or nil
focus.actions, focus.distractions, focus.countdown = all, distractions, countdown
focus.proofAction = proofName and all[proofName] or nil
focus.definitions, focus.call, focus.registerAction = runtime.definitions, runtime.call, runtime.register

function focus.status()
  local status = engine.status()
  local function list(names) return #names > 0 and table.concat(names, ", ") or "none" end
  print(string.format("[focus] distraction trigger: %s · on: %s · active: %s · locked down: %s",
    status.trigger, list(status.enabled), list(status.active), status.lockedDown and "yes" or "no"))
  if status.clock then print(string.format("[focus] time trigger starts %s", status.clock)) end
  return status
end

runtime.register("fire_distraction", {
  parameters = { url = { type = "string" } },
  outputs = { fired = "boolean, true when a matching URL dispatched its consequences" },
  code = function(parameters)
    local url = parameters.url
    local host = distractions.hostOf(url)
    host = host and host:lower():gsub("%.$", "")
    local rule = host and distractions.findRule(host)
    if not rule then
      print("[focus] fire: " .. url .. " matches no rule in config.lua")
      return false
    end
    local found, dia = pcall(hs.application.get, distractions.bundleID)
    local pid = found and dia and dia:pid() or nil
    return engine.fire({ rule = rule, url = url, host = host, tabID = nil, browser = "dia", pid = pid })
  end,
})

function focus.fire(url)
  if type(url) ~= "string" then return false end
  return runtime.call("fire_distraction", { url = url })
end

local function panelAction(name, panel, method, breaksStretch)
  runtime.register(name, {
    parameters = {},
    outputs = { result = "panel result, or false when unavailable" },
    code = function()
      if not panel or type(panel[method]) ~= "function" then return false end
      local result = panel[method]()
      if breaksStretch and (result == true or result == "opened") then grace.breakStretch(false) end
      return result
    end,
  })
end

panelAction("preview_proof", focus.proofAction, "preview", true)
panelAction("toggle_proof", focus.proofAction, "toggleWindow", true)
panelAction("preview_success_notice", focus.proofAction, "previewSuccessNotice")
panelAction("show_proof", focus.proofAction, "show")
runtime.register("preview_countdown", {
  parameters = {},
  outputs = { shown = "boolean, true when the countdown preview opened" },
  code = function()
    if not countdown then return false end
    return countdown.preview(grace.remaining())
  end,
})

function focus.preview() return runtime.call("preview_proof") end
function focus.testOpen() return focus.preview() end
function focus.toggleProof() return runtime.call("toggle_proof") end
function focus.previewSuccessNotice() return runtime.call("preview_success_notice") end
function focus.fireClock() return runtime.call("fire_clock") end
function focus.previewCountdown() return runtime.call("preview_countdown") end
function focus.showProof() return runtime.call("show_proof") end

for _, spec in ipairs(intervals) do
  local allowed, err = pcall(runtime.validate, spec.action, spec.parameters)
  if not allowed then refuse("Focus config: " .. tostring(err)) end
end

local function console()
  focus.console = focus.console or dofile(root .. "/trigger/tests/console.lua")(focus)
  return focus.console
end
function focus.test() return console().test() end
function focus.testLive(delay) return console().testLive(delay) end

-- A shortcut whose feature is not loaded is not bound. Only the ones that were bound get a label.
focus.hotkeys, focus.shortcutLabels = {}, {}
local features = {
  proof_window = focus.proofAction and shortcuts.proof_window and function() return focus.toggleProof() end or nil,
  test_grace_countdown = countdown and function() return focus.previewCountdown() end or nil,
}
for _, name in ipairs(SHORTCUTS) do
  local shortcut, fn = shortcuts[name], features[name]
  if shortcut and fn then
    local modifiers = table.move(shortcut, 1, #shortcut - 1, 1, {})
    local ok, binding = pcall(hs.hotkey.bind, modifiers, shortcut[#shortcut], fn)
    if ok and binding then
      focus.hotkeys[name], focus.shortcutLabels[name] = binding, label(shortcut)
    else
      print("[focus] the shortcut " .. name .. " could not be set: " .. tostring(binding))
      hs.alert.show("Focus · the shortcut " .. name .. " could not be set.")
    end
  end
end


-- Resume only after every outstanding sleep, lock or inactive-session condition has cleared.
local powerEvents = hs.caffeinate.watcher
local pausing, resuming, suspendedBy = {}, {}, {}
for _, pair in ipairs({
  { powerEvents.systemWillSleep, powerEvents.systemDidWake },
  { powerEvents.screensDidSleep, powerEvents.screensDidWake },
  { powerEvents.screensDidLock, powerEvents.screensDidUnlock },
  { powerEvents.sessionDidResignActive, powerEvents.sessionDidBecomeActive },
}) do
  if pair[1] and pair[2] then
    pausing[pair[1]] = true
    resuming[pair[2]] = pair[1]
  end
end
focus.powerWatcher = powerEvents.new(function(event)
  if pausing[event] then
    suspendedBy[event] = true
    engine.pause(true)
  elseif resuming[event] then
    suspendedBy[resuming[event]] = nil
    if next(suspendedBy) == nil then engine.wake() end
  end
end):start()
focus.screenWatcher = hs.screen.watcher.new(function() engine.pause() end):start()

-- 9. Shutdown or reload: stop everything; what is active stays saved
local previousShutdown = hs.shutdownCallback
hs.shutdownCallback = function()
  pcall(engine.stop)
  if focus.launchTimer then pcall(focus.launchTimer.stop, focus.launchTimer) end
  pcall(focus.powerWatcher.stop, focus.powerWatcher)
  pcall(focus.screenWatcher.stop, focus.screenWatcher)
  if focus.configWatcher then pcall(focus.configWatcher.stop, focus.configWatcher) end
  for _, binding in pairs(focus.hotkeys) do pcall(binding.delete, binding) end
  if previousShutdown then previousShutdown() end
end

-- 10. Go. A launch counts as grace running out, and Hammerspoon may have opened over Dia, so look behind it once.
engine.start()
local function checkAtLaunch(attempts)
  if engine.inactiveReason() == "paused" or engine.inactiveReason() == "preview" then return end
  local ok, sighting, status = pcall(distractions.lookBehind)
  if ok and status == "distraction" then
    runtime.call("grace_period", {
      is_distraction_open = true, observed_at_ns = hs.timer.absoluteTime(), status = status, sighting = sighting,
    })
  elseif (not ok or status == "unconfirmed") and attempts > 1 then
    focus.launchTimer = hs.timer.doAfter(1, function() checkAtLaunch(attempts - 1) end)
  end
end
if launched then checkAtLaunch(3) end
return focus
