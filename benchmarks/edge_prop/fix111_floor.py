"""Rebuild action 111's illuminated ground from the phase-matched transparent driver."""
import argparse
import hashlib
import json
from pathlib import Path

import av
import cv2
import numpy as np
from PIL import Image, ImageDraw

from edge_metrics import composite
from edge_pilot111 import step_stats
from edge_rect import RULE, legs, rectangle
from edge_scan import atlas_digest, iter_frames, resolve_root


ATLAS = "b97d2ef9cc22ea88951a83157ba63d02db957a4d3bbebda915fcaa31afe25527"
NATIVE = "f4466209119664050eda0d686238928b877f216ed79bab67dbe1a94df7ff2971"
RAW = "9a541fc8898c593da033f6433e6fd290959a2e4e8dbc1096842af7372074e2e6"
WEBM = "25da448acdbba49c2d4b209d24053b6dd1b79e656273d1f3e659385dc2bc3759"
Y0, Y1, X0, X1 = 295, 360, 50, 455
YY, XX = np.mgrid[Y0:Y1, X0:X1]
GROUND = (((XX-247)/192)**2 + ((YY-331)/27)**2 < 1)
GROUND &= (YY >= 309) | ((XX < 277) & (YY >= 306))
LIT = range(63, 109)


def sha(path):
    with path.open("rb") as src:
        return hashlib.file_digest(src, "sha256").hexdigest()


def dilate(m, radius):
    k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2*radius+1, 2*radius+1))
    return cv2.dilate(m.astype(np.uint8), k).astype(bool)


def ground_colour(im):
    r, g, b = im[..., :3].astype(np.int16).transpose(2, 0, 1)
    return (abs(r-g) <= 17) & (g >= b+4) & (r >= 62) & (b >= 43) & (r < 210) & (g-b <= 59)


def layers(im):
    a = im[..., 3]
    olive = ground_colour(im)
    # Guard navy shoes, black ink, brown trunk, evergreen, snow and their
    # antialiased borders. A transparent pixel need not carry meaningful RGB.
    foreground = (a >= 13) & ~olive
    protected = dilate(foreground, 2)
    # The continuous original trunk is retained, including olive rim pixels.
    trunk = (XX >= 201) & (XX <= 237) & (YY <= 325)
    return olive, protected | trunk


def premult(im):
    p = im.astype(np.float32)
    p[..., :3] *= p[..., 3:4]/255.0
    return p


def gaussian(field, sx, sy):
    return cv2.GaussianBlur(field, (0, 0), sigmaX=sx, sigmaY=sy)


def normalize(field, weight, sx, sy):
    denom = gaussian(weight, sx, sy)
    return gaussian(field*weight[..., None], sx, sy) / np.maximum(denom[..., None], 1e-5), denom


def snow_mask(source, frame):
    """Track the two flakes that cross the pool against the unobscured driver."""
    mask = np.zeros(XX.shape, bool)
    if frame < 92:
        return mask
    v = source.astype(np.float32)
    r, g, b, a = v.transpose(2, 0, 1)
    for start, lo, hi in ((92, 132, 165), (95, 271, 293)):
        if frame < start:
            continue
        track = (XX >= lo) & (XX < hi) & (YY >= 303) & (YY <= 345)
        seed = np.clip(b-147, 0, 100)*np.clip(27-g+b, 0, 25)*a*track
        if seed.sum() == 0:
            continue
        xc, yc = (XX*seed).sum()/seed.sum(), (YY*seed).sum()/seed.sum()
        rx, ry = (12, 12) if frame >= 106 else (10, 9)
        nearby = ((XX-xc)/rx)**2 + ((YY-yc)/ry)**2 <= 1
        neighbors = (abs(XX-xc) >= rx+2) & (abs(XX-xc) <= rx+6)
        base = np.median(a[neighbors].reshape(len(a), -1), axis=1)[:, None]
        lit_snow = (b >= 145) & (g-b < 23)
        # Source alpha isolates tinted lower limbs against fading ground.
        bright = (a-base > 30) & (b > 84) & (g-b < 29)
        traced = nearby & (a > 8) & (abs(r-g) < 17) & (lit_snow | bright)
        mask |= dilate(traced, 1)
    return mask


def repair(old, driver, i):
    native = old[Y0:Y1, X0:X1]
    src = driver[Y0:Y1, X0:X1]
    olive, protected = layers(native)
    source_olive, occupied = layers(src)
    snow = snow_mask(src, i)
    occupied |= snow
    pa, sa = native[..., 3], src[..., 3]
    # Empty or lit floor are legitimate samples. Exclude the original actor
    # entirely, including its hair and the interpolated edges of its shoes.
    valid = ~occupied & (source_olive | (sa < 13))
    data = premult(src)
    data[(~source_olive) & (sa < 13)] = 0
    # Calibrate the authentic light envelope against the unobscured left
    # side. F108 has a genuine fade on the left but the old plate stays opaque.
    native_reference = (XX < 265) & (YY >= 323) & GROUND & (sa > 40) & source_olive & olive & ~protected
    exposure = float(np.clip(np.median(pa[native_reference]/sa[native_reference]), 0, 1.02))
    data *= exposure
    # Source holes belong to the old actor. Interpolate along the long axis
    # of the pool to avoid painting a dark silhouette at its feet.
    wide, _ = normalize(data, valid.astype(np.float32), 23, 3.1)
    narrow, denom = normalize(data, valid.astype(np.float32), 6.3, 2.9)
    w = np.clip((denom-0.06)/0.36, 0, 1)[..., None]
    corrected = narrow*w + wide*(1-w)
    # Restore the tree's painted dark contact ellipse from the same frame,
    # with a soft transition. Smoothing the broad pool must not erase it.
    contact = np.clip(1.2-(((XX-221)/72)**2 + ((YY-330.5)/8.0)**2), 0, 1)
    keep, _ = normalize(data, valid.astype(np.float32), 1.65, 0.9)
    corrected += (keep-corrected)*contact[..., None]
    # Snow is observed on top of the original light. Transfer its source
    # premultiplied residual onto the rebuilt floor. A binary cutout here
    # would carry the old block-shaped floor into a fading snowflake.
    if snow.any():
        clean = corrected / max(exposure, 1e-4)
        original = premult(src)
        base_a, original_a = clean[..., 3], original[..., 3]
        base_rgb = clean[..., :3]*255 / np.maximum(base_a[..., None], 1.0)
        src_rgb = src[..., :3].astype(np.float32)
        alpha_signal = (original_a-base_a)/np.maximum(255-base_a, 15)
        blue_signal = (src_rgb[..., 2]-base_rgb[..., 2])/np.maximum(200-base_rgb[..., 2], 16)
        flake_alpha = np.clip(np.maximum(alpha_signal, blue_signal), 0, 1)
        strength = gaussian(snow.astype(np.float32), 2, 1.6)
        residual = original-clean + flake_alpha[..., None]*(clean-corrected)
        corrected += strength[..., None]*residual
    near = dilate(((olive & (pa >= 6)) | (source_olive & (sa >= 6))) & GROUND, 7)
    eligible = GROUND & near & ~protected & (olive | (pa < 13))
    # Never change hidden RGB alone. The pre-multiplication threshold caps
    # any discarded tail at 1/255 of the full contrast.
    alpha = np.clip(np.rint(corrected[..., 3]), 0, 255).astype(np.uint8)
    eligible &= (alpha > 1) | (pa > 1)
    rgb = np.clip(np.rint(255*corrected[..., :3]/np.maximum(corrected[..., 3:4], 1e-4)), 0, 255)
    after = old.copy()
    patch = after[Y0:Y1, X0:X1]
    patch[eligible, :3] = rgb[eligible].astype(np.uint8)
    patch[eligible, 3] = alpha[eligible]
    patch[eligible & (alpha == 0)] = 0
    mask = np.zeros(old.shape[:2], np.uint8)
    mask[Y0:Y1, X0:X1] = eligible*255
    return after, mask, exposure


def sharp_runs(alpha, valid):
    # A smooth pool can change by >15 alpha levels on every row. Isolate
    # a single unusually abrupt step relative to its two neighboring steps.
    grad = np.diff(alpha.astype(np.float32), axis=0)
    abrupt = abs(grad[1:-1] - (grad[:-2]+grad[2:])*.5) >= 15
    abrupt &= valid[:-3] & valid[1:-2] & valid[2:-1] & valid[3:]
    runs = cv2.morphologyEx(abrupt.astype(np.uint8), cv2.MORPH_OPEN, np.ones((1,12), np.uint8))
    _, _, stats, _ = cv2.connectedComponentsWithStats(runs)
    return {"runs": len(stats)-1, "max_length": int(stats[1:, 2].max(initial=0))}


def floor_metrics(im, guard):
    patch = im[Y0:Y1, X0:X1]
    floor = np.where(GROUND & ~guard, patch[..., 3], 0).astype(np.uint8)
    rgba = np.zeros((*floor.shape, 4), np.uint8)
    rgba[..., 3] = floor
    corner = rectangle(Image.fromarray(rgba))
    if corner:
        corner["corner"][0] += X0
        corner["corner"][1] += Y0
        corner["box"][0] += X0
        corner["box"][1] += Y0
    valid = GROUND & ~guard
    a = im[..., 3].astype(np.int16)
    dy = np.diff(a, axis=0)
    seam = abs(dy[334,306:374] - 0.5*(dy[333,306:374]+dy[335,306:374]))
    return {"ground_corner": corner, "ground_vertical_legs": len(legs(floor)),
            "horizontal_abrupt": sharp_runs(patch[..., 3], valid),
            "vertical_abrupt": sharp_runs(patch[..., 3].T, valid.T),
            "y335_median_excess_step": float(np.median(seam)),
            "ground_horizontal_legs": len(legs(floor.T)), **step_stats(im)}


def panel(before, after, i):
    panel = Image.new("RGB", (832, 362), (243, 241, 232))
    d = ImageDraw.Draw(panel)
    for c, frame in enumerate((before, after)):
        x = c*416 + 5
        d.text((x, 3), ("Original" if c == 0 else "Repaired") + f"   F{i:03}   {i/24:.3f} s", fill="black")
        panel.paste(Image.fromarray(composite(frame, (245, 239, 224))).resize((336, 189), Image.Resampling.LANCZOS), (x+35, 20))
        for n, bg in enumerate(((245, 239, 224), (28, 33, 45))):
            tile = composite(frame[Y0:Y1, X0:X1], bg)
            panel.paste(Image.fromarray(tile), (x, 215+n*70))
    return panel


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--catalog", type=Path, required=True)
    parser.add_argument("--atlas", type=Path)
    parser.add_argument("--driver-raw", type=Path, required=True)
    parser.add_argument("--driver-map", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    cv2.setNumThreads(1)
    catalog = json.loads(args.catalog.read_bytes())
    action = next(a for a in catalog["actions"] if a["id"] == "111")
    driver_map = json.loads(args.driver_map.read_bytes())
    if atlas_digest(action) != ATLAS or sha(args.driver_raw) != RAW or driver_map["source_sha256"] != WEBM:
        raise ValueError("Action 111 input changed. Check the source coordinates and phases.")
    if driver_map["source_frame_indices_0_based"] != np.rint(np.linspace(0, 240, 120)).astype(int).tolist():
        raise ValueError("Driver sample phases differ from the reviewed action.")
    driver = np.memmap(args.driver_raw, np.uint8, "r", shape=(120, 360, 640, 4))
    root = resolve_root(args.atlas or args.catalog.parent)
    for sub in ("rgba", "mask"):
        (args.out/sub).mkdir(exist_ok=True, parents=True)
    sh, ch = hashlib.sha256(), hashlib.sha256()
    records, changed = [], []
    movie_path = args.out/"111-before-after.mp4"
    stream = None
    with av.open(str(movie_path), "w") as movie:
        stream = movie.add_stream("libx264", rate=24)
        stream.width, stream.height, stream.pix_fmt = 832, 362, "yuv420p"
        stream.options = {"crf": "15", "preset": "veryfast"}
        for i, old_image in iter_frames(action, root, catalog):
            old = np.asarray(old_image)
            after, mask = old, np.zeros(old.shape[:2], np.uint8)
            exposure = None
            if i in LIT:
                after, mask, exposure = repair(old, driver[i-5], i)
            delta = np.any(after != old, axis=2)
            if delta.any():
                changed.append(i)
            if np.any(delta & (mask == 0)):
                raise AssertionError(f"Unexpected change on F{i}")
            sh.update(old.tobytes())
            Image.fromarray(after).save(args.out/"rgba"/f"{i:03}.png", compress_level=3)
            Image.fromarray(mask).save(args.out/"mask"/f"{i:03}.png", compress_level=3)
            with Image.open(args.out/"rgba"/f"{i:03}.png") as persisted:
                disk = np.asarray(persisted)
                if not np.array_equal(disk, after):
                    raise AssertionError(f"RGBA roundtrip failed at F{i}")
                ch.update(disk.tobytes())
            proof = {"frame": i, "changed_pixels": int(delta.sum())}
            _, guard = layers(old[Y0:Y1, X0:X1])
            snow = np.zeros(XX.shape, bool)
            if exposure is not None:
                patch = old[Y0:Y1, X0:X1]
                snow = snow_mask(driver[i-5,Y0:Y1,X0:X1], i)
                snow_core = snow & guard & (patch[..., 3] > 90)
                proof.update(driver_sample=i-5, driver_frame=driver_map["source_frame_indices_0_based"][i-5],
                             native_light_scale=exposure, protected_mismatches=int(delta[Y0:Y1, X0:X1][guard].sum()),
                             protected_snow_core_pixels=int(snow_core.sum()),
                             snow_core_mismatches=int(delta[Y0:Y1, X0:X1][snow_core].sum()))
            # The driver independently identifies the two foreground flakes.
            # Retain their unmasked detector results to make the exclusion auditable.
            if snow.any():
                proof["before_corner_including_snow"] = floor_metrics(old, guard)["ground_corner"]
                proof["after_corner_including_snow"] = floor_metrics(after, guard)["ground_corner"]
            proof["before"] = floor_metrics(old, guard | snow)
            proof["after"] = floor_metrics(after, guard | snow)
            records.append(proof)
            sample = panel(old, after, i)
            if i in (63, 70, 90, 107, 108):
                sample.save(args.out/f"111-F{i:03}-comparison.png")
            for packet in stream.encode(av.VideoFrame.from_image(sample)):
                movie.mux(packet)
        for packet in stream.encode():
            movie.mux(packet)
    with av.open(str(movie_path)) as movie:
        total = sum(1 for _ in movie.decode(video=0))
    if total != 130 or sh.hexdigest() != NATIVE or changed != list(LIT):
        raise AssertionError("Unexpected native sequence, scope or video length")
    def alert_indices(stage, metrics):
        return [row["frame"] for row in records if any(
            row[stage][k]["runs"] if k.endswith("abrupt") else row[stage][k] for k in metrics)]

    checks = {stage: {"corner_frames": alert_indices(stage, ("ground_corner",)),
                      "sharp_line_frames": alert_indices(stage, ("horizontal_abrupt", "vertical_abrupt"))}
              for stage in ("before", "after")}
    if checks["before"]["sharp_line_frames"] != list(LIT) or any(checks["after"].values()):
        raise AssertionError("Ground discontinuity regression")
    report = {"id": "111", "atlas_sha256": ATLAS, "source_rgba_sha256": sh.hexdigest(),
              "candidate_rgba_sha256": ch.hexdigest(), "changed_frames": changed, "total_frames": total,
              "fps": 24, "entry": action["entry"], "resume": action["resume"], "outside_mask_mismatches": 0,
              "ground_roi_xyxy": [X0, Y0, X1, Y1], "driver_webm_sha256": WEBM, "driver_raw_sha256": RAW,
              "ground_checks": checks, "sharp_line_rule": {"minimum_length": 12, "minimum_local_excess_alpha": 15,
                 "orientation": "axis-aligned", "support": "four valid floor samples, character excluded"},
              "driver_map_sha256": sha(args.driver_map), "corner_rule": RULE, "frames": records,
              "preview": movie_path.name, "preview_sha256": sha(movie_path)}
    (args.out/"trial.json").write_text(json.dumps(report, ensure_ascii=False, indent=1), encoding="utf8")
    print(ch.hexdigest(), changed[0], changed[-1])


if __name__ == "__main__":
    main()
