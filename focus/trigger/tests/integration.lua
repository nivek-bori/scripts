-- End-to-end test: main.lua, the real trigger modules and all four real actions, with fakes only at the edges
-- (the proof view, media.lua, hs.task, AppleScript, settings, taps, timers). Run from the repository root.
local LAUNCH_KEY = "focus.launchedPID.v1"
local ACTIVE_KEY, GRACE_KEY = "focus.activeActions.v1", "focus.graceUsed.v1"
local DIA, BLOB = "company.thebrowser.dia", "cloud.blob.desktop"
local CODEX = "/fake/bin/codex"
local HOME = os.getenv("HOME") or ""
local YT, IG = "https://www.youtube.com/watch?v=example", "https://www.instagram.com/reel/1"
local ELSEWHERE, WORK = "https://example.com/docs", "https://app.notion.com/p/work"
local RESUME_TEXT = "Please describe the activity again to resume verification."
local ACTIONS_LIST = "remove_distraction, lock_input_temporarily, require_progress_proof, name_the_impulse"
local CLOCKED, LAST_DAY_KEY = "lock_input_temporarily", "focus.timeTrigger.lastDay.v1"

local passed = 0
local function check(condition, message)
  if not condition then error(message or "check failed", 2) end
  passed = passed + 1
end
local function section(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if not ok then error("integration · " .. name .. ": " .. tostring(err), 0) end
end

-- Fake state (reset per section; the settings store survives only when a section asks)
local clock, front, tabURL
local readFails                                 -- Dia's tab read times out (Dia busy), as AppleScript reports it
local store, timers, appWatchers, taps, hotkeys, menus, alerts, printed = {}, {}, {}, {}, {}, {}, {}, {}
local scripts, opened, tasks, webviews, canvases, dofiles, touched, appGets = {}, {}, {}, {}, {}, {}, {}, {}
local pathWatchers, reloads, chosenFile = {}, 0, nil
local view                                    -- the proof action's injected view (fresh per load)
local today                                   -- what os.date("*t") returns; a Sunday unless a section sets it
local mediaPicker, mediaDiscarded = nil, 0

local function listed(url)
  local host = url and url:match("^%a[%w+.-]*://([^/:?#]+)")
  if not host then return false end
  for _, domain in ipairs({ "yahoo.com", "youtube.com", "instagram.com", "webtoons.com" }) do
    if host == domain or host:sub(-(#domain + 1)) == "." .. domain then return true end
  end
  return false
end

local function makeApp(bundle, pid, name)
  local app = { activations = 0 }
  function app:bundleID() return bundle end
  function app:pid() return pid end
  function app:name() return name end
  function app:activate() self.activations = self.activations + 1; return true end
  for _, verb in ipairs({ "hide", "minimize", "kill", "kill9", "unhide", "mainWindow", "allWindows", "focusedWindow" }) do
    app[verb] = function() touched[#touched + 1] = name .. ":" .. verb end
  end
  return app
end
local DIA_APP = makeApp(DIA, 12, "Dia")
local BLOB_APP = makeApp(BLOB, 77, "Blob")
local EDITOR_APP = makeApp("com.apple.TextEdit", 53, "TextEdit")
local HS_APP = makeApp("org.hammerspoon.Hammerspoon", 4242, "Hammerspoon")

local function exists(path)
  local file = io.open(path, "rb")
  if file then file:close() end
  return file ~= nil
end
local function sizeOf(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local size = file:seek("end")
  file:close()
  return size
end

-- A small JSON encoder (sorted keys), enough for the prompts and JavaScript calls the actions build.
local function encode(value)
  local kind = type(value)
  if kind == "string" then
    return '"' .. value:gsub('[%c"\\]', function(c)
      return ({ ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t" })[c] or string.format("\\u%04x", c:byte())
    end) .. '"'
  elseif kind == "number" or kind == "boolean" then return tostring(value)
  elseif kind ~= "table" then return "null" end
  if next(value) == nil or value[1] ~= nil then
    local parts = {}
    for _, item in ipairs(value) do parts[#parts + 1] = encode(item) end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = tostring(key) end
  table.sort(keys)
  local parts = {}
  for _, key in ipairs(keys) do parts[#parts + 1] = encode(key) .. ":" .. encode(value[key]) end
  return "{" .. table.concat(parts, ",") .. "}"
end
local canned = {
  yes = { verified = true, feedback = "review complete" },
  no = { verified = false, feedback = "not yet" },

}

local function chain(object)
  return setmetatable(object, { __index = function() return function(self) return self end end })
end

local function resource(list, fields)
  local r = fields or {}
  r.running = false
  function r:start() self.running = true; return self end
  function r:stop() self.running = false; return self end
  if list then list[#list + 1] = r end
  return r
end

local screen = {
  frame = function() return { x = 0, y = 0, w = 1440, h = 900 } end,
  fullFrame = function() return { x = 0, y = 0, w = 1440, h = 900 } end,
}
local failWrites = false                      -- makes every settings write raise, as a broken store would
local settings = {
  get = function(key) return store[key] end,
  set = function(key, value) if failWrites then error("settings unavailable") end; store[key] = value end,
  clear = function(key) if failWrites then error("settings unavailable") end; store[key] = nil; return true end,
}

local types = {
  keyDown = 10, keyUp = 11, flagsChanged = 12, systemDefined = 14, mouseMoved = 5, leftMouseDown = 1,
  leftMouseUp = 2, leftMouseDragged = 6, rightMouseDown = 3, rightMouseUp = 4, rightMouseDragged = 7,
  otherMouseDown = 25, otherMouseUp = 26, otherMouseDragged = 27, scrollWheel = 22,
}

local hs
hs = {
  inspect = function(value) return encode(value) end,
  alert = { show = function(text, seconds) alerts[#alerts + 1] = { text = text, seconds = seconds } end },
  reload = function() reloads = reloads + 1 end,
  settings = settings,
  pathwatcher = { new = function(path, fn) return resource(pathWatchers, { path = path, fn = fn }) end },
  hotkey = { bind = function(mods, key, fn)
    local binding = { mods = table.concat(mods, ","), key = key, fn = fn, deleted = false }
    function binding:delete() self.deleted = true end
    hotkeys[#hotkeys + 1] = binding
    return binding
  end },
  menubar = { new = function()
    local menu = { deleted = false }
    function menu:setTitle(value) self.title = value end
    function menu:setTooltip(value) self.tooltip = value end
    function menu:setMenu(items) self.items = items end
    function menu:delete() self.deleted = true end
    menus[#menus + 1] = menu
    return menu
  end },
  caffeinate = { watcher = {
    new = function(fn) return resource(nil, { fn = fn }) end,
    systemWillSleep = 1, systemDidWake = 2, screensDidSleep = 3, screensDidWake = 4,
    sessionDidResignActive = 5, sessionDidBecomeActive = 6, screensDidLock = 7, screensDidUnlock = 8,
  } },
  screen = {
    watcher = { new = function(fn) return resource(nil, { fn = fn }) end },
    mainScreen = function() return screen end,
    allScreens = function() return { screen } end,
  },
  application = {
    watcher = { activated = 1, terminated = 2, new = function(fn) return resource(appWatchers, { fn = fn }) end },
    frontmostApplication = function() return front end,
    get = function(id)
      appGets[#appGets + 1] = id
      if id == DIA then return DIA_APP end
      if id == HS_APP:pid() then return HS_APP end
      return nil
    end,
  },
  osascript = { applescript = function(script)
    if script:find("return {u, id of selectedTab}", 1, true) then
      scripts.read = (scripts.read or 0) + 1
      if readFails then return false, nil, { OSAScriptErrorNumberKey = -1712 } end
      return true, { tabURL, "tab-1" }
    elseif script:find("set foundTabs to {}", 1, true) then
      scripts.list = (scripts.list or 0) + 1
      return true, { { "w1", 0, "tab-1", tabURL }, { "w1", 0, "tab-2", ELSEWHERE } }
    elseif script:find("set closedCount to 0", 1, true) then
      scripts.close = (scripts.close or 0) + 1
      scripts.lastClose = script
      local closed = listed(tabURL) and 1 or 0
      if closed > 0 then tabURL = WORK end
      return true, closed
    elseif script:find("focus profile 2", 1, true) then
      scripts.profile = (scripts.profile or 0) + 1
      scripts.profileScript = script
      return true, true
    end
    scripts.other = (scripts.other or 0) + 1
    return true, false
  end },
  urlevent = {
    openURL = function(url) opened[#opened + 1] = url; return true end,
    openURLWithBundle = function(url, bundle) opened[#opened + 1] = bundle .. " " .. url; return true end,
  },
  eventtap = {
    event = { types = types, properties = { eventTargetUnixProcessID = 40 } },
    isSecureInputEnabled = function() return false end,
    new = function(_, fn)
      local tap = resource(taps, { fn = fn })
      function tap:isEnabled() return self.running end
      return tap
    end,
  },
  timer = {
    absoluteTime = function() return math.floor(clock * 1e9) end,
    secondsSinceEpoch = function() return 1800000000 + clock end,
    new = function(interval, fn) return resource(timers, { interval = interval, fn = fn, kind = "new" }) end,
    doEvery = function(interval, fn) return resource(timers, { interval = interval, fn = fn, kind = "every" }):start() end,
    doAfter = function(delay, fn) return resource(timers, { interval = delay, fn = fn, kind = "after" }):start() end,
  },
  fs = {
    pathToAbsolute = function(path)
      if path == "~/.local/bin/codex" or path == HOME .. "/.local/bin/codex" then return CODEX end
      return exists(path) and path or nil
    end,
    attributes = function(path, field)
      local info
      if path == CODEX then info = { mode = "file", size = 1 }
      elseif sizeOf(path) then info = { mode = "file", size = sizeOf(path) } end
      if field then return info and info[field] end
      return info
    end,
    temporaryDirectory = function() return "/tmp/" end,
  },
  json = {
    encode = function(value) return encode(value) end,
    decode = function(text)
      if text == "turn-completed" then return { type = "turn.completed" } end
      if text:sub(1, 6) == "event:" then
        return { type = "item.completed", item = { type = "agent_message", text = text:sub(7) } }
      end
      return assert(canned[text], "no canned JSON for " .. tostring(text))
    end,
  },
  task = { new = function(path, callback, stream, args)
    if type(stream) == "table" then args, stream = stream, nil end
    local t = { path = path, stream = stream, args = args, running = false }
    t.callback = function(code, stdout)
      callback(code, stream and ("event:" .. (stdout or "") .. "\nturn-completed\n") or stdout)
    end
    function t:setInput(input) self.input = input; return self end
    function t:start() self.running = true; return self end
    function t:isRunning() return self.running end
    function t:terminate() self.running = false; self.terminated = true end
    tasks[#tasks + 1] = t
    return t
  end },
  dialog = { chooseFileOrFolder = function() return chosenFile and { ["1"] = chosenFile } or nil end },
  webview = {
    usercontent = { new = function(name)
      local controller = { name = name }
      function controller:setCallback(fn) self.callback = fn; return self end
      return controller
    end },
    new = function(frame, _, controller)
      local w = chain({ frame = frame, controller = controller, visible = false, deleted = false, scripts = {} })
      function w:windowCallback(fn) self.windowFn = fn; return self end
      function w:html(html) self.page = html; self.visible = true; return self end
      function w:show() self.visible = true; return self end
      function w:hide() self.visible = false; return self end
      function w:isVisible() return self.visible and not self.deleted end
      function w:delete() self.deleted = true; self.visible = false end
      function w:evaluateJavaScript(js) self.scripts[#self.scripts + 1] = js; return self end
      function w:hswindow() return { screen = function() return screen end } end
      webviews[#webviews + 1] = w
      return w
    end,
  },
  canvas = {
    windowBehaviors = { canJoinAllSpaces = 1, fullScreenAuxiliary = 2, ignoresCycle = 4 },
    windowLevels = { overlay = 102, floating = 3 },
    new = function(frame)
      local c = { frame = frame, deleted = false, showing = false, elements = {} }
      setmetatable(c, { __index = function(_, key)              -- canvas.<id> is the element with that id
        for _, element in ipairs(c.elements) do if element.id == key then return element end end
        return function(self) return self end
      end })
      function c:appendElements(...)
        local list = select("#", ...) == 1 and (...)[1] and (...) or { ... }
        for _, element in ipairs(list) do self.elements[#self.elements + 1] = element end
        return self
      end
      function c:show() self.showing = true; return self end
      function c:isShowing() return self.showing and not self.deleted end
      function c:delete() self.deleted = true; self.showing = false end
      canvases[#canvases + 1] = c
      return c
    end,
  },
  drawing = { windowLevels = { normal = 0 }, getTextDrawingSize = function() return { w = 50, h = 32 } end },
  styledtext = {
    defaultFonts = { boldSystem = { name = "System Bold" }, system = { name = "System" } },
    validFont = function() return true end,
  },
  mouse = { absolutePosition = function() return { x = 10, y = 10 } end, getButtons = function() return {} end },
  processInfo = { processID = HS_APP:pid() },
  dockIcon = function() error("nothing may call hs.dockIcon") end,
  keycodes = { map = { a = 0, c = 8, v = 9, x = 7, z = 6, left = 123, right = 124, up = 126, down = 125 } },
}

-- One environment for every load: the real modules, except media.lua, which is faked at its interface.
local fakeMedia = {
  start = function(kind, done)
    assert(kind == "upload", "only uploads are used here")
    mediaPicker = done
    return { stop = function() end }
  end,
  remove = function(evidence)
    assert(evidence.text == "An example entry.", "unexpected evidence removed")
    mediaDiscarded = mediaDiscarded + 1
  end,
}
local env = setmetatable({
  hs = hs,
  os = setmetatable({ date = function(format, time)
    if format == "*t" and time == nil then local t = {}; for k, v in pairs(today) do t[k] = v end; return t end
    return os.date(format, time)
  end }, { __index = os }),
  print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    printed[#printed + 1] = table.concat(parts, " ")
  end,
}, { __index = _G })
function env.dofile(path)
  dofiles[#dofiles + 1] = path
  -- main.lua reads the real config.lua here. Pin the trigger and the proof-window shortcut these sections are
  -- written for, so the suite does not change with what Kevin has chosen in his config (or before the planner
  -- renames test_proof_window there).
  if path:match("/config%.lua$") then
    local config = assert(loadfile(path, "t", env))()
    config.distraction_trigger.trigger = "grace_trigger"
    -- These scenarios exercise the grace/proof pipeline; immediate gates have dedicated main/action tests.
    config.distraction_trigger.immediate_actions = {}
    config.shortcuts = config.shortcuts or {}
    config.shortcuts.test_proof_window = nil
    config.shortcuts.proof_window = { "ctrl", "alt", "cmd", "f" }
    return config
  end
  if path:match("/media%.lua$") then return fakeMedia end
  return assert(loadfile(path, "t", env))()
end

-- The proof view at its interface. Like view.lua: a render makes the window if there is none, Hide tucks it
-- away (renders do not bring it back), focus brings it back, close removes it.
local function makeView()
  local v = { binds = 0, renders = 0, focuses = 0, hides = 0, closed = false, window = false, tucked = false,
    options = {} }
  function v.bind(handler) v.dispatch = handler; v.binds = v.binds + 1 end
  function v.render(state, opts)
    v.snapshot = state; v.renders = v.renders + 1; v.options[v.renders] = opts or false
    v.closed = false; v.window = true
  end
  function v.focus() v.focuses = v.focuses + 1; v.window, v.tucked = true, false end
  function v.hide() v.hides = v.hides + 1; v.tucked = true end
  function v.close() v.closed = true; v.window, v.tucked, v.locked = false, false, false end
  function v.isShowing() return v.window and not v.tucked end
  function v.setLocked(on) v.locked = on end
  return v
end

local function reset(keepStore)
  if not keepStore then store = { [LAUNCH_KEY] = HS_APP:pid() } end   -- the same process: a reload, not a launch
  failWrites = false
  clock, front, tabURL, readFails = 0, DIA_APP, YT, false
  timers, appWatchers, taps, hotkeys, menus, alerts, printed = {}, {}, {}, {}, {}, {}, {}
  scripts, opened, tasks, webviews, canvases, dofiles, touched, appGets = {}, {}, {}, {}, {}, {}, {}, {}
  pathWatchers, reloads, chosenFile = {}, 0, nil
  mediaPicker, mediaDiscarded = nil, 0
  today = { year = 2026, month = 12, day = 20, hour = 12, min = 0, sec = 0, wday = 1 }
  hs.shutdownCallback = nil                   -- a reload starts a fresh Lua state
  env.focus, env.diaFolder = nil, nil
end

local function load(config)
  view = makeView()
  return assert(loadfile("main.lua", "t", env))({ config = config, settings = settings, activityView = view })
end

local function defaultConfig(changes)
  local config = {
    distraction_trigger = { trigger = "grace_trigger",
      actions = { remove_distraction = true, require_progress_proof = true, lock_input_temporarily = false } },
    rules = { { domain = "yahoo.com" }, { domain = "youtube.com" }, { domain = "instagram.com" }, { domain = "webtoons.com" } },
  }
  for key, value in pairs(changes or {}) do
    if key == "distraction_trigger" then
      for nested, setting in pairs(value) do
        if nested == "actions" then
          config.distraction_trigger.actions = setting
        else config.distraction_trigger[nested] = setting end
      end
    elseif key == "time_trigger" then config.time_trigger = value
    else config[key] = value end
  end
  return config
end

local function pollAt(t) clock = t; return env.focus.engine.poll() end
local function nothingSaved() return next(store) == LAUNCH_KEY and next(store, LAUNCH_KEY) == nil end
local function activeNames() return store[ACTIVE_KEY] and table.concat(store[ACTIVE_KEY].names, ",") or "" end
local function runningTaps()
  local count = 0
  for _, tap in ipairs(taps) do if tap.running then count = count + 1 end end
  return count
end
local function bringToFront(app)                -- what macOS does: every app watcher hears "activated"
  front = app
  for _, watcher in ipairs(appWatchers) do
    if watcher.running then watcher.fn(app:name(), hs.application.watcher.activated, app) end
  end
end
local function tick(interval)                   -- one firing of every running repeating timer with this interval
  local due = {}
  for _, t in ipairs(timers) do
    if t.kind ~= "after" and t.running and t.interval == interval then due[#due + 1] = t end
  end
  for _, t in ipairs(due) do if t.running then t.fn() end end
end
local function runAfters(delay)                 -- one-shot timers with this delay
  local due = {}
  for _, t in ipairs(timers) do
    if t.kind == "after" and t.running and t.interval == delay then due[#due + 1] = t end
  end
  for _, t in ipairs(due) do t.running = false; t.fn() end
end
local function event(targetPID)
  return {
    getType = function() return types.keyDown end,
    getProperty = function(_, key) return key == 40 and targetPID or nil end,
    getFlags = function() return {} end,
    getKeyCode = function() return 0 end,
    location = function() return { x = 10, y = 10 } end,
  }
end
local function lockdownTap()                    -- the newest running tap (lockdown's, in sections with one action)
  for i = #taps, 1, -1 do if taps[i].running then return taps[i] end end
end
local function dofiled(pattern)
  for _, path in ipairs(dofiles) do if path:find(pattern) then return true end end
  return false
end
local function healthy(name)                    -- nothing went wrong quietly, and Blob was never touched
  for _, line in ipairs(printed) do
    for _, bad in ipairs({ "could not load", "could not start", "attempt to", "traceback", "could not check" }) do
      check(not line:find(bad, 1, true), name .. ": unexpected output: " .. line)
    end
  end
  check(#touched == 0, name .. ": an app was hidden, minimised or killed: " .. table.concat(touched, ", "))
  for _, id in ipairs(appGets) do check(id ~= BLOB, name .. ": something looked for Blob") end
  for _, url in ipairs(opened) do check(not url:find("blob", 1, true), name .. ": opened " .. url) end
end
local function shutDown()
  if hs.shutdownCallback then hs.shutdownCallback() end
end
local function noFocusTestMenu(name)
  check(#menus == 0 and env.focus.testUIMenu == nil, name .. ": no Focus test menubar menu")
end
local function idleMenu(name)
  noFocusTestMenu(name)
  check(type(env.focus.preview) == "function" and type(env.focus.previewCountdown) == "function",
    name .. ": preview APIs stay available")
  if env.focus.proofAction then check(type(env.focus.previewSuccessNotice) == "function", name .. ": verified notice preview API") end
end
local function liveMenu(name)
  noFocusTestMenu(name)
  if env.focus.proofAction and env.focus.proofAction.isActive() then
    check(type(env.focus.showProof) == "function", name .. ": proof show API stays available")
  end
  return {}
end
local function countdownText() return env.focus.countdown and env.focus.countdown.text() end
local function countdownHidden(name)
  check(not env.focus.countdown.isShowing() and countdownText() == nil, name .. ": the countdown is hidden")
end

-- The proof window's dispatch, as the one-screen page drives it (the shared contract)
local SNAPSHOT_KEYS = { preview = true, busy = true, finishing = true, attachments = true, feedback = true,
  rejected = true, verified = true, shortcut = true }
local function plainSnapshot(name)              -- only the contract's keys, plain values, attachments with display type and original name
  local snapshot = view.snapshot
  check(type(snapshot) == "table", name .. ": a snapshot was rendered")
  for key, value in pairs(snapshot) do
    check(SNAPSHOT_KEYS[key], name .. ": unexpected snapshot key " .. tostring(key))
    check(type(value) ~= "function" and type(value) ~= "userdata", name .. ": snapshot." .. key .. " is a plain value")
  end
  check(type(snapshot.attachments) == "table", name .. ": snapshot.attachments is a list")
  for index, item in ipairs(snapshot.attachments) do
    for key in pairs(item) do
      check(key == "id" or key == "name" or key == "kind" or key == "fileType" or key == "sourceName", name .. ": attachment " .. index .. " has " .. tostring(key))
    end
    check(math.type(item.id) == "integer" and type(item.name) == "string" and not item.name:find("/", 1, true),
      name .. ": attachment " .. index .. " has an integer id and a display name, never a path")
  end
  return snapshot
end
local function attachments() return plainSnapshot("attachments").attachments end
local function freshProof(name)                 -- a live proof with nothing attached yet
  local snapshot = plainSnapshot(name)
  check(snapshot.preview == false and #snapshot.attachments == 0 and not snapshot.busy, name .. ": a fresh live proof")
end
local function attachEvidence()                 -- one upload, appended to what is there
  local beforeList = attachments()
  local before, sameType = #beforeList, 0
  for _, item in ipairs(beforeList) do if item.fileType == "txt" then sameType = sameType + 1 end end
  check(view.dispatch({ action = "capture", kind = "upload" }), "upload dispatched")
  check(view.snapshot.busy == "upload", "upload busy")
  mediaPicker({ name = "sample.txt", text = "An example entry." })
  local list = attachments()
  local expectedName = sameType == 0 and "txt" or ("txt" .. (sameType + 1))
  check(#list == before + 1 and list[#list].name == expectedName and list[#list].fileType == "txt"
    and list[#list].sourceName == "sample.txt" and list[#list].kind == "upload",
    "evidence appended with type label: " .. encode(list[#list]))
  check(not view.snapshot.busy, "not busy after the upload")
  return list[#list].id
end
local function verify()                         -- the answers and every attachment, in one Codex review
  local runs = #tasks
  check(view.dispatch({ action = "verify", answers = { activity = "art" } }), "verify dispatched")
  check(view.snapshot.busy == "verify" and #tasks == runs + 1, "one Codex review per verify")
  return tasks[#tasks]
end

---------------------------------------------------------------------------------------------------
-- Sections 1 to 6 run over one fake settings store: one install of Focus from config.lua, then restarts.
---------------------------------------------------------------------------------------------------
local focus

section("1. default config: hotkeys, menu and preview", function()
  reset()
  check(load(nil) ~= nil, "main.lua returned the handle")    -- options.config nil: the real config.lua
  focus = env.focus
  check(focus.trigger.name == "grace_trigger", "trigger from config.lua")
  check(env.diaFolder == focus, "diaFolder alias")
  check(#pathWatchers == 1 and pathWatchers[1].running, "config.lua is watched")
  check(focus.actions.remove_distraction and focus.actions.require_progress_proof, "the two switched-on actions loaded")
  check(focus.actions.lock_input_temporarily == nil, "the switched-off action is not loaded")
  check(not dofiled("action_lock_input_temporarily"), "env.dofile was never asked for the switched-off action")
  check(not dofiled("action_require_five_question_plan"), "the retired proof UI is never loaded")
  check(not dofiled("/view%.lua$"), "the injected view replaces view.lua")
  check(dofiled("action_require_progress_proof/review%.lua$"), "the real review.lua is loaded")
  check(view.binds == 1 and view.dispatch, "the proof action bound the view once")
  check(view.snapshot == nil and #taps == 0 and nothingSaved(), "nothing shown, tapped or saved at load")
  check(focus.engine.pollTimer.running, "watching runs with Dia in front")

  check(#hotkeys == 1 and hotkeys[1].key == "f" and hotkeys[1].mods == "ctrl,alt,cmd", "only ⌃⌥⌘F is bound")
  check(focus.proofAction == focus.actions.require_progress_proof, "the selected proof action")
  for _, binding in ipairs(hotkeys) do
    check(binding.key ~= "t" and binding.key ~= "p", "no t or p hotkey")
  end
  check(focus.hotkeys.proof_window == hotkeys[1] and focus.hotkeys.test_grace_countdown == nil, "focus.hotkeys")
  check(focus.hotkeys.test_proof_window == nil, "the old shortcut name is gone")
  check(focus.shortcutLabels.proof_window == "⌃⌥⌘F", "focus.shortcutLabels")
  check(focus.previewHotkey == nil and focus.testUIHotkey == nil, "the old hotkey fields are gone")
  noFocusTestMenu("section 1")
  idleMenu("section 1")
  check(focus.showProof() == false and view.focuses == 0, "focus.showProof does nothing without a live proof")
  check(focus.countdown and not focus.countdown.isShowing() and countdownText() == nil, "a countdown, not shown at load")
  check(focus.previewCountdown() == true and countdownText() == "10:00", "the Raycast API previews the full allowance")
  check(not focus.countdown.isShowing() and nothingSaved(), "a preview is not a real countdown and saves nothing")
  runAfters(8)
  check(countdownText() == nil, "the countdown preview removes itself")

  local openers = { focus.testOpen, focus.preview, hotkeys[1].fn, focus.preview }
  for index, open in ipairs(openers) do
    view.snapshot, view.closed = nil, false
    check(open(), "opener " .. index .. " opened the preview")
    local snapshot = plainSnapshot("opener " .. index)
    check(snapshot.preview == true and #snapshot.attachments == 0, "opener " .. index .. " rendered the preview")
    check(snapshot.shortcut == "⌃⌥⌘F", "opener " .. index .. ": the preview snapshot carries the shortcut")
    check(nothingSaved() and #taps == 0, "opener " .. index .. ": preview leaked into settings or tapped")
    check(view.dispatch({ action = "closePreview" }) and view.closed, "opener " .. index .. ": preview closes")
  end

  -- ⌃⌥⌘F toggles the preview: open, then closed
  view.snapshot, view.closed = nil, false
  check(hotkeys[1].fn() == "opened" and view.snapshot.preview == true, "⌃⌥⌘F opens the preview")
  check(focus.engine.status().lockedDown == false and nothingSaved(), "the preview starts nothing")
  check(focus.toggleProof() == "closed" and view.closed and not focus.actions.require_progress_proof.isPreviewing(),
    "⌃⌥⌘F again closes it")
  check(view.dispatch({ action = "review", answers = { activity = "art" } }) == false, "no session: nothing is dispatched")

  check(focus.preview(), "preview open again")
  check(view.dispatch({ action = "review", answers = { activity = "art" } }) == false, "review no longer exists")
  check(view.dispatch({ action = "back" }) == false, "back no longer exists")
  local reads = scripts.read or 0
  for t = 1, 400 do check(not pollAt(t), "poll fired during the preview") end
  check((scripts.read or 0) == reads, "poll did not read Dia during the preview")
  check(focus.fire(YT) == false, "focus.fire starts nothing during the preview")
  check(nothingSaved() and #taps == 0 and not focus.engine.status().lockedDown, "nothing started during the preview")
  check(view.snapshot.preview, "the preview is still what is shown")
  check(view.dispatch({ action = "closePreview" }) and view.closed, "preview closed")

  clock = 0
  check(not focus.engine.poll(), "first poll after the preview does not fire")
  check((scripts.read or 0) == reads + 1, "closing the preview restores matching (Dia is read again)")
  healthy("section 1")
end)

section("2. grace: 10 minutes in total across listed sites", function()
  store[GRACE_KEY] = nil
  -- the poll in section 1 began counting at t = 0 on YouTube
  for t = 1, 99 do
    check(not pollAt(t), "fired early on YouTube at " .. t)                               -- 99 s used
    if t == 60 then
      check(focus.countdown.isShowing() and countdownText() == "9:00", "after 60 s the countdown shows 9:00: "
        .. tostring(countdownText()))
    end
  end
  check(countdownText() == "8:21", "8:21 left after 99 s: " .. tostring(countdownText()))
  tabURL = ELSEWHERE
  check(not pollAt(100), "fired on an unlisted tab")
  countdownHidden("leaving the listed site")
  for t = 101, 199 do check(not pollAt(t), "fired on an unlisted tab") end               -- away
  bringToFront(BLOB_APP)
  check(focus.engine.pollTimer.running, "the rule detector still ticks outside Dia")
  for t = 200, 249 do check(not pollAt(t), "fired with Blob in front") end               -- away
  bringToFront(DIA_APP)
  check(focus.engine.pollTimer.running, "watching resumes with Dia in front")
  tabURL = IG
  check(not pollAt(250), "fired on coming back")
  check(focus.countdown.isShowing() and countdownText() == "8:21", "coming back shows the same time left: "
    .. tostring(countdownText()))
  for t = 251, 750 do check(not pollAt(t), "fired before 600 s of use, at t = " .. t) end -- 99 + 500 = 599 s used
  check(countdownText() == "0:01", "one second left: " .. tostring(countdownText()))
  local saved = store[GRACE_KEY]
  check(type(saved) == "number" and saved > 0 and saved <= 599e9, "use so far is saved: " .. tostring(saved))
  check(activeNames() == "" and #taps == 0, "nothing active before firing")
  check(pollAt(751), "fires at 600 s of use, summed across YouTube and Instagram, away time excluded")
  check(store[GRACE_KEY] == 600e9, "the full allowance is saved at firing: " .. tostring(store[GRACE_KEY]))
  countdownHidden("once the trigger fires")
  healthy("section 2")
end)

section("3. firing: remove the distraction, start the proof, lock down", function()
  check(scripts.list >= 1 and scripts.close >= 1, "the close-tabs scripts ran")
  check(scripts.lastClose:find("tab-1", 1, true) and scripts.lastClose:find("instagram", 1, true), "the listed tab was targeted")
  check(not scripts.lastClose:find("example.com", 1, true), "the unlisted tab was left open")
  check(scripts.profile == 1 and scripts.profileScript:find(DIA, 1, true), "Dia was switched to its 2nd profile")
  check(#opened == 1 and opened[1]:match("^notion://app%.notion%.com/"), "the work page was opened: " .. tostring(opened[1]))
  freshProof("section 3")
  check(view.snapshot.feedback == nil, "no notice on a fresh start")
  check(view.snapshot.shortcut == "⌃⌥⌘F", "the live snapshot carries the shortcut")
  check(store[ACTIVE_KEY].version == 1 and activeNames() == "require_progress_proof",
    "only require_progress_proof is saved as active: " .. activeNames())
  local status = focus.engine.status()
  check(status.lockedDown and table.concat(status.active, ",") == "require_progress_proof", "locked down")
  check(#taps == 1 and taps[1].running, "the lockdown tap runs")
  check(not view.dispatch({ action = "closePreview" }) and not view.closed, "a live proof cannot be closed as a preview")
  check(not pollAt(452), "polling during the lockdown fires nothing")
  countdownHidden("during the lockdown")

  liveMenu("section 3")
  local focuses = view.focuses
  check(focus.showProof() == true and view.focuses == focuses + 1, "Show Focus proof focuses the proof window")
  check(focus.showProof() == true and view.focuses == focuses + 2, "focus.showProof focuses the proof window")
  check(view.locked == true, "the proof starts locked")
  check(view.dispatch({ action = "hide" }) == false and focus.toggleProof() == false and view.hides == 0
    and view.isShowing(), "Hide and the shortcut do nothing before step 1")
  check(view.dispatch({ action = "planned" }) and view.locked == false, "completing step 1 unlocks it")
  check(view.dispatch({ action = "hide" }) and view.hides == 1 and not view.isShowing(), "Hide reaches the view")
  check(activeNames() == "require_progress_proof" and focus.engine.status().lockedDown, "hiding keeps the block")
  check(hotkeys[1].fn() == "shown" and view.focuses == focuses + 3 and view.isShowing(), "⌃⌥⌘F brings the hidden proof back")
  check(focus.toggleProof() == "hidden" and view.hides == 2 and not view.isShowing(), "⌃⌥⌘F again hides it")
  check(activeNames() == "require_progress_proof" and focus.engine.status().lockedDown, "hiding with ⌃⌥⌘F keeps the block")
  check(focus.toggleProof() == "shown" and view.focuses == focuses + 4, "and once more shows it")
  check(focus.preview() == false and view.focuses == focuses + 5, "a preview while live brings the proof forward instead")
  healthy("section 3")
end)

section("4. lockdown: listed tabs are removed and blocked; Blob and other apps are left alone", function()
  local tap = taps[1]
  local closes, focuses, profiles = scripts.close, view.focuses, scripts.profile or 0
  clock = 460
  tabURL = YT
  bringToFront(DIA_APP)
  check(scripts.close == closes + 1 and tabURL == WORK, "the listed tab was removed on sight")
  check((scripts.profile or 0) == profiles + 1 and scripts.profileScript:find(DIA, 1, true),
    "closing it also switched Dia to its 2nd profile")
  check(view.focuses == focuses + 1, "the proof window was brought forward")
  check(tap.fn(event(DIA_APP:pid())) == true, "input to Dia is blocked")

  local reads = scripts.read
  clock = 461
  bringToFront(BLOB_APP)
  check(scripts.read == reads, "Blob is never looked at")
  check(tap.fn(event(BLOB_APP:pid())) == false, "input to Blob passes")
  tick(1)                                                    -- lockdown's 1 s check
  check(scripts.read == reads and #touched == 0, "nothing in Blob is read, hidden or minimised")

  front = EDITOR_APP
  check(tap.fn(event(EDITOR_APP:pid())) == false, "input to an unrelated editor passes")

  local power = hs.caffeinate.watcher
  focus.powerWatcher.fn(power.systemWillSleep)
  focus.screenWatcher.fn()
  focus.powerWatcher.fn(power.systemDidWake)
  check(tap.running and activeNames() == "require_progress_proof", "sleep and wake keep the block")
  check(focus.engine.status().lockedDown and not view.closed, "the proof is still shown after waking")
  front = DIA_APP
  tabURL = YT
  clock = 470
  check(tap.fn(event(DIA_APP:pid())) == true, "Dia is still blocked after waking")
  check(not pollAt(471), "polling during the lockdown fires nothing")

  -- Dia busy: its tab cannot be read. Input to Dia stays blocked, one alert, and the proof window stays where it is
  -- (this is what made it jump in front every second).
  local focusesBefore, alertsBefore, readsBefore = view.focuses, #alerts, scripts.read
  readFails = true
  bringToFront(EDITOR_APP)
  bringToFront(DIA_APP)
  for t = 472, 476 do clock = t; tick(1) end
  check(scripts.read >= readsBefore + 6, "the unreadable tab was checked on activation and every second")
  check(view.focuses == focusesBefore, "an unreadable tab never brings the proof window forward")
  check(tap.fn(event(DIA_APP:pid())) == true, "input to Dia is blocked while its tab cannot be read")
  check(#alerts == alertsBefore + 1 and alerts[#alerts].text == "Focus · Couldn’t check the active tab in Dia.",
    "one alert for the unreadable tab")
  readFails = false
  local profilesNow = scripts.profile or 0
  tabURL = ELSEWHERE
  clock = 480
  bringToFront(DIA_APP)
  check((scripts.profile or 0) == profilesNow, "an unlisted tab is neither closed nor switched")
  countdownHidden("throughout the lockdown")
  healthy("section 4")
end)

section("5. proof to release: several uploads, a removed one, a stale upload and a rejected verification", function()
  local tap = taps[1]
  local first = attachEvidence()
  local second = attachEvidence()
  check(first ~= second and #attachments() == 2, "two uploads, two attachments with their own ids")
  check(view.dispatch({ action = "remove", id = first }) and mediaDiscarded == 1, "remove by id discards that evidence")
  check(#attachments() == 1 and attachments()[1].id == second, "only the other attachment is left")
  check(view.dispatch({ action = "remove", id = first }) == false or #attachments() == 1, "removing it again changes nothing")

  check(view.dispatch({ action = "capture", kind = "upload" }) and view.snapshot.busy == "upload", "a third upload starts")
  check(focus.toggleProof() == false and view.isShowing(), "⌃⌥⌘F does nothing while the file picker is open")
  check(view.dispatch({ action = "cancelCapture" }) and not view.snapshot.busy, "it is cancelled")
  mediaPicker({ name = "late.txt", text = "An example entry." })
  check(#attachments() == 1 and mediaDiscarded == 2, "a stale upload is discarded, not attached")

  check(view.dispatch({ action = "review", answers = { activity = "art" } }) == false, "review no longer exists")
  check(view.dispatch({ action = "back" }) == false, "back no longer exists")
  local third = attachEvidence()
  check(third ~= first and third ~= second, "ids are never reused")

  local task = verify()
  check(task.input and task.input:find("An example entry.", 1, true), "the evidence reached Codex")
  check(task.input:find("art", 1, true), "the answers reached Codex in the same review")
  task.running = false
  task.callback(0, "no")
  check(not view.snapshot.busy and view.snapshot.rejected == true and view.snapshot.feedback == "not yet",
    "a rejection shows Codex's feedback as rejected")
  check(#attachments() == 2, "a rejection keeps the attachments")
  check(tap.running and activeNames() == "require_progress_proof", "a rejected verification released nothing")

  task = verify()
  task.stream(task, "event:yes\n", "")
  check(activeNames() == "require_progress_proof", "a verdict without completed turn keeps proof pending")
  task.stream(task, "turn-completed\n", "")
  check(task.running, "completed review releases proof before Codex process shutdown")
  check(view.closed, "the view closed")
  check(store[ACTIVE_KEY] == nil, "the active store is cleared")
  check(runningTaps() == 0 and not focus.engine.status().lockedDown, "the tap stopped and the lockdown ended")
  check(mediaDiscarded == 4 and #tasks == 2, "every attachment discarded, two Codex runs in total")
  check(store[GRACE_KEY] == 0, "the allowance starts over from zero")
  idleMenu("after the release")
  for _, t in ipairs(tasks) do
    local schema
    for i, arg in ipairs(t.args) do if arg == "--output-schema" then schema = t.args[i + 1] end end
    check(schema and exists(schema), "the proof's schema path exists on disk: " .. tostring(schema))
  end

  -- a later poll starts a fresh allowance
  front, tabURL = DIA_APP, YT
  check(not pollAt(1000), "the first look after the release does not fire")
  check(focus.countdown.isShowing() and countdownText() == "10:00", "after the release the countdown shows 10:00: "
    .. tostring(countdownText()))
  for t = 1001, 1599 do check(not pollAt(t), "fired before a fresh 600 s at t = " .. t) end
  check(pollAt(1600), "fires again after a fresh 600 s")
  countdownHidden("after the second firing")
  check(activeNames() == "require_progress_proof", "the proof is active again")
  freshProof("the second firing")
  liveMenu("the second firing")
  healthy("section 5")
end)

section("6. restart: a saved proof action is retired when no trigger selects it", function()
  shutDown()
  check(not pathWatchers[1].running, "shutdown stopped the config watcher")
  check(activeNames() == "require_progress_proof", "shutdown left the proof saved")

  reset(true)
  load(nil)
  focus = env.focus
  freshProof("after the restart")
  check(view.snapshot.feedback == RESUME_TEXT, "resumed with the resume message")
  check(focus.engine.status().lockedDown and runningTaps() == 1, "the lockdown is on after the restart")
  liveMenu("after the restart")
  shutDown()

  reset(true)
  front = EDITOR_APP
  load(nil)
  focus = env.focus
  freshProof("a restart behind another app")
  for i = 1, view.renders do check(view.options[i] == false, "renders carry no options") end
  check(view.locked == true and view.isShowing(), "the restart locks the proof again")
  check(hotkeys[1].fn() == false and view.isShowing(), "⌃⌥⌘F does nothing before step 1")
  check(view.dispatch({ action = "planned" }) and view.locked == false, "completing step 1 unlocks it")
  check(focus.toggleProof() == "hidden" and not view.isShowing(), "⌃⌥⌘F hides it")
  local closes = scripts.close or 0
  clock = 900
  tabURL = YT
  bringToFront(DIA_APP)
  check((scripts.close or 0) == closes + 1 and tabURL == WORK, "a listed tab during the lockdown is removed")
  check(view.focuses == 1 and view.isShowing(), "and it brings the proof forward")
  healthy("a restart behind another app")
  shutDown()

  reset(true)
  load(defaultConfig({ distraction_trigger = { actions = { remove_distraction = true, require_progress_proof = false } } }))
  focus = env.focus
  check(focus.actions.require_progress_proof ~= nil, "the switched-off proof is loaded to retire its saved state")
  check(view.snapshot == nil and activeNames() == "", "the unselected proof is not resumed and is removed from saved state")
  check(not focus.engine.status().lockedDown and runningTaps() == 0, "the lockdown is off after retiring the proof")
  check(table.concat(focus.engine.status().enabled, ",") == "remove_distraction", "only remove_distraction is switched on")

  local renders, closes = view.renders, scripts.close or 0
  tabURL = YT                                                -- (the lockdown removed the tab at the restart)
  check(focus.fire(YT), "a new firing")
  check((scripts.close or 0) > closes and #opened == 1, "remove_distraction ran")
  check(view.renders == renders and view.snapshot == nil, "the switched-off proof was not activated")
  check(activeNames() == "", "the switched-off proof stays removed from the active list")
  healthy("section 6")
  shutDown()
end)

---------------------------------------------------------------------------------------------------
-- Sections 7 to 11 each start from empty settings.
---------------------------------------------------------------------------------------------------
section("6b. valid proof on a resumed block resets grace", function()
  reset()
  store[GRACE_KEY] = 600e9
  store[ACTIVE_KEY] = { version = 1, names = { "require_progress_proof" } }
  load(defaultConfig())
  focus = env.focus
  check(activeNames() == "require_progress_proof" and focus.engine.status().lockedDown, "pending proof resumed")
  check(store[GRACE_KEY] == 600e9, "resuming leaves the allowance exhausted")
  check(focus.showProof(), "the resumed proof can be shown")
  attachEvidence()
  local task = verify()
  task.running = false
  task.callback(0, "yes")
  check(activeNames() == "" and not focus.engine.status().lockedDown, "accepted proof releases the resumed block")
  check(store[GRACE_KEY] == 0, "verified resumed proof refills grace")
  shutDown()
end)

section("7. immediate trigger: the first poll of a listed tab fires", function()
  reset()
  load(defaultConfig({ distraction_trigger = { trigger = "immediate_trigger" } }))
  focus = env.focus
  check(focus.trigger.name == "immediate_trigger", "immediate trigger")
  check(focus.countdown == nil and focus.previewCountdown() == false, "no countdown with the immediate trigger")
  tabURL = ELSEWHERE
  check(not pollAt(0), "an unlisted tab does not fire")
  tabURL = YT
  check(pollAt(1), "the first poll of a listed tab fires")
  check(activeNames() == "require_progress_proof", "the proof started")
  freshProof("section 7")
  check(store[GRACE_KEY] == nil, "the immediate trigger keeps no allowance")
  healthy("section 7")
  shutDown()
end)

section("8. only remove_distraction: no lockdown", function()
  reset()
  load(defaultConfig({ distraction_trigger = { trigger = "immediate_trigger", actions = { remove_distraction = true } } }))
  focus = env.focus
  check(focus.actions.remove_distraction and not focus.actions.require_progress_proof, "only remove_distraction loaded")
  check(#hotkeys == 0 and #menus == 0 and focus.preview() == false, "no proof test controls")
  check(pollAt(0), "fires")
  check(scripts.close == 1 and tabURL == WORK and #opened == 1, "the tab closed and the work page opened")
  check(store[ACTIVE_KEY] == nil and not focus.engine.status().lockedDown, "nothing stays active, no lockdown")
  check(#taps == 0, "no tap")
  tabURL = YT
  check(pollAt(1), "fires again at once: the trigger was reset")
  healthy("section 8")
  shutDown()
end)

section("8b. a release that is saved late, then a new firing while the proof window is still open", function()
  reset()
  store[GRACE_KEY] = 600e9
  load(defaultConfig())
  focus = env.focus
  check(pollAt(0) and activeNames() == "require_progress_proof", "an active proof")
  attachEvidence()
  local task = verify()
  failWrites = true
  task.running = false
  task.callback(0, "yes")
  check(view.snapshot.feedback:find("Retry verification", 1, true) and not view.closed, "the proof asks to retry")
  check(focus.engine.status().lockedDown and #focus.engine.status().active == 1, "still locked down")
  check(store[GRACE_KEY] == 600e9, "the allowance stays exhausted until the release is saved")
  failWrites = false
  clock = 2
  tick(2)                                                    -- the engine's upkeep saves the release by itself
  check(store[ACTIVE_KEY] == nil and not focus.engine.status().lockedDown, "the late save ended the block")
  check(not view.closed, "the proof window is still open")
  check(store[GRACE_KEY] == 0, "the saved verified release resets grace")
  idleMenu("after the late save")

  tabURL = YT
  check(not pollAt(3), "the new sighting gets a fresh allowance")
  check(focus.fire(YT), "a manual firing starts the next block")
  check(activeNames() == "require_progress_proof" and focus.engine.status().lockedDown, "a new block")
  check(#attachments() == 1 and attachments()[1].name == "txt" and attachments()[1].sourceName == "sample.txt",
    "the open session took over the new activation with its display type")
  liveMenu("section 8b")
  task = verify()
  task.running = false
  task.callback(0, "yes")
  check(view.closed and store[ACTIVE_KEY] == nil, "the new block is released by the open session")
  check(not focus.engine.status().lockedDown and runningTaps() == 0, "no lockdown left behind")
  healthy("section 8b")
  shutDown()
end)

section("9a. lock_input_temporarily alone: holds for 90 seconds", function()
  reset()
  load(defaultConfig({ distraction_trigger = { trigger = "immediate_trigger", actions = { lock_input_temporarily = true } } }))
  focus = env.focus
  check(focus.actions.lock_input_temporarily and not focus.actions.require_progress_proof, "only the lock loaded")
  clock = 100
  check(pollAt(100), "fires")
  check(#canvases == 2 and canvases[1]:isShowing() and canvases[2]:isShowing(), "the lock and its countdown are drawn")
  check(canvases[2].countdown.text == "1:30 left", "the countdown starts at 1:30: " .. tostring(canvases[2].countdown.text))
  check(activeNames() == "lock_input_temporarily" and focus.engine.status().lockedDown, "active and locked down")
  check(runningTaps() == 2, "the lock's own tap and the lockdown's tap run")
  check(tabURL == WORK and scripts.close == 1, "lockdown removed the listed tab while the lock is active")
  for _, t in ipairs({ 101, 130, 160, 189.9 }) do
    clock = t
    tick(0.2)
    check(activeNames() == "lock_input_temporarily" and focus.engine.status().lockedDown, "still held at " .. t .. " s")
  end
  check(canvases[2].countdown.text == "0:01 left", "the countdown reached 0:01: " .. tostring(canvases[2].countdown.text))
  clock = 190
  tick(0.2)
  check(store[ACTIVE_KEY] == nil and not focus.engine.status().lockedDown, "released when 90 s have passed")
  check(runningTaps() == 0 and canvases[1].deleted and canvases[2].deleted, "taps stopped and the lock removed")
  healthy("section 9a")
  shutDown()
end)

section("10. bad configs raise their exact message and alert", function()
  local cases = {
    { defaultConfig({ distraction_trigger = { trigger = false } }), "Focus config: distraction_trigger.trigger must be one of: immediate_trigger or grace_trigger." },
    { defaultConfig({ distraction_trigger = { trigger = "slow_trigger" } }), "Focus config: distraction_trigger.trigger must be one of: immediate_trigger or grace_trigger." },
    { defaultConfig({ distraction_trigger = { actions = { remove_distraction = false, require_progress_proof = false } } }),
      "Focus config: turn on at least one action across distraction_trigger.actions and time_trigger.actions: " .. ACTIONS_LIST .. "." },
    { defaultConfig({ distraction_trigger = { actions = { remove_distraction = true, nap = true } } }), 'Focus config: unknown action "nap" in distraction_trigger.actions.' },
    { defaultConfig({ distraction_trigger = { actions = { require_progress_proof = true, require_five_question_plan = true } } }),
      'Focus config: unknown action "require_five_question_plan" in distraction_trigger.actions.' },
    { defaultConfig({ shortcuts = { test_proof_window = { "ctrl", "alt", "cmd", "p" } } }),
      'Focus config: unknown shortcut "test_proof_window".' },
  }
  cases[1][1].distraction_trigger.trigger = nil
  for index, case in ipairs(cases) do
    reset()
    local ok, err = pcall(load, case[1])
    check(not ok and err == case[2], "case " .. index .. " raised: " .. tostring(err))
    check(#alerts == 1 and alerts[1].text == case[2] and alerts[1].seconds == 8, "case " .. index .. " alerted")
    check(#taps == 0 and #hotkeys == 0 and nothingSaved(), "case " .. index .. " started nothing")
  end
end)

section("11. shutdown stops everything and keeps the active action saved", function()
  reset()
  load(defaultConfig())
  focus = env.focus
  check(focus.fire(YT) and activeNames() == "require_progress_proof" and runningTaps() == 1, "an active proof")
  shutDown()
  check(runningTaps() == 0, "the tap stopped")
  check(#hotkeys == 1 and hotkeys[1].deleted and #menus == 0, "hotkey deleted; no test menu exists")
  check(view.closed, "the proof window closed")
  check(activeNames() == "require_progress_proof", "the active action stays saved")
  check(not focus.engine.pollTimer.running, "watching stopped")
  check(countdownText() == nil, "no countdown left after shutdown")
  for _, t in ipairs(timers) do
    if t.kind == "every" then check(not t.running, "a repeating timer still runs after shutdown") end
  end
  healthy("section 11")
end)

section("12. the time trigger: a weekday at 2:45 PM starts its action, which leaves the grace allowance alone", function()
  local CLOCK = { on = true, at = "14:45", days = "weekdays", actions = { [CLOCKED] = true } }
  local function at(day, hour, min)        -- December 2026: Monday the 14th to Monday the 21st
    return { year = 2026, month = 12, day = day, hour = hour, min = min, sec = 0, wday = (day - 13) % 7 + 1 }
  end
  local function clockConfig() return defaultConfig({ time_trigger = CLOCK }) end
  local function locks()                   -- lock panels drawn since the load; the grace countdown draws canvases too
    local count = 0
    for _, canvas in ipairs(canvases) do
      if type(canvas.title) == "table" and canvas.title.text == "Other things to do" then count = count + 1 end
    end
    return count
  end
  local function lockEnds()                -- the lock releases itself after 90 seconds
    clock = clock + 90
    tick(0.2)
  end

  reset()
  today = at(15, 14, 44)                                           -- Tuesday, a minute early
  load(clockConfig())
  focus = env.focus
  check(focus.actions[CLOCKED] ~= nil, "the clock's action is loaded")
  check(table.concat(focus.engine.status().enabled, ",") == "remove_distraction,require_progress_proof",
    "the clock's action is not switched on for the distraction trigger")
  check(locks() == 0 and store[ACTIVE_KEY] == nil and store[LAST_DAY_KEY] == nil, "14:44: nothing at load")
  tick(30)
  check(locks() == 0, "14:44: nothing on the 30 s check")

  -- some of the grace allowance is used before 2:45
  tabURL = YT
  for t = 0, 60 do check(not pollAt(t), "grace fired early") end
  local left = focus.trigger.remaining()
  check(left == 540e9, "60 s of the allowance used: " .. tostring(left))

  today = at(15, 14, 45)
  tick(30)
  check(locks() == 1 and activeNames() == CLOCKED, "14:45: the lock started, and only it")
  check(store[LAST_DAY_KEY] == "2026-12-15", "the day is saved: " .. tostring(store[LAST_DAY_KEY]))
  check(focus.engine.status().lockedDown and runningTaps() == 2, "the lockdown is on")
  check(view.snapshot == nil, "the proof did not start")
  noFocusTestMenu("clock action due")

  -- the lockdown removes a listed Dia tab and leaves Blob alone
  local closes = scripts.close or 0
  clock = 70
  tabURL = YT
  bringToFront(DIA_APP)
  check((scripts.close or 0) == closes + 1 and tabURL == WORK, "the listed tab was removed on sight")
  local reads = scripts.read or 0
  bringToFront(BLOB_APP)
  check((scripts.read or 0) == reads, "Blob is never looked at")
  bringToFront(DIA_APP)

  today = at(15, 14, 46)
  tick(30)
  check(locks() == 1, "14:46: nothing new starts")

  lockEnds()
  check(store[ACTIVE_KEY] == nil and not focus.engine.status().lockedDown and runningTaps() == 0, "the lockdown ended")
  check(focus.trigger.remaining() == left, "the grace allowance is where it was: " .. tostring(focus.trigger.remaining()))
  noFocusTestMenu("clock action idle")
  tick(30)
  check(locks() == 1, "not again that day")

  today = at(16, 14, 45)                                           -- Wednesday
  tick(30)
  check(locks() == 2 and activeNames() == CLOCKED, "Wednesday at 14:45 it starts again")
  check(store[LAST_DAY_KEY] == "2026-12-16", "Wednesday saved")
  lockEnds()
  check(store[ACTIVE_KEY] == nil, "released")
  healthy("section 12, Tuesday and Wednesday")
  shutDown()

  -- Thursday passes with the Mac off. Friday morning: Thursday's is not started.
  reset(true)
  today = at(18, 9, 0)
  load(clockConfig())
  focus = env.focus
  check(locks() == 0 and store[ACTIVE_KEY] == nil, "the next morning nothing starts")
  check(store[LAST_DAY_KEY] == "2026-12-16", "the missed day is not marked")
  check(focus.engine.status().clock == "today at 2:45 PM", "status: today at 2:45 PM")
  shutDown()

  -- Friday 16:10: Hammerspoon starts on a weekday that has not fired, and it starts at once.
  reset(true)
  today = at(18, 16, 10)
  load(clockConfig())
  focus = env.focus
  check(locks() == 1 and activeNames() == CLOCKED, "16:10: started at once")
  check(store[LAST_DAY_KEY] == "2026-12-18", "Friday saved")
  check(focus.engine.status().lockedDown, "locked down")
  check(focus.engine.status().clock == "done for today, next Monday at 2:45 PM", "status after firing")
  shutDown()

  -- Restarted while it is still active: it resumes and still does not refill the allowance.
  reset(true)
  today = at(18, 17, 0)
  load(clockConfig())
  focus = env.focus
  check(locks() == 1 and focus.engine.status().lockedDown, "resumed after a restart")
  local graceBefore = store[GRACE_KEY]
  lockEnds()
  check(store[ACTIVE_KEY] == nil and not focus.engine.status().lockedDown, "released after the restart")
  check(store[GRACE_KEY] == graceBefore and focus.trigger.remaining() == left, "the allowance still untouched")
  healthy("section 12, restarts")
  shutDown()
end)

print(string.format("PASS trigger/tests/integration.lua (%d checks): default config, preview, grace, firing, lockdown, "
  .. "Blob left alone, proof to release, restart, immediate trigger, remove only, late release, input lock, bad configs, shutdown, time trigger", passed))
