# Auto Manage Applications implementation plan

## Interface
- Build a private macOS Raycast view command named `manage-applications`; use Raycast's application list, icons, search, and a flat list without sections.
- Enter cycles a selected application's persisted mode: `none` → `quit` → `minimize` → `none`. Show no mode or timer for `none`; otherwise show `Auto Quit` or `Auto Minimize` and the selected duration as text accessories.
- In the action panel, offer the primary cycle action and per-application duration actions for 1, 3, 5, and 15 minutes. Default is 15 minutes, and retain a chosen duration across mode changes. Persist application identity using its bundle ID, not its display name.
- Data contract: `~/Library/Application Support/Auto Manage Applications/config.json` is UTF-8 JSON `{ "apps": { "bundle.id": { "mode": "none" | "quit" | "minimize", "minutes": 1 | 3 | 5 | 15 } } }`; absent entries are `none` and 15. Writes must replace the file atomically. The monitor must tolerate absent, malformed or partially updated files without acting on stale settings.
- On launch, provision the compiled helper to the application support directory and a per-user LaunchAgent so it starts now and at login. No changes to other services. Keep the helper and LaunchAgent install/update idempotent; report errors in the view. Request accessibility access when a minimize mode is chosen, and surface failure rather than implying permission was granted.

## Monitor
- Native Swift background process uses `NSWorkspace` notifications and foreground tracking plus a timer and a monotonic clock. Only running apps with a configured active mode are eligible. Each process is timed independently, even if a bundle has multiple processes.
- A foreground app never counts toward its timeout; on leaving the foreground its background interval starts at zero. Launch, activation, exit, setting edits, service restart and system wake must not cause an early action. After launch/restart/wake, conservatively start a new interval. Reset a timer when its mode or duration changes. Stop tracking exited processes.
- On timeout, recheck app identity, live settings, and frontmost status immediately before action. Quit gracefully through `NSRunningApplication.terminate()`, never force quit. Minimize all application windows through Accessibility; never quit as a fallback. Trigger once per inactive interval, and allow a fresh timeout after next activation. If minimization is unavailable or fails, report the error, and retry without a tight loop rather than silently succeeding.
- Listens continuously while the Raycast UI is closed and starts on subsequent logins. Never manage Raycast itself or the monitor unless explicitly configured, and never act on absent/malformed configuration.

## Verification and handoff
- Compile the Swift helper, run focused unit checks against the timing state machine including foreground/background transitions, configuration updates, restarts, and wake behavior; build and type-check the extension. Avoid exercising actions against unrelated real applications.
- Document setup, background installation, Accessibility permission, graceful quit, timer semantics, and limitations. Report whether UI and real Accessibility behavior were actually verified.
