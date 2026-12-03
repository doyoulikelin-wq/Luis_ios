"""Recall-only, three-epoch diagnostics for the DPSK native 640x360 action atlases."""

import argparse
import csv
import json
import math
import sys
from concurrent.futures import ProcessPoolExecutor
from functools import partial
from pathlib import Path
from statistics import median

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

METRICS = ("w", "h", "cheek")
RULE = {
    "version": "three-epoch-recall-1",
    "early": [[0, 4]],
    "middle": [[8, 12], [10, 14], [12, 16]],
    "late": [[18, 22], [21, 25], [24, 28], [27, 31]],
    "sustained_ratios": {"w": 1.075, "h": 1.045, "cheek": 1.075},
    "reversal_ratios": {"w": 1.050, "h": 1.025, "cheek": 1.050},
    "control_ids": ["24", "38", "49", "50", "70", "75", "76", "82", "87", "89"],
}
# Windows are inclusive. All measurements are in release pixels, with no box normalization.
def admissible(face):
    return (face is not None and 98 <= face["w"] <= 164 and 97 <= face["h"] <= 145
            and abs(face["head_off"]) <= .085 and abs(face["chin_off"]) <= .105
            and (face["roll"] is None or abs(face["roll"]) <= 8))


def window(frames, indices):
    points = [(i, frames[i]["face"]) for i in indices if admissible(frames[i]["face"])]
    if len(points) < 3:
        return None
    values = {k: median([face[k] for _, face in points]) for k in METRICS}
    stable = {k: median([abs(f[k] - values[k]) for _, f in points]) <= limit
              for k, limit in (("w", 3), ("h", 3), ("cheek", 3))}
    plausible_cheeks = [f for _, f in points if 39 <= f["cheek"] <= 84
                        and .29 <= f["cheek"] / f["w"] <= .64]
    if len(plausible_cheeks) < 3:
        stable["cheek"] = False
    if not stable["w"] or not (stable["h"] or stable["cheek"]):
        return None
    # Record a real image that is nearest the medians, not an averaged image.
    best = min(points, key=lambda pair: sum(abs(pair[1][k] - values[k]) /
                                            (1 if k == "w" else 2) for k in METRICS))
    return dict(frames=list(indices), observed=[i for i, _ in points], display_frame=best[0],
                strict=sum(f["good"] for _, f in points), stable=stable,
                **{k: round(v, 2) for k, v in values.items()})


def support(a, b, limits, direction):
    if not a or not b:
        return {}
    # Log magnitudes have identical scale for growing and shrinking.
    ratios = {k: direction * math.log(b[k] / a[k]) / math.log(limits[k])
              for k in METRICS if a["stable"][k] and b["stable"][k]}
    if ratios.get("w", 0) < 1:
        return {}
    return {k: min(ratios[k], ratios["w"]) for k in ("h", "cheek") if ratios.get(k, 0) >= 1}


def screen_side(frames, reverse):
    order = list(range(len(frames)))
    if reverse:
        order.reverse()
    windows = {label: [window(frames, order[a:b+1]) for a, b in RULE[label]]
               for label in ("early", "middle", "late")}
    a = windows["early"][0]
    mids = [m for m in windows["middle"] if m]
    lates = [m for m in windows["late"] if m]
    alerts = []
    if a and mids and lates:
        for direction in (-1, 1):
            limits = RULE["sustained_ratios"]
            # Two overlapping late windows must agree on a second anatomical measure.
            for metric in ("h", "cheek"):
                target = [(b, support(a, b, limits, direction).get(metric, 0)) for b in lates]
                witnesses = [(b, v) for b, v in target if v >= 1]
                if len(witnesses) >= 2:
                    b, strength = max(witnesses, key=lambda item: item[1])
                    # Midpoint allows a delayed onset but rejects a large preceding
                    # overshoot; a reversal is independently sought below.
                    m = mids[len(mids)//2]
                    mid_shift = direction * math.log(m["w"]/a["w"])
                    if -math.log(1.045) <= mid_shift <= direction*math.log(b["w"]/a["w"])+math.log(1.045):
                        alerts.append(dict(kind="sustained_increase" if direction == 1 else "sustained_decrease",
                                           corroborator=metric, strength=strength, epochs=[a, m, b],
                                           support_late=[x["display_frame"] for x,_ in witnesses]))
            # A turning point is admitted only when both legs show the same
            # second measure, and at least two late medians support its return.
            limits = RULE["reversal_ratios"]
            for m in mids:
                turn = support(a, m, limits, direction)
                for metric, first in turn.items():
                    matching = [(b, support(m, b, limits, -direction).get(metric, 0)) for b in lates]
                    sec = [(b,v) for b,v in matching if v >= 1]
                    if len(sec) < 2:
                        continue
                    b, second = max(sec, key=lambda item: item[1])
                    alerts.append(dict(kind="dip_rebound" if direction == -1 else "peak_reversal",
                                       corroborator=metric,strength=min(first,second),epochs=[a,m,b],
                                       support_late=[x["display_frame"] for x,_ in sec]))
    # A change involving two corroborators is still one alert.
    best = {}
    for signal in sorted(alerts, key=lambda v: v["strength"], reverse=True):
        if signal["kind"] not in best:
            signal["strength"] = round(signal["strength"],3)
            best[signal["kind"]] = signal
    return dict(windows=windows, alerts=list(best.values()),
                coverage="sufficient" if a and len(mids)>=2 and len(lates)>=2 else "occluded_or_unstable")


def analyze(clip):
    return dict(id=clip["id"], name=clip["name"], candidate_sha256=clip["atlas_sha256"],
                historical_control=clip["id"] in RULE["control_ids"],
                entry=screen_side(clip["frames"], False), exit=screen_side(clip["frames"], True))


def report(raw_dir):
    rows = []
    for path in sorted(raw_dir.glob("*.json"), key=lambda f:int(f.stem)):
        if path.stem == "01":
            continue
        clip = json.loads(path.read_bytes())
        rows.append(analyze(clip))
    return rows


def write_report(rows, out, idle_digest=None):
    out.mkdir(parents=True,exist_ok=True)
    (out/"trajectory.json").write_text(json.dumps({"rule":RULE,"idle_rgba_sha256":idle_digest,"rows":rows},ensure_ascii=False,indent=1),encoding="utf8")
    with (out/"trajectory.csv").open("w",encoding="utf-8-sig",newline="") as fh:
        w = csv.writer(fh)
        w.writerow(["id","name","candidate_sha256","control","side","coverage","signal","support","strength",
                    "early_frame","early_w","early_h","early_cheek","mid_frame","mid_w","mid_h","mid_cheek",
                    "late_frame","late_w","late_h","late_cheek"])
        for row in rows:
            for side in ("entry","exit"):
                d = row[side]
                for sig in d["alerts"] or [{}]:
                    epochs = sig.get("epochs") or [next((x for x in d["windows"][k] if x),None)
                                                   for k in ("early","middle","late")]
                    values=[v for e in epochs for v in ([e.get(k) for k in ("display_frame",*METRICS)] if e else [None]*4)]
                    w.writerow([row["id"],row["name"],row["candidate_sha256"],row["historical_control"],side,
                                d["coverage"],sig.get("kind"),sig.get("corroborator"),sig.get("strength"),*values])


def scan_action(clip, catalog, root):
    import cv2
    from screening.scan import atlas_digest, iter_frames, measure
    cv2.setNumThreads(1)
    frames = [None] * clip["length"]
    if len(frames) < 64:
        raise ValueError(f"Clip {clip['id']} has overlapping edge windows")
    for i, image in iter_frames(clip, root, catalog):
        if i < 32 or i >= len(frames) - 32:
            frames[i] = measure(image)
    return analyze(dict(id=clip["id"], name=clip["name"], atlas_sha256=atlas_digest(clip), frames=frames))


def render_alerts(rows, catalog, root, out):
    from PIL import Image, ImageDraw
    from screening.scan import BACKGROUND, atlas_digest, iter_frames
    source = {c["id"]:c for c in catalog["actions"]}
    folder = out / "evidence"
    folder.mkdir(exist_ok=True, parents=True)
    for row in rows:
        alerts = [(side, a) for side in ("entry", "exit") for a in row[side]["alerts"]]
        if not alerts:
            continue
        clip = source[row["id"]]
        if atlas_digest(clip) != row["candidate_sha256"]:
            raise ValueError(f"Clip {clip['id']} no longer matches this report")
        wanted = {epoch["display_frame"] for _, alert in alerts for epoch in alert["epochs"]}
        selected = {i: im for i, im in iter_frames(clip, root, catalog) if i in wanted}
        image = Image.new("RGB", (3*350, len(alerts)*435), (250,248,240))
        draw = ImageDraw.Draw(image)
        for r,(side,alert) in enumerate(alerts):
            y = r*435
            draw.text((5,y+2),f"{row['id']} | {side} | {alert['kind']} | corroborator: {alert['corroborator']}",
                      fill="#0d2434")
            for n,epoch in enumerate(alert["epochs"]):
                frame = selected[epoch["display_frame"]]
                flat = Image.new("RGB", frame.size, BACKGROUND)
                flat.paste(frame,mask=frame.getchannel("A"))
                image.paste(flat.crop((145,0,495,360)),(n*350,y+25))
                draw.text((n*350+5,y+393),
                          f"F{epoch['display_frame']} | width {epoch['w']} / height {epoch['h']} / cheek {epoch['cheek']}",
                          fill="#173848")
        image.save(folder/(row["id"]+".jpg"),quality=92)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    group=parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--catalog",type=Path,help="Authenticated candidate catalog; default atlas root is its parent")
    group.add_argument("--traces",type=Path,help="Existing scan.py output folder containing raw/*.json")
    parser.add_argument("--atlas",type=Path,help="Root containing frames when it differs from catalog parent")
    parser.add_argument("--old-idle-rgba",type=Path,help="Required with --catalog; authentic historical 120-frame sequence")
    parser.add_argument("--workers",type=int,default=4)
    parser.add_argument("--out",type=Path,required=True)
    args=parser.parse_args()
    digest=None
    if args.catalog:
        from screening.scan import CONTRACT, load_reference, resolve_root, sequence_sha
        if not args.old_idle_rgba or args.workers < 1:
            parser.error("--catalog requires --old-idle-rgba and positive --workers")
        digest=sequence_sha(load_reference(args.old_idle_rgba))
        if digest != CONTRACT["rgba_sha256"]["idle"]:
            parser.error("Historical idle pixels have changed")
        catalog=json.loads(args.catalog.read_bytes())
        if (catalog["width"],catalog["height"],catalog["fps"]) != (640,360,24):
            parser.error("Unexpected catalog canvas or frame rate")
        root=resolve_root(args.atlas or args.catalog.parent)
        clips=[c for c in catalog["actions"] if c["id"]!=catalog["idleId"]]
        ids=[c["id"] for c in clips]
        if len(set(ids))!=len(ids):
            parser.error("Duplicate candidate IDs")
        worker=partial(scan_action,catalog=catalog,root=root)
        with ProcessPoolExecutor(max_workers=args.workers) as pool:
            rows=list(pool.map(worker,clips))
    else:
        rows=report(args.traces/"raw")
        reference=args.traces/"reference.json"
        if reference.exists():
            digest=json.loads(reference.read_bytes())["decoded_rgba_sha256"]
    if not rows:
        parser.error("No action traces")
    write_report(rows,args.out,digest)
    if args.catalog:
        render_alerts(rows,catalog,root,args.out)
    found=[x["id"] for x in rows if x["entry"]["alerts"] or x["exit"]["alerts"]]
    print(f"{len(rows)} actions; {len(found)} recalled: {', '.join(found)}")


if __name__ == "__main__":
    main()
