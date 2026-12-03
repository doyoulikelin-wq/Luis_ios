"""Local, native-pixel alpha, rim and grid measurements; alerts require visual attribution."""
import cv2
import numpy as np


def composite(rgba, matte):
    alpha = rgba[..., 3:4].astype(np.uint16)
    return ((rgba[..., :3].astype(np.uint16) * alpha + np.asarray(matte, np.uint16) * (255-alpha) + 127) // 255).astype(np.uint8)


def components(mask, cfg, origin, weighted=None):
    n, labels, stats, _ = cv2.connectedComponentsWithStats(mask.astype(np.uint8), connectivity=8)
    best = {"score":0, "area":0, "box":None, "radius":0}
    for k in np.flatnonzero(stats[1:,4] >= cfg["search_area"]) + 1:
        x,y,w,h,area = map(int,stats[k])
        part = labels[y:y+h,x:x+w] == k
        thickness = cv2.distanceTransform(np.pad(part.astype(np.uint8),1),cv2.DIST_L2,5)
        radius = float(thickness.max())
        if radius < cfg["min_radius"]:
            continue
        score = float(area) if weighted is None else float(weighted[y:y+h,x:x+w][part].sum()) / 255
        if score > best["score"]:
            best = dict(score=round(score,2), area=area, box=[x+origin[0], y+origin[1], w, h],
                        radius=round(radius,2))
    return best


def grid_axis(image, allowed, period):
    # A true repeated block lattice should contribute at three or more distinct
    # boundaries in the tile. A single strong horizontal stroke cannot do this.
    rows,cols = image.shape
    values = np.abs(np.diff(image.astype(np.int16),axis=1,prepend=image[:,:1])).astype(np.float32)
    allowed = allowed.copy()
    allowed[:,0] = False
    partial = (values * allowed).reshape(rows//32,32,cols//32,32).sum(axis=1)
    counts = allowed.reshape(rows//32,32,cols//32,32).sum(axis=1)
    line = partial / np.maximum(counts,1)
    dims = (*line.shape[:2],32//period,period)
    line = line.reshape(dims)
    valid = counts.reshape(dims)>=4
    # Require three separate grid lines that have enough observable edge pixels.
    count = valid.sum(axis=2)
    phase = np.where(count>=3,(line*valid).sum(axis=2)/np.maximum(count,1),0)
    background = (partial.sum(axis=2)/np.maximum(counts.sum(axis=2),1))[...,None]
    eligible = ((line>=15)&valid).sum(axis=2)>=3
    score = np.where(eligible,phase-background,0)
    phase_idx = score.argmax(axis=2)
    strongest = np.max(score,axis=2)
    return strongest, phase_idx


def grid(image, border, origin, cfg):
    h,w=image.shape
    hb,wb=(h+31)//32*32,(w+31)//32*32
    im=cv2.copyMakeBorder(image,0,hb-h,0,wb-w,cv2.BORDER_REPLICATE)
    support=np.pad(border,((0,hb-h),(0,wb-w)))
    best=dict(score=0,box=None,period=0,phase_xy=None)
    for period in cfg["periods"]:
        x,xphase=grid_axis(im,support,period)
        y,yphase=grid_axis(im.T,support.T,period)
        strength=np.minimum(x,y.T)
        row,col=np.unravel_index(int(strength.argmax()),strength.shape)
        score=float(strength[row,col])
        if score>best["score"]:
            best=dict(score=round(score,2),box=[origin[0]+int(col)*32,origin[1]+int(row)*32,
                    min(32,w-int(col)*32),min(32,h-int(row)*32)],period=period,
                    phase_xy=[(origin[0]+int(xphase[row,col]))%period,(origin[1]+int(yphase[col,row]))%period])
    return best


def measure(image, rules):
    bbox=image.getchannel("A").getbbox()
    if not bbox:
        return {k:dict(score=0,box=None) for k in ("shadow","rim","grid")}
    # Crop to native 32-pixel tile coordinates; camera/character motion cannot
    # move the grid used by the detector. Padding preserves outermost pixels.
    x,y=max(0,(bbox[0]-8)//32*32),max(0,(bbox[1]-8)//32*32)
    right,bottom=min(image.width,bbox[2]+8),min(image.height,bbox[3]+8)
    rgba=np.asarray(image.crop((x,y,right,bottom)))
    alpha=np.ascontiguousarray(rgba[...,3])
    rgb=np.ascontiguousarray(rgba[...,:3])
    high=rgb.max(axis=2)
    span=high-rgb.min(axis=2)
    lum=cv2.cvtColor(rgb,cv2.COLOR_RGB2GRAY)
    opaque=alpha>=rules["opaque"]
    dist=cv2.distanceTransform((~opaque).astype(np.uint8),cv2.DIST_L2,5)
    shape=(alpha>=rules["visible"])
    distance_in=cv2.distanceTransform(shape.astype(np.uint8),cv2.DIST_L2,5)
    shade=rules["shadow"]
    # 8-bit darkening on a white matte; include true near-black spill.
    darkening=(255-lum.astype(np.uint16))*alpha.astype(np.uint16)/255
    haze=(alpha>=shade["alpha"][0]) & (alpha<=shade["alpha"][1]) & (span<=shade["chroma"]) & (lum<=shade["luma"])
    haze &= (dist>=shade["min_distance"]) & (darkening>=shade["min_white_loss"])
    rim=rules["rim"]
    bright=(lum>=rim["bright_luma"]) & (alpha>=rim["bright_alpha"])
    near=cv2.dilate(bright.astype(np.uint8),cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(13,13))).astype(bool)
    ink=(lum<=rim["luma"]) & (span<=rim["chroma"]) & (alpha>=rim["alpha"]) & near
    ink &= distance_in<=rim["outer_band"]
    light=composite(rgba,[240,232,215])
    printed=cv2.cvtColor(light,cv2.COLOR_RGB2GRAY)
    band=(distance_in<=9)&(dist<=4)
    return dict(shadow=components(haze,shade,(x,y),darkening),
                rim=components(ink,rim,(x,y)),grid=grid(printed,band,(x,y),rules["grid"]))
