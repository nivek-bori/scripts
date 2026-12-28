#!/bin/bash
set -euo pipefail
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
scratch_root=${TMPDIR:-/tmp}/spotify-marketplace
mkdir -p "$scratch_root"
export fixture
fixture=$(mktemp -d "$scratch_root/marketplace.XXXXXXXX")
trap 'rm -rf -- "$fixture"' EXIT
export PATH="$fixture/bin:$PATH"
export spotify_path="$fixture/Spotify.app/Contents/Resources"
config="$fixture/config"
archive="$fixture/archive/marketplace-dist"
mkdir -p "$fixture/bin" "$archive" "$spotify_path/Apps" "$fixture/Spotify.app/Contents/MacOS" "$config/Themes/Text" "$config/Extensions" "$config/CustomApps/unrelated"
printf 'executable-backup\n' > "$fixture/Spotify.app/Contents/MacOS/Spotify.bak"
printf '%s\n' unrelated > "$config/CustomApps/unrelated/index.js"
printf '%s\n' legacy > "$config/Extensions/legacy.js"
printf '%s\n' user-selected > "$config/Extensions/user-selected.js"
printf '%s\n' old-color > "$config/Themes/Text/color.ini"
printf '%s\n' old-css > "$config/Themes/Text/user.css"
cat > "$fixture/run_spotify.sh" <<'STUB'
with_spotify_lock() { "$@"; }
run_spotx() {
    printf 'spotx %s\n' "$*" >> "$fixture/cli.log"
    [[ -f "$spotify_path/Apps/xpui.spa" ]] || return 21
    [[ "${fail_patch:-}" != yes ]] || return 22
}
STUB
sed -e "s|source \"\$script_dir/run_spotify.sh\"|source \"\$fixture/run_spotify.sh\"|" \
    -e 's|spotify_path=/Applications/Spotify.app/Contents/Resources|spotify_path="$fixture/Spotify.app/Contents/Resources"|' \
    -e 's|"$HOME/Applications/Spotify.app"|"$fixture/missing-user-app/Spotify.app"|' \
    -e "s|/usr/bin/codesign|$fixture/bin/codesign|g" "$script_dir/run_spiced_spotify.sh" > "$fixture/run_spiced_spotify.sh"
cat > "$fixture/bin/curl" <<'STUB'
#!/bin/bash
out=
url=
while [[ $# -gt 0 ]]; do
    case "$1" in
        --output) out=$2; shift 2 ;;
        --*) shift ;;
        *) url=$1; shift ;;
    esac
done
printf '%s\n' "$url" >> "$fixture/curl.log"
[[ "${fail_download:-}" != "$url" ]] || exit 22
if [[ "$url" == *.zip ]]; then
    cp "$fixture/marketplace.zip" "$out"
elif [[ "$url" == *SpotX-Bash/main/spotx.sh ]]; then
    cp "$fixture/spotx-stub.sh" "$out"
else
    printf '%s\n' "$url" > "$out"
fi
STUB
cat > "$fixture/bin/spicetify" <<'STUB'
#!/bin/bash
case "$*" in
    -c) printf '%s\n' "$fixture/config/config-xpui.ini" ;;
    'config spotify_path') printf '%s\n' "${reported_spotify_path:-$spotify_path}" ;;
    *' restore'*)
        printf 'restore %s\n' "$*" >> "$fixture/cli.log"
        [[ ! -e "$spotify_path/Apps/xpui.bak" && ! -e "$spotify_path/Apps/xpui.bak.info" ]]
        rm -rf "$spotify_path/Apps"
        [[ "${fail_restore:-}" != yes ]] || exit 16
        mkdir -p "$spotify_path/Apps"
        : > "$spotify_path/Apps/xpui.spa"
        ;;
    *' backup apply'*)
        printf 'apply %s\n' "$*" >> "$fixture/cli.log"
        [[ ! -e "$spotify_path/Apps/xpui.bak" && ! -e "$spotify_path/Apps/xpui.bak.info" ]]
        rm -rf "$spotify_path/Apps"
        [[ "${fail_apply:-}" != yes ]] || exit 17
        mkdir -p "$spotify_path/Apps/xpui"
        case "${snapshot_mode:-expanded}" in
            invalid) printf 'var __webpack_modules__={}; const route = "spicetify-routes-marketplace";\n' ;;
            conventional) printf 'conventional snapshot\n' ;;
            expanded) printf 'var __webpack_modules__={}; module._renderNavLinks(links);\n' ;;
        esac > "$spotify_path/Apps/xpui/xpui-snapshot.js"
        ;;
    restart) printf 'restart\n' >> "$fixture/cli.log" ;;
    config*) printf 'config %s\n' "$*" >> "$fixture/cli.log" ;;
    *) printf 'other %s\n' "$*" >> "$fixture/cli.log" ;;
esac
STUB
chmod +x "$fixture/bin/curl" "$fixture/bin/spicetify"
cat > "$fixture/bin/sw_vers" <<'STUB'
#!/bin/bash
printf '14.0\n'
STUB
chmod +x "$fixture/bin/sw_vers"
cat > "$fixture/bin/codesign" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$fixture/codesign.log"
if [[ "$1" == --verify ]]; then
    [[ $(cat "$fixture/Spotify.app/Contents/MacOS/Spotify.bak") == executable-backup ]]
fi
STUB
chmod +x "$fixture/bin/codesign"
cat > "$fixture/spotx-stub.sh" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$fixture/spotx-args.log"
STUB
for asset in index.js extension.js manifest.json style.css README.md; do
    printf '%s\n' "$asset" > "$archive/$asset"
done
(cd "$archive/.." && zip -qr "$fixture/marketplace.zip" marketplace-dist)

assert_backups() {
    [[ $(cat "$spotify_path/Apps/xpui.bak") == backup-a ]]
    [[ $(cat "$spotify_path/Apps/xpui.bak.info") == backup-b ]]
}

run_case() {
    local appearance=${1:-default}
    : > "$fixture/cli.log"
    : > "$fixture/curl.log"
    : > "$fixture/codesign.log"
    if [[ "$appearance" == textui && "${asset_mode:-}" != reuse ]]; then
        rm -f "$config/Themes/Text/color.ini" "$config/Themes/Text/user.css"
    fi
    mkdir -p "$spotify_path/Apps"
    printf 'backup-a\n' > "$spotify_path/Apps/xpui.bak"
    printf 'backup-b\n' > "$spotify_path/Apps/xpui.bak.info"
    : > "$spotify_path/Apps/xpui.spa"
    printf 'executable-backup\n' > "$fixture/Spotify.app/Contents/MacOS/Spotify.bak"
    bash "$fixture/run_spiced_spotify.sh" "$@"
    assert_backups
    [[ $(cat "$config/CustomApps/unrelated/index.js") == unrelated ]]
    [[ $(cat "$config/Extensions/legacy.js") == legacy ]]
    [[ $(cat "$config/Extensions/user-selected.js") == user-selected ]]
    [[ $(cd "$config/Extensions" && printf '%s\n' * | sort | tr '\n' ' ') == 'legacy.js user-selected.js ' ]]
    grep -q 'expose_apis 1' "$fixture/cli.log"
    grep -q 'custom_apps marketplace' "$fixture/cli.log"
    ! grep -q 'extensions' "$fixture/cli.log"
    ! grep -Eq 'shuffle%2B|scannables/scannables|beautiful-lyrics-reborn|beautiful_lyrics' "$fixture/curl.log"
    grep -q 'spotx --patch-existing --script .* -P ' "$fixture/cli.log"
    grep -q '^apply -n backup apply$' "$fixture/cli.log"
    [[ $(sed -n '1p' "$fixture/cli.log") == 'spotx '* ]]
    grep -q -- '--force --sign - ' "$fixture/codesign.log"
    grep -q -- '--verify --deep --strict ' "$fixture/codesign.log"
    [[ $(cat "$fixture/Spotify.app/Contents/MacOS/Spotify.bak") == executable-backup ]]
    [[ $(tail -n 1 "$fixture/cli.log") == restart ]]
    if [[ "$appearance" == textui ]]; then
        grep -q 'current_theme Text color_scheme Spotify inject_css 1 replace_colors 1' "$fixture/cli.log"
        if [[ "${asset_mode:-}" == reuse ]]; then
            [[ $(grep -c 'master/text/' "$fixture/curl.log") == 0 ]]
        else
            grep -q 'master/text/color.ini' "$fixture/curl.log"
            grep -q 'master/text/user.css' "$fixture/curl.log"
        fi
    else
        grep -q 'current_theme  color_scheme  inject_css 0 replace_colors 0' "$fixture/cli.log"
        [[ $(grep -c 'master/text/' "$fixture/curl.log") == 0 ]]
    fi
}

run_case default
run_case textui
asset_mode=reuse run_case textui
snapshot_mode=conventional run_case

: > "$fixture/cli.log"
if bash "$fixture/run_spiced_spotify.sh" nope > /dev/null 2>&1 || bash "$fixture/run_spiced_spotify.sh" default textui > /dev/null 2>&1; then
    printf 'Invalid arguments unexpectedly succeeded\n' >&2
    exit 1
fi
[[ ! -s "$fixture/cli.log" ]]
printf 'Passed invalid and excess arguments\n'

mkdir -p "$spotify_path/Apps"
rm -f "$spotify_path/Apps/xpui.spa"
printf 'backup-a\n' > "$spotify_path/Apps/xpui.bak"
printf 'backup-b\n' > "$spotify_path/Apps/xpui.bak.info"
: > "$fixture/cli.log"
bash "$fixture/run_spiced_spotify.sh" default
assert_backups
[[ $(sed -n '1p' "$fixture/cli.log") == 'restore -n restore' ]]
[[ $(sed -n '2p' "$fixture/cli.log") == 'spotx '* ]]
printf 'Passed unpacked restore and repatch\n'

rm "$spotify_path/Apps/xpui.bak" "$spotify_path/Apps/xpui.bak.info"
: > "$fixture/cli.log"
bash "$fixture/run_spiced_spotify.sh" default
[[ $(sed -n '1p' "$fixture/cli.log") == 'restore -n restore' ]]
printf 'Passed unpacked restore without SpotX backups\n'

run_case default
: > "$fixture/cli.log"
reported_spotify_path="$fixture/moved/Spotify.app/Contents/Resources" bash "$fixture/run_spiced_spotify.sh" default
assert_backups
[[ $(sed -n '1p' "$fixture/cli.log") == "config config spotify_path $spotify_path" ]]
[[ $(sed -n '2p' "$fixture/cli.log") == 'restore -n restore' ]]
[[ $(sed -n '3p' "$fixture/cli.log") == 'spotx '* ]]
printf 'Passed stale Spotify path correction before restore\n'
: > "$fixture/cli.log"
if snapshot_mode=invalid bash "$fixture/run_spiced_spotify.sh" default > "$fixture/failure.log" 2>&1; then
    printf 'Invalid snapshot unexpectedly succeeded\n' >&2
    exit 1
fi
assert_backups
[[ $(grep -c '^restart$' "$fixture/cli.log") == 0 ]]
grep -q 'navigation hooks are missing' "$fixture/failure.log"
printf 'Passed snapshot failure and backup preservation\n'

fail_download=https://github.com/spicetify/marketplace/releases/latest/download/marketplace.zip
export fail_download
cp -R "$config/CustomApps/marketplace" "$fixture/marketplace-before"
: > "$fixture/cli.log"
if bash "$fixture/run_spiced_spotify.sh" default > /dev/null 2>&1; then
    printf 'Failed download unexpectedly succeeded\n' >&2
    exit 1
fi
diff -r "$fixture/marketplace-before" "$config/CustomApps/marketplace"
assert_backups
[[ ! -s "$fixture/cli.log" ]]
printf 'Passed staged download failure preservation\n'

fail_download=
rm "$archive/style.css" "$fixture/marketplace.zip"
(cd "$archive/.." && zip -qr "$fixture/marketplace.zip" marketplace-dist)
: > "$fixture/cli.log"
if bash "$fixture/run_spiced_spotify.sh" default > "$fixture/failure.log" 2>&1; then
    printf 'Incomplete archive unexpectedly succeeded\n' >&2
    exit 1
fi
grep -q 'Marketplace archive is missing a nonempty style.css' "$fixture/failure.log"
diff -r "$fixture/marketplace-before" "$config/CustomApps/marketplace"
assert_backups
[[ ! -s "$fixture/cli.log" ]]
printf '%s\n' style.css > "$archive/style.css"
(cd "$archive/.." && zip -qr "$fixture/marketplace.zip" marketplace-dist)
printf 'Passed incomplete archive preservation\n'

for phase in restore patch apply; do
    rm -f "$spotify_path/Apps/xpui.spa"
    : > "$fixture/cli.log"
    if env "fail_$phase=yes" bash "$fixture/run_spiced_spotify.sh" default > /dev/null 2>&1; then
        printf 'Failed %s unexpectedly succeeded\n' "$phase" >&2
        exit 1
    fi
    assert_backups
    [[ $(grep -c '^restart$' "$fixture/cli.log") == 0 ]]
    printf 'Passed %s failure and backup preservation\n' "$phase"
done

: > "$fixture/spotx-args.log"
source "$script_dir/run_spotify.sh"
run_spotx --patch-existing --script "$fixture/spotx-stub.sh" -P "$fixture/Spotify.app"
spotx_args=$(cat "$fixture/spotx-args.log")
[[ "$spotx_args" == *--noninteractive* && "$spotx_args" == *--force* && "$spotx_args" == *--devmode* && "$spotx_args" == *--hide* && "$spotx_args" == *'-P '* ]]
[[ "$spotx_args" != *--installmac* && "$spotx_args" != *--clearcache* ]]
printf 'Passed existing-install SpotX flags\n'

: > "$fixture/spotx-args.log"
run_spotx -P "$fixture/Spotify.app"
spotx_args=$(cat "$fixture/spotx-args.log")
[[ "$spotx_args" == *--installmac* && "$spotx_args" == *--clearcache* ]]
printf 'Passed standalone SpotX install flags\n'

: > "$fixture/spotx-args.log"
run_spotx --script "$fixture/spotx-stub.sh" -P "$fixture/Spotify.app"
spotx_args=$(cat "$fixture/spotx-args.log")
[[ "$spotx_args" == *--installmac* && "$spotx_args" == *--clearcache* ]]
printf 'Passed staged SpotX install flags\n'

cat > "$fixture/bin/bash" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$fixture/raycast-args.log"
[[ "${fail_raycast:-}" != yes ]]
STUB
chmod +x "$fixture/bin/bash"
mkdir -p "$fixture/tmp"
export TMPDIR="$fixture/tmp"
: > "$fixture/raycast-args.log"
raycast_output=$(/bin/bash "$script_dir/../raycast/reload-spotify.sh" textui)
[[ "$raycast_output" == 'Spotify reloaded with textui appearance' ]]
grep -q 'run_spiced_spotify.sh textui' "$fixture/raycast-args.log"
fail_raycast=yes
export fail_raycast
if /bin/bash "$script_dir/../raycast/reload-spotify.sh" default > "$fixture/raycast-failure.log"; then
    printf 'Raycast failure unexpectedly succeeded\n' >&2
    exit 1
fi
grep -q 'Reload failed, see ' "$fixture/raycast-failure.log"
printf 'Passed Raycast forwarding and compact failure output\n'
