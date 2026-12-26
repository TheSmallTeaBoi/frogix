"""
Generate a colorscheme in OKLCH, and the interface colours that go with it.

pywal gives every app the same 16 terminal colours, so a desktop themed from
them has no colour for a raised card, an error or text on a button: apps reuse
color0 (always the background) and color1 for all of it. This file adds roles,
named colours with one job each, next to `background` in pywal's palette.
Templates use them like any other colour, e.g. {raised} or {accent.strip}.

  surfaces   sunken < background < line (current line) < raised < overlay
  edges      border, selection
  text       foreground, subtle (secondary), faint (comments, placeholders)
  accents    accent, accent_soft (tinted text), second, third, second_bg
  meaning    error, warning, success, info
  on_<role>  text placed on top of that role

with_roles() derives them from any backend's palette. The backend in this file
only takes hues from the image and sets lightness itself:

  color0       background, equally dark for every wallpaper; only the hue moves
  color1-6     red, green, yellow, blue, magenta, cyan, leaning towards the image
  color7,15    text
  color8       secondary text
  color9-14    their own brighter hues: coral, lime, gold, periwinkle, pink, mint

Installed into pywal16 by pywal.nix.
"""

import numpy as np
from PIL import Image

BINS = 72
# smallest OKLab distance between two accents that still reads as two colours
APART = 0.06

RED, YELLOW, GREEN, BLUE = 25.0, 85.0, 148.0, 255.0
# hue, and how far the bright variant turns away from it
ANSI = ((RED, 20), (GREEN, -24), (YELLOW, 12), (BLUE, 24), (332.0, 20), (205.0, -28))

# Lightness steps are relative to the background.
DARK = {"bg": 0.195, "bg_chroma": 0.012, "fg": 0.93,
        "sunken": -0.03, "line": 0.03, "raised": 0.045, "overlay": 0.08,
        "border": 0.14, "selection": 0.13, "tint": 0.052, "on_tint": 0.93,
        "accent": (0.68, 0.81), "ansi": (0.67, 0.78), "bright": 0.10,
        "subtle": 0.72, "faint": 0.62}
LIGHT = {"bg": 0.96, "bg_chroma": 0.006, "fg": 0.27,
         "sunken": -0.025, "line": -0.025, "raised": 0.022, "overlay": 0.035,
         "border": -0.11, "selection": -0.085, "tint": 0.042, "on_tint": 0.30,
         "accent": (0.50, 0.56), "ansi": (0.52, 0.56), "bright": -0.11,
         "subtle": 0.50, "faint": 0.58}


class Palette(list):
    """pywal's list of 16 colours, carrying the roles along."""
    roles = {}


def to_oklab(rgb):
    """sRGB (0-1, last axis) to OKLab."""
    lin = np.where(rgb <= 0.04045, rgb / 12.92, ((rgb + 0.055) / 1.055) ** 2.4)
    lms = np.cbrt(lin @ np.array([
        [0.4122214708, 0.2119034982, 0.0883024619],
        [0.5363325363, 0.6806995451, 0.2817188376],
        [0.0514459929, 0.1073969566, 0.6299787005]]))
    return lms @ np.array([
        [0.2104542553, 1.9779984951, 0.0259040371],
        [0.7936177850, -2.4285922050, 0.7827717662],
        [-0.0040720468, 0.4505937099, -0.8086757660]])


def linear_rgb(light, chroma, hue):
    """OKLCH to linear sRGB; out-of-gamut colours leave the 0-1 range."""
    a = chroma * np.cos(np.radians(hue))
    b = chroma * np.sin(np.radians(hue))
    l = (light + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m = (light - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s = (light - 0.0894841775 * a - 1.2914855480 * b) ** 3
    return np.array([
        4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s])


def fit(light, chroma, hue):
    """Give up chroma until an OKLCH colour fits in sRGB."""
    while chroma > 0:
        rgb = linear_rgb(light, chroma, hue)
        if rgb.min() >= -1e-4 and rgb.max() <= 1 + 1e-4:
            break
        chroma = max(0.0, chroma - 0.004)
    return (light, chroma, hue)


def luminance(lch):
    rgb = np.clip(linear_rgb(*fit(*lch)), 0, 1)
    return float(rgb @ np.array([0.2126, 0.7152, 0.0722]))


def contrast(one, two):
    one, two = luminance(one), luminance(two)
    return (max(one, two) + 0.05) / (min(one, two) + 0.05)


def to_hex(lch):
    lin = np.clip(linear_rgb(*fit(*lch)), 0, 1)
    rgb = np.where(lin <= 0.0031308, lin * 12.92, 1.055 * lin ** (1 / 2.4) - 0.055)
    return "#%02x%02x%02x" % tuple(int(round(float(c) * 255)) for c in rgb)


def readable(lch, bg, floor):
    """Move lightness away from the background until the contrast is met."""
    light, chroma, hue = lch
    step = 0.01 if bg[0] < 0.5 else -0.01
    while contrast((light, chroma, hue), bg) < floor and 0.02 < light < 0.98:
        light += step
    return (light, chroma, hue)


def hue_gap(one, two):
    return abs((one - two + 180) % 360 - 180)


def towards(hue, target, limit):
    """Rotate hue towards target, by at most limit degrees."""
    gap = (target - hue + 180) % 360 - 180
    return (hue + float(np.clip(gap / 2, -limit, limit))) % 360


def distance(one, two):
    """OKLab distance between two OKLCH colours."""
    (l1, c1, h1), (l2, c2, h2) = one, two
    across = c1 * c1 + c2 * c2 - 2 * c1 * c2 * np.cos(np.radians(h1 - h2))
    return float(np.sqrt((l1 - l2) ** 2 + max(0.0, across)))


def load(img):
    with Image.open(img) as im:
        im.draft("RGB", (400, 400))
        im = im.convert("RGBA")
        im.thumbnail((200, 200), Image.Resampling.BOX)
        flat = Image.new("RGBA", im.size, (0, 0, 0, 255))
        flat.alpha_composite(im)
        return np.asarray(flat.convert("RGB"), dtype=float).reshape(-1, 3) / 255


def image_hues(chroma, hue, light):
    """The image's distinct hues as (score, hue, chroma), best first."""
    # near-black and near-white pixels have a hue on paper but no visible colour
    seen = np.clip((light - 0.15) / 0.2, 0, 1) * np.clip((1.0 - light) / 0.08, 0, 1)
    weight = np.clip(chroma - 0.025, 0, None) * seen
    if weight.sum() / len(weight) < 0.0008:
        return []

    index = (hue / (360 / BINS)).astype(int) % BINS
    mass = np.bincount(index, weight, BINS)
    offsets = np.arange(BINS)
    offsets = np.minimum(offsets, BINS - offsets) * (360 / BINS)
    kernel = np.exp(-0.5 * (offsets / 9.0) ** 2)
    smooth = np.array([(mass * np.roll(kernel, i)).sum() for i in range(BINS)])
    smooth /= smooth.sum()

    found = []
    for i in range(BINS):
        if smooth[i] < smooth[i - 1] or smooth[i] <= smooth[(i + 1) % BINS]:
            continue
        centre = (i + 0.5) * (360 / BINS)
        near = (np.abs((hue - centre + 180) % 360 - 180) < 16) & (weight > 0)
        if near.sum() < 12:
            continue
        w = weight[near]
        offset = (hue[near] - centre + 180) % 360 - 180
        vivid = float(np.percentile(chroma[near], 85))
        # a tiny spot only counts when it is colourful, or it is likely noise
        if smooth[i] < (0.0002 if vivid >= 0.08 else 0.0008):
            continue
        # area counts, but with a square root: a small vivid subject should
        # beat a large dull backdrop
        score = float(smooth[i]) ** 0.5 * vivid
        found.append((score, float(centre + (offset * w).sum() / w.sum()) % 360, vivid))
    found.sort(reverse=True)

    distinct = []
    for item in found:
        if all(hue_gap(item[1], kept[1]) >= 25 for kept in distinct):
            distinct.append(item)
    return distinct


def pick_accents(hues, tint):
    """The two (chroma, hue) pairs that carry the image's character."""
    if not hues:  # greyscale: a hint of the image's own tint
        return (0.035, tint), (0.06, (tint + 60) % 360)
    main = (float(np.clip(hues[0][2], 0.10, 0.20)), hues[0][1])
    # a lit window in a blue night is worth more than a second blue
    far = [x for x in hues[1:] if hue_gap(x[1], main[1]) >= 45]
    if far:
        best = max(far, key=lambda x: x[0] * hue_gap(x[1], main[1]))
        return main, (float(np.clip(best[2], 0.08, 0.15)), best[1])
    # turn towards the warm side, which rarely clashes with the main accent
    warm = hue_gap(main[1] + 50, 60) < hue_gap(main[1] - 50, 60)
    return main, (0.09, (main[1] + (50 if warm else -50)) % 360)


def lift(span, hue):
    """Yellow and green need light to look clean, red and blue need depth."""
    low, high = span
    return low + (high - low) * ((1 + np.cos(np.radians(hue - 125))) / 2) ** 2


def place(colour, placed, bg, floor, reach):
    """Turn a colour by up to reach degrees so it is unlike those in placed."""
    light, chroma, hue = colour
    # nearest first; a small hue turn is less visible than a lightness jump
    moves = sorted(((turn, shift) for turn in range(-reach, reach + 1, 4)
                    for shift in (0.0, 0.04, -0.04, 0.08, -0.08)),
                   key=lambda m: abs(m[0]) + abs(m[1]) * 500)
    best, best_gap = None, -1.0
    for turn, shift in moves:
        moved = fit(*readable((light + shift, chroma, (hue + turn) % 360), bg, floor))
        gap = min((distance(moved, p) for p in placed), default=1.0)
        if gap > best_gap:
            best, best_gap = moved, gap
        if gap >= APART:
            break
    return best


def terminal_colors(hues, accent, bg, look):
    """color1-6 and color9-14."""
    grey = not hues
    normal, bright = [], []
    for name, turn in ANSI:
        own = [h for _, h, _ in hues if hue_gap(h, name) <= 24]
        hue = own[0] if own else towards(name, accent[2], 10)
        chroma = 0.07 if grey else float(np.clip(accent[1] * 0.9, 0.09, 0.15))
        colour = place((lift(look["ansi"], hue), chroma, hue), normal, bg, 4.5, 16)
        normal.append(colour)
        bright.append((colour[0] + look["bright"], chroma * 1.1, (colour[2] + turn) % 360))
    placed = list(normal)
    for i, colour in enumerate(bright):
        bright[i] = place(colour, placed, bg, 4.5, 16)
        placed.append(bright[i])
    return normal, bright


def build_roles(bg, fg, accent, second, light_mode):
    """Every role as hex, from OKLCH background, text and accents."""
    look = LIGHT if light_mode else DARK
    base, tint_chroma, tint = bg

    def surface(name):
        return (min(base + look[name], 0.995), tint_chroma, tint)

    def on(colour):
        """Near-black or near-white text, whichever reads better."""
        options = ((0.18, 0.03, colour[2]), (0.985, 0.008, colour[2]))
        return max(options, key=lambda o: contrast(o, colour))

    def tinted(chroma, hue):
        return (base + look["selection"], min(chroma, look["tint"]), hue)

    # text has to hold on the least favourable surface it is put on
    worst = surface("sunken") if light_mode else surface("overlay")
    selection = tinted(*accent[1:])
    second_bg = tinted(*second[1:])
    turn = (second[2] - accent[2] + 180) % 360 - 180
    third = (lift(look["accent"], accent[2]), 0.09, (accent[2] + turn / 2) % 360)

    roles = {
        "sunken": surface("sunken"), "line": surface("line"),
        "raised": surface("raised"), "overlay": surface("overlay"),
        "border": surface("border"),
        "selection": selection,
        "on_selection": readable((look["on_tint"], 0.03, accent[2]), selection, 5.5),
        "subtle": readable((look["subtle"], tint_chroma, tint), worst, 4.5),
        "faint": readable((look["faint"], tint_chroma, tint), bg, 4.0),
        "accent": readable(accent, worst, 4.5),
        "accent_soft": readable((fg[0] - 0.07 if not light_mode else fg[0] + 0.12,
                                 min(accent[1], 0.07), accent[2]), worst, 4.5),
        "second": readable(second, worst, 4.5),
        "third": readable(third, worst, 4.5),
        "second_bg": second_bg,
        "on_second_bg": readable((look["on_tint"], 0.05, second[2]), second_bg, 5.5),
    }
    # meaning keeps its hue whatever the wallpaper; it only leans towards it
    for name, hue, chroma in (("error", RED, 0.17), ("warning", YELLOW, 0.13),
                              ("success", GREEN, 0.13), ("info", BLUE, 0.12)):
        hue = towards(hue, accent[2], 8)
        roles[name] = readable((lift(look["accent"], hue), chroma, hue), worst, 4.5)
    for name in ("accent", "second", "error", "warning", "success", "info"):
        roles["on_" + name] = on(roles[name])
    return {name: to_hex(colour) for name, colour in roles.items()}


def from_hex(colour):
    rgb = np.array([int(colour[i:i + 2], 16) for i in (1, 3, 5)]) / 255
    light, a, b = to_oklab(rgb)
    return (float(light), float(np.hypot(a, b)), float(np.degrees(np.arctan2(b, a)) % 360))


def with_roles(palette):
    """Add roles to a pywal palette made by a backend that has none."""
    if "accent" in palette["special"]:
        return palette
    bg, fg = (from_hex(palette["special"][k]) for k in ("background", "foreground"))
    accent, second = (from_hex(palette["colors"][k]) for k in ("color1", "color2"))
    roles = build_roles(bg, fg, accent, second, bg[0] > 0.5)
    return {**palette, "special": {**palette["special"], **roles}}


def get(img, light=False, **_kwargs):
    """Get colorscheme."""
    # generic_adjust is skipped on purpose: it re-derives the background and
    # text from color0 and would undo the contrast set here
    look = LIGHT if light else DARK
    lab = to_oklab(load(img))
    lightness = lab[:, 0]
    hues = image_hues(np.hypot(lab[:, 1], lab[:, 2]),
                      np.degrees(np.arctan2(lab[:, 2], lab[:, 1])) % 360, lightness)

    # the background's hue comes from the half of the image it stands in for
    order = np.argsort(lightness)
    half = max(1, len(order) // 2)
    _, a, b = lab[order[-half:] if light else order[:half]].mean(axis=0)
    strength = float(np.hypot(a, b))
    tint = float(np.degrees(np.arctan2(b, a)) % 360)
    if strength < 0.008:
        tint = hues[0][1] if hues else 260.0

    # surfaces stay nearly neutral, so the accents carry the wallpaper. brown
    # and olive get even less tint, as they look muddy long before blue does
    muddy = max(0.0, float(np.cos(np.radians(tint - 80))))
    chroma = look["bg_chroma"] * (1 - 0.5 * muddy) if hues else 0.004
    bg = (look["bg"], chroma, tint)
    fg = (look["fg"], min(chroma, 0.014), tint)

    accent, second = ((lift(look["accent"], h), c, h) for c, h in pick_accents(hues, tint))
    accent = readable(accent, bg, 4.5)
    normal, bright = terminal_colors(hues, accent, bg, look)
    muted = readable((look["subtle"], chroma, tint), bg, 4.5)
    soft_fg = (fg[0] + (0.10 if light else -0.10), fg[1], tint)

    palette = Palette(to_hex(c) for c in
                      (bg, *normal, soft_fg, muted, *bright, fg))
    palette.roles = build_roles(bg, fg, accent, second, light)
    return palette
