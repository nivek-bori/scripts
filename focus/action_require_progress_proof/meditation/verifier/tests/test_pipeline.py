# The whole pipeline on short synthetic videos assembled from the fixture faces, and Kevin's own frame.
import glob
import os
import unittest

import helpers
import cv2
import numpy as np

W, H = 540, 960
START_LOCAL = "2026-12-15T14:51:07-0800"
END_UTC_20MIN = "2026-12-15T23:11:17Z"      # 20:10 after the start


def face(name):
    return cv2.imread(glob.glob(os.path.join(helpers.FIXTURES, name + "*"))[0])


def background(rng):
    bg = np.zeros((H, W, 3), np.uint8)
    bg[:] = (150, 170, 190)                                  # warm wall
    bg[700:] = (60, 50, 45)                                  # dark lap
    noise = rng.integers(-6, 7, size=bg.shape)
    return np.clip(bg.astype(int) + noise, 0, 255).astype(np.uint8)


def frame(img, rng):
    bg = background(rng)
    if img is None:
        return bg
    f = cv2.resize(img, (400, 400), interpolation=cv2.INTER_AREA)
    gain = rng.uniform(0.9, 1.1)
    f = np.clip(f.astype(np.float32) * gain, 0, 255).astype(np.uint8)
    x, y = 70 + int(rng.integers(-4, 5)), 220 + int(rng.integers(-4, 5))
    bg[y:y + 400, x:x + 400] = f
    return bg


class Pipeline(unittest.TestCase):
    def setUp(self):
        helpers.need_ffmpeg(self)
        self.rng = np.random.default_rng(3)

    def run_frames(self, d, faces, fps=30, creationdate=START_LOCAL, creation_time=None, rotate_stored=False):
        frames = [frame(f, self.rng) for f in faces]
        rotation = None
        if rotate_stored:                       # stored on its side with an iPhone-style "turn clockwise" flag
            frames = [cv2.rotate(f, cv2.ROTATE_90_COUNTERCLOCKWISE) for f in frames]
            rotation = -90
        p = helpers.encode_frames(os.path.join(d, "clip.mov"), frames, fps=fps, creationdate=creationdate,
                                  creation_time=creation_time, rotation=rotation)
        if rotate_stored:
            import container
            import frames as frames_mod
            m = container.describe(p)
            self.assertEqual(m["rotation"], 90)
            first = next(frames_mod.moments(p, m["kind"], m["frames"], m["rotation"]))[2]
            self.assertEqual(first.shape[:2], (H, W))       # turned upright
        code, out, err = helpers.run_verify(p, "--asked-day", "2026-12-15")
        self.assertEqual(code, 0, err)
        return helpers.parse_one_line(self, out)

    def test_all_closed_time_lapse_passes(self):
        with helpers.Scratch() as d:
            j = self.run_frames(d, [face("022548")] * 605, creation_time=END_UTC_20MIN)
        self.assertEqual(j["kind"], "time-lapse")
        self.assertAlmostEqual(j["real_seconds"], 1210.0)
        self.assertEqual(j["samples"], 605)
        self.assertTrue(j["verified"], j)
        self.assertGreaterEqual(j["closed_fraction"], 0.99)

    def test_all_open(self):
        with helpers.Scratch() as d:
            j = self.run_frames(d, [face("093327")] * 600)
        self.assertEqual(j["kind"], "video")
        self.assertEqual(j["samples"], 20)
        self.assertLessEqual(j["closed_fraction"], 0.05)
        self.assertEqual([p["code"] for p in j["problems"]], ["too_short", "eyes_open"])

    def test_known_mix(self):
        with helpers.Scratch() as d:
            j = self.run_frames(d, [face("104330")] * 300 + [face("048171")] * 600)      # 10 s open, 20 s closed
        self.assertEqual(j["samples"], 30)
        self.assertAlmostEqual(j["closed_fraction"], 20 / 30.0, delta=1.5 / 30)

    def test_upright_and_rotated_portrait(self):
        for rotated in (False, True):
            with helpers.Scratch() as d:
                j = self.run_frames(d, [face("054172")] * 240, fps=30, rotate_stored=rotated)
            self.assertEqual(j["samples"], 8)
            self.assertGreaterEqual(j["closed_fraction"], 0.875, "rotated=%s" % rotated)
            self.assertEqual(j["face_missing_fraction"], 0.0, "rotated=%s" % rotated)

    def test_no_face(self):
        with helpers.Scratch() as d:
            j = self.run_frames(d, [None] * 240)
        self.assertEqual(j["face_missing_fraction"], 1.0)
        self.assertEqual(j["closed_fraction"], 0.0)
        self.assertIn("No face was found in 100.0% of it.", j["problems"][-1]["message"])


class KevinFrame(unittest.TestCase):
    def test_kevins_frame_finds_a_face(self):
        if not os.path.exists(helpers.KEVIN_FRAME):
            print("SKIP %s: samples/ has no frame from Kevin" % self.id())
            self.skipTest("Kevin's frame is not here")
        import eyes
        img = cv2.resize(cv2.imread(helpers.KEVIN_FRAME), (1080, 1920), interpolation=cv2.INTER_CUBIC)
        r = eyes.Judge().judge(img)
        self.assertIsNotNone(r["face"])
        self.assertTrue(200 <= r["face"][2] <= 400, r["face"])
        print("Kevin's frame: %s, face %d px wide, eye opening %.3f" % (r["verdict"], r["face"][2], r["opening"]))


if __name__ == "__main__":
    unittest.main()
