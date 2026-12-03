"""Reopen the delivered isolated PNGs and review masks and compare against the approved atlas."""
import argparse
import hashlib
import json
from pathlib import Path
import sys

import av
import numpy as np
from PIL import Image

HERE=Path(__file__).resolve().parent
sys.path.insert(0,str(HERE.parent/"character_video"))
from atlas import atlas_digest,iter_frames
from edge_metrics import measure
from edge_scan import events


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--catalog",required=True,type=Path)
    p.add_argument("--trials",required=True,type=Path)
    args=p.parse_args()
    cat=json.loads(args.catalog.read_bytes())
    rules=json.loads((HERE/"edge-rules.json").read_bytes())
    records={}
    for ident in ("16","29"):
        clip=next(c for c in cat["actions"] if c["id"]==ident)
        folder=args.trials/ident
        trial=json.loads((folder/"trial.json").read_bytes())
        audit=json.loads((args.catalog.parent/"audit"/f"{ident}.json").read_bytes())
        if trial["atlas_sha256"]!=atlas_digest(clip):
            raise ValueError(f"Unexpected source catalog for {ident}")
        counts=dict(changed_pixels=0,outside_mask=0,guard_pixels_changed=0)
        src_hash,fix_hash=hashlib.sha256(),hashlib.sha256()
        sequences=[[],[]]
        changed=[]
        for i,src in iter_frames(clip,args.catalog.parent,cat):
            s=np.asarray(src)
            with Image.open(folder/f"rgba/{i:03d}.png") as f: a=np.asarray(f.convert("RGBA"))
            with Image.open(folder/f"mask/{i:03d}.png") as f: mask=np.asarray(f.convert("L"))>0
            src_hash.update(s);fix_hash.update(a)
            different=np.any(a!=s,axis=2)
            counts["changed_pixels"]+=int(different.sum())
            counts["outside_mask"]+=int((different&~mask).sum())
            if i<audit["entry_guard"]["frames"] or i>=clip["length"]-audit["exit_guard"]["frames"]:
                counts["guard_pixels_changed"]+=int(different.sum())
            if different.any(): changed.append(i)
            if ident=="29":
                for seq,ar in zip(sequences,(s,a)):
                    seq.append(measure(Image.fromarray(ar),rules))
        if (counts["outside_mask"] or counts["guard_pixels_changed"] or src_hash.hexdigest()!=trial["source_rgba_sha256"]
                or fix_hash.hexdigest()!=trial["candidate_rgba_sha256"] or changed!=trial["changed_frames"]):
            raise ValueError(f"Independent reconstruction differs for {ident}")
        media=list(folder.glob("*.mp4"))
        if len(media)!=1:raise ValueError(f"Expected one comparison MP4 for {ident}")
        with av.open(media[0]) as video:
            stream=video.streams.video[0]
            fps=float(stream.average_rate)
            times=[float(frame.pts*frame.time_base) for frame in video.decode(video=0)]
        if len(times)!=len(list((folder/"rgba").glob("*.png"))) or len(times)!=clip["length"] or fps!=24:
            raise ValueError(f"Incorrect review video timing for {ident}")
        if max(abs(t-i/fps) for i,t in enumerate(times))>1.e-6:
            raise ValueError(f"Unexpected timestamp in {ident} comparison video")
        row=dict(**counts,authoritative_sha256=src_hash.hexdigest(),trial_sha256=fix_hash.hexdigest(),
                 changed_frames=changed,frames_decoded=len(times),native_guard_frames=audit["entry_guard"]["frames"]+audit["exit_guard"]["frames"])
        if ident=="29":
            row["whole_frame_rim_events"]={s:events(seq,"rim",rules) for s,seq in zip(("before","after"),sequences)}
        records[ident]=row
    (args.trials/"已导出试修像素核验.json").write_text(json.dumps(records,ensure_ascii=False,indent=2)+"\n",encoding="utf8")


if __name__=="__main__":
    main()
