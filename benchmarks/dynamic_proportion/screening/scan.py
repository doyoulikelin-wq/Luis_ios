"""Independent full-atlas diagnostic relative to the historical look-around idle."""

import argparse
import hashlib
import json
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from functools import partial

import cv2
import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE.parents[1] / "character_video"))
sys.path.insert(0, str(HERE.parents[1] / "character_shape"))
from atlas import atlas_digest, iter_frames, resolve_root
from build_candidates import load_reference, sequence_sha
from landmarks import extract
from score import CONTRACT
from summary import write_summary


FACE_FIELDS = ("w", "h", "cheek", "good", "eye", "head_off", "chin_off", "roll",
               "crown", "chin")
BACKGROUND = (241, 228, 206)


def measure(image):
    alpha = image.getchannel("A")
    composed = Image.new("RGB", image.size, BACKGROUND)
    composed.paste(image, mask=alpha)
    face = extract(cv2.cvtColor(np.asarray(composed), cv2.COLOR_RGB2BGR))
    if face:
        face = {key: face[key] for key in FACE_FIELDS}
    # This diagnostic silhouette cue is approximate to two pixels. Props may
    # change the connected component, so it never supplies a face measurement.
    mask = (np.asarray(alpha)[::2, ::2] >= 128).astype(np.uint8)
    count, _, stats, _ = cv2.connectedComponentsWithStats(mask)
    body = None
    if count > 1:
        largest = stats[1:][np.argmax(stats[1:, cv2.CC_STAT_AREA])]
        body = [2 * int(largest[cv2.CC_STAT_WIDTH]), 2 * int(largest[cv2.CC_STAT_HEIGHT])]
    return {"face": face, "visible_body_px": body}


def scan_clip(clip, catalog, root, output):
    cv2.setNumThreads(1)
    rows = []
    for index, image in iter_frames(clip, root, catalog):
        row = measure(image)
        if clip["id"] == catalog["idleId"] or index < 8 or index >= clip["length"] - 8:
            row["rgba_sha256"] = hashlib.sha256(image.tobytes()).hexdigest()
        rows.append(row)
    if len(rows) != clip["length"]:
        raise ValueError(f"Catalog duration disagrees with the decoded frames for {clip['id']}")
    data = dict(id=clip["id"], name=clip["name"], atlas_sha256=atlas_digest(clip),
                entry=clip["entry"], resume=clip["resume"], frames=rows)
    path = output / "raw" / (clip["id"] + ".json")
    path.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")), encoding="utf8")
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--catalog", required=True, type=Path)
    parser.add_argument("--atlas", required=True, type=Path)
    parser.add_argument("--old-idle-rgba", required=True, type=Path,
                        help="Authenticated 120-frame historical sequence as RGBA raw, NPY or NPZ (key rgba)")
    parser.add_argument("--out", required=True, type=Path, help="Directory for reports and frame traces")
    parser.add_argument("--workers", type=int, default=4)
    args = parser.parse_args()
    if args.workers < 1:
        parser.error("--workers must be positive")
    catalog = json.loads(args.catalog.read_bytes())
    if (catalog["width"], catalog["height"], catalog["fps"]) != (640, 360, 24):
        parser.error("The look-around diagnostics were calibrated for this 640x360, 24 fps character")
    root = resolve_root(args.atlas)
    old = load_reference(args.old_idle_rgba)
    digest = sequence_sha(old)
    if digest != CONTRACT["rgba_sha256"]["idle"]:
        raise ValueError("Decoded reference pixels differ from the historical look-around idle")
    output = args.out.resolve()
    (output / "raw").mkdir(parents=True, exist_ok=True)
    reference = [measure(Image.fromarray(frame)) for frame in old]
    payload = {"decoded_rgba_sha256": digest, "frames": reference}
    (output / "reference.json").write_text(json.dumps(payload, separators=(",", ":")), encoding="utf8")
    scan = partial(scan_clip, catalog=catalog, root=root, output=output)
    with ProcessPoolExecutor(max_workers=args.workers) as pool:
        for _ in pool.map(scan, catalog["actions"]):
            pass
    summary = write_summary(catalog, reference, output, digest)
    print(json.dumps(summary, ensure_ascii=False))


if __name__ == "__main__":
    main()
