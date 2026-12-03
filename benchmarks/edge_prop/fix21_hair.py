"""Recover corroborated gaps between action 21's hair curls using the motion source alpha."""
import argparse
import hashlib
import json
from pathlib import Path

import av
import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont

from prop_scan import atlas_digest, iter_frames, write_json
import fix21_transport as transport


SOURCE_ATLAS = "268fcb64fd96842be186cec54f55da593a616dbe1debfc0e5ed16f020eec4776"
SOURCE_PIXELS = "810e73826420db0cb0a7eec31b45501365f1cab102182d0ab9a332fa4523b08c"
MOTION = "9d9ac75871b1c70a77fc4aaa63dd24778d79cbf492c2c5df42167199c7dd2132"
# x0,y0,x1,y1. Edges of this ROI, and every pixel outside it, are protected.
HAIR = (214, 179, 281, 285)
REVIEW = (11, 46, 48, 80, 119)


def roi(im):
    x, y, r, b = HAIR
    return im[y:b, x:r]


def motion_alpha(path):
    if hashlib.sha256(path.read_bytes()).hexdigest() != MOTION:
        raise ValueError("Unexpected dsh-pet driving footage")
    data = []
    with av.open(str(path)) as video:
        stream = video.streams.video[0]
        decoder = av.CodecContext.create("libvpx-vp9", "r")
        decoder.extradata = stream.codec_context.extradata
        for packet in video.demux(stream):
            for frame in decoder.decode(packet):
                data.append(roi(frame.to_ndarray(format="rgba")[:, :, 3]).copy())
    if len(data) != 241 or min(int(im.min()) for im in data) != 0:
        raise ValueError("Original motion alpha could not be decoded")
    return data


def enclosed(binary, minimum):
    """Drop all components touching the ROI boundary, including the outside background."""
    _, label, boxes, centers = cv2.connectedComponentsWithStats(binary.astype(np.uint8))
    rows, cols = label.shape
    parts = []
    for k, (x, y, w, h, area) in enumerate(boxes[1:], start=1):
        if x <= 0 or y <= 0 or x+w >= cols or y+h >= rows:
            continue
        if minimum <= area <= 320 and 2 <= w <= 30 and 3 <= h <= 37:
            parts.append((label == k, centers[k]))
    return parts


def repair(original, raw, source_alpha):
    # Both the generated black RGB and the original transparent driver must show
    # an enclosed gap. We transfer only the reference opacity, never its costumes.
    local = roi(original)
    rgb = roi(raw).astype(np.int16)
    shade = rgb.max(axis=2)
    blue = (rgb[:, :, 2] - rgb[:, :, 0] > 14) & (rgb[:, :, 2] > 46)
    targets = enclosed(shade < 40, 13)
    references = enclosed(source_alpha < 220, 9)
    matched = []
    for t, (hole, center) in enumerate(targets):
        ring = cv2.dilate(hole.astype(np.uint8), np.ones((9, 9), np.uint8)).astype(bool) & ~hole
        if np.mean(blue[ring]) < .25:
            continue
        for q, (source_hole, source_center) in enumerate(references):
            dist = float(np.linalg.norm(source_center - center))
            ratio = float(hole.sum() / source_hole.sum())
            if dist <= 11 and .3 <= ratio <= 4.5:
                matched.append((dist, t, q))

    used_target, used_reference = set(), set()
    result = original.copy()
    region = roi(result)
    allowed = np.zeros(local.shape[:2], dtype=bool)
    evidence = []
    for dist, t, q in sorted(matched):
        if t in used_target or q in used_reference:
            continue
        hole, center = targets[t]
        source_hole, source_center = references[q]
        dx, dy = np.rint(center-source_center).astype(int)
        donor = np.full(source_alpha.shape, 255, np.uint8)
        donor[source_hole] = source_alpha[source_hole]
        mapping = np.float32([[1,0,dx],[0,1,dy]])
        shifted = cv2.warpAffine(donor, mapping, (donor.shape[1],donor.shape[0]),
                                 flags=cv2.INTER_NEAREST,borderValue=255)
        if np.sum(hole & (shifted < 220)) < 6:
            continue
        used_target.add(t)
        used_reference.add(q)
        # Smoothly close out the transfer before the boundary in either source.
        # The shallow shoulder suppresses codec noise in the source alpha.
        brightness_gate = np.clip((40-shade)/15.0, 0, 1)
        reference_gate = np.clip((220-shifted.astype(np.int16))/44.0, 0, 1)
        old = local[:, :, 3].astype(float)
        cap = 255 - (255-shifted) * brightness_gate * reference_gate
        premul = local[:, :, :3] * (old[:, :, None] / 255)
        new = np.maximum(np.rint(np.minimum(old, cap)), np.ceil(premul.max(2)))
        mask = hole & (shifted < 220)
        changed = mask & (old > new)
        allowed |= mask
        if changed.any():
            region[:, :, 3][changed] = new[changed].astype(np.uint8)
            recon = np.rint(premul[changed] * 255 / np.maximum(1, new[changed, None]))
            region[:, :, :3][changed] = np.clip(recon, 0, 255).astype(np.uint8)
            evidence.append(dict(target_center=(np.rint(center).astype(int) +
                                                np.array(HAIR[:2])).tolist(),
                                 reference_distance=round(dist,2), changed=int(changed.sum())))
    mask = np.zeros(original.shape[:2], dtype=bool)
    roi(mask)[:] = allowed
    return result, mask, evidence


def composite(frame, color):
    rgba = Image.fromarray(frame)
    bg = Image.new("RGB", rgba.size, color)
    bg.paste(rgba, mask=rgba.getchannel("A"))
    return bg


def comparison_video(originals, folder):
    """Present the full pose together with synchronous 3x crops at native timing."""
    font_path=Path('C:/Windows/Fonts/msyh.ttc')
    zh=font_path.is_file()
    font=ImageFont.truetype(str(font_path),17) if zh else ImageFont.load_default(size=17)
    titles=('修复后全身','原版 · 左侧发绺','修复 · 左侧发绺') if zh else ('Full pose','Original / left curl','Fixed / left curl')
    path=folder/'21-放风筝黑影修复对照.mp4'
    with av.open(str(path),'w') as video:
        stream=video.add_stream('libx264',rate=24)
        stream.width,stream.height,stream.pix_fmt=732,392,'yuv420p'
        for i,original in enumerate(originals):
            with Image.open(folder/'rgba'/f'{i:03d}.png') as img:
                after=np.asarray(img)
            canvas=Image.new('RGB',(732,392),'#e9e2d7')
            canvas.paste(composite(after,'#f3e5d0').crop((170,0,465,360)),(0,32))
            for x,frm in ((302,original),(518,after)):
                patch=composite(frm,'#f3e5d0').crop(HAIR).resize((201,318),Image.Resampling.NEAREST)
                canvas.paste(patch,(x,51))
            draw=ImageDraw.Draw(canvas)
            for x,title in zip((9,302,518),titles,strict=True):
                draw.text((x,4),title,font=font,fill='#22303d')
            draw.text((146,4),f'F{i:03d}   {i/24:.2f}s',font=font,fill='#22303d')
            for pkt in stream.encode(av.VideoFrame.from_image(canvas)):
                video.mux(pkt)
        for pkt in stream.encode():
            video.mux(pkt)
    with av.open(str(path)) as video:
        if sum(1 for _ in video.decode(video=0))!=130:
            raise ValueError('Missing frames in the review movie')


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ("catalog", "raw", "motion", "out"):
        parser.add_argument("--"+name, type=Path, required=True)
    parser.add_argument("--handoff",type=Path,default=Path(__file__).with_name("fix21-handoff.npz"))
    parser.add_argument("--recalculate-handoff",action="store_true")
    parser.add_argument("--comfy",type=Path)
    parser.add_argument("--weights",type=Path)
    args=parser.parse_args()
    if args.recalculate_handoff and not (args.comfy and args.weights):
        parser.error("RIFE handoff calculation requires --comfy and --weights")
    catalog=json.loads(args.catalog.read_bytes())
    clip=next(c for c in catalog["actions"] if c["id"]=="21")
    if atlas_digest(clip) != SOURCE_ATLAS:
        raise ValueError("Unexpected atlas revision")
    reference=motion_alpha(args.motion)
    sources=sorted(args.raw.glob("*.png"))
    if len(sources)!=120:
        raise ValueError("Expected H3's actual 120-frame v2 output")
    for folder in ("rgba", "mask"):
        (args.out/folder).mkdir(exist_ok=True,parents=True)
    source_hash, candidate_hash, raw_hash = (hashlib.sha256() for _ in range(3))
    for path in sources:
        raw_hash.update(path.read_bytes())
    if raw_hash.hexdigest()!="02f8e8325a23467c8e65c5b423cf02793abaa1e0855b96a3254dfb641fbf20ef":
        raise ValueError("The original H3 RGB is from a different render")
    originals=[np.array(im) for _,im in iter_frames(clip,args.catalog.parent,catalog)]
    fixed={}
    for i in (14,115):
        j=i-5
        with Image.open(sources[j]) as raw:
            fixed[i],_,_=repair(originals[i],np.array(raw.convert("RGB")),reference[2*min(j,119-j)])
    if args.recalculate_handoff:
        transport.project(args.handoff,originals,fixed,HAIR,args.comfy,args.weights)
    elif hashlib.sha256(args.handoff.read_bytes()).hexdigest()!='ce07ad0079006a2b3b815480c6859b7e825c542700df48ea12436eda3a0e870a':
        raise ValueError('The frozen, approved projection changed')
    handoff_masks=transport.replay(args.handoff,originals,fixed,HAIR)
    changes, metrics={}, []
    board=Image.new("RGB",(7*134,5*230+27),(31,39,46))
    painter=ImageDraw.Draw(board)
    for col, title in enumerate(("original / white","fixed / white","original / slate","fixed / slate",
                                 "original / sand","fixed / sand","edits x2")):
        painter.text((col*134+5,5),title,fill="white")
    for i, original in enumerate(originals):
        result=original.copy()
        mask=np.zeros(original.shape[:2],bool)
        # These frames have 1:1 H3 mapping. The first and last 14 are moving idle blends.
        if 14 <= i <= 115:
            h3_idx=i-5
            source_idx=2*min(h3_idx,119-h3_idx)
            with Image.open(sources[h3_idx]) as raw:
                result,mask,parts=repair(original,np.array(raw.convert("RGB")),reference[source_idx])
            if parts:
                changes[i]=parts
        elif i in handoff_masks:
            result,mask=fixed[i],handoff_masks[i]
        changed=(original!=result).any(axis=2)
        if (changed & ~mask).any() or (result[:,:,3] > original[:,:,3]).any():
            raise ValueError(f"Invalid matte edit at {i}")
        old_rgb=np.rint(original[:,:,:3]*(original[:,:,3:]/255))
        new_rgb=np.rint(result[:,:,:3]*(result[:,:,3:]/255))
        black_delta=float(np.max(np.abs(new_rgb-old_rgb)))
        if black_delta > 1:
            raise ValueError(f"Dark matte color moved at {i}")
        if changed.any():
            drop=(original[:,:,3].astype(int)-result[:,:,3].astype(int))
            metrics.append(dict(frame=i,changed=int(changed.sum()),alpha_drop_mass=round(float(drop.sum()/255),2),
                                originally_opaque_opened=int(((original[:,:,3]>=200)&(result[:,:,3]<128)).sum()),
                                black_bg_max_delta=black_delta))
        source_hash.update(original)
        candidate_hash.update(result)
        dst=args.out/"rgba"/f"{i:03d}.png"
        Image.fromarray(result).save(dst,compress_level=3)
        Image.fromarray(mask).save(args.out/"mask"/f"{i:03d}.png")
        with Image.open(dst) as saved:
            if not np.array_equal(result,np.asarray(saved)):
                raise ValueError("Failed native RGBA round-trip")
        if i in REVIEW:
            row=REVIEW.index(i)
            for col,(frm,bg) in enumerate(( (frame,color) for color in ("white","#374353","#f3e2c8")
                                                       for frame in (original,result))):
                panel=composite(frm,bg).crop(HAIR).resize((134,212),Image.Resampling.NEAREST)
                board.paste(panel,(134*col,27+row*230+16))
            overlay=roi(np.asarray(composite(original,"white"))).copy()
            overlay[roi(changed)]=(241,64,35)
            board.paste(Image.fromarray(overlay).resize((134,212),Image.Resampling.NEAREST),
                        (6*134,27+row*230+16))
            painter.text((4,27+row*230),f"F{i:03d}","white")
    if source_hash.hexdigest()!=SOURCE_PIXELS:
        raise ValueError("RGBA checksum mismatch")
    if any(n not in changes for n in (46,48,80)):
        raise ValueError("Expected reviewed hair gaps to be present")
    board.save(args.out/"21-发绺间隙三底对照.png")
    comparison_video(originals,args.out)
    report=dict(id="21",atlas_sha256=SOURCE_ATLAS,source_rgba_sha256=SOURCE_PIXELS,
                candidate_rgba_sha256=candidate_hash.hexdigest(),total_frames=130,changed_frames=[m["frame"] for m in metrics],
                reference_webm_sha256=MOTION,h3_png_sequence_sha256=raw_hash.hexdigest(),allowed_bounds=HAIR,
                indexed_review_frames=REVIEW,handoff_frames=sorted(handoff_masks),
                handoff_transport_sha256=hashlib.sha256(args.handoff.read_bytes()).hexdigest(),
                handoff_controls=dict(untouched_guard_indices=[0,1,2,127,128,129],
                                      max_transport_source_alpha_error=1,max_transport_source_black_rgb_error=1.01),
                scope="Source-confirmed enclosed negative space inside the left curls only.",
                metrics=metrics,source_matched_components=changes)
    write_json(args.out/"trial.json",report)
    print("changed frames:",len(metrics),"changed pixels:",sum(m["changed"] for m in metrics),
          "native SHA256:",candidate_hash.hexdigest())


if __name__=="__main__":
    main()
