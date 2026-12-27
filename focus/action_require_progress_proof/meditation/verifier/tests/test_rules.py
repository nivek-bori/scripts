# The day and re-use rules, wording, and several problems reported together.
import datetime
import unittest

import helpers  # noqa: F401
import container
import verify
import window
from test_window import meta

C, O = window.CLOSED, window.OPEN
ASKED = datetime.date(2026, 12, 15)


def at(text):
    return container.parse_apple_date(text)


class Rules(unittest.TestCase):
    def codes(self, out):
        return [p["code"] for p in out["problems"]]

    def test_same_day_passes(self):
        out = verify.verdict(meta(1300.0, at("2026-12-15T08:00:00-0800")), [C] * 1300, ASKED, None, today=ASKED)
        self.assertTrue(out["verified"], out)
        self.assertEqual(out["problems"], [])
        self.assertIn("today at 8:00 AM", out["summary"])

    def test_day_after_is_allowed_day_before_is_not(self):
        out = verify.verdict(meta(1300.0, at("2026-12-16T09:30:00-0800")), [C] * 1300, ASKED, None, today=datetime.date(2026, 12, 16))
        self.assertTrue(out["verified"])
        out = verify.verdict(meta(1300.0, at("2026-12-14T23:59:00-0800")), [C] * 1300, ASKED, None, today=ASKED)
        self.assertEqual(self.codes(out), ["wrong_day"])
        self.assertEqual(out["problems"][0]["message"], "Recorded on Monday, December 14. It needs to be from Tuesday, December 15 or later.")
        self.assertIn("yesterday at 11:59 PM", out["summary"])

    def test_reuse(self):
        start = at("2026-12-15T14:51:07-0800")
        out = verify.verdict(meta(1300.0, start), [C] * 1300, ASKED, start.timestamp(), today=ASKED)
        self.assertEqual(self.codes(out), ["already_used"])
        self.assertEqual(out["problems"][0]["message"], "This recording was already used.")
        out = verify.verdict(meta(1300.0, start), [C] * 1300, ASKED, start.timestamp() - 1, today=ASKED)
        self.assertTrue(out["verified"])

    def test_several_problems_together(self):
        start = at("2026-12-14T10:00:00-0800")
        out = verify.verdict(meta(842.0, start), [O] * 842, ASKED, start.timestamp() + 10, today=ASKED)
        self.assertEqual(self.codes(out), ["too_short", "eyes_open", "wrong_day", "already_used"])
        self.assertEqual(out["problems"][0]["message"], "The recording ran 14:02. It needs to run at least 20:00.")
        self.assertFalse(out["verified"])

    def test_eyes_message_and_summary(self):
        v = [O] * 35 + [C] * 565                         # 600 moments 2 s apart, the first 35 open
        m = meta(1200.0)
        m["kind"] = "time-lapse"
        m["seconds_per_sample"] = 2.0
        m["playback_seconds"] = 20.0
        out = verify.verdict(m, v, ASKED, None, today=ASKED)
        self.assertEqual(self.codes(out), ["eyes_open"])
        self.assertEqual(out["problems"][0]["message"], "Eyes were closed for 94.1% of the best 20 minutes. It needs 97%.")
        self.assertEqual(out["summary"], "Time-lapse of 20:00, recorded today at 2:51 PM. Eyes closed 94.1% of the best 20 minutes.")
        self.assertEqual(out["recorded_end_epoch"], int(at("2026-12-15T14:51:07-0800").timestamp()) + 1200)

    def test_no_time_still_judges_eyes(self):
        m = meta(1300.0)
        m["start"] = None
        m["problem"] = "no_recording_time"
        out = verify.verdict(m, [C] * 1300, ASKED, None, today=ASKED)
        self.assertEqual(self.codes(out), ["no_recording_time"])
        self.assertIsNone(out["recorded_start"])
        self.assertIsNone(out["recorded_end_epoch"])
        self.assertEqual(out["closed_fraction"], 1.0)

    def test_fraction_is_never_rounded_up_to_the_bar(self):
        out = verify.verdict(meta(1200.0), [O] * 37 + [C] * 1163, ASKED, None, today=ASKED)
        self.assertLess(out["closed_fraction"], 0.97)
        self.assertIn("96.9%", out["problems"][0]["message"])


if __name__ == "__main__":
    unittest.main()
