# The thresholds cannot be changed from outside, and nothing in this folder reaches the network.
import glob
import os
import re
import unittest

import helpers
import verify


def sources():
    return {os.path.basename(p): open(p).read() for p in glob.glob(os.path.join(helpers.VERIFIER, "*.py"))}


class Safety(unittest.TestCase):
    def test_thresholds_are_fixed_constants(self):
        self.assertEqual(verify.MIN_SECONDS, 1200)
        self.assertEqual(verify.MIN_CLOSED, 0.97)
        src = sources()["verify.py"]
        self.assertRegex(src, r"(?m)^MIN_SECONDS = 20 \* 60 +# Fixed on purpose\. Not settings\.$")
        self.assertRegex(src, r"(?m)^MIN_CLOSED = 0\.97 +# Fixed on purpose\. Not settings\.$")
        for name, text in sources().items():
            self.assertNotRegex(text, r"os\.environ|getenv|configparser", name)
            self.assertNotRegex(text, r"MIN_(SECONDS|CLOSED)\s*=(?!.*Fixed on purpose)", name)
        options = sorted(re.findall(r'add_argument\("(--[a-z-]+)"', src))
        self.assertEqual(options, ["--asked-day", "--debug-dir", "--progress", "--used-until"])
        with self.assertRaises(SystemExit) as e:
            verify.parse_args(["x.mov", "--asked-day", "2026-12-15", "--min-closed", "0.5"])
        self.assertEqual(e.exception.code, 2)

    def test_no_network_code(self):
        banned = re.compile(r"^\s*(import|from)\s+(socket|urllib|http|requests|ftplib|smtplib|ssl|asyncio|xmlrpc)\b", re.M)
        for name, text in sources().items():
            self.assertIsNone(banned.search(text), name)
            self.assertNotRegex(text, r"https?://", name)
        self.assertEqual(sorted(sources()), ["container.py", "eyes.py", "frames.py", "verify.py", "window.py"])

    def test_only_opencv_does_the_vision(self):
        for name, text in sources().items():
            self.assertNotRegex(text, r"(?m)^\s*(import|from)\s+(mediapipe|dlib|torch|tensorflow|onnxruntime|Vision)\b", name)


if __name__ == "__main__":
    unittest.main()
