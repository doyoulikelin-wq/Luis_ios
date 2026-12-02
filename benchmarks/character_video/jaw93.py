"""Locate the doubled lower jaw from Luis_ios issue 1 in frontal DPSK footage."""

import argparse
import hashlib
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

if __package__:
    from .atlas import atlas_digest, iter_frames, resolve_root
else:
    from atlas import atlas_digest, iter_frames, resolve_root


HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
SPEC_TEXT = (HERE / "jaw93-spec.json").read_text(encoding="utf8")  # universal newlines
SPEC = json.loads(SPEC_TEXT)
SPEC_SHA256_LF = hashlib.sha256(SPEC_TEXT.encode("utf8")).hexdigest()


def rgb_image(frame):
    if frame.mode == "RGBA":
        base = Image.new("RGBA", frame.size, tuple(SPEC["composite"]) + (255,))
        return Image.alpha_composite(base, frame).convert("RGB")
    return frame.convert("RGB")


def summed_windows(values, height, width):
    table = np.pad(values, ((1, 0), (1, 0))).cumsum(axis=0).cumsum(axis=1)
    return (
        table[height:, width:]
        - table[:-height, width:]
        - table[height:, :-width]
        + table[:-height, :-width]
    )


class JawTracker:
    """Translation-only normalized cross correlation above the jaw, independent of jaw scores."""

    def __init__(self, upper_face):
        tracking = SPEC["tracking"]
        x, y, right, bottom = tracking["template"]
        left, top, end_x, end_y = tracking["search"]
        self.offset = (left - x, top - y)
        if upper_face.mode != "L" or upper_face.size != (right - x, bottom - y):
            raise ValueError(
                "Reference patch must use the calibrated dimensions and greyscale"
            )
        patch = np.array(upper_face, dtype=float)
        patch -= patch.mean()
        self.patch_shape = patch.shape
        self.norm = np.linalg.norm(patch)
        self.fft_shape = (end_y - top, end_x - left)
        self.template_fft = np.fft.rfft2(patch, s=self.fft_shape, axes=(0, 1)).conj()

    def locate(self, frame):
        region = frame.convert("L").crop(tuple(SPEC["tracking"]["search"]))
        search = np.asarray(region, dtype=float)
        h, w = self.patch_shape
        # Only locations at which the complete template fits are considered.
        numerator = np.fft.irfft2(
            np.fft.rfft2(search) * self.template_fft, s=self.fft_shape, axes=(0, 1)
        )
        sums = summed_windows(search, h, w)
        variances = np.maximum(0, summed_windows(search**2, h, w) - sums**2 / (w * h))
        denom = self.norm * np.sqrt(variances)
        scores = np.zeros_like(denom)
        np.divide(
            numerator[: denom.shape[0], : denom.shape[1]],
            denom,
            out=scores,
            where=denom > 1e-7,
        )
        y, x = np.unravel_index(scores.argmax(), scores.shape)
        return (
            int(x + self.offset[0]),
            int(y + self.offset[1]),
            float(np.clip(scores[y, x], -1, 1)),
        )


def measure_band(frame, dx, dy):
    p = SPEC["profile"]
    left = np.arange(*p["left_x"])
    xs = np.concatenate((left, np.arange(*p["right_x"]))) + dx
    ys = np.arange(*p["valley_y"]) + dy
    # Sample columns span both outer cheeks; the nose, central neck and collar fold are excluded.
    rgb = np.asarray(frame)[:, xs].astype(np.float32)
    luma = rgb @ np.array([0.299, 0.587, 0.114], dtype=np.float32)

    def warm(colour):
        red, green, blue = colour.transpose(2, 0, 1)
        return (
            (red > blue + p["skin_min_red_over_blue"])
            & (red > green + p["skin_min_red_over_green"])
            & (green > p["skin_min_green"])
        )

    upper = np.mean([rgb[ys + offset] for offset in p["upper_offsets"]], axis=0)
    hi = np.mean([luma[ys + offset] for offset in p["upper_offsets"]], axis=0)
    valley = luma[ys]
    tol = p["valley_neighbor_tolerance"]
    valid = (
        warm(upper)
        & (hi > p["min_upper_luma"])
        & (valley >= p["min_valley_luma"])
        & (hi - valley >= p["min_first_drop"])
        & (valley <= luma[ys - 1] + tol)
        & (valley <= luma[ys + 1] + tol)
    )
    best = np.zeros(len(xs))
    for distance in range(*p["recovery_distance_px"]):
        y = ys + distance
        lower = (rgb[y] + rgb[y - 1]) / 2
        peak = (luma[y] + luma[y - 1]) / 2
        below = np.minimum.reduce(
            [luma[y + offset] for offset in p["second_edge_offsets"]]
        )
        rebound, second_drop = peak - valley, peak - below
        match = (
            valid
            & warm(lower)
            & (peak > p["min_recovered_luma"])
            & (rebound >= p["min_recovery"])
            & (second_drop >= p["min_second_drop"])
            & (np.max(abs(upper - lower), axis=2) <= p["max_skin_channel_change"])
        )
        amplitude = np.minimum.reduce([hi - valley, rebound, second_drop])
        best = np.maximum(best, np.where(match, amplitude, 0).max(axis=0))
    positive = best[best > 0]
    return (
        int(np.count_nonzero(best[: len(left)])),
        int(np.count_nonzero(best[len(left) :])),
        round(float(np.median(positive)), 1) if positive.size else 0.0,
    )


def screen(frame, tracker):
    if frame.size != tuple(SPEC["canvas"]):
        raise ValueError(
            f"Expected native DPSK canvas {SPEC['canvas']}, got {frame.size}"
        )
    rgb = rgb_image(frame)
    dx, dy, conf = tracker.locate(rgb)
    record = dict(dx=dx, dy=dy, tracking_ncc=round(conf, 4))
    if conf < SPEC["tracking"]["minimum_ncc"]:
        return dict(
            record,
            status="untracked",
            left_cols=None,
            right_cols=None,
            median_band_contrast_8bit=None,
        )
    left, right, contrast = measure_band(rgb, dx, dy)
    status = (
        "candidate"
        if min(left, right) >= SPEC["profile"]["min_columns_per_cheek"]
        else "no_candidate"
    )
    return dict(
        record,
        status=status,
        left_cols=left,
        right_cols=right,
        median_band_contrast_8bit=contrast,
    )


def canonical_tracker():
    # Versioned v1 idle crop stays fixed even if the current candidate changes.
    tracking = SPEC["tracking"]
    with Image.open(HERE / tracking["reference_patch"]) as patch:
        if (
            hashlib.sha256(patch.tobytes()).hexdigest()
            != tracking["reference_l8_sha256"]
        ):
            raise ValueError("Calibrated tracking template changed")
        return JawTracker(patch)


def preview_frames(path):
    import av  # Optional; the atlas path and fixture tests need only NumPy and Pillow.

    with av.open(str(path)) as source:
        for i, frame in enumerate(source.decode(video=0)):
            yield i, frame.to_image()


def intervals(indices):
    runs = []
    for i in indices:
        if runs and i == runs[-1][1] + 1:
            runs[-1][1] = i
        else:
            runs.append([i, i])
    return runs


def evidence_sheet(frames, records, output):
    selected = {i for i in SPEC["regression"]["without_duplicate"] if i in frames}
    for start, end in intervals(
        [r["frame"] for r in records if r["status"] == "candidate"]
    ):
        selected.update((start, (start + end) // 2, end))
    selected.update(i for i in SPEC["regression"]["confirmed_duplicate"] if i in frames)
    if not selected:
        selected.add(records[0]["frame"])
    selected = sorted(selected)
    cell_w, cell_h = 212, 180
    sheet = Image.new(
        "RGB", (4 * cell_w, ((len(selected) + 3) // 4) * cell_h), (20, 25, 31)
    )
    draw = ImageDraw.Draw(sheet)
    for n, i in enumerate(selected):
        r = records[i]
        x, y = (n % 4) * cell_w, (n // 4) * cell_h
        crop = frames[i].resize((208, 146), Image.Resampling.NEAREST)
        sheet.paste(crop, (x, y))
        line = f"F{i:03}  L/R {r['left_cols']}/{r['right_cols']}"
        draw.text((x + 3, y + 147), line, fill="white")
        draw.text((x + 3, y + 162), r["status"], fill="#ffd37f")
    output.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(output)


def compare(frames, source, evidence=None, expected_frames=None):
    if expected_frames is not None and expected_frames < 1:
        raise ValueError("Expected frame count must be positive")
    tracker = canonical_tracker()
    records, crops = [], {}
    for i, frame in frames:
        if i != len(records):
            raise ValueError("Expected continuous zero-based frame numbering")
        record = dict(frame=i, **screen(frame, tracker))
        records.append(record)
        if evidence:
            dx, dy = record["dx"], record["dy"]
            crops[i] = rgb_image(frame).crop((264 + dx, 150 + dy, 368 + dx, 223 + dy))
    if not records:
        raise ValueError("Empty input")
    candidates = intervals([r["frame"] for r in records if r["status"] == "candidate"])
    untracked = intervals([r["frame"] for r in records if r["status"] == "untracked"])
    if evidence:
        evidence_sheet(crops, records, evidence)
    coverage = "expected_length_unspecified"
    if expected_frames is not None:
        coverage = (
            "complete" if len(records) == expected_frames else "frame_count_mismatch"
        )
    return dict(
        spec=SPEC["version"],
        spec_sha256_lf=SPEC_SHA256_LF,
        source=source,
        frames=len(records),
        frame_origin=0,
        expected_frames=expected_frames,
        coverage=coverage,
        candidate_ranges_inclusive=candidates,
        untracked_ranges_inclusive=untracked,
        screening="review_required"
        if candidates or untracked or coverage != "complete"
        else "no_candidate",
        human_adjudication="pending",
        per_frame=records,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument(
        "--preview", type=Path, help="Decoded candidate preview, any SHA-256"
    )
    mode.add_argument(
        "--atlas-root", type=Path, help="Candidate atlas described by --catalog"
    )
    parser.add_argument("--catalog", type=Path, default=REPO / "assets/catalog.json")
    parser.add_argument("--action", default="93")
    parser.add_argument(
        "--expected-frames",
        type=int,
        help="Expected presentation frame count. For the v1 final MP4 use 130; for the intermediate use 120. Atlas mode uses its catalog.",
    )
    parser.add_argument("--report", type=Path, required=True)
    parser.add_argument(
        "--evidence",
        type=Path,
        help="Write labelled ROI crops for visual review (.png)",
    )
    args = parser.parse_args()
    expected_frames = args.expected_frames
    if expected_frames is not None and expected_frames < 1:
        parser.error("--expected-frames must be positive")
    if args.preview:
        source = dict(
            kind="decoded_video",
            file=args.preview.name,
            sha256=hashlib.sha256(args.preview.read_bytes()).hexdigest(),
        )
        frames = preview_frames(args.preview)
    else:
        catalog = json.loads(args.catalog.read_text(encoding="utf8"))
        clip = next((c for c in catalog["actions"] if c["id"] == args.action), None)
        if clip is None:
            parser.error(f"Action {args.action} absent from catalog")
        if expected_frames is not None and expected_frames != clip["length"]:
            parser.error("Expected frame count conflicts with atlas catalog length")
        expected_frames = clip["length"]
        source = dict(kind="atlas", action=args.action, sha256=atlas_digest(clip))
        frames = iter_frames(clip, resolve_root(args.atlas_root), catalog)
    report = compare(frames, source, args.evidence, expected_frames)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(
        json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf8"
    )
    print(
        json.dumps(
            {k: v for k, v in report.items() if k != "per_frame"}, ensure_ascii=False
        )
    )
    if report["coverage"] == "frame_count_mismatch":
        raise SystemExit(2)


if __name__ == "__main__":
    main()
