"""Verify an explicitly protected region of a local edit, before video encoding.

Supply three directories of numbered PNGs, e.g. before/104.png, after/104.png
and masks/104.png. Each before/after pair must depict exactly the same exposure
on the same canvas. White mask pixels must stay identical. Supply a separate
mask for each frame. Exit 0 on pass, 1 on a changed protected pixel and 2 on
invalid input. Pixel coordinates start at the top left and each run is inclusive.
"""

import argparse
import json
from pathlib import Path
import sys

import numpy as np
from PIL import Image


def load_png(path, modes):
    with Image.open(path) as image:
        if image.format != "PNG" or image.n_frames != 1 or image.mode not in modes:
            raise ValueError(
                f"Expected a single PNG in mode {' or '.join(modes)}: {path}"
            )
        # Pillow can expose a 16-bit RGBA PNG as 8-bit RGBA by rounding.
        with path.open("rb") as stream:
            header = stream.read(25)
        if len(header) != 25 or header[24] not in (1, 8):
            raise ValueError(f"Unsupported PNG bit depth: {path}")
        if modes == ("RGB", "RGBA"):
            return np.array(image.convert("RGBA"))
        return np.array(image.convert("L"))


def compare_frame(before, after, mask):
    """Return changed pixels as row runs [y, x_first, x_last] in canvas space."""
    if before.shape != after.shape or before.shape[:2] != mask.shape:
        raise ValueError("Frame and mask sizes must match")
    if not np.all((mask == 0) | (mask == 255)):
        raise ValueError("The mask must contain only black and white pixels")
    protected = mask == 255
    if not protected.any():
        raise ValueError("The protection mask is empty")
    visible = (before[:, :, 3] != 0) | (after[:, :, 3] != 0)
    changed = protected & visible & np.any(before != after, axis=2)
    runs = []
    for y in np.flatnonzero(changed.any(axis=1)):
        transitions = np.flatnonzero(np.diff(changed[y], prepend=False, append=False))
        for start, stop in transitions.reshape(-1, 2):
            runs.append([int(y), int(start), int(stop - 1)])
    return int(protected.sum()), int(changed.sum()), runs


def scan(before_dir, after_dir, mask_dir, first, last):
    if first < 0 or first > last:
        raise ValueError("Expected 0 <= first <= last (inclusive)")
    violations = []
    protected_count = changed_count = 0
    canvas_shape = None
    for index in range(first, last + 1):
        filename = f"{index}.png"
        try:
            before = load_png(before_dir / filename, ("RGB", "RGBA"))
            after = load_png(after_dir / filename, ("RGB", "RGBA"))
            mask = load_png(mask_dir / filename, ("1", "L"))
            protected, changed, runs = compare_frame(before, after, mask)
            if canvas_shape is not None and before.shape != canvas_shape:
                raise ValueError("Canvas size changed within the requested sequence")
            canvas_shape = before.shape
        except (OSError, ValueError) as exc:
            raise ValueError(f"Frame {index}: {exc}") from exc
        protected_count += protected
        changed_count += changed
        if changed:
            violations.append(
                {"frame": index, "changed_pixels": changed, "runs_y_xfirst_xlast": runs}
            )
    return {
        "status": "fail" if violations else "pass",
        "first_frame": first,
        "last_frame": last,
        "frames_checked": last - first + 1,
        "protected_samples": protected_count,
        "changed_protected_samples": changed_count,
        "violations": violations,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("before", "after", "masks"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--first", type=int, required=True)
    parser.add_argument("--last", type=int, required=True)
    args = parser.parse_args()
    try:
        result = scan(args.before, args.after, args.masks, args.first, args.last)
    except ValueError as exc:
        parser.exit(2, f"{exc}\n")
    print(json.dumps(result, indent=2))
    return int(result["status"] == "fail")


if __name__ == "__main__":
    sys.exit(main())
