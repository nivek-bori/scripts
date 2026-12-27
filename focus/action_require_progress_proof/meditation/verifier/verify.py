# Decides, on this Mac and without any network, whether a video or an iPhone time-lapse shows at least
# 5 minutes of meditation with the eyes closed at least 97% of the time. Prints one line of JSON.
import argparse
import csv
import datetime
import json
import math
import os
import sys
import time

MIN_SECONDS = 5 * 60    # Fixed on purpose. Not settings.
MIN_CLOSED = 0.97       # Fixed on purpose. Not settings.

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import container  # noqa: E402
import window  # noqa: E402

MAX_CROPS = 40


class Arguments(argparse.ArgumentParser):
    def error(self, message):
        sys.stderr.write("verify.py: %s\n" % message)
        sys.exit(2)


def parse_args(argv):
    p = Arguments(prog="verify.py", add_help=True)
    p.add_argument("video")
    p.add_argument("--asked-day", required=True)
    p.add_argument("--used-until", type=float)
    p.add_argument("--progress", action="store_true")
    p.add_argument("--debug-dir")
    a = p.parse_args(argv)
    try:
        a.asked = datetime.date.fromisoformat(a.asked_day)
        if len(a.asked_day) != 10:
            raise ValueError
    except ValueError:
        p.error("--asked-day must be a date like 2026-12-15")
    if a.used_until is not None and not math.isfinite(a.used_until):
        p.error("--used-until must be a Unix time in seconds")
    return a


def load_judge():
    """The vision pipeline, or exit 3 with one line saying what is broken."""
    try:
        import cv2  # noqa: F401
        import numpy  # noqa: F401
        import eyes
        return eyes.Judge()
    except ImportError as e:
        fail_env("OpenCV or numpy is missing from the Python environment (%s); run verifier/setup.sh." % e)
    except EnvironmentError as e:
        fail_env("%s; run verifier/setup.sh." % str(e).capitalize())
    except Exception as e:  # cv2.error when a model file cannot be loaded
        fail_env("A model file could not be loaded (%s); run verifier/setup.sh." % str(e).strip().splitlines()[-1])


def fail_env(line):
    sys.stderr.write("verify.py: %s\n" % line)
    sys.exit(3)


# ---- wording -------------------------------------------------------------------------------------

def clock(seconds):
    s = int(math.floor(seconds + 1e-6))
    h, rest = divmod(s, 3600)
    return "%d:%02d:%02d" % (h, rest // 60, rest % 60) if h else "%d:%02d" % (rest // 60, rest % 60)


def percent(closed, n):
    tenths = (closed * 1000) // n if n else 0          # rounded down, so a fail never reads as 97.0%
    return "%d.%d%%" % (tenths // 10, tenths % 10)


def long_day(d):
    return "%s, %s %d" % (d.strftime("%A"), d.strftime("%B"), d.day)


def when(start, today):
    local = start.astimezone()
    t = local.strftime("%I:%M %p").lstrip("0")
    day = local.date()
    if day == today:
        return "today at %s" % t
    if day == today - datetime.timedelta(days=1):
        return "yesterday at %s" % t
    year = "" if day.year == today.year else ", %d" % day.year
    return "on %s%s at %s" % (long_day(day), year, t)


# ---- the verdict ---------------------------------------------------------------------------------

def blank():
    return {
        "verified": False, "kind": None, "recorded_start": None, "recorded_end_epoch": None,
        "real_seconds": None, "playback_seconds": None, "samples": 0, "seconds_per_sample": None,
        "closed_fraction": None, "window_start_seconds": None, "face_missing_fraction": None,
        "problems": [], "summary": "",
    }


def problem(out, code, message):
    out["problems"].append({"code": code, "message": message})


def finish(out):
    out["verified"] = not out["problems"]
    return out


def verdict(meta, verdicts, asked, used_until, today=None):
    """Builds the JSON object from the container's facts and the per-moment verdicts."""
    today = today or datetime.date.today()
    out = blank()
    out["kind"] = meta["kind"]
    out["playback_seconds"] = round(meta["playback_seconds"], 2)
    out["samples"] = len(verdicts)
    real = meta["real_seconds"]
    sps = meta["seconds_per_sample"] or (meta.get("interval_seconds") or 1.0)
    out["real_seconds"] = round(real, 2) if real is not None else None
    out["seconds_per_sample"] = round(sps, 3)
    start = meta["start"]
    if start is not None:
        out["recorded_start"] = start.isoformat()
        if real is not None:
            out["recorded_end_epoch"] = int(round(start.timestamp() + real))

    if real is None:
        # The real time is not known: judge every moment, no fixed-duration window.
        closed = sum(v == window.CLOSED for v in verdicts)
        missing = sum(v == window.MISSING for v in verdicts)
        e = {"closed": closed, "missing": missing, "size": len(verdicts), "start": 0, "window_start_seconds": 0.0,
             "passed": bool(verdicts) and closed * 1000 >= int(round(MIN_CLOSED * 1000)) * len(verdicts)}
    else:
        e = window.judge(verdicts, sps, real, MIN_SECONDS, MIN_CLOSED)
    n = e["size"]
    whole = real is None or real < MIN_SECONDS
    if n:
        out["closed_fraction"] = math.floor(e["closed"] * 10000 / n) / 10000.0
        out["face_missing_fraction"] = round(e["missing"] / float(n), 4)
        out["window_start_seconds"] = round(e["window_start_seconds"], 1)

    label = "Time-lapse" if meta["kind"] == "time-lapse" else "Video"
    span = "of it" if whole else "of the best 5 minutes"

    if meta["problem"] == "no_recording_time":
        problem(out, "no_recording_time", "The file does not say when it was recorded. Choose the original recording from Photos, not an edited or exported copy.")
    if meta["problem"] == "inconsistent_time_lapse":
        problem(out, "inconsistent_time_lapse",
                "This time-lapse's times do not add up: %s of recording in %d frames would be one frame every %.2f seconds, which an iPhone does not use. Choose the original recording from Photos."
                % (clock(meta["gap_seconds"]), meta["frames"], meta["interval_seconds"]))
    if real is not None and real < MIN_SECONDS:
        msg = "The recording ran %s. It needs to run at least %s." % (clock(real), clock(MIN_SECONDS))
        if meta["kind"] == "video" and not meta.get("creationdate") and real < 120:
            msg += " If it is a time-lapse, choose the original from Photos, not an edited or exported copy."
        problem(out, "too_short", msg)
    if not e["passed"]:
        if n == 0:
            problem(out, "eyes_open", "No moment of the recording could be judged. It needs the eyes closed for 97%.")
        else:
            msg = "Eyes were closed for %s %s. It needs 97%%." % (percent(e["closed"], n), "of the recording" if whole else "of the best 5 minutes")
            if e["missing"] * 200 >= n:
                msg += " No face was found in %s of it." % percent(e["missing"], n)
            problem(out, "eyes_open", msg)
    if start is not None:
        day = start.astimezone().date()
        if day < asked:
            problem(out, "wrong_day", "Recorded on %s. It needs to be from %s or later." % (long_day(day), long_day(asked)))
        if used_until is not None and not start.timestamp() > used_until:
            problem(out, "already_used", "This recording was already used.")

    length = clock(real) if real is not None else "unknown length (%s of playback)" % clock(meta["playback_seconds"])
    recorded = ("recorded %s" % when(start, today)) if start is not None else "recording time unknown"
    eyes_part = ("Eyes closed %s %s." % (percent(e["closed"], n), span)) if n else "No moment could be judged."
    out["summary"] = "%s of %s, %s. %s" % (label, length, recorded, eyes_part)
    return finish(out)


def unreadable(reason):
    out = blank()
    problem(out, "unreadable", "The file could not be read as a video (%s). Choose the original recording from Photos or a movie file." % reason)
    out["summary"] = "The file could not be read as a video."
    return finish(out)


# ---- running it ----------------------------------------------------------------------------------

class Progress:
    def __init__(self, on):
        self.on, self.last, self.shown = on, 0.0, -1.0

    def __call__(self, share, force=False):
        """Writes the share done at most twice a second, never going back, 1.00 only when forced."""
        if not self.on:
            return
        share = max(self.shown, min(share, 1.0 if force else 0.99))
        now = time.monotonic()
        if force or now - self.last >= 0.5:
            sys.stderr.write("PROGRESS %.2f\n" % share)
            sys.stderr.flush()
            self.last, self.shown = now, share


def judge_file(path, meta, judge, progress, debug):
    import cv2
    import frames
    import eyes as eyes_mod
    verdicts, rows, crops = [], [], []
    sps = meta["seconds_per_sample"] or meta.get("interval_seconds") or 1.0
    for index, at, frame in frames.moments(path, meta["kind"], meta["frames"], meta["rotation"], progress):
        r = judge.judge(frame)
        verdicts.append(r["verdict"])
        if debug:
            face = r["face"] or (None, None, None, None)
            real_at = index * sps if meta["kind"] == "time-lapse" else at
            score = eyes_mod.closed_score(r["opening"]) if r["opening"] is not None else ""
            rows.append([index, round(real_at, 2), r["verdict"], score] +
                        [round(x) if x is not None else "" for x in face] +
                        [round(r["opening"], 4) if r["opening"] is not None else ""])
            if r["verdict"] != eyes_mod.CLOSED:
                crops.append((index, small_view(cv2, frame, r["face"])))
    return verdicts, rows, crops


def small_view(cv2, frame, face):
    h, w = frame.shape[:2]
    if face is None:
        s = 240.0 / max(h, w)
        return cv2.resize(frame, (max(1, int(w * s)), max(1, int(h * s))), interpolation=cv2.INTER_AREA)
    x, y, fw, fh = face
    pad = 0.3 * max(fw, fh)
    x0, y0 = max(0, int(x - pad)), max(0, int(y - pad))
    x1, y1 = min(w, int(x + fw + pad)), min(h, int(y + fh + pad))
    crop = frame[y0:y1, x0:x1]
    if crop.size == 0:
        return small_view(cv2, frame, None)
    s = 160.0 / max(crop.shape[:2])
    return cv2.resize(crop, (max(1, int(crop.shape[1] * s)), max(1, int(crop.shape[0] * s))), interpolation=cv2.INTER_AREA)


def write_debug(folder, meta, rows, crops, out):
    import cv2
    os.makedirs(folder, exist_ok=True)
    m = dict(meta)
    m["start"] = meta["start"].isoformat() if meta.get("start") else None
    m["smoothing_samples"] = window.SMOOTH_SAMPLES
    m["verdict"] = {k: out[k] for k in ("verified", "kind", "real_seconds", "samples", "seconds_per_sample", "closed_fraction")}
    with open(os.path.join(folder, "metadata.json"), "w") as fh:
        json.dump(m, fh, indent=2, default=str)
    with open(os.path.join(folder, "samples.csv"), "w", newline="") as fh:
        w = csv.writer(fh)
        w.writerow(["index", "real_seconds", "verdict", "closed_score", "face_x", "face_y", "face_w", "face_h", "eye_opening"])
        w.writerows(rows)
    if crops:
        step = max(1.0, len(crops) / float(MAX_CROPS))
        picked = [crops[int(i * step)] for i in range(min(MAX_CROPS, len(crops)))]
        for index, img in picked:
            cv2.imwrite(os.path.join(folder, "%05d.jpg" % index), img, [cv2.IMWRITE_JPEG_QUALITY, 80])


def run(argv):
    a = parse_args(argv)
    progress = Progress(a.progress)
    progress(0.0, force=True)
    judge = load_judge()
    path = os.path.abspath(a.video)
    try:
        if not os.path.isfile(path):
            raise container.Unreadable("there is no such file")
        meta = container.describe(path)
    except container.Unreadable as e:
        out = unreadable(str(e))
        progress(1.0, force=True)
        return out
    verdicts, rows, crops = judge_file(path, meta, judge, progress, bool(a.debug_dir))
    if not verdicts:
        out = unreadable("no frame could be decoded")
    else:
        out = verdict(meta, verdicts, a.asked, a.used_until)
    if a.debug_dir:
        write_debug(a.debug_dir, meta, rows, crops, out)
    progress(1.0, force=True)
    return out


def main(argv=None):
    # Keep stdout for the one JSON line: anything a library prints there goes to stderr instead.
    real_stdout = os.dup(1)
    os.dup2(2, 1)
    try:
        out = run(sys.argv[1:] if argv is None else argv)
    finally:
        sys.stdout.flush()
        os.dup2(real_stdout, 1)
        os.close(real_stdout)
    sys.stdout.write(json.dumps(out, ensure_ascii=False) + "\n")
    sys.stdout.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main())
