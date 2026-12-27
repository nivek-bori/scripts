# Two-step proof window with meditation inside

Design: "Focus proof · Two steps" (screens C1, C2, and C2 · Meditation, checking).

## Behavior

1. **Step 1, plan.** Heading `What are you doing?`, seven activity chips (Work, Meditation, Art, Read, Go, Journal, Learn; Work selected first), then what that activity needs, then one full-width button.
   - Work: `Task` and `Small step`. Read, Journal, Learn: today's summary question and placeholder. Button `Continue to evidence`.
   - Art: text `Show evidence of what you made.` Go: `Show evidence of a game or practice.` Button `Continue to evidence`.
   - Meditation: text `Meditate for 5 minutes with your eyes closed, and record it on your phone or camera.` Button `Continue to recording`.
   - Continue checks the required fields with the existing messages and focus behavior ("Fill this in before verifying." becomes "Fill this in before continuing."; same for "Shorten this answer…"). It posts nothing to Lua.
2. **Step 2, evidence.** A recap (`h1` plus a line), a divider, then evidence.
   - Work recap: the task, then the small step. Read, Journal, Learn: the activity name, then the summary. Art, Go: the activity name only. Clamp the title to 2 lines and the line to 3; put the full text in `title`.
   - Evidence label: `Show 10 minutes of it` for Work, Read, Journal, Learn; `Evidence` for Art and Go. The four tiles stay one row of four, exactly as now, then attachment rows, then `Verify with Codex`.
   - Meditation recap: `5 minutes of meditation`, then `Eyes closed for at least 97% of it. Checked on this Mac, never uploaded.` Label `Add today’s recording`; two large tiles (104 px high, 26 px icons, 16 px text) `Choose from Photos` and `Choose a file`; a row with the film icon, the file name, `From Photos` or `From a file`, and `Remove`; button `Verify recording`.
   - While the recording is checked, the label and the two tiles are replaced by a bordered white card: `Checking on this Mac` with `42%` at its right, over an 8 px progress bar (`role="progressbar"`). During first-time setup the card says `Preparing the eye check. This happens once and needs the internet.` with no percentage or bar. The button becomes the outlined `Cancel check`. The recording row stays; its Remove is disabled.
3. **Header.** The brand on the left. Step 1 has nothing on the right; step 2 has `← Back` where Minimize was. Remove the Minimize button and its `eye-off` icon. A preview keeps its `Preview ×` group at the far right on both steps, after Back. Keep the header the same height on both steps.
4. **Back** returns to step 1 and keeps the answers, attachments and recording. It is disabled while `busy`, like the other controls. It posts nothing.
5. **Keys.** Cmd+Q, W, M, H already hide a live window or close a preview (`closeKeys`). Keep that, and the `hide` message. Escape still closes a preview.
6. **Notices** (Codex's answer, errors, the lockdown notice) show on both steps above the button. Choosing a different activity dismisses the feedback then showing; a different text, or feedback arriving after an operation, shows again.
7. A new session, and a preview that just passed, go back to step 1 with Work selected and empty drafts.
8. Meditation passes only through the eye check. Codex no longer accepts it.

## Lua

`action_require_progress_proof/action.lua`
- `deps.picker` and `deps.eyeCheck` default to `sourceDir .. "/../action_record_20_minute_meditation/picker.lua"` and `eye_check.lua`. Load them lazily, on the first use, in a `pcall`; a load failure shows `The eye check could not run. Try again.` and never breaks the rest of the proof.
- New file `action_require_progress_proof/meditation.lua` owns everything about the recording so `action.lua` stays small: asked day, used-until, choosing, checking, failure text. Port the logic from `action_record_20_minute_meditation/action.lua` (read all of it first); do not edit that action. Same settings keys, `focus.meditation.askedDay.v1` and `focus.meditation.usedUntil.v1`, through `host.settings or hs.settings`, every access in a `pcall`.
  - `activate` saves today as the asked day. `resume` reads it, and uses today when it is missing or malformed. A preview uses today and saves nothing. A live release by any activity clears it.
  - Passing saves `recorded_end_epoch` as used-until, then calls `session.release({ verified = true })`, the same call Codex's approval makes, so grace refills and the success notice shows. If release fails, keep the accepted result, show the existing `RETRY_RELEASE` text, and let Verify retry the release without checking again. Choosing or removing a recording clears an accepted result.
- Session: `session.recording`, `session.accepted`, `session.progress`, `session.askedDay`. Tear-down removes an owned recording (`picker.remove`) in every path that clears attachments: preview end, release, stop.
- Generalize `operationStart` instead of copying it: the starter also receives `isCurrent`, and a stale result from `photos` or `file` goes to `picker.remove`, never `media.remove`.
- `busy` values: the existing ones plus `photos`, `file`, `setup`, `check` (`verify` stays Codex only).
- Progress: re-render when the phase changes or the fraction moved by at least 0.01.
- New messages, each with exactly these keys: `{action="chooseRecording", source="photos"|"file"}`, `{action="removeRecording"}`, `{action="verifyRecording"}`, `{action="cancelCheck"}` (only while `setup` or `check`). `verify` with `answers.activity == "meditation"` is refused.
- `capturesElsewhere` includes `photos` and `file`; `cancelCapture` also accepts them.
- Snapshot gains `recording = { name, source }` or nil, and `progress` (0 to 1, only while `check`).

`action_require_progress_proof/view.lua`
- Validate the new messages in `validMessage` with exact keys; step aside for `photos` and `file`.

`action_require_progress_proof/review.lua`
- Remove meditation from the categories and the rubric. Keep every other rubric word as it is.

## Page details

- Chips are `input type="radio"` (visually hidden) inside labels in a `role="radiogroup"` labelled by the heading, so arrow keys work; visible focus ring on the chip. Selected chip: `#24583c` background and border, `#f5fbf4` text and icon. Others: white, border `#c4d5c4`, icon `#2f7a4c`. 42 px high, 16 px side padding, 8 px gap, 15 px weight 600, pill corners, wrapping.
- Heading 26 px, weight 650, letter spacing -0.4 px. Supporting text 15 px, `#3f5a48`. Recap divider `#d6e2d5`, 20 px below the text. Primary button is the existing `.verify`. Back uses the existing `.outlined` look: 34 px high, arrow-left icon, 14 px weight 600.
- Icons are inline symbols from Lucide: briefcase, flower-2, palette, book-open, circle-dot, notebook-pen, graduation-cap, arrow-left, images, folder-open. Exact path data can be read from the design: `blob platform readDesign --json '{"design":"d_82841e196d1b8ee487b1","node":"17ee88a2"}'` (also nodes `8d9177da`, `8c09bb27`, `cb17f957`). Reading only; never write to it.
- One form. Its submit does Continue on step 1 and Verify on step 2, so Enter in Task continues.
- Moving to step 2 focuses its heading (`tabindex="-1"`, no visible ring); Back focuses the selected chip. Announce the step change in the live region.
- Window height keeps following the panel through the existing `measure()`.
- File names go through `safeName` and `textContent`. No new network, CSP or bridge access.

## Tests

- `tests/action.lua`: choose, replace, remove, cancel at the picker, setup then check, progress, pass, fail with problems, malformed result, release failure then retry without a second check, stale callbacks after cancel and stop, asked day on activate, resume and preview, used-until passed and saved, owned files removed on every end, Codex refused for meditation, attachments untouched by a meditation cancel.
- `tests/view.lua`: each new message accepted with exact keys and refused otherwise; stepping aside.
- `tests/review.lua`: meditation is refused.
- `tests/clover.swift`: rewrite for two steps. Keep every existing behavior check that still applies. Cover each activity's step 1 and step 2, Back keeping answers and attachments, header contents on both steps live and in preview, busy locking, the check card, setup and cancel, feedback dismissal, close keys on both steps, radio arrow keys or their DOM semantics, layout at 624 and 400 px, no overflow at 360 px height.
- Pictures: `CLOVER_SCREENSHOTS=<folder>` saves step 1 and step 2 for Work and Meditation, and the check in progress.
- Commands: `sh run_tests.sh action_require_progress_proof` and `swift action_require_progress_proof/tests/clover.swift`.

## Startup counts as grace running out (built separately, in main.lua and action_grace_period)

- A real launch (a new Hammerspoon process) starts with grace used up and saved. A config reload changes nothing.
- At launch Focus reads Dia's active tab even when another app is in front. A listed site removes the tab and starts proof at once. Otherwise the first visit to a listed site does.
- The impulse question starts only more than five seconds after proof and removal were started, so it can never come before proof.
