# Auto Open and interval picker

## Behavior
- Extend mode cycle: Off → Auto Quit → Auto Minimize → Auto Open → Off.
- Auto Open starts an app after it has been absent for its selected interval. An already-running app is never reopened or activated.
- Launch via NSWorkspace with activates=false, hides=true, and addsToRecentItems=false; supply the Apple-event login-item launch hint to suppress untitled windows. These request a hidden, nonactivating launch; apps control their own startup UI and may ignore the no-window request.
- Track absence per bundle ID independently of existing process timers. Reset on app return, changed settings, invalid configuration, sleep/wake, or restart. Retry unsuccessful launches no faster than once per selected interval (at least one minute). Suppress overlapping async launches.
- Recheck current configuration and running applications immediately before launch. Resolve installed application by bundle ID. Log launch failures without touching foreground apps.
- Interval chooser contains each integer 1–15 minutes; remove Custom Interval form/action. Preserve valid historical durations until the user chooses a replacement.

## Files and ownership
- UI worker: src/config.ts, src/manage-applications.tsx, package.json, README.md. Add open mode validation/labels/cycle; remove custom form/imports; document semantics and app-controlled window limitation.
- Main agent: swift/TimingEngine.swift, swift/Monitor.swift, tests/main.swift. Add pure absence scheduler, integrate with monitor/reset paths, launch safely, add focused regression cases.

## Validation
- Existing timing/configuration checks plus absence interval boundary, running-app exclusion, settings/reset behavior, retry spacing, and open-mode decoding.
- TypeScript check and production build, including Swift helper compilation.
- Avoid launching or quitting the user's real applications for a test; live app-specific window behavior remains unverified.
- Existing extension installation picks up rebuilt helper when Manage Applications opens.
