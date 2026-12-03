"""Separate the common handoff frame from the first and last interior action windows."""

import csv
import json
from collections import Counter

import numpy as np

from score import CONTRACT, KEYS, direction


LIVE_PHASES = (CONTRACT["comparison_entry"], CONTRACT["comparison_last"])
HUMAN = {**dict.fromkeys(CONTRACT["known_size_change"], "size_change"),
         **dict.fromkeys(CONTRACT["accepted_controls"], "accepted")}


def vector(row):
    return np.array([row[k] for k in KEYS], dtype=float)


def rounded(values):
    return [round(float(value), 3) for value in values]


def percent(values, reference):
    return rounded((values / reference - 1) * 100)


def median_face(rows, indices):
    return np.median([vector(rows[i]) for i in indices], axis=0)


def visibility(rows):
    """Offer blink-only auxiliary evidence when two close strict observations bracket it."""
    strict = {i for i, row in enumerate(rows) if row and row["good"]}
    extra = set()
    for i, row in enumerate(rows):
        if i in strict or not row or abs(row["head_off"]) > .07 or abs(row["chin_off"]) > .08:
            continue
        left = next((j for j in range(i - 1, max(-1, i - 6), -1) if j in strict), None)
        right = next((j for j in range(i + 1, min(len(rows), i + 6)) if j in strict), None)
        if left is None or right is None or right - left > 6:
            continue
        if all(abs(rows[j]["w"] - row["w"]) <= 4 and abs(rows[j]["h"] - row["h"]) <= 4
               and abs(rows[j]["cheek"] - row["cheek"]) <= 6
               and np.linalg.norm(np.subtract(rows[j]["crown"], row["crown"])) <= 7 for j in (left, right)):
            extra.add(i)
    return strict, extra


def longest_seen_run(indices, measured):
    longest = streak = 0
    for i in indices:
        streak = streak + 1 if i in measured else 0
        longest = max(longest, streak)
    return longest


def sustained(indices, measured, strict, rows, reference):
    runs = []
    active = []
    ref = dict(zip(KEYS, reference))

    def save():
        if len(active) < CONTRACT["minimum_measured_run"]:
            return
        frames = [item[0] for item in active]
        cues = {"scale": "size", "aspect": "width_over_height"}
        runs.append({"first": frames[0], "last": frames[-1], "sign": active[0][1][0],
                     "cue": sorted({cues[hit[1]] for _, hit in active}),
                     "strict": sum(i in strict for i in frames),
                     "median_percent": percent(median_face(rows, frames), reference)})

    for i in indices:
        hit = direction(rows[i], ref) if i in measured else None
        if active and (not hit or active[-1][1][0] != hit[0]):
            save()
            active = []
        if hit:
            active.append((i, hit))
    save()
    return runs


def compare(indices, rows, strict, extra, live, endpoint):
    observed = [i for i in indices if i in strict]
    assisted = [i for i in indices if i in extra]
    together = strict | extra
    center = median_face(rows, observed) if observed else None
    minimum = CONTRACT["minimum_measured_run"]
    return {
        "window": [indices[0], indices[-1]], "strict": len(observed), "assisted": len(assisted),
        "trusted": len(observed) >= minimum and longest_seen_run(indices, together) >= minimum,
        "strict_frames": observed, "bridged_blink_frames": assisted,
        "near_frontal_median_px": rounded(center) if center is not None else None,
        "core_minus_live_pct": percent(center, live) if center is not None else None,
        "core_minus_fixed_pct": percent(center, endpoint) if center is not None and endpoint is not None else None,
        "live_runs": sustained(indices, strict, strict, rows, live),
        "live_runs_with_blink_support": sustained(indices, together, strict, rows, live),
        "fixed_runs": sustained(indices, strict, strict, rows, endpoint) if endpoint is not None else [],
        "endpoint_measurable": endpoint is not None,
    }


def classify(windows, key):
    signed = [{r["sign"] for r in window[key]} for window in windows]
    common = signed[0] & signed[1]
    if len(common) == 2:
        return "both_directions"
    if common:
        return "both_wider" if 1 in common else "both_narrower"
    if all(signed):
        return "opposite_sides"
    if any(signed):
        return "one_side"
    if not all(w["trusted"] for w in windows) or (key == "fixed_runs" and
            not all(w["endpoint_measurable"] for w in windows)):
        return "limited_visibility"
    return "no_sustained_signal"


def closest_phase(candidates, window, live):
    if not window["trusted"]:
        return None
    target = np.array(window["near_frontal_median_px"])

    def discrepancy(pose):
        return float(np.mean(np.abs(np.log(target / pose))))

    phase, shape = min(candidates, key=lambda item: discrepancy(item[1]))
    return {"phase": phase, "mean_absolute_log_ratio": round(discrepancy(shape), 4),
            "default_mean_absolute_log_ratio": round(discrepancy(live), 4)}


def csv_case(ident, case):
    row = {"id": ident, "name": case["name"], "human": case["human"],
           "live_signal": case["live_signal"], "live_with_blink_support": case["live_signal_blink_supported"],
           "fixed_anchor_signal": case["fixed_signal"]}
    for side, edge in enumerate(("entry", "exit")):
        win = case[edge]
        row[edge + "_strict"] = win["strict"]
        row[edge + "_blink"] = win["assisted"]
        row[edge + "_sufficient"] = win["trusted"]
        row[edge + "_closest_old_idle_phase"] = (win["closest_observed_idle_phase_by_face"] or {}).get("phase")
        for j, key in enumerate(KEYS):
            guard = case["fixed_vs_live_guard_pct"][side]
            row[f"{edge}_guard_vs_live_pct_{key}"] = guard[j] if guard else None
            for field, label in (("near_frontal_median_px", "px"), ("core_minus_live_pct", "vs_live_pct"),
                                 ("core_minus_fixed_pct", "vs_fixed_pct")):
                row[f"{edge}_{label}_{key}"] = win[field][j] if win[field] is not None else None
    return row


def write_summary(catalog, reference, output, digest):
    idle_faces = [row["face"] for row in reference]
    live = [vector(idle_faces[phase]) for phase in LIVE_PHASES]
    first_phase, last_phase = CONTRACT["active_phase_inclusive"]
    candidates = [(i, vector(face)) for i, face in enumerate(idle_faces)
                  if first_phase <= i <= last_phase and face and face["good"]]
    registered_idle = json.loads((output / "raw" / (catalog["idleId"] + ".json")).read_bytes())["frames"]
    results = {}
    table = []
    for clip in catalog["actions"]:
        ident = clip["id"]
        if ident == catalog["idleId"]:
            continue
        data = json.loads((output / "raw" / (ident + ".json")).read_bytes())
        frames = data["frames"]
        count = len(frames)
        inner, outer = CONTRACT["interior_observation_start"], CONTRACT["transition_scan_frames"]
        if count < 2 * outer:
            raise ValueError(f"Action {ident} is too short for the nonoverlapping 16..35-frame interior windows")
        faces = [r["face"] for r in frames]
        strict, extra = visibility(faces)
        ends = [vector(faces[i]) if i in strict else None for i in (0, count - 1)]
        windows = []
        for side, indices in enumerate((range(inner, outer), range(count - outer, count - inner))):
            window = compare(indices, faces, strict, extra, live[side], ends[side])
            window["closest_observed_idle_phase_by_face"] = closest_phase(candidates, window, live[side])
            windows.append(window)
        mismatches = []
        for i in [*range(8), *range(count - 8, count)]:
            phase = data["entry"] + i if i < 8 else data["resume"] + i - count
            target = registered_idle[phase % len(registered_idle)]
            if frames[i]["rgba_sha256"] != target["rgba_sha256"]:
                mismatches.append(i)
        case = {
            "name": data["name"], "frames": count, "atlas_sha256": data["atlas_sha256"],
            "human": HUMAN.get(ident), "entry_phase": data["entry"], "resume_phase": data["resume"],
            "old_guard_mismatch_frames": mismatches,
            "fixed_vs_live_guard_pct": [percent(end, ref) if end is not None else None for end, ref in zip(ends, live)],
            "entry": windows[0], "exit": windows[1],
            "live_signal": classify(windows, "live_runs"),
            "live_signal_blink_supported": classify(windows, "live_runs_with_blink_support"),
            "fixed_signal": classify(windows, "fixed_runs"),
            "whole_clip_strict": len(strict), "whole_clip_assisted": len(extra),
        }
        results[ident] = case
        table.append(csv_case(ident, case))
    summary = {
        "body_comparison_strict": dict(Counter(r["live_signal"] for r in results.values())),
        "body_comparison_with_blink_support": dict(Counter(r["live_signal_blink_supported"] for r in results.values())),
        "after_same_fixed_guard": dict(Counter(r["fixed_signal"] for r in results.values())),
        "guards_all_matching_release": sum(not r["old_guard_mismatch_frames"] for r in results.values()),
        "frozen_guard_smaller_than_active_entry_head_width_gt10pct": sum(
            bool(r["fixed_vs_live_guard_pct"][0]) and r["fixed_vs_live_guard_pct"][0][0] < -10 for r in results.values()),
        "trusted_sides": sum(r[k]["trusted"] for r in results.values() for k in ("entry", "exit")),
        "measured_native_action_frames": sum(r["frames"] for r in results.values()),
    }
    payload = {"summary": summary, "reference_rgba_sha256": digest, "measurements": list(KEYS),
               "phase60_entry_px": rounded(live[0]), "phase59_exit_px": rounded(live[1]), "actions": results}
    (output / "screen.json").write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf8")
    if table:
        with (output / "screen.csv").open("w", encoding="utf-8-sig", newline="") as stream:
            writer = csv.DictWriter(stream, fieldnames=table[0])
            writer.writeheader()
            writer.writerows(table)
    return summary
