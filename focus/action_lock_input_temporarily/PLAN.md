# lock_input_temporarily · plan

Read `../PLAN.md` first: its ground rules, model and contracts apply here. This is phase 1, done by the same helper as `../action_remove_distraction/PLAN.md` and `../action_require_five_question_plan/PLAN.md`.

**You own:** this folder. **Original:** `/tmp/focus-backup-604674ce/original/focus/blocker/timed_action.lua` (`action.lua` here currently holds that old code).

Kevin asked to keep this older action as a folder, **switched off by default** (`config.lua` already has `lock_input_temporarily = false`). It is only loaded when he switches it on.

## What it does

When the trigger fires: lock the keyboard and mouse for 90 seconds and show the "Other things to do" panel with a countdown. The action is active for those 90 seconds and releases when the countdown ends.

## `action.lua`

Keep the file as it is (the overlay drawing, `showOverlays`, `setCountdown`, `startInputTap`, `refresh`, `startLock`, `showLock`) and change only this:

1. First line: `-- Lock the keyboard and mouse for 90 seconds and show other things to do.`
2. `local LOCK_SECONDS = 90` near the top replaces `M.PAUSE_DURATION`.
3. Signature `return function(host)`. `guard` becomes `host.inputGuard`. `M` and `dia` are gone. `action.name = "lock_input_temporarily"`.
4. The session ends in two different ways, so split the original `action.stop`:
   - a private `tearDown()`: the original body (stop the tap and timer, delete both canvases, clear `active`);
   - a private `finish()`: remember whether the session being ended is a live one (`not session.preview`) and its `session.release`, call `tearDown()`, then call that `release` if there was one. Use `finish()` where the original calls `action.stop()` **from inside** (`refresh` when the countdown reaches zero, and `refresh` when the tap is no longer healthy);
   - the public `action.stop()` (Hammerspoon shutting down) is `tearDown()` only. It **never** calls `release`.
5. `action.activate(_sighting, release)`: call `showLock(LOCK_SECONDS, false)`. When it started, store `release` on the session (`active.release = release`) and return `true`. When it did not start (Secure Input is on, no screen, the overlay could not be drawn, the tap could not start, or a live lock is already running), call `release()` at once and return `false`: an action that could not start must not hold a lockdown.
6. `action.resume(release)`: the same as `activate` (the lock starts over with the full 90 seconds).
7. `action.onMatch` is removed. The old call to `dia.onMatch` is not replaced: closing the tab is `remove_distraction`'s job, and the trigger's lockdown removes listed tabs while this action is active anyway.
8. `action.preview(duration)` stays (default 12 seconds, no input lock). Add `action.isPreviewing()` → `active ~= nil and active.preview == true`.
9. Log prefix `[focus]`.

Inside `startLock`, the line `if active and not active.preview then return false end` stays, and `action.stop()` there (which ends a preview before a live lock starts) becomes `tearDown()`.

## `tests/action.lua` (fake `hs` with a controllable clock, fake canvases, fake `host.inputGuard`)

- `activate` draws both canvases, starts the input tap through `host.inputGuard.start`, returns `true`, and does not call `release`.
- While the clock is short of 90 seconds, ticks of the 0.2 s timer update the countdown and `release` is not called. At 90 seconds the canvases are deleted, the tap is stopped, and `release` is called exactly once.
- An unhealthy tap ends the lock, shows the alert, and calls `release` once.
- When `host.inputGuard.start` fails, or Secure Input is on, or there is no screen: `activate` returns `false` and `release` is called once.
- `stop()` during a live lock tears everything down and does **not** call `release`.
- `resume` behaves like `activate`.
- `preview()` starts no tap; `isPreviewing()` is true during it and false after; a live `activate` during a preview replaces the preview.
- `activate` while a live lock is running returns `false`, calls the second `release` at once, and leaves the first lock running.

## Acceptance

`sh run_tests.sh action_lock_input_temporarily` passes. `grep -n "PAUSE_DURATION\|dia\.\|diaFolder" action_lock_input_temporarily/action.lua` prints nothing.
