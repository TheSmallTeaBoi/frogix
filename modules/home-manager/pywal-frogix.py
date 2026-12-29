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
reads both the atmosphere and the hue ownership of the image in OKLCH:

  color0       background; uniformly dark (or soft matte off-white in light
               mode) and near-neutral so desktop surfaces stay calm while the
               accents carry the wallpaper
  color1-6     six representative colours sampled from the image, arranged
               by proximity to the usual ANSI hues
  color7,15    text (soft foreground and primary foreground)
  color8       muted comment / bright-black step tinted by the shadow hue
  color9-14    faithful luminous siblings of color1-6, never rotated off-hue

Installed into pywal16 by pywal.nix.
"""

import numpy as np
from PIL import Image

BINS = 72
RED, YELLOW, GREEN, BLUE, MAGENTA, CYAN = 22.0, 82.0, 148.0, 254.0, 332.0, 202.0
ANSI = (RED, GREEN, YELLOW, BLUE, MAGENTA, CYAN)

# Lightness steps are relative to the background.
DARK = {
    "bg": 0.192, "bg_range": (0.182, 0.202), "bg_chroma": 0.012, "fg": 0.915,
    "sunken": -0.028, "line": 0.030, "raised": 0.046, "overlay": 0.080,
    "border": 0.14, "selection": 0.13, "tint": 0.052, "on_tint": 0.93,
    "accent": (0.64, 0.79),
    "bright": 0.092, "bright_floor": 5.5,
    "subtle": 0.72, "faint": 0.62,
}
LIGHT = {
    "bg": 0.905, "bg_range": (0.894, 0.916), "bg_chroma": 0.026, "fg": 0.230,
    "sunken": -0.032, "line": -0.026, "raised": 0.026, "overlay": 0.042,
    "border": -0.120, "selection": -0.085, "tint": 0.045, "on_tint": 0.25,
    "accent": (0.435, 0.500),
    "bright": 0.066, "bright_floor": 3.3,
    "subtle": 0.445, "faint": 0.525,
}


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
        chroma = max(0.0, chroma - 0.003)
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
    step = 0.008 if bg[0] < 0.5 else -0.008
    while contrast((light, chroma, hue), bg) < floor and 0.02 < light < 0.98:
        light += step
    return (light, chroma, hue)


def hue_gap(one, two):
    return abs((one - two + 180) % 360 - 180)


def towards(hue, target, limit):
    """Rotate hue towards target, by at most limit degrees."""
    gap = (target - hue + 180) % 360 - 180
    return (hue + float(np.clip(gap / 2, -limit, limit))) % 360


def load(img):
    with Image.open(img) as im:
        im.draft("RGB", (640, 640))
        # NEAREST preserves thin high-chroma lines (halos, neon edges) that BOX averages into black
        if im.mode in ("RGBA", "LA", "PA") or "transparency" in im.info:
            im = im.convert("RGBA")
            im.thumbnail((320, 320), Image.Resampling.NEAREST)
            flat = Image.new("RGBA", im.size, (0, 0, 0, 255))
            flat.alpha_composite(im)
            im = flat.convert("RGB")
        else:
            im = im.convert("RGB")
            im.thumbnail((320, 320), Image.Resampling.NEAREST)
        return np.asarray(im, dtype=float).reshape(-1, 3) / 255


def image_hues(chroma, hue, light):
    """The image's distinct hues as (score, hue, chroma), best first."""
    # near-black and near-white pixels have a hue on paper but no visible colour
    seen = np.clip((light - 0.12) / 0.18, 0, 1) * np.clip((1.0 - light) / 0.06, 0, 1)
    weight = np.clip(chroma - 0.022, 0, None) * seen
    # allow minimalist accents covering as little as ~0.05% of the frame,
    # while rejecting pure greyscale or compression noise
    if weight.sum() / len(weight) < 0.00004 or int(((chroma > 0.04) & (seen > 0.2)).sum()) < 12:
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
        vivid = float(np.percentile(chroma[near], 92))
        # a tiny spot only counts when it is colourful, or it is likely noise
        if smooth[i] < (0.0002 if vivid >= 0.08 else 0.0008):
            continue
        # vivid focal subjects outrank a large muted backdrop
        score = float(smooth[i]) ** 0.42 * (vivid ** 1.35)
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
        return (0.04, tint), (0.06, (tint + 60) % 360)
    main = (float(np.clip(hues[0][2], 0.115, 0.21)), hues[0][1])
    # a lit window in a blue night is worth more than a second blue
    far = [x for x in hues[1:] if hue_gap(x[1], main[1]) >= 45]
    if far:
        best = max(far, key=lambda x: x[0] * hue_gap(x[1], main[1]))
        return main, (float(np.clip(best[2], 0.09, 0.17)), best[1])
    # turn towards the warm side, which rarely clashes with the main accent
    warm = hue_gap(main[1] + 50, 60) < hue_gap(main[1] - 50, 60)
    return main, (0.095, (main[1] + (50 if warm else -50)) % 360)


def lift(span, hue):
    """Shape perceptual lightness: yellow peaks high, green/cyan stay airy, red/blue/magenta hold depth."""
    low, high = span
    warm_peak = ((1 + np.cos(np.radians(hue - 88))) / 2) ** 3.2
    cool_air = ((1 + np.cos(np.radians(hue - 188))) / 2) ** 3.6 * 0.36
    return low + (high - low) * min(1.0, warm_peak + cool_air)


def image_colours(lab):
    """Cluster actual OKLab pixels, giving small vivid details a chance to appear."""
    chroma = np.hypot(lab[:, 1], lab[:, 2])
    visible = chroma > 0.025
    if visible.sum() >= 12:
        lab = lab[visible]
        chroma = chroma[visible]

    # Cluster a histogram instead of running each iteration over the whole image.
    bins = np.floor(lab / 0.035).astype(int)
    _, groups = np.unique(bins @ [1024, 32, 1], return_inverse=True)
    weights = 1 + 12 * chroma
    mass = np.bincount(groups, weights)
    samples = np.column_stack([
        np.bincount(groups, weights * channel) / mass for channel in lab.T
    ])

    # Start with the strongest colour and pick distant, well represented seeds.
    centres = [samples[mass.argmax()]]
    nearest = np.full(len(samples), np.inf)
    while len(centres) < min(6, len(samples)):
        distance = np.sum((samples - centres[-1]) ** 2, axis=1)
        nearest = np.minimum(nearest, distance)
        centres.append(samples[np.argmax(nearest * mass ** 0.35)])

    centres = np.array(centres)
    for _ in range(5):
        distance = np.sum((samples[:, None] - centres) ** 2, axis=2)
        assignment = distance.argmin(axis=1)
        for i in range(len(centres)):
            members = assignment == i
            if members.any():
                centres[i] = np.average(samples[members], axis=0, weights=mass[members])

    colours = []
    for i, centre in enumerate(centres):
        # Pick a real pixel close to the centre. A cluster spanning several
        # shades can have a dull average that never appears in the image.
        members = assignment[groups] == i
        pixels = lab[members]
        distance = np.sum((pixels - centre) ** 2, axis=1)
        score = distance / (0.02 + chroma[members]) ** 2
        light, a, b = pixels[score.argmin()]
        saturation = np.hypot(a, b)
        hue = np.degrees(np.arctan2(b, a)) % 360
        colours.append((light, saturation if saturation > 0.004 else 0.0, hue))
    return colours


def terminal_colors(lab, bg, look, light_mode):
    """Assign existing hues to their nearest slots and adapt lightness for contrast."""
    samples = image_colours(lab)
    # Flat images only have a few pigments. Use shades of those same pigments.
    if len(samples) < 6:
        samples = [
            (tone, chroma * (1 - tone * 0.6), hue)
            for tone, (_, chroma, hue) in zip(np.linspace(0, 1, 6), samples * 6)
        ]

    slots = [None] * 6
    remaining = set(range(6))
    for light, chroma, hue in sorted(samples, key=lambda c: -c[1]):
        index = min(remaining, key=lambda i: hue_gap(hue, ANSI[i]))
        remaining.remove(index)
        slots[index] = (light, chroma, hue)

    normal, bright = [], []
    for light, chroma, hue in slots:
        tone = 0.26 + 0.24 * light if light_mode else 0.54 + 0.30 * light
        colour = fit(*readable((tone, chroma, hue), bg, 4.65))
        normal.append(colour)
    # A bright variant can land on another sample after gamut mapping.
    used = {to_hex(colour) for colour in normal}
    for light, chroma, hue in normal:
        lighter = (light + look["bright"], chroma, hue)
        colour = fit(*readable(lighter, bg, look["bright_floor"]))
        while to_hex(colour) in used and colour[0] < 0.96:
            colour = fit(colour[0] + 0.008, chroma, hue)
        used.add(to_hex(colour))
        bright.append(colour)
    return normal, bright


def build_roles(bg, fg, accent, second, light_mode):
    """Every role as hex, from OKLCH background, text and accents."""
    look = LIGHT if light_mode else DARK
    base, tint_chroma, tint = bg

    def surface(name):
        return (min(max(base + look[name], 0.04), 0.995), tint_chroma, tint)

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
    third = (lift(look["accent"], accent[2]), 0.095, (accent[2] + turn / 2) % 360)

    roles = {
        "sunken": surface("sunken"), "line": surface("line"),
        "raised": surface("raised"), "overlay": surface("overlay"),
        "border": surface("border"),
        "selection": selection,
        "on_selection": readable((look["on_tint"], 0.03, accent[2]), selection, 5.5),
        "subtle": readable((look["subtle"], min(fg[1], 0.035), fg[2]), worst, 4.5),
        "faint": readable((look["faint"], min(fg[1], 0.030), fg[2]), bg, 4.0),
        "accent": readable(accent, worst, 4.5),
        "accent_soft": readable((fg[0] - 0.07 if not light_mode else fg[0] + 0.12,
                                 min(accent[1], 0.07), accent[2]), worst, 4.5),
        "second": readable(second, worst, 4.5),
        "third": readable(third, worst, 4.5),
        "second_bg": second_bg,
        "on_second_bg": readable((look["on_tint"], 0.05, second[2]), second_bg, 5.5),
    }
    # Status colours must keep their meaning even on a single-colour wallpaper.
    for name, hue, chroma in (("error", RED, 0.17), ("warning", YELLOW, 0.13),
                              ("success", GREEN, 0.13), ("info", BLUE, 0.12)):
        hue = towards(hue, accent[2], 8)
        roles[name] = readable((lift(look["accent"], hue), chroma, hue), worst, 4.55)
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
    chroma = np.hypot(lab[:, 1], lab[:, 2])
    hue = np.degrees(np.arctan2(lab[:, 2], lab[:, 1])) % 360
    hues = image_hues(chroma, hue, lightness)

    # sample shadow band (darkest 35%) and highlight band (brightest 20% so
    # midtone sky/foliage never pollutes light-mode cloud/paper tint)
    order = np.argsort(lightness)
    n = len(order)
    dark_band = lab[order[:max(1, int(n * 0.35))]]
    d_L, d_a, d_b = dark_band.mean(axis=0)
    h_L, h_a, h_b = lab[order[-max(1, int(n * 0.20)):]].mean(axis=0)
    d_chr = float(np.hypot(d_a, d_b))
    d_hue = float(np.degrees(np.arctan2(d_b, d_a)) % 360)
    h_chr = float(np.hypot(h_a, h_b))
    h_hue = float(np.degrees(np.arctan2(h_b, h_a)) % 360)

    if light:
        # soft tinted paper (L ~0.895-0.916) avoids white glare and dingy grey alike
        bg_L = float(np.clip(0.862 + float(h_L) * 0.056, *look["bg_range"]))
        if h_chr >= 0.014:
            tint = h_hue
            bg_chr = float(np.clip(h_chr * 0.62, 0.016, 0.036))
        elif hues:
            # neutral white clouds (e.g. overcast sky): borrow a gentle wash from the scene's hero hue
            tint = hues[0][1]
            bg_chr = float(np.clip(0.012 + h_chr * 0.5, 0.014, 0.022))
        else:
            tint = d_hue if d_chr >= 0.008 else 260.0
            bg_chr = 0.004
        # light-mode ink inherits the image's deepest chromatic shadows
        fg_hue = d_hue if d_chr >= 0.012 else tint
        fg_chr = float(np.clip(d_chr * 0.45, 0.010, 0.048))
        bg = (bg_L, bg_chr, tint)
        fg = readable((look["fg"], fg_chr, fg_hue), bg, 11.8)
    else:
        # desktop surfaces stay uniformly dark and near-neutral so accents carry the wallpaper
        bg_L = float(np.clip(0.180 + float(d_L) * 0.055, *look["bg_range"]))
        if d_chr < 0.008:
            tint = hues[0][1] if hues else 260.0
            muddy = max(0.0, float(np.cos(np.radians(tint - 75))))
            bg_chr = (0.003 * (1 - 0.50 * muddy)) if hues else 0.0
        else:
            tint = d_hue
            # brown and olive get even less tint, as they look muddy long before blue does
            muddy = max(0.0, float(np.cos(np.radians(tint - 75))))
            bg_chr = float(np.clip(d_chr * 0.24, 0.004, look["bg_chroma"]) * (1 - 0.50 * muddy))
        bg = (bg_L, bg_chr, tint)
        fg_chr = float(np.clip(bg_chr * 0.85, 0.004, 0.012))
        fg = readable((look["fg"], fg_chr, tint), bg, 12.0)

    accent, second = ((lift(look["accent"], h), c, h) for c, h in pick_accents(hues, tint))
    accent = readable(accent, bg, 4.5)
    normal, bright = terminal_colors(lab, bg, look, light)

    if light:
        soft_fg = (fg[0] + 0.11, fg[1] * 0.7, fg[2])
        muted = readable((0.46, min(fg[1] * 0.75, 0.040), fg[2]), bg, 4.0)
    else:
        soft_fg = (fg[0] - 0.10, fg[1] * 0.9, fg[2])
        muted = readable((bg[0] + 0.32, min(bg[1] * 1.35, 0.040), tint), bg, 3.25)

    palette = Palette(to_hex(c) for c in
                      (bg, *normal, soft_fg, muted, *bright, fg))
    palette.roles = build_roles(bg, fg, accent, second, light)
    return palette
