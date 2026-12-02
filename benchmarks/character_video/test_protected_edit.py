from pathlib import Path
import tempfile
import unittest

import numpy as np
from PIL import Image

from protected_edit import scan


class ProtectedEditTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.dirs = [root / name for name in ("before", "after", "masks")]
        for directory in self.dirs:
            directory.mkdir()
        self.before = np.full((4, 5, 4), 255, dtype=np.uint8)
        self.mask = np.zeros((4, 5), dtype=np.uint8)
        self.mask[0:2, :] = 255

    def write(self, index, after, mask):
        for directory, array in zip(self.dirs, (self.before, after, mask)):
            Image.fromarray(array).save(directory / f"{index}.png")

    def test_sleeve_outside_per_frame_mask_passes(self):
        after = self.before.copy()
        after[2:, :, 0] = 80
        self.write(10, after, self.mask)
        after = self.before.copy()
        after[0:2, :, 1] = 20
        self.write(11, after, 255 - self.mask)
        result = scan(*self.dirs, 10, 11)
        self.assertEqual((result["status"], result["frames_checked"]), ("pass", 2))

    def test_visible_one_level_and_alpha_changes_report_exact_runs(self):
        self.before[0, 0] = [0, 10, 20, 0]
        self.before[1, 2, 3] = 0
        self.before[0, 4, 3] = 1
        after = self.before.copy()
        after[0, 0, :3] = 230  # Hidden RGB is not visible at either endpoint.
        after[0, 1:3, 2] -= 1
        after[0, 4, 0] -= 1  # Even at alpha 1, a visible channel changed.
        after[1, 1, 3] = 0  # Opaque to transparent.
        after[1, 2, 3] = 1  # Transparent to faintly visible.
        self.write(0, after, self.mask)
        result = scan(*self.dirs, 0, 0)
        self.assertEqual(result["status"], "fail")
        self.assertEqual(result["changed_protected_samples"], 5)
        self.assertEqual(
            result["violations"],
            [
                {
                    "frame": 0,
                    "changed_pixels": 5,
                    "runs_y_xfirst_xlast": [[0, 1, 2], [0, 4, 4], [1, 1, 2]],
                }
            ],
        )

    def test_input_errors_do_not_turn_into_pass(self):
        empty = np.zeros_like(self.mask)
        for mask, message in [
            (empty, "empty"),
            (self.mask[:, :3], "sizes"),
            (np.full_like(empty, 80), "black and white"),
        ]:
            with self.subTest(message=message):
                self.write(0, self.before, mask)
                with self.assertRaisesRegex(ValueError, message):
                    scan(*self.dirs, 0, 0)
        self.write(0, self.before, self.mask)
        with self.assertRaisesRegex(ValueError, "Frame 1"):
            scan(*self.dirs, 0, 1)
        for directory, array in zip(self.dirs, (self.before, self.before, self.mask)):
            Image.fromarray(array[:, :3]).save(directory / "1.png")
        with self.assertRaisesRegex(ValueError, "Canvas size"):
            scan(*self.dirs, 0, 1)
        with self.assertRaisesRegex(ValueError, "inclusive"):
            scan(*self.dirs, 1, 0)
        Image.new("RGB", (5, 4)).save(self.dirs[1] / "0.png", format="JPEG")
        with self.assertRaisesRegex(ValueError, "Expected a single PNG"):
            scan(*self.dirs, 0, 0)


if __name__ == "__main__":
    unittest.main()
