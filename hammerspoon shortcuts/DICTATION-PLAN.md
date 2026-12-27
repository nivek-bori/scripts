# Add Dictation to Hammerspoon Actions

## Goal and constraints

- Add the existing Whisper dictation toggle as a third, searchable Raycast list item, after the two existing rows so their positions stay unchanged.
- Keep Control+Option+L bound and make it use exactly the same existing callback and recording state as the launcher. Do not simulate keystrokes, bind a second hotkey, launch a second copy of dictation, or change transcription or clipboard behavior.
- Preserve the user's existing edits, active Focus state, recording, and schedule. Do not reload, restart, or invoke Hammerspoon or dictation during implementation or tests.

## Implementation

1. In `whisper-tools/hammerspoon/whisper-dictation.lua`, extract the current anonymous hotkey callback unchanged into a local function. Bind that function with the existing modifiers/key and export it as `toggle` on the existing returned module table alongside `hotkey`.
2. In `hammer spoon shortcuts/hammerspoon/actions.lua`, handle a fixed `dictation` action separately from Focus: look up `package.loaded["whisper-dictation"]`, validate its exported toggle function, invoke it once with `pcall`, and return the existing JSON envelope. Do not `require` or reload dictation, change hotkeys, or expose arbitrary execution. If the currently running cached module has no toggle, report that the change takes effect after the next safe Hammerspoon reload; report missing module and callback failures distinctly. Leave Focus dispatch and selective legacy-shortcut removal unchanged.
3. Add a fixed `dictation` action to `src/catalog.ts` and a hardcoded allowlisted `LUA_CALLS` entry in `src/transport.ts`. Update the empty-search hint if appropriate. Preserve existing row positions and close-before-dispatch behavior; describe the action as starting/stopping dictation, and note the preserved hotkey. Do not add decoration, extra shortcuts, or arbitrary commands.
4. Update relevant catalog, transport and fake bridge tests. Cover ordering and search, exact hardcoded dispatch, toggle called exactly once with no arguments, missing/old module and thrown callback, and that Focus/dictation hotkeys are not touched. If feasible, add an isolated fake-service test of the dictation module proving the exported function is the same one registered for the existing hotkey without starting a recording.
5. Update README to document the third action, retained hotkey, and that an already-running older dictation module needs a safe Hammerspoon reload before this new action works. Note that transcription pastes into the field focused when it finishes. Preserve the user's other README information.

## Validation and installation

- Run only affected extension tests, fake bridge/module tests, typecheck, and build. Do not run real dictation or touch microphone/clipboard.
- Report modified files and test outcomes. Do not reload Hammerspoon, modify its live state, run the Raycast registration command, or commit; the parent will review and handle safe deployment.
- Acceptance: both existing Focus actions remain in their original order; dictation is searchable and calls the existing shared toggle once; unknown IDs remain rejected; old hotkeys and active services remain unchanged.
