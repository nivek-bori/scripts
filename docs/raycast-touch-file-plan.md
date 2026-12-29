# Raycast Create File

## Requested behavior

- Add a private local Raycast extension named Create File beside Move File and Copy File.
- First launch argument and first form field: filename, including its extension.
- Second launch argument and second form field: optional directory.
- A supplied directory wins. Otherwise prefill from one selected Finder folder; if no folder is selected, use the frontmost Finder window's current folder.
- Multiple selected Finder items must not produce multiple files or choose an arbitrary item: leave the field empty with an actionable error until a directory is explicitly supplied.
- No Finder folder, virtual Finder location, or denied access leaves an editable directory field with an explanation.
- One submission invokes touch on exactly one validated absolute file path. Existing files retain content and receive updated timestamps.

## Implementation

- Create `raycast/touch-file` with the same API, TypeScript, form, toast, and build conventions as the existing two extensions; do not alter those extensions.
- Declare ordered filename and optional directory launch arguments. Render an editable form prefilled from those arguments and Finder. Filename autofocus; submission guard prevents duplicate concurrent requests.
- Separate file/path and Finder helpers from React for focused node tests. Use JXA via execFile to read one selection and the frontmost Finder window only; JSON encodes paths without newline splitting. Pass user paths as arguments, never executable source.
- Accept literal filenames including spaces, quotes, Unicode, shell metacharacters, and leading hyphens. Reject empty or whitespace-only names, slash, NUL, dot, and dot-dot. Do not require an extension.
- Expand tilde and literal `$HOME` directory prefixes safely, following existing extensions' home-relative path behavior. Require a real existing directory. Reject an existing directory as the filename destination. Use `/usr/bin/touch` with one absolute path.
- Provide a local install command using Raycast's build without an output override; distribution builds continue to output to dist. Reuse the existing icon asset.
- Add a short README with invocation, fallback rules, existing-file semantics, and relevant checks. Add no code comments.

## Verification

- Test destination resolution for explicit directory bypass, one selected folder, a selected file, no selection, multiple selections, no Finder window, and invalid locations.
- Test real temporary file creation, literal unusual filenames, untouched contents on existing files, timestamp refresh, invalid filename/directory rejection, and absence of extra files in other directories.
- Keep temporary artifacts under `~/tmp/blob/raycast-touch-file/9127332c-cace-47b2-8b08-9cf79eafa501`.
- Run focused tests, TypeScript checking, distribution build, and local install. Inspect installed manifest and command bundle.
- Verify actual Finder resolution using task-created temporary folders/windows when possible; close only those created for this check.
- Review and commit only task files. Open a PR if GitHub access permits; do not merge.

## Verification results

- Seven focused tests passed; TypeScript check and distribution build passed.
- Local installation passed; installed manifest confirms filename first (required), directory second (optional), and the command bundle exists.
- Live Finder integration passed with two task-created windows: only the frontmost folder received the file. One selected folder took priority; multiple selected folders were rejected; an explicit directory bypassed selection; a selected file fell back to the open folder; no window left the field empty.
- Existing-file verification confirmed unchanged contents and a refreshed timestamp. All task-created Finder windows were closed after verification.
- Raycast's form was not visually inspected because GUI access was unavailable.
