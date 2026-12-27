# Integration and acceptance · plan (phase 2)

Read `../PLAN.md` first, then the phase 1 plans, because you are checking their work against them: `PLAN.md` in this folder, `../action_require_progress_proof/PLAN-contract.md`, and the `PLAN.md` of the three other action folders. Phase 1 is finished when you start: the trigger, `main.lua` and the four actions were each written by a different helper against the contracts in `../PLAN.md` section 4, and have never run together.

**Your job:** make them run together, prove it with an end-to-end test, and run the acceptance checks for the whole restructure.

**You own:** `trigger/tests/integration.lua`, `trigger/tests/live_smoke.sh`, `trigger/tests/live_smoke.lua`. You may also make **small fixes anywhere** when two parts disagree about a contract. For each one, fix the side that departs from `../PLAN.md`, keep its own tests passing, and list the fix in your report. Do not redesign anything, and do not touch `view.lua` or `clover.html` (phase 3 owns them).

## 0. Contract points already known from phase 1

Settle these first, with a test for each in the suite that owns the code:

1. **A notice must reach an action that starts while the problem already exists.** The proof action drops `setNotice` when it has no live session. So in `trigger/engine.lua`, after an action's `activate` or `resume` returns, send it the current notice (if there is one) even though the notice has not changed. Add the case to `trigger/tests/engine.lua`.
2. **`activate` may return `false` without releasing only while a preview is open**, and the engine never fires during a preview. Confirm the engine guarantees that (both `poll` and `fire`), and that an action which returns `false` from `activate` *outside* a preview has called `release` itself (`lock_input_temporarily` and `require_five_question_plan` do). Nothing to change if so.

3. **The engine never calls `activate` on an action that is already active** (it calls `onDistractionBlocked` instead), and calls `onDistractionBlocked` only on active actions. Confirm with a test in `trigger/tests/engine.lua` if one is not there.
4. **`require_five_question_plan` borrows three files from `action_require_progress_proof/`** (`evidence_file.lua`, `photo_camera/camera_capture.lua`, `codex_solution_schema.json`). Its own tests fake them, so the integration test must load that action with the **real** borrowed files (do not substitute them in `env.dofile`) and check the schema path it hands to the fake `hs.task` exists on disk.

5. **The lockdown notice is shown inside the proof window**, so the input guard's message must not carry its own `Focus · ` prefix there. In `trigger/lockdown.lua`, strip a leading `Focus · ` from the tap's failure message before it becomes part of `notice()`. Add the case to `trigger/tests/lockdown.lua`.

## 1. `trigger/tests/integration.lua`

`trigger/tests/integration.lua.original` is the old end-to-end test, written for the old `blocker/blocker.lua`. Rebuild it as `integration.lua` for `main.lua`, keeping its approach: one fake `hs`, the **real** trigger modules, `main.lua`, and all four real `action.lua` files, with fakes only at the edges (the view, the `media.lua` module, `hs.task`, AppleScript, settings, taps, timers). Load with `assert(loadfile("main.lua", "t", env))(options)` and an `env.dofile` that substitutes `media.lua` and passes everything else through `loadfile(path, "t", env)`. Pass configs through `options.config`, the fake settings through `options.settings`, and the fake view through `options.activityView`. Delete `integration.lua.original` when your test passes.

It must prove, in separate clearly named sections:

1. **Default config** (`grace_trigger`, `remove_distraction` + `require_progress_proof`): the hotkeys (⌃⌥⌘F, ⌃⌥⌘T) and the `Focus Test` menu exist and open the preview; the preview leaks nothing into settings and starts no tap; while it is open, `engine.poll()` and `focus.fire(url)` start nothing; closing it restores matching.
2. **Grace**: polling a listed tab once a second fires nothing at 299 s of use and fires at 300 s; time spent on two different listed sites adds up; time away is not counted; after the proof is released the allowance starts again from zero.
3. **Firing**: the fake AppleScript sees the close-tabs and focus-profile scripts and the work page is opened (`remove_distraction`); stage 1 of the proof renders; `focus.activeActions.v1` in the fake settings lists `require_progress_proof` only; the lockdown tap runs.
4. **Lockdown**: with a listed Dia tab in front, input is blocked, the tab is removed, and the view's `focus` is called; **with Blob (`cloud.blob.desktop`) in front, input passes and nothing is minimised**; an unrelated editor passes; sleep and wake keep the block.
5. **Proof to release**: review → upload → verify (fake Codex says yes) releases: the store is cleared, the tap stops, the view closes, and a later poll starts a fresh allowance. A rejected verification and a stale review after Back release nothing (keep the original test's sequence for these).
6. **Restart**: build a second `main.lua` over the same fake settings while the proof is active: it resumes (stage 1 with the resume message) and the lockdown is on, even when the second config has `require_progress_proof = false`; with that config a new firing activates only the switched-on actions.
7. **Immediate trigger**: with `trigger = "immediate_trigger"` the first poll of a listed tab fires.
8. **Only `remove_distraction`**: firing closes the tab, nothing stays active, no lockdown, no tap.
9. **The older actions**: with `lock_input_temporarily = true` alone, firing draws the lock and holds the lockdown until the fake clock passes 90 s, then releases. With `require_five_question_plan = true` alone, firing opens its prompt and holds the lockdown; `continue` after an unavailable review releases. With the default config neither file is loaded (`focus.actions` has no such entry, and `env.dofile` was never asked for them).
10. **Bad configs**: no trigger, an unknown trigger, every action off, an unknown action: `loadfile("main.lua")(…)` raises the exact messages from `PLAN.md` 1.1 in this folder and shows the alert.
11. **Shutdown**: the shutdown callback stops the tap, deletes the hotkeys and the menu, and leaves the active action saved.

## 2. Isolated live smoke test

Only if `pgrep -x Hammerspoon` prints nothing. If Hammerspoon is running, skip this section and say so in your report: do not stop it.

Kevin is using this Mac while you work. Run the script **once per trigger, two runs in total**, each under 20 seconds. If a run fails, fix the cause and re-run that one once. Take no screenshots.

`trigger/tests/live_smoke.sh <trigger name>`:

1. Refuses to run when Hammerspoon is already running.
2. Makes a private directory with `mktemp -d /tmp/focus-live-XXXXXX`, and writes an `init.lua` there that sets the globals `FOCUS_LIVE_DIR`, `FOCUS_LIVE_TRIGGER` and `FOCUS_ROOT`, then `dofile`s `trigger/tests/live_smoke.lua`.
3. Runs `open -g -n -a /Applications/Hammerspoon.app --args -MJConfigFile <that init.lua>`. The argument overrides the configuration for that one process only; Kevin's own configuration is not read.
4. Waits up to 5 seconds for a line containing `SENTINEL` in `<dir>/log.txt`. If it does not appear, `pkill -x Hammerspoon` and exit 1 (the override did not take).
5. Waits up to 30 seconds for a line containing `EXIT`, prints the log, runs `pkill -x Hammerspoon` if it is still running, removes the directory, and exits non-zero if the log has a line starting with `FAIL` or `ERROR` or has no `EXIT`.

`trigger/tests/live_smoke.lua` (runs inside that Hammerspoon):

1. Its first action is to append `SENTINEL` to the log. It logs by appending lines to `FOCUS_LIVE_DIR .. "/log.txt"`. Wrap the rest in `xpcall` with `debug.traceback`, log any error as `ERROR …`, and always finish by logging `EXIT` and calling `os.exit()` (after a 0.3 s timer so the log is flushed). Add a 25-second watchdog timer that logs `ERROR watchdog` and exits.
2. **Before loading anything from the project**, replace:
   - `hs.settings.get/set/clear` with functions over an in-memory table (the real settings are never touched);
   - `hs.osascript.applescript` with a function that returns `true, { "https://example.com/", "tab-1" }` when the script contains `return {u, id of selectedTab}` and `true, false` otherwise (Dia and Safari are never contacted);
   - `hs.urlevent.openURL` and `hs.urlevent.openURLWithBundle` with functions returning `true`;
   - `hs.eventtap.new` with a function returning a fake tap (`start` returning itself, `stop`, `isEnabled`), so no input is ever intercepted;
   - `hs.reload` with a function that logs `FAIL reload called`.
   Then call `hs.closeConsole()`.
3. Load `main.lua` with `options = { config = <the default config with trigger = FOCUS_LIVE_TRIGGER> }` (so no file watcher is created) and log `PASS loaded`.
4. Log `focus.status()`. Check and log `PASS`/`FAIL` for each: the trigger name matches; `remove_distraction` and `require_progress_proof` are loaded and the two older actions are not; the menu and both hotkeys exist.
5. After 1 second: `focus.fire("https://www.youtube.com/watch?v=x")` returns `true`; the in-memory settings now hold `focus.activeActions.v1` with exactly `require_progress_proof`; `focus.engine.status().lockedDown` is true.
6. After 1 more second: call the proof action's `stop()` and check the in-memory settings still list it as active (shutdown must not release). Then log `EXIT` and quit.

It does not wait on windows or judge whether the proof window is visible: that is phase 3.

## 3. Acceptance for the whole restructure

Run each and put the output in your report.

1. `sh run_tests.sh` (everything) passes.
2. `grep -rn "cloud.blob\|minimizeBlob\|BLOCKED_APPS\|blockedWhileProving" --include="*.lua" .` shows hits only in tests asserting Blob is left alone.
3. `grep -rn "blocker/\|specific_block\|scratch_pad\|\[diaFolder\]" . --include="*.lua" --include="*.sh" --include="*.swift"` shows nothing except assertions that those strings are absent.
4. `find . -maxdepth 1 -not -name ".*" | sort` shows exactly: `PLAN.md`, the four `action_*` folders, `config.lua`, `main.lua`, `run_tests.sh`, `trigger`.
5. `ls action_require_progress_proof/.build/FocusProofMedia.app action_require_progress_proof/photo_camera/.build/FocusProofCamera.app` both exist, and `git diff --no-index` of `camera.m`, `build_camera.sh`, `native/main.swift`, `native/build.sh`, `view.lua` and `clover.html` against their originals under `/tmp/focus-backup-604674ce/original/focus/` shows no differences.
6. The two live smoke runs pass (or are reported as skipped).
7. `pgrep -x Hammerspoon` prints nothing when you finish (unless it was already running when you started), and no `/tmp/focus-live-*` directory is left.

## 4. Report back

Reply with: the output of each acceptance check; the two live smoke logs; every contract fix you made outside the files you own (file, what disagreed, what you changed); anything you could not verify; anything you noticed that phase 3 (the proof window) should know.
