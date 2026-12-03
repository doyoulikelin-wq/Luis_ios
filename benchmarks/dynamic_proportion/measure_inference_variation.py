"""Quantify numerical changes in a fresh GPU render against the approved native-frame atlas."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import sys

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "character_video"))
from atlas import iter_frames


def compare(pair, catalogs, roots, background):
    left, right = pair
    ident = left["id"]
    receipts = [json.loads((p/"audit"/f"{ident}.json").read_bytes()) for p in roots]
    for key in ("protected_core","entry_guard","exit_guard","phase_selection","source_sha256"):
        if receipts[0][key] != receipts[1][key]:
            raise ValueError(f"{ident}: {key} changed")
    core = receipts[0]["protected_core"]
    first, last = core["candidate_first"], core["candidate_last"]
    start, end = receipts[0]["entry_guard"]["frames"], left["length"]-receipts[0]["exit_guard"]["frames"]
    unchanged = different = worst_channel = changed_channels = 0
    worst_mean = 0.
    sequences = [iter_frames(c,p,z) for c,p,z in zip((left,right),roots,catalogs,strict=True)]
    for (i,a), (j,b) in zip(*sequences,strict=True):
        if i!=j:
            raise ValueError(f"{ident}: playback order changed")
        x, y = np.asarray(a), np.asarray(b)
        if np.array_equal(x,y):
            unchanged += 1
            continue
        if ident in ("01","17") or first<=i<=last or not start<=i<end:
            raise ValueError(f"{ident} F{i}: variation outside model-generated interpolation")
        different += 1
        fg = (x[...,3]>0)|(y[...,3]>0)
        def composite(rgba):
            data = rgba[fg].astype(np.int32)
            return (data[:,:3]*data[:,3:]+background*(255-data[:,3:])+127)//255
        delta = np.abs(composite(x)-composite(y))
        worst_channel = max(worst_channel,int(delta.max()))
        worst_mean = max(worst_mean,float(delta.mean()))
        changed_channels += int(np.count_nonzero(delta))
    return {"id":ident,"exact_frames":unchanged,"different_gpu_transition_frames":different,
            "worst_single_frame_mean_subject_rgb":worst_mean,"max_single_subject_rgb_channel":worst_channel,
            "changed_subject_rgb_channels":changed_channels}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("selected","trial","out"):
        parser.add_argument("--"+name, required=True, type=Path)
    parser.add_argument("--workers",type=int,default=3)
    args = parser.parse_args()
    roots = [p.parent for p in (args.selected,args.trial)]
    catalogs = [json.loads(p.read_bytes()) for p in (args.selected,args.trial)]
    if any(not c["complete"] for c in catalogs) or (
        [a["id"] for a in catalogs[0]["actions"]] != [a["id"] for a in catalogs[1]["actions"]]
    ):
        raise ValueError("Both complete catalogs must cover the same actions in order")
    background = np.array([241,228,206],np.int32)
    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        rows = list(pool.map(lambda pair: compare(pair,catalogs,roots,background),
                             zip(catalogs[0]["actions"],catalogs[1]["actions"],strict=True)))
    report = {"reference":"approved publication","trial":"fresh CUDA inference",
              "display_rgb_background":background.tolist(),"records":rows,"assets":len(rows),
              "identical_whole_sequences":sum(r["different_gpu_transition_frames"]==0 for r in rows),
              "exact_frames":sum(r["exact_frames"] for r in rows),
              "different_gpu_transition_frames":sum(r["different_gpu_transition_frames"] for r in rows),
              "max_of_individual_frame_mean_subject_rgb_absolute_error":max(r["worst_single_frame_mean_subject_rgb"] for r in rows),
              "max_single_subject_rgb_channel":max(r["max_single_subject_rgb_channel"] for r in rows)}
    args.out.parent.mkdir(parents=True,exist_ok=True)
    tmp = args.out.with_suffix(".part")
    tmp.write_text(json.dumps(report,indent=1)+"\n",encoding="utf8")
    tmp.replace(args.out)


if __name__ == "__main__":
    main()
