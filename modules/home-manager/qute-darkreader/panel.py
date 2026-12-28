"""Vitrina-styled floating HUD panel for qute-darkreader.

Matches qute-ublock/panel.py: child QFrame of the active MainWindow so
positioning and keyboard focus work identically on Wayland/Niri and X11,
live-restyling itself when ~/.cache/wal/rice-stamp updates.

Keyboard shortcuts while open:
  p / Space / Enter  Toggle theming for this site (no reload)
  g                  Toggle theming globally
  m                  Switch engine for this site (Dynamic <-> Filter)
  a                  Toggle pywal accent tint for this site
  r                  Reload current tab
  Esc / q            Close panel
"""

from __future__ import annotations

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

from . import palette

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


class DarkReaderPanel(QFrame):
    """Floating per-site / global pywal website-themer control HUD."""

    def __init__(self, parent, coordinator, tab, config_mod) -> None:
        super().__init__(parent)
        self._coord = coordinator
        self._tab = tab
        self._config = config_mod
        self._stat_labels: dict[str, QLabel] = {}
        self._swatch_frames: list[QFrame] = []

        self.setObjectName("quteDrPanel")
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.setAttribute(Qt.WidgetAttribute.WA_DeleteOnClose, True)

        self._apply_theme()

        self._theme_timer = QTimer(self)
        self._theme_timer.setSingleShot(True)
        self._theme_timer.setInterval(60)
        self._theme_timer.timeout.connect(self._on_stamp_changed)
        self._watcher = QFileSystemWatcher(self)
        if os.path.exists(STAMP):
            self._watcher.addPath(STAMP)
        self._watcher.fileChanged.connect(lambda _p: self._theme_timer.start())

        self._build_ui()
        self.setFixedWidth(332)
        self.adjustSize()
        self._reposition()
        self.show()
        self.raise_()
        self.setFocus()

        app = QApplication.instance()
        if app is not None:
            app.installEventFilter(self)

        self._coord.fetch_tab_stats(self._tab, self._update_stats)

    def _on_stamp_changed(self) -> None:
        if os.path.exists(STAMP) and STAMP not in self._watcher.files():
            self._watcher.addPath(STAMP)
        self._apply_theme()
        self._refresh_swatches()

    def _apply_theme(self) -> None:
        pal = palette.load_palette(self._config)
        r = pal.roles
        overlay = r.get("overlay", "#27272d")
        raised = r.get("raised", "#1e1f25")
        hover = r.get("border", raised)
        fg = r.get("foreground", "#e7e7f0")
        subtle = r.get("subtle", fg)
        accent = r.get("accent", "#7aa2f7")
        on_accent = r.get("on_accent", "#10131a")
        danger = r.get("error", "#f46976")
        on_danger = r.get("on_error", on_accent)

        fonts = _qute_val(self._config, "fonts.default_family", ["Nunito"])
        ui_font = fonts[0] if isinstance(fonts, (list, tuple)) and fonts else str(fonts or "Nunito")
        panel_r = int(_qute_val(self._config, "keyhint.radius", 20))
        ctrl_r = int(_qute_val(self._config, "hints.radius", 14))

        self.setStyleSheet(
            f"""
            QFrame#quteDrPanel {{
                background-color: {overlay};
                color: {fg};
                border: none;
                border-radius: {panel_r}px;
                font-family: "{ui_font}", sans-serif;
            }}
            QFrame#drStatsCard {{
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
            QLabel#drHost {{
                font-size: 15px;
                font-weight: 800;
            }}
            QLabel#drSub {{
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
            QPushButton#drClose {{
                border-radius: 14px;
                text-align: center;
                padding: 0;
                font-weight: 700;
            }}
            QPushButton#drPowerOn {{
                background-color: {accent};
                color: {on_accent};
                font-weight: 800;
                font-size: 13px;
                text-align: center;
                padding: 10px 14px;
            }}
            QPushButton#drPowerOn:hover {{
                background-color: {accent};
            }}
            QPushButton#drPowerOff {{
                background-color: {danger};
                color: {on_danger};
                font-weight: 800;
                font-size: 13px;
                text-align: center;
                padding: 10px 14px;
            }}
            """
        )

    def _refresh_swatches(self) -> None:
        swatches = palette.load_palette(self._config).swatches()
        for frame, color in zip(self._swatch_frames, swatches):
            frame.setStyleSheet(
                f"background-color: {color}; border-radius: 5px; border: none;"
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
            return True
        if etype == QEvent.Type.KeyRelease:
            return True
        if etype == QEvent.Type.MouseButtonPress:
            try:
                pos = self.mapFromGlobal(ev.globalPosition().toPoint())
                if not self.rect().contains(pos):
                    self.close()
            except Exception:
                pass
        return False

    def _build_ui(self) -> None:
        url = self._tab.url().toString()
        host = (urlsplit(url).hostname or "").lower()
        eff = self._coord.effective_for_host(host)
        active = eff["enabled"]

        root = QVBoxLayout(self)
        root.setContentsMargins(14, 12, 14, 12)
        root.setSpacing(8)

        # Header: host + active palette swatches + close
        hdr = QHBoxLayout()
        title_col = QVBoxLayout()
        title_col.setSpacing(2)
        host_lbl = QLabel(host or "(no host)")
        host_lbl.setObjectName("drHost")
        status_txt = (
            f"THEMED ({eff['mode']} · {eff['rice_mode']})"
            if active
            else ("OFF globally" if not self._coord.global_enabled else "BYPASSED on this site")
        )
        sub_lbl = QLabel(status_txt)
        sub_lbl.setObjectName("drSub")
        title_col.addWidget(host_lbl)
        title_col.addWidget(sub_lbl)
        hdr.addLayout(title_col, 1)

        close_btn = QPushButton("✕")
        close_btn.setObjectName("drClose")
        close_btn.setFixedSize(28, 28)
        close_btn.clicked.connect(self.close)
        hdr.addWidget(close_btn, 0, Qt.AlignmentFlag.AlignTop)
        root.addLayout(hdr)

        # Active pywal swatch strip
        sw_row = QHBoxLayout()
        sw_row.setSpacing(5)
        sw_lbl = QLabel("Palette")
        sw_lbl.setObjectName("drSub")
        sw_row.addWidget(sw_lbl)
        sw_row.addStretch(1)
        for color in self._coord.current_palette.swatches():
            dot = QFrame()
            dot.setFixedSize(22, 10)
            dot.setStyleSheet(f"background-color: {color}; border-radius: 5px; border: none;")
            self._swatch_frames.append(dot)
            sw_row.addWidget(dot)
        root.addLayout(sw_row)

        # Primary power toggle for this site
        power_btn = QPushButton(
            "⏻  Disable on this site   [p]"
            if active
            else "⏻  Enable on this site   [p]"
        )
        power_btn.setObjectName("drPowerOn" if active else "drPowerOff")
        power_btn.clicked.connect(self._on_toggle_site)
        root.addWidget(power_btn)

        # Secondary toggles
        next_mode = "Filter+" if eff["mode"] == "dynamic" else "Dynamic"
        mode_btn = QPushButton(
            f"◐  Engine: {eff['mode'].title()} → {next_mode}   [m]"
        )
        mode_btn.clicked.connect(self._on_cycle_mode)
        root.addWidget(mode_btn)

        accent_btn = QPushButton(
            f"✦  Accent tint: {'ON' if eff['accent'] else 'OFF'}   [a]"
        )
        accent_btn.clicked.connect(self._on_toggle_accent)
        root.addWidget(accent_btn)

        global_btn = QPushButton(
            "◎  Global theming: ON → pause all   [g]"
            if self._coord.global_enabled
            else "◎  Global theming: OFF → resume all   [g]"
        )
        global_btn.clicked.connect(self._on_toggle_global)
        root.addWidget(global_btn)

        # Stats card (populated asynchronously from tab runtime)
        stats_card = QFrame()
        stats_card.setObjectName("drStatsCard")
        grid = QGridLayout(stats_card)
        grid.setContentsMargins(12, 10, 12, 10)
        grid.setHorizontalSpacing(14)
        grid.setVerticalSpacing(4)
        specs = [
            ("local", "Local CSS", "remote", "CDN CSS"),
            ("inline", "Inline", "time", "Compile"),
        ]
        for r_idx, (k1, l1, k2, l2) in enumerate(specs):
            w1 = QLabel(f"{l1}: <b>…</b>")
            w2 = QLabel(f"{l2}: <b>…</b>")
            self._stat_labels[k1] = w1
            self._stat_labels[k2] = w2
            grid.addWidget(w1, r_idx, 0)
            grid.addWidget(w2, r_idx, 1)
        root.addWidget(stats_card)

        hint = QLabel("Esc / q to close  •  r to reload")
        hint.setObjectName("drSub")
        hint.setAlignment(Qt.AlignmentFlag.AlignCenter)
        root.addWidget(hint)

    def _update_stats(self, stats) -> None:
        if not self._stat_labels:
            return
        try:
            if not isinstance(stats, dict):
                self._stat_labels["local"].setText("Local CSS: <b>—</b>")
                self._stat_labels["remote"].setText("CDN CSS: <b>—</b>")
                self._stat_labels["inline"].setText("Inline: <b>—</b>")
                self._stat_labels["time"].setText("Compile: <b>—</b>")
                return
            self._stat_labels["local"].setText(
                f"Local CSS: <b>{stats.get('localSheets', 0)}</b>"
            )
            self._stat_labels["remote"].setText(
                f"CDN CSS: <b>{stats.get('remoteSheets', 0)}</b>"
            )
            self._stat_labels["inline"].setText(
                f"Inline: <b>{stats.get('inlineCount', 0)}</b>"
            )
            self._stat_labels["time"].setText(
                f"Compile: <b>{stats.get('lastMs', 0)} ms</b>"
            )
        except RuntimeError:
            pass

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

    def _on_toggle_global(self) -> None:
        self.close()
        self._coord.toggle_global()

    def _on_cycle_mode(self) -> None:
        self.close()
        self._coord.cycle_mode(self._tab)

    def _on_toggle_accent(self) -> None:
        self.close()
        self._coord.toggle_accent(self._tab)

    def _handle_key(self, key: int) -> bool:
        if key in (Qt.Key.Key_Escape, Qt.Key.Key_Q):
            self.close()
            return True
        if key in (Qt.Key.Key_P, Qt.Key.Key_Space, Qt.Key.Key_Return, Qt.Key.Key_Enter):
            self._on_toggle_site()
            return True
        if key == Qt.Key.Key_G:
            self._on_toggle_global()
            return True
        if key == Qt.Key.Key_M:
            self._on_cycle_mode()
            return True
        if key == Qt.Key.Key_A:
            self._on_toggle_accent()
            return True
        if key == Qt.Key.Key_R:
            self.close()
            self._tab.reload()
            return True
        return False

    def keyPressEvent(self, ev: QKeyEvent) -> None:
        if not self._handle_key(ev.key()):
            super().keyPressEvent(ev)
