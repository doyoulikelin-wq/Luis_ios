import hashlib
import json
from pathlib import Path
import tempfile
import unittest

import numpy as np
from PIL import Image
from temporal import pulse, scan, SPEC

RULES = json.loads(SPEC.read_bytes())


class TemporalTests(unittest.TestCase):
    def test_one_frame_pulse_reports_middle_not_following_frame(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            target = root / "frames/01/sheet.png"
            target.parent.mkdir(parents=True)
            sheet = Image.new("RGBA", (5 * 32, 16), (40, 40, 40, 255))
            sheet.paste((180, 180, 180, 255), (32 * 2 + 16, 0, 32 * 3, 16))
            sheet.save(target)
            clip = {
                "id": "01",
                "name": "合成闪点",
                "length": 5,
                "pages": [
                    {
                        "file": "frames/01/sheet.png",
                        "x": 0,
                        "y": 0,
                        "w": 32,
                        "h": 16,
                        "sha256": hashlib.sha256(target.read_bytes()).hexdigest(),
                    }
                ],
            }
            c = {"pageSize": 5, "cols": 5, "width": 32, "height": 16}
            r = scan(clip, root, c, RULES)
            self.assertEqual(
                r["pulse_candidates"],
                [{"frame": 2, "peak_tile_xy": [16, 0], "pixels": 256}],
            )
            self.assertEqual(r["identical_runs_inclusive"], [])
            sheet.paste((1, 2, 3, 0), (0, 0, sheet.width, sheet.height))
            sheet.paste((60, 10, 58, 0), (32 * 2, 0, 32 * 3, 16))
            sheet.save(target)
            with self.assertRaisesRegex(ValueError, "digest mismatch"):
                scan(clip, root, c, RULES)
            clip["pages"][0]["sha256"] = hashlib.sha256(target.read_bytes()).hexdigest()
            r = scan(clip, root, c, RULES)
            self.assertEqual(r["pulse_candidates"], [])
            self.assertEqual(r["identical_runs_inclusive"], [[0, 4]])

    def test_motion_one_way_and_intentional_effect(self):
        a = np.full((2, 16, 16), 35, dtype=np.int16)
        self.assertIsNone(pulse(a, a + 35, a + 70, RULES))
        # A real intentional flash and an unwanted flash can have the same pixels.
        # Both must be candidates, never automatic visual failures.
        self.assertEqual(pulse(a, a + 80, a, RULES), (0, 0, 256))

    def test_alpha_change_on_white_only(self):
        a = np.zeros((2, 16, 16), dtype=np.int16)
        a[1] = 255
        b = a.copy()
        b[1, :4, :8] = 80
        self.assertEqual(pulse(a, b, a, RULES), (0, 0, 32))
        b[1, 0, 0] = 255
        self.assertIsNone(pulse(a, b, a, RULES))
