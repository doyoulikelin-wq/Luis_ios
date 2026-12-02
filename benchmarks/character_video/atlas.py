"""Replay the published atlas geometry in the 0-based frame order used by the player."""

import hashlib
import io
import json
from pathlib import Path, PurePosixPath

from PIL import Image


def resolve_root(path):
    path = Path(path).resolve()
    if path.name == "frames" and path.is_dir():
        return path.parent
    for root in (path, path / "assets", path / "连续播放"):
        if (root / "frames").is_dir():
            return root
    raise FileNotFoundError(f"No atlas frames directory under {path}")


def atlas_digest(clip):
    """Bind ordered tiles, content hashes, playback phases and indexed clip length."""
    fields = {
        key: clip.get(key) for key in ("id", "length", "entry", "resume", "pages")
    }
    canonical = json.dumps(
        fields, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    )
    return hashlib.sha256(canonical.encode("utf8")).hexdigest()


def iter_frames(clip, atlas_root, catalog):
    """Yield (index, RGBA canvas); authenticate each page's exact bytes before decoding."""
    root = Path(atlas_root).resolve()
    width, height = catalog["width"], catalog["height"]
    page_size, cols, length = catalog["pageSize"], catalog["cols"], clip["length"]
    if min(width, height, page_size, cols, length) < 1 or cols > page_size:
        raise ValueError("Invalid atlas playback geometry")
    if len(clip["pages"]) != (length + page_size - 1) // page_size:
        raise ValueError(f"Incorrect page count for {clip['id']}")
    for number, page in enumerate(clip["pages"]):
        rel = PurePosixPath(page["file"])
        if not rel.parts or rel.parts[0] != "frames" or ".." in rel.parts:
            raise ValueError(f"Invalid page path: {rel}")
        path = (root / rel).resolve()
        if root not in path.parents:
            raise ValueError(f"Page outside atlas: {rel}")
        raw = path.read_bytes()
        if hashlib.sha256(raw).hexdigest() != page["sha256"]:
            raise ValueError(f"Page digest mismatch: {rel}")
        x, y, w, h = (page[k] for k in ("x", "y", "w", "h"))
        if min(x, y) < 0 or min(w, h) < 1 or x + w > width or y + h > height:
            raise ValueError(f"Page crop outside the canvas: {rel}")
        used = min(page_size, length - number * page_size)
        with Image.open(io.BytesIO(raw)) as image:
            # The production encoder pads its last sheet. An unpadded last sheet
            # is equally valid when every cell addressed by the player exists.
            if (
                image.width < min(used, cols) * w
                or image.height < ((used + cols - 1) // cols) * h
            ):
                raise ValueError(f"Truncated tile grid: {rel}")
            tiles = image.convert("RGBA")
        for cell in range(used):
            sx, sy = cell % cols * w, cell // cols * h
            frame = Image.new("RGBA", (width, height))
            frame.paste(tiles.crop((sx, sy, sx + w, sy + h)), (x, y))
            yield number * page_size + cell, frame
