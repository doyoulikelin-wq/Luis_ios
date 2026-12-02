"""Build frame-indexed dual-background review sheets for the moving-idle transitions."""

import argparse
import hashlib
import html
import io
import json
import math
import os
from pathlib import Path
import re
import tempfile
from collections import Counter
from datetime import datetime

from PIL import Image, ImageDraw

if __package__:
    from .atlas import atlas_digest, iter_frames, resolve_root
else:
    from atlas import atlas_digest, iter_frames, resolve_root


VERSION = "character-transition-review-v1"
SHARED, INSIDE = 8, 24
BACKGROUND = {"black": (0, 0, 0), "white": (255, 255, 255)}
LABELS = {
    "double_contour",
    "local_deformation",
    "feature_flicker",
    "identity_drift",
    "occlusion_order",
    "contact_break",
    "alpha_halo",
}
DEFAULT_ROI = (220, 80, 420, 240)


def fingerprint(data):
    return hashlib.sha256(data).hexdigest()


def json_digest(obj):
    return fingerprint(
        json.dumps(
            obj, ensure_ascii=False, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")
    )


def write_atomic(target, data):
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=target.parent, delete=False) as output:
        temporary = Path(output.name)
        try:
            output.write(data)
        except BaseException:
            output.close()
            temporary.unlink(missing_ok=True)
            raise
    try:
        os.replace(temporary, target)
    finally:
        temporary.unlink(missing_ok=True)


def windows_for(length, extras):
    if length < 2 * SHARED + 1:
        raise ValueError("片长不足以包含共享帧与动作自有帧")
    # Zero-based, inclusive. Existing encoded-pixel gates cover the two
    # outermost 8-frame windows. Here we inspect the action side of each join.
    windows = {
        "entry": (SHARED, min(SHARED + INSIDE - 1, length - SHARED - 1)),
        "return": (max(SHARED, length - SHARED - INSIDE), length - SHARED - 1),
    }
    for start, end in extras:
        if not 0 <= start <= end < length:
            raise ValueError(f"额外窗口超出片长：{start}-{end}")
        windows[f"event-{start}-{end}"] = (start, end)
    return windows


def make_sheet(ident, label, indices, crops, fps, roi):
    """Keep 1 source pixel per pixel. Use the same absolute box on both backgrounds."""
    width, height = roi[2] - roi[0], roi[3] - roi[1]
    columns = min(6, len(indices))
    gap, footer, header = 2, 21, 28
    tile_height = 2 * height + gap + footer
    sheet = Image.new(
        "RGB",
        (
            max(500, columns * (width + gap) + gap),
            header + math.ceil(len(indices) / columns) * tile_height,
        ),
        "#edf1ef",
    )
    draw = ImageDraw.Draw(sheet)
    draw.text(
        (4, 5),
        f"{ident}  {label} | ROI {roi} | 1:1 | top: BLACK  bottom: WHITE",
        fill="#182c25",
    )
    for j, frame in enumerate(indices):
        x = gap + (j % columns) * (width + gap)
        y = header + (j // columns) * tile_height
        rgba = crops[frame]
        mask = rgba.getchannel("A")
        for offset, rgb in enumerate(BACKGROUND.values()):
            bg = Image.new("RGB", rgba.size, rgb)
            bg.paste(rgba, (0, 0), mask)
            sheet.paste(bg, (x, y + offset * (height + gap)))
        draw.text(
            (x, y + 2 * height + gap), f"F{frame}  {frame / fps:.3f}s", fill="#172c24"
        )
    buffer = io.BytesIO()
    sheet.save(buffer, "PNG", compress_level=3)
    return buffer.getvalue()


def make_evidence(clip, catalog, source, out, roi, extras):
    ident, length = clip["id"], clip["length"]
    fps = catalog["fps"]
    if fps <= 0:
        raise ValueError("帧率必须为正数")
    windows = windows_for(length, extras)
    wanted = {
        frame for start, end in windows.values() for frame in range(start, end + 1)
    }
    crops = {}
    count = 0
    for index, canvas in iter_frames(clip, source, catalog):
        if (
            index != count
            or canvas.size != (catalog["width"], catalog["height"])
            or canvas.mode != "RGBA"
        ):
            raise ValueError(f"帧号、画布或通道异常：F{index}")
        if index in wanted:
            crops[index] = canvas.crop(roi)
        count += 1
    if count != length or crops.keys() != wanted:
        raise ValueError(f"解码不完整：{count}/{length}")

    digest = atlas_digest(clip)
    sheets = []
    for label, (start, end) in windows.items():
        indices = list(range(start, end + 1))
        data = make_sheet(ident, label, indices, crops, fps, roi)
        sha = fingerprint(data)
        relative = f"evidence/{ident}/{label}-{sha[:16]}.png"
        write_atomic(out / relative, data)
        sheets.append(
            {
                "window": label,
                "frames_inclusive": [start, end],
                "timestamps_seconds": [round(start / fps, 6), round(end / fps, 6)],
                "path": relative,
                "sha256": sha,
            }
        )
    scope = {
        "version": VERSION,
        "action": ident,
        "atlas_digest": digest,
        "canvas": [catalog["width"], catalog["height"]],
        "fps": fps,
        "roi_xyxy": list(roi),
        "backgrounds": list(BACKGROUND),
        "evidence": sheets,
    }
    return {
        "atlas_digest": digest,
        "frames_decoded": count,
        "distinct_frames_in_sheets": len(crops),
        "evidence": sheets,
        "evidence_digest": json_digest(scope),
    }


def judge(item, record):
    if record is None:
        return "pending_review", "缺少当前证据的逐窗复核"
    if not isinstance(record, dict):
        return "invalid_review", "复核记录须为对象"
    if (record.get("atlas_digest"), record.get("evidence_digest")) != (
        item["atlas_digest"],
        item["evidence_digest"],
    ):
        return "stale_review", "图集或观察证据已变化"
    if record.get("decision") == "pending":
        return "pending_review", "尚未记录实际观察结论"
    try:
        if not str(record["reviewer"]).strip() or not isinstance(
            record["reviewer"], str
        ):
            raise ValueError("缺少复核人代号")
        if not isinstance(record["note"], str) or not record["note"].strip():
            raise ValueError("缺少观察记录")
        date = datetime.fromisoformat(record["reviewed_at"].replace("Z", "+00:00"))
        if date.utcoffset() is None:
            raise ValueError("复核时间需含时区")
        decision = record["decision"]
        if decision not in {"pass", "fail", "cannot_assess"}:
            raise ValueError("未知复核判定")
        expected = {s["window"] for s in item["evidence"]}
        checked_windows, checked_backgrounds = (
            set(record["reviewed_windows"]),
            set(record["backgrounds"]),
        )
        if not (
            checked_windows
            and checked_windows <= expected
            and checked_backgrounds
            and checked_backgrounds <= set(BACKGROUND)
        ):
            raise ValueError("需记录真实审阅的窗口与底色")
        if decision == "pass" and (
            checked_windows != expected or checked_backgrounds != set(BACKGROUND)
        ):
            raise ValueError("通过需要涵盖本次每个窗口以及黑白两底")
        findings = record["findings"]
        if not isinstance(findings, list) or (decision == "fail") != bool(findings):
            raise ValueError("fail 需给出具体发现；其他判定的 findings 应为空")
        seen = {
            frame
            for sheet in item["evidence"]
            if sheet["window"] in checked_windows
            for frame in range(
                sheet["frames_inclusive"][0], sheet["frames_inclusive"][1] + 1
            )
        }
        for finding in findings:
            if finding["label"] not in LABELS:
                raise ValueError("缺陷标签未登记")
            frames = finding["frames"]
            if (
                not isinstance(frames, list)
                or not frames
                or any(type(f) is not int or f not in seen for f in frames)
            ):
                raise ValueError("发现必须指向图中实际可见的零基帧号")
        return {
            "pass": "reviewed_pass",
            "fail": "reviewed_fail",
            "cannot_assess": "cannot_assess",
        }[decision], record["note"]
    except (KeyError, TypeError, ValueError, AttributeError) as error:
        return "invalid_review", str(error)


def html_index(report):
    escape = html.escape
    lines = [
        '<!doctype html><html lang="zh-CN"><meta charset=utf-8>',
        '<meta name="viewport" content="width=device-width,initial-scale=1">',
        "<title>人物过渡帧复核</title><style>body{font:16px/1.6 system-ui;max-width:72rem;"
        "margin:2rem auto;padding:0 1rem}td,th{padding:.4rem;border-bottom:1px solid #ccc;"
        "text-align:left}a{color:#175b4b}</style><h1>人物过渡帧复核</h1>",
        f"<p>固定画布范围 {report['roi_xyxy']}，每个格子上半为黑底，下半为白底。"
        "帧号从 0 开始，原始像素按 1:1 排列。图集完整性与人的观察结论分别记录。</p>",
        "<p>01 展示待机的同相位对照。其他动作展示进出两端共享帧内侧的连续窗口和指定事件。"
        "通过只覆盖列出的时段、裁框以及双底。画外、遮挡或难以辨别时应记录 cannot_assess。</p>",
        f'<p><a href="report.json">结果与哈希</a> · <a href="{report["review_template"]}">填写复核记录模板</a></p>',
        "<p>复制模板，按实际观察填写 reviewer、带时区的 reviewed_at、窗口、底色、结论和依据。"
        "pass 需要完整复看本次全部窗口和两底；fail 的 findings 记录缺陷 label 和确切 frames。"
        "用 --reviews 指向填好的文件，再执行同一命令。</p>",
        "<table><thead><tr><th>编号 / 动作</th><th>逐帧图证</th><th>状态 / 观察记录</th></tr></thead><tbody>",
    ]
    for item in report["items"]:
        links = []
        for sheet in item.get("evidence", []):
            lo, hi = sheet["frames_inclusive"]
            links.append(
                f'<a href="{escape(sheet["path"], quote=True)}">{escape(sheet["window"])} F{lo}–{hi}</a>'
            )
        lines.append(
            f"<tr><td>{escape(item['id'])} {escape(item['name'])}</td><td>{' · '.join(links)}</td>"
            f"<td>{escape(item['status'])} · {escape(item['note'])}</td></tr>"
        )
    return ("\n".join(lines) + "</tbody></table></html>\n").encode("utf-8")


def run(catalog, assets, output, ids=None, roi=None, extras=None, reviews=None):
    extras = extras or {}
    reviews = {} if reviews is None else reviews
    clips = {clip["id"]: clip for clip in catalog["actions"]}
    if (
        not clips
        or len(clips) != len(catalog["actions"])
        or any(not re.fullmatch(r"[0-9]+", k) for k in clips)
    ):
        raise ValueError("目录包含空表、无效编号或重复编号")
    selected = list(clips) if ids is None else list(ids)
    if (
        not selected
        or len(selected) != len(set(selected))
        or not set(selected) <= clips.keys()
        or not extras.keys() <= set(selected)
        or not reviews.keys() <= clips.keys()
    ):
        raise ValueError("选择清单、事件或复核表含未知或重复编号")
    left, top, right, bottom = (
        roi if roi is not None else (0, 0, catalog["width"], catalog["height"])
    )
    if not (
        0 <= left < right <= catalog["width"] and 0 <= top < bottom <= catalog["height"]
    ):
        raise ValueError("裁框须位于画布内，右、下边界为开区间")
    box = (left, top, right, bottom)
    output = Path(output)
    report = {
        "version": VERSION,
        "scope": "listed windows and fixed ROI on black and white only",
        "roi_xyxy": list(box),
        "fps": catalog["fps"],
        "backgrounds": list(BACKGROUND),
        "catalog_items": len(clips),
        "selected_items": len(selected),
        "items": [],
    }
    try:
        root = resolve_root(Path(assets))
        root_error = None
    except (OSError, ValueError) as error:
        root_error = str(error)
    for ident in selected:
        clip = clips[ident]
        item = {"id": ident, "name": clip["name"], "expected_frames": clip["length"]}
        try:
            if root_error:
                raise ValueError(root_error)
            item.update(
                make_evidence(clip, catalog, root, output, box, extras.get(ident, []))
            )
            item["status"], item["note"] = judge(item, reviews.get(ident))
            if item["status"] in {"reviewed_pass", "reviewed_fail", "cannot_assess"}:
                item["review"] = reviews[ident]
        except (OSError, ValueError, KeyError, TypeError) as error:
            item.update(status="input_error", note=str(error))
        report["items"].append(item)
    report["statuses"] = dict(Counter(i["status"] for i in report["items"]))
    report["all_selected_windows_reviewed_pass"] = all(
        i["status"] == "reviewed_pass" for i in report["items"]
    )
    template = {
        "version": 1,
        "allowed_labels": sorted(LABELS),
        "items": {
            i["id"]: {
                "atlas_digest": i["atlas_digest"],
                "evidence_digest": i["evidence_digest"],
                "reviewer": "",
                "reviewed_at": "",
                "decision": "pending",
                "note": "",
                "reviewed_windows": [],
                "backgrounds": [],
                "findings": [],
            }
            for i in report["items"]
            if "evidence_digest" in i
        },
    }
    report["review_template"] = (
        "review-template-" + json_digest(template)[:16] + ".json"
    )
    template_path = output / report["review_template"]
    # An observer may already have filled in this file in place.
    if not template_path.exists():
        write_atomic(
            template_path,
            (json.dumps(template, ensure_ascii=False, indent=2) + "\n").encode("utf-8"),
        )
    write_atomic(output / "index.html", html_index(report))
    write_atomic(
        output / "report.json",
        (json.dumps(report, ensure_ascii=False, indent=2) + "\n").encode("utf-8"),
    )
    return report


def parse_event(value):
    match = re.fullmatch(r"(\d+):(\d+)-(\d+)", value)
    if not match:
        raise argparse.ArgumentTypeError("事件格式示例：93:74-77")
    ident, start, end = match.groups()
    return ident.zfill(2), (int(start), int(end))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument(
        "--catalog",
        type=Path,
        default=Path(__file__).resolve().parents[2] / "assets/catalog.json",
    )
    ap.add_argument(
        "--assets", type=Path, required=True, help="仓库 assets，或解压的交付目录"
    )
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--ids", nargs="+", help="默认全库；可指定 93 或 01 93")
    ap.add_argument(
        "--roi", default=",".join(map(str, DEFAULT_ROI)), help="x1,y1,x2,y2 或 full"
    )
    ap.add_argument(
        "--event",
        action="append",
        default=[],
        type=parse_event,
        help="可重复，如 93:74-77",
    )
    ap.add_argument(
        "--reviews",
        type=Path,
        help='人工记录 JSON，格式 {"version":1,"items":{"93":{...}}}',
    )
    args = ap.parse_args()
    try:
        catalog = json.loads(args.catalog.read_text(encoding="utf-8-sig"))
        records = None
        if args.reviews:
            manifest = json.loads(args.reviews.read_text(encoding="utf-8-sig"))
            if manifest.get("version") != 1 or not isinstance(
                manifest.get("items"), dict
            ):
                raise ValueError("复核清单需使用 version=1 和 items 对象")
            records = manifest["items"]
        events = {}
        for ident, interval in args.event:
            events.setdefault(ident, []).append(interval)
        roi = None if args.roi == "full" else tuple(int(n) for n in args.roi.split(","))
        report = run(
            catalog,
            args.assets,
            args.out,
            [i.zfill(2) for i in args.ids] if args.ids else None,
            roi,
            events,
            records,
        )
    except (OSError, KeyError, TypeError, ValueError) as error:
        ap.exit(2, str(error) + "\n")
    print(json.dumps(report["statuses"], ensure_ascii=False))
    if report["all_selected_windows_reviewed_pass"]:
        return 0
    if "input_error" in report["statuses"] or "invalid_review" in report["statuses"]:
        return 2
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
