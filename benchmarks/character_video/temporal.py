"""Whole-clip candidate mining. This does not award a visual-quality pass."""

import argparse
import hashlib
import json
from pathlib import Path

import numpy as np
from PIL import Image

from atlas import atlas_digest, iter_frames, resolve_root

HERE = Path(__file__).resolve().parent
SPEC = HERE / "temporal-spec.json"
DEFAULT_CATALOG = HERE.parents[1] / "assets/catalog.json"


def pulse(before, current, after, spec):
    # Arrays contain linear combinations of two 8-bit *display* lumas on black
    # and white, not scene-linear radiance. Either backing may reveal a flash.
    a = spec["pulse_min_excursion_8bit"]
    b = spec["pulse_max_neighbor_difference_8bit"]
    mask = np.any(
        (np.abs(current - before) >= a)
        & (np.abs(current - after) >= a)
        & (np.abs(before - after) <= b),
        axis=0,
    )
    side = spec["tile_size_px"]
    h, w = mask.shape
    padded = np.pad(mask, ((0, -h % side), (0, -w % side)))
    blocks = padded.reshape(
        padded.shape[0] // side, side, padded.shape[1] // side, side
    ).sum(axis=(1, 3))
    y, x = np.unravel_index(blocks.argmax(), blocks.shape)
    count = int(blocks[y, x])
    if count < spec["min_pulse_pixels_per_tile"]:
        return None
    return int(x) * side, int(y) * side, count


def scan(clip, root, catalog, spec):
    side = spec["tile_size_px"]
    pages = clip["pages"]
    # A fixed grid for every frame. Outside the union of decoded page extents
    # both backings are constant, so this lossless scan optimization omits no event.
    left = min(p["x"] for p in pages) // side * side
    top = min(p["y"] for p in pages) // side * side
    right = max(p["x"] + p["w"] for p in pages)
    bottom = max(p["y"] + p["h"] for p in pages)
    roi = (left, top, right, bottom)
    zero = Image.new("L", (right - left, bottom - top))
    previous_hash = None
    run_start = 0
    duplicate_runs = []
    flashes = []
    before = current = None
    measured = 0

    def finish_run(stop):
        if stop - run_start >= spec["min_identical_run_frames"]:
            duplicate_runs.append([run_start, stop - 1])

    for i, full in iter_frames(clip, root, catalog):
        frame = full.crop(roi)
        # Premultiplication suppresses meaningless color in fully transparent pixels.
        digest = hashlib.blake2b(
            frame.convert("RGBa").tobytes(), digest_size=16
        ).digest()
        if digest != previous_hash:
            finish_run(i)
            run_start = i
        previous_hash = digest
        alpha = frame.getchannel("A")
        black = np.asarray(
            Image.composite(frame.convert("L"), zero, alpha), dtype=np.int16
        )
        white = black + 255 - np.asarray(alpha, dtype=np.int16)
        after = np.stack((black, white))
        if before is not None:
            candidate = pulse(before, current, after, spec)
            if candidate:
                x, y, n = candidate
                flashes.append(
                    {"frame": i - 1, "peak_tile_xy": [x + left, y + top], "pixels": n}
                )
        before, current = current, after
        measured += 1
    finish_run(measured)
    if measured != clip["length"]:
        raise ValueError("Partial frame stream")
    return {
        "id": clip["id"],
        "name": clip["name"],
        "atlas_digest": atlas_digest(clip),
        "frames_decoded": measured,
        "three_frame_windows": max(measured - 2, 0),
        "identical_runs_inclusive": duplicate_runs,
        "pulse_candidates": flashes,
        "status": "review_required" if duplicate_runs or flashes else "no_candidate",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, type=Path)
    parser.add_argument("--catalog", type=Path, default=DEFAULT_CATALOG)
    parser.add_argument("--ids", nargs="+", help="Default: all IDs in the catalog")
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    catalog_bytes = args.catalog.read_bytes().replace(b"\r\n", b"\n")
    catalog = json.loads(catalog_bytes)
    spec_bytes = SPEC.read_bytes().replace(b"\r\n", b"\n")
    spec = json.loads(spec_bytes)
    root = resolve_root(args.root)
    requested = {str(int(i)).zfill(2) for i in args.ids} if args.ids else None
    rows = catalog["actions"]
    if requested is not None:
        missing = requested - {row["id"] for row in rows}
        if missing:
            parser.error("Unknown IDs: " + ", ".join(sorted(missing)))
        rows = [r for r in rows if r["id"] in requested]
    report = {
        "version": spec["version"],
        "fps": catalog["fps"],
        "catalog_sha256_lf": hashlib.sha256(catalog_bytes).hexdigest(),
        "spec_sha256": hashlib.sha256(spec_bytes).hexdigest(),
        "items": [],
    }
    for clip in rows:
        try:
            record = scan(clip, root, catalog, spec)
        except (OSError, ValueError, KeyError, TypeError) as error:
            record = {"id": clip["id"], "status": "input_error", "reason": str(error)}
        report["items"].append(record)
    statuses = [r["status"] for r in report["items"]]
    report["summary"] = {
        s: statuses.count(s) for s in ("no_candidate", "review_required", "input_error")
    }
    report["frames_decoded"] = sum(r.get("frames_decoded", 0) for r in report["items"])
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf8"
    )
    print(report["frames_decoded"], report["summary"])
    return 2 if "input_error" in statuses else 0


if __name__ == "__main__":
    raise SystemExit(main())
