# Native wallpaper toggle overhaul

## Goal and evidence

Replace the Settings UI clicker with a Raycast command that toggles the native
Macintosh and Sonoma Evening providers on this Mac (macOS 15.7.4). Retain native
animation and the user's separate screen saver. Apple’s public NSWorkspace API
sets image files; it does not select the generated Macintosh provider. The
undocumented WallpaperAgent store is the viable approach for these exact targets.

Read directly on this Mac:
- Store: `~/Library/Application Support/com.apple.wallpaper/Store/Index.plist`.
  It is readable without Full Disk Access in this session.
- `AllSpacesAndDisplays` and `SystemDefault` both have `Type=individual`,
  separate Desktop and Idle dictionaries; Displays and Spaces are empty.
- Macintosh provider: `com.apple.wallpaper.choice.macintosh`. Inner binary plist:
  `{colorScheme: darkGray, appearanceMode: dark}`. Preserve this configuration.
- Sonoma Evening maps from English catalog label `S013_C001_F01_NAME` to UUID
  `94DAB450-A650-4DFC-99B2-A0F0D8AD6649` in Apple's local `entries.json`.
- The 560 MB video already exists at
  `/Library/Application Support/com.apple.idleassetsd/Customer/4KSDR240FPS/94DAB450-A650-4DFC-99B2-A0F0D8AD6649.mov`.
- Sonoma provider is `com.apple.wallpaper.choice.aerials`; Configuration is
  binary plist data containing `{assetID: <UUID>}`.

Research references:
- https://developer.apple.com/documentation/appkit/nsworkspace/setdesktopimageurl(_:for:options:)
- https://github.com/JohnCoates/Aerial/issues/1332
- https://github.com/AerialScreensaver/PaperSaver (store write, agent restart,
  settle, readback and rollback; its current library has not tested macOS 15).

## Files and entry point

1. Replace the old `wallpaper-toggle.applescript` with executable
   `wallpaper-toggle.sh`. Keep Raycast title `Toggle Wallpaper`,
   package Wallpaper, standard hash metadata, compact output, no arguments needed.
2. Shell wrapper resolves its own directory and invokes `/usr/bin/python3` with
   `wallpaper/toggle.py`. Python is present on this Mac via Command Line Tools.
   No third-party packages or tools are installed.
3. Python helper uses only the standard library. Add README with mechanisms,
   prerequisites, limits, sources, and exact verification evidence when known.
4. The old command file is task-created; remove it to avoid duplicate commands.

## Selection and preservation

- Limit live execution to macOS 15; a new OS major must be reviewed first.
- Discover and validate Sonoma's unique ID against the local Apple catalog and
  English labels. Require its full-size local movie; no downloads or thumbnails.
- Preserve the exact native Macintosh Content from the current store in
  `~/.local/state/raycast-wallpaper-toggle/macintosh.plist` when present. Reuse it
  on the reverse toggle. Observed darkGray/dark config is a fallback only when
  no saved/current Macintosh choice exists.
- Enumerate configuration nodes only at documented observed shapes:
  AllSpacesAndDisplays, SystemDefault, Displays/<id>, Spaces/<id>/Default,
  Spaces/<id>/Displays/<id>. Validate dictionary shape and known Type values.
- If all explicit desktop selections (excluding the SystemDefault fallback)
  are Macintosh, choose Sonoma Evening. Otherwise choose Macintosh. Thus an
  unrelated/mixed wallpaper state deterministically switches to Macintosh.
- Update Desktop content on each node with a Desktop selection; keep other
  metadata, Space/display identities, and all unrelated keys intact.
- For Type=linked, preserve the effective old Linked choice as Idle, remove
  Linked, set Type=individual, and set Desktop to the chosen target. Do not change
  effective screen saver choice. Leave idle-only nodes alone.
- Replace Choices and disable wallpaper shuffling using the store's `$null`
  Shuffle representation. Update Desktop LastSet/LastUse with current UTC.
- Fail before mutation for unsupported/corrupt shape or missing assets.

## Transaction

- Use a nonblocking `fcntl.flock` on a command-specific file to reject overlap.
- Save exact original bytes in a unique timestamped backup under the command's
  state/backups directory (private permissions).
- Validate binary plist serialization by reading it back before installation.
- Before writing, check the source bytes still equal the read snapshot. If they
  changed, stop and let the next invocation retry.
- Write a temporary file beside Index.plist, retain original file permissions,
  flush/fsync and atomically replace the file. Clean up own temporary files.
- Restart only this user's exact `WallpaperAgent` process via macOS pkill or
  killall. Do not restart Dock, Finder, or System Settings. If restart cannot be
  requested, restore the prior store and report failure.
- Wait a bounded interval (maximum about 8 seconds) for agent relaunch and stable
  readback. Require a new agent PID, the desired Desktop contents, and preserved
  effective Idle content. Recheck after a short stable interval.
- On failure, restore the backup and restart WallpaperAgent, and report the
  backup path. If the store differs in unrelated settings due to a concurrent
  outside edit, do not blindly overwrite those edits; report a conflict and
  preserve the backup for recovery. Never claim a renderer/visual verification
  from plist readback alone.
- Cache Macintosh choice only after successful application.

## Diagnostics and validation

- Default action toggles. Offer `--status` and `--dry-run` (read-only) for diagnosis,
  and `--set macintosh|sonoma-evening` for deterministic recovery/integration work.
- Print the resulting wallpaper name and clear actionable errors.
- Add focused standard-library unittest fixtures for both toggle directions,
  round-trip preservation of distinct Idle settings, linked splitting, nested
  overrides/idle-only entries, malformed schema, asset validation, and atomic
  write/rollback failures with mocked process control. No tests operate on the
  live store.
- Parent reviews code, runs focused tests, then performs real native switching
  in both directions. Compare saved screen saver content before/after and inspect
  agent/renderer state, plus NSWorkspace desktop URL if useful. End on the user's
  original Macintosh selection. No screen capture or UI permissions are needed.

## Result

Implemented and checked on macOS 15.7.4. Thirteen fixture tests passed. Live
Macintosh → Sonoma Evening → Macintosh transitions succeeded through the shell
wrapper, with original Desktop Content restored and separate Idle Content
preserved. On this Sequoia version the aerial provider runs in
`WallpaperVideoExtension`, which was observed holding the exact Sonoma Evening
movie open. NSWorkspace's desktop URL returns DefaultDesktop.heic for these
providers, so it is not useful evidence of their active render content.
