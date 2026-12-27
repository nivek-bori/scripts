# Auto Manage Applications

- **Purpose** Automatically quit or minimize explicitly configured applications after they have remained in the background for a chosen duration, or hidden-launch them after they have been absent for that duration.
- **Requirements** macOS, Raycast, Swift command-line tools, and Accessibility permission for minimizing windows.

## Build and setup

From this directory, install dependencies and register the extension with Raycast:

```bash
npm install
npm run dev
```

- **Apply local updates** Run `npm run install:local` to rebuild the helper and install the extension into Raycast. `npm run build` only writes build artifacts to `dist/`; it does not update the installed extension.

- Open **Auto Manage Applications** in Raycast. Its first launch installs the helper in `~/Library/Application Support/Auto Manage Applications/` and provisions a per-user LaunchAgent that starts immediately and at login. The support directory keeps its existing name so current installations and settings remain compatible. The monitor continues while the command is closed.
- Select an application and cycle its mode through none → Auto Quit → Auto Minimize → Auto Open → none. **Change Interval** opens a chooser with each whole-minute duration from 1 through 15; the default is 15 minutes. Preferences are stored by bundle ID. Previously saved positive finite durations remain valid until replaced by a selection from the new chooser.
- **Auto Open** Hidden-launches an application after it has been absent for its selected interval. An already-running application is never reopened or activated. The launch requests no activation, hidden state, no addition to Recents, and no startup windows; applications control their own startup UI and may ignore the no-window request.
- **Accessibility** Auto Minimize requests permission through macOS. Approve the installed helper in System Settings → Privacy & Security → Accessibility. A prompt does not itself imply approval; check the command's status after granting access. Replacing the helper may require granting permission again.
- The installed helper supports `--accessibility-status` and `--request-accessibility`. Each prints `true` or `false` and exits successfully; the latter may show the macOS permission prompt. Running it without arguments starts the monitor.

## Timing and safety

- **Foreground** A foreground application never accumulates background time. Leaving the foreground starts a fresh interval for that process; each process is tracked separately.
- **Resets** A launch, service restart, system wake, unknown foreground application (Quit/Minimize only), or lost/invalid configuration starts a fresh interval rather than using stale time. A change to an application's mode or duration resets its timers without resetting unaffected applications. Exited processes are discarded; Auto Open tracks absence independently by bundle ID.
- **Actions** Before acting, the helper checks the current file, process identity, settings, and foreground application again. Quit uses macOS's graceful termination request, never force quit. Minimize uses Accessibility on application windows and never falls back to quitting.
- **Failures** A failed minimize is logged and retried at most once per minute while the process remains inactive. A failed quit is logged and is not repeated until a new inactive interval. A failed Auto Open launch is logged and retried no faster than once per selected interval, with a one-minute minimum. Errors are written to `~/Library/Application Support/Auto Manage Applications/monitor.log` by the LaunchAgent.
- **Scope** Only bundle IDs with an active mode are eligible, including Raycast or the helper only if explicitly configured. The helper cannot manage a process whose bundle ID or launch time is unavailable. Some applications or windows may refuse termination or minimization; permission, app-specific behavior, and unsaved-document dialogs can prevent completion.

## Configuration

The fixed UTF-8 file `~/Library/Application Support/Auto Manage Applications/config.json` has this format:

```json
{
  "apps": {
    "com.example.app": { "mode": "minimize", "minutes": 15 }
  }
}
```

- Modes are `none`, `quit`, `minimize`, and `open`; durations can be any positive finite number of minutes, including fractions, up to `Double.greatestFiniteMagnitude / 60` so conversion to seconds stays finite. Historical durations remain valid. Missing entries mean none with a 15-minute default.
- Writers must replace the file atomically. A missing, malformed, incomplete, or changing file pauses actions and clears existing intervals. Valid updates retain timers for applications whose settings did not change; the file stamp is checked again before each action.

## Focused tests

Run the standalone pure timing and configuration checks without launching the monitor or acting on applications:

```bash
swiftc swift/TimingEngine.swift swift/Configuration.swift tests/main.swift -o "${TMPDIR:-/tmp}/auto-manage-applications-tests-$$"
"${TMPDIR:-/tmp}/auto-manage-applications-tests-$$"
```

The checks cover fractional and arbitrary durations, numeric limits, foreground transitions, independent processes, settings changes, missing or invalid configuration, retries, process exit and PID reuse, restarts, wake-style resets, Auto Open absence intervals, running-app exclusion, and launch retry spacing. They do not verify the Raycast interface, the actual permission prompt, or live application actions.
