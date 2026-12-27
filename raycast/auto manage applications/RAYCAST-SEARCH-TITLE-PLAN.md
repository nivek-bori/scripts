# Raycast search title

## Goal
Make the command users find in Raycast search display as “Auto Manage Applications”.

## Change
- Update only `commands[0].title` in `package.json` to `Auto Manage Applications`.
- Preserve the extension's package title `Auto Manage Application`, package slug, command identifier, and runtime behavior.
- Rebuild the Raycast bundle so the packaged command metadata carries the new title.

## Verification
- Inspect built `dist/package.json` and confirm the command title is `Auto Manage Applications`.
- No application launch or Raycast UI interaction is needed.
