import concurrent.futures
from http.client import HTTPConnection
import json
from pathlib import Path
import sys
import tempfile
from threading import Thread
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from serve_disputed_review import AnswerStore, make_server


class DisputedServerTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        (self.repo / "disputed-review.html").write_text("test page")
        self.evidence = self.root / "疑点素材"
        self.evidence.mkdir()
        (self.evidence / "test.mp4").write_bytes(b"0123456789")
        self.source = self.root / "复核结果.json"
        rows = []
        for key, status, original in [("17","possible","issue"),("19","confirmed","issue"),("70","possible","ok")]:
            rows.append(dict(id=key, name=key, length=130, preview_sha256=key*32, decision=original,
                             seconds=[.5] if original == "issue" else [],
                             review=dict(status=status, frames=[12,16], finding="可见现象", scope="观察范围")))
        self.source.write_text(json.dumps({"fps":24,"items":rows}, ensure_ascii=False), encoding="utf8")
        self.source_bytes = self.source.read_bytes()
        self.answers = self.root / "隔离答复.json"
        server = make_server(self.repo, self.root, 0, self.answers)
        self.port = server.server_port
        self.addCleanup(server.server_close)
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval":.01}, daemon=True)
        thread.start()
        self.addCleanup(thread.join)
        self.addCleanup(server.shutdown)
        self.hash = self.request("GET", "/api/session")[1]["reportSha256"]

    def request(self, method, url, payload=None, headers=None):
        client = HTTPConnection("127.0.0.1", self.port, timeout=4)
        headers = dict(headers or {})
        data = json.dumps(payload).encode("utf8") if payload is not None else None
        if data:
            headers.setdefault("Origin", f"http://127.0.0.1:{self.port}")
            headers.setdefault("Content-Type", "application/json")
        try:
            client.request(method, url, data, headers)
            resp = client.getresponse()
            body = resp.read()
            return resp.status, json.loads(body) if resp.getheader("Content-Type","").startswith("application/json") else body
        finally:
            client.close()

    def post(self, id="17", rev=0, **changes):
        values = dict(id=id, revision=rev, text="袖口轮廓重叠", reportSha256=self.hash, frame=18)
        values.update(changes)
        return self.request("POST", "/api/answers", values)

    def test_complete_resume_and_preserve_sources(self):
        status, blank = self.request("GET", "/api/session")
        self.assertEqual((status, [r["id"] for r in blank["items"]], blank["currentId"]), (200, ["17","70"], "17"))
        self.assertFalse(self.answers.exists())
        _, saved = self.post(conclusion="confirmed")
        self.assertEqual((saved["currentId"], saved["answers"]["17"]["revision"]), ("70",1))
        self.assertEqual(self.post(id="19")[0], 400)
        self.assertEqual(self.post(id="70", frame=None, conclusion="unsure")[1]["currentId"], None)
        _, revised = self.post(rev=1,text="再次核对，腰带线重复。")
        self.assertEqual(revised["answers"]["17"]["revision"], 2)
        self.assertEqual(revised["completed"], 2)
        self.assertEqual(AnswerStore(self.root, self.answers).snapshot(), revised)
        self.assertEqual(self.source.read_bytes(), self.source_bytes)

    def test_concurrent_revisions_do_not_overwrite_other_rows(self):
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            results = list(pool.map(lambda n: self.post(text=str(n)), range(2)))
        self.assertEqual(sorted(code for code,_ in results), [200,409])
        conflict = next(data for code,data in results if code==409)
        self.assertEqual(conflict["answer"]["revision"],1)
        self.assertEqual(self.post(id="70")[0],200)
        self.assertEqual(self.post(rev=1,reportSha256="stale")[0],409)
        for change in [dict(text="  "),dict(frame=130),dict(frame=-1),dict(frame=False),
                       dict(revision=True),dict(conclusion="invalid")]:
            self.assertEqual(self.post(rev=1, **change)[0],400)
        self.assertEqual(self.request("GET", "/api/session")[1]["completed"],2)

    def test_evidence_ranges_and_same_origin(self):
        self.assertEqual(self.request("GET","/"),(200,b"test page"))
        status, blob = self.request("GET","/evidence/test.mp4",headers={"Range":"bytes=2-5"})
        self.assertEqual((status,blob),(206,b"2345"))
        self.assertEqual(self.request("GET","/evidence/%2e%2e/private.json")[0],404)
        self.assertEqual(self.request("GET","/api/session",headers={"Host":"external.invalid"})[0],403)
        for headers in [{"Origin":"https://external.invalid"}, {"Origin":"null"}]:
            self.assertEqual(self.request("POST","/api/answers",{},headers)[0],403)
        self.assertEqual(self.request("POST","/api/answers",{},{"Content-Type":"text/plain"})[0],415)
        self.assertFalse(self.answers.exists())


if __name__ == "__main__":
    unittest.main()
