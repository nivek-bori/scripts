#!/bin/bash
set -euo pipefail
umask 077

source_dir="$(cd -- "$(/usr/bin/dirname "$0")" && pwd -P)"
label=com.nivekbori.raycast.lid-sleep
app_dir="$HOME/Library/Application Support/Raycast Lid Sleep"
agent_dir="$HOME/Library/LaunchAgents"
agent_plist="$agent_dir/$label.plist"
domain="gui/$(/usr/bin/id -u)"
service="$domain/$label"

build_root="$HOME/tmp/blob/mac-phone-sleep-d17d2cb1"
/bin/mkdir -p "$build_root"
work_dir="$(/usr/bin/mktemp -d "$build_root/build.XXXXXX")"
trap '/bin/rm -rf -- "$work_dir"' EXIT

bundle="$work_dir/Phone Sleep.app"
/bin/mkdir -p "$bundle/Contents/MacOS"
/usr/bin/xcrun swiftc -O -module-cache-path "$work_dir/modules" \
  "$source_dir/main.swift" "$source_dir/ControllerSchedule.swift" "$source_dir/BrightnessCycle.swift" "$source_dir/SleepDeadline.swift" \
  "$source_dir/PresencePolicy.swift" "$source_dir/PhonePresence.swift" "$source_dir/BluetoothConnectionCheck.swift" \
  -framework IOBluetooth -framework AppKit -framework SystemConfiguration \
  -o "$bundle/Contents/MacOS/lid-watcher"

info="$bundle/Contents/Info.plist"
/usr/bin/plutil -create xml1 "$info"
/usr/bin/plutil -insert CFBundleIdentifier -string "$label" "$info"
/usr/bin/plutil -insert CFBundleExecutable -string lid-watcher "$info"
/usr/bin/plutil -insert CFBundleName -string 'Phone Sleep' "$info"
/usr/bin/plutil -insert CFBundlePackageType -string APPL "$info"
/usr/bin/plutil -insert CFBundleShortVersionString -string 1.0 "$info"
/usr/bin/plutil -insert CFBundleVersion -string 1 "$info"
/usr/bin/plutil -insert LSUIElement -bool true "$info"
/usr/bin/plutil -insert NSBluetoothAlwaysUsageDescription -string 'Check whether your iPhone nb is nearby to decide whether your closed Mac should sleep.' "$info"
/usr/bin/plutil -insert NSBluetoothPeripheralUsageDescription -string 'Check whether your iPhone nb is nearby to decide whether your closed Mac should sleep.' "$info"
/usr/bin/plutil -insert NSLocalNetworkUsageDescription -string 'Check nb.local on your Wi-Fi network to decide whether your closed Mac should sleep.' "$info"
/usr/bin/plutil -lint -s "$info"
/usr/bin/codesign --force --sign - "$bundle"

plist="$work_dir/$label.plist"
/usr/bin/plutil -create xml1 "$plist"
/usr/bin/plutil -insert Label -string "$label" "$plist"
/usr/bin/plutil -insert ProgramArguments -array "$plist"
/usr/bin/plutil -insert ProgramArguments.0 -string /usr/bin/open "$plist"
/usr/bin/plutil -insert ProgramArguments.1 -string -W "$plist"
/usr/bin/plutil -insert ProgramArguments.2 -string "$app_dir/Phone Sleep.app" "$plist"
/usr/bin/plutil -insert ProgramArguments.3 -string --args "$plist"
/usr/bin/plutil -insert ProgramArguments.4 -string "$app_dir/restore-brightness.json" "$plist"
/usr/bin/plutil -insert LimitLoadToSessionType -string Aqua "$plist"
/usr/bin/plutil -insert KeepAlive -bool true "$plist"
/usr/bin/plutil -insert Umask -integer 63 "$plist"
/usr/bin/plutil -insert ThrottleInterval -integer 5 "$plist"
/usr/bin/plutil -lint -s "$plist"

/bin/mkdir -p "$app_dir" "$agent_dir"
if [[ "${1:-}" == --build-only ]]; then
  /bin/mkdir -p "$build_root/staged"
  /usr/bin/ditto "$bundle" "$build_root/staged/Phone Sleep.app"
  /usr/bin/install -m 600 "$plist" "$build_root/staged/$label.plist"
  echo "$build_root/staged/Phone Sleep.app"
  exit 0
fi
if [[ -n "${1:-}" ]]; then
  echo 'Usage: install.sh [--build-only]' >&2
  exit 64
fi
if /bin/launchctl print "$service" >/dev/null 2>&1; then
  /bin/launchctl bootout "$service"
fi
/usr/bin/python3 - "$app_dir/Phone Sleep.app/Contents/MacOS/lid-watcher" <<'PY'
import os
import signal
import subprocess
import sys
import time

executable = sys.argv[1]
uid = str(os.getuid())


def watcher_pids():
    listing = subprocess.check_output(
        ["/bin/ps", "-ww", "-U", uid, "-o", "pid=,comm="], text=True
    )
    pids = set()
    for row in listing.splitlines():
        fields = row.split(maxsplit=1)
        if len(fields) == 2 and fields[1] == executable:
            pids.add(int(fields[0]))
    return pids


for pid in watcher_pids():
    if pid in watcher_pids():
        try:
            os.kill(pid, signal.SIGTERM)
        except ProcessLookupError:
            pass

deadline = time.monotonic() + 5
while watcher_pids():
    remaining = deadline - time.monotonic()
    if remaining <= 0:
        sys.exit("Phone Sleep is still running. Installation stopped before replacing the app.")
    time.sleep(min(0.1, remaining))
PY
/usr/bin/ditto "$bundle" "$app_dir/Phone Sleep.app"
/bin/ln -sfn "$app_dir/Phone Sleep.app/Contents/MacOS/lid-watcher" "$app_dir/lid-watcher"
/usr/bin/install -m 600 "$plist" "$agent_plist"
/bin/launchctl bootstrap "$domain" "$agent_plist"
/bin/launchctl kickstart "$service"

echo 'Installed Phone Sleep with the existing lid brightness watcher.'
