# Temporary preview command for the verified notification

## Goal
Add a temporary Hammerspoon command that previews the real black-and-green verified checkmark notification for its normal three-second duration. The command must not run Codex, verify evidence, release an action, or change saved state.

## Design
- Reuse the existing `success_notice` instance owned by the progress-proof action when that action is loaded. Expose an action method that only calls `successNotice.show()` protected by `pcall`.
- Expose `focus.previewSuccessNotice()` as the console/API command; return false when the proof action has no preview method.
- Add `Preview verified notification` to the existing Focus test menu whenever the proof action is loaded; its callback calls the exposed method.
- Use the existing `show()` timer and exact appearance/placement/lifetime. Repeated preview replaces the current notice using the module's existing lifecycle.
- No new global shortcut. Shut-down continues to hide the action's notice through `action.stop()`.

## Implementation and tests
1. Update `action_require_progress_proof/action.lua` and `tests/action.lua` to expose and test the preview method. Prove it shows once and does not release, close the panel, or clear attachments.
2. Update `main.lua`, `trigger/tests/main.lua`, and `trigger/tests/integration.lua` for the Focus API and menu item, including when the proof action is absent and menu ordering.
3. Run only the relevant progress-proof action tests and trigger tests. Inspect `git diff --check`.
4. Check the live Hammerspoon state. Reload only when no active action, preview, capture, or review would be disrupted; then invoke `focus.previewSuccessNotice()` once and confirm it shows and expires without altering active-action settings.

## Ownership
Worker owns `action_require_progress_proof/action.lua`, its action tests, `main.lua`, `trigger/tests/main.lua`, and `trigger/tests/integration.lua`. Parent reviews, checks live state, reloads only when safe, and previews the command. Do not change config, media/review behavior, other actions, or unrelated files. No commits.
