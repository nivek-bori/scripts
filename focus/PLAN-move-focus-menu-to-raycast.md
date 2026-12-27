# Move the Focus test menu into Hammerspoon Actions for Raycast

## User request
Remove the Focus Test menubar menu and make its actions available in the existing Hammerspoon Actions Raycast command.

## Actions to preserve in Raycast
Keep the existing actions and add every behavior from the Focus Test menu, in this order:
1. Proof Window (existing toggle).
2. Show Focus proof (only changes focus when the proof is live; otherwise unchanged).
3. Test Focus proof UI (preview only).
4. Preview verified notification (the real checkmark toast, three seconds, no release).
5. Show Meditation check (only changes focus when it is live; otherwise unchanged).
6. Test meditation check (preview only; existing Raycast Meditation Preview action, retitle to match the Focus menu).
7. Test grace countdown (preview only; unchanged when no grace countdown exists).
8. Dictation (existing).

The current Focus test menu dynamically hides or disables some actions according to loaded/active state. Raycast's catalog is static, so keep the actions searchable and make unavailable callbacks return the bridge's existing `unchanged` response.

## Implementation
1. `main.lua`: remove construction and shutdown deletion of the Focus Test menubar menu and its menu-only label/live-state helpers. Keep test/preview/show functions as callable Focus APIs. Expose `focus.showMeditation()` for the migrated menu behavior; preserve proof and countdown methods.
2. `trigger/tests/main.lua`, `trigger/tests/integration.lua`, `trigger/tests/live_smoke.lua`, `trigger/tests/live_clock.lua`: remove menubar-specific expectations, assert no Focus test menu is created, and retain coverage for all public APIs and hotkeys unrelated to the menu. Update menu-specific integration paths to test the APIs and returned values.
3. Raycast catalog: add `show_focus_proof`, `test_proof_ui`, `preview_verified_notification`, `show_meditation_check`, and `test_grace_countdown`; rename the existing `test_meditation_check` title to “Test meditation check”. Keep `proof_window` and `dictation`.
4. Hammerspoon bridge `hammerspoon/actions.lua`: map the added IDs to the exact allowlisted Focus callbacks. Preserve the existing JSON envelope and no-retry behavior. Extend Lua bridge tests for exact callback mapping, false/unchanged responses, and unavailable methods.
5. Update TypeScript transport allowlist/tests, Raycast catalog tests, README descriptions, and extension package description for the expanded list. Build the Raycast extension.
6. Validation: run `sh run_tests.sh trigger`, Hammerspoon bridge tests, and the Raycast unit/typecheck/build commands. Inspect `git diff --check` and confirm the enabled Focus session is not disturbed.

## Live activation
A live proof action was active during earlier work but is idle in the latest read-only check. Recheck immediately before activation. If any action/preview/recording is active, avoid reloading the Focus engine; remove the existing `focus.testUIMenu` live with its `delete()` method, expose `focus.showMeditation()` if needed, reload only the allowlisted `hammerspoonActions` bridge module from disk, and call `install()` idempotently. If all actions are idle, reload is safe. Preserve app watchers, timers, lockdown, and saved state. Future Hammerspoon startup uses the edited `main.lua` and bridge module.

## Ownership
Worker A owns `main.lua` and Focus trigger tests that reference the Focus Test menu. Worker B owns the existing `hammer spoon shortcuts/` Raycast extension and bridge sources/tests/docs. Parent owns this plan, final review, test reconciliation, and the narrow live handover above. Shared repository: preserve all existing user and agent changes; no commits.
