#!/usr/bin/env python3
"""Generate the 1024x1024 TingDu app icon (no alpha)."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

SIZE = 2048
OUT = 1024

CREAM = (255, 244, 227, 255)
PAGE_LINE = (214, 167, 124, 255)
COVER = (99, 53, 27, 255)
SHADOW = (65, 33, 15, 255)


def quad(p0, p1, p2, steps=24):
    points = []
    for i in range(steps + 1):
        t = i / steps
        x = (1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t ** 2 * p2[0]
        y = (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t ** 2 * p2[1]
        points.append((x, y))
    return points


def background():
    yy, xx = np.mgrid[0:SIZE, 0:SIZE].astype(np.float64)
    t = yy / (SIZE - 1)
    top = np.array([203.0, 124.0, 72.0])
    bottom = np.array([137.0, 72.0, 40.0])
    base = top[None, None, :] * (1 - t[..., None]) + bottom[None, None, :] * t[..., None]

    cx, cy = SIZE * 0.5, SIZE * 0.34
    glow = np.exp(-(((xx - cx) / (SIZE * 0.62)) ** 2 + ((yy - cy) / (SIZE * 0.55)) ** 2))
    base = base + glow[..., None] * np.array([34.0, 28.0, 20.0])

    # Slight corner darkening for depth.
    edge = ((np.abs(xx / (SIZE - 1) - 0.5) * 2) ** 2 + (np.abs(yy / (SIZE - 1) - 0.5) * 2) ** 2) / 2
    base = base * (1.0 - 0.10 * edge[..., None])

    base = np.clip(base, 0, 255).astype(np.uint8)
    return Image.fromarray(base, "RGB").convert("RGBA")


def main():
    image = background()
    overlay = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)

    # Audio waveform above the book.
    bar_heights = [120, 210, 310, 390, 310, 210, 120]
    bar_width = 62
    gap = 44
    total_width = len(bar_heights) * bar_width + (len(bar_heights) - 1) * gap
    start_x = (SIZE - total_width) // 2
    center_y = 560
    for i, height in enumerate(bar_heights):
        x0 = start_x + i * (bar_width + gap)
        y0 = center_y - height // 2
        draw.rounded_rectangle((x0, y0, x0 + bar_width, y0 + height), radius=bar_width // 2, fill=CREAM)

    # Book shadow.
    shadow_layer = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    shadow_draw = ImageDraw.Draw(shadow_layer)
    shadow_draw.ellipse((300, 1420, 1748, 1740), fill=(SHADOW[0], SHADOW[1], SHADOW[2], 120))
    shadow_layer = shadow_layer.filter(ImageFilter.GaussianBlur(55))
    image = Image.alpha_composite(image, shadow_layer)

    # Book cover silhouette.
    cover_points = [
        (372, 846),
        (1024, 986),
        (1676, 846),
        (1716, 1500),
        (1024, 1628),
        (332, 1500),
    ]
    draw.polygon(cover_points, fill=COVER)

    # Left page with gently bowed top and bottom edges.
    left_top = quad((416, 846), (720, 800), (1024, 956))
    left_bottom = quad((1024, 1536), (700, 1420), (380, 1476))
    left_page = left_top + left_bottom
    draw.polygon(left_page, fill=CREAM)

    # Right page.
    right_top = quad((1024, 956), (1328, 800), (1632, 846))
    right_bottom = quad((1668, 1476), (1348, 1420), (1024, 1536))
    right_page = right_top + right_bottom
    draw.polygon(right_page, fill=CREAM)

    # Page lines (4 on each side), following the page slope.
    for i in range(4):
        left_y1 = 1050 + i * 112
        left_y2 = 1082 + i * 112
        draw.line((510, left_y1, 936, left_y2), fill=PAGE_LINE, width=17)
        right_y1 = 1082 + i * 112
        right_y2 = 1050 + i * 112
        draw.line((1112, right_y1, 1538, right_y2), fill=PAGE_LINE, width=17)

    # Spine shadow.
    spine = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    spine_draw = ImageDraw.Draw(spine)
    spine_draw.line((1024, 960, 1024, 1540), fill=(150, 96, 55, 160), width=26)
    spine = spine.filter(ImageFilter.GaussianBlur(10))
    overlay = Image.alpha_composite(overlay, spine)

    image = Image.alpha_composite(image, overlay)
    image = image.convert("RGB").resize((OUT, OUT), Image.LANCZOS)

    target = Path(__file__).resolve().parent.parent / "TingDu" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon-1024.png"
    target.parent.mkdir(parents=True, exist_ok=True)
    image.save(target, "PNG")
    print(target)


if __name__ == "__main__":
    main()
