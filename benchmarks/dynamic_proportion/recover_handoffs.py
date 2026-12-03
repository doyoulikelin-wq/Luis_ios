"""Freeze approved interpolation frames, or recover a byte-exact edition from them and native drawings."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import io
import json
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

import numpy as np
from PIL import Image

from build_candidates import (HERE, atlas_digest, get_frames, load_reference, publish_clip,
                              resolve_root, save_json, sequence_sha, sha)


def indices(receipt):
    if receipt["id"] in ("01", "17"):
        return []
    core = receipt["protected_core"]
    start = receipt["entry_guard"]["frames"]
    end = receipt["clip"]["length"] - receipt["exit_guard"]["frames"]
    return list(range(start, core["candidate_first"])) + list(range(core["candidate_last"]+1, end))


def encode_patch(clip, catalog, root):
    receipt = json.loads((root/"audit"/(clip["id"]+".json")).read_bytes())
    if receipt["clip"] != clip:
        raise ValueError(f"Stale receipt for {clip['id']}")
    positions = indices(receipt)
    if not positions:
        return receipt, None, None
    frames = get_frames(clip, root, catalog)
    if sequence_sha(frames) != receipt["verified_rgba_sha256"]:
        raise ValueError(f"Unapproved frame sequence for {clip['id']}")
    kept = frames[positions]
    y, x = np.where(np.any(kept, axis=(0,3)))
    x0, y0, x1, y1 = int(x.min()), int(y.min()), int(x.max()+1), int(y.max()+1)
    w, h = x1-x0, y1-y0
    grid = Image.new("RGBA", (4*w, ((len(kept)+3)//4)*h))
    for n, frame in enumerate(kept):
        grid.paste(Image.fromarray(frame[y0:y1,x0:x1]), ((n%4)*w,(n//4)*h))
    data = io.BytesIO()
    grid.save(data, format="WEBP", lossless=True, exact=True, method=1)
    return receipt, {"xywh":[x0,y0,w,h], "indices":positions, "rgba_sha256":sequence_sha(kept)}, data.getvalue()


def freeze(args):
    root = args.catalog.parent
    catalog = json.loads(args.catalog.read_bytes())
    if not catalog["complete"]:
        raise ValueError("Incomplete selection")
    args.pack.parent.mkdir(parents=True, exist_ok=True)
    tmp = args.pack.with_suffix(".part")
    summary = {"format":1, "catalog_sha256":sha(args.catalog), "actions":{}}
    with ZipFile(tmp, "w") as archive, ThreadPoolExecutor(max_workers=args.workers) as pool:
        archive.writestr("catalog.json", args.catalog.read_bytes(), compress_type=ZIP_DEFLATED)
        for receipt, metadata, data in pool.map(lambda c: encode_patch(c,catalog,root), catalog["actions"]):
            ident = receipt["id"]
            if data is not None:
                archive.writestr(f"patches/{ident}.webp", data)
            summary["actions"][ident] = {"receipt":receipt, "patch":metadata}
        archive.writestr("manifest.json", json.dumps(summary, ensure_ascii=False).encode(), compress_type=ZIP_DEFLATED)
    tmp.replace(args.pack)


def restore(args):
    original = json.loads(args.source_catalog.read_bytes())
    source = resolve_root(args.source_atlas)
    destination = args.out.resolve()
    if source == destination or source in destination.parents or destination in source.parents:
        raise ValueError("Use a separate output directory")
    if destination.exists() and any(destination.iterdir()):
        raise ValueError("Exact recovery requires an empty output directory")
    with ZipFile(args.pack) as archive:
        expected_catalog = archive.read("catalog.json")
        selection = json.loads(expected_catalog)
        summary = json.loads(archive.read("manifest.json"))
    if (summary["format"] != 1 or hashlib.sha256(expected_catalog).hexdigest() != summary["catalog_sha256"]
            or [c["id"] for c in original["actions"]] != [c["id"] for c in selection["actions"]]):
        raise ValueError("Invalid checkpoint or source catalog")
    idle, old17, accepted17 = [load_reference(args.references/name) for name in
                               ("idle.npz","historical17.npz","approved17.npz")]
    contract = json.loads((HERE/"contract-v2.json").read_bytes())
    for role, frames in (("idle",idle),("historical17",old17),("approved17",accepted17)):
        if sequence_sha(frames) != contract["rgba_sha256"][role]:
            raise ValueError(f"Unrecognized {role} input")
    def recover(pair):
        source_clip, target = pair
        ident = target["id"]
        spec = summary["actions"][ident]
        receipt, patch = spec["receipt"], spec["patch"]
        if receipt["clip"] != target or receipt["source_sha256"] != atlas_digest(source_clip):
            raise ValueError(f"Wrong source catalog for {ident}")
        core = receipt["protected_core"]
        frames = idle if ident == "01" else accepted17 if ident == "17" else get_frames(source_clip, source, original)
        native = old17 if ident == "17" else frames
        lo, hi = core["candidate_first"], core["candidate_last"]
        if sequence_sha(native[lo:hi+1]) != core["sha256_rgba"]:
            raise ValueError(f"Native protected core differs for {ident}")
        if patch is not None:
            positions = indices(receipt)
            if patch["indices"] != positions:
                raise ValueError(f"Checkpoint includes non-interpolation frames for {ident}")
            eg, xg = receipt["entry_guard"]["frames"], receipt["exit_guard"]["frames"]
            for i in range(eg):
                frames[i] = idle[(target["entry"]+i)%len(idle)]
            for i in range(xg):
                frames[len(frames)-xg+i] = idle[(target["resume"]-xg+i)%len(idle)]
            x,y,w,h = patch["xywh"]
            with ZipFile(args.pack) as archive, Image.open(io.BytesIO(archive.read(f"patches/{ident}.webp"))) as sheet:
                tiles = np.asarray(sheet.convert("RGBA"))
                for n, index in enumerate(positions):
                    col, row = (n%4)*w, (n//4)*h
                    frames[index].fill(0)
                    frames[index,y:y+h,x:x+w] = tiles[row:row+h,col:col+w]
            if sequence_sha(frames[positions]) != patch["rgba_sha256"]:
                raise ValueError(f"Damaged interpolation checkpoint for {ident}")
        restored, digest = publish_clip(source_clip, frames, core, source, destination, original,
                                       target["entry"], target["resume"], receipt["config"]["phase_plan"])
        if restored != target or digest != receipt["verified_rgba_sha256"]:
            raise ValueError(f"Recovered catalog page or pixel digest differs for {ident}")
        save_json(destination/"audit"/(ident+".json"), receipt)
        return {"id":ident, "checkpoint_frames":len(indices(receipt)), "rgba_sha256":digest}
    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        results = list(pool.map(recover, zip(original["actions"],selection["actions"], strict=True)))
    part = destination/"catalog.json.part"
    part.write_bytes(expected_catalog)
    part.replace(destination/"catalog.json")
    save_json(destination/"recovery.json", {"catalog_sha256":summary["catalog_sha256"],
              "checkpoints_sha256":sha(args.pack), "source_catalog_sha256":sha(args.source_catalog),
              "restorer_sha256":sha(Path(__file__)), "actions":results})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="mode", required=True)
    generate = sub.add_parser("freeze")
    generate.add_argument("--catalog", required=True, type=Path)
    rebuild = sub.add_parser("restore")
    for key in ("source-catalog", "source-atlas", "references", "out"):
        rebuild.add_argument("--"+key, required=True, type=Path)
    for mode in (generate, rebuild):
        mode.add_argument("--pack", type=Path, required=True)
        mode.add_argument("--workers", type=int, default=3)
    args = parser.parse_args()
    (freeze if args.mode=="freeze" else restore)(args)


if __name__ == "__main__":
    main()
