"""Make one human-readable row per action for the original screen, repaired joins and visual findings."""

import argparse
import csv
import json
from pathlib import Path


def read(path):
    return json.loads(path.read_bytes())


def metrics(values):
    if not values:
        return ""
    if isinstance(values, dict):
        values = [values[k] for k in ("w","h","cheek")]
    return " / ".join(f"{v:+.1f}%" for v in values)


SIGNALS = {"no_sustained_signal":"可测段无持续信号", "limited_visibility":"可比较姿态不足",
           "insufficient":"可比较姿态不足", "both_narrower":"两端持续偏窄", "both_wider":"两端持续偏大",
           "both_directions":"两端多方向", "opposite_sides":"两端方向不一", "one_side":"单侧信号",
           "both_joins":"两端信号","local_signal":"局部信号","verified":"自动可测段通过",
           "visual_checked":"已逐项目视复核","review":"需复看","failed":"未通过"}

TRAJECTORIES = {"sustained_increase":"持续变宽","sustained_decrease":"持续变窄",
                "dip_rebound":"先收窄再回宽","peak_reversal":"先变宽再收窄"}


def trajectory_labels(observed):
    values = []
    for side, label in [("entry","进场"),("exit","退场逆向")]:
        for hit in observed[side]["alerts"]:
            frames = "→".join(str(sample["display_frame"]) for sample in hit["epochs"])
            values.append(f"{label} {TRAJECTORIES[hit['kind']]} F{frames}")
    return " / ".join(values) if values else "无提示"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    root = args.root.resolve()
    before = read(root/"原版初筛/screen.json")["actions"]
    after = read(root/"benchmark-report.json")["items"]
    old_trends = {row["id"]:row for row in read(root/"原版初筛/三时点/trajectory.json")["rows"]}
    new_trends = {row["id"]:row for row in read(root/"接缝趋势复筛/trajectory.json")["rows"]}
    output = []
    for r in after:
        ident = r["id"]
        old = before[ident]
        new = r["measurements"]
        if (old_trends[ident]["candidate_sha256"] != r["source_sha256"] or
                new_trends[ident]["candidate_sha256"] != r["candidate_sha256"]):
            raise ValueError(f"{ident} 的趋势数据与对照版本不一致")
        output.append({
            "动作号":ident, "名称":r["name"],
            "原片自身固定接点信号":SIGNALS.get(old["fixed_signal"],old["fixed_signal"]),
            "统一接旧待机F60后动作内段信号":SIGNALS.get(old["live_signal"],old["live_signal"]),
            "统一接入时旧首帧头宽差":f'{old["fixed_vs_live_guard_pct"][0][0]:+.1f}%',
            "原片进场内段相对F60（头宽/冠颏高/颊宽）":metrics(old["entry"]["core_minus_live_pct"]),
            "原片退场内段相对F59（头宽/冠颏高/颊宽）":metrics(old["exit"]["core_minus_live_pct"]),
            "新接入待机帧":r["entry"],"新恢复待机帧":r["resume"],
            "新版进场内段相对实际相位（头宽/冠颏高/颊宽）":metrics(new["entry"]["interior_median_pct"]),
            "新版退场内段相对实际相位（头宽/冠颏高/颊宽）":metrics(new["return"]["interior_median_pct"]),
            "新版机器筛查":SIGNALS.get(new["signal"],new["signal"]),
            "原片三时点触发区间":trajectory_labels(old_trends[ident]),
            "成片三时点触发区间":trajectory_labels(new_trends[ident]),
            "成片三时点复看结论":r.get("visual",{}).get("trajectory_finding",""),
            "原生待机守卫差异帧":r["guard_mismatch"],"动作保护段帧数":r["protected_frames"],
            "保护段差异帧":r["core_mismatch"],"复核状态":SIGNALS.get(r["status"],r["status"]),
            "逐项观察":r["notes"],"证据":r.get("visual",{}).get("evidence",""),"新图集SHA256":r["candidate_sha256"],
        })
    if len(output) != len(before):
        raise ValueError("Before/after populations do not match")
    with (root/"114动作-修复前后对照.csv").open("w",newline="",encoding="utf-8-sig") as f:
        w=csv.DictWriter(f,fieldnames=list(output[0]))
        w.writeheader()
        w.writerows(output)


if __name__ == "__main__":
    main()
