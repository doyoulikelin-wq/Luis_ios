"""Recreate the 120 reviewed RGBA driver samples from the original dsh-pet WebM."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

import numpy as np

from fix111_floor import RAW, WEBM, sha


def rebuild(webm, ffmpeg, out):
    if sha(webm) != WEBM:
        raise ValueError("Use the reviewed dsh-pet/assets/webm/装点圣诞树.webm source.")
    indices = np.rint(np.linspace(0, 240, 120)).astype(int).tolist()
    selected = set(indices)
    out.mkdir(parents=True, exist_ok=True)
    raw_path, map_path = out/"source.raw", out/"111.json"
    if raw_path.exists() and sha(raw_path) != RAW:
        raise FileExistsError(f"Different raw sequence at {raw_path}")
    if map_path.exists():
        existing = json.loads(map_path.read_bytes())
        if existing.get("source_sha256") != WEBM or existing.get("source_frame_indices_0_based") != indices:
            raise FileExistsError(f"Different driver map at {map_path}")
    if raw_path.exists() and map_path.exists():
        return
    cmd = [str(ffmpeg), "-v", "error", "-threads", "1", "-c:v", "libvpx-vp9", "-i", str(webm),
           "-an", "-fps_mode", "passthrough", "-threads", "1", "-pix_fmt", "rgba", "-f", "rawvideo", "pipe:1"]
    frame_size = 640*360*4
    digest = hashlib.sha256()
    with tempfile.TemporaryDirectory(dir=out) as temp:
        raw = Path(temp)/"source.raw"
        with subprocess.Popen(cmd, stdout=subprocess.PIPE) as proc, raw.open("wb") as target:
            for i in range(241):
                frame = proc.stdout.read(frame_size)
                if len(frame) != frame_size:
                    raise ValueError(f"Truncated original WebM at F{i}")
                if i in selected:
                    target.write(frame)
                    digest.update(frame)
            extra = proc.stdout.read()
            if extra or proc.wait() != 0:
                raise ValueError("Unexpected driver duration or FFmpeg decoding error")
        if digest.hexdigest() != RAW:
            raise ValueError("Decoded pixels differ from the reviewed libvpx-vp9 RGBA samples.")
        driver_map = {"id": "111", "source_sha256": WEBM, "source_frames": 241,
                      "source_dimensions": [640, 360], "source_frame_indices_0_based": indices}
        metadata = Path(temp)/"111.json"
        metadata.write_text(json.dumps(driver_map, ensure_ascii=False, indent=2), encoding="utf8")
        if not raw_path.exists():
            raw.replace(raw_path)
        if not map_path.exists():
            metadata.replace(map_path)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--webm", type=Path, required=True)
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    rebuild(args.webm, args.ffmpeg, args.out)
    print(RAW)
