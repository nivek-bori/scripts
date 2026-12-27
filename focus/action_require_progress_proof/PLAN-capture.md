# Camera photo and video, screen recording, a centred window · plan

Read `../PLAN.md` section 0 (ground rules) and `PLAN-one-screen.md` sections 2–5 (the panel, the page/action contract, the height logic, the one review) first. Two helpers work at the same time: **Helper A** (sections 2–6) and **Helper B** (section 7). Section 1 is the contract between them; implement it exactly.

Kevin's Hammerspoon is running this code now. Never stop, kill or reload it (`pkill`/`killall` Hammerspoon are forbidden), never touch `config.lua`, `~/.hammerspoon` or Hammerspoon's settings, never open the camera, never run `codex`, never send AppleScript to Dia, do not stage or commit, no reset controls. Copy the files you own to `/tmp/focus-capture-<A|B>-<random>/before/` before your first edit. Kevin's live Hammerspoon rebuilds a native helper by itself whenever its source is newer than its build, so **every save of a `.swift`/`.m` file must compile**, and `pick` and `sample` of the media helper must keep working at every save.

## 0. What Kevin asked for

> make photo able to do both photo and video. make record record the screen, which it might already do? if it already does that, then say recording screen instead of quietly recording. center the window more within my screen vertically.

Record filmed him with the camera, silently; it never recorded the screen. His answers:

- Record captures **the whole screen, leaving the Focus window out of the video**.
- While recording: **a small timer with Stop in the top right (like the grace countdown); the Focus window is hidden until you stop.**
- The Photo tile becomes **Camera**, which opens the camera with a **Photo / Video** switch (video has no sound, up to 15 minutes).

## 1. Contract between the helpers: the camera executable

`photo_camera/.build/FocusProofCamera.app/Contents/MacOS/FocusProofCamera` (built by `photo_camera/build_camera.sh` from `photo_camera/camera.m`):

| Invocation | Behaviour |
| --- | --- |
| `FocusProofCamera <photoPath>` | Exactly as today (photo only, no switch). Kept so the live Hammerspoon keeps working until it reloads. |
| `FocusProofCamera <photoPath> <videoPath>` | The window with the Photo / Video switch. On success writes **exactly one** of: a JPEG at `photoPath`, or a QuickTime movie (H.264, **no audio track**, at least 1 s, at most 15 min, at most 1 GiB) at `videoPath`; exits 0. Cancel, Escape or closing the window: writes neither (a partial movie is deleted), exits 0. Couldn't start: non-zero, as today. |
| `FocusProofCamera --write-test <videoPath>` | No window, no camera: writes 3 s of synthetic 640×360 frames at 15 fps through the **same writer class** the recording uses; exits 0. For tests. |
| `FocusProofCamera --layout-snapshot <pngPath> photo\|video\|recording` | No camera, no capture session started, nothing shown on screen: builds the window's content view in that state off screen and saves it as a PNG; exits 0. For checking the layout. |

Helper A calls the two-path form and owns everything on the Lua side of it.

## 2. Screen recording in the media helper (A: `native/main.swift`, `native/build.sh`)

- Replace the camera `record <directory>` mode with **`record-screen <directory> <displayID>`**, using ScreenCaptureKit:
  - `SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)`; the `SCDisplay` whose `displayID` matches (else `CGMainDisplayID()`'s; none → exit 4).
  - `SCContentFilter(display:, excludingApplications:, exceptingWindows: [])` excluding the `SCRunningApplication`s whose `processID` is `getppid()` (Hammerspoon, so its Focus window and the timer are never in the video) or `getpid()`.
  - `SCStreamConfiguration`: the display's size scaled so the longer side is at most 1920 (keep the aspect ratio, even numbers), `minimumFrameInterval` 1/10 s, `showsCursor = true`, `capturesAudio = false`.
  - Write with `SCRecordingOutput` (`outputURL` = `<directory>/recording.mov`, `.mov`, `.h264`), with its delegate. Raise the build target in `build.sh` to `macosx15.0` (Kevin runs 15.7; the SDK is 15.5). If `SCRecordingOutput` proves unreliable, an `SCStreamOutput` + `AVAssetWriter` writer is acceptable; say so in the report.
  - Control as the old recorder did: poll every 200 ms; parent gone → exit 2 (cancelled, file deleted); `<directory>/finish` appears → `stopCapture()`, wait for the recording output to finish (≤ 15 s, else exit 7), exit 0.
  - **Limits:** at 15 minutes, or when the file passes 1 GiB, stop and **keep** the file as if Stop was pressed, exit 0.
  - Errors: Screen Recording not allowed (`SCStreamError.userDeclined` or the shareable-content call failing for permission) → exit 3; the stream stopping on its own with an error → exit 5 (file deleted); anything else → exit 7.
- Remove the camera recorder code and `NSCameraUsageDescription` from the media helper's Info.plist. Keep `pick` and `sample` exactly as they are.

## 3. Lua capture (A: `media.lua`, `photo_camera/camera_capture.lua`)

- **record**: check `hs.screenRecordingState(true)` first as the screenshot does (same message). Run the helper with `{ "record-screen", directory, tostring(displayID) }`, where `displayID = (hs.screen.mainScreen() or hs.screen.primaryScreen()):id()`. Exit 0 with a readable `recording.mov` → `sample(path, "Screen recording.mov")` (whether or not `finish()` was called, so a limit stop keeps the video). Messages: 3 → `Allow Screen Recording for Hammerspoon in System Settings, then try again.`; 4 → `There is no screen to record. Try again.`; 5 → `The screen recording stopped unexpectedly. Try again.`; other → `Couldn’t record the screen. Try again or attach a file.`. Task timeout 15 min + 45 s as now. `finish()` and `stop()` keep their meaning.
- **photo** (the Camera tile; the kind stays `"photo"` everywhere in code and messages): `camera_capture.lua` passes two private paths, `<tmp>` for the photo and `<tmp>.mov` for the video, and calls `receive(path, message, kind)` with `kind` `"photo"` or `"video"` for whichever file exists and is non-empty (photo checked first). Both paths are removed by `capture.stop()`.
  - `media.lua`: `"photo"` → `stillOrText(path, "Photo.png")` as now. `"video"` → **in the callback itself** `os.rename` the movie to `<directory>/recording.mov` (camera_capture deletes its files right after the callback returns), then `withHelper(function() sample(<directory>/recording.mov, "Camera video.mov") end)`.
  - Every sampled video's `recording.mov` is deleted after sampling, as now.

## 4. The record timer (A: new `record_timer.lua`) and the view (A: `view.lua`)

**`record_timer.lua`** returns a constructor `function() -> timer` with `timer.show(onStop)`, `timer.hide()`, `timer.isShowing()`. One `hs.canvas`, the grace countdown's look (read `../trigger/grace_countdown.lua`): background `#0A0A0A`, 1 px border `#3D3D3D`, radius 8, at the **top right of the main screen's frame, 12 pt from its top and right edges**, level `hs.canvas.windowLevels.status`, behaviours `canJoinAllSpaces` + `fullScreenAuxiliary`, not click-activating. Contents, left to right, vertically centred, 8 pt padding: a red dot (8 pt, `#FF453A`), the elapsed time `m:ss` from when it was shown (HelveticaNeue-Light 22, `#D6D6D6`, tabular), and a **Stop** button (rounded rect radius 6, fill `#2A2A2A`, text `Stop` 13 pt `#E8E8E8`, about 52×24). Redraw the time every 0.25 s. A mouse-up on the button calls `onStop()` once (further clicks ignored until shown again). Total about 136×38. Not draggable. Every `hs` call guarded so a failure never breaks the view.

**`view.lua`**

- "Steps aside" becomes a function of the snapshot: `busy` is `screenshot`, `photo` or `upload`, **or `busy == "record"` and not `finishing`**. Use it wherever `captureUsesOtherWindow(latest.busy)` is used now (render, reassert, focus, isShowing, open).
- On entering a screen recording (step aside because of `record`): hide the window and `timer.show(function() dispatch({ action = "finishRecording" }) end)`. Leaving it (Stop pressed → `finishing`, or the capture ended or failed): `timer.hide()` and present the window again as captures do now (it then shows `Preparing the recording…`, or the error). `view.close()` and `discard()` hide the timer too. One timer per view.
- **Vertical centring.** Every `resize` keeps the window **vertically centred** on its screen's frame: `y = screen.y + (screen.h - h) // 2`, clamped to stay 12 pt inside the frame; `x`/`w` unchanged; still ignore changes under 2 px; still never present or focus. The first frame's height becomes **600** (the idle panel is about 602 tall). `view.focus()` centres on both axes with the current height. Update the comments that say the top edge stays.

## 5. The page and the action (A: `clover.html`, `action.lua`)

- Tiles: `Screenshot`, **`Camera`** (camera icon), **`Record screen`** (a new monitor icon: Lucide `monitor` outline with a small filled circle centred in the screen, 20 px, same stroke and colour as the others), `Upload`. Kinds in `data-capture` unchanged.
- Notices: `photo: "Waiting for the camera…"`, `record: "Recording screen…"`, finishing: `"Preparing the recording…"`. Remove the Finish recording / Cancel buttons and their markup from the page (the timer's Stop replaces them; the view and action still accept `finishRecording` and `cancelCapture`).
- Attachment icons: `record` → film; `photo` and `upload` → by extension (video extensions film, image extensions image, else document).
- `action.lua`: `toggleWindow()` during a screen recording that is not finishing calls the same code as the `finishRecording` message and returns `"shown"` (the window comes back when the recording is ready). Everything else unchanged.

## 6. Tests (A)

| File | Must prove |
| --- | --- |
| `tests/media.lua` | record runs `record-screen` with the directory and the main screen's id; refused without Screen Recording permission; exit 0 samples `recording.mov` as `Screen recording.mov` with or without `finish()`; each exit code's message; stop terminates and deletes; camera: two paths passed, `photo` result as before, `video` result moved before the callback returns and sampled as `Camera video.mov`, both temp paths gone after. Keep the other checks. |
| `tests/record_timer.lua` (new, fake `hs.canvas`) | top-right placement on a given frame; label `0:00` then `1:05` after 65 s of fake time; Stop calls back once; hide deletes the canvas and stops the redraw timer; no error when `hs.canvas` throws. Add it to the folder's runner if `run_tests.sh` doesn't pick it up by itself. |
| `tests/view.lua` | resize keeps the vertical centre (grow and shrink), clamps at the screen edges, still never presents/focuses; first frame 600 tall and centred; a `record` snapshot hides the window and shows the timer; its Stop dispatches exactly `{action="finishRecording"}`; `finishing` hides the timer and presents the window; close hides the timer; `isShowing()` false while recording. |
| `tests/action.lua` | `toggleWindow()` during a recording finishes it and returns `"shown"`; during `finishing` returns false. |
| `tests/clover.swift` | tile labels `Screenshot,Camera,Record screen,Upload`; the notices above; no Finish/Cancel buttons; a `photo` attachment named `Camera video.mov` shows the film icon. Screenshots as before when `CLOVER_SCREENSHOTS` is set. |
| `tests/media-native.sh` | builds; no `NSCameraUsageDescription`; `sample` checks as before; `record-screen` with bad arguments exits non-zero. It must not record the screen (a shell is not Hammerspoon and would prompt Kevin). |
| `tests/live_screen_record.sh` (new; **write it, do not run it**) | Beside Kevin's Hammerspoon, the pid-diff way: `pgrep -x Hammerspoon` before and after `open -g -n -a /Applications/Hammerspoon.app --args -MJConfigFile <tmp>/init.lua`, stopping only the new pid, only if its arguments contain that init path; never `pkill`. The throwaway's init stubs `hs.settings`, `hs.osascript.applescript`, `hs.urlevent.openURL`, `hs.eventtap.new`, `hs.hotkey.bind`, `hs.menubar.new`, `hs.reload`, and never loads `main.lua`. It: shows a 200×200 pure-magenta canvas mid-screen and the record timer; runs the built helper `record-screen <tmp> <mainScreen id>` with `hs.task`; after 3 s touches `finish`; expects exit 0 and a `recording.mov` the `sample` mode reports at 2–5 s; checks with `hs.image.imageFromPath(frame):colorAt(...)` that no sampled frame is magenta where the canvas was (Hammerspoon is excluded); saves `timer:imageFromCanvas()`-style snapshot of the timer to `/tmp/focus-record-timer.png`; deletes the movie and frames; logs PASS/FAIL lines and EXIT. The planner runs it. |

Run `sh run_tests.sh action_require_progress_proof` and `swift action_require_progress_proof/tests/clover.swift` while iterating, and `sh run_tests.sh trigger` once at the end (do not edit trigger files; report failures).

**A owns:** `native/main.swift`, `native/build.sh`, `media.lua`, `photo_camera/camera_capture.lua`, `record_timer.lua` (new), `view.lua`, `action.lua`, `clover.html`, and in `tests/`: `media.lua`, `media-native.sh`, `record_timer.lua` (new), `view.lua`, `action.lua`, `clover.swift`, `live_window.sh`, `live_window.lua` (update its resize check to the centre), `live_screen_record.sh` (new). Nothing else.

## 7. Camera with a Photo / Video switch (B: `photo_camera/camera.m`, `photo_camera/build_camera.sh`)

- Implement the contract in section 1. With one path, behave exactly as today.
- Window title `Camera`. Bottom row, left to right without overlap in the 544-wide window: an `NSSegmentedControl` `Photo | Video` (Photo selected), the status label, `Cancel` (Escape), and the shutter (Return).
  - Photo: shutter `Take Photo`, as today.
  - Video: shutter `Record`; while recording it reads `Stop`, the status reads `Recording 0:12` (updated every 0.5 s), the switch is disabled. Stop before 1 s → status `Record at least a second.`, keep recording. Stop → finish the movie, then quit. At 15 minutes or 1 GiB (check the file size every second): stop and keep the movie, then quit. Cancel or closing while recording: stop, delete the partial movie, quit.
  - Switching modes keeps the same capture session and preview.
- **Writer:** a small class wrapping `AVAssetWriter` (`.mov`, H.264, no audio, `expectsMediaDataInRealTime = YES`, size from the first pixel buffer), fed from the existing `AVCaptureVideoDataOutput` sample buffers on `cameraQueue`, session started at the first buffer's presentation time; dropped frames are fine. `--write-test` drives the same class with synthetic `CVPixelBuffer`s and synthetic times.
- `--layout-snapshot` builds the same views as the real window (factor the layout into one method), sets the state, and renders `contentView` with `bitmapImageRepForCachingDisplayInRect:` to PNG. No capture session, no camera permission request, nothing ordered on screen.
- `build_camera.sh`: link what the writer needs; `CFBundleVersion` 3; `NSCameraUsageDescription` → `Use your Mac’s camera to take a photo or record a video without sound that you can attach as proof.` Keep the bundle identifier and the ad-hoc signing with the camera entitlement unchanged.
- **Tests:** `tests/camera-native.sh` (new): builds; `codesign --verify --strict`; the Info.plist values; `--write-test` to a temp `.mov`, then `swift action_require_progress_proof/tests/camera_movie.swift <path>` (new) checks with `AVURLAsset`: one video track, no audio track, H.264, duration 2.5–3.5 s; `--layout-snapshot` for all three states into a private `/tmp` folder (copy them to `/tmp/focus-camera-photo.png`, `/tmp/focus-camera-video.png`, `/tmp/focus-camera-recording.png` and look at them yourself); invalid arguments exit non-zero. **Never** launch it without `--write-test` or `--layout-snapshot` (that opens the camera).

**B owns:** `photo_camera/camera.m`, `photo_camera/build_camera.sh`, `tests/camera-native.sh` (new), `tests/camera_movie.swift` (new). Nothing else.

## 8. Acceptance

- A: `sh run_tests.sh action_require_progress_proof` passes; `swift action_require_progress_proof/tests/clover.swift` passes and you looked at its screenshots; `sh action_require_progress_proof/tests/media-native.sh` passes (it needs ffmpeg; if missing say so); `sh run_tests.sh trigger` passes; `grep -n "Recording silently\|AVCaptureDevice" action_require_progress_proof/clover.html action_require_progress_proof/native/main.swift` prints nothing.
- B: `sh action_require_progress_proof/tests/camera-native.sh` passes; the three layout snapshots look right; the one-path form is unchanged in behaviour.
- Both: only your files changed; nothing staged or committed; nothing of yours left in `/tmp` except the snapshots named here.

## 9. Report back

The files you changed; the acceptance outputs; the snapshot paths; every deviation and why; for A, the exact command for the planner to run `tests/live_screen_record.sh`.
