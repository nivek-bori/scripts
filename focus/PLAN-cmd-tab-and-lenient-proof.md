# Cmd+Tab for Focus panels, and a proof review that is strict on amount and loose on direction

## Goals
1. **Proof review**: pass when the evidence looks like at least 10 minutes of actual work in the general direction of what was named. Strict about the 10 minutes, lenient about the direction.
2. **Cmd+Tab**: while the proof or meditation panel exists, Hammerspoon is in the app switcher. Switching to it brings back a minimized panel.

## Measured on this Mac (Hammerspoon 1.1.1, macOS 15.7.4, separate throwaway process)
- `hs.dockIcon(true)` → Hammerspoon is a regular app, and a real Cmd+Tab activates it. `hs.application.watcher` reports Hammerspoon's own activation.
- Every `hs.dockIcon(true|false)` change makes Hammerspoon activate itself about 0.1 s later, whichever app is in front. Focus must therefore hand focus back when it was not meant to take it.
- Canvases (the countdown) stay on screen through both changes.
- `hs.dockIcon` and `hs.openConsoleOnDockClick` are saved preferences and survive a restart.

## Part 1: `action_require_progress_proof/review.lua`
Replace `RUBRIC`, and run proof reviews at medium reasoning (low reasoning wrongly failed good proofs in testing, at about the same speed). Exact text (keep the first and third paragraphs of the current rubric unchanged):

Second paragraph:
> Judge the submission and its evidence together. Return verified = true only when the submission meets its activity's rule below AND the attached evidence shows that the activity was actually done. Reject blank, unverifiable, or solely self-asserted evidence, and evidence of something clearly unrelated. Missing or inconclusive evidence of the activity or its amount fails.

After the third paragraph, before "Rules by activity:":
> Two standards apply to work, read, journal, and learn:
> - Amount is strict: estimate how long a typical student would need to do what the evidence shows, by hand and at a normal pace. Pass the amount at 10 minutes or more; fail it when the estimate is under 10 minutes or nothing substantive is visible. Commit to one estimate: work you would call substantial takes at least 10 minutes. The visible work is itself the proof of time: never require a timer, timestamps, or other proof of how long it took. For scale, several original paragraphs, a few worked multi-step problems, or a full page of real notes take over 10 minutes; one or two sentences, a short message, one easy problem, or a renamed file take less. A claim of time spent, padding, and trivial steps do not count.
> - Direction is lenient: the evidence only needs to point in the same general direction as the submission, not match it exactly. When the amount is clear and only the closeness of the match is in doubt, pass.

Rules:
> - work: ask two questions only. (1) Does the evidence show at least 10 minutes of actual work? (2) Is that work in the same general project or subject as "task"? Two yeses pass. "step" is background: it can help show a match, but work on a different part of the task, or a step that is missing, unfinished, or small, is never a reason to fail. Example: the task is an essay, the step is its introduction, and the evidence is several body paragraphs of that essay: pass. Related research, setup, debugging, and planning with real substance count. Completion is never required, even when the evidence says the rest is not started. Fail work that is clearly for something else. A task finished in under 10 minutes fails, even if complete. Intent, an empty workspace, or a bare to-do list fail.
> - meditation, art, go: unchanged.
> - read: the summary must describe specific events, arguments, or ideas with breadth and depth plausibly reflecting at least 10 minutes. The evidence (pages, annotations, progress, or equivalent) must support that amount and be generally about the same material.
> - journal: the summary must identify a concrete topic and substantive reflection consistent with at least 10 minutes, without requiring intimate details. The evidence must show a substantive entry generally related to the topic; redaction is fine if enough remains.
> - learn: the summary must give specific concepts, connections, or application showing at least 10 minutes. The evidence (notes, practice, worked examples, or other artifacts) must support that amount and be generally about the same subject.

Closing lines: "For meditation, art, and Go, accept the valid category without invented explanations; no time minimum applies to them." then the unchanged Feedback line. The old "For timed activities…" sentence moves into the amount standard.

Tests: in `tests/review.lua`, assert the prompt contains "Amount is strict", "at least 10 minutes", "Direction is lenient", and no longer contains "OR finish the entire named task".

Benchmark cases, `codex_review/tests/benchmark_cases.json`:
- Change `proof_completed_short_task` to `expected: false` (the under-10-minutes exception is gone).
- Add, with realistic text evidence long enough to judge:
  - `proof_work_adjacent_direction` → true: named step is drafting an essay introduction; evidence is several substantial revised body paragraphs and an outline of the same essay.
  - `proof_work_unfinished_step` → true: step is finishing an 8-problem linear algebra set; evidence is 4 fully worked, nontrivial problems.
  - `proof_work_on_topic_too_short` → false: same essay task; evidence is one new sentence.
  - `proof_work_unrelated` → false: linear algebra task; evidence is a long fantasy football analysis.
  - `proof_work_claimed_time` → false: evidence only says "I worked on this for 45 minutes".
  - `proof_learn_adjacent_direction` → true: summary about eigenvalues; evidence is substantial worked notes on diagonalization.

## Part 2: new `app_switcher.lua` at the root
Factory `return function(options)`; `options.suspended` is an optional function. Every `hs` call is protected so a Dock failure can never stop a panel opening.

State: `panels` (set of held views), `lastOther` (last activated app that is not Hammerspoon), `handBack` with its timer, `hideTimer`, one `hs.application.watcher`.

- `switcher.hold(panel, background)`
  - Add the panel, cancel `hideTimer`, clear `handBack`.
  - `hs.openConsoleOnDockClick(false)`: otherwise a Dock click opens the Hammerspoon Console.
  - If `hs.dockIcon()` is already true → no change, so nothing takes focus. Otherwise turn it on; when `background` is true, set `handBack` to the app in front first.
- `switcher.release(panel)`: remove it; when none remain, start `hideTimer` (0.3 s). A panel not held is a no-op.
- `hideTimer` fires with no panels → `handBack` = the frontmost app, or `lastOther` when Hammerspoon is in front; then `hs.dockIcon(false)`.
- `handBack` expires after 0.6 s.
- Watcher, `activated`:
  - Another app → `lastOther = app`.
  - Hammerspoon with `handBack` set → clear it, activate that app, stop there.
  - Hammerspoon otherwise → `restore()`.
- `restore()`: return if `options.suspended` says so, if there are no panels, or if any held panel is not minimized (`panel.isTucked()` false). Otherwise call `focus()` on each.
- `hs.dockIconClickCallback = restore`: a Dock click while Hammerspoon is already in front sends no activation.
- On creation, if the icon is already on (left by a reload or a crash) → start a 2 s `hideTimer`. A resumed panel cancels it, so a reload does not toggle the icon or take focus.
- `switcher.stop()`: stop the watcher and timers and clear the click callback. It does not change the icon.

Identify Hammerspoon by `app:pid() == hs.processInfo.processID`.

### Views
`action_require_progress_proof/view.lua` and `action_record_20_minute_meditation/view.lua`:
- Accept `options.appSwitcher` (may be nil; the meditation factory gains an `options` argument).
- `open()`: hold right after `current = instance`, before the window is shown. The proof view passes its `background` flag.
- Release in `discard()` when there was an instance, and in the `closing` window callback.
- `view.isTucked()`: true only when a window exists, `tucked` is true, and it is not stepping aside for a capture.
- `view.focus()` already clears `tucked` before presenting, which prevents a restore loop.

Actions: build the default view with `{ appSwitcher = host.appSwitcher }` in both `action.lua` files.

`main.lua`: create the switcher before the actions load, pass `appSwitcher` in `host`, stop it in the shutdown callback. `suspended` returns true while `name_the_impulse` is active.

### Left out on purpose
- **The impulse question never holds the switcher.** It already pulls itself forward, and toggling the icon as it closes would bounce focus off Dia, which could count as a new visit and ask again.
- `suspended` keeps its activation of Hammerspoon from restoring a minimized proof beneath it.

### Tests
- New `trigger/tests/app_switcher.lua` with fake `hs`: first hold turns the icon on once; second hold does not; release of the last hides after the timer; re-hold cancels hiding; background hold hands focus back; hiding hands back to the front app and to `lastOther`; `handBack` expires; restore only when all panels are minimized; suspended blocks restore; icon already on at creation is reused by a hold; Dock click restores; a throwing `hs.dockIcon` does not raise.
- `action_require_progress_proof/tests/view.lua` and the meditation equivalent: hold on open with the background flag, release once on close and on an OS close, `isTucked` across hide, focus and capture.
- Extend fakes in `trigger/tests/integration.lua` only as needed.

## Docs
`ARCHITECTURE.md`: one bullet for the switcher and one for the review standard.

## Checks
`sh run_tests.sh trigger action_require_progress_proof action_record_20_minute_meditation`, then `python3 codex_review/tests/benchmark.py` for `gpt-6-luna` proof cases only (parent runs it), then `git diff --check`.

## Boundaries
Do not touch `config.lua` (saving it reloads Hammerspoon), the live Hammerspoon, its settings, or unrelated files. No commits. The parent does the live check and decides on the reload, because a proof is pending.
