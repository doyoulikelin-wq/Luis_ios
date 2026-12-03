"""Recolor the confirmed F104 sweat-drop flash from neighboring native drop pigments; preserve alpha."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

import cv2
import numpy as np
from PIL import Image,ImageDraw,ImageFont

from prop_scan import write_json,iter_frames,atlas_digest,resolve_root

APPROVED_SOURCE="72b13d5db1e14d3706277e7f4042b712d4f77f27512ab1a5cbc4f92cd2ee42da"
TARGET=104
ROI=(389,122,413,148)
TRAINING=[(103,(413,117,441,138)),(105,(392,121,421,142))]


def local_component(array,box):
    x,y,X,Y=box
    patch=array[y:Y,x:X]
    n,lab,stats,_=cv2.connectedComponentsWithStats((patch[:,:,3]>=64).astype("uint8"))
    if n<2: raise ValueError("No sweat droplet")
    group=1+np.argmax(stats[1:,4])
    mask=(lab==group)
    # Include weak fringe only immediately around the selected component.
    grow=cv2.dilate(mask.astype("uint8"),np.ones((3,3),np.uint8),iterations=2)>0
    support=(grow & (patch[:,:,3]>0))
    return patch,mask,support


def warp_native_pigment(target,borrowed):
    """Use fractional column position and local stroke thickness to transport the donor color only."""
    roi,mask,support=target
    donor,valid,_=borrowed
    ty,tx=np.where(mask);sy,sx=np.where(valid)
    left,right=tx.min(),tx.max()
    sleft,sright=sx.min(),sx.max()
    px=np.empty(mask.shape,dtype=np.float32);py=px.copy()
    for x in range(mask.shape[1]):
        tx=int(np.clip(x,left,right))
        u=np.interp(tx,[left,right],[sleft,sright])
        sampled=int(round(u))
        targets=np.flatnonzero(mask[:,tx])
        donors=np.flatnonzero(valid[:,sampled])
        if not len(targets) or not len(donors):
            raise ValueError("Disconnected drop column")
        v=np.clip((np.arange(mask.shape[0])-targets[0])/max(1,targets[-1]-targets[0]),0,1)
        px[:,x]=u
        py[:,x]=donors[0]+v*(donors[-1]-donors[0])
    # A valid color is needed at a transparent margin when bilinear interpolation reads its neighbor.
    _,near=cv2.distanceTransformWithLabels((~valid).astype("uint8"),cv2.DIST_L2,5,labelType=cv2.DIST_LABEL_PIXEL)
    palette=np.empty((int(near.max())+1,3),"uint8");palette[near[valid]]=donor[:,:,:3][valid]
    color=palette[near]
    return cv2.remap(color,px,py,cv2.INTER_LINEAR)


def apply(frames):
    raw=frames[TARGET]; new=raw.copy()
    target=local_component(raw,ROI)
    swatches=[warp_native_pigment(target,local_component(frames[i],box)) for i,box in TRAINING]
    rgb=np.rint(np.mean(swatches,axis=0)).astype("uint8")
    x,y,X,Y=ROI
    dst=new[y:Y,x:X,:3]
    dst[target[2]]=rgb[target[2]]
    return new


def deep_pixels(frame,box):
    x,y,X,Y=box
    patch=frame[y:Y,x:X]
    return int(((patch[:,:,:3].max(2)<100)&(patch[:,:,3]>=128)).sum())


def flat(rgba,bg=(203,211,217)):
    im=Image.fromarray(rgba);out=Image.new("RGB",im.size,bg);out.paste(im,mask=im.getchannel("A"));return out


def proof(frames,adjusted,out,font):
    box=(370,99,457,161)
    page=Image.new("RGB",(174*5,158*3+42),"white");d=ImageDraw.Draw(page)
    for j,f in enumerate(range(102,107)):
        for k,(label,color,patched) in enumerate([("原版",(203,211,217),False),("试修",(203,211,217),True),
                                                  ("试修 · 深底",(48,53,62),True)]):
            data=adjusted if patched and f==TARGET else frames[f]
            im=flat(data,color).crop(box).resize((174,124),Image.Resampling.NEAREST)
            page.paste(im,(174*j,k*158+26));d.text((174*j+4,k*158+3),f"{label}  F{f}",font=font,fill="black")
    d.text((6,474),"保持当前汗滴全部透明度与轮廓。F104 更换色料，F102、103、105、106 保持原像素。",font=font,fill="black")
    page.save(out/"39-五帧原生比例与放大.png")


def preview(frames,adjusted,args,font):
    # A full-speed context run, then the affected seconds repeated at 4x slow speed.
    box=(325,77,490,190);samples=list(range(84,125))+[f for f in range(99,111) for _ in range(4)]
    W,H=660,274
    movie=args.out/"39-汗滴原版与修复对照.mp4"
    cmd=[args.ffmpeg,"-v","error","-y","-f","rawvideo","-pix_fmt","rgb24","-s",f"{W}x{H}","-r","24",
         "-i","-","-an","-c:v","libx264","-preset","medium","-crf","15","-pix_fmt","yuv420p","-movflags","+faststart",str(movie)]
    with subprocess.Popen(cmd,stdin=subprocess.PIPE) as process:
        for j,f in enumerate(samples):
            page=Image.new("RGB",(W,H),"white");d=ImageDraw.Draw(page)
            for k,data in enumerate((frames[f],adjusted if f==TARGET else frames[f])):
                im=flat(data).crop(box).resize((330,226),Image.Resampling.NEAREST);page.paste(im,(k*330,30))
                d.text((k*330+9,6),("原版" if k==0 else "试修")+f"   F{f}　"+("原速" if j<41 else "四倍慢放"),font=font,fill="black")
            process.stdin.write(page.tobytes())
        process.stdin.close()
        if process.wait():raise ValueError("Unable to encode comparison")
    cap=cv2.VideoCapture(str(movie));count=0
    while cap.read()[0]:
        count+=1
    cap.release()
    if count!=len(samples):raise ValueError("Incomplete comparison")
    return {"frames":count,"sha256":hashlib.sha256(movie.read_bytes()).hexdigest()}


def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument("--catalog",type=Path,required=True)
    ap.add_argument("--out",type=Path,required=True);ap.add_argument("--ffmpeg",default="ffmpeg")
    ap.add_argument("--font",type=Path,help="Font with Chinese glyphs")
    args=ap.parse_args();args.out.mkdir(parents=True,exist_ok=True)
    cat=json.loads(args.catalog.read_bytes());clip=next(c for c in cat["actions"] if c["id"]=="39")
    if atlas_digest(clip)!=APPROVED_SOURCE: raise ValueError("39 trial requires the reviewed source atlas")
    frames=[np.asarray(im) for _,im in iter_frames(clip,resolve_root(args.catalog.parent),cat)]
    fixed=apply(frames)
    x,y,X,Y=ROI
    changed=np.any(frames[TARGET]!=fixed,axis=2)
    outside=changed.copy();outside[y:Y,x:X]=False
    before=deep_pixels(frames[TARGET],ROI);after=deep_pixels(fixed,ROI)
    protected=len(frames)-1
    if before!=68 or after or outside.any() or np.any(frames[TARGET][:,:,3]!=fixed[:,:,3]):
        raise ValueError("Unexpected count or drawing protection failure")
    font=ImageFont.truetype(str(args.font),16) if args.font else ImageFont.load_default()
    proof(frames,fixed,args.out,font)
    # Single edited native frame and the bound original catalog reconstruct the complete trial.
    dest=args.out/"F104-试修.png";Image.fromarray(fixed).save(dest)
    a,b=hashlib.sha256(),hashlib.sha256();same=[]
    for i,data in enumerate(frames):
        result=np.array(Image.open(dest)) if i==TARGET else data
        a.update(data);b.update(result);same.append(bool(np.array_equal(data,result)))
    if sum(same)!=protected:raise ValueError("Other frames changed")
    video=preview(frames,fixed,args,font)
    stats={"id":"39","atlas_sha256":APPROVED_SOURCE,"roi":list(ROI),"frame":TARGET,"seconds":TARGET/24,
           "dark_opaque_pixels_before":before,"dark_opaque_pixels_after":after,"changed_pixels":int(changed.sum()),
           "changed_pixels_outside_region":int(outside.sum()),"alpha_changed_pixels":int(np.sum(frames[TARGET][:,:,3]!=fixed[:,:,3])),
           "unchanged_other_frames":protected,"trial_frames":len(frames),"source_rgba_sha256":a.hexdigest(),
           "trial_rgba_sha256":b.hexdigest(),"preview":video,"native_patch_sha256":hashlib.sha256(dest.read_bytes()).hexdigest()}
    write_json(args.out/"trial.json",stats);print(stats)


if __name__=="__main__":
    main()
