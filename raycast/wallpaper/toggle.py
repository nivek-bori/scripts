"""Toggle native macOS 15 wallpapers using WallpaperAgent's on-disk store."""

import argparse
import copy
from datetime import datetime, timezone
import fcntl
import json
import os
from pathlib import Path
import platform
import plistlib
import stat
import subprocess
import sys
import tempfile
import time
import uuid

MACINTOSH = "macintosh"
SONOMA = "sonoma-evening"
NAMES = {MACINTOSH: "Macintosh", SONOMA: "Sonoma Evening"}
MAC_PROVIDER = "com.apple.wallpaper.choice.macintosh"
AERIAL_PROVIDER = "com.apple.wallpaper.choice.aerials"
SONOMA_ID = "94DAB450-A650-4DFC-99B2-A0F0D8AD6649"
LABEL_PATH = "TVIdleScreenStrings.bundle/en.lproj/Localizable.nocache.strings"
ASSETS = Path("/Library/Application Support/com.apple.idleassetsd/Customer")


class WallpaperError(Exception):
    pass


def mapping(value, label):
    if not isinstance(value, dict):
        raise WallpaperError(f"Expected a dictionary at {label}.")
    return value


def validate_content(content, label):
    choices = mapping(content, label).get("Choices")
    if not isinstance(choices, list) or not choices:
        raise WallpaperError(f"Expected wallpaper choices at {label}.")
    for choice in choices:
        mapping(choice, label)
        if not isinstance(choice.get("Provider"), str):
            raise WallpaperError(f"Missing wallpaper provider at {label}.")
        if not isinstance(choice.get("Configuration"), bytes):
            raise WallpaperError(f"Expected binary wallpaper configuration at {label}.")
        if not isinstance(choice.get("Files"), list):
            raise WallpaperError(f"Expected wallpaper files list at {label}.")


def nodes(store):
    """Return the known selection nodes by path, validating before edits."""
    mapping(store, "store root")
    result = {}
    for key in ("AllSpacesAndDisplays", "SystemDefault"):
        if key in store:
            result[(key,)] = store[key]
    for display_id, node in mapping(store.get("Displays", {}), "Displays").items():
        result[("Displays", display_id)] = node
    for space_id, space in mapping(store.get("Spaces", {}), "Spaces").items():
        label = f"Spaces/{space_id}"
        mapping(space, label)
        if "Default" in space:
            result[("Spaces", space_id, "Default")] = space["Default"]
        for display_id, node in mapping(space.get("Displays", {}), f"{label}/Displays").items():
            result[("Spaces", space_id, "Displays", display_id)] = node

    for path, node in result.items():
        label = "/".join(path)
        mapping(node, label)
        selections = {"Desktop", "Idle", "Linked"}.intersection(node)
        kind = node.get("Type")
        allowed = {
            "linked": ({"Linked"},),
            "individual": ({"Desktop"}, {"Idle"}, {"Desktop", "Idle"}),
            "idle": ({"Idle"},),
        }
        if not isinstance(kind, str) or selections not in allowed.get(kind, ()):
            raise WallpaperError(f"Unsupported wallpaper selection at {label}.")
        for key in selections:
            selection_label = f"{label}/{key}"
            validate_content(mapping(node[key], selection_label).get("Content"), selection_label)

    if not any(desktop(node) is not None for node in result.values()):
        raise WallpaperError("No desktop selections found in WallpaperAgent's store.")
    return result


def desktop(node):
    return node.get("Linked") if node["Type"] == "linked" else node.get("Desktop")


def idle(node):
    return node.get("Linked") if node["Type"] == "linked" else node.get("Idle")


def target_of(content):
    choices = content["Choices"]
    if len(choices) != 1:
        return None
    choice = choices[0]
    if choice["Provider"] == MAC_PROVIDER:
        return MACINTOSH
    if choice["Provider"] == AERIAL_PROVIDER:
        config = plistlib.loads(choice["Configuration"])
        if isinstance(config, dict) and config.get("assetID") == SONOMA_ID:
            return SONOMA
    return None


def make_content(provider, configuration):
    return {
        "Choices": [{
            "Provider": provider,
            "Files": [],
            "Configuration": plistlib.dumps(configuration, fmt=plistlib.FMT_BINARY),
        }],
        "Shuffle": "$null",
    }


def sonoma_content(assets):
    try:
        catalog = json.loads((assets / "entries.json").read_bytes())
        labels = plistlib.loads((assets / LABEL_PATH).read_bytes())
        matches = [
            asset["id"] for asset in catalog["assets"]
            if labels.get(asset.get("localizedNameKey")) == NAMES[SONOMA]
        ]
    except (OSError, ValueError, KeyError, TypeError, AttributeError, plistlib.InvalidFileException) as exc:
        raise WallpaperError(f"Cannot read Apple's Sonoma Evening catalog in {assets}: {exc}") from exc
    if matches != [SONOMA_ID]:
        raise WallpaperError("Apple's catalog does not uniquely identify the expected Sonoma Evening asset.")
    movie = assets / "4KSDR240FPS" / f"{SONOMA_ID}.mov"
    if not movie.is_file() or movie.stat().st_size == 0:
        raise WallpaperError(f"Download Sonoma Evening in System Settings > Wallpaper, then retry. Missing movie: {movie}")
    return make_content(AERIAL_PROVIDER, {"assetID": SONOMA_ID})


def macintosh_content(current, cache):
    # Prefer the active Macintosh settings to the system fallback or last saved copy.
    ordered = [node for path, node in current.items() if path != ("SystemDefault",)]
    if ("SystemDefault",) in current:
        ordered.append(current[("SystemDefault",)])
    for node in ordered:
        selection = desktop(node)
        if selection and target_of(selection["Content"]) == MACINTOSH:
            return selection["Content"]
    if cache.exists():
        content = plistlib.loads(cache.read_bytes())
        validate_content(content, str(cache))
        if target_of(content) != MACINTOSH:
            raise WallpaperError(f"Expected a Macintosh wallpaper choice in {cache}.")
        return content
    return None


def explicit_targets(current):
    return [
        target_of(desktop(node)["Content"])
        for path, node in current.items()
        if path != ("SystemDefault",) and desktop(node) is not None
    ]


def toggle_target(current):
    targets = explicit_targets(current)
    return SONOMA if targets and all(target == MACINTOSH for target in targets) else MACINTOSH


def changed_store(original, target, now):
    changed = copy.deepcopy(original)
    for node in nodes(changed).values():
        selection = desktop(node)
        if selection is None:
            continue
        if node["Type"] == "linked":
            node["Idle"] = node.pop("Linked")
            node["Type"] = "individual"
            selection = copy.deepcopy(selection)
            node["Desktop"] = selection
        selection["Content"]["Choices"] = copy.deepcopy(target["Choices"])
        selection["Content"]["Shuffle"] = "$null"
        selection["LastSet"] = now
        selection["LastUse"] = now
    return changed


def desktop_content(selection):
    if selection is None:
        return None
    content = copy.deepcopy(selection["Content"])
    for choice in content["Choices"]:
        if choice["Provider"] in (MAC_PROVIDER, AERIAL_PROVIDER):
            choice["Configuration"] = plistlib.loads(choice["Configuration"])
    return content


def selection_contents(store):
    result = {}
    for path, node in nodes(store).items():
        saver = idle(node)
        result[path] = (desktop_content(desktop(node)), saver["Content"] if saver else None)
    return result


def encoded(value):
    data = plistlib.dumps(value, fmt=plistlib.FMT_BINARY, sort_keys=False)
    if plistlib.loads(data) != value:
        raise WallpaperError("Wallpaper plist failed its serialization check.")
    return data


def atomic_write(path, data, mode, previous=None):
    fd, name = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    temp = Path(name)
    try:
        with os.fdopen(fd, "wb") as output:
            os.fchmod(output.fileno(), mode)
            output.write(data)
            output.flush()
            os.fsync(output.fileno())
        if previous is not None and path.read_bytes() != previous:
            raise WallpaperError(f"{path.name} changed during the toggle. Run the command again.")
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


def agent_command(name):
    return subprocess.run(
        [f"/usr/bin/{name}", "-u", str(os.getuid()), "-x", "WallpaperAgent"],
        capture_output=True, text=True, timeout=1, check=False,
    )


def agent_pids():
    result = agent_command("pgrep")
    if result.returncode == 1:
        return set()
    if result.returncode != 0:
        raise WallpaperError(f"Could not find WallpaperAgent: {result.stderr.strip()}")
    return set(result.stdout.split())


def restart_agent():
    result = agent_command("pkill")
    if result.returncode != 0:
        detail = result.stderr.strip() or f"pkill returned {result.returncode}"
        raise WallpaperError(f"Could not restart WallpaperAgent: {detail}.")


def verify(path, expected, old_pids, timeout=7):
    deadline = time.monotonic() + timeout
    stable_since = None
    stable_pids = set()
    last_problem = "WallpaperAgent did not relaunch."
    while time.monotonic() < deadline:
        try:
            pids = agent_pids()
            if not pids or pids & old_pids:
                raise WallpaperError("WallpaperAgent did not relaunch.")
            if selection_contents(plistlib.loads(path.read_bytes())) != expected:
                raise WallpaperError("Desktop or screen saver choices differ from the expected store.")
            now = time.monotonic()
            if stable_since is not None and pids == stable_pids and now - stable_since >= 0.5:
                return
            if stable_since is None or pids != stable_pids:
                stable_since, stable_pids = now, pids
        except (WallpaperError, OSError, ValueError, plistlib.InvalidFileException, subprocess.SubprocessError) as exc:
            last_problem = str(exc)
            stable_since = None
        time.sleep(0.15)
    raise WallpaperError(last_problem)


def without_selection_times(store):
    """Ignore timestamps that WallpaperAgent may refresh during launch."""
    result = copy.deepcopy(store)
    for node in nodes(result).values():
        for key in ("Desktop", "Idle", "Linked"):
            if key in node:
                node[key].pop("LastUse", None)
                node[key].pop("LastSet", None)
    return result


def rollback(path, original, candidate, mode):
    current = path.read_bytes()
    if current == original:
        return
    if current != candidate:
        try:
            current_settings = without_selection_times(plistlib.loads(current))
            unchanged = any(
                current_settings == without_selection_times(plistlib.loads(snapshot))
                for snapshot in (candidate, original)
            )
        except (WallpaperError, ValueError, plistlib.InvalidFileException):
            unchanged = False
        if not unchanged:
            raise WallpaperError("The store changed after installation. Saved the backup to avoid overwriting outside changes.")
    atomic_write(path, original, mode, previous=current)
    old_pids = agent_pids()
    if old_pids:
        restart_agent()
    verify(path, selection_contents(plistlib.loads(original)), old_pids)


def apply_change(path, state, original, changed):
    candidate = encoded(changed)
    expected = selection_contents(changed)
    mode = stat.S_IMODE(path.stat().st_mode)
    backups = state / "backups"
    private_directory(backups)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    backup = backups / f"Index-{stamp}-{uuid.uuid4().hex}.plist"
    atomic_write(backup, original, 0o600)
    pids = agent_pids()
    atomic_write(path, candidate, mode, previous=original)
    try:
        restart_agent()
        verify(path, expected, pids)
    except (WallpaperError, OSError, subprocess.SubprocessError) as exc:
        try:
            rollback(path, original, candidate, mode)
        except (WallpaperError, OSError, subprocess.SubprocessError) as rollback_error:
            raise WallpaperError(f"{exc} Recovery: {rollback_error} Backup: {backup}") from exc
        raise WallpaperError(f"{exc} Restored the original store. Backup: {backup}") from exc


def private_directory(path):
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    if path.is_symlink() or stat.S_IMODE(path.stat().st_mode) & 0o077:
        raise WallpaperError(f"Expected a private state directory at {path}.")


def run(args, path, state, assets):
    original = path.read_bytes()
    store = plistlib.loads(original)
    current = nodes(store)
    if args.status:
        targets = explicit_targets(current)
        if not targets:
            targets = [target_of(desktop(node)["Content"]) for node in current.values() if desktop(node)]
        print("Wallpaper: " + (NAMES.get(targets[0], "Other") if len(set(targets)) == 1 else "Mixed"))
        return

    target = args.set or toggle_target(current)
    cache = state / "macintosh.plist"
    macintosh = macintosh_content(current, cache)
    if target == SONOMA:
        content = sonoma_content(assets)
    else:
        content = macintosh or make_content(MAC_PROVIDER, {"colorScheme": "darkGray", "appearanceMode": "dark"})
    changed = changed_store(store, content, datetime.now(timezone.utc).replace(tzinfo=None))
    if args.dry_run:
        print(f"Would set {NAMES[target]}")
        return

    apply_change(path, state, original, changed)
    try:
        if macintosh is not None or target == MACINTOSH:
            atomic_write(cache, encoded(macintosh or content), 0o600)
    except (WallpaperError, OSError) as exc:
        print(f"Wallpaper set, but could not save Macintosh settings: {exc}", file=sys.stderr)
    print(NAMES[target])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--status", action="store_true")
    action.add_argument("--set", choices=NAMES)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    home = Path.home()
    path = home / "Library/Application Support/com.apple.wallpaper/Store/Index.plist"
    state = home / ".local/state/raycast-wallpaper-toggle"
    try:
        if platform.system() != "Darwin" or platform.mac_ver()[0].split(".")[0] != "15":
            raise WallpaperError("This command supports macOS 15. Review the wallpaper store format before using another release.")
        if args.status or args.dry_run:
            run(args, path, state, ASSETS)
        else:
            private_directory(state)
            fd = os.open(state / "toggle.lock", os.O_RDWR | os.O_CREAT, 0o600)
            with os.fdopen(fd, "r+"):
                try:
                    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError as exc:
                    raise WallpaperError("Another wallpaper toggle is running.") from exc
                run(args, path, state, ASSETS)
    except (WallpaperError, OSError, ValueError, plistlib.InvalidFileException, subprocess.SubprocessError) as exc:
        print(f"Wallpaper toggle: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
