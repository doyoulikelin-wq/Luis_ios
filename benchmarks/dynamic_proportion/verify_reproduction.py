"""Verify that a separate run reproduced the complete selected catalog and all its pages."""
import argparse
import hashlib
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "character_video"))
from atlas import atlas_digest, iter_frames, resolve_root


def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def lower_region(source_clip, clip, source, candidate, src_root, dst_root, core, first, last, y):
    original = iter_frames(source_clip, src_root, source)
    repaired = iter_frames(clip, dst_root, candidate)
    pixels = hashlib.sha256()
    extra = []
    for (i, a), (j, b) in zip(original, repaired, strict=True):
        if i != j:
            raise ValueError(f"Frame order differs on {clip['id']}")
        if first <= i <= last:
            box = (0, y, source["width"], source["height"])
            x, z = a.crop(box).tobytes(), b.crop(box).tobytes()
            if x != z:
                raise ValueError(f"Native lower region differs on {clip['id']} F{i}")
            pixels.update(z)
            if not core["source_first"] <= i <= core["source_last"]:
                extra.append(i)
    return {"first":first, "last":last, "top":y, "verified_rgba_sha256":pixels.hexdigest(),
            "extra_frames_outside_protected_core":extra}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("source-catalog", "source-atlas", "selected", "reproduced", "out"):
        parser.add_argument("--"+key, required=True, type=Path)
    args = parser.parse_args()
    original, selected, reproduced = [
        json.loads(p.read_bytes()) for p in (args.source_catalog, args.selected, args.reproduced)
    ]
    if args.reproduced.resolve() == args.selected.resolve():
        parser.error("An independent output directory is required")
    if (not selected["complete"] or selected != reproduced
            or sha(args.selected) != sha(args.reproduced)
            or [c["id"] for c in selected["actions"]] != [c["id"] for c in original["actions"]]):
        raise ValueError("The independent catalog differs from the complete selection")
    lower = {"60":(9,115,221), "80":(65,114,240)}
    bounds = {}
    results = []
    folder = Path(__file__).resolve().parent
    builders = {name:sha(folder/name) for name in
                ("build_candidates.py", "flow_bridge.py", "production-overrides.json",
                 "recover_handoffs.py","verify_reproduction.py")}
    historical_builders = {}
    page_count = protected = extra = total_bytes = 0
    selected_root, reproduced_root = args.selected.parent, args.reproduced.parent
    restored = reproduced_root/"recovery.json"
    recovery = json.loads(restored.read_bytes()) if restored.is_file() else None
    if recovery and (recovery["restorer_sha256"] != builders["recover_handoffs.py"]
                     or recovery["catalog_sha256"] != sha(args.selected)
                     or recovery["source_catalog_sha256"] != sha(args.source_catalog)):
        raise ValueError("Recovery metadata differs from the selected input or installed restorer")
    recovered_rows = {r["id"]:r for r in recovery["actions"]} if recovery else {}
    for source_clip, clip in zip(original["actions"], selected["actions"], strict=True):
        ident = clip["id"]
        before, after = [json.loads((root/"audit"/f"{ident}.json").read_bytes())
                         for root in (selected_root, reproduced_root)]
        if before["clip"] != clip or before["source_sha256"] != atlas_digest(source_clip):
            raise ValueError(f"Stale selection receipt for {ident}")
        configs = [record.pop("config") for record in (before, after)]
        # Earlier production receipts keep their real historical code revision.
        # All other input identities, policy choices and resulting pixels must agree.
        historical = configs[0].pop("builder")
        historical_builders[historical] = historical_builders.get(historical, 0)+1
        if configs[1].pop("builder") != (historical if recovery else builders["build_candidates.py"]):
            raise ValueError(f"Reproduction did not use the current builder for {ident}")
        if before != after or configs[0] != configs[1]:
            raise ValueError(f"Reproduced receipt differs on {ident}")
        if recovery and recovered_rows[ident]["rgba_sha256"] != before["verified_rgba_sha256"]:
            raise ValueError(f"Recovered pixels differ for {ident}")
        for page in clip["pages"]:
            x, z = selected_root/page["file"], reproduced_root/page["file"]
            if sha(x) != page["sha256"] or sha(z) != page["sha256"]:
                raise ValueError(f"Reproduction page differs: {page['file']}")
            page_count += 1
            total_bytes += x.stat().st_size
        core = before["protected_core"]
        if ident != selected["idleId"]:
            protected += core["source_last"]-core["source_first"]+1
        if ident in lower:
            bounds[ident] = lower_region(source_clip, clip, original, selected,
                                         resolve_root(args.source_atlas), selected_root, core, *lower[ident])
            extra += len(bounds[ident]["extra_frames_outside_protected_core"])
        results.append({"id":ident, "frames":clip["length"], "entry":clip["entry"], "resume":clip["resume"],
                        "rgba_sha256":before["verified_rgba_sha256"], "atlas_sha256":atlas_digest(clip)})
    proof = {"selected_and_reproduced_catalog_sha256":sha(args.selected),
             "mode":"native originals and approved lossless interpolation frames" if recovery else "direct model inference",
             "approved_checkpoints_sha256":recovery["checkpoints_sha256"] if recovery else None,
             "current_recipe_sha256":builders, "actions":len(results),
             "historical_production_builder_counts":historical_builders,
             "frames":sum(r["frames"] for r in results), "pages":page_count, "page_bytes":total_bytes,
             "complete_original_frames_outside_idle":protected, "extra_native_lower_frames":extra,
             "native_lower_regions":bounds, "records":results}
    args.out.parent.mkdir(parents=True, exist_ok=True)
    tmp = args.out.with_suffix(".part")
    tmp.write_text(json.dumps(proof, ensure_ascii=False, indent=1)+"\n", encoding="utf8")
    tmp.replace(args.out)
    print(f'{len(results)} assets, {page_count} identical pages, {protected} protected + {extra} lower')


if __name__ == "__main__":
    main()
