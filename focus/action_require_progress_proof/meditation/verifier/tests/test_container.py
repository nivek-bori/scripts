# The container reader and the time-lapse rule, on hand-built boxes and on small files ffmpeg makes.
import datetime
import os
import unittest

import helpers
import container


def iso_utc(epoch):
    return datetime.datetime.fromtimestamp(epoch, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


START = 1797375067  # 2026-12-15 14:51:07 -08:00
START_LOCAL = "2026-12-15T14:51:07-0800"


class HandBuilt(unittest.TestCase):
    def write(self, folder, data):
        p = os.path.join(folder, "clip.mov")
        with open(p, "wb") as fh:
            fh.write(data)
        return p

    def test_iphone_layout_time_lapse(self):
        with helpers.Scratch() as d:
            end = START + 1214
            for version in (0, 1):
                p = self.write(d, helpers.quicktime_bytes(end + 2082844800, 20.23, 607, START_LOCAL, version=version, matrix=(0, 1, -1, 0)))
                m = container.describe(p)
                self.assertEqual(m["kind"], "time-lapse")
                self.assertAlmostEqual(m["real_seconds"], 1214.0)
                self.assertAlmostEqual(m["seconds_per_sample"], 2.0, places=2)
                self.assertEqual(m["start"].isoformat(), "2026-12-15T14:51:07-08:00")
                self.assertEqual(m["rotation"], 90)
                self.assertEqual(m["frames"], 607)
                self.assertIsNone(m["problem"])

    def test_not_a_movie(self):
        with helpers.Scratch() as d:
            p = self.write(d, b"this is not a movie at all")
            with self.assertRaises(container.Unreadable):
                container.describe(p)
            p = self.write(d, helpers.box(b"ftyp", b"qt  \0\0\0\0") + helpers.box(b"mdat", b"x" * 50))
            with self.assertRaises(container.Unreadable):
                container.describe(p)

    def test_rotation_matrices(self):
        self.assertEqual(container.rotation([1, 0, 0, 1]), 0)
        self.assertEqual(container.rotation([0, 1, -1, 0]), 90)
        self.assertEqual(container.rotation([-1, 0, 0, -1]), 180)
        self.assertEqual(container.rotation([0, -1, 1, 0]), 270)

    def test_apple_dates(self):
        self.assertEqual(container.parse_apple_date("2026-12-15T14:51:07-0800").timestamp(), START)
        self.assertEqual(container.parse_apple_date("2026-12-15T14:51:07-08:00").timestamp(), START)
        self.assertEqual(container.parse_apple_date("2026-12-15T22:51:07Z").timestamp(), START)
        self.assertIsNone(container.parse_apple_date("yesterday"))

    def test_interval_table(self):
        for gap, want in ((300, 0.5), (599, 0.5), (600, 1), (1199, 1), (1200, 2), (2399, 2), (2400, 4), (4800, 8)):
            self.assertEqual(container.iphone_interval(gap), want, gap)


class Made(unittest.TestCase):
    def setUp(self):
        helpers.need_ffmpeg(self)

    def made(self, d, name, frames, gap=None, playback_only=False, **kw):
        p = os.path.join(d, name)
        cd = START_LOCAL if gap is not None or playback_only else None
        ct = iso_utc(START + gap) if gap is not None else None
        return helpers.blank_video(p, frames, creationdate=cd, creation_time=ct, **kw)

    def test_time_lapse_lengths(self):
        cases = [(6, 0.5), (12, 1), (19, 1), (21, 2), (30, 2), (45, 4)]
        with helpers.Scratch() as d:
            for minutes, interval in cases:
                gap = minutes * 60
                p = self.made(d, "tl%d.mov" % minutes, int(gap / interval), gap=gap)
                m = container.describe(p)
                self.assertEqual(m["kind"], "time-lapse", minutes)
                self.assertIsNone(m["problem"], (minutes, m["rule"]))
                self.assertAlmostEqual(m["real_seconds"], gap, delta=1, msg=minutes)
                self.assertAlmostEqual(m["seconds_per_sample"], interval, delta=0.01, msg=minutes)
                self.assertEqual(m["start"].timestamp(), START)
                os.remove(p)

    def test_normal_video_is_not_a_time_lapse(self):
        with helpers.Scratch() as d:
            p = self.made(d, "v.mov", 900, gap=30)
            m = container.describe(p)
            self.assertEqual(m["kind"], "video")
            self.assertAlmostEqual(m["real_seconds"], 30.0, delta=0.05)
            self.assertEqual(m["seconds_per_sample"], 1.0)
            self.assertEqual(m["start"].timestamp(), START)

    def test_times_disagree_with_frames(self):
        with helpers.Scratch() as d:
            p = self.made(d, "bad.mov", 100, gap=1200)       # one frame every 12 s: no iPhone does that
            m = container.describe(p)
            self.assertEqual(m["kind"], "time-lapse")
            self.assertEqual(m["problem"], "inconsistent_time_lapse")
            self.assertIsNone(m["real_seconds"])

    def test_no_times(self):
        with helpers.Scratch() as d:
            p = self.made(d, "none.mov", 60)
            m = container.describe(p)
            self.assertEqual(m["problem"], "no_recording_time")
            self.assertIsNone(m["start"])

    def test_only_movie_creation_time(self):
        with helpers.Scratch() as d:
            p = os.path.join(d, "mvhd.mov")
            helpers.blank_video(p, 60, creation_time=iso_utc(START))
            m = container.describe(p)
            self.assertEqual(m["kind"], "video")
            self.assertIsNone(m["problem"])
            self.assertEqual(m["start"].timestamp(), START)

    def test_rotation_flag(self):
        with helpers.Scratch() as d:
            p = self.made(d, "rot.mov", 30, gap=1, rotation=-90)
            self.assertEqual(container.describe(p)["rotation"], 90)
            p = self.made(d, "rot2.mov", 30, gap=1, rotation=90)
            self.assertEqual(container.describe(p)["rotation"], 270)


if __name__ == "__main__":
    unittest.main()
