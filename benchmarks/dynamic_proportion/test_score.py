import hashlib
import json
import unittest
from pathlib import Path

from score import CONTRACT, HERE, KEYS, score


def face(values):
    return dict(zip(KEYS, values), good=True) if values is not None else None


class DynamicProportionTests(unittest.TestCase):
    def test_frozen_inputs(self):
        hashes = json.loads((HERE / "frozen-v2.json").read_bytes())
        for rel, expected in hashes.items():
            raw = (HERE / rel).read_bytes().replace(b"\r\n", b"\n")
            self.assertEqual(hashlib.sha256(raw).hexdigest(), expected, rel)

    def test_real_calibration(self):
        golden = json.loads((HERE / "golden-controls.json").read_bytes())
        self.assertEqual(len(golden["source_digest_by_id"]), 114)
        self.assertEqual(len(CONTRACT["accepted_controls"]), 10)
        for ident, case in golden["cases"].items():
            rows = {int(i): face(v) for i, v in case["stored_traces"].items()}
            for key, refs in (("live", [golden["idle60"], golden["idle59"]]), ("own", case["original"])):
                with self.subTest(action=ident, anchor=key):
                    result = score(rows, case["n"], *(face(v) for v in refs))
                    self.assertEqual(result["signal"], case["signals"][key])
        self.assertEqual(golden["cases"]["17"]["signals"]["own"], "both_joins")
        self.assertEqual(golden["cases"]["17"]["signals"]["live"], "no_sustained_signal")

    def test_perfect_endpoints_still_allow_a_slow_interior_change(self):
        ref = face([100, 100, 50])
        rows = {i: ref for i in range(120)}
        for i in range(1, 35):
            factor = 1 + i / 100
            rows[i] = rows[119 - i] = face([100 * factor, 100 * factor, 50 * factor])
        self.assertEqual(score(rows, 120, ref, ref)["signal"], "both_joins")
        self.assertEqual(rows[0], rows[119])

    def test_head_outline_alone_and_missing_observations(self):
        ref = face([100, 100, 50])
        rows = {i: face([120, 100, 50]) for i in range(120)}
        self.assertEqual(score(rows, 120, ref, ref)["signal"], "no_sustained_signal")
        for i in range(16, 36):
            rows[i] = None
        self.assertEqual(score(rows, 120, ref, ref)["signal"], "insufficient")

    def test_distinct_return_phase(self):
        a, b = face([100, 100, 50]), face([120, 120, 60])
        rows = {i: a if i < 60 else b for i in range(120)}
        self.assertEqual(score(rows, 120, a, b)["signal"], "no_sustained_signal")
        self.assertEqual(score(rows, 120, a, a)["signal"], "local_signal")
