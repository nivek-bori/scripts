#!/bin/bash
set -eu

with_spotify_lock() (
    if [[ "$OSTYPE" != darwin* ]]; then
        printf 'This Spotify wrapper requires macOS.\n' >&2
        exit 1
    fi

    # The shell holds the lock while the workflow runs, including Spicetify.
    exec 9>>"${TMPDIR:-/tmp}/spotify-workflow-${UID}.lock"
    if ! /usr/bin/lockf -t 0 9; then
        printf 'Could not acquire the Spotify workflow lock. Check for another run.\n' >&2
        exit 1
    fi
    "$@" 9>&-
)

run_spotx() (
    patch_existing=0
    prepared_installer=
    if [[ "${1:-}" == --patch-existing ]]; then
        patch_existing=1
        shift
        if [[ "${1:-}" == --script && -n "${2:-}" ]]; then
            prepared_installer=$2
            shift 2
        fi
    fi
    case "${1:-}" in
        --interactive)
            spotx_options=(--interactive)
            ;;
        *)
            macos_version=$(sw_vers -productVersion)
            if (( ${macos_version%%.*} < 13 )); then
                printf 'Automatic Spotify installation requires macOS 13 or later.\n' >&2
                exit 1
            fi
            # Match the preset choices independently of SpotX's prompt order.
            if (( patch_existing )); then
                spotx_options=(--noninteractive --force --devmode --hide "$@")
            else
                spotx_options=(--installmac --noninteractive --clearcache --devmode --hide "$@")
            fi
            ;;
    esac

    installer=$prepared_installer
    if [[ -z "$installer" ]]; then
        installer=$(mktemp "${TMPDIR:-/tmp}/spotify-spotx.XXXXXXXX")
        trap 'rm -f -- "$installer"' EXIT
        printf 'Downloading SpotX…\n'
        curl --fail --silent --show-error --location --output "$installer" \
            https://raw.githubusercontent.com/SpotX-Official/SpotX-Bash/main/spotx.sh
    fi
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM

    if [[ ! -s "$installer" ]]; then
        printf 'SpotX download is empty.\n' >&2
        exit 1
    fi
    /bin/bash -n "$installer"

    printf 'Running SpotX…\n'
    /bin/bash "$installer" "${spotx_options[@]}"
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    if [[ $# -gt 1 || ( -n "${1:-}" && "$1" != --interactive ) ]]; then
        printf 'Usage: %s [--interactive]\n' "${0##*/}" >&2
        exit 2
    elif [[ -n "${1:-}" ]]; then
        with_spotify_lock run_spotx "$1"
    else
        with_spotify_lock run_spotx
    fi
fi
