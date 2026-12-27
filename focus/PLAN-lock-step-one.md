# Lock the proof window until step 1 is complete

Kevin's request: "dont allow me to exit or defocus the require proof step one if it is not completed".

## Rules for the implementer

- **Work only in** `/tmp/focus-9a94b063/lock/focus` and `/tmp/focus-9a94b063/lock/live`. Never edit `/Users/kevinboriboonsomsin/Github/scripts/focus`.
- **Never** run osascript against Hammerspoon, open Hammerspoon, or run any `live_*.sh` / `live_lock.sh`.
- **NEVER write code comments**: not in Lua, HTML, Swift, shell or tests. Existing comments that become false are removed or minimally corrected; every such edit is listed here.
- **Edit format**: `Find` occurs exactly once in the file and is replaced whole by `Replace`. `From` / `Until` replaces everything from the start of the `From` text up to, not including, the `Until` text. An empty `Replace` deletes the lines. Apply edits to one file in order.
- Do not touch `config.lua`, `app_switcher.lua`, `trigger/input_guard.lua`, `trigger/lockdown.lua`, `action_lifecycle.lua`, or the impulse tests.

## Behaviour

- **Locked** = live session and `session.planned ~= true`.
  - `planned` is set by the page's new `{action: "planned"}` message, posted when Continue passes validation.
  - It is never cleared within a session → Back does not lock again. It is not saved → a reload locks again.
  - A later activation that reuses the open session (`rebindRelease`) keeps `planned`.
- **While locked**
  - `hide` and `toggleWindow` return `false` and touch nothing.
  - Clicks, scrolls and keys outside the panel are swallowed. Cmd is allowed only with A C V X Z, the arrows and Delete. Ctrl, Escape and F-keys are swallowed.
  - Losing focus → the window is presented again at once (app watcher) or within 0.2 s (tick).
- **Preview** never locks: the page does not post `planned`, and view and action both refuse it.

## Decisions

| # | Question | Decision | Why |
|---|---|---|---|
| 0 | Sharing | New `trigger/focus_lock.lua` owns predicate, tap, 0.2 s timer and app watcher. Impulse and proof each create one per session. | One predicate. Impulse keeps its own open-timeout, retry and refusal logic, and its tests stay byte-identical. |
| 1 | Impulse pending | The proof lock is *suspended*: predicate passes everything, tick stops its tap, nothing presents. Timer and watcher stay alive. | The impulse has the only active tap. Within 0.2 s of the answer the proof tick starts a new tap and presents. |
| 2 | remove_distraction, lockdown | Proof wins focus; Dia and Notion open behind it. Lockdown's tap stays independent. | The repo posts no synthetic keys outside live tests; Dia is driven by Apple events and Notion by URL, which a tap never sees. Lockdown blocks only input to the listed browser. |
| 3 | App switcher | Unchanged. | `leave()` runs only from `view.hide()`, refused while locked. A foreground `hold` sets no hand-back. The 0.8 s reassert stays, but skips while suspended. |
| 4 | Sleep, lock, screens, teardown | Suspended while the engine is paused (sleep, display sleep, screen lock, inactive session). `view.setLocked(false)` is the only teardown; `view.close()` calls it. | `lifecycle.pause()` does not stop active actions, so without this a tap would run on the lock screen. |
| 5 | Level | Normal throughout; nothing to restore. | Floating would tie with the impulse and could cover it. Existing tests forbid any other level. |
| 6 | Tests | Listed in "Test edits". | |

### Coexistence details

- **Batch order** is `remove_distraction`, then proof → the lock starts after the AppleScript finishes.
  - Notion activating later → at most a brief flash, then the proof returns.
- **Proof opened while suspended** → opened in the background, so it does not flash over the question. This replaces `opts.background` and `session.background`.
- **Impulse answered** → it may activate its origin app; the proof's watcher or tick takes focus back.
- **`lock_input_temporarily`** (off in config) → its overlay blocks everything; either tap swallowing an event is enough. No special case.

### Never block with nothing usable on screen

- **Usable** = first render succeeded, page not failed, page answered within 2 s, window not stepping aside, not suspended. The predicate passes everything otherwise.
- **`quiet`** counts ticks since the page last answered.
  - 5 → send one `evaluateJavaScript("true")` probe; 10 → stop blocking; 25 (5 s) → discard and reopen.
  - It covers never-ready, failed, crashed and OS-closed windows.
  - Ticks, not clock time: a blocked main thread (AppleScript) must not look like a dead page.
- **Reopening loses the typed draft**; it lives in the page. Only a dead page reopens.
- **Display removed or resized** → a panel not fully inside a screen is recentred through `view.focus()`.
- **Tap cannot start** → `startTap()` returns its message, which the proof ignores (no alert). Retry about every 2 s; presenting continues every tick.

## New file: `trigger/focus_lock.lua`

- `options.commands` adds Cmd keys. `options.keepDrags` lets a drag that began inside finish outside: without it, selecting text past the panel's edge loses the mouse-up and the selection sticks. The impulse passes neither.
- `lock.stop()` is idempotent, and a stopped lock never blocks, ticks or presents.

**New file** `trigger/focus_lock.lua`

```lua
local TICK_SECONDS = 0.2

return function(guard, view, options)
  options = options or {}
  local types = hs.eventtap.event.types
  local ownPID = hs.processInfo.processID
  local commands = { a = true, c = true, v = true, x = true, z = true }
  for _, key in ipairs(options.commands or {}) do commands[key] = true end
  local lock = {}
  local stopped, pressedInside = false, false
  local tap, timer, watcher

  local function shouldBlock(event, kind)
    if stopped or view.status() ~= "ready" then return false end
    if kind == types.mouseMoved then return false end
    if not view.isFocused() then return true end
    local target = event:getProperty(hs.eventtap.event.properties.eventTargetUnixProcessID)
    if target and target ~= 0 and target ~= ownPID then return true end
    if kind == types.leftMouseDown or kind == types.leftMouseUp or kind == types.leftMouseDragged
        or kind == types.scrollWheel then
      local inside = view.contains(event:location())
      if kind == types.leftMouseDown then pressedInside = inside end
      local finishing = options.keepDrags and pressedInside
        and (kind == types.leftMouseUp or kind == types.leftMouseDragged)
      return not (inside or finishing)
    end
    if kind == types.flagsChanged then return false end
    if kind ~= types.keyDown and kind ~= types.keyUp then return true end
    local flags = event:getFlags()
    local key = hs.keycodes.map[event:getKeyCode()]
    if flags.ctrl or key == "escape" or type(key) == "string" and key:match("^f%d+$") then return true end
    if not flags.cmd then return false end
    return flags.alt or not commands[key]
  end

  function lock.stopTap()
    local running = tap
    tap = nil
    if running then pcall(running.stop, running) end
  end

  function lock.startTap()
    if stopped then return false end
    if tap and not guard.isHealthy(tap) then lock.stopTap() end
    if tap then return true end
    local message
    tap, message = guard.start(shouldBlock)
    return tap ~= nil, message
  end

  function lock.present()
    if not stopped and view.status() == "ready" and not view.isFocused() then view.show() end
  end

  function lock.start(tick)
    timer = hs.timer.doEvery(TICK_SECONDS, function()
      if not stopped then tick() end
    end)
    watcher = hs.application.watcher.new(function(_, event)
      if event == hs.application.watcher.activated then lock.present() end
    end)
    watcher:start()
  end

  function lock.stop()
    stopped = true
    lock.stopTap()
    if watcher then pcall(watcher.stop, watcher); watcher = nil end
    if timer then pcall(timer.stop, timer); timer = nil end
  end

  return lock
end
```

## Edits: `action_name_the_impulse/action.lua`

Behaviour is unchanged: same start order (open, tap, watcher and timer, present), same refusal alert, same retries.

**Edit** `action_name_the_impulse/action.lua`

Find:
```lua
local codexReview = dofile(sourceDir .. "/review.lua")
```
Replace:
```lua
local codexReview = dofile(sourceDir .. "/review.lua")
local makeLock = dofile(sourceDir .. "/../trigger/focus_lock.lua")
```

**Edit** `action_name_the_impulse/action.lua`

From:
```lua
  local types = hs.eventtap.event.types
```
Until:
```lua
  local function tearDown(restoreOrigin)
```
Replace:
```lua
  local session

```

**Edit** `action_name_the_impulse/action.lua`

Find:
```lua
    stopTap(run)
    if run.watcher then pcall(run.watcher.stop, run.watcher) end
    if run.timer then pcall(run.timer.stop, run.timer) end
    pcall(view.close)
```
Replace:
```lua
    run.lock.stop()
    pcall(view.close)
```

**Edit** `action_name_the_impulse/action.lua`

From:
```lua
  local function startTap(run)
```
Until:
```lua
  local function release(run)
```
Replace:
```lua
```

**Edit** `action_name_the_impulse/action.lua`

Find:
```lua
    if not run.tap or not guard.isHealthy(run.tap) then
      stopTap(run)
      startTap(run)
    end
    present()
  end
```
Replace:
```lua
    run.lock.startTap()
    run.lock.present()
  end
```

**Edit** `action_name_the_impulse/action.lua`

Find:
```lua
      ownPID = hs.processInfo.processID,
    }
    if run.origin and run.origin:pid() == run.ownPID then run.origin = nil end
```
Replace:
```lua
      lock = makeLock(guard, view),
    }
    if run.origin and run.origin:pid() == hs.processInfo.processID then run.origin = nil end
```

**Edit** `action_name_the_impulse/action.lua`

From:
```lua
      local tap, errorMessage = startTap(run)
```
Until:
```lua
      return true
    end)
    if ok and started then return true end
```
Replace:
```lua
      local tapped, errorMessage = run.lock.startTap()
      if not tapped then return false, errorMessage end
      run.lock.start(function() tick(run) end)
      run.lock.present()
```

## Edits: `action_require_progress_proof/clover.html`

- Posted directly, not through `send()`: `send()` locks the controls until a render, and none follows.
- Every live Continue posts it; repeats are harmless.

**Edit** `action_require_progress_proof/clover.html`

Find:
```js
      if (step === "plan") return goTo("proof");
```
Replace:
```js
      if (step === "plan") {
        if (state.preview !== true && bridge) bridge.postMessage({action: "planned"});
        return goTo("proof");
      }
```

## Edits: `action_require_progress_proof/view.lua`

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
-- back. Nothing else raises it: not a tab that could not be read, a reload or restart (which opens it in the
-- background), waking the Mac, a notice, a render, a resize or a timer. Other windows may cover it.
```
Replace:
```lua
-- back. After step 1 nothing else raises it: not a tab that could not be read, waking the Mac, a notice, a render,
-- a resize or a timer, and other windows may cover it.
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
  removeRecording = true, verifyRecording = true, cancelCheck = true }
```
Replace:
```lua
  removeRecording = true, verifyRecording = true, cancelCheck = true, planned = true }
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
local WIDTH, FIRST_HEIGHT = 520, 600
```
Replace:
```lua
local WIDTH, FIRST_HEIGHT = 520, 600
local LOCK_COMMANDS = { "left", "right", "up", "down", "delete" }
local PROBE_TICKS, SILENT_TICKS, REOPEN_TICKS, TAP_RETRY_TICKS = 5, 10, 25, 10
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
local function wholeNumber(value, low, high)
```
Replace:
```lua
local function onScreen(frame)
  for _, screen in ipairs(hs.screen.allScreens()) do
    local area = screen:frame()
    if frame.x >= area.x and frame.x + frame.w <= area.x + area.w
        and frame.y >= area.y and frame.y + frame.h <= area.y + area.h then return true end
  end
  return false
end

local function wholeNumber(value, low, high)
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
  if action == "hide" and preview then return false end
```
Replace:
```lua
  if (action == "hide" or action == "planned") and preview then return false end
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
  local appSwitcher = options and options.appSwitcher
  if timer == nil then
```
Replace:
```lua
  local appSwitcher = options and options.appSwitcher
  local inputGuard = options and options.inputGuard
  local suspended = options and options.suspended or function() return false end
  local makeLock = dofile(sourceDir .. "/../trigger/focus_lock.lua")
  local lock
  local quiet, tapWait = 0, 0
  if timer == nil then
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
    if tucked or not latest or stepsAside(latest) or hammerspoonInFront() then return end
```
Replace:
```lua
    if tucked or not latest or stepsAside(latest) or suspended() or hammerspoonInFront() then return end
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
      instance.failed = result ~= true
```
Replace:
```lua
      instance.failed = result ~= true
      if result == true then instance.rendered, quiet = true, 0 end
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
  -- `background`: show it at the normal level without activating Hammerspoon and without the re-assert.
  local function open(background)
    local screen = screenFrame()
```
Replace:
```lua
  local function open()
    quiet = 0
    local screen = screenFrame()
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
    local preview = latest.preview == true
```
Replace:
```lua
    local preview = latest.preview == true
    local background = not preview and suspended()
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
    if appSwitcher then appSwitcher.hold(view, background == true) end
```
Replace:
```lua
    if appSwitcher then appSwitcher.hold(view, background) end
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
      -- Not tucked: view.focus() presents it normally, and the shortcut sees it as not showing (Hammerspoon is
      -- not in front), so it brings it forward.
```
Replace:
```lua
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
      :windowCallback(function(event, source)
        if event ~= "closing" or current ~= instance or source ~= window then return end
```
Replace:
```lua
      :windowCallback(function(event, source, state)
        if current ~= instance or source ~= window then return end
        if event == "focusChange" then instance.focused = state end
        if event ~= "closing" then return end
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
  function view.bind(handler)
```
Replace:
```lua
  local function usable()
    return current ~= nil and current.rendered == true and not current.failed and quiet < SILENT_TICKS
      and latest ~= nil and not stepsAside(latest) and not suspended()
  end

  local lockTarget = {
    status = function() return usable() and "ready" or "waiting" end,
    isFocused = function() return current ~= nil and current.focused == true and hammerspoonInFront() end,
    contains = function(point)
      local frame = current and current.window:frame()
      return type(frame) == "table" and point.x >= frame.x and point.x < frame.x + frame.w
        and point.y >= frame.y and point.y < frame.y + frame.h
    end,
    show = function() present(current.window) end,
  }

  local function probe(instance)
    instance.window:evaluateJavaScript("true", function(result)
      if current ~= instance then return end
      if result == true then quiet = 0 else instance.failed = true end
    end)
  end

  local function holdLock()
    if suspended() or stepsAside(latest) then return lock.stopTap() end
    quiet = quiet + 1
    if quiet >= REOPEN_TICKS then
      discard()
      open()
      return
    end
    if not usable() then return end
    if quiet == PROBE_TICKS then probe(current) end
    if tapWait > 0 then
      tapWait = tapWait - 1
    elseif not lock.startTap() then
      tapWait = TAP_RETRY_TICKS
    end
    if not onScreen(current.window:frame()) then view.focus() end
    lock.present()
  end

  function view.setLocked(on)
    if on == (lock ~= nil) then return end
    if not on then
      lock.stop()
      lock = nil
      return
    end
    quiet, tapWait = 0, 0
    lock = makeLock(inputGuard, lockTarget, { commands = LOCK_COMMANDS, keepDrags = true })
    lock.start(holdLock)
  end

  function view.bind(handler)
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
  -- `opts.background`, on the render that opens the window, opens it behind other apps; ignored otherwise.
  function view.render(snapshot, opts)
```
Replace:
```lua
  function view.render(snapshot)
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
      open(type(opts) == "table" and opts.background == true)
```
Replace:
```lua
      open()
```

**Edit** `action_require_progress_proof/view.lua`

Find:
```lua
  function view.close()
```
Replace:
```lua
  function view.close()
    view.setLocked(false)
```

## Edits: `action_require_progress_proof/action.lua`

The refusals live here because the action owns decisions. `verify` and `capture` need no guard: the page posts `planned` before step 2 exists.

**Edit** `action_require_progress_proof/action.lua`

Find:
```lua
-- The window comes forward on activate, on a real blocked sighting, and when asked (show, preview, the shortcut);
-- a session resumed after a reload or restart opens it in the background.
```
Replace:
```lua
-- The window comes forward on activate, on resume, on a real blocked sighting, and when asked (show, preview, the shortcut).
```

**Edit** `action_require_progress_proof/action.lua`

Find:
```lua
  if view == nil then view = dofile(sourceDir .. "/view.lua")({ appSwitcher = host.appSwitcher }) end
```
Replace:
```lua
  if view == nil then
    view = dofile(sourceDir .. "/view.lua")({
      appSwitcher = host.appSwitcher, inputGuard = host.inputGuard, suspended = host.suspended,
    })
  end
```

**Edit** `action_require_progress_proof/action.lua`

Find:
```lua
  for _, method in ipairs({ "bind", "render", "focus", "hide", "close", "isShowing" }) do
```
Replace:
```lua
  for _, method in ipairs({ "bind", "render", "focus", "hide", "close", "isShowing", "setLocked" }) do
```

**Edit** `action_require_progress_proof/action.lua`

Find:
```lua
    if session.background then              -- a resumed session's first render opens the window behind other apps
      session.background = nil
      pcall(view.render, snapshot, { background = true })
    else
      pcall(view.render, snapshot)
    end
```
Replace:
```lua
    pcall(view.render, snapshot)
```

**Edit** `action_require_progress_proof/action.lua`

Find:
```lua
  local function startLive(release, askedDay, feedback, background)
```
Replace:
```lua
  local function startLive(release, askedDay, feedback)
```

**Edit** `action_require_progress_proof/action.lua`

Find:
```lua
    session.background = background == true or nil
    render(session)
```
Replace:
```lua
    render(session)
    pcall(view.setLocked, true)
```

**Edit** `action_require_progress_proof/action.lua`

Find:
```lua
    hide = { action = true },
  }
```
Replace:
```lua
    hide = { action = true },
    planned = { action = true },
  }
```

**Edit** `action_require_progress_proof/action.lua`

Find:
```lua
      if session.preview then return false end
      pcall(view.hide)
      return true
    end
```
Replace:
```lua
      if session.preview or not session.planned then return false end
      pcall(view.hide)
      return true
    end
    if kind == "planned" then
      if session.preview then return false end
      session.planned = true
      pcall(view.setLocked, false)
      return true
    end
```

**Edit** `action_require_progress_proof/action.lua`

Find:
```lua
    -- A reload or restart never brings the window forward.
    return startLive(release, meditation.askedDay(), RESUME, true)
```
Replace:
```lua
    return startLive(release, meditation.askedDay(), RESUME)
```

**Edit** `action_require_progress_proof/action.lua`

Find:
```lua
  -- The proof window's shortcut: hide or show a live panel, or close or open a preview.
```
Replace:
```lua
  -- The proof window's shortcut: hide or show a live panel after step 1, or close or open a preview.
```

**Edit** `action_require_progress_proof/action.lua`

Find:
```lua
    if active then
      local ok, showing = pcall(view.isShowing)
```
Replace:
```lua
    if active then
      if not active.planned then return false end
      local ok, showing = pcall(view.isShowing)
```

## Edits: `main.lua`

`focus.engine` is read lazily: hosts are built before the engine exists, and it is set before `engine.start()` resumes anything.

**Edit** `main.lua`

Find:
```lua
-- The impulse question pulls itself forward; its activation must not restore a minimized panel beneath it.
local appSwitcher = dofile(root .. "/app_switcher.lua")({
  suspended = function() return activeActions.isActive("name_the_impulse") end,
})
```
Replace:
```lua
local function impulsePending() return activeActions.isActive("name_the_impulse") end
-- The impulse question pulls itself forward; its activation must not restore a minimized panel beneath it.
local appSwitcher = dofile(root .. "/app_switcher.lua")({ suspended = impulsePending })
```

**Edit** `main.lua`

Find:
```lua
      host.successNotice = successNotice
```
Replace:
```lua
      host.successNotice = successNotice
      host.suspended = function()
        return impulsePending() or focus.engine ~= nil and focus.engine.inactiveReason() == "paused"
      end
```

## Edits: `ARCHITECTURE.md`

**Edit** `ARCHITECTURE.md`

Find:
```md
Cmd+Q, Cmd+W, Cmd+M and Cmd+H in the proof window all hide it, or close a preview; the proof stays pending.
```
Replace:
```md
Once step 1 is complete, Cmd+Q, Cmd+W, Cmd+M and Cmd+H in the proof window all hide it; the proof stays pending. They always close a preview, and do nothing while step 1 is locked.
```

**Edit** `ARCHITECTURE.md`

Find:
```md
Answers and the step live in the page; attachments and the recording live in the action.
```
Replace:
```md
Answers and the step live in the page; attachments and the recording live in the action. A live session is locked until Continue first succeeds: [focus_lock.lua](trigger/focus_lock.lua), shared with the impulse question, swallows input outside the window and brings it back when another app takes focus, and Hide and the shortcut do nothing. Going Back does not lock it again; a reload does. The lock is suspended while the impulse question is pending and while the Mac sleeps or is locked, and never blocks input when the page is not usable: a page silent for 5 seconds is reopened. Without Accessibility permission the window still returns to the front, but input is not blocked.
```

## Test edits

- **Unchanged and must still pass as is**: all of `action_name_the_impulse/tests`, `trigger/tests/app_switcher.lua`, `lockdown.lua`, `engine.lua`.

### `trigger/tests/focus_lock.lua`

**New file** `trigger/tests/focus_lock.lua`

```lua
local makeLock = dofile("trigger/focus_lock.lua")
local types = { keyDown = 1, keyUp = 2, flagsChanged = 3, leftMouseDown = 4, leftMouseUp = 5,
  leftMouseDragged = 6, scrollWheel = 7, mouseMoved = 8, rightMouseDown = 9 }
local taps, timers, watchers = {}, {}, {}
local ready, focused, shows, refused = true, true, 0, false

local function resource(list, fn)
  local made = { fn = fn, stops = 0, healthy = true }
  function made:start() return self end
  function made:stop() self.stops = self.stops + 1 end
  list[#list + 1] = made
  return made
end

hs = {
  eventtap = { event = { types = types, properties = { eventTargetUnixProcessID = 1 } } },
  keycodes = { map = { [1] = "q", [2] = "a", [3] = "left", [4] = "escape" } },
  processInfo = { processID = 100 },
  timer = { doEvery = function(seconds, fn) assert(seconds == 0.2); return resource(timers, fn) end },
  application = { watcher = { activated = 1, new = function(fn) return resource(watchers, fn) end } },
}
local guard = {
  start = function(fn)
    if refused then return nil, "refused" end
    return resource(taps, fn)
  end,
  isHealthy = function(tap) return tap.healthy end,
}
local view = {
  status = function() return ready and "ready" or "opening" end,
  isFocused = function() return focused end,
  contains = function(point) return point.x > 10 end,
  show = function() shows = shows + 1; focused = true end,
}
local function blocked(kind, options)
  options = options or {}
  return taps[#taps].fn({
    getProperty = function() return options.pid or 0 end,
    location = function() return { x = options.x or 0 } end,
    getFlags = function() return options.flags or {} end,
    getKeyCode = function() return options.key or 0 end,
  }, kind)
end
local CMD = { cmd = true }

local plain = makeLock(guard, view)
assert(plain.startTap() == true and #taps == 1)
assert(plain.startTap() == true and #taps == 1)
assert(blocked(types.keyDown, { flags = CMD, key = 1 }) and blocked(types.keyDown, { flags = CMD, key = 3 }))
assert(not blocked(types.keyDown, { flags = CMD, key = 2 }) and blocked(types.rightMouseDown, { x = 20 }))
assert(not blocked(types.leftMouseDown, { x = 20 }) and blocked(types.leftMouseUp, { x = 0 }))
plain.stop()
assert(taps[1].stops == 1 and plain.startTap() == false and #taps == 1)

local ticks = 0
local lock = makeLock(guard, view, { commands = { "left" }, keepDrags = true })
lock.start(function() ticks = ticks + 1 end)
assert(#timers == 1 and #watchers == 1 and #taps == 1)
assert(lock.startTap())
assert(not blocked(types.keyDown, { flags = CMD, key = 3 }) and blocked(types.keyDown, { flags = CMD, key = 1 }))
assert(blocked(types.keyDown, { key = 4 }) and blocked(types.keyDown, { flags = { ctrl = true }, key = 2 }))
assert(not blocked(types.leftMouseDown, { x = 20 }))
assert(not blocked(types.leftMouseDragged, { x = 0 }) and not blocked(types.leftMouseUp, { x = 0 }))
assert(blocked(types.scrollWheel, { x = 0 }) and blocked(types.leftMouseDown, { x = 0 }))
assert(blocked(types.leftMouseDragged, { x = 0 }) and blocked(types.leftMouseUp, { x = 0 }))
assert(blocked(types.keyDown, { pid = 200 }))
ready = false
assert(not blocked(types.keyDown, { flags = CMD, key = 1 }))
focused = false
lock.present()
assert(shows == 0)
ready = true
watchers[1].fn(nil, 2)
assert(shows == 0)
watchers[1].fn(nil, 1)
assert(shows == 1 and focused)

taps[2].healthy, refused = false, true
local started, message = lock.startTap()
assert(started == false and message == "refused" and taps[2].stops == 1)
refused = false
assert(lock.startTap() and #taps == 3)

timers[1].fn()
assert(ticks == 1)
lock.stop()
lock.stop()
assert(taps[3].stops == 1 and timers[1].stops == 1 and watchers[1].stops == 1)
focused = false
timers[1].fn()
watchers[1].fn(nil, 1)
assert(ticks == 1 and shows == 1 and not blocked(types.keyDown, { flags = CMD, key = 1 }))

print("PASS focus lock: keys, drags, health, focus, teardown")
```

### `action_require_progress_proof/tests/action.lua`

Old behaviour encoded: hide and toggle work before step 1; resume renders with `{ background = true }`.

**Edit** `action_require_progress_proof/tests/action.lua`

Find:
```lua
    isShowing = function() return state.showing end,
```
Replace:
```lua
    isShowing = function() return state.showing end,
    setLocked = function(on) state.locked = on end,
```

**Edit** `action_require_progress_proof/tests/action.lua`

Find:
```lua
for _, missing in ipairs({ "focus", "hide", "isShowing" }) do
```
Replace:
```lua
for _, missing in ipairs({ "focus", "hide", "isShowing", "setLocked" }) do
```

**Edit** `action_require_progress_proof/tests/action.lua`

Find:
```lua
equal("a refused hide does not hide the view", s.hidden, 0)
```
Replace:
```lua
equal("planned is refused for a preview", a.dispatch({ action = "planned" }), false)
equal("a preview never locks", s.locked, nil)
equal("a refused hide does not hide the view", s.hidden, 0)
```

**Edit** `action_require_progress_proof/tests/action.lua`

Find:
```lua
equal("resume's first render passes options", v.extras[1], 1)
check("resume's first render opens in the background",
  type(v.options[1]) == "table" and v.options[1].background == true)
```
Replace:
```lua
equal("resume's first render passes no options", v.extras[1], 0)
equal("resume locks step 1", v.locked, true)
```

**Edit** `action_require_progress_proof/tests/action.lua`

Find:
```lua
check("the resumed session's first render is in the background",
  type(v2.options[#v2.rendered]) == "table" and v2.options[#v2.rendered].background == true)
```
Replace:
```lua
equal("the resumed session is locked", v2.locked, true)
```

**Edit** `action_require_progress_proof/tests/action.lua`

Find:
```lua
  equal("hide is refused with no session", k.dispatch({ action = "hide" }), false)
  k.activate(nil, relK)
```
Replace:
```lua
  equal("hide is refused with no session", k.dispatch({ action = "hide" }), false)
  equal("planned is refused with no session", k.dispatch({ action = "planned" }), false)
  k.activate(nil, relK)
  equal("activation locks step 1", q.locked, true)
  equal("hide is refused before step 1 is complete", k.dispatch({ action = "hide" }), false)
  equal("a locked hide does not reach the view", q.hidden, 0)
  equal("planned with an extra key is rejected", k.dispatch({ action = "planned", now = true }), false)
  equal("a rejected planned keeps the lock", q.locked, true)
  local plannedRenders = #q.rendered
  equal("planned completes step 1", k.dispatch({ action = "planned" }), true)
  equal("planned releases the lock", q.locked, false)
  equal("planned renders nothing", #q.rendered, plannedRenders)
  equal("planned again is harmless", k.dispatch({ action = "planned" }), true)
  equal("a later activation of the open session is accepted", k.activate(nil, relK), true)
  equal("and does not lock again", q.locked, false)
```

**Edit** `action_require_progress_proof/tests/action.lua`

Find:
```lua
  q.showing = true
  local hidden = q.hidden
```
Replace:
```lua
  q.showing = true
  local hidden, lockedFocus = q.hidden, q.focused
  equal("toggle before step 1 is complete does nothing", k.toggleWindow(), false)
  check("a locked toggle leaves the view alone", q.hidden == hidden and q.focused == lockedFocus)
  k.dispatch({ action = "planned" })
```

**Edit** `action_require_progress_proof/tests/action.lua`

Find:
```lua
-- A fresh activation, and one after a resume ended, always render in the foreground.
```
Replace:
```lua
```

**Edit** `action_require_progress_proof/tests/action.lua`

Find:
```lua
  check("a resume after stop opens in the background",
    type(gs.options[first]) == "table" and gs.options[first].background == true)
```
Replace:
```lua
  equal("a resume after stop locks again", gs.locked, true)
```

**Edit** `action_require_progress_proof/tests/action.lua`

Find:
```lua
  check("an activation after that renders in the foreground", plainFrom(gs, first + 1))
```
Replace:
```lua
  check("resume and activate renders carry no options", plainFrom(gs, first))
```

### `action_require_progress_proof/tests/view.lua`

Old behaviour encoded: the background open comes from render options.

**Edit** `action_require_progress_proof/tests/view.lua`

Find:
```lua
local removeBody = { action = "remove", id = 3 }
```
Replace:
```lua
post(message(window, { action = "planned", now = true }))
assert(#messages == 2, "planned carries nothing else")
post(message(window, { action = "planned" }))
assert(#messages == 3 and messages[3].action == "planned", "a live page's planned reaches dispatch")
table.remove(messages)
local removeBody = { action = "remove", id = 3 }
```

**Edit** `action_require_progress_proof/tests/view.lua`

Find:
```lua
previewPost(message(preview, { action = "hide" }))
assert(#messages == 4, "a preview page cannot hide")
```
Replace:
```lua
previewPost(message(preview, { action = "hide" }))
previewPost(message(preview, { action = "planned" }))
assert(#messages == 4, "a preview page cannot hide or complete step 1")
```

**Edit** `action_require_progress_proof/tests/view.lua`

From:
```lua
-- 11. A background open (a resumed session after a reload or restart)
```
Until:
```lua
-- 12. The app switcher:
```
Replace:
```lua
do
  frontPid = OTHER
  local waiting = true
  local behind = assert(loadfile("action_require_progress_proof/view.lua", "t", env))()({
    recordTimer = recordTimer, suspended = function() return waiting end,
  })
  behind.bind(function() end)
  local reasserts, focusBefore = #timersWith(0.8), focusCalls
  behind.render({ preview = false, feedback = "resume" })
  local background = windows[#windows]
  assert(background.shows == 1 and background.visible, "a suspended open shows the window")
  assert(background.levelValue == NORMAL and allNormal(background), "at the normal level")
  assert(focusCalls == focusBefore and frontPid == OTHER, "without activating Hammerspoon")
  assert(#timersWith(0.8) == reasserts and pendingReasserts() == 0, "or scheduling a re-assert")
  assert(behind.isShowing() == false, "behind the app in use")
  local beforeFocus = mark(background)
  behind.focus()
  assert(presentedSince(background, beforeFocus) and behind.isShowing(), "focus presents it")
  behind.close()

  frontPid, waiting = OTHER, false
  focusBefore = focusCalls
  behind.render({ preview = false })
  local normal = windows[#windows]
  assert(normal.shows == 1 and focusCalls == focusBefore + 1 and pendingReasserts() == 1, "a normal open presents")
  frontPid, waiting = OTHER, true
  local beforeReassert = mark(normal)
  fire(lastTimer(0.8))
  assert(untouchedSince(normal, beforeReassert), "no re-assert while suspended")
  behind.close()
  behind.render({ preview = true })
  assert(pendingReasserts() == 1, "a preview always opens in front")
  behind.close()
end

```

**Edit** `action_require_progress_proof/tests/view.lua`

Find:
```lua
  recordTimer = recordTimer, appSwitcher = switcher,
})
```
Replace:
```lua
  recordTimer = recordTimer, appSwitcher = switcher, suspended = function() return switcher.waiting == true end,
})
```

**Edit** `action_require_progress_proof/tests/view.lua`

Find:
```lua
held.render({ preview = false }, { background = true })
```
Replace:
```lua
switcher.waiting = true
held.render({ preview = false })
switcher.waiting = false
```

**Edit** `action_require_progress_proof/tests/view.lua`

Find:
```lua
print("Native view bridge and window lifecycle passed")
```
Replace:
```lua
do
  local types = { keyDown = 1, keyUp = 2, flagsChanged = 3, leftMouseDown = 4, leftMouseUp = 5,
    leftMouseDragged = 6, scrollWheel = 7, mouseMoved = 8 }
  local taps, ticks, watchers = {}, {}, {}
  local waiting, refused, attempts, answering = false, false, 0, true
  local function resource(list, fn)
    local made = { fn = fn, stops = 0, healthy = true }
    function made:start() return self end
    function made:stop() self.stops = self.stops + 1 end
    list[#list + 1] = made
    return made
  end
  env.dofile = function(path) return assert(loadfile(path, "t", env))() end
  env.hs.eventtap = { event = { types = types, properties = { eventTargetUnixProcessID = 1 } } }
  env.hs.keycodes = { map = { [1] = "q", [2] = "a", [3] = "left" } }
  env.hs.application.watcher = { activated = 5, new = function(fn) return resource(watchers, fn) end }
  env.hs.timer.doEvery = function(delay, fn) assert(delay == 0.2); return resource(ticks, fn) end
  env.hs.screen.allScreens = function() return { { frame = function() return desktop end } } end
  local guard = {
    start = function(fn)
      attempts = attempts + 1
      if refused then return nil, "refused" end
      return resource(taps, fn)
    end,
    isHealthy = function(tap) return tap.healthy end,
  }
  local locked = assert(loadfile("action_require_progress_proof/view.lua", "t", env))()({
    recordTimer = recordTimer, inputGuard = guard, suspended = function() return waiting end,
  })
  locked.bind(function() end)

  local function newest() return windows[#windows] end
  local function tick(count)
    for _ = 1, count or 1 do
      ticks[#ticks].fn()
      local calls = newest().calls
      local last = calls[#calls]
      if answering and last and last.script == "true" and not last.answered then
        last.answered = true
        last.callback(true)
      end
    end
  end
  local function load()
    local window = newest()
    window.controller.callback(message(window, "ready"))
    window.calls[1].callback(true)
    window.windowCallbackValue("focusChange", window, true)
    frontPid = HAMMERSPOON
    return window
  end
  local function blocked(kind, options)
    options = options or {}
    return taps[#taps].fn({
      getProperty = function() return 0 end,
      location = function() return options.point end,
      getFlags = function() return { cmd = options.cmd } end,
      getKeyCode = function() return options.key or 0 end,
    }, kind)
  end
  local function quits() return blocked(types.keyDown, { cmd = true, key = 1 }) end

  locked.render({ preview = false })
  locked.setLocked(true)
  locked.setLocked(true)
  assert(#ticks == 1 and #watchers == 1, "one timer and one watcher")
  tick(3)
  assert(#taps == 0, "no tap before the page is usable")
  local first = load()
  tick()
  assert(#taps == 1 and quits(), "the lock is on")
  assert(not blocked(types.keyDown, { key = 2 }) and not blocked(types.keyDown, { cmd = true, key = 3 }), "typing works")
  local frame = first:frame()
  assert(not blocked(types.leftMouseDown, { point = { x = frame.x, y = frame.y } }), "inside clicks work")
  assert(blocked(types.leftMouseDown, { point = { x = frame.x - 1, y = frame.y } }), "outside clicks do not")
  tick(40)
  assert(newest() == first and #taps == 1 and quits(), "an answering page stays locked")

  local before = mark(first)
  frontPid = OTHER
  watchers[1].fn(nil, 5)
  assert(presentedSince(first, before), "another app in front brings it back at once")
  before = mark(first)
  frontPid = OTHER
  tick()
  assert(presentedSince(first, before), "and so does the tick")

  waiting = true
  assert(not quits(), "a suspended lock blocks nothing")
  before = mark(first)
  frontPid = OTHER
  watchers[1].fn(nil, 5)
  tick(40)
  assert(untouchedSince(first, before) and taps[1].stops == 1 and #taps == 1, "and leaves focus alone")
  waiting = false
  tick()
  assert(presentedSince(first, before) and #taps == 2 and quits(), "it locks again afterwards")

  taps[2].healthy, refused, attempts = false, true, 0
  before = mark(first)
  frontPid = OTHER
  tick()
  assert(taps[2].stops == 1 and attempts == 1 and presentedSince(first, before), "a refused tap still presents")
  tick(10)
  assert(attempts == 1, "retries wait")
  refused = false
  tick()
  assert(attempts == 2 and #taps == 3 and quits(), "then the tap returns")

  desktop = { x = 0, y = 500, w = 1000, h = 700 }
  tick()
  local moved = first:frame()
  assert(moved.x == 240 and moved.y == 500 + (700 - moved.h) // 2, "a changed screen recentres it")

  tick(5)
  answering = false
  tick(14)
  assert(not quits(), "a silent page stops blocking")
  tick(25)
  local second = newest()
  assert(second ~= first and first.deleted and not quits(), "and is reopened without blocking")
  tick(25)
  local third = newest()
  assert(third ~= second and second.deleted, "a page that never loads is reopened too")
  answering = true
  load()
  tick()
  assert(quits(), "the reopened page locks")
  third.windowCallbackValue("focusChange", third, false)
  assert(blocked(types.keyDown, { key = 2 }), "nothing passes while another window has the keyboard")

  third:closeFromOS()
  assert(not quits(), "a closed window blocks nothing")
  tick(25)
  assert(newest() ~= third, "and is reopened")
  load()
  tick()
  local count, last = #windows, taps[#taps]
  locked.setLocked(false)
  locked.setLocked(false)
  assert(last.stops == 1 and ticks[1].stops == 1 and watchers[1].stops == 1, "released once")
  before = mark(newest())
  frontPid = OTHER
  ticks[1].fn()
  watchers[1].fn(nil, 5)
  assert(untouchedSince(newest(), before) and #windows == count and not quits(), "then nothing holds it")
  locked.hide()
  assert(not newest().visible, "and it can be hidden")

  locked.setLocked(true)
  locked.close()
  locked.close()
  assert(ticks[2].stops == 1 and watchers[2].stops == 1, "close releases a lock once")
end
print("Native view bridge and window lifecycle passed")
```

### `trigger/tests/integration.lua`

Old behaviour encoded: hide and toggle right after firing; a restart stays in the background.

**Edit** `trigger/tests/integration.lua`

Find:
```lua
-- away (renders do not bring it back), focus brings it back, close removes it. A render that opens the window
-- with { background = true } leaves it behind the app in use, which isShowing reports as not showing.
```
Replace:
```lua
-- away (renders do not bring it back), focus brings it back, close removes it.
```

**Edit** `trigger/tests/integration.lua`

Find:
```lua
    behind = false, options = {} }
```
Replace:
```lua
    options = {} }
```

**Edit** `trigger/tests/integration.lua`

Find:
```lua
    if not v.window then v.behind = type(opts) == "table" and opts.background == true end
```
Replace:
```lua
```

**Edit** `trigger/tests/integration.lua`

Find:
```lua
v.window, v.tucked, v.behind = true, false, false end
```
Replace:
```lua
v.window, v.tucked = true, false end
```

**Edit** `trigger/tests/integration.lua`

Find:
```lua
  function v.close() v.closed = true; v.window, v.tucked, v.behind = false, false, false end
  function v.isShowing() return v.window and not v.tucked and not v.behind end
```
Replace:
```lua
  function v.close() v.closed = true; v.window, v.tucked, v.locked = false, false, false end
  function v.isShowing() return v.window and not v.tucked end
  function v.setLocked(on) v.locked = on end
```

**Edit** `trigger/tests/integration.lua`

Find:
```lua
  check(view.dispatch({ action = "hide" }) and view.hides == 1 and not view.isShowing(), "Hide reaches the view")
```
Replace:
```lua
  check(view.locked == true, "the proof starts locked")
  check(view.dispatch({ action = "hide" }) == false and focus.toggleProof() == false and view.hides == 0
    and view.isShowing(), "Hide and the shortcut do nothing before step 1")
  check(view.dispatch({ action = "planned" }) and view.locked == false, "completing step 1 unlocks it")
  check(view.dispatch({ action = "hide" }) and view.hides == 1 and not view.isShowing(), "Hide reaches the view")
```

**Edit** `trigger/tests/integration.lua`

Find:
```lua
  -- A restart with another app in front: the proof opens in the background, never brought forward by itself.
```
Replace:
```lua
```

**Edit** `trigger/tests/integration.lua`

Find:
```lua
  freshProof("a background restart")
```
Replace:
```lua
  freshProof("a restart behind another app")
```

**Edit** `trigger/tests/integration.lua`

From:
```lua
  check(view.renders >= 1 and type(view.options[1]) == "table" and view.options[1].background == true,
```
Until:
```lua
  local closes = scripts.close or 0
  clock = 900
```
Replace:
```lua
  for i = 1, view.renders do check(view.options[i] == false, "renders carry no options") end
  check(view.locked == true and view.isShowing(), "the restart locks the proof again")
  check(hotkeys[1].fn() == false and view.isShowing(), "⌃⌥⌘F does nothing before step 1")
  check(view.dispatch({ action = "planned" }) and view.locked == false, "completing step 1 unlocks it")
  check(focus.toggleProof() == "hidden" and not view.isShowing(), "⌃⌥⌘F hides it")
```

**Edit** `trigger/tests/integration.lua`

Find:
```lua
  check(view.focuses == 2 and view.isShowing(), "and it brings the proof forward")
  healthy("a background restart")
```
Replace:
```lua
  check(view.focuses == 1 and view.isShowing(), "and it brings the proof forward")
  healthy("a restart behind another app")
```

### `trigger/tests/main.lua`

New coverage only: the `host.suspended` closure.

**Edit** `trigger/tests/main.lua`

Find:
```lua
do -- New detector entries and lockdown sightings respect natural grace expiry.
```
Replace:
```lua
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
```

### `action_require_progress_proof/tests/clover.swift`

- Old behaviour encoded: "Continue posts nothing".
- `planned` is counted apart from `messages`, as `resize` is, so every other `expect` stays as it is.

**Edit** `action_require_progress_proof/tests/clover.swift`

Find:
```swift
    var resizes: [Double] = []
```
Replace:
```swift
    var resizes: [Double] = []
    var plannedCount = 0
```

**Edit** `action_require_progress_proof/tests/clover.swift`

Find:
```swift
            messages.append(body)
            return
```
Replace:
```swift
            if body["action"] as? String == "planned" {
                guard body.count == 1 else { fail("bad planned message \(body)") }
                plannedCount += 1
                return
            }
            messages.append(body)
            return
```

**Edit** `action_require_progress_proof/tests/clover.swift`

Find:
```swift
        // Continue checks the required fields and posts nothing.
```
Replace:
```swift
```

**Edit** `action_require_progress_proof/tests/clover.swift`

Find:
```swift
        expectNothing("Continue posted")
```
Replace:
```swift
        expectNothing("Continue posted something else")
        guard plannedCount == 1 else { fail("only a valid Continue posts planned, once: \(plannedCount)") }
        try await js("check(!$('back').disabled && elements('.tile').every(t => !t.disabled), 'planned locks nothing');")
```

**Edit** `action_require_progress_proof/tests/clover.swift`

Find:
```swift
        // The preview: Preview and its close button, after Back; a success returns to an empty step 1.
```
Replace:
```swift
        // The preview: Preview and its close button, after Back; a success returns to an empty step 1.
        let plannedBeforePreview = plannedCount
```

**Edit** `action_require_progress_proof/tests/clover.swift`

Find:
```swift
        try await picture("preview")
```
Replace:
```swift
        guard plannedCount == plannedBeforePreview else { fail("a preview posted planned") }
        try await picture("preview")
```

### `action_require_progress_proof/tests/live_window.lua` (edit, do not run)

- `preview-live` needs no change: `grows()` clicks Continue with Art before the hide and toggle steps, which now also unlocks them. Its tap is fake.
- `resumed` encodes the background open and changes.

**Edit** `action_require_progress_proof/tests/live_window.lua`

From:
```lua
    -- A reload or restart opens the panel in the background: on screen at the normal level, but Hammerspoon is not
```
Until:
```lua
    local ms
    focus, ms = timed(load)
```
Replace:
```lua
```

**Edit** `action_require_progress_proof/tests/live_window.lua`

Find:
```lua
    expect("resumed: Hammerspoon is not the frontmost app right after loading (front: " .. frontName() .. ")",
      not hammerspoonInFront())
```
Replace:
```lua
```

**Edit** `action_require_progress_proof/tests/live_window.lua`

Find:
```lua
      order("resumed in the background")
```
Replace:
```lua
      order("resumed in front")
```

**Edit** `action_require_progress_proof/tests/live_window.lua`

Find:
```lua
      expect("resumed: Hammerspoon is still not the frontmost app 2 s later (front: " .. frontName() .. ")",
        not hammerspoonInFront())
```
Replace:
```lua
      expect("resumed: Hammerspoon is the frontmost app 2 s later (front: " .. frontName() .. ")",
        hammerspoonInFront())
      expect("resumed: the shortcut does nothing before step 1", focus.toggleProof() == false and panelOnScreen() ~= nil)
```

## Commands

```sh
cd /tmp/focus-9a94b063/lock/focus
sh run_tests.sh action_name_the_impulse action_require_progress_proof trigger
swift action_require_progress_proof/tests/clover.swift
```

## Live proof script (write, do NOT run)

- **Files**: `/tmp/focus-9a94b063/lock/live/live_lock.sh` and `live_lock.lua`. Output goes to `live/out/`.
- **Isolation**: own `-MJConfigFile`, in-memory `hs.settings`, fake AppleScript and URL opening, `config` passed directly so no config watcher starts. The eventtap is real.
- **Started with `open`**, not by running the binary: macOS then credits Hammerspoon's own Accessibility grant, not the terminal's.
- **Watchdog**: an independent shell process, started before Hammerspoon.
  - It matches only a Hammerspoon whose arguments contain this run's unique temp path, sends TERM at 20 s, then KILL from 21 s to 24 s.
  - Lua quits by itself at 17 s.
- **Safe attempts**: the outside click lands on a decoy canvas owned by the test, never on Kevin's apps. Cmd+H is posted only while the panel is confirmed in front. Cmd+Q, W and M are left to unit tests.
- **Positive controls** after step 1: the same Finder activation, toggle and decoy click must now succeed.
- Kevin's input is blocked for about 10 s. Warn him before running.
- Screen images need Hammerspoon's Screen Recording permission; without it they show only the wallpaper and its own windows.

**New file** `../live/live_lock.sh`

```sh
#!/bin/sh
set -u

if pgrep -x Hammerspoon >/dev/null 2>&1; then
  echo "Hammerspoon is already running; refusing to start." >&2
  exit 2
fi

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=${FOCUS_ROOT:-/tmp/focus-9a94b063/lock/focus}
out="$here/out"
run=$(mktemp -d /tmp/focus-lock-live-XXXXXX)
log="$out/log.txt"
mkdir -p "$out"
rm -f "$out"/*.png
: > "$log"

cat > "$run/init.lua" <<EOF
FOCUS_LOCK_OUT = [==[$out]==]
FOCUS_LOCK_ROOT = [==[$root]==]
dofile([==[$here/live_lock.lua]==])
EOF

owned() {
  for candidate in $(pgrep -x Hammerspoon); do
    case "$(ps -ww -o args= -p "$candidate" 2>/dev/null)" in
      *"$run/init.lua"*) printf '%s\n' "$candidate" ;;
    esac
  done
}

signal_owned() {
  for target in $(owned); do kill "-$1" "$target" 2>/dev/null; done
}

(
  trap '' HUP INT TERM
  sleep 20
  signal_owned TERM
  sleep 1
  tries=0
  while [ "$tries" -lt 6 ]; do
    signal_owned KILL
    sleep 0.5
    tries=$((tries + 1))
  done
) >/dev/null 2>&1 </dev/null &

finish() {
  signal_owned TERM
  tries=0
  while [ -n "$(owned)" ] && [ "$tries" -lt 5 ]; do sleep 0.2; tries=$((tries + 1)); done
  signal_owned KILL
  cat "$log"
  echo "images: $out"
  rm -rf "$run"
  exit "$1"
}
trap 'finish 130' HUP INT TERM

started=$(date +%s)
open -g -n -a /Applications/Hammerspoon.app --args -MJConfigFile "$run/init.lua"

until grep -q '^SENTINEL' "$log"; do
  if [ $(($(date +%s) - started)) -ge 5 ]; then
    echo "FAIL the private configuration did not load" >> "$log"
    finish 1
  fi
  sleep 0.2
done

until grep -q '^EXIT' "$log"; do
  if [ $(($(date +%s) - started)) -ge 18 ]; then break; fi
  sleep 0.2
done
sleep 0.5

status=0
grep -q '^DONE' "$log" || status=1
if grep -q '^FAIL\|^ERROR' "$log"; then status=1; fi
finish "$status"
```

**New file** `../live/live_lock.lua`

```lua
require("hs.pasteboard")

local function log(line)
  local file = io.open(FOCUS_LOCK_OUT .. "/log.txt", "a")
  if file then file:write(line, "\n"); file:close() end
end
log("SENTINEL")

FOCUS_LIVE = { timers = {}, taps = {} }
local ownPID = hs.processInfo.processID
local origin = hs.application.frontmostApplication()
local pointer = hs.mouse.absolutePosition()
local dockIcon, dockClick = hs.dockIcon(), hs.openConsoleOnDockClick()
local swallowed, decoyHits, exiting = 0, 0, false

local function quit()
  if exiting then return end
  exiting = true
  if focus and focus.engine then pcall(focus.engine.stop) end
  for _, tap in ipairs(FOCUS_LIVE.taps) do pcall(tap.stop, tap) end
  if FOCUS_LIVE.decoy then pcall(FOCUS_LIVE.decoy.delete, FOCUS_LIVE.decoy) end
  pcall(hs.openConsoleOnDockClick, dockClick)
  pcall(hs.dockIcon, dockIcon)
  pcall(hs.mouse.absolutePosition, pointer)
  if origin then pcall(origin.activate, origin) end
  log("EXIT")
  FOCUS_LIVE.timers.exit = hs.timer.doAfter(0.3, function() os.exit(0) end)
end

local function guarded(fn)
  return function(...)
    if exiting then return end
    local ok, err = xpcall(fn, debug.traceback, ...)
    if not ok then
      log("ERROR " .. tostring(err):gsub("\n", " | "))
      quit()
    end
  end
end

local function after(seconds, fn)
  FOCUS_LIVE.timers[#FOCUS_LIVE.timers + 1] = hs.timer.doAfter(seconds, guarded(fn))
end

local function expect(name, condition)
  log((condition and "PASS " or "FAIL ") .. name)
end

local function frontApp() return hs.application.frontmostApplication() end
local function inFront()
  local front = frontApp()
  return front ~= nil and front:pid() == ownPID
end
local function panel()
  for _, entry in ipairs(hs.window.list() or {}) do
    if entry.kCGWindowOwnerPID == ownPID and entry.kCGWindowName == "Focus proof"
        and entry.kCGWindowIsOnscreen ~= false then return entry end
  end
end
local function held() return inFront() and panel() ~= nil end

local function save(image, name)
  expect("saved " .. name, image ~= nil and image:saveToFile(FOCUS_LOCK_OUT .. "/" .. name) == true)
end
local function windowShot(name)
  local entry = panel()
  save(entry and hs.window.snapshotForID(entry.kCGWindowNumber), name)
end
local function screenShot(name)
  save(hs.screen.mainScreen():snapshot(), name)
end

local function page(script, fn)
  FOCUS_LIVE.webview:evaluateJavaScript(script, guarded(fn or function() end))
end
local function key(modifiers, name, down)
  hs.eventtap.event.newKeyEvent(modifiers, name, down):post()
end
local function stroke(modifiers, name)
  key(modifiers, name, true)
  after(0.05, function() key(modifiers, name, false) end)
end
local function commandTab()
  hs.eventtap.event.newKeyEvent(hs.keycodes.map.cmd, true):post()
  after(0.05, function() key({ "cmd" }, "tab", true) end)
  after(0.10, function() key({ "cmd" }, "tab", false) end)
  after(0.15, function() hs.eventtap.event.newKeyEvent(hs.keycodes.map.cmd, false):post() end)
end
local function clickDecoy()
  local frame = FOCUS_LIVE.decoy:frame()
  hs.eventtap.leftClick({ x = frame.x + frame.w / 2, y = frame.y + frame.h / 2 }, 20000)
end
local function activateFinder()
  hs.application.get("com.apple.finder"):activate()
end

local function attempt(name, act, needsSwallow, continue)
  if not held() then
    log("FAIL " .. name .. ": the panel was not in front beforehand")
    return quit()
  end
  local before = swallowed
  act()
  after(0.9, function()
    expect(name .. ": the panel is in front", held())
    if needsSwallow then expect(name .. ": the input was swallowed", swallowed > before) end
    continue()
  end)
end

local function leave()
  activateFinder()
  after(1.2, function()
    local front = frontApp()
    expect("after step 1 Finder stays in front", front ~= nil and front:bundleID() == "com.apple.finder")
    screenShot("04-left-screen.png")
    local before = decoyHits
    clickDecoy()
    after(0.4, function()
      expect("after step 1 an outside click arrives", decoyHits == before + 1)
      expect("after step 1 toggleWindow shows the panel", focus.toggleProof() == "shown")
      after(0.5, function()
        expect("after step 1 toggleWindow hides the panel", focus.toggleProof() == "hidden")
        after(0.5, function()
          expect("after step 1 the panel is gone", panel() == nil)
          local previous = frontApp()
          commandTab()
          after(0.7, function()
            local now = frontApp()
            log("INFO after step 1 Cmd+Tab: " .. tostring(previous and previous:name()) .. " to "
              .. tostring(now and now:name()))
            log("DONE")
            quit()
          end)
        end)
      end)
    end)
  end)
end

local function complete()
  page([=[
    for (const [id, value] of [["task", "Lock test"], ["step", "Finish the lock test"]]) {
      const input = document.getElementById(id);
      input.value = value;
      input.dispatchEvent(new Event("input", {bubbles: true}));
    }
    document.getElementById("verify").click();
    !document.getElementById("proof").hidden
  ]=], function(opened)
    expect("Continue opens step 2", opened == true)
    after(0.5, function()
      windowShot("03-step-two-window.png")
      leave()
    end)
  end)
end

local function escapes()
  attempt("Cmd+Tab", commandTab, true, function()
    attempt("Cmd+H", function() stroke({ "cmd" }, "h") end, true, function()
      attempt("outside click", clickDecoy, true, function()
        expect("outside click: the decoy got nothing", decoyHits == 0)
        attempt("activating Finder", activateFinder, false, function()
          attempt("toggleWindow", function()
            expect("toggleWindow: returns false", focus.toggleProof() == false)
          end, false, function()
            screenShot("02-locked-screen.png")
            complete()
          end)
        end)
      end)
    end)
  end)
end

local function typing()
  page([[document.getElementById("task").focus(); true]], function()
    if not held() then
      log("FAIL typing: the panel was not in front beforehand")
      return quit()
    end
    stroke({}, "a")
    after(0.2, function() stroke({}, "tab") end)
    after(0.5, function()
      page([[document.getElementById("task").value + "," + document.activeElement.id]], function(result)
        expect("typing and Tab work inside (" .. tostring(result) .. ")", result == "a,step")
        escapes()
      end)
    end)
  end)
end

guarded(function()
  FOCUS_LIVE.timers.limit = hs.timer.doAfter(17, function()
    log("ERROR the 17 s limit was reached")
    quit()
  end)
  if not hs.accessibilityState() or hs.eventtap.isSecureInputEnabled() then
    log("FAIL Accessibility is off or Secure Input is on")
    return quit()
  end

  local memory = { ["focus.launchedPID.v1"] = ownPID }
  hs.settings.get = function(name) return memory[name] end
  hs.settings.set = function(name, value) memory[name] = value end
  hs.settings.clear = function(name) memory[name] = nil; return true end
  hs.osascript.applescript = function(script)
    if script:find("return {u, id of selectedTab}", 1, true) then return true, { "https://example.com/", "tab-1" } end
    return true, false
  end
  hs.urlevent.openURL = function() return true end
  hs.urlevent.openURLWithBundle = function() return true end
  hs.reload = function() log("FAIL reload called") end
  hs.closeConsole()

  local newTap = hs.eventtap.new
  hs.eventtap.new = function(events, fn)
    local tap = newTap(events, function(event)
      local block, extra = fn(event)
      if block then swallowed = swallowed + 1 end
      return block, extra
    end)
    FOCUS_LIVE.taps[#FOCUS_LIVE.taps + 1] = tap
    return tap
  end
  local newWebview = hs.webview.new
  hs.webview.new = function(...)
    FOCUS_LIVE.webview = newWebview(...)
    return FOCUS_LIVE.webview
  end

  local config = dofile(FOCUS_LOCK_ROOT .. "/config.lua")
  assert(loadfile(FOCUS_LOCK_ROOT .. "/main.lua"))({ config = config })
  after(0.5, function()
    expect("a live session opens", focus.fire("https://www.youtube.com/watch?v=x") == true)
    after(1.8, function()
      expect("the locked panel is in front", held())
      windowShot("01-locked-window.png")
      local frame = FOCUS_LIVE.webview:frame()
      FOCUS_LIVE.decoy = hs.canvas.new({ x = frame.x - 110, y = frame.y + 20, w = 80, h = 80 })
      FOCUS_LIVE.decoy:appendElements({ type = "rectangle", action = "fill", fillColor = { red = 0.8 } })
        :level(hs.canvas.windowLevels.floating):clickActivating(false):canvasMouseEvents(true, false)
        :mouseCallback(function() decoyHits = decoyHits + 1 end):show()
      typing()
    end)
  end)
end)()
```

After writing them, check syntax only: `sh -n /tmp/focus-9a94b063/lock/live/live_lock.sh`.

## Remaining limits

- **No Accessibility or Secure Input active** → focus still returns, but single clicks elsewhere land, including Quit in the Dock or menu bar.
- **Outside Hammerspoon's reach**: Force Quit by the system, power button, `kill` over SSH, and trackpad gestures macOS handles before the tap. After a Space swipe the panel follows to the new Space.
- **System dialogs** (permission prompts, incoming calls) cannot be used until step 1 is complete. Any valid text completes it.
- **Typed text is validated only in the page**, as today.
- **`config.lua`** still says the shortcut opens and closes the window; true after step 1, left alone because saving that file reloads Kevin's live setup.
