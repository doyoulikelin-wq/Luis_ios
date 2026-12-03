"""Repair the measured F63/F64 shadow corner on a separate derivative. Preserve the subject."""
import argparse
import hashlib
import json
from pathlib import Path
import cv2
import numpy as np
from PIL import Image,ImageDraw,ImageFont
from edge_scan import atlas_digest, iter_frames, resolve_root
from edge_metrics import composite
from edge_rect import rectangle

ROI=(293,302,398,347)
TARGET_CATALOG_ID="111"
TARGET_ATLAS_SHA="b97d2ef9cc22ea88951a83157ba63d02db957a4d3bbebda915fcaa31afe25527"


def repair(rgba):
    x0,y0,x1,y1=ROI
    patch=rgba[y0:y1,x0:x1]
    rgb=patch[...,:3].astype(np.float32); a=patch[...,3].astype(np.float32)
    r,g,b=cv2.split(rgb)
    floor=(r>=84)&(g>=86)&(abs(r-g)<=19)&(g>=b+2)&(b>=65)
    # Blue shoes, black linework and antialiased shoe borders stay untouched.
    forbidden=(~floor)&(a>=10)
    protected=cv2.dilate(forbidden.astype(np.uint8),np.ones((5,5),np.uint8)).astype(bool)
    donors=(floor & ~protected).astype(np.float32)
    # Reconstruct a continuous narrow strip crossing both measured seams.
    # End points fall off continuously. No global blur or alpha erosion.
    seam=np.ones(a.shape,np.uint8)
    cv2.line(seam,(305-x0,315-y0),(305-x0,335-y0),0,1)
    cv2.line(seam,(305-x0,335-y0),(388-x0,335-y0),0,1)
    weight=np.clip(1-cv2.distanceTransform(seam,cv2.DIST_L2,5)/9,0,1)
    weight=(weight*weight*(3-2*weight))*donors
    gaussian=lambda x:cv2.GaussianBlur(x,(0,0),4.5)
    denom=gaussian(donors)
    aa=gaussian(a*donors)/np.maximum(denom,1e-5)
    ca=rgb*a[...,None]
    cc=gaussian(ca*donors[...,None])/np.maximum(denom[...,None],1e-5)
    result=rgba.copy()
    target=result[y0:y1,x0:x1]
    # Limit the transition to this small ring; opaque ground away from it is intact.
    aa=a*(1-weight)+aa*weight
    cc=ca*(1-weight[...,None])+cc*weight[...,None]
    mask=weight>0
    target[mask,:3]=np.clip(np.rint(cc[mask]/np.maximum(aa[mask,None],1e-5)),0,255).astype(np.uint8)
    target[mask,3]=np.clip(np.rint(aa[mask]),0,255).astype(np.uint8)
    editable=np.zeros(rgba.shape[:2],bool);editable[y0:y1,x0:x1]=mask
    return result,editable


def step_stats(frame):
    a=frame[...,3].astype(np.int16)
    return dict(vertical_median=float(np.median(abs(a[315:335,305]-a[315:335,304]))),
                horizontal_median=float(np.median(abs(a[335,306:374]-a[334,306:374]))))


def panel(frame,after,idx,font):
    canv=Image.new("RGB",(720,508),(244,240,232))
    d=ImageDraw.Draw(canv)
    for col,p in enumerate((frame,after)):
        left=col*360
        d.text((left+10,4),("原版" if col==0 else "局部修复试样")+f"  F{idx}  {idx/24:.2f}s",font=font,fill="#15243e")
        for j,bg in enumerate(((245,239,224),(28,33,45))):
            piece=p[285:351,267:429]
            view=Image.fromarray(composite(piece,bg)).resize((324,132),Image.Resampling.NEAREST)
            canv.paste(view,(left+16,198+j*149))
        whole=Image.fromarray(composite(p,(245,239,224))).resize((288,162),Image.Resampling.LANCZOS)
        canv.paste(whole,(left+36,28))
    return canv


def main():
    import av
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--catalog",type=Path,required=True);p.add_argument("--out",type=Path,required=True)
    p.add_argument("--atlas",type=Path);p.add_argument("--font",type=Path)
    args=p.parse_args();cat=json.loads(args.catalog.read_bytes());root=resolve_root(args.atlas or args.catalog.parent)
    c=next(c for c in cat["actions"] if c["id"]==TARGET_CATALOG_ID)
    if atlas_digest(c)!=TARGET_ATLAS_SHA:
        p.error("The reviewed action 111 differs. Localize the corner on the new edition first.")
    font=ImageFont.truetype(str(args.font),15) if args.font else ImageFont.load_default()
    args.out.mkdir(exist_ok=True,parents=True)
    before_sha=hashlib.sha256();after_sha=hashlib.sha256()
    records=[];different=0
    clipfile=args.out/"111-树下阴影直角-原速对照.mp4"
    with av.open(str(clipfile),"w") as movie:
        stream=movie.add_stream("libx264",rate=24);stream.width=720;stream.height=508;stream.pix_fmt="yuv420p"
        stream.options={"crf":"15","preset":"veryfast"}
        for i,im in iter_frames(c,root,cat):
            rgba=np.asarray(im); after=rgba
            if i in (63,64):
                after,mask=repair(rgba)
                changed=np.any(rgba!=after,axis=2)
                if np.any(changed&~mask):raise AssertionError("Protected pixels changed")
                delta=int(changed.sum());different+=1 if delta else 0
                img=Image.fromarray(after);img.save(args.out/f"111-F{i}-candidate.png")
                Image.fromarray((mask*255).astype(np.uint8)).save(args.out/f"111-F{i}-editable.png")
                records.append(dict(frame=i,changed_pixels=delta,protected_pixels=int((~mask).sum()),
                                    outside_mask_mismatches=0,before=step_stats(rgba),after=step_stats(after),
                                    roi_before_top_corner=rectangle(im.crop(ROI)),roi_after_top_corner=rectangle(img.crop(ROI)),
                                    before_top_corner=rectangle(im),after_top_corner=rectangle(img),
                                    protected_sha256=hashlib.sha256(after[~mask].tobytes()).hexdigest()))
            before_sha.update(rgba.tobytes());after_sha.update(after.tobytes())
            if 36<=i<=91:
                sample=panel(rgba,after,i,font)
                if i in (62,63,64,65):sample.save(args.out/f"111-F{i}-comparison.png")
                frame=av.VideoFrame.from_image(sample)
                for packet in stream.encode(frame):movie.mux(packet)
        for packet in stream.encode():movie.mux(packet)
    with av.open(str(clipfile)) as movie:
        decoded=sum(1 for _ in movie.decode(video=0))
    assert decoded==56 and different==2
    proof=dict(id=c["id"],name=c["name"],atlas_sha256=atlas_digest(c),entry=c["entry"],resume=c["resume"],
               native_frames=c["length"],identical_full_frames=c["length"]-different,roi_xyxy=ROI,records=records,
               before_rgba_sha256=before_sha.hexdigest(),after_rgba_sha256=after_sha.hexdigest(),
               preview_frames=decoded,preview_source_range=[36,91],preview_fps=24,
               preview_sha256=hashlib.sha256(clipfile.read_bytes()).hexdigest())
    (args.out/"111-pilot.json").write_text(json.dumps(proof,ensure_ascii=False,indent=1),encoding="utf8")
    print(json.dumps(records,ensure_ascii=False))

if __name__=="__main__": main()
