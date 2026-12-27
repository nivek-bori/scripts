-- Tests for the engine, action lifecycle and daily trigger with mocked Hammerspoon.
-- The real trigger/active_actions.lua runs over a fake settings table. Run from the repository root.
local KEY = "focus.activeActions.v1"
local DIA = "company.thebrowser.dia"
local SAVE_FAILED = "The pending block could not be saved. Retrying while distractions stay blocked."
local LOCK_TEXT = "The input lock could not start. Retrying."
local ACTIVATED, TERMINATED = 1, 2
local NS = 1000000000
local SIGHT = { host = "example.com", url = "https://example.com/", browser = "dia" }
local SIGHT2 = { host = "example.org", url = "https://example.org/", browser = "dia" }

local function check(cond, msg)
  if not cond then error(msg or "check failed", 2) end
end

local function eq(a, b)
  return table.concat(a, ",") == table.concat(b, ",")
end

local function resource(fn)
  return {
    fn = fn,
    start = function(self) self.running = true; return self end,
    stop = function(self) self.running = false end,
  }
end

-- o: holds (keep active until release), resume, resumeError, activateError, blockable,
-- notice (records setNotice), stoppable, previewable (isPreviewing reads a.previewing).
local function makeAction(S, name, o)
  local a = { name = name, activations = 0, resumes = 0, blocked = {}, blockedCalls = 0, noticeCalls = 0, stops = 0,
    previewing = false }
  a.activate = function(sighting, release)
    a.activations = a.activations + 1
    a.sighting = sighting
    a.release = release
    S.events[#S.events + 1] = name .. ".activate"
    if o.activateError then error(o.activateError, 0) end
    if not o.holds then release() end
  end
  if o.resume then
    a.resume = function(release)
      a.resumes = a.resumes + 1
      a.resumeRelease = release
      S.events[#S.events + 1] = name .. ".resume"
      if o.resumeError then error(o.resumeError, 0) end
    end
  end
  if o.blockable then
    a.onDistractionBlocked = function(sighting) a.blockedCalls = a.blockedCalls + 1; a.blocked[#a.blocked + 1] = sighting end
  end
  if o.notice then
    a.setNotice = function(text) a.noticeCalls = a.noticeCalls + 1; a.lastNotice = text end
  end
  if o.stoppable then
    a.stop = function() a.stops = a.stops + 1 end
  end
  if o.previewable then
    a.isPreviewing = function() return a.previewing end
  end
  return a
end

-- spec.defs: name -> action options; spec.enabled: ordered names switched on; spec.store: pre-seeded settings;
-- spec.clock: one selected clock action; spec.clockActions: selected names.
-- spec.noClockAction: pass a clock without actions. os.date("*t") returns S.date.
local function setup(spec)
  spec = spec or {}
  local S = {
    store = spec.store or {}, failSet = false, alerts = {}, printed = {}, events = {},
    upkeeps = {}, polls = {}, observes = {}, now = 1000, front = nil,
    date = { year = 2026, month = 12, day = 15, hour = 14, min = 45, sec = 0, wday = 3 }, dateFormats = {},
  }
  local settings = {
    get = function(k) return S.store[k] end,
    set = function(k, v) if S.failSet then error("nope") end; S.store[k] = v end,
    clear = function(k) if S.failSet then error("nope") end; S.store[k] = nil end,
  }
  local hs = {
    timer = {
      absoluteTime = function() return S.now end,
      new = function(interval, fn)
        local r = resource(fn); r.interval = interval; S.polls[#S.polls + 1] = r; return r
      end,
      doEvery = function(interval, fn)
        local r = resource(fn); r.interval = interval; r:start(); S.upkeeps[#S.upkeeps + 1] = r; return r
      end,
    },
    application = {
      frontmostApplication = function() return S.front end,
      watcher = {
        activated = ACTIVATED, terminated = TERMINATED,
        new = function(fn) local r = resource(fn); S.watcher = r; return r end,
      },
    },
    alert = { show = function(msg) S.alerts[#S.alerts + 1] = msg end },
  }
  local fakeOS = setmetatable({
    date = function(format) S.dateFormats[#S.dateFormats + 1] = format; return S.date end,
  }, { __index = os })
  local env = setmetatable({
    hs = hs,
    os = fakeOS,
    print = function(...)
      local parts = {}
      for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
      S.printed[#S.printed + 1] = table.concat(parts, " ")
    end,
  }, { __index = _G })
  local function module(path) return assert(loadfile(path, "t", env))() end
  local activeActions = module("trigger/active_actions.lua")(settings)

  local lockdown = { active = false, starts = 0, stops = 0, text = nil }
  function lockdown.start(onBlocked, onNotice)
    lockdown.active = true
    lockdown.starts = lockdown.starts + 1
    lockdown.onBlocked, lockdown.onNotice = onBlocked, onNotice
    S.events[#S.events + 1] = "lockdown.start"
  end
  function lockdown.stop()
    lockdown.active = false
    lockdown.stops = lockdown.stops + 1
    S.events[#S.events + 1] = "lockdown.stop"
  end
  function lockdown.isActive() return lockdown.active end
  function lockdown.check(force) S.events[#S.events + 1] = "check:" .. tostring(force) end
  function lockdown.notice() return lockdown.text end

  local distractions = { bundleID = DIA, looks = 0, sighting = nil, status = nil }
  function distractions.look()
    distractions.looks = distractions.looks + 1
    return distractions.sighting, distractions.status
  end

  local actions, enabled = {}, spec.enabled or {}
  for name, o in pairs(spec.defs or {}) do actions[name] = makeAction(S, name, o) end
  local selected = {}
  for _, name in ipairs(enabled) do selected[name] = true end

  local clock
  if spec.clock then
    clock = { name = "time_trigger", isDue = false, dueCalls = 0, firedAt = {}, nextCalls = {} }
    function clock.due(t) clock.dueCalls = clock.dueCalls + 1; clock.lastAsked = t; return clock.isDue end
    function clock.fired(t)
      clock.firedAt[#clock.firedAt + 1] = t
      clock.isDue = false
      S.events[#S.events + 1] = "clock.fired"
    end
    function clock.next(t) clock.nextCalls[#clock.nextCalls + 1] = t; return "today at 2:45 PM" end
  end

  local clockNames = clock and not spec.noClockAction and (spec.clockActions or { spec.clock }) or {}
  for _, name in ipairs(clockNames) do selected[name] = true end
  local runtime = module("action_registry.lua")()
  local completions = {}
  local lifecycle = module("trigger/action_lifecycle.lua")({
    actions = actions, activeActions = activeActions, lockdown = lockdown,
    onComplete = function(name, result) completions[#completions + 1] = { name = name, result = result } end,
  })
  for name in pairs(actions) do
    runtime.register(name, {
      parameters = { sighting = { type = "table", optional = true } },
      code = function(parameters) return lifecycle.activate(name, parameters.sighting) end,
    })
  end
  local function dispatch(names, sighting)
    if #names == 0 then return false end
    return lifecycle.batch(function()
      for _, name in ipairs(names) do runtime.call(name, { sighting = sighting }) end
      return true
    end)
  end
  local function fireDistraction(sighting) return dispatch(enabled, sighting) end
  local trigger = module("action_grace_period/action.lua")({ expire = fireDistraction })
  runtime.register("grace_period", trigger.observation)
  local engine
  runtime.register("rule_detector", module("action_rule_detector/action.lua")({
    read = distractions.look, now = hs.timer.absoluteTime, log = function() end,
    inactiveReason = function() return engine.inactiveReason() end,
    observe = function(parameters)
      S.observes[#S.observes + 1] = parameters
      return runtime.call("grace_period", parameters)
    end,
  }))
  local fireClock, checkClock = module("trigger/daily_actions.lua")({
    clock = clock, hasActions = #clockNames > 0, now = function() return fakeOS.date("*t") end,
    unavailable = function() return engine.clockUnavailable() end,
    dispatch = function() return dispatch(clockNames) end,
    fire = function() return runtime.call("fire_clock") end,
  })
  runtime.register("fire_clock", fireClock)
  runtime.register("check_clock", checkClock)
  local intervals = { { interval = 1, action = "rule_detector" } }
  if #clockNames > 0 then intervals[#intervals + 1] = { interval = 30, action = "check_clock" } end
  engine = module("trigger/engine.lua")({
    call = runtime.call, makeInterval = module("trigger/interval_trigger.lua"), intervals = intervals,
    lifecycle = lifecycle, grace = trigger, distractionNames = enabled, selected = selected,
    fireDistraction = fireDistraction, bundleID = DIA, clock = clock,
  })
  return {
    S = S, engine = engine, trigger = trigger, lockdown = lockdown, distractions = distractions,
    activeActions = activeActions, actions = actions, clock = clock, completions = completions,
  }
end

local tests = {}
local function test(name, fn) tests[#tests + 1] = { name = name, fn = fn } end

test("fire runs the switched-on actions in enabled order", function()
  local t = setup{ defs = { alpha = {}, zeta = {}, off = {} }, enabled = { "zeta", "alpha" } }
  check(t.engine.fire(SIGHT) == true, "fire returns true")
  local activations = {}
  for _, event in ipairs(t.S.events) do
    if event:match("%.activate$") then activations[#activations + 1] = event end
  end
  check(eq(activations, { "zeta.activate", "alpha.activate" }), "enabled order, not sorted order: " .. table.concat(activations, ","))
  check(t.actions.off.activations == 0, "switched-off action is not activated")
  check(not t.activeActions.any(), "release-at-once actions are not active afterwards")
  check(t.lockdown.starts == 0, "no lockdown when everything releases at once")
  check(#t.completions == 0, "generic release reports no proof result")
end)

test("an action that releases at once is not active, causes no lockdown and has no completion result", function()
  local t = setup{ defs = { quick = {} }, enabled = { "quick" } }
  t.engine.fire(SIGHT)
  check(not t.activeActions.isActive("quick"), "quick is not active")
  check(t.lockdown.starts == 0, "lockdown.start not called")
  check(#t.S.upkeeps == 0, "no upkeep timer")
  check(#t.completions == 0, "generic release reports no proof result")
end)

test("an action that holds causes lockdown (start then check(true)); detector forwards false and skips the browser read", function()
  local t = setup{ defs = { hold = { holds = true } }, enabled = { "hold" } }
  check(t.engine.fire(SIGHT) == true, "fire returns true")
  check(eq(t.S.events, { "hold.activate", "lockdown.start", "check:true" }), "order: " .. table.concat(t.S.events, ","))
  check(t.activeActions.isActive("hold"), "hold is active")
  check(#t.completions == 0, "generic release reports no proof result")
  local upkeep = t.S.upkeeps[1]
  check(upkeep and upkeep.interval == 2 and upkeep.running, "upkeep timer every 2 s is running")
  local observes, looks = #t.S.observes, t.distractions.looks
  check(t.engine.poll() == false, "poll returns false during lockdown")
  check(#t.S.observes == observes + 1 and t.S.observes[#t.S.observes].status == "locked_down", "lockdown sent as false")
  check(t.distractions.looks == looks, "poll never calls distractions.look during lockdown")
end)

test("release() ends lockdown, clears the store, calls onChange, returns true, and is idempotent", function()
  local t = setup{ defs = { hold = { holds = true } }, enabled = { "hold" } }
  local changes = 0
  t.engine.onChange = function() changes = changes + 1 end
  t.engine.fire(SIGHT)
  local before = changes
  local release = t.actions.hold.release
  check(release() == true, "first release returns true")
  check(not t.lockdown.isActive() and t.lockdown.stops == 1, "lockdown stopped")
  check(t.S.store[KEY] == nil, "store key cleared")
  check(#t.completions == 0, "generic release reports no proof result")
  check(changes == before + 1, "onChange called")
  check(t.S.upkeeps[1].running == false, "upkeep timer stopped")
  check(release() == true, "second release returns true")
  check(#t.completions == 0, "generic release reports no proof result")
  check(t.lockdown.stops == 1, "second release does not stop lockdown again")
end)

test("when the store cannot save, release() returns false and the upkeep timer completes it", function()
  local t = setup{ defs = { hold = { holds = true } }, enabled = { "hold" } }
  local changes = 0
  t.engine.onChange = function() changes = changes + 1 end
  t.engine.fire(SIGHT)
  local release = t.actions.hold.release
  local before = changes
  local verified = { verified = true }
  t.S.failSet = true
  check(release(verified) == false, "release returns false when the save fails")
  check(t.activeActions.isActive("hold"), "hold stays active")
  check(t.S.store[KEY] ~= nil, "stored value still there")
  check(changes == before, "no onChange while the release is pending")
  check(#t.completions == 0, "generic release reports no proof result")
  check(t.lockdown.isActive(), "lockdown still on")
  check(#t.S.upkeeps == 1 and t.S.upkeeps[1].interval == 2 and t.S.upkeeps[1].running, "upkeep timer running")
  local upkeep = t.S.upkeeps[1]
  t.S.failSet = false
  upkeep.fn()
  check(not t.activeActions.isActive("hold"), "hold released by upkeep")
  check(not t.lockdown.isActive(), "lockdown stopped by upkeep")
  check(t.S.store[KEY] == nil, "store cleared by upkeep")
  check(#t.completions == 1 and t.completions[1].result == verified, "confirmed result reported exactly once")
  check(release(verified) and #t.completions == 1, "duplicate callback ignored")
  check(changes == before + 1, "onChange called by upkeep")
  check(upkeep.running == false, "upkeep timer stopped")
end)

test("start() drops a saved action with no enabled trigger without resuming it", function()
  local t = setup{ store = { [KEY] = { version = 1, names = { "x" } } },
    defs = { x = { resume = true, holds = true } }, enabled = {} }
  t.engine.start()
  check(t.actions.x.resumes == 0 and t.actions.x.activations == 0, "not resumed or activated")
  check(not t.activeActions.any() and t.S.store[KEY] == nil, "saved activation removed")
  check(not t.lockdown.isActive() and t.lockdown.starts == 0, "no lockdown")
end)

test("start() retries removing an unselected saved action after a save failure", function()
  local t = setup{ store = { [KEY] = { version = 1, names = { "x" } } },
    defs = { x = { resume = true, holds = true } }, enabled = {} }
  t.S.failSet = true
  t.engine.start()
  check(t.actions.x.resumes == 0, "not resumed while removal is pending")
  check(t.activeActions.isActive("x") and t.lockdown.isActive(), "holds until save succeeds")
  t.S.failSet = false
  t.S.upkeeps[1].fn()
  check(not t.activeActions.any() and not t.lockdown.isActive(), "retry removes and unlocks")
end)

test("start() drops a saved name that is not loaded", function()
  local t = setup{ store = { [KEY] = { version = 1, names = { "ghost" } } }, defs = {}, enabled = {} }
  t.engine.start()
  check(t.S.store[KEY] == nil, "ghost dropped from the store")
  check(#t.activeActions.names() == 0, "nothing active")
  check(t.lockdown.starts == 0, "no lockdown")
  check(#t.completions == 0, "generic release reports no proof result")
end)

test("start() releases a saved action that has no resume", function()
  local t = setup{ store = { [KEY] = { version = 1, names = { "plain" } } }, defs = { plain = { holds = true } }, enabled = {} }
  t.engine.start()
  check(t.actions.plain.activations == 0, "activate not called")
  check(not t.activeActions.isActive("plain"), "plain released")
  check(t.S.store[KEY] == nil, "store cleared")
  check(t.lockdown.starts == 0, "no lockdown")
end)

test("an action whose activate raises is released and alerted", function()
  local t = setup{ defs = { bad = { activateError = "boom" } }, enabled = { "bad" } }
  check(t.engine.fire(SIGHT) == true, "fire still returns true")
  check(eq(t.S.alerts, { "Focus · bad could not start." }), "alert shown: " .. table.concat(t.S.alerts, "|"))
  check(not t.activeActions.isActive("bad"), "bad is not active")
  check(t.lockdown.starts == 0, "no lockdown nobody can end")
  check(t.S.store[KEY] == nil, "store cleared")
  check(#t.completions == 0, "generic release reports no proof result")
end)

test("an action whose resume raises is released and alerted", function()
  local t = setup{
    store = { [KEY] = { version = 1, names = { "x" } } },
    defs = { x = { resume = true, resumeError = "boom" } },
    enabled = { "x" },
  }
  t.engine.start()
  check(eq(t.S.alerts, { "Focus · x could not start." }), "alert shown: " .. table.concat(t.S.alerts, "|"))
  check(not t.activeActions.isActive("x"), "x is not active")
  check(t.lockdown.starts == 0, "no lockdown")
  check(t.S.store[KEY] == nil, "store cleared")
end)

test("fire and poll do nothing while an action is previewing; poll then calls observe(nil, now)", function()
  local t = setup{ defs = { prev = { previewable = true }, other = {} }, enabled = { "other", "prev" } }
  t.actions.prev.previewing = true
  check(t.engine.fire(SIGHT) == false, "fire returns false while previewing")
  check(t.actions.other.activations == 0 and t.actions.prev.activations == 0, "no activate while previewing")
  t.distractions.sighting, t.distractions.status = SIGHT, "distraction"
  local observes = #t.S.observes
  check(t.engine.poll() == false, "poll returns false while previewing")
  check(#t.S.observes == observes + 1, "poll calls observe once")
  local last = t.S.observes[#t.S.observes]
  check(not last.is_distraction_open and last.observed_at_ns == t.S.now, "preview sent as false")
  check(t.distractions.looks == 0, "no look while previewing")
  t.actions.prev.previewing = false
  check(t.engine.fire(SIGHT) == true, "fire works again once the preview is closed")
  check(t.actions.other.activations == 1, "other activated after the preview")
end)

test("an unconfirmed look forwards false and excludes the unobserved interval", function()
  local t = setup{ defs = { hold = { holds = true } }, enabled = { "hold" } }
  t.distractions.sighting, t.distractions.status = SIGHT, "distraction"
  t.S.now = 0
  check(not t.engine.poll(), "first observation")
  t.S.now = 100 * NS
  check(not t.engine.poll(), "second observation")
  t.distractions.sighting, t.distractions.status = nil, "unconfirmed"
  t.S.now = 200 * NS
  check(not t.engine.poll(), "unconfirmed look does not fire")
  local observation = t.S.observes[#t.S.observes]
  check(not observation.is_distraction_open and observation.status == "unconfirmed", "unconfirmed sent as false")
  t.distractions.sighting, t.distractions.status = SIGHT, "distraction"
  t.S.now = 500 * NS
  check(not t.engine.poll() and t.trigger.remaining() == 500 * NS, "no charge for the gap")
end)

test("a confirmed stretch fires at 600 seconds", function()
  local t = setup{ defs = { hold = { holds = true } }, enabled = { "hold" } }
  t.distractions.sighting, t.distractions.status = SIGHT, "distraction"
  t.S.now = 0
  check(not t.engine.poll() and t.actions.hold.activations == 0, "starts the stretch")
  t.S.now = 600 * NS
  check(t.engine.poll(), "exhausted grace fires")
  check(t.actions.hold.activations == 1 and t.actions.hold.sighting == SIGHT, "hold activated with the sighting")
  check(t.lockdown.isActive(), "lockdown started")
end)

test("notices reach setNotice only when they change", function()
  local t = setup{ defs = { hold = { holds = true, notice = true } }, enabled = { "hold" } }
  t.engine.fire(SIGHT)
  check(t.actions.hold.noticeCalls == 0, "no notice sent when there is none")
  t.lockdown.text = "Couldn’t monitor app changes. Retrying."
  t.lockdown.onNotice(t.lockdown.text)
  check(t.actions.hold.noticeCalls == 1 and t.actions.hold.lastNotice == t.lockdown.text, "first change sent")
  t.lockdown.onNotice(t.lockdown.text)
  check(t.actions.hold.noticeCalls == 1, "same text not sent again")
  t.lockdown.text = nil
  t.lockdown.onNotice(nil)
  check(t.actions.hold.noticeCalls == 2 and t.actions.hold.lastNotice == nil, "clearing is sent once")
  t.lockdown.onNotice(nil)
  check(t.actions.hold.noticeCalls == 2, "clearing again is not sent again")
end)

test("a notice that already exists reaches an action right after its activate returns", function()
  local t = setup{ defs = { hold = { holds = true, notice = true } }, enabled = { "hold" } }
  local hold = t.actions.hold
  local activateNow = hold.activate
  local activationsAtNotice
  hold.activate = function(...) activateNow(...); return true end
  hold.setNotice = function(text)
    hold.noticeCalls = hold.noticeCalls + 1
    hold.lastNotice = text
    activationsAtNotice = hold.activations
  end
  t.lockdown.text = LOCK_TEXT                         -- the problem exists before the trigger fires
  t.engine.fire(SIGHT)
  check(hold.noticeCalls == 1 and hold.lastNotice == LOCK_TEXT, "existing notice sent without a change")
  check(activationsAtNotice == 1, "sent after activate returned")

  check(hold.release() == true, "released")
  t.engine.fire(SIGHT)                                -- same notice, new activation
  check(hold.noticeCalls == 2 and hold.lastNotice == LOCK_TEXT, "a new activation gets the unchanged notice again")
  check(activationsAtNotice == 2, "after the second activate")
end)

test("a notice that already exists reaches an action resumed by start()", function()
  local t = setup{
    defs = { hold = { holds = true, notice = true, resume = true } },
    enabled = { "hold" },
    store = { [KEY] = { version = 1, names = { "hold" } } },
  }
  t.lockdown.text = LOCK_TEXT
  t.engine.start()
  check(t.actions.hold.resumes == 1, "resumed")
  check(t.actions.hold.noticeCalls == 1 and t.actions.hold.lastNotice == LOCK_TEXT, "resumed action got the existing notice")
end)

test("a later action gets the notice an earlier active action already has", function()
  local t = setup{
    defs = { first = { holds = true, notice = true }, second = { holds = true, notice = true } },
    enabled = { "first" },
  }
  t.lockdown.text = LOCK_TEXT
  t.engine.fire(SIGHT)
  check(t.actions.first.lastNotice == LOCK_TEXT, "first got it")
  -- second becomes active through a restart while the notice is unchanged
  local t2 = setup{
    defs = { first = { holds = true, notice = true, resume = true }, second = { holds = true, notice = true } },
    enabled = { "first", "second" },
    store = t.S.store,
  }
  t2.lockdown.text = LOCK_TEXT
  t2.engine.start()
  t2.engine.fire(SIGHT)
  check(t2.actions.first.noticeCalls == 1, "first not sent the same notice twice")
  check(t2.actions.second.noticeCalls == 1 and t2.actions.second.lastNotice == LOCK_TEXT, "second got the unchanged notice")
end)

test("activate is never called on an active action, and onDistractionBlocked only reaches active ones", function()
  local t = setup{
    defs = { hold = { holds = true, blockable = true }, quick = { blockable = true }, idle = { blockable = true, holds = true } },
    enabled = { "quick", "hold" },
  }
  t.engine.fire(SIGHT)
  t.engine.fire(SIGHT2)
  t.lockdown.onBlocked(SIGHT)
  check(t.actions.hold.activations == 1, "hold activated once across two firings")
  check(t.actions.quick.activations == 2, "quick (released at once) activated on each firing")
  check(#t.actions.hold.blocked == 2 and t.actions.hold.blocked[1] == SIGHT2 and t.actions.hold.blocked[2] == SIGHT,
    "hold told on the second firing and on the lockdown block")
  check(#t.actions.quick.blocked == 0, "a released action is never told")
  check(t.actions.idle.activations == 0 and #t.actions.idle.blocked == 0, "a loaded action that is neither on nor active is never told")
end)

test("a save failure is joined with a space before the lockdown notice", function()
  local t = setup{ defs = { hold = { holds = true, notice = true } }, enabled = { "hold" } }
  t.S.failSet = true
  t.engine.fire(SIGHT)
  check(t.activeActions.inSync() == false, "store is out of sync")
  check(t.actions.hold.lastNotice == SAVE_FAILED, "save failure sent alone")
  t.lockdown.text = LOCK_TEXT
  t.lockdown.onNotice(LOCK_TEXT)
  check(t.actions.hold.lastNotice == SAVE_FAILED .. " " .. LOCK_TEXT, "joined with a space: " .. tostring(t.actions.hold.lastNotice))
  t.S.failSet = false
  t.S.upkeeps[1].fn()
  check(t.activeActions.inSync(), "upkeep retry saved the store")
  check(t.actions.hold.lastNotice == LOCK_TEXT, "save failure cleared, lockdown notice kept")
end)

test("onBlocked calls onDistractionBlocked on active actions only", function()
  local t = setup{
    defs = { hold = { holds = true, blockable = true }, quick = { blockable = true } },
    enabled = { "quick", "hold" },
  }
  t.engine.fire(SIGHT)
  check(#t.actions.hold.blocked == 0 and #t.actions.quick.blocked == 0, "nothing blocked yet")
  t.lockdown.onBlocked(SIGHT2)
  check(#t.actions.hold.blocked == 1 and t.actions.hold.blocked[1] == SIGHT2, "active hold told")
  check(#t.actions.quick.blocked == 0, "inactive quick not told")
end)

test("firing again while an action is active calls its onDistractionBlocked instead of activate", function()
  local t = setup{ defs = { hold = { holds = true, blockable = true } }, enabled = { "hold" } }
  t.engine.fire(SIGHT)
  check(t.engine.fire(SIGHT2) == true, "second fire returns true")
  check(t.actions.hold.activations == 1, "not activated a second time")
  check(#t.actions.hold.blocked == 1 and t.actions.hold.blocked[1] == SIGHT2, "told with the new sighting")
end)

test("pause stops inactive previews and skips browser reads until wake", function()
  local t = setup{
    defs = { hold = { holds = true, stoppable = true }, prev = { previewable = true, stoppable = true } },
    enabled = { "hold", "prev" },
  }
  t.engine.fire(SIGHT)
  t.actions.prev.previewing = true
  t.engine.pause(true)
  check(t.actions.prev.stops == 1, "previewing inactive action stopped")
  check(t.actions.hold.stops == 0 and t.activeActions.isActive("hold"), "active action kept")
  check(not t.engine.poll() and t.distractions.looks == 0, "paused poll reads no browser")
  check(t.S.observes[#t.S.observes].status == "paused", "paused status forwarded")
  t.actions.prev.previewing = false
  t.engine.wake()
  check(t.lockdown.isActive() and t.lockdown.starts == 2, "wake restores lockdown")
  t.engine.stop()
  local starts = t.lockdown.starts
  t.engine.wake()
  check(not t.lockdown.isActive() and t.lockdown.starts == starts, "wake cannot restart after shutdown")
end)

test("stop calls stop on every action and never releases", function()
  local t = setup{
    defs = { hold = { holds = true, stoppable = true }, quick = { stoppable = true }, off = { stoppable = true } },
    enabled = { "quick", "hold" },
  }
  t.engine.fire(SIGHT)
  t.engine.stop()
  check(t.actions.hold.stops == 1 and t.actions.quick.stops == 1 and t.actions.off.stops == 1, "stop called on every action")
  check(t.activeActions.isActive("hold"), "hold still active after stop")
  check(eq(t.S.store[KEY].names, { "hold" }), "store still names hold")
  check(#t.completions == 0, "generic release reports no proof result")
end)

test("one-second detector stays scheduled outside Dia and stops on shutdown", function()
  local dia = { bundleID = function() return DIA end }
  local other = { bundleID = function() return "com.example.other" end }
  local t = setup()
  t.S.front = dia
  t.engine.start()
  local poll = t.engine.pollTimer
  check(poll and poll.interval == 1 and poll.running, "detector timer started")
  check(t.S.watcher and t.S.watcher.running, "app watcher started")
  poll.fn()
  check(t.distractions.looks == 1, "timer calls detector")
  t.S.watcher.fn(nil, ACTIVATED, other)
  check(poll.running, "app switches do not stop the timer")
  poll.fn()
  check(t.distractions.looks == 2, "timer still calls detector")
  t.S.watcher.fn(nil, TERMINATED, dia)
  check(poll.running, "Dia quitting does not stop the timer")
  t.engine.stop()
  poll.fn()
  check(not poll.running and t.distractions.looks == 2, "stale callback cannot call the detector")
end)

test("status() returns trigger, enabled, active and lockedDown", function()
  local t = setup{ defs = { hold = { holds = true }, quick = {} }, enabled = { "quick", "hold" } }
  local s = t.engine.status()
  check(s.trigger == "grace_trigger", "trigger name")
  check(eq(s.enabled, { "quick", "hold" }), "enabled in enabled order")
  check(#s.active == 0 and s.lockedDown == false, "nothing active before fire")
  t.engine.fire(SIGHT)
  s = t.engine.status()
  check(eq(s.active, { "hold" }), "hold active after fire")
  check(s.lockedDown == true, "locked down after fire")
end)

test("an old release from an earlier activation does not end a newer activation", function()
  local t = setup{ defs = { hold = { holds = true } }, enabled = { "hold" } }
  t.engine.fire(SIGHT)
  local first = t.actions.hold.release
  check(first() == true, "first activation released")
  check(not t.activeActions.isActive("hold"), "hold inactive")
  t.engine.fire(SIGHT)
  check(t.activeActions.isActive("hold"), "fired again, active")
  local second = t.actions.hold.release
  first({ verified = true })
  check(#t.completions == 0, "stale result ignored")
  check(t.activeActions.isActive("hold"), "old release leaves the newer activation active")
  check(t.lockdown.isActive(), "lockdown still on")
  check(t.S.store[KEY] ~= nil, "store still holds hold")
  check(second() == true, "the newer release ends it")
  check(not t.activeActions.isActive("hold") and not t.lockdown.isActive(), "ended by the newer release")
end)

-- The time trigger
local function timersEvery(t, interval)
  local found = {}
  for _, list in ipairs({ t.S.upkeeps, t.S.polls }) do
    for _, r in ipairs(list) do if r.interval == interval then found[#found + 1] = r end end
  end
  return found
end

test("clock: checkClock starts only the clock's action, marking the day first, and locks down", function()
  local t = setup{ defs = { med = { holds = true }, quick = {}, hold = { holds = true } }, enabled = { "quick", "hold" }, clock = "med" }
  check(t.engine.checkClock() == false, "not due: false")
  check(#t.clock.firedAt == 0 and #t.S.events == 0, "not due: nothing marked or started")
  check(t.S.dateFormats[1] == "*t" and t.clock.lastAsked == t.S.date, "due() is asked with os.date(\"*t\")")
  t.clock.isDue = true
  check(t.engine.checkClock() == true, "due: true")
  check(eq(t.S.events, { "clock.fired", "med.activate", "lockdown.start", "check:true" }), "order: " .. table.concat(t.S.events, ","))
  check(t.clock.firedAt[1] == t.S.date, "fired() gets the same time")
  check(t.actions.med.activations == 1 and t.actions.med.sighting == nil, "the clock's action activated without a sighting")
  check(t.actions.quick.activations == 0 and t.actions.hold.activations == 0, "the switched-on actions are not started")
  check(eq(t.activeActions.names(), { "med" }), "only med is active")
  check(t.lockdown.isActive(), "lockdown on")
  check(t.engine.checkClock() == false, "once fired, not due again")
end)

test("clock: starts every selected action", function()
  local t = setup{ defs = { med = { holds = true }, proof = { holds = true }, off = { holds = true } },
    enabled = { "off" }, clockActions = { "med", "proof" }, clock = "med" }
  t.clock.isDue = true
  check(t.engine.checkClock() == true, "due clock handled")
  check(t.actions.med.activations == 1 and t.actions.proof.activations == 1, "both selected actions started")
  check(t.actions.off.activations == 0 and t.activeActions.any(), "unselected action stayed off and lock remains")
end)

test("clock: nothing while previewing, and the day is not marked; it fires once the preview closes", function()
  local t = setup{ defs = { med = { holds = true }, prev = { previewable = true } }, enabled = { "prev" }, clock = "med" }
  t.clock.isDue = true
  t.actions.prev.previewing = true
  check(t.engine.checkClock() == false, "false while previewing")
  check(#t.clock.firedAt == 0 and t.actions.med.activations == 0, "not marked, not started")
  check(t.clock.dueCalls == 0, "due() not even asked")
  check(t.engine.fireClock() == false, "fireClock refused while previewing")
  t.actions.prev.previewing = false
  check(t.engine.checkClock() == true and t.actions.med.activations == 1 and #t.clock.firedAt == 1, "fires after the preview")
end)

test("clock: checked once at start, every 30 s, and on wake; stop stops the timer", function()
  local t = setup{ defs = { med = { holds = true } }, enabled = {}, clock = "med" }
  t.engine.start()
  check(t.clock.dueCalls == 1, "checked once at start")
  local every = timersEvery(t, 30)
  check(#every == 1 and every[1].running and t.engine.clockTimer == every[1], "one 30 s timer running")
  every[1].fn()
  check(t.clock.dueCalls == 2, "the timer checks")
  t.engine.wake()
  check(t.clock.dueCalls == 3, "wake checks")
  t.clock.isDue = true
  every[1].fn()
  check(t.actions.med.activations == 1 and t.lockdown.isActive(), "the timer starts it when due")
  t.engine.stop()
  check(every[1].running == false and t.engine.clockTimer == nil, "stop stops the timer")
  check(t.activeActions.isActive("med"), "stop releases nothing")
end)

test("clock: due at start starts it at once; due on wake starts it and locks down once", function()
  local t = setup{ defs = { med = { holds = true } }, enabled = {}, clock = "med" }
  t.clock.isDue = true
  t.engine.start()
  check(t.actions.med.activations == 1 and t.lockdown.starts == 1, "started at start")

  local w = setup{ defs = { med = { holds = true } }, enabled = {}, clock = "med" }
  w.engine.start()
  w.clock.isDue = true
  w.engine.wake()
  check(w.actions.med.activations == 1 and w.lockdown.starts == 1, "wake started it with one lockdown")
end)

test("clock: errors in a check are printed with [focus] and do not escape", function()
  local t = setup{ defs = { med = { holds = true } }, enabled = {}, clock = "med" }
  t.clock.due = function() error("broken clock", 0) end
  t.engine.start()
  t.engine.clockTimer.fn()
  t.engine.wake()
  local printed = 0
  for _, line in ipairs(t.S.printed) do if line == "[focus] broken clock" then printed = printed + 1 end end
  check(printed == 3, "printed at start, on the timer and on wake: " .. table.concat(t.S.printed, "|"))
end)

test("clock: an action already active is told (onDistractionBlocked) and nothing new starts", function()
  local t = setup{ defs = { med = { holds = true, blockable = true }, hold = { holds = true } }, enabled = { "hold" }, clock = "med" }
  t.clock.isDue = true
  t.engine.checkClock()
  t.clock.isDue = true                                   -- as if another day came while it is still active
  check(t.engine.checkClock() == true, "due again")
  check(t.actions.med.activations == 1, "not activated twice")
  check(t.actions.med.blockedCalls == 1 and t.actions.med.blocked[1] == nil, "told, with no sighting")
  check(t.actions.hold.activations == 0, "nothing else started")
end)

test("clock: the lockdown holds while it is active; releasing it does not reset the trigger", function()
  local t = setup{ defs = { med = { holds = true } }, enabled = {}, clock = "med" }
  t.clock.isDue = true
  t.engine.checkClock()
  t.distractions.sighting, t.distractions.status = SIGHT, "distraction"
  check(t.engine.poll() == false and t.distractions.looks == 0, "poll does nothing during the lockdown")
  check(t.actions.med.release() == true, "released")
  check(not t.lockdown.isActive() and t.lockdown.stops == 1, "lockdown stopped")
  check(timersEvery(t, 2)[1].running == false, "upkeep stopped")
  check(#t.completions == 0, "generic release reports no proof result")
end)

test("clock: an action that releases at once does not reset the trigger; neither does the distraction set", function()
  local t = setup{ defs = { med = {}, quick = {} }, enabled = { "quick" }, clock = "med" }
  t.clock.isDue = true
  check(t.engine.checkClock() == true and t.actions.med.activations == 1, "started")
  check(not t.activeActions.any() and t.lockdown.starts == 0, "nothing held")
  check(#t.completions == 0, "daily release reported no proof result")
  t.engine.fire(SIGHT)
  check(#t.completions == 0, "distraction release reported no proof result")
end)

test("clock: with both active, either release order holds lockdown until the last release", function()
  for _, order in ipairs({ { "med", "hold" }, { "hold", "med" } }) do
    local t = setup{ defs = { med = { holds = true }, hold = { holds = true } }, enabled = { "hold" }, clock = "med" }
    t.engine.fire(SIGHT)
    t.clock.isDue = true
    t.engine.checkClock()
    check(eq(t.activeActions.names(), { "hold", "med" }), "both active")
    t.actions[order[1]].release()
    check(#t.completions == 0 and t.lockdown.isActive(), order[1] .. " first: still locked down")
    t.actions[order[2]].release()
    check(#t.completions == 0 and not t.lockdown.isActive(), order[2] .. " last: lockdown released")
  end
end)

test("clock: after a restart resumes only selected saved actions", function()
  local store = { [KEY] = { version = 1, names = { "hold", "med" } } }
  local t = setup{ defs = { med = { holds = true, resume = true }, hold = { holds = true, resume = true } },
    enabled = { "hold" }, clock = "med", store = store }
  t.engine.start()
  check(t.actions.med.resumes == 1 and t.actions.hold.resumes == 1, "both resumed")
  t.actions.hold.resumeRelease()
  t.actions.med.resumeRelease()
  check(#t.completions == 0, "generic release reports no proof result")

  local off = setup{ defs = { med = { holds = true, resume = true } }, enabled = {},
    clockActionNames = { "med" }, store = { [KEY] = { version = 1, names = { "med" } } } }
  off.engine.start()
  check(off.actions.med.resumes == 0 and not off.activeActions.any(), "disabled schedule cannot preserve a saved activation")

  local both = setup{ defs = { med = { holds = true, resume = true } }, enabled = { "med" },
    clockActionNames = { "med" }, store = { [KEY] = { version = 1, names = { "med" } } } }
  both.engine.start()
  both.actions.med.resumeRelease()
  check(#both.completions == 0, "generic release reports no proof result")

  local only = setup{ defs = { med = { holds = true, resume = true } }, enabled = {}, clock = "med",
    store = { [KEY] = { version = 1, names = { "med" } } } }
  only.engine.start()
  check(only.actions.med.resumes == 1 and only.lockdown.isActive(), "resumed and locked down")
  only.actions.med.resumeRelease()
  check(#only.completions == 0, "generic release reports no proof result")

  local plain = setup{ defs = { med = { holds = true } }, enabled = {}, clock = "med",
    store = { [KEY] = { version = 1, names = { "med" } } } }
  plain.engine.start()
  check(not plain.activeActions.any() and #plain.completions == 0, "a clock action without resume is dropped")
end)

test("clock: fireClock starts it without marking the day; status gives the next time", function()
  local t = setup{ defs = { med = { holds = true } }, enabled = {}, clock = "med" }
  check(t.engine.status().clock == "today at 2:45 PM" and t.clock.nextCalls[1] == t.S.date, "status.clock from clock.next(os.date)")
  check(t.engine.fireClock() == true and t.actions.med.activations == 1, "started")
  check(#t.clock.firedAt == 0, "the day is not marked")
end)

test("clock: without its action the clock never starts anything and makes no timer", function()
  local t = setup{ defs = { med = { holds = true } }, enabled = {}, clock = "med", noClockAction = true }
  t.clock.isDue = true
  t.engine.start()
  check(t.engine.checkClock() == false and t.engine.fireClock() == false, "nothing to start")
  check(#t.clock.firedAt == 0 and t.actions.med.activations == 0, "not marked, not started")
  check(#timersEvery(t, 30) == 0 and t.engine.clockTimer == nil, "no clock timer")
end)

test("clock: without a clock nothing changes", function()
  local t = setup{ defs = { hold = { holds = true } }, enabled = { "hold" } }
  t.engine.start()
  check(t.engine.checkClock() == false and t.engine.fireClock() == false, "no clock: false")
  check(#timersEvery(t, 30) == 0 and t.engine.clockTimer == nil, "no clock timer")
  check(t.engine.status().clock == nil, "no clock in status")
  check(#t.S.dateFormats == 0, "os.date never asked")
  t.engine.wake()
  check(t.lockdown.starts == 0, "wake still starts nothing")
end)

for _, t in ipairs(tests) do
  local ok, err = pcall(t.fn)
  if not ok then error(t.name .. ": " .. tostring(err), 0) end
end

print("PASS trigger/tests/engine.lua")
