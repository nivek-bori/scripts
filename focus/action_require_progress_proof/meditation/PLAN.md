# Scheduled meditation check · shared reference

This is the shared reference for one feature. Every helper working on it reads `../PLAN.md` first (ground rules in section 0, the trigger/action model, the action contract in 4.4), then this file, then the plan for its own part:

| Phase | Part | Plan | Owns (may edit) |
| --- | --- | --- | --- |
| 1, in parallel | The eye check (Python + OpenCV) | `verifier/PLAN.md` | `action_record_20_minute_meditation/verifier/` |
| 1, in parallel | The picker, the panel and the action | `PLAN-action.md` | `action_record_20_minute_meditation/` except `verifier/` |
| 1, in parallel | The time trigger and the wiring | `../trigger/PLAN-time-trigger.md` | listed in that plan |
| 2 | Integration and live checks | written after phase 1 | |

Phase 1 helpers work at the same time in this one repository. **Stay inside what you own.** The contracts in section 3 are what lets the parts fit, so implement them exactly and do not extend them. If a contract cannot be met, do the closest thing and say so in your report.

**Ground rules that matter most here** (all of `../PLAN.md` section 0 applies): never launch Hammerspoon in phase 1; never touch `~/.hammerspoon` or Hammerspoon's real settings; never save `../config.lua` unless your plan says so, and then last; never stop a Hammerspoon you did not start (`pkill`/`killall` are off limits); do not stage or commit; no reset-to-default controls. Section 4 sets the disk budget.

## 1. What Kevin asked for

> add a time based trigger, at 2:45pm every weekday. this trigger should only call another action called record 20 minute meditation. this action has a ui similar to the proof required one, but only accepts a video or a timelapse uploaded from a fil or from photos. in this action once a file is provided and "verify" button has been clicked, have opencv verify that the human has their eyes closed for 97% of the 20 minutes without using any cloud ai. only then does this action tell the original trigger that it is happy.

His answers to follow-up questions:

| Question | Answer |
| --- | --- |
| What makes the time-lapses? | iPhone Camera's Time-Lapse mode. |
| Which recordings count? | Any recording made that same day. |
| If the Mac is asleep or Hammerspoon is not running at 2:45 pm? | Ask as soon as the Mac is next awake that day. |
| A sample recording? | He sent one still frame of a time-lapse, not the video: `verifier/samples/kevin-timelapse-frame-360x640.jpeg` (a thumbnail; the real video is 1080 × 1920). It shows the set-up: portrait, phone low and looking up at him, sitting cross-legged about a metre away, warm indoor light, face about a quarter of the frame's width, head tilted down. Not to be committed (`samples/` is ignored). |

## 2. How it works

- A new trigger, `time_trigger`, fires once on each weekday at 14:45, or as soon after that as the Mac is awake and Hammerspoon is running that day. It runs beside the distraction trigger (`grace_trigger` or `immediate_trigger`), which is unchanged.
- It activates one action, `record_20_minute_meditation`. As with every action, it is *active* until it calls `release()`, and while any action is active the trigger's lockdown keeps listed sites blocked.
- The action shows a panel in the style of the proof panel. It accepts one recording, chosen from Photos or from a file: a normal video, or an iPhone time-lapse.
- **Verify** runs a local check (OpenCV, on this Mac, no network, no cloud service). The recording passes when all of these hold:
  1. It ran for at least **20 minutes of real time**. For a normal video that is its length. For an iPhone time-lapse it is the real recording time, recovered from the file (section 3.1).
  2. The person's eyes are **closed in at least 97%** of the best continuous 20-minute stretch of it. A moment where no face can be found counts as not closed.
  3. It was **recorded on or after the day the action asked** (so a recording from earlier that same day counts, and so does one made later if he is late).
  4. It has **not been used before**: it started after the end of the last recording that was accepted.
- Only then does the action release.

## 3. Contracts

### 3.1 The eye check: `verifier/verify.py`

Run as `verifier/.venv/bin/python verifier/verify.py VIDEO --asked-day YYYY-MM-DD [--used-until EPOCH] [--progress] [--debug-dir DIR]`.

- `VIDEO`: absolute path to a local video file.
- `--asked-day`: the local calendar day the action asked on. Required.
- `--used-until`: Unix time (seconds) of the end of the last accepted recording. Optional.
- `--progress`: write lines `PROGRESS 0.00` … `PROGRESS 1.00` to **stderr** while it works (at least every 2 seconds of work, always ending with `PROGRESS 1.00`).
- `--debug-dir`: write diagnostics there (see the verifier plan). Never needed in normal use.

It prints **exactly one line of JSON on stdout** and nothing else there:

```json
{
  "verified": false,
  "kind": "time-lapse",
  "recorded_start": "2026-12-15T14:51:07-08:00",
  "recorded_end_epoch": 1797375081,
  "real_seconds": 1214.0,
  "playback_seconds": 20.23,
  "samples": 607,
  "seconds_per_sample": 2.0,
  "closed_fraction": 0.941,
  "window_start_seconds": 8.0,
  "face_missing_fraction": 0.012,
  "problems": [
    { "code": "eyes_open", "message": "Eyes were closed for 94.1% of the best 20 minutes. It needs 97%." }
  ],
  "summary": "Time-lapse of 20:14, recorded today at 2:51 PM. Eyes closed 94.1% of the best 20 minutes."
}
```

| Field | Meaning |
| --- | --- |
| `verified` | `true` exactly when `problems` is empty. |
| `kind` | `"time-lapse"` or `"video"`. |
| `recorded_start` | When recording began, from the file's own metadata, ISO 8601 with offset. `null` if unknown. |
| `recorded_end_epoch` | Unix time of the end of the recording (start + real time). `null` if unknown. |
| `real_seconds` | How long the recording ran in real time. `null` if it could not be established. |
| `playback_seconds` | The file's own duration. |
| `samples`, `seconds_per_sample` | How many moments were judged and the real time between them. |
| `closed_fraction` | Share of moments with eyes closed within the best continuous 20-minute stretch; over the whole recording when it ran less than 20 minutes. |
| `window_start_seconds` | Where that stretch begins, in real seconds from the start. |
| `face_missing_fraction` | Share of moments, in that stretch, where no face was found. They count as not closed. |
| `problems` | Every requirement that failed, not just the first. `code` is one of `unreadable`, `no_recording_time`, `inconsistent_time_lapse`, `too_short`, `eyes_open`, `wrong_day`, `already_used`. `message` is one plain sentence for Kevin, with the numbers. |
| `summary` | One or two plain sentences describing what was found, for the panel. |

All numeric fields are present even when the check fails early (`null` where unknown). The thresholds (20 minutes, 97%) are constants in `verify.py`, fixed on purpose: no argument, environment variable or file can change them.

Exit status: `0` whenever it reached a verdict (verified or not, including an unreadable file, which is a `problems` entry); `2` for wrong arguments; `3` when its own environment is broken (OpenCV or a model file missing), with one line on stderr saying what.

`verifier/setup.sh` prepares everything `verify.py` needs (a private Python environment in `verifier/.venv`), is safe to run again, prints `READY` as its last line on success, and exits non-zero with one plain line on stderr otherwise. It is the only step that needs the internet. After it has run once, `verifier/.venv/READY` exists.

### 3.2 The picker: `picker/.build/FocusMeditationPicker.app/Contents/MacOS/FocusMeditationPicker`

Built on demand by `picker/build.sh` from `picker/main.swift` (as `action_require_progress_proof/native/` is).

| Invocation | Behaviour | stdout | Exit status |
| --- | --- | --- | --- |
| `photos DESTDIR` | Shows the system Photos picker, videos only, one item. Puts the **original** file (no re-encoding) into `DESTDIR`. | the absolute path, one line | `0` picked · `2` cancelled · `5` not enough free disk space · `1` any other failure (one line on stderr) |
| `file` | Shows an open panel that accepts movie files only. The file is not copied. | the absolute path, one line | `0` picked · `2` cancelled · `1` failure |

### 3.3 The action: `action.lua`

Returns `function(host, deps) -> action` under the contract in `../PLAN.md` 4.4. `host` also carries `settings` (an object with `get`, `set`, `clear`; use it instead of `hs.settings`) and `showShortcut` (a label such as `⌃⌥⌘M`, or `nil`).

Beyond the contract's members it has:

| Member | Meaning |
| --- | --- |
| `action.name` | `"record_20_minute_meditation"` |
| `action.panelName` | `"Meditation check"` (the menu bar offers "Show Meditation check") |
| `action.menuTitle` | `"Meditation due"` (the menu-bar title while it is live) |
| `action.menuTooltip` | `"Today’s meditation is due. Click to show it."` (the menu-bar tooltip while it is live) |
| `action.isActive()` | A live session exists. |
| `action.show()` | Bring a live (possibly hidden) panel forward; `false` when there is none. |
| `action.preview()`, `action.isPreviewing()` | A trial of the panel that blocks nothing and releases nothing. |
| `action.dispatch(body)` | Messages from the panel (see `PLAN-action.md`). |

Settings keys it owns: `focus.meditation.askedDay.v1` (`"YYYY-MM-DD"`, set on activation, cleared on release) and `focus.meditation.usedUntil.v1` (a Unix time).

## 4. Disk budget

About 49 GB is free now. Limits for this feature, all inside `action_record_20_minute_meditation/`:

- the Python environment: at most 350 MB (install with `pip --no-cache-dir`);
- model files: at most 20 MB in total;
- downloaded test material: at most 1 GB at any moment, deleted before you finish, apart from what is listed as kept in your plan;
- nothing large left in `/tmp`; remove what you create there.

Check `df -h /` before any download and stop if less than 5 GB is free.

## 5. Notes for phase 2 (collected from phase 1 reports)

- `trigger/tests/live_smoke.lua` and `trigger/tests/live_shortcuts.lua` read the real `config.lua`, which now switches the time trigger on. In their throwaway Hammerspoon set `config.time_trigger = nil` before loading `main.lua`, so a weekday run after 2:45 PM does not start the real meditation panel.
- `config_check.lua` accepts `record_20_minute_meditation = true` under `actions`, which would let the distraction trigger start it too. Reject the time trigger's action under `actions` when the time trigger is on: `Focus config: <name> is started by time_trigger; leave it out of actions.`
- The panel's progress percentage moves in 25% steps (`PROGRESS_STEP = 0.25` in `action.lua`), which reads as stuck during a check that can take minutes. Make it re-render when the fraction moved by at least 0.01, and no more often than every 0.25 seconds.
- The proof panel and the meditation panel both float. If both actions are live at once, both windows are up together. Check what that looks like on screen and offset the second so the two don't sit exactly on top of each other.
- The eye check (phase 1) uses YuNet plus MediaPipe Face Mesh V2 landmarks through `cv2.dnn` (eye opening under 0.22 = closed), with 3-sample majority smoothing. Measured: honest sessions pass reliably in normal, dim, blurred and 15°-tilted views, but not at 25° tilt or half face size; real open eyes are caught only about 84% of the time (smiles, squints, downcast eyes). Kevin's own still frame, eyes open and looking down at his watch, was judged closed. Before relying on it, run one real iPhone time-lapse through `verify.py --debug-dir` to confirm the timing rule and his thresholds.
