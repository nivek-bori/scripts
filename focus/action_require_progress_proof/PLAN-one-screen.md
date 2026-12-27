# The proof panel on one screen · plan

Read `../PLAN.md` first (ground rules in section 0, the model, the action contract in 4.4). A second helper works at the same time on `../trigger/PLAN-proof-toggle.md` (config, shortcut, Dia profile); section 3 below is the contract you share with it. **Implement section 3 exactly.**

**You own (may edit):** in `action_require_progress_proof/`: `clover.html`, `view.lua`, `action.lua`, `review.lua`, and `tests/action.lua`, `tests/view.lua`, `tests/review.lua`, `tests/clover.swift`, `tests/live_window.sh`, `tests/live_window.lua`. **Do not edit** `media.lua`, `evidence_file.lua`, `codex_solution_schema.json`, `native/`, `photo_camera/`, `assets/` (rebuilding the helpers re-asks for camera permission), anything outside this folder, or `../config.lua`.

Kevin's Hammerspoon is running this code now. Do not stop or reload it, never `pkill`/`killall` Hammerspoon, never touch `~/.hammerspoon` or Hammerspoon's settings, never run `codex`, never open the camera, do not stage or commit, no reset controls. Untouched copies of these files from before your work: copy them yourself to `/tmp/focus-one-screen-<random>/before/` first thing, and compare against them in your report.

## 1. What Kevin asked for

> increase the size of the focus proof header by 30%. implement this ui. allow for multiple uploads and have the height of this ui change dynamically based on the height of the items within it.

and earlier, for the same redesign:

> increase readability while keeping green theme. reduce clutter and unnecessary text and stuff. make this one screen, with increased height. have step one above and step 2 below, but don't demarkate the stops anymore. the codex verify should be one prompt instead of two.

"This UI" is artboard **A · Clover Calm** of the design *Focus proof · One screen*, which Kevin edited by hand. Section 2 is that artboard, measured; match it.

## 2. The panel (`clover.html`)

Rewrite the page. Keep from the current file: the Content-Security-Policy (with its nonce), the DM Sans `@font-face` with the `__DM_SANS_BASE64__` token, the inline SVG icon symbols you still use, text only through `textContent`/`value`/`title`, the activity data and per-activity fields, local validation, the stripping of direction-override characters from file names, Escape closing a preview, and the bridge pattern (`window.renderFocus` registered before posting `"ready"` to `window.webkit.messageHandlers.focusProof`). Everything else is new.

**Measured from the design** (px; colours exact):

| Part | Spec |
| --- | --- |
| Page | `html, body` transparent, no margin, height auto. |
| Panel | width 624 (fills the window's width), background `#f8fbf6`, border 1px `#c3d3c2`, radius 22, font DM Sans, colour `#1c3123`, `overflow: hidden`, column. **No fixed height** (section 4). |
| Title bar | row, space-between, align center, padding `18px 32px 6px 32px`. |
| Brand (30% larger than before) | leaf icon 23.4 × 23.4, then `Focus proof`; gap 10; 19.5px, weight 650, `#2a5a3c`. |
| Hide (live only) | eye-off icon 18 + `Hide`; height 34, padding `0 14px`, gap 6, border 1px `#bcd0bb`, radius 9, background `#ffffff`, colour `#24583c`, 600 14px, `white-space: nowrap`. Posts its message directly (never through the locking `send`), never disabled. Its `title` follows `snapshot.shortcut` as today. |
| Preview, instead of Hide | the word `Preview` (600 14px `#24583c`) and a 34 × 34 close button with the cross icon, same border/radius/background as Hide, `aria-label="Close preview"`. |
| Body | column, gap 20, padding `14px 32px 0`. |
| Field label | 15px, weight 650, `#1c3123`; gap 8 between label and control. |
| Controls | `select`, `input`, `textarea`: min-height 50, padding `12px 15px`, border 1px `#c4d5c4`, radius 12, background `#ffffff`, 16px, line-height 1.45. The select has the chevron icon at the right (18px). Textareas start at min-height 78 and grow with their text up to 160 (then scroll); no resize handle. Placeholders in `#5f7263` (contrast ≥ 4.5:1 on white). |
| Fields shown | Activity (select: Work, Meditation, Art, Read, Go, Journal, Learn). Work: **Task** (placeholder `What are you working on?`) and **Small step** (placeholder `One concrete step, 10 minutes or more`). Read/Journal/Learn: one textarea with the current per-activity label and placeholder. Meditation/Art/Go: no extra field. Labels are short: `Activity`, `Task`, `Small step`, and the summary's label. No hint paragraph under the step. |
| Gap before Evidence | an extra 4px (a 4px spacer, as in the design). |
| Evidence | label `Evidence`; a 4-column grid, gap 10, of tiles: height 68, column, centered, gap 6, border 1px `#c4d5c4`, radius 12, background `#ffffff`, 600 14px `#1c3123`, icon 20px `#2f7a4c` above the label: `Screenshot`, `Photo`, `Record`, `Upload`. Hover background `#edf5eb`. |
| Attachment rows | one row per attachment, under the tiles (the first with margin-top 6): image icon 18px `#2f7a4c` (a film icon for a recording or a video, a document icon for text), the file name bold 650 `#1a2f21` (ellipsis when long), and at the right a `Remove` text button, 650 `#24583c`, no underline; row 15px `#2c4a35`, gap 8, rows 8 apart. |
| Notice (only when there is something to say) | under the attachments, padding `13px 15px`, radius 12, 15px, line-height 1.45, `white-space: pre-wrap`. Rejection or error: background `#fbf2e4`, colour `#5e4116`. Working (`Codex is checking…`, `Select an area to capture…`, `Recording silently…` and so on) and other notices: background `#e8f2e6`, colour `#24583c`. Preview success: same green. While recording it also holds `Finish recording` and `Cancel` buttons (small, outlined, `#24583c`). |
| Footer | padding `18px 32px 28px`. |
| Verify | full width, height 56, radius 999, background `#24583c`, colour `#f5fbf4`, DM Sans 700 17px (the design names Figtree, which is not available offline; use DM Sans), label `Verify with Codex`. Disabled (opacity .55) while busy. Hover `#1c4931`. |

Gone: the step labels, both headings, the supporting text, `Distractions blocked`, the work hint, `Ask Codex to check`, Back, and the record hint paragraph.

**Behaviour**

- Verify sends one message with the answers (section 3). Before sending, validate locally as today (required fields non-empty, ≤ 8 KiB, no NUL) and that at least one attachment exists; a local problem shows in the notice and focuses the field (`Add evidence first.` for no attachment). The fields stay editable at all times except while `busy`.
- Drafts per activity are kept in the page as today and survive renders; they are cleared when a preview completes or the session is fresh.
- Tiles are disabled while busy or when `snapshot.attachments` has 5 entries (then the notice says nothing extra; the tiles' `title` says `Remove an attachment to add another.`).
- Each `Remove` posts `{action: "remove", id: <its id>}`.
- On narrow screens (window under 520 wide) the tiles become 2 columns and the side padding 20.

## 3. Contract shared with the other helper

The other helper rewrites `trigger/tests/integration.lua` against this, so do not change it.

**Messages from the page** (each exactly these keys; the view rejects anything else):

| Message | Meaning |
| --- | --- |
| `{action: "verify", answers: {activity, task?, step?, summary?}}` | One Codex review of the answers and every attachment together. |
| `{action: "capture", kind: "screenshot"|"photo"|"record"|"upload"}` | Add one attachment. |
| `{action: "remove", id: <integer>}` | Remove that attachment. |
| `{action: "finishRecording"}`, `{action: "cancelCapture"}` | As today. |
| `{action: "hide"}` | Live only, as today. |
| `{action: "closePreview"}` | Preview only, as today. |
| `{action: "resize", height: <number>}` | Handled by `view.lua` itself (section 4), never passed to `dispatch`. |

`review` and `back` no longer exist.

**Snapshot** (plain values only, never a path):

```lua
{ preview = bool, busy = nil | "screenshot" | "photo" | "record" | "upload" | "verify", finishing = bool,
  attachments = { { id = <integer>, name = <display name>, kind = <the capture kind> }, … },   -- in the order added
  feedback = <string> | nil, rejected = true | nil, verified = true | nil, shortcut = <label> | nil }
```

`rejected` is true when `feedback` is Codex saying no or an error (the page uses the amber style), and nil for working or neutral messages.

**Action members** (`action.lua`), in addition to today's (`name`, `activate`, `resume`, `isActive`, `isPreviewing`, `preview`, `show`, `stop`, `dispatch`, `setNotice`, `onDistractionBlocked`):

- `action.toggleWindow() -> "hidden" | "shown" | "closed" | "opened" | false`
  - a live session whose window is showing → `view.hide()`, `"hidden"`;
  - a live session whose window is hidden (Hide, or never shown) → `view.focus()`, `"shown"`;
  - a preview is open → end the preview, `"closed"`;
  - otherwise → `action.preview()`, `"opened"` (or `false` if it could not open);
  - while a capture that uses another window is in progress (`screenshot`, `photo`, `upload`) → do nothing, `false`.
- The view gains `view.isShowing() -> boolean`: a window exists, it is not tucked away by Hide, and it is not stepped aside for a capture. The action is constructed with a view that must have `bind`, `render`, `focus`, `hide`, `close`, `isShowing`.

## 4. Height follows the content (`view.lua` + page)

- The page measures the panel's full height (`panel.getBoundingClientRect().height`, rounded up) with a `ResizeObserver` on the panel, and posts `{action: "resize", height}` whenever it changes by 1px or more, and once right after `ready`.
- `view.lua` handles `resize` itself: `validMessage` accepts it with exactly `height`, a finite number between 200 and 4000. New window height = `math.min(math.ceil(height), screenFrame.h - 24)`; width unchanged. Keep the window's **top edge** where it is; if the new bottom would pass `screenFrame.y + screenFrame.h - 12`, move it up just enough (never above `screenFrame.y + 12`). Ignore changes under 2px. Apply with `window:frame(…)` only; no re-present, no focus.
- When the content is taller than the window can be, the panel is capped at the window's height (`max-height: 100vh`) and only the body scrolls (`overflow-y: auto` on the body, title bar and footer fixed).
- The first frame: width 624 (or screen width − 24), height 720, centred on the main screen's frame, as `panelFrame` does now; the first `resize` corrects it within a frame. `view.focus()` re-centres horizontally and keeps the current height (it no longer resets the height to a constant).
- Everything else in `view.lua` stays: `present` (floating, show, `hs.focus()`), the 0.8 s re-assert, `tucked`/`view.hide`, the `urlText` URL normalisation, the policy and navigation callbacks, captures stepping aside, and never using `hs.application.open`, `launchOrFocus` or `hswindow()`.

## 5. One Codex review (`action.lua` + `review.lua`)

**Session.** There are no stages. A session holds `attachments` (list of `{id, evidence, kind}`; ids count up from 1 per session and are never reused), `busy`, `feedback`, `rejected`, `verified`, `notice`, `release`.

- `capture`: refused while busy or with 5 attachments. Start `media.start(kind, …)` as today. A result is **appended** (never replaces). Before appending, check the review limits below; if adding it would break one, remove the new evidence (`media.remove`) and set feedback `That would be more than Codex can check at once. Remove an attachment first.` (`rejected = true`). Cancel keeps everything as it was.
- `remove`: refused while busy; removes the attachment with that id (`media.remove` its evidence), clears feedback.
- `verify`: refused while busy or with no attachments (feedback `Add evidence first.`). `review.normalize(answers)` as today (a reason → feedback, `rejected = true`). Then one `review.start(canonical, evidenceList, done)` with `busy = "verify"`.
  - result `verified = true`, live → `session.release()` exactly as today (a `false` return keeps the session with today's retry message); on `true` the session ends and every attachment is removed.
  - result `verified = true`, preview → feedback `Preview · ` .. Codex's feedback, `verified = true`; attachments are removed and the page clears its drafts.
  - result `verified = false` → feedback is Codex's feedback, `rejected = true`; attachments and answers stay for another try.
  - `done(nil, message)` → feedback is the message, `rejected = true`.
- `back` and the stage-1 review are removed. `resume` keeps its message `Please describe the activity again to resume verification.`
- Everything about tokens, stale callbacks, `cancelCapture`, `finishRecording`, `hide`, previews, `setNotice` (shown ahead of feedback), `show`, `onDistractionBlocked`, `stop` never releasing, and `release` called only after a successful live verification, stays as it is.

**Review limits** (checked in `action.lua` when adding, and again in `review.lua`): at most 5 attachments; at most 12 images in total across them; text evidence at most 64 KiB in total.

**`review.lua`**

- `review.start(answers, evidenceList, done)`: `evidenceList` is a non-empty array of evidence tables (each as `cleanEvidence` checks today: a name, and either text or 1–12 image paths, optional duration). Validate the list and the totals above; anything else → `nil, reason`. `nil` evidence is no longer accepted.
- One prompt, one Codex call. Replace the two-stage rubric with one: the reviewer judges the submission **and** the evidence together, and returns `verified = true` only when the submission meets its activity's rule **and** the evidence shows it was done. Keep every activity rule's substance (work: concrete task, observable step, ≥ 10 minutes of plausible effort or the whole task finished; the evidence must show that step done; meditation/art/Go: credible evidence of the activity itself; read/journal/learn: the summary's specificity and the evidence corroborating it), the untrusted-data instructions, "filenames and paths are withheld", and "video frames are chronological samples, not continuous footage". Feedback: at most two short sentences saying what is missing or what passed.
- The payload lists the attachments in order: `{ kind = <"text" | "image" | "video">, imageCount = n, imageRange = "3-8", durationSeconds = …, text = … }`, where `imageRange` tells which of the attached images (in `--image` order, 1-based) belong to it. Pass every image path with `--image`, in order.
- Timeout 150 s. Everything else (arguments, schema, result validation, cleanup, single completion) stays.

## 6. Tests

| File | Must prove |
| --- | --- |
| `tests/action.lua` | Rewrite for the new flow, keeping the style and the `hs = nil` guard: capture appends; 5 attachments refuse a 6th; the image and text limits refuse and remove the new evidence; ids are unique and never reused after a remove; remove by id; verify without attachments refuses; verify passes the answers and every attachment's evidence, in order, in one `review.start`; a rejection keeps attachments and shows `rejected`; a live success releases once and removes every attachment; `release` returning `false` keeps the session; a preview success saves nothing and releases nothing; `toggleWindow` in each of its five cases (with a fake view whose `isShowing` the test controls); stale callbacks; the snapshot has no paths and lists attachments as `{id, name, kind}`; `review`/`back` messages are refused. Keep every other existing check that still applies. |
| `tests/review.lua` | One call with several attachments: all image paths passed with `--image` in order; the payload's `imageRange`s; the limits; `nil` or empty evidence refused; one rubric (no "stage" in the prompt); the timeout. |
| `tests/view.lua` | `resize`: accepted with only `height`, rejected out of range or with extra keys, never dispatched; grows and shrinks the frame keeping the top edge; moves up at the screen's bottom; caps at the screen height; ignores <2px changes; does not present or focus. `isShowing` in each state. The new message set (`verify` with answers, `remove` with id) and that `review`/`back` are rejected. The existing presentation, Hide, URL-table and lifecycle checks still pass. |
| `tests/clover.swift` | Rewrite for the new page (off-screen WebKit, no network; run `swift action_require_progress_proof/tests/clover.swift` from the repository root): every activity's fields; Verify posts `{action: "verify", answers}` with only the applicable keys, and refuses locally without an attachment or with an empty required field; tiles post `capture`; each Remove posts its id; 5 attachments disable the tiles; Hide visible live only and never locked; preview shows Preview and the close button; the notice styles for `rejected`; recording shows Finish and Cancel; the page posts `resize` after `ready` and again when attachments are added and when a textarea grows; markup in names and feedback is shown as text; the brand is 19.5px; layout at 624 wide has nothing overflowing. Save screenshots when `CLOVER_SCREENSHOTS` is set: idle, filled with two attachments and a rejection, recording, preview. |
| `tests/live_window.sh/.lua` | Update for the new page: it must load `hs.pasteboard` before loading `main.lua` (Kevin's setup makes URLs arrive as tables; the URL fix must be exercised live). Check: on top; rendered (`document.querySelector('.brand')` or your brand element shows `Focus proof`); after injecting two fake attachments through `action.dispatch` is not possible, so instead render a snapshot with two attachments through the view directly and check the window's height grew by at least 40px and its top edge did not move; Hide and `toggleWindow` (hide → show → in preview close → open). Window-only snapshot to `/tmp/focus-proof-one-screen.png`; look at it yourself. This script refuses to run while a Hammerspoon is running; Kevin's is, so run it only if it is not, and otherwise report that you skipped it. |

Run `sh run_tests.sh action_require_progress_proof` while iterating. Do not run the trigger suites to judge your work: the other helper is changing them at the same time.

## 7. Acceptance

1. `sh run_tests.sh action_require_progress_proof` passes.
2. `swift action_require_progress_proof/tests/clover.swift` passes; you looked at its screenshots (with `CLOVER_SCREENSHOTS` pointing at a private folder in `/tmp`) and they match section 2.
3. `grep -n "stage\|Step 1\|Step 2\|back" action_require_progress_proof/clover.html action_require_progress_proof/action.lua action_require_progress_proof/review.lua` shows nothing about the old two steps (unrelated words such as `background` excepted).
4. `grep -n "hs.application.open\|launchOrFocus\|hswindow\|:activate(" action_require_progress_proof/view.lua` prints nothing.
5. You edited only the files you own, staged or committed nothing, and left nothing in `/tmp` except the snapshot the live check leaves.

## 8. Report back

Reply with: the files you changed; the outputs of the acceptance checks; the paths of the clover.swift screenshots you kept for the planner (copy two of them to `/tmp/focus-one-screen-idle.png` and `/tmp/focus-one-screen-filled.png`); the live-check log or why it was skipped; every deviation from this plan and why; anything about the shared contract (section 3) you think the other helper needs to know.

## 9. Change from Kevin after this plan was written: a normal window

> also don't require the focus proof window to stay on top of other windows. let it be a normal window.

- `present()` and the window's creation use `hs.drawing.windowLevels.normal`, never `floating`. Order stays: level, `show()`, `hs.focus()` (Hammerspoon is a background app; activating it after the window is visible is what brings the window forward). Update the comments that say floating.
- The window still comes **forward** when it opens, when `view.focus()` runs (⌃⌥⌘F, the menu, a blocked distraction) and when a capture hands back; after that other apps' windows may cover it. Keep the one-time 0.8 s re-assert after opening as it is (it only wins back focus a closing menu or the work page took in that moment); nothing may re-raise it repeatedly.
- `view.isShowing()` additionally requires Hammerspoon to be the frontmost app (`hammerspoonInFront()`). So ⌃⌥⌘F on a proof window buried behind other apps brings it forward (`"shown"`) instead of hiding it; a second press hides it. The contract in section 3 is otherwise unchanged.
- Captures still step the window aside as today (so it is not in a screenshot and does not sit over the photo window or file picker).
- Tests: `tests/view.lua` checks the normal level everywhere (and that `floating` is never used), and `isShowing()` false while another app is frontmost even with the window visible; `tests/live_window.*` checks the window's CG layer is 0 (normal) and that it is in front right after opening, instead of "on top".
- Acceptance adds: `grep -n "floating" action_require_progress_proof/view.lua` prints nothing.
