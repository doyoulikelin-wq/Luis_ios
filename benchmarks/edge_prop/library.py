"""Run source and movie screens on the same asset version and join their evidence by action."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0,str(HERE.parents[0]/"character_video"))
from atlas import atlas_digest


def read(path):
    return json.loads(path.read_bytes())


def unique(rows, key):
    result = {}
    for row in rows:
        k = key(row)
        if k in result:
            raise ValueError(f"Duplicate result {k}")
        result[k] = row
    return result


def spans(pairs):
    return "、".join(f"F{a}–{b}" for a,b in pairs)


def shadow_corners(frame_csv, expected_frames, hits, threshold):
    with frame_csv.open(encoding="utf-8-sig",newline="") as f:
        frames=list(csv.DictReader(f))
    if [int(r["frame"]) for r in frames]!=list(range(expected_frames)):
        raise ValueError(f"Incomplete native coordinates: {frame_csv}")
    selected=[]
    for hit in hits:
        frame=hit["frame"]
        row=frames[frame]
        if float(row["shadow_score"])<threshold or not row["shadow_xywh"]:
            continue
        left,top,width,height=json.loads(row["shadow_xywh"])
        x,y=hit["corner"]
        if left<=x<left+width and top<=y<top+height:
            selected.append(frame)
    return selected


def summarize(catalog_path, out):
    catalog = read(catalog_path)
    digest = hashlib.sha256(catalog_path.read_bytes()).hexdigest()
    edge = read(out/"边缘/edge-report.json")
    rectangles = read(out/"边缘/edge-rect.json")
    props = read(out/"道具/prop-report.json")
    movie = read(out/"编码/codec.json")
    if {edge["catalog_sha256"],rectangles["catalog_sha256"],props["catalog_file_sha256"],movie["catalog_sha256"]} != {digest}:
        raise ValueError("Reports refer to different catalogs; regenerate them before combining.")
    clips=unique(catalog["actions"],lambda r:r["id"])
    outline=unique(edge["items"],lambda r:r["id"])
    corners=unique(rectangles["items"],lambda r:r["id"])
    objects=unique(props["actions"],lambda r:r["id"])
    videos=unique(movie["rows"],lambda r:(r["id"],r["format"]))
    rules_file=HERE/"edge-rules.json"
    if hashlib.sha256(rules_file.read_bytes()).hexdigest()!=edge["rule_sha256"]:
        raise ValueError("The edge coordinates use a different rule version")
    shadow_threshold=read(rules_file)["shadow"]["threshold"]
    known={}
    evidence_file=out/"边缘/edge-adjudications.json"
    if evidence_file.exists():
        for finding in read(evidence_file):
            ident=finding["id"]
            if ident not in clips or finding["atlas_sha256"]!=atlas_digest(clips[ident]):
                continue
            for link in finding["evidence"]:
                path=(evidence_file.parent/link["path"]).resolve()
                if evidence_file.parent.resolve() not in path.parents or hashlib.sha256(path.read_bytes()).hexdigest()!=link["sha256"]:
                    raise ValueError(f"Changed adjudication evidence for {ident}")
            known.setdefault(ident,[]).append(finding["note"])
    if (set(clips)!=set(outline) or set(clips)!=set(corners) or set(clips)!=set(objects) or
            set(videos)!={(i,k) for i in clips for k in ("preview","transparent")}):
        raise ValueError("Incomplete or inconsistent library coverage")
    table=[]
    for ident,clip in clips.items():
        e,p,corner=outline[ident],objects[ident],corners[ident]
        decoded=[videos[(ident,k)] for k in ("preview","transparent")]
        fingerprint=atlas_digest(clip)
        if any(r["atlas_sha256"]!=fingerprint or r["frames"]!=clip["length"] for r in (e,p,corner,*decoded)):
            raise ValueError(f"{ident} differs from the examined pixels or timeline")
        paper=p.get("paper_alerts",{})
        shared=shadow_corners(out/"边缘/逐帧"/(ident+".csv"),clip["length"],corner["hits"],shadow_threshold)
        values={
            "动作号":ident,"名称":clip["name"],"帧数":clip["length"],
            "半透明灰影候选段":len(e["events"]["shadow"]),"粗暗边候选段":len(e["events"]["rim"]),
            "原画周期格纹候选段":len(e["events"]["grid"]),
            "半透明直角边界命中帧":len(corner["hits"]),
            "直角落在同帧灰影框内（优先复看）":"、".join(map(str,shared)),
            "短时脱落碎片候选数":p["total_brief_fragments"],"孤立部件中途消失候选数":p["total_possible_dropouts"],
            "纸面透底":spans(paper.get("opaque_paper_failure",[])),
            "纸张阶段颜色异常":spans(paper.get("phase_color_failure",[])),
            "毛笔断开":spans(paper.get("brush_gap_windows",[])),
            "道具语义覆盖":"纸张材质、阶段与毛笔" if p["semantic"]=="paper_phase_and_opacity" else "未逐件标注语义真值",
            "已复看的边缘片段":" ".join(known.get(ident,[])),
            "MP4新增暗边段":len(decoded[0]["dark_windows"]),"WebM新增暗边段":len(decoded[1]["dark_windows"]),
            "MP4新增格纹段":len(decoded[0]["grid_windows"]),"WebM新增格纹段":len(decoded[1]["grid_windows"]),
            "原生图集SHA256":fingerprint,
        }
        for kind,events in e["events"].items():
            if kind not in ("shadow","rim","grid"):
                values["其他原画检测（"+kind+"）"]=len(events)
        table.append(values)
    with (out/"115项检测索引.csv").open("w",encoding="utf-8-sig",newline="") as f:
        writer=csv.DictWriter(f,fieldnames=list(dict.fromkeys(k for row in table for k in row)))
        writer.writeheader()
        writer.writerows(table)
    print(f"{len(table)} actions and {len(videos)} bound movies")


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage",choices=("scan","summarize"))
    parser.add_argument("--catalog",required=True,type=Path)
    parser.add_argument("--out",required=True,type=Path)
    parser.add_argument("--motion16",type=Path)
    parser.add_argument("--media-index",type=Path)
    parser.add_argument("--workers",type=int,default=3)
    args=parser.parse_args()
    if args.stage=="scan":
        if not args.motion16 or not args.media_index:
            parser.error("scan needs --motion16 and --media-index")
        calls=[("edge_scan.py","边缘",[]),("edge_rect.py","边缘",[]),("prop_scan.py","道具",["--motion16",args.motion16]),
               ("codec_edges.py","编码",["--media-index",args.media_index])]
        for script,folder,extra in calls:
            subprocess.run([sys.executable,str(HERE/script),"--catalog",str(args.catalog),
                            "--out",str(args.out/folder),"--workers",str(args.workers),*map(str,extra)],check=True)
        subprocess.run([sys.executable,str(HERE/"edge_examples.py"),"--catalog",str(args.catalog),
                        "--out",str(args.out/"边缘")],check=True)
    summarize(args.catalog,args.out)


if __name__=="__main__":
    main()
