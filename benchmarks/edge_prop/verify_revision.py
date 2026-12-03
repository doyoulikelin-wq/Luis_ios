"""Replay the revised atlas, its moving-idle joins and the exact permitted pixel changes."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

from build_revision import EDITION, atlas_digest, parent_release, read, save_json, sha
from verify_library import CONTRACT, face, iter_frames, read_reference, score


def verify_clip(clip, parent, parent_row, src, dest, cat, idle, idle_faces, is_repair):
    ident = clip["id"]
    n = clip["length"]
    if {k:v for k,v in clip.items() if k != "pages"} != {k:v for k,v in parent.items() if k != "pages"}:
        raise ValueError(f"{ident}: revised playback phases or geometry")
    rec = read(dest / "修复回执" / (ident + ".json")) if is_repair else None
    if not rec and clip != parent:
        raise ValueError(f"{ident}: unexpected atlas change")
    if rec:
        if (rec["clip"] != clip or rec["parent_sha256"] != atlas_digest(parent) or
                rec["parent_rgba_sha256"] != parent_row["decoded_sha256"]):
            raise ValueError(f"{ident}: inconsistent parent/child lineage")
        original = iter_frames(parent, src, cat)
    audit_path = src / "audit" / (ident + ".json")
    audit = read(audit_path)
    if audit["clip"] != parent or (rec and sha(audit_path) != rec["parent_audit_sha256"]):
        raise ValueError(f"{ident}: unbound parent audit")
    front, back = audit["entry_guard"]["frames"], audit["exit_guard"]["frames"]
    window = CONTRACT["transition_scan_frames"]
    digest, faces = hashlib.sha256(), {}
    modified = {}
    for i, im in iter_frames(clip, dest, cat):
        rgba = np.asarray(im)
        digest.update(rgba)
        if i < front or i >= n-back:
            phase = (clip["entry"]+i if i < front else clip["resume"]+i-n) % len(idle)
            if not np.array_equal(rgba, idle[phase]):
                raise ValueError(f"{ident}/{i}: different historical idle pixels")
        if rec:
            j, previous = next(original)
            delta = np.any(np.asarray(previous) != rgba, axis=2)
            spec = rec["masks"].get(str(i))
            if i != j or bool(delta.any()) != bool(spec):
                raise ValueError(f"{ident}/{i}: mismatch in changed-frame list")
            if spec:
                mask_path = dest / spec["file"]
                if sha(mask_path) != spec["sha256"]:
                    raise ValueError(f"{ident}/{i}: stale mask")
                with Image.open(mask_path) as m:
                    mask = np.asarray(m.convert("L")) > 0
                if (mask.shape != delta.shape or (delta & ~mask).any() or
                        delta.sum() != spec["changed_pixels"] or mask.sum() != spec["allowed_pixels"]):
                    raise ValueError(f"{ident}/{i}: change outside the permitted mask")
                modified[str(i)] = int(delta.sum())
        if i < window or i >= n-window:
            faces[i] = face(rgba)
    if digest.hexdigest() != (rec["rgba_sha256"] if rec else parent_row["decoded_sha256"]):
        raise ValueError(f"{ident}: wrong delivered pixel sequence")
    if rec and set(modified) != set(rec["masks"]):
        raise ValueError(f"{ident}: stale mask entry")
    measurement = score(faces, n, idle_faces[clip["entry"]], idle_faces[(clip["resume"]-1) % len(idle)])
    same_scores = measurement == parent_row["measurements"]
    return dict(id=ident, name=clip["name"], entry=clip["entry"], resume=clip["resume"], frames=n,
                candidate_sha256=atlas_digest(clip), parent_atlas_sha256=atlas_digest(parent),
                decoded_sha256=digest.hexdigest(), guard_frames=front+back, guard_mismatch=0,
                changed_frames=list(map(int, modified)), changed_pixels=sum(modified.values()),
                outside_mask_changed_pixels=0, measurements=measurement, same_scores_as_parent=same_scores,
                parent_visual_finding=parent_row["notes"])


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--base", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--trajectory", type=Path, required=True)
    ap.add_argument("--workers", type=int, default=4)
    args = ap.parse_args()
    cv2.setNumThreads(1)
    base, out = args.base, args.out
    src, dest = base / "候选资产", out / "候选资产"
    old = parent_release(base)
    cat = read(dest / "catalog.json")
    ids = [c["id"] for c in cat["actions"]]
    if (ids != [c["id"] for c in old["actions"]] or cat["edition"] != EDITION or
            cat["parent_catalog_sha256"] != sha(src / "catalog.json")):
        raise ValueError("Unexpected library or parent")
    for key in ("fps", "width", "height", "cols", "pageSize", "idleId"):
        if cat[key] != old[key]:
            raise ValueError(f"Playback parameter changed: {key}")
    parents = {c["id"]:c for c in old["actions"]}
    parent_rows = {r["id"]:r for r in read(base / "benchmark-report.json")["items"]}
    idle = read_reference(base / "复跑输入", "idle")
    idle_faces = [face(f) for f in idle]
    idle_clip = next(c for c in cat["actions"] if c["id"] == cat["idleId"])
    if idle_clip != parents[cat["idleId"]]:
        raise ValueError("Idle atlas changed")
    for (_, im), reference in zip(iter_frames(idle_clip, dest, cat), idle, strict=True):
        if not np.array_equal(np.asarray(im), reference):
            raise ValueError("Idle animation changed")
    clips = [c for c in cat["actions"] if c["id"] != cat["idleId"]]
    def check(c):
        return verify_clip(c, parents[c["id"]], parent_rows[c["id"]], src, dest, cat, idle, idle_faces,
                           c["id"] in cat["repairs"])
    with ThreadPoolExecutor(max_workers=args.workers) as threads:
        items = list(threads.map(check, clips))
    old_path = base / "接缝趋势复筛/trajectory.json"
    frozen = read(Path(__file__).resolve().parents[1] / "dynamic_proportion/release-v2.json")["file_sha256"]
    if sha(old_path) != frozen["接缝趋势复筛/trajectory.json"]:
        raise ValueError("Parent trajectory report changed")
    old_trend, new_trend = read(old_path), read(args.trajectory)
    if (new_trend["rule"] != old_trend["rule"] or new_trend["idle_rgba_sha256"] != old_trend["idle_rgba_sha256"] or
            [r["id"] for r in new_trend["rows"]] != [c["id"] for c in clips]):
        raise ValueError("New trajectory did not cover the actual release")
    pending = []
    for item, old_row, row in zip(items, old_trend["rows"], new_trend["rows"], strict=True):
        if (row["candidate_sha256"] != item["candidate_sha256"] or old_row["id"] != item["id"] or
                old_row["candidate_sha256"] != item["parent_atlas_sha256"]):
            raise ValueError("Trajectory evidence bound to a different revision")
        same = all(row[s] == old_row[s] for s in ("entry", "exit"))
        item["same_trajectory_as_parent"] = same
        item["status"] = "verified" if same and item["same_scores_as_parent"] else "review"
        if item["status"] == "review":
            pending.append(item["id"])
    result = dict(scope="full", criteria="动态待机接缝、原有体型测量和修复范围", edition=EDITION,
                  catalog_sha256=sha(dest / "catalog.json"), trajectory_sha256=sha(args.trajectory),
                  parent_report_sha256=sha(base / "benchmark-report.json"), idle_frames=len(idle),
                  idle_rgba_sha256=CONTRACT["rgba_sha256"]["idle"], assets=len(ids),
                  frames=len(idle)+sum(r["frames"] for r in items), guard_frames=sum(r["guard_frames"] for r in items),
                  changed_pixels=sum(r["changed_pixels"] for r in items), pending=pending, items=items)
    save_json(out / "benchmark-report.json", result)
    print(f"{result['frames']} native frames, {result['guard_frames']} guards, changed measurements {pending}")
    return bool(pending)


if __name__ == "__main__":
    raise SystemExit(main())
