import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

if __package__:
    from . import assess as gate
else:
    import assess as gate


class ReleaseGateTest(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)
        self.rubric = json.loads((gate.HERE / "failure-modes.json").read_bytes())
        clip = {
            "id": "93",
            "name": "fixture",
            "length": 20,
            "pages": [],
            "entry": 1,
            "resume": 2,
        }
        self.catalog = {"width": 32, "height": 16, "fps": 24, "actions": [clip]}
        self.catalog_hash = gate.json_digest(self.catalog)
        self.atlas = gate.atlas_digest(clip)
        sheet = {
            "window": "entry",
            "frames_inclusive": [8, 11],
            "sha256": "b" * 64,
            "path": "93.png",
        }
        scope = {
            "version": gate.REVIEW_VERSION,
            "action": "93",
            "atlas_digest": self.atlas,
            "canvas": [32, 16],
            "fps": 24,
            "roi_xyxy": [2, 1, 12, 11],
            "backgrounds": ["black", "white"],
            "evidence": [sheet],
        }
        self.row = {
            "id": "93",
            "atlas_digest": self.atlas,
            "frames_decoded": 20,
            "evidence": [sheet],
            "evidence_digest": gate.json_digest(scope),
            "status": "pending_review",
        }
        self.review = {
            **{k: scope[k] for k in ("version", "fps", "roi_xyxy", "backgrounds")},
            "items": [self.row],
        }
        self.scan = {
            "id": "93",
            "status": "no_candidate",
            "frames_decoded": 20,
            "atlas_digest": self.atlas,
            "three_frame_windows": 18,
            "pulse_candidates": [],
            "identical_runs_inclusive": [],
        }
        self.jaw = {
            "spec": gate.JAW_SPEC["version"],
            "spec_sha256_lf": gate.JAW_SPEC_SHA,
            "source": {"kind": "atlas", "action": "93", "sha256": self.atlas},
            "frames": 20,
            "expected_frames": 20,
            "coverage": "complete",
            "frame_origin": 0,
            "screening": "no_candidate",
            "per_frame": [{"frame": i, "status": "no_candidate"} for i in range(20)],
            "candidate_ranges_inclusive": [],
            "untracked_ranges_inclusive": [],
        }
        self.temporal = {
            "items": [self.scan],
            "fps": 24,
            "version": gate.TEMPORAL_SPEC["version"],
            "spec_sha256": gate.TEMPORAL_SPEC_SHA,
            "catalog_sha256_lf": self.catalog_hash,
        }
        raw = b"test evidence, full clip observation log"
        (self.folder / "inspection.txt").write_bytes(raw)
        self.evidence = {
            "file": "inspection.txt",
            "sha256": hashlib.sha256(raw).hexdigest(),
        }
        self.families = {}
        self.manual = {
            "version": 1,
            "rubric_version": self.rubric["version"],
            "catalog_sha256_lf": self.catalog_hash,
            "temporal_spec_sha256": gate.TEMPORAL_SPEC_SHA,
            "jaw93_spec_sha256_lf": gate.JAW_SPEC_SHA,
            "items": {"93": {"atlas_digest": self.atlas, "families": self.families}},
        }

    def assess(self, manual=True):
        return gate.assess(
            self.catalog,
            self.catalog_hash,
            self.rubric,
            self.review,
            self.temporal,
            self.manual if manual else None,
            self.folder,
            self.jaw,
        )

    def annotation(self, decision, lo=0, hi=19):
        return {
            "decision": decision,
            "reviewer": "test",
            "reason": "checked active frames and expected action",
            "frames_inclusive": [[lo, hi]],
            "spatial_scope": "full_canvas",
            "evidence": self.evidence.copy(),
        }

    def cover(self):
        for family in self.rubric["families"]:
            self.families[family["id"]] = self.annotation(
                "not_applicable" if family["conditional"] else "pass"
            )

    def sheet_review(self, decision):
        self.row["status"] = "reviewed_" + decision
        self.row["review"] = {
            "decision": decision,
            "reviewer": "operator",
            "reviewed_at": "2026-12-02T08:00:00Z",
            "note": "visible at F10",
            "reviewed_windows": ["entry"],
            "backgrounds": ["white", "black"],
            "atlas_digest": self.atlas,
            "evidence_digest": self.row["evidence_digest"],
            "findings": [{"label": "double_contour", "frames": [10]}]
            if decision == "fail"
            else [],
        }

    def test_screening_and_partial_or_fixed_scope_never_grant_release(self):
        self.assertEqual(self.assess(False)["statuses"], {"pending_review": 1})
        self.sheet_review("pass")
        self.assertEqual(self.assess()["statuses"], {"pending_review": 1})
        self.cover()
        self.families["face_contour"]["frames_inclusive"] = [[0, 18]]
        self.assertFalse(self.assess()["can_release"])
        self.families["face_contour"].update(
            frames_inclusive=[[0, 19]], spatial_scope="roi"
        )
        self.assertFalse(self.assess()["can_release"])

    def test_only_all_families_and_processed_candidates_allow_release(self):
        self.cover()
        self.assertTrue(self.assess()["can_release"])
        self.scan.update(
            status="review_required",
            pulse_candidates=[{"frame": 12}],
            identical_runs_inclusive=[[2, 5]],
        )
        self.assertFalse(self.assess()["can_release"])
        self.families["flicker"]["candidate_dispositions"] = [
            {"ids": ["pulse:12"], "reason": "intentional blink"}
        ]
        self.assertFalse(self.assess()["can_release"])
        self.families["motion_detail"]["candidate_dispositions"] = [
            {"ids": ["repeat:2-5"], "reason": "scripted hold"}
        ]
        self.assertTrue(self.assess()["can_release"])
        self.families["identity"]["decision"] = "not_applicable"
        self.assertEqual(self.assess()["statuses"], {"input_error": 1})

    def test_stale_atlas_and_evidence_malformed_or_missing_fail_closed(self):
        self.cover()
        self.manual["items"]["93"]["atlas_digest"] = "0" * 64
        self.assertEqual(self.assess()["statuses"], {"input_error": 1})
        self.manual["items"]["93"]["atlas_digest"] = self.atlas
        (self.folder / "inspection.txt").write_text("changed")
        self.assertEqual(self.assess()["statuses"], {"input_error": 1})
        self.scan["frames_decoded"] = 19
        self.assertEqual(self.assess(False)["statuses"], {"input_error": 1})
        self.temporal["catalog_sha256_lf"] = "1" * 64
        with self.assertRaises(ValueError):
            self.assess(False)

    def test_rubric_cannot_silently_drop_a_family(self):
        self.cover()
        self.rubric["families"].pop()
        with self.assertRaisesRegex(ValueError, "12-family"):
            self.assess()

    def test_wrong_detector_fingerprints_in_reports_and_records_are_rejected(self):
        self.cover()
        self.temporal["spec_sha256"] = self.manual["temporal_spec_sha256"] = "a" * 64
        with self.assertRaisesRegex(ValueError, "spec digest"):
            self.assess()
        self.temporal["spec_sha256"] = self.manual["temporal_spec_sha256"] = (
            gate.TEMPORAL_SPEC_SHA
        )
        self.jaw["spec_sha256_lf"] = "a" * 64
        self.assertEqual(self.assess()["statuses"], {"input_error": 1})
        self.jaw["spec_sha256_lf"] = gate.JAW_SPEC_SHA
        self.manual["jaw93_spec_sha256_lf"] = "a" * 64
        self.assertEqual(self.assess()["statuses"], {"input_error": 1})

    def test_jaw_flags_and_untracked_ranges_must_each_be_disposed(self):
        self.cover()
        self.jaw.update(
            screening="review_required",
            candidate_ranges_inclusive=[[1, 2]],
            untracked_ranges_inclusive=[[9, 9]],
        )
        for i, status in ((1, "candidate"), (2, "candidate"), (9, "untracked")):
            self.jaw["per_frame"][i]["status"] = status
        face = self.assess()["items"][0]["families"]["face_contour"]
        self.assertEqual(
            face["candidate_ids"], ["jaw:candidate:1-2", "jaw:untracked:9-9"]
        )
        self.assertEqual(face["status"], "pending_review")
        dispositions = [
            {"reason": "overlapping collar in both F1–2", "ids": ["jaw:candidate:1-2"]}
        ]
        self.families["face_contour"]["candidate_dispositions"] = dispositions
        self.assertFalse(self.assess()["can_release"])
        dispositions.append(
            {
                "reason": "F9 was inspected at native size after tracking failed",
                "ids": ["jaw:untracked:9-9"],
            }
        )
        self.assertTrue(self.assess()["can_release"])
        self.jaw["candidate_ranges_inclusive"].clear()
        self.assertEqual(self.assess()["actions_with_input_errors"], 1)

    def test_jaw_integrity_and_missing_report_do_not_erase_existing_finding(self):
        for key, value in (
            ("spec", "stale"),
            ("frames", 19),
            ("frame_origin", 1),
            ("expected_frames", 19),
            ("coverage", "frame_count_mismatch"),
        ):
            with self.subTest(key=key):
                previous = self.jaw[key]
                self.jaw[key] = value
                self.assertEqual(self.assess(False)["statuses"], {"input_error": 1})
                self.jaw[key] = previous
        for key, value in (
            ("kind", "decoded_video"),
            ("sha256", "0" * 64),
            ("action", "01"),
        ):
            with self.subTest(key=key):
                previous = self.jaw["source"][key]
                self.jaw["source"][key] = value
                self.assertEqual(self.assess(False)["statuses"], {"input_error": 1})
                self.jaw["source"][key] = previous
        self.jaw["per_frame"][7]["frame"] = 8
        self.assertEqual(self.assess(False)["statuses"], {"input_error": 1})
        self.jaw = None
        self.sheet_review("fail")
        # Build another independent row from the same little 20-frame fixture.
        clip = dict(self.catalog["actions"][0], id="01")
        self.catalog["actions"].append(clip)
        digest = gate.atlas_digest(clip)
        self.temporal["items"].append(dict(self.scan, id="01", atlas_digest=digest))
        scope = dict(
            version=gate.REVIEW_VERSION,
            action="01",
            atlas_digest=digest,
            canvas=[32, 16],
            fps=24,
            roi_xyxy=self.review["roi_xyxy"],
            backgrounds=self.review["backgrounds"],
            evidence=self.row["evidence"],
        )
        self.review["items"].append(
            dict(
                self.row,
                id="01",
                atlas_digest=digest,
                evidence_digest=gate.json_digest(scope),
                status="pending_review",
            )
        )
        rep = self.assess(False)
        self.assertEqual(rep["statuses"], {"confirmed_defect": 1, "pending_review": 1})
        self.assertEqual(rep["actions_with_input_errors"], 1)
        self.assertTrue(rep["items"][0]["input_errors"][0].startswith("jaw93"))
        self.assertEqual(rep["items"][1]["input_errors"], [])

    def test_one_frame_defect_survives_passes_and_other_pending_families(self):
        self.sheet_review("fail")
        rep = self.assess()
        self.assertEqual(rep["statuses"], {"confirmed_defect": 1})
        dimensions = rep["items"][0]["families"]
        self.assertEqual(dimensions["face_contour"]["status"], "confirmed_defect")
        self.assertEqual(dimensions["body_anatomy"]["status"], "pending_review")
        self.cover()
        self.assertFalse(self.assess()["can_release"])
        self.sheet_review("pass")
        self.families["flicker"] = self.annotation("fail", 13, 13)
        self.assertEqual(self.assess()["statuses"], {"confirmed_defect": 1})
        self.scan["atlas_digest"] = "1" * 64
        result = self.assess()
        self.assertEqual(result["statuses"], {"confirmed_defect": 1})
        self.assertEqual(result["actions_with_input_errors"], 1)


if __name__ == "__main__":
    unittest.main()
