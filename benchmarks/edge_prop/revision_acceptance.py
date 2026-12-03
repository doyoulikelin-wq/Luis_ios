"""Bind the local repair evidence and full-library measurements to the installable edition."""
import argparse
from collections import Counter
import csv
from pathlib import Path

import numpy as np

from build_revision import REPAIRS, atlas_digest, pin, read, save_json, sha
from atlas import iter_frames
from fix111_floor import X0, X1, Y0, Y1, floor_metrics, layers, snow_mask
from prop_sweat39 import deep_pixels, ROI


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    for name in ("out", "pilots", "base"):
        ap.add_argument("--" + name, required=True, type=Path)
    ap.add_argument("--tree-driver", type=Path, default=Path(__file__).resolve().parents[3] /
                    "H3-runtime/temp/remaining-generation/variants/111-phases/source.raw")
    args = ap.parse_args()
    out = args.out.resolve()
    work, full = out / "候选资产", out / "全库复核"
    catalog = read(work / "catalog.json")
    clips = {c["id"]:c for c in catalog["actions"]}
    digest = sha(work / "catalog.json")
    native = read(out / "成片原生核验.json")
    motion = read(out / "benchmark-report.json")
    movies = read(full / "编码/codec.json")
    edge = read(full / "边缘/edge-report.json")
    props = read(full / "道具/prop-report.json")
    rect = read(full / "边缘/edge-rect.json")
    if {motion["catalog_sha256"], native["catalog_sha256"], movies["catalog_sha256"],
            edge["catalog_sha256"], props["catalog_file_sha256"], rect["catalog_sha256"]} != {digest}:
        raise ValueError("The tests examined different releases")
    if (motion["pending"] or set(catalog["repairs"]) != set(REPAIRS) or
            native["frames"] != motion["frames"] or native["files"] != 2*len(clips) or
            len(movies["rows"]) != 2*len(clips)):
        raise ValueError("Incomplete library or unresolved motion change")
    codec_alerts = [r for r in movies["rows"] if r["grid_windows"] or r["dark_windows"]]
    if codec_alerts:
        raise ValueError("Encoded darkening or mosaic needs adjudication")
    paper = next(r for r in props["actions"] if r["id"] == "16")["paper_alerts"]
    for name in ("opaque_paper_failure", "phase_color_failure", "brush_gap_windows",
                 "any_transparency_in_certified_inset", "possible_missing_stroke_regions"):
        if paper[name]:
            raise ValueError(f"16: {name} persists")
    flowers = next(r for r in edge["items"] if r["id"] == "29")
    if flowers["events"]["rim"]:
        raise ValueError("29: sustained dark rim remains")
    sweat = next(im for i, im in iter_frames(clips["39"], work, catalog) if i == 104)
    dark = deep_pixels(np.asarray(sweat), ROI)
    if dark:
        raise ValueError("39: opaque flash still present")
    for ident, path, picture in [
            ("29", args.pilots / "试修/29", "evidence/F047-花冠三倍.png"),
            ("39", args.pilots / "道具/39试修", "39-五帧原生比例与放大.png")]:
        for filename in ("trial.json", picture):
            pin(path / filename, out / "专项" / ident / Path(filename).name)
    corner_trial = read(out / "专项/111/trial.json")
    original_root = args.base / "候选资产"
    old_cat = read(original_root / "catalog.json")
    old_tree = next(c for c in old_cat["actions"] if c["id"] == "111")
    if sha(args.tree_driver) != corner_trial["driver_raw_sha256"]:
        raise ValueError("Wrong source for the falling snow")
    driver = np.memmap(args.tree_driver, np.uint8, "r", shape=(120, 360, 640, 4))
    corner_hits = []
    for (i, old), (j, new) in zip(iter_frames(old_tree, original_root, old_cat),
                                   iter_frames(clips["111"], work, catalog), strict=True):
        original = np.asarray(old)
        _, protected = layers(original[Y0:Y1, X0:X1])
        row = corner_trial["frames"][i]
        if "driver_sample" in row:
            protected |= snow_mask(driver[row["driver_sample"], Y0:Y1, X0:X1], i)
        observed = floor_metrics(np.asarray(new), protected)
        if i != j or row["frame"] != i or observed != row["after"]:
            raise ValueError(f"111/{i}: floor replay differs")
        if observed["ground_corner"]:
            corner_hits.append(i)
    if corner_hits:
        raise ValueError(f"111: ground corner still recalled in {corner_hits}")
    brush = read(out / "专项/16/trial.json")
    pen = {m["frame"]:m["new"] for m in brush["brush_measurements"]}
    if (list(pen) != list(range(52, 70)) or brush["first_absent_frame"] != 69 or
            any(pen[i]["components"] != 1 or pen[i]["largest_width"] < 90 for i in range(52, 69)) or
            pen[69]["components"] or pen[69]["alpha_mass"]):
        raise ValueError("16: dropped pen is split, shortened or persists past its departure")
    hair = read(out / "专项/21/trial.json")
    reviewed = {r["id"]:r for r in motion["items"]}
    extra = [out / "成片原生核验.json", full / "115项检测索引.csv", full / "编码/codec.json",
             full / "边缘/edge-rect.json", full / "道具/16-纸面逐帧.json"]
    details = {}
    for ident in catalog["repairs"]:
        trial_path = out / "专项" / ident / "trial.json"
        rec_path = work / "修复回执" / (ident + ".json")
        rec, trial = read(rec_path), read(trial_path)
        if (rec["trial_sha256"] != sha(trial_path) or rec["atlas_sha256"] != atlas_digest(clips[ident]) or
                rec["rgba_sha256"] != trial.get("candidate_rgba_sha256", trial.get("trial_rgba_sha256"))):
            raise ValueError(f"{ident}: delivered asset differs from the reviewed repair")
        details[ident] = {k:reviewed[ident][k] for k in ("name", "changed_frames", "changed_pixels", "decoded_sha256")}
        extra += [trial_path, rec_path]
        extra += [work / spec["file"] for spec in rec["masks"].values()]
    # Preserve the exact pixel comparisons reviewed by humans alongside the machine results.
    for ident, glob in [("16","落笔连续帧.png"), ("21","*对照.png"), ("29","*.png"),
                        ("39","*.png"), ("111","111-F*-comparison.png")]:
        extra.extend((out / "专项" / ident).glob(glob))
    counts = Counter()
    parent_edges = read(args.pilots / "边缘/edge-report.json")
    if (parent_edges["catalog_sha256"] != catalog["parent_catalog_sha256"] or
            parent_edges["rule_sha256"] != edge["rule_sha256"]):
        raise ValueError("Parent edge comparison uses different assets or criteria")
    prior = {r["id"]:r for r in parent_edges["items"]}
    added = []
    for r in edge["items"]:
        counts.update({k:len(v) for k,v in r["events"].items()})
        for kind, events in r["events"].items():
            earlier = {f for e in prior[r["id"]]["events"][kind] for f in range(e["first"], e["last"]+1)}
            for event in events:
                new_frames = sorted(set(range(event["first"], event["last"]+1)) - earlier)
                if not new_frames:
                    continue
                x, y, w, h = event["box"]
                if (r["id"] == "16" and kind == "shadow" and min(new_frames) >= 63 and max(new_frames) <= 68
                        and x >= 176 and y >= 318 and x+w <= 277 and y+h <= 337):
                    added.append(dict(id="16", kind=kind, frames=new_frames, box=event["box"],
                                      finding="落地毛笔整体渐隐。该处只有一支连续的笔，第69帧消失。"))
                else:
                    raise ValueError(f"{r['id']}: unreviewed new {kind} signal on {new_frames}")
    published_notes = {
        "16":"福字纸面不透明，白纸与红卷轴时序正常，毛笔从落地到淡出保持连通。F64–67 的灰影提示来自渐隐毛笔。",
        "21":"已修左侧发绺空隙，原审核五个时间点均有三底对照。",
        "29":"花冠周围三段持续粗暗边已消除，保留花瓣、叶片与昆虫轮廓。",
        "39":"F104 汗滴深色像素从 68 降至 0，其余 169 帧逐像素一致。",
        "111":"树下硬边已消除。F108 的雪花轮廓保留，地面与雪花分开测量。"}
    csv_path = out / "115项修后验收索引.csv"
    with (full / "115项检测索引.csv").open(encoding="utf-8-sig", newline="") as f, \
            csv_path.open("w", encoding="utf-8-sig", newline="") as target:
        records = csv.DictReader(f)
        keys = ["动作号", "名称", "修后结论", "编辑帧数", *records.fieldnames[2:]]
        writer = csv.DictWriter(target, fieldnames=keys)
        writer.writeheader()
        for record in records:
            ident = record["动作号"]
            note = published_notes.get(ident, "全库复测，原生像素与 v2 相同")
            writer.writerow(dict(record, 修后结论=note, 编辑帧数=len(details.get(ident, {}).get("changed_frames", []))))
    extra.append(csv_path)
    result = dict(verified=True, repairs=catalog["repairs"], details=details,
                  catalog_sha256=digest, motion_report_sha256=sha(out / "benchmark-report.json"),
                  assets=len(clips), frames=motion["frames"], decoded_movies=len(movies["rows"]),
                  guard_frames=motion["guard_frames"], encoder_dark_or_grid_windows=0,
                  native_screen_candidates=dict(counts), new_native_candidates_reviewed=added,
                  paper16=paper, flower29_rim_events=0,
                  sweat39_dark_pixels=dark, ground111_corner_frames=corner_hits,
                  ground111=corner_trial["ground_checks"],
                  hair21_unresolved_review_frames=hair.get("unresolved_review_frames", []),
                  semantic_scope="五处有原画、原驱动或相邻帧佐证的修复。其他道具的语义完整性需逐件标注。",
                  attachments={f.relative_to(out).as_posix():sha(f) for f in extra})
    save_json(out / "边缘道具验收.json", result)
    print(f"{len(clips)} assets, {len(extra)} evidence attachments")


if __name__ == "__main__":
    main()
