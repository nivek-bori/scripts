#!/bin/bash
set -euo pipefail
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
export fixture
fixture=$(mktemp -d "${TMPDIR:-/tmp}/spotify-marketplace.XXXXXXXX")
trap 'rm -rf -- "$fixture"' EXIT
export PATH="$fixture/bin:$PATH"
export spotify_path="$fixture/Spotify.app/Contents/Resources"
marketplace="$fixture/config/CustomApps/marketplace"
unrelated="$fixture/config/CustomApps/unrelated"
archive="$fixture/archive/marketplace-dist"
mkdir -p "$fixture/bin" "$archive" "$spotify_path/Apps" "$unrelated"
touch "$spotify_path/Apps/xpui.bak" "$spotify_path/Apps/xpui.spa"
printf '%s\n' unrelated > "$unrelated/index.js"
cat > "$fixture/run_spotify.sh" <<'STUB'
with_spotify_lock() { "$@"; }
run_spotx() { return 99; }
STUB
sed 's|/usr/bin/codesign|true|g' "$script_dir/run_spiced_spotify.sh" > "$fixture/run_spiced_spotify.sh"
cat > "$fixture/bin/curl" <<'STUB'
#!/bin/bash
if [[ "$7" == https://github.com/spicetify/marketplace/releases/latest/download/marketplace.zip ]]; then
    [[ "${fail_download:-}" != yes ]] || exit 22
    cp "$fixture/marketplace.zip" "$6"
else
    printf '%s\n' "$7" > "$6"
fi
STUB
cat > "$fixture/bin/spicetify" <<'STUB'
#!/bin/bash
case "$*" in
    -c) printf '%s\n' "$fixture/config/config-xpui.ini" ;;
    'config spotify_path') printf '%s\n' "$spotify_path" ;;
    *) printf '%s\n' "$*" >> "$fixture/cli.log" ;;
esac
STUB
chmod +x "$fixture/bin/curl" "$fixture/bin/spicetify"

for asset in index.js extension.js manifest.json style.css README.md; do
    printf '%s\n' "$asset" > "$archive/$asset"
done
(cd "$archive/.." && zip -qr "$fixture/marketplace.zip" marketplace-dist)
for attempt in first rerun; do
    : > "$fixture/cli.log"
    bash "$fixture/run_spiced_spotify.sh"
    diff -r "$archive" "$marketplace"
    [[ $(cat "$unrelated/index.js") == unrelated ]]
    [[ $(sed -n '1p' "$fixture/cli.log") == *'custom_apps marketplace '* ]]
    [[ $(tail -n +2 "$fixture/cli.log") == $'-n backup apply\nrestart' ]]
    printf 'Passed %s install\n' "$attempt"
done

cp -R "$marketplace" "$fixture/installed"
for mode in failed incomplete; do
    export fail_download=no
    if [[ "$mode" == failed ]]; then
        fail_download=yes
    else
        printf '%s\n' replacement > "$archive/index.js"
        rm -- "$archive/style.css" "$fixture/marketplace.zip"
        (cd "$archive/.." && zip -qr "$fixture/marketplace.zip" marketplace-dist)
    fi
    : > "$fixture/cli.log"
    if bash "$fixture/run_spiced_spotify.sh" > "$fixture/failure.log" 2>&1; then
        printf 'Expected %s download to stop setup\n' "$mode" >&2
        exit 1
    fi
    diff -r "$fixture/installed" "$marketplace"
    [[ ! -s "$fixture/cli.log" && -f "$spotify_path/Apps/xpui.bak" ]]
    [[ -z $(find "$fixture/config" -name '.spotify-assets.*' -print) ]]
    printf 'Passed %s download\n' "$mode"
done
