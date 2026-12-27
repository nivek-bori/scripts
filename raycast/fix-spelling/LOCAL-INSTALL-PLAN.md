# Fix Spelling: install the current command

## Diagnosis

- Raycast's installed bundle in `~/.config/raycast/extensions/fix-spelling` still contains the original command: no notification after a successful paste, and no early `closeMainWindow` call.
- `npm run build` explicitly outputs to `dist`, leaving the installed bundle unchanged.
- The official toast documentation confirms that `showToast` falls back to a HUD while Raycast is closed. The current source already awaits the success/failure notifications and closes the window before the spell-check helper runs.

## Changes

1. Preserve `build` as the distribution build.
2. Add `install:local` to compile the Swift helper and run `ray build -e dist` without an output override, updating the installed extension and notifying Raycast.
3. Run `install:local` and inspect the installed bundle for the early close and both success notification paths.

## Validation and limitations

- Require the Raycast build and TypeScript checks to pass.
- Compare the installed command with the distribution output and check that the helper asset is current.
- Do not invoke the spelling command against the user's live selection or clipboard during this check.
- Native HUDs expose text and window behavior, but no background-color option. Toast success/failure styles do not establish red/green HUD backgrounds.

## References

- https://developers.raycast.com/api-reference/feedback/toast
- https://developers.raycast.com/api-reference/feedback/hud
- https://developers.raycast.com/information/developer-tools/cli
