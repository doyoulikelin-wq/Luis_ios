"""Replay the original screen, moving-idle build, verification and standalone delivery."""

import argparse
from pathlib import Path
import subprocess
import sys


HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]


def run(script, *args):
    subprocess.run([sys.executable, str(script), *(str(v) for v in args)], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=("screen", "build", "restore", "check", "release", "all"))
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--source-atlas", type=Path, required=True)
    parser.add_argument("--source-catalog", type=Path, default=REPO / "benchmarks/sources/catalog-v1.json")
    parser.add_argument("--references", type=Path, help="Directory containing idle, historical17 and approved17 NPZs")
    parser.add_argument("--comfy", type=Path)
    parser.add_argument("--weights", type=Path)
    parser.add_argument("--device", choices=("cuda","cpu"), default="cuda")
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--workers", type=int, default=3)
    parser.add_argument("--font", type=Path, help="CJK font for review sheets")
    parser.add_argument("--phase-plan", type=Path, default=HERE / "production-overrides.json")
    parser.add_argument("--handoff-pack", type=Path, help="Approved lossless handoffs for restore or all")
    parser.add_argument("--decisions", type=Path, help="Reviewed JSON bound to the resulting atlases")
    parser.add_argument("--new-population", action="store_true")
    args = parser.parse_args()
    root = args.out.resolve()
    refs = args.references or root / "复跑输入"
    dest = root / "候选资产"
    new_cat = dest / "catalog.json"
    rebuild = "restore" if args.handoff_pack else "build"
    use = ["screen",rebuild,"check","release"] if args.stage == "all" else [args.stage]
    if "build" in use and (not args.comfy or not args.weights):
        parser.error("The build needs --comfy and --weights")
    source = ["--source-atlas",args.source_atlas,"--source-catalog",args.source_catalog]
    if "screen" in use:
        run(HERE/"screening/scan.py", "--catalog",args.source_catalog,"--atlas",args.source_atlas,
            "--old-idle-rgba",refs/"idle.npz","--out",root/"原版初筛","--workers",args.workers)
        run(HERE/"screening/trajectory.py","--traces",root/"原版初筛","--out",root/"原版初筛/三时点")
    subprocess.run([sys.executable,"-m","unittest","discover","-s",str(HERE)],check=True)
    run(HERE/"screening/test_trajectory.py")
    if "build" in use:
        run(HERE/"build_candidates.py", *source, "--out",dest,"--idle",refs/"idle.npz",
            "--historical17",refs/"historical17.npz","--approved17",refs/"approved17.npz",
            "--comfy",args.comfy,"--weights",args.weights,"--device",args.device,
            "--phase-plan",args.phase_plan,"--resume")
    if "restore" in use:
        pack = args.handoff_pack or refs/"approved-handoffs.zip"
        run(HERE/"recover_handoffs.py","restore",*source,"--references",refs,"--pack",pack,
            "--out",dest,"--workers",args.workers)
    if "check" in use or "release" in use:
        run(HERE/"screening/candidate_gallery.py","--catalog",args.source_catalog,"--candidate",dest,
            "--old-idle-rgba",refs/"idle.npz","--out",root/"目视复核",
            *(["--font",args.font] if args.font else []))
        trends = root/"接缝趋势复筛"
        run(HERE/"screening/trajectory.py","--catalog",new_cat,"--old-idle-rgba",refs/"idle.npz",
            "--out",trends,"--workers",args.workers)
        verify = [*source, "--catalog",new_cat,"--references",refs,"--trajectory",trends/"trajectory.json",
                  "--workers",args.workers]
        if args.new_population:
            verify.append("--new-population")
        run(HERE/"verify_library.py", *verify,"--out",root/"机器复核.json")
        if args.decisions or "release" in use:
            decisions = args.decisions or root/"逐项目视判定.json"
            if not decisions.is_file() and not args.decisions and not args.new_population:
                decisions = HERE/"reviewed-v2.json"
            run(HERE/"verify_library.py", *verify, "--visual-decisions",decisions,"--evidence-root",root,
                "--out",root/"benchmark-report.json",*(["--require-resolved"] if "release" in use else []))
    if "release" in use:
        run(HERE/"compare_reports.py",root)
        run(HERE/"export_videos.py","--catalog",new_cat,"--out",root/"成片","--ffmpeg",args.ffmpeg,
            "--workers",args.workers)
        run(HERE/"verify_native_media.py","--catalog",new_cat,"--index",root/"成片/media-index.json",
            "--out",root/"成片/原生四平面复核.json","--ffmpeg",args.ffmpeg,"--workers",args.workers)
        run(REPO/"tools/package_dynamic_release.py",root)


if __name__ == "__main__":
    main()
