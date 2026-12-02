"""Build lossless 24-fps review excerpts and PNGs from a second-review report.

Install the media dependencies with: python -m pip install av Pillow
Usage: python tools/build_disputed_evidence.py --report-root REPORT --assets UNPACKED_RELEASE
Installed assets/media directories may also be supplied through --assets.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
from fractions import Fraction
from functools import partial
import hashlib
import json
import math
import os
from pathlib import Path
from tempfile import TemporaryDirectory

import av
from PIL import Image

from install_assets import checksum, install_lock


CATALOG = Path(__file__).resolve().parents[1] / "assets/catalog.json"


def check(condition, message):
    if not condition:
        raise ValueError(message)


def intervals(frames, length, pad):
    result = []
    for index in sorted(set(frames)):
        check(type(index) is int and 0 <= index < length, f"Invalid frame {index}")
        lo = max(0, index - pad)
        hi = min(length - 1, index + pad)
        if result and lo <= result[-1][1] + 1:
            result[-1][1] = max(hi, result[-1][1])
        else:
            result.append([lo, hi])
    check(result, "The disputed action has no review frames")
    return result


def rgb_sha(image):
    return hashlib.sha256(image.tobytes()).hexdigest()


def preview_path(assets, spec):
    candidates = [assets / spec["path"], assets / spec["local"], assets / "assets" / spec["local"]]
    for path in candidates:
        if assets in path.resolve().parents and path.is_file():
            if path.stat().st_size == spec["bytes"] and checksum(path) == spec["sha256"]:
                return path
    raise ValueError(f"Missing or mismatched release preview: {spec['path']}")


def extract_pngs(source, output, relative_dir, selected, fps, length, size):
    hashes = {}
    with av.open(str(source)) as container:
        stream = container.streams.video[0]
        check(stream.average_rate == fps and stream.codec_context.name == "h264", "Unexpected video format")
        count = 0
        for index, frame in enumerate(container.decode(stream)):
            check(frame.pts * frame.time_base == Fraction(index, fps), "Irregular source timestamps")
            check((frame.width, frame.height) == size, "Unexpected source dimensions")
            if index in selected:
                image = frame.to_image().convert("RGB")
                path = output / relative_dir / f"f{index:04d}.png"
                image.save(path, compress_level=3)
                hashes[index] = rgb_sha(image)
                with Image.open(path) as saved:
                    check(saved.size == size and saved.mode == "RGB" and rgb_sha(saved) == hashes[index],
                          f"PNG verification failed at source frame {index}")
            count += 1
    check(count == length and hashes.keys() == selected, "Incomplete source video")
    return hashes


def write_excerpt(source, target, lo, hi, hashes, fps):
    with av.open(str(source)) as original, av.open(str(target), "w", options={"movflags": "+faststart"}) as out:
        stream = original.streams.video[0]
        copy = out.add_stream_from_template(stream)
        ticks = Fraction(1, fps) / stream.time_base
        check(ticks.denominator == 1, "Source timebase does not support the declared frame rate")
        offset = lo * int(ticks)
        written = 0
        for packet in original.demux(stream):
            if not packet.size:
                continue
            frame = packet.pts * stream.time_base * fps
            check(frame.denominator == 1, "Source packet timestamp is off frame")
            if frame < lo:
                continue
            if frame > hi:
                break
            check(packet.is_keyframe and packet.pts == packet.dts, "Expected a release of independent H.264 frames")
            check(frame == lo + written, "Discontinuous source packet sequence")
            packet.pts -= offset
            packet.dts -= offset
            packet.stream = copy
            packet.time_base = stream.time_base
            out.mux(packet)
            written += 1
        check(written == hi - lo + 1, "Truncated source excerpt")
    with av.open(str(target)) as output:
        stream = output.streams.video[0]
        check(stream.average_rate == fps and stream.codec_context.name == "h264", "Unexpected excerpt format")
        verified = 0
        for index, frame in enumerate(output.decode(stream)):
            check(frame.pts * frame.time_base == Fraction(index, fps), "Excerpt PTS mismatch")
            check(rgb_sha(frame.to_image().convert("RGB")) == hashes[lo + index], "Excerpt has mismatched pixels")
            verified += 1
        check(verified == written and stream.time_base * stream.duration == Fraction(verified, fps),
              "Excerpt duration does not match its frame range")


def build_action(row, *, actions, assets, output, prefix, fps, size, pad):
    ident = row["id"]
    clip = actions[ident]
    preview = clip["media"]["preview"]
    length = clip["length"]
    check(ident.isascii() and ident.isdigit(), "Invalid catalog ID")
    check(row["length"] == length and row["preview_sha256"] == preview["sha256"], "Report/media mismatch")
    source = preview_path(assets, preview)
    original = row["frames_zero_based"]
    seconds = row["seconds"]
    check(original == [min(length-1, math.floor(t*fps + 1e-6)) for t in seconds], "Report time/frame mismatch")
    marked = set(original)
    representatives = row["review"]["frames"]
    ranges = intervals(marked.union(representatives), length, pad)
    selected = {f for lo, hi in ranges for f in range(lo, hi+1)}
    folder = prefix / ident
    (output / folder).mkdir(parents=True, exist_ok=True)
    hashes = extract_pngs(source, output, folder, selected, fps, length, size)
    windows = []
    for index, (lo, hi) in enumerate(ranges, 1):
        relative = folder / f"w{index:02d}.mp4"
        target = output / relative
        write_excerpt(source, target, lo, hi, hashes, fps)
        windows.append({
            "start_frame": lo, "end_frame": hi, "start_seconds": lo/fps, "end_seconds_exclusive": (hi+1)/fps,
            "clip": relative.as_posix(), "clip_sha256": checksum(target),
            "frames": [{"frame": f, "seconds": f/fps, "image": (folder / f"f{f:04d}.png").as_posix(),
                        "marked": f in marked, "representative": f in representatives, "rgb_sha256": hashes[f]}
                       for f in range(lo, hi+1)],
        })
    return {
        "id": ident, "name": clip["name"], "fps": fps, "length": length, "duration": length/fps,
        "source_sha256": preview["sha256"], "source_url": f"http://127.0.0.1:8765/review-media/{ident}.mp4",
        "original_decision": row["decision"], "original_seconds": seconds, "original_frames": original,
        "representative_frames": representatives, "finding": row["review"]["finding"], "scope": row["review"]["scope"],
        "windows": windows,
    }


def build(report_root, assets, catalog_path):
    data = (report_root / "复核结果.json").read_bytes()
    report = json.loads(data)
    report_digest = hashlib.sha256(data).hexdigest()
    catalog = json.loads(catalog_path.read_bytes())
    fps = catalog["fps"]
    size = (catalog["width"], catalog["height"])
    check(0 < fps == report["fps"] and catalog["archive"]["sha256"] == report["archive_sha256"],
          "Report and catalog describe different assets")
    rows = [row for row in report["items"] if row["review"]["status"] == "possible"]
    check(len({row["id"] for row in rows}) == len(rows), "Duplicate disputed action")
    pad = math.ceil(fps * 0.4)
    target = report_root / "疑点素材"
    final = target / "manifest.json"
    with install_lock(target), TemporaryDirectory(dir=report_root) as temp:
        # A revised input gets separate media URLs so open pages retain the prior cut.
        prefix = Path()
        if final.is_file():
            previous = json.loads(final.read_bytes())
            if previous["report_sha256"] != report_digest or previous.get("media_generation"):
                prefix = Path("v-" + report_digest)
        pending = Path(temp)
        render = partial(build_action, actions={c["id"]: c for c in catalog["actions"]}, assets=assets.resolve(),
                         output=pending, prefix=prefix, fps=fps, size=size, pad=pad)
        with ThreadPoolExecutor(max_workers=3) as pool:
            items = list(pool.map(render, rows))
        manifest = {
            "version": 1, "fps": fps, "width": size[0], "height": size[1], "report_sha256": report_digest,
            "archive_sha256": report["archive_sha256"], "receipt_sha256": report["receipt_sha256"],
            "padding_frames": pad, "time_mapping": "source_frame = segment_index_zero_based + start_frame; end_frame inclusive",
            "pixel_verification": "Decoded unscaled RGB PNG and each remuxed H.264 frame rechecked by SHA-256 against the decoded release MP4 at its source PTS.",
            "items": items,
        }
        if prefix.parts:
            manifest["media_generation"] = prefix.as_posix()
        for path in pending.rglob("*"):
            if path.is_file():
                destination = target / path.relative_to(pending)
                destination.parent.mkdir(parents=True, exist_ok=True)
                os.replace(path, destination)
        new = pending / "manifest.json"
        new.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf8", newline="\n")
        os.replace(new, final)
    return manifest


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report-root", type=Path, required=True, help="Directory containing 复核结果.json")
    parser.add_argument("--assets", type=Path, required=True, help="Unpacked release or installed assets directory")
    parser.add_argument("--catalog", type=Path, default=CATALOG)
    args = parser.parse_args()
    result = build(args.report_root.resolve(), args.assets, args.catalog)
    windows = [window for row in result["items"] for window in row["windows"]]
    print(f"{len(result['items'])} actions, {len(windows)} excerpts, {sum(len(w['frames']) for w in windows)} verified frames")
