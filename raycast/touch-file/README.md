# Create File

A private macOS Raycast extension for creating a single empty file or updating an existing file's access and modification timestamps while preserving its contents.

- Run **Create File** and enter a filename such as `notes.txt` as the first argument. A file extension is optional.
- Optionally enter a directory as the second argument. Both fields remain editable, and the filename field has focus when the form opens.
- An explicit directory takes precedence. Otherwise the command uses the single selected Finder folder, or the frontmost Finder window's folder when a file or no item is selected.
- Multiple selections, a virtual location, or an unavailable Finder folder leave the directory empty. Enter an existing directory to continue.
- Directory paths can be absolute, home-relative, or prefixed with `~/` or literal `$HOME/`. Enter the filename as written, including spaces or special characters.

## Local installation and checks

Run from this directory with Node.js 22.18 or later.

```bash
npm ci
npm test
npm run typecheck
npm run build
npm run install:local
```

The distribution build writes to `dist/`. The local build installs the command in Raycast.
