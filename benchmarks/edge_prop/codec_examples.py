"""Render native crops from one checked atlas and its two encoded files on the same matte."""
import argparse
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont
from codec_edges import BG, atlas_digest, decoded, iter_frames, reference_view, sha


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("catalog","media-index","out"):
        p.add_argument("--"+key,type=Path,required=True)
    p.add_argument("--font",type=Path)
    args=p.parse_args()
    cat=json.loads(args.catalog.read_bytes())
    media=json.loads(args.media_index.read_bytes())
    report=json.loads((args.out/"codec.json").read_bytes())
    if sha(args.catalog)!=report["catalog_sha256"] or sha(args.media_index)!=report["media_index_sha256"]:
        p.error("Run codec_edges.py with the same catalog and media first")
    clips={c["id"]:c for c in cat["actions"]}
    files={r["id"]:r for r in media["actions"]}
    peak=max(report["rows"],key=lambda r:r["max_grid"])
    x,y=peak["grid_xy"]
    selected=[("16",43,(251,215,355,300)),("111",63,(275,299,379,355)),
              (peak["id"],peak["grid_frame"],(max(0,x-24),max(0,y-16),min(cat["width"],x+80),min(cat["height"],y+69)))]
    output=args.out/"证据"
    output.mkdir(exist_ok=True)
    font=ImageFont.truetype(str(args.font),17) if args.font else ImageFont.load_default()
    for ident,frame,box in selected:
        clip=clips[ident]
        row=files[ident]
        if row["atlas_sha256"]!=atlas_digest(clip):
            raise ValueError(ident)
        orig=next(im for i,im in iter_frames(clip,args.catalog.parent,cat) if i==frame)
        views=[Image.fromarray(reference_view(orig))]
        for k in ("preview","transparent"):
            spec=row["media"][k]
            path=args.media_index.parent/spec["file"]
            if sha(path)!=spec["sha256"]: raise ValueError(path)
            reader=decoded(path,k=="transparent",cat["fps"])
            try:
                rgb,a=next(im for i,im in enumerate(reader) if i==frame)
                image=Image.fromarray(rgb)
                if a is not None:
                    image.putalpha(Image.fromarray(a))
                    image=Image.fromarray(reference_view(image))
                views.append(image)
            finally:
                reader.close()
        w,h=(box[2]-box[0])*3,(box[3]-box[1])*3
        board=Image.new("RGB",(3*w, h+33), BG)
        draw=ImageDraw.Draw(board)
        for j,(im,title) in enumerate(zip(views,("RGBA atlas","MP4","WebM"))):
            draw.text((j*w+6,5),f"{ident}  F{frame}   {title}",font=font,fill=(42,39,36))
            board.paste(im.crop(box).resize((w,h),Image.Resampling.NEAREST),(j*w,33))
        board.save(output/f"{ident}-F{frame}-图集与成片.png")


if __name__=="__main__":
    main()
