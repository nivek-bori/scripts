#!/bin/sh
# Builds FocusMeditationPicker.app (the Photos and file picker for the meditation check) into picker/.build.
set -eu

source_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build_dir="$source_dir/.build"
mkdir -p "$build_dir"
staging=$(mktemp -d "$build_dir/.picker.XXXXXX")
trap 'rm -rf "$staging"' EXIT

app="$staging/FocusMeditationPicker.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Focus Meditation Picker</string>
  <key>CFBundleIdentifier</key><string>com.focus.meditation-picker</string>
  <key>CFBundleExecutable</key><string>FocusMeditationPicker</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

/usr/bin/xcrun swiftc -O -target "$(uname -m)-apple-macosx14.0" \
  "$source_dir/main.swift" -o "$app/Contents/MacOS/FocusMeditationPicker"
/usr/bin/codesign --force --sign - "$app"

destination="$build_dir/FocusMeditationPicker.app"
if [ -d "$destination" ]; then mv "$destination" "$staging/previous.app"; fi
if ! mv "$app" "$destination"; then
  if [ -d "$staging/previous.app" ]; then mv "$staging/previous.app" "$destination"; fi
  exit 1
fi
