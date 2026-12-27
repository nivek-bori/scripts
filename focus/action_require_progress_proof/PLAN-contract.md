# require_progress_proof · move to the new action contract

Read `../PLAN.md` first: its ground rules, model and contracts apply here. This plan is phase 1 and runs at the same time as the trigger plan and the plan for the three smaller actions.

**You own:** `action.lua`, `media.lua`, `review.lua`, and everything in `tests/` in this folder. **Do not edit** `view.lua` or `clover.html` (phase 3 changes them), `evidence_file.lua`, `codex_solution_schema.json`, `assets/`, `native/`, `photo_camera/`, or anything outside this folder.

**Original to compare against:** `/tmp/focus-backup-604674ce/original/focus/specific_block/` (this folder as it was).

## 1. What changes and why

Until now this action kept distractions blocked by itself: it saved a "pending" marker in Hammerspoon's settings, started the distraction watcher and the input tap, and ran retry timers. All of that now belongs to the trigger (`../trigger/`). The action keeps only what is its own: the two-stage proof session, the Codex reviews, evidence capture, and its window.

The trigger calls `activate(sighting, release)` when it fires and `resume(release)` after a restart. The action calls `release()` when Codex has verified the evidence. That is the whole relationship.

## 2. `action.lua`

New signature: `return function(host, deps)`.

- `host` is the table from `../PLAN.md` 4.4. The view is `host.view` when given, otherwise `dofile(sourceDir .. "/view.lua")()`, obtained once when the action is built (the view still creates its window lazily).
- Validate the view here (this check used to be in `blocker.lua`): it must be a table with functions `bind`, `render`, `focus`, `close`; otherwise raise `Activity view must be a table` / `Activity view requires <method>`. Then call `view.bind(action.dispatch)` exactly once, after `action.dispatch` is defined.
- `deps` still injects `review` and `media` for tests.

**Remove** (now the trigger's job): the `guard` and `distractions` parameters; `KEY`, `saveMarker`, `clearMarker` and every `hs.settings` call; `restoreGuard`, `beginGuard`; `session.tap`, `session.watching`, `session.checkTimer`, `session.retryTimer`, `session.markerSaved`, `session.watcherError`, `session.tapError`; `flagsChanged`; the `distractions.stop` call in `tearDown`. After this, `action.lua` contains no `hs.settings`, no `hs.eventtap`, and no reference to a guard or to distractions.

**Change:**

| Was | Becomes |
| --- | --- |
| — | `action.name = "require_progress_proof"` |
| `action.onMatch()` | `action.activate(sighting, release)`: returns `false` when a preview is open or a session is already active (without calling `release`); otherwise creates the live session, stores `session.release = release`, renders, returns `true`. `sighting` is not used. |
| `action.resumeProof()` | `action.resume(release)`: if a session is already active, return `true`; otherwise end any preview, create the live session with `session.release = release` and `session.feedback = "Please describe the activity again to resume verification."`, render, return `true`. It no longer reads settings: the trigger decides whether there is something to resume. |
| `startReal(resuming)` | Keep one private function for both paths; it no longer returns `markerSaved`. |
| notices in `render` | The list becomes `{ session.notice, session.feedback }` (the ones that are set), joined by a space as before. |
| — | `action.setNotice(text)`: when a live session exists and `text` differs from `session.notice`, store it (`nil` clears) and re-render. |
| — | `action.onDistractionBlocked()`: when a live session exists, `pcall(view.focus)`. |
| successful verification of a live session (the block that checks `session.markerSaved` and `clearMarker()`) | `if not session.release() then` set `session.feedback = "Proof accepted. The block is still active because settings could not be updated. Retry verification."`, render, and stay. Otherwise `active = nil`, tear down, clear the evidence. Call `release` only at this point, and only once per successful verification. |
| `action.isProving()` | renamed `action.isActive()` |

`action.dispatch`, `action.preview`, `action.isPreviewing` and `action.stop` keep their behaviour. `action.stop()` tears the session down and **never** calls `release` (the trigger keeps the action active across a restart). Everything else in the file (sessions, operation tokens, review, capture, verify, Back, preview) is unchanged.

## 3. Path fixes

- `media.lua`: `evidenceFile` → `dofile(sourceDir .. "/evidence_file.lua")`; `photoModule` → `sourceDir .. "/photo_camera/camera_capture.lua"`. `helper`, `buildScript` and `nativeSource` already resolve correctly (the built helper was moved with the folder; check `ls .build/FocusProofMedia.app photo_camera/.build/FocusProofCamera.app`).
- `review.lua`: `SCHEMA_PATH` → `sourceDir .. "/codex_solution_schema.json"`.
- `PLAN-clover-soft.md`: add one line at the very top and change nothing else: `> Historical: written before the trigger/action restructure. Paths and the action-selection notes are out of date; see ../PLAN.md.`

## 4. Tests (`tests/`)

All tests run from the repository root, so every `specific_block/…` and `scratch_pad/…` path in them becomes `action_require_progress_proof/…` (and `…/photo_camera/…` for the camera module).

| File | Work |
| --- | --- |
| `action.lua` | Rebuild the fixture on the new constructor: `makeAction(host, deps)` with `host = { view = fakeView, log = function() end }`; no guard, no distractions, no settings. Delete the checks for what moved to the trigger (marker saved/cleared, tap, watcher, check and retry timers, guard notices). Add: `activate` returns `true`, renders stage 1 and does not call `release`; `activate` while previewing returns `false` and leaves the preview open; `activate` twice keeps one session; `resume` renders the resume message; a verified live proof calls `release` exactly once and closes the view only because it returned `true`; when `release` returns `false` the session stays, shows the retry message, and a second successful verification calls `release` again; rejected or failed verification never calls `release`; Back, capture, cancel, remove never call `release`; `setNotice("x")` appears in the snapshot's `feedback` ahead of the session feedback, and `setNotice(nil)` removes it; `onDistractionBlocked` focuses the view only when live; `stop` closes the view and never calls `release`; a view without `focus` is rejected; `bind` is called once. Keep every other existing check passing (the suite reports its count; say in your report how many were removed, changed and added). |
| `review.lua`, `media.lua` | Path updates only. |
| `view.lua` | Path updates only (`action_require_progress_proof/view.lua`, `…/clover.html`, `…/assets/dm-sans.woff2`). Do not change what it checks: the view's behaviour is unchanged in this phase. |
| `clover.swift`, `media-native.sh` | Path updates only (the comment lines too). **Do not run them** in this phase. |

The old `tests/integration.lua` is not here any more: it is rebuilt in phase 2.

## 5. Acceptance

1. `sh run_tests.sh action_require_progress_proof` passes: `action`, `media`, `review`, `view`.
2. `grep -n "hs.settings\|hs.eventtap\|distractions\|guard\|isProving\|onMatch\|resumeProof" action_require_progress_proof/action.lua` prints nothing.
3. `grep -rn "specific_block\|scratch_pad\|blocker/" action_require_progress_proof --include="*.lua" --include="*.sh" --include="*.swift"` prints nothing.
4. `git diff --no-index /tmp/focus-backup-604674ce/original/focus/specific_block/view.lua action_require_progress_proof/view.lua` and the same for `clover.html` show no differences.
5. You did not launch Hammerspoon, run `codex`, open the camera, or edit anything outside what you own.

## 6. Report back

Reply with: the diff of `action.lua` against the original (`git diff --no-index /tmp/focus-backup-604674ce/original/focus/specific_block/action.lua action_require_progress_proof/action.lua`); the full output of `sh run_tests.sh action_require_progress_proof`; the output of acceptance checks 2 to 4; every deviation from this plan or `../PLAN.md` and why; anything in the contract you found unclear.
