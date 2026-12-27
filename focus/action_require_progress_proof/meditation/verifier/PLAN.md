# The eye check · plan

Read `../../PLAN.md` (ground rules, section 0) and `../PLAN.md` (this feature: what Kevin asked, the contract in 3.1, the disk budget in 4) first.

**You own:** everything in `action_record_20_minute_meditation/verifier/`. Nothing else. You never launch Hammerspoon, never touch its settings, and need no Lua.

**Already done by an earlier helper that was stopped part-way (keep it unless you find it wrong, and say so if you change it):** `requirements.txt` (numpy 1.26.4, opencv-python-headless 4.11.0.86), `setup.sh`, `.venv` (installed, `READY` written), `MODELS.md`, and both model files in `models/` (YuNet 2023mar and Open Model Zoo `open-closed-eye-0001`, SHA-256s recorded). Nothing else exists yet: no `verify.py`, no tests, no fixtures, no `VALIDATION.md`. Check what is there, then carry on from it.

**Your job:** build `verify.py`, the local check that decides whether a recording shows 20 minutes of meditation with eyes closed at least 97% of the time, to the contract in `../PLAN.md` 3.1. Kevin's words: "have opencv verify that the human has their eyes closed for 97% of the 20 minutes without using any cloud ai."

This is the part of the feature that can fail in real life. A 97% bar leaves 36 seconds of slack in 20 minutes, so a detector that is wrong on a few percent of moments will reject honest meditations. Measure, report the numbers you actually get, and do not present a guess as a result.

## 1. Constraints

- **OpenCV does the vision.** Face finding and the open/closed decision run through `cv2` (its detectors and its `dnn` module running local model files). No MediaPipe, dlib, PyTorch, TensorFlow, Apple Vision or other vision library.
- **Nothing leaves the Mac.** `verify.py` and everything it imports make no network connection, ever. Only `setup.sh` may use the internet (to install packages).
- **Python:** `/usr/bin/python3` (3.9.6 on this Mac) in a private environment at `verifier/.venv`. Dependencies: `opencv-python-headless` and `numpy`, pinned to exact versions that have wheels for Python 3.9 on Apple Silicon, in `requirements.txt`. Nothing else, unless you can show it is needed; say so in your report.
- **Model files** live in `verifier/models/` and are part of the repository (small, see the budget). `MODELS.md` records, for each: where it came from (URL), its licence, its SHA-256, and what it is used for. Use models whose licences allow this use (OpenCV Zoo's YuNet face detector is the expected face finder).
- **Thresholds are constants** at the top of `verify.py`: `MIN_SECONDS = 20 * 60` and `MIN_CLOSED = 0.97`, with the comment `# Fixed on purpose. Not settings.` No argument, environment variable or file may change them.
- **Disk:** the budget in `../PLAN.md` section 4. Install with `pip --no-cache-dir`. Check `df -h /` before each download.

## 2. `setup.sh`

Creates `verifier/.venv` with `/usr/bin/python3 -m venv`, installs `requirements.txt` with `--no-cache-dir`, checks that `import cv2, numpy` works and that every model file in `MODELS.md` is present with the right SHA-256, then writes `verifier/.venv/READY` (containing the SHA-256 of `requirements.txt`) and prints `READY` as its last line. Run again with nothing to do, it finishes in under two seconds and prints `READY`. If `requirements.txt` changed since `READY` was written, it reinstalls. On any failure: exit non-zero, one plain line on stderr saying what went wrong, and no `READY` file.

`.venv/` is already ignored by `../.gitignore`.

## 3. How long did the recording really run, and when?

Read the container yourself (a small pure-Python reader of the QuickTime/MP4 boxes; no extra dependency, no `ffprobe` at run time). You need:

- from `moov/mvhd`: creation time (seconds since 1904-01-01 UTC), timescale, duration;
- from the video track: the number of frames (`stts`) and the playback duration;
- from `moov/meta` (`keys` + `ilst`): `com.apple.quicktime.creationdate`, an ISO 8601 time with offset.

**Normal video.** `real_seconds` = the playback duration. `recorded_start` = `com.apple.quicktime.creationdate` when present, otherwise the `mvhd` creation time.

**iPhone time-lapse.** The iPhone Camera stores a time-lapse as a 30 fps video that plays for 20 to 40 seconds however long it ran. It keeps taking frames at a fixed interval and doubles the interval each time the recording doubles in length:

| Real recording time | One frame every |
| --- | --- |
| under 10 min | 0.5 s |
| 10 to 20 min | 1 s |
| 20 to 40 min | 2 s |
| 40 to 80 min | 4 s, and so on |

The file does not state the interval. What is reported for these files (one public observation, **not yet confirmed on Kevin's own files**): `com.apple.quicktime.creationdate` is when recording started, and the `mvhd` creation time is when it ended, so their difference is the real recording time. Treat a file as a time-lapse when that difference is at least four times the playback duration and at least two minutes. Then cross-check: with `interval = (difference) / (number of frames)`, the interval must be within 25% of one of the table's values that is consistent with the difference (the row for that length, or a neighbouring row, since the switch-over is not exact). If it is not, report `inconsistent_time_lapse`. Then `real_seconds` = the difference, `seconds_per_sample` = `real_seconds / frames`, `recorded_start` = the creation date.

If the times needed are missing (a re-encoded or edited file), report `no_recording_time` with a sentence telling Kevin to use the original from Photos.

Because this has not been confirmed on a real file, make it easy to correct later: `--debug-dir` must write `metadata.json` with every raw value you read (both times, timescale, durations, frame count, the computed difference and interval, and which rule decided).

## 4. Judging the frames

- **Which moments.** A time-lapse: every frame. A normal video: one frame per second of real time.
- **Upright frames.** iPhone recordings are portrait with a rotation flag. Make sure the frames you judge are upright (check what your OpenCV build does with the flag; test it with a rotated file).
- **Each moment is one of:** `closed` (a face was found and its eyes are closed), `open` (a face was found and its eyes are not closed), `missing` (no face found). When several faces are found, use the largest. `open` and `missing` both count as not closed.
- **The set-up to design for** is in `../PLAN.md` section 1 and `samples/kevin-timelapse-frame-360x640.jpeg`: in the real 1080 × 1920 video the face is roughly 250 to 300 pixels wide and each eye roughly 40 to 60 pixels wide, seen from slightly below, head often tilted down, in warm indoor light. Eyes cast down look like closed eyes from that angle; the check is not expected to tell those apart, and your report should say so.
- **Smoothing.** Closed eyes stay closed for long stretches, so isolated single-sample "open" verdicts are far more likely detector noise than real. You may replace each verdict with the majority of itself and its neighbours over a short window, **at most 5 samples and at most 10 seconds of real time**. Decide from your measurements whether to use it and how wide; say which in `VALIDATION.md`; report in the JSON's `summary` nothing about it. Do not smooth across `missing`: a missing face is never turned into `closed`.
- **The verdict.** Slide a window of `ceil(1200 / seconds_per_sample)` consecutive samples over the recording; `closed_fraction` is the highest share of `closed` in any window, `window_start_seconds` is where that window starts, and `face_missing_fraction` is the share of `missing` in it. When the recording ran under 20 minutes, use all samples and add the `too_short` problem.
- **The other rules** (`../PLAN.md` 2 and 3.1): `wrong_day` when the local calendar day of `recorded_start` is before `--asked-day`; `already_used` when `recorded_start` is not after `--used-until`. Report every failed requirement, each with a plain sentence carrying the numbers, for example `The recording ran 14:02. It needs to run at least 20:00.`, `Recorded on Monday, December 14. It needs to be from Tuesday, December 15 or later.`, `This recording was already used.`
- **`summary`** is always filled when the file could be read: kind, real length, when it was recorded (say `today at 2:51 PM` when it is today), and the closed share.

## 5. Choosing and proving the detector

1. Find the face with YuNet through `cv2.FaceDetectorYN`. It also returns the eye positions.
2. For the open/closed decision, try the candidates you judge credible that run through `cv2` (a small pretrained open/closed-eye network run with `cv2.dnn`, for example the Open Model Zoo `open-closed-eye-0001` in ONNX form, is the expected front-runner; classical `cv2` approaches are allowed). Pick by measurement.
3. **Measure on faces the detector has not been tuned on**, at the size they have in Kevin's footage (scale the test faces so the face is about 270 pixels wide in a 1080 × 1920 frame, then run the whole pipeline, not just the eye network). Use public data whose licence allows it, within the disk budget; delete it when done, keeping only what section 7 lists. Record in `VALIDATION.md`:
   - how many closed-eye and open-eye faces were tested and where they came from;
   - **closed kept as closed** (share of closed-eye faces judged `closed`), **open caught** (share of open-eye faces judged not closed), **faces found** (share where a face was found at all);
   - the same three numbers at reduced quality: dimmer, slightly blurred, head tilted (rotate 15° and 25°), and at half the face size;
   - with your smoothing choice, a simulation: draw 20-minute all-closed sequences from your measured per-sample error rate and report how often they would pass the 97% bar; and the same for sequences that are open 5% and 10% of the time, reporting how often they would wrongly pass.
4. **Targets.** An honest all-closed 20-minute session should pass at least 99 times in 100 in that simulation, and a session with eyes open 10% of the time should fail at least 95 times in 100. If you cannot reach them, do not loosen the thresholds in `verify.py` or tune on the test set to make the numbers look right: report what you got and what limits it.
5. **Kevin's frame.** Scale `samples/kevin-timelapse-frame-360x640.jpeg` up to 1080 × 1920 and run it through the pipeline. Report whether the face was found, how wide it came out, and the verdict. It is one low-quality frame; it is a sanity check of the camera angle, not a test.

## 6. `--debug-dir`

When given, write there: `metadata.json` (section 3); `samples.csv` with one row per moment (`index, real_seconds, verdict, closed_score, face_x, face_y, face_w, face_h`); and at most 40 small JPEG crops of the face for moments judged `open` or `missing`, spread evenly through the recording, named by index. This is how the check gets tuned once Kevin runs a real recording through it.

## 7. Tests

`verifier/tests/run.sh` runs everything with the environment's Python and exits non-zero on any failure. It needs no network. Cover:

- the container reader, on small files you generate (if `ffmpeg` is on the PATH you may use it **in tests only** to make synthetic files with chosen creation times, frame counts and rotation; print `SKIP` with the reason for tests that need it when it is absent);
- time-lapse recognition and the interval cross-check: lengths of 6, 12, 19, 21, 30 and 45 minutes at the table's intervals are recognised with the right real time; a normal 30-second video is not a time-lapse; a file whose times disagree with its frame count gives `inconsistent_time_lapse`; a file without the times gives `no_recording_time`;
- the window: with verdicts injected directly (no video), a 25-minute sequence that is open for its first 4 minutes and closed after passes; exactly 97.0% passes and just under fails; `missing` counts against; a 19:59 sequence gives `too_short` and a fraction over the whole of it;
- the day and re-use rules, including a recording made the day after `--asked-day` (allowed) and the day before (not);
- the output contract: one JSON line on stdout, every field of `../PLAN.md` 3.1 present in every case, `verified` true exactly when `problems` is empty, several problems reported together, `PROGRESS` lines on stderr only with `--progress` and ending at `1.00`, the exit statuses, and an unreadable file handled as a `problems` entry;
- the whole pipeline on a few short synthetic videos assembled from fixture faces: all closed, all open, a known mix, an upright and a rotated portrait file, and one with no face;
- that `verify.py` cannot change its thresholds from outside, and that neither it nor anything it imports from this folder opens a network connection (assert on the source: no `socket`, `urllib`, `http`, `requests`).

Fixtures you keep in `verifier/tests/fixtures/`: at most 5 MB in total, only images whose licence allows redistribution, each listed with its source and licence in `fixtures/README.md`. Kevin's frame stays in `samples/` (ignored by git) and tests that use it must skip cleanly when it is absent.

## 8. Speed

Report measured times on this Mac: a 20-minute time-lapse (about 600 frames at 1080 × 1920) should take under a minute; a 20-minute normal 1080p video under five minutes. If a normal video is slower, say by how much and why.

## 9. Acceptance

1. `sh action_record_20_minute_meditation/verifier/setup.sh` prints `READY`, and prints it again in under two seconds when run a second time.
2. `sh action_record_20_minute_meditation/verifier/tests/run.sh` passes.
3. `du -sh action_record_20_minute_meditation/verifier/.venv action_record_20_minute_meditation/verifier/models action_record_20_minute_meditation/verifier/tests/fixtures` is within the budget, and no downloaded test data is left anywhere.
4. `VALIDATION.md` and `MODELS.md` exist and contain what sections 1 and 5 ask for.
5. You edited nothing outside `verifier/`, staged or committed nothing, and never launched Hammerspoon.

## 10. Report back

Reply with: the detector you chose and why, in a few sentences; the table of measured numbers from `VALIDATION.md`, including whether the two targets were met; what the check did with Kevin's frame; the measured speeds; the outputs of the acceptance checks; the exact `verify.py` command line and one real example of its JSON; every deviation from this plan or from the contract in `../PLAN.md` 3.1, and why; what remains unconfirmed until Kevin runs a real iPhone time-lapse through it.
