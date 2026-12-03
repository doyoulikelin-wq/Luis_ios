"""Build native-scale evidence rows and seven-action overview pages from candidate receipts."""

import argparse
import html
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

from scan import BACKGROUND, CONTRACT, atlas_digest, iter_frames, load_reference, resolve_root, sequence_sha


def frame_labels(clip):
    n = clip["length"]
    return [3, 7, 11, 16, 25, n - 26, n - 17, n - 12, n - 8, n - 4]


def evidence_row(clip, source, catalog, idle, output, font):
    target = output / "动作" / (clip["id"] + ".jpg")
    digest = atlas_digest(clip)
    meta = target.with_suffix(".json")
    if target.exists() and meta.exists():
        saved = json.loads(meta.read_bytes())
        if saved["candidate_sha256"] == digest:
            return saved
    phases = ((clip["entry"] - 1) % len(idle), clip["resume"] % len(idle))
    indices = frame_labels(clip)
    selected = {i: im for i, im in iter_frames(clip, source, catalog) if i in indices}
    frames = [Image.fromarray(idle[phases[0]]), *(selected[i] for i in indices),
              Image.fromarray(idle[phases[1]])]
    labels = [f"待机 F{phases[0]}", *(f"F{i} / {i/24:.2f}s" for i in indices),
              f"待机 F{phases[1]}"]
    # Every tile preserves the actual published pixel scale, including vertical displacement.
    crop = (145, 0, 495, 360)
    tile_width = crop[2] - crop[0]
    row = Image.new("RGB", (len(frames) * tile_width, 418), (247, 245, 238))
    draw = ImageDraw.Draw(row)
    draw.text((5, 2), f"{clip['id']}  {clip['name']}", font=font, fill="#24323c")
    for column, (im, label) in enumerate(zip(frames, labels)):
        canvas = Image.new("RGB", im.size, BACKGROUND)
        canvas.paste(im, mask=im.getchannel("A"))
        row.paste(canvas.crop(crop), (column * tile_width, 25))
        draw.text((column * tile_width + 4, 389), label, font=font, fill="#2e3946")
    row.save(target, quality=91)
    record = {"id": clip["id"], "name": clip["name"], "candidate_sha256": digest,
              "reference_entry_previous": phases[0], "reference_resumed": phases[1],
              "action_frames": indices, "native_crop_xyxy": list(crop), "image": "动作/" + target.name}
    meta.write_text(json.dumps(record, ensure_ascii=False, indent=2), encoding="utf8")
    return record


def build_pages(entries, output, font):
    output.joinpath("分页").mkdir(exist_ok=True)
    for offset in range(0, len(entries), 7):
        group = entries[offset:offset + 7]
        canvas = Image.new("RGB", (1344, 178 * len(group)), (247, 245, 238))
        draw = ImageDraw.Draw(canvas)
        for n, entry in enumerate(group):
            draw.text((5, n * 178), entry["id"] + "  " + entry["name"], font=font, fill="#27333c")
            with Image.open(output / entry["image"]) as full:
                canvas.paste(full.crop((0, 25, full.width, 385)).resize((1344, 130), Image.Resampling.LANCZOS),
                             (0, n * 178 + 22))
            labels = [f"待机{entry['reference_entry_previous']}", *(f"F{i}" for i in entry["action_frames"]),
                      f"待机{entry['reference_resumed']}"]
            for col, label in enumerate(labels):
                draw.text((col * 112 + 3, n * 178 + 154), label, font=font, fill="#364651")
        first, last = int(group[0]["id"]), int(group[-1]["id"])
        canvas.save(output / "分页" / f"{first:03d}-{last:03d}.jpg", quality=93)
    sections = []
    for entry in entries:
        title = html.escape(entry["id"] + " · " + entry["name"])
        path = html.escape(entry["image"])
        sections.append(f'<section id="{entry["id"]}"><h2>{title}</h2>'
                        f'<a href="{path}"><img loading="lazy" alt="{title}" src="{path}"></a></section>')
    (output / "index.html").write_text(
        '<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" '
        'content="width=device-width,initial-scale=1"><title>动态比例接缝逐动作复核</title>'
        '<style>body{font:16px system-ui;padding:16px;color:#26343e}img{width:100%;height:auto}'
        'h2{font-size:1.05em}section{margin-bottom:28px}</style>'
        '<h1>动态比例接缝逐动作复核</h1><p>每行最左是进入动作前的待机帧，最右是恢复播放的待机帧。'
        '中间依次为动作的进场和退场。点图可看原生像素。</p>' + "".join(sections) + '</html>',
        encoding="utf8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--catalog", required=True, type=Path, help="Source catalog, used for atlas geometry")
    parser.add_argument("--candidate", required=True, type=Path, help="Candidate root with audit and frames")
    parser.add_argument("--old-idle-rgba", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--font", type=Path, help="Chinese font path for captions")
    args = parser.parse_args()
    catalog = json.loads(args.catalog.read_bytes())
    idle = load_reference(args.old_idle_rgba)
    if sequence_sha(idle) != CONTRACT["rgba_sha256"]["idle"]:
        parser.error("Old idle reference digest mismatch")
    args.out.joinpath("动作").mkdir(parents=True, exist_ok=True)
    font = ImageFont.truetype(str(args.font), 17) if args.font else ImageFont.load_default()
    receipts = sorted((args.candidate / "audit").glob("[0-9]*.json"), key=lambda p: int(p.stem))
    records = []
    for receipt in receipts:
        clip = json.loads(receipt.read_bytes())["clip"]
        if clip["id"] != catalog["idleId"]:
            records.append(evidence_row(clip, resolve_root(args.candidate), catalog, idle, args.out, font))
    build_pages(records, args.out, font)
    print(f"Created native review rows for {len(records)} action clips")


if __name__ == "__main__":
    main()
