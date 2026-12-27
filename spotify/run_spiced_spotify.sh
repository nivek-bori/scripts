#!/bin/bash
set -euo pipefail

script_dir=$(dirname -- "${BASH_SOURCE[0]}")
source "$script_dir/run_spotify.sh"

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
    for backup in xpui.bak xpui.bak.info; do
        if [[ -f "$staging_dir/$backup" ]]; then
            mv -f -- "$staging_dir/$backup" "$apps_dir/$backup" || return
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
    # Raycast may omit Homebrew and standalone CLI locations from its PATH.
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
    download https://github.com/spicetify/marketplace/releases/latest/download/marketplace.zip marketplace.zip
    unzip -q "$staging_dir/marketplace.zip" -d "$staging_dir/marketplace"
    marketplace_source="$staging_dir/marketplace/marketplace-dist"
    for asset in index.js extension.js manifest.json style.css; do
        if [[ ! -f "$marketplace_source/$asset" || ! -s "$marketplace_source/$asset" ]]; then
            printf 'Marketplace archive is missing a nonempty %s\n' "$asset" >&2
            exit 1
        fi
    done
    for asset in color.ini user.css; do
        if [[ ! -s "$theme_dir/$asset" ]]; then
            download "$theme_url/$asset" "$asset"
        fi
    done

    spotify_path=$(spicetify config spotify_path | tail -n 1)
    if [[ -z "$spotify_path" || ! -d "$spotify_path/Apps" ]]; then
        spotify_path=/Applications/Spotify.app/Contents/Resources
        if [[ -d "$HOME/Applications/Spotify.app" ]]; then
            spotify_path="$HOME/Applications/Spotify.app/Contents/Resources"
        fi
    fi
    if [[ "$spotify_path" != /*/Spotify.app/Contents/Resources ]]; then
        printf 'Invalid macOS Spotify path: %s\n' "$spotify_path" >&2
        exit 1
    fi
    spotify_bundle=${spotify_path%/Contents/Resources}
    apps_dir="$spotify_path/Apps"

    if [[ ! -f "$spotify_bundle/Contents/MacOS/Spotify.bak" && ! -f "$apps_dir/xpui.bak" ]]; then
        if [[ -d "$spotify_bundle" ]]; then
            run_spotx -P "${spotify_bundle%/*}"
        else
            run_spotx
        fi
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
    spicetify config spotify_path "$spotify_path" current_theme "$theme_name" color_scheme Spotify \
        custom_apps marketplace \
        extensions beautiful_lyrics.mjs- \
        extensions "${extensions[0]}" extensions "${extensions[1]}" extensions "${extensions[2]}"

    # Spicetify replaces the Apps directory when applying to a packed client.
    for backup in xpui.bak xpui.bak.info; do
        if [[ -f "$apps_dir/$backup" ]]; then
            mv -- "$apps_dir/$backup" "$staging_dir/$backup"
        fi
    done
    if [[ -f "$apps_dir/xpui.spa" ]]; then
        spicetify -n backup apply
    else
        spicetify -n restore backup apply
    fi
    restore_spotx_backups

    /usr/bin/codesign --force --deep --sign - "$spotify_bundle"
    /usr/bin/codesign --verify --deep --strict "$spotify_bundle"
    spicetify restart
}

with_spotify_lock run_spicetify_setup
