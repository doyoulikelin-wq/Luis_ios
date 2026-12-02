import hashlib
from http.client import HTTPConnection
import json
from pathlib import Path
import sys
import tempfile
from threading import Thread
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from serve_video_review import make_server, verified_previews


class ReviewServerTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        repo = root / "repo"
        repo.mkdir()
        (repo / "video-review.html").write_text("review", encoding="utf-8")
        package = root / "media"
        self.movie = package / "成片/01-待机/preview.mp4"
        self.movie.parent.mkdir(parents=True)
        self.movie.write_bytes(b"0123456789")
        spec = {
            "path": "成片/01-待机/preview.mp4", "local": "media/01/preview.mp4",
            "bytes": 10, "sha256": hashlib.sha256(self.movie.read_bytes()).hexdigest(),
        }
        # A second entry of the right size at the same path but wrong contents must stay unavailable.
        other = dict(spec, sha256="0" * 64)
        catalog = {"archive": {"sha256": "f" * 64}, "actions": [
            {"id": "01", "media": {"preview": spec}}, {"id": "02", "media": {"preview": other}}
        ]}
        server = make_server(repo, catalog, verified_previews(catalog, [package]), 0)
        self.addCleanup(server.server_close)
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
        thread.start()
        self.addCleanup(thread.join)
        self.addCleanup(server.shutdown)
        self.port = server.server_port

    def fetch(self, path, headers=None, method="GET"):
        connection = HTTPConnection("127.0.0.1", self.port, timeout=3)
        try:
            connection.request(method, path, headers=headers or {})
            response = connection.getresponse()
            return response.status, dict(response.getheaders()), response.read()
        finally:
            connection.close()

    def test_real_file_ranges_and_head(self):
        url = "/review-media/01.mp4"
        status, headers, data = self.fetch(url, {"Range": "bytes=2-5"})
        self.assertEqual((status, headers["Content-Range"], headers["Content-Type"], data),
                         (206, "bytes 2-5/10", "video/mp4", b"2345"))
        self.assertEqual(self.fetch(url, {"Range": "bytes=-2"})[2], b"89")
        self.assertEqual(self.fetch(url, {"Range": "bytes=8-"})[2], b"89")
        status, headers, data = self.fetch(url, {"Range": "bytes=3-99"}, "HEAD")
        self.assertEqual((status, headers["Content-Length"], data), (206, "7", b""))
        status, headers, _ = self.fetch(url, {"Range": "bytes=10-"})
        self.assertEqual((status, headers["Content-Range"]), (416, "bytes */10"))
        self.assertEqual(self.fetch(url)[2], b"0123456789")

    def test_verified_listing_static_page_and_private_paths(self):
        status, _, body = self.fetch("/review-media/available.json")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body)["available"], ["01"])
        self.assertEqual(self.fetch("/")[2], b"review")
        self.assertEqual(self.fetch("/review-media/02.mp4")[0], 404)
        self.assertEqual(self.fetch("/review-media/../video-review.html")[0], 404)
        self.assertEqual(self.fetch("/assets/%2e%2e/%2e%2e/media")[0], 404)
        self.assertEqual(self.fetch("/.git/config")[0], 404)
        self.movie.write_bytes(b"replaced")
        self.assertEqual(self.fetch("/review-media/01.mp4")[0], 409)


if __name__ == "__main__":
    unittest.main()
