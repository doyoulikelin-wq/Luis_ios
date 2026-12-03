"""Build a standalone, hash-addressed local release, its installer catalog and the existing question app."""
import argparse
from dataclasses import dataclass
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile
import zipfile

from install_assets import checksum


REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "benchmarks/character_video"))
from atlas import atlas_digest

ARCHIVE = "大肥鱼道长-活动待机115项-v2.zip"
EDGE_ARCHIVE = "大肥鱼道长-边缘道具修复115项-v3.zip"


@dataclass(frozen=True)
class Member:
    path: Path
    sha256: str
    size: int
    installed: str | None = None


def structured(obj):
    return (json.dumps(obj, indent=2, ensure_ascii=False) + "\n").encode("utf8")


def safe(root, relative):
    file = (root / relative).resolve()
    if root not in file.parents:
        raise ValueError(f"文件名超出发行目录: {relative}")
    return file


def collect(candidate, media, report, baseline):
    build = json.loads((candidate / "catalog.json").read_bytes())
    if not build["complete"]:
        raise ValueError("候选图集仍在生成")
    catalog = {k:build[k] for k in ("version", "edition", "width", "height", "fps", "pageSize", "cols", "idleId")}
    catalog.update(benchmarkSha256=checksum(report), bundled=[], actions=[])
    known = {clip["id"] for clip in baseline["actions"]}
    if {clip["id"] for clip in build["actions"]} != known or len(build["actions"]) != len(known):
        raise ValueError("候选动作编号与原发行目录不一致")
    review = json.loads(report.read_bytes())
    if review.get("scope") != "full":
        raise ValueError("发行需要全库复筛报告")
    findings = review["items"]
    rows = {str(r["id"]).zfill(2):r for r in findings}
    if set(rows) != known - {catalog["idleId"]} or len(findings) != len(rows):
        raise ValueError("复筛报告缺少动作，或存在重复编号")
    pending = [ident for ident, row in rows.items()
               if row.get("status") not in {"verified", "visual_checked"}]
    if pending:
        raise ValueError("动作尚未通过验收: " + ", ".join(sorted(pending)))
    files = {"核验/benchmark-report.json":Member(report,catalog["benchmarkSha256"],report.stat().st_size)}
    if catalog["edition"] == "dpsk-edge-prop-v3":
        acceptance = report.parent / "边缘道具验收.json"
        proof = json.loads(acceptance.read_bytes())
        if (proof["catalog_sha256"] != checksum(candidate / "catalog.json") or
                proof["motion_report_sha256"] != catalog["benchmarkSha256"] or
                proof["repairs"] != build["repairs"] or not proof["verified"]):
            raise ValueError("边缘道具验收与当前发行图集不匹配")
        files["核验/边缘道具验收.json"] = Member(acceptance,checksum(acceptance),acceptance.stat().st_size)
        for rel, digest in proof["attachments"].items():
            path = safe(report.parent, rel)
            files["核验/" + rel] = Member(path, digest, path.stat().st_size)
    for clip in build["actions"]:
        ident = clip["id"]
        digest = atlas_digest(clip)
        if ident in rows and rows[ident]["candidate_sha256"] != digest:
            raise ValueError(f"{ident} 报告绑定的是另一版图集")
        folder = ident + "-" + clip["name"]
        source = safe(media, folder)
        manifest = source / "encoding.json"
        encoded = json.loads(manifest.read_bytes())
        checks = {"atlas_sha256": digest, "id": ident, "frames":clip["length"],
                  "fps":catalog["fps"], "entry":clip["entry"], "resume":clip["resume"]}
        if any(encoded.get(k) != value for k,value in checks.items()):
            raise ValueError(f"{ident} 的成片未绑定本次图集或相位")
        copy = dict(clip, media={})
        catalog["actions"].append(copy)
        for page in clip["pages"]:
            rel = page["file"]
            if not rel.startswith("frames/") or "\\" in rel:
                raise ValueError(f"{ident} 图集文件名无效")
            path = safe(candidate,rel)
            files["连续播放/"+rel] = Member(path,page["sha256"],path.stat().st_size,rel)
        for kind,name in [("preview","preview.mp4"),("transparent","transparent.webm")]:
            proof = encoded["media"][kind]
            if proof["file"] != name:
                raise ValueError(f"{ident} 的成片文件名不匹配")
            member = f"成片/{folder}/{name}"
            local = f"media/{ident}/{name}"
            files[member] = Member(source/name,proof["sha256"],proof["bytes"],local)
            copy["media"][kind] = {"local":local,"path":member,"sha256":proof["sha256"],"bytes":proof["bytes"]}
        files[f"成片/{folder}/encoding.json"] = Member(manifest,checksum(manifest),manifest.stat().st_size)
    return catalog, files


def write_archive(target, files, metadata):
    """Stable member order, timestamps and mode, with SHA-256 checked on the bytes actually written."""
    with zipfile.ZipFile(target, "w", allowZip64=True) as archive:
        for name in sorted(set(files) | set(metadata)):
            info = zipfile.ZipInfo(name, (1980,1,1,0,0,0))
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            if name in metadata:
                archive.writestr(info, metadata[name])
                continue
            entry = files[name]
            info.file_size = entry.size
            digest = sha256()
            count = 0
            with archive.open(info, "w") as dest, entry.path.open("rb") as src:
                for block in iter(lambda:src.read(1024*1024), b""):
                    count += len(block)
                    digest.update(block)
                    dest.write(block)
            if count != entry.size or digest.hexdigest() != entry.sha256:
                raise ValueError(f"已写入的成员与冻结指纹不符: {name}")


def link_or_copy(src, dest):
    dest.parent.mkdir(parents=True, exist_ok=True)
    try:
        os.link(src,dest)
    except OSError:
        shutil.copy2(src,dest)


def stage_media(files, assets):
    """Pin the source inodes before reading the ZIP. Production replaces changed files atomically."""
    assets.mkdir(parents=True)
    result = {}
    for name, member in files.items():
        if member.installed:
            dest = safe(assets.resolve(), member.installed)
            link_or_copy(member.path,dest)
            result[name] = Member(dest,member.sha256,member.size,member.installed)
        else:
            result[name] = member
    return result


def build_site(stage, catalog, repo):
    site = stage / "本地应用"
    assets = site / "assets"
    for name in ("index.html","actions.html","video-review.html"):
        shutil.copy2(repo/name,site/name)
    for folder in ("app","data"):
        shutil.copytree(repo/folder, site/folder)
    ids = [c["id"] for c in catalog["actions"]]
    version = catalog["archive"]
    archive_name = version["file"]
    (stage/"catalog.json").write_bytes(structured(catalog))
    link_or_copy(stage/"catalog.json", assets/"catalog.json")
    link_or_copy(stage/archive_name, assets/archive_name)
    (assets/"frames/available.json").write_bytes(structured(
        {"archiveSha256":version["sha256"], "ids":ids, "mediaIds":ids}))
    (assets/"release.json").write_bytes(structured({
        "version":catalog["edition"],"release_url":"./assets/"+archive_name,
        "archive":{"name":archive_name, "size":version["bytes"], "sha256":version["sha256"]}}))
    # The poster is a true frame of the same historical idle used for playback.
    from PIL import Image
    idle = next(c for c in catalog["actions"] if c["id"] == catalog["idleId"])
    page = idle["pages"][0]
    with Image.open(assets/page["file"]) as image:
        poster = Image.new("RGBA",(catalog["width"],catalog["height"]))
        poster.paste(image.crop((0,0,page["w"],page["h"])),(page["x"],page["y"]))
        poster.save(assets/"poster.png")
    shutil.copy2(repo/"tools/serve_video_review.py", stage/"serve.py")
    shutil.copy2(repo/"tools/install_assets.py", stage/"install_assets.py")
    # Keep the command file ASCII for Windows cmd.exe on machines with other code pages.
    (stage/"start.py").write_text(
        'from pathlib import Path\nimport sys\nfrom serve import main\n'
        'root = Path(__file__).resolve().parent\n'
        'sys.argv[1:] = ["--site-root", str(root/"本地应用"), "--port", "8769", *sys.argv[1:]]\n'
        'main()\n',encoding="utf8")
    (stage/"start.cmd").write_bytes(b'@echo off\r\npython -X utf8 "%~dp0start.py" %*\r\n')
    (stage/"使用说明.txt").write_text(
        '双击 start.cmd，打开 http://127.0.0.1:8769/ 进入问答，/actions.html 打开动作索引。\n'
        '也可运行 python start.py --port 8770 选择其他端口。需要 Python 3.11 或更新版本。\n'
        f'独立安装全部数字资产可运行 python install_assets.py "{archive_name}" --catalog catalog.json\n'
        '可添加 --ids 17 做选择安装。服务和安装器均使用本地发行文件。\n'
        f'ZIP SHA-256 {version["sha256"]}\n字节数 {version["bytes"]}\n',
        encoding="utf-8-sig")


def package(candidate, media, report, directory, repo=REPO):
    baseline = json.loads((repo/"assets/catalog.json").read_bytes())
    catalog, files = collect(candidate.resolve(),media.resolve(),report.resolve(),baseline)
    archive_name = EDGE_ARCHIVE if catalog["edition"] == "dpsk-edge-prop-v3" else ARCHIVE
    directory.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory, prefix=".build-") as temporary:
        stage = Path(temporary)/"release"
        stage.mkdir()
        files = stage_media(files,stage/"本地应用/assets")
        metadata = {"核验/content-catalog.json":structured(catalog),
                    "ASSET-LICENSE.md":(repo/"ASSET-LICENSE.md").read_bytes()}
        archive = stage/archive_name
        write_archive(archive,files,metadata)
        fingerprint = checksum(archive)
        catalog["archive"] = {"file":archive_name,"bytes":archive.stat().st_size,"sha256":fingerprint}
        final = directory/fingerprint[:16]
        if final.exists():
            if checksum(final/archive_name) != fingerprint or json.loads((final/"catalog.json").read_bytes()) != catalog:
                raise ValueError("同名发行目录内容不同，已保留原文件")
        else:
            build_site(stage,catalog,repo)
            os.replace(stage,final)
    pointer = directory/"当前版本.json"
    with tempfile.NamedTemporaryFile(dir=directory, delete=False) as tmp:
        tmp.write(structured(dict(folder=final.name, catalog=final.name+"/catalog.json",
                                  archive=final.name+"/"+archive_name, **catalog["archive"])))
    os.replace(tmp.name,pointer)
    return final


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root",type=Path,help="含候选资产、成片、benchmark-report.json 的本轮输出根目录")
    parser.add_argument("--output",type=Path,help="不可变发行版本目录，默认写入根目录的本地发行")
    args=parser.parse_args()
    try:
        final = package(args.root/"候选资产",args.root/"成片",args.root/"benchmark-report.json",
                        args.output or args.root/"本地发行")
    except (OSError, ValueError, KeyError, zipfile.BadZipFile) as error:
        parser.exit(2,str(error)+"\n")
    print(final,flush=True)


if __name__ == "__main__":
    main()
