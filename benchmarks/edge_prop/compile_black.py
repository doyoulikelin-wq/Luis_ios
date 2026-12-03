"""Compile the complete v3 native atlas into the black-background playback timeline."""
import argparse
from pathlib import Path
import csv
import hashlib
import json
import os
import subprocess
import sys
import tempfile

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "character_video"))
from atlas import atlas_digest, iter_frames, resolve_root

# Native page geometry, playback order and phase fields match the approved release.
ACTION_DIGEST = "c226104351711b223a0e65da10e5f71f6498f9c7c98b55ec0b4668516182087a"
TITLE = "大肥鱼道长-115项全动作-纯黑底"


def black(image):
    rgb = Image.new("RGB", image.size, "black")
    rgb.paste(image, mask=image.getchannel("A"))
    return rgb.tobytes()


def timestamp(frame, fps):
    millis = (frame * 1000 + fps // 2) // fps
    minutes, rest = divmod(millis, 60000)
    sec, ms = divmod(rest, 1000)
    return f"{minutes:02d}:{sec:02d}.{ms:03d}"


def metadata_text(value):
    return "".join(("\\" if c in "\\=;#\n" else "") + c for c in value)


def run(catalog_path, atlas_path, out, ffmpeg):
    cat = json.loads(catalog_path.read_bytes())
    atlas_root = resolve_root(atlas_path or catalog_path.parent)
    clips = sorted(cat["actions"], key=lambda c: int(c["id"]))
    index_sha = hashlib.sha256("\n".join(atlas_digest(c) for c in clips).encode("ascii")).hexdigest()
    geometry = tuple(cat[k] for k in ("width", "height", "fps", "cols", "pageSize", "idleId"))
    if geometry != (640, 360, 24, 4, 12, "01") or index_sha != ACTION_DIGEST:
        raise ValueError("Expected all 115 native atlases from the verified v3 release")
    fps = cat["fps"]
    idle = clips[0]
    out.mkdir(parents=True, exist_ok=True)
    period = idle["length"]
    rows = []
    position = 0
    for i, clip in enumerate(clips):
        next_phase = clips[i+1]["entry"] if i+1 < len(clips) else 0
        resume = clip["resume"] if i else 0
        gap = (next_phase - resume) % period
        # player.js draws the resumed idle at least once before starting another action.
        if gap == 0 and i and i+1 < len(clips):
            gap = period
        end = position + clip["length"]
        rows.append((clip, position, end, resume, gap))
        position = end + gap
    idle_frames = [black(im) for _, im in iter_frames(idle, atlas_root, cat)]
    if len(idle_frames) != period:
        raise ValueError("Incomplete moving idle")
    with tempfile.TemporaryDirectory(dir=out, prefix=".all-black-") as scratch:
        stage = Path(scratch)
        meta = stage / "chapters.ffmeta"
        with meta.open("w", encoding="utf-8", newline="\n") as f:
            f.write(";FFMETADATA1\ntitle=大肥鱼道长 · 全部动作（纯黑背景）\n")
            for clip, start, end, _, gap in rows:
                label = metadata_text(clip["id"] + " " + clip["name"])
                f.write(f"[CHAPTER]\nTIMEBASE=1/{fps}\nSTART={start}\nEND={end+gap}\ntitle={label}\n")
        index = stage / (TITLE + "-时间索引.csv")
        with index.open("w", newline="", encoding="utf-8-sig") as f:
            w = csv.writer(f)
            w.writerow(["编号", "名称", "动作开始", "动作结束（下一帧）", "起始帧（从零计）", "动作帧数", "衔接待机帧数"])
            for clip, start, end, _, gap in rows:
                w.writerow([clip["id"], clip["name"], timestamp(start, fps), timestamp(end, fps),
                            start, clip["length"], gap])
        video = stage / (TITLE + ".mp4")
        command = [ffmpeg, "-hide_banner", "-loglevel", "error", "-f", "rawvideo", "-pixel_format", "rgb24",
                   "-video_size", f"{cat['width']}x{cat['height']}", "-framerate", str(fps), "-i", "pipe:0",
                   "-f", "ffmetadata", "-i", str(meta), "-map", "0:v:0", "-map_metadata", "1",
                   "-map_chapters", "1", "-c:v", "libx264", "-preset", "veryfast", "-crf", "14",
                   "-pix_fmt", "yuv420p", "-threads", "6", "-g", str(2*fps), "-force_key_frames",
                   ",".join(f"{start/fps:.8f}" for _, start, _, _, _ in rows),
                   "-an", "-movflags", "+faststart", "-video_track_timescale", str(fps*1000), str(video)]
        frame_cursor = 0
        with subprocess.Popen(command, stdin=subprocess.PIPE, bufsize=1024*1024) as process:
            try:
                for n, (clip, start, end, resume, gap) in enumerate(rows, 1):
                    if frame_cursor != start:
                        raise ValueError("Timeline mismatch before " + clip["id"])
                    frames = (idle_frames if clip["id"] == idle["id"] else
                              (black(im) for _, im in iter_frames(clip, atlas_root, cat)))
                    for pixels in frames:
                        process.stdin.write(pixels)
                        frame_cursor += 1
                    if frame_cursor != end:
                        raise ValueError("Incomplete action " + clip["id"])
                    for offset in range(gap):
                        process.stdin.write(idle_frames[(resume + offset) % period])
                    frame_cursor += gap
                    if n % 10 == 0 or n == len(rows):
                        print(f"{n}/{len(rows)} clips, {frame_cursor}/{position} frames", flush=True)
            finally:
                process.stdin.close()
            if process.wait():
                raise RuntimeError("H.264 encoding failed")
        if frame_cursor != position:
            raise ValueError("Truncated timeline")
        os.replace(video, out / video.name)
        os.replace(index, out / index.name)
        print(f"Ready: {position} frames @ {fps} fps ({position/fps:.3f}s)", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--catalog", required=True, type=Path, help="v3 installation or native atlas catalog")
    parser.add_argument("--atlas", type=Path, help="Atlas root if stored separately from the catalog")
    parser.add_argument("--ffmpeg", default="ffmpeg", help="FFmpeg executable with libx264")
    parser.add_argument("--out", required=True, type=Path, help="Destination directory for the MP4 and chapter CSV")
    args = parser.parse_args()
    run(args.catalog, args.atlas, args.out, args.ffmpeg)
