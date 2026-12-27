-- Tests for main.lua: config handling, loading actions, hotkeys and menu, the triggers through the engine, and shutdown.
-- Run from the repository root. main.lua is loaded as "main.lua", so its root is "." and it reads ./config.lua.
local NS = 1000000000
local DIA = "company.thebrowser.dia"
local GRACE_KEY = "focus.graceUsed.v1"
local LAUNCH_KEY = "focus.launchedPID.v1"
local ACTIVE_KEY = "focus.activeActions.v1"
local LAST_DAY_KEY = "focus.timeTrigger.lastDay.v1"
local CLOCKED = "lock_input_temporarily"
local SUNDAY_NOON = { year = 2026, month = 12, day = 20, hour = 12, min = 0, sec = 0, wday = 1 }   -- the clock never fires
local TUESDAY_1445 = { year = 2026, month = 12, day = 15, hour = 14, min = 45, sec = 0, wday = 3 }
local TUESDAY_NOON = { year = 2026, month = 12, day = 15, hour = 12, min = 0, sec = 0, wday = 3 }

local function check(condition, message)
  if not condition then error(message or "check failed", 0) end
end

local function same(actual, expected, label)
  check(actual == expected, string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)))
end

local function sortedCopy(list)
  local copy = {}
  for i, value in ipairs(list) do copy[i] = value end
  table.sort(copy)
  return copy
end

local function loaded(R)
  check(R.ok, "main.lua failed to load: " .. tostring(R.err))
end

local function containsAlert(R, text)
  for _, alert in ipairs(R.alerts) do
    if alert.text == text then return true end
  end
  return false
end

-- Fake Hammerspoon resource: start/stop/isEnabled/delete, and it keeps the callback.
local function resource(fn)
  local r = { fn = fn, started = false, stops = 0, deletes = 0 }
  function r:start() self.started = true; return self end
  function r:stop() self.started = false; self.stops = self.stops + 1 end
  function r:isEnabled() return true end
  function r:delete() self.deletes = self.deletes + 1 end
  return r
end

-- Which fake action behaves how. activate releases unless it holds; resume always holds.
local SPECS = {
  name_the_impulse = { hold = true, resume = true, blocksDistractions = false },
  remove_distraction = {},
  require_progress_proof = { hold = true, proof = true, resume = true },
  lock_input_temporarily = { hold = true, resume = true },
}

local function fakeAction(name, R, spec)
  local rec = { activations = {}, resumes = 0, previews = 0, shows = 0, noticePreviews = 0,
    toggles = 0, toggleResult = "opened" }
  R.fakes[name] = rec
  local action = { name = name, blocksDistractions = spec.blocksDistractions }
  function action.activate(sighting, release)
    rec.activations[#rec.activations + 1] = sighting or false
    rec.release = release
    if not spec.hold then release() end
  end
  if spec.resume then
    function action.resume(release) rec.resumes = rec.resumes + 1; rec.release = release end
  end
  if name == "name_the_impulse" then
    function action.show() rec.shows = rec.shows + 1; R.raised[#R.raised + 1] = name end
  end
  if spec.proof then
    function action.onDistractionBlocked() R.raised[#R.raised + 1] = name end
    function action.preview() rec.previews = rec.previews + 1; return true end
    function action.previewSuccessNotice() rec.noticePreviews = rec.noticePreviews + 1; return true end
    function action.isPreviewing() return rec.previewing == true end
    function action.isActive() return (rec.resumes > 0 or #rec.activations > 0) and not rec.released end
    function action.show() rec.shows = rec.shows + 1; return true end
    function action.toggleWindow() rec.toggles = rec.toggles + 1; return rec.toggleResult end
  end
  return action
end

-- Loads main.lua with a fresh fake hs and env. seed may hold store (settings), shutdownCallback,
-- fileFail and factoryFail (action names whose file or factory raise), bindFail (a key whose hotkey raises),
-- and date (what os.date("*t") returns; a Sunday by default, so the clock never fires unless a test asks).
local function load(options, seed)
  seed = seed or {}
  options = options or {}
  local R = {
    alerts = {}, prints = {}, reloads = 0, bindings = {}, menus = {}, watchers = {},
    fakes = {}, hosts = {}, actionPaths = {}, store = {}, now = 0, url = "https://example.org/", countdowns = {},
    intervalTimers = {}, delayed = {}, appWatchers = {}, raised = {}, diaReads = 0,
    fileFail = seed.fileFail or {}, factoryFail = seed.factoryFail or {}, date = seed.date or SUNDAY_NOON,
  }
  if not seed.processID then R.store[LAUNCH_KEY] = 1 end     -- a reload of the same process, not a launch
  for key, value in pairs(seed.store or {}) do R.store[key] = value end

  local dia = {
    bundleID = function() return DIA end,
    pid = function() return 7 end,
    name = function() return "Dia" end,
  }
  R.front = seed.behind and { bundleID = function() return "org.hammerspoon.Hammerspoon" end, pid = function() return 1 end } or dia
  if seed.url then R.url = seed.url end
  R.readFails = seed.readFails
  local function refuse() error("hs.settings must not be used; main should use the injected settings", 0) end

  local settings = {
    get = function(key) return R.store[key] end,
    set = function(key, value) R.store[key] = value end,
    clear = function(key) R.store[key] = nil end,
  }

  local hs = {
    processInfo = { processID = seed.processID or 1 },
    alert = { show = function(text, seconds) R.alerts[#R.alerts + 1] = { text = text, seconds = seconds } end },
    reload = function() R.reloads = R.reloads + 1 end,
    pathwatcher = {
      new = function(path, fn)
        local r = resource(fn)
        r.path = path
        R.watchers[#R.watchers + 1] = r
        return r
      end,
    },
    settings = { get = refuse, set = refuse, clear = refuse },
    application = {
      frontmostApplication = function() return R.front end,
      get = function(bundleID) if bundleID == DIA and not seed.diaClosed then return dia end end,
      watcher = { new = function(fn)
        local watcher = resource(fn)
        R.appWatchers[#R.appWatchers + 1] = watcher
        return watcher
      end, activated = 1, terminated = 2 },
    },
    osascript = {
      applescript = function(script)
        if script:find("return {u, id of selectedTab}", 1, true) then
          R.diaReads = R.diaReads + 1
          if R.readFails then return false, nil, { OSAScriptErrorNumberKey = -1712 } end
          return true, { R.url, R.tabID or "tab1" }
        end
        return true, {}
      end,
    },
    timer = {
      absoluteTime = function() return R.now end,
      new = function(interval, fn)
        local r = resource(fn)
        r.interval = interval
        R.intervalTimers[#R.intervalTimers + 1] = r
        return r
      end,
      doEvery = function(_, fn) local r = resource(fn); r.started = true; return r end,
      doAfter = function(seconds, fn)
        local r = resource(fn)
        r.started, r.seconds = true, seconds
        R.delayed[#R.delayed + 1] = r
        return r
      end,
    },
    eventtap = {
      event = {
        types = { flagsChanged = 12, keyDown = 10 },
        properties = { eventTargetUnixProcessID = 40 },
      },
      new = function(interval, fn)
        local r = resource(fn)
        r.interval = interval
        R.intervalTimers[#R.intervalTimers + 1] = r
        return r
      end,
      isSecureInputEnabled = function() return false end,
    },
    hotkey = {
      bind = function(mods, key, fn)
        if key == seed.bindFail then error("Invalid key: " .. key, 0) end
        local binding = resource(fn)
        binding.mods, binding.key = mods, key
        R.bindings[#R.bindings + 1] = binding
        return binding
      end,
    },
    menubar = {
      new = function()
        local menu = { deletes = 0 }
        function menu:setMenu(items) self.items = items end
        function menu:setTitle(value) self.title = value end
        function menu:setTooltip(value) self.tooltip = value end
        function menu:delete() self.deletes = self.deletes + 1 end
        R.menus[#R.menus + 1] = menu
        return menu
      end,
    },
    caffeinate = {
      watcher = {
        new = function(fn) return resource(fn) end,
        systemWillSleep = 1, systemDidWake = 2, screensDidLock = 3, screensDidUnlock = 4,
        screensDidSleep = 5, screensDidWake = 6,
      },
    },
    screen = { watcher = { new = function(fn) return resource(fn) end } },
    inspect = tostring,
    shutdownCallback = seed.shutdownCallback,
  }
  R.hs = hs

  local env
  local function fakeCountdownFactory(given)
    local cd = { previews = {}, stops = 0, updates = 0, hides = 0, settings = given }
    function cd.update() cd.updates = cd.updates + 1 end
    function cd.hide() cd.hides = cd.hides + 1 end
    function cd.isShowing() return false end
    function cd.preview(ns) cd.previews[#cd.previews + 1] = ns; return true end
    function cd.stop() cd.stops = cd.stops + 1 end
    R.countdowns[#R.countdowns + 1] = cd
    return cd
  end
  local function fakeDofile(path)
    if path == "./config.lua" then          -- the real config, with test_proof_window read as proof_window until
      local real = assert(loadfile(path, "t", env))()      -- the planner renames it there
      if type(real.shortcuts) == "table" and real.shortcuts.test_proof_window ~= nil then
        real.shortcuts.proof_window = real.shortcuts.proof_window or real.shortcuts.test_proof_window
        real.shortcuts.test_proof_window = nil
      end
      return real
    end
    if path:match("/trigger/grace_countdown%.lua$") then
      R.countdownPath = path
      if seed.countdownFail then error("countdown file failure", 0) end
      return fakeCountdownFactory
    end
    local name = path:match("action_([%w_]+)/action%.lua$")
    if not name or name == "grace_period" or name == "rule_detector" then return assert(loadfile(path, "t", env))() end
    R.actionPaths[#R.actionPaths + 1] = path
    if R.fileFail[name] then error("file failure in " .. name, 0) end
    return function(host)
      R.hosts[name] = host
      if R.factoryFail[name] then error("factory failure in " .. name, 0) end
      return fakeAction(name, R, SPECS[name] or {})
    end
  end

  env = setmetatable({
    hs = hs,
    os = setmetatable({ date = function(format, time)
      if format == "*t" and time == nil then local t = {}; for k, v in pairs(R.date) do t[k] = v end; return t end
      return os.date(format, time)
    end }, { __index = os }),
    print = function(text) R.prints[#R.prints + 1] = tostring(text) end,
    dofile = fakeDofile,
  }, { __index = _G })

  R.options = {
    config = options.config,
    activityView = options.activityView or (not options.noActivityView and { name = "view" } or nil),
    views = options.views,
    settings = settings,
  }
  R.env = env
  local chunk = assert(loadfile("main.lua", "t", env))
  R.ok, R.result = pcall(chunk, R.options)
  R.err = (not R.ok) and R.result or nil
  R.focus = env.focus
  return R
end

local function config(actions, trigger)
  return { distraction_trigger = { trigger = trigger or "immediate_trigger", actions = actions },
    rules = { { domain = "youtube.com" } } }
end

-- 1. An invalid config alerts for 8 seconds and raises the config_check message.
do
  local R = load({ config = { distraction_trigger = { trigger = "nope", actions = { remove_distraction = true } }, rules = {} } })
  local expected = "Focus config: distraction_trigger.trigger must be one of: immediate_trigger or grace_trigger."
  check(not R.ok, "an invalid config must raise")
  same(R.err, expected, "raised message")
  same(#R.alerts, 1, "alert count")
  same(R.alerts[1].text, expected, "alert text")
  same(R.alerts[1].seconds, 8, "alert duration")
  same(#R.watchers, 0, "no path watcher when options.config is given")
end

-- 2. With config.lua from the file: saving it reloads once; other files do not reload.
do
  local R = load({})
  loaded(R)
  same(#R.watchers, 1, "one path watcher")
  same(R.watchers[1].path, ".", "path watcher root")
  R.watchers[1].fn({ "./config.lua" })
  same(R.reloads, 1, "reload after config.lua is reported")
  R.watchers[1].fn({ "./config.lua" })
  same(R.reloads, 1, "a second report does not reload again")

  local fresh = load({})
  loaded(fresh)
  fresh.watchers[1].fn({ "./main.lua" })
  same(fresh.reloads, 0, "main.lua being reported does not reload")
end

-- 3. Only switched-on actions are loaded, plus a switched-off action that is still active.
do
  local seed = { store = { [ACTIVE_KEY] = { version = 1, names = { "lock_input_temporarily" } } } }
  local R = load({}, seed)
  loaded(R)
  local expected = {
    "./action_lock_input_temporarily/action.lua",
    "./action_remove_distraction/action.lua",
    "./action_require_progress_proof/action.lua",
  }
  local real = dofile("config.lua")
  for name, enabled in pairs(real.distraction_trigger.immediate_actions or {}) do
    if enabled and not real.distraction_trigger.actions[name] then expected[#expected + 1] = "./action_" .. name .. "/action.lua" end
  end
  table.sort(expected)
  if type(real.time_trigger) == "table" and real.time_trigger.on == true then   -- the clock's action loads too
    for name, enabled in pairs(real.time_trigger.actions or {}) do
      if enabled and not real.distraction_trigger.actions[name] then expected[#expected + 1] = "./action_" .. name .. "/action.lua" end
    end
    table.sort(expected)
  end
  same(table.concat(sortedCopy(R.actionPaths), "\n"), table.concat(expected, "\n"), "action files dofiled")

  local focus = R.focus
  check(focus.actions.lock_input_temporarily ~= nil, "the switched-off active action is in focus.actions")
  same(R.fakes.lock_input_temporarily.resumes, 0, "the unselected active action is cleared at start")

  check(focus.fire("https://www.youtube.com/x") == true, "fire on a listed URL returns true")
  same(#R.fakes.remove_distraction.activations, 1, "switched-on remove_distraction activated")
  same(#R.fakes.require_progress_proof.activations, 1, "switched-on proof activated")
  same(#R.fakes.lock_input_temporarily.activations, 0, "fire does not activate the switched-off action")
  same(R.fakes.lock_input_temporarily.resumes, 0, "fire does not resume the disabled action")
end

-- 4. An action whose file raises, and one whose factory raises, are left out with an alert; the rest load.
do
  local R = load({ config = config({
    remove_distraction = true,
    require_progress_proof = true,
    lock_input_temporarily = true,
  }) }, {
    fileFail = { require_progress_proof = true },
    factoryFail = { lock_input_temporarily = true },
  })
  loaded(R)
  check(containsAlert(R, "Focus · require_progress_proof could not load."), "alert for the file failure")
  check(containsAlert(R, "Focus · lock_input_temporarily could not load."), "alert for the factory failure")
  same(#R.alerts, 2, "only the two failures alert")
  check(R.focus.actions.remove_distraction ~= nil, "remove_distraction still loads")
  check(R.focus.actions.require_progress_proof == nil, "file-failed action is left out")
  check(R.focus.actions.lock_input_temporarily == nil, "factory-failed action is left out")
  check(R.focus.fire("https://www.youtube.com/") == true, "the rest still work")
  same(#R.fakes.remove_distraction.activations, 1, "remove_distraction activated by fire")
end

-- 5. The host passed to each factory carries distractions, inputGuard, log, settings and its injected view:
-- options.views[name], and options.activityView for the proof action only.
do
  local R = load({ config = config({ remove_distraction = true }) })
  loaded(R)
  local host = R.hosts.remove_distraction
  check(host ~= nil, "the factory received a host")
  check(host.distractions == R.focus.distractions, "host.distractions is focus.distractions")
  check(type(host.inputGuard) == "table" and type(host.inputGuard.start) == "function", "host.inputGuard is the input guard")
  check(type(host.log) == "function", "host.log is a function")
  check(host.settings == R.options.settings, "host.settings is the injected settings")
  same(host.view, nil, "options.activityView does not reach other actions")
end
do
  local views = { remove_distraction = { name = "rd" }, require_progress_proof = { name = "proof" }, [CLOCKED] = { name = "lock" } }
  local c = config({ remove_distraction = true, require_progress_proof = true })
  c.time_trigger = { on = true, at = "14:45", days = "weekdays", actions = { [CLOCKED] = true } }
  local R = load({ config = c, views = views })
  loaded(R)
  same(R.hosts.remove_distraction.view, views.remove_distraction, "views reach remove_distraction")
  same(R.hosts[CLOCKED].view, views[CLOCKED], "views reach the clock's action")
  same(R.hosts.require_progress_proof.view, R.options.activityView, "activityView wins for the proof action")
  for name, host in pairs(R.hosts) do check(host.settings == R.options.settings, name .. ": host.settings") end
  local without = load({ config = c, views = views, noActivityView = true })
  loaded(without)
  same(without.hosts.require_progress_proof.view, views.require_progress_proof, "without activityView the proof gets views")
end

-- 6. The proof shortcut and callable preview/show APIs exist only with a selected proof action.
do
  local R = load({ config = config({ remove_distraction = true }) })
  loaded(R)
  same(#R.bindings, 0, "no hotkeys without a proof action")
  same(#R.menus, 0, "no Focus test menubar menu")
  same(next(R.focus.hotkeys), nil, "focus.hotkeys is empty without a proof action")
  same(next(R.focus.shortcutLabels), nil, "no labels without a bound shortcut")
  same(R.focus.proofAction, nil, "no selected proof action")
  same(R.focus.toggleProof(), false, "focus.toggleProof is false without a proof action")
  same(R.focus.preview(), false, "focus.preview is false without a proof action")
  same(R.focus.testOpen(), false, "focus.testOpen is false without a proof action")
  same(R.focus.previewSuccessNotice(), false, "notice preview is unavailable without a proof action")
  same(R.focus.showProof(), false, "showProof is unavailable without a proof action")
end
do
  local R = load({ config = config({ require_progress_proof = true }) })
  loaded(R)
  local rec = R.fakes.require_progress_proof
  same(R.focus.proofAction, R.focus.actions.require_progress_proof, "focus.proofAction is the selected action")
  same(#R.bindings, 1, "one proof hotkey")
  same(R.bindings[1].key, "f", "the default key")
  same(table.concat(R.bindings[1].mods, ","), "ctrl,alt,cmd", "the default modifiers")
  same(R.focus.hotkeys.proof_window, R.bindings[1], "focus.hotkeys.proof_window")
  same(R.focus.shortcutLabels.proof_window, "⌃⌥⌘F", "the default label")
  same(R.focus.hotkeys.test_proof_window, nil, "the old name is gone")
  same(R.hosts.require_progress_proof.showShortcut, "⌃⌥⌘F", "the selected proof host gets the label")
  same(R.focus.previewHotkey, nil, "the old previewHotkey field is gone")
  same(R.focus.testUIHotkey, nil, "the old testUIHotkey field is gone")
  same(#R.menus, 0, "no Focus test menubar menu")

  same(R.bindings[1].fn(), "opened", "the shortcut returns toggleWindow's result")
  same(rec.toggles, 1, "the shortcut calls toggleWindow")
  same(rec.previews, 0, "and not preview")
  rec.toggleResult = "closed"
  same(R.bindings[1].fn(), "closed", "a second press returns toggleWindow's result again")
  same(rec.toggles, 2, "toggleWindow called again")
  same(R.focus.toggleProof(), "closed", "focus.toggleProof returns toggleWindow's result")
  same(rec.toggles, 3, "focus.toggleProof calls toggleWindow")

  same(R.focus.previewSuccessNotice(), true, "the Hammerspoon command previews the notification")
  same(rec.noticePreviews, 1, "the command calls only the notice preview")
  same(rec.released, nil, "previewing the notification releases nothing")
  same(R.focus.preview(), true, "focus.preview returns the selected action's preview()")
  same(R.focus.testOpen(), true, "focus.testOpen too")
  same(rec.previews, 2, "both call preview")
  same(R.focus.showProof(), true, "focus.showProof returns the action's show()")
  same(rec.shows, 1, "focus.showProof calls show")
  same(rec.toggles, 3, "the show/preview APIs never toggle")
end
-- 6b. The callable proof-show API focuses a live proof without creating a menubar menu.
do
  local R = load({ config = config({ require_progress_proof = true }) })
  loaded(R)
  R.url = "https://www.youtube.com/"
  check(R.focus.engine.poll() == true, "the proof fires")
  local rec = R.fakes.require_progress_proof
  check(R.focus.showProof(), "showProof focuses the live proof")
  same(rec.shows, 1, "the show callback runs once")
  same(#R.menus, 0, "no Focus test menubar menu is created while proof is live")
end

-- 7. immediate_trigger: the first poll on a listed tab activates the switched-on action.
do
  local R = load({ config = config({ remove_distraction = true }) })
  loaded(R)
  R.url = "https://www.youtube.com/"
  check(R.focus.engine.poll() == true, "the first poll fires")
  same(#R.fakes.remove_distraction.activations, 1, "activated once")
end

-- 8. focus.fire: an unlisted URL is refused; a listed one carries the rule, browser and host.
do
  local R = load({ config = config({ remove_distraction = true }) })
  loaded(R)
  check(R.focus.fire("https://example.org/") == false, "unlisted URL returns false")
  same(#R.fakes.remove_distraction.activations, 0, "unlisted URL activates nothing")

  check(R.focus.fire("https://www.youtube.com/x") == true, "listed URL returns true")
  local sighting = R.fakes.remove_distraction.activations[1]
  check(sighting ~= nil, "the action received a sighting")
  same(sighting.rule.domain, "youtube.com", "sighting rule domain")
  same(sighting.browser, "dia", "sighting browser")
  same(sighting.host, "www.youtube.com", "sighting host")
end

-- 9. grace_trigger: the first poll only starts counting; 600 s of use fire it; the total is saved.
do
  local R = load({ config = { distraction_trigger = { trigger = "grace_trigger", actions = { remove_distraction = true } }, rules = { { domain = "youtube.com" } } } })
  loaded(R)
  R.url = "https://www.youtube.com/watch"
  local engine = R.focus.engine
  for i = 1, 601 do
    R.now = (i - 1) * NS
    local fired = engine.poll()
    if i < 601 then
      check(not fired, "fired early at poll " .. i)
    else
      check(fired, "did not fire after 600 s of use")
    end
    if i == 7 then
      local saved = R.store[GRACE_KEY]
      check(type(saved) == "number" and saved > 0 and saved < 600 * NS,
        "the used time is saved while counting, got " .. tostring(saved))
    end
  end
  same(#R.fakes.remove_distraction.activations, 1, "activated exactly once")
  same(R.store[GRACE_KEY], 600 * NS, "redirect completion leaves the saved allowance exhausted")
  R.now = 601 * NS
  check(not engine.poll(), "a continuous expired sighting does not repeat the redirect")
  same(#R.fakes.remove_distraction.activations, 1, "redirect still ran once")
end

-- 10. Shutdown stops the engine, config watcher and hotkeys, then calls the previous callback.
-- (With the real config.lua: whichever proof action it selects.)
do
  local previous = 0
  local R = load({}, { shutdownCallback = function() previous = previous + 1 end })
  loaded(R)
  local focus = R.focus
  check(focus.engine.pollTimer.started, "the poll timer runs while Dia is in front")
  check(R.watchers[1].started, "the config watcher runs")
  check(focus.hotkeys.proof_window ~= nil, "the proof shortcut exists")
  same(#R.menus, 0, "no Focus test menubar menu")

  R.hs.shutdownCallback()

  check(not focus.engine.pollTimer.started, "the poll timer is stopped")
  check(not R.watchers[1].started, "the config watcher is stopped")
  for _, binding in ipairs(R.bindings) do same(binding.deletes, 1, "the hotkey " .. binding.key .. " is deleted") end
  same(#R.menus, 0, "shutdown has no Focus test menubar menu to delete")
  same(previous, 1, "previous shutdown callback called once")
end

-- 11. The grace countdown: made only for grace_trigger and previewed through its Focus API.
do
  local R = load({ config = config({ remove_distraction = true, require_progress_proof = true }, "grace_trigger") })
  loaded(R)
  same(#R.countdowns, 1, "one countdown with grace_trigger")
  local cd = R.countdowns[1]
  same(R.countdownPath, "./trigger/grace_countdown.lua", "loaded from trigger/")
  same(cd.settings, R.options.settings, "the countdown gets the injected settings")
  same(R.focus.countdown, cd, "focus.countdown")
  R.url = "https://www.youtube.com/"
  R.now = 0
  R.focus.engine.poll()
  R.now = 60 * NS
  R.focus.engine.poll()
  same(cd.updates, 2, "the engine was given the countdown and updates it")
  same(R.focus.previewCountdown(), true, "previewCountdown returns the preview's result")
  same(cd.previews[1], 540 * NS, "previewed with the time left")
  same(R.focus.trigger.remaining(), 540 * NS, "previewing changed nothing")

  same(#R.menus, 0, "no Focus test menubar menu")
  same(R.focus.previewCountdown(), true, "the countdown preview command runs")
  same(#cd.previews, 2, "the preview command previews the countdown")
  same(#R.bindings, 1, "the hotkeys are unchanged")

  R.now = 600 * NS
  check(R.focus.engine.poll() == true, "the proof fires")
  same(R.focus.previewCountdown(), true, "countdown preview remains available while proof is live")
  same(#R.menus, 0, "no Focus test menubar menu while proof is live")

  R.hs.shutdownCallback()
  same(cd.stops, 1, "shutdown stops the countdown")
end
do
  local R = load({ config = config({ remove_distraction = true, require_progress_proof = true }) })
  loaded(R)
  same(#R.countdowns, 0, "no countdown with immediate_trigger")
  same(R.countdownPath, nil, "grace_countdown.lua not even loaded")
  same(R.focus.countdown, nil, "focus.countdown is nil")
  same(R.focus.previewCountdown(), false, "previewCountdown returns false")
  same(#R.menus, 0, "no Focus test menubar menu")
  same(R.focus.preview(), true, "proof preview remains callable without a countdown")
  same(R.focus.previewSuccessNotice(), true, "notification preview remains callable without a countdown")
end
do
  local R = load({ config = config({ remove_distraction = true }, "grace_trigger") })
  loaded(R)
  same(#R.bindings, 0, "no hotkeys without the proof action")
  same(#R.menus, 0, "no Focus test menubar menu for the countdown alone")
  R.focus.previewCountdown()
  same(#R.countdowns[1].previews, 1, "it previews the countdown")
  same(R.focus.preview(), false, "no proof preview")
  R.hs.shutdownCallback()
  same(R.countdowns[1].stops, 1, "the countdown is stopped at shutdown")
end
do
  local R = load({ config = config({ remove_distraction = true }, "grace_trigger") }, { countdownFail = true })
  loaded(R)
  same(R.focus.countdown, nil, "no countdown when it cannot load")
  same(#R.menus, 0, "no Focus test menubar menu")
  check(R.prints[1] and R.prints[1]:find("grace countdown could not load", 1, true), "the failure is printed")
  same(R.focus.previewCountdown(), false, "previewCountdown returns false")
  R.url = "https://www.youtube.com/"
  for i = 0, 600 do R.now = i * NS; R.focus.engine.poll() end
  same(#R.fakes.remove_distraction.activations, 1, "the blocker still works")
end

-- 12. Shortcuts from config.lua: bound only for loaded features, labelled, given to the proof action, deleted at shutdown.
local BOTH = { proof_window = { "ctrl", "alt", "cmd", "f" }, test_grace_countdown = { "ctrl", "alt", "cmd", "g" } }
local function withShortcuts(actions, trigger, shortcuts)
  local c = config(actions, trigger)
  c.shortcuts = shortcuts
  return c
end
local function bindingFor(R, key)
  for _, binding in ipairs(R.bindings) do if binding.key == key then return binding end end
end
local function noOldKeys(R, label)
  for _, binding in ipairs(R.bindings) do
    check(binding.key ~= "t" and binding.key ~= "p", label .. ": nothing binds t or p, got " .. tostring(binding.key))
  end
end
do  -- both names with grace_trigger: two bindings, each runs its own feature
  local R = load({ config = withShortcuts({ require_progress_proof = true }, "grace_trigger", BOTH) })
  loaded(R)
  same(#R.bindings, 2, "two hotkeys")
  local p, g = bindingFor(R, "f"), bindingFor(R, "g")
  check(p and g, "ctrl+alt+cmd+f and ctrl+alt+cmd+g are bound")
  same(table.concat(g.mods, ","), "ctrl,alt,cmd", "the countdown shortcut's modifiers")
  same(R.focus.hotkeys.proof_window, p, "focus.hotkeys.proof_window")
  same(R.focus.hotkeys.test_grace_countdown, g, "focus.hotkeys.test_grace_countdown")
  same(R.focus.shortcutLabels.test_grace_countdown, "⌃⌥⌘G", "the countdown label")
  p.fn()
  same(R.fakes.require_progress_proof.toggles, 1, "the proof shortcut toggles the proof window")
  same(#R.countdowns[1].previews, 0, "and not the countdown preview")
  g.fn()
  same(#R.countdowns[1].previews, 1, "the countdown shortcut runs the countdown preview")
  same(R.fakes.require_progress_proof.toggles, 1, "and not the proof window")
  noOldKeys(R, "both")
  R.hs.shutdownCallback()
  same(p.deletes, 1, "shutdown deletes the proof shortcut")
  same(g.deletes, 1, "shutdown deletes the countdown shortcut")
end
do  -- immediate_trigger: no countdown, so its shortcut is not bound
  local R = load({ config = withShortcuts({ require_progress_proof = true }, "immediate_trigger", BOTH) })
  loaded(R)
  same(#R.bindings, 1, "only the proof shortcut")
  same(R.bindings[1].key, "f", "the proof shortcut")
  same(R.focus.hotkeys.test_grace_countdown, nil, "test_grace_countdown is not bound")
  same(R.focus.shortcutLabels.test_grace_countdown, nil, "and has no label")
end
do  -- proof action off: its shortcut is not bound, and no host gets a label
  local R = load({ config = withShortcuts({ remove_distraction = true }, "grace_trigger", BOTH) })
  loaded(R)
  same(#R.bindings, 1, "only the countdown shortcut")
  same(R.bindings[1].key, "g", "the countdown shortcut")
  same(R.focus.hotkeys.proof_window, nil, "proof_window is not bound")
  same(R.hosts.remove_distraction.showShortcut, nil, "other actions get no label")
end
do  -- shortcuts = {}: nothing is bound, and the proof action gets no label
  local R = load({ config = withShortcuts({ require_progress_proof = true }, "grace_trigger", {}) })
  loaded(R)
  same(#R.bindings, 0, "no hotkeys with shortcuts = {}")
  same(next(R.focus.hotkeys), nil, "focus.hotkeys is empty")
  same(R.hosts.require_progress_proof.showShortcut, nil, "no label for the proof action")
  same(#R.menus, 0, "the Focus test menu is removed")
end
do  -- a binding that raises alerts and the rest still loads
  local R = load({ config = withShortcuts({ remove_distraction = true, require_progress_proof = true }, "grace_trigger", BOTH) },
    { bindFail = "f" })
  loaded(R)
  check(containsAlert(R, "Focus · the shortcut proof_window could not be set."), "the failed shortcut alerts")
  same(#R.alerts, 1, "only that alert")
  local printed = false
  for _, text in ipairs(R.prints) do printed = printed or text:find("Invalid key: f", 1, true) ~= nil end
  check(printed, "the error is printed")
  same(R.focus.hotkeys.proof_window, nil, "the failed shortcut is not in focus.hotkeys")
  same(R.focus.shortcutLabels.proof_window, nil, "and has no label")
  check(R.focus.hotkeys.test_grace_countdown ~= nil, "the other shortcut is still bound")
  same(#R.menus, 0, "the Focus test menu stays removed")
  check(R.focus.fire("https://www.youtube.com/") == true, "the blocker still works")
end
do  -- labels: glyphs in the order ⌃ ⌥ ⇧ ⌘ whatever order they were written in; the proof host gets the label
  local R = load({ config = withShortcuts({ remove_distraction = true, require_progress_proof = true }, "immediate_trigger",
    { proof_window = { "cmd", "shift", "alt", "ctrl", "k" } }) })
  loaded(R)
  same(R.bindings[1].key, "k", "the configured key")
  same(table.concat(R.bindings[1].mods, ","), "cmd,shift,alt,ctrl", "the modifiers as written")
  same(R.focus.shortcutLabels.proof_window, "⌃⌥⇧⌘K", "the label")
  same(R.hosts.require_progress_proof.showShortcut, "⌃⌥⇧⌘K", "the proof action's host has the label")
  same(R.hosts.remove_distraction.showShortcut, nil, "other actions' hosts have none")
end
do  -- the default: the proof action's host has ⌃⌥⌘F, other hosts none, and nothing binds t or p
  local R = load({ config = config({ remove_distraction = true, require_progress_proof = true }, "grace_trigger") })
  loaded(R)
  same(R.hosts.require_progress_proof.showShortcut, "⌃⌥⌘F", "the default label reaches the proof action")
  same(R.hosts.remove_distraction.showShortcut, nil, "remove_distraction's host has none")
  same(#R.bindings, 1, "no countdown shortcut by default")
  noOldKeys(R, "default")
end

-- 13. The time trigger: its selected actions, menu and console behavior.
local CLOCK = { on = true, at = "14:45", days = "weekdays", actions = { [CLOCKED] = true } }
local function clocked(actions, clock, shortcuts, trigger)
  local c = config(actions, trigger)
  c.time_trigger, c.shortcuts = clock, shortcuts
  return c
end
local function titles(items)
  local list = {}
  for i, item in ipairs(items) do list[i] = item.title .. (item.disabled and " (disabled)" or "") end
  return table.concat(list, " | ")
end
do  -- on: the clock is built, its action is loaded but not switched on for the distraction trigger
  local R = load({ config = clocked({ remove_distraction = true }, CLOCK) })
  loaded(R)
  local focus = R.focus
  check(focus.clock ~= nil and focus.clock.name == "time_trigger", "focus.clock")
  check(focus.actions[CLOCKED] ~= nil, "the clock's action is loaded")
  same(table.concat(focus.engine.status().enabled, ","), "remove_distraction", "the clock's action is not in enabled")
  check(focus.fire("https://www.youtube.com/") == true, "fire")
  same(#R.fakes[CLOCKED].activations, 0, "the distraction trigger does not start the clock's action")
  same(R.store[LAST_DAY_KEY], nil, "a Sunday: nothing marked at load")
end
for _, clock in ipairs({ { on = false, at = "14:45", days = "weekdays", actions = { [CLOCKED] = true } }, false }) do
  local R = load({ config = clocked({ remove_distraction = true }, clock or nil) }, { date = TUESDAY_1445 })
  loaded(R)
  local label = clock and "on = false" or "absent"
  same(R.focus.clock, nil, label .. ": no clock")
  same(R.focus.actions[CLOCKED], nil, label .. ": the clock's action is not loaded")
  for _, path in ipairs(R.actionPaths) do check(not path:find(CLOCKED, 1, true), label .. ": not even dofiled") end
  same(R.focus.fireClock(), false, label .. ": fireClock is false")
  same(R.store[LAST_DAY_KEY], nil, label .. ": nothing marked")
end
do  -- a saved active clock action is cleared with the clock off
  local R = load({ config = clocked({ remove_distraction = true }, nil) },
    { store = { [ACTIVE_KEY] = { version = 1, names = { CLOCKED } } } })
  loaded(R)
  check(R.focus.actions[CLOCKED] ~= nil, "loaded while still active")
  same(R.fakes[CLOCKED].resumes, 0, "not resumed")
  same(R.focus.clock, nil, "still no clock")
  check(not R.focus.engine.status().lockedDown, "no lockdown for an unselected action")
  same(R.store[ACTIVE_KEY], nil, "saved action removed")
end
do  -- a pending meditation saved before its removal has no live trigger, so the next start clears it
  local R = load({ config = clocked({ remove_distraction = true }, nil) },
    { store = { [ACTIVE_KEY] = { version = 1, names = { "record_20_minute_meditation" } } } })
  loaded(R)
  same(R.focus.actions.record_20_minute_meditation, nil, "not loaded")
  check(not R.focus.engine.status().lockedDown, "no lockdown for a removed action")
  same(R.store[ACTIVE_KEY], nil, "saved meditation removed")
end
do  -- both trigger maps independently select from the shared action set
  local time = { on = true, at = "14:45", days = "weekdays",
    actions = { [CLOCKED] = true, remove_distraction = true, require_progress_proof = true } }
  local R = load({ config = clocked({ remove_distraction = true }, time) }, { date = TUESDAY_NOON })
  loaded(R)
  check(R.focus.actions[CLOCKED] ~= nil and R.focus.actions.require_progress_proof ~= nil,
    "time-only actions load even when distraction map leaves them off")
  same(table.concat(R.focus.engine.status().enabled, ","), "remove_distraction", "distraction selection remains independent")
  check(R.focus.fireClock(), "manual time trigger fires")
  same(#R.fakes[CLOCKED].activations, 1, "time trigger starts its action")
  check(type(R.fakes.require_progress_proof.release) == "function", "time trigger starts proof")
  same(R.store[LAST_DAY_KEY], nil, "manual time trigger does not mark the day")
end
do  -- due at load: started at once, the day saved under focus.timeTrigger.lastDay.v1
  local R = load({ config = clocked({ remove_distraction = true }, CLOCK) }, { date = TUESDAY_1445 })
  loaded(R)
  same(#R.fakes[CLOCKED].activations, 1, "started at load")
  same(R.store[LAST_DAY_KEY], "2026-12-15", "the day saved under " .. LAST_DAY_KEY)
  same(table.concat(R.store[ACTIVE_KEY].names, ","), CLOCKED, "saved as active")
  local again = load({ config = clocked({ remove_distraction = true }, CLOCK) },
    { date = TUESDAY_1445, store = { [LAST_DAY_KEY] = "2026-12-15" } })
  loaded(again)
  same(#again.fakes[CLOCKED].activations, 0, "a day already marked does not start again after a reload")
end
do  -- test/show APIs replace the retired menubar items
  local R = load({ config = clocked({ require_progress_proof = true }, CLOCK) })
  loaded(R)
  local focus = R.focus
  same(#R.menus, 0, "no Focus test menubar menu")
  same(focus.preview(), true, "test Focus proof UI remains callable")
  same(focus.previewSuccessNotice(), true, "verified notice preview remains callable")
  same(focus.showProof(), true, "Show Focus proof forwards to the loaded action")
  check(focus.fireClock(), "the clock action can still start")
  R.url = "https://www.youtube.com/"
  check(focus.fire(R.url), "the proof action can still start")
  same(focus.showProof(), true, "Show Focus proof works when live")
  same(#R.menus, 0, "no Focus test menubar menu in any action state")
  R.hs.shutdownCallback()
end
do  -- the console: fireClock without a clock, status with the clock line
  local R = load({ config = clocked({ remove_distraction = true }, CLOCK) })
  loaded(R)
  local status = R.focus.status()
  same(status.clock, "tomorrow at 2:45 PM", "status.clock (a Sunday)")
  local found = false
  for _, line in ipairs(R.prints) do
    found = found or line == "[focus] time trigger starts tomorrow at 2:45 PM"
  end
  check(found, "status prints the clock line: " .. table.concat(R.prints, " / "))
  R.hs.shutdownCallback()
  check(not R.focus.engine.clockTimer, "shutdown stops the clock timer")
end

-- The configured timer, detector, grace, and consequences share the public action runtime.
do
  local R = load({ config = {
    actions = { grace_period = { mode = "grace", consequences = { require_proof_blocker = true, remove_distraction = true } } },
    time_triggers = { intervals = { { interval = 1, action = "rule_detector" } } },
    rules = { { domain = "youtube.com" } },
  } }, { store = { [GRACE_KEY] = 600 * NS } })
  loaded(R)
  local focus = R.focus
  local proofDefinition = focus.definitions.require_proof_blocker
  same(proofDefinition, focus.definitions.require_progress_proof, "the proof alias shares a definition")
  same(focus.definitions.lock_input_temporarily, nil, "an unselected action remains unavailable")
  local calls = {}
  for _, name in ipairs({ "rule_detector", "grace_period", "remove_distraction", "require_proof_blocker", "reset_grace_period" }) do
    local definition = focus.definitions[name]
    local code = definition.code
    definition.code = function(parameters)
      calls[#calls + 1] = name
      return code(parameters)
    end
  end
  local tick = focus.engine.pollTimer.fn
  R.url = "https://www.youtube.com/"
  local front = R.front
  R.front = { bundleID = function() return "com.example.other" end, name = function() return "Other" end }
  tick()
  same(table.concat(calls, ","), "rule_detector,grace_period", "the timer runs the actions outside Dia")
  same(R.diaReads, 0, "nothing read an unrelated app's tabs")
  R.front = front
  tick()
  same(table.concat(calls, ","), "rule_detector,grace_period,rule_detector,grace_period,remove_distraction,require_proof_blocker",
    "grace expiry dispatches both named definitions")
  same(R.store[GRACE_KEY], 600 * NS, "pending proof leaves grace exhausted")
  local release = R.fakes.require_progress_proof.release
  tick()
  same(#R.fakes.require_progress_proof.activations, 1, "confirmed pending proof does not start twice")
  check(release({ verified = true }), "verified proof released")
  same(calls[#calls], "reset_grace_period", "verified result calls the explicit reset")
  same(R.store[GRACE_KEY], 0, "verified live proof resets grace")
  local count = #calls
  release({ verified = true })
  same(#calls, count, "duplicate proof callback does not reset twice")
  R.hs.shutdownCallback()
  tick()
  same(#calls, count, "stopped tick does not call the detector")
end

do  -- A failed activation deliberately tries to report success before raising.
  local R = load({ config = config({ require_progress_proof = true, remove_distraction = true }, "grace_trigger") },
    { store = { [GRACE_KEY] = 600 * NS } })
  loaded(R)
  local stale
  local activate = R.focus.proofAction.activate
  R.focus.proofAction.activate = function(sighting, release)
    if stale then return activate(sighting, release) end
    stale = release
    release({ verified = true })
    error("proof startup failed")
  end
  R.url = "https://www.youtube.com/"
  R.focus.engine.pollTimer.fn()
  same(R.store[ACTIVE_KEY], nil, "failed activation is retired")
  same(R.store[GRACE_KEY], 600 * NS, "startup exception cannot refill grace")
  stale({ verified = true })
  same(R.store[GRACE_KEY], 600 * NS, "retired activation callback cannot refill grace")
  R.now = NS
  R.focus.engine.pollTimer.fn()
  same(#R.fakes.require_progress_proof.activations, 1, "a continuously open expired tab retries the failed proof")
  same(#R.fakes.remove_distraction.activations, 1, "the successful redirect does not repeat during that stretch")
  stale({ verified = true })
  same(R.store[GRACE_KEY], 600 * NS, "the failed activation callback cannot release the retried activation")
end

do  -- Interval-only actions are selected independently from the grace consequences.
  local R = load({ config = {
    actions = { grace_period = { mode = "grace", consequences = {} } },
    time_triggers = { intervals = {
      { interval = 15, action = "remove_distraction", parameters = { sighting = { host = "example.org" } } },
    } },
    rules = {},
  } })
  loaded(R)
  same(#R.intervalTimers, 2, "implicit rule detector plus configured interval")
  local timer = R.intervalTimers[2]
  same(timer.interval, 15, "interval seconds")
  local events = R.hs.caffeinate.watcher
  local power = R.focus.powerWatcher.fn
  power(events.screensDidSleep)
  power(events.screensDidLock)
  timer.fn()
  same(#R.fakes.remove_distraction.activations, 0, "custom interval is paused while the session is suspended")
  power(events.screensDidWake)
  timer.fn()
  same(#R.fakes.remove_distraction.activations, 0, "display wake does not resume a locked session")
  power(events.screensDidUnlock)
  timer.fn()
  same(R.fakes.remove_distraction.activations[1].host, "example.org", "generic interval forwards named parameters")
end

for _, spec in ipairs({
  { interval = 0, action = "fire_clock" },
  { interval = 2, action = "rule_detector" },
  { interval = 3, action = "wrong" },
  { interval = 3, action = "fire_distraction", parameters = { url = false } },
}) do
  local R = load({ config = {
    actions = { grace_period = { mode = "grace", consequences = { remove_distraction = true } } },
    time_triggers = { intervals = { spec } }, rules = {},
  } })
  check(not R.ok and containsAlert(R, R.err), "invalid explicit interval is rejected: " .. spec.action)
  same(#R.intervalTimers, 0, "invalid config starts no timers")
end

do -- No new gate starts while grace remains: visits only use grace.
  local cfg = config({ remove_distraction = true, require_progress_proof = true }, "grace_trigger")
  cfg.distraction_trigger.immediate_actions = { name_the_impulse = true }
  local R = load({ config = cfg }, { store = { [GRACE_KEY] = 120 * NS } })
  loaded(R)
  local gate = R.fakes.name_the_impulse
  R.url = "https://www.youtube.com/"
  check(not R.focus.engine.poll(), "entry during grace starts nothing")
  R.now = NS; R.focus.engine.poll()
  same(R.focus.trigger.remaining(), 479 * NS, "grace runs from entry")
  local dia = R.front
  R.front = { bundleID = function() return "com.example.other" end }
  R.focus.engine.appWatcher.fn(nil, R.hs.application.watcher.activated, R.front)
  R.front = dia
  R.focus.engine.poll()
  R.tabID = "tab2"; R.focus.engine.poll()
  check(not R.focus.call("name_the_impulse", { sighting = { host = "www.youtube.com" } }), "direct activation is suppressed")
  same(#gate.activations, 0, "app returns and new tabs during grace open no gate")
  same(R.focus.engine.inactiveReason(), nil, "the detector keeps running")
  R.now = 480 * NS; R.focus.engine.poll()
  same(#R.fakes.require_progress_proof.activations, 1, "proof starts at 600 accumulated seconds")
  same(#R.fakes.remove_distraction.activations, 1, "expiry removes distraction")
  same(#gate.activations, 0, "expiry opens no gate")
  R.hs.shutdownCallback()
end

do -- Other entry actions run once per visit while grace suppresses the gate.
  local cfg = config({ require_progress_proof = true }, "grace_trigger")
  cfg.distraction_trigger.immediate_actions = { name_the_impulse = true, remove_distraction = true }
  local R = load({ config = cfg })
  loaded(R)
  R.url = "https://www.youtube.com/"
  check(R.focus.engine.poll(), "the other entry action runs during grace")
  R.now = NS; R.focus.engine.poll()
  R.now = 2 * NS; R.focus.engine.poll()
  same(#R.fakes.remove_distraction.activations, 1, "a suppressed gate does not repeat the other action")
  same(#R.fakes.name_the_impulse.activations, 0, "the gate stays suppressed")
end

do -- After grace, the gate pauses the detector, latches its visit and resumes on reload.
  local cfg = config({ remove_distraction = true }, "grace_trigger")
  cfg.distraction_trigger.immediate_actions = { name_the_impulse = true }
  local R = load({ config = cfg }, { store = { [GRACE_KEY] = 600 * NS } })
  loaded(R)
  local gate = R.fakes.name_the_impulse
  R.now, R.url = 10 * NS, "https://www.youtube.com/"
  check(R.focus.engine.poll(), "the first visit runs the expiry actions")
  same(#gate.activations, 0, "the gate never comes before them")
  R.now = 15 * NS + 1
  check(R.focus.engine.poll(), "a sighting after the buffer starts the gate")
  same(#gate.activations, 1, "gate activated once")
  same(R.focus.engine.inactiveReason(), "locked_down", "question pauses detector")
  same(#R.fakes.remove_distraction.activations, 1, "the gate repeats no expiry action")
  check(gate.release({ answered = true }), "answer releases the gate")
  R.focus.engine.poll()
  same(#gate.activations, 1, "same visit does not prompt on answer")
  local dia = R.front
  R.front = { bundleID = function() return "com.example.other" end }
  R.focus.engine.appWatcher.fn(nil, R.hs.application.watcher.activated, R.front)
  R.front = dia
  R.focus.engine.poll()
  same(#gate.activations, 2, "app return starts a new gate even between polls")
  R.hs.shutdownCallback()

  local resumed = load({ config = cfg }, { store = {
    [GRACE_KEY] = 600 * NS, [ACTIVE_KEY] = { version = 1, names = { "name_the_impulse" } },
  } })
  loaded(resumed)
  same(resumed.fakes.name_the_impulse.resumes, 1, "pending gate resumes on reload")
  same(#resumed.fakes.remove_distraction.activations, 0, "resume does not dispatch removal")
  same(resumed.focus.engine.inactiveReason(), "locked_down", "resumed gate pauses detector")
  check(resumed.fakes.name_the_impulse.release({ answered = true }), "resumed gate releases")
  resumed.now, resumed.url = 6 * NS, "https://www.youtube.com/"
  resumed.focus.engine.poll()
  same(#resumed.fakes.name_the_impulse.activations, 0, "resumed answer does not immediately ask again")
end

do
  local cfg = config({ require_progress_proof = true, name_the_impulse = true }, "grace_trigger")
  cfg.distraction_trigger.immediate_actions = { name_the_impulse = true }
  local R = load({ config = cfg }, { store = {
    [ACTIVE_KEY] = { version = 1, names = { "name_the_impulse", "require_progress_proof" } },
  } })
  loaded(R)
  local suspended = R.hosts.require_progress_proof.suspended
  same(suspended(), true, "the proof lock waits for the impulse question")
  check(R.fakes.name_the_impulse.release({ answered = true }), "the question is answered")
  same(suspended(), false, "then the proof lock applies")
  local events, power = R.hs.caffeinate.watcher, R.focus.powerWatcher.fn
  power(events.systemWillSleep)
  power(events.screensDidLock)
  same(suspended(), true, "sleep suspends the proof lock")
  power(events.systemDidWake)
  same(suspended(), true, "a locked screen keeps it suspended")
  power(events.screensDidUnlock)
  same(suspended(), false, "unlocking restores it")
end

do -- New detector entries and lockdown sightings respect natural grace expiry.
  local cfg = config({ require_progress_proof = true, remove_distraction = true, name_the_impulse = true },
    "grace_trigger")
  cfg.distraction_trigger.immediate_actions = { name_the_impulse = true }
  local R = load({ config = cfg })
  loaded(R)
  local gate, proof = R.fakes.name_the_impulse, R.fakes.require_progress_proof
  local sighting = { host = "www.youtube.com" }
  R.url = "https://www.youtube.com/"
  check(not R.focus.engine.poll(), "entry starts the grace stretch without a gate")
  R.now = 599 * NS
  check(not R.focus.engine.poll(), "grace stays live with a second remaining")
  R.now, R.tabID = 600 * NS, "tab2"
  check(R.focus.engine.poll(), "a new tab on the exhaustion tick still dispatches consequences")
  same(#proof.activations, 1, "the new entry did not postpone proof")
  same(#R.fakes.remove_distraction.activations, 1, "removal runs on the exhaustion tick")
  same(R.raised[1], "require_progress_proof", "expiry synchronously checks the blocked tab under proof")
  same(#gate.activations, 0, "detector, configured consequences, and synchronous lockdown suppress the new gate")
  same(R.store[GRACE_KEY], 600 * NS, "exhaustion is persisted")
  check(not R.focus.call("name_the_impulse", { sighting = sighting }), "direct activation is also suppressed")
  local function checkBrowser()
    for _, watcher in ipairs(R.appWatchers) do
      if watcher.started then watcher.fn(nil, R.hs.application.watcher.activated, R.front) end
    end
  end
  for _, now in ipairs({ 601 * NS, 605 * NS - 1000000, 605 * NS }) do
    R.now = now
    checkBrowser()
    same(#gate.activations, 0, "lockdown suppresses impulse through exactly five seconds")
  end
  R.now = 605 * NS + 1
  checkBrowser()
  same(#gate.activations, 1, "the first sighting beyond five seconds starts the gate")
  same(#proof.activations, 1, "the same proof remains pending")
  local release = gate.release
  checkBrowser()
  same(gate.release, release, "further sightings keep the active gate session")
  same(#gate.activations, 1, "the active gate is never restarted")
end

do -- Other immediate entry actions still run while the impulse buffer is active.
  local cfg = config({ require_progress_proof = true }, "grace_trigger")
  cfg.distraction_trigger.immediate_actions = { name_the_impulse = true, remove_distraction = true }
  local R = load({ config = cfg }, { store = { [GRACE_KEY] = 600 * NS } })
  loaded(R)
  R.now, R.url = NS, "https://www.youtube.com/"
  check(R.focus.engine.poll(), "startup buffer does not prevent other immediate actions")
  check(#R.fakes.remove_distraction.activations > 0, "immediate removal still runs")
  same(#R.fakes.require_progress_proof.activations, 1, "restored exhaustion still starts proof")
  same(#R.fakes.name_the_impulse.activations, 0, "impulse observes the same startup buffer")
end

do -- A confirmed distraction under proof starts the immediate gate and raises it last.
  local cfg = config({ require_progress_proof = true }, "grace_trigger")
  cfg.distraction_trigger.immediate_actions = { name_the_impulse = true }
  local R = load({ config = cfg }, { store = {
    [GRACE_KEY] = 600 * NS,
    [ACTIVE_KEY] = { version = 1, names = { "require_progress_proof" } },
  } })
  loaded(R)
  local gate, proof = R.fakes.name_the_impulse, R.fakes.require_progress_proof
  same(proof.resumes, 1, "saved proof resumes independently")
  local function checkBrowser()
    for _, watcher in ipairs(R.appWatchers) do
      if watcher.started then watcher.fn(nil, R.hs.application.watcher.activated, R.front) end
    end
  end
  checkBrowser()
  same(#gate.activations, 0, "clear browser observation opens no gate")
  R.url = "https://www.youtube.com/"
  R.readFails = true
  checkBrowser()
  same(#gate.activations, 0, "unreadable browser observation opens no gate")
  R.readFails = false

  R.focus.engine.pause(true)
  checkBrowser()
  same(#gate.activations, 0, "suspended engine starts no gate")
  R.url = "https://example.org/"
  R.focus.engine.wake()
  R.url = "https://www.youtube.com/"
  proof.previewing = true
  checkBrowser()
  same(#gate.activations, 0, "preview suppresses gate dispatch")
  proof.previewing = false
  R.raised = {}

  R.now = 5 * NS + 1
  local before = R.diaReads
  checkBrowser()
  same(R.diaReads, before + 1, "activation cannot re-enter the lockdown check")
  same(#gate.activations, 1, "confirmed distraction under proof starts one gate")
  same(gate.activations[1].host, "www.youtube.com", "gate gets the confirmed sighting")
  same(table.concat(R.raised, ","), "require_progress_proof,name_the_impulse", "impulse raises after proof")
  same(#R.focus.engine.status().active, 2, "both actions stay pending")
  local release = gate.release
  checkBrowser()
  same(gate.release, release, "repeated sightings leave the gate session and review intact")
  same(gate.shows, 2, "repeated sighting brings the same gate forward")
  same(#gate.activations, 1, "repeated sighting does not open another gate")
  check(release({ answered = true }), "impulse completion releases its own gate")
  same(table.concat(R.focus.engine.status().active, ","), "require_progress_proof", "proof stays pending")
  same(#proof.activations, 0, "resumed proof is not started again")
  same(R.store[GRACE_KEY], 600 * NS, "impulse completion does not refill grace")
end

do -- A launch counts as grace running out; a reload does not. Dia is read even behind Hammerspoon.
  local cfg = config({ require_progress_proof = true, remove_distraction = true }, "grace_trigger")
  cfg.distraction_trigger.immediate_actions = { name_the_impulse = true }
  local function start(seed)
    local R = load({ config = cfg }, seed)
    loaded(R)
    return R, R.fakes.require_progress_proof, R.fakes.name_the_impulse
  end

  local R, proof, gate = start({ processID = 42, behind = true, url = "https://www.youtube.com/" })
  same(#proof.activations, 1, "a listed tab behind Hammerspoon starts proof at launch")
  same(proof.activations[1].host, "www.youtube.com", "proof gets the sighting")
  same(#R.fakes.remove_distraction.activations, 1, "and removes the tab")
  same(#gate.activations, 0, "a launch never starts the impulse question")
  same(R.store[GRACE_KEY], 600 * NS, "the launch saves grace as used up")
  same(R.store[LAUNCH_KEY], 42, "the process is remembered")

  R, proof, gate = start({ processID = 42, behind = true })
  same(#proof.activations, 0, "no listed tab: no proof yet")
  same(R.focus.trigger.remaining(), 0, "but no grace either")
  R.now, R.url = 90 * NS, "https://www.youtube.com/"
  R.focus.engine.poll()
  same(#proof.activations, 0, "a tab behind another app is left alone after launch")
  R.front = R.hs.application.get(DIA)
  check(R.focus.engine.poll(), "the first visit fires")
  same(#proof.activations, 1, "the first visit starts proof")
  same(#gate.activations, 0, "however late, the question does not come first")

  R, proof = start({ behind = true, url = "https://www.youtube.com/", store = { [GRACE_KEY] = 120 * NS } })
  same(#proof.activations, 0, "a reload does not look behind")
  same(R.focus.trigger.remaining(), 480 * NS, "a reload keeps the grace left")

  R, proof = start({ processID = 42, diaClosed = true, url = "https://www.youtube.com/" })
  same(R.diaReads, 0, "a closed Dia is never opened to be read")

  R, proof = start({ processID = 42, behind = true, readFails = true, url = "https://www.youtube.com/" })
  same(R.diaReads, 1, "one read at launch")
  R.readFails = false
  R.delayed[#R.delayed].fn()
  same(#proof.activations, 1, "a failed read is tried again")

  R, proof = start({ processID = 42, behind = true, readFails = true })
  for _ = 1, 2 do R.delayed[#R.delayed].fn() end
  same(R.diaReads, 3, "three reads at most")
  R.hs.shutdownCallback()

  R, proof = start({ processID = 42, behind = true, url = "https://www.youtube.com/",
    store = { [ACTIVE_KEY] = { version = 1, names = { "require_progress_proof" } } } })
  same(proof.resumes, 1, "pending proof resumes at launch")
  same(#proof.activations, 0, "and is not started twice")
  same(#R.fakes.remove_distraction.activations, 1, "the listed tab is still removed")
  same(R.raised[#R.raised], "require_progress_proof", "and proof comes forward")
end

print("PASS trigger/tests/main.lua")
