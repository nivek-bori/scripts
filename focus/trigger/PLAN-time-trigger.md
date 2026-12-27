# The time trigger and its wiring · plan

Read `../PLAN.md` first (ground rules in section 0; the model; the contracts in section 4), then `../action_record_20_minute_meditation/PLAN.md` (the feature this trigger is for: what Kevin asked, how it works, and the action's contract in 3.3).

**You own (may edit):** `trigger/time_trigger.lua` (new), `trigger/engine.lua`, `trigger/config_check.lua`, `main.lua`, `config.lua` (**last**, as section 7 says), and the tests named in section 6 plus the new live-check files in section 6. **Not** `action_record_20_minute_meditation/` (another helper is building the action right now; you build against its contract and use a fake action in your tests), and nothing else.

No Hammerspoon is running on this Mac right now. Do not start one except as section 6's live check says. Never stop one you did not start (`pkill`/`killall` are off limits).

## 1. What changes

Today there is one trigger: the distraction trigger chosen by `config.trigger` (`immediate_trigger` or `grace_trigger`), which starts the actions switched on in `config.actions`. This adds a second, independent trigger on a clock:

- `time_trigger` fires once on each chosen day at a set time (Kevin: 2:45 PM every weekday), or, when the Mac was asleep or Hammerspoon was not running at that time, as soon after as both are awake **that same day**. A day that passes entirely without the Mac awake is skipped.
- It starts exactly one action, `record_20_minute_meditation`, and nothing else. The distraction trigger and its actions are unchanged.
- While that action is active, the lockdown keeps listed sites blocked, as for every active action (`../PLAN.md` section 3).

## 2. `config.lua` (section 7, last)

Add, after `actions` and before `shortcuts`:

```lua
  -- Also on a clock: at this time on these days, start this action and nothing else.
  -- If the Mac is asleep or Hammerspoon is off then, it starts as soon as both are back that day.
  time_trigger = {
    on = true,
    at = "14:45",                              -- 24-hour clock
    days = "weekdays",                         -- "weekdays" or "every day"
    action = "record_20_minute_meditation",    -- record a 20-minute meditation; checked on this Mac
  },
```

and in `shortcuts`, after `test_proof_window`:

```lua
    test_meditation_check = { "ctrl", "alt", "cmd", "m" },
```

(None of Kevin's Karabiner rules touch M; see `PLAN-shortcuts.md` section 1.) Change nothing else. `record_20_minute_meditation` is **not** added to `actions`: a known action left out of `actions` is off for the distraction trigger.

## 3. `trigger/config_check.lua`

- `time_trigger` becomes a fourth optional top-level key. `known.actions` gains `record_20_minute_meditation` (from `main.lua`); `known.shortcuts` gains `test_meditation_check`.
- When `config.time_trigger` is present, check it after `actions` and before `shortcuts`, with the existing `fail` (messages after `Focus config: `), in this order:

| Problem | Message |
| --- | --- |
| not a table | `time_trigger must look like { on = true, at = "14:45", days = "weekdays", action = "record_20_minute_meditation" }.` |
| a key other than `on`, `at`, `days`, `action` | `unknown time_trigger setting "<key>".` |
| `on` not `true`/`false` | `time_trigger.on must be true or false.` |
| `at` not `"HH:MM"` with HH 00–23 and MM 00–59 (two digits each) | `time_trigger.at must be a 24-hour time like "14:45".` |
| `days` not `"weekdays"` or `"every day"` | `time_trigger.days must be "weekdays" or "every day".` |
| `action` not a known action name | `time_trigger.action must be one of: <actions>.` |

- The existing "turn on at least one action" rule stays about `config.actions` only. Absent `time_trigger` is valid and means no clock.

## 4. `trigger/time_trigger.lua` (new)

```lua
-- Fires once a day at a set time on the chosen days, or as soon after as the Mac is awake that day.
```

Returns `function(schedule, memory) -> clock`. `schedule` is `config.time_trigger`. `memory = { load = fn -> string|nil, save = fn(string) }` keeps the last day it fired, as `"YYYY-MM-DD"`. No Hammerspoon calls inside; the engine passes the time as an `os.date("*t")`-style table, so it is trivially testable.

| Member | Behaviour |
| --- | --- |
| `clock.name` | `"time_trigger"` |
| `clock.action` | `schedule.action` |
| `clock.due(t) -> boolean` | True when `t` is a chosen day (`weekdays`: `t.wday` 2–6, where 1 is Sunday; `every day`: any), `t.hour * 60 + t.min` is at or after `at`, and the day of `t` is not the day last fired. |
| `clock.fired(t)` | Remember the day of `t` as fired, through `memory.save`. |
| `clock.next(t) -> string` | When it will next fire, for status lines: `"today at 2:45 PM"`, `"tomorrow at 2:45 PM"`, or `"Monday at 2:45 PM"` (12-hour, no leading zero); `"done for today, next Monday at 2:45 PM"` when it already fired today. |

The day is `string.format("%04d-%02d-%02d", t.year, t.month, t.day)`. A malformed value from `memory.load` counts as never fired.

## 5. Wiring

### 5.1 `trigger/engine.lua`

New optional parts: `parts.clock` (the time trigger, or `nil`) and `parts.clockAction` (the loaded action it starts, or `nil`). Nothing changes when `parts.clock` is `nil`.

1. **Firing a list.** Factor the body of `engine.fire` into a local `start(list, sighting, origin)` that does what `fire` does now for `list` (activate each action not already active, call `onDistractionBlocked` on those already active, then lock down if anything is active). `engine.fire(sighting)` keeps its preview check and countdown hiding and calls `start(enabled, sighting, "distraction")`.
2. **The clock.** `engine.checkClock()`:
   - returns `false` when there is no clock, no `clockAction`, or any action is previewing (it does **not** mark the day fired, so it fires once the preview closes);
   - `local t = os.date("*t")`; if `clock.due(t)`: `clock.fired(t)` first, then `start({ clockAction }, nil, "clock")`, and return `true`;
   - otherwise return `false`.
   `engine.start()` calls it once at the end, starts `engine.clockTimer = hs.timer.doEvery(30, …)` calling it (in `pcall`, printing errors with the `[focus]` prefix), and `engine.wake()` calls it. `engine.stop()` stops the timer.
3. **Whose allowance is refilled.** Today, when the last active action is released, `allReleased()` calls `trigger.reset()`, which refills the grace allowance. Completing the meditation must not do that. Keep an origin per active action name: `"distraction"` when `start` activated it for `fire`, `"clock"` when for `checkClock`. After a restart, actions resumed in `engine.start()` get `"clock"` when their name equals `clock.action` and `"distraction"` otherwise. When the last active action is released, call `trigger.reset()` only when at least one action released since the previous reset had origin `"distraction"`, or when `fire` ran with nothing left active (as now, for `remove_distraction` alone). Otherwise only stop the lockdown and the upkeep timer.
4. **Status.** `engine.status()` gains `clock = clock and clock.next(os.date("*t")) or nil`.

### 5.2 `main.lua`

- `ACTIONS` gains `"record_20_minute_meditation"` at the end. `SHORTCUTS` gains `"test_meditation_check"`.
- After the distraction trigger: when `config.time_trigger` exists and `on` is `true`, build the clock from `trigger/time_trigger.lua` with a memory backed by `focus.timeTrigger.lastDay.v1` in `settings` (calls in `pcall`).
- **Loading actions.** An action is loaded when it is switched on in `actions`, **or** it is the clock's action, **or** it is still active from before. It goes into `enabled` only when switched on in `actions`. The clock's action is passed to the engine as `clockAction`.
- **Hosts.** Every host gains `settings = settings`. `host.view` becomes `options.views and options.views[name]`, and for `require_progress_proof` only, `options.activityView` when that is given (tests rely on it). The meditation action's host gets `showShortcut = label(shortcuts.test_meditation_check)` when that shortcut is set, as the proof action gets its own.
- **Console.** `focus.clock = clock`. `focus.previewMeditation()` returns the meditation action's `preview()`, or `false` when it is not loaded. `focus.fireClock()` starts the clock's action now, as if the time had come (real consequences, like `focus.fire`), without marking the day; `false` when there is no clock. `focus.status()` prints the clock line too.
- **Shortcut.** `test_meditation_check` runs `focus.previewMeditation()`, bound only when the meditation action is loaded, through the existing loop.
- **Menu.** The menu is created when the proof action, the countdown, or the meditation action is there. Build it each time it opens, in this order:
  - while the proof is live: `Show Focus proof`;
  - while the meditation is live: `Show <action.panelName>` (`Show Meditation check`), calling its `show()`;
  - `Test Focus proof UI` (disabled while the proof is live), when the proof action is loaded;
  - `Test meditation check` (disabled while the meditation is live), when the meditation action is loaded, calling `focus.previewMeditation()`;
  - `Test grace countdown`, when there is a countdown.
  Title and tooltip: while the proof is live, `Focus proof` and its tooltip as now; otherwise while the meditation is live, `action.menuTitle` (`Meditation due`) and `action.menuTooltip`; otherwise `Focus Test` and the existing tooltip. "Live" for the meditation uses the same rule as `proofIsLive()`: the action says `isActive()` **and** `activeActions.isActive("record_20_minute_meditation")`.
- **Shutdown** stops the clock timer through `engine.stop()`; nothing else new.

## 6. Tests

All with fake `hs` and a **fake meditation action** (a table with the members of `../action_record_20_minute_meditation/PLAN.md` 3.3) injected through `env.dofile` for `action_record_20_minute_meditation/action.lua`, so your suites do not depend on the other helper's files.

| File | Must prove |
| --- | --- |
| `trigger/tests/time_trigger.lua` (new) | `due`: Monday to Friday at 14:44 false, 14:45 true, 23:59 true; Saturday and Sunday false with `weekdays`, true with `every day`; false again once `fired` that day; true the next weekday; a malformed saved day counts as never fired. `fired` saves the day. `next` gives each of its four forms. No Hammerspoon use (`hs = nil`). |
| `trigger/tests/config_check.lua` | Absent `time_trigger` passes; the section 2 table passes; each row of the section 3 table raises its exact message; `test_meditation_check` is a known shortcut; the real `config.lua` passes before and after section 7. |
| `trigger/tests/engine.lua` | With a fake clock: `checkClock` starts only the clock action, marks the day before starting it, does nothing while previewing (and does not mark), is called at `start`, every 30 s and on `wake`; a clock action already active gets `onDistractionBlocked` and nothing new starts; the lockdown holds while it is active; releasing it does **not** call `trigger.reset()`; releasing a distraction-started action still does; with both active, releasing the clock action first then the distraction action resets once; after a restart a resumed clock action keeps origin `"clock"`; `stop` stops the timer; without a clock nothing changes. |
| `trigger/tests/main.lua` | With `time_trigger.on = true` the clock is built and the meditation action is loaded but not in `enabled`; with `on = false` or absent neither; a saved active meditation is loaded even with the clock off; `focus.timeTrigger.lastDay.v1` is the key used; hosts carry `settings`; the meditation host gets `showShortcut = "⌃⌥⌘M"` and the proof host keeps `⌃⌥⌘P`; `options.views` reaches each action and `options.activityView` only the proof action; ⌃⌥⌘M is bound and runs the meditation preview; the menu items, their order, enabled states, title and tooltip in each state (idle; proof live; meditation live; both live); `focus.fireClock()` starts the meditation without marking the day; `focus.status()` includes the clock. |
| `trigger/tests/integration.lua` | A new section with the fake meditation action and a controllable `os.date`: at 14:44 on a Tuesday nothing; at 14:45 the meditation starts, the lockdown is on, a listed Dia tab is blocked and Blob is not; another check at 14:46 starts nothing new; the fake action releasing ends the lockdown and leaves the grace allowance where it was; on Wednesday at 14:45 it starts again; Hammerspoon "starting" at 16:10 on a weekday that has not fired starts it at once; starting the next morning does not start yesterday's. All existing sections still pass. |
| `trigger/tests/live_clock.sh`, `live_clock.lua` (new) | An isolated live check modelled on `live_smoke.sh`/`.lua` (read them first): refuses to run when a Hammerspoon is running; throwaway config via `-MJConfigFile`; in-memory settings; fake AppleScript, URL opening and event tap; **the meditation action replaced by a fake** through a wrapped `dofile` (the real one may not exist yet); `os.date` wrapped so the first call sees Tuesday 14:44 and later calls Tuesday 14:45. It loads `main.lua` with `options.config`, logs `PASS`/`FAIL` for: nothing started at load; `focus.engine.checkClock()` started the fake meditation and saved the day; the lockdown is on; the menu title is `Meditation due`; ⌃⌥⌘M was bound (check `focus.hotkeys`); then `EXIT`. Run it once (twice if you fix something). It ends its throwaway process only by its own pid, from its `SENTINEL pid=<n>` line. |

Run `sh run_tests.sh trigger` while iterating and `sh run_tests.sh` once at the end (the other helper's folder may have failing or missing tests while it works; report what you see there but do not touch it).

## 7. `config.lua`, last

Only when sections 3 to 6 are done and `sh run_tests.sh trigger` passes: make the section 2 edit, then run `sh run_tests.sh trigger` once more. (No Hammerspoon is running, so the save reloads nothing; if one is running by then, saving reloads it onto finished code, which is intended.)

## 8. Acceptance

1. `sh run_tests.sh trigger` passes.
2. The live clock check passes, or is reported as skipped because a Hammerspoon was running.
3. `config.lua` holds the section 2 additions and nothing else changed in it.
4. You edited only the files this plan allows, staged or committed nothing, and left no `/tmp/focus-live-*` directory.

## 9. Report back

Reply with: the full `trigger/time_trigger.lua`; the diffs of `trigger/engine.lua`, `trigger/config_check.lua`, `main.lua` and `config.lua`; the output of `sh run_tests.sh trigger` and of the whole `sh run_tests.sh`; the live-check log; every deviation from this plan and why; anything in the action's contract (`../action_record_20_minute_meditation/PLAN.md` 3.3) you found unclear or think will not fit.
