#!/bin/sh
# Builds the Focus proof media helper (file picker, movie sampler, screen recorder) into ../.build.
set -eu

source_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build_dir="$source_dir/../.build"
mkdir -p "$build_dir"
staging=$(mktemp -d "$build_dir/.media.XXXXXX")
trap 'rm -rf "$staging"' EXIT

app="$staging/FocusProofMedia.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Focus Proof Media</string>
  <key>CFBundleIdentifier</key><string>com.focus.proof-media</string>
  <key>CFBundleExecutable</key><string>FocusProofMedia</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

/usr/bin/xcrun swiftc -O -target "$(uname -m)-apple-macosx15.0" \
  "$source_dir/main.swift" -o "$app/Contents/MacOS/FocusProofMedia"
/usr/bin/codesign --force --sign - "$app"

destination="$build_dir/FocusProofMedia.app"
if [ -d "$destination" ]; then mv "$destination" "$staging/previous.app"; fi
if ! mv "$app" "$destination"; then
  if [ -d "$staging/previous.app" ]; then mv "$staging/previous.app" "$destination"; fi
  exit 1
fi
