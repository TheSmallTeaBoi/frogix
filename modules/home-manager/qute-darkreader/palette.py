"""Pywal OKLCH palette loader and CSS variable generator for qute-darkreader.

Reads ~/.cache/wal/colors.json (frogix's OKLCH roles + 16 ANSI colours) and
~/.config/rice/mode, then derives contrast-guaranteed CSS custom properties
(`--fq-*`) so live wallpaper switches recolour every open website in <1 ms
without re-parsing stylesheets.
"""

from __future__ import annotations

import json
import math
import os
from dataclasses import dataclass
from typing import Any

PALETTE_PATH = os.path.expanduser("~/.cache/wal/colors.json")
MODE_PATH = os.path.expanduser("~/.config/rice/mode")


# ---------------------------------------------------------------------------
# Pure-stdlib sRGB <-> OKLab <-> OKLCH helpers (same matrices as pywal-frogix)
# ---------------------------------------------------------------------------

def hex_to_rgb(h: str) -> tuple[float, float, float]:
    h = h.strip().lstrip("#")
    if len(h) == 3:
        h = "".join(c * 2 for c in h)
    if len(h) < 6:
        return (0.1, 0.1, 0.1)
    return (
        int(h[0:2], 16) / 255.0,
        int(h[2:4], 16) / 255.0,
        int(h[4:6], 16) / 255.0,
    )


def rgb_to_hex(r: float, g: float, b: float) -> str:
    ri = max(0, min(255, int(round(r * 255.0))))
    gi = max(0, min(255, int(round(g * 255.0))))
    bi = max(0, min(255, int(round(b * 255.0))))
    return f"#{ri:02x}{gi:02x}{bi:02x}"


def _srgb_to_lin(c: float) -> float:
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def _lin_to_srgb(c: float) -> float:
    c = max(0.0, min(1.0, c))
    return c * 12.92 if c <= 0.0031308 else 1.055 * (c ** (1.0 / 2.4)) - 0.055


def rgb_to_oklch(r: float, g: float, b: float) -> tuple[float, float, float]:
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


def _oklch_to_lin_rgb(L: float, C: float, H: float) -> tuple[float, float, float]:
    rad = math.radians(H)
    a = C * math.cos(rad)
    b = C * math.sin(rad)
    l_ = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m_ = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s_ = (L - 0.0894841775 * a - 1.2914855480 * b) ** 3
    return (
        4.0767416621 * l_ - 3.3077115913 * m_ + 0.2309699292 * s_,
        -1.2684380046 * l_ + 2.6097574011 * m_ - 0.3413193965 * s_,
        -0.0041960863 * l_ - 0.7034186147 * m_ + 1.7076147010 * s_,
    )


def oklch_to_hex(L: float, C: float, H: float) -> str:
    L = max(0.0, min(1.0, L))
    c = max(0.0, C)
    # Gamut-fit by reducing chroma while keeping lightness and hue intact.
    while c > 0.0:
        lr, lg, lb = _oklch_to_lin_rgb(L, c, H)
        if min(lr, lg, lb) >= -1e-4 and max(lr, lg, lb) <= 1.0 + 1e-4:
            return rgb_to_hex(_lin_to_srgb(lr), _lin_to_srgb(lg), _lin_to_srgb(lb))
        c = max(0.0, c - 0.004)
    lr, lg, lb = _oklch_to_lin_rgb(L, 0.0, H)
    return rgb_to_hex(_lin_to_srgb(lr), _lin_to_srgb(lg), _lin_to_srgb(lb))


def rel_luminance(h: str) -> float:
    r, g, b = hex_to_rgb(h)
    return 0.2126 * _srgb_to_lin(r) + 0.7152 * _srgb_to_lin(g) + 0.0722 * _srgb_to_lin(b)


def contrast_ratio(a: str, b: str) -> float:
    la, lb = rel_luminance(a), rel_luminance(b)
    hi, lo = (la, lb) if la >= lb else (lb, la)
    return (hi + 0.05) / (lo + 0.05)


def ensure_contrast(fg_hex: str, bg_hex: str, floor: float = 4.5) -> str:
    """Shift OKLCH lightness away from bg_hex until WCAG contrast >= floor."""
    if contrast_ratio(fg_hex, bg_hex) >= floor:
        return fg_hex
    L, C, H = rgb_to_oklch(*hex_to_rgb(fg_hex))
    bg_L = rgb_to_oklch(*hex_to_rgb(bg_hex))[0]
    step = 0.015 if bg_L < 0.5 else -0.015
    for _ in range(60):
        L = max(0.02, min(0.98, L + step))
        cand = oklch_to_hex(L, C, H)
        if contrast_ratio(cand, bg_hex) >= floor:
            return cand
        if L <= 0.02 or L >= 0.98:
            break
    return oklch_to_hex(L, C, H)


def blend_hex(a: str, b: str, t: float) -> str:
    """Linear sRGB blend from a (t=0) toward b (t=1)."""
    ra, ga, ba = hex_to_rgb(a)
    rb, gb, bb = hex_to_rgb(b)
    return rgb_to_hex(
        ra + (rb - ra) * t,
        ga + (gb - ga) * t,
        ba + (bb - ba) * t,
    )


def button_surface(accent_hex: str, bg_hex: str, dark_mode: bool) -> str:
    """Derive a solid button surface where crisp white (#f7f9f8) text is >= 4.8:1."""
    L, C, H = rgb_to_oklch(*hex_to_rgb(accent_hex))
    target_L = min(L, 0.42 if dark_mode else 0.44)
    target_L = max(0.28, target_L)
    target_C = min(C, 0.14)
    cand = oklch_to_hex(target_L, target_C, H)
    while contrast_ratio(cand, "#f7f9f8") < 4.8 and target_L > 0.20:
        target_L -= 0.02
        cand = oklch_to_hex(target_L, target_C, H)
    # Keep slight separation from the dark canvas
    if dark_mode and contrast_ratio(cand, bg_hex) < 1.35:
        cand = blend_hex(cand, accent_hex, 0.25)
    return cand


# ---------------------------------------------------------------------------
# Snapshot loading
# ---------------------------------------------------------------------------

def read_rice_mode() -> str:
    try:
        with open(MODE_PATH, encoding="utf-8") as f:
            return "light" if f.read().strip() == "light" else "dark"
    except OSError:
        return "dark"


def _qute_val(config_mod: Any, option: str, fallback: str) -> str:
    if config_mod is None:
        return fallback
    try:
        val = config_mod.val
        for part in option.split("."):
            val = getattr(val, part)
        if val is not None and str(val).startswith("#"):
            return str(val)
    except Exception:
        pass
    return fallback


@dataclass(frozen=True)
class PaletteSnapshot:
    mode: str  # "dark" | "light"
    roles: dict[str, str]
    ansi: dict[str, str]
    derived: dict[str, str]
    signature: str

    def vars_css(self, accent_tint: bool = True) -> str:
        r = self.roles
        d = self.derived
        link = d["link_accent"] if accent_tint else d["text_blue"]
        visited = d["link_visited"]
        btn_primary = d["btn_accent"] if accent_tint else d["btn_info"]
        tint_primary = d["tint_accent"] if accent_tint else d["tint_info"]
        focus = r["accent"] if accent_tint else d["text_blue"]

        lines = [
            f"--fq-bg:{r['background']}",
            f"--fq-sunken:{r['sunken']}",
            f"--fq-line:{r['line']}",
            f"--fq-raised:{r['raised']}",
            f"--fq-overlay:{r['overlay']}",
            f"--fq-border:{r['border']}",
            f"--fq-fg:{r['foreground']}",
            f"--fq-subtle:{r['subtle']}",
            f"--fq-faint:{r['faint']}",
            f"--fq-accent:{focus}",
            f"--fq-on-accent:{r['on_accent']}",
            f"--fq-accent-soft:{r['accent_soft']}",
            f"--fq-selection:{r['selection']}",
            f"--fq-on-selection:{r['on_selection']}",
            f"--fq-second:{r['second']}",
            f"--fq-third:{r['third']}",
            f"--fq-error:{d['text_red']}",
            f"--fq-warning:{d['text_yellow']}",
            f"--fq-success:{d['text_green']}",
            f"--fq-info:{d['text_blue']}",
            f"--fq-link:{link}",
            f"--fq-link-visited:{visited}",
            f"--fq-text-red:{d['text_red']}",
            f"--fq-text-green:{d['text_green']}",
            f"--fq-text-yellow:{d['text_yellow']}",
            f"--fq-text-blue:{d['text_blue']}",
            f"--fq-text-magenta:{d['text_magenta']}",
            f"--fq-text-cyan:{d['text_cyan']}",
            f"--fq-btn-accent:{btn_primary}",
            f"--fq-btn-error:{d['btn_error']}",
            f"--fq-btn-warning:{d['btn_warning']}",
            f"--fq-btn-success:{d['btn_success']}",
            f"--fq-btn-info:{d['btn_info']}",
            f"--fq-on-btn:#f7f9f8",
            f"--fq-tint-accent:{tint_primary}",
            f"--fq-tint-error:{d['tint_error']}",
            f"--fq-tint-warning:{d['tint_warning']}",
            f"--fq-tint-success:{d['tint_success']}",
            f"--fq-tint-info:{d['tint_info']}",
            f"--fq-scrollbar-track:{r['background']}",
            f"--fq-scrollbar-thumb:{r['border']}",
        ]
        body = ";".join(lines) + ";"
        return f":root,:host{{{body}}}"

    def filter_matrix(self) -> str:
        """SVG feColorMatrix values mapping [0..1] into [bg..fg] (dark) or [fg..bg] (light).

        In dark mode, CSS runs `invert(1) hue-rotate(180deg)` first, so pure
        white becomes (0,0,0) and maps to exact pywal `background`, while pure
        black becomes (1,1,1) and maps to exact pywal `foreground`.
        In light mode, no invert runs: (0,0,0) -> `foreground`, (1,1,1) -> `background`.
        """
        br, bg, bb = hex_to_rgb(self.roles["background"])
        fr, fg, fb = hex_to_rgb(self.roles["foreground"])
        if self.mode == "dark":
            sr, sg, sb = fr - br, fg - bg, fb - bb
            or_, og, ob = br, bg, bb
        else:
            sr, sg, sb = br - fr, bg - fg, bb - fb
            or_, og, ob = fr, fg, fb
        return (
            f"{sr:.4f} 0 0 0 {or_:.4f} "
            f"0 {sg:.4f} 0 0 {og:.4f} "
            f"0 0 {sb:.4f} 0 {ob:.4f} "
            f"0 0 0 1 0"
        )

    def swatches(self) -> list[str]:
        """Five representative hex colours for the HUD panel preview."""
        r = self.roles
        return [r["background"], r["raised"], r["accent"], r["second"], r["foreground"]]


def load_palette(config_mod: Any = None) -> PaletteSnapshot:
    mode = read_rice_mode()
    dark = mode == "dark"
    special: dict[str, str] = {}
    ansi: dict[str, str] = {}

    try:
        with open(PALETTE_PATH, encoding="utf-8") as f:
            data = json.load(f)
        special = data.get("special") or {}
        ansi = data.get("colors") or {}
    except Exception:
        pass

    # Fallback roles if pywal has not generated colors.json yet
    fb_bg = _qute_val(config_mod, "colors.webpage.bg", "#14161a" if dark else "#f5f6f8")
    fb_fg = _qute_val(config_mod, "colors.prompts.fg", "#e4e7ec" if dark else "#1e2229")
    fb_accent = _qute_val(
        config_mod, "colors.prompts.selected.bg", "#7aa2f7" if dark else "#2b5cc7"
    )
    fb_on_accent = _qute_val(
        config_mod, "colors.prompts.selected.fg", "#0d1117" if dark else "#ffffff"
    )

    bg = special.get("background") or fb_bg
    fg = special.get("foreground") or fb_fg
    accent = special.get("accent") or ansi.get("color4") or fb_accent

    # Ensure mode agrees with background lightness if colors.json came from
    # a manual wal run out-of-sync with ~/.config/rice/mode
    bg_L = rgb_to_oklch(*hex_to_rgb(bg))[0]
    mode = "light" if bg_L >= 0.55 else "dark"
    dark = mode == "dark"

    roles = {
        "background": bg,
        "foreground": fg,
        "sunken": special.get("sunken") or blend_hex(bg, "#000000" if dark else fg, 0.14 if dark else 0.05),
        "line": special.get("line") or blend_hex(bg, fg, 0.05),
        "raised": special.get("raised") or blend_hex(bg, fg if dark else "#ffffff", 0.07 if dark else 0.55),
        "overlay": special.get("overlay") or blend_hex(bg, fg, 0.12 if dark else 0.08),
        "border": special.get("border") or blend_hex(bg, fg, 0.22 if dark else 0.18),
        "subtle": special.get("subtle") or blend_hex(fg, bg, 0.28),
        "faint": special.get("faint") or blend_hex(fg, bg, 0.46),
        "accent": accent,
        "on_accent": special.get("on_accent") or fb_on_accent,
        "accent_soft": special.get("accent_soft") or blend_hex(accent, fg, 0.35),
        "selection": special.get("selection") or blend_hex(bg, accent, 0.24),
        "on_selection": special.get("on_selection") or fg,
        "second": special.get("second") or ansi.get("color5") or "#c689d9",
        "third": special.get("third") or ansi.get("color3") or "#d9b76c",
        "error": special.get("error") or ansi.get("color1") or ("#f2746b" if dark else "#c9362e"),
        "warning": special.get("warning") or ansi.get("color3") or ("#e0b857" if dark else "#9a6b00"),
        "success": special.get("success") or ansi.get("color2") or ("#7cd489" if dark else "#1e7e3e"),
        "info": special.get("info") or ansi.get("color4") or ("#6caef2" if dark else "#1b63b8"),
    }

    # Text-safe semantic & ANSI colours (>= 4.5:1 against both background and raised)
    def safe_text(col: str, floor: float = 4.6) -> str:
        c = ensure_contrast(col, roles["background"], floor)
        c = ensure_contrast(c, roles["raised"], max(4.0, floor - 0.4))
        return c

    # Ensure secondary/muted text stays legible even on raised cards or with opacity
    roles["subtle"] = safe_text(roles["subtle"], 5.5)
    roles["faint"] = ensure_contrast(roles["faint"], roles["background"], 4.5)

    raw_red = roles["error"]
    raw_green = roles["success"]
    raw_yellow = roles["warning"]
    raw_blue = ansi.get("color12" if dark else "color4") or roles["info"]
    raw_magenta = ansi.get("color13" if dark else "color5") or roles["second"]
    raw_cyan = ansi.get("color14" if dark else "color6") or roles["info"]

    text_red = safe_text(raw_red)
    text_green = safe_text(raw_green)
    text_yellow = safe_text(raw_yellow)
    text_blue = safe_text(raw_blue)
    text_magenta = safe_text(raw_magenta)
    text_cyan = safe_text(raw_cyan)

    link_accent = safe_text(roles["accent"], 4.8)
    link_visited = safe_text(roles["second"], 4.5)

    tint_t = 0.16 if dark else 0.13
    derived = {
        "link_accent": link_accent,
        "link_visited": link_visited,
        "text_red": text_red,
        "text_green": text_green,
        "text_yellow": text_yellow,
        "text_blue": text_blue,
        "text_magenta": text_magenta,
        "text_cyan": text_cyan,
        "btn_accent": button_surface(roles["accent"], bg, dark),
        "btn_error": button_surface(raw_red, bg, dark),
        "btn_warning": button_surface(raw_yellow, bg, dark),
        "btn_success": button_surface(raw_green, bg, dark),
        "btn_info": button_surface(raw_blue, bg, dark),
        "tint_accent": blend_hex(bg, roles["accent"], tint_t),
        "tint_error": blend_hex(bg, raw_red, tint_t),
        "tint_warning": blend_hex(bg, raw_yellow, tint_t),
        "tint_success": blend_hex(bg, raw_green, tint_t),
        "tint_info": blend_hex(bg, raw_blue, tint_t),
    }

    sig = f"{mode}:{roles['background']}:{roles['raised']}:{roles['sunken']}:{roles['foreground']}:{roles['accent']}:{roles['second']}"
    return PaletteSnapshot(
        mode=mode,
        roles=roles,
        ansi=ansi,
        derived=derived,
        signature=sig,
    )
