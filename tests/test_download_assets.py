import hashlib
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from download_assets import assemble


class ReleaseDownload(unittest.TestCase):
    def test_single_archive_roundtrip_and_offline_reuse(self):
        with TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "published.zip"
            payload = b"published archive"
            source.write_bytes(payload)
            archive = dict(name="assets.zip", size=len(payload),
                           sha256=hashlib.sha256(payload).hexdigest(), url=source.as_uri())
            manifest = dict(layout="single-archive", archive=archive)
            out, parts = root / "out", root / "parts"
            with self.assertRaises(FileNotFoundError):
                assemble(manifest, parts, out, offline=True)
            target = assemble(manifest, parts, out, offline=False)
            self.assertEqual(target.read_bytes(), payload)
            source.unlink()
            self.assertEqual(assemble(manifest, parts, out, offline=True), target)
            target.write_bytes(b"other")
            with self.assertRaises(FileExistsError):
                assemble(manifest, parts, out, offline=True)

    def test_historical_multipart_offline_install(self):
        with TemporaryDirectory() as folder:
            root = Path(folder)
            parts, out = root / "parts", root / "out"
            parts.mkdir()
            specs = []
            for index, payload in enumerate((b"left", b"right"), 1):
                path = parts / f"archive.zip.{index:03d}"
                path.write_bytes(payload)
                specs.append(dict(name=path.name, index=index, size=len(payload),
                                  sha256=hashlib.sha256(payload).hexdigest()))
            combined = b"leftright"
            manifest = dict(layout="concatenate-parts-in-index-order", parts=specs,
                            archive=dict(name="archive.zip", size=len(combined),
                                         sha256=hashlib.sha256(combined).hexdigest()))
            self.assertEqual(assemble(manifest, parts, out, offline=True).read_bytes(), combined)


if __name__ == "__main__":
    unittest.main()
