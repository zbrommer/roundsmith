"""Render the Roundsmith app icon ("Rounds ring"): a hammer inside a ring of five rounded segments.

    python tools/make_icon.py App/Roundsmith/Assets.xcassets/AppIcon.appiconset

Writes three 1024x1024 RGB PNGs with no alpha: AppIcon-1024.png, AppIcon-1024-dark.png and
AppIcon-1024-tinted.png (shades of grey, which iOS colours). iOS rounds the corners. Needs Pillow; run by
hand, not in CI. The shapes are SVG paths on a 120 x 120 canvas.
"""
import math
import re
import sys
from pathlib import Path

from PIL import Image, ImageDraw

SIZE, SCALE = 1024, 4
UNITS = 120

# Clockwise from 12 o'clock.
RING = [
    "M66.10 9.37 A51.0 51.0 0 0 1 110.52 53.02 Q110.84 56.00 107.85 56.23 L101.87 56.70 Q98.88 56.94 98.53 53.96 "
    "A39.0 39.0 0 0 0 65.37 21.37 Q62.38 21.07 62.56 18.08 L62.93 12.09 Q63.11 9.10 66.10 9.37 Z",
    "M110.73 65.22 A51.0 51.0 0 0 1 97.22 94.87 Q95.11 96.99 93.04 94.82 L88.91 90.47 Q86.85 88.29 88.94 86.14 "
    "A39.0 39.0 0 0 0 98.72 64.69 Q98.96 61.70 101.96 61.83 L107.95 62.09 Q110.95 62.22 110.73 65.22 Z",
    "M87.87 102.71 A51.0 51.0 0 0 1 39.15 106.54 Q36.45 105.24 37.84 102.58 L40.61 97.25 Q41.99 94.59 44.70 95.88 "
    "A39.0 39.0 0 0 0 80.72 93.04 Q83.20 91.35 84.98 93.76 L88.55 98.59 Q90.34 101.00 87.87 102.71 Z",
    "M28.69 100.26 A51.0 51.0 0 0 1 10.71 73.09 Q10.02 70.17 12.96 69.57 L18.84 68.37 Q21.78 67.78 22.49 70.69 "
    "A39.0 39.0 0 0 0 35.51 90.35 Q37.91 92.14 36.21 94.61 L32.81 99.56 Q31.11 102.03 28.69 100.26 Z",
    "M9.01 61.01 A51.0 51.0 0 0 1 53.90 9.37 Q56.89 9.10 57.07 12.09 L57.44 18.08 Q57.62 21.07 54.63 21.37 "
    "A39.0 39.0 0 0 0 21.00 60.06 Q21.12 63.06 18.13 63.30 L12.15 63.77 Q9.16 64.00 9.01 61.01 Z",
]
# Handle and head, upright, with the head's middle at the origin. `place` turns them and puts them in the ring.
HAMMER = [
    "M-4 6 H4 L5 45.6 Q5 50.5 0 50.5 Q-5 50.5 -5 45.6 Z",
    "M-9 -8.5 H9 C11 -8.5 11.5 -7.2 13 -7.2 V-8.3 Q13 -10.5 15.2 -10.5 H18.3 Q20.5 -10.5 20.5 -8.3 V8.3 "
    "Q20.5 10.5 18.3 10.5 H15.2 Q13 10.5 13 8.3 V7.2 C11.5 7.2 11 8.5 9 8.5 H-9 L-23.2 3.6 Q-25 3 -25 1.2 V-1.2 "
    "Q-25 -3 -23.2 -3.6 Z",
]

COLOURS = ["#F6C759", "#FF6A2B", "#6FCDB6", "#FF6A2B", "#90B5F9"]
GREYS = ["#969696", "#E6E6E6", "#5A5A5A", "#E6E6E6", "#787878"]
# File name: ground, ring, hammer.
VERSIONS = {
    "AppIcon-1024.png": ("#15181C", COLOURS, "#F4F3F0"),
    "AppIcon-1024-dark.png": ("#000000", COLOURS, "#F4F3F0"),
    "AppIcon-1024-tinted.png": ("#000000", GREYS, "#FFFFFF"),
}


def curve(points, steps=24):
    """Points along a Bezier curve of any degree, without its start."""
    out = []
    for step in range(1, steps + 1):
        t, level = step / steps, points
        while len(level) > 1:
            level = [(a[0] * (1 - t) + b[0] * t, a[1] * (1 - t) + b[1] * t) for a, b in zip(level, level[1:])]
        out.append(level[0])
    return out


def arc(start, radius, clockwise, end, steps=90):
    """Points along the shorter circle arc between two points, without its start."""
    (x0, y0), (x1, y1) = start, end
    dx, dy = x1 - x0, y1 - y0
    chord = math.hypot(dx, dy)
    height = math.sqrt(max(radius * radius - chord * chord / 4, 0)) * (1 if clockwise else -1)
    cx, cy = (x0 + x1) / 2 - height * dy / chord, (y0 + y1) / 2 + height * dx / chord
    a0, a1 = math.atan2(y0 - cy, x0 - cx), math.atan2(y1 - cy, x1 - cx)
    if clockwise and a1 < a0:
        a1 += 2 * math.pi
    if not clockwise and a1 > a0:
        a1 -= 2 * math.pi
    angles = [a0 + (a1 - a0) * step / steps for step in range(1, steps + 1)]
    return [(cx + radius * math.cos(a), cy + radius * math.sin(a)) for a in angles]


def outline(path):
    """The points of one closed SVG path made of absolute M, L, H, V, Q, C and A commands."""
    points = []
    for command, rest in re.findall(r"([A-Z])([^A-Z]*)", path):
        n = [float(v) for v in re.findall(r"-?[\d.]+", rest)]
        if command in "ML":
            points.append((n[0], n[1]))
        elif command == "H":
            points.append((n[0], points[-1][1]))
        elif command == "V":
            points.append((points[-1][0], n[0]))
        elif command in "QC":
            points += curve([points[-1]] + list(zip(n[::2], n[1::2])))
        elif command == "A":
            if n[3]:
                raise ValueError("only the shorter arc is drawn")
            points += arc(points[-1], n[0], bool(n[4]), (n[5], n[6]))
        elif command != "Z":
            raise ValueError(f"path command {command} is not drawn")
    return points


def place(points):
    """translate(59 61.2) rotate(45) scale(1.0233) translate(-1.51 -17.45)"""
    turn = math.sqrt(0.5)
    moved = [((x - 1.51) * 1.0233, (y - 17.45) * 1.0233) for x, y in points]
    return [(59 + turn * (x - y), 61.2 + turn * (x + y)) for x, y in moved]


def draw(ground, ring, hammer):
    side = SIZE * SCALE
    image = Image.new("RGB", (side, side), ground)
    canvas = ImageDraw.Draw(image)
    shapes = [(outline(path), fill) for path, fill in zip(RING, ring, strict=True)]
    shapes += [(place(outline(path)), hammer) for path in HAMMER]
    for points, fill in shapes:
        canvas.polygon([(x * side / UNITS, y * side / UNITS) for x, y in points], fill=fill)
    return image.resize((SIZE, SIZE), Image.LANCZOS)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    folder = Path(sys.argv[1])
    for name, version in VERSIONS.items():
        icon = draw(*version)
        icon.save(folder / name, "PNG", optimize=True)
        print(name, icon.size, icon.mode)
