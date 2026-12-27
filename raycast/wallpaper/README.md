# Toggle Wallpaper

Run **Toggle Wallpaper** from Raycast’s Script Commands, or invoke the executable from this repository.

```bash
./wallpaper-toggle.sh
./wallpaper-toggle.sh --status
./wallpaper-toggle.sh --dry-run
./wallpaper-toggle.sh --set macintosh
./wallpaper-toggle.sh --set sonoma-evening
```

- **Behavior** — When every explicitly configured desktop is Macintosh, switch to Sonoma Evening. Mixed or other desktop choices switch to Macintosh. SystemDefault is updated as a fallback.
- **Native providers** — Macintosh uses Apple’s generated wallpaper provider. Sonoma Evening uses Apple’s aerial provider and local full-size video. The command validates the asset ID against the installed English catalog.
- **Screen saver** — Each separate Idle choice is preserved, including its provider configuration. Linked wallpaper and screen saver choices are split so the old shared choice remains the screen saver. Entries with only an Idle choice are left alone.
- **Macintosh appearance** — The command saves the active Macintosh selection for the reverse switch. Without a current or cached choice, it uses dark gray in Dark appearance.

## Requirements

- **macOS 15** with `/usr/bin/python3` available through Xcode Command Line Tools.
- Sonoma Evening must already be downloaded in System Settings → Wallpaper. Its asset UUID is `94DAB450-A650-4DFC-99B2-A0F0D8AD6649`.
- Run as the signed-in desktop user. The command uses the user's wallpaper store and restarts their WallpaperAgent process. It uses no Settings automation or Accessibility permissions.
- Apple’s store is undocumented. Unknown selection types or malformed entries stop the command. Review the schema before running on another macOS major version.

## Backups and verification

Before a write, the command records the original bytes under `~/.local/state/raycast-wallpaper-toggle/backups/`. It installs the new plist atomically, waits for a new WallpaperAgent PID, and confirms that desktop and screen saver choices are stable on readback. If verification fails, it attempts to restore the original bytes. If unrelated store settings changed in the meantime, it preserves the current store and reports the backup path.

Readback verifies the stored native provider and screen saver settings. Visual rendering requires a separate check.

```bash
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=wallpaper /usr/bin/python3 -m unittest discover -s wallpaper/tests -v
```

The fixture tests exercise both directions, screen saver preservation, catalog checks, and failure recovery without modifying the live store or restarting WallpaperAgent.

### Verified on this Mac

On macOS 15.7.4 (build 24G517), the actual Raycast wrapper was run twice:

1. Macintosh → Sonoma Evening: a new WallpaperAgent process loaded the aerial
   choice. Sequoia's `WallpaperVideoExtension` opened the exact local
   `94DAB450-A650-4DFC-99B2-A0F0D8AD6649.mov` movie.
2. Sonoma Evening → Macintosh: a new `WallpaperMacintoshExtension` started,
   and both desktop entries matched the original Macintosh Content exactly,
   including `colorScheme=darkGray` and `appearanceMode=dark`.
3. Both scopes retained the original screen saver Content, and the Spaces and
   Displays dictionaries were unchanged. All 13 fixture tests passed.

The command's stored selection and native renderer were checked; no visual
screenshot inspection or Raycast UI automation was used. The wallpaper store
was readable and writable in this session without Full Disk Access.

## References

- Apple’s public API for setting a desktop image file. [NSWorkspace documentation](https://developer.apple.com/documentation/appkit/nsworkspace/setdesktopimageurl(_:for:options:))
- WallpaperAgent store format and native aerial handling. [Aerial discussion](https://github.com/JohnCoates/Aerial/issues/1332)
- WallpaperAgent store transaction and readback approach. [PaperSaver](https://github.com/AerialScreensaver/PaperSaver)
