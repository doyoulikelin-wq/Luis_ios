"""Independently decode all four WebM planes and compare them against the bound atlas."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import subprocess
import sys

import av
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "character_video"))
from atlas import atlas_digest, iter_frames


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify(clip, row, root, catalog, movies, ffmpeg):
    if atlas_digest(clip) != row["atlas_sha256"] or clip["length"] != row["frames"]:
        raise ValueError(f"Media index mismatch for {clip['id']}")
    for spec in row["media"].values():
        path = (movies/spec["file"]).resolve()
        if movies not in path.parents or spec["sha256"] != digest(path) or spec["bytes"] != path.stat().st_size:
            raise ValueError(f"File digest mismatch: {path}")
    reference = hashlib.sha256()
    for _, rgba in iter_frames(clip, root, catalog):
        rgb = av.VideoFrame.from_ndarray(np.asarray(rgba.convert("RGB")), format="rgb24")
        reference.update(rgb.to_ndarray(format="yuv420p"))
        reference.update(rgba.getchannel("A").tobytes())
    path = movies/row["media"]["transparent"]["file"]
    cmd = [ffmpeg, "-v", "error", "-c:v", "libvpx-vp9", "-threads", "2", "-i", str(path), "-an",
           "-threads", "1", "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "yuva420p", "-"]
    with subprocess.Popen(cmd, stdout=subprocess.PIPE) as process:
        result = hashlib.file_digest(process.stdout, "sha256").hexdigest()
        if process.wait() or result != reference.hexdigest():
            raise ValueError(f"Decoded Y/U/V/alpha differs for {clip['id']}")
    return {"id":clip["id"], "frames":clip["length"], "native_yuva420p_sha256":result}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--catalog", type=Path, required=True)
    parser.add_argument("--index", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--workers", type=int, default=3)
    args = parser.parse_args()
    catalog = json.loads(args.catalog.read_bytes())
    index = json.loads(args.index.read_bytes())
    rows = {r["id"]:r for r in index["actions"]}
    if (not index["complete"] or index["catalog_sha256"] != digest(args.catalog)
            or len(rows) != len(index["actions"]) or set(rows) != {c["id"] for c in catalog["actions"]}):
        parser.error("Media index is stale, partial or duplicated")
    movies = args.index.parent.resolve()
    def check(clip):
        result = verify(clip, rows[clip["id"]], args.catalog.parent, catalog, movies, args.ffmpeg)
        print(clip["id"], flush=True)
        return result
    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        verified = list(pool.map(check, catalog["actions"]))
    report = {"catalog_sha256":index["catalog_sha256"], "index_sha256":digest(args.index), "actions":verified,
              "files":2*len(verified), "frames":sum(c["frames"] for c in verified)}
    args.out.parent.mkdir(parents=True, exist_ok=True)
    temp = args.out.with_suffix(".part")
    temp.write_text(json.dumps(report, ensure_ascii=False, indent=1)+"\n", encoding="utf8")
    temp.replace(args.out)


if __name__ == "__main__":
    main()
