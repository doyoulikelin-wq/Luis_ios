import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile

from PIL import Image

TOOLS = Path(__file__).resolve().parents[1]/"tools"
sys.path.insert(0,str(TOOLS))
from package_dynamic_release import ARCHIVE, EDGE_ARCHIVE, atlas_digest, checksum, package, structured


class DynamicReleaseTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.candidate = self.root/"候选资产"
        self.repo = self.root/"repo"
        self.media = self.root/"成片"
        self.report = self.root/"benchmark-report.json"
        self.publish = self.root/"本地发行"
        (self.repo/"assets").mkdir(parents=True)
        for folder in ["app","data","tools"]:
            (self.repo/folder).mkdir()
        for name in ["index.html","actions.html","video-review.html","ASSET-LICENSE.md"]:
            (self.repo/name).write_text(name)
        for name in ["serve_video_review.py","install_assets.py"]:
            (self.repo/"tools"/name).write_bytes((TOOLS/name).read_bytes())
        clips = []
        for number in ("01","17"):
            stem = "待机" if number=="01" else "穿针"
            frame = self.candidate/f"frames/{number}/00.webp"
            frame.parent.mkdir(parents=True)
            Image.new("RGBA",(8,4),(0,100,int(number),255)).save(frame, lossless=True)
            page = dict(file=frame.relative_to(self.candidate).as_posix(), x=0,y=0,w=8,h=4,
                        sha256=hashlib.sha256(frame.read_bytes()).hexdigest())
            clip = dict(id=number, name=stem, length=1, entry=0,resume=0,pages=[page])
            clips.append(clip)
            folder = self.media/(number+"-"+stem)
            folder.mkdir(parents=True)
            variants = {}
            for mode,file in [("preview","preview.mp4"),("transparent","transparent.webm")]:
                data = (number+mode).encode()
                (folder/file).write_bytes(data)
                variants[mode] = dict(file=file,bytes=len(data),sha256=hashlib.sha256(data).hexdigest())
            (folder/"encoding.json").write_bytes(structured(dict(id=number, frames=1, fps=24,entry=0,
                                                              resume=0,atlas_sha256=atlas_digest(clip),media=variants)))
        catalog = dict(complete=True,version=1,edition="test",width=8,height=4,fps=24,pageSize=12,cols=4,
                       idleId="01",actions=clips)
        (self.candidate/"catalog.json").write_bytes(structured(catalog))
        (self.repo/"assets/catalog.json").write_bytes(structured(catalog))
        self.report.write_bytes(structured(dict(scope="full",items=[
            dict(id="17",status="visual_checked",candidate_sha256=atlas_digest(clips[1]))])))

    def build(self):
        return package(self.candidate,self.media,self.report,self.publish,self.repo)

    def test_real_zip_hash_sidecar_rebuild_and_install(self):
        final = self.build()
        self.assertEqual(self.build(),final)
        archive = final/ARCHIVE
        catalog = json.loads((final/"catalog.json").read_bytes())
        self.assertEqual(catalog["archive"]["sha256"],hashlib.sha256(archive.read_bytes()).hexdigest())
        self.assertEqual(catalog["archive"]["bytes"],archive.stat().st_size)
        with zipfile.ZipFile(archive) as z:
            self.assertNotIn("archive",json.loads(z.read("核验/content-catalog.json")))
            self.assertEqual(z.read("成片/17-穿针/preview.mp4"),b"17preview")
        subprocess.run([sys.executable,str(final/"install_assets.py"),str(archive),"--catalog",
                        str(final/"catalog.json"),"--ids","17"],check=True,capture_output=True)
        installed = final/"installed-assets"
        receipt = json.loads((installed/"frames/available.json").read_bytes())
        self.assertEqual(set(receipt["ids"]),{"01","17"})
        self.assertEqual((installed/"media/17/transparent.webm").read_bytes(),b"17transparent")
        self.assertEqual(json.loads((installed/"catalog.json").read_bytes()),catalog)

    def test_reject_stale_media_or_evidence(self):
        (self.media/"17-穿针/preview.mp4").write_bytes(b"replaced")
        with self.assertRaisesRegex(ValueError,"冻结指纹"):
            self.build()
        original = json.loads(self.report.read_bytes())
        original["items"][0]["candidate_sha256"] = "stale"
        self.report.write_bytes(structured(original))
        with self.assertRaisesRegex(ValueError,"另一版"):
            self.build()
        self.assertFalse((self.publish/"当前版本.json").exists())

    def test_edge_release_binds_and_ships_review_evidence(self):
        catalog_path = self.candidate / "catalog.json"
        catalog = json.loads(catalog_path.read_bytes())
        catalog.update(edition="dpsk-edge-prop-v3", repairs=["17"])
        catalog_path.write_bytes(structured(catalog))
        evidence = self.root / "edits.json"
        evidence.write_text("reviewed pixels")
        review = self.root / "边缘道具验收.json"
        review.write_bytes(structured(dict(catalog_sha256=checksum(catalog_path),
                             motion_report_sha256=checksum(self.report), verified=True,
                             repairs=["17"], attachments={evidence.name:checksum(evidence)})))
        final = self.build()
        with zipfile.ZipFile(final / EDGE_ARCHIVE) as archive:
            self.assertEqual(archive.read("核验/edits.json"), evidence.read_bytes())
        self.assertTrue((final / "本地应用/assets" / EDGE_ARCHIVE).is_file())
        evidence.write_text("changed after review")
        with self.assertRaisesRegex(ValueError, "冻结指纹"):
            self.build()

    def test_refuses_unaccepted_or_partial_reports(self):
        review = json.loads(self.report.read_bytes())
        for scope, status, reason in [
                ("subset", "verified", "全库"), (None, "visual_checked", "全库"),
                ("full", "failed", "通过验收"), ("full", "review", "通过验收"),
                ("full", "insufficient", "通过验收"), ("full", None, "通过验收")]:
            with self.subTest(scope=scope, status=status):
                review["scope"] = scope
                review["items"][0]["status"] = status
                self.report.write_bytes(structured(review))
                with self.assertRaisesRegex(ValueError,reason):
                    self.build()
                self.assertFalse(self.publish.exists())


if __name__=="__main__":
    unittest.main()
