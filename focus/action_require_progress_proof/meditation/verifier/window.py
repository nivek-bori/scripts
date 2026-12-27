# Turns the per-moment verdicts into the share of closed eyes over the best continuous 20 minutes.
# Pure functions, no OpenCV, so the tests can feed verdicts straight in.
import math

CLOSED, OPEN, MISSING = "closed", "open", "missing"
SMOOTH_SAMPLES = 3          # majority of each moment and its two neighbours (chosen by measurement, VALIDATION.md)
SMOOTH_MAX_SECONDS = 10.0   # never smooth over more real time than this


def smooth(verdicts, seconds_per_sample, width=None):
    """Each found face takes the majority verdict of its neighbours, never reaching across a missing face."""
    width = SMOOTH_SAMPLES if width is None else width
    while width > 1 and width * seconds_per_sample > SMOOTH_MAX_SECONDS:
        width -= 2
    if width <= 1:
        return list(verdicts)
    half = width // 2
    out = list(verdicts)
    for i, v in enumerate(verdicts):
        if v == MISSING:
            continue
        closed = opened = 0
        for step in (-1, 1):
            for k in range(1, half + 1):
                j = i + step * k
                if j < 0 or j >= len(verdicts) or verdicts[j] == MISSING:
                    break
                closed += verdicts[j] == CLOSED
                opened += verdicts[j] == OPEN
        closed += v == CLOSED
        opened += v == OPEN
        if closed != opened:
            out[i] = CLOSED if closed > opened else OPEN
    return out


def window_size(seconds_per_sample, min_seconds):
    return int(math.ceil(min_seconds / float(seconds_per_sample) - 1e-9))


def best_window(verdicts, seconds_per_sample, min_seconds):
    """(closed, missing, size, start_index) of the window with the most closed moments.

    The window is min_seconds of real time. With fewer samples than that it covers all of them.
    """
    size = window_size(seconds_per_sample, min_seconds)
    n = len(verdicts)
    if n == 0:
        return 0, 0, 0, 0
    if n <= size:
        return sum(v == CLOSED for v in verdicts), sum(v == MISSING for v in verdicts), n, 0
    closed = [0]
    missing = [0]
    for v in verdicts:
        closed.append(closed[-1] + (v == CLOSED))
        missing.append(missing[-1] + (v == MISSING))
    best = max(range(n - size + 1), key=lambda s: (closed[s + size] - closed[s], -s))
    return closed[best + size] - closed[best], missing[best + size] - missing[best], size, best


def judge(verdicts, seconds_per_sample, real_seconds, min_seconds, min_closed):
    """The eyes part of the verdict, as a dict. Samples a full-length recording lacks count as missing."""
    verdicts = smooth(verdicts, seconds_per_sample)
    size = window_size(seconds_per_sample, min_seconds)
    if real_seconds is not None and real_seconds >= min_seconds and len(verdicts) < size:
        verdicts = verdicts + [MISSING] * (size - len(verdicts))
    closed, missing, n, start = best_window(verdicts, seconds_per_sample, min_seconds)
    passed = n > 0 and closed * 1000 >= int(round(min_closed * 1000)) * n
    return {
        "closed": closed, "missing": missing, "size": n, "start": start,
        "closed_fraction": (closed / float(n)) if n else 0.0,
        "missing_fraction": (missing / float(n)) if n else 0.0,
        "window_start_seconds": start * seconds_per_sample,
        "passed": passed,
        "verdicts": verdicts,
    }
