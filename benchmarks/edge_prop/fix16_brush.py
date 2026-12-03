"""Restore the missing shaft of the action 16 brush from its intact frame during the fall."""
import argparse
import hashlib
import json
from pathlib import Path

import av
import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont

from prop_scan import P, atlas_digest, iter_frames, paper_report, reference_summary, write_json


SOURCE = "7c42f029472d40d0403849d1122d73e72f8592bf409057e734d9dd2095f795cb"
PAPER = "5372c0118d6bc64b692d5f1a91a09a5c42310745be5b98af61667533b1c37bbf"
BRIDGE = (203, 316, 258, 335)
FLOOR = (176, 318, 277, 337)


def patch(frame, box):
    x, y, r, b = box
    return frame[y:b, x:r]


def premultiplied(rgba):
    out = rgba.astype(np.float32)
    out[..., :3] *= out[..., 3:] / 255
    return out


def straight(rgba):
    out = rgba.copy()
    out[..., :3] *= 255 / np.maximum(out[..., 3:], 1e-8)
    return np.rint(out).clip(0, 255).astype(np.uint8)


def restore_shaft(current, airborne):
    """Join the original tip and handle cap with a projected strip of the same pen from F51."""
    result = current.copy()
    original = patch(current, BRIDGE)
    y, x = np.indices(original.shape[:2], dtype=np.float32)
    x += BRIDGE[0]
    y += BRIDGE[1]
    # Target center line joins the neck at x207 to an intact part of the handle at x255.
    shaft_y = []
    for column in range(251, 260):
        observed = np.where(current[317:331, column, 3] >= 96)[0] + 317
        if len(observed) < 3:
            raise ValueError("No grounded handle at the measured position")
        shaft_y.append(float(np.median(observed)))
    line = 325.4 + (np.median(shaft_y) - 325.4) * (x - 207) / (255 - 207)
    sx = 213.5 + (x - 203) * .51
    sy = 315.7 - .484 * (sx - 213.5) + (y - line) * 1.20
    donor = cv2.remap(premultiplied(airborne), sx, sy.astype(np.float32), cv2.INTER_LINEAR)
    # Restrict the sample to the shaft's observed transverse support. Hair lies
    # just above the airborne pen and would otherwise enter the restored contour.
    donor *= np.clip(6.0 - np.abs(y-line),0,1)[...,None]
    under = premultiplied(original)
    # The original white hair and black ferrule sit in front of the new wood.
    with_tip = under + donor * (1 - under[..., 3:] / 255)
    use_tip = np.clip((216-x)/4, 0, 1)[..., None]
    bridge = with_tip*use_tip + donor*(1-use_tip)
    weight = np.minimum(np.clip((x-203)/4,0,1), np.clip((257-x)/6,0,1))[..., None]
    restored = straight(under*(1-weight) + bridge*weight)
    changed = (weight[..., 0]>0) & ((donor[..., 3]>0) | (original[..., 3]>0))
    patch(result, BRIDGE)[changed] = restored[changed]
    return result


def dissolve(current, landed, i):
    """Fade one connected brush as a unit while its original halves disappear at different times."""
    result = current.copy()
    dst = patch(result, FLOOR)
    pen = patch(landed, FLOOR)
    # The robe is separated from the grounded pen by a transparent row here.
    active = (pen[..., 3]>0) | (dst[..., 3]>0)
    h = np.clip((69-i)/7,0,1)
    opacity = h*h*(3-2*h)
    layer = pen.copy()
    layer[...,3] = np.rint(layer[...,3]*opacity).astype(np.uint8)
    layer[layer[...,3]==0] = 0
    dst[active] = layer[active]
    return result


def silhouette(rgba):
    pen = patch(rgba,FLOOR)[...,3]
    limit = max(1,round(float(np.max(pen))*.35))
    _, _, stats, _ = cv2.connectedComponentsWithStats((pen>=limit).astype(np.uint8))
    parts = sorted([s for s in stats[1:].tolist() if s[4]>5], key=lambda s:-s[4])
    if not parts:
        return dict(width=0,area=0,components=0,alpha_mass=0)
    xs = np.flatnonzero(np.any(pen>=limit, axis=0))
    return dict(width=int(xs[-1]-xs[0]+1),area=sum(s[4] for s in parts),
                components=len(parts), largest_width=parts[0][2],
                alpha_mass=round(float(pen.sum())/255,2))


def flatten(pixels):
    rgba = Image.fromarray(pixels)
    bg = Image.new("RGB",rgba.size,(241,228,206))
    bg.paste(rgba, mask=rgba.getchannel("A"))
    return bg


def comparison(frames, after, path, font):
    chosen = [48,50,51,52,53,60,65,67,68,69]
    board = Image.new("RGB",(640,len(chosen)*68+35),(245,242,234))
    d=ImageDraw.Draw(board)
    d.text((14,6),"原发行                                 笔杆修复",font=font,fill=(23,45,49))
    for n,i in enumerate(chosen):
        for offset, seq in ((0,frames),(320,after)):
            region=flatten(seq[i]).crop((158,294,307,328+10))
            region=region.resize((223,66),Image.Resampling.NEAREST)
            board.paste(region,(offset+83,n*68+34))
            d.text((offset+7,n*68+51),f"F{i:02}",font=font,fill=(23,45,49))
    board.save(path/"落笔连续帧.png")
    with av.open(str(path/"16-写福字修复对照.mp4"),"w") as movie:
        stream=movie.add_stream("libx264",rate=24)
        stream.width,stream.height=720,394
        stream.pix_fmt="yuv420p"
        for i,(original,fixed) in enumerate(zip(frames,after,strict=True)):
            b=Image.new("RGB",(720,394),(244,241,234))
            for n,pixels in enumerate((original,fixed)):
                b.paste(flatten(pixels).crop((132,0,492,360)),(n*360,34))
                ImageDraw.Draw(b).text((n*360+12,5),("原发行" if not n else "修复")+f"   F{i}   {i/24:.2f}s",font=font,fill=(26,49,57))
            for packet in stream.encode(av.VideoFrame.from_image(b)):
                movie.mux(packet)
        for packet in stream.encode():
            movie.mux(packet)
    with av.open(str(path/"16-写福字修复对照.mp4")) as v:
        if len(list(v.decode(video=0)))!=len(frames):
            raise ValueError("Incomplete comparison video")


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for key in ("catalog","paper-trial","motion16","out"):
        ap.add_argument("--"+key,type=Path,required=True)
    ap.add_argument("--font",type=Path)
    args=ap.parse_args()
    cat=json.loads(args.catalog.read_bytes()); c=next(v for v in cat["actions"] if v["id"]=="16")
    if atlas_digest(c)!=SOURCE:
        ap.error("The reviewed source atlas differs")
    original=[np.asarray(im) for _,im in iter_frames(c,args.catalog.parent,cat)]
    paper=[np.asarray(Image.open(args.paper_trial/f"rgba/{i:03d}.png").convert("RGBA")) for i in range(c["length"])]
    paper_hash=hashlib.sha256()
    for v in paper: paper_hash.update(v)
    if paper_hash.hexdigest()!=PAPER:
        ap.error("The reviewed paper input differs")
    for folder in ("rgba","mask"):
        (args.out/folder).mkdir(exist_ok=True,parents=True)
    result=list(paper)
    for i in range(52,63):
        result[i]=restore_shaft(paper[i],paper[51])
    for i in range(63,69):
        result[i]=dissolve(paper[i],result[62],i)
    span=[]; source_hash=hashlib.sha256(); new_hash=hashlib.sha256()
    measurements=[]; totals=dict(outside_mask=0, paper_trial_outside_brush=0, guard_changes=0)
    audit=json.loads((args.catalog.parent/"audit/16.json").read_bytes())
    for i,(old,first,now) in enumerate(zip(original,paper,result,strict=True)):
        mask=np.array(Image.open(args.paper_trial/f"mask/{i:03d}.png").convert("L"))
        brush=np.zeros(mask.shape,np.uint8)
        if 52<=i<=62:
            patch(brush,BRIDGE)[:]=255
        elif 63<=i<=68:
            patch(brush,FLOOR)[:]=255
        allowed=np.maximum(mask,brush)
        Image.fromarray(now).save(args.out/f"rgba/{i:03d}.png")
        Image.fromarray(allowed).save(args.out/f"mask/{i:03d}.png")
        saved=np.asarray(Image.open(args.out/f"rgba/{i:03d}.png"))
        different=np.any(saved!=old,axis=2)
        if different.any(): span.append(i)
        totals["outside_mask"]+=int(np.count_nonzero(different&(allowed==0)))
        totals["paper_trial_outside_brush"]+=int(np.count_nonzero(np.any(saved!=first,axis=2)&(brush==0)))
        if i<audit["entry_guard"]["frames"] or i>=len(result)-audit["exit_guard"]["frames"]:
            totals["guard_changes"]+=int(different.sum())
        source_hash.update(old);new_hash.update(saved)
        if 52<=i<=69:
            measurements.append(dict(frame=i,old=silhouette(first),new=silhouette(saved)))
    _,templates=reference_summary(args.motion16)
    report=paper_report(result,templates)
    if any(totals.values()) or any(report["alerts"][k] for k in ("opaque_paper_failure","phase_color_failure","brush_gap_windows","any_transparency_in_certified_inset","possible_missing_stroke_regions")):
        raise ValueError("Source preservation, glyph or brush validation failed")
    if any(r["new"]["components"]!=1 or not 86<=r["new"]["largest_width"]<=98 for r in measurements if r["frame"]<69):
        raise ValueError(f"Fragmented or stretched grounded pen: {measurements}")
    font=ImageFont.truetype(str(args.font),17) if args.font else ImageFont.load_default()
    comparison(original,result,args.out,font)
    write_json(args.out/"paper-measurements.json",report)
    receipt=dict(id="16",frames=c["length"],fps=cat["fps"],atlas_sha256=SOURCE,source_rgba_sha256=source_hash.hexdigest(),
                 candidate_rgba_sha256=new_hash.hexdigest(),paper_trial_rgba_sha256=PAPER,changed_frames=span,
                 brush_changed_frames=list(range(52,69)),intact_shaft_donor_frame=51,first_absent_frame=69,
                 shaft_allowed_box_xyxy=BRIDGE,fade_allowed_box_xyxy=FLOOR,verification=totals,
                 brush_measurements=measurements,paper_alerts=report["alerts"])
    write_json(args.out/"trial.json",receipt)
    print(receipt["candidate_rgba_sha256"],totals,report["alerts"])


if __name__=="__main__":
    main()
