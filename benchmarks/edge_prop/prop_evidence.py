"""Export fixed-scale evidence of the physical paper and the single-frame sweat flash."""
import argparse
import json
from pathlib import Path
import cv2
from PIL import Image,ImageDraw,ImageFont
from prop_scan import P,iter_frames,resolve_root,phase_at,paper_inset,reference_summary


def source_frames(path,ids):
    capture=cv2.VideoCapture(str(path));out={}
    for i in range(max(ids)+1):
        ok,im=capture.read()
        if not ok:raise ValueError("Missing reference frame")
        if i in ids:out[i]=Image.fromarray(cv2.cvtColor(im,cv2.COLOR_BGR2RGB))
    capture.release()
    return out


def matte(im,bg):
    canvas=Image.new("RGB",im.size,bg);canvas.paste(im,mask=im.getchannel("A"));return canvas


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for key in ("catalog","motion16","motion39","production39","out"):
        ap.add_argument("--"+key,type=Path,required=True)
    ap.add_argument("--font",type=Path);args=ap.parse_args()
    reference_summary(args.motion16)
    args.out.mkdir(parents=True,exist_ok=True)
    font=ImageFont.truetype(str(args.font),15) if args.font else ImageFont.load_default()
    cat=json.loads(args.catalog.read_bytes());root=resolve_root(args.catalog.parent)
    index={c["id"]:c for c in cat["actions"]}
    labels=[(43,38),(60,55),(78,73),(96,91)]
    draw16={i:im for i,im in iter_frames(index["16"],root,cat) if i in dict(labels)}
    refs=source_frames(args.motion16,{v for _,v in labels})
    paper=Image.new("RGB",(4*302,3*262),"white");d=ImageDraw.Draw(paper)
    for col,(f,r) in enumerate(labels):
        rb=paper_inset(f,phase_at(f))
        x,y=(rb[0]+rb[2])//2,(rb[1]+rb[3])//2;box=(x-59,y-46,x+60,y+47)
        for row,(label,image) in enumerate([("原驱动",refs[r]),("发行 · 浅底",matte(draw16[f],(235,239,242))),
                                            ("发行 · 深底",matte(draw16[f],(45,61,73)))]):
            tile=image.crop(box).resize((298,232),Image.Resampling.NEAREST)
            paper.paste(tile,(col*302,row*262+24))
            d.text((col*302+4,row*262+3),f"{label}  F{r if row==0 else f}",font=font,fill="black")
    paper.save(args.out/"16-纸面深浅双底与驱动.png")
    record=json.loads(args.production39.read_bytes())
    shift=record["output_core_0based_half_open"][0]-record["source_core_0based_half_open"][0]
    ids=range(102,107)
    draw={i:im for i,im in iter_frames(index["39"],root,cat) if i in ids}
    refs=source_frames(args.motion39,{i-shift for i in ids});box=(365,96,474,175)
    page=Image.new("RGB",(5*226,4*196),"white");d=ImageDraw.Draw(page)
    for j,f in enumerate(ids):
        for k,(label,im) in enumerate([("发行 · 灰底",matte(draw[f],(201,208,214))),
                ("发行 · 白底",matte(draw[f],"white")),("驱动 · 黑底",refs[f-shift])]):
            page.paste(im.crop(box).resize((218,158),Image.Resampling.NEAREST),(j*226,k*196+26))
            d.text((j*226,k*196+3),f"{label}  F{f-shift if k==2 else f}",font=font,fill="black")
        im=matte(draw[f],(232,231,223));ImageDraw.Draw(im).rectangle(box,outline="red",width=3)
        page.paste(im.resize((226,127)),(j*226,3*196+25));d.text((j*226,3*196+2),"原帧裁切位置",font=font,fill="black")
    page.save(args.out/"39-汗滴来源与邻帧.png")


if __name__=="__main__":
    main()
