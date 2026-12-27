# One proof action, ⌃⌥⌘F toggles its window, Dia's 2nd profile · plan

Read `../PLAN.md` first (ground rules in section 0, the model, the contracts in section 4). A second helper works at the same time on `../action_require_progress_proof/PLAN-one-screen.md`, which rebuilds the proof panel. Its section 3 is the contract you share with it: read it, and rely on it rather than on the proof action's files, which are being rewritten while you work.

**You own (may edit):** `main.lua`, `trigger/config_check.lua`, `trigger/distractions.lua`, `trigger/tests/*` (all of them, including `integration.lua`, `live_smoke.lua`, `live_shortcuts.lua`), `action_remove_distraction/action.lua` and its tests, `action_require_five_question_plan/action.lua` and its tests. **Do not edit** `config.lua` (the planner changes it last, because saving it reloads Kevin's running Hammerspoon), anything in `action_require_progress_proof/`, or `action_record_20_minute_meditation/`.

Kevin's Hammerspoon is running this code now. Do not stop or reload it, never `pkill`/`killall` Hammerspoon, never touch `~/.hammerspoon` or Hammerspoon's settings, never send AppleScript to Dia or Safari, never run `codex`, do not stage or commit, no reset controls.

## 1. What Kevin asked for

> only allow one of these focus proof actions to be on at a time within the config. based on whichever one is selected, if any at all, let ctrl option cmd f toggle the open close of this window. also make the action that closes the distracting tab also open dia's 2nd profile.

"Focus proof actions" are the two actions that ask for proof and show a proof window: `require_progress_proof` and `require_five_question_plan`.

## 2. One proof action at a time (`trigger/config_check.lua`)

After the existing action checks (unknown, non-boolean, "turn on at least one"), add: when both `require_progress_proof` and `require_five_question_plan` are `true` → `fail("turn on only one proof action: require_progress_proof or require_five_question_plan.")`. None on is valid.

## 3. The proof-window shortcut (`config_check.lua`, `main.lua`)

- Rename the shortcut `test_proof_window` to **`proof_window`** everywhere (`SHORTCUTS`, `known.shortcuts`, `DEFAULT_SHORTCUTS`). Its default becomes `{ "ctrl", "alt", "cmd", "f" }`. The old name is unknown from now on.
- **The selected proof action** is whichever of the two is switched on in `config.actions`; if neither is, there is none. Compute it once in `main.lua` (`local proofName = …`) and publish `focus.proofAction = all[proofName]` (or `nil`).
- `proof_window` is bound only when there is a selected proof action, and runs `focus.toggleProof()`:
  - `focus.toggleProof()` returns the selected proof action's `toggleWindow()` (see the shared contract, section 3 of the other plan), or `false` when there is none or it has no `toggleWindow`.
- `focus.preview()` and `focus.testOpen()` now open the **selected** proof action's preview (`false` when there is none). `focus.showProof()` shows the selected one's live window.
- The proof action's host gets `showShortcut = label(shortcuts.proof_window)` (only for the selected proof action).
- **Menu:** the items and title that today name `require_progress_proof` follow the selected proof action instead: "live" is that action's `isActive()` plus the engine's record, as today. Labels: `Show Focus proof` / `Test Focus proof UI` for `require_progress_proof`; `Show proof prompt` / `Test proof prompt` for `require_five_question_plan`. The meditation and countdown items are unchanged. The menu exists when there is a selected proof action, a countdown, or the meditation action.
- The meditation shortcut `test_meditation_check` and `test_grace_countdown` are unchanged.

## 4. `require_five_question_plan`: `toggleWindow`

Add `action.toggleWindow()` with the same meaning as the shared contract:

- a live session open → bring its prompt forward (`focusPrompt(active)`) and return `"shown"` (this action has no Hide: in its question phase it holds the keyboard, so it cannot be tucked away);
- a preview open → end it (`stopSession()`), `"closed"`;
- otherwise → `open(true)`, `"opened"` (or `false` if it did not open).

Add tests for the three cases to its suite. Change nothing else in the file.

## 5. Dia's 2nd profile when a distracting tab is closed

Today `remove_distraction` closes every listed tab and switches Dia to its 2nd profile when the trigger fires. But while a proof is pending, later visits are handled by the lockdown, which only closes the tab. Kevin sees tabs close without the switch.

- Move `focusSecondProfileScript` and `focusSecondProfile()` from `action_remove_distraction/action.lua` into `trigger/distractions.lua` as `distractions.focusSecondProfile()`, unchanged (same AppleScript, same logging with the `[focus]` prefix). Kevin's Dia (1.62) has three profiles, School, Personal and create; the script focuses profile 2 of the front window, which its scripting dictionary supports (`focus` on a profile).
- `distractions.remove(sighting)`: for Dia, `local closed = M.closeAllDiaTabs()`; if `closed`, call `M.focusSecondProfile()`; return `closed`. Safari is unchanged.
- `action_remove_distraction/action.lua` calls `host.distractions.focusSecondProfile()` instead of its own copy. Everything else in it stays (close, switch, open the work page only when something closed, `release()` always called).
- Tests: `trigger/tests/distractions.lua` (remove on Dia closes then focuses profile 2 with Dia's bundle id; nothing closed → no focus; Safari never focuses a profile); `trigger/tests/lockdown.lua` (a listed Dia tab seen during the lockdown is closed and profile 2 is focused); `action_remove_distraction/tests/action.lua` (it now uses the host's `focusSecondProfile`; it keeps every existing check that still applies).

## 6. Tests to update

All with fake `hs`, as today.

| File | Must prove |
| --- | --- |
| `trigger/tests/config_check.lua` | Both proof actions on → the exact message; one or none → valid; `proof_window` is a known shortcut and `test_proof_window` is unknown; the real `config.lua` — which still says `test_proof_window` until the planner changes it — is checked against a copy with that key renamed, so the suite passes before and after the planner's change. |
| `trigger/tests/main.lua` | With the default shortcuts, `proof_window` is bound to ctrl+alt+cmd+f and runs the selected action's `toggleWindow` (a fake action counts the calls); with `require_five_question_plan` selected the same shortcut toggles that one; with neither selected nothing is bound for it and `focus.toggleProof()` is `false`; `focus.preview()` follows the selection; the menu's labels follow the selection; the selected proof host gets `showShortcut = "⌃⌥⌘F"`; nothing binds `t`; `p` is no longer bound. Replace the existing `test_proof_window` checks. |
| `trigger/tests/integration.lua` | Rewrite the proof sections for the shared contract (section 3 of the other plan): the proof is completed by `capture` (upload) then `verify` with answers in one message, one fake Codex call; a rejection keeps the attachments; remove by id; the snapshot's `attachments`; no `review`/`back`. The hotkey checks use ctrl+alt+cmd+f and `focus.toggleProof()` (fake view with `isShowing`). Lockdown sections: closing a listed Dia tab also runs the profile-2 script. Keep every other section passing. Pin the config the suite is written for, as it does now. |
| `trigger/tests/live_smoke.lua`, `live_shortcuts.lua` | Follow the rename (`proof_window`, ⌃⌥⌘F; `live_shortcuts` posts ⌃⌥⌘F and expects the proof preview to open, then posts it again and expects it closed; it still checks ⌃⌥⌘T does nothing). These refuse to run while a Hammerspoon is running; Kevin's is, so do not run them. Set `config.time_trigger = nil` in both so a weekday run after 2:45 PM does not start the meditation. |

Run `sh run_tests.sh trigger action_remove_distraction action_require_five_question_plan` while iterating. `trigger/tests/integration.lua` uses the real proof action, which the other helper is rewriting: if it fails only because the proof action has not caught up with the contract yet, say so in your report rather than working around it, and make sure everything else in it passes.

## 7. Acceptance

1. `sh run_tests.sh trigger action_remove_distraction action_require_five_question_plan` passes (apart from proof-action failures you have shown come from the other helper's unfinished work).
2. `grep -rn "test_proof_window" --include="*.lua" main.lua trigger action_remove_distraction action_require_five_question_plan` shows only the tests asserting it is unknown.
3. `grep -n "focusSecondProfileScript" action_remove_distraction/action.lua` prints nothing.
4. You edited only the files you own, did not touch `config.lua`, and staged or committed nothing.

## 8. Report back

Reply with: the diffs of `main.lua`, `trigger/config_check.lua`, `trigger/distractions.lua`, `action_remove_distraction/action.lua` and the five-question action; the outputs of the acceptance checks; the exact `config.lua` edit the planner must make (the `shortcuts` section, and the comment explaining one proof action at a time and that ⌃⌥⌘F works with the **left** ⌘ key, since Karabiner turns F into → when the right ⌘ is held); every deviation and why.
