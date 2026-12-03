"""Render specified positive/negative examples at fixed native coordinates on two mattes."""
import argparse
import hashlib
import json
from pathlib import Path
import numpy as np
from PIL import Image,ImageDraw
from edge_scan import atlas_digest, iter_frames, resolve_root, strip
from edge_metrics import composite


def native_rows(clip,cat,root,out):
    ids=[*range(45,50),*range(78,83)]
    frames={i:im for i,im in iter_frames(clip,root,cat) if i in ids}
    for start in (45,78):
        sheet=Image.new("RGB",(5*260,2*385),(239,236,228));draw=ImageDraw.Draw(sheet)
        for idx in range(5):
            i=start+idx; native=frames[i].crop((185,0,445,360))
            for n,bg in enumerate([(245,239,224),(28,33,45)]):
                x,y=idx*260,n*385
                sheet.paste(Image.fromarray(composite(np.asarray(native),bg)),(x,y+22))
                draw.text((x+4,y+3),f"21 F{i} {i/24:.3f}s | 1:1",fill="black")
        sheet.save(out/f"21-user-shadow-F{start}-{start+4}.png")


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--catalog",type=Path,required=True)
    p.add_argument("--atlas",type=Path)
    p.add_argument("--out",type=Path,required=True)
    args=p.parse_args(); cat=json.loads(args.catalog.read_bytes())
    root=resolve_root(args.atlas or args.catalog.parent); out=args.out/"证据";out.mkdir(exist_ok=True,parents=True)
    clips={c["id"]:c for c in cat["actions"]}
    labels=json.loads(Path(__file__).with_name("edge-reviewed.json").read_bytes())
    matching={row["id"] for row in labels if row["id"] in clips and
              atlas_digest(clips[row["id"]])==row["atlas_sha256"]}
    if "21" in matching:
        native_rows(clips["21"],cat,root,out)
    specs=[
        ("29","rim",47,[264,26,113,60]),("98","grid",22,[384,288,32,32]),
        ("53","grid",89,[384,256,31,32]),("111","alpha_corner",63,[295,307,89,37]),
        ("01","natural_ink",60,[247,275,106,65]),("97","designed_fade",110,[168,311,92,32])]
    index={}
    for ident,kind,i,box in specs:
        if ident not in matching:
            continue
        filename=f"{ident}-{kind}-reference-F{i}.png"
        strip(clips[ident],root,cat,dict(kind=kind,peak=i,box=box),out/filename)
        index[filename]=dict(id=ident,frame=i,box=box,atlas_sha256=atlas_digest(clips[ident]),
            evidence_sha256=hashlib.sha256((out/filename).read_bytes()).hexdigest())
    (args.out/"edge-evidence.json").write_text(json.dumps(index,indent=1),encoding="utf8")
    decision=[]
    for row in labels:
        if row["id"] not in matching:
            continue
        attachments=[{"path":name, "sha256":hashlib.sha256((args.out/name).read_bytes()).hexdigest()}
                     for name in row["evidence"]]
        decision.append(dict(row,evidence=attachments))
    (args.out/"edge-adjudications.json").write_text(json.dumps(decision,ensure_ascii=False,indent=1),encoding="utf8")

if __name__=="__main__": main()
