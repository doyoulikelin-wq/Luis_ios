"""Assess whole-clip coverage for every family. Candidate screening alone grants no coverage."""

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re

if __package__:
    from .atlas import atlas_digest
    from .review_batch import (
        VERSION as REVIEW_VERSION,
        judge,
        json_digest,
        write_atomic,
    )
else:
    from atlas import atlas_digest
    from review_batch import VERSION as REVIEW_VERSION, judge, json_digest, write_atomic

HERE = Path(__file__).resolve().parent
LABEL_MAP = {
    "double_contour": "face_contour",
    "feature_flicker": "flicker",
    "identity_drift": "identity",
    "occlusion_order": "occlusion",
    "contact_break": "hand_prop",
    "alpha_halo": "matte",
}
ALLOWED_REVIEW = {"pending_review", "cannot_assess", "reviewed_pass", "reviewed_fail"}
REQUIRED_FAMILIES = {
    "face_contour",
    "body_anatomy",
    "identity",
    "occlusion",
    "hand_prop",
    "body_physics",
    "action_order",
    "binding",
    "flicker",
    "motion_detail",
    "matte",
    "idle_seam",
}


def read_spec(name):
    raw = (HERE / name).read_bytes().replace(b"\r\n", b"\n")
    return json.loads(raw), hashlib.sha256(raw).hexdigest()


JAW_SPEC, JAW_SPEC_SHA = read_spec("jaw93-spec.json")
TEMPORAL_SPEC, TEMPORAL_SPEC_SHA = read_spec("temporal-spec.json")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def rows_by_id(rows):
    require(isinstance(rows, list) and rows, "expected a nonempty list of rows")
    result = {r["id"]: r for r in rows}
    require(len(result) == len(rows), "duplicate IDs")
    return result


def text_value(s):
    return isinstance(s, str) and bool(s.strip())


def sha_value(s):
    return isinstance(s, str) and re.fullmatch(r"[0-9a-f]{64}", s) is not None


def read_ranges(ranges, length):
    require(isinstance(ranges, list) and ranges, "missing frame intervals")
    frames = set()
    for pair in ranges:
        require(
            isinstance(pair, list) and len(pair) == 2,
            "expected [first,last] frame pair",
        )
        lo, hi = pair
        require(
            type(lo) is int and type(hi) is int and 0 <= lo <= hi < length,
            "invalid frame interval",
        )
        frames.update(range(lo, hi + 1))
    return frames


def candidate_ids(temporal, clip, digest):
    n = clip["length"]
    require(
        temporal["atlas_digest"] == digest
        and temporal["frames_decoded"] == n
        and temporal["three_frame_windows"] == max(0, n - 2),
        "stale or incomplete temporal scan",
    )
    result = {"flicker": [], "motion_detail": []}
    for hit in temporal["pulse_candidates"]:
        f = hit["frame"]
        require(type(f) is int and 0 < f < n - 1, "invalid temporal pulse frame")
        result["flicker"].append(f"pulse:{f}")
    for pair in temporal["identical_runs_inclusive"]:
        read_ranges([pair], n)
        result["motion_detail"].append(f"repeat:{pair[0]}-{pair[1]}")
    for values in result.values():
        require(len(values) == len(set(values)), "duplicate candidate IDs")
    expected = "review_required" if any(result.values()) else "no_candidate"
    require(temporal["status"] == expected, "inconsistent temporal status")
    return result


def jaw_candidate_ids(report, clip, digest):
    require(isinstance(report, dict), "missing atlas jaw report for 93")
    require(
        report["spec"] == JAW_SPEC["version"]
        and report["spec_sha256_lf"] == JAW_SPEC_SHA
        and report["source"]["kind"] == "atlas"
        and report["source"]["action"] == clip["id"]
        and report["source"]["sha256"] == digest,
        "wrong jaw spec, source kind, action or atlas digest",
    )
    n = clip["length"]
    records = report["per_frame"]
    require(
        report["frame_origin"] == 0
        and report["frames"] == report["expected_frames"] == n
        and report["coverage"] == "complete"
        and len(records) == n,
        "missing frames in jaw report",
    )
    runs = {"candidate": [], "untracked": []}
    for index, row in enumerate(records):
        status = row["status"]
        require(
            type(row["frame"]) is int
            and row["frame"] == index
            and status in {"candidate", "untracked", "no_candidate"},
            "invalid jaw frame or status",
        )
        if status in runs:
            intervals = runs[status]
            if intervals and intervals[-1][1] == index - 1:
                intervals[-1][1] = index
            else:
                intervals.append([index, index])
    ids = []
    for status, intervals in runs.items():
        require(
            report[status + "_ranges_inclusive"] == intervals,
            "jaw summary omits or misstates per-frame results",
        )
        ids.extend(f"jaw:{status}:{lo}-{hi}" for lo, hi in intervals)
    require(
        report["screening"] == ("review_required" if ids else "no_candidate"),
        "inconsistent jaw screening",
    )
    return ids


def sheet_findings(review, row, clip, catalog, digest):
    require(
        row["atlas_digest"] == digest and row["frames_decoded"] == clip["length"],
        "stale or incomplete transition review",
    )
    require(
        row["status"] in ALLOWED_REVIEW,
        "invalid transition-review input: " + str(row["status"]),
    )
    evidence = row["evidence"]
    require(
        evidence and all(sha_value(sheet["sha256"]) for sheet in evidence),
        "missing sheet evidence",
    )
    for sheet in evidence:
        read_ranges([sheet["frames_inclusive"]], clip["length"])
    scope = dict(
        version=review["version"],
        action=clip["id"],
        atlas_digest=digest,
        canvas=[catalog["width"], catalog["height"]],
        fps=catalog["fps"],
        roi_xyxy=review["roi_xyxy"],
        backgrounds=review["backgrounds"],
        evidence=evidence,
    )
    require(
        row["evidence_digest"] == json_digest(scope),
        "transition evidence fingerprint mismatch",
    )
    if row["status"] == "pending_review":
        return []
    record = row["review"]
    checked, reason = judge(row, record)
    require(checked == row["status"], "invalid transition verdict: " + reason)
    findings = []
    for finding in record["findings"]:
        # A local deformation in the default face crop has an anatomical location.
        # A different crop can still block release pending a specific family label.
        if finding["label"] == "local_deformation":
            family = finding.get("family")
            if family is None and review["roi_xyxy"] == [220, 80, 420, 240]:
                family = "face_contour"
        else:
            family = LABEL_MAP[finding["label"]]
        findings.append(
            dict(
                family=family,
                label=finding["label"],
                frames=finding["frames"],
                reason=record["note"],
                source="transition_sheet",
                evidence_digest=row["evidence_digest"],
            )
        )
    return findings


def verify_artifact(ref, base, cache):
    relative = Path(ref["file"])
    require(
        not relative.is_absolute() and ".." not in relative.parts,
        "evidence path must be relative to manifest",
    )
    path = (base / relative).resolve()
    require(
        base in path.parents and sha_value(ref["sha256"]),
        "invalid annotation evidence reference",
    )
    if path not in cache:
        with path.open("rb") as handle:
            digest = hashlib.sha256()
            size = 0
            for block in iter(lambda: handle.read(1024 * 1024), b""):
                digest.update(block)
                size += len(block)
        require(size > 0, "empty annotation evidence")
        cache[path] = digest.hexdigest()
    require(
        cache[path] == ref["sha256"], "annotation evidence bytes do not match SHA-256"
    )


def family_review(record, family, n, candidates, base, cache, sheet_hashes):
    require(
        text_value(record["reviewer"]) and text_value(record["reason"]),
        "missing reviewer or reason",
    )
    decision = record["decision"]
    require(decision in {"pass", "fail", "not_applicable"}, "invalid family decision")
    require(
        decision != "not_applicable" or family["conditional"],
        "family cannot be marked not applicable",
    )
    require(
        record["spatial_scope"] in {"full_canvas", "roi"}, "undefined spatial scope"
    )
    frames = read_ranges(record["frames_inclusive"], n)
    verify_artifact(record["evidence"], base, cache)
    if decision == "fail":
        return {
            "status": "confirmed_defect",
            "frames_inclusive": record["frames_inclusive"],
        }
    resolved = set()
    for group in record.get("candidate_dispositions", []):
        ids = group["ids"]
        require(
            isinstance(ids, list)
            and ids
            and set(ids) <= set(candidates)
            and text_value(group["reason"]),
            "invalid candidate disposition or missing reason",
        )
        require(
            not resolved.intersection(ids) and len(ids) == len(set(ids)),
            "duplicate candidate disposition",
        )
        resolved.update(ids)
    unresolved = [identifier for identifier in candidates if identifier not in resolved]
    complete = (
        len(frames) == n
        and record["spatial_scope"] == "full_canvas"
        and not unresolved
        and record["evidence"]["sha256"] not in sheet_hashes
    )
    return {
        "status": ("not_applicable" if decision == "not_applicable" else "covered")
        if complete
        else "pending_review",
        "unresolved_candidates": unresolved,
    }


def assess(
    catalog,
    catalog_hash,
    rubric,
    review,
    temporal,
    annotations=None,
    evidence_base=None,
    jaw93=None,
):
    families = rows_by_id(rubric["families"])
    require(
        set(families) == REQUIRED_FAMILIES
        and all(type(f["conditional"]) is bool for f in families.values()),
        "incomplete or invalid 12-family rubric",
    )
    clips = rows_by_id(catalog["actions"])
    review_rows, temporal_rows = (
        rows_by_id(review["items"]),
        rows_by_id(temporal["items"]),
    )
    require(
        review["version"] == REVIEW_VERSION
        and review["fps"] == temporal["fps"] == catalog["fps"],
        "review version or playback rate mismatch",
    )
    require(
        set(review["backgrounds"]) == {"black", "white"},
        "missing black or white backing",
    )
    require(
        temporal["version"] == TEMPORAL_SPEC["version"]
        and temporal["spec_sha256"] == TEMPORAL_SPEC_SHA
        and temporal["catalog_sha256_lf"] == catalog_hash,
        "temporal version, spec digest or catalog mismatch",
    )
    require(
        not (review_rows.keys() | temporal_rows.keys()) - clips.keys(),
        "unknown clip in reports",
    )
    records = {}
    if annotations is not None:
        require(
            annotations["version"] == 1
            and annotations["rubric_version"] == rubric["version"]
            and annotations["catalog_sha256_lf"] == catalog_hash
            and annotations["temporal_spec_sha256"] == temporal["spec_sha256"],
            "stale annotation manifest",
        )
        records = annotations["items"]
        require(
            isinstance(records, dict) and records.keys() <= clips.keys(),
            "unknown annotation ID",
        )
    base = Path(evidence_base or ".").resolve()
    results, cache = [], {}
    for ident, clip in clips.items():
        digest = atlas_digest(clip)
        dimensions = {k: {"status": "pending_review"} for k in families}
        errors, findings, sheet_hashes = [], [], set()
        candidates = {}
        try:
            row = review_rows[ident]
            findings = sheet_findings(review, row, clip, catalog, digest)
            sheet_hashes = {s["sha256"] for s in row["evidence"]}
        except (OSError, KeyError, IndexError, TypeError, ValueError) as error:
            errors.append(f"transition: {error}")
        try:
            candidates = candidate_ids(temporal_rows[ident], clip, digest)
            for family, values in candidates.items():
                dimensions[family]["candidate_ids"] = values
        except (KeyError, IndexError, TypeError, ValueError) as error:
            errors.append(f"temporal: {error}")
        if ident == JAW_SPEC["asset"]:
            try:
                candidates["face_contour"] = jaw_candidate_ids(jaw93, clip, digest)
                dimensions["face_contour"]["candidate_ids"] = candidates["face_contour"]
                dimensions["face_contour"]["jaw_spec"] = jaw93["spec"]
                dimensions["face_contour"]["jaw_spec_sha256_lf"] = JAW_SPEC_SHA
            except (KeyError, TypeError, ValueError) as error:
                errors.append(f"jaw93: {error}")
        if ident in records:
            try:
                record = records[ident]
                require(
                    record["atlas_digest"] == digest,
                    "annotation bound to a different atlas",
                )
                family_records = record["families"]
                require(
                    isinstance(family_records, dict)
                    and family_records.keys() <= families.keys(),
                    "unknown family",
                )
            except (KeyError, TypeError, ValueError) as error:
                errors.append(f"annotations: {error}")
                family_records = {}
            for family, annotation in family_records.items():
                try:
                    if ident == JAW_SPEC["asset"] and family == "face_contour":
                        require(
                            annotations.get("jaw93_spec_sha256_lf") == JAW_SPEC_SHA,
                            "stale jaw annotation spec",
                        )
                    decision = family_review(
                        annotation,
                        families[family],
                        clip["length"],
                        candidates.get(family, []),
                        base,
                        cache,
                        sheet_hashes,
                    )
                    dimensions[family].update(
                        decision,
                        reviewer=annotation["reviewer"],
                        reason=annotation["reason"],
                        evidence=annotation["evidence"],
                    )
                    if decision["status"] == "confirmed_defect":
                        findings.append(
                            dict(
                                family=family,
                                source="annotation",
                                reason=annotation["reason"],
                                frames_inclusive=annotation["frames_inclusive"],
                                evidence=annotation["evidence"],
                            )
                        )
                except (OSError, KeyError, TypeError, ValueError) as error:
                    errors.append(f"{family}: {error}")
        for finding in findings:
            if finding["family"] in dimensions:
                dimensions[finding["family"]]["status"] = "confirmed_defect"
        statuses = {d["status"] for d in dimensions.values()}
        status = "pending_review"
        if findings:
            status = "confirmed_defect"
        elif errors:
            status = "input_error"
        elif statuses <= {"covered", "not_applicable"}:
            status = "covered"
        results.append(
            dict(
                id=ident,
                name=clip["name"],
                atlas_digest=digest,
                status=status,
                families=dimensions,
                confirmed_findings=findings,
                input_errors=errors,
            )
        )
    return {
        "version": "character-release-1",
        "rubric_version": rubric["version"],
        "catalog_sha256_lf": catalog_hash,
        "temporal_spec_sha256": temporal["spec_sha256"],
        "statuses": dict(Counter(r["status"] for r in results)),
        "actions_with_input_errors": sum(bool(r["input_errors"]) for r in results),
        "can_release": all(r["status"] == "covered" for r in results),
        "items": results,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--review", type=Path, required=True)
    parser.add_argument("--temporal", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument(
        "--catalog", type=Path, default=HERE.parents[1] / "assets/catalog.json"
    )
    parser.add_argument("--rubric", type=Path, default=HERE / "failure-modes.json")
    parser.add_argument("--annotations", type=Path)
    parser.add_argument(
        "--jaw93",
        type=Path,
        help="jaw93.py atlas report; required when assessing action 93",
    )
    args = parser.parse_args()
    try:

        def read(path):
            return json.loads(path.read_bytes())

        raw = args.catalog.read_bytes().replace(b"\r\n", b"\n")
        # An absent or unreadable 93-only report must not invalidate unrelated actions.
        jaw = None
        if args.jaw93:
            try:
                jaw = read(args.jaw93)
            except (OSError, ValueError):
                pass
        report = assess(
            json.loads(raw),
            hashlib.sha256(raw).hexdigest(),
            read(args.rubric),
            read(args.review),
            read(args.temporal),
            read(args.annotations) if args.annotations else None,
            args.annotations.parent if args.annotations else None,
            jaw,
        )
    except (OSError, KeyError, TypeError, IndexError, ValueError) as error:
        report = {
            "version": "character-release-1",
            "can_release": False,
            "status": "input_error",
            "input_error": str(error),
        }
    write_atomic(
        args.out,
        (json.dumps(report, ensure_ascii=False, indent=2) + "\n").encode("utf8"),
    )
    print(
        json.dumps(
            report.get("statuses", {"input_error": report.get("input_error")}),
            ensure_ascii=False,
        )
    )
    if "input_error" in report or report["actions_with_input_errors"]:
        return 2
    return 0 if report["can_release"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
