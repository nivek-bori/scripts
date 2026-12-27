# Trigger and wiring · plan

Read `../PLAN.md` first: its ground rules, model and contracts apply here. This plan is phase 1 and runs at the same time as the action plans, so the action folders are being rewritten while you work. You build against the action contract (`../PLAN.md` 4.4), never against the action files.

**You own:** every file in `trigger/` except `tests/integration.lua*` and `tests/live_*`, and `main.lua`. **Do not edit** `config.lua`, `run_tests.sh`, or anything in an `action_*` folder.

**Originals to read** (untouched copies): `/tmp/focus-backup-604674ce/original/focus/blocker/` (`triggers.lua`, `proof_guard.lua`, `dia_action.lua`, `blocker.lua`, `input_guard.lua`) and `/tmp/focus-backup-604674ce/original/focus/specific_block/action.lua` (for the guard upkeep that moves into lockdown).

## 1. Files to write

### 1.1 `trigger/config_check.lua`

`dofile` returns `function(config, known) -> config`, with `known = { triggers = {…}, actions = {…} }` supplied by `main.lua` (the two lists in `../PLAN.md` 4.1). Returns the same table when valid, otherwise raises `error(message, 0)`. In the messages below, `<triggers>` is the known trigger names joined as `a or b`, and `<actions>` is the known action names joined with `, `.

| Problem | Message |
| --- | --- |
| not a table | `Focus config: config.lua must return a table.` |
| a top-level key other than `trigger`, `actions`, `rules` | `Focus config: unknown setting "<key>".` |
| `trigger` missing, not a string, or not a known trigger (a table of several is rejected too) | `Focus config: choose one trigger: <triggers>.` |
| `actions` missing or not a table | `Focus config: list the actions and turn at least one on: <actions>.` |
| an action key that is not known | `Focus config: unknown action "<key>".` |
| an action value that is not `true` or `false` | `Focus config: action "<key>" must be true or false.` |
| no action is `true` | `Focus config: turn on at least one action: <actions>.` |
| `rules` missing or not an array | `Focus config: rules must be a list of { domain = "example.com" }.` |
| a rule that is not `{ domain = <non-empty lowercase host with no scheme, slash, colon or space> }`, or has other keys | `Focus config: rule <index> must look like { domain = "example.com" }.` |

A known action left out of `actions` counts as `false`. An empty `rules` list is valid. Check in the order of the table so the first problem found is the one reported.

### 1.2 `trigger/immediate_trigger.lua` (in full)

```lua
-- Fires the moment a listed distraction is seen.
return function()
  local trigger = { name = "immediate_trigger" }
  function trigger.observe(sighting) return sighting ~= nil end
  function trigger.unconfirmed() end
  function trigger.reset() end
  return trigger
end
```

### 1.3 `trigger/grace_trigger.lua`

```lua
-- Allows 7 minutes on listed distractions, in total across all of them, before firing.
-- The allowance starts over each time the actions it started have been completed.
local GRACE_NS <const> = 7 * 60 * 1000000000      -- Fixed on purpose. Not a setting.
local SAVE_EVERY_NS <const> = 5 * 1000000000      -- how much use may pass between saves

return function(memory)   -- memory keeps the used time across reloads: { load = fn, save = fn }, or nil
  local trigger = { name = "grace_trigger" }
  local used, lastSeen = 0, nil                   -- nanoseconds used; when a distraction was last seen

  local saved = memory and memory.load()
  if type(saved) == "number" and saved == saved and saved > 0 then used = math.min(saved, GRACE_NS) end
  local lastSaved = used

  local function save(force)
    if memory and (force or used - lastSaved >= SAVE_EVERY_NS) then
      memory.save(used)
      lastSaved = used
    end
  end

  function trigger.observe(sighting, now)
    if not sighting then lastSeen = nil; return false end        -- nothing to count; the total is kept
    if lastSeen then used = used + math.max(0, now - lastSeen) end
    lastSeen = now
    if used < GRACE_NS then save(); return false end
    save(true)
    return true
  end

  function trigger.unconfirmed() lastSeen = nil end               -- leave the unreadable stretch out

  function trigger.reset()                                        -- the actions were completed: start over
    used, lastSeen = 0, nil
    save(true)
  end

  return trigger
end
```

The duration must not be reachable from `config.lua`, a function argument, a field on the returned table, or `hs.settings`. The only thing `memory` can do is restore time already used, and that is capped at the allowance.

### 1.4 `trigger/distractions.lua`

Per `../PLAN.md` 4.5. Build it from the originals:

- From `triggers.lua`: `bundleID`, `getURLScript`, `hostOf`, `matches`, `findRule`, `getURL` (renamed `readDia`), and the reading half of `readMatch` as `look()`. **No timing and no poll loop here** (`visit`, `GRACE_NS`, `clearVisit`, `startPolling`, `updatePolling`, `POLL` go to the trigger files and the engine). `rules` comes from the factory argument, not a table in this file.
- `look()` keeps the original rules: Dia is not the frontmost app → `nil, "clear"`; the frontmost app changed while reading → `nil, "clear"`; the read failed with AppleEvent timeout `-1712` → `nil, "unconfirmed"`; any other read failure → `nil, "clear"`, printing `[focus] could not read Dia's active tab: …` once per distinct error text; no host, or no matching rule → `nil, "clear"`; otherwise the sighting and `"distraction"`. Lower-case the host and strip a trailing dot before `findRule`. Keep the `log("active tab: …")` line when the tab changed.
- From `proof_guard.lua`: `SAFARI_READ` as `readSafari()`, `SAFARI_CLEAR` used by `remove`. `lookAt(app)`: Dia → `readDia`, Safari → `readSafari`, any other app → `nil, "clear"`; a failed read of either browser, or the frontmost app changing during the read → `nil, "unconfirmed"` for a failed read and `nil, "clear"` for a changed app; a listed host → sighting, `"distraction"`; otherwise `nil, "clear"`.
- From `dia_action.lua`: `asString`, `closeTab`, `listTabsScript`, `closeTabsScript`, and `closeMatchingTabs` renamed `closeAllDiaTabs`. **Delete `minimizeBlob` and its call.** A rule with `closeTab = false` is still skipped.
- `remove(sighting)`: `browser == "dia"` → `closeAllDiaTabs()`; `"safari"` → run `SAFARI_CLEAR` for `sighting.url` and return whether the script ran.

Nothing in this file may mention Blob, `cloud.blob.desktop`, or a list of apps.

### 1.5 `trigger/active_actions.lua`

Returns `function(settings) -> store`; `settings` defaults to `hs.settings` and is injectable. Key and shape in `../PLAN.md` 4.7.

| Member | Behaviour |
| --- | --- |
| `store.activate(name) -> saved` | Marks active in memory, then writes and reads back. Returns whether the write is confirmed. A failed write leaves the action **active in memory**. |
| `store.deactivate(name) -> saved` | Writes the list without `name` and reads it back. Only when confirmed does it drop `name` from memory and return `true`. Otherwise `false`, and the action stays active. Deactivating a name that is not active returns `true`. |
| `store.isActive(name)`, `store.any()`, `store.names()` | The in-memory view; `names()` is a sorted copy. |
| `store.inSync()`, `store.retry()` | Whether memory matches what was last confirmed on disk; `retry()` writes memory again and returns `inSync()`. |

Wrap every settings call in `pcall`. On construction, read the key once; any value that is not exactly `{ version = 1, names = <array of strings> }` means nothing is active. When the list is empty, clear the key rather than storing an empty list. Do not read, write or mention the old `specific_block.pendingProof.v1` key.

### 1.6 `trigger/lockdown.lua`

Returns `function(distractions, inputGuard, log) -> lockdown`. It is the original `proof_guard.lua` plus the guard upkeep that lives in the original `specific_block/action.lua` (`restoreGuard`, `beginGuard`, the 1 s check timer, the 2 s retry timer). Remove every trace of `BLOCKED_APPS`, `blockedApp`, `blockedWhileProving` and `minimizeBlob`.

| Member | Behaviour |
| --- | --- |
| `lockdown.start(onBlocked, onNotice)` | Idempotent (a second call only replaces the callbacks). Starts the app watcher (`activated` → `check(true)`), the input tap, a 1 s timer calling `check()`, and a 2 s upkeep timer that restarts a watcher that failed to start and replaces a tap that `inputGuard.isHealthy` reports unhealthy or that never started. |
| `lockdown.stop()` | Stops all of it, forgets the blocked and unreadable browser pids, clears the notice. Idempotent. |
| `lockdown.isActive()` | |
| `lockdown.check(force)` | One pass with the original flow and 0.5 s throttle (`force` skips the throttle, and a re-entrant call returns at once): `distractions.lookAt(frontmost app)`. `"clear"` → forget the blocked pid if it was this app's, return. `"distraction"` → remember the pid, `distractions.remove(sighting)`, then `onBlocked(sighting)`. `"unconfirmed"` → remember the pid, show `Focus · Couldn’t check the active tab in <app name>.` once per pid, then `onBlocked(nil)`. An app that is neither Dia nor Safari is never looked at and never blocked. |
| `lockdown.blocksInput(event)` | `true` when the frontmost app, or the event's target process, is the remembered blocked browser pid. No app list. |
| `lockdown.notice()` | `nil`, or what is wrong now: `Couldn’t monitor app changes. Retrying.` and/or the tap's failure message (default `The input lock could not start. Retrying.`), joined by a space. Call `onNotice(text)` whenever this value changes. |

The tap callback is `function(event, kind) return kind ~= flagsChanged and lockdown.blocksInput(event) end`, with `flagsChanged = hs.eventtap.event.types.flagsChanged`. Wrap watcher, tap and callback calls in `pcall` as the original does.

### 1.7 `trigger/engine.lua`

Returns `function(parts) -> engine`, `parts = { trigger, enabled, all, distractions, activeActions, lockdown, log }`. `enabled` is the ordered array of loaded actions that are switched on; `all` maps the name of every *loaded* action to it (switched on, or switched off but still active). `engine.onChange` is an optional function field a caller may set; call it (in `pcall`) after the set of active actions changes.

- **`engine.poll()`**
  1. If any action in `all` has `isPreviewing` and it returns true → `trigger.observe(nil, now)`, return `false`.
  2. If `lockdown.isActive()` → return `false` (lockdown does its own looking; the trigger is not consulted during a lockdown).
  3. `local sighting, status = distractions.look()`. `"unconfirmed"` → `trigger.unconfirmed()`, return `false`.
  4. `if trigger.observe(sighting, now) and sighting then return engine.fire(sighting) end`; return `false`.

  `now` is `hs.timer.absoluteTime()`.
- **`engine.fire(sighting)`** returns `false` while any action is previewing. Otherwise, for each action in `enabled`, in order:
  - already active → call its `onDistractionBlocked(sighting)` if it has one;
  - otherwise `activeActions.activate(name)`, then `pcall(action.activate, sighting, releaseFor(name))`. If the call raises: print the error, `hs.alert.show("Focus · " .. name .. " could not start.")`, and call that `release` (an action that cannot start must not hold a lockdown nobody can end).

  Then: if `activeActions.any()` → `lockdown.start(onBlocked, onNotice)`, start the upkeep timer, `lockdown.check(true)`; otherwise `trigger.reset()`. Call `onChange`. Return `true`.
- **`releaseFor(name)`** returns a function that:
  1. returns `true` at once when `name` is not active;
  2. `if not activeActions.deactivate(name)` → remember `name` as a pending release, make sure the upkeep timer runs, return `false`;
  3. forget any pending release for `name`; if nothing is active any more: `lockdown.stop()`, stop the upkeep timer, `trigger.reset()`; call `onChange`; return `true`.
- **Upkeep timer** (every 2 s, only while something is active): if `not activeActions.inSync()` → `activeActions.retry()`; then retry every pending release exactly as step 2–3 above; then recompute the notice.
- **`onBlocked(sighting)`** → call `onDistractionBlocked(sighting)` on every action in `all` that is active and has it (each in `pcall`).
- **Notice**: the non-empty parts of `{ (not activeActions.inSync()) and "The pending block could not be saved. Retrying while distractions stay blocked." or nil, lockdown.notice() }` joined by a space, or `nil`. Send it to `setNotice` of every active action that has it, only when it differs from the last one sent. Recompute when lockdown calls `onNotice` and on every upkeep tick.
- **`engine.start()`**: for each name in `activeActions.names()`: not in `all` → `activeActions.deactivate(name)`; has `resume` → `pcall(action.resume, releaseFor(name))`, and if that raises treat it like a failed `activate` above; no `resume` → call `releaseFor(name)()`. If anything is still active, start lockdown and upkeep as in `fire`. Then start watching, as the original `startPolling`/`updatePolling` do: `engine.pollTimer = hs.timer.new(1, engine.poll)` runs only while Dia is the frontmost app, driven by an `hs.application.watcher`; when another app comes to the front, or Dia quits, stop the timer and call `trigger.observe(nil, now)`. Call `onChange`.
- **`engine.pause()`** (sleep, lock, session resign, screen change): `trigger.observe(nil, now)`, and call `stop()` on every loaded action that is **not** active and has `stop` (this closes an open preview).
- **`engine.wake()`** (unlock, wake, session active): if anything is active → `lockdown.start(onBlocked, onNotice)` and `lockdown.check(true)`.
- **`engine.stop()`** (shutdown or reload): stop the poll timer, the app watcher and the upkeep timer, `lockdown.stop()`, and call `stop()` on every loaded action that has it. Saved state is left alone, and `release` is never called here.
- **`engine.status()`** → `{ trigger = name, enabled = {names}, active = {names}, lockedDown = boolean }`.

### 1.8 `main.lua`

What Hammerspoon loads. Keep it short and readable top to bottom: it is the map of the whole project. Replace the old contents entirely.

```lua
-- Focus: read config.lua, pick the trigger, switch on the actions.
local options = ...        -- tests pass { config = …, settings = …, activityView = … }
options = type(options) == "table" and options or {}
local root = debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$") or "."

local TRIGGERS = { "immediate_trigger", "grace_trigger" }
local ACTIONS  = { "remove_distraction", "lock_input_temporarily", "require_five_question_plan", "require_progress_proof" }
```

Then, in this order:

1. Publish `focus = { debug = false }` and `diaFolder = focus` (globals). `log(fmt, ...)` prints `[focus] …` when `focus.debug` is true.
2. **Apply `config.lua` on save** (only when the config comes from the file, that is `options.config == nil`): `focus.configWatcher = hs.pathwatcher.new(root, function(paths) … end):start()`; when any reported path equals `root .. "/config.lua"`, call `hs.reload()` once. Install this **before** validating, so a broken config that Kevin then fixes applies by itself.
3. Load the config: `options.config`, or `dofile(root .. "/config.lua")`. Validate with `trigger/config_check.lua` and the two lists above. If loading or validating fails: `hs.alert.show(message, 8)`, then `error(message, 0)`. (A syntax error in `config.lua` is reported as `Focus config: ` followed by Lua's message.)
4. Build: `settings = options.settings or hs.settings`; `distractions` from `config.rules`; `memory` for the trigger backed by `focus.graceUsed.v1` in `settings` (both calls in `pcall`); the trigger from `trigger/<config.trigger>.lua` called with `memory`; `activeActions` with `settings`; `lockdown` with `distractions` and `trigger/input_guard.lua`.
5. Load the actions. For each name in `ACTIONS` that is switched on in config **or** is in `activeActions.names()`: `pcall(dofile, root .. "/action_" .. name .. "/action.lua")`, then call the factory in `pcall` with `host = { distractions = distractions, inputGuard = inputGuard, log = log, view = options.activityView }`. If either step fails: print the error and `hs.alert.show("Focus · " .. name .. " could not load.")`, and leave that action out. `all[name] = action`; `enabled` gets it when it is switched on. Actions that are switched off and not active are not loaded.
6. Build the engine and fill in the handle: `focus.config`, `focus.engine`, `focus.trigger`, `focus.actions = all`, `focus.distractions`, and
   - `focus.status()` prints `engine.status()` in one readable line and returns it;
   - `focus.fire(url)` builds a sighting for `url` (it must match a rule, otherwise print why and return `false`; `browser = "dia"`, `pid` of Dia if running, `tabID = nil`) and returns `engine.fire(sighting)`. It has real consequences, as `diaFolder.fire` had;
   - `focus.preview()` and `focus.testOpen()` return the proof action's `preview()`, or `false` when `require_progress_proof` is not loaded;
   - `focus.test()` and `focus.testLive(delay)` load `trigger/tests/console.lua` lazily and run it. Move the original console self-tests from `blocker.lua` (`M.test`, `M.testLive`) into that file as `return function(focus) … end` returning `{ test = …, testLive = … }`, adjusted to the new names (`focus.distractions.hostOf`, `focus.engine.pollTimer`, and so on).
7. Test controls, only when `require_progress_proof` is loaded: the hotkeys ⌃⌥⌘F and ⌃⌥⌘T and the menu-bar item, created exactly as the original `blocker.lua` creates them (same title `Focus Test`, same item title and tooltips, same `pcall` guards), calling `focus.preview()`. Keep them on `focus.previewHotkey`, `focus.testUIHotkey`, `focus.testUIMenu`. Phase 3 extends this menu, so keep its construction in one small local function.
8. Power and screen watchers as in the original (`focus.powerWatcher`, `focus.screenWatcher`): the sleep/lock/resign events and any screen change call `engine.pause()`; unlock/wake/become-active call `engine.wake()`.
9. `hs.shutdownCallback`, chained as in the original: `engine.stop()`, stop the config watcher, delete the hotkeys and the menu, then the previous callback.
10. `engine.start()`, then `return focus`.

Gone from this file: `options.action`, `ACTION`, the `specific`/`dia` switch, the `legacy` routing, `legacyProofKey`, and the view `assert`s (the proof action validates its own view).

## 2. Tests (`trigger/tests/`, all with fake `hs`)

Follow the style of the original tests (`/tmp/focus-backup-604674ce/original/focus/specific_block/tests/`): plain Lua, fakes in a table, `assert` or a small `check` helper, one `PASS …` line at the end. Load modules with `loadfile(path, "t", env)` and an `env` that supplies the fake `hs`.

| File | Must prove |
| --- | --- |
| `config_check.lua` | The real `config.lua` passes. Each row of the 1.1 table raises its exact message. A known action that is left out counts as off. An empty `rules` list passes. |
| `triggers.lua` | `immediate_trigger`: `true` on a sighting, `false` on `nil`. `grace_trigger`: time adds up across different sites and across separate visits; `nil` pauses without losing the total; an `unconfirmed()` stretch is not counted; nothing at 419 s of use, fires at 420 s, and keeps returning `true` on each sighting until `reset()`; `reset()` returns the total to zero and saves zero; a new trigger over the same `memory` continues from the saved total; saved values that are negative, NaN, not numbers, or larger than the allowance are ignored or capped; `memory.save` is called no more than once per 5 s of use (plus at firing and at reset); the returned table has no numeric field and passing a number as the argument changes nothing. |
| `active_actions.lua` | Round trip through fake settings; a new store over the same fake settings sees the same names; a failed write on `activate` stays active and `retry()` later saves it; a failed write on `deactivate` returns `false` and stays active; malformed stored values are ignored; an empty list clears the key; the string `specific_block` appears nowhere in the module. |
| `distractions.lua` | `hostOf`, `matches`, `findRule` (the cases from the original `M.test`); `look()` returns each status for: another app in front, a listed tab, an unlisted tab, a non-web URL, a timeout (`-1712`), another read error (printed once), the frontmost app changing mid-read; `lookAt` for Dia, Safari and another app; `closeAllDiaTabs` targets only listed tabs and honours `closeTab = false`; `remove` routes by browser; `hs.application.get` is never called (nothing looks for Blob). |
| `lockdown.lua` | A listed Dia tab is removed and `onBlocked(sighting)` fires; a listed Safari tab is blanked; an unreadable browser blocks input to it, alerts once per pid, and calls `onBlocked(nil)`; an unlisted tab clears the block; **with Blob (`cloud.blob.desktop`) in front nothing is looked at, blocked, minimised or redirected**; input to an unrelated app passes; `flagsChanged` always passes; an unhealthy tap is replaced by the upkeep timer; `notice()` reports, `onNotice` fires on change only, and both clear; `start` twice creates one watcher and one tap; `stop()` stops everything. |
| `engine.lua` | With fake actions and a fake trigger: `fire` runs the switched-on actions in order; an action that releases at once is not active afterwards, causes no lockdown, and the trigger is `reset`; one that holds causes lockdown, and during it `trigger.observe` is never called; `release()` ends the lockdown, clears the store, resets the trigger, calls `onChange`, and is idempotent; when the store cannot save, `release()` returns `false`, the action stays active, and the upkeep timer completes the release once saving works; a saved active action is resumed by `start()` even though it is not in `enabled`; a saved name that is not loaded is dropped; an action without `resume` is released by `start()`; an action whose `activate` or `resume` raises is released and alerted; `poll` and `fire` do nothing while an action is previewing, and `poll` then calls `observe(nil, …)`; an `"unconfirmed"` look calls `trigger.unconfirmed()`; notices reach `setNotice` only on change; `pause` stops a previewing inactive action and never an active one; `stop` never calls `release`. |
| `main.lua` | Load `main.lua` through an `env` whose `dofile` returns **fake action factories** for `action_*/action.lua` paths and loads everything else for real. Prove: an invalid `options.config` alerts and raises the 1.1 message; with the config from the file, a path watcher is created on the root, and reporting `root/config.lua` calls `hs.reload` once while other paths do not; with `options.config`, no watcher is created; only switched-on actions are loaded, plus a switched-off action that the fake settings say is active (it is in `focus.actions` but is not activated by `fire`); an action whose file or factory raises is left out with an alert and the rest still load; `host` carries `distractions`, `inputGuard`, `log`, `view`; the hotkeys and menu exist only when `require_progress_proof` is loaded, and they call its `preview`; with `grace_trigger`, polling a listed tab fires after 420 s of use and not before, and `focus.graceUsed.v1` is written to the fake settings; with `immediate_trigger`, the first poll fires; `focus.fire` with an unlisted URL returns `false`; shutdown stops the engine, the watcher, the hotkeys and the menu. |

`trigger/tests/console.lua` is not a test for this runner (it runs inside Hammerspoon); `run_tests.sh` skips it.

## 3. Acceptance

1. `sh run_tests.sh trigger` passes with all seven suites above. (`trigger/tests/integration.lua.original` is the old test parked for phase 2; the runner ignores it. Leave it alone.)
2. `grep -rn "cloud.blob\|minimizeBlob\|BLOCKED_APPS\|blockedWhileProving\|specific_block\|scratch_pad\|blocker/\|diaFolder" trigger main.lua --include="*.lua"` shows only: tests asserting Blob is left alone, the `diaFolder = focus` alias, and the assertion that `specific_block` is absent.
3. `luac`-style syntax check of every file you wrote: load each with the test runner's `loadfile` in a throwaway test or with `sh run_tests.sh trigger` covering them. `main.lua` and every `trigger/*.lua` must load without syntax errors.
4. You did not launch Hammerspoon, and you edited nothing outside what you own.

## 4. Report back

Reply with: the list of files you wrote; the full output of the last `sh run_tests.sh trigger`; the output of acceptance check 2; every place you deviated from this plan or from `../PLAN.md` and why; anything in another part's contract you found unclear or think will not fit.
