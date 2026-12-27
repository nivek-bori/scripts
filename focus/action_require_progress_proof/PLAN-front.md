# The proof window comes forward only when it should · plan

Read `../PLAN.md` section 0 (ground rules) first. Kevin's Hammerspoon is running this code now: never stop, kill or reload it (`pkill`/`killall` Hammerspoon are forbidden), never touch `config.lua`, `~/.hammerspoon` or Hammerspoon's settings, never send AppleScript to Dia, never run `codex`, do not stage or commit, no reset controls. `rm` here moves files to the Trash; use `/bin/rm` for scratch files. Copy the files you own to `/tmp/focus-front-<random>/before/` before your first edit.

## 1. What Kevin asked for

> figure out why the window is jumping to the front randomly without being requested. fix it so that the window only comes to the front upon trigger activation and when called forward

## 2. Causes (found by the planner)

1. **Unreadable tab → the window is raised every second.** In `trigger/lockdown.lua`, `lockdown.check` handles a tab it could not read (`status ~= "clear"` and `~= "distraction"`, i.e. `"unconfirmed"`: the 1-second AppleScript read of Dia timed out or errored, which happens when Dia is busy, e.g. right after switching to it or on a heavy page) by calling `onBlocked(nil)`. The engine passes that to `action.onDistractionBlocked`, which calls `view.focus()` → `present()` → `hs.focus()`. The check runs on every app activation and every second while Dia is in front, so the panel jumps over Dia repeatedly with nothing blocked.
2. **A reload or restart raises it.** `action.resume` → `startLive` → first `view.render` → `open()` → `present()` plus the 0.8 s re-assert. Kevin's Hammerspoon reloaded at 21:02 with `config.lua` unchanged, and the panel came forward with it.
3. **The window is on every Space** (`canJoinAllSpaces`). When Kevin switches Spaces or leaves a full-screen app and the app he was in has no window there, macOS activates the owner of the frontmost window on that Space, which is often this panel.

## 3. The rule after the fix

The window is **brought forward** (`present`: level, `show()`, `hs.focus()`) only when:

- the action **activates** because the trigger fired (`action.activate` → `startLive`);
- a **listed distraction is actually seen and closed** during the lockdown (`onDistractionBlocked` with a sighting table). This is the trigger catching a distraction again, so it counts as trigger activation;
- it is **called forward**: ⌃⌥⌘F (`toggleWindow`), the menu's Show (`action.show`), a preview (`action.preview`);
- a **capture Kevin started from the panel** hands back (screenshot, camera, upload, Record screen stopping), as today.

Nothing else raises it: not an unreadable tab, a reload, a restart, waking or unlocking the Mac, a notice, a render, a resize, or a timer.

## 4. Changes

### `trigger/lockdown.lua`

In `lockdown.check`, the branch for a tab that could not be read keeps `blockedPID = pid` (input to that browser stays blocked until a read succeeds: fail closed) and the one-time `hs.alert` per pid, and **no longer calls `onBlocked`**. `onBlocked` is called only with a real sighting, after `distractions.remove`. Update the comments.

### `action_require_progress_proof/action.lua`

- `action.onDistractionBlocked(sighting)`: focus the view only when `active` and `type(sighting) == "table"` (defence in depth: a call without a sighting never raises the window).
- `action.resume(release)`: when it starts a session (`startLive(release, RESUME, …)`), that session's **first** render is passed to the view as background: `view.render(snapshot, { background = true })`. Every later render passes no options. `action.activate` and `action.preview` stay foreground. An already-active session on `resume` is unchanged (no render).

### `action_require_progress_proof/view.lua`

- `view.render(snapshot, opts)`: when this render **opens** the window (`previous == nil`) and `opts` is a table with `background == true`, open it **in the background**: set the normal level and `show()` it, but **no** `hs.focus()` and **no** 0.8 s re-assert timer. Not tucked: `view.focus()` later presents it normally, and `toggleWindow` treats it as not showing (Hammerspoon is not frontmost), so ⌃⌥⌘F brings it forward. `opts` is ignored when the window already exists.
- Window behaviour: `{ "moveToActiveSpace", "fullScreenAuxiliary" }` instead of `{ "canJoinAllSpaces", "fullScreenAuxiliary" }`. It then lives on one Space, and moves to the Space Kevin is on whenever it is brought forward. Keep it a normal-level window. (The record timer keeps its own all-Spaces behaviour; do not change `record_timer.lua`.)
- Update the file's header comment to state the rule from section 3.
- Everything else stays: `present()`'s order, captures stepping aside and coming back, `isShowing`, resize with vertical centring, `urlText`, the policy and navigation callbacks; never `hs.application.open`, `launchOrFocus`, `hswindow()` or `floating`.

## 5. Tests

Run `sh run_tests.sh trigger action_require_progress_proof` (and nothing else) while iterating.

| File | Must prove |
| --- | --- |
| `trigger/tests/lockdown.lua` | With Dia in front and its tab unreadable: `onBlocked` is **not** called (on a forced check, on later timed checks, and on an app-activation check), input to Dia is blocked, the alert shows once. A readable listed tab still closes the tab and calls `onBlocked` with the sighting. A clear tab unblocks input. |
| `trigger/tests/integration.lua` | Update any check that expected the proof view to be focused for an unreadable tab: now no focus, input still blocked. Add: a restart with a saved proof opens the view in the background (its first render carries `background = true`, no focus count); ⌃⌥⌘F then brings it forward (`"shown"`); a real listed tab during the lockdown still focuses it. Keep every other section passing. |
| `action_require_progress_proof/tests/action.lua` | `resume` → the first `view.render` gets `{ background = true }`, later renders get no options; `activate` and `preview` renders never carry `background`; `onDistractionBlocked()` (no sighting) does not focus, `onDistractionBlocked({…})` does. |
| `action_require_progress_proof/tests/view.lua` | A background first render: `show()` called, level normal, `hs.focus()` **not** called, no re-assert timer; then `view.focus()` presents with `hs.focus()`. A normal first render still presents and schedules the re-assert. `opts` on an existing window changes nothing. Behaviour labels are `moveToActiveSpace,fullScreenAuxiliary`. |
| `action_require_progress_proof/tests/live_window.lua` | The `resumed` scenario now expects: the panel on screen at CG layer 0, **Hammerspoon not the frontmost app** right after loading and still not 2 s later; then `focus.showProof()` brings it in front. Do not run it (it needs Kevin's Hammerspoon not to be running); the planner runs it. |

**Mutation checks** (do them, restore exactly, and report the outputs): putting `if onBlocked then pcall(onBlocked, nil) end` back in `lockdown.check` must fail `trigger/tests/lockdown.lua`; dropping the `background` option in `action.resume` must fail `tests/action.lua`; calling `hs.focus()` on a background open must fail `tests/view.lua`.

## 6. You own

`trigger/lockdown.lua`, `trigger/tests/lockdown.lua`, `trigger/tests/integration.lua`, `action_require_progress_proof/action.lua`, `action_require_progress_proof/view.lua`, `action_require_progress_proof/tests/action.lua`, `action_require_progress_proof/tests/view.lua`, `action_require_progress_proof/tests/live_window.lua`. Nothing else.

## 7. Acceptance

1. `sh run_tests.sh trigger action_require_progress_proof` passes.
2. `swift action_require_progress_proof/tests/clover.swift` still passes (you do not change the page; this proves it).
3. The three mutation checks fail as described and the files are restored byte for byte (`cmp` against your copies).
4. `grep -n "onBlocked, nil" trigger/lockdown.lua` and `grep -n "canJoinAllSpaces\|floating" action_require_progress_proof/view.lua` print nothing.
5. Only your files changed; nothing staged or committed; your `/tmp` scratch removed.

## 8. Report back

The diffs of `lockdown.lua`, `action.lua` and `view.lua`; the acceptance outputs, including the mutation checks; every deviation and why.
