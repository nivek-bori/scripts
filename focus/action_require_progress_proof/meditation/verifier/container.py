# Reads what the eye check needs from a QuickTime / MP4 file's own boxes (pure Python, no ffprobe),
# and decides from it whether the file is an iPhone time-lapse and how long it really ran.
import datetime
import math
import re
import struct

MAC_EPOCH = -2082844800          # 1904-01-01 UTC as a Unix time
TIMELAPSE_RATIO = 4.0            # creation-date gap at least this many times the playback length …
TIMELAPSE_MIN_GAP = 120.0        # … and at least two minutes
INTERVAL_TOLERANCE = 0.25        # the frame interval must be within 25% of one the iPhone uses
CONTAINERS = {b"moov", b"trak", b"mdia", b"minf", b"stbl", b"edts", b"udta"}


class Unreadable(Exception):
    pass


def boxes(data, start=0, end=None):
    """Yields (type, payload_start, payload_end) for the boxes in data[start:end]."""
    end = len(data) if end is None else end
    pos = start
    while pos + 8 <= end:
        size, kind = struct.unpack(">I4s", data[pos:pos + 8])
        head = 8
        if size == 1:
            if pos + 16 > end:
                return
            size = struct.unpack(">Q", data[pos + 8:pos + 16])[0]
            head = 16
        elif size == 0:
            size = end - pos
        if size < head or pos + size > end:
            return
        yield kind, pos + head, pos + size
        pos += size


def read_moov(path):
    """The bytes of the top-level moov box, found by walking the file's top-level boxes."""
    try:
        with open(path, "rb") as fh:
            fh.seek(0, 2)
            total = fh.tell()
            pos, seen = 0, set()
            while pos + 8 <= total:
                fh.seek(pos)
                head = fh.read(16)
                if len(head) < 8:
                    break
                size, kind = struct.unpack(">I4s", head[:8])
                hl = 8
                if size == 1 and len(head) == 16:
                    size, hl = struct.unpack(">Q", head[8:16])[0], 16
                elif size == 0:
                    size = total - pos
                if size < hl:
                    break
                seen.add(kind)
                if kind == b"moov":
                    if size > 256 * 1024 * 1024:
                        raise Unreadable("moov box is implausibly large")
                    fh.seek(pos + hl)
                    return fh.read(size - hl), seen
                pos += size
    except OSError as e:
        raise Unreadable(str(e))
    raise Unreadable("no moov box" if seen else "not a QuickTime or MP4 file")


def _full(data, s):
    """(version, payload start after version/flags)."""
    return data[s], s + 4


def parse_mvhd(data, s, e):
    v, p = _full(data, s)
    if v == 1:
        ctime, mtime, scale, dur = struct.unpack(">QQIQ", data[p:p + 28])
    else:
        ctime, mtime, scale, dur = struct.unpack(">IIII", data[p:p + 16])
    return {"creation_time_raw": ctime, "timescale": scale, "duration_raw": dur}


def parse_tkhd(data, s, e):
    v, p = _full(data, s)
    p += 32 if v == 1 else 20          # times, track id, reserved, duration
    p += 8 + 2 + 2 + 2 + 2             # reserved, layer, alternate group, volume, reserved
    m = struct.unpack(">9i", data[p:p + 36])
    w, h = struct.unpack(">II", data[p + 36:p + 44])
    return {"matrix": [m[0] / 65536.0, m[1] / 65536.0, m[3] / 65536.0, m[4] / 65536.0], "width": w / 65536.0, "height": h / 65536.0}


def parse_mdhd(data, s, e):
    v, p = _full(data, s)
    if v == 1:
        _, _, scale, dur = struct.unpack(">QQIQ", data[p:p + 28])
    else:
        _, _, scale, dur = struct.unpack(">IIII", data[p:p + 16])
    return scale, dur


def parse_stts(data, s, e):
    _, p = _full(data, s)
    n = struct.unpack(">I", data[p:p + 4])[0]
    p += 4
    frames = 0
    for i in range(n):
        if p + 8 > e:
            break
        count, _ = struct.unpack(">II", data[p:p + 8])
        frames += count
        p += 8
    return frames


def parse_trak(data, s, e):
    t = {"handler": None}
    for kind, a, b in boxes(data, s, e):
        if kind == b"tkhd":
            t.update(parse_tkhd(data, a, b))
        elif kind == b"mdia":
            for k2, a2, b2 in boxes(data, a, b):
                if k2 == b"mdhd":
                    t["timescale"], t["duration_raw"] = parse_mdhd(data, a2, b2)
                elif k2 == b"hdlr":
                    t["handler"] = data[a2 + 8:a2 + 12].decode("latin-1")
                elif k2 == b"minf":
                    for k3, a3, b3 in boxes(data, a2, b2):
                        if k3 == b"stbl":
                            for k4, a4, b4 in boxes(data, a3, b3):
                                if k4 == b"stts":
                                    t["frames"] = parse_stts(data, a4, b4)
    return t


def parse_meta(data, s, e):
    """QuickTime metadata: the keys box names the items, ilst holds them by 1-based index."""
    if data[s + 4:s + 8] != b"hdlr":     # an ISO-style meta box has version and flags first
        s += 4
    keys, items = [], {}
    for kind, a, b in boxes(data, s, e):
        if kind == b"keys":
            n = struct.unpack(">I", data[a + 4:a + 8])[0]
            p = a + 8
            for _ in range(n):
                size = struct.unpack(">I", data[p:p + 4])[0]
                if size < 8:
                    break
                keys.append(data[p + 8:p + size].decode("utf-8", "replace"))
                p += size
        elif kind == b"ilst":
            for k2, a2, b2 in boxes(data, a, b):
                index = struct.unpack(">I", k2)[0]
                for k3, a3, b3 in boxes(data, a2, b2):
                    if k3 == b"data":
                        type_code = struct.unpack(">I", data[a3:a3 + 4])[0] & 0xFFFFFF
                        if type_code == 1:
                            items[index] = data[a3 + 8:b3].decode("utf-8", "replace")
    return {keys[i - 1]: v for i, v in items.items() if 0 < i <= len(keys)}


def read(path):
    """Every raw value the check uses. Raises Unreadable."""
    moov, _ = read_moov(path)
    info = {"tracks": [], "meta": {}}
    try:
        for kind, a, b in boxes(moov):
            if kind == b"mvhd":
                info.update(parse_mvhd(moov, a, b))
            elif kind == b"trak":
                info["tracks"].append(parse_trak(moov, a, b))
            elif kind == b"meta":           # where the iPhone writes it
                info["meta"].update(parse_meta(moov, a, b))
            elif kind == b"udta":           # where ffmpeg writes it; moov/meta wins
                for k2, a2, b2 in boxes(moov, a, b):
                    if k2 == b"meta":
                        for key, value in parse_meta(moov, a2, b2).items():
                            info["meta"].setdefault(key, value)
    except (struct.error, IndexError, ValueError) as e:
        raise Unreadable("damaged metadata: %s" % e)
    videos = [t for t in info["tracks"] if t.get("handler") == "vide" and t.get("frames")]
    if not videos:
        raise Unreadable("no video track")
    v = max(videos, key=lambda t: t["frames"])
    info["video"] = v
    return info


_ISO = re.compile(r"^(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d):(\d\d)(?:\.\d+)?(Z|[+-]\d\d:?\d\d)?$")


def parse_apple_date(text):
    """'2026-12-15T14:51:07-0800' -> aware datetime, or None."""
    m = _ISO.match((text or "").strip())
    if not m:
        return None
    y, mo, d, h, mi, s, tz = m.groups()
    if tz is None:
        return datetime.datetime(int(y), int(mo), int(d), int(h), int(mi), int(s)).astimezone()
    if tz == "Z":
        offset = datetime.timedelta(0)
    else:
        sign = -1 if tz[0] == "-" else 1
        digits = tz[1:].replace(":", "")
        offset = sign * datetime.timedelta(hours=int(digits[:2]), minutes=int(digits[2:]))
    try:
        return datetime.datetime(int(y), int(mo), int(d), int(h), int(mi), int(s), tzinfo=datetime.timezone(offset))
    except ValueError:
        return None


def iphone_interval(gap):
    """The frame interval the iPhone uses for a time-lapse that ran `gap` seconds: 0.5 s under 10 min, doubling."""
    if gap < 600:
        return 0.5
    return 0.5 * 2 ** (int(math.floor(math.log2(gap / 600.0))) + 1)


def rotation(matrix):
    """Clockwise degrees (0, 90, 180, 270) the stored frames must be turned to be upright."""
    a, b, c, d = matrix
    if abs(a) < 0.5 and abs(d) < 0.5:
        return 90 if b > 0 else 270
    if a < 0 and d < 0:
        return 180
    return 0


def describe(path):
    """Decides kind, real time and start. Returns a dict of everything found (for metadata.json too)."""
    info = read(path)
    v = info["video"]
    scale = v.get("timescale") or info.get("timescale") or 0
    if scale and v.get("duration_raw"):
        playback = v["duration_raw"] / float(scale)
    elif info.get("timescale"):
        playback = info.get("duration_raw", 0) / float(info["timescale"])
    else:
        playback = 0.0
    frames = int(v["frames"])
    mvhd_epoch = None
    if info.get("creation_time_raw"):
        mvhd_epoch = info["creation_time_raw"] + MAC_EPOCH
        if mvhd_epoch < 946684800:          # before 2000: not a real time
            mvhd_epoch = None
    cd_text = info["meta"].get("com.apple.quicktime.creationdate")
    cd = parse_apple_date(cd_text) if cd_text else None
    gap = (mvhd_epoch - cd.timestamp()) if (cd and mvhd_epoch is not None) else None

    out = {
        "mvhd_creation_time_raw": info.get("creation_time_raw"),
        "mvhd_creation_epoch": mvhd_epoch,
        "mvhd_timescale": info.get("timescale"),
        "mvhd_duration_raw": info.get("duration_raw"),
        "video_timescale": v.get("timescale"),
        "video_duration_raw": v.get("duration_raw"),
        "playback_seconds": playback,
        "frames": frames,
        "creationdate": cd_text,
        "creationdate_epoch": cd.timestamp() if cd else None,
        "gap_seconds": gap,
        "interval_seconds": (gap / frames) if (gap is not None and frames) else None,
        "rotation": rotation(v.get("matrix", [1, 0, 0, 1])),
        "width": v.get("width"), "height": v.get("height"),
        "kind": "video", "real_seconds": None, "seconds_per_sample": None,
        "start": None, "problem": None, "rule": None,
    }
    if gap is not None and gap >= TIMELAPSE_RATIO * playback and gap >= TIMELAPSE_MIN_GAP:
        out["kind"] = "time-lapse"
        out["start"] = cd
        expected = iphone_interval(gap)
        allowed = [x for x in (expected / 2, expected, expected * 2) if x >= 0.5]
        interval = out["interval_seconds"]
        out["allowed_intervals"] = allowed
        if any(abs(interval - x) <= INTERVAL_TOLERANCE * x for x in allowed):
            out["real_seconds"] = gap
            out["seconds_per_sample"] = gap / frames
            out["rule"] = "time-lapse: creation-date gap %.1f s is %.1fx the playback; one frame every %.3f s" % (gap, gap / max(playback, 1e-9), interval)
        else:
            out["problem"] = "inconsistent_time_lapse"
            out["rule"] = "time-lapse by its gap, but one frame every %.3f s is not near %s s" % (interval, "/".join("%g" % x for x in allowed))
        return out
    start = cd
    if start is None and mvhd_epoch is not None:
        start = datetime.datetime.fromtimestamp(mvhd_epoch).astimezone()
    out["start"] = start
    out["real_seconds"] = playback
    out["seconds_per_sample"] = 1.0
    if start is None:
        out["problem"] = "no_recording_time"
        out["rule"] = "video: neither a creation date nor a movie creation time"
    else:
        out["rule"] = "video: %s" % ("creation date" if cd else "movie creation time (mvhd)")
    return out
