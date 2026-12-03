"""Serve the candidate atlases alongside the original actions on a shared live idle."""
import argparse
from functools import partial
import hashlib
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import re
import sys
import threading
from urllib.parse import urlsplit

from serve_video_review import Preview, REPO, ReviewHandler
sys.path.insert(0, str(REPO / "benchmarks/character_video"))
from atlas import atlas_digest


WEB = Path(__file__).with_name("proportion_review")
FILES = {"/": ("index.html", "text/html; charset=utf-8"),
         "/player.js": ("player.js", "text/javascript; charset=utf-8"),
         "/screen.css": ("screen.css", "text/css; charset=utf-8")}


class AtlasReview:
    def __init__(self, candidate, original, original_catalog, report=None):
        self.candidate = candidate.resolve()
        self.report = report
        self.files = {}
        self.verified = {}
        library, after = self.read_library(self.candidate, self.candidate / "catalog.json")
        old_library, before = self.read_library(original.resolve(), original_catalog)
        geometry = ("width", "height", "fps")
        if any(library[k] != old_library[k] for k in geometry):
            raise ValueError("两个版本的原生画布或帧率不一致")
        idle_id = library["idleId"]
        self.idle = after[idle_id]
        if self.idle["length"] <= 60:
            raise ValueError("候选待机缺少反事实对照所需的 F60")
        self.timeline = {k: library[k] for k in geometry}
        self.actions = {}
        for ident, clip in after.items():
            if ident == idle_id:
                continue
            if ident not in before:
                raise ValueError(f"发行目录缺少动作 {ident}")
            if not all(type(clip[k]) is int and 0 <= clip[k] < self.idle["length"]
                       for k in ("entry", "resume")):
                raise ValueError(f"动作 {ident} 的待机相位不在母片范围内")
            self.actions[ident] = {"id": ident, "name": clip["name"], "original": before[ident], "candidate": clip}
        if not self.actions:
            raise ValueError("候选目录尚无可对照的动作")

    def read_library(self, root, catalog_file):
        library = json.loads(catalog_file.read_bytes())
        clips = {}
        for clip in library["actions"]:
            ident = clip["id"]
            if ident in clips or not isinstance(ident, str) or not re.fullmatch(r"[0-9]+", ident):
                raise ValueError(f"重复或无效的动作编号 {ident}")
            desc = {k: clip[k] for k in ("name", "length", "entry", "resume")}
            desc["sha256"] = atlas_digest(clip)
            page_size = library["pageSize"]
            if len(clip["pages"]) != (clip["length"] + page_size - 1) // page_size:
                raise ValueError(f"动作 {ident} 的图集页数与时长不符")
            desc.update(pageSize=page_size, cols=library["cols"], pages=[])
            for page in clip["pages"]:
                digest = page["sha256"]
                if not re.fullmatch("[0-9a-f]{64}", digest):
                    raise ValueError(f"动作 {ident} 的图集指纹无效")
                file = (root / page["file"]).resolve()
                if root not in file.parents:
                    raise ValueError(f"动作 {ident} 的图集路径无效")
                paths = self.files.setdefault(digest, [])
                if file not in paths:
                    paths.append(file)
                desc["pages"].append({k: page[k] for k in ("sha256", "x", "y", "w", "h")})
            clips[ident] = desc
        return library, clips

    def page(self, digest):
        for file in self.files.get(digest, []):
            if not file.is_file():
                continue
            st = file.stat()
            key = (digest, file, st.st_size, st.st_mtime_ns)
            if key not in self.verified:
                with file.open("rb") as reader:
                    actual = hashlib.file_digest(reader, "sha256").hexdigest()
                if actual != digest:
                    raise ValueError(f"图集页已改变，请重新生成候选目录: {file.name}")
                self.verified[key] = Preview(file, st.st_size, st.st_mtime_ns, digest)
            return self.verified[key]
        raise FileNotFoundError("素材目录未包含所选图集页")

    def snapshot(self):
        result = dict(self.timeline, idle=self.idle, actions=list(self.actions.values()),
                      reviewIds=[], reportReady=False)
        if self.report and self.report.is_file():
            report = json.loads(self.report.read_bytes())
            rows = {str(row["id"]).zfill(2): row for row in report["items"]}
            result["actions"] = []
            for ident, clip in self.actions.items():
                row = rows.get(ident, {})
                status = row.get("status")
                if report.get("scope") == "full" or "candidate_sha256" in row:
                    if row.get("candidate_sha256") != clip["candidate"]["sha256"]:
                        status = "stale"
                result["actions"].append(dict(clip, status=status))
                if status in {"review", "failed", "insufficient", "stale"}:
                    result["reviewIds"].append(ident)
            result["reportReady"] = True
        return result


class Handler(ReviewHandler):
    def __init__(self, *args, library, **kwargs):
        self.library = library
        super().__init__(*args, repo=REPO, previews={}, availability=b"", **kwargs)

    def respond(self, with_body):
        try:
            route = urlsplit(self.path).path
            if route in FILES:
                file, mime = FILES[route]
                self.send_file(WEB / file, mime, with_body)
            elif route == "/api/library":
                data = json.dumps(self.library.snapshot(), ensure_ascii=False, separators=(",", ":")).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                if with_body:
                    self.wfile.write(data)
            elif match := re.fullmatch(r"/atlas/([0-9a-f]{64})\.webp", route):
                page = self.library.page(match[1])
                self.send_file(page.path, "image/webp", with_body, page)
            else:
                self.send_error(404)
        except (BrokenPipeError, ConnectionAbortedError, ConnectionResetError):
            pass
        except FileNotFoundError:
            self.send_error(404)
        except (ValueError, KeyError):
            self.send_error(409, "Invalid catalog, report or atlas digest")


class PublishedCatalog:
    def __init__(self, candidate, original, original_catalog, report):
        self.path = candidate / "catalog.json"
        self.args = candidate, original, original_catalog, report
        self.lock = threading.Lock()
        self.version = None
        self.active = None
        self.reload()

    def reload(self):
        with self.lock:
            stat = self.path.stat()
            version = stat.st_mtime_ns, stat.st_size
            if self.version != version:
                self.active = AtlasReview(*self.args)
                self.version = version
            return self.active

    def snapshot(self):
        return self.reload().snapshot()

    def page(self, digest):
        return self.active.page(digest)


def make_server(library, port):
    return ThreadingHTTPServer(("127.0.0.1", port), partial(Handler, library=library))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate", type=Path, required=True, help="含 catalog.json 和 frames 的候选目录")
    parser.add_argument("--original", type=Path, required=True, help="原资产目录，或其中的连续播放目录")
    parser.add_argument("--original-catalog", type=Path, default=REPO / "benchmarks/sources/catalog-v1.json")
    parser.add_argument("--report", type=Path, help="含 items 数组及逐项 status 的 benchmark-report.json")
    parser.add_argument("--port", type=int, default=8768)
    args = parser.parse_args()
    original = args.original
    if not (original / "frames").is_dir() and (original / "连续播放/frames").is_dir():
        original = original / "连续播放"
    report = args.report or args.candidate.parent / "benchmark-report.json"
    try:
        library = PublishedCatalog(args.candidate, original, args.original_catalog, report)
        server = make_server(library, args.port)
    except (KeyError, ValueError, OSError) as error:
        parser.exit(2, f"{error}\n")
    print(f"http://127.0.0.1:{server.server_port}/  共 {len(library.active.actions)} 个动作", flush=True)
    with server:
        server.serve_forever()


if __name__ == "__main__":
    main()
