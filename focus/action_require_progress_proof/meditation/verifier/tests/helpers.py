# Shared helpers for the eye check's tests: paths, running verify.py, and making small test files.
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile

TESTS = os.path.dirname(os.path.abspath(__file__))
VERIFIER = os.path.dirname(TESTS)
FIXTURES = os.path.join(TESTS, "fixtures")
PYTHON = sys.executable
VERIFY = os.path.join(VERIFIER, "verify.py")
KEVIN_FRAME = os.path.join(VERIFIER, "samples", "kevin-timelapse-frame-360x640.jpeg")
sys.path.insert(0, VERIFIER)

FIELDS = ["verified", "kind", "recorded_start", "recorded_end_epoch", "real_seconds", "playback_seconds",
          "samples", "seconds_per_sample", "closed_fraction", "window_start_seconds", "face_missing_fraction",
          "problems", "summary"]


def ffmpeg():
    """ffmpeg for building test files only (verify.py never uses it), or None."""
    return shutil.which("ffmpeg") or (os.path.exists("/opt/homebrew/bin/ffmpeg") and "/opt/homebrew/bin/ffmpeg") or None


def need_ffmpeg(case):
    if not ffmpeg():
        print("SKIP %s: ffmpeg is not on the PATH" % case.id())
        case.skipTest("ffmpeg is not on the PATH")


def run_verify(*args, script=VERIFY):
    p = subprocess.run([PYTHON, script] + [str(a) for a in args], capture_output=True, text=True, timeout=600)
    return p.returncode, p.stdout, p.stderr


def parse_one_line(test, stdout):
    lines = stdout.splitlines()
    test.assertEqual(len(lines), 1, "stdout must hold exactly one line: %r" % stdout[:500])
    out = json.loads(lines[0])
    for f in FIELDS:
        test.assertIn(f, out)
    test.assertEqual(out["verified"], not out["problems"])
    return out


class Scratch:
    """A temporary folder removed afterwards."""

    def __enter__(self):
        self.path = tempfile.mkdtemp(prefix="focus-verifier-test-")
        return self.path

    def __exit__(self, *exc):
        shutil.rmtree(self.path, ignore_errors=True)


def blank_video(path, frames, creationdate=None, creation_time=None, size="16x16", rotation=None):
    """A tiny video of `frames` grey frames at 30 fps with the chosen times (ffmpeg's own syntax)."""
    cmd = [ffmpeg(), "-hide_banner", "-loglevel", "error", "-y"]
    cmd += ["-f", "lavfi", "-i", "color=c=gray:s=%s:r=30" % size, "-frames:v", str(frames),
            "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-movflags", "use_metadata_tags"]
    if creationdate:
        cmd += ["-metadata", "com.apple.quicktime.creationdate=" + creationdate]
    if creation_time:
        cmd += ["-metadata", "creation_time=" + creation_time]
    subprocess.run(cmd + [path], check=True)
    return turn(path, rotation, creationdate, creation_time)


def encode_frames(path, frames, fps=30, creationdate=None, creation_time=None, rotation=None):
    """Encodes a list of equally sized BGR frames with ffmpeg."""
    h, w = frames[0].shape[:2]
    cmd = [ffmpeg(), "-hide_banner", "-loglevel", "error", "-y"]
    cmd += ["-f", "rawvideo", "-pix_fmt", "bgr24", "-s", "%dx%d" % (w, h), "-r", str(fps), "-i", "-",
            "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-pix_fmt", "yuv420p", "-movflags", "use_metadata_tags"]
    if creationdate:
        cmd += ["-metadata", "com.apple.quicktime.creationdate=" + creationdate]
    if creation_time:
        cmd += ["-metadata", "creation_time=" + creation_time]
    p = subprocess.Popen(cmd + [path], stdin=subprocess.PIPE)
    for f in frames:
        p.stdin.write(f.tobytes())
    p.stdin.close()
    if p.wait() != 0:
        raise RuntimeError("ffmpeg failed")
    return turn(path, rotation, creationdate, creation_time)


def turn(path, rotation, creationdate, creation_time):
    """Adds a display rotation (ffmpeg's counter-clockwise degrees) by a stream copy, keeping the times."""
    if rotation is None:
        return path
    tmp = path + ".unturned.mov"
    os.rename(path, tmp)
    cmd = [ffmpeg(), "-hide_banner", "-loglevel", "error", "-y", "-display_rotation", str(rotation), "-i", tmp,
           "-c", "copy", "-movflags", "use_metadata_tags"]
    if creationdate:
        cmd += ["-metadata", "com.apple.quicktime.creationdate=" + creationdate]
    if creation_time:
        cmd += ["-metadata", "creation_time=" + creation_time]
    subprocess.run(cmd + [path], check=True)
    os.remove(tmp)
    return path


# ---- hand-built QuickTime boxes (the iPhone's layout, which ffmpeg does not write) --------------

def box(kind, payload):
    return struct.pack(">I4s", 8 + len(payload), kind) + payload


def full(kind, version, payload):
    return box(kind, struct.pack(">B3x", version) + payload)


def quicktime_bytes(mac_ctime, playback, frames, creationdate=None, version=0, matrix=(1, 0, 0, 1)):
    """A minimal .mov: ftyp, an empty mdat, and a moov with mvhd, one video trak and moov/meta."""
    scale = 600
    dur = int(round(playback * scale))
    if version == 1:
        mvhd = full(b"mvhd", 1, struct.pack(">QQIQ", mac_ctime, mac_ctime, scale, dur) + b"\0" * 80)
        mdhd = full(b"mdhd", 1, struct.pack(">QQIQ", mac_ctime, mac_ctime, scale, dur) + b"\0" * 4)
        tk_times = struct.pack(">QQII", mac_ctime, mac_ctime, 1, 0) + struct.pack(">Q", dur)
    else:
        mvhd = full(b"mvhd", 0, struct.pack(">IIII", mac_ctime, mac_ctime, scale, dur) + b"\0" * 80)
        mdhd = full(b"mdhd", 0, struct.pack(">IIII", mac_ctime, mac_ctime, scale, dur) + b"\0" * 4)
        tk_times = struct.pack(">IIIII", mac_ctime, mac_ctime, 1, 0, dur)
    a, b, c, d = matrix
    mat = struct.pack(">9i", int(a * 65536), int(b * 65536), 0, int(c * 65536), int(d * 65536), 0, 0, 0, 1 << 30)
    tkhd = full(b"tkhd", version, tk_times + b"\0" * 8 + b"\0" * 8 + mat + struct.pack(">II", 1920 << 16, 1080 << 16))
    hdlr = full(b"hdlr", 0, b"\0\0\0\0" + b"vide" + b"\0" * 12 + b"\0")
    stts = full(b"stts", 0, struct.pack(">III", 1, frames, 20))
    trak = box(b"trak", tkhd + box(b"mdia", mdhd + hdlr + box(b"minf", box(b"stbl", stts))))
    meta = b""
    if creationdate:
        keys = full(b"keys", 0, struct.pack(">I", 1) + box(b"mdta", b"com.apple.quicktime.creationdate"))
        data = box(b"data", struct.pack(">II", 1, 0) + creationdate.encode())
        ilst = box(b"ilst", struct.pack(">I4s", 8 + len(data), struct.pack(">I", 1)) + data)
        mhdlr = full(b"hdlr", 0, b"\0\0\0\0" + b"mdta" + b"\0" * 12 + b"\0")
        meta = box(b"meta", mhdlr + keys + ilst)
    return box(b"ftyp", b"qt  \0\0\0\0qt  ") + box(b"mdat", b"") + box(b"moov", mvhd + trak + meta)


def mac_time(iso_utc):
    import datetime
    t = datetime.datetime.strptime(iso_utc, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
    return int(t.timestamp()) + 2082844800
