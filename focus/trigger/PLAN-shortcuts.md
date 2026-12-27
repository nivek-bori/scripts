# Test shortcuts that actually reach Hammerspoon · plan

Read `../PLAN.md` first: its ground rules (section 0), model and contracts apply here, with one change: `config.lua` is edited in this plan, and that edit is made **last** (step 6), after the code and the tests are done. Saving `config.lua` makes a running Hammerspoon reload, so it must never be saved while the code is half-changed.

**You own (may edit):** `main.lua`, `trigger/config_check.lua`, `config.lua` (last, and only as step 6 says), in `action_require_progress_proof/` the files `action.lua` and `clover.html`, the tests named in section 4, and the two new live-check files in section 5. Everything else is read-only.

## 1. What is wrong (measured, do not re-diagnose)

Kevin reports that the shortcuts for the proof test window, ⌃⌥⌘T and ⌃⌥⌘F, do nothing.

Hammerspoon's side is fine. In an isolated Hammerspoon running this project, both shortcuts bind, and when the key events are posted to the system directly, both fire and the preview opens:

```
hotkeys: ctrl+alt+cmd+f bound | ctrl+alt+cmd+t bound
  hotkey callback fired: f
PASS synthetic ctrl+alt+cmd+f -> preview open: true
  hotkey callback fired: t
PASS synthetic ctrl+alt+cmd+t -> preview open: true
```

The key presses never arrive. Kevin runs Karabiner-Elements, which rewrites keys before any app sees them. Two of his enabled rules in `~/.config/karabiner/karabiner.json` consume exactly these two shortcuts:

| Shortcut | Karabiner rule | What his keyboard sends instead |
| --- | --- | --- |
| ⌃⌥⌘T | "App Switcher Replacement/Extensions/Removals": `t` with left Control + left Option held, any other modifiers allowed → `spacebar` with Control + Option | ⌃⌥(⌘)Space. It can never work. |
| ⌃⌥⌘F | "Arrow Keys: using RG + ASDFQE": `f` with **right** Command held, any other modifiers allowed → `right_arrow` | ⌃⌥→ whenever the Command key used is the right one (and on most of his keyboards the right Option key is also mapped to right Command). |

With Control + Option + Command held, his enabled rules consume these letters: `t` always; `a`, `s`, `d`, `f`, `q`, `e` with right Command. Every other letter, digit and function key passes through untouched. Karabiner also *sends* ⌃⌥P, ⌃⌥B, ⌃⌥K and ⌃⌥Space for his own purposes (without Command).

## 2. The fix

The shortcuts move into `config.lua`, default to keys Karabiner leaves alone, and the two dead ones are removed.

### 2.1 `config.lua` (step 6, last)

Add this section between `actions` and `rules`. Change nothing else in the file.

```lua
  -- Shortcuts for trying the interfaces. Nothing is blocked by them. Modifiers first, the key last.
  -- Karabiner rewrites some keys before Focus sees them (T with Control+Option; A S D F Q E with right Command),
  -- so pick others.
  shortcuts = {
    test_proof_window = { "ctrl", "alt", "cmd", "p" },
    -- test_grace_countdown = { "ctrl", "alt", "cmd", "g" },
  },
```

### 2.2 `trigger/config_check.lua`

`shortcuts` becomes a third optional top-level key (the unknown-setting check must allow it). `known.shortcuts` is supplied by `main.lua`: `{ "test_proof_window", "test_grace_countdown" }`. When `config.shortcuts` is present, check it after `actions` and before `rules`, raising with the existing `fail`:

| Problem | Message (after `Focus config: `) |
| --- | --- |
| not a table | `shortcuts must look like { test_proof_window = { "ctrl", "alt", "cmd", "p" } }.` |
| a name that is not known | `unknown shortcut "<name>".` |
| a value that is not an array of at least two strings, where all but the last are distinct members of `ctrl`, `alt`, `cmd`, `shift` and the last is a non-empty lowercase key name that is not one of those four | `shortcut "<name>" must list modifiers (ctrl, alt, cmd, shift) and then one key, like { "ctrl", "alt", "cmd", "p" }.` |

Absent `shortcuts` is valid. An empty table is valid (no shortcuts). `known.shortcuts` absent must not break the check (treat as no known names), so existing callers and tests keep working.

### 2.3 `main.lua`

- `local SHORTCUTS = { "test_proof_window", "test_grace_countdown" }` beside `TRIGGERS` and `ACTIONS`; pass it as `known.shortcuts`.
- The shortcuts in force are `config.shortcuts`, or, when the config has no `shortcuts` key at all, `{ test_proof_window = { "ctrl", "alt", "cmd", "p" } }`.
- Add a small local `label(shortcut)` that turns `{ "ctrl", "alt", "cmd", "p" }` into `⌃⌥⌘P`: modifier glyphs in the order ⌃ ⌥ ⇧ ⌘ whatever order they were written in, then the key in upper case.
- Replace the two hard-coded `hs.hotkey.bind` calls (F and T) and the fields `focus.previewHotkey` and `focus.testUIHotkey` with one table, `focus.hotkeys` (name → binding):
  - `test_proof_window`, only when the proof action is loaded: runs `focus.preview()`. While a proof is live this already brings the live window forward.
  - `test_grace_countdown`, only when there is a countdown: runs `focus.previewCountdown()`.
  - Bind with `pcall(hs.hotkey.bind, modifiers, key, fn)`. If it fails (for example an unknown key name), print the error and `hs.alert.show("Focus · the shortcut " .. name .. " could not be set.")`; carry on.
  - A shortcut whose feature is not loaded is simply not bound.
- `focus.shortcutLabels` (name → label) for the shortcuts that were bound.
- Give the proof action the label: add `showShortcut = <label of test_proof_window, or nil when not bound>` to the `host` table passed to **that** action. Because actions are built before the hotkeys today, compute the label before the actions are loaded (it depends only on the config) and bind the hotkeys where they are bound now. If binding then fails, the label stays as it is: do not restructure for that case.
- Shutdown deletes every binding in `focus.hotkeys`.
- ⌃⌥⌘T and ⌃⌥⌘F are no longer bound anywhere.

### 2.4 The Hide button's tooltip

It currently says `press ⌃⌥⌘T`, which is wrong.

- `action_require_progress_proof/action.lua`: every snapshot gains `shortcut = host.showShortcut` (a string or `nil`). Nothing else changes.
- `action_require_progress_proof/clover.html`: in `renderFocus`, set the Hide button's `title` from the snapshot: `Hide this window. It comes back when you open a distraction` + (shortcut is a non-empty string ? `, press ` + shortcut : ``) + `, or pick it from the menu bar.` Set it with the `title` property, never as HTML. The static `title` attribute in the markup becomes the version without a shortcut.
- `view.lua` needs no change (it forwards the snapshot as it is).

## 3. What stays as it is

The menu-bar items, `focus.preview()`, `focus.previewCountdown()`, the preview behaviour, and everything about triggers and actions.

## 4. Tests

| File | Must prove |
| --- | --- |
| `trigger/tests/config_check.lua` | No `shortcuts` passes; an empty table passes; the default table passes; both names together pass; each row of the 2.2 table raises its exact message (not a table; unknown name; no modifiers; a non-modifier before the key; a duplicate modifier; an empty key; an upper-case key; a modifier as the key; a non-string entry; a non-array). The check still works when `known.shortcuts` is absent. The real `config.lua` passes (before and after step 6). |
| `trigger/tests/main.lua` | With no `shortcuts` in the config, exactly one hotkey is bound: ctrl+alt+cmd+p, and it runs the proof preview. With both names configured and `grace_trigger`, two are bound and each runs its own preview. With `immediate_trigger`, `test_grace_countdown` is not bound. With the proof action off, `test_proof_window` is not bound. With `shortcuts = {}` nothing is bound. A binding that raises alerts with the 2.3 message and the rest still loads. `focus.shortcutLabels.test_proof_window` is `⌃⌥⌘P` for the default and `⌃⌥⇧⌘K` for `{ "cmd", "shift", "alt", "ctrl", "k" }`. The proof action's `host.showShortcut` is that label; other actions' hosts have none. Nothing binds `t` or `f`. Shutdown deletes every binding. Remove the checks of `previewHotkey` and `testUIHotkey`. |
| `trigger/tests/integration.lua` | The hotkey checks follow the same change: the default shortcut opens the preview; no `f` or `t` binding exists; shutdown deletes it. The proof snapshots carry `shortcut = "⌃⌥⌘P"`. |
| `action_require_progress_proof/tests/action.lua` | Snapshots carry `shortcut` from `host.showShortcut` (live and preview), and `nil` when the host has none. |
| `action_require_progress_proof/tests/clover.swift` | With `shortcut: "⌃⌥⌘P"` in a live snapshot the Hide button's title contains `press ⌃⌥⌘P`; without it the title has no `press`; a shortcut string containing markup is shown as text. Existing checks still pass. Run it: `swift action_require_progress_proof/tests/clover.swift` (off-screen, safe). |
| `trigger/tests/live_smoke.lua` | It checks that "the menu and both hotkeys exist": change that to the new `focus.hotkeys.test_proof_window`. Do not run it unless section 5's conditions hold; just keep it correct. |

Run `sh run_tests.sh trigger action_require_progress_proof` while iterating and `sh run_tests.sh` once at the end.

## 5. Live check (required, isolated)

Add `trigger/tests/live_shortcuts.sh` and `trigger/tests/live_shortcuts.lua`, modelled on `trigger/tests/live_smoke.sh` and `.lua` (read them first). This check binds real global hotkeys, so, like `live_smoke.sh`, **it refuses to run when a Hammerspoon is already running** (`pgrep -x Hammerspoon`). If one is running when you get here, do not stop it: skip the live check and say so in your report. End the throwaway process only by its own pid, taken from its `SENTINEL pid=<n>` line, and only while its arguments still name this run's `init.lua` (as `trigger/tests/live_countdown.sh` does); never `pkill -x Hammerspoon`.

Kevin is using this Mac. At most **three runs**, each under 20 seconds. The check posts a few key events with `hs.eventtap.keyStroke`; post only the ones listed here, and take no screenshots.

`live_shortcuts.lua`, inside the throwaway Hammerspoon:

1. `SENTINEL pid=…`, `hs.closeConsole()`, `xpcall`, watchdog, `EXIT`, as in `live_smoke.lua`. Before loading the project, replace `hs.settings.get/set/clear` (in-memory), `hs.osascript.applescript` (returns `true, { "https://example.com/", "tab-1" }` for the read-tab script, `true, false` otherwise), `hs.urlevent.openURL` and `openURLWithBundle`, `hs.eventtap.new` (fake tap), and `hs.reload` (logs `FAIL reload called`). Do **not** replace `hs.hotkey.bind` or `hs.eventtap.keyStroke`.
2. Load `main.lua` with `options.config` = the real `config.lua`'s table with `shortcuts = { test_proof_window = { "ctrl", "alt", "cmd", "p" }, test_grace_countdown = { "ctrl", "alt", "cmd", "g" } }`. Log `PASS`/`FAIL`: both names are in `focus.hotkeys`; `focus.shortcutLabels.test_proof_window == "⌃⌥⌘P"`.
3. After 1 s post ⌃⌥⌘P: `hs.eventtap.keyStroke({ "ctrl", "alt", "cmd" }, "p", 20000)`. 1.3 s later: `PASS` when the proof action `isPreviewing()`. Then close the preview with the action's `dispatch({ action = "closePreview" })`.
4. 0.7 s later post ⌃⌥⌘G. 1 s later: `PASS` when `focus.countdown.text()` is not `nil` (the countdown preview is showing).
5. 0.5 s later post ⌃⌥⌘T, and 1 s after that ⌃⌥⌘F. 1 s later: `PASS` when the proof action is **not** previewing (the old shortcuts are gone).
6. Call `hs.shutdownCallback()`, log `EXIT`, quit.

Posted key events do not pass through Karabiner, so this proves that Hammerspoon receives ⌃⌥⌘P and ⌃⌥⌘G when the keyboard sends them. That the keyboard does send them is established in section 1 from his Karabiner rules; do not try to test Karabiner.

## 6. `config.lua`, last

Only when sections 2.2 to 5 are done and `sh run_tests.sh` passes: check `pgrep -x Hammerspoon`. Make the 2.1 edit to `config.lua` either way (if a Hammerspoon is running, the save reloads it onto the finished code, which is intended). Then run `sh run_tests.sh trigger` once more.

## 7. Acceptance

1. `sh run_tests.sh` passes.
2. `swift action_require_progress_proof/tests/clover.swift` passes.
3. `grep -n '"t"\|"f"' main.lua` shows no hotkey binding, and `grep -rn "⌃⌥⌘T\|⌃⌥⌘F" --include="*.lua" --include="*.html" .` prints nothing outside tests that assert their absence.
4. The live check passes, or is reported as skipped because a Hammerspoon was running.
5. You edited only the files this plan allows, in the order it requires, and staged or committed nothing. No `/tmp/focus-live-*` directory is left.

## 8. Report back

Reply with: the diffs of `main.lua`, `trigger/config_check.lua`, `config.lua`, `action.lua` and the changed part of `clover.html`; the output of `sh run_tests.sh` and of `clover.swift`; the live-check log (or why it was skipped); the acceptance checks; every deviation from this plan and why.
