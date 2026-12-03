"""Recall disconnected prop fragments; directly test the annotated opaque paper in action 16."""
import argparse
import csv
import hashlib
import json
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
import sys

import cv2
import numpy as np
from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "character_video"))
from atlas import atlas_digest, iter_frames, resolve_root

RULES = json.loads((HERE / "prop-rules.json").read_bytes())
G = RULES["generic"]
P = RULES["paper16"]


def write_json(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf8")


def write_csv(path, data, fields):
    with path.open("w", encoding="utf-8-sig", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(data)


def runs(indices, minimum=1):
    result = []
    for index in sorted(indices):
        if result and index == result[-1][-1]+1:
            result[-1][1] = index
        else:
            result.append([index,index])
    return [r for r in result if r[1]-r[0]+1 >= minimum]


def red_mask(rgb):
    r,g,b = rgb.astype(np.int16).transpose(2,0,1)
    return (r-g >= P["signed_red_min"]) & (r-b >= P["signed_red_min"]) & (r > 100)


def phase_at(f):
    return next(v for v in P["phases"] if v["frames"][0] <= f <= v["frames"][1])


def paper_inset(f, phase):
    anchors = np.array(phase["insets"])
    return tuple(round(float(np.interp(f, anchors[:,0], col))) for col in anchors[:,1:].T)


def ink(rgba):
    color=rgba[:,:,:3].astype("int16")
    r,g,b=color.transpose(2,0,1)
    luminance=(r.astype("int32")*77+g.astype("int32")*150+b.astype("int32")*29)//256
    mask=(luminance<=P["glyph"]["stroke_luma_max"]) & (r-g<P["glyph"]["red_over_green_max"])
    if rgba.shape[2]==4:
        mask &= rgba[:,:,3]>=192
    return cv2.resize(mask.astype("uint8"),tuple(P["glyph"]["canonical_size"]),interpolation=cv2.INTER_NEAREST)


def glyph_coverage(expected, actual):
    """Tolerate calligraphic stroke thickness and small residual alignment errors."""
    h,w=expected.shape
    if expected.sum()<24:
        raise ValueError("Missing reference ink")
    expected=expected.astype(bool)
    if not actual.any():
        return [0]*4
    dist=cv2.distanceTransform(1-actual,cv2.DIST_L2,cv2.DIST_MASK_PRECISE)
    parts=[(slice(0,h//2),slice(0,w//2)),(slice(0,h//2),slice(w//2,w)),
           (slice(h//2,h),slice(0,w//2)),(slice(h//2,h),slice(w//2,w))]
    best=None
    for u in range(-3,4):
        for v in range(-3,4):
            aligned=cv2.warpAffine(dist,np.float32([[1,0,u],[0,1,v]]),(w,h),
                                   flags=cv2.INTER_NEAREST,borderValue=100)
            close=aligned <= P["glyph"]["distance_tolerance"]
            values=[float(close[s][expected[s]].mean()) if expected[s].any() else 1. for s in parts]
            weight=float(close[expected].mean())
            if best is None or weight>best[0]:
                best=(weight,values)
    return [round(v,3) for v in best[1]]


def glyph_measurements(rgba_frames, templates):
    result=[]
    for state in P["glyph"]["certified_windows"]:
        for f in range(state["frames"][0],state["frames"][1]+1):
            x,y,X,Y=paper_inset(f,{"insets":state["boxes"]})
            values=glyph_coverage(templates[state["template"]], ink(rgba_frames[f][y:Y,x:X]))
            result.append({"frame":f,"stage":state["template"],"box":[x,y,X,Y],"quadrants":values,
                           "weak_quadrant":min(values)<P["glyph"]["minimum_quadrant_coverage"]})
    return result


def measure_paper(f, rgba):
    phase = phase_at(f)
    row = {"frame":f, "seconds":round(f/24,3), "phase":phase["state"], "expected":phase.get("expect")}
    if not row["expected"]:
        return row
    x,y,X,Y = paper_inset(f,phase)
    inner = rgba[y:Y,x:X]
    low = int((inner[:,:,3] < P["alpha_low"]).sum())
    ratio = low / (inner.shape[0]*inner.shape[1])
    red = (red_mask(inner[:,:,:3]) & (inner[:,:,3] >= 192)).mean()
    row.update(box=[x,y,X,Y],pixels=int(inner.shape[0]*inner.shape[1]),
               transparent_pixels=low, transparent_fraction=round(ratio,5),
               opaque_paper_failure=bool(low >= P["alpha_defect_min_pixels"] and ratio >= P["alpha_defect_min_fraction"]),
               red_fraction=round(float(red),5),
               phase_color_failure=bool(red > P["red_defect_min_fraction"] if row["expected"]=="white"
                                        else red < P["red_pass_display_min_fraction"]))
    return row


def brush_floor(f, rgba):
    cfg = P["brush_floor"]
    if not cfg["frames"][0] <= f <= cfg["frames"][1]:
        return None
    x,y,X,Y = cfg["roi"]
    mask = (rgba[y:Y,x:X,3] >= 96).astype(np.uint8)
    _,_,stats,_ = cv2.connectedComponentsWithStats(mask)
    parts = sorted([[x+int(a),y+int(b),int(w),int(h),int(s)]
                    for a,b,w,h,s in stats[1:] if s>=10 and 2<=w<65 and 2<=h<=24],
                   key=lambda r:r[0])
    pairs = [(b[0]-(a[0]+a[2]),a,b) for a,b in zip(parts,parts[1:])
             if abs((a[1]+a[3]/2)-(b[1]+b[3]/2))<=9]
    largest = max(pairs,default=None)
    return {"frame":f,"components":parts,"gap":largest[0] if largest else None}


def register_patch(current, neighbor, box):
    """Match the visible print at native scale, allowing up to 8 px translation."""
    x,y,X,Y=box
    window=neighbor[y-8:Y+8,x-8:X+8]
    target=cv2.cvtColor(current[y:Y,x:X,:3],cv2.COLOR_RGB2GRAY)
    search=cv2.cvtColor(window[:,:,:3],cv2.COLOR_RGB2GRAY)
    if target.std()<8 or search.std()<8:
        return None
    _,quality,_,offset=cv2.minMaxLoc(cv2.matchTemplate(search,target,cv2.TM_CCOEFF_NORMED))
    if quality<P["texture_match_min"] or 0 in offset or 16 in offset:
        return None
    u,v=offset
    return window[v:v+Y-y,u:u+X-x],quality


def texture_impulses(current, last, following, box):
    """Recall newly appearing pigment noise only where both aligned opaque neighbors agree."""
    back=register_patch(current,last,box)
    fore=register_patch(current,following,box)
    if back is None or fore is None:
        return {"status":"registration_uncertain","blobs":[]}
    x,y,X,Y=box
    now=current[y:Y,x:X].astype(np.int16)
    prev=back[0].astype(np.int16)
    after=fore[0].astype(np.int16)
    visible=np.minimum(np.minimum(now[:,:,3],prev[:,:,3]),after[:,:,3])>=224
    def color_difference(a,b):
        return abs(a[:,:,:3]-b[:,:,:3]).max(2)
    possible=(visible & (color_difference(prev,after)<=P["texture_neighbor_agreement"]) &
              (color_difference(now,prev)>=P["texture_impulse_delta"]) &
              (color_difference(now,after)>=P["texture_impulse_delta"]))
    _,_,stats,_=cv2.connectedComponentsWithStats(possible.astype("uint8"))
    lo,hi=P["texture_patch_area"]; blobs=[]
    for u,v,w,h,s in stats[1:]:
        if lo<=s<=hi:
            blobs.append([int(x+u),int(y+v),int(w),int(h),int(s)])
    return {"status":"measured","min_neighbor_alignment":round(min(back[1],fore[1]),3),"blobs":blobs}


def describe_frame(image):
    alpha = image.getchannel("A")
    box = alpha.getbbox()
    if not box:
        return [], 0
    x,y = box[:2]
    a = np.asarray(alpha.crop(box))
    mask = (a >= G["alpha_contour"]).astype("uint8")
    _,labels,stats,centers = cv2.connectedComponentsWithStats(mask)
    islands = []
    for index, (u,v,w,h,s) in enumerate(stats[1:],1):
        if not G["island_area_min"] <= s <= G["island_area_max"]:
            continue
        local = (labels[v:v+h,u:u+w] == index)
        if int(((a[v:v+h,u:u+w] >= 192) & local).sum()) < G["island_opaque_pixels_min"]:
            continue
        g = G["island_gap_min"]
        border = labels[max(0,v-g):v+h+g,max(0,u-g):u+w+g]
        if np.any((border != index) & (border != 0)):
            continue
        islands.append({"xy":[round(float(centers[index][0]+x),1),round(float(centers[index][1]+y),1)],
                        "box":[int(x+u),int(y+v),int(w),int(h)],"area":int(s)})
    # These enclosed channels can be deliberate spaces between fingers, feet or ribbon.
    # Count them for recall only; hard opacity checks require an annotated opaque material.
    contours,hierarchy = cv2.findContours(mask,cv2.RETR_CCOMP,cv2.CHAIN_APPROX_SIMPLE)
    holes = 0 if hierarchy is None else sum(1 for c,rel in zip(contours,hierarchy[0])
            if rel[3]>=0 and G["hole_area_min"]<=cv2.contourArea(c)<=G["hole_area_max"])
    return islands,holes


def link_frames(a,b,travel,ratio=2.6):
    pairs = []
    for i,left in enumerate(a):
        for j,right in enumerate(b):
            d = ((left["xy"][0]-right["xy"][0])**2+(left["xy"][1]-right["xy"][1])**2)**.5
            r = max(left["area"],right["area"])/min(left["area"],right["area"])
            if d<=travel and r<=ratio:
                pairs.append((d+r,i,j))
    result = {}
    used = set()
    for _,i,j in sorted(pairs):
        if i not in result and j not in used:
            result[i]=j
            used.add(j)
    return result


def events(frames):
    tracks = []
    previous = {}
    for f, objects in enumerate(frames):
        linked = link_frames(frames[f-1],objects,G["track_travel_per_frame"]) if f else {}
        current = {j:previous[i] for i,j in linked.items()}
        for j,obj in enumerate(objects):
            if j not in current:
                current[j]=len(tracks)
                tracks.append([])
            tracks[current[j]].append((f,obj))
        previous = current
    result = []
    for track in tracks:
        if len(track)>G["brief_lifetime_max"] or track[0][0]<2 or track[-1][0]>=len(frames)-2:
            continue
        f,obj = max(track,key=lambda item:item[1]["area"])
        result.append(dict(kind="brief_detached",start=track[0][0],end=track[-1][0],frame=f,**obj))
    # Search for one-frame gaps inside a stable fragment track. Returning fragments
    # must be near-identical in size and position, and observed in two frames on both sides.
    for f in range(2,len(frames)-2):
        left, mid, right = frames[f-1:f+2]
        lm, mr = link_frames(left,mid,12), link_frames(mid,right,12)
        before = set(link_frames(frames[f-2],left,7).values())
        after = link_frames(right,frames[f+2],7)
        for i,j in link_frames(left,right,4,1.55).items():
            if i in lm or j in mr.values() or i not in before or j not in after:
                continue
            result.append(dict(kind="possible_one_frame_dropout",start=f,end=f,frame=f,**left[i]))
    return result


def sample_blob(evt, image):
    # Check the same position on the missing frame: an opaque occluder is not a dropout.
    x,y,w,h = evt["box"]
    local=np.asarray(image.getchannel("A").crop((x,y,x+w,y+h)))
    return int(np.count_nonzero(local>=96)) <= max(1,round(evt["area"]*.15))


def make_evidence(out, ident, events, frames, size_limit=4):
    chosen = sorted(events,key=lambda e:(e["kind"]!="possible_one_frame_dropout",-e["area"],e["frame"]))[:size_limit]
    if not chosen:
        return
    rows = Image.new("RGB",(5*118,len(chosen)*144),"white")
    draw=ImageDraw.Draw(rows)
    for j,hit in enumerate(chosen):
        x,y=map(round,hit["xy"])
        box=(x-29,y-29,x+30,y+30)
        for n,f in enumerate(range(hit["frame"]-2,hit["frame"]+3)):
            im=frames[f].crop(box);flat=Image.new("RGB",im.size,(201,208,214));flat.paste(im,mask=im.getchannel("A"))
            rows.paste(flat.resize((118,118),Image.Resampling.NEAREST),(118*n,144*j+24))
            draw.text((118*n+3,144*j+4),f"F{f} | {hit['kind'][:8]}",fill="black")
    (out/"片段").mkdir(parents=True,exist_ok=True)
    rows.save(out/"片段"/f"{ident}.png")


def paper_report(rgba_frames, templates=None):
    rows = [measure_paper(i,rgba) for i,rgba in enumerate(rgba_frames)]
    brush = [v for i,rgba in enumerate(rgba_frames) if (v:=brush_floor(i,rgba)) is not None]
    score = {}
    for key,n in (("opaque_paper_failure",P["alpha_fail_run"]),("phase_color_failure",P["red_fail_run"])):
        score[key]=runs([r["frame"] for r in rows if r.get(key)],n)
    score["brush_gap_windows"]=runs([r["frame"] for r in brush if (r["gap"] or 0)>=P["brush_floor"]["minimum_gap"]],3)
    score["any_transparency_in_certified_inset"]=runs([r["frame"] for r in rows if r.get("transparent_pixels",0)>0])
    texture=[]
    for lo,hi in P["texture_stable_intervals"]:
        for f in range(lo+1,hi):
            box=paper_inset(f,phase_at(f))
            hit=texture_impulses(rgba_frames[f],rgba_frames[f-1],rgba_frames[f+1],box)
            texture.append({"frame":f,**hit})
    score["possible_ink_texture_impulses"]=runs([r["frame"] for r in texture if r["blobs"]])
    glyph=glyph_measurements(rgba_frames,templates) if templates is not None else []
    score["possible_missing_stroke_regions"]=runs([r["frame"] for r in glyph if r["weak_quadrant"]],P["glyph"]["minimum_run"])
    return {"measurements":rows,"alerts":score,"floor_brush":brush,"stable_ink_texture":texture,
            "aligned_print_quadrant_coverage":glyph}


def scan_one(args):
    root,cat,clip,out,templates=args
    cv2.setNumThreads(1)
    frames=[];holes=[];paper=[]
    for f,image in iter_frames(clip,root,cat):
        islands,num=describe_frame(image);frames.append(islands);holes.append(num)
        if clip["id"]=="16":
            paper.append(np.asarray(image))
    recall=events(frames)
    if recall:
        selected=set()
        for e in sorted(recall,key=lambda e:(e["kind"]!="possible_one_frame_dropout",-e["area"],e["frame"]))[:8]:
            selected.update(range(e["frame"]-2,e["frame"]+3))
        dropframes={e["frame"] for e in recall if e["kind"]=="possible_one_frame_dropout"}
        wanted=selected|dropframes
        images={i:im for i,im in iter_frames(clip,root,cat) if i in wanted}
        recall=[e for e in recall if e["kind"]!="possible_one_frame_dropout" or sample_blob(e,images[e["frame"]])]
        candidates=sorted(recall,key=lambda e:(e["kind"]!="possible_one_frame_dropout",-e["area"],e["frame"]))[:4]
        needed={i for e in candidates for i in range(e["frame"]-2,e["frame"]+3)}
        if needed-set(images):
            images.update({i:im for i,im in iter_frames(clip,root,cat) if i in needed-set(images)})
        make_evidence(out,clip["id"],candidates,images)
    ident=clip["id"]
    record={"id":ident,"name":clip["name"],"frames":len(frames),"atlas_sha256":atlas_digest(clip),
            "scope":"solid_paper_profile" if ident=="16" else "no_named_handled_prop" if ident in RULES["no_handled_prop"]
                    else "effects_or_detachment_expected" if ident in RULES["effects_or_detached_intended"] else "object_or_interaction",
            "events":recall,"enclosed_hole_count_peak":max(holes),"enclosed_hole_count_median":float(np.median(holes)),
            "total_brief_fragments":sum(e["kind"]=="brief_detached" for e in recall),
            "total_possible_dropouts":sum(e["kind"]=="possible_one_frame_dropout" for e in recall),
            "semantic":"paper_phase_and_opacity" if ident=="16" else "unscored"}
    if paper:
        if len(paper)!=P["action_frames"]:
            raise ValueError("New action16 timeline needs material annotations before use")
        p=paper_report(paper,templates);p["atlas_sha256"]=record["atlas_sha256"];p["version"]=RULES["version"]
        write_json(out/"16-纸面逐帧.json",p)
        write_csv(out/"16-纸面逐帧.csv",p["measurements"],list(dict.fromkeys(k for r in p["measurements"] for k in r)))
        record["paper_alerts"]=p["alerts"]
    counts=Counter(e["kind"] for e in recall)
    print(ident,dict(counts),flush=True)
    return record


def reference_summary(file):
    if hashlib.sha256(file.read_bytes()).hexdigest()!=P["motion_rgb_sha256"]:
        raise ValueError("Unrecognized action-16 motion reference")
    ref=P["reference_windows"]
    capture=cv2.VideoCapture(str(file)); records=[];templates={}
    while True:
        ok,im=capture.read()
        if not ok: break
        i=len(records);rgb=im[:,:,::-1];state=None;red=None
        for phase in ("white","red"):
            template_index,left,top,right,bottom=P["glyph"]["reference_templates"][phase]
            if i==template_index:
                templates[phase]=ink(rgb[top:bottom,left:right])
            if ref[phase][0]<=i<=ref[phase][1]:
                x,y,X,Y=ref[phase+"_box"];red=round(float(red_mask(rgb[y:Y,x:X]).mean()),5);state=phase
        records.append({"frame":i,"phase":state,"red_fraction":red})
    capture.release()
    if len(records)!=P["reference_frames"]:
        raise ValueError("Unexpected reference duration")
    return {"sha256":P["motion_rgb_sha256"],"frames":len(records),"intervals":ref,"data":records},templates


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--catalog",type=Path,required=True)
    ap.add_argument("--out",type=Path,required=True)
    ap.add_argument("--atlas",type=Path)
    ap.add_argument("--motion16",type=Path)
    ap.add_argument("--ids",nargs="+")
    ap.add_argument("--workers",type=int,default=3)
    args=ap.parse_args()
    cat=json.loads(args.catalog.read_bytes())
    if [cat["width"],cat["height"]]!=RULES["canvas"] or cat["fps"]!=RULES["fps"]:
        ap.error("Unsupported physical scale or frame rate")
    root=resolve_root(args.atlas or args.catalog.parent)
    candidates=[c for c in cat["actions"] if not args.ids or c["id"] in args.ids]
    if args.ids and set(args.ids)!={c["id"] for c in candidates}:
        ap.error("Could not resolve all requested IDs")
    out=args.out;out.mkdir(parents=True,exist_ok=True)
    reference,templates=reference_summary(args.motion16) if args.motion16 else (None,None)
    with ProcessPoolExecutor(max_workers=args.workers) as pool:
        rows=list(pool.map(scan_one,[(root,cat,clip,out,templates if clip["id"]=="16" else None) for clip in candidates]))
    result={"version":RULES["version"],"catalog_file_sha256":hashlib.sha256(args.catalog.read_bytes()).hexdigest(),
            "scope":"subset" if args.ids else "full","count":len(rows),"frames":sum(r["frames"] for r in rows),
            "counts":dict(Counter(r["scope"] for r in rows)),"actions":rows}
    if reference is not None:
        result["motion16"]=reference
    write_json(out/"prop-report.json",result)
    write_csv(out/"道具逐动作.csv",rows,["id","name","scope","frames","total_brief_fragments",
              "total_possible_dropouts","enclosed_hole_count_peak","enclosed_hole_count_median","semantic","atlas_sha256"])


if __name__=="__main__":
    main()
