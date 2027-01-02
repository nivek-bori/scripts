# Auto Manage Applications

- **Purpose** Set independent background timers for Auto Quit and Auto Minimize, an absence timer for Auto Open, and a window rule for Auto Maximize.
- **Requirements** macOS, Raycast, and Swift command-line tools. Auto Minimize requires Accessibility permission for the helper. Auto Maximize requires Hammerspoon with the `maximize-on-launch` module loaded and Hammerspoon's own Accessibility permission.

## Build and setup

- **Signing certificate (once per Mac)** The build signs the helper with a certificate named `Auto Manage Applications Local Signing`, so the Accessibility grant survives rebuilds. Create it in Keychain Access → Certificate Assistant → Create a Certificate, with Identity Type **Self Signed Root** and Certificate Type **Code Signing**. Choose **Let me override defaults** and set a validity of 3650 days; the default is one year. The build fails without it. Replacing the certificate requires granting Accessibility again. Any process running as you that can use this certificate could sign a program that inherits the grant.

From this directory, install dependencies and register the extension with Raycast:

```bash
npm install
npm run install:local
```

- **Install or update locally** `npm run install:local` rebuilds the helper, builds into Raycast's installed extension directory, and explicitly requests persistent registration after the build. The build's `build-refresh` notification only updates an already registered extension. `npm run build` writes distribution artifacts to `dist/` in this project.
- **Develop locally** Run `npm run dev`, wait for the build to succeed, then press Ctrl-C. The registration persists without a running development server. Keep this project directory at its registered path.
- **Verify registration** The installer prints `Raycast registration requested` when macOS accepts the URL. Open **Auto Manage Applications** in Raycast to verify that the command is discoverable and launches. Its first launch installs the helper in `~/Library/Application Support/Auto Manage Applications/` and provisions a per-user LaunchAgent that starts immediately and at login. The support directory keeps its existing name so current installations and settings remain compatible. The monitor continues while the command is closed.
- **Accessibility** Auto Minimize requests permission through macOS. Approve the installed helper in System Settings → Privacy & Security → Accessibility, named **System & App Protection Override** on macOS 27. When first moving from an unsigned build, remove any old `auto-manage-helper` entry before approving. A prompt does not itself imply approval; check the command's status after granting access. A rebuild signed with the same certificate keeps the grant.
- The installed helper supports `--accessibility-status` and `--request-accessibility`. Each prints `true` or `false` and exits successfully; the latter may show the macOS permission prompt. Running it without arguments starts the monitor.

## Raycast controls

- **Enter on an app** Opens Auto Quit, Auto Minimize, Auto Open, and Auto Maximize in that order. The application list summarizes enabled rules, for example `Auto Maximize  ·  Minimize 5 min  ·  Quit 30 min`.
- **Enter on a rule** Toggles it in place. Enabled timed rules show their interval and enabled Auto Maximize shows a checkmark. Each timed rule retains its last saved interval while disabled.
- **Quit and Open** Turning Quit or Open on turns the other off. Turning either off leaves the other unchanged. Both may be disabled together.
- **Cmd+Enter on a timed rule** Opens **Change Interval**, even while that rule is disabled. Choose 1–15 whole minutes, 30 minutes, or 1, 2, 3, 5, or 24 hours. The current value is also available if it falls outside those choices. A successful save returns to the rule list. The default for each timed rule is 15 minutes.

## Timing and safety

- **Foreground** A foreground application never accumulates background time. Leaving the foreground starts a fresh interval for that process; each process is tracked separately.
- **Independent timers** Changing an enabled flag or duration resets the affected rule's timer. An unchanged sibling rule keeps its timer. When Minimize and Quit are both due for one process, Minimize is attempted first.
- **Resets** Process launch, service restart, system wake, and unavailable or invalid configuration start fresh intervals. An unknown foreground application resets the Quit and Minimize timers. Exited processes are discarded.
- **Background work** The helper checks enabled timed rules every second and queries macOS only for apps with those rules. Quit and Minimize still require a live process identity. Valid decoded configuration is reused while the full file stamp matches, and actions still perform an uncached configuration read and fresh process checks.
- **Actions** Before acting, the helper checks the current file, process identity, settings, and foreground application again. Quit uses macOS's graceful termination request, never force quit. Minimize uses Accessibility on application windows and never falls back to quitting.
- **Auto Open** Tracks absence by bundle ID and requests a hidden, nonactivating launch after the saved interval. It skips running apps. The launch requests no Recents entry or startup windows. Apps control their startup UI and may open windows anyway.
- **Auto Maximize** Hammerspoon maximizes eligible windows when they open, including when an application launches. It waits briefly for layout to settle and keeps each window in the normal desktop space. When the module loads, it also processes eligible existing windows. Edits apply to future window events.
- **Failures** A failed minimize is logged and retried at most once per minute while the process remains inactive. A failed quit is logged and is not repeated until a new inactive interval. A failed Auto Open launch is logged and retried no faster than once per selected interval, with a one-minute minimum. Errors are written to `~/Library/Application Support/Auto Manage Applications/monitor.log` by the LaunchAgent.
- **Scope** The Swift helper runs enabled timed rules for configured bundle IDs. Quit and Minimize require a process with an identifiable bundle ID and launch time. Permissions, app behavior, and unsaved-document dialogs can prevent completion.

## Configuration

The fixed UTF-8 file `~/Library/Application Support/Auto Manage Applications/config.json` has this format:

```json
{
  "apps": {
    "com.example.app": {
      "quit": { "enabled": true, "minutes": 30 },
      "minimize": { "enabled": true, "minutes": 5 },
      "open": { "enabled": false, "minutes": 15 },
      "maximize": { "enabled": true }
    }
  }
}
```

- **Timed rules** Each app entry requires three timed rules. Durations may be any positive finite number of minutes, including fractions, up to `Double.greatestFiniteMagnitude / 60`. Quit and Open may both be disabled. A file that enables both is invalid. Missing apps start with all timed rules disabled and 15 minutes per rule.
- **Legacy entries** An older `{ "mode": "minimize", "minutes": 30 }` entry loads with Minimize enabled and 30 minutes saved for all three timed rules. Legacy `quit` and `open` enable only their named rule, and `none` leaves all timed rules disabled. Old and new entries can coexist for different apps in one file. Opening the command leaves the file untouched. Saving an edit writes the timed-rule format and preserves entries for unlisted apps.
- **Maximize fallback** An absent app entry or omitted `maximize` uses exact app names: Blob, Notion, Dia, Whiteboard, and Grok Build. An explicit `maximize.enabled` overrides that fallback. Editing an app saves its effective Maximize choice explicitly.
- **File handling** Raycast writes via atomic file replacement. A missing, malformed, incomplete, or changing file pauses the Swift helper's actions and clears its intervals. The helper rechecks the file stamp before acting.

## Focused tests

Run the configuration, Raycast action, and standalone Swift timing checks without launching the monitor:

```bash
node --test tests/config.test.cjs tests/ui.test.cjs
./node_modules/.bin/tsc --noEmit
python3 tests/maximize_test.py
swiftc swift/TimingEngine.swift swift/Configuration.swift swift/ScreenOffPolicy.swift swift/Monitor.swift tests/main.swift -o "${TMPDIR:-/tmp}/auto-manage-applications-tests-$$"
"${TMPDIR:-/tmp}/auto-manage-applications-tests-$$"
```

The Raycast checks use a scratch config and exercise action props and navigation with mocks. The Python test uses the installed Hammerspoon LuaSkin library to run the maximize module with mocked Hammerspoon APIs. Native Raycast rendering, macOS prompts, and live window actions require separate testing.

## Screen-off cleanup

An optional screen-off policy can request graceful termination of Dia, Notion, Whiteboard, MyDay, Spotify, Finder, Messages and Obsidian when all online displays go to sleep. Apps stay closed after wake. Selected IDs remain suppressed from Auto Open until they activate while screens are awake. Zoom, OBS and Blob are excluded. See [screen-off cleanup](../../docs/screen-off-app-cleanup.md) for configuration, limits and verification details.
