"""Export same-scale temporal strips for each measured or unmeasurable transition."""

import argparse
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

from scan import BACKGROUND, CONTRACT, iter_frames, load_reference, resolve_root, sequence_sha


def tile(rgba):
    canvas = Image.new("RGB", rgba.size, BACKGROUND)
    canvas.paste(rgba, mask=rgba.getchannel("A"))
    # All columns receive the same canvas crop and scale. Actor position is not normalized.
    return canvas.crop((169, 34, 471, 348)).resize((105, 110), Image.Resampling.LANCZOS)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--catalog", type=Path, required=True)
    parser.add_argument("--atlas", type=Path, required=True)
    parser.add_argument("--old-idle-rgba", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--ids", nargs="+")
    parser.add_argument("--font", type=Path, help="Optional font supporting Chinese action names")
    parser.add_argument("--registered-phases", action="store_true",
                        help="Use the individual entry and resume phases from the catalog for both reference columns")
    args = parser.parse_args()
    catalog = json.loads(args.catalog.read_bytes())
    root = resolve_root(args.atlas)
    idle = load_reference(args.old_idle_rgba)
    if sequence_sha(idle) != CONTRACT["rgba_sha256"]["idle"]:
        parser.error("Historical look-around idle reference hash changed")
    args.out.mkdir(parents=True, exist_ok=True)
    clips = [c for c in catalog["actions"] if c["id"] != catalog["idleId"] and
             (args.ids is None or c["id"] in args.ids)]
    font = ImageFont.truetype(str(args.font), 14) if args.font else ImageFont.load_default()
    for page in range(0, len(clips), 7):
        group = clips[page:page + 7]
        sheet = Image.new("RGB", (1060, 150 * len(group)), (250, 248, 243))
        draw = ImageDraw.Draw(sheet)
        for j, clip in enumerate(group):
            count = clip["length"]
            frame_ids = (8, 17, 26, 35, count - 36, count - 27, count - 18, count - 9)
            refs = (clip["entry"], (clip["resume"] - 1) % len(idle)) if args.registered_phases else (60, 59)
            tiles = {i: tile(im) for i, im in iter_frames(clip, root, catalog) if i in frame_ids}
            row = [tile(Image.fromarray(idle[refs[0]])), *(tiles[i] for i in frame_ids),
                   tile(Image.fromarray(idle[refs[1]]))]
            labels = [f"idle F{refs[0]}", *(f"F{i}" for i in frame_ids), f"idle F{refs[1]}"]
            draw.text((3, j * 150), clip["id"] + " " + (clip["name"] if args.font else ""),
                      fill="#171b1d", font=font)
            for column, item in enumerate(row):
                sheet.paste(item, (106 * column, j * 150 + 20))
                draw.text((column * 106 + 3, j * 150 + 131), labels[column], fill="#354049", font=font)
        sheet.save(args.out / f"transitions-{group[0]['id']}-{group[-1]['id']}.jpg", quality=92)


if __name__ == "__main__":
    main()
