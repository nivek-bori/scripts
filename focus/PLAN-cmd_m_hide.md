# Command-M hides the focused Focus panel

## Goal
When a Focus webview panel has keyboard focus, ⌘M hides that panel. Apply it to every Focus webview window: the progress-proof panel, the meditation-check panel, and their previews. It must not minimize Hammerspoon, release an action, cancel capture/review, or affect another app. Existing Escape behavior for previews remains.

## Behavior
- Listen for a non-composing `keydown` where `metaKey` is true and the key is `m` (case-insensitive), with no Control or Option modifier. Prevent the browser/macOS default so Hammerspoon is not minimized.
- Live panel → post the existing `{action: "hide"}` message directly, as the Hide button does. Direct post avoids disabling content indefinitely because hide has no later render.
- Preview panel → post `{action: "closePreview"}` so it disappears using the existing preview lifecycle.
- The handler belongs to each webview document, so it applies only to the window receiving the key. Other apps and other windows remain unaffected.
- The countdown, screen-recording timer, and lock overlay are non-activating canvases with no keyboard target; do not add a global shortcut that could hide an unrelated window or steal Command-M from another app.

## Implementation
1. Add the shortcut handler in `action_require_progress_proof/clover.html` and `action_record_20_minute_meditation/panel.html`, reusing the bridge actions and preview state.
2. Extend the existing WebKit tests (`action_require_progress_proof/tests/clover.swift`, `action_record_20_minute_meditation/tests/panel.swift`) to dispatch ⌘M in a live panel and preview, assert the matching bridge message and `preventDefault`, and prove plain `m`/other modifier combinations do nothing. Keep existing Escape checks.
3. Run the two changed UI test commands and `git diff --check` only.
4. Do not reload or inject into live Hammerspoon during this task: the active meditation panel currently has an attached recording, and reload would discard it. The saved shortcut applies on the next Hammerspoon reload.

## Ownership
Worker owns both panel HTML files and their WebKit test files. Parent reviews results. Do not edit `config.lua`, Lua action/view code, other windows, Hammerspoon state, or unrelated files. No commit.
