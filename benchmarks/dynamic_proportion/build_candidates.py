"""Build a standalone lossless atlas with handoffs to the historical moving idle."""
import argparse
import hashlib
import json
import os
import shutil
import sys
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "character_video"))
sys.path.insert(0, str(HERE.parent / "character_shape"))
from atlas import atlas_digest, iter_frames, resolve_root
from landmarks import extract
from flow_bridge import Motion, bridge

SIZE = (120, 360, 640, 4)
RECIPE = "old-idle-proportion-v2"
# These phases lie inside the original turn / return-to-front animation. The
# narrow resting portrait and its approach at either end of the loop are excluded.
PHASES = tuple(range(12, 21)) + tuple(range(27, 36)) + tuple(range(56, 65)) + tuple(range(90, 109))
GUARD = 3
BG = np.array([241, 228, 206], np.uint32)


def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def sequence_sha(frames):
    digest = hashlib.sha256()
    for frame in frames:
        digest.update(np.ascontiguousarray(frame))
    return digest.hexdigest()


def save_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + f".{os.getpid()}.part")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf8")
    os.replace(tmp, path)


def load_reference(path):
    if path.suffix == ".npy":
        pixels = np.load(path, mmap_mode="r", allow_pickle=False)
    elif path.suffix == ".npz":
        with np.load(path, allow_pickle=False) as archive:
            pixels = archive["rgba"]
    else:
        if path.stat().st_size != np.prod(SIZE):
            raise ValueError(f"Wrong length for raw RGBA: {path}")
        pixels = np.memmap(path, dtype=np.uint8, mode="r", shape=SIZE)
    if pixels.dtype != np.uint8 or pixels.shape != SIZE:
        raise ValueError(f"Expected uint8 120x360x640x4: {path}")
    return pixels


def paint(frame):
    rgba = frame.astype(np.uint32)
    return ((rgba[..., :3]*rgba[..., 3:] + BG*(255-rgba[..., 3:]) + 127)//255).astype(np.uint8)


def features(frame):
    rgb = paint(frame)
    face = extract(cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR))
    values = None
    if face and face["good"]:
        values = np.array([face[k] for k in ("w", "h", "cheek")])
    # Crop only for scoring; neither the generation nor the deliverable uses these downsampled images.
    portrait = cv2.resize(rgb[55:310, 208:433], (47, 53), interpolation=cv2.INTER_AREA).astype(np.float32)
    return values, portrait


def match_side(source, idle, idle_features, tail, forced=None, forced_cut=None):
    direction = -1 if tail else 1
    outward = source[::-1] if tail else source
    indices = set(range(13, 27))
    if forced_cut is not None:
        indices.add(forced_cut)
    samples = {i: features(outward[i]) for i in sorted(indices)}
    comparable = [face for face, _ in samples.values() if face is not None]
    target = np.median(comparable, axis=0) if len(comparable) >= 3 else None
    choices = []
    # Select both the live idle phase and the first retained source drawing.
    # Geometry receives priority over clothing / hand appearance when the
    # near-frontal detector has several independent measurements.
    for phase in PHASES if forced is None else [forced]:
        first = (phase - int(tail)) % 120
        last = (first + direction*(GUARD-1)) % 120
        boundary_face = idle_features[first][0]
        endpoint_face, endpoint_photo = idle_features[last]
        if forced is None and boundary_face is None:
            continue
        for j in (14, 15, 16, 17, 18) if forced_cut is None else [forced_cut]:
            face, photo = samples[j]
            geometry = 0.
            if target is not None:
                geometry += 1.6*np.abs(np.log(target/boundary_face)).mean() if boundary_face is not None else .18
                geometry += .75*np.abs(np.log(target/endpoint_face)).mean() if endpoint_face is not None else .10
                geometry += .35*np.abs(np.log(face/target)).mean() if face is not None else .04
            appearance = np.abs(endpoint_photo - photo).mean()/255
            cost = float(geometry + .55*appearance + .0015*(j-14))
            choices.append((cost, phase, j))
    cost, phase, j = min(choices)
    first = (phase-int(tail)) % 120
    exact = [idle[(first+direction*k) % 120] for k in range(GUARD)]
    return exact, {"phase":phase, "core_index_from_edge":j, "fit_cost":round(cost, 5),
                   "usable_target_frames":len(comparable), "match_window_from_edge":[13, 26]}


def get_frames(clip, root, catalog):
    frames = np.empty((clip["length"], 360, 640, 4), dtype=np.uint8)
    for i, image in iter_frames(clip, root, catalog):
        frames[i] = np.asarray(image)
    return frames


def write_page(frames, page_index, folder, dest, page_size, cols):
    use = frames[page_index*page_size:(page_index+1)*page_size]
    # Preserve hidden RGB (including chroma in alpha-zero pixels) to permit an
    # independent byte-exact audit, not just comparison on a chosen background.
    occupied = np.any(use != 0, axis=(0, 3))
    rows, columns = np.where(occupied)
    x, y, right, bottom = (int(columns.min()), int(rows.min()), int(columns.max()+1), int(rows.max()+1))
    w, h = right-x, bottom-y
    tile = Image.new("RGBA", (cols*w, ((len(use)+cols-1)//cols)*h))
    for i, frame in enumerate(use):
        tile.paste(Image.fromarray(frame[y:bottom, x:right]), ((i%cols)*w, (i//cols)*h))
    relative = f"frames/{folder}/{page_index:02d}.webp"
    path = dest/relative
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".part")
    tile.save(tmp, format="WEBP", lossless=True, exact=True, method=1)
    os.replace(tmp, path)
    return {"file":relative, "x":x, "y":y, "w":w, "h":h, "sha256":sha(path)}


def publish_clip(source_clip, frames, core, source_root, output, catalog, entry, resume, policy):
    ident = source_clip["id"]
    folder = "idle" if ident == "01" else ident
    if policy:
        # Existing readers retain the old pages until the complete new manifest
        # is installed, including when an accepted repair changes just one action.
        folder += "-" + hashlib.sha256(json.dumps(policy, sort_keys=True).encode()).hexdigest()[:10]
    n, step = len(frames), catalog["pageSize"]
    pages = []
    for start in range(0, n, step):
        page_no = start//step
        if (core["source_kind"] == "published_atlas" and start >= core["candidate_first"]
                and min(start+step, n)-1 <= core["candidate_last"]):
            page = source_clip["pages"][page_no]
            path = output/page["file"]
            path.parent.mkdir(parents=True, exist_ok=True)
            if not path.is_file() or sha(path) != page["sha256"]:
                tmp = path.with_suffix(".part")
                shutil.copyfile(source_root/page["file"], tmp)
                os.replace(tmp, path)
            pages.append(page.copy())
        else:
            pages.append(write_page(frames, page_no, folder, output, step, catalog["cols"]))
    clip = {"id":ident, "name":source_clip["name"], "entry":entry, "resume":resume, "length":n, "pages":pages}
    expected = sequence_sha(frames)
    rebuilt = hashlib.sha256()
    for i, decoded in iter_frames(clip, output, catalog):
        arr = np.asarray(decoded)
        if not np.array_equal(arr, frames[i]):
            raise ValueError(f"{ident}/{i}: lossless atlas verification failed")
        rebuilt.update(arr)
    if rebuilt.hexdigest() != expected:
        raise ValueError(f"{ident}: complete decoded sequence digest mismatch")
    return clip, expected


def core_record(kind, first, last, src):
    return {"source_kind":kind, "source_first":first, "source_last":last,
            "candidate_first":first, "candidate_last":last, "sha256_rgba":sequence_sha(src[first:last+1])}


def preserve_prop_timing(outward, native, guards, head_cut, lower_cut, split_y, motion):
    """Preserve an observed prop onset / removal while the head follows its own matching pose."""
    # From lower_cut onward the lower half carries the original prop timing.
    # Before it, connect only to a real pose with the prop still absent.
    body = list(guards) + bridge(guards[-1], native[lower_cut], lower_cut-len(guards), motion)
    select = np.clip((np.arange(360, dtype=np.float32)-split_y)/12, 0, 1)[:,None]
    for i in range(len(guards), head_cut):
        lower = body[i] if i < lower_cut else native[i]
        top = outward[i]
        band = slice(split_y+1, split_y+12)
        w = select[band, :, None]
        high = top[band].astype(np.float32)
        low = lower[band].astype(np.float32)
        a, b = high[...,3:]/255, low[...,3:]/255
        coverage = a*(1-w)+b*w
        rgb = (high[...,:3]*a*(1-w)+low[...,:3]*b*w)/np.maximum(coverage,1e-6)
        combined = np.dstack((rgb,coverage[...,0]*255))
        # Keep a single edge when only one of the contours is covered.
        mismatch = np.abs(a-b)>.40
        combined = np.where(mismatch, np.where(w<.5, high, low), combined)
        top[band] = np.rint(np.clip(combined,0,255)).astype(np.uint8)
        top[split_y+12:] = lower[split_y+12:]


def make_action(clip, catalog, source_root, output, idle, old17, approved, idle_features, motion, policy):
    ident = clip["id"]
    entry = resume = 0
    input_sha = {}
    selections = {}
    if ident == "01":
        frames = idle
        guard = 0
        core = core_record("historical_idle", 0, len(frames)-1, idle)
    elif ident == "17":
        frames, guard, entry, resume = approved, 2, 60, 60
        core = core_record("historical_17", 8, 112, old17)
        if not np.array_equal(approved[8:113], old17[8:113]):
            raise ValueError("Approved trial does not preserve its designated historical 17 core")
        input_sha["historical_17_rgba"] = sequence_sha(old17)
        input_sha["approved_17_rgba"] = sequence_sha(approved)
    else:
        source = get_frames(clip, source_root, catalog)
        frames = source.copy()
        guard = GUARD
        for tail, label in [(False, "entry"), (True, "return")]:
            bound, match = match_side(source, idle, idle_features, tail, policy.get(label), policy.get(label+"_cut"))
            selections[label] = match
            n = match["core_index_from_edge"]
            side = frames[::-1] if tail else frames
            side[:guard] = bound
            # The entire moving character stays at its native scale and location.
            # The bridge occupies the existing lead-in/out, preserving the original core timing.
            side[guard:n] = bridge(bound[-1], side[n], n-guard, motion)
            if label+"_lower_cut" in policy:
                native = source[::-1] if tail else source
                lower_cut = policy[label+"_lower_cut"]
                if not guard < lower_cut <= n:
                    raise ValueError(f"{ident}: invalid lower-body bridge")
                preserve_prop_timing(side, native, bound, n, lower_cut, policy["split_y"], motion)
        entry, resume = selections["entry"]["phase"], selections["return"]["phase"]
        left, right = selections["entry"]["core_index_from_edge"], len(frames)-1-selections["return"]["core_index_from_edge"]
        core = core_record("published_atlas", left, right, source)
        if not np.array_equal(frames[left:right+1], source[left:right+1]):
            raise ValueError(f"{ident}: edited protected core")
    if ident != "01":
        if not all(np.array_equal(frames[k], idle[(entry+k)%120]) for k in range(guard)):
            raise ValueError("Entry guards do not match idle phase")
        if not all(np.array_equal(frames[-guard+k], idle[(resume-guard+k)%120]) for k in range(guard)):
            raise ValueError("Return guards do not match idle phase")
    new_clip, output_sha = publish_clip(clip, frames, core, source_root, output, catalog, entry, resume, policy)
    return {"recipe":RECIPE, "id":ident, "source_sha256":atlas_digest(clip), "input_sha256":input_sha,
            "protected_core":core, "entry_guard":{"phase":entry, "frames":guard},
            "exit_guard":{"resume_phase":resume, "frames":guard}, "phase_selection":selections,
            "verified_rgba_sha256":output_sha, "clip":new_clip}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("source-catalog", "source-atlas", "idle", "approved17", "historical17", "comfy", "weights", "out"):
        parser.add_argument("--"+name, required=True, type=Path)
    parser.add_argument("--device", choices=("cpu", "cuda"), default="cuda")
    parser.add_argument("--ids", nargs="+", help="Build a subset. IDs are exact catalog strings.")
    parser.add_argument("--phase-plan", type=Path, default=HERE/"production-overrides.json",
                        help="Reviewed per-action entry/return phase or distance-to-native-core overrides")
    parser.add_argument("--resume", action="store_true", help="Reuse already verified receipts with identical inputs")
    args = parser.parse_args()
    cv2.setNumThreads(2)
    catalog = json.loads(args.source_catalog.read_bytes())
    source_root, output = resolve_root(args.source_atlas), args.out.resolve()
    if output == source_root or output in source_root.parents or source_root in output.parents:
        raise ValueError("Candidate and release atlas directories must be separate")
    out_audit = output/"audit"
    out_audit.mkdir(parents=True, exist_ok=True)
    idle, old17, approved = [load_reference(path) for path in (args.idle, args.historical17, args.approved17)]
    plan = json.loads(args.phase_plan.read_bytes())
    signature = {"idle":sequence_sha(idle), "historical17":sequence_sha(old17), "approved17":sequence_sha(approved),
                 "rife":sha(args.weights), "builder":sha(Path(__file__)), "bridge":sha(HERE/"flow_bridge.py"),
                 "landmarks":sha(HERE.parent/"character_shape/landmarks.py"), "device":args.device}
    contract = json.loads((HERE/"contract-v2.json").read_bytes())
    for role, expected in contract["rgba_sha256"].items():
        if signature[role] != expected:
            raise ValueError(f"{role}: reference digest differs from frozen contract")
    index = {a["id"]:a for a in catalog["actions"]}
    ids = args.ids or list(index)
    if set(ids)-set(index):
        parser.error("Unknown action ID")
    if set(plan)-set(index):
        parser.error("Unknown phase-plan action ID")
    lo, hi = contract["active_phase_inclusive"]
    for ident, override in plan.items():
        allowed = {"entry", "return", "entry_cut", "return_cut", "entry_lower_cut", "return_lower_cut", "split_y"}
        if set(override)-allowed or any(
            type(value) is not int or not (
                200 <= value <= 300 if side=="split_y"
                else GUARD+1 <= value <= contract["protected_interior_margin_max"] if side.endswith("_cut")
                else lo <= value-int(side=="return") <= hi
            ) for side, value in override.items()
        ):
            parser.error(f"Invalid live phase for {ident}")
    idle_features = [features(frame) for frame in idle]
    network = None
    for ident in ids:
        path = out_audit/(ident+".json")
        clip = index[ident]
        config = {**signature, "phase_plan": plan.get(ident, {})}
        if args.resume and path.exists():
            previous = json.loads(path.read_bytes())
            if (previous.get("config") == config and previous["source_sha256"] == atlas_digest(clip)
                and all((output/p["file"]).is_file() and sha(output/p["file"]) == p["sha256"]
                        for p in previous["clip"]["pages"])):
                continue
        if ident not in ("01", "17") and network is None:
            network = Motion(args.comfy, args.weights, args.device)
        record = make_action(clip, catalog, source_root, output, idle, old17, approved, idle_features,
                             network, plan.get(ident, {}))
        record["config"] = config
        save_json(path, record)
        print(ident, record["clip"]["entry"], record["clip"]["resume"], flush=True)
    receipts = [json.loads((out_audit/(i+".json")).read_bytes()) for i in index if (out_audit/(i+".json")).exists()]
    manifest = {k:catalog[k] for k in ("version", "width", "height", "fps", "cols", "pageSize", "idleId")}
    manifest.update({"edition":RECIPE, "complete":len(receipts)==len(index),
                     "bundled":[r["id"] for r in receipts], "actions":[r["clip"] for r in receipts]})
    save_json(output/"catalog.json", manifest)


if __name__ == "__main__":
    main()
