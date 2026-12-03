import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from serve_proportion_review import AtlasReview, PublishedCatalog


class ProportionReviewTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        self.candidate = self.base / "candidate"
        self.original = self.base / "original"
        self.report = self.base / "benchmark-report.json"
        for root, entry in [(self.candidate, 55), (self.original, 0)]:
            root.mkdir()
            actions = []
            for ident, n in [("01", 120), ("17", 3), ("82", 3)]:
                name = ident + ".webp"
                data = (str(entry) + "-" + ident).encode()
                (root / name).write_bytes(data)
                page = dict(file=name, sha256=hashlib.sha256(data).hexdigest(), x=0, y=0, w=4, h=4)
                actions.append(dict(id=ident, name=ident, length=n, entry=entry, resume=entry+1, pages=[page]))
            (root / "catalog.json").write_text(json.dumps(
                dict(idleId="01", width=4, height=4, fps=24, pageSize=120, cols=12, actions=actions)))
        self.lib = AtlasReview(self.candidate, self.original, self.original / "catalog.json", self.report)

    def test_compare_same_idle_without_replacing_original_or_individual_phases(self):
        result = self.lib.snapshot()
        self.assertFalse(result["reportReady"])
        self.assertEqual(result["actions"][0]["candidate"]["entry"], 55)
        self.assertEqual(result["actions"][0]["original"]["entry"], 0)
        self.assertEqual(self.lib.page(result["idle"]["pages"][0]["sha256"]).path.parent, self.candidate)
        self.report.write_text(json.dumps({"items": [{"id":"17","status":"insufficient"},{"id":"82","status":"verified"}]}))
        result = self.lib.snapshot()
        self.assertTrue(result["reportReady"])
        self.assertEqual(result["reviewIds"], ["17"])
        self.assertEqual(result["actions"][0]["status"], "insufficient")

    def test_reject_changed_page(self):
        page = self.lib.actions["17"]["candidate"]["pages"][0]
        self.assertEqual(self.lib.page(page["sha256"]).path.read_bytes(), b"55-17")
        (self.candidate / "17.webp").write_bytes(b"not the reviewed page")
        with self.assertRaises(ValueError):
            self.lib.page(page["sha256"])

    def test_stale_verdict_returns_to_review_after_candidate_replacement(self):
        old = self.lib.actions["17"]["candidate"]["sha256"]
        self.report.write_text(json.dumps({"scope":"full","items":[
            {"id":"17","status":"verified","candidate_sha256":old},
            {"id":"82","status":"visual_checked","candidate_sha256":"outdated"}]}))
        result = self.lib.snapshot()
        self.assertEqual(result["reviewIds"],["82"])
        self.assertEqual(result["actions"][1]["status"],"stale")

    def test_reload_after_catalog_replacement(self):
        library = PublishedCatalog(self.candidate, self.original, self.original / "catalog.json", self.report)
        catalog = self.candidate / "catalog.json"
        data = json.loads(catalog.read_bytes())
        data["actions"][1]["name"] = "新候选"
        replacement = self.candidate / "next.json"
        replacement.write_text(json.dumps(data))
        replacement.replace(catalog)
        self.assertEqual(library.snapshot()["actions"][0]["name"], "新候选")


if __name__ == "__main__":
    unittest.main()
