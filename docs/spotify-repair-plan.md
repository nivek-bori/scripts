# Spotify Marketplace and Reload Spotify Repair

## Requested result

- Raycast dropdown: **Default** (`default`) and **Text UI** (`textui`). Missing argument selects Default.
- Default means stock Spotify appearance with Spicetify/Marketplace and the user's existing extensions retained. Text UI enables the existing Text theme and Spotify color scheme.
- Reload does not download, install, remove, or configure extension presets. Both appearance choices leave the user's Extensions directory and configured extension list alone.
- Marketplace navigation and rendering work after repeat reloads.

## Evidence

- Spotify 1.3.14.3042 / Spicetify 2.46.7. Release notes advertise support through 1.3.9, but runtime APIs and extension controls work; version mismatch alone does not justify downgrade.
- HTML loads xpui-modules.js then xpui-snapshot.js. Both contain expanded module tables (~8.8 MB).
- Modules contains `_renderNavLinks` and Marketplace routing. Snapshot contains the chunk map but no navigation hooks, overwriting injected module definitions.
- Before the repair, `/marketplace` produced a blank main pane and the Marketplace navigation link was absent.
- Upstream SpotX commit `99318c57109d52b75577ac16986f161c49719d9e` adds `spicy_apps()` to insert navigation/router hooks into expanded snapshots.
- Current reload skips SpotX whenever backups exist. `run_spotx` always passes `--installmac`, preventing a version-preserving patch refresh.
- Spicetify Restore removes the complete Apps directory and copies only `.spa` files. Protect `xpui.bak` and `xpui.bak.info` around every restore/apply.
- Deep signing rewrites the saved `Contents/MacOS/Spotify.bak` executable and invalidates SpotX’s recorded hash. A synthetic macOS app reproduced the hash change. Signing the outer app without `--deep` preserved the backup hash and passed deep strict verification.

Sources:
- https://github.com/SpotX-Official/SpotX-Bash/commit/99318c57109d52b75577ac16986f161c49719d9e
- https://github.com/spicetify/cli/blob/v2.46.7/src/apply/apply.go
- https://github.com/spicetify/cli/blob/v2.46.7/src/cmd/backup.go

## One PR, three logical commits

### Theme selection

Files: raycast/reload-spotify.sh, spotify/run_spiced_spotify.sh, spotify/spicetify.txt.

- Add exactly the two Raycast dropdown choices and forward the argument.
- Validate value/count before downloads or mutation. Empty means default; unknown or excess arguments fail.
- Default clears current_theme/color_scheme, disables inject_css/replace_colors, skips Text downloads.
- Text UI resolves existing Text/text directory, installs missing color.ini/user.css, selects Text and Spotify scheme, enables inject_css/replace_colors explicitly.
- Keep additive extension/custom-app config and compact logged Raycast output. Use project scratch for temporary assets and logs.
- Resolve sibling setup script relative to checkout where feasible. Replace the obsolete remote clipboard fallback with a clear missing-script error; its URL lacks /spotify/ and loses arguments.
- Add no source comments except required Raycast metadata. Document appearance options.

### Existing-install compatibility refresh

Files: spotify/run_spotify.sh, spotify/run_spiced_spotify.sh.

- Add a narrow internal `run_spotx --patch-existing` mode passing --noninteractive --force --devmode --hide and selected -P path, excluding --installmac and --clearcache.
- Preserve standalone installer behavior; only missing Spotify uses its install path.
- Stage/validate all requested assets before mutations.
- Existing unpacked client: move both SpotX backups to staging, `spicetify -n restore`, restore backups, run SpotX existing-install mode. Existing packed client skips initial restore.
- Do not skip SpotX because backups exist. Force lets upstream validate/restore originals before applying fresh compatibility hooks.
- Move SpotX backups aside again around `spicetify -n backup apply`, then restore them. Trap cleanup preserves backups on failure and recreates Apps if needed.
- Enable expose_apis and Marketplace while preserving unrelated apps and leaving all extension files and configuration untouched. The earlier removal directive for the obsolete `beautiful_lyrics.mjs` alias is superseded.
- Sign the app without `--deep` to preserve the SpotX executable backup. Verify the complete app with `codesign --verify --deep --strict` before restarting.
- Post-apply guard: an expanded snapshot must contain effective custom-app navigation hooks (`_renderNavLinks`, including SpotX implementation). Chunk-map presence alone is insufficient. Fail clearly if absent, without claiming reload success. Accept equivalent direct upstream injection; do not enforce a 1.3.9 version ceiling or require the particular spotxCompat identifier.

### Targeted regression tests

Extend spotify/test_reload_marketplace.sh; add a narrow wrapper test only if necessary.

- Default/Text UI values, both-way CSS/color toggles, invalid/excess argument failures before mutation.
- Default skips Text downloads; Text/text reuse.
- No preset extension downloads, files, or extension configuration changes; preserve a user-selected extension file across repeated Default and Text UI runs.
- Unpacked restore -> patch-existing -> backup/apply -> restart; packed path omits initial restore.
- Existing-install flags exclude install/cache clearing; include force/selected path.
- Both SpotX resource backups survive phases and failures, and exist when upstream patches. The original executable backup remains intact after signing.
- Download/archive failures preserve installed state. Restore/patch/apply failures never restart or claim success.
- Expanded snapshot without navigation fails; valid hooks and conventional client pass.
- Raycast forwards selected argument and has compact success/failure output.
- Only relevant shell syntax checks and these tests; no unrelated suite or developer tools.

## Live verification

- Back up the client, Spicetify configuration, and Spicetify state before testing.
- The first live run stopped because the existing executable backup failed SpotX’s integrity check. The official executable also differed from the existing record. For this one-time recovery, verify the official Spotify 1.3.14.3042 bundle with deep, strict signature verification and check its TeamIdentifier (`2FNC3A47ZF`). Preserve the previous bundle outside the install directory, install the verified bundle, and let SpotX establish a fresh backup pair. Keep the prior integrity record and user data intact.
- Test from the repair branch before deploying to the Raycast script directory.
- Run Default, verify status/signature/extension files/config; open Marketplace in the desktop client and capture its rendered view.
- Run Text UI and capture theme plus working Marketplace; repeat reload. No music retrieval/playback needed.
- Preserve original final theme unless user selects another.
- Validate Raycast dropdown in-app where available, otherwise distinguish metadata validation from UI proof.
- Deploy reviewed files to actual Raycast checkout only after checking unrelated edits. Create PR with evidence for requested audit workflow.

Earlier live verification included automatic Shuffle+, Scannables, and Beautiful Lyrics installation. That preset behavior and its related live results are superseded by the user's latest request: reloads must leave extensions entirely alone. Marketplace rendering, signing, backup, and SpotX compatibility findings above remain relevant.

## Scope and open points

- CLI-installed extensions can differ from Marketplace's Installed inventory. Verify runtime controls; do not synthesize inventory or duplicate loaders.
- No decision blocks code. If upstream repatch fails at runtime, investigate actual error before proposing downgrade.
- No package manager, updater, dependency addition, or unrelated refactor.
