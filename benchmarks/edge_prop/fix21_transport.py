"""Freeze / replay the original movement of action 21's certified endpoint matte correction."""
import hashlib
from pathlib import Path
import sys
from types import SimpleNamespace

import numpy as np


HERE=Path(__file__).resolve().parent
sys.path.insert(0,str(HERE.parent/"dynamic_proportion"))
from flow_bridge import Motion, bridge


def sha(array):
    return hashlib.sha256(np.ascontiguousarray(array)).hexdigest()


def project(path, originals, corrected, box, comfy, weights):
    if hashlib.sha256(weights.read_bytes()).hexdigest()!="151874592c877740e5db11522f4514df569eeafb0a0fcb2696f16e9e8d317c94":
        raise ValueError("Unexpected original handoff RIFE model")
    model=Motion(comfy,weights,"cuda")
    left,top,right,bottom=box
    fields={}
    for guard,anchor in ((2,14),(127,115)):
        start,original=originals[guard],originals[anchor]
        correction=corrected[anchor]
        # Movement was chosen before the matte fix. Use the same velocities
        # and occlusion decisions for the unedited and corrected endpoint.
        flow=model.estimate(start,original)
        fixed_motion=SimpleNamespace(estimate=lambda a,b:flow)
        previous=bridge(start,original,11,fixed_motion)
        revised=bridge(start,correction,11,fixed_motion)
        for j,(before,after) in enumerate(zip(previous,revised,strict=True),1):
            idx=guard+j*(1 if guard<anchor else -1)
            published=originals[idx]
            delta=before[:,:,3].astype(int)-after[:,:,3].astype(int)
            # The contour solver can also raise opacity locally. Only carry
            # projected reductions into source-confirmed negative space.
            support=delta>0
            area=np.zeros_like(support)
            area[top:bottom,left:right]=True
            if (support & ~area).any():
                raise ValueError("Projected mask exceeded independently measured hair ROI")
            # Reject a transfer if the previous calculation differs perceptibly
            # from the published source at the pixels where edits would appear.
            alpha_error=np.abs(before[:,:,3].astype(int)-published[:,:,3].astype(int))
            rgb_before=before[:,:,:3]*(before[:,:,3:]/255)
            rgb_published=published[:,:,:3]*(published[:,:,3:]/255)
            if np.max(alpha_error[support])>1 or np.max(np.abs(rgb_before-rgb_published)[support])>1.01:
                raise ValueError(f"Original RIFE replay failed pixel verification at {idx}")
            fields[f"delta_{idx}"]=np.maximum(0,delta[top:bottom,left:right]).astype(np.uint8)
        fields[f"source_{guard}"]=sha(start)
        fields[f"source_{anchor}"]=sha(original)
        fields[f"fixed_{anchor}"]=sha(correction)
    np.savez_compressed(path,**fields)


def replay(path, originals, corrected, box):
    left,top,right,bottom=box
    masks={}
    with np.load(path,allow_pickle=False) as fields:
        for guard,anchor in ((2,14),(127,115)):
            for key,frame in ((f"source_{guard}",originals[guard]),(f"source_{anchor}",originals[anchor]),
                              (f"fixed_{anchor}",corrected[anchor])):
                if str(fields[key])!=sha(frame):
                    raise ValueError("Frozen handoff belongs to a different pose")
            for idx in range(min(guard,anchor)+1,max(guard,anchor)):
                result=originals[idx].copy()
                tile=result[top:bottom,left:right]
                delta=fields[f"delta_{idx}"]
                if delta.shape!=tile.shape[:2] or delta.dtype!=np.uint8:
                    raise ValueError("Invalid projected delta geometry")
                old=tile[:,:,3].astype(int)
                premul=tile[:,:,:3]*(old[:,:,None]/255)
                new=np.maximum(old-delta,np.ceil(premul.max(2))).astype(np.uint8)
                changed=new<old
                tile[:,:,3][changed]=new[changed]
                rgb=np.rint(premul[changed]*255 / np.maximum(1,new[changed,None]))
                tile[:,:,:3][changed]=np.clip(rgb,0,255).astype(np.uint8)
                corrected[idx]=result
                mask=np.zeros(result.shape[:2],bool)
                mask[top:bottom,left:right]=delta>0
                masks[idx]=mask
    return masks
