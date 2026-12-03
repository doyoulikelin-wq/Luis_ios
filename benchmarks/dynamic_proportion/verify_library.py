"""Independently verify a moving-idle atlas against the original atlas and the frozen criteria."""

import argparse
import csv
import hashlib
import json
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import cv2
import numpy as np

from score import CONTRACT, HERE, score

sys.path.insert(0, str(HERE.parent / "character_video"))
sys.path.insert(0, str(HERE.parent / "character_shape"))
from atlas import atlas_digest, iter_frames, resolve_root
from landmarks import extract
from screening.trajectory import RULE as TRAJECTORY_RULE


def read_json(path):
    return Path(path).read_text(encoding="utf-8-sig")


def save(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix(".part")
    temp.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf8")
    temp.replace(path)


def digest(array):
    return hashlib.sha256(array).hexdigest()


def read_reference(folder, name):
    with np.load(folder / (name + ".npz"), allow_pickle=False) as archive:
        rgba = archive["rgba"]
    if rgba.shape != (120, 360, 640, 4) or rgba.dtype != np.uint8:
        raise ValueError(f"Invalid RGBA reference geometry: {name}")
    if digest(rgba) != CONTRACT["rgba_sha256"][name]:
        raise ValueError(f"Unrecognized reference pixels: {name}")
    return rgba


def face(rgba):
    # Same matte and rounding for the source, the real idle and the candidate.
    rgba = rgba.astype(np.uint32)
    color = np.array([241, 228, 206], np.uint32)
    rgb = ((rgba[..., :3] * rgba[..., 3:] + color * (255 - rgba[..., 3:]) + 127) // 255).astype(np.uint8)
    return extract(cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR))


def verify(root, old_root, cat, old_cat, audit, source, idle, idle_faces, old17):
    clip = audit["clip"]
    ident = clip["id"]
    n = clip["length"]
    entry, resume = clip["entry"], clip["resume"]
    lo, hi = CONTRACT["active_phase_inclusive"]
    issues = []
    if not (lo <= entry <= hi and lo <= resume - 1 <= hi):
        issues.append("接点未取活动待机区间")
    if audit["source_sha256"] != atlas_digest(source):
        issues.append("动作来源的索引指纹不符")
    if clip["name"] != source["name"] or audit["id"] != ident:
        issues.append("动作身份与源目录不符")
    if ident != "17" and n != source["length"]:
        issues.append("时长与原动作不一致")
    expected_kind = "historical_17" if ident == "17" else "published_atlas"
    core = audit["protected_core"]
    first, last = core["candidate_first"], core["candidate_last"]
    if (core["source_kind"] != expected_kind or
        (core["source_first"], core["source_last"]) != (first, last) or not 0 <= first <= last < n or
        first > CONTRACT["protected_interior_margin_max"] or last < n-1-CONTRACT["protected_interior_margin_max"]):
        issues.append("保护段来源、范围或帧映射无效")
    if ident == "17" and (first, last) != (8, 112):
        issues.append("17 的已核验保护段不符")

    count_front = audit["entry_guard"]["frames"]
    count_back = audit["exit_guard"]["frames"]
    if (not CONTRACT["native_guard_minimum"] <= count_front <= first or
        not CONTRACT["native_guard_minimum"] <= count_back <= n - last - 1 or
        audit["entry_guard"]["phase"] != entry or audit["exit_guard"]["resume_phase"] != resume):
        issues.append("接入或恢复相位元数据不符")
    if ident == "17":
        original = enumerate(old17)
    else:
        original = iter_frames(source, old_root, old_cat)
    pixels, protected = hashlib.sha256(), hashlib.sha256()
    seen = guard_mismatch = core_mismatch = 0
    faces = {}
    window = CONTRACT["transition_scan_frames"]
    for (i, image), (j, src) in zip(iter_frames(clip, root, cat), original, strict=True):
        if i != j:
            raise ValueError(f"Nonmatching frame indexes in {ident}: {i}, {j}")
        rgba = np.asarray(image)
        pixels.update(rgba)
        if i < count_front or i >= n - count_back:
            phase = (entry+i if i < count_front else resume+i-n) % len(idle)
            guard_mismatch += int(not np.array_equal(rgba, idle[phase]))
        if first <= i <= last:
            protected.update(rgba)
            core_mismatch += int(not np.array_equal(rgba, np.asarray(src)))
        if i < window or i >= n - window:
            faces[i] = face(rgba)
        seen += 1
    if (seen != n or pixels.hexdigest() != audit["verified_rgba_sha256"] or
        protected.hexdigest() != core["sha256_rgba"]):
        issues.append("重新解码的帧数或像素摘要不符")
    if ident == "17" and pixels.hexdigest() != CONTRACT["rgba_sha256"]["approved17"]:
        issues.append("17 与已核验试片像素不符")
    if guard_mismatch:
        issues.append(f"{guard_mismatch} 张守卫帧偏离待机相位")
    if core_mismatch:
        issues.append(f"{core_mismatch} 张保护帧与原动作不同")
    measurement = score(faces, n, idle_faces[entry], idle_faces[(resume-1) % len(idle)])
    signal = measurement["signal"]
    status = {"insufficient":"insufficient", "no_sustained_signal":"verified"}.get(signal, "review")
    if issues:
        status = "failed"
    notes = "；".join(issues) if issues else {
        "insufficient":"部分侧身、闭眼或遮挡帧需固定尺度目视判断",
        "verified":"接点、保护段及可测接缝体型通过",
        "review":"有持续的多部位变化，需回看动作姿态",
    }[status]
    return dict(id=ident, name=clip["name"], entry=entry, resume=resume, status=status, notes=notes,
                frames=n, guard_frames=count_front+count_back, guard_mismatch=guard_mismatch,
                protected_frames=last-first+1, core_mismatch=core_mismatch, source_kind=expected_kind,
                candidate_sha256=atlas_digest(clip), source_sha256=atlas_digest(source),
                decoded_sha256=pixels.hexdigest(), measurements=measurement)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--catalog", type=Path, required=True, help="Candidate catalog.json")
    ap.add_argument("--source-catalog", type=Path, required=True)
    ap.add_argument("--source-atlas", type=Path, required=True)
    ap.add_argument("--references", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--ids", nargs="+", help="Verify a subset for iteration")
    ap.add_argument("--visual-decisions", type=Path, help="Evidence-bound decisions keyed by action ID")
    ap.add_argument("--evidence-root", type=Path, help="Base directory for the evidence files named by visual decisions")
    ap.add_argument("--trajectory", type=Path, help="Three-epoch screening report for the candidate atlas")
    ap.add_argument("--require-resolved", action="store_true", help="Exit nonzero on unresolved review or insufficient coverage")
    ap.add_argument("--new-population", action="store_true", help="Assess a new catalog using the same frozen benchmark; keep its identity in the report")
    ap.add_argument("--workers", type=int, default=3, choices=range(1, 9))
    args = ap.parse_args()
    if args.require_resolved and not (args.trajectory and args.evidence_root and args.visual_decisions):
        ap.error("Release verification requires --trajectory, --visual-decisions and --evidence-root")
    cv2.setNumThreads(1)
    cat = json.loads(read_json(args.catalog))
    old_cat = json.loads(read_json(args.source_catalog))
    old_root = resolve_root(args.source_atlas)
    root = args.catalog.resolve().parent
    for c in (cat, old_cat):
        if (c["width"], c["height"], c["fps"], c["idleId"]) != (640,360,24,"01"):
            ap.error("Unsupported canvas, timeline or idle")
    candidate = {c["id"]:c for c in cat["actions"]}
    sources = {c["id"]:c for c in old_cat["actions"]}
    if len(candidate) != len(cat["actions"]) or len(sources) != len(old_cat["actions"]):
        ap.error("Duplicate clip ID")
    frozen = json.loads(read_json(HERE / "golden-controls.json"))["source_digest_by_id"]
    population = {k:atlas_digest(v) for k,v in sources.items() if k!="01"}
    if not args.new_population and population != frozen:
        ap.error("Source library differs from the frozen screening population")
    ids = args.ids or list(population)
    if not args.ids and set(candidate) != set(sources):
        ap.error("The full candidate catalog must cover the full source library")
    if set(ids) - population.keys() or set(ids) - candidate.keys():
        ap.error("Missing or invalid action ID")
    idle = read_reference(args.references, "idle")
    old17 = read_reference(args.references, "historical17")
    idle_clip = candidate["01"]
    for (_, im), wanted in zip(iter_frames(idle_clip, root, cat), idle, strict=True):
        if not np.array_equal(np.asarray(im), wanted):
            ap.error("The candidate idle differs from the archived 120-frame idle")
    idle_faces = [face(im) for im in idle]
    decisions = json.loads(read_json(args.visual_decisions)) if args.visual_decisions else {}
    trend = {}
    if args.trajectory:
        report = json.loads(read_json(args.trajectory))
        if report["rule"] != TRAJECTORY_RULE or report["idle_rgba_sha256"] != CONTRACT["rgba_sha256"]["idle"]:
            ap.error("Trajectory rule or idle reference differs from the expected version")
        trend = {item["id"]: item for item in report["rows"]}
        if len(trend) != len(report["rows"]) or set(trend) != set(candidate) - {"01"}:
            ap.error("Trajectory report does not cover this candidate catalog")
    if args.require_resolved and set(ids) - decisions.keys():
        ap.error("Every release action requires an evidence-bound visual decision")
    def verify_one(ident):
        audit = json.loads(read_json(root / "audit" / (ident + ".json")))
        if audit["clip"] != candidate[ident]:
            ap.error(f"{ident}: playback catalog differs from audit")
        row = verify(root, old_root, cat, old_cat, audit, sources[ident], idle, idle_faces, old17)
        if ident in trend:
            observed = trend[ident]
            if observed["candidate_sha256"] != row["candidate_sha256"]:
                raise ValueError(f"Stale trajectory measurements for {ident}")
            alerts = {side:observed[side]["alerts"] for side in ("entry","exit") if observed[side]["alerts"]}
            row["trajectory"] = dict(coverage={s:observed[s]["coverage"] for s in ("entry","exit")}, alerts=alerts)
            if alerts and row["status"] != "failed":
                row["status"] = "review"
                row["notes"] = "三时点轨迹出现多部位同步变化，需结合实际动作复核"
        decision = decisions.get(ident)
        if decision:
            if decision["candidate_sha256"] != row["candidate_sha256"]:
                raise ValueError(f"Stale visual decision for {ident}")
            if not decision.get("finding") or not decision.get("evidence"):
                raise ValueError(f"Missing visual evidence for {ident}")
            if row.get("trajectory", {}).get("alerts") and decision["decision"] == "visual_checked":
                if not decision.get("trajectory_finding"):
                    raise ValueError(f"Missing visual adjudication of trajectory alerts for {ident}")
                if args.evidence_root and not (args.trajectory.parent / "evidence" / f"{ident}.jpg").is_file():
                    raise ValueError(f"Missing native trajectory evidence for {ident}")
            if args.evidence_root:
                base = args.evidence_root.resolve()
                attachment = (base / decision["evidence"].split("#", 1)[0]).resolve()
                if base not in attachment.parents or not attachment.is_file():
                    raise ValueError(f"Missing evidence file for {ident}: {attachment}")
            if decision["decision"] not in ("visual_checked", "review", "failed"):
                raise ValueError(f"Invalid visual decision for {ident}")
            if row["status"] != "failed":
                row["machine_status"] = row["status"]
                row["status"] = decision["decision"]
                row["notes"] = decision["finding"]
            row["visual"] = decision
        return row
    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        items = list(pool.map(verify_one, ids))
    summary = dict(Counter(r["status"] for r in items))
    result = dict(version=CONTRACT["version"], scope="full" if not args.ids else "subset",
                  original_frozen_population=(population == frozen), summary=summary,
                  machine_summary=dict(Counter(r.get("machine_status",r["status"]) for r in items)),
                  items=items)
    if args.trajectory:
        result["trajectory_rule"] = TRAJECTORY_RULE["version"]
        result["trajectory_report_sha256"] = hashlib.sha256(args.trajectory.read_bytes()).hexdigest()
        result["trajectory_alert_ids"] = [r["id"] for r in items if r["trajectory"]["alerts"]]
    save(args.out,result)
    with args.out.with_suffix(".csv").open("w", encoding="utf-8-sig", newline="") as f:
        keys = ["id","name","entry","resume","status","notes","frames","protected_frames","guard_mismatch","core_mismatch"]
        writer = csv.DictWriter(f, fieldnames=keys, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(items)
    print(json.dumps(summary))
    blocking = {"failed", "insufficient", "review"} if args.require_resolved else {"failed"}
    return int(any(r["status"] in blocking for r in items))


if __name__ == "__main__":
    raise SystemExit(main())
