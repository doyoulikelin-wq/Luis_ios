"""Screen every native RGBA frame and save spatially tracked, evidence-bound edge events."""
import argparse
from concurrent.futures import ProcessPoolExecutor
import csv
from functools import partial
import hashlib
import json
from pathlib import Path
import sys
import cv2
import numpy as np
from PIL import Image, ImageDraw

HERE=Path(__file__).resolve().parent
sys.path.insert(0,str(HERE.parent/"character_video"))
from atlas import atlas_digest, iter_frames, resolve_root
from edge_metrics import composite, measure

KINDS=("shadow","rim","grid")
RULE_PATH=HERE/"edge-rules.json"
RULES=json.loads(RULE_PATH.read_bytes())


def near(a,b,margin):
    ax,ay,aw,ah=a
    bx,by,bw,bh=b
    return ax<=bx+bw+margin and bx<=ax+aw+margin and ay<=by+bh+margin and by<=ay+ah+margin


def events(metrics,kind,rules):
    groups=[]
    run=[]
    for frame,row in enumerate(metrics):
        v=row[kind]
        if v["score"]<rules[kind]["threshold"]:
            if run:
                groups.append(run)
                run=[]
            continue
        if run and not near(v["box"],run[-1][1]["box"],rules["spatial_tracking_margin"]):
            groups.append(run)
            run=[]
        run.append((frame,v))
    if run:
        groups.append(run)
    found=[]
    for group in groups:
        i,v=max(group,key=lambda item:item[1]["score"])
        if len(group)>=rules["min_frames"] or v["score"]>=rules[kind]["threshold"]*rules["single_frame_multiplier"]:
            found.append(dict(kind=kind,first=group[0][0],last=group[-1][0],peak=i,**v))
    return found


def scan(c,root,cat,out):
    cv2.setNumThreads(1)
    metrics=[measure(im,RULES) for _,im in iter_frames(c,root,cat)]
    if len(metrics)!=c["length"]:
        raise ValueError(f"Wrong frame count {c['id']}")
    reports={kind:events(metrics,kind,RULES) for kind in KINDS}
    peaks={kind:max(v[kind]["score"] for v in metrics) for kind in KINDS}
    with (out/"逐帧"/(c["id"]+".csv")).open("w",encoding="utf-8-sig",newline="") as f:
        writer=csv.writer(f)
        writer.writerow(["frame","seconds",*[kind+"_"+s for kind in KINDS for s in ("score","xywh")]])
        for i,row in enumerate(metrics):
            writer.writerow([i,round(i/cat["fps"],4),*[value for kind in KINDS for value in
                             (row[kind]["score"],str(row[kind]["box"] or ""))]])
    return dict(id=c["id"],name=c["name"],frames=len(metrics),atlas_sha256=atlas_digest(c),peaks=peaks,events=reports)


def strip(clip,root,cat,event,target):
    frame=event["peak"]
    indices=list(dict.fromkeys([max(0,frame-1),frame,min(clip["length"]-1,frame+1)]))
    zoom=2
    x,y,w,h=event["box"]
    xy=(max(0,x-10),max(0,y-10),min(cat["width"],x+w+10),min(cat["height"],y+h+10))
    cw,ch=xy[2]-xy[0],xy[3]-xy[1]
    tw=max(166,cw*zoom); th=ch*zoom
    sheet=Image.new("RGB",(len(indices)*tw,30+2*(th+21)),(244,243,239))
    draw=ImageDraw.Draw(sheet)
    draw.text((5,5),f"{clip['id']} {event['kind']} | native xywh {x},{y},{w},{h} | {zoom}x nearest",fill="black")
    for i,img in iter_frames(clip,root,cat):
        if i not in indices:
            continue
        for j,bg in enumerate(((245,239,224),(28,33,45))):
            tile=Image.fromarray(composite(np.asarray(img.crop(xy)),bg)).resize((cw*zoom,th),Image.Resampling.NEAREST)
            tx=indices.index(i)*tw; ty=30+j*(th+21)
            sheet.paste(tile,(tx,ty))
            draw.text((tx+3,ty+th+1),f"F{i}   {i/cat['fps']:.3f}s",fill="black")
    sheet.save(target)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--catalog",required=True,type=Path)
    p.add_argument("--atlas",type=Path)
    p.add_argument("--out",required=True,type=Path)
    p.add_argument("--workers",type=int,default=4)
    p.add_argument("--ids",nargs="+")
    args=p.parse_args()
    cat=json.loads(args.catalog.read_bytes())
    if [cat["width"],cat["height"]]!=RULES["canvas"] or cat["fps"]!=RULES["fps"]:
        p.error("Expected native 640 x 360 at 24 fps")
    clips=[c for c in cat["actions"] if not args.ids or c["id"] in args.ids]
    if not clips or (args.ids and set(args.ids)!={c["id"] for c in clips}):
        p.error("Requested action missing")
    root=resolve_root(args.atlas or args.catalog.parent)
    out=args.out; (out/"逐帧").mkdir(exist_ok=True,parents=True); (out/"证据").mkdir(exist_ok=True)
    work=partial(scan,root=root,cat=cat,out=out)
    with ProcessPoolExecutor(max_workers=args.workers) as pool:
        rows=list(pool.map(work,clips))
    worst={}
    all_events=[]
    for row in rows:
        for kind,group in row["events"].items():
            for ev in group:
                all_events.append(dict(id=row["id"],name=row["name"],**ev))
            if group:
                best=max(group,key=lambda v:v["score"])
                worst.setdefault(kind,[]).append((row["id"],best))
    lookup={c["id"]:c for c in clips}
    for kind,items in worst.items():
        for ident,event in sorted(items,key=lambda pair:-pair[1]["score"])[:6]:
            name=f"{ident}-{kind}-F{event['peak']}.png"
            strip(lookup[ident],root,cat,event,out/"证据"/name)
            event["evidence"]="证据/"+name
    positives={kind:sum(bool(r["events"][kind]) for r in rows) for kind in KINDS}
    report=dict(contract=RULES["version"],rule_sha256=hashlib.sha256(RULE_PATH.read_bytes()).hexdigest(),
                catalog_sha256=hashlib.sha256(args.catalog.read_bytes()).hexdigest(),actions=len(rows),
                frames=sum(row["frames"] for row in rows),alerted_actions=positives,items=rows)
    (out/"edge-report.json").write_text(json.dumps(report,ensure_ascii=False,indent=1),encoding="utf8")
    with (out/"edge-events.csv").open("w",encoding="utf-8-sig",newline="") as f:
        writer=csv.writer(f)
        writer.writerow(["动作","名称","类别","首帧","末帧","峰值帧","起始秒","结束秒(含该帧)","峰值指标","位置xywh"])
        for ev in all_events:
            writer.writerow([ev["id"],ev["name"],ev["kind"],ev["first"],ev["last"],ev["peak"],round(ev["first"]/24,3),round(ev["last"]/24,3),ev["score"],str(ev["box"])])
    print(json.dumps(dict(actions=len(rows),frames=report["frames"],signals=positives,events=len(all_events))))

if __name__=="__main__":
    main()
