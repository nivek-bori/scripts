# Screen-off application cleanup

## Behavior

When every online display reports asleep after an awake-to-asleep transition, the helper requests graceful termination once for each running process with one of these exact bundle IDs:

| Application | Bundle ID |
| --- | --- |
| Dia | `company.thebrowser.dia` |
| Notion | `notion.id` |
| Whiteboard | `local.whiteboard.desktop` |
| MyDay | `com.pedanticdesign.myday` |
| Spotify | `com.spotify.client` |
| Finder | `com.apple.finder` |
| Messages | `com.apple.MobileSMS` |
| Obsidian | `md.obsidian` |

Zoom (`us.zoom.xos`), OBS (`com.obsproject.obs-studio`) and Blob are excluded. Whiteboard variants sharing its bundle ID are each considered by process identity (PID plus launch time).

Requests use macOS's normal terminate request. The helper does not force quit, send signals, dismiss save prompts or wait for an application to exit. An accepted request is not proof of exit; a later matching termination notification is logged separately. A refusal or save prompt leaves the app running and does not cause a retry during that dark cycle. An app launched after the one-time pass is left alone. Wake does not reopen apps.

A selected app stays suppressed from Auto Open after wake and across helper restarts. Its suppression clears when it activates while screens are awake. This includes programmatic activation, because the observable boundary is the activation event rather than a physical click. Background launches do not clear suppression. The app's existing Auto Open rule may then begin a new absence interval.

## Opt-in files

The parent installer can enable the feature with `~/Library/Application Support/Auto Manage Applications/screen-off-policy.json`:

```json
{"version":1,"enabled":true,"bundleIDs":["company.thebrowser.dia","notion.id","local.whiteboard.desktop","com.pedanticdesign.myday","com.spotify.client","com.apple.finder","com.apple.MobileSMS","md.obsidian"]}
```

Missing or disabled policy means no screen-off requests. Policy input must be a regular, non-symlink file no larger than 64 KiB, with version 1, a Boolean `enabled`, and nonempty unique bundle-ID strings. Invalid policy pauses screen-off actions. The independent `screen-off-state.json` stores versioned Auto Open suppression; the helper writes it atomically with mode `0600`. If state persistence fails before a pass, no apps are asked to quit. Invalid state conservatively suppresses currently selected IDs.

The helper watches settings through its existing one-second tick and processes only file changes. Policy removal, disablement or narrowing persistently releases suppression for removed IDs, including at startup. Invalid policy retains approved persisted suppression; if state cannot be read either, all eight approved IDs are conservatively suppressed without overwriting the invalid files. No timed-rule `config.json` format changes.

## Auto Open and timed rules

Suppressed IDs are removed before Auto Open absence timing and checked again before launch, including stale due work. A screen-off request for a process prevents another configured Auto Quit request for that identity in the same dark cycle. Other apps retain their existing configured behavior.

NSWorkspace Auto Open uses `createsNewApplicationInstance = false`; its completion may refer to an independently launched existing instance. The callback does not prove that the helper owns the returned process, so an ambiguous completion during a dark cycle is left running and logged. Ordinary awake completion rate-limiting remains unchanged.

## Display and hardware boundary

The helper uses public workspace screen notifications and Core Graphics online-display sleep state, and requires all online displays to be asleep. Startup establishes a baseline without requesting quits. Unknown startup queries and delayed wake confirmation retry on the existing timer. A wake notification immediately disarms the previous dark cycle. This is display sleep, not system sleep alone.

A Studio Display was not attached during research. The display is wall-powered and can supply up to 96 W to the Mac, so disconnecting it could reduce battery life. This feature adds no display-disconnect, USB-ejection, private display API or power-mode behavior.

## Verification boundary

Automated tests use fake process identities and isolated files; they do not send live termination requests. A physical screen-off test was not performed because it would close selected apps and may interrupt app-dependent work. Graceful termination remains subject to each app's normal save and confirmation behavior.
