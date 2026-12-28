"""Compact uBlock Origin-style floating overlay panel for qutebrowser.

Rendered as a child QFrame of the active MainWindow (not a top-level popup) so
positioning and focus work identically on Wayland/Niri and X11. Automatically
pulls colors from qutebrowser's active config (matching pywal light/dark mode).

Keyboard shortcuts while open:
  p / Space / Enter  Toggle blocking for this site (domain) & reload
  u                  Toggle blocking for this exact page (URL) & reload
  c                  Toggle cosmetic filtering on this tab (no reload)
  z                  Start interactive Element Zapper
  r                  Reload current tab
  Esc / q            Close panel
"""

from __future__ import annotations

import json
import os
from urllib.parse import urlsplit

from PyQt6.QtCore import QEvent, QFileSystemWatcher, Qt, QTimer
from PyQt6.QtGui import QKeyEvent
from PyQt6.QtWidgets import (
    QApplication,
    QFrame,
    QGridLayout,
    QHBoxLayout,
    QLabel,
    QPushButton,
    QVBoxLayout,
)

PALETTE = os.path.expanduser("~/.cache/wal/colors.json")
STAMP = os.path.expanduser("~/.cache/wal/rice-stamp")


def _qute_val(config_mod, option: str, fallback):
    try:
        val = config_mod.val
        for part in option.split("."):
            val = getattr(val, part)
        if val is not None and val != "":
            return val
    except Exception:
        pass
    return fallback


def _load_roles(config_mod) -> dict[str, str]:
    try:
        with open(PALETTE) as f:
            special = json.load(f).get("special", {})
        if special.get("background") and special.get("accent"):
            return special
    except Exception:
        pass
    bg = str(_qute_val(config_mod, "colors.prompts.bg", "#1e1e2e"))
    fg = str(_qute_val(config_mod, "colors.prompts.fg", "#cdd6f4"))
    accent = str(_qute_val(config_mod, "colors.prompts.selected.bg", "#7aa2f7"))
    on_accent = str(_qute_val(config_mod, "colors.prompts.selected.fg", "#10131a"))
    error = str(_qute_val(config_mod, "colors.messages.error.bg", "#f38ba8"))
    on_error = str(_qute_val(config_mod, "colors.messages.error.fg", "#10131a"))
    raised = str(_qute_val(config_mod, "colors.statusbar.command.bg", "#272a36"))
    return {
        "overlay": bg,
        "raised": raised,
        "border": raised,
        "foreground": fg,
        "subtle": fg,
        "accent": accent,
        "on_accent": on_accent,
        "error": error,
        "on_error": on_error,
    }


class UBlockPanel(QFrame):
    """Floating per-site / per-page uBlock control HUD."""

    def __init__(self, parent, coordinator, tab, config_mod) -> None:
        super().__init__(parent)
        self._coord = coordinator
        self._tab = tab
        self._config = config_mod

        self.setObjectName("quteUboPanel")
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.setAttribute(Qt.WidgetAttribute.WA_DeleteOnClose, True)

        self._apply_theme()

        # Live-restyle while open if wallpaper / light-dark mode changes.
        self._theme_timer = QTimer(self)
        self._theme_timer.setSingleShot(True)
        self._theme_timer.setInterval(60)
        self._theme_timer.timeout.connect(self._on_stamp_changed)
        self._watcher = QFileSystemWatcher(self)
        if os.path.exists(STAMP):
            self._watcher.addPath(STAMP)
        self._watcher.fileChanged.connect(lambda _p: self._theme_timer.start())

        self._build_ui()
        self.setFixedWidth(324)
        self.adjustSize()
        self._reposition()
        self.show()
        self.raise_()
        self.setFocus()
        # Install on QApplication so we run BEFORE qutebrowser's global
        # keyinput eventfilter (allowing immediate `<Space>tup` keyboard use).
        app = QApplication.instance()
        if app is not None:
            app.installEventFilter(self)

    def _on_stamp_changed(self) -> None:
        if os.path.exists(STAMP) and STAMP not in self._watcher.files():
            self._watcher.addPath(STAMP)
        self._apply_theme()

    def _apply_theme(self) -> None:
        p = _load_roles(self._config)
        overlay = p.get("overlay", "#27272d")
        raised = p.get("raised", "#1e1f25")
        hover = p.get("border", raised)
        fg = p.get("foreground", "#e7e7f0")
        subtle = p.get("subtle", fg)
        accent = p.get("accent", "#7aa2f7")
        on_accent = p.get("on_accent", "#10131a")
        danger = p.get("error", "#f46976")
        on_danger = p.get("on_error", on_accent)

        fonts = _qute_val(self._config, "fonts.default_family", ["Nunito"])
        ui_font = fonts[0] if isinstance(fonts, (list, tuple)) and fonts else str(fonts or "Nunito")
        panel_r = int(_qute_val(self._config, "keyhint.radius", 20))
        ctrl_r = int(_qute_val(self._config, "hints.radius", 14))

        self.setStyleSheet(
            f"""
            QFrame#quteUboPanel {{
                background-color: {overlay};
                color: {fg};
                border: none;
                border-radius: {panel_r}px;
                font-family: "{ui_font}", sans-serif;
            }}
            QFrame#uboStatsCard {{
                background-color: {raised};
                border: none;
                border-radius: {ctrl_r}px;
            }}
            QLabel {{
                color: {fg};
                background: transparent;
                font-family: "{ui_font}", sans-serif;
                font-size: 13px;
            }}
            QLabel#uboHost {{
                font-size: 15px;
                font-weight: 800;
            }}
            QLabel#uboSub {{
                color: {subtle};
                font-size: 12px;
            }}
            QPushButton {{
                background-color: {raised};
                color: {fg};
                border: none;
                border-radius: {ctrl_r}px;
                padding: 8px 12px;
                font-family: "{ui_font}", sans-serif;
                font-size: 13px;
                font-weight: 600;
                text-align: left;
            }}
            QPushButton:hover {{
                background-color: {hover};
            }}
            QPushButton#uboClose {{
                border-radius: 14px;
                text-align: center;
                padding: 0;
                font-weight: 700;
            }}
            QPushButton#uboPowerOn {{
                background-color: {accent};
                color: {on_accent};
                font-weight: 800;
                font-size: 13px;
                text-align: center;
                padding: 10px 14px;
            }}
            QPushButton#uboPowerOn:hover {{
                background-color: {accent};
            }}
            QPushButton#uboPowerOff {{
                background-color: {danger};
                color: {on_danger};
                font-weight: 800;
                font-size: 13px;
                text-align: center;
                padding: 10px 14px;
            }}
            """
        )

    def closeEvent(self, ev) -> None:
        self._theme_timer.stop()
        app = QApplication.instance()
        if app is not None:
            app.removeEventFilter(self)
        super().closeEvent(ev)

    def eventFilter(self, obj, ev) -> bool:
        etype = ev.type()
        if etype == QEvent.Type.KeyPress:
            if self._handle_key(ev.key()):
                return True
            # Swallow other printable keys while panel is open so they don't
            # trigger qutebrowser normal-mode commands behind the HUD.
            return True
        if etype == QEvent.Type.KeyRelease:
            return True
        if etype == QEvent.Type.MouseButtonPress:
            # Click outside the panel dismisses it
            try:
                pos = self.mapFromGlobal(ev.globalPosition().toPoint())
                if not self.rect().contains(pos):
                    self.close()
            except Exception:
                pass
        return False

    def _build_ui(self) -> None:
        url = self._tab.url().toString()
        host = (urlsplit(url).hostname or "").lower() or "(no host)"
        site_off = self._coord.is_host_disabled(host)
        page_off = self._coord.is_page_disabled(url)
        active = not (site_off or page_off)

        root = QVBoxLayout(self)
        root.setContentsMargins(14, 12, 14, 12)
        root.setSpacing(8)

        # Header row: host + close button
        hdr = QHBoxLayout()
        title_col = QVBoxLayout()
        title_col.setSpacing(1)
        host_lbl = QLabel(host)
        host_lbl.setObjectName("uboHost")
        status_txt = (
            "ACTIVE on this page"
            if active
            else ("DISABLED for this site" if site_off else "DISABLED for this page")
        )
        sub_lbl = QLabel(status_txt)
        sub_lbl.setObjectName("uboSub")
        title_col.addWidget(host_lbl)
        title_col.addWidget(sub_lbl)
        hdr.addLayout(title_col, 1)

        close_btn = QPushButton("✕")
        close_btn.setObjectName("uboClose")
        close_btn.setFixedSize(28, 28)
        close_btn.clicked.connect(self.close)
        hdr.addWidget(close_btn, 0, Qt.AlignmentFlag.AlignTop)
        root.addLayout(hdr)

        # Big power button (site-wide toggle)
        power_btn = QPushButton(
            "⏻  Disable on this site   [p]"
            if not site_off
            else "⏻  Re-enable on this site   [p]"
        )
        power_btn.setObjectName("uboPowerOn" if active else "uboPowerOff")
        power_btn.clicked.connect(self._on_toggle_site)
        root.addWidget(power_btn)

        # Secondary action buttons
        page_btn = QPushButton(
            "◎  Disable on this page only   [u]"
            if not page_off
            else "◎  Re-enable on this page   [u]"
        )
        page_btn.clicked.connect(self._on_toggle_page)
        root.addWidget(page_btn)

        cos_btn = QPushButton("◈  Toggle cosmetic CSS (no reload)   [c]")
        cos_btn.clicked.connect(self._on_toggle_cosmetic)
        root.addWidget(cos_btn)

        zap_btn = QPushButton("⚡ Element Zapper   [z]")
        zap_btn.clicked.connect(self._on_zap)
        root.addWidget(zap_btn)

        # Live stats card (borderless tonal elevation, no HLine divider)
        stats = self._coord.stats_dict_for_tab(self._tab)
        stats_card = QFrame()
        stats_card.setObjectName("uboStatsCard")
        grid = QGridLayout(stats_card)
        grid.setContentsMargins(12, 10, 12, 10)
        grid.setHorizontalSpacing(14)
        grid.setVerticalSpacing(4)
        rows = [
            ("Blocked", str(stats["blocked"]), "Popups", str(stats["popups"])),
            ("Collapsed", str(stats["collapsed"]), "Redirected", str(stats["redirected"])),
            ("CSS rules", str(stats["css"]), "Scriptlets", str(stats["scriptlets"])),
        ]
        for r, (k1, v1, k2, v2) in enumerate(rows):
            grid.addWidget(QLabel(f"{k1}: <b>{v1}</b>"), r, 0)
            grid.addWidget(QLabel(f"{k2}: <b>{v2}</b>"), r, 1)
        root.addWidget(stats_card)

        hint = QLabel("Esc / q to close  •  r to reload")
        hint.setObjectName("uboSub")
        hint.setAlignment(Qt.AlignmentFlag.AlignCenter)
        root.addWidget(hint)

    def _reposition(self) -> None:
        parent = self.parentWidget()
        if parent is None:
            return
        x = max(12, parent.width() - self.width() - 16)
        y = 16
        self.move(x, y)

    def _on_toggle_site(self) -> None:
        self.close()
        self._coord.toggle_host(self._tab)

    def _on_toggle_page(self) -> None:
        self.close()
        self._coord.toggle_page(self._tab)

    def _on_toggle_cosmetic(self) -> None:
        self.close()
        self._coord.toggle_cosmetic_tab(self._tab)

    def _on_zap(self) -> None:
        self.close()
        QTimer.singleShot(50, lambda: self._coord.start_zapper(self._tab))

    def _handle_key(self, key: int) -> bool:
        if key in (Qt.Key.Key_Escape, Qt.Key.Key_Q):
            self.close()
            return True
        if key in (Qt.Key.Key_P, Qt.Key.Key_Space, Qt.Key.Key_Return, Qt.Key.Key_Enter):
            self._on_toggle_site()
            return True
        if key == Qt.Key.Key_U:
            self._on_toggle_page()
            return True
        if key == Qt.Key.Key_C:
            self._on_toggle_cosmetic()
            return True
        if key == Qt.Key.Key_Z:
            self._on_zap()
            return True
        if key == Qt.Key.Key_R:
            self.close()
            self._tab.reload()
            return True
        return False

    def keyPressEvent(self, ev: QKeyEvent) -> None:
        if not self._handle_key(ev.key()):
            super().keyPressEvent(ev)
