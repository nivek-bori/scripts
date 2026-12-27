# Hammerspoon Actions — implementation plan

## Delivery status

- Implemented the native Raycast list and allowlisted Hammerspoon bridge; registered the extension with a one-time build.
- Retired the two Focus runtime hotkey handles using `install()` without a reload; kept dictation's shortcut and the active Focus instance intact.
- Focused validation: 16 extension tests, 66 bridge checks, TypeScript typecheck, distribution build, registration build, and harmless AppleScript round trip passed.
- Pending: rendered Raycast list and Raycast-specific Automation permission verification through Mac app access. No real Focus action was invoked during validation.

## Approved scope

- **Native Raycast command:** one searchable list, titled **Hammerspoon Actions**. No custom window, tiles, category picker, recents, favorites, badges, or decorative accessories.
- **Included actions:** Proof Window and Meditation Preview, in that fixed order when the search is empty. Search filters by title, description, and keywords without usage-based reordering.
- **Keep:** dictation's existing Control+Option+L shortcut and implementation, all Focus scheduling, settings, lockdown rules, menu items, and existing unrelated Raycast commands.
- **Retire:** only Focus's configured Control+Option+Command+F and Control+Option+Command+M runtime bindings after the bridge and list pass focused checks. Keep their config entries as rollback data, with bridge installation removing these two handles on every startup.
- **No new bindings:** opening uses the single Raycast command; no Hyper bindings or per-action shortcuts are added.
- **Supersedes:** the earlier visual launcher concepts and broad saved-command proposal. This build contains Hammerspoon actions only, not shell commands or dictation.

## Architecture

1. Raycast `List` renders a small, explicitly ordered action catalog with one descriptive subtitle per row and one Run Action entry in its ActionPanel.
2. An action invocation closes Raycast before dispatch so Hammerspoon's resulting window is not hidden underneath Raycast.
3. Node invokes `/usr/bin/osascript` with a fixed AppleScript program and an argument containing the allowlisted Lua call. No shell interpolation, dynamic module path, arbitrary Lua input, or automatic script discovery.
4. Hammerspoon loads `hammerspoon-actions.lua` once after the existing Focus startup. The module calls the already-loaded global `focus.toggleProof()` or `focus.previewMeditation()`; it must never bootstrap Focus again.
5. Dispatch returns structured JSON for success, no change/busy state, missing action, and exception. Errors are surfaced without retrying an action automatically.

## File ownership and implementation

### Raycast worker

- Own new `package.json`, `package-lock.json`, `tsconfig.json`, `.gitignore`, `assets/`, `src/`, and `tests/` inside `hammer spoon shortcuts/` only.
- Match the existing local extensions' author, macOS platform, private package, and pinned Raycast/TypeScript dependency conventions.
- Add one view command, a minimal search/list component, static typed action catalog, and separately testable AppleScript transport.
- Use fixed ordering and search terms, loading/busy protection against double dispatch, readable missing-Hammerspoon/Automation/bridge errors, and no unnecessary controls.
- Unit-test catalog/ordering/filter behavior, unknown-ID rejection before transport, fixed process arguments, malformed bridge output, action failure, and no automatic retries. Fake transport; no real action execution in tests.

### Hammerspoon worker

- Own new `hammerspoon/actions.lua`, `hammerspoon/tests/`, and focused Lua test runner inside `hammer spoon shortcuts/` only.
- Implement a small allowlisted dispatcher against the loaded Focus instance, with structured results. Do not touch Whisper or Focus internals.
- Test exact function mapping, unavailable Focus, absent function/module, rejected ID, caught exception, false/busy outcomes, and preservation of the existing Focus instance. Use fake `hs.json` and fake Focus functions.

### Main integration

- Review both patches; create concise README/install instructions and an idempotent integration procedure.
- Create the specific module symlink at `~/.hammerspoon/hammerspoon-actions.lua`; append its require after existing requires in `~/.hammerspoon/init.lua`, preserving existing content and avoiding duplicate loads.
- Live inspection found an active `require_progress_proof` action. Do not edit the watched `focus/config.lua` or reload Hammerspoon. Instead, explicitly call the bridge's idempotent `install()` to delete only these two existing hotkey handles and their labels; call it after loading the bridge at future startup too. Keep the Focus instance, active action, watchers, scheduling, and dictation intact. Explain that the old config entries remain as rollback data but are unbound by the bridge.
- No broad rewrites, commits, restoring old snapshots, disabling lockdown, resetting settings, or stopping unrelated processes. Re-read changed existing files immediately before editing.

## Validation and installation

- Run only this extension's unit tests/typecheck/build and the new dispatcher tests; inspect any test runner before running it.
- Native Raycast import/UI verification needs Mac app access; request it while implementation runs. Use Raycast's development/import flow and verify the list opens and searches. Do not execute real proof/meditation recording checks merely to test UI.
- Read-only live Hammerspoon check: module is loaded, Focus instance is unchanged, migrated bindings are absent after safe activation, dictation's binding remains; never simulate the old bindings.
- Confirm the command has only the two intended actions, no reordering with repeated launches, matching search empty state, and descriptions visible. Confirm permission/bridge failure messaging without invoking real actions.
- Tests/build alone do not prove app import, action windows, or macOS permissions; state remaining verification precisely.

## Edge cases and rollback

- **False action result:** some existing callbacks return false while bringing a live window forward or while busy; report an informational unchanged/busy outcome, not an invented hard failure.
- **Focus not loaded:** return a clear unavailable error; never start a second engine to recover.
- **Hammerspoon not running / Automation denied:** fail clearly; do not auto-start/reset services or repeatedly dispatch.
- **Reload safety:** never reload during an active recording or active Focus lockdown solely for installation. Keep dictation untouched.
- **Rollback:** restore only the two removed shortcut entries and remove only this integration's require/symlink after an explicit rollback request; preserve all Focus state and newer unrelated changes.
- **Future actions:** add explicitly to both catalogs with tests; do not infer callable actions by scanning arbitrary Lua or enumerate every existing menu command.
