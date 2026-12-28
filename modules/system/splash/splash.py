"""Pictures for the boot animation.

splash.py shapes OUT          the moving shape as grey masks, done once at build
splash.py colour SHAPES CONF OUT
                              the same pictures in the colours of the theme CONF
                              (written by rice-apply), done on every new theme

CONF comes from a normal user while this runs as root, so nothing is taken from
it but #rrggbb values.
"""

import os
import re
import sys

from PIL import Image, ImageDraw

SIZE = 240
STEPS = 4  # shapes in the loop
FRAMES = 26  # per step, at plymouth's 50 frames a second
DEFAULT = {"Background": "#0f1115", "Foreground": "#e3e6ec", "Accent": "#8aa7f0", "Field": "#1d2029"}


def shapes(out):
    import numpy as np

    axis = (np.arange(SIZE) + 0.5) / SIZE * 2 - 1
    x, y = np.meshgrid(axis, axis)
    angle, distance = np.arctan2(y, x), np.hypot(x, y)

    def rounded(a, wide, high, power):
        return (np.abs(np.cos(a) / wide) ** power + np.abs(np.sin(a) / high) ** power) ** (-1 / power)

    outline = [
        lambda a: 0.76 + 0.045 * np.cos(8 * a),  # scallop
        lambda a: rounded(a, 0.72, 0.72, 4.5),  # soft square
        lambda a: 0.74 + 0.11 * np.cos(4 * a),  # clover
        lambda a: rounded(a, 0.92, 0.54, 3),  # pill
    ]
    for step in range(STEPS):
        for frame in range(FRAMES):
            # quick away, a little too far, then settle
            t = (frame / FRAMES) ** 1.35 - 1
            moved = 1 + 2.3 * t**3 + 1.3 * t**2
            a = angle - (step + moved) * np.pi / 2
            edge = (1 - moved) * outline[step](a) + moved * outline[(step + 1) % STEPS](a)
            mask = np.clip((edge - distance) * SIZE / 2 + 0.5, 0, 1)
            Image.fromarray((mask * 255).astype("uint8")).save(f"{out}/shape-{step * FRAMES + frame}.png")


def colour(source, conf, out):
    palette = dict(DEFAULT)
    try:
        with open(conf, encoding="utf-8", errors="replace") as f:
            for name, value in re.findall(r'^(\w+)="(#[0-9a-fA-F]{6})"$', f.read(20000), re.M):
                if name in palette:
                    palette[name] = value
    except OSError:
        pass

    Image.new("RGB", (8, 8), palette["Background"]).save(f"{out}/background.png")
    for index in range(STEPS * FRAMES):
        mask = Image.open(f"{source}/shape-{index}.png")
        picture = Image.new("RGB", mask.size, palette["Accent"])
        picture.putalpha(mask)
        picture.save(f"{out}/shape-{index}.png", compress_level=1)

    # for disks that ask for a password while starting
    for name, fill, (width, height) in (("field", "Field", (320, 58)), ("dot", "Foreground", (12, 12))):
        mask = Image.new("L", (width * 4, height * 4))
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, width * 4 - 1, height * 4 - 1), height * 2, fill=255)
        picture = Image.new("RGB", (width, height), palette[fill])
        picture.putalpha(mask.resize((width, height), Image.LANCZOS))
        picture.save(f"{out}/{name}.png")


os.makedirs(sys.argv[-1], exist_ok=True)
if sys.argv[1] == "shapes":
    shapes(sys.argv[2])
else:
    colour(*sys.argv[2:5])
