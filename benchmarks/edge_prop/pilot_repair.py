"""Produce isolated, source-bound repair trials for the paper ink and detached glow."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import subprocess
import sys

import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "character_video"))
from atlas import atlas_digest, iter_frames
from edge_metrics import measure as edge_measure

PAPER = {
    27:(297,278), 42:(301,283), 53:(302,284), 54:(302,281),
    55:(301,277), 56:(298,271), 57:(297,258), 58:(296,254),
    59:(296,250), 61:(296,251), 64:(293,255), 70:(295,259),
    76:(293,263), 82:(293,264), 83:(295,266), 84:(299,265),
    85:(304,264), 86:(314,258), 87:(319,251), 88:(328,241), 89:(331,239),
}
SOURCE = {
    "16": ("7c42f029472d40d0403849d1122d73e72f8592bf409057e734d9dd2095f795cb",
           "a8d5133154382de9ee8359cb450e44f9f90254c24d4db08843518909280db990"),
    "29": ("402e69ff65fb091fd80a4bb539a5461cd21e0024985aa6707397182641c0d7ae",
           "4dffc918cc422910d81ec9ccc5e02c2353e8cb0308abe46979214c5d95328e95"),
}


def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f,"sha256").hexdigest()


def center(i):
    times=list(PAPER)
    return tuple(int(round(np.interp(i,times,[PAPER[t][k] for t in times]))) for k in range(2))


def paper(frame, raw, i):
    result=frame.copy()
    ink=np.zeros(frame.shape[:2],np.uint8)
    tint=np.zeros_like(ink)
    if not 27<=i<=107:
        return result,ink,tint
    x,y=center(i)
    if i>=90:
        r,g,b=raw.astype(np.int16).transpose(2,0,1)
        yy,xx=np.indices(ink.shape)
        red=(r-g>50)&(r-b>53)&(r>85)&(yy>190)&(xx>170)&(xx<380)&(yy<305)
        cnts,_=cv2.findContours(red.astype("uint8"),cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_SIMPLE)
        if not cnts: return result,ink,tint
        contour=max(cnts,key=cv2.contourArea)
        left,top,w,h=cv2.boundingRect(contour)
        if w<25 or h<25: return result,ink,tint
        x,y=left+w//2,top+h//2
    # Only fully enclosed low-alpha islands inside the printed face of the sheet.
    # Surrounding skin, sleeve, brush and stage are outside the authorized ink box.
    alpha=frame[:,:,3]
    n,labels,stats,centers=cv2.connectedComponentsWithStats(np.uint8(alpha<255))
    for j in range(1,n):
        left,top,w,h,area=stats[j]
        if not (area<480 and x-31<=left and left+w<=x+34 and y-31<=top and top+h<=y+32):
            continue
        section=labels[top:top+h,left:left+w]==j
        color=raw[top:top+h,left:left+w][section]
        if np.median(color.max(axis=1))>65:
            continue
        ink[top:top+h,left:left+w][section]=1
    fix=ink.astype(bool)
    result[fix,:3]=raw[fix]
    result[fix,3]=255
    if not 57<=i<=89:
        return result,ink,tint
    yy,xx=np.indices(alpha.shape)
    # Locate only the painted diamond. Skin at the top corners is outside its footprint.
    r,g,b=raw.astype(np.float32).transpose(2,0,1)
    shape=np.abs((xx-x)/39.5)+np.abs((yy-y)/41)<1.12
    if i>=62:
        roi=(np.abs(xx-x)<=40)&(np.abs(yy-y)<=41)
        seed=roi&(r-g>52)&(r-b>55)&(r>86)
        cnts,_=cv2.findContours(np.uint8(seed),cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_SIMPLE)
        if cnts:
            contour=max(cnts,key=cv2.contourArea)
            if cv2.contourArea(contour)>500:
                hull=np.zeros_like(ink)
                cv2.fillConvexPoly(hull,cv2.convexHull(contour),1)
                shape=cv2.dilate(hull,np.ones((5,5),np.uint8)).astype(bool)
    # Fit the unpainted sheet's local lighting from pale material beside the diamond.
    # Using hue alone leaves a second, gray diamond with the original block artifacts.
    sample=(np.abs(xx-x)<39)&(np.abs(yy-y)<40)&(r>=216)&(r-g>=1)&(r-g<28)&(r-b>=7)&(r-b<40)
    sample &= (result[:,:,3]>250)&(np.abs((xx-x)/39)+np.abs((yy-y)/40)>1.02)
    if sample.sum()<22: raise ValueError(f"Insufficient unaffected paper in F{i}")
    u,v=(xx-x)/45,(yy-y)/45
    design=np.column_stack((np.ones(sample.sum()),u[sample],v[sample]))
    target_rgb=raw[sample].astype(float)
    coeff=np.linalg.lstsq(design,target_rgb,rcond=None)[0]
    close=np.abs(design@coeff-target_rgb).max(axis=1)<12
    if close.sum()>=18: coeff=np.linalg.lstsq(design[close],target_rgb[close],rcond=None)[0]
    plane=(coeff[0]+u[:,:,None]*coeff[1]+v[:,:,None]*coeff[2]).clip(0,255)
    # The native red-channel ink core survives the H3 render. Only its two-pixel
    # anti-aliased edge is rebuilt; remote dark pixels on the paper boundary are protected.
    inside=(np.abs(xx-x)<31)&(np.abs(yy-y)<30)
    seed=inside&(r<65)&shape
    edge=cv2.distanceTransform(np.uint8(~seed),cv2.DIST_L2,5)
    opacity=np.clip((185-r)/175,0,1)*np.clip((3.3-edge)/1.2,0,1)
    target=plane*(1-opacity[:,:,None]) + np.array([12,8,9])[None,None,:]*opacity[:,:,None]
    strength=np.ones(ink.shape,np.float32)
    strength[~shape]=0
    strength=cv2.GaussianBlur(strength,(5,5),.8)
    strength[((r<167)&(edge>3)&(r-g<36)) | (result[:,:,3]<252)]=0
    fix=strength>.005
    out=target*strength[:,:,None]+result[:,:,:3]*(1-strength[:,:,None])
    result[fix,:3]=np.clip(np.rint(out[fix]),0,255).astype(np.uint8)
    tint[fix]=1
    return result,ink,tint


def glow(frame, raw, i):
    result=frame.copy()
    territory=np.zeros(frame.shape[:2],np.uint8)
    if not 32<=i<=103:
        return result,territory,np.zeros_like(territory)
    # Detached neutral pollen only: exclude the head, insects, strongly colored
    # components, large objects, and any adjoining alpha support (including particles on hair).
    a=frame[:,:,3]
    n,labels,stats,_=cv2.connectedComponentsWithStats(np.uint8(a>=6))
    lum=raw.max(axis=2).astype(np.float32)
    for j in range(1,n):
        x,y,w,h,area=stats[j]
        if not (12<=area<=1350 and w<52 and h<52 and max(w,h)<2.1*min(w,h)):
            continue
        tile=labels[y:y+h,x:x+w]==j
        rgb=raw[y:y+h,x:x+w][tile].astype(np.float32)
        v=rgb.max(axis=1)
        if np.percentile(v,84)<75 or np.percentile(np.ptp(rgb,axis=1),93)>54:
            continue
        # Avoid white wing/foot components and their anatomical outlines.
        if np.any((rgb[:,2]-rgb[:,0]>24)&(v>75)) or np.mean((rgb[:,0]-rgb[:,2]>43)&(v>85))>.05:
            continue
        surrounding=labels[max(y-4,0):y+h+4,max(x-4,0):x+w+4]
        if np.any((surrounding!=j)&(surrounding!=0)):
            continue
        # Existing dark pigment is evidence of a halo only if it surrounds a warm light core.
        if np.count_nonzero((v>145)&(rgb[:,0]>=rgb[:,2]-8))<2:
            continue
        old=frame[y:y+h,x:x+w]
        core=np.count_nonzero((old[:,:,:3].max(axis=2)<94)&(old[:,:,3]>100)&tile)
        if core<4:
            continue
        territory[y:y+h,x:x+w][tile]=1
    fix=territory.astype(bool)
    # Recover glowing coverage from the co-registered native black composite.
    # The peak of each real particle stays in place and compositing to black preserves RGB.
    af=np.clip(np.rint(lum*255/224),0,255).astype(np.uint8)
    val=np.clip(np.rint(raw.astype(np.float32)*255/np.maximum(af[:,:,None],1)),0,255).astype(np.uint8)
    result[fix,:3]=val[fix]
    result[fix,3]=af[fix]
    crown=np.zeros_like(territory)
    if 32<=i<=97:
        # Hand-verified flower centers and bottom of the free corona. Keep leaves,
        # crown, hair, petal ink, butterflies and bees in their native edition.
        keys=(32,36,43,47,55,63,70,73,78,83,88,90,94,97)
        cx=np.interp(i,keys,(315,317,320,321,318,319,324,339,349,357,356,354,347,345))
        cy=np.interp(i,keys,(55,56,60,59,56,55,60,60,64,64,64,63,68,73))
        yy,xx=np.indices(a.shape)
        rr,gg,bb=raw.astype(np.int16).transpose(2,0,1)
        # Preserve both light pink petal surfaces and saturated embellishments.
        pigment=(((rr>135)&(rr-gg>=13)&(rr-bb>=8)&(rr-bb<66)&(bb-gg>=-25)) |
                 (bb-rr>8)|(gg-rr>3)|((rr-bb>29)&(rr-gg<16))|
                 ((rr-gg>45)&(gg-bb>12))|((bb-gg>22)&(rr-gg>12)))
        away=cv2.distanceTransform(np.uint8(~pigment),cv2.DIST_L2,5)
        inner=cv2.distanceTransform(np.uint8(a>=20),cv2.DIST_L2,5)
        radial=np.hypot((xx-cx)/62,(yy-cy)/45)
        top=np.clip((cy+15-yy)/4,0,1)
        mix=np.clip((1-radial)*12,0,1)*top*np.clip((away-.5)/2.7,0,1)*np.clip((11-inner)/4,0,1)
        # When a wing crosses in front of the bloom, protect its dark contour
        # as well as colored pixels. Reuse the native wing silhouette.
        insect=(((rr-gg>35)&(gg-bb>17)&(bb<124))|((bb-rr>9)&(bb-gg>14)))
        ink_objects=np.uint8(insect & (np.abs(xx-cx)<92) & (np.abs(yy-cy)<65))
        cont,_=cv2.findContours(ink_objects,cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_SIMPLE)
        wing=np.zeros_like(crown)
        for obj in cont:
            if cv2.contourArea(obj)>=22:
                cv2.fillConvexPoly(wing,cv2.convexHull(obj),1)
        distance=cv2.distanceTransform(1-wing,cv2.DIST_L2,5)
        mix*=np.clip((distance-6)/2,0,1)
        mix*=min(1.,(i-31)/5,(98-i)/5)
        old_alpha=a.astype(np.float32)
        prem=frame[:,:,:3].astype(np.float32)*old_alpha[:,:,None]/255
        # Recover a neutral translucent rim. Both RGB and alpha are changed so
        # the old composition on black remains within integer rounding.
        desired=np.maximum(.18*old_alpha,prem.max(axis=2)*255/205)
        alpha2=np.rint(old_alpha+mix*(np.minimum(old_alpha,desired)-old_alpha)).astype(np.uint8)
        ring=(alpha2<a)&(a>=8)
        if ring.any():
            result[ring,3]=alpha2[ring]
            result[ring,:3]=np.clip(np.rint(prem[ring]*255/np.maximum(1,alpha2[ring,None])),0,255)
            crown[ring]=1
    return result,territory,crown


def composite(frame,background):
    a=frame[:,:,3:].astype(np.uint16)
    return ((frame[:,:,:3].astype(np.uint16)*a + np.array(background,np.uint16)*(255-a)+127)//255).astype(np.uint8)


def text_bar(size, font, left, right):
    im=Image.new("RGB",(size*2,36),(245,242,233))
    d=ImageDraw.Draw(im)
    for x,label in ((9,left),(size+9,right)):
        d.text((x,3),label,fill=(42,47,52),font=font)
    return np.array(im)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--catalog",type=Path,required=True)
    p.add_argument("--h3-rgb",type=Path,required=True,help="h3 directory of numbered original raw H3 output folders")
    p.add_argument("--out",type=Path,required=True)
    p.add_argument("--ffmpeg",default="ffmpeg")
    p.add_argument("--font",type=Path,required=True)
    p.add_argument("--ids",nargs="+",choices=("16","29"),default=["16","29"])
    args=p.parse_args()
    c=json.loads(args.catalog.read_bytes())
    edge_rules=json.loads((HERE/"edge-rules.json").read_bytes())
    args.out.mkdir(parents=True,exist_ok=True)
    for ident in args.ids:
        clip=next(cc for cc in c["actions"] if cc["id"]==ident)
        if atlas_digest(clip)!=SOURCE[ident][0]:
            raise ValueError("Trial annotations are bound to a different atlas")
        n=clip["length"]
        files=sorted(next(args.h3_rgb.glob(ident+"-*")).glob("frame_*.png"))
        if n!=130 or len(files)!=120:
            raise ValueError("Trial expects the original timing of these two clips")
        dest=args.out/ident
        dest.mkdir(parents=True,exist_ok=True)
        (dest/"rgba").mkdir(exist_ok=True)
        for folder in ("mask","evidence"):
            (dest/folder).mkdir(exist_ok=True)
        rows=[]
        image_hash=hashlib.sha256()
        source_hash=hashlib.sha256()
        raw_hash=hashlib.sha256()
        frames=[]
        font=ImageFont.truetype(str(args.font),19)
        hx=(195,408) if ident=="16" else (70,570)
        bar=text_bar(hx[1]-hx[0],font,"原版","局部试修")
        vw,vh=bar.shape[1],396
        output=dest/(ident+"-修前修后.mp4")
        ff=[args.ffmpeg,"-y","-v","error","-f","rawvideo","-pixel_format","rgb24","-video_size",f"{vw}x{vh}","-framerate","24","-i","-","-c:v","libx264","-crf","14","-preset","veryfast","-pix_fmt","yuv420p","-movflags","+faststart",str(output)]
        with subprocess.Popen(ff,stdin=subprocess.PIPE) as enc:
            for i,img in iter_frames(clip,args.catalog.parent,c):
                frame=np.asarray(img)
                raw=np.array(Image.open(files[min(max(i-5,0),119)]).convert("RGB"))
                curr,one,two=(paper if ident=="16" else glow)(frame,raw,i)
                area=(one|two).astype(bool)
                change=np.any(curr!=frame,axis=2)
                if (change&~area).any():
                    raise ValueError("An edit occurred outside the specified region")
                source_hash.update(frame)
                raw_hash.update(raw)
                image_hash.update(curr)
                Image.fromarray(curr).save(dest/"rgba"/f"{i:03d}.png")
                Image.fromarray(np.uint8(area)*255).save(dest/"mask"/f"{i:03d}.png")
                results={}
                for name, version in (("before",frame),("after",curr)):
                    subset=area if ident=="29" else one.astype(bool)
                    # Independently measurable residuals within the exact same authorized pixels.
                    results[name+"_low_alpha"]=int(np.count_nonzero(subset&(version[:,:,3]<96)))
                    results[name+"_dark_solid"]=int(np.count_nonzero(subset&(version[:,:,3]>100)&(version[:,:,:3].max(axis=2)<94)))
                    rgb=version[:,:,:3].astype(np.int16)
                    results[name+"_red"]=int(np.count_nonzero(two.astype(bool)&(rgb[:,:,0]-rgb[:,:,1]>48)&(rgb[:,:,0]-rgb[:,:,2]>50)))
                    if ident=="29":
                        image=Image.fromarray(version)
                        head_roi=image.crop((254,9,400,107))
                        results[name+"_crown_rim"]=edge_measure(head_roi,edge_rules)["rim"]["score"]
                        results[name+"_whole_rim"]=edge_measure(image,edge_rules)["rim"]["score"]
                rows.append(dict(frame=i,changed=int(change.sum()),outside_changed=int((change&~area).sum()),
                                 ink_or_glow_pixels=int(one.sum()),paper_color_or_corona_pixels=int(two.sum()),**results))
                before,after=[composite(v,(241,228,206))[:,hx[0]:hx[1]] for v in (frame,curr)]
                enc.stdin.write(np.vstack((bar,np.hstack((before,after)))).tobytes())
                wanted=(36,43,55,60,68,76,83,87,91,98) if ident=="16" else (35,42,46,47,49,63,73,78,83,90,97,99)
                if i in wanted:
                    frames.append((i,frame.copy(),curr.copy(),area.copy()))
            enc.stdin.close()
            if enc.wait(): raise RuntimeError("Encoding failed")
        if raw_hash.hexdigest()!=SOURCE[ident][1]:
            raise ValueError("H3 frames differ from the measured original raw sequence")
        subprocess.run([args.ffmpeg,"-v","error","-i",str(output),"-f","null","-"],check=True)
        with (dest/"measurements.csv").open("w",newline="",encoding="utf-8-sig") as f:
            w=csv.DictWriter(f,fieldnames=list(rows[0]));w.writeheader();w.writerows(rows)
        for i,a,b,m in frames:
            if ident=="16":
                box=(246,206,365,312)
            else:
                box=(257,7,395,105)
            x,y,X,Y=box
            ims=[]
            for bg in ((244,240,232),(39,49,67)):
                ims.append(np.hstack([composite(v,bg)[y:Y,x:X] for v in (a,b)]))
            Image.fromarray(np.vstack(ims)).save(dest/"evidence"/f"F{i:03d}.png")
            if ident=="29" and i in (46,47):
                enlarged=Image.fromarray(np.vstack(ims)).resize(((X-x)*6,(Y-y)*6),Image.Resampling.NEAREST)
                panel=Image.new("RGB",(enlarged.width,enlarged.height+36),(245,242,233))
                panel.paste(enlarged,(0,36))
                areas=rows[i]
                labels=Image.fromarray(text_bar(enlarged.width//2,font,
                    f"F{i} 原版 · 黑圈 {areas['before_crown_rim']:.0f} px",
                    f"F{i} 试修 · 黑圈 {areas['after_crown_rim']:.0f} px"))
                panel.paste(labels)
                panel.save(dest/"evidence"/f"F{i:03d}-花冠三倍.png")
        if ident=="16":
            tiles=[(43,(257,243,341,311),"墨迹"),
                   (76,(248,216,340,303),"举白纸"),
                   (98,(186,192,300,300),"展开红卷轴")]
            panel=Image.new("RGB",(720,3*255),(240,236,226))
            draw=ImageDraw.Draw(panel)
            by_frame={i:(a,b) for i,a,b,_ in frames}
            for row,(i,box,subtitle) in enumerate(tiles):
                x,y,X,Y=box
                for col,data in enumerate(by_frame[i]):
                    flat=composite(data,(222,235,245))[y:Y,x:X]
                    before="原版" if col==0 else "试修"
                    draw.text((col*360+12,row*255+4),f"F{i} {before} · {subtitle}",font=font,fill=(27,38,45))
                    image=Image.fromarray(flat).resize(((X-x)*2,(Y-y)*2),Image.Resampling.NEAREST)
                    panel.paste(image,(col*360+12,row*255+32))
            panel.save(dest/"evidence"/"福字三阶段.png")
        info={"id":ident,"atlas_sha256":atlas_digest(clip),"frames":n,"fps":24,"source_rgba_sha256":source_hash.hexdigest(),
              "candidate_rgba_sha256":image_hash.hexdigest(),"h3_input_replayed_sha256":raw_hash.hexdigest(),
              "video_sha256":sha(output),"changed_frames":[r["frame"] for r in rows if r["changed"]],
              "stats":{k:sum(r[k] for r in rows) for k in rows[0] if k!="frame"}}
        (dest/"trial.json").write_text(json.dumps(info,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
        print(ident,info["stats"],flush=True)


if __name__=="__main__":
    main()
