"""Stage the shared web app and its verified, animated WebP files in an iOS bundle."""
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import shutil


ROOT = Path(__file__).resolve().parents[1]
RECEIPT = ".luis-bundle-files.json"


def child(root, relative):
    key = PurePosixPath(relative)
    if key.is_absolute() or ".." in key.parts or "\\" in relative:
        raise ValueError(f"Invalid asset path: {relative}")
    result = root.joinpath(*key.parts).resolve()
    if root not in result.parents:
        raise ValueError(f"Asset outside bundle: {relative}")
    return result


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def sha(path):
    with path.open("rb") as stream:
        digest = hashlib.sha1()
        digest.update(f"blob {path.stat().st_size}\0".encode("ascii"))
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
        return digest.hexdigest()


def build(output, include_media=False):
    output = output.resolve()
    if output == ROOT or output in ROOT.parents or output in (ROOT / "assets", ROOT / "app", ROOT / "data", ROOT / "ios", ROOT / "tools"):
        raise ValueError("Choose a separate build-output directory")
    catalog = read_json(ROOT / "assets/animations.json")
    clips = catalog["actions"]

    files = {f: None for f in ("index.html", "actions.html", "assets/animations.json", "assets/release.json", "assets/poster.png")}
    for folder, extensions in [("app", {".css", ".js"}), ("data", {".json"})]:
        for file in (ROOT / folder).iterdir():
            if file.is_file() and file.suffix in extensions:
                files[file.relative_to(ROOT).as_posix()] = None
    for clip in clips:
        files["assets/" + clip["file"]] = clip["gitBlob"]

    output.mkdir(parents=True, exist_ok=True)
    receipt_path = output / RECEIPT
    previous = set(read_json(receipt_path)) if receipt_path.is_file() else set()
    for name, fingerprint in files.items():
        source, dest = child(ROOT, name), child(output, name)
        if not source.is_file() or (fingerprint and sha(source) != fingerprint):
            raise ValueError(f"Missing or modified file: {name}")
        dest.parent.mkdir(parents=True, exist_ok=True)
        stage = dest.with_suffix(dest.suffix + ".tmp")
        shutil.copyfile(source, stage)
        os.replace(stage, dest)
    current = set(files)
    for stale in previous - current:
        child(output, stale).unlink(missing_ok=True)
    receipt_path.write_text(json.dumps(sorted(current), ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"iOS site: {len(clips)} animated WebP files. {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--include-media", action="store_true", help="Compatibility option. All WebP files are always included.")
    args = parser.parse_args()
    build(args.output, args.include_media)
