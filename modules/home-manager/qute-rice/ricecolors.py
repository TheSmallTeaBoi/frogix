"""Set qutebrowser's interface colours from the pywal palette.

Reads the roles (raised, accent, error, ...) that pywal-frogix.py documents.
config.py calls color() at startup and ricelive.py after every set-wal.
"""

import json
import os

PALETTE = os.path.expanduser("~/.cache/wal/colors.json")


def color(c, options):
    """Assign every themed option on c, which is config.py's `c` or a stand-in."""
    with open(PALETTE) as f:
        p = json.load(f)["special"]

    c.colors.webpage.bg = p["background"]

    completion = c.colors.completion
    completion.fg = p["foreground"]
    completion.even.bg = completion.odd.bg = p["sunken"]
    completion.category.bg = p["sunken"]
    completion.category.fg = p["subtle"]
    completion.category.border.top = completion.category.border.bottom = p["sunken"]
    completion.item.selected.bg = p["accent"]
    completion.item.selected.fg = p["on_accent"]
    completion.item.selected.border.top = p["accent"]
    completion.item.selected.border.bottom = p["accent"]
    completion.item.selected.match.fg = p["on_accent"]
    completion.match.fg = p["accent"]
    completion.scrollbar.bg = p["sunken"]
    completion.scrollbar.fg = p["border"]

    downloads = c.colors.downloads
    downloads.bar.bg = p["sunken"]
    downloads.start.bg = p["selection"]
    downloads.start.fg = p["on_selection"]
    downloads.stop.bg = p["success"]
    downloads.stop.fg = p["on_success"]
    downloads.error.bg = p["error"]
    downloads.error.fg = p["on_error"]
    downloads.system.bg = downloads.system.fg = "none"

    c.colors.hints.bg = p["accent"]
    c.colors.hints.fg = p["on_accent"]
    c.colors.hints.match.fg = p["accent"]
    c.hints.border = "0px solid " + p["accent"]
    c.hints.padding = {"top": 2, "bottom": 2, "left": 6, "right": 6}
    c.colors.keyhint.bg = p["overlay"]
    c.colors.keyhint.fg = p["foreground"]
    c.colors.keyhint.suffix.fg = p["accent"]
    c.colors.tooltip.bg = p["overlay"]
    c.colors.tooltip.fg = p["foreground"]
    c.colors.contextmenu.menu.bg = p["overlay"]
    c.colors.contextmenu.menu.fg = p["foreground"]
    c.colors.contextmenu.selected.bg = p["accent"]
    c.colors.contextmenu.selected.fg = p["on_accent"]
    c.colors.contextmenu.disabled.bg = p["overlay"]
    c.colors.contextmenu.disabled.fg = p["faint"]

    for name, bg, fg in (("error", "error", "on_error"),
                         ("warning", "warning", "on_warning"),
                         ("info", "raised", "foreground")):
        message = getattr(c.colors.messages, name)
        message.bg = message.border = p[bg]
        message.fg = p[fg]

    c.colors.prompts.bg = p["overlay"]
    c.colors.prompts.fg = p["foreground"]
    c.colors.prompts.border = "0px solid " + p["border"]
    c.colors.prompts.selected.bg = p["accent"]
    c.colors.prompts.selected.fg = p["on_accent"]

    bar = c.colors.statusbar
    for name, bg, fg in (("normal", "sunken", "foreground"),
                         ("command", "sunken", "foreground"),
                         ("insert", "selection", "on_selection"),
                         ("passthrough", "second_bg", "on_second_bg"),
                         ("caret", "selection", "on_selection"),
                         ("private", "second_bg", "on_second_bg")):
        mode = getattr(bar, name)
        mode.bg = p[bg]
        mode.fg = p[fg]
    bar.caret.selection.bg = p["selection"]
    bar.caret.selection.fg = p["on_selection"]
    bar.command.private.bg = p["second_bg"]
    bar.command.private.fg = p["on_second_bg"]
    bar.progress.bg = p["accent"]
    bar.url.fg = p["foreground"]
    bar.url.hover.fg = p["accent"]
    bar.url.success.http.fg = p["warning"]
    bar.url.success.https.fg = p["success"]
    bar.url.warn.fg = p["warning"]
    bar.url.error.fg = p["error"]

    tabs = c.colors.tabs
    tabs.bar.bg = p["sunken"]
    tabs.even.bg = tabs.odd.bg = p["sunken"]
    tabs.even.fg = tabs.odd.fg = p["subtle"]
    tabs.selected.even.bg = tabs.selected.odd.bg = p["accent"]
    tabs.selected.even.fg = tabs.selected.odd.fg = p["on_accent"]
    pinned = tabs.pinned
    pinned.even.bg = pinned.odd.bg = p["raised"]
    pinned.even.fg = pinned.odd.fg = p["subtle"]
    pinned.selected.even.bg = pinned.selected.odd.bg = p["accent"]
    pinned.selected.even.fg = pinned.selected.odd.fg = p["on_accent"]
    tabs.indicator.start = p["accent"]
    tabs.indicator.stop = p["success"]
    tabs.indicator.error = p["error"]
    tabs.indicator.system = "none"

    vertical, horizontal = options["vertical"], options["horizontal"]
    padding = {"top": vertical, "right": horizontal,
               "bottom": vertical, "left": horizontal}
    c.statusbar.padding = padding
    c.tabs.padding = dict(padding)
    c.tabs.indicator.width = 0  # the title already shows loading
    c.tabs.favicons.scale = 1
