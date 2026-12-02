"""Run from a clean checkout; the release archive and PyAV are optional."""

import hashlib
import json
import unittest

import numpy as np
from PIL import Image

if __package__:
    from .jaw93 import (
        HERE,
        REPO,
        SPEC,
        atlas_digest,
        canonical_tracker,
        compare,
        rgb_image,
        screen,
    )
else:
    from jaw93 import (
        HERE,
        REPO,
        SPEC,
        atlas_digest,
        canonical_tracker,
        compare,
        rgb_image,
        screen,
    )


FIXTURES = HERE / "fixtures/jaw93"


def read_frame(index):
    with Image.open(FIXTURES / f"F{index:03}.png") as image:
        return image.copy()


def inject_band(image, offsets, tracker):
    """Paint a secondary skin edge from the clean frame's own colours under its jaw."""
    rgb = np.array(rgb_image(image))
    dx, dy, _ = tracker.locate(rgb_image(image))
    arr = rgb.copy()
    weights = np.array([0.50, 0.64, 0.82, 0.96, 1.0, 0.95, 0.75])
    for x in range(317 + dx + offsets[0], 317 + dx + offsets[1]):
        values = rgb[:, x] @ np.array([0.299, 0.587, 0.114])
        ys = np.arange(196 + dy, 211 + dy)
        y = int(ys[np.argmax(values[ys - 2] - values[ys + 1])])
        skin = np.mean(rgb[y - 5 : y - 2, x], axis=0)
        arr[y : y + len(weights), x] = np.rint(skin * weights[:, None])
    return Image.fromarray(arr)


class JawRegression(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tracker = canonical_tracker()

    def test_release_pixel_provenance(self):
        manifest = json.loads((FIXTURES / "manifest.json").read_text(encoding="utf8"))
        catalog = json.loads((REPO / "assets/catalog.json").read_text(encoding="utf8"))
        clip = next(c for c in catalog["actions"] if c["id"] == manifest["action"])
        same_release = manifest["source_archive_sha256"] == catalog["archive"]["sha256"]
        if same_release:
            self.assertEqual(manifest["atlas_digest"], atlas_digest(clip))
        cases = SPEC["regression"]
        self.assertEqual(
            {row["frame"] for row in manifest["frames"]},
            set(cases["without_duplicate"] + cases["confirmed_duplicate"]),
        )
        for row in manifest["frames"]:
            with self.subTest(frame=row["frame"]):
                if same_release:
                    page = clip["pages"][row["frame"] // catalog["pageSize"]]
                    self.assertEqual(
                        (row["source_page"], row["page_sha256"]),
                        (page["file"], page["sha256"]),
                    )
                file = FIXTURES / row["file"]
                self.assertEqual(
                    row["png_sha256"], hashlib.sha256(file.read_bytes()).hexdigest()
                )
                with Image.open(file) as image:
                    self.assertEqual(
                        row["rgba_sha256"],
                        hashlib.sha256(image.convert("RGBA").tobytes()).hexdigest(),
                    )
        reference = manifest["reference"]
        ref_file = FIXTURES / reference["file"]
        self.assertEqual(
            reference["png_sha256"], hashlib.sha256(ref_file.read_bytes()).hexdigest()
        )
        with Image.open(ref_file) as image:
            self.assertEqual(
                reference["grey_sha256"], hashlib.sha256(image.tobytes()).hexdigest()
            )

    def test_confirmed_release_cases(self):
        cases = SPEC["regression"]
        for group, expected in (
            ("confirmed_duplicate", "candidate"),
            ("without_duplicate", "no_candidate"),
        ):
            for i in cases[group]:
                with self.subTest(group=group, frame=i):
                    self.assertEqual(
                        screen(read_frame(i), self.tracker)["status"], expected
                    )

    def test_translation_and_single_bad_frame(self):
        bad = read_frame(110)
        moved = Image.new("RGBA", bad.size)
        moved.paste(bad, (13, -17))
        report = compare(
            enumerate([read_frame(103), moved, read_frame(115)]),
            {"kind": "mixed_fixture"},
        )
        self.assertEqual(report["candidate_ranges_inclusive"], [[1, 1]])
        self.assertEqual(report["screening"], "review_required")
        self.assertEqual(report["human_adjudication"], "pending")
        original = screen(bad, self.tracker)
        result = report["per_frame"][1]
        self.assertEqual(
            (result["dx"], result["dy"]), (original["dx"] + 13, original["dy"] - 17)
        )

    def test_injected_bilateral_edge_and_exclusions(self):
        image = read_frame(103)
        variants = [
            ((-23, 24), "candidate"),
            ((-23, -8), "no_candidate"),
            ((-8, 8), "no_candidate"),
        ]
        for offsets, expected in variants:
            with self.subTest(offsets=offsets):
                changed = inject_band(image, offsets, self.tracker)
                self.assertEqual(screen(changed, self.tracker)["status"], expected)

    def test_untracked_frame_is_unassessed(self):
        frame = Image.new("RGB", tuple(SPEC["canvas"]), "black")
        report = compare(enumerate([frame]), {"kind": "blank_control"})
        self.assertEqual(report["screening"], "review_required")
        self.assertEqual(report["untracked_ranges_inclusive"], [[0, 0]])
        self.assertIsNone(report["per_frame"][0]["left_cols"])

    def test_truncated_and_unverified_clean_candidate_require_review(self):
        clean = read_frame(103)
        for count, coverage, decision in (
            (2, "frame_count_mismatch", "review_required"),
            (None, "expected_length_unspecified", "review_required"),
            (1, "complete", "no_candidate"),
        ):
            with self.subTest(expected=count):
                report = compare(
                    enumerate([clean]), {"kind": "length_check"}, expected_frames=count
                )
                self.assertEqual(
                    (report["coverage"], report["screening"]), (coverage, decision)
                )


if __name__ == "__main__":
    unittest.main()
