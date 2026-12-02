"""Screen the two idle handoffs for sustained changes in projected character proportions."""

from statistics import median


GUARD = 8
WINDOW_END = 32
MIN_RUN = 4
INNER_BAND = range(15, 25)
MEASURES = ("w", "h", "cheek")


def baseline(idle, indices):
    rows = [idle[i] for i in indices if idle.get(i) and idle[i]["good"]]
    if len(rows) < MIN_RUN:
        return None
    return {key: median(row[key] for row in rows) for key in MEASURES}


def evidence(ratios, direction):
    width, height, cheek = (ratios[key] ** direction for key in MEASURES)
    if width < 1.10 or cheek < 1.08:
        return None
    if height >= 1.08:
        return "larger_or_smaller_head"
    if width / height >= 1.08:
        return "disproportionate_width"
    return None


def inspect_window(rows, indices, inner_indices, reference):
    result = {"idle_px": reference, "usable_frames": 0, "inner_usable_frames": 0,
              "longest_usable_run": 0, "runs": []}
    if not reference:
        return result
    active = None
    usable_run = 0
    for i in indices:
        row = rows.get(i)
        usable = row and row["good"]
        usable_run = usable_run + 1 if usable else 0
        result["longest_usable_run"] = max(result["longest_usable_run"], usable_run)
        if not usable:
            active = None
            continue
        result["usable_frames"] += 1
        if i in inner_indices:
            result["inner_usable_frames"] += 1
        ratios = {key: row[key] / reference[key] for key in MEASURES}
        direction = 1 if ratios["w"] >= 1 else -1
        cue = evidence(ratios, direction)
        if not cue:
            active = None
            continue
        if active is None or active["direction"] != direction:
            active = {"start": i, "end": i, "direction": direction, "cues": []}
        active["end"] = i
        if cue not in active["cues"]:
            active["cues"].append(cue)
        if i - active["start"] + 1 == MIN_RUN:
            result["runs"].append(active)
    return result


def assess(rows, length, idle, entry, resume):
    """Keys are zero-based native frames. Never bridge a blink or a missing observation."""
    if length <= GUARD * 2 or not idle:
        raise ValueError("At least one interior frame and a complete idle timeline are required")
    split = min(WINDOW_END, length // 2)
    n = len(idle)
    front = inspect_window(rows, range(GUARD, split), INNER_BAND,
                           baseline(idle, [(entry + i) % n for i in range(GUARD)]))
    back = inspect_window(rows, range(length - split, length - GUARD),
                          {length - i - 1 for i in INNER_BAND},
                          baseline(idle, [(resume + i) % n for i in range(-GUARD, 0)]))
    sides = [{run["direction"] for run in window["runs"]} for window in (front, back)]
    if sides[0] & sides[1]:
        signal = "both_joins"
    elif any(sides):
        signal = "local_signal"
    elif any(s["longest_usable_run"] < MIN_RUN or s["inner_usable_frames"] < 3 for s in (front, back)):
        signal = "insufficient_observations"
    else:
        signal = "no_sustained_signal"
    return {"signal": signal, "entry": front, "return": back}
