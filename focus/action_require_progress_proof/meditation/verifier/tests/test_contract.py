# The output contract: one JSON line, every field, exit statuses, PROGRESS lines and --debug-dir.
import json
import os
import shutil
import unittest

import helpers

START_LOCAL = "2026-12-15T14:51:07-0800"


class Contract(unittest.TestCase):
    def test_unreadable_file_is_a_problem_not_a_crash(self):
        with helpers.Scratch() as d:
            p = os.path.join(d, "notes.mov")
            with open(p, "w") as fh:
                fh.write("not a movie")
            for target in (p, os.path.join(d, "missing.mov")):
                code, out, err = helpers.run_verify(target, "--asked-day", "2026-12-15")
                self.assertEqual(code, 0, err)
                j = helpers.parse_one_line(self, out)
                self.assertEqual([x["code"] for x in j["problems"]], ["unreadable"])
                self.assertFalse(j["verified"])
                self.assertTrue(j["summary"])

    def test_wrong_arguments_exit_2(self):
        for args in ([], ["/tmp/x.mov"], ["/tmp/x.mov", "--asked-day", "2026-13-01"], ["/tmp/x.mov", "--asked-day", "15-12-2026"],
                     ["/tmp/x.mov", "--asked-day", "2026-12-15", "--used-until", "soon"],
                     ["/tmp/x.mov", "--asked-day", "2026-12-15", "--min-closed", "0.5"]):
            code, out, err = helpers.run_verify(*args)
            self.assertEqual(code, 2, args)
            self.assertEqual(out, "", args)

    def test_broken_environment_exits_3(self):
        with helpers.Scratch() as d:
            for name in ("verify.py", "container.py", "window.py", "eyes.py", "frames.py"):
                shutil.copy(os.path.join(helpers.VERIFIER, name), d)
            os.makedirs(os.path.join(d, "models"))                      # no model files
            code, out, err = helpers.run_verify("/tmp/x.mov", "--asked-day", "2026-12-15", script=os.path.join(d, "verify.py"))
            self.assertEqual(code, 3)
            self.assertEqual(out, "")
            self.assertEqual(len(err.strip().splitlines()), 1, err)
            self.assertIn("odel file", err)

    def test_progress_and_debug(self):
        helpers.need_ffmpeg(self)
        with helpers.Scratch() as d:
            p = helpers.blank_video(os.path.join(d, "v.mov"), 150, creationdate=START_LOCAL, size="320x240")
            code, out, err = helpers.run_verify(p, "--asked-day", "2026-12-15")
            self.assertEqual(code, 0)
            self.assertNotIn("PROGRESS", err)
            j = helpers.parse_one_line(self, out)
            self.assertEqual(j["kind"], "video")
            self.assertEqual(j["samples"], 5)
            self.assertEqual([x["code"] for x in j["problems"]], ["too_short", "eyes_open"])

            dbg = os.path.join(d, "debug")
            code, out, err = helpers.run_verify(p, "--asked-day", "2026-12-15", "--progress", "--debug-dir", dbg)
            self.assertEqual(code, 0)
            helpers.parse_one_line(self, out)
            self.assertNotIn("PROGRESS", out)
            prog = [l for l in err.splitlines() if l.startswith("PROGRESS ")]
            values = [float(l.split()[1]) for l in prog]
            self.assertGreaterEqual(len(values), 2)
            self.assertEqual(values[0], 0.0)
            self.assertEqual(prog[-1], "PROGRESS 1.00")
            self.assertEqual(values, sorted(values))
            meta = json.load(open(os.path.join(dbg, "metadata.json")))
            for k in ("mvhd_creation_time_raw", "creationdate", "mvhd_timescale", "playback_seconds", "frames", "gap_seconds", "interval_seconds", "rule"):
                self.assertIn(k, meta)
            rows = open(os.path.join(dbg, "samples.csv")).read().splitlines()
            self.assertTrue(rows[0].startswith("index,real_seconds,verdict,closed_score,face_x,face_y,face_w,face_h"))
            self.assertEqual(len(rows), 6)
            crops = [f for f in os.listdir(dbg) if f.endswith(".jpg")]
            self.assertTrue(0 < len(crops) <= 40)

    def test_every_field_when_no_times(self):
        helpers.need_ffmpeg(self)
        with helpers.Scratch() as d:
            p = helpers.blank_video(os.path.join(d, "v.mov"), 60)
            code, out, err = helpers.run_verify(p, "--asked-day", "2026-12-15", "--used-until", "1797375000")
            self.assertEqual(code, 0)
            j = helpers.parse_one_line(self, out)
            self.assertIn("no_recording_time", [x["code"] for x in j["problems"]])
            self.assertIsNone(j["recorded_start"])
            self.assertIsNone(j["recorded_end_epoch"])


if __name__ == "__main__":
    unittest.main()
