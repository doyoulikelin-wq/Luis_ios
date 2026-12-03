"""Transport RGBA drawings between two native poses with one moving outline."""
import sys

import cv2
import numpy as np


class Motion:
    def __init__(self, comfy, weights, device):
        import torch
        from safetensors.torch import load_file

        sys.path.insert(0, str(comfy))
        from comfy_extras.frame_interpolation_models.ifnet import IFNet, detect_rife_config

        parameters = load_file(str(weights), device="cpu")
        head, channels = detect_rife_config(parameters)
        self.device = device
        self.dtype = torch.float16 if device == "cuda" else torch.float32
        self.model = IFNet(head_ch=head, channels=channels, operations=torch.nn)
        self.model.load_state_dict(parameters)
        self.model.eval().to(device=device, dtype=self.dtype)
        if device == "cpu":
            torch.set_num_threads(3)

    def estimate(self, left, right):
        import torch
        import torch.nn.functional as F

        h, w = left.shape[:2]
        def tensor(rgba):
            unit = rgba.astype(np.float32) / 255
            rgb = unit[..., :3] * unit[..., 3:] + .8 * (1 - unit[..., 3:])
            data = torch.from_numpy(rgb).permute(2, 0, 1)[None].to(self.device, self.dtype)
            return F.pad(data, (0, -w % 64, 0, -h % 64), mode="replicate")

        a, b = tensor(left), tensor(right)
        model = self.model
        with torch.inference_mode():
            model._build_warp_grids(a.shape[2], a.shape[3], a.device)
            fa, fb = model.encode(a), model.encode(b)
            t = torch.full_like(a[:, :1], .5)
            flow = mask = feat = None
            for i, block in enumerate(model.blocks):
                if flow is None:
                    flow, mask, feat = block(torch.cat((a, b, fa, fb, t), 1), None, scale=model.scale_list[i])
                else:
                    u, v = flow[:, :2], flow[:, 2:]
                    inputs = torch.cat((model.warp(a, u), model.warp(b, v), model.warp(fa, u),
                                        model.warp(fb, v), t, mask, feat), 1)
                    increment, mask, feat = block(inputs, flow, scale=model.scale_list[i])
                    flow = flow + increment
        vectors = flow[0, :, :h, :w].float().permute(1, 2, 0).contiguous().cpu().numpy()
        return vectors[..., :2], vectors[..., 2:], mask[0, 0, :h, :w].float().cpu().numpy()


def layers(rgba):
    raw = rgba.astype(np.float32) / 255
    alpha = raw[..., 3:]
    mask = (alpha[..., 0] >= .5).astype(np.uint8)
    inside = cv2.distanceTransform(mask, cv2.DIST_L2, 5)
    outside = cv2.distanceTransform(1 - mask, cv2.DIST_L2, 5)
    distance = np.clip(np.where(mask, inside - .5, .5 - outside), -7, 7)
    return np.concatenate((raw[..., :3] * alpha, alpha), axis=2), distance


def remap(pixels, coords):
    return cv2.remap(pixels, coords, None, cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)


def bridge(left, right, count, motion):
    if count <= 0:
        return []
    u, v, occlusion = motion.estimate(left, right)
    y, x = np.indices(left.shape[:2], dtype=np.float32)
    grid = np.stack((x, y), axis=-1)
    color_a, distance_a = layers(left)
    color_b, distance_b = layers(right)
    result = []
    for i in range(1, count + 1):
        t = i / (count + 1)
        offset = (1-t)*u + t*v
        mid = grid - offset
        for _ in range(4):
            mid = grid - remap(offset, mid)
        delta = remap(v-u, mid)
        map_a, map_b = grid - t*delta, grid + (1-t)*delta
        ca, cb = remap(color_a, map_a), remap(color_b, map_b)
        a, b = ca[..., 3], cb[..., 3]
        agreement = np.clip(1-2*np.abs(a-b), 0, 1)
        contour = np.clip((1-t)*remap(distance_a, map_a) + t*remap(distance_b, map_b) + .5, 0, 1)
        alpha = agreement*(a*(1-t) + b*t) + (1-agreement)*contour
        rgb_a = ca[..., :3] / np.maximum(a[..., None], 1e-6)
        rgb_b = cb[..., :3] / np.maximum(b[..., None], 1e-6)
        contrast = np.max(np.abs(rgb_a-rgb_b), axis=2)*np.minimum(a, b)
        uncertainty = np.clip((cv2.GaussianBlur(contrast, (0, 0), 1.2)-.05)/.23, 0, 1)
        switch = .5 + .2*np.tanh(remap(occlusion, mid)*.26)
        p = np.clip((t-switch)/.22+.5, 0, 1)
        mix = (1-uncertainty)*t + uncertainty*p**3*(10+p*(-15+6*p))
        rgb = ca[..., :3]*(1-mix[..., None]) + cb[..., :3]*mix[..., None]
        rgb /= np.maximum(((1-mix)*a + mix*b)[..., None], 1e-6)
        rgba = np.rint(np.clip(np.dstack((rgb, alpha)), 0, 1)*255).astype(np.uint8)
        rgba[rgba[..., 3] == 0] = 0
        result.append(rgba)
    return result
