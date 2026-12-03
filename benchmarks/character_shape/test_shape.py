import json
import unittest
from pathlib import Path

import cv2
import numpy as np

from assess import assess
from landmarks import extract


HERE = Path(__file__).resolve().parent


def sample(w=100, h=100, cheek=50):
    return {"w": w, "h": h, "cheek": cheek, "good": True}


class ShapeHandoffs(unittest.TestCase):
    def setUp(self):
        self.idle = {i: sample() for i in range(120)}
        self.action = self.idle.copy()

    def result(self):
        return assess(self.action, 120, self.idle, 0, 0)

    def test_smooth_grow_then_shrink_with_perfect_endpoints(self):
        for i in range(8, 32):
            factor = 1 + .006 * (i - 7)
            self.action[i] = self.action[119-i] = sample(100*factor, 100*factor, 50*factor)
        self.assertEqual(self.result()["signal"], "both_joins")
        self.assertEqual(self.action[0], self.action[119])

    def test_width_only_drift_and_blink(self):
        for i in range(12, 17):
            self.action[i] = self.action[119-i] = sample(115, 100, 56)
        detected = self.result()
        self.assertEqual(detected["signal"], "both_joins")
        self.assertEqual(detected["entry"]["runs"][0]["cues"], ["disproportionate_width"])
        self.action[14] = None
        self.assertEqual(self.result()["signal"], "local_signal")

    def test_lone_head_outline_expansion(self):
        for i in range(120):
            self.action[i] = sample(119, 101, 50)
        self.assertEqual(self.result()["signal"], "no_sustained_signal")

    def test_reference_uses_catalog_phase(self):
        for i in range(40, 48):
            self.idle[i] = sample(112, 112, 56)
        for i in range(8, 32):
            self.action[i] = sample(112, 112, 56)
        self.assertEqual(assess(self.action, 120, self.idle, 40, 0)["signal"], "no_sustained_signal")
        self.assertEqual(self.result()["signal"], "local_signal")

    def test_unmeasurable_window(self):
        for i in range(8, 32):
            self.action[i] = None
        self.assertEqual(self.result()["signal"], "insufficient_observations")

    def test_real_published_frame(self):
        image = cv2.imdecode(np.frombuffer((HERE / "fixtures/17-f017.png").read_bytes(), np.uint8),
                              cv2.IMREAD_COLOR)
        row = extract(image)
        self.assertTrue(row["good"])
        for key, expected in {"w": 143, "h": 125.25, "cheek": 65, "eye": 44.1}.items():
            self.assertAlmostEqual(row[key], expected, delta=.1)

    def test_reviewed_release_controls(self):
        fixture = json.loads((HERE / "reviewed-traces.json").read_bytes())
        clips = fixture["clips"]
        catalog = json.loads((HERE.parents[1] / "benchmarks/sources/catalog-v1.json").read_bytes())
        hashes = {c["id"]: c["media"]["preview"]["sha256"] for c in catalog["actions"]}

        def unpack(clip):
            rows = dict.fromkeys(range(clip["length"]))
            for start, values in clip["segments"].items():
                for offset, values_px in enumerate(values):
                    if values_px is not None:
                        rows[int(start) + offset] = dict(zip(fixture["columns"], values_px), good=True)
            return rows

        idle = unpack(clips[fixture["idle_id"]])
        self.assertEqual(sum(c["human"] == "accepted" for c in clips.values()), 10)
        for ident, clip in clips.items():
            with self.subTest(ident=ident):
                self.assertEqual(clip["sha256"], hashes[ident])
                if ident == fixture["idle_id"]:
                    continue
                result = assess(unpack(clip), clip["length"], idle, clip["entry"], clip["resume"])
                self.assertEqual(result["signal"] == "both_joins", clip["human"] == "size_change")
                if ident == "70":
                    self.assertEqual(result["signal"], "local_signal")
