#!/bin/sh
set -eu

source_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build_dir="$source_dir/.build"
mkdir -p "$build_dir"
staging=$(mktemp -d "$build_dir/.camera.XXXXXX")
trap 'rm -rf "$staging"' EXIT

app="$staging/FocusProofCamera.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Focus Proof Camera</string>
  <key>CFBundleIdentifier</key><string>com.focus.proof-camera</string>
  <key>CFBundleExecutable</key><string>FocusProofCamera</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>NSCameraUsageDescription</key><string>Use your Mac’s camera to take a photo or record a video without sound that you can attach as proof.</string>
</dict>
</plist>
EOF
cat > "$staging/camera.entitlements" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.device.camera</key><true/>
</dict>
</plist>
EOF
/usr/bin/xcrun clang -O2 -Wall -Wextra -fobjc-arc -mmacosx-version-min=14.0 \
  -framework AppKit -framework AVFoundation -framework CoreGraphics -framework CoreImage \
  -framework CoreMedia -framework CoreVideo -framework ImageIO \
  "$source_dir/camera.m" -o "$app/Contents/MacOS/FocusProofCamera"
/usr/bin/codesign --force --sign - --entitlements "$staging/camera.entitlements" "$app"

destination="$build_dir/FocusProofCamera.app"
if [ -d "$destination" ]; then mv "$destination" "$staging/previous.app"; fi
if ! mv "$app" "$destination"; then
  if [ -d "$staging/previous.app" ]; then mv "$staging/previous.app" "$destination"; fi
  exit 1
fi
