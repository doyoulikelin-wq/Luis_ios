"""Download or reassemble the versioned GitHub Release, checking every byte."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile
import time
from urllib.request import Request, urlopen

MANIFEST = Path(__file__).resolve().parents[1] / "assets" / "release.json"


def matches(path, spec):
    if not path.is_file() or path.stat().st_size != spec["size"]:
        return False
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest() == spec["sha256"]


def basename(name):
    if name in {"", ".", ".."} or Path(name).name != name or "/" in name or "\\" in name:
        raise ValueError("无效分卷文件名")
    return name


def fetch_part(path, spec):
    error = None
    for attempt in range(3):
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as fp:
            tmp = Path(fp.name)
        try:
            request = Request(spec["url"], headers={"User-Agent": "Luis-iOS-assets/1"})
            with urlopen(request, timeout=120) as response, tmp.open("wb") as output:
                shutil.copyfileobj(response, output, 1024 * 1024)
            if not matches(tmp, spec):
                raise ValueError(f"{path.name} 校验失败")
            os.replace(tmp, path)
            return
        except (OSError, ValueError) as exc:
            error = exc
            if attempt < 2:
                time.sleep(2 * (attempt + 1))
        finally:
            tmp.unlink(missing_ok=True)
    raise RuntimeError(f"无法下载 {path.name}；重新运行会复用已校验的分卷") from error


def assemble(manifest, parts_dir, output_dir, offline):
    spec = manifest["archive"]
    parts = sorted(manifest["parts"], key=lambda r: r["index"])
    if ([p["index"] for p in parts] != list(range(1, len(parts) + 1))
        or len({p["name"] for p in parts}) != len(parts)
        or sum(p["size"] for p in parts) != spec["size"]):
        raise ValueError("分卷清单不完整")
    output_dir.mkdir(parents=True, exist_ok=True)
    target = output_dir / basename(spec["name"])
    if matches(target, spec):
        return target
    if target.exists():
        raise FileExistsError(f"已有同名文件且校验不同，请另选输出目录：{target}")
    parts_dir.mkdir(parents=True, exist_ok=True)
    for part in parts:
        path = parts_dir / basename(part["name"])
        if not matches(path, part):
            if offline:
                raise ValueError(f"缺少分卷或内容有误：{path}")
            print(f'{part["index"]}/{len(parts)}  {path.name}', flush=True)
            fetch_part(path, part)
    with tempfile.NamedTemporaryFile(dir=output_dir, delete=False) as fp:
        tmp = Path(fp.name)
    try:
        with tmp.open("wb") as sink:
            for part in parts:
                with (parts_dir / part["name"]).open("rb") as source:
                    shutil.copyfileobj(source, sink, 1024 * 1024)
        if not matches(tmp, spec):
            raise ValueError("拼接后整包校验失败")
        os.replace(tmp, target)
    finally:
        tmp.unlink(missing_ok=True)
    return target


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--parts", type=Path, default=Path("downloads/parts"))
    parser.add_argument("--output", type=Path, default=Path("downloads"))
    parser.add_argument("--offline", action="store_true", help="仅使用已有分卷")
    args = parser.parse_args()
    print(assemble(json.loads(MANIFEST.read_text(encoding="utf8")), args.parts, args.output, args.offline))
