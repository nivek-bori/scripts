# The picker, the panel and the action · plan

Read `../PLAN.md` (ground rules in section 0; the action contract in 4.4) and `PLAN.md` in this folder (this feature: what Kevin asked, how it works, the three contracts, the disk budget) first.

**You own:** everything in `action_record_20_minute_meditation/` **except** the `verifier/` folder (another helper is building it right now; you build against its contract in `PLAN.md` 3.1, never against its files). You edit nothing outside this folder. Read-only material to copy from: `../action_require_progress_proof/` (`view.lua`, `clover.html`, `action.lua`, `media.lua`, `native/`, `assets/`, and their tests).

You never launch Hammerspoon in this phase. The panel is checked on screen in phase 2.

## 1. What you build

```
action_record_20_minute_meditation/
├── action.lua          ← the session: choose a recording, verify it, release
├── view.lua            ← the Hammerspoon window for the panel
├── panel.html          ← the panel
├── picker.lua          ← runs the native picker (Photos or a file)
├── eye_check.lua       ← runs verifier/setup.sh when needed, then verifier/verify.py
├── assets/             ← dm-sans.woff2 and OFL.txt, copied from the proof action
├── picker/             ← main.swift and build.sh for FocusMeditationPicker.app
└── tests/
```

## 2. The native picker: `picker/`

To the contract in `PLAN.md` 3.2. Model `build.sh` on `../action_require_progress_proof/native/build.sh` (staging directory, `Info.plist` written by the script, `swiftc -O` for macOS 14, ad-hoc `codesign`, atomic replace) with: bundle name `Focus Meditation Picker`, identifier `com.focus.meditation-picker`, executable `FocusMeditationPicker`, `LSUIElement` true, output `picker/.build/FocusMeditationPicker.app` (so `build_dir="$source_dir/.build"`). No camera or Photos-library usage strings: the system picker runs out of process and needs no permission.

`main.swift`:

- `photos DESTDIR`: an `NSApplication` (accessory), activated, presenting a `PHPickerViewController` configured with `filter = .videos`, `selectionLimit = 1`, and `preferredAssetRepresentationMode = .current` (the original file, never a re-encoded copy: the eye check needs the file's own creation times). On a pick, load the file representation for the movie type, **move** it into `DESTDIR` under its original file name while the callback is still running (move, do not copy: these files can be large), print the absolute path, exit `0`. Cancel or closing the window: exit `2`. An out-of-space error: exit `5`. Anything else: one line on stderr, exit `1`.
- `file`: an `NSOpenPanel` accepting only movie types (`UTType.movie`), single selection, not resolving aliases to anything but files; print the absolute path, exit `0`; cancel exit `2`.
- Any other arguments: usage on stderr, exit `64`.

You cannot click through a picker, so what you can check is limited: it compiles; wrong arguments exit `64`; and, **once per mode**, that it starts and shows its window without crashing (start it, wait 3 seconds, check the process is still alive, terminate it). Kevin is using this Mac, so do that once per mode and no more. Say in your report that picking itself is untested.

## 3. `picker.lua`

`dofile` returns a table.

- `Picker.start(source, done) -> handle | nil, message`. `source` is `"photos"` or `"file"`. Builds the helper first when it is missing or older than `picker/main.swift` or `picker/build.sh` (run `/bin/sh picker/build.sh` through `hs.task`, 90-second limit; failure → `done(nil, "Couldn’t prepare the picker. Try again.")`). For `photos`, makes a private directory with `/usr/bin/mktemp -d -t focus-meditation` and passes it. `handle.stop()` ends it without calling `done`.
- `done(recording, message)` is called exactly once unless stopped: `recording = { path = …, name = <file name>, source = source, owned = (source == "photos"), dir = <the private directory or nil> }` on a pick; `done(nil, nil)` on cancel; `done(nil, message)` on failure, with these messages: exit `5` → `Not enough free disk space to bring that video out of Photos.`; `photos` other failure → `Couldn’t open Photos. Try again.`; `file` failure → `Couldn’t open the file picker. Try again.` A path that is not absolute, or names no readable non-empty file, is a failure.
- `Picker.remove(recording)`: for an `owned` recording, delete the file and its private directory. For a file the user chose in place, do nothing. Safe to call twice.

## 4. `eye_check.lua`

`dofile` returns a table.

- `EyeCheck.start(path, options, onProgress, done) -> handle | nil, message`. `options = { askedDay = "YYYY-MM-DD", usedUntil = <number or nil> }`.
  1. If `verifier/.venv/READY` does not exist: `onProgress("setup")`, run `/bin/sh verifier/setup.sh` (5-minute limit). Failure → `done(nil, "The eye check could not be prepared. Check the internet connection and try again.")`.
  2. `onProgress("verify", 0)`, then run `verifier/.venv/bin/python verifier/verify.py <path> --asked-day <day> [--used-until <n>] --progress` (15-minute limit → `done(nil, "The eye check took too long. Try again.")`). Never build a shell command line from the path: pass arguments as a list to `hs.task`.
  3. While it runs, read stderr as it arrives (use `hs.task`'s streaming callback, and collect stdout there too, since the final callback may then receive only what was not streamed) and call `onProgress("verify", fraction)` for each `PROGRESS <number>` line, with the number clamped to 0..1.
  4. On exit `0`: decode stdout as JSON. It must be a table with a boolean `verified`, a string `summary`, and an array `problems` whose entries each have a string `message`; `verified` must be false whenever `problems` is not empty. Then `done(result)`. Anything else (other exit status, undecodable or malformed output) → `done(nil, "The eye check could not run. Try again.")`. A malformed result can never count as verified.
- `handle.stop()` ends whatever is running and guarantees no further `onProgress` or `done`.
- `done` is called exactly once unless stopped.

## 5. `panel.html`

One self-contained page in the Clover Soft language of `../action_require_progress_proof/clover.html`: copy its `<head>` (the Content-Security-Policy with a nonce of your own, the DM Sans `@font-face` with the `__DM_SANS_BASE64__` token, the colour variables, and the component styles you use: panel, title bar, icons, labels, tiles, attachment row, notices, footer, buttons, the Hide button, the narrow-screen rules). Same 642 × 600 panel, same typography. No network, no storage, no dynamic HTML from data: text goes in through `textContent`, `title` or `value` only. No reset control.

Content, top to bottom:

- **Title bar:** the leaf icon and `Meditation check` on the left. On the right, live: the shield, `Distractions blocked`, and the `Hide` button; preview: `Preview` and the close button. Exactly as the proof panel does it, including the Hide button posting its message directly.
- **Heading block:** small label `Today’s meditation`; heading `Show your 20 minutes`; supporting line `Add today’s recording: a video, or an iPhone time-lapse. It passes when your eyes are closed for at least 97% of 20 minutes. It is checked on this Mac and never uploaded.`
- **Two tiles** in one row, icon over label: `Choose from Photos` and `Choose a file`.
- **Attachment row** when a recording is chosen: its file name (as text, direction-override characters stripped as the proof panel does), `From Photos` or `From a file` beneath it, and a remove button.
- **While busy:** one notice with `Waiting for Photos…`, `Waiting for a file…`, `Preparing the eye check. This happens once and needs the internet…`, or `Checking the recording on this Mac… 42%` (the percentage from `progress`, omitted when `progress` is `nil`), and a `Cancel` button.
- **Feedback notice:** the snapshot's `feedback`, shown as text with line breaks kept.
- **Footer:** the primary button `Verify`, enabled only when a recording is attached and nothing is busy.

Bridge: register `window.renderMeditation(snapshot)` before sending the string `"ready"` to `window.webkit.messageHandlers.focusMeditation.postMessage`.

Snapshot (everything the page ever receives):

```lua
{ preview = <bool>, busy = nil | "photos" | "file" | "setup" | "verify", progress = <0..1> | nil,
  attachment = <file name> | nil, source = "photos" | "file" | nil,
  feedback = <string> | nil, verified = true | nil, shortcut = <"⌃⌥⌘M"> | nil }
```

Messages the page sends (each an object with exactly these keys):

| Message | When |
| --- | --- |
| `{action: "choose", source: "photos"}` / `{action: "choose", source: "file"}` | a tile is clicked |
| `{action: "cancel"}` | Cancel is clicked |
| `{action: "remove"}` | the attachment's remove button |
| `{action: "verify"}` | Verify |
| `{action: "hide"}` | Hide (live only, posted directly, never disabled) |
| `{action: "closePreview"}` | the preview's close button, or Escape in a preview |

As in the proof panel, a control that sends a message locks the others until the next render, except Hide. The Hide button's `title` is set from `snapshot.shortcut` exactly as the proof panel sets it.

## 6. `view.lua`

Copy `../action_require_progress_proof/view.lua` and change only what differs:

- the channel is `focusMeditation`, the page is `panel.html`, the render call is `window.renderMeditation(…)`, the window title is `Meditation check`;
- `validMessage` accepts exactly the messages in section 5 (`choose` with `source` of `photos` or `file`; the five simple actions; `closePreview` only in a preview; `hide` only when not a preview; no other keys);
- the states in which another window is in front, and the panel therefore steps aside, are `busy == "photos"` and `busy == "file"` (the proof view's `captureUsesOtherWindow`); there is no screenshot special case, so the `flush` rule tied to `"screenshot"` goes;
- everything else stays as it is, in particular `present` (floating level, then `show`, then `hs.focus()`), the 0.8-second re-assert, `tucked` and `view.hide()`, the policy and navigation callbacks, and the rule that this file never uses `hs.application.open`, `launchOrFocus` or `hswindow()`.

## 7. `action.lua`

To the contract in `../PLAN.md` 4.4 and `PLAN.md` 3.3. `return function(host, deps)`: `deps` may inject `picker` and `eyeCheck` (otherwise `dofile` `picker.lua` and `eye_check.lua`); the view is `host.view` or `dofile(view.lua)()`, validated to have `bind`, `render`, `focus`, `hide`, `close`, and bound once to `action.dispatch`. Settings come from `host.settings` (fall back to `hs.settings`), every call in `pcall`. Use the proof action as the model for sessions, operation tokens, snapshots as plain copies, and `pcall` around every view call.

**Sessions.** One live session at most, and one preview session at most, as in the proof action.

- `activate(_sighting, release)`: a preview is open → return `false` (the engine never fires during a preview). A live session already exists → it takes over the new `release`, return `true`. Otherwise: save today's date (`os.date("%Y-%m-%d")`) under `focus.meditation.askedDay.v1`, start a live session with that `askedDay` and this `release`, render, return `true`.
- `resume(release)`: a live session exists → it takes over `release`, return `true`. Otherwise read `focus.meditation.askedDay.v1` (today if absent or malformed), end any preview, start a live session with feedback `Choose today’s recording again to continue.`, return `true`.
- `preview()`: a live session exists → `view.focus`, return `false`. A preview exists → `view.focus`, return `true`. Otherwise open a preview session (`askedDay` = today) with feedback `Preview · nothing is blocked or saved. The recording is checked for real.`, return `true`.
- `stop()`: end both sessions without releasing: stop any operation, remove an owned recording, close the view. `focus.meditation.askedDay.v1` stays.
- `show()`, `isActive()`, `isPreviewing()`, `onDistractionBlocked()` (focus the view when live), `setNotice(text)` (shown ahead of the feedback, as in the proof action): as in the proof action.

**`dispatch(body)`** accepts only the messages of section 5 with exactly their keys, and only when a session exists:

- `closePreview`: preview only → end the preview (remove an owned recording).
- `hide`: live only → `view.hide`. Works in every state.
- `cancel`: only while `busy` → invalidate the operation's token, then stop its handle; `busy`, `progress` cleared; an existing recording is kept.
- `choose`: refused while `busy`. Start `picker.start(source, …)` with `busy = source`. Result: failure → feedback is the message; cancel → nothing changes; a recording → it replaces the current one (remove the old one if owned), feedback and any earlier result cleared.
- `remove`: refused while `busy` or with no recording → otherwise remove it (if owned) and clear feedback.
- `verify`: refused while `busy` or with no recording. Start `eyeCheck.start(path, { askedDay = session.askedDay, usedUntil = <focus.meditation.usedUntil.v1 or nil> }, onProgress, done)`; `onProgress("setup")` → `busy = "setup"`; `onProgress("verify", x)` → `busy = "verify"`, `progress = x` (re-render at most every 0.25 change or on phase change, so the page is not flooded).
  - `done(nil, message)` → feedback is the message.
  - `verified == false` → feedback is `result.summary`, a blank line, then each problem's `message` on its own line.
  - `verified == true`, preview → `verified = true` in the snapshot and feedback `Preview · ` .. `result.summary` .. ` This recording would be accepted.` Nothing is saved and the recording stays attached.
  - `verified == true`, live → save `result.recorded_end_epoch` (when it is a number) under `focus.meditation.usedUntil.v1`, then call `release()`. If it does not return `true`: feedback `Verified. The block is still active because settings could not be updated. Press Verify again.` and the session stays. Otherwise clear `focus.meditation.askedDay.v1`, end the session (remove an owned recording, close the view).
- Stale results (a callback whose token is no longer current, or whose session ended) are ignored; a recording delivered by a stale picker callback is removed if owned.

`release` is called only on that one path, at most once per successful verification, and never from `stop`, `cancel`, `remove` or a preview.

## 8. Tests

Lua suites run with `sh run_tests.sh action_record_20_minute_meditation` from the repository root (the runner picks up every `tests/*.lua` here). Follow the style of `../action_require_progress_proof/tests/`: fakes in a table, a count of checks, one summary line.

| File | Must prove |
| --- | --- |
| `tests/action.lua` | With a fake view, picker, eye check and settings, and `hs = nil` so any real Hammerspoon use fails: every rule in section 7, one check per sentence at least. In particular: `activate` saves the day and renders; `activate` during a preview returns `false` without releasing; a second `activate` hands the new `release` to the open session; `resume` uses the saved day; choosing from Photos and from a file; cancel during picking keeps the earlier recording; a replaced or removed owned recording is deleted and a file chosen in place never is; `verify` passes `askedDay` and `usedUntil`; progress and the setup phase reach the snapshot; a failed check shows the summary and every problem; a malformed or missing result never verifies; a verified live recording saves `usedUntil`, calls `release` exactly once, clears the day and closes the view; `release` returning `false` keeps the session with the retry message, and a second Verify calls it again; a verified preview saves nothing and releases nothing; stale picker and eye-check callbacks are ignored and their owned files removed; Hide works while busy and is refused in a preview; messages with extra or missing keys are refused; `stop` never releases and leaves the saved day; `setNotice` and `onDistractionBlocked` behave as in the proof action; the snapshot never contains a path. |
| `tests/view.lua` | The proof view's suite, adapted: same enforcement fakes (`hs.application` exposes only `frontmostApplication`; `hswindow` raises), the new message validation, hiding for `photos` and `file` and presenting again after, Hide and `tucked`, the re-assert timer. |
| `tests/picker.lua` | With fake `hs.task`, `hs.fs`, `hs.execute`: builds when the helper is missing or stale and not otherwise; the exit-status table of section 3, message for message; an owned recording for Photos and an in-place one for a file; a relative or empty path is a failure; `stop` silences `done`; `remove` deletes only owned files and is safe twice. |
| `tests/eye_check.lua` | With fake `hs.task`, `hs.fs`, `hs.json`: runs `setup.sh` only when `READY` is missing; the argument list (no shell string, `--used-until` only when given); progress parsing from streamed stderr, clamped; stdout collected whether streamed or final; each malformed-result case of section 4 gives the "could not run" message and never a verified result; both time limits; `stop` silences everything. |
| `tests/panel.swift` | The real page in an off-screen WebKit view, modelled on `../action_require_progress_proof/tests/clover.swift` (run from the repository root with `swift action_record_20_minute_meditation/tests/panel.swift`; nothing appears on screen): idle, each busy state with and without progress, attached, failed with a multi-line feedback, verified preview; each control posts exactly its message; Hide is visible only live, posts `{action: "hide"}`, and does not lock the controls; the Hide tooltip follows `shortcut`; Verify is disabled without a recording and while busy; a file name or feedback containing markup is shown as text; nothing overflows at 642 × 600 and at 320 × 480. |

## 9. Acceptance

1. `sh run_tests.sh action_record_20_minute_meditation` passes with the four Lua suites.
2. `swift action_record_20_minute_meditation/tests/panel.swift` passes.
3. `sh action_record_20_minute_meditation/picker/build.sh` builds the app; wrong arguments exit `64`; each mode started once and stayed alive for 3 seconds (then terminated by you, by its pid).
4. `grep -n "hs.application.open\|launchOrFocus\|hswindow\|:activate(" action_record_20_minute_meditation/view.lua` prints nothing, and `grep -rn "hs.settings" action_record_20_minute_meditation/action.lua` shows only the fallback when `host.settings` is absent.
5. You edited nothing outside this folder and nothing inside `verifier/`, staged or committed nothing, and never launched Hammerspoon.

## 10. Report back

Reply with: the list of files you wrote; the outputs of the acceptance checks; the panel's final wording where it differs from section 5 and why; what is untested (picking from Photos and from a file, at least); every deviation from this plan or from the contracts in `PLAN.md`, and why; anything in the eye check's or the engine's contract you found unclear or think will not fit.
