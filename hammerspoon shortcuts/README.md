# Hammerspoon Actions

- **One Raycast command:** search **Hammerspoon Actions**, then click a row or press Return.
- **Focus actions:** Proof Window, Show Focus proof, Test Focus proof UI, Preview verified notification, and Test grace countdown.
- **Dictation:** start or stop the existing Whisper dictation; Control+Option+L still uses the same toggle. The transcription pastes into the field focused when it finishes.
- **UI:** native search and six descriptive rows in fixed order; no categories, badges, favorites, or saved shell commands.

## Installation

The local Raycast extension is in this directory. With Raycast running, run `npm install` and then `npm run dev` to register the extension. Once it has built successfully, stop the development command with Control+C; Raycast retains the extension. Search for **Hammerspoon Actions**. Its validation commands are listed in `package.json`. `ray build` only builds files; it does not register the extension.

Hammerspoon integration uses a symlink from `~/.hammerspoon/hammerspoon-actions.lua` to `hammerspoon/actions.lua`, with these lines after the existing Focus load in `~/.hammerspoon/init.lua`:

```lua
hammerspoonActions = require("hammerspoon-actions")
hammerspoonActions.install()
```

The bridge reuses the loaded Focus and Whisper Dictation instances; it never starts a second engine or dictation module. `install()` retires only Focus's proof-window hotkey handle. Its old config entry remains for rollback, but each Hammerspoon startup unbinds it after Focus loads. No Hyper shortcut is added.

For an already-running Hammerspoon, load this bridge and call `install()` through its AppleScript interface without reloading Focus. This preserves ongoing Focus sessions; normal future startup uses the bootstrap lines above.

If the already-running Whisper Dictation module predates the exported toggle, the Dictation action takes effect after the next safe Hammerspoon reload. Wait until no recording or Focus lockdown is active before reloading; the existing dictation hotkey remains available meanwhile.

## Safety and errors

- The dispatcher accepts only the explicitly listed action IDs; it cannot run arbitrary Lua or shell commands.
- Hammerspoon must be running with AppleScript execution enabled, as in the current configuration. macOS may ask Raycast for Automation permission to control Hammerspoon.
- Raycast closes before invoking the existing action so it does not cover the resulting Focus window or the field used for dictation.
- An unavailable callback, permission failure, or action exception is reported rather than retried.
- Existing action callbacks can return false while busy or when a window is already active; this is an informational unchanged outcome.
- Previews do not trigger verification, release a Focus action, or change saved state. Scheduling, lockdown, proof state, recording, and transcription behavior are unchanged.

## Validation

- Extension unit tests cover the fixed action order, search, allowlisted transport, close-before-dispatch, double-dispatch protection, malformed responses, and readable failures.
- Fake-service tests cover exact Focus callback mappings, unchanged/busy outcomes, dictation's existing callback, selective shortcut retirement, deletion failure, and idempotent installation.
- Raycast's rendered list, its own Automation permission, and real action-window behavior still require in-app verification. No real proof or countdown action was run for testing.

## Rollback

After choosing rollback, remove only this integration's two bootstrap lines and symlink; the retained Focus config bindings return at the next safe reload. Do not reset Focus settings or replace files with stale backups.
