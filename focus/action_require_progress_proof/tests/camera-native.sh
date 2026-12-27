#!/bin/sh
# Builds the proof camera and checks it without opening the camera: signing, Info.plist,
# a synthetic movie through the recording's writer, the window's layout, and argument checks.
#   sh action_require_progress_proof/tests/camera-native.sh
set -eu

source_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/focus-camera-native.XXXXXX")
trap '/bin/rm -rf "$scratch"' EXIT

/bin/sh "$source_dir/photo_camera/build_camera.sh"
app="$source_dir/photo_camera/.build/FocusProofCamera.app"
camera="$app/Contents/MacOS/FocusProofCamera"
/usr/bin/codesign --verify --strict "$app"
/usr/bin/codesign -d --entitlements :- "$app" 2>/dev/null | grep -q 'com.apple.security.device.camera'

plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist"; }
[ "$(plist CFBundleIdentifier)" = 'com.focus.proof-camera' ]
[ "$(plist CFBundleVersion)" = '3' ]
[ "$(plist NSCameraUsageDescription)" = 'Use your Mac’s camera to take a photo or record a video without sound that you can attach as proof.' ]

# The recording's writer, fed synthetic frames.
"$camera" --write-test "$scratch/test.mov"
swift "$source_dir/tests/camera_movie.swift" "$scratch/test.mov"

# The window's layout in each state, rendered off screen.
mkdir "$scratch/snapshots"
for state in photo video recording; do
  "$camera" --layout-snapshot "$scratch/snapshots/$state.png" "$state"
  width=$(sips -g pixelWidth "$scratch/snapshots/$state.png" | awk '/pixelWidth/ { print $2 }')
  height=$(sips -g pixelHeight "$scratch/snapshots/$state.png" | awk '/pixelHeight/ { print $2 }')
  [ $((width * 412)) -eq $((height * 544)) ] && [ "$width" -ge 544 ]
  cp "$scratch/snapshots/$state.png" "/tmp/focus-camera-$state.png"
done
[ "$(shasum "$scratch/snapshots/photo.png" | cut -d' ' -f1)" != "$(shasum "$scratch/snapshots/video.png" | cut -d' ' -f1)" ]
[ "$(shasum "$scratch/snapshots/video.png" | cut -d' ' -f1)" != "$(shasum "$scratch/snapshots/recording.png" | cut -d' ' -f1)" ]

# Invalid arguments are refused before any window or camera.
refused() {
  if "$camera" "$@" 2>/dev/null; then
    echo "camera-native: accepted invalid arguments: $*" >&2
    exit 1
  fi
}
refused
refused --write-test
refused --write-test "$scratch/a.mov" extra
refused --layout-snapshot "$scratch/bad.png"
refused --layout-snapshot "$scratch/bad.png" bogus
refused --bogus "$scratch/x"
refused "$scratch/a.jpg" "$scratch/a.mov" extra
[ ! -e "$scratch/a.mov" ] && [ ! -e "$scratch/bad.png" ]

printf '%s\n' 'camera-native: signed camera, Info.plist, synthetic H.264 movie without audio, three layout snapshots (/tmp/focus-camera-{photo,video,recording}.png), and invalid arguments passed'
