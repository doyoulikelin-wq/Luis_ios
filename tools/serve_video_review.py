"""Serve the review page and seekable, catalog-verified preview videos on localhost."""

import argparse
from dataclasses import dataclass
from functools import partial
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import mimetypes
import os
from pathlib import Path
import re
from urllib.parse import unquote, urlsplit


REPO = Path(__file__).resolve().parents[1]
CHUNK = 256 * 1024


@dataclass
class Preview:
    path: Path
    size: int
    mtime_ns: int
    sha256: str


def preview_roots(repo, supplied):
    if supplied is not None:
        supplied = supplied.resolve()
        if not supplied.is_dir():
            raise ValueError(f"素材目录不存在: {supplied}")
        return [supplied, supplied / "assets"]
    return [repo / "assets", repo.parent / "大肥鱼道长" / "H3余下全部"]


def verified_previews(catalog, roots):
    previews = {}
    for action in catalog["actions"]:
        spec = action["media"]["preview"]
        for root in roots:
            base = root.resolve()
            for relative in (spec["local"], spec["path"]):
                file = (base / relative).resolve()
                if base not in file.parents or not file.is_file():
                    continue
                with file.open("rb") as stream:
                    stat = os.fstat(stream.fileno())
                    if stat.st_size != spec["bytes"]:
                        continue
                    digest = hashlib.file_digest(stream, "sha256").hexdigest()
                if digest == spec["sha256"]:
                    previews[action["id"]] = Preview(file, stat.st_size, stat.st_mtime_ns, digest)
                    break
            if action["id"] in previews:
                break
    return previews


def byte_range(header, size):
    """Return an inclusive start/end for a single HTTP byte range."""
    match = re.fullmatch(r"bytes=(\d*)-(\d*)", header.strip(), re.ASCII | re.IGNORECASE)
    if not match or not size:
        raise ValueError("Unsupported byte range")
    first, last = match.groups()
    if first:
        start = int(first)
        end = min(int(last), size - 1) if last else size - 1
        if start > end:
            raise ValueError("Range outside the file")
        return start, end
    if not last or int(last) == 0:
        raise ValueError("Empty byte range")
    return max(0, size - int(last)), size - 1


class ReviewHandler(BaseHTTPRequestHandler):
    def __init__(self, *args, repo, previews, availability, home="video-review.html", **kwargs):
        self.repo = repo
        self.previews = previews
        self.availability = availability
        self.home = home
        super().__init__(*args, **kwargs)

    def do_HEAD(self):
        self.respond(False)

    def do_GET(self):
        self.respond(True)

    def respond(self, with_body):
        try:
            route = unquote(urlsplit(self.path).path)
            if route == "/review-media/available.json":
                self.send_response(200)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(self.availability)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                if with_body:
                    self.wfile.write(self.availability)
                return
            if route.startswith("/review-media/"):
                match = re.fullmatch(r"/review-media/([0-9]+)\.mp4", route)
                video = self.previews.get(match[1]) if match else None
                if not video:
                    self.send_error(404)
                    return
                self.send_file(video.path, "video/mp4", with_body, video)
                return
            parts = route.removeprefix("/").split("/") if route != "/" else [self.home]
            public = (len(parts) == 1 and parts[0].endswith(".html")) or parts[0] in {"app", "assets", "data", "docs"}
            if not public or any(not p or p.startswith(".") or "\\" in p or ":" in p for p in parts):
                self.send_error(404)
                return
            path = self.repo.joinpath(*parts).resolve()
            if self.repo not in path.parents or not path.is_file():
                self.send_error(404)
                return
            content_type = mimetypes.guess_type(str(path))[0] or "application/octet-stream"
            if path.suffix == ".js":
                content_type = "text/javascript"
            self.send_file(path, content_type, with_body)
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            # Browsers cancel a media request when seeking or advancing to the next clip.
            return
        except (OSError, ValueError):
            self.send_error(404)

    def send_file(self, path, content_type, with_body, video=None):
        with path.open("rb") as stream:
            stat = os.fstat(stream.fileno())
            size = stat.st_size
            if video and (size != video.size or stat.st_mtime_ns != video.mtime_ns):
                self.send_error(409, "Preview changed since verification; restart the review server")
                return
            etag = f'"{video.sha256}"' if video else None
            range_header = self.headers.get("Range")
            if "If-Range" in self.headers and self.headers["If-Range"] != etag:
                range_header = None
            start, end = 0, size - 1
            if range_header is not None:
                try:
                    start, end = byte_range(range_header, size)
                except ValueError:
                    self.send_response(416)
                    self.send_header("Content-Range", f"bytes */{size}")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
            self.send_response(206 if range_header is not None else 200)
            self.send_header("Content-Type", content_type)
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(end - start + 1))
            self.send_header("Cache-Control", "no-cache")
            if etag:
                self.send_header("ETag", etag)
            if range_header is not None:
                self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
            self.end_headers()
            if with_body:
                stream.seek(start)
                remaining = end - start + 1
                while remaining:
                    block = stream.read(min(CHUNK, remaining))
                    if not block:
                        break
                    self.wfile.write(block)
                    remaining -= len(block)


def make_server(repo, catalog, previews, port, home="video-review.html"):
    availability = json.dumps(
        {"version": 1, "archiveSha256": catalog["archive"]["sha256"],
         "total": len(catalog["actions"]), "available": list(previews)}
    ).encode("utf-8")
    handler = partial(ReviewHandler, repo=repo.resolve(), availability=availability, previews=previews, home=home)
    return ThreadingHTTPServer(("127.0.0.1", port), handler)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--assets", type=Path, help="Full unpacked archive or installed assets directory")
    parser.add_argument("--site-root", type=Path, help="启动独立发行版中的问答、动作索引与审核页面")
    args = parser.parse_args()
    try:
        repo = args.site_root.resolve() if args.site_root else REPO
        catalog = json.loads((repo / "assets/catalog.json").read_bytes())
        previews = verified_previews(catalog, preview_roots(repo, args.assets))
        home = "index.html" if args.site_root else "video-review.html"
        server = make_server(repo, catalog, previews, args.port, home)
    except (OSError, ValueError, OverflowError) as error:
        parser.exit(2, f"{error}\n")
    print(f"http://127.0.0.1:{server.server_port}/{home} "
          f"· 已验证视频 {len(previews)}/{len(catalog['actions'])}", flush=True)
    with server:
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
