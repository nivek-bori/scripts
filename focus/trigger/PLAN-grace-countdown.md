# Grace countdown window · plan

Read `../PLAN.md` first: its ground rules (section 0), model and contracts apply here, with the two changes below. Everything from the earlier phases is finished, accepted, and **live**: Kevin's own Hammerspoon is running this code right now.

**Changes to the ground rules for this plan**

- **Never edit, touch or re-save `config.lua`.** Saving it makes Kevin's running Hammerspoon reload, which would load your half-finished code.
- **Kevin's Hammerspoon is running. Never stop it, and never run `pkill -x Hammerspoon` or `killall Hammerspoon`.** The existing `live_smoke.sh` and `live_window.sh` refuse to run while it is up: do not run them and do not change them. The only live run allowed is the view-only check in section 6, which loads one file, binds no hotkeys, creates no menu, and ends only its **own** process by pid.

**You own (may edit):** `trigger/grace_countdown.lua` (new), `trigger/grace_trigger.lua`, `trigger/engine.lua`, `main.lua`, the tests named in section 5, and the two new live-check files in section 6. Everything else is read-only.

## 1. What Kevin asked for

> whenever a rule is detected, add a minimalist countdown in the top right, dragable window, that countdowns until the grace period ends. do everything like the image but remove everything except the timer and the border. keep the padding minimal without getting in way of readability of timer.

The image is at `/tmp/focus-countdown-reference.png`. Look at it before you start. It is a dark timer widget: near-black background, a thin soft-grey rounded border, and large light-weight digits in light grey. Everything else in it (the slider, the presets, "start", the menu dots) is **not** wanted.

So: while a listed site is in front in Dia and `grace_trigger` is the chosen trigger, a small dark window sits in the top-right corner of the screen showing only the time left of the 7-minute allowance, for example `3:42`. It ticks down while the site stays in front. It disappears when the site is no longer in front (the allowance is not being used then), and when the time runs out and the actions start. Kevin can drag it anywhere, and it stays where he put it.

With `immediate_trigger` there is no allowance, so there is no countdown.

## 2. `trigger/grace_trigger.lua`

Add one read-only member. Nothing else changes.

```lua
function trigger.remaining() return math.max(0, GRACE_NS - used) end   -- nanoseconds of the allowance left
```

It must not offer any way to change the duration or the time used.

## 3. `trigger/grace_countdown.lua` (new)

```lua
-- The grace countdown: a small dark window, top right, showing only the time left of the allowance.
```

Returns `function(settings) -> countdown`; `settings` defaults to `hs.settings` and is injectable. It draws with `hs.canvas` (as `action_lock_input_temporarily/action.lua` does), not a webview.

**Look** (constants at the top of the file, named so they are easy to tune):

| Constant | Start with | Notes |
| --- | --- | --- |
| background | `{ hex = "#0A0A0A" }`, alpha 1 | near-black, as in the image |
| border | 1 px, `{ white = 1, alpha = 0.18 }` | thin and soft, as in the image |
| corner radius | 10 | the image's rounded corners, scaled to this size |
| digits font | `"HelveticaNeue-Light"` if `hs.styledtext.validFontName` accepts it, else `hs.styledtext.defaultFonts.system.name` | light weight, and its digits are all the same width, so the text does not jitter |
| digits size | 26 | |
| digits colour | `{ hex = "#D6D6D6" }` | light grey, not pure white |
| padding | 10 horizontal, 4 vertical | "minimal without getting in the way of readability": tune in section 6 |
| margin from the screen corner | 12 | |

The window holds **exactly two canvas elements**: the rounded rectangle (fill and stroke) and the text. No title, label, button, icon, shadow, close control or reset control.

Size the window once, from the measured size of the text `0:00` in that font (`canvas:minimumTextSize` or `hs.drawing.getTextDrawingSize`) plus the padding, rounded up to whole points. The text is centred horizontally and vertically. The size never changes while it counts.

Canvas settings: `:level(hs.canvas.windowLevels.floating)`, `:behavior({ "canJoinAllSpaces", "fullScreenAuxiliary", "ignoresCycle" })`, `:clickActivating(false)` (clicking or dragging it must not take focus from Dia).

**Text.** `seconds = math.ceil(remainingNs / 1e9)`, clamped at 0, shown as `string.format("%d:%02d", seconds // 60, seconds % 60)`: `7:00` at the start, `0:00` at the end.

**Where.** Default: the top-right corner of `hs.screen.mainScreen():frame()` (the frame that excludes the menu bar and Dock), inset by the margin. If a position is saved (below) and the window's centre at that position lies inside some screen's `fullFrame()`, use the saved position instead.

**Dragging.** `canvas:canvasMouseEvents(true, true)` and a `mouseCallback`. On `mouseDown`, remember the offset between `hs.mouse.absolutePosition()` and the window's top-left, and start a `hs.timer.doEvery(1/60, …)` that, on each tick, moves the window (`canvas:topLeft`) to follow the pointer while `hs.mouse.getButtons().left` is true, and ends the drag when it is not. Ending the drag stops that timer and saves the top-left under the settings key `focus.countdownPosition.v1` as `{ x = …, y = … }` (in `pcall`). Use this polling approach, not an `hs.eventtap`: a tap stops working whenever Secure Input is on. A click without movement saves nothing.

**Interface**

| Member | Behaviour |
| --- | --- |
| `countdown.update(remainingNs, running)` | Show the window (create it lazily; reuse it while it exists) with this much time left. When `running` is true, keep counting down by itself from this moment (a `hs.timer.doEvery(0.25, …)` computing from `hs.timer.absoluteTime()`), until the next `update` or `hide`. When false, show the value and hold it. A real `update` ends a preview. Never moves a window the user is dragging or has placed. |
| `countdown.hide()` | Remove the window and stop its timers. Does nothing during a preview. Safe when nothing is showing. |
| `countdown.isShowing()` | True while it is showing for real (not for a preview). |
| `countdown.text()` | The string currently displayed, or `nil` when nothing is showing. For tests and the live check. |
| `countdown.preview(remainingNs)` | Show it counting down from `remainingNs` (default 7 minutes) for 8 seconds, then remove it. During a preview, `hide()` is ignored and `isShowing()` is false. Returns `true`. |
| `countdown.stop()` | Shutdown: remove the window, stop every timer, end any drag or preview. |

Wrap every `hs.canvas` and settings call that can fail in `pcall`; a countdown that cannot be drawn must never break the blocker.

## 4. Wiring

### `trigger/engine.lua`

`parts.countdown` is optional. Add, near the top:

```lua
local countdown = parts.countdown                 -- optional: the grace countdown window
local function hideCountdown() if countdown then pcall(countdown.hide) end end
local function graceLeft()                        -- nil when the trigger has no allowance to show
  if countdown and type(trigger.remaining) == "function" then return trigger.remaining() end
end
```

`engine.poll()` becomes:

```lua
if previewing() then trigger.observe(nil, now()); hideCountdown(); return false end
if lockdown.isActive() then hideCountdown(); return false end
local sighting, status = distractions.look()
if status == "unconfirmed" then
  trigger.unconfirmed()
  local left = graceLeft()                        -- the stretch is not counted, so hold the display
  if left and countdown.isShowing() then pcall(countdown.update, left, false) end
  return false
end
if trigger.observe(sighting, now()) and sighting then return engine.fire(sighting) end
local left = sighting and graceLeft()
if left then pcall(countdown.update, left, true) else hideCountdown() end
return false
```

Also call `hideCountdown()`: at the start of `engine.fire` (after the preview check); in `updatePolling` when Dia is not in front; in the `terminated` branch; in `engine.pause()`. In `engine.stop()` call `countdown.stop()` (in `pcall`) when there is a countdown.

Nothing else in the engine changes. In particular the countdown never affects when the trigger fires.

### `main.lua`

- After the trigger is built: `local countdown = type(trigger.remaining) == "function" and dofile(root .. "/trigger/grace_countdown.lua")(settings) or nil`, in `pcall`; if it fails, print the error and carry on without a countdown. Pass `countdown = countdown` in the engine's `parts`. Publish `focus.countdown = countdown`.
- `function focus.previewCountdown()`: returns `false` when there is no countdown, otherwise `countdown.preview(trigger.remaining())`.
- Menu (section 7 of the file): when there is a countdown, add the item `{ title = "Test grace countdown", fn = focus.previewCountdown }` as the last item in both the idle and the live menu. Create the menu when the proof action is loaded **or** there is a countdown; when the proof action is not loaded, the menu holds only the countdown item and is titled `Focus Test`. The hotkeys ⌃⌥⌘F and ⌃⌥⌘T stay exactly as they are (proof action only). Add no new hotkey.

## 5. Tests (fake `hs`, as in the existing suites)

| File | Must prove |
| --- | --- |
| `trigger/tests/triggers.lua` | `remaining()` starts at 7 minutes, falls as time is used, never goes below zero, returns to 7 minutes after `reset()`, and restores correctly from `memory`. `immediate_trigger` has no `remaining`. The existing checks still pass (the returned table still has no numeric field). |
| `trigger/tests/grace_countdown.lua` (new) | With a fake canvas, screen, mouse, timers and settings: `update` creates one window with exactly two elements at the default top-right position; the text is `7:00` for 420 s, `6:59` for 419.2 s, `0:01` for 0.4 s, `0:00` for 0 and for negative values; a running update ticks down by itself with the fake clock and stops at `0:00`; a held update does not tick; a second `update` reuses the window and does not move it; `hide` removes it and stops the timer; dragging moves it with the pointer, ends when the button is released, and saves the position; a click without movement saves nothing; a saved position is used on the next show; a saved position that is off every screen falls back to the default; `preview` shows for 8 s and removes itself, ignores `hide`, reports `isShowing()` false, and is replaced by a real `update`; `stop` cleans everything up; a canvas that cannot be created makes `update` do nothing without raising; no `hs.eventtap` is used. |
| `trigger/tests/engine.lua` | With a fake countdown and a fake trigger that has `remaining`: a sighting during grace calls `update(remaining, true)`; a clear look hides; an unconfirmed look holds (`update(remaining, false)`) only when it is showing; firing hides; nothing is shown during a lockdown or a preview; `pause`, Dia leaving the front and Dia quitting hide; `stop` calls `countdown.stop`; with a trigger that has no `remaining`, the countdown is never touched; without `parts.countdown` everything behaves as before. |
| `trigger/tests/main.lua` | With `grace_trigger` a countdown is created, passed to the engine, and `focus.previewCountdown()` calls its `preview` with the time left; with `immediate_trigger` none is created and `focus.previewCountdown()` returns `false`; the menu has `Test grace countdown` as its last item when there is a countdown (idle and live), and not otherwise; with the proof action off and `grace_trigger` on, the menu exists with only that item and no hotkeys are bound; shutdown stops the countdown. |
| `trigger/tests/integration.lua` | In the grace section: after 60 s on a listed site the countdown shows `6:00`; leaving the site hides it and coming back shows the same time left; it is hidden once the trigger fires and throughout the lockdown; after the proof is released and a listed site is in front again it shows `7:00`. In the immediate-trigger section: `focus.countdown` is `nil`. |

Run `sh run_tests.sh trigger` while iterating and `sh run_tests.sh` once at the end.

## 6. Live check of the look (view-only, required)

The unit tests cannot judge the look. Add `trigger/tests/live_countdown.sh` and `trigger/tests/live_countdown.lua`. They run a **second, throwaway Hammerspoon** beside Kevin's running one. It loads only `trigger/grace_countdown.lua`: no `main.lua`, no hotkeys, no menu, no settings, no AppleScript.

Kevin is using this Mac. Run the script **at most four times in total**, each under 15 seconds. Do not move his pointer or post any key or mouse events.

`live_countdown.sh`:

1. `root` and a private `mktemp -d /tmp/focus-live-XXXXXX` directory, as in `live_smoke.sh`. Save the list of Hammerspoon pids before starting: `pgrep -x Hammerspoon | sort > "$dir/before"` (it may be empty or not).
2. Write an `init.lua` there that sets `FOCUS_LIVE_DIR` and `FOCUS_ROOT` and `dofile`s `live_countdown.lua`, then run `open -g -n -a /Applications/Hammerspoon.app --args -MJConfigFile "$dir/init.lua"`.
3. Find the new process: poll `pgrep -x Hammerspoon | sort > "$dir/after"` and take `comm -13 "$dir/before" "$dir/after"` until it yields exactly one pid (up to 5 seconds). **That pid is the only process this script may ever signal.** Never signal a pid from `before`, and never use `pkill` or `killall`.
4. Wait up to 5 seconds for a `SENTINEL pid=<n>` line in the log whose pid equals the one found. If it does not appear, `kill` that one pid and exit 1.
5. Wait up to 20 seconds for `EXIT`, print the log, `kill` that one pid if it is still alive, remove the directory, and exit non-zero if the log has a `FAIL` or `ERROR` line or no `EXIT`. Afterwards check that every pid in `before` is still running, and say so.

`live_countdown.lua` (inside the throwaway Hammerspoon):

1. First line of the log: `SENTINEL pid=` followed by `hs.processInfo.processID`. Then `hs.closeConsole()`. Everything else in `xpcall`; errors are logged as `ERROR …`; a 15-second watchdog; always end with `EXIT` and `os.exit()`.
2. Build the countdown with an **in-memory fake settings table** passed to the factory (the real settings are not touched) and call `update(300 * 1e9, true)`.
3. After 1.2 s, log `PASS`/`FAIL` for:
   - **One small window, top right.** In `hs.window.list()`, exactly one entry has `kCGWindowOwnerPID` equal to this process's pid and a layer above 0. Its right edge is within 12 points of the main screen frame's right edge, and its top within 12 points of the frame's top. It is at most 110 wide and 50 high. Log its bounds.
   - **It is counting.** `countdown.text()` is `6:59` or `4:58`.
   - **Snapshot.** Save `hs.window.snapshotForID(<its kCGWindowNumber>)` as a PNG and copy it to `/tmp/focus-countdown.png`.
4. Then `update(120 * 1e9, false)`; 1.2 s later `countdown.text()` is still `2:00`.
5. Then `hide()`; 0.4 s later no such window is listed.
6. Then put `{ x = 240, y = 180 }` under `focus.countdownPosition.v1` in the fake settings, `update(60 * 1e9, false)`; 0.4 s later the window's top-left is at 240, 180 and the text is `1:00`. `hide()`, then `EXIT`.

**Then look at `/tmp/focus-countdown.png` next to `/tmp/focus-countdown-reference.png` yourself** and tune the constants in section 3 until it reads as the same widget with everything but the timer and border removed: near-black background, thin soft border with rounded corners, light-weight light-grey digits, comfortably readable, with as little padding as still looks deliberate (the digits must not touch or crowd the border). Leave the final `/tmp/focus-countdown.png` in place for the planner and say what you changed from the starting values.

Dragging is not exercised live (it would mean moving Kevin's pointer); it is covered by the unit tests only. Say so in your report.

## 7. Acceptance

1. `sh run_tests.sh` passes, including the new `trigger/tests/grace_countdown.lua`.
2. `grep -n "eventtap\|webview" trigger/grace_countdown.lua` prints nothing.
3. The live check passes, and the snapshot looks right to you.
4. Every Hammerspoon pid that was running before your live runs is still running (`pgrep -x Hammerspoon`), no `/tmp/focus-live-*` directory is left, and `config.lua` is untouched (`stat -f %m config.lua` is the same before and after your work; record it at the start).
5. You edited only the files this plan allows, and staged or committed nothing.

## 8. Report back

Reply with: the full `trigger/grace_countdown.lua`; the diffs of `trigger/engine.lua`, `trigger/grace_trigger.lua` and `main.lua`; the output of `sh run_tests.sh`; the log of each live run; what you see in the final `/tmp/focus-countdown.png` and the constants you ended with; the acceptance checks; every deviation from this plan and why; anything you could not verify.
