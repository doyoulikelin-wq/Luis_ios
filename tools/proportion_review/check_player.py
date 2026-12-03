"""Compare the two rendered browser canvases with independently reconstructed atlas frames."""
import argparse
from functools import lru_cache
from hashlib import sha256
import json
from pathlib import Path
import sys

import numpy as np
from PIL import Image
from playwright.sync_api import sync_playwright

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "benchmarks/character_video"))
from atlas import atlas_digest

READ_CANVASES = """async tick => {
  const seek = document.getElementById('seek');
  seek.value = tick;
  seek.dispatchEvent(new Event('input'));
  const samples = [];
  for (const id of ['original', 'candidate']) {
    const canvas = document.getElementById(id);
    const rgba = canvas.getContext('2d').getImageData(0, 0, canvas.width, canvas.height).data;
    // Browser premultiplication can round RGB under partial alpha. Check every alpha and opaque RGB.
    for (let pos = 0; pos < rgba.length; pos += 4) {
      if (rgba[pos + 3] !== 255) rgba[pos] = rgba[pos + 1] = rgba[pos + 2] = 0;
    }
    const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', rgba));
    samples.push([Number(canvas.dataset.frame), canvas.dataset.phase,
                  Array.from(digest, n => n.toString(16).padStart(2, '0')).join('')]);
  }
  return samples;
}"""


@lru_cache(maxsize=128)
def verified(path, digest):
    if sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError(f"图集版本不符 {path}")
    return True


@lru_cache(maxsize=1024)
def image_digest(path, expected_sha, width, height, cols, cell, x, y, w, h):
    verified(path, expected_sha)
    sx, sy = cell % cols * w, cell // cols * h
    with Image.open(path) as page:
        tile = page.crop((sx, sy, sx + w, sy + h)).convert("RGBA")
    image = Image.new("RGBA", (width, height))
    image.paste(tile, (x, y))
    pixels = np.array(image)
    pixels[pixels[:, :, 3] != 255, :3] = 0
    return sha256(pixels.tobytes()).hexdigest()


def signature(library, clip, frame, folder):
    page_index, cell = divmod(frame, library["pageSize"])
    page = clip["pages"][page_index]
    return image_digest(folder / page["file"], page["sha256"], library["width"],
                        library["height"], library["cols"], cell,
                        page["x"], page["y"], page["w"], page["h"])


def sample_track(tick, active, spec, source, entry, resume, idle, candidate, folder):
    period = idle["length"]
    if tick < period:
        frame, label = (entry + tick) % period, "旧版待机"
    elif tick >= period + active["length"]:
        frame, label = (resume + tick - period - active["length"]) % period, "回到待机"
    else:
        frame = tick - period
        return [frame, "动作", signature(spec, active, frame, source)]
    return [frame, label, signature(candidate, idle, frame, folder)]


def check(args):
    candidate = json.loads((args.candidate / "catalog.json").read_bytes())
    original = json.loads(args.original_catalog.read_bytes())
    originals = {clip["id"]: clip for clip in original["actions"]}
    idle = next(clip for clip in candidate["actions"] if clip["id"] == candidate["idleId"])
    period = idle["length"]
    rows = []
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(executable_path=args.chromium, headless=True)
        page = browser.new_page()
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        page.goto(args.url, wait_until="domcontentloaded")
        for active in candidate["actions"]:
            ident = active["id"]
            if ident == idle["id"]:
                continue
            page.evaluate("id => location.hash = id", ident)
            page.wait_for_function("""id => document.querySelector('#pick').value === id
              && document.querySelector('#title').textContent.split('　')[0] === id
              && !document.querySelector('#play').disabled""", arg=ident, timeout=20000)
            old = originals[ident]
            exposures = sorted({period - 1, period, period + 3, period + active["length"] // 2,
                                period + active["length"] - 1, period + active["length"],
                                period + old["length"]})
            for tick in exposures:
                got = page.evaluate(READ_CANVASES, tick)
                expected = [
                    sample_track(tick, old, original, args.original, 60, 60, idle, candidate, args.candidate),
                    sample_track(tick, active, candidate, args.candidate, active["entry"],
                                 active["resume"], idle, candidate, args.candidate)]
                if got != expected:
                    raise ValueError(f"{ident} 时间轴 F{tick}: {got} != {expected}")
            rows.append(dict(id=ident, entry=active["entry"], resume=active["resume"],
                             original_sha256=atlas_digest(old), candidate_sha256=atlas_digest(active),
                             paired_samples=len(exposures)))
        browser.close()
        if errors:
            raise RuntimeError(", ".join(errors))
    return dict(actions=len(rows), rendered_canvases_compared=sum(2*r["paired_samples"] for r in rows),
                dimensions=[candidate["width"],candidate["height"]], fps=candidate["fps"],
                idle_sha256=atlas_digest(idle),
                method="Native browser canvas alpha and RGB of opaque pixels checked against independent Pillow replay, on both tracks, at entry, inside the action and its individual return.",
                clips=rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate", required=True, type=Path)
    parser.add_argument("--original", required=True, type=Path, help="含原发行 frames/ 的目录")
    parser.add_argument("--original-catalog", type=Path, default=REPO / "benchmarks/sources/catalog-v1.json")
    parser.add_argument("--url", default="http://127.0.0.1:8768/")
    parser.add_argument("--chromium", help="已有 Chrome 可执行文件，省略时使用 Playwright Chromium")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    report = check(args)
    args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf8")
    print(f"{report['actions']} 个动作，{report['rendered_canvases_compared']} 个画布采样点")


if __name__ == "__main__":
    main()
