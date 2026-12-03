"""Apply the same frozen action-16 measurements to a plain RGBA candidate sequence."""
import argparse
import hashlib
from pathlib import Path

import numpy as np
from PIL import Image
from prop_scan import P, RULES, paper_report, reference_summary, write_json


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--frames",type=Path,required=True)
    ap.add_argument("--motion16",type=Path,required=True)
    ap.add_argument("--out",type=Path,required=True)
    args=ap.parse_args()
    images=[]
    digest=hashlib.sha256()
    for i in range(P["action_frames"]):
        with Image.open(args.frames/f"{i:03d}.png") as source:
            if source.mode!="RGBA" or source.size!=tuple(RULES["canvas"]):
                raise ValueError(f"Unrecognized drawing F{i}")
            pixels=np.array(source)
        images.append(pixels);digest.update(pixels)
    _,templates=reference_summary(args.motion16)
    result=paper_report(images,templates)
    result.update(version=RULES["version"],rgba_sha256=digest.hexdigest())
    args.out.parent.mkdir(parents=True,exist_ok=True)
    write_json(args.out,result)
    print(result["rgba_sha256"],result["alerts"])


if __name__=="__main__":
    main()
