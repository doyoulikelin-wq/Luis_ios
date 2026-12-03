"""Build and recheck the production edition from the five measured native repairs."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
DYNAMIC = HERE.parent / "dynamic_proportion"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("base", "pilots", "out", "motion16"):
        parser.add_argument("--" + key, required=True, type=Path)
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--tree-driver", type=Path, help="Decoded source.raw if the action-111 driver was rebuilt elsewhere")
    parser.add_argument("--workers", default=3, type=int, choices=range(1,9),
                        help="Workers per independent screen")
    parser.add_argument("--prepared", action="store_true", help="Reuse the previously built atlas and its repair receipts")
    args = parser.parse_args()
    out = args.out.resolve()
    logs = out / "运行日志"
    logs.mkdir(parents=True, exist_ok=True)
    cat = out / "候选资产/catalog.json"
    media = out / "成片"
    full = out / "全库复核"
    trend = out / "接缝趋势复核"
    workers = str(args.workers)
    child_env = {**os.environ, "OPENBLAS_NUM_THREADS":"1", "OMP_NUM_THREADS":"1",
                 "MKL_NUM_THREADS":"1", "NUMEXPR_NUM_THREADS":"1", "OPENCV_FOR_THREADS_NUM":"1"}

    def run(name, script, *options):
        print(name, flush=True)
        with (logs / (name + ".log")).open("w", encoding="utf8") as log:
            p = subprocess.run([sys.executable, "-X", "utf8", str(script), *map(str, options)],
                               stdout=log, stderr=subprocess.STDOUT, env=child_env)
        if p.returncode:
            raise RuntimeError(f"{name}: {(logs / (name + '.log')).read_text(encoding='utf8')[-2500:]}")

    base_args = ["--base", args.base, "--out", out]
    if not args.prepared:
        run("重建修复图集", HERE / "build_revision.py", "apply", *base_args, "--pilots", args.pilots)
        run("合并完整发行", HERE / "build_revision.py", "finalize", *base_args)
    cat_args = ["--catalog", cat, "--workers", workers]
    run("重新导出成片", DYNAMIC / "export_videos.py", *cat_args, "--out", media, "--ffmpeg", args.ffmpeg)
    with ThreadPoolExecutor(max_workers=2) as pool:
        trajectory = pool.submit(run, "动态比例轨迹", DYNAMIC / "screening/trajectory.py", *cat_args,
                                 "--out", trend, "--old-idle-rgba", args.base / "复跑输入/idle.npz")
        source_tests = [pool.submit(run, name, HERE / file, *cat_args, "--out", full / folder, *extra)
                        for name, file, folder, extra in [
                            ("全库原画边缘", "edge_scan.py", "边缘", []),
                            ("全库直角", "edge_rect.py", "边缘", []),
                            ("全库道具", "prop_scan.py", "道具", ["--motion16", args.motion16])]]
        decoder = pool.submit(run, "成片边缘", HERE / "codec_edges.py", *cat_args, "--out", full / "编码",
                              "--media-index", media / "media-index.json")
        native = pool.submit(run, "原生四通道复核", DYNAMIC / "verify_native_media.py", *cat_args,
                             "--out", out / "成片原生核验.json", "--index", media / "media-index.json",
                             "--ffmpeg", args.ffmpeg)
        trajectory.result()
        motion = pool.submit(run, "待机接缝与像素权限", HERE / "verify_revision.py", *base_args,
                             "--trajectory", trend / "trajectory.json", "--workers", workers)
        for job in [*source_tests, decoder, native, motion]:
            job.result()
    run("定位图", HERE / "edge_examples.py", "--catalog", cat, "--out", full / "边缘")
    run("复核索引", HERE / "library.py", "summarize", "--catalog", cat, "--out", full)
    driver = ["--tree-driver", args.tree_driver] if args.tree_driver else []
    run("验收", HERE / "revision_acceptance.py", *base_args, "--pilots", args.pilots, *driver)
    run("发行", HERE.parents[1] / "tools/package_dynamic_release.py", out)


if __name__ == "__main__":
    main()
