"""Measure authenticated release previews in the two transition windows at their native size."""

import argparse
import hashlib
import json
from collections import Counter
from pathlib import Path

import cv2

from assess import WINDOW_END, assess
from landmarks import extract


HERE = Path(__file__).resolve().parent
CATALOG = HERE.parents[1] / "assets/catalog.json"


def read_clip(root, clip, whole=False):
    media = clip["media"]["preview"]
    paths = (root / media["path"], root / media["local"], root / "assets" / media["local"])
    path = next((p for p in paths if p.is_file()), None)
    if path is None:
        raise FileNotFoundError(f"Missing preview for {clip['id']} under {root}")
    with path.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != media["sha256"]:
            raise ValueError(f"Preview digest mismatch: {path}")
    video = cv2.VideoCapture(str(path))
    if not video.isOpened():
        raise ValueError(f"Cannot open {path}")
    rows = {}
    try:
        for i in range(clip["length"]):
            ok, frame = video.read()
            if not ok or frame.shape[:2] != (360, 640):
                raise ValueError(f"Missing or incorrectly sized frame {i} of {path}")
            if whole or i < WINDOW_END or i >= clip["length"] - WINDOW_END:
                rows[i] = extract(frame)
        if video.grab():
            raise ValueError(f"Unexpected frames beyond catalog length for {path}")
    finally:
        video.release()
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--release", type=Path, required=True)
    parser.add_argument("--catalog", type=Path, default=CATALOG)
    parser.add_argument("--ids", nargs="+", help="Default: all actions except idle")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    catalog = json.loads(args.catalog.read_bytes())
    if (catalog["width"], catalog["height"], catalog["fps"]) != (640, 360, 24):
        parser.error("This character-specific calibration requires the 640x360, 24 fps release")
    clips = {c["id"]: c for c in catalog["actions"]}
    idle_clip = clips[catalog["idleId"]]
    ids = args.ids or [i for i in clips if i != idle_clip["id"]]
    if set(ids) - clips.keys() or idle_clip["id"] in ids:
        parser.error("--ids must contain action IDs from the catalog, excluding idle")
    cv2.setNumThreads(1)
    idle = read_clip(args.release, idle_clip, whole=True)
    results = {}
    for ident in ids:
        clip = clips[ident]
        measured = read_clip(args.release, clip)
        result = assess(measured, clip["length"], idle, clip["entry"], clip["resume"])
        results[ident] = {"name": clip["name"], "preview_sha256": clip["media"]["preview"]["sha256"],
                          **result}
    report = {"benchmark": "dpsk-shape-handoffs-v1", "fps": catalog["fps"],
              "idle_sha256": idle_clip["media"]["preview"]["sha256"], "actions": results}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf8")
    print(dict(Counter(row["signal"] for row in results.values())))


if __name__ == "__main__":
    main()
