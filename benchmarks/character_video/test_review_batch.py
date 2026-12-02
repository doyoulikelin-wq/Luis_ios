import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from PIL import Image

if __package__:
    from . import review_batch as batch
else:
    import review_batch as batch


class ReviewBatchTests(unittest.TestCase):
    def setUp(self):
        scope = tempfile.TemporaryDirectory()
        self.addCleanup(scope.cleanup)
        self.root = Path(scope.name)
        self.source = self.root / "assets"
        self.out = self.root / "review"
        pages = []
        for index in range(8):
            path = self.source / f"frames/93/{index:02}.png"
            path.parent.mkdir(parents=True, exist_ok=True)
            atlas = Image.new("RGBA", (32, 16), (0, 0, 0, 0))
            for cell in range(8):
                atlas.putpixel(
                    ((cell % 4) * 8 + 2, (cell // 4) * 8 + 3),
                    (index * 8 + cell, 0, 0, 255),
                )
            atlas.save(path)
            pages.append(
                dict(
                    file=path.relative_to(self.source).as_posix(),
                    x=3,
                    y=2,
                    w=8,
                    h=8,
                    sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                )
            )
        self.catalog = dict(
            width=14,
            height=11,
            fps=24,
            pageSize=8,
            cols=4,
            idleId="01",
            actions=[
                dict(id="93", name="测试", length=64, entry=0, resume=0, pages=pages)
            ],
        )

    def run_batch(self, **opts):
        return batch.run(self.catalog, self.source, self.out, **opts)

    def test_fixed_coordinates_dual_background_and_no_implicit_pass(self):
        report = self.run_batch(extras={"93": [(42, 43)]})
        item = report["items"][0]
        self.assertEqual(item["status"], "pending_review")
        self.assertFalse(report["all_selected_windows_reviewed_pass"])
        self.assertEqual(item["frames_decoded"], 64)
        self.assertEqual(item["evidence"][0]["frames_inclusive"], [8, 31])
        self.assertEqual(item["evidence"][1]["frames_inclusive"], [32, 55])
        self.assertEqual(item["distinct_frames_in_sheets"], 48)
        sheet = item["evidence"][2]
        file = self.out / sheet["path"]
        self.assertEqual(hashlib.sha256(file.read_bytes()).hexdigest(), sheet["sha256"])
        with Image.open(file) as image:
            # Atlas source (2,3) is pasted at cropped-frame origin (3,2).
            self.assertEqual(image.getpixel((2 + 5, 28 + 5)), (42, 0, 0))
            self.assertEqual(image.getpixel((2, 28)), (0, 0, 0))
            self.assertEqual(image.getpixel((2, 28 + 11 + 2)), (255, 255, 255))
        self.assertEqual(
            json.loads((self.out / "report.json").read_text("utf8")), report
        )
        self.assertIn("F42–43", (self.out / "index.html").read_text("utf8"))
        template = json.loads((self.out / report["review_template"]).read_text("utf8"))
        self.assertEqual(
            batch.judge(item, template["items"]["93"])[0], "pending_review"
        )

    def test_review_requires_matching_hashes_and_all_windows(self):
        item = self.run_batch()["items"][0]
        sign = {
            "reviewer": "tester",
            "reviewed_at": "2026-12-02T12:00:00Z",
            "note": "Checked both panels.",
            "atlas_digest": item["atlas_digest"],
            "evidence_digest": item["evidence_digest"],
            "reviewed_windows": ["entry", "return"],
            "backgrounds": ["white", "black"],
            "decision": "pass",
            "findings": [],
        }
        self.assertTrue(
            self.run_batch(reviews={"93": sign})["all_selected_windows_reviewed_pass"]
        )
        clipped = self.run_batch(roi=(1, 0, 14, 11), reviews={"93": sign})["items"][0]
        self.assertEqual(clipped["status"], "stale_review")
        for modification, status in [
            ({"atlas_digest": "0" * 64}, "stale_review"),
            ({"backgrounds": ["black"]}, "invalid_review"),
            ({"reviewed_windows": ["entry"]}, "invalid_review"),
            ({"decision": "cannot_assess"}, "cannot_assess"),
            ({"decision": "fail"}, "invalid_review"),
            (
                {
                    "decision": "fail",
                    "findings": [{"label": "double_contour", "frames": [7]}],
                },
                "invalid_review",
            ),
            (
                {
                    "decision": "fail",
                    "reviewed_windows": ["entry"],
                    "findings": [{"label": "double_contour", "frames": [33]}],
                },
                "invalid_review",
            ),
            (
                {
                    "decision": "fail",
                    "reviewed_windows": ["return"],
                    "backgrounds": ["white"],
                    "findings": [{"label": "double_contour", "frames": [33]}],
                },
                "reviewed_fail",
            ),
            (
                {
                    "decision": "fail",
                    "findings": [{"label": "double_contour", "frames": [33]}],
                },
                "reviewed_fail",
            ),
        ]:
            self.assertEqual(batch.judge(item, dict(sign, **modification))[0], status)

    def test_unobserved_page_and_missing_assets_fail_closed(self):
        last = self.source / self.catalog["actions"][0]["pages"][-1]["file"]
        last.write_bytes(last.read_bytes() + b"changed after approval")
        item = self.run_batch()["items"][0]
        self.assertEqual(item["status"], "input_error")
        self.assertNotIn("evidence_digest", item)
        last.unlink()
        self.assertEqual(self.run_batch()["items"][0]["status"], "input_error")
        self.assertEqual(
            batch.run(self.catalog, self.root / "absent", self.out)["statuses"],
            {"input_error": 1},
        )

    def test_reject_bad_selection_and_event(self):
        with self.assertRaises(ValueError):
            self.run_batch(ids=["92"])
        with self.assertRaises(ValueError):
            self.run_batch(roi=(-1, 0, 2, 2))
        item = self.run_batch(extras={"93": [(64, 64)]})["items"][0]
        self.assertEqual(item["status"], "input_error")


if __name__ == "__main__":
    unittest.main()
