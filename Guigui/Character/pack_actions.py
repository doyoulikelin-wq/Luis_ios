"""Copy only the default poses into Guigui.app and pin the remaining WebPs by digest."""
import hashlib
import json
import os
from pathlib import Path
import shutil

CORE = {"01", "03", "04", "15", "44", "48", "74", "76", "110", "113"}
source = Path(__file__).resolve().parent / "GuiguiCharacterAssets"
target = Path(os.environ["TARGET_BUILD_DIR"]) / os.environ["UNLOCALIZED_RESOURCES_FOLDER_PATH"] / source.name
catalog = json.loads((source / "animations.json").read_text())
assert set(a["id"] for a in catalog["actions"]) == {f"{n:02}" for n in range(1, 116) if n != 104}
assert target.resolve() != source and target.parent.suffix == ".app"
(target / "clips").mkdir(parents=True, exist_ok=True)
for old in (target / "clips").glob("*.webp"):
    if old.stem not in CORE:
        old.unlink()
for name in ("ASSET-LICENSE.md", "poster.png"):
    shutil.copyfile(source / name, target / name)
for action in catalog["actions"]:
    name = action["file"]
    assert name == f"clips/{action['id']}.webp"
    if action["id"] in CORE:
        shutil.copyfile(source / name, target / name)
    else:
        data = (source / name).read_bytes()
        action["size"] = len(data)
        action["sha256"] = hashlib.sha256(data).hexdigest()
(target / "animations.json").write_text(json.dumps(catalog, ensure_ascii=False))
