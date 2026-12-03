"""Compare projected proportions against the actual moving idle pose at each handoff."""

import json
from pathlib import Path
from statistics import median


HERE = Path(__file__).resolve().parent
CONTRACT = json.loads((HERE / "contract-v2.json").read_bytes())
KEYS = ("w", "h", "cheek")


def direction(row, reference):
    ratio = {k: row[k] / reference[k] for k in KEYS}
    sign = 1 if ratio["w"] >= 1 else -1
    width, height, cheek = (ratio[k] ** sign for k in KEYS)
    limits = CONTRACT["threshold_factors"]
    if width < limits["head_width"] or cheek < limits["cheek_width"]:
        return None
    if height >= limits["head_height_or_aspect"]:
        return sign, "scale"
    if width / height >= limits["head_height_or_aspect"]:
        return sign, "aspect"
    return None


def compare_window(rows, reference):
    """Rows are (frame number, landmark record) in *increasing distance* from the join."""
    strict = [(i, r) for i, r in rows if r and r["good"]]
    inner = [(i, r) for i, r in rows[CONTRACT["interior_observation_start"]:] if r and r["good"]]
    valid_ref = reference and reference["good"]
    result = {"measured": len(strict), "interior_measured": len(inner),
              "reference_px": {k: reference[k] for k in KEYS} if valid_ref else None,
              "sustained": [], "coverage": False, "interior_median_pct": None}
    if not valid_ref:
        return result
    if inner:
        result["interior_median_pct"] = {
            k: round(100 * (median(r[k] for _, r in inner) / reference[k] - 1), 2) for k in KEYS
        }
    minimum = CONTRACT["minimum_measured_run"]
    current = None
    consecutive = 0
    inside = CONTRACT["interior_observation_start"]
    for distance, (index, row) in enumerate(rows):
        good = row and row["good"]
        consecutive = consecutive + 1 if good and distance >= inside else 0
        if consecutive >= minimum:
            result["coverage"] = True
        hit = direction(row, reference) if good else None
        if not hit:
            current = None
            continue
        sign, cue = hit
        if current is None or sign != current["sign"]:
            current = {"first": index, "last": index, "sign": sign, "frames": 0, "cues": []}
        current["first"] = min(index, current["first"])
        current["last"] = max(index, current["last"])
        current["frames"] += 1
        if cue not in current["cues"]:
            current["cues"].append(cue)
        if current["frames"] == minimum:
            result["sustained"].append(current)
    return result


def score(faces, frames, entry_ref, exit_ref):
    count = min(CONTRACT["transition_scan_frames"], frames // 2)
    start = compare_window([(i, faces.get(i)) for i in range(count)], entry_ref)
    end = compare_window([(i, faces.get(i)) for i in range(frames - 1, frames - count - 1, -1)], exit_ref)
    sides = [{r["sign"] for r in part["sustained"]} for part in (start, end)]
    if sides[0] & sides[1]:
        signal = "both_joins"
    elif any(sides):
        signal = "local_signal"
    elif not (start["coverage"] and end["coverage"]):
        signal = "insufficient"
    else:
        signal = "no_sustained_signal"
    return {"entry": start, "return": end, "signal": signal}
