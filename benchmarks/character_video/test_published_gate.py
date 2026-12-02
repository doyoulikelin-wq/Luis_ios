"""Replay the actual 115-item release verdict from its frozen measurement reports."""

import hashlib
import json
import unittest
import zipfile

from assess import HERE, assess
from protected_edit import scan


class PublishedReleaseTest(unittest.TestCase):
    def test_actual_sleeve_edit_violates_lower_face_protection(self):
        root = HERE / "fixtures/protected93"
        bad = scan(root / "before", root / "after", root / "masks", 104, 104)
        self.assertEqual(bad["status"], "fail")
        self.assertEqual(bad["protected_samples"], 224)
        self.assertEqual(bad["changed_protected_samples"], 82)
        clean = scan(root / "before", root / "control", root / "masks", 104, 104)
        self.assertEqual(clean["status"], "pass")
        self.assertEqual(clean["changed_protected_samples"], 0)

    def test_current_rules_block_issue_one_and_leave_unreviewed_actions_pending(self):
        with zipfile.ZipFile(HERE / "baselines/reports-v1.zip") as archive:

            def report(name):
                return json.loads(archive.read(name))

            catalog = archive.read("catalog.json")
            measured = assess(
                json.loads(catalog),
                hashlib.sha256(catalog).hexdigest(),
                json.loads((HERE / "failure-modes.json").read_bytes()),
                report("transition-review.json"),
                report("temporal.json"),
                jaw93=report("jaw93-atlas.json"),
            )
            self.assertEqual(measured, report("gate.json"))
        self.assertFalse(measured["can_release"])
        self.assertEqual(
            measured["statuses"], {"pending_review": 114, "confirmed_defect": 1}
        )
        self.assertEqual(measured["actions_with_input_errors"], 0)
        failed = next(
            row for row in measured["items"] if row["status"] == "confirmed_defect"
        )
        self.assertEqual(failed["id"], "93")
        self.assertEqual(
            failed["confirmed_findings"][0]["frames"], [109, 110, 111, 112]
        )
