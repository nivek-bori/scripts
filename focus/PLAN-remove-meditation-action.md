# Remove the separate meditation check

Meditation is now an activity inside the proof window (PLAN-two-step-proof.md). The standalone action `record_20_minute_meditation`, its window, its ⌃⌥⌘M shortcut `test_meditation_check`, and its two Raycast commands go away.

## Focus

- `config.lua`: remove `record_20_minute_meditation` from both action lists and `test_meditation_check` from the shortcuts. Change nothing else.
- `main.lua`: remove the action from `ACTIONS` and the known actions, `test_meditation_check` from `SHORTCUTS` and `features`, the `MEDITATION` constant, its `showShortcut` branch, `meditation`, the `preview_meditation` and `show_meditation` definitions, and `focus.previewMeditation` / `focus.showMeditation`. An old config that still names either is refused with the normal unknown-name message; add no compatibility code.
- A saved pending `record_20_minute_meditation` is cleared at the next start by the existing rule for actions without a live trigger. Keep a test for that.
- `trigger/tests/*`: drop checks that are only about meditation. Where meditation was just the sample second action, use `lock_input_temporarily` or the proof action so the coverage of shortcuts, the clock, saved actions and shutdown stays. Update the `live_*` tests by reading; never run them.
- `ARCHITECTURE.md`: remove the action and its two calls from the tables and examples; the app switcher holds the proof panel only. Say in the pending-gates section that Meditation is checked on this Mac by the eye check inside proof and never by Codex.
- `app_switcher.lua`: comments only, if they name the meditation panel.

The files the proof window still uses (`picker.lua`, `picker/`, `eye_check.lua`, `verifier/`) move later, by the planner.

## Raycast extension

- Remove `show_meditation_check` and `test_meditation_check` from `src/catalog.ts`, `src/transport.ts`, `hammerspoon/actions.lua` (including `shortcutIds`), the empty-state hint, the README and the tests.
- Keep the other commands' order, wording and behavior.

## Checks

- `sh run_tests.sh trigger action_grace_period action_rule_detector` in Focus.
- The extension's own unit tests and type check, and the Lua test of `hammerspoon/actions.lua`, as its README says.
- `rg -i meditation` over both folders shows only plans, the proof window, the leftover folder above, and the Ultrarest suggestion in `action_lock_input_temporarily/action.lua`.
