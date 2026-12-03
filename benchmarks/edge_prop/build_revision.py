"""Apply native, masked repairs to the authenticated moving-idle release."""
import argparse
import json
import os
from pathlib import Path
import shutil
import sys

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "dynamic_proportion"))
from build_candidates import atlas_digest, get_frames, save_json, sequence_sha, sha, write_page

EDITION = "dpsk-edge-prop-v3"
REPAIRS = ("16", "21", "29", "39", "111")


def read(path):
    return json.loads(path.read_bytes())


def parent_release(base):
    frozen = read(HERE.parent / "dynamic_proportion/release-v2.json")["file_sha256"]
    for file in ("候选资产/catalog.json", "成片/media-index.json", "benchmark-report.json"):
        if sha(base / file) != frozen[file]:
            raise ValueError(f"Unexpected parent release: {file}")
    return read(base / "候选资产/catalog.json")


def pin(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists() and (source.samefile(target) or sha(source) == sha(target)):
        return
    tmp = target.with_name(target.name + f".{os.getpid()}.part")
    try:
        os.link(source, tmp)
    except OSError:
        shutil.copyfile(source, tmp)
    os.replace(tmp, target)


def apply_clip(base, pilots, out, cat, clip):
    ident = clip["id"]
    src = base / "候选资产"
    dest = out / "候选资产"
    trial = {"29": pilots / "试修/29", "39": pilots / "道具/39试修"}.get(ident, out / "专项" / ident)
    receipt = read(trial / "trial.json")
    if str(receipt["id"]) != ident or receipt["atlas_sha256"] != atlas_digest(clip):
        raise ValueError(f"{ident}: trial belongs to a different clip")
    before = get_frames(clip, src, cat)
    if sequence_sha(before) != receipt["source_rgba_sha256"]:
        raise ValueError(f"{ident}: parent pixels differ")
    after = before.copy()
    audit = read(src / "audit" / (ident + ".json"))
    guards = (audit["entry_guard"]["frames"], audit["exit_guard"]["frames"])
    masks = {}
    changed_pages = set()
    for i, original in enumerate(before):
        filename = f"{i:03d}.png"
        if ident == "39":
            if i != receipt["frame"]:
                continue
            mask = np.zeros(original.shape[:2], dtype=bool)
            l, t, r, b = receipt["roi"]
            mask[t:b, l:r] = True
            frame_path = trial / "F104-试修.png"
        else:
            frame_path = trial / "rgba" / filename
            with Image.open(trial / "mask" / filename) as m:
                mask = np.asarray(m.convert("L")) != 0
        with Image.open(frame_path) as image:
            if image.mode != "RGBA" or image.size != (cat["width"], cat["height"]):
                raise ValueError(f"{ident}/{i}: trial format differs")
            after[i] = np.asarray(image)
        if mask.shape != original.shape[:2]:
            raise ValueError(f"{ident}/{i}: mask geometry differs")
        diff = np.any(after[i] != original, axis=2)
        if not diff.any():
            continue
        if (diff & ~mask).any() or i < guards[0] or i >= len(before) - guards[1]:
            raise ValueError(f"{ident}/{i}: change outside approved pixels or inside an idle guard")
        if ident == "39" and not np.array_equal(after[i, :, :, 3], original[:, :, 3]):
            raise ValueError("39: the sweat repair changed alpha")
        mask_path = dest / "edit-masks" / ident / filename
        mask_path.parent.mkdir(parents=True, exist_ok=True)
        Image.fromarray(mask).save(mask_path)
        masks[str(i)] = dict(file=mask_path.relative_to(dest).as_posix(), sha256=sha(mask_path),
                             changed_pixels=int(diff.sum()), allowed_pixels=int(mask.sum()))
        changed_pages.add(i // cat["pageSize"])
    target_hash = receipt.get("candidate_rgba_sha256", receipt.get("trial_rgba_sha256"))
    expected_indices = [receipt["frame"]] if ident == "39" else receipt["changed_frames"]
    if sequence_sha(after) != target_hash or list(map(int, masks)) != expected_indices or not masks:
        raise ValueError(f"{ident}: trial changed since it was approved")
    pages = list(clip["pages"])
    for i in sorted(changed_pages):
        pages[i] = write_page(after, i, f"{ident}-v3-{target_hash[:10]}", dest, cat["pageSize"], cat["cols"])
    revised = dict(clip, pages=pages)
    for i, page in enumerate(pages):
        if i not in changed_pages:
            pin(src / page["file"], dest / page["file"])
    if sequence_sha(get_frames(revised, dest, cat)) != target_hash:
        raise ValueError(f"{ident}: exported atlas did not round-trip")
    result = dict(id=ident, clip=revised, atlas_sha256=atlas_digest(revised), parent_sha256=atlas_digest(clip),
                  parent_rgba_sha256=receipt["source_rgba_sha256"], rgba_sha256=target_hash,
                  parent_audit_sha256=sha(src / "audit" / (ident + ".json")), trial_sha256=sha(trial / "trial.json"),
                  entry_guard=guards[0], exit_guard=guards[1], masks=masks)
    save_json(dest / "修复回执" / (ident + ".json"), result)
    print(f"{ident}: {len(masks)} repaired frames", flush=True)


def finalize(base, out, cat, ids):
    src, dest = base / "候选资产", out / "候选资产"
    clips = []
    for clip in cat["actions"]:
        ident = clip["id"]
        if ident in ids:
            rec = read(dest / "修复回执" / (ident + ".json"))
            if rec["parent_sha256"] != atlas_digest(clip) or rec["atlas_sha256"] != atlas_digest(rec["clip"]):
                raise ValueError(f"{ident}: stale repair")
            clips.append(rec["clip"])
        else:
            for page in clip["pages"]:
                pin(src / page["file"], dest / page["file"])
            for name in ("encoding.json", "preview.mp4", "transparent.webm"):
                folder = Path("成片") / (ident + "-" + clip["name"])
                pin(base / folder / name, out / folder / name)
            clips.append(clip)
    save_json(dest / "catalog.json", dict(cat, edition=EDITION, actions=clips, repairs=ids,
                                          parent_catalog_sha256=sha(src / "catalog.json")))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("stage", choices=["apply", "finalize"])
    ap.add_argument("--base", type=Path, required=True)
    ap.add_argument("--pilots", type=Path)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--ids", nargs="+", choices=REPAIRS, default=list(REPAIRS))
    args = ap.parse_args()
    cat = parent_release(args.base)
    clips = {c["id"]:c for c in cat["actions"]}
    if args.stage == "apply":
        if not args.pilots:
            ap.error("apply requires --pilots")
        for ident in args.ids:
            apply_clip(args.base, args.pilots, args.out, cat, clips[ident])
    else:
        finalize(args.base, args.out, cat, args.ids)


if __name__ == "__main__":
    main()
