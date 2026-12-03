"""Regression cases for the recall-only DPSK trajectory screen. Run as a script."""

import json
import unittest
from pathlib import Path

from trajectory import RULE, analyze, screen_side


class TrajectoryTests(unittest.TestCase):
    def test_real_regressions(self):
        fixture=json.loads(Path(__file__).with_name("trajectory-regressions.json").read_bytes())
        self.assertEqual(fixture["version"],RULE["version"])
        for clip in fixture["records"]:
            with self.subTest(id=clip["id"], stage=clip["stage"]):
                edges=[{"face":dict(zip(fixture["columns"],p)) if p else None}
                       for p in clip["edges"]]
                frames=edges[:32]+[{"face":None}]*(clip["length"]-64)+edges[32:]
                row=analyze(dict(clip,frames=frames))
                self.assertEqual(set(clip["expected_entry"]), {a["kind"] for a in row["entry"]["alerts"]})
                self.assertEqual(row["candidate_sha256"],clip["atlas_sha256"])

    def test_single_outline_spike_single_width_and_occlusion(self):
        baseline=dict(w=125,h=116,cheek=60,head_off=0,chin_off=0,roll=0,good=True)
        frames=[{"face":dict(baseline)} for _ in range(70)]
        frames[12]["face"].update(w=150,h=139,cheek=70)
        self.assertFalse(screen_side(frames,False)["alerts"])
        for f in frames[18:32]:
            f["face"]["w"]=145
        self.assertFalse(screen_side(frames,False)["alerts"])
        for f in frames[8:32]:
            f["face"]=None
        result=screen_side(frames,False)
        self.assertFalse(result["alerts"])
        self.assertEqual(result["coverage"],"occluded_or_unstable")


if __name__=="__main__":
    unittest.main()
