"""Fast CSS color remapper for cross-origin stylesheets (Python side).

Compiles raw CSS into compact palette-variable override CSS (`var(--fq-*)`) so
wallpaper switches never require re-compiling cached stylesheets. Results are
cached in RAM + disk keyed by `(url, mode, accent_tint, CACHE_VERSION)`.

Uses the exact same OKLab/OKLCH classification rules as runtime.js so
same-origin and cross-origin sheets produce seamless, matching results.
"""

from __future__ import annotations

import hashlib
import math
import os
import pathlib
import re
from collections import OrderedDict
from typing import Optional
from urllib.parse import urljoin

CACHE_VERSION = "v9"
MAX_RAM_ENTRIES = 256
MAX_DISK_FILES = 300
MAX_CSS_BYTES = 4 * 1024 * 1024

# ---------------------------------------------------------------------------
# Standard CSS named colours (148 CSS Color 4 keywords -> (r, g, b))
# ---------------------------------------------------------------------------
_NAMED_HEX: dict[str, str] = {
    "aliceblue": "f0f8ff", "antiquewhite": "faebd7", "aqua": "00ffff",
    "aquamarine": "7fffd4", "azure": "f0ffff", "beige": "f5f5dc",
    "bisque": "ffe4c4", "black": "000000", "blanchedalmond": "ffebcd",
    "blue": "0000ff", "blueviolet": "8a2be2", "brown": "a52a2a",
    "burlywood": "deb887", "cadetblue": "5f9ea0", "chartreuse": "7fff00",
    "chocolate": "d2691e", "coral": "ff7f50", "cornflowerblue": "6495ed",
    "cornsilk": "fff8dc", "crimson": "dc143c", "cyan": "00ffff",
    "darkblue": "00008b", "darkcyan": "008b8b", "darkgoldenrod": "b8860b",
    "darkgray": "a9a9a9", "darkgreen": "006400", "darkgrey": "a9a9a9",
    "darkkhaki": "bdb76b", "darkmagenta": "8b008b", "darkolivegreen": "556b2f",
    "darkorange": "ff8c00", "darkorchid": "9932cc", "darkred": "8b0000",
    "darksalmon": "e9967a", "darkseagreen": "8fbc8f", "darkslateblue": "483d8b",
    "darkslategray": "2f4f4f", "darkslategrey": "2f4f4f", "darkturquoise": "00ced1",
    "darkviolet": "9400d3", "deeppink": "ff1493", "deepskyblue": "00bfff",
    "dimgray": "696969", "dimgrey": "696969", "dodgerblue": "1e90ff",
    "firebrick": "b22222", "floralwhite": "fffaf0", "forestgreen": "228b22",
    "fuchsia": "ff00ff", "gainsboro": "dcdcdc", "ghostwhite": "f8f8ff",
    "gold": "ffd700", "goldenrod": "daa520", "gray": "808080",
    "green": "008000", "greenyellow": "adff2f", "grey": "808080",
    "honeydew": "f0fff0", "hotpink": "ff69b4", "indianred": "cd5c5c",
    "indigo": "4b0082", "ivory": "fffff0", "khaki": "f0e68c",
    "lavender": "e6e6fa", "lavenderblush": "fff0f5", "lawngreen": "7cfc00",
    "lemonchiffon": "fffacd", "lightblue": "add8e6", "lightcoral": "f08080",
    "lightcyan": "e0ffff", "lightgoldenrodyellow": "fafad2", "lightgray": "d3d3d3",
    "lightgreen": "90ee90", "lightgrey": "d3d3d3", "lightpink": "ffb6c1",
    "lightsalmon": "ffa07a", "lightseagreen": "20b2aa", "lightskyblue": "87cefa",
    "lightslategray": "778899", "lightslategrey": "778899", "lightsteelblue": "b0c4de",
    "lightyellow": "ffffe0", "lime": "00ff00", "limegreen": "32cd32",
    "linen": "faf0e6", "magenta": "ff00ff", "maroon": "800000",
    "mediumaquamarine": "66cdaa", "mediumblue": "0000cd", "mediumorchid": "ba55d3",
    "mediumpurple": "9370db", "mediumseagreen": "3cb371", "mediumslateblue": "7b68ee",
    "mediumspringgreen": "00fa9a", "mediumturquoise": "48d1cc",
    "mediumvioletred": "c71585", "midnightblue": "191970", "mintcream": "f5fffa",
    "mistyrose": "ffe4e1", "moccasin": "ffe4b5", "navajowhite": "ffdead",
    "navy": "000080", "oldlace": "fdf5e6", "olive": "808000",
    "olivedrab": "6b8e23", "orange": "ffa500", "orangered": "ff4500",
    "orchid": "da70d6", "palegoldenrod": "eee8aa", "palegreen": "98fb98",
    "paleturquoise": "afeeee", "palevioletred": "db7093", "papayawhip": "ffefd5",
    "peachpuff": "ffdab9", "peru": "cd853f", "pink": "ffc0cb",
    "plum": "dda0dd", "powderblue": "b0e0e6", "purple": "800080",
    "rebeccapurple": "663399", "red": "ff0000", "rosybrown": "bc8f8f",
    "royalblue": "4169e1", "saddlebrown": "8b4513", "salmon": "fa8072",
    "sandybrown": "f4a460", "seagreen": "2e8b57", "seashell": "fff5ee",
    "sienna": "a0522d", "silver": "c0c0c0", "skyblue": "87ceeb",
    "slateblue": "6a5acd", "slategray": "708090", "slategrey": "708090",
    "snow": "fffafa", "springgreen": "00ff7f", "steelblue": "4682b4",
    "tan": "d2b48c", "teal": "008080", "thistle": "d8bfd8",
    "tomato": "ff6347", "turquoise": "40e0d0", "violet": "ee82ee",
    "wheat": "f5deb3", "white": "ffffff", "whitesmoke": "f5f5f5",
    "yellow": "ffff00", "yellowgreen": "9acd32",
}

_NAMED_RGB: dict[str, tuple[float, float, float, float]] = {
    k: (int(v[0:2], 16) / 255.0, int(v[2:4], 16) / 255.0, int(v[4:6], 16) / 255.0, 1.0)
    for k, v in _NAMED_HEX.items()
}

# Precomputed regex matching any CSS color token (hex, rgb/hsl/oklch/oklab, or named word)
_NAMED_ALT = "|".join(sorted(_NAMED_HEX.keys(), key=len, reverse=True))
_COLOR_TOKEN_RE = re.compile(
    r"(?:url\(\s*(?:\"[^\"]*\"|'[^']*'|[^)]*)\s*\))"
    r"|(?:#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{4}|[0-9a-fA-F]{3})\b)"
    r"|(?:(?:rgba?|hsla?|oklch|oklab)\(\s*(?:[^()]|\([^()]*\)){1,140}\))"
    r"|(?:var\(\s*(--[a-zA-Z0-9_-]+)(?:\s*,\s*([^()]+))?\s*\))"
    r"|(?<![a-zA-Z0-9_-])(" + _NAMED_ALT + r")(?![a-zA-Z0-9_-])",
    re.IGNORECASE,
)

_PURE_COLOR_RE = re.compile(
    r"^\s*(?:"
    r"#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{4}|[0-9a-fA-F]{3})"
    r"|(?:rgba?|hsla?|oklch|oklab)\(\s*(?:[^()]|\([^()]*\)){1,140}\)"
    r"|" + _NAMED_ALT +
    r")\s*$",
    re.IGNORECASE,
)

# Property -> colour role
_BG_PROPS = frozenset({"background", "background-color", "background-image"})
_FG_PROPS = frozenset({
    "color", "text-decoration-color", "caret-color",
    "fill", "stroke", "stop-color", "flood-color",
})
_BORDER_PROPS = frozenset({
    "border", "border-color", "border-top", "border-right", "border-bottom", "border-left",
    "border-top-color", "border-right-color", "border-bottom-color", "border-left-color",
    "border-block", "border-block-start", "border-block-end", "border-block-color",
    "border-inline", "border-inline-start", "border-inline-end", "border-inline-color",
    "outline", "outline-color", "column-rule", "column-rule-color",
})
_SHADOW_PROPS = frozenset({"box-shadow", "text-shadow"})
_ACCENT_PROPS = frozenset({"accent-color", "scrollbar-color"})

# Semantic custom property name classifiers.
# Order matters: explicit `on-*` and text/icon roles ALWAYS win over layout
# words, and bare component/state words (`nav`, `header`, `card`, `hover`,
# `fill`, `base`) are NOT blindly treated as backgrounds — they stay in
# raw_vars/aliases and are resolved with 100% precision at every usage site.
_VAR_SHADOW_RE = re.compile(r"(?:^|-)shadow(?:$|[-0-9])", re.IGNORECASE)
_VAR_STATIC_OVERLAY_RE = re.compile(
    r"(?:^|-)(?:static-overlay|overlay-(?:text|fg|bg|background|icon|button|tonal|scrim)"
    r"|media-overlay|video-overlay)(?:$|[-0-9])",
    re.IGNORECASE,
)
_VAR_ON_SURFACE_RE = re.compile(
    r"(?:^|-)on-(?:bg|bkg|background|surface|primary|secondary|accent|card|"
    r"error|warning|success|info|emphasis|dark|light|container|canvas|panel|btn|button)(?:$|[-0-9])",
    re.IGNORECASE,
)
_VAR_BG_RE = re.compile(
    r"(?:^|-)(?:bg|bkg|background|surface|canvas|backdrop|ground|paper|well|"
    r"gutter|elevated|raised|sunken)(?:$|[-0-9])",
    re.IGNORECASE,
)
_VAR_BORDER_RE = re.compile(
    r"(?:^|-)(?:border|divider|outline|separator|stroke|rule|ring|hairline)(?:$|[-0-9])",
    re.IGNORECASE,
)
_VAR_FG_RE = re.compile(
    r"(?:^|-)(?:text|txt|fg|foreground|font|ink|icon|glyph|label|title|"
    r"heading|caption|placeholder|caret|link|visited|content|a)(?:$|[-0-9])",
    re.IGNORECASE,
)
_CAMEL_RE = re.compile(r"([a-z0-9])([A-Z])")
_VAR_ALIAS_RE = re.compile(
    r"^\s*var\(\s*(--[a-zA-Z0-9_-]+)(?:\s*,\s*([^()]+))?\s*\)\s*$",
    re.IGNORECASE,
)
_TRIPLET_RE = re.compile(
    r"^\s*(-?\d+(?:\.\d+)?(?:deg|rad|turn|%)?)[,\s]+(-?\d+(?:\.\d+)?%?)[,\s]+(-?\d+(?:\.\d+)?%?)\s*$",
    re.IGNORECASE,
)
_INNER_VAR_RE = re.compile(r"var\(\s*(--[a-zA-Z0-9_-]+)(?:\s*,\s*([^()]+))?\s*\)", re.IGNORECASE)
_LIGHT_DARK_RE = re.compile(
    r"light-dark\(\s*([^,()]+(?:\([^()]*\)[^,()]*)?)\s*,\s*([^()]+(?:\([^()]*\)[^()]*)?)\s*\)",
    re.IGNORECASE,
)
_THIN_SIZE_RE = re.compile(r"^\s*([0-6](?:\.\d+)?)px\s*$", re.IGNORECASE)

_SKIP_AT_RULES = frozenset({
    "@keyframes", "@-webkit-keyframes", "@font-face", "@property",
    "@page", "@counter-style", "@font-palette-values", "@charset", "@namespace",
})
_GROUP_AT_RULES = frozenset({
    "@media", "@supports", "@container", "@layer", "@scope",
    "@document", "@-moz-document", "@starting-style",
})
_IMPORT_RE = re.compile(
    r"@import\s+(?:url\(\s*)?(?:\"([^\"]+)\"|'([^']+)'|([^;\s)]+))\s*\)?[^;]*;",
    re.IGNORECASE,
)


# ---------------------------------------------------------------------------
# Color parsing + OKLCH mapping
# ---------------------------------------------------------------------------

def _srgb_to_lin(c: float) -> float:
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def _rgb_to_oklch(r: float, g: float, b: float) -> tuple[float, float, float]:
    lr, lg, lb = _srgb_to_lin(r), _srgb_to_lin(g), _srgb_to_lin(b)
    l_ = math.cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
    m_ = math.cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
    s_ = math.cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
    L = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
    a = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
    b_ = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
    C = math.hypot(a, b_)
    H = (math.degrees(math.atan2(b_, a)) + 360.0) % 360.0
    return (L, C, H)


def _parse_alpha(tok: str) -> float:
    tok = tok.strip()
    if tok.lower().startswith("var("):
        # Tailwind v3 opacity variable: e.g. `var(--tw-bg-opacity, 1)`
        comma = tok.find(",")
        if comma >= 0:
            fb = tok[comma + 1:].rstrip(")").strip()
            try:
                return _parse_alpha(fb)
            except ValueError:
                pass
        return 1.0
    if tok.endswith("%"):
        return max(0.0, min(1.0, float(tok[:-1]) / 100.0))
    return max(0.0, min(1.0, float(tok)))


def _parse_angle(tok: str) -> float:
    tok = tok.strip().lower()
    if tok.endswith("deg"):
        return float(tok[:-3]) % 360.0
    if tok.endswith("rad"):
        return math.degrees(float(tok[:-3])) % 360.0
    if tok.endswith("grad"):
        return (float(tok[:-4]) * 0.9) % 360.0
    if tok.endswith("turn"):
        return (float(tok[:-4]) * 360.0) % 360.0
    return float(tok) % 360.0


def _hsl_to_rgb(h: float, s: float, l: float) -> tuple[float, float, float]:
    c = (1.0 - abs(2.0 * l - 1.0)) * s
    x = c * (1.0 - abs((h / 60.0) % 2.0 - 1.0))
    m = l - c / 2.0
    if h < 60:
        r, g, b = c, x, 0.0
    elif h < 120:
        r, g, b = x, c, 0.0
    elif h < 180:
        r, g, b = 0.0, c, x
    elif h < 240:
        r, g, b = 0.0, x, c
    elif h < 300:
        r, g, b = x, 0.0, c
    else:
        r, g, b = c, 0.0, x
    return (r + m, g + m, b + m)


def parse_color_oklch(
    raw: str,
    triplets: Optional[dict[str, str]] = None,
) -> Optional[tuple[float, float, float, float]]:
    """Parse a CSS colour literal into (L, C, H, alpha) in OKLCH, or None."""
    s = raw.strip().lower()
    if not s:
        return None
    if s in _NAMED_RGB:
        r, g, b, a = _NAMED_RGB[s]
        L, C, H = _rgb_to_oklch(r, g, b)
        return (L, C, H, a)

    if s[0] == "#":
        hx = s[1:]
        n = len(hx)
        try:
            if n == 3:
                r = int(hx[0] * 2, 16) / 255.0
                g = int(hx[1] * 2, 16) / 255.0
                b = int(hx[2] * 2, 16) / 255.0
                a = 1.0
            elif n == 4:
                r = int(hx[0] * 2, 16) / 255.0
                g = int(hx[1] * 2, 16) / 255.0
                b = int(hx[2] * 2, 16) / 255.0
                a = int(hx[3] * 2, 16) / 255.0
            elif n == 6:
                r = int(hx[0:2], 16) / 255.0
                g = int(hx[2:4], 16) / 255.0
                b = int(hx[4:6], 16) / 255.0
                a = 1.0
            elif n == 8:
                r = int(hx[0:2], 16) / 255.0
                g = int(hx[2:4], 16) / 255.0
                b = int(hx[4:6], 16) / 255.0
                a = int(hx[6:8], 16) / 255.0
            else:
                return None
        except ValueError:
            return None
        L, C, H = _rgb_to_oklch(r, g, b)
        return (L, C, H, a)

    open_idx = s.find("(")
    if open_idx <= 0 or not s.endswith(")"):
        return None
    fn = s[:open_idx].strip()
    inner = s[open_idx + 1:-1].strip()
    if "calc(" in inner or "from " in inner:
        return None

    # Expand Bootstrap/Lobsters/Shadcn channel-triplet vars like `rgb(var(--base-bg) / 50%)`
    if triplets and "var(" in inner:
        def _sub_trip(m: re.Match[str]) -> str:
            t = triplets.get(m.group(1))
            return t if t is not None else m.group(0)
        inner = _INNER_VAR_RE.sub(_sub_trip, inner)

    try:
        if "/" in inner:
            left, right = inner.split("/", 1)
            if "var(" in left:
                return None
            parts = [p for p in re.split(r"[\s,]+", left.strip()) if p]
            a = _parse_alpha(right)
        else:
            # Handle `rgba(255, 255, 255, var(--tw-bg-opacity, 1))`
            v_idx = inner.find("var(")
            if v_idx >= 0:
                left = inner[:v_idx].rstrip(" ,")
                right = inner[v_idx:]
                parts = [p for p in re.split(r"[\s,]+", left.strip()) if p]
                if len(parts) != 3:
                    return None
                a = _parse_alpha(right)
            else:
                parts = [p for p in re.split(r"[\s,]+", inner) if p]
                a = _parse_alpha(parts[3]) if len(parts) == 4 else 1.0

        if len(parts) < 3:
            return None

        if fn in ("rgb", "rgba"):
            vals = []
            for p in parts[:3]:
                if p.endswith("%"):
                    vals.append(max(0.0, min(1.0, float(p[:-1]) / 100.0)))
                else:
                    vals.append(max(0.0, min(1.0, float(p) / 255.0)))
            L, C, H = _rgb_to_oklch(vals[0], vals[1], vals[2])
            return (L, C, H, a)

        if fn in ("hsl", "hsla"):
            h = _parse_angle(parts[0])
            sat = max(0.0, min(1.0, float(parts[1].rstrip("%")) / 100.0))
            lit = max(0.0, min(1.0, float(parts[2].rstrip("%")) / 100.0))
            r, g, b = _hsl_to_rgb(h, sat, lit)
            L, C, H = _rgb_to_oklch(r, g, b)
            return (L, C, H, a)

        if fn == "oklch":
            L = float(parts[0][:-1]) / 100.0 if parts[0].endswith("%") else float(parts[0])
            C = float(parts[1][:-1]) * 0.004 if parts[1].endswith("%") else float(parts[1])
            H = 0.0 if parts[2] == "none" else _parse_angle(parts[2])
            return (max(0.0, min(1.0, L)), max(0.0, C), H, a)

        if fn == "oklab":
            L = float(parts[0][:-1]) / 100.0 if parts[0].endswith("%") else float(parts[0])
            aa = float(parts[1][:-1]) * 0.004 if parts[1].endswith("%") else float(parts[1])
            bb = float(parts[2][:-1]) * 0.004 if parts[2].endswith("%") else float(parts[2])
            C = math.hypot(aa, bb)
            H = (math.degrees(math.atan2(bb, aa)) + 360.0) % 360.0
            return (max(0.0, min(1.0, L)), C, H, a)
    except (ValueError, IndexError):
        return None
    return None


def _with_alpha(var_expr: str, a: float) -> str:
    if a >= 0.99:
        return var_expr
    pct = max(1, min(99, int(round(a * 100.0))))
    return f"color-mix(in srgb, {var_expr} {pct}%, transparent)"


def _hue_bucket(H: float) -> str:
    """Bucket an OKLCH hue angle into semantic/ANSI families."""
    if H >= 340.0 or H < 42.0:
        return "red"
    if H < 108.0:
        return "yellow"
    if H < 175.0:
        return "green"
    if H < 210.0:
        return "cyan"
    if H < 285.0:
        return "blue"
    return "magenta"


def remap_oklch(
    L: float,
    C: float,
    H: float,
    a: float,
    role: str,
    mode: str,
    has_chromatic_bg: bool = False,
    thin_indicator: bool = False,
) -> Optional[str]:
    """Map an OKLCH+alpha colour to a live `var(--fq-*)` CSS expression."""
    if a <= 0.005:
        return None  # preserve transparent

    dark = mode == "dark"
    # OKLCH's sRGB gamut narrows near L=0 and L=1, so pastel semantic tints
    # (#e6ffec, #ffebe9, #ddf4ff) have C ~ 0.022-0.066 while true neutral
    # surfaces (#f6f8fa, #f6f6ef, #0d1117) stay under C < 0.018 there.
    neutral_cap = 0.018 if (L > 0.88 or L < 0.22) else 0.042
    neutral = C < neutral_cap

    # 1. BACKGROUNDS ---------------------------------------------------------
    if role == "bg":
        if neutral:
            # Semi-transparent subtle hover/backdrop overlays
            if a < 0.95:
                if L < 0.25:
                    if not dark:
                        return _with_alpha("var(--fq-fg)", a)
                    if a >= 0.18:
                        return _with_alpha("var(--fq-sunken)", a)
                    return _with_alpha("var(--fq-fg)", a)
                if L > 0.75:
                    if not dark:
                        return _with_alpha("var(--fq-bg)", a)
                    return _with_alpha("var(--fq-bg)" if a >= 0.55 else "var(--fq-fg)", a)
                return _with_alpha("var(--fq-overlay)", a)

            # Solid neutrals: map BOTH light and dark elevation ladders cleanly
            # onto our active palette's sunken -> bg -> raised -> overlay -> border.
            if L >= 0.55:
                if L >= 0.988:
                    var = "var(--fq-bg)"
                elif L >= 0.95:
                    var = "var(--fq-raised)" if dark else "var(--fq-sunken)"
                elif L >= 0.89:
                    var = "var(--fq-overlay)" if dark else "var(--fq-raised)"
                else:
                    var = "var(--fq-border)"
            else:
                if L < 0.13:
                    var = "var(--fq-sunken)" if dark else "var(--fq-bg)"
                elif L < 0.215:
                    var = "var(--fq-bg)"
                elif L < 0.30:
                    var = "var(--fq-raised)" if dark else "var(--fq-sunken)"
                elif L < 0.42:
                    var = "var(--fq-overlay)" if dark else "var(--fq-raised)"
                else:
                    var = "var(--fq-border)"
            return var

        bucket = _hue_bucket(H)
        # Thin decorative indicator strips (e.g. 2-4px active tab underlines,
        # progress bars) have no text inside them, so keep them vivid!
        if thin_indicator:
            ind_map = {
                "red": "var(--fq-error)",
                "yellow": "var(--fq-warning)",
                "green": "var(--fq-success)",
                "blue": "var(--fq-accent)",
                "cyan": "var(--fq-info)",
                "magenta": "var(--fq-second)",
            }
            return _with_alpha(ind_map[bucket], a)

        # Soft tinted callout/diff/alert surfaces (in light mode, bright
        # coloured backgrounds L >= 0.62 carry dark text, so map them to light
        # tints rather than dark button surfaces)
        tint_floor = 0.76 if dark else 0.62
        if L >= tint_floor or (dark and L <= 0.30):
            tint_map = {
                "red": "var(--fq-tint-error)",
                "yellow": "var(--fq-tint-warning)",
                "green": "var(--fq-tint-success)",
                "blue": "var(--fq-tint-accent)",
                "cyan": "var(--fq-tint-info)",
                "magenta": "var(--fq-tint-accent)",
            }
            return _with_alpha(tint_map[bucket], a)

        # Solid saturated button / pill / header backgrounds
        btn_map = {
            "red": "var(--fq-btn-error)",
            "yellow": "var(--fq-btn-warning)",
            "green": "var(--fq-btn-success)",
            "blue": "var(--fq-btn-accent)",
            "cyan": "var(--fq-btn-info)",
            "magenta": "var(--fq-btn-accent)",
        }
        return _with_alpha(btn_map[bucket], a)

    # 2. FOREGROUND / TEXT / SVG ICONS ---------------------------------------
    if role in ("fg", "svg"):
        if neutral:
            if dark:
                if L < 0.36 or L >= 0.74:
                    var = "var(--fq-fg)"
                elif L < 0.56:
                    var = "var(--fq-subtle)"
                else:
                    var = "var(--fq-faint)"
            else:
                # Light mode: preserve white text inside rules with a solid dark/chromatic bg
                if L >= 0.92 and has_chromatic_bg:
                    return _with_alpha("var(--fq-on-btn)", a)
                if L < 0.38:
                    var = "var(--fq-fg)"
                elif L < 0.60:
                    var = "var(--fq-subtle)"
                elif L < 0.76:
                    var = "var(--fq-faint)"
                else:
                    # Bright text in light mode: likely from a dark-only stylesheet
                    var = "var(--fq-fg)"
            return _with_alpha(var, a)

        bucket = _hue_bucket(H)
        fg_map = {
            "red": "var(--fq-text-red)",
            "yellow": "var(--fq-text-yellow)",
            "green": "var(--fq-text-green)",
            "cyan": "var(--fq-text-cyan)",
            "blue": "var(--fq-link)",
            "magenta": "var(--fq-text-magenta)",
        }
        return _with_alpha(fg_map[bucket], a)

    # 3. BORDERS / OUTLINES / DIVIDERS ---------------------------------------
    if role == "border":
        if neutral:
            if (dark and L > 0.78) or (not dark and L < 0.25):
                return _with_alpha("var(--fq-border)", a if a < 0.99 else 0.75)
            return _with_alpha("var(--fq-border)", a)
        bucket = _hue_bucket(H)
        b_map = {
            "red": "var(--fq-error)",
            "yellow": "var(--fq-warning)",
            "green": "var(--fq-success)",
            "blue": "var(--fq-accent)",
            "cyan": "var(--fq-info)",
            "magenta": "var(--fq-second)",
        }
        return _with_alpha(b_map[bucket], a)

    # 4. BOX / TEXT SHADOWS --------------------------------------------------
    if role == "shadow":
        if neutral:
            if L < 0.30:
                # Keep dark elevation drop shadows natural
                return None
            return _with_alpha("var(--fq-border)", min(a, 0.5))
        bucket = _hue_bucket(H)
        if bucket in ("blue", "cyan"):
            return _with_alpha("var(--fq-accent)", a)
        if bucket == "red":
            return _with_alpha("var(--fq-error)", a)
        return _with_alpha("var(--fq-border)", a)

    return None


# ---------------------------------------------------------------------------
# Fast CSS tokenizer / rewriter
# ---------------------------------------------------------------------------

def _strip_comments(css: str) -> str:
    if "/*" not in css:
        return css
    out: list[str] = []
    i = 0
    n = len(css)
    in_str: Optional[str] = None
    while i < n:
        ch = css[i]
        if in_str:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(css[i + 1])
                i += 2
                continue
            if ch == in_str:
                in_str = None
            i += 1
        elif ch in ('"', "'"):
            in_str = ch
            out.append(ch)
            i += 1
        elif ch == "/" and i + 1 < n and css[i + 1] == "*":
            end = css.find("*/", i + 2)
            if end < 0:
                break
            i = end + 2
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def _split_decls(block: str) -> list[str]:
    """Split a CSS declaration block on top-level `;` respecting parens/strings."""
    decls: list[str] = []
    start = 0
    depth = 0
    in_str: Optional[str] = None
    n = len(block)
    i = 0
    while i < n:
        ch = block[i]
        if in_str:
            if ch == "\\":
                i += 2
                continue
            if ch == in_str:
                in_str = None
        elif ch in ('"', "'"):
            in_str = ch
        elif ch == "(":
            depth += 1
        elif ch == ")" and depth > 0:
            depth -= 1
        elif ch == ";" and depth == 0:
            part = block[start:i].strip()
            if part:
                decls.append(part)
            start = i + 1
        i += 1
    tail = block[start:].strip()
    if tail:
        decls.append(tail)
    return decls


def _classify_custom_var(name: str) -> Optional[str]:
    norm = _CAMEL_RE.sub(r"\1-\2", name).lower()
    if _VAR_STATIC_OVERLAY_RE.search(norm):
        return None
    if _VAR_SHADOW_RE.search(norm):
        return "shadow"
    if _VAR_ON_SURFACE_RE.search(norm):
        return "fg"
    has_fg = bool(_VAR_FG_RE.search(norm))
    has_bg = bool(_VAR_BG_RE.search(norm))
    has_border = bool(_VAR_BORDER_RE.search(norm))
    if has_border and not has_fg and not has_bg:
        return "border"
    if has_fg and not has_bg:
        return "fg"
    if has_bg and not has_fg and not has_border:
        return "bg"
    return None


def _prop_role(prop: str) -> Optional[str]:
    if prop in _BG_PROPS:
        return "bg"
    if prop in _FG_PROPS:
        return "svg" if prop in ("fill", "stroke") else "fg"
    if prop in _BORDER_PROPS:
        return "border"
    if prop in _SHADOW_PROPS:
        return "shadow"
    if prop in _ACCENT_PROPS:
        return "accent"
    return None


def _rewrite_value(
    val: str,
    role: str,
    mode: str,
    raw_vars: dict[str, tuple[float, float, float, float]],
    triplets: dict[str, str],
    cache: dict[tuple[str, str, bool, bool], Optional[str]],
    has_chromatic_bg: bool = False,
    thin_indicator: bool = False,
) -> Optional[str]:
    if role == "accent":
        if "auto" in val.lower() or "inherit" in val.lower():
            return None
        return "var(--fq-accent)"

    # Resolve CSS Color 5 `light-dark(lightVal, darkVal)` to the active branch
    work = val
    if "light-dark(" in work.lower():
        work = _LIGHT_DARK_RE.sub(
            lambda m: m.group(2).strip() if mode == "dark" else m.group(1).strip(),
            work,
        )

    changed = work != val

    def repl(m: re.Match[str]) -> str:
        nonlocal changed
        tok = m.group(0)
        low = tok.lower()
        # Preserve url(...) verbatim
        if low.startswith("url("):
            return tok

        # Resolve var(--raw-token) or rewrite its literal fallback colour
        var_name = m.group(1)
        if var_name:
            oklch = raw_vars.get(var_name)
            if oklch is not None:
                mapped = remap_oklch(*oklch, role, mode, has_chromatic_bg, thin_indicator)
                if mapped:
                    changed = True
                    return mapped
            fb = m.group(2)
            if fb and _PURE_COLOR_RE.match(fb):
                oklch_fb = parse_color_oklch(fb, triplets)
                if oklch_fb is not None:
                    mapped_fb = remap_oklch(*oklch_fb, role, mode, has_chromatic_bg, thin_indicator)
                    if mapped_fb:
                        changed = True
                        return f"var({var_name}, {mapped_fb})"
            return tok

        key = (low, role, has_chromatic_bg, thin_indicator)
        if key in cache:
            mapped = cache[key]
        else:
            oklch = parse_color_oklch(low, triplets)
            mapped = (
                remap_oklch(*oklch, role, mode, has_chromatic_bg, thin_indicator)
                if oklch
                else None
            )
            cache[key] = mapped

        if mapped:
            changed = True
            return mapped
        return tok

    out = _COLOR_TOKEN_RE.sub(repl, work)
    return out if changed else None


def _parse_rules(css: str) -> list[tuple[str, str, bool]]:
    """Split a CSS body into `(header, body, is_at_group)` tuples."""
    items: list[tuple[str, str, bool]] = []
    n = len(css)
    i = 0
    while i < n:
        # Skip whitespace
        while i < n and css[i] in " \t\r\n;":
            i += 1
        if i >= n:
            break
        start = i
        in_str: Optional[str] = None
        paren = 0
        # Scan until `{` or top-level `;`
        while i < n:
            ch = css[i]
            if in_str:
                if ch == "\\":
                    i += 2
                    continue
                if ch == in_str:
                    in_str = None
            elif ch in ('"', "'"):
                in_str = ch
            elif ch == "(":
                paren += 1
            elif ch == ")" and paren > 0:
                paren -= 1
            elif paren == 0 and ch in ("{", ";"):
                break
            i += 1
        if i >= n:
            break
        if css[i] == ";":
            i += 1
            continue
        header = css[start:i].strip()
        # Find matching `}`
        i += 1
        body_start = i
        depth = 1
        in_str = None
        while i < n and depth > 0:
            ch = css[i]
            if in_str:
                if ch == "\\":
                    i += 2
                    continue
                if ch == in_str:
                    in_str = None
            elif ch in ('"', "'"):
                in_str = ch
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
            i += 1
        body = css[body_start:i - 1]
        is_at = header.startswith("@")
        items.append((header, body, is_at))
    return items


def _is_inactive_media_header(header: str, mode: str) -> bool:
    h_low = re.sub(r"\s+", "", header.lower())
    if h_low in ("@mediaprint", "@mediaspeech"):
        return True
    other = "light" if mode == "dark" else "dark"
    if f"prefers-color-scheme:{other}" in h_low:
        return True
    return False


def _collect_raw_vars(
    rules: list[tuple[str, str, bool]],
    mode: str,
    raw_vars: dict[str, tuple[float, float, float, float]],
    triplets: dict[str, str],
    aliases: dict[str, tuple[str, Optional[str]]],
) -> None:
    """Pass 1: record colour custom properties, channel triplets, and var() aliases."""
    for header, body, is_at in rules:
        if is_at:
            at_name = header.split(None, 1)[0].lower()
            if at_name in _GROUP_AT_RULES:
                if at_name == "@media" and _is_inactive_media_header(header, mode):
                    continue
                _collect_raw_vars(_parse_rules(body), mode, raw_vars, triplets, aliases)
            continue
        if "--" not in body:
            continue
        for decl in _split_decls(body):
            if not decl.startswith("--"):
                continue
            colon = decl.find(":")
            if colon < 0:
                continue
            name = decl[:colon].strip()
            if _VAR_STATIC_OVERLAY_RE.search(name):
                continue
            val = decl[colon + 1:].strip()
            if val.lower().endswith("!important"):
                val = val[:-10].strip()
            if _TRIPLET_RE.match(val):
                triplets[name.lower()] = val
                continue
            if _classify_custom_var(name) is not None:
                continue
            if "light-dark(" in val.lower():
                val = _LIGHT_DARK_RE.sub(
                    lambda m: m.group(2).strip() if mode == "dark" else m.group(1).strip(),
                    val,
                )
            if _PURE_COLOR_RE.match(val):
                oklch = parse_color_oklch(val, triplets)
                if oklch is not None:
                    raw_vars[name] = oklch
            else:
                am = _VAR_ALIAS_RE.match(val)
                if am:
                    aliases[name] = (am.group(1), am.group(2))


def _resolve_var_aliases(
    raw_vars: dict[str, tuple[float, float, float, float]],
    triplets: dict[str, str],
    aliases: dict[str, tuple[str, Optional[str]]],
) -> None:
    """Resolve up to 5 hops of `--semantic: var(--primitive)` token chains."""
    for _ in range(5):
        progressed = False
        for name, (target, fb) in list(aliases.items()):
            if name in raw_vars:
                continue
            if target in raw_vars:
                raw_vars[name] = raw_vars[target]
                progressed = True
            elif fb and _PURE_COLOR_RE.match(fb):
                oklch = parse_color_oklch(fb, triplets)
                if oklch is not None:
                    raw_vars[name] = oklch
                    progressed = True
        if not progressed:
            break


_VIDEO_CHROME_RE = re.compile(
    r"(?:\.ytp-|\.html5-video-player|\.vjs-|\.plyr__controls|\.jw-controlbar|\.shaka-controls)",
    re.I,
)
_FILLED_BTN_SEL_RE = re.compile(
    r"(?:(?:button|btn|cta|submit|subscribe)[^,{]*?(?:filled|primary|solid|inverted)"
    r"|(?:filled|primary|solid|inverted)[^,{]*?(?:button|btn|cta|submit|subscribe))",
    re.I,
)
_NON_FILLED_BTN_RE = re.compile(
    r"(?:outline|ghost|tonal|subtle|secondary|text|link|icon|disabled|overlay|transparent)", re.I
)
_TRANSPARENT_BG_VAL_RE = re.compile(
    r"^\s*(?:transparent|none|rgba\(\s*\d+\s*,\s*\d+\s*,\s*\d+\s*,\s*0(?:\.0+)?\s*\)"
    r"|rgb\(\s*\d+\s+\d+\s+\d+\s*/\s*0(?:\.0+)?%?\s*\))\s*$",
    re.I,
)


def _resolve_single_oklch(
    val: str,
    raw_vars: dict[str, tuple[float, float, float, float]],
    triplets: dict[str, str],
) -> Optional[tuple[float, float, float, float]]:
    m = _COLOR_TOKEN_RE.search(val)
    if not m:
        return None
    tok = m.group(0).lower()
    if tok.startswith("url("):
        return None
    var_name = m.group(1)
    if var_name:
        if var_name in raw_vars:
            return raw_vars[var_name]
        fb = m.group(2)
        if fb and _PURE_COLOR_RE.match(fb):
            return parse_color_oklch(fb, triplets)
        return None
    return parse_color_oklch(tok, triplets)


def _compile_rules(
    rules: list[tuple[str, str, bool]],
    mode: str,
    raw_vars: dict[str, tuple[float, float, float, float]],
    triplets: dict[str, str],
    cache: dict[tuple[str, str, bool, bool], Optional[str]],
    out: list[str],
) -> None:
    dark = mode == "dark"
    tint_floor = 0.76 if dark else 0.62
    for header, body, is_at in rules:
        if not header:
            continue
        if is_at:
            at_name = header.split(None, 1)[0].lower()
            if at_name in _SKIP_AT_RULES:
                continue
            if at_name in _GROUP_AT_RULES:
                if at_name == "@media" and _is_inactive_media_header(header, mode):
                    continue
                inner: list[str] = []
                _compile_rules(_parse_rules(body), mode, raw_vars, triplets, cache, inner)
                if inner:
                    out.append(f"{header}{{{''.join(inner)}}}")
            continue

        if _VIDEO_CHROME_RE.search(header):
            continue

        decls = _split_decls(body)
        if not decls:
            continue

        # Pre-check rule context: solid chromatic bg, gradient-clipped text,
        # or thin decorative indicator strip (e.g. 2-4px active tab bar)
        has_chrom_bg = False
        bg_clip_text = False
        thin_indicator = False
        is_shadow_sel = "shadow" in header.lower()
        is_filled_btn = bool(_FILLED_BTN_SEL_RE.search(header) and not _NON_FILLED_BTN_RE.search(header))
        is_hover_btn = is_filled_btn and bool(re.search(r":hover|:active", header, re.I))
        parsed_decls: list[tuple[str, str, bool]] = []
        for decl in decls:
            colon = decl.find(":")
            if colon <= 0:
                continue
            prop = decl[:colon].strip()
            val = decl[colon + 1:].strip()
            if not val:
                continue
            imp = False
            if len(val) >= 10 and val[-10:].lower() == "!important":
                imp = True
                val = val[:-10].strip()
            prop_low = prop if prop.startswith("--") else prop.lower()
            parsed_decls.append((prop_low, val, imp))
            if prop_low in ("background-clip", "-webkit-background-clip") and "text" in val.lower():
                bg_clip_text = True
            elif prop_low in ("height", "width", "max-height", "max-width") and _THIN_SIZE_RE.match(val):
                thin_indicator = True
            elif not has_chrom_bg and prop_low in _BG_PROPS:
                oklch = _resolve_single_oklch(val, raw_vars, triplets)
                if oklch and oklch[1] >= 0.08 and oklch[0] < tint_floor and not (dark and oklch[0] <= 0.30) and oklch[3] > 0.7:
                    has_chrom_bg = True

        emitted: list[str] = []
        for prop, val, imp in parsed_decls:
            if prop.startswith("--"):
                vrole = _classify_custom_var(prop)
                if vrole is None:
                    continue
                if _PURE_COLOR_RE.match(val) or _VAR_ALIAS_RE.match(val) or "light-dark(" in val.lower():
                    new_val = _rewrite_value(val, vrole, mode, raw_vars, triplets, cache, False, False)
                    if new_val:
                        emitted.append(f"{prop}:{new_val}{'!important' if imp else ''}")
                continue

            role = _prop_role(prop)
            if role is None:
                continue
            if role == "svg" and is_shadow_sel:
                role = "shadow"
            if role == "bg" and bg_clip_text:
                role = "fg"
            if prop == "scrollbar-color":
                emitted.append(
                    f"scrollbar-color:var(--fq-scrollbar-thumb) var(--fq-scrollbar-track)"
                    f"{'!important' if imp else ''}"
                )
                continue
            if prop in ("background-color", "background") and _TRANSPARENT_BG_VAL_RE.match(val):
                emitted.append(f"{prop}:{val}{'!important' if imp else ''}")
                continue
            if is_filled_btn and role in ("bg", "fg"):
                oklch = _resolve_single_oklch(val, raw_vars, triplets)
                if oklch and oklch[3] > 0.80:
                    ncap = 0.025 if (oklch[0] > 0.88 or oklch[0] < 0.22) else 0.045
                    if oklch[1] < ncap:
                        inv = ("var(--fq-subtle)" if is_hover_btn else "var(--fq-fg)") if role == "bg" else "var(--fq-bg)"
                        emitted.append(f"{prop}:{inv}{'!important' if imp else ''}")
                        continue
            new_val = _rewrite_value(
                val, role, mode, raw_vars, triplets, cache, has_chrom_bg, thin_indicator
            )
            if new_val:
                emitted.append(f"{prop}:{new_val}{'!important' if imp else ''}")

        if emitted:
            out.append(f"{header}{{{';'.join(emitted)}}}")


def compile_css(raw_css: str, mode: str, base_url: str = "") -> tuple[str, list[str]]:
    """Compile raw CSS into palette-variable override CSS + resolved @import URLs."""
    if not raw_css or len(raw_css) > MAX_CSS_BYTES:
        return ("", [])
    cleaned = _strip_comments(raw_css)
    imports: list[str] = []
    if "@import" in cleaned.lower():
        for m in _IMPORT_RE.finditer(cleaned):
            href = m.group(1) or m.group(2) or m.group(3)
            if href and not href.startswith("data:"):
                imports.append(urljoin(base_url, href) if base_url else href)

    rules = _parse_rules(cleaned)
    raw_vars: dict[str, tuple[float, float, float, float]] = {}
    triplets: dict[str, str] = {}
    aliases: dict[str, tuple[str, Optional[str]]] = {}
    _collect_raw_vars(rules, mode, raw_vars, triplets, aliases)
    # Second mini-pass in case an `rgb(var(--triplet))` var appeared before `--triplet`
    if triplets:
        _collect_raw_vars(rules, mode, raw_vars, triplets, aliases)
    _resolve_var_aliases(raw_vars, triplets, aliases)
    cache: dict[tuple[str, str, bool, bool], Optional[str]] = {}
    out: list[str] = []
    _compile_rules(rules, mode, raw_vars, triplets, cache, out)
    return ("\n".join(out), imports)


class CompiledCssCache:
    """Bounded RAM + disk LRU cache for compiled cross-origin stylesheets."""

    def __init__(self, cache_dir: pathlib.Path) -> None:
        self._dir = cache_dir
        self._ram: OrderedDict[str, tuple[str, list[str]]] = OrderedDict()
        try:
            self._dir.mkdir(parents=True, exist_ok=True)
        except OSError:
            pass

    @staticmethod
    def _key(url: str, mode: str) -> str:
        raw = f"{CACHE_VERSION}|{mode}|{url}".encode("utf-8", errors="ignore")
        return hashlib.sha256(raw).hexdigest()[:32]

    def get(self, url: str, mode: str) -> Optional[tuple[str, list[str]]]:
        k = self._key(url, mode)
        hit = self._ram.get(k)
        if hit is not None:
            self._ram.move_to_end(k)
            return hit
        p = self._dir / f"{k}.css"
        if p.is_file():
            try:
                text = p.read_text(encoding="utf-8")
                # First line optionally encodes imports as `/*@imports:...*/`
                imports: list[str] = []
                if text.startswith("/*@imports:"):
                    nl = text.find("*/\n")
                    if nl > 0:
                        imports = [u for u in text[11:nl].split("\t") if u]
                        text = text[nl + 3:]
                val = (text, imports)
                self._put_ram(k, val)
                return val
            except OSError:
                return None
        return None

    def put(self, url: str, mode: str, css: str, imports: list[str]) -> None:
        k = self._key(url, mode)
        self._put_ram(k, (css, imports))
        p = self._dir / f"{k}.css"
        try:
            header = f"/*@imports:{chr(9).join(imports)}*/\n" if imports else ""
            tmp = p.with_suffix(".tmp")
            tmp.write_text(header + css, encoding="utf-8")
            tmp.replace(p)
            self._prune_disk()
        except OSError:
            pass

    def _put_ram(self, k: str, val: tuple[str, list[str]]) -> None:
        self._ram[k] = val
        self._ram.move_to_end(k)
        while len(self._ram) > MAX_RAM_ENTRIES:
            self._ram.popitem(last=False)

    def _prune_disk(self) -> None:
        try:
            files = list(self._dir.glob("*.css"))
            if len(files) <= MAX_DISK_FILES:
                return
            files.sort(key=lambda f: f.stat().st_mtime)
            for old in files[: len(files) - MAX_DISK_FILES]:
                try:
                    old.unlink()
                except OSError:
                    pass
        except OSError:
            pass

    def clear(self) -> None:
        self._ram.clear()
        try:
            for f in self._dir.glob("*.css"):
                f.unlink(missing_ok=True)
        except OSError:
            pass
