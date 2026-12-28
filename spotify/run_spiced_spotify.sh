#!/bin/bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/run_spotify.sh"

if [[ $# -gt 1 || ( -n "${1:-}" && "$1" != default && "$1" != textui ) ]]; then
    printf 'Usage: %s [default|textui]\n' "${0##*/}" >&2
    exit 2
fi
appearance=${1:-default}

download() {
    curl --fail --silent --show-error --location --output "$staging_dir/$2" "$1"
    if [[ ! -s "$staging_dir/$2" ]]; then
        printf 'Download is empty: %s\n' "$1" >&2
        exit 1
    fi
}

restore_spotx_backups() {
    [[ -n "${apps_dir:-}" ]] || return 0
    local backup
    if [[ ! -f "$staging_dir/xpui.bak" && ! -f "$staging_dir/xpui.bak.info" ]]; then
        return 0
    fi
    mkdir -p -- "$apps_dir" || return
    for backup in xpui.bak xpui.bak.info; do
        if [[ -f "$staging_dir/$backup" ]]; then
            mv -f -- "$staging_dir/$backup" "$apps_dir/$backup" || return
        fi
    done
}

hold_spotx_backups() {
    local backup
    for backup in xpui.bak xpui.bak.info; do
        if [[ -f "$apps_dir/$backup" ]]; then
            mv -f -- "$apps_dir/$backup" "$staging_dir/$backup"
        fi
    done
}

cleanup_spicetify_setup() {
    if restore_spotx_backups; then
        rm -rf -- "$staging_dir"
    else
        printf 'SpotX backups are preserved in %s\n' "$staging_dir" >&2
        return 1
    fi
}

run_spicetify_setup() {
    export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.spicetify"
    if ! command -v spicetify >/dev/null; then
        printf 'Install Spicetify CLI before running this script.\n' >&2
        exit 1
    fi

    config_file=$(spicetify -c)
    if [[ "$config_file" != /*/config-xpui.ini ]]; then
        printf 'Unable to determine the Spicetify config directory.\n' >&2
        exit 1
    fi
    spicetify_dir=${config_file%/*}
    extensions_dir="$spicetify_dir/Extensions"
    marketplace_dir="$spicetify_dir/CustomApps/marketplace"
    theme_name=Text
    if [[ ! -d "$spicetify_dir/Themes/Text" && -d "$spicetify_dir/Themes/text" ]]; then
        theme_name=text
    fi
    theme_dir="$spicetify_dir/Themes/$theme_name"

    spotify_path=$(spicetify config spotify_path | tail -n 1)
    configured_spotify_path=$spotify_path
    if [[ "$spotify_path" != /*/Spotify.app/Contents/Resources || ! -d "$spotify_path" ]]; then
        spotify_path=/Applications/Spotify.app/Contents/Resources
        if [[ -d "$HOME/Applications/Spotify.app" ]]; then
            spotify_path="$HOME/Applications/Spotify.app/Contents/Resources"
        fi
    fi
    spotify_bundle=${spotify_path%/Contents/Resources}
    apps_dir="$spotify_path/Apps"

    mkdir -p -- "$spicetify_dir"
    staging_dir=$(mktemp -d "$spicetify_dir/.spotify-assets.XXXXXXXX")
    trap cleanup_spicetify_setup EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM

    raw_github=https://raw.githubusercontent.com
    theme_url="$raw_github/spicetify/spicetify-themes/master/text"
    extensions=(shuffle_plus.js scannable.js beautiful-lyrics-reborn.mjs)

    printf 'Downloading Spicetify assets…\n'
    download "$raw_github/spicetify/cli/main/Extensions/shuffle%2B.js" shuffle_plus.js
    download "$raw_github/ohitstom/spicetify-extensions/main/scannables/scannables.js" scannable.js
    download "$raw_github/yeahnangua/beautiful-lyrics-reborn/main/Extension/Builds/Release/beautiful-lyrics-reborn.mjs" beautiful-lyrics-reborn.mjs
    download https://raw.githubusercontent.com/SpotX-Official/SpotX-Bash/main/spotx.sh spotx.sh
    /bin/bash -n "$staging_dir/spotx.sh"
    download https://github.com/spicetify/marketplace/releases/latest/download/marketplace.zip marketplace.zip
    unzip -q "$staging_dir/marketplace.zip" -d "$staging_dir/marketplace"
    marketplace_source="$staging_dir/marketplace/marketplace-dist"
    for asset in index.js extension.js manifest.json style.css; do
        if [[ ! -f "$marketplace_source/$asset" || ! -s "$marketplace_source/$asset" ]]; then
            printf 'Marketplace archive is missing a nonempty %s\n' "$asset" >&2
            exit 1
        fi
    done
    if [[ "$appearance" == textui ]]; then
        for asset in color.ini user.css; do
            if [[ ! -s "$theme_dir/$asset" ]]; then
                download "$theme_url/$asset" "$asset"
            fi
        done
    fi

    if [[ "$spotify_path" != "$configured_spotify_path" ]]; then
        spicetify config spotify_path "$spotify_path"
    fi
    if [[ -d "$spotify_bundle" ]]; then
        if [[ ! -f "$apps_dir/xpui.spa" ]]; then
            hold_spotx_backups
            spicetify -n restore
            restore_spotx_backups
        fi
        run_spotx --patch-existing --script "$staging_dir/spotx.sh" -P "${spotify_bundle%/*}"
    else
        run_spotx --script "$staging_dir/spotx.sh" -P "${spotify_bundle%/*}"
    fi
    if [[ ! -f "$apps_dir/xpui.spa" ]]; then
        printf 'SpotX did not produce Spotify app resources at %s.\n' "$apps_dir" >&2
        exit 1
    fi

    mkdir -p -- "$extensions_dir" "$theme_dir" "$marketplace_dir"
    cp -R -- "$marketplace_source/." "$marketplace_dir/"
    for extension in "${extensions[@]}"; do
        mv -f -- "$staging_dir/$extension" "$extensions_dir/$extension"
    done
    for asset in color.ini user.css; do
        if [[ -f "$staging_dir/$asset" ]]; then
            mv -f -- "$staging_dir/$asset" "$theme_dir/$asset"
        fi
    done

    printf 'Applying Spicetify…\n'
    spicetify config spotify_path "$spotify_path" expose_apis 1 \
        custom_apps marketplace \
        extensions beautiful_lyrics.mjs- \
        extensions "${extensions[0]}" extensions "${extensions[1]}" extensions "${extensions[2]}"
    if [[ "$appearance" == textui ]]; then
        spicetify config current_theme "$theme_name" color_scheme Spotify inject_css 1 replace_colors 1
    else
        spicetify config current_theme '' color_scheme '' inject_css 0 replace_colors 0
    fi

    hold_spotx_backups
    spicetify -n backup apply
    restore_spotx_backups

    snapshot="$apps_dir/xpui/xpui-snapshot.js"
    if [[ -f "$snapshot" ]] && grep -q '^var __webpack_modules__={' "$snapshot" &&
        ! grep -qF '._renderNavLinks(' "$snapshot"; then
        printf 'Marketplace navigation hooks are missing from the expanded Spotify snapshot. Spotify was not restarted.\n' >&2
        exit 1
    fi

    /usr/bin/codesign --force --sign - "$spotify_bundle"
    /usr/bin/codesign --verify --deep --strict "$spotify_bundle"
    spicetify restart
}

with_spotify_lock run_spicetify_setup
