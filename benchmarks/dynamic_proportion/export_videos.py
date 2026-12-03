"""Encode authenticated RGBA atlases as standalone MP4 and alpha WebM, and verify both."""

import argparse
import hashlib
import json
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

import av
import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "character_video"))
from atlas import iter_frames, atlas_digest


def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def encode(ff, path, width, height, fps, transparent):
    args = [ff, "-hide_banner", "-v", "error", "-y", "-f", "rawvideo", "-s", f"{width}x{height}",
            "-pix_fmt", "yuva420p" if transparent else "rgb24", "-r", str(fps), "-i", "pipe:0", "-an"]
    if transparent:
        args += ["-c:v", "libvpx-vp9", "-lossless", "1", "-auto-alt-ref", "0", "-row-mt", "1",
                 "-deadline", "good", "-cpu-used", "5", "-threads", "2", "-pix_fmt", "yuva420p"]
    else:
        args += ["-c:v", "libx264", "-preset", "veryfast", "-crf", "14", "-threads", "2",
                 "-pix_fmt", "yuv420p", "-movflags", "+faststart"]
    return subprocess.Popen(args + [str(path)], stdin=subprocess.PIPE)


def export(ff, catalog, root, output, clip):
    ident, name = clip["id"], clip["name"]
    if any(c in name for c in '/\\') or not ident.isdecimal():
        raise ValueError(f"Invalid clip path: {ident}")
    directory = output / f"{ident}-{name}"
    files = {"preview":"preview.mp4", "transparent":"transparent.webm"}
    receipt = directory / "encoding.json"
    fingerprint = atlas_digest(clip)
    if receipt.is_file():
        prior = json.loads(receipt.read_bytes())
        if prior.get("atlas_sha256") == fingerprint and all(
            (directory / fname).is_file() and sha(directory / fname) == prior["media"][key]["sha256"]
            for key, fname in files.items()
        ):
            return prior
    directory.mkdir(exist_ok=True, parents=True)
    w, h, fps = catalog["width"], catalog["height"], catalog["fps"]
    with TemporaryDirectory(dir=directory) as tmp:
        temp = Path(tmp)
        alpha = hashlib.sha256()
        # One native-size sample per frame, so the preview and atlas can be checked across the entire take.
        samples = []
        with encode(ff, temp/files["preview"], w, h, fps, False) as mp4, \
             encode(ff, temp/files["transparent"], w, h, fps, True) as webm:
            for _, image in iter_frames(clip, root, catalog):
                matte = image.getchannel("A")
                alpha.update(matte.tobytes())
                bg = Image.new("RGB", image.size, (241,228,206))
                bg.paste(image, mask=matte)
                img = np.asarray(bg)[::4,::4].copy()
                mask = np.asarray(matte)[::4,::4] >= 128
                samples.append((img, mask))
                mp4.stdin.write(bg.tobytes())
                # Convert the three color planes only. RGB(A) converters can
                # quantize opacity while converting YUV. Native yuva420p stores
                # our original full-resolution 8-bit alpha after Y, U and V.
                colors = av.VideoFrame.from_ndarray(np.asarray(image.convert("RGB")), format="rgb24")
                webm.stdin.write(colors.to_ndarray(format="yuv420p").tobytes())
                webm.stdin.write(matte.tobytes())
            mp4.stdin.close()
            webm.stdin.close()
            if mp4.wait() or webm.wait():
                raise RuntimeError(f"Video encoder failed for {ident}")
        maximum = 0.0
        with av.open(str(temp/files["preview"])) as container:
            stream = container.streams.video[0]
            if stream.average_rate != fps:
                raise ValueError(f"Wrong preview rate for {ident}")
            for i, (frame, (target, mask)) in enumerate(zip(container.decode(stream), samples, strict=True)):
                if frame.pts * frame.time_base * fps != i or (frame.width, frame.height) != (w,h):
                    raise ValueError(f"Bad preview frame clock or geometry for {ident}")
                rgb = frame.to_ndarray(format="rgb24")[::4,::4]
                if mask.any():
                    maximum = max(maximum, float(np.abs(rgb.astype("i2")-target)[mask].mean()))
        if maximum > 12:
            raise ValueError(f"Decoded preview differs from the atlas for {ident}: {maximum}")
        cmd = [ff,"-v","error","-c:v","libvpx-vp9","-threads","2","-i",str(temp/files["transparent"]),
               "-an","-vf","alphaextract","-fps_mode","passthrough","-pix_fmt","gray","-f","rawvideo","pipe:1"]
        with subprocess.Popen(cmd, stdout=subprocess.PIPE) as decoder:
            decoded_alpha = hashlib.file_digest(decoder.stdout, "sha256").hexdigest()
            if decoder.wait() or decoded_alpha != alpha.hexdigest():
                raise ValueError(f"Decoded transparency or frame count differs for {ident}")
        with av.open(str(temp/files["transparent"])) as container:
            stream = container.streams.video[0]
            if stream.average_rate != fps or (stream.width, stream.height) != (w, h):
                raise ValueError(f"Wrong WebM geometry or rate for {ident}")
            times = [p.pts*p.time_base for p in container.demux(stream) if p.pts is not None]
            if len(times) != clip["length"] or any(abs(float(t)-i/fps)>.0011 for i,t in enumerate(times)):
                raise ValueError(f"Wrong WebM timestamps for {ident}")
        data = dict(id=ident, name=name, entry=clip["entry"], resume=clip["resume"], frames=len(samples),
                    atlas_sha256=fingerprint, alpha_sha256=decoded_alpha, fps=fps,
                    worst_preview_subject_mae=round(maximum,3), media={})
        for key, fname in files.items():
            path = temp / fname
            data["media"][key] = {"file":fname, "bytes":path.stat().st_size, "sha256":sha(path)}
            os.replace(path, directory/fname)
        staged = temp/"encoding.json"
        staged.write_text(json.dumps(data,ensure_ascii=False,indent=2)+"\n",encoding="utf8")
        os.replace(staged,receipt)
    return data


def write_index(catalog_path, catalog, output, complete_required):
    """Bind each current media pair to the exact atlas that the player uses."""
    rows = []
    for clip in catalog["actions"]:
        folder = output / f"{clip['id']}-{clip['name']}"
        path = folder / "encoding.json"
        if not path.is_file():
            continue
        row = json.loads(path.read_bytes())
        if row["atlas_sha256"] != atlas_digest(clip):
            continue
        if (row["id"], row["frames"], row["entry"], row["resume"], row["fps"]) != (
            clip["id"], clip["length"], clip["entry"], clip["resume"], catalog["fps"]
        ):
            raise ValueError(f"Stale playback metadata: {path}")
        local = {}
        for key, filename in {"preview": "preview.mp4", "transparent": "transparent.webm"}.items():
            media = folder / filename
            spec = row["media"][key]
            if media.stat().st_size != spec["bytes"] or sha(media) != spec["sha256"]:
                raise ValueError(f"Media file changed after decoding checks: {media}")
            local[key] = {"file": media.relative_to(output).as_posix(), "bytes": spec["bytes"],
                          "sha256": spec["sha256"]}
        rows.append({**{k: row[k] for k in ("id", "name", "frames", "entry", "resume", "atlas_sha256",
                                            "alpha_sha256", "worst_preview_subject_mae")}, "media": local})
    complete = len(rows) == len(catalog["actions"])
    if complete_required and not complete:
        raise ValueError("One or more current clips has no verified media pair")
    out = {"catalog_sha256": sha(catalog_path), "complete": complete, "fps": catalog["fps"],
           "actions": rows}
    temp = output / f"media-index.{os.getpid()}.part"
    temp.write_text(json.dumps(out, ensure_ascii=False, indent=1)+"\n", encoding="utf8")
    temp.replace(output/"media-index.json")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--catalog", required=True, type=Path)
    ap.add_argument("--out", required=True, type=Path)
    ap.add_argument("--ffmpeg", default="ffmpeg")
    ap.add_argument("--workers", type=int, default=3)
    ap.add_argument("--ids", nargs="+")
    ap.add_argument("--index-only", action="store_true",
                    help="Verify all encoded file hashes against the current atlas and write media-index.json")
    args = ap.parse_args()
    cat = json.loads(args.catalog.read_bytes())
    clips = [c for c in cat["actions"] if not args.ids or c["id"] in args.ids]
    if args.ids and set(args.ids) != {c["id"] for c in clips}:
        ap.error("Missing requested action")
    if not args.index_only:
        with ThreadPoolExecutor(max_workers=args.workers) as pool:
            for row in pool.map(lambda c:export(args.ffmpeg, cat, args.catalog.parent, args.out, c), clips):
                print(row["id"], row["frames"], flush=True)
    write_index(args.catalog, cat, args.out, args.index_only or not args.ids)


if __name__ == "__main__":
    main()
