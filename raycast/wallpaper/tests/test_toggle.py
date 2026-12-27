import copy
from datetime import datetime
import json
from pathlib import Path
import plistlib
import stat
import tempfile
import unittest
from unittest.mock import patch

import toggle


OLD = datetime(2025, 1, 1)
NOW = datetime(2026, 1, 1)
MAC = toggle.make_content(toggle.MAC_PROVIDER, {"colorScheme": "blue", "appearanceMode": "light"})
SONOMA = toggle.make_content(toggle.AERIAL_PROVIDER, {"assetID": toggle.SONOMA_ID})
SCREEN_SAVER = toggle.make_content("com.apple.wallpaper.choice.screen-saver", {"module": "Separate"})
OTHER = toggle.make_content("com.apple.wallpaper.choice.image", {"url": "file:///example.jpg"})


def selection(content):
    return {"Content": copy.deepcopy(content), "LastUse": OLD, "LastSet": OLD, "Other": "preserve"}


def store():
    return {
        "AllSpacesAndDisplays": {
            "Type": "individual", "Desktop": selection(MAC), "Idle": selection(SCREEN_SAVER),
        },
        "SystemDefault": {
            "Type": "individual", "Desktop": selection(OTHER), "Idle": selection(SCREEN_SAVER),
        },
        "Spaces": {},
        "Displays": {},
        "Unrelated": "keep",
    }


class SelectionTests(unittest.TestCase):
    def test_round_trip_keeps_idle_and_cached_macintosh(self):
        original = store()
        current = toggle.nodes(original)
        self.assertEqual(toggle.toggle_target(current), toggle.SONOMA)
        with tempfile.TemporaryDirectory() as directory:
            cache = Path(directory) / "macintosh.plist"
            cache.write_bytes(toggle.encoded(toggle.macintosh_content(current, cache)))
            aerial = toggle.changed_store(original, SONOMA, NOW)
            self.assertEqual(toggle.toggle_target(toggle.nodes(aerial)), toggle.MACINTOSH)
            restored = toggle.changed_store(aerial, toggle.macintosh_content(toggle.nodes(aerial), cache), NOW)

        for path, node in toggle.nodes(original).items():
            after_aerial = toggle.nodes(aerial)[path]
            after_restored = toggle.nodes(restored)[path]
            self.assertEqual(after_aerial["Idle"], node["Idle"])
            self.assertEqual(after_restored["Idle"], node["Idle"])
            self.assertEqual(after_restored["Desktop"], selection(MAC) | {"LastSet": NOW, "LastUse": NOW})
            self.assertEqual(after_aerial["Desktop"]["Content"], SONOMA)

    def test_linked_selection_preserves_old_idle_choice_and_metadata(self):
        original = store()
        original["Displays"]["screen"] = {"Type": "linked", "Linked": selection(OTHER), "Other": True}
        changed = toggle.changed_store(original, MAC, NOW)
        node = changed["Displays"]["screen"]
        self.assertEqual(node["Type"], "individual")
        self.assertNotIn("Linked", node)
        self.assertEqual(node["Idle"], original["Displays"]["screen"]["Linked"])
        self.assertEqual(node["Desktop"]["Content"], MAC)
        self.assertEqual(node["Desktop"]["Other"], "preserve")
        self.assertTrue(node["Other"])

    def test_mixed_nested_overrides_and_idle_only_nodes(self):
        original = store()
        idle_node = {"Type": "idle", "Idle": selection(SCREEN_SAVER)}
        original["Spaces"]["space"] = {
            "Default": {"Type": "individual", "Desktop": selection(OTHER)},
            "Displays": {"display": idle_node},
            "Other": "preserve",
        }
        original["Displays"]["display"] = {"Type": "individual", "Desktop": selection(OTHER)}
        self.assertEqual(toggle.toggle_target(toggle.nodes(original)), toggle.MACINTOSH)
        changed = toggle.changed_store(original, MAC, NOW)
        self.assertEqual(changed["Spaces"]["space"]["Displays"]["display"], idle_node)
        self.assertEqual(changed["Displays"]["display"]["Desktop"]["Content"], MAC)
        self.assertEqual(changed["Spaces"]["space"]["Default"]["Desktop"]["Content"], MAC)
        self.assertEqual(changed["Spaces"]["space"]["Other"], "preserve")

    def test_desktop_readback_accepts_reserialized_native_configuration(self):
        original = store()
        reserialized = copy.deepcopy(original)
        choice = reserialized["AllSpacesAndDisplays"]["Desktop"]["Content"]["Choices"][0]
        config = plistlib.loads(choice["Configuration"])
        choice["Configuration"] = plistlib.dumps(dict(reversed(list(config.items()))), fmt=plistlib.FMT_BINARY, sort_keys=False)
        self.assertNotEqual(original, reserialized)
        self.assertEqual(toggle.selection_contents(original), toggle.selection_contents(reserialized))

    def test_unknown_types_and_invalid_nested_collections_fail(self):
        invalid = [[], {"Type": "unrecognized"}, {"Type": "linked", "Desktop": selection(MAC)}]
        for node in invalid:
            with self.subTest(node=node):
                original = store()
                original["Spaces"]["space"] = {"Displays": {"screen": node}}
                with self.assertRaises(toggle.WallpaperError):
                    toggle.changed_store(original, MAC, NOW)


class AssetTests(unittest.TestCase):
    def test_asset_requires_unique_label_id_and_local_movie(self):
        with tempfile.TemporaryDirectory() as directory:
            assets = Path(directory)
            labels = assets / toggle.LABEL_PATH
            labels.parent.mkdir(parents=True)
            labels.write_bytes(toggle.encoded({"S013_C001_F01_NAME": "Sonoma Evening"}))
            catalog = assets / "entries.json"
            entry = {"id": toggle.SONOMA_ID, "localizedNameKey": "S013_C001_F01_NAME"}
            catalog.write_text(json.dumps({"assets": [entry]}))
            with self.assertRaisesRegex(toggle.WallpaperError, "Missing movie"):
                toggle.sonoma_content(assets)

            movie = assets / "4KSDR240FPS" / f"{toggle.SONOMA_ID}.mov"
            movie.parent.mkdir()
            movie.write_bytes(b"placeholder movie bytes")
            self.assertEqual(toggle.sonoma_content(assets), SONOMA)

            catalog.write_text(json.dumps({"assets": [entry, entry]}))
            with self.assertRaisesRegex(toggle.WallpaperError, "uniquely"):
                toggle.sonoma_content(assets)


class TransactionTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        self.path = root / "Index.plist"
        self.state = root / "state"
        toggle.private_directory(self.state)
        self.original = toggle.encoded(store())
        self.changed = toggle.changed_store(store(), SONOMA, NOW)
        self.path.write_bytes(self.original)
        self.path.chmod(0o640)

    def test_success_installs_verified_candidate_and_private_exact_backup(self):
        with patch.object(toggle, "agent_pids", return_value={"123"}), \
             patch.object(toggle, "restart_agent") as restart, patch.object(toggle, "verify") as verify:
            toggle.apply_change(self.path, self.state, self.original, self.changed)
        restart.assert_called_once()
        verify.assert_called_once_with(self.path, toggle.selection_contents(self.changed), {"123"})
        self.assertEqual(plistlib.loads(self.path.read_bytes()), self.changed)
        self.assertEqual(stat.S_IMODE(self.path.stat().st_mode), 0o640)
        backup, = (self.state / "backups").iterdir()
        self.assertEqual(backup.read_bytes(), self.original)
        self.assertEqual(stat.S_IMODE(backup.stat().st_mode), 0o600)

    def test_install_failure_leaves_original_and_cleans_temporary_file(self):
        with patch.object(toggle.os, "replace", side_effect=OSError("replace failed")):
            with self.assertRaisesRegex(OSError, "replace failed"):
                toggle.atomic_write(self.path, b"new", 0o640, previous=self.original)
        self.assertEqual(self.path.read_bytes(), self.original)
        self.assertEqual(list(self.path.parent.glob(".Index.plist.*")), [])

    def test_snapshot_conflict_leaves_external_edit_and_skips_restart(self):
        self.path.write_bytes(b"external")
        with patch.object(toggle, "agent_pids"), patch.object(toggle, "restart_agent") as restart:
            with self.assertRaisesRegex(toggle.WallpaperError, "changed during the toggle"):
                toggle.apply_change(self.path, self.state, self.original, self.changed)
        restart.assert_not_called()
        self.assertEqual(self.path.read_bytes(), b"external")

    def test_restart_failure_restores_exact_original(self):
        with patch.object(toggle, "agent_pids", return_value={"123"}), \
             patch.object(toggle, "restart_agent", side_effect=[toggle.WallpaperError("restart failed"), None]), \
             patch.object(toggle, "verify"):
            with self.assertRaisesRegex(toggle.WallpaperError, "Restored the original store.*Backup"):
                toggle.apply_change(self.path, self.state, self.original, self.changed)
        self.assertEqual(self.path.read_bytes(), self.original)

    def test_tolerates_agent_timestamps_during_rollback(self):
        def fail_verification(path, expected, old_pids):
            changed = plistlib.loads(path.read_bytes())
            changed["AllSpacesAndDisplays"]["Idle"]["LastUse"] = NOW
            changed["SystemDefault"]["Desktop"]["LastSet"] = OLD
            path.write_bytes(toggle.encoded(changed))
            raise toggle.WallpaperError("verification failed")

        with patch.object(toggle, "agent_pids", return_value={"123"}), \
             patch.object(toggle, "restart_agent"), \
             patch.object(toggle, "verify") as verify:
            verify.side_effect = lambda *args: fail_verification(*args) if verify.call_count == 1 else None
            with self.assertRaisesRegex(toggle.WallpaperError, "Restored the original store"):
                toggle.apply_change(self.path, self.state, self.original, self.changed)
        self.assertEqual(self.path.read_bytes(), self.original)

    def test_rollback_conflict_preserves_outside_edits(self):
        def external_edit(path, expected, old_pids):
            changed = plistlib.loads(path.read_bytes())
            changed["Unrelated"] = "external edit"
            path.write_bytes(toggle.encoded(changed))
            raise toggle.WallpaperError("verification failed")

        with patch.object(toggle, "agent_pids", return_value={"123"}), \
             patch.object(toggle, "restart_agent"), patch.object(toggle, "verify", side_effect=external_edit):
            with self.assertRaisesRegex(toggle.WallpaperError, "outside changes.*Backup"):
                toggle.apply_change(self.path, self.state, self.original, self.changed)
        self.assertEqual(plistlib.loads(self.path.read_bytes())["Unrelated"], "external edit")

    def test_verify_requires_replacement_pid_and_stability(self):
        expected = toggle.selection_contents(plistlib.loads(self.original))
        with patch.object(toggle, "agent_pids", return_value={"123"}):
            with self.assertRaisesRegex(toggle.WallpaperError, "did not relaunch"):
                toggle.verify(self.path, expected, {"123"}, timeout=0.01)
        with patch.object(toggle, "agent_pids", return_value={"456"}) as pids:
            toggle.verify(self.path, expected, {"123"})
        self.assertGreater(pids.call_count, 1)


if __name__ == "__main__":
    unittest.main()
