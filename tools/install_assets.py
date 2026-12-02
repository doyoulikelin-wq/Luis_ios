"""Install the hash-verified atlas and video files used by the Taoist companion."""
import argparse
from contextlib import contextmanager, nullcontext
import hashlib
import json
import os
from pathlib import Path
from tempfile import NamedTemporaryFile
import zipfile


ASSETS = Path(__file__).resolve().parents[1] / "assets"


def checksum(path):
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


@contextmanager
def install_lock(folder):
    folder.mkdir(parents=True, exist_ok=True)
    with (folder / ".install.lock").open("a+b") as handle:
        if handle.tell() == 0:
            handle.write(b"0")
            handle.flush()
        handle.seek(0)
        if os.name == "nt":
            import msvcrt
            msvcrt.locking(handle.fileno(), msvcrt.LK_LOCK, 1)
        else:
            import fcntl
            fcntl.flock(handle, fcntl.LOCK_EX)
        try:
            yield
        finally:
            if os.name == "nt":
                handle.seek(0)
                msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)
            else:
                fcntl.flock(handle, fcntl.LOCK_UN)


def copy_verified(open_member, member, target, expected):
    target.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(dir=target.parent, prefix=".install-", delete=False) as output:
        temporary = Path(output.name)
    try:
        digest = hashlib.sha256()
        with open_member(member) as source, temporary.open("wb") as output:
            for block in iter(lambda: source.read(1024 * 1024), b""):
                digest.update(block)
                output.write(block)
        if digest.hexdigest() != expected:
            raise ValueError(f"SHA-256 校验失败 {member}")
        os.replace(temporary, target)
    finally:
        temporary.unlink(missing_ok=True)


def publish_available(target, library, added, installed_media):
    index = target / "frames" / "available.json"
    ids = set(library["bundled"]) | set(added)
    media_ids = set(installed_media)
    if index.exists():
        previous = json.loads(index.read_text(encoding="utf-8"))
        if previous.get("archiveSha256") == library["archive"]["sha256"]:
            ids.update(previous["ids"])
            media_ids.update(previous.get("mediaIds", []))
    # An install into an empty alternate directory must never advertise missing pages.
    present = [a["id"] for a in library["actions"]
               if a["id"] in ids and all((target / p["file"]).is_file() for p in a["pages"])]
    media_present = [a["id"] for a in library["actions"] if a["id"] in media_ids
                     and all((target / p["local"]).is_file() for p in a["media"].values())]
    with NamedTemporaryFile(dir=index.parent, prefix=".available-", mode="w", delete=False,
                            encoding="utf-8") as output:
        json.dump({"archiveSha256": library["archive"]["sha256"], "ids": present, "mediaIds": media_present},
                  output, ensure_ascii=False, indent=2)
        output.write("\n")
        temporary = Path(output.name)
    try:
        os.replace(temporary, index)
    finally:
        temporary.unlink(missing_ok=True)


def install(source, library, target, ids, frames_only):
    actions = {action["id"]: action for action in library["actions"]}
    missing = set(ids) - set(actions)
    if missing:
        raise ValueError(f"未知动作编号 {', '.join(sorted(missing))}")
    if source.is_dir():
        opened = nullcontext(None)
    else:
        archive = library["archive"]
        if source.stat().st_size != archive["bytes"] or checksum(source) != archive["sha256"]:
            raise ValueError("完整 ZIP 文件的大小或 SHA-256 不匹配")
        opened = zipfile.ZipFile(source)
    with opened as package, install_lock(target / "frames"):
        def open_member(member):
            return package.open(member) if package else (source / member).open("rb")

        for ident in ids:
            action = actions[ident]
            for page in action["pages"]:
                copy_verified(open_member, "连续播放/" + page["file"], target / page["file"], page["sha256"])
            if not frames_only:
                for media in action["media"].values():
                    copy_verified(open_member, media["path"], target / media["local"], media["sha256"])
        publish_available(target, library, ids, [] if frames_only else ids)


def main():
    parser = argparse.ArgumentParser(description="从原包 ZIP 或解压目录安装逐帧核验的动画图集与视频")
    parser.add_argument("source", type=Path, help="完整 ZIP，或含“成片”和“连续播放”的目录")
    parser.add_argument("--ids", nargs="+", help="只安装指定编号，如 --ids 31 72 113；默认安装 115 项")
    parser.add_argument("--frames-only", action="store_true", help="只安装互动图集，省略透明 WebM 和预览 MP4")
    parser.add_argument("--assets-dir", type=Path, default=ASSETS, help="应用 assets 目录")
    args = parser.parse_args()
    library = json.loads((ASSETS / "catalog.json").read_text(encoding="utf-8"))
    ids = ([str(int(i)).zfill(2) for i in args.ids] if args.ids else [a["id"] for a in library["actions"]])
    ids = list(dict.fromkeys(ids))
    install(args.source.resolve(), library, args.assets_dir.resolve(), ids, args.frames_only)
    print(f"已校验并安装 {len(ids)} 个动作到 {args.assets_dir}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, zipfile.BadZipFile) as error:
        raise SystemExit(str(error)) from error
