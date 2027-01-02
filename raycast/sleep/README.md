# Phone-aware lid sleep

With the lid closed, request system sleep when the iPhone is nearby, or when the Mac is on battery power and its battery is at most 20%. While the Mac is on AC power, the battery cutoff does not apply. Otherwise prevent system sleep, including lid-triggered sleep. With the lid open, never request system sleep automatically. Keep-awake must be armed before closing the lid to avoid racing macOS.

When automatic prevention successfully starts with the lid open, the watcher requests display sleep once using `pmset displaysleepnow`. This request can also affect attached displays. Keyboard or mouse activity wakes the display normally, and the watcher leaves it awake while the same override remains active. The Mac stays awake throughout.

Nearby means a fresh positive from either sensor:

- Wi-Fi: resolve the confirmed phone `nb.local`, require an on-link address on the Mac's Wi-Fi interface, and make a bounded TCP connection to the phone's existing port 62078. This verifies same-LAN reachability, not independently identical SSIDs. It does not read phone contents.
- Bluetooth: read the current Classic Bluetooth connection state for the confirmed phone address `A8:BB:56:2F:C7:CF`. An active connection establishes presence only while it is reported connected. When disconnected, run a short inquiry and accept a fresh discovery callback for that address. A locked or non-discoverable iPhone may go undetected, so an inquiry without a matching callback reports unknown. Radio state, permission, and controller power gate Bluetooth presence, and detected state changes discard previous Bluetooth results. A fresh Wi-Fi result can still establish presence when Bluetooth is unavailable.

On this Mac, launch the read-only Bluetooth status diagnostic through LaunchServices so it uses the app's Bluetooth permission:

```bash
/usr/bin/open -n -W --stdout "<result-file>" "<Phone Sleep.app path>" --args --bluetooth-status
```

Replace both placeholders with actual paths. `--bluetooth-status` reports the existing connection. `--bluetooth-check` can make one connection attempt for a paired, disconnected phone.

The watcher refreshes on sensor, power, lid, display, or settings changes. Its fallback checks run every 5 seconds while monitoring and every 30 seconds while paused, with earlier checks for manual deadlines. Open, awake displays are sampled every half second while sleep prevention is active to preserve the latest brightness. Wi-Fi and Bluetooth inquiry probes run every 10 seconds when monitoring and available, and their observations expire after 30 seconds. Both sensors report unknown with no observation age while automatic control is off or an indefinite manual override is active. The status file updates on meaningful changes and can be up to a minute old when values stay steady. Unknown or unavailable presence is not positive presence; the 20% battery cutoff still applies. An already-sleeping Mac does not continuously detect phone departure or automatically wake for this policy.

## Install and control

`bash install.sh` builds and installs the native watcher as `Phone Sleep.app` in `~/Library/Application Support/Raycast Lid Sleep`. It uses the existing `com.nivekbori.raycast.lid-sleep` LaunchAgent, existing brightness restoration, existing manual timer, and existing exact passwordless permissions for `pmset -a disablesleep 0` and `1`. It does not install new sudo permissions or require Amphetamine or Hammerspoon.

The LaunchAgent starts the app through LaunchServices to use its Bluetooth permission. It waits for the app to exit and restarts it if needed. Unloading the LaunchAgent stops the launcher. When replacing the app, the installer also asks the watcher to shut down normally and stops the installation if the watcher remains after five seconds.

The executable remains accessible at `~/Library/Application Support/Raycast Lid Sleep/lid-watcher`.

- `lid-watcher --enable DIRECTORY`: enable the automatic rule for that data directory.
- `lid-watcher --disable DIRECTORY`: disable automatic control and release its own sleep override.
- `lid-watcher --status DIRECTORY`: show the observed state and last action as JSON.

Here `DIRECTORY` is `~/Library/Application Support/Raycast Lid Sleep` expanded to an absolute path. macOS may ask for Bluetooth and Local Network permission for Phone Sleep.

Manual Raycast **Prevent Sleep** and **Allow Sleep** pause the automatic rule after their requested change succeeds. Re-enable the automatic rule explicitly to resume it. Existing manual deadlines retain their behavior.

Manual **Prevent Sleep** keeps the Mac awake while allowing the display to follow its normal timeout.

**Prevent Sleep** requires the installed watcher and permission to change `pmset -a disablesleep`; timed sessions require passwordless permission for both `0` and `1`. **Feign Sleep** requires a positive duration, sleeps the display, and prevents idle system sleep without requiring the watcher. Switching from Prevent Sleep to Feign Sleep restores normal system sleep policy, which may require administrator permission; Feign Sleep does not prevent lid-triggered sleep.

Media pauses only when the screen is shut. **Feign Sleep** pauses the current Now Playing media as it turns the display off. **Prevent Sleep** leaves media playing until the lid closes, then pauses it on each close while the session runs; a display that times out with the lid open does not pause. Both send pause only, never play or toggle, and nothing resumes playback later, including **Allow Sleep** and timer expiry. A failed pause does not cancel the session; **Feign Sleep** reports it in the result message. Media that does not register with macOS Now Playing is not paused.

These commands share one timer: a successful replacement stops the previous timer, and **Allow Sleep** cancels either mode. A failed replacement retains the previous PID and deadline and attempts to restore the previous power setting; a failed restoration is reported explicitly. Background startup is checked before replacement, but a later process crash cannot be prevented. Timers started by older, untracked versions of Feign Sleep cannot be recovered automatically.

Run the mocked lifecycle tests with `node --test raycast/sleep/tests/timer-lifecycle.test.cjs` from the repository root. The tests replace power commands and signals and use temporary session files and the system file lock; they do not change live power settings.

## Recovery and boundaries

The controller shares `sleep-deadline.lock` with manual commands. It records ownership before setting the global sleep override and restores only its owned setting when disabled or terminated. LaunchAgent KeepAlive restarts ordinary crashes, and restart recovery reconciles ownership.

Global `disablesleep` can outlive a process. A user LaunchAgent cannot guarantee cleanup after a hard kill followed by logout, or before login after an unexpected reboot. Normal termination cleanup and next-start recovery are implemented; this is not a system-level watchdog.

Presence failure, restricted Wi-Fi client isolation, Bluetooth restrictions, or a changed phone hostname may cause a nearby phone to appear absent. This keeps the closed Mac awake; on battery power, the low-battery cutoff still requests sleep. The operating system and hardware retain their emergency power protections.

An open-lid check cannot establish physical closed-lid performance. Verify actual closure, reopening, charger changes, and phone departure before relying on unattended operation.
