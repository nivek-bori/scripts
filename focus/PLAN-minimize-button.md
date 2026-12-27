# Rename Focus panel Hide controls to Minimize

## Goal
Change the visible Hide control to **Minimize** in the proof and meditation panels. Preserve the current tuck-away behavior: minimize removes the panel from view while the action, attachments, and ongoing work continue. The panel can be restored through Hammerspoon Actions in Raycast; previews continue to use their separate Close controls.

## UI details
- Change the button text/accessibility label and title/tooltip from Hide to Minimize.
- Update the title to say the panel can be restored from Hammerspoon Actions in Raycast; remove stale references to the retired Focus Test menubar item.
- Keep the existing `{action: "hide"}` bridge and `view.hide()` implementation: this safely tucks the webview without minimizing the entire Hammerspoon application or interrupting work.
- Apply to both `action_require_progress_proof/clover.html` and `action_record_20_minute_meditation/panel.html`. Preserve the Cmd+M shortcut and preview close behavior.

## Tests
- Update `action_require_progress_proof/tests/clover.swift` and `action_record_20_minute_meditation/tests/panel.swift` to assert the visible label, tooltip, and unchanged hide bridge message for live panels; previews still have no Minimize button.
- Run the two changed WebKit panel tests and `git diff --check`.

## Live activation
A proof action is active. Do not reload Hammerspoon because that would discard the panel's unsaved answers. After tests, patch the current proof webview's button label/title in memory if its window is available, without changing its fields or action state. The source edits apply to newly opened panels after a safe Hammerspoon reload.

## Ownership
Worker owns the two HTML panels and their WebKit test files only. Parent reviews, tests, and applies the harmless in-memory text/title update if the current panel exists. Do not edit Lua lifecycle code, config, other UI, or Hammerspoon settings. No commits.
