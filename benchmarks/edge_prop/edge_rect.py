"""Recall perpendicular discontinuities inside translucent alpha, independent of codec grids."""
import argparse
from concurrent.futures import ProcessPoolExecutor
from functools import partial
import csv
import hashlib
import json
from pathlib import Path
import cv2
import numpy as np
from edge_scan import atlas_digest, iter_frames, resolve_root, strip


RULE=dict(version="native-alpha-right-angle-1",alpha_min=10,alpha_max=249,alpha_step=15,
          min_leg=12,max_gap=2,corner_tolerance=3,min_long_leg=18)


def legs(alpha):
    a=alpha.astype(np.int16)
    b=a[:,:-1]; c=a[:,1:]
    raw=((np.minimum(b,c)>=RULE["alpha_min"]) & (np.maximum(b,c)<=RULE["alpha_max"])
         & (abs(c-b)>=RULE["alpha_step"]))
    mask=np.pad(raw,((0,0),(1,0))).astype(np.uint8)
    mask=cv2.morphologyEx(mask,cv2.MORPH_CLOSE,np.ones((RULE["max_gap"]+1,1),np.uint8))
    mask=cv2.morphologyEx(mask,cv2.MORPH_OPEN,np.ones((RULE["min_leg"],1),np.uint8))
    _,_,stats,_=cv2.connectedComponentsWithStats(mask,connectivity=8)
    return [tuple(map(int,s[:4])) for s in stats[1:] if s[3]>=RULE["min_leg"] and s[2]<=3]


def rectangle(img):
    b=img.getchannel("A").getbbox()
    if not b: return None
    x0,y0=max(0,b[0]-3),max(0,b[1]-3)
    a=np.asarray(img.getchannel("A").crop((x0,y0,min(img.width,b[2]+3),min(img.height,b[3]+3))))
    vertical=legs(a)
    if not vertical: return None
    horizontal=[(y,x,h,w) for x,y,w,h in legs(a.T)]
    candidates=[]
    for x,y,w,h in vertical:
        for hx,hy,hw,hh in horizontal:
            tol=RULE["corner_tolerance"]
            if (min(abs(x-hx),abs(x-(hx+hw-1)))>tol or
                min(abs(hy-y),abs(hy-(y+h-1)))>tol or max(hw,h)<RULE["min_long_leg"]):
                continue
            left,top=min(x,hx),min(y,hy)
            candidates.append(dict(score=h+hw,box=[x0+left,y0+top,max(x+w,hx+hw)-left,max(y+h,hy+hh)-top],
                                   corner=[x0+x,y0+hy],vertical_px=h,horizontal_px=hw))
    return max(candidates,key=lambda v:v["score"]) if candidates else None


def scan(clip,cat,root):
    cv2.setNumThreads(1)
    alerts=[]
    frames=0
    for i,img in iter_frames(clip,root,cat):
        frames+=1
        hit=rectangle(img)
        if hit: alerts.append(dict(frame=i,**hit))
    repeats=[[a["frame"],b["frame"]] for a,b in zip(alerts,alerts[1:])
             if b["frame"]==a["frame"]+1 and max(abs(i-j) for i,j in zip(a["corner"],b["corner"]))<=3]
    return dict(id=clip["id"],name=clip["name"],frames=frames,atlas_sha256=atlas_digest(clip),
                hits=alerts,consecutive_nearby_peak_pairs=repeats)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--catalog",type=Path,required=True)
    p.add_argument("--atlas",type=Path)
    p.add_argument("--out",type=Path,required=True)
    p.add_argument("--workers",type=int,default=4)
    args=p.parse_args()
    cat=json.loads(args.catalog.read_bytes()); root=resolve_root(args.atlas or args.catalog.parent)
    if (cat["width"],cat["height"],cat["fps"])!=(640,360,24):
        p.error("Expected 640 x 360 at 24 fps")
    args.out.mkdir(parents=True,exist_ok=True)
    (args.out/"证据").mkdir(exist_ok=True)
    clips=cat["actions"]
    with ProcessPoolExecutor(max_workers=args.workers) as pool:
        rows=list(pool.map(partial(scan,cat=cat,root=root),clips))
    for row,clip in zip(rows,clips):
        if not row["hits"]: continue
        hit=max(row["hits"],key=lambda v:v["score"])
        file="证据/"+row["id"]+"-alpha-corner-F"+str(hit["frame"])+".png"
        strip(clip,root,cat,dict(kind="alpha corner",peak=hit["frame"],box=hit["box"]),args.out/file)
        row["peak_evidence"]=file
    report=dict(rule=RULE,actions=len(rows),frames=sum(r["frames"] for r in rows),
                catalog_sha256=hashlib.sha256(args.catalog.read_bytes()).hexdigest(),items=rows)
    (args.out/"edge-rect.json").write_text(json.dumps(report,ensure_ascii=False,indent=1),encoding="utf8")
    with (args.out/"edge-rect.csv").open("w",newline="",encoding="utf-8-sig") as f:
        w=csv.writer(f);w.writerow(["动作","名称","帧","秒","角点xy","竖边px","横边px"])
        for r in rows:
            for h in r["hits"]:
                w.writerow([r["id"],r["name"],h["frame"],round(h["frame"]/24,3),h["corner"],h["vertical_px"],h["horizontal_px"]])
    print(report["actions"],report["frames"],[(r["id"],len(r["hits"])) for r in rows if r["hits"]])

if __name__=="__main__": main()
