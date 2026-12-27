# Proof verification success notice

## Behavior
- After a live Codex review returns verified=true AND the release callback returns true, close the proof window, clear evidence, and show a check-only desktop notice for exactly 3 seconds.
- Match the supplied reference: 80×66 pt black (#0A0A0A) rounded rectangle, 1 pt #3D3D3D border, 14 pt corners, centered green (#8FD5A6) stroked checkmark. No text or pale-green reference-board background.
- Position 12 pt inside the top-right of the main screen's usable frame (fallback primary screen); status window level; all Spaces/fullscreen auxiliary; never activate or take focus.
- Repeated show replaces the prior canvas and timer. Stop cleans both. A stale timer cannot dismiss a new notice. Drawing failures must never affect releasing the block.
- Rejections, errors, stale review callbacks, release failures, preview verification, and uploads alone do not show this live-success notice. Preserve preview's existing inline feedback.

## Implementation
1. New success_notice.lua constructor with show()/hide(); no Hammerspoon access until called. Guard canvas/timer operations; clean partial failures.
2. action.lua: injectable deps.successNotice, otherwise construct the module. Call show protected after successful live completion; hide protected on action.stop(). Do not couple notice lifetime to view.close().
3. Extend existing action tests with injectable fake notice counters for success once, failed release/rejection/preview/stale cases and stop. Add focused fake-canvas tests covering appearance, placement including screen origin, 3-second lifetime, replacement/stale timers, and failure cleanup.
4. Run only action_require_progress_proof Lua tests, then trigger integration tests if needed for default construction. Inspect final changes. Do not alter existing unrelated work or commit.

## Runtime
Use installed Hammerspoon IPC if available for an isolated notice preview and duration check without altering block state. Avoid reloading unrelated Hammerspoon configuration or bypassing a pending proof. Report if live desktop display was not checked.
