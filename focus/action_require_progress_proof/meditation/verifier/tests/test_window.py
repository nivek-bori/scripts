# The 20-minute window and the 97% bar, with verdicts injected directly (no video).
import unittest

import helpers  # noqa: F401  (puts the verifier on the path)
import window
import verify

C, O, M = window.CLOSED, window.OPEN, window.MISSING


def judge(verdicts, sps, real):
    return window.judge(verdicts, sps, real, verify.MIN_SECONDS, verify.MIN_CLOSED)


class Window(unittest.TestCase):
    def test_open_start_then_closed_passes(self):
        v = [O] * 240 + [C] * 1260                      # 25 minutes at 1 s: open for the first 4
        e = judge(v, 1.0, 1500.0)
        self.assertTrue(e["passed"])
        self.assertEqual(e["closed_fraction"], 1.0)
        self.assertEqual(e["window_start_seconds"], 240.0)
        self.assertEqual(e["size"], 1200)

    def test_exactly_97_passes_and_just_under_fails(self):
        self.assertTrue(judge([O] * 36 + [C] * 1164, 1.0, 1200.0)["passed"])     # 97.0%
        self.assertFalse(judge([O] * 37 + [C] * 1163, 1.0, 1200.0)["passed"])    # 96.9%
        self.assertTrue(judge([O] * 18 + [C] * 582, 2.0, 1200.0)["passed"])      # 97.0% of a time-lapse
        self.assertFalse(judge([O] * 19 + [C] * 581, 2.0, 1200.0)["passed"])

    def test_missing_counts_against(self):
        e = judge([M] * 37 + [C] * 1163, 1.0, 1200.0)
        self.assertFalse(e["passed"])
        self.assertAlmostEqual(e["missing_fraction"], 37 / 1200.0)

    def test_too_short_uses_everything(self):
        v = [C] * 1170 + [O] * 29                        # 19:59 at 1 s, 97.6% closed
        e = judge(v, 1.0, 1199.0)
        self.assertEqual(e["size"], 1199)
        self.assertAlmostEqual(e["closed_fraction"], 1170 / 1199.0)
        out = verify.verdict(meta(1199.0), v, ASKED, None, today=ASKED)
        self.assertEqual([p["code"] for p in out["problems"]], ["too_short"])
        self.assertIn("19:59", out["problems"][0]["message"])
        self.assertIn("20:00", out["problems"][0]["message"])
        self.assertEqual(out["closed_fraction"], 0.9758)

    def test_full_length_with_lost_frames_counts_them_missing(self):
        e = judge([C] * 1160, 1.0, 1200.0)                 # 40 moments could not be decoded
        self.assertEqual(e["size"], 1200)
        self.assertFalse(e["passed"])

    def test_window_size(self):
        self.assertEqual(window.window_size(2.0, 1200), 600)
        self.assertEqual(window.window_size(2.0233, 1200), 594)
        self.assertEqual(window.window_size(0.5, 1200), 2400)

    def test_smoothing_only_removes_single_moments(self):
        v = [C] * 300 + [O] + [C] * 300 + [O, O] + [C] * 597          # one lone open moment, one pair
        e = judge(v, 2.0, 2400.0)
        self.assertEqual(e["verdicts"].count(O), 2)

    def test_smoothing_never_crosses_missing(self):
        self.assertEqual(window.smooth([C, O, C], 1.0, width=3), [C, C, C])
        self.assertEqual(window.smooth([C, M, O, M, C], 1.0, width=3), [C, M, O, M, C])
        self.assertEqual(window.smooth([M, M, M], 1.0, width=5), [M, M, M])
        self.assertEqual(window.smooth([C, O, C], 4.0, width=3), [C, O, C])      # 12 s is over the 10 s limit


import datetime  # noqa: E402

ASKED = datetime.date(2026, 12, 15)


def meta(real, start=None, kind="video"):
    import container
    start = start or container.parse_apple_date("2026-12-15T14:51:07-0800")
    return {"kind": kind, "playback_seconds": real if kind == "video" else 20.0, "real_seconds": real,
            "seconds_per_sample": 1.0, "start": start, "problem": None, "frames": int(real), "creationdate": "x",
            "gap_seconds": None, "interval_seconds": None}


if __name__ == "__main__":
    unittest.main()
