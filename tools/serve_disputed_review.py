"""Serve the local follow-up queue and keep user answers separate from the source review."""
import argparse
from contextlib import contextmanager
from datetime import datetime, timezone
from functools import partial
import hashlib
from http.server import ThreadingHTTPServer
import json
import mimetypes
import os
from pathlib import Path
import tempfile
import threading
from urllib.parse import unquote, urlsplit

from serve_video_review import REPO, ReviewHandler


DEFAULT_REPORT = REPO.parent / "outputs/动画审核二次复核-20261203"
APP_FILES = {"video-review.css", "disputed-review.css", "disputed-review.js"}


@contextmanager
def locked_file(path):
    """Serialize read/compare/replace even for two service processes using one answer file."""
    with path.open("a+b") as handle:
        if os.name == "nt":
            import msvcrt

            handle.seek(0)
            msvcrt.locking(handle.fileno(), msvcrt.LK_LOCK, 1)
            try:
                yield
            finally:
                handle.seek(0)
                msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)
        else:
            import fcntl

            fcntl.flock(handle.fileno(), fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(handle.fileno(), fcntl.LOCK_UN)


class Conflict(Exception):
    def __init__(self, message, answer=None):
        super().__init__(message)
        self.answer = answer


class AnswerStore:
    def __init__(self, root, answers=None):
        self.root = root.resolve()
        report_path = self.root / "复核结果.json"
        raw = report_path.read_bytes()
        self.report_hash = hashlib.sha256(raw).hexdigest()
        report = json.loads(raw)
        self.fps = report["fps"]
        self.items = {}
        for row in report["items"]:
            review = row["review"]
            if review["status"] == "possible":
                key = row["id"]
                if key in self.items:
                    raise ValueError(f"重复的动作编号 {key}")
                self.items[key] = dict(id=key, name=row["name"], length=row["length"],
                                       previewSha256=row["preview_sha256"], originalDecision=row["decision"],
                                       seconds=row["seconds"], frames=review["frames"],
                                       finding=review["finding"], scope=review["scope"])
        default_file = self.root / ("疑点复审答复-" + self.report_hash[:16] + ".json")
        self.answer_file = (answers or default_file).resolve()
        if self.answer_file in {report_path, self.root / "原始审核记录.json"}:
            raise ValueError("答复文件必须与原审核记录分开")
        self.lock_path = self.answer_file.with_name(self.answer_file.name + ".lock")
        self.mutex = threading.Lock()
        self.read_answers()  # Validate a prior receipt before accepting writes.

    def read_answers(self):
        try:
            raw = self.answer_file.read_bytes()
        except FileNotFoundError:
            return {}
        data = json.loads(raw)
        if not isinstance(data, dict) or data.get("version") != 1 or data.get("reportSha256") != self.report_hash:
            raise ValueError("答复文件与本轮报告不匹配")
        answers = data.get("answers")
        if not isinstance(answers, dict) or not set(answers).issubset(self.items):
            raise ValueError("答复文件含无效动作")
        for key, answer in answers.items():
            if not isinstance(answer, dict) or answer.get("id") != key:
                raise ValueError("已保存答复缺少对应动作")
            self.validate_answer(answer)
            if answer["revision"] < 1 or not isinstance(answer.get("updatedAt"), str):
                raise ValueError("已保存答复的版本或时间无效")
        return answers

    def snapshot(self, answers=None):
        if answers is None:
            answers = self.read_answers()
        return dict(version=1, reportSha256=self.report_hash, fps=self.fps, total=len(self.items),
                    completed=len(answers), currentId=next((i for i in self.items if i not in answers), None),
                    items=list(self.items.values()), answers=answers)

    def validate_answer(self, payload):
        key = payload.get("id")
        text = payload.get("text")
        frame = payload.get("frame")
        conclusion = payload.get("conclusion")
        revision = payload.get("revision")
        if not isinstance(key, str) or key not in self.items:
            raise ValueError("请选择本轮的疑点视频")
        if not isinstance(text, str) or not text.strip():
            raise ValueError("请先输入审核意见")
        if conclusion not in (None, "confirmed", "clear", "unsure"):
            raise ValueError("结论选项无效")
        if frame is not None and (type(frame) is not int or not 0 <= frame < self.items[key]["length"]):
            raise ValueError("定位帧超出本片范围")
        if type(revision) is not int or revision < 0:
            raise ValueError("答复版本无效")
        return dict(id=key, text=text.strip(), frame=frame, conclusion=conclusion, revision=revision)

    def save(self, payload):
        if not isinstance(payload, dict):
            raise ValueError("请输入一条答复")
        if payload.get("reportSha256") != self.report_hash:
            raise Conflict("报告版本已变化，请刷新后核对")
        record = self.validate_answer(payload)
        key = record["id"]
        self.answer_file.parent.mkdir(parents=True, exist_ok=True)
        with self.mutex, locked_file(self.lock_path):
            answers = self.read_answers()
            prior = answers.get(key)
            if record["revision"] != (prior["revision"] if prior else 0):
                raise Conflict("这条意见已在其他页面更新，请先核对最新内容", prior)
            record["revision"] += 1
            record["updatedAt"] = datetime.now(timezone.utc).isoformat(timespec="milliseconds")
            answers[key] = record
            receipt = dict(version=1, reportSha256=self.report_hash, answers=answers)
            temporary = None
            try:
                with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=self.answer_file.parent,
                                                 prefix=".answer-", suffix=".tmp", delete=False) as handle:
                    temporary = Path(handle.name)
                    json.dump(receipt, handle, ensure_ascii=False, indent=2)
                    handle.write("\n")
                    handle.flush()
                    os.fsync(handle.fileno())
                os.replace(temporary, self.answer_file)
            finally:
                if temporary is not None:
                    temporary.unlink(missing_ok=True)
            return self.snapshot(answers)


class DisputedHandler(ReviewHandler):
    def __init__(self, *args, repo, store, **kwargs):
        self.store = store
        super().__init__(*args, repo=repo, previews={}, availability=b"", **kwargs)

    def local_authority(self):
        port = self.server.server_port
        return self.headers.get("Host") in (f"127.0.0.1:{port}", f"localhost:{port}")

    def send_json(self, status, data, with_body=True):
        body = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if with_body:
            self.wfile.write(body)

    def static_path(self, route):
        if route in ("/", "/disputed-review.html"):
            return self.repo / "disputed-review.html"
        if route.startswith("/app/") and route[5:] in APP_FILES:
            return self.repo / "app" / route[5:]
        if route.startswith("/evidence/"):
            segments = route[len("/evidence/"):].split("/")
            if any(not s or s.startswith(".") or ":" in s or "\\" in s for s in segments):
                return None
            base = (self.store.root / "疑点素材").resolve()
            path = base.joinpath(*segments).resolve()
            if base in path.parents and path.suffix.lower() in {".json", ".mp4", ".jpg", ".jpeg", ".png", ".webp"}:
                return path
        return None

    def respond(self, with_body):
        try:
            if not self.local_authority():
                self.send_json(403, {"error": "请通过本机审核地址访问"}, with_body)
                return
            route = unquote(urlsplit(self.path).path)
            if route == "/api/session":
                self.send_json(200, self.store.snapshot(), with_body)
                return
            path = self.static_path(route)
            if not path or not path.is_file():
                self.send_json(404, {"error": "文件不存在"}, with_body)
                return
            content_type = "text/javascript" if path.suffix == ".js" else mimetypes.guess_type(str(path))[0]
            self.send_file(path, content_type or "application/octet-stream", with_body)
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            return
        except (ValueError, OSError):
            self.send_json(500, {"error": "无法读取本轮审核数据"}, with_body)

    def do_POST(self):
        if not self.local_authority() or self.headers.get("Origin") != "http://" + self.headers.get("Host", ""):
            self.send_json(403, {"error": "请从当前审核页面保存"})
            return
        if urlsplit(self.path).path != "/api/answers":
            self.send_json(404, {"error": "未知的保存地址"})
            return
        if self.headers.get_content_type() != "application/json":
            self.send_json(415, {"error": "请提交 JSON 数据"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 1_048_576:
                self.send_json(413, {"error": "答复长度超出范围"})
                return
            snapshot = self.store.save(json.loads(self.rfile.read(length)))
        except Conflict as error:
            self.send_json(409, {"error": str(error), "answer": error.answer})
            return
        except (ValueError, UnicodeError) as error:
            self.send_json(400, {"error": str(error)})
            return
        except OSError:
            self.send_json(500, {"error": "答复未写入磁盘，请重试"})
            return
        self.send_json(200, snapshot)


def make_server(repo, report_root, port, answers=None):
    store = AnswerStore(report_root, answers)
    handler = partial(DisputedHandler, repo=repo.resolve(), store=store)
    return ThreadingHTTPServer(("127.0.0.1", port), handler)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8767)
    parser.add_argument("--report-root", type=Path, default=DEFAULT_REPORT)
    parser.add_argument("--answers", type=Path, help="Optional separate answer file for an isolated review")
    args = parser.parse_args()
    try:
        server = make_server(REPO, args.report_root, args.port, args.answers)
    except (ValueError, OSError, KeyError, OverflowError) as error:
        parser.exit(2, str(error) + "\n")
    with server:
        print(f"疑点审核 http://127.0.0.1:{server.server_port}/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
