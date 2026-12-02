"""Measure the DPSK character on its flat-background 640 × 360 release preview."""

import math

import cv2
import numpy as np


def _components(mask):
    count, labels, stats, centers = cv2.connectedComponentsWithStats(mask.astype(np.uint8))
    return [(stats[i], centers[i], i) for i in range(1, count)], labels


def _cross_section(mask, rows, min_width, center=None):
    """Median edge positions across the band, with inclusive pixel endpoints."""
    edges = []
    for y in rows:
        row = mask[round(y)]
        if center is None:
            pixels = np.flatnonzero(row)
            if not pixels.size:
                continue
            left, right = pixels[0], pixels[-1]
        else:
            if not row[center]:
                continue
            left_gaps = np.flatnonzero(~row[:center])
            right_gaps = np.flatnonzero(~row[center:])
            if not left_gaps.size or not right_gaps.size:
                continue
            left, right = left_gaps[-1] + 1, center + right_gaps[0] - 1
        if min_width <= right - left + 1 <= 200:
            edges.append((left, right))
    return np.median(edges, axis=0) if len(edges) >= 3 else None


def extract(frame):
    """Return distances in pixels and landmarks in original canvas coordinates.

    The input is one uint8 BGR frame. The crown center and lower edge of the
    visible facial skin establish a vertical axis. At 40% and 93% of its
    height we measure the upper head and lower cheek widths. The horizontal
    distance between the two iris color centroids is auxiliary. Closed eyes,
    tilted/turned faces and ambiguous detections are excluded by the good
    flag. A missing crown or incomplete face returns None.
    """
    if frame.shape != (360, 640, 3) or frame.dtype != np.uint8:
        raise ValueError("Expected a 640 × 360 uint8 BGR preview frame")

    left_margin = 130
    image = frame[:300, left_margin:515].astype(np.int16)
    blue, green, red = cv2.split(image)
    y, x = np.ogrid[:image.shape[0], :image.shape[1]]

    gold = ((red > 155) & (red - green > 12) & (green - blue > 18) & (blue < 190)
            & (y >= 35) & (y <= 148) & (x > 76) & (x < 291))
    blobs, _ = _components(gold)
    crowns = [(s, c) for s, c, _ in blobs
              if 45 < s[cv2.CC_STAT_AREA] < 1600 and s[cv2.CC_STAT_WIDTH] < 75 and s[cv2.CC_STAT_HEIGHT] < 36]
    if not crowns:
        return None

    # The central lotus petal anchors the search. Neighboring gold petals
    # contribute to the center even when dark outlines split the components.
    _, (petal_x, petal_y) = min(
        crowns, key=lambda part: (-part[0][cv2.CC_STAT_AREA]
                                  + .11 * (part[1][0] - 188) ** 2 + .14 * (part[1][1] - 88) ** 2)
    )
    ys, xs = np.where(gold & (abs(x - petal_x) < 29) & (abs(y - petal_y) < 11))
    if xs.size < 90:
        return None
    crown_x, crown_y = xs.mean(), ys.mean()

    skin = ((red > 190) & (green > 145) & (red - blue > 13) & (red - green > 3) & (red - blue < 85)
            & (abs(x - crown_x) < 61) & (y > crown_y + 55) & (y < crown_y + 171))
    blobs, labels = _components(skin)
    faces = [(s[cv2.CC_STAT_AREA], index) for s, c, index in blobs
             if 370 < s[cv2.CC_STAT_AREA] < 4500 and 34 < s[cv2.CC_STAT_WIDTH] < 127
             and 10 < s[cv2.CC_STAT_HEIGHT] < 94 and abs(c[0] - crown_x) < 35]
    if not faces:
        return None
    _, index = max(faces, key=lambda part: part[0])
    face = labels == index
    ys, xs = np.where(face)
    chin_y = float(np.quantile(ys, .986))
    chin_x = float(np.median(xs[ys > chin_y - 3]))
    height = chin_y - crown_y
    if not 74 < height < 160:
        return None

    def band(fraction):
        return np.linspace(crown_y + (fraction - .025) * height, crown_y + (fraction + .025) * height, 7)

    foreground = np.max(abs(image - image[0, 0]), axis=2) > 42
    head = _cross_section(foreground, band(.40), 62, round(crown_x))
    cheeks = _cross_section(face, band(.93), 18)
    if head is None or cheeks is None:
        return None
    width = float(head[1] - head[0] + 1)
    cheek_width = float(cheeks[1] - cheeks[0] + 1)
    head_offset = (.5 * (head[0] + head[1]) - crown_x) / width
    chin_offset = (chin_x - crown_x) / width

    cyan = ((blue - red > 36) & (green - red > 19) & (blue - green > 10) & (green > 90)
            & (abs(x - crown_x) < .36 * height) & (y > crown_y + .70 * height) & (y < crown_y + .90 * height))
    blobs, _ = _components(cyan)
    eyes = []
    for side in (-1, 1):
        candidates = [(s[cv2.CC_STAT_AREA], c) for s, c, _ in blobs
                      if 25 < s[cv2.CC_STAT_AREA] < 240 and s[cv2.CC_STAT_WIDTH] >= 5 and s[cv2.CC_STAT_HEIGHT] >= 4
                      and .075 * height < side * (c[0] - crown_x) < .34 * height
                      and abs(c[1] - (crown_y + .814 * height)) < .10 * height]
        if candidates:
            eyes.append(max(candidates, key=lambda part: part[0])[1])

    eye_width = roll = eye_offset = None
    if len(eyes) == 2:
        left_eye, right_eye = eyes
        eye_width = right_eye[0] - left_eye[0]
        roll = math.degrees(math.atan2(right_eye[1] - left_eye[1], eye_width))
        eye_offset = (.5 * (left_eye[0] + right_eye[0]) - crown_x) / width
    good = (eye_width is not None and abs(roll) < 6 and abs(eye_offset) < .060
            and abs(chin_offset) < .087 and abs(head_offset) < .07
            and 77 < width < 172 and 85 < height < 150 and .25 < eye_width / width < .53)

    def canvas(point):
        return [round(float(point[0]) + left_margin, 1), round(float(point[1]), 1)]

    return {
        "h": float(np.round(height, 2)), "w": width, "cheek": cheek_width,
        "eye": float(np.round(eye_width, 2)) if eye_width is not None else None, "good": bool(good),
        "roll": round(roll, 2) if roll is not None else None,
        "eye_off": float(np.round(eye_offset, 3)) if eye_offset is not None else None,
        "chin_off": float(np.round(chin_offset, 3)), "head_off": float(np.round(head_offset, 3)),
        "crown": canvas((crown_x, crown_y)), "chin": canvas((chin_x, chin_y)),
        "cap": [canvas((edge, crown_y + .40 * height)) for edge in head],
        "cheeks": [canvas((edge, crown_y + .93 * height)) for edge in cheeks],
        "eyes": [canvas(point) for point in eyes],
    }
