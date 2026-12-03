"""Locate dark fringes and grid discontinuities introduced between the RGBA master and the actual movies."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
import hashlib
import json
from pathlib import Path
import sys

import av
import cv2
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "character_video"))
from atlas import atlas_digest, iter_frames

RULE = dict(version="encoded-edges-v1", grid_px=[8, 16], tile_px=32, grid_excess=8,
            grid_pairs=16, dark_levels=16, dark_component=32, edge_share=.04, consecutive=3)
BG = (241, 228, 206)
KERNEL = np.ones((5, 5), np.uint8)


def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def reference_view(image):
    result = Image.new("RGB", image.size, BG)
    result.paste(image, mask=image.getchannel("A"))
    return np.asarray(result)


def grid_excess(residual, pixels):
    """Compare eligible grid-crossing pairs against off-grid pairs in each native 32x32 tile."""
    height, width = residual.shape
    size = RULE["tile_px"]
    best = (0., 0, 0, 0)
    def sums(values):
        return values.reshape(height//size, size, width//size, size).sum(axis=(1, 3), dtype=np.float32)
    for vertical in (True, False):
        d = np.zeros_like(residual)
        eligible = np.zeros_like(pixels)
        if vertical:
            d[:, 1:] = np.abs(np.diff(residual, axis=1))
            eligible[:, 1:] = pixels[:, 1:] & pixels[:, :-1]
            coordinate = np.arange(width)[None, :]
        else:
            d[1:] = np.abs(np.diff(residual, axis=0))
            eligible[1:] = pixels[1:] & pixels[:-1]
            coordinate = np.arange(height)[:, None]
        total_count, total_mag = sums(eligible), sums(d * eligible)
        for grid in RULE["grid_px"]:
            on = eligible & (coordinate % grid == 0)
            n, mag = sums(on), sums(d * on)
            off_n = total_count - n
            score = mag/np.maximum(n, 1) - (total_mag-mag)/np.maximum(off_n, 1)
            score[(n < RULE["grid_pairs"]) | (off_n < 4*RULE["grid_pairs"])] = 0
            y, x = np.unravel_index(np.argmax(score), score.shape)
            if score[y,x] > best[0]:
                best = float(score[y,x]), int(x)*size, int(y)*size, grid
    return best


def measure(target, output, alpha):
    # Inputs start on a multiple of 32 in the full image. Padding is ineligible.
    residual = cv2.cvtColor(output, cv2.COLOR_RGB2GRAY).astype(np.int16)
    residual -= cv2.cvtColor(target, cv2.COLOR_RGB2GRAY)
    solid = np.uint8(alpha >= 224)
    band = ((cv2.dilate(solid, KERNEL) != cv2.erode(solid, KERNEL)) | ((alpha > 0) & (alpha < 224)))
    band_n = np.count_nonzero(band)
    dark = (residual <= -RULE["dark_levels"]) & band
    _, _, stats, _ = cv2.connectedComponentsWithStats(dark.astype(np.uint8), connectivity=8)
    component = int(stats[1:,cv2.CC_STAT_AREA].max(initial=0))
    share = float(np.count_nonzero(dark)/max(1,band_n))
    g, x, y, period = grid_excess(residual, (alpha >= 8) | band)
    return dict(grid=round(g,3), x=x, y=y, period=period, dark_share=round(share,5),
                dark_component=component,
                edge_mae=round(float(np.abs(residual[band]).mean()),3) if band_n else 0,
                dark_alert=bool(component >= RULE["dark_component"] and share >= RULE["edge_share"]),
                grid_alert=bool(g >= RULE["grid_excess"]))


def decoded(path, transparent, fps):
    with av.open(str(path)) as source:
        st = source.streams.video[0]
        if st.average_rate != fps:
            raise ValueError(f"Frame rate mismatch: {path}")
        if transparent:
            context = av.CodecContext.create("libvpx-vp9", "r")
            context.extradata = st.codec_context.extradata
            frames = (f for packet in source.demux(st) for f in context.decode(packet))
        else:
            st.codec_context.thread_count = 1
            frames = source.decode(st)
        for i, frame in enumerate(frames):
            if abs(float(frame.pts * frame.time_base) - i/fps) > .0011:
                raise ValueError(f"Unexpected timeline: {path} F{i}")
            a = None
            if transparent:
                if frame.format.name != "yuva420p":
                    raise ValueError(f"Missing native alpha plane: {path}")
                plane = frame.planes[3]
                a = np.frombuffer(plane, np.uint8).reshape(frame.height,plane.line_size)[:,:frame.width]
            yield frame.to_ndarray(format="rgb24"), a


def intervals(rows, key):
    out = []
    for i, row in enumerate(rows):
        if not row[key]:
            continue
        if out and out[-1][1] == i-1:
            out[-1][1] = i
        else:
            out.append([i,i])
    return [item for item in out if item[1]-item[0]+1 >= RULE["consecutive"]]


def audit(clip, catalog, base, media, dest):
    item = next(r for r in media["actions"] if r["id"] == clip["id"])
    if item["atlas_sha256"] != atlas_digest(clip):
        raise ValueError(f"Unbound media for {clip['id']}")
    kind = ("preview","transparent")
    paths = [base["media"]/item["media"][k]["file"] for k in kind]
    for k, p in zip(kind,paths):
        if sha(p) != item["media"][k]["sha256"]:
            raise ValueError(f"Media SHA mismatch: {p}")
    histories = {k:[] for k in kind}
    readers = [decoded(p,k=="transparent",catalog["fps"]) for p,k in zip(paths,kind)]
    for (i,orig), mp4, webm in zip(iter_frames(clip,base["atlas"],catalog),*readers,strict=True):
        alpha = orig.getchannel("A")
        if not np.array_equal(np.asarray(alpha), webm[1]):
            raise ValueError(f"Actual WebM opacity differs: {clip['id']} F{i}")
        x,y,r,b = alpha.getbbox() or (0,0,32,32)
        box = (max(0,(x-4)//32*32), max(0,(y-4)//32*32),
               min(orig.width,(r+35)//32*32), min(orig.height,(b+35)//32*32))
        x,y,r,b = box
        crop = orig.crop(box)
        mat = np.asarray(crop.getchannel("A"))
        target = reference_view(crop)
        wimg = Image.fromarray(webm[0][y:b,x:r]).convert("RGBA")
        wimg.putalpha(crop.getchannel("A"))
        pad = (-mat.shape[0]%32,-mat.shape[1]%32)
        def padded(a):
            return cv2.copyMakeBorder(a,0,pad[0],0,pad[1], cv2.BORDER_CONSTANT, value=0) if any(pad) else a
        target, mat = padded(target), padded(mat)
        for k, frame in zip(kind,(mp4[0][y:b,x:r],reference_view(wimg))):
            val = measure(target,padded(frame),mat)
            val["x"] += x
            val["y"] += y
            histories[k].append(val)
    frames = len(histories["preview"])
    if frames != clip["length"]:
        raise ValueError(f"Frame count mismatch: {clip['id']}")
    dest.joinpath("raw").mkdir(exist_ok=True)
    (dest/"raw"/(clip["id"]+".json")).write_text(json.dumps(histories,separators=(",",":")),encoding="utf8")
    out = []
    for k in kind:
        rows = histories[k]
        peak = max(range(frames),key=lambda i:rows[i]["grid"])
        dark = max(range(frames),key=lambda i:rows[i]["dark_component"])
        out.append(dict(id=clip["id"],name=clip["name"],format=k,frames=frames,
                        atlas_sha256=item["atlas_sha256"], media_sha256=item["media"][k]["sha256"],
                        max_grid=rows[peak]["grid"],grid_frame=peak, grid_xy=[rows[peak]["x"],rows[peak]["y"]],
                        max_dark_component=rows[dark]["dark_component"],dark_frame=dark,
                        grid_windows=intervals(rows,"grid_alert"),dark_windows=intervals(rows,"dark_alert")))
    return out


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for k in ("catalog","media-index","out"):
        ap.add_argument("--"+k,type=Path,required=True)
    ap.add_argument("--ids",nargs="+")
    ap.add_argument("--workers",type=int,default=3)
    args=ap.parse_args()
    cv2.setNumThreads(1)
    catalog=json.loads(args.catalog.read_bytes())
    media=json.loads(args.media_index.read_bytes())
    if not media["complete"] or sha(args.catalog)!=media["catalog_sha256"]:
        ap.error("Media index does not match the atlas")
    clips=[c for c in catalog["actions"] if not args.ids or c["id"] in args.ids]
    if args.ids and set(args.ids)!={c["id"] for c in clips}:
        ap.error("Unknown requested ID")
    args.out.mkdir(parents=True,exist_ok=True)
    base=dict(media=args.media_index.parent,atlas=args.catalog.parent)
    with ThreadPoolExecutor(args.workers) as pool:
        rows=[r for group in pool.map(lambda c:audit(c,catalog,base,media,args.out),clips) for r in group]
    report=dict(rule=RULE, catalog_sha256=sha(args.catalog),media_index_sha256=sha(args.media_index),rows=rows)
    (args.out/"codec.json").write_text(json.dumps(report,ensure_ascii=False,indent=1),encoding="utf8")
    with (args.out/"codec.csv").open("w",encoding="utf-8-sig",newline="") as f:
        writer=csv.DictWriter(f,fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)
    print(f"{len(clips)} clips, {len(rows)} decoded movies")


if __name__=="__main__":
    main()
